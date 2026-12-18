/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * pdficon internals shared by pdficon.c (objects, file structure) and pdficon_content.c (interpreter).
 * Not a public header.
 */
#ifndef PDFICON_INTERNAL_H
#define PDFICON_INTERNAL_H

#include "pdficon.h"

/* Limits (every one returns PDFICON_ERR_LIMIT or stops the construct) */
#define PDF_MAX_INPUT      (32u * 1024u * 1024u)
#define PDF_MAX_OBJECTS    200000u
#define PDF_MAX_STREAM     (16u * 1024u * 1024u)   /* decoded size of one stream */
#define PDF_MAX_NEST       32                      /* array / dictionary nesting */
#define PDF_MAX_ELEMS      100000u                 /* elements of one array or dictionary */
#define PDF_MAX_ARENA      (96u * 1024u * 1024u)
#define PDF_MAX_GSTACK     64                      /* q nesting */
#define PDF_MAX_FORM_DEPTH 8
#define PDF_MAX_FORMS      512                     /* form XObjects drawn in total */
#define PDF_MAX_OPS        4000000u                /* operators executed in total */
#define PDF_MAX_PATHS      100000u
#define PDF_MAX_SEGS       500000u
#define PDF_MAX_CLIPS      100000u
#define PDF_MAX_OPERANDS   64

/* ---- zlib wrapper (pdficon_flate.c): the only place which knows zlib ---- */

/* Inflates a zlib stream. Returns 0 on success; 1 if the data was damaged or truncated (the output holds what was
   decoded until then, possibly nothing); -1 on out of memory or if maxout would be exceeded (*out is NULL). On 0 and
   1, *out is a malloc'ed buffer (free with free()) and *outn its length. */
int pdf_flate_decode(const uint8_t *in, size_t n, uint8_t **out, size_t *outn, size_t maxout);

/* ---- arena ---- */

typedef struct pdf_chunk pdf_chunk;
typedef struct {
    pdf_chunk *head, *first;
    size_t total, limit;
} pdf_arena;

void pdf_arena_init(pdf_arena *a, size_t limit);
void *pdf_arena_alloc(pdf_arena *a, size_t n);  /* NULL if over the limit or out of memory */
void pdf_arena_reset(pdf_arena *a);             /* frees everything but the first chunk, which is emptied */
void pdf_arena_free(pdf_arena *a);

/* ---- objects ---- */

typedef enum { PO_NULL = 0, PO_BOOL, PO_INT, PO_REAL, PO_NAME, PO_STRING, PO_ARRAY, PO_DICT, PO_REF, PO_KEYWORD } pobj_type;

typedef struct pobj pobj;
typedef struct pdict_entry pdict_entry;

struct pobj {
    uint8_t type;
    uint8_t has_stream;     /* a dictionary followed by stream data: soff/slen are valid */
    union {
        int64_t i;          /* PO_BOOL, PO_INT */
        double r;
        struct { const char *s; uint32_t n; } str;   /* PO_NAME, PO_KEYWORD (NUL terminated), PO_STRING (bytes) */
        struct { pobj *v; uint32_t n; } arr;
        struct { pdict_entry *e; uint32_t n; } dict;
        struct { uint32_t num, gen; } ref;
    } u;
    size_t soff, slen;
};

struct pdict_entry {
    const char *key;
    pobj val;
};

double pobj_num(const pobj *o);  /* PO_INT / PO_REAL as double, anything else 0 */
int pobj_is_num(const pobj *o);

/* ---- lexer ---- */

typedef struct {
    const uint8_t *p;
    size_t pos, len;
    pdf_arena *arena;
    int refs;               /* recognise "N G R" */
    int fatal;              /* a pdficon_status (LIMIT or NOMEM) once set */
} plex;

/* Reads one object or bare keyword. 1: *out is set; 0: end of data; -1: fatal (lex->fatal). */
int plex_next(plex *lx, pobj *out, int depth);
void plex_skip_ws(plex *lx);

/* ---- document ---- */

typedef struct {
    size_t off;
    uint32_t gen;
    uint8_t used;
} pxent;

typedef struct pdoc {
    const uint8_t *buf;
    size_t len;
    pdf_arena arena;
    pxent *xref;
    pobj **objs;            /* cache: NULL not loaded, loaded object, or the sentinel while loading */
    uint32_t nx;            /* entries of xref and objs */
    pobj trailer;
    int have_trailer;
    int scanned;            /* the xref was rebuilt by scanning */
    int depth;              /* nesting of object loads (indirect /Length) */
    int fatal;
} pdoc;

/* The object num, loaded on demand; NULL if it does not exist or is damaged */
pobj *pdoc_get(pdoc *d, uint32_t num);
/* Follows references (a bounded number of hops); NULL for a missing object and for null */
pobj *pdoc_resolve(pdoc *d, pobj *o);
/* Value of a key of a dictionary, resolved; NULL if o is no dictionary, the key is absent or null */
pobj *pdict_get(pdoc *d, const pobj *dict, const char *key);
int pobj_is_name(const pobj *o, const char *name);
/* The decoded data of a stream object, malloc'ed. *filters_ok is cleared if a filter is unknown (the raw data is
   then returned). Returns 0 on success, 1 if the data was damaged (partial output), -1 on failure (no output). */
int pdoc_stream_data(pdoc *d, const pobj *stream, uint8_t **out, size_t *n, int *filters_ok);

/* ---- interpreter (pdficon_content.c) ---- */

typedef struct {
    pobj *resources;        /* inherited resources of the page */
    pobj *contents;
    double base[6];         /* user space to page space (origin and /Rotate) */
} pdf_page;

pdficon_status pdficon_interpret(pdoc *d, const pdf_page *page, pdficon_t *icon);

#endif
