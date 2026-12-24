/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * API calls which programs use and ApeKitten lacked: the curves of NSBezierPath, +[NSColor orangeColor], the content
 * of an NSBox, the clip of an NSScrollView and the exclusive radio buttons. Each has a test here; the drawing ones
 * compare pixels of a rendered image.
 * Suite "apigaps" (--suite=apigaps).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include <cairo.h>
#include <stdint.h>

/* The ARGB32 pixel (premultiplied, native endian) of the image at (x, y) counted from the top; 0 outside */
static uint32_t image_pixel(NSImage *image, int x, int y) {
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!surf) return 0;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    if (x < 0 || y < 0 || x >= w || y >= h) return 0;
    const unsigned char *row = cairo_image_surface_get_data(surf) + (size_t)y * cairo_image_surface_get_stride(surf);
    return ((const uint32_t *)row)[x];
}

#define RED 0xFFFF0000u
#define BLUE 0xFF0000FFu
#define ORANGE 0xFFFF8000u /* 255, 128, 0 */

/* --- +[NSColor orangeColor] --- */

static void test_orange_color_components(void) {
    NSColor *c = [NSColor orangeColor];
    ASSERT_TRUE(c != nil);
    ASSERT_DOUBLE_EQ(c.redComponent, 1.0, 0.001);
    ASSERT_DOUBLE_EQ(c.greenComponent, 0.5, 0.001);
    ASSERT_DOUBLE_EQ(c.blueComponent, 0.0, 0.001);
    ASSERT_DOUBLE_EQ(c.alphaComponent, 1.0, 0.001);
}

static void test_orange_color_fills_with_orange_pixels(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(8, 8) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor orangeColor] setFill];
        NSRectFill(rect);
        return YES;
    }];
    uint32_t px = image_pixel(img, 4, 4);
    ASSERT_EQ((px >> 24) & 0xFF, 0xFF);
    ASSERT_EQ((px >> 16) & 0xFF, 0xFF);
    ASSERT_TRUE(((px >> 8) & 0xFF) >= 0x7F && ((px >> 8) & 0xFF) <= 0x80);
    ASSERT_EQ(px & 0xFF, 0);
}

/* --- NSBezierPath curves --- */

/* A bump: from (0, 0) a cubic curve to (40, 0) with both control points at height 40. The curve peaks at x = 20 at
   height 0.75 * 40 = 30. In the image (40 x 40, not flipped) a point at height y is in the pixel row 39 - y. */
static NSBezierPath *bump(void) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(0, 0)];
    [p curveToPoint:NSMakePoint(40, 0) controlPoint1:NSMakePoint(0, 40) controlPoint2:NSMakePoint(40, 40)];
    return p;
}

static void test_bezier_curve_fill_follows_the_curve(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(40, 40) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor redColor] setFill];
        [bump() fill];
        return YES;
    }];
    /* under the peak: filled; above the peak: nothing */
    ASSERT_EQ(image_pixel(img, 20, 39 - 15), RED);
    ASSERT_EQ(image_pixel(img, 20, 39 - 27), RED);
    ASSERT_EQ(image_pixel(img, 20, 39 - 33), 0);
    ASSERT_EQ(image_pixel(img, 20, 39 - 38), 0);
    /* near the ends the curve is steep (it leaves (0, 0) and (40, 0) straight up): at x = 2 it is at height about 13.6,
       so (2, 3) is inside and (2, 18) outside; the same at the other end */
    ASSERT_EQ(image_pixel(img, 2, 39 - 3), RED);
    ASSERT_EQ(image_pixel(img, 37, 39 - 3), RED);
    ASSERT_EQ(image_pixel(img, 2, 39 - 18), 0);
    ASSERT_EQ(image_pixel(img, 37, 39 - 18), 0);
}

static void test_bezier_curve_stroke_draws_the_line_on_the_curve(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(40, 40) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor blueColor] setStroke];
        NSBezierPath *p = bump();
        p.lineWidth = 3;
        [p stroke];
        return YES;
    }];
    /* the line (3 wide) crosses x = 20 at height 30, which is the edge of the pixel rows 9 and 10 from the top */
    ASSERT_EQ(image_pixel(img, 20, 9), BLUE);
    ASSERT_EQ(image_pixel(img, 20, 10), BLUE);
    /* nothing under the line (a stroke, not a fill), nothing above it */
    ASSERT_EQ(image_pixel(img, 20, 39 - 15), 0);
    ASSERT_EQ(image_pixel(img, 20, 39 - 36), 0);
}

static void test_bezier_curve_chain_with_lines(void) {
    /* line, curve, line: the curve continues from the end of the line, the next line from the end of the curve */
    NSImage *img = [NSImage imageWithSize:NSMakeSize(40, 40) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        NSBezierPath *p = [NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(0, 0)];
        [p lineToPoint:NSMakePoint(10, 0)];
        [p curveToPoint:NSMakePoint(30, 0) controlPoint1:NSMakePoint(10, 40) controlPoint2:NSMakePoint(30, 40)];
        [p lineToPoint:NSMakePoint(40, 0)];
        [p lineToPoint:NSMakePoint(40, 10)];
        [p lineToPoint:NSMakePoint(0, 10)];
        [[NSColor redColor] setFill];
        [p fill];
        return YES;
    }];
    ASSERT_EQ(image_pixel(img, 20, 39 - 20), RED);  /* under the peak (30) */
    ASSERT_EQ(image_pixel(img, 20, 39 - 33), 0);    /* above it */
    ASSERT_EQ(image_pixel(img, 5, 39 - 5), RED);    /* the band of the lines, height 0..10 */
    ASSERT_EQ(image_pixel(img, 35, 39 - 5), RED);
    ASSERT_EQ(image_pixel(img, 5, 39 - 15), 0);
}

static void test_bezier_curve_as_clip(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(40, 40) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [bump() setClip];
        [[NSColor redColor] setFill];
        NSRectFill(rect);
        return YES;
    }];
    ASSERT_EQ(image_pixel(img, 20, 39 - 15), RED);
    ASSERT_EQ(image_pixel(img, 20, 39 - 35), 0);
}

/* --- NSBox --- */

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static NSWindow *show_window(NSView *content, CGFloat w, CGFloat h) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    if (content) win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump(30);
    return win;
}

/* The application keeps a shown window until it is closed: a test's window is closed when its variable goes out of
   scope, also when an assertion returns early */
static void close_window_at_end(NSWindow *__strong *window) {
    [*window close];
}
#define CLOSED_AT_END __attribute__((cleanup(close_window_at_end)))

/* A 200 x 100 box without a title at the top left of a window, and a label which the caller adds */
static NSBox *make_box(NSView *content, NSBoxType type) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = type;
    box.titlePosition = NSNoTitle;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:box];
    [box.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10].active = YES;
    [box.topAnchor constraintEqualToAnchor:content.topAnchor constant:10].active = YES;
    [box.widthAnchor constraintEqualToConstant:200].active = YES;
    [box.heightAnchor constraintEqualToConstant:100].active = YES;
    return box;
}

static NSTextField *pinned_label(NSView *parent, CGFloat inset) {
    NSTextField *l = [NSTextField labelWithString:@"content"];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:l];
    [l.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:inset].active = YES;
    [l.topAnchor constraintEqualToAnchor:parent.topAnchor constant:inset].active = YES;
    return l;
}

static BOOL bounds_in(NSView *v, NSView *ancestor, double *x, double *y, double *w, double *h) {
    return _cr_gtk_test_bounds([v _gtkWidget], [ancestor _gtkWidget], x, y, w, h);
}

static void test_box_holds_subviews_added_to_it(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSBox *box = make_box(content, NSBoxPrimary);
    NSTextField *label = pinned_label(box, 8);
    NSWindow *win CLOSED_AT_END = show_window(content, 300, 200);
    (void)win;
    ASSERT_TRUE(gtk_widget_get_parent([label _gtkWidget]) == [box _gtkWidget]);
    ASSERT_TRUE(gtk_widget_get_mapped([label _gtkWidget]));
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(label, box, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(x, 6, 1.0); /* the frame of a label is two points left of what is at the inset */
    ASSERT_DOUBLE_EQ(y, 8, 1.0);
    ASSERT_TRUE(w > 20 && h > 8);
    ASSERT_TRUE(bounds_in(box, content, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 200, 1.0);
    ASSERT_DOUBLE_EQ(h, 100, 1.0);
}

static void test_box_content_view_fills_the_box_inset_by_the_margins(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSBox *box = make_box(content, NSBoxPrimary);
    NSView *cv = box.contentView;
    ASSERT_TRUE(cv != nil);
    ASSERT_TRUE(cv.superview == box);
    NSWindow *win CLOSED_AT_END = show_window(content, 300, 200);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(cv, box, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(x, 5, 1.0);
    ASSERT_DOUBLE_EQ(y, 5, 1.0);
    ASSERT_DOUBLE_EQ(w, 190, 1.0);
    ASSERT_DOUBLE_EQ(h, 90, 1.0);
    box.contentViewMargins = NSMakeSize(12, 6);
    pump(200);
    ASSERT_TRUE(bounds_in(cv, box, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(x, 12, 1.0);
    ASSERT_DOUBLE_EQ(y, 6, 1.0);
    ASSERT_DOUBLE_EQ(w, 176, 1.0);
    ASSERT_DOUBLE_EQ(h, 88, 1.0);
}

static void test_box_content_view_holds_subviews(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSBox *box = make_box(content, NSBoxPrimary);
    NSTextField *label = pinned_label(box.contentView, 3);
    NSWindow *win CLOSED_AT_END = show_window(content, 300, 200);
    (void)win;
    ASSERT_TRUE(gtk_widget_get_mapped([label _gtkWidget]));
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(label, box, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(x, 6, 1.0); /* the margin 5 and the inset 3, less the two points of a label's frame */
    ASSERT_DOUBLE_EQ(y, 8, 1.0);
    ASSERT_TRUE(w > 20 && h > 8);
}

static void test_box_replaced_content_view(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSBox *box = make_box(content, NSBoxCustom);
    NSView *first = box.contentView;
    NSView *second = [[NSView alloc] initWithFrame:NSZeroRect];
    box.contentView = second;
    ASSERT_TRUE(box.contentView == second);
    ASSERT_TRUE(first.superview == nil);
    ASSERT_TRUE(second.superview == box);
    NSWindow *win CLOSED_AT_END = show_window(content, 300, 200);
    (void)win;
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(second, box, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 188, 1.0); /* a custom box keeps its margins and one point more, as in AppKit */
}

static void test_box_separator_is_a_line_and_the_other_types_are_views(void) {
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    ASSERT_TRUE(GTK_IS_SEPARATOR([line _gtkWidget]));
    ASSERT_TRUE(line.contentView == nil);
    NSBox *panel = [[NSBox alloc] initWithFrame:NSZeroRect];
    ASSERT_EQ(panel.boxType, NSBoxPrimary);
    ASSERT_TRUE(!GTK_IS_SEPARATOR([panel _gtkWidget]));
    ASSERT_TRUE(_cr_view_widget_is_view([panel _gtkWidget]));
    panel.boxType = NSBoxCustom;
    ASSERT_TRUE(_cr_view_widget_is_view([panel _gtkWidget]));
    panel.boxType = NSBoxSeparator;
    ASSERT_TRUE(GTK_IS_SEPARATOR([panel _gtkWidget]));
    panel.boxType = NSBoxSecondary;
    ASSERT_TRUE(_cr_view_widget_is_view([panel _gtkWidget]));
    ASSERT_TRUE(panel.contentView != nil);
}

/* The separators of the programs: in a stack view, a line across the width */
static void test_box_separator_in_a_stack_view_spans_the_width(void) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    NSTextField *above = [NSTextField labelWithString:@"above"];
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    NSTextField *below = [NSTextField labelWithString:@"below"];
    [stack addArrangedSubview:above];
    [stack addArrangedSubview:line];
    [stack addArrangedSubview:below];
    [line.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    NSWindow *win CLOSED_AT_END = show_window(stack, 300, 100);
    (void)win;
    ASSERT_TRUE(GTK_IS_SEPARATOR([line _gtkWidget]));
    ASSERT_TRUE(gtk_widget_get_mapped([line _gtkWidget]));
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(line, stack, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 300, 1.0);
    ASSERT_TRUE(h >= 1 && h <= 3);
}

/* The type changes after the box is in a view: the new widget takes its place */
static void test_box_type_change_inside_a_view(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSBox *box = make_box(content, NSBoxPrimary);
    NSWindow *win CLOSED_AT_END = show_window(content, 300, 200);
    (void)win;
    box.boxType = NSBoxSeparator;
    pump(30);
    ASSERT_TRUE(GTK_IS_SEPARATOR([box _gtkWidget]));
    ASSERT_TRUE(gtk_widget_get_parent([box _gtkWidget]) == [content _gtkWidget]);
    ASSERT_TRUE(gtk_widget_get_mapped([box _gtkWidget]));
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(box, content, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(w, 200, 1.0);
    box.boxType = NSBoxCustom;
    pump(30);
    ASSERT_TRUE(_cr_view_widget_is_view([box _gtkWidget]));
    ASSERT_TRUE(gtk_widget_get_parent([box _gtkWidget]) == [content _gtkWidget]);
    ASSERT_TRUE(gtk_widget_get_mapped([box _gtkWidget]));
    NSTextField *label = pinned_label(box, 4);
    pump(30);
    ASSERT_TRUE(gtk_widget_get_mapped([label _gtkWidget]));
}

/* --- radio buttons --- */

@interface RadioTarget : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *picked;
- (void)pick:(id)sender;
- (void)other:(id)sender;
@end

@implementation RadioTarget
- (instancetype)init {
    self = [super init];
    if (self) _picked = [NSMutableArray array];
    return self;
}
- (void)pick:(id)sender { [_picked addObject:[(NSButton *)sender title]]; }
- (void)other:(id)sender { [_picked addObject:[@"other " stringByAppendingString:[(NSButton *)sender title]]]; }
@end

static NSArray<NSButton *> *add_radios(NSView *parent, RadioTarget *target, SEL action, int count) {
    NSMutableArray *buttons = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        NSButton *b = [NSButton radioButtonWithTitle:[NSString stringWithFormat:@"r%d", i] target:target action:action];
        [parent addSubview:b];
        [buttons addObject:b];
    }
    return buttons;
}

static NSString *states(NSArray<NSButton *> *buttons) {
    NSMutableString *s = [NSMutableString string];
    for (NSButton *b in buttons) [s appendString:b.state == NSControlStateValueOn ? @"1" : @"0"];
    return s;
}

static void test_radio_button_is_a_radio_widget(void) {
    NSButton *r = [NSButton radioButtonWithTitle:@"r" target:nil action:NULL];
    NSButton *c = [NSButton checkboxWithTitle:@"c" target:nil action:NULL];
#if CR_GTK == 3
    ASSERT_TRUE(GTK_IS_RADIO_BUTTON([r _gtkWidget]));
    ASSERT_TRUE(!GTK_IS_RADIO_BUTTON([c _gtkWidget]));
#else
    ASSERT_TRUE(GTK_IS_CHECK_BUTTON([r _gtkWidget]));
#endif
    ASSERT_EQ(r.state, NSControlStateValueOff); /* a new radio button is off (GTK 3 makes it active) */
    ASSERT_EQ(c.state, NSControlStateValueOff);
}

static void test_radio_buttons_of_a_superview_are_exclusive(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSArray<NSButton *> *r = add_radios(parent, t, @selector(pick:), 3);
    ASSERT_TRUE([states(r) isEqualToString:@"000"]);   /* none selected, though GTK 3 has one active per group */
    [r[1] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"010"]);
    [r[2] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"001"]);
    [r[0] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"100"]);
    /* the action came once per selection, from the button which was selected, not from the ones which were switched off */
    ASSERT_EQ(t.picked.count, 3);
    ASSERT_TRUE([t.picked[0] isEqualToString:@"r1"]);
    ASSERT_TRUE([t.picked[1] isEqualToString:@"r2"]);
    ASSERT_TRUE([t.picked[2] isEqualToString:@"r0"]);
}

static void test_radio_button_click_on_the_selected_one_keeps_it(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSArray<NSButton *> *r = add_radios(parent, t, @selector(pick:), 2);
    [r[0] performClick:nil];
    [r[0] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"10"]);
}

static void test_radio_buttons_of_other_superviews_are_not_affected(void) {
    NSView *p1 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSView *p2 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSArray<NSButton *> *a = add_radios(p1, t, @selector(pick:), 3);
    NSArray<NSButton *> *b = add_radios(p2, t, @selector(pick:), 3);
    [a[0] performClick:nil];
    [b[2] performClick:nil];
    ASSERT_TRUE([states(a) isEqualToString:@"100"]);
    ASSERT_TRUE([states(b) isEqualToString:@"001"]);
    [a[1] performClick:nil];
    ASSERT_TRUE([states(a) isEqualToString:@"010"]);
    ASSERT_TRUE([states(b) isEqualToString:@"001"]);
}

static void test_radio_buttons_with_another_action_or_target_are_another_group(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    RadioTarget *t2 = [RadioTarget new];
    NSArray<NSButton *> *a = add_radios(parent, t, @selector(pick:), 2);
    NSArray<NSButton *> *b = add_radios(parent, t, @selector(other:), 2);
    NSArray<NSButton *> *c = add_radios(parent, t2, @selector(pick:), 2);
    [a[0] performClick:nil];
    [b[1] performClick:nil];
    [c[0] performClick:nil];
    ASSERT_TRUE([states(a) isEqualToString:@"10"]);
    ASSERT_TRUE([states(b) isEqualToString:@"01"]);
    ASSERT_TRUE([states(c) isEqualToString:@"10"]);
    [a[1] performClick:nil];
    ASSERT_TRUE([states(a) isEqualToString:@"01"]);
    ASSERT_TRUE([states(b) isEqualToString:@"01"]);
    ASSERT_TRUE([states(c) isEqualToString:@"10"]);
}

static void test_radio_set_state_selects_one_without_the_action_and_none_is_possible(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSArray<NSButton *> *r = add_radios(parent, t, @selector(pick:), 3);
    r[1].state = NSControlStateValueOn;
    ASSERT_TRUE([states(r) isEqualToString:@"010"]);
    r[2].state = NSControlStateValueOn;
    ASSERT_TRUE([states(r) isEqualToString:@"001"]);
    r[2].state = NSControlStateValueOff;
    ASSERT_TRUE([states(r) isEqualToString:@"000"]);
    [r[0] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"100"]);
    ASSERT_EQ(t.picked.count, 1); /* only the click sent the action */
}

/* A state set before the button is in the superview stays, the others of the group give way to it */
static void test_radio_state_set_before_adding_stays(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSButton *a = [NSButton radioButtonWithTitle:@"a" target:t action:@selector(pick:)];
    NSButton *b = [NSButton radioButtonWithTitle:@"b" target:t action:@selector(pick:)];
    NSButton *c = [NSButton radioButtonWithTitle:@"c" target:t action:@selector(pick:)];
    b.state = NSControlStateValueOn;
    [parent addSubview:a];
    [parent addSubview:b];
    [parent addSubview:c];
    ASSERT_TRUE([states(@[a, b, c]) isEqualToString:@"010"]);
    ASSERT_EQ(t.picked.count, 0);
}

static void test_radio_button_leaves_its_group_when_removed(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSArray<NSButton *> *r = add_radios(parent, t, @selector(pick:), 3);
    [r[1] performClick:nil];
    [r[1] removeFromSuperview];
    [r[0] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"110"]);   /* the removed one keeps its state */
    [r[2] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"011"]);   /* the two left are still exclusive */
    /* in another superview it takes part in the group there: selecting one of them switches it off */
    NSView *other = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSArray<NSButton *> *o = add_radios(other, t, @selector(pick:), 2);
    [other addSubview:r[1]];
    ASSERT_TRUE([states(r) isEqualToString:@"011"]);
    [o[0] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"001"]);
    ASSERT_TRUE([states(o) isEqualToString:@"10"]);
}

static void test_radio_group_forms_when_the_action_is_set_later(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSArray<NSButton *> *r = add_radios(parent, t, NULL, 2);
    [r[0] performClick:nil];
    [r[1] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"11"]); /* no action: no group */
    for (NSButton *b in r) b.action = @selector(pick:);
    r[0].state = NSControlStateValueOff;
    r[1].state = NSControlStateValueOff;
    [r[0] performClick:nil];
    [r[1] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"01"]);
}

static void test_button_type_radio_makes_a_radio_button(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSMutableArray<NSButton *> *r = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSButton *b = [[NSButton alloc] initWithFrame:NSZeroRect];
        b.title = [NSString stringWithFormat:@"r%d", i];
        b.buttonType = NSButtonTypeRadio;
        b.target = t;
        b.action = @selector(pick:);
        [parent addSubview:b];
        [r addObject:b];
    }
    [r[2] performClick:nil];
    [r[0] performClick:nil];
    ASSERT_TRUE([states(r) isEqualToString:@"100"]);
    ASSERT_EQ(t.picked.count, 2);
}

static void test_checkboxes_are_not_exclusive(void) {
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    RadioTarget *t = [RadioTarget new];
    NSMutableArray<NSButton *> *c = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSButton *b = [NSButton checkboxWithTitle:@"c" target:t action:@selector(pick:)];
        [parent addSubview:b];
        [c addObject:b];
    }
    [c[0] performClick:nil];
    [c[2] performClick:nil];
    ASSERT_TRUE([states(c) isEqualToString:@"101"]);
}

/* --- NSScrollView with the document an NSStackView of 40 labels --- */

static NSStackView *stack_of_labels(int count, BOOL autolayout) {
    NSStackView *doc = [[NSStackView alloc] initWithFrame:NSZeroRect];
    doc.orientation = NSUserInterfaceLayoutOrientationVertical;
    doc.alignment = NSLayoutAttributeLeading;
    doc.translatesAutoresizingMaskIntoConstraints = !autolayout;
    for (int i = 0; i < count; i++) {
        [doc addArrangedSubview:[NSTextField labelWithString:[NSString stringWithFormat:@"label %d", i]]];
    }
    return doc;
}

/* The scroll view is the content view of the window: it has the size of the window, the document is longer and is
   scrolled (its widget is taller than the scroll view), the window is not made taller by the document */
static void test_scroll_view_as_window_content_is_clipped_to_the_window(void) {
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    sv.hasVerticalScroller = YES;
    NSStackView *doc = stack_of_labels(40, NO);
    sv.documentView = doc;
    NSWindow *win CLOSED_AT_END = show_window(sv, 300, 200);
    double x, y, w, h;
    ASSERT_TRUE(_cr_gtk_test_bounds([sv _gtkWidget], _cr_gtk_toplevel([sv _gtkWidget]), &x, &y, &w, &h));
    ASSERT_TRUE(h <= 201);
    ASSERT_DOUBLE_EQ(w, 300, 1.0);
    ASSERT_TRUE(win.frame.size.height < 260);
    ASSERT_TRUE(_cr_gtk_height([doc _gtkWidget]) > 400);
}

/* The scroll view pinned to the edges of the content view of a window, the document pinned to the clip view */
static void test_scroll_view_pinned_to_the_window_is_clipped_to_it(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    sv.hasVerticalScroller = YES;
    NSStackView *doc = stack_of_labels(40, YES);
    sv.documentView = doc;
    [content addSubview:sv];
    [sv.leadingAnchor constraintEqualToAnchor:content.leadingAnchor].active = YES;
    [sv.trailingAnchor constraintEqualToAnchor:content.trailingAnchor].active = YES;
    [sv.topAnchor constraintEqualToAnchor:content.topAnchor].active = YES;
    [sv.bottomAnchor constraintEqualToAnchor:content.bottomAnchor].active = YES;
    [doc.topAnchor constraintEqualToAnchor:sv.contentView.topAnchor].active = YES;
    [doc.leadingAnchor constraintEqualToAnchor:sv.contentView.leadingAnchor].active = YES;
    [doc.trailingAnchor constraintEqualToAnchor:sv.contentView.trailingAnchor].active = YES;
    NSWindow *win CLOSED_AT_END = show_window(content, 300, 200);
    double x, y, w, h;
    ASSERT_TRUE(bounds_in(sv, content, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(h, 200, 1.0);
    ASSERT_DOUBLE_EQ(w, 300, 1.0);
    ASSERT_TRUE(win.frame.size.height < 260);
    ASSERT_TRUE(_cr_gtk_height([doc _gtkWidget]) > 400);
}

/* --- Scrolling tells the clip view's observers (NSViewBoundsDidChangeNotification) --- */

@interface CRScrollCounter : NSObject
@property (nonatomic) int changes;
@end

@implementation CRScrollCounter
- (void)changed:(NSNotification *)n {
    (void)n;
    self.changes++;
}
@end

@interface CRTallDocument : NSView
@end

@implementation CRTallDocument
- (BOOL)isFlipped {
    return YES;
}
@end

static void test_scrolling_posts_bounds_changed_notifications(void) {
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    sv.hasVerticalScroller = YES;
    NSView *doc = [[CRTallDocument alloc] initWithFrame:NSMakeRect(0, 0, 280, 2000)];
    doc.translatesAutoresizingMaskIntoConstraints = NO;
    sv.documentView = doc;
    [doc.widthAnchor constraintEqualToConstant:280].active = YES;
    [doc.heightAnchor constraintEqualToConstant:2000].active = YES;
    NSWindow *win CLOSED_AT_END = show_window(sv, 300, 200);
    (void)win;
    CRScrollCounter *counter = [[CRScrollCounter alloc] init];
    sv.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:counter selector:@selector(changed:)
                                               name:NSViewBoundsDidChangeNotification object:sv.contentView];
    [doc scrollPoint:NSMakePoint(0, 500)];
    ASSERT_DOUBLE_EQ(sv.documentVisibleRect.origin.y, 500.0, 1.0);
    ASSERT_TRUE(counter.changes >= 1);
    int before = counter.changes;
    [doc scrollPoint:NSMakePoint(0, 900)];
    ASSERT_TRUE(counter.changes > before);
    ASSERT_DOUBLE_EQ(sv.documentVisibleRect.origin.y, 900.0, 1.0);
    [NSNotificationCenter.defaultCenter removeObserver:counter];
}

/* The scroll view with a height constraint among other views of a stack */
static void test_scroll_view_with_a_height_in_a_stack_keeps_it(void) {
    NSStackView *root = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    root.orientation = NSUserInterfaceLayoutOrientationVertical;
    root.alignment = NSLayoutAttributeLeading;
    NSTextField *head = [NSTextField labelWithString:@"head"];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    sv.hasVerticalScroller = YES;
    NSStackView *doc = stack_of_labels(40, YES);
    sv.documentView = doc;
    [sv.widthAnchor constraintEqualToConstant:240].active = YES;
    [sv.heightAnchor constraintEqualToConstant:100].active = YES;
    NSTextField *tail = [NSTextField labelWithString:@"tail"];
    [root addArrangedSubview:head];
    [root addArrangedSubview:sv];
    [root addArrangedSubview:tail];
    NSWindow *win CLOSED_AT_END = show_window(root, 300, 300);
    (void)win;
    double x, y, w, h, tx, ty, tw, th;
    ASSERT_TRUE(bounds_in(sv, root, &x, &y, &w, &h));
    ASSERT_DOUBLE_EQ(h, 100, 1.0);
    ASSERT_DOUBLE_EQ(w, 240, 1.0);
    ASSERT_TRUE(bounds_in(tail, root, &tx, &ty, &tw, &th));
    ASSERT_TRUE(ty >= y + h - 1);   /* the next view starts below the scroll view, not inside the long document */
    ASSERT_TRUE(_cr_gtk_height([doc _gtkWidget]) > 400);
}

/* Pixels: the box draws itself (called by hand into an image of its size) */
static NSImage *render_box(NSBox *box, CGFloat w, CGFloat h) {
    box.frame = NSMakeRect(0, 0, w, h);
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [img lockFocus];
    [box drawRect:NSMakeRect(0, 0, w, h)];
    [img unlockFocus];
    return img;
}

static void test_box_custom_draws_fill_and_border(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = NSBoxCustom;
    box.fillColor = [NSColor redColor];
    box.borderColor = [NSColor blueColor];
    box.borderWidth = 2;
    box.cornerRadius = 0;
    NSImage *img = render_box(box, 40, 30);
    /* the border is 2 wide on every edge (the corner pixels are partly covered by the round join: not compared) */
    ASSERT_EQ(image_pixel(img, 20, 0), BLUE);
    ASSERT_EQ(image_pixel(img, 20, 1), BLUE);
    ASSERT_EQ(image_pixel(img, 20, 28), BLUE);
    ASSERT_EQ(image_pixel(img, 20, 29), BLUE);
    ASSERT_EQ(image_pixel(img, 0, 15), BLUE);
    ASSERT_EQ(image_pixel(img, 1, 15), BLUE);
    ASSERT_EQ(image_pixel(img, 38, 15), BLUE);
    ASSERT_EQ(image_pixel(img, 39, 15), BLUE);
    ASSERT_EQ(image_pixel(img, 20, 2), RED);
    ASSERT_EQ(image_pixel(img, 2, 15), RED);
    ASSERT_EQ(image_pixel(img, 2, 2), RED);
    ASSERT_EQ(image_pixel(img, 20, 15), RED);
    ASSERT_EQ(image_pixel(img, 37, 27), RED);
}

static void test_box_custom_corner_radius_rounds_the_corners(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = NSBoxCustom;
    box.fillColor = [NSColor redColor];
    box.borderWidth = 0;
    box.cornerRadius = 12;
    NSImage *img = render_box(box, 40, 40);
    ASSERT_EQ(image_pixel(img, 0, 0), 0);      /* the corner is cut off */
    ASSERT_EQ(image_pixel(img, 39, 39), 0);
    ASSERT_EQ(image_pixel(img, 20, 0), RED);   /* the straight edge is filled up to its end */
    ASSERT_EQ(image_pixel(img, 0, 20), RED);
    ASSERT_EQ(image_pixel(img, 20, 20), RED);
}

static void test_box_custom_without_fill_leaves_the_inside_clear(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = NSBoxCustom;
    box.borderColor = [NSColor blueColor];
    box.borderWidth = 1;
    NSImage *img = render_box(box, 20, 20);
    ASSERT_EQ(image_pixel(img, 10, 0), BLUE);
    ASSERT_EQ(image_pixel(img, 0, 10), BLUE);
    ASSERT_EQ(image_pixel(img, 10, 10), 0);
}

static void test_box_primary_draws_a_panel_with_a_border(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.titlePosition = NSNoTitle;
    NSImage *img = render_box(box, 60, 40);
    ASSERT_TRUE((image_pixel(img, 30, 20) >> 24) != 0);  /* the panel is not clear */
    ASSERT_TRUE((image_pixel(img, 30, 0) >> 24) != 0);   /* the border on the top edge */
    ASSERT_EQ(image_pixel(img, 0, 0), 0);                /* the corner is rounded */
}

/* The title is above the border, which is below it, and drawn with the font of the box */
static void test_box_draws_its_title_above_the_border(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.title = @"MMMM";
    NSImage *img = render_box(box, 100, 60);
    NSRect title = box.titleRect;
    int line = (int)title.size.height - 2, inked = 0; /* (the picture's rows go down) */
    for (int y = 0; y < line; y++) {
        for (int x = 0; x < 100; x++) {
            if ((image_pixel(img, x, y) >> 24) == 0) continue;
            ASSERT_TRUE(x >= title.origin.x && x <= NSMaxX(title));
            inked++;
        }
    }
    ASSERT_TRUE(inked > 40);
    ASSERT_TRUE((image_pixel(img, 90, line) >> 24) != 0); /* the border */
    box.title = @"";
    img = render_box(box, 100, 60);
    for (int x = 0; x < 100; x++) ASSERT_EQ(image_pixel(img, x, line / 2), 0);
}

/* --- types as loose as Apple's (__kindof, __covariant) --- */

/* A compile-time test: these assignments need no cast with Apple's headers */
#pragma clang diagnostic push
#pragma clang diagnostic error "-Wincompatible-pointer-types"
static void test_kindof_and_covariant_declarations(void) {
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.documentView = [[NSTextView alloc] initWithFrame:NSZeroRect];
    NSTextView *text = sv.documentView;
    ASSERT_TRUE(text != nil);
    NSTextView *clipped = sv.contentView.documentView;
    ASSERT_TRUE(clipped == text);

    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    NSSearchFieldCell *cell = search.cell;
    (void)cell;

    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    NSTableCellView *view = [table makeViewWithIdentifier:@"none" owner:nil];
    ASSERT_TRUE(view == nil);

    NSArray<NSString *> *strings = @[ @"a" ];
    NSArray<NSObject *> *objects = strings;
    NSDictionary<NSString *, NSString *> *dict = @{ @"a" : @"b" };
    NSDictionary<NSObject *, NSObject *> *anyDict = dict;
    NSSet<NSString *> *set = [NSSet setWithArray:strings];
    NSSet<NSObject *> *anySet = set;
    NSOrderedSet<NSString *> *ordered = nil;
    NSOrderedSet<NSObject *> *anyOrdered = ordered;
    ASSERT_TRUE(objects.count == 1 && anyDict.count == 1 && anySet.count == 1 && anyOrdered == nil);
}
#pragma clang diagnostic pop

/* There are none on Linux: an item can be set up, and says that it is not there */
static void test_status_items_are_never_visible(void) {
    NSStatusItem *item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    ASSERT_TRUE(item != nil && item.button != nil);
    item.button.toolTip = @"Tip";
    item.menu = [[NSMenu alloc] initWithTitle:@""];
    ASSERT_TRUE(!item.visible);
    item.visible = YES;
    ASSERT_TRUE(!item.visible);
    [[NSStatusBar systemStatusBar] removeStatusItem:item];
    ASSERT_TRUE(!item.visible);
}

void run_api_gaps_tests(void) {
    RUN_TEST(test_status_items_are_never_visible);
    RUN_TEST(test_kindof_and_covariant_declarations);
    RUN_TEST(test_box_holds_subviews_added_to_it);
    RUN_TEST(test_box_content_view_fills_the_box_inset_by_the_margins);
    RUN_TEST(test_box_content_view_holds_subviews);
    RUN_TEST(test_box_replaced_content_view);
    RUN_TEST(test_box_separator_is_a_line_and_the_other_types_are_views);
    RUN_TEST(test_box_separator_in_a_stack_view_spans_the_width);
    RUN_TEST(test_box_type_change_inside_a_view);
    RUN_TEST(test_box_custom_draws_fill_and_border);
    RUN_TEST(test_box_custom_corner_radius_rounds_the_corners);
    RUN_TEST(test_box_custom_without_fill_leaves_the_inside_clear);
    RUN_TEST(test_box_primary_draws_a_panel_with_a_border);
    RUN_TEST(test_box_draws_its_title_above_the_border);
    RUN_TEST(test_radio_button_is_a_radio_widget);
    RUN_TEST(test_radio_buttons_of_a_superview_are_exclusive);
    RUN_TEST(test_radio_button_click_on_the_selected_one_keeps_it);
    RUN_TEST(test_radio_buttons_of_other_superviews_are_not_affected);
    RUN_TEST(test_radio_buttons_with_another_action_or_target_are_another_group);
    RUN_TEST(test_radio_set_state_selects_one_without_the_action_and_none_is_possible);
    RUN_TEST(test_radio_state_set_before_adding_stays);
    RUN_TEST(test_radio_button_leaves_its_group_when_removed);
    RUN_TEST(test_radio_group_forms_when_the_action_is_set_later);
    RUN_TEST(test_button_type_radio_makes_a_radio_button);
    RUN_TEST(test_checkboxes_are_not_exclusive);
    RUN_TEST(test_scroll_view_as_window_content_is_clipped_to_the_window);
    RUN_TEST(test_scroll_view_pinned_to_the_window_is_clipped_to_it);
    RUN_TEST(test_scroll_view_with_a_height_in_a_stack_keeps_it);
    RUN_TEST(test_scrolling_posts_bounds_changed_notifications);
    RUN_TEST(test_orange_color_components);
    RUN_TEST(test_orange_color_fills_with_orange_pixels);
    RUN_TEST(test_bezier_curve_fill_follows_the_curve);
    RUN_TEST(test_bezier_curve_stroke_draws_the_line_on_the_curve);
    RUN_TEST(test_bezier_curve_chain_with_lines);
    RUN_TEST(test_bezier_curve_as_clip);
}
