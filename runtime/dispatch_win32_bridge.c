/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Bridges libdispatch's main queue to the Win32 message loop of the thread which installs the bridge.
 *
 * libdispatch signals an event when the main queue has work. A thread pool wait turns that into a message to a
 * message-only window, and the window procedure drains the queue. Every message loop delivers it, also the modal
 * ones of Windows (menus, moving and sizing a window, dialogs).
 */

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

extern HANDLE _dispatch_get_main_queue_handle_4CF(void);
extern void _dispatch_main_queue_callback_4CF(void *msg);

extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *token);

/* The threads of libdispatch have no pool, and it asks for one through these: what a block on a queue autoreleases goes
   when the thread has done its work, as with AppKit (at the end of such a thread nothing can be released any more,
   objc_runtime.c) */
extern __declspec(dllimport) void *(*_dispatch_begin_NSAutoReleasePool)(void);
extern __declspec(dllimport) void (*_dispatch_end_NSAutoReleasePool)(void *);

__attribute__((constructor)) static void _cr_dispatch_give_pools(void) {
    _dispatch_begin_NSAutoReleasePool = objc_autoreleasePoolPush;
    _dispatch_end_NSAutoReleasePool = objc_autoreleasePoolPop;
}

#define CR_WM_MAIN_QUEUE (WM_APP + 1)

static HWND g_window;

/* Set by who translates the keys itself (AppKit's backend); NULL: TranslateMessage */
void (*_CRPlatformTranslateMessage)(const MSG *message);

static LRESULT CALLBACK _cr_bridge_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == CR_WM_MAIN_QUEUE) {
        void *pool = objc_autoreleasePoolPush();
        _dispatch_main_queue_callback_4CF(NULL);
        objc_autoreleasePoolPop(pool);
        return 0;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

static void CALLBACK _cr_main_queue_signalled(PVOID context, BOOLEAN timedOut) {
    (void)context;
    (void)timedOut;
    PostMessageW(g_window, CR_WM_MAIN_QUEUE, 0, 0);
}

void _CRDispatchBridgeInstall(void) {
    if (g_window) {
        return;
    }
    HANDLE event = _dispatch_get_main_queue_handle_4CF();
    if (!event) {
        return;
    }
    WNDCLASSW cls = { 0 };
    cls.lpfnWndProc = _cr_bridge_proc;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.lpszClassName = L"ApeKittenMainQueue";
    RegisterClassW(&cls);
    g_window = CreateWindowExW(0, cls.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, cls.hInstance, NULL);
    if (!g_window) {
        return;
    }
    HANDLE wait;
    RegisterWaitForSingleObject(&wait, event, _cr_main_queue_signalled, NULL, INFINITE, WT_EXECUTEDEFAULT);
    /* what was queued before the wait was registered */
    PostMessageW(g_window, CR_WM_MAIN_QUEUE, 0, 0);
}

/* Handles the messages which arrive within `milliseconds` (the main queue and the timers among them) */
void _CRPlatformPumpMainLoop(unsigned int milliseconds) {
    DWORD start = GetTickCount();
    for (;;) {
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (_CRPlatformTranslateMessage) _CRPlatformTranslateMessage(&msg);
            else TranslateMessage(&msg);
            void *pool = objc_autoreleasePoolPush();
            DispatchMessageW(&msg);
            objc_autoreleasePoolPop(pool);
        }
        DWORD elapsed = GetTickCount() - start;
        if (elapsed >= milliseconds) {
            break;
        }
        MsgWaitForMultipleObjects(0, NULL, FALSE, milliseconds - elapsed, QS_ALLINPUT);
    }
}

#else
typedef int _CRDispatchWin32BridgeUnused; /* an empty translation unit is not C */
#endif
