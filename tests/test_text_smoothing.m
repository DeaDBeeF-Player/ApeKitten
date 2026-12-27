/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * How text is smoothed (suite "text_smoothing"; --suite=text_smoothing, part of the Windows test program too): text
 * follows the system's setting, off, grey or LCD (ClearType), and the flags of the graphics state
 * (CGContextSetShouldAntialias, CGContextSetShouldSmoothFonts and the others) can take away from it. Checked on the
 * pixels (tests/render_view.h): without smoothing the edges of the glyphs are fully on or off, grey smoothing has no
 * colour (R = G = B on a neutral background), LCD smoothing has colour fringes. The setting is chosen through what a
 * program of the system has: on Windows the test hook of the backend (a test of its own changes the system's setting
 * in the session, SystemParametersInfo), on GTK the properties of GtkSettings (the xft settings).
 * CR_TEST_SHOTS (a folder): text-smoothing-modes-<backend>.png, the same text in the three modes, enlarged, is written
 * there.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32.h"
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif
#include "render_view.h"
#include <stdlib.h>

enum { SmoothOff = 0, SmoothGray = 1, SmoothLCD = 2 };

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

static void set_smoothing(int mode) {
#ifdef _WIN32
    _cr_win32_text_smoothing_override(mode);
#else
    GtkSettings *s = gtk_settings_get_default();
    if (g_object_class_find_property(G_OBJECT_GET_CLASS(s), "gtk-font-rendering")) {
        g_object_set(s, "gtk-font-rendering", 1 /* manual: the xft settings count */, NULL);
    }
    g_object_set(s, "gtk-xft-antialias", mode == SmoothOff ? 0 : 1, "gtk-xft-rgba", mode == SmoothLCD ? "rgb" : "none",
                 NULL);
#endif
}

/* What the other tests have: grey smoothing */
static void restore_smoothing(void) {
    set_smoothing(SmoothGray);
}

/* A line of text, black on white, drawn the way a program draws it */
@interface CRSmoothView : NSView {
@public
    BOOL noAntialias, noSmoothing, disallowAntialias, disallowSmoothing;
    int draws;
}
@end

@implementation CRSmoothView
- (void)drawRect:(NSRect)dirtyRect {
    draws++;
    [[NSColor whiteColor] setFill];
    [NSBezierPath fillRect:self.bounds];
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (noAntialias) CGContextSetShouldAntialias(cg, false);
    if (noSmoothing) CGContextSetShouldSmoothFonts(cg, false);
    if (disallowAntialias) CGContextSetAllowsAntialiasing(cg, false);
    if (disallowSmoothing) CGContextSetAllowsFontSmoothing(cg, false);
    NSDictionary *attributes = @{ NSFontAttributeName : [NSFont systemFontOfSize:16],
                                  NSForegroundColorAttributeName : [NSColor blackColor] };
    [@"Hamburgefonstiv 0123 ilm" drawAtPoint:NSMakePoint(4, 4) withAttributes:attributes];
}
@end

typedef struct {
    int ink;       /* pixels which are not the background */
    int stray;     /* neither the background nor the colour of the text: an edge of a glyph smoothed */
    int coloured;  /* R, G and B differ */
} Stats;

static Stats stats_of(CRRender r) {
    Stats s = { 0, 0, 0 };
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            unsigned p = render_pixel(r, x, y);
            if (p == 0xffffff) continue;
            s.ink++;
            if (p != 0x000000) s.stray++;
            int red = (p >> 16) & 255, green = (p >> 8) & 255, blue = p & 255;
            if (red != green || green != blue) s.coloured++;
        }
    }
    return s;
}

static NSWindow *show(CRSmoothView *view) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

static CRSmoothView *new_view(void) {
    return [[CRSmoothView alloc] initWithFrame:NSMakeRect(0, 0, 200, 28)];
}

#ifdef _WIN32
/* What the last text drawn was asked for, to be compared with what the test expects */
static int g_drawn = -2;
#endif

static Stats render_with(int mode, CRSmoothView *view, NSWindow *window) {
    set_smoothing(mode);
    pump();
    [view setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(window.contentView);
    Stats s = stats_of(r);
    render_free(r);
#ifdef _WIN32
    g_drawn = _cr_win32_text_last_drawn();
#endif
    return s;
}

/* Do the pixels follow what the text was asked for? Always on GTK. The GDI+ of Wine draws all text in grey whatever
   hint it gets: there the test checks the mode which the backend asked GDI+ for (g_drawn), not the pixels. */
static BOOL pixels_follow(void) {
#ifdef _WIN32
    static int known = -1;
    if (known < 0) {
        CRSmoothView *view = new_view();
        NSWindow *window = show(view);
        Stats off = render_with(SmoothOff, view, window);
        known = off.ink > 100 && off.stray == 0;
        restore_smoothing();
        [window close];
    }
    return known;
#else
    return YES;
#endif
}

#ifdef _WIN32
#define EXPECT_DRAWN(mode) ASSERT_EQ(g_drawn, (mode))
#else
#define EXPECT_DRAWN(mode) do { } while (0)
#endif
#define EXPECT_PIXELS(follow, condition) do { if (follow) { ASSERT_TRUE(condition); } } while (0)

static void test_text_smoothing_off_has_hard_edges(void) {
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    BOOL follow = pixels_follow();
    Stats s = render_with(SmoothOff, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_OFF);
    ASSERT_TRUE(s.ink > 100);
    EXPECT_PIXELS(follow, s.stray == 0);
    restore_smoothing();
    [window close];
}

static void test_text_smoothing_gray_has_no_colour(void) {
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    Stats s = render_with(SmoothGray, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_GRAY);
    ASSERT_TRUE(s.ink > 100);
    ASSERT_TRUE(s.stray > 20); /* smoothed edges */
    ASSERT_EQ(s.coloured, 0);
    restore_smoothing();
    [window close];
}

static void test_text_smoothing_lcd_has_colour_fringes(void) {
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    BOOL follow = pixels_follow();
    Stats s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_LCD);
    ASSERT_TRUE(s.ink > 100);
    EXPECT_PIXELS(follow, s.coloured > 20);
    restore_smoothing();
    [window close];
}

/* The setting changes while the view is on the screen: the next drawing follows it */
static void test_text_smoothing_follows_a_change(void) {
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    BOOL follow = pixels_follow();
    Stats s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_LCD);
    EXPECT_PIXELS(follow, s.coloured > 20);
    s = render_with(SmoothGray, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_GRAY);
    ASSERT_EQ(s.coloured, 0);
    s = render_with(SmoothOff, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_OFF);
    EXPECT_PIXELS(follow, s.stray == 0);
    s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_LCD);
    EXPECT_PIXELS(follow, s.coloured > 20);
    restore_smoothing();
    [window close];
}

/* What the program asks of the graphics state can only take away from the system's setting */
static void test_text_smoothing_flags_of_the_context(void) {
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    BOOL follow = pixels_follow();

    view->noAntialias = YES;
    Stats s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_OFF);
    ASSERT_TRUE(s.ink > 100);
    EXPECT_PIXELS(follow, s.stray == 0); /* shouldAntialias false: edges on or off, also with LCD set */
    view->noAntialias = NO;

    view->disallowAntialias = YES;
    s = render_with(SmoothGray, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_OFF);
    EXPECT_PIXELS(follow, s.stray == 0); /* allowsAntialiasing false */
    view->disallowAntialias = NO;

    view->noSmoothing = YES;
    s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_GRAY);
    ASSERT_TRUE(s.stray > 20); /* still smoothed */
    ASSERT_EQ(s.coloured, 0);  /* but without the colour of LCD */
    view->noSmoothing = NO;

    view->disallowSmoothing = YES;
    s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_GRAY);
    ASSERT_EQ(s.coloured, 0);
    view->disallowSmoothing = NO;

    /* the flags are those of one drawing: the next one has what the system says */
    s = render_with(SmoothLCD, view, window);
    EXPECT_DRAWN(CR_TEXT_SMOOTH_LCD);
    EXPECT_PIXELS(follow, s.coloured > 20);

    /* accepted, and nothing to see */
    CGContextRef cg = CGBitmapContextCreateARGB32(4, 4);
    CGContextSetShouldSubpixelPositionFonts(cg, true);
    CGContextSetAllowsFontSubpixelPositioning(cg, false);
    CGContextSetShouldSubpixelQuantizeFonts(cg, true);
    CGContextSetAllowsFontSubpixelQuantization(cg, false);
    CGContextRelease(cg);
    restore_smoothing();
    [window close];
}

/* The flags are part of the graphics state: restored with it */
@interface CRSavedFlagsView : CRSmoothView
@end

@implementation CRSavedFlagsView
- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    CGContextSaveGState(cg);
    CGContextSetShouldAntialias(cg, false);
    CGContextRestoreGState(cg);
    [super drawRect:dirtyRect];
}
@end

static void test_text_smoothing_flags_are_saved_with_the_state(void) {
    CRSavedFlagsView *view = [[CRSavedFlagsView alloc] initWithFrame:NSMakeRect(0, 0, 200, 28)];
    NSWindow *window = show(view);
    Stats s = render_with(SmoothGray, view, window);
    ASSERT_TRUE(s.stray > 20); /* the restore took the flag back */
    restore_smoothing();
    [window close];
}

/* The system tells that the setting changed (GtkSettings: a notification; Windows: WM_SETTINGCHANGE): the window is
   drawn again, nobody asks for it */
static void test_text_smoothing_change_redraws_the_window(void) {
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    restore_smoothing();
    pump();
    int before = view->draws;
    ASSERT_TRUE(before > 0);
#ifdef _WIN32
    _cr_win32_text_smoothing_override(-1);
    WINBOOL was = FALSE;
    SystemParametersInfoW(SPI_GETFONTSMOOTHING, 0, &was, 0);
    SystemParametersInfoW(SPI_SETFONTSMOOTHING, FALSE, NULL, 0);
    SendMessageW(_cr_win32_window_hwnd(window), WM_SETTINGCHANGE, SPI_SETFONTSMOOTHING, 0);
    pump();
    ASSERT_EQ(_cr_win32_text_smoothing(), CR_TEXT_SMOOTH_OFF); /* read again, as the message says */
    SystemParametersInfoW(SPI_SETFONTSMOOTHING, was, NULL, 0);
    _cr_win32_text_smoothing_changed();
    restore_smoothing();
#else
    set_smoothing(SmoothLCD);
    pump();
#endif
    ASSERT_TRUE(view->draws > before);
    restore_smoothing();
    [window close];
}

#ifdef _WIN32
/* A label (what a program shows as the text of a control) follows the setting as well. (A label of GTK is a GtkLabel on
   the theme's background, which GTK smooths by the same settings by itself: nothing of ApeKitten to test.) */
static void test_text_smoothing_of_a_label(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 28)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSTextField *label = [NSTextField labelWithString:@"Hamburgefonstiv 0123 ilm"];
    label.textColor = [NSColor blackColor];
    label.font = [NSFont systemFontOfSize:16];
    label.frame = NSMakeRect(4, 4, 190, 20);
    [window.contentView addSubview:label];
    [window makeKeyAndOrderFront:nil];
    pump();
    window.backgroundColor = [NSColor whiteColor];
    int modes[3] = { SmoothOff, SmoothGray, SmoothLCD };
    Stats got[3];
    for (int i = 0; i < 3; i++) {
        set_smoothing(modes[i]);
        pump();
        [label setNeedsDisplay:YES];
        pump();
        CRRender r = render_view(window.contentView);
        got[i] = stats_of(r);
        render_free(r);
#ifdef _WIN32
        g_drawn = _cr_win32_text_last_drawn();
#endif
    }
    restore_smoothing();
    [window close];
    ASSERT_TRUE(got[0].ink > 50);
    ASSERT_EQ(got[0].coloured, 0);
    ASSERT_EQ(got[1].coloured, 0);
    BOOL follow = pixels_follow();
    EXPECT_PIXELS(follow, got[0].stray == 0);
    EXPECT_PIXELS(follow, got[1].stray > 20); /* grey smoothing has edges which are neither */
    EXPECT_DRAWN(CR_TEXT_SMOOTH_LCD);         /* (the last of the three) */
}

/* The system's setting itself (SystemParametersInfo, as the Control Panel changes it, for this session only): the
   backend reads it again when the system says it changed (WM_SETTINGCHANGE) */
static void test_text_smoothing_reads_the_system_setting(void) {
    BOOL follow = pixels_follow();
    WINBOOL was = FALSE;
    UINT type = 0;
    SystemParametersInfoW(SPI_GETFONTSMOOTHING, 0, &was, 0);
    SystemParametersInfoW(SPI_GETFONTSMOOTHINGTYPE, 0, &type, 0);
    _cr_win32_text_smoothing_override(-1);

    SystemParametersInfoW(SPI_SETFONTSMOOTHING, FALSE, NULL, 0);
    _cr_win32_text_smoothing_changed();
    ASSERT_EQ(_cr_win32_text_smoothing(), CR_TEXT_SMOOTH_OFF);

    SystemParametersInfoW(SPI_SETFONTSMOOTHING, TRUE, NULL, 0);
    SystemParametersInfoW(SPI_SETFONTSMOOTHINGTYPE, 0, (PVOID)(UINT_PTR)FE_FONTSMOOTHINGSTANDARD, 0);
    _cr_win32_text_smoothing_changed();
    ASSERT_EQ(_cr_win32_text_smoothing(), CR_TEXT_SMOOTH_GRAY);

    SystemParametersInfoW(SPI_SETFONTSMOOTHINGTYPE, 0, (PVOID)(UINT_PTR)FE_FONTSMOOTHINGCLEARTYPE, 0);
    _cr_win32_text_smoothing_changed();
    ASSERT_EQ(_cr_win32_text_smoothing(), CR_TEXT_SMOOTH_LCD);

    /* and what is drawn follows it, with nothing from the test in between */
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    CRRender r = render_view(window.contentView);
    Stats s = stats_of(r);
    render_free(r);
    ASSERT_EQ(_cr_win32_text_last_drawn(), CR_TEXT_SMOOTH_LCD);
    EXPECT_PIXELS(follow, s.coloured > 20);

    SystemParametersInfoW(SPI_SETFONTSMOOTHING, FALSE, NULL, 0);
    _cr_win32_text_smoothing_changed();
    [view setNeedsDisplay:YES];
    pump();
    r = render_view(window.contentView);
    s = stats_of(r);
    render_free(r);
    ASSERT_EQ(_cr_win32_text_last_drawn(), CR_TEXT_SMOOTH_OFF);
    EXPECT_PIXELS(follow, s.stray == 0);
    [window close];

    SystemParametersInfoW(SPI_SETFONTSMOOTHING, was, NULL, 0);
    SystemParametersInfoW(SPI_SETFONTSMOOTHINGTYPE, 0, (PVOID)(UINT_PTR)type, 0);
    _cr_win32_text_smoothing_changed();
    restore_smoothing();
}
#endif

/* CR_TEST_SHOTS: the three modes side by side, each of them 6 times larger */
static void test_picture_of_text_smoothing(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    if (!pixels_follow()) SKIP_TEST("the GDI+ of Wine draws every text in grey: the picture would show nothing");
    CRSmoothView *view = new_view();
    NSWindow *window = show(view);
    const int scale = 6, gap = 4;
    int w = 0, h = 0;
    CRRender shots[3];
    for (int i = 0; i < 3; i++) {
        set_smoothing(i);
        pump();
        [view setNeedsDisplay:YES];
        pump();
        shots[i] = render_view(window.contentView);
        w = shots[i].width;
        h = shots[i].height;
    }
    restore_smoothing();
    [window close];
    ASSERT_TRUE(w > 0 && h > 0);
    int cropW = 120, cropH = h; /* the first letters are enough */
    int outW = cropW * scale, outH = (cropH * scale + gap) * 3 - gap;
    unsigned *out = calloc((size_t)outW * (size_t)outH, 4);
    for (size_t i = 0; i < (size_t)outW * (size_t)outH; i++) out[i] = 0x808080;
    for (int k = 0; k < 3; k++) {
        for (int y = 0; y < cropH * scale; y++) {
            for (int x = 0; x < outW; x++) {
                out[(size_t)(k * (cropH * scale + gap) + y) * (size_t)outW + (size_t)x] =
                    render_pixel(shots[k], x / scale, y / scale);
            }
        }
        render_free(shots[k]);
    }
    NSString *path;
#ifdef _WIN32
    path = [NSString stringWithFormat:@"%s/text-smoothing-modes-windows.png", folder];
    for (size_t i = 0; i < (size_t)outW * (size_t)outH; i++) out[i] |= 0xff000000u;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef cg = CGBitmapContextCreate(out, (size_t)outW, (size_t)outH, 8, (size_t)outW * 4, space,
                                            kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(cg);
    NSData *data = png_data(image);
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(cg);
#else
    path = [NSString stringWithFormat:@"%s/text-smoothing-modes-gtk%d.png", folder, CR_GTK];
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)out, CAIRO_FORMAT_RGB24, outW, outH,
                                                              outW * 4);
    cairo_surface_write_to_png(s, path.UTF8String);
    cairo_surface_destroy(s);
#endif
    free(out);
}

void run_text_smoothing_tests(void) {
    RUN_TEST(test_text_smoothing_off_has_hard_edges);
    RUN_TEST(test_text_smoothing_gray_has_no_colour);
    RUN_TEST(test_text_smoothing_lcd_has_colour_fringes);
    RUN_TEST(test_text_smoothing_follows_a_change);
    RUN_TEST(test_text_smoothing_flags_of_the_context);
    RUN_TEST(test_text_smoothing_flags_are_saved_with_the_state);
    RUN_TEST(test_text_smoothing_change_redraws_the_window);
#ifdef _WIN32
    RUN_TEST(test_text_smoothing_of_a_label);
    RUN_TEST(test_text_smoothing_reads_the_system_setting);
#endif
    RUN_TEST(test_picture_of_text_smoothing);
}
