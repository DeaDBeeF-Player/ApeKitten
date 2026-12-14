#import <Foundation/Foundation.h>
#import <curl/curl.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>

/* --- NSCharacterSet --- */

@implementation NSCharacterSet

+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet {
    static NSCharacterSet *shared = nil;
    if (!shared) {
        shared = [[NSCharacterSet alloc] init];
    }
    return shared;
}

@end

/* --- NSArray --- */

@implementation NSArray {
    void **_items;
    NSUInteger _count;
}

+ (instancetype)arrayWithObjects:(const id *)objects count:(NSUInteger)cnt {
    NSArray *arr = [[self alloc] init];
    if (arr && cnt > 0 && objects) {
        arr->_items = (void **)calloc(cnt, sizeof(void *));
        if (arr->_items) {
            arr->_count = cnt;
            for (NSUInteger i = 0; i < cnt; i++) {
                arr->_items[i] = (__bridge_retained void *)objects[i];
            }
        }
    }
    return arr;
}

- (void)dealloc {
    for (NSUInteger i = 0; i < _count; i++) {
        id obj = (__bridge_transfer id)_items[i];
        (void)obj;
    }
    free(_items);
}

- (NSUInteger)count {
    return _count;
}

- (id)objectAtIndex:(NSUInteger)index {
    if (index >= _count || !_items) {
        return nil;
    }
    return (__bridge id)_items[index];
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    NSUInteger idx = (NSUInteger)state->state;
    if (idx >= _count || !_items) {
        return 0;
    }
    NSUInteger copied = 0;
    while (idx < _count && copied < len) {
        buffer[copied++] = (__bridge id)_items[idx++];
    }
    state->state = (unsigned long)idx;
    state->itemsPtr = buffer;
    state->mutationsPtr = &state->extra[0];
    return copied;
}

@end

/* --- NSData --- */

@implementation NSData {
    void *_bytes;
    NSUInteger _length;
}

+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length {
    return [[self alloc] initWithBytes:bytes length:length];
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

@end

/* --- NSURL --- */

@implementation NSURL

+ (instancetype)URLWithString:(NSString *)URLString {
    return [[self alloc] initWithString:URLString];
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
        }
    }
    return self;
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
                curl_easy_setopt(curl, CURLOPT_USERAGENT, "Criollo-NSURLSession/1.0");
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

@end
