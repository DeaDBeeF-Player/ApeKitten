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
    RUN_TEST(test_bitmap_context_image_is_a_copy);
    RUN_TEST(test_bitmap_context_image_of_the_callers_pixels);
    RUN_TEST(test_interpolation_none_makes_blocks);
    RUN_TEST(test_interpolation_none_uneven_scale);
    RUN_TEST(test_interpolation_is_part_of_the_state);
    RUN_TEST(test_current_media_time_advances);
}
