/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * test_affine_transform.m: NSAffineTransform and its drawing. The numbers are those of macOS's Foundation and AppKit
 * for the same calls.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRDrawing.h"
#include <cairo.h>
#include <math.h>
#include <stdint.h>

#define ASSERT_TRANSFORM(t, a, b, c, d, x, y) do { \
    NSAffineTransformStruct _s = (t).transformStruct; \
    ASSERT_DOUBLE_EQ(_s.m11, (a), 1e-9); \
    ASSERT_DOUBLE_EQ(_s.m12, (b), 1e-9); \
    ASSERT_DOUBLE_EQ(_s.m21, (c), 1e-9); \
    ASSERT_DOUBLE_EQ(_s.m22, (d), 1e-9); \
    ASSERT_DOUBLE_EQ(_s.tX, (x), 1e-9); \
    ASSERT_DOUBLE_EQ(_s.tY, (y), 1e-9); \
} while (0)

/* translate (10, 20), rotate 30 degrees, scale (2, 3) */
static NSAffineTransform *sample_transform(void) {
    NSAffineTransform *t = [NSAffineTransform transform];
    [t translateXBy:10 yBy:20];
    [t rotateByDegrees:30];
    [t scaleXBy:2 yBy:3];
    return t;
}

static void test_affine_composition_order(void) {
    NSAffineTransform *t = [NSAffineTransform transform];
    ASSERT_TRANSFORM(t, 1, 0, 0, 1, 0, 0);
    [t translateXBy:10 yBy:20];
    [t scaleXBy:2 yBy:3];
    ASSERT_TRANSFORM(t, 2, 0, 0, 3, 10, 20);
    NSPoint p = [t transformPoint:NSMakePoint(1, 1)];
    ASSERT_DOUBLE_EQ(p.x, 12, 1e-9);
    ASSERT_DOUBLE_EQ(p.y, 23, 1e-9);

    t = [NSAffineTransform transform];
    [t scaleXBy:2 yBy:3];
    [t translateXBy:10 yBy:20];
    ASSERT_TRANSFORM(t, 2, 0, 0, 3, 20, 60);
    p = [t transformPoint:NSMakePoint(1, 1)];
    ASSERT_DOUBLE_EQ(p.x, 22, 1e-9);
    ASSERT_DOUBLE_EQ(p.y, 63, 1e-9);
    NSSize size = [t transformSize:NSMakeSize(1, -1)]; /* no translation */
    ASSERT_DOUBLE_EQ(size.width, 2, 1e-9);
    ASSERT_DOUBLE_EQ(size.height, -3, 1e-9);
    [t scaleBy:0.5];
    ASSERT_TRANSFORM(t, 1, 0, 0, 1.5, 20, 60);
}

static void test_affine_rotation(void) {
    NSAffineTransform *t = [NSAffineTransform transform];
    [t rotateByDegrees:90];
    ASSERT_TRANSFORM(t, 0, 1, -1, 0, 0, 0);
    t = [NSAffineTransform transform];
    [t rotateByRadians:M_PI / 6];
    ASSERT_TRANSFORM(t, 0.866025403784, 0.5, -0.5, 0.866025403784, 0, 0);

    t = sample_transform();
    ASSERT_TRANSFORM(t, 1.73205080757, 1, -1.5, 2.59807621135, 10, 20);
    NSPoint p = [t transformPoint:NSMakePoint(5, 7)];
    ASSERT_DOUBLE_EQ(p.x, 8.16025403784, 1e-9);
    ASSERT_DOUBLE_EQ(p.y, 43.1865334795, 1e-9);
    NSSize size = [t transformSize:NSMakeSize(5, 7)];
    ASSERT_DOUBLE_EQ(size.width, -1.83974596216, 1e-9);
    ASSERT_DOUBLE_EQ(size.height, 23.1865334795, 1e-9);
}

static void test_affine_invert(void) {
    NSAffineTransform *t = sample_transform();
    [t invert];
    ASSERT_TRANSFORM(t, 0.433012701892, -0.166666666667, 0.25, 0.288675134595, -9.33012701892, -4.10683602523);
    t = [NSAffineTransform transform];
    [t scaleXBy:0 yBy:1];
    [t invert]; /* no inverse: unchanged (macOS raises) */
    ASSERT_TRANSFORM(t, 0, 0, 0, 1, 0, 0);
}

static void test_affine_append_prepend(void) {
    NSAffineTransform *other = [NSAffineTransform transform];
    [other scaleXBy:5 yBy:7];
    [other translateXBy:1 yBy:2];
    NSAffineTransform *t = sample_transform();
    [t appendTransform:other];
    ASSERT_TRANSFORM(t, 8.66025403784, 7, -7.5, 18.1865334795, 55, 154);
    t = sample_transform();
    [t prependTransform:other];
    ASSERT_TRANSFORM(t, 8.66025403784, 5, -10.5, 18.1865334795, -2.33974596216, 61.3730669589);
    t = sample_transform();
    [t appendTransform:t];
    ASSERT_TRANSFORM(t, 1.5, 4.33012701892, -6.49519052838, 5.25, -2.67949192431, 81.9615242271);
    t = sample_transform();
    [t prependTransform:t];
    ASSERT_TRANSFORM(t, 1.5, 4.33012701892, -6.49519052838, 5.25, -2.67949192431, 81.9615242271);
}

static void test_affine_struct_and_copy(void) {
    NSAffineTransformStruct s = { 1, 2, 3, 4, 5, 6 };
    NSAffineTransform *t = [NSAffineTransform transform];
    t.transformStruct = s;
    NSPoint p = [t transformPoint:NSMakePoint(10, 100)];
    ASSERT_DOUBLE_EQ(p.x, 315, 1e-9);
    ASSERT_DOUBLE_EQ(p.y, 426, 1e-9);
    NSAffineTransform *other = [[NSAffineTransform alloc] initWithTransform:t];
    [t translateXBy:1 yBy:1];
    ASSERT_TRANSFORM(other, 1, 2, 3, 4, 5, 6);
    NSAffineTransform *copy = [other copy];
    ASSERT_TRUE([copy isEqual:other]);
    [copy translateXBy:1 yBy:1];
    ASSERT_TRANSFORM(other, 1, 2, 3, 4, 5, 6);
    ASSERT_TRANSFORM(copy, 1, 2, 3, 4, 9, 12);
    ASSERT_TRUE(![copy isEqual:other]);
}

/* A white 100x100 bitmap which is the current graphics context, with red set as the fill colour */
static CGContextRef begin_drawing(BOOL flipped) {
    CGContextRef c = CGBitmapContextCreateARGB32(100, 100);
    CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    CGContextFillRect(c, CGRectMake(0, 0, 100, 100));
    _CRGraphicsContextPush(c, 100, flipped);
    [[NSColor redColor] setFill];
    return c;
}

/* Is the pixel at (x, y), counted from the top, red? */
static int is_red(CGContextRef c, int x, int y) {
    CGImageRef image = CGBitmapContextCreateImage(c);
    cairo_surface_t *surface = (cairo_surface_t *)image;
    cairo_surface_flush(surface);
    const unsigned char *row = cairo_image_surface_get_data(surface) +
        (size_t)y * cairo_image_surface_get_stride(surface);
    uint32_t pixel = ((const uint32_t *)row)[x];
    CGImageRelease(image);
    return pixel == 0xFFFF0000u;
}

static void test_affine_concat(void) {
    CGContextRef c = begin_drawing(NO);
    NSAffineTransform *t = [NSAffineTransform transform];
    [t scaleXBy:2 yBy:2];
    [t translateXBy:10 yBy:20];
    [t concat];
    NSRectFill(NSMakeRect(0, 0, 10, 10)); /* 20..40 from the left, 40..60 from the bottom */
    _CRGraphicsContextPop();
    ASSERT_TRUE(is_red(c, 21, 41));
    ASSERT_TRUE(is_red(c, 38, 58));
    ASSERT_TRUE(!is_red(c, 18, 50));
    ASSERT_TRUE(!is_red(c, 30, 38));
    ASSERT_TRUE(!is_red(c, 30, 62));
    CGContextRelease(c);

    c = begin_drawing(YES);
    t = [NSAffineTransform transform];
    [t translateXBy:50 yBy:10];
    [t rotateByDegrees:90];
    [t concat];
    NSRectFill(NSMakeRect(0, 0, 30, 10)); /* turned: 40..50 from the left, 10..40 from the top */
    _CRGraphicsContextPop();
    ASSERT_TRUE(is_red(c, 41, 11));
    ASSERT_TRUE(is_red(c, 48, 38));
    ASSERT_TRUE(!is_red(c, 52, 11));
    ASSERT_TRUE(!is_red(c, 38, 11));
    ASSERT_TRUE(!is_red(c, 45, 42));
    CGContextRelease(c);
}

static void test_affine_set(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        CGContextRef c = begin_drawing(flipped);
        NSAffineTransform *move = [NSAffineTransform transform];
        [move translateXBy:30 yBy:0];
        [move concat];
        [move concat]; /* adds up */
        NSRectFill(NSMakeRect(0, 0, 10, 10));
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform *t = [NSAffineTransform transform];
        [t translateXBy:0 yBy:40];
        [t set]; /* replaces, but keeps which way y points */
        NSRectFill(NSMakeRect(0, 0, 10, 10));
        [NSGraphicsContext restoreGraphicsState];
        NSRectFill(NSMakeRect(20, 0, 10, 10)); /* at 80: the two moves are back */
        _CRGraphicsContextPop();
        ASSERT_TRUE(is_red(c, 65, flipped ? 5 : 95));
        ASSERT_TRUE(is_red(c, 5, flipped ? 45 : 55));
        ASSERT_TRUE(!is_red(c, 65, flipped ? 45 : 55));
        ASSERT_TRUE(is_red(c, 85, flipped ? 5 : 95));
        CGContextRelease(c);
    }
}

static void test_affine_bezier_path(void) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.lineWidth = 4;
    [path moveToPoint:NSMakePoint(0, 0)];
    [path lineToPoint:NSMakePoint(20, 0)];
    [path curveToPoint:NSMakePoint(0, 20) controlPoint1:NSMakePoint(20, 15) controlPoint2:NSMakePoint(15, 20)];
    NSAffineTransform *t = [NSAffineTransform transform];
    [t translateXBy:30 yBy:10];
    [t scaleXBy:3 yBy:2];
    NSBezierPath *transformed = [t transformBezierPath:path];
    ASSERT_TRUE(transformed != path);
    ASSERT_DOUBLE_EQ(transformed.lineWidth, 4, 1e-9);

    /* the transformed path covers what the path covers under the transform; the original is as it was */
    CGContextRef expected = begin_drawing(YES);
    [t concat];
    [path fill];
    _CRGraphicsContextPop();
    CGContextRef copied = begin_drawing(YES);
    [transformed fill];
    _CRGraphicsContextPop();
    CGContextRef inPlace = begin_drawing(YES);
    [path transformUsingAffineTransform:t];
    [path fill];
    _CRGraphicsContextPop();
    int filled = 0, differ = 0;
    for (int y = 0; y < 100; y += 3) {
        for (int x = 0; x < 100; x += 3) {
            int red = is_red(expected, x, y);
            filled += red;
            differ += is_red(copied, x, y) != red;
            differ += is_red(inPlace, x, y) != red;
        }
    }
    CGContextRelease(expected);
    CGContextRelease(copied);
    CGContextRelease(inPlace);
    ASSERT_TRUE(filled > 100);
    ASSERT_EQ(differ, 0);
}

void run_affine_transform_tests(void) {
    RUN_TEST(test_affine_composition_order);
    RUN_TEST(test_affine_rotation);
    RUN_TEST(test_affine_invert);
    RUN_TEST(test_affine_append_prepend);
    RUN_TEST(test_affine_struct_and_copy);
    RUN_TEST(test_affine_concat);
    RUN_TEST(test_affine_set);
    RUN_TEST(test_affine_bezier_path);
}
