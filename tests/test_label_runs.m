/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Labels with attributed text of several runs (suite "labelruns"; --suite=labelruns, part of the Windows test program
 * too). A label (labelWithString:, wrappingLabelWithString:) whose attributedStringValue has runs of different fonts or
 * colours draws all of them: its peer is a plain view which draws the text with _CRTextLayout, the same code on every
 * backend. A label of one run keeps the toolkit's label, a field (editable or not) keeps the font and colour of the first
 * run. Checked on pixels (tests/render_view.h): both colours are there, in order; the size of the label is the size of the
 * layout; a wrapping label wraps at the width it gets; setting the string again redraws; the label of one run is the
 * pixels of a label which was given the same text and font as before; a field is plain text; a disabled label is
 * dimmed; a hidden one is not there; a bold value is wider than a regular one (the panel of Quick Look).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRTextLayout.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#include "render_view.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "system_font_measure.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

static NSDictionary *run_attributes(NSColor *colour, BOOL bold, CGFloat size) {
    NSMutableDictionary *a = [NSMutableDictionary dictionary];
    a[NSFontAttributeName] = bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size];
    if (colour) a[NSForegroundColorAttributeName] = colour;
    return a;
}

static NSAttributedString *two_runs(NSString *first, NSColor *firstColour, NSString *second, NSColor *secondColour) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:first attributes:run_attributes(firstColour, YES, 20)]];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:second attributes:run_attributes(secondColour, YES, 20)]];
    return s;
}

static NSAttributedString *red_and_blue(void) {
    return two_runs(@"RedRed ", [NSColor redColor], @"BlueBlue", [NSColor blueColor]);
}

static NSWindow *show_window(NSView *content, CGFloat w, CGFloat h) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* The label at the top left of a plain view of its own size, in a window */
static NSWindow *window_of_label(NSTextField *label, NSView **rootOut) {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 80)];
    NSSize size = label.intrinsicContentSize;
    label.frame = NSMakeRect(10, 10, ceil(size.width), ceil(size.height));
    [root addSubview:label];
    if (rootOut) *rootOut = root;
    return show_window(root, 360, 80);
}

static CRRender render_of(NSWindow *window) {
    [window.contentView setNeedsDisplay:YES];
    pump();
    return render_view(window.contentView);
}

static BOOL is_red(unsigned p) {
    return ((p >> 16) & 255) > 200 && ((p >> 8) & 255) < 90 && (p & 255) < 90;
}

static BOOL is_blue(unsigned p) {
    return (p & 255) > 200 && ((p >> 16) & 255) < 90 && ((p >> 8) & 255) < 90;
}

static BOOL is_dark(unsigned p) {
    return ((p >> 16) & 255) < 90 && ((p >> 8) & 255) < 90 && (p & 255) < 90;
}

typedef struct {
    int count;
    int minX, maxX, minY, maxY;
} Spread;

static Spread spread_of(CRRender r, BOOL (*match)(unsigned)) {
    Spread s = { 0, 100000, -1, 100000, -1 };
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            if (!match(render_pixel(r, x, y))) continue;
            s.count++;
            if (x < s.minX) s.minX = x;
            if (x > s.maxX) s.maxX = x;
            if (y < s.minY) s.minY = y;
            if (y > s.maxY) s.maxY = y;
        }
    }
    return s;
}

/* Writes the picture where CR_LABELRUNS_PICTURES says, for the screenshots of the report (GTK only) */
static void save_picture(CRRender r, const char *name) {
#ifndef _WIN32
    const char *dir = getenv("CR_LABELRUNS_PICTURES");
    if (!dir || !r.pixels) return;
    cairo_surface_t *surface = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width,
                                                                   r.height, r.width * 4);
    char path[1024];
    snprintf(path, sizeof(path), "%s/%s.png", dir, name);
    cairo_surface_write_to_png(surface, path);
    cairo_surface_destroy(surface);
#else
    (void)r;
    (void)name;
#endif
}

/* --- The drawing --- */

static void test_labelruns_two_colours_draw_both(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.attributedStringValue = red_and_blue();
    ASSERT_TRUE([label _isDrawnLabel]);
    NSWindow *window = window_of_label(label, NULL);
    CRRender r = render_of(window);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    save_picture(r, "labelruns-two-colours");
    render_free(r);
    [window close];
    ASSERT_TRUE(red.count > 20);
    ASSERT_TRUE(blue.count > 20);
    ASSERT_TRUE(red.minX >= 10);
    ASSERT_TRUE(red.maxX < blue.minX); /* left to right, in the order of the runs */
    ASSERT_TRUE(blue.maxX < 10 + label.frame.size.width);
    ASSERT_TRUE(abs(red.maxY - blue.maxY) <= 6 && abs(red.minY - blue.minY) <= 6); /* one line */
}

static void test_labelruns_the_text_is_the_string_of_the_runs(void) {
    NSTextField *label = [NSTextField labelWithString:@"before"];
    label.attributedStringValue = red_and_blue();
    ASSERT_TRUE([label.stringValue isEqualToString:@"RedRed BlueBlue"]);
    NSAttributedString *back = label.attributedStringValue;
    ASSERT_TRUE([back.string isEqualToString:@"RedRed BlueBlue"]);
    NSRange range;
    NSDictionary *first = [back attributesAtIndex:0 effectiveRange:&range];
    ASSERT_TRUE([(NSColor *)first[NSForegroundColorAttributeName] redComponent] > 0.9);
    ASSERT_TRUE([(NSColor *)first[NSForegroundColorAttributeName] blueComponent] < 0.1);
    ASSERT_TRUE(range.length < back.length); /* the runs are still two */
}

static void test_labelruns_a_run_without_a_colour_or_font_takes_those_of_the_label(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"Plain text bold text"];
    [s addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:20] range:NSMakeRange(0, 11)];
    [s addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:20] range:NSMakeRange(11, 9)];
    NSTextField *label = [NSTextField labelWithString:@""];
    label.textColor = [NSColor redColor];
    label.attributedStringValue = s;
    ASSERT_TRUE([label _isDrawnLabel]);
    NSWindow *window = window_of_label(label, NULL);
    CRRender r = render_of(window);
    Spread red = spread_of(r, is_red);
    render_free(r);
    [window close];
    ASSERT_TRUE(red.count > 40);
}

/* --- The size --- */

static void test_labelruns_the_size_is_the_size_of_the_layout(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    NSAttributedString *text = red_and_blue();
    label.attributedStringValue = text;
    _CRTextLayout *layout = [[_CRTextLayout alloc] initWithAttributedString:text
                                                                       width:0
                                                               lineBreakMode:NSLineBreakByWordWrapping
                                                                    maxLines:0];
    NSEdgeInsets insets = label.alignmentRectInsets;
    NSSize size = label.intrinsicContentSize;
    ASSERT_DOUBLE_EQ(size.width, ceil(layout.size.width) + insets.left + insets.right, 1.01);
    ASSERT_DOUBLE_EQ(size.height, ceil(layout.size.height), 1.01);
    NSSize fitting = label.fittingSize;
    ASSERT_DOUBLE_EQ(fitting.width, size.width, 1.01);
    ASSERT_DOUBLE_EQ(fitting.height, size.height, 1.01);
    label.frame = NSMakeRect(0, 0, 3, 3);
    [label sizeToFit];
    ASSERT_DOUBLE_EQ(label.frame.size.width, size.width, 1.01);
    ASSERT_DOUBLE_EQ(label.frame.size.height, size.height, 1.01);
}

static void test_labelruns_a_bold_run_makes_the_label_wider(void) {
    NSString *value = @"Wide Open Spaces";
#ifndef _WIN32
    /* how much wider the bold face is depends on the font and, with hinting, on the word: one which shows it */
    CGFloat wider = 0;
    for (NSString *word in @[ @"Wide Open Spaces", @"Illuminations", @"Summer Collection", @"minimum millennium" ]) {
        wider = system_font_text_size(word.UTF8String, 14, YES).width - system_font_text_size(word.UTF8String, 14, NO).width;
        value = word;
        if (wider >= 3) break;
    }
    ASSERT_TRUE(wider >= 3); /* (no bold face, see the message above, or a font which is hardly wider in bold) */
#endif
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] init];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"Artist: " attributes:run_attributes([NSColor grayColor], NO, 14)]];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:value attributes:run_attributes([NSColor grayColor], NO, 14)]];
    NSMutableAttributedString *b = [[NSMutableAttributedString alloc] init];
    [b appendAttributedString:[[NSAttributedString alloc] initWithString:@"Artist: " attributes:run_attributes([NSColor grayColor], NO, 14)]];
    [b appendAttributedString:[[NSAttributedString alloc] initWithString:value attributes:run_attributes([NSColor grayColor], YES, 14)]];
    /* the regular value in a second colour, so that it too is a label of two runs */
    [a addAttribute:NSForegroundColorAttributeName value:[NSColor darkGrayColor] range:NSMakeRange(8, value.length)];
    NSTextField *plainValue = [NSTextField labelWithString:@""];
    plainValue.attributedStringValue = a;
    NSTextField *boldValue = [NSTextField labelWithString:@""];
    boldValue.attributedStringValue = b;
    ASSERT_TRUE([plainValue _isDrawnLabel] && [boldValue _isDrawnLabel]);
#ifdef _WIN32
    ASSERT_TRUE(boldValue.intrinsicContentSize.width > plainValue.intrinsicContentSize.width + 3);
#else
    ASSERT_DOUBLE_EQ(boldValue.intrinsicContentSize.width - plainValue.intrinsicContentSize.width, wider, 1.01);
#endif
}

static void test_labelruns_the_preferred_width_wraps_a_wrapping_label(void) {
    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.attributedStringValue = two_runs(@"The quick brown fox ", [NSColor redColor], @"jumps over the lazy dog and runs", [NSColor blueColor]);
    NSSize wide = label.intrinsicContentSize;
    label.preferredMaxLayoutWidth = 120;
    NSSize narrow = label.intrinsicContentSize;
    ASSERT_TRUE(wide.width > 200);
    ASSERT_TRUE(narrow.width <= 120);
    ASSERT_TRUE(narrow.height > wide.height * 1.5);
}

/* --- Wrapping and the layout --- */

static NSStackView *column_with(NSTextField *label, CGFloat width) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, width, 200)];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    [stack addArrangedSubview:label];
    /* the width of the column is given (the window is as wide as that, not as wide as the text wants) */
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [[stack.widthAnchor constraintEqualToConstant:width] setActive:YES];
    return stack;
}

static void test_labelruns_a_wrapping_label_wraps_at_the_width_it_gets(void) {
    NSAttributedString *text = two_runs(@"The quick brown fox ", [NSColor redColor], @"jumps over the lazy dog and runs", [NSColor blueColor]);
    NSTextField *narrow = [NSTextField wrappingLabelWithString:@""];
    narrow.attributedStringValue = text;
    NSWindow *narrowWindow = show_window(column_with(narrow, 160), 160, 200);
    NSTextField *wide = [NSTextField wrappingLabelWithString:@""];
    wide.attributedStringValue = text;
    NSWindow *wideWindow = show_window(column_with(wide, 900), 900, 200);
    ASSERT_TRUE(narrow.frame.size.width <= 170);
    ASSERT_TRUE(narrow.frame.size.height > wide.frame.size.height * 1.5);
    ASSERT_TRUE(wide.frame.size.height > 10);
    /* both colours are drawn on the wrapped lines, which are below one another */
    CRRender r = render_of(narrowWindow);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    save_picture(r, "labelruns-wrapped");
    render_free(r);
    ASSERT_TRUE(red.count > 20 && blue.count > 20);
    ASSERT_TRUE(blue.maxY > red.maxY);
    ASSERT_TRUE(blue.maxX < 160);
    [narrowWindow close];
    [wideWindow close];
}

static void test_labelruns_a_label_which_does_not_wrap_stays_on_one_line(void) {
    NSAttributedString *text = two_runs(@"The quick brown fox ", [NSColor redColor], @"jumps over the lazy dog and runs", [NSColor blueColor]);
    NSTextField *label = [NSTextField labelWithString:@""];
    label.attributedStringValue = text;
    NSSize size = label.intrinsicContentSize;
    NSWindow *window = show_window(column_with(label, 900), 900, 200);
    ASSERT_DOUBLE_EQ(label.frame.size.height, size.height, 1.01);
    [window close];
}

static void test_labelruns_the_label_is_in_the_layout_like_a_native_one(void) {
    /* a column of two labels: one drawn, one native; the native one is not moved by the drawn one's size */
    NSTextField *drawn = [NSTextField labelWithString:@""];
    drawn.attributedStringValue = red_and_blue();
    NSTextField *native = [NSTextField labelWithString:@"native"];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    [stack addArrangedSubview:drawn];
    [stack addArrangedSubview:native];
    NSWindow *window = show_window(stack, 400, 200);
    ASSERT_TRUE(drawn.frame.size.height > 10 && native.frame.size.height > 10);
    ASSERT_TRUE(fabs(drawn.frame.origin.y - native.frame.origin.y) >= MIN(drawn.frame.size.height, native.frame.size.height));
    ASSERT_DOUBLE_EQ(drawn.frame.size.width, drawn.intrinsicContentSize.width, 1.01);
    [window close];
}

/* --- Setting the string again --- */

static void test_labelruns_setting_the_string_again_redraws(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.attributedStringValue = red_and_blue();
    NSView *root = nil;
    NSWindow *window = window_of_label(label, &root);
    CRRender before = render_of(window);
    Spread red = spread_of(before, is_red), blue = spread_of(before, is_blue);
    render_free(before);
    ASSERT_TRUE(red.maxX < blue.minX);
    /* the colours swap places: the label is as wide as it was, with the blue text first */
    label.attributedStringValue = two_runs(@"BlueBlue ", [NSColor blueColor], @"RedRed", [NSColor redColor]);
    label.frame = NSMakeRect(10, 10, ceil(label.intrinsicContentSize.width), ceil(label.intrinsicContentSize.height));
    CRRender after = render_of(window);
    Spread red2 = spread_of(after, is_red), blue2 = spread_of(after, is_blue);
    render_free(after);
    ASSERT_TRUE(red2.count > 20 && blue2.count > 20);
    ASSERT_TRUE(blue2.maxX < red2.minX);
    ASSERT_TRUE([label.stringValue isEqualToString:@"BlueBlue RedRed"]);
    [window close];
}

static void test_labelruns_a_string_of_one_run_gives_the_native_label_back(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.attributedStringValue = red_and_blue();
    NSView *root = nil;
    NSWindow *window = window_of_label(label, &root);
    ASSERT_TRUE([label _isDrawnLabel]);
    label.attributedStringValue = [[NSAttributedString alloc] initWithString:@"one run" attributes:run_attributes([NSColor blackColor], NO, 14)];
    ASSERT_TRUE(![label _isDrawnLabel]);
    ASSERT_TRUE([label.stringValue isEqualToString:@"one run"]);
    ASSERT_TRUE(label.superview == root);
    label.attributedStringValue = red_and_blue();
    ASSERT_TRUE([label _isDrawnLabel]);
    label.stringValue = @"plain";
    ASSERT_TRUE(![label _isDrawnLabel]);
    ASSERT_TRUE([label.stringValue isEqualToString:@"plain"]);
    ASSERT_TRUE(label.superview == root);
    [window close];
}

/* --- What is not drawn --- */

static void test_labelruns_a_label_of_one_run_is_the_label_it_was(void) {
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:@"Hello world" attributes:run_attributes([NSColor blackColor], YES, 14)];
    NSTextField *a = [NSTextField labelWithString:@""];
    a.attributedStringValue = text;
    NSTextField *b = [NSTextField labelWithString:@"Hello world"];
    b.font = [NSFont boldSystemFontOfSize:14];
    b.textColor = [NSColor blackColor];
    ASSERT_TRUE(![a _isDrawnLabel] && ![b _isDrawnLabel]);
    NSWindow *wa = window_of_label(a, NULL);
    CRRender ra = render_of(wa);
    NSWindow *wb = window_of_label(b, NULL);
    CRRender rb = render_of(wb);
    ASSERT_EQ(ra.width, rb.width);
    ASSERT_EQ(ra.height, rb.height);
    ASSERT_TRUE(render_ink(ra, NSMakeRect(0, 0, ra.width, ra.height)) > 30);
    ASSERT_TRUE(memcmp(ra.pixels, rb.pixels, (size_t)ra.width * (size_t)ra.height * sizeof(unsigned)) == 0);
    render_free(ra);
    render_free(rb);
    [wa close];
    [wb close];
}

static void test_labelruns_a_field_stays_plain_text(void) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 24)];
    field.attributedStringValue = red_and_blue();
    ASSERT_TRUE(![field _isDrawnLabel]);
    ASSERT_TRUE([field.stringValue isEqualToString:@"RedRed BlueBlue"]);
    ASSERT_TRUE(field.textColor.redComponent > 0.9 && field.textColor.blueComponent < 0.1); /* the first run's */
    ASSERT_TRUE(field.isEditable);
    /* also when it looks like a label */
    NSTextField *plain = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 24)];
    plain.editable = NO;
    plain.bezeled = NO;
    plain.drawsBackground = NO;
    plain.attributedStringValue = red_and_blue();
    ASSERT_TRUE(![plain _isDrawnLabel]);
    ASSERT_TRUE([plain.stringValue isEqualToString:@"RedRed BlueBlue"]);
}

static void test_labelruns_a_selectable_label_is_drawn_too(void) {
    /* the labels of these backends have no selection (selectable changes nothing for them): the label is drawn */
    NSTextField *label = [NSTextField labelWithString:@""];
    label.selectable = YES;
    label.attributedStringValue = red_and_blue();
    ASSERT_TRUE([label _isDrawnLabel]);
    ASSERT_TRUE(label.selectable);
    NSWindow *window = window_of_label(label, NULL);
    CRRender r = render_of(window);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    render_free(r);
    [window close];
    ASSERT_TRUE(red.count > 20 && blue.count > 20);
}

/* --- The label's own state --- */

static void test_labelruns_a_disabled_label_is_dimmed(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.attributedStringValue = red_and_blue();
    NSWindow *window = window_of_label(label, NULL);
    CRRender on = render_of(window);
    int redOn = spread_of(on, is_red).count;
    render_free(on);
    label.enabled = NO;
    CRRender off = render_of(window);
    int redOff = spread_of(off, is_red).count;
    int ink = render_ink(off, NSMakeRect(0, 0, off.width, off.height));
    render_free(off);
    [window close];
    ASSERT_TRUE(redOn > 20);
    ASSERT_TRUE(redOff < redOn / 2); /* no pixel is the full red any more */
    ASSERT_TRUE(ink > 0 || redOff == 0);
}

static void test_labelruns_a_hidden_label_draws_nothing(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.hidden = YES;
    label.attributedStringValue = red_and_blue();
    ASSERT_TRUE(label.hidden);
    NSWindow *window = window_of_label(label, NULL);
    CRRender r = render_of(window);
    int red = spread_of(r, is_red).count;
    render_free(r);
    ASSERT_EQ(red, 0);
    label.hidden = NO;
    r = render_of(window);
    red = spread_of(r, is_red).count;
    render_free(r);
    [window close];
    ASSERT_TRUE(red > 20);
}

static void test_labelruns_the_alignment_of_the_label_is_kept(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.alignment = NSTextAlignmentRight;
    label.attributedStringValue = red_and_blue();
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 80)];
    label.frame = NSMakeRect(10, 10, 300, 30);
    [root addSubview:label];
    NSWindow *window = show_window(root, 360, 80);
    CRRender r = render_of(window);
    Spread blue = spread_of(r, is_blue);
    render_free(r);
    [window close];
    ASSERT_TRUE(blue.count > 20);
    ASSERT_TRUE(blue.maxX > 10 + 300 - 12); /* the text ends at the right edge of the label */
}

static void test_labelruns_the_label_truncates_at_the_tail(void) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.attributedStringValue = two_runs(@"The quick brown fox ", [NSColor redColor], @"jumps over the lazy dog and runs", [NSColor blueColor]);
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 80)];
    label.frame = NSMakeRect(10, 10, 140, 30);
    [root addSubview:label];
    NSWindow *window = show_window(root, 360, 80);
    CRRender r = render_of(window);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    render_free(r);
    [window close];
    ASSERT_TRUE(red.count > 20);
    ASSERT_TRUE(red.maxX < 10 + 140 + 1 && blue.maxX < 10 + 140 + 1); /* nothing outside the label */
}

/* --- Clicks --- */

@interface LRClickView : NSView
@property (nonatomic) int downs;
@end
@implementation LRClickView
- (void)mouseDown:(NSEvent *)event { (void)event; self.downs++; }
@end

static void test_labelruns_clicks_fall_through_like_a_label_does(void) {
    LRClickView *root = [[LRClickView alloc] initWithFrame:NSMakeRect(0, 0, 360, 80)];
    NSTextField *drawn = [NSTextField labelWithString:@""];
    drawn.attributedStringValue = red_and_blue();
    drawn.frame = NSMakeRect(10, 10, 200, 30);
    NSTextField *native = [NSTextField labelWithString:@"native"];
    native.frame = NSMakeRect(10, 45, 100, 20);
    [root addSubview:drawn];
    [root addSubview:native];
    NSWindow *window = show_window(root, 360, 80);
    NSView *hitDrawn = [root hitTest:NSMakePoint(20, 20)];
    NSView *hitNative = [root hitTest:NSMakePoint(20, 55)];
    ASSERT_TRUE(hitDrawn == drawn);
    ASSERT_TRUE(hitNative == native); /* the same kind of answer as the native label gives */
    NSEvent *noEvent = nil; /* (what the label does with a press does not depend on it) */
    [hitDrawn mouseDown:noEvent];
    [hitNative mouseDown:noEvent];
    ASSERT_EQ(root.downs, 2); /* both pass the press up to their superview */
    [window close];
}

/* --- Quick Look --- */

/* The rows of the panel: "Artist: " regular, the value in bold (or regular) */
static NSAttributedString *quick_look_line(NSString *label, NSString *value, BOOL boldValue) {
    NSFont *regular = [NSFont systemFontOfSize:14];
    NSFont *bold = [NSFont boldSystemFontOfSize:14];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:label attributes:@{ NSFontAttributeName : regular, NSForegroundColorAttributeName : [NSColor blackColor] }]];
    NSMutableDictionary *value_attributes = [@{ NSFontAttributeName : boldValue ? bold : regular, NSForegroundColorAttributeName : [NSColor blackColor] } mutableCopy];
    if (!boldValue) value_attributes[NSForegroundColorAttributeName] = [NSColor colorWithRed:0.05 green:0.05 blue:0.05 alpha:1];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:value attributes:value_attributes]];
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.alignment = NSTextAlignmentLeft;
    para.lineBreakMode = NSLineBreakByWordWrapping;
    [text addAttribute:NSParagraphStyleAttributeName value:para range:NSMakeRange(0, text.length)];
    return text;
}

static NSStackView *quick_look_panel(BOOL boldValues, NSArray<NSTextField *> **labelsOut) {
    NSArray<NSString *> *names = @[ @"Artist: ", @"Album: ", @"Time: " ];
    NSArray<NSString *> *values = @[ @"Wide Open Spaces", @"Illuminations", @"3:45" ];
    NSMutableArray<NSTextField *> *labels = [NSMutableArray array];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    for (NSUInteger i = 0; i < names.count; i++) {
        NSTextField *label = [NSTextField wrappingLabelWithString:@""];
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.maximumNumberOfLines = 0;
        label.attributedStringValue = quick_look_line(names[i], values[i], boldValues);
        [stack addArrangedSubview:label];
        [labels addObject:label];
    }
    if (labelsOut) *labelsOut = labels;
    return stack;
}

static void test_labelruns_quick_look_values_are_bold(void) {
    NSArray<NSTextField *> *boldLabels = nil, *regularLabels = nil;
    NSStackView *boldPanel = quick_look_panel(YES, &boldLabels);
    NSStackView *regularPanel = quick_look_panel(NO, &regularLabels);
    for (NSTextField *label in boldLabels) ASSERT_TRUE([label _isDrawnLabel]);
    NSWindow *boldWindow = show_window(boldPanel, 300, 100);
    NSWindow *regularWindow = show_window(regularPanel, 300, 100);
    /* a bold value is wider than the same value in the regular font, and the whole panel is darker */
    for (NSUInteger i = 0; i < 3; i++) {
        ASSERT_TRUE(boldLabels[i].intrinsicContentSize.width >= regularLabels[i].intrinsicContentSize.width);
#ifdef _WIN32
        if (i < 2) ASSERT_TRUE(boldLabels[i].intrinsicContentSize.width > regularLabels[i].intrinsicContentSize.width + 2);
    }
#else
    }
    /* by as much as the values are wider in the bold face of the desktop's font (the same words as above) */
    const char *values[] = { "Wide Open Spaces", "Illuminations", "3:45" };
    CGFloat allWider = 0;
    for (NSUInteger i = 0; i < 3; i++) {
        CGFloat wider = system_font_text_size(values[i], 14, YES).width - system_font_text_size(values[i], 14, NO).width;
        allWider += wider;
        ASSERT_DOUBLE_EQ(boldLabels[i].intrinsicContentSize.width - regularLabels[i].intrinsicContentSize.width, wider, 1.01);
    }
    ASSERT_TRUE(allWider >= 3); /* (else the comparison shows nothing: no bold face, see the message above) */
#endif
    CRRender b = render_of(boldWindow), g = render_of(regularWindow);
    int boldInk = spread_of(b, is_dark).count, regularInk = spread_of(g, is_dark).count;
    save_picture(b, "labelruns-quick-look-bold");
    save_picture(g, "labelruns-quick-look-regular");
    render_free(b);
    render_free(g);
    [boldWindow close];
    [regularWindow close];
    ASSERT_TRUE(boldInk > regularInk * 1.05);
}

void run_labelruns_tests(void) {
    printf("\n=== labelruns ===\n");
    RUN_TEST(test_labelruns_two_colours_draw_both);
    RUN_TEST(test_labelruns_the_text_is_the_string_of_the_runs);
    RUN_TEST(test_labelruns_a_run_without_a_colour_or_font_takes_those_of_the_label);
    RUN_TEST(test_labelruns_the_size_is_the_size_of_the_layout);
    RUN_TEST(test_labelruns_a_bold_run_makes_the_label_wider);
    RUN_TEST(test_labelruns_the_preferred_width_wraps_a_wrapping_label);
    RUN_TEST(test_labelruns_a_wrapping_label_wraps_at_the_width_it_gets);
    RUN_TEST(test_labelruns_a_label_which_does_not_wrap_stays_on_one_line);
    RUN_TEST(test_labelruns_the_label_is_in_the_layout_like_a_native_one);
    RUN_TEST(test_labelruns_setting_the_string_again_redraws);
    RUN_TEST(test_labelruns_a_string_of_one_run_gives_the_native_label_back);
    RUN_TEST(test_labelruns_a_label_of_one_run_is_the_label_it_was);
    RUN_TEST(test_labelruns_a_field_stays_plain_text);
    RUN_TEST(test_labelruns_a_selectable_label_is_drawn_too);
    RUN_TEST(test_labelruns_a_disabled_label_is_dimmed);
    RUN_TEST(test_labelruns_a_hidden_label_draws_nothing);
    RUN_TEST(test_labelruns_the_alignment_of_the_label_is_kept);
    RUN_TEST(test_labelruns_the_label_truncates_at_the_tail);
    RUN_TEST(test_labelruns_clicks_fall_through_like_a_label_does);
    RUN_TEST(test_labelruns_quick_look_values_are_bold);
}
