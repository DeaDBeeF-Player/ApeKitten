/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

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
#import "pdficon_test_dir.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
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
    NSSize text = [@"The quick brown fox, Title / Track Artist" sizeWithAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:13.0] }];
    printf("before=%g window=%g screen=%g main=%g backing=%g,%g loose=%g,%g text=%g,%g\n", before, window.backingScaleFactor,
           window.screen.backingScaleFactor, [NSScreen mainScreen].backingScaleFactor, backing.width, backing.height,
           looseBacking.width, looseBacking.height, text.width, text.height);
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

/* a string measures the same in points on a screen with scale 2 as with scale 1 */
static void test_text_measures_the_same_under_gdk_scale_2_and_1(void) {
    NSString *two = run_child_with_gdk_scale("2");
    NSString *one = run_child_with_gdk_scale("1");
    NSRange r2 = [two rangeOfString:@"text="], r1 = [one rangeOfString:@"text="];
    ASSERT_TRUE(r2.location != NSNotFound && r1.location != NSNotFound);
    NSString *t2 = [two substringFromIndex:r2.location], *t1 = [one substringFromIndex:r1.location];
    ASSERT_TRUE([t2 isEqualToString:t1]);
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
    ASSERT_EQ(view.changes, 1); /* (each came into the window) */
    ASSERT_EQ(inner.changes, 1);
    view.changes = inner.changes = 0;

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
    view.changes = 0; /* (it was told when it came into the window) */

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

/* The pixels across the bitmap of a 16 point picture drawn by a handler, which has the scale of the main screen */
static int pixels_across(NSImage *image) {
    return cairo_image_surface_get_width((cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil]);
}

/* The scale of the main screen is kept, so a bitmap does not ask the display each time, until GTK tells of a change of a
   monitor or the key window is on another one. _CRMonitorScaleForTest: what the monitors say, without a signal. */
static void test_the_scale_for_bitmaps_is_kept_until_a_monitor_changes(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSRectFill(rect);
        return YES;
    }];
    NSWindow *window = make_window();
    [window makeKeyAndOrderFront:nil];
    pump(60);
    GdkDisplay *display = gdk_display_get_default();
    _CRMonitorScaleForTest = 1.0;
    _CRScreensChanged();
    ASSERT_EQ(pixels_across(image), 16);
#if CR_GTK == 3
    GdkMonitor *monitor = gdk_display_get_monitor(display, 0);
#else
    GListModel *monitors = gdk_display_get_monitors(display);
    GdkMonitor *monitor = GDK_MONITOR(g_list_model_get_item(monitors, 0));
#endif
    if (_crb_screens_watch()) { /* (GTK 3 on Wayland: asked each time) */
        _CRMonitorScaleForTest = 2.0;
        ASSERT_EQ(pixels_across(image), 16); /* nobody told of it: the display is not asked */
        ASSERT_DOUBLE_EQ(_CRMainScreenScale(), 1.0, 0.0);
    }

    /* a monitor gets another scale */
    _CRMonitorScaleForTest = 2.0;
    g_object_notify(G_OBJECT(monitor), "scale-factor");
    ASSERT_EQ(pixels_across(image), 32);

    /* a monitor comes, and goes */
    _CRMonitorScaleForTest = 3.0;
#if CR_GTK == 3
    g_signal_emit_by_name(display, "monitor-added", monitor);
#else
    g_list_model_items_changed(monitors, 0, 0, 1);
#endif
    ASSERT_EQ(pixels_across(image), 48);
    _CRMonitorScaleForTest = 1.0;
#if CR_GTK == 3
    g_signal_emit_by_name(display, "monitor-removed", monitor);
#else
    g_list_model_items_changed(monitors, 0, 1, 0);
#endif
    ASSERT_EQ(pixels_across(image), 16);

    /* the window moves to a monitor with another scale */
    _CRMonitorScaleForTest = 2.0;
    g_object_notify(G_OBJECT([window _gtkWindowWidget]), "scale-factor");
    ASSERT_EQ(pixels_across(image), 32);
#if CR_GTK == 4
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE([window _gtkWindowWidget]));
    _CRMonitorScaleForTest = 3.0;
    g_signal_emit_by_name(surface, "enter-monitor", monitor);
    ASSERT_EQ(pixels_across(image), 48);
    _CRMonitorScaleForTest = 1.0;
    g_signal_emit_by_name(surface, "leave-monitor", monitor);
    ASSERT_EQ(pixels_across(image), 16);
    g_object_unref(monitor);
#endif

    /* the key window is another one, or there is none, and it is on another monitor */
    _CRMonitorScaleForTest = 3.0;
    [window close];
    NSWindow *other = make_window();
    [other makeKeyAndOrderFront:nil];
    pump(60);
    ASSERT_EQ(pixels_across(image), 48);

    _CRMonitorScaleForTest = 0.0;
    _CRScreensChanged();
    ASSERT_DOUBLE_EQ(_CRMainScreenScale(), [NSScreen mainScreen].backingScaleFactor, 0.0);
    [other close];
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

/* --- images drawn by a handler or with lockFocus are sharp at the scale of their destination (HIDPI.1) --- */

extern void _CRImageViewDrawForTest(NSImageView *view, cairo_t *cr, int viewW, int viewH);
extern void _CRImageCacheGetHandlerStats(unsigned *renders, unsigned *hits, unsigned *entries);
extern void _CRImageCacheReset(void);

#define RED 0xFFFF0000u

static uint32_t surf_px(cairo_surface_t *s, int x, int y) {
    cairo_surface_flush(s);
    int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
    if (x < 0 || y < 0 || x >= w || y >= h) return 0xDEADBEEFu;
    return ((const uint32_t *)(cairo_image_surface_get_data(s) + (size_t)y * cairo_image_surface_get_stride(s)))[x];
}

static cairo_surface_t *image_bitmap(NSImage *image) {
    return (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
}

/* A picture 16 points wide with a vertical red bar of 1 point at x = 8 */
static NSImage *bar_image(int *calls) {
    return [NSImage imageWithSize:NSMakeSize(16, 16)
                          flipped:NO
                   drawingHandler:^BOOL(NSRect rect) {
        if (calls) (*calls)++;
        [[NSColor redColor] setFill];
        NSRectFill(NSMakeRect(8, 0, 1, rect.size.height));
        return YES;
    }];
}

static void test_a_handler_image_has_the_pixels_of_the_screen_scale(void) {
    _CRImageCacheReset();
    for (int s = 1; s <= 3; s++) {
        _CRBackingScaleOverride = s;
        int calls = 0;
        NSImage *img = bar_image(&calls);
        ASSERT_EQ(calls, 0); /* drawn when a bitmap is wanted */
        cairo_surface_t *bitmap = image_bitmap(img);
        ASSERT_TRUE(bitmap != NULL);
        ASSERT_EQ(cairo_image_surface_get_width(bitmap), 16 * s);
        ASSERT_EQ(cairo_image_surface_get_height(bitmap), 16 * s);
        ASSERT_DOUBLE_EQ(img.size.width, 16.0, 0.0); /* the size stays in points */
        ASSERT_DOUBLE_EQ(img.size.height, 16.0, 0.0);
        /* the bar is one point wide: s pixels, sharp edges */
        ASSERT_EQ(surf_px(bitmap, 8 * s - 1, 3), 0);
        ASSERT_EQ(surf_px(bitmap, 8 * s, 3), RED);
        ASSERT_EQ(surf_px(bitmap, 9 * s - 1, 3), RED);
        ASSERT_EQ(surf_px(bitmap, 9 * s, 3), 0);
        ASSERT_EQ(calls, 1);
        (void)image_bitmap(img);
        ASSERT_EQ(calls, 1); /* the bitmap is cached */
    }
    _CRBackingScaleOverride = 0.0;
}

static void test_a_handler_image_keeps_its_orientation_at_2x(void) {
    _CRBackingScaleOverride = 2.0;
    for (int flipped = 0; flipped < 2; flipped++) {
        NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 16)
                                      flipped:flipped
                               drawingHandler:^BOOL(NSRect rect) {
            (void)rect;
            [[NSColor redColor] setFill];
            NSRectFill(NSMakeRect(0, 0, 8, 8));
            return YES;
        }];
        cairo_surface_t *bitmap = image_bitmap(img);
        ASSERT_EQ(cairo_image_surface_get_width(bitmap), 32);
        int redTop = flipped ? 0 : 16;
        ASSERT_EQ(surf_px(bitmap, 2, redTop + 2), RED);
        ASSERT_EQ(surf_px(bitmap, 14, redTop + 14), RED);
        ASSERT_EQ(surf_px(bitmap, 18, redTop + 2), 0);
        ASSERT_EQ(surf_px(bitmap, 2, 16 - redTop + 2), 0);
    }
    _CRBackingScaleOverride = 0.0;
}

/* Drawn into a context of a 2x target (device scale 2), the image is drawn again at the 32 pixels of its 16 points:
   crisp edges, not 16 pixels stretched */
static void test_a_handler_image_is_drawn_again_at_the_scale_of_the_target(void) {
    _CRImageCacheReset();
    NSImage *img = bar_image(NULL);
    for (int scale = 1; scale <= 2; scale++) {
        cairo_surface_t *target = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 32 * scale, 32 * scale);
        cairo_surface_set_device_scale(target, scale, scale);
        cairo_t *cr = cairo_create(target);
        _CRGraphicsContextPush(cr, 32, YES);
        [img drawInRect:NSMakeRect(0, 0, 16, 16)];
        _CRGraphicsContextPop();
        cairo_destroy(cr);
        ASSERT_EQ(surf_px(target, 8 * scale - 1, 5), 0);
        ASSERT_EQ(surf_px(target, 8 * scale, 5), RED);
        ASSERT_EQ(surf_px(target, 9 * scale - 1, 5), RED);
        ASSERT_EQ(surf_px(target, 9 * scale, 5), 0);
        cairo_surface_destroy(target);
    }
    unsigned renders = 0, hits = 0, entries = 0;
    _CRImageCacheGetHandlerStats(&renders, &hits, &entries);
    ASSERT_EQ(renders, 2); /* 16 pixels for the 1x target, 32 for the 2x one */
    ASSERT_EQ(entries, 2);
}

static void test_the_bitmaps_of_a_handler_image_leave_the_cache_with_the_image(void) {
    _CRImageCacheReset();
    @autoreleasepool {
        NSImage *img = bar_image(NULL);
        (void)image_bitmap(img);
        _CRBackingScaleOverride = 2.0;
        (void)image_bitmap(img);
        _CRBackingScaleOverride = 0.0;
        unsigned entries = 0;
        _CRImageCacheGetHandlerStats(NULL, NULL, &entries);
        ASSERT_EQ(entries, 2); /* 16 and 32 pixels */
    }
    unsigned entries = 99;
    _CRImageCacheGetHandlerStats(NULL, NULL, &entries);
    ASSERT_EQ(entries, 0);
}

static void test_a_lock_focus_image_is_drawn_at_the_screen_scale_and_keeps_its_size(void) {
    for (int s = 1; s <= 2; s++) {
        _CRBackingScaleOverride = s;
        NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
        [img lockFocus];
        [[NSColor redColor] setFill];
        NSRectFill(NSMakeRect(8, 0, 1, 16));
        [img unlockFocus];
        cairo_surface_t *bitmap = image_bitmap(img);
        ASSERT_TRUE(bitmap != NULL);
        ASSERT_EQ(cairo_image_surface_get_width(bitmap), 16 * s);
        ASSERT_EQ(cairo_image_surface_get_height(bitmap), 16 * s);
        ASSERT_DOUBLE_EQ(img.size.width, 16.0, 0.0);
        ASSERT_EQ(surf_px(bitmap, 8 * s - 1, 3), 0);
        ASSERT_EQ(surf_px(bitmap, 8 * s, 3), RED);
        ASSERT_EQ(surf_px(bitmap, 9 * s - 1, 3), RED);
        ASSERT_EQ(surf_px(bitmap, 9 * s, 3), 0);
    }
    _CRBackingScaleOverride = 0.0;
}

/* --- NSImageView lays the image out by its size in points (HIDPI.3) --- */

/* A PNG of pixels x pixels, all red and opaque, as an NSImage whose size is `points` */
static NSImage *png_image(int pixels, double points) {
    GdkPixbuf *pb = gdk_pixbuf_new(GDK_COLORSPACE_RGB, TRUE, 8, pixels, pixels);
    gdk_pixbuf_fill(pb, 0xff0000ff);
    gchar *buffer = NULL;
    gsize length = 0;
    gdk_pixbuf_save_to_buffer(pb, &buffer, &length, "png", NULL, NULL);
    g_object_unref(pb);
    NSData *data = [NSData dataWithBytes:buffer length:length];
    g_free(buffer);
    NSImage *img = [[NSImage alloc] initWithData:data];
    if (img) img.size = NSMakeSize(points, points);
    return img;
}

static cairo_surface_t *render_view(NSImageView *view, int w, int h) {
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t *cr = cairo_create(s);
    _CRImageViewDrawForTest(view, cr, w, h);
    cairo_destroy(cr);
    cairo_surface_flush(s);
    return s;
}

/* The box of the pixels which are not fully transparent: x0, y0, x1, y1 (inclusive), or x0 > x1 when there are none */
static void opaque_box(cairo_surface_t *s, int *x0, int *y0, int *x1, int *y1) {
    int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
    *x0 = w; *y0 = h; *x1 = -1; *y1 = -1;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            if (surf_px(s, x, y) >> 24) {
                if (x < *x0) *x0 = x;
                if (x > *x1) *x1 = x;
                if (y < *y0) *y0 = y;
                if (y > *y1) *y1 = y;
            }
        }
    }
}

static BOOL image_view_box(NSImage *img, NSImageScaling mode, int w, int h, int box[4]) {
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    view.image = img;
    view.imageScaling = mode;
    cairo_surface_t *s = render_view(view, w, h);
    opaque_box(s, &box[0], &box[1], &box[2], &box[3]);
    cairo_surface_destroy(s);
    return box[0] <= box[2];
}

static void test_image_view_uses_the_size_in_points_of_an_at_2x_picture(void) {
    NSImage *img = png_image(32, 16); /* 32 pixels which are 16 points */
    ASSERT_TRUE(img != nil);
    int b[4];
    /* none: 16 points in the middle of 64 (it was 32 pixels: 16..47) */
    ASSERT_TRUE(image_view_box(img, NSImageScaleNone, 64, 64, b));
    ASSERT_EQ(b[0], 24); ASSERT_EQ(b[1], 24); ASSERT_EQ(b[2], 39); ASSERT_EQ(b[3], 39);
    /* proportionally down never makes it bigger */
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyDown, 64, 64, b));
    ASSERT_EQ(b[0], 24); ASSERT_EQ(b[2], 39);
    /* proportionally up or down fills the view */
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyUpOrDown, 64, 64, b));
    ASSERT_EQ(b[0], 0); ASSERT_EQ(b[1], 0); ASSERT_EQ(b[2], 63); ASSERT_EQ(b[3], 63);
    /* ... keeping the proportions: a 40 x 20 view gets 20 x 20 in the middle */
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyUpOrDown, 40, 20, b));
    ASSERT_EQ(b[0], 10); ASSERT_EQ(b[1], 0); ASSERT_EQ(b[2], 29); ASSERT_EQ(b[3], 19);
    /* down in a smaller view: the same */
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyDown, 8, 8, b));
    ASSERT_EQ(b[0], 0); ASSERT_EQ(b[2], 7);
    /* the axes independently: the whole view */
    ASSERT_TRUE(image_view_box(img, NSImageScaleAxesIndependently, 64, 30, b));
    ASSERT_EQ(b[0], 0); ASSERT_EQ(b[1], 0); ASSERT_EQ(b[2], 63); ASSERT_EQ(b[3], 29);
}

static void test_image_view_draws_a_plain_picture_at_its_pixels(void) {
    NSImage *img = png_image(16, 16);
    ASSERT_TRUE(img != nil);
    int b[4];
    ASSERT_TRUE(image_view_box(img, NSImageScaleNone, 64, 64, b));
    ASSERT_EQ(b[0], 24); ASSERT_EQ(b[2], 39);
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyUpOrDown, 64, 64, b));
    ASSERT_EQ(b[0], 0); ASSERT_EQ(b[2], 63);
}

/* A picture drawn by a handler: its points too, and sharp when the view is bigger */
static void test_image_view_draws_a_handler_image_at_the_pixels_of_the_view(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 16)
                                  flipped:NO
                           drawingHandler:^BOOL(NSRect rect) {
        [[NSColor redColor] setFill];
        NSRectFill(rect);
        return YES;
    }];
    int b[4];
    ASSERT_TRUE(image_view_box(img, NSImageScaleNone, 64, 64, b));
    ASSERT_EQ(b[0], 24); ASSERT_EQ(b[2], 39);
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyUpOrDown, 64, 40, b));
    ASSERT_EQ(b[0], 12); ASSERT_EQ(b[2], 51); ASSERT_EQ(b[1], 0); ASSERT_EQ(b[3], 39);
    /* big and sharp: the handler drew the 40 points, no blur at the edge */
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 64, 40)];
    view.image = img;
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    cairo_surface_t *s = render_view(view, 64, 40);
    ASSERT_EQ(surf_px(s, 12, 20), RED);
    ASSERT_EQ(surf_px(s, 11, 20), 0);
    ASSERT_EQ(surf_px(s, 51, 20), RED);
    ASSERT_EQ(surf_px(s, 52, 20), 0);
    cairo_surface_destroy(s);
}

/* A test PDF image (from the directory PDFICON_IMAGES_DIR, or tests/data/pdficon/icons), found as in test_nsimage_pdf.m */
static NSString *pdf_icon_path(void) {
    const char *dir = pdficon_test_images_dir();
    return dir ? [NSString stringWithFormat:@"%s/btnplayTemplate.pdf", dir] : nil;
}

static void test_image_view_lays_out_a_pdf_image_by_its_size_in_points(void) {
    NSString *path = pdf_icon_path();
    ASSERT_ICON_DIR(path);
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
    ASSERT_TRUE(img != nil);
    int w = (int)img.size.width, h = (int)img.size.height;
    ASSERT_TRUE(w > 0 && h > 0 && w < 100 && h < 100);
    int b[4];
    ASSERT_TRUE(image_view_box(img, NSImageScaleNone, 300, 300, b));
    ASSERT_TRUE(b[0] >= (300 - w) / 2 - 1 && b[2] <= (300 + w) / 2);
    ASSERT_TRUE(b[1] >= (300 - h) / 2 - 1 && b[3] <= (300 + h) / 2);
    ASSERT_TRUE(image_view_box(img, NSImageScaleProportionallyUpOrDown, 300, 300, b));
    ASSERT_TRUE(b[2] - b[0] > w); /* the glyph grew with the view: it is wider than the whole page was */
    ASSERT_TRUE(image_view_box(img, NSImageScaleAxesIndependently, 300, 120, b));
    ASSERT_TRUE(b[3] <= 119 && b[2] <= 299 && b[2] - b[0] > w);
}

#if CR_GTK == 3
/* --- the drag icon (gtk3/CRDnd.m) --- */

/* a w x h image, red in the left half */
static cairo_surface_t *half_red_image(int w, int h) {
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t *cr = cairo_create(s);
    cairo_set_source_rgb(cr, 1, 0, 0);
    cairo_rectangle(cr, 0, 0, w / 2, h);
    cairo_fill(cr);
    cairo_destroy(cr);
    cairo_surface_flush(s);
    return s;
}

static void test_the_drag_icon_of_a_1x_image_at_scale_1_is_the_image(void) {
    cairo_surface_t *img = half_red_image(16, 8);
    cairo_surface_t *copy = _cr_dnd_icon_copy(img, 4, 2, 16, 8, 1.0);
    ASSERT_EQ(cairo_image_surface_get_width(copy), 16);
    ASSERT_EQ(cairo_image_surface_get_height(copy), 8);
    double sx = 0, sy = 0, ox = 0, oy = 0;
    cairo_surface_get_device_scale(copy, &sx, &sy);
    cairo_surface_get_device_offset(copy, &ox, &oy);
    ASSERT_DOUBLE_EQ(sx, 1.0, 0.0);
    ASSERT_DOUBLE_EQ(ox, -4.0, 1e-9);
    ASSERT_DOUBLE_EQ(oy, -2.0, 1e-9);
    ASSERT_EQ(surf_px(copy, 7, 3), RED);
    ASSERT_EQ(surf_px(copy, 8, 3), 0);
    cairo_surface_destroy(copy);
    cairo_surface_destroy(img);
}

static void test_the_drag_icon_of_a_1x_image_at_scale_2_has_the_pixels_and_the_device_scale_of_2(void) {
    cairo_surface_t *img = half_red_image(16, 8);
    cairo_surface_t *copy = _cr_dnd_icon_copy(img, 4, 2, 16, 8, 2.0);
    ASSERT_EQ(cairo_image_surface_get_width(copy), 32);
    ASSERT_EQ(cairo_image_surface_get_height(copy), 16);
    double sx = 0, sy = 0, ox = 0, oy = 0;
    cairo_surface_get_device_scale(copy, &sx, &sy);
    cairo_surface_get_device_offset(copy, &ox, &oy);
    ASSERT_DOUBLE_EQ(sx, 2.0, 0.0);
    ASSERT_DOUBLE_EQ(sy, 2.0, 0.0);
    ASSERT_DOUBLE_EQ(ox, -8.0, 1e-9); /* the hot spot is in device pixels */
    ASSERT_DOUBLE_EQ(oy, -4.0, 1e-9);
    /* the left half is 16 device pixels wide; a 1x image is scaled up, so its edge is soft by a pixel or two */
    ASSERT_EQ(surf_px(copy, 13, 5), RED);
    ASSERT_EQ(surf_px(copy, 18, 5), 0);
    cairo_surface_destroy(copy);
    cairo_surface_destroy(img);
}

static void test_the_drag_icon_of_a_2x_image_at_scale_2_is_copied_as_it_is(void) {
    cairo_surface_t *img = half_red_image(32, 16); /* 16 x 8 points at 2x */
    cairo_surface_t *copy = _cr_dnd_icon_copy(img, 8, 4, 16, 8, 2.0);
    ASSERT_EQ(cairo_image_surface_get_width(copy), 32);
    ASSERT_EQ(cairo_image_surface_get_height(copy), 16);
    double ox = 0, oy = 0;
    cairo_surface_get_device_offset(copy, &ox, &oy);
    ASSERT_DOUBLE_EQ(ox, -8.0, 1e-9);
    ASSERT_DOUBLE_EQ(oy, -4.0, 1e-9);
    ASSERT_EQ(surf_px(copy, 15, 5), RED);
    ASSERT_EQ(surf_px(copy, 16, 5), 0);
    cairo_surface_destroy(copy);
    cairo_surface_destroy(img);
}

static void test_the_drag_icon_of_a_2x_image_at_scale_1_is_shown_in_points(void) {
    cairo_surface_t *img = half_red_image(32, 16);
    cairo_surface_t *copy = _cr_dnd_icon_copy(img, 8, 4, 16, 8, 1.0);
    ASSERT_EQ(cairo_image_surface_get_width(copy), 16);
    ASSERT_EQ(cairo_image_surface_get_height(copy), 8);
    double ox = 0, oy = 0;
    cairo_surface_get_device_offset(copy, &ox, &oy);
    ASSERT_DOUBLE_EQ(ox, -4.0, 1e-9);
    ASSERT_DOUBLE_EQ(oy, -2.0, 1e-9);
    ASSERT_EQ(surf_px(copy, 7, 3), RED);
    ASSERT_EQ(surf_px(copy, 8, 3), 0);
    cairo_surface_destroy(copy);
    cairo_surface_destroy(img);
}

static void test_the_drag_icon_without_a_size_in_points_uses_the_pixels(void) {
    cairo_surface_t *img = half_red_image(16, 8);
    cairo_surface_t *copy = _cr_dnd_icon_copy(img, 4, 2, 0, 0, 1.0);
    ASSERT_EQ(cairo_image_surface_get_width(copy), 16);
    cairo_surface_destroy(copy);
    cairo_surface_destroy(img);
}
#endif

/* --- text measurement (HIDPI.6) --- */

/* The width of the text as Pango lays it out for a surface with the device scale (what the drawing of a window at
   that scale uses: the cairo context of GTK has the device scale), in points */
static double layout_width_at_device_scale(const char *text, double size, double scale) {
    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
    cairo_surface_set_device_scale(surf, scale, scale);
    cairo_t *cr = cairo_create(surf);
    PangoLayout *layout = pango_cairo_create_layout(cr);
    pango_layout_set_text(layout, text, -1);
    PangoFontDescription *desc = pango_font_description_new();
    pango_font_description_set_family(desc, [_CRSystemFontFamily() UTF8String]);
    pango_font_description_set_absolute_size(desc, size * PANGO_SCALE);
    pango_layout_set_font_description(layout, desc);
    PangoRectangle ink, logical;
    pango_layout_get_extents(layout, &ink, &logical);
    pango_font_description_free(desc);
    g_object_unref(layout);
    cairo_destroy(cr);
    cairo_surface_destroy(surf);
    return (double)logical.width / PANGO_SCALE;
}

/* sizeWithAttributes: measures on a surface of its own, drawing happens at the device scale of the window: the width
   in points must be the one the drawing gets, at every scale (no 1 point clipping or wrapping at 2x) */
static void test_text_is_measured_as_it_is_laid_out_at_the_device_scale(void) {
    const char *strs[] = { "Artist / Album", "The quick brown fox jumps over the lazy dog", "Title / Track Artist",
                           "iiiiiillllll", "WWWWWWWW", "0:08", "Hello, world" };
    double sizes[] = { 11, 12, 13, 15 };
    for (int f = 0; f < 4; f++) {
        NSFont *font = [NSFont systemFontOfSize:sizes[f]];
        for (int i = 0; i < 7; i++) {
            NSString *s = @(strs[i]);
            CGFloat measured = [s sizeWithAttributes:@{ NSFontAttributeName: font }].width;
            for (int scale = 1; scale <= 3; scale++) {
                double laid = layout_width_at_device_scale(strs[i], sizes[f], scale);
                ASSERT_TRUE(fabs(measured - ceil(laid)) < 1e-9);
            }
        }
    }
}

/* --- hairlines (HIDPI.5) --- */

/* A surface of 20 x 20 device pixels with the device scale, a vertical line of the width at x (points) from NSBezierPath or
   Core Graphics; the number of fully opaque pixels in the middle row, and whether the pixels next to them are clear */
static int line_pixels(double scale, double x, double width, BOOL coreGraphics, BOOL *clean) {
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 20, 20);
    cairo_surface_set_device_scale(s, scale, scale);
    cairo_t *cr = cairo_create(s);
    double h = 20.0 / scale;
    if (coreGraphics) {
        CGContextSetRGBStrokeColor(cr, 1, 0, 0, 1);
        CGContextSetLineWidth(cr, width);
        cairo_move_to(cr, x, 2);
        cairo_line_to(cr, x, h - 2);
        CGContextStrokePath(cr);
    } else {
        _CRGraphicsContextPush(cr, h, YES);
        [[NSColor redColor] setStroke];
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = width;
        [p moveToPoint:NSMakePoint(x, 2)];
        [p lineToPoint:NSMakePoint(x, h - 2)];
        [p stroke];
        _CRGraphicsContextPop();
    }
    cairo_destroy(cr);
    int opaque = 0, soft = 0;
    for (int px = 0; px < 20; px++) {
        uint32_t v = surf_px(s, px, 10);
        if (v == RED) opaque++;
        else if (v != 0) soft++;
    }
    *clean = soft == 0;
    cairo_surface_destroy(s);
    return opaque;
}

static void test_a_line_of_width_0_is_one_device_pixel(void) {
    BOOL clean = NO;
    /* at x = 5.25 of scale 2 (device 10.5) and at x = 5.5 of scale 1, 1 device pixel is exactly one pixel of the grid */
    ASSERT_EQ(line_pixels(2.0, 5.25, 0.0, NO, &clean), 1);
    ASSERT_TRUE(clean);
    ASSERT_EQ(line_pixels(1.0, 5.5, 0.0, NO, &clean), 1);
    ASSERT_TRUE(clean);
    /* for NSBezierPath only: Core Graphics draws no line, as on macOS */
    ASSERT_EQ(line_pixels(2.0, 5.25, 0.0, YES, &clean), 0);
    ASSERT_TRUE(clean);
    ASSERT_EQ(line_pixels(1.0, 5.5, 0.0, YES, &clean), 0);
    ASSERT_TRUE(clean);
}

static void test_a_line_of_1_point_is_the_pixels_of_a_point(void) {
    BOOL clean = NO;
    /* as on macOS: 2 device pixels at scale 2, 1 at scale 1 */
    ASSERT_EQ(line_pixels(2.0, 5.0, 1.0, NO, &clean), 2);
    ASSERT_TRUE(clean);
    ASSERT_EQ(line_pixels(1.0, 5.5, 1.0, NO, &clean), 1);
    ASSERT_EQ(line_pixels(2.0, 5.0, 1.0, YES, &clean), 2);
    ASSERT_EQ(line_pixels(1.0, 5.5, 1.0, YES, &clean), 1);
}

/* Vertical lines 10 points apart, each on whole device pixels */
@interface CRLinesView : NSView
@end
@implementation CRLinesView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    [[NSColor redColor] setStroke];
    CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
    /* 0: the line width a context has at first; 1: one point; 2: 0 */
    for (int i = 0; i < 3; i++) {
        if (i) CGContextSetLineWidth(c, 2 - i);
        CGContextMoveToPoint(c, 5.5 + 10 * i, 0);
        CGContextAddLineToPoint(c, 5.5 + 10 * i, 20);
        CGContextStrokePath(c);
    }
    CGContextSetLineWidth(c, 1);
    /* 3: a path of 0, 4: one of 4 points, 5: Core Graphics again, still with its own width */
    CGFloat half = 0.5 / self.window.backingScaleFactor;
    for (int i = 3; i < 5; i++) {
        NSBezierPath *path = [NSBezierPath bezierPath];
        path.lineWidth = i == 3 ? 0 : 4;
        [path moveToPoint:NSMakePoint(5 + 10 * i + (i == 3 ? half : 0), -5)];
        [path lineToPoint:NSMakePoint(5 + 10 * i + (i == 3 ? half : 0), 25)];
        [path stroke];
    }
    CGContextMoveToPoint(c, 55.5, 0);
    CGContextAddLineToPoint(c, 55.5, 20);
    CGContextStrokePath(c);
}
@end

/* -drawRect: of a view in a window with the scale, on a surface with it */
static void test_the_lines_of_a_view_have_the_pixels_of_macos(void) {
    for (int scale = 1; scale <= 2; scale++) {
        NSWindow *window = make_window();
        NSView *view = [[CRLinesView alloc] initWithFrame:NSMakeRect(0, 0, 60, 20)];
        window.contentView = view;
        [window _setBackingScaleFactorOverride:scale];
        [window setContentSize:NSMakeSize(60, 20)];
        [window makeKeyAndOrderFront:nil];
        pump(40);
        GtkWidget *widget = [view _gtkWidget];
        cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 60 * scale, 20 * scale);
        cairo_surface_set_device_scale(surface, scale, scale);
        cairo_t *cr = cairo_create(surface);
#if CR_GTK == 3
        gtk_widget_draw(widget, cr);
#else
        GdkPaintable *paintable = gtk_widget_paintable_new(widget);
        GtkSnapshot *snapshot = gtk_snapshot_new();
        gdk_paintable_snapshot(paintable, snapshot, gtk_widget_get_width(widget), gtk_widget_get_height(widget));
        GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
        if (node) {
            gsk_render_node_draw(node, cr);
            gsk_render_node_unref(node);
        }
        g_object_unref(paintable);
#endif
        cairo_destroy(cr);
        cairo_surface_flush(surface);
        int widths[6] = { 0 };
        for (int x = 0; x < 60 * scale; x++) {
            uint32_t p = surf_px(surface, x, 10 * scale);
            if (p == RED) widths[x / (10 * scale)]++;
            else if (p != 0) widths[x / (10 * scale)] += 100;
        }
        cairo_surface_destroy(surface);
        [window close];
        printf("  scale %d: default %d, 1 point %d, 0 %d; path of 0 %d, of 4 %d; default after it %d pixels\n", scale,
               widths[0], widths[1], widths[2], widths[3], widths[4], widths[5]);
        ASSERT_EQ(widths[0], scale);
        ASSERT_EQ(widths[1], scale);
        ASSERT_EQ(widths[2], 0);
        ASSERT_EQ(widths[3], 1);
        ASSERT_EQ(widths[4], 4 * scale);
        ASSERT_EQ(widths[5], scale);
    }
}

void run_hidpi_tests(void) {
    RUN_TEST(test_a_line_of_width_0_is_one_device_pixel);
    RUN_TEST(test_a_line_of_1_point_is_the_pixels_of_a_point);
    RUN_TEST(test_the_lines_of_a_view_have_the_pixels_of_macos);
    RUN_TEST(test_text_is_measured_as_it_is_laid_out_at_the_device_scale);
#if CR_GTK == 3
    RUN_TEST(test_the_drag_icon_of_a_1x_image_at_scale_1_is_the_image);
    RUN_TEST(test_the_drag_icon_of_a_1x_image_at_scale_2_has_the_pixels_and_the_device_scale_of_2);
    RUN_TEST(test_the_drag_icon_of_a_2x_image_at_scale_2_is_copied_as_it_is);
    RUN_TEST(test_the_drag_icon_of_a_2x_image_at_scale_1_is_shown_in_points);
    RUN_TEST(test_the_drag_icon_without_a_size_in_points_uses_the_pixels);
#endif
    RUN_TEST(test_a_handler_image_has_the_pixels_of_the_screen_scale);
    RUN_TEST(test_a_handler_image_keeps_its_orientation_at_2x);
    RUN_TEST(test_a_handler_image_is_drawn_again_at_the_scale_of_the_target);
    RUN_TEST(test_the_bitmaps_of_a_handler_image_leave_the_cache_with_the_image);
    RUN_TEST(test_a_lock_focus_image_is_drawn_at_the_screen_scale_and_keeps_its_size);
    RUN_TEST(test_image_view_uses_the_size_in_points_of_an_at_2x_picture);
    RUN_TEST(test_image_view_draws_a_plain_picture_at_its_pixels);
    RUN_TEST(test_image_view_draws_a_handler_image_at_the_pixels_of_the_view);
    RUN_TEST(test_image_view_lays_out_a_pdf_image_by_its_size_in_points);
    RUN_TEST(test_conversions_multiply_by_the_scale_of_the_window);
    RUN_TEST(test_a_view_without_a_window_uses_the_main_screen);
    RUN_TEST(test_the_screen_of_a_window_has_the_scale_of_the_window);
    RUN_TEST(test_a_change_of_scale_tells_the_delegate_the_observers_and_the_views);
    RUN_TEST(test_the_notify_of_gtk_reports_the_new_scale);
    RUN_TEST(test_the_scale_for_bitmaps_is_kept_until_a_monitor_changes);
    RUN_TEST(test_layer_contents_scale_follows_the_window_until_set);
    RUN_TEST(test_gdk_scale_2_gives_window_and_screen_scale_2);
    RUN_TEST(test_a_window_created_with_gdk_scale_1_reports_1);
    RUN_TEST(test_text_measures_the_same_under_gdk_scale_2_and_1);
}
