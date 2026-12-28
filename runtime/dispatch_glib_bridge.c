/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef _WIN32 /* Windows: dispatch_win32_bridge.c */

#include <fcntl.h>
#include <glib-unix.h>
#include <stdint.h>
#include <unistd.h>

/*
 * Bridges swift-corelibs-libdispatch's main queue to GLib/GTK3's GMainLoop.
 * Watches the libdispatch main-queue eventfd via g_unix_fd_add (unbuffered),
 * clears the eventfd counter, and drains queued main-thread blocks.
 */
extern int _dispatch_get_main_queue_handle_4CF(void);
extern void _dispatch_main_queue_callback_4CF(void *msg);

extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *token);

/* The threads of libdispatch have no pool, and it asks for one through these: what a block on a queue autoreleases goes
   when the thread has done its work, as with AppKit, not when the thread ends */
extern void *(*_dispatch_begin_NSAutoReleasePool)(void);
extern void (*_dispatch_end_NSAutoReleasePool)(void *);

__attribute__((constructor)) static void _cr_dispatch_give_pools(void) {
    _dispatch_begin_NSAutoReleasePool = objc_autoreleasePoolPush;
    _dispatch_end_NSAutoReleasePool = objc_autoreleasePoolPop;
}

static int g_bridgeInstalled = 0;

static gboolean _cr_dispatch_main_queue_fd_cb(gint fd, GIOCondition condition, gpointer data) {
    (void)condition;
    (void)data;
    uint64_t val = 0;
    while (read(fd, &val, sizeof(val)) > 0) {
        /* drain eventfd counter */
    }
    void *pool = objc_autoreleasePoolPush();
    _dispatch_main_queue_callback_4CF(NULL);
    objc_autoreleasePoolPop(pool);
    return G_SOURCE_CONTINUE;
}

void _CRDispatchBridgeInstall(void) {
    if (g_bridgeInstalled) {
        return;
    }
    int fd = _dispatch_get_main_queue_handle_4CF();
    if (fd >= 0) {
        int flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0 && !(flags & O_NONBLOCK)) {
            fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        }
        g_unix_fd_add(fd, G_IO_IN | G_IO_PRI, _cr_dispatch_main_queue_fd_cb, NULL);
        g_bridgeInstalled = 1;
    }
}

#else
typedef int _CRDispatchGlibBridgeUnused; /* an empty translation unit is not C */
#endif
