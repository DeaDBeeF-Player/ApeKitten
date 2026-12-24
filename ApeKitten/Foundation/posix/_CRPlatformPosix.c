/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRPlatform.h on POSIX, with the timers on the GLib main loop (the one of GTK) and HTTP through libcurl */

#ifndef _WIN32

#ifndef _GNU_SOURCE
#define _GNU_SOURCE /* strtod_l */
#endif
#include <curl/curl.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glib.h>
#include <locale.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../_CRPlatform.h"

static pthread_once_t g_number_locale_once = PTHREAD_ONCE_INIT;
static locale_t g_number_locale;

static void _cr_number_locale_init(void) {
    g_number_locale = newlocale(LC_ALL_MASK, "C", (locale_t)0);
}

static locale_t _cr_number_locale(void) {
    pthread_once(&g_number_locale_once, _cr_number_locale_init);
    return g_number_locale;
}

double _CRPlatformStrtod(const char *text, char **end) {
    return strtod_l(text, end, _cr_number_locale());
}

/* The C library has no vsnprintf for a locale; uselocale changes the one of this thread only */
int _CRPlatformVsnprintf(char *buffer, size_t size, const char *format, va_list ap) {
    locale_t before = uselocale(_cr_number_locale());
    int length = vsnprintf(buffer, size, format, ap);
    uselocale(before);
    return length;
}

int _CRPlatformVsnprintfLongDouble(char *buffer, size_t size, const char *format, va_list ap) {
    return _CRPlatformVsnprintf(buffer, size, format, ap);
}

int _CRPlatformSnprintf(char *buffer, size_t size, const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    int length = _CRPlatformVsnprintf(buffer, size, format, ap);
    va_end(ap);
    return length;
}

/* --- Code pages: iconv, through GLib --- */

static const char *_cr_utf16_name(void) {
    return G_BYTE_ORDER == G_LITTLE_ENDIAN ? "UTF-16LE" : "UTF-16BE";
}

static void _cr_code_page_name(int codePage, char name[16]) {
    if (codePage == 28592) snprintf(name, 16, "ISO-8859-2");
    else snprintf(name, 16, "CP%d", codePage);
}

/* (what g_malloc gave can be given to free) */
uint16_t *_CRPlatformFromCodePage(int codePage, const void *bytes, size_t count, size_t *length) {
    char name[16];
    _cr_code_page_name(codePage, name);
    gsize written = 0;
    char *text = g_convert(bytes, (gssize)count, _cr_utf16_name(), name, NULL, &written, NULL);
    *length = written / 2;
    return (uint16_t *)(void *)text;
}

char *_CRPlatformToCodePage(int codePage, const uint16_t *units, size_t count, size_t *length) {
    char name[16];
    _cr_code_page_name(codePage, name);
    gsize written = 0;
    char *text = g_convert((const char *)units, (gssize)(count * 2), name, _cr_utf16_name(), NULL, &written, NULL);
    *length = written;
    return text;
}

/* --- Timers --- */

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

int _CRPlatformIsLink(const char *path) {
    struct stat st;
    return lstat(path, &st) == 0 && S_ISLNK(st.st_mode);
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
    if (lstat(to, &st) == 0) {
        if (S_ISREG(st.st_mode)) {
            chmod(from, st.st_mode & 07777);
        } else if (S_ISLNK(st.st_mode) && stat(from, &st) == 0) {
            /* As on macOS, the link is replaced, not what it leads to, and the new file has the permissions of the link,
               0777 less the umask: those of a new file (0666 less the umask) and to execute for who can read. */
            chmod(from, (st.st_mode & 0777) | ((st.st_mode & 0444) >> 2));
        }
    }
    return rename(from, to) == 0 ? 0 : errno;
}

int _CRPlatformSyncFile(FILE *fp) {
    if (fflush(fp) != 0) return errno;
    /* (EINVAL: a file system which has no such thing) */
    return fsync(fileno(fp)) == 0 || errno == EINVAL ? 0 : errno;
}

/* The lock is the open descriptor. The file stays: removing it would let two processes lock two files of one name. */
void *_CRPlatformLockFile(const char *path, unsigned int milliseconds) {
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0666);
    if (fd < 0) return NULL;
    int *lock = malloc(sizeof(*lock));
    gint64 end = g_get_monotonic_time() + (gint64)milliseconds * 1000;
    while (lock && flock(fd, LOCK_EX | LOCK_NB) != 0) {
        if ((errno != EWOULDBLOCK && errno != EINTR) || g_get_monotonic_time() >= end) {
            free(lock);
            lock = NULL;
        } else {
            g_usleep(5000);
        }
    }
    if (!lock) {
        close(fd);
        return NULL;
    }
    *lock = fd;
    return lock;
}

void _CRPlatformUnlockFile(void *lock) {
    if (!lock) return;
    close(*(int *)lock);
    free(lock);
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

/* The header lines of the answer: a status line starts them anew ("100 Continue" comes before the answer) */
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

struct _CRHTTPClient {
    CURL *curl;
    int cookies;
};

_CRHTTPClient *_CRPlatformHTTPOpen(int cookies) {
    pthread_once(&g_curl_once, _cr_curl_init);
    _CRHTTPClient *client = calloc(1, sizeof(*client));
    if (!client) return NULL;
    client->cookies = cookies;
    client->curl = curl_easy_init();
    if (!client->curl) {
        free(client);
        return NULL;
    }
    return client;
}

void _CRPlatformHTTPClose(_CRHTTPClient *client) {
    if (!client) return;
    curl_easy_cleanup(client->curl);
    free(client);
}

/* The "Name: value" lines as libcurl's list, which has its own way to say that a value is empty ("Name;") and that a
   header which libcurl would add is not wanted ("Name:"). To be freed with curl_slist_free_all; 0 without memory. */
static int _cr_curl_headers(const char *lines, struct curl_slist **list) {
    int hasType = 0, hasExpect = 0;
    *list = NULL;
    while (lines && *lines) {
        size_t length = strcspn(lines, "\r\n");
        char *line = strndup(lines, length);
        char *colon = line ? strchr(line, ':') : NULL;
        if (colon && colon[1 + strspn(colon + 1, " \t")] == 0) strcpy(colon, ";");
        struct curl_slist *longer = line ? curl_slist_append(*list, line) : NULL;
        free(line);
        if (!longer) return 0;
        *list = longer;
        hasType |= strncasecmp(lines, "Content-Type:", 13) == 0;
        hasExpect |= strncasecmp(lines, "Expect:", 7) == 0;
        lines += length;
        lines += strspn(lines, "\r\n");
    }
    const char *const unwanted[] = { hasType ? NULL : "Content-Type:", hasExpect ? NULL : "Expect:" };
    for (int i = 0; i < 2; i++) {
        struct curl_slist *longer = unwanted[i] ? curl_slist_append(*list, unwanted[i]) : *list;
        if (!longer) return 0;
        *list = longer;
    }
    return 1;
}

long _CRPlatformHTTPSend(_CRHTTPClient *client, const _CRHTTPRequest *request, int (*cancelled)(void *context),
                         void *context, _CRHTTPResponse *response) {
    memset(response, 0, sizeof(*response));
    CURL *curl = client->curl;
    curl_easy_reset(curl); /* the options of the last request; the connections and the cookies stay */
    struct curl_slist *headers = NULL;
    if (!_cr_curl_headers(request->headers, &headers)) {
        curl_slist_free_all(headers);
        return _CR_URL_ERROR_UNKNOWN;
    }
    _CRTransfer t = { .cancelled = cancelled, .context = context, .timeout = request->timeout,
                      .lastData = g_get_monotonic_time() };
    curl_easy_setopt(curl, CURLOPT_URL, request->url);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
    if (client->cookies) curl_easy_setopt(curl, CURLOPT_COOKIEFILE, ""); /* keeps them in memory, reads no file */
    if (strcmp(request->method, "HEAD") == 0) {
        curl_easy_setopt(curl, CURLOPT_NOBODY, 1L);
    } else if (strcmp(request->method, "GET") == 0) {
        curl_easy_setopt(curl, CURLOPT_HTTPGET, 1L);
    } else {
        curl_easy_setopt(curl, CURLOPT_POST, 1L);
        curl_easy_setopt(curl, CURLOPT_POSTFIELDS, request->bodyLength ? request->body : "");
        curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)request->bodyLength);
        curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, request->method);
    }
    /* no limit for the whole transfer: _cr_curl_progress watches for the data. libcurl's own limit for connecting
       (300 s) must not be the shorter one. No signals: this runs on a thread. */
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT_MS, (long)(request->timeout * 1000) + 1);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "ApeKitten-NSURLSession/1.0");
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, _cr_curl_write);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &t);
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, _cr_curl_progress);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, &t);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, _cr_curl_header);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, &t);
    CURLcode result = curl_easy_perform(curl);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, NULL);
    curl_slist_free_all(headers);
    if (result != CURLE_OK) {
        free(t.data);
        free(t.headers);
        return t.timedOut ? _CR_URL_ERROR_TIMED_OUT : _cr_url_error(result);
    }
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->status);
    response->headers = t.headers;
    response->body = t.data;
    response->length = t.length;
    return 0;
}

#else
typedef int _CRPlatformPosixUnused; /* an empty translation unit is not C */
#endif
