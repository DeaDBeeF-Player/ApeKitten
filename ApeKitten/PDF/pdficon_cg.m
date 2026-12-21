/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "pdficon_cg.h"

#include <math.h>

typedef struct {
    double ox, oy, sx, sy, page_h;
    int flipped;
} Map;

static inline double map_x(const Map *m, double x) {
    return m->ox + x * m->sx;
}

static inline double map_y(const Map *m, double y) {
    return m->flipped ? m->oy + (m->page_h - y) * m->sy : m->oy + y * m->sy;
}

/* Builds the path of the segments [first, first + n) as the current path of the context */
static void add_segments(CGContextRef ctx, const pdficon_t *icon, uint32_t first, uint32_t n, const Map *m) {
    for (uint32_t i = first; i < first + n && i < icon->nsegs; i++) {
        const pdficon_seg *s = &icon->segs[i];
        switch (s->type) {
        case PDFICON_SEG_MOVE:
            CGContextMoveToPoint(ctx, map_x(m, s->x[0]), map_y(m, s->x[1]));
            break;
        case PDFICON_SEG_LINE:
            CGContextAddLineToPoint(ctx, map_x(m, s->x[0]), map_y(m, s->x[1]));
            break;
        case PDFICON_SEG_CURVE:
            CGContextAddCurveToPoint(ctx, map_x(m, s->x[0]), map_y(m, s->x[1]), map_x(m, s->x[2]),
                                     map_y(m, s->x[3]), map_x(m, s->x[4]), map_y(m, s->x[5]));
            break;
        case PDFICON_SEG_CLOSE:
            CGContextClosePath(ctx);
            break;
        }
    }
}

/* Intersects the clip of the context with the chain of clip `index` and its parents, the oldest first */
static void apply_clip_chain(CGContextRef ctx, const pdficon_t *icon, int32_t index, const Map *m) {
    int32_t chain[64];
    int depth = 0;
    /* the parents always have a smaller index, so the walk ends; the stack limit covers absurd nesting */
    for (int32_t i = index; i >= 0 && i < (int32_t)icon->nclips && depth < 64; i = icon->clips[i].parent) {
        chain[depth++] = i;
    }
    while (depth > 0) {
        const pdficon_clip *c = &icon->clips[chain[--depth]];
        CGContextBeginPath(ctx);
        add_segments(ctx, icon, c->first_seg, c->nsegs, m);
        if (c->even_odd) {
            CGContextEOClip(ctx);
        } else {
            CGContextClip(ctx);
        }
    }
}

void pdficon_cg_draw(CGContextRef ctx, const pdficon_t *icon, CGRect dest, const pdficon_cg_options *opts) {
    if (!ctx || !icon || !(icon->width > 0) || !(icon->height > 0)) return;
    if (!(dest.size.width > 0) || !(dest.size.height > 0)) return;

    Map m;
    m.ox = dest.origin.x;
    m.oy = dest.origin.y;
    m.sx = dest.size.width / icon->width;
    m.sy = dest.size.height / icon->height;
    m.page_h = icon->height;
    m.flipped = CGContextIsFlipped(ctx);
    double scale = 0.5 * (m.sx + m.sy);
    int tint = opts && opts->template_mode;

    CGContextSaveGState(ctx);
    int32_t cur_clip = -1;      /* the clip chain which is applied right now (-1: none) */
    int clip_saved = 0;         /* a state was saved for it */
    for (uint32_t pi = 0; pi < icon->npaths; pi++) {
        const pdficon_path *p = &icon->paths[pi];
        if (!(p->fill || p->stroke)) continue;
        if (p->clip != cur_clip) {
            if (clip_saved) {
                CGContextRestoreGState(ctx);
                clip_saved = 0;
            }
            cur_clip = p->clip;
            if (cur_clip >= 0) {
                CGContextSaveGState(ctx);
                clip_saved = 1;
                apply_clip_chain(ctx, icon, cur_clip, &m);
            }
        }

        if (p->fill) {
            if (tint) {
                CGContextSetRGBFillColor(ctx, opts->tint_rgba[0], opts->tint_rgba[1], opts->tint_rgba[2],
                                         opts->tint_rgba[3] * p->fill_rgba[3]);
            } else {
                CGContextSetRGBFillColor(ctx, p->fill_rgba[0], p->fill_rgba[1], p->fill_rgba[2], p->fill_rgba[3]);
            }
        }
        double pen_scale = scale;   /* the scale of line widths and dashes */
        double stretch = 1.0;       /* the y scale of the context while the path is painted */
        if (p->stroke) {
            if (tint) {
                CGContextSetRGBStrokeColor(ctx, opts->tint_rgba[0], opts->tint_rgba[1], opts->tint_rgba[2],
                                           opts->tint_rgba[3] * p->stroke_rgba[3]);
            } else {
                CGContextSetRGBStrokeColor(ctx, p->stroke_rgba[0], p->stroke_rgba[1], p->stroke_rgba[2],
                                           p->stroke_rgba[3]);
            }
            /* A stroke under a non-uniform scale: the pen is stretched with the geometry, as CoreGraphics does (an
               elliptical pen: the line is line_width * sx wide across x and line_width * sy across y). The path is
               built in a space where both scales are sx, and the context is stretched by sy / sx in y while it is
               stroked. A hairline (width 0) stays one unit wide: it has no shape to stretch. */
            double k = m.sy / m.sx;
            if (p->line_width > 0 && fabs(k - 1.0) > 1e-9) {
                pen_scale = m.sx;
                stretch = k;
            }
            double lw = p->line_width * pen_scale;
            CGContextSetLineWidth(ctx, lw > 0 ? lw : 1.0);
            CGContextSetLineCap(ctx, p->cap == PDFICON_CAP_ROUND ? kCGLineCapRound
                                     : p->cap == PDFICON_CAP_SQUARE ? kCGLineCapSquare : kCGLineCapButt);
            CGContextSetLineJoin(ctx, p->join == PDFICON_JOIN_ROUND ? kCGLineJoinRound
                                      : p->join == PDFICON_JOIN_BEVEL ? kCGLineJoinBevel : kCGLineJoinMiter);
            CGContextSetMiterLimit(ctx, p->miter_limit >= 1.0 ? p->miter_limit : 10.0);
            if (p->ndash > 0) {
                CGFloat dash[PDFICON_MAX_DASH];
                uint8_t n = p->ndash > PDFICON_MAX_DASH ? PDFICON_MAX_DASH : p->ndash;
                for (uint8_t d = 0; d < n; d++) dash[d] = p->dash[d] * pen_scale;
                CGContextSetLineDash(ctx, p->dash_phase * pen_scale, dash, n);
            } else {
                CGContextSetLineDash(ctx, 0, NULL, 0);
            }
        }

        Map pm = m;
        if (stretch != 1.0) {
            /* the state is restored after the path: the stretch and the line attributes belong to this path only */
            CGContextSaveGState(ctx);
            CGContextScaleCTM(ctx, 1, stretch);
            pm.sy = m.sx;
            pm.oy = m.oy / stretch;
        }
        CGContextBeginPath(ctx);
        add_segments(ctx, icon, p->first_seg, p->nsegs, &pm);
        CGPathDrawingMode mode;
        if (p->fill && p->stroke) {
            mode = p->even_odd ? kCGPathEOFillStroke : kCGPathFillStroke;
        } else if (p->fill) {
            mode = p->even_odd ? kCGPathEOFill : kCGPathFill;
        } else {
            mode = kCGPathStroke;
        }
        CGContextDrawPath(ctx, mode);
        if (stretch != 1.0) CGContextRestoreGState(ctx);
    }
    if (clip_saved) CGContextRestoreGState(ctx);
    CGContextRestoreGState(ctx);
}

CGImageRef pdficon_cg_render_bitmap(const pdficon_t *icon, int pixel_w, int pixel_h, int template_mode) {
    if (!icon || pixel_w < 1 || pixel_h < 1) return NULL;
    CGContextRef ctx = CGBitmapContextCreateARGB32((size_t)pixel_w, (size_t)pixel_h);
    if (!ctx) return NULL;
    pdficon_cg_options opts = { template_mode, { 0, 0, 0, 1 } };
    pdficon_cg_draw(ctx, icon, CGRectMake(0, 0, pixel_w, pixel_h), &opts);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}
