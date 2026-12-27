/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRAnimation.m: the clock of the animations (backend/_crb_animation.h) for Windows.
 *
 * DwmFlush returns when the compositor has shown the next picture of the desktop, so it follows the screen, whatever its
 * rate is. It blocks, so it is called by a thread of its own, which then posts one message to the thread of the windows; the
 * next one is posted only after that was handled. (SetTimer is no clock for this: it goes in steps of 10 to 16 ms, and its
 * message comes only when no other one waits, also after those which paint.) Where DwmFlush fails or does not wait, the
 * thread sleeps.
 */

#import "_cr_win32_ui.h"
#import "../backend/_crb_animation.h"
#import <QuartzCore/QuartzCore.h>
#include <dwmapi.h>

#define CR_WM_FRAME (WM_APP + 1)
#define CR_FRAME_MS 16
#define CR_SHORTEST_FRAME_MS 3 /* (a screen with 240 pictures in a second has 4) */

typedef struct _CRFrames {
    struct _CRFrames *next;
    void *data;
    BOOL stopped; /* while the list is walked */
} _CRFrames;

static _CRFrames *g_frames;
static BOOL g_walking;
static HWND g_frameWindow;
static HANDLE g_wanted;  /* an event, set as long as somebody waits for frames */
static LONG g_posted;    /* a message is on its way */

static DWORD WINAPI _cr_frame_thread(LPVOID argument) {
    (void)argument;
    ULONGLONG last = 0;
    for (;;) {
        WaitForSingleObject(g_wanted, INFINITE);
        BOOL waited = SUCCEEDED(DwmFlush());
        ULONGLONG now = GetTickCount64();
        if (!waited || now - last < CR_SHORTEST_FRAME_MS) Sleep(CR_FRAME_MS);
        last = GetTickCount64();
        if (InterlockedExchange(&g_posted, 1) == 0 && !PostMessageW(g_frameWindow, CR_WM_FRAME, 0, 0)) {
            InterlockedExchange(&g_posted, 0);
        }
    }
    return 0;
}

static void _cr_free_stopped(void) {
    for (_CRFrames **link = &g_frames; *link;) {
        _CRFrames *frames = *link;
        if (frames->stopped) {
            *link = frames->next;
            free(frames);
        } else {
            link = &frames->next;
        }
    }
    if (!g_frames && g_wanted) ResetEvent(g_wanted);
}

static LRESULT CALLBACK _cr_frame_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message != CR_WM_FRAME) return DefWindowProcW(hwnd, message, wparam, lparam);
    InterlockedExchange(&g_posted, 0);
    if (g_walking) return 0; /* (a loop inside of one of the calls) */
    g_walking = YES;
    double time = CACurrentMediaTime();
    @autoreleasepool {
        for (_CRFrames *frames = g_frames; frames; frames = frames->next) {
            if (!frames->stopped) _CRAnimationFrame(frames->data, time);
        }
    }
    g_walking = NO;
    _cr_free_stopped();
    return 0;
}

static void _cr_start_thread(void) {
    if (g_frameWindow) return;
    WNDCLASSW cls;
    memset(&cls, 0, sizeof(cls));
    cls.lpfnWndProc = _cr_frame_proc;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.lpszClassName = L"ApeKittenFrames";
    RegisterClassW(&cls);
    g_frameWindow = CreateWindowExW(0, cls.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, cls.hInstance, NULL);
    g_wanted = CreateEventW(NULL, TRUE, FALSE, NULL);
    HANDLE thread = CreateThread(NULL, 0, _cr_frame_thread, NULL, 0, NULL);
    if (thread) CloseHandle(thread);
}

/* (the compositor has one clock for all windows) */
void *_crb_frames_start(CRWindowPeer window, void *data) {
    (void)window;
    _cr_start_thread();
    _CRFrames *frames = calloc(1, sizeof(*frames));
    if (!frames) abort();
    frames->data = data;
    frames->next = g_frames;
    g_frames = frames;
    SetEvent(g_wanted);
    return frames;
}

/* "Animation effects" in the accessibility settings */
BOOL _crb_animations_wanted(void) {
    WINBOOL wanted = TRUE;
    return !SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &wanted, 0) || wanted;
}

void _crb_frames_stop(void *handle) {
    ((_CRFrames *)handle)->stopped = YES;
    if (!g_walking) _cr_free_stopped();
}
