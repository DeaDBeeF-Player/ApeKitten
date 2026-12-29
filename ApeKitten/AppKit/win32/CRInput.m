/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The mouse and keyboard messages of a window, given to the shared dispatch (_CREvents.h), as the GTK 3 input router
 * does: a press goes to the view under the pointer, which then gets the drags and the release wherever the pointer goes;
 * keys go to the window (key equivalents, the Escape and Return buttons) and then to the view with the focus.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32_control.h"
#import "../_CRMenuBarVisibility.h"
#include <math.h>
#include <windowsx.h>
#include <commctrl.h>

/* A point of the client area (pixels) in the coordinates of the window: the content view's origin, y up */
static NSPoint _cr_window_point(_CRWin32Window *w, int px, int py) {
    double scale = _cr_win32_window_scale(w);
    double x = px / scale, y = py / scale;
    _CRWin32View *content = w->content;
    if (content) return NSMakePoint(x - content->x, content->y + content->height - y);
    return NSMakePoint(x, w->root->height - y);
}

/* The view at a point of the client area, and the peer there */
static NSView *_cr_view_at(_CRWin32Window *w, int px, int py, _CRWin32View **peer) {
    double scale = _cr_win32_window_scale(w);
    _CRWin32View *deepest = _cr_win32_view_at(w->root, px / scale, py / scale);
    if (peer) *peer = deepest;
    NSView *view = _cr_win32_view_nsview(deepest);
    if (!view) return nil;
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    NSView *content = window.contentView;
    if (content && w->content &&
        _crb_view_contains((__bridge CRViewPeer)w->content, (__bridge CRViewPeer)deepest)) {
        /* -hitTest: as the views define it */
        return [content hitTest:_cr_window_point(w, px, py)];
    }
    return view;
}

NSPoint _cr_win32_input_window_point(_CRWin32Window *w, int px, int py) {
    return _cr_window_point(w, px, py);
}

NSView *_cr_win32_input_view_at(_CRWin32Window *w, int px, int py, _CRWin32View *__strong *peer) {
    _CRWin32View *found = nil;
    NSView *view = _cr_view_at(w, px, py, &found);
    if (peer) *peer = found;
    return view;
}

/* What the peers of the view which got the press, and those around it, are told of it afterwards */
static _CRWin32View *_cr_pressed_peer(NSView *view) {
    /* (the clip view of a scroll view has no place among the peers: its scroll view has) */
    if ([view isKindOfClass:[NSClipView class]] && [view.superview isKindOfClass:[NSScrollView class]]) view = view.superview;
    CRViewPeer peer = [view _peer];
    return peer ? _cr_win32_view(peer) : nil;
}

/* --- Mouse buttons --- */

static unsigned _cr_button(UINT message, WPARAM wparam) {
    switch (message) {
        case WM_LBUTTONDOWN:
        case WM_LBUTTONUP:
        case WM_LBUTTONDBLCLK:
            return CRButtonPrimary;
        case WM_RBUTTONDOWN:
        case WM_RBUTTONUP:
        case WM_RBUTTONDBLCLK:
            return CRButtonSecondary;
        case WM_MBUTTONDOWN:
        case WM_MBUTTONUP:
        case WM_MBUTTONDBLCLK:
            return CRButtonMiddle;
        default:
            return GET_XBUTTON_WPARAM(wparam) == XBUTTON1 ? 8 : 9;
    }
}

static WPARAM _cr_button_mask(unsigned button) {
    switch (button) {
        case CRButtonPrimary: return MK_LBUTTON;
        case CRButtonSecondary: return MK_RBUTTON;
        case CRButtonMiddle: return MK_MBUTTON;
        case 8: return MK_XBUTTON1;
        default: return MK_XBUTTON2;
    }
}

int _cr_win32_click_count(_CRWin32Window *w, unsigned button, int px, int py) {
    DWORD time = (DWORD)GetMessageTime();
    BOOL again = w->clickButton == button && time - w->clickTime <= GetDoubleClickTime() &&
                 abs(px - w->clickPoint.x) <= GetSystemMetrics(SM_CXDOUBLECLK) / 2 &&
                 abs(py - w->clickPoint.y) <= GetSystemMetrics(SM_CYDOUBLECLK) / 2;
    w->clickCount = again ? w->clickCount + 1 : 1;
    w->clickButton = button;
    w->clickTime = time;
    w->clickPoint.x = px;
    w->clickPoint.y = py;
    return w->clickCount;
}

static void _cr_press(_CRWin32Window *w, unsigned button, int px, int py) {
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    _cr_win32_window_layout_if_needed(w);
    _CRCursorMouseMoved();
    int count = _cr_win32_click_count(w, button, px, py);
    NSEventModifierFlags flags = _cr_win32_modifiers();
    NSPoint point = _cr_window_point(w, px, py);
    /* the window sees every press first; a window subclass which swallows it takes it from everybody */
    if (!_CRWindowSendMouseDown(window, button, count, flags, point)) return;
    _CRWin32View *peer = nil;
    NSView *hit = _cr_view_at(w, px, py, &peer);
    if (!hit) return;
    /* a primary click gives the focus to a view which takes it */
    if (button == CRButtonPrimary && window.firstResponder != hit && _CRViewAcceptsFocusByItself(hit) &&
        [hit validateProposedFirstResponder:hit forEvent:NSApp.currentEvent]) {
        [window makeFirstResponder:hit];
    }
    /* what a peer does with a press itself (a list selects the row) */
    double scale = _cr_win32_window_scale(w);
    if ([hit isKindOfClass:[NSSplitView class]] && peer && _cr_win32_view_nsview(peer) != hit) {
        /* the divider of a split view took the press from the pane under its grab margin: the peers of the pane (a list,
           which would select the row there) are not told of it, only the ones from the split view outwards */
        peer = _cr_pressed_peer(hit);
    }
    for (_CRWin32View *v = peer; v; v = v->parent) {
        int x, y;
        _cr_win32_view_origin(v, &x, &y);
        [v pointerPressed:button clicks:count modifiers:flags x:px / scale - x y:py / scale - y];
    }
    if (!w->nsWindow) return;
    w->pressView = hit;
    w->pressButton = button;
    w->pressActive = YES;
    w->dragPoint = point;
    w->pressPoint = point;
    if (!w->popup) SetCapture(w->hwnd); /* (the owner of a popup has it) */
    _CRViewMouseDown(hit, button, count, flags, point);
}

/* The release goes to the view which got the press, wherever the pointer is now */
static void _cr_release(_CRWin32Window *w, unsigned button, int px, int py) {
    if (!w->pressActive || w->pressButton != button) return;
    NSView *view = w->pressView;
    w->pressActive = NO;
    w->pressView = nil;
    if (GetCapture() == w->hwnd && !_cr_win32_popup_session_is_open()) ReleaseCapture();
    if (view && button == CRButtonPrimary) {
        for (_CRWin32View *v = _cr_pressed_peer(view); v; v = v->parent) [v pointerReleased];
    }
    if (view) _CRViewMouseUp(view, button, w->clickCount, _cr_win32_modifiers(), _cr_window_point(w, px, py));
}

void _cr_win32_input_take_press(_CRWin32Window *w) {
    if (!w->pressActive) return;
    NSView *view = w->pressView;
    unsigned button = w->pressButton;
    w->pressActive = NO;
    w->pressView = nil;
    w->clickButton = 0;
    if (GetCapture() == w->hwnd) ReleaseCapture();
    if (view && button == CRButtonPrimary) _CRViewPrimaryDragEnded(view, w->dragPoint);
}

/* Another window took the pointer: there will be no release */
static void _cr_press_lost(_CRWin32Window *w) {
    if (!w->pressActive) return;
    NSView *view = w->pressView;
    w->pressActive = NO;
    w->pressView = nil;
    if (!view) return;
    if (w->pressButton == CRButtonPrimary) {
        _CRViewPrimaryDragEnded(view, w->dragPoint);
    } else {
        _CRViewMouseUp(view, w->pressButton, 1, _cr_win32_modifiers(), w->dragPoint);
    }
}

/* --- Tool tips --- */

static WCHAR _cr_no_tip[1] = { 0 };

/* owner: the window the tool tip goes with, NULL: none */
static HWND _cr_tip_control_new(HWND owner) {
    CR_ACTCTX_SCOPE;
    return CreateWindowExW(WS_EX_TOPMOST, TOOLTIPS_CLASSW, NULL, WS_POPUP | TTS_ALWAYSTIP | TTS_NOPREFIX, 0, 0, 0, 0,
                           owner, NULL, GetModuleHandleW(NULL), NULL);
}

void _cr_win32_native_tip_changed(_CRWin32View *v) {
    if (v->tipControl) DestroyWindow(v->tipControl);
    v->tipControl = NULL;
    if (!v->hwnd || !v->toolTip.length) return;
    v->tipControl = _cr_tip_control_new(NULL); /* (the control moves between windows) */
    if (!v->tipControl) return;
    v->tipDark = NO;
    _cr_win32_give_dark_look(v->tipControl, &v->tipDark);
    WCHAR *text = _cr_win32_wstring(v->toolTip);
    TTTOOLINFOW tool = { 0 };
    tool.cbSize = TTTOOLINFOW_V2_SIZE;
    tool.uFlags = TTF_IDISHWND | TTF_SUBCLASS;
    tool.hwnd = v->hwnd;
    tool.uId = (UINT_PTR)v->hwnd;
    tool.lpszText = text;
    SendMessageW(v->tipControl, TTM_ADDTOOLW, 0, (LPARAM)&tool); /* the text is copied */
    free(text);
}

/* The window's tool tip is that of the peer under the pointer, or of the nearest one around it which has one (as
   AppKit's views); its tool covers that peer, so that the tip shows again after a rest over another one */
static void _cr_update_tip(_CRWin32Window *w, _CRWin32View *peer) {
    _CRWin32View *owner = nil;
    for (_CRWin32View *v = peer; v && !owner; v = v->parent) {
        if (v->toolTip.length > 0) owner = v;
    }
    NSString *text = owner ? owner->toolTip : nil;
    RECT rect = { 0, 0, 0, 0 };
    if (owner) {
        int ox = 0, oy = 0;
        _cr_win32_view_origin(owner, &ox, &oy);
        double scale = _cr_win32_window_scale(w);
        rect.left = (LONG)(ox * scale + 0.5);
        rect.top = (LONG)(oy * scale + 0.5);
        rect.right = (LONG)((ox + owner->width) * scale + 0.5);
        rect.bottom = (LONG)((oy + owner->height) * scale + 0.5);
    }
    if ((text == w->tipText || [text isEqualToString:w->tipText]) && EqualRect(&rect, &w->tipRect)) return;
    if (!w->tipControl) {
        if (!text || !w->hwnd) return;
        w->tipControl = _cr_tip_control_new(w->hwnd); /* (destroyed with the window) */
        if (!w->tipControl) return;
        w->tipDark = NO;
        _cr_win32_give_dark_look(w->tipControl, &w->tipDark);
        TTTOOLINFOW tool = { 0 };
        tool.cbSize = TTTOOLINFOW_V2_SIZE;
        tool.uFlags = TTF_SUBCLASS;
        tool.hwnd = w->hwnd;
        tool.uId = 1;
        tool.lpszText = _cr_no_tip;
        SendMessageW(w->tipControl, TTM_ADDTOOLW, 0, (LPARAM)&tool);
    }
    SendMessageW(w->tipControl, TTM_POP, 0, 0);
    TTTOOLINFOW tool = { 0 };
    tool.cbSize = TTTOOLINFOW_V2_SIZE;
    tool.hwnd = w->hwnd;
    tool.uId = 1;
    tool.rect = rect;
    SendMessageW(w->tipControl, TTM_NEWTOOLRECTW, 0, (LPARAM)&tool);
    WCHAR *wide = text ? _cr_win32_wstring(text) : NULL;
    tool.lpszText = wide ? wide : _cr_no_tip;
    SendMessageW(w->tipControl, TTM_UPDATETIPTEXTW, 0, (LPARAM)&tool); /* (empty: none shows) */
    free(wide);
    w->tipText = [text copy];
    w->tipRect = rect;
}

/* The expansion tool tip: a tool tip of the system which is told where to be and when, over the text it shows in full. It
   leaves the mouse to what is below it. */
static HWND g_expansionTip;
static HFONT g_expansionFont;

void _crb_expansion_tip_hide(void) {
    if (IsWindow(g_expansionTip)) DestroyWindow(g_expansionTip); /* (it may have gone with its window) */
    g_expansionTip = NULL;
    if (g_expansionFont) DeleteObject(g_expansionFont);
    g_expansionFont = NULL;
}

BOOL _crb_expansion_tip_show(CRViewPeer peer, NSString *text, NSFont *font, NSRect textRect) {
    _crb_expansion_tip_hide();
    _CRWin32View *v = peer ? _cr_win32_view(peer) : nil;
    _CRWin32Window *w = v ? _cr_win32_view_window(v) : nil;
    if (!w || !w->hwnd || !IsWindowVisible(w->hwnd)) return NO;
    g_expansionTip = _cr_tip_control_new(w->hwnd);
    if (!g_expansionTip) return NO;
    BOOL dark = NO;
    _cr_win32_give_dark_look(g_expansionTip, &dark);
    double scale = _cr_win32_window_scale(w);
    g_expansionFont = _cr_win32_font_create(font.fontName, font.pointSize, font.isBold, font.isItalic, scale);
    if (g_expansionFont) SendMessageW(g_expansionTip, WM_SETFONT, (WPARAM)g_expansionFont, FALSE);

    WCHAR *wide = _cr_win32_wstring(text);
    TTTOOLINFOW tool = { 0 };
    tool.cbSize = TTTOOLINFOW_V2_SIZE;
    tool.uFlags = TTF_TRACK | TTF_ABSOLUTE | TTF_TRANSPARENT;
    tool.hwnd = w->hwnd;
    tool.uId = 1;
    tool.lpszText = wide ? wide : _cr_no_tip;
    SendMessageW(g_expansionTip, TTM_ADDTOOLW, 0, (LPARAM)&tool); /* the text is copied */
    /* its size (the tool tip itself does not know it before it shows) */
    RECT textSize = { 0, 0, 0, 0 };
    HDC dc = GetDC(g_expansionTip);
    HGDIOBJ old = SelectObject(dc, (HGDIOBJ)SendMessageW(g_expansionTip, WM_GETFONT, 0, 0));
    DrawTextW(dc, tool.lpszText, -1, &textSize, DT_CALCRECT | DT_NOPREFIX);
    SelectObject(dc, old);
    ReleaseDC(g_expansionTip, dc);
    free(wide);

    /* where the text goes, on the screen; the tool tip has a margin around it */
    int ox = 0, oy = 0;
    _cr_win32_view_origin(v, &ox, &oy);
    POINT at = { (LONG)floor((ox + NSMinX(textRect)) * scale + 0.5), (LONG)floor((oy + NSMidY(textRect)) * scale + 0.5) };
    ClientToScreen(w->hwnd, &at);
    RECT frame = { at.x, at.y - textSize.bottom / 2, at.x + textSize.right, at.y - textSize.bottom / 2 + textSize.bottom };
    SendMessageW(g_expansionTip, TTM_ADJUSTRECT, TRUE, (LPARAM)&frame);
    int left = frame.left, top = frame.top, width = frame.right - frame.left;
    MONITORINFO monitor = { .cbSize = sizeof(monitor) };
    if (GetMonitorInfoW(MonitorFromWindow(w->hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) {
        if (left + width > monitor.rcMonitor.right) left = monitor.rcMonitor.right - width;
        if (left < monitor.rcMonitor.left) left = monitor.rcMonitor.left;
    }
    SendMessageW(g_expansionTip, TTM_TRACKPOSITION, 0, MAKELPARAM(left, top));
    SendMessageW(g_expansionTip, TTM_TRACKACTIVATE, TRUE, (LPARAM)&tool);
    return YES;
}

/* --- Motion --- */

static void _cr_motion(_CRWin32Window *w, WPARAM wparam, int px, int py) {
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    _cr_win32_window_layout_if_needed(w);
    if (!w->trackingLeave && !w->popup) { /* (the system tells nobody while a window has the capture: CRPopup.m does) */
        TRACKMOUSEEVENT track = { sizeof(track), TME_LEAVE, w->hwnd, 0 };
        w->trackingLeave = TrackMouseEvent(&track) != 0;
    }
    _CRCursorMouseMoved();
    NSPoint point = _cr_window_point(w, px, py);
    if (w->pressActive) {
        if (!(wparam & _cr_button_mask(w->pressButton))) {
            _cr_release(w, w->pressButton, px, py); /* the button went up without telling */
        } else {
            NSView *view = w->pressView;
            /* a press which turned into a drag is not the first half of a double click */
            if (abs(px - w->clickPoint.x) > GetSystemMetrics(SM_CXDOUBLECLK) / 2 ||
                abs(py - w->clickPoint.y) > GetSystemMetrics(SM_CYDOUBLECLK) / 2) {
                w->clickButton = 0;
            }
            double dx = point.x - w->dragPoint.x, dy = w->dragPoint.y - point.y;
            w->dragPoint = point;
            if (view && w->pressButton == CRButtonPrimary) {
                for (_CRWin32View *v = _cr_pressed_peer(view); v && w->pressActive; v = v->parent) {
                    [v pointerDraggedByX:point.x - w->pressPoint.x y:w->pressPoint.y - point.y];
                }
                if (!w->pressActive) return; /* a drag session has started */
            }
            if (view) _CRViewMouseDraggedButton(view, w->pressButton, _cr_win32_modifiers(), point, dx, dy);
            return;
        }
    }
    NSUInteger serial = _CRCursorSetSerial;
    _CRWin32View *peer = nil;
    NSView *hit = _cr_view_at(w, px, py, &peer);
    _cr_update_tip(w, peer);
    if (hit) _CRViewMouseMoved(hit, point);
    else _CRWindowPointerLeft(window);
    /* what a view set while the motion was handled, else what a peer asks for, else the cursor rects */
    const char *name = NULL;
    if (serial != _CRCursorSetSerial) {
        name = _CRCursorSetName();
    } else {
        for (_CRWin32View *v = peer; v && !name; v = v->parent) name = v->cursorName.UTF8String;
        if (!name && hit) name = [[window _cursorRectCursorAtPoint:point] _cursorName];
    }
    name = _CRCursorVisibleName(name);
    _cr_win32_window_set_cursor(w, name ? [NSString stringWithUTF8String:name] : nil);
}

_CRWin32WindowUnderPointer _cr_win32_window_under_pointer;

static HWND _cr_window_under_pointer(void) {
    if (_cr_win32_window_under_pointer) return _cr_win32_window_under_pointer();
    POINT p;
    if (!GetCursorPos(&p)) return NULL;
    HWND hwnd = WindowFromPoint(p);
    RECT client;
    if (!hwnd || !ScreenToClient(hwnd, &p) || !GetClientRect(hwnd, &client)) return NULL;
    return PtInRect(&client, p) ? hwnd : NULL;
}

/* The system says that the pointer left the window also when it went onto a native control in it, and the other way
   round: the views are told only when it is over neither */
static BOOL _cr_pointer_is_still_in(_CRWin32Window *w) {
    HWND under = _cr_window_under_pointer();
    if (!under || !w->hwnd) return NO;
    return under == w->hwnd || (IsChild(w->hwnd, under) && _cr_win32_native_is_peer(under));
}

static void _cr_pointer_left(_CRWin32Window *w) {
    if (w->pressActive || _cr_pointer_is_still_in(w)) return;
    _CRWindowPointerLeft((__bridge NSWindow *)w->nsWindow);
    _cr_update_tip(w, nil);
    _cr_win32_window_set_cursor(w, nil);
}

BOOL _cr_win32_input_window_takes_press(_CRWin32Window *w, unsigned button, int px, int py) {
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    if (!window) return NO;
    int count = _cr_win32_click_count(w, button, px, py);
    return !_CRWindowSendMouseDown(window, button, count, _cr_win32_modifiers(), _cr_window_point(w, px, py));
}

void _cr_win32_input_native_motion(_CRWin32Window *w, HWND hwnd, WPARAM wparam, LPARAM lparam) {
    /* (with a button down it is the control's drag) */
    if (w->pressActive || (wparam & (MK_LBUTTON | MK_RBUTTON | MK_MBUTTON | MK_XBUTTON1 | MK_XBUTTON2))) return;
    TRACKMOUSEEVENT track = { sizeof(track), TME_LEAVE, hwnd, 0 };
    TrackMouseEvent(&track);
    POINT p = { GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam) };
    MapWindowPoints(hwnd, w->hwnd, &p, 1);
    _CRWin32View *peer = nil;
    NSView *hit = _cr_view_at(w, p.x, p.y, &peer);
    if (hit) _CRViewMouseMoved(hit, _cr_window_point(w, p.x, p.y));
}

void _cr_win32_input_native_leave(_CRWin32Window *w) {
    _cr_pointer_left(w);
}

static void _cr_wheel(_CRWin32Window *w, BOOL horizontal, WPARAM wparam, LPARAM lparam) {
    POINT p = { GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam) };
    ScreenToClient(w->hwnd, &p);
    _cr_win32_window_layout_if_needed(w);
    _CRWin32View *peer = nil;
    NSView *hit = _cr_view_at(w, p.x, p.y, &peer);
    if (!hit) return;
    /* positive is right and down */
    double delta = GET_WHEEL_DELTA_WPARAM(wparam) / (double)WHEEL_DELTA;
    double dx = horizontal ? delta : 0.0, dy = horizontal ? 0.0 : -delta;
    if (_CRViewScroll(hit, dx, dy)) return;
    /* no view took it: the scroll view around does */
    for (_CRWin32View *v = peer; v; v = v->parent) {
        if ([v wheelByX:dx y:dy]) return;
    }
}

/* --- Keys --- */

static NSView *_cr_focus_view_of(_CRWin32Window *w) {
    return w->focus && w->focus->view ? (__bridge NSView *)w->focus->view : nil;
}

CRKey _cr_win32_typed_key(WPARAM wparam, LPARAM lparam, uint32_t character, NSEventModifierFlags *flags) {
    BOOL altGr = GetKeyState(VK_RMENU) < 0 && GetKeyState(VK_LCONTROL) < 0 && GetKeyState(VK_RCONTROL) >= 0;
    if (character < 0x20 || character == 0x7f || (!altGr && (*flags & NSEventModifierFlagControl))) {
        return (CRKey)_cr_win32_key_char(wparam, lparam);
    }
    if (altGr) *flags &= ~(NSEventModifierFlags)(NSEventModifierFlagControl | NSEventModifierFlagOption);
    return (CRKey)character; /* (what the layout types: a shortcut is looked for with _crb_shortcut_key) */
}

/* YES: the key is used up */
static BOOL _cr_key_down(_CRWin32Window *w, WPARAM wparam, LPARAM lparam) {
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    unsigned keycode = (unsigned)(HIWORD(lparam) & 0x1ff); /* the scan code */
    NSEventModifierFlags flags = _cr_win32_modifiers();
    CRKey key = _cr_win32_named_key(wparam, lparam);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(window, key, keycode, flags, YES);
        return NO;
    }
    if (!key) {
        /* TranslateMessage has put the character of the key into the queue: that of a dead key combination too */
        MSG msg;
        if (PeekMessageW(&msg, w->hwnd, WM_DEADCHAR, WM_DEADCHAR, PM_REMOVE)) return YES;
        BOOL typed = PeekMessageW(&msg, w->hwnd, WM_CHAR, WM_CHAR, PM_REMOVE) != 0;
        key = _cr_win32_typed_key(wparam, lparam, typed ? (uint32_t)msg.wParam : 0, &flags);
    }
    _CRMenuBarForgetAlt();
    if (!key) return NO;
    CRViewPeer focus = (__bridge CRViewPeer)w->focus;
    _CRKeyRepeats = (HIWORD(lparam) & KF_REPEAT) != 0;
    BOOL used = _CRWindowKeyPressed(window, focus, key, keycode, flags);
    /* (the window may have given it to keyDown: already, looking for someone who cancels on Escape) */
    if (!used && !_CRWindowKeyReachedView()) {
        NSView *view = _cr_focus_view_of(w);
        if (view) used = _CRViewKeyDown(view, key, keycode, flags);
    }
    if (!used && w->focus) used = [w->focus keyUnused:key modifiers:flags];
    if (!used && (key == CRKeyTab || key == CRKeyBackTab) &&
        !(flags & (NSEventModifierFlagControl | NSEventModifierFlagOption)) && w->nsWindow) {
        _crb_window_move_focus((__bridge CRWindowPeer)w, key == CRKeyTab);
        used = YES;
    }
    if (used) {
        MSG msg;
        PeekMessageW(&msg, w->hwnd, WM_SYSCHAR, WM_SYSCHAR, PM_REMOVE); /* else the system beeps */
    }
    return used;
}

BOOL _cr_win32_control_key(_CRWin32Window *w, WPARAM wparam, LPARAM lparam, BOOL editing) {
    if (!w->nsWindow || !w->root) return NO;
    NSWindow *window = (__bridge NSWindow *)w->nsWindow; /* kept alive while the key is handled */
    (void)window;
    if (!editing) return _cr_key_down(w, wparam, lparam);
    /* The character of a key stays in the queue for the control, unless a local event monitor takes the key. AltGr
       types. */
    NSEventModifierFlags flags = _cr_win32_modifiers();
    CRKey key = _cr_win32_named_key(wparam, lparam);
    if (!key) {
        BOOL altGr = GetKeyState(VK_RMENU) < 0 && GetKeyState(VK_LCONTROL) < 0 && GetKeyState(VK_RCONTROL) >= 0;
        /* (with the Windows key a key types nothing, there may be no character to wait for) */
        if (altGr || !(flags & (NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand))) {
            MSG msg;
            /* (a dead key or a key of an input method has no character yet: it is the control's) */
            if (!w->hwnd || !PeekMessageW(&msg, w->hwnd, WM_CHAR, WM_CHAR, PM_NOREMOVE) || msg.wParam < 0x20 ||
                msg.wParam == 0x7f || IS_HIGH_SURROGATE(msg.wParam) || IS_LOW_SURROGATE(msg.wParam)) {
                return NO;
            }
            key = (CRKey)msg.wParam;
            if (altGr) flags &= ~(NSEventModifierFlags)(NSEventModifierFlagControl | NSEventModifierFlagOption);
        } else {
            key = (CRKey)_cr_win32_key_char(wparam, lparam);
        }
    }
    unsigned keycode = (unsigned)(HIWORD(lparam) & 0x1ff);
    if (_CRKeyModifierFlag(key)) {
        /* (Alt alone goes into the menu bar, also from a text field) */
        if (w->menuView || w->menuHidden) _CRWindowFlagsChanged(window, key, keycode, flags, YES);
        return NO;
    }
    _CRMenuBarForgetAlt();
    if (!key) return NO;
    CRViewPeer focus = (__bridge CRViewPeer)w->focus;
    _CRKeyRepeats = (HIWORD(lparam) & KF_REPEAT) != 0;
    BOOL used = _CRWindowKeyPressed(window, focus, key, keycode, flags);
    if (!used && (key == CRKeyTab || key == CRKeyBackTab) &&
        !(flags & (NSEventModifierFlagControl | NSEventModifierFlagOption)) && w->nsWindow) {
        _crb_window_move_focus((__bridge CRWindowPeer)w, key == CRKeyTab);
        used = YES;
    }
    if (used) {
        /* (of any window: who used the key may have taken the control out of this one, a cell of a table) */
        MSG msg;
        PeekMessageW(&msg, NULL, WM_CHAR, WM_CHAR, PM_REMOVE);
        PeekMessageW(&msg, NULL, WM_SYSCHAR, WM_SYSCHAR, PM_REMOVE);
    }
    return used;
}

void _cr_win32_control_key_up(_CRWin32Window *w, WPARAM wparam, LPARAM lparam) {
    CRKey key = (w->menuView || w->menuHidden) && w->nsWindow ? _cr_win32_named_key(wparam, lparam) : CRKeyNone;
    if (!_CRKeyModifierFlag(key)) return;
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    _CRWindowFlagsChanged(window, key, (unsigned)(HIWORD(lparam) & 0x1ff), _cr_win32_modifiers(), NO);
}

static void _cr_key_up(_CRWin32Window *w, WPARAM wparam, LPARAM lparam) {
    NSWindow *window = (__bridge NSWindow *)w->nsWindow;
    unsigned keycode = (unsigned)(HIWORD(lparam) & 0x1ff);
    NSEventModifierFlags flags = _cr_win32_modifiers();
    CRKey key = _cr_win32_named_key(wparam, lparam);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(window, key, keycode, flags, NO);
        return;
    }
    if (!key) key = (CRKey)_cr_win32_key_char(wparam, lparam);
    NSView *view = _cr_focus_view_of(w);
    if (view && key) _CRViewKeyUp(view, key, keycode, flags);
}

BOOL _cr_win32_input(_CRWin32Window *w, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    if (!w->nsWindow || !w->root) return NO;
    NSWindow *window = (__bridge NSWindow *)w->nsWindow; /* kept alive while its views handle the message */
    (void)window;
    int x = GET_X_LPARAM(lparam), y = GET_Y_LPARAM(lparam);
    *result = 0;
    switch (message) {
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
        case WM_RBUTTONDOWN:
        case WM_RBUTTONDBLCLK:
        case WM_MBUTTONDOWN:
        case WM_MBUTTONDBLCLK:
            _cr_press(w, _cr_button(message, wparam), x, y);
            return YES;
        case WM_LBUTTONUP:
        case WM_RBUTTONUP:
        case WM_MBUTTONUP:
            _cr_release(w, _cr_button(message, wparam), x, y);
            return YES;
        case WM_XBUTTONDOWN:
        case WM_XBUTTONDBLCLK:
            _cr_press(w, _cr_button(message, wparam), x, y);
            *result = TRUE;
            return YES;
        case WM_XBUTTONUP:
            _cr_release(w, _cr_button(message, wparam), x, y);
            *result = TRUE;
            return YES;
        case WM_CAPTURECHANGED:
            if ((HWND)lparam != w->hwnd) _cr_press_lost(w);
            return YES;
        case WM_MOUSEMOVE:
            _cr_motion(w, wparam, x, y);
            return YES;
        case WM_MOUSELEAVE:
            w->trackingLeave = NO;
            _cr_pointer_left(w);
            return YES;
        case WM_MOUSEWHEEL:
        case WM_MOUSEHWHEEL:
            _cr_wheel(w, message == WM_MOUSEHWHEEL, wparam, lparam);
            return YES;
        case WM_KEYDOWN:
        case WM_SYSKEYDOWN:
            /* what was not used goes on to the system (Alt+F4, the system menu) */
            return _cr_key_down(w, wparam, lparam);
        case WM_KEYUP:
        case WM_SYSKEYUP:
            _cr_key_up(w, wparam, lparam);
            return NO;
        default:
            return NO;
    }
}

#endif /* _WIN32 */
