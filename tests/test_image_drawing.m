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
#import <QuartzCore/QuartzCore.h>
#import "../ApeKitten/AppKit/_CRDrawing.h"
#import "../ApeKitten/AppKit/_CRTextLayout.h"
#import "../ApeKitten/AppKit/backend/_crb_image.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "test_harness.h"
#include <cairo.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdint.h>

/* The bitmap of the image as it is now (it lives as long as the image and the autorelease pool). A loop over the pixels
   asks for it once, before the first one: each call asks the display for the scale of the screen, which takes longer
   than the rest of the loop. */
static cairo_surface_t *image_bitmap(NSImage *image) {
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (surf) cairo_surface_flush(surf);
    return surf;
}

/* The ARGB32 pixel (premultiplied, native endian) of the bitmap at (x, y) counted from the top; 0 outside */
static uint32_t bitmap_pixel(cairo_surface_t *surf, int x, int y) {
    if (!surf) {
        return 0;
    }
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    if (x < 0 || y < 0 || x >= w || y >= h) {
        return 0;
    }
    const unsigned char *row = cairo_image_surface_get_data(surf) + (size_t)y * cairo_image_surface_get_stride(surf);
    return ((const uint32_t *)row)[x];
}

/* The same for one pixel of an image */
static uint32_t image_pixel(NSImage *image, int x, int y) {
    return bitmap_pixel(image_bitmap(image), x, y);
}

static int image_pixel_width(NSImage *image) {
    return cairo_image_surface_get_width(image_bitmap(image));
}

static int image_pixel_height(NSImage *image) {
    return cairo_image_surface_get_height(image_bitmap(image));
}

#define RED 0xFFFF0000u

/* Counts the pixels which are not `color` */
static int count_other_pixels(NSImage *image, uint32_t color) {
    int bad = 0;
    cairo_surface_t *bitmap = image_bitmap(image);
    int width = cairo_image_surface_get_width(bitmap), height = cairo_image_surface_get_height(bitmap);
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            if (bitmap_pixel(bitmap, x, y) != color) {
                bad++;
            }
        }
    }
    return bad;
}

/* A square with a smaller one in it which goes round the same way: a hole only by the even-odd rule. The rule of one
   path does not stay behind for the next. */
static void test_winding_rule_of_a_path(void) {
    ASSERT_EQ(NSBezierPath.defaultWindingRule, NSWindingRuleNonZero);
    ASSERT_EQ([NSBezierPath bezierPath].windingRule, NSWindingRuleNonZero);
    for (int i = 0; i < 8; i++) {
        BOOL evenOdd = i & 1, clip = i & 2, before = i & 4;
        NSImage *image = [NSImage imageWithSize:NSMakeSize(30, 30) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            NSBezierPath *path = [NSBezierPath bezierPathWithRect:NSMakeRect(2, 2, 26, 26)];
            [path appendBezierPathWithRect:NSMakeRect(10, 10, 10, 10)];
            [[NSColor clearColor] setFill];
            path.windingRule = NSWindingRuleEvenOdd;
            if (before) [path fill];
            path.windingRule = evenOdd ? NSWindingRuleEvenOdd : NSWindingRuleNonZero;
            [[NSColor redColor] setFill];
            if (clip) {
                [path setClip];
                [NSBezierPath fillRect:rect];
            } else {
                [path fill];
            }
            return YES;
        }];
        ASSERT_EQ(image_pixel(image, 5, 15), RED);
        ASSERT_EQ(image_pixel(image, 15, 15), evenOdd ? 0 : RED);
        ASSERT_EQ(image_pixel(image, 0, 15), 0);
    }
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.windingRule = NSWindingRuleEvenOdd;
    ASSERT_EQ(((NSBezierPath *)[path copy]).windingRule, NSWindingRuleEvenOdd);
    ASSERT_EQ([[NSAffineTransform transform] transformBezierPath:path].windingRule, NSWindingRuleEvenOdd);
    NSBezierPath.defaultWindingRule = NSWindingRuleEvenOdd;
    NSWindingRule later = [NSBezierPath bezierPathWithRect:NSMakeRect(0, 0, 1, 1)].windingRule;
    NSBezierPath.defaultWindingRule = NSWindingRuleNonZero;
    ASSERT_EQ(later, NSWindingRuleEvenOdd);
    ASSERT_EQ(path.windingRule, NSWindingRuleEvenOdd);
}

/* (NSImage.m, _CRImageCache.m) */
extern void _CRImageTint(CGImageRef image, NSColor *color);

/* A template image is freed with its last reference: the list of the images to paint again in another theme does not
   keep it, and still paints the ones which are there */
static void test_template_images_are_freed(void) {
    __weak NSImage *drawn = nil;
    __weak NSImage *marked = nil; /* (__weak is for one variable, not for all of a declaration) */
    NSImage *kept = [[NSImage alloc] initWithSize:NSMakeSize(4, 4)];
    @autoreleasepool {
        NSImage *first = [[NSImage alloc] initWithSize:NSMakeSize(4, 4)];
        first.template = YES;
        [first lockFocus];
        [NSBezierPath fillRect:NSMakeRect(0, 0, 4, 4)];
        [first unlockFocus];
        NSImage *second = [[NSImage alloc] initWithSize:NSMakeSize(4, 4)];
        second.template = YES;
        drawn = first;
        marked = second;
        [kept lockFocus];
        [[NSColor redColor] setFill];
        [NSBezierPath fillRect:NSMakeRect(0, 0, 4, 4)];
        [kept unlockFocus];
        kept.template = YES;
    }
    ASSERT_TRUE(drawn == nil);
    ASSERT_TRUE(marked == nil);
    CGImageRef bitmap = [kept CGImageForProposedRect:NULL context:nil hints:nil];
    _CRImageTint(bitmap, [NSColor redColor]);
    ASSERT_EQ(count_other_pixels(kept, RED), 0);
    _CRRetintTemplateImages();
    ASSERT_TRUE(count_other_pixels(kept, RED) > 0);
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

/* Gradients. The expected pixels are those of macOS. */

/* Every channel within `tolerance` of the expected pixel */
static int pixel_near(uint32_t pixel, uint32_t expected, int tolerance) {
    for (int shift = 0; shift < 32; shift += 8) {
        int d = (int)((pixel >> shift) & 0xFF) - (int)((expected >> shift) & 0xFF);
        if (d > tolerance || d < -tolerance) {
            return 0;
        }
    }
    return 1;
}

#define ASSERT_NEAR_PIXEL(img, x, y, expected) ASSERT_TRUE(pixel_near(image_pixel(img, x, y), expected, 6))

static NSColor *rgb(CGFloat r, CGFloat g, CGFloat b) {
    return [NSColor colorWithRed:r green:g blue:b alpha:1.0];
}

static NSArray<NSColor *> *three_colours(void) {
    return @[ rgb(1, 0, 0), rgb(0, 1, 0), rgb(0, 0, 1) ];
}

static NSImage *gradient_image(NSGradient *gradient, NSRect rect, CGFloat angle, BOOL flipped) {
    return [NSImage imageWithSize:NSMakeSize(100, 50)
                          flipped:flipped
                   drawingHandler:^BOOL(NSRect bounds) {
        (void)bounds;
        [gradient drawInRect:rect angle:angle];
        return YES;
    }];
}

static void test_gradient_middle_stops(void) {
    NSGradient *g = [[NSGradient alloc] initWithColors:three_colours()];
    NSImage *img = gradient_image(g, NSMakeRect(0, 0, 100, 50), 0, NO);
    ASSERT_NEAR_PIXEL(img, 0, 25, 0xFFFC0200u);
    ASSERT_NEAR_PIXEL(img, 25, 25, 0xFF7B8400u);
    ASSERT_NEAR_PIXEL(img, 50, 25, 0xFF00FC02u);
    ASSERT_NEAR_PIXEL(img, 75, 25, 0xFF007A84u);
    ASSERT_NEAR_PIXEL(img, 99, 25, 0xFF0002FCu);

    /* stops which do not reach the ends: the end colours are solid up to the edges */
    const CGFloat inner[3] = { 0.25, 0.5, 0.75 };
    g = [[NSGradient alloc] initWithColors:three_colours() atLocations:inner
                                colorSpace:[NSColorSpace sRGBColorSpace]];
    img = gradient_image(g, NSMakeRect(0, 0, 100, 50), 0, NO);
    ASSERT_NEAR_PIXEL(img, 0, 25, 0xFFFF0000u);
    ASSERT_NEAR_PIXEL(img, 25, 25, 0xFFF60900u);
    ASSERT_NEAR_PIXEL(img, 50, 25, 0xFF00FA04u);
    ASSERT_NEAR_PIXEL(img, 75, 25, 0xFF0000FFu);
    ASSERT_NEAR_PIXEL(img, 99, 25, 0xFF0000FFu);
}

/* The end colours are reached in opposite corners of the rectangle, at any angle */
static void test_gradient_angle_geometry(void) {
    NSGradient *g = [[NSGradient alloc] initWithColors:three_colours()];
    NSImage *img = gradient_image(g, NSMakeRect(0, 0, 100, 50), 45, NO);
    ASSERT_NEAR_PIXEL(img, 0, 49, 0xFFFD0200u);
    ASSERT_NEAR_PIXEL(img, 99, 0, 0xFF0002FDu);
    ASSERT_NEAR_PIXEL(img, 0, 0, 0xFF56AA00u);
    ASSERT_NEAR_PIXEL(img, 25, 25, 0xFF56A900u);
    ASSERT_NEAR_PIXEL(img, 50, 25, 0xFF02FC00u);

    /* the angle is in the coordinates of the context */
    img = gradient_image(g, NSMakeRect(0, 0, 100, 50), 90, YES);
    ASSERT_NEAR_PIXEL(img, 50, 0, 0xFFFA0400u);
    ASSERT_NEAR_PIXEL(img, 50, 49, 0xFF0004FBu);

    img = gradient_image(g, NSMakeRect(20, 10, 40, 20), 45, NO);
    ASSERT_NEAR_PIXEL(img, 20, 39, 0xFFF90500u);
    ASSERT_NEAR_PIXEL(img, 40, 30, 0xFF05F900u);
    ASSERT_NEAR_PIXEL(img, 59, 20, 0xFF0006FAu);
    ASSERT_EQ(image_pixel(img, 19, 30), 0);
}

static void test_gradient_stops(void) {
    CGFloat location = -1;
    NSColor *colour = nil;
    NSGradient *g = [[NSGradient alloc] initWithColors:three_colours()];
    ASSERT_EQ(g.numberOfColorStops, 3);
    ASSERT_TRUE(g.colorSpace != nil);
    [g getColor:&colour location:&location atIndex:1];
    ASSERT_DOUBLE_EQ(location, 0.5, 0.001);
    ASSERT_DOUBLE_EQ(colour.greenComponent, 1, 0.001);

    g = [[NSGradient alloc] initWithColorsAndLocations:rgb(1, 0, 0), 0.8, rgb(0, 1, 0), 0.2, rgb(0, 0, 1), 0.5, nil];
    ASSERT_EQ(g.numberOfColorStops, 3);
    [g getColor:&colour location:&location atIndex:0]; /* ordered by location */
    ASSERT_DOUBLE_EQ(location, 0.2, 0.001);
    ASSERT_DOUBLE_EQ(colour.greenComponent, 1, 0.001);
    colour = [g interpolatedColorAtLocation:0.25];
    ASSERT_DOUBLE_EQ(colour.greenComponent, 0.833, 0.001);
    ASSERT_DOUBLE_EQ(colour.blueComponent, 0.167, 0.001);
    ASSERT_DOUBLE_EQ([g interpolatedColorAtLocation:0].greenComponent, 1, 0.001);
    ASSERT_DOUBLE_EQ([g interpolatedColorAtLocation:1].redComponent, 1, 0.001);

    g = [[NSGradient alloc] initWithColors:@[ rgb(1, 0, 0) ]];
    ASSERT_EQ(g.numberOfColorStops, 2);
    ASSERT_DOUBLE_EQ([g interpolatedColorAtLocation:0.5].redComponent, 1, 0.001);
    g = [[NSGradient alloc] initWithColors:@[]];
    ASSERT_EQ(g.numberOfColorStops, 2);
    ASSERT_DOUBLE_EQ([g interpolatedColorAtLocation:0.5].redComponent, 0, 0.001);
}

/* Locations outside of 0 to 1, in any order, and several at one place */
static void test_gradient_stops_outside_and_unsorted(void) {
    static const struct {
        CGFloat locations[3];
        uint32_t row[10]; /* every 11th pixel */
    } cases[] = {
        { { -0.5, 0.5, 1.5 }, { 0xFF7E8100, 0xFF639C00, 0xFF47B900, 0xFF2AD400, 0xFF0FF000, 0xFF00F00F, 0xFF00D42B,
                                0xFF00B847, 0xFF009C62, 0xFF00817F } },
        { { 2, 0.5, -1 }, { 0xFF00AB54, 0xFF00BD42, 0xFF00D030, 0xFF00E21C, 0xFF00F50A, 0xFF0AF500, 0xFF1CE200,
                            0xFF2FD000, 0xFF42BD00, 0xFF54AB00 } },
        { { 0, 0.5, 0.5 }, { 0xFFFD0200, 0xFFC53A00, 0xFF8E7200, 0xFF55A900, 0xFF1EE100, 0xFF0000FF, 0xFF0000FF,
                             0xFF0000FF, 0xFF0000FF, 0xFF0000FF } },
        { { 2, 3, 4 }, { RED, RED, RED, RED, RED, RED, RED, RED, RED, RED } },
        { { -3, -2, -1 }, { 0xFF0000FF, 0xFF0000FF, 0xFF0000FF, 0xFF0000FF, 0xFF0000FF, 0xFF0000FF, 0xFF0000FF,
                            0xFF0000FF, 0xFF0000FF, 0xFF0000FF } },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSGradient *g = [[NSGradient alloc] initWithColors:three_colours() atLocations:cases[i].locations
                                                colorSpace:[NSColorSpace sRGBColorSpace]];
        NSImage *img = gradient_image(g, NSMakeRect(0, 0, 100, 50), 0, NO);
        for (int k = 0; k < 10; k++) ASSERT_NEAR_PIXEL(img, k * 11, 25, cases[i].row[k]);
    }

    /* the stops keep their locations, and what is outside of 0 to 1 can be asked for */
    NSGradient *g = [[NSGradient alloc] initWithColorsAndLocations:rgb(1, 0, 0), 1.5, rgb(0, 0, 1), -0.5, nil];
    CGFloat location = 0;
    [g getColor:NULL location:&location atIndex:0];
    ASSERT_DOUBLE_EQ(location, -0.5, 0.001);
    ASSERT_DOUBLE_EQ([g interpolatedColorAtLocation:1.25].redComponent, 0.875, 0.001);

    /* CoreGraphics orders the locations too, but takes none outside of 0 to 1 */
    const CGFloat colours[12] = { 1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1 };
    const CGFloat outside[3] = { -0.5, 0.5, 1 }, above[3] = { 0, 0.5, 1.01 }, unsorted[3] = { 0.8, 0.2, 0.5 };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    ASSERT_TRUE(CGGradientCreateWithColorComponents(space, colours, outside, 3) == NULL);
    ASSERT_TRUE(CGGradientCreateWithColorComponents(space, colours, above, 3) == NULL);
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, colours, unsorted, 3);
    CGColorSpaceRelease(space);
    ASSERT_TRUE(gradient != NULL);
    NSImage *img = [NSImage imageWithSize:NSMakeSize(100, 50) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        (void)bounds;
        CGContextDrawLinearGradient([NSGraphicsContext currentContext].CGContext, gradient, CGPointMake(0, 0),
                                    CGPointMake(100, 0), (CGGradientDrawingOptions)3);
        return YES;
    }];
    ASSERT_NEAR_PIXEL(img, 10, 25, 0xFF00FF00u);
    ASSERT_NEAR_PIXEL(img, 35, 25, 0xFF007D82u);
    ASSERT_NEAR_PIXEL(img, 50, 25, 0xFF0400FBu);
    ASSERT_NEAR_PIXEL(img, 65, 25, 0xFF84007Bu);
    ASSERT_NEAR_PIXEL(img, 90, 25, RED);
    CGGradientRelease(gradient); /* (the image was drawn when it was asked for pixels) */
}

static NSImage *gradient_drawing(void (^draw)(NSGradient *g)) {
    return [NSImage imageWithSize:NSMakeSize(100, 50) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        (void)bounds;
        draw([[NSGradient alloc] initWithColors:three_colours()]);
        return YES;
    }];
}

/* Whether every ninth pixel of the row (from the top) is one of the twelve; says which one is not. The tolerance is that
   of macOS, which draws the circles in steps of up to a third of a pixel. */
static int gradient_row(NSImage *img, int y, const uint32_t expected[12], const char *what, int number) {
    int good = 1;
    for (int i = 0; i < 12; i++) {
        uint32_t pixel = image_pixel(img, i * 9, y);
        if (pixel_near(pixel, expected[i], what[0] == 'c' ? 16 : 6)) continue;
        fprintf(stderr, "  %s %d: pixel %d,%d is %08X, expected %08X\n", what, number, i * 9, y, pixel, expected[i]);
        good = 0;
    }
    return good;
}

static void test_gradient_in_a_path(void) {
    static const uint32_t rows[2][12] = {
        { 0, 0, 0, 0xFFC23E00, 0xFF6F9000, 0xFF25DA00, 0xFF00DA25, 0xFF00906F, 0xFF003EC1, 0, 0, 0 },
        { 0, 0, 0, 0xFFA95700, 0xFF679800, 0xFF1DE200, 0xFF00DA25, 0xFF009867, 0xFF004EB1, 0, 0, 0 },
    };
    for (int i = 0; i < 2; i++) {
        NSImage *img = gradient_drawing(^(NSGradient *g) {
            [g drawInBezierPath:[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(20, 10, 60, 30)] angle:i * 45];
            [g drawInBezierPath:[NSBezierPath bezierPath] angle:0]; /* nothing */
        });
        ASSERT_TRUE(gradient_row(img, 24, rows[i], "angle", i * 45));
        ASSERT_EQ(image_pixel(img, 22, 12), 0); /* a corner of the bounds */
        ASSERT_EQ(image_pixel(img, 77, 37), 0);
    }

    /* the bounds are those of the path, not of its control points */
    NSBezierPath *path = [NSBezierPath bezierPath];
    ASSERT_TRUE(NSEqualRects(path.bounds, NSZeroRect));
    [path moveToPoint:NSMakePoint(10, 10)];
    [path curveToPoint:NSMakePoint(50, 10) controlPoint1:NSMakePoint(10, 50) controlPoint2:NSMakePoint(50, 50)];
    ASSERT_DOUBLE_EQ(path.bounds.origin.x, 10, 0.001);
    ASSERT_DOUBLE_EQ(path.bounds.origin.y, 10, 0.001);
    ASSERT_DOUBLE_EQ(path.bounds.size.width, 40, 0.001);
    ASSERT_DOUBLE_EQ(path.bounds.size.height, 30, 0.001);
}

static void test_gradient_between_points(void) {
#define FIRST 0xFFFF0000u
#define LAST 0xFF0000FFu
    for (int options = 0; options < 4; options++) {
        uint32_t before = options & 1 ? FIRST : 0, after = options & 2 ? LAST : 0;
        const uint32_t line[12] = { before, before, before, 0xFFC23E00, 0xFF6F9000, 0xFF25DA00, 0xFF00DA25, 0xFF00906F,
                                    0xFF003EC1, after, after, after };
        const uint32_t point[12] = { before, before, before, before, before, before, after, after, after, after, after,
                                     after };
        NSImage *img = gradient_drawing(^(NSGradient *g) {
            [g drawFromPoint:NSMakePoint(20, 25) toPoint:NSMakePoint(80, 25) options:(NSGradientDrawingOptions)options];
        });
        ASSERT_TRUE(gradient_row(img, 24, line, "line", options));
        img = gradient_drawing(^(NSGradient *g) {
            [g drawFromPoint:NSMakePoint(50, 25) toPoint:NSMakePoint(50, 25) options:(NSGradientDrawingOptions)options];
        });
        ASSERT_TRUE(gradient_row(img, 24, point, "point", options));
    }
}

/* B: the first colour with the option to draw before the start, A: the last one with that to draw after the end */
#define B 1u
#define A 2u
static void test_gradient_between_circles(void) {
    static const struct {
        CGFloat x0, y0, r0, x1, y1, r1;
        uint32_t middle[12], upper[12]; /* rows 24 and 9 from the top */
    } cases[] = {
        /* 0: from a point */
        { 50, 25, 0, 50, 25, 20,
          { A, A, A, A, 0xFF00A25E, 0xFF916F00, 0xFF906E00, 0xFF00A15D, A, A, A, A },
          { A, A, A, A, A, 0xFF005EA2, 0xFF005DA1, A, A, A, A, A } },
        /* 1: a ring */
        { 50, 25, 10, 50, 25, 20,
          { A, A, A, A, 0xFF5BA400, B, B, 0xFF5BA400, A, A, A, A },
          { A, A, A, A, A, 0xFF00C836, 0xFF00C836, A, A, A, A, A } },
        /* 2: inwards */
        { 50, 25, 20, 50, 25, 0,
          { B, B, B, B, 0xFF5DA100, 0xFF006F91, 0xFF006F91, 0xFF5EA200, B, B, B, B },
          { B, B, B, B, B, 0xFFA15D00, 0xFFA15D00, B, B, B, B, B } },
        /* 3: a point which is not in the centre */
        { 40, 25, 0, 50, 25, 20,
          { A, A, A, A, 0xFF4CB200, 0xFFA25E00, 0xFF09F700, 0xFF006F91, A, A, A, A },
          { A, A, A, A, A, 0xFF006E90, 0xFF004CB2, A, A, A, A, A } },
        /* 4: a cylinder, whose end shows the circles of before it */
        { 30, 25, 10, 70, 25, 10,
          { B, B, B, 0xFFA15E00, 0xFF32CD00, 0xFF00B748, 0xFF0048B7, 0, 0, A, A, A },
          { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
        /* 5: the same circle twice */
        { 50, 25, 10, 50, 25, 10,
          { A, A, A, A, A, B, B, A, A, A, A, A },
          { A, A, A, A, A, A, A, A, A, A, A, A } },
        /* 6: a cone which gets smaller */
        { 20, 25, 15, 80, 25, 5,
          { B, 0xFFDB2400, 0xFF9A6600, 0xFF58A700, 0xFF17E800, 0xFF00D52B, 0xFF00936C, 0xFF0052AE, 0xFF0010EE, 0, A, A },
          { B, B, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
        /* 7: circles which touch at one side */
        { 30, 25, 10, 50, 25, 30,
          { 0, 0, 0, B, B, 0xFFB74800, 0xFF48B700, 0xFF00CD32, 0xFF005EA0, A, A, A },
          { 0, 0, 0, 0xFF05F900, 0xFF758B00, 0xFF3DC200, 0xFF00EE10, 0xFF008B75, 0xFF0026D8, A, A, A } },
    };
    int good = 1;
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        for (int options = 0; options < 4; options++) {
            uint32_t rows[2][12];
            for (int k = 0; k < 24; k++) {
                uint32_t e = k < 12 ? cases[i].middle[k] : cases[i].upper[k - 12];
                rows[k / 12][k % 12] = e == B ? (options & 1 ? FIRST : 0) : e == A ? (options & 2 ? LAST : 0) : e;
            }
            if (i == 4) { /* the inside of the end circle is under what comes after it */
                rows[0][7] = options & 2 ? LAST : 0xFF00CD31;
                rows[0][8] = options & 2 ? LAST : 0xFF005FA1;
            }
            if (i == 6) rows[0][9] = options & 2 ? LAST : 0xFF0024DB;
            NSImage *img = gradient_drawing(^(NSGradient *g) {
                [g drawFromCenter:NSMakePoint(cases[i].x0, cases[i].y0)
                           radius:cases[i].r0
                         toCenter:NSMakePoint(cases[i].x1, cases[i].y1)
                           radius:cases[i].r1
                          options:(NSGradientDrawingOptions)options];
            });
            good &= gradient_row(img, 24, rows[0], "circles, middle", (int)i * 10 + options);
            good &= gradient_row(img, 9, rows[1], "circles, upper", (int)i * 10 + options);
        }
    }
    ASSERT_TRUE(good);
}
#undef A
#undef B
#undef FIRST
#undef LAST

static void test_gradient_around_a_relative_centre(void) {
    static const struct {
        NSPoint centre;
        uint32_t rect[2][12], oval[12]; /* rows 24 and 39 from the top, and 24 in an oval */
    } cases[] = {
        { { 0, 0 },
          { { 0, 0, 0xFF009669, 0xFF00FA06, 0xFF699500, 0xFFCD3200, 0xFFCD3200, 0xFF699500, 0xFF00FA06, 0xFF009669, 0, 0 },
            { 0, 0, 0xFF00748A, 0xFF00CD32, 0xFF1CE400, 0xFF53AC00, 0xFF53AC00, 0xFF1CE400, 0xFF00CD32, 0xFF00748A, 0, 0 } },
          { 0, 0, 0, 0xFF00AC53, 0xFF32CD00, 0xFFB74800, 0xFFB74800, 0xFF32CD00, 0xFF00AC53, 0, 0, 0 } },
        { { 1, 1 },
          { { 0, 0, 0xFF005AA6, 0xFF008B75, 0xFF00BB44, 0xFF00E719, 0xFF18E600, 0xFF43BB00, 0xFF6A9600, 0xFF857A00, 0, 0 },
            { 0, 0, 0xFF0038C6, 0xFF00649A, 0xFF00966A, 0xFF00BB44, 0xFF00E11E, 0xFF08F700, 0xFF23DB00, 0xFF33CB00, 0, 0 } },
          { 0, 0, 0, 0xFF005FA0, 0xFF00A05F, 0xFF00E21D, 0xFF1EE200, 0xFF59A700, 0xFF867900, 0, 0, 0 } },
        { { 2, 0 },
          { { 0, 0, 0xFF002BD5, 0xFF004FB0, 0xFF007787, 0xFF009C64, 0xFF00C03E, 0xFF00E816, 0xFF0FF100, 0xFF33CD00, 0, 0 },
            { 0, 0, 0xFF0026D8, 0xFF004BB4, 0xFF00748C, 0xFF009867, 0xFF00BC43, 0xFF00E11F, 0xFF06F900, 0xFF2AD400, 0, 0 } },
          { 0, 0, 0, 0xFF0034CC, 0xFF00659B, 0xFF00956A, 0xFF00C639, 0xFF00FD03, 0xFF2ED100, 0, 0, 0 } },
        { { 0, -0.5 },
          { { 0, 0, 0xFF00A957, 0xFF04FB00, 0xFF4EB100, 0xFF887800, 0xFF877700, 0xFF4EB000, 0xFF05FB00, 0xFF00A957, 0, 0 },
            { 0, 0, 0xFF00B945, 0xFF14EA00, 0xFF709000, 0xFFC13E00, 0xFFC13E00, 0xFF6F9000, 0xFF14EA00, 0xFF00B945, 0, 0 } },
          { 0, 0, 0, 0xFF00B748, 0xFF27D800, 0xFF7F7F00, 0xFF808000, 0xFF27D800, 0xFF00B748, 0, 0, 0 } },
    };
    for (int i = 0; i < 4; i++) {
        NSPoint centre = cases[i].centre;
        NSImage *img = gradient_drawing(^(NSGradient *g) {
            [g drawInRect:NSMakeRect(10, 5, 80, 40) relativeCenterPosition:centre];
        });
        ASSERT_TRUE(gradient_row(img, 24, cases[i].rect[0], "relative centre, middle", i));
        ASSERT_TRUE(gradient_row(img, 39, cases[i].rect[1], "relative centre, lower", i));
        ASSERT_EQ(image_pixel(img, 50, 3), 0);
        ASSERT_EQ(image_pixel(img, 50, 46), 0);
        img = gradient_drawing(^(NSGradient *g) {
            [g drawInBezierPath:[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(20, 10, 60, 30)]
                relativeCenterPosition:centre];
        });
        ASSERT_TRUE(gradient_row(img, 24, cases[i].oval, "relative centre, oval", i));
        ASSERT_EQ(image_pixel(img, 22, 12), 0);
    }
}

/* CGContextDrawLinearGradient without the options: the outer stops are inside of the line */
static void test_cg_gradient_inner_stops_without_options(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(100, 50)
                                  flipped:NO
                           drawingHandler:^BOOL(NSRect bounds) {
        (void)bounds;
        const CGFloat colours[8] = { 1, 0, 0, 1, 0, 0, 1, 1 };
        const CGFloat locations[2] = { 0.25, 0.75 };
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gradient = CGGradientCreateWithColorComponents(space, colours, locations, 2);
        CGColorSpaceRelease(space);
        CGContextDrawLinearGradient([NSGraphicsContext currentContext].CGContext, gradient, CGPointMake(20, 0),
                                    CGPointMake(80, 0), (CGGradientDrawingOptions)0);
        CGGradientRelease(gradient);
        return YES;
    }];
    ASSERT_EQ(image_pixel(img, 10, 25), 0);
    ASSERT_NEAR_PIXEL(img, 25, 25, 0xFFFF0000u);
    ASSERT_NEAR_PIXEL(img, 50, 25, 0xFF7B0084u);
    ASSERT_NEAR_PIXEL(img, 75, 25, 0xFF0000FFu);
    ASSERT_EQ(image_pixel(img, 90, 25), 0);
}

/* CGContextSetAlpha. The expected pixels are those of macOS. */

#define HALF_RED 0x80800000u

/* A 40x40 image of what `draw` paints; it is given the context */
static NSImage *drawn_image(void (^draw)(CGContextRef c, NSRect all)) {
    return [NSImage imageWithSize:NSMakeSize(40, 40)
                          flipped:NO
                   drawingHandler:^BOOL(NSRect bounds) {
        draw([NSGraphicsContext currentContext].CGContext, bounds);
        return YES;
    }];
}

#define ASSERT_DRAWN_PIXEL(expected, ...) \
    ASSERT_TRUE(pixel_near(image_pixel(drawn_image(^(CGContextRef c, NSRect all) { \
        (void)all; __VA_ARGS__ }), 20, 20), expected, 2))

static void test_context_alpha_colours(void) {
    /* a colour set before the alpha and one set after it */
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextSetAlpha(c, 0.5);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    ASSERT_DRAWN_PIXEL(0x40400000u, {
        CGContextSetAlpha(c, 0.5);
        CGContextSetRGBFillColor(c, 1, 0, 0, 0.5);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    /* without a colour: black */
    ASSERT_DRAWN_PIXEL(0x80000000u, {
        CGContextSetAlpha(c, 0.5);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    /* a second fill with the same colour is not faded twice */
    ASSERT_DRAWN_PIXEL(0xC0C00000u, {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextSetAlpha(c, 0.5);
        CGContextFillRect(c, NSRectToCGRect(all));
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetAlpha(c, 0.5);
        CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
        CGContextSetLineWidth(c, 40);
        CGContextStrokeRect(c, NSRectToCGRect(all));
    });
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetAlpha(c, 0.5);
        [[NSColor redColor] setFill];
        [[NSBezierPath bezierPathWithRect:all] fill];
    });
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetAlpha(c, 0.5);
        [[NSColor redColor] setFill];
        NSRectFill(all);
    });
}

static void test_context_alpha_state(void) {
    /* replaced, not multiplied; saved and restored */
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextSetAlpha(c, 0.5);
        CGContextSetAlpha(c, 0.5);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    ASSERT_DRAWN_PIXEL(0x40400000u, {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextSetAlpha(c, 0.25);
        CGContextSaveGState(c);
        CGContextSetAlpha(c, 1);
        CGContextRestoreGState(c);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
}

static void test_context_alpha_images_and_gradients(void) {
    NSImage *red = drawn_image(^(CGContextRef c, NSRect all) {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    CGImageRef bitmap = (CGImageRef)[red CGImageForProposedRect:NULL context:nil hints:nil];
    ASSERT_TRUE(bitmap != NULL);
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetAlpha(c, 0.5);
        CGContextDrawImage(c, NSRectToCGRect(all), bitmap);
    });
    /* through a mask: faded once */
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextSetAlpha(c, 0.5);
        CGContextSaveGState(c);
        CGContextClipToMask(c, NSRectToCGRect(all), bitmap);
        CGContextFillRect(c, NSRectToCGRect(all));
        CGContextRestoreGState(c);
    });
    ASSERT_DRAWN_PIXEL(HALF_RED, {
        CGContextSetAlpha(c, 0.5);
        [[[NSGradient alloc] initWithColors:@[ rgb(1, 0, 0), rgb(1, 0, 0) ]] drawInRect:all angle:0];
    });
}

/* NSImage draws with its fraction in place of the context's alpha, which stays for what follows */
static void test_context_alpha_nsimage(void) {
    NSImage *fromHandler = drawn_image(^(CGContextRef c, NSRect all) {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    NSImage *focused = [[NSImage alloc] initWithSize:NSMakeSize(40, 40)];
    [focused lockFocus];
    [[NSColor redColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 40, 40));
    [focused unlockFocus];
    for (NSImage *image in @[ fromHandler, focused ]) {
        ASSERT_DRAWN_PIXEL(RED, {
            CGContextSetAlpha(c, 0.5);
            [image drawInRect:all];
        });
        ASSERT_DRAWN_PIXEL(HALF_RED, {
            CGContextSetAlpha(c, 0.25);
            [image drawInRect:all fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.5];
        });
        ASSERT_DRAWN_PIXEL(HALF_RED, {
            CGContextSetAlpha(c, 0.5);
            [image drawInRect:NSZeroRect];
            CGContextSetRGBFillColor(c, 1, 0, 0, 1);
            CGContextFillRect(c, NSRectToCGRect(all));
        });
    }
}

/* The highest alpha of the pixels of a string drawn under the context's alpha */
static int text_alpha(CGFloat alpha) {
    NSImage *image = drawn_image(^(CGContextRef c, NSRect all) {
        CGContextSetAlpha(c, alpha);
        [@"WW" drawInRect:all withAttributes:@{
            NSFontAttributeName: [NSFont boldSystemFontOfSize:20],
            NSForegroundColorAttributeName: [NSColor redColor] }];
    });
    int highest = 0;
    cairo_surface_t *bitmap = image_bitmap(image);
    for (int y = 0; y < 40; y++) {
        for (int x = 0; x < 40; x++) {
            int a = (int)(bitmap_pixel(bitmap, x, y) >> 24);
            if (a > highest) highest = a;
        }
    }
    return highest;
}

static void test_context_alpha_text(void) {
    int solid = text_alpha(1.0), half = text_alpha(0.5);
    ASSERT_TRUE(solid > 200);
    ASSERT_TRUE(abs(half - solid / 2) <= 3);
}

/* Text, pictures and paths under a scale of 0, as in a view without a size: nothing, and all is drawn again afterwards */
static void test_scale_of_zero_ends_with_the_state(void) {
    NSImage *red = drawn_image(^(CGContextRef c, NSRect all) {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    for (int kind = 0; kind < 3; kind++) {
        for (int restore = 0; restore < 2; restore++) {
            NSImage *image = drawn_image(^(CGContextRef c, NSRect all) {
                (void)c;
                NSRect half = NSMakeRect(0, 0, 40, 20);
                [NSGraphicsContext saveGraphicsState];
                NSAffineTransform *transform = [NSAffineTransform transform];
                [transform scaleXBy:0 yBy:kind == 2 ? 0 : 1];
                [transform concat];
                [@"WWW" drawAtPoint:NSZeroPoint withAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:20] }];
                [red drawInRect:all];
                [[NSColor redColor] set];
                [NSBezierPath strokeRect:NSMakeRect(5, 5, 30, 30)];
                NSRectFill(all);
                [NSGraphicsContext restoreGraphicsState];
                if (!restore) return;
                if (kind == 0) [red drawInRect:half];
                [[NSColor redColor] set];
                if (kind != 0) NSRectFill(half);
            });
            ASSERT_EQ(count_other_pixels(image, 0), restore ? 40 * 20 : 0);
            ASSERT_EQ(image_pixel(image, 20, 30), restore ? RED : 0);
        }
    }
}

/* Text and pictures through a mask which no state ends: only the left half is drawn on */
static void test_text_and_images_through_a_mask(void) {
    NSImage *left = drawn_image(^(CGContextRef c, NSRect all) {
        (void)all;
        CGContextSetRGBFillColor(c, 0, 0, 0, 1);
        CGContextFillRect(c, CGRectMake(0, 0, 20, 40));
    });
    NSImage *red = drawn_image(^(CGContextRef c, NSRect all) {
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    for (int kind = 0; kind < 2; kind++) {
        NSImage *image = drawn_image(^(CGContextRef c, NSRect all) {
            CGContextClipToMask(c, NSRectToCGRect(all), [left CGImageForProposedRect:NULL context:nil hints:nil]);
            if (kind) {
                [red drawInRect:all];
            } else {
                [@"WWWWWW" drawAtPoint:NSMakePoint(0, 5) withAttributes:@{
                    NSFontAttributeName: [NSFont boldSystemFontOfSize:20] }];
            }
        });
        int inside = 0, outside = 0;
        cairo_surface_t *bitmap = image_bitmap(image);
        for (int y = 0; y < 40; y++) {
            for (int x = 0; x < 40; x++) {
                if (!bitmap_pixel(bitmap, x, y)) continue;
                if (x < 20) inside++;
                else outside++;
            }
        }
        ASSERT_EQ(outside, 0);
        ASSERT_TRUE(kind ? inside == 20 * 40 : inside > 50);
    }
}

/* A context for AppKit drawing: Core Graphics starts with lines of 1 point, whatever a path was stroked with before;
   the line width 0 of a path is one pixel at every scale */
static void test_line_widths_of_a_drawing_context(void) {
    for (int scale = 1; scale <= 2; scale++) {
        for (int kind = 0; kind < 3; kind++) {
            NSImage *image = drawn_image(^(CGContextRef c, NSRect all) {
                (void)all;
                CGContextScaleCTM(c, scale, scale);
                [[NSColor redColor] set];
                if (kind != 0) {
                    NSBezierPath *path = [NSBezierPath bezierPath];
                    CGFloat x = kind == 1 ? 5 + 0.5 / scale : 100;
                    path.lineWidth = kind == 1 ? 0 : 6;
                    [path moveToPoint:NSMakePoint(x, -5)];
                    [path lineToPoint:NSMakePoint(x, 45)];
                    [path stroke];
                }
                if (kind != 1) {
                    CGContextSetRGBStrokeColor(c, 1, 0, 0, 1);
                    CGContextMoveToPoint(c, 5.5, 0);
                    CGContextAddLineToPoint(c, 5.5, 40);
                    CGContextStrokePath(c);
                }
            });
            int width = kind == 1 ? 1 : scale;
            for (int x = 0; x < 40; x++) {
                ASSERT_TRUE(pixel_near(image_pixel(image, x, 20), x >= 5 * scale && x < 5 * scale + width ? RED : 0, 2));
            }
        }
    }
}

/* Text and pictures are upright in the space of the view or image, flipped or not, and turn and mirror with the
   transforms made after that. The letter is an L, with most of its ink in the lower left; the picture has only its upper
   left quarter. */
static void test_text_and_images_turn_with_the_transform(void) {
    static const NSAffineTransformStruct transforms[] = {
        { 1, 0, 0, 1, 0, 0 },  { 0, 1, -1, 0, 0, 0 }, { -1, 0, 0, -1, 0, 0 }, { 0, -1, 1, 0, 0, 0 },
        { -1, 0, 0, 1, 0, 0 }, { 1, 0, 0, -1, 0, 0 },
    };
    NSImage *quarter = drawn_image(^(CGContextRef c, NSRect all) {
        (void)all;
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextFillRect(c, CGRectMake(0, 20, 20, 20));
    });
    NSDictionary *attributes = @{ NSFontAttributeName: [NSFont boldSystemFontOfSize:24] };
    NSSize size = [@"L" sizeWithAttributes:attributes];
    for (int kind = 0; kind < 3; kind++) {
        for (int flipped = 0; flipped < 2; flipped++) {
            /* the last one: mirrored up and down twice, one in the other */
            for (int i = 0; i < 7; i++) {
                NSImage *image = [NSImage imageWithSize:NSMakeSize(60, 60)
                                                flipped:flipped
                                         drawingHandler:^BOOL(NSRect bounds) {
                    (void)bounds;
                    NSAffineTransform *centre = [NSAffineTransform transform];
                    [centre translateXBy:30 yBy:30];
                    [centre concat];
                    for (int n = i < 6 ? 1 : 2; n > 0; n--) {
                        NSAffineTransform *transform = [NSAffineTransform transform];
                        transform.transformStruct = transforms[i < 6 ? i : 5];
                        [transform concat];
                    }
                    if (kind == 0) {
                        [@"L" drawAtPoint:NSMakePoint(-size.width / 2, -size.height / 2) withAttributes:attributes];
                    } else if (kind == 1) {
                        [@"L" drawInRect:NSMakeRect(-size.width / 2, -size.height / 2, size.width + 1, size.height)
                            withAttributes:attributes];
                    } else {
                        [quarter drawInRect:NSMakeRect(-20, -20, 40, 40)];
                    }
                    return YES;
                }];
                int left = 60, right = -1, top = 60, bottom = -1;
                cairo_surface_t *bitmap = image_bitmap(image);
                for (int y = 0; y < 60; y++) {
                    for (int x = 0; x < 60; x++) {
                        if ((bitmap_pixel(bitmap, x, y) >> 24) < 100) continue;
                        if (x < left) left = x;
                        if (x > right) right = x;
                        if (y < top) top = y;
                        if (y > bottom) bottom = y;
                    }
                }
                ASSERT_TRUE(right > left && bottom > top);
                /* where the ink is: for the letter within its box, for the picture within the image */
                double middleX = kind < 2 ? (left + right) / 2.0 : 29.5, middleY = kind < 2 ? (top + bottom) / 2.0 : 29.5;
                double toRight = 0, toBottom = 0;
                for (int y = top; y <= bottom; y++) {
                    for (int x = left; x <= right; x++) {
                        double alpha = bitmap_pixel(bitmap, x, y) >> 24;
                        toRight += alpha * (x - middleX);
                        toBottom += alpha * (y - middleY);
                    }
                }
                /* the corner with the ink, as a direction in the space of the drawing, and where it goes */
                NSAffineTransformStruct t = i < 6 ? transforms[i] : transforms[0];
                double x = -1, y = (kind < 2) == (flipped != 0) ? 1 : -1;
                double wantRight = t.m11 * x + t.m21 * y, wantDown = t.m12 * x + t.m22 * y;
                if (!flipped) wantDown = -wantDown;
                if ((toRight > 0) != (wantRight > 0) || (toBottom > 0) != (wantDown > 0)) {
                    fprintf(stderr, "  kind %d, flipped %d, transform %d: ink to the %s %s, expected %s %s\n", kind, flipped, i,
                            toBottom > 0 ? "bottom" : "top", toRight > 0 ? "right" : "left",
                            wantDown > 0 ? "bottom" : "top", wantRight > 0 ? "right" : "left");
                    g_current_test_failed = 1;
                }
            }
        }
    }
}

/* Source rectangles and operations of -[NSImage drawInRect:fromRect:operation:fraction:]. The expected pixels are those
   of macOS. */

#define GREEN 0xFF00FF00u
#define BLUE 0xFF0000FFu
#define WHITE 0xFFFFFFFFu
#define GREY 0xFF808080u

/* 8 x 8 pixels and points in quarters, the first row on top */
static NSImage *quartered_image(uint32_t topLeft, uint32_t topRight, uint32_t bottomLeft, uint32_t bottomRight) {
    uint32_t pixels[64];
    for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x++) {
            pixels[y * 8 + x] = y < 4 ? (x < 4 ? topLeft : topRight) : (x < 4 ? bottomLeft : bottomRight);
        }
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, 8, 8, 8, 32, space,
                                                 (uint32_t)kCGImageAlphaPremultipliedFirst
                                                     | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGImageRef picture = CGBitmapContextCreateImage(context);
    NSImage *image = [[NSImage alloc] initWithCGImage:picture size:NSMakeSize(8, 8)];
    CGImageRelease(picture);
    CGContextRelease(context);
    return image;
}

/* 24 x 24, filled with the background before `draw` */
static NSImage *drawn_over(uint32_t background, BOOL flipped, void (^draw)(CGContextRef c)) {
    return [NSImage imageWithSize:NSMakeSize(24, 24)
                          flipped:flipped
                   drawingHandler:^BOOL(NSRect bounds) {
        CGContextRef c = [NSGraphicsContext currentContext].CGContext;
        CGFloat alpha = (background >> 24) / 255.0;
        CGContextSetRGBFillColor(c, ((background >> 16) & 255) / 255.0 / alpha, ((background >> 8) & 255) / 255.0 / alpha,
                                 (background & 255) / 255.0 / alpha, alpha);
        CGContextFillRect(c, NSRectToCGRect(bounds));
        CGContextSetInterpolationQuality(c, kCGInterpolationNone);
        draw(c);
        return YES;
    }];
}

/* The picture covers left..right, top..bottom (counted from the top of the image), its quarters meet at the middle;
   everything else is grey */
typedef struct {
    int left, top, right, bottom, middleX, middleY;
} QuarteredBox;

static int shows_quarters(NSImage *image, QuarteredBox box, const char *what) {
    cairo_surface_t *bitmap = image_bitmap(image);
    for (int y = 0; y < 24; y++) {
        for (int x = 0; x < 24; x++) {
            uint32_t want = GREY;
            if (x >= box.left && x < box.right && y >= box.top && y < box.bottom) {
                want = y < box.middleY ? (x < box.middleX ? RED : GREEN) : (x < box.middleX ? BLUE : WHITE);
            }
            if (!pixel_near(bitmap_pixel(bitmap, x, y), want, 1)) {
                fprintf(stderr, "  %s: pixel %d, %d is %08x, expected %08x\n", what, x, y,
                        (unsigned)bitmap_pixel(bitmap, x, y), (unsigned)want);
                return 0;
            }
        }
    }
    return 1;
}

static void test_image_source_rectangles(void) {
    static const struct {
        const char *what;
        NSRect from;
        QuarteredBox box;     /* in a context which is not flipped */
        QuarteredBox upright; /* flipped, respecting that */
    } cases[] = {
        { "zero", { { 0, 0 }, { 0, 0 } }, { 4, 6, 20, 22, 12, 14 }, { 4, 2, 20, 18, 12, 10 } },
        { "no width", { { 0, 0 }, { 0, 4 } }, { 4, 6, 20, 22, 12, 14 }, { 4, 2, 20, 18, 12, 10 } },
        { "empty, not at the origin", { { 2, 2 }, { 0, 0 } }, { 4, 10, 16, 22, 8, 18 }, { 4, 6, 16, 18, 8, 14 } },
        { "left half", { { 0, 0 }, { 4, 8 } }, { 4, 6, 20, 22, 20, 14 }, { 4, 2, 20, 18, 20, 10 } },
        { "bottom half", { { 0, 0 }, { 8, 4 } }, { 4, 6, 20, 22, 12, 6 }, { 4, 2, 20, 18, 12, 2 } },
        { "inside", { { 2, 2 }, { 4, 4 } }, { 4, 6, 20, 22, 12, 14 }, { 4, 2, 20, 18, 12, 10 } },
        { "out at the top right", { { 4, 4 }, { 8, 8 } }, { 4, 14, 12, 22, 4, 22 }, { 4, 10, 12, 18, 4, 18 } },
        { "out at the bottom left", { { -4, -4 }, { 8, 8 } }, { 12, 6, 20, 14, 20, 6 }, { 12, 2, 20, 10, 20, 2 } },
        { "larger", { { -4, -4 }, { 16, 16 } }, { 8, 10, 16, 18, 12, 14 }, { 8, 6, 16, 14, 12, 10 } },
        { "outside", { { 20, 20 }, { 4, 4 } }, { 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0 } },
        { "negative", { { 8, 8 }, { -4, -4 } }, { 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0 } },
    };
    NSImage *picture = quartered_image(RED, GREEN, BLUE, WHITE);
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSRect from = cases[i].from;
        for (NSUInteger op = NSCompositingOperationCopy; op <= NSCompositingOperationSourceOver; op++) {
            NSImage *plain = drawn_over(GREY, NO, ^(CGContextRef c) {
                (void)c;
                [picture drawInRect:NSMakeRect(4, 2, 16, 16) fromRect:from operation:(NSUInteger)op fraction:1];
            });
            ASSERT_TRUE(shows_quarters(plain, cases[i].box, cases[i].what));
            NSImage *upright = drawn_over(GREY, YES, ^(CGContextRef c) {
                (void)c;
                [picture drawInRect:NSMakeRect(4, 2, 16, 16) fromRect:from operation:(NSUInteger)op fraction:1
                     respectFlipped:YES hints:nil];
            });
            ASSERT_TRUE(shows_quarters(upright, cases[i].upright, cases[i].what));
            /* flipped, without respecting that: upside down */
            NSImage *turned = drawn_over(GREY, YES, ^(CGContextRef c) {
                (void)c;
                [picture drawInRect:NSMakeRect(4, 2, 16, 16) fromRect:from operation:(NSUInteger)op fraction:1];
            });
            cairo_surface_t *turnedBitmap = image_bitmap(turned), *plainBitmap = image_bitmap(plain);
            for (int y = 0; y < 24; y++) {
                for (int x = 0; x < 24; x++) {
                    ASSERT_EQ(bitmap_pixel(turnedBitmap, x, y), bitmap_pixel(plainBitmap, x, 23 - y));
                }
            }
        }
    }
    /* the source rectangle is in points, whatever the pixels are */
    NSImage *large = quartered_image(RED, GREEN, BLUE, WHITE);
    large.size = NSMakeSize(16, 16);
    ASSERT_TRUE(shows_quarters(drawn_over(GREY, NO, ^(CGContextRef c) {
        (void)c;
        [large drawInRect:NSMakeRect(4, 2, 16, 16) fromRect:NSMakeRect(0, 0, 8, 8) operation:NSCompositingOperationCopy
                 fraction:1];
    }), (QuarteredBox){ 4, 6, 20, 22, 20, 6 }, "in points"));
    /* at a point: as big as the source rectangle */
    ASSERT_TRUE(shows_quarters(drawn_over(GREY, NO, ^(CGContextRef c) {
        (void)c;
        [picture drawAtPoint:NSMakePoint(4, 2) fromRect:NSMakeRect(2, 2, 4, 4) operation:NSCompositingOperationCopy
                    fraction:1];
    }), (QuarteredBox){ 4, 18, 8, 22, 6, 20 }, "at a point"));
    /* an image which is drawn again for the destination */
    NSImage *handler = [NSImage imageWithSize:NSMakeSize(8, 8) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        CGContextSetInterpolationQuality(NSGraphicsContext.currentContext.CGContext, kCGInterpolationNone);
        [picture drawInRect:rect];
        return YES;
    }];
    ASSERT_TRUE(shows_quarters(drawn_over(GREY, NO, ^(CGContextRef c) {
        (void)c;
        [handler drawInRect:NSMakeRect(4, 2, 16, 16) fromRect:NSMakeRect(4, 4, 8, 8)
                  operation:NSCompositingOperationCopy fraction:1];
    }), (QuarteredBox){ 4, 14, 12, 22, 4, 22 }, "handler"));
    /* nothing for an empty or negative destination */
    ASSERT_TRUE(shows_quarters(drawn_over(GREY, NO, ^(CGContextRef c) {
        (void)c;
        [picture drawInRect:NSMakeRect(4, 4, 0, 8) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
        [picture drawInRect:NSMakeRect(12, 12, -8, -8) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
    }), (QuarteredBox){ 0, 0, 0, 0, 0, 0 }, "no destination"));
}

/* Which way up a picture is in a space whose y points down: only -drawInRect: and the method which is asked to respect it
   draw upright */
static void test_images_in_flipped_contexts(void) {
    NSImage *picture = quartered_image(RED, GREEN, BLUE, WHITE);
    CGImageRef bitmap = CGImageRetain([picture CGImageForProposedRect:NULL context:nil hints:nil]);
    NSRect all = NSMakeRect(0, 0, 24, 24);
    for (int focus = 0; focus < 2; focus++) { /* in the handler of an image, and between lockFocusFlipped: and unlockFocus */
        for (int flipped = 0; flipped < 2; flipped++) {
            for (int kind = 0; kind < 7; kind++) {
                void (^draw)(CGContextRef c) = ^(CGContextRef c) {
                    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
                    switch (kind) {
                        case 0: [picture drawInRect:all]; break;
                        case 1:
                            [picture drawInRect:all fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                                       fraction:1 respectFlipped:YES hints:nil];
                            break;
                        case 2:
                            [picture drawInRect:all fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                                       fraction:1 respectFlipped:NO hints:nil];
                            break;
                        case 3:
                            [picture drawInRect:all fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                                       fraction:1];
                            break;
                        case 4:
                            CGContextScaleCTM(c, 3, 3);
                            [picture drawAtPoint:NSZeroPoint fromRect:NSZeroRect operation:NSCompositingOperationCopy
                                        fraction:1];
                            break;
                        case 5: CGContextDrawImage(c, NSRectToCGRect(all), bitmap); break;
                        default: /* the lower half of the space */
                            [[NSColor redColor] setFill];
                            NSRectFill(NSMakeRect(0, 0, 24, 12));
                            break;
                    }
                };
                NSImage *image;
                if (focus) {
                    image = [[NSImage alloc] initWithSize:NSMakeSize(24, 24)];
                    [image lockFocusFlipped:flipped];
                    draw([NSGraphicsContext currentContext].CGContext);
                    [image unlockFocus];
                } else {
                    image = drawn_over(WHITE, flipped, draw);
                }
                uint32_t top = image_pixel(image, 2, 2), bottom = image_pixel(image, 2, 21);
                if (kind == 6) {
                    ASSERT_EQ(top == RED, flipped);
                    ASSERT_EQ(bottom == RED, !flipped);
                    continue;
                }
                BOOL upright = !flipped || kind < 2;
                if (top != (upright ? RED : BLUE) || bottom != (upright ? BLUE : RED)) {
                    fprintf(stderr, "  kind %d, flipped %d, focus %d: %08x over %08x\n", kind, flipped, focus,
                            (unsigned)top, (unsigned)bottom);
                    g_current_test_failed = 1;
                }
            }
        }
    }
    CGImageRelease(bitmap);

    /* a mask in a flipped space is upside down as well: an image which was turned before is upright */
    NSImage *upper = quartered_image(RED, RED, 0, 0);
    NSImage *turned = [[NSImage alloc] initWithSize:NSMakeSize(8, 8)];
    [turned lockFocusFlipped:YES];
    [upper drawInRect:NSMakeRect(0, 0, 8, 8) fromRect:NSMakeRect(0, 0, 8, 8) operation:NSCompositingOperationCopy
             fraction:1 respectFlipped:NO hints:nil];
    [turned unlockFocus];
    NSImage *masked = drawn_over(WHITE, YES, ^(CGContextRef c) {
        CGContextClipToMask(c, NSRectToCGRect(all), [turned CGImageForProposedRect:NULL context:nil hints:nil]);
        CGContextSetRGBFillColor(c, 0, 0, 1, 1);
        CGContextFillRect(c, NSRectToCGRect(all));
    });
    ASSERT_EQ(image_pixel(masked, 12, 2), BLUE);
    ASSERT_EQ(image_pixel(masked, 12, 21), WHITE);
}

static void test_image_operations(void) {
    /* red, half transparent blue and white, on opaque grey and on half transparent green */
    static const uint32_t expected[29][6] = {
        { 0, 0, 0, 0, 0, 0 },
        { 0xffff0000, 0x80000080, 0xffffffff, 0xffff0000, 0x80000080, 0xffffffff },
        { 0xffff0000, 0xff4040c0, 0xffffffff, 0xffff0000, 0xc0004080, 0xffffffff },
        { 0xffff0000, 0x80000080, 0xffffffff, 0x80800000, 0x40000040, 0x80808080 },
        { 0x00000000, 0x00000000, 0x00000000, 0x7f7f0000, 0x40000040, 0x7f7f7f7f },
        { 0xffff0000, 0xff4040c0, 0xffffffff, 0x80800000, 0x80004040, 0x80808080 },
        { 0xff808080, 0xff808080, 0xff808080, 0xff7f8000, 0xc0008040, 0xff7fff7f },
        { 0xff808080, 0x80404040, 0xff808080, 0x80008000, 0x40004000, 0x80008000 },
        { 0x00000000, 0x7f404040, 0x00000000, 0x00000000, 0x40004000, 0x00000000 },
        { 0xff808080, 0x80404040, 0xff808080, 0xff7f8000, 0x80004040, 0xff7fff7f },
        { 0x00000000, 0x7f404040, 0x00000000, 0x7f7f0000, 0x7f004040, 0x7f7f7f7f },
        { 0xff800000, 0xff000080, 0xff808080, 0xff7f0000, 0xff007f7f, 0xff7fff7f },
        { 0xffff0000, 0xff4040c0, 0xffffffff, 0xffff0000, 0xc0004080, 0xffffffff },
        { 0xffff8080, 0xff8080ff, 0xffffffff, 0xffff8000, 0xff008080, 0xffffffff },
        { 0xff800000, 0xff404080, 0xff808080, 0xff7f0000, 0xbf004040, 0xff7fff7f },
        { 0xffff8080, 0xff8080c0, 0xffffffff, 0xffff8000, 0xc0008080, 0xffffffff },
        { 0xffff0101, 0xff4040c0, 0xffffffff, 0xff7f8000, 0xc0008040, 0xff7fff7f },
        { 0xff800000, 0xff404080, 0xff808080, 0xff7f0000, 0xc0004040, 0xff7fff7f },
        { 0xffff8080, 0xff8080c0, 0xffffffff, 0xffff8000, 0xc0008080, 0xffffffff },
        { 0xffff8080, 0xff8080ff, 0xffffffff, 0xff7f8000, 0xc0008040, 0xff7fff7f },
        { 0xff800000, 0xff000080, 0xff808080, 0xff7f8000, 0xc0008040, 0xff7fff7f },
        { 0xffc04040, 0xff6060a0, 0xffc0c0c0, 0xff7f8000, 0xc0008040, 0xff7fff7f },
        { 0xffff0000, 0xff4040c0, 0xffffffff, 0xffff0000, 0xc0004080, 0xffffffff },
        { 0xff7f8080, 0xff80807f, 0xff7f7f7f, 0xffff8000, 0xc0008080, 0xffff7fff },
        { 0xff7f8080, 0xff80807f, 0xff7f7f7f, 0xffff8000, 0xc0008080, 0xffff7fff },
        { 0xff808080, 0xff808080, 0xff808080, 0xffff3535, 0xc0236380, 0xffcbcbcb },
        { 0xff808080, 0xff808080, 0xff808080, 0xff7f8000, 0xc0008040, 0xffcbcbcb },
        { 0xffff4949, 0xff7878c0, 0xff808080, 0xffff3535, 0xc0236380, 0xffcbcbcb },
        { 0xff4d4d4d, 0xff4e4e4e, 0xffffffff, 0xff7f4200, 0xc0004c40, 0xff01ff01 },
    };
    static const uint32_t backgrounds[2] = { GREY, 0x80008000u };
    NSImage *picture = quartered_image(RED, 0, 0x80000080u, WHITE);
    for (int op = 0; op < 29; op++) {
#ifndef _WIN32
        if (op == NSCompositingOperationPlusDarker) continue; /* cairo has none */
#endif
        for (int b = 0; b < 2; b++) {
            NSImage *image = drawn_over(backgrounds[b], NO, ^(CGContextRef c) {
                (void)c;
                [picture drawInRect:NSMakeRect(8, 8, 8, 8) fromRect:NSZeroRect operation:(NSUInteger)op fraction:1];
            });
            /* where the picture is transparent */
            BOOL clears = op == 0 || op == 1 || op == 3 || op == 4 || op == 7 || op == 9;
            const uint32_t want[5] = { expected[op][b * 3], expected[op][b * 3 + 1], expected[op][b * 3 + 2],
                                       clears ? 0 : backgrounds[b], backgrounds[b] };
            static const int at[5][2] = { { 9, 9 }, { 9, 14 }, { 14, 14 }, { 14, 9 }, { 2, 2 } };
            for (int i = 0; i < 5; i++) {
                /* a colour dodge or burn with a half transparent picture is less on the others than on macOS */
                if (i == 1 && b == 0 && (op == 19 || op == 20)) continue;
                /* the luminosity of white makes any colour white; macOS leaves this green as it is */
                if (i == 2 && b == 1 && op == NSCompositingOperationLuminosity) continue;
                int tolerance = op == NSCompositingOperationSoftLight ? 13 : (op < 14 ? 1 : 3);
                uint32_t pixel = image_pixel(image, at[i][0], at[i][1]);
                if (!pixel_near(pixel, want[i], tolerance)) {
                    fprintf(stderr, "  operation %d, background %08x, sample %d: %08x, expected %08x\n", op,
                            (unsigned)backgrounds[b], i, (unsigned)pixel, (unsigned)want[i]);
                    g_current_test_failed = 1;
                }
            }
        }
    }
}

static void test_image_copy_fraction_edges_and_mask(void) {
    NSImage *picture = quartered_image(RED, GREEN, BLUE, WHITE);
    /* the fraction is that of the picture, and in place of the context's alpha */
    NSImage *image = drawn_over(GREY, NO, ^(CGContextRef c) {
        CGContextSetAlpha(c, 0.25);
        [picture drawInRect:NSMakeRect(8, 8, 8, 8) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:0.5];
    });
    ASSERT_NEAR_PIXEL(image, 9, 9, 0x80800000u);
    ASSERT_NEAR_PIXEL(image, 2, 2, GREY);
    /* between two pixels: half of the change */
    image = drawn_over(GREY, NO, ^(CGContextRef c) {
        (void)c;
        [picture drawInRect:NSMakeRect(4.5, 4, 8, 8) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
    });
    ASSERT_NEAR_PIXEL(image, 3, 14, GREY);
    ASSERT_NEAR_PIXEL(image, 4, 14, 0xffbf4040u);
    ASSERT_NEAR_PIXEL(image, 5, 14, RED);
    ASSERT_NEAR_PIXEL(image, 12, 14, 0xff40bf40u);
    ASSERT_NEAR_PIXEL(image, 13, 14, GREY);
    /* a clip and a mask hold for every operation, and the path of the context stays */
    CGContextRef m = CGBitmapContextCreateARGB32(24, 24);
    CGContextSetRGBFillColor(m, 0, 0, 0, 1);
    CGContextFillRect(m, CGRectMake(12, 0, 12, 24));
    CGImageRef mask = CGBitmapContextCreateImage(m);
    CGContextRelease(m);
    for (NSUInteger op = NSCompositingOperationClear; op <= NSCompositingOperationXOR; op++) {
        uint32_t inside = 0;
        for (int masked = 0; masked < 2; masked++) {
            image = drawn_over(0x80008000u, NO, ^(CGContextRef c) {
                CGContextSaveGState(c);
                if (masked) CGContextClipToMask(c, CGRectMake(0, 0, 24, 24), mask);
                else CGContextClipToRect(c, CGRectMake(12, 0, 12, 24));
                CGContextAddRect(c, CGRectMake(20, 20, 4, 4));
                [picture drawInRect:NSMakeRect(4, 2, 16, 16) fromRect:NSZeroRect operation:op fraction:1];
                CGContextSetRGBFillColor(c, 1, 0, 0, 1);
                CGContextFillPath(c);
                CGContextRestoreGState(c);
            });
            ASSERT_NEAR_PIXEL(image, 11, 18, 0x80008000u);
            ASSERT_NEAR_PIXEL(image, 22, 12, 0x80008000u);
            ASSERT_NEAR_PIXEL(image, 22, 2, RED);
            if (masked) ASSERT_NEAR_PIXEL(image, 14, 18, inside);
            inside = image_pixel(image, 14, 18);
        }
    }
    CGImageRelease(mask);
}

/* A layer's background and its blurred shadow, painted into a context with an alpha */
static int layer_pixel_alpha(CGFloat alpha, int x) {
    CALayer *layer = [CALayer layer];
    layer.backgroundColor = (__bridge CGColorRef)[NSColor redColor];
    layer.shadowOpacity = 1.0f;
    layer.shadowRadius = 2.0;
    layer.shadowOffset = CGSizeMake(20, 0);
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(60, 40)];
    [image lockFocus];
    CGContextRef c = [NSGraphicsContext currentContext].CGContext;
    CGContextSetAlpha(c, alpha);
    _CRViewPaintLayerTree((NSView *_Nonnull)nil, layer, c, 40, 40);
    [image unlockFocus];
    return (int)(image_pixel(image, x, 20) >> 24);
}

static void test_context_alpha_shadow(void) {
    /* at x = 50 there is only the shadow */
    ASSERT_TRUE(layer_pixel_alpha(1.0, 50) > 240);
    ASSERT_TRUE(abs(layer_pixel_alpha(0.5, 50) - 128) <= 3);
}

/* --- The opacity of layers: the colours are those of Core Animation --- */

static CALayer *solid_layer(CGRect frame, NSColor *colour, float opacity) {
    CALayer *layer = [CALayer layer];
    layer.frame = frame;
    layer.backgroundColor = (__bridge CGColorRef)colour;
    layer.opacity = opacity;
    return layer;
}

static NSImage *layer_image(CALayer *root, int width, int height, void (^content)(void)) {
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(width, height)];
    [image lockFocus];
    _CRViewPaintLayerTreeAndContent((NSView *_Nonnull)nil, root, [NSGraphicsContext currentContext].CGContext, width,
                                    height, root.opacity, content);
    [image unlockFocus];
    return image;
}

static void test_layer_opacity_fades_sublayers_as_one_picture(void) {
    CALayer *root = [CALayer layer];
    CALayer *group = solid_layer(CGRectMake(0, 0, 40, 20), rgb(1, 0, 0), 0.5f);
    [group addSublayer:solid_layer(CGRectMake(10, 0, 20, 20), rgb(0, 1, 0), 1)];
    [group addSublayer:solid_layer(CGRectMake(20, 0, 20, 20), rgb(0, 0, 1), 0.5f)];
    [root addSublayer:group];
    NSImage *image = layer_image(root, 60, 20, nil);
    ASSERT_NEAR_PIXEL(image, 5, 10, 0x80800000u);
    ASSERT_NEAR_PIXEL(image, 15, 10, 0x80008000u);
    ASSERT_NEAR_PIXEL(image, 25, 10, 0x80004040u);
    ASSERT_NEAR_PIXEL(image, 35, 10, 0x80400040u);
    ASSERT_EQ(image_pixel(image, 50, 10), 0);
    group.opacity = 0;
    ASSERT_EQ(count_other_pixels(layer_image(root, 60, 20, nil), 0), 0);

    /* the shadow and the border of the layer itself */
    root = [CALayer layer];
    CALayer *box = solid_layer(CGRectMake(10, 10, 20, 20), rgb(1, 0, 0), 0.5f);
    box.shadowOpacity = 1;
    box.shadowRadius = 0;
    box.shadowOffset = CGSizeMake(10, 0);
    box.borderWidth = 4;
    box.borderColor = (__bridge CGColorRef)rgb(0, 0, 1);
    [root addSublayer:box];
    image = layer_image(root, 60, 40, nil);
    ASSERT_NEAR_PIXEL(image, 20, 20, 0x80800000u);
    ASSERT_NEAR_PIXEL(image, 35, 20, 0x80000000u);
    ASSERT_NEAR_PIXEL(image, 11, 20, 0x80000080u);
    ASSERT_NEAR_PIXEL(image, 29, 20, 0x80000080u);
}

static void test_layer_opacity_fades_what_the_view_draws(void) {
    CALayer *root = solid_layer(CGRectZero, rgb(1, 0, 0), 0.5f);
    __block int calls = 0;
    void (^content)(void) = ^{
        calls++;
        CGContextRef c = [NSGraphicsContext currentContext].CGContext;
        if (root.opacity < 1) CGContextRestoreGState(c); /* one too many ends nothing outside of the group */
        CGContextSetRGBFillColor(c, 0, 1, 0, 1);
        CGContextFillRect(c, CGRectMake(20, 0, 20, 20));
    };
    NSImage *image = layer_image(root, 40, 20, content);
    ASSERT_NEAR_PIXEL(image, 10, 10, 0x80800000u);
    ASSERT_NEAR_PIXEL(image, 30, 10, 0x80008000u);
    root.opacity = 1;
    image = layer_image(root, 40, 20, content);
    ASSERT_NEAR_PIXEL(image, 10, 10, RED);
    ASSERT_NEAR_PIXEL(image, 30, 10, 0xFF00FF00u);
    ASSERT_EQ(calls, 2);
    root.opacity = 0;
    ASSERT_EQ(count_other_pixels(layer_image(root, 40, 20, content), 0), 0);
    ASSERT_EQ(calls, 2);
}

/* What the view draws lies over the background and under the sublayers and the border, and masksToBounds clips it */
static void test_layer_order_of_what_the_view_draws(void) {
    CALayer *root = solid_layer(CGRectZero, rgb(0, 0, 1), 1);
    root.borderWidth = 4;
    root.borderColor = (__bridge CGColorRef)rgb(0, 0, 0);
    [root addSublayer:solid_layer(CGRectMake(10, 10, 20, 10), rgb(0, 1, 0), 1)];
    void (^content)(void) = ^{
        CGContextRef c = [NSGraphicsContext currentContext].CGContext;
        CGContextSetRGBFillColor(c, 1, 0, 0, 1);
        CGContextFillRect(c, CGRectMake(0, 0, 20, 40));
        CGContextFillRect(c, CGRectMake(0, 0, 40, 10));
    };
    /* (the context of a picture has y running up, the layers are turned against it: they run down here) */
    NSImage *image = layer_image(root, 40, 40, content);
    ASSERT_NEAR_PIXEL(image, 15, 25, RED);
    ASSERT_NEAR_PIXEL(image, 30, 33, RED);
    ASSERT_NEAR_PIXEL(image, 35, 7, 0xFF0000FFu);
    ASSERT_NEAR_PIXEL(image, 15, 15, 0xFF00FF00u);
    ASSERT_NEAR_PIXEL(image, 25, 15, 0xFF00FF00u);
    ASSERT_NEAR_PIXEL(image, 1, 20, 0xFF000000u);
    /* it takes the place of the contents, which show without it */
    root.contents = [NSImage imageWithSize:NSMakeSize(40, 40) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [rgb(0, 1, 1) setFill];
        [NSBezierPath fillRect:rect];
        return YES;
    }];
    image = layer_image(root, 40, 40, content);
    ASSERT_NEAR_PIXEL(image, 15, 25, RED);
    ASSERT_NEAR_PIXEL(image, 35, 7, 0xFF0000FFu);
    image = layer_image(root, 40, 40, nil);
    ASSERT_NEAR_PIXEL(image, 15, 25, 0xFF00FFFFu);
    ASSERT_NEAR_PIXEL(image, 35, 7, 0xFF00FFFFu);
    root.borderWidth = 0;
    root.cornerRadius = 20;
    root.masksToBounds = YES;
    image = layer_image(root, 40, 40, content);
    ASSERT_EQ(image_pixel(image, 1, 1), 0);
    ASSERT_NEAR_PIXEL(image, 10, 20, RED);
}

/* The soft edges of a clip, a mask and the alpha of the context count once for a group */
static void test_layer_opacity_under_a_clip(void) {
    CGContextRef m = CGBitmapContextCreateARGB32(40, 40);
    CGContextSetRGBFillColor(m, 0, 0, 0, 0.5);
    CGContextFillRect(m, CGRectMake(0, 0, 40, 40));
    CGImageRef mask = CGBitmapContextCreateImage(m);
    CGContextRelease(m);
    CALayer *root = [CALayer layer];
    root.opacity = 0.5f;
    [root addSublayer:solid_layer(CGRectMake(0, 0, 40, 40), rgb(1, 0, 0), 1)];
    for (int masked = 0; masked < 2; masked++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(40, 40)];
        [image lockFocus];
        CGContextRef c = [NSGraphicsContext currentContext].CGContext;
        CGContextSetAlpha(c, 0.5);
        if (masked) CGContextClipToMask(c, CGRectMake(0, 0, 40, 40), mask);
        CGContextMoveToPoint(c, 0, 0); /* the diagonal covers half of its pixels */
        CGContextAddLineToPoint(c, 40, 0);
        CGContextAddLineToPoint(c, 40, 40);
        CGContextClosePath(c);
        CGContextClip(c);
        _CRViewPaintLayerTree((NSView *_Nonnull)nil, root, c, 40, 40);
        [image unlockFocus];
        int inside = (int)(image_pixel(image, 35, 20) >> 24), edge = (int)(image_pixel(image, 20, 19) >> 24);
        ASSERT_DOUBLE_EQ(inside, masked ? 32 : 64, 2);
        /* once, not squared; Wine's GDI+ covers 3 of 8 parts of such a pixel */
        ASSERT_DOUBLE_EQ((double)edge / inside, 0.45, 0.12);
        ASSERT_EQ(image_pixel(image, 5, 5), 0);
    }
    CGImageRelease(mask);
}

/* --- Patterns: where the pictures lie is measured with AppKit (the backing store of a view, Core Animation) --- */

/* 12 x 8 points, clear but for a red bar at the bottom left and a blue one at the top left, 4 x 2 each */
static NSColor *pattern_colour(void) {
    return [NSColor colorWithPatternImage:[NSImage imageWithSize:NSMakeSize(12, 8) flipped:NO drawingHandler:^BOOL(NSRect r) {
        (void)r;
        [rgb(1, 0, 0) setFill];
        NSRectFill(NSMakeRect(0, 0, 4, 2));
        [rgb(0, 0, 1) setFill];
        NSRectFill(NSMakeRect(0, 6, 4, 2));
        return YES;
    }]];
}

/* What is drawn into 32 x 16 points at a scale, one letter for each point: R, B, '.' for clear, '?'; the rows from the top */
static NSString *drawn_points(double scale, void (^draw)(CGContextRef c)) {
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)(32 * scale), (size_t)(16 * scale));
    CGContextScaleCTM(c, scale, scale);
    draw(c);
    CGImageRef picture = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    cairo_surface_flush((cairo_surface_t *)picture);
    NSMutableString *rows = [NSMutableString string];
    for (int y = 0; y < 16; y++) {
        for (int x = 0; x < 32; x++) {
            uint32_t k = bitmap_pixel((cairo_surface_t *)picture, (int)((x + 0.5) * scale), (int)((y + 0.5) * scale));
            unsigned a = k >> 24, r = (k >> 16) & 255, b = k & 255;
            /* (a picture which is enlarged is smooth at its edges: most of the colour counts) */
            [rows appendString:a < 0x60 ? @"." : a > 0x80 && r > 2 * b ? @"R" : a > 0x80 && b > 2 * r ? @"B" : @"?"];
        }
        [rows appendString:@"\n"];
    }
    CGImageRelease(picture);
    return rows;
}

/* The same in the drawing context of a view */
static NSString *drawn_in_view(double scale, BOOL flipped, void (^draw)(void)) {
    return drawn_points(scale, ^(CGContextRef c) {
        _CRGraphicsContextPush(c, 16, flipped);
        draw();
        _CRGraphicsContextPop();
    });
}

/* What that is of the pattern: each letter of `rows` is a row with bars, 4 points wide, at `shift` and every 12 points from
   there, as far as they are within `left` and `right` */
static NSString *bars(const char *rows, int left, int right, int shift) {
    NSMutableString *s = [NSMutableString string];
    for (const char *row = rows; *row; row++) {
        for (int x = 0; x < 32; x++) {
            BOOL bar = x >= left && x < right && (x + 12 - shift) % 12 < 4;
            [s appendFormat:@"%c", bar ? *row : '.'];
        }
        [s appendString:@"\n"];
    }
    return s;
}

#define ASSERT_POINTS(seen, expected) \
    do { \
        NSString *seen_ = (seen), *expected_ = (expected); \
        if (![seen_ isEqualToString:expected_]) { \
            printf("  drawn:\n%s  expected:\n%s", seen_.UTF8String, expected_.UTF8String); \
            ASSERT_TRUE(NO); \
        } \
    } while (0)

static const char *const PATTERN_ROWS = "BB....RRBB....RR";

/* A pattern begins at the bottom left corner of the view, upright, flipped or not, whatever transform the program made */
static void test_pattern_colour_in_a_view(void) {
    const double scales[] = { 1, 1.25, 2 };
    for (int i = 0; i < 3; i++) {
        for (int flipped = 0; flipped < 2; flipped++) {
            NSColor *pattern = pattern_colour();
            NSString *whole = bars(PATTERN_ROWS, 0, 32, 0);
            ASSERT_POINTS(drawn_in_view(scales[i], flipped, ^{
                [pattern set];
                NSRectFill(NSMakeRect(0, 0, 32, 16));
            }), whole);
            ASSERT_POINTS(drawn_in_view(scales[i], flipped, ^{
                [pattern setFill];
                NSAffineTransform *t = [NSAffineTransform transform];
                [t scaleXBy:2 yBy:2];
                [t concat];
                [[NSBezierPath bezierPathWithRect:NSMakeRect(0, 0, 16, 8)] fill];
            }), whole);
            ASSERT_POINTS(drawn_in_view(scales[i], flipped, ^{
                [pattern setFill];
                CGContextTranslateCTM([NSGraphicsContext currentContext].CGContext, 16, 0);
                NSRectFill(NSMakeRect(0, 0, 32, 16));
            }), bars(PATTERN_ROWS, 16, 32, 0));
            /* a stroke; its inside, x from 4 to 28, stays clear */
            ASSERT_POINTS(drawn_in_view(scales[i], flipped, ^{
                [pattern setStroke];
                NSBezierPath *path = [NSBezierPath bezierPathWithRect:NSMakeRect(2, -10, 28, 36)];
                path.lineWidth = 4;
                [path stroke];
            }), bars(PATTERN_ROWS, 0, 4, 0));
        }
    }
}

/* The pattern is a part of the graphics state, for fills and strokes apart, and another colour takes its place */
static void test_pattern_colour_in_the_graphics_state(void) {
    NSColor *pattern = pattern_colour();
    NSString *whole = bars(PATTERN_ROWS, 0, 32, 0);
    __block NSString *rows = nil;
    rows = drawn_in_view(1, NO, ^{
        [pattern setFill];
        [NSGraphicsContext saveGraphicsState];
        [rgb(1, 0, 0) set];
        [NSGraphicsContext restoreGraphicsState];
        [rgb(0, 1, 0) setStroke];
        NSRectFill(NSMakeRect(0, 0, 32, 16));
    });
    ASSERT_POINTS(rows, whole);
    rows = drawn_in_view(1, NO, ^{
        [pattern set];
        [rgb(1, 0, 0) set];
        NSRectFill(NSMakeRect(0, 0, 32, 16));
    });
    ASSERT_EQ([rows componentsSeparatedByString:@"R"].count, 32 * 16 + 1);
    /* faded, and under a clip: a colour of a pixel is that of the picture once */
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(24, 16)];
    [image lockFocus];
    CGContextRef c = [NSGraphicsContext currentContext].CGContext;
    CGContextSetAlpha(c, 0.5);
    CGContextClipToRect(c, CGRectMake(0, 0, 14, 16));
    [pattern setFill];
    NSRectFill(NSMakeRect(0, 0, 24, 16));
    [rgb(0, 1, 0) setFill];
    CGContextSetAlpha(c, 1);
    NSRectFill(NSMakeRect(4, 0, 2, 16));
    [image unlockFocus];
    ASSERT_NEAR_PIXEL(image, 1, 15, 0x80800000u);
    ASSERT_NEAR_PIXEL(image, 1, 8, 0x80000080u);
    ASSERT_NEAR_PIXEL(image, 13, 15, 0x80800000u);
    ASSERT_EQ(image_pixel(image, 14, 15), 0);
    ASSERT_EQ(image_pixel(image, 1, 12), 0);
    ASSERT_NEAR_PIXEL(image, 5, 12, 0xFF00FF00u);
    /* a colour of its own: the picture is a copy, and there are no components */
    ASSERT_DOUBLE_EQ(pattern.patternImage.size.width, 12, 0.001);
    ASSERT_TRUE([pattern isEqual:pattern] && ![pattern isEqual:pattern_colour()] && ![pattern isEqual:NSColor.clearColor]);
    ASSERT_TRUE([pattern colorUsingColorSpace:NSColorSpace.sRGBColorSpace] == nil);
    ASSERT_TRUE([pattern colorWithAlphaComponent:0.5] == nil && [pattern shadowWithLevel:0.5] == nil);
    ASSERT_TRUE([rgb(1, 0, 0) blendedColorWithFraction:0.5 ofColor:pattern] == nil);
}

@interface FlippedLayerView : NSView
@end

@implementation FlippedLayerView
- (BOOL)isFlipped { return YES; }
@end

/* The background and the border of a layer: the pattern begins at the bottom left corner of each layer, in a flipped view
   at its top left corner, upright in both */
static void test_pattern_colour_of_layers(void) {
    const double scales[] = { 1, 1.25, 2 };
    for (int i = 0; i < 3; i++) {
        for (int flipped = 0; flipped < 2; flipped++) {
            NSView *view = flipped ? [[FlippedLayerView alloc] initWithFrame:NSMakeRect(0, 0, 32, 16)]
                                   : [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 32, 16)];
            double scale = scales[i];
            NSString *(^painted)(CALayer *) = ^(CALayer *root) {
                return drawn_points(scale, ^(CGContextRef c) { _CRViewPaintLayerTree(view, root, c, 32, 16); });
            };
            NSColor *colour = pattern_colour();
            CGColorRef pattern = (__bridge CGColorRef)colour;
            CALayer *root = [CALayer layer];
            root.backgroundColor = pattern;
            ASSERT_POINTS(painted(root), bars(PATTERN_ROWS, 0, 32, 0));
            root.backgroundColor = NULL;
            CALayer *sub = [CALayer layer];
            sub.frame = CGRectMake(4, 4, 24, 12); /* (whole pixels at every scale) */
            sub.backgroundColor = pattern;
            [root addSublayer:sub];
            ASSERT_POINTS(painted(root), bars(flipped ? "....BB....RRBB.." : "..RRBB....RR....", 4, 28, 4));
            [sub removeFromSuperlayer];
            root.borderColor = pattern;
            root.borderWidth = 4;
            NSArray<NSString *> *rows = [painted(root) componentsSeparatedByString:@"\n"];
            ASSERT_TRUE([rows[0] isEqualToString:@"BBBB........BBBB........BBBB...."]);
            ASSERT_TRUE([rows[6] isEqualToString:@"RRRR............................"]);
            ASSERT_TRUE([rows[15] isEqualToString:@"RRRR........RRRR........RRRR...."]);
        }
    }
}

/* The number of pixels with ink (alpha of 0x40 or more) in the rows [from, to) from the top */
static int ink_in_rows(CGImageRef picture, int from, int to) {
    cairo_surface_t *s = (cairo_surface_t *)picture;
    cairo_surface_flush(s);
    int count = 0;
    for (int y = from; y < to; y++) {
        const uint32_t *row = (const uint32_t *)(const void *)(cairo_image_surface_get_data(s) +
                                                               (size_t)y * (size_t)cairo_image_surface_get_stride(s));
        for (int x = 0; x < cairo_image_surface_get_width(s); x++) count += row[x] >= 0x40000000u;
    }
    return count;
}

/* The layers of a view which is not flipped, as a window paints them: the context has y pointing down. Pictures, text and
   what a delegate draws are upright. */
@interface LayerDrawer : NSObject <CALayerDelegate>
@end

@implementation LayerDrawer
- (void)drawLayer:(CALayer *)layer inContext:(void *)ctx {
    (void)layer;
    (void)ctx;
    [@"L" drawAtPoint:NSMakePoint(0, 0) withAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:30],
                                                          NSForegroundColorAttributeName: rgb(1, 0, 0) }];
}
@end

static void test_layers_are_upright_in_a_view_which_is_not_flipped(void) {
    LayerDrawer *drawer = [[LayerDrawer alloc] init];
    for (int kind = 0; kind < 3; kind++) {
        CALayer *layer = kind == 1 ? [CATextLayer layer] : [CALayer layer];
        if (kind == 0) {
            NSImage *lower = [[NSImage alloc] initWithSize:NSMakeSize(40, 40)];
            [lower lockFocus];
            [rgb(1, 0, 0) setFill];
            NSRectFill(NSMakeRect(0, 0, 40, 10));
            [lower unlockFocus];
            layer.contents = lower;
        } else if (kind == 1) {
            ((CATextLayer *)layer).string = @"L";
            ((CATextLayer *)layer).fontSize = 30;
            ((CATextLayer *)layer).foregroundColor = (__bridge CGColorRef)rgb(1, 0, 0);
        } else {
            layer.delegate = drawer;
        }
        CGContextRef c = CGBitmapContextCreateARGB32(40, 40);
        _CRViewPaintLayerTree((NSView *_Nonnull)nil, layer, c, 40, 40);
        CGImageRef picture = CGBitmapContextCreateImage(c);
        if (kind == 0) {
            ASSERT_EQ(ink_in_rows(picture, 0, 29), 0);
            ASSERT_TRUE(ink_in_rows(picture, 30, 40) > 300);
        } else { /* the foot of the L is at the end of its rows */
            int first = 0, last = 39;
            while (first < 40 && !ink_in_rows(picture, first, first + 1)) first++;
            while (last > first && !ink_in_rows(picture, last, last + 1)) last--;
            ASSERT_TRUE(last - first > 15);
            ASSERT_TRUE(ink_in_rows(picture, last - 2, last + 1) > 2 * ink_in_rows(picture, first, first + 3));
        }
        CGImageRelease(picture);
        CGContextRelease(c);
    }
}

/* CATextLayer's font. A layer is compared with a string drawn with the font which is expected. */

static NSString *const layer_text = @"iiiiiiii WWW";

static NSImage *text_layer_image(id font, CGFloat fontSize) {
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(240, 40)];
    CATextLayer *layer = [CATextLayer layer];
    layer.string = layer_text;
    layer.foregroundColor = (__bridge CGColorRef)[NSColor redColor];
    layer.font = (__bridge const void *)font;
    layer.fontSize = fontSize;
    [img lockFocus];
    _CRViewPaintLayerTree((NSView *_Nonnull)nil, layer, [NSGraphicsContext currentContext].CGContext, 240, 40);
    [img unlockFocus];
    return img;
}

static NSImage *string_image(NSFont *font) {
    return [NSImage imageWithSize:NSMakeSize(240, 40)
                          flipped:YES
                   drawingHandler:^BOOL(NSRect bounds) {
        (void)bounds;
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:layer_text attributes:@{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: [NSColor redColor] }];
        [[[_CRTextLayout alloc] initWithAttributedString:string width:0 lineBreakMode:NSLineBreakByClipping maxLines:0]
            drawAtPoint:NSZeroPoint inContext:[NSGraphicsContext currentContext].CGContext];
        return YES;
    }];
}

static int same_pixels(NSImage *a, NSImage *b) {
    int drawn = 0;
    cairo_surface_t *first = image_bitmap(a), *second = image_bitmap(b);
    int width = cairo_image_surface_get_width(first), height = cairo_image_surface_get_height(first);
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            if (bitmap_pixel(first, x, y) != bitmap_pixel(second, x, y)) return 0;
            drawn |= bitmap_pixel(first, x, y) != 0;
        }
    }
    return drawn;
}

static void test_text_layer_font_name(void) {
    NSImage *mono = text_layer_image(@"Monospace", 18);
    ASSERT_TRUE(same_pixels(mono, string_image([NSFont fontWithName:@"Monospace" size:18])));
    ASSERT_TRUE(!same_pixels(mono, string_image([NSFont systemFontOfSize:18])));
    /* the style at the end of a name */
    ASSERT_TRUE(same_pixels(text_layer_image(@"Monospace-Regular", 18), mono));
    NSImage *bold = text_layer_image(@"Monospace-Bold", 18);
    ASSERT_TRUE(same_pixels(bold, string_image([NSFont monospacedSystemFontOfSize:18 weight:NSFontWeightBold])));
    ASSERT_TRUE(!same_pixels(bold, mono));
}

static void test_text_layer_nsfont(void) {
    /* fontSize counts, not the size of the font */
    NSImage *mono = text_layer_image([NSFont fontWithName:@"Monospace" size:9], 18);
    ASSERT_TRUE(same_pixels(mono, string_image([NSFont fontWithName:@"Monospace" size:18])));
    NSImage *bold = text_layer_image([NSFont monospacedSystemFontOfSize:9 weight:NSFontWeightBold], 18);
    ASSERT_TRUE(same_pixels(bold, string_image([NSFont monospacedSystemFontOfSize:18 weight:NSFontWeightBold])));
    ASSERT_TRUE(!same_pixels(bold, mono));
    ASSERT_TRUE(same_pixels(text_layer_image([NSFont boldSystemFontOfSize:9], 18),
                            string_image([NSFont boldSystemFontOfSize:18])));
    /* without a font it is Helvetica, without a size 36 */
    ASSERT_TRUE(same_pixels(text_layer_image(nil, 18), string_image([NSFont fontWithName:@"Helvetica" size:18])));
    ASSERT_TRUE(same_pixels(text_layer_image([NSFont fontWithName:@"Monospace" size:9], 0),
                            string_image([NSFont fontWithName:@"Monospace" size:36])));
}

/* A text layer of the size as a view which is not flipped shows it (to be released) */
static CGImageRef text_layer_picture(CATextLayer *layer, int width, int height) {
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)width, (size_t)height);
    _CRViewPaintLayerTree((NSView *_Nonnull)nil, layer, c, width, height);
    CGImageRef picture = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return picture;
}

/* The colour of the pixel with the most ink; 0 without any */
static uint32_t text_layer_colour(CATextLayer *layer) {
    CGImageRef picture = text_layer_picture(layer, 60, 60);
    cairo_surface_t *s = (cairo_surface_t *)picture;
    cairo_surface_flush(s);
    uint32_t most = 0;
    for (int y = 0; y < 60; y++) {
        const uint32_t *row = (const uint32_t *)(const void *)(cairo_image_surface_get_data(s) +
                                                               (size_t)y * (size_t)cairo_image_surface_get_stride(s));
        for (int x = 0; x < 60; x++) {
            if (row[x] >> 24 > most >> 24) most = row[x];
        }
    }
    CGImageRelease(picture);
    return most;
}

static void test_text_layer_defaults_and_attributes(void) {
    CATextLayer *layer = [CATextLayer layer];
    ASSERT_DOUBLE_EQ(layer.fontSize, 36, 0);
    ASSERT_TRUE(!layer.wrapped);
    ASSERT_TRUE([layer.alignmentMode isEqualToString:kCAAlignmentNatural]);
    ASSERT_TRUE([layer.truncationMode isEqualToString:kCATruncationNone]);
    layer.string = @"\u2588"; /* a full block, solid ink in any font */
    ASSERT_EQ(text_layer_colour(layer), 0xFFFFFFFFu);
    layer.foregroundColor = NULL;
    ASSERT_EQ(text_layer_colour(layer), 0xFF000000u);
    layer.foregroundColor = (__bridge CGColorRef)rgb(0, 1, 0);
    ASSERT_EQ(text_layer_colour(layer), 0xFF00FF00u);

    /* the attributes of the string win over the layer, also the ones which are not there */
    layer.string = [[NSAttributedString alloc] initWithString:@"\u2588"];
    ASSERT_EQ(text_layer_colour(layer), 0xFF000000u);
    layer.string = [[NSAttributedString alloc] initWithString:@"\u2588"
                                                   attributes:@{ NSForegroundColorAttributeName: rgb(1, 0, 0) }];
    ASSERT_EQ(text_layer_colour(layer), RED);
    CGImageRef small = text_layer_picture(layer, 60, 60);
    layer.string = [[NSAttributedString alloc] initWithString:@"\u2588" attributes:@{
        NSForegroundColorAttributeName: rgb(1, 0, 0), NSFontAttributeName: [NSFont systemFontOfSize:36] }];
    CGImageRef big = text_layer_picture(layer, 60, 60);
    ASSERT_TRUE(ink_in_rows(small, 0, 60) > 20); /* 12 points */
    ASSERT_TRUE(ink_in_rows(big, 0, 60) > 5 * ink_in_rows(small, 0, 60));
    CGImageRelease(small);
    CGImageRelease(big);
}

/* The alignment of the layer counts, not that of a paragraph style; the text starts at the top and is cut at the edges */
static void test_text_layer_alignment(void) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentRight;
    NSDictionary *attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:20],
                                  NSForegroundColorAttributeName: rgb(1, 0, 0), NSParagraphStyleAttributeName: style };
    NSArray<NSString *> *modes = @[ kCAAlignmentNatural, kCAAlignmentLeft, kCAAlignmentCenter, kCAAlignmentRight,
                                    kCAAlignmentJustified ];
    for (NSString *mode in modes) {
        CATextLayer *layer = [CATextLayer layer];
        layer.string = [[NSAttributedString alloc] initWithString:@"\u2588" attributes:attributes];
        layer.alignmentMode = mode;
        CGImageRef picture = text_layer_picture(layer, 120, 100);
        cairo_surface_t *s = (cairo_surface_t *)picture;
        cairo_surface_flush(s);
        int left = 120, right = -1;
        for (int y = 0; y < 100; y++) {
            const uint32_t *row = (const uint32_t *)(const void *)(cairo_image_surface_get_data(s) +
                                                                   (size_t)y * (size_t)cairo_image_surface_get_stride(s));
            for (int x = 0; x < 120; x++) {
                if (row[x] < 0x80000000u) continue;
                if (x < left) left = x;
                if (x > right) right = x;
            }
        }
        if (mode == kCAAlignmentCenter) ASSERT_TRUE(abs(left - (119 - right)) <= 2);
        else if (mode == kCAAlignmentRight) ASSERT_TRUE(right >= 118 && left > 80);
        else ASSERT_TRUE(left <= 1 && right < 40);
        ASSERT_EQ(ink_in_rows(picture, 45, 100), 0);
        CGImageRelease(picture);
    }
}

static void test_text_layer_keeps_its_font(void) {
    CATextLayer *layer = [CATextLayer layer];
    __weak NSFont *font = nil;
    @autoreleasepool {
        NSFont *temporary = [NSFont fontWithName:@"Monospace" size:9];
        font = temporary;
        layer.font = (__bridge const void *)temporary;
    }
    ASSERT_TRUE(font != nil);
    ASSERT_TRUE(layer.font == (__bridge const void *)font);
}

static void test_font_manager_keeps_family_and_size(void) {
    NSFontManager *manager = [NSFontManager sharedFontManager];
    NSFont *plain = [NSFont fontWithName:@"Monospace" size:18];
    NSFont *bold = [manager convertFont:plain toHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(bold.isBold);
    ASSERT_TRUE([bold.familyName isEqualToString:@"Monospace"]);
    ASSERT_DOUBLE_EQ(bold.pointSize, 18, 0);
    ASSERT_TRUE(!plain.isBold);
    ASSERT_TRUE(same_pixels(string_image(bold),
                            string_image([NSFont monospacedSystemFontOfSize:18 weight:NSFontWeightBold])));

    NSFont *unbold = [manager convertFont:bold toNotHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(!unbold.isBold);
    ASSERT_TRUE([unbold.familyName isEqualToString:@"Monospace"]);
    ASSERT_DOUBLE_EQ(unbold.pointSize, 18, 0);
    ASSERT_TRUE(same_pixels(string_image(unbold), string_image(plain)));

    NSFont *system = [NSFont systemFontOfSize:17];
    NSFont *boldSystem = [manager convertFont:system toHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(boldSystem.isBold);
    ASSERT_TRUE([boldSystem.familyName isEqualToString:system.familyName]);
    ASSERT_DOUBLE_EQ(boldSystem.pointSize, 17, 0);
    ASSERT_TRUE(same_pixels(string_image(boldSystem), string_image([NSFont boldSystemFontOfSize:17])));
    NSFont *unboldSystem = [manager convertFont:boldSystem toNotHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(!unboldSystem.isBold);
    ASSERT_DOUBLE_EQ(unboldSystem.pointSize, 17, 0);
    ASSERT_TRUE(same_pixels(string_image(unboldSystem), string_image(system)));
}

/* --- Drawing into images on several threads at once --- */

/* The graphics context stack is that of the thread: what another thread has locked is not current here, and a context
   which a finished thread left behind (no unlockFocus) is released with it */
typedef struct {
    int sawForeignContext;
    int lostOwnContext;
    __weak NSGraphicsContext *left;
} LeftContext;

static void *leave_focus_locked(void *arg) {
    LeftContext *result = arg;
    @autoreleasepool {
        if ([NSGraphicsContext currentContext] != nil) result->sawForeignContext = 1;
        NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(8, 8)];
        [img lockFocus];
        result->left = [NSGraphicsContext currentContext];
        if (result->left == nil) result->lostOwnContext = 1;
    }
    return NULL;
}

static void test_graphics_context_is_per_thread(void) {
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(8, 8)];
    [img lockFocus];
    NSGraphicsContext *mine = [NSGraphicsContext currentContext];
    static LeftContext result;
    pthread_t thread;
    int started = pthread_create(&thread, NULL, leave_focus_locked, &result) == 0;
    if (started) pthread_join(thread, NULL);
    BOOL unchanged = [NSGraphicsContext currentContext] == mine;
    [[NSColor redColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 8, 8));
    [img unlockFocus];
    ASSERT_TRUE(started);
    ASSERT_EQ(result.sawForeignContext, 0);
    ASSERT_EQ(result.lostOwnContext, 0);
    ASSERT_TRUE(unchanged);
    ASSERT_TRUE([NSGraphicsContext currentContext] == nil);
    ASSERT_TRUE(result.left == nil);
    ASSERT_EQ(count_other_pixels(img, RED), 0);
}

#define GREEN 0xFF00FF00u

static int count_pixels_of(NSImage *image, uint32_t color, BOOL rightHalf) {
    cairo_surface_t *bitmap = image_bitmap(image);
    int count = 0, width = cairo_image_surface_get_width(bitmap), height = cairo_image_surface_get_height(bitmap);
    for (int y = 0; y < height; y++) {
        for (int x = rightHalf ? width / 2 : 0; x < (rightHalf ? width : width / 2); x++) {
            count += bitmap_pixel(bitmap, x, y) == color;
        }
    }
    return count;
}

/* One round of what a thread which makes pictures does; the number of wrong results */
static int draw_one_picture(size_t round, NSImage *source, NSImage *shared) {
    int bad = 0;
    @autoreleasepool {
        NSColor *color = (round & 1) ? [NSColor greenColor] : [NSColor blueColor];
        uint32_t expected = (round & 1) ? GREEN : 0xFF0000FFu;

        /* shapes and another image: red on the left, the colour of this round on the right */
        NSImage *picture = [[NSImage alloc] initWithSize:NSMakeSize(24, 24)];
        [picture lockFocus];
        NSGraphicsContext *context = [NSGraphicsContext currentContext];
        [color setFill];
        NSRectFill(NSMakeRect(0, 0, 24, 24));
        [NSGraphicsContext saveGraphicsState];
        [[NSColor redColor] setFill];
        [NSGraphicsContext restoreGraphicsState];
        NSBezierPath *path = [NSBezierPath bezierPathWithRect:NSMakeRect(12, 0, 12, 24)];
        [path fill]; /* the colour again, the state was restored */
        [source drawAtPoint:NSZeroPoint fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
        bad += context == nil || [NSGraphicsContext currentContext] != context;
        [picture unlockFocus];
        int half = image_pixel_width(picture) / 2 * image_pixel_height(picture);
        bad += half <= 0 || count_pixels_of(picture, RED, NO) != half;
        bad += count_pixels_of(picture, expected, YES) != half;

        /* text, a shared template image drawn by a handler, and what stands for missing ones */
        NSImage *text = [[NSImage alloc] initWithSize:NSMakeSize(64, 24)];
        [text lockFocus];
        [[NSColor whiteColor] setFill];
        NSRectFill(NSMakeRect(0, 0, 64, 24));
        [@"Text" drawAtPoint:NSMakePoint(2, 2) withAttributes:@{
            NSFontAttributeName : [NSFont fontWithName:@"Sans" size:14],
            NSForegroundColorAttributeName : [NSColor blackColor],
        }];
        [text unlockFocus];
        bad += count_other_pixels(text, 0xFFFFFFFFu) == 0;

        NSImage *others = [[NSImage alloc] initWithSize:NSMakeSize(48, 48)];
        [others lockFocus];
        CGFloat side = 8 + (CGFloat)(round % 7); /* different bitmaps in the cache */
        [shared drawInRect:NSMakeRect(0, 0, side, side)];
        [[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:nil]
            drawInRect:NSMakeRect(16, 16, 16, 16)];
        [[NSImage imageNamed:NSImageNameRemoveTemplate] drawInRect:NSMakeRect(32, 32, 16, 16)];
        [[NSColor labelColor] setStroke];
        [NSBezierPath strokeLineFromPoint:NSMakePoint(0, 47) toPoint:NSMakePoint(48, 47)];
        [@"x" drawAtPoint:NSMakePoint(20, 2) withAttributes:nil];
        others.template = YES;
        [others unlockFocus];
        bad += count_other_pixels(others, 0) == 0;
    }
    return bad;
}

static void test_drawing_into_images_on_several_threads(void) {
    NSImage *source = [[NSImage alloc] initWithSize:NSMakeSize(12, 24)];
    [source lockFocus];
    [[NSColor redColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 12, 24));
    [source unlockFocus];
    NSImage *shared = [NSImage imageWithSize:NSMakeSize(16, 16)
                                     flipped:NO
                              drawingHandler:^BOOL(NSRect rect) {
        [[NSColor labelColor] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:rect] fill];
        return YES;
    }];
    shared.template = YES;

    /* a slow machine draws fewer pictures instead of reaching the time limit: Windows in emulation draws 12 a second */
    CFTimeInterval end = CACurrentMediaTime() + 10;
    __block int bad = 0;
    dispatch_group_t group = dispatch_group_create();
    for (int worker = 0; worker < 6; worker++) {
        dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{
            for (size_t round = 0; round < 300 && CACurrentMediaTime() < end; round++) {
                __sync_add_and_fetch(&bad, draw_one_picture(round + (size_t)worker, source, shared));
            }
        });
    }
    /* the main thread draws at the same time */
    size_t round = 0;
    int mainBad = 0;
    do {
        mainBad += draw_one_picture(round++, source, shared);
    } while (dispatch_group_wait(group, DISPATCH_TIME_NOW) != 0);
    ASSERT_EQ(mainBad, 0);
    ASSERT_EQ(bad, 0);
}

/* What is drawn into the copy of an image, or added to the copy of a path, is not in the original */
static void test_copies_of_images_and_paths(void) {
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(8, 8)];
    [image lockFocus];
    [NSColor.redColor setFill];
    [NSBezierPath fillRect:NSMakeRect(0, 0, 8, 8)];
    [image unlockFocus];
    NSImage *copy = [image copy];
    ASSERT_TRUE(copy != image);
    ASSERT_TRUE(copy.size.width == 8 && copy.size.height == 8);
    ASSERT_EQ(image_pixel_width(copy), image_pixel_width(image));
    ASSERT_EQ(count_other_pixels(copy, RED), 0);
    [copy lockFocus];
    [NSColor.blueColor setFill];
    [NSBezierPath fillRect:NSMakeRect(0, 0, 8, 8)];
    [copy unlockFocus];
    copy.template = YES;
    copy.size = NSMakeSize(4, 4);
    ASSERT_EQ(count_other_pixels(image, RED), 0);
    ASSERT_TRUE(!image.isTemplate && image.size.width == 8);

    NSImage *drawn = [NSImage imageWithSize:NSMakeSize(6, 6) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.redColor setFill];
        [NSBezierPath fillRect:rect];
        return YES;
    }];
    NSImage *drawnCopy = [drawn copy];
    ASSERT_TRUE(drawnCopy != drawn);
    ASSERT_TRUE(image_pixel_width(drawnCopy) > 0);
    ASSERT_EQ(count_other_pixels(drawnCopy, RED), 0);

    NSBezierPath *path = [NSBezierPath bezierPathWithRect:NSMakeRect(0, 0, 4, 8)];
    path.lineWidth = 3;
    NSBezierPath *longer = [path copy];
    ASSERT_TRUE(longer != path && longer.lineWidth == 3);
    longer.lineWidth = 5;
    [longer appendBezierPathWithRect:NSMakeRect(4, 0, 4, 8)];
    ASSERT_TRUE(path.lineWidth == 3);
    int other[2];
    for (int i = 0; i < 2; i++) {
        NSImage *target = [[NSImage alloc] initWithSize:NSMakeSize(8, 8)];
        [target lockFocus];
        [NSColor.redColor setFill];
        [i == 0 ? path : longer fill];
        [target unlockFocus];
        other[i] = count_other_pixels(target, RED);
    }
    ASSERT_EQ(other[0], image_pixel_width(image) * image_pixel_height(image) / 2);
    ASSERT_EQ(other[1], 0);

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:3 pixelsHigh:2
                                                                 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                                                                      isPlanar:NO colorSpaceName:@"NSDeviceRGBColorSpace"
                                                                   bytesPerRow:16 bitsPerPixel:32];
    rep.bitmapData[31] = 77;
    NSBitmapImageRep *repCopy = [rep copy];
    ASSERT_TRUE(repCopy.bitmapData != rep.bitmapData);
    ASSERT_EQ(repCopy.pixelsWide, 3);
    ASSERT_EQ(repCopy.pixelsHigh, 2);
    ASSERT_EQ(repCopy.bitmapData[31], 77);
}

/* --- The icons of the program (tests/data/icons) --- */

extern CGImageRef _CRImageCopySurface(NSImage *image, int pixelWidth, int pixelHeight, NSColor *tint);

/* Is each of the three channels of the pixel as in the other one, or nearly? */
static BOOL same_colour(uint32_t a, uint32_t b, int tolerance) {
    for (int shift = 0; shift < 24; shift += 8) {
        if (abs((int)(a >> shift & 0xff) - (int)(b >> shift & 0xff)) > tolerance) return NO;
    }
    return YES;
}

static uint32_t colour_pixel(NSColor *color) {
    CGFloat r = 0, g = 0, b = 0;
    [color getRed:&r green:&g blue:&b alpha:NULL];
    return 0xFF000000u | (uint32_t)lround(r * 255) << 16 | (uint32_t)lround(g * 255) << 8 | (uint32_t)lround(b * 255);
}

/* Compares the folder with the shades of grey it is made of: middle grey is the accent colour, the paper stays nearly
   white, the shadow keeps its alpha. Returns how many pixels of middle grey were right, -1 when any pixel was wrong. */
static int check_folder(NSImage *folder, NSImage *grey) {
    cairo_surface_t *made = (cairo_surface_t *)_CRImageCopySurface(folder, 112, 112, nil);
    cairo_surface_t *shades = (cairo_surface_t *)_CRImageCopySurface(grey, 112, 112, nil);
    uint32_t accent = colour_pixel([NSColor controlAccentColor]);
    int middle = 0, white = 0, wrong = 0;
    for (int y = 0; y < 112; y++) {
        for (int x = 0; x < 112; x++) {
            uint32_t from = bitmap_pixel(shades, x, y), to = bitmap_pixel(made, x, y);
            if (from >> 24 != to >> 24) wrong++;
            if (from >> 24 != 255) continue;
            if (abs((int)(from & 0xff) - 0x80) <= 2) {
                if (same_colour(to, accent, 5)) middle++;
                else wrong++;
            } else if ((from & 0xff) >= 0xf8) {
                if (same_colour(to, 0xFFFFFFFFu, 16)) white++;
                else wrong++;
            }
        }
    }
    CGImageRelease((CGImageRef)made);
    CGImageRelease((CGImageRef)shades);
    return wrong || !white ? -1 : middle;
}

static void test_folder_icon_has_the_accent_colour(void) {
    [NSBundle addResourceDirectory:@"tests/data/icons"];
    NSImage *grey = [NSImage imageNamed:@"crFolder"];
    ASSERT_TRUE(grey != nil && !grey.template);
    NSImage *folder = [[NSWorkspace sharedWorkspace] iconForFileType:NSFileTypeForHFSTypeCode('fldr')];
    ASSERT_DOUBLE_EQ(folder.size.width, 28, 0);
    ASSERT_DOUBLE_EQ(folder.size.height, 28, 0);
    ASSERT_TRUE(check_folder(folder, grey) > 0);

    /* another accent colour: the same image is drawn anew */
    CRTheme *theme = (CRTheme *)_crb_theme();
    CRThemeRGB before = theme->accentBackground;
    theme->accentBackground = (CRThemeRGB){ 0.8, 0.3, 0.1 };
    _CRColorsRefresh();
    _CRRetintTemplateImages();
    int changed = check_folder(folder, grey);
    BOOL accent = same_colour(colour_pixel([NSColor controlAccentColor]), 0xFFCC4D1Au, 1);
    theme->accentBackground = before;
    _CRColorsRefresh();
    _CRRetintTemplateImages();
    ASSERT_TRUE(accent);
    ASSERT_TRUE(changed > 0);
    ASSERT_TRUE(check_folder(folder, grey) > 0);
}

/* Whatever the program does not have is the same face: an outline with two crosses and a mouth, tinted as a template */
static void test_missing_icons_are_one_placeholder(void) {
    NSArray<NSImage *> *missing = @[
        [NSImage imageNamed:@"zzThereIsNoSuchIcon"],
        [NSImage imageNamed:NSImageNameAddTemplate],
        [NSImage imageNamed:NSImageNameCaution],
        [NSImage imageNamed:NSImageNameStatusAvailable],
        [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:nil],
        [NSImage imageWithSystemSymbolName:@"zz.no.such.symbol" accessibilityDescription:nil],
        [[NSWorkspace sharedWorkspace] iconForFileType:@"txt"],
    ];
    ASSERT_EQ((int)missing.count, 7);
    ASSERT_TRUE([NSImage imageNamed:@""] == nil);
    ASSERT_TRUE([NSImage imageWithSystemSymbolName:@"" accessibilityDescription:nil] == nil);
    for (int scale = 1; scale <= 4; scale *= 4) {
        cairo_surface_t *first = (cairo_surface_t *)_CRImageCopySurface(missing[0], 16 * scale, 16 * scale,
                                                                       [NSColor redColor]);
        for (NSImage *image in missing) {
            ASSERT_TRUE(image.template);
            ASSERT_DOUBLE_EQ(image.size.width, 16, 0);
            ASSERT_DOUBLE_EQ(image.size.height, 16, 0);
            cairo_surface_t *other = (cairo_surface_t *)_CRImageCopySurface(image, 16 * scale, 16 * scale,
                                                                           [NSColor redColor]);
            int different = 0;
            for (int y = 0; y < 16 * scale; y++) {
                for (int x = 0; x < 16 * scale; x++) {
                    different += bitmap_pixel(first, x, y) != bitmap_pixel(other, x, y);
                }
            }
            CGImageRelease((CGImageRef)other);
            ASSERT_EQ(different, 0);
        }
        if (scale == 4) {
            /* the points in the middle of the eyes, the mouth and the outline, and between them; the eyes are above */
            static const struct { double x, y; BOOL inked; } points[] = {
                { 5.5, 6, YES }, { 10.5, 6, YES }, { 8, 10.75, YES }, { 8, 1.5, YES }, { 1.5, 8, YES },
                { 8, 6, NO }, { 5.5, 10.75, NO }, { 10.5, 10.75, NO }, { 0.4, 0.4, NO },
            };
            for (size_t i = 0; i < sizeof(points) / sizeof(*points); i++) {
                uint32_t p = bitmap_pixel(first, (int)(points[i].x * scale), (int)(points[i].y * scale));
                ASSERT_EQ(p, points[i].inked ? RED : 0u);
            }
        }
        CGImageRelease((CGImageRef)first);
    }
}

/* An icon which is drawn in a control: in the colour, with its alpha, and only in its square */
static void test_drawn_icon_has_its_colour_and_place(void) {
    [NSBundle addResourceDirectory:@"tests/data/icons"];
    for (int scale = 1; scale <= 2; scale++) {
        int side = 40 * scale;
        CGContextRef c = CGBitmapContextCreateARGB32((size_t)side, (size_t)side);
        CGContextScaleCTM(c, scale, scale);
        _CRDrawIcon(c, CR_ICON_CLEAR, CGPointMake(20, 20), CR_SEARCH_CLEAR_SIZE,
                    [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:0.5]);
        CGImageRef image = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        cairo_surface_t *bitmap = (cairo_surface_t *)image;
        cairo_surface_flush(bitmap);
        int outside = 0, full = 0, other = 0;
        for (int y = 0; y < side; y++) {
            for (int x = 0; x < side; x++) {
                uint32_t p = bitmap_pixel(bitmap, x, y);
                double dx = fabs((x + 0.5) / scale - 20), dy = fabs((y + 0.5) / scale - 20);
                if (p && (dx > 7.5 || dy > 7.5)) outside++;
                if (p & 0xffff) other++;
                if (abs((int)(p >> 24) - 128) <= 1) full++;
            }
        }
        /* the cross is cut out of the disc: nothing in the middle */
        uint32_t middle = bitmap_pixel(bitmap, side / 2, side / 2);
        CGImageRelease(image);
        ASSERT_EQ(outside, 0);
        ASSERT_EQ(other, 0);
        ASSERT_TRUE(full > 50 * scale * scale);
        ASSERT_TRUE(middle >> 24 < 64);
    }
}

void run_image_drawing_tests(void) {
    RUN_TEST(test_winding_rule_of_a_path);
    RUN_TEST(test_copies_of_images_and_paths);
    RUN_TEST(test_drawing_into_images_on_several_threads);
    RUN_TEST(test_graphics_context_is_per_thread);
    RUN_TEST(test_text_layer_font_name);
    RUN_TEST(test_text_layer_nsfont);
    RUN_TEST(test_text_layer_defaults_and_attributes);
    RUN_TEST(test_text_layer_alignment);
    RUN_TEST(test_text_layer_keeps_its_font);
    RUN_TEST(test_font_manager_keeps_family_and_size);
    RUN_TEST(test_template_images_are_freed);
    RUN_TEST(test_drawing_handler_image_fill_covers_the_rect);
    RUN_TEST(test_drawing_handler_image_orientation);
    RUN_TEST(test_lock_focus_image_fill_covers_the_rect);
    RUN_TEST(test_gradient_middle_stops);
    RUN_TEST(test_gradient_angle_geometry);
    RUN_TEST(test_gradient_stops);
    RUN_TEST(test_gradient_stops_outside_and_unsorted);
    RUN_TEST(test_gradient_in_a_path);
    RUN_TEST(test_gradient_between_points);
    RUN_TEST(test_gradient_between_circles);
    RUN_TEST(test_gradient_around_a_relative_centre);
    RUN_TEST(test_cg_gradient_inner_stops_without_options);
    RUN_TEST(test_context_alpha_colours);
    RUN_TEST(test_context_alpha_state);
    RUN_TEST(test_context_alpha_images_and_gradients);
    RUN_TEST(test_context_alpha_nsimage);
    RUN_TEST(test_context_alpha_text);
    RUN_TEST(test_context_alpha_shadow);
    RUN_TEST(test_layer_opacity_fades_sublayers_as_one_picture);
    RUN_TEST(test_layer_opacity_fades_what_the_view_draws);
    RUN_TEST(test_layer_order_of_what_the_view_draws);
    RUN_TEST(test_layer_opacity_under_a_clip);
    RUN_TEST(test_pattern_colour_in_a_view);
    RUN_TEST(test_pattern_colour_in_the_graphics_state);
    RUN_TEST(test_pattern_colour_of_layers);
    RUN_TEST(test_layers_are_upright_in_a_view_which_is_not_flipped);
    RUN_TEST(test_scale_of_zero_ends_with_the_state);
    RUN_TEST(test_text_and_images_through_a_mask);
    RUN_TEST(test_line_widths_of_a_drawing_context);
    RUN_TEST(test_text_and_images_turn_with_the_transform);
    RUN_TEST(test_image_source_rectangles);
    RUN_TEST(test_images_in_flipped_contexts);
    RUN_TEST(test_image_operations);
    RUN_TEST(test_image_copy_fraction_edges_and_mask);
    RUN_TEST(test_folder_icon_has_the_accent_colour);
    RUN_TEST(test_missing_icons_are_one_placeholder);
    RUN_TEST(test_drawn_icon_has_its_colour_and_place);
}
