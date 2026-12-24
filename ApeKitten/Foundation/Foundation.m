/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <ctype.h>
#import <limits.h>
#import <math.h>
#import <stdarg.h>
#import <stddef.h>
#import <stdint.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <pthread.h>
#import "_CRPlatform.h"
#import "_CRUtf.h"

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

/* The path as Foundation's path methods return it: a run of separators is one (the first of the run), the trailing one
   goes (the root stays); on Windows the "//" of a network path stays. A copy, to be freed; its length in *length. */
static char *_cr_path_tidy(const char *s, size_t *length) {
    size_t n = strlen(s), out = 0;
    char *tidy = (char *)malloc(n + 1);
    if (!tidy) return NULL;
    size_t i = 0;
#ifdef _WIN32
    if (n > 2 && _cr_is_path_separator(s[0]) && _cr_is_path_separator(s[1]) && !_cr_is_path_separator(s[2])) {
        tidy[out++] = s[0];
        tidy[out++] = s[1];
        i = 2;
    }
#endif
    for (; i < n; i++) {
        if (_cr_is_path_separator(s[i]) && out > 0 && _cr_is_path_separator(tidy[out - 1])) continue;
        tidy[out++] = s[i];
    }
    tidy[out] = 0;
    out = _cr_path_length(tidy);
    tidy[out] = 0;
    *length = out;
    return tidy;
}

@implementation NSObject

+ (void)load {
}

+ (void)initialize {
}

+ (instancetype)alloc {
    return class_createInstance(self, 0);
}

+ (instancetype)allocWithZone:(NSZone *)zone {
    (void)zone;
    return [self alloc];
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

/* (an object without the method ends the program in the runtime, see NSObject.h) */
- (id)copy {
    return [(id<NSCopying>)self copyWithZone:nil];
}

- (id)mutableCopy {
    return [(id<NSMutableCopying>)self mutableCopyWithZone:nil];
}

+ (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

+ (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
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
    /* What a method without an object result (void, a number) leaves in the register is no object: ARC would retain it,
       here and in the caller. A method whose types are not known is taken for one which returns an object. */
    const char *type = class_getMethodTypeEncoding(object_getClass(self), aSelector);
    while (type && *type && strchr("rnNoORVA", *type)) {
        type++;
    }
    if (type && *type && *type != '@' && *type != '#') {
        ((void (*)(id, SEL, id))(void *)imp)(self, aSelector, object);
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
    return [NSString stringWithFormat:@"<%s: %p>", class_getName(object_getClass(self)), (__bridge void *)self];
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

static void _cr_sb_append_repeated(_CRStrBuf *sb, char c, size_t count) {
    char part[64];
    memset(part, c, sizeof(part));
    while (count > 0) {
        size_t n = count < sizeof(part) ? count : sizeof(part);
        _cr_sb_append(sb, part, n);
        count -= n;
    }
}

/* One conversion: what stands between the "%" and its letter */
typedef struct {
    BOOL left, plus, space, alternate, zeros; /* the flags "-+ #0" */
    int width;                                /* 0: none */
    int precision;                            /* negative: none */
    BOOL negativeWidth, negativePrecision;    /* the argument for "*" was negative */
    BOOL bareDot;                             /* a "." without a number (the precision is 0) */
} _CRFormatSpec;

/* A pointer as "%p" writes it on macOS: "0x" and lower case digits, NULL is "0x0". (The printf of the C library differs:
   MSVCRT's has upper case digits without "0x", glibc's writes "(nil)".) */
static void _cr_sb_append_pointer(_CRStrBuf *sb, const _CRFormatSpec *spec, const void *pointer) {
    char digits[24];
    size_t count = (size_t)snprintf(digits, sizeof(digits), "%llx", (unsigned long long)(uintptr_t)pointer);
    size_t precision = spec->precision > 0 ? (size_t)spec->precision : 0;
    size_t zeroCount = precision > count ? precision - count : 0;
    size_t used = 2 + zeroCount + count;
    size_t padding = (size_t)spec->width > used ? (size_t)spec->width - used : 0;
    if (spec->zeros && !spec->left) {
        zeroCount += padding;
        padding = 0;
    }
    if (!spec->left) _cr_sb_append_repeated(sb, ' ', padding);
    _cr_sb_append(sb, "0x", 2);
    _cr_sb_append_repeated(sb, '0', zeroCount);
    _cr_sb_append(sb, digits, count);
    if (spec->left) _cr_sb_append_repeated(sb, ' ', padding);
}

typedef int (*_CRPrintFunction)(char *buffer, size_t size, const char *format, va_list ap);

/* Appends what the C library's printf writes, however long it is */
static void _cr_sb_append_printf(_CRStrBuf *sb, _CRPrintFunction print, const char *format, ...) {
    char fixed[256];
    va_list ap;
    va_start(ap, format);
    int length = print(fixed, sizeof(fixed), format, ap);
    va_end(ap);
    if (length < 0) return;
    if ((size_t)length < sizeof(fixed)) {
        _cr_sb_append(sb, fixed, (size_t)length);
        return;
    }
    char *text = (char *)malloc((size_t)length + 1);
    if (!text) return;
    va_start(ap, format);
    int written = print(text, (size_t)length + 1, format, ap);
    va_end(ap);
    if (written == length) _cr_sb_append(sb, text, (size_t)length);
    free(text);
}

/* The format of one number for the C library, which gets the width and the precision (negative: none) as arguments */
static void _cr_number_format(char out[16], const _CRFormatSpec *spec, const char *length, char conv) {
    char *o = out;
    *o++ = '%';
    if (spec->left) *o++ = '-';
    if (spec->plus) *o++ = '+';
    if (spec->space) *o++ = ' ';
    if (spec->alternate) *o++ = '#';
    if (spec->zeros) *o++ = '0';
    *o++ = '*';
    *o++ = '.';
    *o++ = '*';
    while (*length) *o++ = *length++;
    *o++ = conv;
    *o = '\0';
}

/* The text of %s and %S, padded with spaces to the width (in UTF-16 units, as the length of a string) */
static void _cr_sb_append_padded(_CRStrBuf *sb, const _CRFormatSpec *spec, const char *text, size_t n) {
    size_t width = spec->negativeWidth ? 0 : (size_t)spec->width;
    size_t used = width ? cr_utf8_utf16_len(text, n) : 0;
    size_t padding = width > used ? width - used : 0;
    if (!spec->left) _cr_sb_append_repeated(sb, ' ', padding);
    _cr_sb_append(sb, text, n);
    if (spec->left) _cr_sb_append_repeated(sb, ' ', padding);
}

/* %s: UTF-8. The precision counts bytes, and no more than that are read; a character which it would cut is left out. */
static void _cr_sb_append_c_string(_CRStrBuf *sb, const _CRFormatSpec *spec, const char *s) {
    if (!s) {
        _cr_sb_append(sb, "(null)", 6);
        return;
    }
    size_t n = 0;
    if (spec->precision < 0 || spec->bareDot) {
        n = strlen(s);
    } else {
        size_t limit = (size_t)spec->precision;
        while (n < limit && s[n]) n++;
        if (n == limit) {
            size_t lead = n;
            while (lead > 0 && n - lead < 3 && ((unsigned char)s[lead - 1] & 0xC0) == 0x80) lead--;
            if (lead > 0) {
                unsigned char c = (unsigned char)s[lead - 1];
                size_t needed = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1;
                if (needed > n - lead + 1) n = lead - 1;
            }
        }
    }
    _cr_sb_append_padded(sb, spec, s, n);
}

/* %S: UTF-16, the precision counts units */
static void _cr_sb_append_utf16_string(_CRStrBuf *sb, const _CRFormatSpec *spec, const unichar *s) {
    if (!s) {
        _cr_sb_append(sb, "(null)", 6);
        return;
    }
    size_t n = 0;
    if (!spec->negativePrecision) {
        size_t limit = spec->precision < 0 || spec->bareDot ? SIZE_MAX : (size_t)spec->precision;
        while (n < limit && s[n]) n++;
    }
    size_t size = n * 3; /* a unit is at most three bytes */
    char *text = (char *)malloc(size + 1);
    if (!text) return;
    size = cr_utf16_to_utf8(s, n, text, size + 1);
    _cr_sb_append_padded(sb, spec, text, size);
    free(text);
}

static size_t _cr_encode_utf8(uint32_t c, char out[4]) {
    if (c < 0x80) {
        out[0] = (char)c;
        return 1;
    }
    if (c < 0x800) {
        out[0] = (char)(0xC0 | (c >> 6));
        out[1] = (char)(0x80 | (c & 0x3F));
        return 2;
    }
    if (c < 0x10000) {
        out[0] = (char)(0xE0 | (c >> 12));
        out[1] = (char)(0x80 | ((c >> 6) & 0x3F));
        out[2] = (char)(0x80 | (c & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (c >> 18));
    out[1] = (char)(0x80 | ((c >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((c >> 6) & 0x3F));
    out[3] = (char)(0x80 | (c & 0x3F));
    return 4;
}

/* The number at *text, which moves behind it; a huge one is capped, so that it does not overflow */
static int _cr_format_number(const char **text) {
    int number = 0;
    for (; isdigit((unsigned char)**text); (*text)++) {
        if (number < 100000000) number = number * 10 + (**text - '0');
    }
    return number;
}

/* As Apple's stringWithFormat:, also where that differs from the printf of C (checked against macOS 27):
   - %@ ignores the width and the precision (a "*" takes its argument);
   - %s and %S: a negative width for "*" pads nothing, the 0 flag pads with spaces, a "." without a number is no
     precision, "(null)" for NULL is neither padded nor cut; %S with a negative precision for "*" is empty;
   - %C ignores the width; two in a row can be the halves of one character. Half a character alone becomes U+FFFD, and
     U+0000 adds nothing (see the storage of strings below);
   - what is no conversion is written without its "%", and takes no argument; an unfinished one at the end is left out;
   - %n writes nothing, not to its argument either.
   Not supported: positional arguments ("%2$d"). */
static NSString *_cr_format_string(NSString *format, va_list ap) {
    if (!format) return @"";
    const char *fmt = [format UTF8String];
    if (!fmt) return @"";

    _CRStrBuf sb = { NULL, 0, 0 };
    /* the first half of a character which %C wrote (as U+FFFD), and the length of the text after it */
    uint32_t highSurrogate = 0;
    size_t highSurrogateEnd = 0;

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
        _CRFormatSpec spec = { .precision = -1 };
        for (; *p && strchr("-+ #0", *p); p++) {
            if (*p == '-') spec.left = YES;
            else if (*p == '+') spec.plus = YES;
            else if (*p == ' ') spec.space = YES;
            else if (*p == '#') spec.alternate = YES;
            else spec.zeros = YES;
        }
        if (*p == '*') {
            p++;
            spec.width = va_arg(ap, int);
            if (spec.width < 0) {
                spec.negativeWidth = YES;
                spec.left = YES;
                spec.width = spec.width == INT_MIN ? INT_MAX : -spec.width;
            }
        } else {
            spec.width = _cr_format_number(&p);
        }
        if (*p == '.') {
            p++;
            if (*p == '*') {
                p++;
                spec.precision = va_arg(ap, int);
                if (spec.precision < 0) {
                    spec.negativePrecision = YES;
                    spec.precision = -1;
                }
            } else {
                spec.bareDot = !isdigit((unsigned char)*p);
                spec.precision = _cr_format_number(&p);
            }
        }
        /* the size of the argument: 'H' for hh, 'q' for ll, q, j and L (which is a long double for %f), or the letter */
        char size = 0;
        if (*p == 'h' || *p == 'l') {
            size = *p++;
            if (*p == size) {
                size = size == 'h' ? 'H' : 'q';
                p++;
            }
        } else if (*p == 'z' || *p == 't') {
            size = *p++;
        } else if (*p == 'q' || *p == 'j' || *p == 'L') {
            size = 'q';
            p++;
        }
        BOOL longDouble = p[-1] == 'L';

        char conv = *p;
        if (!conv) break;
        p++;
        if (conv == 'D' || conv == 'U' || conv == 'O') {
            size = 'l';
            conv = (char)tolower(conv);
        }

        /* with a precision the 0 flag does not count for integers (the C library of Wine does not know that) */
        if (spec.precision >= 0 && strchr("diuxXo", conv)) spec.zeros = NO;

        char numberFormat[16];
        switch (conv) {
        case '@': {
            id obj = va_arg(ap, id);
            __attribute__((objc_precise_lifetime)) NSString *description = [obj description];
            const char *text = description.UTF8String;
            if (!text) text = "(null)";
            _cr_sb_append(&sb, text, strlen(text));
            break;
        }
        case 's':
            _cr_sb_append_c_string(&sb, &spec, va_arg(ap, const char *));
            break;
        case 'S':
            _cr_sb_append_utf16_string(&sb, &spec, va_arg(ap, const unichar *));
            break;
        case 'C': {
            uint32_t c = (uint32_t)va_arg(ap, int) & 0xFFFF;
            char text[4];
            if (c >= 0xDC00 && c <= 0xDFFF && highSurrogate && sb.len == highSurrogateEnd) {
                sb.len -= 3; /* the U+FFFD of the first half */
                c = 0x10000 + ((highSurrogate - 0xD800) << 10) + (c - 0xDC00);
                highSurrogate = 0;
                _cr_sb_append(&sb, text, _cr_encode_utf8(c, text));
            } else if (c >= 0xD800 && c <= 0xDFFF) {
                _cr_sb_append(&sb, text, _cr_encode_utf8(0xFFFD, text));
                highSurrogate = c < 0xDC00 ? c : 0;
                highSurrogateEnd = sb.len;
            } else if (c) {
                _cr_sb_append(&sb, text, _cr_encode_utf8(c, text));
            }
            break;
        }
        case 'c': {
            /* the characters 0 to 255 */
            uint32_t c = (uint32_t)va_arg(ap, int) & (size == 'l' ? 0xFFFF : 0xFF);
            char text[4];
            size_t padding = spec.width > 1 ? (size_t)spec.width - 1 : 0;
            if (!spec.left) _cr_sb_append_repeated(&sb, spec.zeros ? '0' : ' ', padding);
            if (c) _cr_sb_append(&sb, text, _cr_encode_utf8(c, text));
            if (spec.left) _cr_sb_append_repeated(&sb, ' ', padding);
            break;
        }
        case 'd':
        case 'i': {
            long long value;
            if (size == 'q') value = va_arg(ap, long long);
            else if (size == 'l') value = va_arg(ap, long);
            else if (size == 'z') value = va_arg(ap, ssize_t);
            else if (size == 't') value = va_arg(ap, ptrdiff_t);
            else value = va_arg(ap, int);
            if (size == 'h') value = (short)value;
            else if (size == 'H') value = (signed char)value;
            _cr_number_format(numberFormat, &spec, "ll", conv);
            _cr_sb_append_printf(&sb, vsnprintf, numberFormat, spec.width, spec.precision, value);
            break;
        }
        case 'u':
        case 'x':
        case 'X':
        case 'o': {
            unsigned long long value;
            if (size == 'q') value = va_arg(ap, unsigned long long);
            else if (size == 'l') value = va_arg(ap, unsigned long);
            else if (size == 'z') value = va_arg(ap, size_t);
            else if (size == 't') value = (size_t)va_arg(ap, ptrdiff_t);
            else value = va_arg(ap, unsigned int);
            if (size == 'h') value = (unsigned short)value;
            else if (size == 'H') value = (unsigned char)value;
            _cr_number_format(numberFormat, &spec, "ll", conv);
            _cr_sb_append_printf(&sb, vsnprintf, numberFormat, spec.width, spec.precision, value);
            break;
        }
        case 'f':
        case 'F':
        case 'e':
        case 'E':
        case 'g':
        case 'G':
        case 'a':
        case 'A':
            if (longDouble) {
                long double value = va_arg(ap, long double);
                if (!isfinite(value)) spec.zeros = NO; /* "  inf", in every C library */
                _cr_number_format(numberFormat, &spec, "L", conv);
                _cr_sb_append_printf(&sb, _CRPlatformVsnprintfLongDouble, numberFormat, spec.width, spec.precision, value);
            } else {
                double value = va_arg(ap, double);
                if (!isfinite(value)) spec.zeros = NO;
                _cr_number_format(numberFormat, &spec, "", conv);
                _cr_sb_append_printf(&sb, _CRPlatformVsnprintf, numberFormat, spec.width, spec.precision, value);
            }
            break;
        case 'p':
            _cr_sb_append_pointer(&sb, &spec, va_arg(ap, void *));
            break;
        case 'n':
            (void)va_arg(ap, void *);
            break;
        default:
            _cr_sb_append(&sb, specStart + 1, (size_t)(p - specStart - 1));
            break;
        }
    }

    NSString *result = sb.buf ? [NSString stringWithUTF8String:sb.buf] : @"";
    free(sb.buf);
    return result;
}

/* ---- The UTF-16 view of the UTF-8 storage ----
 *
 * Strings are stored as UTF-8 (NUL terminated, valid: the heap strings sanitize their input at creation, ill-formed
 * subparts become U+FFFD as in _CRUtf.h), but NSString's length, indices and ranges count UTF-16 code units like
 * Apple's Foundation; UTF8String, lengthOfBytesUsingEncoding:NSUTF8StringEncoding and dataUsingEncoding: are bytes.
 * Embedded U+0000 is not representable (the storage is a C string): it ends the text.
 *
 * Every string class fills a _CRStrData (bytes, byte length, UTF-16 length, ASCII flag) from values it keeps:
 *  - ASCII strings (the common case): UTF-16 index == byte offset, nothing else is needed;
 *  - other strings: a CRUtfIndex (a checkpoint every 64 units), built lazily on the first indexed access and then
 *    cached in the string. Immutable strings publish it with a compare-and-swap (the loser of a race frees its own
 *    copy), so several threads may index one string; NSMutableString drops it on every mutation (it is not thread safe,
 *    as on Apple's side).
 * The last-access cache (CRUtfCursor) of sequential characterAtIndex: loops is per thread, tagged with the serial number
 * of the index it belongs to, so it is never used for another string or for an index which was rebuilt. */
typedef struct {
    CRUtfIndex idx;
    uint64_t serial;
} _CRStrIdx;

typedef struct {
    const char *s;          /* the bytes, NUL terminated */
    size_t n;               /* byte length */
    size_t u16;             /* length in UTF-16 units */
    int ascii;
    const CRUtfIndex *idx;  /* set for ASCII strings, and when an index was asked for and could be built */
    uint64_t serial;        /* of the shared index; 0: none (no cursor) */
    CRUtfIndex local;       /* the ASCII index, or a temporary one (own) */
    int own;
} _CRStrData;

static uint64_t _cr_idx_serials;

static void _cr_data_init(_CRStrData *d, const char *s, size_t n, size_t u16, int ascii) {
    memset(d, 0, sizeof(*d));
    d->s = s ? s : "";
    d->n = n;
    d->u16 = u16;
    d->ascii = ascii;
    if (ascii) {
        d->local.byte_len = n;
        d->local.utf16_len = n;
        d->local.ascii = 1;
        d->idx = &d->local;
    }
}

static void _cr_data_release(_CRStrData *d) {
    if (d->own) {
        cr_utf_index_free(&d->local);
        d->own = 0;
    }
}

/* The shared, lazily built index in *slot (a non ASCII string only); NULL when it cannot be built (out of memory) */
static _CRStrIdx *_cr_idx_get(void **slot, const char *s, size_t n) {
    _CRStrIdx *p = __atomic_load_n((_CRStrIdx **)slot, __ATOMIC_ACQUIRE);
    if (p) return p;
    _CRStrIdx *fresh = (_CRStrIdx *)calloc(1, sizeof(*fresh));
    if (!fresh) return NULL;
    if (!cr_utf_index_build(&fresh->idx, s, n)) {
        free(fresh);
        return NULL;
    }
    fresh->serial = __atomic_add_fetch(&_cr_idx_serials, 1, __ATOMIC_RELAXED);
    _CRStrIdx *expected = NULL;
    if (__atomic_compare_exchange_n((_CRStrIdx **)slot, &expected, fresh, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        return fresh;
    }
    cr_utf_index_free(&fresh->idx);
    free(fresh);
    return expected;
}

static void _cr_idx_drop(void **slot) {
    _CRStrIdx *p = (_CRStrIdx *)*slot;
    if (p) {
        cr_utf_index_free(&p->idx);
        free(p);
        *slot = NULL;
    }
}

static void _cr_data_shared(_CRStrData *d, void **slot, BOOL need) {
    if (d->ascii || !need) return;
    _CRStrIdx *p = _cr_idx_get(slot, d->s, d->n);
    if (p) {
        d->idx = &p->idx;
        d->serial = p->serial;
    }
}

static _Thread_local struct {
    uint64_t serial;
    CRUtfCursor cursor;
} _cr_tls_cursor;

static CRUtfCursor *_cr_cursor(const _CRStrData *d) {
    if (!d->serial) return NULL;
    if (_cr_tls_cursor.serial != d->serial) {
        _cr_tls_cursor.serial = d->serial;
        cr_utf_cursor_reset(&_cr_tls_cursor.cursor);
    }
    return &_cr_tls_cursor.cursor;
}

/* d->idx is NULL only when the index of a non ASCII string could not be built: the callers then give up */

static size_t _cr_byte_of_u16(const _CRStrData *d, size_t u16, int *mid) {
    if (mid) *mid = 0;
    if (d->ascii) return u16 <= d->n ? u16 : (size_t)-1;
    return cr_utf_index_byte_of_utf16(d->idx, d->s, d->n, _cr_cursor(d), u16, mid);
}

static size_t _cr_u16_of_byte(const _CRStrData *d, size_t byte) {
    if (d->ascii) return byte < d->n ? byte : d->n;
    return cr_utf_index_utf16_of_byte(d->idx, d->s, d->n, _cr_cursor(d), byte, NULL);
}

static unichar _cr_unit_at(const _CRStrData *d, size_t i) {
    if (i >= d->u16) return 0;
    if (d->ascii) return (unichar)(unsigned char)d->s[i];
    return (unichar)cr_utf_unichar_at(d->idx, d->s, d->n, _cr_cursor(d), i);
}

static BOOL _cr_trim_member(NSCharacterSet *set, uint32_t cp) {
    if (!set) return cp == ' ' || cp == '\t' || cp == '\n' || cp == '\r';
    return cp <= 0xFFFF && [set characterIsMember:(unichar)cp];
}

@interface NSString ()
/* Fills d with the bytes and the UTF-16 information of the string; with `need` also the index (non ASCII strings).
   The default (any subclass which only has UTF8String) computes everything from UTF8String on every call. Release with
   _cr_data_release(). */
- (void)_crFill:(_CRStrData *)d needIndex:(BOOL)need;
@end

static void _cr_fill(NSString *str, _CRStrData *d, BOOL need) {
    [str _crFill:d needIndex:need];
}

/* Internal heap-backed NSString subclass so NSString itself has no ivars
 * (allowing NSConstantString to match Clang's gnustep-2.0 static layout). */
@interface _NSHeapString : NSString {
    char *_cString;
    NSUInteger _length;     /* bytes */
    NSUInteger _u16;        /* UTF-16 units */
    BOOL _nonAscii;
    void *_idxp;            /* _CRStrIdx, lazily */
}
- (instancetype)_initWithBytes:(const char *)bytes length:(size_t)n;
@end

/* A new immutable string from n bytes of UTF-8 (sanitized; ends at a NUL) */
static NSString *_cr_new_string(const char *bytes, size_t n) {
    return [[_NSHeapString alloc] _initWithBytes:bytes length:n];
}

@implementation _NSHeapString

- (instancetype)_initWithBytes:(const char *)bytes length:(size_t)n {
    self = [super init];
    if (!self) return nil;
    if (!bytes) n = 0;
    const char *nul = n ? (const char *)memchr(bytes, 0, n) : NULL;
    if (nul) n = (size_t)(nul - bytes);
    char *copy = NULL;
    size_t len = 0;
    if (cr_utf8_is_ascii(bytes, n) || cr_utf8_validate(bytes, n)) {
        copy = (char *)malloc(n + 1);
        if (copy) {
            if (n) memcpy(copy, bytes, n);
            len = n;
        }
    } else {
        copy = cr_utf8_sanitize_alloc(bytes, n, &len);
    }
    if (!copy) return self;
    copy[len] = '\0';
    _cString = copy;
    _length = len;
    _nonAscii = !cr_utf8_is_ascii(copy, len);
    _u16 = _nonAscii ? cr_utf8_utf16_len(copy, len) : len;
    return self;
}

- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString {
    return [self _initWithBytes:nullTerminatedCString length:nullTerminatedCString ? strlen(nullTerminatedCString) : 0];
}

- (const char *)UTF8String {
    return _cString ? _cString : "";
}

- (NSUInteger)length {
    return _u16;
}

- (void)_crFill:(_CRStrData *)d needIndex:(BOOL)need {
    _cr_data_init(d, _cString, _length, _u16, !_nonAscii);
    _cr_data_shared(d, &_idxp, need);
}

- (void)dealloc {
    free(_cString);
    _cr_idx_drop(&_idxp);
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

/* Immutable: its own copy (NSMutableString has another) */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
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

+ (instancetype)stringWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    return [[self alloc] initWithCharacters:characters length:length];
}

/* UTF-16 text; an unpaired surrogate becomes U+FFFD (UTF-8 cannot hold it), U+0000 ends the text */
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    if (!characters) length = 0;
    size_t need = cr_utf16_to_utf8((const uint16_t *)characters, length, NULL, 0);
    char *buf = (char *)malloc(need + 1);
    if (!buf) return [self initWithUTF8String:""];
    cr_utf16_to_utf8((const uint16_t *)characters, length, buf, need);
    buf[need] = '\0';
    NSString *res = [self initWithUTF8String:buf];
    free(buf);
    return res;
}

- (const char *)UTF8String {
    return "";
}

- (void)_crFill:(_CRStrData *)d needIndex:(BOOL)need {
    const char *s = [self UTF8String];
    if (!s) s = "";
    size_t n = strlen(s);
    int ascii = cr_utf8_is_ascii(s, n);
    _cr_data_init(d, s, n, ascii ? n : cr_utf8_utf16_len(s, n), ascii);
    if (need && !ascii && cr_utf_index_build(&d->local, s, n)) {
        d->own = 1;
        d->idx = &d->local;
    }
}

- (NSUInteger)length {
    _CRStrData d;
    _cr_fill(self, &d, NO);
    NSUInteger u16 = d.u16;
    _cr_data_release(&d);
    return u16;
}

- (NSString *)description {
    return self;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (!object || ![object isKindOfClass:[NSString class]]) return NO;
    return [self isEqualToString:(NSString *)object];
}

/* NO for nil and for an object which is not a string, as Apple's */
- (BOOL)isEqualToString:(NSString *)aString {
    if (!aString) return NO;
    if (self == aString) return YES;
    if (![aString isKindOfClass:[NSString class]]) return NO;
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
    return [self compare:string options:0];
}

/* Unicode aware comparison: see _CRUtf.h. The ASCII strings, the common case, take a byte loop (for them the
   canonical decomposition changes nothing, and the case folding is tolower). */
static NSComparisonResult _cr_result(int r) {
    return r < 0 ? NSOrderedAscending : r > 0 ? NSOrderedDescending : NSOrderedSame;
}

static int _cr_ascii_compare(const char *a, const char *b, int fold) {
    for (;; a++, b++) {
        unsigned char x = (unsigned char)*a, y = (unsigned char)*b;
        if (fold) {
            if (x >= 'A' && x <= 'Z') x = (unsigned char)(x + 32);
            if (y >= 'A' && y <= 'Z') y = (unsigned char)(y + 32);
        }
        if (x != y) return x < y ? -1 : 1;
        if (!x) return 0;
    }
}

static NSComparisonResult _cr_compare_options(NSString *a, NSString *b, unsigned options) {
    const char *x = [a UTF8String], *y = [b UTF8String];
    if (!x) x = "";
    if (!y) y = "";
    size_t xn = strlen(x), yn = strlen(y);
    if (!(options & ~(unsigned)(CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_LITERAL)) && cr_utf8_is_ascii(x, xn)
        && cr_utf8_is_ascii(y, yn)) {
        return _cr_result(_cr_ascii_compare(x, y, (options & CR_UTF_COMPARE_CASE_INSENSITIVE) != 0));
    }
    return _cr_result(cr_utf8_compare(x, xn, y, yn, options));
}

- (NSComparisonResult)compare:(NSString *)string options:(NSStringCompareOptions)mask {
    if (!string) return NSOrderedDescending;
    return _cr_compare_options(self, string,
                               (unsigned)(mask & (NSCaseInsensitiveSearch | NSLiteralSearch | NSNumericSearch | NSDiacriticInsensitiveSearch)));
}

- (NSComparisonResult)localizedCompare:(NSString *)string {
    if (!string) return NSOrderedDescending;
    const char *x = [self UTF8String], *y = [string UTF8String];
    return _cr_result(cr_utf8_collate(x, strlen(x), y, strlen(y), 0));
}

- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)string {
    if (!string) return NSOrderedDescending;
    const char *x = [self UTF8String], *y = [string UTF8String];
    return _cr_result(cr_utf8_collate(x, strlen(x), y, strlen(y), CR_UTF_COLLATE_CASE_INSENSITIVE));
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
    return [self rangeOfString:searchString options:0];
}

- (BOOL)containsString:(NSString *)str {
    return [self rangeOfString:str].location != (NSUInteger)NSNotFound;
}

/* Searches with the Unicode rules of cr_utf8_search (case insensitive, canonical equivalence, ...) */
- (NSRange)rangeOfString:(NSString *)searchString options:(NSStringCompareOptions)mask {
    unsigned options = (unsigned)(mask & (NSCaseInsensitiveSearch | NSLiteralSearch | NSBackwardsSearch | NSAnchoredSearch | NSDiacriticInsensitiveSearch));
    NSRange notFound = NSMakeRange((NSUInteger)NSNotFound, 0);
    if (!searchString) return notFound;
    /* The range is in UTF-16 units; a match of valid UTF-8 always starts and ends at character boundaries */
    _CRStrData h, t;
    _cr_fill(searchString, &t, NO);
    if (t.n == 0) {
        _cr_data_release(&t);
        return notFound;
    }
    _cr_fill(self, &h, YES);
    NSRange res = notFound;
    if (h.ascii || h.idx) {
        if (!(options & ~(unsigned)NSLiteralSearch) && ((options & NSLiteralSearch) || (h.ascii && t.ascii))) {
            /* the plain search: bytes (no case or canonical equivalence to take care of) */
            const char *found = strstr(h.s, t.s);
            if (found) res = NSMakeRange((NSUInteger)_cr_u16_of_byte(&h, (size_t)(found - h.s)), (NSUInteger)t.u16);
        } else {
            size_t bs, bl;
            if (cr_utf8_search(h.s, h.n, t.s, t.n, options, &bs, &bl)) {
                res = NSMakeRange((NSUInteger)_cr_u16_of_byte(&h, bs), (NSUInteger)cr_utf8_utf16_len(h.s + bs, bl));
            }
        }
    }
    _cr_data_release(&h);
    _cr_data_release(&t);
    return res;
}

- (unichar)characterAtIndex:(NSUInteger)index {
    _CRStrData d;
    _cr_fill(self, &d, YES);
    unichar c = (d.ascii || d.idx) ? _cr_unit_at(&d, index) : 0;
    _cr_data_release(&d);
    return c;
}

- (void)getCharacters:(unichar *)buffer range:(NSRange)range {
    if (!buffer) return;
    _CRStrData d;
    _cr_fill(self, &d, YES);
    if ((d.ascii || d.idx) && range.location <= d.u16 && range.length <= d.u16 - range.location) {
        for (NSUInteger i = 0; i < range.length; i++) buffer[i] = _cr_unit_at(&d, range.location + i);
    }
    _cr_data_release(&d);
}

/* The surrogate pair, and the combining marks which follow, around the index (the common marks only: the combining
   diacritical blocks, the variation selectors and the enclosing marks; not the full grapheme cluster rules) */
static BOOL _cr_is_combining(unichar c) {
    return (c >= 0x0300 && c <= 0x036F) || (c >= 0x1AB0 && c <= 0x1AFF) || (c >= 0x1DC0 && c <= 0x1DFF)
        || (c >= 0x20D0 && c <= 0x20FF) || (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xFE20 && c <= 0xFE2F);
}

- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)index {
    _CRStrData d;
    _cr_fill(self, &d, YES);
    NSRange res = NSMakeRange(index, 0);
    if ((d.ascii || d.idx) && index < d.u16) {
        size_t start = index;
        if (start > 0 && (_cr_unit_at(&d, start) & 0xFC00) == 0xDC00 && (_cr_unit_at(&d, start - 1) & 0xFC00) == 0xD800) start--;
        while (start > 0 && _cr_is_combining(_cr_unit_at(&d, start))) {
            start--;
            if (start > 0 && (_cr_unit_at(&d, start) & 0xFC00) == 0xDC00 && (_cr_unit_at(&d, start - 1) & 0xFC00) == 0xD800) start--;
        }
        size_t end = start + 1;
        if ((_cr_unit_at(&d, start) & 0xFC00) == 0xD800 && end < d.u16 && (_cr_unit_at(&d, end) & 0xFC00) == 0xDC00) end++;
        while (end < d.u16 && _cr_is_combining(_cr_unit_at(&d, end))) end++;
        res = NSMakeRange(start, end - start);
    }
    _cr_data_release(&d);
    return res;
}

/* The encodings besides UTF-8 (the values of Apple's constants) */
#define CR_ENC_ASCII 1u
#define CR_ENC_LATIN1 5u
#define CR_ENC_UNICODE 10u
#define CR_ENC_UTF16BE 0x90000100u
#define CR_ENC_UTF16LE 0x94000100u

static BOOL _cr_encoding_is_utf16(NSUInteger e) {
    return e == CR_ENC_UNICODE || e == CR_ENC_UTF16BE || e == CR_ENC_UTF16LE;
}

/* UTF-8 in ASCII or Latin-1, one byte for a character, into `out` (at least `n` bytes; NULL: only counted): how many
   bytes, or (size_t)-1 when the encoding does not have one of the characters */
static size_t _cr_single_byte(const char *s, size_t n, NSUInteger encoding, unsigned char *out) {
    size_t count = 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (c >= 0x80) {
            /* U+0080 to U+00FF are C2 or C3 and one more byte */
            if (encoding == CR_ENC_ASCII || (c != 0xC2 && c != 0xC3) || i + 1 >= n) return (size_t)-1;
            c = (unsigned char)(((c & 0x03) << 6) | ((unsigned char)s[++i] & 0x3F));
        }
        if (out) out[count] = c;
        count++;
    }
    return count;
}

static BOOL _cr_encoding_is_utf32(NSUInteger e) {
    return e == NSUTF32StringEncoding || e == NSUTF32BigEndianStringEncoding || e == NSUTF32LittleEndianStringEncoding;
}

/* UTF-32 as UTF-16, to be freed; NULL for a value which is no character, or nothing but a part of one */
static uint16_t *_cr_units_from_utf32(const unsigned char *raw, size_t count, NSUInteger encoding, size_t *length) {
    BOOL big = encoding != NSUTF32LittleEndianStringEncoding;
    if (encoding == NSUTF32StringEncoding && count >= 4) {
        if (memcmp(raw, "\xFF\xFE\0\0", 4) == 0) { raw += 4; count -= 4; big = NO; }
        else if (memcmp(raw, "\0\0\xFE\xFF", 4) == 0) { raw += 4; count -= 4; }
    }
    uint16_t *units = count == 0 || count >= 4 ? (uint16_t *)malloc(count + 1) : NULL;
    if (!units) return NULL;
    size_t n = 0;
    for (; count >= 4; raw += 4, count -= 4) {
        uint32_t c = big ? (uint32_t)raw[0] << 24 | (uint32_t)raw[1] << 16 | (uint32_t)raw[2] << 8 | raw[3]
                         : (uint32_t)raw[3] << 24 | (uint32_t)raw[2] << 16 | (uint32_t)raw[1] << 8 | raw[0];
        if (c > 0x10FFFF || (c >= 0xD800 && c < 0xE000)) {
            free(units);
            return NULL;
        }
        if (c >= 0x10000) {
            units[n++] = (uint16_t)(0xD800 + ((c - 0x10000) >> 10));
            units[n++] = (uint16_t)(0xDC00 + (c & 0x3FF));
        } else {
            units[n++] = (uint16_t)c;
        }
    }
    *length = n;
    return units;
}

/* The code page (_CRPlatform.h) of an encoding, 0 if it is none */
static int _cr_code_page(NSUInteger encoding) {
    static const struct { NSUInteger encoding; int page; } pages[] = {
        { NSShiftJISStringEncoding, 932 },       { NSISOLatin2StringEncoding, 28592 },
        { NSWindowsCP1250StringEncoding, 1250 }, { NSWindowsCP1251StringEncoding, 1251 },
        { NSWindowsCP1252StringEncoding, 1252 }, { NSWindowsCP1253StringEncoding, 1253 },
        { NSWindowsCP1254StringEncoding, 1254 },
    };
    for (size_t i = 0; i < sizeof(pages) / sizeof(pages[0]); i++) {
        if (pages[i].encoding == encoding) return pages[i].page;
    }
    return 0;
}

/* Text of a code page as UTF-16, to be freed. NULL when it has a byte which the encoding does not use: Windows gives a
   control character or one of private use for most of those. (Latin-2 has the control characters.) */
static uint16_t *_cr_units_from_code_page(int page, const void *bytes, size_t count, size_t *length) {
    uint16_t *units = _CRPlatformFromCodePage(page, bytes, count, length);
    for (size_t i = 0; units && i < *length; i++) {
        uint16_t c = units[i];
        if ((c >= 0x80 && c < 0xA0 && page != 28592) || (c >= 0xF8F0 && c <= 0xF8FF) || (c == 0xA0 && page == 932)) {
            free(units);
            units = NULL;
        }
    }
    return units;
}

/* Some characters are in code page 932 more than once. Of the additions of IBM (FA40 to FC4B) macOS writes the copies which
   NEC made (ED40 to EEFC), both systems here the originals. */
static void _cr_shift_jis_as_on_macos(unsigned char *s, size_t n) {
    for (size_t i = 0; i + 1 < n; i++) {
        if (s[i] < 0x81 || (s[i] >= 0xA0 && s[i] < 0xE0)) continue;
        unsigned char *c = s + i++;
        if (c[0] < 0xFA) continue;
        int index = (c[0] - 0xFA) * 188 + c[1] - 0x40 - (c[1] > 0x7F);
        if (index < 10 || (index >= 21 && index < 24)) { /* small Roman numerals; a broken bar and quotes */
            c[0] = 0xEE;
            c[1] = (unsigned char)(index < 10 ? 0xEF + index : 0xFA + index - 21);
        } else if (index >= 28) { /* Kanji, in the same order */
            index -= 28;
            c[0] = (unsigned char)(0xED + index / 188);
            c[1] = (unsigned char)(0x40 + index % 188 + (index % 188 >= 0x3F));
        }
    }
}

/* UTF-16 in a code page; nil when that does not have one of the characters: the systems may put a similar one, so the
   text has to be the same when it is read again */
static NSData *_cr_data_in_code_page(int page, uint16_t *units, size_t count) {
    if (count == 0) return [NSData data];
    for (size_t i = 0; i < count; i++) {
        if (units[i] >= 0x80 && units[i] < 0xA0) return nil; /* (macOS does not write them in Latin-2 either) */
        if (units[i] == 0x2014 && page == 932) units[i] = 0x2015; /* the one dash of Shift-JIS stands for both */
    }
    size_t n = 0, again = 0;
    char *bytes = _CRPlatformToCodePage(page, units, count, &n);
    if (bytes && page == 932) _cr_shift_jis_as_on_macos((unsigned char *)bytes, n);
    uint16_t *back = bytes ? _cr_units_from_code_page(page, bytes, n, &again) : NULL;
    BOOL same = back && again == count && memcmp(back, units, count * sizeof(uint16_t)) == 0;
    NSData *res = same ? [NSData dataWithBytes:bytes length:n] : nil;
    free(back);
    free(bytes);
    return res;
}

/* UTF-16 (without lone surrogates) as UTF-32 */
static NSData *_cr_data_in_utf32(const uint16_t *units, size_t count, NSUInteger encoding) {
    unsigned char *out = (unsigned char *)malloc(count * 4 + 4);
    if (!out) return nil;
    size_t n = 0;
    if (encoding == NSUTF32StringEncoding) {
        memcpy(out, "\xFF\xFE\0\0", 4);
        n = 4;
    }
    for (size_t i = 0; i < count; i++) {
        uint32_t c = units[i];
        if ((c & 0xFC00) == 0xD800 && i + 1 < count) c = 0x10000 + ((c & 0x3FF) << 10) + (units[++i] & 0x3FF);
        for (int k = 0; k < 4; k++) {
            int shift = encoding == NSUTF32BigEndianStringEncoding ? 24 - 8 * k : 8 * k;
            out[n++] = (unsigned char)(c >> shift);
        }
    }
    NSData *res = [NSData dataWithBytes:out length:n];
    free(out);
    return res;
}

- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)len encoding:(NSUInteger)encoding {
    return [self initWithData:[NSData dataWithBytes:bytes length:bytes ? len : 0] encoding:encoding];
}

- (instancetype)initWithData:(NSData *)data encoding:(NSUInteger)encoding {
    if (!data || !data.bytes || data.length == 0) {
        return [self initWithUTF8String:""];
    }
    const unsigned char *raw = (const unsigned char *)data.bytes;
    size_t rawLen = (size_t)data.length;
    if (_cr_encoding_is_utf16(encoding)) {
        /* NSUnicodeStringEncoding: a byte order mark decides, little endian without one */
        BOOL big = encoding == CR_ENC_UTF16BE;
        if (encoding == CR_ENC_UNICODE && rawLen >= 2) {
            if (raw[0] == 0xFF && raw[1] == 0xFE) { raw += 2; rawLen -= 2; }
            else if (raw[0] == 0xFE && raw[1] == 0xFF) { raw += 2; rawLen -= 2; big = YES; }
        }
        size_t units = rawLen / 2;
        uint16_t *u = (uint16_t *)malloc((units + 1) * sizeof(uint16_t));
        if (!u) return nil;
        for (size_t i = 0; i < units; i++) {
            u[i] = big ? (uint16_t)((raw[2 * i] << 8) | raw[2 * i + 1]) : (uint16_t)((raw[2 * i + 1] << 8) | raw[2 * i]);
        }
        NSString *res = [self initWithCharacters:(const unichar *)u length:units];
        free(u);
        return res;
    }
    if (encoding == CR_ENC_ASCII || encoding == CR_ENC_LATIN1) {
        /* (as Foundation reads them, a byte beyond ASCII is the character of Latin-1 in both) */
        uint16_t *u = (uint16_t *)malloc(rawLen * sizeof(uint16_t));
        if (!u) return nil;
        for (size_t i = 0; i < rawLen; i++) u[i] = raw[i];
        NSString *res = [self initWithCharacters:(const unichar *)u length:rawLen];
        free(u);
        return res;
    }
    int page = _cr_code_page(encoding);
    if (page || _cr_encoding_is_utf32(encoding)) {
        size_t count = 0;
        uint16_t *u = page ? _cr_units_from_code_page(page, raw, rawLen, &count)
                           : _cr_units_from_utf32(raw, rawLen, encoding, &count);
        if (!u) return nil;
        NSString *res = [self initWithCharacters:(const unichar *)u length:count];
        free(u);
        return res;
    }
    if (encoding != NSUTF8StringEncoding) return nil;
    /* A byte order mark at the start is not part of the text; the bytes are sanitized by the initializer */
    if (rawLen >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) {
        raw += 3;
        rawLen -= 3;
    }
    char *buf = (char *)malloc(rawLen + 1);
    if (!buf) return nil;
    memcpy(buf, raw, rawLen);
    buf[rawLen] = '\0';
    NSString *res = [self initWithUTF8String:buf];
    free(buf);
    return res;
}

- (NSData *)dataUsingEncoding:(NSUInteger)encoding {
    _CRStrData d;
    _cr_fill(self, &d, NO);
    NSData *res = nil; /* (an encoding which is not known, or one which cannot hold the text) */
    if (_cr_encoding_is_utf16(encoding)) {
        size_t units = cr_utf8_to_utf16(d.s, d.n, NULL, 0);
        uint16_t *u = (uint16_t *)malloc((units + 1) * sizeof(uint16_t));
        size_t bom = encoding == CR_ENC_UNICODE ? 2 : 0;
        unsigned char *out = u ? (unsigned char *)malloc(bom + units * 2 + 1) : NULL;
        if (!out) {
            free(u);
            _cr_data_release(&d);
            return nil;
        }
        cr_utf8_to_utf16(d.s, d.n, u, units);
        if (bom) { out[0] = 0xFF; out[1] = 0xFE; }
        for (size_t i = 0; i < units; i++) {
            if (encoding == CR_ENC_UTF16BE) {
                out[bom + 2 * i] = (unsigned char)(u[i] >> 8);
                out[bom + 2 * i + 1] = (unsigned char)(u[i] & 0xFF);
            } else {
                out[bom + 2 * i] = (unsigned char)(u[i] & 0xFF);
                out[bom + 2 * i + 1] = (unsigned char)(u[i] >> 8);
            }
        }
        res = [NSData dataWithBytes:out length:bom + units * 2];
        free(u);
        free(out);
    } else if (encoding == CR_ENC_ASCII || encoding == CR_ENC_LATIN1) {
        unsigned char *out = (unsigned char *)malloc(d.n + 1);
        size_t n = out ? _cr_single_byte(d.s, d.n, encoding, out) : (size_t)-1;
        if (n != (size_t)-1) res = [NSData dataWithBytes:out length:n];
        free(out);
    } else if (encoding == NSUTF8StringEncoding) {
        res = [NSData dataWithBytes:d.s length:d.n];
    } else if (_cr_code_page(encoding) || _cr_encoding_is_utf32(encoding)) {
        size_t units = cr_utf8_to_utf16(d.s, d.n, NULL, 0);
        uint16_t *u = (uint16_t *)malloc((units + 1) * sizeof(uint16_t));
        if (u) {
            cr_utf8_to_utf16(d.s, d.n, u, units);
            int page = _cr_code_page(encoding);
            res = page ? _cr_data_in_code_page(page, u, units) : _cr_data_in_utf32(u, units, encoding);
        }
        free(u);
    }
    _cr_data_release(&d);
    return res;
}

+ (instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSUInteger)enc error:(NSError **)error {
    NSData *d = [NSData dataWithContentsOfFile:path options:0 error:error];
    if (!d) return nil;
    NSString *s = [[self alloc] initWithData:d encoding:enc];
    if (!s && error) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadInapplicableStringEncodingError
                                 userInfo:@{ NSFilePathErrorKey : path, NSStringEncodingErrorKey : @(enc) }];
    }
    return s;
}

/* The file and its errors are those of -[NSData writeToFile:options:error:] */
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile encoding:(NSUInteger)enc error:(NSError **)error {
    NSData *data = [self dataUsingEncoding:enc];
    if (!data) {
        if (error) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            info[NSStringEncodingErrorKey] = @(enc);
            if (path) info[NSFilePathErrorKey] = path;
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInapplicableStringEncodingError
                                     userInfo:info];
        }
        return NO;
    }
    return [data writeToFile:path options:useAuxiliaryFile ? NSDataWritingAtomic : 0 error:error];
}

- (NSString *)stringByAppendingFormat:(NSString *)format, ... {
    va_list ap;
    va_start(ap, format);
    NSString *tail = _cr_format_string(format, ap);
    va_end(ap);
    return [self stringByAppendingString:tail];
}

/* As on macOS: on the tidied path ("/a//b/" + "x" is "/a/b.x"); nil for an empty path or the root, which cannot have
   an extension */
- (NSString *)stringByAppendingPathExtension:(NSString *)str {
    if (!str || str.length == 0) return [self copy];
    size_t length = 0;
    char *tidy = _cr_path_tidy([self UTF8String], &length);
    if (!tidy) return nil;
    BOOL root = length == 0 || (length == 1 && _cr_is_path_separator(tidy[0]));
#ifdef _WIN32
    root = root || (length == 3 && tidy[1] == ':');
#endif
    NSString *res = root ? nil : [[NSString stringWithUTF8String:tidy] stringByAppendingFormat:@".%@", str];
    free(tidy);
    return res;
}

- (NSComparisonResult)caseInsensitiveCompare:(NSString *)string {
    return [self compare:string options:NSCaseInsensitiveSearch];
}

/* The order of Finder: digits compare by value, then letters before accents before case */
- (NSComparisonResult)localizedStandardCompare:(NSString *)string {
    if (!string) return NSOrderedDescending;
    const char *x = [self UTF8String], *y = [string UTF8String];
    return _cr_result(cr_utf8_collate(x, strlen(x), y, strlen(y), CR_UTF_COLLATE_NUMERIC));
}

/* 0 for an encoding which is not known or cannot hold the text, as on macOS */
- (NSUInteger)lengthOfBytesUsingEncoding:(NSUInteger)enc {
    _CRStrData d;
    _cr_fill(self, &d, NO);
    NSUInteger res = 0;
    if (_cr_encoding_is_utf16(enc)) {
        res = (NSUInteger)d.u16 * 2;
    } else if (enc == NSUTF8StringEncoding) {
        res = (NSUInteger)d.n;
    } else if (enc == CR_ENC_ASCII || enc == CR_ENC_LATIN1) {
        size_t n = _cr_single_byte(d.s, d.n, enc, NULL);
        res = n == (size_t)-1 ? 0 : (NSUInteger)n;
    } else if (_cr_encoding_is_utf32(enc)) { /* (without the byte order mark, as on macOS) */
        for (size_t i = 0; i < d.n; i++) res += ((unsigned char)d.s[i] & 0xC0) != 0x80 ? 4 : 0;
    } else if (_cr_code_page(enc)) {
        res = [self dataUsingEncoding:enc].length;
    }
    _cr_data_release(&d);
    return res;
}

- (NSString *)substringFromIndex:(NSUInteger)from {
    NSUInteger len = [self length];
    if (from >= len) return @"";
    return [self substringWithRange:NSMakeRange(from, len - from)];
}

- (NSString *)substringToIndex:(NSUInteger)to {
    return [self substringWithRange:NSMakeRange(0, to)];
}

/* The range is in UTF-16 units and is clamped to the string. A range which cuts an astral character in two leaves the
   cut half as U+FFFD (UTF-8 cannot hold a lone surrogate) */
- (NSString *)substringWithRange:(NSRange)range {
    _CRStrData d;
    _cr_fill(self, &d, YES);
    NSString *res = @"";
    if ((d.ascii || d.idx) && range.location < d.u16 && range.length > 0) {
        size_t len = range.length;
        if (len > d.u16 - range.location) len = d.u16 - range.location;
        if (d.ascii) {
            res = _cr_new_string(d.s + range.location, len);
        } else {
            CRUtfCursor *cur = _cr_cursor(&d);
            size_t need = cr_utf8_substring_utf16(d.idx, d.s, d.n, cur, range.location, len, NULL, 0);
            char *buf = need != (size_t)-1 ? (char *)malloc(need + 1) : NULL;
            if (buf) {
                cr_utf8_substring_utf16(d.idx, d.s, d.n, cur, range.location, len, buf, need);
                res = _cr_new_string(buf, need);
                free(buf);
            }
        }
    }
    _cr_data_release(&d);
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

/* As on macOS, the result is tidied: one separator between the parts, a run of them is one, none at the end
   ("a//" and "//b//c//" make "a/b/c") */
- (NSString *)stringByAppendingPathComponent:(NSString *)str {
    const char *b = str ? [str UTF8String] : "";
    while (_cr_is_path_separator(*b)) b++;
    size_t al = 0, bl = 0;
    char *a = _cr_path_tidy([self UTF8String], &al);
    char *tail = _cr_path_tidy(b, &bl);
    if (!a || !tail) {
        free(a);
        free(tail);
        return @"";
    }
    int needSlash = al > 0 && bl > 0 && !_cr_is_path_separator(a[al - 1]);
    char *buf = (char *)malloc(al + (size_t)needSlash + bl + 1);
    NSString *res = @"";
    if (buf) {
        memcpy(buf, a, al);
        if (needSlash) buf[al] = '/';
        memcpy(buf + al + needSlash, tail, bl + 1);
        res = [NSString stringWithUTF8String:buf];
        free(buf);
    }
    free(a);
    free(tail);
    return res;
}

- (NSString *)lastPathComponent {
    const char *s = [self UTF8String];
    size_t len = _cr_path_length(s);
    if (len == 0) return @"";
    if (len == 1 && _cr_is_path_separator(s[0])) return @"/";
#ifdef _WIN32
    if (len == 3 && s[1] == ':' && _cr_is_path_separator(s[2])) return _cr_new_string(s, 2);
#endif
    /* the path helpers work on byte offsets, not on the UTF-16 ranges of the substring methods */
    size_t start = _cr_path_last_start(s, len);
    return _cr_new_string(s + start, len - start);
}

/* Whether the path is a network server alone ("//server.name"), a root on Windows: its name has no extension.
   `start`: where the last part begins */
static BOOL _cr_path_is_server(const char *s, size_t start) {
#ifdef _WIN32
    return start == 2 && _cr_is_path_separator(s[0]) && _cr_is_path_separator(s[1]);
#else
    (void)s;
    (void)start;
    return NO;
#endif
}

- (NSString *)pathExtension {
    const char *path = [self UTF8String];
    if (_cr_path_is_server(path, _cr_path_last_start(path, _cr_path_length(path)))) return @"";
    NSString *last = [self lastPathComponent];
    const char *s = [last UTF8String];
    const char *dot = strrchr(s, '.');
    if (!dot || dot == s || dot[1] == '\0') return @"";
    return [NSString stringWithUTF8String:dot + 1];
}

/* On the tidied path, as on macOS ("/a//b" gives "/a") */
- (NSString *)stringByDeletingLastPathComponent {
    size_t len = 0;
    char *s = _cr_path_tidy([self UTF8String], &len);
    if (!s) return @"";
    size_t start = _cr_path_last_start(s, len);
    NSString *res;
    if (start == 0) {
        res = @"";
    } else if (start == 1) {
        res = _cr_new_string(s, 1);
#ifdef _WIN32
    } else if (start == 3 && s[1] == ':') {
        res = _cr_new_string(s, 3); /* "C:/" and not "C:", which is the current directory of the drive */
    } else if (start == 2 && _cr_is_path_separator(s[0])) {
        res = _cr_new_string(s, len); /* "//server" is a root: nothing is above it, "/" is the root of the drive */
#endif
    } else {
        res = _cr_new_string(s, start - 1);
    }
    free(s);
    return res;
}

/* On the tidied path, as on macOS ("/a//b.c/" gives "/a/b"); the extension is that of pathExtension (a dot which
   begins or ends the last component starts none) */
- (NSString *)stringByDeletingPathExtension {
    size_t len = 0;
    char *s = _cr_path_tidy([self UTF8String], &len);
    if (!s) return @"";
    size_t start = _cr_path_last_start(s, len);
    char *dot = NULL;
    for (size_t i = start; i < len; i++) {
        if (s[i] == '.') dot = s + i;
    }
    BOOL cut = dot && dot != s + start && dot != s + len - 1 && !_cr_path_is_server(s, start);
    NSString *res = _cr_new_string(s, cut ? (size_t)(dot - s) : len);
    free(s);
    return res;
}

/* Full Unicode case mapping, see cr_utf8_case_map_alloc */
static NSString *_cr_case_mapped(NSString *self, int mode) {
    const char *s = [self UTF8String];
    if (!s) return @"";
    size_t len = 0;
    char *buf = cr_utf8_case_map_alloc(s, strlen(s), mode, &len);
    if (!buf) return @"";
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (NSString *)lowercaseString { return _cr_case_mapped(self, CR_UTF_CASE_LOWER); }
- (NSString *)uppercaseString { return _cr_case_mapped(self, CR_UTF_CASE_UPPER); }
- (NSString *)capitalizedString { return _cr_case_mapped(self, CR_UTF_CASE_CAPITALIZED); }
/* no locale: every locale is treated like en_US, which has no case rules of its own */
- (NSString *)localizedLowercaseString { return _cr_case_mapped(self, CR_UTF_CASE_LOWER); }
- (NSString *)localizedUppercaseString { return _cr_case_mapped(self, CR_UTF_CASE_UPPER); }
- (NSString *)localizedCapitalizedString { return _cr_case_mapped(self, CR_UTF_CASE_CAPITALIZED); }

- (int)intValue { return atoi([self UTF8String]); }
- (NSInteger)integerValue { return (NSInteger)strtoll([self UTF8String], NULL, 10); }
- (double)doubleValue { return _CRPlatformStrtod([self UTF8String], NULL); }
- (float)floatValue { return (float)_CRPlatformStrtod([self UTF8String], NULL); }
- (BOOL)boolValue {
    const char *s = [self UTF8String];
    while (*s == ' ' || *s == '\t') s++;
    return (*s == 'Y' || *s == 'y' || *s == 'T' || *s == 't' || (*s >= '1' && *s <= '9'));
}

- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set {
    /* Characters are code points here; the set answers for unichars, so a character beyond the BMP is never a member
       (as on macOS). Without a set: ASCII white space. */
    const char *s = [self UTF8String];
    if (!s) return @"";
    size_t start = 0;
    size_t end = strlen(s);
    while (start < end) {
        uint32_t cp;
        size_t step = cr_utf8_decode(s + start, end - start, &cp);
        if (!_cr_trim_member(set, cp)) break;
        start += step;
    }
    while (end > start) {
        size_t p = end - 1;
        while (p > start && ((unsigned char)s[p] & 0xC0) == 0x80) p--;
        uint32_t cp;
        cr_utf8_decode(s + p, end - p, &cp);
        if (!_cr_trim_member(set, cp)) break;
        end = p;
    }
    return _cr_new_string(s + start, end - start);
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
    size_t _len;            /* bytes */
    size_t _cap;
    size_t _u16;            /* UTF-16 units */
    BOOL _nonAscii;
    void *_idxp;            /* _CRStrIdx, dropped by every mutation */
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

- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length {
    self = [self init];
    if (self) [self appendString:[NSString stringWithCharacters:characters length:length]];
    return self;
}

- (void)dealloc {
    free(_buf);
    _cr_idx_drop(&_idxp);
}

- (const char *)UTF8String {
    return _buf ? _buf : "";
}

- (NSUInteger)length {
    return (NSUInteger)_u16;
}

- (void)_crFill:(_CRStrData *)d needIndex:(BOOL)need {
    _cr_data_init(d, _buf, _len, _u16, !_nonAscii);
    _cr_data_shared(d, &_idxp, need);
}

/* After a mutation other than an append: count again */
- (void)_recount {
    _cr_idx_drop(&_idxp);
    _nonAscii = !cr_utf8_is_ascii(_buf ? _buf : "", _len);
    _u16 = _nonAscii ? cr_utf8_utf16_len(_buf, _len) : _len;
}

/* Replaces the UTF-16 range with the UTF-8 bytes b (valid). An astral character cut by the range (the range starts at
   its low half or ends after its high half) keeps its cut half as U+FFFD, the one thing UTF-8 can say. A range outside
   the string does nothing. */
- (void)_spliceRange:(NSRange)range bytes:(const char *)b length:(size_t)bl {
    _CRStrData d;
    _cr_fill(self, &d, YES);
    if ((d.ascii || d.idx) && range.location <= d.u16 && range.length <= d.u16 - range.location) {
        int midA = 0, midB = 0;
        size_t bs = _cr_byte_of_u16(&d, range.location, &midA);
        size_t be = _cr_byte_of_u16(&d, range.location + range.length, &midB);
        if (midB) be += 4;
        size_t total = _len - (be - bs) + bl + (midA ? 3 : 0) + (midB ? 3 : 0);
        char *fresh = (char *)malloc(total + 1);
        if (fresh) {
            static const char fffd[3] = { (char)0xEF, (char)0xBF, (char)0xBD };
            size_t p = 0;
            if (bs) memcpy(fresh, _buf, bs);
            p += bs;
            if (midA) { memcpy(fresh + p, fffd, 3); p += 3; }
            if (bl) { memcpy(fresh + p, b, bl); p += bl; }
            if (midB) { memcpy(fresh + p, fffd, 3); p += 3; }
            if (_len > be) memcpy(fresh + p, _buf + be, _len - be);
            p += _len - be;
            fresh[p] = '\0';
            free(_buf);
            _buf = fresh;
            _len = p;
            _cap = total + 1;
            [self _recount];
        }
    }
    _cr_data_release(&d);
}

- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)aString {
    _CRStrData s;
    _cr_fill(aString ?: @"", &s, NO);
    [self _spliceRange:range bytes:s.s length:s.n];
    _cr_data_release(&s);
}

- (void)insertString:(NSString *)aString atIndex:(NSUInteger)loc {
    [self replaceCharactersInRange:NSMakeRange(loc, 0) withString:aString];
}

- (void)deleteCharactersInRange:(NSRange)range {
    [self _spliceRange:range bytes:"" length:0];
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
    _CRStrData d;
    _cr_fill(aString, &d, NO);
    /* appending the string to itself: its bytes move with the buffer */
    char *own = (aString == self && d.n) ? (char *)malloc(d.n + 1) : NULL;
    const char *s = d.s;
    if (own) {
        memcpy(own, d.s, d.n + 1);
        s = own;
    }
    [self _ensureCapacity:_len + d.n + 1];
    if (_buf) {
        _cr_idx_drop(&_idxp);
        memcpy(_buf + _len, s, d.n);
        _len += d.n;
        _buf[_len] = '\0';
        _u16 += d.u16;
        if (!d.ascii) _nonAscii = YES;
    }
    free(own);
    _cr_data_release(&d);
}

- (void)appendFormat:(NSString *)format, ... {
    va_list ap;
    va_start(ap, format);
    NSString *s = _cr_format_string(format, ap);
    va_end(ap);
    [self appendString:s];
}

- (void)setString:(NSString *)aString {
    NSString *keep = aString == self ? [NSString stringWithUTF8String:[self UTF8String]] : aString;
    _cr_idx_drop(&_idxp);
    _len = 0;
    _u16 = 0;
    _nonAscii = NO;
    if (_buf) _buf[0] = '\0';
    [self appendString:keep];
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [NSString stringWithUTF8String:[self UTF8String]];
}

@end

/* The UTF-16 information of the compiler emitted constant strings. Their layout is fixed by the compiler (no room for
 * ivars), so it lives in a side table keyed by the object address; constants are immortal, so the entries are never
 * freed, and they are immutable after creation (the index is published with a compare-and-swap like the heap strings').
 * The table is guarded by a lock; a per thread last-hit cache keeps repeated access (a characterAtIndex: loop) off it. */
typedef struct _CRConstInfo {
    const void *key;
    const char *utf8;       /* NUL terminated; for UTF-16 literals a converted copy */
    size_t n;
    size_t u16;
    int ascii;
    void *idxp;
    struct _CRConstInfo *next;
} _CRConstInfo;

#define CR_CONST_BUCKETS 256
static _CRConstInfo *_cr_const_table[CR_CONST_BUCKETS];
static pthread_mutex_t _cr_const_lock = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local _CRConstInfo *_cr_const_last;
static _CRConstInfo _cr_const_empty = { NULL, "", 0, 0, 1, NULL, NULL };

/* `data` is the literal: UTF-8 bytes (NUL terminated), or n UTF-16 units when `utf16` */
static _CRConstInfo *_cr_const_info(const void *key, const void *data, size_t n, BOOL utf16) {
    _CRConstInfo *c = _cr_const_last;
    if (c && c->key == key) return c;
    pthread_mutex_lock(&_cr_const_lock);
    size_t h = ((uintptr_t)key >> 4) % CR_CONST_BUCKETS;
    for (c = _cr_const_table[h]; c; c = c->next) {
        if (c->key == key) break;
    }
    if (!c) {
        c = (_CRConstInfo *)calloc(1, sizeof(*c));
        if (c) {
            c->key = key;
            c->utf8 = "";
            if (utf16) {
                size_t nb = cr_utf16_to_utf8((const uint16_t *)data, n, NULL, 0);
                char *u = (char *)malloc(nb + 1);
                if (u) {
                    cr_utf16_to_utf8((const uint16_t *)data, n, u, nb);
                    u[nb] = '\0';
                    c->utf8 = u;
                    c->n = nb;
                }
            } else if (data) {
                c->utf8 = (const char *)data;
                c->n = strlen((const char *)data);
            }
            c->ascii = cr_utf8_is_ascii(c->utf8, c->n);
            c->u16 = c->ascii ? c->n : cr_utf8_utf16_len(c->utf8, c->n);
            c->next = _cr_const_table[h];
            _cr_const_table[h] = c;
        }
    }
    pthread_mutex_unlock(&_cr_const_lock);
    if (!c) return &_cr_const_empty;
    _cr_const_last = c;
    return c;
}

static void _cr_const_fill(_CRConstInfo *c, _CRStrData *d, BOOL need) {
    _cr_data_init(d, c->utf8, c->n, c->u16, c->ascii);
    _cr_data_shared(d, &c->idxp, need);
}

#ifdef CR_RUNTIME_APPLE
/* Clang -fobjc-runtime=macosx -fno-constant-cfstrings emits a literal as { Class isa; const char *data; int length; }
 * (the ivars declared in NSString.h): the bytes of the literal as UTF-8 and their count. The length in UTF-16 units
 * (which differs from the byte count for characters beyond ASCII) comes from the side table above. */
@implementation NSConstantString

- (const char *)UTF8String {
    return _data ? _data : "";
}

- (void)_crFill:(_CRStrData *)d needIndex:(BOOL)need {
    _cr_const_fill(_cr_const_info((__bridge const void *)self, _data, 0, NO), d, need);
}

- (NSUInteger)length {
    return (NSUInteger)_cr_const_info((__bridge const void *)self, _data, 0, NO)->u16;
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
    /* The UTF-8 form of a UTF-16 literal is converted once and kept in the side table (the string is immortal) */
    if (enc == 2) return _cr_const_info((__bridge const void *)self, _data, _length, YES)->utf8;
    return _data;
}

- (_CRConstInfo *)_crInfo {
    return _cr_const_info((__bridge const void *)self, _data, _length, (_flags & 0x3) == 2);
}

- (void)_crFill:(_CRStrData *)d needIndex:(BOOL)need {
    if (!_data || (_flags & 0x3) == 0) {
        /* ASCII: the bytes are the units */
        _cr_data_init(d, _data, _data ? _length : 0, _data ? _length : 0, 1);
        return;
    }
    _cr_const_fill([self _crInfo], d, need);
}

- (NSUInteger)length {
    if (!_data) return 0;
    if ((_flags & 0x3) == 0) return _length;
    return (NSUInteger)[self _crInfo]->u16;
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
