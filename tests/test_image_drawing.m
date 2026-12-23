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
#import "test_harness.h"
#include <cairo.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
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

/* (NSImage.m, _CRImageCache.m) */
extern void _CRImageTint(CGImageRef image, NSColor *color);
extern void _CRRetintTemplateImages(void);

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
    for (int y = 0; y < 40; y++) {
        for (int x = 0; x < 40; x++) {
            int a = (int)(image_pixel(image, x, y) >> 24);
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
        for (int y = 0; y < 40; y++) {
            for (int x = 0; x < 40; x++) {
                if (!image_pixel(image, x, y)) continue;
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
                for (int y = 0; y < 60; y++) {
                    for (int x = 0; x < 60; x++) {
                        if ((image_pixel(image, x, y) >> 24) < 100) continue;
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
                        double alpha = image_pixel(image, x, y) >> 24;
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
        [layer_text drawInRect:bounds withAttributes:@{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: [NSColor redColor] }];
        return YES;
    }];
}

static int same_pixels(NSImage *a, NSImage *b) {
    int drawn = 0;
    for (int y = 0; y < image_pixel_height(a); y++) {
        for (int x = 0; x < image_pixel_width(a); x++) {
            if (image_pixel(a, x, y) != image_pixel(b, x, y)) return 0;
            drawn |= image_pixel(a, x, y) != 0;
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
    ASSERT_TRUE(same_pixels(text_layer_image(nil, 18), string_image([NSFont systemFontOfSize:18])));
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
    int count = 0, width = image_pixel_width(image);
    for (int y = 0; y < image_pixel_height(image); y++) {
        for (int x = rightHalf ? width / 2 : 0; x < (rightHalf ? width : width / 2); x++) {
            count += image_pixel(image, x, y) == color;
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

        /* text, a shared template image drawn by a handler, a built-in one and a named one */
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

    __block int bad = 0;
    dispatch_group_t group = dispatch_group_create();
    for (int worker = 0; worker < 6; worker++) {
        dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{
            for (size_t round = 0; round < 300; round++) {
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

void run_image_drawing_tests(void) {
    RUN_TEST(test_copies_of_images_and_paths);
    RUN_TEST(test_drawing_into_images_on_several_threads);
    RUN_TEST(test_graphics_context_is_per_thread);
    RUN_TEST(test_text_layer_font_name);
    RUN_TEST(test_text_layer_nsfont);
    RUN_TEST(test_text_layer_keeps_its_font);
    RUN_TEST(test_font_manager_keeps_family_and_size);
    RUN_TEST(test_template_images_are_freed);
    RUN_TEST(test_drawing_handler_image_fill_covers_the_rect);
    RUN_TEST(test_drawing_handler_image_orientation);
    RUN_TEST(test_lock_focus_image_fill_covers_the_rect);
    RUN_TEST(test_gradient_middle_stops);
    RUN_TEST(test_gradient_angle_geometry);
    RUN_TEST(test_gradient_stops);
    RUN_TEST(test_cg_gradient_inner_stops_without_options);
    RUN_TEST(test_context_alpha_colours);
    RUN_TEST(test_context_alpha_state);
    RUN_TEST(test_context_alpha_images_and_gradients);
    RUN_TEST(test_context_alpha_nsimage);
    RUN_TEST(test_context_alpha_text);
    RUN_TEST(test_context_alpha_shadow);
    RUN_TEST(test_scale_of_zero_ends_with_the_state);
    RUN_TEST(test_text_and_images_through_a_mask);
    RUN_TEST(test_line_widths_of_a_drawing_context);
    RUN_TEST(test_text_and_images_turn_with_the_transform);
}
