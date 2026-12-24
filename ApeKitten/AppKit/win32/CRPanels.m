/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The system's file dialog (CRShellDialogs.cpp) for the shared panels (backend/_crb_panel.h).
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_app.h"
#import "../backend/_crb_panel.h"
#import "../../Foundation/_CRLocalization.h"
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

/* The patterns of the extensions for the dialog's file types: "*.mp3;*.flac" */
static NSString *_cr_file_dialog_patterns(NSArray<NSString *> *extensions) {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    for (NSString *ext in extensions) [list addObject:[@"*." stringByAppendingString:ext]];
    return [list componentsJoinedByString:@";"];
}

NSInteger _crb_panel_run_file_dialog(NSWindow *parent, _CRFileDialogRequest *request,
                                     NSArray<NSString *> **outPaths) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    *outPaths = paths;
    if (g_dialogOpen || _CRApplicationSessionEnds()) return NSModalResponseCancel;
    BOOL save = request.save;
    /* The shell's dialog has no line for the message: it is the title when there is no other. The start folder is
       the shell's own (the last one used by this application) unless the panel gave one or one was used before. */
    WCHAR *wideTitle = request.title.length ? _cr_win32_wstring(request.title) : NULL;
    WCHAR *wideName = save && request.name.length ? _cr_win32_wstring(request.name) : NULL;
    WCHAR *widePrompt = request.prompt.length ? _cr_win32_wstring(request.prompt) : NULL;
    NSString *directory = [request.directory stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    WCHAR *wideFolder = directory.length ? _cr_win32_wstring(directory) : NULL;
    WCHAR *widePatterns = !save && request.extensions.count
        ? _cr_win32_wstring(_cr_file_dialog_patterns(request.extensions)) : NULL;
    WCHAR *wideFilterName = widePatterns ? _cr_win32_wstring(_CRLocalized(@"Supported files")) : NULL;
    BOOL directories = request.directories, multiple = request.multiple;
    ReleaseCapture();
    BOOL wasTerminating = _CRApplicationIsTerminating();
    g_dialogOpen = YES;
    _cr_win32_signals_retain();
    int chosen = _cr_shell_file_dialog(_cr_owner(parent), save, directories, multiple, wideTitle, wideName,
                                       widePrompt, wideFolder, wideFilterName, widePatterns, _cr_add_path,
                                       (__bridge void *)paths);
    _cr_win32_signals_release();
    g_dialogOpen = NO;
    free(wideTitle);
    free(wideName);
    free(widePrompt);
    free(wideFolder);
    free(widePatterns);
    free(wideFilterName);
    if (!wasTerminating && _CRApplicationIsTerminating()) return NSModalResponseCancel;
    return chosen && paths.count ? NSModalResponseOK : NSModalResponseCancel;
}

#endif /* _WIN32 */
