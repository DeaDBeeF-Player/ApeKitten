/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CGBitmapContextCreate over the caller's pixels, the images made from such contexts and how they are scaled. Only
 * CoreGraphics calls, shared by the test programs; the expected pixels are those of macOS.
 */
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "test_harness.h"
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

#define SKIP_FIRST ((uint32_t)kCGImageAlphaNoneSkipFirst | (uint32_t)kCGBitmapByteOrder32Little)
#define PREMULTIPLIED ((uint32_t)kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little)

#define RED 0xFFFF0000u
#define GREEN 0xFF00FF00u
#define BLUE 0xFF0000FFu
#define WHITE 0xFFFFFFFFu
#define BLACK 0xFF000000u

static CGContextRef create_context(uint32_t *pixels, int width, int height, int bytesPerRow, uint32_t info) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, width, height, 8, bytesPerRow, space, info);
    CGColorSpaceRelease(space);
    return context;
}

static void fill(CGContextRef c, double red, double green, double blue, double alpha, CGRect rect) {
    CGContextSetRGBFillColor(c, red, green, blue, alpha);
    CGContextFillRect(c, rect);
}

static int near_pixel(uint32_t a, uint32_t b) {
    for (int shift = 0; shift < 32; shift += 8) {
        if (abs((int)((a >> shift) & 255) - (int)((b >> shift) & 255)) > 1) {
            return 0;
        }
    }
    return 1;
}

#define ASSERT_PIXEL(actual, expected) do { \
    uint32_t _p = (actual); \
    if (!near_pixel(_p, (expected))) { \
        fprintf(stderr, "  FAIL %s:%d: %s is %08x, expected %08x\n", __FILE__, __LINE__, #actual, (unsigned)_p, \
                (unsigned)(expected)); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

/* A picture of the pixels (rows top down) */
static CGImageRef create_picture(const uint32_t *pixels, int width, int height) {
    uint32_t *copy = malloc((size_t)width * height * 4);
    memcpy(copy, pixels, (size_t)width * height * 4);
    CGContextRef context = create_context(copy, width, height, width * 4, SKIP_FIRST);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    free(copy);
    return image;
}

static void test_bitmap_context_draws_into_the_callers_pixels(void) {
    uint32_t pixels[4 * 3] = { 0 };
    CGContextRef c = create_context(pixels, 4, 3, 16, SKIP_FIRST);
    ASSERT_TRUE(c != NULL);
    /* y points up: the rect at the origin is in the last row, and it is there as soon as it is drawn */
    fill(c, 1, 0, 0, 1, CGRectMake(0, 0, 1, 1));
    ASSERT_PIXEL(pixels[8] | BLACK, RED);
    ASSERT_PIXEL(pixels[0], 0);
    fill(c, 0.2, 0.4, 0.6, 1, CGRectMake(3, 2, 1, 1));
    ASSERT_PIXEL(pixels[3] | BLACK, 0xFF336699u);
    ASSERT_PIXEL(pixels[11], 0);
    CGContextRelease(c);
}

static void test_bitmap_context_rows_and_initial_contents(void) {
    uint32_t pixels[5 * 2];
    for (int i = 0; i < 10; i++) {
        pixels[i] = 0xFF123456u;
    }
    /* four pixels wide, a row of five */
    CGContextRef c = create_context(pixels, 4, 2, 20, SKIP_FIRST);
    ASSERT_TRUE(c != NULL);
    ASSERT_EQ(pixels[0], 0xFF123456u);
    fill(c, 0, 1, 0, 1, CGRectMake(0, 0, 4, 1));
    for (int x = 0; x < 4; x++) {
        ASSERT_PIXEL(pixels[x], 0xFF123456u);
        ASSERT_PIXEL(pixels[5 + x] | BLACK, GREEN);
    }
    ASSERT_EQ(pixels[4], 0xFF123456u);
    ASSERT_EQ(pixels[9], 0xFF123456u);
    CGContextRelease(c);
}

static void test_bitmap_context_premultiplied_alpha(void) {
    uint32_t pixels[2] = { 0 };
    CGContextRef c = create_context(pixels, 2, 1, 8, PREMULTIPLIED);
    ASSERT_TRUE(c != NULL);
    fill(c, 1, 0, 0, 0.5, CGRectMake(0, 0, 1, 1));
    ASSERT_PIXEL(pixels[0], 0x80800000u);
    ASSERT_EQ(pixels[1], 0);
    CGContextRelease(c);
}

static void test_bitmap_context_without_data(void) {
    CGContextRef c = create_context(NULL, 4, 4, 0, PREMULTIPLIED);
    ASSERT_TRUE(c != NULL);
    fill(c, 0, 0, 1, 1, CGRectMake(0, 0, 4, 4));
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    ASSERT_EQ(CGImageGetWidth(image), 4);
    ASSERT_EQ(CGImageGetHeight(image), 4);
    uint32_t pixels[16] = { 0 };
    CGContextRef d = create_context(pixels, 4, 4, 16, SKIP_FIRST);
    CGContextDrawImage(d, CGRectMake(0, 0, 4, 4), image);
    ASSERT_PIXEL(pixels[0] | BLACK, BLUE);
    ASSERT_PIXEL(pixels[15] | BLACK, BLUE);
    CGContextRelease(d);
    CGImageRelease(image);
}

static void test_bitmap_context_unsupported_arguments(void) {
    uint32_t pixels[16];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    ASSERT_TRUE(space != NULL);
    ASSERT_TRUE(CGBitmapContextCreate(pixels, 4, 1, 8, 12, space, SKIP_FIRST) == NULL);
    ASSERT_TRUE(CGBitmapContextCreate(pixels, 4, 1, 8, 18, space, SKIP_FIRST) == NULL);
    ASSERT_TRUE(CGBitmapContextCreate(pixels, 4, 1, 8, 0, space, SKIP_FIRST) == NULL);
    ASSERT_TRUE(CGBitmapContextCreate(pixels, 0, 1, 8, 16, space, SKIP_FIRST) == NULL);
    ASSERT_TRUE(CGBitmapContextCreate(pixels, 4, 1, 8, 16, NULL, SKIP_FIRST) == NULL);
    CGColorSpaceRelease(space);
    ASSERT_TRUE(CGColorSpaceCreateWithName((__bridge CFStringRef)@"no such color space") == NULL);
}

static void test_bitmap_context_line_width_is_one(void) {
    uint32_t pixels[4 * 5] = { 0 };
    CGContextRef c = create_context(pixels, 4, 5, 16, SKIP_FIRST);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
    CGContextMoveToPoint(c, 0, 1.5);
    CGContextAddLineToPoint(c, 4, 1.5);
    CGContextStrokePath(c);
    ASSERT_PIXEL(pixels[2 * 4 + 1], 0);
    ASSERT_PIXEL(pixels[3 * 4 + 1] | BLACK, WHITE);
    ASSERT_PIXEL(pixels[4 * 4 + 1], 0);
    CGContextRelease(c);
}

/* The pixels across a line on whole pixels, at the scale of a screen: the line width is in points, 1 at first; there is
   no line of width 0, and a negative width is ignored */
static void test_line_widths_at_a_scale(void) {
    const double widths[5] = { 1, 1, 0, 3, 3 };
    for (int scale = 1; scale <= 2; scale++) {
        for (int kind = 0; kind < 5; kind++) {
            uint32_t pixels[16 * 2] = { 0 };
            CGContextRef c = create_context(pixels, 16, 2, 64, PREMULTIPLIED);
            CGContextScaleCTM(c, scale, scale);
            CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
            if (kind) {
                CGContextSetLineWidth(c, widths[kind]);
            }
            if (kind == 4) {
                CGContextSetLineWidth(c, -1);
            }
            CGContextMoveToPoint(c, 3.5, 0);
            CGContextAddLineToPoint(c, 3.5, 2);
            CGContextStrokePath(c);
            for (int x = 0; x < 16; x++) {
                int inside = fabs((x + 0.5) / scale - 3.5) < widths[kind] / 2;
                ASSERT_PIXEL(pixels[16 + x], inside ? RED : 0);
            }
            CGContextRelease(c);
        }
    }
}

static void test_bitmap_context_image_is_a_copy(void) {
    uint32_t *pixels = calloc(4, 4);
    CGContextRef c = create_context(pixels, 2, 2, 8, SKIP_FIRST);
    fill(c, 1, 0, 0, 1, CGRectMake(0, 0, 2, 2));
    CGImageRef image = CGBitmapContextCreateImage(c);
    ASSERT_TRUE(image != NULL);
    fill(c, 0, 1, 0, 1, CGRectMake(0, 0, 1, 1));
    pixels[1] = BLUE;
    CGContextRelease(c);
    memset(pixels, 0, 16);
    free(pixels);

    uint32_t result[4] = { 0 };
    CGContextRef d = create_context(result, 2, 2, 8, SKIP_FIRST);
    CGContextDrawImage(d, CGRectMake(0, 0, 2, 2), image);
    for (int i = 0; i < 4; i++) {
        ASSERT_PIXEL(result[i] | BLACK, RED);
    }
    CGContextRelease(d);
    CGImageRelease(image);
}

/* The image has the pixels which are in the buffer now, also the ones which the caller wrote, with the same row at
   the top; the alpha byte of a skip first context means nothing */
static void test_bitmap_context_image_of_the_callers_pixels(void) {
    uint32_t pixels[4] = { 0x00FF0000u, 0x0000FF00u, 0x000000FFu, 0x00FFFFFFu };
    CGContextRef c = create_context(pixels, 2, 2, 8, SKIP_FIRST);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);

    uint32_t result[4] = { 0x11111111u, 0x11111111u, 0x11111111u, 0x11111111u };
    CGContextRef d = create_context(result, 2, 2, 8, PREMULTIPLIED);
    CGContextDrawImage(d, CGRectMake(0, 0, 2, 2), image);
    ASSERT_PIXEL(result[0], RED);
    ASSERT_PIXEL(result[1], GREEN);
    ASSERT_PIXEL(result[2], BLUE);
    ASSERT_PIXEL(result[3], WHITE);
    CGContextRelease(d);
    CGImageRelease(image);
}

static void test_interpolation_none_makes_blocks(void) {
    const uint32_t source[4] = { RED, GREEN, BLUE, WHITE };
    CGImageRef image = create_picture(source, 2, 2);
    uint32_t pixels[8 * 8] = { 0 };
    CGContextRef c = create_context(pixels, 8, 8, 32, SKIP_FIRST);
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextDrawImage(c, CGRectMake(0, 0, 8, 8), image);
    for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x++) {
            ASSERT_PIXEL(pixels[y * 8 + x] | BLACK, source[(y / 4) * 2 + x / 4]);
        }
    }
    CGContextRelease(c);
    CGImageRelease(image);
}

/* Not a whole factor: every pixel takes the source pixel under its centre */
static void test_interpolation_none_uneven_scale(void) {
    const uint32_t source[3] = { RED, GREEN, BLUE };
    const int expected[8] = { 0, 0, 0, 1, 1, 2, 2, 2 };
    CGImageRef image = create_picture(source, 3, 1);
    uint32_t pixels[8] = { 0 };
    CGContextRef c = create_context(pixels, 8, 1, 32, SKIP_FIRST);
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextDrawImage(c, CGRectMake(0, 0, 8, 1), image);
    for (int x = 0; x < 8; x++) {
        ASSERT_PIXEL(pixels[x] | BLACK, source[expected[x]]);
    }
    CGContextRelease(c);
    CGImageRelease(image);
}

/* A picture turns and mirrors with the transforms: the first row is at the upper end of the rectangle in user space */
static void test_images_turn_with_the_transform(void) {
    const uint32_t source[4] = { RED, GREEN, BLUE, WHITE };
    const CGAffineTransform transforms[7] = {
        { 1, 0, 0, 1, 0, 0 },  { 0, 1, -1, 0, 0, 0 }, { -1, 0, 0, -1, 0, 0 }, { 0, -1, 1, 0, 0, 0 },
        { -1, 0, 0, 1, 0, 0 }, { 1, 0, 0, -1, 0, 0 }, { 0, 1, 1, 0, 0, 0 },
    };
    CGImageRef image = create_picture(source, 2, 2);
    for (int i = 0; i < 7; i++) {
        uint32_t pixels[8 * 8] = { 0 };
        CGAffineTransform t = transforms[i];
        CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
        CGContextTranslateCTM(c, 4, 4);
        CGContextConcatCTM(c, t);
        CGContextSetInterpolationQuality(c, kCGInterpolationNone);
        CGContextDrawImage(c, CGRectMake(-4, -4, 8, 8), image);
        for (int quarter = 0; quarter < 4; quarter++) {
            /* a quarter of the picture, as a direction from the centre, y up */
            double x = quarter & 1 ? 1 : -1, y = quarter & 2 ? -1 : 1;
            double right = t.a * x + t.c * y, up = t.b * x + t.d * y;
            ASSERT_PIXEL(pixels[(up > 0 ? 2 : 5) * 8 + (right > 0 ? 5 : 2)], source[quarter]);
        }
        CGContextRelease(c);
    }
    CGImageRelease(image);
}

static void test_interpolation_is_part_of_the_state(void) {
    const uint32_t source[2] = { BLACK, WHITE };
    CGImageRef image = create_picture(source, 2, 1);
    uint32_t pixels[8] = { 0 };
    CGContextRef c = create_context(pixels, 8, 1, 32, SKIP_FIRST);
    CGContextSaveGState(c);
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextRestoreGState(c);
    CGContextDrawImage(c, CGRectMake(0, 0, 8, 1), image);
    int between = 0;
    for (int x = 0; x < 8; x++) {
        int green = (pixels[x] >> 8) & 255;
        if (green > 16 && green < 240) {
            between++;
        }
    }
    ASSERT_TRUE(between > 0);
    CGContextRelease(c);
    CGImageRelease(image);
}

/* The number of pixels which are not clear */
static int painted_pixels(const uint32_t *pixels, int count) {
    int painted = 0;
    for (int i = 0; i < count; i++) {
        painted += pixels[i] != 0;
    }
    return painted;
}

/* Nothing is drawn under a transform without an inverse, and everything is again after the state is restored */
static void test_singular_transform_ends_with_the_state(void) {
    const uint32_t source[4] = { RED, GREEN, BLUE, WHITE };
    const CGFloat colours[8] = { 1, 0, 0, 1, 0, 0, 1, 1 };
    CGRect all = CGRectMake(0, 0, 8, 8);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, colours, NULL, 2);
    CGColorSpaceRelease(space);
    CGImageRef image = create_picture(source, 2, 2);
    for (int transform = 0; transform < 6; transform++) {
        for (int operation = 0; operation < 6; operation++) {
            uint32_t pixels[8 * 8] = { 0 };
            CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
            CGContextSetRGBFillColor(c, 1, 0, 0, 1);
            CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
            CGContextSaveGState(c);
            switch (transform) {
            case 0: CGContextScaleCTM(c, 0, 1); break;
            case 1: CGContextScaleCTM(c, 1, 0); break;
            case 2: CGContextScaleCTM(c, 0, 0); break;
            case 3: CGContextScaleCTM(c, NAN, 1); break;
            case 4: CGContextConcatCTM(c, (CGAffineTransform){ 1, 1, 1, 1, 0, 0 }); break;
            case 5:
                CGContextScaleCTM(c, 1e-200, 1e-200);
                CGContextScaleCTM(c, 1e-200, 1e-200);
                break;
            }
            CGContextTranslateCTM(c, 1, 1);
            switch (operation) {
            case 0: CGContextFillRect(c, all); break;
            case 1: CGContextStrokeRect(c, CGRectMake(2, 2, 4, 4)); break;
            case 2: CGContextDrawImage(c, all, image); break;
            case 3:
                CGContextClipToRect(c, all);
                CGContextScaleCTM(c, 2, 2);
                CGContextFillRect(c, all);
                break;
            case 4:
                CGContextAddRect(c, all);
                CGContextAddArc(c, 4, 4, 3, 0, 6, 0);
                CGContextDrawPath(c, kCGPathFillStroke);
                break;
            case 5:
                CGContextDrawLinearGradient(c, gradient, CGPointMake(0, 0), CGPointMake(8, 0),
                                            (CGGradientDrawingOptions)0);
                break;
            }
            if (painted_pixels(pixels, 64) != 0) {
                fprintf(stderr, "  transform %d, operation %d\n", transform, operation);
            }
            ASSERT_EQ(painted_pixels(pixels, 64), 0);
            CGContextRestoreGState(c);
            CGContextFillRect(c, CGRectMake(1, 1, 3, 2));
            ASSERT_EQ(painted_pixels(pixels, 64), 6);
            ASSERT_PIXEL(pixels[6 * 8 + 1], RED);
            CGContextRelease(c);
        }
    }
    CGImageRelease(image);
    CGGradientRelease(gradient);
}

/* The points of a path are transformed when they are added: a path made before is there still */
static void test_singular_transform_keeps_the_path(void) {
    uint32_t pixels[8 * 8] = { 0 };
    CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextAddRect(c, CGRectMake(1, 1, 3, 2));
    CGContextSaveGState(c);
    CGContextScaleCTM(c, 0, 0);
    CGContextAddRect(c, CGRectMake(0, 0, 8, 8));
    CGContextRestoreGState(c);
    CGContextFillPath(c);
    ASSERT_EQ(painted_pixels(pixels, 64), 6);
    ASSERT_PIXEL(pixels[6 * 8 + 1], RED);
    CGContextRelease(c);
}

/* The clip box under a transform without an inverse is in the space of the bitmap */
static void test_clip_box_under_a_singular_transform(void) {
    for (int clipped = 0; clipped < 2; clipped++) {
        for (int kind = 0; kind < 3; kind++) {
            CGContextRef c = create_context(NULL, 20, 20, 0, PREMULTIPLIED);
            CGContextTranslateCTM(c, 3, 4);
            if (clipped) {
                CGContextClipToRect(c, CGRectMake(2, 3, 10, 12));
            } else {
                CGContextScaleCTM(c, 2, 2);
            }
            CGContextScaleCTM(c, kind == 1, kind == 0);
            CGContextTranslateCTM(c, 5, 5);
            CGRect box = CGContextGetClipBoundingBox(c);
            ASSERT_DOUBLE_EQ(box.origin.x, clipped ? 5 : 0, 1e-6);
            ASSERT_DOUBLE_EQ(box.origin.y, clipped ? 7 : 0, 1e-6);
            ASSERT_DOUBLE_EQ(box.size.width, clipped ? 10 : 20, 1e-6);
            ASSERT_DOUBLE_EQ(box.size.height, clipped ? 12 : 20, 1e-6);
            CGContextRelease(c);
        }
    }
}

/* A path which was there before a scale of 0 in one direction is stroked by a pen which is a line in the other one */
static void test_stroke_with_a_flat_pen(void) {
    for (int across = 0; across < 2; across++) {
        for (int kind = 0; kind < 6; kind++) {
            uint32_t pixels[20 * 20] = { 0 };
            CGContextRef c = create_context(pixels, 20, 20, 80, PREMULTIPLIED);
            CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
            CGContextSetLineWidth(c, kind == 1 ? 3 : 1);
            CGContextSetLineCap(c, kind == 2 ? kCGLineCapSquare : kCGLineCapButt);
            if (kind == 3) {
                CGContextAddRect(c, CGRectMake(4, 5, 12, 10));
            } else if (across) {
                CGContextMoveToPoint(c, 5.5, 4);
                CGContextAddLineToPoint(c, 5.5, 16);
            } else {
                CGContextMoveToPoint(c, 4, 5.5);
                CGContextAddLineToPoint(c, 16, 5.5);
            }
            /* 4: a point; 5: a line along the path */
            BOOL alongX = kind == 5 ? !across : across != 0;
            CGContextScaleCTM(c, kind != 4 && alongX, kind != 4 && !alongX);
            if (kind == 1) {
                CGContextScaleCTM(c, 1.0 / 3, 1.0 / 3);
            }
            CGContextStrokePath(c);
            CGContextRelease(c);
            int painted = 0;
            for (int i = 0; i < 400; i++) {
                painted += (int)(pixels[i] >> 24);
            }
            /* the two sides of the rectangle which the pen does not run along */
            int length = kind > 3 ? 0 : (kind == 3 ? (across ? 20 : 24) : 12);
            ASSERT_TRUE(abs(painted - length * 255) <= length);
            if (kind < 3) {
                ASSERT_PIXEL(across ? pixels[10 * 20 + 5] : pixels[14 * 20 + 10], RED);
            }
        }
    }
}

/* What is drawn under a clip made from a path has the smooth edge which a fill of the path has */
static void test_clip_path_has_a_smooth_edge(void) {
    uint32_t red[1] = { RED };
    CGImageRef image = create_picture(red, 1, 1);
    for (int kind = 0; kind < 5; kind++) {
        uint32_t filled[20 * 20] = { 0 }, clipped[20 * 20] = { 0 };
        for (int clip = 0; clip < 2; clip++) {
            CGContextRef c = create_context(clip ? clipped : filled, 20, 20, 80, PREMULTIPLIED);
            CGRect all = CGRectMake(0, 0, 20, 20);
            fill(c, 0, 0, 1, 1, all);
            CGContextSetRGBFillColor(c, 1, 0, 0, 1);
            CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
            CGContextSaveGState(c);
            CGContextAddArc(c, 9.5, 9.5, 7.5, 0, 2 * M_PI, 0);
            if (!clip) {
                CGContextFillPath(c);
            } else {
                CGContextClip(c);
                switch (kind) {
                case 0: CGContextFillRect(c, all); break;
                case 1:
                    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
                    CGContextDrawImage(c, all, image);
                    break;
                case 2:
                    CGContextSetLineWidth(c, 30);
                    CGContextMoveToPoint(c, 0, 10);
                    CGContextAddLineToPoint(c, 20, 10);
                    CGContextStrokePath(c);
                    break;
                case 3:
                    /* a clip which is drawn through twice, with nothing the second time */
                    CGContextFillRect(c, all);
                    CGContextFillRect(c, CGRectMake(0, 0, 0, 0));
                    break;
                case 4:
                    /* another clip inside of the state, which ends */
                    CGContextSaveGState(c);
                    CGContextAddArc(c, 9.5, 9.5, 3, 0, 2 * M_PI, 0);
                    CGContextClip(c);
                    CGContextRestoreGState(c);
                    CGContextFillRect(c, all);
                    break;
                }
            }
            CGContextRestoreGState(c);
            fill(c, 0, 1, 0, 1, CGRectMake(0, 19, 20, 1)); /* not clipped any more */
            CGContextRelease(c);
        }
        int partial = 0;
        for (int i = 0; i < 400; i++) {
            unsigned r = (filled[i] >> 16) & 255;
            partial += r > 20 && r < 235;
            for (int shift = 0; shift < 32; shift += 8) {
                int off = abs((int)((filled[i] >> shift) & 255) - (int)((clipped[i] >> shift) & 255));
                if (off > 6) {
                    fprintf(stderr, "  way %d, pixel %d, %d: %08x, filled %08x\n", kind, i % 20, i / 20,
                            (unsigned)clipped[i], (unsigned)filled[i]);
                    g_current_test_failed = 1;
                }
            }
        }
        ASSERT_TRUE(partial > 16);
        ASSERT_PIXEL(clipped[0], GREEN);
    }
    CGImageRelease(image);
}

/* Each dash has the caps of the line; the columns are those of CoreGraphics */
static void test_dashes_with_square_caps(void) {
    static const struct {
        CGFloat on, off, phase, to;
        const char *row;
    } lines[] = {
        { 6, 10, 0, 50, "........##########......##########......##########.........." },
        { 6, 10, 7, 50, ".................##########......##########................." },
        { 6, 10, 15, 50, ".........##########......##########......##########........." },
        { 6, 10, 3, 50, "........#######......##########......##########............." },
        { 6, 10, 0, 41, "........##########......##########.........................." },
        { 6, 10, 0, 25, "........##########.........................................." },
        { 0, 10, 0, 45, "........####......####......####......####.................." },
        { 6, 4, 0, 49, "........########################################............" },
        { 6, 3, 0, 50, "........############################################........" },
    };
    for (size_t i = 0; i < sizeof(lines) / sizeof(lines[0]); i++) {
        uint32_t pixels[60 * 20] = { 0 };
        CGContextRef c = create_context(pixels, 60, 20, 240, PREMULTIPLIED);
        CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
        CGContextSetLineWidth(c, 4);
        CGContextSetLineCap(c, kCGLineCapSquare);
        const CGFloat dash[2] = { lines[i].on, lines[i].off };
        CGContextSetLineDash(c, lines[i].phase, dash, 2);
        CGContextMoveToPoint(c, 10, 10);
        CGContextAddLineToPoint(c, lines[i].to, 10);
        CGContextStrokePath(c);
        CGContextRelease(c);
        char row[61] = { 0 };
        for (int x = 0; x < 60; x++) {
            row[x] = pixels[10 * 60 + x] >> 24 > 127 ? '#' : '.';
        }
        ASSERT_STR_EQ(row, lines[i].row);
        ASSERT_EQ(pixels[7 * 60 + 12], 0);
        ASSERT_EQ(pixels[12 * 60 + 58], 0);
    }
    /* around a closed figure, with a dash which goes around a corner */
    uint32_t pixels[60 * 20] = { 0 };
    CGContextRef c = create_context(pixels, 60, 20, 240, PREMULTIPLIED);
    CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
    CGContextSetLineWidth(c, 4);
    CGContextSetLineCap(c, kCGLineCapSquare);
    const CGFloat dash[2] = { 6, 10 };
    CGContextSetLineDash(c, 0, dash, 2);
    CGContextAddRect(c, CGRectMake(5, 5, 40, 10));
    CGContextStrokePath(c);
    CGContextRelease(c);
    ASSERT_PIXEL(pixels[13 * 60 + 3], RED);
    ASSERT_PIXEL(pixels[13 * 60 + 12], RED);
    ASSERT_PIXEL(pixels[13 * 60 + 14], 0);
    ASSERT_PIXEL(pixels[10 * 60 + 44], 0);
    ASSERT_PIXEL(pixels[7 * 60 + 44], RED);
    ASSERT_PIXEL(pixels[5 * 60 + 40], RED);
    ASSERT_PIXEL(pixels[5 * 60 + 37], 0);
    ASSERT_PIXEL(pixels[10 * 60 + 4], RED);
}

/* Short dashes keep their gaps, and are grey only where they cover pixels in part. A row of pixels for each line (row 3 of
   8, from the top): # full, + half, - a quarter, . nothing, as CoreGraphics paints them */
static void test_dashes_of_a_point(void) {
    static const struct {
        const char *name;
        CGFloat scale, width, on, off, phase, x, y, to;
        const char *row;
    } lines[] = {
        { "on a row", 1, 1, 1, 1, 0, 2, 4.5, 14, "..#.#.#.#.#.#..." },
        { "between two rows", 1, 1, 1, 1, 0, 2, 4, 14, "..+.+.+.+.+.+..." },
        { "from the middle of a pixel", 1, 1, 1, 1, 0, 2.5, 4.5, 14.5, "..++++++++++++.." },
        { "between two rows, from the middle", 1, 1, 1, 1, 0, 2.5, 4, 14.5, "..------------.." },
        { "phase", 1, 1, 1, 1, 1, 2, 4.5, 14, "...#.#.#.#.#.#.." },
        { "from the middle, half a dash", 1, 1, 1, 1, 0.5, 2.5, 4.5, 14.5, "..+.#.#.#.#.#.+." },
        { "scale 2", 2, 1, 1, 1, 0, 1, 2.5, 7, "..##..##..##...." },
        { "scale 2, on a whole point", 2, 1, 1, 1, 0, 1, 2, 7, "..##..##..##...." },
        { "scale 2, from the middle of a point", 2, 1, 1, 1, 0, 1.5, 2.5, 7.5, "...##..##..##..." },
        { "scale 2, dashes of a pixel", 2, 0.5, 0.5, 0.5, 0, 1, 2.25, 7, "..#.#.#.#.#.#..." },
        { "longer", 1, 1, 4, 2, 0, 1, 4.5, 15, ".####..####..##." },
        { "longer, phase", 1, 1, 4, 2, 3, 1, 4.5, 15, ".#..####..####.." },
        { "wide", 1, 4, 3, 2, 0, 1, 4, 15, ".###..###..###.." },
        { "wide, dashes of a point", 1, 4, 1, 1, 0, 1, 4, 15, ".#.#.#.#.#.#.#.." },
        { "wide, phase", 1, 4, 3, 2, 4, 1, 4, 15, "..###..###..###." },
    };
    int wrong = 0;
    for (size_t i = 0; i < sizeof(lines) / sizeof(lines[0]); i++) {
        for (int down = 0; down < 2; down++) { /* the same line as a column */
            uint32_t pixels[16 * 16] = { 0 };
            CGContextRef c = create_context(pixels, 16, 16, 64, PREMULTIPLIED);
            CGContextTranslateCTM(c, 0, down ? 16 : 8);
            CGContextScaleCTM(c, lines[i].scale, down ? -lines[i].scale : lines[i].scale);
            CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
            CGContextSetLineWidth(c, lines[i].width);
            const CGFloat dash[2] = { lines[i].on, lines[i].off };
            CGContextSetLineDash(c, lines[i].phase, dash, 2);
            CGContextMoveToPoint(c, down ? lines[i].y : lines[i].x, down ? lines[i].x : lines[i].y);
            CGContextAddLineToPoint(c, down ? lines[i].y : lines[i].to, down ? lines[i].to : lines[i].y);
            CGContextStrokePath(c);
            CGContextRelease(c);
            char row[17] = { 0 };
            for (int k = 0; k < 16; k++) {
                uint32_t alpha = pixels[down ? k * 16 + 4 : 3 * 16 + k] >> 24;
                row[k] = alpha < 0x10 ? '.' : alpha >= 0xf0 ? '#' : alpha >= 0x70 && alpha < 0x90 ? '+'
                         : alpha >= 0x30 && alpha < 0x50 ? '-' : '?';
            }
            if (!strcmp(row, lines[i].row)) continue;
            fprintf(stderr, "  %s%s: %s, expected %s\n", lines[i].name, down ? ", down" : "", row, lines[i].row);
            wrong++;
        }
    }
    ASSERT_EQ(wrong, 0);
}

/* 8 x 8 pixels, black with the alpha from the column on and clear before it */
static CGImageRef create_mask(int column, double alpha) {
    CGContextRef c = create_context(NULL, 8, 8, 0, PREMULTIPLIED);
    fill(c, 0, 0, 0, alpha, CGRectMake(column, 0, 8 - column, 8));
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

/* No state is saved: the mask stays for the life of the context, and what is drawn is in the pixels at once */
static void test_mask_without_a_saved_state(void) {
    uint32_t pixels[8 * 8] = { 0 };
    CGRect all = CGRectMake(0, 0, 8, 8);
    CGImageRef mask = create_mask(4, 1);
    CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
    CGContextClipToMask(c, all, mask);
    CGImageRelease(mask);
    fill(c, 1, 0, 0, 1, all);
    ASSERT_EQ(painted_pixels(pixels, 64), 32);
    ASSERT_PIXEL(pixels[3], 0);
    ASSERT_PIXEL(pixels[4], RED);
    CGImageRef image = CGBitmapContextCreateImage(c);
    fill(c, 0, 1, 0, 1, CGRectMake(0, 7, 8, 1));
    ASSERT_PIXEL(pixels[3], 0);
    ASSERT_PIXEL(pixels[4], GREEN);
    CGContextRelease(c);
    ASSERT_EQ(painted_pixels(pixels, 64), 32);
    ASSERT_PIXEL(pixels[4], GREEN);

    uint32_t copy[8 * 8] = { 0 };
    c = create_context(copy, 8, 8, 32, PREMULTIPLIED);
    CGContextDrawImage(c, all, image);
    ASSERT_EQ(painted_pixels(copy, 64), 32);
    ASSERT_PIXEL(copy[4], RED);
    CGContextRelease(c);
    CGImageRelease(image);
}

static void test_mask_ends_with_the_state(void) {
    uint32_t pixels[8 * 8] = { 0 };
    CGRect all = CGRectMake(0, 0, 8, 8);
    CGImageRef right = create_mask(4, 1), narrow = create_mask(6, 1);
    CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
    CGContextSaveGState(c);
    CGContextClipToMask(c, all, right);
    CGContextSaveGState(c);
    CGContextClipToMask(c, all, narrow);
    fill(c, 1, 0, 0, 1, all);
    ASSERT_EQ(painted_pixels(pixels, 64), 16);
    CGContextRestoreGState(c);
    fill(c, 0, 1, 0, 1, all);
    ASSERT_EQ(painted_pixels(pixels, 64), 32);
    CGContextRestoreGState(c);
    fill(c, 0, 0, 1, 1, CGRectMake(0, 0, 8, 1));
    ASSERT_EQ(painted_pixels(pixels, 64), 36);
    ASSERT_PIXEL(pixels[7 * 8], BLUE);
    ASSERT_PIXEL(pixels[7], GREEN);
    CGContextRelease(c);
    /* a context which is released with saved states and masks */
    c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
    CGContextClipToMask(c, all, right);
    CGContextSaveGState(c);
    CGContextClipToMask(c, all, narrow);
    fill(c, 1, 0, 0, 1, all);
    CGContextRelease(c);
    ASSERT_PIXEL(pixels[7], RED);
    ASSERT_PIXEL(pixels[5], GREEN);
    CGImageRelease(right);
    CGImageRelease(narrow);
}

static void test_many_masks(void) {
    uint32_t pixels[8 * 8] = { 0 };
    CGRect all = CGRectMake(0, 0, 8, 8);
    CGImageRef right = create_mask(4, 1), narrow = create_mask(6, 1), half = create_mask(0, 0.5);
    CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
    for (int i = 0; i < 40; i++) {
        CGContextSaveGState(c);
        CGContextClipToMask(c, all, i < 39 ? right : narrow);
    }
    fill(c, 1, 0, 0, 1, all);
    ASSERT_EQ(painted_pixels(pixels, 64), 16);
    ASSERT_PIXEL(pixels[6], RED);
    for (int i = 0; i < 40; i++) {
        CGContextRestoreGState(c);
    }
    /* the alphas are multiplied */
    CGContextClipToMask(c, all, half);
    fill(c, 0, 0, 1, 1, CGRectMake(0, 0, 1, 8));
    ASSERT_TRUE(abs((int)(pixels[0] >> 24) - 128) <= 2);
    CGContextClipToMask(c, all, half);
    fill(c, 0, 0, 1, 1, CGRectMake(1, 0, 1, 8));
    ASSERT_TRUE(abs((int)(pixels[1] >> 24) - 64) <= 2);
    CGContextRelease(c);
    CGImageRelease(right);
    CGImageRelease(narrow);
    CGImageRelease(half);
}

/* The rectangle of the mask is a clip too, and the current path is used up */
static void test_mask_rectangle(void) {
    uint32_t pixels[8 * 8] = { 0 };
    CGRect all = CGRectMake(0, 0, 8, 8);
    CGImageRef full = create_mask(0, 1);
    CGContextRef c = create_context(pixels, 8, 8, 32, PREMULTIPLIED);
    CGContextSaveGState(c);
    CGContextAddRect(c, all);
    CGContextClipToMask(c, CGRectMake(2, 1, 3, 4), full);
    CGRect box = CGContextGetClipBoundingBox(c);
    ASSERT_DOUBLE_EQ(box.origin.x, 2, 1e-6);
    ASSERT_DOUBLE_EQ(box.origin.y, 1, 1e-6);
    ASSERT_DOUBLE_EQ(box.size.width, 3, 1e-6);
    ASSERT_DOUBLE_EQ(box.size.height, 4, 1e-6);
    CGContextFillPath(c);
    ASSERT_EQ(painted_pixels(pixels, 64), 0);
    fill(c, 1, 0, 0, 1, all);
    ASSERT_EQ(painted_pixels(pixels, 64), 12);
    ASSERT_PIXEL(pixels[6 * 8 + 2], RED);
    CGContextRestoreGState(c);
    memset(pixels, 0, sizeof(pixels));
    for (int kind = 0; kind < 2; kind++) {
        CGContextSaveGState(c);
        if (kind) {
            CGContextScaleCTM(c, 0, 0);
        }
        CGContextClipToMask(c, kind ? all : CGRectZero, full);
        fill(c, 1, 0, 0, 1, all);
        CGContextRestoreGState(c);
    }
    ASSERT_EQ(painted_pixels(pixels, 64), 0);
    /* nothing to restore */
    CGContextRestoreGState(c);
    fill(c, 1, 0, 0, 1, all);
    ASSERT_EQ(painted_pixels(pixels, 64), 64);
    CGContextRelease(c);
    CGImageRelease(full);
}

static void test_current_media_time_advances(void) {
    CFTimeInterval start = CACurrentMediaTime();
    usleep(50 * 1000);
    CFTimeInterval elapsed = CACurrentMediaTime() - start;
    ASSERT_TRUE(elapsed > 0.03);
    ASSERT_TRUE(elapsed < 5.0);
}

/* A thread which drew, and left nothing current or something, ends */
static void *draw_on_a_thread(void *leave_current) {
    @autoreleasepool {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(2, 2)];
        [image lockFocus];
        if (!leave_current) {
            [image unlockFocus];
        }
    }
    return NULL;
}

static void test_graphics_context_thread_exit(void) {
    for (int leave = 0; leave < 2; leave++) {
        pthread_t thread;
        ASSERT_EQ(pthread_create(&thread, NULL, draw_on_a_thread, leave ? &thread : NULL), 0);
        ASSERT_EQ(pthread_join(thread, NULL), 0);
    }
}

void run_bitmap_context_tests(void) {
    RUN_TEST(test_graphics_context_thread_exit);
    RUN_TEST(test_bitmap_context_draws_into_the_callers_pixels);
    RUN_TEST(test_bitmap_context_rows_and_initial_contents);
    RUN_TEST(test_bitmap_context_premultiplied_alpha);
    RUN_TEST(test_bitmap_context_without_data);
    RUN_TEST(test_bitmap_context_unsupported_arguments);
    RUN_TEST(test_bitmap_context_line_width_is_one);
    RUN_TEST(test_line_widths_at_a_scale);
    RUN_TEST(test_bitmap_context_image_is_a_copy);
    RUN_TEST(test_bitmap_context_image_of_the_callers_pixels);
    RUN_TEST(test_interpolation_none_makes_blocks);
    RUN_TEST(test_interpolation_none_uneven_scale);
    RUN_TEST(test_images_turn_with_the_transform);
    RUN_TEST(test_interpolation_is_part_of_the_state);
    RUN_TEST(test_singular_transform_ends_with_the_state);
    RUN_TEST(test_singular_transform_keeps_the_path);
    RUN_TEST(test_clip_box_under_a_singular_transform);
    RUN_TEST(test_stroke_with_a_flat_pen);
    RUN_TEST(test_clip_path_has_a_smooth_edge);
    RUN_TEST(test_dashes_with_square_caps);
    RUN_TEST(test_dashes_of_a_point);
    RUN_TEST(test_mask_without_a_saved_state);
    RUN_TEST(test_mask_ends_with_the_state);
    RUN_TEST(test_many_masks);
    RUN_TEST(test_mask_rectangle);
    RUN_TEST(test_current_media_time_advances);
}
