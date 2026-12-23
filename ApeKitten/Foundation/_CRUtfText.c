/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Unicode text operations on UTF-8 for NSString: case mapping, case folding, comparison, collation and search.
 * Plain C99, no dependencies, no locale. The data is generated (_CRUtfData.c); the rules follow macOS, see _CRUtf.h.
 */

#include <stdlib.h>
#include <string.h>

#include "_CRUtf.h"
#include "_CRUtfData.h"

/* ---- table lookups ---- */

static int range_find(const CRUtfRange *t, size_t count, uint32_t cp, int32_t *delta) {
    size_t lo = 0, hi = count;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (t[mid].start <= cp) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo == 0) return 0;
    const CRUtfRange *r = &t[lo - 1];
    uint32_t span = cp - r->start;
    uint32_t cnt = (r->info & 1023u) + 1u;
    uint32_t stride = (r->info & 1024u) ? 2u : 1u;
    if (span > (cnt - 1u) * stride || (stride == 2u && (span & 1u))) return 0;
    int32_t d = (int32_t)(r->info >> 11);
    if (d & 0x100000) d -= 0x200000;
    *delta = d;
    return 1;
}

uint32_t cr_unicode_simple_lower(uint32_t cp) {
    int32_t d;
    return range_find(cr_utf_lower_ranges, cr_utf_lower_ranges_count, cp, &d) ? (uint32_t)((int32_t)cp + d) : cp;
}

uint32_t cr_unicode_simple_upper(uint32_t cp) {
    int32_t d;
    return range_find(cr_utf_upper_ranges, cr_utf_upper_ranges_count, cp, &d) ? (uint32_t)((int32_t)cp + d) : cp;
}

uint32_t cr_unicode_simple_title(uint32_t cp) {
    int32_t d;
    if (range_find(cr_utf_title_exc_ranges, cr_utf_title_exc_ranges_count, cp, &d)) return (uint32_t)((int32_t)cp + d);
    return cr_unicode_simple_upper(cp);
}

unsigned cr_unicode_class(uint32_t cp) {
    size_t lo = 0, hi = cr_utf_class_runs_count;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if ((cr_utf_class_runs[mid] & 0x1FFFFFu) <= cp) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo == 0 ? 0u : (cr_utf_class_runs[lo - 1] >> 21);
}

static int is_cased(uint32_t cp) {
    return (cr_unicode_class(cp) & CR_UTF_CLASS_CASED) != 0;
}

/* case ignorable the way macOS means it (not cased) */
static int is_ignorable(uint32_t cp) {
    unsigned k = cr_unicode_class(cp);
    return (k & CR_UTF_CLASS_IGNORABLE) && !(k & CR_UTF_CLASS_CASED);
}

static const CRUtfSpecial *special_find(uint32_t cp) {
    if (cp > 0xFFFF) return NULL;
    size_t lo = 0, hi = cr_utf_special_count;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (cr_utf_special[mid].cp < cp) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo < cr_utf_special_count && cr_utf_special[lo].cp == cp ? &cr_utf_special[lo] : NULL;
}

static size_t pool_get(uint16_t off, uint32_t *out) {
    size_t n = cr_utf_pool[off];
    for (size_t i = 0; i < n; i++) out[i] = cr_utf_pool[off + 1 + i];
    return n;
}

size_t cr_unicode_fold(uint32_t cp, uint32_t out[3]) {
    if (cp <= 0xFFFF) {
        size_t lo = 0, hi = cr_utf_full_fold_count;
        while (lo < hi) {
            size_t mid = lo + (hi - lo) / 2;
            if (cr_utf_full_fold[mid].cp < cp) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo < cr_utf_full_fold_count && cr_utf_full_fold[lo].cp == cp) return pool_get(cr_utf_full_fold[lo].offset, out);
    }
    int32_t d;
    if (range_find(cr_utf_fold_exc_ranges, cr_utf_fold_exc_ranges_count, cp, &d)) {
        out[0] = (uint32_t)((int32_t)cp + d);
    } else {
        out[0] = cr_unicode_simple_lower(cp);
    }
    return 1;
}

static size_t decompose_into(uint32_t cp, uint32_t *out, size_t n) {
    if (cp >= 0xAC00 && cp < 0xAC00 + 11172) {
        uint32_t s = cp - 0xAC00;
        out[n++] = 0x1100 + s / 588;
        out[n++] = 0x1161 + (s % 588) / 28;
        if (s % 28) out[n++] = 0x11A7 + s % 28;
        return n;
    }
    if (cp >= 0xC0 && cp <= 0x30FF) {
        size_t lo = 0, hi = cr_utf_decomp_count;
        while (lo < hi) {
            size_t mid = lo + (hi - lo) / 2;
            if (cr_utf_decomp[mid].cp < cp) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo < cr_utf_decomp_count && cr_utf_decomp[lo].cp == cp) {
            n = decompose_into(cr_utf_decomp[lo].first, out, n);
            if (cr_utf_decomp[lo].second) n = decompose_into(cr_utf_decomp[lo].second, out, n);
            return n;
        }
    }
    out[n++] = cp;
    return n;
}

size_t cr_unicode_decompose(uint32_t cp, uint32_t out[8]) {
    return decompose_into(cp, out, 0);
}

/* ---- decoding helpers ---- */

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

/* All code points of the text (ill-formed subparts as U+FFFD); *boff (optional) gets count + 1 byte offsets.
   malloc'd; NULL when out of memory. */
static uint32_t *decode_all(const char *s, size_t n, size_t *count, size_t **boff) {
    uint32_t *cps = (uint32_t *)malloc((n + 1) * sizeof(uint32_t));
    size_t *offs = boff ? (size_t *)malloc((n + 1) * sizeof(size_t)) : NULL;
    if (!cps || (boff && !offs)) {
        free(cps);
        free(offs);
        return NULL;
    }
    size_t i = 0, k = 0;
    while (i < n) {
        uint32_t cp;
        if (offs) offs[k] = i;
        i += cr_utf8_decode(s + i, n - i, &cp);
        cps[k++] = cp;
    }
    if (offs) {
        offs[k] = n;
        *boff = offs;
    }
    *count = k;
    return cps;
}

/* ---- case mapping ---- */

typedef struct {
    char *b;
    size_t n, cap;
    int oom;
} Buf;

static void buf_cp(Buf *o, uint32_t cp) {
    if (o->n + 4 > o->cap) {
        size_t cap = o->cap ? o->cap * 2 : 64;
        char *p = (char *)realloc(o->b, cap);
        if (!p) {
            o->oom = 1;
            return;
        }
        o->b = p;
        o->cap = cap;
    }
    o->n += encode(cp, o->b + o->n);
}

static size_t map_full(uint32_t cp, int mode, uint32_t out[3]) {
    const CRUtfSpecial *sp = special_find(cp);
    if (sp) {
        uint16_t off = mode == CR_UTF_CASE_LOWER ? sp->lower : mode == CR_UTF_CASE_UPPER ? sp->upper : sp->title;
        if (off) return pool_get(off, out);
    }
    out[0] = mode == CR_UTF_CASE_LOWER ? cr_unicode_simple_lower(cp)
             : mode == CR_UTF_CASE_UPPER ? cr_unicode_simple_upper(cp) : cr_unicode_simple_title(cp);
    return 1;
}

char *cr_utf8_case_map_alloc(const char *s, size_t n, int mode, size_t *outlen) {
    size_t count;
    uint32_t *cps = decode_all(s, n, &count, NULL);
    if (!cps) return NULL;
    Buf o = {NULL, 0, 0, 0};
    /* state of the scan: was the last character which is not case ignorable a cased letter (a word goes on), and
       the same for the final sigma rule, where a start of the text after only ignorable characters also counts */
    int in_word = 0, seen = 0, last_cased = 0, skipped_at_start = 0;
    for (size_t i = 0; i < count && !o.oom; i++) {
        uint32_t cp = cps[i];
        uint32_t m[3];
        size_t mn;
        /* inside a word capitalizing lowercases; the first letter of a word gets the title mapping (map_full's
           CAPITALIZED mode) */
        int as = (mode == CR_UTF_CASE_CAPITALIZED && in_word) ? CR_UTF_CASE_LOWER : mode;
        if (cp == 0x3A3 && as == CR_UTF_CASE_LOWER) {
            int before = seen ? last_cased : skipped_at_start;
            int after = 0;
            for (size_t k = i + 1; k < count; k++) {
                if (is_ignorable(cps[k])) continue;
                after = is_cased(cps[k]);
                break;
            }
            m[0] = before && !after ? 0x3C2 : 0x3C3;
            mn = 1;
        } else {
            mn = map_full(cp, as, m);
        }
        for (size_t k = 0; k < mn; k++) buf_cp(&o, m[k]);
        if (is_ignorable(cp)) {
            if (!seen) skipped_at_start = 1;
        } else {
            seen = 1;
            last_cased = is_cased(cp);
            in_word = last_cased;
        }
    }
    free(cps);
    if (o.oom) {
        free(o.b);
        return NULL;
    }
    if (!o.b) {
        o.b = (char *)malloc(1);
        if (!o.b) return NULL;
    } else {
        char *p = (char *)realloc(o.b, o.n + 1);
        if (!p) {
            free(o.b);
            return NULL;
        }
        o.b = p;
    }
    o.b[o.n] = '\0';
    if (outlen) *outlen = o.n;
    return o.b;
}

/* ---- comparison ---- */

typedef struct {
    uint32_t *v;
    size_t n, cap;
    int oom;
} Seq;

static void seq_push(Seq *q, uint32_t c) {
    if (q->n == q->cap) {
        size_t cap = q->cap ? q->cap * 2 : 32;
        uint32_t *p = (uint32_t *)realloc(q->v, cap * sizeof(uint32_t));
        if (!p) {
            q->oom = 1;
            return;
        }
        q->v = p;
        q->cap = cap;
    }
    q->v[q->n++] = c;
}

/* The comparison keys of one character: folded (case insensitive), decomposed (not literal), marks dropped
   (diacritic insensitive). At most 24. */
static size_t key_expand(uint32_t cp, unsigned opts, uint32_t out[32]) {
    uint32_t f[3];
    size_t fn = 1;
    f[0] = cp;
    if ((opts & CR_UTF_COMPARE_CASE_INSENSITIVE) && (cp <= 0xFFFF || (opts & CR_UTF_COMPARE_FOLD_SUPPLEMENTARY))) {
        fn = cr_unicode_fold(cp, f);
    }
    size_t n = 0;
    for (size_t i = 0; i < fn; i++) {
        if (opts & CR_UTF_COMPARE_LITERAL) {
            out[n++] = f[i];
            continue;
        }
        uint32_t d[8];
        size_t dn = cr_unicode_decompose(f[i], d);
        for (size_t k = 0; k < dn; k++) {
            if ((opts & CR_UTF_COMPARE_DIACRITIC_INSENSITIVE) && (cr_unicode_class(d[k]) & CR_UTF_CLASS_MARK)) continue;
            out[n++] = d[k];
        }
    }
    return n;
}

static int build_keys(const char *s, size_t n, unsigned opts, Seq *q) {
    size_t i = 0;
    while (i < n) {
        uint32_t cp, k[32];
        i += cr_utf8_decode(s + i, n - i, &cp);
        size_t kn = key_expand(cp, opts, k);
        for (size_t j = 0; j < kn; j++) seq_push(q, k[j]);
        if (q->oom) return 0;
    }
    return 1;
}

/* UTF-16 unit order of two code points: a supplementary character (a high surrogate first) sorts before U+E000..U+FFFF */
static int cmp_cp(uint32_t a, uint32_t b, int utf16) {
    if (a == b) return 0;
    if (utf16 && (a >= 0x10000) != (b >= 0x10000)) return a >= 0x10000 ? (b >= 0xE000 ? -1 : 1) : (a >= 0xE000 ? 1 : -1);
    return a < b ? -1 : 1;
}

static int cmp_keys(const Seq *a, const Seq *b, unsigned opts) {
    size_t i = 0, j = 0;
    int utf16 = (opts & CR_UTF_COMPARE_LITERAL) != 0;
    while (i < a->n && j < b->n) {
        uint32_t x = a->v[i], y = b->v[j];
        if ((opts & CR_UTF_COMPARE_NUMERIC) && x >= '0' && x <= '9' && y >= '0' && y <= '9') {
            size_t ie = i, je = j;
            while (ie < a->n && a->v[ie] >= '0' && a->v[ie] <= '9') ie++;
            while (je < b->n && b->v[je] >= '0' && b->v[je] <= '9') je++;
            size_t is = i, js = j;
            while (is + 1 < ie && a->v[is] == '0') is++;
            while (js + 1 < je && b->v[js] == '0') js++;
            if (ie - is != je - js) return ie - is < je - js ? -1 : 1;
            for (size_t k = 0; k < ie - is; k++) {
                if (a->v[is + k] != b->v[js + k]) return a->v[is + k] < b->v[js + k] ? -1 : 1;
            }
            i = ie;
            j = je;
            continue;
        }
        int c = cmp_cp(x, y, utf16);
        if (c) return c;
        i++;
        j++;
    }
    if (i < a->n) return 1;
    if (j < b->n) return -1;
    return 0;
}

int cr_utf8_compare(const char *a, size_t an, const char *b, size_t bn, unsigned options) {
    Seq x = {NULL, 0, 0, 0}, y = {NULL, 0, 0, 0};
    int r = 0;
    if (build_keys(a, an, options, &x) && build_keys(b, bn, options, &y)) {
        r = cmp_keys(&x, &y, options);
    } else {
        /* out of memory: the bytes (code point order of well-formed text) */
        size_t m = an < bn ? an : bn;
        int c = memcmp(a, b, m);
        r = c ? (c < 0 ? -1 : 1) : (an < bn ? -1 : an > bn ? 1 : 0);
    }
    free(x.v);
    free(y.v);
    return r;
}

/* ---- collation ---- */

typedef struct {
    uint32_t p;   /* primary weight; 0: ignorable at this level (a combining mark) */
    uint32_t s;   /* secondary: the accent (rank), 0 for a base character */
    uint8_t t;    /* tertiary: 0 lowercase / caseless, 1 titlecase or compatibility variant, 2 uppercase */
    uint8_t x;    /* ß, ẞ, ſ: compared before the case, not by the case insensitive compare */
    uint8_t t2;   /* a further tertiary difference which only localizedStandardCompare: makes (ς after σ) */
    uint8_t dig;  /* an ASCII digit */
} Elem;

typedef struct {
    Elem *v;
    size_t n, cap;
    int oom;
} Elems;

static void elem_push(Elems *q, uint32_t p, uint32_t s, uint8_t t, uint8_t dig) {
    if (q->n == q->cap) {
        size_t cap = q->cap ? q->cap * 2 : 32;
        Elem *e = (Elem *)realloc(q->v, cap * sizeof(Elem));
        if (!e) {
            q->oom = 1;
            return;
        }
        q->v = e;
        q->cap = cap;
    }
    Elem *e = &q->v[q->n++];
    e->p = p;
    e->s = s;
    e->t2 = 0;
    e->x = 0;
    e->t = t;
    e->dig = dig;
}

/* Whitespace and punctuation in the order of the Unicode root collation, as macOS sorts them (probed) */
static const uint16_t kWhitespace[] = {0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20};
static const uint16_t kPunct[] = {
    '_', '-', ',', ';', ':', '!', 0xA1, '?', 0xBF, '.', 0xB7, '\'', '"', 0xAB, 0xBB, '(', ')', '[', ']', '{', '}',
    0xA7, 0xB6, '@', '*', '/', '\\', '&', '#', '%', '`', 0xB4, '^', 0xAF, 0xA8, 0xB8, 0xB0, 0xA9, 0xAE, '+', 0xB1,
    0xF7, 0xD7, '<', '=', '>', 0xAC, '|', 0xA6, '~', 0xA4, 0xA2, '$', 0xA3, 0xA5};

static const struct {
    uint16_t cp, rank;
} kMarkRanks[] = {{0x301, 10}, {0x300, 20}, {0x306, 30},  {0x302, 40},  {0x30C, 50},  {0x30A, 60}, {0x308, 70},
                  {0x30B, 80}, {0x303, 90}, {0x307, 100}, {0x327, 110}, {0x328, 120}, {0x304, 130}};
#define OVERLAY_RANK 115u

static uint32_t mark_rank(uint32_t cp) {
    for (size_t i = 0; i < sizeof(kMarkRanks) / sizeof(kMarkRanks[0]); i++) {
        if (kMarkRanks[i].cp == cp) return kMarkRanks[i].rank;
    }
    return 1000u + cp;
}

#define P_SPACE 0x100u
#define P_PUNCT 0x400u
#define P_SYMBOL 0x1000u
#define P_DIGIT 0x200000u
#define P_LATIN 0x200100u
#define P_OTHER 0x400000u

static uint32_t latin_primary(char c, int own_after) {
    return P_LATIN + (uint32_t)(c - 'a') * 0x100u + (own_after ? 0x80u : 0u);
}

/* The primary weight of a folded character which is neither a mark nor a letter handled elsewhere */
static uint32_t primary_of(uint32_t f, unsigned cls) {
    if (f >= 'a' && f <= 'z') return latin_primary((char)f, 0);
    if (f >= '0' && f <= '9') return P_DIGIT + (f - '0');
    for (size_t i = 0; i < sizeof(kWhitespace) / sizeof(kWhitespace[0]); i++) {
        if (kWhitespace[i] == f) return P_SPACE + (uint32_t)i;
    }
    for (size_t i = 0; i < sizeof(kPunct) / sizeof(kPunct[0]); i++) {
        if (kPunct[i] == f) return P_PUNCT + (uint32_t)i;
    }
    if (f < 0x20 || (f >= 0x7F && f < 0xA0)) return P_SPACE + 0x40u + f;
    if (cls & CR_UTF_CLASS_LETTER) return P_OTHER + f;
    return P_SYMBOL + f;
}

static int is_space_variant(uint32_t c) {
    return c == 0xA0 || (c >= 0x2000 && c <= 0x200A) || c == 0x202F || c == 0x205F || c == 0x3000 || c == 0x1680;
}

static void collate_char(Elems *q, uint32_t d) {
    unsigned cls = cr_unicode_class(d);
    if (cls & CR_UTF_CLASS_MARK) {
        elem_push(q, 0, mark_rank(d), 0, 0);
        return;
    }
    if (cls & CR_UTF_CLASS_FORMAT) return;
    if (is_space_variant(d)) {
        elem_push(q, P_SPACE + 5u, 0, 0, 0);
        q->v[q->n - 1].t2 = 1;
        return;
    }
    /* the case of the character itself: lowercase 0, titlecase (ǅ) 1, uppercase 2 */
    uint8_t t = 0;
    if (cr_unicode_simple_lower(d) != d) t = (cr_unicode_simple_title(d) == d && cr_unicode_simple_upper(d) != d) ? 1 : 2;
    uint32_t f[3];
    size_t fn = cr_unicode_fold(d, f);
    size_t first = q->n;
    for (size_t i = 0; i < fn; i++) {
        uint32_t c = f[i];
        unsigned ccls = fn == 1 ? cls : cr_unicode_class(c);
        switch (c) {
        case 0xAA: /* compatibility variants differ only for localizedStandardCompare: (t2) */
            elem_push(q, latin_primary('a', 0), 0, 0, 0);
            q->v[q->n - 1].t2 = 1;
            continue;
        case 0xBA:
            elem_push(q, latin_primary('o', 0), 0, 0, 0);
            q->v[q->n - 1].t2 = 1;
            continue;
        case 0xE6: /* ae */
            elem_push(q, latin_primary('a', 0), 1, t, 0);
            elem_push(q, latin_primary('e', 0), 1, t, 0);
            continue;
        case 0x153: /* oe */
            elem_push(q, latin_primary('o', 0), 1, t, 0);
            elem_push(q, latin_primary('e', 0), 1, t, 0);
            continue;
        case 0x133: /* ij */
            elem_push(q, latin_primary('i', 0), 0, t, 0);
            elem_push(q, latin_primary('j', 0), 0, t, 0);
            continue;
        case 0x1C6: /* dž lj nj */
            elem_push(q, latin_primary('d', 0), 0, t, 0);
            elem_push(q, latin_primary('z', 0), 0, t, 0);
            elem_push(q, 0, 50, 0, 0);
            continue;
        case 0x1C9:
            elem_push(q, latin_primary('l', 0), 0, t, 0);
            elem_push(q, latin_primary('j', 0), 0, t, 0);
            continue;
        case 0x1CC:
            elem_push(q, latin_primary('n', 0), 0, t, 0);
            elem_push(q, latin_primary('j', 0), 0, t, 0);
            continue;
        case 0xF8: /* the letters with a stroke: the base letter and an overlay accent */
        case 0x111:
        case 0x127:
        case 0x142:
        case 0x167:
        case 0x140: {
            char base = c == 0xF8 ? 'o' : c == 0x111 ? 'd' : c == 0x127 ? 'h' : c == 0x167 ? 't' : 'l';
            elem_push(q, latin_primary(base, 0), 0, t, 0);
            elem_push(q, 0, c == 0x140 ? OVERLAY_RANK + 1u : OVERLAY_RANK, 0, 0);
            continue;
        }
        case 0x131: /* dotless i, eth, thorn, eng, kra: letters of their own after i, d, z, n, q */
            elem_push(q, latin_primary('i', 1), 0, t, 0);
            continue;
        case 0xF0:
            elem_push(q, latin_primary('d', 1), 0, t, 0);
            continue;
        case 0xFE:
            elem_push(q, latin_primary('z', 1), 0, t, 0);
            continue;
        case 0x14B:
            elem_push(q, latin_primary('n', 1), 0, t, 0);
            continue;
        case 0x138:
            elem_push(q, latin_primary('q', 1), 0, t, 0);
            continue;
        default:
            break;
        }
        elem_push(q, primary_of(c, ccls), 0, t, c >= '0' && c <= '9');
    }
    /* ß, ẞ and the long s differ from ss and s in a tertiary weight which beats a difference of case elsewhere, but is
       ignored by the case insensitive compare; the ligatures and the digraphs (ﬁ, ĳ, ǆ) differ only for
       localizedStandardCompare: (probed) */
    int compat = (d >= 0x132 && d <= 0x133) || (d >= 0x1C4 && d <= 0x1CC) || (fn > 1 && d != 0xDF && d != 0x1E9E)
                 || d == 0x3C2 /* the final sigma comes after sigma */;
    for (size_t k = first; k < q->n; k++) {
        if (d == 0xDF || d == 0x1E9E || d == 0x17F) q->v[k].x = 1;
        if (compat) q->v[k].t2 = 1;
    }
}

static int build_elems(const char *s, size_t n, Elems *q) {
    size_t i = 0;
    while (i < n) {
        uint32_t cp, d[8];
        i += cr_utf8_decode(s + i, n - i, &cp);
        size_t dn = cr_unicode_decompose(cp, d);
        for (size_t k = 0; k < dn; k++) collate_char(q, d[k]);
        if (q->oom) return 0;
    }
    return 1;
}

static int collate_elems(const Elems *a, const Elems *b, unsigned flags) {
    size_t i = 0, j = 0;
    long zeros = 0;
    for (;;) {
        while (i < a->n && a->v[i].p == 0) i++;
        while (j < b->n && b->v[j].p == 0) j++;
        if (i >= a->n || j >= b->n) break;
        if ((flags & CR_UTF_COLLATE_NUMERIC) && a->v[i].dig && b->v[j].dig) {
            size_t ie = i, je = j;
            while (ie < a->n && a->v[ie].dig) ie++;
            while (je < b->n && b->v[je].dig) je++;
            size_t is = i, js = j;
            while (is + 1 < ie && a->v[is].p == P_DIGIT) is++;
            while (js + 1 < je && b->v[js].p == P_DIGIT) js++;
            if (ie - is != je - js) return ie - is < je - js ? -1 : 1;
            for (size_t k = 0; k < ie - is; k++) {
                if (a->v[is + k].p != b->v[js + k].p) return a->v[is + k].p < b->v[js + k].p ? -1 : 1;
            }
            if (zeros == 0) zeros = (long)(is - i) - (long)(js - j);
            i = ie;
            j = je;
            continue;
        }
        if (a->v[i].p != b->v[j].p) return a->v[i].p < b->v[j].p ? -1 : 1;
        i++;
        j++;
    }
    if (i < a->n) return 1;
    if (j < b->n) return -1;
    size_t m = a->n < b->n ? a->n : b->n;
    for (size_t k = 0; k < m; k++) {
        if (a->v[k].s != b->v[k].s) return a->v[k].s < b->v[k].s ? -1 : 1;
    }
    if (a->n != b->n) return a->n < b->n ? -1 : 1;
    if (!(flags & CR_UTF_COLLATE_CASE_INSENSITIVE)) {
        for (size_t k = 0; k < m; k++) {
            if (a->v[k].x != b->v[k].x) return a->v[k].x < b->v[k].x ? -1 : 1;
        }
        for (size_t k = 0; k < m; k++) {
            if (a->v[k].t != b->v[k].t) return a->v[k].t < b->v[k].t ? -1 : 1;
        }
    }
    if (flags & CR_UTF_COLLATE_NUMERIC) {
        for (size_t k = 0; k < m; k++) {
            if (a->v[k].t2 != b->v[k].t2) return a->v[k].t2 < b->v[k].t2 ? -1 : 1;
        }
    }
    return zeros < 0 ? -1 : zeros > 0 ? 1 : 0;
}

int cr_utf8_collate(const char *a, size_t an, const char *b, size_t bn, unsigned flags) {
    Elems x = {NULL, 0, 0, 0}, y = {NULL, 0, 0, 0};
    int r;
    if (build_elems(a, an, &x) && build_elems(b, bn, &y)) {
        r = collate_elems(&x, &y, flags);
        /* localizedStandardCompare: orders what is still equal (é and e + U+0301) by the UTF-16 units (probed) */
        if (r == 0 && (flags & CR_UTF_COLLATE_NUMERIC)) r = cr_utf8_compare(a, an, b, bn, CR_UTF_COMPARE_LITERAL);
    } else {
        size_t m = an < bn ? an : bn;
        int c = memcmp(a, b, m);
        r = c ? (c < 0 ? -1 : 1) : (an < bn ? -1 : an > bn ? 1 : 0);
    }
    free(x.v);
    free(y.v);
    return r;
}

/* ---- search ---- */

/* Do the needle keys match at the haystack character which starts at byte i; on success *end is the byte after the match */
static int match_at(const char *h, size_t hn, size_t i, const Seq *need, unsigned opts, size_t *end) {
    size_t j = i, k = 0;
    uint32_t cp;
    while (k < need->n) {
        if (j >= hn) return 0;
        uint32_t kb[32];
        size_t len = cr_utf8_decode(h + j, hn - j, &cp);
        size_t kn = key_expand(cp, opts, kb);
        if (kn == 0) {
            /* a mark which is dropped (diacritic insensitive): it cannot start a match */
            if (k == 0) return 0;
            j += len;
            continue;
        }
        for (size_t t = 0; t < kn; t++) {
            if (k >= need->n || kb[t] != need->v[k]) return 0;
            k++;
        }
        j += len;
    }
    if (!(opts & CR_UTF_COMPARE_LITERAL)) {
        uint32_t kb[32];
        while (j < hn) {
            size_t len = cr_utf8_decode(h + j, hn - j, &cp);
            if (opts & CR_UTF_COMPARE_DIACRITIC_INSENSITIVE) {
                if (key_expand(cp, opts, kb) != 0) break;
                j += len;
            } else if (cr_unicode_class(cp) & CR_UTF_CLASS_MARK) {
                return 0; /* the match would end inside a composed character sequence */
            } else {
                break;
            }
        }
    }
    *end = j;
    return 1;
}

int cr_utf8_search(const char *h, size_t hn, const char *t, size_t tn, unsigned options, size_t *byte_start,
                   size_t *byte_len) {
    Seq need = {NULL, 0, 0, 0};
    size_t *boff = NULL, start = 0, end = 0;
    int found = 0;
    if (!build_keys(t, tn, options, &need) || need.n == 0) goto done;
    if (options & CR_UTF_COMPARE_BACKWARDS) {
        /* where the characters start is known from the front only (ill-formed bytes) */
        size_t count = 0;
        uint32_t *cps = decode_all(h, hn, &count, &boff);
        if (!cps) goto done;
        free(cps);
        while (count > 0 && !found) {
            start = boff[--count];
            found = match_at(h, hn, start, &need, options, &end) && (!(options & CR_UTF_COMPARE_ANCHORED) || end == hn);
        }
    } else {
        /* reads no further than the match: the text may be long and the match near its start */
        while (start < hn && !(found = match_at(h, hn, start, &need, options, &end))) {
            if (options & CR_UTF_COMPARE_ANCHORED) break;
            start += cr_utf8_decode(h + start, hn - start, NULL);
        }
    }
    if (found) {
        *byte_start = start;
        *byte_len = end - start;
    }
done:
    free(need.v);
    free(boff);
    return found;
}
