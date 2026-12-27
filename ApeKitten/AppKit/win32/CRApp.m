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
#import "../../Foundation/_CRLocalization.h"
#include <commctrl.h>
#include <objbase.h>
#include <shellapi.h>
#include <stdlib.h>

extern void _CRDispatchBridgeInstall(void);
extern void (*_CRPlatformTranslateMessage)(const MSG *message);

#define CR_WM_TERMINATE (WM_APP + 32)
#define CR_TIMER_IDLE 1
#define CR_TIMER_REFUSAL 2

static HWND g_appWindow; /* message only */
static BOOL g_running, g_stop;
static unsigned g_stops; /* how often the program was told to end */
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
        @autoreleasepool {
            NSArray *blocks = [g_idleBlocks copy];
            [g_idleBlocks removeAllObjects];
            for (void (^block)(void) in blocks) block();
        }
        return 0;
    }
    if (message == WM_TIMER && wparam == CR_TIMER_REFUSAL) {
        @autoreleasepool {
            _cr_win32_session_recheck_refusal();
        }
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
    _CRPlatformTranslateMessage = _cr_win32_translate_message;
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
        _cr_win32_translate_message(&msg);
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

void _cr_win32_run_until(const BOOL *done) {
    unsigned stops = g_stops;
    _cr_win32_signals_retain();
    while (!*done && stops == g_stops && _cr_app_handle_message()) {}
    _cr_win32_signals_release();
}

BOOL _crb_app_is_running(void) {
    return g_running && !g_stop;
}

void _crb_app_stop(void) {
    g_stop = YES;
    g_stops++;
    _cr_win32_alert_abort();
    _cr_win32_panel_abort();
    EndMenu();
    if (g_appWindow) PostMessageW(g_appWindow, WM_NULL, 0, 0); /* wakes the loop */
}

static void _cr_set_block_reason(HWND hwnd, const WCHAR *reason) {
    if (reason) ShutdownBlockReasonCreate(hwnd, reason);
    else ShutdownBlockReasonDestroy(hwnd);
}

void (*_cr_win32_set_block_reason)(HWND hwnd, const WCHAR *reason) = _cr_set_block_reason;

/* The windows which have a reason, and how often the delegate is asked whether it still has one */
static NSMutableArray<NSValue *> *g_refusing;
#define CR_REFUSAL_CHECK_MS 500

BOOL _cr_win32_session_may_end(HWND hwnd, BOOL critical) {
    @autoreleasepool {
        NSString *reason = critical ? nil : _CRApplicationSessionRefusal();
        if (!reason) return YES;
        WCHAR *text = _cr_win32_wstring(reason);
        if (text && wcslen(text) >= MAX_STR_BLOCKREASON) text[MAX_STR_BLOCKREASON - 1] = 0;
        _cr_win32_set_block_reason(hwnd, text ?: L"");
        free(text);
        if (!g_refusing) g_refusing = [NSMutableArray array];
        NSValue *window = [NSValue valueWithPointer:hwnd];
        if (![g_refusing containsObject:window]) [g_refusing addObject:window];
        SetTimer(g_appWindow, CR_TIMER_REFUSAL, CR_REFUSAL_CHECK_MS, NULL);
    }
    return NO;
}

static void _cr_take_reasons_away(void) {
    if (!g_refusing.count) return;
    KillTimer(g_appWindow, CR_TIMER_REFUSAL);
    for (NSValue *window in g_refusing) {
        if (IsWindow((HWND)window.pointerValue)) _cr_win32_set_block_reason((HWND)window.pointerValue, NULL);
    }
    [g_refusing removeAllObjects];
}

/* (a reason is there as long as it holds, as the system's documentation asks for, and not only until the end is cancelled:
   the message for that may come before the user has read it) */
void _cr_win32_session_recheck_refusal(void) {
    if (g_refusing.count && !_CRApplicationSessionRefusal()) _cr_take_reasons_away();
}

/* Windows may end the process as soon as the message is answered, before the loop of -run returns: whatever is to be saved
   has to be saved before. It waits about 5 seconds for the answer. */
#define CR_SESSION_END_WAIT_MS 4000

void _cr_win32_session_ends(void) {
    static BOOL ending; /* (each window gets the message) */
    if (ending) return;
    ending = YES;
    @autoreleasepool {
        ULONGLONG deadline = GetTickCount64() + CR_SESSION_END_WAIT_MS;
        _cr_take_reasons_away(); /* (the user ended it all the same: there is nothing to refuse any more) */
        _CRApplicationSessionWillEnd();
        while (_CRApplicationAwaitsTerminateReply()) {
            ULONGLONG now = GetTickCount64();
            if (now >= deadline) break;
            MsgWaitForMultipleObjectsEx(0, NULL, (DWORD)(deadline - now), QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            MSG msg;
            if (!PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) continue;
            if (msg.message == WM_QUIT) {
                PostQuitMessage((int)msg.wParam);
                break;
            }
            @autoreleasepool {
                _cr_win32_translate_message(&msg);
                DispatchMessageW(&msg);
            }
        }
        _CRApplicationSessionDidEnd();
    }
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

/* Not the language of Windows: the program may have no translation to it, and is then left to right */
BOOL _crb_app_is_right_to_left(void) {
    return _CRLanguageIsRightToLeft();
}

/* (NULL while a window of another program is the active one) */
BOOL _crb_app_is_active(void) {
    return GetActiveWindow() != NULL;
}

/* No debugging aids on Windows */
void _crb_app_debug_install(void) {
}

/* --- The files named on the command line --- */

static NSString *_cr_string(const WCHAR *wide) {
    int bytes = WideCharToMultiByte(CP_UTF8, 0, wide, -1, NULL, 0, NULL, NULL);
    char *utf8 = bytes > 0 ? malloc((size_t)bytes) : NULL;
    NSString *string = nil;
    if (utf8 && WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, bytes, NULL, NULL)) {
        string = [NSString stringWithUTF8String:utf8];
    }
    free(utf8);
    return string;
}

/* As AppKit does with the arguments of a program: "-name value" is a setting, what else names a file is opened */
@implementation NSApplication (CRLaunchFiles)

- (void)_crOpenArguments:(NSArray<NSString *> *)arguments {
    id delegate = self.delegate;
    BOOL all = [delegate respondsToSelector:@selector(application:openFiles:)];
    if (!all && ![delegate respondsToSelector:@selector(application:openFile:)]) return;
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    for (NSUInteger i = 0; i < arguments.count; i++) {
        NSString *argument = arguments[i];
        if ([argument hasPrefix:@"-"]) {
            if (![argument hasPrefix:@"--"] && i + 1 < arguments.count && ![arguments[i + 1] hasPrefix:@"-"]) i++;
            continue;
        }
        WCHAR *wide = _cr_win32_wstring(argument);
        WCHAR full[MAX_PATH * 4];
        DWORD length = wide ? GetFullPathNameW(wide, MAX_PATH * 4, full, NULL) : 0;
        free(wide);
        if (length && length < MAX_PATH * 4 && GetFileAttributesW(full) != INVALID_FILE_ATTRIBUTES) {
            NSString *path = _cr_string(full);
            if (path) [files addObject:path];
        }
    }
    if (!files.count) return;
    if (all) {
        [delegate application:self openFiles:files];
        return;
    }
    for (NSString *file in files) [delegate application:self openFile:file];
}

- (void)_crOpenLaunchFiles {
    int count = 0;
    WCHAR **wide = CommandLineToArgvW(GetCommandLineW(), &count);
    if (!wide) return;
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    for (int i = 1; i < count; i++) {
        NSString *argument = _cr_string(wide[i]);
        if (argument) [arguments addObject:argument];
    }
    LocalFree(wide);
    [self _crOpenArguments:arguments];
}

@end

/* --- Hiding and arranging the windows --- */

/* Windows has no hiding of an application: its windows are minimized, and the taskbar brings them back */
static NSMutableArray<NSValue *> *g_hidden, *g_hiddenOthers;

/* The windows on the screen which have no owner, the frontmost first: of this program, or of all the others */
typedef struct {
    BOOL own;
    int count;
    HWND windows[256];
} _CRWindowList;

static WINBOOL CALLBACK _cr_list_window(HWND hwnd, LPARAM lparam) {
    _CRWindowList *list = (_CRWindowList *)lparam;
    DWORD process = 0;
    GetWindowThreadProcessId(hwnd, &process);
    if ((process == GetCurrentProcessId()) != list->own) return TRUE;
    if (!IsWindowVisible(hwnd) || IsIconic(hwnd) || GetWindow(hwnd, GW_OWNER)) return TRUE;
    /* (the desktop, the taskbar and the like have no minimize box) */
    if (!list->own && (!(GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_MINIMIZEBOX) ||
                       (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW))) {
        return TRUE;
    }
    if (list->count < 256) list->windows[list->count++] = hwnd;
    return TRUE;
}

static NSMutableArray<NSValue *> *_cr_minimize_windows(BOOL own) {
    _CRWindowList list = { .own = own };
    EnumWindows(_cr_list_window, (LPARAM)&list);
    NSMutableArray<NSValue *> *minimized = [NSMutableArray array];
    for (int i = 0; i < list.count; i++) {
        /* (another program's window is asked, so that one which hangs does not hang this one) */
        if (own) ShowWindow(list.windows[i], SW_MINIMIZE);
        else ShowWindowAsync(list.windows[i], SW_SHOWMINNOACTIVE);
        [minimized addObject:[NSValue valueWithPointer:list.windows[i]]];
    }
    return minimized;
}

static void _cr_restore_windows(NSArray<NSValue *> *windows) {
    for (NSUInteger i = windows.count; i > 0; i--) { /* the frontmost last */
        HWND hwnd = (HWND)windows[i - 1].pointerValue;
        if (IsWindow(hwnd) && IsIconic(hwnd)) ShowWindowAsync(hwnd, SW_RESTORE);
    }
}

@implementation NSApplication (CRWin32Hiding)

- (void)hide:(id)sender {
    (void)sender;
    NSMutableArray<NSValue *> *minimized = _cr_minimize_windows(YES);
    if (minimized.count) g_hidden = minimized;
}

- (BOOL)isHidden {
    if (!g_hidden.count) return NO;
    for (NSValue *value in g_hidden) {
        HWND hwnd = (HWND)value.pointerValue;
        if (IsWindow(hwnd) && !IsIconic(hwnd)) return NO;
    }
    return YES;
}

- (void)unhide:(id)sender {
    (void)sender;
    NSArray<NSValue *> *windows = g_hidden;
    g_hidden = nil;
    _cr_restore_windows(windows);
}

- (void)unhideWithoutActivation {
    [self unhide:nil];
}

- (void)hideOtherApplications:(id)sender {
    (void)sender;
    NSMutableArray<NSValue *> *minimized = _cr_minimize_windows(NO);
    if (!g_hiddenOthers) g_hiddenOthers = [NSMutableArray array];
    [g_hiddenOthers addObjectsFromArray:minimized];
}

- (void)unhideAllApplications:(id)sender {
    NSArray<NSValue *> *others = g_hiddenOthers;
    g_hiddenOthers = nil;
    _cr_restore_windows(others);
    [self unhide:sender];
}

- (void)arrangeInFront:(id)sender {
    (void)sender;
    _CRWindowList list = { .own = YES };
    EnumWindows(_cr_list_window, (LPARAM)&list);
    for (int i = list.count; i > 0; i--) { /* the frontmost last, so that the order stays */
        SetWindowPos(list.windows[i - 1], HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
}

@end

#endif /* _WIN32 */
