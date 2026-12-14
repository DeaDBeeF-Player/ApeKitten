#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

@implementation NSObject

+ (void)load {
}

+ (void)initialize {
}

+ (instancetype)alloc {
    return class_createInstance(self, 0);
}

+ (Class)class {
    return self;
}

+ (BOOL)isSubclassOfClass:(Class)aClass {
    if (!aClass) {
        return NO;
    }
    for (Class c = self; c != Nil; c = class_getSuperclass(c)) {
        if (c == aClass) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)conformsToProtocol:(Protocol *)aProtocol {
    return class_conformsToProtocol(self, aProtocol);
}

- (instancetype)init {
    return self;
}

- (void)dealloc {
    object_dispose(self);
}

- (BOOL)isEqual:(id)object {
    return self == object;
}

- (NSUInteger)hash {
    return (NSUInteger)(uintptr_t)(__bridge void *)self;
}

- (Class)class {
    return object_getClass(self);
}

- (id)self {
    return self;
}

- (BOOL)isKindOfClass:(Class)aClass {
    if (!aClass) {
        return NO;
    }
    for (Class c = object_getClass(self); c != Nil; c = class_getSuperclass(c)) {
        if (c == aClass) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)isMemberOfClass:(Class)aClass {
    return object_getClass(self) == aClass;
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol {
    return class_conformsToProtocol(object_getClass(self), aProtocol);
}

- (id)copy {
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    return class_respondsToSelector(object_getClass(self), aSelector);
}

- (id)performSelector:(SEL)aSelector withObject:(id)object {
    if (!aSelector) {
        return nil;
    }
    IMP imp = class_getMethodImplementation(object_getClass(self), aSelector);
    if (!imp) {
        return nil;
    }
    typedef id (*PerformFn)(id, SEL, id);
    return ((PerformFn)(void *)imp)(self, aSelector, object);
}

@end

@implementation NSNotification

+ (instancetype)notificationWithName:(NSString *)aName object:(id)anObject {
    NSNotification *n = [[self alloc] init];
    if (n) {
        n->_name = [aName copy];
        n->_object = anObject;
    }
    return n;
}

@end

/* Internal heap-backed NSString subclass so NSString itself has no ivars
 * (allowing NSConstantString to match Clang's gnustep-2.0 static layout). */
@interface _NSHeapString : NSString {
    char *_cString;
    NSUInteger _length;
}
@end

@implementation _NSHeapString

- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString {
    self = [super init];
    if (self && nullTerminatedCString) {
        _length = strlen(nullTerminatedCString);
        _cString = strdup(nullTerminatedCString);
    }
    return self;
}

- (const char *)UTF8String {
    return _cString ? _cString : "";
}

- (NSUInteger)length {
    return _length;
}

- (void)dealloc {
    free(_cString);
}

@end

@implementation NSString

+ (instancetype)stringWithUTF8String:(const char *)nullTerminatedCString {
    return [[_NSHeapString alloc] initWithUTF8String:nullTerminatedCString];
}

- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString {
    return [[_NSHeapString alloc] initWithUTF8String:nullTerminatedCString];
}

- (const char *)UTF8String {
    return "";
}

- (NSUInteger)length {
    return 0;
}

- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set {
    (void)set;
    const char *s = [self UTF8String];
    if (!s) {
        return @"";
    }
    size_t start = 0;
    size_t end = strlen(s);
    while (start < end && (s[start] == ' ' || s[start] == '\t' || s[start] == '\n' || s[start] == '\r')) {
        start++;
    }
    while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\n' || s[end - 1] == '\r')) {
        end--;
    }
    size_t len = end - start;
    char *buf = (char *)malloc(len + 1);
    if (!buf) {
        return @"";
    }
    memcpy(buf, s + start, len);
    buf[len] = '\0';
    NSString *result = [NSString stringWithUTF8String:buf];
    free(buf);
    return result;
}

@end

/* Matches Clang -fobjc-runtime=gnustep-2.0 constant string struct layout:
 * { Class isa; uint32_t flags; uint32_t length; uint32_t size; uint32_t hash; const char *data; }
 */
@interface NSConstantString : NSString {
    uint32_t _flags;
    uint32_t _length;
    uint32_t _size;
    uint32_t _hash;
    const char *_data;
}
@end

@implementation NSConstantString

- (const char *)UTF8String {
    return _data ? _data : "";
}

- (NSUInteger)length {
    return _length;
}

- (id)copy {
    return self;
}

@end

/* Matches Clang -fobjc-runtime=gnustep-2.0 small ASCII string tagged pointers (tag 4):
 * bits 2..0 = tag (4), bits 6..3 = length (0..8), bits 63..8 = up to 8 7-bit ASCII chars MSB-first.
 */
@interface _NSTinyString : NSString
@end

@implementation _NSTinyString

- (NSUInteger)length {
    uintptr_t v = (uintptr_t)(__bridge void *)self;
    return (NSUInteger)((v >> 3) & 0xF);
}

- (const char *)UTF8String {
    static char ring[16][16];
    static unsigned int slot = 0;
    char *buf = ring[slot++ & 15];

    uintptr_t v = (uintptr_t)(__bridge void *)self;
    NSUInteger len = (NSUInteger)((v >> 3) & 0xF);
    if (len > 8) {
        len = 8;
    }
    for (NSUInteger i = 0; i < len; i++) {
        buf[i] = (char)((v >> (57 - 7 * i)) & 0x7F);
    }
    buf[len] = '\0';
    return buf;
}

- (id)copy {
    return self;
}

@end

__attribute__((constructor))
static void _foundation_register_small_strings(void) {
    objc_registerSmallObjectClass_np([_NSTinyString class], 4);
}

void NSLog(NSString *format, ...) {
    if (format) {
        fprintf(stderr, "%s\n", [format UTF8String]);
    }
}

Class NSClassFromString(NSString *aClassName) {
    if (!aClassName) {
        return Nil;
    }
    return objc_getClass([aClassName UTF8String]);
}

NSString *NSStringFromClass(Class aClass) {
    if (!aClass) {
        return nil;
    }
    return [NSString stringWithUTF8String:class_getName(aClass)];
}

SEL NSSelectorFromString(NSString *aSelectorName) {
    if (!aSelectorName) {
        return NULL;
    }
    return sel_registerName([aSelectorName UTF8String]);
}

NSString *NSStringFromSelector(SEL aSelector) {
    if (!aSelector) {
        return nil;
    }
    return [NSString stringWithUTF8String:sel_getName(aSelector)];
}
