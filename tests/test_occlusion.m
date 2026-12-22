/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a window tells about being seen, and a view which animates and stops when it is not seen: the occlusion state
 * and its notification, viewDidAppear / viewDidDisappear of the controller, and the drawing of a view whose controller
 * runs a timer only while the window is shown (a visualization). Suite "occlusion" (--suite=occlusion), GTK only.
 *
 * The cases of the system are made three ways: the backend's calls are made directly (the same ones the signals of
 * the toolkit lead to), a window manager is simulated by the X server (unmapping the window, as a window manager does
 * for a window on another workspace), and a real window manager minimizes the window (skipped when none runs on the
 * display: scripts/xvfb-wm.sh starts one, make test-wm runs the suite with it).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"

#if !defined(_WIN32) && !defined(__APPLE__)
#include <dlfcn.h>
#include "../ApeKitten/AppKit/_CRWindow.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include "gtk_test_helpers.h"

#define ASSERT_FALSE(cond) ASSERT_TRUE(!(cond))

static void pump(unsigned int milliseconds) {
    gint64 end = g_get_monotonic_time() + (gint64)milliseconds * 1000;
    do {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    } while (g_get_monotonic_time() < end);
}

#include "occlusion_ticker.h"

typedef struct {
    NSWindow *window;
    CROccController *controller;
    CROccView *view;
} OccFixture;

static NSMutableArray *g_keep;

static OccFixture fixture(void) {
    if (!g_keep) g_keep = [NSMutableArray array];
    OccFixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 200)
                                           styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    f.window.releasedWhenClosed = NO;
    f.controller = [[CROccController alloc] init];
    f.view = [[CROccView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    f.controller.view = f.view;
    f.window.contentViewController = f.controller;
    [g_keep addObject:f.window];
    [g_keep addObject:f.controller];
    return f;
}

static void show(OccFixture f) {
    [f.window orderFront:nil];
    pump(400); /* (GTK 4 on X11 looks at the display four times a second, the first look settles what it sees) */
}

static void done(OccFixture f) {
    [f.window orderOut:nil];
    pump(20);
    [g_keep removeAllObjects];
}

static BOOL seen(NSWindow *window) {
    return (window.occlusionState & NSWindowOcclusionStateVisible) != 0;
}

/* How many ticks and draws happen in the time */
static void measure(OccFixture f, unsigned int milliseconds, int *ticks, int *draws) {
    int t0 = f.controller->ticks, d0 = f.view->draws;
    pump(milliseconds);
    *ticks = f.controller->ticks - t0;
    *draws = f.view->draws - d0;
}

/* --- Showing and hiding by the program --- */

static void test_occlusion_state_follows_showing_and_hiding(void) {
    OccFixture f = fixture();
    ASSERT_FALSE(seen(f.window));
    show(f);
    ASSERT_TRUE(seen(f.window));
    ASSERT_EQ(f.controller->appeared, 1);
    ASSERT_EQ(f.controller->occlusionChanges, 1);
    [f.window orderOut:nil];
    pump(100);
    ASSERT_FALSE(seen(f.window));
    ASSERT_EQ(f.controller->disappeared, 1);
    ASSERT_EQ(f.controller->occlusionChanges, 2);
    [f.window orderFront:nil];
    pump(100);
    ASSERT_TRUE(seen(f.window));
    ASSERT_EQ(f.controller->appeared, 2);
    done(f);
}

static void test_a_view_stops_ticking_and_drawing_when_its_window_is_hidden(void) {
    OccFixture f = fixture();
    show(f);
    int ticks, draws;
    measure(f, 400, &ticks, &draws);
    ASSERT_TRUE(ticks >= 10);
    ASSERT_TRUE(draws >= 5);
    [f.window orderOut:nil];
    pump(100);
    measure(f, 400, &ticks, &draws);
    ASSERT_EQ(ticks, 0);
    ASSERT_EQ(draws, 0);
    [f.window orderFront:nil];
    pump(150);
    measure(f, 400, &ticks, &draws);
    ASSERT_TRUE(ticks >= 10);
    ASSERT_TRUE(draws >= 5);
    done(f);
}

/* --- What the backend tells --- */

static void test_a_minimized_window_is_not_seen_and_its_views_disappear(void) {
    OccFixture f = fixture();
    show(f);
    _CRWindowShowStateChanged(f.window, YES);
    pump(100);
    ASSERT_TRUE(f.window.isMiniaturized);
    ASSERT_FALSE(f.window.isVisible);
    ASSERT_FALSE(seen(f.window));
    ASSERT_EQ(f.controller->disappeared, 1);
    int ticks, draws;
    measure(f, 300, &ticks, &draws);
    ASSERT_EQ(ticks, 0);
    ASSERT_EQ(draws, 0);
    _CRWindowShowStateChanged(f.window, NO);
    pump(150);
    ASSERT_FALSE(f.window.isMiniaturized);
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_TRUE(seen(f.window));
    ASSERT_EQ(f.controller->appeared, 2);
    measure(f, 300, &ticks, &draws);
    ASSERT_TRUE(ticks >= 5);
    done(f);
}

static void test_a_window_kept_off_the_screen_is_still_visible_but_not_seen(void) {
    OccFixture f = fixture();
    show(f);
    _CRWindowOnScreenChanged(f.window, NO);
    pump(100);
    /* as AppKit's window on another space: ordered in, its views stay, only the occlusion state tells */
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_FALSE(seen(f.window));
    ASSERT_EQ(f.controller->disappeared, 0);
    ASSERT_EQ(f.controller->occlusionChanges, 2);
    int ticks, draws;
    measure(f, 300, &ticks, &draws);
    ASSERT_EQ(ticks, 0);
    ASSERT_EQ(draws, 0);
    _CRWindowOnScreenChanged(f.window, NO); /* told again: nothing happens */
    pump(50);
    ASSERT_EQ(f.controller->occlusionChanges, 2);
    _CRWindowOnScreenChanged(f.window, YES);
    pump(150);
    ASSERT_TRUE(seen(f.window));
    ASSERT_EQ(f.controller->occlusionChanges, 3);
    measure(f, 300, &ticks, &draws);
    ASSERT_TRUE(ticks >= 5);
    ASSERT_TRUE(draws >= 3);
    done(f);
}

static void test_a_window_hidden_by_the_program_while_off_the_screen_comes_back_seen_when_shown(void) {
    OccFixture f = fixture();
    show(f);
    _CRWindowOnScreenChanged(f.window, NO);
    pump(50);
    [f.window orderOut:nil];
    pump(50);
    ASSERT_FALSE(seen(f.window));
    /* the toolkit maps the window again when it is shown: that is what tells it is on the screen */
    [f.window orderFront:nil];
    pump(150);
    ASSERT_TRUE(seen(f.window));
    int ticks, draws;
    measure(f, 300, &ticks, &draws);
    ASSERT_TRUE(ticks >= 5);
    done(f);
}

/* A window which is off the screen is still ordered in (AppKit: isVisible stays YES on another space); the program's
   orderOut: and close end that, also while the system keeps the window off the screen */
static void test_ordering_out_or_closing_a_window_kept_off_the_screen_makes_it_invisible(void) {
    OccFixture f = fixture();
    show(f);
    ASSERT_TRUE(f.window.isOnActiveSpace);
    _CRWindowOnScreenChanged(f.window, NO);
    pump(50);
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_FALSE(f.window.isOnActiveSpace);
    [f.window orderOut:nil];
    pump(50);
    ASSERT_FALSE(f.window.isVisible);
    ASSERT_FALSE(f.window.isOnActiveSpace);
    ASSERT_EQ(f.controller->disappeared, 1);
    [f.window orderFront:nil];
    pump(150);
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_TRUE(f.window.isOnActiveSpace);
    ASSERT_TRUE(seen(f.window));
    _CRWindowOnScreenChanged(f.window, NO);
    pump(50);
    [f.window close];
    pump(50);
    ASSERT_FALSE(f.window.isVisible);
    ASSERT_FALSE(seen(f.window));
    done(f);
}

static void test_a_minimized_window_is_not_visible_and_not_on_the_active_space(void) {
    OccFixture f = fixture();
    show(f);
    _CRWindowShowStateChanged(f.window, YES);
    pump(50);
    ASSERT_FALSE(f.window.isVisible);
    ASSERT_FALSE(f.window.isOnActiveSpace);
    _CRWindowOnScreenChanged(f.window, NO); /* (the window manager unmaps an iconified window too) */
    pump(50);
    ASSERT_FALSE(f.window.isVisible);
    _CRWindowShowStateChanged(f.window, NO);
    _CRWindowOnScreenChanged(f.window, YES);
    pump(100);
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_TRUE(f.window.isOnActiveSpace);
    done(f);
}

/* The window actions of the Window menu and of the AppKit header are declared and implemented */
static void test_the_window_menu_actions_are_declared(void) {
    OccFixture f = fixture();
    SEL actions[] = {@selector(performMiniaturize:), @selector(performZoom:), @selector(miniaturize:),
                     @selector(deminiaturize:), @selector(zoom:), @selector(toggleFullScreen:), @selector(performClose:)};
    for (size_t i = 0; i < sizeof(actions) / sizeof(actions[0]); i++) {
        ASSERT_TRUE([f.window respondsToSelector:actions[i]]);
    }
    [f.window deminiaturize:nil]; /* not minimized: nothing happens, the window is not shown by it */
    ASSERT_FALSE(f.window.isVisible);
    done(f);
}

/* --- What the toolkit tells (an X server, and a window manager) --- */

static BOOL on_x11(void) {
    GdkDisplay *display = gdk_display_get_default();
    return display && strcmp(G_OBJECT_TYPE_NAME(display), "GdkX11Display") == 0 &&
           system("command -v xdotool >/dev/null") == 0;
}

static unsigned long window_xid(NSWindow *window) {
    GtkWidget *top = _cr_window_peer_widget([window _windowPeer]);
#if CR_GTK == 3
    unsigned long (*xid)(GdkWindow *) = (unsigned long (*)(GdkWindow *))dlsym(RTLD_DEFAULT, "gdk_x11_window_get_xid");
    return xid ? xid(gtk_widget_get_window(top)) : 0;
#else
    unsigned long (*xid)(GdkSurface *) = (unsigned long (*)(GdkSurface *))dlsym(RTLD_DEFAULT, "gdk_x11_surface_get_xid");
    return xid ? xid(gtk_native_get_surface(GTK_NATIVE(top))) : 0;
#endif
}

static void xdo(const char *verb, unsigned long xid) {
    char command[128];
    snprintf(command, sizeof(command), "xdotool %s %lu", verb, xid);
    if (system(command) != 0) fprintf(stderr, "  %s failed\n", command);
}

static BOOL window_manager_runs(void);

static void test_a_window_unmapped_by_the_display_is_not_seen_until_mapped_again(void) {
    if (!on_x11()) SKIP_TEST("needs an X11 display and xdotool");
    OccFixture f = fixture();
    show(f);
    unsigned long xid = window_xid(f.window);
    ASSERT_TRUE(xid != 0);
    xdo("windowunmap", xid);
    pump(700); /* (GTK 4 on X11 asks the display four times a second) */
    ASSERT_FALSE(seen(f.window));
    ASSERT_FALSE(f.window.isOnActiveSpace);
    if (window_manager_runs()) {
        /* as AppKit's window on another space: still ordered in, and tracked as shown (N260) */
        ASSERT_TRUE(f.window.isVisible);
        ASSERT_FALSE(f.window.isMiniaturized);
        ASSERT_EQ(f.controller->disappeared, 0);
    } else {
        /* Without a window manager the toolkit takes the unmap for an iconify (nothing tells otherwise); the window
           and what the view controllers were told agree with that */
        ASSERT_EQ(f.window.isVisible, !f.window.isMiniaturized);
        ASSERT_EQ(f.controller->disappeared, f.window.isMiniaturized ? 1 : 0);
    }
    int ticks, draws;
    measure(f, 300, &ticks, &draws);
    ASSERT_EQ(ticks, 0);
    ASSERT_EQ(draws, 0);
    xdo("windowmap", xid);
    pump(700);
    ASSERT_FALSE(f.window.isMiniaturized);
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_TRUE(f.window.isOnActiveSpace);
    ASSERT_TRUE(seen(f.window));
    measure(f, 300, &ticks, &draws);
    ASSERT_TRUE(ticks >= 5);
    ASSERT_TRUE(draws >= 3);
    done(f);
}

static BOOL window_manager_runs(void) {
    if (!on_x11() || system("command -v wmctrl >/dev/null") != 0) return NO;
    return system("wmctrl -m >/dev/null 2>&1") == 0;
}

static void test_a_window_minimized_by_the_window_manager_is_not_seen_until_restored(void) {
    if (!window_manager_runs()) SKIP_TEST("no window manager on this display (scripts/xvfb-wm.sh starts one)");
    OccFixture f = fixture();
    show(f);
    for (int i = 0; i < 20 && !f.window.isVisible; i++) pump(50);
    unsigned long xid = window_xid(f.window);
    ASSERT_TRUE(xid != 0);
    [f.window performMiniaturize:nil];
    for (int i = 0; i < 60 && !f.window.isMiniaturized; i++) pump(50);
    pump(150);
    ASSERT_TRUE(f.window.isMiniaturized);
    ASSERT_FALSE(f.window.isVisible);
    ASSERT_FALSE(seen(f.window));
    ASSERT_EQ(f.controller->disappeared, 1);
    int ticks, draws;
    measure(f, 300, &ticks, &draws);
    ASSERT_EQ(ticks, 0);
    ASSERT_EQ(draws, 0);
    char command[128];
    snprintf(command, sizeof(command), "wmctrl -i -a 0x%lx", xid);
    ASSERT_EQ(system(command), 0);
    for (int i = 0; i < 60 && f.window.isMiniaturized; i++) pump(50);
    pump(250);
    ASSERT_FALSE(f.window.isMiniaturized);
    ASSERT_TRUE(f.window.isVisible);
    ASSERT_TRUE(seen(f.window));
    ASSERT_EQ(f.controller->appeared, 2);
    measure(f, 300, &ticks, &draws);
    ASSERT_TRUE(ticks >= 5);
    done(f);
}

static void test_a_window_on_another_workspace_is_not_seen_until_it_is_shown_again(void) {
    if (!window_manager_runs()) SKIP_TEST("no window manager on this display (scripts/xvfb-wm.sh starts one)");
    if (system("wmctrl -d | grep -q 'desktop 2'") != 0) SKIP_TEST("the window manager has one workspace");
    OccFixture f = fixture();
    show(f);
    for (int i = 0; i < 20 && !f.window.isVisible; i++) pump(50);
    ASSERT_EQ(system("wmctrl -s 1"), 0);
    pump(800);
    ASSERT_FALSE(seen(f.window));
    ASSERT_TRUE(f.window.isVisible);
    int ticks, draws;
    measure(f, 300, &ticks, &draws);
    ASSERT_EQ(ticks, 0);
    ASSERT_EQ(draws, 0);
    ASSERT_EQ(system("wmctrl -s 0"), 0);
    pump(800);
    ASSERT_TRUE(seen(f.window));
    measure(f, 300, &ticks, &draws);
    ASSERT_TRUE(ticks >= 5);
    done(f);
}
#endif

void run_occlusion_tests(void) {
#if !defined(_WIN32) && !defined(__APPLE__)
    [NSApplication sharedApplication];
    RUN_TEST(test_occlusion_state_follows_showing_and_hiding);
    RUN_TEST(test_a_view_stops_ticking_and_drawing_when_its_window_is_hidden);
    RUN_TEST(test_a_minimized_window_is_not_seen_and_its_views_disappear);
    RUN_TEST(test_a_window_kept_off_the_screen_is_still_visible_but_not_seen);
    RUN_TEST(test_a_window_hidden_by_the_program_while_off_the_screen_comes_back_seen_when_shown);
    RUN_TEST(test_ordering_out_or_closing_a_window_kept_off_the_screen_makes_it_invisible);
    RUN_TEST(test_a_minimized_window_is_not_visible_and_not_on_the_active_space);
    RUN_TEST(test_the_window_menu_actions_are_declared);
    RUN_TEST(test_a_window_unmapped_by_the_display_is_not_seen_until_mapped_again);
    RUN_TEST(test_a_window_minimized_by_the_window_manager_is_not_seen_until_restored);
    RUN_TEST(test_a_window_on_another_workspace_is_not_seen_until_it_is_shown_again);
#endif
}
