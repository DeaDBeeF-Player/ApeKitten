/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The UTF-8 / UTF-16 engine, see _CRUtf.h for the policy and the thread safety statement. */

#include "_CRUtf.h"

#include <stdlib.h>
#include <string.h>

#define CHECKPOINT_UNITS 64u

/* One character at s[0..n) (n >= 1): maximal subpart policy. Returns the bytes consumed; *valid says well-formed. */
static size_t decode(const unsigned char *s, size_t n, uint32_t *cp, int *valid) {
    unsigned b0 = s[0];
    if (b0 < 0x80) {
        *cp = b0;
        *valid = 1;
        return 1;
    }
    size_t need;
    uint32_t c;
    unsigned lo = 0x80, hi = 0xBF;
    if (b0 >= 0xC2 && b0 <= 0xDF) {
        need = 1;
        c = b0 & 0x1F;
    } else if (b0 >= 0xE0 && b0 <= 0xEF) {
        need = 2;
        c = b0 & 0x0F;
        if (b0 == 0xE0) {
            lo = 0xA0;
        } else if (b0 == 0xED) {
            hi = 0x9F;
        }
    } else if (b0 >= 0xF0 && b0 <= 0xF4) {
        need = 3;
        c = b0 & 0x07;
        if (b0 == 0xF0) {
            lo = 0x90;
        } else if (b0 == 0xF4) {
            hi = 0x8F;
        }
    } else {
        *cp = CR_UTF_REPLACEMENT;
        *valid = 0;
        return 1;
    }
    for (size_t i = 1; i <= need; i++) {
        if (i >= n) {
            *cp = CR_UTF_REPLACEMENT;
            *valid = 0;
            return i; /* cut by the end: all bytes there are the subpart (i == n) */
        }
        unsigned b = s[i];
        if (b < lo || b > hi) {
            *cp = CR_UTF_REPLACEMENT;
            *valid = 0;
            return i;
        }
        c = (c << 6) | (b & 0x3F);
        lo = 0x80;
        hi = 0xBF;
    }
    *cp = c;
    *valid = 1;
    return need + 1;
}

size_t cr_utf8_decode_ex(const char *s, size_t n, uint32_t *cp, int *valid) {
    if (n == 0) {
        return 0;
    }
    uint32_t c;
    int v;
    size_t r = decode((const unsigned char *)s, n, &c, &v);
    if (cp) {
        *cp = c;
    }
    if (valid) {
        *valid = v;
    }
    return r;
}

size_t cr_utf8_decode(const char *s, size_t n, uint32_t *cp) {
    return cr_utf8_decode_ex(s, n, cp, NULL);
}

int cr_utf8_is_ascii(const char *s, size_t n) {
    const unsigned char *p = (const unsigned char *)s;
    const size_t mask = ~(size_t)0 / 255 * 0x80;
    while (n >= sizeof(size_t)) {
        size_t w;
        memcpy(&w, p, sizeof(w));
        if (w & mask) {
            return 0;
        }
        p += sizeof(w);
        n -= sizeof(w);
    }
    while (n--) {
        if (*p++ >= 0x80) {
            return 0;
        }
    }
    return 1;
}

int cr_utf8_validate(const char *s, size_t n) {
    const unsigned char *p = (const unsigned char *)s;
    size_t i = 0;
    while (i < n) {
        if (p[i] < 0x80) {
            i++;
            continue;
        }
        uint32_t c;
        int v;
        size_t k = decode(p + i, n - i, &c, &v);
        if (!v) {
            return 0;
        }
        i += k;
    }
    return 1;
}

size_t cr_utf8_sanitize_len(const char *s, size_t n) {
    const unsigned char *p = (const unsigned char *)s;
    size_t i = 0, total = 0;
    while (i < n) {
        uint32_t c;
        int v;
        size_t k = decode(p + i, n - i, &c, &v);
        total += v ? k : 3;
        i += k;
    }
    return total;
}

size_t cr_utf8_sanitize(const char *s, size_t n, char *out, size_t cap) {
    size_t need = cr_utf8_sanitize_len(s, n);
    if (!out || cap < need) {
        return need;
    }
    const unsigned char *p = (const unsigned char *)s;
    size_t i = 0, o = 0;
    while (i < n) {
        uint32_t c;
        int v;
        size_t k = decode(p + i, n - i, &c, &v);
        if (v) {
            memcpy(out + o, s + i, k);
            o += k;
        } else {
            out[o++] = (char)0xEF;
            out[o++] = (char)0xBF;
            out[o++] = (char)0xBD;
        }
        i += k;
    }
    return o;
}

char *cr_utf8_sanitize_alloc(const char *s, size_t n, size_t *outlen) {
    size_t need = cr_utf8_sanitize_len(s, n);
    char *r = (char *)malloc(need + 1);
    if (!r) {
        return NULL;
    }
    cr_utf8_sanitize(s, n, r, need);
    r[need] = 0;
    if (outlen) {
        *outlen = need;
    }
    return r;
}

size_t cr_utf8_utf16_len(const char *s, size_t n) {
    const unsigned char *p = (const unsigned char *)s;
    size_t i = 0, units = 0;
    while (i < n) {
        uint32_t c;
        int v;
        size_t k = decode(p + i, n - i, &c, &v);
        units += (c >= 0x10000) ? 2 : 1;
        i += k;
    }
    return units;
}

size_t cr_utf8_to_utf16(const char *s, size_t n, uint16_t *out, size_t cap) {
    size_t need = cr_utf8_utf16_len(s, n);
    if (!out || cap < need) {
        return need;
    }
    const unsigned char *p = (const unsigned char *)s;
    size_t i = 0, o = 0;
    while (i < n) {
        uint32_t c;
        int v;
        i += decode(p + i, n - i, &c, &v);
        if (c >= 0x10000) {
            c -= 0x10000;
            out[o++] = (uint16_t)(0xD800 + (c >> 10));
            out[o++] = (uint16_t)(0xDC00 + (c & 0x3FF));
        } else {
            out[o++] = (uint16_t)c;
        }
    }
    return o;
}

/* Writes the encoding of cp (<= 0x10FFFF, not a surrogate) at out when out != NULL; returns its length */
static size_t encode(uint32_t cp, char *out) {
    if (cp < 0x80) {
        if (out) {
            out[0] = (char)cp;
        }
        return 1;
    }
    if (cp < 0x800) {
        if (out) {
            out[0] = (char)(0xC0 | (cp >> 6));
            out[1] = (char)(0x80 | (cp & 0x3F));
        }
        return 2;
    }
    if (cp < 0x10000) {
        if (out) {
            out[0] = (char)(0xE0 | (cp >> 12));
            out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
            out[2] = (char)(0x80 | (cp & 0x3F));
        }
        return 3;
    }
    if (out) {
        out[0] = (char)(0xF0 | (cp >> 18));
        out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[3] = (char)(0x80 | (cp & 0x3F));
    }
    return 4;
}

/* The code point at s[i] of UTF-16 and the units it takes (1 or 2); unpaired surrogates give U+FFFD */
static uint32_t next16(const uint16_t *s, size_t n, size_t i, size_t *units) {
    uint32_t u = s[i];
    *units = 1;
    if (u >= 0xD800 && u <= 0xDBFF) {
        if (i + 1 < n && s[i + 1] >= 0xDC00 && s[i + 1] <= 0xDFFF) {
            *units = 2;
            return 0x10000 + ((u - 0xD800) << 10) + (s[i + 1] - 0xDC00);
        }
        return CR_UTF_REPLACEMENT;
    }
    if (u >= 0xDC00 && u <= 0xDFFF) {
        return CR_UTF_REPLACEMENT;
    }
    return u;
}

size_t cr_utf16_to_utf8(const uint16_t *s, size_t n, char *out, size_t cap) {
    size_t need = 0;
    for (size_t i = 0, k; i < n; i += k) {
        need += encode(next16(s, n, i, &k), NULL);
    }
    if (!out || cap < need) {
        return need;
    }
    size_t o = 0;
    for (size_t i = 0, k; i < n; i += k) {
        o += encode(next16(s, n, i, &k), out + o);
    }
    return o;
}

/* ---- index ---- */

void cr_utf_cursor_reset(CRUtfCursor *cursor) {
    if (cursor) {
        cursor->utf16 = 0;
        cursor->byte = 0;
    }
}

int cr_utf_index_build(CRUtfIndex *idx, const char *s, size_t n) {
    memset(idx, 0, sizeof(*idx));
    idx->byte_len = n;
    if (cr_utf8_is_ascii(s, n)) {
        idx->utf16_len = n;
        idx->ascii = 1;
        return 1;
    }
    if (n > UINT32_MAX) {
        memset(idx, 0, sizeof(*idx));
        return 0;
    }
    size_t ulen = cr_utf8_utf16_len(s, n);
    size_t cap = ulen / CHECKPOINT_UNITS + 1;
    uint32_t *cp = (uint32_t *)malloc(cap * sizeof(uint32_t));
    uint8_t *skew = (uint8_t *)malloc(cap);
    if (!cp || !skew) {
        free(cp);
        free(skew);
        memset(idx, 0, sizeof(*idx));
        return 0;
    }
    const unsigned char *p = (const unsigned char *)s;
    size_t b = 0, u = 0, count = 0;
    while (b < n) {
        if (u >= count * CHECKPOINT_UNITS) {
            cp[count] = (uint32_t)b;
            skew[count] = (uint8_t)(u - count * CHECKPOINT_UNITS);
            count++;
        }
        uint32_t c;
        int v;
        b += decode(p + b, n - b, &c, &v);
        u += (c >= 0x10000) ? 2 : 1;
    }
    idx->utf16_len = u;
    idx->checkpoints = cp;
    idx->skew = skew;
    idx->checkpoint_count = count;
    return 1;
}

void cr_utf_index_free(CRUtfIndex *idx) {
    free(idx->checkpoints);
    free(idx->skew);
    memset(idx, 0, sizeof(*idx));
}

size_t cr_utf_index_byte_of_utf16(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t u16,
                                  int *mid_pair) {
    if (mid_pair) {
        *mid_pair = 0;
    }
    if (u16 > idx->utf16_len) {
        return SIZE_MAX;
    }
    if (u16 == idx->utf16_len) {
        return idx->byte_len;
    }
    if (idx->ascii) {
        return u16;
    }
    size_t k = u16 / CHECKPOINT_UNITS;
    if (k >= idx->checkpoint_count) {
        k = idx->checkpoint_count - 1;
    }
    size_t su = k * CHECKPOINT_UNITS + idx->skew[k];
    if (su > u16) { /* a pair straddles the checkpoint and u16 is its high half */
        k--;
        su = k * CHECKPOINT_UNITS + idx->skew[k];
    }
    size_t b = idx->checkpoints[k];
    if (cursor && cursor->utf16 <= u16 && cursor->utf16 > su && cursor->byte < n) {
        su = cursor->utf16;
        b = cursor->byte;
    }
    const unsigned char *p = (const unsigned char *)s;
    while (b < n) {
        uint32_t c;
        int v;
        size_t len = decode(p + b, n - b, &c, &v);
        size_t w = (c >= 0x10000) ? 2 : 1;
        if (u16 < su + w) {
            if (mid_pair) {
                *mid_pair = u16 > su;
            }
            if (cursor) {
                cursor->utf16 = su;
                cursor->byte = b;
            }
            return b;
        }
        su += w;
        b += len;
    }
    return SIZE_MAX; /* the index does not belong to these bytes */
}

size_t cr_utf_index_utf16_of_byte(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t byte,
                                  int *on_boundary) {
    if (on_boundary) {
        *on_boundary = 1;
    }
    if (byte >= idx->byte_len) {
        return idx->utf16_len;
    }
    if (idx->ascii) {
        return byte;
    }
    size_t lo = 0, hi = idx->checkpoint_count; /* the last checkpoint with offset <= byte */
    while (hi - lo > 1) {
        size_t mid = lo + (hi - lo) / 2;
        if (idx->checkpoints[mid] <= byte) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    size_t su = lo * CHECKPOINT_UNITS + idx->skew[lo];
    size_t b = idx->checkpoints[lo];
    if (cursor && cursor->byte <= byte && cursor->byte > b && cursor->byte < n) {
        su = cursor->utf16;
        b = cursor->byte;
    }
    const unsigned char *p = (const unsigned char *)s;
    while (b < n) {
        uint32_t c;
        int v;
        size_t len = decode(p + b, n - b, &c, &v);
        if (byte < b + len) {
            if (on_boundary) {
                *on_boundary = byte == b;
            }
            if (cursor) {
                cursor->utf16 = su;
                cursor->byte = b;
            }
            return su;
        }
        su += (c >= 0x10000) ? 2 : 1;
        b += len;
    }
    return idx->utf16_len;
}

uint16_t cr_utf_unichar_at(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t u16) {
    if (u16 >= idx->utf16_len) {
        return 0;
    }
    if (idx->ascii) {
        return (uint16_t)(unsigned char)s[u16];
    }
    int mid;
    size_t b = cr_utf_index_byte_of_utf16(idx, s, n, cursor, u16, &mid);
    if (b >= n) {
        return 0;
    }
    uint32_t c;
    int v;
    decode((const unsigned char *)s + b, n - b, &c, &v);
    if (c >= 0x10000) {
        c -= 0x10000;
        return (uint16_t)(mid ? 0xDC00 + (c & 0x3FF) : 0xD800 + (c >> 10));
    }
    return (uint16_t)c;
}

int cr_utf8_substring_utf16_bytes(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t loc,
                                  size_t len, size_t *byte_start, size_t *byte_len, int *head_cut, int *tail_cut) {
    int head = 0, tail = 0;
    size_t bs = 0, be = 0;
    if (loc > idx->utf16_len || len > idx->utf16_len - loc) {
        return 0;
    }
    int mid;
    bs = cr_utf_index_byte_of_utf16(idx, s, n, cursor, loc, &mid);
    if (mid) { /* the low half of a pair: the character is not whole in the range */
        uint32_t c;
        int v;
        bs += decode((const unsigned char *)s + bs, n - bs, &c, &v);
        head = len > 0;
    }
    if (len == 0) {
        be = bs;
    } else {
        be = cr_utf_index_byte_of_utf16(idx, s, n, cursor, loc + len, &mid);
        tail = mid; /* ends with the high half of the pair that starts at be */
    }
    if (be < bs) {
        be = bs;
    }
    if (byte_start) {
        *byte_start = bs;
    }
    if (byte_len) {
        *byte_len = be - bs;
    }
    if (head_cut) {
        *head_cut = head;
    }
    if (tail_cut) {
        *tail_cut = tail;
    }
    return 1;
}

size_t cr_utf8_substring_utf16(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t loc,
                               size_t len, char *out, size_t cap) {
    size_t bs, bl;
    int head, tail;
    if (!cr_utf8_substring_utf16_bytes(idx, s, n, cursor, loc, len, &bs, &bl, &head, &tail)) {
        return SIZE_MAX;
    }
    size_t need = cr_utf8_sanitize_len(s + bs, bl) + (head ? 3 : 0) + (tail ? 3 : 0);
    if (!out || cap < need) {
        return need;
    }
    size_t o = 0;
    if (head) {
        out[o++] = (char)0xEF;
        out[o++] = (char)0xBF;
        out[o++] = (char)0xBD;
    }
    o += cr_utf8_sanitize(s + bs, bl, out + o, need - o);
    if (tail) {
        out[o++] = (char)0xEF;
        out[o++] = (char)0xBF;
        out[o++] = (char)0xBD;
    }
    return o;
}
