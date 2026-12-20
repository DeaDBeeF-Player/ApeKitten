/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Where layout puts views, as measured on macOS: frames in the superview's coordinates, the insets of labels, which
 * view of a stack view takes the room which is left, split and scroll views and boxes. Sizes which a control has of
 * its own differ between toolkits, so they are compared with each other. Suite "viewlayout" (--suite=viewlayout), also
 * part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <math.h>
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#elif !defined(__APPLE__)
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#elif defined(__APPLE__)
    /* (on macOS the file checks its own numbers against AppKit) */
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
#else
    for (int i = 0; i < 60; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* The view as large as a window's content, in it */
static NSWindow *show(NSView *view, CGFloat w, CGFloat h) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    view.frame = NSMakeRect(0, 0, w, h);
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

#define ASSERT_FRAME(view, fx, fy, fw, fh)                                                                         \
    do {                                                                                                           \
        NSRect got = (view).frame;                                                                                 \
        ASSERT_DOUBLE_EQ(got.origin.x, fx, 1.0);                                                                   \
        ASSERT_DOUBLE_EQ(got.origin.y, fy, 1.0);                                                                   \
        ASSERT_DOUBLE_EQ(got.size.width, fw, 1.0);                                                                 \
        ASSERT_DOUBLE_EQ(got.size.height, fh, 1.0);                                                                \
    } while (0)

static NSView *plain(CGFloat w, CGFloat h) { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, w, h)]; }
static NSTextField *label(NSString *s) { return [NSTextField labelWithString:s]; }
static NSTextField *field(void) { return [[NSTextField alloc] initWithFrame:NSZeroRect]; }
static NSButton *button(NSString *s) { return [NSButton buttonWithTitle:s target:nil action:NULL]; }

static NSStackView *stack_of(NSArray<NSView *> *views, BOOL vertical, NSStackViewDistribution distribution) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    if (vertical) stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    for (NSView *view in views) [stack addArrangedSubview:view];
    stack.distribution = distribution;
    return stack;
}

/* Frames of views which constraints place go up from the bottom, unless the superview is flipped */
static void test_frames_are_in_the_superviews_coordinates(void) {
    NSView *root = plain(400, 200);
    NSView *framed = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(2, 3, 10, 11)];
    [framed addSubview:inner];
    [root addSubview:framed];
    NSView *placed = plain(0, 0);
    placed.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:placed];
    [NSLayoutConstraint activateConstraints:@[
        [placed.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:50],
        [placed.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
        [placed.widthAnchor constraintEqualToConstant:60],
        [placed.heightAnchor constraintEqualToConstant:30],
    ]];
    NSWindow *window = show(root, 400, 200);
    ASSERT_FRAME(framed, 10, 20, 30, 40);
    ASSERT_FRAME(inner, 2, 3, 10, 11);
    ASSERT_FRAME(placed, 50, 160, 60, 30);
    [window close];
}

/* A label's frame reaches two points beyond the rect which layout aligns, on each side */
static void test_labels_have_alignment_insets(void) {
    NSTextField *text = label(@"abc");
    ASSERT_DOUBLE_EQ(text.alignmentRectInsets.left, 2, 0);
    ASSERT_DOUBLE_EQ(text.alignmentRectInsets.right, 2, 0);
    ASSERT_DOUBLE_EQ(text.alignmentRectInsets.top, 0, 0);
    ASSERT_DOUBLE_EQ(field().alignmentRectInsets.left, 0, 0);
    ASSERT_DOUBLE_EQ(button(@"a").alignmentRectInsets.left, 0, 0);

    NSView *root = plain(300, 100);
    NSTextField *next = label(@"next");
    for (NSView *view in @[ text, next ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [text.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:100],
        [text.topAnchor constraintEqualToAnchor:root.topAnchor constant:40],
        [next.leadingAnchor constraintEqualToAnchor:text.trailingAnchor],
        [next.topAnchor constraintEqualToAnchor:text.topAnchor],
    ]];
    NSWindow *window = show(root, 300, 100);
    ASSERT_DOUBLE_EQ(text.frame.origin.x, 98, 0.6);
    /* the alignment rects touch, so the frames overlap */
    ASSERT_DOUBLE_EQ(NSMaxX(text.frame) - next.frame.origin.x, 4, 0.6);
    [window close];
}

static void test_default_hugging(void) {
    [NSApplication sharedApplication];
    NSLayoutConstraintOrientation across = NSLayoutConstraintOrientationHorizontal;
    NSLayoutConstraintOrientation down = NSLayoutConstraintOrientationVertical;
    ASSERT_EQ([label(@"a") contentHuggingPriorityForOrientation:across], 251);
    ASSERT_EQ([label(@"a") contentHuggingPriorityForOrientation:down], 750);
    ASSERT_EQ([[NSTextField wrappingLabelWithString:@"a"] contentHuggingPriorityForOrientation:across], 250);
    ASSERT_EQ([field() contentHuggingPriorityForOrientation:across], 250);
    ASSERT_EQ([field() contentHuggingPriorityForOrientation:down], 750);
    ASSERT_EQ([button(@"a") contentHuggingPriorityForOrientation:down], 750);
    ASSERT_EQ([[NSTextField wrappingLabelWithString:@"a"] contentCompressionResistancePriorityForOrientation:across],
              250);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    ASSERT_EQ([popup contentHuggingPriorityForOrientation:down], 750);
    NSButton *check = [NSButton checkboxWithTitle:@"a" target:nil action:NULL];
    ASSERT_EQ([check contentHuggingPriorityForOrientation:down], 250);
    ASSERT_EQ([plain(0, 0) contentHuggingPriorityForOrientation:down], 250);
}

/* A stack view places its views: their frames say nothing about their size */
static void test_stack_discards_frames(void) {
    NSView *a = plain(50, 20), *b = plain(80, 30), *c = plain(40, 10);
    NSStackView *stack = stack_of(@[ a, b, c ], NO, NSStackViewDistributionGravityAreas);
    ASSERT_TRUE(!a.translatesAutoresizingMaskIntoConstraints);
    NSWindow *window = show(stack, 400, 100);
    /* views with no size of their own: the last one of a row gets the room */
    ASSERT_FRAME(a, 0, 0, 0, 100);
    ASSERT_FRAME(b, 8, 0, 0, 100);
    ASSERT_FRAME(c, 16, 0, 384, 100);
    [window close];

    /* and the first one, the top one, of a column */
    a = plain(50, 20), b = plain(80, 30), c = plain(40, 10);
    stack = stack_of(@[ a, b, c ], YES, NSStackViewDistributionFill);
    window = show(stack, 100, 300);
    ASSERT_FRAME(a, 0, 16, 100, 284);
    ASSERT_FRAME(b, 0, 8, 100, 0);
    ASSERT_FRAME(c, 0, 0, 100, 0);
    [window close];
}

/* Of views which have a size and hug it equally, the first one is stretched */
static void test_stack_fill_stretches_the_first(void) {
    NSButton *a = button(@"A"), *b = button(@"A longer one");
    NSWindow *window = show(stack_of(@[ a, b ], NO, NSStackViewDistributionFill), 400, 100);
    CGFloat natural = b.intrinsicContentSize.width > 0 ? b.intrinsicContentSize.width : b.fittingSize.width;
    ASSERT_DOUBLE_EQ(b.frame.size.width, natural, 1.0);
    ASSERT_DOUBLE_EQ(a.frame.size.width, 400 - 8 - b.frame.size.width, 1.0);
    [window close];

    NSTextField *top = label(@"a"), *bottom = label(@"abc");
    window = show(stack_of(@[ top, bottom ], YES, NSStackViewDistributionFill), 200, 300);
    ASSERT_DOUBLE_EQ(top.frame.size.height, 300 - 8 - bottom.frame.size.height, 1.0);
    ASSERT_DOUBLE_EQ(bottom.frame.origin.y, 0, 1.0);
    [window close];
}

/* A label hugs a little harder than a button or a field; fields and sliders have no width of their own */
static void test_stack_fill_and_views_without_a_width(void) {
    NSTextField *text = label(@"abc");
    NSButton *ok = button(@"OK");
    NSWindow *window = show(stack_of(@[ text, ok ], NO, NSStackViewDistributionFill), 400, 100);
    ASSERT_TRUE(text.frame.size.width < 60);
    ASSERT_DOUBLE_EQ(NSMaxX(ok.frame), 400, 1.0);
    [window close];

    NSTextField *first = field(), *second = field();
    window = show(stack_of(@[ first, second ], NO, NSStackViewDistributionFill), 400, 100);
    ASSERT_DOUBLE_EQ(first.frame.size.width, 0, 1.0);
    ASSERT_DOUBLE_EQ(second.frame.size.width, 392, 1.0);
    [window close];

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    text = label(@"abc");
    window = show(stack_of(@[ slider, text ], NO, NSStackViewDistributionFill), 400, 100);
    /* (the label's frame reaches beyond its place) */
    ASSERT_DOUBLE_EQ(slider.frame.size.width, 400 - 8 - (text.frame.size.width - 4), 1.0);
    [window close];
}

static void test_stack_equal_spacing_and_centering(void) {
    NSButton *a = button(@"a"), *b = button(@"abcdefgh"), *c = button(@"abc");
    NSWindow *window = show(stack_of(@[ a, b, c ], NO, NSStackViewDistributionEqualSpacing), 500, 100);
    ASSERT_DOUBLE_EQ(a.frame.origin.x, 0, 1.0);
    ASSERT_DOUBLE_EQ(NSMaxX(c.frame), 500, 1.0);
    ASSERT_DOUBLE_EQ(b.frame.origin.x - NSMaxX(a.frame), c.frame.origin.x - NSMaxX(b.frame), 1.5);
    ASSERT_TRUE(b.frame.size.width < 200);
    [window close];

    a = button(@"a"), b = button(@"abcdefgh"), c = button(@"abc");
    window = show(stack_of(@[ a, b, c ], NO, NSStackViewDistributionEqualCentering), 500, 100);
    ASSERT_DOUBLE_EQ(NSMaxX(c.frame), 500, 1.0);
    ASSERT_DOUBLE_EQ(NSMidX(b.frame) - NSMidX(a.frame), NSMidX(c.frame) - NSMidX(b.frame), 1.5);
    [window close];
}

static void test_stack_fill_proportionally(void) {
    NSButton *a = button(@"a"), *b = button(@"a much longer title");
    CGFloat wa = a.fittingSize.width, wb = b.fittingSize.width;
    NSWindow *window = show(stack_of(@[ a, b ], NO, NSStackViewDistributionFillProportionally), 500, 100);
    ASSERT_DOUBLE_EQ(a.frame.size.width / b.frame.size.width, wa / wb, 0.02);
    ASSERT_DOUBLE_EQ(a.frame.size.width + 8 + b.frame.size.width, 500, 1.0);
    [window close];
}

static void test_split_view_is_flipped(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    split.dividerStyle = NSSplitViewDividerStyleThin;
    NSView *top = plain(0, 0), *bottom = plain(0, 0);
    [split addSubview:top];
    [split addSubview:bottom];
    NSWindow *window = show(split, 300, 200);
    [split setPosition:80 ofDividerAtIndex:0];
    pump();
    ASSERT_TRUE(split.isFlipped);
    ASSERT_FRAME(top, 0, 0, 300, 80);
    ASSERT_FRAME(bottom, 0, 81, 300, 119);
    [window close];
}

static void test_scroll_view_content_size(void) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.borderType = NSLineBorder;
    scroll.documentView = plain(100, 50);
    NSWindow *window = show(scroll, 200, 100);
    ASSERT_DOUBLE_EQ(scroll.contentSize.width, 198, 0);
    ASSERT_DOUBLE_EQ(scroll.contentSize.height, 98, 0);
    ASSERT_FRAME(scroll.contentView, 1, 1, 198, 98);
    ASSERT_DOUBLE_EQ(scroll.contentView.bounds.size.width, 198, 0);
    [window close];
}

static void test_custom_box_content(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    box.boxType = NSBoxCustom;
    NSView *content = box.contentView;
    NSWindow *window = show(box, 200, 100);
    ASSERT_FRAME(content, 6, 6, 188, 88);
    [window close];
}

void run_view_layout_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_frames_are_in_the_superviews_coordinates);
    RUN_TEST(test_labels_have_alignment_insets);
    RUN_TEST(test_default_hugging);
    RUN_TEST(test_stack_discards_frames);
    RUN_TEST(test_stack_fill_stretches_the_first);
    RUN_TEST(test_stack_fill_and_views_without_a_width);
    RUN_TEST(test_stack_equal_spacing_and_centering);
    RUN_TEST(test_stack_fill_proportionally);
    RUN_TEST(test_split_view_is_flipped);
    RUN_TEST(test_scroll_view_content_size);
    RUN_TEST(test_custom_box_content);
}
