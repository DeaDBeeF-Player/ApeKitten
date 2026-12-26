/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The main loop of the tests, until nothing is left to do (quiet_pump.h) */

#include "quiet_pump.h"
#include <windows.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>

/* Nothing has come for so long after the rest is done: messages of the window system, which answers from its own
   process */
#define QUIET_MS 10

/* --- The timers of the program: its calls of SetTimer and KillTimer come here --- */

typedef struct {
    HWND window;
    UINT_PTR id;
    DWORD period;
    ULONGLONG due;
} KnownTimer;

static KnownTimer g_known[256];
static int g_known_count;
static int g_overflow; /* more timers than there is room for: no pump ends early any more */
static DWORD g_thread;

static UINT_PTR(WINAPI *g_set_timer)(HWND, UINT_PTR, UINT, TIMERPROC);
static WINBOOL(WINAPI *g_kill_timer)(HWND, UINT_PTR);

static void forget(HWND window, UINT_PTR id) {
    for (int i = 0; i < g_known_count; i++) {
        if (g_known[i].window == window && g_known[i].id == id) {
            g_known[i] = g_known[--g_known_count];
            return;
        }
    }
}

static UINT_PTR WINAPI known_set_timer(HWND window, UINT_PTR id, UINT milliseconds, TIMERPROC callback) {
    UINT_PTR result = g_set_timer(window, id, milliseconds, callback);
    if (!result || GetCurrentThreadId() != g_thread) return result;
    if (!window) id = result;
    forget(window, id);
    if (g_known_count == (int)(sizeof(g_known) / sizeof(g_known[0]))) {
        g_overflow = 1;
        return result;
    }
    DWORD period = milliseconds < USER_TIMER_MINIMUM ? USER_TIMER_MINIMUM : milliseconds;
    KnownTimer timer = { window, id, period, GetTickCount64() + period };
    g_known[g_known_count++] = timer;
    return result;
}

static WINBOOL WINAPI known_kill_timer(HWND window, UINT_PTR id) {
    if (GetCurrentThreadId() == g_thread) forget(window, id);
    return g_kill_timer(window, id);
}

/* The program calls these two through its table of imported functions */
extern void *__imp_SetTimer, *__imp_KillTimer;

static void replace(void **entry, void *function, void **before) {
    DWORD protection;
    if (!VirtualProtect(entry, sizeof(*entry), PAGE_READWRITE, &protection)) {
        fprintf(stderr, "the timers of the program cannot be watched\n");
        exit(2);
    }
    *before = *entry;
    *entry = function;
    VirtualProtect(entry, sizeof(*entry), protection, &protection);
}

void cr_test_watch_timers(void) {
    if (g_thread) return;
    g_thread = GetCurrentThreadId();
    replace(&__imp_SetTimer, (void *)known_set_timer, (void **)&g_set_timer);
    replace(&__imp_KillTimer, (void *)known_kill_timer, (void **)&g_kill_timer);
}

/* Does a timer fire until `end`? */
static int timer_is_due(ULONGLONG now, ULONGLONG end) {
    if (!g_thread || g_overflow) return 1;
    for (int i = 0; i < g_known_count; i++) {
        KnownTimer *t = &g_known[i];
        if (t->window && !IsWindow(t->window)) {
            *t = g_known[--g_known_count];
            i--;
            continue;
        }
        /* (it has fired, and fires again) */
        if (t->due < now) t->due += (now - t->due + t->period - 1) / t->period * t->period;
        if (t->due <= end) return 1;
    }
    return 0;
}

/* --- The pump --- */

/* Blocks put at the end of the main queue, and how many of them have run: what was in the queue before has run too */
static int g_marks, g_marks_run;

static void mark(void *unused) {
    (void)unused;
    g_marks_run++;
}

void cr_test_pump_until_quiet(unsigned int most) {
    ULONGLONG end = GetTickCount64() + most, last = 0;
    g_marks++;
    dispatch_async_f(dispatch_get_main_queue(), NULL, mark);
    DWORD woken = WAIT_OBJECT_0;
    for (;;) {
        _CRPlatformPumpMainLoop(0);
        ULONGLONG now = GetTickCount64();
        if (woken != WAIT_TIMEOUT) last = now;
        if (now >= end) return;
        DWORD wait = (DWORD)(end - now);
        /* (a timer which is due just after the end counts too: the clocks are not that exact) */
        if (g_marks_run == g_marks && !timer_is_due(now, end + QUIET_MS)) {
            DWORD quiet = (DWORD)(now - last);
            if (quiet >= QUIET_MS) return;
            if (wait > QUIET_MS - quiet) wait = QUIET_MS - quiet;
        }
        woken = MsgWaitForMultipleObjects(0, NULL, FALSE, wait, QS_ALLINPUT);
    }
}
