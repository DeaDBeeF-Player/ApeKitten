/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The single line run primitives of the text backend (suite "text_runs"; --suite=text_runs, part of the Windows test
 * program too): _crb_font_metrics, _crb_text_measure_run and _crb_text_draw_run of backend/_crb_text.h, which the shared
 * layout of attributed strings uses. The relations are asserted, not the metrics of one font: the fonts differ between
 * the backends. The drawing is checked on the pixels of a bitmap context (y axis down, as the contract of the
 * backend says): the glyphs of a letter without a descender end exactly at the baseline.
 * CR_TEST_SHOTS (a folder): text-runs-on-one-baseline-<backend>.png, runs of two sizes, a colour and a bold one,
 * enlarged, is written there.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/backend/_crb_text.h"
#ifdef _WIN32
#import "win32/test_png.h"
#else
#import "gtk_test_helpers.h"
#endif
#include <stdlib.h>
#include <string.h>

enum { CanvasW = 160, CanvasH = 80 };

typedef struct {
    CGContextRef context;
    uint32_t *pixels;
    int scale;
} Canvas;

/* White, with the origin at the top left and y pointing down, at `scale` pixels per point */
static Canvas canvas_make(int scale) {
    Canvas c;
    c.scale = scale;
    c.pixels = calloc((size_t)CanvasW * CanvasH, 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    c.context = CGBitmapContextCreate(c.pixels, CanvasW, CanvasH, 8, CanvasW * 4, space,
                                      (uint32_t)kCGImageAlphaNoneSkipFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(c.context, 1, 1, 1, 1);
    CGContextFillRect(c.context, CGRectMake(0, 0, CanvasW, CanvasH));
    CGContextTranslateCTM(c.context, 0, CanvasH);
    CGContextScaleCTM(c.context, scale, -scale);
    return c;
}

static void canvas_free(Canvas c) {
    CGContextRelease(c.context);
    free(c.pixels);
}

static uint32_t canvas_pixel(Canvas c, int x, int y) {
    if (x < 0 || y < 0 || x >= CanvasW || y >= CanvasH) return 0xffffff;
    return c.pixels[(size_t)y * CanvasW + (size_t)x] & 0xffffff;
}

/* The pixels which are mostly ink (darker than half on at least one channel against white) */
static int is_ink(uint32_t p) {
    return ((p >> 16) & 255) < 128 || ((p >> 8) & 255) < 128 || (p & 255) < 128;
}

static int canvas_has_ink(Canvas c) {
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) {
            if (canvas_pixel(c, x, y) != 0xffffff) return 1;
        }
    }
    return 0;
}

/* The rows of the ink: first and last (-1 for none) */
static void ink_rows(Canvas c, int *top, int *bottom) {
    *top = *bottom = -1;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) {
            if (is_ink(canvas_pixel(c, x, y))) {
                if (*top < 0) *top = y;
                *bottom = y;
                break;
            }
        }
    }
}

static NSString *family(void) {
    return [NSFont systemFontOfSize:13].fontName;
}

static const CGFloat kBlack[4] = { 0, 0, 0, 1 };

static void draw(Canvas c, CGFloat x, CGFloat baseline, CGFloat size, BOOL bold, const CGFloat rgba[4],
                 const char *text) {
    _crb_text_draw_run(c.context, x, baseline, family(), size, bold, rgba, text, text ? strlen(text) : 0);
}

static CGFloat measure(CGFloat size, BOOL bold, const char *text) {
    return _crb_text_measure_run(family(), size, bold, text, text ? strlen(text) : 0);
}

static void test_text_runs_metrics_make_sense(void) {
    CGFloat a10, d10, l10, a20, d20, l20, ab, db, lb;
    _crb_font_metrics(family(), 10, NO, &a10, &d10, &l10);
    _crb_font_metrics(family(), 20, NO, &a20, &d20, &l20);
    _crb_font_metrics(family(), 20, YES, &ab, &db, &lb);
    ASSERT_TRUE(a10 > 0 && a20 > 0);
    ASSERT_TRUE(d10 >= 0 && d20 >= 0 && l10 >= 0 && l20 >= 0 && db >= 0 && lb >= 0);
    ASSERT_TRUE(a20 > a10);
    ASSERT_TRUE(a20 + d20 > a10 + d10);
    ASSERT_TRUE(a20 < 40 && a20 > 8);        /* about the size of the font */
    ASSERT_TRUE(a20 + d20 + l20 < 40);
    ASSERT_TRUE(ab > 0);
    /* the pointers are optional */
    _crb_font_metrics(family(), 20, NO, NULL, NULL, NULL);
    CGFloat only = -1;
    _crb_font_metrics(family(), 20, NO, &only, NULL, NULL);
    ASSERT_DOUBLE_EQ(only, a20, 0.001);
}

static void test_text_runs_measure_grows_with_size_and_bold(void) {
    const char *text = "Hamburgefonstiv";
    CGFloat w12 = measure(12, NO, text), w24 = measure(24, NO, text), bold = measure(16, YES, text);
    ASSERT_TRUE(w12 > 20);
    ASSERT_TRUE(w24 > w12 * 1.6 && w24 < w12 * 2.4);
    ASSERT_TRUE(bold >= measure(16, NO, text) - 0.5);
}

static void test_text_runs_measure_adds_up(void) {
    /* digits have no kerning: the runs add up to the whole to within rounding */
    CGFloat whole = measure(16, NO, "1234567890");
    CGFloat parts = measure(16, NO, "12345") + measure(16, NO, "67890");
    ASSERT_DOUBLE_EQ(whole, parts, 1.5);
    CGFloat pieces = 0;
    for (const char *p = "0123456789"; *p; p++) pieces += measure(16, NO, (char[]){ *p, 0 });
    ASSERT_DOUBLE_EQ(measure(16, NO, "0123456789"), pieces, 4.0);
    /* a different size and bold */
    CGFloat boldWhole = measure(11, YES, "2024-12-21");
    CGFloat boldParts = measure(11, YES, "2024") + measure(11, YES, "-12") + measure(11, YES, "-21");
    ASSERT_DOUBLE_EQ(boldWhole, boldParts, 2.5);
}

static void test_text_runs_measure_includes_spaces(void) {
    CGFloat plain = measure(16, NO, "ab");
    CGFloat trailing = measure(16, NO, "ab   ");
    ASSERT_TRUE(trailing > plain + 6);
    CGFloat spaces = measure(16, NO, "    ");
    ASSERT_TRUE(spaces > 8);
    ASSERT_DOUBLE_EQ(measure(16, NO, " "), measure(16, NO, "  ") / 2, 1.5);
    /* leading spaces too */
    ASSERT_TRUE(measure(16, NO, "  ab") > plain + 6);
}

static void test_text_runs_empty_run(void) {
    ASSERT_DOUBLE_EQ(measure(16, NO, ""), 0, 0.0001);
    ASSERT_DOUBLE_EQ(_crb_text_measure_run(family(), 16, NO, NULL, 0), 0, 0.0001);
    ASSERT_DOUBLE_EQ(_crb_text_measure_run(family(), 16, NO, "abc", 0), 0, 0.0001);
    Canvas c = canvas_make(1);
    draw(c, 10, 40, 16, NO, kBlack, "");
    draw(c, 10, 40, 16, NO, kBlack, NULL);
    int blank = !canvas_has_ink(c);
    canvas_free(c);
    ASSERT_TRUE(blank);
}

static void test_text_runs_space_only_run(void) {
    ASSERT_TRUE(measure(16, NO, " ") > 1);
    Canvas c = canvas_make(1);
    draw(c, 10, 40, 16, NO, kBlack, "   ");
    int blank = !canvas_has_ink(c);
    canvas_free(c);
    ASSERT_TRUE(blank);
}

/* The bottom of an 'H' is the baseline: the last row of ink is the row above the line y = baseline */
static void check_baseline(CGFloat size, int baseline, int scale) {
    Canvas c = canvas_make(scale);
    draw(c, 10, baseline, size, NO, kBlack, "HHH");
    int top, bottom;
    ink_rows(c, &top, &bottom);
    canvas_free(c);
    int want = baseline * scale - 1;
    if (bottom < 0 || abs(bottom - want) > (scale > 1 ? 1 : 0)) {
        fprintf(stderr, "  FAIL %s:%d: size %g baseline %d scale %d: ink rows %d to %d, bottom expected %d\n", __FILE__,
                __LINE__, size, baseline, scale, top, bottom, want);
        g_current_test_failed = 1;
        return;
    }
    /* the capitals are taller than half the font and not taller than its ascent */
    CGFloat ascent;
    _crb_font_metrics(family(), size, NO, &ascent, NULL, NULL);
    int height = bottom - top + 1;
    if (!(height > size * scale * 0.45) || !(height <= (ascent + 1) * scale)) {
        fprintf(stderr, "  FAIL %s:%d: size %g: ink height %d, ascent %g\n", __FILE__, __LINE__, size, height, ascent);
        g_current_test_failed = 1;
    }
}

static void test_text_runs_baseline_is_exact_at_14(void) {
    check_baseline(14, 30, 1);
}

static void test_text_runs_baseline_is_exact_at_28(void) {
    check_baseline(28, 50, 1);
}

static void test_text_runs_baseline_is_exact_at_two_sizes_and_places(void) {
    check_baseline(20, 25, 1);
    if (g_current_test_failed) return;
    check_baseline(11, 61, 1);
}

static void test_text_runs_baseline_at_scale_2(void) {
    check_baseline(14, 20, 2);
}

static void test_text_runs_baseline_of_bold_and_other_run_agree(void) {
    /* runs of different sizes and weights on one baseline share the bottom of their capitals */
    Canvas c = canvas_make(1);
    draw(c, 4, 50, 12, NO, kBlack, "H");
    draw(c, 40, 50, 30, YES, kBlack, "H");
    int bottomSmall = -1, bottomBig = -1;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < 30; x++) if (is_ink(canvas_pixel(c, x, y))) bottomSmall = y;
        for (int x = 40; x < 80; x++) if (is_ink(canvas_pixel(c, x, y))) bottomBig = y;
    }
    canvas_free(c);
    ASSERT_EQ(bottomSmall, 49);
    ASSERT_EQ(bottomBig, 49);
}

static void test_text_runs_x_is_the_left_end(void) {
    Canvas c = canvas_make(1);
    draw(c, 30, 40, 20, NO, kBlack, "H");
    int left = -1, right = -1;
    for (int x = 0; x < CanvasW; x++) {
        for (int y = 0; y < CanvasH; y++) {
            if (is_ink(canvas_pixel(c, x, y))) {
                if (left < 0) left = x;
                right = x;
                break;
            }
        }
    }
    CGFloat width = measure(20, NO, "H");
    canvas_free(c);
    ASSERT_TRUE(left >= 30 && left <= 34);
    ASSERT_TRUE(right <= 30 + width + 1);
}

static void test_text_runs_colour_and_alpha(void) {
    const CGFloat red[4] = { 1, 0, 0, 1 };
    Canvas c = canvas_make(1);
    draw(c, 10, 50, 30, YES, red, "H");
    int solid = 0;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) {
            uint32_t p = canvas_pixel(c, x, y);
            if (((p >> 16) & 255) > 240 && ((p >> 8) & 255) < 20 && (p & 255) < 20) solid++;
        }
    }
    canvas_free(c);
    ASSERT_TRUE(solid > 20);

    /* half transparent black on white is grey in the middle of a stem */
    const CGFloat half[4] = { 0, 0, 0, 0.5 };
    c = canvas_make(1);
    draw(c, 10, 50, 30, YES, half, "H");
    int grey = 0, dark = 0;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) {
            uint32_t p = canvas_pixel(c, x, y);
            int g = (p >> 8) & 255;
            if (g > 100 && g < 160) grey++;
            if (g < 90) dark++;
        }
    }
    canvas_free(c);
    ASSERT_TRUE(grey > 20);
    ASSERT_EQ(dark, 0);
}

static void test_text_runs_context_alpha_applies(void) {
    Canvas c = canvas_make(1);
    CGContextSetAlpha(c.context, 0.5);
    draw(c, 10, 50, 30, YES, kBlack, "H");
    int dark = 0, grey = 0;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) {
            int g = (canvas_pixel(c, x, y) >> 8) & 255;
            if (g < 90) dark++;
            if (g > 100 && g < 160) grey++;
        }
    }
    canvas_free(c);
    ASSERT_EQ(dark, 0);
    ASSERT_TRUE(grey > 20);
}

static void test_text_runs_utf8_runs(void) {
    const char *cyrillic = "\xD0\x9F\xD1\x80\xD0\xB8\xD0\xB2\xD0\xB5\xD1\x82"; /* Привет */
    ASSERT_TRUE(measure(16, NO, cyrillic) > 20);
    Canvas c = canvas_make(1);
    draw(c, 10, 40, 16, NO, kBlack, cyrillic);
    int ink = canvas_has_ink(c);
    canvas_free(c);
    ASSERT_TRUE(ink);
    /* two runs add up (no kerning in the capital + digit pair) */
    ASSERT_DOUBLE_EQ(measure(16, NO, "\xD0\x9F\xD1\x80\xD0\xB8"), measure(16, NO, "\xD0\x9F") + measure(16, NO, "\xD1\x80\xD0\xB8"),
                     3.0);
    const char *emoji = "\xF0\x9F\x98\x80"; /* U+1F600 */
    ASSERT_TRUE(measure(16, NO, emoji) > 0);
    c = canvas_make(1);
    draw(c, 10, 40, 16, NO, kBlack, emoji);
    canvas_free(c);
    /* a byte count which ends inside a character, and invalid bytes, do not crash */
    CGFloat cut = _crb_text_measure_run(family(), 16, NO, cyrillic, 3);
    CGFloat invalid = _crb_text_measure_run(family(), 16, NO, "\xFF\xFE" "ab", 4);
    c = canvas_make(1);
    _crb_text_draw_run(c.context, 10, 40, family(), 16, NO, kBlack, cyrillic, 3);
    _crb_text_draw_run(c.context, 10, 40, family(), 16, NO, kBlack, "\xFF\xFE" "ab", 4);
    canvas_free(c);
    /* the characters which are whole are all there */
    ASSERT_TRUE(cut >= measure(16, NO, "\xD0\x9F") - 0.5);
    ASSERT_TRUE(invalid >= measure(16, NO, "ab") - 0.5);
#ifndef _WIN32
    /* a question mark stands for each of the bytes (Pango, which warns about them, does not see them) */
    ASSERT_DOUBLE_EQ(cut, measure(16, NO, "\xD0\x9F?"), 0.001);
    ASSERT_DOUBLE_EQ(invalid, measure(16, NO, "??ab"), 0.001);
#endif
}

/* The two characters around a text from right to left take no room, and x is its left end too. (The container of GTK has no
   Hebrew font: the letters are boxes with their numbers there, which are ink as well.) */
static void test_text_runs_from_right_to_left(void) {
    const char *letters = "\xD7\x94\xD7\x94", *embedded = "\xE2\x80\xAB" "\xD7\x94\xD7\x94" "\xE2\x80\xAC";
    CGFloat width = measure(20, NO, letters);
    ASSERT_TRUE(width > 8);
    ASSERT_DOUBLE_EQ(measure(20, NO, embedded), width, 0.5);
    Canvas c = canvas_make(1);
    draw(c, 30, 40, 20, NO, kBlack, embedded);
    int left = -1, right = -1;
    for (int x = 0; x < CanvasW; x++) {
        for (int y = 0; y < CanvasH; y++) {
            if (!is_ink(canvas_pixel(c, x, y))) continue;
            if (left < 0) left = x;
            right = x;
            break;
        }
    }
    canvas_free(c);
    ASSERT_TRUE(left >= 30 && left <= 34);
    ASSERT_TRUE(right >= 30 + width - 5 && right <= 30 + width + 1);
}

static void test_text_runs_byte_length_limits_the_run(void) {
    ASSERT_DOUBLE_EQ(_crb_text_measure_run(family(), 16, NO, "1234567890", 5), measure(16, NO, "12345"), 0.001);
}

static void test_text_runs_very_long_run(void) {
    size_t n = 20000;
    char *text = malloc(n + 1);
    memset(text, 'a', n);
    text[n] = 0;
    CGFloat w = _crb_text_measure_run(family(), 12, NO, text, n);
    ASSERT_TRUE(w > n * 3);
    Canvas c = canvas_make(1);
    _crb_text_draw_run(c.context, -1000, 40, family(), 12, NO, kBlack, text, n);
    int ink = canvas_has_ink(c);
    canvas_free(c);
    free(text);
    ASSERT_TRUE(ink);
}

static void test_text_runs_ink_is_within_the_metrics(void) {
    /* the top of a capital is below baseline - ascent, the descender of a 'p' above baseline + descent + 1 */
    CGFloat ascent, descent;
    _crb_font_metrics(family(), 24, NO, &ascent, &descent, NULL);
    Canvas c = canvas_make(1);
    draw(c, 10, 50, 24, NO, kBlack, "Hpg");
    int top, bottom;
    ink_rows(c, &top, &bottom);
    canvas_free(c);
    ASSERT_TRUE(top >= 50 - ascent - 1.5);
    ASSERT_TRUE(bottom > 50);
    ASSERT_TRUE(bottom <= 50 + descent + 1.5);
}

static void test_text_runs_unaffected_by_the_state_of_the_context(void) {
    Canvas c = canvas_make(1);
    CGContextSaveGState(c.context);
    draw(c, 10, 40, 16, NO, kBlack, "H");
    CGContextRestoreGState(c.context);
    /* the fill colour set before is not changed by a run drawn */
    CGContextSetRGBFillColor(c.context, 0, 1, 0, 1);
    draw(c, 40, 40, 16, NO, kBlack, "H");
    CGContextFillRect(c.context, CGRectMake(100, 10, 10, 10));
    uint32_t p = canvas_pixel(c, 105, 15);
    canvas_free(c);
    ASSERT_EQ(p, 0x00ff00);
}

/* A picture: runs of two sizes, a colour and a bold one on one baseline, with the baseline marked */
static void test_picture_of_text_runs(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    enum { Zoom = 4 };
    Canvas c = canvas_make(1);
    const CGFloat blue[4] = { 0.1, 0.2, 0.9, 1 };
    CGContextSetRGBFillColor(c.context, 1, 0.8, 0.8, 1);
    CGContextFillRect(c.context, CGRectMake(0, 49, CanvasW, 1)); /* the row above the baseline y = 50 */
    CGFloat x = 4;
    struct { CGFloat size; BOOL bold; const CGFloat *rgba; const char *text; } runs[] = {
        { 12, NO, kBlack, "Small " }, { 24, NO, kBlack, "Large " }, { 16, YES, blue, "Bold " }, { 16, NO, kBlack, "H1234" },
    };
    for (size_t i = 0; i < sizeof(runs) / sizeof(runs[0]); i++) {
        draw(c, x, 50, runs[i].size, runs[i].bold, runs[i].rgba, runs[i].text);
        x += measure(runs[i].size, runs[i].bold, runs[i].text);
    }
    uint32_t *out = malloc((size_t)CanvasW * Zoom * CanvasH * Zoom * 4);
    for (int y = 0; y < CanvasH * Zoom; y++) {
        for (int xx = 0; xx < CanvasW * Zoom; xx++) {
            out[(size_t)y * CanvasW * Zoom + (size_t)xx] = c.pixels[(size_t)(y / Zoom) * CanvasW + (size_t)(xx / Zoom)] | 0xff000000;
        }
    }
#ifdef _WIN32
    NSString *path = [NSString stringWithFormat:@"%s/text-runs-on-one-baseline-windows.png", folder];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef big = CGBitmapContextCreate(out, CanvasW * Zoom, CanvasH * Zoom, 8, CanvasW * Zoom * 4, space,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(big);
    NSData *data = png_data(image);
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(big);
#else
    NSString *path = [NSString stringWithFormat:@"%s/text-runs-on-one-baseline-gtk%d.png", folder, CR_GTK];
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)out, CAIRO_FORMAT_RGB24, CanvasW * Zoom,
                                                              CanvasH * Zoom, CanvasW * Zoom * 4);
    cairo_surface_write_to_png(s, path.UTF8String);
    cairo_surface_destroy(s);
#endif
    free(out);
    canvas_free(c);
}

void run_text_runs_tests(void) {
    RUN_TEST(test_text_runs_metrics_make_sense);
    RUN_TEST(test_text_runs_measure_grows_with_size_and_bold);
    RUN_TEST(test_text_runs_measure_adds_up);
    RUN_TEST(test_text_runs_measure_includes_spaces);
    RUN_TEST(test_text_runs_empty_run);
    RUN_TEST(test_text_runs_space_only_run);
    RUN_TEST(test_text_runs_baseline_is_exact_at_14);
    RUN_TEST(test_text_runs_baseline_is_exact_at_28);
    RUN_TEST(test_text_runs_baseline_is_exact_at_two_sizes_and_places);
    RUN_TEST(test_text_runs_baseline_at_scale_2);
    RUN_TEST(test_text_runs_baseline_of_bold_and_other_run_agree);
    RUN_TEST(test_text_runs_x_is_the_left_end);
    RUN_TEST(test_text_runs_colour_and_alpha);
    RUN_TEST(test_text_runs_context_alpha_applies);
    RUN_TEST(test_text_runs_utf8_runs);
    RUN_TEST(test_text_runs_from_right_to_left);
    RUN_TEST(test_text_runs_byte_length_limits_the_run);
    RUN_TEST(test_text_runs_very_long_run);
    RUN_TEST(test_text_runs_ink_is_within_the_metrics);
    RUN_TEST(test_text_runs_unaffected_by_the_state_of_the_context);
    RUN_TEST(test_picture_of_text_runs);
}
