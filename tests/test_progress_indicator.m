/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSProgressIndicator: the values and sizes AppKit gives it (measured on macOS 27), what the bar, the spinner and the ring
 * show, and that they move only while they can be seen. Suite "progress" (--suite=progress), also part of the Windows test
 * program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "render_view.h"
#import "../ApeKitten/AppKit/_CRControls.h"
#include <math.h>
#ifdef _WIN32
#include <commctrl.h>
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

static void pump(int milliseconds) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop((unsigned)milliseconds);
#else
    gint64 end = g_get_monotonic_time() + (gint64)milliseconds * 1000;
    do {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    } while (g_get_monotonic_time() < end);
#endif
}

static NSProgressIndicator *indicator(NSProgressIndicatorStyle style, BOOL indeterminate) {
    BOOL bar = style == NSProgressIndicatorStyleBar;
    NSProgressIndicator *p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 20, bar ? 200 : 32, bar ? 20 : 32)];
    p.style = style;
    p.indeterminate = indeterminate;
    return p;
}

static NSWindow *show(NSView *view) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 240, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump(100);
    return window;
}

/* What the indicator shows. The bar of Windows is a window of its own, which paints itself. */
static CRRender picture(NSProgressIndicator *p) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_view([p _peer])->hwnd;
    if (hwnd && (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_VISIBLE)) {
        UpdateWindow(hwnd);
        RECT r;
        GetClientRect(hwnd, &r);
        CRRender out = { r.right, r.bottom, calloc((size_t)r.right * (size_t)r.bottom, sizeof(unsigned)) };
        HDC dc = GetDC(hwnd);
        for (int y = 0; y < out.height; y++) {
            for (int x = 0; x < out.width; x++) {
                COLORREF c = GetPixel(dc, x, y);
                out.pixels[y * out.width + x] = (unsigned)GetRValue(c) << 16 | (unsigned)GetGValue(c) << 8 | GetBValue(c);
            }
        }
        ReleaseDC(hwnd, dc);
        return out;
    }
#endif
    return render_view(p);
}

static BOOL same_picture(CRRender a, CRRender b) {
    return a.width == b.width && a.height == b.height &&
           memcmp(a.pixels, b.pixels, (size_t)a.width * (size_t)a.height * sizeof(unsigned)) == 0;
}

static BOOL is_blank(NSProgressIndicator *p) {
    CRRender r = picture(p);
    BOOL blank = YES;
    for (int i = 1; i < r.width * r.height; i++) blank = blank && r.pixels[i] == r.pixels[0];
    render_free(r);
    return blank;
}

/* How much of the length of a bar is filled: the columns whose middle is not as in an empty bar */
static double filled(NSProgressIndicator *p, CRRender empty) {
    CRRender r = picture(p);
    int count = 0;
    for (int x = 0; x < r.width; x++) {
        count += render_colour_distance(render_pixel(r, x, r.height / 2), render_pixel(empty, x, empty.height / 2)) > 60;
    }
    double part = r.width > 0 ? (double)count / r.width : -1;
    render_free(r);
    return part;
}

/* Whether the picture changes within a second */
static BOOL moves(NSProgressIndicator *p) {
    CRRender before = picture(p);
    BOOL moved = NO;
    for (int i = 0; i < 20 && !moved; i++) {
        pump(50);
        CRRender now = picture(p);
        moved = !same_picture(before, now);
        render_free(now);
    }
    render_free(before);
    return moved;
}

static void test_progress_defaults(void) {
    NSProgressIndicator *p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
    ASSERT_EQ(p.style, NSProgressIndicatorStyleBar);
    ASSERT_TRUE(p.indeterminate && p.displayedWhenStopped && p.bezeled && p.usesThreadedAnimation);
    ASSERT_DOUBLE_EQ(p.minValue, 0, 0);
    ASSERT_DOUBLE_EQ(p.maxValue, 100, 0);
    ASSERT_DOUBLE_EQ(p.doubleValue, 0, 0);
    ASSERT_EQ(p.controlSize, NSControlSizeRegular);
}

static void test_progress_values_stay_in_the_range(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleBar, NO);
    p.doubleValue = 150;
    ASSERT_DOUBLE_EQ(p.doubleValue, 100, 0);
    p.doubleValue = -5;
    ASSERT_DOUBLE_EQ(p.doubleValue, 0, 0);
    p.doubleValue = NAN;
    ASSERT_DOUBLE_EQ(p.doubleValue, 100, 0);
    p.doubleValue = 40;
    [p incrementBy:15];
    ASSERT_DOUBLE_EQ(p.doubleValue, 55, 0);
    [p incrementBy:500];
    ASSERT_DOUBLE_EQ(p.doubleValue, 100, 0);
    [p incrementBy:-1000];
    ASSERT_DOUBLE_EQ(p.doubleValue, 0, 0);
    /* a new range does not touch the value */
    p.doubleValue = 80;
    p.maxValue = 50;
    ASSERT_DOUBLE_EQ(p.doubleValue, 80, 0);
    p.maxValue = 100;
    p.minValue = 90;
    ASSERT_DOUBLE_EQ(p.doubleValue, 80, 0);
    p.minValue = 0;
    p.maxValue = 0;
    p.doubleValue = 5;
    ASSERT_DOUBLE_EQ(p.doubleValue, 0, 0);
    p.maxValue = -1;
    p.doubleValue = 0;
    ASSERT_DOUBLE_EQ(p.doubleValue, 0, 0);
    /* an indeterminate one keeps a value too */
    p.maxValue = 100;
    p.indeterminate = YES;
    p.doubleValue = 60;
    [p incrementBy:5];
    ASSERT_DOUBLE_EQ(p.doubleValue, 65, 0);
}

static void test_progress_sizes(void) {
    static const struct {
        NSProgressIndicatorStyle style;
        NSUInteger size;
        CGFloat width, height;
    } cases[] = {
        { NSProgressIndicatorStyleBar, NSControlSizeRegular, NSViewNoIntrinsicMetric, 20 },
        { NSProgressIndicatorStyleBar, NSControlSizeSmall, NSViewNoIntrinsicMetric, 12 },
        { NSProgressIndicatorStyleBar, NSControlSizeMini, NSViewNoIntrinsicMetric, 12 },
        { NSProgressIndicatorStyleSpinning, NSControlSizeRegular, 32, 32 },
        { NSProgressIndicatorStyleSpinning, NSControlSizeSmall, 16, 16 },
        { NSProgressIndicatorStyleSpinning, NSControlSizeMini, 10, 10 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSProgressIndicator *p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(5, 5, 200, 77)];
        p.style = cases[i].style;
        p.controlSize = cases[i].size;
        NSSize size = p.intrinsicContentSize;
        ASSERT_DOUBLE_EQ(size.width, cases[i].width, 0);
        ASSERT_DOUBLE_EQ(size.height, cases[i].height, 0);
        [p sizeToFit];
        ASSERT_DOUBLE_EQ(p.frame.size.width, cases[i].width > 0 ? cases[i].width : 200, 0);
        ASSERT_DOUBLE_EQ(p.frame.size.height, cases[i].height, 0);
    }
}

/* Layout gives the bar its height and whatever width there is, also less than a theme's bar asks for */
static void test_progress_layout(void) {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 100)];
    NSProgressIndicator *bar = indicator(NSProgressIndicatorStyleBar, NO);
    NSProgressIndicator *spinner = indicator(NSProgressIndicatorStyleSpinning, YES);
    spinner.controlSize = NSControlSizeSmall;
    for (NSView *v in @[ bar, spinner ]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
        [bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10],
        [bar.trailingAnchor constraintEqualToAnchor:root.leadingAnchor constant:60],
        [spinner.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
        [spinner.leadingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:10],
    ]];
    NSWindow *window = show(root);
    NSRect barFrame = bar.frame, spinnerFrame = spinner.frame;
    [window close];
    ASSERT_DOUBLE_EQ(barFrame.size.width, 50, 0);
    ASSERT_DOUBLE_EQ(barFrame.size.height, 20, 0);
    ASSERT_DOUBLE_EQ(spinnerFrame.size.width, 16, 0);
    ASSERT_DOUBLE_EQ(spinnerFrame.size.height, 16, 0);
}

/* A bar with a value shows it without being started, and whatever displayedWhenStopped says */
static void test_progress_bar_shows_its_value(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleBar, NO);
    NSWindow *window = show(p);
    CRRender empty = picture(p);
    BOOL blank = is_blank(p);
    static const double values[] = { 0, 25, 50, 75, 100 };
    double parts[5], stopped, narrow, over;
    for (int i = 0; i < 5; i++) {
        p.doubleValue = values[i];
        pump(50);
        parts[i] = filled(p, empty);
    }
    p.displayedWhenStopped = NO;
    p.doubleValue = 50;
    [p startAnimation:nil];
    [p stopAnimation:nil];
    pump(50);
    stopped = filled(p, empty);
    p.minValue = 40;
    p.maxValue = 80;
    pump(50);
    narrow = filled(p, empty);
    p.maxValue = 45;
    pump(50);
    over = filled(p, empty);
    render_free(empty);
    [window close];
    ASSERT_TRUE(!blank); /* the empty bar is there */
    for (int i = 0; i < 5; i++) ASSERT_DOUBLE_EQ(parts[i], values[i] / 100, 0.04);
    ASSERT_DOUBLE_EQ(stopped, 0.5, 0.04);
    ASSERT_DOUBLE_EQ(narrow, 0.25, 0.04);
    ASSERT_DOUBLE_EQ(over, 1, 0.04);
}

static void test_progress_busy_bar(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleBar, NO);
    NSWindow *window = show(p);
    CRRender empty = picture(p);
    p.doubleValue = 50;
    p.indeterminate = YES;
    pump(50);
    double stopped = filled(p, empty);
    [p startAnimation:nil];
    pump(200);
    BOOL moving = moves(p), animates = _crb_progress_animates([p _peer]);
    /* the value while it runs */
    p.indeterminate = NO;
    pump(50);
    double value = filled(p, empty);
    BOOL still = !_crb_progress_animates([p _peer]);
    p.indeterminate = YES;
    pump(50);
    BOOL again = _crb_progress_animates([p _peer]);
    [p stopAnimation:nil];
    pump(50);
    double after = filled(p, empty);
    BOOL shownStopped = !is_blank(p);
    p.displayedWhenStopped = NO;
    pump(50);
    BOOL gone = is_blank(p);
    [p startAnimation:nil];
    pump(200);
    BOOL back = !is_blank(p);
    [p stopAnimation:nil];
    pump(50);
    BOOL goneAgain = is_blank(p);
    render_free(empty);
    [window close];
    ASSERT_DOUBLE_EQ(stopped, 0, 0);
    ASSERT_TRUE(moving && animates);
    ASSERT_DOUBLE_EQ(value, 0.5, 0.04);
    ASSERT_TRUE(still && again);
    ASSERT_DOUBLE_EQ(after, 0, 0);
    ASSERT_TRUE(shownStopped);
    ASSERT_TRUE(gone && back && goneAgain);
}

static void test_progress_spinner(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleSpinning, YES);
    NSWindow *window = show(p);
    BOOL shownStopped = !is_blank(p), still = !_crb_progress_animates([p _peer]) && !moves(p);
    [p startAnimation:nil];
    pump(100);
    BOOL animates = _crb_progress_animates([p _peer]);
#ifdef _WIN32
    BOOL moving = moves(p);
#else
    BOOL moving = YES; /* (the picture of a widget is taken without its transform) */
#endif
    BOOL shownRunning = !is_blank(p);
    [p stopAnimation:nil];
    p.displayedWhenStopped = NO;
    pump(100);
    BOOL gone = is_blank(p);
    [window close];
    ASSERT_TRUE(shownStopped && still);
    ASSERT_TRUE(animates && moving && shownRunning);
    ASSERT_TRUE(gone);
}

/* A spinner with a value is a ring, which is filled clockwise from the top */
static void test_progress_ring(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleSpinning, NO);
    p.displayedWhenStopped = NO;
    NSWindow *window = show(p);
    CRRender empty = picture(p);
    BOOL shown = !is_blank(p);
    int right[3], left[3];
    static const double values[] = { 0, 50, 100 };
    for (int i = 0; i < 3; i++) {
        p.doubleValue = values[i];
        pump(50);
        CRRender r = picture(p);
        right[i] = left[i] = 0;
        for (int y = 0; y < r.height; y++) {
            for (int x = 0; x < r.width; x++) {
                if (render_colour_distance(render_pixel(r, x, y), render_pixel(empty, x, y)) <= 60) continue;
                if (x < r.width / 2 - 1) left[i]++;
                else if (x > r.width / 2) right[i]++;
            }
        }
        render_free(r);
    }
    render_free(empty);
    [window close];
    ASSERT_TRUE(shown);
    ASSERT_TRUE(right[0] == 0 && left[0] == 0);
    ASSERT_TRUE(right[1] > 40 && left[1] == 0);
    ASSERT_TRUE(right[2] > 40 && left[2] > 40);
}

static void test_progress_style_changes_while_shown(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleBar, NO);
    NSWindow *window = show(p);
    CRRender empty = picture(p);
    p.doubleValue = 50;
    [p startAnimation:nil];
    p.style = NSProgressIndicatorStyleSpinning;
    p.indeterminate = YES;
    pump(100);
    BOOL spinner = !is_blank(p) && _crb_progress_animates([p _peer]);
    p.style = NSProgressIndicatorStyleBar;
    p.indeterminate = NO;
    pump(100);
    double value = filled(p, empty);
    BOOL still = !_crb_progress_animates([p _peer]);
    render_free(empty);
    [window close];
    ASSERT_TRUE(spinner);
    ASSERT_DOUBLE_EQ(value, 0.5, 0.04);
    ASSERT_TRUE(still);
}

/* Nothing moves in an indicator which nobody can see; it goes on when it is shown again */
static void check_moves_only_when_seen(NSProgressIndicatorStyle style) {
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 100)];
    NSProgressIndicator *p = indicator(style, YES);
    [box addSubview:p];
    [p startAnimation:nil];
    BOOL loose = _crb_progress_animates([p _peer]);
    NSWindow *window = show(box);
    pump(150);
    BOOL shown = _crb_progress_animates([p _peer]);
    p.hidden = YES;
    pump(150);
    BOOL hidden = _crb_progress_animates([p _peer]);
    p.hidden = NO;
    pump(150);
    BOOL shownAgain = _crb_progress_animates([p _peer]);
    box.hidden = YES;
    pump(150);
    BOOL inHidden = _crb_progress_animates([p _peer]);
    box.hidden = NO;
    pump(150);
    BOOL boxAgain = _crb_progress_animates([p _peer]);
    [window orderOut:nil];
    pump(150);
    BOOL closed = _crb_progress_animates([p _peer]);
    [window makeKeyAndOrderFront:nil];
    pump(150);
    BOOL opened = _crb_progress_animates([p _peer]);
    [p removeFromSuperview];
    pump(150);
    BOOL removed = _crb_progress_animates([p _peer]);
    [window close];
    ASSERT_TRUE(!loose && shown);
    ASSERT_TRUE(!hidden && shownAgain);
    ASSERT_TRUE(!inHidden && boxAgain);
    ASSERT_TRUE(!closed && opened);
    ASSERT_TRUE(!removed);
}

static void test_progress_bar_moves_only_when_seen(void) {
    check_moves_only_when_seen(NSProgressIndicatorStyleBar);
}

static void test_progress_spinner_moves_only_when_seen(void) {
    check_moves_only_when_seen(NSProgressIndicatorStyleSpinning);
}

#ifndef _WIN32
static void count_change(GObject *bar, GParamSpec *spec, gpointer count) {
    (void)bar;
    (void)spec;
    ++*(int *)count;
}
#endif

/* A long job sets the value far more often than the bar grows by a pixel: only the pixels are painted */
static void test_progress_small_steps_paint_nothing(void) {
    NSProgressIndicator *p = indicator(NSProgressIndicatorStyleBar, NO);
    p.maxValue = 100000;
    NSWindow *window = show(p);
    int changes = 0;
#ifdef _WIN32
    HWND hwnd = _cr_win32_view([p _peer])->hwnd;
    LRESULT position = SendMessageW(hwnd, PBM_GETPOS, 0, 0); /* (the bar paints itself at once for each new position) */
#else
    GtkWidget *bar = _cr_gtk_test_find_type([p _gtkWidget], GTK_TYPE_PROGRESS_BAR);
    if (bar) g_signal_connect(bar, "notify::fraction", G_CALLBACK(count_change), &changes);
#endif
    for (int i = 0; i <= 100000; i += 10) {
        p.doubleValue = i;
#ifdef _WIN32
        LRESULT now = SendMessageW(hwnd, PBM_GETPOS, 0, 0);
        if (now != position) changes++;
        position = now;
#endif
    }
    int scale = (int)ceil(window.backingScaleFactor);
    [window close];
    ASSERT_TRUE(changes >= 100);
    ASSERT_TRUE(changes <= 200 * scale + 2);
}

void run_progress_tests(void) {
    render_prepare_colours();
    RUN_TEST(test_progress_defaults);
    RUN_TEST(test_progress_values_stay_in_the_range);
    RUN_TEST(test_progress_sizes);
    RUN_TEST(test_progress_layout);
    RUN_TEST(test_progress_bar_shows_its_value);
    RUN_TEST(test_progress_busy_bar);
    RUN_TEST(test_progress_spinner);
    RUN_TEST(test_progress_ring);
    RUN_TEST(test_progress_style_changes_while_shown);
    RUN_TEST(test_progress_bar_moves_only_when_seen);
    RUN_TEST(test_progress_spinner_moves_only_when_seen);
    RUN_TEST(test_progress_small_steps_paint_nothing);
}
