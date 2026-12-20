/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The Windows backend of drawing, text, images and the theme (ApeKitten/AppKit/win32), and the shared drawing classes
 * on it: pixels of bitmap contexts, no window. The checks look at pixels away from edges, so that they do not depend
 * on antialiasing, not at where dashes start, and not at the ellipsis of trimmed text or the shaping of right to left
 * scripts (Wine's GDI+ lacks those).
 *
 * CR_TEST_PNG (a file name): a sheet of what the backend draws is written there.
 */
#ifdef _WIN32

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <zlib.h>
#import "../ApeKitten/AppKit/_CRDrawing.h"
#import "../ApeKitten/AppKit/backend/_crb_drawing.h"
#import "../ApeKitten/AppKit/backend/_crb_image.h"
#import "../ApeKitten/AppKit/backend/_crb_text.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "test_harness.h"
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define WHITE 0xFFFFFFFFu
#define BLACK 0xFF000000u
#define RED 0xFFFF0000u
#define GREEN 0xFF00FF00u
#define BLUE 0xFF0000FFu

/* --- helpers --- */

static uint32_t image_px(CGImageRef image, int x, int y) {
    unsigned char *pixels = NULL;
    size_t stride = 0;
    if (x < 0 || y < 0 || x >= (int)CGImageGetWidth(image) || y >= (int)CGImageGetHeight(image)) return 0;
    if (!_crb_image_lock_pixels(image, &pixels, &stride)) return 0;
    return ((const uint32_t *)(pixels + (size_t)y * stride))[x];
}

static uint32_t px(CGContextRef c, int x, int y) {
    CGImageRef image = CGBitmapContextCreateImage(c);
    uint32_t p = image_px(image, x, y);
    CGImageRelease(image);
    return p;
}

static int near_px(uint32_t p, uint32_t q, int tolerance) {
    for (int shift = 0; shift < 32; shift += 8) {
        if (abs((int)((p >> shift) & 255) - (int)((q >> shift) & 255)) > tolerance) return 0;
    }
    return 1;
}

#define ASSERT_PIXEL(c, x, y, colour, tolerance) do { \
    uint32_t _p = px((c), (x), (y)); \
    if (!near_px(_p, (colour), (tolerance))) { \
        fprintf(stderr, "  FAIL %s:%d: pixel (%d, %d) is %08x, expected %08x\n", __FILE__, __LINE__, (int)(x), \
                (int)(y), (unsigned)_p, (unsigned)(colour)); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

typedef struct {
    int count, x0, x1, y0, y1;
    uint32_t strongest; /* the pixel with the highest alpha */
} Ink;

/* The pixels which are not `background` */
static Ink ink(CGContextRef c, uint32_t background) {
    CGImageRef image = CGBitmapContextCreateImage(c);
    int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    Ink k = { 0, w, -1, h, -1, 0 };
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            uint32_t p = image_px(image, x, y);
            if (p == background) continue;
            k.count++;
            if (x < k.x0) k.x0 = x;
            if (x > k.x1) k.x1 = x;
            if (y < k.y0) k.y0 = y;
            if (y > k.y1) k.y1 = y;
            if ((p >> 24) >= (k.strongest >> 24)) k.strongest = p;
        }
    }
    CGImageRelease(image);
    return k;
}

static void fill_colour(CGContextRef c, CGFloat r, CGFloat g, CGFloat b, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGContextSetRGBFillColor(c, r, g, b, 1.0);
    CGContextFillRect(c, CGRectMake(x, y, w, h));
}

static CGContextRef white_context(int w, int h) {
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)w, (size_t)h);
    fill_colour(c, 1, 1, 1, 0, 0, w, h);
    return c;
}

/* --- PNG, for the decoding test and the sheet --- */

/* Writes a chunk at `out` and returns the end of it */
static unsigned char *png_chunk(unsigned char *out, const char *type, const unsigned char *data, size_t length) {
    unsigned char header[8] = { (unsigned char)(length >> 24), (unsigned char)(length >> 16),
                                (unsigned char)(length >> 8), (unsigned char)length, (unsigned char)type[0],
                                (unsigned char)type[1], (unsigned char)type[2], (unsigned char)type[3] };
    memcpy(out, header, 8);
    out += 8;
    if (length) memcpy(out, data, length);
    out += length;
    uLong crc = crc32(crc32(0, NULL, 0), header + 4, 4);
    if (length) crc = crc32(crc, data, (uInt)length);
    unsigned char tail[4] = { (unsigned char)(crc >> 24), (unsigned char)(crc >> 16), (unsigned char)(crc >> 8),
                              (unsigned char)crc };
    memcpy(out, tail, 4);
    return out + 4;
}

/* RGBA, 8 bits, not premultiplied */
static NSData *png_data(CGImageRef image) {
    int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    size_t row = (size_t)w * 4 + 1;
    unsigned char *raw = calloc((size_t)h, row);
    for (int y = 0; y < h; y++) {
        unsigned char *out = raw + (size_t)y * row + 1; /* the first byte of a row: no filter */
        for (int x = 0; x < w; x++) {
            uint32_t p = image_px(image, x, y);
            unsigned a = p >> 24;
            for (int i = 0; i < 3; i++) {
                unsigned v = (p >> (16 - 8 * i)) & 255;
                out[x * 4 + i] = (unsigned char)(a ? (v * 255 + a / 2) / a : 0);
            }
            out[x * 4 + 3] = (unsigned char)a;
        }
    }
    uLongf packed = compressBound((uLong)(row * h));
    unsigned char *z = malloc(packed);
    compress2(z, &packed, raw, (uLong)(row * h), 6);
    unsigned char *file = malloc(packed + 64);
    memcpy(file, "\x89PNG\r\n\x1a\n", 8);
    unsigned char ihdr[13] = { 0, 0, (unsigned char)(w >> 8), (unsigned char)w, 0, 0, (unsigned char)(h >> 8),
                               (unsigned char)h, 8, 6, 0, 0, 0 };
    unsigned char *end = png_chunk(file + 8, "IHDR", ihdr, 13);
    end = png_chunk(end, "IDAT", z, packed);
    end = png_chunk(end, "IEND", NULL, 0);
    NSData *out = [NSData dataWithBytes:file length:(NSUInteger)(end - file)];
    free(file);
    free(z);
    free(raw);
    return out;
}

/* --- CoreGraphics --- */

static void test_cg_bitmap_context_and_image(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(20, 10);
    ASSERT_TRUE(c != NULL);
    ASSERT_PIXEL(c, 0, 0, 0, 0);
    CGContextSetRGBFillColor(c, 1, 0, 0, 0.5);
    CGContextFillRect(c, CGRectMake(2, 2, 6, 4));
    ASSERT_PIXEL(c, 2, 2, 0x80800000u, 2); /* premultiplied */
    ASSERT_PIXEL(c, 7, 5, 0x80800000u, 2);
    ASSERT_PIXEL(c, 8, 2, 0, 0);
    ASSERT_PIXEL(c, 1, 2, 0, 0);
    CGImageRef image = CGBitmapContextCreateImage(c);
    ASSERT_EQ(CGImageGetWidth(image), 20);
    ASSERT_EQ(CGImageGetHeight(image), 10);
    CGContextRelease(c);
    ASSERT_TRUE(near_px(image_px(image, 3, 3), 0x80800000u, 2)); /* the pixels outlive the context */
    CGImageRelease(image);
    ASSERT_TRUE(CGBitmapContextCreateARGB32(0, 5) == NULL);
}

static void test_cg_state_colours_and_alpha(void) {
    CGContextRef c = white_context(60, 20);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextSetRGBStrokeColor(c, 0, 0, 1, 1);
    CGContextSaveGState(c);
    CGContextSetRGBFillColor(c, 0, 1, 0, 1);
    CGContextSetAlpha(c, 0.5);
    CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
    CGContextRestoreGState(c);
    CGContextFillRect(c, CGRectMake(10, 0, 10, 10));
    CGContextSetLineWidth(c, 4);
    CGContextStrokeRect(c, CGRectMake(24, 4, 12, 12));
    ASSERT_PIXEL(c, 5, 5, 0xFF7FFF7Fu, 3);
    ASSERT_PIXEL(c, 15, 5, RED, 0);
    ASSERT_PIXEL(c, 30, 4, BLUE, 0);
    ASSERT_PIXEL(c, 30, 10, WHITE, 0);
    CGContextRelease(c);
}

static void test_cg_transforms_and_flippedness(void) {
    CGContextRef c = white_context(100, 100);
    ASSERT_TRUE(CGContextIsFlipped(c));
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, 100);
    CGContextScaleCTM(c, 1, -1);
    ASSERT_TRUE(!CGContextIsFlipped(c));
    fill_colour(c, 0, 0, 0, 10, 10, 30, 20);
    CGContextRestoreGState(c);
    ASSERT_TRUE(CGContextIsFlipped(c));
    CGContextTranslateCTM(c, 50, 0);
    CGContextScaleCTM(c, 2, 2);
    ASSERT_DOUBLE_EQ(_crb_context_pixel_scale(c), 2.0, 1e-9);
    fill_colour(c, 1, 0, 0, 5, 5, 10, 10);
    ASSERT_PIXEL(c, 20, 80, BLACK, 0);
    ASSERT_PIXEL(c, 20, 20, WHITE, 0);
    ASSERT_PIXEL(c, 61, 11, RED, 0);
    ASSERT_PIXEL(c, 79, 29, RED, 0);
    ASSERT_PIXEL(c, 81, 11, WHITE, 0);
    CGContextRelease(c);
}

static void test_cg_paths_curves_arcs(void) {
    CGContextRef c = white_context(200, 100);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    for (int even_odd = 0; even_odd < 2; even_odd++) {
        CGContextAddRect(c, CGRectMake(5 + even_odd * 50, 5, 40, 40));
        CGContextAddRect(c, CGRectMake(15 + even_odd * 50, 15, 20, 20));
        CGContextDrawPath(c, even_odd ? kCGPathEOFill : kCGPathFill);
    }
    ASSERT_PIXEL(c, 25, 25, RED, 0);
    ASSERT_PIXEL(c, 75, 25, WHITE, 0);
    ASSERT_PIXEL(c, 60, 8, RED, 0);
    /* a quarter from +x towards +y with a line from the centre */
    CGContextMoveToPoint(c, 150, 50);
    CGContextAddArc(c, 150, 50, 40, 0, M_PI / 2, 0);
    CGContextClosePath(c);
    CGContextFillPath(c);
    ASSERT_PIXEL(c, 165, 65, RED, 0);
    ASSERT_PIXEL(c, 135, 65, WHITE, 0);
    ASSERT_PIXEL(c, 165, 35, WHITE, 0);
    /* the other way round the same ends: three quarters */
    CGContextRelease(c);
    c = white_context(100, 100);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextMoveToPoint(c, 50, 50);
    CGContextAddArc(c, 50, 50, 40, 0, M_PI / 2, 1);
    CGContextFillPath(c);
    ASSERT_PIXEL(c, 65, 65, WHITE, 0);
    ASSERT_PIXEL(c, 35, 65, RED, 0);
    ASSERT_PIXEL(c, 65, 35, RED, 0);
    /* a curve, and the path is gone after painting */
    CGContextSetRGBFillColor(c, 0, 0, 1, 1);
    CGContextMoveToPoint(c, 0, 0);
    CGContextAddCurveToPoint(c, 0, 20, 40, 20, 40, 0);
    CGContextFillPath(c);
    ASSERT_PIXEL(c, 20, 7, BLUE, 0);
    ASSERT_PIXEL(c, 20, 18, WHITE, 0);
    CGContextSetRGBFillColor(c, 0, 1, 0, 1);
    CGContextFillPath(c);
    ASSERT_PIXEL(c, 20, 7, BLUE, 0);
    CGContextRelease(c);
}

static void test_cg_strokes_caps_joins_dashes(void) {
    CGContextRef c = white_context(200, 140);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    CGContextSetLineWidth(c, 10);
    for (int cap = 0; cap < 3; cap++) {
        CGContextSetLineCap(c, (CGLineCap)cap);
        CGContextMoveToPoint(c, 30, 10 + cap * 20);
        CGContextAddLineToPoint(c, 100, 10 + cap * 20);
        CGContextStrokePath(c);
    }
    ASSERT_PIXEL(c, 26, 10, WHITE, 0);  /* butt */
    ASSERT_PIXEL(c, 27, 30, BLACK, 0);  /* round: beyond the end at the middle, */
    ASSERT_PIXEL(c, 25, 25, WHITE, 0);  /* not at the corner */
    ASSERT_PIXEL(c, 26, 46, BLACK, 0);  /* square */
    CGContextSetLineCap(c, kCGLineCapButt);
    CGContextSetLineWidth(c, 4);
    const CGFloat dash[2] = { 20, 10 };
    CGContextSetLineDash(c, 0, dash, 2);
    CGContextMoveToPoint(c, 0, 70);
    CGContextAddLineToPoint(c, 200, 70);
    CGContextStrokePath(c);
    ASSERT_PIXEL(c, 10, 70, BLACK, 0);
    ASSERT_PIXEL(c, 25, 70, WHITE, 0);
    ASSERT_PIXEL(c, 40, 70, BLACK, 0);
    CGContextSetLineDash(c, 0, NULL, 0);
    CGContextSetLineWidth(c, 16);
    for (int join = 0; join < 3; join++) {
        CGContextSetLineJoin(c, (CGLineJoin)join);
        CGContextStrokeRect(c, CGRectMake(20 + join * 60, 95, 30, 30));
    }
    ASSERT_PIXEL(c, 13, 88, BLACK, 0);  /* miter */
    ASSERT_PIXEL(c, 73, 88, WHITE, 0);  /* round */
    ASSERT_PIXEL(c, 133, 88, WHITE, 0); /* bevel */
    ASSERT_PIXEL(c, 135, 110, BLACK, 0);
    CGContextRelease(c);
    /* the pen is scaled with the transform it has when the path is stroked */
    c = white_context(100, 100);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    CGContextScaleCTM(c, 4, 1);
    CGContextSetLineWidth(c, 4);
    CGContextMoveToPoint(c, 10, 0);
    CGContextAddLineToPoint(c, 10, 100);
    CGContextStrokePath(c);
    ASSERT_PIXEL(c, 34, 50, BLACK, 0);
    ASSERT_PIXEL(c, 46, 50, BLACK, 0);
    ASSERT_PIXEL(c, 30, 50, WHITE, 0);
    CGContextRelease(c);
}

static void test_cg_clipping(void) {
    CGContextRef c = white_context(100, 100);
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(10, 10, 40, 40));
    CGContextAddRect(c, CGRectMake(30, 30, 60, 60));
    CGContextClip(c);
    fill_colour(c, 1, 0, 0, 0, 0, 100, 100);
    CGContextRestoreGState(c);
    ASSERT_PIXEL(c, 40, 40, RED, 0);
    ASSERT_PIXEL(c, 20, 20, WHITE, 0);
    ASSERT_PIXEL(c, 70, 70, WHITE, 0);
    CGContextSaveGState(c);
    CGContextAddRect(c, CGRectMake(60, 0, 40, 40));
    CGContextAddRect(c, CGRectMake(70, 10, 20, 20));
    CGContextEOClip(c);
    fill_colour(c, 0, 1, 0, 0, 0, 100, 100);
    CGContextRestoreGState(c);
    ASSERT_PIXEL(c, 65, 5, GREEN, 0);
    ASSERT_PIXEL(c, 80, 20, WHITE, 0);
    /* an empty path clips everything away */
    CGContextSaveGState(c);
    CGContextBeginPath(c);
    CGContextClip(c);
    fill_colour(c, 0, 0, 0, 0, 0, 100, 100);
    CGContextRestoreGState(c);
    ASSERT_PIXEL(c, 40, 40, RED, 0);
    ASSERT_PIXEL(c, 5, 95, WHITE, 0);
    CGContextRelease(c);
}

static void test_cg_clip_to_mask(void) {
    /* opaque in the first row of pixels only */
    CGContextRef m = CGBitmapContextCreateARGB32(2, 2);
    fill_colour(m, 0, 0, 0, 0, 0, 2, 1);
    CGImageRef mask = CGBitmapContextCreateImage(m);
    CGContextRelease(m);
    CGContextRef c = white_context(100, 100);
    CGContextSaveGState(c);
    CGContextClipToMask(c, CGRectMake(10, 10, 40, 40), mask);
    fill_colour(c, 1, 0, 0, 0, 0, 100, 100);
    CGContextRestoreGState(c);
    fill_colour(c, 0, 0, 1, 80, 80, 10, 10);
    CGImageRelease(mask);
    /* as on Linux: the first row of the mask is at the far end of the rectangle */
    ASSERT_PIXEL(c, 30, 40, RED, 0);
    ASSERT_PIXEL(c, 30, 20, WHITE, 0);
    ASSERT_PIXEL(c, 5, 40, WHITE, 0);
    ASSERT_PIXEL(c, 85, 85, BLUE, 0);
    CGContextRelease(c);
}

static void test_cg_linear_gradient(void) {
    const CGFloat colours[8] = { 1, 0, 0, 1, 0, 0, 1, 1 };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColorComponents(space, colours, NULL, 2);
    CGColorSpaceRelease(space);
    ASSERT_TRUE(g != NULL);
    CGContextRef c = white_context(100, 40);
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(0, 0, 100, 20));
    CGContextDrawLinearGradient(c, g, CGPointMake(20, 0), CGPointMake(80, 0),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(c);
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(0, 20, 100, 20));
    CGContextDrawLinearGradient(c, g, CGPointMake(20, 0), CGPointMake(80, 0), (CGGradientDrawingOptions)0);
    CGContextRestoreGState(c);
    CGGradientRelease(g);
    ASSERT_PIXEL(c, 5, 10, RED, 0);
    ASSERT_PIXEL(c, 95, 10, BLUE, 0);
    ASSERT_PIXEL(c, 49, 10, 0xFF81007Eu, 4);
    ASSERT_PIXEL(c, 5, 30, WHITE, 0);
    ASSERT_PIXEL(c, 95, 30, WHITE, 0);
    ASSERT_PIXEL(c, 49, 30, 0xFF81007Eu, 4);
    CGContextRelease(c);
}

/* red at the top, blue at the bottom */
static CGImageRef two_colour_image(void) {
    CGContextRef s = CGBitmapContextCreateARGB32(10, 10);
    fill_colour(s, 1, 0, 0, 0, 0, 10, 5);
    fill_colour(s, 0, 0, 1, 0, 5, 10, 5);
    CGImageRef image = CGBitmapContextCreateImage(s);
    CGContextRelease(s);
    return image;
}

static void test_cg_draw_image(void) {
    CGImageRef image = two_colour_image();
    CGContextRef c = white_context(100, 40);
    CGContextDrawImage(c, CGRectMake(0, 0, 10, 10), image);
    CGContextDrawImage(c, CGRectMake(20, 0, 30, 30), image);
    _crb_draw_image(c, CGRectMake(60, 0, 10, 10), image, 0.5);
    /* upright in a space with y up as well */
    CGContextTranslateCTM(c, 0, 40);
    CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(80, 20, 10, 10), image);
    CGImageRelease(image);
    ASSERT_PIXEL(c, 0, 0, RED, 0);
    ASSERT_PIXEL(c, 9, 9, BLUE, 0);
    ASSERT_PIXEL(c, 10, 0, WHITE, 0);
    ASSERT_PIXEL(c, 35, 3, RED, 1);
    ASSERT_PIXEL(c, 35, 26, BLUE, 1);
    ASSERT_PIXEL(c, 21, 1, RED, 1); /* the edges do not fade */
    ASSERT_PIXEL(c, 65, 2, 0xFFFF7F7Fu, 3);
    ASSERT_PIXEL(c, 85, 12, RED, 0);
    ASSERT_PIXEL(c, 85, 18, BLUE, 0);
    CGContextRelease(c);
}

static void test_cg_blurred_shadow(void) {
    CGContextRef c = white_context(120, 100);
    CGContextTranslateCTM(c, 30, 30);
    const CGFloat black[4] = { 0, 0, 0, 1 };
    _crb_fill_blurred_rounded_rect(c, CGSizeMake(60, 40), 8, 6, black);
    ASSERT_PIXEL(c, 60, 50, BLACK, 12);
    uint32_t edge = px(c, 30, 50) & 255;
    ASSERT_TRUE(edge > 60 && edge < 200);
    ASSERT_PIXEL(c, 5, 50, WHITE, 0);
    CGContextRelease(c);
}

static void test_image_decode(void) {
    CGContextRef s = CGBitmapContextCreateARGB32(8, 4);
    CGContextSetRGBFillColor(s, 1, 0, 0, 0.5);
    CGContextFillRect(s, CGRectMake(0, 0, 4, 4));
    fill_colour(s, 0, 1, 0, 4, 2, 4, 2);
    CGImageRef source = CGBitmapContextCreateImage(s);
    CGContextRelease(s);
    NSData *data = png_data(source);
    CGImageRelease(source);
    CGImageRef image = _crb_image_decode(data.bytes, data.length);
    ASSERT_TRUE(image != NULL);
    ASSERT_EQ(CGImageGetWidth(image), 8);
    ASSERT_EQ(CGImageGetHeight(image), 4);
    ASSERT_TRUE(near_px(image_px(image, 1, 1), 0x80800000u, 2));
    ASSERT_TRUE(image_px(image, 6, 3) == GREEN);
    ASSERT_TRUE(image_px(image, 6, 0) == 0);
    CGImageRelease(image);
    ASSERT_TRUE(_crb_image_decode("not a picture", 13) == NULL);
}

/* --- Text --- */

static NSString *family(void) {
    return _crb_system_font_family();
}

static void test_text_measure(void) {
    CRTextLayoutRef a = _crb_text_create(NULL, @"Settings", family(), 13, NO, CRTextAlignmentLeft, 0);
    CRTextLayoutRef b = _crb_text_create(NULL, @"Settings Settings", family(), 13, NO, CRTextAlignmentLeft, 0);
    CRTextLayoutRef two = _crb_text_create(NULL, @"Settings\nSettings", family(), 13, NO, CRTextAlignmentLeft, 0);
    CRTextLayoutRef empty = _crb_text_create(NULL, @"", family(), 13, NO, CRTextAlignmentLeft, 0);
    NSSize sa = _crb_text_size(a), sb = _crb_text_size(b), st = _crb_text_size(two), se = _crb_text_size(empty);
    ASSERT_TRUE(sa.width > 30 && sa.width < 80 && sa.height >= 13 && sa.height <= 20);
    ASSERT_TRUE(sb.width > sa.width * 1.8);
    ASSERT_EQ(_crb_text_line_count(a), 1);
    ASSERT_EQ(_crb_text_line_count(two), 2);
    ASSERT_DOUBLE_EQ(st.height, 2 * sa.height, 1);
    ASSERT_DOUBLE_EQ(st.width, sa.width, 0);
    ASSERT_DOUBLE_EQ(se.width, 0, 0);
    ASSERT_DOUBLE_EQ(se.height, sa.height, 0);
    _crb_text_release(a);
    _crb_text_release(b);
    _crb_text_release(two);
    _crb_text_release(empty);
}

static void test_text_draw_colour_and_alpha(void) {
    CRTextLayoutRef t = _crb_text_create(NULL, @"HHHH", family(), 20, YES, CRTextAlignmentLeft, 0);
    NSSize size = _crb_text_size(t);
    CGContextRef c = CGBitmapContextCreateARGB32(100, 40);
    CGContextTranslateCTM(c, 10, 5);
    const CGFloat red[4] = { 1, 0, 0, 1 };
    _crb_text_draw(t, c, red);
    Ink k = ink(c, 0);
    ASSERT_TRUE(k.count > 40);
    ASSERT_TRUE(near_px(k.strongest, RED, 2));
    ASSERT_TRUE(k.x0 >= 8 && k.x1 <= 11 + size.width && k.y0 >= 4 && k.y1 <= 6 + size.height);
    CGContextRelease(c);
    c = white_context(100, 40);
    const CGFloat half[4] = { 0, 0, 0, 0.5 };
    _crb_text_draw(t, c, half);
    k = ink(c, WHITE);
    ASSERT_TRUE(k.count > 40);
    CGImageRef image = CGBitmapContextCreateImage(c);
    int darkest = 255;
    for (int y = 0; y < 40; y++) {
        for (int x = 0; x < 100; x++) {
            int v = (int)(image_px(image, x, y) & 255);
            if (v < darkest) darkest = v;
        }
    }
    CGImageRelease(image);
    ASSERT_TRUE(darkest >= 120 && darkest <= 140);
    CGContextRelease(c);
    _crb_text_release(t);
}

static void test_text_width_limit_and_alignment(void) {
    NSString *s = @"A rather long title which cannot fit in here";
    const CGFloat black[4] = { 0, 0, 0, 1 };
    CRTextLayoutRef cut = _crb_text_create(NULL, s, family(), 13, NO, CRTextAlignmentLeft, 90);
    ASSERT_TRUE(_crb_text_size(cut).width <= 90 && _crb_text_size(cut).width > 60);
    ASSERT_EQ(_crb_text_line_count(cut), 1);
    _crb_text_release(cut);
    int x0[3], x1[3];
    for (int i = 0; i < 3; i++) {
        CRTextLayoutRef t = _crb_text_create(NULL, @"Title", family(), 13, NO, (CRTextAlignment)i, 200);
        CGContextRef c = white_context(220, 24);
        _crb_text_draw(t, c, black);
        Ink k = ink(c, WHITE);
        x0[i] = k.x0;
        x1[i] = k.x1;
        CGContextRelease(c);
        _crb_text_release(t);
    }
    ASSERT_TRUE(x0[0] < 4 && x1[2] > 194 && x1[2] < 202);
    ASSERT_TRUE(abs((x0[1] + x1[1]) / 2 - 100) <= 3);
}

/* What caret positions and hit testing take: the widths of prefixes, trailing spaces included */
static void test_text_prefix_widths(void) {
    NSString *s = @"AVWA To. x  y";
    CGFloat last = 0;
    for (NSUInteger i = 1; i <= s.length; i++) {
        NSDictionary *attrs = @{ NSFontAttributeName: [NSFont systemFontOfSize:13] };
        CGFloat w = [[s substringToIndex:i] sizeWithAttributes:attrs].width;
        ASSERT_TRUE(w >= last);
        last = w;
    }
    ASSERT_TRUE(last > 50);
}

static void test_text_scaled_context(void) {
    CGContextRef c = white_context(200, 60);
    CGContextScaleCTM(c, 2, 2);
    CRTextLayoutRef plain = _crb_text_create(NULL, @"Settings", family(), 13, NO, CRTextAlignmentLeft, 0);
    CGFloat width = _crb_text_size(plain).width;
    /* a width which just holds the text does not cut it at another scale */
    CRTextLayoutRef t = _crb_text_create(c, @"Settings", family(), 13, NO, CRTextAlignmentLeft, width);
    const CGFloat black[4] = { 0, 0, 0, 1 };
    _crb_text_draw(t, c, black);
    Ink k = ink(c, WHITE);
    ASSERT_TRUE(k.x1 > width * 1.7 && k.x1 < width * 2 + 8);
    ASSERT_DOUBLE_EQ(_crb_text_size(t).width, width, 4);
    _crb_text_release(plain);
    _crb_text_release(t);
    CGContextRelease(c);
}

static void test_text_font_families(void) {
    NSArray<NSString *> *families = [[NSFontManager sharedFontManager] availableFontFamilies];
    ASSERT_TRUE(families.count > 3);
    ASSERT_TRUE([families containsObject:family()]);
    for (NSString *name in families) ASSERT_TRUE(![name hasPrefix:@"@"]);
}

/* --- Theme and the shared classes --- */

static void test_theme_and_appearance(void) {
    _crb_set_appearance(0);
    NSColor *label = [NSColor labelColor];
    ASSERT_TRUE(!_crb_theme()->dark);
    ASSERT_TRUE(label.redComponent < 0.5);
    ASSERT_TRUE([NSColor windowBackgroundColor].redComponent > 0.5);
    _crb_set_appearance(1);
    ASSERT_TRUE(_crb_theme()->dark);
    ASSERT_TRUE(label.redComponent > 0.5); /* the same object follows the theme */
    ASSERT_TRUE([NSColor windowBackgroundColor].redComponent < 0.5);
    ASSERT_TRUE([[NSAppearance currentAppearance].name isEqualToString:NSAppearanceNameDarkAqua]);
    _crb_set_appearance(0);
    ASSERT_TRUE(family().length > 0);
    NSColor *accent = [NSColor controlAccentColor];
    ASSERT_DOUBLE_EQ(accent.alphaComponent, 1.0, 0);
}

static void test_bezier_path_and_graphics_context(void) {
    CGContextRef c = white_context(100, 100);
    ASSERT_TRUE([NSGraphicsContext currentContext] == nil);
    _CRGraphicsContextPush(c, 100, NO); /* y up */
    ASSERT_TRUE([NSGraphicsContext currentContext].CGContext == c);
    [[NSColor redColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 20, 20));
    [NSGraphicsContext saveGraphicsState];
    [[NSColor blueColor] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(40, 40, 40, 40)] fill];
    [NSGraphicsContext restoreGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(20, 0, 30, 20) xRadius:8 yRadius:8] fill];
    [[NSColor greenColor] setStroke];
    NSBezierPath *line = [NSBezierPath bezierPath];
    line.lineWidth = 6;
    [line moveToPoint:NSMakePoint(0, 90)];
    [line lineToPoint:NSMakePoint(100, 90)];
    [line stroke];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRect:NSMakeRect(60, 0, 20, 20)] setClip];
    [[NSColor blackColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 100, 30));
    [NSGraphicsContext restoreGraphicsState];
    NSAffineTransform *move = [NSAffineTransform transform];
    [move translateXBy:80 yBy:0];
    [move concat];
    NSRectFill(NSMakeRect(10, 40, 5, 5));
    _CRGraphicsContextPop();
    ASSERT_PIXEL(c, 10, 90, RED, 0);
    ASSERT_PIXEL(c, 60, 40, BLUE, 0);
    ASSERT_PIXEL(c, 41, 21, WHITE, 0); /* the corner of the oval's rectangle */
    ASSERT_PIXEL(c, 35, 90, RED, 0);   /* the fill colour came back */
    ASSERT_PIXEL(c, 20, 80, WHITE, 40); /* a rounded corner */
    ASSERT_PIXEL(c, 50, 10, GREEN, 0);
    ASSERT_PIXEL(c, 70, 90, BLACK, 0);
    ASSERT_PIXEL(c, 55, 90, WHITE, 0);
    ASSERT_PIXEL(c, 92, 57, RED, 0);
    CGContextRelease(c);
}

static void test_gradient_class(void) {
    CGContextRef c = white_context(100, 100);
    _CRGraphicsContextPush(c, 100, NO);
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:[NSColor redColor] endingColor:[NSColor blueColor]];
    [g drawInRect:NSMakeRect(0, 0, 100, 100) angle:90]; /* from the bottom up */
    _CRGraphicsContextPop();
    ASSERT_PIXEL(c, 50, 98, RED, 8);
    ASSERT_PIXEL(c, 50, 1, BLUE, 8);
    ASSERT_PIXEL(c, 50, 50, 0xFF7F007Fu, 4);
    CGContextRelease(c);
}

static void test_string_drawing(void) {
    NSDictionary *attrs = @{ NSFontAttributeName: [NSFont systemFontOfSize:13],
                             NSForegroundColorAttributeName: [NSColor redColor] };
    NSSize size = [@"Hello" sizeWithAttributes:attrs];
    ASSERT_TRUE(size.width > 20 && size.height >= 13);
    for (int flipped = 0; flipped < 2; flipped++) {
        CGContextRef c = white_context(100, 60);
        _CRGraphicsContextPush(c, 60, flipped);
        [@"Hello" drawAtPoint:NSMakePoint(5, 5) withAttributes:attrs];
        _CRGraphicsContextPop();
        Ink k = ink(c, WHITE);
        ASSERT_TRUE(k.count > 20);
        /* (5, 5) is from the top in a flipped view, from the bottom otherwise */
        ASSERT_TRUE(flipped ? k.y1 <= 6 + size.height : k.y0 >= 54 - size.height);
        ASSERT_TRUE(k.y1 - k.y0 > 6);
        CGContextRelease(c);
    }
    CGContextRef c = white_context(100, 60);
    _CRGraphicsContextPush(c, 60, YES);
    [@"A line which is much too long for this" drawInRect:NSMakeRect(10, 10, 60, 24) withAttributes:attrs];
    _CRGraphicsContextPop();
    Ink k = ink(c, WHITE);
    ASSERT_TRUE(k.x0 >= 10 && k.x1 < 70 && k.y0 >= 12 && k.y1 < 32); /* one line, centred, inside */
    CGContextRelease(c);
}

static void test_nsimage_from_data_and_template(void) {
    CGImageRef source = two_colour_image();
    NSImage *image = [[NSImage alloc] initWithData:png_data(source)];
    CGImageRelease(source);
    ASSERT_TRUE(image != nil);
    ASSERT_DOUBLE_EQ(image.size.width, 10, 0);
    CGContextRef c = white_context(40, 40);
    _CRGraphicsContextPush(c, 40, NO);
    [image drawInRect:NSMakeRect(0, 0, 20, 20)];
    _CRGraphicsContextPop();
    ASSERT_PIXEL(c, 10, 22, RED, 2);
    ASSERT_PIXEL(c, 10, 37, BLUE, 2);
    CGContextRelease(c);
    _crb_set_appearance(1);
    image.template = YES;
    CGImageRef tinted = [image CGImageForProposedRect:NULL context:nil hints:nil];
    ASSERT_TRUE((image_px(tinted, 5, 2) & 255) > 200);
    _crb_set_appearance(0); /* template pictures take the new label colour */
    ASSERT_TRUE((image_px(tinted, 5, 2) & 255) < 80);
}

static void test_nsimage_pdf(void) {
    /* a page of 10 x 10 points with a red square in its lower left quarter */
    static const char pdf[] =
        "%PDF-1.4\n"
        "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
        "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
        "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] /Contents 4 0 R >> endobj\n"
        "4 0 obj << /Length 22 >>\nstream\n1 0 0 rg 0 0 5 5 re f\nendstream\nendobj\n"
        "trailer << /Root 1 0 R >>\n%%EOF\n";
    NSImage *image = [[NSImage alloc] initWithData:[NSData dataWithBytes:pdf length:sizeof(pdf) - 1]];
    ASSERT_TRUE(image != nil);
    ASSERT_DOUBLE_EQ(image.size.width, 10, 0);
    CGContextRef c = white_context(40, 40);
    _CRGraphicsContextPush(c, 40, NO);
    [image drawInRect:NSMakeRect(0, 0, 40, 40)];
    _CRGraphicsContextPop();
    ASSERT_PIXEL(c, 10, 30, RED, 0);
    ASSERT_PIXEL(c, 10, 10, WHITE, 0);
    ASSERT_PIXEL(c, 30, 30, WHITE, 0);
    CGContextRelease(c);
}

static void test_builtin_images(void) {
    NSImage *add = [NSImage imageNamed:NSImageNameAddTemplate];
    ASSERT_TRUE(add != nil);
    CGImageRef image = [add CGImageForProposedRect:NULL context:nil hints:nil];
    ASSERT_TRUE(image != NULL);
    int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    ASSERT_TRUE((image_px(image, w / 2, h / 2) >> 24) == 255);
    ASSERT_TRUE((image_px(image, 1, 1) >> 24) == 0);
}

static CALayer *layer_tree(void) {
    CALayer *root = [CALayer layer];
    root.backgroundColor = (__bridge CGColorRef)[NSColor whiteColor];
    CALayer *box = [CALayer layer];
    box.frame = CGRectMake(10, 10, 50, 30);
    box.backgroundColor = (__bridge CGColorRef)[NSColor blueColor];
    box.cornerRadius = 10;
    box.borderWidth = 3;
    box.borderColor = (__bridge CGColorRef)[NSColor redColor];
    box.shadowOpacity = 0.6;
    box.shadowRadius = 4;
    box.shadowOffset = CGSizeMake(6, 6);
    CATextLayer *text = [CATextLayer layer];
    text.frame = CGRectMake(70, 20, 60, 20);
    text.string = @"Layer";
    text.fontSize = 13;
    [root addSublayer:box];
    [root addSublayer:text];
    return root;
}

static void test_layers(void) {
    CGContextRef c = white_context(140, 60);
    CALayer *root = layer_tree();
    NSView *no_view = nil;
    _CRViewPaintLayerTree(no_view, root, c, 140, 60); /* no view: y up, as for a view which is not flipped */
    ASSERT_PIXEL(c, 35, 35, BLUE, 0);
    ASSERT_PIXEL(c, 35, 21, RED, 0);
    ASSERT_PIXEL(c, 11, 21, WHITE, 40);
    ASSERT_PIXEL(c, 135, 5, WHITE, 0);
    CGContextRelease(c);
}

/* --- A sheet to look at --- */

static void write_sheet(const char *path) {
    CGContextRef c = CGBitmapContextCreateARGB32(560, 640);
    for (int dark = 0; dark < 2; dark++) {
        _crb_set_appearance(dark);
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, 0, dark * 320);
        _CRGraphicsContextPush(c, 320, YES);
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(NSMakeRect(0, 0, 560, 320));
        NSDictionary *attrs = @{ NSFontAttributeName: [NSFont systemFontOfSize:13] };
        NSDictionary *bold = @{ NSFontAttributeName: [NSFont boldSystemFontOfSize:17] };
        [@"Drawing on Windows with GDI+" drawAtPoint:NSMakePoint(16, 10) withAttributes:bold];
        NSArray<NSString *> *samples = @[ @"Settings, Ill1 0O AVWA To.", @"Настройки воспроизведения",
                                          @"Ελληνικά ρυθμίσεις", @"الإعدادات שלום" ];
        CGFloat y = 40;
        for (NSString *s in samples) {
            [s drawAtPoint:NSMakePoint(16, y) withAttributes:attrs];
            y += 20;
        }
        [@"A rather long track title which cannot fit here" drawInRect:NSMakeRect(16, y, 200, 18) withAttributes:attrs];
        [[NSColor textBackgroundColor] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(260, 40, 130, 90) xRadius:10 yRadius:10] fill];
        [[NSColor controlAccentColor] setFill];
        NSRectFill(NSMakeRect(268, 48, 114, 18));
        [@"Selected row" drawAtPoint:NSMakePoint(272, 49) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:13],
            NSForegroundColorAttributeName: [NSColor alternateSelectedControlTextColor] }];
        [@"Second row" drawAtPoint:NSMakePoint(272, 69) withAttributes:attrs];
        [[NSColor secondaryLabelColor] setStroke];
        [NSBezierPath strokeLineFromPoint:NSMakePoint(268, 90) toPoint:NSMakePoint(382, 90)];
        [[NSColor systemOrangeColor] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(404, 40, 60, 60)] fill];
        [[NSColor systemBlueColor] setStroke];
        NSBezierPath *curve = [NSBezierPath bezierPath];
        curve.lineWidth = 4;
        [curve moveToPoint:NSMakePoint(474, 100)];
        [curve curveToPoint:NSMakePoint(544, 100) controlPoint1:NSMakePoint(484, 30) controlPoint2:NSMakePoint(534, 30)];
        [curve stroke];
        NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor systemPurpleColor]
                                                             endingColor:[NSColor systemTealColor]];
        [gradient drawInRect:NSMakeRect(404, 110, 140, 20) angle:0];
        const CGFloat dash[2] = { 8, 4 };
        CGContextSetRGBStrokeColor(c, 0.5, 0.5, 0.5, 1);
        CGContextSetLineWidth(c, 2);
        CGContextSetLineDash(c, 0, dash, 2);
        CGContextStrokeRect(c, CGRectMake(16, 150, 190, 40));
        CGContextSetLineDash(c, 0, NULL, 0);
        NSArray<NSString *> *icons = @[ NSImageNameAddTemplate, NSImageNameRefreshTemplate, NSImageNameHomeTemplate,
                                        NSImageNameCaution, NSImageNameFolder, NSImageNameTrashEmpty,
                                        NSImageNameStatusAvailable, NSImageNameShareTemplate ];
        CGFloat x = 16;
        for (NSString *name in icons) {
            [[NSImage imageNamed:name] drawInRect:NSMakeRect(x, 205, 32, 32)];
            x += 40;
        }
        _CRGraphicsContextPop();
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, 380, 160);
        NSView *no_view = nil;
        _CRViewPaintLayerTree(no_view, layer_tree(), c, 140, 60);
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, 16, 250);
        CGContextScaleCTM(c, 2, 2);
        CRTextLayoutRef t = _crb_text_create(c, @"Text at scale 2: 0123", family(), 13, NO, CRTextAlignmentLeft, 0);
        CGFloat rgba[4];
        [[NSColor labelColor] getRed:&rgba[0] green:&rgba[1] blue:&rgba[2] alpha:&rgba[3]];
        _crb_text_draw(t, c, rgba);
        _crb_text_release(t);
        CGContextRestoreGState(c);
        CGContextRestoreGState(c);
    }
    _crb_set_appearance(0);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    NSData *data = png_data(image);
    CGImageRelease(image);
    FILE *f = fopen(path, "wb");
    if (f) {
        fwrite(data.bytes, 1, data.length, f);
        fclose(f);
        printf("  sheet written to %s\n", path);
    }
}

void run_win32_drawing_tests(void) {
    /* the tests of the colours expect the light theme */
    _crb_set_appearance(0);
    RUN_TEST(test_cg_bitmap_context_and_image);
    RUN_TEST(test_cg_state_colours_and_alpha);
    RUN_TEST(test_cg_transforms_and_flippedness);
    RUN_TEST(test_cg_paths_curves_arcs);
    RUN_TEST(test_cg_strokes_caps_joins_dashes);
    RUN_TEST(test_cg_clipping);
    RUN_TEST(test_cg_clip_to_mask);
    RUN_TEST(test_cg_linear_gradient);
    RUN_TEST(test_cg_draw_image);
    RUN_TEST(test_cg_blurred_shadow);
    RUN_TEST(test_image_decode);
    RUN_TEST(test_text_measure);
    RUN_TEST(test_text_draw_colour_and_alpha);
    RUN_TEST(test_text_width_limit_and_alignment);
    RUN_TEST(test_text_prefix_widths);
    RUN_TEST(test_text_scaled_context);
    RUN_TEST(test_text_font_families);
    RUN_TEST(test_theme_and_appearance);
    RUN_TEST(test_bezier_path_and_graphics_context);
    RUN_TEST(test_gradient_class);
    RUN_TEST(test_string_drawing);
    RUN_TEST(test_nsimage_from_data_and_template);
    RUN_TEST(test_nsimage_pdf);
    RUN_TEST(test_builtin_images);
    RUN_TEST(test_layers);
    const char *sheet = getenv("CR_TEST_PNG");
    if (sheet) write_sheet(sheet);
}

#endif /* _WIN32 */
