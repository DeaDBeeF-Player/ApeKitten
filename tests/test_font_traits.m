/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Italic and weights of fonts (suite "fonttraits"; --suite=fonttraits, part of the Windows test program too): the
 * traits of NSFont (NSFontManager, NSFontDescriptor symbolic traits, the weights of systemFontOfSize:weight:), the
 * CRFontTraits which the text primitives of backend/_crb_text.h take, and the layout of attributed strings and the drawn
 * labels, which carry the traits of the font of each run. The relations are asserted, not the metrics of one font:
 * the fonts differ between the backends. The slant is measured on the pixels of a bitmap context (y axis down): the
 * stem of a row of capital I leans to the right, so the centre of the ink of its top quarter is right of that of its
 * bottom quarter, which for an upright font it is not. On Windows GDI+ has regular and bold only: medium is regular,
 * semibold is bold, and a family without an italic face is drawn sheared. Also which names fontWithName: takes.
 * CR_TEST_SHOTS (a folder): fonttraits-styles-<backend>.png, four lines (regular, bold, italic, bold italic), enlarged.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRTextLayout.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#import "../ApeKitten/AppKit/backend/_crb_text.h"
#include "render_view.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include <dlfcn.h>
#endif

#define ASSERT_NSEQ(a, b) ASSERT_TRUE([(a) isEqualToString:(b)])

enum { CanvasW = 200, CanvasH = 100 };

typedef struct {
    CGContextRef context;
    uint32_t *pixels;
} Canvas;

static Canvas canvas_make(void) {
    Canvas c;
    c.pixels = calloc((size_t)CanvasW * CanvasH, 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    c.context = CGBitmapContextCreate(c.pixels, CanvasW, CanvasH, 8, CanvasW * 4, space,
                                      (uint32_t)kCGImageAlphaNoneSkipFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(c.context, 1, 1, 1, 1);
    CGContextFillRect(c.context, CGRectMake(0, 0, CanvasW, CanvasH));
    CGContextTranslateCTM(c.context, 0, CanvasH);
    CGContextScaleCTM(c.context, 1, -1);
    return c;
}

static void canvas_free(Canvas c) {
    CGContextRelease(c.context);
    free(c.pixels);
}

/* How dark a pixel is, 0 to 255 */
static int darkness(Canvas c, int x, int y) {
    uint32_t p = c.pixels[(size_t)y * CanvasW + (size_t)x];
    return 255 - (int)((((p >> 16) & 255) + ((p >> 8) & 255) + (p & 255)) / 3);
}

/* The total darkness, which grows with the ink */
static double ink_total(Canvas c) {
    double sum = 0;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) sum += darkness(c, x, y);
    }
    return sum;
}

/* How far right the centre of the ink of the top quarter of its rows is of that of the bottom quarter, in pixels
   (a stem which leans to the right: positive; upright: about 0). NAN without ink. */
static double slant_of(Canvas c) {
    int top = -1, bottom = -1;
    for (int y = 0; y < CanvasH; y++) {
        double row = 0;
        for (int x = 0; x < CanvasW; x++) row += darkness(c, x, y);
        if (row > 200) {
            if (top < 0) top = y;
            bottom = y;
        }
    }
    if (top < 0) return NAN;
    int quarter = (bottom - top + 1) / 4;
    if (quarter < 1) quarter = 1;
    double centre[2] = { 0, 0 };
    for (int part = 0; part < 2; part++) {
        double sum = 0, weighted = 0;
        int from = part == 0 ? top : bottom - quarter + 1;
        for (int y = from; y < from + quarter; y++) {
            for (int x = 0; x < CanvasW; x++) {
                int d = darkness(c, x, y);
                sum += d;
                weighted += (double)d * x;
            }
        }
        centre[part] = sum > 0 ? weighted / sum : 0;
    }
    return centre[0] - centre[1];
}

static NSString *family(void) {
    return [NSFont systemFontOfSize:13].fontName;
}

static const CGFloat kBlack[4] = { 0, 0, 0, 1 };

/* A row of capital I of 40 points drawn with the traits, on a canvas of its own */
static Canvas stems(CRFontTraits traits) {
    Canvas c = canvas_make();
    _crb_text_draw_run(c.context, 10, 70, family(), 40, traits, kBlack, "IIII", 4);
    return c;
}

static CGFloat measure(CGFloat size, CRFontTraits traits, const char *text) {
    return _crb_text_measure_run(family(), size, traits, text, strlen(text));
}

/* --- The fonts --- */

static void test_font_traits_manager_converts_italic_and_bold(void) {
    NSFontManager *m = [NSFontManager sharedFontManager];
    NSFont *plain = [NSFont systemFontOfSize:14];
    ASSERT_TRUE(!plain.isItalic && !plain.isBold);
    NSFont *italic = [m convertFont:plain toHaveTrait:NSItalicFontMask];
    ASSERT_TRUE(italic.isItalic && !italic.isBold);
    ASSERT_DOUBLE_EQ(italic.pointSize, 14, 0.001);
    ASSERT_NSEQ(italic.fontName, plain.fontName);
    NSFont *both = [m convertFont:italic toHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(both.isItalic && both.isBold);
    NSFont *bold = [m convertFont:both toNotHaveTrait:NSItalicFontMask];
    ASSERT_TRUE(!bold.isItalic && bold.isBold);
    ASSERT_TRUE([bold isEqual:[NSFont boldSystemFontOfSize:14]]); /* the system font stays the system font */
    NSFont *onlyItalic = [m convertFont:both toHaveTrait:NSUnboldFontMask];
    ASSERT_TRUE(onlyItalic.isItalic && !onlyItalic.isBold);
    ASSERT_TRUE([[m convertFont:italic toNotHaveTrait:NSUnitalicFontMask] isItalic]);
    ASSERT_TRUE(![[m convertFont:italic toHaveTrait:NSUnitalicFontMask] isItalic]);
    /* a named family stays that family */
    NSFont *serif = [NSFont fontWithName:@"Serif" size:12];
    NSFont *serifItalic = [m convertFont:serif toHaveTrait:NSItalicFontMask];
    ASSERT_NSEQ(serifItalic.fontName, serif.fontName);
    ASSERT_TRUE(serifItalic.isItalic);
    NSFont *none = nil;
    ASSERT_TRUE([m convertFont:none toHaveTrait:NSItalicFontMask] == nil);
    /* the traits as a mask */
    ASSERT_EQ([m traitsOfFont:plain], NSUnboldFontMask | NSUnitalicFontMask);
    ASSERT_EQ([m traitsOfFont:both], NSBoldFontMask | NSItalicFontMask);
    ASSERT_EQ([m traitsOfFont:italic], NSUnboldFontMask | NSItalicFontMask);
}

static void test_font_traits_descriptor_round_trip(void) {
    NSFont *plain = [NSFont systemFontOfSize:14];
    NSFontDescriptor *d = plain.fontDescriptor;
    ASSERT_EQ(d.symbolicTraits, 0);
    ASSERT_DOUBLE_EQ(d.pointSize, 14, 0.001);
    NSFontDescriptor *di = [d fontDescriptorWithSymbolicTraits:NSFontDescriptorTraitItalic];
    NSFont *italic = [NSFont fontWithDescriptor:di size:0];
    ASSERT_TRUE(italic.isItalic && !italic.isBold);
    ASSERT_DOUBLE_EQ(italic.pointSize, 14, 0.001); /* size 0: the descriptor's */
    ASSERT_EQ(italic.fontDescriptor.symbolicTraits, NSFontDescriptorTraitItalic);
    ASSERT_DOUBLE_EQ([NSFont fontWithDescriptor:di size:20].pointSize, 20, 0.001);
    NSFontDescriptor *both = [di fontDescriptorWithSymbolicTraits:NSFontDescriptorTraitItalic | NSFontDescriptorTraitBold];
    NSFont *boldItalic = [NSFont fontWithDescriptor:both size:0];
    ASSERT_TRUE(boldItalic.isItalic && boldItalic.isBold);
    ASSERT_EQ(boldItalic.fontDescriptor.symbolicTraits, NSFontDescriptorTraitItalic | NSFontDescriptorTraitBold);
    NSFont *back = [NSFont fontWithDescriptor:[both fontDescriptorWithSymbolicTraits:0] size:0];
    ASSERT_TRUE(!back.isItalic && !back.isBold);
    ASSERT_TRUE([back isEqual:plain]);
    /* the family and the size */
    NSFontDescriptor *serif = [NSFontDescriptor fontDescriptorWithName:@"Serif" size:11];
    NSFont *serifItalic = [NSFont fontWithDescriptor:[serif fontDescriptorWithSymbolicTraits:NSFontDescriptorTraitItalic]
                                                size:0];
    ASSERT_NSEQ(serifItalic.fontName, @"Serif");
    ASSERT_TRUE(serifItalic.isItalic);
    ASSERT_DOUBLE_EQ(serifItalic.pointSize, 11, 0.001);
    NSFontDescriptor *moved = [di fontDescriptorWithFamily:@"Serif"];
    ASSERT_NSEQ([NSFont fontWithDescriptor:moved size:0].fontName, @"Serif");
    ASSERT_TRUE([NSFont fontWithDescriptor:moved size:0].isItalic);
    ASSERT_DOUBLE_EQ([di fontDescriptorWithSize:9].pointSize, 9, 0.001);
    ASSERT_TRUE([[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular].fontDescriptor symbolicTraits] &
                NSFontDescriptorTraitMonoSpace);
    /* a semibold font keeps its weight when the descriptor is asked for bold again */
    NSFont *semibold = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    NSFont *semiItalic = [NSFont fontWithDescriptor:[semibold.fontDescriptor
                                                        fontDescriptorWithSymbolicTraits:NSFontDescriptorTraitBold |
                                                                                         NSFontDescriptorTraitItalic]
                                               size:0];
    ASSERT_TRUE(semiItalic.isBold && semiItalic.isItalic);
    ASSERT_TRUE(_CRFontTraits(semiItalic) & CRFontTraitSemibold);
}

static void test_font_traits_weights(void) {
    NSFont *regular = [NSFont systemFontOfSize:14 weight:NSFontWeightRegular];
    NSFont *medium = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
    NSFont *semibold = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    NSFont *bold = [NSFont systemFontOfSize:14 weight:NSFontWeightBold];
    ASSERT_TRUE(!regular.isBold && !medium.isBold && semibold.isBold && bold.isBold);
    NSFontManager *m = [NSFontManager sharedFontManager];
    ASSERT_EQ([m weightOfFont:regular], 5);
    ASSERT_EQ([m weightOfFont:medium], 6);
    ASSERT_EQ([m weightOfFont:semibold], 8);
    ASSERT_EQ([m weightOfFont:bold], 9);
    ASSERT_EQ(_CRFontTraits(regular), CRFontTraitsRegular);
    ASSERT_EQ(_CRFontTraits(medium), CRFontTraitMedium);
    ASSERT_EQ(_CRFontTraits(semibold), CRFontTraitBold | CRFontTraitSemibold);
    ASSERT_EQ(_CRFontTraits(bold), CRFontTraitBold);
    /* the weights in between do not make fonts which are not there: they are the nearest of the four */
    ASSERT_EQ(_CRFontTraits([NSFont systemFontOfSize:14 weight:-0.4]), CRFontTraitsRegular);
    ASSERT_EQ(_CRFontTraits([NSFont systemFontOfSize:14 weight:0.62]), CRFontTraitBold);
    /* a bold font is made regular and back, a medium one is not touched by "not bold" */
    ASSERT_TRUE(![m convertFont:semibold toNotHaveTrait:NSBoldFontMask].isBold);
    ASSERT_TRUE([m convertFont:medium toNotHaveTrait:NSBoldFontMask] == medium);
    ASSERT_TRUE([m convertFont:semibold toHaveTrait:NSBoldFontMask] == semibold);
    NSFont *mono = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightBold];
    ASSERT_TRUE(mono.isBold);
}

/* --- fontWithName: and fonts which do not exist --- */

static void test_font_name_unknown_is_nil(void) {
    ASSERT_TRUE([NSFont fontWithName:@"NoSuchFontAnywhere" size:12] == nil);
    ASSERT_TRUE([NSFont fontWithName:@"No Such Font Anywhere, With A Name Longer Than Any Face" size:12] == nil);
    ASSERT_TRUE([NSFont fontWithName:@"" size:12] == nil);
    /* asked again */
    ASSERT_TRUE([NSFont fontWithName:@"NoSuchFontAnywhere" size:14] == nil);
}

/* The same for descriptors (measured on macOS) */
static void test_font_descriptor_unknown_is_nil(void) {
    NSFontDescriptor *unknown = [NSFontDescriptor fontDescriptorWithName:@"NoSuchFontAnywhere" size:12];
    ASSERT_TRUE(unknown != nil);
    ASSERT_TRUE([NSFont fontWithDescriptor:unknown size:12] == nil);
    ASSERT_TRUE([NSFont fontWithDescriptor:unknown size:0] == nil);
    ASSERT_TRUE([NSFont fontWithDescriptor:[unknown fontDescriptorWithSize:9] size:0] == nil);
    ASSERT_TRUE([NSFont fontWithDescriptor:[unknown fontDescriptorWithSymbolicTraits:NSFontDescriptorTraitBold]
                                      size:12] == nil);
    ASSERT_TRUE([NSFont fontWithDescriptor:[NSFontDescriptor fontDescriptorWithName:@"" size:12] size:12] == nil);
    NSFontDescriptor *serif = [NSFont fontWithName:@"Serif" size:12].fontDescriptor;
    ASSERT_TRUE([NSFont fontWithDescriptor:serif size:0] != nil);
    ASSERT_TRUE([NSFont fontWithDescriptor:[serif fontDescriptorWithFamily:@"NoSuchFamily"] size:12] == nil);
    /* a descriptor of the system font which gets an unknown family still is the system font */
    NSFont *plain = [NSFont systemFontOfSize:12];
    NSFont *fallback = [NSFont fontWithDescriptor:[plain.fontDescriptor fontDescriptorWithFamily:@"NoSuchFamily"] size:0];
    ASSERT_TRUE([fallback isEqual:plain]);
    /* the descriptor of a font always makes that font */
    NSFont *mono = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    ASSERT_TRUE([[NSFont fontWithDescriptor:mono.fontDescriptor size:0] isEqual:mono]);
}

static void test_font_name_known_is_found(void) {
    /* the generic names */
    for (NSString *name in @[ @"Sans", @"Sans-Serif", @"Serif", @"Monospace", @"monospace", @"serif" ]) {
        NSFont *font = [NSFont fontWithName:name size:12];
        ASSERT_TRUE(font != nil);
        ASSERT_NSEQ(font.fontName, name);
        ASSERT_DOUBLE_EQ(font.pointSize, 12, 0.001);
    }
    /* the name of the system font, and each installed family, in any case */
    ASSERT_TRUE([NSFont fontWithName:family() size:12] != nil);
    for (NSString *name in [[NSFontManager sharedFontManager] availableFontFamilies]) {
        ASSERT_TRUE([NSFont fontWithName:name size:12] != nil);
        ASSERT_TRUE([NSFont fontWithName:name.lowercaseString size:12] != nil);
    }
    ASSERT_TRUE([NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular] != nil);
}

/* A name which the system resolves on purpose is a font, one which only gets the common replacement is not */
static void test_font_name_alias_of_the_system_is_found(void) {
#ifdef _WIN32
    ASSERT_TRUE([NSFont fontWithName:@"MS Shell Dlg" size:12] != nil);
#else
    ASSERT_TRUE([NSFont fontWithName:@"mono" size:12] != nil);
    void *lib = dlopen("libfontconfig.so.1", RTLD_LAZY);
    ASSERT_TRUE(lib != NULL);
    void *(*current)(void) = NULL;
    int (*load)(void *, const unsigned char *, int) = NULL;
    *(void **)&current = dlsym(lib, "FcConfigGetCurrent");
    *(void **)&load = dlsym(lib, "FcConfigParseAndLoadFromMemory");
    ASSERT_TRUE(current && load);
    ASSERT_TRUE([NSFont fontWithName:@"CR Test Same" size:12] == nil);
    ASSERT_TRUE([NSFont fontWithName:@"CR Test Prefer" size:12] == nil);
    NSString *installed = nil;
    for (NSString *name in [[NSFontManager sharedFontManager] availableFontFamilies]) {
        if (![@[ @"Sans", @"Serif", @"Monospace", @"System-ui" ] containsObject:name]) installed = name;
    }
    ASSERT_TRUE(installed != nil);
    NSString *xml = [NSString stringWithFormat:
        @"<?xml version=\"1.0\"?><!DOCTYPE fontconfig SYSTEM \"urn:fontconfig:fonts.dtd\"><fontconfig>"
         "<alias binding=\"same\"><family>CR Test Same</family><accept><family>%@</family></accept></alias>"
         "<alias><family>CR Test Prefer</family><prefer><family>%@</family></prefer></alias>"
         "<alias><family>CR Test Class</family><default><family>sans-serif</family></default></alias>"
         "<alias binding=\"same\"><family>CR Test Gone</family><accept><family>CR Not Installed</family></accept></alias>"
         "</fontconfig>", installed, installed];
    ASSERT_TRUE(load(current(), (const unsigned char *)xml.UTF8String, 1));
    ASSERT_TRUE([NSFont fontWithName:@"CR Test Same" size:12] != nil);
    ASSERT_TRUE([NSFont fontWithName:@"CR Test Prefer" size:12] != nil);
    /* only said to be a sans serif font, and an alias of a font which is not there either */
    ASSERT_TRUE([NSFont fontWithName:@"CR Test Class" size:12] == nil);
    ASSERT_TRUE([NSFont fontWithName:@"CR Test Gone" size:12] == nil);
#endif
}

static void test_font_traits_fonts_differ_per_trait(void) {
    NSFontManager *m = [NSFontManager sharedFontManager];
    NSFont *regular = [NSFont systemFontOfSize:14];
    NSFont *bold = [NSFont boldSystemFontOfSize:14];
    NSFont *italic = [m convertFont:regular toHaveTrait:NSItalicFontMask];
    NSFont *both = [m convertFont:bold toHaveTrait:NSItalicFontMask];
    NSFont *medium = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
    NSArray<NSFont *> *fonts = @[ regular, bold, italic, both, medium ];
    for (NSUInteger i = 0; i < fonts.count; i++) {
        for (NSUInteger j = 0; j < fonts.count; j++) {
            ASSERT_EQ([fonts[i] isEqual:fonts[j]], i == j);
        }
    }
    NSSet *set = [NSSet setWithArray:fonts];
    ASSERT_EQ(set.count, 5);
    /* what is made the same way is equal (a cache keyed by the font finds it) */
    ASSERT_TRUE([italic isEqual:[m convertFont:[NSFont systemFontOfSize:14] toHaveTrait:NSItalicFontMask]]);
    ASSERT_EQ(italic.hash, [m convertFont:[NSFont systemFontOfSize:14] toHaveTrait:NSItalicFontMask].hash);
    ASSERT_TRUE(![italic isEqual:[m convertFont:[NSFont systemFontOfSize:15] toHaveTrait:NSItalicFontMask]]);
    /* a table keyed by the font (as a cache of fonts or of layouts is) finds each of them, and only itself */
    ASSERT_TRUE([set containsObject:[m convertFont:[NSFont systemFontOfSize:14] toHaveTrait:NSItalicFontMask]]);
    ASSERT_EQ([fonts indexOfObject:[m convertFont:[NSFont systemFontOfSize:14] toHaveTrait:NSItalicFontMask]], 2);
    ASSERT_TRUE(![set containsObject:[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold]]);
    ASSERT_EQ([fonts indexOfObject:[NSFont boldSystemFontOfSize:14]], 1);
}

static void test_font_traits_existing_bold_is_unchanged(void) {
    NSFont *bold = [NSFont boldSystemFontOfSize:13];
    ASSERT_TRUE(bold.isBold && !bold.isItalic);
    ASSERT_EQ(_CRFontTraits(bold), CRFontTraitBold);
    ASSERT_EQ(_CRFontTraits(nil), CRFontTraitsRegular);
    /* a BOOL is the traits of before: YES is bold, NO regular */
    const char *text = "Hamburgefonstiv";
    ASSERT_DOUBLE_EQ(_crb_text_measure_run(family(), 16, YES, text, strlen(text)), measure(16, CRFontTraitBold, text), 0.0001);
    ASSERT_DOUBLE_EQ(_crb_text_measure_run(family(), 16, NO, text, strlen(text)), measure(16, CRFontTraitsRegular, text), 0.0001);
    ASSERT_TRUE(measure(16, CRFontTraitBold, text) >= measure(16, CRFontTraitsRegular, text) - 0.5);
    Canvas a = canvas_make(), b = canvas_make();
    _crb_text_draw_run(a.context, 10, 50, family(), 16, YES, kBlack, text, strlen(text));
    _crb_text_draw_run(b.context, 10, 50, family(), 16, CRFontTraitBold, kBlack, text, strlen(text));
    int same = memcmp(a.pixels, b.pixels, (size_t)CanvasW * CanvasH * 4) == 0;
    canvas_free(a);
    canvas_free(b);
    ASSERT_TRUE(same);
    /* the bold of NSFontManager is the bold system font of before */
    NSFont *converted = [[NSFontManager sharedFontManager] convertFont:[NSFont systemFontOfSize:13] toHaveTrait:NSBoldFontMask];
    ASSERT_TRUE([converted isEqual:bold]);
    /* a named family with a style in its name is a family (as before) */
    ASSERT_NSEQ([NSFont fontWithName:@"Serif" size:12].fontName, @"Serif");
}

/* --- The backend --- */

static void test_font_traits_metrics_are_sane(void) {
    const char *text = "Hamburgefonstiv";
    CGFloat regular = measure(20, CRFontTraitsRegular, text);
    CGFloat italic = measure(20, CRFontTraitItalic, text);
    CGFloat both = measure(20, CRFontTraitBold | CRFontTraitItalic, text);
    ASSERT_TRUE(regular > 20);
    ASSERT_TRUE(italic > regular * 0.8 && italic < regular * 1.25);
    ASSERT_TRUE(both > regular * 0.8 && both < regular * 1.45);
    ASSERT_TRUE(both >= italic - 0.5);
    CGFloat ar, dr, lr, ai, di, li;
    _crb_font_metrics(family(), 20, CRFontTraitsRegular, &ar, &dr, &lr);
    _crb_font_metrics(family(), 20, CRFontTraitItalic, &ai, &di, &li);
    ASSERT_DOUBLE_EQ(ai, ar, 3.0);
    ASSERT_DOUBLE_EQ(di, dr, 3.0);
    ASSERT_TRUE(ai > 8 && ai < 40 && di >= 0 && li >= 0);
    /* nothing, and an empty run, with the traits */
    ASSERT_DOUBLE_EQ(_crb_text_measure_run(family(), 20, CRFontTraitItalic, "", 0), 0, 0.0001);
    /* the runs of an italic font add up as those of others do */
    CGFloat whole = measure(16, CRFontTraitItalic, "1234567890");
    CGFloat parts = measure(16, CRFontTraitItalic, "12345") + measure(16, CRFontTraitItalic, "67890");
    ASSERT_DOUBLE_EQ(whole, parts, 2.0);
}

static void test_font_traits_italic_slants_the_pixels(void) {
    Canvas regular = stems(CRFontTraitsRegular), italic = stems(CRFontTraitItalic);
    double upright = slant_of(regular), leaning = slant_of(italic);
    int differ = memcmp(regular.pixels, italic.pixels, (size_t)CanvasW * CanvasH * 4) != 0;
    canvas_free(regular);
    canvas_free(italic);
    ASSERT_TRUE(differ);
    ASSERT_TRUE(!isnan(upright) && !isnan(leaning));
    ASSERT_TRUE(fabs(upright) < 1.0);
    ASSERT_TRUE(leaning > 2.0); /* 40 points: the stem moves some 3 pixels over half its height */
    ASSERT_TRUE(leaning < 12.0);
}

static void test_font_traits_bold_italic_differs_from_both(void) {
    Canvas regular = stems(CRFontTraitsRegular), bold = stems(CRFontTraitBold), italic = stems(CRFontTraitItalic),
           both = stems(CRFontTraitBold | CRFontTraitItalic);
    size_t bytes = (size_t)CanvasW * CanvasH * 4;
    int differFromItalic = memcmp(both.pixels, italic.pixels, bytes) != 0;
    int differFromBold = memcmp(both.pixels, bold.pixels, bytes) != 0;
    int differFromRegular = memcmp(both.pixels, regular.pixels, bytes) != 0;
    int boldDiffers = memcmp(bold.pixels, regular.pixels, bytes) != 0;
    double inkItalic = ink_total(italic), inkBoth = ink_total(both), inkRegular = ink_total(regular), inkBold = ink_total(bold);
    double slantBoth = slant_of(both), slantBold = slant_of(bold);
    canvas_free(regular);
    canvas_free(bold);
    canvas_free(italic);
    canvas_free(both);
    ASSERT_TRUE(differFromItalic && differFromBold && differFromRegular && boldDiffers);
    ASSERT_TRUE(inkBold > inkRegular * 1.05);
    ASSERT_TRUE(inkBoth > inkItalic * 1.05); /* the heavier strokes of the bold italic */
    ASSERT_TRUE(slantBoth > 2.0);
    ASSERT_TRUE(fabs(slantBold) < 1.0);
}

static void test_font_traits_weights_widths_are_ordered(void) {
    const char *text = "Hamburgefonstiv Hamburgefonstiv";
    CGFloat regular = measure(20, CRFontTraitsRegular, text);
    CGFloat medium = measure(20, CRFontTraitMedium, text);
    CGFloat semibold = measure(20, CRFontTraitBold | CRFontTraitSemibold, text);
    CGFloat bold = measure(20, CRFontTraitBold, text);
    ASSERT_TRUE(regular <= medium + 0.01);
    ASSERT_TRUE(medium <= semibold + 0.01);
    ASSERT_TRUE(semibold <= bold + 0.01);
    ASSERT_TRUE(bold > regular);
    /* the weights drawn: a heavier one has at least as much ink */
    Canvas r = canvas_make(), m = canvas_make(), b = canvas_make();
    _crb_text_draw_run(r.context, 4, 50, family(), 20, CRFontTraitsRegular, kBlack, text, strlen(text));
    _crb_text_draw_run(m.context, 4, 50, family(), 20, CRFontTraitMedium, kBlack, text, strlen(text));
    _crb_text_draw_run(b.context, 4, 50, family(), 20, CRFontTraitBold, kBlack, text, strlen(text));
    double inkR = ink_total(r), inkM = ink_total(m), inkB = ink_total(b);
    canvas_free(r);
    canvas_free(m);
    canvas_free(b);
    ASSERT_TRUE(inkM >= inkR * 0.99);
    ASSERT_TRUE(inkB > inkR * 1.05);
    ASSERT_TRUE(inkB >= inkM * 0.99);
}

static void test_font_traits_layout_of_a_whole_text_with_italic(void) {
    /* _crb_text_create (the layout of the backend, for plain strings): italic changes the picture, not the size much */
    Canvas regular = canvas_make(), italic = canvas_make();
    CGContextTranslateCTM(regular.context, 10, 20);
    CGContextTranslateCTM(italic.context, 10, 20);
    CRTextLayoutRef a = _crb_text_create(regular.context, @"IIII", family(), 40, CRFontTraitsRegular, CRTextAlignmentLeft, 0);
    CRTextLayoutRef b = _crb_text_create(italic.context, @"IIII", family(), 40, CRFontTraitItalic, CRTextAlignmentLeft, 0);
    ASSERT_TRUE(a && b);
    NSSize sa = _crb_text_size(a), sb = _crb_text_size(b);
    _crb_text_draw(a, regular.context, kBlack);
    _crb_text_draw(b, italic.context, kBlack);
    _crb_text_release(a);
    _crb_text_release(b);
    double upright = slant_of(regular), leaning = slant_of(italic);
    canvas_free(regular);
    canvas_free(italic);
    ASSERT_TRUE(sb.width > sa.width * 0.8 && sb.width < sa.width * 1.25);
    ASSERT_TRUE(fabs(sb.height - sa.height) <= 6);
    ASSERT_TRUE(fabs(upright) < 1.0);
    ASSERT_TRUE(leaning > 2.0);
}

/* --- The layout of attributed strings --- */

static NSMutableAttributedString *sentence(void) {
    NSFontManager *m = [NSFontManager sharedFontManager];
    NSFont *plain = [NSFont systemFontOfSize:20];
    NSFont *italic = [m convertFont:plain toHaveTrait:NSItalicFontMask];
    NSFont *both = [m convertFont:italic toHaveTrait:NSBoldFontMask];
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc]
        initWithString:@"Plain slanted heavy end"
            attributes:@{ NSFontAttributeName : plain, NSForegroundColorAttributeName : [NSColor blackColor] }];
    [s addAttribute:NSFontAttributeName value:italic range:NSMakeRange(6, 7)];
    [s addAttribute:NSFontAttributeName value:both range:NSMakeRange(14, 5)];
    return s;
}

static void test_font_traits_attributed_runs_lay_out_and_draw(void) {
    NSAttributedString *s = sentence();
    _CRTextLayout *l = [[_CRTextLayout alloc] initWithAttributedString:s width:0 lineBreakMode:NSLineBreakByWordWrapping maxLines:0];
    ASSERT_EQ(l.lines.count, 1);
    _CRTextLayoutRun *plainRun = nil, *italicRun = nil, *bothRun = nil;
    CGFloat total = 0;
    for (_CRTextLayoutRun *run in l.lines[0].runs) {
        total += run.width;
        if ([run.text hasPrefix:@"Plain"]) plainRun = run;
        else if ([run.text isEqualToString:@"slanted"]) italicRun = run;
        else if ([run.text isEqualToString:@"heavy"]) bothRun = run;
    }
    ASSERT_TRUE(plainRun && italicRun && bothRun);
    ASSERT_TRUE(!plainRun.italic && !plainRun.bold);
    ASSERT_TRUE(italicRun.italic && !italicRun.bold);
    ASSERT_TRUE(bothRun.italic && bothRun.bold);
    ASSERT_EQ(italicRun.fontTraits, CRFontTraitItalic);
    ASSERT_EQ(bothRun.fontTraits, CRFontTraitBold | CRFontTraitItalic);
    ASSERT_TRUE(italicRun.x >= plainRun.x + plainRun.width - 0.5);
    ASSERT_DOUBLE_EQ(l.size.width, total, 1.5);
    /* the width of the run is that of its font */
    ASSERT_DOUBLE_EQ(italicRun.width, measure(20, CRFontTraitItalic, "slanted"), 1.5);
    /* the same text all regular is not the same picture: the traits reach the drawing */
    NSMutableAttributedString *flat = [[NSMutableAttributedString alloc] initWithString:s.string attributes:@{
        NSFontAttributeName : [NSFont systemFontOfSize:20], NSForegroundColorAttributeName : [NSColor blackColor] }];
    _CRTextLayout *lf = [[_CRTextLayout alloc] initWithAttributedString:flat width:0 lineBreakMode:NSLineBreakByWordWrapping maxLines:0];
    Canvas c1 = canvas_make(), c2 = canvas_make();
    [l drawAtPoint:NSMakePoint(4, 20) inContext:c1.context];
    [lf drawAtPoint:NSMakePoint(4, 20) inContext:c2.context];
    int differ = memcmp(c1.pixels, c2.pixels, (size_t)CanvasW * CanvasH * 4) != 0;
    double ink1 = ink_total(c1);
    canvas_free(c1);
    canvas_free(c2);
    ASSERT_TRUE(differ);
    ASSERT_TRUE(ink1 > 500);
    /* wrapped narrower: the italic run is wrapped as a word, in its own font */
    _CRTextLayout *narrow = [[_CRTextLayout alloc] initWithAttributedString:s width:120 lineBreakMode:NSLineBreakByWordWrapping maxLines:0];
    ASSERT_TRUE(narrow.lines.count >= 2);
    BOOL found = NO;
    for (_CRTextLayoutLine *line in narrow.lines) {
        for (_CRTextLayoutRun *run in line.runs) found = found || (run.italic && [run.text rangeOfString:@"slanted"].location != (NSUInteger)NSNotFound);
    }
    ASSERT_TRUE(found);
}

static void test_font_traits_obliqueness_attribute_slants(void) {
    NSFont *font = [NSFont systemFontOfSize:40];
    NSDictionary *plain = @{ NSFontAttributeName : font, NSForegroundColorAttributeName : [NSColor blackColor] };
    NSDictionary *leaning = @{ NSFontAttributeName : font, NSForegroundColorAttributeName : [NSColor blackColor],
                               NSObliquenessAttributeName : @0.25 };
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:@"IIII" attributes:plain];
    NSAttributedString *b = [[NSAttributedString alloc] initWithString:@"IIII" attributes:leaning];
    _CRTextLayout *la = [[_CRTextLayout alloc] initWithAttributedString:a width:0 lineBreakMode:NSLineBreakByWordWrapping maxLines:0];
    _CRTextLayout *lb = [[_CRTextLayout alloc] initWithAttributedString:b width:0 lineBreakMode:NSLineBreakByWordWrapping maxLines:0];
    ASSERT_TRUE(!la.lines[0].runs[0].italic && lb.lines[0].runs[0].italic);
    ASSERT_DOUBLE_EQ(la.size.width, lb.size.width, 0.5); /* a slant does not move the next letter */
    Canvas ca = canvas_make(), cb = canvas_make();
    [la drawAtPoint:NSMakePoint(10, 20) inContext:ca.context];
    [lb drawAtPoint:NSMakePoint(10, 20) inContext:cb.context];
    double upright = slant_of(ca), slanted = slant_of(cb);
    double inkA = ink_total(ca), inkB = ink_total(cb);
    canvas_free(ca);
    canvas_free(cb);
    ASSERT_TRUE(fabs(upright) < 1.0);
    ASSERT_TRUE(slanted > 2.0 && slanted < 14.0);
    ASSERT_DOUBLE_EQ(inkB, inkA, inkA * 0.1); /* the same ink, only sheared */
    /* with an underline: the line is not sheared (it is horizontal, so the same number of rows has ink) */
    NSMutableDictionary *underlined = [leaning mutableCopy];
    underlined[NSUnderlineStyleAttributeName] = @1;
    NSAttributedString *u = [[NSAttributedString alloc] initWithString:@"IIII" attributes:underlined];
    _CRTextLayout *lu = [[_CRTextLayout alloc] initWithAttributedString:u width:0 lineBreakMode:NSLineBreakByWordWrapping maxLines:0];
    Canvas cu = canvas_make();
    [lu drawAtPoint:NSMakePoint(10, 20) inContext:cu.context];
    double inkU = ink_total(cu);
    canvas_free(cu);
    ASSERT_TRUE(inkU > inkB);
}

/* --- Labels --- */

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

static NSAttributedString *two_runs(BOOL italicSecond) {
    NSFont *plain = [NSFont systemFontOfSize:20];
    NSFont *second = italicSecond ? [[NSFontManager sharedFontManager] convertFont:plain toHaveTrait:NSItalicFontMask] : plain;
    NSColor *black = [NSColor blackColor]; /* one object: runs are told apart by what isEqual says of the colours */
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"IIII "
                                                                attributes:@{ NSFontAttributeName : plain,
                                                                              NSForegroundColorAttributeName : black }]];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"IIII"
                                                                attributes:@{ NSFontAttributeName : second,
                                                                              NSForegroundColorAttributeName : black }]];
    return s;
}

static CRRender render_label(NSAttributedString *string, BOOL *drawn) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.attributedStringValue = string;
    if (drawn) *drawn = [label _isDrawnLabel];
    [NSApplication sharedApplication];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 60)];
    NSSize size = label.intrinsicContentSize;
    label.frame = NSMakeRect(10, 10, ceil(size.width), ceil(size.height));
    [root addSubview:label];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 60)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump();
    [root setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(root);
    [window close];
    return r;
}

static void test_font_traits_label_with_an_italic_run_is_drawn(void) {
    /* a run which differs only by its font being italic is a run of its own: the label is the shared drawing */
    BOOL drawnItalic = NO, drawnFlat = YES;
    CRRender italic = render_label(two_runs(YES), &drawnItalic);
    CRRender flat = render_label(two_runs(NO), &drawnFlat);
    ASSERT_TRUE(drawnItalic && !drawnFlat);
    ASSERT_TRUE(italic.pixels && flat.pixels && italic.width == flat.width && italic.height == flat.height);
    int differ = memcmp(italic.pixels, flat.pixels, (size_t)italic.width * (size_t)italic.height * sizeof(unsigned)) != 0;
    render_free(italic);
    render_free(flat);
    ASSERT_TRUE(differ);
}

/* --- A picture --- */

static void test_font_traits_picture(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    enum { Zoom = 4, W = 200, H = 100 };
    Canvas c = canvas_make();
    struct { CRFontTraits traits; const char *text; } lines[] = {
        { CRFontTraitsRegular, "Regular Hamburgefonstiv" },
        { CRFontTraitBold, "Bold Hamburgefonstiv" },
        { CRFontTraitItalic, "Italic Hamburgefonstiv" },
        { CRFontTraitBold | CRFontTraitItalic, "Bold italic Hamburgefonstiv" },
    };
    for (size_t i = 0; i < 4; i++) {
        _crb_text_draw_run(c.context, 6, 20 + 22 * (CGFloat)i, family(), 15, lines[i].traits, kBlack, lines[i].text,
                           strlen(lines[i].text));
    }
    uint32_t *out = malloc((size_t)W * Zoom * H * Zoom * 4);
    for (int y = 0; y < H * Zoom; y++) {
        for (int x = 0; x < W * Zoom; x++) {
            out[(size_t)y * W * Zoom + (size_t)x] = c.pixels[(size_t)(y / Zoom) * W + (size_t)(x / Zoom)] | 0xff000000;
        }
    }
#ifdef _WIN32
    NSString *path = [NSString stringWithFormat:@"%s/fonttraits-styles-windows.png", folder];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef big = CGBitmapContextCreate(out, W * Zoom, H * Zoom, 8, W * Zoom * 4, space,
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
    NSString *path = [NSString stringWithFormat:@"%s/fonttraits-styles-gtk%d.png", folder, CR_GTK];
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)out, CAIRO_FORMAT_RGB24, W * Zoom, H * Zoom,
                                                              W * Zoom * 4);
    cairo_surface_write_to_png(s, path.UTF8String);
    cairo_surface_destroy(s);
#endif
    free(out);
    canvas_free(c);
}

void run_fonttraits_tests(void) {
    RUN_TEST(test_font_traits_manager_converts_italic_and_bold);
    RUN_TEST(test_font_traits_descriptor_round_trip);
    RUN_TEST(test_font_traits_weights);
    RUN_TEST(test_font_name_unknown_is_nil);
    RUN_TEST(test_font_descriptor_unknown_is_nil);
    RUN_TEST(test_font_name_known_is_found);
    RUN_TEST(test_font_name_alias_of_the_system_is_found);
    RUN_TEST(test_font_traits_fonts_differ_per_trait);
    RUN_TEST(test_font_traits_existing_bold_is_unchanged);
    RUN_TEST(test_font_traits_metrics_are_sane);
    RUN_TEST(test_font_traits_italic_slants_the_pixels);
    RUN_TEST(test_font_traits_bold_italic_differs_from_both);
    RUN_TEST(test_font_traits_weights_widths_are_ordered);
    RUN_TEST(test_font_traits_layout_of_a_whole_text_with_italic);
    RUN_TEST(test_font_traits_attributed_runs_lay_out_and_draw);
    RUN_TEST(test_font_traits_obliqueness_attribute_slants);
    RUN_TEST(test_font_traits_label_with_an_italic_run_is_drawn);
    RUN_TEST(test_font_traits_picture);
}
