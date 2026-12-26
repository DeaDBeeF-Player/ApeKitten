/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The main loop of the tests, until nothing is left to do (gtk_quiet_pump.h) */

#include "gtk_quiet_pump.h"
#include <gtk/gtk.h>
#ifdef GDK_WINDOWING_X11
#if CR_GTK == 3
#include <gdk/gdkx.h>
#else
#include <gdk/x11/gdkx.h>
#endif
#endif

/* Nothing has come for so long */
#define QUIET_US 10000

/* Does a source of the main loop become ready within `microseconds`? */
static gboolean timer_is_due(gint64 microseconds) {
    GMainContext *context = g_main_context_default();
    if (!g_main_context_acquire(context)) return TRUE;
    gint priority = 0, timeout = 0;
    GPollFD polled[1];
    gboolean due = g_main_context_prepare(context, &priority);
    if (!due) {
        g_main_context_query(context, priority, &timeout, polled, 0);
        due = timeout >= 0 && (gint64)timeout * 1000 <= microseconds;
    }
    g_main_context_release(context);
    return due;
}

/* Does nobody but the X server answer what the windows ask for? A window manager is a process which answers in its own
   time, and so is a Wayland compositor. `make test` runs on displays without one. */
static gboolean display_is_ours(void) {
    static int ours = -1;
    if (ours < 0) {
        GdkDisplay *display = gdk_display_get_default();
        if (!display) return TRUE; /* (no window yet) */
        ours = FALSE;
#ifdef GDK_WINDOWING_X11
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#if CR_GTK == 3
        GdkScreen *screen = gdk_display_get_default_screen(display);
#else
        GdkX11Screen *screen = GDK_IS_X11_DISPLAY(display) ? gdk_x11_display_get_screen(display) : NULL;
#endif
        if (GDK_IS_X11_DISPLAY(display)) ours = g_strcmp0(gdk_x11_screen_get_window_manager_name(screen), "unknown") == 0;
#pragma clang diagnostic pop
#endif
    }
    return ours;
}

void cr_test_pump_steps_until_quiet(int steps, int microseconds) {
    if (!display_is_ours()) {
        cr_test_pump_steps(steps, microseconds);
        return;
    }
    int quiet = 0;
    for (int i = 0; i < steps; i++) {
        while (g_main_context_pending(NULL)) {
            g_main_context_iteration(NULL, FALSE);
            quiet = 0;
        }
        /* (the steps take a little longer than their sleep: a timer which is due just after them counts, too) */
        gint64 rest = (gint64)(steps - i) * microseconds;
        if (quiet >= QUIET_US && !timer_is_due(rest + rest / 4 + QUIET_US)) {
            GdkDisplay *display = gdk_display_get_default();
            if (display) gdk_display_sync(display);
            if (!g_main_context_pending(NULL)) return;
            quiet = 0;
        }
        g_usleep((gulong)microseconds);
        quiet += microseconds;
    }
}

void cr_test_pump_steps(int steps, int microseconds) {
    for (int i = 0; i < steps; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep((gulong)microseconds);
    }
}
