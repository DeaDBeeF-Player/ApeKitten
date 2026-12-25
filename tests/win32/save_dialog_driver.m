/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* ../save_dialog_driver.h with the dialog of the shell (IFileDialog) */

#import "../save_dialog_driver.h"
#import "../../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include <commctrl.h>

static WINBOOL CALLBACK find_dialog(HWND hwnd, LPARAM lparam) {
    WCHAR name[16] = { 0 };
    GetClassNameW(hwnd, name, 16);
    if (wcscmp(name, L"#32770") || !IsWindowVisible(hwnd) || hwnd == _cr_win32_alert_window()) return TRUE;
    *(HWND *)lparam = hwnd;
    return FALSE;
}

void *sd_dialog(void) {
    HWND found = NULL;
    EnumThreadWindows(GetCurrentThreadId(), find_dialog, (LPARAM)&found);
    return found;
}

void sd_answer_dialog(void *dialog, BOOL save) {
    PostMessageW(dialog, WM_COMMAND, save ? IDOK : IDCANCEL, 0);
}

BOOL sd_dialog_asks(void) {
    return NO;
}

void *sd_question(void) {
    HWND alert = _cr_win32_alert_window();
    return alert && IsWindowVisible(alert) ? alert : NULL;
}

/* (a task dialog does not give its text) */
BOOL sd_question_fits(void *question, NSString *name) {
    (void)name;
    return GetWindow(question, GW_OWNER) == sd_dialog();
}

void sd_answer_question(void *question, BOOL replace) {
    PostMessageW(question, TDM_CLICK_BUTTON, replace ? 101 : 100, 0);
}

void sd_give_up(void) {
    void *question = sd_question(), *dialog = sd_dialog();
    if (question) sd_answer_question(question, NO);
    else if (dialog) sd_answer_dialog(dialog, NO);
}
