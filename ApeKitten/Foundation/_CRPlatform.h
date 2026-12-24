/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRPlatform.h: what Foundation needs from the operating system. posix/_CRPlatformPosix.c (POSIX, GLib and libcurl)
 * and win32/_CRPlatformWin32.c (Win32 and WinHTTP) implement it; each file is empty on the other system, so a build
 * system may compile both. All strings are UTF-8 and all paths use '/' (which Windows accepts).
 */

#ifndef APEKITTEN_FOUNDATION_CRPLATFORM_H
#define APEKITTEN_FOUNDATION_CRPLATFORM_H

#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

/* --- Numbers as text ---
   strtod, vsnprintf and snprintf with the number format of the locale "C" (a decimal point), whatever locale the program
   has set: Foundation reads and writes numbers so on macOS. They leave the locale of the program alone, and any thread
   may call them at any time. */

extern double _CRPlatformStrtod(const char *text, char **end);
extern int _CRPlatformVsnprintf(char *buffer, size_t size, const char *format, va_list ap);
extern int _CRPlatformSnprintf(char *buffer, size_t size, const char *format, ...) __attribute__((format(printf, 3, 4)));
/* For one long double (%Lf and the like): on Windows the one of this compiler (80 bits) is not the one of the C library
   (64 bits) */
extern int _CRPlatformVsnprintfLongDouble(char *buffer, size_t size, const char *format, va_list ap);

/* _CRPlatformStrtod for the numbers which NSString, NSScanner and NSNumberFormatter read: decimal ones only. strtod also
   takes "inf", "nan" and hexadecimal numbers: here the first two are no numbers, and "0x10" is a 0 before an "x". */
static inline double _CRDecimalNumber(const char *text, char **end) {
    const char *p = text;
    while (*p == ' ' || (*p >= '\t' && *p <= '\r')) p++;
    int negative = *p == '-';
    if (*p == '-' || *p == '+') p++;
    if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) {
        if (end) *end = (char *)p + 1;
        return negative ? -0.0 : 0.0;
    }
    if (*p != '.' && (*p < '0' || *p > '9')) {
        if (end) *end = (char *)text;
        return 0.0;
    }
    return _CRPlatformStrtod(text, end);
}

/* --- Code pages ---
   Text in one of the system's encodings, by its number on Windows: 932 (Shift-JIS), 1250 to 1254, 28592 (ISO Latin-2).
   The result is to be freed, its length is in *length; NULL when the conversion failed. The systems differ in what they
   do with bytes and characters which the encoding does not have: the caller has to look at the result. */

extern uint16_t *_CRPlatformFromCodePage(int codePage, const void *bytes, size_t count, size_t *length);
extern char *_CRPlatformToCodePage(int codePage, const uint16_t *units, size_t count, size_t *length);

/* --- Time --- */

/* The wall clock: seconds since 1970-01-01 00:00:00 UTC, with the fraction (NSDate) */
extern double _CRPlatformUnixTime(void);

/* --- Timers of the main loop --- */

/* Called on the main thread every `milliseconds`; a zero return ends the timer */
typedef int (*_CRPlatformTimerCallback)(void *context);
/* The identifier of the new timer (not 0), or 0 when it could not be made */
extern unsigned long _CRPlatformTimerStart(unsigned int milliseconds, _CRPlatformTimerCallback callback, void *context);
/* May be called from the callback of the timer itself */
extern void _CRPlatformTimerStop(unsigned long timer);

/* --- Files ---
   The functions which return int return 0, or the errno value of the failure. */

extern FILE *_CRPlatformFopen(const char *path, const char *mode);
extern int _CRPlatformStat(const char *path, int *isDirectory);
/* One directory; EEXIST when there is one already */
extern int _CRPlatformMakeDirectory(const char *path);
/* A file or an empty directory */
extern int _CRPlatformRemove(const char *path);
/* A file, or a directory and all it holds. A symbolic link (a junction on Windows) is removed itself, never what it
   leads to. Stops at the first failure. */
extern int _CRPlatformRemoveTree(const char *path);
/* Is there a symbolic link (a junction too on Windows) at `path` itself? */
extern int _CRPlatformIsLink(const char *path);
/* A new file, opened to write ("wb"); EEXIST when there is something at `path` already. NULL with the errno value in
   *error when it cannot be made. */
extern FILE *_CRPlatformCreateFile(const char *path, int *error);
/* The file `from` takes the place of `to` in one step (both are in one directory): a file at `to` is replaced; on POSIX
   `from` gets the permissions of the file it replaces, on Windows its read-only attribute. A symbolic link at `to` is
   replaced itself; what it leads to stays, and has no say in the permissions. (On Windows one which leads to a directory
   is moved out of the way first: that is not one step.) */
extern int _CRPlatformReplaceFile(const char *from, const char *to);
/* What was written to the file is on the disk, not only in the memory of the system, when this returns */
extern int _CRPlatformSyncFile(FILE *fp);
/* Keeps other processes (and other callers in this one) which use the same `path` out until _CRPlatformUnlockFile. The
   file is made for the lock and holds nothing. NULL when it cannot be made, or somebody else has it for longer than
   `milliseconds`. A lock ends with its process, however that ends. */
extern void *_CRPlatformLockFile(const char *path, unsigned int milliseconds);
extern void _CRPlatformUnlockFile(void *lock);
/* Calls `entry` for every name in the directory, "." and ".." left out */
extern int _CRPlatformListDirectory(const char *path, void (*entry)(const char *name, void *context), void *context);

/* --- Paths --- */

/* Does `c` separate the parts of a path? Windows accepts '\' too. */
static inline int _cr_is_path_separator(char c) {
#ifdef _WIN32
    return c == '/' || c == '\\';
#else
    return c == '/';
#endif
}

/* `path` (not empty) as an absolute path with '/' separators, to be freed; NULL if it cannot be told. A relative path is
   resolved against the current directory, "." and ".." taken out; an absolute one keeps them. A trailing separator
   stays. On Windows the result is "X:/..." or "//server/share...". */
extern char *_CRPlatformAbsolutePath(const char *path);

/* --- Places --- */

/* The full path of the running program, to be freed; NULL if not known */
extern char *_CRPlatformExecutablePath(void);
/* Where per user configuration goes, to be freed */
extern char *_CRPlatformConfigDirectory(void);
/* What separates the directories of a path list in an environment variable */
extern char _CRPlatformPathListSeparator(void);

/* --- HTTP --- */

/* What the server answered. The pointers are to be freed. */
typedef struct {
    unsigned char *body; /* NULL when empty */
    size_t length;
    long status;
    char *headers; /* the lines "Name: value\r\n" of the answer, UTF-8 */
} _CRHTTPResponse;

/* What to ask. The caller has checked the method and the headers. */
typedef struct {
    const char *url;     /* http or https */
    const char *method;
    const char *headers; /* lines "Name: value\r\n", each name once; without Content-Length */
    const void *body;    /* sent when it is not empty; without one every method but GET and HEAD says it has length 0 */
    size_t bodyLength;
    double timeout; /* it gives up when nothing comes or goes for so many seconds (more than 0, at most 1000000) */
} _CRHTTPRequest;

/* The connections and the cookies of requests which follow each other (redirects). One thread at a time. */
typedef struct _CRHTTPClient _CRHTTPClient;

/* The errors, with the values of NSURLError (NSURLSession.h) */
enum {
    _CR_URL_ERROR_UNKNOWN = -1,
    _CR_URL_ERROR_CANCELLED = -999,
    _CR_URL_ERROR_BAD_URL = -1000,
    _CR_URL_ERROR_TIMED_OUT = -1001,
    _CR_URL_ERROR_UNSUPPORTED_URL = -1002,
    _CR_URL_ERROR_CANNOT_FIND_HOST = -1003,
    _CR_URL_ERROR_CANNOT_CONNECT = -1004,
    _CR_URL_ERROR_CONNECTION_LOST = -1005,
    _CR_URL_ERROR_TOO_MANY_REDIRECTS = -1007,
    _CR_URL_ERROR_BAD_SERVER_RESPONSE = -1011,
    _CR_URL_ERROR_TOO_LARGE = -1103,
    _CR_URL_ERROR_SECURE_CONNECTION = -1200,
    _CR_URL_ERROR_UNTRUSTED_CERTIFICATE = -1202,
};

/* `cookies`: 0 to neither keep nor send cookies. NULL when it could not be made. */
extern _CRHTTPClient *_CRPlatformHTTPOpen(int cookies);
extern void _CRPlatformHTTPClose(_CRHTTPClient *client);
/* Sends one request and reads the answer; a redirect is an answer as any other, it is not followed. Blocks, call it
   from a thread of its own; `cancelled` is asked while the transfer runs. Returns 0 and the answer in *response,
   whatever its status, or one of the errors above (*response is then empty). */
extern long _CRPlatformHTTPSend(_CRHTTPClient *client, const _CRHTTPRequest *request, int (*cancelled)(void *context),
                                void *context, _CRHTTPResponse *response);

#endif /* APEKITTEN_FOUNDATION_CRPLATFORM_H */
