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
 * make the popup the active window: it is sent the keys, and its caret and its selection are drawn here.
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
#include <math.h>
#include <shellscalingapi.h>
#include <windowsx.h>
#undef interface /* (a macro of the system's headers) */

/* What there is to know of a popup besides its window */
@interface _CRWin32PopupState : NSObject {
@public
    NSEdgeInsets insets;
    CRPopupSide side;
    CRPopupPlacement placement;
    NSRect rect, area; /* what it is beside, and where it has to stay: pixels of the screen */
    NSRect shownPart;  /* points of the popup, Y down; empty: all of it */
    BYTE opacity;
    BOOL placed;
}
@end

@implementation _CRWin32PopupState
- (instancetype)init {
    self = [super init];
    if (self) opacity = 255;
    return self;
}
@end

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

BOOL _cr_win32_popup_has_mouse_at(_CRWin32Window *w, LPARAM lparam) {
    if (!g.open || !w->hwnd) return NO;
    POINT p = { GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam) };
    ScreenToClient(w->hwnd, &p);
    RECT input = _cr_input_rect(w);
    return PtInRect(&input, p) != 0;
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
    NSRect frame = _CRPopupPlaceInArea(p->rect, visible, p->side, area, &p->placement);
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
    p->side = side;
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
    if (!_cr_is_shown(w) || !p->placed || !w->hwnd) return NO;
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

static void _cr_forget(_CRWin32Window *w) {
    if (g_press == w) g_press = nil;
    if (g_hover == w) g_hover = nil;
    [g_popups removeObject:w];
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

BOOL _crb_popup_session_begin(CRWindowPeer ownerPeer) {
    _CRWin32Window *owner = (__bridge _CRWin32Window *)ownerPeer;
    if (g.open || !owner->hwnd || !IsWindowVisible(owner->hwnd) || IsIconic(owner->hwnd) || !IsWindowEnabled(owner->hwnd)) {
        return NO;
    }
    g.ownerButton = owner->pressActive ? owner->pressButton : 0;
    g.ownerAt = (POINT){ 0, 0 };
    g.passOn = NO;
    ClientToScreen(owner->hwnd, &g.ownerAt);
    SetCapture(owner->hwnd); /* (before the session is open: that another window loses it does not end it) */
    g_owner = owner;
    g.open = YES;
    return YES;
}

void _crb_popup_session_end(BOOL passOn) {
    if (!g.open) return;
    _CRWin32Window *owner = g_owner;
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

typedef enum { _CRMousePress, _CRMouseRelease, _CRMouseMove, _CRMouseWheel } _CRMouseKind;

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

/* Another window of the program lies over the owner at the point */
static BOOL _cr_is_covered(POINT screen) {
    HWND under = WindowFromPoint(screen), root = under ? GetAncestor(under, GA_ROOT) : NULL;
    if (!root || root == g_owner->hwnd) return NO;
    for (NSWindow *window in _CRAllWindows()) {
        if (_cr_win32_window_hwnd(window) == root) return YES;
    }
    return NO;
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
        RECT input = _cr_input_rect(w);
        if (!PtInRect(&input, client)) continue;
        found = w;
        mouse->place = CRPopupPlacePopup;
    }
    if (!found) {
        found = g_owner;
        client = screen;
        ScreenToClient(found->hwnd, &client);
        RECT all;
        GetClientRect(found->hwnd, &all);
        if (PtInRect(&all, client) && !_cr_is_covered(screen)) mouse->place = CRPopupPlaceOwner;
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

/* The press which has closed the menus comes once more, for the owner or the native control in it which is there. (It is
   posted: nothing of the menus is on the stack when it is handled.) */
static void _cr_post_press(_CRWin32Window *owner, UINT message, WPARAM wparam, POINT screen) {
    if (!owner->hwnd) return;
    HWND target = WindowFromPoint(screen);
    if (!target || !IsChild(owner->hwnd, target)) target = owner->hwnd;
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
        _cr_post_press(owner, message, wparam, screen);
        return;
    }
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
    if (!given) return;
    _cr_give(found, message, wparam, screen);
    if (kind == _CRMousePress && g.open && found->pressActive) g_press = found;
}

/* --- The keys --- */

/* The text field which has the keyboard: the focus of the innermost popup that has one */
static _CRWin32View *_cr_text_field(void) {
    for (NSUInteger i = g_popups.count; i > 0; i--) {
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

void _cr_win32_popup_field_painted(_CRWin32View *v, HWND edit, HDC dc) {
    if (!g.open || edit != v->hwnd || v != _cr_text_field()) return;
    if (!g_caretTimer) _cr_caret_restarts();
    int length = GetWindowTextLengthW(edit);
    NSMutableData *buffer = [NSMutableData dataWithLength:((NSUInteger)length + 1) * sizeof(WCHAR)];
    WCHAR *text = buffer.mutableBytes;
    length = GetWindowTextW(edit, text, length + 1);
    DWORD from = 0, to = 0;
    SendMessageW(edit, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    int first = MIN((int)from, length), end = MIN((int)to, length);
    HFONT font = (HFONT)SendMessageW(edit, WM_GETFONT, 0, 0);
    HGDIOBJ oldFont = font ? SelectObject(dc, font) : NULL;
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
        DWORD width = 1;
        SystemParametersInfoW(SPI_GETCARETWIDTH, 0, &width, 0);
        RECT caret = { right, area.top, right + (int)width, area.top + metrics.tmHeight };
        CRThemeRGB colour = _crb_theme()->viewForeground;
        SetDCBrushColor(dc, RGB((int)(colour.r * 255), (int)(colour.g * 255), (int)(colour.b * 255)));
        FillRect(dc, &caret, (HBRUSH)GetStockObject(DC_BRUSH));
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

BOOL _cr_win32_popup_message(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, LRESULT *result) {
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
            _cr_look_for_end(hwnd, message, wparam, lparam);
            return NO;
    }
}

/* APEKITTEN STUB: what a search result stands for is not shown on Windows (docs/STUBS.md) */

BOOL _crb_popup_can_lie_over(CRWindowPeer owner) {
    (void)owner;
    return NO;
}

BOOL _crb_popup_show_over(CRWindowPeer popup, CRWindowPeer parent, CRWindowPeer owner, CRViewPeer ownerContent, CGFloat edge,
                          BOOL upwards) {
    (void)popup; (void)parent; (void)owner; (void)ownerContent; (void)edge; (void)upwards;
    return NO;
}

void _crb_popup_set_parts(CRWindowPeer popup, const CRPopupPart *parts, NSUInteger count) {
    (void)popup; (void)parts; (void)count;
}

#endif /* _WIN32 */
