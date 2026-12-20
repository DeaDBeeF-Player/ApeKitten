/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What NSStackView does when the program says nothing: the defaults and the sizes AppKit gives the views (measured on
 * macOS), and which delegate methods a toolbar needs. Suite "stacklayout" (--suite=stacklayout), also part of the
 * Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRToolbar.h"
#include <math.h>
#ifdef _WIN32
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

static NSWindow *show_window(NSView *content, CGFloat w, CGFloat h) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

static NSStackView *stack_of(NSArray<NSView *> *views, BOOL vertical, CGFloat w, CGFloat h) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    if (vertical) stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    for (NSView *view in views) [stack addArrangedSubview:view];
    return stack;
}

static NSButton *button(NSString *title) {
    return [NSButton buttonWithTitle:title target:nil action:NULL];
}

static void test_stack_view_defaults(void) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    ASSERT_EQ(stack.distribution, NSStackViewDistributionGravityAreas);
    ASSERT_DOUBLE_EQ(stack.spacing, 8, 0);
    ASSERT_EQ(stack.alignment, NSLayoutAttributeCenterY);
    /* the alignment follows the orientation until the program sets one */
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    ASSERT_EQ(stack.alignment, NSLayoutAttributeCenterX);
    stack.alignment = NSLayoutAttributeLeading;
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    ASSERT_EQ(stack.alignment, NSLayoutAttributeLeading);
}

static void test_column_centres_views_and_stretches_those_without_a_width(void) {
    NSButton *ok = button(@"OK");
    NSTextField *label = [NSTextField labelWithString:@"label"];
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    NSStackView *stack = stack_of(@[ ok, label, line, field, slider, bar ], YES, 400, 300);
    NSWindow *window = show_window(stack, 400, 300);

    ASSERT_TRUE(ok.frame.size.width < 150);
    ASSERT_DOUBLE_EQ(NSMidX(ok.frame), 200, 1.0);
    ASSERT_TRUE(label.frame.size.width < 150);
    ASSERT_DOUBLE_EQ(NSMidX(label.frame), 200, 1.0);
    for (NSView *view in @[ line, field, slider, bar ]) {
        ASSERT_DOUBLE_EQ(view.frame.origin.x, 0, 1.0);
        ASSERT_DOUBLE_EQ(view.frame.size.width, 400, 1.0);
    }
    /* (frames go up from the bottom: the label is the one below) */
    ASSERT_DOUBLE_EQ(NSMinY(ok.frame) - NSMinY(label.frame), label.frame.size.height + 8, 1.0);
    [window close];
}

/* AppKit packs the views at the start and does not stretch the last one */
static void test_row_packs_views_at_the_start(void) {
    NSButton *a = button(@"A"), *b = button(@"A longer title"), *c = button(@"C");
    NSStackView *stack = stack_of(@[ a, b, c ], NO, 500, 80);
    NSWindow *window = show_window(stack, 500, 80);

    ASSERT_DOUBLE_EQ(a.frame.origin.x, 0, 1.0);
    ASSERT_DOUBLE_EQ(b.frame.origin.x, NSMaxX(a.frame) + 8, 1.0);
    ASSERT_DOUBLE_EQ(c.frame.origin.x, NSMaxX(b.frame) + 8, 1.0);
    ASSERT_DOUBLE_EQ(c.frame.size.width, a.frame.size.width, 8.0);
    ASSERT_TRUE(NSMaxX(c.frame) < 400);
    [window close];
}

static void test_row_gives_what_is_left_to_a_view_without_a_width(void) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    NSButton *more = button(@"...");
    NSStackView *stack = stack_of(@[ field, more ], NO, 500, 80);
    NSWindow *window = show_window(stack, 500, 80);

    ASSERT_DOUBLE_EQ(field.frame.origin.x, 0, 1.0);
    ASSERT_DOUBLE_EQ(NSMaxX(more.frame), 500, 1.0);
    ASSERT_TRUE(more.frame.size.width < 150);
    ASSERT_TRUE(field.frame.size.width > 340);
    [window close];
}

/* The window of a sample: a row of buttons, a label, a separator and a scroll view in a column */
static void test_row_in_a_column_is_as_wide_as_its_views(void) {
    NSButton *a = button(@"One"), *b = button(@"Two");
    NSStackView *row = stack_of(@[ a, b ], NO, 0, 0);
    NSTextField *label = [NSTextField labelWithString:@"status"];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    NSStackView *stack = stack_of(@[ row, label, scroll ], YES, 640, 440);
    stack.spacing = 10;
    stack.edgeInsets = NSEdgeInsetsMake(12, 14, 14, 14);
    NSWindow *window = show_window(stack, 640, 440);

    ASSERT_DOUBLE_EQ(row.frame.size.width, a.frame.size.width + 8 + b.frame.size.width, 1.0);
    ASSERT_DOUBLE_EQ(row.frame.size.height, a.frame.size.height, 1.0);
    ASSERT_DOUBLE_EQ(NSMidX(row.frame), 320, 1.0);
    ASSERT_DOUBLE_EQ(scroll.frame.size.width, 612, 1.0);
    ASSERT_DOUBLE_EQ(scroll.frame.size.height,
                     440 - 12 - 14 - 20 - row.frame.size.height - label.frame.size.height, 1.0);
    [window close];
}

@interface CRStackToolbarOwner : NSObject <NSToolbarDelegate>
@end
@implementation CRStackToolbarOwner
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"one" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = @"One";
    return item;
}
@end

@interface CRStackToolbarAllowingOwner : CRStackToolbarOwner
@end
@implementation CRStackToolbarAllowingOwner
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
@end

/* As on macOS, where a toolbar whose delegate does not name the allowed items stays empty */
static void test_toolbar_needs_the_allowed_identifiers(void) {
    CRStackToolbarOwner *owner = [[CRStackToolbarOwner alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"no-allowed"];
    toolbar.delegate = owner;
    ASSERT_TRUE(_CRToolbarCreateView(toolbar, [NSMutableArray array]) == nil);
    CRStackToolbarAllowingOwner *allowing = [[CRStackToolbarAllowingOwner alloc] init];
    toolbar.delegate = allowing;
    ASSERT_TRUE(_CRToolbarCreateView(toolbar, [NSMutableArray array]) != nil);
}

void run_stack_layout_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_stack_view_defaults);
    RUN_TEST(test_column_centres_views_and_stretches_those_without_a_width);
    RUN_TEST(test_row_packs_views_at_the_start);
    RUN_TEST(test_row_gives_what_is_left_to_a_view_without_a_width);
    RUN_TEST(test_row_in_a_column_is_as_wide_as_its_views);
    RUN_TEST(test_toolbar_needs_the_allowed_identifiers);
}
