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
#import "../ApeKitten/AppKit/backend/_crb_text.h"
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
    /* the alignment follows the orientation, also one which the program set */
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    ASSERT_EQ(stack.alignment, NSLayoutAttributeCenterX);
    stack.alignment = NSLayoutAttributeLeading;
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    ASSERT_EQ(stack.alignment, NSLayoutAttributeTop);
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

/* A view which is arranged already moves; the index counts without it. The order of the subviews stays (macOS 27). */
static void test_insert_and_add_move_an_arranged_view(void) {
    NSButton *a = button(@"A"), *b = button(@"B"), *c = button(@"C"), *n = button(@"N");
    NSStackView *stack = stack_of(@[ a, b, c ], NO, 500, 80);
    NSWindow *window = show_window(stack, 500, 80);
    NSArray<NSView *> *added = @[ a, b, c, n ];

    [stack insertArrangedSubview:n atIndex:1];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ a, n, b, c ]]);
    [stack insertArrangedSubview:c atIndex:0];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ c, a, n, b ]]);
    [stack insertArrangedSubview:c atIndex:1];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ a, c, n, b ]]);
    [stack insertArrangedSubview:c atIndex:3];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ a, n, b, c ]]);
    [stack insertArrangedSubview:a atIndex:4];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ n, b, c, a ]]);
    [stack addArrangedSubview:b];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ n, c, a, b ]]);
    [stack addArrangedSubview:b];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ n, c, a, b ]]);
    ASSERT_TRUE([stack.subviews isEqualToArray:added]);
    pump();
    ASSERT_DOUBLE_EQ(n.frame.origin.x, 0, 1.0);
    ASSERT_DOUBLE_EQ(c.frame.origin.x, NSMaxX(n.frame) + 8, 1.0);
    ASSERT_DOUBLE_EQ(a.frame.origin.x, NSMaxX(c.frame) + 8, 1.0);
    ASSERT_DOUBLE_EQ(b.frame.origin.x, NSMaxX(a.frame) + 8, 1.0);

    /* a view which leaves is no longer arranged */
    [n removeFromSuperview];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ c, a, b ]]);
    NSStackView *other = stack_of(@[ n ], NO, 100, 80);
    [other insertArrangedSubview:a atIndex:0];
    ASSERT_TRUE([stack.arrangedSubviews isEqualToArray:@[ c, b ]]);
    ASSERT_TRUE([other.arrangedSubviews isEqualToArray:@[ a, n ]]);
    [window close];
}

/* A view of 40 x 20 or another size of its own */
@interface CRStackSized : NSView {
@public
    CGFloat ownWidth;
}
@end
@implementation CRStackSized
- (NSSize)intrinsicContentSize { return NSMakeSize(ownWidth, 20); }
@end

static CRStackSized *sized(CGFloat width, NSLayoutPriority hugging) {
    CRStackSized *view = [[CRStackSized alloc] initWithFrame:NSZeroRect];
    view->ownWidth = width;
    [view setContentHuggingPriority:hugging forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentHuggingPriority:hugging forOrientation:NSLayoutConstraintOrientationVertical];
    return view;
}

/* The stack's hugging is what it pulls its edges to its views with, whatever the value is; its content hugging is another
   value and does nothing (macOS 27: views of 40 and 50 in 300 x 100). Equal priorities are left out: which view gives in
   is then up to the engine. */
static void test_hugging_of_a_stack(void) {
    const NSLayoutConstraintOrientation across = NSLayoutConstraintOrientationHorizontal,
                                        down = NSLayoutConstraintOrientationVertical;
    NSStackView *plain = [[NSStackView alloc] initWithFrame:NSZeroRect];
    ASSERT_DOUBLE_EQ([plain huggingPriorityForOrientation:across], 250, 0.001); /* (AppKit's is 249.99998) */
    ASSERT_DOUBLE_EQ([plain huggingPriorityForOrientation:down], 250, 0.001);
    [plain setHuggingPriority:600 forOrientation:across];
    [plain setContentHuggingPriority:300 forOrientation:across];
    ASSERT_EQ([plain huggingPriorityForOrientation:across], 600);
    ASSERT_EQ([plain contentHuggingPriorityForOrientation:across], 300);
    ASSERT_DOUBLE_EQ([plain huggingPriorityForOrientation:down], 250, 0.001);

    const NSLayoutPriority values[] = { 1, 100, 250, 251, 400, 501, 750, 1000 };
    const NSLayoutPriority views[] = { 249, 252, 500, 751 };
    for (size_t i = 0; i < sizeof(values) / sizeof(values[0]); i++) {
        /* a window with the eight stacks of a value, side by side and over each other (not as the content of the window:
           more than 500 would make the window smaller on macOS) */
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        CRStackSized *pairs[4][2][2];
        for (size_t k = 0; k < sizeof(views) / sizeof(views[0]); k++) {
            for (int other = 0; other < 2; other++) { /* 1: the content hugging */
                CRStackSized *a = sized(40, views[k]), *b = sized(50, views[k]);
                pairs[k][other][0] = a;
                pairs[k][other][1] = b;
                NSStackView *stack = stack_of(@[ a, b ], NO, 300, 100);
                stack.frame = NSMakeRect(300 * other, 100 * (CGFloat)k, 300, 100);
                if (other) {
                    [stack setContentHuggingPriority:values[i] forOrientation:across];
                    [stack setContentHuggingPriority:values[i] forOrientation:down];
                } else {
                    [stack setHuggingPriority:values[i] forOrientation:across];
                    [stack setHuggingPriority:values[i] forOrientation:down];
                }
                [content addSubview:stack];
            }
        }
        NSWindow *window = show_window(content, 600, 400);
        NSRect frames[4][2][2];
        for (int n = 0; n < 16; n++) frames[n / 4][n / 2 % 2][n % 2] = pairs[n / 4][n / 2 % 2][n % 2].frame;
        [window close];
        for (size_t k = 0; k < sizeof(views) / sizeof(views[0]); k++) {
            for (int other = 0; other < 2; other++) {
                BOOL stretched = (other ? 250 : values[i]) > views[k];
                NSRect first = frames[k][other][0], second = frames[k][other][1];
                ASSERT_DOUBLE_EQ(first.size.width, stretched ? 242 : 40, 1.0);
                ASSERT_DOUBLE_EQ(second.size.width, 50, 1.0);
                ASSERT_DOUBLE_EQ(first.size.height, stretched ? 100 : 20, 1.0);
                ASSERT_DOUBLE_EQ(second.size.height, stretched ? 100 : 20, 1.0);
            }
        }
    }
}

/* A row in a row which it shares with a view: it takes the room when its hugging, not its content hugging, is less */
static void test_hugging_of_a_stack_in_a_stack(void) {
    const struct { NSLayoutPriority hugging, content, view; CGFloat row, inside; } cases[] = {
        { 1, 250, 249, 242, 40 }, { 100, 250, 249, 242, 40 }, { 400, 250, 249, 40, 40 }, { 750, 1, 249, 40, 40 },
        { 250, 1, 249, 40, 40 }, { 250, 750, 251, 242, -1 }, { 750, 750, 1, 40, 40 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        CRStackSized *inside = sized(40, 250), *beside = sized(50, cases[i].view);
        NSStackView *row = stack_of(@[ inside ], NO, 0, 0);
        [row setHuggingPriority:cases[i].hugging forOrientation:NSLayoutConstraintOrientationHorizontal];
        [row setContentHuggingPriority:cases[i].content forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSStackView *stack = stack_of(@[ row, beside ], NO, 300, 100);
        stack.distribution = NSStackViewDistributionFill;
        NSWindow *window = show_window(stack, 300, 100);
        CGFloat width = row.frame.size.width, inner = inside.frame.size.width;
        [window close];
        ASSERT_DOUBLE_EQ(width, cases[i].row, 1.0);
        if (cases[i].inside >= 0) ASSERT_DOUBLE_EQ(inner, cases[i].inside, 1.0);
    }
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

/* --- Rows which align the baselines of their views (all numbers as measured on macOS 27) --- */

@interface CRStackBlock : NSView /* a view without a text, 30 x 40 */
@end
@implementation CRStackBlock
- (NSSize)intrinsicContentSize { return NSMakeSize(30, 40); }
@end

static NSTextField *text(NSString *string, CGFloat size) {
    NSTextField *label = [NSTextField labelWithString:string];
    label.font = [NSFont systemFontOfSize:size];
    return label;
}

/* From the top of the row to the top of the view */
static CGFloat top_in(NSStackView *row, NSView *view) {
    return row.bounds.size.height - NSMaxY([view alignmentRectForFrame:view.frame]);
}

/* A row in a window, 20 below its top; height 0: as high as its views need */
static NSWindow *show_row(NSStackView *row, NSInteger alignment, CGFloat height) {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 200)];
    row.alignment = alignment;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:row];
    [row.topAnchor constraintEqualToAnchor:root.topAnchor constant:20].active = YES;
    [row.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20].active = YES;
    if (height > 0) [row.heightAnchor constraintEqualToConstant:height].active = YES;
    return show_window(root, 500, 200);
}

/* About how far the baseline of a label is below its top */
static CGFloat baseline_of_label(CGFloat size) {
    CGFloat ascent = 0;
    _crb_font_metrics([NSFont systemFontOfSize:size].familyName, size, 0, &ascent, NULL, NULL);
    return ascent;
}

/* The baselines of a small and a large text are on one line, at the top of a row which is higher, with the last
   baselines at its bottom */
static void test_row_aligns_the_baselines_of_texts(void) {
    for (int last = 0; last < 2; last++) {
        for (int high = 0; high < 2; high++) {
            NSTextField *small = text(@"Ag", 13), *large = text(@"Ag", 30);
            NSStackView *row = stack_of(@[ small, large ], NO, 0, 0);
            NSWindow *window = show_row(row, last ? NSLayoutAttributeLastBaseline : NSLayoutAttributeFirstBaseline, high ? 100 : 0);
            CGFloat height = row.frame.size.height, down = top_in(row, small) - top_in(row, large);
            printf("    %s, %s: row %g high, the texts at %g and %g\n", last ? "last" : "first", high ? "high" : "fitting", height,
                   top_in(row, small), top_in(row, large));
            /* (AppKit: 16 lower; centred it is 9.5) */
            ASSERT_DOUBLE_EQ(down, baseline_of_label(30) - baseline_of_label(13), 2.0);
            ASSERT_DOUBLE_EQ(height, high ? 100 : large.frame.size.height, 1.0);
            ASSERT_DOUBLE_EQ(top_in(row, large), last ? height - large.frame.size.height : 0, 1.0);
            [window close];
        }
    }
}

/* A slider beside its value field: the track is a point above the middle of the field, so that the text of the field and
   one beside the slider would be on one line. The row is as high as the field. */
static void test_row_aligns_a_slider_with_its_value_field(void) {
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    NSTextField *field = [NSTextField textFieldWithString:@"12"];
    [field.widthAnchor constraintEqualToConstant:60].active = YES;
    NSStackView *row = stack_of(@[ slider, field ], NO, 0, 0);
    NSWindow *window = show_row(row, NSLayoutAttributeFirstBaseline, 0);
    CGFloat above = top_in(row, field) + field.frame.size.height / 2 - top_in(row, slider) - slider.frame.size.height / 2;
    printf("    row %g high, slider %g at %g, field %g at %g\n", row.frame.size.height, slider.frame.size.height, top_in(row, slider),
           field.frame.size.height, top_in(row, field));
    ASSERT_DOUBLE_EQ(above, 1, 1.5);
    ASSERT_DOUBLE_EQ(row.frame.size.height, field.frame.size.height, 2.0);
    [window close];

    /* a label on the baseline anchor of a slider: it has its text beside the track, not above it */
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
    NSTextField *label = text(@"Ag", 13);
    slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    for (NSView *view in @[ slider, label ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
        [view.widthAnchor constraintEqualToConstant:80].active = YES;
    }
    [slider.topAnchor constraintEqualToAnchor:root.topAnchor constant:30].active = YES;
    [label.firstBaselineAnchor constraintEqualToAnchor:slider.firstBaselineAnchor].active = YES;
    window = show_window(root, 300, 100);
    printf("    middle of the label %g, of the slider %g\n", NSMidY(label.frame), NSMidY(slider.frame));
    ASSERT_DOUBLE_EQ(NSMidY(label.frame), NSMidY(slider.frame) - 1, 1.5); /* (AppKit: one point lower) */
    [window close];
}

/* Views without a text: a picture stands on the line, others hang from the first baseline and stand on the last one; a
   view without a height goes from the line to the edge */
static void test_row_with_baselines_and_views_without_text(void) {
    for (int last = 0; last < 2; last++) {
        NSInteger alignment = last ? NSLayoutAttributeLastBaseline : NSLayoutAttributeFirstBaseline;
        NSImage *picture = [NSImage imageWithSize:NSMakeSize(32, 32) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [[NSColor redColor] setFill];
            NSRectFill(rect);
            return YES;
        }];
        NSImageView *image = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
        image.image = picture;
        [image.heightAnchor constraintEqualToConstant:32].active = YES;
        CRStackBlock *block = [[CRStackBlock alloc] initWithFrame:NSZeroRect];
        NSView *line = [[NSView alloc] initWithFrame:NSZeroRect];
        [line.widthAnchor constraintEqualToConstant:10].active = YES;
        NSTextField *label = text(@"Ag", 13);
        NSStackView *row = stack_of(@[ block, line, label ], NO, 0, 0);
        NSWindow *window = show_row(row, alignment, 0);
        CGFloat baseline = top_in(row, label) + baseline_of_label(13);
        printf("    %s: row %g, block %g to %g, line %g to %g, label %g\n", last ? "last" : "first", row.frame.size.height,
               top_in(row, block), top_in(row, block) + block.frame.size.height, top_in(row, line),
               top_in(row, line) + line.frame.size.height, top_in(row, label));
        ASSERT_DOUBLE_EQ(block.frame.size.height, 40, 0.5);
        if (last) {
            ASSERT_DOUBLE_EQ(top_in(row, block), 0, 0.5);
            ASSERT_DOUBLE_EQ(40, baseline, 2.0);
            ASSERT_DOUBLE_EQ(top_in(row, line), 0, 0.5);
            ASSERT_DOUBLE_EQ(row.frame.size.height, 43, 2.0);
        } else {
            ASSERT_DOUBLE_EQ(top_in(row, label), 0, 0.5);
            ASSERT_DOUBLE_EQ(top_in(row, block), baseline, 2.0);
            ASSERT_DOUBLE_EQ(row.frame.size.height, 53, 2.0);
            ASSERT_DOUBLE_EQ(top_in(row, line) + line.frame.size.height, row.frame.size.height, 0.5);
        }
        [window close];

        label = text(@"Ag", 13);
        row = stack_of(@[ image, label ], NO, 0, 0);
        window = show_row(row, alignment, 0);
        printf("    %s: row %g, picture %g to %g, label %g\n", last ? "last" : "first", row.frame.size.height, top_in(row, image),
               top_in(row, image) + image.frame.size.height, top_in(row, label));
        ASSERT_DOUBLE_EQ(image.frame.size.height, 32, 0.5);
        ASSERT_DOUBLE_EQ(top_in(row, image), 0, 0.5);
        ASSERT_DOUBLE_EQ(top_in(row, label) + baseline_of_label(13), 32, 2.0);
        ASSERT_DOUBLE_EQ(row.frame.size.height, 35, 2.0);
        [window close];
    }
}

/* A column in a row has the baseline of its first view, or its last one, and a label of several lines that of its first
   or last line */
static void test_row_with_baselines_and_several_lines(void) {
    for (int last = 0; last < 2; last++) {
        for (int kind = 0; kind < 2; kind++) {
            NSView *lines = nil;
            if (kind == 0) {
                NSStackView *column = stack_of(@[ text(@"A", 13), text(@"B", 13), text(@"C", 13) ], YES, 0, 0);
                column.spacing = 0;
                lines = column;
            } else {
                lines = text(@"one\ntwo\nthree", 13);
            }
            NSTextField *label = text(@"Ag", 13);
            NSStackView *row = stack_of(@[ lines, label ], NO, 0, 0);
            NSWindow *window = show_row(row, last ? NSLayoutAttributeLastBaseline : NSLayoutAttributeFirstBaseline, 0);
            CGFloat all = lines.frame.size.height, one = label.frame.size.height;
            printf("    %s, %s: row %g, lines %g at %g, label %g at %g\n", last ? "last" : "first", kind ? "label" : "column",
                   row.frame.size.height, all, top_in(row, lines), one, top_in(row, label));
            ASSERT_TRUE(all > 2 * one);
            ASSERT_DOUBLE_EQ(top_in(row, label) - top_in(row, lines), last ? all - one : 0, 2.0);
            [window close];
        }
    }
}

void run_stack_layout_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_row_aligns_the_baselines_of_texts);
    RUN_TEST(test_row_aligns_a_slider_with_its_value_field);
    RUN_TEST(test_row_with_baselines_and_views_without_text);
    RUN_TEST(test_row_with_baselines_and_several_lines);
    RUN_TEST(test_stack_view_defaults);
    RUN_TEST(test_column_centres_views_and_stretches_those_without_a_width);
    RUN_TEST(test_row_packs_views_at_the_start);
    RUN_TEST(test_row_gives_what_is_left_to_a_view_without_a_width);
    RUN_TEST(test_row_in_a_column_is_as_wide_as_its_views);
    RUN_TEST(test_insert_and_add_move_an_arranged_view);
    RUN_TEST(test_hugging_of_a_stack);
    RUN_TEST(test_hugging_of_a_stack_in_a_stack);
    RUN_TEST(test_toolbar_needs_the_allowed_identifiers);
}
