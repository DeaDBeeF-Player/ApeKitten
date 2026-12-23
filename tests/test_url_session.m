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

static void answer(TestSocket client, const char *path) {
    if (strcmp(path, "/ok?q=1&r=2") == 0) {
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
            send_all(client, "0123456789" + i, 1);
        }
    } else {
        reply(client, "400 Bad Request", "", "", 0);
    }
}

static void *serve_one(void *arg) {
    TestSocket client = (TestSocket)(intptr_t)arg;
    char request[2048];
    int used = 0;
    request[0] = 0;
    for (int i = 0; i < 250 && !strstr(request, "\r\n\r\n") && used < (int)sizeof(request) - 1; i++) {
        if (!readable(client)) continue;
        int n = (int)recv(client, request + used, (int)sizeof(request) - 1 - used, 0);
        if (n <= 0) break;
        used += n;
        request[used] = 0;
    }
    char path[256];
    if (sscanf(request, "GET %255s", path) == 1) {
        atomic_fetch_add(&g_server.requests, 1);
        answer(client, path);
    }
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
    ASSERT_HTTP(fetch_path(@"?q"), 400, "");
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
#ifdef _WIN32
    if (GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "wine_get_version")) {
        SKIP_TEST("the WinHTTP of wine does not follow 303 and 308");
    }
#endif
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
    TestFetch *fetch = fetch_url([NSString stringWithFormat:@"http://127.0.0.1:%d/", port]);
    close_socket(closed);
    ASSERT_FAILED(fetch, NSURLErrorCannotConnectToHost);
}

static void test_url_connection_lost(void) {
    ASSERT_FAILED(fetch_path(@"/cut"), NSURLErrorNetworkConnectionLost);
}

static void test_url_invalid(void) {
    ASSERT_FAILED(fetch_url(@"notaurl"), NSURLErrorUnsupportedURL);
    ASSERT_FAILED(fetch_url(@"gopher://127.0.0.1/"), NSURLErrorUnsupportedURL);
    ASSERT_FAILED(fetch_url(@"http://"), NSURLErrorBadURL);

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
    NSString *const paths[] = { @"/silent", @"/half" };
    for (int i = 0; i < 2; i++) {
        request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address(paths[i])]];
        request.timeoutInterval = 1.5;
        NSDate *start = [NSDate date];
        TestFetch *fetch = fetch_request(request);
        NSTimeInterval seconds = -[start timeIntervalSinceNow];
        ASSERT_FAILED(fetch, NSURLErrorTimedOut);
        ASSERT_TRUE(seconds > 1.4);
        ASSERT_TRUE(seconds < 6); /* (the server is silent for 10 seconds) */
    }
    request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address(@"/slow")]];
    request.timeoutInterval = 1.5;
    ASSERT_HTTP(fetch_request(request), 200, "0123456789");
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
    RUN_TEST(test_url_file);
    server_stop();
#ifdef _WIN32
    WSACleanup();
#endif
}
