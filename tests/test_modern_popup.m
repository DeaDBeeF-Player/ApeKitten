/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The windows of menus made of views, and their session (_CRPopupWindow.h): the owner keeps the focus, the pixels nothing
 * is painted on, who gets the input, the order of closing, the ends which come from outside, the place at the edges of the
 * screen, typing into a text field of a popup, opacity. Suite "modernpopup" (--suite=modernpopup). On Windows only the
 * place in an area is checked here (the windows: test_win32_popup.m), where there are no popups also that a session says so.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include "render_view.h"
#import "../ApeKitten/AppKit/_CRPopupWindow.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"

#if !defined(_WIN32) && CR_GTK == 3
#define HAS_POPUPS 1
#endif

/* --- The place in an area --- */

static NSRect place(NSRect rect, CGFloat w, CGFloat h, CRPopupSide side, CRPopupPlacement *p) {
    return _CRPopupPlaceInArea(rect, NSMakeSize(w, h), side, NSMakeRect(0, 0, 1000, 800), p);
}

#define ASSERT_RECT(r, px, py, pw, ph) do { \
    NSRect r_ = (r); \
    if (!NSEqualRects(r_, NSMakeRect(px, py, pw, ph))) \
        fprintf(stderr, "  got %g %g %g %g\n", r_.origin.x, r_.origin.y, r_.size.width, r_.size.height); \
    ASSERT_TRUE(NSEqualRects(r_, NSMakeRect(px, py, pw, ph))); \
} while (0)

static void test_place_below_a_rectangle(void) {
    CRPopupPlacement p;
    ASSERT_RECT(place(NSMakeRect(100, 50, 60, 20), 200, 300, CRPopupSideBelow, &p), 100, 70, 200, 300);
    ASSERT_TRUE(!p.above && !p.left);
    ASSERT_EQ((int)p.height, 300);
    ASSERT_EQ((int)p.room, 730);
    /* no room below: above, and the rectangle is not covered */
    ASSERT_RECT(place(NSMakeRect(100, 700, 60, 20), 200, 300, CRPopupSideBelow, &p), 100, 400, 200, 300);
    ASSERT_TRUE(p.above);
    ASSERT_EQ((int)p.room, 700);
    /* on neither side: the one with more room, as high as that is */
    ASSERT_RECT(place(NSMakeRect(100, 300, 60, 20), 200, 900, CRPopupSideBelow, &p), 100, 320, 200, 480);
    ASSERT_TRUE(!p.above);
    ASSERT_EQ((int)p.height, 480);
    ASSERT_RECT(place(NSMakeRect(100, 500, 60, 20), 200, 900, CRPopupSideBelow, &p), 100, 0, 200, 500);
    ASSERT_TRUE(p.above);
    /* moved to the left, not beyond the left edge */
    ASSERT_RECT(place(NSMakeRect(900, 50, 60, 20), 200, 300, CRPopupSideBelow, &p), 800, 70, 200, 300);
    ASSERT_RECT(place(NSMakeRect(-40, 50, 60, 20), 200, 300, CRPopupSideBelow, &p), 0, 70, 200, 300);
}

static void test_place_right_of_a_rectangle(void) {
    CRPopupPlacement p;
    ASSERT_RECT(place(NSMakeRect(100, 50, 200, 20), 200, 300, CRPopupSideRight, &p), 300, 50, 200, 300);
    ASSERT_TRUE(!p.above && !p.left);
    ASSERT_RECT(place(NSMakeRect(700, 50, 200, 20), 200, 300, CRPopupSideRight, &p), 500, 50, 200, 300);
    ASSERT_TRUE(p.left);
    /* moved up */
    ASSERT_RECT(place(NSMakeRect(100, 700, 200, 20), 200, 300, CRPopupSideRight, &p), 300, 500, 200, 300);
    ASSERT_RECT(place(NSMakeRect(100, 700, 200, 20), 200, 900, CRPopupSideRight, &p), 300, 0, 200, 800);
    ASSERT_EQ((int)p.height, 800);
    /* no room on both sides */
    ASSERT_RECT(place(NSMakeRect(100, 50, 850, 20), 200, 300, CRPopupSideRight, &p), 0, 50, 200, 300);
    ASSERT_TRUE(p.left);
}

static void test_place_at_a_point(void) {
    CRPopupPlacement p;
    ASSERT_RECT(place(NSMakeRect(100, 50, 0, 0), 200, 300, CRPopupSideAtPoint, &p), 100, 50, 200, 300);
    ASSERT_TRUE(!p.above && !p.left);
    /* to the left, and moved up, not above the point; 3 stay free below it */
    ASSERT_RECT(place(NSMakeRect(900, 700, 0, 0), 200, 300, CRPopupSideAtPoint, &p), 700, 497, 200, 300);
    ASSERT_TRUE(!p.above && p.left);
    ASSERT_RECT(place(NSMakeRect(100, 497, 0, 0), 200, 300, CRPopupSideAtPoint, &p), 100, 497, 200, 300);
    ASSERT_RECT(place(NSMakeRect(100, 700, 0, 0), 200, 799, CRPopupSideAtPoint, &p), 100, 0, 200, 799);
    ASSERT_RECT(place(NSMakeRect(100, 700, 0, 0), 200, 900, CRPopupSideAtPoint, &p), 100, 0, 200, 800);
    ASSERT_EQ((int)p.height, 800);
    /* the pointer has a width: right of it, or left */
    ASSERT_RECT(place(NSMakeRect(100, 50, 1, 0), 200, 300, CRPopupSideAtPoint, &p), 101, 50, 200, 300);
    ASSERT_RECT(place(NSMakeRect(799, 50, 1, 0), 200, 300, CRPopupSideAtPoint, &p), 800, 50, 200, 300);
    ASSERT_RECT(place(NSMakeRect(800, 50, 1, 0), 200, 300, CRPopupSideAtPoint, &p), 600, 50, 200, 300);
    /* no room on both sides: moved */
    ASSERT_RECT(place(NSMakeRect(500, 50, 1, 0), 600, 300, CRPopupSideAtPoint, &p), 400, 50, 600, 300);
    ASSERT_TRUE(!p.left);
}

/* Each submenu looks for the right side again, also after one to the left, and over the menu before that */
static void test_place_of_submenus_in_submenus(void) {
    CRPopupPlacement p;
    NSRect menu = place(NSMakeRect(700, 50, 200, 20), 200, 300, CRPopupSideRight, &p);
    ASSERT_TRUE(p.left && NSMinX(menu) == 500);
    menu = place(NSMakeRect(NSMinX(menu), 80, 200, 20), 250, 100, CRPopupSideRight, &p);
    ASSERT_TRUE(!p.left && NSMinX(menu) == 700);
    menu = place(NSMakeRect(NSMinX(menu), 80, 250, 20), 200, 100, CRPopupSideRight, &p);
    ASSERT_TRUE(p.left && NSMinX(menu) == 500);
}

/* --- Popups --- */

/* Fills the part inside of its margins, with round corners when it is transparent */
@interface CRPopupTestView : NSView
@property (nonatomic) NSEdgeInsets margins;
@property (nonatomic) CGFloat radius;
@property (nonatomic) int drawn, presses, releases, moves;
@end
@implementation CRPopupTestView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    self.drawn++;
    NSEdgeInsets m = self.margins;
    NSRect r = NSMakeRect(m.left, m.bottom, self.bounds.size.width - m.left - m.right, self.bounds.size.height - m.top - m.bottom);
    [[NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:self.radius yRadius:self.radius] fill];
}
- (void)mouseDown:(NSEvent *)event { (void)event; self.presses++; }
- (void)mouseUp:(NSEvent *)event { (void)event; self.releases++; }
- (void)mouseMoved:(NSEvent *)event { (void)event; self.moves++; }
@end

@interface CRPopupTestDelegate : NSObject <_CRPopupSessionDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic) BOOL takesMouse, takesKeys;
@property (nonatomic) int ends, placed;
@property (nonatomic) CRPopupEnd reason;
@property (nonatomic, copy) void (^onMouse)(_CRPopupSession *session, NSEvent *event, CRPopupPlace place);
@property (nonatomic, strong) NSEvent *last;
@property (nonatomic, weak) _CRPopupWindow *lastPopup;
@end
@implementation CRPopupTestDelegate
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
    NSUInteger index = popup ? [session.popups indexOfObject:popup] : NSNotFound;
    NSString *where = place == CRPopupPlacePopup ? [NSString stringWithFormat:@"popup %d", (int)index]
                      : place == CRPopupPlaceOwner ? @"owner" : @"outside";
    [self.log addObject:[NSString stringWithFormat:@"%@ %@ %d,%d", type, where, (int)event.locationInWindow.x,
                                                   (int)event.locationInWindow.y]];
    self.last = event;
    self.lastPopup = popup;
    if (self.onMouse) self.onMouse(session, event, place);
    return self.takesMouse;
}
- (BOOL)popupSession:(_CRPopupSession *)session keyEvent:(NSEvent *)event {
    (void)session;
    NSString *type = event.type == NSEventTypeKeyDown ? @"key" : event.type == NSEventTypeKeyUp ? @"key up" : @"flags";
    [self.log addObject:[NSString stringWithFormat:@"%@ %d", type, (int)event.keyCode]];
    self.last = event;
    return self.takesKeys;
}
- (void)popupSession:(_CRPopupSession *)session didEnd:(CRPopupEnd)reason {
    (void)session;
    self.ends++;
    self.reason = reason;
}
- (void)popupSession:(_CRPopupSession *)session didPlacePopup:(_CRPopupWindow *)popup {
    (void)session; (void)popup;
    self.placed++;
}
@end

#ifdef HAS_POPUPS

static void pump(void) {
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static const NSEdgeInsets kInsets = { 10, 20, 30, 20 }; /* top, left, bottom, right */
static const NSEdgeInsets kNoInsets = { 0, 0, 0, 0 };

/* The owner: a window with a text field which has the focus, and a view the popups are beside */
typedef struct {
    NSWindow *window;
    NSTextField *field;
    NSView *anchor;
    CRPopupTestDelegate *delegate;
} Owner;

static Owner make_owner(void) {
    render_prepare_colours();
    Owner o;
    o.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 400, 300)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    o.window.releasedWhenClosed = NO;
    o.field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 200, 24)];
    o.anchor = [[CRPopupTestView alloc] initWithFrame:NSMakeRect(20, 260, 60, 20)];
    [o.window.contentView addSubview:o.field];
    [o.window.contentView addSubview:o.anchor];
    render_make_key(o.window);
    [o.window makeFirstResponder:o.field];
    gtk_window_move(GTK_WINDOW([o.window _gtkWindowWidget]), 300, 200);
    pump();
    o.delegate = [[CRPopupTestDelegate alloc] init];
    return o;
}

static CRPopupTestView *make_view(CGFloat w, CGFloat h, BOOL transparent) {
    NSEdgeInsets m = transparent ? kInsets : kNoInsets;
    CRPopupTestView *view = [[CRPopupTestView alloc] initWithFrame:NSMakeRect(0, 0, w + m.left + m.right, h + m.top + m.bottom)];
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

/* A point of the screen's root window for a point of the window (Y down) */
static void origin(NSWindow *window, int *x, int *y) {
    gdk_window_get_origin(gtk_widget_get_window([window _gtkWindowWidget]), x, y);
}

/* The pixel as 0xAARRGGBB (a pixel with alpha 0 is 0) */
static unsigned pixel_of(GdkWindow *gdk, int x, int y) {
    GdkPixbuf *pixbuf = gdk_pixbuf_get_from_window(gdk, x, y, 1, 1);
    if (!pixbuf) return 0x12345678;
    const guchar *p = gdk_pixbuf_get_pixels(pixbuf);
    unsigned a = gdk_pixbuf_get_has_alpha(pixbuf) ? p[3] : 0xff;
    unsigned v = a == 0 ? 0 : a << 24 | (unsigned)p[0] << 16 | (unsigned)p[1] << 8 | p[2];
    g_object_unref(pixbuf);
    return v;
}

/* As the window has it */
static unsigned pixel(NSWindow *window, int x, int y) {
    return pixel_of(gtk_widget_get_window([window _gtkWindowWidget]), x, y);
}

/* As it is to be seen */
static unsigned screen_pixel(int x, int y) {
    return pixel_of(gdk_screen_get_root_window(gdk_screen_get_default()), x, y);
}

static void test_popup_leaves_the_focus_alone(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        NSResponder *first = o.window.firstResponder;
        NSUInteger windows = NSApp.windows.count;
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
        ASSERT_TRUE(s != nil && s.open && [_CRPopupSession currentSession] == s);
        CRPopupTestView *view = make_view(200, 300, transparent);
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        ASSERT_TRUE(p != nil);
        ASSERT_TRUE(p.transparent == (transparent != 0));
        ASSERT_EQ(o.delegate.placed, 1);
        pump();
        ASSERT_TRUE(view.drawn > 0);
        GtkWidget *w = [p _gtkWindowWidget];
        ASSERT_TRUE(gtk_widget_get_mapped(w));
        ASSERT_TRUE(view.window == p);
        ASSERT_TRUE(NSApp.keyWindow == o.window);
        ASSERT_TRUE(!p.isKeyWindow && !p.canBecomeKeyWindow && !p.canBecomeMainWindow);
        ASSERT_TRUE(o.window.firstResponder == first);
        ASSERT_TRUE(gtk_window_is_active(GTK_WINDOW([o.window _gtkWindowWidget])));
        ASSERT_TRUE(gtk_widget_has_focus(gtk_window_get_focus(GTK_WINDOW([o.window _gtkWindowWidget]))));
        ASSERT_EQ((int)NSApp.windows.count, (int)windows);
        ASSERT_TRUE(![NSApp.windows containsObject:p]);
        ASSERT_TRUE(gtk_window_get_window_type(GTK_WINDOW(w)) == GTK_WINDOW_POPUP); /* no title, not in the task bar */
        /* it is higher than what is left of the owner */
        int ox, oy, px, py;
        origin(o.window, &ox, &oy);
        origin(p, &px, &py);
        ASSERT_TRUE(py + gtk_widget_get_allocated_height(w) > oy + 300);
        [s end];
        ASSERT_TRUE(!s.open && [_CRPopupSession currentSession] == nil);
        ASSERT_EQ(o.delegate.ends, 1);
        ASSERT_TRUE(o.delegate.reason == CRPopupEndByProgram);
        /* (not after the next events: the X server reports the real focus when the grab ends, and without a window manager
           the owner only has the one the test has made up) */
        ASSERT_TRUE(NSApp.keyWindow == o.window && o.window.firstResponder == first);
        [o.window close];
        pump();
    }
}

static void test_popup_pixels(void) {
    Owner o = make_owner();
    _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
    _CRPopupWindow *p = open_popup(s, make_view(200, 100, YES), YES, o.anchor, CRPopupSideBelow);
    pump();
    ASSERT_EQ(pixel(p, 2, 2), 0u);            /* the margin */
    ASSERT_EQ(pixel(p, 20, 10), 0u);          /* the corner of the visible part */
    ASSERT_EQ(pixel(p, 219, 109), 0u);
    ASSERT_EQ(pixel(p, 100, 60), 0xff0000ffu);
    /* without transparency: no visual of its own, and every pixel is the view's */
    p = open_popup(s, make_view(200, 100, NO), NO, o.anchor, CRPopupSideBelow);
    pump();
    GtkWidget *w = [p _gtkWindowWidget];
    ASSERT_TRUE(gtk_widget_get_visual(w) == gdk_screen_get_system_visual(gtk_widget_get_screen(w)));
    ASSERT_EQ(pixel(p, 0, 0), 0xff0000ffu);
    ASSERT_EQ(pixel(p, 199, 99), 0xff0000ffu);
    [s end];
    [o.window close];
    pump();
}

static void test_popup_gets_the_mouse_everywhere(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        CRPopupTestDelegate *d = o.delegate;
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
        CRPopupTestView *view = make_view(200, 300, transparent);
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        pump();
        [d.log removeAllObjects];
        NSEdgeInsets m = view.margins;
        GtkWidget *w = [view _gtkWidget], *owner = [o.window.contentView _gtkWidget];
        CGFloat height = view.bounds.size.height;
        _cr_gtk_test_motion(w, m.left + 5, m.top + 6, 0);
        _cr_gtk_test_press(w, m.left + 5, m.top + 6, 1, 1, 0);
        _cr_gtk_test_motion(w, m.left + 7, m.top + 6, GDK_BUTTON1_MASK);
        _cr_gtk_test_release(w, m.left + 7, m.top + 6, 1, 0);
        _cr_gtk_test_press(w, m.left + 5, m.top + 6, 3, 1, 0);
        _cr_gtk_test_release(w, m.left + 5, m.top + 6, 3, 0);
        _cr_gtk_test_scroll(w, m.left + 5, m.top + 6, 0, 1);
        int x = (int)m.left + 5, y = (int)(height - m.top - 6);
        NSArray *wanted = @[
            [NSString stringWithFormat:@"move popup 0 %d,%d", x, y], [NSString stringWithFormat:@"down popup 0 %d,%d", x, y],
            [NSString stringWithFormat:@"drag popup 0 %d,%d", x + 2, y], [NSString stringWithFormat:@"up popup 0 %d,%d", x + 2, y],
            [NSString stringWithFormat:@"right down popup 0 %d,%d", x, y], [NSString stringWithFormat:@"other popup 0 %d,%d", x, y],
            [NSString stringWithFormat:@"wheel popup 0 %d,%d", x, y]
        ];
        if (![d.log isEqual:wanted]) NSLog(@"%@", d.log);
        ASSERT_TRUE([d.log isEqual:wanted]);
        ASSERT_TRUE(d.last.window == p && d.lastPopup == p);
        ASSERT_EQ(view.presses + view.releases + view.moves, 0); /* the delegate said that it was all */

        /* in the owner: free of the popup, and where the popup lies above it; outside of both */
        [d.log removeAllObjects];
        _cr_gtk_test_motion(owner, 350, 20, 0);
        _cr_gtk_test_press(owner, 350, 20, 1, 1, 0);
        _cr_gtk_test_release(owner, 350, 20, 1, 0);
        ASSERT_TRUE(d.last.window == o.window && d.lastPopup == nil);
        _cr_gtk_test_motion(owner, 100, 100, 0);
        _cr_gtk_test_press(owner, -30, 20, 1, 1, 0);
        _cr_gtk_test_release(owner, -30, 20, 1, 0);
        ASSERT_TRUE(d.last.window == o.window && d.lastPopup == nil);
        ASSERT_EQ((int)d.log.count, 6);
        ASSERT_TRUE([d.log[0] isEqual:@"move owner 350,280"]);
        ASSERT_TRUE([d.log[1] isEqual:@"down owner 350,280"]);
        ASSERT_TRUE([d.log[2] isEqual:@"up owner 350,280"]);
        ASSERT_TRUE([d.log[3] hasPrefix:@"move popup 0 "]);
        ASSERT_TRUE([d.log[4] isEqual:@"down outside -30,280"]);
        ASSERT_TRUE([d.log[5] isEqual:@"up outside -30,280"]);
        if (transparent) {
            /* the margin is not the popup */
            [d.log removeAllObjects];
            _cr_gtk_test_motion(w, 5, height - 5, 0);
            ASSERT_TRUE(![d.log[0] hasPrefix:@"move popup"]);
        }

        /* not used up: the view gets it, also the rest of a press which leaves the popup */
        d.takesMouse = NO;
        _cr_gtk_test_press(w, m.left + 5, m.top + 6, 1, 1, 0);
        _cr_gtk_test_release(owner, 350, 20, 1, 0);
        ASSERT_EQ(view.presses, 1);
        ASSERT_EQ(view.releases, 1);
        [view addTrackingArea:[[NSTrackingArea alloc] initWithRect:view.bounds
                                                           options:NSTrackingMouseMoved | NSTrackingActiveAlways
                                                             owner:view
                                                          userInfo:nil]];
        _cr_gtk_test_motion(w, m.left + 9, m.top + 9, 0);
        ASSERT_EQ(view.moves, 1);
        /* also when the owner is modal */
        gtk_grab_add([o.window _gtkWindowWidget]);
        _cr_gtk_test_press(w, m.left + 5, m.top + 6, 1, 1, 0);
        _cr_gtk_test_release(w, m.left + 5, m.top + 6, 1, 0);
        ASSERT_EQ(view.presses, 2);
        ASSERT_EQ(view.releases, 2);
        ASSERT_TRUE(gtk_grab_get_current() == [o.window _gtkWindowWidget]);
        gtk_grab_remove([o.window _gtkWindowWidget]);
        /* the owner does not */
        int before = ((CRPopupTestView *)o.anchor).presses;
        _cr_gtk_test_press(owner, 30, 25, 1, 1, 0);
        _cr_gtk_test_release(owner, 30, 25, 1, 0);
        ASSERT_EQ(((CRPopupTestView *)o.anchor).presses, before);
        [s end];
        [o.window close];
        pump();
    }
}

static void test_popup_gets_the_keys(void) {
    Owner o = make_owner();
    CRPopupTestDelegate *d = o.delegate;
    _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
    open_popup(s, make_view(200, 100, NO), NO, o.anchor, CRPopupSideBelow);
    pump();
    GtkWidget *owner = [o.window _gtkWindowWidget];
    const guint keys[] = { GDK_KEY_Tab, GDK_KEY_Escape, GDK_KEY_F10, GDK_KEY_a, GDK_KEY_Down, GDK_KEY_Return };
    for (int take = 1; take >= 0; take--) {
        d.takesKeys = take != 0;
        for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
            [d.log removeAllObjects];
            _cr_gtk_test_send_key(owner, GDK_KEY_PRESS, keys[i], 0);
            _cr_gtk_test_send_key(owner, GDK_KEY_RELEASE, keys[i], 0);
            ASSERT_EQ((int)d.log.count, 2);
            ASSERT_TRUE([d.log[0] hasPrefix:@"key "] && [d.log[1] hasPrefix:@"key up "]);
        }
        [d.log removeAllObjects];
        _cr_gtk_test_send_key(owner, GDK_KEY_PRESS, GDK_KEY_Alt_L, 0);
        ASSERT_TRUE(d.last.type == NSEventTypeFlagsChanged && (d.last.modifierFlags & NSEventModifierFlagOption));
        _cr_gtk_test_send_key(owner, GDK_KEY_RELEASE, GDK_KEY_Alt_L, GDK_MOD1_MASK);
        ASSERT_TRUE(d.last.type == NSEventTypeFlagsChanged && !(d.last.modifierFlags & NSEventModifierFlagOption));
    }
    ASSERT_STR_EQ([o.field.stringValue UTF8String], ""); /* the owner has the first responder, and got none of them */
    [s end];
    _cr_gtk_test_send_key(owner, GDK_KEY_PRESS, GDK_KEY_a, 0);
    _cr_gtk_test_send_key(owner, GDK_KEY_RELEASE, GDK_KEY_a, 0);
    ASSERT_STR_EQ([o.field.stringValue UTF8String], "a");
    [o.window close];
    pump();
}

static void test_popup_children(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        CRPopupTestDelegate *d = o.delegate;
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
        CRPopupTestView *views[3];
        _CRPopupWindow *p[3];
        for (int i = 0; i < 3; i++) {
            views[i] = make_view(100, 100, transparent);
            NSView *beside = o.anchor;
            if (i > 0) {
                beside = [[NSView alloc] initWithFrame:NSMakeRect(views[i].margins.left, views[i].margins.bottom + 40, 100, 20)];
                [views[i - 1] addSubview:beside];
            }
            p[i] = open_popup(s, views[i], transparent, beside, i ? CRPopupSideRight : CRPopupSideBelow);
            ASSERT_TRUE(p[i] != nil);
            pump();
        }
        ASSERT_TRUE(p[0].parentPopup == nil && p[1].parentPopup == p[0] && p[2].parentPopup == p[1]);
        ASSERT_EQ((int)s.popups.count, 3);
        int x0, y0, x1, y1;
        origin(p[0], &x0, &y0);
        origin(p[1], &x1, &y1);
        ASSERT_EQ(x1 - x0, 100); /* the visible parts touch, the row's top is the submenu's */
        ASSERT_EQ(y1 - y0, 40);
        [d.log removeAllObjects];
        for (int i = 0; i < 3; i++) _cr_gtk_test_motion([views[i] _gtkWidget], views[i].margins.left + 50, views[i].margins.top + 5, 0);
        ASSERT_TRUE([d.log[0] hasPrefix:@"move popup 0"] && [d.log[1] hasPrefix:@"move popup 1"] && [d.log[2] hasPrefix:@"move popup 2"]);

        /* another submenu of the first one takes the place of both */
        CRPopupTestView *other = make_view(100, 50, transparent);
        _CRPopupWindow *q = open_popup(s, other, transparent, views[0].subviews[0], CRPopupSideRight);
        ASSERT_TRUE(q != nil && q.parentPopup == p[0]);
        ASSERT_EQ((int)s.popups.count, 2);
        ASSERT_TRUE(p[1].session == nil && p[2].session == nil);
        ASSERT_TRUE(!gtk_widget_get_visible([p[1] _gtkWindowWidget]) && !gtk_widget_get_visible([p[2] _gtkWindowWidget]));
        [s closePopup:q];
        ASSERT_EQ((int)s.popups.count, 1);
        ASSERT_TRUE(s.open);
        [s closePopup:p[0]];
        ASSERT_TRUE(s.open && s.popups.count == 0);
        /* the bar goes on to its next menu in the same session */
        ASSERT_TRUE(open_popup(s, make_view(100, 100, transparent), transparent, o.anchor, CRPopupSideBelow) != nil);
        ASSERT_EQ(d.ends, 0);
        [s end];
        ASSERT_EQ(d.ends, 1);
        ASSERT_EQ((int)s.popups.count, 0);
        [o.window close];
        pump();
    }
}

static void test_popup_session_ends_from_outside(void) {
    for (int how = 0; how < 3; how++) {
        Owner o = make_owner();
        CRPopupTestDelegate *d = o.delegate;
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
        _CRPopupWindow *p = open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
        pump();
        if (how == 0) [o.window orderOut:nil];
        else if (how == 1) [o.window close];
        else _cr_gtk_test_window_focus_change([o.window _gtkWindowWidget], FALSE);
        for (int i = 0; i < 100 && how == 2 && d.ends == 0; i++) pump(); /* (it waits whether the focus comes back) */
        ASSERT_EQ(d.ends, 1);
        ASSERT_TRUE(d.reason == (how == 2 ? CRPopupEndDeactivated : CRPopupEndOwnerGone));
        ASSERT_TRUE(!s.open && p.session == nil);
        ASSERT_TRUE(!gtk_widget_get_visible([p _gtkWindowWidget]));
        ASSERT_TRUE([s openPopupWithContentView:make_view(9, 9, NO) insets:kNoInsets transparent:NO
                                     besideRect:NSZeroRect ofView:o.anchor side:CRPopupSideBelow] == nil);
        [s end];
        ASSERT_EQ(d.ends, 1);
        if (how == 2) [o.window close];
        pump();
        ASSERT_TRUE([_CRPopupSession sessionWithOwner:o.window delegate:d] == nil); /* it is not shown */
    }
}

/* X11 tells of a grab and of its end as of a change of the focus. What it tells of the end of one session comes when the
   next one is open already, and does not end that. */
static void test_popup_session_right_after_another(void) {
    Owner o = make_owner();
    CRPopupTestDelegate *d = o.delegate;
    _CRPopupSession *first = [_CRPopupSession sessionWithOwner:o.window delegate:d];
    open_popup(first, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
    [first end];
    ASSERT_EQ(d.ends, 1);
    _CRPopupSession *second = [_CRPopupSession sessionWithOwner:o.window delegate:d];
    open_popup(second, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
    /* (the server tells nothing when the window has the focus already) */
    _cr_gtk_test_window_focus_change([o.window _gtkWindowWidget], FALSE);
    _cr_gtk_test_window_focus_change([o.window _gtkWindowWidget], TRUE);
    gint64 end = g_get_monotonic_time() + 300 * G_TIME_SPAN_MILLISECOND;
    while (g_get_monotonic_time() < end) pump();
    ASSERT_EQ(d.ends, 1);
    ASSERT_TRUE(second.open);
    [second end];
    [o.window close];
    pump();
}

static void test_popup_place_at_the_edges(void) {
    Owner o = make_owner();
    GtkWidget *owner = [o.window _gtkWindowWidget];
    GdkRectangle area;
    gdk_monitor_get_workarea(gdk_display_get_primary_monitor(gtk_widget_get_display(owner))
                                 ?: gdk_display_get_monitor(gtk_widget_get_display(owner), 0), &area);
    for (int transparent = 0; transparent < 2; transparent++) {
        NSEdgeInsets m = transparent ? kInsets : kNoInsets;
        int ox, oy, ax, ay, px, py;
        for (int corner = 0; corner < 2; corner++) {
            /* at the left edge near the top; at the right edge and the bottom */
            gtk_window_move(GTK_WINDOW(owner), corner ? area.x + area.width - 120 : area.x, corner ? area.y + area.height - 100 : area.y);
            pump();
            origin(o.window, &ox, &oy);
            gtk_widget_translate_coordinates([o.anchor _gtkWidget], owner, 0, 0, &ax, &ay);
            ax += ox;
            ay += oy;
            _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
            _CRPopupWindow *p = open_popup(s, make_view(200, 80, transparent), transparent, o.anchor, CRPopupSideBelow);
            pump();
            origin(p, &px, &py);
            px += (int)m.left;
            py += (int)m.top;
            ASSERT_TRUE(p.placement.above == (corner == 1));
            ASSERT_EQ((int)p.placement.height, 80);
            ASSERT_EQ(py, corner ? ay - 80 : ay + 20);
            ASSERT_EQ(px, corner ? area.x + area.width - 200 : ax);

            p = open_popup(s, make_view(100, 80, transparent), transparent, o.anchor, CRPopupSideRight);
            pump();
            origin(p, &px, &py);
            ASSERT_TRUE(p.placement.left == (corner == 1));
            ASSERT_EQ(px + (int)m.left, corner ? ax - 100 : ax + 60);

            /* higher than the screen: what there is, and the view has that size */
            CRPopupTestView *high = make_view(200, area.height + 50, transparent);
            p = open_popup(s, high, transparent, o.anchor, CRPopupSideBelow);
            pump();
            int room = corner ? ay - area.y : area.y + area.height - (ay + 20);
            ASSERT_EQ((int)p.placement.height, room);
            ASSERT_EQ((int)p.placement.room, room);
            ASSERT_EQ((int)high.frame.size.height, room + (int)(m.top + m.bottom));
            ASSERT_EQ(gtk_widget_get_allocated_height([p _gtkWindowWidget]), room + (int)(m.top + m.bottom));
            [s end];
        }
    }
    [o.window close];
    pump();
}

/* The size of a popup which is open, and a part of it */
static void test_popup_grows_and_unfolds(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
        CRPopupTestView *view = make_view(100, 100, transparent);
        CGFloat more = view.margins.top + view.margins.bottom, width = view.frame.size.width;
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        pump();
        int x, y, x2, y2;
        origin(p, &x, &y);
        ASSERT_TRUE([s resizePopup:p toSize:NSMakeSize(width, 180 + more)]);
        pump();
        origin(p, &x2, &y2);
        ASSERT_TRUE(x2 == x && y2 == y);
        ASSERT_EQ((int)view.frame.size.height, (int)(180 + more));
        ASSERT_EQ(gtk_widget_get_allocated_height([p _gtkWindowWidget]), (int)(180 + more));
        ASSERT_EQ((int)p.placement.height, 180);
        ASSERT_EQ(pixel(p, 50, (int)view.margins.top + 170), 0xff0000ffu);

        /* the upper 40 points of the visible part */
        p.shownPart = NSMakeRect(0, view.frame.size.height - view.margins.top - 40, width, 40 + view.margins.top);
        pump();
        ASSERT_EQ((int)view.frame.size.height, (int)(180 + more)); /* the views stay */
        int sx = x + (int)view.margins.left + 50, sy = y + (int)view.margins.top;
        ASSERT_EQ(screen_pixel(sx, sy + 38), 0xff0000ffu);
        for (int i = 0; i < 20 && screen_pixel(sx, sy + 42) == 0xff0000ffu; i++) pump(); /* (the owner paints there again) */
        ASSERT_TRUE(screen_pixel(sx, sy + 42) != 0xff0000ffu);
        /* and what is not shown has no mouse */
        CRPopupTestDelegate *d = o.delegate;
        [d.log removeAllObjects];
        _cr_gtk_test_motion([view _gtkWidget], view.margins.left + 50, view.margins.top + 38, 0);
        _cr_gtk_test_motion([view _gtkWidget], view.margins.left + 50, view.margins.top + 42, 0);
        ASSERT_TRUE([d.log[0] hasPrefix:@"move popup 0"] && ![d.log[1] hasPrefix:@"move popup"]);
        p.shownPart = NSZeroRect;
        pump();
        ASSERT_EQ(screen_pixel(sx, sy + 170), 0xff0000ffu);
        [s end];
        [o.window close];
        pump();
    }
}

static void test_popup_opacity(void) {
    Owner o = make_owner();
    _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
    _CRPopupWindow *p = open_popup(s, make_view(100, 100, YES), YES, o.anchor, CRPopupSideBelow);
    pump();
    p.alphaValue = 0.5;
    pump();
    ASSERT_DOUBLE_EQ(p.alphaValue, 0.5, 0.001);
    unsigned v = pixel(p, 50, 50);
    ASSERT_TRUE((v >> 24) >= 0x7e && (v >> 24) <= 0x81);
    p.alphaValue = 1;
    pump();
    ASSERT_EQ(pixel(p, 50, 50), 0xff0000ffu);
    /* the fade: the program has the input again, the popup is still there */
    [s releaseInput];
    ASSERT_TRUE(!s.open && [_CRPopupSession currentSession] == nil);
    ASSERT_EQ((int)s.popups.count, 1);
    ASSERT_EQ(o.delegate.ends, 0);
    int before = ((CRPopupTestView *)o.anchor).presses;
    _cr_gtk_test_press([o.anchor _gtkWidget], 5, 5, 1, 1, 0);
    _cr_gtk_test_release([o.anchor _gtkWidget], 5, 5, 1, 0);
    ASSERT_EQ(((CRPopupTestView *)o.anchor).presses, before + 1);
    /* the next menu closes it at once */
    _CRPopupSession *next = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
    ASSERT_EQ(o.delegate.ends, 1);
    ASSERT_EQ((int)s.popups.count, 0);
    [next end];
    [o.window close];
    pump();
}

/* A window without an alpha channel has an opacity where the display is composited */
static void test_popup_opacity_without_transparency(void) {
    Owner o = make_owner();
    _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
    _CRPopupWindow *p = open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
    pump();
    BOOL composited = gdk_screen_is_composited(gtk_widget_get_screen([p _gtkWindowWidget])) ? YES : NO;
    ASSERT_TRUE(p.hasOpacity == composited);
    ASSERT_TRUE([_CRPopupSession canBeTransparentInWindow:o.window] == composited);
    p.alphaValue = 0.5;
    pump();
    ASSERT_EQ(pixel(p, 50, 50), 0xff0000ffu); /* (what is painted is the same: the compositing manager does it) */
    [s end];
    [o.window close];
    pump();
}

/* --- Presses across the beginning and the end of a session --- */

@interface CRPopupOpener : CRPopupTestView
@property (nonatomic, copy) void (^onPress)(void);
@end
@implementation CRPopupOpener
- (void)mouseDown:(NSEvent *)event {
    [super mouseDown:event];
    if (self.onPress) self.onPress();
}
@end

/* Press on the bar, drag to a row, release performs it */
static void test_popup_opened_by_a_press_which_goes_on(void) {
    Owner o = make_owner();
    CRPopupTestDelegate *d = o.delegate;
    CRPopupOpener *bar = [[CRPopupOpener alloc] initWithFrame:NSMakeRect(100, 260, 60, 20)];
    [o.window.contentView addSubview:bar];
    pump();
    CRPopupTestView *view = make_view(100, 100, YES);
    __block _CRPopupSession *s = nil;
    __weak CRPopupOpener *weakBar = bar;
    bar.onPress = ^{
        s = [_CRPopupSession sessionWithOwner:weakBar.window delegate:d];
        open_popup(s, view, YES, weakBar, CRPopupSideBelow);
    };
    _cr_gtk_test_press([bar _gtkWidget], 5, 5, 1, 1, 0);
    ASSERT_TRUE(s.open);
    pump();
    [d.log removeAllObjects];
    _cr_gtk_test_motion([bar _gtkWidget], 6, 5, GDK_BUTTON1_MASK);
    _cr_gtk_test_motion([view _gtkWidget], 50, 50, GDK_BUTTON1_MASK);
    _cr_gtk_test_release([view _gtkWidget], 50, 50, 1, 0);
    ASSERT_EQ((int)d.log.count, 3);
    ASSERT_TRUE([d.log[0] hasPrefix:@"drag owner"] && [d.log[1] hasPrefix:@"drag popup 0"] && [d.log[2] hasPrefix:@"up popup 0"]);
    ASSERT_EQ(bar.releases, 1); /* its press is over too */
    ASSERT_EQ(view.releases, 0);
    [d.log removeAllObjects];
    _cr_gtk_test_motion([view _gtkWidget], 51, 50, 0);
    ASSERT_TRUE([d.log[0] hasPrefix:@"move popup 0"]);
    [s end];
    [o.window close];
    pump();
}

static void test_popup_press_passed_on_to_the_owner(void) {
    for (int pass = 0; pass < 2; pass++) {
        Owner o = make_owner();
        CRPopupTestDelegate *d = o.delegate;
        CRPopupTestView *anchor = (CRPopupTestView *)o.anchor;
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
        open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideBelow);
        pump();
        d.onMouse = ^(_CRPopupSession *session, NSEvent *event, CRPopupPlace where) {
            if (event.type != NSEventTypeLeftMouseDown || where != CRPopupPlaceOwner) return;
            if (pass) [session endAndPassEventOn];
            else [session end];
        };
        _cr_gtk_test_press([o.anchor _gtkWidget], 5, 5, 1, 1, 0);
        ASSERT_EQ(d.ends, 1);
        pump();
        _cr_gtk_test_release([o.anchor _gtkWidget], 5, 5, 1, 0);
        ASSERT_EQ(anchor.presses, pass);
        d.onMouse = nil;
        [o.window close];
        pump();
    }
}

/* X11 gives a press in the margin of a popup (its shadow) to the window of the popup, which is gone when the press is
   passed on: the view of the owner under it gets it */
static void test_popup_press_in_the_margin_passed_on(void) {
    Owner o = make_owner();
    CRPopupTestDelegate *d = o.delegate;
    CRPopupTestView *anchor = (CRPopupTestView *)o.anchor;
    _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
    _CRPopupWindow *p = open_popup(s, make_view(100, 100, YES), YES, o.anchor, CRPopupSideBelow);
    pump();
    __block int inOwner = 0;
    d.onMouse = ^(_CRPopupSession *session, NSEvent *event, CRPopupPlace where) {
        if (event.type != NSEventTypeLeftMouseDown) return;
        inOwner = where == CRPopupPlaceOwner;
        [session endAndPassEventOn];
    };
    /* the visible part is below the anchor: the last row of the margin is the last one of the anchor */
    _cr_gtk_test_press([p _gtkWindowWidget], kInsets.left + 5, kInsets.top - 1, 1, 1, 0);
    ASSERT_EQ(d.ends, 1);
    ASSERT_EQ(inOwner, 1);
    pump();
    _cr_gtk_test_release([o.anchor _gtkWidget], 5, 19, 1, 0);
    ASSERT_EQ(anchor.presses, 1);
    d.onMouse = nil;
    [o.window close];
    pump();
}

static gboolean end_session_cb(gpointer data) {
    [(__bridge _CRPopupSession *)data end];
    return G_SOURCE_REMOVE;
}

static void test_popup_run_until_the_end(void) {
    Owner o = make_owner();
    _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:o.delegate];
    open_popup(s, make_view(100, 100, NO), NO, o.anchor, CRPopupSideAtPoint);
    g_idle_add_full(G_PRIORITY_LOW, end_session_cb, (__bridge void *)s, NULL);
    [s runUntilEnd];
    ASSERT_TRUE(!s.open);
    ASSERT_EQ(o.delegate.ends, 1);
    ASSERT_TRUE(o.delegate.reason == CRPopupEndByProgram);
    [s runUntilEnd]; /* returns at once */
    [o.window close];
    pump();
}

/* --- A text field --- */

static void type_key(GtkWidget *window, guint key, guint state) {
    _cr_gtk_test_send_key(window, GDK_KEY_PRESS, key, state);
    _cr_gtk_test_send_key(window, GDK_KEY_RELEASE, key, state);
}

static void test_popup_text_field(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Owner o = make_owner();
        CRPopupTestDelegate *d = o.delegate;
        GtkWidget *owner = [o.window _gtkWindowWidget];
        GtkWidget *ownerFocus = gtk_window_get_focus(GTK_WINDOW(owner));
        NSResponder *first = o.window.firstResponder;
        ASSERT_TRUE(gtk_widget_has_focus(ownerFocus));
        _CRPopupSession *s = [_CRPopupSession sessionWithOwner:o.window delegate:d];
        CRPopupTestView *view = make_view(200, 100, transparent);
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(view.margins.left + 10, view.margins.bottom + 50, 150, 24)];
        [view addSubview:field];
        _CRPopupWindow *p = open_popup(s, view, transparent, o.anchor, CRPopupSideBelow);
        pump();
        ASSERT_TRUE(gtk_widget_has_focus(ownerFocus)); /* nobody has asked for the field */
        ASSERT_TRUE([p makeFirstResponder:field]);
        pump();
        GtkWidget *entry = gtk_window_get_focus(GTK_WINDOW([p _gtkWindowWidget]));
        ASSERT_TRUE(GTK_IS_ENTRY(entry));
        ASSERT_TRUE(gtk_widget_has_focus(entry)); /* it has a caret, and its input method is on */
        ASSERT_TRUE(!gtk_widget_has_focus(ownerFocus));
        ASSERT_TRUE(NSApp.keyWindow == o.window && o.window.firstResponder == first);

        d.takesKeys = NO;
        type_key(owner, GDK_KEY_a, 0);
        type_key(owner, GDK_KEY_b, 0);
        ASSERT_STR_EQ([field.stringValue UTF8String], "ab");
        type_key(owner, GDK_KEY_BackSpace, 0);
        ASSERT_STR_EQ([field.stringValue UTF8String], "a");
        d.takesKeys = YES;
        type_key(owner, GDK_KEY_x, 0);
        ASSERT_STR_EQ([field.stringValue UTF8String], "a");
        d.takesKeys = NO;
        ASSERT_STR_EQ([o.field.stringValue UTF8String], "");

        /* what an input method composes: its keys are not the menu's */
        [d.log removeAllObjects];
        g_signal_emit_by_name(entry, "preedit-changed", "e");
        type_key(owner, GDK_KEY_c, 0);
        ASSERT_EQ((int)d.log.count, 0);
        ASSERT_STR_EQ([field.stringValue UTF8String], "ac");
        g_signal_emit_by_name(entry, "preedit-changed", "");
        type_key(owner, GDK_KEY_Down, 0);
        ASSERT_EQ((int)d.log.count, 2);
        /* the one of GTK: a dead key */
        type_key(owner, GDK_KEY_dead_acute, 0);
        type_key(owner, GDK_KEY_e, 0);
        ASSERT_STR_EQ([field.stringValue UTF8String], "ac\xc3\xa9");

        /* a click into the field is the field's */
        d.takesMouse = NO;
        _cr_gtk_test_press([field _gtkWidget], 20, 10, 1, 1, 0);
        _cr_gtk_test_release([field _gtkWidget], 20, 10, 1, 0);
        ASSERT_TRUE(gtk_widget_has_focus(entry));

        /* it gives the caret back when it is not the first responder any more, and when the menu closes */
        [p makeFirstResponder:nil];
        ASSERT_TRUE(!gtk_widget_has_focus(entry) && gtk_widget_has_focus(ownerFocus));
        type_key(owner, GDK_KEY_z, 0);
        ASSERT_STR_EQ([field.stringValue UTF8String], "ac\xc3\xa9");
        [p makeFirstResponder:field];
        ASSERT_TRUE(gtk_widget_has_focus(entry) && !gtk_widget_has_focus(ownerFocus));
        [s end];
        ASSERT_TRUE(gtk_widget_has_focus(ownerFocus));
        ASSERT_TRUE(NSApp.keyWindow == o.window && o.window.firstResponder == first);
        type_key(owner, GDK_KEY_q, 0);
        ASSERT_STR_EQ([o.field.stringValue UTF8String], "q");
        [o.window close];
        pump();
    }
}

#endif /* HAS_POPUPS */

static void test_popup_availability(void) {
#if defined(HAS_POPUPS) || defined(_WIN32)
    ASSERT_TRUE([_CRPopupSession isAvailable]);
#else
    ASSERT_TRUE(![_CRPopupSession isAvailable]);
    ASSERT_TRUE(![_CRPopupSession canBeTransparentInWindow:nil]);
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    CRPopupTestDelegate *delegate = [[CRPopupTestDelegate alloc] init];
    ASSERT_TRUE([_CRPopupSession sessionWithOwner:window delegate:delegate] == nil);
    ASSERT_EQ(delegate.ends, 0);
#endif
}

void run_modern_popup_tests(void) {
    RUN_TEST(test_place_below_a_rectangle);
    RUN_TEST(test_place_right_of_a_rectangle);
    RUN_TEST(test_place_at_a_point);
    RUN_TEST(test_place_of_submenus_in_submenus);
    RUN_TEST(test_popup_availability);
#ifdef HAS_POPUPS
    RUN_TEST(test_popup_leaves_the_focus_alone);
    RUN_TEST(test_popup_pixels);
    RUN_TEST(test_popup_gets_the_mouse_everywhere);
    RUN_TEST(test_popup_gets_the_keys);
    RUN_TEST(test_popup_children);
    RUN_TEST(test_popup_session_ends_from_outside);
    RUN_TEST(test_popup_session_right_after_another);
    RUN_TEST(test_popup_place_at_the_edges);
    RUN_TEST(test_popup_grows_and_unfolds);
    RUN_TEST(test_popup_opacity);
    RUN_TEST(test_popup_opacity_without_transparency);
    RUN_TEST(test_popup_opened_by_a_press_which_goes_on);
    RUN_TEST(test_popup_press_passed_on_to_the_owner);
    RUN_TEST(test_popup_press_in_the_margin_passed_on);
    RUN_TEST(test_popup_run_until_the_end);
    RUN_TEST(test_popup_text_field);
#endif
}
