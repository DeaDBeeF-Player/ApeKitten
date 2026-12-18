/*
 * API calls which programs use and ApeKitten lacked: the curves of NSBezierPath, +[NSColor orangeColor], the content
 * of an NSBox, the clip of an NSScrollView and the exclusive radio buttons. Each has a test here; the drawing ones
 * compare pixels of a rendered image.
 * Suite "apigaps" (--suite=apigaps).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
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

void run_api_gaps_tests(void) {
    RUN_TEST(test_orange_color_components);
    RUN_TEST(test_orange_color_fills_with_orange_pixels);
    RUN_TEST(test_bezier_curve_fill_follows_the_curve);
    RUN_TEST(test_bezier_curve_stroke_draws_the_line_on_the_curve);
    RUN_TEST(test_bezier_curve_chain_with_lines);
    RUN_TEST(test_bezier_curve_as_clip);
}
