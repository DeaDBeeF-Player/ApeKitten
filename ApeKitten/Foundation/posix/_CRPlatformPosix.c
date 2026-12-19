/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRPlatform.h on POSIX, with the timers on the GLib main loop (the one of GTK) and HTTP through libcurl */

#ifndef _WIN32

#include <curl/curl.h>
#include <dirent.h>
#include <errno.h>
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

static gboolean _cr_timer_fired(gpointer data) {
    _CRTimerData *timer = data;
    return timer->callback(timer->context) ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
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
    int (*cancelled)(void *context);
    void *context;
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

static int _cr_curl_progress(void *clientp, curl_off_t dltotal, curl_off_t dlnow, curl_off_t ultotal,
                             curl_off_t ulnow) {
    (void)dltotal;
    (void)dlnow;
    (void)ultotal;
    (void)ulnow;
    _CRTransfer *t = clientp;
    return t->cancelled(t->context) ? 1 : 0;
}

static pthread_once_t g_curl_once = PTHREAD_ONCE_INIT;

static void _cr_curl_init(void) {
    curl_global_init(CURL_GLOBAL_DEFAULT);
}

long _CRPlatformHTTPGet(const char *url, int (*cancelled)(void *context), void *context, unsigned char **data,
                        size_t *length) {
    *data = NULL;
    *length = 0;
    pthread_once(&g_curl_once, _cr_curl_init);
    CURL *curl = curl_easy_init();
    if (!curl) return -1;
    _CRTransfer t = { NULL, 0, 0, cancelled, context };
    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 30L);
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "ApeKitten-NSURLSession/1.0");
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, _cr_curl_write);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &t);
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, _cr_curl_progress);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, &t);
    CURLcode result = curl_easy_perform(curl);
    curl_easy_cleanup(curl);
    if (result != CURLE_OK) {
        free(t.data);
        return (long)result;
    }
    *data = t.data;
    *length = t.length;
    return 0;
}

#else
typedef int _CRPlatformPosixUnused; /* an empty translation unit is not C */
#endif
