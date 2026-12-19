/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The RTF reader of the About panel's credits (_CRRTFParse in gtk/CRAbout.m). Suite "aboutrtf" (--suite=aboutrtf).
 *
 * It gives the plain text and the bold and italic runs, which the panel puts into a GtkTextBuffer. The tests check
 * \uN and its fallback characters (\ucN, \uc0, a \'hh fallback, the group scope of \uc), negative numbers, surrogate
 * pairs, \'hh in Windows 1252, the special characters, the skipped groups, the bold and italic runs (in characters,
 * as GtkTextBuffer counts them), and a sample Credits.rtf (tests/data/Credits.rtf, with placeholder text only, in the
 * layout of a real macOS credits file).
 * The runs are written "start+length,start+length" in the assertions.
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static NSString *rtf_parse_bytes(const char *rtf, size_t len, NSArray<NSValue *> **bold, NSArray<NSValue *> **italic) {
    return _CRRTFParse((const uint8_t *)rtf, len, bold, italic);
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
    ASSERT_EQ(g_utf8_strlen(s.UTF8String, -1), 1);
    ASSERT_EQ(g_utf8_get_char(s.UTF8String), 0x8AD0);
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

    /* the runs count characters, not bytes or UTF-16 units: a character outside the BMP and an accent come first */
    s = rtf_parse("{\\rtf1\\uc0\\u-10179 \\u-9047 \\'e9\\b x\\par y}", &bold, &italic);
    ASSERT_STR_EQ(rtf_runs(bold).UTF8String, "2+3");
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
        gchar *contents = NULL;
        gsize len = 0;
        if (g_file_get_contents(candidates[i], &contents, &len, NULL)) {
            NSData *d = [NSData dataWithBytes:contents length:len];
            g_free(contents);
            return d;
        }
    }
    return nil;
}

static void test_the_shipped_credits_parse_into_clean_text(void) {
    NSData *data = credits_data();
    ASSERT_TRUE(data.length > 0);
    NSArray<NSValue *> *bold = nil, *italic = nil;
    NSString *s = rtf_parse_bytes((const char *)data.bytes, data.length, &bold, &italic);
    const char *text = s.UTF8String;
    ASSERT_TRUE(g_utf8_validate(text, -1, NULL));
    ASSERT_TRUE(strchr(text, '\\') == NULL); /* no raw control word */
    ASSERT_TRUE(strchr(text, '?') == NULL);  /* no stray fallback character */
    ASSERT_TRUE(strchr(text, '{') == NULL && strchr(text, '}') == NULL);
    ASSERT_TRUE(strstr(text, "fonttbl") == NULL && strstr(text, "Helvetica") == NULL && strstr(text, "colortbl") == NULL);
    ASSERT_TRUE(strstr(text, "Café Köln") != NULL);
    ASSERT_TRUE(strstr(text, "Kraków Team") != NULL);
    ASSERT_TRUE(strstr(text, "Copyright © 2000") != NULL);
    ASSERT_TRUE(strstr(text, "please see each plugin's copyright information.") != NULL);

    /* the two emoji of the first line are surrogate pairs with \uc0 */
    fprintf(stderr, "  (first characters: U+%04X U+%04X U+%04X)\n", g_utf8_get_char(text),
            g_utf8_get_char(g_utf8_next_char(text)), g_utf8_get_char(g_utf8_next_char(g_utf8_next_char(text))));
    ASSERT_TRUE(g_utf8_get_char(text) >= 0x10000);
    ASSERT_TRUE(g_utf8_get_char(g_utf8_next_char(text)) >= 0x10000);

    /* report the non-ASCII characters */
    NSMutableString *report = [NSMutableString string];
    for (const char *p = text; *p; p = g_utf8_next_char(p)) {
        gunichar c = g_utf8_get_char(p);
        if (c >= 0x80) [report appendFormat:@" U+%04X", (unsigned)c];
    }
    fprintf(stderr, "  (non-ASCII characters of Credits.rtf:%s)\n", report.UTF8String);

    /* the headings are bold, the names are not */
    const char *bolds[] = { "Example Application", "Project lead", "Contributors",
                            "Special thanks to", "Bundled libraries" };
    for (size_t i = 0; i < sizeof(bolds) / sizeof(bolds[0]); i++) {
        const char *p = strstr(text, bolds[i]);
        ASSERT_TRUE(p != NULL);
        NSUInteger from = (NSUInteger)g_utf8_pointer_to_offset(text, p);
        NSUInteger to = from + (NSUInteger)g_utf8_strlen(bolds[i], -1);
        BOOL covered = NO;
        for (NSValue *v in bold) {
            if (v.rangeValue.location <= from && v.rangeValue.location + v.rangeValue.length >= to) covered = YES;
        }
        ASSERT_TRUE(covered);
    }
    const char *plain = strstr(text, "Placeholder Name\n");
    ASSERT_TRUE(plain != NULL);
    NSUInteger at = (NSUInteger)g_utf8_pointer_to_offset(text, plain);
    for (NSValue *v in bold) {
        ASSERT_TRUE(!(at >= v.rangeValue.location && at < v.rangeValue.location + v.rangeValue.length));
    }
    ASSERT_EQ(bold.count, 5); /* the five headings */
    ASSERT_EQ(italic.count, 0);
}

void run_about_rtf_tests(void) {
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
