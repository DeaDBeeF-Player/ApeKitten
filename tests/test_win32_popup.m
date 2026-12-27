/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The windows of menus made of views on Windows, and their session (win32/CRPopup.m): the owner stays the active window
 * and keeps the focus and the capture, the alpha of the pixels, who gets the messages of the mouse and the keyboard,
 * everything which ends a session, tool tips, the place in the work area, size, scale and opacity, a text field in a popup.
 * Suite "win32_popup"; the same for GTK is in test_modern_popup.m.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "menu_events.h"
#import "win32/test_png.h"
#import "../ApeKitten/AppKit/_CRPopupWindow.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/backend/_crb_app.h"

/* Fills the part inside of its margins, with round corners when it has some */
@interface CRWinPopupView : NSView
@property (nonatomic) NSEdgeInsets margins;
@property (nonatomic) CGFloat radius;
@property (nonatomic) int presses, secondaryPresses, releases, moves;
@property (nonatomic, copy) void (^onPress)(void);
@end
@implementation CRWinPopupView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSEdgeInsets m = self.margins;
    NSRect r = NSMakeRect(m.left, m.bottom, self.bounds.size.width - m.left - m.right, self.bounds.size.height - m.top - m.bottom);
    [[NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:self.radius yRadius:self.radius] fill];
}
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    self.presses++;
    if (self.onPress) self.onPress();
}
- (void)rightMouseDown:(NSEvent *)event { (void)event; self.secondaryPresses++; }
- (void)mouseUp:(NSEvent *)event { (void)event; self.releases++; }
- (void)mouseMoved:(NSEvent *)event { (void)event; self.moves++; }
@end

@interface CRWinPopupDelegate : NSObject <_CRPopupSessionDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic) BOOL takesMouse, takesKeys;
@property (nonatomic) int ends;
@property (nonatomic) CRPopupEnd reason;
@property (nonatomic, strong) NSEvent *last;
@property (nonatomic, copy) void (^onMouse)(_CRPopupSession *session, NSEvent *event, CRPopupPlace place);
@end
@implementation CRWinPopupDelegate
- (instancetype)init {
    self = [super init];
    if (self) {
        _log = [NSMutableArray array];
        _takesMouse = _takesKeys = YES;
    }
    return self;
}
- (BOOL)popupSession:(_CRPopupSession *)session mouseEvent:(NSEvent *)event atPlace:(CRPopupPlace)place
               popup:(_CRPopupWindow *)popup {
    NSString *type = event.type == NSEventTypeLeftMouseDown      ? @"down"
                     : event.type == NSEventTypeLeftMouseUp      ? @"up"
                     : event.type == NSEventTypeLeftMouseDragged ? @"drag"
                     : event.type == NSEventTypeMouseMoved       ? @"move"
                     : event.type == NSEventTypeScrollWheel      ? @"wheel"
                     : event.type == NSEventTypeRightMouseDown   ? @"right down"
                                                                 : @"other";
    NSString *where = place == CRPopupPlacePopup
                          ? [NSString stringWithFormat:@"popup %d", (int)[session.popups indexOfObject:popup]]
                          : place == CRPopupPlaceOwner ? @"owner" : @"outside";
    [self.log addObject:[NSString stringWithFormat:@"%@ %@ %d,%d", type, where, (int)event.locationInWindow.x,
                                                   (int)event.locationInWindow.y]];
    self.last = event;
    if (self.onMouse) self.onMouse(session, event, place);
    return self.takesMouse;
}
- (BOOL)popupSession:(_CRPopupSession *)session keyEvent:(NSEvent *)event {
    (void)session;
    self.last = event;
    [self.log addObject:event.type == NSEventTypeKeyDown ? @"key" : event.type == NSEventTypeKeyUp ? @"key up" : @"flags"];
    return self.takesKeys;
}
- (void)popupSession:(_CRPopupSession *)session didEnd:(CRPopupEnd)reason {
    (void)session;
    self.ends++;
    self.reason = reason;
}
@end

static const NSEdgeInsets kInsets = { 10, 20, 30, 20 }; /* top, left, bottom, right */
static const NSEdgeInsets kNoInsets = { 0, 0, 0, 0 };

/* The owner: a window with a text field which has the focus, and a view the popups are beside */
typedef struct {
    NSWindow *window;
    NSTextField *field;
    CRWinPopupView *anchor;
    CRWinPopupDelegate *delegate;
    HWND hwnd;
} Owner;

static Owner make_owner(void) {
    render_prepare_colours();
    user_hold(0);
    Owner o;
    o.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                     NSWindowStyleMaskMiniaturizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    o.window.releasedWhenClosed = NO;
    o.field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 200, 24)];
    o.anchor = [[CRWinPopupView alloc] initWithFrame:NSMakeRect(20, 260, 60, 20)];
    [o.window.contentView addSubview:o.field];
    [o.window.contentView addSubview:o.anchor];
    render_make_key(o.window);
    [o.window makeFirstResponder:o.field];
    o.hwnd = _cr_win32_window_hwnd(o.window);
    SetWindowPos(o.hwnd, NULL, 300, 150, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    menu_pump();
    o.delegate = [[CRWinPopupDelegate alloc] init];
    return o;
}

static void end_owner(Owner o) {
    o.delegate.onMouse = nil;
    [[_CRPopupSession currentSession] end];
    [o.window close];
    menu_pump();
}

static _CRPopupSession *begin(Owner o) { return [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate]; }

static CRWinPopupView *make_view(CGFloat w, CGFloat h, BOOL transparent) {
    NSEdgeInsets m = transparent ? kInsets : kNoInsets;
    CRWinPopupView *view = [[CRWinPopupView alloc] initWithFrame:NSMakeRect(0, 0, w + m.left + m.right, h + m.top + m.bottom)];
    view.margins = m;
    view.radius = transparent ? 8 : 0;
    return view;
}

static _CRPopupWindow *open_popup(_CRPopupSession *s, NSView *content, BOOL transparent, NSView *beside, CRPopupSide side) {
    return [s openPopupWithContentView:content
                                insets:transparent ? kInsets : kNoInsets
                           transparent:transparent
                            besideRect:beside.bounds
                                ofView:beside
                                  side:side];
}

static HWND hwnd_of(NSWindow *window) { return _cr_win32_window_hwnd(window); }

static RECT rect_of(NSWindow *window) {
    RECT r;
    GetWindowRect(hwnd_of(window), &r);
    return r;
}

/* What is painted, premultiplied 0xAARRGGBB; for a transparent popup that is what the system gets */
static uint32_t pixel(NSWindow *window, int x, int y) { return image_px(_cr_win32_window_peer(window)->back, x, y); }

/* The pixel in the window itself, 0x00BBGGRR */
static COLORREF window_pixel(NSWindow *window, int x, int y) {
    HDC dc = GetDC(hwnd_of(window));
    COLORREF v = GetPixel(dc, x, y);
    ReleaseDC(hwnd_of(window), dc);
    return v;
}

static void test_win32_popup_leaves_the_owner_active(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        SetActiveWindow(o.hwnd);
        HWND focus = GetFocus();
        ASSERT_TRUE(focus && IsChild(o.hwnd, focus));
        NSResponder *first = o.window.firstResponder;
        _CRPopupSession *s = begin(o);
        ASSERT_TRUE(s != nil && s.open && GetCapture() == o.hwnd);
        _CRPopupWindow *p = open_popup(s, make_view(200, 300, transparent), transparent, o.anchor, CRPopupSideBelow);
        ASSERT_TRUE(p != nil && p.transparent == (transparent != 0));
        menu_pump();
        HWND hwnd = hwnd_of(p);
        LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        ASSERT_TRUE(IsWindowVisible(hwnd) && GetWindow(hwnd, GW_OWNER) == o.hwnd);
        ASSERT_TRUE((style & WS_EX_NOACTIVATE) && (style & WS_EX_TOOLWINDOW) && (style & WS_EX_TOPMOST));
        ASSERT_TRUE(((style & WS_EX_LAYERED) != 0) == (transparent != 0));
        ASSERT_EQ((int)SendMessageW(hwnd, WM_MOUSEACTIVATE, (WPARAM)o.hwnd, MAKELPARAM(HTCLIENT, WM_LBUTTONDOWN)), MA_NOACTIVATE);
        ASSERT_TRUE(GetActiveWindow() == o.hwnd && GetFocus() == focus && GetCapture() == o.hwnd);
        ASSERT_TRUE(NSApp.keyWindow == o.window && o.window.firstResponder == first);
        ASSERT_TRUE(!p.isKeyWindow && ![NSApp.windows containsObject:p]);
        [s end];
        ASSERT_TRUE(GetCapture() == NULL && !IsWindowVisible(hwnd));
        ASSERT_EQ(o.delegate.ends, 1);
        menu_pump();
        ASSERT_TRUE(GetActiveWindow() == o.hwnd && GetFocus() == focus);
        end_owner(o);
    }
}

static void test_win32_popup_pixels(void) {
    Owner o = make_owner();
    _CRPopupSession *s = begin(o);
    ASSERT_TRUE([_CRPopupSession canBeTransparentInWindow:o.window]);
    _CRPopupWindow *p = open_popup(s, make_view(200, 100, YES), YES, o.anchor, CRPopupSideBelow);
    ASSERT_EQ(pixel(p, 2, 2), 0u);    /* the margin */
    ASSERT_EQ(pixel(p, 20, 10), 0u);  /* the corner of the visible part */
    ASSERT_EQ(pixel(p, 219, 109), 0u);
    ASSERT_EQ(pixel(p, 100, 60), 0xff0000ffu);
    /* painted once more over the last picture: nothing adds up */
    p.contentView.needsDisplay = YES;
    menu_pump();
    ASSERT_EQ(pixel(p, 2, 2), 0u);
    p = open_popup(s, make_view(200, 100, NO), NO, o.anchor, CRPopupSideBelow);
    menu_pump();
    ASSERT_EQ((unsigned)window_pixel(p, 0, 0), 0xff0000u);
    ASSERT_EQ((unsigned)window_pixel(p, 199, 99), 0xff0000u);
    end_owner(o);
}

static void test_win32_popup_mouse(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        CRWinPopupDelegate *d = o.delegate;
        _CRPopupSession *s = begin(o);
        CRWinPopupView *view = make_view(200, 300, transparent);
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        NSEdgeInsets m = view.margins;
        [d.log removeAllObjects];
        NSPoint at = NSMakePoint(m.left + 5, m.top + 6), next = NSMakePoint(m.left + 7, m.top + 6);
        user_act(view, at, MOVE, 0);
        user_act(view, at, DOWN, 1);
        user_act(view, next, MOVE, 1);
        user_act(view, next, UP, 1);
        user_act(view, at, DOWN, 3);
        user_act(view, at, UP, 3);
        user_scroll(view, at);
        int x = (int)at.x, y = (int)(view.bounds.size.height - at.y);
        NSArray *wanted = @[
            [NSString stringWithFormat:@"move popup 0 %d,%d", x, y], [NSString stringWithFormat:@"down popup 0 %d,%d", x, y],
            [NSString stringWithFormat:@"drag popup 0 %d,%d", x + 2, y], [NSString stringWithFormat:@"up popup 0 %d,%d", x + 2, y],
            [NSString stringWithFormat:@"right down popup 0 %d,%d", x, y], [NSString stringWithFormat:@"other popup 0 %d,%d", x, y],
            [NSString stringWithFormat:@"wheel popup 0 %d,%d", x, y]
        ];
        if (![d.log isEqual:wanted]) NSLog(@"%@", d.log);
        ASSERT_TRUE([d.log isEqual:wanted]);
        ASSERT_TRUE(d.last.window == p && d.last.scrollingDeltaY < 0);
        ASSERT_EQ(view.presses + view.releases + view.moves, 0); /* the delegate said that it was all */

        [d.log removeAllObjects];
        NSView *content = o.window.contentView;
        user_act(content, NSMakePoint(350, 20), DOWN, 1);
        ASSERT_TRUE(d.last.window == o.window);
        user_act(content, NSMakePoint(350, 20), UP, 1);
        user_act(content, NSMakePoint(100, 100), MOVE, 0);
        user_act(content, NSMakePoint(-30, 20), DOWN, 1);
        user_act(content, NSMakePoint(-30, 20), UP, 1);
        if (transparent) user_act(view, NSMakePoint(m.left + 50, m.top - 3), MOVE, 0); /* the margin is not the popup */
        ASSERT_TRUE([d.log[0] isEqual:@"down owner 350,280"] && [d.log[1] isEqual:@"up owner 350,280"]);
        ASSERT_TRUE([d.log[2] hasPrefix:@"move popup 0 "]);
        ASSERT_TRUE([d.log[3] isEqual:@"down outside -30,280"] && [d.log[4] isEqual:@"up outside -30,280"]);
        if (transparent) ASSERT_TRUE([d.log[5] hasPrefix:@"move owner "]);

        /* not used up: the view gets it, also the rest of a press which leaves the popup; the owner never does */
        d.takesMouse = NO;
        user_act(view, at, DOWN, 1);
        ASSERT_TRUE(GetCapture() == o.hwnd);
        user_act(content, NSMakePoint(350, 20), UP, 1);
        ASSERT_TRUE(GetCapture() == o.hwnd);
        ASSERT_EQ(view.presses, 1);
        ASSERT_EQ(view.releases, 1);
        [view addTrackingArea:[[NSTrackingArea alloc] initWithRect:view.bounds
                                                           options:NSTrackingMouseMoved | NSTrackingActiveAlways
                                                             owner:view
                                                          userInfo:nil]];
        user_act(view, next, MOVE, 0);
        ASSERT_EQ(view.moves, 1);
        user_act(o.anchor, NSMakePoint(5, 5), DOWN, 1);
        user_act(o.anchor, NSMakePoint(5, 5), UP, 1);
        ASSERT_EQ(o.anchor.presses + o.anchor.releases, 0);
        /* a message to the native control in the owner, not to the owner */
        [d.log removeAllObjects];
        SendMessageW(GetFocus(), WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(3, 3));
        ASSERT_EQ((int)d.log.count, 1);
        ASSERT_TRUE(GetCapture() == o.hwnd);
        end_owner(o);
    }
}

/* As the keyboard does it, so that the characters are made: posted */
static void type_key(HWND to, UINT vk) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(to, WM_KEYDOWN, vk, lparam);
    PostMessageW(to, WM_KEYUP, vk, lparam | (LPARAM)0xC0000000);
    menu_pump();
}

static void test_win32_popup_keys(void) {
    Owner o = make_owner();
    CRWinPopupDelegate *d = o.delegate;
    HWND focus = GetFocus();
    _CRPopupSession *s = begin(o);
    open_popup(s, make_view(200, 100, NO), NO, o.anchor, CRPopupSideBelow);
    const UINT keys[] = { VK_TAB, VK_ESCAPE, 'A', VK_RETURN, VK_SPACE };
    for (int take = 1; take >= 0; take--) {
        d.takesKeys = take != 0;
        for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
            [d.log removeAllObjects];
            type_key(focus, keys[i]);
            ASSERT_TRUE([d.log isEqual:(@[ @"key", @"key up" ])]);
        }
        user_alt(o.window, YES);
        ASSERT_TRUE(d.last.type == NSEventTypeFlagsChanged && (d.last.modifierFlags & NSEventModifierFlagOption));
        user_alt(o.window, NO);
        ASSERT_TRUE(d.last.type == NSEventTypeFlagsChanged && !(d.last.modifierFlags & NSEventModifierFlagOption));
    }
    ASSERT_STR_EQ(o.field.stringValue.UTF8String, "");
    ASSERT_TRUE(o.window.firstResponder != nil && GetFocus() == focus && s.open);
    [s end];
    type_key(focus, 'A');
    ASSERT_STR_EQ(o.field.stringValue.UTF8String, "a");
    end_owner(o);
}

static void test_win32_popup_children(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        _CRPopupSession *s = begin(o);
        CRWinPopupView *views[3];
        _CRPopupWindow *p[3];
        for (int i = 0; i < 3; i++) {
            views[i] = make_view(100, 100, transparent);
            NSView *beside = o.anchor;
            if (i > 0) {
                beside = [[NSView alloc] initWithFrame:NSMakeRect(views[i].margins.left, views[i].margins.bottom + 40, 100, 20)];
                [views[i - 1] addSubview:beside];
            }
            p[i] = open_popup(s, views[i], transparent, beside, i ? CRPopupSideRight : CRPopupSideBelow);
            ASSERT_TRUE(p[i] != nil && p[i].parentPopup == (i ? p[i - 1] : nil));
        }
        RECT a = rect_of(p[0]), b = rect_of(p[1]);
        ASSERT_EQ((int)(b.left - a.left), 100); /* the visible parts touch, the row's top is the submenu's */
        ASSERT_EQ((int)(b.top - a.top), 40);
        [o.delegate.log removeAllObjects];
        for (int i = 0; i < 3; i++) user_act(views[i], NSMakePoint(views[i].margins.left + 50, views[i].margins.top + 5), MOVE, 0);
        ASSERT_TRUE([o.delegate.log[0] hasPrefix:@"move popup 0"] && [o.delegate.log[1] hasPrefix:@"move popup 1"] &&
                    [o.delegate.log[2] hasPrefix:@"move popup 2"]);
        /* another submenu of the first one takes the place of both */
        _CRPopupWindow *q = open_popup(s, make_view(100, 50, transparent), transparent, views[0].subviews[0], CRPopupSideRight);
        ASSERT_TRUE(q != nil && q.parentPopup == p[0]);
        ASSERT_EQ((int)s.popups.count, 2);
        ASSERT_TRUE(!IsWindowVisible(hwnd_of(p[1])) && !IsWindowVisible(hwnd_of(p[2])));
        [s closePopup:p[0]];
        ASSERT_TRUE(s.open && s.popups.count == 0 && GetCapture() == o.hwnd);
        end_owner(o);
    }
}

typedef enum {
    EndOrderOut, EndClose, EndInactive, EndOtherProgram, EndCancelMode, EndCaptureLost, EndMoved, EndMinimised, EndDisabled,
    EndSystemKey, EndCount
} EndBy;

static void test_win32_popup_ends_from_outside(void) {
    for (int how = 0; how < EndCount; how++) {
        Owner o = make_owner();
        _CRPopupSession *s = begin(o);
        _CRPopupWindow *p = open_popup(s, make_view(100, 100, how & 1), how & 1, o.anchor, CRPopupSideBelow);
        menu_pump();
        ASSERT_TRUE(p != nil && s.open);
        CRPopupEnd wanted = CRPopupEndDismissed;
        HWND popup = hwnd_of(p);
        switch ((EndBy)how) {
            case EndOrderOut: [o.window orderOut:nil]; wanted = CRPopupEndOwnerGone; break;
            case EndClose: [o.window close]; wanted = CRPopupEndOwnerGone; break;
            case EndInactive: SendMessageW(o.hwnd, WM_ACTIVATE, WA_INACTIVE, 0); wanted = CRPopupEndDeactivated; break;
            case EndOtherProgram: SendMessageW(o.hwnd, WM_ACTIVATEAPP, FALSE, 0); wanted = CRPopupEndDeactivated; break;
            case EndCancelMode: SendMessageW(o.hwnd, WM_CANCELMODE, 0, 0); break;
            case EndCaptureLost: ReleaseCapture(); break;
            case EndMoved: SetWindowPos(o.hwnd, NULL, 320, 150, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE); break;
            case EndMinimised: ShowWindow(o.hwnd, SW_MINIMIZE); break;
            case EndDisabled: EnableWindow(o.hwnd, FALSE); break;
            case EndSystemKey: user_send_key(o.window, VK_F4, YES, YES); break;
            default: break;
        }
        if (o.delegate.ends != 1 || s.open) fprintf(stderr, "  not ended by %d\n", how);
        ASSERT_EQ(o.delegate.ends, 1);
        if (how != EndMinimised) ASSERT_EQ((int)o.delegate.reason, (int)wanted); /* (what comes first is the system's) */
        ASSERT_TRUE(!s.open && [_CRPopupSession currentSession] == nil && p.session == nil);
        ASSERT_TRUE(!IsWindowVisible(popup));
        ASSERT_TRUE(GetCapture() != o.hwnd);
        if (how == EndDisabled) EnableWindow(o.hwnd, TRUE);
        if (how == EndMinimised) ShowWindow(o.hwnd, SW_RESTORE);
        end_owner(o);
    }
}

/* The window is destroyed with a session open, and with a popup which still fades */
static void test_win32_popup_owner_is_destroyed(void) {
    for (int released = 0; released < 2; released++) {
        @autoreleasepool {
            Owner o = make_owner();
            _CRPopupSession *s = begin(o);
            _CRPopupWindow *p = open_popup(s, make_view(100, 100, YES), YES, o.anchor, CRPopupSideBelow);
            HWND popup = hwnd_of(p);
            if (released) [s releaseInput];
            DestroyWindow(o.hwnd);
            ASSERT_TRUE([_CRPopupSession currentSession] == nil);
            ASSERT_TRUE(!IsWindowVisible(popup));
            [s end];
            ASSERT_EQ(o.delegate.ends, 1);
        }
        menu_pump();
    }
}

/* Counts what a tool tip is told: not to show, to show, and that the pointer has rested */
static LRESULT CALLBACK tip_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR which, DWORD_PTR counts) {
    (void)which;
    if (message == TTM_ACTIVATE) ((int *)counts)[wparam ? 1 : 0]++;
    if (message == WM_TIMER) ((int *)counts)[2]++;
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

/* The pointer rests on the button which has opened the menu: its tool tip would lie over the menu */
static void test_win32_popup_no_tool_tips_over_it(void) {
    Owner o = make_owner();
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL], *other = [NSButton buttonWithTitle:@"Other" target:nil action:NULL];
    button.toolTip = @"It opens a menu";
    other.toolTip = @"Goes away";
    [o.window.contentView addSubview:button];
    [o.window.contentView addSubview:other];
    HWND tip = _cr_win32_view([button _peer])->tipControl, second = _cr_win32_view([other _peer])->tipControl;
    ASSERT_TRUE(tip != NULL && second != NULL);
    int counts[3] = { 0, 0, 0 };
    SetWindowSubclass(tip, tip_proc, 1, (DWORD_PTR)counts);
    for (int i = 1; i <= 2; i++) {
        _CRPopupSession *s = begin(o);
        ASSERT_TRUE(open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow) != nil);
        ASSERT_EQ(counts[0], i);
        ASSERT_EQ(counts[1], i - 1);
        SendMessageW(tip, WM_TIMER, 77, 0); /* the time is over which began before the click */
        ASSERT_EQ(counts[2], i - 1);
        if (i == 2) other.toolTip = nil; /* (its tool tip is destroyed during the session) */
        [s end];
        ASSERT_EQ(counts[0], i);
        ASSERT_EQ(counts[1], i);
        SendMessageW(tip, WM_TIMER, 77, 0);
        ASSERT_EQ(counts[2], i);
    }
    ASSERT_TRUE(!IsWindow(second));
    RemoveWindowSubclass(tip, tip_proc, 1);
    end_owner(o);
}

static void test_win32_popup_place_at_the_edges(void) {
    Owner o = make_owner();
    MONITORINFO info = { .cbSize = sizeof(info) };
    GetMonitorInfoW(MonitorFromWindow(o.hwnd, MONITOR_DEFAULTTOPRIMARY), &info);
    RECT area = info.rcWork;
    for (int transparent = 0; transparent < 2; transparent++) {
        NSEdgeInsets m = transparent ? kInsets : kNoInsets;
        for (int corner = 0; corner < 2; corner++) {
            /* at the left edge near the top; the anchor near the right edge and the bottom */
            POINT client = { 0, 0 };
            ClientToScreen(o.hwnd, &client);
            RECT now = rect_of(o.window);
            int dx = client.x - now.left, dy = client.y - now.top;
            SetWindowPos(o.hwnd, NULL, corner ? area.right - 120 - dx : area.left - dx, corner ? area.bottom - 100 - dy : area.top,
                         0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            menu_pump();
            client = (POINT){ 20, 20 }; /* the anchor */
            ClientToScreen(o.hwnd, &client);
            _CRPopupSession *s = begin(o);
            _CRPopupWindow *p = open_popup(s, make_view(200, 80, transparent), transparent, o.anchor, CRPopupSideBelow);
            RECT r = rect_of(p);
            ASSERT_TRUE(p.placement.above == (corner == 1));
            ASSERT_EQ((int)(r.top + (int)m.top), (int)(corner ? client.y - 80 : client.y + 20));
            ASSERT_EQ((int)(r.left + (int)m.left), (int)(corner ? area.right - 200 : client.x));
            p = open_popup(s, make_view(100, 80, transparent), transparent, o.anchor, CRPopupSideRight);
            r = rect_of(p);
            ASSERT_TRUE(p.placement.left == (corner == 1));
            ASSERT_EQ((int)(r.left + (int)m.left), (int)(corner ? client.x - 100 : client.x + 60));
            /* higher than the screen: what there is, and the view has that size */
            CRWinPopupView *high = make_view(200, area.bottom - area.top + 50, transparent);
            p = open_popup(s, high, transparent, o.anchor, CRPopupSideBelow);
            int room = corner ? client.y - area.top : area.bottom - (client.y + 20);
            ASSERT_EQ((int)p.placement.height, room);
            ASSERT_EQ((int)high.frame.size.height, room + (int)(m.top + m.bottom));
            r = rect_of(p);
            ASSERT_EQ((int)(r.bottom - r.top), room + (int)(m.top + m.bottom));
            [s end];
        }
    }
    end_owner(o);
}

static void test_win32_popup_grows_and_unfolds(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        CRWinPopupDelegate *d = o.delegate;
        _CRPopupSession *s = begin(o);
        CRWinPopupView *view = make_view(100, 100, transparent);
        CGFloat more = view.margins.top + view.margins.bottom, width = view.frame.size.width;
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        RECT before = rect_of(p);
        ASSERT_TRUE([s resizePopup:p toSize:NSMakeSize(width, 180 + more)]);
        menu_pump();
        RECT after = rect_of(p);
        ASSERT_TRUE(after.left == before.left && after.top == before.top);
        ASSERT_EQ((int)(after.bottom - after.top), (int)(180 + more));
        ASSERT_EQ((int)view.frame.size.height, (int)(180 + more));
        ASSERT_EQ(pixel(p, 50, (int)view.margins.top + 170) & 0xffffff, 0xffu); /* (an opaque picture has no alpha) */
        /* the upper 40 points of the visible part: what is not shown has no mouse */
        p.shownPart = NSMakeRect(0, view.frame.size.height - view.margins.top - 40, width, 40 + view.margins.top);
        ASSERT_EQ((int)view.frame.size.height, (int)(180 + more)); /* the views stay */
        [d.log removeAllObjects];
        user_act(view, NSMakePoint(view.margins.left + 50, view.margins.top + 38), MOVE, 0);
        user_act(view, NSMakePoint(view.margins.left + 50, view.margins.top + 42), MOVE, 0);
        ASSERT_TRUE([d.log[0] hasPrefix:@"move popup 0"] && ![d.log[1] hasPrefix:@"move popup"]);
        if (!transparent) {
            HRGN region = CreateRectRgn(0, 0, 0, 0);
            RECT box = { 0, 0, 0, 0 };
            ASSERT_TRUE(GetWindowRgn(hwnd_of(p), region) != ERROR);
            GetRgnBox(region, &box);
            DeleteObject(region);
            ASSERT_EQ((int)box.bottom, 40);
        }
        p.shownPart = NSZeroRect;
        [d.log removeAllObjects];
        user_act(view, NSMakePoint(view.margins.left + 50, view.margins.top + 42), MOVE, 0);
        ASSERT_TRUE([d.log[0] hasPrefix:@"move popup 0"]);
        end_owner(o);
    }
}

static void test_win32_popup_opacity(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        _CRPopupSession *s = begin(o);
        _CRPopupWindow *p = open_popup(s, make_view(100, 100, transparent), transparent, o.anchor, CRPopupSideBelow);
        ASSERT_TRUE(p.hasOpacity);
        p.alphaValue = 0.5;
        ASSERT_DOUBLE_EQ(p.alphaValue, 0.5, 0.001);
        ASSERT_TRUE((GetWindowLongPtrW(hwnd_of(p), GWL_EXSTYLE) & WS_EX_LAYERED) != 0);
        if (!transparent) {
            BYTE alpha = 0;
            DWORD flags = 0;
            ASSERT_TRUE(GetLayeredWindowAttributes(hwnd_of(p), NULL, &alpha, &flags));
            ASSERT_TRUE(alpha == 128 && flags == LWA_ALPHA);
        }
        /* the fade: the program has the input again, the popup is still there; the next menu closes it at once */
        [s releaseInput];
        ASSERT_TRUE(!s.open && GetCapture() == NULL && IsWindowVisible(hwnd_of(p)));
        ASSERT_EQ(o.delegate.ends, 0);
        user_act(o.anchor, NSMakePoint(5, 5), DOWN, 1);
        user_act(o.anchor, NSMakePoint(5, 5), UP, 1);
        ASSERT_EQ(o.anchor.presses, 1);
        _CRPopupSession *next = begin(o);
        ASSERT_EQ(o.delegate.ends, 1);
        ASSERT_TRUE(!IsWindowVisible(hwnd_of(p)) && next.open);
        end_owner(o);
    }
}

/* A popup on a monitor with a scale of its own: sizes are in points */
static void test_win32_popup_scale(void) {
    Owner o = make_owner();
    _CRPopupSession *s = begin(o);
    CRWinPopupView *view = make_view(100, 60, YES);
    _CRPopupWindow *p = open_popup(s, view, YES, o.anchor, CRPopupSideBelow);
    _cr_win32_popup_set_scale(_cr_win32_window_peer(p), 1.5);
    ASSERT_DOUBLE_EQ(p.backingScaleFactor, 1.5, 0.001);
    ASSERT_TRUE([s resizePopup:p toSize:view.frame.size]);
    RECT r = rect_of(p);
    ASSERT_EQ((int)(r.right - r.left), 210);
    ASSERT_EQ((int)(r.bottom - r.top), 150);
    ASSERT_EQ((int)view.frame.size.width, 140);
    ASSERT_EQ((int)p.placement.height, 60);
    ASSERT_EQ(pixel(p, 28, 60), 0u);
    ASSERT_EQ(pixel(p, 32, 60), 0xff0000ffu);
    [o.delegate.log removeAllObjects];
    user_act(view, NSMakePoint(50, 40), MOVE, 0);
    ASSERT_TRUE([o.delegate.log[0] isEqual:@"move popup 0 50,60"]);
    end_owner(o);
}

/* --- Presses across the beginning and the end of a session --- */

static void test_win32_popup_opened_by_a_press_which_goes_on(void) {
    Owner o = make_owner();
    CRWinPopupDelegate *d = o.delegate;
    CRWinPopupView *view = make_view(100, 100, YES);
    __block _CRPopupSession *s = nil;
    __weak CRWinPopupView *bar = o.anchor;
    o.anchor.onPress = ^{
        s = [_CRPopupSession sessionWithOwner:bar.window delegate:d];
        open_popup(s, view, YES, bar, CRPopupSideBelow);
    };
    user_act(o.anchor, NSMakePoint(5, 5), DOWN, 1);
    ASSERT_TRUE(s.open);
    [d.log removeAllObjects];
    user_act(o.anchor, NSMakePoint(6, 5), MOVE, 1);
    user_act(view, NSMakePoint(50, 50), MOVE, 1);
    user_act(view, NSMakePoint(50, 50), UP, 1);
    ASSERT_EQ((int)d.log.count, 3);
    ASSERT_TRUE([d.log[0] hasPrefix:@"drag owner"] && [d.log[1] hasPrefix:@"drag popup 0"] && [d.log[2] hasPrefix:@"up popup 0"]);
    ASSERT_EQ(o.anchor.releases, 1); /* its press is over too */
    ASSERT_EQ(view.releases, 0);
    ASSERT_TRUE(s.open && GetCapture() == o.hwnd);
    o.anchor.onPress = nil;
    end_owner(o);
}

static void test_win32_popup_press_passed_on_to_the_owner(void) {
    for (int pass = 0; pass < 2; pass++) {
        Owner o = make_owner();
        _CRPopupSession *s = begin(o);
        open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
        o.delegate.onMouse = ^(_CRPopupSession *session, NSEvent *event, CRPopupPlace where) {
            if (event.type != NSEventTypeLeftMouseDown || where != CRPopupPlaceOwner) return;
            if (pass) [session endAndPassEventOn];
            else [session end];
        };
        user_act(o.anchor, NSMakePoint(5, 5), DOWN, 1);
        ASSERT_EQ(o.delegate.ends, 1);
        menu_pump();
        user_act(o.anchor, NSMakePoint(5, 5), UP, 1);
        ASSERT_EQ(o.anchor.presses, pass);
        ASSERT_EQ(o.anchor.releases, pass);
        end_owner(o);
    }
}

/* A secondary press in another window of the program ends the session and goes on to that window, which becomes the active
   one: a menu of it may open. A primary press is used up. */
static void test_win32_popup_press_passed_on_to_another_window(void) {
    for (int button = 1; button <= 3; button += 2) {
        for (int enabled = 0; enabled < 2; enabled++) {
            Owner other = make_owner(), o = make_owner();
            SetWindowPos(other.hwnd, NULL, 760, 150, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            menu_pump();
            if (!enabled) EnableWindow(other.hwnd, FALSE);
            _CRPopupSession *s = begin(o);
            open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
            o.delegate.onMouse = ^(_CRPopupSession *session, NSEvent *event, CRPopupPlace where) {
                if (event.type != NSEventTypeMouseMoved && where == CRPopupPlaceOutside) [session end];
            };
            user_act(other.anchor, NSMakePoint(5, 5), DOWN, (unsigned)button);
            ASSERT_EQ(o.delegate.ends, 1);
            menu_pump();
            BOOL goesOn = button == 3 && enabled;
            ASSERT_EQ(other.anchor.presses + other.anchor.secondaryPresses, goesOn);
            ASSERT_EQ(o.anchor.presses + o.anchor.secondaryPresses, 0);
            ASSERT_TRUE(GetActiveWindow() == (goesOn ? other.hwnd : o.hwnd));
            user_act(other.anchor, NSMakePoint(5, 5), UP, (unsigned)button);
            EnableWindow(other.hwnd, TRUE);
            end_owner(o);
            end_owner(other);
        }
    }
}

/* --- The loop --- */

static void test_win32_popup_run_until_the_end(void) {
    Owner o = make_owner();
    _CRPopupSession *s = begin(o);
    open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideAtPoint);
    dispatch_async(dispatch_get_main_queue(), ^{ [s end]; });
    [s runUntilEnd];
    ASSERT_TRUE(!s.open);
    ASSERT_EQ(o.delegate.ends, 1);
    [s runUntilEnd]; /* returns at once */
    /* a menu which is opened while another one runs ends that one; both loops return */
    __block int inner = 0;
    _CRPopupSession *outer = begin(o);
    /* (the main queue runs nothing else while a block of it runs) */
    _crb_app_perform_when_idle(^{
        _CRPopupSession *second = begin(o);
        _crb_app_perform_when_idle(^{ [second end]; });
        [second runUntilEnd];
        inner = !second.open;
    });
    [outer runUntilEnd];
    ASSERT_EQ(inner, 1);
    ASSERT_TRUE(!outer.open && [_CRPopupSession currentSession] == nil);
    end_owner(o);
}

/* The program is told to end while a menu runs */
static void test_win32_popup_program_ends(void) {
    Owner o = make_owner();
    _CRPopupSession *s = begin(o);
    open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideAtPoint);
    dispatch_async(dispatch_get_main_queue(), ^{ _crb_app_stop(); });
    [s runUntilEnd];
    [s end];
    ASSERT_EQ(o.delegate.ends, 1);
    end_owner(o);
}

/* --- A text field --- */

/* The EDIT, asked to paint itself, has the colour from top to bottom of a line of text in so many columns at least */
static BOOL shows_colour(HWND edit, COLORREF colour, int columns) {
    RECT client, line = { 0, 0, 0, 0 };
    GetClientRect(edit, &client);
    SendMessageW(edit, EM_GETRECT, 0, (LPARAM)&line);
    HDC screen = GetDC(NULL), dc = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, client.right, client.bottom);
    HGDIOBJ old = SelectObject(dc, bitmap);
    FillRect(dc, &client, (HBRUSH)GetStockObject(WHITE_BRUSH));
    SendMessageW(edit, WM_PRINTCLIENT, (WPARAM)dc, PRF_CLIENT | PRF_ERASEBKGND);
    int found = 0;
    for (int x = 0; x < client.right; x++) {
        BOOL all = YES;
        for (int y = line.top; y < line.top + 12 && all; y++) all = GetPixel(dc, x, y) == colour;
        found += all;
    }
    SelectObject(dc, old);
    DeleteObject(bitmap);
    DeleteDC(dc);
    ReleaseDC(NULL, screen);
    if (found < columns) fprintf(stderr, "  %d columns of %06lx\n", found, (unsigned long)colour);
    return found >= columns;
}

static void test_win32_popup_text_field(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        CRWinPopupDelegate *d = o.delegate;
        HWND focus = GetFocus();
        _CRPopupSession *s = begin(o);
        CRWinPopupView *view = make_view(200, 100, transparent);
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(view.margins.left + 10, view.margins.bottom + 50, 150, 24)];
        [view addSubview:field];
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        ASSERT_TRUE([p makeFirstResponder:field]);
        menu_pump();
        ASSERT_TRUE(GetFocus() == focus && GetActiveWindow() == o.hwnd); /* the owner stays active */
        int x = (int)view.margins.left + 80, y = (int)view.margins.top + 38;
        ASSERT_TRUE(transparent ? pixel(p, x, y) == 0xffffffffu : window_pixel(p, x, y) == 0xffffffu); /* it is there */
        d.takesKeys = NO;
        type_key(focus, 'A');
        type_key(focus, 'B');
        ASSERT_STR_EQ(field.stringValue.UTF8String, "ab");
        type_key(focus, VK_BACK);
        ASSERT_STR_EQ(field.stringValue.UTF8String, "a");
        d.takesKeys = YES;
        type_key(focus, 'X');
        ASSERT_STR_EQ(field.stringValue.UTF8String, "a");
        ASSERT_STR_EQ(o.field.stringValue.UTF8String, "");
        /* the field shows its caret, and what is selected */
        HWND edit = _cr_win32_view([field _peer])->hwnd;
        SetWindowTextW(edit, L"a  a");
        SendMessageW(edit, EM_SETSEL, 4, 4);
        ASSERT_TRUE(shows_colour(edit, 0x000000, 1));
        SendMessageW(edit, EM_SETSEL, 0, -1);
        ASSERT_TRUE(shows_colour(edit, GetSysColor(COLOR_HIGHLIGHT), 3));
        [s end];
        type_key(focus, 'Q');
        ASSERT_STR_EQ(o.field.stringValue.UTF8String, "q");
        end_owner(o);
    }
}

void run_win32_popup_tests(void) {
    RUN_TEST(test_win32_popup_leaves_the_owner_active);
    RUN_TEST(test_win32_popup_pixels);
    RUN_TEST(test_win32_popup_mouse);
    RUN_TEST(test_win32_popup_keys);
    RUN_TEST(test_win32_popup_children);
    RUN_TEST(test_win32_popup_ends_from_outside);
    RUN_TEST(test_win32_popup_owner_is_destroyed);
    RUN_TEST(test_win32_popup_no_tool_tips_over_it);
    RUN_TEST(test_win32_popup_place_at_the_edges);
    RUN_TEST(test_win32_popup_grows_and_unfolds);
    RUN_TEST(test_win32_popup_opacity);
    RUN_TEST(test_win32_popup_scale);
    RUN_TEST(test_win32_popup_opened_by_a_press_which_goes_on);
    RUN_TEST(test_win32_popup_press_passed_on_to_the_owner);
    RUN_TEST(test_win32_popup_press_passed_on_to_another_window);
    RUN_TEST(test_win32_popup_run_until_the_end);
    RUN_TEST(test_win32_popup_program_ends);
    RUN_TEST(test_win32_popup_text_field);
}
