/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * test_image_drawing.m: images drawn by a handler (+[NSImage imageWithSize:flipped:drawingHandler:]) and by
 * lockFocus. The pixels of the produced image are compared, so no window and no display are needed. Both GTK
 * backends share the NSImage code (Cairo image surfaces); the suite runs on both.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <cairo.h>
#include <stdint.h>

/* The ARGB32 pixel (premultiplied, native endian) of the image at (x, y) counted from the top; 0 outside */
static uint32_t image_pixel(NSImage *image, int x, int y) {
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!surf) {
        return 0;
    }
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    if (x < 0 || y < 0 || x >= w || y >= h) {
        return 0;
    }
    const unsigned char *row = cairo_image_surface_get_data(surf) + (size_t)y * cairo_image_surface_get_stride(surf);
    return ((const uint32_t *)row)[x];
}

static int image_pixel_width(NSImage *image) {
    return cairo_image_surface_get_width((cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil]);
}

static int image_pixel_height(NSImage *image) {
    return cairo_image_surface_get_height((cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil]);
}

#define RED 0xFFFF0000u

/* Counts the pixels which are not `color` */
static int count_other_pixels(NSImage *image, uint32_t color) {
    int bad = 0;
    for (int y = 0; y < image_pixel_height(image); y++) {
        for (int x = 0; x < image_pixel_width(image); x++) {
            if (image_pixel(image, x, y) != color) {
                bad++;
            }
        }
    }
    return bad;
}

static void test_drawing_handler_image_fill_covers_the_rect(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        __block NSRect seen = NSZeroRect;
        __block int calls = 0;
        NSImage *img = [NSImage imageWithSize:NSMakeSize(48, 32)
                                      flipped:flipped
                               drawingHandler:^BOOL(NSRect rect) {
            calls++;
            seen = rect;
            [[NSColor redColor] setFill];
            NSRectFill(rect);
            return YES;
        }];
        ASSERT_TRUE(img != nil);
        ASSERT_EQ(calls, 0);   /* the handler draws when a bitmap of the image is wanted, not when it is made */
        ASSERT_DOUBLE_EQ(img.size.width, 48, 0.001);
        ASSERT_EQ(image_pixel_width(img), 48);
        ASSERT_EQ(calls, 1);   /* once: the bitmap is kept */
        ASSERT_EQ(image_pixel_height(img), 32);
        ASSERT_EQ(calls, 1);
        ASSERT_DOUBLE_EQ(seen.origin.x, 0, 0.001);
        ASSERT_DOUBLE_EQ(seen.origin.y, 0, 0.001);
        ASSERT_DOUBLE_EQ(seen.size.width, 48, 0.001);
        ASSERT_DOUBLE_EQ(seen.size.height, 32, 0.001);
        ASSERT_DOUBLE_EQ(img.size.width, 48, 0.001);
        ASSERT_DOUBLE_EQ(img.size.height, 32, 0.001);
        ASSERT_EQ(image_pixel_width(img), 48);
        ASSERT_EQ(image_pixel_height(img), 32);
        /* all 48x32 pixels are red: the fill covers the rect, not a quarter of it */
        ASSERT_EQ(count_other_pixels(img, RED), 0);
    }
}

/* The orientation: a fill of the lower left quarter, in the coordinates of the handler */
static void test_drawing_handler_image_orientation(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        NSImage *img = [NSImage imageWithSize:NSMakeSize(48, 32)
                                      flipped:flipped
                               drawingHandler:^BOOL(NSRect rect) {
            (void)rect;
            [[NSColor redColor] setFill];
            NSRectFill(NSMakeRect(0, 0, 24, 16));
            return YES;
        }];
        ASSERT_TRUE(img != nil);
        /* not flipped: (0, 0) is the bottom left, so the red quarter is at the bottom of the pixel rows */
        int redTop = flipped ? 0 : 16;
        ASSERT_EQ(image_pixel(img, 1, redTop + 1), RED);
        ASSERT_EQ(image_pixel(img, 22, redTop + 14), RED);
        ASSERT_EQ(image_pixel(img, 26, redTop + 1), 0);
        ASSERT_EQ(image_pixel(img, 1, 16 - redTop + 1), 0);
    }
}

static void test_lock_focus_image_fill_covers_the_rect(void) {
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(48, 32)];
    [img lockFocus];
    [[NSColor redColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 48, 32));
    [img unlockFocus];
    ASSERT_EQ(image_pixel_width(img), 48);
    ASSERT_EQ(image_pixel_height(img), 32);
    ASSERT_EQ(count_other_pixels(img, RED), 0);
}

void run_image_drawing_tests(void) {
    RUN_TEST(test_drawing_handler_image_fill_covers_the_rect);
    RUN_TEST(test_drawing_handler_image_orientation);
    RUN_TEST(test_lock_focus_image_fill_covers_the_rect);
}
