/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <CoreGraphics/CoreGraphics.h>
#import <cairo.h>
#include <math.h>
#include <stdlib.h>

typedef struct {
    CGContextRef ctx;
    int depth;
    CGRect rect;
    CGImageRef mask;
} _CRCGMaskEntry;

#define CR_CG_MAX_MASKS 16
static __thread _CRCGMaskEntry g_cgMasks[CR_CG_MAX_MASKS];
static __thread int g_cgMaskCount = 0;
static __thread int g_cgStateDepth = 0;

/* The graphics state which Cairo has no place for: separate fill and stroke colours and the global alpha. It lives
   on the cairo_t (user data) and is saved and restored with it. A colour counts only after it was set. */
typedef struct {
    int hasFill, hasStroke;
    double fill[4], stroke[4];
    double alpha;
    int hairline; /* the line width is 0: one device pixel */
} _CRCGColors;

typedef struct {
    _CRCGColors cur;
    _CRCGColors *stack;
    int sp, cap;
} _CRCGData;

static const cairo_user_data_key_t g_cgDataKey;

static void _cr_cg_data_free(void *p) {
    _CRCGData *d = p;
    free(d->stack);
    free(d);
}

static _CRCGData *_cr_cg_data(CGContextRef c) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (d) return d;
    d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->cur.alpha = 1.0;
    if (cairo_set_user_data(c, &g_cgDataKey, d, _cr_cg_data_free) != CAIRO_STATUS_SUCCESS) {
        free(d);
        return NULL;
    }
    return d;
}

/* Makes the colour for fill (stroke == 0) or stroke the current source, if one was set */
static void _cr_cg_apply_color(CGContextRef c, int stroke) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (!d) return;
    if (stroke ? !d->cur.hasStroke : !d->cur.hasFill) return;
    const double *k = stroke ? d->cur.stroke : d->cur.fill;
    cairo_set_source_rgba(c, k[0], k[1], k[2], k[3] * d->cur.alpha);
}

void CGContextSaveGState(CGContextRef c) {
    if (!c) return;
    g_cgStateDepth++;
    cairo_save(c);
    _CRCGData *d = _cr_cg_data(c);
    if (d) {
        if (d->sp == d->cap) {
            int ncap = d->cap ? d->cap * 2 : 8;
            _CRCGColors *ns = realloc(d->stack, (size_t)ncap * sizeof(*ns));
            if (!ns) return;
            d->stack = ns;
            d->cap = ncap;
        }
        d->stack[d->sp++] = d->cur;
    }
}

void CGContextRestoreGState(CGContextRef c) {
    if (!c) return;
    {
        _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
        if (d && d->sp > 0) d->cur = d->stack[--d->sp];
    }
    while (g_cgMaskCount > 0 &&
           g_cgMasks[g_cgMaskCount - 1].ctx == c &&
           g_cgMasks[g_cgMaskCount - 1].depth == g_cgStateDepth) {
        _CRCGMaskEntry entry = g_cgMasks[--g_cgMaskCount];
        cairo_pattern_t *groupPat = cairo_pop_group(c);
        if (groupPat && entry.mask) {
            double imgW = (double)cairo_image_surface_get_width(entry.mask);
            double imgH = (double)cairo_image_surface_get_height(entry.mask);
            if (imgW > 0.0 && imgH > 0.0 && entry.rect.size.width > 0.0 && entry.rect.size.height > 0.0) {
                cairo_save(c);
                cairo_set_source(c, groupPat);
                cairo_translate(c, entry.rect.origin.x, entry.rect.origin.y + entry.rect.size.height);
                cairo_scale(c, entry.rect.size.width / imgW, -entry.rect.size.height / imgH);
                cairo_mask_surface(c, entry.mask, 0.0, 0.0);
                cairo_restore(c);
            }
            cairo_surface_destroy(entry.mask);
        }
        if (groupPat) {
            cairo_pattern_destroy(groupPat);
        }
    }
    cairo_restore(c);
    if (g_cgStateDepth > 0) g_cgStateDepth--;
}

void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty) {
    if (c) cairo_translate(c, tx, ty);
}

void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy) {
    if (c) cairo_scale(c, sx, sy);
}

int CGContextIsFlipped(CGContextRef c) {
    if (!c) return 0;
    cairo_matrix_t m;
    cairo_get_matrix(c, &m);
    return m.yy > 0.0;
}

void CGContextClip(CGContextRef c) {
    if (!c) return;
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
    cairo_clip(c);
}

void CGContextEOClip(CGContextRef c) {
    if (!c) return;
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_EVEN_ODD);
    cairo_clip(c);
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
}

void CGContextClipToRect(CGContextRef c, CGRect rect) {
    if (!c) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_clip(c);
}

void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask) {
    if (!c || !mask) return;
    if (g_cgMaskCount < CR_CG_MAX_MASKS) {
        cairo_push_group(c);
        _CRCGMaskEntry *e = &g_cgMasks[g_cgMaskCount++];
        e->ctx = c;
        e->depth = g_cgStateDepth;
        e->rect = rect;
        e->mask = cairo_surface_reference(mask);
    }
}

void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    if (!c) return;
    _CRCGData *d = _cr_cg_data(c);
    if (d) {
        d->cur.hasFill = 1;
        d->cur.fill[0] = red; d->cur.fill[1] = green; d->cur.fill[2] = blue; d->cur.fill[3] = alpha;
    }
    cairo_set_source_rgba(c, red, green, blue, d ? alpha * d->cur.alpha : alpha);
}

void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    if (!c) return;
    _CRCGData *d = _cr_cg_data(c);
    if (d) {
        d->cur.hasStroke = 1;
        d->cur.stroke[0] = red; d->cur.stroke[1] = green; d->cur.stroke[2] = blue; d->cur.stroke[3] = alpha;
    }
    cairo_set_source_rgba(c, red, green, blue, d ? alpha * d->cur.alpha : alpha);
}

void CGContextSetAlpha(CGContextRef c, CGFloat alpha) {
    if (!c) return;
    _CRCGData *d = _cr_cg_data(c);
    if (d) d->cur.alpha = alpha < 0.0 ? 0.0 : (alpha > 1.0 ? 1.0 : alpha);
}

/* A line of width 0 is a hairline, the thinnest line of the device (AppKit and Core Graphics): one device pixel, which
   is 1/scale points on a window at scale 2 (a line of 1 point stays 2 device pixels there, as on macOS). In user
   units of the context: the device scale of the target and the matrix are taken out. cairo draws nothing for 0. */
double _CRHairlineWidth(cairo_t *cr) {
    double sx = 1.0, sy = 1.0;
    cairo_surface_get_device_scale(cairo_get_target(cr), &sx, &sy);
    if (sx <= 0.0) sx = 1.0;
    if (sy <= 0.0) sy = 1.0;
    double ux = 1.0 / sx, uy = 0.0, vx = 0.0, vy = 1.0 / sy;
    cairo_device_to_user_distance(cr, &ux, &uy);
    cairo_device_to_user_distance(cr, &vx, &vy);
    double w = (hypot(ux, uy) + hypot(vx, vy)) / 2.0;
    return w > 0.0 ? w : 1.0;
}

/* The width of the next stroke: the width set, or a hairline when it is 0 (looked up at the stroke, the matrix may
   have changed since it was set) */
static void _cr_cg_prepare_stroke(CGContextRef c) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (d && d->cur.hairline) cairo_set_line_width(c, _CRHairlineWidth(c));
}

void CGContextSetLineWidth(CGContextRef c, CGFloat width) {
    if (!c) return;
    _CRCGData *d = _cr_cg_data(c);
    if (d) d->cur.hairline = width <= 0.0;
    cairo_set_line_width(c, width > 0.0 ? width : _CRHairlineWidth(c));
}

void CGContextSetLineCap(CGContextRef c, CGLineCap cap) {
    if (!c) return;
    cairo_set_line_cap(c, cap == kCGLineCapRound ? CAIRO_LINE_CAP_ROUND
                          : cap == kCGLineCapSquare ? CAIRO_LINE_CAP_SQUARE : CAIRO_LINE_CAP_BUTT);
}

void CGContextSetLineJoin(CGContextRef c, CGLineJoin join) {
    if (!c) return;
    cairo_set_line_join(c, join == kCGLineJoinRound ? CAIRO_LINE_JOIN_ROUND
                           : join == kCGLineJoinBevel ? CAIRO_LINE_JOIN_BEVEL : CAIRO_LINE_JOIN_MITER);
}

void CGContextSetMiterLimit(CGContextRef c, CGFloat limit) {
    if (c && limit >= 1.0) cairo_set_miter_limit(c, limit);
}

void CGContextSetLineDash(CGContextRef c, CGFloat phase, const CGFloat *lengths, size_t count) {
    if (!c) return;
    double sum = 0.0;
    int ok = lengths && count > 0 && count < 1024;
    for (size_t i = 0; ok && i < count; i++) {
        if (!(lengths[i] >= 0.0)) ok = 0;
        sum += lengths[i];
    }
    if (!ok || !(sum > 0.0)) {
        cairo_set_dash(c, NULL, 0, 0.0);
        return;
    }
    cairo_set_dash(c, lengths, (int)count, phase);
}

void CGContextFillRect(CGContextRef c, CGRect rect) {
    if (!c) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    _cr_cg_apply_color(c, 0);
    cairo_fill(c);
}

void CGContextStrokeRect(CGContextRef c, CGRect rect) {
    if (!c) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    _cr_cg_apply_color(c, 1);
    _cr_cg_prepare_stroke(c);
    cairo_stroke(c);
}

void CGContextBeginPath(CGContextRef c) {
    if (c) cairo_new_path(c);
}

void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y, CGFloat x,
                              CGFloat y) {
    if (c) cairo_curve_to(c, cp1x, cp1y, cp2x, cp2y, x, y);
}

void CGContextClosePath(CGContextRef c) {
    if (c) cairo_close_path(c);
}

void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y) {
    if (c) cairo_move_to(c, x, y);
}

void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y) {
    if (c) cairo_line_to(c, x, y);
}

void CGContextStrokePath(CGContextRef c) {
    if (!c) return;
    _cr_cg_apply_color(c, 1);
    _cr_cg_prepare_stroke(c);
    cairo_stroke(c);
}

void CGContextFillPath(CGContextRef c) {
    if (!c) return;
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
    _cr_cg_apply_color(c, 0);
    cairo_fill(c);
}

void CGContextEOFillPath(CGContextRef c) {
    if (!c) return;
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_EVEN_ODD);
    _cr_cg_apply_color(c, 0);
    cairo_fill(c);
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
}

void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode) {
    if (!c) return;
    int fill = mode != kCGPathStroke;
    int stroke = mode == kCGPathStroke || mode == kCGPathFillStroke || mode == kCGPathEOFillStroke;
    if (fill) {
        cairo_set_fill_rule(c, (mode == kCGPathEOFill || mode == kCGPathEOFillStroke) ? CAIRO_FILL_RULE_EVEN_ODD
                                                                                      : CAIRO_FILL_RULE_WINDING);
        _cr_cg_apply_color(c, 0);
        if (stroke) cairo_fill_preserve(c); else cairo_fill(c);
        cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
    }
    if (stroke) {
        _cr_cg_apply_color(c, 1);
        _cr_cg_prepare_stroke(c);
        cairo_stroke(c);
    }
}

void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image) {
    if (!c || !image) return;
    double imgW = (double)cairo_image_surface_get_width(image);
    double imgH = (double)cairo_image_surface_get_height(image);
    if (imgW <= 0.0 || imgH <= 0.0 || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;

    cairo_save(c);
    cairo_matrix_t m;
    cairo_get_matrix(c, &m);
    if (m.yy > 0.0) {
        /* A flipped context (Y down): the image is already upright when drawn top-down, as NSImage does it */
        cairo_translate(c, rect.origin.x, rect.origin.y);
        cairo_scale(c, rect.size.width / imgW, rect.size.height / imgH);
    } else {
        cairo_translate(c, rect.origin.x, rect.origin.y + rect.size.height);
        cairo_scale(c, rect.size.width / imgW, -rect.size.height / imgH);
    }
    cairo_set_source_surface(c, image, 0.0, 0.0);
    cairo_paint(c);
    cairo_restore(c);
}

CGContextRef CGBitmapContextCreateARGB32(size_t width, size_t height) {
    if (width == 0 || height == 0 || width > 32767 || height > 32767) return NULL;
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)width, (int)height);
    if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
        cairo_surface_destroy(s);
        return NULL;
    }
    cairo_t *c = cairo_create(s);
    cairo_surface_destroy(s);
    if (cairo_status(c) != CAIRO_STATUS_SUCCESS) {
        cairo_destroy(c);
        return NULL;
    }
    return c;
}

CGImageRef CGBitmapContextCreateImage(CGContextRef c) {
    if (!c) return NULL;
    cairo_surface_t *s = cairo_get_target(c);
    if (!s || cairo_surface_get_type(s) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
    cairo_surface_flush(s);
    return cairo_surface_reference(s);
}

CGContextRef CGContextRetain(CGContextRef c) {
    return c ? cairo_reference(c) : NULL;
}

void CGContextRelease(CGContextRef c) {
    if (c) cairo_destroy(c);
}

size_t CGImageGetWidth(CGImageRef image) {
    return image ? (size_t)cairo_image_surface_get_width(image) : 0;
}

size_t CGImageGetHeight(CGImageRef image) {
    return image ? (size_t)cairo_image_surface_get_height(image) : 0;
}

CGImageRef CGImageRetain(CGImageRef image) {
    return image ? cairo_surface_reference(image) : NULL;
}

void CGImageRelease(CGImageRef image) {
    if (image) cairo_surface_destroy(image);
}
