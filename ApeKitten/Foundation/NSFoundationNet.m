/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <curl/curl.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>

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
    FILE *fp = fopen([path UTF8String], "rb");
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
    FILE *fp = fopen([path UTF8String], "wb");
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
                _path = [NSString stringWithUTF8String:colon + 3];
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

/* --- NSURLResponse / NSURLSessionDataTask / NSURLSession (libcurl) --- */

@interface NSURLResponse ()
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

typedef void (^_CRSessionCompletion)(NSData *data, NSURLResponse *response, NSError *error);

typedef struct {
    unsigned char *buf;
    size_t len;
    size_t cap;
} _CRCurlBuffer;

static size_t _cr_curl_write_cb(void *contents, size_t size, size_t nmemb, void *userp) {
    size_t total = size * nmemb;
    _CRCurlBuffer *b = (_CRCurlBuffer *)userp;
    if (b->len + total > b->cap) {
        size_t newCap = b->cap ? b->cap * 2 : 4096;
        while (newCap < b->len + total) {
            newCap *= 2;
        }
        unsigned char *next = (unsigned char *)realloc(b->buf, newCap);
        if (!next) {
            return 0;
        }
        b->buf = next;
        b->cap = newCap;
    }
    memcpy(b->buf + b->len, contents, total);
    b->len += total;
    return total;
}

static int _cr_curl_progress_cb(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
                                curl_off_t ultotal, curl_off_t ulnow) {
    (void)dltotal;
    (void)dlnow;
    (void)ultotal;
    (void)ulnow;
    atomic_int *cancelled = (atomic_int *)clientp;
    return atomic_load(cancelled) ? 1 : 0;
}

@interface NSURLSessionDataTask () {
@public
    NSURL *_url;
    _CRSessionCompletion _completion;
    atomic_int _cancelled;
}
- (instancetype)_initWithURL:(NSURL *)url completion:(_CRSessionCompletion)completion;
@end

static void *_cr_session_worker(void *arg) {
    @autoreleasepool {
        NSURLSessionDataTask *task = (__bridge_transfer NSURLSessionDataTask *)arg;
        if (!task) {
            return NULL;
        }

        _CRCurlBuffer buf = { NULL, 0, 0 };
        NSError *error = nil;
        NSData *data = nil;
        NSURLResponse *response = [[NSURLResponse alloc] _initWithURL:task->_url];

        if (!atomic_load(&task->_cancelled)) {
            CURL *curl = curl_easy_init();
            if (curl) {
                curl_easy_setopt(curl, CURLOPT_URL, [task->_url.absoluteString UTF8String]);
                curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
                curl_easy_setopt(curl, CURLOPT_TIMEOUT, 30L);
                curl_easy_setopt(curl, CURLOPT_USERAGENT, "ApeKitten-NSURLSession/1.0");
                curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, _cr_curl_write_cb);
                curl_easy_setopt(curl, CURLOPT_WRITEDATA, &buf);
                curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
                curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, _cr_curl_progress_cb);
                curl_easy_setopt(curl, CURLOPT_XFERINFODATA, &task->_cancelled);

                CURLcode res = curl_easy_perform(curl);
                if (res != CURLE_OK) {
                    error = [NSError errorWithDomain:@"NSURLErrorDomain" code:(NSInteger)res userInfo:nil];
                } else if (buf.buf && buf.len > 0) {
                    data = [NSData dataWithBytes:buf.buf length:buf.len];
                }
                curl_easy_cleanup(curl);
            } else {
                error = [NSError errorWithDomain:@"NSURLErrorDomain" code:-1 userInfo:nil];
            }
        } else {
            error = [NSError errorWithDomain:@"NSURLErrorDomain" code:-999 userInfo:nil];
        }

        free(buf.buf);

        if (task->_completion && !atomic_load(&task->_cancelled)) {
            task->_completion(data, response, error);
        }
    }
    return NULL;
}

@implementation NSURLSessionDataTask

- (instancetype)_initWithURL:(NSURL *)url completion:(_CRSessionCompletion)completion {
    self = [super init];
    if (self) {
        _url = url;
        _completion = [completion copy];
        atomic_init(&_cancelled, 0);
    }
    return self;
}

- (void)resume {
    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    void *retainedSelf = (__bridge_retained void *)self;
    if (pthread_create(&tid, &attr, _cr_session_worker, retainedSelf) != 0) {
        NSURLSessionDataTask *releaseOnFail = (__bridge_transfer NSURLSessionDataTask *)retainedSelf;
        (void)releaseOnFail;
    }
    pthread_attr_destroy(&attr);
}

- (void)cancel {
    atomic_store(&_cancelled, 1);
}

@end

@implementation NSURLSession

+ (NSURLSession *)sharedSession {
    static NSURLSession *shared = nil;
    if (!shared) {
        curl_global_init(CURL_GLOBAL_DEFAULT);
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
