/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <ctype.h>
#import <stdarg.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "_CRPlatform.h"

/* The length of the path without its trailing separators; the root ("/", on Windows also "C:/") keeps its own */
static size_t _cr_path_length(const char *s) {
    size_t len = strlen(s);
    while (len > 1 && _cr_is_path_separator(s[len - 1])) {
#ifdef _WIN32
        if (len == 3 && s[1] == ':') break;
#endif
        len--;
    }
    return len;
}

/* Where the last part of the first `len` bytes of `s` begins */
static size_t _cr_path_last_start(const char *s, size_t len) {
    while (len > 0 && !_cr_is_path_separator(s[len - 1])) len--;
    return len;
}

@implementation NSObject

+ (void)load {
}

+ (void)initialize {
}

+ (instancetype)alloc {
    return class_createInstance(self, 0);
}

+ (instancetype)new {
    return [[self alloc] init];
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

- (BOOL)isNotEqualTo:(id)object {
    return ![self isEqual:object];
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

- (id)mutableCopy {
    return [self copy];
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

- (void)performSelectorOnMainThread:(SEL)aSelector withObject:(id)arg waitUntilDone:(BOOL)wait {
    if (!aSelector) return;
    void (^invoke)(void) = ^{
        IMP imp = class_getMethodImplementation(object_getClass(self), aSelector);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(self, aSelector, arg);
        }
    };
    if (wait) {
        invoke();
    } else {
        dispatch_async(dispatch_get_main_queue(), invoke);
    }
}

- (NSString *)description {
    char buf[128];
    snprintf(buf, sizeof(buf), "<%s: %p>", class_getName(object_getClass(self)), (__bridge void *)self);
    return [NSString stringWithUTF8String:buf];
}

@end

/* --- Format helper supporting %@ and standard printf specifiers --- */

typedef struct {
    char *buf;
    size_t len;
    size_t cap;
} _CRStrBuf;

static void _cr_sb_append(_CRStrBuf *sb, const char *s, size_t n) {
    if (!s || n == 0) return;
    if (sb->len + n + 1 > sb->cap) {
        size_t newCap = sb->cap ? sb->cap * 2 : 128;
        while (newCap < sb->len + n + 1) newCap *= 2;
        char *next = (char *)realloc(sb->buf, newCap);
        if (!next) return;
        sb->buf = next;
        sb->cap = newCap;
    }
    memcpy(sb->buf + sb->len, s, n);
    sb->len += n;
    sb->buf[sb->len] = '\0';
}

static NSString *_cr_format_string(NSString *format, va_list ap) {
    if (!format) return @"";
    const char *fmt = [format UTF8String];
    if (!fmt) return @"";

    _CRStrBuf sb = { NULL, 0, 0 };
    _cr_sb_append(&sb, "", 0);

    const char *p = fmt;
    while (*p) {
        if (*p != '%') {
            const char *start = p;
            while (*p && *p != '%') p++;
            _cr_sb_append(&sb, start, (size_t)(p - start));
            continue;
        }
        const char *specStart = p++;
        if (*p == '%') {
            _cr_sb_append(&sb, "%", 1);
            p++;
            continue;
        }
        /* Parse flags, width, precision, length */
        while (*p && strchr("-+ #0", *p)) p++;
        while (*p && isdigit((unsigned char)*p)) p++;
        if (*p == '.') {
            p++;
            while (*p && isdigit((unsigned char)*p)) p++;
        }
        int lCount = 0;
        int isZ = 0;
        if (*p == 'l') {
            lCount++; p++;
            if (*p == 'l') { lCount++; p++; }
        } else if (*p == 'z') {
            isZ = 1; p++;
        } else if (*p == 'h') {
            p++;
            if (*p == 'h') p++;
        }

        char conv = *p;
        if (!conv) break;
        p++;

        if (conv == '@') {
            id obj = va_arg(ap, id);
            const char *desc = obj ? [[obj description] UTF8String] : "(null)";
            _cr_sb_append(&sb, desc, strlen(desc));
            continue;
        }

        char spec[64];
        size_t slen = (size_t)(p - specStart);
        if (slen >= sizeof(spec)) slen = sizeof(spec) - 1;
        memcpy(spec, specStart, slen);
        spec[slen] = '\0';

        char tmp[256];
        int written = 0;
        if (conv == 's') {
            const char *s = va_arg(ap, const char *);
            if (!s) s = "(null)";
            _cr_sb_append(&sb, s, strlen(s));
            continue;
        } else if (conv == 'c') {
            int c = va_arg(ap, int);
            written = snprintf(tmp, sizeof(tmp), spec, c);
        } else if (conv == 'd' || conv == 'i') {
            if (isZ) written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, ssize_t));
            else if (lCount == 2) written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, long long));
            else if (lCount == 1) written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, long));
            else written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, int));
        } else if (conv == 'u' || conv == 'x' || conv == 'X' || conv == 'o') {
            if (isZ) written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, size_t));
            else if (lCount == 2) written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, unsigned long long));
            else if (lCount == 1) written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, unsigned long));
            else written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, unsigned int));
        } else if (conv == 'f' || conv == 'F' || conv == 'e' || conv == 'E' || conv == 'g' || conv == 'G') {
            written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, double));
        } else if (conv == 'p') {
            written = snprintf(tmp, sizeof(tmp), spec, va_arg(ap, void *));
        }
        if (written > 0) {
            _cr_sb_append(&sb, tmp, (size_t)written);
        }
    }

    NSString *result = sb.buf ? [NSString stringWithUTF8String:sb.buf] : @"";
    free(sb.buf);
    return result;
}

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

+ (instancetype)string {
    return @"";
}

+ (instancetype)stringWithUTF8String:(const char *)nullTerminatedCString {
    return [[_NSHeapString alloc] initWithUTF8String:nullTerminatedCString];
}

+ (instancetype)stringWithString:(NSString *)string {
    return [self stringWithUTF8String:string ? [string UTF8String] : ""];
}

- (id)mutableCopy {
    return [NSMutableString stringWithUTF8String:[self UTF8String]];
}

+ (instancetype)stringWithFormat:(NSString *)format, ... {
    va_list ap;
    va_start(ap, format);
    NSString *res = _cr_format_string(format, ap);
    va_end(ap);
    return res;
}

- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString {
    return [[_NSHeapString alloc] initWithUTF8String:nullTerminatedCString];
}

- (instancetype)initWithString:(NSString *)aString {
    return [[_NSHeapString alloc] initWithUTF8String:aString ? [aString UTF8String] : ""];
}

- (const char *)UTF8String {
    return "";
}

- (NSUInteger)length {
    return 0;
}

- (NSString *)description {
    return self;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (!object || ![object isKindOfClass:[NSString class]]) return NO;
    return [self isEqualToString:(NSString *)object];
}

- (BOOL)isEqualToString:(NSString *)aString {
    if (!aString) return NO;
    if (self == aString) return YES;
    return strcmp([self UTF8String], [aString UTF8String]) == 0;
}

- (NSUInteger)hash {
    const unsigned char *s = (const unsigned char *)[self UTF8String];
    uint64_t h = 1469598103934665603ULL;
    while (*s) {
        h ^= (uint64_t)(*s++);
        h *= 1099511628211ULL;
    }
    return (NSUInteger)h;
}

- (NSComparisonResult)compare:(NSString *)string {
    if (!string) return NSOrderedDescending;
    int cmp = strcmp([self UTF8String], [string UTF8String]);
    if (cmp < 0) return NSOrderedAscending;
    if (cmp > 0) return NSOrderedDescending;
    return NSOrderedSame;
}

- (BOOL)hasPrefix:(NSString *)str {
    if (!str) return NO;
    const char *a = [self UTF8String];
    const char *b = [str UTF8String];
    size_t blen = strlen(b);
    return strncmp(a, b, blen) == 0;
}

- (BOOL)hasSuffix:(NSString *)str {
    if (!str) return NO;
    const char *a = [self UTF8String];
    const char *b = [str UTF8String];
    size_t alen = strlen(a);
    size_t blen = strlen(b);
    if (blen > alen) return NO;
    return strcmp(a + alen - blen, b) == 0;
}

- (NSRange)rangeOfString:(NSString *)searchString {
    if (!searchString) return NSMakeRange((NSUInteger)NSNotFound, 0);
    const char *a = [self UTF8String];
    const char *b = [searchString UTF8String];
    size_t blen = strlen(b);
    if (blen == 0) return NSMakeRange((NSUInteger)NSNotFound, 0);
    const char *found = strstr(a, b);
    if (!found) return NSMakeRange((NSUInteger)NSNotFound, 0);
    return NSMakeRange((NSUInteger)(found - a), blen);
}

- (unichar)characterAtIndex:(NSUInteger)index {
    const char *s = [self UTF8String];
    if (!s) return 0;
    size_t len = strlen(s);
    if (index >= len) return 0;
    return (unichar)(unsigned char)s[index];
}

- (instancetype)initWithData:(NSData *)data encoding:(NSUInteger)encoding {
    (void)encoding;
    if (!data || !data.bytes || data.length == 0) {
        return [self initWithUTF8String:""];
    }
    char *buf = (char *)malloc(data.length + 1);
    if (!buf) return nil;
    memcpy(buf, data.bytes, data.length);
    buf[data.length] = '\0';
    /* A byte order mark at the start is not part of the text */
    const char *text = buf;
    if (data.length >= 3 && (unsigned char)buf[0] == 0xEF && (unsigned char)buf[1] == 0xBB && (unsigned char)buf[2] == 0xBF) {
        text += 3;
    }
    NSString *res = [self initWithUTF8String:text];
    free(buf);
    return res;
}

- (NSData *)dataUsingEncoding:(NSUInteger)encoding {
    (void)encoding;
    const char *s = [self UTF8String];
    if (!s) return [NSData data];
    return [NSData dataWithBytes:s length:strlen(s)];
}

+ (instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSUInteger)enc error:(NSError **)error {
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:260 userInfo:nil];
        return nil;
    }
    return [[self alloc] initWithData:d encoding:enc];
}

- (NSString *)stringByAppendingFormat:(NSString *)format, ... {
    va_list ap;
    va_start(ap, format);
    NSString *tail = _cr_format_string(format, ap);
    va_end(ap);
    return [self stringByAppendingString:tail];
}

- (NSString *)stringByAppendingPathExtension:(NSString *)str {
    if (!str || str.length == 0) return [self copy];
    return [NSString stringWithFormat:@"%@.%@", self, str];
}

- (NSComparisonResult)caseInsensitiveCompare:(NSString *)string {
    if (!string) return NSOrderedDescending;
    int r = strcasecmp([self UTF8String], [string UTF8String]);
    if (r < 0) return NSOrderedAscending;
    if (r > 0) return NSOrderedDescending;
    return NSOrderedSame;
}

- (NSComparisonResult)localizedStandardCompare:(NSString *)string {
    return [self caseInsensitiveCompare:string];
}

- (NSUInteger)lengthOfBytesUsingEncoding:(NSUInteger)enc {
    (void)enc;
    const char *s = [self UTF8String];
    return s ? (NSUInteger)strlen(s) : 0;
}

- (NSString *)substringFromIndex:(NSUInteger)from {
    const char *s = [self UTF8String];
    size_t len = strlen(s);
    if (from >= len) return @"";
    return [NSString stringWithUTF8String:s + from];
}

- (NSString *)substringToIndex:(NSUInteger)to {
    return [self substringWithRange:NSMakeRange(0, to)];
}

- (NSString *)substringWithRange:(NSRange)range {
    const char *s = [self UTF8String];
    size_t len = strlen(s);
    if (range.location >= len || range.length == 0) return @"";
    size_t n = range.length;
    if (range.location + n > len) n = len - range.location;
    char *buf = (char *)malloc(n + 1);
    if (!buf) return @"";
    memcpy(buf, s + range.location, n);
    buf[n] = '\0';
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (NSString *)stringByAppendingString:(NSString *)aString {
    const char *a = [self UTF8String];
    const char *b = aString ? [aString UTF8String] : "";
    size_t al = strlen(a), bl = strlen(b);
    char *buf = (char *)malloc(al + bl + 1);
    if (!buf) return @"";
    memcpy(buf, a, al);
    memcpy(buf + al, b, bl + 1);
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (NSString *)stringByAppendingPathComponent:(NSString *)str {
    if (!str || str.length == 0) return [self copy];
    const char *a = [self UTF8String];
    const char *b = [str UTF8String];
    size_t al = strlen(a);
    while (al > 1 && _cr_is_path_separator(a[al - 1])) al--;
    while (_cr_is_path_separator(*b)) b++;
    size_t bl = strlen(b);
    if (al == 0) return [NSString stringWithUTF8String:b];
    int needSlash = !_cr_is_path_separator(a[al - 1]);
    char *buf = (char *)malloc(al + (size_t)needSlash + bl + 1);
    if (!buf) return @"";
    memcpy(buf, a, al);
    if (needSlash) buf[al] = '/';
    memcpy(buf + al + needSlash, b, bl + 1);
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (NSString *)lastPathComponent {
    const char *s = [self UTF8String];
    size_t len = _cr_path_length(s);
    if (len == 0) return @"";
    if (len == 1 && _cr_is_path_separator(s[0])) return @"/";
#ifdef _WIN32
    if (len == 3 && s[1] == ':' && _cr_is_path_separator(s[2])) return [self substringToIndex:2];
#endif
    size_t start = _cr_path_last_start(s, len);
    return [self substringWithRange:NSMakeRange(start, len - start)];
}

- (NSString *)pathExtension {
    NSString *last = [self lastPathComponent];
    const char *s = [last UTF8String];
    const char *dot = strrchr(s, '.');
    if (!dot || dot == s || dot[1] == '\0') return @"";
    return [NSString stringWithUTF8String:dot + 1];
}

- (NSString *)stringByDeletingLastPathComponent {
    const char *s = [self UTF8String];
    size_t len = _cr_path_length(s);
    size_t start = _cr_path_last_start(s, len);
    if (start == 0) return @"";
    if (start == 1) return [self substringToIndex:1];
#ifdef _WIN32
    /* "C:/" and not "C:", which is the current directory of the drive */
    if (start == 3 && s[1] == ':') return [self substringToIndex:3];
#endif
    return [self substringToIndex:start - 1];
}

- (NSString *)stringByDeletingPathExtension {
    const char *s = [self UTF8String];
    const char *dot = strrchr(s, '.');
    if (!dot || (size_t)(dot - s) < _cr_path_last_start(s, strlen(s)) || dot == s) return [self copy];
    return [self substringToIndex:(NSUInteger)(dot - s)];
}

- (NSString *)lowercaseString {
    const char *s = [self UTF8String];
    size_t len = strlen(s);
    char *buf = (char *)malloc(len + 1);
    if (!buf) return @"";
    for (size_t i = 0; i < len; i++) buf[i] = (char)tolower((unsigned char)s[i]);
    buf[len] = '\0';
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (NSString *)uppercaseString {
    const char *s = [self UTF8String];
    size_t len = strlen(s);
    char *buf = (char *)malloc(len + 1);
    if (!buf) return @"";
    for (size_t i = 0; i < len; i++) buf[i] = (char)toupper((unsigned char)s[i]);
    buf[len] = '\0';
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (int)intValue { return atoi([self UTF8String]); }
- (NSInteger)integerValue { return (NSInteger)strtoll([self UTF8String], NULL, 10); }
- (double)doubleValue { return strtod([self UTF8String], NULL); }
- (float)floatValue { return (float)strtod([self UTF8String], NULL); }
- (BOOL)boolValue {
    const char *s = [self UTF8String];
    while (*s == ' ' || *s == '\t') s++;
    return (*s == 'Y' || *s == 'y' || *s == 'T' || *s == 't' || (*s >= '1' && *s <= '9'));
}

- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set {
    (void)set;
    const char *s = [self UTF8String];
    if (!s) return @"";
    size_t start = 0;
    size_t end = strlen(s);
    while (start < end && (s[start] == ' ' || s[start] == '\t' || s[start] == '\n' || s[start] == '\r')) {
        start++;
    }
    while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\n' || s[end - 1] == '\r')) {
        end--;
    }
    return [self substringWithRange:NSMakeRange(start, end - start)];
}

- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)target withString:(NSString *)replacement {
    if (!target || target.length == 0) return [self copy];
    const char *s = [self UTF8String];
    const char *t = [target UTF8String];
    const char *r = replacement ? [replacement UTF8String] : "";
    size_t tlen = strlen(t), rlen = strlen(r);

    _CRStrBuf sb = { NULL, 0, 0 };
    _cr_sb_append(&sb, "", 0);
    const char *p = s;
    const char *hit;
    while ((hit = strstr(p, t)) != NULL) {
        _cr_sb_append(&sb, p, (size_t)(hit - p));
        _cr_sb_append(&sb, r, rlen);
        p = hit + tlen;
    }
    _cr_sb_append(&sb, p, strlen(p));
    NSString *res = sb.buf ? [NSString stringWithUTF8String:sb.buf] : @"";
    free(sb.buf);
    return res;
}

- (NSArray<NSString *> *)componentsSeparatedByString:(NSString *)separator {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    const char *s = [self UTF8String];
    const char *sep = separator ? [separator UTF8String] : "";
    size_t seplen = strlen(sep);
    if (seplen == 0) {
        [parts addObject:[self copy]];
        return parts;
    }
    const char *p = s;
    const char *hit;
    while ((hit = strstr(p, sep)) != NULL) {
        size_t n = (size_t)(hit - p);
        char *buf = (char *)malloc(n + 1);
        if (buf) {
            memcpy(buf, p, n);
            buf[n] = '\0';
            [parts addObject:[NSString stringWithUTF8String:buf]];
            free(buf);
        }
        p = hit + seplen;
    }
    [parts addObject:[NSString stringWithUTF8String:p]];
    return parts;
}

@end

@implementation NSMutableString {
    char *_buf;
    size_t _len;
    size_t _cap;
}

+ (instancetype)string {
    return [self stringWithCapacity:32];
}

+ (instancetype)stringWithCapacity:(NSUInteger)capacity {
    NSMutableString *ms = [[self alloc] init];
    if (ms) {
        size_t cap = capacity > 16 ? (size_t)capacity + 1 : 32;
        ms->_buf = (char *)calloc(1, cap);
        ms->_cap = cap;
        ms->_len = 0;
    }
    return ms;
}

/* The NSString constructors return immutable strings; these keep the class, so appendFormat: works on the result */
+ (instancetype)stringWithUTF8String:(const char *)nullTerminatedCString {
    NSMutableString *ms = [self stringWithCapacity:nullTerminatedCString ? strlen(nullTerminatedCString) : 0];
    [ms appendString:[NSString stringWithUTF8String:nullTerminatedCString ?: ""]];
    return ms;
}

+ (instancetype)stringWithString:(NSString *)string {
    NSMutableString *ms = [self stringWithCapacity:0];
    [ms appendString:string];
    return ms;
}

+ (instancetype)stringWithFormat:(NSString *)format, ... {
    va_list ap;
    va_start(ap, format);
    NSString *s = _cr_format_string(format, ap);
    va_end(ap);
    NSMutableString *ms = [self stringWithCapacity:0];
    [ms appendString:s];
    return ms;
}

- (instancetype)initWithString:(NSString *)aString {
    self = [self init];
    [self appendString:aString];
    return self;
}

- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString {
    self = [self init];
    if (nullTerminatedCString) [self appendString:[NSString stringWithUTF8String:nullTerminatedCString]];
    return self;
}

- (void)dealloc {
    free(_buf);
}

- (const char *)UTF8String {
    return _buf ? _buf : "";
}

- (NSUInteger)length {
    return (NSUInteger)_len;
}

- (void)_ensureCapacity:(size_t)needed {
    if (needed <= _cap) return;
    size_t newCap = _cap ? _cap * 2 : 32;
    while (newCap < needed) newCap *= 2;
    char *next = (char *)realloc(_buf, newCap);
    if (next) {
        _buf = next;
        _cap = newCap;
    }
}

- (void)appendString:(NSString *)aString {
    if (!aString) return;
    const char *s = [aString UTF8String];
    size_t slen = strlen(s);
    [self _ensureCapacity:_len + slen + 1];
    if (_buf) {
        memcpy(_buf + _len, s, slen + 1);
        _len += slen;
    }
}

- (void)appendFormat:(NSString *)format, ... {
    va_list ap;
    va_start(ap, format);
    NSString *s = _cr_format_string(format, ap);
    va_end(ap);
    [self appendString:s];
}

- (void)setString:(NSString *)aString {
    _len = 0;
    if (_buf) _buf[0] = '\0';
    [self appendString:aString];
}

- (id)copy {
    return [NSString stringWithUTF8String:[self UTF8String]];
}

@end

#ifdef CR_RUNTIME_APPLE
/* Clang -fobjc-runtime=macosx -fno-constant-cfstrings emits a literal as { Class isa; const char *data; int length; }
 * (the ivars declared in NSString.h): the bytes of the literal as UTF-8 and their count. A string with characters
 * beyond ASCII has more bytes than characters: its length is the number of bytes, as for the strings made by
 * stringWithUTF8String: (_NSHeapString). */
@implementation NSConstantString

- (const char *)UTF8String {
    return _data ? _data : "";
}

- (NSUInteger)length {
    return (NSUInteger)_length;
}

- (id)copy {
    return self;
}

@end
#else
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
    if (!_data) return "";
    /* Clang gnustep-2.0 NSConstantString flags: 0=ASCII, 1=UTF-8, 2=UTF-16, 3=UTF-32 */
    uint32_t enc = _flags & 0x3;
    if (enc == 2) {
        static _Thread_local char ring[16][1024]; /* per thread: others may be in here */
        static _Thread_local unsigned int slot = 0;
        char *out = ring[slot++ & 15];
        const uint16_t *u16 = (const uint16_t *)_data;
        size_t pos = 0;
        for (uint32_t i = 0; i < _length && pos + 5 < sizeof(ring[0]); i++) {
            uint32_t cp = u16[i];
            if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < _length) {
                uint32_t low = u16[i + 1];
                if (low >= 0xDC00 && low <= 0xDFFF) {
                    cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                    i++;
                }
            }
            if (cp < 0x80) {
                out[pos++] = (char)cp;
            } else if (cp < 0x800) {
                out[pos++] = (char)(0xC0 | (cp >> 6));
                out[pos++] = (char)(0x80 | (cp & 0x3F));
            } else if (cp < 0x10000) {
                out[pos++] = (char)(0xE0 | (cp >> 12));
                out[pos++] = (char)(0x80 | ((cp >> 6) & 0x3F));
                out[pos++] = (char)(0x80 | (cp & 0x3F));
            } else {
                out[pos++] = (char)(0xF0 | (cp >> 18));
                out[pos++] = (char)(0x80 | ((cp >> 12) & 0x3F));
                out[pos++] = (char)(0x80 | ((cp >> 6) & 0x3F));
                out[pos++] = (char)(0x80 | (cp & 0x3F));
            }
        }
        out[pos] = '\0';
        return out;
    }
    return _data;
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
    static _Thread_local char ring[16][16]; /* per thread: others may be in here */
    static _Thread_local unsigned int slot = 0;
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
#endif /* CR_RUNTIME_APPLE */

void NSLog(NSString *format, ...) {
    if (!format) return;
    va_list ap;
    va_start(ap, format);
    NSString *msg = _cr_format_string(format, ap);
    va_end(ap);
    fprintf(stderr, "%s\n", [msg UTF8String]);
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
        return (SEL _Nonnull)NULL;     /* Apple's header says the result is nonnull; this returns NULL for nil */
    }
    return sel_registerName([aSelectorName UTF8String]);
}

NSString *NSStringFromSelector(SEL aSelector) {
    if (!aSelector) {
        return nil;
    }
    return [NSString stringWithUTF8String:sel_getName(aSelector)];
}
