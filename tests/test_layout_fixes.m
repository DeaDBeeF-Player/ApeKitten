/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Two layout fixes, with their sizes read from the widget allocations:
 *  - a view made with only a frame (translatesAutoresizingMaskIntoConstraints stays YES) gets the size of its frame
 *    in a superview laid out with constraints (AppKit translates the frame into constraints), not zero; views which
 *    have constraints of their own keep them. A stack view places its arranged views itself, as in AppKit;
 *  - -[NSLayoutConstraint setConstant:] of a constraint between a view and its superview, which is not the root of
 *    the layout, places the view again.
 * Suite "layoutfixes" (--suite=layoutfixes).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static NSWindow *show_window(NSView *content, CGFloat w, CGFloat h) {
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump(60);
    return win;
}

/* The application keeps a shown window until it is closed: a test's window is closed when its variable goes out of
   scope, also when an assertion returns early */
static void close_window_at_end(NSWindow *__strong *window) {
    [*window close];
}
#define CLOSED_AT_END __attribute__((cleanup(close_window_at_end)))

static BOOL bounds_in(NSView *v, NSView *ancestor, double *x, double *y, double *w, double *h) {
    return _cr_gtk_test_bounds([v _gtkWidget], [ancestor _gtkWidget], x, y, w, h);
}

static NSTextField *label(NSString *s) {
    NSTextField *l = [NSTextField labelWithString:s];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    return l;
}

/* A vertical stack at the top left of the window's content, as high as its views */
static NSStackView *stack_in(NSView *content) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:stack];
    [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10].active = YES;
    [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:10].active = YES;
    return stack;
}

/* --- frame-only views --- */

/* As in AppKit, a stack places its arranged views: -addArrangedSubview: turns the translation of the frame into
   constraints off, and the frame says nothing about the size. */
static void test_stack_places_a_frame_only_view_itself(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSStackView *stack = stack_in(content);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 240, 100)];
    ASSERT_TRUE(scroll.translatesAutoresizingMaskIntoConstraints);
    NSTextField *below = label(@"below");
    [stack addArrangedSubview:scroll];
    [stack addArrangedSubview:below];
    ASSERT_TRUE(!scroll.translatesAutoresizingMaskIntoConstraints);
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h, stackX, stackY, stackW, stackH;
    ASSERT_TRUE(bounds_in(stack, content, &stackX, &stackY, &stackW, &stackH));
    ASSERT_TRUE(bounds_in(scroll, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, stackW, 1.0);
    ASSERT_DOUBLE_EQ(y, 0, 1.0);
    double belowY;
    ASSERT_TRUE(bounds_in(below, stack, &x, &belowY, &w, &stackY));
    ASSERT_DOUBLE_EQ(belowY, h + 8, 1.0);
}

static void test_stack_keeps_the_size_constraints_of_an_arranged_view(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSStackView *stack = stack_in(content);
    NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
    [plain.widthAnchor constraintEqualToConstant:180].active = YES;
    [plain.heightAnchor constraintEqualToConstant:60].active = YES;
    NSView *plain2 = [[NSView alloc] initWithFrame:NSZeroRect];
    [plain2.heightAnchor constraintEqualToConstant:30].active = YES;
    [stack addArrangedSubview:plain];
    [stack addArrangedSubview:plain2];
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(plain, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 180, 1.0);
    ASSERT_DOUBLE_EQ(h, 60, 1.0);
    ASSERT_TRUE(bounds_in(plain2, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(y, 68, 1.0);
    ASSERT_DOUBLE_EQ(h, 30, 1.0);
}

static void test_frame_only_view_in_a_constraint_laid_out_superview_keeps_its_frame_size(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSView *host = [[NSView alloc] initWithFrame:NSZeroRect];
    host.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:host];
    [host.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10].active = YES;
    [host.topAnchor constraintEqualToAnchor:content.topAnchor constant:10].active = YES;
    [host.widthAnchor constraintEqualToConstant:300].active = YES;
    [host.heightAnchor constraintEqualToConstant:300].active = YES;
    /* a view with no constraint at all, and one with only a top constraint: the size is the one of the frame */
    NSScrollView *plainScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 150, 120, 70)];
    [host addSubview:plainScroll];
    NSScrollView *topOnly = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 130, 50)];
    [host addSubview:topOnly];
    [topOnly.topAnchor constraintEqualToAnchor:host.topAnchor constant:230].active = YES;
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(plainScroll, host, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 120, 1.0);
    ASSERT_DOUBLE_EQ(h, 70, 1.0);
    ASSERT_TRUE(bounds_in(topOnly, host, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(y, 230, 1.0);
    ASSERT_DOUBLE_EQ(w, 130, 1.0);
    ASSERT_DOUBLE_EQ(h, 50, 1.0);
}

static void test_frame_only_scroll_view_still_takes_the_room_left_over_in_a_stack(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSStackView *stack = stack_in(content);
    [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-10].active = YES;
    [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-10].active = YES;
    stack.alignment = NSLayoutAttributeWidth;
    NSTextField *head = label(@"head");
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 240, 100)];
    [stack addArrangedSubview:head];
    [stack addArrangedSubview:scroll];
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(head, stack, &x, &y, &w, &h));
    ASSERT_TRUE(h < 40);
    ASSERT_TRUE(bounds_in(scroll, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 380, 1.0);
    ASSERT_TRUE(h > 300);
}

static void test_views_with_constraints_keep_them_in_a_stack(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSStackView *stack = stack_in(content);
    /* a frame and constraints: the constraints rule */
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 240, 100)];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:scroll];
    [scroll.widthAnchor constraintEqualToConstant:200].active = YES;
    [scroll.heightAnchor constraintEqualToConstant:50].active = YES;
    /* a view with an intrinsic size is not given the size of its frame */
    NSButton *button = [NSButton buttonWithTitle:@"OK" target:nil action:nil];
    button.frame = NSMakeRect(0, 0, 300, 80);
    [stack addArrangedSubview:button];
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(scroll, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 200, 1.0);
    ASSERT_DOUBLE_EQ(h, 50, 1.0);
    ASSERT_TRUE(bounds_in(button, stack, &x, &y, &w, &h));
    ASSERT_TRUE(h < 40);
    ASSERT_TRUE(w < 200);
}

/* --- setConstant: in a nested view --- */

static void test_set_constant_inside_a_nested_view_places_the_view_again(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSView *outer = [[NSView alloc] initWithFrame:NSZeroRect];
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:outer];
    [outer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10].active = YES;
    [outer.topAnchor constraintEqualToAnchor:content.topAnchor constant:10].active = YES;
    [outer.widthAnchor constraintEqualToConstant:300].active = YES;
    [outer.heightAnchor constraintEqualToConstant:200].active = YES;
    NSView *inner = [[NSView alloc] initWithFrame:NSZeroRect];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [outer addSubview:inner];
    NSLayoutConstraint *lead = [inner.leadingAnchor constraintEqualToAnchor:outer.leadingAnchor constant:10];
    NSLayoutConstraint *top = [inner.topAnchor constraintEqualToAnchor:outer.topAnchor constant:10];
    lead.active = YES;
    top.active = YES;
    [inner.widthAnchor constraintEqualToConstant:50].active = YES;
    [inner.heightAnchor constraintEqualToConstant:40].active = YES;
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 300);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(inner, outer, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(x, 10, 1.0);
    ASSERT_DOUBLE_EQ(y, 10, 1.0);
    lead.constant = 60;
    top.constant = 35;
    pump(60);
    ASSERT_TRUE(bounds_in(inner, outer, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(x, 60, 1.0);
    ASSERT_DOUBLE_EQ(y, 35, 1.0);
    ASSERT_DOUBLE_EQ(w, 50, 1.0);
}

static void test_set_constant_of_a_size_inside_a_nested_view_resizes_the_view(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSView *outer = [[NSView alloc] initWithFrame:NSZeroRect];
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:outer];
    [outer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10].active = YES;
    [outer.topAnchor constraintEqualToAnchor:content.topAnchor constant:10].active = YES;
    [outer.widthAnchor constraintEqualToConstant:300].active = YES;
    [outer.heightAnchor constraintEqualToConstant:200].active = YES;
    NSView *mid = [[NSView alloc] initWithFrame:NSZeroRect];
    mid.translatesAutoresizingMaskIntoConstraints = NO;
    [outer addSubview:mid];
    [mid.leadingAnchor constraintEqualToAnchor:outer.leadingAnchor constant:5].active = YES;
    [mid.topAnchor constraintEqualToAnchor:outer.topAnchor constant:5].active = YES;
    [mid.widthAnchor constraintEqualToConstant:200].active = YES;
    [mid.heightAnchor constraintEqualToConstant:150].active = YES;
    NSView *inner = [[NSView alloc] initWithFrame:NSZeroRect];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [mid addSubview:inner];
    [inner.leadingAnchor constraintEqualToAnchor:mid.leadingAnchor constant:10].active = YES;
    [inner.topAnchor constraintEqualToAnchor:mid.topAnchor constant:10].active = YES;
    NSLayoutConstraint *w50 = [inner.widthAnchor constraintEqualToConstant:50];
    w50.active = YES;
    [inner.heightAnchor constraintEqualToConstant:40].active = YES;
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 300);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(inner, mid, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 50, 1.0);
    w50.constant = 120;
    pump(60);
    ASSERT_TRUE(bounds_in(inner, mid, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 120, 1.0);
    ASSERT_DOUBLE_EQ(x, 10, 1.0);
}

/* --- a field without a width --- */

/* A text field may be laid out without a width: nothing of it is seen, its widget has room for its frame (GTK warns
   about one which has not), and the field is there again when it gets a width */
static void test_a_text_field_without_a_width_is_not_seen(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.stringValue = @"text";
    [content addSubview:field];
    [field.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10].active = YES;
    [field.topAnchor constraintEqualToAnchor:content.topAnchor constant:10].active = YES;
    NSLayoutConstraint *width = [field.widthAnchor constraintEqualToConstant:0];
    width.active = YES;
    NSWindow *win CLOSED_AT_END = show_window(content, 400, 100);
    (void)win;
    GtkWidget *widget = [field _gtkWidget];
    BOOL seenWithout = gtk_widget_get_mapped(widget);
    CGFloat without = field.frame.size.width;
    int widgetWidth = _cr_gtk_width(widget);
    width.constant = 120;
    pump(60);
    BOOL seenWith = gtk_widget_get_mapped(widget);
    double x, y, w, h;
    BOOL placed = bounds_in(field, content, &x, &y, &w, &h);
    width.constant = 0;
    pump(60);
    BOOL seenAgain = gtk_widget_get_mapped(widget);
    ASSERT_TRUE(!seenWithout);
    ASSERT_TRUE(widgetWidth >= 12);
    ASSERT_DOUBLE_EQ(without, 0, 1.0);
    ASSERT_TRUE(seenWith);
    ASSERT_TRUE(placed);
    ASSERT_DOUBLE_EQ(x, 10, 1.0);
    ASSERT_DOUBLE_EQ(w, 120, 1.0);
    ASSERT_TRUE(!seenAgain);
}

void run_layout_fixes_tests(void) {
    RUN_TEST(test_stack_places_a_frame_only_view_itself);
    RUN_TEST(test_stack_keeps_the_size_constraints_of_an_arranged_view);
    RUN_TEST(test_frame_only_view_in_a_constraint_laid_out_superview_keeps_its_frame_size);
    RUN_TEST(test_frame_only_scroll_view_still_takes_the_room_left_over_in_a_stack);
    RUN_TEST(test_views_with_constraints_keep_them_in_a_stack);
    RUN_TEST(test_set_constant_inside_a_nested_view_places_the_view_again);
    RUN_TEST(test_set_constant_of_a_size_inside_a_nested_view_resizes_the_view);
    RUN_TEST(test_a_text_field_without_a_width_is_not_seen);
}
