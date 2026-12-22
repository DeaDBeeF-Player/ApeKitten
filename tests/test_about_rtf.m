/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The credits of the About panel (_CRAboutCredits.m): the RTF reader and the choice of the credits. Suite "aboutrtf"
 * (--suite=aboutrtf), also part of the Windows test program.
 *
 * The reader gives an attributed string (the system font with bold and italic traits), which the panels show. The
 * tests check \uN and its fallback characters (\ucN, \uc0, a \'hh fallback, the group scope of \uc), negative numbers,
 * surrogate pairs, \'hh in Windows 1252, the special characters, the skipped groups, the bold and italic runs (UTF-16
 * ranges of the fonts, as the backends read them), that bold and italic runs are drawn differently, and a sample
 * Credits.rtf (tests/data/Credits.rtf, with placeholder text only, in the layout of a real macOS credits file).
 * The runs are written "start+length,start+length" in the assertions.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRAboutCredits.h"
#import "../ApeKitten/AppKit/_CRTextLayout.h"
#include <stdlib.h>
#ifndef _WIN32
#import "gtk_test_helpers.h"

/* Lets GTK handle what is pending */
static void pump(void) {
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}
#endif

/* The character at the start of the UTF-8 and, in *length, its bytes (0: it is not UTF-8) */
static uint32_t utf8_char(const char *p, int *length) {
    const unsigned char *s = (const unsigned char *)p;
    int n = s[0] < 0x80 ? 1 : (s[0] & 0xE0) == 0xC0 ? 2 : (s[0] & 0xF0) == 0xE0 ? 3 : (s[0] & 0xF8) == 0xF0 ? 4 : 0;
    uint32_t c = n > 1 ? s[0] & (0x7F >> n) : s[0];
    for (int i = 1; i < n; i++) {
        if ((s[i] & 0xC0) != 0x80) n = 0;
        else c = (c << 6) | (s[i] & 0x3F);
    }
    if (length) *length = n;
    return c;
}

/* The number of characters before `end` */
static NSUInteger utf8_count(const char *s, const char *end) {
    NSUInteger n = 0;
    for (; s < end; s++) n += (*s & 0xC0) != 0x80;
    return n;
}

/* The UTF-16 ranges of the attributed string whose font is bold or italic (merged where they touch), as NSValues */
static void font_runs(NSAttributedString *s, NSArray<NSValue *> **bold, NSArray<NSValue *> **italic) {
    NSMutableArray<NSValue *> *boldRuns = [NSMutableArray array], *italicRuns = [NSMutableArray array];
    void (^add)(NSMutableArray<NSValue *> *, NSRange) = ^(NSMutableArray<NSValue *> *runs, NSRange range) {
        NSValue *last = runs.lastObject;
        if (last && NSMaxRange(last.rangeValue) == range.location) {
            runs[runs.count - 1] = [NSValue valueWithRange:NSMakeRange(last.rangeValue.location,
                                                                           last.rangeValue.length + range.length)];
        } else {
            [runs addObject:[NSValue valueWithRange:range]];
        }
    };
    [s enumerateAttribute:NSFontAttributeName
                  inRange:NSMakeRange(0, s.length)
                  options:0
               usingBlock:^(id font, NSRange range, BOOL *stop) {
                   (void)stop;
                   if (!font) return;
                   if ([font isBold]) add(boldRuns, range);
                   if ([font isItalic]) add(italicRuns, range);
               }];
    if (bold) *bold = boldRuns;
    if (italic) *italic = italicRuns;
}

static NSString *rtf_parse_bytes(const char *rtf, size_t len, NSArray<NSValue *> **bold, NSArray<NSValue *> **italic) {
    NSAttributedString *s = _CRRTFAttributedString((const uint8_t *)rtf, len);
    font_runs(s, bold, italic);
    return s.string;
}

static NSString *rtf_parse(const char *rtf, NSArray<NSValue *> **bold, NSArray<NSValue *> **italic) {
    return rtf_parse_bytes(rtf, strlen(rtf), bold, italic);
}

/* Only the text */
static const char *rtf_text(const char *rtf) {
    return rtf_parse(rtf, NULL, NULL).UTF8String;
}

static NSString *rtf_runs(NSArray<NSValue *> *runs) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSValue *v in runs) {
        [parts addObject:[NSString stringWithFormat:@"%lu+%lu", (unsigned long)v.rangeValue.location,
                                                    (unsigned long)v.rangeValue.length]];
    }
    return [parts componentsJoinedByString:@","];
}

static void test_the_fallback_after_a_unicode_escape_is_skipped(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1 caf\\u233? ok}"), "café ok");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \\u233 ?x}"), "éx");         /* the space is the delimiter, ? the fallback */
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a\\u8226?b\\u8212?c}"), "a•b—c");
}

static void test_uc_sets_the_number_of_fallback_characters(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc2\\u233 xyz}"), "éz");   /* skips xy */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc2\\u233ab c}"), "é c"); /* skips ab */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u233 xyz}"), "éxyz"); /* none */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u233?}"), "é?");      /* nothing is skipped, ? is text */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc3\\u233 abcd}"), "éd");
}

static void test_a_hex_escape_is_one_fallback_character(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \\u233\\'e9z}"), "éz");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc2\\u233\\'e9\\'e9z}"), "éz");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc2\\u233\\'e9?z}"), "éz");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u233\\'e9}"), "éé"); /* with \uc0 it is text */
}

static void test_uc_is_scoped_to_its_group_and_the_fallback_stops_at_a_group_edge(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1{\\uc0 {\\uc2\\u233 xy}\\u233 ab}\\u233 ab}"), "ééabéb");
    ASSERT_STR_EQ(rtf_text("{\\rtf1{\\u233}x}"), "éx"); /* the fallback does not run over the } */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\u233"), "é");       /* nor over the end of the file */
}

static void test_negative_unicode_numbers_add_65536(void) {
    NSString *s = rtf_parse("{\\rtf1\\uc0\\u-30000 }", NULL, NULL);
    ASSERT_EQ(utf8_count(s.UTF8String, s.UTF8String + strlen(s.UTF8String)), 1);
    ASSERT_EQ(utf8_char(s.UTF8String, NULL), 0x8AD0);
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\u-3? ok}"), "� ok" /* 65533 */);
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\u-3?}"), "�");
}

static void test_surrogate_pairs_make_one_character(void) {
    /* U+1F4A9 = D83D DCA9, with the fallback after each half, with \uc0, and as negative numbers */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\u55357?\\u56489?x}"), "\U0001F4A9x");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u55357 \\u56489 x}"), "\U0001F4A9x");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u-10179 \\u-9047 x}"), "\U0001F4A9x");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc2\\u55357 ab\\u56489 cdx}"), "\U0001F4A9x");
    /* halves on their own are not valid text: a replacement character each, no invalid UTF-8 */
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u55357 x}"), "�x");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u56489 x}"), "�x");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u55357 \\u55357 \\u56489 }"), "�\U0001F4A9");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\uc0\\u55357 "), "�");
}

static void test_hex_escapes_are_windows_1252(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1 Boxd\\'f6rfer \\'a9 \\'e9}"), "Boxdörfer © é");
    ASSERT_STR_EQ(rtf_text("{\\rtf1\\'80 \\'93q\\'94 \\'85 \\'96 \\'97 \\'99 \\'8a \\'9f}"),
                  "€ “q” … – — ™ Š Ÿ");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a\\'4Fb\\'zz}"), "aObzz"); /* not hex: the escape is dropped */
}

static void test_plain_bytes_are_utf8_or_else_windows_1252(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \xc3\xa9 \xe2\x82\xac \xf0\x9f\x92\xa9}"), "é € \U0001F4A9");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 caf\xe9}"), "café");
    /* overlong, a surrogate, cut off: not UTF-8, each byte is a character */
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \xc0\xaf}"), "À¯");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \xed\xa0\x80}"), "í\u00a0€");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \xc3}"), "Ã");
    NSArray<NSValue *> *bold = nil;
    rtf_parse("{\\rtf1 \xc3\xa9\\b \xf0\x9f\x92\xa9x}", &bold, NULL); /* runs count UTF-16 units */
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "1+3");
}

static void test_special_characters_and_breaks(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a\\~b\\-c\\_d}"), "a b­c‑d");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a\\emdash b\\endash c\\bullet d}"), "a—b–c•d");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \\lquote a\\rquote \\ldblquote b\\rdblquote }"), "‘a’“b”");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a\\tab b\\par c\\line d\\\ne\\\r\nf}"), "a\tb\nc\nd\ne\nf");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 \\\\ \\{ \\} x}"), "\\ { } x");
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a\nb\r\nc}"), "abc"); /* a plain line end in the file is nothing */
}

static void test_fonts_colours_stylesheet_and_starred_groups_are_skipped(void) {
    ASSERT_STR_EQ(rtf_text("{\\rtf1{\\fonttbl{\\f0 Helvetica;}}{\\colortbl;\\red0\\green0\\blue0;}"
                           "{\\stylesheet{\\s0 Normal;}}{\\*\\generator Foo;}{\\info{\\title T}}{\\*\\expandedcolortbl;;}"
                           "\\pard\\f0\\fs24\\cf0 visible}"),
                  "visible");
    ASSERT_STR_EQ(rtf_text("{\\rtf1{\\*\\foo \\}x{y}}ok}"), "ok"); /* an escaped brace does not end the group */
    ASSERT_STR_EQ(rtf_text("{\\rtf1 a{\\pict\\wmetafile8 0123abcd}b}"), "ab");
}

static void test_bold_and_italic_runs(void) {
    NSArray<NSValue *> *bold = nil, *italic = nil;
    NSString *s = rtf_parse("{\\rtf1 plain \\b bold\\b0  more}", &bold, &italic);
    ASSERT_STR_EQ(s.UTF8String, "plain bold more");
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "6+4");
    ASSERT_STR_EQ(rtf_runs(italic).UTF8String, "");

    /* bold and italic are scoped to their group */
    s = rtf_parse("{\\rtf1 a{\\b b}c{\\i d}e{\\b\\i fg}h}", &bold, &italic);
    ASSERT_STR_EQ(s.UTF8String, "abcdefgh");
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "1+1,5+2");
    ASSERT_STR_EQ(rtf_runs(italic).UTF8String, "3+1,5+2");

    /* runs which touch are one; \i0, \b0 and \plain end them; \b with a 0 parameter is off */
    s = rtf_parse("{\\rtf1\\b ab\\i cd\\i0 ef\\b0 g\\i h\\plain i\\b0 }", &bold, &italic);
    ASSERT_STR_EQ(s.UTF8String, "abcdefghi");
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "0+6");
    ASSERT_STR_EQ(rtf_runs(italic).UTF8String, "2+2,7+1");

    /* the runs count UTF-16 units, not bytes or characters: a character outside the BMP (two) and an accent come first */
    s = rtf_parse("{\\rtf1\\uc0\\u-10179 \\u-9047 \\'e9\\b x\\par y}", &bold, &italic);
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "3+3");
}

static void test_the_group_scope_restores_the_run_after_a_nested_group(void) {
    NSArray<NSValue *> *bold = nil;
    rtf_parse("{\\rtf1 {\\b a{\\b0 b}c}d}", &bold, NULL);
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "0+1,2+1");
}

/* The path of the sample Credits.rtf: the current directory is the root of ApeKitten */
static NSData *credits_data(void) {
    const char *candidates[] = { getenv("APEKITTEN_TEST_CREDITS_RTF"), "tests/data/Credits.rtf", "../tests/data/Credits.rtf" };
    for (size_t i = 0; i < sizeof(candidates) / sizeof(candidates[0]); i++) {
        if (!candidates[i]) continue;
        NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:candidates[i]]];
        if (d) return d;
    }
    return nil;
}

static void test_the_shipped_credits_parse_into_clean_text(void) {
    NSData *data = credits_data();
    ASSERT_TRUE(data.length > 0);
    NSArray<NSValue *> *bold = nil, *italic = nil;
    NSString *s = rtf_parse_bytes((const char *)data.bytes, data.length, &bold, &italic);
    const char *text = s.UTF8String;
    for (const char *p = text; *p;) {
        int length;
        utf8_char(p, &length);
        ASSERT_TRUE(length > 0);
        p += length;
    }
    ASSERT_TRUE(strchr(text, '\\') == NULL); /* no raw control word */
    ASSERT_TRUE(strchr(text, '?') == NULL);  /* no stray fallback character */
    ASSERT_TRUE(strchr(text, '{') == NULL && strchr(text, '}') == NULL);
    ASSERT_TRUE(strstr(text, "fonttbl") == NULL && strstr(text, "Helvetica") == NULL && strstr(text, "colortbl") == NULL);
    ASSERT_TRUE(strstr(text, "Café Köln") != NULL);
    ASSERT_TRUE(strstr(text, "Kraków Team") != NULL);
    ASSERT_TRUE(strstr(text, "Copyright © 2000") != NULL);
    ASSERT_TRUE(strstr(text, "please see each plugin's copyright information.") != NULL);

    /* the two emoji of the first line are surrogate pairs with \uc0 */
    int first;
    ASSERT_TRUE(utf8_char(text, &first) >= 0x10000);
    ASSERT_TRUE(utf8_char(text + first, NULL) >= 0x10000);

    /* the headings are bold, the names are not */
    const char *bolds[] = { "Example Application", "Project lead", "Contributors",
                            "Special thanks to", "Bundled libraries" };
    for (size_t i = 0; i < sizeof(bolds) / sizeof(bolds[0]); i++) {
        NSRange found = [s rangeOfString:@(bolds[i])]; /* UTF-16, like the runs */
        ASSERT_TRUE(found.location != NSNotFound);
        BOOL covered = NO;
        for (NSValue *v in bold) {
            if (v.rangeValue.location <= found.location && NSMaxRange(v.rangeValue) >= NSMaxRange(found)) covered = YES;
        }
        ASSERT_TRUE(covered);
    }
    NSRange plain = [s rangeOfString:@"Placeholder Name\n"];
    ASSERT_TRUE(plain.location != NSNotFound);
    NSUInteger at = plain.location;
    for (NSValue *v in bold) {
        ASSERT_TRUE(!(at >= v.rangeValue.location && at < v.rangeValue.location + v.rangeValue.length));
    }
    ASSERT_EQ(bold.count, 5); /* the five headings */
    ASSERT_EQ(italic.count, 0);
}

/* APEKITTEN_RESOURCE_PATH: where the main bundle looks first; NULL takes it away */
static void set_resource_path(const char *path) {
#ifdef _WIN32
    _putenv_s("APEKITTEN_RESOURCE_PATH", path ? path : "");
#else
    if (path) setenv("APEKITTEN_RESOURCE_PATH", path, 1);
    else unsetenv("APEKITTEN_RESOURCE_PATH");
#endif
}

static void test_the_credits_of_the_options(void) {
    NSArray<NSValue *> *bold = nil, *italic = nil;
    NSDictionary *sections = @{
        @"CreditSections" : @[
            @{@"title" : @"Áuthors", @"names" : @[ @"A", @"B" ]}, @{@"title" : @"no names"},
            @{@"title" : @"Art", @"names" : @[ @"C" ]}
        ],
        @"License" : @"Free."
    };
    NSAttributedString *credits = _CRAboutCredits(sections);
    font_runs(credits, &bold, &italic);
    ASSERT_STR_EQ(credits.string.UTF8String, "Áuthors\n\n    A\n    B\n\nArt\n\n    C\n\nFree.");
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "0+7,22+3");
    ASSERT_STR_EQ(rtf_runs(italic).UTF8String, "");

    /* "Credits" comes first: a string or an attributed string */
    NSMutableDictionary *options = [sections mutableCopy];
    options[@"Credits"] = @"As given";
    credits = _CRAboutCredits(options);
    font_runs(credits, &bold, &italic);
    ASSERT_STR_EQ(credits.string.UTF8String, "As given");
    ASSERT_EQ(bold.count, 0);
    NSMutableAttributedString *given = [[NSMutableAttributedString alloc] initWithString:@"Attributed"];
    [given addAttribute:NSFontAttributeName
                  value:[[NSFontManager sharedFontManager] convertFont:[NSFont systemFontOfSize:12]
                                                           toHaveTrait:NSItalicFontMask]
                  range:NSMakeRange(2, 3)];
    options[@"Credits"] = given;
    credits = _CRAboutCredits(options);
    font_runs(credits, &bold, &italic);
    ASSERT_STR_EQ(credits.string.UTF8String, "Attributed"); /* as it is */
    ASSERT_STR_EQ(rtf_runs(italic).UTF8String, "2+3");

    ASSERT_STR_EQ(_CRAboutCredits(@{}).string.UTF8String, "");
    ASSERT_STR_EQ(_CRAboutCredits(nil).string.UTF8String, "");
}

static void test_credits_rtf_of_the_bundle_comes_before_the_sections(void) {
    ASSERT_TRUE(credits_data().length > 0);
    NSArray<NSValue *> *bold = nil;
    set_resource_path("tests/data");
    NSAttributedString *file = _CRAboutCredits(@{@"License" : @"Free."});
    NSAttributedString *given = _CRAboutCredits(@{@"Credits" : @"As given"});
    set_resource_path(NULL);
    font_runs(file, &bold, NULL);
    ASSERT_TRUE(strstr(file.string.UTF8String, "Kraków Team") != NULL);
    ASSERT_TRUE(strstr(file.string.UTF8String, "Free.") == NULL);
    ASSERT_EQ(bold.count, 5);
    ASSERT_STR_EQ(given.string.UTF8String, "As given");
}

/* Every character of the credits has a font of the same family and size; only the traits differ */
static void test_every_character_has_a_font(void) {
    set_resource_path("tests/data");
    NSAttributedString *file = _CRAboutCredits(@{});
    set_resource_path(NULL);
    ASSERT_TRUE(file.length > 0);
    __block NSUInteger covered = 0, bolds = 0;
    __block BOOL same = YES;
    NSFont *regular = [NSFont systemFontOfSize:12];
    [file enumerateAttribute:NSFontAttributeName
                     inRange:NSMakeRange(0, file.length)
                     options:0
                  usingBlock:^(id font, NSRange range, BOOL *stop) {
                      (void)stop;
                      if (![font isKindOfClass:[NSFont class]]) return;
                      covered += range.length;
                      if ([font isBold]) bolds += range.length;
                      if ([font pointSize] != 12 || ![[font familyName] isEqualToString:[regular familyName]]) same = NO;
                  }];
    ASSERT_TRUE(same);
    ASSERT_EQ(covered, file.length);
    ASSERT_TRUE(bolds > 0 && bolds < file.length);
}

enum { InkW = 160, InkH = 40 };

/* The text of an RTF document drawn by the shared layout: the pixels of a bitmap, to free */
static uint32_t *draw_rtf(const char *rtf) {
    NSAttributedString *s = _CRRTFAttributedString((const uint8_t *)rtf, strlen(rtf));
    NSMutableAttributedString *m = [s mutableCopy];
    [m addAttribute:NSForegroundColorAttributeName value:[NSColor blackColor] range:NSMakeRange(0, m.length)];
    _CRTextLayout *layout = [[_CRTextLayout alloc] initWithAttributedString:m
                                                                      width:0
                                                              lineBreakMode:NSLineBreakByWordWrapping
                                                                   maxLines:0];
    uint32_t *pixels = calloc((size_t)InkW * InkH, 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, InkW, InkH, 8, InkW * 4, space,
                                                 (uint32_t)kCGImageAlphaNoneSkipFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillRect(context, CGRectMake(0, 0, InkW, InkH));
    CGContextTranslateCTM(context, 0, InkH);
    CGContextScaleCTM(context, 1, -1);
    [layout drawAtPoint:NSMakePoint(4, 8) inContext:context];
    CGContextRelease(context);
    return pixels;
}

static double ink_of(const uint32_t *p) {
    double sum = 0;
    for (size_t i = 0; i < (size_t)InkW * InkH; i++) {
        sum += 255 - (((p[i] >> 16) & 255) + ((p[i] >> 8) & 255) + (p[i] & 255)) / 3.0;
    }
    return sum;
}

/* The bold and italic runs of the credits are drawn: not as the plain ones */
static void test_bold_and_italic_credits_are_drawn_differently(void) {
    uint32_t *plain = draw_rtf("{\\rtf1 Hamburg Illini}");
    uint32_t *bold = draw_rtf("{\\rtf1\\b Hamburg Illini}");
    uint32_t *italic = draw_rtf("{\\rtf1\\i Hamburg Illini}");
    uint32_t *both = draw_rtf("{\\rtf1\\b\\i Hamburg Illini}");
    size_t bytes = (size_t)InkW * InkH * 4;
    ASSERT_TRUE(ink_of(plain) > 500);
    ASSERT_TRUE(memcmp(plain, bold, bytes) != 0);
    ASSERT_TRUE(memcmp(plain, italic, bytes) != 0);
    ASSERT_TRUE(memcmp(bold, italic, bytes) != 0);
    ASSERT_TRUE(memcmp(both, bold, bytes) != 0);
    ASSERT_TRUE(ink_of(bold) > ink_of(plain)); /* heavier strokes */
    free(plain);
    free(bold);
    free(italic);
    free(both);
}

#ifndef _WIN32
/* The credits view of the About panel on GTK: tags where the fonts of the runs are bold or italic, found by the
   characters (code points) although the runs are UTF-16 ranges: an emoji comes first */
static void test_the_gtk_about_panel_tags_the_runs_of_the_fonts(void) {
    NSFontManager *manager = [NSFontManager sharedFontManager];
    NSMutableAttributedString *credits = [[NSMutableAttributedString alloc] initWithString:@"\U0001F600 ab cd"];
    NSFont *base = [NSFont systemFontOfSize:12];
    [credits addAttribute:NSFontAttributeName value:base range:NSMakeRange(0, credits.length)];
    [credits addAttribute:NSFontAttributeName
                    value:[manager convertFont:base toHaveTrait:NSBoldFontMask]
                    range:NSMakeRange(3, 2)]; /* "ab", UTF-16 3..5, characters 2..4 */
    [credits addAttribute:NSFontAttributeName
                    value:[manager convertFont:base toHaveTrait:NSItalicFontMask]
                    range:NSMakeRange(6, 2)]; /* "cd" */
    [[NSApplication sharedApplication] orderFrontStandardAboutPanelWithOptions:@{
        @"ApplicationName" : @"Credits Test", @"Credits" : credits
    }];
    pump();
    GtkWidget *view = NULL, *window = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !view; l = l->next) {
        view = _cr_gtk_test_find_type(GTK_WIDGET(l->data), GTK_TYPE_TEXT_VIEW);
        if (view) window = GTK_WIDGET(l->data);
    }
    _cr_gtk_toplevels_free(tops);
    ASSERT_TRUE(view != NULL);
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(view));
    GtkTextTagTable *table = gtk_text_buffer_get_tag_table(buf);
    GtkTextTag *bold = gtk_text_tag_table_lookup(table, "bold"), *italic = gtk_text_tag_table_lookup(table, "italic");
    ASSERT_TRUE(bold && italic);
    BOOL isBold[8], isItalic[8];
    for (int i = 0; i < 8; i++) {
        GtkTextIter at;
        gtk_text_buffer_get_iter_at_offset(buf, &at, i);
        isBold[i] = gtk_text_iter_has_tag(&at, bold);
        isItalic[i] = gtk_text_iter_has_tag(&at, italic);
    }
    /* characters: emoji, space, a, b, space, c, d */
    BOOL wantBold[8] = { NO, NO, YES, YES, NO, NO, NO, NO };
    BOOL wantItalic[8] = { NO, NO, NO, NO, NO, YES, YES, NO };
    for (int i = 0; i < 7; i++) {
        ASSERT_EQ(isBold[i], wantBold[i]);
        ASSERT_EQ(isItalic[i], wantItalic[i]);
    }
    _cr_gtk_window_destroy(window);
    pump();
}

/* The widget itself or the first one below it with this name */
static GtkWidget *find_named(GtkWidget *w, const char *name) {
    if (!w) return NULL;
    if (strcmp(gtk_widget_get_name(w), name) == 0) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *found = find_named(c, name);
        if (found) return found;
    }
    return NULL;
}

/* Shows the About panel with these options; the storage type of its icon (-1: no icon), the panel closed again */
static int about_icon_storage(NSDictionary *options) {
    [[NSApplication sharedApplication] orderFrontStandardAboutPanelWithOptions:options];
    pump();
    GtkWidget *icon = NULL, *window = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !icon; l = l->next) {
        icon = find_named(GTK_WIDGET(l->data), "cr-about-icon");
        if (icon) window = GTK_WIDGET(l->data);
    }
    _cr_gtk_toplevels_free(tops);
    int storage = icon && GTK_IS_IMAGE(icon) ? (int)gtk_image_get_storage_type(GTK_IMAGE(icon)) : -1;
    if (window) _cr_gtk_window_destroy(window);
    pump();
    return storage;
}

/* As in AppKit, the icon of the About panel is the "ApplicationIcon" option, else the application's icon image, else
   the icon of the program (by its name) */
static void test_the_gtk_about_panel_shows_the_application_icon(void) {
    NSImage *red = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor redColor] setFill];
        NSRectFill(r);
        return YES;
    }];
    NSImage *before = NSApp.applicationIconImage;
    int fromOption = about_icon_storage(@{ @"ApplicationName" : @"Icon Test", @"ApplicationIcon" : red });
    NSApp.applicationIconImage = red;
    int fromApplication = about_icon_storage(@{ @"ApplicationName" : @"Icon Test" });
    NSApp.applicationIconImage = before;
    ASSERT_TRUE(fromOption != -1 && fromOption != GTK_IMAGE_ICON_NAME && fromOption != GTK_IMAGE_EMPTY);
    ASSERT_EQ(fromApplication, fromOption);
    if (!before && g_get_prgname()) {
        ASSERT_EQ(about_icon_storage(@{ @"ApplicationName" : @"Icon Test" }), GTK_IMAGE_ICON_NAME);
    }
}
#endif

void run_about_rtf_tests(void) {
#ifndef _WIN32
    RUN_TEST(test_the_gtk_about_panel_tags_the_runs_of_the_fonts);
    RUN_TEST(test_the_gtk_about_panel_shows_the_application_icon);
#endif
    RUN_TEST(test_the_credits_of_the_options);
    RUN_TEST(test_credits_rtf_of_the_bundle_comes_before_the_sections);
    RUN_TEST(test_every_character_has_a_font);
    RUN_TEST(test_bold_and_italic_credits_are_drawn_differently);
    RUN_TEST(test_plain_bytes_are_utf8_or_else_windows_1252);
    RUN_TEST(test_the_fallback_after_a_unicode_escape_is_skipped);
    RUN_TEST(test_uc_sets_the_number_of_fallback_characters);
    RUN_TEST(test_a_hex_escape_is_one_fallback_character);
    RUN_TEST(test_uc_is_scoped_to_its_group_and_the_fallback_stops_at_a_group_edge);
    RUN_TEST(test_negative_unicode_numbers_add_65536);
    RUN_TEST(test_surrogate_pairs_make_one_character);
    RUN_TEST(test_hex_escapes_are_windows_1252);
    RUN_TEST(test_special_characters_and_breaks);
    RUN_TEST(test_fonts_colours_stylesheet_and_starred_groups_are_skipped);
    RUN_TEST(test_bold_and_italic_runs);
    RUN_TEST(test_the_group_scope_restores_the_run_after_a_nested_group);
    RUN_TEST(test_the_shipped_credits_parse_into_clean_text);
}
