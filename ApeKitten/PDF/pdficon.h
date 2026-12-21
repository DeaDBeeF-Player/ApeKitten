/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * pdficon: a small, dependency free (libc only) reader for vector PDF images (icons).
 *
 * pdficon_parse() reads the first page of a PDF from memory and returns it as a list of paths in page space: no
 * PDF concept is left (no matrices, no resources, no colour spaces). A replay layer draws the list with any 2D API.
 * The parser knows nothing about GTK, Cairo, CoreGraphics or poppler. Its only dependency is zlib, used for Flate
 * in the single function pdf_flate_decode (pdficon_flate.c), so an own inflate could replace it.
 *
 * Policy: unsupported data is ignored, not an error. Unknown operators, colour spaces, patterns, shadings, images,
 * soft masks, blend modes and unknown filters are skipped and counted in the ignored_* fields; what is understood is
 * still returned. Text is parsed but produces no geometry (no font reader): an icon which only consists of glyphs
 * is returned with zero paths and ignored_text > 0. Only a structurally broken file (no header or no usable
 * objects, no page, a limit exceeded, out of memory) is an error.
 *
 * Coordinates: page space is the PDF space with the origin at the lower left corner of the page box, y up, in points
 * (1/72 inch), after /Rotate was applied. width and height are the size of the page box (/CropBox if present and
 * valid, else /MediaBox), so every point is inside [0, width] x [0, height] for a well formed icon (nothing is clipped
 * by the parser to the page box). A replay layer maps to y down with y' = height - y.
 *
 * Paths: the CTM is already applied to all points. line_width, miter_limit and dash lengths are scaled by
 * sqrt(|det(CTM)|), the geometric mean of the scale factors, which is exact for uniform scaling; a non-uniform
 * CTM inside the PDF is approximated by this mean (the pen stays round). The replay (pdficon_cg.h) stretches the
 * pen when the whole page is drawn into a rectangle of a different aspect.
 *
 * Clips: a W or W* operator adds an entry to icon->clips: its own outline (segments in page space) and the rule,
 * with `parent` = the clip index which was active before it (-1 for none). A path (and a clip) is clipped by the
 * intersection of its clip and all the clips of its parent chain; replay walks the chain from the oldest to the
 * newest and intersects. A clip with nsegs == 0 is an empty outline: it clips everything away. The /BBox of a form
 * XObject is a clip of its own (a rectangle).
 */
#ifndef PDFICON_H
#define PDFICON_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    PDFICON_OK = 0,
    PDFICON_ERR_ARG,     /* NULL arguments */
    PDFICON_ERR_SYNTAX,  /* not a PDF, or too damaged to find the objects */
    PDFICON_ERR_NOPAGE,  /* no page, or the page has no /Contents */
    PDFICON_ERR_LIMIT,   /* a size, count or nesting limit was exceeded */
    PDFICON_ERR_NOMEM
} pdficon_status;

typedef enum {
    PDFICON_SEG_MOVE = 0,   /* x[0], x[1] */
    PDFICON_SEG_LINE,       /* x[0], x[1] */
    PDFICON_SEG_CURVE,      /* cubic: control 1 = x[0], x[1]; control 2 = x[2], x[3]; end = x[4], x[5] */
    PDFICON_SEG_CLOSE
} pdficon_seg_type;

typedef struct {
    uint8_t type;           /* pdficon_seg_type */
    double x[6];
} pdficon_seg;

enum { PDFICON_CAP_BUTT = 0, PDFICON_CAP_ROUND = 1, PDFICON_CAP_SQUARE = 2 };
enum { PDFICON_JOIN_MITER = 0, PDFICON_JOIN_ROUND = 1, PDFICON_JOIN_BEVEL = 2 };
enum { PDFICON_MAX_DASH = 8 };

typedef struct {
    uint32_t first_seg, nsegs;  /* range in icon->segs */
    uint8_t fill, stroke;       /* 1 if the path is filled / stroked; both when painted with B b B* b* */
    uint8_t even_odd;           /* fill rule: 1 even-odd (f* B* b*), 0 nonzero winding */
    float fill_rgba[4];         /* the alpha is ca of the graphics state (a path with alpha 0 is dropped) */
    float stroke_rgba[4];       /* the alpha is CA */
    double line_width;          /* in page space; 0 means the thinnest line */
    uint8_t cap, join;          /* PDFICON_CAP_*, PDFICON_JOIN_* */
    double miter_limit;
    double dash[PDFICON_MAX_DASH];
    uint8_t ndash;              /* 0: solid line. The array is cut at PDFICON_MAX_DASH entries */
    double dash_phase;
    int32_t clip;               /* index into icon->clips, or -1 */
} pdficon_path;

typedef struct {
    uint32_t first_seg, nsegs;  /* range in icon->segs; implicitly closed */
    uint8_t even_odd;
    int32_t parent;             /* the clip which was active when this one was made, or -1 */
} pdficon_clip;

typedef struct pdficon_t {
    double width, height;       /* page size in points, after /Rotate */
    int rotate;                 /* /Rotate applied: 0, 90, 180 or 270 (other values are ignored: 0) */

    pdficon_path *paths; uint32_t npaths;   /* in painting order */
    pdficon_seg *segs; uint32_t nsegs;
    pdficon_clip *clips; uint32_t nclips;

    /* 1 if every painted path is black (r, g, b < 0.5/255): the replay layer may treat the image as a template mask
       (alpha only) and tint it. Also 1 for an image without paths. */
    int is_monochrome_black;

    /* diagnostics: how many constructs were skipped */
    uint32_t ignored_text;       /* text showing operators (Tj TJ ' "): no geometry */
    uint32_t ignored_operators;  /* unknown operators, operators with missing operands, bad operands */
    uint32_t ignored_resources;  /* images, shadings, patterns, soft masks, blend modes, unsupported colour spaces,
                                    unknown filters, undecodable streams... */
} pdficon_t;

/* Parse the first page of the PDF in buf[0..len). On success *out is a new icon (free with pdficon_free); on failure
   *out is NULL. The buffer is not retained. */
pdficon_status pdficon_parse(const uint8_t *buf, size_t len, pdficon_t **out);

void pdficon_free(pdficon_t *icon);

/* A short name for a status code, for messages */
const char *pdficon_status_string(pdficon_status status);

/* Writes a deterministic text form of the icon (a header line with the counts and one block per path with its
   segments, coordinates with 3 decimals) for golden tests and debugging. */
void pdficon_dump(const pdficon_t *icon, FILE *out);

#ifdef __cplusplus
}
#endif

#endif
