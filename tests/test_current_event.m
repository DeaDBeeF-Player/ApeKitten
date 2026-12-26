/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * -[NSApplication currentEvent] is the event whose handler runs (and nil outside of one), handlers nest, a context
 * menu without an event opens where the pointer or the current event is, +[NSEvent mouseLocation] and
 * -[NSWindow mouseLocationOutsideOfEventStream] follow the pointer. Suite "currentevent" (--suite=currentevent).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

static NSEvent *current_event(void) {
    return [NSApplication sharedApplication].currentEvent;
}

/* A view which says what the current event was inside each handler */
@interface CEView : NSView
@property (nonatomic, strong) NSEvent *argEvent;     /* the event the handler got */
@property (nonatomic, strong) NSEvent *seenCurrent;  /* currentEvent inside the handler */
@property (nonatomic, strong) NSEvent *afterNested;  /* currentEvent after the nested dispatch of the handler */
@property (nonatomic, strong) NSView *nestedTarget;  /* mouseDown: dispatches a press to this view, if set */
@property (nonatomic, strong) NSMenu *menuToOpen;    /* mouseDown: pops this menu up without an event, if set */
@property (nonatomic, assign) int handled;
@end

@implementation CEView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self addTrackingArea:[[NSTrackingArea alloc]
            initWithRect:NSZeroRect
                 options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways |
                         NSTrackingInVisibleRect
                   owner:self
                userInfo:nil]];
    }
    return self;
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)record:(NSEvent *)event {
    self.argEvent = event;
    self.seenCurrent = current_event();
    self.handled++;
}
- (void)mouseDown:(NSEvent *)event {
    [self record:event];
    if (self.nestedTarget) {
        _CRViewMouseDown(self.nestedTarget, 1, 1, 0, NSMakePoint(5, 5));
        self.afterNested = current_event();
    }
    if (self.menuToOpen) [NSMenu popUpContextMenu:self.menuToOpen withEvent:(NSEvent * _Nonnull)nil forView:self];
}
- (void)mouseUp:(NSEvent *)event { [self record:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:event]; }
- (void)mouseDragged:(NSEvent *)event { [self record:event]; }
- (void)mouseEntered:(NSEvent *)event { [self record:event]; }
- (void)mouseExited:(NSEvent *)event { [self record:event]; }
- (void)scrollWheel:(NSEvent *)event { [self record:event]; }
- (void)keyDown:(NSEvent *)event { [self record:event]; }
- (void)keyUp:(NSEvent *)event { [self record:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self record:event]; }
@end

static NSWindow *make_window(CEView *content, NSRect rect) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:rect
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump(20);
    return win;
}

static void test_current_event_is_nil_outside_handlers(void) {
    [NSApplication sharedApplication];
    ASSERT_TRUE(current_event() == nil);
}

static void test_current_event_is_the_event_of_each_handler(void) {
    [NSApplication sharedApplication];
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = view; /* (the tracking areas are in a window) */
    [window makeKeyAndOrderFront:nil];
    pump(20);
#if CR_GTK == 3
    /* the real pointer over the view, as an earlier test may leave it: it has entered the view already */
    _cr_gtk_test_real_move([window _gtkWindowWidget], 100, 80);
    pump(5);
#endif
    NSPoint p = NSMakePoint(20, 30);

    _CRViewMouseDown(view, 1, 1, 0, p);
    ASSERT_TRUE(view.argEvent != nil);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeLeftMouseDown);
    ASSERT_DOUBLE_EQ(view.seenCurrent.locationInWindow.x, 20, 0.01);
    ASSERT_TRUE(current_event() == nil);

    _CRViewMouseDown(view, 3, 1, 0, p);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeRightMouseDown);
    ASSERT_TRUE(current_event() == nil);

    _CRViewMouseUp(view, 1, 1, 0, p);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeLeftMouseUp);

    _CRViewMouseExited(view); /* (a view is entered only when the pointer is not in it) */
    _CRViewMouseEntered(view, p);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeMouseEntered);
    ASSERT_TRUE(view.seenCurrent.trackingArea == view.trackingAreas[0]);

    _CRViewMouseMoved(view, p);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeMouseMoved);

    _CRViewMouseDragged(view, 0, p, 1, 1);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeLeftMouseDragged);

    _CRViewMouseExited(view);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeMouseExited);

    _CRViewScroll(view, 0, 1);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeScrollWheel);

    _CRViewKeyDown(view, GDK_KEY_a, 38, 0);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeKeyDown);

    _CRViewKeyUp(view, GDK_KEY_a, 38, 0);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_EQ(view.seenCurrent.type, NSEventTypeKeyUp);

    ASSERT_TRUE(current_event() == nil);
    [window close];
}

/* A handler which dispatches another event (a tracking loop, a menu's own loop) sees its own event again after it */
static void test_current_event_nests_and_is_restored(void) {
    CEView *outer = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    CEView *inner = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    outer.nestedTarget = inner;

    _CRViewMouseDown(outer, 1, 1, 0, NSMakePoint(50, 50));
    ASSERT_TRUE(outer.seenCurrent == outer.argEvent);
    ASSERT_TRUE(inner.seenCurrent == inner.argEvent);
    ASSERT_TRUE(inner.argEvent != outer.argEvent);
    ASSERT_TRUE(outer.afterNested == outer.argEvent);
    ASSERT_TRUE(current_event() == nil);
}

/* The window's key handling (monitors, key equivalents) runs with the key as the current event */
static void test_current_event_is_the_key_in_window_key_handling(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 200, 100));
    __block NSEvent *seen = nil, *during = nil;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        seen = e;
        during = current_event();
        return e;
    }];
    _CRWindowKeyPressed(win, NULL, GDK_KEY_a, 38, 0);
    [NSEvent removeMonitor:monitor];
    ASSERT_TRUE(seen != nil);
    ASSERT_TRUE(during == seen);
    ASSERT_TRUE(current_event() == nil);
    [win close];
    pump(5);
}

/* The window's sendEvent: for a press */
@interface CEWindow : NSWindow
@property (nonatomic, strong) NSEvent *argEvent;
@property (nonatomic, strong) NSEvent *seenCurrent;
@end
@implementation CEWindow
- (void)sendEvent:(NSEvent *)event {
    self.argEvent = event;
    self.seenCurrent = current_event();
    [super sendEvent:event];
}
@end

static void test_current_event_is_the_event_in_send_event(void) {
    [NSApplication sharedApplication];
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    CEWindow *win = [[CEWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = view;
    [win makeKeyAndOrderFront:nil];
    pump(20);
    _CRWindowSendMouseDown(win, 1, 1, 0, NSMakePoint(10, 10));
    ASSERT_TRUE(win.argEvent != nil);
    ASSERT_TRUE(win.seenCurrent == win.argEvent);
    ASSERT_TRUE(current_event() == nil);
    [win close];
    pump(5);
}

/* Through the real input path of the backend (the GTK 3 router of the toplevel, the GTK 4 controllers of the view) */
static void backend_click(NSWindow *win, NSView *view, double vx, double vy, guint button) {
#if CR_GTK == 3
    GtkWidget *top = [win _gtkWindowWidget];
    int tx = 0, ty = 0;
    gtk_widget_translate_coordinates([view _gtkWidget], top, (int)vx, (int)vy, &tx, &ty);
    _cr_gtk_test_press(top, tx, ty, button, 1, 0);
    _cr_gtk_test_release(top, tx, ty, button, 0);
#else
    (void)win;
    _cr_gtk_test_press([view _gtkWidget], vx, vy, button, 1, 0);
    _cr_gtk_test_release([view _gtkWidget], vx, vy, button, 0);
#endif
}

static void test_current_event_through_the_input_of_the_backend(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 300, 200));

    backend_click(win, view, 60, 40, GDK_BUTTON_PRIMARY);
    ASSERT_TRUE(view.argEvent != nil);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_TRUE(current_event() == nil);

    NSEvent *clicked = view.argEvent;
#if CR_GTK == 3
    GtkWidget *top = [win _gtkWindowWidget];
    int tx = 0, ty = 0;
    gtk_widget_translate_coordinates([view _gtkWidget], top, 70, 50, &tx, &ty);
    _cr_gtk_test_motion(top, tx, ty, 0);
#else
    _cr_gtk_test_motion([view _gtkWidget], 70, 50, 0);
#endif
    ASSERT_TRUE(view.argEvent != clicked);
    ASSERT_EQ(view.argEvent.type, NSEventTypeMouseMoved);
    ASSERT_TRUE(view.seenCurrent == view.argEvent);
    ASSERT_TRUE(current_event() == nil);
    [win close];
    pump(5);
}

/* --- A context menu without an event --- */

typedef struct {
    GtkWidget *view;
    GtkWidget *toplevel;
    gboolean found;
    double x, y;    /* where the menu opened: in the coordinates of the view's widget (GTK 4: what the popover points
                       to; GTK 3: the position of the menu on the screen, moved back into the view's space) */
} MenuProbe;

static gboolean probe_menu(gpointer user_data) {
    MenuProbe *probe = user_data;
    GtkWidget *menu = _cr_gtk_test_find(probe->view, _CR_TEST_CONTEXT_MENU);
    if (!menu || !_cr_gtk_test_mapped(menu)) return G_SOURCE_CONTINUE;
#if CR_GTK == 3
    GtkWidget *menuTop = gtk_widget_get_toplevel(menu);
    int mx = 0, my = 0;
    gtk_window_get_position(GTK_WINDOW(menuTop), &mx, &my);
    int ox = 0, oy = 0;
    gdk_window_get_origin(gtk_widget_get_window(probe->toplevel), &ox, &oy);
    int vx = 0, vy = 0;
    gtk_widget_translate_coordinates(probe->view, probe->toplevel, 0, 0, &vx, &vy);
    probe->x = mx - ox - vx;
    probe->y = my - oy - vy;
    probe->found = TRUE;
#else
    GdkRectangle rect;
    probe->found = _cr_gtk_test_popover_pointing_to(menu, &rect);
    probe->x = rect.x;
    probe->y = rect.y;
#endif
    _cr_gtk_test_popover_popdown(menu);
    return G_SOURCE_REMOVE;
}

static NSMenu *one_item_menu(void) {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Item" action:@selector(copy:) keyEquivalent:@""];
    return menu;
}

/* The menu of a handler which pops one up with no event opens at the event being handled (as AppKit does), not under
   the view */
static void test_context_menu_without_event_opens_at_the_current_event(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 400, 300));
    view.menuToOpen = one_item_menu();

    MenuProbe probe = { [view _gtkWidget], [win _gtkWindowWidget], FALSE, 0, 0 };
    g_timeout_add(30, probe_menu, &probe);
    double h = _cr_gtk_height([view _gtkWidget]);
    _CRViewMouseDown(view, 1, 1, 0, NSMakePoint(120, 100)); /* window coordinates, Y up */
    pump(10);

    ASSERT_TRUE(probe.found);
    ASSERT_DOUBLE_EQ(probe.x, 120, 6);
    ASSERT_DOUBLE_EQ(probe.y, h - 100, 6);
    [win close];
    pump(5);
}

#if CR_GTK == 4
/* GTK 4 does not tell where the pointer is on the screen: +mouseLocation is where the last event of a view was, on the
   screen, so the window of the event gets its own point back from it (a view which looks whether the pointer is over a
   part of it) */
static void test_mouse_location_is_the_last_event_on_the_screen(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 300, 200));
    CEView *otherView = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *other = make_window(otherView, NSMakeRect(0, 0, 300, 200));
    [win setFrameOrigin:NSMakePoint(210, 170)];
    [other setFrameOrigin:NSMakePoint(420, 330)];
    pump(40);
    NSPoint origin = [win convertPointToScreen:NSZeroPoint];
    ASSERT_DOUBLE_EQ(origin.x, 210, 2);
    ASSERT_DOUBLE_EQ(origin.y, 170, 2);

#define ASSERT_POINTER_AT(window, px, py) do {                                             \
        NSPoint at = [(window) convertPointFromScreen:[NSEvent mouseLocation]];            \
        ASSERT_DOUBLE_EQ(at.x, (px), 0.01);                                                \
        ASSERT_DOUBLE_EQ(at.y, (py), 0.01);                                                \
    } while (0)
    _CRViewMouseEntered(view, NSMakePoint(20, 30));
    ASSERT_POINTER_AT(win, 20, 30);
    _CRViewMouseMoved(view, NSMakePoint(25, 35));
    ASSERT_POINTER_AT(win, 25, 35);
    _CRViewMouseDown(otherView, 1, 1, 0, NSMakePoint(40, 50)); /* (no motion over that window before) */
    ASSERT_POINTER_AT(other, 40, 50);
    _CRViewMouseDragged(otherView, 0, NSMakePoint(-15, 60), -55, 10);
    ASSERT_POINTER_AT(other, -15, 60);
    _CRViewMouseUp(otherView, 1, 1, 0, NSMakePoint(-15, 60));
    ASSERT_POINTER_AT(other, -15, 60);
#undef ASSERT_POINTER_AT

    _CRViewMouseMoved(view, NSMakePoint(25, 35));
    _CRWindowPointerLeft(win);
    ASSERT_TRUE(!NSPointInRect([NSEvent mouseLocation], NSMakeRect(-10000, -10000, 20000, 20000)));
    [other close];
    [win close];
    pump(5);
}
#endif

#if CR_GTK == 3
/* --- The pointer (GTK 3: the pointer of the X server can be moved) --- */

static void warp_pointer(GtkWidget *toplevel, int x, int y) {
    GdkDisplay *display = gtk_widget_get_display(toplevel);
    GdkDevice *pointer = gdk_seat_get_pointer(gdk_display_get_default_seat(display));
    gdk_device_warp(pointer, gtk_widget_get_screen(toplevel), x, y);
    gdk_display_sync(display);
    pump(5);
}

static void test_mouse_location_is_the_pointer_on_the_screen(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 300, 200));
    GtkWidget *top = [win _gtkWindowWidget];
    GdkRectangle geo;
    ASSERT_TRUE(_cr_gtk_monitor_geometry(0, &geo, NULL));

    warp_pointer(top, 400, 250);
    NSPoint p = [NSEvent mouseLocation];
    ASSERT_DOUBLE_EQ(p.x, 400, 0.5);
    ASSERT_DOUBLE_EQ(p.y, geo.y + geo.height - 250, 0.5);

    warp_pointer(top, 10, 700);
    p = [NSEvent mouseLocation];
    ASSERT_DOUBLE_EQ(p.x, 10, 0.5);
    ASSERT_DOUBLE_EQ(p.y, geo.y + geo.height - 700, 0.5);
    [win close];
    pump(5);
}

static void test_window_mouse_location_follows_the_pointer(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 300, 200));
    GtkWidget *top = [win _gtkWindowWidget];
    GtkWidget *root = [view _gtkWidget];
    int ox = 0, oy = 0, rx = 0, ry = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &ox, &oy);
    gtk_widget_translate_coordinates(root, top, 0, 0, &rx, &ry);

    warp_pointer(top, ox + rx + 70, oy + ry + 40);
    NSPoint p = [win mouseLocationOutsideOfEventStream];
    ASSERT_DOUBLE_EQ(p.x, 70, 1);
    ASSERT_DOUBLE_EQ(p.y, _cr_gtk_height(root) - 40, 1);
    [win close];
    pump(5);
}

/* Outside of any event handler a menu opens at the pointer, if it is over the window */
static void test_context_menu_without_event_opens_at_the_pointer(void) {
    CEView *view = [[CEView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSWindow *win = make_window(view, NSMakeRect(0, 0, 400, 300));
    GtkWidget *top = [win _gtkWindowWidget];
    int ox = 0, oy = 0, rx = 0, ry = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &ox, &oy);
    gtk_widget_translate_coordinates([view _gtkWidget], top, 0, 0, &rx, &ry);
    warp_pointer(top, ox + rx + 150, oy + ry + 90);

    MenuProbe probe = { [view _gtkWidget], top, FALSE, 0, 0 };
    g_timeout_add(30, probe_menu, &probe);
    ASSERT_TRUE(current_event() == nil);
    [NSMenu popUpContextMenu:one_item_menu() withEvent:(NSEvent * _Nonnull)nil forView:view];
    pump(10);

    ASSERT_TRUE(probe.found);
    ASSERT_DOUBLE_EQ(probe.x, 150, 6);
    ASSERT_DOUBLE_EQ(probe.y, 90, 6);
    [win close];
    pump(5);
}
#endif

void run_current_event_tests(void) {
    RUN_TEST(test_current_event_is_nil_outside_handlers);
    RUN_TEST(test_current_event_is_the_event_of_each_handler);
    RUN_TEST(test_current_event_nests_and_is_restored);
    RUN_TEST(test_current_event_is_the_key_in_window_key_handling);
    RUN_TEST(test_current_event_is_the_event_in_send_event);
    RUN_TEST(test_current_event_through_the_input_of_the_backend);
    RUN_TEST(test_context_menu_without_event_opens_at_the_current_event);
#if CR_GTK == 4
    RUN_TEST(test_mouse_location_is_the_last_event_on_the_screen);
#endif
#if CR_GTK == 3
    RUN_TEST(test_mouse_location_is_the_pointer_on_the_screen);
    RUN_TEST(test_window_mouse_location_follows_the_pointer);
    RUN_TEST(test_context_menu_without_event_opens_at_the_pointer);
#endif
}
