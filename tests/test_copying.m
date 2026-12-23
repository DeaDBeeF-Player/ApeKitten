/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite "copying" (GTK and Windows): equality of colours, as AppKit has it (probed on macOS). The Foundation classes
 * are in test_foundation_copy.m.
 */

#import <AppKit/AppKit.h>
#import "test_harness.h"

/* Equal both ways, with the same hash */
static BOOL colors_equal(NSColor *a, NSColor *b) {
    return [a isEqual:b] && [b isEqual:a] && a.hash == b.hash;
}

static BOOL colors_differ(NSColor *a, NSColor *b) {
    return ![a isEqual:b] && ![b isEqual:a];
}

static NSColor *rgb(CGFloat r, CGFloat alpha) {
    return [NSColor colorWithRed:r green:0.3 blue:0.4 alpha:alpha];
}

static void test_color_equality_of_components(void) {
    ASSERT_TRUE(rgb(0.2, 1) != rgb(0.2, 1));
    ASSERT_TRUE(colors_equal(rgb(0.2, 1), rgb(0.2, 1)));
    ASSERT_TRUE(colors_differ(rgb(0.2, 1), rgb(0.2, 0.5)));
    ASSERT_TRUE(colors_differ(rgb(0.2, 1), rgb(0.201, 1)));
    /* the components are compared as floats */
    ASSERT_TRUE(colors_equal(rgb(0.2, 1), rgb(0.2 + 1e-9, 1)));
    ASSERT_TRUE(colors_differ(rgb(0.2, 1), rgb(0.2 + 1e-5, 1)));
    ASSERT_TRUE(colors_equal(rgb(-0.0, 1), rgb(0.0, 1)));
    ASSERT_TRUE(colors_differ(rgb(NAN, 1), rgb(NAN, 1)));
    ASSERT_TRUE(![rgb(0.2, 1) isEqual:nil]);
    ASSERT_TRUE(![rgb(0.2, 1) isEqual:@"x"]);

    CGFloat red[] = { 1, 0, 0, 1 };
    NSColor *c = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    ASSERT_TRUE(colors_equal(c, [NSColor colorWithRed:1 green:0 blue:0 alpha:1]));
    ASSERT_TRUE(colors_equal(c, [NSColor colorWithColorSpace:NSColorSpace.sRGBColorSpace components:red count:4]));
    ASSERT_TRUE(colors_equal(c, [NSColor colorWithHue:0 saturation:1 brightness:1 alpha:1]));
    ASSERT_TRUE(colors_equal(c, NSColor.redColor));
    ASSERT_TRUE([@[ rgb(0.1, 1), c ] containsObject:NSColor.redColor]);
    ASSERT_EQ(([NSSet setWithArray:@[ c, NSColor.redColor, NSColor.blueColor ]].count), 2);
}

/* The same components in another colour space are another colour, until they are converted */
static void test_color_equality_of_color_spaces(void) {
    NSColorSpace *space = NSColorSpace.sRGBColorSpace;
    NSColor *white = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    ASSERT_TRUE(colors_equal(NSColor.whiteColor, [NSColor colorWithWhite:1 alpha:1]));
    ASSERT_TRUE(colors_differ(NSColor.whiteColor, white));
    ASSERT_TRUE(colors_equal([NSColor.whiteColor colorUsingColorSpace:space], white));
    ASSERT_TRUE(colors_equal(NSColor.grayColor, [NSColor colorWithWhite:0.5 alpha:1]));
    ASSERT_TRUE(colors_differ(NSColor.grayColor, [NSColor colorWithRed:0.5 green:0.5 blue:0.5 alpha:1]));
    ASSERT_TRUE(colors_equal(NSColor.clearColor, [NSColor colorWithWhite:0 alpha:0]));
    ASSERT_TRUE(colors_differ(NSColor.clearColor, [NSColor colorWithRed:0 green:0 blue:0 alpha:0]));

    NSColor *device = [NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1];
    ASSERT_TRUE(colors_equal(device, [NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1]));
    ASSERT_TRUE(colors_differ(device, NSColor.redColor));
    ASSERT_TRUE(colors_equal([device colorUsingColorSpace:space], NSColor.redColor));

    /* another alpha keeps the space */
    ASSERT_TRUE(colors_equal([NSColor.whiteColor colorWithAlphaComponent:0.5], [NSColor colorWithWhite:1 alpha:0.5]));
    ASSERT_TRUE(colors_equal([device colorWithAlphaComponent:0.5], [NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:0.5]));
}

/* A semantic colour is equal to itself, not to the colour which it has at the moment */
static void test_color_equality_of_semantic_colors(void) {
    NSColorSpace *space = NSColorSpace.sRGBColorSpace;
    ASSERT_TRUE(colors_equal(NSColor.labelColor, NSColor.labelColor));
    ASSERT_TRUE(colors_equal(NSColor.systemRedColor, NSColor.systemRedColor));
    ASSERT_TRUE(colors_differ(NSColor.labelColor, NSColor.secondaryLabelColor));
    NSColor *now = [NSColor.systemRedColor colorUsingColorSpace:space];
    ASSERT_DOUBLE_EQ(now.greenComponent, NSColor.systemRedColor.greenComponent, 1e-9);
    ASSERT_TRUE(colors_differ(NSColor.systemRedColor, now));
    ASSERT_TRUE(colors_equal([NSColor.systemRedColor colorUsingColorSpace:space], now));
    ASSERT_TRUE(colors_differ([NSColor.systemRedColor colorWithAlphaComponent:1], NSColor.systemRedColor));
    ASSERT_TRUE(colors_equal([NSColor.systemRedColor colorWithAlphaComponent:0.5],
                             [NSColor.systemRedColor colorWithAlphaComponent:0.5]));
}

/* Text runs of equal colours are one run */
static void test_color_equality_merges_text_runs(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"ab"];
    [s addAttribute:NSForegroundColorAttributeName value:rgb(0.2, 1) range:NSMakeRange(0, 1)];
    [s addAttribute:NSForegroundColorAttributeName value:rgb(0.2, 1) range:NSMakeRange(1, 1)];
    NSRange range = NSMakeRange(0, 0);
    [s attribute:NSForegroundColorAttributeName atIndex:0 longestEffectiveRange:&range inRange:NSMakeRange(0, 2)];
    ASSERT_EQ(range.length, 2);
    NSAttributedString *same = [[NSAttributedString alloc] initWithString:@"ab"
                                                               attributes:@{ NSForegroundColorAttributeName : rgb(0.2, 1) }];
    ASSERT_TRUE([same isEqual:s]);
}

void run_copying_tests(void) {
    RUN_TEST(test_color_equality_of_components);
    RUN_TEST(test_color_equality_of_color_spaces);
    RUN_TEST(test_color_equality_of_semantic_colors);
    RUN_TEST(test_color_equality_merges_text_runs);
}
