/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRPopup.m (Windows): popup windows and their session (backend/_crb_popup.h).
 *
 * A popup is a WS_POPUP window of a class of its own with the procedure of every window (CRWindow.m). It is owned by the
 * owner of the session while it is shown, so it lies above it, and is never activated: the title bar of the owner stays
 * that of the active window, and the caret stays in its field.
 *
 * A transparent popup is a layered window: its back buffer has an alpha for each pixel and is given to the system as a
 * whole (UpdateLayeredWindow). The system asks such a window for no WM_PAINT and does not show its child windows: a native
 * control in it is painted into the back buffer (_cr_win32_native_paint_picture). One which is not transparent is painted
 * as any window, and its child windows show. The text field of a popup never gets the focus of the system, which would
 * make the popup the active window: it is sent the keys, the mouse places its caret, and its caret and its selection are
 * drawn here. An input method works for the window which has the focus, so its messages come there: what it composes is
 * drawn in the field and its result goes there. While no popup has a field, that window has no input method: what is typed
 * chooses rows.
 *
 * During the session the owner has the mouse capture, and every message of the mouse and the keyboard which comes to a
 * window of the program goes to _cr_win32_popup_message first. The keyboard focus stays where it is. A button which goes
 * down in another program's window goes to that one, which then becomes the active window: that ends the session, as it
 * ends the system's menus.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../backend/_crb_app.h"
#import "../backend/_crb_popup.h"
#import "../backend/_crb_theme.h"
#include <dwmapi.h>
#include <imm.h>
#include <math.h>
#include <shellscalingapi.h>
#include <wctype.h>
#include <windowsx.h>
#undef interface /* (a macro of the system's headers) */

/* What there is to know of a popup besides its window */
@interface _CRWin32PopupState : NSObject {
@public
    NSEdgeInsets insets;
    CRPopupSide side; /* without CRPopupSideMirrored: */
    BOOL mirrored;
    CRPopupPlacement placement;
    NSRect rect, area; /* what it is beside, and where it has to stay: pixels of the screen */
    NSRect shownPart;  /* points of the popup, Y down; empty: all of it */
    BYTE opacity;
    BOOL placed;
    BOOL leaving;      /* only to be seen (_crb_popup_let_go) */
    BOOL over;         /* it lies over the others (_crb_popup_show_over), and only parts of it are there: */
    HRGN mouseRegion;  /* those with the mouse, in pixels of its client area; NULL: none */
}
@end

@implementation _CRWin32PopupState
- (instancetype)init {
    self = [super init];
    if (self) opacity = 255;
    return self;
}
- (void)dealloc {
    if (mouseRegion) DeleteObject(mouseRegion);
}
@end

typedef enum { _CRMousePress, _CRMouseRelease, _CRMouseMove, _CRMouseWheel } _CRMouseKind;

static struct {
    BOOL open;
    POINT ownerAt;        /* the client area of the owner when the session began */
    unsigned ownerButton; /* went down in the owner before the session began, 0: none */
    BOOL passOn;          /* the press being handled goes to the owner after all */
    int passing;          /* a message is given to a window past the session */
    BOOL *stopped;        /* ends the innermost loop of _crb_popup_run, NULL: none runs */
} g;

static _CRWin32Window *g_owner;
/* The popups which are shown, also after the end of the session, the last one on top */
static NSMutableArray<_CRWin32Window *> *g_popups;
static _CRWin32Window *g_press; /* the popup whose views got a press: it gets the rest of it too */
static _CRWin32Window *g_hover; /* the popup whose views have the pointer */

static void _cr_input_method_begins(void);
static void _cr_input_method_follows(void);
static void _cr_input_method_ends(void);
static BOOL _cr_field_pressed(_CRWin32Window *found, UINT message, POINT screen);
static BOOL _cr_field_is_dragged(_CRMouseKind kind, WPARAM held, unsigned button, POINT screen);
static BOOL _cr_is_over_field(_CRWin32Window *found, POINT screen);
static void _cr_forget_drag(void);

static _CRWin32PopupState *_cr_state(_CRWin32Window *w) {
    return w->popup;
}

static BOOL _cr_is_shown(_CRWin32Window *w) {
    return [g_popups containsObject:w];
}

BOOL _cr_win32_popup_session_is_open(void) { return g.open; }

BOOL _crb_popup_available(void) { return YES; }

/* (always, since Windows 8; asked all the same, a system without the compositor would show the shadow as a black frame) */
BOOL _crb_popup_can_be_transparent(CRWindowPeer owner) {
    (void)owner;
    WINBOOL composed = FALSE;
    return SUCCEEDED(DwmIsCompositionEnabled(&composed)) && composed;
}

CRWindowPeer _crb_popup_window_create(void *window, NSSize size, BOOL transparent) {
    return _cr_win32_popup_peer_create(window, size, transparent, [[_CRWin32PopupState alloc] init]);
}

/* --- What of a popup is there --- */

/* A rectangle of points in whole pixels, all of those it touches */
static RECT _cr_pixel_rect(NSRect r, double scale) {
    RECT out = { (LONG)floor(NSMinX(r) * scale + 0.01), (LONG)floor(NSMinY(r) * scale + 0.01),
                 (LONG)ceil(NSMaxX(r) * scale - 0.01), (LONG)ceil(NSMaxY(r) * scale - 0.01) };
    return out;
}

/* Where the popup has the mouse: what is shown, without the insets */
static RECT _cr_input_rect(_CRWin32Window *w) {
    _CRWin32PopupState *p = _cr_state(w);
    double scale = _cr_win32_window_scale(w);
    RECT input;
    GetClientRect(w->hwnd, &input);
    input.left += (LONG)(p->insets.left * scale + 0.5);
    input.top += (LONG)(p->insets.top * scale + 0.5);
    input.right -= (LONG)(p->insets.right * scale + 0.5);
    input.bottom -= (LONG)(p->insets.bottom * scale + 0.5);
    if (NSIsEmptyRect(p->shownPart)) return input;
    RECT part = _cr_pixel_rect(p->shownPart, scale), both;
    IntersectRect(&both, &input, &part); /* (empty if they do not meet) */
    return both;
}

static BOOL _cr_has_mouse_in_client(_CRWin32Window *w, POINT client) {
    _CRWin32PopupState *p = _cr_state(w);
    if (p->leaving) return NO;
    if (p->over) return p->mouseRegion && PtInRegion(p->mouseRegion, client.x, client.y);
    RECT input = _cr_input_rect(w);
    return PtInRect(&input, client) != 0;
}

BOOL _cr_win32_popup_has_mouse_at(_CRWin32Window *w, LPARAM lparam) {
    if (!g.open || !w->hwnd) return NO;
    POINT p = { GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam) };
    ScreenToClient(w->hwnd, &p);
    return _cr_has_mouse_in_client(w, p);
}

/* A copy of the back buffer with nothing outside of the shown part; NULL if that fails */
static CGImageRef _cr_cut_picture(_CRWin32Window *w) {
    RECT part = _cr_pixel_rect(_cr_state(w)->shownPart, _cr_win32_window_scale(w));
    CGImageRef cut = _cr_image_copy(w->back);
    size_t stride;
    unsigned char *pixels = cut ? _cr_image_pixels(cut, &stride) : NULL;
    if (!pixels) return cut;
    int width = (int)CGImageGetWidth(cut), height = (int)CGImageGetHeight(cut);
    for (int y = 0; y < height; y++) {
        uint32_t *row = (uint32_t *)(void *)(pixels + (size_t)y * stride);
        BOOL inside = y >= part.top && y < part.bottom;
        for (int x = 0; x < width; x++) {
            if (!inside || x < part.left || x >= part.right) row[x] = 0;
        }
    }
    return cut;
}

/* What was painted last becomes what is on the screen, at the place the window has */
static void _cr_show_picture(_CRWin32Window *w) {
    if (!w->back) return;
    CGImageRef cut = NSIsEmptyRect(_cr_state(w)->shownPart) ? NULL : _cr_cut_picture(w), image = cut ?: w->back;
    size_t stride;
    _cr_image_pixels(image, &stride); /* what was drawn has arrived in the bitmap */
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    SIZE size = { (LONG)CGImageGetWidth(image), (LONG)CGImageGetHeight(image) };
    POINT zero = { 0, 0 };
    BLENDFUNCTION blend = { AC_SRC_OVER, 0, _cr_state(w)->opacity, AC_SRC_ALPHA };
    UpdateLayeredWindow(w->hwnd, NULL, NULL, &size, memory, &zero, 0, &blend, ULW_ALPHA);
    SelectObject(memory, old);
    DeleteDC(memory);
    if (cut) CGImageRelease(cut);
}

void _cr_win32_popup_render(_CRWin32Window *w) {
    if (_cr_is_shown(w) && _cr_state(w)->placed && _cr_win32_popup_paint(w) && w->layered) _cr_show_picture(w);
}

BOOL _crb_popup_has_opacity(CRWindowPeer peer) {
    return ((__bridge _CRWin32Window *)peer)->hwnd != NULL;
}

void _crb_popup_set_opacity(CRWindowPeer peer, CGFloat opacity) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer;
    _CRWin32PopupState *p = _cr_state(w);
    BYTE alpha = (BYTE)(MAX(0.0, MIN(1.0, opacity)) * 255 + 0.5);
    if (!w->hwnd || p->opacity == alpha) return;
    p->opacity = alpha;
    if (w->layered) {
        if (_cr_is_shown(w) && p->placed) _cr_show_picture(w);
        return;
    }
    /* a layered window too, but one which is painted by WM_PAINT and shows its child windows. It stays one. */
    LONG_PTR style = GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
    if (!(style & WS_EX_LAYERED)) SetWindowLongPtrW(w->hwnd, GWL_EXSTYLE, style | WS_EX_LAYERED);
    SetLayeredWindowAttributes(w->hwnd, 0, alpha, LWA_ALPHA);
}

void _crb_popup_set_shown_part(CRWindowPeer peer, NSRect part) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer;
    _CRWin32PopupState *p = _cr_state(w);
    if (!w->hwnd || NSEqualRects(p->shownPart, part)) return;
    p->shownPart = part;
    if (w->layered) {
        if (_cr_is_shown(w) && p->placed) _cr_show_picture(w);
        return;
    }
    RECT r = _cr_pixel_rect(part, _cr_win32_window_scale(w));
    SetWindowRgn(w->hwnd, NSIsEmptyRect(part) ? NULL : CreateRectRgnIndirect(&r), TRUE); /* (the system owns the region) */
}

/* --- The place --- */

static double _cr_monitor_scale(HMONITOR monitor) {
    UINT x = 96, y = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y)) || !x) x = 96;
    return x / 96.0;
}

/* Works out the place in the area and puts the window there; size is in points, with the insets. NO: it was closed
   meanwhile. */
static BOOL _cr_place(_CRWin32Window *w, NSSize size, NSRect area) {
    _CRWin32PopupState *p = _cr_state(w);
    double scale = _cr_win32_window_scale(w);
    NSSize visible = NSMakeSize((size.width - p->insets.left - p->insets.right) * scale,
                                (size.height - p->insets.top - p->insets.bottom) * scale);
    NSRect frame = _CRPopupPlaceInArea(p->rect, visible, p->mirrored ? p->side | CRPopupSideMirrored : p->side, area,
                                       &p->placement);
    /* (whole points, as the size of the window is given in them; one which opened upwards still reaches the rectangle) */
    p->placement.height = floor(p->placement.height / scale + 0.01);
    p->placement.room = floor(p->placement.room / scale + 0.01);
    if (p->placement.above) frame.origin.y = NSMaxY(frame) - p->placement.height * scale;
    p->placed = YES;
    _CRPopupPlaced(w->nsWindow, p->placement); /* (gives the window its size) */
    if (!_cr_is_shown(w) || !w->hwnd) return NO;
    SetWindowPos(w->hwnd, NULL, (int)floor(frame.origin.x - p->insets.left * scale + 0.5),
                 (int)floor(frame.origin.y - p->insets.top * scale + 0.5), 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    _cr_win32_popup_render(w);
    return _cr_is_shown(w);
}

BOOL _crb_popup_show(CRWindowPeer peer, CRWindowPeer parentPeer, CRViewPeer parentContent, NSRect rect, CRPopupSide side,
                     NSEdgeInsets insets) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer, *parent = (__bridge _CRWin32Window *)parentPeer;
    _CRWin32PopupState *p = _cr_state(w);
    if (!g.open || !p || !w->hwnd || !w->nsWindow || !parent->hwnd || !IsWindowVisible(parent->hwnd)) return NO;
    _cr_win32_window_layout_if_needed(parent);
    _CRWin32View *content = parentContent ? _cr_win32_view(parentContent) : parent->root;
    int left = 0, top = 0;
    _cr_win32_view_origin(content, &left, &top);
    RECT r = _cr_pixel_rect(NSMakeRect(left + rect.origin.x, top + content->height - NSMaxY(rect), rect.size.width,
                                       rect.size.height), _cr_win32_window_scale(parent));
    POINT origin = { 0, 0 };
    ClientToScreen(parent->hwnd, &origin);
    p->rect = NSMakeRect(origin.x + r.left, origin.y + r.top, MAX(r.right - r.left, 0), MAX(r.bottom - r.top, 0));
    p->mirrored = (side & CRPopupSideMirrored) != 0;
    p->side = side & ~CRPopupSideMirrored;
    p->insets = insets;

    /* on the monitor of what it is beside, in the scale of that one: the parent may have another */
    POINT middle = { (LONG)NSMidX(p->rect), (LONG)NSMidY(p->rect) };
    HMONITOR monitor = MonitorFromPoint(middle, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (!GetMonitorInfoW(monitor, &info)) return NO;
    const RECT *area = g_owner->fullScreen ? &info.rcMonitor : &info.rcWork; /* (the task bar is not to be seen then) */
    p->area = NSMakeRect(area->left, area->top, area->right - area->left, area->bottom - area->top);

    int width = 0, height = 0;
    _crb_window_size(peer, &width, &height);
    _cr_win32_popup_set_scale(w, _cr_monitor_scale(monitor));
    SetWindowLongPtrW(w->hwnd, GWLP_HWNDPARENT, (LONG_PTR)g_owner->hwnd);
    if (!g_popups) g_popups = [NSMutableArray array];
    [g_popups addObject:w];
    if (!_cr_place(w, NSMakeSize(width, height), p->area)) return NO;
    /* (it is painted already: a layered one appears with its picture, the other one is erased with it) */
    SetWindowPos(w->hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW);
    if (!w->layered && w->hwnd) UpdateWindow(w->hwnd);
    return _cr_is_shown(w);
}

BOOL _crb_popup_resize(CRWindowPeer peer, NSSize size) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer;
    _CRWin32PopupState *p = _cr_state(w);
    if (!_cr_is_shown(w) || !p->placed || !w->hwnd || p->over) return NO;
    /* the same side: the area ends at the rectangle on the other one */
    NSRect area = p->area;
    CGFloat right = NSMaxX(area), bottom = NSMaxY(area);
    if (p->side == CRPopupSideRight) {
        if (p->placement.left) {
            area.size.width = NSMinX(p->rect) - area.origin.x;
        } else {
            area.origin.x = MIN(NSMaxX(p->rect), right);
            area.size.width = right - area.origin.x;
        }
    } else if (p->placement.above) {
        area.size.height = NSMinY(p->rect) - area.origin.y;
    } else {
        area.origin.y = NSMaxY(p->rect);
        area.size.height = bottom - area.origin.y;
    }
    _cr_place(w, size, area);
    return YES;
}

/* It has no part in the session any more */
static void _cr_retire(_CRWin32Window *w) {
    if (g_press == w) g_press = nil;
    if (g_hover == w) g_hover = nil;
    if (w->focus) {
        _cr_forget_drag();
        _cr_input_method_follows();
    }
}

static void _cr_forget(_CRWin32Window *w) {
    [g_popups removeObject:w];
    _cr_retire(w);
}

/* With WS_EX_TRANSPARENT a layered window leaves the mouse to what is below it, also to windows of other programs */
BOOL _crb_popup_let_go(CRWindowPeer peer) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer;
    if (!_cr_is_shown(w) || !w->hwnd || !w->layered || !_cr_state(w)->placed || !IsWindowVisible(w->hwnd)) return NO;
    _cr_state(w)->leaving = YES;
    _cr_retire(w);
    SetWindowLongPtrW(w->hwnd, GWL_EXSTYLE, GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE) | WS_EX_TRANSPARENT);
    return YES;
}

void _crb_popup_hide(CRWindowPeer peer) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer;
    if (!_cr_is_shown(w)) return;
    _cr_forget(w);
    if (!w->hwnd) return;
    ShowWindow(w->hwnd, SW_HIDE);
    SetWindowLongPtrW(w->hwnd, GWLP_HWNDPARENT, 0); /* (else the system would destroy it with the owner) */
}

void _cr_win32_popup_window_goes(_CRWin32Window *w) {
    if (w->popup) {
        _cr_forget(w);
        return;
    }
    if (g.open && g_owner == w) _CRPopupSessionBroken(CRPopupEndOwnerGone);
    /* (those which are still shown after the end of a session) */
    for (_CRWin32Window *popup in [g_popups copy]) {
        if (w->hwnd && popup->hwnd && GetWindow(popup->hwnd, GW_OWNER) == w->hwnd) {
            _crb_popup_hide((__bridge CRWindowPeer)popup);
        }
    }
}

/* --- The session --- */

/* The tool tips of the program's windows, which have been told not to show during the session */
static NSArray<NSValue *> *g_tips;

static WINBOOL CALLBACK _cr_find_tip(HWND hwnd, LPARAM list) {
    WCHAR name[64];
    if (GetClassNameW(hwnd, name, 64) && lstrcmpiW(name, TOOLTIPS_CLASSW) == 0) {
        [(__bridge NSMutableArray *)(void *)list addObject:[NSValue valueWithPointer:hwnd]];
    }
    return TRUE;
}

/* One which waits for the pointer to rest has a timer by now, and may show when that ends although it is not active */
static LRESULT CALLBACK _cr_tip_waits(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR which, DWORD_PTR data) {
    (void)data;
    if (message == WM_TIMER) return 0;
    if (message == WM_NCDESTROY) RemoveWindowSubclass(hwnd, _cr_tip_waits, which);
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* The pointer rests on what has been clicked to open the menu, so its tool tip would come up over the menu */
static void _cr_tips_off(void) {
    NSMutableArray<NSValue *> *tips = [NSMutableArray array];
    EnumThreadWindows(GetCurrentThreadId(), _cr_find_tip, (LPARAM)(__bridge void *)tips);
    for (NSValue *tip in tips) {
        SendMessageW((HWND)tip.pointerValue, TTM_ACTIVATE, FALSE, 0);
        SetWindowSubclass((HWND)tip.pointerValue, _cr_tip_waits, 1, 0);
    }
    g_tips = tips;
}

static void _cr_tips_on(void) {
    NSArray<NSValue *> *tips = g_tips;
    g_tips = nil;
    for (NSValue *tip in tips) {
        HWND hwnd = (HWND)tip.pointerValue;
        if (!IsWindow(hwnd)) continue;
        RemoveWindowSubclass(hwnd, _cr_tip_waits, 1);
        SendMessageW(hwnd, TTM_ACTIVATE, TRUE, 0);
    }
}

BOOL _crb_popup_session_begin(CRWindowPeer ownerPeer) {
    _CRWin32Window *owner = (__bridge _CRWin32Window *)ownerPeer;
    if (g.open || !owner->hwnd || !IsWindowVisible(owner->hwnd) || IsIconic(owner->hwnd) || !IsWindowEnabled(owner->hwnd)) {
        return NO;
    }
    g.ownerButton = owner->pressActive ? owner->pressButton : 0;
    g.ownerAt = (POINT){ 0, 0 };
    g.passOn = NO;
    ClientToScreen(owner->hwnd, &g.ownerAt);
    _cr_input_method_begins();
    SetCapture(owner->hwnd); /* (before the session is open: that another window loses it does not end it) */
    g_owner = owner;
    g.open = YES;
    _cr_tips_off();
    return YES;
}

void _crb_popup_session_end(BOOL passOn) {
    if (!g.open) return;
    _CRWin32Window *owner = g_owner;
    _cr_tips_on();
    _cr_input_method_ends();
    _cr_forget_drag();
    g.open = NO;
    g.passOn = passOn;
    g_owner = nil;
    g_press = nil;
    g_hover = nil;
    /* (a press of the owner's own which goes on keeps it: its release is still to come) */
    if (owner->hwnd && GetCapture() == owner->hwnd && !owner->pressActive) ReleaseCapture();
}

/* (a menu which is opened while another one is open ends that one: its loop has been told to stop, and returns after this
   one) */
void _crb_popup_run(void) {
    BOOL done = NO, *outer = g.stopped;
    g.stopped = &done;
    _cr_win32_run_until(&done);
    g.stopped = outer;
}

void _crb_popup_stop(void) {
    if (!g.stopped) return;
    *g.stopped = YES;
    _crb_app_modal_wake();
}

/* --- The mouse --- */

/* What a message of the mouse is, and its button: of a move one which is down, 0 if none is */
static _CRMouseKind _cr_mouse_kind(UINT message, WPARAM wparam, unsigned *button) {
    *button = 0;
    switch (message) {
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
            *button = CRButtonPrimary;
            return _CRMousePress;
        case WM_RBUTTONDOWN:
        case WM_RBUTTONDBLCLK:
            *button = CRButtonSecondary;
            return _CRMousePress;
        case WM_MBUTTONDOWN:
        case WM_MBUTTONDBLCLK:
            *button = CRButtonMiddle;
            return _CRMousePress;
        case WM_LBUTTONUP:
            *button = CRButtonPrimary;
            return _CRMouseRelease;
        case WM_RBUTTONUP:
            *button = CRButtonSecondary;
            return _CRMouseRelease;
        case WM_MBUTTONUP:
            *button = CRButtonMiddle;
            return _CRMouseRelease;
        case WM_XBUTTONDOWN:
        case WM_XBUTTONDBLCLK:
        case WM_XBUTTONUP:
            *button = GET_XBUTTON_WPARAM(wparam) == XBUTTON1 ? 8 : 9;
            return message == WM_XBUTTONUP ? _CRMouseRelease : _CRMousePress;
        case WM_MOUSEWHEEL:
        case WM_MOUSEHWHEEL:
            return _CRMouseWheel;
        default:
            if (wparam & MK_LBUTTON) *button = CRButtonPrimary;
            else if (wparam & MK_RBUTTON) *button = CRButtonSecondary;
            else if (wparam & MK_MBUTTON) *button = CRButtonMiddle;
            else if (wparam & MK_XBUTTON1) *button = 8;
            else if (wparam & MK_XBUTTON2) *button = 9;
            return _CRMouseMove;
    }
}

static NSEventType _cr_mouse_type(_CRMouseKind kind, unsigned button) {
    BOOL left = button == CRButtonPrimary, right = button == CRButtonSecondary;
    switch (kind) {
        case _CRMousePress:
            return left ? NSEventTypeLeftMouseDown : right ? NSEventTypeRightMouseDown : NSEventTypeOtherMouseDown;
        case _CRMouseRelease:
            return left ? NSEventTypeLeftMouseUp : right ? NSEventTypeRightMouseUp : NSEventTypeOtherMouseUp;
        case _CRMouseWheel:
            return NSEventTypeScrollWheel;
        default:
            if (!button) return NSEventTypeMouseMoved;
            return left ? NSEventTypeLeftMouseDragged : right ? NSEventTypeRightMouseDragged : NSEventTypeOtherMouseDragged;
    }
}

/* The window of the program at the point, if that is not the owner; else NULL */
static HWND _cr_other_window_at(POINT screen, _CRWin32Window *owner) {
    HWND under = WindowFromPoint(screen), root = under ? GetAncestor(under, GA_ROOT) : NULL;
    if (!root || root == owner->hwnd) return NULL;
    for (NSWindow *window in _CRAllWindows()) {
        if (_cr_win32_window_hwnd(window) == root) return root;
    }
    return NULL;
}

/* Where a point of the screen is, and the window it belongs to; nil if that one is going away */
static _CRWin32Window *_cr_locate(POINT screen, CRPopupMouse *mouse) {
    _CRWin32Window *found = nil;
    POINT client = { 0, 0 };
    mouse->place = CRPopupPlaceOutside;
    for (NSUInteger i = g_popups.count; i > 0 && !found; i--) {
        _CRWin32Window *w = g_popups[i - 1];
        if (!w->hwnd || !w->nsWindow || !IsWindowVisible(w->hwnd)) continue; /* (it is not there yet) */
        client = screen;
        ScreenToClient(w->hwnd, &client);
        if (!_cr_has_mouse_in_client(w, client)) continue;
        found = w;
        mouse->place = CRPopupPlacePopup;
    }
    if (!found) {
        found = g_owner;
        client = screen;
        ScreenToClient(found->hwnd, &client);
        RECT all;
        GetClientRect(found->hwnd, &all);
        if (PtInRect(&all, client) && !_cr_other_window_at(screen, g_owner)) mouse->place = CRPopupPlaceOwner;
    }
    if (!found->nsWindow) return nil;
    mouse->window = found->nsWindow;
    mouse->point = _cr_win32_input_window_point(found, client.x, client.y);
    return found;
}

/* The views of the window get the message as they do without a session */
static void _cr_give(_CRWin32Window *w, UINT message, WPARAM wparam, POINT screen) {
    if (!w->hwnd) return;
    if (message != WM_MOUSEWHEEL && message != WM_MOUSEHWHEEL) ScreenToClient(w->hwnd, &screen);
    LRESULT result = 0;
    _cr_win32_input(w, message, wparam, MAKELPARAM(screen.x, screen.y), &result);
}

static void _cr_set_hover(_CRWin32Window *w) {
    _CRWin32Window *old = g_hover;
    if (old == w) return;
    g_hover = w;
    if (old && old->nsWindow) _CRWindowPointerLeft((__bridge NSWindow *)old->nsWindow);
}

/* The press which has closed the menus comes once more, for the window or the native control in it which is there. (It is
   posted: nothing of the menus is on the stack when it is handled.) */
static void _cr_post_press(HWND window, UINT message, WPARAM wparam, POINT screen) {
    if (!window) return;
    HWND target = WindowFromPoint(screen);
    if (!target || !IsChild(window, target)) target = window;
    ScreenToClient(target, &screen);
    PostMessageW(target, message, wparam, MAKELPARAM(screen.x, screen.y));
}

static void _cr_take_mouse(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    _CRWin32Window *owner = g_owner;
    POINT screen = { GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam) };
    CRPopupMouse mouse;
    memset(&mouse, 0, sizeof(mouse));
    _CRMouseKind kind = _cr_mouse_kind(message, wparam, &mouse.button);
    mouse.type = _cr_mouse_type(kind, mouse.button);
    mouse.flags = _cr_win32_modifiers();
    if (kind == _CRMouseWheel) {
        double delta = GET_WHEEL_DELTA_WPARAM(wparam) / (double)WHEEL_DELTA;
        if (message == WM_MOUSEHWHEEL) mouse.dx = delta;
        else mouse.dy = -delta;
    } else {
        ClientToScreen(hwnd, &screen);
    }

    /* The press which opened the menu ends for the view which got it, before anything else comes of the release */
    if (kind == _CRMouseRelease && mouse.button == g.ownerButton) {
        g.ownerButton = 0;
        _cr_give(owner, message, wparam, screen);
        if (!g.open) return;
    }

    /* A press which the views of a popup got is theirs to the end */
    _CRWin32Window *press = kind == _CRMouseRelease || kind == _CRMouseMove ? g_press : nil;
    if (kind == _CRMouseRelease && press && press->pressButton == mouse.button) g_press = nil;

    _CRWin32Window *found = _cr_locate(screen, &mouse);
    g.passOn = NO;
    BOOL taken = !found || _CRPopupMouseInput(&mouse);
    BOOL passOn = g.passOn && kind == _CRMousePress;
    g.passOn = NO;
    if (passOn) {
        _cr_post_press(owner->hwnd, message, wparam, screen);
        return;
    }
    /* The secondary button may open a menu of another window, which a press makes the active one. (That window has not got
       this one: the owner has the capture.) */
    if (kind == _CRMousePress && mouse.button == CRButtonSecondary && mouse.place == CRPopupPlaceOutside && !g.open) {
        HWND other = _cr_other_window_at(screen, owner);
        if (!other || !IsWindowEnabled(other)) return;
        SetActiveWindow(other);
        _cr_post_press(other, message, wparam, screen);
        return;
    }
    if (g.open && _cr_field_is_dragged(kind, wparam, mouse.button, screen)) return;
    /* (the release goes to the view which has the press in any case: it would wait for it) */
    if (press) {
        if (!taken || kind == _CRMouseRelease) _cr_give(press, message, wparam, screen);
        return;
    }
    if (!g.open) return;
    BOOL given = !taken && mouse.place == CRPopupPlacePopup;
    if (kind == _CRMouseMove) {
        _cr_set_hover(given ? found : nil);
        /* (the system asks for no cursor while a window has the capture) */
        if (!given) SetCursor(LoadCursorW(NULL, MAKEINTRESOURCEW(32512))); /* IDC_ARROW */
    }
    if (!given || (kind == _CRMousePress && _cr_field_pressed(found, message, screen))) return;
    _cr_give(found, message, wparam, screen);
    if (kind == _CRMouseMove && g.open && _cr_is_over_field(found, screen)) {
        SetCursor(LoadCursorW(NULL, MAKEINTRESOURCEW(32513))); /* IDC_IBEAM */
    }
    if (kind == _CRMousePress && g.open && found->pressActive) g_press = found;
}

/* --- The keys --- */

/* The text field which has the keyboard: the focus of the innermost popup that has one. (One which lies over the others
   takes it from none of them.) */
static _CRWin32View *_cr_text_field(void) {
    for (NSUInteger i = g_popups.count; i > 0; i--) {
        if (_cr_state(g_popups[i - 1])->over || _cr_state(g_popups[i - 1])->leaving) continue;
        _CRWin32View *focus = g_popups[i - 1]->focus;
        if (focus && focus->hwnd && focus->editsText) return focus;
    }
    return nil;
}

/* The field has not the focus of the system, so its EDIT shows neither a caret nor what is selected: both are drawn here,
   into the window or the picture of it, after the EDIT has painted. */
static UINT_PTR g_caretTimer;
static BOOL g_caretOff; /* in the dark half of the blinking */

static void _cr_caret_changed(void) {
    _CRWin32View *field = g.open ? _cr_text_field() : nil;
    if (field) _cr_win32_native_redraw((_CRWin32Control *)field);
}

static void CALLBACK _cr_caret_blinks(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)time;
    @autoreleasepool {
        g_caretOff = !g_caretOff;
        if (g.open && _cr_text_field()) {
            _cr_caret_changed();
            return;
        }
        KillTimer(NULL, timer);
        g_caretTimer = 0;
    }
}

/* It is on for a whole time from now on, as after each key in any field */
static void _cr_caret_restarts(void) {
    UINT blink = GetCaretBlinkTime();
    g_caretOff = NO;
    if (g_caretTimer) KillTimer(NULL, g_caretTimer);
    g_caretTimer = blink && blink != INFINITE ? SetTimer(NULL, 0, blink, _cr_caret_blinks) : 0;
}

/* The left edge of a character of the EDIT, also of the one after the last, which it does not tell itself */
static int _cr_character_x(HWND edit, HDC dc, const WCHAR *text, int length, int index) {
    if (index < length) return (short)LOWORD(SendMessageW(edit, EM_POSFROMCHAR, (WPARAM)index, 0));
    if (length > 0) {
        SIZE last = { 0, 0 };
        GetTextExtentPoint32W(dc, text + length - 1, 1, &last);
        return (short)LOWORD(SendMessageW(edit, EM_POSFROMCHAR, (WPARAM)(length - 1), 0)) + last.cx;
    }
    RECT area = { 0, 0, 0, 0 };
    SendMessageW(edit, EM_GETRECT, 0, (LPARAM)&area);
    return area.left;
}

/* The text of the EDIT, which lives as long as the pool */
static const WCHAR *_cr_text_of(HWND edit, int *length) {
    int room = GetWindowTextLengthW(edit) + 1;
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)room * sizeof(WCHAR)];
    WCHAR *text = buffer.mutableBytes;
    *length = GetWindowTextW(edit, text, room);
    return text;
}

static HGDIOBJ _cr_take_font(HWND edit, HDC dc) {
    HFONT font = (HFONT)SendMessageW(edit, WM_GETFONT, 0, 0);
    return font ? SelectObject(dc, font) : NULL;
}

/* --- The mouse in the field: its EDIT would take the capture and the focus for it --- */

static struct {
    BOOL on, byWords;
    int from, to; /* what the press has selected: it stays selected */
    int anchor;   /* where the last selection by the mouse began */
} g_drag;

static void _cr_forget_drag(void) {
    memset(&g_drag, 0, sizeof(g_drag));
}

static BOOL _cr_is_over_field(_CRWin32Window *found, POINT screen) {
    _CRWin32View *field = _cr_text_field();
    RECT r;
    return field && _cr_win32_view_window(field) == found && GetWindowRect(field->hwnd, &r) && PtInRect(&r, screen);
}

/* The place between two characters which is nearest to the point; under: the character which is there */
static int _cr_index_at(HWND edit, POINT screen, int *under) {
    int length, best = 0, least = INT_MAX;
    const WCHAR *text = _cr_text_of(edit, &length);
    ScreenToClient(edit, &screen);
    HDC dc = GetDC(edit);
    HGDIOBJ oldFont = _cr_take_font(edit, dc);
    *under = 0;
    for (int i = 0; i <= length; i++) {
        if (i > 0 && i < length && IS_LOW_SURROGATE(text[i])) continue;
        int x = _cr_character_x(edit, dc, text, length, i), distance = abs(x - (int)screen.x);
        if (distance < least) {
            least = distance;
            best = i;
        }
        if (i < length && x <= screen.x) *under = i;
    }
    if (oldFont) SelectObject(dc, oldFont);
    ReleaseDC(edit, dc);
    return best;
}

/* Blanks, signs and the letters of words */
static int _cr_character_kind(WCHAR c) {
    return iswspace(c) ? 0 : iswpunct(c) && c != '_' ? 1 : 2;
}

static void _cr_word_at(HWND edit, int index, int *from, int *to) {
    int length;
    const WCHAR *text = _cr_text_of(edit, &length);
    *from = *to = MIN(index, length);
    if (index >= length) return;
    int kind = _cr_character_kind(text[index]);
    while (*from > 0 && _cr_character_kind(text[*from - 1]) == kind) --*from;
    while (*to < length && _cr_character_kind(text[*to]) == kind) ++*to;
}

/* The caret is at `to`, which may be before `from` */
static void _cr_select(HWND edit, int from, int to) {
    SendMessageW(edit, EM_SETSEL, (WPARAM)from, (LPARAM)to);
    SendMessageW(edit, EM_SCROLLCARET, 0, 0);
    _cr_caret_restarts();
    _cr_caret_changed();
}

static void _cr_input_method_completes(void);

/* YES: the press was in the field */
static BOOL _cr_field_pressed(_CRWin32Window *found, UINT message, POINT screen) {
    if ((message != WM_LBUTTONDOWN && message != WM_LBUTTONDBLCLK) || !_cr_is_over_field(found, screen)) return NO;
    /* (the message comes to the owner, as a plain press each time; the third one is a single click again) */
    POINT client = screen;
    ScreenToClient(found->hwnd, &client);
    BOOL second = _cr_win32_click_count(found, CRButtonPrimary, client.x, client.y) % 2 == 0;
    _cr_input_method_completes(); /* (which changes the text, so the program may do anything) */
    _CRWin32View *field = g.open ? _cr_text_field() : nil;
    if (!field) return YES;
    int under, at = _cr_index_at(field->hwnd, screen, &under);
    g_drag.on = YES;
    g_drag.byWords = second;
    if (g_drag.byWords) {
        _cr_word_at(field->hwnd, under, &g_drag.from, &g_drag.to);
        g_drag.anchor = g_drag.from;
        _cr_select(field->hwnd, g_drag.from, g_drag.to);
        return YES;
    }
    if (_cr_win32_modifiers() & NSEventModifierFlagShift) {
        /* (the keys may have changed the selection since the last press) */
        DWORD from = 0, to = 0;
        SendMessageW(field->hwnd, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
        if (g_drag.anchor != (int)from && g_drag.anchor != (int)to) g_drag.anchor = (int)from;
    } else {
        g_drag.anchor = at;
    }
    g_drag.from = g_drag.to = g_drag.anchor;
    _cr_select(field->hwnd, g_drag.anchor, at);
    return YES;
}

/* YES: the message belongs to a press in the field */
static BOOL _cr_field_is_dragged(_CRMouseKind kind, WPARAM held, unsigned button, POINT screen) {
    if (!g_drag.on || (kind != _CRMouseMove && kind != _CRMouseRelease)) return NO;
    if (kind == _CRMouseRelease || !(held & MK_LBUTTON)) {
        if (kind == _CRMouseMove || button == CRButtonPrimary) g_drag.on = NO;
        return kind == _CRMouseRelease;
    }
    _CRWin32View *field = _cr_text_field();
    if (!field) return YES;
    int under, at = _cr_index_at(field->hwnd, screen, &under), from = at, to = at;
    if (g_drag.byWords) _cr_word_at(field->hwnd, under, &from, &to);
    if (from < g_drag.from) _cr_select(field->hwnd, g_drag.to, from);
    else _cr_select(field->hwnd, g_drag.from, MAX(to, g_drag.to));
    return YES;
}

/* --- Input methods --- */

static struct {
    HWND window;    /* had the focus when the session began: the input method works for it, NULL: none */
    HIMC context;   /* its own */
    BOOL given;     /* it has an input method now, as there is a text field */
    BOOL composing;
} g_ime;

static NSString *g_composition; /* what is composed now, nil: nothing */
static int g_compositionCursor;

static NSString *_cr_composition_text(HWND hwnd, BOOL result, int *cursor) {
    HIMC context = ImmGetContext(hwnd);
    *cursor = 0;
    if (!context) return nil;
    DWORD what = result ? GCS_RESULTSTR : GCS_COMPSTR;
    NSString *text = nil;
    LONG bytes = ImmGetCompositionStringW(context, what, NULL, 0);
    if (bytes > 0) {
        NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)bytes];
        bytes = ImmGetCompositionStringW(context, what, buffer.mutableBytes, (DWORD)bytes);
        if (bytes > 0) text = [NSString stringWithCharacters:buffer.bytes length:(NSUInteger)bytes / sizeof(WCHAR)];
        if (!result) *cursor = LOWORD(ImmGetCompositionStringW(context, GCS_CURSORPOS, NULL, 0));
    }
    ImmReleaseContext(hwnd, context);
    return text;
}

NSString *(*_cr_win32_composition_text)(HWND hwnd, BOOL result, int *cursor) = _cr_composition_text;

/* The line of the field with what is composed in the place of the caret, in pixels of its EDIT. It is moved to the left if
   the caret would not be seen. */
typedef struct {
    RECT area; /* of the text, as high as a line */
    int x, from, to, caret;
} _CRComposedLine;

static NSString *_cr_composed_line(HWND edit, HDC dc, _CRComposedLine *line) {
    int length;
    const WCHAR *text = _cr_text_of(edit, &length);
    DWORD from = 0, to = 0;
    SendMessageW(edit, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    int at = MIN((int)to, length), cursor = MAX(MIN(g_compositionCursor, (int)g_composition.length), 0);
    NSMutableString *all = [NSMutableString stringWithCharacters:text length:(NSUInteger)length];
    [all insertString:g_composition ?: @"" atIndex:(NSUInteger)at];
    WCHAR *characters = _cr_win32_wstring(all);
    int ends[3] = { at, at + (int)g_composition.length, at + cursor }, widths[3];
    for (int i = 0; i < 3; i++) {
        SIZE size = { 0, 0 };
        GetTextExtentPoint32W(dc, characters, ends[i], &size);
        widths[i] = size.cx;
    }
    free(characters);
    TEXTMETRICW metrics;
    GetTextMetricsW(dc, &metrics);
    SendMessageW(edit, EM_GETRECT, 0, (LPARAM)&line->area);
    line->area.bottom = line->area.top + metrics.tmHeight;
    line->x = _cr_character_x(edit, dc, text, length, 0);
    int beyond = line->x + widths[2] + 2 - line->area.right;
    if (beyond > 0) line->x -= beyond;
    if (line->x + widths[2] < line->area.left) line->x = line->area.left - widths[2];
    line->from = line->x + widths[0];
    line->to = line->x + widths[1];
    line->caret = line->x + widths[2];
    return all;
}

static void _cr_fill(HDC dc, int left, int top, int right, int bottom, COLORREF colour) {
    RECT r = { left, top, right, bottom };
    SetDCBrushColor(dc, colour);
    FillRect(dc, &r, (HBRUSH)GetStockObject(DC_BRUSH));
}

static int _cr_caret_width(void) {
    DWORD width = 1;
    SystemParametersInfoW(SPI_GETCARETWIDTH, 0, &width, 0);
    return (int)width;
}

/* Over what the EDIT has painted; the font is in the dc */
static void _cr_paint_composed_line(HWND edit, HDC dc) {
    _CRComposedLine line;
    NSString *all = _cr_composed_line(edit, dc, &line);
    int saved = SaveDC(dc);
    /* the colours of the EDIT, and what it has behind its text */
    HBRUSH behind = (HBRUSH)SendMessageW(GetParent(edit), WM_CTLCOLOREDIT, (WPARAM)dc, (LPARAM)edit);
    if (behind) FillRect(dc, &line.area, behind);
    WCHAR *characters = _cr_win32_wstring(all);
    ExtTextOutW(dc, line.x, line.area.top, ETO_CLIPPED, &line.area, characters, (UINT)all.length, NULL);
    free(characters);
    COLORREF colour = GetTextColor(dc);
    _cr_fill(dc, MAX(line.from, line.area.left), line.area.bottom - 1, MIN(line.to, line.area.right), line.area.bottom, colour);
    if (!g_caretOff) _cr_fill(dc, line.caret, line.area.top, line.caret + _cr_caret_width(), line.area.bottom, colour);
    RestoreDC(dc, saved);
}

/* Where the caret is on the screen, and how high the line is */
static BOOL _cr_caret_on_screen(RECT *caret) {
    _CRWin32View *field = g.open ? _cr_text_field() : nil;
    if (!field) return NO;
    HWND edit = field->hwnd;
    HDC dc = GetDC(edit);
    HGDIOBJ oldFont = _cr_take_font(edit, dc);
    _CRComposedLine line;
    _cr_composed_line(edit, dc, &line);
    if (oldFont) SelectObject(dc, oldFont);
    ReleaseDC(edit, dc);
    SetRect(caret, line.caret, line.area.top, line.caret + 1, line.area.bottom);
    MapWindowPoints(edit, NULL, (POINT *)caret, 2);
    return YES;
}

/* The windows of the input method are at the caret. (Their places are told in the window which it works for.) */
static void _cr_place_input_method(HWND hwnd) {
    RECT caret;
    HIMC context = _cr_caret_on_screen(&caret) ? ImmGetContext(hwnd) : NULL;
    if (!context) return;
    MapWindowPoints(NULL, hwnd, (POINT *)&caret, 2);
    COMPOSITIONFORM composition = { .dwStyle = CFS_FORCE_POSITION, .ptCurrentPos = { caret.left, caret.top } };
    ImmSetCompositionWindow(context, &composition);
    CANDIDATEFORM candidates = { .dwIndex = 0, .dwStyle = CFS_EXCLUDE, .ptCurrentPos = { caret.left, caret.bottom },
                                 .rcArea = caret };
    ImmSetCandidateWindow(context, &candidates);
    ImmReleaseContext(hwnd, context);
}

static void _cr_set_composing(BOOL composing) {
    if (!composing) g_composition = nil;
    if (composing == g_ime.composing) return;
    g_ime.composing = composing;
    if (g.open && _cr_text_field()) _CRPopupComposing(composing);
}

/* action: CPS_COMPLETE or CPS_CANCEL */
static void _cr_end_composition(HWND hwnd, DWORD action) {
    HIMC context = hwnd && IsWindow(hwnd) ? ImmGetContext(hwnd) : NULL;
    if (!context) return;
    ImmNotifyIME(context, NI_COMPOSITIONSTR, action, 0);
    ImmReleaseContext(hwnd, context);
}

static void _cr_input_method_completes(void) {
    if (g_ime.composing) _cr_end_composition(g_ime.window, CPS_COMPLETE);
}

/* What the window itself was composing is finished in it */
static void _cr_input_method_begins(void) {
    HWND focus = GetFocus();
    memset(&g_ime, 0, sizeof(g_ime));
    g_composition = nil;
    if (!focus) return;
    _cr_end_composition(focus, CPS_COMPLETE);
    g_ime.window = focus;
    g_ime.context = ImmAssociateContext(focus, NULL);
}

/* The window has an input method while a popup has a text field */
static void _cr_input_method_follows(void) {
    BOOL give = g.open && _cr_text_field();
    if (!g_ime.window || give == g_ime.given || !IsWindow(g_ime.window)) return;
    if (!give && g_ime.composing) {
        g_ime.composing = NO; /* (not told: the field has gone) */
        g_composition = nil;
        _cr_end_composition(g_ime.window, CPS_CANCEL);
    }
    g_ime.given = give;
    if (!give) ImmAssociateContext(g_ime.window, NULL);
    else if (g_ime.context) ImmAssociateContext(g_ime.window, g_ime.context);
    else ImmAssociateContextEx(g_ime.window, NULL, IACE_DEFAULT); /* (a window which takes no text itself) */
}

static void _cr_input_method_ends(void) {
    HWND window = g_ime.window;
    if (window && IsWindow(window)) {
        if (g_ime.composing) {
            g_ime.composing = NO;
            g_composition = nil;
            _cr_end_composition(window, CPS_CANCEL);
        }
        ImmAssociateContext(window, g_ime.context);
    }
    memset(&g_ime, 0, sizeof(g_ime));
    g_composition = nil;
}

/* The text replaces what is selected in the field */
static void _cr_put_into_field(NSString *text) {
    _CRWin32View *field = g.open ? _cr_text_field() : nil;
    if (!field) return;
    WCHAR *characters = _cr_win32_wstring(text);
    SendMessageW(field->hwnd, EM_REPLACESEL, TRUE, (LPARAM)characters);
    free(characters);
}

/* The messages of an input method. NO: not one. They do not reach the window which has the focus: a text field there would
   compose the text itself. */
static BOOL _cr_take_input_method(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    switch (message) {
        case WM_IME_STARTCOMPOSITION: {
            _CRWin32View *field = _cr_text_field();
            DWORD from = 0, to = 0;
            if (field) SendMessageW(field->hwnd, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
            if (from != to) _cr_put_into_field(@"");
            _cr_set_composing(YES);
            _cr_place_input_method(hwnd);
            return YES;
        }
        case WM_IME_COMPOSITION: {
            int cursor = 0;
            if (lparam & GCS_RESULTSTR) {
                NSString *text = _cr_win32_composition_text(hwnd, YES, &cursor);
                g_composition = nil;
                if (text.length > 0) _cr_put_into_field(text);
            }
            /* (without any flag: there is nothing any more) */
            g_composition = lparam & GCS_COMPSTR ? _cr_win32_composition_text(hwnd, NO, &cursor) : nil;
            g_compositionCursor = cursor;
            if (g_composition.length > 0) _cr_set_composing(YES);
            _cr_place_input_method(hwnd);
            _cr_caret_restarts();
            _cr_caret_changed();
            return YES;
        }
        case WM_IME_ENDCOMPOSITION:
            _cr_set_composing(NO);
            _cr_caret_changed();
            return YES;
        case WM_IME_CHAR: /* (the result is taken above) */
            return YES;
        case WM_IME_REQUEST: {
            RECT caret, whole;
            _CRWin32View *field = _cr_text_field();
            if (wparam != IMR_QUERYCHARPOSITION || !lparam || !field || !_cr_caret_on_screen(&caret)) return YES;
            IMECHARPOSITION *position = (IMECHARPOSITION *)lparam;
            GetWindowRect(field->hwnd, &whole);
            position->pt = (POINT){ caret.left, caret.top };
            position->cLineHeight = (UINT)(caret.bottom - caret.top);
            position->rcDocument = whole;
            *result = TRUE;
            return YES;
        }
        case WM_IME_SETCONTEXT: /* (what is composed is drawn here, not by the system) */
            *result = DefWindowProcW(hwnd, message, wparam, lparam & ~(LPARAM)ISC_SHOWUICOMPOSITIONWINDOW);
            return YES;
        case WM_IME_NOTIFY:
            if (wparam == IMN_OPENCANDIDATE || wparam == IMN_SETOPENSTATUS) _cr_place_input_method(hwnd);
            *result = DefWindowProcW(hwnd, message, wparam, lparam);
            return YES;
        default:
            return NO;
    }
}

/* --- What the field shows --- */

void _cr_win32_popup_field_painted(_CRWin32View *v, HWND edit, HDC dc) {
    if (!g.open || edit != v->hwnd || v != _cr_text_field()) return;
    if (!g_caretTimer) _cr_caret_restarts();
    _cr_input_method_follows();
    HGDIOBJ oldFont = _cr_take_font(edit, dc);
    if (g_composition.length > 0) {
        _cr_paint_composed_line(edit, dc);
        if (oldFont) SelectObject(dc, oldFont);
        return;
    }
    int length;
    const WCHAR *text = _cr_text_of(edit, &length);
    DWORD from = 0, to = 0;
    SendMessageW(edit, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    int first = MIN((int)from, length), end = MIN((int)to, length);
    TEXTMETRICW metrics;
    RECT area = { 0, 0, 0, 0 };
    GetTextMetricsW(dc, &metrics);
    SendMessageW(edit, EM_GETRECT, 0, (LPARAM)&area);
    int right = _cr_character_x(edit, dc, text, length, end);
    if (first < end) {
        RECT selected = { _cr_character_x(edit, dc, text, length, first), area.top, right, area.top + metrics.tmHeight };
        COLORREF oldText = SetTextColor(dc, GetSysColor(COLOR_HIGHLIGHTTEXT)), oldBack = SetBkColor(dc, GetSysColor(COLOR_HIGHLIGHT));
        ExtTextOutW(dc, selected.left, selected.top, ETO_OPAQUE | ETO_CLIPPED, &selected, text + first, (UINT)(end - first), NULL);
        SetTextColor(dc, oldText);
        SetBkColor(dc, oldBack);
    } else if (!g_caretOff) {
        CRThemeRGB colour = _crb_theme()->viewForeground;
        CGFloat own[4];
        if (_cr_win32_edit_text_color((_CRWin32Control *)v, own)) {
            colour.r = own[0];
            colour.g = own[1];
            colour.b = own[2];
        }
        _cr_fill(dc, right, area.top, right + _cr_caret_width(), area.top + metrics.tmHeight,
                 RGB((int)(colour.r * 255), (int)(colour.g * 255), (int)(colour.b * 255)));
    }
    if (oldFont) SelectObject(dc, oldFont);
}

#define CR_MAX_CHARS 8

/* NO: the system gets the key */
static BOOL _cr_take_key(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    BOOL press = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
    if (message == WM_SYSKEYDOWN && (wparam == VK_F4 || wparam == VK_SPACE)) {
        /* Alt+F4 and Alt+Space close the window and open its own menu, as with the system's menus */
        _CRPopupSessionBroken(CRPopupEndDismissed);
        return NO;
    }
    /* TranslateMessage has put what the key types into the queue */
    WPARAM characters[CR_MAX_CHARS];
    int count = 0;
    BOOL dead = NO;
    if (press) {
        MSG msg;
        while (PeekMessageW(&msg, hwnd, WM_CHAR, WM_DEADCHAR, PM_REMOVE)) {
            if (msg.message == WM_DEADCHAR) dead = YES;
            else if (count < CR_MAX_CHARS) characters[count++] = msg.wParam;
        }
        while (PeekMessageW(&msg, hwnd, WM_SYSCHAR, WM_SYSDEADCHAR, PM_REMOVE)) {} /* else the system beeps */
    }
    if (dead || wparam == VK_PROCESSKEY) return YES; /* (the first half of an accented letter; an input method has it) */
    NSEventModifierFlags flags = _cr_win32_modifiers();
    CRKey key = _cr_win32_named_key(wparam, lparam);
    if (!key) key = _cr_win32_typed_key(wparam, lparam, count ? (uint32_t)characters[0] : 0, &flags);
    if (press) _CRKeyRepeats = (HIWORD(lparam) & KF_REPEAT) != 0;
    if (key && _CRPopupKeyInput(press, key, (unsigned)(HIWORD(lparam) & 0x1ff), flags)) return YES;
    _CRWin32View *field = g.open && !_CRKeyModifierFlag(key) ? _cr_text_field() : nil;
    if (!field) return YES;
    /* past the window: its shortcuts are not for a menu which is open */
    HWND edit = field->hwnd;
    g.passing++;
    SendMessageW(edit, press ? WM_KEYDOWN : WM_KEYUP, wparam, lparam);
    for (int i = 0; i < count && IsWindow(edit); i++) SendMessageW(edit, WM_CHAR, characters[i], lparam);
    g.passing--;
    if (press) {
        _cr_caret_restarts();
        _cr_caret_changed();
    }
    return YES;
}

/* --- Messages --- */

/* What ends the session. The message goes on to where it was going. */
static void _cr_look_for_end(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_ACTIVATEAPP) {
        if (!wparam) _CRPopupSessionBroken(CRPopupEndDeactivated);
        return;
    }
    if (hwnd != g_owner->hwnd) return;
    switch (message) {
        case WM_ACTIVATE:
            if (LOWORD(wparam) == WA_INACTIVE) _CRPopupSessionBroken(CRPopupEndDeactivated);
            break;
        case WM_CAPTURECHANGED: /* a loop of the system (a drag, the sizing of the window), a modal session */
            if ((HWND)lparam != hwnd) _CRPopupSessionBroken(CRPopupEndDismissed);
            break;
        case WM_CANCELMODE:
            _CRPopupSessionBroken(CRPopupEndDismissed);
            break;
        case WM_ENABLE: /* a sheet, a dialog */
            if (!wparam) _CRPopupSessionBroken(CRPopupEndDismissed);
            break;
        case WM_WINDOWPOSCHANGED: {
            POINT at = { 0, 0 };
            ClientToScreen(hwnd, &at);
            if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) _CRPopupSessionBroken(CRPopupEndOwnerGone);
            else if (at.x != g.ownerAt.x || at.y != g.ownerAt.y) _CRPopupSessionBroken(CRPopupEndDismissed);
            break;
        }
        default:
            break;
    }
}

/* The window is hidden: those which are only to be seen over it go too */
static void _cr_hide_leaving(HWND owner) {
    for (_CRWin32Window *popup in [g_popups copy]) {
        if (_cr_state(popup)->leaving && popup->hwnd && GetWindow(popup->hwnd, GW_OWNER) == owner) {
            _crb_popup_hide((__bridge CRWindowPeer)popup);
        }
    }
}

BOOL _cr_win32_popup_message(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
    if (message == WM_WINDOWPOSCHANGED && g_popups.count > 0 && (((const WINDOWPOS *)lparam)->flags & SWP_HIDEWINDOW)) {
        _cr_hide_leaving(hwnd);
    }
    if (!g.open) return NO;
    *result = 0;
    if (message >= WM_MOUSEMOVE && message <= WM_MOUSEHWHEEL) { /* the moves, the buttons and both wheels */
        if (g.passing) return NO;
        _cr_take_mouse(hwnd, message, wparam, lparam);
        if (message >= WM_XBUTTONDOWN && message <= WM_XBUTTONDBLCLK) *result = TRUE;
        return YES;
    }
    switch (message) {
        case WM_KEYDOWN:
        case WM_KEYUP:
        case WM_SYSKEYDOWN:
        case WM_SYSKEYUP:
            return !g.passing && _cr_take_key(hwnd, message, wparam, lparam);
        case WM_CHAR:
        case WM_DEADCHAR:
        case WM_SYSCHAR:
        case WM_SYSDEADCHAR:
            return !g.passing;
        default:
            if (_cr_take_input_method(hwnd, message, wparam, lparam, result)) return YES;
            _cr_look_for_end(hwnd, message, wparam, lparam);
            return NO;
    }
}

/* --- One popup over the others, as large as the screen on its side of the edge. Where nothing is drawn a layered window is
   not there for the mouse of the system either; one which is not transparent is cut to its parts. --- */

BOOL _crb_popup_can_lie_over(CRWindowPeer owner) {
    return owner != NULL;
}

BOOL _crb_popup_show_over(CRWindowPeer peer, CRWindowPeer parentPeer, CRWindowPeer ownerPeer, CRViewPeer ownerContent,
                          CGFloat edge, BOOL upwards) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer, *below = (__bridge _CRWin32Window *)parentPeer;
    _CRWin32Window *owner = (__bridge _CRWin32Window *)ownerPeer;
    _CRWin32PopupState *p = _cr_state(w);
    if (!g.open || !p || !w->hwnd || !w->nsWindow || !owner->hwnd || !below->hwnd || !_cr_is_shown(below)) return NO;
    RECT under = _cr_input_rect(below);
    MapWindowPoints(below->hwnd, NULL, (POINT *)(void *)&under, 2);
    MONITORINFO info = { .cbSize = sizeof(info) };
    HMONITOR monitor = MonitorFromRect(&under, MONITOR_DEFAULTTONEAREST);
    if (!GetMonitorInfoW(monitor, &info)) return NO;
    const RECT *area = g_owner->fullScreen ? &info.rcMonitor : &info.rcWork;
    double ownerScale = _cr_win32_window_scale(owner), scale = _cr_monitor_scale(monitor);

    /* the upper left corner of the owner's content view, on the screen */
    _cr_win32_window_layout_if_needed(owner);
    int left = 0, top = 0;
    _cr_win32_view_origin(_cr_win32_view(ownerContent), &left, &top);
    POINT origin = { (LONG)floor(left * ownerScale + 0.5), (LONG)floor(top * ownerScale + 0.5) };
    ClientToScreen(owner->hwnd, &origin);

    /* whole points from there: the views of the popup have whole ones too */
    double line = floor(edge * ownerScale / scale + 0.5);
    double x = ceil((area->left - origin.x) / scale - 0.01), end = floor((area->right - origin.x) / scale + 0.01);
    double y = ceil((area->top - origin.y) / scale - 0.01), bottom = floor((area->bottom - origin.y) / scale + 0.01);
    line = MAX(y, MIN(line, bottom));
    if (upwards) bottom = line;
    else y = line;
    if (end <= x || bottom <= y) return NO;
    NSRect parent = NSMakeRect(floor((under.left - origin.x) / scale + 0.5), floor((under.top - origin.y) / scale + 0.5),
                               floor((under.right - under.left) / scale + 0.5), floor((under.bottom - under.top) / scale + 0.5));

    p->over = YES;
    _crb_popup_set_parts(peer, NULL, 0);
    _cr_win32_popup_set_scale(w, scale);
    SetWindowLongPtrW(w->hwnd, GWLP_HWNDPARENT, (LONG_PTR)g_owner->hwnd);
    [g_popups addObject:w];
    p->placed = YES;
    _CRPopupPlacedOver(w->nsWindow, NSMakeRect(x, y, end - x, bottom - y), parent); /* (gives the window its size) */
    if (!_cr_is_shown(w) || !w->hwnd) return NO;
    SetWindowPos(w->hwnd, NULL, origin.x + (int)floor(x * scale + 0.5), origin.y + (int)floor(y * scale + 0.5), 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    _cr_win32_popup_render(w);
    if (!_cr_is_shown(w) || !w->hwnd) return NO;
    SetWindowPos(w->hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW);
    if (!w->layered && w->hwnd) UpdateWindow(w->hwnd);
    return _cr_is_shown(w);
}

/* The parts, or only those with the mouse, in pixels */
static HRGN _cr_region_of_parts(const CRPopupPart *parts, NSUInteger count, double scale, BOOL onlyWithMouse) {
    HRGN all = CreateRectRgn(0, 0, 0, 0);
    for (NSUInteger i = 0; i < count; i++) {
        if (onlyWithMouse && !parts[i].hasMouse) continue;
        NSMutableData *data = [NSMutableData dataWithLength:parts[i].count * sizeof(POINT)];
        POINT *corners = data.mutableBytes;
        for (NSUInteger k = 0; k < parts[i].count; k++) {
            corners[k].x = (LONG)floor(parts[i].corners[k].x * scale + 0.5);
            corners[k].y = (LONG)floor(parts[i].corners[k].y * scale + 0.5);
        }
        HRGN part = CreatePolygonRgn(corners, (int)parts[i].count, WINDING);
        if (!part) continue;
        CombineRgn(all, all, part, RGN_OR);
        DeleteObject(part);
    }
    return all;
}

void _crb_popup_set_parts(CRWindowPeer peer, const CRPopupPart *parts, NSUInteger count) {
    _CRWin32Window *w = (__bridge _CRWin32Window *)peer;
    _CRWin32PopupState *p = _cr_state(w);
    if (!w->hwnd) return;
    double scale = _cr_win32_window_scale(w);
    if (p->mouseRegion) DeleteObject(p->mouseRegion);
    p->mouseRegion = _cr_region_of_parts(parts, count, scale, YES);
    if (!w->layered) SetWindowRgn(w->hwnd, _cr_region_of_parts(parts, count, scale, NO), TRUE); /* (the system owns it) */
    _cr_win32_window_invalidate(w);
}

#endif /* _WIN32 */
