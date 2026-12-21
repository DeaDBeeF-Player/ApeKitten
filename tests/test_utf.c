/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Tests of the UTF-8 / UTF-16 engine (ApeKitten/Foundation/_CRUtf.c): decoding policy (maximal subpart, U+FFFD),
 * validation, sanitizing, UTF-16 lengths and conversion, the checkpoint index, substrings by UTF-16 range, and a
 * deterministic fuzz against a brute-force reference decoder written here from the Unicode Table 3-7 ranges.
 * Suite "utf" (--suite=utf). Plain C, no GTK: with -DUTF_STANDALONE this file has a main() of its own, so that it can
 * be built with AddressSanitizer and UBSan (`make test-utf-asan`). Every input of the fuzz and every output buffer is
 * allocated with exactly the size it is given, so that a read or write outside it is found by the sanitizer.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../ApeKitten/Foundation/_CRUtf.h"
#include "test_harness.h"

#ifdef UTF_STANDALONE
int g_tests_run, g_tests_failed, g_current_test_failed, g_tests_skipped, g_current_test_skipped;
int g_tests_expected_failed, g_tests_unexpected_passed;
const char *g_tests_only = NULL;
int cr_test_expects_failure(const char *name) { (void)name; return 0; }
int g_tests_leaked_windows;
int cr_test_hide_leftover_windows(char *report, size_t size) { (void)report; (void)size; return 0; }
#endif

static long g_utf_checks; /* comparisons made by the exhaustive and fuzz tests */

#define CHECK(cond) do { \
    g_utf_checks++; \
    if (!(cond)) { \
        fprintf(stderr, "  FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
        return 0; \
    } \
} while (0)

/* ---- helpers ---- */

/* A copy of exactly n bytes in a block of exactly n bytes (at least 1) */
static char *dupn(const void *s, size_t n) {
    char *p = (char *)malloc(n ? n : 1);
    if (n) {
        memcpy(p, s, n);
    }
    return p;
}

static uint64_t g_rng = 0x9E3779B97F4A7C15ull;
static uint32_t rnd(void) {
    g_rng ^= g_rng >> 12;
    g_rng ^= g_rng << 25;
    g_rng ^= g_rng >> 27;
    return (uint32_t)((g_rng * 0x2545F4914F6CDD1Dull) >> 32);
}

/* The encoder of the tests (independent of the engine); returns the length */
static size_t enc(uint32_t cp, unsigned char *o) {
    if (cp < 0x80) {
        o[0] = (unsigned char)cp;
        return 1;
    }
    if (cp < 0x800) {
        o[0] = (unsigned char)(0xC0 | (cp >> 6));
        o[1] = (unsigned char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        o[0] = (unsigned char)(0xE0 | (cp >> 12));
        o[1] = (unsigned char)(0x80 | ((cp >> 6) & 0x3F));
        o[2] = (unsigned char)(0x80 | (cp & 0x3F));
        return 3;
    }
    o[0] = (unsigned char)(0xF0 | (cp >> 18));
    o[1] = (unsigned char)(0x80 | ((cp >> 12) & 0x3F));
    o[2] = (unsigned char)(0x80 | ((cp >> 6) & 0x3F));
    o[3] = (unsigned char)(0x80 | (cp & 0x3F));
    return 4;
}

/* ---- the reference: Unicode Table 3-7 as data, maximal subpart by brute force ---- */

typedef struct {
    int len;
    unsigned lo[4], hi[4];
} Row;
static const Row k_rows[] = {
    {1, {0x00}, {0x7F}},
    {2, {0xC2, 0x80}, {0xDF, 0xBF}},
    {3, {0xE0, 0xA0, 0x80}, {0xE0, 0xBF, 0xBF}},
    {3, {0xE1, 0x80, 0x80}, {0xEC, 0xBF, 0xBF}},
    {3, {0xED, 0x80, 0x80}, {0xED, 0x9F, 0xBF}},
    {3, {0xEE, 0x80, 0x80}, {0xEF, 0xBF, 0xBF}},
    {4, {0xF0, 0x90, 0x80, 0x80}, {0xF0, 0xBF, 0xBF, 0xBF}},
    {4, {0xF1, 0x80, 0x80, 0x80}, {0xF3, 0xBF, 0xBF, 0xBF}},
    {4, {0xF4, 0x80, 0x80, 0x80}, {0xF4, 0x8F, 0xBF, 0xBF}},
};

typedef struct {
    size_t byte;   /* offset */
    size_t len;    /* bytes */
    uint32_t cp;   /* U+FFFD for a substituted subpart */
    int valid;
} RChar;

static size_t ref_decode(const unsigned char *s, size_t n, uint32_t *cp, int *valid) {
    size_t best = 0;
    int row = -1;
    for (int r = 0; r < (int)(sizeof(k_rows) / sizeof(k_rows[0])); r++) {
        size_t k = 0;
        while (k < (size_t)k_rows[r].len && k < n && s[k] >= k_rows[r].lo[k] && s[k] <= k_rows[r].hi[k]) {
            k++;
        }
        if (k > best) {
            best = k;
            row = r;
        }
    }
    if (best == 0) {
        *cp = 0xFFFD;
        *valid = 0;
        return 1;
    }
    if ((int)best != k_rows[row].len) {
        *cp = 0xFFFD;
        *valid = 0;
        return best;
    }
    uint32_t c;
    switch (best) {
    case 1: c = s[0]; break;
    case 2: c = ((s[0] & 0x1Fu) << 6) | (s[1] & 0x3Fu); break;
    case 3: c = ((s[0] & 0x0Fu) << 12) | ((s[1] & 0x3Fu) << 6) | (s[2] & 0x3Fu); break;
    default: c = ((s[0] & 0x07u) << 18) | ((s[1] & 0x3Fu) << 12) | ((s[2] & 0x3Fu) << 6) | (s[3] & 0x3Fu); break;
    }
    *cp = c;
    *valid = 1;
    return best;
}

/* All characters of the string; returns their count (out has room for n) */
static size_t ref_chars(const unsigned char *s, size_t n, RChar *out) {
    size_t i = 0, c = 0;
    while (i < n) {
        uint32_t cp;
        int v;
        size_t k = ref_decode(s + i, n - i, &cp, &v);
        out[c].byte = i;
        out[c].len = k;
        out[c].cp = cp;
        out[c].valid = v;
        c++;
        i += k;
    }
    return c;
}

/* UTF-16 of the characters (out has room for 2 * count); returns the number of units */
static size_t ref_units(const RChar *ch, size_t count, uint16_t *out) {
    size_t u = 0;
    for (size_t i = 0; i < count; i++) {
        if (ch[i].cp >= 0x10000) {
            out[u++] = (uint16_t)(0xD800 + ((ch[i].cp - 0x10000) >> 10));
            out[u++] = (uint16_t)(0xDC00 + ((ch[i].cp - 0x10000) & 0x3FF));
        } else {
            out[u++] = (uint16_t)ch[i].cp;
        }
    }
    return u;
}

/* UTF-16 -> UTF-8 with U+FFFD for unpaired surrogates; out has room for 3 * n + 1 */
static size_t ref_utf8_of_units(const uint16_t *u, size_t n, unsigned char *out) {
    size_t o = 0;
    for (size_t i = 0; i < n; i++) {
        uint32_t c = u[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n && u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF) {
            c = 0x10000 + ((c - 0xD800) << 10) + (u[i + 1] - 0xDC00);
            i++;
        } else if (c >= 0xD800 && c <= 0xDFFF) {
            c = 0xFFFD;
        }
        o += enc(c, out + o);
    }
    return o;
}

/* ---- decoding, validation, sanitizing ---- */

/* Decodes all of s with the engine; expects exactly the code points in `want` (count `wn`) */
static int decodes_to(const char *bytes, size_t n, const uint32_t *want, size_t wn) {
    char *s = dupn(bytes, n);
    size_t i = 0, c = 0;
    int ok = 1;
    while (i < n) {
        uint32_t cp = 0;
        size_t k = cr_utf8_decode(s + i, n - i, &cp);
        if (k < 1 || k > n - i || c >= wn || cp != want[c]) {
            ok = 0;
            break;
        }
        i += k;
        c++;
    }
    ok = ok && c == wn;
    free(s);
    return ok;
}

static void test_utf_decode_valid_sequences(void) {
    uint32_t cp = 7;
    ASSERT_EQ(cr_utf8_decode("", 0, &cp), 0);
    ASSERT_EQ(cp, 7);
    static const uint32_t cps[] = {0, 0x41, 0x7F, 0x80, 0x7FF, 0x800, 0xD7FF, 0xE000, 0xFFFD, 0xFFFF, 0x10000, 0x1F600,
                                   0x10FFFF};
    static const size_t lens[] = {1, 1, 1, 2, 2, 3, 3, 3, 3, 3, 4, 4, 4};
    for (size_t i = 0; i < sizeof(cps) / sizeof(cps[0]); i++) {
        unsigned char b[4];
        size_t l = enc(cps[i], b);
        ASSERT_EQ(l, lens[i]);
        char *s = dupn(b, l);
        int valid = 0;
        ASSERT_EQ(cr_utf8_decode_ex(s, l, &cp, &valid), lens[i]);
        ASSERT_EQ(cp, cps[i]);
        ASSERT_EQ(valid, 1);
        ASSERT_EQ(cr_utf8_validate(s, l), 1);
        ASSERT_EQ(cr_utf8_utf16_len(s, l), cps[i] >= 0x10000 ? 2 : 1);
        free(s);
    }
}

static void test_utf_decode_noncharacters_and_nul(void) {
    /* U+FFFE, U+FFFF, U+1FFFE, U+10FFFF, U+FDD0, U+FDEF, U+0000 are accepted unchanged */
    static const uint32_t cps[] = {0xFFFE, 0xFFFF, 0x1FFFE, 0x1FFFF, 0x10FFFE, 0x10FFFF, 0xFDD0, 0xFDEF, 0};
    for (size_t i = 0; i < sizeof(cps) / sizeof(cps[0]); i++) {
        unsigned char b[4];
        size_t l = enc(cps[i], b);
        int valid = 0;
        uint32_t cp = 0;
        ASSERT_EQ(cr_utf8_decode_ex((char *)b, l, &cp, &valid), l);
        ASSERT_EQ(cp, cps[i]);
        ASSERT_EQ(valid, 1);
    }
    /* NUL inside a string: counted, not a terminator */
    const char a[] = {'a', 0, 'b', (char)0xEF, (char)0xBF, (char)0xBF, 0, 'c'};
    char *s = dupn(a, sizeof(a));
    ASSERT_EQ(cr_utf8_validate(s, sizeof(a)), 1);
    ASSERT_EQ(cr_utf8_utf16_len(s, sizeof(a)), 6);
    ASSERT_EQ(cr_utf8_sanitize_len(s, sizeof(a)), sizeof(a));
    uint16_t u[6];
    ASSERT_EQ(cr_utf8_to_utf16(s, sizeof(a), u, 6), 6);
    ASSERT_EQ(u[1], 0);
    ASSERT_EQ(u[3], 0xFFFF);
    ASSERT_EQ(u[4], 0);
    ASSERT_EQ(u[5], 'c');
    free(s);
}

static void test_utf_invalid_sequences_substitution(void) {
#define BYTES(...) ((const char[]){__VA_ARGS__}), sizeof((const char[]){__VA_ARGS__})
#define W(...) ((const uint32_t[]){__VA_ARGS__}), sizeof((const uint32_t[]){__VA_ARGS__}) / sizeof(uint32_t)
    const uint32_t F = 0xFFFD;
    /* overlongs */
    ASSERT_TRUE(decodes_to(BYTES((char)0xC0, (char)0x80), W(F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xC1, (char)0xBF), W(F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xE0, (char)0x80, (char)0x80), W(F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xE0, (char)0x9F, (char)0xBF), W(F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF0, (char)0x80, (char)0x80, (char)0x80), W(F, F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF0, (char)0x8F, (char)0xBF, (char)0xBF), W(F, F, F, F)));
    /* surrogates */
    ASSERT_TRUE(decodes_to(BYTES((char)0xED, (char)0xA0, (char)0x80), W(F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xED, (char)0xBF, (char)0xBF), W(F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xED, (char)0x9F, (char)0xBF), W(0xD7FF)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xEE, (char)0x80, (char)0x80), W(0xE000)));
    /* above U+10FFFF */
    ASSERT_TRUE(decodes_to(BYTES((char)0xF4, (char)0x90, (char)0x80, (char)0x80), W(F, F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF4, (char)0x8F, (char)0xBF, (char)0xBF), W(0x10FFFF)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF5, (char)0x80, (char)0x80, (char)0x80), W(F, F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF8, (char)0x88, (char)0x80, (char)0x80, (char)0x80), W(F, F, F, F, F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xFE, (char)0xFF), W(F, F)));
    /* lone continuation bytes */
    ASSERT_TRUE(decodes_to(BYTES((char)0x80), W(F)));
    ASSERT_TRUE(decodes_to(BYTES('a', (char)0xBF, 'b', (char)0x80, (char)0x80), W('a', F, 'b', F, F)));
    /* truncated: the maximal subpart is ONE U+FFFD */
    ASSERT_TRUE(decodes_to(BYTES((char)0xE2, (char)0x82), W(F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xE2, (char)0x82, 'A'), W(F, 'A')));
    ASSERT_TRUE(decodes_to(BYTES((char)0xE2, 'A'), W(F, 'A')));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF0, (char)0x9F, (char)0x98), W(F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF0, (char)0x9F, (char)0x98, 'A'), W(F, 'A')));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF0, (char)0x9F, 'A'), W(F, 'A')));
    ASSERT_TRUE(decodes_to(BYTES((char)0xC2), W(F)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xC2, (char)0xC2, (char)0xA9), W(F, 0xA9)));
    ASSERT_TRUE(decodes_to(BYTES((char)0xF4, (char)0x8F, (char)0xBF, (char)0xC0), W(F, F)));
    /* lengths: validate, sanitize, UTF-16 */
    {
        const char bad[] = {'a', (char)0xE0, (char)0x80, (char)0x80, 'b', (char)0xF0, (char)0x9F, (char)0x98};
        char *s = dupn(bad, sizeof(bad));
        ASSERT_EQ(cr_utf8_validate(s, sizeof(bad)), 0);
        ASSERT_EQ(cr_utf8_utf16_len(s, sizeof(bad)), 6);          /* a F F F b F */
        ASSERT_EQ(cr_utf8_sanitize_len(s, sizeof(bad)), 1 + 3 * 3 + 1 + 3); /* a, 3 x U+FFFD, b, 1 x U+FFFD */
        free(s);
    }
#undef BYTES
#undef W
}

static void test_utf_truncated_sequences_every_cut(void) {
    static const uint32_t cps[] = {0x7FF, 0x800, 0xFFFF, 0x10000, 0x1F600, 0x10FFFF, 0xD7FF, 0xE000, 0x80};
    for (size_t i = 0; i < sizeof(cps) / sizeof(cps[0]); i++) {
        unsigned char b[5];
        size_t l = enc(cps[i], b);
        for (size_t cut = 1; cut < l; cut++) {
            /* at the end of the data */
            char *s = dupn(b, cut);
            uint32_t cp = 0;
            int valid = 1;
            ASSERT_EQ(cr_utf8_decode_ex(s, cut, &cp, &valid), cut);
            ASSERT_EQ(cp, 0xFFFD);
            ASSERT_EQ(valid, 0);
            ASSERT_EQ(cr_utf8_validate(s, cut), 0);
            ASSERT_EQ(cr_utf8_sanitize_len(s, cut), 3);
            ASSERT_EQ(cr_utf8_utf16_len(s, cut), 1);
            free(s);
            /* followed by an ASCII byte */
            memcpy(b + cut, "A", 1);
            s = dupn(b, cut + 1);
            ASSERT_EQ(cr_utf8_decode_ex(s, cut + 1, &cp, &valid), cut);
            ASSERT_EQ(cp, 0xFFFD);
            ASSERT_EQ(cr_utf8_utf16_len(s, cut + 1), 2);
            free(s);
            enc(cps[i], b);
        }
    }
}

static void test_utf_every_single_byte(void) {
    for (unsigned b = 0; b < 256; b++) {
        char c = (char)b;
        char *s = dupn(&c, 1);
        uint32_t cp = 0;
        int valid = 0;
        size_t k = cr_utf8_decode_ex(s, 1, &cp, &valid);
        ASSERT_EQ(k, 1);
        ASSERT_EQ(valid, b < 0x80);
        ASSERT_EQ(cp, b < 0x80 ? b : 0xFFFD);
        free(s);
    }
}

static void test_utf_sanitize_forms(void) {
    const char src[] = {'x', (char)0xC0, (char)0x80, 'y', (char)0xED, (char)0xA0, (char)0x80, (char)0xF0, (char)0x9F,
                        (char)0x98, (char)0x80, 'z', (char)0xE2, (char)0x82};
    char *s = dupn(src, sizeof(src));
    size_t need = cr_utf8_sanitize_len(s, sizeof(src));
    ASSERT_EQ(need, 1 + 6 + 1 + 9 + 4 + 1 + 3);
    ASSERT_EQ(cr_utf8_sanitize(s, sizeof(src), NULL, 0), need);
    char *out = dupn("", need);
    memset(out, 0x55, need);
    ASSERT_EQ(cr_utf8_sanitize(s, sizeof(src), out, need - 1), need); /* too small: untouched */
    ASSERT_EQ((unsigned char)out[0], 0x55);
    ASSERT_EQ(cr_utf8_sanitize(s, sizeof(src), out, need), need);
    ASSERT_EQ(cr_utf8_validate(out, need), 1);
    ASSERT_EQ(cr_utf8_utf16_len(out, need), cr_utf8_utf16_len(s, sizeof(src)));
    size_t alen = 0;
    char *al = cr_utf8_sanitize_alloc(s, sizeof(src), &alen);
    ASSERT_TRUE(al != NULL);
    ASSERT_EQ(alen, need);
    ASSERT_EQ(memcmp(al, out, need), 0);
    ASSERT_EQ(al[alen], 0);
    free(al);
    /* valid input comes back byte for byte, an empty one gives an empty NUL-terminated string */
    const char ok[] = {'a', 0, (char)0xC3, (char)0xA9, (char)0xF0, (char)0x9F, (char)0x98, (char)0x80};
    char *o = dupn(ok, sizeof(ok));
    al = cr_utf8_sanitize_alloc(o, sizeof(ok), &alen);
    ASSERT_EQ(alen, sizeof(ok));
    ASSERT_EQ(memcmp(al, ok, sizeof(ok)), 0);
    free(al);
    al = cr_utf8_sanitize_alloc("", 0, NULL);
    ASSERT_TRUE(al != NULL && al[0] == 0);
    free(al);
    free(o);
    free(out);
    free(s);
}

static void test_utf_is_ascii(void) {
    unsigned char buf[100];
    for (size_t n = 0; n <= 70; n++) {
        for (size_t i = 0; i < n; i++) {
            buf[i] = (unsigned char)('a' + i % 26);
        }
        char *s = dupn(buf, n);
        ASSERT_EQ(cr_utf8_is_ascii(s, n), 1);
        free(s);
        for (size_t bad = 0; bad < n; bad++) {
            unsigned char save = buf[bad];
            buf[bad] = 0x80;
            s = dupn(buf, n);
            ASSERT_EQ(cr_utf8_is_ascii(s, n), 0);
            free(s);
            buf[bad] = save;
        }
    }
}

static void test_utf_utf16_length_with_emoji(void) {
    /* "a😀é€😀" = 1 + 2 + 1 + 1 + 2 */
    const char t[] = "a\xF0\x9F\x98\x80\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80";
    char *s = dupn(t, sizeof(t) - 1);
    ASSERT_EQ(cr_utf8_utf16_len(s, sizeof(t) - 1), 7);
    ASSERT_EQ(cr_utf8_utf16_len(s, 0), 0);
    uint16_t u[7];
    ASSERT_EQ(cr_utf8_to_utf16(s, sizeof(t) - 1, u, 7), 7);
    ASSERT_EQ(u[0], 'a');
    ASSERT_EQ(u[1], 0xD83D);
    ASSERT_EQ(u[2], 0xDE00);
    ASSERT_EQ(u[3], 0xE9);
    ASSERT_EQ(u[4], 0x20AC);
    ASSERT_EQ(u[5], 0xD83D);
    ASSERT_EQ(u[6], 0xDE00);
    free(s);
}

/* ---- conversion ---- */

static void test_utf_roundtrip_every_code_point(void) {
    size_t cap = 0x110000 * 4;
    unsigned char *utf8 = (unsigned char *)malloc(cap);
    size_t n = 0, count = 0;
    for (uint32_t cp = 0; cp < 0x110000; cp++) {
        if (cp >= 0xD800 && cp <= 0xDFFF) {
            continue;
        }
        n += enc(cp, utf8 + n);
        count++;
    }
    char *s = dupn(utf8, n);
    free(utf8);
    ASSERT_EQ(cr_utf8_validate(s, n), 1);
    ASSERT_EQ(cr_utf8_sanitize_len(s, n), n);
    size_t ulen = cr_utf8_utf16_len(s, n);
    ASSERT_EQ(ulen, count + (0x110000 - 0x10000));
    uint16_t *u = (uint16_t *)malloc(ulen * sizeof(uint16_t));
    ASSERT_EQ(cr_utf8_to_utf16(s, n, u, ulen), ulen);
    /* the units: BMP as they are, astral as pairs */
    size_t k = 0;
    for (uint32_t cp = 0; cp < 0x110000; cp++) {
        if (cp >= 0xD800 && cp <= 0xDFFF) {
            continue;
        }
        if (cp < 0x10000) {
            ASSERT_EQ(u[k++], cp);
        } else {
            ASSERT_EQ(u[k++], 0xD800 + ((cp - 0x10000) >> 10));
            ASSERT_EQ(u[k++], 0xDC00 + ((cp - 0x10000) & 0x3FF));
        }
    }
    ASSERT_EQ(k, ulen);
    ASSERT_EQ(cr_utf16_to_utf8(u, ulen, NULL, 0), n);
    char *back = (char *)malloc(n);
    ASSERT_EQ(cr_utf16_to_utf8(u, ulen, back, n), n);
    ASSERT_EQ(memcmp(back, s, n), 0);
    free(back);
    free(u);
    free(s);
}

static void test_utf_lone_surrogates_utf16_to_utf8(void) {
    const char fffd[] = "\xEF\xBF\xBD";
    static const uint16_t c1[] = {0xD800};
    static const uint16_t c2[] = {0xDC00};
    static const uint16_t c3[] = {0xD800, 0x41};
    static const uint16_t c4[] = {0xDC00, 0xD800, 0xDC00};
    static const uint16_t c5[] = {0x41, 0xD83D};
    static const uint16_t c6[] = {0xD83D, 0xD83D, 0xDE00};
    static const uint16_t c7[] = {0xDBFF, 0xDFFF};
    struct {
        const uint16_t *u;
        size_t n;
        const char *want;
        size_t wn;
    } cases[] = {
        {c1, 1, fffd, 3},
        {c2, 1, fffd, 3},
        {c3, 2, "\xEF\xBF\xBD" "A", 4},
        {c4, 3, "\xEF\xBF\xBD\xF0\x90\x80\x80", 7}, /* lone low, then the pair D800 DC00 = U+10000 */
        {c5, 2, "A\xEF\xBF\xBD", 4},
        {c6, 3, "\xEF\xBF\xBD\xF0\x9F\x98\x80", 7},
        {c7, 2, "\xF4\x8F\xBF\xBF", 4},
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        uint16_t *u = (uint16_t *)malloc(cases[i].n * sizeof(uint16_t));
        memcpy(u, cases[i].u, cases[i].n * sizeof(uint16_t));
        ASSERT_EQ(cr_utf16_to_utf8(u, cases[i].n, NULL, 0), cases[i].wn);
        char *exact = (char *)malloc(cases[i].wn);
        ASSERT_EQ(cr_utf16_to_utf8(u, cases[i].n, exact, cases[i].wn), cases[i].wn);
        ASSERT_EQ(memcmp(exact, cases[i].want, cases[i].wn), 0);
        ASSERT_EQ(cr_utf8_validate(exact, cases[i].wn), 1);
        free(exact);
        free(u);
    }
}

static void test_utf_conversion_buffer_conventions(void) {
    const char t[] = "a\xF0\x9F\x98\x80z";
    char *s = dupn(t, 6);
    uint16_t small[3] = {0x1111, 0x1111, 0x1111};
    ASSERT_EQ(cr_utf8_to_utf16(s, 6, small, 3), 4); /* needs 4: untouched */
    ASSERT_EQ(small[0], 0x1111);
    ASSERT_EQ(cr_utf8_to_utf16(s, 6, NULL, 0), 4);
    ASSERT_EQ(cr_utf8_to_utf16("", 0, NULL, 0), 0);
    ASSERT_EQ(cr_utf16_to_utf8(NULL, 0, NULL, 0), 0);
    uint16_t u[4];
    ASSERT_EQ(cr_utf8_to_utf16(s, 6, u, 4), 4);
    char out[6];
    memset(out, 0x55, sizeof(out));
    ASSERT_EQ(cr_utf16_to_utf8(u, 4, out, 5), 6); /* needs 6: untouched */
    ASSERT_EQ((unsigned char)out[0], 0x55);
    ASSERT_EQ(cr_utf16_to_utf8(u, 4, out, 6), 6);
    ASSERT_EQ(memcmp(out, t, 6), 0);
    /* invalid UTF-8 goes through UTF-16 sanitized */
    const char bad[] = {'a', (char)0xC0, (char)0x80, 'b'};
    char *b = dupn(bad, 4);
    uint16_t bu[4];
    ASSERT_EQ(cr_utf8_to_utf16(b, 4, bu, 4), 4);
    ASSERT_EQ(bu[1], 0xFFFD);
    ASSERT_EQ(bu[2], 0xFFFD);
    free(b);
    free(s);
}

/* ---- the index against the reference ---- */

typedef struct {
    RChar *ch;
    size_t chn;
    uint16_t *units;
    size_t ulen;
    size_t *unit_char; /* per unit: the character it belongs to */
} Ref;

static void ref_make(Ref *r, const unsigned char *s, size_t n) {
    r->ch = (RChar *)malloc((n ? n : 1) * sizeof(RChar));
    r->chn = ref_chars(s, n, r->ch);
    r->units = (uint16_t *)malloc((2 * r->chn + 1) * sizeof(uint16_t));
    r->ulen = ref_units(r->ch, r->chn, r->units);
    r->unit_char = (size_t *)malloc((r->ulen + 1) * sizeof(size_t));
    size_t u = 0;
    for (size_t i = 0; i < r->chn; i++) {
        r->unit_char[u++] = i;
        if (r->ch[i].cp >= 0x10000) {
            r->unit_char[u++] = i;
        }
    }
}

static void ref_free(Ref *r) {
    free(r->ch);
    free(r->units);
    free(r->unit_char);
}

/* Is the unit u the low half of an astral character? */
static int ref_mid(const Ref *r, size_t u) {
    return u > 0 && r->unit_char[u - 1] == r->unit_char[u];
}

/* Every UTF-16 index and every byte offset of the string, with and without a cursor, in several orders */
static int check_index(const unsigned char *bytes, size_t n, int random_orders) {
    char *s = dupn(bytes, n);
    Ref r;
    ref_make(&r, bytes, n);
    CRUtfIndex idx;
    int rc = 0;
    CHECK(cr_utf_index_build(&idx, s, n));
    int ascii = 1;
    for (size_t i = 0; i < n; i++) {
        ascii &= bytes[i] < 0x80;
    }
    if (idx.byte_len != n || idx.utf16_len != r.ulen || idx.ascii != ascii || (idx.checkpoints != NULL) == ascii) {
        fprintf(stderr, "  FAIL index header: %zu/%zu %zu/%zu ascii %d/%d\n", idx.byte_len, n, idx.utf16_len, r.ulen,
                idx.ascii, ascii);
        goto done;
    }
    if (cr_utf8_utf16_len(s, n) != r.ulen) {
        goto done;
    }
    for (int pass = 0; pass < 4; pass++) {
        CRUtfCursor cur;
        cr_utf_cursor_reset(&cur);
        CRUtfCursor *c = pass == 0 ? NULL : &cur;
        size_t steps = r.ulen + 1;
        for (size_t step = 0; step < steps; step++) {
            size_t u;
            if (pass == 1 || pass == 0) {
                u = step;                       /* ascending */
            } else if (pass == 2) {
                u = r.ulen - step;              /* descending */
            } else {
                u = random_orders ? rnd() % (r.ulen + 1) : step; /* random */
            }
            int mid = -1;
            size_t b = cr_utf_index_byte_of_utf16(&idx, s, n, c, u, &mid);
            size_t want_b = u == r.ulen ? n : r.ch[r.unit_char[u]].byte;
            int want_mid = u == r.ulen ? 0 : ref_mid(&r, u);
            g_utf_checks++;
            if (b != want_b || mid != want_mid) {
                fprintf(stderr, "  FAIL byte_of_utf16(%zu) pass %d: %zu mid %d, want %zu mid %d\n", u, pass, b, mid,
                        want_b, want_mid);
                goto done;
            }
            if (u < r.ulen) {
                uint16_t ch = cr_utf_unichar_at(&idx, s, n, c, u);
                g_utf_checks++;
                if (ch != r.units[u]) {
                    fprintf(stderr, "  FAIL unichar_at(%zu): %04X want %04X\n", u, ch, r.units[u]);
                    goto done;
                }
            }
        }
        for (size_t step = 0; step <= n + 1; step++) {
            size_t byte = pass == 2 ? n + 1 - step : (pass == 3 && random_orders ? rnd() % (n + 2) : step);
            int onb = -1;
            size_t u = cr_utf_index_utf16_of_byte(&idx, s, n, c, byte, &onb);
            size_t want_u, want_on;
            if (byte >= n) {
                want_u = r.ulen;
                want_on = 1;
            } else {
                /* the character holding the byte */
                size_t ci = 0;
                while (ci + 1 < r.chn && r.ch[ci + 1].byte <= byte) {
                    ci++;
                }
                size_t uu = 0;
                for (size_t k = 0; k < ci; k++) {
                    uu += r.ch[k].cp >= 0x10000 ? 2 : 1;
                }
                want_u = uu;
                want_on = r.ch[ci].byte == byte;
            }
            g_utf_checks++;
            if (u != want_u || (size_t)onb != want_on) {
                fprintf(stderr, "  FAIL utf16_of_byte(%zu) pass %d: %zu on %d, want %zu on %zu\n", byte, pass, u, onb,
                        want_u, want_on);
                goto done;
            }
        }
    }
    {
        int mid = 5;
        g_utf_checks++;
        if (cr_utf_index_byte_of_utf16(&idx, s, n, NULL, r.ulen + 1, &mid) != SIZE_MAX || mid != 0) {
            goto done;
        }
        if (cr_utf_unichar_at(&idx, s, n, NULL, r.ulen) != 0) {
            goto done;
        }
    }
    rc = 1;
done:
    cr_utf_index_free(&idx);
    ref_free(&r);
    free(s);
    return rc;
}

/* A string from random characters: kinds = bit set of 1 ASCII, 2 two-byte, 4 three-byte, 8 four-byte, 16 NUL,
   32 invalid bytes; about `units` UTF-16 units. Returns the malloc'd bytes. */
static unsigned char *make_string(size_t units, unsigned kinds, size_t *outn) {
    size_t cap = units * 4 + 8;
    unsigned char *b = (unsigned char *)malloc(cap);
    size_t n = 0, u = 0;
    while (u < units) {
        unsigned k;
        do {
            k = 1u << (rnd() % 6);
        } while (!(kinds & k));
        switch (k) {
        case 1:
            b[n++] = (unsigned char)(0x20 + rnd() % 0x5F);
            u++;
            break;
        case 2:
            n += enc(0x80 + rnd() % (0x800 - 0x80), b + n);
            u++;
            break;
        case 4: {
            uint32_t cp;
            do {
                cp = 0x800 + rnd() % (0x10000 - 0x800);
            } while (cp >= 0xD800 && cp <= 0xDFFF);
            n += enc(cp, b + n);
            u++;
            break;
        }
        case 8:
            n += enc(0x10000 + rnd() % 0x100000, b + n);
            u += 2;
            break;
        case 16:
            b[n++] = 0;
            u++;
            break;
        default:
            b[n++] = (unsigned char)(0x80 + rnd() % 0x80);
            u++;
            break;
        }
    }
    *outn = n;
    return b;
}

static void test_utf_index_every_position_mixed_strings(void) {
    static const unsigned kinds[] = {1, 1 | 2, 1 | 4, 1 | 8, 2 | 4 | 8, 1 | 2 | 4 | 8 | 16, 1 | 2 | 4 | 8 | 16 | 32, 8, 32};
    static const size_t sizes[] = {0, 1, 2, 3, 7, 63, 64, 65, 127, 128, 129, 200};
    for (size_t k = 0; k < sizeof(kinds) / sizeof(kinds[0]); k++) {
        for (size_t z = 0; z < sizeof(sizes) / sizeof(sizes[0]); z++) {
            for (int rep = 0; rep < 3; rep++) {
                size_t n;
                unsigned char *b = make_string(sizes[z], kinds[k], &n);
                int ok = check_index(b, n, 1);
                free(b);
                ASSERT_TRUE(ok);
            }
        }
    }
}

static void test_utf_index_checkpoints_crossing_64_units(void) {
    /* strings of a few thousand units with every mix */
    static const unsigned kinds[] = {1 | 2, 1 | 2 | 4 | 8, 8, 1 | 8, 4 | 8 | 16};
    for (size_t k = 0; k < sizeof(kinds) / sizeof(kinds[0]); k++) {
        size_t n;
        unsigned char *b = make_string(3000 + k * 37, kinds[k], &n);
        int ok = check_index(b, n, 1);
        free(b);
        ASSERT_TRUE(ok);
    }
    /* astral characters at every offset around the checkpoints at 64, 128, ...: both skews */
    for (size_t pad = 60; pad <= 70; pad++) {
        for (size_t reps = 1; reps <= 4; reps++) {
            unsigned char *b = (unsigned char *)malloc(pad + reps * 64 * 4 + 16);
            size_t n = 0;
            for (size_t i = 0; i < pad; i++) {
                b[n++] = 'a';
            }
            for (size_t r = 0; r < reps * 40; r++) {
                n += enc(0x1F600 + (uint32_t)r, b + n);
                if (r % 7 == 0) {
                    n += enc(0xE9, b + n);
                }
            }
            int ok = check_index(b, n, 1);
            free(b);
            ASSERT_TRUE(ok);
        }
    }
}

static void test_utf_index_ascii_has_no_table(void) {
    const char t[] = "hello, world\0with NUL";
    char *s = dupn(t, sizeof(t) - 1);
    CRUtfIndex idx;
    ASSERT_EQ(cr_utf_index_build(&idx, s, sizeof(t) - 1), 1);
    ASSERT_EQ(idx.ascii, 1);
    ASSERT_TRUE(idx.checkpoints == NULL && idx.skew == NULL);
    ASSERT_EQ(idx.utf16_len, sizeof(t) - 1);
    int mid = 1;
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, s, sizeof(t) - 1, NULL, 5, &mid), 5);
    ASSERT_EQ(mid, 0);
    ASSERT_EQ(cr_utf_unichar_at(&idx, s, sizeof(t) - 1, NULL, 12), 0);
    cr_utf_index_free(&idx);
    ASSERT_TRUE(idx.checkpoints == NULL);
    ASSERT_EQ(cr_utf_index_build(&idx, "", 0), 1);
    ASSERT_EQ(idx.utf16_len, 0);
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, "", 0, NULL, 0, NULL), 0);
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, "", 0, NULL, 1, NULL), SIZE_MAX);
    cr_utf_index_free(&idx);
    free(s);
}

static void test_utf_index_mid_pair_and_unichar(void) {
    /* "a😀b" */
    const char t[] = "a\xF0\x9F\x98\x80" "b\xC3\xA9";
    char *s = dupn(t, sizeof(t) - 1);
    size_t n = sizeof(t) - 1;
    CRUtfIndex idx;
    ASSERT_EQ(cr_utf_index_build(&idx, s, n), 1);
    ASSERT_EQ(idx.utf16_len, 5);
    int mid;
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, s, n, NULL, 1, &mid), 1);
    ASSERT_EQ(mid, 0);
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, s, n, NULL, 2, &mid), 1);
    ASSERT_EQ(mid, 1);
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, s, n, NULL, 3, &mid), 5);
    ASSERT_EQ(mid, 0);
    ASSERT_EQ(cr_utf_index_byte_of_utf16(&idx, s, n, NULL, 5, &mid), n);
    ASSERT_EQ(cr_utf_unichar_at(&idx, s, n, NULL, 1), 0xD83D);
    ASSERT_EQ(cr_utf_unichar_at(&idx, s, n, NULL, 2), 0xDE00);
    ASSERT_EQ(cr_utf_unichar_at(&idx, s, n, NULL, 4), 0xE9);
    int on;
    ASSERT_EQ(cr_utf_index_utf16_of_byte(&idx, s, n, NULL, 3, &on), 1); /* inside the emoji */
    ASSERT_EQ(on, 0);
    ASSERT_EQ(cr_utf_index_utf16_of_byte(&idx, s, n, NULL, 5, &on), 3);
    ASSERT_EQ(on, 1);
    ASSERT_EQ(cr_utf_index_utf16_of_byte(&idx, s, n, NULL, 100, &on), 5);
    cr_utf_index_free(&idx);
    free(s);
}

/* ---- substrings ---- */

static int check_substrings(const unsigned char *bytes, size_t n, int all) {
    char *s = dupn(bytes, n);
    Ref r;
    ref_make(&r, bytes, n);
    CRUtfIndex idx;
    int rc = 0;
    CHECK(cr_utf_index_build(&idx, s, n));
    CRUtfCursor cur;
    cr_utf_cursor_reset(&cur);
    unsigned char *want = (unsigned char *)malloc(3 * r.ulen + 4);
    size_t pairs = all ? (r.ulen + 1) * (r.ulen + 1) : 400;
    for (size_t p = 0; p < pairs; p++) {
        size_t loc, len;
        if (all) {
            loc = p / (r.ulen + 1);
            len = p % (r.ulen + 1);
            if (loc + len > r.ulen) {
                continue;
            }
        } else {
            loc = rnd() % (r.ulen + 1);
            len = rnd() % (r.ulen - loc + 1);
        }
        size_t wn = ref_utf8_of_units(r.units + loc, len, want);
        size_t need = cr_utf8_substring_utf16(&idx, s, n, &cur, loc, len, NULL, 0);
        char *out = (char *)malloc(wn ? wn : 1);
        size_t got = cr_utf8_substring_utf16(&idx, s, n, p % 2 ? &cur : NULL, loc, len, out, wn);
        g_utf_checks++;
        if (need != wn || got != wn || memcmp(out, want, wn) != 0) {
            fprintf(stderr, "  FAIL substring(%zu,%zu): need %zu got %zu want %zu\n", loc, len, need, got, wn);
            free(out);
            goto done;
        }
        free(out);
        /* the bytes variant: whole characters only */
        size_t bs = 99, bl = 99;
        int head = -1, tail = -1;
        CHECK(cr_utf8_substring_utf16_bytes(&idx, s, n, &cur, loc, len, &bs, &bl, &head, &tail));
        size_t first = SIZE_MAX, total = 0, u = 0;
        for (size_t i = 0; i < r.chn; i++) {
            size_t w = r.ch[i].cp >= 0x10000 ? 2 : 1;
            if (u >= loc && u + w <= loc + len) {
                if (first == SIZE_MAX) {
                    first = r.ch[i].byte;
                }
                total += r.ch[i].len;
            }
            u += w;
        }
        int want_head = len > 0 && loc < r.ulen && ref_mid(&r, loc);
        int want_tail = len > 0 && loc + len < r.ulen && ref_mid(&r, loc + len);
        if (bl != total || (total && bs != first) || head != want_head || tail != want_tail) {
            fprintf(stderr, "  FAIL substring bytes (%zu,%zu): %zu+%zu head %d tail %d, want %zu+%zu head %d tail %d\n",
                    loc, len, bs, bl, head, tail, first, total, want_head, want_tail);
            goto done;
        }
    }
    rc = 1;
done:
    free(want);
    cr_utf_index_free(&idx);
    ref_free(&r);
    free(s);
    return rc;
}

static void test_utf_substring_all_ranges(void) {
    /* "a😀é😀😀€\0b" and mixes with invalid bytes, every (loc, len) */
    const unsigned char t[] = "a\xF0\x9F\x98\x80\xC3\xA9\xF0\x9F\x98\x80\xF0\x9F\x98\x81\xE2\x82\xAC\0b";
    ASSERT_TRUE(check_substrings(t, sizeof(t) - 1, 1));
    const unsigned char bad[] = "\xF0\x9F\x98\x80\xC0\x80x\xF0\x9F\xF0\x9F\x98\x80\xE2\x82";
    ASSERT_TRUE(check_substrings(bad, sizeof(bad) - 1, 1));
    for (int rep = 0; rep < 40; rep++) {
        size_t n;
        unsigned char *b = make_string(10 + rnd() % 14, rep % 2 ? 1 | 8 : 1 | 2 | 4 | 8 | 32, &n);
        int ok = check_substrings(b, n, 1);
        free(b);
        ASSERT_TRUE(ok);
    }
    for (int rep = 0; rep < 10; rep++) {
        size_t n;
        unsigned char *b = make_string(1500, 1 | 2 | 4 | 8, &n);
        int ok = check_substrings(b, n, 0);
        free(b);
        ASSERT_TRUE(ok);
    }
}

static void test_utf_substring_cut_pairs_are_replacement_characters(void) {
    /* "a😀b": [2,2) = low half + 'b'... pinned bytes */
    const char t[] = "a\xF0\x9F\x98\x80" "b";
    char *s = dupn(t, 6);
    CRUtfIndex idx;
    ASSERT_EQ(cr_utf_index_build(&idx, s, 6), 1);
    char out[16];
    size_t k = cr_utf8_substring_utf16(&idx, s, 6, NULL, 2, 2, out, sizeof(out)); /* low half, 'b' */
    ASSERT_EQ(k, 4);
    ASSERT_EQ(memcmp(out, "\xEF\xBF\xBD" "b", 4), 0);
    k = cr_utf8_substring_utf16(&idx, s, 6, NULL, 0, 2, out, sizeof(out)); /* 'a', high half */
    ASSERT_EQ(k, 4);
    ASSERT_EQ(memcmp(out, "a\xEF\xBF\xBD", 4), 0);
    k = cr_utf8_substring_utf16(&idx, s, 6, NULL, 1, 2, out, sizeof(out)); /* the whole emoji */
    ASSERT_EQ(k, 4);
    ASSERT_EQ(memcmp(out, "\xF0\x9F\x98\x80", 4), 0);
    k = cr_utf8_substring_utf16(&idx, s, 6, NULL, 2, 1, out, sizeof(out)); /* only the low half */
    ASSERT_EQ(k, 3);
    size_t bs, bl;
    int head, tail;
    ASSERT_EQ(cr_utf8_substring_utf16_bytes(&idx, s, 6, NULL, 0, 2, &bs, &bl, &head, &tail), 1);
    ASSERT_EQ(bs, 0);
    ASSERT_EQ(bl, 1);
    ASSERT_EQ(head, 0);
    ASSERT_EQ(tail, 1);
    ASSERT_EQ(cr_utf8_substring_utf16_bytes(&idx, s, 6, NULL, 2, 2, &bs, &bl, &head, &tail), 1);
    ASSERT_EQ(bs, 5);
    ASSERT_EQ(bl, 1);
    ASSERT_EQ(head, 1);
    ASSERT_EQ(tail, 0);
    cr_utf_index_free(&idx);
    free(s);
}

static void test_utf_substring_out_of_range(void) {
    const char t[] = "a\xF0\x9F\x98\x80" "b";
    char *s = dupn(t, 6);
    CRUtfIndex idx;
    ASSERT_EQ(cr_utf_index_build(&idx, s, 6), 1);
    size_t bs, bl;
    ASSERT_EQ(cr_utf8_substring_utf16(&idx, s, 6, NULL, 4, 1, NULL, 0), SIZE_MAX);
    ASSERT_EQ(cr_utf8_substring_utf16(&idx, s, 6, NULL, 5, 0, NULL, 0), SIZE_MAX);
    ASSERT_EQ(cr_utf8_substring_utf16(&idx, s, 6, NULL, 0, SIZE_MAX, NULL, 0), SIZE_MAX);
    ASSERT_EQ(cr_utf8_substring_utf16(&idx, s, 6, NULL, SIZE_MAX, 2, NULL, 0), SIZE_MAX);
    ASSERT_EQ(cr_utf8_substring_utf16_bytes(&idx, s, 6, NULL, 1, SIZE_MAX, &bs, &bl, NULL, NULL), 0);
    ASSERT_EQ(cr_utf8_substring_utf16(&idx, s, 6, NULL, 4, 0, NULL, 0), 0); /* empty at the end */
    ASSERT_EQ(cr_utf8_substring_utf16(&idx, s, 6, NULL, 0, 4, NULL, 0), 6);
    cr_utf_index_free(&idx);
    free(s);
}

/* ---- exhaustive and fuzz against the reference ---- */

/* The engine and the reference on one byte string, in every respect */
static int compare_engine_to_reference(const unsigned char *bytes, size_t n) {
    char *s = dupn(bytes, n);
    Ref r;
    ref_make(&r, bytes, n);
    int rc = 0;
    size_t i = 0, ci = 0, san = 0;
    int all_valid = 1;
    while (i < n) {
        uint32_t cp = 1;
        int v = -1;
        size_t k = cr_utf8_decode_ex(s + i, n - i, &cp, &v);
        g_utf_checks++;
        if (k != r.ch[ci].len || cp != r.ch[ci].cp || v != r.ch[ci].valid || r.ch[ci].byte != i) {
            fprintf(stderr, "  FAIL decode at %zu: consumed %zu cp %X valid %d, want %zu %X %d\n", i, k, cp, v,
                    r.ch[ci].len, r.ch[ci].cp, r.ch[ci].valid);
            goto done;
        }
        san += v ? k : 3;
        all_valid &= v;
        i += k;
        ci++;
    }
    CHECK(ci == r.chn);
    CHECK(cr_utf8_validate(s, n) == all_valid);
    CHECK(cr_utf8_utf16_len(s, n) == r.ulen);
    CHECK(cr_utf8_sanitize_len(s, n) == san);
    {
        char *o = (char *)malloc(san ? san : 1);
        CHECK(cr_utf8_sanitize(s, n, o, san) == san);
        CHECK(cr_utf8_validate(o, san));
        /* the sanitized form has the characters of the reference, with valid ones kept */
        unsigned char *want = (unsigned char *)malloc(4 * r.chn + 1);
        size_t w = 0;
        for (size_t c = 0; c < r.chn; c++) {
            w += enc(r.ch[c].cp, want + w);
        }
        CHECK(w == san && memcmp(want, o, san) == 0);
        free(want);
        free(o);
    }
    {
        uint16_t *u = (uint16_t *)malloc((r.ulen ? r.ulen : 1) * sizeof(uint16_t));
        CHECK(cr_utf8_to_utf16(s, n, u, r.ulen) == r.ulen);
        CHECK(memcmp(u, r.units, r.ulen * sizeof(uint16_t)) == 0);
        size_t back = cr_utf16_to_utf8(u, r.ulen, NULL, 0);
        CHECK(back == san);
        char *bb = (char *)malloc(back ? back : 1);
        CHECK(cr_utf16_to_utf8(u, r.ulen, bb, back) == back);
        char *o = cr_utf8_sanitize_alloc(s, n, NULL);
        CHECK(memcmp(bb, o, back) == 0);
        free(o);
        free(bb);
        free(u);
    }
    rc = 1;
done:
    ref_free(&r);
    free(s);
    return rc;
}

static void test_utf_exhaustive_two_and_three_byte_strings(void) {
    unsigned char b[3];
    for (unsigned x = 0; x < 256; x++) {
        for (unsigned y = 0; y < 256; y++) {
            b[0] = (unsigned char)x;
            b[1] = (unsigned char)y;
            ASSERT_TRUE(compare_engine_to_reference(b, 2));
        }
    }
    /* three bytes: decode only (the full comparison above is the slow part) */
    char *s = (char *)malloc(3); /* exactly 3 bytes, for the sanitizer */
    for (unsigned x = 0; x < 256; x++) {
        for (unsigned y = 0; y < 256; y++) {
            for (unsigned z = 0; z < 256; z++) {
                b[0] = (unsigned char)x;
                b[1] = (unsigned char)y;
                b[2] = (unsigned char)z;
                memcpy(s, b, 3);
                uint32_t cp, rcp;
                int v, rv;
                size_t k = cr_utf8_decode_ex(s, 3, &cp, &v);
                size_t rk = ref_decode(b, 3, &rcp, &rv);
                g_utf_checks++;
                if (!(k == rk && cp == rcp && v == rv)) {
                    fprintf(stderr, "  FAIL 3-byte %02X %02X %02X\n", x, y, z);
                    g_current_test_failed = 1;
                    free(s);
                    return;
                }
            }
        }
    }
    free(s);
}

static void test_utf_exhaustive_four_byte_leads(void) {
    static const unsigned vals[] = {0x00, 0x41, 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBF, 0xC0, 0xC2, 0xF0, 0xFF};
    const size_t nv = sizeof(vals) / sizeof(vals[0]);
    unsigned char b[4];
    for (unsigned lead = 0xE0; lead <= 0xFF; lead++) {
        for (size_t i = 0; i < nv; i++) {
            for (size_t j = 0; j < nv; j++) {
                for (size_t k = 0; k < nv; k++) {
                    b[0] = (unsigned char)lead;
                    b[1] = (unsigned char)vals[i];
                    b[2] = (unsigned char)vals[j];
                    b[3] = (unsigned char)vals[k];
                    ASSERT_TRUE(compare_engine_to_reference(b, 4));
                }
            }
        }
    }
}

static unsigned char fuzz_byte(void) {
    static const unsigned char pool[] = {0x00, 0x41, 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBF, 0xC0, 0xC1, 0xC2, 0xDF,
                                         0xE0, 0xE1, 0xEC, 0xED, 0xEE, 0xEF, 0xF0, 0xF1, 0xF3, 0xF4, 0xF5, 0xFF};
    if (rnd() % 4 == 0) {
        return (unsigned char)rnd();
    }
    return pool[rnd() % sizeof(pool)];
}

static void test_utf_fuzz_engine_vs_reference(void) {
    g_rng = 0x1234567887654321ull; /* fixed seed */
    for (int it = 0; it < 40000; it++) {
        size_t n = rnd() % 41;
        unsigned char b[48];
        for (size_t i = 0; i < n; i++) {
            b[i] = fuzz_byte();
        }
        /* sometimes splice in a valid character so that the context before and after is varied */
        if (n >= 4 && rnd() % 3 == 0) {
            size_t at = rnd() % (n - 3);
            enc(rnd() % 0x110000 % 0xD800 + (rnd() % 2 ? 0x10000 : 0), b + at);
        }
        ASSERT_TRUE(compare_engine_to_reference(b, n));
    }
}

static void test_utf_fuzz_index_and_substring_vs_reference(void) {
    g_rng = 0xDEADBEEFCAFEF00Dull;
    for (int it = 0; it < 4000; it++) {
        size_t n = rnd() % 200;
        unsigned char *b = (unsigned char *)malloc(n ? n : 1);
        for (size_t i = 0; i < n; i++) {
            b[i] = rnd() % 3 ? (unsigned char)(0x20 + rnd() % 0x5F) : fuzz_byte();
        }
        if (it % 4 == 0) { /* mostly well-formed strings with astral characters and a few bad bytes */
            free(b);
            b = make_string(rnd() % 200, it % 8 == 0 ? 1 | 2 | 4 | 8 | 16 | 32 : 1 | 2 | 4 | 8, &n);
        }
        int ok = check_index(b, n, 1);
        if (ok && n < 60) {
            ok = check_substrings(b, n, 1);
        }
        free(b);
        ASSERT_TRUE(ok);
    }
}

void run_utf_tests(void) {
    long before = g_utf_checks;
    RUN_TEST(test_utf_decode_valid_sequences);
    RUN_TEST(test_utf_decode_noncharacters_and_nul);
    RUN_TEST(test_utf_invalid_sequences_substitution);
    RUN_TEST(test_utf_truncated_sequences_every_cut);
    RUN_TEST(test_utf_every_single_byte);
    RUN_TEST(test_utf_sanitize_forms);
    RUN_TEST(test_utf_is_ascii);
    RUN_TEST(test_utf_utf16_length_with_emoji);
    RUN_TEST(test_utf_roundtrip_every_code_point);
    RUN_TEST(test_utf_lone_surrogates_utf16_to_utf8);
    RUN_TEST(test_utf_conversion_buffer_conventions);
    RUN_TEST(test_utf_index_every_position_mixed_strings);
    RUN_TEST(test_utf_index_checkpoints_crossing_64_units);
    RUN_TEST(test_utf_index_ascii_has_no_table);
    RUN_TEST(test_utf_index_mid_pair_and_unichar);
    RUN_TEST(test_utf_substring_all_ranges);
    RUN_TEST(test_utf_substring_cut_pairs_are_replacement_characters);
    RUN_TEST(test_utf_substring_out_of_range);
    RUN_TEST(test_utf_exhaustive_two_and_three_byte_strings);
    RUN_TEST(test_utf_exhaustive_four_byte_leads);
    RUN_TEST(test_utf_fuzz_engine_vs_reference);
    RUN_TEST(test_utf_fuzz_index_and_substring_vs_reference);
    printf("utf: %ld comparisons made\n", g_utf_checks - before);
}

#ifdef UTF_STANDALONE
int main(void) {
    run_utf_tests();
    printf("\nSummary: %d/%d tests passed (skipped %d)\n", g_tests_run - g_tests_failed, g_tests_run, g_tests_skipped);
    return g_tests_failed == 0 ? 0 : 1;
}
#endif
