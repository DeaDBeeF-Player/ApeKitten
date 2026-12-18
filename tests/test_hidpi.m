/*
 * HiDPI: the scale factor of a window (the real one of GTK), the conversions to and from backing pixels, the change
 * of the scale when a window moves to another monitor, and (in the images part of this file) images which are sharp
 * at the scale of their destination. The display of the tests has no scale, so most tests inject one
 * (-[NSWindow _setBackingScaleFactorOverride:], _CRBackingScaleOverride); two tests start a child process of this
 * program with GDK_SCALE=2 and GDK_SCALE=1 and look at what a window reports there. Suite "hidpi" (--suite=hidpi).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/_CRAppKitInternal.h"
#include <math.h>
#include <stdlib.h>

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

static NSWindow *make_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 200.0, 120.0)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    return window;
}

/* --- the child process of the GDK_SCALE tests --- */

/* Opens a window and prints what it reports: the parent runs this with GDK_SCALE=2 and GDK_SCALE=1 */
int run_hidpi_scenario(void) {
    alarm(20);
    [NSApplication sharedApplication];
    NSWindow *window = make_window();
    CGFloat before = window.backingScaleFactor;
    [window makeKeyAndOrderFront:nil];
    pump(100);
    NSView *content = window.contentView;
    NSSize backing = [content convertSizeToBacking:NSMakeSize(10.0, 20.0)];
    NSView *loose = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    NSSize looseBacking = [loose convertSizeToBacking:NSMakeSize(10.0, 20.0)];
    printf("before=%g window=%g screen=%g main=%g backing=%g,%g loose=%g,%g\n", before, window.backingScaleFactor,
           window.screen.backingScaleFactor, [NSScreen mainScreen].backingScaleFactor, backing.width, backing.height,
           looseBacking.width, looseBacking.height);
    fflush(stdout);
    return 0;
}

/* Runs the child with the GDK_SCALE and returns what it printed ("" when it failed) */
static NSString *run_child_with_gdk_scale(const char *scale) {
    char *argv[] = { "/proc/self/exe", "--hidpi-scenario", NULL };
    char **envp = g_environ_setenv(g_get_environ(), "GDK_SCALE", scale, TRUE);
    gchar *out = NULL;
    gint status = 0;
    GError *error = NULL;
    gboolean ok = g_spawn_sync(NULL, argv, envp, G_SPAWN_CHILD_INHERITS_STDIN, NULL, NULL, &out, NULL, &status, &error);
    g_strfreev(envp);
    NSString *result = @"";
    if (!ok) {
        fprintf(stderr, "  cannot start the child: %s\n", error ? error->message : "?");
        g_clear_error(&error);
    } else if (!g_spawn_check_wait_status(status, NULL)) {
        fprintf(stderr, "  the child failed (status %d)\n", status);
    } else if (out) {
        result = @(out);
    }
    g_free(out);
    return result;
}

static void test_gdk_scale_2_gives_window_and_screen_scale_2(void) {
    NSString *line = run_child_with_gdk_scale("2");
    /* the scale is known before the window is shown, the conversions use it, a view without window uses the main screen's */
    ASSERT_TRUE([line hasPrefix:@"before=2 window=2 screen=2 main=2 backing=20,40 loose=20,40"]);
}

static void test_a_window_created_with_gdk_scale_1_reports_1(void) {
    NSString *line = run_child_with_gdk_scale("1");
    ASSERT_TRUE([line hasPrefix:@"before=1 window=1 screen=1 main=1 backing=10,20 loose=10,20"]);
}

/* --- conversions with an injected scale --- */

static void test_conversions_multiply_by_the_scale_of_the_window(void) {
    NSWindow *window = make_window();
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    [window.contentView addSubview:view];
    [window _setBackingScaleFactorOverride:2.0];
    ASSERT_DOUBLE_EQ(window.backingScaleFactor, 2.0, 0.0);
    NSSize s = [view convertSizeToBacking:NSMakeSize(10.5, 20.0)];
    ASSERT_DOUBLE_EQ(s.width, 21.0, 1e-9);
    ASSERT_DOUBLE_EQ(s.height, 40.0, 1e-9);
    s = [view convertSizeFromBacking:NSMakeSize(21.0, 40.0)];
    ASSERT_DOUBLE_EQ(s.width, 10.5, 1e-9);
    ASSERT_DOUBLE_EQ(s.height, 20.0, 1e-9);
    NSPoint p = [view convertPointToBacking:NSMakePoint(3.0, 4.0)];
    ASSERT_DOUBLE_EQ(p.x, 6.0, 1e-9);
    ASSERT_DOUBLE_EQ(p.y, 8.0, 1e-9);
    p = [view convertPointFromBacking:NSMakePoint(6.0, 8.0)];
    ASSERT_DOUBLE_EQ(p.x, 3.0, 1e-9);
    ASSERT_DOUBLE_EQ(p.y, 4.0, 1e-9);
    NSRect r = [view convertRectToBacking:NSMakeRect(1.0, 2.0, 30.0, 40.0)];
    ASSERT_TRUE(NSEqualRects(r, NSMakeRect(2.0, 4.0, 60.0, 80.0)));
    r = [view convertRectFromBacking:NSMakeRect(2.0, 4.0, 60.0, 80.0)];
    ASSERT_TRUE(NSEqualRects(r, NSMakeRect(1.0, 2.0, 30.0, 40.0)));
    [window _setBackingScaleFactorOverride:3.0];
    s = [view convertSizeToBacking:NSMakeSize(10.0, 10.0)];
    ASSERT_DOUBLE_EQ(s.width, 30.0, 1e-9);
    [window _setBackingScaleFactorOverride:0.0];
}

static void test_a_view_without_a_window_uses_the_main_screen(void) {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    _CRBackingScaleOverride = 2.0;
    NSSize s = [view convertSizeToBacking:NSMakeSize(10.0, 20.0)];
    ASSERT_DOUBLE_EQ(s.width, 20.0, 1e-9);
    ASSERT_DOUBLE_EQ(s.height, 40.0, 1e-9);
    ASSERT_DOUBLE_EQ([NSScreen mainScreen].backingScaleFactor, 2.0, 0.0);
    _CRBackingScaleOverride = 0.0;
    ASSERT_DOUBLE_EQ([view convertSizeToBacking:NSMakeSize(10.0, 20.0)].width, [NSScreen mainScreen].backingScaleFactor * 10.0, 1e-9);
}

static void test_the_screen_of_a_window_has_the_scale_of_the_window(void) {
    NSWindow *window = make_window();
    ASSERT_TRUE(window.screen != nil);
    ASSERT_DOUBLE_EQ(window.screen.backingScaleFactor, window.backingScaleFactor, 0.0);
    ASSERT_TRUE(window.screen.frame.size.width > 0.0);
    [window _setBackingScaleFactorOverride:2.0];
    ASSERT_DOUBLE_EQ(window.backingScaleFactor, 2.0, 0.0);
    [window _setBackingScaleFactorOverride:0.0];
}

/* --- the change of the scale --- */

@interface HiDPIView : NSView
@property (nonatomic) int changes;
@property (nonatomic) int redraws;
@end

@implementation HiDPIView
- (void)viewDidChangeBackingProperties { self.changes++; }
- (void)setNeedsDisplay:(BOOL)flag {
    if (flag) self.redraws++;
    [super setNeedsDisplay:flag];
}
@end

@interface HiDPIDelegate : NSObject <NSWindowDelegate>
@property (nonatomic) int calls;
@end

@implementation HiDPIDelegate
- (void)windowDidChangeBackingProperties:(NSNotification *)notification {
    (void)notification;
    self.calls++;
}
@end

@interface HiDPIObserver : NSObject
@property (nonatomic) int notes;
@property (nonatomic) CGFloat oldScale;
- (void)noted:(NSNotification *)note;
@end

@implementation HiDPIObserver
- (void)noted:(NSNotification *)note {
    self.notes++;
    self.oldScale = [note.userInfo[NSBackingPropertyOldScaleFactorKey] doubleValue];
}
@end

static void test_a_change_of_scale_tells_the_delegate_the_observers_and_the_views(void) {
    NSWindow *window = make_window();
    HiDPIView *view = [[HiDPIView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    HiDPIView *inner = [[HiDPIView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [window.contentView addSubview:view];
    [view addSubview:inner];
    HiDPIDelegate *delegate = [[HiDPIDelegate alloc] init];
    window.delegate = delegate;
    HiDPIObserver *observer = [[HiDPIObserver alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:observer selector:@selector(noted:)
                                                 name:NSWindowDidChangeBackingPropertiesNotification object:window];
    CGFloat real = window.backingScaleFactor;
    CGFloat other = real == 2.0 ? 3.0 : 2.0;
    int redraws = view.redraws;

    [window _setBackingScaleFactorOverride:other];
    ASSERT_EQ(observer.notes, 1);
    ASSERT_DOUBLE_EQ(observer.oldScale, real, 0.0);
    ASSERT_EQ(delegate.calls, 1);
    ASSERT_EQ(view.changes, 1);
    ASSERT_EQ(inner.changes, 1);
    ASSERT_TRUE(view.redraws > redraws);

    /* the same scale again is no change */
    [window _setBackingScaleFactorOverride:other];
    ASSERT_EQ(observer.notes, 1);
    ASSERT_EQ(delegate.calls, 1);

    [window _setBackingScaleFactorOverride:0.0]; /* back to the real one: another change */
    ASSERT_EQ(observer.notes, 2);
    ASSERT_DOUBLE_EQ(observer.oldScale, other, 0.0);
    ASSERT_EQ(delegate.calls, 2);
    [[NSNotificationCenter defaultCenter] removeObserver:observer];
    window.delegate = nil;
}

/* GTK says the scale of the window changed ("notify::scale-factor", a window moved to another monitor): the same */
static void test_the_notify_of_gtk_reports_the_new_scale(void) {
    NSWindow *window = make_window();
    HiDPIView *view = [[HiDPIView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    [window.contentView addSubview:view];
    HiDPIObserver *observer = [[HiDPIObserver alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:observer selector:@selector(noted:)
                                                 name:NSWindowDidChangeBackingPropertiesNotification object:window];
    CGFloat real = window.backingScaleFactor;
    GtkWidget *gw = [window _gtkWindowWidget];
    ASSERT_TRUE(gw != NULL);

    g_object_notify(G_OBJECT(gw), "scale-factor"); /* nothing changed */
    ASSERT_EQ(observer.notes, 0);

    _CRBackingScaleOverride = real + 1.0; /* what the new monitor says, without a second monitor */
    g_object_notify(G_OBJECT(gw), "scale-factor");
    ASSERT_EQ(observer.notes, 1);
    ASSERT_DOUBLE_EQ(observer.oldScale, real, 0.0);
    ASSERT_DOUBLE_EQ(window.backingScaleFactor, real + 1.0, 0.0);
    ASSERT_EQ(view.changes, 1);
    _CRBackingScaleOverride = 0.0;
    [[NSNotificationCenter defaultCenter] removeObserver:observer];
}

/* --- CALayer --- */

static void test_layer_contents_scale_follows_the_window_until_set(void) {
    NSWindow *window = make_window();
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    view.wantsLayer = YES;
    [window.contentView addSubview:view];
    ASSERT_TRUE(view.layer != nil);
    [window _setBackingScaleFactorOverride:2.0];
    ASSERT_DOUBLE_EQ(view.layer.contentsScale, 2.0, 0.0);
    [window _setBackingScaleFactorOverride:3.0];
    ASSERT_DOUBLE_EQ(view.layer.contentsScale, 3.0, 0.0);
    CALayer *sub = [CALayer layer];
    [view.layer addSublayer:sub];
    ASSERT_DOUBLE_EQ(sub.contentsScale, 3.0, 0.0); /* a sublayer asks the layer tree's view */
    view.layer.contentsScale = 1.5;                  /* set by the program: stays */
    ASSERT_DOUBLE_EQ(view.layer.contentsScale, 1.5, 0.0);
    [window _setBackingScaleFactorOverride:0.0];
    CALayer *loose = [CALayer layer];
    ASSERT_DOUBLE_EQ(loose.contentsScale, 1.0, 0.0); /* no view: 1 */
}

void run_hidpi_tests(void) {
    RUN_TEST(test_conversions_multiply_by_the_scale_of_the_window);
    RUN_TEST(test_a_view_without_a_window_uses_the_main_screen);
    RUN_TEST(test_the_screen_of_a_window_has_the_scale_of_the_window);
    RUN_TEST(test_a_change_of_scale_tells_the_delegate_the_observers_and_the_views);
    RUN_TEST(test_the_notify_of_gtk_reports_the_new_scale);
    RUN_TEST(test_layer_contents_scale_follows_the_window_until_set);
    RUN_TEST(test_gdk_scale_2_gives_window_and_screen_scale_2);
    RUN_TEST(test_a_window_created_with_gdk_scale_1_reports_1);
}
