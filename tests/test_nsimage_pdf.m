/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSImage with PDF content (ApeKitten/AppKit/NSImage.m, _CRImageCache.m and the PDF folder): loading (by the %PDF- header, not by the
 * extension; +imageNamed: prefers name.pdf over the PNGs), the size in points (the page size), isTemplate by name,
 * drawing from the vectors at the pixel size of the destination (compared with pdficon_cg_render_bitmap), the bitmap
 * cache (hits, bound, no growth), the parsed icon shared by content and released with the last image, tinting, real
 * colours, a page without geometry, a corrupt file, and an image shown by a button, an image view and a toolbar item
 * (the widget is rendered and its pixels counted). Suite "nsimagepdf" (--suite=nsimagepdf).
 *
 * Environment: PDFICON_IMAGES_DIR (the 17 PDFs, default: tests/data/pdficon/icons; the tests which need
 * them fail with a message when they are missing), PDFICON_PNG_DIR (optional: the name@2x.png files of the old
 * build time conversion, to compare the sizes in points).
 */
#import <Cocoa/Cocoa.h>
#import <cairo.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#import "pdficon_test_dir.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#import "../ApeKitten/AppKit/backend/_crb_image.h"
#include "../ApeKitten/PDF/pdficon.h"
#include "../ApeKitten/PDF/pdficon_cg.h"

/* The test hooks of NSImage.m and _CRImageCache.m */
typedef struct {
    unsigned renders, hits, entries;
    size_t bytes;
    unsigned parses, live_icons;
} CRImageStats;
extern void _CRImageCacheGetStats(CRImageStats *out);
extern void _CRImageCacheReset(void);
extern cairo_surface_t *_CRImageCopySurface(NSImage *image, int pixelWidth, int pixelHeight, NSColor *tint);

static const char *const kIcons[] = {
    "btnBrowseTemplate", "btnduplicateTemplate", "btnKeyboardTemplate", "btnnextTemplate", "btnpauseTemplate",
    "btnplayTemplate", "btnprevTemplate", "btnstopTemplate", "bufferingTemplate", "iconAppearanceTemplate",
    "iconDSPTemplate", "iconGUISettingsTemplate", "iconLibraryTemplate", "iconNetworkTemplate",
    "iconPlaybackTemplate", "iconPluginsTemplate", "iconSoundTemplate",
};
#define ICON_COUNT ((int)(sizeof(kIcons) / sizeof(kIcons[0])))

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

/* ---- files ---- */

static const char *images_dir(void) {
    return pdficon_test_images_dir();
}

#define NEED_IMAGES() ASSERT_ICON_DIR(images_dir())

static NSString *icon_path(int index) {
    return [NSString stringWithFormat:@"%s/%s.pdf", images_dir(), kIcons[index]];
}

static NSString *temp_dir(void) {
    static NSString *dir;
    if (!dir) {
        char tmpl[] = "/tmp/apekitten-nsimagepdf-XXXXXX";
        dir = [NSString stringWithUTF8String:mkdtemp(tmpl) ?: "/tmp"];
    }
    return dir;
}

static NSData *read_file(NSString *path) {
    return [NSData dataWithContentsOfFile:path];
}

static void write_file(NSString *path, NSData *data) {
    [data writeToFile:path atomically:NO];
}

/* A one page PDF with the content stream (uncompressed) and the page size in points */
static NSData *make_pdf(double w, double h, const char *content) {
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
    for (int i = 1; i <= 4; i++) n += (size_t)snprintf(b + n, cap - n, "%010zu 00000 n \n", off[i]);
    n += (size_t)snprintf(b + n, cap - n, "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n%zu\n%%%%EOF\n", xref);
    NSData *data = [NSData dataWithBytes:b length:n];
    free(b);
    return data;
}

static pdficon_t *parse_data(NSData *data) {
    pdficon_t *icon = NULL;
    if (pdficon_parse(data.bytes, data.length, &icon) != PDFICON_OK) return NULL;
    return icon;
}

/* ---- pixels ---- */

static uint32_t surf_px(cairo_surface_t *s, int x, int y) {
    cairo_surface_flush(s);
    if (x < 0 || y < 0 || x >= cairo_image_surface_get_width(s) || y >= cairo_image_surface_get_height(s)) return 0xDEADBEEF;
    return *(const uint32_t *)(cairo_image_surface_get_data(s) + (size_t)y * cairo_image_surface_get_stride(s) + (size_t)x * 4);
}

static int surf_opaque_count(cairo_surface_t *s) {
    int n = 0;
    for (int y = 0; y < cairo_image_surface_get_height(s); y++) {
        for (int x = 0; x < cairo_image_surface_get_width(s); x++) n += (surf_px(s, x, y) >> 24) != 0;
    }
    return n;
}

/* The image's own bitmap (the one CGImageForProposedRect: gives), not owned */
static cairo_surface_t *image_surface(NSImage *image) {
    return (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
}

/* Draws `src` into the rectangle (0, 0, w, h) of a context which has `scale` pixels per point, into a new image of
   w*scale x h*scale pixels */
static NSImage *draw_scaled(NSImage *src, int w, int h, int scale) {
    NSImage *result = [NSImage imageWithSize:NSMakeSize(w * scale, h * scale)
                                     flipped:NO
                              drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
        if (scale != 1) CGContextScaleCTM(cg, scale, scale);
        [src drawInRect:NSMakeRect(0, 0, w, h)];
        return YES;
    }];
    /* the handler draws when the bitmap of the image is wanted: draw now, so the counters of the cache show it */
    (void)[result CGImageForProposedRect:NULL context:nil hints:nil];
    return result;
}

/* Mean absolute difference of the channels of two same sized surfaces, 0..255 */
static double mean_diff(cairo_surface_t *a, cairo_surface_t *b) {
    int w = cairo_image_surface_get_width(a), h = cairo_image_surface_get_height(a);
    if (w != cairo_image_surface_get_width(b) || h != cairo_image_surface_get_height(b)) return 1e9;
    double sum = 0;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            uint32_t p = surf_px(a, x, y), q = surf_px(b, x, y);
            for (int s = 0; s < 32; s += 8) sum += abs((int)((p >> s) & 255) - (int)((q >> s) & 255));
        }
    }
    return sum / (4.0 * w * h);
}

/* ---- loading and size ---- */

static void test_all_icons_load_with_the_page_size_and_template_by_name(void) {
    NEED_IMAGES();
    for (int i = 0; i < ICON_COUNT; i++) {
        NSData *data = read_file(icon_path(i));
        ASSERT_TRUE(data != nil);
        pdficon_t *icon = parse_data(data);
        ASSERT_TRUE(icon != NULL);

        NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(i)];
        if (!img) fprintf(stderr, "  %s did not load\n", kIcons[i]);
        ASSERT_TRUE(img != nil);
        ASSERT_DOUBLE_EQ(img.size.width, icon->width, 1e-9);
        ASSERT_DOUBLE_EQ(img.size.height, icon->height, 1e-9);
        ASSERT_TRUE(img.size.width > 0 && img.size.height > 0);
        ASSERT_TRUE(img.isTemplate);   /* the file name ends in Template */

        NSImage *from_data = [[NSImage alloc] initWithData:data];
        ASSERT_TRUE(from_data != nil);
        ASSERT_DOUBLE_EQ(from_data.size.width, icon->width, 1e-9);
        ASSERT_TRUE(!from_data.isTemplate);  /* no name: no template */

        NSImage *ref = [[NSImage alloc] initByReferencingFile:icon_path(i)];
        ASSERT_TRUE(ref != nil);
        ASSERT_DOUBLE_EQ(ref.size.height, icon->height, 1e-9);

        NSURL *url = [NSURL fileURLWithPath:icon_path(i)];
        NSData *via_url = [NSData dataWithContentsOfURL:url];
        NSImage *from_url = [[NSImage alloc] initWithData:via_url];
        ASSERT_TRUE(from_url != nil);
        pdficon_free(icon);
    }
}

static void test_a_pdf_is_recognised_by_its_header_not_its_extension(void) {
    NEED_IMAGES();
    NSData *pdf = read_file(icon_path(5));
    NSString *dir = temp_dir();
    NSString *as_png = [dir stringByAppendingPathComponent:@"really-a-pdf.png"];
    write_file(as_png, pdf);
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:as_png];
    ASSERT_TRUE(img != nil);
    pdficon_t *icon = parse_data(pdf);
    ASSERT_DOUBLE_EQ(img.size.width, icon->width, 1e-9);
    pdficon_free(icon);

    /* and the other way round: PNG data in a file named .pdf is a PNG */
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 12, 8);
    NSString *png_path = [dir stringByAppendingPathComponent:@"really-a-png.pdf"];
    ASSERT_TRUE(cairo_surface_write_to_png(s, [png_path UTF8String]) == CAIRO_STATUS_SUCCESS);
    cairo_surface_destroy(s);
    NSImage *png = [[NSImage alloc] initWithContentsOfFile:png_path];
    ASSERT_TRUE(png != nil);
    ASSERT_DOUBLE_EQ(png.size.width, 12, 1e-9);
    ASSERT_DOUBLE_EQ(png.size.height, 8, 1e-9);
}

static void test_corrupt_pdf_gives_nil(void) {
    NSData *junk = [@"%PDF-1.4\nthis is not a pdf at all\n" dataUsingEncoding:NSUTF8StringEncoding];
    ASSERT_TRUE([[NSImage alloc] initWithData:junk] == nil);
    NSString *path = [temp_dir() stringByAppendingPathComponent:@"corrupt.pdf"];
    write_file(path, junk);
    ASSERT_TRUE([[NSImage alloc] initWithContentsOfFile:path] == nil);
    ASSERT_TRUE([[NSImage alloc] initByReferencingFile:path] == nil);
    NSData *just_header = [@"%PDF-" dataUsingEncoding:NSUTF8StringEncoding];
    ASSERT_TRUE([[NSImage alloc] initWithData:just_header] == nil);
    ASSERT_TRUE([[NSImage alloc] initWithContentsOfFile:[temp_dir() stringByAppendingPathComponent:@"missing.pdf"]] == nil);
}

static void test_image_named_finds_the_pdf_and_prefers_it_over_the_png(void) {
    NEED_IMAGES();
    NSString *dir = temp_dir();
    [NSBundle addResourceDirectory:dir];
    NSData *pdf = read_file(icon_path(5));
    write_file([dir stringByAppendingPathComponent:@"zzNamedOnlyTemplate.pdf"], pdf);
    write_file([dir stringByAppendingPathComponent:@"zzNamedColour.pdf"], pdf);
    /* a name with both: the PDF wins */
    write_file([dir stringByAppendingPathComponent:@"zzBoth.pdf"], pdf);
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 20, 20);
    cairo_surface_write_to_png(s, [[dir stringByAppendingPathComponent:@"zzBoth@2x.png"] UTF8String]);
    cairo_surface_write_to_png(s, [[dir stringByAppendingPathComponent:@"zzPngOnly@2x.png"] UTF8String]);
    cairo_surface_destroy(s);
    pdficon_t *icon = parse_data(pdf);

    NSImage *tmpl = [NSImage imageNamed:@"zzNamedOnlyTemplate"];
    ASSERT_TRUE(tmpl != nil);
    ASSERT_DOUBLE_EQ(tmpl.size.width, icon->width, 1e-9);
    ASSERT_TRUE(tmpl.isTemplate);
    NSImage *colour = [NSImage imageNamed:@"zzNamedColour.pdf"];  /* a name may carry the extension */
    ASSERT_TRUE(colour != nil);
    ASSERT_TRUE(!colour.isTemplate);
    ASSERT_TRUE([NSImage imageNamed:@"zzNamedColour.pdf"] == colour);  /* cached by name */

    NSImage *both = [NSImage imageNamed:@"zzBoth"];
    ASSERT_TRUE(both != nil);
    ASSERT_DOUBLE_EQ(both.size.width, icon->width, 1e-9);  /* not the 10 x 10 points of the PNG */

    NSImage *png = [NSImage imageNamed:@"zzPngOnly"];  /* the PNG path still works */
    ASSERT_TRUE(png != nil);
    ASSERT_DOUBLE_EQ(png.size.width, 10, 1e-9);
    pdficon_free(icon);
}

static void test_pdf_size_equals_the_size_of_the_old_png(void) {
    NEED_IMAGES();
    const char *png_dir = getenv("PDFICON_PNG_DIR");
    if (!png_dir) SKIP_TEST("PDFICON_PNG_DIR is not set (the old @2x PNGs)");
    int compared = 0;
    for (int i = 0; i < ICON_COUNT; i++) {
        NSString *png = [NSString stringWithFormat:@"%s/%s@2x.png", png_dir, kIcons[i]];
        NSData *d = read_file(png);
        if (!d) continue;
        NSImage *old = [[NSImage alloc] initWithData:d];
        NSImage *pdf = [[NSImage alloc] initWithContentsOfFile:icon_path(i)];
        ASSERT_TRUE(old != nil && pdf != nil);
        /* the PNG is 2x: its size in points is half its pixels */
        if (fabs(old.size.width / 2 - pdf.size.width) > 0.51 || fabs(old.size.height / 2 - pdf.size.height) > 0.51) {
            fprintf(stderr, "  %s: png %gx%g px, pdf %gx%g pt\n", kIcons[i], old.size.width, old.size.height,
                    pdf.size.width, pdf.size.height);
            ASSERT_TRUE(0);
        }
        compared++;
    }
    ASSERT_TRUE(compared > 0);
}

/* ---- drawing ---- */

static void test_draw_at_2x_matches_the_bitmap_of_the_replay_exactly(void) {
    NEED_IMAGES();
    for (int i = 0; i < ICON_COUNT; i++) {
        NSData *data = read_file(icon_path(i));
        pdficon_t *icon = parse_data(data);
        NSImage *img = [[NSImage alloc] initWithData:data];  /* its own colours: no tint */
        int w = (int)lround(icon->width / 2), h = (int)lround(icon->height / 2);  /* a smaller destination */
        NSImage *drawn = draw_scaled(img, w, h, 2);
        ASSERT_TRUE(drawn != nil);
        CGImageRef expected = pdficon_cg_render_bitmap(icon, w * 2, h * 2, 0);
        ASSERT_TRUE(expected != NULL);
        cairo_surface_t *got = image_surface(drawn);
        double d = mean_diff(got, (cairo_surface_t *)expected);
        if (d != 0) fprintf(stderr, "  %s: mean diff %g\n", kIcons[i], d);
        ASSERT_DOUBLE_EQ(d, 0, 0);
        cairo_surface_destroy((cairo_surface_t *)expected);
        pdficon_free(icon);
    }
}

static void test_draw_at_1x_renders_at_least_2x_and_scales_down(void) {
    NEED_IMAGES();
    NSData *data = read_file(icon_path(5));  /* btnplay */
    pdficon_t *icon = parse_data(data);
    NSImage *img = [[NSImage alloc] initWithData:data];
    _CRImageCacheReset();
    NSImage *drawn = draw_scaled(img, 32, 32, 1);
    CRImageStats st;
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, 1);   /* one bitmap, and it is the 2x one: 64 pixels */
    cairo_surface_t *probe = _CRImageCopySurface(img, 64, 64, nil);
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, 1);
    ASSERT_EQ(st.hits, 1);
    cairo_surface_destroy(probe);

    CGImageRef reference = pdficon_cg_render_bitmap(icon, 32, 32, 0);
    cairo_surface_t *got = image_surface(drawn);
    ASSERT_EQ(cairo_image_surface_get_width(got), 32);
    double d = mean_diff(got, (cairo_surface_t *)reference);
    ASSERT_TRUE(d < 6.0);   /* a 2x render scaled to 1x against a direct 1x render: close, not equal */
    ASSERT_TRUE(surf_opaque_count(got) > 50);
    cairo_surface_destroy((cairo_surface_t *)reference);
    pdficon_free(icon);
}

static void test_second_draw_hits_the_cache_and_another_size_renders(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    _CRImageCacheReset();
    (void)draw_scaled(img, 20, 20, 2);
    CRImageStats st;
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, 1);
    ASSERT_EQ(st.entries, 1);
    (void)draw_scaled(img, 20, 20, 2);
    (void)draw_scaled(img, 20, 20, 2);
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, 1);
    ASSERT_EQ(st.hits, 2);
    (void)draw_scaled(img, 24, 24, 2);
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, 2);
    ASSERT_EQ(st.entries, 2);

    /* the same file loaded again shares the bitmaps (the key is the parsed icon) */
    NSImage *again = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    (void)draw_scaled(again, 20, 20, 2);
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, 2);
    ASSERT_EQ(st.parses, 0);
}

static void test_cache_stays_bounded_when_the_size_changes_continuously(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    _CRImageCacheReset();
    CRImageStats st;
    /* 300 different sizes, small and large, as a view which is resized by dragging */
    for (int w = 10; w < 310; w++) {
        (void)_CRImageCopySurface(img, 0, 0, nil);   /* the default size: a hit after the first */
        cairo_surface_t *s = _CRImageCopySurface(img, w, w + 3, nil);
        ASSERT_TRUE(s != NULL);
        cairo_surface_destroy(s);
        _CRImageCacheGetStats(&st);
        ASSERT_TRUE(st.entries <= 64);
        ASSERT_TRUE(st.bytes <= 16u * 1024u * 1024u);
    }
    _CRImageCacheGetStats(&st);
    ASSERT_TRUE(st.entries > 20);       /* full (the byte budget, 16 MiB, is reached first), the least recently used went */
    ASSERT_TRUE(st.bytes > 8u * 1024u * 1024u);
    /* huge requests are capped, and the cache still holds its bound */
    cairo_surface_t *big = _CRImageCopySurface(img, 20000, 20000, nil);
    ASSERT_TRUE(big != NULL);
    ASSERT_TRUE(cairo_image_surface_get_width(big) <= 1024);
    cairo_surface_destroy(big);
    _CRImageCacheGetStats(&st);
    ASSERT_TRUE(st.bytes <= 16u * 1024u * 1024u);

    /* a destination of many sizes through drawing: pixels of large ones are rounded, so few bitmaps are made */
    _CRImageCacheReset();
    for (int w = 200; w < 232; w++) (void)draw_scaled(img, w, w, 1);
    _CRImageCacheGetStats(&st);
    ASSERT_TRUE(st.renders < 10);
}

static void test_lru_keeps_the_recently_used_entry(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    _CRImageCacheReset();
    cairo_surface_t *keep = _CRImageCopySurface(img, 33, 33, nil);
    cairo_surface_destroy(keep);
    for (int w = 40; w < 40 + 63; w++) {   /* 63 more: the cache is exactly full */
        cairo_surface_destroy(_CRImageCopySurface(img, w, w, nil));
    }
    CRImageStats st;
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.entries, 64);
    cairo_surface_destroy(_CRImageCopySurface(img, 33, 33, nil));   /* touch it */
    unsigned renders = st.renders;
    cairo_surface_destroy(_CRImageCopySurface(img, 200, 200, nil)); /* evicts the oldest, which is 40 */
    cairo_surface_destroy(_CRImageCopySurface(img, 33, 33, nil));   /* still there */
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, renders + 1);
    cairo_surface_destroy(_CRImageCopySurface(img, 40, 40, nil));   /* gone: rendered again */
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, renders + 2);
}

static void test_a_bitmap_in_use_survives_its_eviction(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    _CRImageCacheReset();
    cairo_surface_t *held = _CRImageCopySurface(img, 50, 50, nil);
    int before = surf_opaque_count(held);
    for (int w = 60; w < 60 + 80; w++) cairo_surface_destroy(_CRImageCopySurface(img, w, w, nil));
    ASSERT_EQ(surf_opaque_count(held), before);   /* evicted, but still a valid image */
    ASSERT_TRUE(before > 0);
    cairo_surface_destroy(held);
}

static void bitmap_destroyed(void *flag) {
    *(BOOL *)flag = YES;
}

/* The bitmap CGImageForProposedRect: returned lives as long as the autorelease pool, though the image is asked for
   another size meanwhile (by another thread, for example) and the cache has dropped it; it is freed then */
static void test_a_returned_bitmap_lives_as_long_as_the_pool(void) {
    static cairo_user_data_key_t key;
    static BOOL gone;
    gone = NO;
    NSImage *img = [[NSImage alloc] initWithData:make_pdf(10, 10, "0 g 1 1 8 8 re f")];
    ASSERT_TRUE(img != nil);
    BOOL goneInPool = YES;
    @autoreleasepool {
        NSRect small = NSMakeRect(0, 0, 10, 10), large = NSMakeRect(0, 0, 30, 30);
        cairo_surface_t *first = (cairo_surface_t *)[img CGImageForProposedRect:&small context:nil hints:nil];
        ASSERT_TRUE(first != NULL);
        cairo_surface_set_user_data(first, &key, &gone, bitmap_destroyed);
        _CRImageCacheReset();
        ASSERT_TRUE([img CGImageForProposedRect:&large context:nil hints:nil] != (CGImageRef)first);
        goneInPool = gone;
        if (!goneInPool) ASSERT_TRUE(surf_opaque_count(first) > 0);
    }
    ASSERT_TRUE(!goneInPool);
    ASSERT_TRUE(gone);
}

static void test_parsed_icon_is_shared_and_freed_with_the_last_image(void) {
    NEED_IMAGES();
    NSData *data = make_pdf(10, 10, "0 g 1 1 8 8 re f");
    _CRImageCacheReset();
    CRImageStats st0, st;
    _CRImageCacheGetStats(&st0);
    @autoreleasepool {
        NSMutableArray *images = [NSMutableArray array];
        for (int i = 0; i < 50; i++) [images addObject:[[NSImage alloc] initWithData:data]];
        _CRImageCacheGetStats(&st);
        ASSERT_EQ(st.live_icons, st0.live_icons + 1);   /* one parsed icon for 50 images */
        ASSERT_EQ(st.parses, st0.parses + 1);
        [images removeAllObjects];
    }
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.live_icons, st0.live_icons);           /* released with the last image */
    @autoreleasepool {
        NSImage *one = [[NSImage alloc] initWithData:data];
        (void)draw_scaled(one, 10, 10, 2);
        (void)image_surface(one);
        _CRImageCacheGetStats(&st);
        ASSERT_TRUE(st.entries > st0.entries);          /* it has bitmaps now */
    }
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.live_icons, st0.live_icons);
    ASSERT_EQ(st.entries, st0.entries);                 /* its bitmaps went with it */
    ASSERT_EQ(st.bytes, st0.bytes);
}

static void test_creating_and_destroying_images_does_not_leak(void) {
    NEED_IMAGES();
    _CRImageCacheReset();
    CRImageStats st0, st;
    _CRImageCacheGetStats(&st0);
    for (int round = 0; round < 200; round++) {
        @autoreleasepool {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(round % ICON_COUNT)];
            img.size = NSMakeSize(16 + round % 7, 16 + round % 5);
            (void)draw_scaled(img, 16, 16, 2);
            (void)image_surface(img);
            img.template = YES;
        }
        _CRImageCacheGetStats(&st);
        ASSERT_TRUE(st.entries <= 64);
    }
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.live_icons, st0.live_icons);
    ASSERT_TRUE(st.entries <= 64);
}

/* ---- tint and colours ---- */

static void test_template_tinted_red_draws_red_with_the_pdf_alpha(void) {
    NEED_IMAGES();
    NSData *data = read_file(icon_path(5));
    pdficon_t *icon = parse_data(data);
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    ASSERT_TRUE(img.isTemplate);
    int w = (int)lround(icon->width * 2), h = (int)lround(icon->height * 2);
    cairo_surface_t *red = _CRImageCopySurface(img, w, h, [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1]);
    CGImageRef mask = pdficon_cg_render_bitmap(icon, w, h, 1);
    ASSERT_TRUE(red != NULL && mask != NULL);
    int checked = 0, partial = 0;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            uint32_t p = surf_px(red, x, y), m = surf_px((cairo_surface_t *)mask, x, y);
            int a = (int)(p >> 24), ma = (int)(m >> 24);
            if (a != ma) { fprintf(stderr, "  alpha %d vs %d at %d,%d\n", a, ma, x, y); ASSERT_TRUE(0); }
            int r = (int)((p >> 16) & 255), g = (int)((p >> 8) & 255), b = (int)(p & 255);
            if (abs(r - a) > 1 || g != 0 || b != 0) {
                fprintf(stderr, "  pixel %08x at %d,%d is not red with alpha %d\n", p, x, y, a);
                ASSERT_TRUE(0);
            }
            if (a > 0) checked++;
            if (a > 0 && a < 255) partial++;
        }
    }
    ASSERT_TRUE(checked > 100);
    ASSERT_TRUE(partial > 0);   /* an anti-aliased edge keeps its alpha */
    cairo_surface_destroy(red);
    cairo_surface_destroy((cairo_surface_t *)mask);

    /* another tint is another bitmap, and the label colour is the default */
    CRImageStats st0, st;
    _CRImageCacheGetStats(&st0);
    cairo_surface_t *blue = _CRImageCopySurface(img, w, h, [NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1]);
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, st0.renders + 1);
    cairo_surface_destroy(blue);
    pdficon_free(icon);
}

static void test_non_template_pdf_keeps_its_colours(void) {
    NSData *data = make_pdf(20, 20, "1 0 0 rg 0 0 10 10 re f 0 0 1 rg 10 10 10 10 re f 0 1 0 rg 0 10 10 10 re f");
    NSImage *img = [[NSImage alloc] initWithData:data];
    ASSERT_TRUE(img != nil);
    ASSERT_TRUE(!img.isTemplate);
    ASSERT_DOUBLE_EQ(img.size.width, 20, 0);
    NSImage *drawn = draw_scaled(img, 20, 20, 2);
    cairo_surface_t *s = image_surface(drawn);
    ASSERT_EQ(surf_px(s, 10, 30), 0xFFFF0000u);   /* red: bottom left of the page, bottom left of the bitmap */
    ASSERT_EQ(surf_px(s, 30, 10), 0xFF0000FFu);   /* blue: top right */
    ASSERT_EQ(surf_px(s, 10, 10), 0xFF00FF00u);   /* green: top left */
    ASSERT_EQ(surf_px(s, 30, 30), 0u);            /* nothing: bottom right */

    /* the same file as a template: one colour, the label colour, with the alpha of the shapes */
    img.template = YES;
    NSImage *t = draw_scaled(img, 20, 20, 2);
    cairo_surface_t *ts = image_surface(t);
    uint32_t a = surf_px(ts, 10, 30), b = surf_px(ts, 30, 10);
    ASSERT_EQ(a, b);
    ASSERT_EQ(a >> 24, 255);
    ASSERT_EQ(surf_px(ts, 30, 30), 0u);
}

static void test_alpha_of_the_pdf_is_kept_for_real_colours(void) {
    NSImage *img = [[NSImage alloc] initWithData:make_pdf(10, 10, "0 0 0 rg 0 0 10 10 re f")];
    NSImage *drawn = draw_scaled(img, 10, 10, 2);
    ASSERT_EQ(surf_px(image_surface(drawn), 10, 10), 0xFF000000u);
}

static void test_blank_icon_is_valid_and_draws_nothing(void) {
    NSImage *blank = [[NSImage alloc] initWithData:make_pdf(26, 26, "")];
    ASSERT_TRUE(blank != nil);
    ASSERT_DOUBLE_EQ(blank.size.width, 26, 0);
    ASSERT_DOUBLE_EQ(blank.size.height, 26, 0);
    NSImage *drawn = draw_scaled(blank, 26, 26, 2);
    ASSERT_EQ(surf_opaque_count(image_surface(drawn)), 0);
    blank.template = YES;
    drawn = draw_scaled(blank, 26, 26, 2);
    ASSERT_EQ(surf_opaque_count(image_surface(drawn)), 0);

    /* a page which relies on a glyph (text is not drawn) is blank too, with its page size */
    NSImage *text = [[NSImage alloc] initWithData:make_pdf(72, 72, "q BT /TT2 1 Tf 94 0 0 -94 0 0 Tm (!) Tj ET Q")];
    ASSERT_TRUE(text != nil);
    ASSERT_DOUBLE_EQ(text.size.width, 72, 0);
    ASSERT_EQ(surf_opaque_count(image_surface(draw_scaled(text, 16, 16, 2))), 0);

    /* the icons are not blank */
    NEED_IMAGES();
    for (int i = 0; i < ICON_COUNT; i++) {
        NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(i)];
        ASSERT_TRUE(img != nil);
        NSImage *d = draw_scaled(img, 16, 16, 2);
        ASSERT_TRUE(surf_opaque_count(image_surface(d)) > 0);
    }
}

static void test_draw_in_a_flipped_and_a_normal_context_is_upright(void) {
    NSData *data = make_pdf(10, 10, "0 g 0 0 10 3 re f");   /* a bar along the bottom edge of the page */
    NSImage *img = [[NSImage alloc] initWithData:data];
    for (int flipped = 0; flipped < 2; flipped++) {
        NSImage *out = [NSImage imageWithSize:NSMakeSize(20, 20) flipped:flipped
                               drawingHandler:^BOOL(NSRect r) {
            (void)r;
            [img drawInRect:NSMakeRect(0, 0, 10, 10)];   /* 10 points at 1x: 20 px bitmap shows through */
            return YES;
        }];
        (void)out;
    }
    /* normal (y up) context, scaled 2x: the bar is at the bottom of the bitmap */
    NSImage *drawn = draw_scaled(img, 10, 10, 2);
    cairo_surface_t *s = image_surface(drawn);
    ASSERT_EQ(surf_px(s, 10, 19), 0xFF000000u);
    ASSERT_EQ(surf_px(s, 10, 2), 0u);
}

static void test_set_size_changes_the_drawn_size_not_the_icon(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    img.size = NSMakeSize(16, 16);
    ASSERT_DOUBLE_EQ(img.size.width, 16, 0);
    _CRImageCacheReset();
    cairo_surface_t *s = image_surface(img);   /* the default bitmap follows the size: 2x of 16 */
    ASSERT_EQ(cairo_image_surface_get_width(s), 32);
    ASSERT_EQ(cairo_image_surface_get_height(s), 32);
    ASSERT_TRUE(surf_opaque_count(s) > 20);
    NSRect rect = NSMakeRect(0, 0, 10, 12);
    cairo_surface_t *p = (cairo_surface_t *)[img CGImageForProposedRect:&rect context:nil hints:nil];
    ASSERT_EQ(cairo_image_surface_get_width(p), 20);
    ASSERT_EQ(cairo_image_surface_get_height(p), 24);
}

/* ---- widgets ---- */

/* The pixels a widget draws: its image, rendered from the widget tree (the widget has to be allocated) */
static cairo_surface_t *render_widget(GtkWidget *w) {
    int width = _cr_gtk_width(w), height = _cr_gtk_height(w);
    if (width <= 0 || height <= 0) return NULL;
    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
    cairo_t *cr = cairo_create(surf);
#if CR_GTK == 3
    gtk_widget_draw(w, cr);
#else
    GdkPaintable *paintable = gtk_widget_paintable_new(w);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot, width, height);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    if (node) {
        gsk_render_node_draw(node, cr);
        gsk_render_node_unref(node);
    }
    g_object_unref(paintable);
#endif
    cairo_destroy(cr);
    cairo_surface_flush(surf);
    return surf;
}

static NSWindow *show_window(NSView *content, CGFloat w, CGFloat h, NSString *title) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = title;
    if (content) win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump(40);
    return win;
}

static void test_button_with_a_pdf_icon_shows_pixels(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSButton *button = [NSButton buttonWithImage:img target:nil action:NULL];
    button.frame = NSMakeRect(20, 20, 80, 40);
    [content addSubview:button];
    NSWindow *win = show_window(content, 200, 100, @"PDF Button");
    GtkWidget *gimage = _cr_gtk_test_find_type([button _gtkWidget], GTK_TYPE_IMAGE);
#if CR_GTK == 4
    /* (a picture which is not square) */
    if (!gimage) gimage = _cr_gtk_test_find_type([button _gtkWidget], GTK_TYPE_PICTURE);
#endif
    ASSERT_TRUE(gimage != NULL);
    cairo_surface_t *s = render_widget(gimage);
    ASSERT_TRUE(s != NULL);
    ASSERT_TRUE(surf_opaque_count(s) > 30);
    cairo_surface_destroy(s);
    [win close];
    pump(5);
}

static void test_image_view_with_a_pdf_shows_pixels_and_does_not_rerender_when_idle(void) {
    NEED_IMAGES();
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:icon_path(7)];  /* btnstop */
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 10, 60, 60)];
    iv.image = img;
    [content addSubview:iv];
    NSWindow *win = show_window(content, 200, 120, @"PDF ImageView");
    GtkWidget *area = [iv _gtkWidget];
    cairo_surface_t *s = render_widget(area);
    ASSERT_TRUE(s != NULL);
    int count = surf_opaque_count(s);
    ASSERT_TRUE(count > 100);
    cairo_surface_destroy(s);

    CRImageStats st0, st;
    _CRImageCacheGetStats(&st0);
    for (int i = 0; i < 20; i++) {
        gtk_widget_queue_draw(area);
        pump(3);
        cairo_surface_t *again = render_widget(area);
        cairo_surface_destroy(again);
    }
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.renders, st0.renders);   /* drawn 20 times more: from the cache */
    ASSERT_TRUE(st.hits > st0.hits);

    /* the image view scales: bigger frame, a bigger bitmap, still pixels */
    iv.frame = NSMakeRect(10, 10, 90, 90);
    pump(30);
    cairo_surface_t *big = render_widget(area);
    ASSERT_TRUE(surf_opaque_count(big) > count);
    cairo_surface_destroy(big);
    [win close];
    pump(5);
}

static void test_image_view_releases_its_pdf_when_it_goes_away(void) {
    NEED_IMAGES();
    CRImageStats st0, st;
    _CRImageCacheReset();
    _CRImageCacheGetStats(&st0);
    for (int i = 0; i < 20; i++) {
        @autoreleasepool {
            NSImage *img = [[NSImage alloc] initWithData:make_pdf(12 + i, 12, "0 g 1 1 5 5 re f")];
            NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
            iv.image = img;
            NSButton *b = [NSButton buttonWithImage:img target:nil action:NULL];
            [content addSubview:iv];
            [content addSubview:b];
            NSWindow *win = show_window(content, 100, 100, @"PDF Release");
            [win close];
            pump(5);
        }
        pump(3);
    }
    _CRImageCacheGetStats(&st);
    ASSERT_EQ(st.live_icons, st0.live_icons);
    ASSERT_TRUE(st.entries <= 64);
}

@interface PdfToolbarDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic, strong) NSImage *image;
@end
@implementation PdfToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"play" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    item.label = @"Play";
    item.image = _image;
    return item;
}
@end

static void test_toolbar_item_with_a_pdf_icon_shows_pixels(void) {
    NEED_IMAGES();
    PdfToolbarDelegate *delegate = [[PdfToolbarDelegate alloc] init];
    delegate.image = [[NSImage alloc] initWithContentsOfFile:icon_path(5)];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"PDFToolbar"];
    toolbar.delegate = delegate;
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = @"PDF Toolbar";
    win.toolbar = toolbar;
    [win makeKeyAndOrderFront:nil];
    pump(40);
    GtkWidget *top = _cr_gtk_test_find_window_titled("PDF Toolbar");
    ASSERT_TRUE(top != NULL);
    GtkWidget *gimage = _cr_gtk_test_find_type(top, GTK_TYPE_IMAGE);
    ASSERT_TRUE(gimage != NULL);
    cairo_surface_t *s = render_widget(gimage);
    ASSERT_TRUE(s != NULL);
    ASSERT_TRUE(surf_opaque_count(s) > 30);
    cairo_surface_destroy(s);
    [win close];
    pump(5);
}

#if CR_GTK == 3
/* A search field shows the icons of the program in the places of those of the theme: the picture of the entry around an
   icon is the background with that icon on it, and nothing else */
static void test_search_field_shows_the_icons_of_the_program(void) {
    [NSBundle addResourceDirectory:@"tests/data/icons"];
    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 20, 200, 28)];
    field.stringValue = @"a";
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 80)];
    [content addSubview:field];
    NSWindow *win = show_window(content, 240, 80, @"Search icons");
    GtkWidget *entry = _cr_gtk_test_find_type([field _gtkWidget], GTK_TYPE_ENTRY);
    ASSERT_TRUE(entry != NULL);
    cairo_surface_t *shown = render_widget(entry);
    ASSERT_TRUE(shown != NULL);
    cairo_surface_flush(shown);
    GtkStyleContext *style = gtk_widget_get_style_context(entry);
    GdkRGBA color;
    gtk_style_context_get_color(style, gtk_style_context_get_state(style), &color);
    NSColor *ink = [NSColor colorWithSRGBRed:color.red green:color.green blue:color.blue alpha:color.alpha * 0.5];
    int different[2] = { 0, 0 }, inked[2] = { 0, 0 };
    for (int i = 0; i < 2; i++) {
        GdkRectangle area;
        gtk_entry_get_icon_area(GTK_ENTRY(entry), i ? GTK_ENTRY_ICON_SECONDARY : GTK_ENTRY_ICON_PRIMARY, &area);
        int cx = area.x + area.width / 2, cy = area.y + area.height / 2;
        const unsigned char *data = cairo_image_surface_get_data(shown);
        int stride = cairo_image_surface_get_stride(shown);
        uint32_t back = *(const uint32_t *)(data + (cy - 8) * stride + cx * 4);
        cairo_surface_t *wanted = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width(shown),
                                                             cairo_image_surface_get_height(shown));
        cairo_t *cr = cairo_create(wanted);
        cairo_set_source_rgb(cr, (back >> 16 & 0xff) / 255.0, (back >> 8 & 0xff) / 255.0, (back & 0xff) / 255.0);
        cairo_paint(cr);
        _CRDrawIcon(cr, i ? CR_ICON_CLEAR : CR_ICON_SEARCH,
                    CGPointMake(area.x + area.width / 2.0, area.y + area.height / 2.0),
                    i ? CR_SEARCH_CLEAR_SIZE : CR_SEARCH_LENS_SIZE, ink);
        cairo_destroy(cr);
        cairo_surface_flush(wanted);
        const unsigned char *other = cairo_image_surface_get_data(wanted);
        int other_stride = cairo_image_surface_get_stride(wanted);
        for (int y = cy - 7; y <= cy + 7; y++) {
            for (int x = cx - 7; x <= cx + 7; x++) {
                uint32_t a = *(const uint32_t *)(data + y * stride + x * 4);
                uint32_t b = *(const uint32_t *)(other + y * other_stride + x * 4);
                if (abs((int)(a >> 8 & 0xff) - (int)(b >> 8 & 0xff)) > 12) different[i]++;
                if (abs((int)(b >> 8 & 0xff) - (int)(back >> 8 & 0xff)) > 60) inked[i]++;
            }
        }
        cairo_surface_destroy(wanted);
    }
    cairo_surface_destroy(shown);
    [win close];
    pump(5);
    ASSERT_EQ(different[0], 0);
    ASSERT_EQ(different[1], 0);
    ASSERT_TRUE(inked[0] > 15);
    ASSERT_TRUE(inked[1] > 50);
}
#endif

static void test_widgets_with_a_blank_icon_show_nothing(void) {
    NSImage *blank = [[NSImage alloc] initWithData:make_pdf(26, 26, "")];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSButton *button = [NSButton buttonWithImage:blank target:nil action:NULL];
    button.frame = NSMakeRect(20, 20, 80, 40);
    [content addSubview:button];
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(110, 10, 60, 60)];
    iv.image = blank;
    [content addSubview:iv];
    NSWindow *win = show_window(content, 200, 100, @"PDF Blank");
    GtkWidget *gimage = _cr_gtk_test_find_type([button _gtkWidget], GTK_TYPE_IMAGE);
    if (gimage) {   /* a widget is made for it (it is a valid image); it draws nothing */
        cairo_surface_t *s = render_widget(gimage);
        ASSERT_TRUE(s == NULL || surf_opaque_count(s) == 0);
        if (s) cairo_surface_destroy(s);
    }
    cairo_surface_t *v = render_widget([iv _gtkWidget]);
    ASSERT_TRUE(v == NULL || surf_opaque_count(v) == 0);
    if (v) cairo_surface_destroy(v);
    [win close];
    pump(5);
}

void run_nsimagepdf_tests(void) {
    RUN_TEST(test_all_icons_load_with_the_page_size_and_template_by_name);
    RUN_TEST(test_a_pdf_is_recognised_by_its_header_not_its_extension);
    RUN_TEST(test_corrupt_pdf_gives_nil);
    RUN_TEST(test_image_named_finds_the_pdf_and_prefers_it_over_the_png);
    RUN_TEST(test_pdf_size_equals_the_size_of_the_old_png);
    RUN_TEST(test_draw_at_2x_matches_the_bitmap_of_the_replay_exactly);
    RUN_TEST(test_draw_at_1x_renders_at_least_2x_and_scales_down);
    RUN_TEST(test_second_draw_hits_the_cache_and_another_size_renders);
    RUN_TEST(test_cache_stays_bounded_when_the_size_changes_continuously);
    RUN_TEST(test_lru_keeps_the_recently_used_entry);
    RUN_TEST(test_a_bitmap_in_use_survives_its_eviction);
    RUN_TEST(test_a_returned_bitmap_lives_as_long_as_the_pool);
    RUN_TEST(test_parsed_icon_is_shared_and_freed_with_the_last_image);
    RUN_TEST(test_creating_and_destroying_images_does_not_leak);
    RUN_TEST(test_template_tinted_red_draws_red_with_the_pdf_alpha);
    RUN_TEST(test_non_template_pdf_keeps_its_colours);
    RUN_TEST(test_alpha_of_the_pdf_is_kept_for_real_colours);
    RUN_TEST(test_blank_icon_is_valid_and_draws_nothing);
    RUN_TEST(test_draw_in_a_flipped_and_a_normal_context_is_upright);
    RUN_TEST(test_set_size_changes_the_drawn_size_not_the_icon);
    RUN_TEST(test_button_with_a_pdf_icon_shows_pixels);
    RUN_TEST(test_image_view_with_a_pdf_shows_pixels_and_does_not_rerender_when_idle);
    RUN_TEST(test_image_view_releases_its_pdf_when_it_goes_away);
    RUN_TEST(test_toolbar_item_with_a_pdf_icon_shows_pixels);
#if CR_GTK == 3
    RUN_TEST(test_search_field_shows_the_icons_of_the_program);
#endif
    RUN_TEST(test_widgets_with_a_blank_icon_show_nothing);
}
