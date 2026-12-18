/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * pdficon: arena, lexer, objects, cross reference table (classic, with a fallback scan for "N G obj"), page tree and
 * the public entry points. The content stream interpreter is in pdficon_content.c.
 *
 * Every length and offset is checked against the buffer, recursion and sizes are limited (see pdficon_internal.h).
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "pdficon_internal.h"

/* ------------------------------------------------------------------------------------------------------------ */
/* arena                                                                                                          */
/* ------------------------------------------------------------------------------------------------------------ */

struct pdf_chunk {
    pdf_chunk *next;
    size_t used, cap;
    /* data follows, 16 byte aligned by the header size */
    uint8_t pad[8];
};

#define CHUNK_HDR ((sizeof(pdf_chunk) + 15) & ~(size_t)15)
#define CHUNK_MIN (32u * 1024u)

void pdf_arena_init(pdf_arena *a, size_t limit) {
    a->head = a->first = NULL;
    a->total = 0;
    a->limit = limit;
}

void *pdf_arena_alloc(pdf_arena *a, size_t n) {
    n = (n + 15) & ~(size_t)15;
    if (n == 0) {
        n = 16;
    }
    if (n > a->limit || a->total > a->limit - n) {
        return NULL;
    }
    pdf_chunk *c = a->head;
    if (!c || c->cap - c->used < n) {
        size_t cap = n > CHUNK_MIN ? n : CHUNK_MIN;
        c = malloc(CHUNK_HDR + cap);
        if (!c) {
            return NULL;
        }
        c->next = a->head;
        c->used = 0;
        c->cap = cap;
        a->head = c;
        if (!a->first) {
            a->first = c;
        }
    }
    void *p = (uint8_t *)c + CHUNK_HDR + c->used;
    c->used += n;
    a->total += n;
    memset(p, 0, n);
    return p;
}

void pdf_arena_reset(pdf_arena *a) {
    pdf_chunk *c = a->head;
    while (c) {
        pdf_chunk *next = c->next;
        if (c != a->first) {
            free(c);
        }
        c = next;
    }
    if (a->first) {
        a->first->next = NULL;
        a->first->used = 0;
    }
    a->head = a->first;
    a->total = 0;
}

void pdf_arena_free(pdf_arena *a) {
    pdf_chunk *c = a->head;
    while (c) {
        pdf_chunk *next = c->next;
        free(c);
        c = next;
    }
    a->head = a->first = NULL;
    a->total = 0;
}

/* ------------------------------------------------------------------------------------------------------------ */
/* lexer                                                                                                          */
/* ------------------------------------------------------------------------------------------------------------ */

static int is_ws(int c) {
    return c == 0 || c == 9 || c == 10 || c == 12 || c == 13 || c == 32;
}

static int is_delim(int c) {
    return c == '(' || c == ')' || c == '<' || c == '>' || c == '[' || c == ']' || c == '{' || c == '}' || c == '/' ||
           c == '%';
}

static int is_regular(int c) {
    return !is_ws(c) && !is_delim(c);
}

void plex_skip_ws(plex *lx) {
    while (lx->pos < lx->len) {
        int c = lx->p[lx->pos];
        if (is_ws(c)) {
            lx->pos++;
        } else if (c == '%') {
            while (lx->pos < lx->len && lx->p[lx->pos] != 10 && lx->p[lx->pos] != 13) {
                lx->pos++;
            }
        } else {
            break;
        }
    }
}

double pobj_num(const pobj *o) {
    if (!o) {
        return 0;
    }
    if (o->type == PO_INT) {
        return (double)o->u.i;
    }
    if (o->type == PO_REAL) {
        return o->u.r;
    }
    return 0;
}

int pobj_is_num(const pobj *o) {
    return o && (o->type == PO_INT || o->type == PO_REAL);
}

int pobj_is_name(const pobj *o, const char *name) {
    return o && o->type == PO_NAME && strcmp(o->u.str.s, name) == 0;
}

#define NUM_CLAMP 1e15

/* A number token: [+-] digits [. digits], at least one digit, nothing else */
static int parse_number(const uint8_t *s, size_t n, pobj *out) {
    size_t i = 0;
    int neg = 0, digits = 0, dot = 0;
    double v = 0, scale = 1;
    while (i < n && (s[i] == '+' || s[i] == '-')) {
        if (s[i] == '-') {
            neg = 1;
        }
        i++;
    }
    for (; i < n; i++) {
        int c = s[i];
        if (c >= '0' && c <= '9') {
            digits++;
            if (!dot) {
                if (v < NUM_CLAMP) {
                    v = v * 10 + (c - '0');
                }
            } else if (scale < 1e12) {
                scale *= 10;
                v += (c - '0') / scale;
            }
        } else if (c == '.' && !dot) {
            dot = 1;
        } else {
            return 0;
        }
    }
    if (!digits) {
        return 0;
    }
    if (v > NUM_CLAMP) {
        v = NUM_CLAMP;
    }
    if (neg) {
        v = -v;
    }
    if (dot) {
        out->type = PO_REAL;
        out->u.r = v;
    } else {
        out->type = PO_INT;
        out->u.i = (int64_t)v;
    }
    return 1;
}

static int hexval(int c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static int lex_fail(plex *lx, int status) {
    lx->fatal = status;
    return -1;
}

static int lex_name(plex *lx, pobj *out) {
    size_t start = ++lx->pos;
    while (lx->pos < lx->len && is_regular(lx->p[lx->pos])) {
        lx->pos++;
    }
    size_t n = lx->pos - start;
    char *s = pdf_arena_alloc(lx->arena, n + 1);
    if (!s) {
        return lex_fail(lx, PDFICON_ERR_NOMEM);
    }
    size_t o = 0;
    for (size_t i = 0; i < n; i++) {
        int c = lx->p[start + i];
        if (c == '#' && i + 2 < n) {
            int h1 = hexval(lx->p[start + i + 1]);
            int h2 = hexval(lx->p[start + i + 2]);
            if (h1 >= 0 && h2 >= 0) {
                s[o++] = (char)(h1 * 16 + h2);
                i += 2;
                continue;
            }
        }
        s[o++] = (char)c;
    }
    s[o] = 0;
    out->type = PO_NAME;
    out->u.str.s = s;
    out->u.str.n = (uint32_t)o;
    return 1;
}

static int lex_string(plex *lx, pobj *out) {
    size_t start = ++lx->pos, end = start;
    int depth = 1;
    while (end < lx->len) {
        int c = lx->p[end];
        if (c == '\\') {
            end += 2;
            continue;
        }
        if (c == '(') {
            depth++;
        } else if (c == ')' && --depth == 0) {
            break;
        }
        end++;
    }
    if (end > lx->len) {
        end = lx->len;
    }
    uint8_t *s = pdf_arena_alloc(lx->arena, end - start + 1);
    if (!s) {
        return lex_fail(lx, PDFICON_ERR_NOMEM);
    }
    size_t o = 0;
    for (size_t i = start; i < end; i++) {
        int c = lx->p[i];
        if (c != '\\') {
            s[o++] = (uint8_t)c;
            continue;
        }
        if (++i >= end) {
            break;
        }
        c = lx->p[i];
        switch (c) {
        case 'n': s[o++] = 10; break;
        case 'r': s[o++] = 13; break;
        case 't': s[o++] = 9; break;
        case 'b': s[o++] = 8; break;
        case 'f': s[o++] = 12; break;
        case 13:
            if (i + 1 < end && lx->p[i + 1] == 10) {
                i++;
            }
            break;
        case 10: break;
        default:
            if (c >= '0' && c <= '7') {
                int v = c - '0';
                for (int k = 0; k < 2 && i + 1 < end && lx->p[i + 1] >= '0' && lx->p[i + 1] <= '7'; k++) {
                    v = v * 8 + (lx->p[++i] - '0');
                }
                s[o++] = (uint8_t)v;
            } else {
                s[o++] = (uint8_t)c;
            }
        }
    }
    lx->pos = end < lx->len ? end + 1 : lx->len;
    out->type = PO_STRING;
    out->u.str.s = (const char *)s;
    out->u.str.n = (uint32_t)o;
    return 1;
}

static int lex_hex(plex *lx, pobj *out) {
    size_t start = ++lx->pos, end = start;
    while (end < lx->len && lx->p[end] != '>') {
        end++;
    }
    uint8_t *s = pdf_arena_alloc(lx->arena, (end - start) / 2 + 2);
    if (!s) {
        return lex_fail(lx, PDFICON_ERR_NOMEM);
    }
    size_t o = 0;
    int hi = -1;
    for (size_t i = start; i < end; i++) {
        int h = hexval(lx->p[i]);
        if (h < 0) {
            continue;
        }
        if (hi < 0) {
            hi = h;
        } else {
            s[o++] = (uint8_t)(hi * 16 + h);
            hi = -1;
        }
    }
    if (hi >= 0) {
        s[o++] = (uint8_t)(hi * 16);
    }
    lx->pos = end < lx->len ? end + 1 : lx->len;
    out->type = PO_STRING;
    out->u.str.s = (const char *)s;
    out->u.str.n = (uint32_t)o;
    return 1;
}

/* "int int R" after an integer which was just read at lx->pos */
static int try_ref(plex *lx, pobj *out) {
    size_t save = lx->pos;
    plex_skip_ws(lx);
    size_t s = lx->pos;
    while (lx->pos < lx->len && lx->p[lx->pos] >= '0' && lx->p[lx->pos] <= '9') {
        lx->pos++;
    }
    size_t digits = lx->pos - s;
    if (digits == 0 || digits > 5) {
        lx->pos = save;
        return 0;
    }
    uint32_t gen = 0;
    for (size_t i = s; i < lx->pos; i++) {
        gen = gen * 10 + (lx->p[i] - '0');
    }
    size_t after = lx->pos;
    plex_skip_ws(lx);
    if (lx->pos == after || lx->pos >= lx->len || lx->p[lx->pos] != 'R' ||
        (lx->pos + 1 < lx->len && is_regular(lx->p[lx->pos + 1]))) {
        lx->pos = save;
        return 0;
    }
    lx->pos++;
    out->type = PO_REF;
    out->u.ref.gen = gen;
    return 1;
}

/* Returns 1 an object, 0 end of data, 2 a closer (] or >>) at depth > 0 which is not consumed, -1 fatal */
int plex_next(plex *lx, pobj *out, int depth) {
    memset(out, 0, sizeof(*out));
    if (depth > PDF_MAX_NEST) {
        return lex_fail(lx, PDFICON_ERR_LIMIT);
    }
    for (;;) {
        plex_skip_ws(lx);
        if (lx->pos >= lx->len) {
            return 0;
        }
        int c = lx->p[lx->pos];
        switch (c) {
        case '/':
            return lex_name(lx, out);
        case '(':
            return lex_string(lx, out);
        case '<':
            if (lx->pos + 1 < lx->len && lx->p[lx->pos + 1] == '<') {
                lx->pos += 2;
                pdict_entry *e = NULL;
                uint32_t n = 0, cap = 0;
                for (;;) {
                    plex_skip_ws(lx);
                    if (lx->pos >= lx->len) {
                        break;
                    }
                    if (lx->p[lx->pos] == '>' && lx->pos + 1 < lx->len && lx->p[lx->pos + 1] == '>') {
                        lx->pos += 2;
                        break;
                    }
                    if (lx->p[lx->pos] == ']') {
                        lx->pos++;
                        continue;
                    }
                    pobj key;
                    int r = plex_next(lx, &key, depth + 1);
                    if (r < 0) {
                        return -1;
                    }
                    if (r == 0) {
                        break;
                    }
                    if (r == 2 || key.type != PO_NAME) {
                        if (r == 2) {
                            lx->pos++;  /* a lone '>' */
                        }
                        continue;
                    }
                    pobj val;
                    r = plex_next(lx, &val, depth + 1);
                    if (r < 0) {
                        return -1;
                    }
                    if (r == 2) {
                        memset(&val, 0, sizeof(val));
                    }
                    if (n == cap) {
                        uint32_t ncap = cap ? cap * 2 : 8;
                        if (ncap > PDF_MAX_ELEMS) {
                            return lex_fail(lx, PDFICON_ERR_LIMIT);
                        }
                        pdict_entry *ne = pdf_arena_alloc(lx->arena, (size_t)ncap * sizeof(*ne));
                        if (!ne) {
                            return lex_fail(lx, PDFICON_ERR_NOMEM);
                        }
                        if (n) {
                            memcpy(ne, e, (size_t)n * sizeof(*ne));
                        }
                        e = ne;
                        cap = ncap;
                    }
                    e[n].key = key.u.str.s;
                    e[n].val = val;
                    n++;
                    if (r == 0) {
                        break;
                    }
                }
                out->type = PO_DICT;
                out->u.dict.e = e;
                out->u.dict.n = n;
                return 1;
            }
            return lex_hex(lx, out);
        case '>':
            if (lx->pos + 1 < lx->len && lx->p[lx->pos + 1] == '>') {
                if (depth > 0) {
                    return 2;
                }
                lx->pos += 2;
            } else {
                if (depth > 0) {
                    return 2;
                }
                lx->pos++;
            }
            continue;
        case '[': {
            lx->pos++;
            pobj *v = NULL;
            uint32_t n = 0, cap = 0;
            for (;;) {
                plex_skip_ws(lx);
                if (lx->pos >= lx->len) {
                    break;
                }
                if (lx->p[lx->pos] == ']') {
                    lx->pos++;
                    break;
                }
                pobj item;
                int r = plex_next(lx, &item, depth + 1);
                if (r < 0) {
                    return -1;
                }
                if (r == 0) {
                    break;
                }
                if (r == 2) {
                    if (lx->p[lx->pos] == '>' && lx->pos + 1 < lx->len && lx->p[lx->pos + 1] == '>') {
                        break;  /* malformed: the array ends at the end of the enclosing dictionary */
                    }
                    lx->pos++;
                    continue;
                }
                if (n == cap) {
                    uint32_t ncap = cap ? cap * 2 : 8;
                    if (ncap > PDF_MAX_ELEMS) {
                        return lex_fail(lx, PDFICON_ERR_LIMIT);
                    }
                    pobj *nv = pdf_arena_alloc(lx->arena, (size_t)ncap * sizeof(*nv));
                    if (!nv) {
                        return lex_fail(lx, PDFICON_ERR_NOMEM);
                    }
                    if (n) {
                        memcpy(nv, v, (size_t)n * sizeof(*nv));
                    }
                    v = nv;
                    cap = ncap;
                }
                v[n++] = item;
            }
            out->type = PO_ARRAY;
            out->u.arr.v = v;
            out->u.arr.n = n;
            return 1;
        }
        case ']':
            if (depth > 0) {
                return 2;
            }
            lx->pos++;
            continue;
        case ')':
        case '{':
        case '}':
            lx->pos++;
            continue;
        default:
            break;
        }
        /* a regular token: number, keyword, true, false, null */
        size_t start = lx->pos;
        while (lx->pos < lx->len && is_regular(lx->p[lx->pos])) {
            lx->pos++;
        }
        size_t n = lx->pos - start;
        if (parse_number(lx->p + start, n, out)) {
            if (lx->refs && out->type == PO_INT && out->u.i >= 0 && out->u.i < 0x7fffffff && n <= 10) {
                pobj ref;
                memset(&ref, 0, sizeof(ref));
                uint32_t num = (uint32_t)out->u.i;
                if (try_ref(lx, &ref)) {
                    ref.u.ref.num = num;
                    *out = ref;
                }
            }
            return 1;
        }
        if (n == 4 && memcmp(lx->p + start, "true", 4) == 0) {
            out->type = PO_BOOL;
            out->u.i = 1;
            return 1;
        }
        if (n == 5 && memcmp(lx->p + start, "false", 5) == 0) {
            out->type = PO_BOOL;
            out->u.i = 0;
            return 1;
        }
        if (n == 4 && memcmp(lx->p + start, "null", 4) == 0) {
            out->type = PO_NULL;
            return 1;
        }
        char *s = pdf_arena_alloc(lx->arena, n + 1);
        if (!s) {
            return lex_fail(lx, PDFICON_ERR_NOMEM);
        }
        memcpy(s, lx->p + start, n);
        out->type = PO_KEYWORD;
        out->u.str.s = s;
        out->u.str.n = (uint32_t)n;
        return 1;
    }
}

/* ------------------------------------------------------------------------------------------------------------ */
/* document                                                                                                       */
/* ------------------------------------------------------------------------------------------------------------ */

static pobj g_loading;  /* sentinels, never written */
static pobj g_missing;

static int xref_ensure(pdoc *d, uint32_t n) {
    if (n <= d->nx) {
        return 1;
    }
    if (n > PDF_MAX_OBJECTS) {
        return 0;
    }
    pxent *nx = realloc(d->xref, (size_t)n * sizeof(*nx));
    if (!nx) {
        return 0;
    }
    d->xref = nx;
    pobj **no = realloc(d->objs, (size_t)n * sizeof(*no));
    if (!no) {
        return 0;
    }
    d->objs = no;
    memset(d->xref + d->nx, 0, (size_t)(n - d->nx) * sizeof(*nx));
    memset(d->objs + d->nx, 0, (size_t)(n - d->nx) * sizeof(*no));
    d->nx = n;
    return 1;
}

static void pdoc_free(pdoc *d) {
    pdf_arena_free(&d->arena);
    free(d->xref);
    free(d->objs);
    d->xref = NULL;
    d->objs = NULL;
}

static plex lex_at(pdoc *d, size_t pos, int refs) {
    plex lx;
    lx.p = d->buf;
    lx.pos = pos;
    lx.len = d->len;
    lx.arena = &d->arena;
    lx.refs = refs;
    lx.fatal = 0;
    return lx;
}

static int match_word(const pdoc *d, size_t pos, const char *w) {
    size_t n = strlen(w);
    return pos <= d->len && d->len - pos >= n && memcmp(d->buf + pos, w, n) == 0;
}

static void pdoc_scan(pdoc *d);

static size_t find_endstream(const pdoc *d, size_t from) {
    for (size_t i = from; i + 9 <= d->len; i++) {
        if (d->buf[i] == 'e' && memcmp(d->buf + i, "endstream", 9) == 0) {
            return i;
        }
    }
    return d->len;
}

static pobj *load_object(pdoc *d, uint32_t num) {
    pxent *xe = &d->xref[num];
    plex lx = lex_at(d, xe->off, 1);
    lx.refs = 0;
    pobj a, b, c;
    if (xe->off >= d->len || plex_next(&lx, &a, 0) != 1 || plex_next(&lx, &b, 0) != 1 ||
        plex_next(&lx, &c, 0) != 1 || a.type != PO_INT || a.u.i != (int64_t)num || b.type != PO_INT ||
        c.type != PO_KEYWORD || strcmp(c.u.str.s, "obj") != 0) {
        if (lx.fatal) {
            d->fatal = lx.fatal;
        }
        return NULL;
    }
    lx.refs = 1;
    pobj v;
    int r = plex_next(&lx, &v, 0);
    if (r < 0) {
        d->fatal = lx.fatal;
        return NULL;
    }
    if (r == 0) {
        memset(&v, 0, sizeof(v));
    }
    pobj *o = pdf_arena_alloc(&d->arena, sizeof(*o));
    if (!o) {
        d->fatal = PDFICON_ERR_NOMEM;
        return NULL;
    }
    *o = v;
    if (v.type == PO_DICT) {
        plex_skip_ws(&lx);
        if (match_word(d, lx.pos, "stream")) {
            size_t p = lx.pos + 6;
            if (p < d->len && d->buf[p] == 13) {
                p++;
            }
            if (p < d->len && d->buf[p] == 10) {
                p++;
            }
            o->has_stream = 1;
            o->soff = p;
            size_t slen = (size_t)-1;
            if (d->depth < 4) {
                d->depth++;
                pobj *lo = pdict_get(d, o, "Length");
                d->depth--;
                if (lo && lo->type == PO_INT && lo->u.i >= 0 && (uint64_t)lo->u.i <= d->len - p) {
                    size_t e = p + (size_t)lo->u.i;
                    size_t q = e;
                    while (q < d->len && is_ws(d->buf[q])) {
                        q++;
                    }
                    if (match_word(d, q, "endstream")) {
                        slen = (size_t)lo->u.i;
                    }
                }
            }
            if (slen == (size_t)-1) {
                size_t e = find_endstream(d, p);
                if (e > p && d->buf[e - 1] == 10) {
                    e--;
                }
                if (e > p && d->buf[e - 1] == 13) {
                    e--;
                }
                slen = e - p;
            }
            o->slen = slen;
        }
    }
    return o;
}

pobj *pdoc_get(pdoc *d, uint32_t num) {
    if (num == 0 || num >= d->nx || d->fatal) {
        return NULL;
    }
    pobj *c = d->objs[num];
    if (c == &g_loading || c == &g_missing) {
        return NULL;
    }
    if (c) {
        return c;
    }
    if (!d->xref[num].used) {
        d->objs[num] = &g_missing;
        return NULL;
    }
    d->objs[num] = &g_loading;
    pobj *o = load_object(d, num);
    if (!o && !d->scanned && !d->fatal) {
        /* the table points to the wrong place: rebuild it from the file and try again */
        d->objs[num] = NULL;
        pdoc_scan(d);
        if (num < d->nx && d->xref[num].used) {
            d->objs[num] = &g_loading;
            o = load_object(d, num);
        }
    }
    if (num < d->nx) {
        d->objs[num] = o ? o : &g_missing;
    }
    return o;
}

pobj *pdoc_resolve(pdoc *d, pobj *o) {
    for (int hops = 0; o && hops < 16; hops++) {
        if (o->type == PO_REF) {
            o = pdoc_get(d, o->u.ref.num);
        } else {
            break;
        }
    }
    if (!o || o->type == PO_REF || o->type == PO_NULL) {
        return NULL;
    }
    return o;
}

pobj *pdict_get(pdoc *d, const pobj *dict, const char *key) {
    if (!dict || dict->type != PO_DICT) {
        return NULL;
    }
    for (uint32_t i = 0; i < dict->u.dict.n; i++) {
        if (strcmp(dict->u.dict.e[i].key, key) == 0) {
            return pdoc_resolve(d, &dict->u.dict.e[i].val);
        }
    }
    return NULL;
}

static int filter_is(const pobj *f, const char *a, const char *b) {
    return f && f->type == PO_NAME && (strcmp(f->u.str.s, a) == 0 || strcmp(f->u.str.s, b) == 0);
}

int pdoc_stream_data(pdoc *d, const pobj *s, uint8_t **out, size_t *n, int *filters_ok) {
    *out = NULL;
    *n = 0;
    if (filters_ok) {
        *filters_ok = 1;
    }
    if (!s || !s->has_stream || s->soff > d->len || s->slen > d->len - s->soff) {
        return -1;
    }
    pobj *filter = pdict_get(d, s, "Filter");
    if (!filter) {
        filter = pdict_get(d, s, "F");
        if (filter && filter->type != PO_NAME && filter->type != PO_ARRAY) {
            filter = NULL;
        }
    }
    uint8_t *cur = malloc(s->slen ? s->slen : 1);
    if (!cur) {
        return -1;
    }
    memcpy(cur, d->buf + s->soff, s->slen);
    size_t curn = s->slen;
    int damaged = 0;
    pobj single;
    const pobj *list = NULL;
    uint32_t nlist = 0;
    if (filter && filter->type == PO_NAME) {
        single = *filter;
        list = &single;
        nlist = 1;
    } else if (filter && filter->type == PO_ARRAY) {
        list = filter->u.arr.v;
        nlist = filter->u.arr.n;
    }
    if (nlist > 8) {
        nlist = 8;
    }
    for (uint32_t i = 0; i < nlist; i++) {
        pobj *f = pdoc_resolve(d, (pobj *)&list[i]);
        if (filter_is(f, "FlateDecode", "Fl")) {
            pobj *parms = pdict_get(d, s, "DecodeParms");
            if (parms && parms->type == PO_ARRAY && parms->u.arr.n > i) {
                parms = pdoc_resolve(d, &parms->u.arr.v[i]);
            }
            pobj *pred = parms ? pdict_get(d, parms, "Predictor") : NULL;
            if (pred && pobj_num(pred) > 1 && filters_ok) {
                *filters_ok = 0;
            }
            uint8_t *dec;
            size_t decn;
            int rc = pdf_flate_decode(cur, curn, &dec, &decn, PDF_MAX_STREAM);
            free(cur);
            if (rc < 0) {
                return -1;
            }
            cur = dec;
            curn = decn;
            if (rc > 0) {
                damaged = 1;
            }
        } else {
            if (filters_ok) {
                *filters_ok = 0;
            }
            break;
        }
    }
    *out = cur;
    *n = curn;
    return damaged;
}

/* ---- classic cross reference table ---- */

static int parse_xref_chain(pdoc *d, size_t off) {
    size_t seen[32];
    int nseen = 0;
    while (nseen < 32 && off < d->len) {
        for (int i = 0; i < nseen; i++) {
            if (seen[i] == off) {
                return d->have_trailer;
            }
        }
        seen[nseen++] = off;
        plex lx = lex_at(d, off, 0);
        pobj t;
        if (plex_next(&lx, &t, 0) != 1 || t.type != PO_KEYWORD || strcmp(t.u.str.s, "xref") != 0) {
            return d->have_trailer;
        }
        for (;;) {
            int r = plex_next(&lx, &t, 0);
            if (r != 1) {
                return d->have_trailer;
            }
            if (t.type == PO_KEYWORD && strcmp(t.u.str.s, "trailer") == 0) {
                break;
            }
            pobj cnt;
            if (t.type != PO_INT || plex_next(&lx, &cnt, 0) != 1 || cnt.type != PO_INT || t.u.i < 0 || cnt.u.i < 0 ||
                cnt.u.i > PDF_MAX_OBJECTS || t.u.i > PDF_MAX_OBJECTS) {
                return d->have_trailer;
            }
            for (int64_t i = 0; i < cnt.u.i; i++) {
                pobj eo, eg, ef;
                if (plex_next(&lx, &eo, 0) != 1 || plex_next(&lx, &eg, 0) != 1 || plex_next(&lx, &ef, 0) != 1) {
                    return d->have_trailer;
                }
                int64_t num = t.u.i + i;
                if (eo.type != PO_INT || eg.type != PO_INT || ef.type != PO_KEYWORD) {
                    return d->have_trailer;
                }
                if (ef.u.str.s[0] != 'n' || num <= 0 || num >= PDF_MAX_OBJECTS || eo.u.i < 0 ||
                    (uint64_t)eo.u.i >= d->len) {
                    continue;
                }
                if (!xref_ensure(d, (uint32_t)num + 1)) {
                    return d->have_trailer;
                }
                if (!d->xref[num].used) {
                    d->xref[num].used = 1;
                    d->xref[num].off = (size_t)eo.u.i;
                    d->xref[num].gen = (uint32_t)eg.u.i;
                }
            }
        }
        lx.refs = 1;
        pobj tr;
        if (plex_next(&lx, &tr, 0) != 1 || tr.type != PO_DICT) {
            return d->have_trailer;
        }
        if (!d->have_trailer) {
            d->trailer = tr;
            d->have_trailer = 1;
        }
        pobj *prev = NULL;
        for (uint32_t i = 0; i < tr.u.dict.n; i++) {
            if (strcmp(tr.u.dict.e[i].key, "Prev") == 0) {
                prev = &tr.u.dict.e[i].val;
            }
        }
        if (!prev || !pobj_is_num(prev) || pobj_num(prev) <= 0) {
            break;
        }
        off = (size_t)pobj_num(prev);
    }
    return d->have_trailer;
}

static int find_startxref(const pdoc *d, size_t *off) {
    size_t from = d->len > 2048 ? d->len - 2048 : 0;
    for (size_t i = d->len; i-- > from;) {
        if (d->buf[i] == 's' && match_word(d, i, "startxref")) {
            size_t p = i + 9;
            while (p < d->len && is_ws(d->buf[p])) {
                p++;
            }
            uint64_t v = 0;
            size_t digits = 0;
            while (p < d->len && d->buf[p] >= '0' && d->buf[p] <= '9' && digits < 12) {
                v = v * 10 + (d->buf[p] - '0');
                p++;
                digits++;
            }
            if (digits == 0 || v >= d->len) {
                return 0;
            }
            *off = (size_t)v;
            return 1;
        }
    }
    return 0;
}

/* Rebuilds the table by looking for "N G obj" in the whole file, and finds a trailer with /Root, or a Catalog */
static void pdoc_scan(pdoc *d) {
    d->scanned = 1;
    if (d->nx) {
        memset(d->xref, 0, (size_t)d->nx * sizeof(*d->xref));
        memset(d->objs, 0, (size_t)d->nx * sizeof(*d->objs));
    }
    d->have_trailer = 0;
    memset(&d->trailer, 0, sizeof(d->trailer));
    for (size_t i = 1; i + 3 <= d->len; i++) {
        if (d->buf[i] == 'o' && d->buf[i + 1] == 'b' && d->buf[i + 2] == 'j' && is_ws(d->buf[i - 1]) &&
            (i + 3 == d->len || !is_regular(d->buf[i + 3]))) {
            size_t j = i - 1;
            while (j > 0 && is_ws(d->buf[j])) {
                j--;
            }
            size_t ge = j + 1;
            while (j > 0 && d->buf[j] >= '0' && d->buf[j] <= '9') {
                j--;
            }
            if (!(d->buf[j] >= '0' && d->buf[j] <= '9')) {
                j++;
            }
            if (j >= ge) {
                continue;
            }
            size_t gs = j;
            if (gs == 0 || !is_ws(d->buf[gs - 1])) {
                continue;
            }
            size_t k = gs - 1;
            while (k > 0 && is_ws(d->buf[k])) {
                k--;
            }
            size_t ne = k + 1;
            while (k > 0 && d->buf[k] >= '0' && d->buf[k] <= '9') {
                k--;
            }
            if (!(d->buf[k] >= '0' && d->buf[k] <= '9')) {
                k++;
            }
            if (k >= ne || ne - k > 7 || (k > 0 && is_regular(d->buf[k - 1]))) {
                continue;
            }
            uint32_t num = 0;
            for (size_t q = k; q < ne; q++) {
                num = num * 10 + (d->buf[q] - '0');
            }
            if (num == 0 || num >= PDF_MAX_OBJECTS || !xref_ensure(d, num + 1)) {
                continue;
            }
            d->xref[num].used = 1;
            d->xref[num].off = k;
        }
    }
    for (size_t i = 0; i + 7 <= d->len; i++) {
        if (d->buf[i] == 't' && match_word(d, i, "trailer") && (i == 0 || !is_regular(d->buf[i - 1]))) {
            plex lx = lex_at(d, i + 7, 1);
            pobj tr;
            if (plex_next(&lx, &tr, 0) == 1 && tr.type == PO_DICT) {
                for (uint32_t e = 0; e < tr.u.dict.n; e++) {
                    if (strcmp(tr.u.dict.e[e].key, "Root") == 0 && tr.u.dict.e[e].val.type == PO_REF) {
                        d->trailer = tr;
                        d->have_trailer = 1;
                    }
                }
            } else if (lx.fatal) {
                d->fatal = lx.fatal;
                return;
            }
        }
    }
    if (!d->have_trailer) {
        for (uint32_t num = 1; num < d->nx && !d->fatal; num++) {
            if (!d->xref[num].used) {
                continue;
            }
            pobj *o = pdoc_get(d, num);
            if (o && o->type == PO_DICT && pobj_is_name(pdict_get(d, o, "Type"), "Catalog")) {
                pdict_entry *e = pdf_arena_alloc(&d->arena, sizeof(*e));
                if (!e) {
                    d->fatal = PDFICON_ERR_NOMEM;
                    return;
                }
                e->key = "Root";
                e->val.type = PO_REF;
                e->val.u.ref.num = num;
                d->trailer.type = PO_DICT;
                d->trailer.u.dict.e = e;
                d->trailer.u.dict.n = 1;
                d->have_trailer = 1;
            }
        }
    }
}

/* ---- page tree ---- */

typedef struct {
    pobj *res, *media, *crop, *rotate;
} inherited;

static int find_leaf(pdoc *d, pobj *node, inherited inh, int depth, int *budget, pobj **leaf, inherited *found) {
    if (!node || node->type != PO_DICT || depth > PDF_MAX_NEST || --*budget < 0 || d->fatal) {
        return 0;
    }
    pobj *p;
    if ((p = pdict_get(d, node, "Resources"))) inh.res = p;
    if ((p = pdict_get(d, node, "MediaBox"))) inh.media = p;
    if ((p = pdict_get(d, node, "CropBox"))) inh.crop = p;
    if ((p = pdict_get(d, node, "Rotate"))) inh.rotate = p;
    pobj *kids = pdict_get(d, node, "Kids");
    if (kids && kids->type == PO_ARRAY) {
        for (uint32_t i = 0; i < kids->u.arr.n; i++) {
            pobj *k = pdoc_resolve(d, &kids->u.arr.v[i]);
            if (find_leaf(d, k, inh, depth + 1, budget, leaf, found)) {
                return 1;
            }
        }
        return 0;
    }
    pobj *type = pdict_get(d, node, "Type");
    if (type && !pobj_is_name(type, "Page")) {
        return 0;
    }
    *leaf = node;
    *found = inh;
    return 1;
}

static int find_page(pdoc *d, pobj **leaf, inherited *inh) {
    pobj *root = d->have_trailer ? pdict_get(d, &d->trailer, "Root") : NULL;
    pobj *pages = root ? pdict_get(d, root, "Pages") : NULL;
    inherited none;
    memset(&none, 0, sizeof(none));
    int budget = 4096;
    return find_leaf(d, pages, none, 0, &budget, leaf, inh);
}

static int get_box(pdoc *d, pobj *arr, double b[4]) {
    if (!arr || arr->type != PO_ARRAY || arr->u.arr.n < 4) {
        return 0;
    }
    for (int i = 0; i < 4; i++) {
        pobj *n = pdoc_resolve(d, &arr->u.arr.v[i]);
        if (!pobj_is_num(n)) {
            return 0;
        }
        b[i] = pobj_num(n);
    }
    if (b[0] > b[2]) {
        double t = b[0]; b[0] = b[2]; b[2] = t;
    }
    if (b[1] > b[3]) {
        double t = b[1]; b[1] = b[3]; b[3] = t;
    }
    return b[2] - b[0] > 1e-6 && b[3] - b[1] > 1e-6;
}

/* ------------------------------------------------------------------------------------------------------------ */
/* public                                                                                                         */
/* ------------------------------------------------------------------------------------------------------------ */

const char *pdficon_status_string(pdficon_status s) {
    switch (s) {
    case PDFICON_OK: return "ok";
    case PDFICON_ERR_ARG: return "bad argument";
    case PDFICON_ERR_SYNTAX: return "not a readable PDF";
    case PDFICON_ERR_NOPAGE: return "no page or no page contents";
    case PDFICON_ERR_LIMIT: return "limit exceeded";
    case PDFICON_ERR_NOMEM: return "out of memory";
    }
    return "unknown";
}

void pdficon_free(pdficon_t *icon) {
    if (!icon) {
        return;
    }
    free(icon->paths);
    free(icon->segs);
    free(icon->clips);
    free(icon);
}

pdficon_status pdficon_parse(const uint8_t *buf, size_t len, pdficon_t **out) {
    if (!out) {
        return PDFICON_ERR_ARG;
    }
    *out = NULL;
    if (!buf) {
        return PDFICON_ERR_ARG;
    }
    if (len > PDF_MAX_INPUT) {
        return PDFICON_ERR_LIMIT;
    }
    int header = 0;
    for (size_t i = 0; i + 5 <= len && i < 1024; i++) {
        if (memcmp(buf + i, "%PDF-", 5) == 0) {
            header = 1;
            break;
        }
    }
    if (!header) {
        return PDFICON_ERR_SYNTAX;
    }

    pdficon_status st = PDFICON_ERR_SYNTAX;
    pdoc d;
    memset(&d, 0, sizeof(d));
    d.buf = buf;
    d.len = len;
    pdf_arena_init(&d.arena, PDF_MAX_ARENA);
    pdficon_t *icon = calloc(1, sizeof(*icon));
    if (!icon) {
        return PDFICON_ERR_NOMEM;
    }

    size_t xoff;
    int ok = find_startxref(&d, &xoff) && parse_xref_chain(&d, xoff);
    if (ok) {
        pobj *root = pdict_get(&d, &d.trailer, "Root");
        ok = root && root->type == PO_DICT;
    }
    if (!ok && !d.fatal) {
        pdoc_scan(&d);
    }

    pobj *page = NULL;
    inherited inh;
    memset(&inh, 0, sizeof(inh));
    int found = !d.fatal && find_page(&d, &page, &inh);
    if (!found && !d.scanned && !d.fatal) {
        pdoc_scan(&d);
        found = !d.fatal && find_page(&d, &page, &inh);
    }
    if (d.fatal) {
        st = (pdficon_status)d.fatal;
        goto done;
    }
    if (!d.nx) {
        st = PDFICON_ERR_SYNTAX;
        goto done;
    }
    if (!found) {
        st = PDFICON_ERR_NOPAGE;
        goto done;
    }

    double box[4] = {0, 0, 612, 792};
    double crop[4];
    if (!get_box(&d, inh.media, box)) {
        icon->ignored_resources++;  /* no valid /MediaBox: the default (US Letter) is used */
    }
    if (get_box(&d, inh.crop, crop)) {
        /* intersect with the media box when they overlap, else keep the crop box (a damaged media box) */
        double c[4] = { crop[0] > box[0] ? crop[0] : box[0], crop[1] > box[1] ? crop[1] : box[1],
                        crop[2] < box[2] ? crop[2] : box[2], crop[3] < box[3] ? crop[3] : box[3] };
        if (c[2] - c[0] > 1e-6 && c[3] - c[1] > 1e-6) {
            memcpy(box, c, sizeof(box));
        } else {
            memcpy(box, crop, sizeof(box));
        }
    }
    double w = box[2] - box[0], h = box[3] - box[1];
    if (!(w > 0 && h > 0) || w > 20000 || h > 20000) {
        st = PDFICON_ERR_LIMIT;
        goto done;
    }
    int rot = 0;
    if (inh.rotate && pobj_is_num(inh.rotate)) {
        double r = pobj_num(inh.rotate);
        if (r == floor(r) && fabs(r) < 1e9) {
            int ri = (((int)r % 360) + 360) % 360;
            if (ri % 90 == 0) {
                rot = ri;
            }
        }
    }
    pdf_page pg;
    memset(&pg, 0, sizeof(pg));
    pg.resources = inh.res;
    pg.contents = pdict_get(&d, page, "Contents");
    if (!pg.contents) {
        st = PDFICON_ERR_NOPAGE;
        goto done;
    }
    switch (rot) {
    case 0:   pg.base[0] = 1;  pg.base[3] = 1;  pg.base[4] = -box[0];     pg.base[5] = -box[1]; break;
    case 90:  pg.base[1] = -1; pg.base[2] = 1;  pg.base[4] = -box[1];     pg.base[5] = w + box[0]; break;
    case 180: pg.base[0] = -1; pg.base[3] = -1; pg.base[4] = w + box[0];   pg.base[5] = h + box[1]; break;
    default:  pg.base[1] = 1;  pg.base[2] = -1; pg.base[4] = h + box[1];   pg.base[5] = -box[0]; break;
    }
    icon->rotate = rot;
    icon->width = (rot == 90 || rot == 270) ? h : w;
    icon->height = (rot == 90 || rot == 270) ? w : h;

    st = pdficon_interpret(&d, &pg, icon);
    if (st == PDFICON_OK && d.fatal) {
        st = (pdficon_status)d.fatal;
    }

done:
    pdoc_free(&d);
    if (st != PDFICON_OK) {
        pdficon_free(icon);
        return st;
    }
    *out = icon;
    return PDFICON_OK;
}

/* ---- dump ---- */

static double dnum(double v) {
    return round(v * 1000.0) / 1000.0 + 0.0;
}

static void dump_segs(const pdficon_t *icon, uint32_t first, uint32_t n, FILE *f) {
    for (uint32_t i = 0; i < n; i++) {
        const pdficon_seg *s = &icon->segs[first + i];
        switch (s->type) {
        case PDFICON_SEG_MOVE: fprintf(f, "  M %.3f %.3f\n", dnum(s->x[0]), dnum(s->x[1])); break;
        case PDFICON_SEG_LINE: fprintf(f, "  L %.3f %.3f\n", dnum(s->x[0]), dnum(s->x[1])); break;
        case PDFICON_SEG_CURVE:
            fprintf(f, "  C %.3f %.3f %.3f %.3f %.3f %.3f\n", dnum(s->x[0]), dnum(s->x[1]), dnum(s->x[2]),
                    dnum(s->x[3]), dnum(s->x[4]), dnum(s->x[5]));
            break;
        default: fprintf(f, "  Z\n"); break;
        }
    }
}

void pdficon_dump(const pdficon_t *icon, FILE *f) {
    fprintf(f, "pdficon %.3f x %.3f rotate %d mono %d paths %u segs %u clips %u ignored text %u operators %u resources %u\n",
            dnum(icon->width), dnum(icon->height), icon->rotate, icon->is_monochrome_black, icon->npaths,
            icon->nsegs, icon->nclips, icon->ignored_text, icon->ignored_operators, icon->ignored_resources);
    for (uint32_t i = 0; i < icon->nclips; i++) {
        const pdficon_clip *c = &icon->clips[i];
        fprintf(f, "clip %u parent %d %s segs %u\n", i, c->parent, c->even_odd ? "eo" : "nz", c->nsegs);
        dump_segs(icon, c->first_seg, c->nsegs, f);
    }
    for (uint32_t i = 0; i < icon->npaths; i++) {
        const pdficon_path *p = &icon->paths[i];
        fprintf(f, "path %u%s%s %s clip %d", i, p->fill ? " fill" : "", p->stroke ? " stroke" : "",
                p->even_odd ? "eo" : "nz", p->clip);
        if (p->fill) {
            fprintf(f, " frgba %.3f %.3f %.3f %.3f", dnum(p->fill_rgba[0]), dnum(p->fill_rgba[1]),
                    dnum(p->fill_rgba[2]), dnum(p->fill_rgba[3]));
        }
        if (p->stroke) {
            fprintf(f, " srgba %.3f %.3f %.3f %.3f lw %.3f cap %d join %d miter %.3f", dnum(p->stroke_rgba[0]),
                    dnum(p->stroke_rgba[1]), dnum(p->stroke_rgba[2]), dnum(p->stroke_rgba[3]), dnum(p->line_width),
                    p->cap, p->join, dnum(p->miter_limit));
            if (p->ndash) {
                fprintf(f, " dash");
                for (int k = 0; k < p->ndash; k++) {
                    fprintf(f, " %.3f", dnum(p->dash[k]));
                }
                fprintf(f, " phase %.3f", dnum(p->dash_phase));
            }
        }
        fprintf(f, " segs %u\n", p->nsegs);
        dump_segs(icon, p->first_seg, p->nsegs, f);
    }
}
