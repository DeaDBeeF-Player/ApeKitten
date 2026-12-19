/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Two layout fixes, with their sizes read from the widget allocations:
 *  - a view made with only a frame (translatesAutoresizingMaskIntoConstraints stays YES) gets the size of its frame
 *    in a stack view and in a superview laid out with constraints (AppKit translates the frame into constraints), not
 *    zero; views which have constraints of their own keep them;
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

static void test_frame_only_scroll_view_in_a_vertical_stack_keeps_its_frame_size(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSStackView *stack = stack_in(content);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 240, 100)];
    ASSERT_TRUE(scroll.translatesAutoresizingMaskIntoConstraints);
    NSTextField *below = label(@"below");
    [stack addArrangedSubview:scroll];
    [stack addArrangedSubview:below];
    NSWindow *win = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(scroll, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 240, 1.0);
    ASSERT_DOUBLE_EQ(h, 100, 1.0);
    ASSERT_DOUBLE_EQ(y, 0, 1.0);
    ASSERT_TRUE(bounds_in(below, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(y, 108, 1.0);
    ASSERT_TRUE(bounds_in(stack, content, &x, &y, &w, &h));
    ASSERT_TRUE(h > 108);
}

static void test_frame_only_plain_view_in_a_stack_keeps_its_frame_size(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSStackView *stack = stack_in(content);
    NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 180, 60)];
    NSTextField *inner = [NSTextField labelWithString:@"inside"];
    [plain addSubview:inner];
    NSView *plain2 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 90, 30)];
    [stack addArrangedSubview:plain];
    [stack addArrangedSubview:plain2];
    NSWindow *win = show_window(content, 400, 400);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(plain, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 180, 1.0);
    ASSERT_DOUBLE_EQ(h, 60, 1.0);
    ASSERT_TRUE(bounds_in(plain2, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(y, 68, 1.0);
    ASSERT_DOUBLE_EQ(h, 30, 1.0);
}

static void test_frame_only_scroll_view_in_a_horizontal_stack_keeps_its_frame_size(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 300)];
    NSStackView *stack = stack_in(content);
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeTop;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 150, 120)];
    [stack addArrangedSubview:scroll];
    [stack addArrangedSubview:label(@"beside")];
    NSWindow *win = show_window(content, 500, 300);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(scroll, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 150, 1.0);
    ASSERT_DOUBLE_EQ(h, 120, 1.0);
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
    NSWindow *win = show_window(content, 400, 400);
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
    NSWindow *win = show_window(content, 400, 400);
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
    NSWindow *win = show_window(content, 400, 400);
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
    NSWindow *win = show_window(content, 400, 300);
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
    NSWindow *win = show_window(content, 400, 300);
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

void run_layout_fixes_tests(void) {
    RUN_TEST(test_frame_only_scroll_view_in_a_vertical_stack_keeps_its_frame_size);
    RUN_TEST(test_frame_only_plain_view_in_a_stack_keeps_its_frame_size);
    RUN_TEST(test_frame_only_scroll_view_in_a_horizontal_stack_keeps_its_frame_size);
    RUN_TEST(test_frame_only_view_in_a_constraint_laid_out_superview_keeps_its_frame_size);
    RUN_TEST(test_frame_only_scroll_view_still_takes_the_room_left_over_in_a_stack);
    RUN_TEST(test_views_with_constraints_keep_them_in_a_stack);
    RUN_TEST(test_set_constant_inside_a_nested_view_places_the_view_again);
    RUN_TEST(test_set_constant_of_a_size_inside_a_nested_view_resizes_the_view);
}
