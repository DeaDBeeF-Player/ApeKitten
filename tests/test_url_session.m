/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSURLSession against an HTTP server which the test runs on this machine (both platforms: WinHTTP on Windows, libcurl
 * with GTK). The expected behaviour is that of Apple's Foundation.
 */

#ifdef _WIN32
/* before windows.h */
#include <winsock2.h>
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/select.h>
#include <sys/socket.h>
#endif
#import <Foundation/Foundation.h>
#import "test_harness.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <unistd.h>

#ifdef _WIN32
typedef SOCKET TestSocket;
#define close_socket closesocket
#define SEND_FLAGS 0
#else
typedef int TestSocket;
#define INVALID_SOCKET (-1)
#define close_socket close
#define SEND_FLAGS MSG_NOSIGNAL
#endif

#define LARGE_LENGTH (4 * 1024 * 1024 + 123)

/* --- The server --- */

static struct {
    TestSocket listener;
    int port;
    pthread_t thread;
    atomic_int stop;
    atomic_int connections; /* being answered */
    atomic_int requests;
} g_server;

/* Is there something to read (or to accept)? Waits at most 20 ms */
static int readable(TestSocket s) {
    fd_set set;
    FD_ZERO(&set);
    FD_SET(s, &set);
    struct timeval wait = { 0, 20000 };
    return select((int)s + 1, &set, NULL, NULL, &wait) > 0;
}

static void send_all(TestSocket client, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length > 0) {
        int n = (int)send(client, p, (int)(length < 65536 ? length : 65536), SEND_FLAGS);
        if (n <= 0) return;
        p += n;
        length -= (size_t)n;
    }
}

static void reply(TestSocket client, const char *status, const char *headers, const void *body, size_t length) {
    char head[1024];
    snprintf(head, sizeof(head), "HTTP/1.1 %s\r\n%sContent-Length: %lu\r\nConnection: close\r\n\r\n", status, headers,
             (unsigned long)length);
    send_all(client, head, strlen(head));
    send_all(client, body, length);
}

/* Says nothing more until the client goes away, the server stops or 10 seconds are over */
static void stall(TestSocket client) {
    char byte;
    for (int i = 0; i < 500 && !atomic_load(&g_server.stop); i++) {
        if (readable(client) && recv(client, &byte, 1, 0) <= 0) return;
    }
}

static unsigned char large_byte(size_t i) {
    return (unsigned char)(i * 31 + i / 4096);
}

/* `request` is the whole request, head and body */
static void answer(TestSocket client, const char *path, const char *request, size_t length) {
    if (strcmp(path, "/echo") == 0) {
        reply(client, "200 OK", "", request, length);
    } else if (strcmp(path, "/head") == 0) {
        /* the answer to a HEAD: the length of a body which does not come */
        const char *head = "HTTP/1.1 200 OK\r\nContent-Length: 100\r\nX-Head: yes\r\nConnection: close\r\n\r\n";
        send_all(client, head, strlen(head));
    } else if (strncmp(path, "/to-echo/", 9) == 0) {
        /* /to-echo/STATUS redirects to /echo */
        char status[32];
        snprintf(status, sizeof(status), "%d Moved", atoi(path + 9));
        reply(client, status, "Location: /echo\r\nSet-Cookie: k=v; Path=/\r\n", "moved", 5);
    } else if (strncmp(path, "/a/b/to?", 8) == 0) {
        /* /a/b/to?LOCATION */
        char location[256];
        snprintf(location, sizeof(location), "Location: %s\r\n", path + 8);
        reply(client, "302 Found", location, "", 0);
    } else if (strcmp(path, "/no-location") == 0) {
        reply(client, "302 Found", "", "stay", 4);
    } else if (strcmp(path, "/ok?q=1&r=2") == 0) {
        reply(client, "200 OK", "", "query", 5);
    } else if (strcmp(path, "/ok") == 0) {
        reply(client, "200 OK", "Content-Type: Text/Plain; charset=utf-8\r\nX-Test: yes\r\nX-Twice: a\r\nX-Twice: b\r\n",
              "hello", 5);
    } else if (strcmp(path, "/lower") == 0) {
        reply(client, "200 OK", "content-type: text/plain\r\nx-lower: Value\r\nX-Twice: a\r\nx-twice: b\r\n", "", 0);
    } else if (strcmp(path, "/empty") == 0) {
        reply(client, "200 OK", "", "", 0);
    } else if (strcmp(path, "/no-content") == 0) {
        const char *head = "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n";
        send_all(client, head, strlen(head));
    } else if (strcmp(path, "/large") == 0) {
        unsigned char *body = malloc(LARGE_LENGTH);
        for (size_t i = 0; body && i < LARGE_LENGTH; i++) body[i] = large_byte(i);
        if (body) reply(client, "200 OK", "", body, LARGE_LENGTH);
        free(body);
    } else if (strncmp(path, "/redirect/", 10) == 0) {
        /* /redirect/N goes through N redirects to /ok, the statuses taking turns */
        static const char *const statuses[] = { "301 Moved Permanently", "302 Found", "307 Temporary Redirect" };
        int n = atoi(path + 10);
        char location[64];
        if (n > 1) {
            snprintf(location, sizeof(location), "Location: /redirect/%d\r\n", n - 1);
        } else {
            snprintf(location, sizeof(location), "Location: /ok\r\n");
        }
        reply(client, statuses[n % 3], location, "moved", 5);
    } else if (strcmp(path, "/see-other") == 0) {
        reply(client, "303 See Other", "Location: /ok\r\n", "moved", 5);
    } else if (strcmp(path, "/permanent") == 0) {
        reply(client, "308 Permanent Redirect", "Location: /ok\r\n", "moved", 5);
    } else if (strcmp(path, "/loop") == 0) {
        reply(client, "302 Found", "Location: /loop\r\n", "", 0);
    } else if (strcmp(path, "/missing") == 0) {
        reply(client, "404 Not Found", "Content-Type: text/html\r\n", "not here", 8);
    } else if (strcmp(path, "/broken") == 0) {
        reply(client, "500 Internal Server Error", "", "oops", 4);
    } else if (strcmp(path, "/cut") == 0) {
        const char *head = "HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\nonly this";
        send_all(client, head, strlen(head));
    } else if (strcmp(path, "/silent") == 0) {
        stall(client);
    } else if (strcmp(path, "/half") == 0) {
        const char *head = "HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\nhalf";
        send_all(client, head, strlen(head));
        stall(client);
    } else if (strcmp(path, "/slow") == 0) {
        /* a byte every 400 ms: 4 seconds in all */
        const char *head = "HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\n";
        send_all(client, head, strlen(head));
        for (int i = 0; i < 10; i++) {
            usleep(400000);
            send_all(client, &"0123456789"[i], 1);
        }
    } else {
        reply(client, "400 Bad Request", "", path, strlen(path));
    }
}

/* The length of the whole request once its head is there, else 0 */
static size_t request_length(const char *request) {
    const char *end = strstr(request, "\r\n\r\n");
    if (!end) return 0;
    size_t length = (size_t)(end + 4 - request);
    for (const char *line = request; line < end; line = strstr(line, "\r\n") + 2) {
        if (strncasecmp(line, "Content-Length:", 15) == 0) return length + (size_t)strtoul(line + 15, NULL, 10);
    }
    return length;
}

static void *serve_one(void *arg) {
    TestSocket client = (TestSocket)(intptr_t)arg;
    size_t capacity = LARGE_LENGTH + 65536, used = 0;
    char *request = calloc(1, capacity);
    for (int i = 0; request && i < 5000 && (!request_length(request) || used < request_length(request)); i++) {
        if (!readable(client)) {
            if (i > 250) break;
            continue;
        }
        int n = (int)recv(client, request + used, (int)(capacity - 1 - used), 0);
        if (n <= 0) break;
        used += (size_t)n;
        request[used] = 0;
    }
    char path[256];
    if (request && sscanf(request, "%*s %255s", path) == 1) {
        atomic_fetch_add(&g_server.requests, 1);
        answer(client, path, request, used);
    }
    free(request);
    close_socket(client);
    atomic_fetch_sub(&g_server.connections, 1);
    return NULL;
}

static void *serve(void *arg) {
    (void)arg;
    while (!atomic_load(&g_server.stop)) {
        if (!readable(g_server.listener)) continue;
        TestSocket client = accept(g_server.listener, NULL, NULL);
        if (client == INVALID_SOCKET) continue;
        atomic_fetch_add(&g_server.connections, 1);
        pthread_t thread;
        if (pthread_create(&thread, NULL, serve_one, (void *)(intptr_t)client) == 0) {
            pthread_detach(thread);
        } else {
            close_socket(client);
            atomic_fetch_sub(&g_server.connections, 1);
        }
    }
    return NULL;
}

/* A socket on a free port of this machine; the port in *port */
static TestSocket bind_local(int *port) {
    TestSocket s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return s;
    struct sockaddr_in address = { 0 };
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
#ifdef _WIN32
    int size = sizeof(address);
#else
    socklen_t size = sizeof(address);
#endif
    if (bind(s, (struct sockaddr *)&address, sizeof(address)) != 0
        || getsockname(s, (struct sockaddr *)&address, &size) != 0) {
        close_socket(s);
        return INVALID_SOCKET;
    }
    *port = ntohs(address.sin_port);
    return s;
}

static int server_start(void) {
    g_server.listener = bind_local(&g_server.port);
    if (g_server.listener == INVALID_SOCKET || listen(g_server.listener, 16) != 0) return 0;
    atomic_store(&g_server.stop, 0);
    return pthread_create(&g_server.thread, NULL, serve, NULL) == 0;
}

static void server_stop(void) {
    atomic_store(&g_server.stop, 1);
    pthread_join(g_server.thread, NULL);
    close_socket(g_server.listener);
    for (int i = 0; i < 1000 && atomic_load(&g_server.connections); i++) usleep(10000);
}

/* --- A task and what its completion handler got --- */

@interface TestFetch : NSObject {
@public
    atomic_int calls;
}
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) NSData *data;
@property (nonatomic, strong) NSURLResponse *response;
@property (nonatomic, strong) NSError *error;
@property (nonatomic, strong) NSDate *ended; /* when the handler was called (of the requests of fetch_create_request) */
@end

@implementation TestFetch
@end

static TestFetch *fetch_create(NSURL *url) {
    TestFetch *fetch = [[TestFetch alloc] init];
    fetch.task = [[NSURLSession sharedSession] dataTaskWithURL:url
                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        fetch.data = data;
        fetch.response = response;
        fetch.error = error;
        atomic_fetch_add(&fetch->calls, 1);
    }];
    return fetch;
}

static TestFetch *fetch_create_request(NSURLRequest *request) {
    TestFetch *fetch = [[TestFetch alloc] init];
    fetch.task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        fetch.data = data;
        fetch.response = response;
        fetch.error = error;
        fetch.ended = [NSDate date];
        atomic_fetch_add(&fetch->calls, 1);
    }];
    return fetch;
}

/* Waits at most `ms` for the completion handler */
static int fetch_wait(TestFetch *fetch, int ms) {
    /* (a refused connection takes a few seconds on Windows) */
    for (int i = 0; i < ms / 10 && !atomic_load(&fetch->calls); i++) usleep(10000);
    return atomic_load(&fetch->calls);
}

static NSString *address(NSString *path) {
    return [NSString stringWithFormat:@"http://127.0.0.1:%d%@", g_server.port, path];
}

static TestFetch *fetch_url(NSString *string) {
    TestFetch *fetch = fetch_create([NSURL URLWithString:string]);
    [fetch.task resume];
    fetch_wait(fetch, 40000);
    return fetch;
}

static TestFetch *fetch_request(NSURLRequest *request) {
    TestFetch *fetch = fetch_create_request(request);
    [fetch.task resume];
    fetch_wait(fetch, 40000);
    return fetch;
}

static TestFetch *fetch_path(NSString *path) {
    return fetch_url(address(path));
}

static int data_is(NSData *data, const char *text) {
    return data && data.length == strlen(text) && (data.length == 0 || memcmp(data.bytes, text, data.length) == 0);
}

/* (`fetch` is evaluated once: it may be a call which makes the request) */
#define ASSERT_HTTP(fetch, expectedStatus, text) do { \
    TestFetch *_f = (fetch); \
    ASSERT_EQ(atomic_load(&_f->calls), 1); \
    ASSERT_EQ(_f.error.code, 0); \
    ASSERT_TRUE([_f.response isKindOfClass:[NSHTTPURLResponse class]]); \
    ASSERT_EQ(((NSHTTPURLResponse *)_f.response).statusCode, (expectedStatus)); \
    ASSERT_TRUE(data_is(_f.data, (text))); \
} while (0)

/* A failure of the transport: no data, no response */
#define ASSERT_FAILED(fetch, expectedCode) do { \
    TestFetch *_f = (fetch); \
    ASSERT_EQ(atomic_load(&_f->calls), 1); \
    ASSERT_TRUE(_f.error != nil); \
    ASSERT_STR_EQ([_f.error.domain UTF8String], [NSURLErrorDomain UTF8String]); \
    ASSERT_EQ(_f.error.code, (expectedCode)); \
    ASSERT_TRUE(_f.data == nil); \
    ASSERT_TRUE(_f.response == nil); \
} while (0)

/* --- The tests --- */

static void test_url_success(void) {
    TestFetch *fetch = fetch_path(@"/ok");
    ASSERT_HTTP(fetch, 200, "hello");
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)fetch.response;
    ASSERT_STR_EQ([response.URL.absoluteString UTF8String], [address(@"/ok") UTF8String]);
    ASSERT_STR_EQ([response.MIMEType UTF8String], "text/plain");
    ASSERT_STR_EQ([response.allHeaderFields[@"X-Test"] UTF8String], "yes");
    ASSERT_STR_EQ([response.allHeaderFields[@"X-Twice"] UTF8String], "a, b");
    ASSERT_STR_EQ([response.allHeaderFields[@"Content-Length"] UTF8String], "5");

    ASSERT_HTTP(fetch_path(@"/ok?q=1&r=2"), 200, "query");
    /* the fragment is not sent */
    ASSERT_HTTP(fetch_path(@"/ok#part"), 200, "hello");
    ASSERT_HTTP(fetch_path(@"/ok?q=1&r=2#part"), 200, "query");
    /* a query without a path */
    ASSERT_HTTP(fetch_path(@"?q"), 400, "/?q");
}

/* The names of the fields have no case, for valueForHTTPHeaderField: and in the dictionary */
static void test_url_header_lookup(void) {
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)fetch_path(@"/lower").response;
    ASSERT_STR_EQ([response.MIMEType UTF8String], "text/plain");
    NSString *const names[] = { @"x-lower", @"X-Lower", @"X-LOWER" };
    for (int i = 0; i < 3; i++) {
        ASSERT_STR_EQ([[response valueForHTTPHeaderField:names[i]] UTF8String], "Value");
        ASSERT_STR_EQ([response.allHeaderFields[names[i]] UTF8String], "Value");
        ASSERT_STR_EQ([[[response.allHeaderFields copy] objectForKey:names[i]] UTF8String], "Value");
    }
    ASSERT_STR_EQ([[response valueForHTTPHeaderField:@"Content-Type"] UTF8String], "text/plain");
    ASSERT_STR_EQ([[response valueForHTTPHeaderField:@"X-TWICE"] UTF8String], "a, b");
    ASSERT_TRUE([response valueForHTTPHeaderField:@"X-None"] == nil);
    ASSERT_TRUE(response.allHeaderFields[@"X-None"] == nil);
    int lower = 0;
    for (NSString *name in response.allHeaderFields) lower += [name isEqualToString:@"x-lower"];
    ASSERT_EQ(lower, 1); /* the name as the server wrote it */
}

static void test_url_empty_body(void) {
    ASSERT_HTTP(fetch_path(@"/empty"), 200, "");
    ASSERT_HTTP(fetch_path(@"/no-content"), 204, "");
}

static void test_url_large_body(void) {
    TestFetch *fetch = fetch_path(@"/large");
    ASSERT_EQ(atomic_load(&fetch->calls), 1);
    ASSERT_EQ(fetch.error.code, 0);
    ASSERT_EQ(fetch.data.length, LARGE_LENGTH);
    const unsigned char *bytes = fetch.data.bytes;
    size_t wrong = 0;
    for (size_t i = 0; i < LARGE_LENGTH; i++) wrong += bytes[i] != large_byte(i);
    ASSERT_EQ(wrong, 0);
}

static void test_url_redirects(void) {
    /* the response is the last one, with its address */
    TestFetch *fetch = fetch_path(@"/redirect/5");
    ASSERT_HTTP(fetch, 200, "hello");
    ASSERT_STR_EQ([fetch.response.URL.absoluteString UTF8String], [address(@"/ok") UTF8String]);
    ASSERT_STR_EQ([((NSHTTPURLResponse *)fetch.response).allHeaderFields[@"X-Test"] UTF8String], "yes");
    ASSERT_HTTP(fetch_path(@"/redirect/15"), 200, "hello");

    int before = atomic_load(&g_server.requests);
    ASSERT_FAILED(fetch_path(@"/loop"), NSURLErrorHTTPTooManyRedirects);
    ASSERT_EQ(atomic_load(&g_server.requests) - before, 21); /* 20 redirects are followed */
}

static void test_url_redirects_303_308(void) {
    ASSERT_HTTP(fetch_path(@"/see-other"), 200, "hello");
    ASSERT_HTTP(fetch_path(@"/permanent"), 200, "hello");
}

/* An error status is an answer of the server, not an error */
static void test_url_http_error_status(void) {
    TestFetch *fetch = fetch_path(@"/missing");
    ASSERT_HTTP(fetch, 404, "not here");
    ASSERT_STR_EQ([fetch.response.MIMEType UTF8String], "text/html");
    ASSERT_HTTP(fetch_path(@"/broken"), 500, "oops");
}

static void test_url_refused(void) {
    /* bound, but not listening: nobody else gets the port while the test runs */
    int port = 0;
    TestSocket closed = bind_local(&port);
    ASSERT_TRUE(closed != INVALID_SOCKET);
#if defined(__APPLE__) || defined(_WIN32)
    /* (the kernel of macOS does not answer for such a port, it refuses only one without a socket: the request would time
       out. The tests for Windows run under Wine on macOS, where that took 8 seconds) */
    close_socket(closed);
#endif
    TestFetch *fetch = fetch_url([NSString stringWithFormat:@"http://127.0.0.1:%d/", port]);
#if !defined(__APPLE__) && !defined(_WIN32)
    close_socket(closed);
#endif
    ASSERT_FAILED(fetch, NSURLErrorCannotConnectToHost);
}

static void test_url_connection_lost(void) {
    ASSERT_FAILED(fetch_path(@"/cut"), NSURLErrorNetworkConnectionLost);
}

static void test_url_invalid(void) {
    ASSERT_FAILED(fetch_url(@"notaurl"), NSURLErrorUnsupportedURL);
    ASSERT_FAILED(fetch_url(@"gopher://127.0.0.1/"), NSURLErrorUnsupportedURL);
    /* An empty host, and no part of the path is taken for it. (macOS asks localhost, so there this holds as long as the
       machine has no web server of its own on the ports 80 and 443; here nothing is sent) */
    ASSERT_FAILED(fetch_url(@"http://"), NSURLErrorCannotConnectToHost);
    ASSERT_FAILED(fetch_url(@"https://"), NSURLErrorCannotConnectToHost);
    int before = atomic_load(&g_server.requests);
    ASSERT_FAILED(fetch_url([NSString stringWithFormat:@"http:///127.0.0.1:%d/ok", g_server.port]),
                  NSURLErrorCannotConnectToHost);
    ASSERT_EQ(atomic_load(&g_server.requests), before);
    /* nothing after the scheme */
    ASSERT_FAILED(fetch_url(@"http:"), NSURLErrorBadURL);
    ASSERT_FAILED(fetch_url(@"http:/"), NSURLErrorBadURL);

    TestFetch *fetch = fetch_create([NSURL URLWithString:@""]); /* nil */
    [fetch.task resume];
    fetch_wait(fetch, 2000);
    ASSERT_FAILED(fetch, NSURLErrorUnsupportedURL);
}

/* The handler of a cancelled task is called once, with NSURLErrorCancelled, and at once */
static void test_url_cancel(void) {
    NSString *const paths[] = { @"/silent", @"/half" };
    for (int i = 0; i < 2; i++) {
        TestFetch *fetch = fetch_create([NSURL URLWithString:address(paths[i])]);
        int before = atomic_load(&g_server.requests);
        [fetch.task resume];
        for (int n = 0; n < 500 && atomic_load(&g_server.requests) == before; n++) usleep(10000);
        usleep(100000);
        ASSERT_EQ(atomic_load(&fetch->calls), 0);
        [fetch.task cancel];
        [fetch.task cancel];
        ASSERT_EQ(fetch_wait(fetch, 3000), 1);
        usleep(100000);
        ASSERT_FAILED(fetch, NSURLErrorCancelled);
    }
}

static void test_url_cancel_before_resume(void) {
    int before = atomic_load(&g_server.requests);
    TestFetch *fetch = fetch_create([NSURL URLWithString:address(@"/ok")]);
    [fetch.task cancel];
    [fetch.task resume];
    fetch_wait(fetch, 3000);
    usleep(200000);
    ASSERT_FAILED(fetch, NSURLErrorCancelled);
    ASSERT_EQ(atomic_load(&g_server.requests), before);
}

static void test_url_resume_twice_and_late_cancel(void) {
    int before = atomic_load(&g_server.requests);
    TestFetch *fetch = fetch_create([NSURL URLWithString:address(@"/ok")]);
    [fetch.task resume];
    [fetch.task resume];
    ASSERT_EQ(fetch_wait(fetch, 20000), 1);
    [fetch.task cancel];
    usleep(200000);
    ASSERT_HTTP(fetch, 200, "hello");
    ASSERT_EQ(atomic_load(&g_server.requests), before + 1);
}

static void test_url_request(void) {
    __block atomic_int status = 0;
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:address(@"/ok")]];
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
                                     completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)data;
        (void)error;
        atomic_store(&status, (int)((NSHTTPURLResponse *)response).statusCode);
    }] resume];
    for (int i = 0; i < 1000 && !atomic_load(&status); i++) usleep(10000);
    ASSERT_EQ(atomic_load(&status), 200);
}

/* The timeout is for the time without data, not for the whole transfer */
static void test_url_timeout(void) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address(@"/silent")]];
    ASSERT_TRUE(request.timeoutInterval == 60);
    /* the three at the same time: they do nothing but wait */
    NSString *const paths[] = { @"/silent", @"/half", @"/slow" };
    TestFetch *fetches[3];
    NSDate *start = [NSDate date];
    for (int i = 0; i < 3; i++) {
        request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address(paths[i])]];
        request.timeoutInterval = 1.5;
        fetches[i] = fetch_create_request(request);
        [fetches[i].task resume];
    }
    for (int i = 0; i < 2; i++) {
        fetch_wait(fetches[i], 40000);
        ASSERT_FAILED(fetches[i], NSURLErrorTimedOut);
        NSTimeInterval seconds = [fetches[i].ended timeIntervalSinceDate:start];
        ASSERT_TRUE(seconds > 1.4);
        ASSERT_TRUE(seconds < 6); /* (the server is silent for 10 seconds) */
    }
    fetch_wait(fetches[2], 40000);
    ASSERT_HTTP(fetches[2], 200, "0123456789");
}

/* --- What a request says --- */

static NSMutableURLRequest *make_request(NSString *path, NSString *method, NSString *body) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address(path)]];
    request.HTTPMethod = method;
    if (body) request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    return request;
}

/* What the server got, as text; nil when the request failed */
static NSString *echo_of(NSURLRequest *request) {
    TestFetch *fetch = fetch_request(request);
    if (fetch.error || ((NSHTTPURLResponse *)fetch.response).statusCode != 200) return nil;
    return [[NSString alloc] initWithData:fetch.data encoding:NSUTF8StringEncoding];
}

/* The value of a header in the text of a request (NULL: it is not there); the header is there `count` times */
static const char *sent_header(NSString *echo, NSString *name, int *count) {
    NSString *value = nil;
    *count = 0;
    NSString *head = [[echo componentsSeparatedByString:@"\r\n\r\n"] firstObject];
    for (NSString *line in [head componentsSeparatedByString:@"\r\n"]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        if ([[line substringToIndex:colon.location] caseInsensitiveCompare:name] != NSOrderedSame) continue;
        (*count)++;
        value = [[line substringFromIndex:colon.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }
    return [value UTF8String];
}

#define ASSERT_SENT(echo, name, value) do { \
    int _n = 0; \
    const char *_v = sent_header((echo), (name), &_n); \
    ASSERT_EQ(_n, 1); \
    ASSERT_STR_EQ(_v, (value)); \
} while (0)

#define ASSERT_NOT_SENT(echo, name) do { \
    int _n = 0; \
    sent_header((echo), (name), &_n); \
    ASSERT_EQ(_n, 0); \
} while (0)

#define ASSERT_FIRST_LINE(echo, method) do { \
    NSString *_line = [(method) stringByAppendingString:@" /echo HTTP/1.1\r\n"]; \
    ASSERT_TRUE([(echo) hasPrefix:_line]); \
} while (0)

#define ASSERT_BODY(echo, text) do { \
    NSArray *_parts = [(echo) componentsSeparatedByString:@"\r\n\r\n"]; \
    ASSERT_EQ(_parts.count, 2); \
    ASSERT_STR_EQ([_parts[1] UTF8String], (text)); \
} while (0)

static void test_url_request_properties(void) {
    NSURL *url = [NSURL URLWithString:@"http://127.0.0.1/a"];
    NSURLRequest *plain = [NSURLRequest requestWithURL:url];
    ASSERT_STR_EQ([plain.HTTPMethod UTF8String], "GET");
    ASSERT_TRUE(plain.allHTTPHeaderFields == nil);
    ASSERT_TRUE(plain.HTTPBody == nil);
    ASSERT_EQ(plain.cachePolicy, NSURLRequestUseProtocolCachePolicy);
    ASSERT_TRUE(plain.timeoutInterval == 60);
    ASSERT_TRUE(plain.HTTPShouldHandleCookies);
    ASSERT_TRUE(plain.allowsCellularAccess && plain.allowsExpensiveNetworkAccess && plain.allowsConstrainedNetworkAccess);
    ASSERT_TRUE(!plain.HTTPShouldUsePipelining && !plain.assumesHTTP3Capable);
    ASSERT_TRUE(plain.mainDocumentURL == nil);
    NSURLRequest *full = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:5];
    ASSERT_EQ(full.cachePolicy, NSURLRequestReloadIgnoringLocalCacheData);
    ASSERT_TRUE(full.timeoutInterval == 5);

    NSMutableURLRequest *m = [[NSMutableURLRequest alloc] init];
    ASSERT_TRUE(m.URL == nil);
    m.URL = url;
    ASSERT_TRUE([m.URL isEqual:url]);
    /* the usual methods in upper case */
    NSString *const methods[][2] = { { @"post", @"POST" }, { @"PoSt", @"POST" }, { @"delete", @"DELETE" }, { @"put", @"PUT" },
                                     { @"head", @"HEAD" }, { @"patch", @"patch" }, { @"Foo", @"Foo" }, { @"get", @"GET" } };
    for (int i = 0; i < 8; i++) {
        m.HTTPMethod = methods[i][0];
        ASSERT_STR_EQ([m.HTTPMethod UTF8String], [methods[i][1] UTF8String]);
    }

    /* the names of the fields have no case */
    [m setValue:@"1" forHTTPHeaderField:@"x-one"];
    [m setValue:@"2" forHTTPHeaderField:@"X-ONE"];
    ASSERT_EQ(m.allHTTPHeaderFields.count, 1);
    [m addValue:@"3" forHTTPHeaderField:@"X-One"];
    ASSERT_STR_EQ([[m valueForHTTPHeaderField:@"x-ONE"] UTF8String], "2,3");
    ASSERT_STR_EQ([m.allHTTPHeaderFields[@"x-oNe"] UTF8String], "2,3");
    [m addValue:@"new" forHTTPHeaderField:@"X-New"];
    ASSERT_STR_EQ([[m valueForHTTPHeaderField:@"X-New"] UTF8String], "new");
    ASSERT_TRUE([m valueForHTTPHeaderField:@"X-None"] == nil);
    /* a line break is refused */
    [m setValue:@"4\r\nX-Two: 2" forHTTPHeaderField:@"X-One"];
    [m addValue:@"4\nX-Two: 2" forHTTPHeaderField:@"X-One"];
    ASSERT_STR_EQ([[m valueForHTTPHeaderField:@"X-One"] UTF8String], "2,3");
    /* the setter of all of them adds */
    m.allHTTPHeaderFields = @{ @"x-new" : @"newer", @"X-Other" : @"o" };
    ASSERT_EQ(m.allHTTPHeaderFields.count, 3);
    ASSERT_STR_EQ([[m valueForHTTPHeaderField:@"X-New"] UTF8String], "newer");
    m.allHTTPHeaderFields = nil;
    ASSERT_EQ(m.allHTTPHeaderFields.count, 3);
    [m setValue:nil forHTTPHeaderField:@"X-OTHER"];
    [m setValue:nil forHTTPHeaderField:@"X-None"];
    ASSERT_EQ(m.allHTTPHeaderFields.count, 2);

    /* the body is a copy */
    NSMutableData *data = [NSMutableData dataWithBytes:"abc" length:3];
    m.HTTPBody = data;
    [data setLength:1];
    ASSERT_EQ(m.HTTPBody.length, 3);
}

static void test_url_request_copies(void) {
    NSMutableURLRequest *m = make_request(@"/echo", @"POST", @"hi");
    [m setValue:@"1" forHTTPHeaderField:@"X-A"];
    m.timeoutInterval = 7;
    m.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    m.HTTPShouldHandleCookies = NO;
    m.networkServiceType = NSURLNetworkServiceTypeBackground;
    NSURLRequest *copy = [m copy];
    NSMutableURLRequest *other = [copy mutableCopy];
    ASSERT_TRUE([other isKindOfClass:[NSMutableURLRequest class]]);
    ASSERT_TRUE([copy isEqual:m] && [other isEqual:m]);
    ASSERT_EQ([copy hash], [m hash]);
    for (NSURLRequest *r in @[ copy, other ]) {
        ASSERT_STR_EQ([r.HTTPMethod UTF8String], "POST");
        ASSERT_TRUE(data_is(r.HTTPBody, "hi"));
        ASSERT_STR_EQ([[r valueForHTTPHeaderField:@"x-a"] UTF8String], "1");
        ASSERT_TRUE(r.timeoutInterval == 7);
        ASSERT_EQ(r.cachePolicy, NSURLRequestReloadIgnoringLocalCacheData);
        ASSERT_TRUE(!r.HTTPShouldHandleCookies);
        ASSERT_EQ(r.networkServiceType, NSURLNetworkServiceTypeBackground);
    }
    /* they do not change with each other */
    [other setValue:@"2" forHTTPHeaderField:@"X-A"];
    ASSERT_STR_EQ([[m valueForHTTPHeaderField:@"X-A"] UTF8String], "1");
    ASSERT_TRUE(![other isEqual:m]);
    [m setValue:@"3" forHTTPHeaderField:@"X-A"];
    ASSERT_STR_EQ([[copy valueForHTTPHeaderField:@"X-A"] UTF8String], "1");

    /* the body and the timeout do not count for equality; the method, the policy and the cookies do */
    other = [copy mutableCopy];
    other.HTTPBody = nil;
    other.timeoutInterval = 8;
    ASSERT_TRUE([other isEqual:copy]);
    other.HTTPMethod = @"PUT";
    ASSERT_TRUE(![other isEqual:copy]);
    other = [copy mutableCopy];
    other.cachePolicy = NSURLRequestUseProtocolCachePolicy;
    ASSERT_TRUE(![other isEqual:copy]);
    other = [copy mutableCopy];
    other.HTTPShouldHandleCookies = YES;
    ASSERT_TRUE(![other isEqual:copy]);

    /* a task has the request as it was when it was made */
    m = make_request(@"/echo", @"POST", @"before");
    TestFetch *fetch = fetch_create_request(m);
    m.HTTPBody = [NSData dataWithBytes:"after" length:5];
    m.URL = [NSURL URLWithString:address(@"/missing")];
    [fetch.task resume];
    fetch_wait(fetch, 20000);
    ASSERT_EQ(((NSHTTPURLResponse *)fetch.response).statusCode, 200);
    ASSERT_TRUE(fetch.data.length > 6 && memcmp((const char *)fetch.data.bytes + fetch.data.length - 6, "before", 6) == 0);
}

static void test_url_methods_and_bodies(void) {
    NSString *echo = echo_of(make_request(@"/echo", @"GET", nil));
    ASSERT_FIRST_LINE(echo, @"GET");
    ASSERT_NOT_SENT(echo, @"Content-Length");
    ASSERT_NOT_SENT(echo, @"Content-Type");
    ASSERT_SENT(echo, @"Accept", "*/*");

    echo = echo_of(make_request(@"/echo", @"POST", @"a=1&b=2"));
    ASSERT_FIRST_LINE(echo, @"POST");
    ASSERT_SENT(echo, @"Content-Length", "7");
    ASSERT_SENT(echo, @"Content-Type", "application/x-www-form-urlencoded");
    ASSERT_BODY(echo, "a=1&b=2");

    NSString *const others[] = { @"PUT", @"DELETE", @"patch", @"FOO" };
    for (int i = 0; i < 4; i++) {
        echo = echo_of(make_request(@"/echo", others[i], @"hi"));
        ASSERT_FIRST_LINE(echo, others[i]);
        ASSERT_SENT(echo, @"Content-Length", "2");
        ASSERT_NOT_SENT(echo, @"Content-Type"); /* only a POST has a type which nobody gave */
        ASSERT_BODY(echo, "hi");
    }
    NSString *const empty[] = { @"POST", @"PUT" };
    for (int i = 0; i < 2; i++) {
        echo = echo_of(make_request(@"/echo", empty[i], nil));
        ASSERT_FIRST_LINE(echo, empty[i]);
        ASSERT_SENT(echo, @"Content-Length", "0");
        ASSERT_NOT_SENT(echo, @"Content-Type");
        ASSERT_BODY(echo, "");
    }
    ASSERT_FIRST_LINE(echo_of(make_request(@"/echo", @"DELETE", nil)), @"DELETE");

    TestFetch *fetch = fetch_request(make_request(@"/head", @"HEAD", nil));
    ASSERT_HTTP(fetch, 200, "");
    ASSERT_STR_EQ([[(NSHTTPURLResponse *)fetch.response valueForHTTPHeaderField:@"X-Head"] UTF8String], "yes");
    ASSERT_STR_EQ([[(NSHTTPURLResponse *)fetch.response valueForHTTPHeaderField:@"Content-Length"] UTF8String], "100");

    /* a GET has no body */
    int before = atomic_load(&g_server.requests);
    ASSERT_FAILED(fetch_request(make_request(@"/echo", @"GET", @"hi")), NSURLErrorDataLengthExceedsMaximum);
    ASSERT_EQ(atomic_load(&g_server.requests), before);
}

static void test_url_large_upload(void) {
    NSMutableData *body = [NSMutableData dataWithLength:LARGE_LENGTH];
    unsigned char *bytes = body.mutableBytes;
    for (size_t i = 0; i < LARGE_LENGTH; i++) bytes[i] = large_byte(i);
    NSMutableURLRequest *request = make_request(@"/echo", @"POST", nil);
    request.HTTPBody = body;
    TestFetch *fetch = fetch_request(request);
    ASSERT_EQ(fetch.error.code, 0);
    ASSERT_TRUE(fetch.data.length > LARGE_LENGTH);
    ASSERT_TRUE(memcmp((const char *)fetch.data.bytes + fetch.data.length - LARGE_LENGTH, body.bytes, LARGE_LENGTH) == 0);
}

static void test_url_request_headers(void) {
    NSMutableURLRequest *request = make_request(@"/echo", @"POST", @"{}");
    [request setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    [request setValue:@"tester/1" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"text/x" forHTTPHeaderField:@"Accept"];
    [request setValue:@"example.org" forHTTPHeaderField:@"Host"];
    [request setValue:@"99" forHTTPHeaderField:@"Content-Length"]; /* the length is that of the body */
    [request setValue:@"Bearer x:y" forHTTPHeaderField:@"Authorization"];
    [request setValue:@"" forHTTPHeaderField:@"X-Empty"];
    [request addValue:@"1" forHTTPHeaderField:@"X-List"];
    [request addValue:@"2" forHTTPHeaderField:@"x-list"];
    NSString *echo = echo_of(request);
    ASSERT_SENT(echo, @"Content-Type", "application/json");
    ASSERT_SENT(echo, @"User-Agent", "tester/1");
    ASSERT_SENT(echo, @"Accept", "text/x");
    ASSERT_SENT(echo, @"Host", "example.org");
    ASSERT_SENT(echo, @"Content-Length", "2");
    ASSERT_SENT(echo, @"Authorization", "Bearer x:y");
    ASSERT_SENT(echo, @"X-Empty", "");
    ASSERT_SENT(echo, @"X-List", "1,2");
    ASSERT_BODY(echo, "{}");
}

/* 303, and 301 and 302 for a POST, make a GET without the body and its type; else the method and the body stay */
static void test_url_redirected_methods(void) {
    NSString *const methods[] = { @"POST", @"PUT", @"DELETE" };
    const int statuses[] = { 301, 302, 303, 307, 308 };
    for (int m = 0; m < 3; m++) {
        for (int s = 0; s < 5; s++) {
            NSString *path = [NSString stringWithFormat:@"/to-echo/%d", statuses[s]];
            NSMutableURLRequest *request = make_request(path, methods[m], @"hi");
            [request setValue:@"text/x" forHTTPHeaderField:@"Content-Type"];
            [request setValue:@"secret" forHTTPHeaderField:@"Authorization"];
            [request setValue:@"1" forHTTPHeaderField:@"X-Mine"];
            NSString *echo = echo_of(request);
            BOOL toGet = statuses[s] == 303 || (m == 0 && statuses[s] < 303);
            ASSERT_FIRST_LINE(echo, toGet ? @"GET" : methods[m]);
            ASSERT_BODY(echo, toGet ? "" : "hi");
            if (toGet) {
                ASSERT_NOT_SENT(echo, @"Content-Type");
                ASSERT_NOT_SENT(echo, @"Content-Length");
            } else {
                ASSERT_SENT(echo, @"Content-Type", "text/x");
                ASSERT_SENT(echo, @"Content-Length", "2");
            }
            ASSERT_SENT(echo, @"X-Mine", "1");
            ASSERT_NOT_SENT(echo, @"Authorization"); /* for the first address only */
        }
    }
    TestFetch *fetch = fetch_request(make_request(@"/to-echo/302", @"HEAD", nil));
    ASSERT_HTTP(fetch, 200, "");
    ASSERT_FIRST_LINE(echo_of(make_request(@"/to-echo/303", @"HEAD", nil)), @"GET");
}

static void test_url_redirect_addresses(void) {
    /* seen from /a/b/to */
    static const char *const cases[][2] = {
        { "/x", "/x" }, { "x", "/a/b/x" }, { "../x/", "/a/x/" }, { "../../x", "/x" }, { "./x/./y", "/a/b/x/y" },
        { "..", "/a/" }, { "x?y=../z", "/a/b/x?y=../z" },
        { "?z=1", "/a/b/z=1" }, /* to /a/b/to?z=1, which redirects again */
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        TestFetch *fetch = fetch_path([NSString stringWithFormat:@"/a/b/to?%s", cases[i][0]]);
        ASSERT_HTTP(fetch, 400, cases[i][1]);
        ASSERT_STR_EQ([fetch.response.URL.absoluteString UTF8String],
                      [address([NSString stringWithUTF8String:cases[i][1]]) UTF8String]);
    }
    NSString *same = [NSString stringWithFormat:@"/a/b/to?//127.0.0.1:%d/ok", g_server.port];
    ASSERT_HTTP(fetch_path(same), 200, "hello");
    NSString *absolute = [NSString stringWithFormat:@"/a/b/to?http://127.0.0.1:%d/ok", g_server.port];
    ASSERT_HTTP(fetch_path(absolute), 200, "hello");
    /* the fragment stays */
    TestFetch *fetch = fetch_path(@"/a/b/to?/ok#part");
    ASSERT_HTTP(fetch, 200, "hello");
    ASSERT_STR_EQ([fetch.response.URL.absoluteString UTF8String], [address(@"/ok#part") UTF8String]);
    /* statuses without a new address are answers */
    ASSERT_HTTP(fetch_path(@"/no-location"), 302, "stay");
    ASSERT_HTTP(fetch_path(@"/to-echo/300"), 300, "moved");
    /* a redirect leads to no file and to no other protocol */
    ASSERT_FAILED(fetch_path(@"/a/b/to?file:///etc/hosts"), NSURLErrorNoPermissionsToReadFile);
    ASSERT_FAILED(fetch_path(@"/a/b/to?gopher://127.0.0.1/"), NSURLErrorUnsupportedURL);
}

static void test_url_cookies(void) {
    ASSERT_SENT(echo_of(make_request(@"/to-echo/302", @"GET", nil)), @"Cookie", "k=v");
    NSMutableURLRequest *request = make_request(@"/to-echo/302", @"GET", nil);
    request.HTTPShouldHandleCookies = NO;
    ASSERT_NOT_SENT(echo_of(request), @"Cookie");
    /* a header of the program's own goes first */
    request = make_request(@"/to-echo/302", @"GET", nil);
    [request setValue:@"mine=1" forHTTPHeaderField:@"Cookie"];
    ASSERT_SENT(echo_of(request), @"Cookie", "mine=1");
}

static void test_url_cache_policy(void) {
    NSMutableURLRequest *request = make_request(@"/echo", @"GET", nil);
    ASSERT_NOT_SENT(echo_of(request), @"Cache-Control");
    request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    ASSERT_NOT_SENT(echo_of(request), @"Cache-Control");
    request.cachePolicy = NSURLRequestReloadIgnoringLocalAndRemoteCacheData;
    ASSERT_SENT(echo_of(request), @"Cache-Control", "no-cache");
    /* only from the cache, where it is not */
    request = make_request(@"/never-asked", @"GET", nil);
    request.cachePolicy = NSURLRequestReturnCacheDataDontLoad;
    int before = atomic_load(&g_server.requests);
    ASSERT_FAILED(fetch_request(request), NSURLErrorResourceUnavailable);
    ASSERT_EQ(atomic_load(&g_server.requests), before);
}

static void test_url_file(void) {
    NSString *path = [NSString stringWithFormat:@"%s/url session.txt", cr_test_scratch_dir()];
    ASSERT_TRUE([[NSData dataWithBytes:"from a file" length:11] writeToFile:path atomically:YES]);

    TestFetch *fetch = fetch_create([NSURL fileURLWithPath:path]);
    [fetch.task resume];
    fetch_wait(fetch, 5000);
    ASSERT_EQ(atomic_load(&fetch->calls), 1);
    ASSERT_EQ(fetch.error.code, 0);
    ASSERT_TRUE(data_is(fetch.data, "from a file"));
    ASSERT_TRUE(fetch.response != nil);
    ASSERT_TRUE(![fetch.response isKindOfClass:[NSHTTPURLResponse class]]);

    /* an absolute address as a string, with an escaped space (the scratch folder is absolute: C:/... on Windows) */
    const char *folder = cr_test_scratch_dir();
    NSString *string = [NSString stringWithFormat:@"file://%s%s/url%%20session.txt", folder[0] == '/' ? "" : "/", folder];
    fetch = fetch_url(string);
    ASSERT_EQ(fetch.error.code, 0);
    ASSERT_TRUE(data_is(fetch.data, "from a file"));
    remove([path UTF8String]);

    ASSERT_FAILED(fetch_url(string), NSURLErrorFileDoesNotExist);
}

void run_url_session_tests(void) {
#ifdef _WIN32
    WSADATA wsa;
    WSAStartup(MAKEWORD(2, 2), &wsa);
#endif
    if (!server_start()) {
        fprintf(stderr, "[FAIL] the HTTP server of the NSURLSession tests did not start\n");
        g_tests_run++;
        g_tests_failed++;
        return;
    }
    RUN_TEST(test_url_success);
    RUN_TEST(test_url_header_lookup);
    RUN_TEST(test_url_empty_body);
    RUN_TEST(test_url_large_body);
    RUN_TEST(test_url_redirects);
    RUN_TEST(test_url_redirects_303_308);
    RUN_TEST(test_url_http_error_status);
    RUN_TEST(test_url_refused);
    RUN_TEST(test_url_connection_lost);
    RUN_TEST(test_url_invalid);
    RUN_TEST(test_url_cancel);
    RUN_TEST(test_url_cancel_before_resume);
    RUN_TEST(test_url_resume_twice_and_late_cancel);
    RUN_TEST(test_url_request);
    RUN_TEST(test_url_timeout);
    RUN_TEST(test_url_request_properties);
    RUN_TEST(test_url_request_copies);
    RUN_TEST(test_url_methods_and_bodies);
    RUN_TEST(test_url_large_upload);
    RUN_TEST(test_url_request_headers);
    RUN_TEST(test_url_redirected_methods);
    RUN_TEST(test_url_redirect_addresses);
    RUN_TEST(test_url_cookies);
    RUN_TEST(test_url_cache_policy);
    RUN_TEST(test_url_file);
    server_stop();
#ifdef _WIN32
    WSACleanup();
#endif
}
