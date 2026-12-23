/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRPlatform.h on POSIX, with the timers on the GLib main loop (the one of GTK) and HTTP through libcurl */

#ifndef _WIN32

#include <curl/curl.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glib.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../_CRPlatform.h"

typedef struct {
    _CRPlatformTimerCallback callback;
    void *context;
} _CRTimerData;

/* The runtime's autorelease pool (what a timer's callback autoreleases is released when it returns) */
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *token);

static gboolean _cr_timer_fired(gpointer data) {
    _CRTimerData *timer = data;
    void *pool = objc_autoreleasePoolPush();
    int again = timer->callback(timer->context);
    objc_autoreleasePoolPop(pool);
    return again ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
}

unsigned long _CRPlatformTimerStart(unsigned int milliseconds, _CRPlatformTimerCallback callback, void *context) {
    _CRTimerData *timer = g_new(_CRTimerData, 1);
    timer->callback = callback;
    timer->context = context;
    return g_timeout_add_full(G_PRIORITY_DEFAULT, milliseconds, _cr_timer_fired, timer, g_free);
}

void _CRPlatformTimerStop(unsigned long timer) {
    g_source_remove((guint)timer);
}

double _CRPlatformUnixTime(void) {
    return (double)g_get_real_time() / 1e6;
}

FILE *_CRPlatformFopen(const char *path, const char *mode) {
    return fopen(path, mode);
}

int _CRPlatformStat(const char *path, int *isDirectory) {
    struct stat st;
    if (stat(path, &st) != 0) return errno;
    if (isDirectory) *isDirectory = S_ISDIR(st.st_mode) ? 1 : 0;
    return 0;
}

int _CRPlatformMakeDirectory(const char *path) {
    return mkdir(path, 0755) == 0 ? 0 : errno;
}

int _CRPlatformRemove(const char *path) {
    return remove(path) == 0 ? 0 : errno;
}

int _CRPlatformRemoveTree(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) return errno;
    if (!S_ISDIR(st.st_mode)) return unlink(path) == 0 ? 0 : errno; /* a symbolic link too */
    DIR *dir = opendir(path);
    if (!dir) return errno;
    int result = 0;
    struct dirent *ent;
    while (result == 0 && (ent = readdir(dir)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        char *child = g_build_filename(path, ent->d_name, NULL);
        result = _CRPlatformRemoveTree(child);
        g_free(child);
    }
    closedir(dir);
    if (result != 0) return result;
    return rmdir(path) == 0 ? 0 : errno;
}

FILE *_CRPlatformCreateFile(const char *path, int *error) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
    FILE *fp = fd >= 0 ? fdopen(fd, "wb") : NULL;
    if (!fp) {
        *error = errno;
        if (fd >= 0) close(fd);
    }
    return fp;
}

int _CRPlatformReplaceFile(const char *from, const char *to) {
    struct stat st;
    if (stat(to, &st) == 0 && S_ISREG(st.st_mode)) chmod(from, st.st_mode & 07777);
    return rename(from, to) == 0 ? 0 : errno;
}

int _CRPlatformListDirectory(const char *path, void (*entry)(const char *name, void *context), void *context) {
    DIR *dir = opendir(path);
    if (!dir) return errno;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        entry(ent->d_name, context);
    }
    closedir(dir);
    return 0;
}

char *_CRPlatformAbsolutePath(const char *path) {
    if (path[0] == '/') return strdup(path);
    char *current = g_get_current_dir();
    size_t size = strlen(current) + strlen(path) + 3;
    char *out = malloc(size);
    if (out) {
        /* the parts of the current directory, then those of the path, "." and ".." taken out */
        const char *sources[] = { current, path };
        size_t n = 0;
        for (int i = 0; i < 2; i++) {
            const char *p = sources[i];
            while (*p) {
                size_t length = strcspn(p, "/");
                if (length == 2 && p[0] == '.' && p[1] == '.') {
                    while (n > 0 && out[--n] != '/') {
                    }
                } else if (length > 0 && !(length == 1 && p[0] == '.')) {
                    out[n++] = '/';
                    memcpy(out + n, p, length);
                    n += length;
                }
                p += length;
                if (*p == '/') p++;
            }
        }
        if (n == 0 || path[strlen(path) - 1] == '/') out[n++] = '/';
        out[n] = '\0';
    }
    g_free(current);
    return out;
}

char *_CRPlatformExecutablePath(void) {
    char buf[1024];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n <= 0) return NULL;
    buf[n] = '\0';
    return strdup(buf);
}

char *_CRPlatformConfigDirectory(void) {
    const char *xdg = getenv("XDG_CONFIG_HOME");
    if (xdg && xdg[0] != '\0') return strdup(xdg);
    const char *home = getenv("HOME");
    if (home && home[0] != '\0') {
        size_t size = strlen(home) + sizeof("/.config");
        char *dir = malloc(size);
        if (dir) snprintf(dir, size, "%s/.config", home);
        return dir;
    }
    return strdup("/tmp");
}

char _CRPlatformPathListSeparator(void) {
    return ':';
}

typedef struct {
    unsigned char *data;
    size_t length;
    size_t capacity;
    char *headers;
    size_t headersLength;
    int (*cancelled)(void *context);
    void *context;
    double timeout;  /* seconds without data after which it is given up */
    gint64 lastData; /* when something came or went (g_get_monotonic_time) */
    curl_off_t received, sent;
    int timedOut;
} _CRTransfer;

static size_t _cr_curl_write(void *contents, size_t size, size_t nmemb, void *userp) {
    size_t total = size * nmemb;
    _CRTransfer *t = userp;
    if (t->length + total > t->capacity) {
        size_t capacity = t->capacity ? t->capacity * 2 : 4096;
        while (capacity < t->length + total) capacity *= 2;
        unsigned char *data = realloc(t->data, capacity);
        if (!data) return 0;
        t->data = data;
        t->capacity = capacity;
    }
    memcpy(t->data + t->length, contents, total);
    t->length += total;
    return total;
}

/* libcurl calls it while it waits too, about once a second (so a timeout is noticed up to a second late) */
static int _cr_curl_progress(void *clientp, curl_off_t dltotal, curl_off_t dlnow, curl_off_t ultotal,
                             curl_off_t ulnow) {
    (void)dltotal;
    (void)ultotal;
    _CRTransfer *t = clientp;
    gint64 now = g_get_monotonic_time();
    if (dlnow != t->received || ulnow != t->sent) {
        t->received = dlnow;
        t->sent = ulnow;
        t->lastData = now;
    }
    if (t->cancelled(t->context)) return 1;
    if ((double)(now - t->lastData) < t->timeout * 1e6) return 0;
    t->timedOut = 1;
    return 1;
}

static pthread_once_t g_curl_once = PTHREAD_ONCE_INIT;

static void _cr_curl_init(void) {
    curl_global_init(CURL_GLOBAL_DEFAULT);
}

/* The header lines of the last answer: a status line starts them anew (redirects) */
static size_t _cr_curl_header(char *line, size_t size, size_t nmemb, void *userp) {
    size_t total = size * nmemb;
    _CRTransfer *t = userp;
    t->lastData = g_get_monotonic_time();
    if (total >= 5 && memcmp(line, "HTTP/", 5) == 0) t->headersLength = 0;
    char *headers = realloc(t->headers, t->headersLength + total + 1);
    if (!headers) return 0;
    memcpy(headers + t->headersLength, line, total);
    t->headers = headers;
    t->headersLength += total;
    headers[t->headersLength] = 0;
    return total;
}

static long _cr_url_error(CURLcode result) {
    switch (result) {
    case CURLE_ABORTED_BY_CALLBACK: return _CR_URL_ERROR_CANCELLED;
    case CURLE_URL_MALFORMAT: return _CR_URL_ERROR_BAD_URL;
    case CURLE_UNSUPPORTED_PROTOCOL: return _CR_URL_ERROR_UNSUPPORTED_URL;
    case CURLE_OPERATION_TIMEDOUT: return _CR_URL_ERROR_TIMED_OUT;
    case CURLE_COULDNT_RESOLVE_HOST:
    case CURLE_COULDNT_RESOLVE_PROXY: return _CR_URL_ERROR_CANNOT_FIND_HOST;
    case CURLE_COULDNT_CONNECT: return _CR_URL_ERROR_CANNOT_CONNECT;
    case CURLE_PARTIAL_FILE:
    case CURLE_GOT_NOTHING:
    case CURLE_SEND_ERROR:
    case CURLE_RECV_ERROR: return _CR_URL_ERROR_CONNECTION_LOST;
    case CURLE_TOO_MANY_REDIRECTS: return _CR_URL_ERROR_TOO_MANY_REDIRECTS;
    case CURLE_WEIRD_SERVER_REPLY: return _CR_URL_ERROR_BAD_SERVER_RESPONSE;
    case CURLE_SSL_CONNECT_ERROR: return _CR_URL_ERROR_SECURE_CONNECTION;
    case CURLE_PEER_FAILED_VERIFICATION: return _CR_URL_ERROR_UNTRUSTED_CERTIFICATE;
    default: return _CR_URL_ERROR_UNKNOWN;
    }
}

long _CRPlatformHTTPGet(const char *url, double timeout, int (*cancelled)(void *context), void *context,
                        _CRHTTPResponse *response) {
    memset(response, 0, sizeof(*response));
    pthread_once(&g_curl_once, _cr_curl_init);
    CURL *curl = curl_easy_init();
    if (!curl) return _CR_URL_ERROR_UNKNOWN;
    _CRTransfer t = { .cancelled = cancelled, .context = context, .timeout = timeout,
                      .lastData = g_get_monotonic_time() };
    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    /* no limit for the whole transfer: _cr_curl_progress watches for the data. libcurl's own limit for connecting
       (300 s) must not be the shorter one. No signals: this runs on a thread. */
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT_MS, (long)(timeout * 1000) + 1);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "ApeKitten-NSURLSession/1.0");
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, _cr_curl_write);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &t);
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, _cr_curl_progress);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, &t);
    curl_easy_setopt(curl, CURLOPT_MAXREDIRS, (long)_CR_HTTP_MAX_REDIRECTS);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, _cr_curl_header);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, &t);
    CURLcode result = curl_easy_perform(curl);
    if (result != CURLE_OK) {
        curl_easy_cleanup(curl);
        free(t.data);
        free(t.headers);
        return t.timedOut ? _CR_URL_ERROR_TIMED_OUT : _cr_url_error(result);
    }
    char *effective = NULL;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->status);
    curl_easy_getinfo(curl, CURLINFO_EFFECTIVE_URL, &effective);
    response->url = effective ? strdup(effective) : NULL;
    curl_easy_cleanup(curl);
    response->headers = t.headers;
    response->body = t.data;
    response->length = t.length;
    return 0;
}

#else
typedef int _CRPlatformPosixUnused; /* an empty translation unit is not C */
#endif
