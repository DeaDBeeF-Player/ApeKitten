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
#include <errno.h>
#include <fcntl.h>
#include <io.h>
#include <limits.h>
#include <locale.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "../_CRPlatform.h"

/* The runtime's autorelease pool */
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *token);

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

/* --- Numbers as text --- */

static _locale_t _cr_number_locale(void) {
    static _locale_t volatile shared;
    _locale_t locale = shared;
    if (locale) return locale;
    locale = _create_locale(LC_ALL, "C");
    _locale_t other = InterlockedCompareExchangePointer((void *volatile *)&shared, locale, NULL);
    if (!other) return locale;
    _free_locale(locale); /* another thread was faster */
    return other;
}

double _CRPlatformStrtod(const char *text, char **end) {
    return _strtod_l(text, end, _cr_number_locale());
}

/* What vsnprintf does, with a locale: it returns the whole length of a text that does not fit, and a number half way
   between two is rounded to the even one. (_vsnprintf_l does neither.) */
int _CRPlatformVsnprintf(char *buffer, size_t size, const char *format, va_list ap) {
    return __stdio_common_vsprintf(_CRT_INTERNAL_PRINTF_STANDARD_SNPRINTF_BEHAVIOR | _CRT_INTERNAL_PRINTF_STANDARD_ROUNDING,
                                   buffer, size, format, _cr_number_locale(), ap);
}

/* MinGW's printf knows the long double of the compiler, but takes no locale: its decimal point is replaced */
int _CRPlatformVsnprintfLongDouble(char *buffer, size_t size, const char *format, va_list ap) {
    int length = __mingw_vsnprintf(buffer, size, format, ap);
    const char *point = localeconv()->decimal_point;
    if (length > 0 && size > 0 && point[0] != '.' && point[0] && !point[1]) {
        char *found = strchr(buffer, point[0]);
        if (found) *found = '.';
    }
    return length;
}

int _CRPlatformSnprintf(char *buffer, size_t size, const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    int length = _CRPlatformVsnprintf(buffer, size, format, ap);
    va_end(ap);
    return length;
}

/* --- Code pages --- */

uint16_t *_CRPlatformFromCodePage(int codePage, const void *bytes, size_t count, size_t *length) {
    if (count == 0 || count > INT_MAX) return NULL;
    int n = MultiByteToWideChar((UINT)codePage, MB_ERR_INVALID_CHARS, bytes, (int)count, NULL, 0);
    wchar_t *text = n > 0 ? malloc((size_t)n * sizeof(wchar_t)) : NULL;
    if (!text) return NULL;
    MultiByteToWideChar((UINT)codePage, MB_ERR_INVALID_CHARS, bytes, (int)count, text, n);
    *length = (size_t)n;
    return (uint16_t *)text;
}

/* A character which the code page does not have becomes a similar one or a question mark */
char *_CRPlatformToCodePage(int codePage, const uint16_t *units, size_t count, size_t *length) {
    if (count == 0 || count > INT_MAX) return NULL;
    const wchar_t *text = (const wchar_t *)units;
    int n = WideCharToMultiByte((UINT)codePage, 0, text, (int)count, NULL, 0, NULL, NULL);
    char *bytes = n > 0 ? malloc((size_t)n) : NULL;
    if (!bytes) return NULL;
    WideCharToMultiByte((UINT)codePage, 0, text, (int)count, bytes, n, NULL, NULL);
    *length = (size_t)n;
    return bytes;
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
    /* what the callback autoreleases is released when it returns, also when the timer fires in a loop of the system
       (a menu, the sizing of a window) which has no pool */
    void *pool = objc_autoreleasePoolPush();
    int again = timer->callback(timer->context);
    objc_autoreleasePoolPop(pool);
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

double _CRPlatformUnixTime(void) {
    FILETIME ft;
    GetSystemTimeAsFileTime(&ft); /* 100 ns steps since 1601-01-01 */
    unsigned long long ticks = ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime;
    return ((double)ticks - 116444736000000000.0) / 1e7;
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

/* Is there a file where `path` needs a directory? ("file/name", "file/") */
static int _cr_path_goes_through_file(const wchar_t *path) {
    wchar_t *part = _wcsdup(path);
    if (!part) return 0;
    int result = 0;
    size_t n = wcslen(part);
    while (n > 0) {
        /* cut the last name, then its separator */
        while (n > 0 && part[n - 1] != L'/' && part[n - 1] != L'\\') n--;
        if (n == 0) break;
        part[--n] = 0;
        DWORD attributes = GetFileAttributesW(part);
        if (attributes != INVALID_FILE_ATTRIBUTES) {
            result = !(attributes & FILE_ATTRIBUTE_DIRECTORY);
            break;
        }
    }
    free(part);
    return result;
}

/* The errno value of the failure `error` of a call about `path` */
static int _cr_errno(DWORD error, const wchar_t *path) {
    switch (error) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
    case ERROR_INVALID_NAME:
        /* Windows says this too when a part of the path is a file */
        return _cr_path_goes_through_file(path) ? ENOTDIR : ENOENT;
    case ERROR_INVALID_DRIVE:
    case ERROR_BAD_PATHNAME:
    case ERROR_BAD_NETPATH:
    case ERROR_BAD_NET_NAME:
    case ERROR_BAD_DEV_TYPE: return ENOENT;
    case ERROR_DIRECTORY: return ENOTDIR;
    case ERROR_ACCESS_DENIED:
    case ERROR_NETWORK_ACCESS_DENIED: return EACCES;
    case ERROR_SHARING_VIOLATION:
    case ERROR_LOCK_VIOLATION:
    case ERROR_CURRENT_DIRECTORY:
    case ERROR_BUSY: return EBUSY;
    case ERROR_ALREADY_EXISTS:
    case ERROR_FILE_EXISTS: return EEXIST;
    case ERROR_DIR_NOT_EMPTY: return ENOTEMPTY;
    case ERROR_WRITE_PROTECT: return EROFS;
    case ERROR_DISK_FULL:
    case ERROR_HANDLE_DISK_FULL: return ENOSPC;
    case ERROR_FILENAME_EXCED_RANGE: return ENAMETOOLONG;
    case ERROR_CANT_RESOLVE_FILENAME: return ELOOP;
    case ERROR_TOO_MANY_OPEN_FILES: return EMFILE;
    case ERROR_NOT_ENOUGH_MEMORY:
    case ERROR_OUTOFMEMORY: return ENOMEM;
    default: return EIO;
    }
}

int _CRPlatformStat(const char *path, int *isDirectory) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    DWORD attributes = GetFileAttributesW(wpath);
    int result = attributes == INVALID_FILE_ATTRIBUTES ? _cr_errno(GetLastError(), wpath) : 0;
    free(wpath);
    if (result == 0 && isDirectory) *isDirectory = (attributes & FILE_ATTRIBUTE_DIRECTORY) ? 1 : 0;
    return result;
}

/* (other things have a reparse point too: files kept in a cloud, for one) */
static int _cr_is_link(const wchar_t *wpath) {
    DWORD attributes = GetFileAttributesW(wpath);
    if (attributes == INVALID_FILE_ATTRIBUTES || !(attributes & FILE_ATTRIBUTE_REPARSE_POINT)) return 0;
    WIN32_FIND_DATAW data;
    HANDLE find = FindFirstFileW(wpath, &data);
    if (find == INVALID_HANDLE_VALUE) return 0;
    FindClose(find);
    return (data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
           (data.dwReserved0 == IO_REPARSE_TAG_SYMLINK || data.dwReserved0 == IO_REPARSE_TAG_MOUNT_POINT);
}

int _CRPlatformIsLink(const char *path) {
    wchar_t *wpath = _cr_wide(path);
    int result = wpath && _cr_is_link(wpath);
    free(wpath);
    return result;
}

int _CRPlatformMakeDirectory(const char *path) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    int result = 0;
    if (!CreateDirectoryW(wpath, NULL)) {
        result = _cr_errno(GetLastError(), wpath);
        /* the root of a drive, for one, is refused rather than reported as there already */
        if (result == EACCES) {
            DWORD attributes = GetFileAttributesW(wpath);
            if (attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY)) result = EEXIST;
        }
    }
    free(wpath);
    return result;
}

int _CRPlatformRemove(const char *path) {
    int isDirectory = 0;
    int result = _CRPlatformStat(path, &isDirectory);
    if (result != 0) return result;
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    if (!(isDirectory ? RemoveDirectoryW(wpath) : DeleteFileW(wpath))) result = _cr_errno(GetLastError(), wpath);
    free(wpath);
    return result;
}

/* Removes one file or empty directory (`attributes` its attributes); a read-only file loses that attribute first, as
   POSIX would remove it */
static int _cr_remove_one(const wchar_t *wpath, DWORD attributes) {
    BOOL directory = (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    if (directory ? RemoveDirectoryW(wpath) : DeleteFileW(wpath)) return 0;
    DWORD error = GetLastError();
    if (error == ERROR_ACCESS_DENIED && (attributes & FILE_ATTRIBUTE_READONLY) &&
        SetFileAttributesW(wpath, attributes & ~(DWORD)FILE_ATTRIBUTE_READONLY)) {
        if (directory ? RemoveDirectoryW(wpath) : DeleteFileW(wpath)) return 0;
        error = GetLastError();
        SetFileAttributesW(wpath, attributes);
    }
    return _cr_errno(error, wpath);
}

static int _cr_remove_tree(const wchar_t *wpath) {
    DWORD attributes = GetFileAttributesW(wpath);
    if (attributes == INVALID_FILE_ATTRIBUTES) return _cr_errno(GetLastError(), wpath);
    /* a symbolic link or a junction to a directory is removed itself, not what it leads to */
    if ((attributes & FILE_ATTRIBUTE_DIRECTORY) && !(attributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
        size_t length = wcslen(wpath);
        wchar_t *pattern = malloc((length + 3) * sizeof(wchar_t));
        if (!pattern) return ENOMEM;
        memcpy(pattern, wpath, length * sizeof(wchar_t));
        memcpy(pattern + length, L"/*", 3 * sizeof(wchar_t));
        WIN32_FIND_DATAW data;
        HANDLE find = FindFirstFileW(pattern, &data);
        free(pattern);
        int result = 0;
        if (find != INVALID_HANDLE_VALUE) {
            do {
                if (wcscmp(data.cFileName, L".") == 0 || wcscmp(data.cFileName, L"..") == 0) continue;
                size_t nameLength = wcslen(data.cFileName);
                wchar_t *child = malloc((length + nameLength + 2) * sizeof(wchar_t));
                if (!child) {
                    result = ENOMEM;
                    break;
                }
                memcpy(child, wpath, length * sizeof(wchar_t));
                child[length] = L'/';
                memcpy(child + length + 1, data.cFileName, (nameLength + 1) * sizeof(wchar_t));
                result = _cr_remove_tree(child);
                free(child);
            } while (result == 0 && FindNextFileW(find, &data));
            FindClose(find);
        }
        if (result != 0) return result;
    }
    return _cr_remove_one(wpath, attributes);
}

int _CRPlatformRemoveTree(const char *path) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return EINVAL;
    int result = _cr_remove_tree(wpath);
    free(wpath);
    return result;
}

FILE *_CRPlatformCreateFile(const char *path, int *error) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) {
        *error = EINVAL;
        return NULL;
    }
    HANDLE handle = CreateFileW(wpath, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_DELETE, NULL, CREATE_NEW,
                                FILE_ATTRIBUTE_NORMAL, NULL);
    FILE *fp = NULL;
    if (handle == INVALID_HANDLE_VALUE) {
        DWORD code = GetLastError();
        /* a directory there is "access denied" */
        DWORD attributes = GetFileAttributesW(wpath);
        *error = attributes != INVALID_FILE_ATTRIBUTES ? EEXIST : _cr_errno(code, wpath);
    } else {
        int fd = _open_osfhandle((intptr_t)handle, _O_WRONLY | _O_BINARY);
        fp = fd >= 0 ? _fdopen(fd, "wb") : NULL;
        if (!fp) {
            *error = EIO;
            if (fd >= 0) _close(fd);
            else CloseHandle(handle);
            DeleteFileW(wpath);
        }
    }
    free(wpath);
    return fp;
}

/* A file never takes the place of a directory, nor of a link to one: the link gets another name, and is removed (it alone,
   not what it leads to) when the file has its place. After a failure it has its name again. */
static int _cr_replace_directory_link(const wchar_t *wfrom, const wchar_t *wto) {
    size_t length = wcslen(wfrom);
    wchar_t *aside = malloc((length + 2) * sizeof(wchar_t));
    if (!aside) return ENOMEM;
    memcpy(aside, wfrom, length * sizeof(wchar_t));
    memcpy(aside + length, L"~", 2 * sizeof(wchar_t));
    int result = 0;
    if (!MoveFileExW(wto, aside, 0)) {
        result = _cr_errno(GetLastError(), wto);
    } else if (!MoveFileExW(wfrom, wto, MOVEFILE_WRITE_THROUGH)) {
        result = _cr_errno(GetLastError(), wto);
        MoveFileExW(aside, wto, 0);
    } else {
        RemoveDirectoryW(aside);
    }
    free(aside);
    return result;
}

int _CRPlatformReplaceFile(const char *from, const char *to) {
    wchar_t *wfrom = _cr_wide(from);
    wchar_t *wto = _cr_wide(to);
    int result = 0;
    if (!wfrom || !wto) {
        result = EINVAL;
    } else if (!MoveFileExW(wfrom, wto, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        DWORD error = GetLastError();
        /* a directory at `to` refuses as "access denied" */
        DWORD attributes = GetFileAttributesW(wto);
        BOOL there = attributes != INVALID_FILE_ATTRIBUTES;
        if (there && (attributes & FILE_ATTRIBUTE_DIRECTORY)) {
            result = _cr_is_link(wto) ? _cr_replace_directory_link(wfrom, wto) : EISDIR;
        } else if (there && (attributes & FILE_ATTRIBUTE_READONLY) && error == ERROR_ACCESS_DENIED &&
                   SetFileAttributesW(wto, attributes & ~(DWORD)FILE_ATTRIBUTE_READONLY)) {
            /* a read-only file is replaced, as by rename() of POSIX, and the new one is read-only too */
            if (MoveFileExW(wfrom, wto, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
                DWORD fresh = GetFileAttributesW(wto);
                if (fresh != INVALID_FILE_ATTRIBUTES) SetFileAttributesW(wto, fresh | FILE_ATTRIBUTE_READONLY);
            } else {
                result = _cr_errno(GetLastError(), wto);
                SetFileAttributesW(wto, attributes);
            }
        } else {
            result = _cr_errno(error, wto);
        }
    }
    free(wfrom);
    free(wto);
    return result;
}

int _CRPlatformSyncFile(FILE *fp) {
    if (fflush(fp) != 0) return errno ? errno : EIO;
    return _commit(_fileno(fp)) == 0 ? 0 : EIO;
}

/* The lock is a file which nobody else can open, and which is gone when it is closed */
void *_CRPlatformLockFile(const char *path, unsigned int milliseconds) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return NULL;
    ULONGLONG end = GetTickCount64() + milliseconds;
    HANDLE handle;
    for (;;) {
        handle = CreateFileW(wpath, GENERIC_WRITE, 0, NULL, OPEN_ALWAYS,
                             FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE, NULL);
        if (handle != INVALID_HANDLE_VALUE) break;
        /* (access denied: another one is just closing it) */
        DWORD error = GetLastError();
        if ((error != ERROR_SHARING_VIOLATION && error != ERROR_ACCESS_DENIED) || GetTickCount64() >= end) break;
        Sleep(5);
    }
    free(wpath);
    return handle == INVALID_HANDLE_VALUE ? NULL : handle;
}

void _CRPlatformUnlockFile(void *lock) {
    if (lock) CloseHandle(lock);
}

int _CRPlatformListDirectory(const char *path, void (*entry)(const char *name, void *context), void *context) {
    size_t length = strlen(path);
    if (length == 0) return ENOENT; /* the pattern would be that of the root */
    char *pattern = malloc(length + 3);
    if (!pattern) return ENOMEM;
    memcpy(pattern, path, length);
    memcpy(pattern + length, "/*", 3);
    wchar_t *wpattern = _cr_wide(pattern);
    free(pattern);
    if (!wpattern) return EINVAL;
    WIN32_FIND_DATAW data;
    HANDLE find = FindFirstFileW(wpattern, &data);
    if (find == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        int result = _cr_errno(error, wpattern);
        /* an empty root of a drive has not even "." and ".." */
        int isDirectory = 0;
        if (error == ERROR_FILE_NOT_FOUND && _CRPlatformStat(path, &isDirectory) == 0 && isDirectory) result = 0;
        free(wpattern);
        return result;
    }
    free(wpattern);
    do {
        if (wcscmp(data.cFileName, L".") == 0 || wcscmp(data.cFileName, L"..") == 0) continue;
        char *name = _cr_utf8_path(data.cFileName);
        if (name) entry(name, context);
        free(name);
    } while (FindNextFileW(find, &data));
    FindClose(find);
    return 0;
}

/* --- Paths --- */

char *_CRPlatformAbsolutePath(const char *path) {
    wchar_t *wpath = _cr_wide(path);
    if (!wpath) return NULL;
    for (wchar_t *p = wpath; *p; p++) {
        if (*p == L'/') *p = L'\\';
    }
    /* the long path forms "\\?\C:\..." and "\\?\UNC\server\..." name what the plain forms do */
    wchar_t *start = wpath;
    if (wcsncmp(start, L"\\\\?\\", 4) == 0) {
        if (_wcsnicmp(start + 4, L"UNC\\", 4) == 0) {
            start += 6;
            *start = L'\\';
        } else {
            start += 4;
        }
    }
    int drive = ((start[0] >= L'A' && start[0] <= L'Z') || (start[0] >= L'a' && start[0] <= L'z')) && start[1] == L':';
    char *result = NULL;
    if ((drive && start[2] == L'\\') || (start[0] == L'\\' && start[1] == L'\\')) {
        result = _cr_utf8_path(start);
    } else {
        /* relative, "\..." on the current drive, or "C:..." in the current directory of that drive */
        DWORD size = GetFullPathNameW(start, 0, NULL, NULL);
        wchar_t *full = size ? malloc((size_t)size * sizeof(wchar_t)) : NULL;
        if (full) {
            DWORD length = GetFullPathNameW(start, size, full, NULL);
            if (length > 0 && length < size) result = _cr_utf8_path(full);
        }
        free(full);
    }
    free(wpath);
    return result;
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

/* --- HTTP (WinHTTP, synchronous) --- */

static long _cr_url_error(DWORD error) {
    switch (error) {
    case ERROR_CANCELLED: return _CR_URL_ERROR_CANCELLED;
    case ERROR_WINHTTP_INVALID_URL: return _CR_URL_ERROR_BAD_URL;
    case ERROR_WINHTTP_UNRECOGNIZED_SCHEME: return _CR_URL_ERROR_UNSUPPORTED_URL;
    /* (wine passes on the errors of the socket while it reads the body) */
    case WSAETIMEDOUT:
    case ERROR_WINHTTP_TIMEOUT: return _CR_URL_ERROR_TIMED_OUT;
    case ERROR_WINHTTP_NAME_NOT_RESOLVED: return _CR_URL_ERROR_CANNOT_FIND_HOST;
    case ERROR_WINHTTP_CANNOT_CONNECT: return _CR_URL_ERROR_CANNOT_CONNECT;
    case WSAECONNRESET:
    case WSAECONNABORTED:
    case ERROR_WINHTTP_CONNECTION_ERROR: return _CR_URL_ERROR_CONNECTION_LOST;
    case ERROR_WINHTTP_REDIRECT_FAILED: return _CR_URL_ERROR_TOO_MANY_REDIRECTS;
    case ERROR_WINHTTP_INVALID_SERVER_RESPONSE: return _CR_URL_ERROR_BAD_SERVER_RESPONSE;
    case ERROR_WINHTTP_SECURE_FAILURE: return _CR_URL_ERROR_SECURE_CONNECTION;
    default: return _CR_URL_ERROR_UNKNOWN;
    }
}

/* A response header as a string, to be freed; NULL if there is none */
static wchar_t *_cr_header(HINTERNET request, DWORD query) {
    DWORD size = 0;
    WinHttpQueryHeaders(request, query, WINHTTP_HEADER_NAME_BY_INDEX, NULL, &size, WINHTTP_NO_HEADER_INDEX);
    if (GetLastError() != ERROR_INSUFFICIENT_BUFFER || size == 0) return NULL;
    wchar_t *value = calloc(1, size + sizeof(wchar_t));
    if (value
        && !WinHttpQueryHeaders(request, query, WINHTTP_HEADER_NAME_BY_INDEX, value, &size, WINHTTP_NO_HEADER_INDEX)) {
        free(value);
        return NULL;
    }
    return value;
}

struct _CRHTTPClient {
    HINTERNET session; /* has the cookies */
    int cookies;
};

_CRHTTPClient *_CRPlatformHTTPOpen(int cookies) {
    _CRHTTPClient *client = calloc(1, sizeof(*client));
    if (!client) return NULL;
    client->cookies = cookies;
    client->session = WinHttpOpen(L"ApeKitten-NSURLSession/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                                  WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!client->session) {
        free(client);
        return NULL;
    }
    return client;
}

void _CRPlatformHTTPClose(_CRHTTPClient *client) {
    if (!client) return;
    WinHttpCloseHandle(client->session);
    free(client);
}

/* Adds the "Name: value" lines to the request, instead of what WinHTTP has for the same name */
static BOOL _cr_add_headers(HINTERNET request, const char *lines) {
    wchar_t *all = _cr_wide(lines ? lines : "");
    if (!all) return FALSE;
    BOOL added = TRUE;
    for (wchar_t *line = all; *line && added;) {
        wchar_t *end = line + wcscspn(line, L"\r\n");
        wchar_t *next = end + wcsspn(end, L"\r\n");
        *end = 0;
        const wchar_t *colon = wcschr(line, L':');
        /* (to replace a header with an empty one is to remove it) */
        BOOL empty = colon && colon[1 + wcsspn(colon + 1, L" \t")] == 0;
        added = WinHttpAddRequestHeaders(request, line, (DWORD)-1,
                                         WINHTTP_ADDREQ_FLAG_ADD | (empty ? 0 : WINHTTP_ADDREQ_FLAG_REPLACE));
        line = next;
    }
    free(all);
    return added;
}

long _CRPlatformHTTPSend(_CRHTTPClient *client, const _CRHTTPRequest *ask, int (*cancelled)(void *context),
                         void *context, _CRHTTPResponse *response) {
    memset(response, 0, sizeof(*response));
    long error = 0;
    HINTERNET connection = NULL, request = NULL;
    unsigned char *body = NULL;
    size_t used = 0, capacity = 0;
    wchar_t *host = NULL, *object = NULL, *headers = NULL, *contentLength = NULL, *method = NULL;

    if (ask->bodyLength > 0xffffffffu) return _CR_URL_ERROR_TOO_LARGE;
    wchar_t *wurl = _cr_wide(ask->url);
    if (!wurl) return _CR_URL_ERROR_BAD_URL;
    URL_COMPONENTS parts;
    memset(&parts, 0, sizeof(parts));
    parts.dwStructSize = sizeof(parts);
    parts.dwHostNameLength = (DWORD)-1;
    parts.dwUrlPathLength = (DWORD)-1;
    parts.dwExtraInfoLength = (DWORD)-1;
    if (!WinHttpCrackUrl(wurl, 0, 0, &parts) || parts.dwHostNameLength == 0) {
        error = _CR_URL_ERROR_BAD_URL;
        goto done;
    }

    host = calloc((size_t)parts.dwHostNameLength + 1, sizeof(wchar_t));
    /* the path and the query, which follow the host; "/" without a path. The fragment stays here. (Not from `parts`:
       wine loses a query which has no path before it.) */
    const wchar_t *from = wcsstr(wurl, L"://");
    from = from ? from + 3 + wcscspn(from + 3, L"/?#") : L"";
    size_t tail = wcscspn(from, L"#");
    object = calloc(tail + 2, sizeof(wchar_t));
    method = _cr_wide(ask->method);
    if (!host || !object || !method) {
        error = _CR_URL_ERROR_UNKNOWN;
        goto done;
    }
    memcpy(host, parts.lpszHostName, parts.dwHostNameLength * sizeof(wchar_t));
    size_t slash = from[0] == L'/' ? 0 : 1;
    if (slash) object[0] = L'/';
    memcpy(object + slash, from, tail * sizeof(wchar_t));

    connection = WinHttpConnect(client->session, host, parts.nPort, 0);
    if (!connection) goto failed;
    request = WinHttpOpenRequest(connection, method, object, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                                 parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
    if (!request) goto failed;
    /* resolve, connect, send, receive: each of them for one wait, not for the whole transfer. Connecting is left to the
       limit of TCP (0, about 21 s) unless the timeout is shorter: with a limit of its own wine reports a refused
       connection only when that is over. */
    int milliseconds = ask->timeout > 0.001 ? (int)(ask->timeout * 1000) : 1;
    WinHttpSetTimeouts(request, milliseconds, milliseconds < 21000 ? milliseconds : 0, milliseconds, milliseconds);
    /* the whole head of the answer has a limit of its own (90 s) */
    DWORD headLimit = (DWORD)milliseconds;
    WinHttpSetOption(request, WINHTTP_OPTION_RECEIVE_RESPONSE_TIMEOUT, &headLimit, sizeof(headLimit));
    DWORD disabled = WINHTTP_DISABLE_REDIRECTS | (client->cookies ? 0 : WINHTTP_DISABLE_COOKIES);
    if (!WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled))) goto failed;
    if (!_cr_add_headers(request, ask->headers)) goto failed;
    DWORD length = (DWORD)ask->bodyLength;
    if (!WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                            length ? (void *)ask->body : WINHTTP_NO_REQUEST_DATA, length, length, 0)
        || !WinHttpReceiveResponse(request, NULL)) {
        goto failed;
    }
    DWORD status = 0, statusSize = sizeof(status);
    if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &status, &statusSize, WINHTTP_NO_HEADER_INDEX)) {
        goto failed;
    }

    for (;;) {
        if (cancelled(context)) {
            error = _CR_URL_ERROR_CANCELLED;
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
                error = _CR_URL_ERROR_UNKNOWN;
                goto done;
            }
            body = next;
            capacity = grown;
        }
        DWORD read = 0;
        if (!WinHttpReadData(request, body + used, available, &read)) goto failed;
        used += read;
    }
    /* a connection which is closed too early ends the data without an error */
    contentLength = _cr_header(request, WINHTTP_QUERY_CONTENT_LENGTH);
    if (contentLength && status != 204 && status != 304 && wcscmp(method, L"HEAD") != 0
        && used < _wcstoui64(contentLength, NULL, 10)) {
        error = _CR_URL_ERROR_CONNECTION_LOST;
        goto done;
    }
    headers = _cr_header(request, WINHTTP_QUERY_RAW_HEADERS_CRLF);
    if (headers) {
        int n = WideCharToMultiByte(CP_UTF8, 0, headers, -1, NULL, 0, NULL, NULL);
        response->headers = n > 0 ? malloc((size_t)n) : NULL;
        if (response->headers) WideCharToMultiByte(CP_UTF8, 0, headers, -1, response->headers, n, NULL, NULL);
    }
    response->status = (long)status;
    response->body = body;
    response->length = used;
    body = NULL;
    goto done;

failed:
    error = _cr_url_error(GetLastError());
done:
    free(body);
    free(host);
    free(object);
    free(headers);
    free(contentLength);
    free(method);
    free(wurl);
    if (request) WinHttpCloseHandle(request);
    if (connection) WinHttpCloseHandle(connection);
    return error;
}

#else
typedef int _CRPlatformWin32Unused; /* an empty translation unit is not C */
#endif
