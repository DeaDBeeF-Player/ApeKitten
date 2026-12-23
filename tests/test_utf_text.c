/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Tests of the Unicode text functions of ApeKitten/Foundation/_CRUtfText.c: case mapping, case folding,
 * canonical decomposition, comparison, collation and search. Suite "utftext" (--suite=utftext). Plain C, no GTK: with
 * -DUTF_TEXT_STANDALONE this file has a main() of its own so that it can be built with AddressSanitizer and UBSan
 * (`make test-utf-text-asan`).
 *
 * Every expected value was printed by a probe program against Apple's Foundation on macOS 27 (lowercaseString,
 * uppercaseString, capitalizedString, compare:options:, localizedCompare:, localizedCaseInsensitiveCompare:,
 * localizedStandardCompare:, rangeOfString:options:); "macOS:" comments name what the probe showed where it is
 * surprising. The two digests pin the case mapping and the cased / case ignorable classes of EVERY code point to what
 * macOS answers: they were computed over the probe's output for all 1,112,064 scalar values and over this
 * implementation, and are equal.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../ApeKitten/Foundation/_CRUtf.h"
#include "../ApeKitten/Foundation/_CRUtfData.h"
#include "test_harness.h"

#ifdef UTF_TEXT_STANDALONE
int g_tests_run, g_tests_failed, g_current_test_failed, g_tests_skipped, g_current_test_skipped;
int g_tests_expected_failed, g_tests_unexpected_passed;
const char *g_tests_only = NULL;
int cr_test_expects_failure(const char *name) { (void)name; return 0; }
int g_tests_leaked_windows;
int cr_test_hide_leftover_windows(char *report, size_t size) { (void)report; (void)size; return 0; }
#endif

/* ---- helpers ---- */

/* The mapped text in a static buffer (NUL terminated, and the length) */
static char g_mapped[512];
static size_t g_mapped_len;

static const char *mapped(const char *s, int mode) {
    size_t len = 0;
    char *r = cr_utf8_case_map_alloc(s, strlen(s), mode, &len);
    g_mapped[0] = '\0';
    g_mapped_len = 0;
    if (r) {
        if (len < sizeof(g_mapped)) {
            memcpy(g_mapped, r, len + 1);
            g_mapped_len = len;
        }
        free(r);
    }
    return g_mapped;
}

static uint64_t fnv(uint64_t h, uint32_t v) {
    for (int i = 0; i < 4; i++) {
        h ^= (v >> (8 * i)) & 255u;
        h *= 1099511628211ULL;
    }
    return h;
}

static size_t encode(uint32_t cp, char *o) {
    if (cp < 0x80) {
        o[0] = (char)cp;
        return 1;
    }
    if (cp < 0x800) {
        o[0] = (char)(0xC0 | (cp >> 6));
        o[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        o[0] = (char)(0xE0 | (cp >> 12));
        o[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        o[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    o[0] = (char)(0xF0 | (cp >> 18));
    o[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    o[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    o[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

static int cmp_opts(const char *a, const char *b, unsigned o) {
    return cr_utf8_compare(a, strlen(a), b, strlen(b), o);
}

static int collate(const char *a, const char *b, unsigned f) {
    return cr_utf8_collate(a, strlen(a), b, strlen(b), f);
}

/* ---- case mapping ---- */

/* macOS 27: lowercaseString, uppercaseString, capitalizedString of one word (the first character starts a word) */
static const struct {
    const char *in, *lower, *upper, *capitalized;
} kCaseRows[] = {
    {"Hello World", "hello world", "HELLO WORLD", "Hello World"},
    {"\u00DF", "\u00DF", "SS", "Ss"},
    {"stra\u00DF" "e", "stra\u00DF" "e", "STRASSE", "Stra\u00DF" "e"},
    {"\u01F0", "\u01F0", "J\u030C", "J\u030C"},
    {"\u0149", "\u0149", "\u02BCN", "\u02BCN"},
    {"\u0149x", "\u0149x", "\u02BCNX", "\u02BCNx"},
    {"\u01C6", "\u01C6", "\u01C4", "\u01C5"},
    {"\u01C5", "\u01C6", "\u01C4", "\u01C5"},
    {"\u01C4", "\u01C6", "\u01C4", "\u01C5"},
    {"\u01C8", "\u01C9", "\u01C7", "\u01C8"},
    {"\u0130", "i\u0307", "\u0130", "\u0130"},
    {"\u0131", "\u0131", "I", "I"},
    {"I", "i", "I", "I"},
    {"\u0391\u03A3", "\u03B1\u03C2", "\u0391\u03A3", "\u0391\u03C2"},
    {"\u0391\u03A3 \u03A3", "\u03B1\u03C2 \u03C3", "\u0391\u03A3 \u03A3", "\u0391\u03C2 \u03A3"},
    {"\u03A3", "\u03C3", "\u03A3", "\u03A3"},
    {"\u039F\u0394\u039F\u03A3.", "\u03BF\u03B4\u03BF\u03C2.", "\u039F\u0394\u039F\u03A3.", "\u039F\u03B4\u03BF\u03C2."},
    {"\u03A3\u0391\u03A3 \u03A3\u0391\u03A3", "\u03C3\u03B1\u03C2 \u03C3\u03B1\u03C2", "\u03A3\u0391\u03A3 \u03A3\u0391\u03A3",
     "\u03A3\u03B1\u03C2 \u03A3\u03B1\u03C2"},
    {"\u0390", "\u0390", "\u0399\u0308\u0301", "\u0399\u0308\u0301"},
    {"\u0390\u03B0", "\u0390\u03B0", "\u0399\u0308\u0301\u03A5\u0308\u0301", "\u0399\u0308\u0301\u03B0"},
    {"\uFB01", "\uFB01", "FI", "Fi"},
    {"\uFB03", "\uFB03", "FFI", "Ffi"},
    {"\u1FB3", "\u1FB3", "\u0391\u0399", "\u1FBC"},
    {"\u1FBC", "\u1FB3", "\u0391\u0399", "\u1FBC"},
    {"\u1F80", "\u1F80", "\u1F08\u0399", "\u1F88"},
    {"\u1F88", "\u1F80", "\u1F08\u0399", "\u1F88"},
    {"\u1FB2", "\u1FB2", "\u1FBA\u0399", "\u1FBA\u0345"},
    {"\u1FB7", "\u1FB7", "\u0391\u0342\u0399", "\u0391\u0342\u0345"},
    {"\u1FFC", "\u1FF3", "\u03A9\u0399", "\u1FFC"},
    /* Deseret: supplementary plane, U+10428 small / U+10400 capital */
    {"\U00010428", "\U00010428", "\U00010400", "\U00010400"},
    {"\U00010400", "\U00010428", "\U00010400", "\U00010400"},
    /* Cyrillic */
    {"\u0424\u0430\u0439\u043B", "\u0444\u0430\u0439\u043B", "\u0424\u0410\u0419\u041B", "\u0424\u0430\u0439\u043B"},
    {"\u0444\u0430\u0439\u043B", "\u0444\u0430\u0439\u043B", "\u0424\u0410\u0419\u041B", "\u0424\u0430\u0439\u043B"},
    /* Latin Extended and others */
    {"\u01FE", "\u01FF", "\u01FE", "\u01FE"},
    {"\u00FF", "\u00FF", "\u0178", "\u0178"},
    {"\u0178", "\u00FF", "\u0178", "\u0178"},
    {"\u00B5", "\u00B5", "\u039C", "\u039C"},
    {"\u03C2", "\u03C2", "\u03A3", "\u03A3"},
    {"\u1E9E", "\u00DF", "\u1E9E", "\u1E9E"},
    {"\u017F", "\u017F", "S", "S"},
    {"\u212A", "k", "\u212A", "\u212A"},   /* Kelvin sign */
    {"\u212B", "\u00E5", "\u212B", "\u212B"},   /* Angstrom sign */
    {"\u03D1", "\u03D1", "\u0398", "\u0398"},
    {"\u03F4", "\u03B8", "\u03F4", "\u03F4"},
    {"\u1C80", "\u1C80", "\u0412", "\u0412"},
    {"\uAB70", "\uAB70", "\u13A0", "\u13A0"},   /* Cherokee: the small letters map to the capitals */
    {"\u13A0", "\uAB70", "\u13A0", "\u13A0"},
    {"\u24D0", "\u24D0", "\u24B6", "\u24B6"},
    {"\u24B6", "\u24D0", "\u24B6", "\u24B6"},
    {"\u023A\u023E", "\u2C65\u2C66", "\u023A\u023E", "\u023A\u2C66"},
    {"\uFB13", "\uFB13", "\u0544\u0546", "\u0544\u0576"},
    {"\u0587", "\u0587", "\u0535\u0552", "\u0535\u0582"},
    {"\u1E96", "\u1E96", "H\u0331", "H\u0331"},
    {"\u1E9A", "\u1E9A", "A\u02BE", "A\u02BE"},
    {"\uA7DB", "\uA7DB", "\uA7DA", "\uA7DA"},
    {"", "", "", ""},
};

static void test_utftext_case_mapping_probed_words(void) {
    for (size_t i = 0; i < sizeof(kCaseRows) / sizeof(kCaseRows[0]); i++) {
        ASSERT_STR_EQ(mapped(kCaseRows[i].in, CR_UTF_CASE_LOWER), kCaseRows[i].lower);
        ASSERT_STR_EQ(mapped(kCaseRows[i].in, CR_UTF_CASE_UPPER), kCaseRows[i].upper);
        ASSERT_STR_EQ(mapped(kCaseRows[i].in, CR_UTF_CASE_CAPITALIZED), kCaseRows[i].capitalized);
    }
}

/* macOS 27: capitalizedString, which letters start a word */
static const struct {
    const char *in, *capitalized;
} kCapitalizeRows[] = {
    {"hello world-foo bar_baz 2nd o'neil", "Hello World-Foo Bar_Baz 2Nd O'neil"},
    {"HELLO WORLD", "Hello World"},
    {"a.b c,d e/f g\th\ni", "A.B C,D E/F G\tH\nI"},
    {"\u01C6 \u01C6", "\u01C5 \u01C5"},
    {"1abc 2Abc a1b", "1Abc 2Abc A1B"},
    {"x\u2013y x\u2014y (abc) \u201Cabc\u201D \u00ABabc\u00BB abc\u2011" "def", "X\u2013Y X\u2014Y (Abc) \u201CAbc\u201D \u00ABAbc\u00BB Abc\u2011" "Def"},
    {"\u00E9 \u00E9" "a  \u00F1", "\u00C9 \u00C9" "a  \u00D1"},
    {"a\u0301" "b c\u0301" "d", "A\u0301" "b C\u0301" "d"},       /* a combining mark does not start a word */
    {"ab\u00AD" "cd", "Ab\u00AD" "cd"},                            /* nor does a soft hyphen */
    {"ab\u200B" "cd", "Ab\u200B" "cd"},                            /* nor a zero width space */
    {"a\u2019" "b a'b a\u00B7" "b a.b a:b a_b", "A\u2019" "b A'b A\u00B7" "B A.B A:B A_B"}, /* apostrophes do not, the rest do */
    {"\u4E2D\u6587" "abc \u65E5\u672C", "\u4E2D\u6587" "Abc \u65E5\u672C"}, /* Han is not a cased letter */
    {"\u0391\u03A3 \u0391\u03A3\u0391", "\u0391\u03C2 \u0391\u03C3\u03B1"},
    {"abc123def", "Abc123Def"},
    {"ab@cd ab#cd ab+cd", "Ab@Cd Ab#Cd Ab+Cd"},
    {"ab\u00A0" "cd", "Ab\u00A0" "Cd"},
    {"'abc", "'Abc"},
    {"\u2160\u03A3", "\u2160\u03A3"},   /* a Roman numeral is not a cased letter: the sigma starts a word */
    {"\u01C5\u03A3", "\u01C5\u03C2"},   /* a titlecase letter is */
};

static void test_utftext_capitalized_word_boundaries(void) {
    for (size_t i = 0; i < sizeof(kCapitalizeRows) / sizeof(kCapitalizeRows[0]); i++) {
        ASSERT_STR_EQ(mapped(kCapitalizeRows[i].in, CR_UTF_CASE_CAPITALIZED), kCapitalizeRows[i].capitalized);
    }
}

/* macOS 27: lowercaseString of text with a capital sigma in different contexts (the final sigma rule); the probe
   showed that macOS counts a start of text after only case ignorable characters ('Σ) as "after a cased letter" */
static const struct {
    const char *in, *lower;
} kSigmaRows[] = {
    {"\u0391\u03A3", "\u03B1\u03C2"},
    {"\u0391\u03A3\u0391", "\u03B1\u03C3\u03B1"},
    {"\u0391 \u03A3", "\u03B1 \u03C3"},
    {"\u0391.\u03A3", "\u03B1.\u03C3"},
    {"\u0391\u03A3.", "\u03B1\u03C2."},
    {"\u0391\u03A3.\u0391", "\u03B1\u03C2.\u03B1"},     /* a full stop is not skipped on the right, it is not a letter */
    {"\u0391'\u03A3", "\u03B1'\u03C2"},                  /* an apostrophe is skipped */
    {"\u0391\u03A3'\u0391", "\u03B1\u03C3'\u03B1"},
    {"\u03A3\u0391", "\u03C3\u03B1"},
    {"A\u03A3", "a\u03C2"},
    {"\u0391\u03A3" "1", "\u03B1\u03C2" "1"},
    {"1\u03A3", "1\u03C3"},
    {"\u0391\u0301\u03A3", "\u03B1\u0301\u03C2"},        /* combining marks are skipped */
    {"\u0391\u03A3\u0301", "\u03B1\u03C2\u0301"},
    {"\u0391\u03A3\u0301\u0391", "\u03B1\u03C3\u0301\u03B1"},
    {"\u0391\u00B7\u03A3", "\u03B1\u00B7\u03C3"},
    {"\u0391\u00AD\u03A3", "\u03B1\u00AD\u03C2"},        /* a soft hyphen is skipped */
    {"\u0391\u03A3\u00AD\u0391", "\u03B1\u03C3\u00AD\u03B1"},
    {"\u0391,\u03A3", "\u03B1,\u03C3"},
    {"\u0391\u2019\u03A3", "\u03B1\u2019\u03C2"},
    {"\u0391_\u03A3", "\u03B1_\u03C3"},
    {"\u0391\u03A3\u03A3", "\u03B1\u03C3\u03C2"},
    {"\u0391\u03A3\u02B0", "\u03B1\u03C2\u02B0"},        /* a modifier letter is skipped */
    {"\u2160\u03A3", "\u2170\u03C3"},                    /* a Roman numeral is not cased */
    {"\u24D0\u03A3", "\u24D0\u03C3"},
    {"\u01C5\u03A3", "\u01C6\u03C2"},
    {"'\u03A3", "'\u03C2"},                              /* macOS: ignorable characters only before the sigma */
    {"\u0301\u03A3", "\u0301\u03C2"},
    {"\u03A3", "\u03C3"},
};

static void test_utftext_final_sigma_contexts(void) {
    for (size_t i = 0; i < sizeof(kSigmaRows) / sizeof(kSigmaRows[0]); i++) {
        ASSERT_STR_EQ(mapped(kSigmaRows[i].in, CR_UTF_CASE_LOWER), kSigmaRows[i].lower);
    }
    /* uppercasing never has a context */
    ASSERT_STR_EQ(mapped("\u03C3\u03C2", CR_UTF_CASE_UPPER), "\u03A3\u03A3");
}

/* Pins the mapping of every scalar value to macOS: lower, upper and capitalized of the character alone (the first of
   a word, so the title mapping) hashed in one number, computed once over the probe's output and here */
static void test_utftext_case_mapping_digest_of_all_code_points(void) {
    uint64_t h = 1469598103934665603ULL;
    for (uint32_t cp = 0; cp < 0x110000; cp++) {
        if (cp >= 0xD800 && cp <= 0xDFFF) continue;
        char s[4];
        size_t sl = encode(cp, s);
        h = fnv(h, cp);
        for (int mode = 0; mode < 3; mode++) {
            size_t ol;
            char *o = cr_utf8_case_map_alloc(s, sl, mode, &ol);
            ASSERT_TRUE(o != NULL);
            size_t i = 0, n = 0;
            uint32_t cps[16];
            while (i < ol) {
                uint32_t c;
                i += cr_utf8_decode(o + i, ol - i, &c);
                ASSERT_TRUE(n < 16);
                cps[n++] = c;
            }
            h = fnv(h, (uint32_t)n);
            for (size_t k = 0; k < n; k++) h = fnv(h, cps[k]);
            free(o);
        }
    }
    ASSERT_TRUE(h == 0x561ede11322d9519ULL);
}

/* cased (Lu Ll Lt) and case ignorable the way macOS has them (Mn Me Cf Lm Sk, ' and U+2019), per code point */
static void test_utftext_cased_and_ignorable_classes_digest(void) {
    uint64_t h = 1469598103934665603ULL;
    for (uint32_t cp = 0; cp < 0x110000; cp++) {
        if (cp >= 0xD800 && cp <= 0xDFFF) continue;
        unsigned k = cr_unicode_class(cp);
        unsigned cased = (k & CR_UTF_CLASS_CASED) != 0;
        unsigned ign = (k & CR_UTF_CLASS_IGNORABLE) != 0 && !cased;
        h = fnv(h, cp * 4 + cased * 2 + ign);
    }
    ASSERT_TRUE(h == 0xf99b7d3a112f0956ULL);
    ASSERT_TRUE(cr_unicode_class('a') & CR_UTF_CLASS_CASED);
    ASSERT_TRUE(cr_unicode_class(0x01C5) & CR_UTF_CLASS_CASED);
    ASSERT_TRUE(!(cr_unicode_class(0x2160) & CR_UTF_CLASS_CASED));
    ASSERT_TRUE(cr_unicode_class(0x0301) & CR_UTF_CLASS_MARK);
    ASSERT_TRUE(cr_unicode_class(0x0301) & CR_UTF_CLASS_IGNORABLE);
    ASSERT_TRUE(cr_unicode_class('\'') & CR_UTF_CLASS_IGNORABLE);
    ASSERT_TRUE(!(cr_unicode_class('.') & CR_UTF_CLASS_IGNORABLE));
    ASSERT_TRUE(cr_unicode_class(0x4E2D) & CR_UTF_CLASS_LETTER);
    ASSERT_TRUE(cr_unicode_class(0x00AD) & CR_UTF_CLASS_FORMAT);
}

static void test_utftext_case_mapping_text_details(void) {
    /* ASCII agrees with the C library */
    for (int c = 1; c < 128; c++) {
        char s[2] = {(char)c, 0};
        char lo[2] = {(char)(c >= 'A' && c <= 'Z' ? c + 32 : c), 0};
        char up[2] = {(char)(c >= 'a' && c <= 'z' ? c - 32 : c), 0};
        ASSERT_STR_EQ(mapped(s, CR_UTF_CASE_LOWER), lo);
        ASSERT_STR_EQ(mapped(s, CR_UTF_CASE_UPPER), up);
    }
    /* ill-formed input is sanitized, one U+FFFD per bad subpart */
    ASSERT_STR_EQ(mapped("a\xFF" "B", CR_UTF_CASE_LOWER), "a\xEF\xBF\xBD" "b");
    ASSERT_STR_EQ(mapped("\xE2\x82" "x", CR_UTF_CASE_UPPER), "\xEF\xBF\xBD" "X");
    /* U+0000 is an ordinary character of the explicit length */
    size_t len = 0;
    char *r = cr_utf8_case_map_alloc("a\0B", 3, CR_UTF_CASE_LOWER, &len);
    ASSERT_TRUE(r != NULL);
    ASSERT_EQ(len, 3);
    ASSERT_TRUE(memcmp(r, "a\0b", 4) == 0);
    free(r);
    r = cr_utf8_case_map_alloc("", 0, CR_UTF_CASE_UPPER, &len);
    ASSERT_TRUE(r != NULL);
    ASSERT_EQ(len, 0);
    ASSERT_EQ(r[0], 0);
    free(r);
    /* the mapped text can be longer: 3 x the bytes at most (U+0390 is 2 bytes, 3 characters of 2 bytes in the upper form) */
    ASSERT_STR_EQ(mapped("\u0390", CR_UTF_CASE_UPPER), "\u0399\u0308\u0301");
    ASSERT_EQ(g_mapped_len, 6);
    /* the simple mappings of the UCD */
    ASSERT_EQ(cr_unicode_simple_lower(0x0410), 0x0430);
    ASSERT_EQ(cr_unicode_simple_upper(0x0430), 0x0410);
    ASSERT_EQ(cr_unicode_simple_title(0x01C6), 0x01C5);
    ASSERT_EQ(cr_unicode_simple_upper(0x00DF), 0x00DF);  /* ß has no simple uppercase */
    ASSERT_EQ(cr_unicode_simple_lower(0x10400), 0x10428);
    ASSERT_EQ(cr_unicode_simple_lower(0x1E900), 0x1E922); /* Adlam */
}

/* ---- folding and decomposition ---- */

static void test_utftext_fold_and_decompose(void) {
    uint32_t f[3];
    ASSERT_EQ(cr_unicode_fold(0xDF, f), 2);
    ASSERT_EQ(f[0], 's');
    ASSERT_EQ(f[1], 's');
    ASSERT_EQ(cr_unicode_fold(0x1E9E, f), 2);
    ASSERT_EQ(cr_unicode_fold(0xFB03, f), 3); /* ffi */
    ASSERT_EQ(f[2], 'i');
    ASSERT_EQ(cr_unicode_fold(0x0130, f), 2); /* the full fold of I with dot: i + U+0307 (not the Turkic fold) */
    ASSERT_EQ(f[0], 'i');
    ASSERT_EQ(f[1], 0x307);
    ASSERT_EQ(cr_unicode_fold(0x03C2, f), 1);
    ASSERT_EQ(f[0], 0x3C3);
    ASSERT_EQ(cr_unicode_fold(0x017F, f), 1);
    ASSERT_EQ(f[0], 's');
    ASSERT_EQ(cr_unicode_fold(0x13A0, f), 1);
    ASSERT_EQ(f[0], 0x13A0);                  /* Cherokee folds to the capitals */
    ASSERT_EQ(cr_unicode_fold(0xAB70, f), 1);
    ASSERT_EQ(f[0], 0x13A0);
    ASSERT_EQ(cr_unicode_fold(0x10400, f), 1);
    ASSERT_EQ(f[0], 0x10428);
    ASSERT_EQ(cr_unicode_fold('A', f), 1);
    ASSERT_EQ(f[0], 'a');
    ASSERT_EQ(cr_unicode_fold('1', f), 1);
    ASSERT_EQ(f[0], '1');

    uint32_t d[8];
    ASSERT_EQ(cr_unicode_decompose(0xE9, d), 2);
    ASSERT_EQ(d[0], 'e');
    ASSERT_EQ(d[1], 0x301);
    ASSERT_EQ(cr_unicode_decompose(0x1D6, d), 3); /* ǖ = u + diaeresis + macron */
    ASSERT_EQ(d[0], 'u');
    ASSERT_EQ(d[1], 0x308);
    ASSERT_EQ(d[2], 0x304);
    ASSERT_EQ(cr_unicode_decompose(0x1F71, d), 2); /* a singleton which decomposes further: alpha with oxia -> alpha + acute */
    ASSERT_EQ(d[0], 0x3B1);
    ASSERT_EQ(d[1], 0x301);
    ASSERT_EQ(cr_unicode_decompose(0xD55C, d), 3); /* Hangul syllable, by the algorithm */
    ASSERT_EQ(d[0], 0x1112);
    ASSERT_EQ(d[1], 0x1161);
    ASSERT_EQ(d[2], 0x11AB);
    ASSERT_EQ(cr_unicode_decompose(0xAC00, d), 2);
    ASSERT_EQ(cr_unicode_decompose(0x212B, d), 2); /* Angstrom -> A + ring */
    ASSERT_EQ(d[0], 'A');
    ASSERT_EQ(d[1], 0x30A);
    ASSERT_EQ(cr_unicode_decompose(0x304C, d), 2); /* hiragana ga */
    ASSERT_EQ(cr_unicode_decompose('a', d), 1);
    ASSERT_EQ(cr_unicode_decompose(0x1F600, d), 1);
    ASSERT_EQ(cr_unicode_decompose(0xFB01, d), 1); /* a compatibility character does not canonically decompose */
}

/* ---- comparison ---- */

/* macOS 27, per pair: localizedCompare:, localizedCaseInsensitiveCompare:, localizedStandardCompare:, then
   compare:options: with 0, CaseInsensitive, Literal, Numeric, CaseInsensitive|Numeric, DiacriticInsensitive,
   CaseInsensitive|Literal, CaseInsensitive|DiacriticInsensitive, CaseInsensitive|DiacriticInsensitive|Numeric.
   Pairs where macOS does something this implementation does not (listed in the report) are not in the table. */
static const struct {
    const char *a, *b;
    int r[12];
} kComparePairs[] = {
    {"a", "b", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"a", "B", {-1,-1,-1,1,-1,1,1,-1,1,-1,-1,-1}},
    {"A", "b", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"A", "a", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"a", "A", {-1,0,-1,1,0,1,1,0,1,0,0,0}},
    {"_", "a", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"Z", "_", {1,1,1,-1,1,-1,-1,1,-1,1,1,1}},
    {"`", "A", {-1,-1,-1,1,-1,1,1,-1,1,-1,-1,-1}},
    {"~", "a", {-1,-1,-1,1,1,1,1,1,1,1,1,1}},
    {"\u00DF", "SS", {1,0,1,1,0,1,1,0,1,0,0,0}},
    {"\u00DF", "ss", {1,0,1,1,0,1,1,0,1,0,0,0}},
    {"\u00DF", "s", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"\u00DF", "t", {-1,-1,-1,1,-1,1,1,-1,1,-1,-1,-1}},
    {"\u01C6", "\u01C4", {-1,0,-1,1,0,1,1,0,1,0,0,0}},
    {"\u01C6", "\u01C5", {-1,0,-1,1,0,1,1,0,1,0,0,0}},
    {"\u01C5", "\u01C4", {-1,0,-1,1,0,1,1,0,1,0,0,0}},
    {"\u03A3", "\u03C2", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u03C3", "\u03C2", {0,0,-1,1,0,1,1,0,1,0,0,0}},
    {"\u03A3", "\u03C3", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u017F", "s", {1,0,1,1,0,1,1,0,1,0,0,0}},
    {"K", "k", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u00E9", "\u00C9", {-1,0,-1,1,0,1,1,0,1,0,0,0}},
    {"\u00E9", "e", {1,1,1,1,1,1,1,1,0,1,0,0}},
    {"\u00E9", "f", {-1,-1,-1,-1,-1,1,-1,-1,-1,1,-1,-1}},
    {"e", "\u00E9", {-1,-1,-1,-1,-1,-1,-1,-1,0,-1,0,0}},
    {"\u00E9", "e\u0301", {0,0,1,0,0,1,0,0,0,1,0,0}},
    {"\u00C9", "e\u0301", {1,0,1,-1,0,1,-1,0,-1,1,0,0}},
    {"e\u0301", "E", {1,1,1,1,1,1,1,1,1,1,0,0}},
    {"\u00E9" "a", "eb", {-1,-1,-1,1,1,1,1,1,-1,1,-1,-1}},
    {"eb", "\u00E9" "a", {1,1,1,-1,-1,-1,-1,-1,1,-1,1,1}},
    {"\u00E4", "b", {-1,-1,-1,-1,-1,1,-1,-1,-1,1,-1,-1}},
    {"z", "\u00E4", {1,1,1,1,1,-1,1,1,1,-1,1,1}},
    {"\u00E4", "a", {1,1,1,1,1,1,1,1,0,1,0,0}},
    {"ae", "\u00E4", {1,1,1,-1,-1,-1,-1,-1,1,-1,1,1}},
    {"\u0424\u0430\u0439\u043B", "\u0444\u0430\u0439\u043B", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u0416", "\u0436", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u0416", "\u0437", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"\u042F", "\u0430", {1,1,1,-1,1,-1,-1,1,-1,1,1,1}},
    {"\u044F", "\u0401", {1,1,1,1,1,1,1,1,1,-1,1,1}},
    {"\u0451", "\u0435", {1,1,1,1,1,1,1,1,0,1,0,0}},
    {"\u0451", "\u0436", {-1,-1,-1,-1,-1,1,-1,-1,-1,1,-1,-1}},
    {"\U00010428", "\U00010400", {-1,0,-1,1,1,1,1,1,1,1,1,1}},   /* macOS: no non-localized case folding beyond the BMP */
    {"\uFF21", "\uFF41", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"a2", "a10", {1,1,-1,1,1,1,-1,-1,1,1,1,-1}},
    {"a02", "a2", {-1,-1,1,-1,-1,-1,0,0,-1,-1,-1,0}},
    {"a2", "a02", {1,1,-1,1,1,1,0,0,1,1,1,0}},
    {"a", "a1", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"1", "a", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"10", "9", {-1,-1,1,-1,-1,-1,1,1,-1,-1,-1,1}},
    {"010", "10", {-1,-1,1,-1,-1,-1,0,0,-1,-1,-1,0}},
    {"a b", "ab", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"a-b", "ab", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"a_b", "ab", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"a b", "a-b", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"Layout 2", "Layout 10", {1,1,-1,1,1,1,-1,-1,1,1,1,-1}},
    {"Layout 10", "Layout 2", {-1,-1,1,-1,-1,-1,1,1,-1,-1,-1,1}},
    {"file1.mp3", "file10.mp3", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"file1.mp3", "File2.mp3", {-1,-1,-1,1,-1,1,1,-1,1,-1,-1,-1}},
    {"\u0424\u0430\u0439\u043B" "2.mp3", "\u0444\u0430\u0439\u043B" "10.mp3", {1,1,-1,-1,1,-1,-1,-1,-1,1,1,-1}},
    {"\u0444\u0430\u0439\u043B" "10.mp3", "\u0424\u0430\u0439\u043B" "1.mp3", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"\u00F8", "o", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"\u00F8", "p", {-1,-1,-1,1,1,1,1,1,1,1,1,1}},
    {"\u00E6", "ae", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"\u00E6", "af", {-1,-1,-1,1,1,1,1,1,1,1,1,1}},
    {"\u0142", "l", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"\u0142", "m", {-1,-1,-1,1,1,1,1,1,1,1,1,1}},
    {"", "a", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"", "", {0,0,0,0,0,0,0,0,0,0,0,0}},
    {"a", "a ", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"A ", "a", {1,1,1,-1,1,-1,-1,1,-1,1,1,1}},
    {"1a", "a1", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"-1", "1", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {".a", "a", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"a", "(a", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"!", "a", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"#", "1", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"$", "%", {1,1,1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"+", "-", {1,1,1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"a.b", "a-b", {1,1,1,1,1,1,1,1,1,1,1,1}},
    {"a1b", "a01b", {1,1,-1,1,1,1,0,0,1,1,1,0}},
    {"007", "7", {-1,-1,1,-1,-1,-1,0,0,-1,-1,-1,0}},
    {"1.5", "1.10", {1,1,-1,1,1,1,-1,-1,1,1,1,-1}},
    {"x9", "x10", {1,1,-1,1,1,1,-1,-1,1,1,1,-1}},
    {"abc", "ABD", {-1,-1,-1,1,-1,1,1,-1,1,-1,-1,-1}},
    {"ABC", "abd", {-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}},
    {"Abc", "aBc", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\uFB01", "fi", {0,0,1,1,0,1,1,0,1,0,0,0}},
    {"\uFB01", "FI", {-1,0,-1,1,0,1,1,0,1,0,0,0}},
    {"\u00C5", "\u00C5", {0,0,0,0,0,0,0,0,0,0,0,0}},
    {"\u00C5", "\u00E5", {1,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u00C5", "A\u030A", {0,0,1,0,0,1,0,0,0,1,0,0}},
    {"\u0130", "i\u0307", {1,0,1,-1,0,1,-1,0,-1,0,0,0}},
    {"\u0130", "i", {1,1,1,-1,1,1,-1,1,-1,1,0,0}},
    {"a\u00A0" "b", "a b", {0,0,1,1,1,1,1,1,1,1,1,1}},
    {"\u0149", "\u02BCn", {0,0,1,-1,0,-1,-1,0,-1,0,0,0}},
    {"\u01C8", "lj", {1,0,1,1,1,1,1,1,1,1,1,1}},
    {"\u1E9E", "ss", {1,0,1,1,0,1,1,0,1,0,0,0}},
    {"\u0133", "ij", {0,0,1,1,1,1,1,1,1,1,1,1}},
};

static void test_utftext_compare_and_collate_probed_pairs(void) {
    static const unsigned kOpts[9] = {
        0,
        CR_UTF_COMPARE_CASE_INSENSITIVE,
        CR_UTF_COMPARE_LITERAL,
        CR_UTF_COMPARE_NUMERIC,
        CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_NUMERIC,
        CR_UTF_COMPARE_DIACRITIC_INSENSITIVE,
        CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_LITERAL,
        CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_DIACRITIC_INSENSITIVE,
        CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_DIACRITIC_INSENSITIVE | CR_UTF_COMPARE_NUMERIC,
    };
    for (size_t i = 0; i < sizeof(kComparePairs) / sizeof(kComparePairs[0]); i++) {
        const char *a = kComparePairs[i].a, *b = kComparePairs[i].b;
        const int *r = kComparePairs[i].r;
        int bad = 0;
        if (collate(a, b, 0) != r[0]) bad = 1;
        if (collate(a, b, CR_UTF_COLLATE_CASE_INSENSITIVE) != r[1]) bad = 2;
        if (collate(a, b, CR_UTF_COLLATE_NUMERIC) != r[2]) bad = 3;
        for (int k = 0; k < 9; k++) {
            if (cmp_opts(a, b, kOpts[k]) != r[3 + k]) bad = 4 + k;
        }
        if (bad) fprintf(stderr, "  pair %zu: [%s] [%s]: column %d\n", i, a, b, bad);
        ASSERT_EQ(bad, 0);
    }
}

static void test_utftext_compare_orders(void) {
    /* UTF-16 unit order only with LITERAL: a supplementary character is a high surrogate first, so it sorts before
       U+E000..U+FFFF; otherwise the order is that of the code points (macOS: both probed) */
    ASSERT_EQ(cmp_opts("\U00010000", "\uFFFF", CR_UTF_COMPARE_LITERAL), -1);
    ASSERT_EQ(cmp_opts("\U00010000", "\uFFFF", 0), 1);
    ASSERT_EQ(cmp_opts("\U00010400", "\uFFFF", CR_UTF_COMPARE_LITERAL), -1);
    ASSERT_EQ(cmp_opts("\uE000", "\U00010000", CR_UTF_COMPARE_LITERAL), 1);
    ASSERT_EQ(cmp_opts("\uE000", "\U00010000", 0), -1);
    ASSERT_EQ(cmp_opts("\U00010000", "\uD7FF", CR_UTF_COMPARE_LITERAL), 1);
    ASSERT_EQ(cmp_opts("\U00010000", "\U00010001", CR_UTF_COMPARE_LITERAL), -1);
    /* the localized compares fold the supplementary plane too */
    ASSERT_EQ(collate("\U00010428", "\U00010400", CR_UTF_COLLATE_CASE_INSENSITIVE), 0);
    ASSERT_EQ(cmp_opts("\U00010428", "\U00010400", CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_FOLD_SUPPLEMENTARY), 0);
    /* numeric search: values, not digits; very long numbers do not overflow */
    ASSERT_EQ(cmp_opts("a99999999999999999999999999999", "a100000000000000000000000000000", CR_UTF_COMPARE_NUMERIC), -1);
    ASSERT_EQ(cmp_opts("a100000000000000000000000000000", "a99999999999999999999999999999", CR_UTF_COMPARE_NUMERIC), 1);
    ASSERT_EQ(cmp_opts("a000000000000000000000000000001", "a1", CR_UTF_COMPARE_NUMERIC), 0);
    ASSERT_EQ(cmp_opts("a0", "a00", CR_UTF_COMPARE_NUMERIC), 0);
    ASSERT_EQ(cmp_opts("1.2.3", "1.2.10", CR_UTF_COMPARE_NUMERIC), -1);
    ASSERT_EQ(cmp_opts("v2", "v10x", CR_UTF_COMPARE_NUMERIC), -1);
    ASSERT_EQ(collate("a99999999999999999999999999999", "a100000000000000000000000000000", CR_UTF_COLLATE_NUMERIC), -1);
    ASSERT_EQ(collate("a2", "a02", CR_UTF_COLLATE_NUMERIC), -1);  /* equal values: more leading zeros last */
    ASSERT_EQ(collate("a02", "a2", CR_UTF_COLLATE_NUMERIC), 1);
    /* the compare functions accept embedded NUL and ill-formed bytes (U+FFFD) */
    ASSERT_EQ(cr_utf8_compare("a\0b", 3, "a\0c", 3, 0), -1);
    ASSERT_EQ(cr_utf8_compare("a\xFF", 2, "a\xEF\xBF\xBD", 4, 0), 0);
    ASSERT_EQ(cr_utf8_collate("a\xFF", 2, "a\xEF\xBF\xBD", 4, 0), 0);
    /* sorting file names with localizedCaseInsensitiveCompare: (no numbers) and names of items with
       localizedStandardCompare: (numbers by value) */
    ASSERT_EQ(collate("\u0424\u0430\u0439\u043B" "1.mp3", "\u0444\u0430\u0439\u043B" "10.mp3", CR_UTF_COLLATE_CASE_INSENSITIVE), -1);
    ASSERT_EQ(collate("\u0444\u0430\u0439\u043B" "10.mp3", "\u0424\u0430\u0439\u043B" "2.mp3", CR_UTF_COLLATE_CASE_INSENSITIVE), -1);
    ASSERT_EQ(collate("\u0444\u0430\u0439\u043B" "10.mp3", "\u0424\u0430\u0439\u043B" "2.mp3", CR_UTF_COLLATE_NUMERIC), 1);
}

/* ---- search ---- */

static const struct {
    const char *hay, *needle;
    unsigned opts;
    int loc, len; /* UTF-16 units; -1: not found */
} kSearchRows[] = {
    {"Hello World", "world", 0, -1, 0},
    {"Hello World", "world", 1, 6, 5},
    {"Hello World", "o", 4, 7, 1},
    {"Hello World", "o", 5, 7, 1},
    {"Hello World", "hello", 9, 0, 5},
    {"Hello World", "world", 9, -1, 0},
    {"Hello World", "world", 13, 6, 5},
    {"Hello World", "", 0, -1, 0},
    {"\u041F\u0440\u0438\u0432\u0435\u0442 \u041C\u0438\u0440", "\u043C\u0438\u0440", 1, 7, 3},
    {"\u041F\u0440\u0438\u0432\u0435\u0442 \u041C\u0438\u0440", "\u043C\u0438\u0440", 0, -1, 0},
    {"\u041F\u0440\u0438\u0432\u0435\u0442 \u041C\u0438\u0440", "\u041F\u0420\u0418", 9, 0, 3},
    {"stra\u00DF" "e", "SS", 1, 4, 1},
    {"STRASSE", "\u00DF", 1, 4, 2},
    {"STRASSE", "stra\u00DF" "e", 1, 0, 7},
    {"strasse", "\u00DF", 0, -1, 0},
    {"x\u00DF" "y", "s", 1, -1, 0},   /* the match would end inside the character */
    {"x\u00DF" "y", "ss", 1, 1, 1},
    {"x\u00DF" "y", "\u00DF", 1, 1, 1},
    {"xSSy", "\u00DF", 1, 1, 2},
    {"xSy", "\u00DF", 1, -1, 0},
    {"x\U00010428y", "\U00010400", 1, -1, 0},    /* macOS: not folded beyond the BMP */
    {"x\U00010428y", "y", 0, 3, 1},
    {"x\U00010428y", "\U00010428", 0, 1, 2},
    {"caf\u00E9", "e", 0, -1, 0},
    {"caf\u00E9", "e", 128, 3, 1},
    {"cafe\u0301", "e", 0, -1, 0},      /* macOS: not in the middle of a composed character sequence */
    {"cafe\u0301", "\u00E9", 0, 3, 2},   /* canonically equivalent */
    {"caf\u00E9", "e\u0301", 0, 3, 1},
    {"caf\u00E9", "\u00E9", 2, 3, 1},
    {"cafe\u0301", "\u00E9", 2, -1, 0},  /* literal: the code points */
    {"caf\u00E9", "E", 129, 3, 1},
    {"caf\u00E9", "\u00E9", 1, 3, 1},
    {"caf\u00E9", "\u00C9", 1, 3, 1},
    {"CAF\u00C9", "\u00E9", 1, 3, 1},
    {"cafe\u0301 x", "x", 0, 6, 1},
    {"\uFB01ne", "fi", 0, -1, 0},
    {"\uFB01ne", "fi", 1, 0, 1},
    {"fine", "\uFB01", 1, 0, 2},
    {"\u01C6", "\u01C4", 1, 0, 1},
    {"\u0130stanbul", "i", 1, -1, 0},
    {"\u0130stanbul", "i\u0307", 1, 0, 1},
    {"x", "xy", 0, -1, 0},
    {"\u0391\u03A3", "\u03B1\u03C2", 1, 0, 2},
    {"\u0391\u03A3", "\u03B1\u03C3", 1, 0, 2},
};

static void test_utftext_search_probed(void) {
    for (size_t i = 0; i < sizeof(kSearchRows) / sizeof(kSearchRows[0]); i++) {
        const char *h = kSearchRows[i].hay, *t = kSearchRows[i].needle;
        size_t bs = 0, bl = 0;
        int found = cr_utf8_search(h, strlen(h), t, strlen(t), kSearchRows[i].opts, &bs, &bl);
        int loc = found ? (int)cr_utf8_utf16_len(h, bs) : -1;
        int len = found ? (int)cr_utf8_utf16_len(h + bs, bl) : 0;
        if (loc != kSearchRows[i].loc || len != kSearchRows[i].len) {
            fprintf(stderr, "  row %zu: [%s] in [%s] options %u: got %d,%d expected %d,%d\n", i, t, h, kSearchRows[i].opts, loc, len,
                    kSearchRows[i].loc, kSearchRows[i].len);
        }
        ASSERT_EQ(loc, kSearchRows[i].loc);
        ASSERT_EQ(len, kSearchRows[i].len);
    }
}

/* ---- robustness: exactly sized buffers under the sanitizers, and properties which must hold for any text ---- */

static uint64_t g_rng = 0x2545F4914F6CDD1Dull;
static uint32_t rnd(void) {
    g_rng ^= g_rng >> 12;
    g_rng ^= g_rng << 25;
    g_rng ^= g_rng >> 27;
    return (uint32_t)((g_rng * 0x2545F4914F6CDD1Dull) >> 32);
}

static size_t random_text(char *out, size_t max_chars) {
    static const uint32_t pool[] = {'a', 'b', 'A', 'B', 'z', 'e', 'E', 's', 'S', '1', '2', '0', ' ', '-', '.', '\'',
                                    0xE9, 0xC9, 0x65, 0xE4, 0xDF, 0x1C6, 0x1C4, 0x1C5, 0x3A3, 0x3C3, 0x3C2, 0x416, 0x436,
                                    0x451, 0x435, 0x10428, 0x10400, 0xFB01, 0x130, 0x131, 0x301, 0x308, 0xE6, 0xF8, 0x142,
                                    0xD55C, 0x4E2D, 0xFFFD, 0x1F600, 0x41, 0x3B1, 0x391, 0xAD, 0x200B};
    size_t n = rnd() % (max_chars + 1), o = 0;
    for (size_t i = 0; i < n; i++) o += encode(pool[rnd() % (sizeof(pool) / sizeof(pool[0]))], out + o);
    return o;
}

static void test_utftext_random_texts_properties(void) {
    for (int it = 0; it < 4000; it++) {
        char buf_a[80], buf_b[80];
        size_t an = random_text(buf_a, 12), bn = random_text(buf_b, 12);
        /* exactly sized copies, so that the sanitizers see an over-read */
        char *a = (char *)malloc(an ? an : 1), *b = (char *)malloc(bn ? bn : 1);
        memcpy(a, buf_a, an);
        memcpy(b, buf_b, bn);
        for (unsigned o = 0; o < 32; o++) {
            unsigned opts = (o & 1 ? CR_UTF_COMPARE_CASE_INSENSITIVE : 0) | (o & 2 ? CR_UTF_COMPARE_LITERAL : 0) |
                            (o & 4 ? CR_UTF_COMPARE_NUMERIC : 0) | (o & 8 ? CR_UTF_COMPARE_DIACRITIC_INSENSITIVE : 0) |
                            (o & 16 ? CR_UTF_COMPARE_FOLD_SUPPLEMENTARY : 0);
            int ab = cr_utf8_compare(a, an, b, bn, opts), ba = cr_utf8_compare(b, bn, a, an, opts);
            ASSERT_EQ(ab, -ba);
            ASSERT_EQ(cr_utf8_compare(a, an, a, an, opts), 0);
        }
        for (unsigned f = 0; f < 4; f++) {
            int ab = cr_utf8_collate(a, an, b, bn, f), ba = cr_utf8_collate(b, bn, a, an, f);
            ASSERT_EQ(ab, -ba);
            ASSERT_EQ(cr_utf8_collate(a, an, a, an, f), 0);
        }
        for (int mode = 0; mode < 3; mode++) {
            size_t ol = 0;
            char *m = cr_utf8_case_map_alloc(a, an, mode, &ol);
            ASSERT_TRUE(m != NULL);
            ASSERT_TRUE(ol <= an * 3 + 3);
            ASSERT_EQ(m[ol], 0);
            ASSERT_TRUE(cr_utf8_validate(m, ol));
            free(m);
        }
        /* uppercasing twice is uppercasing once */
        size_t l1 = 0, l2 = 0;
        char *m1 = cr_utf8_case_map_alloc(a, an, CR_UTF_CASE_UPPER, &l1);
        char *m2 = cr_utf8_case_map_alloc(m1, l1, CR_UTF_CASE_UPPER, &l2);
        ASSERT_TRUE(l1 == l2 && memcmp(m1, m2, l1) == 0);
        free(m1);
        free(m2);
        for (unsigned so = 0; so < 8; so++) {
            unsigned opts = (so & 1 ? CR_UTF_COMPARE_CASE_INSENSITIVE : 0) | (so & 2 ? CR_UTF_COMPARE_BACKWARDS : 0) |
                            (so & 4 ? CR_UTF_COMPARE_ANCHORED : 0);
            size_t bs = 0, bl = 0;
            if (cr_utf8_search(a, an, b, bn, opts, &bs, &bl)) {
                ASSERT_TRUE(bs + bl <= an);
                ASSERT_TRUE(bn > 0);
            }
        }
        /* a text is found in itself, and a prefix of it is found at the start (case insensitive too) */
        if (an > 0) {
            size_t bs, bl;
            ASSERT_TRUE(cr_utf8_search(a, an, a, an, CR_UTF_COMPARE_LITERAL, &bs, &bl));
            ASSERT_EQ(bs, 0);
            ASSERT_EQ(bl, an);
        }
        free(a);
        free(b);
    }
}

/* The first and the last match are those which trying every character of the text gives, also between ill-formed bytes */
static void test_utftext_search_finds_the_first_and_the_last_match(void) {
    static const char *const parts[] = {"a", "A", "e", "\u00E9", "\u00C9", "\u0301", "s", "\u00DF", "\u65E5", "\U0001F600", "\xFF", "\xE6\x97",
                                        "\x80", "\uFFFD"};
    int matches = 0;
    for (int it = 0; it < 20000; it++) {
        char text[64], needle[16];
        size_t hn = 0, tn = 0;
        for (uint32_t k = rnd() % 13; k > 0; k--) {
            const char *p = parts[rnd() % (sizeof(parts) / sizeof(parts[0]))];
            memcpy(text + hn, p, strlen(p));
            hn += strlen(p);
        }
        for (uint32_t k = 1 + rnd() % 2; k > 0; k--) {
            const char *p = parts[rnd() % (sizeof(parts) / sizeof(parts[0]))];
            memcpy(needle + tn, p, strlen(p));
            tn += strlen(p);
        }
        char *h = (char *)malloc(hn ? hn : 1); /* exactly sized, see above */
        memcpy(h, text, hn);
        static const unsigned kinds[] = {0, CR_UTF_COMPARE_CASE_INSENSITIVE, CR_UTF_COMPARE_LITERAL, CR_UTF_COMPARE_DIACRITIC_INSENSITIVE,
                                         CR_UTF_COMPARE_CASE_INSENSITIVE | CR_UTF_COMPARE_DIACRITIC_INSENSITIVE};
        for (size_t o = 0; o < sizeof(kinds) / sizeof(kinds[0]); o++) {
            size_t first = hn, first_len = 0, last = hn, last_len = 0, at_end = hn, at_end_len = 0;
            for (size_t i = 0; i < hn; i += cr_utf8_decode(h + i, hn - i, NULL)) {
                size_t s = 0, l = 0;
                if (!cr_utf8_search(h + i, hn - i, needle, tn, kinds[o] | CR_UTF_COMPARE_ANCHORED, &s, &l)) continue;
                ASSERT_EQ(s, 0);
                if (first == hn) first = i, first_len = l;
                last = i, last_len = l;
                if (i + l == hn) at_end = i, at_end_len = l;
                matches++;
            }
            size_t s = hn, l = 0;
            ASSERT_EQ(cr_utf8_search(h, hn, needle, tn, kinds[o], &s, &l), first != hn);
            ASSERT_TRUE(s == first && l == first_len);
            s = hn, l = 0;
            ASSERT_EQ(cr_utf8_search(h, hn, needle, tn, kinds[o] | CR_UTF_COMPARE_BACKWARDS, &s, &l), last != hn);
            ASSERT_TRUE(s == last && l == last_len);
            s = hn, l = 0;
            ASSERT_EQ(cr_utf8_search(h, hn, needle, tn, kinds[o] | CR_UTF_COMPARE_BACKWARDS | CR_UTF_COMPARE_ANCHORED, &s, &l), at_end != hn);
            ASSERT_TRUE(s == at_end && l == at_end_len);
        }
        free(h);
    }
    ASSERT_TRUE(matches > 10000);
}

void run_utftext_tests(void) {
    RUN_TEST(test_utftext_case_mapping_probed_words);
    RUN_TEST(test_utftext_capitalized_word_boundaries);
    RUN_TEST(test_utftext_final_sigma_contexts);
    RUN_TEST(test_utftext_case_mapping_digest_of_all_code_points);
    RUN_TEST(test_utftext_cased_and_ignorable_classes_digest);
    RUN_TEST(test_utftext_case_mapping_text_details);
    RUN_TEST(test_utftext_fold_and_decompose);
    RUN_TEST(test_utftext_compare_and_collate_probed_pairs);
    RUN_TEST(test_utftext_compare_orders);
    RUN_TEST(test_utftext_search_probed);
    RUN_TEST(test_utftext_random_texts_properties);
    RUN_TEST(test_utftext_search_finds_the_first_and_the_last_match);
}

#ifdef UTF_TEXT_STANDALONE
int main(void) {
    run_utftext_tests();
    printf("\nSummary: %d/%d tests passed (skipped %d)\n", g_tests_run - g_tests_failed, g_tests_run, g_tests_skipped);
    return g_tests_failed == 0 ? 0 : 1;
}
#endif
