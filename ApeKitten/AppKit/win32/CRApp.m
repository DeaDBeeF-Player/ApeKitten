/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The application on Windows (backend/_crb_app.h): the message loop of -run, what waits for the loop to be idle, the
 * main queue of libdispatch (runtime/dispatch_win32_bridge.c) and the console's Ctrl+C.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_app.h"
#include <commctrl.h>
#include <objbase.h>
#include <stdlib.h>

extern void _CRDispatchBridgeInstall(void);

#define CR_WM_TERMINATE (WM_APP + 32)
#define CR_TIMER_IDLE 1

static HWND g_appWindow; /* message only */
static BOOL g_running, g_stop;
static NSMutableArray *g_idleBlocks;
static BOOL g_themePending;
static int g_signalUsers;

WCHAR *_cr_win32_wstring(NSString *string) {
    if (!string) return NULL;
    const char *utf8 = string.UTF8String ?: "";
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
    WCHAR *out = calloc((size_t)(n > 0 ? n : 1), sizeof(WCHAR));
    if (out && n > 0) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out, n);
    return out;
}

static LRESULT CALLBACK _cr_app_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_TIMER && wparam == CR_TIMER_IDLE) {
        KillTimer(hwnd, CR_TIMER_IDLE);
        NSArray *blocks = [g_idleBlocks copy];
        [g_idleBlocks removeAllObjects];
        for (void (^block)(void) in blocks) block();
        return 0;
    }
    if (message == CR_WM_TERMINATE) {
        /* a second Ctrl+C while the program is ending, or waits for an answer: end it at once */
        if (!_CRApplicationTerminateSignal()) ExitProcess(130);
        return 0;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

/* --- Ctrl+C, Ctrl+Break and the closing of the console, while a loop runs which handles them --- */

static WINBOOL WINAPI _cr_console_handler(DWORD type) {
    if (type != CTRL_C_EVENT && type != CTRL_BREAK_EVENT && type != CTRL_CLOSE_EVENT) return FALSE;
    return g_appWindow && PostMessageW(g_appWindow, CR_WM_TERMINATE, 0, 0);
}

void _cr_win32_signals_retain(void) {
    if (g_signalUsers++ == 0) SetConsoleCtrlHandler(_cr_console_handler, TRUE);
}

void _cr_win32_signals_release(void) {
    if (g_signalUsers > 0 && --g_signalUsers == 0) SetConsoleCtrlHandler(_cr_console_handler, FALSE);
}

/* --- The application --- */

BOOL _crb_app_init(void) {
    if (!g_appWindow) {
        CR_ACTCTX_SCOPE;
        CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
        INITCOMMONCONTROLSEX controls = { sizeof(controls), ICC_STANDARD_CLASSES | ICC_WIN95_CLASSES };
        InitCommonControlsEx(&controls);
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = _cr_app_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = L"ApeKittenApp";
        RegisterClassW(&cls);
        g_appWindow = CreateWindowExW(0, cls.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, cls.hInstance,
                                      NULL);
        g_idleBlocks = [NSMutableArray array];
    }
    _CRDispatchBridgeInstall();
    return g_appWindow != NULL;
}

/* A timer's message comes only when the queue holds nothing else, so the events before have been handled */
void _crb_app_perform_when_idle(void (^block)(void)) {
    if (!g_appWindow) return;
    [g_idleBlocks addObject:[block copy]];
    SetTimer(g_appWindow, CR_TIMER_IDLE, 0, NULL);
}

void _cr_win32_theme_changed_soon(void) {
    if (g_themePending || !g_appWindow) return;
    g_themePending = YES;
    _crb_app_perform_when_idle(^{
        g_themePending = NO;
        _CRWin32ThemeChanged();
    });
}

/* Handles the next message, waiting for it; NO after WM_QUIT, which is left in the queue */
static BOOL _cr_app_handle_message(void) {
    @autoreleasepool {
        MSG msg;
        WINBOOL r = GetMessageW(&msg, NULL, 0, 0);
        if (r == 0) {
            PostQuitMessage((int)msg.wParam);
            return NO;
        }
        if (r == -1) return NO;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return YES;
}

void _crb_app_run(void) {
    g_running = YES;
    g_stop = NO;
    _cr_win32_signals_retain();
    while (!g_stop && _cr_app_handle_message()) {}
    _cr_win32_signals_release();
    g_running = NO;
}

BOOL _crb_app_is_running(void) {
    return g_running && !g_stop;
}

void _crb_app_stop(void) {
    g_stop = YES;
    _cr_win32_alert_abort();
    _cr_win32_panel_abort();
    EndMenu();
    if (g_appWindow) PostMessageW(g_appWindow, WM_NULL, 0, 0); /* wakes the loop */
}

void _crb_wait_for_event(void) {
    _cr_app_handle_message();
}

void _crb_app_modal_begin(void) {
    ReleaseCapture(); /* a session started from a mouseDown: */
    _cr_win32_signals_retain();
}

void _crb_app_modal_end(void) {
    _cr_win32_signals_release();
}

BOOL _crb_app_modal_wait(void) {
    return _cr_app_handle_message();
}

/* (a message which was sent, not posted, does not make GetMessage return) */
void _crb_app_modal_wake(void) {
    if (g_appWindow) PostMessageW(g_appWindow, WM_NULL, 0, 0);
}

/* No debugging aids on Windows */
void _crb_app_debug_install(void) {
}

#endif /* _WIN32 */
