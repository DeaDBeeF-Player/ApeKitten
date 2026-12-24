/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

NSKeyValueChangeKey const NSKeyValueChangeKindKey = @"kind";
NSKeyValueChangeKey const NSKeyValueChangeNewKey = @"new";
NSKeyValueChangeKey const NSKeyValueChangeOldKey = @"old";
NSKeyValueChangeKey const NSKeyValueChangeNotificationIsPriorKey = @"notificationIsPrior";

/* --- Type encoding helpers --- */

static const char *_cr_skip_qualifiers(const char *p) {
    while (p && (*p == 'r' || *p == 'n' || *p == 'N' || *p == 'o' || *p == 'O' || *p == 'R' || *p == 'V')) {
        p++;
    }
    return p;
}

static const char *_cr_skip_one_type(const char *p) {
    if (!p || !*p) return p;
    p = _cr_skip_qualifiers(p);
    if (*p == '@') {
        p++;
        if (*p == '?') p++;
    } else if (*p == '^') {
        p++;
        p = _cr_skip_one_type(p);
    } else if (*p == '{' || *p == '(' || *p == '[') {
        char open = *p;
        char close = (open == '{') ? '}' : (open == '(' ? ')' : ']');
        int depth = 1;
        p++;
        while (*p && depth > 0) {
            if (*p == open) depth++;
            else if (*p == close) depth--;
            p++;
        }
    } else if (*p) {
        p++;
    }
    while (*p && isdigit((unsigned char)*p)) p++;
    return p;
}

static char _cr_method_return_type(const char *enc) {
    if (!enc || !*enc) return '@';
    enc = _cr_skip_qualifiers(enc);
    return *enc ? *enc : '@';
}

/* Returns the encoding from argument index `argIdx` on (0 = self, 1 = _cmd, 2 = first explicit arg): its first char is the
   type char of the argument */
static const char *_cr_method_arg(const char *enc, int argIdx) {
    if (!enc || !*enc) return "@";
    const char *p = _cr_skip_one_type(enc); /* skip return type */
    for (int i = 0; i < argIdx && p && *p; i++) {
        p = _cr_skip_one_type(p);
    }
    p = _cr_skip_qualifiers(p);
    return (p && *p) ? p : "@";
}

/* The structs which NSValue knows, X(type, name in NSValue's methods, function suffix) */
#define CR_FOR_EACH_STRUCT(X) \
    X(NSRect, Rect, rect) \
    X(NSPoint, Point, point) \
    X(NSSize, Size, size) \
    X(NSRange, Range, range) \
    X(NSEdgeInsets, EdgeInsets, edgeInsets)

/* Whether the encoding of a method has the struct `type` (an @encode) at `enc` */
static BOOL _cr_is_struct(const char *enc, const char *type) {
    return strncmp(enc, type, strlen(type)) == 0;
}

static SEL _cr_setter_for_key(NSString *key) {
    if (!key || key.length == 0) return NULL;
    const char *s = [key UTF8String];
    size_t len = strlen(s);
    char *buf = (char *)malloc(len + 5);
    if (!buf) return NULL;
    buf[0] = 's';
    buf[1] = 'e';
    buf[2] = 't';
    buf[3] = (char)toupper((unsigned char)s[0]);
    memcpy(buf + 4, s + 1, len - 1);
    buf[len + 3] = ':';
    buf[len + 4] = '\0';
    SEL sel = sel_registerName(buf);
    free(buf);
    return sel;
}

static NSString *_cr_key_from_setter(SEL sel) {
    const char *name = sel_getName(sel);
    if (!name || strncmp(name, "set", 3) != 0) return nil;
    size_t len = strlen(name);
    if (len < 5 || name[len - 1] != ':') return nil;
    size_t klen = len - 4;
    char *buf = (char *)malloc(klen + 1);
    if (!buf) return nil;
    buf[0] = (char)tolower((unsigned char)name[3]);
    memcpy(buf + 1, name + 4, klen - 1);
    buf[klen] = '\0';
    NSString *key = [NSString stringWithUTF8String:buf];
    free(buf);
    return key;
}

/* The selector `prefix` + the key (its first letter in upper case when `capitalize`), if the class has that method */
static SEL _cr_accessor_if_any(Class cls, const char *prefix, const char *key, BOOL capitalize) {
    size_t plen = strlen(prefix), klen = strlen(key);
    char *buf = (char *)malloc(plen + klen + 1);
    if (!buf) return NULL;
    memcpy(buf, prefix, plen);
    memcpy(buf + plen, key, klen + 1);
    if (capitalize) buf[plen] = (char)toupper((unsigned char)buf[plen]);
    SEL sel = sel_registerName(buf);
    free(buf);
    return class_respondsToSelector(cls, sel) ? sel : NULL;
}

/* The getter of the key in the order of Apple's valueForKey:: get<Key>, <key>, is<Key>, _<key> (the instance
   variables, which Apple's looks at next, are not read) */
static SEL _cr_getter_for_key(Class cls, NSString *key) {
    if (!cls || !key || key.length == 0) return NULL;
    const char *s = [key UTF8String];
    SEL sel = _cr_accessor_if_any(cls, "get", s, YES);
    if (!sel) sel = _cr_accessor_if_any(cls, "", s, NO);
    if (!sel) sel = _cr_accessor_if_any(cls, "is", s, YES);
    if (!sel) sel = _cr_accessor_if_any(cls, "_", s, NO);
    return sel;
}

/* --- KVC --- */

@implementation NSObject (NSKeyValueCoding)

- (id)valueForKey:(NSString *)key {
    if (!key) return nil;
    Class cls = object_getClass(self);
    SEL getter = _cr_getter_for_key(cls, key);
    if (!getter) return [self valueForUndefinedKey:key];
    IMP imp = class_getMethodImplementation(cls, getter);
    if (!imp) return nil;
    const char *enc = class_getMethodTypeEncoding(cls, getter);
    char rtype = _cr_method_return_type(enc);

    switch (rtype) {
        case '@':
        case '#':
            return ((id (*)(id, SEL))(void *)imp)(self, getter);
        case 'B':
        case 'c':
            return @(((BOOL (*)(id, SEL))(void *)imp)(self, getter));
        case 'C':
            return [NSNumber numberWithUnsignedChar:((unsigned char (*)(id, SEL))(void *)imp)(self, getter)];
        /* the bits of the register above a short are not defined: read as an int they would be a part of the value */
        case 's':
            return @(((short (*)(id, SEL))(void *)imp)(self, getter));
        case 'S':
            return @((NSUInteger)((unsigned short (*)(id, SEL))(void *)imp)(self, getter));
        case 'i':
            return @(((int (*)(id, SEL))(void *)imp)(self, getter));
        case 'I':
            return @((NSUInteger)((unsigned int (*)(id, SEL))(void *)imp)(self, getter));
        case 'q':
        case 'l':
            return @((NSInteger)((long long (*)(id, SEL))(void *)imp)(self, getter));
        case 'Q':
        case 'L':
            return @((NSUInteger)((unsigned long long (*)(id, SEL))(void *)imp)(self, getter));
        case 'f':
            return @(((float (*)(id, SEL))(void *)imp)(self, getter));
        case 'd':
            return @(((double (*)(id, SEL))(void *)imp)(self, getter));
        case '{': {
            const char *type = _cr_skip_qualifiers(enc);
#define CR_GET_STRUCT(TYPE, NAME, SUFFIX) \
            if (_cr_is_struct(type, @encode(TYPE))) { \
                return [NSValue valueWith##NAME:((TYPE (*)(id, SEL))(void *)imp)(self, getter)]; \
            }
            CR_FOR_EACH_STRUCT(CR_GET_STRUCT)
            return nil; /* (Apple's makes an NSValue of any struct) */
        }
        default:
            return nil;
    }
}

- (void)setValue:(id)value forKey:(NSString *)key {
    if (!key || key.length == 0) return;
    Class cls = object_getClass(self);
    SEL setter = _cr_setter_for_key(key);
    if (!setter || !class_respondsToSelector(cls, setter)) return;
    IMP imp = class_getMethodImplementation(cls, setter);
    if (!imp) return;
    const char *enc = class_getMethodTypeEncoding(cls, setter);
    const char *type = _cr_method_arg(enc, 2);

    switch (*type) {
        case '@':
        case '#':
            ((void (*)(id, SEL, id))(void *)imp)(self, setter, value);
            break;
        case '{':
            if (![value isKindOfClass:[NSValue class]]) break; /* (Apple's raises) */
            /* as Apple's: zeros from a value of another type */
#define CR_SET_STRUCT(TYPE, NAME, SUFFIX) \
            if (_cr_is_struct(type, @encode(TYPE))) { \
                TYPE v; \
                memset(&v, 0, sizeof(v)); \
                if (strcmp([value objCType], @encode(TYPE)) == 0) v = [value SUFFIX##Value]; \
                ((void (*)(id, SEL, TYPE))(void *)imp)(self, setter, v); \
                break; \
            }
            CR_FOR_EACH_STRUCT(CR_SET_STRUCT)
            break;
        case 'B':
        case 'c':
            ((void (*)(id, SEL, BOOL))(void *)imp)(self, setter, [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO);
            break;
        case 'i':
        case 's':
            ((void (*)(id, SEL, int))(void *)imp)(self, setter, [value respondsToSelector:@selector(intValue)] ? [value intValue] : 0);
            break;
        case 'I':
        case 'S':
            ((void (*)(id, SEL, unsigned int))(void *)imp)(self, setter, [value respondsToSelector:@selector(unsignedIntegerValue)] ? (unsigned int)[value unsignedIntegerValue] : 0U);
            break;
        case 'q':
        case 'l':
            ((void (*)(id, SEL, long long))(void *)imp)(self, setter, [value respondsToSelector:@selector(integerValue)] ? (long long)[value integerValue] : 0LL);
            break;
        case 'Q':
        case 'L':
            ((void (*)(id, SEL, unsigned long long))(void *)imp)(self, setter, [value respondsToSelector:@selector(unsignedIntegerValue)] ? (unsigned long long)[value unsignedIntegerValue] : 0ULL);
            break;
        case 'f':
            ((void (*)(id, SEL, float))(void *)imp)(self, setter, [value respondsToSelector:@selector(doubleValue)] ? (float)[value doubleValue] : 0.0f);
            break;
        case 'd':
            ((void (*)(id, SEL, double))(void *)imp)(self, setter, [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0.0);
            break;
        default:
            break;
    }
}

/* Apple's raises NSUnknownKeyException; this library has no exceptions, so the value is nil */
- (id)valueForUndefinedKey:(NSString *)key {
    (void)key;
    return nil;
}

/* The value of the first key, then of the rest of the path for that value (so an array on the way gives the values
   of all its objects) */
- (id)valueForKeyPath:(NSString *)keyPath {
    if (!keyPath) return nil;
    NSRange dot = [keyPath rangeOfString:@"."];
    if (dot.location == NSNotFound) return [self valueForKey:keyPath];
    id value = [self valueForKey:[keyPath substringToIndex:dot.location]];
    return [value valueForKeyPath:[keyPath substringFromIndex:dot.location + 1]];
}

- (void)setValue:(id)value forKeyPath:(NSString *)keyPath {
    if (!keyPath || keyPath.length == 0) return;
    NSArray<NSString *> *parts = [keyPath componentsSeparatedByString:@"."];
    if (parts.count == 1) {
        [self setValue:value forKey:keyPath];
        return;
    }
    id cur = self;
    for (NSUInteger i = 0; i + 1 < parts.count; i++) {
        cur = [cur valueForKey:parts[i]];
        if (!cur) return;
    }
    [cur setValue:value forKey:parts[parts.count - 1]];
}

@end

/* As Apple's: a key which starts with "@" is the key after it of the collection itself ("@count") */
static BOOL _cr_is_collection_key(NSString *key) {
    return key.length > 1 && [key characterAtIndex:0] == '@';
}

@implementation NSArray (NSKeyValueCoding)

/* An array of the values of the key of every object, NSNull for nil */
- (id)valueForKey:(NSString *)key {
    if (_cr_is_collection_key(key)) return [super valueForKey:[key substringFromIndex:1]];
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:self.count];
    for (id object in self) {
        id value = [object valueForKey:key];
        [values addObject:value ?: [NSNull null]];
    }
    return [NSArray arrayWithArray:values];
}

/* The values of the path of every object (NSNull for nil); of the collection operators only "@count" */
- (id)valueForKeyPath:(NSString *)keyPath {
    if (!keyPath) return nil;
    if ([keyPath hasPrefix:@"@"]) {
        NSRange dot = [keyPath rangeOfString:@"."];
        NSString *op = dot.location == NSNotFound ? keyPath : [keyPath substringToIndex:dot.location];
        if ([op isEqualToString:@"@count"]) return @(self.count);
        return nil; /* (@sum, @avg, @max, @min and the @distinctUnionOf... operators are not implemented) */
    }
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:self.count];
    for (id object in self) {
        id value = [object valueForKeyPath:keyPath];
        [values addObject:value ?: [NSNull null]];
    }
    return [NSArray arrayWithArray:values];
}

@end

@implementation NSDictionary (NSKeyValueCoding)

/* The object of the key */
- (id)valueForKey:(NSString *)key {
    if (_cr_is_collection_key(key)) return [super valueForKey:[key substringFromIndex:1]];
    return [self objectForKey:key];
}

@end

@implementation NSSet (NSKeyValueCoding)

/* A set of the values of the key of the objects (nil left out) */
- (id)valueForKey:(NSString *)key {
    if (_cr_is_collection_key(key)) return [super valueForKey:[key substringFromIndex:1]];
    NSMutableArray *values = [NSMutableArray array];
    for (id object in self) {
        id value = [object valueForKey:key];
        if (value) [values addObject:value];
    }
    return [NSSet setWithArray:values];
}

@end

/* --- KVO Observer Registry & Dynamic isa-Swizzling --- */

static pthread_mutex_t g_kvo_lock = PTHREAD_MUTEX_INITIALIZER;

@interface _CRKVOEntry : NSObject
@property (nonatomic, assign) void *targetPtr;
@property (nonatomic, assign) __unsafe_unretained NSObject *observer;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) NSKeyValueObservingOptions options;
@property (nonatomic, assign) void *context;
/* (atomic: it is used outside of the lock, by every thread which changes the key) */
@property (atomic, strong) id pendingOldValue;
@end

@implementation _CRKVOEntry
@end

/* Relay observer for dotted keyPaths like "view.window.visible" */
@interface _CRKVORelay : NSObject
@property (nonatomic, assign) void *rootTargetPtr;
@property (nonatomic, assign) __unsafe_unretained NSObject *realObserver;
@property (nonatomic, copy) NSString *fullKeyPath;
@property (nonatomic, copy) NSString *headKey;
@property (nonatomic, copy) NSString *tailKeyPath;
@property (nonatomic, assign) NSKeyValueObservingOptions options;
@property (nonatomic, assign) void *context;
@property (nonatomic, assign) __unsafe_unretained NSObject *currentChild;
@end

@implementation _CRKVORelay

- (void)attachToChild:(id)child {
    if (_currentChild == child) return;
    if (_currentChild) {
        [_currentChild removeObserver:self forKeyPath:_tailKeyPath context:(__bridge void *)self];
        _currentChild = nil;
    }
    if (child && [child isKindOfClass:[NSObject class]]) {
        _currentChild = (NSObject *)child;
        NSKeyValueObservingOptions innerOpts = _options & ~NSKeyValueObservingOptionInitial;
        [_currentChild addObserver:self forKeyPath:_tailKeyPath options:innerOpts context:(__bridge void *)self];
    }
}

- (void)detachAll {
    if (_currentChild) {
        [_currentChild removeObserver:self forKeyPath:_tailKeyPath context:(__bridge void *)self];
        _currentChild = nil;
    }
    NSObject *root = (__bridge NSObject *)_rootTargetPtr;
    if (root) {
        [root removeObserver:self forKeyPath:_headKey context:(__bridge void *)self];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    (void)context;
    NSObject *root = (__bridge NSObject *)_rootTargetPtr;
    if (object == root && [keyPath isEqualToString:_headKey]) {
        id newChild = [root valueForKey:_headKey];
        [self attachToChild:newChild];
        NSMutableDictionary *fwd = [NSMutableDictionary dictionary];
        [fwd setObject:@(NSKeyValueChangeSetting) forKey:NSKeyValueChangeKindKey];
        if (_options & NSKeyValueObservingOptionNew) {
            id val = [root valueForKeyPath:_fullKeyPath];
            [fwd setObject:(val ? val : [NSNull null]) forKey:NSKeyValueChangeNewKey];
        }
        [_realObserver observeValueForKeyPath:_fullKeyPath ofObject:root change:fwd context:_context];
    } else {
        [_realObserver observeValueForKeyPath:_fullKeyPath ofObject:root change:change context:_context];
    }
}

@end

static NSMutableArray<_CRKVOEntry *> *g_kvoEntries = nil;
static NSMutableArray<_CRKVORelay *> *g_kvoRelays = nil;

static Class _cr_kvo_class_imp(id self, SEL _cmd) {
    (void)_cmd;
    return class_getSuperclass(object_getClass(self));
}

#define CR_KVO_DEFINE_SETTER(SUFFIX, CTYPE) \
static void _cr_kvo_setter_##SUFFIX(id self, SEL _cmd, CTYPE val) { \
    NSString *key = _cr_key_from_setter(_cmd); \
    Class superCls = class_getSuperclass(object_getClass(self)); \
    IMP origImp = class_getMethodImplementation(superCls, _cmd); \
    if (key) [self willChangeValueForKey:key]; \
    if (origImp) { \
        ((void (*)(id, SEL, CTYPE))(void *)origImp)(self, _cmd, val); \
    } \
    if (key) [self didChangeValueForKey:key]; \
}

CR_KVO_DEFINE_SETTER(obj, id)
CR_KVO_DEFINE_SETTER(bool, BOOL)
CR_KVO_DEFINE_SETTER(int, int)
CR_KVO_DEFINE_SETTER(uint, unsigned int)
CR_KVO_DEFINE_SETTER(long, long long)
CR_KVO_DEFINE_SETTER(ulong, unsigned long long)
CR_KVO_DEFINE_SETTER(float, float)
CR_KVO_DEFINE_SETTER(double, double)
#define CR_KVO_DEFINE_STRUCT_SETTER(TYPE, NAME, SUFFIX) CR_KVO_DEFINE_SETTER(SUFFIX, TYPE)
CR_FOR_EACH_STRUCT(CR_KVO_DEFINE_STRUCT_SETTER)

/* The setter which tells the observers, for the encoding of the value from its type on. NULL for a type which none of them
   takes: pointers, C strings and selectors (Apple's does not tell of them either) and other structs, which are passed in a
   way that depends on their size and members and on the processor (Apple's tells of them). */
static IMP _cr_kvo_setter_for_type(const char *type) {
    switch (*type) {
        case '@': case '#':           return (IMP)(void *)_cr_kvo_setter_obj;
        case 'B': case 'c':           return (IMP)(void *)_cr_kvo_setter_bool;
        case 'i': case 's':           return (IMP)(void *)_cr_kvo_setter_int;
        case 'I': case 'S': case 'C': return (IMP)(void *)_cr_kvo_setter_uint;
        case 'q': case 'l':           return (IMP)(void *)_cr_kvo_setter_long;
        case 'Q': case 'L':           return (IMP)(void *)_cr_kvo_setter_ulong;
        case 'f':                     return (IMP)(void *)_cr_kvo_setter_float;
        case 'd':                     return (IMP)(void *)_cr_kvo_setter_double;
        case '{':
#define CR_KVO_STRUCT_SETTER_IF(TYPE, NAME, SUFFIX) \
            if (_cr_is_struct(type, @encode(TYPE))) return (IMP)(void *)_cr_kvo_setter_##SUFFIX;
            CR_FOR_EACH_STRUCT(CR_KVO_STRUCT_SETTER_IF)
            return NULL;
        default:                      return NULL;
    }
}

static BOOL _cr_is_kvo_class(Class cls) {
    if (!cls) return NO;
    const char *name = class_getName(cls);
    return name && strncmp(name, "CRKVONotifying_", 15) == 0;
}

static void _cr_kvo_swizzle_object_for_key(NSObject *target, NSString *key) {
    Class curCls = object_getClass(target);
    Class origCls = _cr_is_kvo_class(curCls) ? class_getSuperclass(curCls) : curCls;
    SEL setter = _cr_setter_for_key(key);
    if (!setter || !class_respondsToSelector(origCls, setter)) {
        return; /* manual willChange/didChange or read-only property */
    }
    const char *enc = class_getMethodTypeEncoding(origCls, setter);
    IMP kvoSetter = _cr_kvo_setter_for_type(_cr_method_arg(enc, 2));
    if (!kvoSetter) {
        return; /* the value arrives as without an observer, which is only told by a manual willChange/didChange */
    }

    Class kvoCls = curCls;
    if (!_cr_is_kvo_class(curCls)) {
        const char *origName = class_getName(origCls);
        char kvoName[256];
        snprintf(kvoName, sizeof(kvoName), "CRKVONotifying_%s", origName ? origName : "Object");
        kvoCls = objc_getClass(kvoName);
        if (!kvoCls) {
            kvoCls = objc_allocateClassPair(origCls, kvoName, 0);
            if (kvoCls) {
                class_addMethod(kvoCls, @selector(class), (IMP)(void *)_cr_kvo_class_imp, "#16@0:8");
                objc_registerClassPair(kvoCls);
            }
        }
        if (kvoCls) {
            object_setClass(target, kvoCls);
        }
    }

    if (!kvoCls) return;
    class_addMethod(kvoCls, setter, kvoSetter, enc ? enc : "v24@0:8@16");
}

@implementation NSObject (NSKeyValueObserving)

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    (void)keyPath; (void)object; (void)change; (void)context;
}

- (void)addObserver:(NSObject *)observer
         forKeyPath:(NSString *)keyPath
            options:(NSKeyValueObservingOptions)options
            context:(void *)context {
    if (!observer || !keyPath || keyPath.length == 0) return;

    NSRange dot = [keyPath rangeOfString:@"."];
    if (dot.location != (NSUInteger)NSNotFound) {
        NSString *head = [keyPath substringToIndex:dot.location];
        NSString *tail = [keyPath substringFromIndex:dot.location + 1];

        _CRKVORelay *relay = [[_CRKVORelay alloc] init];
        relay.rootTargetPtr = (__bridge void *)self;
        relay.realObserver = observer;
        relay.fullKeyPath = keyPath;
        relay.headKey = head;
        relay.tailKeyPath = tail;
        relay.options = options;
        relay.context = context;

        pthread_mutex_lock(&g_kvo_lock);
        if (!g_kvoRelays) g_kvoRelays = [NSMutableArray array];
        [g_kvoRelays addObject:relay];
        pthread_mutex_unlock(&g_kvo_lock);

        [self addObserver:relay forKeyPath:head options:0 context:(__bridge void *)relay];
        [relay attachToChild:[self valueForKey:head]];

        if (options & NSKeyValueObservingOptionInitial) {
            NSMutableDictionary *change = [NSMutableDictionary dictionary];
            [change setObject:@(NSKeyValueChangeSetting) forKey:NSKeyValueChangeKindKey];
            if (options & NSKeyValueObservingOptionNew) {
                id val = [self valueForKeyPath:keyPath];
                [change setObject:(val ? val : [NSNull null]) forKey:NSKeyValueChangeNewKey];
            }
            [observer observeValueForKeyPath:keyPath ofObject:self change:change context:context];
        }
        return;
    }

    pthread_mutex_lock(&g_kvo_lock);
    if (!g_kvoEntries) g_kvoEntries = [NSMutableArray array];
    _cr_kvo_swizzle_object_for_key(self, keyPath);

    _CRKVOEntry *entry = [[_CRKVOEntry alloc] init];
    entry.targetPtr = (__bridge void *)self;
    entry.observer = observer;
    entry.key = keyPath;
    entry.options = options;
    entry.context = context;
    [g_kvoEntries addObject:entry];
    pthread_mutex_unlock(&g_kvo_lock);

    if (options & NSKeyValueObservingOptionInitial) {
        NSMutableDictionary *change = [NSMutableDictionary dictionary];
        [change setObject:@(NSKeyValueChangeSetting) forKey:NSKeyValueChangeKindKey];
        if (options & NSKeyValueObservingOptionNew) {
            id val = [self valueForKey:keyPath];
            [change setObject:(val ? val : [NSNull null]) forKey:NSKeyValueChangeNewKey];
        }
        [observer observeValueForKeyPath:keyPath ofObject:self change:change context:context];
    }
}

- (void)_removeObserver:(NSObject *)observer
             forKeyPath:(NSString *)keyPath
           matchContext:(BOOL)matchContext
                context:(void *)context {
    if (!observer || !keyPath) return;

    NSRange dot = [keyPath rangeOfString:@"."];
    if (dot.location != (NSUInteger)NSNotFound) {
        _CRKVORelay *found = nil;
        pthread_mutex_lock(&g_kvo_lock);
        for (NSInteger i = (NSInteger)g_kvoRelays.count - 1; i >= 0; i--) {
            _CRKVORelay *r = g_kvoRelays[(NSUInteger)i];
            if (r.rootTargetPtr == (__bridge void *)self &&
                r.realObserver == observer &&
                [r.fullKeyPath isEqualToString:keyPath] &&
                (!matchContext || r.context == context)) {
                found = r;
                [g_kvoRelays removeObjectAtIndex:(NSUInteger)i];
                break;
            }
        }
        pthread_mutex_unlock(&g_kvo_lock);
        if (found) {
            [found detachAll];
        }
        return;
    }

    /* released after the lock is given up: the old value which it may hold can be the last reference to an object which
       removes observers when it is deallocated */
    __attribute__((objc_precise_lifetime)) _CRKVOEntry *removed = nil;
    pthread_mutex_lock(&g_kvo_lock);
    for (NSInteger i = (NSInteger)g_kvoEntries.count - 1; i >= 0; i--) {
        _CRKVOEntry *e = g_kvoEntries[(NSUInteger)i];
        if (e.targetPtr == (__bridge void *)self &&
            e.observer == observer &&
            [e.key isEqualToString:keyPath] &&
            (!matchContext || e.context == context)) {
            removed = e;
            [g_kvoEntries removeObjectAtIndex:(NSUInteger)i];
            break;
        }
    }
    pthread_mutex_unlock(&g_kvo_lock);
    (void)removed;
}

- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath {
    [self _removeObserver:observer forKeyPath:keyPath matchContext:NO context:NULL];
}

- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath context:(void *)context {
    [self _removeObserver:observer forKeyPath:keyPath matchContext:YES context:context];
}

- (void)willChangeValueForKey:(NSString *)key {
    if (!key) return;
    NSMutableArray<_CRKVOEntry *> *matching = [NSMutableArray array];
    pthread_mutex_lock(&g_kvo_lock);
    for (_CRKVOEntry *e in g_kvoEntries) {
        if (e.targetPtr == (__bridge void *)self && [e.key isEqualToString:key]) {
            [matching addObject:e];
        }
    }
    pthread_mutex_unlock(&g_kvo_lock);
    if (matching.count == 0) return;

    id oldVal = nil;
    BOOL fetchedOld = NO;
    for (_CRKVOEntry *e in matching) {
        if (e.options & NSKeyValueObservingOptionOld) {
            if (!fetchedOld) {
                oldVal = [self valueForKey:key];
                fetchedOld = YES;
            }
            e.pendingOldValue = oldVal ? oldVal : [NSNull null];
        }
        if (e.options & NSKeyValueObservingOptionPrior) {
            NSMutableDictionary *change = [NSMutableDictionary dictionary];
            [change setObject:@(NSKeyValueChangeSetting) forKey:NSKeyValueChangeKindKey];
            [change setObject:@(YES) forKey:NSKeyValueChangeNotificationIsPriorKey];
            if (e.options & NSKeyValueObservingOptionOld) {
                [change setObject:(oldVal ? oldVal : [NSNull null]) forKey:NSKeyValueChangeOldKey];
            }
            [e.observer observeValueForKeyPath:key ofObject:self change:change context:e.context];
        }
    }
}

- (void)didChangeValueForKey:(NSString *)key {
    if (!key) return;
    NSMutableArray<_CRKVOEntry *> *matching = [NSMutableArray array];
    pthread_mutex_lock(&g_kvo_lock);
    for (_CRKVOEntry *e in g_kvoEntries) {
        if (e.targetPtr == (__bridge void *)self && [e.key isEqualToString:key]) {
            [matching addObject:e];
        }
    }
    pthread_mutex_unlock(&g_kvo_lock);
    if (matching.count == 0) return;

    id newVal = nil;
    BOOL fetchedNew = NO;
    for (_CRKVOEntry *e in matching) {
        NSMutableDictionary *change = [NSMutableDictionary dictionary];
        [change setObject:@(NSKeyValueChangeSetting) forKey:NSKeyValueChangeKindKey];
        id pendingOldValue = (e.options & NSKeyValueObservingOptionOld) ? e.pendingOldValue : nil;
        if (pendingOldValue) {
            [change setObject:pendingOldValue forKey:NSKeyValueChangeOldKey];
            e.pendingOldValue = nil;
        }
        if (e.options & NSKeyValueObservingOptionNew) {
            if (!fetchedNew) {
                newVal = [self valueForKey:key];
                fetchedNew = YES;
            }
            [change setObject:(newVal ? newVal : [NSNull null]) forKey:NSKeyValueChangeNewKey];
        }
        [e.observer observeValueForKeyPath:key ofObject:self change:change context:e.context];
    }
}

@end
