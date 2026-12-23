/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The popover on Windows (backend/_crb_popover.h). Win32 has no popover control: it is a window of its own, as in
 * AppKit (an NSPanel which the views in it report as their window, so the mouse, the keys, the first responder, the
 * Return and Escape buttons are those of any window), a popup owned by the window of the positioning view, cut to a
 * bubble with an arrow by a window region. A hook on the messages of the thread sees the presses outside of it (they
 * go on to where they were going), a subclass of the owner keeps it at its place and hides it with the owner.
 * `animates` is kept and has no effect.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../_CRContainers.h"
#import "../_CRViewLayout.h"
#include <commctrl.h>

/* The bubble reaches ARROW points from the rect to the body and BORDER from there to the content: 13 in all, as
   measured on macOS, which also keeps that far from the edges of the screen */
#define ARROW 12
#define BORDER 1
#define MARGIN (ARROW + BORDER)
#define RADIUS 6
#define ARROW_HALF 11

@class _CRWin32Popover;

@interface NSObject (CRPopoverFit)
/* The content was laid out: the popover takes the size it fits in now */
- (void)_crFitContent;
@end

/* The bubble behind the content: the content view of the panel */
@interface _CRPopoverFrameView : NSView {
@public
    __unsafe_unretained id popover;
    NSRect body;     /* flipped coordinates */
    NSPoint tip;     /* of the arrow */
    CRPopoverSide side;
    BOOL arrow;
}
@end

@implementation _CRPopoverFrameView

- (BOOL)isFlipped { return YES; }

/* The content goes where -place puts its frame. It is the root of a layout of its own, so that it can be measured. */
- (void)_layoutSubviewsWidth:(int)width height:(int)height {
    (void)width;
    (void)height;
    /* the content's constraints or texts changed since the popover was placed: it is as big as they ask for now */
    [popover _crFitContent];
    for (NSView *view in self.subviews) {
        NSRect f = view.frame;
        [view _allocateInParentX:(int)f.origin.x y:(int)f.origin.y width:(int)f.size.width height:(int)f.size.height];
    }
}

/* The two ends of the arrow's base, on the edge of the body */
- (void)arrowBase:(NSPoint *)a other:(NSPoint *)b {
    switch (side) {
    case CRPopoverSideTop:
        *a = NSMakePoint(tip.x - ARROW_HALF, NSMaxY(body));
        *b = NSMakePoint(tip.x + ARROW_HALF, NSMaxY(body));
        break;
    case CRPopoverSideBottom:
        *a = NSMakePoint(tip.x - ARROW_HALF, NSMinY(body));
        *b = NSMakePoint(tip.x + ARROW_HALF, NSMinY(body));
        break;
    case CRPopoverSideLeft:
        *a = NSMakePoint(NSMaxX(body), tip.y - ARROW_HALF);
        *b = NSMakePoint(NSMaxX(body), tip.y + ARROW_HALF);
        break;
    case CRPopoverSideRight:
        *a = NSMakePoint(NSMinX(body), tip.y - ARROW_HALF);
        *b = NSMakePoint(NSMinX(body), tip.y + ARROW_HALF);
        break;
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(body, 0.5, 0.5) xRadius:RADIUS
                                                         yRadius:RADIUS];
    [[NSColor windowBackgroundColor] setFill];
    [path fill];
    [[NSColor separatorColor] setStroke];
    path.lineWidth = BORDER;
    [path stroke];
    if (!arrow) return;
    NSPoint a, b;
    [self arrowBase:&a other:&b];
    /* over the border between its two ends */
    NSPoint in = NSMakePoint((body.origin.x + body.size.width / 2 - tip.x), (NSMidY(body) - tip.y));
    double dx = side == CRPopoverSideLeft || side == CRPopoverSideRight ? (in.x < 0 ? -1.5 : 1.5) : 0;
    double dy = side == CRPopoverSideTop || side == CRPopoverSideBottom ? (in.y < 0 ? -1.5 : 1.5) : 0;
    NSBezierPath *fill = [NSBezierPath bezierPath];
    [fill moveToPoint:NSMakePoint(a.x + dx, a.y + dy)];
    [fill lineToPoint:a];
    [fill lineToPoint:tip];
    [fill lineToPoint:b];
    [fill lineToPoint:NSMakePoint(b.x + dx, b.y + dy)];
    [fill fill];
    NSBezierPath *edges = [NSBezierPath bezierPath];
    [edges moveToPoint:a];
    [edges lineToPoint:tip];
    [edges lineToPoint:b];
    edges.lineWidth = BORDER;
    [edges stroke];
}

@end

/* The window of a popover */
@interface _CRPopoverPanel : NSPanel {
@public
    __unsafe_unretained _CRWin32Popover *popover;
}
- (void)cancelOperation:(id)sender;
@end

/* What a CRPopoverPeer points to */
@interface _CRWin32Popover : NSObject {
@public
    __unsafe_unretained NSPopover *owner;
    NSPopover *kept; /* the owner while it is up: the program may let go of it, as with AppKit */
    _CRPopoverPanel *panel;
    _CRPopoverFrameView *frame;
    NSView *content;
    NSSize baseSize;   /* the size the content had when it was given: the least it is laid out in, as it shrinks back to it */
    NSSize placedSize; /* the content's size when it was placed last */
    BOOL placing;
    _CRWin32View *anchor;
    HWND anchorWindow; /* subclassed */
    CRPopoverSide side;
    int x, y, width, height; /* the rect pointed at, in the anchor */
    BOOL up;                 /* shown by the program and not closed */
    BOOL onScreen;
    BOOL closing;            /* the anchor went: a close is waiting */
    BOOL disappeared;        /* the content's controller was told that it went with the window */
    RECT anchorAt;           /* the positioning view when the popover was placed, pixels of the screen */
}
- (BOOL)place;
- (BOOL)placeNow;
- (void)sync;
- (void)userClose;
- (void)popdown;
@end

@implementation _CRPopoverPanel

/* NSPopover tells the content's controllers when it appears */
- (BOOL)_crTellsControllers {
    return NO;
}

- (NSWindow *)_crAttachedParent {
    _CRWin32View *anchor = popover ? popover->anchor : nil;
    _CRWin32Window *w = anchor ? _cr_win32_view_window(anchor) : nil;
    return w && w->nsWindow ? (__bridge NSWindow *)w->nsWindow : nil;
}

/* Escape which the responder chain up to the window had no use for */
- (void)cancelOperation:(id)sender {
    (void)sender;
    if (popover) [popover->owner _peerEscapePressed];
}

/* Alt+F4, Ctrl+W: the popover closes, the window of it is never closed by itself */
- (void)performClose:(id)sender {
    (void)sender;
    [popover userClose];
}

@end

/* --- The presses outside --- */

static NSMutableArray<_CRWin32Popover *> *g_up;
static HHOOK g_hook;

/* Whether a window is that of the popover, is in it, or is owned by it (a dialog, a popover in the popover) */
static BOOL _cr_popover_holds(_CRWin32Popover *p, HWND hwnd) {
    HWND own = _cr_win32_window_hwnd(p->panel);
    for (HWND h = GetAncestor(hwnd, GA_ROOT); h; h = GetWindow(h, GW_OWNER)) {
        if (h == own) return YES;
    }
    return NO;
}

static void _cr_popover_pressed(HWND hwnd) {
    /* a press in an open menu or in the list of a combo box is one in what opened it */
    GUITHREADINFO gui = { .cbSize = sizeof(gui) };
    if (GetGUIThreadInfo(GetCurrentThreadId(), &gui) && (gui.flags & GUI_INMENUMODE)) return;
    WCHAR name[32] = { 0 };
    GetClassNameW(hwnd, name, 31);
    if (wcscmp(name, L"#32768") == 0 || wcscmp(name, L"ComboLBox") == 0) return;
    /* the colour panel, or its eyedropper */
    for (NSWindow *window in _CRAllWindows()) {
        if (![window _crLeavesPopoversOpen]) continue;
        for (HWND h = GetAncestor(hwnd, GA_ROOT); h; h = GetWindow(h, GW_OWNER)) {
            if (h == _cr_win32_window_hwnd(window)) return;
        }
    }
    /* the latest first: a popover in a popover goes before the one around it */
    NSArray<_CRWin32Popover *> *up = [g_up copy];
    for (NSUInteger i = up.count; i > 0; i--) {
        _CRWin32Popover *p = up[i - 1];
        if (!p->up || !p->onScreen || _cr_popover_holds(p, hwnd)) continue;
        NSPopoverBehavior behavior = p->owner.behavior;
        if (behavior == NSPopoverBehaviorTransient ||
            (behavior == NSPopoverBehaviorSemitransient && GetAncestor(hwnd, GA_ROOT) == p->anchorWindow)) {
            [p userClose];
        }
    }
}

static LRESULT CALLBACK _cr_popover_hook(int code, WPARAM wparam, LPARAM lparam) {
    if (code == HC_ACTION && wparam == PM_REMOVE) {
        const MSG *message = (const MSG *)lparam;
        switch (message->message) {
        case WM_LBUTTONDOWN: case WM_LBUTTONDBLCLK: case WM_RBUTTONDOWN: case WM_RBUTTONDBLCLK:
        case WM_MBUTTONDOWN: case WM_MBUTTONDBLCLK: case WM_XBUTTONDOWN: case WM_XBUTTONDBLCLK:
        case WM_NCLBUTTONDOWN: case WM_NCLBUTTONDBLCLK: case WM_NCRBUTTONDOWN: case WM_NCMBUTTONDOWN:
            if (message->hwnd) {
                @autoreleasepool {
                    _cr_popover_pressed(message->hwnd);
                }
            }
            break;
        default:
            break;
        }
    }
    return CallNextHookEx(NULL, code, wparam, lparam);
}

/* --- The windows --- */

/* The owner of the popover: what moves, resizes, repaints or hides it is followed */
static LRESULT CALLBACK _cr_popover_anchor_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                                DWORD_PTR data) {
    (void)data;
    _CRWin32Popover *p = (__bridge _CRWin32Popover *)(void *)id;
    if (message == WM_DESTROY) {
        RemoveWindowSubclass(hwnd, _cr_popover_anchor_proc, id);
        p->anchorWindow = NULL;
        NSPopover *owner = p->owner;
        [p popdown];
        [owner _peerDestroyed];
        return DefSubclassProc(hwnd, message, wparam, lparam);
    }
    LRESULT result = DefSubclassProc(hwnd, message, wparam, lparam);
    if (message == WM_PAINT || message == WM_WINDOWPOSCHANGED || message == WM_SHOWWINDOW) [p sync];
    return result;
}

static LRESULT CALLBACK _cr_popover_window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                                DWORD_PTR data) {
    (void)data;
    _CRWin32Popover *p = (__bridge _CRWin32Popover *)(void *)id;
    if (message == WM_NCDESTROY) RemoveWindowSubclass(hwnd, _cr_popover_window_proc, id);
    LRESULT result = DefSubclassProc(hwnd, message, wparam, lparam);
    if (message == WM_ACTIVATE && p->anchorWindow) {
        /* the title bar of the owner stays that of the active window */
        BOOL active = LOWORD(wparam) != WA_INACTIVE;
        if (active || (HWND)lparam != p->anchorWindow) {
            SendMessageW(p->anchorWindow, WM_NCACTIVATE, active, 0);
        }
    } else if (message == WM_ACTIVATEAPP && !wparam && p->up &&
               p->owner.behavior == NSPopoverBehaviorTransient) {
        /* another application: once the activation is over */
        NSPopover *owner = p->owner;
        _crb_app_perform_when_idle(^{
            [owner performClose:nil];
        });
    }
    return result;
}

/* --- The popover --- */

@implementation _CRWin32Popover

/* The rect pointed at, in pixels of the screen; NO: the positioning view has left the window */
- (BOOL)anchorRect:(RECT *)out {
    _CRWin32Window *w = anchor ? _cr_win32_view_window(anchor) : nil;
    if (!w || w->hwnd != anchorWindow || !anchorWindow) return NO;
    int ox, oy;
    _cr_win32_view_origin(anchor, &ox, &oy);
    double scale = _cr_win32_window_scale(w);
    POINT origin = { 0, 0 };
    ClientToScreen(anchorWindow, &origin);
    out->left = origin.x + (LONG)((ox + x) * scale + 0.5);
    out->top = origin.y + (LONG)((oy + y) * scale + 0.5);
    out->right = origin.x + (LONG)((ox + x + width) * scale + 0.5);
    out->bottom = origin.y + (LONG)((oy + y + height) * scale + 0.5);
    return YES;
}

/* The positioning view, in pixels of the screen */
- (RECT)viewRect {
    int ox, oy;
    _cr_win32_view_origin(anchor, &ox, &oy);
    double scale = _cr_win32_window_scale(_cr_win32_view_window(anchor));
    POINT origin = { 0, 0 };
    ClientToScreen(anchorWindow, &origin);
    RECT r = { origin.x + (LONG)(ox * scale + 0.5), origin.y + (LONG)(oy * scale + 0.5),
               origin.x + (LONG)((ox + anchor->width) * scale + 0.5),
               origin.y + (LONG)((oy + anchor->height) * scale + 0.5) };
    return r;
}

/* The content's size: what the program set as contentSize, else the frame of its view, never less than its
   constraints ask for, and as high as they fit in without squeezing the controls (as AppKit) */
- (NSSize)contentSize {
    NSSize size = [owner _crExplicitContentSize];
    if (size.width > 0 && size.height > 0) return size;
    int minW = 0, minH = 0, natW = 0, natH = 0;
    CRViewPeer peer = [content _peer];
    if (peer) _crb_view_preferred_size(peer, &minW, &minH, &natW, &natH);
    size = baseSize.width > 0 && baseSize.height > 0 ? baseSize : content.frame.size;
    if (size.width <= 0) size.width = natW;
    if (size.height <= 0) size.height = natH;
    if (size.width < minW) size.width = minW;
    if (size.height < minH) size.height = minH;
    int fitting = 0;
    if (peer) _crb_view_measure(peer, YES, (int)size.width, NULL, &fitting);
    if (size.height < fitting) size.height = fitting;
    return NSMakeSize(ceil(size.width), ceil(size.height));
}

/* Puts the window next to the rect: on the preferred side, else the opposite one, else one of the other two, inside
   the work area of the monitor. NO: there is nothing to point at. */
- (BOOL)place {
    if (placing) return YES;
    placing = YES;
    BOOL placed = [self placeNow];
    placing = NO;
    return placed;
}

/* The content grew or shrank (a longer text, other constraints): the popover follows, on the same edge of the same rect */
- (void)_crFitContent {
    if (!up || !onScreen || placing || !content) return;
    NSSize want = [self contentSize];
    NSSize have = content.frame.size;
    if (fabs(want.width - have.width) < 0.5 && fabs(want.height - have.height) < 0.5) return;
    [self place];
}

- (BOOL)placeNow {
    RECT at;
    HWND hwnd = _cr_win32_window_hwnd(panel);
    if (!hwnd || !content || ![self anchorRect:&at]) return NO;
    anchorAt = [self viewRect];
    double scale = _cr_win32_window_scale(_cr_win32_view_window(anchor));
    NSSize size = [self contentSize];
    double bw = size.width + 2 * BORDER, bh = size.height + 2 * BORDER;
    MONITORINFO monitor = { .cbSize = sizeof(monitor) };
    GetMonitorInfoW(MonitorFromRect(&at, MONITOR_DEFAULTTONEAREST), &monitor);
    double left = monitor.rcWork.left / scale, top = monitor.rcWork.top / scale;
    double right = monitor.rcWork.right / scale, bottom = monitor.rcWork.bottom / scale;
    NSRect r = NSMakeRect(at.left / scale, at.top / scale, (at.right - at.left) / scale, (at.bottom - at.top) / scale);

    CRPopoverSide order[4] = { side, side, CRPopoverSideBottom, CRPopoverSideTop };
    BOOL vertical = side == CRPopoverSideTop || side == CRPopoverSideBottom;
    order[1] = side == CRPopoverSideTop ? CRPopoverSideBottom : side == CRPopoverSideBottom ? CRPopoverSideTop
             : side == CRPopoverSideLeft ? CRPopoverSideRight : CRPopoverSideLeft;
    order[2] = vertical ? CRPopoverSideRight : CRPopoverSideBottom;
    order[3] = vertical ? CRPopoverSideLeft : CRPopoverSideTop;
    CRPopoverSide chosen = side;
    BOOL fits = NO;
    for (int i = 0; i < 4 && !fits; i++) {
        switch (order[i]) {
        case CRPopoverSideTop: fits = NSMinY(r) - ARROW - bh >= top; break;
        case CRPopoverSideBottom: fits = NSMaxY(r) + ARROW + bh <= bottom; break;
        case CRPopoverSideLeft: fits = NSMinX(r) - ARROW - bw >= left; break;
        case CRPopoverSideRight: fits = NSMaxX(r) + ARROW + bw <= right; break;
        }
        if (fits) chosen = order[i];
    }

    /* the body: centred on the rect across the side, and inside the work area */
    NSRect body = NSMakeRect(0, 0, bw, bh);
    vertical = chosen == CRPopoverSideTop || chosen == CRPopoverSideBottom;
    switch (chosen) {
    case CRPopoverSideTop: body.origin.y = NSMinY(r) - ARROW - bh; break;
    case CRPopoverSideBottom: body.origin.y = NSMaxY(r) + ARROW; break;
    case CRPopoverSideLeft: body.origin.x = NSMinX(r) - ARROW - bw; break;
    case CRPopoverSideRight: body.origin.x = NSMaxX(r) + ARROW; break;
    }
    if (vertical) body.origin.x = floor(NSMidX(r) - bw / 2);
    else body.origin.y = floor(NSMidY(r) - bh / 2);
    double edge = ARROW;
    if (vertical || !fits) body.origin.x = MAX(left + edge, MIN(body.origin.x, right - edge - bw));
    if (!vertical || !fits) body.origin.y = MAX(top + edge, MIN(body.origin.y, bottom - edge - bh));

    /* the window: the body and the arrow (a popover which covers the rect has none) */
    NSRect window = body;
    if (fits) {
        if (vertical) {
            window.size.height += ARROW;
            if (chosen == CRPopoverSideBottom) window.origin.y -= ARROW;
        } else {
            window.size.width += ARROW;
            if (chosen == CRPopoverSideRight) window.origin.x -= ARROW;
        }
    }
    NSRect local = NSMakeRect(body.origin.x - window.origin.x, body.origin.y - window.origin.y, bw, bh);
    double inset = RADIUS + ARROW_HALF;
    NSPoint tip = NSZeroPoint;
    if (vertical) {
        tip.x = MAX(inset, MIN(NSMidX(r) - window.origin.x, bw - inset));
        tip.y = chosen == CRPopoverSideTop ? window.size.height : 0;
    } else {
        tip.y = MAX(inset, MIN(NSMidY(r) - window.origin.y, bh - inset));
        tip.x = chosen == CRPopoverSideLeft ? window.size.width : 0;
    }
    frame->body = local;
    frame->tip = tip;
    frame->side = chosen;
    frame->arrow = fits;

    [panel setContentSize:window.size];
    int px = (int)floor(window.origin.x * scale + 0.5), py = (int)floor(window.origin.y * scale + 0.5);
    int pw = (int)(window.size.width * scale + 0.5), ph = (int)(window.size.height * scale + 0.5);
    SetWindowPos(hwnd, NULL, px, py, pw, ph, SWP_NOZORDER | SWP_NOACTIVATE);
    content.frame = NSMakeRect(local.origin.x + BORDER, local.origin.y + BORDER, size.width, size.height);
    placedSize = size;
    [frame setNeedsDisplay:YES];

    /* the window is cut to the bubble */
    int l = (int)(local.origin.x * scale + 0.5), t = (int)(local.origin.y * scale + 0.5);
    int rr = (int)(NSMaxX(local) * scale + 0.5), b = (int)(NSMaxY(local) * scale + 0.5);
    int corner = (int)(RADIUS * 2 * scale + 0.5);
    HRGN region = CreateRoundRectRgn(l, t, rr + 1, b + 1, corner, corner);
    if (fits) {
        NSPoint a, c;
        [frame arrowBase:&a other:&c];
        POINT points[3] = {
            { (LONG)(a.x * scale + 0.5), (LONG)(a.y * scale + 0.5) },
            { (LONG)(tip.x * scale + 0.5), (LONG)(tip.y * scale + 0.5) },
            { (LONG)(c.x * scale + 0.5), (LONG)(c.y * scale + 0.5) },
        };
        HRGN triangle = CreatePolygonRgn(points, 3, WINDING);
        CombineRgn(region, region, triangle, RGN_OR);
        DeleteObject(triangle);
    }
    if (!SetWindowRgn(hwnd, region, TRUE)) DeleteObject(region); /* else the system owns it */
    return YES;
}

/* Puts it on the screen, above the owner. activate: it takes the keyboard, if the owner has it. */
- (void)order:(BOOL)activate {
    HWND hwnd = _cr_win32_window_hwnd(panel);
    BOOL take = activate && GetActiveWindow() == anchorWindow;
    onScreen = YES;
    ShowWindow(hwnd, take ? SW_SHOW : SW_SHOWNA);
    if (take) {
        SetActiveWindow(hwnd);
        SetFocus(hwnd);
    }
    _CRWindowDidShow(panel);
}

- (void)hide {
    HWND hwnd = _cr_win32_window_hwnd(panel);
    onScreen = NO;
    if (!hwnd) return;
    if (GetActiveWindow() == hwnd && anchorWindow) SetActiveWindow(anchorWindow);
    ShowWindow(hwnd, SW_HIDE);
}

/* The owner changed: the popover follows the positioning view, and is hidden and shown with the window */
- (void)sync {
    if (!up || closing) return;
    RECT at;
    if (![self anchorRect:&at]) {
        /* the positioning view left the window: the popover closes, outside of the message being handled */
        closing = YES;
        [self hide];
        NSPopover *popover = owner;
        _crb_app_perform_when_idle(^{
            self->closing = NO;
            [popover performClose:nil];
        });
        return;
    }
    if (!IsWindowVisible(anchorWindow)) {
        if (onScreen) {
            [self hide];
            /* later: a window which is being destroyed is hidden first, and then the popover closes */
            _crb_app_perform_when_idle(^{
                if (self->up && !self->onScreen && !self->disappeared) {
                    self->disappeared = YES;
                    [self->owner _peerSetAppeared:NO];
                }
            });
        }
        return;
    }
    if (!onScreen) {
        if (![self place]) return;
        [self order:NO];
        if (disappeared) {
            disappeared = NO;
            [owner _peerSetAppeared:YES];
        }
        return;
    }
    RECT view = [self viewRect];
    if (!EqualRect(&view, &anchorAt)) {
        /* the rect in the view changes with its size; this places the popover */
        anchorAt = view;
        [owner _peerAnchorChanged];
    }
}

- (void)userClose {
    if (up) [owner performClose:nil];
}

- (void)popdown {
    up = NO;
    [self hide];
    [g_up removeObject:self];
    if (!g_up.count && g_hook) {
        UnhookWindowsHookEx(g_hook);
        g_hook = NULL;
    }
    __autoreleasing NSPopover *last = kept; /* it may be in one of its own methods */
    kept = nil;
    (void)last;
}

@end

static _CRWin32Popover *_cr_popover_of(CRPopoverPeer peer) {
    return (__bridge _CRWin32Popover *)peer;
}

BOOL _cr_win32_is_popover_window(NSWindow *window) {
    return [window isKindOfClass:[_CRPopoverPanel class]];
}

/* --- The interface --- */

CRPopoverPeer _crb_popover_create(NSPopover *owner, CRViewPeer anchor, BOOL modal, BOOL animates, NSWindow *window) {
    (void)modal; /* the behaviour is asked of the owner when it matters */
    (void)animates;
    (void)window;
    _CRWin32Popover *p = [[_CRWin32Popover alloc] init];
    p->owner = owner;
    p->anchor = _cr_win32_view(anchor);
    p->panel = [[_CRPopoverPanel alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    p->panel->popover = p;
    p->frame = [[_CRPopoverFrameView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    p->frame->popover = p;
    p->panel.contentView = p->frame;
    HWND hwnd = _cr_win32_window_hwnd(p->panel);
    if (hwnd) SetWindowSubclass(hwnd, _cr_popover_window_proc, (UINT_PTR)(__bridge void *)p, 0);
    return (__bridge_retained void *)p;
}

/* Lets go of the windows */
static void _cr_popover_detach(_CRWin32Popover *p) {
    [p popdown];
    if (p->anchorWindow) {
        RemoveWindowSubclass(p->anchorWindow, _cr_popover_anchor_proc, (UINT_PTR)(__bridge void *)p);
        p->anchorWindow = NULL;
    }
    HWND hwnd = _cr_win32_window_hwnd(p->panel);
    if (hwnd) RemoveWindowSubclass(hwnd, _cr_popover_window_proc, (UINT_PTR)(__bridge void *)p);
    [p->content removeFromSuperview];
    p->content = nil;
    p->panel->popover = nil;
    p->panel = nil;
}

void _crb_popover_destroy(CRPopoverPeer peer) {
    _CRWin32Popover *p = (__bridge_transfer _CRWin32Popover *)peer;
    _cr_popover_detach(p);
}

void _crb_popover_release(CRPopoverPeer peer) {
    _crb_popover_destroy(peer);
}

/* A popover here is a window of its own with its own focus: the window's first responder stays where it is */
NSPopover *_crb_popover_owner_of_focus(CRViewPeer focus) {
    (void)focus;
    return nil;
}

CRViewPeer _crb_popover_anchor(CRPopoverPeer peer) {
    return (__bridge CRViewPeer)_cr_popover_of(peer)->anchor;
}

void _crb_popover_set_content(CRPopoverPeer peer, CRViewPeer content) {
    _CRWin32Popover *p = _cr_popover_of(peer);
    NSView *view = _cr_win32_view_nsview(_cr_win32_view(content));
    if (p->content == view && view.superview == p->frame) return;
    if (p->content.superview == p->frame) [p->content removeFromSuperview];
    p->content = view;
    p->baseSize = view.frame.size;
    p->placedSize = NSZeroSize;
    if (view) [p->frame addSubview:view];
}

void _crb_popover_set_modal(CRPopoverPeer peer, BOOL modal) {
    (void)peer;
    (void)modal;
}

void _crb_popover_set_animates(CRPopoverPeer peer, BOOL animates) {
    (void)peer;
    (void)animates;
}

void _crb_popover_set_side(CRPopoverPeer peer, CRPopoverSide side) {
    _cr_popover_of(peer)->side = side;
}

void _crb_popover_point_at(CRPopoverPeer peer, int x, int y, int width, int height) {
    _CRWin32Popover *p = _cr_popover_of(peer);
    p->x = x;
    p->y = y;
    p->width = width;
    p->height = height;
    if (p->up && p->onScreen) [p place];
}

void _crb_popover_popup(CRPopoverPeer peer) {
    _CRWin32Popover *p = _cr_popover_of(peer);
    _CRWin32Window *w = p->anchor ? _cr_win32_view_window(p->anchor) : nil;
    HWND hwnd = _cr_win32_window_hwnd(p->panel);
    if (!w || !w->hwnd || !hwnd) return;
    if (p->anchorWindow != w->hwnd) {
        if (p->anchorWindow) {
            RemoveWindowSubclass(p->anchorWindow, _cr_popover_anchor_proc, (UINT_PTR)(__bridge void *)p);
        }
        p->anchorWindow = w->hwnd;
        SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, (LONG_PTR)w->hwnd);
        SetWindowSubclass(w->hwnd, _cr_popover_anchor_proc, (UINT_PTR)(__bridge void *)p, 0);
    }
    BOOL was = p->up;
    /* shown again with another frame given by the program: that is its size now (else the one it was placed in) */
    if (!was && p->content && !NSEqualSizes(p->content.frame.size, p->placedSize) && p->placedSize.width > 0) {
        p->baseSize = p->content.frame.size;
    }
    p->up = YES;
    p->disappeared = NO;
    p->kept = p->owner;
    if (!g_up) g_up = [NSMutableArray array];
    if (![g_up containsObject:p]) [g_up addObject:p];
    if (!g_hook) g_hook = SetWindowsHookExW(WH_GETMESSAGE, _cr_popover_hook, NULL, GetCurrentThreadId());
    _cr_win32_window_layout_if_needed(w);
    /* a window which is not shown yet takes its popover along when it is */
    if (!IsWindowVisible(w->hwnd) || ![p place]) return;
    if (!was || !p->onScreen) {
        [p order:p->owner.behavior != NSPopoverBehaviorApplicationDefined];
    }
}

void _crb_popover_popdown(CRPopoverPeer peer) {
    [_cr_popover_of(peer) popdown];
}

void _crb_popover_after_close(CRPopoverPeer peer) {
    [_cr_popover_of(peer) popdown];
}

#endif /* _WIN32 */
