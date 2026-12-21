/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A stroked PDF icon drawn into a rectangle of a different aspect: the pen is stretched with the geometry, as
 * CoreGraphics does (an elliptical pen), not drawn with the average of the two scales. The expected widths are
 * measured on macOS with real AppKit (NSImage from the same PDF, drawn with drawInRect: into an NSBitmapImageRep, the
 * alpha coverage summed along a row and a column):
 *
 *   20 x 20 page, "2 w": a vertical line x = 5 and a horizontal line y = 15
 *                    vertical line, across x   horizontal line, across y
 *     into 40 x 40            4.0                      4.0
 *     into 80 x 40            8.0                      4.0
 *     into 40 x 80            4.0                      8.0
 *   dashes [4 2] on a horizontal line into 80 x 40: 16 on, 8 off (the dash lengths are stretched too).
 *
 * Only CoreGraphics and the pdficon replay, over the caller's pixels, so it runs on every backend (GTK3, GTK4,
 * Windows). The tolerance is one pixel. Suite "pdfstroke" (--suite=pdfstroke).
 */
#import <Cocoa/Cocoa.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../ApeKitten/PDF/pdficon_cg.h"
#include "test_harness.h"

#define PREMULTIPLIED ((uint32_t)kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little)

/* A one page PDF (page w x h points) with the content stream; malloc'ed */
static uint8_t *stroke_make_pdf(double w, double h, const char *content, size_t *len) {
    size_t cap = strlen(content) + 2048;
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
                          "3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 4 0 R >>\nendobj\n");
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

/* The icon of the content, drawn into pw x ph pixels; the alpha of each pixel (0..255, rows top down) is in the
   malloc'ed result. NULL when the icon could not be made. */
static uint8_t *stroke_render(const char *content, int pw, int ph) {
    size_t len;
    uint8_t *pdf = stroke_make_pdf(20, 20, content, &len);
    pdficon_t *icon = NULL;
    pdficon_status status = pdficon_parse(pdf, len, &icon);
    free(pdf);
    if (status != PDFICON_OK) {
        fprintf(stderr, "  parse failed: %s\n", pdficon_status_string(status));
        return NULL;
    }
    uint32_t *pixels = calloc((size_t)pw * ph, 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, pw, ph, 8, (size_t)pw * 4, space, PREMULTIPLIED);
    CGColorSpaceRelease(space);
    uint8_t *alpha = NULL;
    if (ctx) {
        pdficon_cg_draw(ctx, icon, CGRectMake(0, 0, pw, ph), NULL);
        alpha = malloc((size_t)pw * ph);
        for (int i = 0; i < pw * ph; i++) {
            alpha[i] = (uint8_t)(pixels[i] >> 24);
        }
        CGContextRelease(ctx);
    }
    free(pixels);
    pdficon_free(icon);
    return alpha;
}

/* The summed coverage (alpha / 255) of the row y over [x0, x1) */
static double row_coverage(const uint8_t *a, int pw, int y, int x0, int x1) {
    double sum = 0;
    for (int x = x0; x < x1; x++) {
        sum += a[y * pw + x] / 255.0;
    }
    return sum;
}

/* The summed coverage of the column x over all rows */
static double column_coverage(const uint8_t *a, int pw, int ph, int x) {
    double sum = 0;
    for (int y = 0; y < ph; y++) {
        sum += a[y * pw + x] / 255.0;
    }
    return sum;
}

/* A vertical line at x = 5 (y 2..18) and a horizontal one at y = 15 (x 10..17), both 2 wide: they do not touch, and
   the row through the middle only meets the vertical one, the column at 70% of the width only the horizontal one */
#define STROKE_LINES "0 0 0 RG 2 w 0 J 5 2 m 5 18 l S 10 15 m 17 15 l S"

static int check_widths(int pw, int ph, double across_x, double across_y) {
    uint8_t *a = stroke_render(STROKE_LINES, pw, ph);
    if (!a) return 0;
    double vertical = row_coverage(a, pw, ph / 2, 0, pw * 2 / 5);
    double horizontal = column_coverage(a, pw, ph, pw * 7 / 10);
    free(a);
    int ok = fabs(vertical - across_x) <= 1.0 && fabs(horizontal - across_y) <= 1.0;
    if (!ok) {
        fprintf(stderr, "  %dx%d: vertical line is %.2f px wide (expected %.1f), horizontal line is %.2f px thick "
                        "(expected %.1f)\n", pw, ph, vertical, across_x, horizontal, across_y);
    }
    return ok;
}

static void test_pdfstroke_square_keeps_the_width(void) {
    ASSERT_TRUE(check_widths(40, 40, 4.0, 4.0));
}

static void test_pdfstroke_wide_rect_stretches_the_pen_in_x(void) {
    /* 2:1: the vertical line is 8 wide, the horizontal one stays 4 thick; the average (6, 6) fails both */
    ASSERT_TRUE(check_widths(80, 40, 8.0, 4.0));
}

static void test_pdfstroke_tall_rect_stretches_the_pen_in_y(void) {
    ASSERT_TRUE(check_widths(40, 80, 4.0, 8.0));
}

static void test_pdfstroke_dashes_are_stretched_with_the_pen(void) {
    /* [4 2] on a line along x, into 80 x 40: 16 pixels on, 8 off, starting at the left edge */
    uint8_t *a = stroke_render("0 0 0 RG 2 w [4 2] 0 d 0 10 m 20 10 l S", 80, 40);
    ASSERT_TRUE(a != NULL);
    int y = 20;
    double on = row_coverage(a, 80, y, 0, 16), gap = row_coverage(a, 80, y, 17, 23), on2 = row_coverage(a, 80, y, 25, 39);
    double gap2 = row_coverage(a, 80, y, 41, 47);
    free(a);
    ASSERT_DOUBLE_EQ(on, 16.0, 1.0);
    ASSERT_DOUBLE_EQ(gap, 0.0, 1.0);
    ASSERT_DOUBLE_EQ(on2, 14.0, 1.0);
    ASSERT_DOUBLE_EQ(gap2, 0.0, 1.0);
}

static void test_pdfstroke_hairline_does_not_stretch(void) {
    /* a line of width 0 is one unit wide whatever the aspect: no thicker than 2 px across x in a 4:1 rect */
    uint8_t *a = stroke_render("0 0 0 RG 0 w 5 2 m 5 18 l S", 80, 20);
    ASSERT_TRUE(a != NULL);
    double across = row_coverage(a, 80, 10, 0, 40);
    free(a);
    ASSERT_TRUE(across > 0.4 && across <= 2.0);
}

void run_pdfstroke_tests(void) {
    RUN_TEST(test_pdfstroke_square_keeps_the_width);
    RUN_TEST(test_pdfstroke_wide_rect_stretches_the_pen_in_x);
    RUN_TEST(test_pdfstroke_tall_rect_stretches_the_pen_in_y);
    RUN_TEST(test_pdfstroke_dashes_are_stretched_with_the_pen);
    RUN_TEST(test_pdfstroke_hairline_does_not_stretch);
}
