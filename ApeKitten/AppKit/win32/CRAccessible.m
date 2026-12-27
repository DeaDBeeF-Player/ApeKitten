/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRAccessible.m: what the menus tell assistive technology (backend/_crb_accessible.h), with annotations of the window which
 * a view is in (_cr_accessible_name.h) and the events of the system. The window of a menu has nothing else in it; that of
 * the menu bar is the program's, which is given back when no item of the bar has the focus any more.
 */
#ifdef _WIN32

#import "../_CREvents.h"
#import "../backend/_crb_accessible.h"
#include "_cr_accessible_name.h"
#import "_cr_win32_ui.h"

#ifndef STATE_SYSTEM_HASPOPUP /* (in oleacc.h, which needs a macro "interface": not possible in Objective-C) */
#define STATE_SYSTEM_HASPOPUP 0x40000000
#endif

/* (its events are wanted by whoever follows the focus; the setting is for those who don't use events) */
BOOL _crb_accessible_has_reader(void) {
    WINBOOL reader = FALSE; /* (BOOL of Objective-C is one byte, the system writes four) */
    if (IsWinEventHookInstalled(EVENT_OBJECT_FOCUS)) return YES;
    return SystemParametersInfoW(SPI_GETSCREENREADER, 0, &reader, 0) && reader;
}

static HWND _cr_window_of(CRViewPeer view) {
    _CRWin32View *v = _cr_win32_view(view);
    if (v->hwnd) return v->hwnd;
    _CRWin32Window *window = _cr_win32_view_window(v);
    return window ? window->hwnd : NULL;
}

void _crb_accessible_set_row(CRViewPeer view, NSString *name, NSMenuItem *shortcut, CRAccessibleStates states,
                             NSRect frame) {
    (void)frame; /* (no annotation can tell a place) */
    HWND hwnd = _cr_window_of(view);
    if (!hwnd) return;
    LONG state = 0;
    if (states & CRAccessibleChecked) state |= STATE_SYSTEM_CHECKED;
    if (states & CRAccessibleMixed) state |= STATE_SYSTEM_MIXED;
    if (states & CRAccessibleDisabled) state |= STATE_SYSTEM_UNAVAILABLE;
    if (states & CRAccessibleHasSubmenu) {
        state |= STATE_SYSTEM_HASPOPUP | (states & CRAccessibleExpanded ? STATE_SYSTEM_EXPANDED : STATE_SYSTEM_COLLAPSED);
    }
    NSString *keys = shortcut ? _CRMenuItemShortcutText(shortcut) : nil;
    WCHAR *text = name ? _cr_win32_wstring(name) : NULL, *key = keys ? _cr_win32_wstring(keys) : NULL;
    _cr_accessible_set_row(hwnd, text, key, state);
    free(text);
    free(key);
}

void _crb_accessible_set_name(CRViewPeer view, NSString *name) {
    HWND hwnd = _cr_win32_view(view)->hwnd;
    if (!hwnd) return;
    WCHAR *text = _cr_win32_wstring(name);
    _cr_accessible_set_name(hwnd, text);
    free(text);
}

void _crb_accessible_say(CRViewPeer view, NSString *text) {
    HWND hwnd = _cr_window_of(view);
    if (!hwnd) return;
    WCHAR *said = text ? _cr_win32_wstring(text) : NULL;
    _cr_accessible_say(hwnd, said);
    free(said);
}

/* (the focus of the system stays in the program's window while a menu is open, also when a field in the menu has the keys) */
void _crb_accessible_tell_focus(CRWindowPeer window, CRViewPeer view) {
    (void)window;
    HWND hwnd = view ? _cr_window_of(view) : GetFocus();
    if (hwnd) NotifyWinEvent(EVENT_OBJECT_FOCUS, hwnd, OBJID_CLIENT, CHILDID_SELF);
}

#endif /* _WIN32 */
