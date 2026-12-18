/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * pdficon: the content stream interpreter. Runs the page contents (and form XObjects) and records the painted paths
 * into the pdficon_t, with the CTM applied. Nothing is drawn; text produces no geometry.
 *
 * Colours: DeviceGray, DeviceRGB, DeviceCMYK (r = (1 - c)(1 - k) ...), ICCBased by its /N (1, 3, 4 as the matching
 * device space, no profile is read), CalGray and CalRGB as device spaces. Every other colour space (Pattern,
 * Indexed, Lab, Separation, DeviceN, unknown): counted in ignored_resources, and the fill (or stroke) which uses it
 * is SKIPPED, not drawn in the previous colour. Shadings (sh) and pattern fills are ignored the same way. No
 * function is ever evaluated.
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "pdficon_internal.h"

enum { CS_NONE = 0, CS_GRAY, CS_RGB, CS_CMYK };

typedef struct {
    double ctm[6];
    uint8_t fcs, scs;          /* CS_* */
    uint8_t fskip, sskip;      /* the colour space is unsupported: do not paint with it */
    float frgb[3], srgb[3];
    double fa, sa;
    double lw, miter;          /* user space units: scaled by the CTM when the path is painted */
    uint8_t cap, join;
    double dash[PDFICON_MAX_DASH];
    int ndash;
    double phase;
    int32_t clip;
} gstate;

typedef struct {
    pdoc *d;
    pdficon_t *icon;
    gstate gs[PDF_MAX_GSTACK];
    int gsp;
    int extra_q;               /* q beyond the stack depth: the matching Q only decrements this */
    pdficon_seg *cur;          /* the path under construction, in page space */
    size_t ncur, capcur;
    double cx, cy, sx, sy;
    int has_cur;
    int pending_clip;          /* 0 none, 1 nonzero, 2 even-odd */
    size_t cap_paths, cap_segs, cap_clips;
    uint32_t ops;
    int forms;
    int status;
} interp;

/* ---- matrices ---- */

static void mat_mul(const double a[6], const double b[6], double r[6]) {  /* apply a first, then b */
    double t[6];
    t[0] = a[0] * b[0] + a[1] * b[2];
    t[1] = a[0] * b[1] + a[1] * b[3];
    t[2] = a[2] * b[0] + a[3] * b[2];
    t[3] = a[2] * b[1] + a[3] * b[3];
    t[4] = a[4] * b[0] + a[5] * b[2] + b[4];
    t[5] = a[4] * b[1] + a[5] * b[3] + b[5];
    memcpy(r, t, sizeof(t));
}

static void xform(const double m[6], double x, double y, double *ox, double *oy) {
    *ox = m[0] * x + m[2] * y + m[4];
    *oy = m[1] * x + m[3] * y + m[5];
}

static double ctm_scale(const double m[6]) {
    double det = fabs(m[0] * m[3] - m[1] * m[2]);
    double s = sqrt(det);
    return isfinite(s) ? s : 0;
}

/* ---- growth of the output arrays ---- */

static int grow(interp *in, void **p, size_t *cap, size_t need, size_t esz, size_t max) {
    if (need <= *cap) {
        return 1;
    }
    if (need > max) {
        in->status = PDFICON_ERR_LIMIT;
        return 0;
    }
    size_t ncap = *cap ? *cap * 2 : 64;
    while (ncap < need) {
        ncap *= 2;
    }
    if (ncap > max) {
        ncap = max;
    }
    void *np = realloc(*p, ncap * esz);
    if (!np) {
        in->status = PDFICON_ERR_NOMEM;
        return 0;
    }
    *p = np;
    *cap = ncap;
    return 1;
}

/* ---- the current path ---- */

static void path_clear(interp *in) {
    in->ncur = 0;
    in->has_cur = 0;
    in->pending_clip = 0;
}

static int cur_push(interp *in, int type, const double *pts, int npts) {
    if (!grow(in, (void **)&in->cur, &in->capcur, in->ncur + 1, sizeof(*in->cur), PDF_MAX_SEGS)) {
        return 0;
    }
    pdficon_seg *s = &in->cur[in->ncur++];
    memset(s, 0, sizeof(*s));
    s->type = (uint8_t)type;
    const double *m = in->gs[in->gsp].ctm;
    for (int i = 0; i < npts; i++) {
        xform(m, pts[2 * i], pts[2 * i + 1], &s->x[2 * i], &s->x[2 * i + 1]);
    }
    return 1;
}

static void do_move(interp *in, double x, double y) {
    if (in->ncur > 0 && in->cur[in->ncur - 1].type == PDFICON_SEG_MOVE) {
        in->ncur--;  /* a move after a move replaces it */
    }
    double p[2] = { x, y };
    if (!cur_push(in, PDFICON_SEG_MOVE, p, 1)) {
        return;
    }
    in->cx = in->sx = in->cur[in->ncur - 1].x[0];
    in->cy = in->sy = in->cur[in->ncur - 1].x[1];
    in->has_cur = 1;
}

static void do_line(interp *in, double x, double y) {
    if (!in->has_cur) {
        in->icon->ignored_operators++;
        return;
    }
    double p[2] = { x, y };
    if (cur_push(in, PDFICON_SEG_LINE, p, 1)) {
        in->cx = in->cur[in->ncur - 1].x[0];
        in->cy = in->cur[in->ncur - 1].x[1];
    }
}

static void do_curve(interp *in, const double p[6]) {
    if (!in->has_cur) {
        in->icon->ignored_operators++;
        return;
    }
    if (cur_push(in, PDFICON_SEG_CURVE, p, 3)) {
        in->cx = in->cur[in->ncur - 1].x[4];
        in->cy = in->cur[in->ncur - 1].x[5];
    }
}

static void do_close(interp *in) {
    if (!in->has_cur) {
        return;
    }
    if (in->ncur > 0 && in->cur[in->ncur - 1].type != PDFICON_SEG_CLOSE) {
        if (cur_push(in, PDFICON_SEG_CLOSE, NULL, 0)) {
            in->cx = in->sx;
            in->cy = in->sy;
        }
    }
}

static int cur_finite(const interp *in) {
    for (size_t i = 0; i < in->ncur; i++) {
        for (int k = 0; k < 6; k++) {
            if (!isfinite(in->cur[i].x[k])) {
                return 0;
            }
        }
    }
    return 1;
}

/* Copies the current path into icon->segs; sets the range */
static int store_segs(interp *in, uint32_t *first, uint32_t *n) {
    pdficon_t *ic = in->icon;
    if (!grow(in, (void **)&ic->segs, &in->cap_segs, (size_t)ic->nsegs + in->ncur, sizeof(*ic->segs), PDF_MAX_SEGS)) {
        return 0;
    }
    if (in->ncur > 0) {
        memcpy(ic->segs + ic->nsegs, in->cur, in->ncur * sizeof(*in->cur));
    }
    *first = ic->nsegs;
    *n = (uint32_t)in->ncur;
    ic->nsegs += (uint32_t)in->ncur;
    return 1;
}

static void add_clip(interp *in, int even_odd) {
    pdficon_t *ic = in->icon;
    gstate *g = &in->gs[in->gsp];
    if (!cur_finite(in)) {
        ic->ignored_operators++;
        return;
    }
    if (!grow(in, (void **)&ic->clips, &in->cap_clips, (size_t)ic->nclips + 1, sizeof(*ic->clips), PDF_MAX_CLIPS)) {
        return;
    }
    pdficon_clip *c = &ic->clips[ic->nclips];
    if (!store_segs(in, &c->first_seg, &c->nsegs)) {
        return;
    }
    c->even_odd = (uint8_t)even_odd;
    c->parent = g->clip;
    g->clip = (int32_t)ic->nclips;
    ic->nclips++;
}

static void paint(interp *in, int fill, int stroke, int even_odd, int close) {
    pdficon_t *ic = in->icon;
    gstate *g = &in->gs[in->gsp];
    if (close) {
        do_close(in);
    }
    if (in->ncur > 0 && !in->status) {
        if (fill && (g->fskip || g->fa <= 0)) {
            if (g->fskip) {
                ic->ignored_resources++;
            }
            fill = 0;
        }
        if (stroke && (g->sskip || g->sa <= 0)) {
            if (g->sskip) {
                ic->ignored_resources++;
            }
            stroke = 0;
        }
        if ((fill || stroke) && !cur_finite(in)) {
            ic->ignored_operators++;
            fill = stroke = 0;
        }
        if (fill || stroke) {
            if (grow(in, (void **)&ic->paths, &in->cap_paths, (size_t)ic->npaths + 1, sizeof(*ic->paths),
                     PDF_MAX_PATHS)) {
                pdficon_path *p = &ic->paths[ic->npaths];
                memset(p, 0, sizeof(*p));
                if (store_segs(in, &p->first_seg, &p->nsegs)) {
                    double sc = ctm_scale(g->ctm);
                    p->fill = (uint8_t)fill;
                    p->stroke = (uint8_t)stroke;
                    p->even_odd = (uint8_t)even_odd;
                    for (int k = 0; k < 3; k++) {
                        p->fill_rgba[k] = g->frgb[k];
                        p->stroke_rgba[k] = g->srgb[k];
                    }
                    p->fill_rgba[3] = (float)g->fa;
                    p->stroke_rgba[3] = (float)g->sa;
                    p->line_width = g->lw * sc;
                    p->cap = g->cap;
                    p->join = g->join;
                    p->miter_limit = g->miter;
                    p->ndash = (uint8_t)g->ndash;
                    for (int k = 0; k < g->ndash; k++) {
                        p->dash[k] = g->dash[k] * sc;
                    }
                    p->dash_phase = g->phase * sc;
                    p->clip = g->clip;
                    ic->npaths++;
                }
            }
        }
    }
    if (in->pending_clip && !in->status) {
        add_clip(in, in->pending_clip == 2);
    }
    path_clear(in);
}

/* ---- colours ---- */

static float clamp01(double v) {
    return v < 0 ? 0.0f : v > 1 ? 1.0f : (float)v;
}

static void set_colour(uint8_t kind, const double *v, float rgb[3]) {
    switch (kind) {
    case CS_GRAY:
        rgb[0] = rgb[1] = rgb[2] = clamp01(v[0]);
        break;
    case CS_RGB:
        rgb[0] = clamp01(v[0]);
        rgb[1] = clamp01(v[1]);
        rgb[2] = clamp01(v[2]);
        break;
    case CS_CMYK: {
        float k = 1 - clamp01(v[3]);
        rgb[0] = (1 - clamp01(v[0])) * k;
        rgb[1] = (1 - clamp01(v[1])) * k;
        rgb[2] = (1 - clamp01(v[2])) * k;
        break;
    }
    default:
        break;
    }
}

static int cs_components(uint8_t kind) {
    return kind == CS_GRAY ? 1 : kind == CS_RGB ? 3 : kind == CS_CMYK ? 4 : 0;
}

static pobj *res_get(interp *in, pobj *res, const char *category, const char *name) {
    pobj *cat = pdict_get(in->d, res, category);
    return pdict_get(in->d, cat, name);
}

static uint8_t cs_from_name(const char *n) {
    if (!strcmp(n, "DeviceGray") || !strcmp(n, "G") || !strcmp(n, "CalGray")) return CS_GRAY;
    if (!strcmp(n, "DeviceRGB") || !strcmp(n, "RGB") || !strcmp(n, "CalRGB")) return CS_RGB;
    if (!strcmp(n, "DeviceCMYK") || !strcmp(n, "CMYK")) return CS_CMYK;
    return CS_NONE;
}

static uint8_t cs_from_obj(interp *in, pobj *o, pobj *res, int depth) {
    if (depth > 4) {
        return CS_NONE;
    }
    o = pdoc_resolve(in->d, o);
    if (!o) {
        return CS_NONE;
    }
    if (o->type == PO_NAME) {
        uint8_t k = cs_from_name(o->u.str.s);
        if (k != CS_NONE || depth > 0) {
            return k;
        }
        pobj *r = res_get(in, res, "ColorSpace", o->u.str.s);
        return r ? cs_from_obj(in, r, res, depth + 1) : CS_NONE;
    }
    if (o->type == PO_ARRAY && o->u.arr.n >= 1) {
        pobj *f = pdoc_resolve(in->d, &o->u.arr.v[0]);
        if (!f || f->type != PO_NAME) {
            return CS_NONE;
        }
        if (!strcmp(f->u.str.s, "ICCBased") && o->u.arr.n >= 2) {
            pobj *s = pdoc_resolve(in->d, &o->u.arr.v[1]);
            pobj *n = pdict_get(in->d, s, "N");
            if (n && pobj_is_num(n)) {
                double v = pobj_num(n);
                return v == 1 ? CS_GRAY : v == 3 ? CS_RGB : v == 4 ? CS_CMYK : CS_NONE;
            }
            return CS_NONE;
        }
        return cs_from_name(f->u.str.s);  /* [/CalRGB dict] and [/DeviceRGB]; Indexed, Pattern... give CS_NONE */
    }
    return CS_NONE;
}

/* ---- operand helpers ---- */

static int take(interp *in, const pobj *st, int nst, int k, double *a) {
    if (nst < k) {
        in->icon->ignored_operators++;
        return 0;
    }
    for (int i = 0; i < k; i++) {
        const pobj *o = &st[nst - k + i];
        if (!pobj_is_num(o)) {
            in->icon->ignored_operators++;
            return 0;
        }
        a[i] = pobj_num(o);
    }
    return 1;
}

static void run_stream(interp *in, const uint8_t *data, size_t len, pobj *res, int depth);

static int push_gs(interp *in) {
    if (in->gsp + 1 >= PDF_MAX_GSTACK) {
        return 0;
    }
    in->gs[in->gsp + 1] = in->gs[in->gsp];
    in->gsp++;
    return 1;
}

static int get_numbers(pdoc *d, pobj *arr, double *v, int n) {
    if (!arr || arr->type != PO_ARRAY || arr->u.arr.n < (uint32_t)n) {
        return 0;
    }
    for (int i = 0; i < n; i++) {
        pobj *x = pdoc_resolve(d, &arr->u.arr.v[i]);
        if (!pobj_is_num(x)) {
            return 0;
        }
        v[i] = pobj_num(x);
    }
    return 1;
}

static void set_dash(interp *in, const pobj *arr, double phase) {
    gstate *g = &in->gs[in->gsp];
    g->ndash = 0;
    g->phase = 0;
    if (!arr || arr->type != PO_ARRAY || arr->u.arr.n == 0) {
        return;
    }
    double sum = 0, v[PDFICON_MAX_DASH];
    uint32_t n = arr->u.arr.n > PDFICON_MAX_DASH ? PDFICON_MAX_DASH : arr->u.arr.n;
    for (uint32_t i = 0; i < n; i++) {
        const pobj *x = &arr->u.arr.v[i];
        if (!pobj_is_num(x) || pobj_num(x) < 0) {
            return;
        }
        v[i] = pobj_num(x);
        sum += v[i];
    }
    if (sum <= 0) {
        return;
    }
    memcpy(g->dash, v, n * sizeof(double));
    g->ndash = (int)n;
    g->phase = phase;
}

static void apply_extgstate(interp *in, pobj *eg) {
    gstate *g = &in->gs[in->gsp];
    pdoc *d = in->d;
    pobj *v;
    if ((v = pdict_get(d, eg, "CA")) && pobj_is_num(v)) g->sa = pobj_num(v) < 0 ? 0 : pobj_num(v) > 1 ? 1 : pobj_num(v);
    if ((v = pdict_get(d, eg, "ca")) && pobj_is_num(v)) g->fa = pobj_num(v) < 0 ? 0 : pobj_num(v) > 1 ? 1 : pobj_num(v);
    if ((v = pdict_get(d, eg, "LW")) && pobj_is_num(v)) g->lw = fabs(pobj_num(v));
    if ((v = pdict_get(d, eg, "LC")) && pobj_is_num(v)) g->cap = (uint8_t)(pobj_num(v) >= 0 && pobj_num(v) <= 2 ? (int)pobj_num(v) : 0);
    if ((v = pdict_get(d, eg, "LJ")) && pobj_is_num(v)) g->join = (uint8_t)(pobj_num(v) >= 0 && pobj_num(v) <= 2 ? (int)pobj_num(v) : 0);
    if ((v = pdict_get(d, eg, "ML")) && pobj_is_num(v)) g->miter = pobj_num(v);
    if ((v = pdict_get(d, eg, "D")) && v->type == PO_ARRAY && v->u.arr.n >= 2) {
        pobj *a = pdoc_resolve(d, &v->u.arr.v[0]);
        set_dash(in, a, pobj_num(pdoc_resolve(d, &v->u.arr.v[1])));
    }
    if ((v = pdict_get(d, eg, "SMask")) && !pobj_is_name(v, "None")) in->icon->ignored_resources++;
    if ((v = pdict_get(d, eg, "BM")) && v->type == PO_NAME && strcmp(v->u.str.s, "Normal") != 0 &&
        strcmp(v->u.str.s, "Compatible") != 0) {
        in->icon->ignored_resources++;
    }
}

static void do_form(interp *in, pobj *xo, pobj *res, int depth) {
    pdficon_t *ic = in->icon;
    if (depth >= PDF_MAX_FORM_DEPTH || ++in->forms > PDF_MAX_FORMS) {
        ic->ignored_resources++;
        return;
    }
    int saved_gsp = in->gsp;
    if (!push_gs(in)) {
        ic->ignored_resources++;
        return;
    }
    uint8_t *data = NULL;
    size_t n = 0;
    int ok = 1;
    int rc = pdoc_stream_data(in->d, xo, &data, &n, &ok);
    if (rc < 0 || !ok) {
        free(data);
        ic->ignored_resources++;
        in->gsp = saved_gsp;
        return;
    }
    gstate *g = &in->gs[in->gsp];
    double m[6] = { 1, 0, 0, 1, 0, 0 };
    double tmp[6];
    if (get_numbers(in->d, pdict_get(in->d, xo, "Matrix"), tmp, 6)) {
        memcpy(m, tmp, sizeof(m));
    }
    mat_mul(m, g->ctm, g->ctm);
    double bb[4];
    if (get_numbers(in->d, pdict_get(in->d, xo, "BBox"), bb, 4)) {
        path_clear(in);
        double x0 = bb[0], y0 = bb[1], x1 = bb[2], y1 = bb[3];
        double p[2];
        p[0] = x0; p[1] = y0;
        do_move(in, p[0], p[1]);
        do_line(in, x1, y0);
        do_line(in, x1, y1);
        do_line(in, x0, y1);
        do_close(in);
        if (!in->status) {
            add_clip(in, 0);
        }
        path_clear(in);
    }
    pobj *fres = pdict_get(in->d, xo, "Resources");
    if (!fres) {
        fres = res;
    }
    if (!in->status) {
        run_stream(in, data, n, fres, depth + 1);
    }
    free(data);
    path_clear(in);
    in->gsp = saved_gsp;
}

static void exec_op(interp *in, const char *op, pobj *st, int nst, pobj *res, int depth, int base_sp) {
    pdficon_t *ic = in->icon;
    gstate *g = &in->gs[in->gsp];
    double a[6];
    size_t ol = strlen(op);
#define IS(s) (strcmp(op, (s)) == 0)
    if (ol == 1) {
        switch (op[0]) {
        case 'q':
            if (!push_gs(in)) {
                in->extra_q++;
            }
            return;
        case 'Q':
            if (in->extra_q > 0) {
                in->extra_q--;
            } else if (in->gsp > base_sp) {
                in->gsp--;
            }
            return;
        case 'w': if (take(in, st, nst, 1, a)) g->lw = fabs(a[0]); return;
        case 'J': if (take(in, st, nst, 1, a)) g->cap = (uint8_t)(a[0] >= 0 && a[0] <= 2 ? (int)a[0] : 0); return;
        case 'j': if (take(in, st, nst, 1, a)) g->join = (uint8_t)(a[0] >= 0 && a[0] <= 2 ? (int)a[0] : 0); return;
        case 'M': if (take(in, st, nst, 1, a)) g->miter = a[0]; return;
        case 'd':
            if (nst >= 2 && st[nst - 2].type == PO_ARRAY && pobj_is_num(&st[nst - 1])) {
                set_dash(in, &st[nst - 2], pobj_num(&st[nst - 1]));
            } else {
                ic->ignored_operators++;
            }
            return;
        case 'i': return;
        case 'm': if (take(in, st, nst, 2, a)) do_move(in, a[0], a[1]); return;
        case 'l': if (take(in, st, nst, 2, a)) do_line(in, a[0], a[1]); return;
        case 'c': if (take(in, st, nst, 6, a)) do_curve(in, a); return;
        case 'v':
            if (take(in, st, nst, 4, a)) {
                if (!in->has_cur) { ic->ignored_operators++; return; }
                /* the first control point is the current point, which is already in page space */
                double inv[6];
                double det = g->ctm[0] * g->ctm[3] - g->ctm[1] * g->ctm[2];
                if (fabs(det) < 1e-300 || !isfinite(det)) { ic->ignored_operators++; return; }
                inv[0] = g->ctm[3] / det; inv[1] = -g->ctm[1] / det; inv[2] = -g->ctm[2] / det; inv[3] = g->ctm[0] / det;
                inv[4] = (g->ctm[2] * g->ctm[5] - g->ctm[3] * g->ctm[4]) / det;
                inv[5] = (g->ctm[1] * g->ctm[4] - g->ctm[0] * g->ctm[5]) / det;
                double ux, uy;
                xform(inv, in->cx, in->cy, &ux, &uy);
                double p[6] = { ux, uy, a[0], a[1], a[2], a[3] };
                do_curve(in, p);
            }
            return;
        case 'y':
            if (take(in, st, nst, 4, a)) {
                double p[6] = { a[0], a[1], a[2], a[3], a[2], a[3] };
                do_curve(in, p);
            }
            return;
        case 'h': do_close(in); return;
        case 'f': paint(in, 1, 0, 0, 0); return;
        case 'F': paint(in, 1, 0, 0, 0); return;
        case 'S': paint(in, 0, 1, 0, 0); return;
        case 's': paint(in, 0, 1, 0, 1); return;
        case 'B': paint(in, 1, 1, 0, 0); return;
        case 'b': paint(in, 1, 1, 0, 1); return;
        case 'n': paint(in, 0, 0, 0, 0); return;
        case 'W': in->pending_clip = 1; return;
        case 'g':
            if (take(in, st, nst, 1, a)) { g->fcs = CS_GRAY; g->fskip = 0; set_colour(CS_GRAY, a, g->frgb); }
            return;
        case 'G':
            if (take(in, st, nst, 1, a)) { g->scs = CS_GRAY; g->sskip = 0; set_colour(CS_GRAY, a, g->srgb); }
            return;
        case 'k':
            if (take(in, st, nst, 4, a)) { g->fcs = CS_CMYK; g->fskip = 0; set_colour(CS_CMYK, a, g->frgb); }
            return;
        case 'K':
            if (take(in, st, nst, 4, a)) { g->scs = CS_CMYK; g->sskip = 0; set_colour(CS_CMYK, a, g->srgb); }
            return;
        case '\'':
        case '"':
            ic->ignored_text++;
            return;
        default:
            break;
        }
    } else if (ol == 2) {
        if (IS("cm")) {
            if (take(in, st, nst, 6, a)) {
                mat_mul(a, g->ctm, g->ctm);
            }
            return;
        }
        if (IS("re")) {
            if (take(in, st, nst, 4, a)) {
                do_move(in, a[0], a[1]);
                do_line(in, a[0] + a[2], a[1]);
                do_line(in, a[0] + a[2], a[1] + a[3]);
                do_line(in, a[0], a[1] + a[3]);
                do_close(in);
            }
            return;
        }
        if (IS("f*")) { paint(in, 1, 0, 1, 0); return; }
        if (IS("B*")) { paint(in, 1, 1, 1, 0); return; }
        if (IS("b*")) { paint(in, 1, 1, 1, 1); return; }
        if (IS("W*")) { in->pending_clip = 2; return; }
        if (IS("rg")) {
            if (take(in, st, nst, 3, a)) { g->fcs = CS_RGB; g->fskip = 0; set_colour(CS_RGB, a, g->frgb); }
            return;
        }
        if (IS("RG")) {
            if (take(in, st, nst, 3, a)) { g->scs = CS_RGB; g->sskip = 0; set_colour(CS_RGB, a, g->srgb); }
            return;
        }
        if (IS("cs") || IS("CS")) {
            int stroke = op[0] == 'C';
            if (nst < 1 || st[nst - 1].type != PO_NAME) {
                ic->ignored_operators++;
                return;
            }
            uint8_t k = cs_from_obj(in, &st[nst - 1], res, 0);
            if (k == CS_NONE) {
                ic->ignored_resources++;
            }
            float *rgb = stroke ? g->srgb : g->frgb;
            rgb[0] = rgb[1] = rgb[2] = 0;  /* the initial colour of every supported space is black */
            if (stroke) { g->scs = k; g->sskip = k == CS_NONE; } else { g->fcs = k; g->fskip = k == CS_NONE; }
            return;
        }
        if (IS("sc") || IS("SC")) goto setcolour;
        if (IS("gs")) {
            if (nst >= 1 && st[nst - 1].type == PO_NAME) {
                pobj *eg = res_get(in, res, "ExtGState", st[nst - 1].u.str.s);
                if (eg) {
                    apply_extgstate(in, eg);
                } else {
                    ic->ignored_resources++;
                }
            } else {
                ic->ignored_operators++;
            }
            return;
        }
        if (IS("Do")) {
            if (nst < 1 || st[nst - 1].type != PO_NAME) {
                ic->ignored_operators++;
                return;
            }
            pobj *xo = res_get(in, res, "XObject", st[nst - 1].u.str.s);
            if (!xo || !xo->has_stream) {
                ic->ignored_resources++;
                return;
            }
            if (pobj_is_name(pdict_get(in->d, xo, "Subtype"), "Form")) {
                do_form(in, xo, res, depth);
            } else {
                ic->ignored_resources++;  /* images and PostScript XObjects */
            }
            return;
        }
        if (IS("sh")) { ic->ignored_resources++; return; }
        if (IS("Tj") || IS("TJ")) { ic->ignored_text++; return; }
        if (IS("BT") || IS("ET") || IS("Tf") || IS("Tc") || IS("Tw") || IS("Tz") || IS("TL") || IS("Ts") ||
            IS("Tr") || IS("Tm") || IS("Td") || IS("TD") || IS("T*") || IS("ri") || IS("MP") || IS("DP") ||
            IS("BX") || IS("EX") || IS("d0") || IS("d1")) {
            return;  /* text state and positioning: parsed, no geometry */
        }
    } else if (ol == 3 && (IS("scn") || IS("SCN"))) {
        goto setcolour;
    } else if (ol == 3 && (IS("BMC") || IS("BDC") || IS("EMC"))) {
        return;
    } else if (ol == 3 && IS("EMC")) {
        return;
    }
    if (IS("EMC")) {
        return;
    }
    ic->ignored_operators++;
    return;

setcolour: {
        int stroke = op[0] == 'S';
        uint8_t kind = stroke ? g->scs : g->fcs;
        int skip = stroke ? g->sskip : g->fskip;
        if (skip || kind == CS_NONE) {
            return;  /* unsupported colour space: counted when it was selected */
        }
        int n = cs_components(kind);
        if (nst < n) {
            ic->ignored_operators++;
            return;
        }
        double v[4];
        for (int i = 0; i < n; i++) {
            const pobj *o = &st[nst - n + i];
            if (!pobj_is_num(o)) {
                ic->ignored_operators++;
                return;
            }
            v[i] = pobj_num(o);
        }
        set_colour(kind, v, stroke ? g->srgb : g->frgb);
    }
#undef IS
}

/* Skips an inline image: from after BI to after the EI which is followed by white space or the end */
static void skip_inline_image(plex *lx) {
    for (size_t i = lx->pos; i + 2 <= lx->len; i++) {
        if (lx->p[i] == 'E' && lx->p[i + 1] == 'I' && (i == 0 || lx->p[i - 1] == 10 || lx->p[i - 1] == 13 ||
            lx->p[i - 1] == 32 || lx->p[i - 1] == 9) && (i + 2 == lx->len || lx->p[i + 2] == 10 ||
            lx->p[i + 2] == 13 || lx->p[i + 2] == 32 || lx->p[i + 2] == 9)) {
            lx->pos = i + 2;
            return;
        }
    }
    lx->pos = lx->len;
}

static void run_stream(interp *in, const uint8_t *data, size_t len, pobj *res, int depth) {
    pdf_arena ar;
    pdf_arena_init(&ar, 16u * 1024u * 1024u);
    plex lx;
    lx.p = data;
    lx.pos = 0;
    lx.len = len;
    lx.arena = &ar;
    lx.refs = 0;
    lx.fatal = 0;
    pobj st[PDF_MAX_OPERANDS];
    int nst = 0;
    int base_sp = in->gsp;
    int saved_extra = in->extra_q;
    in->extra_q = 0;
    for (;;) {
        pobj o;
        int r = plex_next(&lx, &o, 0);
        if (r <= 0) {
            if (r < 0) {
                in->status = lx.fatal;
            }
            break;
        }
        if (o.type == PO_KEYWORD) {
            if (++in->ops > PDF_MAX_OPS) {
                in->status = PDFICON_ERR_LIMIT;
                break;
            }
            if (strcmp(o.u.str.s, "BI") == 0) {
                skip_inline_image(&lx);
                in->icon->ignored_resources++;
            } else {
                exec_op(in, o.u.str.s, st, nst, res, depth, base_sp);
            }
            nst = 0;
            pdf_arena_reset(&ar);
            if (in->status) {
                break;
            }
        } else if (nst < PDF_MAX_OPERANDS) {
            st[nst++] = o;
        } else {
            in->icon->ignored_operators++;
        }
    }
    in->gsp = base_sp;
    in->extra_q = saved_extra;
    pdf_arena_free(&ar);
}

pdficon_status pdficon_interpret(pdoc *d, const pdf_page *page, pdficon_t *icon) {
    interp *in = calloc(1, sizeof(*in));
    if (!in) {
        return PDFICON_ERR_NOMEM;
    }
    in->d = d;
    in->icon = icon;
    gstate *g = &in->gs[0];
    memcpy(g->ctm, page->base, sizeof(g->ctm));
    g->fcs = g->scs = CS_GRAY;
    g->fa = g->sa = 1;
    g->lw = 1;
    g->miter = 10;
    g->clip = -1;

    /* the contents: one stream or an array of streams, joined with a newline */
    uint8_t *all = NULL;
    size_t alln = 0;
    int streams = 0;
    pobj single = *page->contents;
    pobj *list = &single;
    uint32_t nlist = 1;
    if (page->contents->type == PO_ARRAY) {
        list = page->contents->u.arr.v;
        nlist = page->contents->u.arr.n;
    }
    for (uint32_t i = 0; i < nlist && !in->status; i++) {
        pobj *s = pdoc_resolve(d, &list[i]);
        if (!s || !s->has_stream) {
            icon->ignored_resources++;
            continue;
        }
        uint8_t *buf;
        size_t n;
        int ok = 1;
        int rc = pdoc_stream_data(d, s, &buf, &n, &ok);
        if (rc < 0) {
            if (d->fatal) {
                in->status = d->fatal;
            }
            icon->ignored_resources++;
            continue;
        }
        if (!ok) {
            free(buf);
            icon->ignored_resources++;
            continue;
        }
        if (rc > 0) {
            icon->ignored_resources++;  /* damaged data: what was decoded is used */
        }
        if (alln + n + 1 > (size_t)PDF_MAX_STREAM * 2) {
            free(buf);
            in->status = PDFICON_ERR_LIMIT;
            break;
        }
        uint8_t *na = realloc(all, alln + n + 1);
        if (!na) {
            free(buf);
            in->status = PDFICON_ERR_NOMEM;
            break;
        }
        all = na;
        memcpy(all + alln, buf, n);
        all[alln + n] = '\n';
        alln += n + 1;
        free(buf);
        streams++;
    }
    if (!in->status && !streams) {
        in->status = PDFICON_ERR_NOPAGE;
    }
    if (!in->status) {
        run_stream(in, all, alln, page->resources, 0);
    }
    free(all);
    free(in->cur);
    pdficon_status st = (pdficon_status)in->status;
    free(in);
    if (st != PDFICON_OK) {
        return st;
    }
    icon->is_monochrome_black = 1;
    for (uint32_t i = 0; i < icon->npaths; i++) {
        const pdficon_path *p = &icon->paths[i];
        for (int k = 0; k < 3; k++) {
            if ((p->fill && p->fill_rgba[k] >= 0.5f / 255.0f) || (p->stroke && p->stroke_rgba[k] >= 0.5f / 255.0f)) {
                icon->is_monochrome_black = 0;
            }
        }
    }
    return PDFICON_OK;
}
