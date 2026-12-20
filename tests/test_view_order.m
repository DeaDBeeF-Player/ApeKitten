/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The order of sibling views (-addSubview:positioned:relativeTo:) in subviews, hit testing, the widgets and, on
 * Windows, what is painted and the native windows; and frames set by the program (-setFrame:, -setFrameSize:,
 * -setFrameOrigin:): the view is placed again and its subviews follow their autoresizing masks.
 * Suite "vieworder" (--suite=vieworder), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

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

@interface CROrderView : NSView {
@public
    NSColor *fill;
}
@end

@implementation CROrderView
- (void)drawRect:(NSRect)dirtyRect {
    [fill setFill];
    [NSBezierPath fillRect:self.bounds];
}
@end

static CROrderView *view_at(CGFloat x, CGFloat y, CGFloat w, CGFloat h, NSColor *fill) {
    CROrderView *view = [[CROrderView alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    view->fill = fill;
    return view;
}

static NSWindow *show_window(NSView *content) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:content.frame
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* The views of the widgets of a view's widget, the bottom one first */
static NSArray *widget_order(NSView *parent) {
    NSMutableArray *order = [NSMutableArray array];
#ifdef _WIN32
    for (_CRWin32View *child in _cr_win32_view([parent _peer])->children) {
        if (child->view) [order addObject:(__bridge NSView *)child->view];
    }
#else
    for (GtkWidget *w = _cr_gtk_first_child([parent _gtkWidget]); w; w = _cr_gtk_next_sibling(w)) {
        void *view = g_object_get_data(G_OBJECT(w), "cr-nsview");
        if (view) [order addObject:(__bridge NSView *)view];
    }
#endif
    return order;
}

static BOOL same_order(NSArray *views, NSArray *expected) {
    if (views.count != expected.count) return NO;
    for (NSUInteger i = 0; i < views.count; i++) {
        if (views[i] != expected[i]) return NO;
    }
    return YES;
}

/* The position of a view's bottom left corner in the window */
static NSPoint in_window(NSView *view) {
    return [view convertPoint:NSZeroPoint toView:nil];
}

#define ASSERT_ORDER(parent, ...) do { \
        NSArray *expected_ = @[ __VA_ARGS__ ]; \
        ASSERT_TRUE(same_order((parent).subviews, expected_)); \
        ASSERT_TRUE(same_order(widget_order(parent), expected_)); \
    } while (0)

#define ASSERT_SIZE(size, w, h) do { \
        ASSERT_DOUBLE_EQ((size).width, (w), 0.5); \
        ASSERT_DOUBLE_EQ((size).height, (h), 0.5); \
    } while (0)

#define ASSERT_AT(view, px, py) do { \
        NSPoint at_ = in_window(view); \
        ASSERT_DOUBLE_EQ(at_.x, (px), 0.5); \
        ASSERT_DOUBLE_EQ(at_.y, (py), 0.5); \
    } while (0)

/* --- Order --- */

static void test_positioned_order_of_new_and_of_added_subviews(void) {
    CROrderView *content = view_at(0, 0, 200, 150, [NSColor whiteColor]);
    CROrderView *a = view_at(10, 10, 60, 40, [NSColor redColor]);
    CROrderView *b = view_at(30, 20, 60, 40, [NSColor greenColor]);
    CROrderView *c = view_at(50, 30, 60, 40, [NSColor blueColor]);
    NSWindow *window = show_window(content);
    [content addSubview:a];
    [content addSubview:b];

    [content addSubview:c positioned:NSWindowBelow relativeTo:b];
    ASSERT_ORDER(content, a, c, b);
    ASSERT_TRUE(c.superview == content);
    pump();
    ASSERT_AT(c, 50, 30);

    /* views which are subviews already move */
    [content addSubview:a positioned:NSWindowAbove relativeTo:c];
    ASSERT_ORDER(content, c, a, b);
    [content addSubview:b positioned:NSWindowBelow relativeTo:nil];
    ASSERT_ORDER(content, b, c, a);
    [content addSubview:b positioned:NSWindowAbove relativeTo:nil];
    ASSERT_ORDER(content, c, a, b);
    [content addSubview:b positioned:NSWindowBelow relativeTo:a];
    ASSERT_ORDER(content, c, b, a);

    /* a view relative to itself stays; one which is not a sibling counts as none */
    [content addSubview:b positioned:NSWindowBelow relativeTo:b];
    ASSERT_ORDER(content, c, b, a);
    [content addSubview:c positioned:NSWindowAbove relativeTo:content];
    ASSERT_ORDER(content, b, a, c);

    /* a plain add afterwards is on top */
    CROrderView *d = view_at(0, 0, 20, 20, [NSColor blackColor]);
    [content addSubview:d];
    ASSERT_ORDER(content, b, a, c, d);
    [window close];
}

static void test_positioned_order_from_another_superview(void) {
    CROrderView *content = view_at(0, 0, 200, 150, [NSColor whiteColor]);
    CROrderView *box = view_at(0, 0, 100, 100, [NSColor whiteColor]);
    CROrderView *a = view_at(10, 10, 60, 40, [NSColor redColor]);
    CROrderView *b = view_at(30, 20, 60, 40, [NSColor greenColor]);
    NSWindow *window = show_window(content);
    [content addSubview:box];
    [content addSubview:a];
    [box addSubview:b];
    [content addSubview:b positioned:NSWindowBelow relativeTo:box];
    ASSERT_ORDER(content, b, box, a);
    ASSERT_EQ(box.subviews.count, 0);
    ASSERT_TRUE(b.superview == content);
    [window close];
}

static void test_positioned_order_in_hit_testing(void) {
    CROrderView *content = view_at(0, 0, 200, 150, [NSColor whiteColor]);
    CROrderView *a = view_at(10, 10, 60, 40, [NSColor redColor]);
    CROrderView *b = view_at(30, 20, 60, 40, [NSColor greenColor]);
    NSWindow *window = show_window(content);
    [content addSubview:a];
    [content addSubview:b];
    pump();
    NSPoint both = NSMakePoint(40, 30);
    ASSERT_TRUE([content hitTest:both] == b);
    [content addSubview:b positioned:NSWindowBelow relativeTo:a];
    pump();
    ASSERT_TRUE([content hitTest:both] == a);
    [content addSubview:a positioned:NSWindowBelow relativeTo:nil];
    pump();
    ASSERT_TRUE([content hitTest:both] == b);
    [window close];
}

#ifdef _WIN32

static void test_positioned_order_is_painted(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderView *a = view_at(10, 10, 60, 40, [NSColor redColor]);
    CROrderView *b = view_at(30, 20, 60, 40, [NSColor blueColor]);
    NSWindow *window = show_window(content);
    [content addSubview:a];
    [content addSubview:b];
    pump();
    double scale = window.backingScaleFactor;
    CGImageRef image = _cr_win32_window_render(window);
    ASSERT_EQ(image_px(image, (int)(40 * scale), (int)(70 * scale)), 0xFF0000FF);
    [content addSubview:b positioned:NSWindowBelow relativeTo:a];
    pump();
    image = _cr_win32_window_render(window);
    ASSERT_EQ(image_px(image, (int)(40 * scale), (int)(70 * scale)), 0xFFFF0000);
    [window close];
}

static HWND hwnd_of(NSView *view) {
    return _cr_win32_view([view _peer])->hwnd;
}

/* a over b among the child windows of their parent */
static BOOL window_above(NSView *a, NSView *b) {
    for (HWND h = GetWindow(hwnd_of(b), GW_HWNDPREV); h; h = GetWindow(h, GW_HWNDPREV)) {
        if (h == hwnd_of(a)) return YES;
    }
    return NO;
}

static NSButton *button_at(CGFloat x, CGFloat y) {
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(x, y, 80, 30);
    return button;
}

static void test_positioned_order_of_native_windows(void) {
    CROrderView *content = view_at(0, 0, 200, 150, [NSColor whiteColor]);
    CROrderView *box = view_at(0, 0, 200, 150, [NSColor whiteColor]);
    NSButton *a = button_at(10, 10), *b = button_at(30, 20), *c = button_at(50, 30);
    NSWindow *window = show_window(content);
    [content addSubview:a];
    [content addSubview:b];
    pump();
    ASSERT_TRUE(hwnd_of(a) && hwnd_of(b));
    ASSERT_TRUE(window_above(b, a));
    [content addSubview:b positioned:NSWindowBelow relativeTo:a];
    pump();
    ASSERT_TRUE(window_above(a, b));
    /* one which gets its window only now goes where the view is */
    [content addSubview:c positioned:NSWindowBelow relativeTo:nil];
    pump();
    ASSERT_TRUE(window_above(a, b));
    ASSERT_TRUE(window_above(b, c));
    /* the windows inside a view move with it */
    [content addSubview:box positioned:NSWindowBelow relativeTo:nil];
    [box addSubview:b];
    pump();
    ASSERT_TRUE(window_above(a, b));
    ASSERT_TRUE(window_above(c, b));
    [content addSubview:box positioned:NSWindowAbove relativeTo:nil];
    pump();
    ASSERT_TRUE(window_above(b, a));
    ASSERT_TRUE(window_above(b, c));
    [window close];
}

#endif

/* --- Frames --- */

static void test_set_frame_size_places_the_view_again(void) {
    CROrderView *content = view_at(0, 0, 300, 200, [NSColor whiteColor]);
    CROrderView *child = view_at(10, 20, 50, 40, [NSColor redColor]);
    NSWindow *window = show_window(content);
    [content addSubview:child];
    pump();
    [child setFrameSize:NSMakeSize(80, 60)];
    ASSERT_SIZE(child.frame.size, 80, 60);
    pump();
    ASSERT_SIZE(child.bounds.size, 80, 60);
    ASSERT_AT(child, 10, 20);
    [window close];
}

static void test_set_frame_of_a_nested_view_places_it_again(void) {
    CROrderView *content = view_at(0, 0, 300, 200, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 30, 200, 150, [NSColor whiteColor]);
    CROrderView *child = view_at(10, 10, 50, 40, [NSColor redColor]);
    NSWindow *window = show_window(content);
    [content addSubview:box];
    [box addSubview:child];
    pump();
    [child setFrameSize:NSMakeSize(80, 60)];
    pump();
    ASSERT_SIZE(child.bounds.size, 80, 60);
    ASSERT_AT(child, 30, 40);
    child.frame = NSMakeRect(40, 50, 30, 20);
    pump();
    ASSERT_SIZE(child.bounds.size, 30, 20);
    ASSERT_AT(child, 60, 80);
    [window close];
}

static void test_set_frame_origin_moves_the_view(void) {
    CROrderView *content = view_at(0, 0, 300, 200, [NSColor whiteColor]);
    CROrderView *child = view_at(10, 20, 50, 40, [NSColor redColor]);
    NSWindow *window = show_window(content);
    [content addSubview:child];
    pump();
    ASSERT_TRUE([child respondsToSelector:@selector(setFrameOrigin:)]);
    [child setFrameOrigin:NSMakePoint(100, 80)];
    ASSERT_DOUBLE_EQ(child.frame.origin.x, 100, 0.5);
    ASSERT_DOUBLE_EQ(child.frame.origin.y, 80, 0.5);
    pump();
    ASSERT_SIZE(child.bounds.size, 50, 40);
    ASSERT_AT(child, 100, 80);
    [window close];
}

/* A box of 200x150 with a view which fills it (with one which follows its width inside), one which stays at the top
   right and one without a mask */
static void autoresizing_tree(NSView *box, NSView **filling, NSView **inner, NSView **corner, NSView **fixed) {
    *filling = view_at(10, 10, 180, 130, [NSColor redColor]);
    (*filling).autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    *inner = view_at(5, 5, 100, 20, [NSColor blueColor]);
    (*inner).autoresizingMask = NSViewWidthSizable;
    *corner = view_at(150, 110, 40, 30, [NSColor greenColor]);
    (*corner).autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    *fixed = view_at(2, 3, 20, 25, [NSColor blackColor]);
    [box addSubview:*filling];
    [*filling addSubview:*inner];
    [box addSubview:*corner];
    [box addSubview:*fixed];
}

static void test_set_frame_size_autoresizes_the_subviews(void) {
    CROrderView *content = view_at(0, 0, 400, 300, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 30, 200, 150, [NSColor whiteColor]);
    NSView *filling, *inner, *corner, *fixed;
    ASSERT_TRUE(box.autoresizesSubviews);
    autoresizing_tree(box, &filling, &inner, &corner, &fixed);
    NSWindow *window = show_window(content);
    [content addSubview:box];
    pump();
    [box setFrameSize:NSMakeSize(240, 180)];
    /* at once, as in AppKit */
    ASSERT_SIZE(filling.frame.size, 220, 160);
    ASSERT_SIZE(inner.frame.size, 140, 20);
    ASSERT_DOUBLE_EQ(corner.frame.origin.x, 190, 0.5);
    ASSERT_DOUBLE_EQ(corner.frame.origin.y, 140, 0.5);
    pump();
    ASSERT_SIZE(box.bounds.size, 240, 180);
    ASSERT_SIZE(filling.bounds.size, 220, 160);
    ASSERT_SIZE(inner.bounds.size, 140, 20);
    ASSERT_SIZE(corner.bounds.size, 40, 30);
    ASSERT_AT(filling, 30, 40);
    ASSERT_AT(inner, 35, 45);
    ASSERT_AT(corner, 210, 170);
    ASSERT_AT(fixed, 22, 33);

    /* and back with -setFrame: */
    box.frame = NSMakeRect(20, 30, 200, 150);
    pump();
    ASSERT_SIZE(filling.bounds.size, 180, 130);
    ASSERT_SIZE(inner.bounds.size, 100, 20);
    ASSERT_AT(corner, 170, 140);
    ASSERT_AT(fixed, 22, 33);
    [window close];
}

static void test_no_autoresizing_without_autoresizes_subviews(void) {
    CROrderView *content = view_at(0, 0, 400, 300, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 30, 200, 150, [NSColor whiteColor]);
    NSView *filling, *inner, *corner, *fixed;
    autoresizing_tree(box, &filling, &inner, &corner, &fixed);
    box.autoresizesSubviews = NO;
    NSWindow *window = show_window(content);
    [content addSubview:box];
    pump();
    [box setFrameSize:NSMakeSize(240, 180)];
    pump();
    ASSERT_SIZE(filling.bounds.size, 180, 130);
    ASSERT_AT(filling, 30, 40);
    ASSERT_AT(corner, 170, 140);
    [window close];
}

/* The window's content grows first (the layout applies the masks), then the program sizes a view: its subviews change
   by the same amount once, not twice */
static void test_set_frame_size_of_a_content_view_without_a_window(void) {
    CROrderView *box = view_at(0, 0, 200, 150, [NSColor whiteColor]);
    NSView *filling, *inner, *corner, *fixed;
    autoresizing_tree(box, &filling, &inner, &corner, &fixed);
    [box setFrameSize:NSMakeSize(240, 180)];
    ASSERT_SIZE(filling.frame.size, 220, 160);
    NSWindow *window = show_window(box);
    ASSERT_SIZE(filling.bounds.size, 220, 160);
    [window setContentSize:NSMakeSize(300, 200)];
    pump();
    ASSERT_SIZE(filling.bounds.size, 280, 180);
    ASSERT_SIZE(inner.bounds.size, 200, 20);
    [window close];
}

/* --- What a view is told when it moves --- */

static BOOL strings_equal(NSArray<NSString *> *a, NSArray<NSString *> *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i] isEqual:b[i]]) return NO;
    }
    return YES;
}

@interface CRMoveView : NSView {
@public
    NSMutableArray<NSString *> *log;
    NSWindow *windowAtWill;
}
@end

@implementation CRMoveView
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [log addObject:newWindow ? @"will-window" : @"will-nil"];
    windowAtWill = self.window;
}
- (void)viewDidMoveToWindow {
    [log addObject:self.window ? @"did-window" : @"did-nil"];
}
- (void)viewDidMoveToSuperview {
    [log addObject:self.superview ? @"did-superview" : @"did-no-superview"];
}
- (void)didAddSubview:(NSView *)subview {
    [log addObject:@"added"];
}
@end

static void test_views_are_told_of_their_window_and_superview(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    CRMoveView *outer = [[CRMoveView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    CRMoveView *inner = [[CRMoveView alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    outer->log = [NSMutableArray array];
    inner->log = [NSMutableArray array];

    [outer addSubview:inner]; /* no window yet: only the superview changes */
    ASSERT_TRUE(strings_equal(inner->log, @[ @"did-superview" ]));
    ASSERT_TRUE(strings_equal(outer->log, @[ @"added" ]));
    [outer->log removeAllObjects];
    [inner->log removeAllObjects];

    [window.contentView addSubview:outer]; /* the subtree comes into the window: the outer one first */
    ASSERT_TRUE(strings_equal(outer->log, @[ @"will-window", @"did-superview", @"did-window" ]));
    ASSERT_TRUE(strings_equal(inner->log, @[ @"will-window", @"did-window" ]));
    ASSERT_TRUE(outer->windowAtWill == nil); /* (it is told before the window is set) */
    ASSERT_TRUE(inner.window == window);
    [outer->log removeAllObjects];
    [inner->log removeAllObjects];

    [outer removeFromSuperview];
    ASSERT_TRUE(strings_equal(outer->log, @[ @"will-nil", @"did-no-superview", @"did-nil" ]));
    ASSERT_TRUE(strings_equal(inner->log, @[ @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(inner.window == nil);
    [window close];
}

void run_view_order_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_views_are_told_of_their_window_and_superview);
    RUN_TEST(test_positioned_order_of_new_and_of_added_subviews);
    RUN_TEST(test_positioned_order_from_another_superview);
    RUN_TEST(test_positioned_order_in_hit_testing);
#ifdef _WIN32
    RUN_TEST(test_positioned_order_is_painted);
    RUN_TEST(test_positioned_order_of_native_windows);
#endif
    RUN_TEST(test_set_frame_size_places_the_view_again);
    RUN_TEST(test_set_frame_of_a_nested_view_places_it_again);
    RUN_TEST(test_set_frame_origin_moves_the_view);
    RUN_TEST(test_set_frame_size_autoresizes_the_subviews);
    RUN_TEST(test_no_autoresizing_without_autoresizes_subviews);
    RUN_TEST(test_set_frame_size_of_a_content_view_without_a_window);
}
