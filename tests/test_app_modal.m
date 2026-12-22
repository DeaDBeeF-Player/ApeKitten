/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * -[NSApplication windows], the screen coordinates of windows, -[NSWindow center] and modal sessions
 * (-runModalForWindow:). Suite "appmodal" (--suite=appmodal), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include <dlfcn.h>
#include <stdlib.h>
#endif

@interface NSWindow (CRModalTest)
- (BOOL)_isBlockedByModal;
@end

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    for (int i = 0; i < 60; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

@interface CRModalTestView : NSView {
@public
    int keys;
}
@end

@implementation CRModalTestView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    (void)event;
    keys++;
}
@end

static NSWindow *new_window(int width, int height) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = [[CRModalTestView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    return window;
}

static NSWindow *show_window(int width, int height) {
    NSWindow *window = new_window(width, height);
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:window.contentView];
    pump();
    return window;
}

/* Runs the block from the event loop, later. With the toolkit's timers: the main dispatch queue is not re-entrant (as on
   macOS), so a block on it which starts a session would hold back those which are to run inside the session. */
#ifdef _WIN32
static NSMutableDictionary<NSNumber *, void (^)(void)> *g_timers;

static void CALLBACK timer_fired(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)time;
    KillTimer(NULL, timer);
    void (^block)(void) = g_timers[@((unsigned long long)timer)];
    [g_timers removeObjectForKey:@((unsigned long long)timer)];
    if (block) block();
}

static void after(double seconds, void (^block)(void)) {
    if (!g_timers) g_timers = [NSMutableDictionary dictionary];
    UINT_PTR timer = SetTimer(NULL, 0, (UINT)(seconds * 1000), timer_fired);
    g_timers[@((unsigned long long)timer)] = [block copy];
}
#else
static gboolean timer_fired(gpointer data) {
    void (^block)(void) = (__bridge_transfer void (^)(void))data;
    block();
    return G_SOURCE_REMOVE;
}

static void after(double seconds, void (^block)(void)) {
    g_timeout_add((guint)(seconds * 1000), timer_fired, (__bridge_retained void *)[block copy]);
}
#endif

static BOOL blocked(NSWindow *window) {
    return [window respondsToSelector:@selector(_isBlockedByModal)] && [window _isBlockedByModal];
}

/* Runs a session for the window, with the block run inside it; a session which the block did not end is aborted */
static NSInteger run_modal(NSWindow *window, void (^inside)(void)) {
    __block BOOL over = NO;
    after(0.2, inside);
    after(5.0, ^{
        if (!over) [NSApp abortModal];
    });
    NSInteger result = [NSApp runModalForWindow:window];
    over = YES;
    return result;
}

/* Whether press_key can: GTK 4 has no way to make an event, there the X server is asked to (xdotool) */
static BOOL can_press_keys(void) {
#if !defined(_WIN32) && CR_GTK == 4
    return strcmp(G_OBJECT_TYPE_NAME(gdk_display_get_default()), "GdkX11Display") == 0 &&
           system("command -v xdotool >/dev/null") == 0;
#else
    return YES;
#endif
}

/* A key press the way the system would deliver it to the window */
static void press_key(NSWindow *window) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW('A', MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, 'A', lparam);
    PostMessageW(hwnd, WM_KEYUP, 'A', lparam | (LPARAM)0xC0000000);
    pump();
#elif CR_GTK == 3
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
    for (int type = 0; type < 2; type++) {
        GdkEvent *event = gdk_event_new(type ? GDK_KEY_RELEASE : GDK_KEY_PRESS);
        event->key.window = g_object_ref(gtk_widget_get_window(top));
        event->key.keyval = GDK_KEY_a;
        event->key.send_event = TRUE;
        gdk_event_set_device(event, gdk_seat_get_keyboard(gdk_display_get_default_seat(gdk_display_get_default())));
        gdk_event_put(event);
        gdk_event_free(event);
    }
    pump();
#else
    if (!can_press_keys()) return;
    unsigned long (*xid)(GdkSurface *) =
        (unsigned long (*)(GdkSurface *))dlsym(RTLD_DEFAULT, "gdk_x11_surface_get_xid");
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
    char command[128];
    snprintf(command, sizeof(command), "xdotool windowfocus --sync %lu key a",
             xid(gtk_native_get_surface(GTK_NATIVE(top))));
    pump();
    if (system(command) != 0) fprintf(stderr, "  xdotool failed\n");
    pump();
#endif
}

/* --- The window list --- */

static BOOL listed(NSWindow *window) {
    for (NSWindow *w in NSApp.windows) {
        if (w == window) return YES;
    }
    return NO;
}

static void test_windows_are_listed_in_creation_order(void) {
    [NSApplication sharedApplication];
    NSUInteger before = NSApp.windows.count;
    NSWindow *first = new_window(100, 100), *second = new_window(100, 100);
    NSArray<NSWindow *> *windows = NSApp.windows;
    ASSERT_EQ(windows.count, before + 2);
    ASSERT_TRUE(windows[before] == first && windows[before + 1] == second);
    /* showing them in another order does not change it */
    [second makeKeyAndOrderFront:nil];
    [first makeKeyAndOrderFront:nil];
    pump();
    windows = NSApp.windows;
    ASSERT_TRUE(windows[before] == first && windows[before + 1] == second);
    [first close];
    [second close];
    pump();
}

static void test_windows_forget_released_windows(void) {
    NSUInteger before;
    __weak NSWindow *weak;
    @autoreleasepool {
        before = NSApp.windows.count;
        NSWindow *held = show_window(100, 100);
        [held close];
        pump();
        /* closed, but the program still has it */
        ASSERT_TRUE(listed(held));
        weak = held;
        held = nil;
        new_window(50, 50); /* never shown, released at once */
    }
    pump();
    ASSERT_TRUE(weak == nil);
    ASSERT_EQ(NSApp.windows.count, before);
}

/* --- Screen coordinates --- */

static BOOL screen_positions_known(void) {
#if !defined(_WIN32)
    /* a Wayland client is not told where its windows are */
    const char *display = G_OBJECT_TYPE_NAME(gdk_display_get_default());
    if (strcmp(display, "GdkWaylandDisplay") == 0) return NO;
#endif
    return YES;
}

/* Where the platform says the bottom left of the content is, Y up from the bottom of the primary monitor */
static NSPoint native_origin(NSWindow *window) {
    CGFloat primaryHeight = NSScreen.mainScreen.frame.size.height;
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client;
    GetClientRect(hwnd, &client);
    POINT p = { 0, client.bottom };
    ClientToScreen(hwnd, &p);
    double scale = window.backingScaleFactor;
    return NSMakePoint(p.x / scale, primaryHeight - p.y / scale);
#elif CR_GTK == 3
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
    int x = 0, y = 0;
    gdk_window_get_origin(gtk_widget_get_window(top), &x, &y);
    return NSMakePoint(x, primaryHeight - (y + gtk_widget_get_allocated_height(top)));
#else
    (void)primaryHeight;
    return [window convertPointToScreen:NSZeroPoint]; /* GTK 4 has no call to compare with */
#endif
}

static void test_screen_coordinates(void) {
    NSWindow *window = show_window(200, 100);
    [window center];
    pump();
    NSPoint origin = [window convertPointToScreen:NSZeroPoint];
    if (screen_positions_known()) {
        NSPoint native = native_origin(window);
        ASSERT_DOUBLE_EQ(origin.x, native.x, 1.0);
        ASSERT_DOUBLE_EQ(origin.y, native.y, 1.0);
        ASSERT_TRUE(origin.x > 0 && origin.y > 0);
    }
    NSPoint p = [window convertPointToScreen:NSMakePoint(10, 20)];
    ASSERT_DOUBLE_EQ(p.x, origin.x + 10, 0.01);
    ASSERT_DOUBLE_EQ(p.y, origin.y + 20, 0.01);
    NSPoint back = [window convertPointFromScreen:p];
    ASSERT_DOUBLE_EQ(back.x, 10, 0.01);
    ASSERT_DOUBLE_EQ(back.y, 20, 0.01);
    NSRect r = [window convertRectToScreen:NSMakeRect(5, 6, 7, 8)];
    ASSERT_DOUBLE_EQ(r.origin.x, origin.x + 5, 0.01);
    ASSERT_DOUBLE_EQ(r.origin.y, origin.y + 6, 0.01);
    ASSERT_DOUBLE_EQ(r.size.width, 7, 0.01);
    ASSERT_DOUBLE_EQ(r.size.height, 8, 0.01);
    r = [window convertRectFromScreen:r];
    ASSERT_DOUBLE_EQ(r.origin.x, 5, 0.01);
    ASSERT_DOUBLE_EQ(r.origin.y, 6, 0.01);
    [window close];
    pump();
}

/* Horizontally in the middle, vertically above it */
static BOOL is_centred(NSWindow *window) {
    NSRect screen = NSScreen.mainScreen.frame;
    NSRect r = [window convertRectToScreen:NSMakeRect(0, 0, 200, 100)];
    BOOL ok = fabs(NSMidX(r) - NSMidX(screen)) <= 10.0 && NSMidY(r) > NSMidY(screen) && NSMaxY(r) < NSMaxY(screen);
    if (!ok) {
        fprintf(stderr, "  window %.0f,%.0f in screen %.0fx%.0f\n", r.origin.x, r.origin.y, screen.size.width,
                screen.size.height);
    }
    return ok;
}

static void test_center_before_showing(void) {
    NSWindow *window = new_window(200, 100);
    [window center];
    if (screen_positions_known()) ASSERT_TRUE(is_centred(window));
    [window makeKeyAndOrderFront:nil];
    pump();
    if (screen_positions_known()) ASSERT_TRUE(is_centred(window));
    [window close];
    pump();
}

/* --- Where a new window first appears (N186) --- */

/* The middle of the content of a window on the screen, Y up */
static NSPoint content_middle(NSWindow *window, CGFloat width, CGFloat height) {
    NSRect r = [window convertRectToScreen:NSMakeRect(0, 0, width, height)];
    return NSMakePoint(NSMidX(r), NSMidY(r));
}

/* Windows which earlier tests left shown would be the one the new window is centred over */
static void close_shown_windows(void) {
    for (NSWindow *w in [NSApp.windows copy]) {
        if (w.isVisible) [w close];
    }
    pump();
}

static void test_window_first_shown_over_the_main_window(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSWindow *main = new_window(600, 400);
    [main center];
    [main makeKeyAndOrderFront:nil];
    pump();
    NSWindow *other = show_window(200, 100);
    /* (the toolkit may make a window larger than asked for: its real size is the one which is centred) */
    NSPoint m = content_middle(main, main.frame.size.width, main.frame.size.height);
    NSPoint o = content_middle(other, other.frame.size.width, other.frame.size.height);
    ASSERT_DOUBLE_EQ(o.x, m.x, 12.0);
    ASSERT_DOUBLE_EQ(o.y, m.y, 40.0);
    /* never moved afterwards: not by hiding and showing it, not by another window */
    NSPoint before = [other convertPointToScreen:NSZeroPoint];
    [other orderOut:nil];
    pump();
    NSWindow *third = show_window(100, 100);
    [other makeKeyAndOrderFront:nil];
    pump();
    NSPoint after = [other convertPointToScreen:NSZeroPoint];
    ASSERT_DOUBLE_EQ(after.x, before.x, 1.0);
    ASSERT_DOUBLE_EQ(after.y, before.y, 1.0);
    [third close];
    [other close];
    [main close];
    pump();
}

static void test_window_with_a_chosen_place_is_not_moved(void) {
    if (!screen_positions_known()) return;
    close_shown_windows();
    NSWindow *main = new_window(600, 400);
    [main center];
    [main makeKeyAndOrderFront:nil];
    pump();
    NSWindow *other = new_window(200, 100);
    [other center];
    [other makeKeyAndOrderFront:nil];
    pump();
    /* -center puts it above the middle of the screen (a third of the free room above it); over the main window it
       would have the same middle as that (which is -center'ed too, but is higher) */
    NSPoint m = content_middle(main, main.frame.size.width, main.frame.size.height);
    NSPoint o = content_middle(other, other.frame.size.width, other.frame.size.height);
    ASSERT_DOUBLE_EQ(o.x, m.x, 12.0);
    ASSERT_TRUE(fabs(o.y - m.y) > 10.0);
    NSRect screen = NSScreen.mainScreen.frame;
    CGFloat room = screen.size.height - other.frame.size.height;
    NSRect r = [other convertRectToScreen:NSMakeRect(0, 0, other.frame.size.width, other.frame.size.height)];
    ASSERT_DOUBLE_EQ(NSMaxY(screen) - NSMaxY(r), room / 3.0, 45.0); /* (a title bar may be above the content) */
    [other close];
    [main close];
    pump();
}

static void test_window_frame_autosave(void) {
    if (!screen_positions_known()) return;
    NSString *name = @"ApeKittenTestFrame";
    NSString *key = @"NSWindow Frame ApeKittenTestFrame";
    close_shown_windows();
    CGFloat screenHeight = NSScreen.mainScreen.frame.size.height;
    [[NSUserDefaults standardUserDefaults] setObject:@[ @120, @(screenHeight - 160.0), @200, @100 ] forKey:key];
    NSWindow *main = show_window(600, 400);
    NSWindow *window = new_window(200, 100);
    window.frameAutosaveName = name;
    [window makeKeyAndOrderFront:nil];
    pump();
    NSPoint origin = [window convertPointToScreen:NSZeroPoint];
    ASSERT_DOUBLE_EQ(origin.x, 120.0, 12.0);
    ASSERT_DOUBLE_EQ(origin.y + window.frame.size.height, screenHeight - 160.0, 45.0); /* (no title bar in the content) */
    /* hiding saves where it is now */
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    [window orderOut:nil];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    ASSERT_EQ(saved.count, 4);
    ASSERT_DOUBLE_EQ([saved[0] doubleValue], 120.0, 12.0);
    ASSERT_DOUBLE_EQ([saved[2] doubleValue], 200.0, 1.0);
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    [window close];
    [main close];
    pump();
}

/* --- Modal sessions --- */

static void test_run_modal_returns_the_code(void) {
    NSWindow *window = new_window(200, 100);
    __block BOOL ran = NO, wasModal = NO, wasVisible = NO;
    NSInteger result = run_modal(window, ^{
        ran = YES;
        wasModal = NSApp.modalWindow == window;
        wasVisible = window.isVisible;
        [NSApp stopModalWithCode:42];
    });
    ASSERT_TRUE(ran);
    ASSERT_TRUE(wasModal);
    ASSERT_TRUE(wasVisible);
    ASSERT_EQ(result, 42);
    ASSERT_TRUE(NSApp.modalWindow == nil);
    ASSERT_EQ(run_modal(window, ^{ [NSApp stopModal]; }), NSModalResponseStop);
    ASSERT_EQ(run_modal(window, ^{ [NSApp abortModal]; }), NSModalResponseAbort);
    [window close];
    pump();
}

static void test_stop_without_a_session_is_ignored(void) {
    NSWindow *window = new_window(200, 100);
    [NSApp stopModalWithCode:7];
    [NSApp abortModal];
    ASSERT_EQ(run_modal(window, ^{ [NSApp stopModalWithCode:8]; }), 8);
    [window close];
    pump();
}

static void test_modal_session_blocks_the_other_windows(void) {
    NSWindow *other = show_window(100, 100);
    NSWindow *window = show_window(200, 100);
    CRModalTestView *otherView = (CRModalTestView *)other.contentView;
    CRModalTestView *view = (CRModalTestView *)window.contentView;
    __block NSWindow *later, *sheet;
    __block BOOL otherBlocked, ownBlocked, laterBlocked, sheetBlocked, parentBlocked, nativeBlocked, nativeOwn;
    __block int otherKeys, ownKeys;
    run_modal(window, ^{
        later = show_window(60, 60);
        sheet = new_window(120, 60);
        [window beginSheet:sheet completionHandler:nil];
        pump();
        sheetBlocked = blocked(sheet);
        [window endSheet:sheet];
        pump();
        otherBlocked = blocked(other);
        ownBlocked = blocked(window);
        laterBlocked = blocked(later);
#ifdef _WIN32
        nativeBlocked = !IsWindowEnabled(_cr_win32_window_hwnd(other)) &&
                        !IsWindowEnabled(_cr_win32_window_hwnd(later));
        nativeOwn = IsWindowEnabled(_cr_win32_window_hwnd(window)) != 0;
        PostMessageW(_cr_win32_window_hwnd(other), WM_CLOSE, 0, 0);
        pump();
        parentBlocked = other.isVisible;
#else
        nativeBlocked = nativeOwn = YES;
        parentBlocked = YES;
#endif
        press_key(other);
        otherKeys = otherView->keys;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:view];
        pump();
        press_key(window);
        ownKeys = view->keys;
        [NSApp stopModal];
    });
    ASSERT_TRUE(otherBlocked);
    ASSERT_TRUE(!ownBlocked);
    ASSERT_TRUE(laterBlocked);
    ASSERT_TRUE(!sheetBlocked);
    ASSERT_TRUE(nativeBlocked);
    ASSERT_TRUE(nativeOwn);
    ASSERT_TRUE(parentBlocked); /* the close button of a blocked window does nothing */
    ASSERT_EQ(otherKeys, 0);
    ASSERT_EQ(ownKeys, can_press_keys() ? 1 : 0);
    /* afterwards all of them take input again */
    ASSERT_TRUE(!blocked(other) && !blocked(later) && !blocked(window));
#ifdef _WIN32
    ASSERT_TRUE(IsWindowEnabled(_cr_win32_window_hwnd(other)) && IsWindowEnabled(_cr_win32_window_hwnd(later)));
#endif
    [other makeKeyAndOrderFront:nil];
    [other makeFirstResponder:otherView];
    pump();
    press_key(other);
    ASSERT_EQ(otherView->keys, can_press_keys() ? 1 : 0);
    [later close];
    [other close];
    [window close];
    pump();
}

/* A stop which comes from the main dispatch queue ends the session too */
static void test_stop_from_the_main_queue(void) {
    NSWindow *window = new_window(200, 100);
    ASSERT_EQ(run_modal(window, ^{
                  dispatch_async(dispatch_get_main_queue(), ^{ [NSApp stopModalWithCode:9]; });
              }),
              9);
    [window close];
    pump();
}

static void test_modal_sessions_nest(void) {
    NSWindow *other = show_window(100, 100);
    NSWindow *outer = new_window(200, 100), *inner = new_window(150, 80);
    __block NSInteger innerResult = 0;
    __block BOOL outerBlockedInside, outerBlockedAfter, otherBlockedAfter;
    NSInteger outerResult = run_modal(outer, ^{
        innerResult = run_modal(inner, ^{
            outerBlockedInside = blocked(outer);
            [NSApp stopModalWithCode:2];
        });
        outerBlockedAfter = blocked(outer);
        otherBlockedAfter = blocked(other);
        [NSApp stopModalWithCode:1];
    });
    ASSERT_EQ(innerResult, 2);
    ASSERT_EQ(outerResult, 1);
    ASSERT_TRUE(outerBlockedInside);
    ASSERT_TRUE(!outerBlockedAfter);
    ASSERT_TRUE(otherBlockedAfter);
    ASSERT_TRUE(!blocked(other));
    [inner close];
    [outer close];
    [other close];
    pump();
}

void run_app_modal_tests(void) {
    printf("=== Window list, screen coordinates, modal sessions ===\n");
    @autoreleasepool {
        [NSApplication sharedApplication];
    }
    RUN_TEST(test_windows_are_listed_in_creation_order);
    RUN_TEST(test_windows_forget_released_windows);
    RUN_TEST(test_screen_coordinates);
    RUN_TEST(test_center_before_showing);
    RUN_TEST(test_window_first_shown_over_the_main_window);
    RUN_TEST(test_window_with_a_chosen_place_is_not_moved);
    RUN_TEST(test_window_frame_autosave);
    RUN_TEST(test_run_modal_returns_the_code);
    RUN_TEST(test_stop_without_a_session_is_ignored);
    RUN_TEST(test_modal_session_blocks_the_other_windows);
    RUN_TEST(test_stop_from_the_main_queue);
    RUN_TEST(test_modal_sessions_nest);
}
