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

/* --- NSCharacterSet --- */

@implementation NSCharacterSet

+ (NSCharacterSet *)whitespaceCharacterSet {
    static NSCharacterSet *shared = nil;
    if (!shared) {
        shared = [[NSCharacterSet alloc] init];
    }
    return shared;
}

+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet {
    static NSCharacterSet *shared = nil;
    if (!shared) {
        shared = [[NSCharacterSet alloc] init];
    }
    return shared;
}

- (BOOL)characterIsMember:(unichar)aCharacter {
    return (aCharacter == ' ' || aCharacter == '\t' || aCharacter == '\n' || aCharacter == '\r') ? YES : NO;
}

@end

/* --- NSData --- */

@implementation NSData {
    void *_bytes;
    NSUInteger _length;
}

+ (instancetype)data {
    return [[self alloc] init];
}

+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length {
    return [[self alloc] initWithBytes:bytes length:length];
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
        }
    }
    return self;
}

- (void)dealloc {
    free(_bytes);
}

- (const void *)bytes {
    return _bytes;
}

- (NSUInteger)length {
    return _length;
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

/* "%XX" replaced by its byte; the string as it is if that does not give UTF-8 */
static NSString *_cr_percent_decoded(const char *s) {
    char *out = (char *)malloc(strlen(s) + 1);
    if (!out) return nil;
    size_t n = 0;
    for (const char *p = s; *p; p++) {
        if (*p == '%' && _cr_hex(p[1]) >= 0 && _cr_hex(p[2]) >= 0 && (p[1] != '0' || p[2] != '0')) {
            out[n++] = (char)(_cr_hex(p[1]) * 16 + _cr_hex(p[2]));
            p += 2;
        } else {
            out[n++] = *p;
        }
    }
    out[n] = 0;
    NSString *result = [NSString stringWithUTF8String:out] ?: [NSString stringWithUTF8String:s];
    free(out);
    return result;
}

@implementation NSURL

+ (instancetype)URLWithString:(NSString *)URLString {
    return [[self alloc] initWithString:URLString];
}

+ (instancetype)fileURLWithPath:(NSString *)path {
    return [[self alloc] initFileURLWithPath:path];
}

+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir {
    (void)isDir;
    return [self fileURLWithPath:path];
}

- (instancetype)initWithString:(NSString *)URLString {
    if (!URLString || URLString.length == 0) {
        return nil;
    }
    self = [super init];
    if (self) {
        _absoluteString = [URLString copy];
        const char *s = [_absoluteString UTF8String];
        const char *colon = strstr(s, "://");
        if (colon && colon > s) {
            size_t len = (size_t)(colon - s);
            char *buf = (char *)malloc(len + 1);
            if (buf) {
                memcpy(buf, s, len);
                buf[len] = '\0';
                _scheme = [NSString stringWithUTF8String:buf];
                free(buf);
            }
            if ([_scheme isEqualToString:@"file"]) {
                _fileURL = YES;
                _path = _cr_percent_decoded(colon + 3);
            }
        }
    }
    return self;
}

- (instancetype)initFileURLWithPath:(NSString *)path {
    if (!path) return nil;
    self = [super init];
    if (self) {
        _fileURL = YES;
        _scheme = @"file";
        _path = [path copy];
        _absoluteString = [@"file://" stringByAppendingString:_path];
    }
    return self;
}

- (NSString *)lastPathComponent {
    return _path ? [_path lastPathComponent] : [_absoluteString lastPathComponent];
}

- (NSString *)pathExtension {
    return _path ? [_path pathExtension] : [_absoluteString pathExtension];
}

- (NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent {
    if (_fileURL && _path) {
        return [NSURL fileURLWithPath:[_path stringByAppendingPathComponent:pathComponent]];
    }
    return [NSURL URLWithString:[_absoluteString stringByAppendingPathComponent:pathComponent]];
}

- (NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent isDirectory:(BOOL)isDirectory {
    (void)isDirectory;
    return [self URLByAppendingPathComponent:pathComponent];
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
    NSString *path = task->_url.path;
#ifdef _WIN32
    /* file:///C:/... */
    const char *s = [path UTF8String];
    if (s && s[0] == '/' && s[1] && s[2] == ':') path = [path substringFromIndex:1];
#endif
    NSData *data = [NSData dataWithContentsOfFile:path];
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
