/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Tests of the CoreGraphics additions (paths, curves, clips, alpha, line attributes, bitmap contexts) and of the
 * replay of a pdficon_t through them (ApeKitten/PDF/pdficon_cg.{h,m}): exact pixels of hand written PDFs at 1x and
 * 2x, colours, alpha, even-odd, nested clips, strokes and dashes, template mode, the y flip, a different aspect, the
 * 17 shipped icons, and (when pdftocairo exists) a comparison with its rendering. Suite "pdfcg" (--suite=pdfcg).
 * The CG layer is Cairo based and needs no display, so this suite is part of the display free "core" selection.
 *
 * This file may use Cairo to read the pixels of a CGImageRef (a cairo_surface_t) and to write PNG files.
 *
 * Environment: PDFICON_IMAGES_DIR (the 17 PDFs, default: relative paths from the source tree);
 * PDFCG_SHEET_DIR (a directory: the test writes pdf3-contact-sheet.png and pdf3-vs-pdftocairo.png there).
 */
#import <CoreGraphics/CoreGraphics.h>
#import <cairo.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../ApeKitten/PDF/pdficon_cg.h"
#include "test_harness.h"

/* ---- pixel helpers ---- */

static uint32_t px(CGImageRef im, int x, int y) {
    cairo_surface_flush(im);
    int w = cairo_image_surface_get_width(im), h = cairo_image_surface_get_height(im);
    if (x < 0 || y < 0 || x >= w || y >= h) return 0xDEADBEEF;
    const uint8_t *d = cairo_image_surface_get_data(im);
    return *(const uint32_t *)(d + (size_t)y * (size_t)cairo_image_surface_get_stride(im) + (size_t)x * 4);
}

#define PA(v) ((int)((v) >> 24) & 255)
#define PR(v) ((int)((v) >> 16) & 255)
#define PG(v) ((int)((v) >> 8) & 255)
#define PB_(v) ((int)(v) & 255)

/* every channel within tol */
static int near_px(uint32_t a, uint32_t b, int tol) {
    return abs(PA(a) - PA(b)) <= tol && abs(PR(a) - PR(b)) <= tol && abs(PG(a) - PG(b)) <= tol &&
           abs(PB_(a) - PB_(b)) <= tol;
}

#define ASSERT_PX(im, x, y, argb) do { \
    uint32_t _v = px((im), (x), (y)); \
    if (_v != (uint32_t)(argb)) { \
        fprintf(stderr, "  FAIL %s:%d: pixel (%d,%d) = %08x, expected %08x\n", __FILE__, __LINE__, (int)(x), \
                (int)(y), _v, (uint32_t)(argb)); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

#define ASSERT_PX_NEAR(im, x, y, argb, tol) do { \
    uint32_t _v = px((im), (x), (y)); \
    if (!near_px(_v, (uint32_t)(argb), (tol))) { \
        fprintf(stderr, "  FAIL %s:%d: pixel (%d,%d) = %08x, expected %08x (+-%d)\n", __FILE__, __LINE__, (int)(x), \
                (int)(y), _v, (uint32_t)(argb), (int)(tol)); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

/* A rectangle of pixels [x0,x1) x [y0,y1) all equal to argb (exact) */
static int rect_is(CGImageRef im, int x0, int y0, int x1, int y1, uint32_t argb) {
    for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
            if (px(im, x, y) != argb) {
                fprintf(stderr, "  pixel (%d,%d) = %08x, expected %08x\n", x, y, px(im, x, y), argb);
                return 0;
            }
        }
    }
    return 1;
}

#define ASSERT_RECT(im, x0, y0, x1, y1, argb) ASSERT_TRUE(rect_is((im), (x0), (y0), (x1), (y1), (uint32_t)(argb)))

/* The number of pixels with alpha > 0 and the largest alpha */
static void coverage(CGImageRef im, int *nonzero, int *maxalpha) {
    int w = (int)CGImageGetWidth(im), h = (int)CGImageGetHeight(im);
    int n = 0, m = 0;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int a = PA(px(im, x, y));
            n += a > 0;
            if (a > m) m = a;
        }
    }
    *nonzero = n;
    *maxalpha = m;
}

/* ---- small PDFs ---- */

/* A one page PDF with the content stream. The result is malloc'ed. */
static uint8_t *make_pdf(double w, double h, const char *resources, const char *content, size_t *len) {
    size_t cap = strlen(content) + strlen(resources) + 2048;
    char *b = malloc(cap);
    size_t n = 0, off[5] = { 0 };
    n += (size_t)snprintf(b + n, cap - n, "%%PDF-1.4\n");
    off[1] = n;
    n += (size_t)snprintf(b + n, cap - n, "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");
    off[2] = n;
    n += (size_t)snprintf(b + n, cap - n,
                          "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 %g %g] >>\nendobj\n", w, h);
    off[3] = n;
    n += (size_t)snprintf(b + n, cap - n,
                          "3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << %s >> /Contents 4 0 R >>\nendobj\n",
                          resources);
    off[4] = n;
    n += (size_t)snprintf(b + n, cap - n, "4 0 obj\n<< /Length %zu >>\nstream\n%s\nendstream\nendobj\n",
                          strlen(content), content);
    size_t xref = n;
    n += (size_t)snprintf(b + n, cap - n, "xref\n0 5\n0000000000 65535 f \n");
    for (int i = 1; i <= 4; i++) {
        n += (size_t)snprintf(b + n, cap - n, "%010zu 00000 n \n", off[i]);
    }
    n += (size_t)snprintf(b + n, cap - n, "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n%zu\n%%%%EOF\n", xref);
    *len = n;
    return (uint8_t *)b;
}

static pdficon_t *parse_content(double w, double h, const char *resources, const char *content) {
    size_t n;
    uint8_t *pdf = make_pdf(w, h, resources, content, &n);
    pdficon_t *ic = NULL;
    pdficon_status st = pdficon_parse(pdf, n, &ic);
    free(pdf);
    if (st != PDFICON_OK) {
        fprintf(stderr, "  parse failed: %s\n", pdficon_status_string(st));
        return NULL;
    }
    return ic;
}

/* The content rendered into a pw x ph bitmap (page w x h points) */
static CGImageRef render(double w, double h, const char *resources, const char *content, int pw, int ph, int tmpl) {
    pdficon_t *ic = parse_content(w, h, resources, content);
    if (!ic) return NULL;
    CGImageRef im = pdficon_cg_render_bitmap(ic, pw, ph, tmpl);
    pdficon_free(ic);
    return im;
}

/* ---- CoreGraphics additions ---- */

static void test_pdfcg_bitmap_context_and_image(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(5, 3);
    ASSERT_TRUE(c != NULL);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_TRUE(im != NULL);
    ASSERT_EQ(CGImageGetWidth(im), 5);
    ASSERT_EQ(CGImageGetHeight(im), 3);
    ASSERT_RECT(im, 0, 0, 5, 3, 0);
    ASSERT_TRUE(!CGContextIsFlipped(NULL));
    ASSERT_TRUE(CGContextIsFlipped(c));
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, 3);
    CGContextScaleCTM(c, 1, -1);
    ASSERT_TRUE(!CGContextIsFlipped(c));
    CGContextRestoreGState(c);
    ASSERT_TRUE(CGContextIsFlipped(c));
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(0, 0, 5, 3));
    /* the image has the pixels of when it was made */
    ASSERT_RECT(im, 0, 0, 5, 3, 0);
    CGImageRelease(im);
    /* and outlives the context */
    im = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    ASSERT_RECT(im, 0, 0, 5, 3, 0xFFFF0000);
    CGImageRelease(im);
    ASSERT_TRUE(CGBitmapContextCreateARGB32(0, 4) == NULL);
    ASSERT_TRUE(CGBitmapContextCreateARGB32(4, 0) == NULL);
    ASSERT_TRUE(CGBitmapContextCreateImage(NULL) == NULL);
    CGContextRelease(NULL);
}

/* BeginPath, MoveTo, LineTo, ClosePath, FillPath, and BeginPath discards the path */
static void test_pdfcg_path_fill_and_begin_path(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(8, 8);
    CGContextSetRGBFillColor(c, 0, 0, 1, 1);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 1, 1);
    CGContextAddLineToPoint(c, 5, 1);
    CGContextAddLineToPoint(c, 5, 4);
    CGContextAddLineToPoint(c, 1, 4);
    CGContextClosePath(c);
    CGContextFillPath(c);
    /* an abandoned path leaves nothing behind */
    CGContextMoveToPoint(c, 0, 6);
    CGContextAddLineToPoint(c, 8, 6);
    CGContextAddLineToPoint(c, 8, 8);
    CGContextBeginPath(c);
    CGContextFillPath(c);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 1, 1, 5, 4, 0xFF0000FF);
    ASSERT_RECT(im, 0, 0, 8, 1, 0);
    ASSERT_RECT(im, 5, 0, 8, 8, 0);
    ASSERT_RECT(im, 0, 4, 8, 8, 0);
    CGImageRelease(im);
    CGContextRelease(c);
}

static void test_pdfcg_curve_to_point(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(20, 20);
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    /* a half disc: the bottom edge is the line y = 10, the arc bulges up to y = 10 - 7.5 */
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 0, 10);
    CGContextAddCurveToPoint(c, 0, -2.5, 20, -2.5, 20, 10);
    CGContextClosePath(c);
    CGContextFillPath(c);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_PX(im, 10, 9, 0xFF000000);
    ASSERT_PX(im, 10, 3, 0xFF000000);
    ASSERT_PX(im, 10, 10, 0);
    ASSERT_PX(im, 0, 3, 0);
    ASSERT_PX(im, 19, 3, 0);
    CGImageRelease(im);
    CGContextRelease(c);
}

static void test_pdfcg_eofill_and_draw_path_modes(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(12, 12);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextSetRGBStrokeColor(c, 0, 0, 1, 1);
    CGContextSetLineWidth(c, 2);
    /* even-odd: an outer and an inner square in the same direction leave a hole */
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 0, 0); CGContextAddLineToPoint(c, 6, 0); CGContextAddLineToPoint(c, 6, 6);
    CGContextAddLineToPoint(c, 0, 6); CGContextClosePath(c);
    CGContextMoveToPoint(c, 2, 2); CGContextAddLineToPoint(c, 4, 2); CGContextAddLineToPoint(c, 4, 4);
    CGContextAddLineToPoint(c, 2, 4); CGContextClosePath(c);
    CGContextEOFillPath(c);
    /* the same with nonzero winding via kCGPathFill, shifted right by 6 */
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 6, 0);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 0, 0); CGContextAddLineToPoint(c, 6, 0); CGContextAddLineToPoint(c, 6, 6);
    CGContextAddLineToPoint(c, 0, 6); CGContextClosePath(c);
    CGContextMoveToPoint(c, 2, 2); CGContextAddLineToPoint(c, 4, 2); CGContextAddLineToPoint(c, 4, 4);
    CGContextAddLineToPoint(c, 2, 4); CGContextClosePath(c);
    CGContextDrawPath(c, kCGPathFill);
    CGContextRestoreGState(c);
    /* fill and stroke with different colours: a rectangle 2..4 x 8..10, stroke 2 wide centred on the edge */
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 3, 8); CGContextAddLineToPoint(c, 9, 8); CGContextAddLineToPoint(c, 9, 11);
    CGContextAddLineToPoint(c, 3, 11); CGContextClosePath(c);
    CGContextDrawPath(c, kCGPathFillStroke);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 2, 2, 4, 4, 0);                 /* even-odd hole */
    ASSERT_PX(im, 1, 1, 0xFFFF0000);
    ASSERT_PX(im, 5, 5, 0xFFFF0000);
    ASSERT_RECT(im, 8, 2, 10, 4, 0xFFFF0000);       /* nonzero: no hole */
    ASSERT_PX(im, 6, 9, 0xFFFF0000);                /* the inside of the stroked rectangle: fill colour */
    ASSERT_PX(im, 2, 9, 0xFF0000FF);                /* left stroke edge: x 2..4 */
    ASSERT_PX(im, 3, 9, 0xFF0000FF);
    ASSERT_PX(im, 6, 7, 0xFF0000FF);                /* top stroke: y 7..9 */
    CGImageRelease(im);
    CGContextRelease(c);

    /* kCGPathEOFillStroke and kCGPathStroke */
    c = CGBitmapContextCreateARGB32(12, 6);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextSetRGBStrokeColor(c, 0, 1, 0, 1);
    CGContextSetLineWidth(c, 1);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 0.5, 0.5); CGContextAddLineToPoint(c, 5.5, 0.5); CGContextAddLineToPoint(c, 5.5, 5.5);
    CGContextAddLineToPoint(c, 0.5, 5.5); CGContextClosePath(c);
    CGContextMoveToPoint(c, 2.5, 2.5); CGContextAddLineToPoint(c, 4.5, 2.5); CGContextAddLineToPoint(c, 4.5, 4.5);
    CGContextAddLineToPoint(c, 2.5, 4.5); CGContextClosePath(c);
    CGContextDrawPath(c, kCGPathEOFillStroke);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 6, 3.5); CGContextAddLineToPoint(c, 12, 3.5);
    CGContextDrawPath(c, kCGPathStroke);
    im = CGBitmapContextCreateImage(c);
    ASSERT_PX(im, 3, 3, 0);                         /* hole */
    ASSERT_PX(im, 1, 1, 0xFFFF0000);
    ASSERT_PX(im, 0, 0, 0xFF00FF00);                /* outer stroke */
    ASSERT_RECT(im, 6, 3, 12, 4, 0xFF00FF00);
    ASSERT_RECT(im, 6, 0, 12, 3, 0);
    CGImageRelease(im);
    CGContextRelease(c);
}

static void test_pdfcg_clip_and_eoclip(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(10, 10);
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    CGContextSaveGState(c);
    /* nested clips intersect: 0..6 and 3..9 give 3..6 */
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 0, 0); CGContextAddLineToPoint(c, 6, 0); CGContextAddLineToPoint(c, 6, 6);
    CGContextAddLineToPoint(c, 0, 6); CGContextClosePath(c);
    CGContextClip(c);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 3, 3); CGContextAddLineToPoint(c, 9, 3); CGContextAddLineToPoint(c, 9, 9);
    CGContextAddLineToPoint(c, 3, 9); CGContextClosePath(c);
    CGContextClip(c);
    CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
    CGContextRestoreGState(c);
    /* even-odd clip: the frame 0..10 minus the square 4..6 is filled red, the hole stays */
    CGContextSaveGState(c);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, 0, 0); CGContextAddLineToPoint(c, 10, 0); CGContextAddLineToPoint(c, 10, 10);
    CGContextAddLineToPoint(c, 0, 10); CGContextClosePath(c);
    CGContextMoveToPoint(c, 4, 4); CGContextAddLineToPoint(c, 6, 4); CGContextAddLineToPoint(c, 6, 6);
    CGContextAddLineToPoint(c, 4, 6); CGContextClosePath(c);
    CGContextEOClip(c);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
    CGContextRestoreGState(c);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_PX(im, 3, 3, 0xFFFF0000);                /* red over black: the red fill is opaque */
    ASSERT_PX(im, 5, 5, 0xFF000000);                /* inside the hole: black from the first fill (3..6) */
    ASSERT_PX(im, 8, 8, 0xFFFF0000);
    ASSERT_PX(im, 0, 0, 0xFFFF0000);
    CGImageRelease(im);
    CGContextRelease(c);

    /* an empty path clips everything away */
    c = CGBitmapContextCreateARGB32(4, 4);
    CGContextBeginPath(c);
    CGContextClip(c);
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
    im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 0, 0, 4, 4, 0);
    CGImageRelease(im);
    CGContextRelease(c);
}

static void test_pdfcg_alpha_and_separate_colours_with_save_restore(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(4, 4);
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    CGContextSetAlpha(c, 0.5);
    CGContextFillRect(c, CGRectMake(0, 0, 2, 4));
    /* the colour and the alpha set inside a saved state are gone after the restore */
    CGContextSaveGState(c);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextSetAlpha(c, 1.0);
    CGContextRestoreGState(c);
    CGContextFillRect(c, CGRectMake(2, 0, 2, 2));
    /* alpha multiplies the alpha of the colour: 0.5 * 0.5 */
    CGContextSetRGBFillColor(c, 0, 0, 0, 0.5);
    CGContextFillRect(c, CGRectMake(2, 2, 2, 2));
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_PX_NEAR(im, 0, 0, 0x80000000, 1);
    ASSERT_PX_NEAR(im, 1, 3, 0x80000000, 1);
    ASSERT_PX_NEAR(im, 3, 1, 0x80000000, 1);
    ASSERT_PX_NEAR(im, 3, 3, 0x40000000, 1);
    CGImageRelease(im);
    CGContextRelease(c);
}

static void test_pdfcg_line_cap_join_miter_and_dash(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(20, 12);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    CGContextSetLineWidth(c, 4);
    /* caps: a line from 4 to 10 at y 2, butt ends exactly there; square extends by 2; round by up to 2 */
    CGContextSetLineCap(c, kCGLineCapButt);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 4, 2); CGContextAddLineToPoint(c, 10, 2); CGContextStrokePath(c);
    CGContextSetLineCap(c, kCGLineCapSquare);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 4, 6); CGContextAddLineToPoint(c, 10, 6); CGContextStrokePath(c);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 4, 10); CGContextAddLineToPoint(c, 10, 10); CGContextStrokePath(c);
    /* a dash of 2 on, 2 off with the phase 1 on a line 1 wide at y 0.5 */
    CGContextSetLineCap(c, kCGLineCapButt);
    CGContextSetLineWidth(c, 1);
    CGFloat dash[2] = { 2, 2 };
    CGContextSetLineDash(c, 1, dash, 2);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 12, 0.5); CGContextAddLineToPoint(c, 20, 0.5); CGContextStrokePath(c);
    /* joins, 2 wide: a right angle with the corner at (14, 6) and one at (18, 6). Pixel (13, 5) is the outer corner
       of the first: covered in full by a miter, one half by a bevel at the second (pixel (17, 5)) */
    CGContextSetLineDash(c, 0, NULL, 0);
    CGContextSetLineWidth(c, 2);
    CGContextSetLineJoin(c, kCGLineJoinMiter);
    CGContextSetMiterLimit(c, 10);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 14, 11); CGContextAddLineToPoint(c, 14, 6);
    CGContextAddLineToPoint(c, 16, 6); CGContextStrokePath(c);
    CGContextSetLineJoin(c, kCGLineJoinBevel);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 18, 11); CGContextAddLineToPoint(c, 18, 6);
    CGContextAddLineToPoint(c, 20, 6); CGContextStrokePath(c);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_PX(im, 4, 2, 0xFF000000);
    ASSERT_PX(im, 3, 2, 0);                         /* butt: nothing before x = 4 */
    ASSERT_PX(im, 10, 2, 0);
    ASSERT_PX(im, 3, 6, 0xFF000000);                /* square: 2 more on each side */
    ASSERT_PX(im, 10, 6, 0xFF000000);
    ASSERT_PX(im, 1, 6, 0);
    ASSERT_PX(im, 3, 10, 0xFF000000);               /* round: inside the half disc about (4, 10) */
    ASSERT_TRUE(PA(px(im, 2, 10)) > 0 && PA(px(im, 2, 10)) < 255);  /* its rim */
    ASSERT_PX(im, 1, 10, 0);
    ASSERT_PX(im, 2, 2, 0);
    /* the dash: phase 1 means the pattern starts 1 into the first dash: on 12-13, off 13-15, on 15-17, off 17-19 */
    ASSERT_PX(im, 12, 0, 0xFF000000);
    ASSERT_PX(im, 13, 0, 0);
    ASSERT_PX(im, 14, 0, 0);
    ASSERT_PX(im, 15, 0, 0xFF000000);
    ASSERT_PX(im, 16, 0, 0xFF000000);
    ASSERT_PX(im, 17, 0, 0);
    ASSERT_PX(im, 19, 0, 0xFF000000);
    ASSERT_PX(im, 13, 5, 0xFF000000);               /* miter */
    ASSERT_PX_NEAR(im, 17, 5, 0x80000000, 2);       /* bevel */
    CGImageRelease(im);
    CGContextRelease(c);
}

static void test_pdfcg_line_dash_rejects_nonsense(void) {
    CGContextRef c = CGBitmapContextCreateARGB32(10, 3);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    CGContextSetLineWidth(c, 1);
    CGFloat zero[2] = { 0, 0 };
    CGFloat neg[2] = { 2, -1 };
    CGContextSetLineDash(c, 0, zero, 2);            /* all zero: solid, and the context stays usable */
    CGContextBeginPath(c); CGContextMoveToPoint(c, 0, 0.5); CGContextAddLineToPoint(c, 10, 0.5); CGContextStrokePath(c);
    CGContextSetLineDash(c, 0, neg, 2);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 0, 1.5); CGContextAddLineToPoint(c, 10, 1.5); CGContextStrokePath(c);
    CGContextSetMiterLimit(c, 0.5);                 /* below 1 is ignored */
    CGContextSetLineDash(c, 0, NULL, 0);
    CGContextBeginPath(c); CGContextMoveToPoint(c, 0, 2.5); CGContextAddLineToPoint(c, 10, 2.5); CGContextStrokePath(c);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 0, 0, 10, 3, 0xFF000000);
    CGImageRelease(im);
    CGContextRelease(c);
}

/* ---- replay: exact pixels ---- */

static void test_pdfcg_replay_rect_covers_exact_pixels_at_1x_and_2x(void) {
    const char *content = "0 0 0 rg 2 3 4 5 re f";
    CGImageRef im = render(10, 10, "", content, 10, 10, 0);
    ASSERT_TRUE(im != NULL);
    ASSERT_EQ(CGImageGetWidth(im), 10);
    ASSERT_EQ(CGImageGetHeight(im), 10);
    /* PDF y 3..8 is bitmap rows 2..6 (y down) */
    ASSERT_RECT(im, 2, 2, 6, 7, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 10, 2, 0);
    ASSERT_RECT(im, 0, 7, 10, 10, 0);
    ASSERT_RECT(im, 0, 2, 2, 7, 0);
    ASSERT_RECT(im, 6, 2, 10, 7, 0);
    CGImageRelease(im);
    im = render(10, 10, "", content, 20, 20, 0);
    ASSERT_EQ(CGImageGetWidth(im), 20);
    ASSERT_RECT(im, 4, 4, 12, 14, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 20, 4, 0);
    ASSERT_RECT(im, 0, 14, 20, 20, 0);
    ASSERT_RECT(im, 0, 4, 4, 14, 0);
    ASSERT_RECT(im, 12, 4, 20, 14, 0);
    CGImageRelease(im);
    /* a fractional edge is anti-aliased: 1.5 .. 5.5 at 1x */
    im = render(10, 10, "", "0 0 0 rg 1.5 0 4 10 re f", 10, 10, 0);
    ASSERT_PX_NEAR(im, 1, 5, 0x80000000, 1);
    ASSERT_RECT(im, 2, 0, 5, 10, 0xFF000000);
    ASSERT_PX_NEAR(im, 5, 5, 0x80000000, 1);
    CGImageRelease(im);
}

static void test_pdfcg_replay_colours_and_alpha(void) {
    CGImageRef im = render(10, 10, "", "1 0 0 rg 0 0 10 10 re f", 4, 4, 0);
    ASSERT_RECT(im, 0, 0, 4, 4, 0xFFFF0000);
    CGImageRelease(im);
    im = render(10, 10, "", "0.2 0.4 0.6 rg 0 0 10 10 re f", 4, 4, 0);
    ASSERT_PX_NEAR(im, 1, 1, 0xFF336699, 1);
    CGImageRelease(im);
    /* stroke colour is independent of the fill colour: B paints both */
    im = render(10, 10, "", "1 0 0 rg 0 0 1 RG 2 w 2 2 6 6 re B", 10, 10, 0);
    ASSERT_PX(im, 5, 5, 0xFFFF0000);
    ASSERT_PX(im, 2, 5, 0xFF0000FF);                /* the stroke covers 1..3 */
    ASSERT_PX(im, 0, 5, 0);
    CGImageRelease(im);
    /* alpha 0.5 (ExtGState ca) over an opaque red layer in the lower half of the page (bitmap rows 5..9) */
    im = render(10, 10, "/ExtGState << /GS << /ca 0.5 >> >>", "1 0 0 rg 0 0 10 5 re f /GS gs 0 0 1 rg 0 0 10 10 re f",
                10, 10, 0);
    ASSERT_PX_NEAR(im, 5, 2, 0x80000080, 1);        /* over nothing: half blue */
    ASSERT_PX_NEAR(im, 5, 8, 0xFF800080, 1);        /* over red: red 127.5 + blue 127.5 */
    CGImageRelease(im);
    /* stroke alpha CA */
    im = render(10, 10, "/ExtGState << /GS << /CA 0.5 >> >>", "/GS gs 0 0 0 RG 4 w 0 5 m 10 5 l S", 10, 10, 0);
    ASSERT_PX_NEAR(im, 5, 5, 0x80000000, 1);
    ASSERT_PX(im, 5, 0, 0);
    CGImageRelease(im);
}

static void test_pdfcg_replay_even_odd_hole_and_nonzero(void) {
    CGImageRef im = render(10, 10, "", "0 0 0 rg 0 0 10 10 re 3 3 4 4 re f*", 10, 10, 0);
    ASSERT_RECT(im, 3, 3, 7, 7, 0);
    ASSERT_RECT(im, 0, 0, 10, 3, 0xFF000000);
    ASSERT_PX(im, 8, 8, 0xFF000000);
    CGImageRelease(im);
    im = render(10, 10, "", "0 0 0 rg 0 0 10 10 re 3 3 4 4 re f", 10, 10, 0);
    ASSERT_RECT(im, 0, 0, 10, 10, 0xFF000000);
    CGImageRelease(im);
}

static void test_pdfcg_replay_nested_clips_intersect(void) {
    CGImageRef im = render(10, 10, "", "0 0 0 rg 0 0 6 6 re W n 3 3 6 6 re W n 0 0 10 10 re f", 10, 10, 0);
    /* the clips intersect to 3..6 x 3..6 in PDF space = rows 4..6 */
    ASSERT_RECT(im, 3, 4, 6, 7, 0xFF000000);
    int n, m;
    coverage(im, &n, &m);
    ASSERT_EQ(n, 9);
    CGImageRelease(im);
    /* q / Q restore the clip: the second rect is outside the clip of the first and is drawn in full */
    im = render(10, 10, "", "0 0 0 rg q 0 0 2 2 re W n 0 0 10 10 re f Q 5 5 2 2 re f", 10, 10, 0);
    ASSERT_RECT(im, 0, 8, 2, 10, 0xFF000000);
    ASSERT_RECT(im, 5, 3, 7, 5, 0xFF000000);
    coverage(im, &n, &m);
    ASSERT_EQ(n, 8);
    CGImageRelease(im);
    /* an even-odd clip */
    im = render(10, 10, "", "0 0 0 rg 0 0 10 10 re 3 3 4 4 re W* n 0 0 10 10 re f", 10, 10, 0);
    ASSERT_RECT(im, 3, 3, 7, 7, 0);
    ASSERT_PX(im, 1, 1, 0xFF000000);
    CGImageRelease(im);
}

static void test_pdfcg_replay_stroke_width_and_dash(void) {
    /* a vertical line 2 wide at x = 5 covers columns 4 and 5 exactly; at 2x columns 8..11 */
    const char *content = "0 0 0 RG 2 w 5 0 m 5 10 l S";
    CGImageRef im = render(10, 10, "", content, 10, 10, 0);
    ASSERT_RECT(im, 4, 0, 6, 10, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 4, 10, 0);
    ASSERT_RECT(im, 6, 0, 10, 10, 0);
    CGImageRelease(im);
    im = render(10, 10, "", content, 20, 20, 0);
    ASSERT_RECT(im, 8, 0, 12, 20, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 8, 20, 0);
    CGImageRelease(im);
    /* a different horizontal and vertical scale: the width is scaled by the average (2 and 1 give 1.5) */
    im = render(10, 10, "", "0 0 0 RG 2 w 5 0 m 5 10 l S", 20, 10, 0);
    ASSERT_PX(im, 9, 5, 0xFF000000);                /* 3 wide around x = 10: 8.5 .. 11.5 */
    ASSERT_PX(im, 10, 5, 0xFF000000);
    ASSERT_PX_NEAR(im, 8, 5, 0x80000000, 1);
    ASSERT_PX_NEAR(im, 11, 5, 0x80000000, 1);
    ASSERT_PX(im, 7, 5, 0);
    ASSERT_PX(im, 12, 5, 0);
    CGImageRelease(im);
    /* dash [2 2] 1 wide on y = 5.5 (row 4 of 10): columns on 0,1 / off 2,3 / on 4,5 / off 6,7 / on 8,9 */
    im = render(10, 10, "", "0 0 0 RG 1 w [2 2] 0 d 0 5.5 m 10 5.5 l S", 10, 10, 0);
    ASSERT_RECT(im, 0, 4, 2, 5, 0xFF000000);
    ASSERT_RECT(im, 2, 4, 4, 5, 0);
    ASSERT_RECT(im, 4, 4, 6, 5, 0xFF000000);
    ASSERT_RECT(im, 6, 4, 8, 5, 0);
    ASSERT_RECT(im, 8, 4, 10, 5, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 10, 4, 0);
    CGImageRelease(im);
    /* at 2x the dash lengths and the width double: on 0-3, off 4-7, ... and 2 rows */
    im = render(10, 10, "", "0 0 0 RG 1 w [2 2] 0 d 0 5.5 m 10 5.5 l S", 20, 20, 0);
    ASSERT_RECT(im, 0, 8, 4, 10, 0xFF000000);
    ASSERT_RECT(im, 4, 8, 8, 10, 0);
    ASSERT_RECT(im, 8, 8, 12, 10, 0xFF000000);
    CGImageRelease(im);
}

static void test_pdfcg_replay_round_cap_and_curve(void) {
    CGImageRef im = render(20, 20, "", "0 0 0 RG 8 w 1 J 10 10 m 10 10 l S", 20, 20, 0);
    /* a zero length line with a round cap is a disc of radius 4 (PDF requires it; cairo too) */
    ASSERT_PX(im, 10, 10, 0xFF000000);
    ASSERT_PX(im, 7, 10, 0xFF000000);
    ASSERT_PX(im, 5, 10, 0);
    CGImageRelease(im);
    /* a filled curve (a circle by four Beziers, radius 8 about (10,10)) */
    im = render(20, 20, "",
                "0 0 0 rg 18 10 m 18 14.42 14.42 18 10 18 c 5.58 18 2 14.42 2 10 c 2 5.58 5.58 2 10 2 c "
                "14.42 2 18 5.58 18 10 c f",
                20, 20, 0);
    ASSERT_PX(im, 10, 10, 0xFF000000);
    ASSERT_PX(im, 16, 10, 0xFF000000);
    ASSERT_PX(im, 2, 2, 0);
    ASSERT_PX(im, 17, 17, 0);
    int n, m;
    coverage(im, &n, &m);
    ASSERT_TRUE(n > 195 && n < 260);                /* area pi * 8^2 = 201, plus the edge pixels */
    CGImageRelease(im);
}

static void test_pdfcg_replay_template_mode_gives_tint_with_alpha(void) {
    /* black on transparent, template mode: black, with the alpha of the path */
    pdficon_t *ic = parse_content(10, 10, "/ExtGState << /GS << /ca 0.5 >> >>",
                                  "0 0 0 rg 0 0 5 10 re f /GS gs 5 0 5 10 re f");
    ASSERT_TRUE(ic != NULL);
    CGImageRef t = pdficon_cg_render_bitmap(ic, 10, 10, 1);
    ASSERT_PX(t, 2, 5, 0xFF000000);
    ASSERT_PX_NEAR(t, 7, 5, 0x80000000, 1);
    CGImageRelease(t);
    /* template mode ignores the colours of the icon and uses the tint colour: green at alpha 0.5 */
    pdficon_t *col = parse_content(10, 10, "/ExtGState << /GS << /ca 0.5 >> >>",
                                   "1 0 0 rg 0 0 5 10 re f /GS gs 5 0 5 10 re f");
    CGContextRef c = CGBitmapContextCreateARGB32(10, 10);
    pdficon_cg_options opts = { 1, { 0, 1, 0, 0.5 } };
    pdficon_cg_draw(c, col, CGRectMake(0, 0, 10, 10), &opts);
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_PX_NEAR(im, 2, 5, 0x80008000, 1);        /* tint alpha 0.5: premultiplied green */
    ASSERT_PX_NEAR(im, 7, 5, 0x40004000, 1);        /* times the alpha 0.5 of the path */
    CGImageRelease(im);
    CGContextRelease(c);
    /* without the template flag the real colours: red */
    c = CGBitmapContextCreateARGB32(10, 10);
    pdficon_cg_draw(c, col, CGRectMake(0, 0, 10, 10), NULL);
    im = CGBitmapContextCreateImage(c);
    ASSERT_PX(im, 2, 5, 0xFFFF0000);
    CGImageRelease(im);
    CGContextRelease(c);
    pdficon_free(col);
    pdficon_free(ic);
}

static void test_pdfcg_replay_y_flip_and_unflipped_context(void) {
    /* a mark in the lower left of the PDF appears at the bottom left of the bitmap */
    CGImageRef im = render(10, 10, "", "0 0 0 rg 0 0 3 3 re f", 10, 10, 0);
    ASSERT_RECT(im, 0, 7, 3, 10, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 10, 7, 0);
    ASSERT_RECT(im, 3, 7, 10, 10, 0);
    CGImageRelease(im);
    /* the same in a context whose y axis points up (translate and flip the bitmap context) */
    pdficon_t *ic = parse_content(10, 10, "", "0 0 0 rg 0 0 3 3 re f");
    CGContextRef c = CGBitmapContextCreateARGB32(10, 10);
    CGContextTranslateCTM(c, 0, 10);
    CGContextScaleCTM(c, 1, -1);
    ASSERT_TRUE(!CGContextIsFlipped(c));
    pdficon_cg_draw(c, ic, CGRectMake(0, 0, 10, 10), NULL);
    im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 0, 7, 3, 10, 0xFF000000);
    ASSERT_RECT(im, 0, 0, 10, 7, 0);
    CGImageRelease(im);
    CGContextRelease(c);
    /* a destination which does not start at the origin */
    c = CGBitmapContextCreateARGB32(20, 20);
    pdficon_cg_draw(c, ic, CGRectMake(10, 10, 10, 10), NULL);
    im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 10, 17, 13, 20, 0xFF000000);
    int n, m;
    coverage(im, &n, &m);
    ASSERT_EQ(n, 9);
    CGImageRelease(im);
    CGContextRelease(c);
    pdficon_free(ic);
}

static void test_pdfcg_replay_scales_x_and_y_separately(void) {
    /* a 10 x 10 page, the left half filled, drawn into 20 x 10 and into 10 x 20 */
    pdficon_t *ic = parse_content(10, 10, "", "0 0 0 rg 0 0 5 10 re f");
    CGImageRef im = pdficon_cg_render_bitmap(ic, 20, 10, 0);
    ASSERT_EQ(CGImageGetWidth(im), 20);
    ASSERT_EQ(CGImageGetHeight(im), 10);
    ASSERT_RECT(im, 0, 0, 10, 10, 0xFF000000);
    ASSERT_RECT(im, 10, 0, 20, 10, 0);
    CGImageRelease(im);
    im = pdficon_cg_render_bitmap(ic, 10, 20, 0);
    ASSERT_EQ(CGImageGetHeight(im), 20);
    ASSERT_RECT(im, 0, 0, 5, 20, 0xFF000000);
    ASSERT_RECT(im, 5, 0, 10, 20, 0);
    CGImageRelease(im);
    /* a 20 x 10 page into 10 x 10: the page is squeezed */
    pdficon_free(ic);
    ic = parse_content(20, 10, "", "0 0 0 rg 0 0 10 10 re f");
    im = pdficon_cg_render_bitmap(ic, 10, 10, 0);
    ASSERT_RECT(im, 0, 0, 5, 10, 0xFF000000);
    ASSERT_RECT(im, 5, 0, 10, 10, 0);
    CGImageRelease(im);
    pdficon_free(ic);
}

static void test_pdfcg_replay_keeps_the_state_of_the_context(void) {
    pdficon_t *ic = parse_content(10, 10, "", "0 0 0 rg q 0 0 2 2 re W n 0 0 10 10 re f Q 0 0 0 rg 0 0 1 1 re W n 0 0 5 5 re f");
    CGContextRef c = CGBitmapContextCreateARGB32(10, 10);
    CGContextSetRGBFillColor(c, 0, 1, 0, 1);
    CGContextSetLineWidth(c, 3);
    pdficon_cg_draw(c, ic, CGRectMake(0, 0, 10, 10), NULL);
    /* the clip of the icon is gone and the colour of the caller is back */
    CGContextFillRect(c, CGRectMake(6, 6, 4, 4));
    CGImageRef im = CGBitmapContextCreateImage(c);
    ASSERT_RECT(im, 6, 6, 10, 10, 0xFF00FF00);
    CGImageRelease(im);
    CGContextRelease(c);
    pdficon_free(ic);
    /* NULL and degenerate arguments do nothing and do not crash */
    pdficon_cg_draw(NULL, NULL, CGRectMake(0, 0, 1, 1), NULL);
    ASSERT_TRUE(pdficon_cg_render_bitmap(NULL, 4, 4, 0) == NULL);
    ic = parse_content(10, 10, "", "0 0 0 rg 0 0 5 10 re f");
    ASSERT_TRUE(pdficon_cg_render_bitmap(ic, 0, 4, 0) == NULL);
    ASSERT_TRUE(pdficon_cg_render_bitmap(ic, 4, -1, 0) == NULL);
    pdficon_free(ic);
}

/* ---- the shipped icons ---- */

static const char *g_icon_names[] = {
    "btnBrowseTemplate", "btnKeyboardTemplate", "btnduplicateTemplate", "btnnextTemplate", "btnpauseTemplate",
    "btnplayTemplate", "btnprevTemplate", "btnstopTemplate", "bufferingTemplate", "iconAppearanceTemplate",
    "iconDSPTemplate", "iconGUISettingsTemplate", "iconLibraryTemplate", "iconNetworkTemplate",
    "iconPlaybackTemplate", "iconPluginsTemplate", "iconSoundTemplate",
};
#define NICONS (sizeof(g_icon_names) / sizeof(g_icon_names[0]))

static int is_text_icon(const char *name) {
    return strcmp(name, "iconDSPTemplate") == 0 || strcmp(name, "iconGUISettingsTemplate") == 0 ||
           strcmp(name, "iconNetworkTemplate") == 0 || strcmp(name, "iconPlaybackTemplate") == 0;
}

static const char *icons_dir(void) {
    static char dir[1024];
    static int found = -1;
    if (found >= 0) return found ? dir : NULL;
    const char *cand[] = { getenv("PDFICON_IMAGES_DIR"), "../../plugins/cocoaui/Images", "plugins/cocoaui/Images",
                           "Images", NULL };
    for (int i = 0; i < 4; i++) {
        if (!cand[i]) continue;
        char path[1200];
        snprintf(path, sizeof(path), "%s/btnplayTemplate.pdf", cand[i]);
        FILE *f = fopen(path, "rb");
        if (f) {
            fclose(f);
            snprintf(dir, sizeof(dir), "%s", cand[i]);
            found = 1;
            return dir;
        }
    }
    found = 0;
    return NULL;
}

static pdficon_t *load_icon(const char *name) {
    char path[1300];
    snprintf(path, sizeof(path), "%s/%s.pdf", icons_dir(), name);
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long len = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *buf = malloc((size_t)len + 1);
    pdficon_t *ic = NULL;
    if (buf && fread(buf, 1, (size_t)len, f) == (size_t)len) {
        pdficon_parse(buf, (size_t)len, &ic);
    }
    free(buf);
    fclose(f);
    return ic;
}

static void test_pdfcg_shipped_icons_render_non_empty_and_the_text_icons_blank(void) {
    if (!icons_dir()) SKIP_TEST("the directory of the PDF images was not found (set PDFICON_IMAGES_DIR)");
    static const int sizes[] = { 16, 32, 64 };
    int nonblank = 0, blank = 0;
    for (size_t i = 0; i < NICONS; i++) {
        pdficon_t *ic = load_icon(g_icon_names[i]);
        ASSERT_TRUE(ic != NULL);
        for (int s = 0; s < 3; s++) {
            for (int tmpl = 0; tmpl < 2; tmpl++) {
                CGImageRef im = pdficon_cg_render_bitmap(ic, sizes[s], sizes[s], tmpl);
                ASSERT_TRUE(im != NULL);
                ASSERT_EQ(CGImageGetWidth(im), sizes[s]);
                ASSERT_EQ(CGImageGetHeight(im), sizes[s]);
                int n, m;
                coverage(im, &n, &m);
                if (is_text_icon(g_icon_names[i])) {
                    if (n != 0) fprintf(stderr, "  %s at %d: %d pixels, expected blank\n", g_icon_names[i], sizes[s], n);
                    ASSERT_EQ(n, 0);
                    blank += s == 0 && tmpl == 0;
                } else {
                    if (n == 0) fprintf(stderr, "  %s at %d is empty\n", g_icon_names[i], sizes[s]);
                    ASSERT_TRUE(n > 0);
                    nonblank += s == 0 && tmpl == 0;
                    if (strcmp(g_icon_names[i], "btnKeyboardTemplate") == 0) {
                        /* the keycap has alpha 0.85: the largest alpha is 217 (0.85 * 255), never opaque */
                        if (m < 210 || m > 220) fprintf(stderr, "  btnKeyboard max alpha %d\n", m);
                        ASSERT_TRUE(m >= 210 && m <= 220);
                    } else if (sizes[s] >= 32) {
                        ASSERT_EQ(m, 255);
                    }
                }
                CGImageRelease(im);
            }
        }
        pdficon_free(ic);
    }
    ASSERT_EQ(nonblank, 13);
    ASSERT_EQ(blank, 4);
}

/* ---- a comparison with pdftocairo, when it exists ---- */

static int have_pdftocairo(void) {
    return system("pdftocairo -v >/dev/null 2>&1") == 0;
}

/* Our template bitmap (black, alpha) against `pdftocairo -png -transp -scale-to-x N -scale-to-y N`: the mean
   absolute difference of the alpha channels in 0..255. Returns -1 if it could not be made. */
static double compare_icon(const char *name, int size, const char *tmpdir, CGImageRef *ours_out,
                           cairo_surface_t **theirs_out) {
    pdficon_t *ic = load_icon(name);
    if (!ic) return -1;
    CGImageRef ours = pdficon_cg_render_bitmap(ic, size, size, 1);
    pdficon_free(ic);
    if (!ours) return -1;
    char cmd[2600];
    snprintf(cmd, sizeof(cmd),
             "pdftocairo -png -singlefile -transp -scale-to-x %d -scale-to-y %d '%s/%s.pdf' '%s/%s' >/dev/null 2>&1",
             size, size, icons_dir(), name, tmpdir, name);
    if (system(cmd) != 0) {
        CGImageRelease(ours);
        return -1;
    }
    char png[1300];
    snprintf(png, sizeof(png), "%s/%s.png", tmpdir, name);
    cairo_surface_t *theirs = cairo_image_surface_create_from_png(png);
    if (cairo_surface_status(theirs) != CAIRO_STATUS_SUCCESS ||
        cairo_image_surface_get_width(theirs) != size || cairo_image_surface_get_height(theirs) != size) {
        fprintf(stderr, "  %s: pdftocairo gave %dx%d\n", name, cairo_image_surface_get_width(theirs),
                cairo_image_surface_get_height(theirs));
        cairo_surface_destroy(theirs);
        CGImageRelease(ours);
        return -1;
    }
    double sum = 0;
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            sum += abs(PA(px(ours, x, y)) - PA(px(theirs, x, y)));
        }
    }
    if (ours_out) *ours_out = ours; else CGImageRelease(ours);
    if (theirs_out) *theirs_out = theirs; else cairo_surface_destroy(theirs);
    return sum / (size * size);
}

static void test_pdfcg_compare_with_pdftocairo_when_available(void) {
    if (!icons_dir()) SKIP_TEST("the directory of the PDF images was not found (set PDFICON_IMAGES_DIR)");
    if (!have_pdftocairo()) SKIP_TEST("pdftocairo is not installed");
    char tmpdir[] = "/tmp/pdfcgXXXXXX";
    ASSERT_TRUE(mkdtemp(tmpdir) != NULL);
    const char *sheet = getenv("PDFCG_SHEET_DIR");
    const int size = 64, cell = 72;
    cairo_surface_t *sheetS = NULL;
    cairo_t *sc = NULL;
    if (sheet) {
        sheetS = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)NICONS * cell, 3 * cell);
        sc = cairo_create(sheetS);
        cairo_set_source_rgb(sc, 0.5, 0.5, 0.5);
        cairo_paint(sc);
    }
    double worst = 0, total = 0;
    int count = 0;
    for (size_t i = 0; i < NICONS; i++) {
        CGImageRef ours = NULL;
        cairo_surface_t *theirs = NULL;
        double d = compare_icon(g_icon_names[i], size, tmpdir, &ours, &theirs);
        if (d < 0) {
            fprintf(stderr, "  %s: no comparison\n", g_icon_names[i]);
            g_current_test_failed = 1;
            return;
        }
        fprintf(stderr, "  pdftocairo %-24s mean |d alpha| at %dx%d = %.3f of 255%s\n", g_icon_names[i], size, size, d,
                is_text_icon(g_icon_names[i]) ? " (text icon, glyphs not drawn)" : "");
        if (!is_text_icon(g_icon_names[i])) {
            if (d > worst) worst = d;
            total += d;
            count++;
        }
        if (sc) {
            int ox = (int)i * cell + 4;
            /* row 0: ours (black, template mode) on grey; 1: pdftocairo; 2: |difference| as grey levels on black */
            cairo_set_source_surface(sc, ours, ox, 4);
            cairo_paint(sc);
            cairo_set_source_surface(sc, theirs, ox, cell + 4);
            cairo_paint(sc);
            cairo_set_source_rgb(sc, 0, 0, 0);
            cairo_rectangle(sc, ox, 2 * cell + 4, size, size);
            cairo_fill(sc);
            cairo_surface_t *diff = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, size, size);
            uint32_t *dd = (uint32_t *)cairo_image_surface_get_data(diff);
            for (int y = 0; y < size; y++) {
                for (int x = 0; x < size; x++) {
                    int a = abs(PA(px(ours, x, y)) - PA(px(theirs, x, y)));
                    dd[y * (cairo_image_surface_get_stride(diff) / 4) + x] = (uint32_t)(0xFF000000 | (a << 16) | (a << 8) | a);
                }
            }
            cairo_surface_mark_dirty(diff);
            cairo_set_source_surface(sc, diff, ox, 2 * cell + 4);
            cairo_paint(sc);
            cairo_surface_destroy(diff);
        }
        CGImageRelease(ours);
        cairo_surface_destroy(theirs);
    }
    fprintf(stderr, "  pdftocairo: %d icons, mean of the means %.3f, worst %.3f (alpha 0..255)\n", count, total / count,
            worst);
    if (sc) {
        char path[1300];
        snprintf(path, sizeof(path), "%s/pdf3-vs-pdftocairo.png", sheet);
        cairo_surface_write_to_png(sheetS, path);
        cairo_destroy(sc);
        cairo_surface_destroy(sheetS);
    }
    char cmd[1400];
    snprintf(cmd, sizeof(cmd), "rm -rf '%s'", tmpdir);
    if (system(cmd) != 0) fprintf(stderr, "  could not remove %s\n", tmpdir);
    /* the shapes must agree: a mean alpha difference of 1.5 of 255 over the whole 64 x 64 bitmap (a single pixel wide
       edge shifted by a fifth of a pixel would be about 1) */
    ASSERT_TRUE(worst < 4.0);
}

/* Writes pdf3-contact-sheet.png into PDFCG_SHEET_DIR (does nothing without it): the 17 icons at 64 px in template
   mode (black) and in colour mode on grey, then at 32 and 16 px (template), the sizes of the toolbar */
static void test_pdfcg_contact_sheet_is_written_on_request(void) {
    const char *dir = getenv("PDFCG_SHEET_DIR");
    if (!dir || !icons_dir()) return;
    const int cell = 72;
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)NICONS * cell, 3 * cell);
    cairo_t *c = cairo_create(s);
    cairo_set_source_rgb(c, 0.6, 0.6, 0.6);
    cairo_paint(c);
    for (size_t i = 0; i < NICONS; i++) {
        pdficon_t *ic = load_icon(g_icon_names[i]);
        ASSERT_TRUE(ic != NULL);
        int ox = (int)i * cell + 4;
        CGImageRef t64 = pdficon_cg_render_bitmap(ic, 64, 64, 1);
        CGImageRef c64 = pdficon_cg_render_bitmap(ic, 64, 64, 0);
        CGImageRef t32 = pdficon_cg_render_bitmap(ic, 32, 32, 1);
        CGImageRef t16 = pdficon_cg_render_bitmap(ic, 16, 16, 1);
        cairo_set_source_surface(c, t64, ox, 4);
        cairo_paint(c);
        cairo_set_source_surface(c, c64, ox, cell + 4);
        cairo_paint(c);
        cairo_set_source_surface(c, t32, ox, 2 * cell + 4);
        cairo_paint(c);
        cairo_set_source_surface(c, t16, ox + 40, 2 * cell + 4);
        cairo_paint(c);
        CGImageRelease(t64);
        CGImageRelease(c64);
        CGImageRelease(t32);
        CGImageRelease(t16);
        pdficon_free(ic);
    }
    char path[1300];
    snprintf(path, sizeof(path), "%s/pdf3-contact-sheet.png", dir);
    ASSERT_EQ(cairo_surface_write_to_png(s, path), CAIRO_STATUS_SUCCESS);
    cairo_destroy(c);
    cairo_surface_destroy(s);
}

void run_pdfcg_tests(void) {
    RUN_TEST(test_pdfcg_bitmap_context_and_image);
    RUN_TEST(test_pdfcg_path_fill_and_begin_path);
    RUN_TEST(test_pdfcg_curve_to_point);
    RUN_TEST(test_pdfcg_eofill_and_draw_path_modes);
    RUN_TEST(test_pdfcg_clip_and_eoclip);
    RUN_TEST(test_pdfcg_alpha_and_separate_colours_with_save_restore);
    RUN_TEST(test_pdfcg_line_cap_join_miter_and_dash);
    RUN_TEST(test_pdfcg_line_dash_rejects_nonsense);
    RUN_TEST(test_pdfcg_replay_rect_covers_exact_pixels_at_1x_and_2x);
    RUN_TEST(test_pdfcg_replay_colours_and_alpha);
    RUN_TEST(test_pdfcg_replay_even_odd_hole_and_nonzero);
    RUN_TEST(test_pdfcg_replay_nested_clips_intersect);
    RUN_TEST(test_pdfcg_replay_stroke_width_and_dash);
    RUN_TEST(test_pdfcg_replay_round_cap_and_curve);
    RUN_TEST(test_pdfcg_replay_template_mode_gives_tint_with_alpha);
    RUN_TEST(test_pdfcg_replay_y_flip_and_unflipped_context);
    RUN_TEST(test_pdfcg_replay_scales_x_and_y_separately);
    RUN_TEST(test_pdfcg_replay_keeps_the_state_of_the_context);
    RUN_TEST(test_pdfcg_shipped_icons_render_non_empty_and_the_text_icons_blank);
    RUN_TEST(test_pdfcg_compare_with_pdftocairo_when_available);
    RUN_TEST(test_pdfcg_contact_sheet_is_written_on_request);
}
