/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSAlert on Windows (backend/_crb_alert.h): a task dialog. It is in comctl32 version 6, which a program asks for in
 * its manifest (app.manifest), so the function is looked up at run time. A task dialog cannot be put into a window: a
 * sheet is run as a modal dialog over its parent.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_alert.h"
#include <commctrl.h>
#include <stdio.h>
#include <stdlib.h>

#define CR_FIRST_BUTTON_ID 100

typedef HRESULT(WINAPI *CRTaskDialogIndirect)(const TASKDIALOGCONFIG *, int *, int *, WINBOOL *);

static HWND g_alert; /* the dialog shown last which is still open */
static BOOL g_alertAborted;

HWND _cr_win32_alert_window(void) {
    return g_alert;
}

void _cr_win32_alert_abort(void) {
    if (!g_alert) return;
    g_alertAborted = YES;
    PostMessageW(g_alert, TDM_CLICK_BUTTON, CR_FIRST_BUTTON_ID, 0);
}

static HRESULT CALLBACK _cr_alert_callback(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, LONG_PTR data) {
    (void)wparam;
    (void)lparam;
    (void)data;
    if (message == TDN_CREATED) {
        g_alert = hwnd;
        /* No close button, as on macOS. The flag which lets Escape cancel the dialog shows one too, so it goes with the
           window's system menu; Escape does not need that. */
        SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) & ~(LONG_PTR)WS_SYSMENU);
        SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    }
    return S_OK;
}

/* A button's text: "&" marks the access key, so it is doubled */
static WCHAR *_cr_button_text(NSString *title) {
    return _cr_win32_wstring([title stringByReplacingOccurrencesOfString:@"&" withString:@"&&"]);
}

NSModalResponse _crb_alert_run(_CRAlertSpec *spec, CRWindowPeer parent) {
    if (_CRApplicationSessionEnds()) return spec.notShownResponse;
    CR_ACTCTX_SCOPE; /* which comctl32.dll is loaded, and the look of the dialog */
    HMODULE comctl = LoadLibraryW(L"comctl32.dll");
    CRTaskDialogIndirect taskDialog =
        comctl ? (CRTaskDialogIndirect)(void *)GetProcAddress(comctl, "TaskDialogIndirect") : NULL;
    if (!taskDialog) {
        fprintf(stderr, "[AppKit] No task dialog (the program's manifest has to ask for comctl32 6): %s\n",
                spec.message.UTF8String);
        return spec.notShownResponse;
    }

    HWND owner = _cr_win32_panel_window() ?: parent ? ((__bridge _CRWin32Window *)parent)->hwnd : NULL;
    if (owner && !IsWindowVisible(owner)) owner = NULL;

    NSUInteger count = spec.buttons.count;
    TASKDIALOG_BUTTON *buttons = calloc(count, sizeof(*buttons));
    WCHAR **titles = calloc(count, sizeof(*titles));
    for (NSUInteger i = 0; i < count; i++) {
        titles[i] = _cr_button_text(spec.buttons[i]);
        buttons[i].nButtonID = CR_FIRST_BUTTON_ID + (int)i;
        buttons[i].pszButtonText = titles[i];
    }
    WCHAR *message = _cr_win32_wstring(spec.message);
    WCHAR *informative = _cr_win32_wstring(spec.informative);
    WCHAR *suppression = spec.suppressionButton ? _cr_win32_wstring(spec.suppressionButton.title) : NULL;

    TASKDIALOGCONFIG config = { 0 };
    config.cbSize = sizeof(config);
    config.hwndParent = owner;
    config.dwFlags = TDF_SIZE_TO_CONTENT;
    if (owner) config.dwFlags |= TDF_POSITION_RELATIVE_TO_WINDOW;
    /* Escape, and a close from outside (Alt+F4), which is the same here; without the flag both do nothing */
    if (spec.escapeResponse) config.dwFlags |= TDF_ALLOW_DIALOG_CANCELLATION;
    if (suppression && spec.suppressionButton.state == NSControlStateValueOn) {
        config.dwFlags |= TDF_VERIFICATION_FLAG_CHECKED;
    }
    config.pszWindowTitle = L" "; /* an alert has no title */
    if (spec.critical) config.pszMainIcon = TD_WARNING_ICON;
    config.pszMainInstruction = message;
    if (informative && informative[0]) config.pszContent = informative;
    config.pszVerificationText = suppression;
    config.cButtons = (UINT)count;
    config.pButtons = buttons;
    /* (a task dialog always has a default button) */
    config.nDefaultButton = CR_FIRST_BUTTON_ID + (spec.defaultButton == NSNotFound ? 0 : (int)spec.defaultButton);
    config.pfCallback = _cr_alert_callback;

    ReleaseCapture(); /* an alert shown from a mouseDown: */
    HWND previous = g_alert;
    BOOL wasTerminating = _CRApplicationIsTerminating();
    g_alertAborted = NO;
    int button = 0;
    WINBOOL verified = FALSE;
    _cr_win32_signals_retain();
    HRESULT hr = taskDialog(&config, &button, NULL, &verified);
    _cr_win32_signals_release();
    g_alert = previous;

    for (NSUInteger i = 0; i < count; i++) free(titles[i]);
    free(titles);
    free(buttons);
    free(message);
    free(informative);
    free(suppression);

    if (FAILED(hr)) {
        fprintf(stderr, "[AppKit] TaskDialogIndirect failed (0x%08lx): %s\n", (unsigned long)hr,
                spec.message.UTF8String);
        return spec.notShownResponse;
    }
    if (spec.suppressionButton) {
        spec.suppressionButton.state = verified ? NSControlStateValueOn : NSControlStateValueOff;
    }
    /* the dialog was closed because the program ends: no answer was given */
    if (g_alertAborted || (!wasTerminating && _CRApplicationIsTerminating())) return NSModalResponseAbort;
    if (button >= CR_FIRST_BUTTON_ID && button < CR_FIRST_BUTTON_ID + (int)count) {
        return NSAlertFirstButtonReturn + (button - CR_FIRST_BUTTON_ID);
    }
    return spec.escapeResponse ?: spec.notShownResponse; /* cancelled */
}

BOOL _crb_alert_fill_window(CRWindowPeer window, _CRAlertSpec *spec, void *panel) {
    (void)window;
    (void)spec;
    (void)panel;
    return NO;
}

#endif /* _WIN32 */
