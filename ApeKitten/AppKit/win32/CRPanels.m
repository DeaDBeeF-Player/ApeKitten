/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The system's dialogs for the shared panels (backend/_crb_panel.h): the file dialog (CRShellDialogs.cpp) and the color
 * dialog.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_app.h"
#import "../backend/_crb_panel.h"
#include <commdlg.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

static BOOL g_dialogOpen;

/* (the dialogs of this thread are the panel's: nothing else runs one while it is open) */
static WINBOOL CALLBACK _cr_cancel_dialog(HWND hwnd, LPARAM lparam) {
    (void)lparam;
    WCHAR name[16] = { 0 };
    GetClassNameW(hwnd, name, 16);
    if (wcscmp(name, L"#32770") == 0) PostMessageW(hwnd, WM_COMMAND, IDCANCEL, 0);
    return TRUE;
}

void _cr_win32_panel_abort(void) {
    if (g_dialogOpen) EnumThreadWindows(GetCurrentThreadId(), _cr_cancel_dialog, 0);
}

static HWND _cr_owner(NSWindow *parent) {
    HWND owner = parent ? _cr_win32_window_hwnd(parent) : GetActiveWindow();
    return owner && IsWindowVisible(owner) ? owner : NULL;
}

/* --- Files --- */

static void _cr_add_path(const wchar_t *wide, void *data) {
    NSMutableArray<NSString *> *paths = (__bridge NSMutableArray *)data;
    int bytes = WideCharToMultiByte(CP_UTF8, 0, wide, -1, NULL, 0, NULL, NULL);
    char *utf8 = bytes > 0 ? malloc((size_t)bytes) : NULL;
    if (utf8 && WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, bytes, NULL, NULL)) {
        /* Foundation takes paths apart at slashes, which Windows accepts too */
        for (char *c = utf8; *c; c++) {
            if (*c == '\\') *c = '/';
        }
        NSString *path = [NSString stringWithUTF8String:utf8];
        if (path) [paths addObject:path];
    }
    free(utf8);
}

NSInteger _crb_panel_run_file_dialog(NSWindow *parent, BOOL save, BOOL directories, BOOL multiple, NSString *title,
                                     NSString *name, NSArray<NSString *> **outPaths) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    *outPaths = paths;
    if (g_dialogOpen) return NSModalResponseCancel;
    WCHAR *wideTitle = title.length ? _cr_win32_wstring(title) : NULL;
    WCHAR *wideName = name.length ? _cr_win32_wstring(name) : NULL;
    ReleaseCapture();
    BOOL wasTerminating = _CRApplicationIsTerminating();
    g_dialogOpen = YES;
    _cr_win32_signals_retain();
    int chosen = _cr_shell_file_dialog(_cr_owner(parent), save, directories, multiple, wideTitle, wideName,
                                       _cr_add_path, (__bridge void *)paths);
    _cr_win32_signals_release();
    g_dialogOpen = NO;
    free(wideTitle);
    free(wideName);
    if (!wasTerminating && _CRApplicationIsTerminating()) return NSModalResponseCancel;
    return chosen && paths.count ? NSModalResponseOK : NSModalResponseCancel;
}

/* --- Color --- */

/* Shown from the message loop, as the other systems answer later too. The dialog has no alpha: the one given stays. */
void _crb_panel_show_color_dialog(double red, double green, double blue, double alpha, BOOL showsAlpha,
                                  void (^chosen)(double red, double green, double blue, double alpha)) {
    (void)showsAlpha;
    static BOOL asked;
    if (asked) return;
    asked = YES;
    void (^answer)(double, double, double, double) = [chosen copy];
    _crb_app_perform_when_idle(^{
        static COLORREF custom[16];
        CHOOSECOLORW choose = { 0 };
        choose.lStructSize = sizeof(choose);
        choose.hwndOwner = _cr_owner(nil);
        choose.rgbResult = RGB((int)(red * 255 + 0.5), (int)(green * 255 + 0.5), (int)(blue * 255 + 0.5));
        choose.lpCustColors = custom;
        choose.Flags = CC_RGBINIT | CC_FULLOPEN;
        g_dialogOpen = YES;
        CR_ACTCTX_SCOPE;
        WINBOOL ok = ChooseColorW(&choose);
        g_dialogOpen = NO;
        asked = NO;
        if (ok && !_CRApplicationIsTerminating()) {
            answer(GetRValue(choose.rgbResult) / 255.0, GetGValue(choose.rgbResult) / 255.0,
                   GetBValue(choose.rgbResult) / 255.0, alpha);
        }
    });
}

#endif /* _WIN32 */
