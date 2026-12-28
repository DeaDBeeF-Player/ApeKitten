/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The keyboard focus of the native controls which are pressed and not typed into (buttons, popup buttons, sliders,
 * segments, color wells): Tab stops at them as in the dialogs of Windows, a group of radio buttons and the segments of a
 * control being one stop each, but a click leaves the focus where it is, as in AppKit (_CRViewAcceptsFocusByItself).
 */

#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../backend/_crb_theme.h"

/* --- Tab --- */

static BOOL _cr_takes_keyboard(_CRWin32Control *peer) {
    return peer->hwnd && peer->enabled && !peer->inert && peer->visible;
}

/* The member of the group which Tab stops at: the one which has the focus, else the chosen one, else the first */
static _CRWin32Control *_cr_group_stop(NSArray<_CRWin32Control *> *group) {
    _CRWin32Control *chosen = nil, *first = nil;
    for (_CRWin32Control *member in group) {
        if (!_cr_takes_keyboard(member)) continue;
        _CRWin32Window *w = _cr_win32_view_window(member);
        if (w && w->focus == member) return member;
        if (!first) first = member;
        if (!chosen && [member isChosen]) chosen = member;
    }
    return chosen ?: first;
}

BOOL _cr_win32_control_is_tab_stop(_CRWin32Control *peer) {
    if (!_cr_takes_keyboard(peer)) return NO;
    NSView *view = _cr_win32_view_nsview(peer);
    if (view && _CRViewIsKeptFromTab(view)) return NO;
    NSArray<_CRWin32Control *> *group = [peer groupByPlace];
    return !group || _cr_group_stop(group) == peer;
}

_CRWin32View *_cr_win32_group_focus_target(NSArray<_CRWin32Control *> *group) {
    return _cr_group_stop(group);
}

void _cr_win32_show_focus_mark(_CRWin32View *v) {
    /* (the system shows the mark only once the keyboard is used in a window) */
    if (v->hwnd) SendMessageW(v->hwnd, WM_UPDATEUISTATE, MAKEWPARAM(UIS_CLEAR, UISF_HIDEFOCUS), 0);
    _CRWin32Window *w = _cr_win32_view_window(v);
    if (!w || w->focusMoved) return;
    w->focusMoved = YES;
    _cr_win32_window_invalidate(w);
}

/* A dotted frame, as the lists of the system have it (DrawFocusRect, which only paints on the screen). The state of the
   window (WM_QUERYUISTATE) does not tell whether to paint it: a new window which is no dialog shows the focus from the
   start. */
int _crb_view_draw_focus_mark(CRViewPeer peer, CGContextRef c, CGRect rect) {
    _CRWin32View *v = _cr_win32_view(peer);
    _CRWin32Window *w = v ? _cr_win32_view_window(v) : nil;
    if (!c || !w || !w->focusMoved) return 0;
    CRThemeRGB text = _crb_theme()->viewForeground;
    int x = (int)rect.origin.x, y = (int)rect.origin.y, right = (int)NSMaxX(rect) - 1, bottom = (int)NSMaxY(rect) - 1;
    CGContextSaveGState(c);
    CGContextSetRGBFillColor(c, text.r, text.g, text.b, 1);
    /* every other point (GDI+ paints dashes of 1 point as a grey line) */
    for (int i = x; i <= right; i++) {
        if (!((i + y) & 1)) CGContextFillRect(c, CGRectMake(i, y, 1, 1));
        if (!((i + bottom) & 1)) CGContextFillRect(c, CGRectMake(i, bottom, 1, 1));
    }
    for (int i = y + 1; i < bottom; i++) {
        if (!((x + i) & 1)) CGContextFillRect(c, CGRectMake(x, i, 1, 1));
        if (!((right + i) & 1)) CGContextFillRect(c, CGRectMake(right, i, 1, 1));
    }
    CGContextRestoreGState(c);
    return 1;
}

BOOL _cr_win32_group_key(_CRWin32Control *peer, BOOL forward, BOOL wraps, BOOL chooses) {
    NSArray<_CRWin32Control *> *group = [peer groupByPlace];
    NSUInteger count = group.count, at = [group indexOfObject:peer];
    _CRWin32Window *w = _cr_win32_view_window(peer);
    if (!w || at == NSNotFound) return NO;
    for (NSUInteger i = 1; i < count; i++) {
        if (!wraps && (forward ? at + i >= count : i > at)) break;
        _CRWin32Control *next = group[(at + (forward ? i : count - i)) % count];
        if (!_cr_takes_keyboard(next)) continue;
        _cr_win32_window_set_focus(w, next);
        _cr_win32_show_focus_mark(next);
        if (chooses && ![next isChosen]) [next choose];
        break;
    }
    return YES;
}

/* --- Clicks --- */

static HWND g_pressed; /* the control which is handling a press, and must not take the focus */

static LRESULT CALLBACK _cr_press_hook(int code, WPARAM wparam, LPARAM lparam) {
    if (code == HCBT_SETFOCUS && (HWND)wparam == g_pressed) return 1; /* the focus stays */
    return CallNextHookEx(NULL, code, wparam, lparam);
}

BOOL _cr_win32_click_takes_focus(_CRWin32Control *peer) {
    NSView *view = _cr_win32_view_nsview(peer);
    return GetFocus() == peer->hwnd || !view || _CRViewAcceptsFocusByItself(view);
}

/* The system's controls take the focus when they are pressed, and have no setting for it */
LRESULT _cr_win32_press(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam) {
    HWND hwnd = peer->hwnd, before = g_pressed;
    HHOOK hook = _cr_win32_click_takes_focus(peer)
                     ? NULL : SetWindowsHookExW(WH_CBT, _cr_press_hook, NULL, GetCurrentThreadId());
    g_pressed = hook ? hwnd : NULL;
    LRESULT result = DefSubclassProc(hwnd, message, wparam, lparam);
    g_pressed = before;
    if (hook) UnhookWindowsHookEx(hook);
    return result;
}

/* A combo box opens its list only with the focus, and keeps it while the list is open. It borrows the focus: the first
   responder stays, neither it nor its control hears of this, and it has the focus again when the list has closed. */

#define CR_WM_GIVE_FOCUS_BACK (WM_APP + 45) /* to the combo box */

static HWND g_borrower;

BOOL _cr_win32_focus_is_borrowed(HWND other) {
    return other && other == g_borrower;
}

BOOL _cr_win32_popup_borrows_focus(_CRWin32Control *peer, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    HWND hwnd = peer->hwnd;
    switch (message) {
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
            if (_cr_win32_click_takes_focus(peer)) return NO;
            g_borrower = hwnd;
            *result = DefSubclassProc(hwnd, message, wparam, lparam);
            if (!SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0)) PostMessageW(hwnd, CR_WM_GIVE_FOCUS_BACK, 0, 0);
            return YES;
        case WM_SETFOCUS:
            if (g_borrower != hwnd) return NO;
            *result = DefSubclassProc(hwnd, message, wparam, lparam);
            return YES;
        case CR_WM_GIVE_FOCUS_BACK: {
            _CRWin32Window *w = _cr_win32_view_window(peer);
            if (g_borrower == hwnd) {
                /* (the window gives it to the control of the first responder, if that has one) */
                if (GetFocus() == hwnd && w && w->hwnd && w->focus != peer) SetFocus(w->hwnd);
                g_borrower = NULL;
            }
            *result = 0;
            return YES;
        }
        default:
            return NO;
    }
}

void _cr_win32_popup_closed(_CRWin32Control *peer) {
    if (g_borrower == peer->hwnd) PostMessageW(peer->hwnd, CR_WM_GIVE_FOCUS_BACK, 0, 0);
}

#endif /* _WIN32 */
