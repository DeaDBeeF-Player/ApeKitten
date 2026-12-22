/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import "_CRPlatform.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSData (NSCharacterSet is in NSCharacterSet.m) --- */

@implementation NSData {
@protected
    void *_bytes;
    NSUInteger _length;
    NSUInteger _capacity; /* bytes allocated, of NSMutableData */
    BOOL _owns;           /* free the bytes in dealloc */
}

+ (instancetype)data {
    return [[self alloc] init];
}

+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length {
    return [[self alloc] initWithBytes:bytes length:length];
}

+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length {
    return [[self alloc] initWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}

+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)b {
    return [[self alloc] initWithBytesNoCopy:bytes length:length freeWhenDone:b];
}

+ (instancetype)dataWithData:(NSData *)data {
    return [[self alloc] initWithData:data];
}

+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    if (!path) return nil;
    FILE *fp = _CRPlatformFopen([path UTF8String], "rb");
    if (!fp) return nil;
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (sz < 0) { fclose(fp); return nil; }
    void *buf = sz > 0 ? malloc((size_t)sz) : NULL;
    if (sz > 0 && (!buf || fread(buf, 1, (size_t)sz, fp) != (size_t)sz)) {
        free(buf);
        fclose(fp);
        return nil;
    }
    fclose(fp);
    NSData *d = [self dataWithBytes:buf length:(NSUInteger)sz];
    free(buf);
    return d;
}

+ (instancetype)dataWithContentsOfURL:(NSURL *)url {
    return [self dataWithContentsOfURL:url options:0 error:NULL];
}

+ (instancetype)dataWithContentsOfURL:(NSURL *)url options:(NSUInteger)readOptionsMask error:(NSError **)errorPtr {
    (void)readOptionsMask;
    if (!url || !url.path) {
        if (errorPtr) *errorPtr = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:260 userInfo:nil];
        return nil;
    }
    NSData *d = [self dataWithContentsOfFile:url.path];
    if (!d && errorPtr) {
        *errorPtr = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:260 userInfo:nil];
    }
    return d;
}

- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile {
    (void)useAuxiliaryFile;
    if (!path) return NO;
    FILE *fp = _CRPlatformFopen([path UTF8String], "wb");
    if (!fp) return NO;
    BOOL ok = YES;
    if (_length > 0 && _bytes) {
        ok = (fwrite(_bytes, 1, _length, fp) == _length);
    }
    fclose(fp);
    return ok;
}

- (BOOL)writeToURL:(NSURL *)url options:(NSUInteger)writeOptionsMask error:(NSError **)errorPtr {
    (void)writeOptionsMask;
    if (!url || !url.path) {
        if (errorPtr) *errorPtr = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:512 userInfo:nil];
        return NO;
    }
    BOOL ok = [self writeToFile:url.path atomically:YES];
    if (!ok && errorPtr) {
        *errorPtr = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:512 userInfo:nil];
    }
    return ok;
}

- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length {
    self = [super init];
    if (self && bytes && length > 0) {
        _bytes = malloc(length);
        if (_bytes) {
            memcpy(_bytes, bytes, length);
            _length = length;
            _capacity = length;
            _owns = YES;
        }
    }
    return self;
}

- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length {
    return [self initWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}

- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)b {
    self = [super init];
    if (self && bytes && length > 0) {
        _bytes = bytes;
        _length = length;
        _capacity = length;
        _owns = b;
    }
    return self;
}

- (instancetype)initWithData:(NSData *)data {
    return [self initWithBytes:data.bytes length:data.length];
}

- (void)dealloc {
    if (_owns) free(_bytes);
}

- (const void *)bytes {
    return _bytes;
}

/* The range clamped to the data: location and length which are left, 0 behind the end */
static NSRange _cr_data_clamp(NSRange range, NSUInteger length) {
    if (range.location >= length) return NSMakeRange(length, 0);
    if (range.length > length - range.location) range.length = length - range.location;
    return range;
}

- (void)getBytes:(void *)buffer length:(NSUInteger)length {
    [self getBytes:buffer range:NSMakeRange(0, length)];
}

- (void)getBytes:(void *)buffer range:(NSRange)range {
    range = _cr_data_clamp(range, _length);
    if (buffer && range.length > 0) memcpy(buffer, (const char *)_bytes + range.location, range.length);
}

- (NSData *)subdataWithRange:(NSRange)range {
    range = _cr_data_clamp(range, _length);
    return [NSData dataWithBytes:range.length ? (const char *)_bytes + range.location : NULL length:range.length];
}

- (NSRange)rangeOfData:(NSData *)dataToFind options:(NSDataSearchOptions)mask range:(NSRange)searchRange {
    NSRange notFound = NSMakeRange(NSNotFound, 0);
    NSUInteger n = dataToFind.length;
    searchRange = _cr_data_clamp(searchRange, _length);
    if (n == 0 || n > searchRange.length) return notFound;
    const unsigned char *hay = (const unsigned char *)_bytes + searchRange.location;
    const void *needle = dataToFind.bytes;
    NSUInteger last = searchRange.length - n; /* the last start */
    BOOL backwards = (mask & NSDataSearchBackwards) != 0;
    if (mask & NSDataSearchAnchored) {
        NSUInteger at = backwards ? last : 0;
        return memcmp(hay + at, needle, n) == 0 ? NSMakeRange(searchRange.location + at, n) : notFound;
    }
    for (NSUInteger i = 0; i <= last; i++) {
        NSUInteger at = backwards ? last - i : i;
        if (memcmp(hay + at, needle, n) == 0) return NSMakeRange(searchRange.location + at, n);
    }
    return notFound;
}

- (NSString *)description {
    static const char hex[] = "0123456789abcdef";
    NSUInteger n = _length;
    const unsigned char *b = (const unsigned char *)_bytes;
    NSMutableData *text = [NSMutableData data];
    char head[64];
    int h = snprintf(head, sizeof head, "{length = %lu, bytes = 0x", (unsigned long)n);
    [text appendBytes:head length:(NSUInteger)h];
    if (n <= 24) {
        for (NSUInteger i = 0; i < n; i++) {
            char two[2] = { hex[b[i] >> 4], hex[b[i] & 15] };
            [text appendBytes:two length:2];
        }
    } else {
        /* the first 16 bytes and the last 8, in groups of 4 bytes */
        for (NSUInteger i = 0; i < 24; i++) {
            NSUInteger at = i < 16 ? i : n - 24 + i;
            if (i == 16) [text appendBytes:"... " length:4];
            char two[3] = { hex[b[at] >> 4], hex[b[at] & 15], ' ' };
            [text appendBytes:two length:2];
            if (i % 4 == 3) [text appendBytes:two + 2 length:1];
        }
    }
    [text appendBytes:"}" length:1];
    return [[NSString alloc] initWithBytes:text.bytes length:text.length encoding:NSUTF8StringEncoding];
}

- (id)mutableCopy {
    return [[NSMutableData alloc] initWithBytes:_bytes length:_length];
}

- (NSUInteger)length {
    return _length;
}

- (BOOL)isEqualToData:(NSData *)other {
    if (self == other) return YES;
    if (!other || _length != other->_length) return NO;
    return _length == 0 || memcmp(_bytes, other->_bytes, _length) == 0;
}

/* As in Foundation: the same bytes are equal data; the hash comes from the bytes */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSData class]]) return NO;
    return [self isEqualToData:object];
}

- (NSUInteger)hash {
    uint64_t h = 1469598103934665603ULL; /* FNV-1a */
    for (NSUInteger i = 0; i < _length; i++) {
        h = (h ^ ((const unsigned char *)_bytes)[i]) * 1099511628211ULL;
    }
    return (NSUInteger)h;
}

/* Data which cannot change is its own copy; the copy of mutable data is an immutable snapshot */
- (id)copy {
    if (![self isKindOfClass:[NSMutableData class]]) return self;
    return [[NSData alloc] initWithBytes:_bytes length:_length];
}

@end

/* --- NSMutableData --- */

@implementation NSMutableData

@dynamic length; /* the getter is NSData's, the setter is below */

+ (instancetype)dataWithCapacity:(NSUInteger)aNumItems {
    return [[self alloc] initWithCapacity:aNumItems];
}

+ (instancetype)dataWithLength:(NSUInteger)length {
    return [[self alloc] initWithLength:length];
}

- (instancetype)initWithCapacity:(NSUInteger)capacity {
    self = [super init];
    if (self) [self cr_reserve:capacity];
    return self;
}

- (instancetype)initWithLength:(NSUInteger)length {
    self = [super init];
    if (self) [self setLength:length];
    return self;
}

/* Room for at least `capacity` bytes (and always for 1, so mutableBytes is never NULL); grows by half to make
   appending cheap */
- (BOOL)cr_reserve:(NSUInteger)capacity {
    if (capacity < 1) capacity = 1;
    if (_bytes && _owns && capacity <= _capacity) return YES;
    NSUInteger grown = capacity;
    if (_bytes && capacity > _capacity && capacity < _capacity + _capacity / 2) grown = _capacity + _capacity / 2;
    void *bytes = malloc(grown);
    if (!bytes) return NO;
    if (_length > 0) memcpy(bytes, _bytes, _length);
    if (_owns) free(_bytes);
    _bytes = bytes;
    _capacity = grown;
    _owns = YES;
    return YES;
}

- (void *)mutableBytes {
    [self cr_reserve:_length];
    return _bytes;
}

- (void)setLength:(NSUInteger)length {
    if (![self cr_reserve:length]) return;
    if (length > _length) memset((char *)_bytes + _length, 0, length - _length);
    _length = length;
}

- (void)increaseLengthBy:(NSUInteger)extraLength {
    [self setLength:_length + extraLength];
}

- (void)appendBytes:(const void *)bytes length:(NSUInteger)length {
    if (length == 0) return;
    NSUInteger old = _length;
    /* (the bytes may be our own: reserve first, copy from where they are after a move) */
    const char *own = (const char *)_bytes;
    BOOL ours = bytes && own && (const char *)bytes >= own && (const char *)bytes < own + _length;
    NSUInteger offset = ours ? (NSUInteger)((const char *)bytes - own) : 0;
    if (![self cr_reserve:old + length]) return;
    memmove((char *)_bytes + old, ours ? (const char *)_bytes + offset : bytes, length);
    _length = old + length;
}

- (void)appendData:(NSData *)other {
    if (other) [self appendBytes:other.bytes length:other.length];
}

- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)replacementBytes length:(NSUInteger)replacementLength {
    range = _cr_data_clamp(range, _length);
    NSUInteger tail = _length - range.location - range.length;
    NSUInteger total = range.location + replacementLength + tail;
    if (replacementBytes && _bytes && (const char *)replacementBytes >= (const char *)_bytes &&
        (const char *)replacementBytes < (const char *)_bytes + _length) {
        /* from our own bytes: work on a copy */
        void *copy = malloc(replacementLength ? replacementLength : 1);
        if (!copy) return;
        memcpy(copy, replacementBytes, replacementLength);
        [self replaceBytesInRange:range withBytes:copy length:replacementLength];
        free(copy);
        return;
    }
    if (total > _length && ![self cr_reserve:total]) return;
    if (replacementLength != range.length && tail > 0) {
        memmove((char *)_bytes + range.location + replacementLength, (char *)_bytes + range.location + range.length, tail);
    }
    if (replacementLength > 0) {
        if (replacementBytes) memcpy((char *)_bytes + range.location, replacementBytes, replacementLength);
        else memset((char *)_bytes + range.location, 0, replacementLength);
    }
    _length = total;
}

- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes {
    [self replaceBytesInRange:range withBytes:bytes length:range.length];
}

- (void)resetBytesInRange:(NSRange)range {
    range = _cr_data_clamp(range, _length);
    if (range.length > 0) memset((char *)_bytes + range.location, 0, range.length);
}

- (void)setData:(NSData *)data {
    NSUInteger n = data.length;
    NSData *keep = data == self ? [data copy] : data;
    [self setLength:0];
    [self appendBytes:keep.bytes length:n];
}

@end

/* --- NSError --- */

NSString *const NSLocalizedDescriptionKey = @"NSLocalizedDescription";

@implementation NSError

+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(id)dict {
    (void)dict;
    NSError *err = [[self alloc] init];
    if (err) {
        err->_domain = [domain copy];
        err->_code = code;
    }
    return err;
}

- (NSString *)localizedDescription {
    return [NSString stringWithFormat:@"%@ (%ld)", _domain ?: @"Error", (long)_code];
}

@end

/* --- NSURL --- */

NSString *const NSURLErrorDomain = @"NSURLErrorDomain";

static int _cr_hex(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* The first `n` bytes of `s` */
static NSString *_cr_string(const char *s, size_t n) {
    char *copy = (char *)malloc(n + 1);
    if (!copy) return @"";
    memcpy(copy, s, n);
    copy[n] = 0;
    NSString *result = [NSString stringWithUTF8String:copy] ?: @"";
    free(copy);
    return result;
}

/* "%XX" replaced by its byte, but for "%00" and "%2F" (they cannot be part of a name, and stay as on macOS) */
static NSString *_cr_percent_decoded(const char *s, size_t length) {
    char *out = (char *)malloc(length + 1);
    if (!out) return @"";
    size_t n = 0;
    for (size_t i = 0; i < length; i++) {
        int byte = -1;
        if (s[i] == '%' && i + 2 < length && _cr_hex(s[i + 1]) >= 0 && _cr_hex(s[i + 2]) >= 0) {
            byte = _cr_hex(s[i + 1]) * 16 + _cr_hex(s[i + 2]);
        }
        if (byte > 0 && byte != '/') {
            out[n++] = (char)byte;
            i += 2;
        } else {
            out[n++] = s[i];
        }
    }
    NSString *result = _cr_string(out, n);
    free(out);
    return result;
}

/* Is `c` written as it is in a URL? Letters, digits and the characters of `others` are. */
static int _cr_url_allows(char c, const char *others) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || (c && strchr(others, c));
}

static char *_cr_url_put(char *out, char c, int asItIs) {
    if (asItIs) {
        *out++ = c;
    } else {
        *out++ = '%';
        *out++ = "0123456789ABCDEF"[(unsigned char)c >> 4];
        *out++ = "0123456789ABCDEF"[(unsigned char)c & 15];
    }
    return out;
}

/* A part of a file path, percent encoded as Foundation does it; returns where `out` has got to (at most 3 * length) */
static char *_cr_url_put_path(char *out, const char *path, size_t length) {
    for (size_t i = 0; i < length; i++) {
        out = _cr_url_put(out, path[i], _cr_url_allows(path[i], "-._~!$&'()*+,=:@/"));
    }
    return out;
}

/* Where the parts of a URL are: "scheme:" "//authority" path, then the query and the fragment */
typedef struct {
    size_t schemeLength; /* 0 without a scheme */
    int hasAuthority;
    size_t authority, authorityEnd;
    size_t path, pathEnd;
} _CRURLParts;

static _CRURLParts _cr_url_split(const char *s) {
    _CRURLParts parts = { 0, 0, 0, 0, 0, 0 };
    size_t i = 0;
    if ((s[0] >= 'a' && s[0] <= 'z') || (s[0] >= 'A' && s[0] <= 'Z')) {
        while (_cr_url_allows(s[i], "+-.")) i++;
        if (s[i] == ':') parts.schemeLength = i;
    }
    i = parts.schemeLength ? parts.schemeLength + 1 : 0;
    if (s[i] == '/' && s[i + 1] == '/') {
        parts.hasAuthority = 1;
        parts.authority = i + 2;
        parts.authorityEnd = parts.authority + strcspn(s + parts.authority, "/?#");
        i = parts.authorityEnd;
    }
    parts.path = i;
    parts.pathEnd = i + strcspn(s + i, "?#");
    return parts;
}

/* The path of a file URL with this host and this (decoded) path */
static NSString *_cr_file_url_path(NSString *host, NSString *path) {
    BOOL local = host.length == 0 || [host caseInsensitiveCompare:@"localhost"] == NSOrderedSame;
#ifdef _WIN32
    path = [path stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if (host.length == 2 && [host characterAtIndex:1] == ':') {
        path = [host stringByAppendingString:path]; /* "file://C:/..." */
    } else if (!local) {
        path = [NSString stringWithFormat:@"//%@%@", host, path]; /* a share: "file://server/share/..." */
    } else {
        const char *s = [path UTF8String];
        if (s[0] == '/' && s[1] && s[2] == ':') path = [path substringFromIndex:1]; /* "file:///C:/..." */
        if (path.length == 2 && [path characterAtIndex:1] == ':') path = [path stringByAppendingString:@"/"];
    }
#else
    (void)local;
#endif
    const char *s = [path UTF8String];
    size_t length = strlen(s);
    while (length > 1 && s[length - 1] == '/') {
#ifdef _WIN32
        if (length == 3 && s[1] == ':') break;
#endif
        length--;
    }
    return _cr_string(s, length);
}

@implementation NSURL {
    NSString *_urlPath; /* the decoded path of a URL which is not a file URL */
}

+ (instancetype)URLWithString:(NSString *)URLString {
    return [[self alloc] initWithString:URLString];
}

+ (instancetype)fileURLWithPath:(NSString *)path {
    return [[self alloc] initFileURLWithPath:path];
}

+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir {
    return [[self alloc] _initFileURLWithPath:path directory:isDir ? 1 : 0];
}

- (instancetype)initWithString:(NSString *)URLString {
    if (!URLString || URLString.length == 0) {
        return nil;
    }
    self = [super init];
    if (!self) return nil;

    /* what cannot be in a URL is percent encoded; escapes which are there stay */
    const char *given = [URLString UTF8String];
    _CRURLParts parts = _cr_url_split(given);
    char *encoded = (char *)malloc(3 * strlen(given) + 1);
    if (!encoded) return nil;
    char *out = encoded;
    BOOL fragment = NO;
    for (size_t i = 0; given[i]; i++) {
        char c = given[i];
        BOOL inAuthority = parts.hasAuthority && i >= parts.authority && i < parts.authorityEnd;
        BOOL asItIs = _cr_url_allows(c, "-._~!$&'()*+,;=:@/?") || (inAuthority && (c == '[' || c == ']')) ||
            (c == '%' && _cr_hex(given[i + 1]) >= 0 && _cr_hex(given[i + 2]) >= 0) || (c == '#' && !fragment);
        fragment = fragment || c == '#';
        out = _cr_url_put(out, c, asItIs);
    }
    *out = 0;
    _absoluteString = [NSString stringWithUTF8String:encoded];

    parts = _cr_url_split(encoded);
    if (parts.schemeLength) _scheme = _cr_string(encoded, parts.schemeLength);
    _fileURL = _scheme && [_scheme caseInsensitiveCompare:@"file"] == NSOrderedSame;
    size_t length = parts.pathEnd - parts.path;
    NSString *path = _cr_percent_decoded(encoded + parts.path, length);
    /* "scheme:something" has no path of folders and files */
    BOOL opaque = parts.schemeLength && !parts.hasAuthority && encoded[parts.path] != '/';
    if (_fileURL) {
        NSString *host = _cr_percent_decoded(encoded + parts.authority, parts.authorityEnd - parts.authority);
        if (!opaque && (host.length > 0 || length > 0)) _path = _cr_file_url_path(host, path);
    } else {
        const char *s = opaque ? "" : [path UTF8String];
        size_t n = strlen(s);
        while (n > 1 && s[n - 1] == '/') n--;
        _urlPath = _cr_string(s, n);
    }
    free(encoded);
    return self;
}

- (instancetype)initFileURLWithPath:(NSString *)path {
    return [self _initFileURLWithPath:path directory:-1];
}

/* `directory`: 1 and 0 as the caller says, -1 to look at the file system (and at a trailing separator) */
- (instancetype)_initFileURLWithPath:(NSString *)path directory:(int)directory {
    if (path.length == 0) return nil;
    self = [super init];
    if (!self) return nil;

    char *absolute = _CRPlatformAbsolutePath([path UTF8String]);
    const char *s = absolute ? absolute : [path UTF8String];
    size_t length = strlen(s);
    BOOL trailing = s[length - 1] == '/';
    while (length > 1 && s[length - 1] == '/') {
#ifdef _WIN32
        if (length == 3 && s[1] == ':') break;
#endif
        length--;
    }
    _fileURL = YES;
    _scheme = @"file";
    _path = _cr_string(s, length);
    free(absolute);

    if (directory < 0) {
        int isDirectory = 0;
        directory = trailing || (_CRPlatformStat([_path UTF8String], &isDirectory) == 0 && isDirectory);
    }

    const char *p = [_path UTF8String];
    char *url = (char *)malloc(sizeof("file:///") + 3 * length + 1);
    if (!url) return nil;
    char *out = url;
    memcpy(out, "file://", 7);
    out += 7;
#ifdef _WIN32
    if (p[0] == '/' && p[1] == '/') {
        p += 2; /* "//server/share": the server is the host of the URL */
        length -= 2;
    } else if (p[0] != '/') {
        *out++ = '/'; /* "C:/..." */
    }
#endif
    out = _cr_url_put_path(out, p, length);
    if (directory && out[-1] != '/') *out++ = '/';
    *out = 0;
    _absoluteString = [NSString stringWithUTF8String:url];
    free(url);
    return self;
}

- (NSString *)lastPathComponent {
    return [(_fileURL ? _path : _urlPath) lastPathComponent];
}

- (NSString *)pathExtension {
    return [(_fileURL ? _path : _urlPath) pathExtension];
}

/* `directory`: 1 and 0 as the caller says, -1 to look at the file system (file URLs) */
- (NSURL *)_URLByAppendingPathComponent:(NSString *)pathComponent directory:(int)directory {
    if (!pathComponent) return nil;
#ifdef _WIN32
    if (_fileURL) pathComponent = [pathComponent stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
#endif
    const char *s = [_absoluteString UTF8String];
    const char *component = [pathComponent UTF8String];
    while (*component == '/') component++;
    _CRURLParts parts = _cr_url_split(s);

    size_t end = parts.pathEnd;
    while (end > parts.path && s[end - 1] == '/') end--;
    char *url = (char *)malloc(strlen(s) + 3 * strlen(component) + 3);
    if (!url) return nil;
    memcpy(url, s, end);
    char *out = url + end;
    if (parts.hasAuthority || parts.pathEnd > parts.path) *out++ = '/';
    out = _cr_url_put_path(out, component, strlen(component));
    char *start = url + parts.path;
    if (directory == 1 && out > start && out[-1] != '/') *out++ = '/';
    while (directory == 0 && out > start + 1 && out[-1] == '/') out--;
    BOOL hasSlash = out > start && out[-1] == '/';
    strcpy(out, s + parts.pathEnd); /* the query and the fragment */
    NSURL *result = [NSURL URLWithString:[NSString stringWithUTF8String:url]];
    free(url);

    int isDirectory = 0;
    if (directory < 0 && !hasSlash && result.fileURL && result.path &&
        _CRPlatformStat([result.path UTF8String], &isDirectory) == 0 && isDirectory) {
        return [self _URLByAppendingPathComponent:pathComponent directory:1];
    }
    return result;
}

- (NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent {
    return [self _URLByAppendingPathComponent:pathComponent directory:-1];
}

- (NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent isDirectory:(BOOL)isDirectory {
    return [self _URLByAppendingPathComponent:pathComponent directory:isDirectory ? 1 : 0];
}

/* As in Foundation: URLs with the same address are equal */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSURL class]]) return NO;
    return [_absoluteString isEqualToString:((NSURL *)object)->_absoluteString];
}

- (NSUInteger)hash {
    return [_absoluteString hash];
}

@end

/* --- NSURLResponse / NSURLSessionDataTask / NSURLSession (the transport is _CRPlatformHTTPGet) --- */

@interface NSURLResponse ()
@property (readwrite, copy) NSString *MIMEType;
- (instancetype)_initWithURL:(NSURL *)url;
@end

@implementation NSURLResponse

- (instancetype)_initWithURL:(NSURL *)url {
    self = [super init];
    if (self) {
        _URL = url;
    }
    return self;
}

@end

@interface NSHTTPURLResponse () {
@public
    NSInteger _statusCode;
    NSDictionary *_allHeaderFields;
}
@end

@implementation NSHTTPURLResponse

- (NSInteger)statusCode {
    return _statusCode;
}

- (NSDictionary *)allHeaderFields {
    return _allHeaderFields;
}

@end

/* "Name: value" lines into a dictionary; the values of a repeated name are joined with ", " */
static NSDictionary *_cr_header_fields(const char *lines) {
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    while (lines && *lines) {
        size_t length = strcspn(lines, "\r\n");
        const char *colon = memchr(lines, ':', length);
        if (colon && colon > lines) {
            const char *from = colon + 1, *to = lines + length;
            while (from < to && (*from == ' ' || *from == '\t')) from++;
            while (to > from && (to[-1] == ' ' || to[-1] == '\t')) to--;
            char *name = strndup(lines, (size_t)(colon - lines));
            char *value = strndup(from, (size_t)(to - from));
            NSString *key = name ? [NSString stringWithUTF8String:name] : nil;
            NSString *text = value ? [NSString stringWithUTF8String:value] : nil;
            free(name);
            free(value);
            if (key && text) {
                for (NSString *other in [fields allKeys]) {
                    if ([other caseInsensitiveCompare:key] == NSOrderedSame) {
                        key = other;
                        text = [NSString stringWithFormat:@"%@, %@", fields[other], text];
                        break;
                    }
                }
                fields[key] = text;
            }
        }
        lines += length;
        lines += strspn(lines, "\r\n");
    }
    return fields;
}

/* The type of a Content-Type value, without its parameters; nil without one */
static NSString *_cr_mime_type(NSDictionary *fields) {
    for (NSString *name in [fields allKeys]) {
        if ([name caseInsensitiveCompare:@"Content-Type"] != NSOrderedSame) continue;
        NSString *type = [[fields[name] componentsSeparatedByString:@";"] firstObject];
        type = [type stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        return type.length ? [type lowercaseString] : nil;
    }
    return nil;
}

typedef void (^_CRSessionCompletion)(NSData *data, NSURLResponse *response, NSError *error);

static int _cr_transfer_cancelled(void *context) {
    atomic_int *cancelled = (atomic_int *)context;
    return atomic_load(cancelled) ? 1 : 0;
}

@interface NSURLSessionDataTask () {
@public
    NSURL *_url;
    _CRSessionCompletion _completion; /* for whoever sets _completed, who calls it: once */
    atomic_int _resumed;
    atomic_int _cancelled;
    atomic_int _completed;
}
- (instancetype)_initWithURL:(NSURL *)url completion:(_CRSessionCompletion)completion;
- (void)_completeWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error;
@end

static NSError *_cr_url_error_with_code(NSInteger code) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil];
}

static void _cr_load_file(NSURLSessionDataTask *task) {
    NSData *data = [NSData dataWithContentsOfFile:task->_url.path];
    if (data) {
        [task _completeWithData:data response:[[NSURLResponse alloc] _initWithURL:task->_url] error:nil];
    } else {
        [task _completeWithData:nil response:nil error:_cr_url_error_with_code(NSURLErrorFileDoesNotExist)];
    }
}

static void _cr_load_http(NSURLSessionDataTask *task) {
    _CRHTTPResponse answer;
    long result = _CRPlatformHTTPGet([task->_url.absoluteString UTF8String], _cr_transfer_cancelled,
                                     &task->_cancelled, &answer);
    if (result != 0) {
        [task _completeWithData:nil response:nil error:_cr_url_error_with_code((NSInteger)result)];
        return;
    }
    NSURL *url = answer.url ? [NSURL URLWithString:[NSString stringWithUTF8String:answer.url]] : nil;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] _initWithURL:url ?: task->_url];
    response->_statusCode = (NSInteger)answer.status;
    response->_allHeaderFields = _cr_header_fields(answer.headers);
    response.MIMEType = _cr_mime_type(response->_allHeaderFields);
    /* an empty body is empty data, not none */
    NSData *data = answer.length ? [NSData dataWithBytes:answer.body length:answer.length] : [NSData data];
    free(answer.body);
    free(answer.headers);
    free(answer.url);
    [task _completeWithData:data response:response error:nil];
}

static void *_cr_session_worker(void *arg) {
    @autoreleasepool {
        NSURLSessionDataTask *task = (__bridge_transfer NSURLSessionDataTask *)arg;
        NSString *scheme = [task->_url.scheme lowercaseString];
        if (atomic_load(&task->_cancelled)) {
            [task _completeWithData:nil response:nil error:_cr_url_error_with_code(NSURLErrorCancelled)];
        } else if (task->_url.isFileURL) {
            _cr_load_file(task);
        } else if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
            _cr_load_http(task);
        } else {
            [task _completeWithData:nil response:nil error:_cr_url_error_with_code(NSURLErrorUnsupportedURL)];
        }
    }
    return NULL;
}

/* The completion handler of a cancelled task, without waiting for the transfer to notice */
static void *_cr_session_cancelled(void *arg) {
    @autoreleasepool {
        NSURLSessionDataTask *task = (__bridge_transfer NSURLSessionDataTask *)arg;
        _CRSessionCompletion completion = task->_completion;
        task->_completion = nil;
        if (completion) completion(nil, nil, _cr_url_error_with_code(NSURLErrorCancelled));
    }
    return NULL;
}

static void _cr_start_thread(void *(*function)(void *), NSURLSessionDataTask *task) {
    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    void *retained = (__bridge_retained void *)task;
    if (pthread_create(&tid, &attr, function, retained) != 0) {
        NSURLSessionDataTask *releaseOnFail = (__bridge_transfer NSURLSessionDataTask *)retained;
        (void)releaseOnFail;
    }
    pthread_attr_destroy(&attr);
}

@implementation NSURLSessionDataTask

- (instancetype)_initWithURL:(NSURL *)url completion:(_CRSessionCompletion)completion {
    self = [super init];
    if (self) {
        _url = url;
        _completion = [completion copy];
        atomic_init(&_resumed, 0);
        atomic_init(&_cancelled, 0);
        atomic_init(&_completed, 0);
    }
    return self;
}

- (void)_completeWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    if (atomic_exchange(&_completed, 1)) return;
    _CRSessionCompletion completion = _completion;
    _completion = nil;
    if (completion) completion(data, response, error);
}

- (void)resume {
    if (!atomic_exchange(&_resumed, 1)) _cr_start_thread(_cr_session_worker, self);
}

- (void)cancel {
    atomic_store(&_cancelled, 1);
    atomic_store(&_resumed, 1);
    if (!atomic_exchange(&_completed, 1)) _cr_start_thread(_cr_session_cancelled, self);
}

@end

@implementation NSURLSession

+ (NSURLSession *)sharedSession {
    static NSURLSession *shared = nil;
    if (!shared) {
        shared = [[NSURLSession alloc] init];
    }
    return shared;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler {
    return [[NSURLSessionDataTask alloc] _initWithURL:url completion:completionHandler];
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler {
    return [self dataTaskWithURL:request.URL completionHandler:completionHandler];
}

@end
