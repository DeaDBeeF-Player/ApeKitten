/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <errno.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import "_CRPlatform.h"
#import "_CRFileErrors.h"
#import "_CRUtf.h"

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

/* The bytes of the file at `path` (read to its end, whatever size it says it has), or NULL with the errno value of the
   failure in *error; *length is their number. To be freed. */
static void *_cr_read_file(const char *path, size_t *length, int *error) {
    int isDirectory = 0;
    int result = _CRPlatformStat(path, &isDirectory);
    if (result == 0 && isDirectory) result = EISDIR;
    if (result != 0) {
        *error = result;
        return NULL;
    }
    errno = 0;
    FILE *fp = _CRPlatformFopen(path, "rb");
    if (!fp) {
        *error = errno ? errno : EIO;
        return NULL;
    }
    size_t capacity = 0, n = 0;
    if (fseek(fp, 0, SEEK_END) == 0) {
        long size = ftell(fp);
        if (size > 0) capacity = (size_t)size;
        fseek(fp, 0, SEEK_SET);
    }
    capacity += 1; /* (the end is where a read gives nothing) */
    unsigned char *bytes = malloc(capacity);
    while (bytes) {
        n += fread(bytes + n, 1, capacity - n, fp);
        if (n < capacity) break;
        unsigned char *grown = realloc(bytes, capacity * 2);
        if (!grown) {
            free(bytes);
            bytes = NULL;
            break;
        }
        bytes = grown;
        capacity *= 2;
    }
    if (!bytes) {
        *error = ENOMEM;
    } else if (ferror(fp)) {
        *error = errno ? errno : EIO;
        free(bytes);
        bytes = NULL;
    }
    fclose(fp);
    *length = n;
    return bytes;
}

+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    return [self dataWithContentsOfFile:path options:0 error:NULL];
}

+ (instancetype)dataWithContentsOfFile:(NSString *)path options:(NSDataReadingOptions)readOptionsMask error:(NSError **)errorPtr {
    (void)readOptionsMask;
    if (path.length == 0) {
        /* (as on macOS: not even looked for, so the error has neither a path nor one of the system) */
        if (errorPtr) *errorPtr = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadInvalidFileNameError userInfo:nil];
        return nil;
    }
    int error = ENOENT;
    size_t length = 0;
    void *bytes = _cr_read_file([path UTF8String], &length, &error);
    if (!bytes) {
        if (errorPtr) *errorPtr = _CRFileError(error, NO, path);
        return nil;
    }
    if (length == 0) {
        free(bytes);
        return [self data];
    }
    return [[self alloc] initWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}

+ (instancetype)dataWithContentsOfURL:(NSURL *)url {
    return [self dataWithContentsOfURL:url options:0 error:NULL];
}

+ (instancetype)dataWithContentsOfURL:(NSURL *)url options:(NSDataReadingOptions)readOptionsMask error:(NSError **)errorPtr {
    if (!url.isFileURL || !url.path) {
        /* (macOS loads http addresses too; other schemes fail like this) */
        if (errorPtr) *errorPtr = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnknownError
                                                  userInfo:url ? @{ NSURLErrorKey : url } : nil];
        return nil;
    }
    return [self dataWithContentsOfFile:url.path options:readOptionsMask error:errorPtr];
}

/* Writes the bytes and closes the file: 0, or the errno value of the first failure (also of the close, which writes what
   was buffered); `sync`: not before they are on the disk */
static int _cr_write_and_close(FILE *fp, const void *bytes, NSUInteger length, BOOL sync) {
    int error = 0;
    errno = 0;
    if (length > 0 && fwrite(bytes, 1, length, fp) != length) error = errno ? errno : EIO;
    if (sync && error == 0) error = _CRPlatformSyncFile(fp);
    errno = 0;
    if (fclose(fp) != 0 && error == 0) error = errno ? errno : EIO;
    return error;
}

/* 0, or the errno value of the failure */
static int _cr_write_file(const char *path, const void *bytes, NSUInteger length, NSDataWritingOptions mask, BOOL sync) {
    int isDirectory = 0;
    if (_CRPlatformStat(path, &isDirectory) == 0 && isDirectory) {
        /* (an atomic write replaces a link, also one which leads to a directory) */
        BOOL replaces = (mask & NSDataWritingAtomic) && !(mask & NSDataWritingWithoutOverwriting);
        if (!replaces || !_CRPlatformIsLink(path)) return EISDIR;
    }
    int error = 0;
    if (mask & NSDataWritingWithoutOverwriting) {
        FILE *fp = _CRPlatformCreateFile(path, &error);
        return fp ? _cr_write_and_close(fp, bytes, length, sync) : error;
    }
    if (!(mask & NSDataWritingAtomic)) {
        errno = 0;
        FILE *fp = _CRPlatformFopen(path, "wb");
        if (!fp) {
            error = errno ? errno : EIO;
            /* (the C library of Windows says ENOENT or EINVAL for a path which goes through a file, the platform layer
               tells it apart) */
            if ((error == ENOENT || error == EINVAL) && _CRPlatformStat(path, NULL) == ENOTDIR) error = ENOTDIR;
            return error;
        }
        return _cr_write_and_close(fp, bytes, length, sync);
    }
    /* atomically: into a new file next to it, which then takes its place; a failure leaves the old file as it was */
    static atomic_uint counter;
    size_t size = strlen(path) + 32;
    char *temporary = malloc(size);
    if (!temporary) return ENOMEM;
    FILE *fp = NULL;
    for (int attempt = 0; attempt < 100 && !fp; attempt++) {
        unsigned noise = (unsigned)(_CRPlatformUnixTime() * 1e6) ^ (atomic_fetch_add(&counter, 1) * 2654435761u);
        snprintf(temporary, size, "%s.%08x~", path, noise);
        fp = _CRPlatformCreateFile(temporary, &error);
        if (!fp && error != EEXIST) break;
    }
    if (fp) {
        error = _cr_write_and_close(fp, bytes, length, sync);
        if (error == 0) error = _CRPlatformReplaceFile(temporary, path);
        if (error != 0) _CRPlatformRemove(temporary);
    }
    free(temporary);
    return error;
}

- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile {
    return [self writeToFile:path options:useAuxiliaryFile ? NSDataWritingAtomic : 0 error:NULL];
}

- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)writeOptionsMask error:(NSError **)errorPtr {
    int error = path.length > 0 ? _cr_write_file([path UTF8String], _bytes, _length, writeOptionsMask, NO) : ENOENT;
    if (error != 0 && errorPtr) *errorPtr = _CRFileError(error, YES, path);
    return error == 0;
}

/* Atomically, and the new file is on the disk before it takes the place of the old one: a computer which stops in the
   middle has one of the two, not an empty file. 0, or the errno value of the failure. */
int _CRDataReplaceFile(NSData *data, NSString *path) {
    return _cr_write_file([path UTF8String], data->_bytes, data->_length, NSDataWritingAtomic, YES);
}

- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically {
    return [self writeToURL:url options:atomically ? NSDataWritingAtomic : 0 error:NULL];
}

- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)writeOptionsMask error:(NSError **)errorPtr {
    if (!url.isFileURL || !url.path) {
        if (errorPtr) *errorPtr = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnsupportedSchemeError
                                                  userInfo:url ? @{ NSURLErrorKey : url } : nil];
        return NO;
    }
    return [self writeToFile:url.path options:writeOptionsMask error:errorPtr];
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

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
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
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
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

NSErrorDomain const NSCocoaErrorDomain = @"NSCocoaErrorDomain";
NSErrorDomain const NSPOSIXErrorDomain = @"NSPOSIXErrorDomain";
NSErrorUserInfoKey const NSLocalizedDescriptionKey = @"NSLocalizedDescription";
NSErrorUserInfoKey const NSUnderlyingErrorKey = @"NSUnderlyingError";
NSErrorUserInfoKey const NSFilePathErrorKey = @"NSFilePath";
NSErrorUserInfoKey const NSURLErrorKey = @"NSURL";
NSErrorUserInfoKey const NSStringEncodingErrorKey = @"NSStringEncoding";

@implementation NSError

+ (instancetype)errorWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(NSDictionary *)dict {
    return [[self alloc] initWithDomain:domain code:code userInfo:dict];
}

- (instancetype)initWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(NSDictionary *)dict {
    self = [super init];
    if (self) {
        _domain = [domain copy];
        _code = code;
        _userInfo = [dict isKindOfClass:[NSDictionary class]] ? [dict copy] : @{};
    }
    return self;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

- (NSString *)localizedDescription {
    NSString *given = _userInfo[NSLocalizedDescriptionKey];
    if ([given isKindOfClass:[NSString class]]) return given;
    NSError *posix = self;
    if (![_domain isEqualToString:NSPOSIXErrorDomain]) posix = _userInfo[NSUnderlyingErrorKey];
    if ([posix isKindOfClass:[NSError class]] && [posix.domain isEqualToString:NSPOSIXErrorDomain] && posix.code > 0) {
        return [NSString stringWithFormat:@"The operation couldn\u2019t be completed. %s", strerror((int)posix.code)];
    }
    return [NSString stringWithFormat:@"The operation couldn\u2019t be completed. (%@ error %ld.)", _domain ?: @"",
                                      (long)_code];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"Error Domain=%@ Code=%ld \"%@\"", _domain, (long)_code, self.localizedDescription];
}

@end

/* The code of a Cocoa error for the failure `error` (an errno value) of reading or writing a file, as Foundation has
   them on macOS */
static NSInteger _cr_file_error_code(int error, BOOL writing) {
    switch (error) {
    case ENOENT: return writing ? NSFileNoSuchFileError : NSFileReadNoSuchFileError;
    case EPERM:
    case EACCES: return writing ? NSFileWriteNoPermissionError : NSFileReadNoPermissionError;
    case ENAMETOOLONG: return writing ? NSFileWriteInvalidFileNameError : NSFileReadInvalidFileNameError;
    case EEXIST: return writing ? NSFileWriteFileExistsError : NSFileReadUnknownError;
    case EROFS: return writing ? NSFileWriteVolumeReadOnlyError : NSFileReadUnknownError;
#ifdef EDQUOT
    case EDQUOT:
#endif
    case ENOSPC: return writing ? NSFileWriteOutOfSpaceError : NSFileReadUnknownError;
    case EFBIG: return writing ? NSFileWriteUnknownError : NSFileReadTooLargeError;
    default: return writing ? NSFileWriteUnknownError : NSFileReadUnknownError;
    }
}

NSError *_CRFileError(int error, BOOL writing, NSString *path) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (path) {
        info[NSFilePathErrorKey] = path;
        /* (as on macOS, without a slash at the end for a directory; the current directory for an empty path) */
        NSURL *url = path.length ? [NSURL fileURLWithPath:path isDirectory:NO] : [NSURL fileURLWithPath:@"." isDirectory:YES];
        if (url) info[NSURLErrorKey] = url;
    }
    if (error > 0) info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSPOSIXErrorDomain code:error userInfo:nil];
    return [NSError errorWithDomain:NSCocoaErrorDomain code:_cr_file_error_code(error, writing) userInfo:info];
}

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

/* Every "%XX" replaced by its byte (but "%00", which a string cannot hold); nil when the bytes are not UTF-8, as
   Foundation has it for the parts of a URL which is not a file URL */
static NSString *_cr_percent_decoded_all(const char *s, size_t length) {
    char *out = (char *)malloc(length + 1);
    if (!out) return nil;
    size_t n = 0;
    for (size_t i = 0; i < length; i++) {
        int byte = -1;
        if (s[i] == '%' && i + 2 < length && _cr_hex(s[i + 1]) >= 0 && _cr_hex(s[i + 2]) >= 0) {
            byte = _cr_hex(s[i + 1]) * 16 + _cr_hex(s[i + 2]);
        }
        if (byte > 0) {
            out[n++] = (char)byte;
            i += 2;
        } else {
            out[n++] = s[i];
        }
    }
    NSString *result = cr_utf8_validate(out, n) ? _cr_string(out, n) : nil;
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

/* Where the parts of the authority [from, to) are: "user:password@" "host" (an IPv6 address in brackets) ":port" */
typedef struct {
    int hasUser, hasPassword, hasPort;
    size_t user, userEnd, password, passwordEnd, host, hostEnd, port, portEnd;
} _CRAuthorityParts;

static _CRAuthorityParts _cr_authority_split(const char *s, size_t from, size_t to) {
    _CRAuthorityParts a;
    memset(&a, 0, sizeof a);
    size_t at = to;
    for (size_t i = from; i < to; i++) {
        if (s[i] == '@') at = i;
    }
    a.host = from;
    if (at < to) {
        a.hasUser = 1;
        a.user = from;
        a.userEnd = at;
        for (size_t i = from; i < at; i++) {
            if (s[i] == ':') {
                a.userEnd = i;
                a.hasPassword = 1;
                a.password = i + 1;
                a.passwordEnd = at;
                break;
            }
        }
        a.host = at + 1;
    }
    size_t i = a.host;
    if (i < to && s[i] == '[') {
        while (i < to && s[i] != ']') i++;
        if (i < to) i++;
    }
    while (i < to && s[i] != ':') i++;
    a.hostEnd = i;
    if (i < to) {
        a.hasPort = 1;
        a.port = i + 1;
        a.portEnd = to;
    }
    return a;
}

/* The authority of an absolute string, if it has one */
static BOOL _cr_url_authority(const char *s, _CRAuthorityParts *authority) {
    _CRURLParts parts = _cr_url_split(s);
    if (!parts.hasAuthority) return NO;
    *authority = _cr_authority_split(s, parts.authority, parts.authorityEnd);
    return YES;
}

/* The path of a URL is that of its address without one trailing "/" (as on macOS: "/a//" is "/a/"), but "/" (and on
   Windows "C:/") stays */
static NSString *_cr_url_path_without_slash(NSString *path) {
    const char *s = [path UTF8String];
    size_t length = strlen(s);
    if (length > 1 && s[length - 1] == '/') {
#ifdef _WIN32
        if (length == 3 && s[1] == ':') return path;
#endif
        return _cr_string(s, length - 1);
    }
    return path;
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
    return _cr_url_path_without_slash(path);
}

@implementation NSURL

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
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
    if (parts.hasAuthority) {
        /* a port is digits (an empty one is none) */
        _CRAuthorityParts authority = _cr_authority_split(encoded, parts.authority, parts.authorityEnd);
        for (size_t i = authority.port; authority.hasPort && i < authority.portEnd; i++) {
            if (encoded[i] < '0' || encoded[i] > '9') {
                free(encoded);
                return nil;
            }
        }
    }
    if (parts.schemeLength) _scheme = _cr_string(encoded, parts.schemeLength);
    _fileURL = _scheme && [_scheme caseInsensitiveCompare:@"file"] == NSOrderedSame;
    size_t length = parts.pathEnd - parts.path;
    /* "scheme:something" has no path of folders and files (its path is nil) */
    BOOL opaque = parts.schemeLength && !parts.hasAuthority && encoded[parts.path] != '/';
    if (_fileURL) {
        NSString *path = _cr_percent_decoded(encoded + parts.path, length);
        NSString *host = _cr_percent_decoded(encoded + parts.authority, parts.authorityEnd - parts.authority);
        if (!opaque && (host.length > 0 || length > 0)) _path = _cr_file_url_path(host, path);
    } else if (!opaque) {
        /* all escapes are decoded ("%2F" too); a path which is not UTF-8 then is nil */
        NSString *path = _cr_percent_decoded_all(encoded + parts.path, length);
        _path = path ? _cr_url_path_without_slash(path) : nil;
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
    size_t full = strlen(s), length = full;
    BOOL trailing = s[length - 1] == '/';
    while (length > 1 && s[length - 1] == '/') {
#ifdef _WIN32
        if (length == 3 && s[1] == ':') break;
#endif
        length--;
    }
    _fileURL = YES;
    _scheme = @"file";
    NSString *bare = _cr_string(s, length); /* without the trailing separators */
    NSString *given = _cr_string(s, full);
    free(absolute);

    if (directory < 0) {
        int isDirectory = 0;
        directory = trailing || (_CRPlatformStat([bare UTF8String], &isDirectory) == 0 && isDirectory);
    }
    /* as on macOS, the separators at the end of a directory's path stay in the address ("/a//" is "file:///a//", its
       path "/a/"); a file has none */
    if (directory && trailing) {
        length = full;
        _path = _cr_url_path_without_slash(given);
    } else {
        _path = bare;
    }

    const char *p = [given UTF8String];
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
    return _path ? [_path lastPathComponent] : nil;
}

- (NSString *)pathExtension {
    return _path ? [_path pathExtension] : nil;
}

- (NSString *)host {
    _CRAuthorityParts a;
    const char *s = [_absoluteString UTF8String];
    if (!_cr_url_authority(s, &a)) return nil;
    size_t from = a.host, to = a.hostEnd;
    if (to > from + 1 && s[from] == '[' && s[to - 1] == ']') {
        from++; /* an IPv6 address, without its brackets */
        to--;
    }
    return to > from ? _cr_percent_decoded_all(s + from, to - from) : nil;
}

- (NSNumber *)port {
    _CRAuthorityParts a;
    const char *s = [_absoluteString UTF8String];
    if (!_cr_url_authority(s, &a) || !a.hasPort || a.portEnd == a.port) return nil;
    long long value = 0;
    for (size_t i = a.port; i < a.portEnd && value < 0x7fffffff; i++) value = value * 10 + (s[i] - '0');
    return @((NSInteger)value);
}

- (NSString *)user {
    _CRAuthorityParts a;
    const char *s = [_absoluteString UTF8String];
    if (!_cr_url_authority(s, &a) || !a.hasUser) return nil;
    return _cr_percent_decoded_all(s + a.user, a.userEnd - a.user);
}

- (NSString *)password {
    _CRAuthorityParts a;
    const char *s = [_absoluteString UTF8String];
    if (!_cr_url_authority(s, &a) || !a.hasPassword) return nil;
    return _cr_percent_decoded_all(s + a.password, a.passwordEnd - a.password);
}

/* What follows "?" up to the fragment, as it is written (not decoded) */
- (NSString *)query {
    const char *s = [_absoluteString UTF8String];
    _CRURLParts parts = _cr_url_split(s);
    if (s[parts.pathEnd] != '?') return nil;
    const char *from = s + parts.pathEnd + 1;
    return _cr_string(from, strcspn(from, "#"));
}

/* What follows the first "#", as it is written */
- (NSString *)fragment {
    const char *hash = strchr([_absoluteString UTF8String], '#');
    return hash ? [NSString stringWithUTF8String:hash + 1] : nil;
}

/* `directory`: 1 and 0 as the caller says, -1 to look at the file system (file URLs). As on macOS the component joins
   the path with one "/" when neither has one there, and as it is otherwise ("a/" and "/b" make "a//b"); isDirectory
   YES adds a "/" (a file URL gets none when the component ends with one), NO takes the "/" at the end of the
   component away in a file URL and keeps it in other URLs. A URL with no path of folders ("mailto:...") has none. */
- (NSURL *)_URLByAppendingPathComponent:(NSString *)pathComponent directory:(int)directory {
    if (!pathComponent || !_path) return nil;
#ifdef _WIN32
    if (_fileURL) pathComponent = [pathComponent stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
#endif
    const char *s = [_absoluteString UTF8String];
    const char *component = [pathComponent UTF8String];
    size_t componentLength = strlen(component);
    while (_fileURL && directory == 0 && componentLength > 0 && component[componentLength - 1] == '/') componentLength--;
    _CRURLParts parts = _cr_url_split(s);

    size_t end = parts.pathEnd;
    char *url = (char *)malloc(strlen(s) + 3 * componentLength + 3);
    if (!url) return nil;
    memcpy(url, s, end);
    char *out = url + end;
    char *start = url + parts.path;
    if (!(out > start && out[-1] == '/') && component[0] != '/') *out++ = '/';
    out = _cr_url_put_path(out, component, componentLength);
    if (directory == 1 && !(_fileURL && out > start && out[-1] == '/')) *out++ = '/';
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

/* The name as it is spelled in the fields of a head, whatever its case; nil if it is not there */
static NSString *_cr_field_name(NSDictionary *fields, NSString *name) {
    for (NSString *other in fields) {
        if ([other caseInsensitiveCompare:name] == NSOrderedSame) return other;
    }
    return nil;
}

/* The fields of a head: a lookup ignores the case of the name, the keys are spelled as they came (as on macOS) */
@interface _CRHeaderFields : NSDictionary
@end

@implementation _CRHeaderFields

- (id)objectForKey:(id)aKey {
    id value = [super objectForKey:aKey];
    if (value || ![aKey isKindOfClass:[NSString class]]) return value;
    return [super objectForKey:_cr_field_name(self, aKey)];
}

@end

/* --- NSURLRequest --- */

/* NSURLRequest has the setters as well, for NSMutableURLRequest, which declares them */
@interface NSURLRequest () {
    NSMutableDictionary<NSString *, NSString *> *_fields; /* nil until there is one */
}
@property (nullable, readwrite, copy) NSURL *URL;
@property (readwrite) NSURLRequestCachePolicy cachePolicy;
@property (readwrite) NSTimeInterval timeoutInterval;
@property (nullable, readwrite, copy) NSString *HTTPMethod;
@property (nullable, readwrite, copy) NSDictionary<NSString *, NSString *> *allHTTPHeaderFields;
@property (nullable, readwrite, copy) NSData *HTTPBody;
@property (readwrite) BOOL HTTPShouldHandleCookies;
@property (nullable, readwrite, copy) NSURL *mainDocumentURL;
@property (readwrite) NSURLRequestNetworkServiceType networkServiceType;
@property (readwrite) BOOL allowsCellularAccess;
@property (readwrite) BOOL allowsExpensiveNetworkAccess;
@property (readwrite) BOOL allowsConstrainedNetworkAccess;
@property (readwrite) BOOL assumesHTTP3Capable;
@property (readwrite) NSURLRequestAttribution attribution;
@property (readwrite) BOOL HTTPShouldUsePipelining;
- (void)_setValue:(NSString *)value forField:(NSString *)field;
@end

@implementation NSURLRequest {
    NSString *_method;
}

/* APEKITTEN STUB: mainDocumentURL, networkServiceType, the allows...Access flags, assumesHTTP3Capable, attribution and
   HTTPShouldUsePipelining are stored only */

+ (instancetype)requestWithURL:(NSURL *)URL {
    return [[self alloc] initWithURL:URL];
}

+ (instancetype)requestWithURL:(NSURL *)URL
                   cachePolicy:(NSURLRequestCachePolicy)cachePolicy
               timeoutInterval:(NSTimeInterval)timeoutInterval {
    return [[self alloc] initWithURL:URL cachePolicy:cachePolicy timeoutInterval:timeoutInterval];
}

- (instancetype)init {
    NSURL *none = nil;
    return [self initWithURL:none];
}

- (instancetype)initWithURL:(NSURL *)URL {
    return [self initWithURL:URL cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:60];
}

- (instancetype)initWithURL:(NSURL *)URL
                cachePolicy:(NSURLRequestCachePolicy)cachePolicy
            timeoutInterval:(NSTimeInterval)timeoutInterval {
    self = [super init];
    if (self) {
        _URL = [URL copy];
        _cachePolicy = cachePolicy;
        _timeoutInterval = timeoutInterval;
        _method = @"GET";
        _HTTPShouldHandleCookies = YES;
        _allowsCellularAccess = YES;
        _allowsExpensiveNetworkAccess = YES;
        _allowsConstrainedNetworkAccess = YES;
    }
    return self;
}

/* A request of the class with everything this one has */
- (id)_copyAsClass:(Class)class {
    NSURLRequest *r = [[class alloc] initWithURL:self.URL cachePolicy:self.cachePolicy timeoutInterval:self.timeoutInterval];
    r->_method = _method;
    r->_fields = [_fields mutableCopy];
    r.HTTPBody = self.HTTPBody;
    r.HTTPShouldHandleCookies = self.HTTPShouldHandleCookies;
    r.mainDocumentURL = self.mainDocumentURL;
    r.networkServiceType = self.networkServiceType;
    r.allowsCellularAccess = self.allowsCellularAccess;
    r.allowsExpensiveNetworkAccess = self.allowsExpensiveNetworkAccess;
    r.allowsConstrainedNetworkAccess = self.allowsConstrainedNetworkAccess;
    r.assumesHTTP3Capable = self.assumesHTTP3Capable;
    r.attribution = self.attribution;
    r.HTTPShouldUsePipelining = self.HTTPShouldUsePipelining;
    return r;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (![self isKindOfClass:[NSMutableURLRequest class]]) return self;
    return [self _copyAsClass:[NSURLRequest class]];
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [self _copyAsClass:[NSMutableURLRequest class]];
}

- (NSString *)HTTPMethod {
    return _method;
}

/* As on macOS these methods are known in any case, others stay as they are written */
- (void)setHTTPMethod:(NSString *)method {
    NSString *upper = [method uppercaseString];
    BOOL known = [@[ @"GET", @"HEAD", @"POST", @"PUT", @"DELETE", @"OPTIONS", @"CONNECT" ] containsObject:upper ?: @""];
    _method = method.length == 0 ? @"GET" : known ? upper : [method copy];
}

- (NSDictionary<NSString *, NSString *> *)allHTTPHeaderFields {
    return _fields ? [_CRHeaderFields dictionaryWithDictionary:_fields] : nil;
}

/* (it adds, as Apple's does) */
- (void)setAllHTTPHeaderFields:(NSDictionary<NSString *, NSString *> *)fields {
    for (NSString *name in fields) [self _setValue:fields[name] forField:name];
}

- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    NSString *name = field ? _cr_field_name(_fields, field) : nil;
    return name ? _fields[name] : nil;
}

- (void)_setValue:(NSString *)value forField:(NSString *)field {
    /* a line break would end the header and begin another one */
    if (!field || (value && strpbrk([value UTF8String], "\r\n"))) return;
    NSString *old = _cr_field_name(_fields, field);
    if (old) [_fields removeObjectForKey:old];
    if (!value) return;
    if (!_fields) _fields = [NSMutableDictionary dictionary];
    _fields[field] = value;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSURLRequest class]]) return NO;
    NSURLRequest *r = object;
    NSDictionary *mine = self.allHTTPHeaderFields, *others = r.allHTTPHeaderFields;
    return (self.URL == r.URL || [self.URL isEqual:r.URL])
        && (self.mainDocumentURL == r.mainDocumentURL || [self.mainDocumentURL isEqual:r.mainDocumentURL])
        && [_method isEqualToString:r->_method] && self.cachePolicy == r.cachePolicy
        && self.HTTPShouldHandleCookies == r.HTTPShouldHandleCookies
        && self.allowsCellularAccess == r.allowsCellularAccess
        && mine.count == others.count && (mine.count == 0 || [mine isEqual:others]);
}

- (NSUInteger)hash {
    return [self.URL hash];
}

@end

@implementation NSMutableURLRequest

@dynamic URL, cachePolicy, timeoutInterval, HTTPMethod, allHTTPHeaderFields, HTTPBody, HTTPShouldHandleCookies;
@dynamic mainDocumentURL, networkServiceType, allowsCellularAccess, allowsExpensiveNetworkAccess;
@dynamic allowsConstrainedNetworkAccess, assumesHTTP3Capable, attribution, HTTPShouldUsePipelining;

- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    [self _setValue:value forField:field];
}

- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    NSString *old = [self valueForHTTPHeaderField:field];
    if (value) [self _setValue:old ? [NSString stringWithFormat:@"%@,%@", old, value] : value forField:field];
}

@end

/* --- NSURLResponse / NSURLSessionDataTask / NSURLSession (the transport is _CRPlatformHTTPSend) --- */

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

/* Immutable: its own copy, that of a program's subclass or of HTTP too */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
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

- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    return [_allHeaderFields objectForKey:field];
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
                NSString *other = _cr_field_name(fields, key);
                if (other) text = [NSString stringWithFormat:@"%@, %@", fields[other], text];
                fields[other ?: key] = text;
            }
        }
        lines += length;
        lines += strspn(lines, "\r\n");
    }
    return [_CRHeaderFields dictionaryWithDictionary:fields];
}

/* The type of the Content-Type value, without its parameters; nil without one */
static NSString *_cr_mime_type(NSDictionary *fields) {
    NSString *type = [[fields[@"Content-Type"] componentsSeparatedByString:@";"] firstObject];
    type = [type stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return type.length ? [type lowercaseString] : nil;
}

typedef void (^_CRSessionCompletion)(NSData *data, NSURLResponse *response, NSError *error);

static int _cr_transfer_cancelled(void *context) {
    atomic_int *cancelled = (atomic_int *)context;
    return atomic_load(cancelled) ? 1 : 0;
}

@interface NSURLSessionDataTask () {
@public
    NSURLRequest *_request;
    _CRSessionCompletion _completion; /* for whoever sets _completed, who calls it: once */
    atomic_int _resumed;
    atomic_int _cancelled;
    atomic_int _completed;
}
- (instancetype)_initWithRequest:(NSURLRequest *)request completion:(_CRSessionCompletion)completion;
- (void)_completeWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error;
@end

static NSError *_cr_url_error_with_code(NSInteger code) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil];
}

static void _cr_load_file(NSURLSessionDataTask *task) {
    NSURL *url = task->_request.URL;
    NSData *data = [NSData dataWithContentsOfFile:url.path];
    if (data) {
        [task _completeWithData:data response:[[NSURLResponse alloc] _initWithURL:url] error:nil];
    } else {
        [task _completeWithData:nil response:nil error:_cr_url_error_with_code(NSURLErrorFileDoesNotExist)];
    }
}

/* The names of methods and headers: letters, digits and these marks (RFC 9110) */
static BOOL _cr_is_token(NSString *string) {
    const char *s = [string UTF8String];
    for (size_t i = 0; s[i]; i++) {
        if (!_cr_url_allows(s[i], "!#$%&'*+-.^_`|~")) return NO;
    }
    return s[0] != 0;
}

/* The header lines of a request as they are sent, with what is added to those of the program */
static NSString *_cr_header_lines(NSURLRequest *request) {
    NSMutableString *lines = [NSMutableString string];
    NSDictionary *fields = request.allHTTPHeaderFields;
    for (NSString *name in fields) {
        /* the length is that of the body, whatever the program says */
        if (!_cr_is_token(name) || [name caseInsensitiveCompare:@"Content-Length"] == NSOrderedSame
            || [name caseInsensitiveCompare:@"Transfer-Encoding"] == NSOrderedSame) continue;
        [lines appendFormat:@"%@: %@\r\n", name, fields[name]];
    }
    if (!fields[@"Accept"]) [lines appendString:@"Accept: */*\r\n"];
    if (request.HTTPBody.length && [request.HTTPMethod isEqualToString:@"POST"] && !fields[@"Content-Type"]) {
        [lines appendString:@"Content-Type: application/x-www-form-urlencoded\r\n"];
    }
    if (request.cachePolicy == NSURLRequestReloadIgnoringLocalAndRemoteCacheData && !fields[@"Cache-Control"]) {
        [lines appendString:@"Cache-Control: no-cache\r\n"];
    }
    return lines;
}

/* A path without its "." and ".." parts (RFC 3986, 5.2.4), in place */
static void _cr_remove_dot_segments(char *path) {
    char *out = path;
    for (const char *in = path; *in;) {
        size_t n = 1 + strcspn(in + 1, "/"); /* "/part" */
        BOOL last = in[n] == 0;
        if (n == 2 && in[1] == '.') {
            if (last) *out++ = '/';
        } else if (n == 3 && in[1] == '.' && in[2] == '.') {
            while (out > path && *--out != '/') {}
            if (last) *out++ = '/';
        } else {
            memmove(out, in, n);
            out += n;
        }
        in += n;
    }
    *out = 0;
}

/* The URL which a Location header means, seen from the URL which was asked (RFC 3986, 5.2). As on macOS the fragment
   stays when the new address has none. */
static NSURL *_cr_redirect_url(NSURL *from, NSString *location) {
    const char *base = [from.absoluteString UTF8String], *to = [location UTF8String];
    _CRURLParts b = _cr_url_split(base), t = _cr_url_split(to);
    char *url = (char *)malloc(2 * strlen(base) + strlen(to) + 3);
    if (!url) return nil;
    /* what comes from the base in front: nothing, "http:" or "http://host" */
    size_t length = t.schemeLength ? 0 : t.hasAuthority ? b.schemeLength + 1 : b.path;
    memcpy(url, base, length);
    if (t.schemeLength || t.hasAuthority) {
        strcpy(url + length, to);
    } else {
        char *path = url + length;
        size_t pathLength = t.pathEnd;
        if (pathLength == 0) { /* only a query or a fragment */
            size_t end = b.pathEnd + (to[0] == '?' ? 0 : strcspn(base + b.pathEnd, "#"));
            memcpy(path, base + b.path, end - b.path);
            path[end - b.path] = 0;
        } else {
            size_t folder = 0;
            if (to[0] != '/') {
                folder = b.pathEnd - b.path;
                while (folder > 0 && base[b.path + folder - 1] != '/') folder--;
                memcpy(path, base + b.path, folder);
                if (folder == 0) path[folder++] = '/';
            }
            memcpy(path + folder, to, pathLength);
            path[folder + pathLength] = 0;
            _cr_remove_dot_segments(path);
        }
        strcat(path, to + pathLength);
    }
    const char *fragment = strchr(base, '#');
    if (fragment && !strchr(url, '#')) strcat(url, fragment);
    NSURL *result = [NSURL URLWithString:[NSString stringWithUTF8String:url]];
    free(url);
    return result;
}

/* Where the answer sends the request; nil when it is the last one */
static NSString *_cr_redirect_location(NSHTTPURLResponse *response) {
    switch (response->_statusCode) {
    case 301: case 302: case 303: case 307: case 308: break;
    default: return nil;
    }
    NSString *location = [response valueForHTTPHeaderField:@"Location"];
    return location.length ? location : nil;
}

/* What is left of the request for the next address, as on macOS */
static void _cr_redirect(NSMutableURLRequest *request, NSInteger status, NSURL *url) {
    NSString *method = request.HTTPMethod;
    BOOL toGet = status == 303 || ((status == 301 || status == 302) && [method isEqualToString:@"POST"]);
    if (toGet && ![method isEqualToString:@"GET"]) {
        request.HTTPMethod = @"GET";
        request.HTTPBody = nil;
        [request setValue:nil forHTTPHeaderField:@"Content-Type"];
    }
    [request setValue:nil forHTTPHeaderField:@"Authorization"];
    [request setValue:nil forHTTPHeaderField:@"Proxy-Authorization"];
    request.URL = url;
}

/* One request and its answer; 0 or the code of the error */
static NSInteger _cr_exchange(_CRHTTPClient *client, NSURLRequest *request, NSURLSessionDataTask *task,
                              NSHTTPURLResponse **response, NSData **data) {
    NSTimeInterval timeout = request.timeoutInterval;
    /* (precise: they live until the end of the function, as the pointers into them are used) */
    __attribute__((objc_precise_lifetime)) NSData *body = request.HTTPBody;
    __attribute__((objc_precise_lifetime)) NSString *lines = _cr_header_lines(request);
    BOOL head = [request.HTTPMethod isEqualToString:@"HEAD"]; /* has no body */
    _CRHTTPRequest ask = {
        .url = [request.URL.absoluteString UTF8String],
        .method = [request.HTTPMethod UTF8String],
        .headers = [lines UTF8String],
        .body = head ? NULL : body.bytes,
        .bodyLength = head ? 0 : body.length,
        .timeout = timeout > 0 && timeout < 1e6 ? timeout : 1e6, /* 0 is no limit, as on macOS */
    };
    _CRHTTPResponse answer;
    long result = _CRPlatformHTTPSend(client, &ask, _cr_transfer_cancelled, &task->_cancelled, &answer);
    if (result != 0) return (NSInteger)result;
    NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] _initWithURL:request.URL];
    r->_statusCode = (NSInteger)answer.status;
    r->_allHeaderFields = _cr_header_fields(answer.headers);
    r.MIMEType = _cr_mime_type(r->_allHeaderFields);
    *response = r;
    /* an empty body is empty data, not none */
    *data = answer.length ? [NSData dataWithBytes:answer.body length:answer.length] : [NSData data];
    free(answer.body);
    free(answer.headers);
    return 0;
}

static BOOL _cr_is_http(NSURL *url) {
    NSString *scheme = [url.scheme lowercaseString];
    return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
}

/* Sends the request, and again for each redirect (20 at most); 0 or the code of the error */
static NSInteger _cr_follow(_CRHTTPClient *client, NSURLSessionDataTask *task, NSHTTPURLResponse **response,
                            NSData **data) {
    NSMutableURLRequest *request = [task->_request mutableCopy];
    for (int redirects = 0;; redirects++) {
        NSInteger error = _cr_exchange(client, request, task, response, data);
        if (error) return error;
        NSString *location = _cr_redirect_location(*response);
        if (!location) return 0;
        if (redirects == 20) return NSURLErrorHTTPTooManyRedirects;
        if (atomic_load(&task->_cancelled)) return NSURLErrorCancelled;
        NSURL *url = _cr_redirect_url(request.URL, location);
        if (url.isFileURL) return NSURLErrorNoPermissionsToReadFile;
        if (!_cr_is_http(url)) return NSURLErrorUnsupportedURL;
        _cr_redirect(request, (*response)->_statusCode, url);
    }
}

/* The error of an address whose host is empty ("http://", "http:///path"), else 0. macOS takes localhost for the host,
   so the error is that of a server which is not there; here nothing is sent at all. (libcurl would take the first part
   of the path for the host, macOS does not.) An address which ends after the scheme is a bad one, as on macOS. */
static NSInteger _cr_missing_host_error(NSURL *url) {
    if (url.host) return 0;
    const char *address = [url.absoluteString UTF8String];
    const char *colon = address ? strchr(address, ':') : NULL;
    const char *rest = colon ? colon + 1 : "";
    if (strcmp(rest, "") == 0 || strcmp(rest, "/") == 0) return NSURLErrorBadURL;
    return strncmp(rest, "//", 2) == 0 ? NSURLErrorCannotConnectToHost : 0;
}

static void _cr_load_http(NSURLSessionDataTask *task) {
    NSURLRequest *request = task->_request;
    NSHTTPURLResponse *response = nil;
    NSData *data = nil;
    NSInteger error = 0;
    if (!_cr_is_token(request.HTTPMethod)) {
        error = NSURLErrorBadURL;
    } else if ([request.HTTPMethod isEqualToString:@"GET"] && request.HTTPBody.length) {
        error = NSURLErrorDataLengthExceedsMaximum; /* as on macOS: a GET has no body */
    } else if (request.cachePolicy == NSURLRequestReturnCacheDataDontLoad) {
        error = NSURLErrorResourceUnavailable; /* nothing is in the cache */
    } else if ((error = _cr_missing_host_error(request.URL)) == 0) {
        /* a Cookie header of the program's own goes instead of the cookies which are handled here */
        BOOL cookies = request.HTTPShouldHandleCookies && ![request valueForHTTPHeaderField:@"Cookie"];
        _CRHTTPClient *client = _CRPlatformHTTPOpen(cookies);
        error = client ? _cr_follow(client, task, &response, &data) : NSURLErrorUnknown;
        _CRPlatformHTTPClose(client);
    }
    if (error) {
        [task _completeWithData:nil response:nil error:_cr_url_error_with_code(error)];
    } else {
        [task _completeWithData:data response:response error:nil];
    }
}

static void *_cr_session_worker(void *arg) {
    @autoreleasepool {
        NSURLSessionDataTask *task = (__bridge_transfer NSURLSessionDataTask *)arg;
        NSURL *url = task->_request.URL;
        if (atomic_load(&task->_cancelled)) {
            [task _completeWithData:nil response:nil error:_cr_url_error_with_code(NSURLErrorCancelled)];
        } else if (url.isFileURL) {
            _cr_load_file(task);
        } else if (_cr_is_http(url)) {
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

- (instancetype)_initWithRequest:(NSURLRequest *)request completion:(_CRSessionCompletion)completion {
    self = [super init];
    if (self) {
        _request = [request copy];
        _completion = [completion copy];
        atomic_init(&_resumed, 0);
        atomic_init(&_cancelled, 0);
        atomic_init(&_completed, 0);
    }
    return self;
}

/* As on macOS, the copy of a task is the task */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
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
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSURLSession alloc] init];
    });
    return shared;
}

/* As on macOS, the copy of a session is the session */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler {
    return [self dataTaskWithRequest:[NSURLRequest requestWithURL:url] completionHandler:completionHandler];
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler {
    return [[NSURLSessionDataTask alloc] _initWithRequest:request completion:completionHandler];
}

@end
