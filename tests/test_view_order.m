/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The order of sibling views (-addSubview:positioned:relativeTo:) in subviews, hit testing, the widgets and, on
 * Windows, what is painted and the native windows; and frames set by the program (-setFrame:, -setFrameSize:,
 * -setFrameOrigin:): the view is placed again and its subviews follow their autoresizing masks. And how the layer of a
 * view shows with what the view draws and with its subviews.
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
#import "../ApeKitten/AppKit/_CRView.h"
#import "../ApeKitten/AppKit/_CRWindow.h"
#import <QuartzCore/QuartzCore.h>
#import "render_view.h"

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

    [window.contentView addSubview:outer]; /* the subtree comes into the window */
    ASSERT_TRUE(strings_equal(outer->log, @[ @"did-superview", @"will-window", @"did-window" ]));
    ASSERT_TRUE(strings_equal(inner->log, @[ @"will-window", @"did-window" ]));
    ASSERT_TRUE(outer->windowAtWill == nil); /* (it is told before the window is set) */
    ASSERT_TRUE(inner.window == window);
    [outer->log removeAllObjects];
    [inner->log removeAllObjects];

    [outer removeFromSuperview];
    ASSERT_TRUE(strings_equal(outer->log, @[ @"did-no-superview", @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(strings_equal(inner->log, @[ @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(inner.window == nil);
    [window close];
}

/* Writes what it is told into a log which it has together with others, with its name and the window it is in then */
@interface CRNamedView : NSView {
@public
    NSMutableString *log;
    NSString *name;
    void (^atWill)(void);
}
@end

@implementation CRNamedView
- (void)tell:(NSString *)what {
    [log appendFormat:@"%@.%@(%@) ", name, what, self.window ? @"W" : @"-"];
}
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    (void)newWindow;
    [self tell:@"will"];
    if (atWill) atWill();
}
- (void)viewDidMoveToWindow { [self tell:@"did"]; }
- (void)viewDidMoveToSuperview { [self tell:@"super"]; }
@end

static CRNamedView *named_view(NSString *name, NSMutableString *log) {
    CRNamedView *view = [[CRNamedView alloc] initWithFrame:NSMakeRect(0, 0, 60, 40)];
    view->name = name;
    view->log = log;
    return view;
}

/* The log since the last time is this one */
static BOOL logged(NSMutableString *log, NSString *expected) {
    BOOL same = [log isEqualToString:expected];
    if (!same) fprintf(stderr, "  logged: %s\n", log.UTF8String);
    [log setString:@""];
    return same;
}

/* The order and the window at each call as measured on macOS */
static void test_views_are_told_of_their_window_in_appkits_order(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = window.contentView;
    NSMutableString *log = [NSMutableString string];
    CRNamedView *o = named_view(@"o", log), *m = named_view(@"m", log);
    CRNamedView *a = named_view(@"a", log), *b = named_view(@"b", log);
    [o addSubview:m];
    [m addSubview:a];
    [m addSubview:b];
    [log setString:@""];

    NSString *arrives = @"o.super(-) o.will(-) m.will(-) a.will(-) a.did(W) b.will(-) b.did(W) m.did(W) o.did(W) ";
    NSString *leaves = @"o.super(W) o.will(W) m.will(W) a.will(W) a.did(-) b.will(W) b.did(-) m.did(-) o.did(-) ";
    [content addSubview:o];
    ASSERT_TRUE(logged(log, arrives));
    [o removeFromSuperview];
    ASSERT_TRUE(logged(log, leaves));
    window.contentView = o;
    ASSERT_TRUE(logged(log, arrives));
    window.contentView = content;
    ASSERT_TRUE(logged(log, leaves));

    /* a view which takes a subview out, or gets one, while it is told */
    __weak CRNamedView *weakM = m, *weakB = b;
    CRNamedView *c = named_view(@"c", log);
    m->atWill = ^{
        [weakB removeFromSuperview];
        [weakM addSubview:c];
    };
    [content addSubview:o];
    m->atWill = nil;
    ASSERT_TRUE(logged(log, @"o.super(-) o.will(-) m.will(-) b.super(-) c.super(-) a.will(-) a.did(W) c.will(-) "
                             "c.did(W) m.did(W) o.did(W) "));
    ASSERT_TRUE(b.window == nil && c.window == window && m.window == window);
    [o removeFromSuperview];
    [log setString:@""];

    /* a view which leaves while it is told that it arrives */
    __weak CRNamedView *weakO = o;
    o->atWill = ^{
        weakO.superview ? [weakO removeFromSuperview] : (void)0;
    };
    [content addSubview:o];
    o->atWill = nil;
    ASSERT_TRUE(logged(log, @"o.super(-) o.will(-) o.super(-) "));
    ASSERT_TRUE(o.window == nil && a.window == nil);
    [content addSubview:o];
    ASSERT_TRUE(o.window == window && a.window == window);
    [window close];
}

static CRMoveView *told_view(void) {
    CRMoveView *view = [[CRMoveView alloc] initWithFrame:NSMakeRect(0, 0, 60, 40)];
    view->log = [NSMutableArray array];
    return view;
}

/* The view was told these since the last time */
static BOOL was_told(CRMoveView *view, NSArray<NSString *> *calls) {
    BOOL same = strings_equal(view->log, calls);
    if (!same) fprintf(stderr, "  told: %s\n", [[view->log componentsJoinedByString:@" "] UTF8String]);
    [view->log removeAllObjects];
    return same;
}

static NSWindow *plain_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

/* Tells all of a move, with the window (1, 2 or none) and the superview which it has then */
static __weak NSWindow *g_first, *g_second;

static NSString *window_name(NSWindow *window) {
    return !window ? @"-" : window == g_first ? @"1" : window == g_second ? @"2" : @"?";
}

@interface CRToldView : NSView {
@public
    NSMutableString *log;
    NSString *name;
}
@end

static NSString *view_name(NSView *view) {
    return !view ? @"-" : [view isKindOfClass:[CRToldView class]] ? ((CRToldView *)view)->name : @"x";
}

@implementation CRToldView
- (void)tell:(NSString *)what {
    [log appendFormat:@"%@.%@(%@%@) ", name, what, window_name(self.window), view_name(self.superview)];
}
- (void)viewWillMoveToSuperview:(NSView *)newSuperview {
    [super viewWillMoveToSuperview:newSuperview];
    [self tell:[@"willSuper:" stringByAppendingString:view_name(newSuperview)]];
}
- (void)viewDidMoveToSuperview { [self tell:@"didSuper"]; }
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    [self tell:[@"will:" stringByAppendingString:window_name(newWindow)]];
}
- (void)viewDidMoveToWindow { [self tell:@"did"]; }
- (void)willRemoveSubview:(NSView *)subview {
    [super willRemoveSubview:subview];
    [self tell:[@"loses:" stringByAppendingString:view_name(subview)]];
}
@end

@interface CRToldController : NSViewController
@end

@implementation CRToldController
- (void)viewWillAppear { [(CRToldView *)self.view tell:@"+"]; }
- (void)viewDidAppear { [(CRToldView *)self.view tell:@"++"]; }
- (void)viewWillDisappear { [(CRToldView *)self.view tell:@"-"]; }
- (void)viewDidDisappear { [(CRToldView *)self.view tell:@"--"]; }
@end

static CRToldView *all_told_view(NSString *name, NSMutableString *log) {
    CRToldView *view = [[CRToldView alloc] initWithFrame:NSMakeRect(0, 0, 60, 40)];
    view->name = name;
    view->log = log;
    return view;
}

/* A view which goes from one superview to another is told once, from window to window (the order, the windows and the
   superviews at each call as measured on macOS) */
static void test_views_move_directly_between_superviews(void) {
    NSWindow *one = plain_window(), *two = plain_window();
    g_first = one;
    g_second = two;
    NSMutableString *log = [NSMutableString string];
    CRToldView *p = all_told_view(@"p", log), *q = all_told_view(@"q", log), *r = all_told_view(@"r", log);
    CRToldView *v = all_told_view(@"v", log), *i = all_told_view(@"i", log), *o = all_told_view(@"o", log);
    [one.contentView addSubview:p];
    [one.contentView addSubview:q];
    [two.contentView addSubview:r];
    [log setString:@""];

    [v addSubview:i];
    ASSERT_TRUE(logged(log, @"i.willSuper:v(--) i.didSuper(-v) "));
    [p addSubview:v];
    ASSERT_TRUE(logged(log, @"v.willSuper:p(--) v.didSuper(-p) v.will:1(-p) i.will:1(-v) i.did(1v) v.did(1p) "));
    [q addSubview:v]; /* in the same window: told of it all the same */
    ASSERT_TRUE(logged(log, @"v.willSuper:q(1p) p.loses:v(1x) v.didSuper(1q) v.will:1(1q) i.will:1(1v) i.did(1v) "
                             "v.did(1q) "));
    [r addSubview:v positioned:NSWindowBelow relativeTo:nil];
    ASSERT_TRUE(logged(log, @"v.willSuper:r(1q) q.loses:v(1x) v.didSuper(1r) v.will:2(1r) i.will:2(1v) i.did(2v) "
                             "v.did(2r) "));
    ASSERT_TRUE(p.subviews.count == 0 && q.subviews.count == 0 && r.subviews.count == 1);
    [o addSubview:v]; /* out of the window */
    ASSERT_TRUE(logged(log, @"v.willSuper:o(2r) r.loses:v(2x) v.didSuper(2o) v.will:-(2o) i.will:-(2v) i.did(-v) "
                             "v.did(-o) "));
    [p addSubview:v];
    ASSERT_TRUE(logged(log, @"v.willSuper:p(-o) o.loses:v(--) v.didSuper(-p) v.will:1(-p) i.will:1(-v) i.did(1v) "
                             "v.did(1p) "));
    [v removeFromSuperview];
    ASSERT_TRUE(logged(log, @"v.willSuper:-(1p) p.loses:v(1x) v.didSuper(1-) v.will:-(1-) i.will:-(1v) i.did(-v) "
                             "v.did(--) "));

    one.contentView = v;
    [log setString:@""];
    two.contentView = v;
    ASSERT_TRUE(logged(log, @"r.will:-(2x) r.did(-x) v.willSuper:x(1x) v.didSuper(1x) v.will:2(1x) i.will:2(1v) i.did(2v) "
                             "v.did(2x) "));
    ASSERT_TRUE(one.contentView == nil && two.contentView == v);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    one.contentView = scroll;
    [log setString:@""];
    scroll.documentView = v;
    ASSERT_TRUE(logged(log, @"v.willSuper:x(2x) v.didSuper(2x) v.will:1(2x) i.will:1(2v) i.did(1v) v.did(1x) "));
    ASSERT_TRUE(two.contentView == nil && v.superview == scroll.contentView);
    [one close];
    [two close];
}

@interface CRScaledView : CRToldView
@end

@implementation CRScaledView
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self tell:@"scale"];
}
@end

static CRScaledView *scaled_view(NSString *name, NSMutableString *log) {
    CRScaledView *view = [[CRScaledView alloc] initWithFrame:NSMakeRect(0, 0, 60, 40)];
    view->name = name;
    view->log = log;
    return view;
}

/* A view hears of the scale factor each time it comes into a window, after everything was told of the window; not when
   it moves in the window or leaves it (measured on macOS) */
static void test_views_hear_of_the_scale_when_they_come_into_a_window(void) {
    NSWindow *one = plain_window(), *two = plain_window();
    g_first = one;
    g_second = two;
    NSMutableString *log = [NSMutableString string];
    CRToldView *p = all_told_view(@"p", log), *q = all_told_view(@"q", log), *r = all_told_view(@"r", log);
    CRScaledView *v = scaled_view(@"v", log), *i = scaled_view(@"i", log);
    [one.contentView addSubview:p];
    [one.contentView addSubview:q];
    [two.contentView addSubview:r];
    [v addSubview:i];
    [log setString:@""];

    [p addSubview:v];
    ASSERT_TRUE(logged(log, @"v.willSuper:p(--) v.didSuper(-p) v.will:1(-p) i.will:1(-v) i.did(1v) v.did(1p) "
                             "v.scale(1p) i.scale(1v) "));
    [q addSubview:v];
    ASSERT_TRUE([log containsString:@"v.did(1q)"] && ![log containsString:@"scale"]);
    [log setString:@""];
    [r addSubview:v];
    ASSERT_TRUE([log hasSuffix:@"i.did(2v) v.did(2r) v.scale(2r) i.scale(2v) "]);
    [log setString:@""];
    [v removeFromSuperview];
    ASSERT_TRUE(![log containsString:@"scale"]);
    [log setString:@""];
    one.contentView = v;
    ASSERT_TRUE([log hasSuffix:@"v.scale(1x) i.scale(1v) "]);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    scroll.documentView = v;
    [log setString:@""];
    [r addSubview:scroll];
    ASSERT_TRUE([log hasSuffix:@"v.scale(2x) i.scale(2v) "]);
    [one close];
    [two close];
}

/* A subview which is added again stays what it is when it is the last one, and is told nothing; else it goes to the top
   and is told of a move, but keeps its constraints and the focus (measured on macOS) */
static void test_adding_a_subview_again(void) {
    NSWindow *window = plain_window();
    g_first = window;
    g_second = nil;
    [window orderFront:nil];
    pump();
    NSMutableString *log = [NSMutableString string];
    CRToldView *p = all_told_view(@"p", log), *v = all_told_view(@"v", log), *z = all_told_view(@"z", log);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
    [window.contentView addSubview:p];
    [v addSubview:field];
    [p addSubview:v];
    NSLayoutConstraint *constraint = [v.widthAnchor constraintLessThanOrEqualToAnchor:p.widthAnchor];
    constraint.active = YES;
    [window makeFirstResponder:field];
    [log setString:@""];

    [p addSubview:v];
    ASSERT_TRUE(logged(log, @""));
    [p addSubview:z];
    [log setString:@""];
    [p addSubview:v positioned:NSWindowBelow relativeTo:z];
    ASSERT_TRUE(logged(log, @""));
    ASSERT_ORDER(p, v, z);
    [p addSubview:v];
    ASSERT_TRUE(logged(log, @"v.willSuper:p(1p) p.loses:v(1x) v.didSuper(1p) v.will:1(1p) v.did(1p) "));
    ASSERT_ORDER(p, z, v);
    ASSERT_TRUE(constraint.active && [p->_layoutConstraints containsObject:constraint]);
    ASSERT_TRUE(window.firstResponder == field);
    [window close];
}

/* A controller is told that its view will appear or disappear between the superview and the window */
static void test_controllers_are_told_after_the_superview(void) {
    NSWindow *one = plain_window(), *two = plain_window();
    g_first = one;
    g_second = two;
    [one orderFront:nil];
    [two orderFront:nil];
    pump();
    NSMutableString *log = [NSMutableString string];
    CRToldView *p = all_told_view(@"p", log), *q = all_told_view(@"q", log), *r = all_told_view(@"r", log);
    CRToldView *v = all_told_view(@"v", log), *i = all_told_view(@"i", log);
    CRToldController *outer = [[CRToldController alloc] init], *inner = [[CRToldController alloc] init];
    outer.view = v;
    inner.view = i;
    [v addSubview:i];
    [one.contentView addSubview:p];
    [one.contentView addSubview:q];
    [two.contentView addSubview:r];
    [log setString:@""];

    [p addSubview:v];
    ASSERT_TRUE(logged(log, @"v.willSuper:p(--) v.didSuper(-p) v.+(-p) v.will:1(-p) i.+(-v) i.will:1(-v) i.did(1v) "
                             "v.did(1p) "));
    pump();
    ASSERT_TRUE(logged(log, @"i.++(1v) v.++(1p) "));
    [q addSubview:v]; /* it can be seen before and after */
    pump();
    ASSERT_TRUE(logged(log, @"v.willSuper:q(1p) p.loses:v(1x) v.didSuper(1q) v.will:1(1q) i.will:1(1v) i.did(1v) "
                             "v.did(1q) "));
    [r addSubview:v];
    ASSERT_TRUE(logged(log, @"v.willSuper:r(1q) q.loses:v(1x) v.didSuper(1r) v.-(1r) v.--(1r) v.+(1r) v.will:2(1r) "
                             "i.-(1v) i.--(1v) i.+(1v) i.will:2(1v) i.did(2v) v.did(2r) "));
    pump();
    ASSERT_TRUE(logged(log, @"i.++(2v) v.++(2r) "));
    [v removeFromSuperview];
    pump();
    ASSERT_TRUE(logged(log, @"v.willSuper:-(2r) r.loses:v(2x) v.didSuper(2-) v.-(2-) v.will:-(2-) i.-(2v) i.will:-(2v) "
                             "i.did(-v) i.--(-v) v.did(--) v.--(--) "));

    p.hidden = YES;
    [p addSubview:v];
    pump();
    ASSERT_TRUE(logged(log, @"v.willSuper:p(--) v.didSuper(-p) v.will:1(-p) i.will:1(-v) i.did(1v) v.did(1p) "));
    [q addSubview:v];
    ASSERT_TRUE([log containsString:@"v.+("] && [log containsString:@"i.++("] && ![log containsString:@".-"]);
    [log setString:@""];
    [p addSubview:v];
    ASSERT_TRUE([log containsString:@"v.-("] && [log containsString:@"i.--("] && ![log containsString:@".+"]);
    [log setString:@""];

    [q addSubview:v];
    pump();
    [log setString:@""];
    two.contentView = v;
    two.contentView = nil;
    [log setString:@""];
    two.contentView = v;
    pump();
    [log setString:@""];
    two.contentView = nil;
    ASSERT_TRUE(logged(log, @"v.willSuper:-(2x) v.didSuper(2-) v.-(2-) v.will:-(2-) i.-(2v) i.will:-(2v) i.did(-v) "
                             "i.--(-v) v.did(--) v.--(--) "));
    [one close];
    [two close];
}

/* The content view of a window comes out of where it was before: a view, a scroll view or another window; and a content
   view which goes elsewhere leaves its window without one (measured on macOS) */
static void test_content_view_leaves_where_it_was(void) {
#ifndef _WIN32
    cr_test_count_messages(G_LOG_LEVEL_CRITICAL);
#endif
    NSWindow *a = plain_window(), *b = plain_window();
    [a orderFront:nil];
    [b orderFront:nil];
    pump();
    CRMoveView *outer = told_view(), *view = told_view(), *inner = told_view();
    [outer addSubview:view];
    [view addSubview:inner];
    [a.contentView addSubview:outer];
    [view->log removeAllObjects];

    b.contentView = view; /* out of a view in the other window */
    pump();
    ASSERT_EQ(outer.subviews.count, 0);
    ASSERT_TRUE(b.contentView == view && view.window == b && inner.window == b && outer.window == a);
    ASSERT_TRUE(was_told(view, @[ @"did-superview", @"will-window", @"did-window" ]));

    a.contentView = view; /* from window to window */
    pump();
    ASSERT_TRUE(b.contentView == nil);
    ASSERT_TRUE(a.contentView == view && view.window == a && inner.window == a);

    CRMoveView *host = told_view();
    b.contentView = host;
    [host addSubview:view]; /* into a view */
    pump();
    ASSERT_TRUE(a.contentView == nil);
    ASSERT_TRUE(view.superview == host && view.window == b);

    b.contentView = view; /* out of the old content of the same window */
    pump();
    ASSERT_EQ(host.subviews.count, 0);
    ASSERT_TRUE(b.contentView == view && view.window == b && host.window == nil);

    [view->log removeAllObjects];
    [inner->log removeAllObjects];
    [view removeFromSuperview];
    pump();
    ASSERT_TRUE(b.contentView == nil && view.window == nil && view.superview == nil);
    ASSERT_TRUE(was_told(view, @[ @"did-no-superview", @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(was_told(inner, @[ @"will-nil", @"did-nil" ]));

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    scroll.documentView = view;
    b.contentView = view; /* out of a scroll view */
    pump();
    ASSERT_TRUE(scroll.documentView == nil && view.window == b);
    [a close];
    [b close];
    pump();
#ifndef _WIN32
    ASSERT_EQ(cr_test_counted_messages(), 0);
#endif
}

/* The document of a scroll view, the views in it, the clip view and the header of a table are told of the window which
   the scroll view comes into or leaves */
static void test_documents_are_told_of_their_window(void) {
    NSWindow *window = plain_window();
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    CRMoveView *document = told_view(), *inner = told_view(), *next = told_view();
    [document addSubview:inner];
    [inner->log removeAllObjects];
    [document->log removeAllObjects];
    scroll.documentView = document;
    ASSERT_TRUE(was_told(document, @[ @"did-superview" ]));

    [window.contentView addSubview:scroll];
    ASSERT_TRUE(was_told(document, @[ @"will-window", @"did-window" ]));
    ASSERT_TRUE(document->windowAtWill == nil);
    ASSERT_TRUE(was_told(inner, @[ @"will-window", @"did-window" ]));

    scroll.documentView = next; /* the old one leaves */
    ASSERT_TRUE(document.superview == nil && document.window == nil);
    ASSERT_TRUE(was_told(document, @[ @"did-no-superview", @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(was_told(inner, @[ @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(next.window == window);
    [next->log removeAllObjects];

    [scroll removeFromSuperview];
    ASSERT_TRUE(was_told(next, @[ @"will-nil", @"did-nil" ]));
    [next removeFromSuperview];
    ASSERT_TRUE(scroll.documentView == nil && next.superview == nil);

    /* a document which is a subview elsewhere comes out of there */
    [window.contentView addSubview:document];
    scroll.documentView = document;
    ASSERT_EQ(window.contentView.subviews.count, 0);
    ASSERT_TRUE(document.window == nil && scroll.documentView == document);

    /* the header of a table */
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    CRMoveView *inHeader = told_view(), *inTable = told_view();
    [table.headerView addSubview:inHeader];
    [table addSubview:inTable];
    scroll.documentView = table;
    [inHeader->log removeAllObjects];
    [inTable->log removeAllObjects];
    [window.contentView addSubview:scroll];
    ASSERT_TRUE(was_told(inHeader, @[ @"will-window", @"did-window" ]));
    ASSERT_TRUE(was_told(inTable, @[ @"will-window", @"did-window" ]));
    [scroll removeFromSuperview];
    ASSERT_TRUE(was_told(inHeader, @[ @"will-nil", @"did-nil" ]));
    ASSERT_TRUE(was_told(inTable, @[ @"will-nil", @"did-nil" ]));
    [window close];
}

/* The same for the views in the other containers; of a tab view only the page which shows is in the window */
static void test_views_in_containers_are_told_of_their_window(void) {
    NSWindow *window = plain_window();
    CRMoveView *view = told_view(), *hiddenPage = told_view();
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    for (NSView *container in @[ split, stack, box, tabs ]) {
        if (container == split) [split addArrangedSubview:view];
        else if (container == stack) [stack addArrangedSubview:view];
        else if (container == box) box.contentView = view;
        else {
            NSTabViewItem *first = [[NSTabViewItem alloc] initWithIdentifier:@"1"];
            NSTabViewItem *second = [[NSTabViewItem alloc] initWithIdentifier:@"2"];
            first.view = view;
            second.view = hiddenPage;
            [tabs addTabViewItem:first];
            [tabs addTabViewItem:second];
        }
        [view->log removeAllObjects];
        [window.contentView addSubview:container];
        ASSERT_TRUE(was_told(view, @[ @"will-window", @"did-window" ]));
        [container removeFromSuperview];
        ASSERT_TRUE(was_told(view, @[ @"will-nil", @"did-nil" ]));
    }
    ASSERT_EQ(hiddenPage->log.count, 0);
    [window close];
}

/* The content of a popover comes into a window when it is shown for the first time, stays there while the popover is
   closed, and leaves it for another content or with the popover (as measured on macOS) */
static void test_popover_content_is_told_of_its_window(void) {
#ifdef _WIN32 /* the popover has a window with a view around the content */
#define SUPER(name, window) name ".super(" window ") "
#else
#define SUPER(name, window) ""
#endif
    NSWindow *window = plain_window();
    [window orderFront:nil];
    pump();
    NSMutableString *log = [NSMutableString string];
    CRNamedView *c = named_view(@"c", log), *i = named_view(@"i", log), *n = named_view(@"n", log);
    CRNamedView *d = named_view(@"d", log);
    [c addSubview:i];
    [log setString:@""];
    @autoreleasepool {
        NSPopover *popover = [[NSPopover alloc] init];
        popover.animates = NO;
        popover.contentSize = NSMakeSize(80, 60);
        NSViewController *controller = [[NSViewController alloc] init], *other = [[NSViewController alloc] init];
        controller.view = c;
        other.view = d;
        popover.contentViewController = controller;
        NSRect at = NSMakeRect(10, 10, 10, 10);
        [popover showRelativeToRect:at ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
        ASSERT_TRUE(logged(log, @SUPER("c", "-") "c.will(-) i.will(-) i.did(W) c.did(W) "));
        pump();
        [c addSubview:n]; /* a view which is added there is told too */
        ASSERT_TRUE(logged(log, @"n.super(-) n.will(-) n.did(W) "));
        [n removeFromSuperview];
        ASSERT_TRUE(logged(log, @"n.super(W) n.will(W) n.did(-) "));

        [popover close];
        pump();
        [popover showRelativeToRect:at ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
        pump();
        [popover close];
        pump();
        ASSERT_TRUE(logged(log, @""));
        ASSERT_TRUE(c.window != nil);

        popover.contentViewController = other;
        [popover showRelativeToRect:at ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
        ASSERT_TRUE(logged(log, @SUPER("c", "W") "c.will(W) i.will(W) i.did(-) c.did(-) "
                                 SUPER("d", "-") "d.will(-) d.did(W) "));
        ASSERT_TRUE(c.window == nil && i.window == nil && d.window != nil);
        pump();
        [popover close];
        pump();
        popover = nil;
    }
    pump();
    ASSERT_TRUE(logged(log, @SUPER("d", "W") "d.will(W) d.did(-) "));
    ASSERT_TRUE(d.window == nil);
    [window close];
    pump();
#undef SUPER
}

@interface CRViewToolbarDelegate : NSObject <NSToolbarDelegate> {
@public
    NSDictionary<NSString *, NSView *> *views;
}
@end

@implementation CRViewToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"t", @"u" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"t" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)inserted {
    (void)toolbar;
    (void)inserted;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = views[identifier];
    return item;
}
@end

/* The view of a toolbar item comes into the window with its item and leaves it with the item or the toolbar. That the
   toolbar is built again in between (when the window is shown, and for another item) is nothing to be told of. */
static void test_toolbar_item_views_are_told_of_their_window(void) {
    NSWindow *window = plain_window();
    NSMutableString *log = [NSMutableString string];
    CRNamedView *t = named_view(@"t", log), *i = named_view(@"i", log), *u = named_view(@"u", log);
    [t addSubview:i];
    [log setString:@""];
    CRViewToolbarDelegate *delegate = [[CRViewToolbarDelegate alloc] init];
    delegate->views = @{ @"t" : t, @"u" : u };
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"told"];
    toolbar.delegate = delegate;
    window.toolbar = toolbar;
    ASSERT_TRUE(logged(log, @"t.super(-) t.will(-) i.will(-) i.did(W) t.did(W) "));
    ASSERT_TRUE(t.window == window && i.window == window);

    [window orderFront:nil];
    pump();
    window.toolbar = toolbar;
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    pump();
    ASSERT_TRUE(logged(log, @""));

    [toolbar insertItemWithItemIdentifier:@"u" atIndex:0];
    ASSERT_TRUE(logged(log, @"u.super(-) u.will(-) u.did(W) "));
    [toolbar removeItemAtIndex:1];
    ASSERT_TRUE(logged(log, @"t.will(W) i.will(W) i.did(-) t.did(-) "));
    ASSERT_TRUE(t.window == nil && i.window == nil && u.window == window);
    window.toolbar = nil;
    ASSERT_TRUE(logged(log, @"u.will(W) u.did(-) "));
    ASSERT_TRUE(u.window == nil);

    [window.contentView addSubview:t]; /* it is a view like any other again */
    ASSERT_TRUE(logged(log, @"t.super(-) t.will(-) i.will(-) i.did(W) t.did(W) "));
    [window close];
    pump();
}

/* The views of a hidden toolbar are in no window, but keep their superview; what is built meanwhile is told when it shows
   (measured on macOS) */
static void test_views_of_a_hidden_toolbar_are_in_no_window(void) {
    NSWindow *window = plain_window();
    g_first = window;
    g_second = nil;
    [window orderFront:nil];
    pump();
    NSMutableString *log = [NSMutableString string];
    CRScaledView *t = scaled_view(@"t", log), *i = scaled_view(@"i", log);
    CRToldView *u = all_told_view(@"u", log);
    [t addSubview:i];
    CRViewToolbarDelegate *delegate = [[CRViewToolbarDelegate alloc] init];
    delegate->views = @{ @"t" : t, @"u" : u };
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"hidden"];
    toolbar.delegate = delegate;
    window.toolbar = toolbar;
    [log setString:@""];

    toolbar.visible = NO;
    ASSERT_TRUE(logged(log, @"t.will:-(1x) i.will:-(1t) i.did(-t) t.did(-x) "));
    ASSERT_TRUE(t.window == nil && i.window == nil && t.superview != nil);
    toolbar.visible = NO;
    window.toolbar = toolbar; /* built again */
    pump();
    ASSERT_TRUE(logged(log, @""));
    toolbar.visible = YES;
    ASSERT_TRUE(logged(log, @"t.will:1(-x) i.will:1(-t) i.did(1t) t.did(1x) t.scale(1x) i.scale(1t) "));
    ASSERT_TRUE(t.window == window && i.window == window);

    toolbar.visible = NO;
    [log setString:@""];
    [toolbar insertItemWithItemIdentifier:@"u" atIndex:0];
    ASSERT_TRUE(![log containsString:@"will:"] && u.window == nil);
    [log setString:@""];
    toolbar.visible = YES;
    ASSERT_TRUE([log containsString:@"u.did(1x)"] && [log containsString:@"t.did(1x)"]);
    toolbar.visible = NO;
    [log setString:@""];
    window.toolbar = nil;
    ASSERT_TRUE(logged(log, @""));
    [window.contentView addSubview:t]; /* a view like any other */
    ASSERT_TRUE(t.window == window && i.window == window);
    [window close];
    pump();
}

/* The views in the toolbar and in a popover hear of a change of the scale factor as those in the content view do */
static void test_toolbar_and_popover_hear_of_another_scale(void) {
    NSWindow *window = plain_window();
    g_first = window;
    g_second = nil;
    NSMutableString *log = [NSMutableString string];
    CRScaledView *t = scaled_view(@"t", log), *i = scaled_view(@"i", log), *c = scaled_view(@"c", log);
    [t addSubview:i];
    CRViewToolbarDelegate *delegate = [[CRViewToolbarDelegate alloc] init];
    delegate->views = @{ @"t" : t };
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"scaled"];
    toolbar.delegate = delegate;
    window.toolbar = toolbar;
    [window orderFront:nil];
    pump();
    ASSERT_TRUE([log hasSuffix:@"t.scale(1x) i.scale(1t) "]); /* (it came into the window) */
    [log setString:@""];
    CGFloat scale = window.backingScaleFactor;
    [window _setBackingScaleFactorOverride:scale + 1];
    ASSERT_TRUE(logged(log, @"t.scale(1x) i.scale(1t) "));

    NSPopover *popover = [[NSPopover alloc] init];
    popover.animates = NO;
    popover.contentSize = NSMakeSize(80, 60);
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = c;
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(10, 10, 10, 10) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE([log containsString:@"c.scale("]); /* (it came into the window) */
    [log setString:@""];
    NSWindow *shows = c.window; /* (the popover may have a window of its own) */
    [shows _setBackingScaleFactorOverride:shows.backingScaleFactor + 1];
    ASSERT_TRUE([log containsString:@"c.scale("]);
    [popover close];
    pump();
    window.toolbar = nil;
    [log setString:@""];
    [window _setBackingScaleFactorOverride:scale + 5];
    ASSERT_TRUE(![log containsString:@"t.scale"]);
    [window close];
    pump();
}

@interface CRDocumentView : NSView {
@public
    int backingChanges, cursorResets;
}
@end

@implementation CRDocumentView
- (void)viewDidChangeBackingProperties { backingChanges++; }
- (void)resetCursorRects {
    cursorResets++;
    [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
}
@end

@interface CRDocumentController : NSViewController {
@public
    NSMutableString *log;
}
@end

@implementation CRDocumentController
- (void)viewWillAppear { [log appendString:@"+ "]; }
- (void)viewDidAppear { [log appendString:@"++ "]; }
- (void)viewWillDisappear { [log appendString:@"- "]; }
- (void)viewDidDisappear { [log appendString:@"-- "]; }
@end

/* What the window tells its views reaches the document of a scroll view and the views in it */
static void test_documents_are_told_what_the_other_views_are_told(void) {
    NSWindow *window = plain_window();
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    CRDocumentView *document = [[CRDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    CRDocumentView *inner = [[CRDocumentView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
    CRDocumentController *controller = [[CRDocumentController alloc] init];
    NSMutableString *log = controller->log = [NSMutableString string];
    controller.view = inner;
    [document addSubview:inner];
    scroll.documentView = document;
    [window.contentView addSubview:scroll];
    ASSERT_TRUE(logged(log, @""));

    [window orderFront:nil];
    pump();
    ASSERT_TRUE(logged(log, @"+ ++ "));
    scroll.hidden = YES;
    ASSERT_TRUE(logged(log, @"- -- "));
    scroll.hidden = NO;
    ASSERT_TRUE(logged(log, @"+ ++ "));
    [scroll removeFromSuperview];
    ASSERT_TRUE(logged(log, @"- -- "));
    [window.contentView addSubview:scroll];
    pump();
    ASSERT_TRUE(logged(log, @"+ ++ "));

    int documentChanges = document->backingChanges, innerChanges = inner->backingChanges;
    [window _setBackingScaleFactorOverride:window.backingScaleFactor + 1.0];
    ASSERT_EQ(document->backingChanges, documentChanges + 1);
    ASSERT_EQ(inner->backingChanges, innerChanges + 1);
    [window _setBackingScaleFactorOverride:0.0];

    NSPoint inInner = NSMakePoint(NSMidX(inner.frame), NSMidY(inner.frame));
    ASSERT_TRUE([inner _cursorAtPoint:inInner] == [NSCursor pointingHandCursor]);
    int resets = inner->cursorResets;
    [inner _cursorAtPoint:inInner];
    ASSERT_EQ(inner->cursorResets, resets); /* (the rects are kept) */
    [window resetCursorRects];
    [inner _cursorAtPoint:inInner];
    ASSERT_EQ(inner->cursorResets, resets + 1);

    [window orderOut:nil];
    ASSERT_TRUE(logged(log, @"- -- "));
    [window close];
}

/* The content view which is set again stays where it is (AppKit tells it nothing, measured) */
static void test_the_same_content_view_again_is_no_change(void) {
    NSWindow *window = plain_window();
    NSMutableString *log = [NSMutableString string];
    CRNamedView *o = named_view(@"o", log), *i = named_view(@"i", log);
    CRDocumentController *controller = [[CRDocumentController alloc] init];
    controller->log = log;
    controller.view = o;
    [o addSubview:i];
    window.contentView = o;
    [window orderFront:nil];
    pump();
    [log setString:@""];
    window.contentView = o;
    pump();
    ASSERT_TRUE(logged(log, @""));
    ASSERT_TRUE(window.contentView == o && o.superview != nil && o.window == window && i.window == window);
    window.contentView = nil;
    ASSERT_TRUE(window.contentView == nil && o.superview == nil && o.window == nil && i.window == nil);
    window.contentView = o;
    ASSERT_TRUE(window.contentView == o && i.window == window);
    [window close];
}

static void test_is_descendant_of(void) {
    NSWindow *window = plain_window();
    NSView *outer = told_view(), *document = told_view(), *inner = told_view();
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    [outer addSubview:scroll];
    [document addSubview:inner];
    scroll.documentView = document;
    window.contentView = outer;
    ASSERT_TRUE([outer isDescendantOf:outer]);
    ASSERT_TRUE([inner isDescendantOf:document] && [inner isDescendantOf:scroll.contentView]);
    ASSERT_TRUE([inner isDescendantOf:scroll] && [inner isDescendantOf:outer] && [inner isDescendantOf:outer.superview]);
    ASSERT_TRUE(![outer isDescendantOf:inner] && ![document isDescendantOf:inner]);
    [window close];
}

/* --- The layer of a view with what the view draws and its subviews: the colours are those of Core Animation --- */

/* The colour of the view's window content at a point from its top left */
static BOOL shows(NSView *content, int x, int y, unsigned colour) {
    CRRender r = render_view(content);
    unsigned p = render_pixel(r, x, y);
    render_free(r);
    if (render_colour_distance(p, colour) <= 6) return YES;
    fprintf(stderr, "  at %d,%d: %06x, expected %06x\n", x, y, p, colour);
    return NO;
}

#define ASSERT_SHOWS(content, x, y, colour) ASSERT_TRUE(shows((content), (x), (y), (colour)))

static CALayer *solid_layer(CGFloat x, CGFloat y, CGFloat w, CGFloat h, NSColor *colour) {
    CALayer *layer = [CALayer layer];
    layer.frame = CGRectMake(x, y, w, h);
    layer.backgroundColor = colour.CGColor;
    return layer;
}

@interface CROrderFlippedView : CROrderView
@end
@implementation CROrderFlippedView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    [fill setFill];
    [NSBezierPath fillRect:NSMakeRect(0, 0, 60, 30)]; /* the upper half */
}
@end

static void test_sublayers_lie_over_what_the_view_draws(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderView *up = view_at(20, 20, 60, 60, [NSColor redColor]);
    CROrderFlippedView *down = [[CROrderFlippedView alloc] initWithFrame:NSMakeRect(100, 20, 60, 60)];
    down->fill = [NSColor redColor];
    for (NSView *view in @[ up, down ]) {
        view.wantsLayer = YES;
        view.layer.backgroundColor = [NSColor blueColor].CGColor;
        [view.layer addSublayer:solid_layer(20, 10, 20, 30, [NSColor greenColor])];
        [content addSubview:view];
    }
    CROrderView *over = view_at(25, 15, 10, 10, [NSColor blackColor]);
    [up addSubview:over];
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 25, 25, 0xFF0000);
    ASSERT_SHOWS(content, 42, 65, 0x00FF00); /* (10 to 40 from below) */
    ASSERT_SHOWS(content, 42, 35, 0xFF0000);
    ASSERT_SHOWS(content, 50, 60, 0x000000); /* a subview is over the sublayers */
    ASSERT_SHOWS(content, 105, 45, 0xFF0000);
    ASSERT_SHOWS(content, 105, 55, 0x0000FF);
    ASSERT_SHOWS(content, 130, 35, 0x00FF00); /* (10 to 40 from above) */
    ASSERT_SHOWS(content, 130, 55, 0x00FF00);
    ASSERT_SHOWS(content, 130, 65, 0x0000FF);
    [window close];
}

static void test_layer_opacity_fades_the_subviews(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 20, 160, 60, [NSColor redColor]);
    CROrderView *sub = view_at(10, 10, 20, 40, [NSColor greenColor]);
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(60, 10, 80, 30);
    [box addSubview:sub];
    [box addSubview:button];
    [content addSubview:box];
    box.wantsLayer = YES;
    box.layer.opacity = 0.5f; /* before the window shows */
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 25, 50, 0xFF8080);
    ASSERT_SHOWS(content, 40, 50, 0x80FF80);
    sub.wantsLayer = YES;
    sub.layer.opacity = 0.5f;
    pump();
    ASSERT_SHOWS(content, 40, 50, 0xBFBF80);
    box.layer.opacity = 1;
    pump();
    ASSERT_SHOWS(content, 25, 50, 0xFF0000);
    ASSERT_SHOWS(content, 40, 50, 0x808000);
    /* nothing shows, but the views are not hidden */
    box.layer.opacity = 0;
    pump();
    ASSERT_SHOWS(content, 25, 50, 0xFFFFFF);
    ASSERT_SHOWS(content, 40, 50, 0xFFFFFF);
    ASSERT_SHOWS(content, 120, 55, 0xFFFFFF);
    ASSERT_TRUE(!box.hidden && [content hitTest:NSMakePoint(40, 50)] == sub);
#ifdef _WIN32
    ASSERT_TRUE(!IsWindowVisible(_cr_win32_view([button _peer])->hwnd));
#endif
    /* another layer has an opacity of its own, and no layer none */
    box.layer = solid_layer(0, 0, 160, 60, [NSColor blueColor]);
    pump();
    ASSERT_SHOWS(content, 25, 50, 0x0000FF);
#ifdef _WIN32
    ASSERT_TRUE(IsWindowVisible(_cr_win32_view([button _peer])->hwnd));
#endif
    box.layer.opacity = 0.5f;
    box.layer = nil;
    pump();
    ASSERT_SHOWS(content, 25, 50, 0xFF0000);
    [window close];
}

/* A hidden root layer hides what the view draws and the subviews. The view itself is not hidden, it is hit. */
static void test_hidden_layer_hides_the_view_and_its_subviews(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 20, 160, 60, [NSColor redColor]);
    CROrderView *sub = view_at(10, 10, 20, 40, [NSColor greenColor]);
    [box addSubview:sub];
    [content addSubview:box];
    box.wantsLayer = YES;
    box.layer.hidden = YES;
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 25, 50, 0xFFFFFF);
    ASSERT_SHOWS(content, 40, 50, 0xFFFFFF);
    ASSERT_TRUE(!box.hidden && [content hitTest:NSMakePoint(40, 50)] == sub);
    ASSERT_SIZE(box.frame.size, 160, 60);
    box.layer.hidden = NO;
    pump();
    ASSERT_SHOWS(content, 25, 50, 0xFF0000);
    ASSERT_SHOWS(content, 40, 50, 0x00FF00);
    box.layer.hidden = YES;
    pump();
    ASSERT_SHOWS(content, 25, 50, 0xFFFFFF);
    ASSERT_SHOWS(content, 40, 50, 0xFFFFFF);
    /* a layer which was let go has no say any more */
    CALayer *old = box.layer;
    box.layer = [CALayer layer];
    old.hidden = NO;
    old.hidden = YES;
    pump();
    ASSERT_SHOWS(content, 25, 50, 0xFFFFFF);
    ASSERT_SHOWS(content, 40, 50, 0x00FF00);
    [window close];
}

/* A layer which the program set is what the view shows, in place of what its drawRect: draws. The subviews show. */
static void test_set_layer_shows_in_place_of_what_the_view_draws(void) {
    for (int order = 0; order < 3; order++) {
        CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
        CROrderView *box = view_at(20, 20, 160, 60, [NSColor redColor]);
        CROrderView *sub = view_at(10, 10, 20, 40, [NSColor greenColor]);
        CALayer *set = solid_layer(0, 0, 160, 60, [NSColor blueColor]);
        [box addSubview:sub];
        [content addSubview:box];
        if (order == 1) box.wantsLayer = YES;
        if (order < 2) box.layer = set;
        if (order == 0) box.wantsLayer = YES;
        NSWindow *window = show_window(content);
        if (order == 2) { /* after the view was shown */
            ASSERT_SHOWS(content, 25, 50, 0xFF0000);
            box.layer = set;
            pump();
        }
        ASSERT_SHOWS(content, 25, 50, 0x0000FF);
        ASSERT_SHOWS(content, 40, 50, 0x00FF00);
        box.layer = set; /* the same again */
        pump();
        ASSERT_SHOWS(content, 25, 50, 0x0000FF);
        box.layer = nil;
        pump();
        ASSERT_SHOWS(content, 25, 50, 0xFF0000);
        ASSERT_SHOWS(content, 40, 50, 0x00FF00);
        box.wantsLayer = NO;
        box.wantsLayer = YES;
        ASSERT_TRUE(box.layer != nil && box.layer != set);
        box.layer = box.layer; /* the view's own */
        pump();
        ASSERT_SHOWS(content, 25, 50, 0xFF0000);
        [window close];
    }
}

/* What the view draws takes the place of the contents which the program gave to the view's own layer */
static void test_drawing_takes_the_place_of_the_layer_contents(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderFlippedView *drawn = [[CROrderFlippedView alloc] initWithFrame:NSMakeRect(20, 20, 60, 60)];
    drawn->fill = [NSColor redColor];
    NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(100, 20, 60, 60)];
    NSImage *picture = [NSImage imageWithSize:NSMakeSize(60, 60) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor greenColor] setFill];
        [NSBezierPath fillRect:rect];
        return YES;
    }];
    for (NSView *view in @[ drawn, plain ]) {
        view.wantsLayer = YES;
        view.layer.backgroundColor = [NSColor blueColor].CGColor;
        view.layer.contents = picture;
        [content addSubview:view];
    }
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 50, 35, 0xFF0000);
    ASSERT_SHOWS(content, 50, 65, 0x0000FF);
    ASSERT_SHOWS(content, 130, 35, 0x00FF00);
    ASSERT_SHOWS(content, 130, 65, 0x00FF00);
    [window close];
}

/* masksToBounds of a view's layer clips the subviews, and what is in them, to the layer with its round corners */
static void test_masks_to_bounds_clips_the_subviews(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 20, 100, 60, [NSColor redColor]);
    CROrderView *sub = view_at(0, 0, 100, 60, [NSColor greenColor]);
    [sub addSubview:view_at(0, 0, 140, 60, [NSColor blueColor])];
    [box addSubview:sub];
    [content addSubview:box];
    box.wantsLayer = YES;
    box.layer.cornerRadius = 20;
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 22, 22, 0x0000FF);
    ASSERT_SHOWS(content, 70, 50, 0x0000FF);
    box.layer.masksToBounds = YES;
    pump();
    ASSERT_SHOWS(content, 22, 22, 0xFFFFFF);
    ASSERT_SHOWS(content, 22, 77, 0xFFFFFF);
    ASSERT_SHOWS(content, 117, 22, 0xFFFFFF);
    ASSERT_SHOWS(content, 117, 77, 0xFFFFFF);
    ASSERT_SHOWS(content, 130, 50, 0xFFFFFF); /* the subview's subview is wider than the box */
    ASSERT_SHOWS(content, 22, 50, 0x0000FF);
    ASSERT_SHOWS(content, 70, 22, 0x0000FF);
    box.layer.cornerRadius = 0;
    pump();
    ASSERT_SHOWS(content, 22, 22, 0x0000FF);
    ASSERT_SHOWS(content, 130, 50, 0xFFFFFF);
    box.layer.cornerRadius = 20;
    box.layer.masksToBounds = NO;
    pump();
    ASSERT_SHOWS(content, 22, 22, 0x0000FF);
    [window close];
}

/* A subview which is larger than its view is drawn whole, and so is what sticks out of that one, unless a view around it
   clips (measured on macOS): with no layer, with one of its own and faded. A click beside the view does not reach it. */
static void test_a_subview_shows_outside_of_its_view(void) {
    for (int kind = 0; kind < 3; kind++) {
        CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
        CROrderView *box = view_at(60, 30, 40, 40, [NSColor redColor]);
        CROrderView *sub = view_at(-20, -10, 80, 60, [NSColor blueColor]);
        [sub addSubview:view_at(60, 20, 50, 20, [NSColor greenColor])];
        [box addSubview:sub];
        [content addSubview:box];
        if (kind == 1) {
            box.wantsLayer = YES;
            box.layer = [CALayer new];
            box.layer.masksToBounds = NO;
        }
        if (kind == 2) {
            box.wantsLayer = YES;
            box.layer.opacity = 0.5;
        }
        unsigned blue = kind == 2 ? 0x8080FF : 0x0000FF, green = kind == 2 ? 0x80FF80 : 0x00FF00;
        NSWindow *window = show_window(content);
        for (int pass = 0; pass < 2; pass++) {
            ASSERT_SHOWS(content, 80, 35, blue); /* in the box */
            ASSERT_SHOWS(content, 45, 50, blue); /* left of it, above, below and to the right */
            ASSERT_SHOWS(content, 80, 23, blue);
            ASSERT_SHOWS(content, 80, 77, blue);
            ASSERT_SHOWS(content, 115, 25, blue);
            ASSERT_SHOWS(content, 110, 50, green); /* what is in the subview, inside and outside of it */
            ASSERT_SHOWS(content, 140, 50, green);
            ASSERT_SHOWS(content, 160, 50, 0xFFFFFF);
            ASSERT_TRUE([content hitTest:NSMakePoint(115, 75)] == content);
            box.clipsToBounds = YES;
            pump();
            ASSERT_SHOWS(content, 80, 35, blue);
            ASSERT_SHOWS(content, 45, 50, 0xFFFFFF);
            ASSERT_SHOWS(content, 80, 23, 0xFFFFFF);
            ASSERT_SHOWS(content, 80, 77, 0xFFFFFF);
            ASSERT_SHOWS(content, 140, 50, 0xFFFFFF);
            box.clipsToBounds = NO;
            pump();
        }
        [window close];
    }
}

/* A subview which keeps its place shows whole outside of its view also after the view, or one around it, got another
   size, and after the view clipped for a while in between */
static void test_a_subview_shows_outside_of_a_resized_view(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    NSView *outer = [[NSView alloc] initWithFrame:NSMakeRect(60, 30, 60, 40)];
    CROrderView *box = view_at(0, 0, 40, 40, [NSColor redColor]);
    [box addSubview:view_at(-20, -10, 80, 60, [NSColor blueColor])];
    [outer addSubview:box];
    [content addSubview:outer];
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 45, 50, 0x0000FF);
    for (int step = 0; step < 4; step++) {
        if (step == 0) [box setFrameSize:NSMakeSize(50, 40)];
        if (step == 1) [outer setFrameSize:NSMakeSize(70, 40)];
        if (step == 2) box.clipsToBounds = YES;
        if (step == 2) pump();
        if (step == 2) [box setFrameSize:NSMakeSize(30, 40)];
        if (step == 3) box.clipsToBounds = NO;
        pump();
        ASSERT_SHOWS(content, 80, 50, 0x0000FF);
        unsigned outside = step == 2 ? 0xFFFFFF : 0x0000FF;
        ASSERT_SHOWS(content, 45, 50, outside); /* left of the view, above, below and right */
        ASSERT_SHOWS(content, 80, 23, outside);
        ASSERT_SHOWS(content, 80, 77, outside);
        ASSERT_SHOWS(content, 115, 50, outside);
    }
    [window close];
}

/* The shadow of a view's layer lies outside of the view (measured on macOS): under the views in it and beside it, its
   offset in the coordinates of the view. masksToBounds cuts it off. */
static void test_the_shadow_of_a_layer_shows_outside_of_the_view(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
        CROrderView *box = [[flipped ? [CROrderFlippedView class] : [CROrderView class] alloc]
            initWithFrame:NSMakeRect(60, 30, 40, 40)];
        box->fill = [NSColor redColor];
        [content addSubview:view_at(20, 0, 20, 100, [NSColor greenColor])];
        [content addSubview:box];
        [content addSubview:view_at(110, 0, 20, 100, [NSColor greenColor])];
        box.wantsLayer = YES;
        box.layer.backgroundColor = [NSColor redColor].CGColor;
        box.layer.shadowColor = [NSColor blueColor].CGColor;
        box.layer.shadowOpacity = 1;
        box.layer.shadowRadius = 0;
        box.layer.shadowOffset = CGSizeMake(0, 15);
        int beside = flipped ? 80 : 20, other = 100 - beside;
        NSWindow *window = show_window(content);
        ASSERT_SHOWS(content, 80, 50, 0xFF0000);
        ASSERT_SHOWS(content, 80, beside, 0x0000FF);
        ASSERT_SHOWS(content, 80, other, 0xFFFFFF);
        box.layer.shadowOffset = CGSizeMake(20, 0);
        pump();
        ASSERT_SHOWS(content, 80, beside, 0xFFFFFF);
        ASSERT_SHOWS(content, 105, 50, 0x0000FF);
        ASSERT_SHOWS(content, 115, 50, 0x00FF00); /* (a view over it) */
        box.layer.shadowOffset = CGSizeMake(-40, 0);
        pump();
        ASSERT_SHOWS(content, 30, 50, 0x0000FF); /* (over the view below) */
        ASSERT_SHOWS(content, 30, 20, 0x00FF00);
        box.layer.masksToBounds = YES;
        pump();
        ASSERT_SHOWS(content, 50, 50, 0xFFFFFF);
        ASSERT_SHOWS(content, 80, 50, 0xFF0000);
        box.layer.masksToBounds = NO;
        pump();
        ASSERT_SHOWS(content, 50, 50, 0x0000FF);
        box.layer.shadowOffset = CGSizeMake(0, 0);
        box.layer.shadowRadius = 6;
        pump();
        CRRender r = render_view(content);
        unsigned close = render_pixel(r, 56, 50), away = render_pixel(r, 41, 50);
        render_free(r);
        ASSERT_TRUE(render_colour_distance(close, 0xFFFFFF) > 60);
        ASSERT_TRUE(render_colour_distance(away, 0xFFFFFF) <= 30);
        box.layer.shadowOpacity = 0;
        pump();
        ASSERT_SHOWS(content, 56, 50, 0xFFFFFF);
        [window close];
    }
}

/* Gives its layer a shadow in -layout, when the first paint has begun */
@interface CRLateShadowView : CROrderView
@end

@implementation CRLateShadowView
- (void)layout {
    [super layout];
    self.layer.backgroundColor = [NSColor redColor].CGColor;
    self.layer.shadowColor = [NSColor blueColor].CGColor;
    self.layer.shadowOpacity = 1;
    self.layer.shadowRadius = 0;
    self.layer.shadowOffset = CGSizeMake(20, 0);
}
@end

static void test_the_shadow_which_a_layout_sets_shows(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CRLateShadowView *box = [[CRLateShadowView alloc] initWithFrame:NSMakeRect(60, 30, 40, 40)];
    box->fill = [NSColor redColor];
    box.wantsLayer = YES;
    [content addSubview:box];
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 80, 50, 0xFF0000);
    ASSERT_SHOWS(content, 110, 50, 0x0000FF);
    [window close];
}

/* A subview of a view which has no width or no height shows whole (measured on macOS), whether the frame or constraints
   say it */
static void test_a_subview_of_a_view_without_a_size_shows(void) {
    for (int kind = 1; kind < 6; kind++) {
        CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
        NSSize sizes[] = { { 0, 0 }, { 0, 40 }, { 40, 0 } };
        NSView *none = [[NSView alloc] initWithFrame:(NSRect){ { 60, 30 }, sizes[kind % 3] }];
        [none addSubview:view_at(5, 5, 50, 50, [NSColor blueColor])];
        [content addSubview:none];
        if (kind >= 3) {
            none.translatesAutoresizingMaskIntoConstraints = NO;
            [NSLayoutConstraint activateConstraints:@[
                [none.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:60],
                [none.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-30],
                [none.widthAnchor constraintEqualToConstant:sizes[kind % 3].width],
                [none.heightAnchor constraintEqualToConstant:sizes[kind % 3].height] ]];
        }
        NSWindow *window = show_window(content);
        for (int pass = 0; pass < 2; pass++) {
            ASSERT_SHOWS(content, 67, 18, 0x0000FF);
            ASSERT_SHOWS(content, 112, 62, 0x0000FF);
            ASSERT_SHOWS(content, 62, 40, 0xFFFFFF);
            ASSERT_SHOWS(content, 118, 40, 0xFFFFFF);
            content.needsLayout = YES;
            pump();
        }
        [window close];
    }
}

/* What a view draws itself stays inside of it, also in a paint of what is beside it */
static void test_a_view_beside_what_is_painted_shows_its_subview(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CROrderView *box = view_at(20, 20, 40, 60, [NSColor redColor]);
    [box addSubview:view_at(20, 20, 100, 20, [NSColor blueColor])];
    [content addSubview:box];
    NSWindow *window = show_window(content);
    CRRender r = render_view_clipped(content, YES, NSMakeRect(80, 0, 60, 100)); /* right of the box */
    unsigned inside = render_pixel(r, 100, 50), above = render_pixel(r, 100, 30), left = render_pixel(r, 30, 30);
    render_free(r);
    ASSERT_TRUE(render_colour_distance(inside, 0x0000FF) <= 6);
    ASSERT_TRUE(render_colour_distance(above, 0xFFFFFF) <= 6);
    ASSERT_TRUE(render_colour_distance(left, 0xFFFFFF) <= 6); /* (not a part of this paint) */
    [window close];
}

/* The panes of a split view cut off what is in them, as on macOS, where they get clipsToBounds */
static void test_a_pane_clips_its_subviews(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 201, 100)];
    split.vertical = YES;
    CROrderView *left = view_at(0, 0, 100, 100, [NSColor redColor]), *right = view_at(101, 0, 100, 100, [NSColor greenColor]);
    [split addSubview:left];
    [split addSubview:right];
    [right addSubview:view_at(-60, 30, 100, 40, [NSColor blueColor])];
    CROrderView *content = view_at(0, 0, 201, 100, [NSColor whiteColor]);
    [content addSubview:split];
    NSWindow *window = show_window(content);
    ASSERT_SHOWS(content, 80, 50, 0xFF0000);
    ASSERT_SHOWS(content, 120, 50, 0x0000FF);
    ASSERT_SHOWS(content, 180, 50, 0x00FF00);
    [window close];
}

/* The border of a view's layer lies over the subviews and what they draw, whichever way y points; a part of a subview
   outside of the view shows, unless the layer clips */
static void test_the_border_lies_over_the_subviews(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
        Class cls = flipped ? [CROrderFlippedView class] : [CROrderView class];
        CROrderView *box = [[cls alloc] initWithFrame:NSMakeRect(20, 20, 100, 60)];
        box->fill = [NSColor redColor];
        CROrderView *sub = view_at(0, 0, 130, 60, [NSColor greenColor]);
        [sub addSubview:view_at(0, 0, 50, 60, [NSColor blueColor])];
        [box addSubview:sub];
        [content addSubview:box];
        box.wantsLayer = YES;
        box.layer.borderColor = [NSColor blackColor].CGColor;
        box.layer.borderWidth = 6;
        NSWindow *window = show_window(content);
        ASSERT_SHOWS(content, 22, 50, 0x000000); /* the four edges */
        ASSERT_SHOWS(content, 117, 50, 0x000000);
        ASSERT_SHOWS(content, 50, 22, 0x000000);
        ASSERT_SHOWS(content, 50, 77, 0x000000);
        ASSERT_SHOWS(content, 90, 22, 0x000000);
        ASSERT_SHOWS(content, 90, 77, 0x000000);
        ASSERT_SHOWS(content, 50, 50, 0x0000FF);
        ASSERT_SHOWS(content, 90, 50, 0x00FF00);
        ASSERT_SHOWS(content, 135, 50, 0x00FF00);
        box.layer.masksToBounds = YES;
        pump();
        ASSERT_SHOWS(content, 22, 50, 0x000000);
        ASSERT_SHOWS(content, 117, 50, 0x000000);
        ASSERT_SHOWS(content, 135, 50, 0xFFFFFF);
        box.layer.borderWidth = 0;
        pump();
        ASSERT_SHOWS(content, 22, 50, 0x0000FF);
        [window close];
    }
}

/* Counts the layers it makes */
@interface CRLayerCountView : CROrderView {
@public
    int made;
}
@end

@implementation CRLayerCountView
- (CALayer *)makeBackingLayer {
    made++;
    return [super makeBackingLayer];
}
@end

/* A view which wants a layer and lost it gets a new one of its own when a window shows it */
static void test_a_removed_layer_is_made_again(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    CRLayerCountView *box = [[CRLayerCountView alloc] initWithFrame:NSMakeRect(20, 20, 100, 60)];
    box->fill = [NSColor redColor];
    box.wantsLayer = YES;
    CALayer *first = box.layer;
    ASSERT_TRUE(first != nil);
    ASSERT_EQ(box->made, 1);
    box.layer = nil;
    pump();
    ASSERT_TRUE(box.layer == nil); /* no window */
    [content addSubview:box];
    NSWindow *window = show_window(content);
    ASSERT_TRUE(box.layer != nil && box.layer != first);
    ASSERT_EQ(box->made, 2);

    /* after a layer which the program set, whose place drawRect: had to leave to it */
    box.layer = solid_layer(0, 0, 100, 60, [NSColor blueColor]);
    pump();
    ASSERT_SHOWS(content, 70, 50, 0x0000FF);
    box.layer = nil;
    ASSERT_TRUE(box.layer == nil);
    pump();
    ASSERT_TRUE(box.layer != nil);
    ASSERT_EQ(box->made, 3);
    ASSERT_DOUBLE_EQ(box.layer.bounds.size.width, 100, 1e-6);
    ASSERT_DOUBLE_EQ(box.layer.bounds.size.height, 60, 1e-6);
    ASSERT_SHOWS(content, 70, 50, 0xFF0000);
    box.layer.borderColor = [NSColor blackColor].CGColor; /* the new one shows */
    box.layer.borderWidth = 6;
    pump();
    ASSERT_SHOWS(content, 22, 50, 0x000000);

    /* at once when asked for again; never when the view wants none */
    box.layer = nil;
    box.wantsLayer = YES;
    ASSERT_TRUE(box.layer != nil);
    ASSERT_EQ(box->made, 4);
    box.wantsLayer = NO;
    box.layer = nil;
    pump();
    ASSERT_TRUE(box.layer == nil);
    ASSERT_EQ(box->made, 4);
    [window close];
}

#ifndef _WIN32
/* A control is a widget of the toolkit, and gets another one when it changes its kind */
static void test_layer_opacity_of_a_control(void) {
    CROrderView *content = view_at(0, 0, 200, 100, [NSColor whiteColor]);
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(20, 30, 120, 40);
    button.wantsLayer = YES;
    button.layer.opacity = 0;
    [content addSubview:button];
    NSWindow *window = show_window(content);
    NSRect area = NSMakeRect(20, 30, 120, 40);
    CRRender r = render_view(content);
    int ink = render_ink(r, area);
    render_free(r);
    ASSERT_EQ(ink, 0);
    [button setButtonType:NSButtonTypeSwitch];
    pump();
    ASSERT_DOUBLE_EQ(_cr_gtk_test_opacity([button _gtkWidget]), 0, 0.001);
    button.layer.opacity = 1;
    pump();
    r = render_view(content);
    ink = render_ink(r, area);
    render_free(r);
    ASSERT_TRUE(ink > 20);
    [window close];
}
#endif

void run_view_order_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_views_are_told_of_their_window_and_superview);
    RUN_TEST(test_views_are_told_of_their_window_in_appkits_order);
    RUN_TEST(test_views_move_directly_between_superviews);
    RUN_TEST(test_views_hear_of_the_scale_when_they_come_into_a_window);
    RUN_TEST(test_adding_a_subview_again);
    RUN_TEST(test_controllers_are_told_after_the_superview);
    RUN_TEST(test_content_view_leaves_where_it_was);
    RUN_TEST(test_documents_are_told_of_their_window);
    RUN_TEST(test_views_in_containers_are_told_of_their_window);
    RUN_TEST(test_popover_content_is_told_of_its_window);
    RUN_TEST(test_toolbar_item_views_are_told_of_their_window);
    RUN_TEST(test_views_of_a_hidden_toolbar_are_in_no_window);
    RUN_TEST(test_toolbar_and_popover_hear_of_another_scale);
    RUN_TEST(test_documents_are_told_what_the_other_views_are_told);
    RUN_TEST(test_the_same_content_view_again_is_no_change);
    RUN_TEST(test_is_descendant_of);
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
    RUN_TEST(test_sublayers_lie_over_what_the_view_draws);
    RUN_TEST(test_layer_opacity_fades_the_subviews);
    RUN_TEST(test_hidden_layer_hides_the_view_and_its_subviews);
    RUN_TEST(test_set_layer_shows_in_place_of_what_the_view_draws);
    RUN_TEST(test_drawing_takes_the_place_of_the_layer_contents);
    RUN_TEST(test_masks_to_bounds_clips_the_subviews);
    RUN_TEST(test_a_subview_shows_outside_of_its_view);
    RUN_TEST(test_a_subview_shows_outside_of_a_resized_view);
    RUN_TEST(test_the_shadow_of_a_layer_shows_outside_of_the_view);
    RUN_TEST(test_the_shadow_which_a_layout_sets_shows);
    RUN_TEST(test_a_subview_of_a_view_without_a_size_shows);
    RUN_TEST(test_a_view_beside_what_is_painted_shows_its_subview);
    RUN_TEST(test_a_pane_clips_its_subviews);
    RUN_TEST(test_the_border_lies_over_the_subviews);
    RUN_TEST(test_a_removed_layer_is_made_again);
#ifndef _WIN32
    RUN_TEST(test_layer_opacity_of_a_control);
#endif
}
