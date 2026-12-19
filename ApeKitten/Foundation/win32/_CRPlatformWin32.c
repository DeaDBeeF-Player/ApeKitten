/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRPlatform.h on Windows: wide character file APIs, thread message timers, known folders and WinHTTP */

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <shlobj.h>
#include <winhttp.h>
#include <direct.h>
#include <errno.h>
#include <io.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "../_CRPlatform.h"

/* To be freed; NULL for NULL or a string which is not UTF-8 */
static wchar_t *_cr_wide(const char *s) {
    if (!s) return NULL;
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
    if (n <= 0) return NULL;
    wchar_t *w = malloc((size_t)n * sizeof(wchar_t));
    if (w) MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n);
    return w;
}

/* UTF-8 with '/' separators, to be freed */
static char *_cr_utf8_path(const wchar_t *w) {
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
    if (n <= 0) return NULL;
    char *s = malloc((size_t)n);
    if (!s) return NULL;
    WideCharToMultiByte(CP_UTF8, 0, w, -1, s, n, NULL, NULL);
    for (char *p = s; *p; p++) {
        if (*p == '\\') *p = '/';
    }
    return s;
}

/* --- Timers: thread timers, delivered by the message loop of the thread which made them --- */

typedef struct _CRTimerData {
    UINT_PTR id;
    _CRPlatformTimerCallback callback;
    void *context;
    int firing;
    int stopped;
    struct _CRTimerData *next;
} _CRTimerData;

static _CRTimerData *g_timers;

static _CRTimerData *_cr_timer_find(UINT_PTR id) {
    for (_CRTimerData *t = g_timers; t; t = t->next) {
        if (t->id == id && !t->stopped) return t;
    }
    return NULL;
}

static void _cr_timer_free(_CRTimerData *timer) {
    for (_CRTimerData **link = &g_timers; *link; link = &(*link)->next) {
        if (*link == timer) {
            *link = timer->next;
            free(timer);
            return;
        }
    }
}

static void CALLBACK _cr_timer_fired(HWND hwnd, UINT message, UINT_PTR id, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)time;
    _CRTimerData *timer = _cr_timer_find(id);
    if (!timer || timer->firing) return; /* a nested loop in the callback does not fire it again */
    timer->firing = 1;
    int again = timer->callback(timer->context);
    timer->firing = 0;
    if (!again && !timer->stopped) {
        KillTimer(NULL, timer->id);
        timer->stopped = 1;
    }
    if (timer->stopped) _cr_timer_free(timer);
}

unsigned long _CRPlatformTimerStart(unsigned int milliseconds, _CRPlatformTimerCallback callback, void *context) {
    _CRTimerData *timer = calloc(1, sizeof(*timer));
    if (!timer) return 0;
    timer->callback = callback;
    timer->context = context;
    timer->id = SetTimer(NULL, 0, milliseconds, _cr_timer_fired);
    if (!timer->id) {
        free(timer);
        return 0;
    }
    timer->next = g_timers;
    g_timers = timer;
    return (unsigned long)timer->id;
}

void _CRPlatformTimerStop(unsigned long id) {
    _CRTimerData *timer = _cr_timer_find((UINT_PTR)id);
    if (!timer) return;
    KillTimer(NULL, timer->id);
    timer->stopped = 1;
    if (!timer->firing) _cr_timer_free(timer);
}

/* --- Files --- */

FILE *_CRPlatformFopen(const char *path, const char *mode) {
    wchar_t *wpath = _cr_wide(path);
    wchar_t *wmode = _cr_wide(mode);
    FILE *fp = (wpath && wmode) ? _wfopen(wpath, wmode) : NULL;
    free(wpath);
    free(wmode);
    return fp;
}

int _CRPlatformStat(const char *path, int *isDirectory) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    DWORD attributes = GetFileAttributesW(wpath);
    free(wpath);
    if (attributes == INVALID_FILE_ATTRIBUTES) return ENOENT;
    if (isDirectory) *isDirectory = (attributes & FILE_ATTRIBUTE_DIRECTORY) ? 1 : 0;
    return 0;
}

int _CRPlatformMakeDirectory(const char *path) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    int result = _wmkdir(wpath) == 0 ? 0 : errno;
    free(wpath);
    return result;
}

int _CRPlatformRemove(const char *path) {
    int isDirectory = 0;
    int result = _CRPlatformStat(path, &isDirectory);
    if (result != 0) return result;
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    result = (isDirectory ? _wrmdir(wpath) : _wremove(wpath)) == 0 ? 0 : errno;
    free(wpath);
    return result;
}

int _CRPlatformListDirectory(const char *path, void (*entry)(const char *name, void *context), void *context) {
    size_t length = strlen(path);
    char *pattern = malloc(length + 3);
    if (!pattern) return ENOMEM;
    memcpy(pattern, path, length);
    memcpy(pattern + length, "/*", 3);
    wchar_t *wpattern = _cr_wide(pattern);
    free(pattern);
    if (!wpattern) return EINVAL;
    WIN32_FIND_DATAW data;
    HANDLE find = FindFirstFileW(wpattern, &data);
    free(wpattern);
    if (find == INVALID_HANDLE_VALUE) return ENOENT;
    do {
        if (wcscmp(data.cFileName, L".") == 0 || wcscmp(data.cFileName, L"..") == 0) continue;
        char *name = _cr_utf8_path(data.cFileName);
        if (name) entry(name, context);
        free(name);
    } while (FindNextFileW(find, &data));
    FindClose(find);
    return 0;
}

/* --- Places --- */

char *_CRPlatformExecutablePath(void) {
    wchar_t buf[32768];
    DWORD n = GetModuleFileNameW(NULL, buf, sizeof(buf) / sizeof(buf[0]));
    if (n == 0 || n >= sizeof(buf) / sizeof(buf[0])) return NULL;
    return _cr_utf8_path(buf);
}

char *_CRPlatformConfigDirectory(void) {
    /* the same variable as on POSIX, for tests and portable setups */
    const wchar_t *xdg = _wgetenv(L"XDG_CONFIG_HOME");
    if (xdg && xdg[0]) return _cr_utf8_path(xdg);
    PWSTR appData = NULL;
    char *dir = NULL;
    if (SUCCEEDED(SHGetKnownFolderPath(&FOLDERID_RoamingAppData, KF_FLAG_DEFAULT, NULL, &appData))) {
        dir = _cr_utf8_path(appData);
    }
    CoTaskMemFree(appData);
    return dir ? dir : _strdup(".");
}

char _CRPlatformPathListSeparator(void) {
    return ';';
}

/* --- HTTP (WinHTTP, synchronous; redirects are followed by default) --- */

long _CRPlatformHTTPGet(const char *url, int (*cancelled)(void *context), void *context, unsigned char **data,
                        size_t *length) {
    *data = NULL;
    *length = 0;
    long error = 0;
    HINTERNET session = NULL, connection = NULL, request = NULL;
    unsigned char *body = NULL;
    size_t used = 0, capacity = 0;
    wchar_t *host = NULL;

    wchar_t *wurl = _cr_wide(url);
    if (!wurl) return ERROR_WINHTTP_INVALID_URL;
    URL_COMPONENTS parts;
    memset(&parts, 0, sizeof(parts));
    parts.dwStructSize = sizeof(parts);
    parts.dwHostNameLength = (DWORD)-1;
    parts.dwUrlPathLength = (DWORD)-1;
    parts.dwExtraInfoLength = (DWORD)-1;
    if (!WinHttpCrackUrl(wurl, 0, 0, &parts)) goto failed;

    host = calloc((size_t)parts.dwHostNameLength + 1, sizeof(wchar_t));
    if (!host) {
        error = ERROR_OUTOFMEMORY;
        goto done;
    }
    memcpy(host, parts.lpszHostName, parts.dwHostNameLength * sizeof(wchar_t));

    session = WinHttpOpen(L"ApeKitten-NSURLSession/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME,
                          WINHTTP_NO_PROXY_BYPASS, 0);
    if (!session) goto failed;
    WinHttpSetTimeouts(session, 30000, 30000, 30000, 30000);
    connection = WinHttpConnect(session, host, parts.nPort, 0);
    if (!connection) goto failed;
    /* the path and the query follow each other in the URL */
    request = WinHttpOpenRequest(connection, L"GET", parts.dwUrlPathLength ? parts.lpszUrlPath : L"/", NULL,
                                 WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                                 parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
    if (!request) goto failed;
    if (!WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)
        || !WinHttpReceiveResponse(request, NULL)) {
        goto failed;
    }

    for (;;) {
        if (cancelled(context)) {
            error = ERROR_CANCELLED;
            goto done;
        }
        DWORD available = 0;
        if (!WinHttpQueryDataAvailable(request, &available)) goto failed;
        if (available == 0) break;
        if (used + available > capacity) {
            size_t grown = capacity ? capacity * 2 : 4096;
            while (grown < used + available) grown *= 2;
            unsigned char *next = realloc(body, grown);
            if (!next) {
                error = ERROR_OUTOFMEMORY;
                goto done;
            }
            body = next;
            capacity = grown;
        }
        DWORD read = 0;
        if (!WinHttpReadData(request, body + used, available, &read)) goto failed;
        used += read;
    }
    *data = body;
    *length = used;
    body = NULL;
    goto done;

failed:
    error = (long)GetLastError();
    if (!error) error = -1;
done:
    free(body);
    free(host);
    free(wurl);
    if (request) WinHttpCloseHandle(request);
    if (connection) WinHttpCloseHandle(connection);
    if (session) WinHttpCloseHandle(session);
    return error;
}

#else
typedef int _CRPlatformWin32Unused; /* an empty translation unit is not C */
#endif
