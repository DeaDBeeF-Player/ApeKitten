/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <ctype.h>
#import <errno.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "_CRPlatform.h"

/* --- NSNotification & NSNotificationCenter --- */

@implementation NSNotification

+ (instancetype)notificationWithName:(NSString *)aName object:(id)anObject {
    return [self notificationWithName:aName object:anObject userInfo:nil];
}

+ (instancetype)notificationWithName:(NSString *)aName object:(id)anObject userInfo:(NSDictionary *)aUserInfo {
    NSNotification *n = [[self alloc] init];
    if (n) {
        n->_name = [aName copy];
        n->_object = anObject;
        n->_userInfo = [aUserInfo copy];
    }
    return n;
}

@end

@interface _CRObserverEntry : NSObject
@property (nonatomic, weak) id observer;
@property (nonatomic, assign) SEL selector;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, weak) id object;
@end

@implementation _CRObserverEntry
@end

@implementation NSNotificationCenter {
    NSMutableArray<_CRObserverEntry *> *_entries;
}

+ (NSNotificationCenter *)defaultCenter {
    static NSNotificationCenter *shared = nil;
    if (!shared) {
        shared = [[NSNotificationCenter alloc] init];
    }
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _entries = [NSMutableArray array];
    }
    return self;
}

- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject {
    if (!observer || !aSelector) return;
    _CRObserverEntry *e = [[_CRObserverEntry alloc] init];
    e.observer = observer;
    e.selector = aSelector;
    e.name = aName;
    e.object = anObject;
    [_entries addObject:e];
}

- (void)removeObserver:(id)observer {
    [self removeObserver:observer name:nil object:nil];
}

- (void)removeObserver:(id)observer name:(NSString *)aName object:(id)anObject {
    if (!observer) return;
    for (NSInteger i = (NSInteger)_entries.count - 1; i >= 0; i--) {
        _CRObserverEntry *e = _entries[(NSUInteger)i];
        id obs = e.observer;
        if (obs == nil || (obs == observer &&
            (!aName || [aName isEqualToString:e.name]) &&
            (!anObject || anObject == e.object))) {
            [_entries removeObjectAtIndex:(NSUInteger)i];
        }
    }
}

- (void)postNotificationName:(NSString *)aName object:(id)anObject {
    [self postNotificationName:aName object:anObject userInfo:nil];
}

- (void)postNotificationName:(NSString *)aName object:(id)anObject userInfo:(NSDictionary *)aUserInfo {
    NSNotification *notif = [NSNotification notificationWithName:aName object:anObject userInfo:aUserInfo];
    NSArray *snapshot = [_entries copy];
    for (_CRObserverEntry *e in snapshot) {
        id obs = e.observer;
        if (!obs) continue;
        if (e.name && ![e.name isEqualToString:aName]) continue;
        if (e.object && e.object != anObject) continue;
        IMP imp = class_getMethodImplementation(object_getClass(obs), e.selector);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(obs, e.selector, notif);
        }
    }
}

@end

/* --- NSTimer (on the timers of the main loop, _CRPlatform.h) --- */

@interface NSTimer () {
@public
    __weak id _target;
    SEL _selector;
    id _userInfo;
    void (^_block)(NSTimer *);
    BOOL _repeats;
    BOOL _valid;
    unsigned long _timerId;
}
@end

/* The timer holds a reference to itself while it is scheduled: -invalidate, or the end of a timer which does not
   repeat, gives it up (once) */
static int _cr_timer_cb(void *context) {
    NSTimer *timer = (__bridge NSTimer *)context;
    if (!timer || !timer->_valid) {
        return 0;
    }
    if (timer->_block) {
        timer->_block(timer);
    } else {
        id target = timer->_target;
        if (!target) {
            [timer invalidate];
            return 0;
        }
        IMP imp = class_getMethodImplementation(object_getClass(target), timer->_selector);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, timer->_selector, timer);
        }
    }
    if (!timer->_valid) {
        return 0; /* invalidated by what it called */
    }
    if (!timer->_repeats) {
        timer->_valid = NO;
        timer->_timerId = 0;
        NSTimer *rel = (__bridge_transfer NSTimer *)context;
        (void)rel;
        return 0;
    }
    return 1;
}

@implementation NSTimer

+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)aTarget
                                   selector:(SEL)aSelector
                                   userInfo:(id)userInfo
                                    repeats:(BOOL)yesOrNo {
    NSTimer *t = [[NSTimer alloc] init];
    t->_target = aTarget;
    t->_selector = aSelector;
    t->_userInfo = userInfo;
    t->_repeats = yesOrNo;
    t->_valid = YES;

    unsigned int ms = ti > 0.001 ? (unsigned int)(ti * 1000.0) : 1;
    void *retained = (__bridge_retained void *)t;
    t->_timerId = _CRPlatformTimerStart(ms, _cr_timer_cb, retained);
    return t;
}

+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)interval
                                    repeats:(BOOL)repeats
                                      block:(void (^)(NSTimer *timer))block {
    NSTimer *t = [[NSTimer alloc] init];
    t->_block = [block copy];
    t->_repeats = repeats;
    t->_valid = YES;

    unsigned int ms = interval > 0.001 ? (unsigned int)(interval * 1000.0) : 1;
    void *retained = (__bridge_retained void *)t;
    t->_timerId = _CRPlatformTimerStart(ms, _cr_timer_cb, retained);
    return t;
}

+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)interval
                           repeats:(BOOL)repeats
                             block:(void (^)(NSTimer *timer))block {
    return [self scheduledTimerWithTimeInterval:interval repeats:repeats block:block];
}

- (BOOL)isValid { return _valid; }
- (id)userInfo { return _userInfo; }

- (void)invalidate {
    if (!_valid) return;
    _valid = NO;
    if (_timerId) {
        _CRPlatformTimerStop(_timerId);
        _timerId = 0;
        /* Balance __bridge_retained from scheduledTimerWithTimeInterval */
        NSTimer *rel = (__bridge_transfer NSTimer *)(__bridge void *)self;
        (void)rel;
    }
}

@end

/* --- NSFileManager --- */

@implementation NSFileManager

+ (NSFileManager *)defaultManager {
    static NSFileManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSFileManager alloc] init];
    });
    return shared;
}

- (BOOL)fileExistsAtPath:(NSString *)path {
    return [self fileExistsAtPath:path isDirectory:NULL];
}

- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (!path) return NO;
    int directory = 0;
    if (_CRPlatformStat([path UTF8String], &directory) != 0) return NO;
    if (isDirectory) *isDirectory = directory ? YES : NO;
    return YES;
}

static void _cr_collect_name(const char *name, void *context) {
    NSMutableArray<NSString *> *names = (__bridge NSMutableArray *)context;
    NSString *s = [NSString stringWithUTF8String:name];
    if (s) [names addObject:s];
}

- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
    if (!path) return nil;
    NSMutableArray<NSString *> *res = [NSMutableArray array];
    int err = _CRPlatformListDirectory([path UTF8String], _cr_collect_name, (__bridge void *)res);
    if (err != 0) {
        if (error) *error = [NSError errorWithDomain:@"NSPOSIXErrorDomain" code:err userInfo:nil];
        return nil;
    }
    return res;
}

- (BOOL)createDirectoryAtPath:(NSString *)path
  withIntermediateDirectories:(BOOL)createIntermediates
                   attributes:(NSDictionary *)attributes
                        error:(NSError **)error {
    (void)attributes;
    if (!path) return NO;
    const char *p = [path UTF8String];
    int err;
    if (!createIntermediates) {
        err = _CRPlatformMakeDirectory(p);
    } else {
        char *copy = strdup(p);
        if (!copy) return NO;
        for (char *s = copy + 1; *s; s++) {
            if (_cr_is_path_separator(*s)) {
                char separator = *s;
                *s = '\0';
                _CRPlatformMakeDirectory(copy);
                *s = separator;
            }
        }
        err = _CRPlatformMakeDirectory(copy);
        free(copy);
    }
    if (err == 0 || err == EEXIST) return YES;
    if (error) *error = [NSError errorWithDomain:@"NSPOSIXErrorDomain" code:err userInfo:nil];
    return NO;
}

- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error {
    if (!path) return NO;
    int err = _CRPlatformRemove([path UTF8String]);
    if (err == 0) return YES;
    if (error) *error = [NSError errorWithDomain:@"NSPOSIXErrorDomain" code:err userInfo:nil];
    return NO;
}

- (BOOL)createDirectoryAtURL:(NSURL *)url
 withIntermediateDirectories:(BOOL)createIntermediates
                  attributes:(NSDictionary *)attributes
                       error:(NSError **)error {
    return [self createDirectoryAtPath:url.path
           withIntermediateDirectories:createIntermediates
                            attributes:attributes
                                 error:error];
}

- (NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url
                    includingPropertiesForKeys:(NSArray *)keys
                                       options:(NSUInteger)mask
                                         error:(NSError **)error {
    (void)keys; (void)mask;
    NSArray<NSString *> *names = [self contentsOfDirectoryAtPath:url.path error:error];
    if (!names) return nil;
    NSMutableArray<NSURL *> *res = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *n in names) {
        [res addObject:[url URLByAppendingPathComponent:n]];
    }
    return res;
}

@end

/* --- NSBundle --- */

@implementation NSBundle

+ (NSBundle *)mainBundle {
    static NSBundle *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSBundle alloc] init];
    });
    return shared;
}

- (NSString *)bundlePath {
    char *path = _CRPlatformExecutablePath();
    NSString *dir = path ? [[NSString stringWithUTF8String:path] stringByDeletingLastPathComponent] : @".";
    free(path);
    return dir;
}

- (NSString *)resourcePath {
    return [self bundlePath];
}

- (NSURL *)resourceURL {
    return [NSURL fileURLWithPath:[self resourcePath]];
}

static NSMutableArray<NSString *> *g_resourceDirectories;

/* The directories to look in, in order: from the environment, added by the program, the program's own */
static NSArray<NSString *> *_cr_resource_directories(NSBundle *bundle) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    const char *env = getenv("APEKITTEN_RESOURCE_PATH");
    if (env && *env) {
        NSString *separator = [NSString stringWithFormat:@"%c", _CRPlatformPathListSeparator()];
        for (NSString *d in [[NSString stringWithUTF8String:env] componentsSeparatedByString:separator]) {
            if (d.length > 0) [dirs addObject:d];
        }
    }
    if (g_resourceDirectories) [dirs addObjectsFromArray:g_resourceDirectories];
    [dirs addObject:[bundle resourcePath]];
    return dirs;
}

+ (void)addResourceDirectory:(NSString *)path {
    if (!path || path.length == 0) return;
    if (!g_resourceDirectories) g_resourceDirectories = [NSMutableArray array];
    if (![g_resourceDirectories containsObject:path]) [g_resourceDirectories addObject:path];
}

- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (!name) return nil;
    NSString *fname = (ext && ext.length > 0) ? [NSString stringWithFormat:@"%@.%@", name, ext] : name;
    for (NSString *dir in _cr_resource_directories(self)) {
        NSString *p = [dir stringByAppendingPathComponent:fname];
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
    }
    return nil;
}

- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
    NSString *p = [self pathForResource:name ofType:ext];
    return p ? [NSURL fileURLWithPath:p] : nil;
}

- (id)objectForInfoDictionaryKey:(NSString *)key {
    (void)key;
    return nil;
}

- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    (void)tableName;
    if (value && value.length > 0) return value;
    return key ? key : @"";
}

@end

/* --- NSUserDefaults --- */

static NSString *_cr_user_defaults_path(NSString *suite) {
    char *config = _CRPlatformConfigDirectory();
    NSString *baseDir = config ? [NSString stringWithUTF8String:config] : @".";
    free(config);
    NSString *dir = [baseDir stringByAppendingPathComponent:@"apekitten"];
    NSString *name = (suite && suite.length > 0) ? suite : @"defaults";
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.json", name]];
}

@implementation NSUserDefaults {
    NSMutableDictionary *_store;
    NSMutableDictionary *_registered;
    NSString *_filePath;
}

+ (NSUserDefaults *)standardUserDefaults {
    static NSUserDefaults *shared = nil;
    if (!shared) shared = [[NSUserDefaults alloc] initWithSuiteName:nil];
    return shared;
}

- (instancetype)init {
    return [self initWithSuiteName:nil];
}

- (instancetype)initWithSuiteName:(NSString *)suitename {
    self = [super init];
    if (self) {
        _store = [NSMutableDictionary dictionary];
        _registered = [NSMutableDictionary dictionary];
        _filePath = _cr_user_defaults_path(suitename);
        [self _loadFromDisk];
    }
    return self;
}

- (void)_loadFromDisk {
    if (!_filePath) return;
    FILE *fp = _CRPlatformFopen([_filePath UTF8String], "rb");
    if (!fp) return;
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (sz > 0 && sz < 16 * 1024 * 1024) {
        void *buf = malloc((size_t)sz);
        if (buf) {
            size_t nread = fread(buf, 1, (size_t)sz, fp);
            if (nread == (size_t)sz) {
                NSData *data = [NSData dataWithBytes:buf length:nread];
                id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                if ([parsed isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *dict = (NSDictionary *)parsed;
                    for (id k in [dict allKeys]) {
                        id v = [dict objectForKey:k];
                        if (v) [_store setObject:v forKey:k];
                    }
                }
            }
            free(buf);
        }
    }
    fclose(fp);
}

- (void)registerDefaults:(NSDictionary *)registrationDictionary {
    if (!registrationDictionary) return;
    for (id k in [registrationDictionary allKeys]) {
        id v = [registrationDictionary objectForKey:k];
        if (v) [_registered setObject:v forKey:k];
    }
}

/* Set by the AppKit part, when it is linked: whether the desktop's theme is dark. (A hook and not a weak symbol, which
   Windows does not have.) */
BOOL (*_CRThemeIsDarkHook)(void);

- (id)objectForKey:(NSString *)defaultName {
    if (!defaultName) return nil;
    id v = [_store objectForKey:defaultName];
    if (v != nil) return v;
    v = [_registered objectForKey:defaultName];
    if (v != nil) return v;
    /* The system's setting that programs read to find out whether the dark appearance is on */
    if ([defaultName isEqualToString:@"AppleInterfaceStyle"] && _CRThemeIsDarkHook && _CRThemeIsDarkHook()) return @"Dark";
    return nil;
}

- (void)setObject:(id)value forKey:(NSString *)defaultName {
    if (!defaultName) return;
    if (value == nil) {
        [_store removeObjectForKey:defaultName];
    } else {
        [_store setObject:value forKey:defaultName];
    }
}

- (void)removeObjectForKey:(NSString *)defaultName {
    if (!defaultName) return;
    [_store removeObjectForKey:defaultName];
}

- (NSString *)stringForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

- (NSArray *)arrayForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v isKindOfClass:[NSArray class]] ? v : nil;
}

- (NSDictionary *)dictionaryForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v isKindOfClass:[NSDictionary class]] ? v : nil;
}

- (NSInteger)integerForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}

- (void)setInteger:(NSInteger)value forKey:(NSString *)defaultName {
    [self setObject:@(value) forKey:defaultName];
}

- (BOOL)boolForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

- (void)setBool:(BOOL)value forKey:(NSString *)defaultName {
    [self setObject:@(value) forKey:defaultName];
}

- (float)floatForKey:(NSString *)defaultName {
    return (float)[self doubleForKey:defaultName];
}

- (void)setFloat:(float)value forKey:(NSString *)defaultName {
    [self setDouble:(double)value forKey:defaultName];
}

- (double)doubleForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0.0;
}

- (void)setDouble:(double)value forKey:(NSString *)defaultName {
    [self setObject:@(value) forKey:defaultName];
}

- (BOOL)synchronize {
    if (!_filePath) return NO;
    NSString *dir = [_filePath stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    NSData *data = [NSJSONSerialization dataWithJSONObject:_store options:0 error:NULL];
    if (!data) return NO;
    FILE *fp = _CRPlatformFopen([_filePath UTF8String], "wb");
    if (!fp) return NO;
    size_t written = fwrite(data.bytes, 1, data.length, fp);
    fclose(fp);
    return written == data.length;
}

@end

/* --- NSJSONSerialization --- */

/* Appends n bytes of UTF-8 which are whole characters (a string is valid UTF-8 from the moment it is made: bytes cannot
   be appended one at a time) */
static void _cr_json_append_bytes(NSMutableString *out, const char *bytes, size_t n) {
    if (!n) return;
    char *copy = (char *)malloc(n + 1);
    if (!copy) return;
    memcpy(copy, bytes, n);
    copy[n] = '\0';
    [out appendString:[NSString stringWithUTF8String:copy]];
    free(copy);
}

static void _cr_json_append_escaped(NSMutableString *out, NSString *s) {
    [out appendString:@"\""];
    const char *p = [s UTF8String];
    const char *run = p; /* the bytes since the last escape, copied together */
    while (*p) {
        unsigned char c = (unsigned char)*p++;
        if (c >= 0x20 && c != '"' && c != '\\') continue;
        _cr_json_append_bytes(out, run, (size_t)(p - 1 - run));
        run = p;
        switch (c) {
            case '"':  [out appendString:@"\\\""]; break;
            case '\\': [out appendString:@"\\\\"]; break;
            case '\b': [out appendString:@"\\b"]; break;
            case '\f': [out appendString:@"\\f"]; break;
            case '\n': [out appendString:@"\\n"]; break;
            case '\r': [out appendString:@"\\r"]; break;
            case '\t': [out appendString:@"\\t"]; break;
            default:
                [out appendFormat:@"\\u%04x", (unsigned int)c];
                break;
        }
    }
    _cr_json_append_bytes(out, run, (size_t)(p - run));
    [out appendString:@"\""];
}

static BOOL _cr_json_write_val(NSMutableString *out, id obj) {
    if (!obj) {
        [out appendString:@"null"];
        return YES;
    }
    if ([obj isKindOfClass:[NSString class]]) {
        _cr_json_append_escaped(out, (NSString *)obj);
        return YES;
    }
    if ([obj isKindOfClass:[NSNumber class]]) {
        [out appendString:[(NSNumber *)obj stringValue]];
        return YES;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        [out appendString:@"["];
        for (NSUInteger i = 0; i < arr.count; i++) {
            if (i > 0) [out appendString:@","];
            if (!_cr_json_write_val(out, arr[i])) return NO;
        }
        [out appendString:@"]"];
        return YES;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        [out appendString:@"{"];
        NSArray *keys = [dict allKeys];
        for (NSUInteger i = 0; i < keys.count; i++) {
            if (i > 0) [out appendString:@","];
            id k = keys[i];
            _cr_json_append_escaped(out, [k description]);
            [out appendString:@":"];
            if (!_cr_json_write_val(out, [dict objectForKey:k])) return NO;
        }
        [out appendString:@"}"];
        return YES;
    }
    return NO;
}

typedef struct {
    const char *s;
    size_t pos;
    size_t len;
} _CRJsonParser;

static void _cr_jp_skip(_CRJsonParser *jp) {
    while (jp->pos < jp->len && isspace((unsigned char)jp->s[jp->pos])) jp->pos++;
}

static id _cr_jp_parse_value(_CRJsonParser *jp);

static NSString *_cr_jp_parse_string(_CRJsonParser *jp) {
    if (jp->pos >= jp->len || jp->s[jp->pos] != '"') return nil;
    jp->pos++;
    NSMutableString *ms = [NSMutableString string];
    while (jp->pos < jp->len) {
        /* the plain bytes up to the next quote or backslash, together (they are whole characters) */
        size_t run = jp->pos;
        while (run < jp->len && jp->s[run] != '"' && jp->s[run] != '\\') run++;
        _cr_json_append_bytes(ms, jp->s + jp->pos, run - jp->pos);
        jp->pos = run;
        if (jp->pos >= jp->len) break;
        char c = jp->s[jp->pos++];
        if (c == '"') return [ms copy];
        if (c == '\\' && jp->pos < jp->len) {
            char e = jp->s[jp->pos++];
            switch (e) {
                case '"':  [ms appendString:@"\""]; break;
                case '\\': [ms appendString:@"\\"]; break;
                case '/':  [ms appendString:@"/"]; break;
                case 'b':  [ms appendString:@"\b"]; break;
                case 'f':  [ms appendString:@"\f"]; break;
                case 'n':  [ms appendString:@"\n"]; break;
                case 'r':  [ms appendString:@"\r"]; break;
                case 't':  [ms appendString:@"\t"]; break;
                case 'u': {
                    /* \uXXXX, a surrogate pair for a character beyond the BMP (an unpaired one becomes U+FFFD) */
                    unichar units[2];
                    NSUInteger count = 0;
                    for (int k = 0; k < 2; k++) {
                        size_t at = jp->pos;
                        if (k == 1) {
                            if (at + 6 > jp->len || jp->s[at] != '\\' || jp->s[at + 1] != 'u') break;
                            at += 2;
                        }
                        if (at + 4 > jp->len) break;
                        unsigned int v = 0;
                        int digits = 0;
                        for (; digits < 4; digits++) {
                            char h = jp->s[at + (size_t)digits];
                            int d = h >= '0' && h <= '9' ? h - '0' : h >= 'a' && h <= 'f' ? h - 'a' + 10
                                  : h >= 'A' && h <= 'F' ? h - 'A' + 10 : -1;
                            if (d < 0) break;
                            v = v * 16 + (unsigned int)d;
                        }
                        if (digits < 4) break;
                        if (k == 1 && (v & 0xFC00) != 0xDC00) break;
                        units[count++] = (unichar)v;
                        jp->pos = at + 4;
                        if ((v & 0xFC00) != 0xD800) break;
                    }
                    if (count) [ms appendString:[NSString stringWithCharacters:units length:count]];
                    break;
                }
                default: {
                    if ((unsigned char)e >= 0x80) {
                        jp->pos--; /* the first byte of a character: it is text, not an escape */
                        break;
                    }
                    char tmp[2] = { e, '\0' };
                    [ms appendString:[NSString stringWithUTF8String:tmp]];
                    break;
                }
            }
        } else {
            char tmp[2] = { c, '\0' };
            [ms appendString:[NSString stringWithUTF8String:tmp]];
        }
    }
    return nil;
}

static id _cr_jp_parse_value(_CRJsonParser *jp) {
    _cr_jp_skip(jp);
    if (jp->pos >= jp->len) return nil;
    char c = jp->s[jp->pos];
    if (c == '"') return _cr_jp_parse_string(jp);
    if (c == '[') {
        jp->pos++;
        NSMutableArray *arr = [NSMutableArray array];
        _cr_jp_skip(jp);
        if (jp->pos < jp->len && jp->s[jp->pos] == ']') { jp->pos++; return arr; }
        while (jp->pos < jp->len) {
            id v = _cr_jp_parse_value(jp);
            if (v) [arr addObject:v];
            _cr_jp_skip(jp);
            if (jp->pos < jp->len && jp->s[jp->pos] == ',') { jp->pos++; continue; }
            if (jp->pos < jp->len && jp->s[jp->pos] == ']') { jp->pos++; return arr; }
            break;
        }
        return nil;
    }
    if (c == '{') {
        jp->pos++;
        NSMutableDictionary *dict = [NSMutableDictionary dictionary];
        _cr_jp_skip(jp);
        if (jp->pos < jp->len && jp->s[jp->pos] == '}') { jp->pos++; return dict; }
        while (jp->pos < jp->len) {
            _cr_jp_skip(jp);
            NSString *k = _cr_jp_parse_string(jp);
            if (!k) return nil;
            _cr_jp_skip(jp);
            if (jp->pos >= jp->len || jp->s[jp->pos] != ':') return nil;
            jp->pos++;
            id v = _cr_jp_parse_value(jp);
            if (v) [dict setObject:v forKey:k];
            _cr_jp_skip(jp);
            if (jp->pos < jp->len && jp->s[jp->pos] == ',') { jp->pos++; continue; }
            if (jp->pos < jp->len && jp->s[jp->pos] == '}') { jp->pos++; return dict; }
            break;
        }
        return nil;
    }
    if (jp->pos + 4 <= jp->len && strncmp(jp->s + jp->pos, "true", 4) == 0) {
        jp->pos += 4;
        return [NSNumber numberWithBool:YES];
    }
    if (jp->pos + 5 <= jp->len && strncmp(jp->s + jp->pos, "false", 5) == 0) {
        jp->pos += 5;
        return [NSNumber numberWithBool:NO];
    }
    if (jp->pos + 4 <= jp->len && strncmp(jp->s + jp->pos, "null", 4) == 0) {
        jp->pos += 4;
        return nil;
    }
    if (c == '-' || isdigit((unsigned char)c)) {
        const char *start = jp->s + jp->pos;
        char *endp = NULL;
        double d = strtod(start, &endp);
        if (endp == start) return nil;
        int isFloat = 0;
        for (const char *q = start; q < endp; q++) {
            if (*q == '.' || *q == 'e' || *q == 'E') { isFloat = 1; break; }
        }
        jp->pos = (size_t)(endp - jp->s);
        if (isFloat) return [NSNumber numberWithDouble:d];
        return [NSNumber numberWithLongLong:strtoll(start, NULL, 10)];
    }
    return nil;
}

@implementation NSJSONSerialization

+ (NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError **)error {
    (void)opt;
    NSMutableString *ms = [NSMutableString stringWithCapacity:128];
    if (!_cr_json_write_val(ms, obj)) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:3840 userInfo:nil];
        return nil;
    }
    const char *s = [ms UTF8String];
    return [NSData dataWithBytes:s length:strlen(s)];
}

+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    (void)opt;
    if (!data || !data.bytes || data.length == 0) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:3840 userInfo:nil];
        return nil;
    }
    _CRJsonParser jp = { (const char *)data.bytes, 0, (size_t)data.length };
    id res = _cr_jp_parse_value(&jp);
    if (!res && error) {
        *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:3840 userInfo:nil];
    }
    return res;
}

@end

/* --- NSUndoManager --- */

@interface _CRUndoItem : NSObject
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL selector;
@property (nonatomic, strong) id object;
@property (nonatomic, copy) void (^handler)(id target);
@property (nonatomic, copy) NSString *actionName;
@end

@implementation _CRUndoItem
@end

@implementation NSUndoManager {
    NSMutableArray<_CRUndoItem *> *_undoStack;
    NSMutableArray<_CRUndoItem *> *_redoStack;
    BOOL _isUndoing;
    BOOL _isRedoing;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _undoStack = [NSMutableArray array];
        _redoStack = [NSMutableArray array];
    }
    return self;
}

- (BOOL)canUndo { return _undoStack.count > 0; }
- (BOOL)canRedo { return _redoStack.count > 0; }
- (BOOL)isUndoing { return _isUndoing; }
- (BOOL)isRedoing { return _isRedoing; }
- (NSString *)undoActionName { return _undoStack.count > 0 ? [_undoStack lastObject].actionName : @""; }
- (NSString *)redoActionName { return _redoStack.count > 0 ? [_redoStack lastObject].actionName : @""; }

- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(id)anObject {
    if (!target || !selector) return;
    _CRUndoItem *item = [[_CRUndoItem alloc] init];
    item.target = target;
    item.selector = selector;
    item.object = anObject;
    item.actionName = @"";
    if (_isUndoing) {
        [_redoStack addObject:item];
    } else {
        [_undoStack addObject:item];
        if (!_isRedoing) [_redoStack removeAllObjects];
    }
}

- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))undoHandler {
    if (!target || !undoHandler) return;
    _CRUndoItem *item = [[_CRUndoItem alloc] init];
    item.target = target;
    item.handler = undoHandler;
    item.actionName = @"";
    if (_isUndoing) {
        [_redoStack addObject:item];
    } else {
        [_undoStack addObject:item];
        if (!_isRedoing) [_redoStack removeAllObjects];
    }
}

- (void)setActionName:(NSString *)actionName {
    NSMutableArray<_CRUndoItem *> *stack = _isUndoing ? _redoStack : _undoStack;
    if (stack.count > 0) {
        [stack lastObject].actionName = actionName ? actionName : @"";
    }
}

- (void)undo {
    if (_undoStack.count == 0) return;
    _CRUndoItem *item = [_undoStack lastObject];
    [_undoStack removeLastObject];
    id target = item.target;
    if (target) {
        _isUndoing = YES;
        if (item.handler) {
            item.handler(target);
        } else if (item.selector) {
            IMP imp = class_getMethodImplementation(object_getClass(target), item.selector);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, item.selector, item.object);
        }
        _isUndoing = NO;
    }
}

- (void)redo {
    if (_redoStack.count == 0) return;
    _CRUndoItem *item = [_redoStack lastObject];
    [_redoStack removeLastObject];
    id target = item.target;
    if (target) {
        /* what it registers is for Undo, and leaves the rest of what can be redone */
        _isRedoing = YES;
        if (item.handler) {
            item.handler(target);
        } else if (item.selector) {
            IMP imp = class_getMethodImplementation(object_getClass(target), item.selector);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, item.selector, item.object);
        }
        _isRedoing = NO;
    }
}

- (void)removeAllActions {
    [_undoStack removeAllObjects];
    [_redoStack removeAllObjects];
}

@end

/* --- NSParagraphStyle & NSAttributedString --- */

NSString *const NSFontAttributeName = @"NSFont";
NSString *const NSForegroundColorAttributeName = @"NSColor";
NSString *const NSParagraphStyleAttributeName = @"NSParagraphStyle";

@implementation NSParagraphStyle
+ (NSParagraphStyle *)defaultParagraphStyle {
    return [[NSParagraphStyle alloc] init];
}
@end

@implementation NSMutableParagraphStyle
@end

/* A stretch of characters with the same attributes */
@interface _CRAttributeRun : NSObject {
@public
    NSUInteger length;
    NSDictionary *attributes;
}
@end

@implementation _CRAttributeRun
@end

static _CRAttributeRun *_cr_attribute_run(NSUInteger length, NSDictionary *attributes) {
    _CRAttributeRun *run = [[_CRAttributeRun alloc] init];
    run->length = length;
    run->attributes = attributes;
    return run;
}

@interface NSAttributedString () {
@protected
    NSString *_string;
    NSDictionary *_attributes;               /* of a string which is empty */
    NSMutableArray<_CRAttributeRun *> *_runs; /* cover the string, in order */
}
@end

@implementation NSAttributedString

- (instancetype)initWithString:(NSString *)str {
    return [self initWithString:str attributes:nil];
}

- (instancetype)initWithString:(NSString *)str attributes:(NSDictionary *)attrs {
    self = [super init];
    if (self) {
        _string = str ? [str copy] : @"";
        _attributes = attrs ? [attrs copy] : [NSDictionary dictionary];
        _runs = [NSMutableArray array];
        if (_string.length) [_runs addObject:_cr_attribute_run(_string.length, _attributes)];
    }
    return self;
}

- (NSString *)string { return _string ? _string : @""; }
- (NSDictionary *)attributes {
    if (_runs.count) return _runs[0]->attributes;
    return _attributes ? _attributes : @{};
}
- (NSUInteger)length { return self.string.length; }

/* AppKit raises for an index which is out of range; here there are no attributes and no range */
- (NSDictionary<NSString *, id> *)attributesAtIndex:(NSUInteger)location effectiveRange:(NSRangePointer)range {
    NSUInteger start = 0;
    for (_CRAttributeRun *run in _runs) {
        if (location < start + run->length) {
            if (range) *range = NSMakeRange(start, run->length);
            return run->attributes;
        }
        start += run->length;
    }
    if (range) *range = NSMakeRange((NSUInteger)NSNotFound, 0);
    return @{};
}

@end

@implementation NSMutableAttributedString

- (void)_appendRun:(NSUInteger)length attributes:(NSDictionary *)attributes {
    if (!length) return;
    if (!_runs) _runs = [NSMutableArray array];
    _CRAttributeRun *last = _runs.lastObject;
    if (last && (last->attributes == attributes || [last->attributes isEqual:attributes])) {
        last->length += length;
    } else {
        [_runs addObject:_cr_attribute_run(length, attributes)];
    }
}

- (void)appendAttributedString:(NSAttributedString *)attrString {
    if (!attrString) return;
    NSString *added = attrString.string;
    _string = [self.string stringByAppendingString:added];
    NSUInteger at = 0, length = added.length;
    while (at < length) {
        NSRange range;
        NSDictionary *attributes = [attrString attributesAtIndex:at effectiveRange:&range];
        if (!range.length || range.location == (NSUInteger)NSNotFound) break;
        [self _appendRun:range.length attributes:attributes];
        at = range.location + range.length;
    }
}

- (void)setAttributedString:(NSAttributedString *)attrString {
    NSDictionary *attributes = attrString ? [attrString.attributes copy] : @{};
    /* (the argument may be the receiver) */
    NSMutableAttributedString *copy = [[NSMutableAttributedString alloc] initWithString:@"" attributes:nil];
    if (attrString) [copy appendAttributedString:attrString];
    _string = [copy.string copy];
    _runs = copy->_runs;
    _attributes = attributes;
}

- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range {
    if (!name || !value) return;
    [self addAttributes:@{ name: value } range:range];
}

- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range {
    if (!attrs) return;
    NSUInteger end = range.location + range.length, start = 0;
    NSArray<_CRAttributeRun *> *old = [_runs copy];
    _runs = [NSMutableArray array];
    for (_CRAttributeRun *run in old) {
        NSUInteger runEnd = start + run->length;
        NSUInteger from = range.location > start ? range.location : start;
        NSUInteger to = end < runEnd ? end : runEnd;
        if (from >= to) {
            [self _appendRun:run->length attributes:run->attributes];
        } else {
            NSMutableDictionary *d = [NSMutableDictionary dictionary];
            for (id k in [run->attributes allKeys]) [d setObject:[run->attributes objectForKey:k] forKey:k];
            for (id k in [attrs allKeys]) [d setObject:[attrs objectForKey:k] forKey:k];
            [self _appendRun:from - start attributes:run->attributes];
            [self _appendRun:to - from attributes:[d copy]];
            [self _appendRun:runEnd - to attributes:run->attributes];
        }
        start = runEnd;
    }
}

@end
