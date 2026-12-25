/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* CoreGraphics on Cairo, and the painting of _crb_drawing.h; the same for both GTK versions */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <AppKit/AppKit.h>
#import "../backend/_crb_bitmap.h"
#import "../backend/_crb_drawing.h"
#import "_cr_cg_gtk.h"
#import <cairo.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* The colour of the fills or of the strokes */
typedef struct {
    double rgba[4];
    int isPattern; /* the picture of _crb_set_pattern is in place of the colour */
    cairo_surface_t *tile; /* a reference of each state, or NULL */
    CGAffineTransform place;
} _CRCGColor;

/* The graphics state which Cairo has no place for: separate fill and stroke colours and the global alpha. It lives
   on the cairo_t (user data) and is saved and restored with it. The source of the cairo_t is not a part of it: each painting
   operation sets its own. The colours are kept as they were set: the global alpha is applied when something is painted. */
typedef struct {
    _CRCGColor fill, stroke;
    double alpha;
    double lineWidth; /* 1 at first, as in CoreGraphics (cairo has 2) */
    int hairline; /* lines are one device pixel wide instead (_crb_set_hairline) */
    int interpolation; /* CGInterpolationQuality */
    int textFlags; /* CRContextText*: what the program asked of the smoothing of text */
    int singular; /* the transform cannot be inverted (a scale of 0), see _cr_cg_transform */
    double flat[4]; /* a, b, c, d of that transform */
    int orientation; /* of _crb_set_flipped: 1 y points down, -1 up, 0 not set */
    cairo_matrix_t base; /* the transform at that time */
    cairo_pattern_t *mask; /* the product of the masks of CGContextClipToMask, for the identity matrix, or NULL */
} _CRCGState;

/* An open group of _crb_begin_group: states below sp are not restored inside of it */
typedef struct _CRCGGroup {
    struct _CRCGGroup *outer;
    int sp;
} _CRCGGroup;

typedef struct {
    _CRCGState cur;
    _CRCGState *stack;
    int sp, cap;
    _CRCGGroup *group; /* the innermost one */
    double deviceScale; /* of _cr_cg_set_device_scale, or 0 */
} _CRCGData;

static const cairo_user_data_key_t g_cgDataKey;

/* What a copy of a state holds */
static void _cr_cg_state_retain(_CRCGState *s) {
    if (s->mask) cairo_pattern_reference(s->mask);
    if (s->fill.tile) cairo_surface_reference(s->fill.tile);
    if (s->stroke.tile) cairo_surface_reference(s->stroke.tile);
}

static void _cr_cg_state_release(_CRCGState *s) {
    if (s->mask) cairo_pattern_destroy(s->mask);
    if (s->fill.tile) cairo_surface_destroy(s->fill.tile);
    if (s->stroke.tile) cairo_surface_destroy(s->stroke.tile);
}

static void _cr_cg_data_free(void *p) {
    _CRCGData *d = p;
    _cr_cg_state_release(&d->cur);
    for (int i = 0; i < d->sp; i++) _cr_cg_state_release(&d->stack[i]);
    while (d->group) {
        _CRCGGroup *outer = d->group->outer;
        free(d->group);
        d->group = outer;
    }
    free(d->stack);
    free(d);
}

static _CRCGData *_cr_cg_data(CGContextRef c) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (d) return d;
    d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->cur.fill.rgba[3] = d->cur.stroke.rgba[3] = 1.0; /* black */
    d->cur.alpha = 1.0;
    d->cur.lineWidth = 1.0;
    cairo_matrix_init_identity(&d->cur.base);
    if (cairo_set_user_data(c, &g_cgDataKey, d, _cr_cg_data_free) != CAIRO_STATUS_SUCCESS) {
        free(d);
        return NULL;
    }
    return d;
}

int _cr_cg_singular(CGContextRef c) {
    _CRCGData *d = c ? cairo_get_user_data(c, &g_cgDataKey) : NULL;
    return d && d->cur.singular;
}

int _crb_context_text_flags(CGContextRef c) {
    _CRCGData *d = c ? cairo_get_user_data(c, &g_cgDataKey) : NULL;
    return d ? d->cur.textFlags : 0;
}

static void _cr_set_text_flag(CGContextRef c, int flag, bool on) {
    _CRCGData *d = c ? _cr_cg_data(c) : NULL;
    if (!d) return;
    if (on) d->cur.textFlags |= flag;
    else d->cur.textFlags &= ~flag;
}

void CGContextSetShouldAntialias(CGContextRef c, bool value) { _cr_set_text_flag(c, CRContextTextNoAntialias, !value); }
void CGContextSetAllowsAntialiasing(CGContextRef c, bool value) {
    _cr_set_text_flag(c, CRContextTextAntialiasDisallowed, !value);
}
void CGContextSetShouldSmoothFonts(CGContextRef c, bool value) { _cr_set_text_flag(c, CRContextTextNoSmoothing, !value); }
void CGContextSetAllowsFontSmoothing(CGContextRef c, bool value) {
    _cr_set_text_flag(c, CRContextTextSmoothingDisallowed, !value);
}
/* Where glyphs are placed (whole pixels or not) is the text engine's: GDI+ and Pango have their own rules */
void CGContextSetShouldSubpixelPositionFonts(CGContextRef c, bool value) { (void)c; (void)value; }
void CGContextSetAllowsFontSubpixelPositioning(CGContextRef c, bool value) { (void)c; (void)value; }
void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef c, bool value) { (void)c; (void)value; }
void CGContextSetAllowsFontSubpixelQuantization(CGContextRef c, bool value) { (void)c; (void)value; }

CGFloat _crb_context_alpha(CGContextRef c) {
    _CRCGData *d = c ? cairo_get_user_data(c, &g_cgDataKey) : NULL;
    return d ? d->cur.alpha : 1.0;
}

/* Multiplies the global alpha into a solid source for one painting operation; returns what _cr_cg_end_paint puts
   back, NULL if the source stays as it is */
static cairo_pattern_t *_cr_cg_begin_paint(CGContextRef c) {
    double alpha = _crb_context_alpha(c), r, g, b, a;
    if (alpha >= 1.0) return NULL;
    cairo_pattern_t *source = cairo_get_source(c);
    if (cairo_pattern_get_rgba(source, &r, &g, &b, &a) != CAIRO_STATUS_SUCCESS) return NULL;
    cairo_pattern_reference(source);
    cairo_set_source_rgba(c, r, g, b, a * alpha);
    return source;
}

static void _cr_cg_end_paint(CGContextRef c, cairo_pattern_t *source) {
    if (!source) return;
    cairo_set_source(c, source);
    cairo_pattern_destroy(source);
}

/* cairo has no clip with an alpha: each painting operation under a mask goes into a group, which is painted through the
   mask at once. So the target always has everything which was drawn, whether a state is saved and restored or not. */
void _cr_cg_begin_mask(CGContextRef c) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (!d || !d->cur.mask) return;
    cairo_push_group(c);
    cairo_reset_clip(c); /* (its soft edges count once, when the group is painted) */
}

void _cr_cg_end_mask(CGContextRef c) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (!d || !d->cur.mask) return;
    cairo_pattern_t *group = cairo_pop_group(c);
    cairo_save(c);
    cairo_set_source(c, group);
    cairo_identity_matrix(c);
    cairo_mask(c, d->cur.mask);
    cairo_restore(c);
    cairo_pattern_destroy(group);
}

static void _cr_cg_fill(CGContextRef c, int preserve) {
    _cr_cg_begin_mask(c);
    cairo_pattern_t *source = _cr_cg_begin_paint(c);
    if (preserve) cairo_fill_preserve(c); else cairo_fill(c);
    _cr_cg_end_paint(c, source);
    _cr_cg_end_mask(c);
}

/* Under a transform which cannot be inverted the round pen is a line (or a point, which draws nothing): each segment of the
   path, which was made before, covers what the pen passes over. As with CoreGraphics without caps, joins and dashes. */
static void _cr_cg_stroke_flat(CGContextRef c) {
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    const double *m = d->cur.flat;
    double first = hypot(m[0], m[1]), second = hypot(m[2], m[3]), longer = first > second ? first : second;
    double length = d->cur.hairline ? 0.0 : hypot(first, second) * d->cur.lineWidth / 2.0;
    if (!(length > 0.0) || !isfinite(length)) {
        cairo_new_path(c);
        return;
    }
    const double *along = first > second ? m : m + 2;
    double px = along[0] / longer * length, py = along[1] / longer * length;
    cairo_matrix_t user;
    cairo_get_matrix(c, &user);
    cairo_identity_matrix(c);
    cairo_path_t *path = cairo_copy_path_flat(c);
    cairo_new_path(c);
    double x = 0.0, y = 0.0, startX = 0.0, startY = 0.0;
    for (int i = 0; path->status == CAIRO_STATUS_SUCCESS && i < path->num_data; i += path->data[i].header.length) {
        const cairo_path_data_t *data = &path->data[i];
        double toX = startX, toY = startY; /* a closed figure goes back to its start */
        if (data->header.type != CAIRO_PATH_CLOSE_PATH) {
            toX = data[1].point.x;
            toY = data[1].point.y;
        }
        if (data->header.type == CAIRO_PATH_MOVE_TO) {
            startX = toX;
            startY = toY;
        } else {
            /* all of them turn the same way, so that they add up where they overlap */
            double turn = (toX - x) * py - (toY - y) * px, side = turn < 0.0 ? -1.0 : 1.0;
            if (turn != 0.0) {
                cairo_move_to(c, x - px * side, y - py * side);
                cairo_line_to(c, toX - px * side, toY - py * side);
                cairo_line_to(c, toX + px * side, toY + py * side);
                cairo_line_to(c, x + px * side, y + py * side);
                cairo_close_path(c);
            }
        }
        x = toX;
        y = toY;
    }
    cairo_path_destroy(path);
    cairo_set_matrix(c, &user);
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
    _cr_cg_fill(c, 0);
}

static void _cr_cg_stroke(CGContextRef c) {
    if (_cr_cg_singular(c)) {
        _cr_cg_stroke_flat(c);
        return;
    }
    _cr_cg_begin_mask(c);
    cairo_pattern_t *source = _cr_cg_begin_paint(c);
    cairo_stroke(c);
    _cr_cg_end_paint(c, source);
    _cr_cg_end_mask(c);
}

void CGContextSaveGState(CGContextRef c) {
    if (!c) return;
    cairo_save(c);
    _CRCGData *d = _cr_cg_data(c);
    if (d) {
        if (d->sp == d->cap) {
            int ncap = d->cap ? d->cap * 2 : 8;
            _CRCGState *ns = realloc(d->stack, (size_t)ncap * sizeof(*ns));
            if (!ns) return;
            d->stack = ns;
            d->cap = ncap;
        }
        d->stack[d->sp++] = d->cur;
        _cr_cg_state_retain(&d->cur);
    }
}

void CGContextRestoreGState(CGContextRef c) {
    if (!c) return;
    /* a restore without a save does nothing, as with CoreGraphics; for cairo it is an error for good */
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (!d || d->sp <= (d->group ? d->group->sp : 0)) return;
    _cr_cg_state_release(&d->cur);
    d->cur = d->stack[--d->sp];
    cairo_restore(c);
}

/* The clip and the mask count once, when the group is painted: inside of it they would do so again at soft edges */
void _crb_begin_group(CGContextRef c) {
    _CRCGData *d = c ? _cr_cg_data(c) : NULL;
    _CRCGGroup *group = d ? calloc(1, sizeof(*group)) : NULL;
    if (!group) return;
    int depth = d->sp;
    CGContextSaveGState(c);
    if (d->sp == depth) {
        cairo_restore(c);
        free(group);
        return;
    }
    group->sp = d->sp;
    group->outer = d->group;
    d->group = group;
    cairo_push_group(c);
    cairo_reset_clip(c);
    if (d->cur.mask) cairo_pattern_destroy(d->cur.mask);
    d->cur.mask = NULL;
    d->cur.alpha = 1.0;
}

void _crb_end_group(CGContextRef c, CGFloat alpha) {
    _CRCGData *d = c ? cairo_get_user_data(c, &g_cgDataKey) : NULL;
    _CRCGGroup *group = d ? d->group : NULL;
    if (!group) return;
    while (d->sp > group->sp) CGContextRestoreGState(c);
    cairo_pattern_t *picture = cairo_pop_group(c);
    d->group = group->outer;
    free(group);
    CGContextRestoreGState(c);
    cairo_save(c);
    cairo_set_source(c, picture);
    _cr_cg_begin_mask(c);
    cairo_paint_with_alpha(c, alpha * _crb_context_alpha(c));
    _cr_cg_end_mask(c);
    cairo_restore(c);
    cairo_pattern_destroy(picture);
}

/* Whether cairo takes the transform */
static int _cr_invertible(CGAffineTransform t) {
    double det = t.a * t.d - t.b * t.c;
    return det != 0.0 && isfinite(det) && isfinite(t.tx) && isfinite(t.ty);
}

/* Notes a transform which cannot be inverted */
static void _cr_cg_set_flat(_CRCGData *d, double a, double b, double c, double e) {
    d->cur.singular = 1;
    d->cur.flat[0] = a;
    d->cur.flat[1] = b;
    d->cur.flat[2] = c;
    d->cur.flat[3] = e;
}

/* A transform which cannot be inverted would put the cairo context into an error state for good. It is only noted: the
   state draws nothing (but strokes of a path which was there before) and adds nothing to the path, until it is restored. */
static void _cr_cg_transform(CGContextRef c, CGAffineTransform t) {
    if (!c) return;
    if (_cr_cg_singular(c)) {
        _CRCGData *flat = cairo_get_user_data(c, &g_cgDataKey);
        const double *f = flat->cur.flat;
        _cr_cg_set_flat(flat, f[0] * t.a + f[2] * t.b, f[1] * t.a + f[3] * t.b, f[0] * t.c + f[2] * t.d,
                        f[1] * t.c + f[3] * t.d);
        return;
    }
    cairo_matrix_t m, all;
    cairo_matrix_init(&m, t.a, t.b, t.c, t.d, t.tx, t.ty);
    cairo_get_matrix(c, &all);
    cairo_matrix_multiply(&all, &m, &all);
    CGAffineTransform product = { all.xx, all.yx, all.xy, all.yy, all.x0, all.y0 };
    if (_cr_invertible(t) && _cr_invertible(product)) {
        cairo_transform(c, &m);
        return;
    }
    _CRCGData *d = _cr_cg_data(c);
    if (d) _cr_cg_set_flat(d, product.a, product.b, product.c, product.d);
}

void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty) {
    _cr_cg_transform(c, (CGAffineTransform){ 1.0, 0.0, 0.0, 1.0, tx, ty });
}

void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy) {
    _cr_cg_transform(c, (CGAffineTransform){ sx, 0.0, 0.0, sy, 0.0, 0.0 });
}

void CGContextConcatCTM(CGContextRef c, CGAffineTransform t) {
    _cr_cg_transform(c, t);
}

CGAffineTransform _crb_get_ctm(CGContextRef c) {
    cairo_matrix_t m;
    cairo_matrix_init_identity(&m);
    if (c) cairo_get_matrix(c, &m);
    if (_cr_cg_singular(c)) m.xx = m.yx = m.xy = m.yy = 0.0;
    CGAffineTransform t = { m.xx, m.yx, m.xy, m.yy, m.x0, m.y0 };
    return t;
}

void _crb_set_ctm(CGContextRef c, CGAffineTransform t) {
    if (!c) return;
    int ok = _cr_invertible(t);
    _CRCGData *d = _cr_cg_data(c);
    if (d) d->cur.singular = 0;
    if (!ok) {
        if (d) _cr_cg_set_flat(d, t.a, t.b, t.c, t.d);
        return;
    }
    cairo_matrix_t m;
    cairo_matrix_init(&m, t.a, t.b, t.c, t.d, t.tx, t.ty);
    cairo_set_matrix(c, &m);
}

void _crb_set_flipped(CGContextRef c, BOOL flipped) {
    _CRCGData *d = c ? _cr_cg_data(c) : NULL;
    if (!d) return;
    d->cur.orientation = flipped ? 1 : -1;
    cairo_get_matrix(c, &d->cur.base);
}

int CGContextIsFlipped(CGContextRef c) {
    if (!c) return 0;
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (d && d->cur.orientation) return d->cur.orientation > 0;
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
    if (_cr_cg_singular(c)) cairo_new_path(c); /* a rectangle without an area */
    else cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_clip(c);
}

CGRect CGContextGetClipBoundingBox(CGContextRef c) {
    if (!c) return CGRectZero;
    double x1, y1, x2, y2;
    if (_cr_cg_singular(c)) {
        /* there is no way back to user space: the box is in the space which the drawing started with */
        _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
        cairo_matrix_t user;
        cairo_get_matrix(c, &user);
        cairo_set_matrix(c, &d->cur.base);
        cairo_clip_extents(c, &x1, &y1, &x2, &y2);
        cairo_set_matrix(c, &user);
    } else {
        cairo_clip_extents(c, &x1, &y1, &x2, &y2);
    }
    if (!(x2 > x1) || !(y2 > y1)) return CGRectZero;
    return CGRectMake(x1, y1, x2 - x1, y2 - y1);
}

void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask) {
    if (!c || !mask) return;
    _CRCGData *d = _cr_cg_data(c);
    if (!d) return;
    double w = cairo_image_surface_get_width(mask), h = cairo_image_surface_get_height(mask);
    cairo_new_path(c); /* used up, as by the other clips */
    if (d->cur.singular || !(w > 0.0) || !(h > 0.0) || !(rect.size.width > 0.0) || !(rect.size.height > 0.0)) {
        cairo_clip(c); /* nothing is left */
        return;
    }
    cairo_save(c);
    /* The mask as it lies on the target, with the masks before it multiplied in. The group has the size of the clip
       and its matrix is relative to the one of the time of the pop. */
    cairo_matrix_t user;
    cairo_get_matrix(c, &user);
    cairo_identity_matrix(c);
    cairo_push_group_with_content(c, CAIRO_CONTENT_ALPHA);
    cairo_set_operator(c, CAIRO_OPERATOR_OVER);
    cairo_set_matrix(c, &user);
    cairo_translate(c, rect.origin.x, rect.origin.y + rect.size.height);
    cairo_scale(c, rect.size.width / w, -rect.size.height / h);
    cairo_set_source_rgba(c, 0.0, 0.0, 0.0, 1.0);
    cairo_mask_surface(c, mask, 0.0, 0.0);
    if (d->cur.mask) {
        cairo_identity_matrix(c);
        cairo_set_operator(c, CAIRO_OPERATOR_DEST_IN);
        cairo_set_source(c, d->cur.mask);
        cairo_paint(c);
    }
    cairo_pattern_t *combined = cairo_pop_group(c);
    cairo_restore(c);
    if (d->cur.mask) cairo_pattern_destroy(d->cur.mask);
    d->cur.mask = combined;
    /* Nothing is visible outside of the rectangle. In whole pixels: a part of a pixel is in the mask already. */
    double left = INFINITY, top = INFINITY, right = -INFINITY, bottom = -INFINITY;
    for (int i = 0; i < 4; i++) {
        double x = rect.origin.x + (i & 1 ? rect.size.width : 0.0);
        double y = rect.origin.y + (i & 2 ? rect.size.height : 0.0);
        cairo_user_to_device(c, &x, &y);
        left = fmin(left, x);
        right = fmax(right, x);
        top = fmin(top, y);
        bottom = fmax(bottom, y);
    }
    left = floor(left + 1e-6);
    top = floor(top + 1e-6);
    cairo_identity_matrix(c);
    cairo_rectangle(c, left, top, ceil(right - 1e-6) - left, ceil(bottom - 1e-6) - top);
    cairo_clip(c);
    cairo_set_matrix(c, &user);
}

/* Puts a colour in place of the one for strokes or for fills; it brings its own reference to a picture */
static void _cr_cg_set_color(CGContextRef c, BOOL stroke, _CRCGColor color) {
    _CRCGData *d = _cr_cg_data(c);
    _CRCGColor *was = !d ? NULL : stroke ? &d->cur.stroke : &d->cur.fill;
    cairo_surface_t *unused = was ? was->tile : color.tile;
    if (was) *was = color;
    if (unused) cairo_surface_destroy(unused);
}

void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    if (c) _cr_cg_set_color(c, NO, (_CRCGColor){ .rgba = { red, green, blue, alpha } });
}

void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    if (c) _cr_cg_set_color(c, YES, (_CRCGColor){ .rgba = { red, green, blue, alpha } });
}

void _crb_set_pattern(CGContextRef c, BOOL stroke, CGImageRef tile, CGAffineTransform place) {
    if (!c) return;
    if (tile) cairo_surface_reference(tile);
    _cr_cg_set_color(c, stroke, (_CRCGColor){ .isPattern = 1, .tile = tile, .place = place });
}

void CGContextSetAlpha(CGContextRef c, CGFloat alpha) {
    if (!c) return;
    _CRCGData *d = _cr_cg_data(c);
    if (d) d->cur.alpha = alpha < 0.0 ? 0.0 : (alpha > 1.0 ? 1.0 : alpha);
}

void _cr_cg_set_device_scale(CGContextRef c, double scale) {
    _CRCGData *d = c ? _cr_cg_data(c) : NULL;
    if (d) d->deviceScale = scale;
}

void _cr_cg_get_device_scale(CGContextRef c, double *sx, double *sy) {
    *sx = *sy = 1.0;
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    if (d && d->deviceScale > 0.0) {
        *sx = *sy = d->deviceScale;
        return;
    }
    cairo_surface_t *target = cairo_get_target(c);
    if (target) cairo_surface_get_device_scale(target, sx, sy);
    if (!(*sx > 0.0)) *sx = 1.0;
    if (!(*sy > 0.0)) *sy = 1.0;
}

/* A hairline is the thinnest line of the device: one device pixel, which is 1/scale points on a window at scale 2 (a line
   of 1 point stays 2 device pixels there, as on macOS). In user units of the context: the device scale of the target and
   the matrix are taken out. */
static double _CRHairlineWidth(cairo_t *cr) {
    double sx, sy;
    _cr_cg_get_device_scale(cr, &sx, &sy);
    double ux = 1.0 / sx, uy = 0.0, vx = 0.0, vy = 1.0 / sy;
    cairo_device_to_user_distance(cr, &ux, &uy);
    cairo_device_to_user_distance(cr, &vx, &vy);
    double w = (hypot(ux, uy) + hypot(vx, vy)) / 2.0;
    return w > 0.0 ? w : 1.0;
}

/* The width of the next stroke (a hairline is looked up at the stroke: the matrix may have changed since it was set).
   cairo draws nothing for a width of 0, as CoreGraphics. */
static void _cr_cg_prepare_stroke(CGContextRef c) {
    _CRCGData *d = _cr_cg_data(c);
    if (d) cairo_set_line_width(c, d->cur.hairline ? _CRHairlineWidth(c) : d->cur.lineWidth);
}

void CGContextSetLineWidth(CGContextRef c, CGFloat width) {
    _CRCGData *d = c && width >= 0.0 && isfinite(width) ? _cr_cg_data(c) : NULL;
    if (!d) return; /* a negative width changes nothing */
    d->cur.lineWidth = width;
    d->cur.hairline = 0;
}

void _crb_set_hairline(CGContextRef c) {
    _CRCGData *d = c ? _cr_cg_data(c) : NULL;
    if (d) d->cur.hairline = 1;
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

/* Fills or strokes the path with the colour of the graphics state; the path is used up unless it is kept */
static void _cr_cg_paint_path(CGContextRef c, BOOL stroke, BOOL evenOdd, BOOL keep) {
    _CRCGData *d = _cr_cg_data(c);
    if (!d) return;
    const _CRCGColor *color = stroke ? &d->cur.stroke : &d->cur.fill;
    if (color->isPattern) {
        cairo_path_t *path = keep ? cairo_copy_path(c) : NULL;
        _crb_paint_path_pattern(c, stroke, evenOdd, color->tile, color->place, 1.0);
        if (!path) return;
        cairo_new_path(c);
        if (path->status == CAIRO_STATUS_SUCCESS && path->num_data > 0) cairo_append_path(c, path);
        cairo_path_destroy(path);
        return;
    }
    cairo_set_source_rgba(c, color->rgba[0], color->rgba[1], color->rgba[2], color->rgba[3]);
    if (stroke) {
        _cr_cg_prepare_stroke(c);
        _cr_cg_stroke(c);
        return;
    }
    cairo_set_fill_rule(c, evenOdd ? CAIRO_FILL_RULE_EVEN_ODD : CAIRO_FILL_RULE_WINDING);
    _cr_cg_fill(c, keep);
    cairo_set_fill_rule(c, CAIRO_FILL_RULE_WINDING);
}

void CGContextFillRect(CGContextRef c, CGRect rect) {
    if (!c || _cr_cg_singular(c)) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    _cr_cg_paint_path(c, NO, NO, NO);
}

void CGContextStrokeRect(CGContextRef c, CGRect rect) {
    if (!c || _cr_cg_singular(c)) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    _cr_cg_paint_path(c, YES, NO, NO);
}

void CGContextBeginPath(CGContextRef c) {
    if (c) cairo_new_path(c);
}

void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y, CGFloat x,
                              CGFloat y) {
    if (c && !_cr_cg_singular(c)) cairo_curve_to(c, cp1x, cp1y, cp2x, cp2y, x, y);
}

void CGContextClosePath(CGContextRef c) {
    if (c && !_cr_cg_singular(c)) cairo_close_path(c);
}

void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y) {
    if (c && !_cr_cg_singular(c)) cairo_move_to(c, x, y);
}

void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y) {
    if (c && !_cr_cg_singular(c)) cairo_line_to(c, x, y);
}

void CGContextAddRect(CGContextRef c, CGRect rect) {
    if (!c || _cr_cg_singular(c)) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
}

void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat radius, CGFloat startAngle, CGFloat endAngle,
                     int clockwise) {
    if (!c || _cr_cg_singular(c)) return;
    if (clockwise) cairo_arc_negative(c, x, y, radius, startAngle, endAngle);
    else cairo_arc(c, x, y, radius, startAngle, endAngle);
}

void _crb_fill_path(CGContextRef c, const CGFloat rgba[4]) {
    if (!c) return;
    cairo_set_source_rgba(c, rgba[0], rgba[1], rgba[2], rgba[3]);
    _cr_cg_fill(c, 0);
}

void _crb_stroke_path(CGContextRef c, const CGFloat rgba[4]) {
    if (!c) return;
    cairo_set_source_rgba(c, rgba[0], rgba[1], rgba[2], rgba[3]);
    _cr_cg_prepare_stroke(c);
    _cr_cg_stroke(c);
}

void _crb_paint_path_pattern(CGContextRef c, BOOL stroke, BOOL evenOdd, CGImageRef tile, CGAffineTransform place,
                             CGFloat alpha) {
    if (!c) return;
    alpha *= _crb_context_alpha(c);
    if (!tile || !_cr_invertible(place) || !(alpha > 0.0)) {
        cairo_new_path(c);
        return;
    }
    cairo_save(c);
    if (alpha < 1.0) {
        cairo_push_group(c);
        cairo_reset_clip(c); /* (its soft edges count once, when the group is painted) */
    }
    cairo_matrix_t user, pixels;
    cairo_get_matrix(c, &user);
    cairo_matrix_init(&pixels, place.a, place.b, place.c, place.d, place.tx, place.ty);
    cairo_matrix_invert(&pixels);
    cairo_pattern_t *pattern = cairo_pattern_create_for_surface(tile);
    cairo_pattern_set_matrix(pattern, &pixels);
    cairo_pattern_set_extend(pattern, CAIRO_EXTEND_REPEAT);
    /* the pattern keeps the transform of the time when it becomes the source */
    cairo_identity_matrix(c);
    cairo_set_source(c, pattern);
    cairo_set_matrix(c, &user);
    cairo_pattern_destroy(pattern);
    if (stroke) {
        _cr_cg_prepare_stroke(c);
        _cr_cg_stroke(c);
    } else {
        cairo_set_fill_rule(c, evenOdd ? CAIRO_FILL_RULE_EVEN_ODD : CAIRO_FILL_RULE_WINDING);
        _cr_cg_fill(c, 0);
    }
    if (alpha < 1.0) {
        cairo_pop_group_to_source(c);
        cairo_paint_with_alpha(c, alpha);
    }
    cairo_restore(c);
}

void CGContextStrokePath(CGContextRef c) {
    if (c) _cr_cg_paint_path(c, YES, NO, NO);
}

void CGContextFillPath(CGContextRef c) {
    if (c) _cr_cg_paint_path(c, NO, NO, NO);
}

void CGContextEOFillPath(CGContextRef c) {
    if (c) _cr_cg_paint_path(c, NO, YES, NO);
}

void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode) {
    if (!c) return;
    BOOL stroke = mode == kCGPathStroke || mode == kCGPathFillStroke || mode == kCGPathEOFillStroke;
    if (mode != kCGPathStroke) {
        _cr_cg_paint_path(c, NO, mode == kCGPathEOFill || mode == kCGPathEOFillStroke, stroke);
    }
    if (stroke) _cr_cg_paint_path(c, YES, NO, NO);
}

/* Makes the image, which lies at rect, the source; the transform is that of its pixels afterwards. NO: nothing to draw.
   The first row of the image is at the greatest y, unless it shall be upright and y points down. */
static BOOL _cr_cg_set_image_source(CGContextRef c, CGRect rect, CGImageRef image, BOOL upright) {
    double imgW = (double)cairo_image_surface_get_width(image);
    double imgH = (double)cairo_image_surface_get_height(image);
    if (imgW <= 0.0 || imgH <= 0.0 || rect.size.width <= 0.0 || rect.size.height <= 0.0) return NO;
    if (upright && CGContextIsFlipped(c)) {
        /* A flipped context (Y down): the image is upright when drawn top-down */
        cairo_translate(c, rect.origin.x, rect.origin.y);
        cairo_scale(c, rect.size.width / imgW, rect.size.height / imgH);
    } else {
        cairo_translate(c, rect.origin.x, rect.origin.y + rect.size.height);
        cairo_scale(c, rect.size.width / imgW, -rect.size.height / imgH);
    }
    cairo_set_source_surface(c, image, 0.0, 0.0);
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    int quality = d ? d->cur.interpolation : kCGInterpolationDefault;
    if (quality != kCGInterpolationDefault) {
        cairo_pattern_set_filter(cairo_get_source(c), quality == kCGInterpolationNone ? CAIRO_FILTER_NEAREST
                                                      : quality == kCGInterpolationLow ? CAIRO_FILTER_BILINEAR
                                                                                       : CAIRO_FILTER_GOOD);
    }
    return YES;
}

static void _cr_cg_draw_image(CGContextRef c, CGRect rect, CGImageRef image, BOOL upright, CGFloat alpha) {
    if (!c || !image || _cr_cg_singular(c)) return;
    cairo_save(c);
    if (_cr_cg_set_image_source(c, rect, image, upright)) {
        _cr_cg_begin_mask(c);
        cairo_paint_with_alpha(c, alpha * _crb_context_alpha(c));
        _cr_cg_end_mask(c);
    }
    cairo_restore(c);
}

void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image) {
    _cr_cg_draw_image(c, rect, image, NO, 1.0);
}

void _crb_draw_image(CGContextRef c, CGRect rect, CGImageRef image, CGFloat alpha) {
    _cr_cg_draw_image(c, rect, image, YES, alpha);
}

static cairo_operator_t _cr_cairo_operator(NSUInteger operation) {
    switch (operation) {
        case NSCompositingOperationClear: return CAIRO_OPERATOR_CLEAR;
        case NSCompositingOperationCopy: return CAIRO_OPERATOR_SOURCE;
        case NSCompositingOperationSourceIn: return CAIRO_OPERATOR_IN;
        case NSCompositingOperationSourceOut: return CAIRO_OPERATOR_OUT;
        case NSCompositingOperationSourceAtop: return CAIRO_OPERATOR_ATOP;
        case NSCompositingOperationDestinationOver: return CAIRO_OPERATOR_DEST_OVER;
        case NSCompositingOperationDestinationIn: return CAIRO_OPERATOR_DEST_IN;
        case NSCompositingOperationDestinationOut: return CAIRO_OPERATOR_DEST_OUT;
        case NSCompositingOperationDestinationAtop: return CAIRO_OPERATOR_DEST_ATOP;
        case NSCompositingOperationXOR: return CAIRO_OPERATOR_XOR;
        case NSCompositingOperationPlusLighter: return CAIRO_OPERATOR_ADD;
        /* APEKITTEN STUB: cairo has no "plus darker"; multiplying darkens too, less */
        case NSCompositingOperationPlusDarker:
        case NSCompositingOperationMultiply: return CAIRO_OPERATOR_MULTIPLY;
        case NSCompositingOperationScreen: return CAIRO_OPERATOR_SCREEN;
        case NSCompositingOperationOverlay: return CAIRO_OPERATOR_OVERLAY;
        case NSCompositingOperationDarken: return CAIRO_OPERATOR_DARKEN;
        case NSCompositingOperationLighten: return CAIRO_OPERATOR_LIGHTEN;
        case NSCompositingOperationColorDodge: return CAIRO_OPERATOR_COLOR_DODGE;
        case NSCompositingOperationColorBurn: return CAIRO_OPERATOR_COLOR_BURN;
        case NSCompositingOperationSoftLight: return CAIRO_OPERATOR_SOFT_LIGHT;
        case NSCompositingOperationHardLight: return CAIRO_OPERATOR_HARD_LIGHT;
        case NSCompositingOperationDifference: return CAIRO_OPERATOR_DIFFERENCE;
        case NSCompositingOperationExclusion: return CAIRO_OPERATOR_EXCLUSION;
        case NSCompositingOperationHue: return CAIRO_OPERATOR_HSL_HUE;
        case NSCompositingOperationSaturation: return CAIRO_OPERATOR_HSL_SATURATION;
        case NSCompositingOperationColor: return CAIRO_OPERATOR_HSL_COLOR;
        case NSCompositingOperationLuminosity: return CAIRO_OPERATOR_HSL_LUMINOSITY;
        default: return CAIRO_OPERATOR_OVER;
    }
}

void _crb_composite_image(CGContextRef c, CGRect rect, CGRect whole, CGImageRef image, BOOL upright,
                          NSUInteger operation, CGFloat alpha) {
    if (!c || !image || _cr_cg_singular(c) || !(rect.size.width > 0.0) || !(rect.size.height > 0.0)) return;
    _CRCGData *d = cairo_get_user_data(c, &g_cgDataKey);
    cairo_pattern_t *mask = d ? d->cur.mask : NULL;
    alpha *= _crb_context_alpha(c);
    cairo_path_t *path = cairo_copy_path(c); /* the clip below uses the path of the context */
    cairo_save(c);
    /* The picture with its opacity, as the source. The groups have no clip, or its soft edges would count twice. */
    cairo_save(c);
    if (alpha < 1.0) {
        cairo_push_group(c);
        cairo_reset_clip(c);
    }
    BOOL drawn = _cr_cg_set_image_source(c, whole, image, upright);
    /* the edges are those of the clip: the picture itself does not fade out there */
    if (drawn) cairo_pattern_set_extend(cairo_get_source(c), CAIRO_EXTEND_PAD);
    cairo_pattern_t *source;
    cairo_matrix_t place;
    if (alpha < 1.0) {
        if (drawn) cairo_paint_with_alpha(c, alpha);
        source = cairo_pop_group(c);
        cairo_get_matrix(c, &place);
    } else {
        source = cairo_pattern_reference(cairo_get_source(c));
        cairo_get_matrix(c, &place);
    }
    cairo_restore(c);
    if (drawn) {
        cairo_matrix_t user;
        cairo_get_matrix(c, &user);
        if (mask) {
            /* the result is made in a copy of what is there, and then replaces it as far as the mask lets it */
            cairo_surface_t *there = cairo_get_group_target(c);
            cairo_push_group(c);
            cairo_reset_clip(c);
            cairo_identity_matrix(c);
            cairo_set_operator(c, CAIRO_OPERATOR_SOURCE);
            cairo_set_source_surface(c, there, 0.0, 0.0);
            cairo_paint(c);
            cairo_set_matrix(c, &user);
        }
        cairo_new_path(c);
        cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
        cairo_clip(c);
        cairo_set_matrix(c, &place);
        cairo_set_source(c, source);
        cairo_set_operator(c, _cr_cairo_operator(operation));
        cairo_paint(c);
        if (mask) {
            cairo_pattern_t *result = cairo_pop_group(c);
            cairo_set_source(c, result);
            cairo_identity_matrix(c);
            cairo_set_operator(c, CAIRO_OPERATOR_SOURCE);
            cairo_mask(c, mask);
            cairo_pattern_destroy(result);
        }
    }
    cairo_pattern_destroy(source);
    cairo_restore(c);
    cairo_new_path(c);
    if (path->status == CAIRO_STATUS_SUCCESS && path->num_data > 0) cairo_append_path(c, path);
    cairo_path_destroy(path);
}

/* --- Gradients --- */

struct CGColorSpace {
    int unused;
};

struct CGGradient {
    size_t count;
    double (*stops)[5]; /* location, red, green, blue, alpha */
};

const CFStringRef kCGColorSpaceSRGB = (__bridge CFStringRef)@"kCGColorSpaceSRGB";

CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void) {
    static struct CGColorSpace rgb;
    return &rgb;
}

CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef name) {
    if (!name || ![(__bridge NSString *)name isEqualToString:(__bridge NSString *)kCGColorSpaceSRGB]) return NULL;
    return CGColorSpaceCreateDeviceRGB();
}

void CGColorSpaceRelease(CGColorSpaceRef space) {
    (void)space;
}

CGGradientRef CGGradientCreateWithColorComponents(CGColorSpaceRef space, const CGFloat *components,
                                                  const CGFloat *locations, size_t count) {
    (void)space;
    if (!components || count == 0 || count > 4096) return NULL;
    CGGradientRef g = calloc(1, sizeof(*g));
    if (!g) return NULL;
    g->stops = calloc(count, sizeof(*g->stops));
    if (!g->stops) {
        free(g);
        return NULL;
    }
    g->count = count;
    for (size_t i = 0; i < count; i++) {
        double location = locations ? locations[i] : (count > 1 ? (double)i / (double)(count - 1) : 0.0);
        if (!(location >= 0 && location <= 1)) {
            CGGradientRelease(g);
            return NULL;
        }
        /* ordered by location, equal ones as they come */
        size_t at = i;
        for (; at > 0 && g->stops[at - 1][0] > location; at--) memcpy(g->stops[at], g->stops[at - 1], sizeof(*g->stops));
        g->stops[at][0] = location;
        for (int k = 0; k < 4; k++) g->stops[at][k + 1] = components[i * 4 + k];
    }
    return g;
}

void CGGradientRelease(CGGradientRef gradient) {
    if (!gradient) return;
    free(gradient->stops);
    free(gradient);
}

/* Paints with the pattern, whose part from `start` to 1 has the gradient, and releases it */
static void _cr_cg_paint_gradient(CGContextRef c, CGGradientRef gradient, cairo_pattern_t *pat, double start,
                                  CGGradientDrawingOptions options) {
    /* cairo repeats the end colours outside of the line: a transparent stop there where that is not wanted */
    /* The end colours stay solid up to the ends of the line, also when the outer stops are inside of it (a pattern which is
       not extended has no colour before its first stop) */
    const double *first = gradient->stops[0], *last = gradient->stops[gradient->count - 1];
    if (!(options & kCGGradientDrawsBeforeStartLocation)) cairo_pattern_add_color_stop_rgba(pat, 0.0, 0, 0, 0, 0);
    cairo_pattern_add_color_stop_rgba(pat, 0.0, first[1], first[2], first[3], first[4]);
    for (size_t i = 0; i < gradient->count; i++) {
        const double *s = gradient->stops[i];
        cairo_pattern_add_color_stop_rgba(pat, start + s[0] * (1.0 - start), s[1], s[2], s[3], s[4]);
    }
    cairo_pattern_add_color_stop_rgba(pat, 1.0, last[1], last[2], last[3], last[4]);
    if (!(options & kCGGradientDrawsAfterEndLocation)) cairo_pattern_add_color_stop_rgba(pat, 1.0, 0, 0, 0, 0);
    cairo_save(c);
    cairo_set_source(c, pat);
    _cr_cg_begin_mask(c);
    cairo_paint_with_alpha(c, _crb_context_alpha(c));
    _cr_cg_end_mask(c);
    cairo_restore(c);
    cairo_pattern_destroy(pat);
}

void CGContextDrawLinearGradient(CGContextRef c, CGGradientRef gradient, CGPoint startPoint, CGPoint endPoint,
                                 CGGradientDrawingOptions options) {
    if (!c || !gradient || _cr_cg_singular(c)) return;
    if (startPoint.x != endPoint.x || startPoint.y != endPoint.y) {
        cairo_pattern_t *pat = cairo_pattern_create_linear(startPoint.x, startPoint.y, endPoint.x, endPoint.y);
        _cr_cg_paint_gradient(c, gradient, pat, 0.0, options);
        return;
    }
    /* as CoreGraphics: what is before and after the ends of a line without a length is side by side */
    double step[2][5] = { { 0 }, { 0 } };
    if (options & kCGGradientDrawsBeforeStartLocation) memcpy(step[0], gradient->stops[0], sizeof(step[0]));
    if (options & kCGGradientDrawsAfterEndLocation) memcpy(step[1], gradient->stops[gradient->count - 1], sizeof(step[1]));
    step[0][0] = step[1][0] = 0.5;
    struct CGGradient sides = { 2, step };
    _cr_cg_paint_gradient(c, &sides, cairo_pattern_create_linear(startPoint.x - 0.5, 0, startPoint.x + 0.5, 0), 0.0,
                          kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
}

void CGContextDrawRadialGradient(CGContextRef c, CGGradientRef gradient, CGPoint startCenter, CGFloat startRadius,
                                 CGPoint endCenter, CGFloat endRadius, CGGradientDrawingOptions options) {
    if (!c || !gradient || _cr_cg_singular(c)) return;
    double x = startCenter.x, y = startCenter.y, r = fabs(startRadius);
    double dx = endCenter.x - x, dy = endCenter.y - y, dr = fabs(endRadius) - r;
    if (dx == 0 && dy == 0 && dr == 0) return;
    int before = (options & kCGGradientDrawsBeforeStartLocation) != 0;
    int after = (options & kCGGradientDrawsAfterEndLocation) != 0;
    double back = 0; /* how far the circles of the pattern begin before the start, in lengths of the gradient */
    if (before && !after) {
        /* cairo draws beyond both ends or none. Beyond the start only: the circles begin there already, where they have
           shrunk to a point or where all of the clip is behind them. */
        double left, top, right, bottom;
        cairo_clip_extents(c, &left, &top, &right, &bottom);
        double reach = hypot(fmax(fabs(left - x), fabs(right - x)), fmax(fabs(top - y), fabs(bottom - y))) + r;
        double length = hypot(dx, dy), speed = fabs(length - fabs(dr));
        /* (limited so that the gradient itself keeps enough of cairo's 16 bit fractions) */
        back = fmin(reach / fmax(speed, 0.01 * length), 30000.0);
        if (dr > 0) back = fmin(back, r / dr);
    }
    cairo_pattern_t *pat = cairo_pattern_create_radial(x - back * dx, y - back * dy, fmax(r - back * dr, 0.0), x + dx, y + dy,
                                                       r + dr);
    cairo_pattern_set_extend(pat, after ? CAIRO_EXTEND_PAD : CAIRO_EXTEND_NONE);
    if (!after) options = kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation; /* (the pattern ends) */
    _cr_cg_paint_gradient(c, gradient, pat, back / (back + 1.0), options);
}

/* --- Blurred shadows: a blurred A8 mask of the shape, painted with the colour --- */

static void _cr_box_blur_a8_pass(unsigned char *src, unsigned char *dst, int w, int h, int stride, int r) {
    int win = 2 * r + 1;
    /* Horizontal pass: src -> dst */
    for (int y = 0; y < h; y++) {
        unsigned char *srow = src + y * stride;
        unsigned char *drow = dst + y * stride;
        int sum = 0;
        for (int k = -r; k <= r; k++) {
            int x = k < 0 ? 0 : (k >= w ? w - 1 : k);
            sum += srow[x];
        }
        for (int x = 0; x < w; x++) {
            drow[x] = (unsigned char)((sum + win / 2) / win);
            int xOut = x - r;
            if (xOut < 0) xOut = 0;
            int xIn = x + r + 1;
            if (xIn >= w) xIn = w - 1;
            sum += srow[xIn] - srow[xOut];
        }
    }
    /* Vertical pass: dst -> src */
    for (int x = 0; x < w; x++) {
        int sum = 0;
        for (int k = -r; k <= r; k++) {
            int y = k < 0 ? 0 : (k >= h ? h - 1 : k);
            sum += dst[y * stride + x];
        }
        for (int y = 0; y < h; y++) {
            src[y * stride + x] = (unsigned char)((sum + win / 2) / win);
            int yOut = y - r;
            if (yOut < 0) yOut = 0;
            int yIn = y + r + 1;
            if (yIn >= h) yIn = h - 1;
            sum += dst[yIn * stride + x] - dst[yOut * stride + x];
        }
    }
}

static void _cr_blur_alpha_surface(cairo_surface_t *surf, int r) {
    if (!surf || r <= 0) return;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    unsigned char *data = cairo_image_surface_get_data(surf);
    if (!data || w <= 0 || h <= 0 || stride <= 0) return;
    unsigned char *tmp = (unsigned char *)malloc((size_t)stride * (size_t)h);
    if (!tmp) return;
    for (int pass = 0; pass < 3; pass++) {
        _cr_box_blur_a8_pass(data, tmp, w, h, stride, r);
    }
    free(tmp);
    cairo_surface_mark_dirty(surf);
}

void _crb_fill_blurred_rounded_rect(CGContextRef c, CGSize size, CGFloat cornerRadius, CGFloat blurRadius,
                                    const CGFloat rgba[4]) {
    if (!c || _cr_cg_singular(c)) return;
    int boxR = (int)floor(sqrt(4.0 * blurRadius * blurRadius + 1.0) * 0.5);
    if (boxR < 1) boxR = 1;
    int pad = 3 * boxR + 2;
    int sw = (int)ceil(size.width) + 2 * pad;
    int sh = (int)ceil(size.height) + 2 * pad;
    cairo_surface_t *mask = cairo_image_surface_create(CAIRO_FORMAT_A8, sw, sh);
    if (cairo_surface_status(mask) == CAIRO_STATUS_SUCCESS) {
        cairo_t *mcr = cairo_create(mask);
        cairo_translate(mcr, pad, pad);
        _CRContextAddRoundedRect(mcr, size.width, size.height, cornerRadius);
        cairo_set_source_rgba(mcr, 0.0, 0.0, 0.0, 1.0);
        cairo_fill(mcr);
        cairo_destroy(mcr);
        _cr_blur_alpha_surface(mask, boxR);
        cairo_save(c);
        cairo_translate(c, -pad, -pad);
        cairo_set_source_rgba(c, rgba[0], rgba[1], rgba[2], rgba[3] * _crb_context_alpha(c));
        _cr_cg_begin_mask(c);
        cairo_mask_surface(c, mask, 0.0, 0.0);
        _cr_cg_end_mask(c);
        cairo_restore(c);
    }
    cairo_surface_destroy(mask);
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

static const cairo_user_data_key_t g_cgPixelsKey;

CGContextRef CGBitmapContextCreate(void *data, size_t width, size_t height, size_t bitsPerComponent,
                                   size_t bytesPerRow, CGColorSpaceRef space, CGBitmapInfo bitmapInfo) {
    BOOL opaque;
    if (!_crb_bitmap_format(data, width, height, bitsPerComponent, &bytesPerRow, space, bitmapInfo, &opaque)) {
        return NULL;
    }
    void *own = NULL;
    if (!data) {
        data = own = calloc(height, bytesPerRow);
        if (!own) return NULL;
    }
    cairo_surface_t *s = cairo_image_surface_create_for_data(data, opaque ? CAIRO_FORMAT_RGB24 : CAIRO_FORMAT_ARGB32,
                                                             (int)width, (int)height, (int)bytesPerRow);
    if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS
        || (own && cairo_surface_set_user_data(s, &g_cgPixelsKey, own, free) != CAIRO_STATUS_SUCCESS)) {
        cairo_surface_destroy(s);
        free(own);
        return NULL;
    }
    cairo_t *c = cairo_create(s);
    cairo_surface_destroy(s);
    if (cairo_status(c) != CAIRO_STATUS_SUCCESS) {
        cairo_destroy(c);
        return NULL;
    }
    /* y points up */
    cairo_translate(c, 0.0, (double)height);
    cairo_scale(c, 1.0, -1.0);
    _crb_set_flipped(c, NO);
    return c;
}

CGImageRef CGBitmapContextCreateImage(CGContextRef c) {
    if (!c) return NULL;
    cairo_surface_t *s = cairo_get_target(c);
    if (!s || cairo_surface_get_type(s) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
    cairo_surface_flush(s);
    cairo_surface_mark_dirty(s); /* the caller of CGBitmapContextCreate may have changed the pixels */
    cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cairo_image_surface_get_width(s),
                                                       cairo_image_surface_get_height(s));
    double sx = 1.0, sy = 1.0;
    cairo_surface_get_device_scale(s, &sx, &sy);
    cairo_surface_set_device_scale(copy, sx, sy);
    cairo_t *cr = cairo_create(copy);
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_surface(cr, s, 0.0, 0.0);
    cairo_paint(cr);
    cairo_status_t status = cairo_status(cr);
    cairo_destroy(cr);
    if (status != CAIRO_STATUS_SUCCESS) {
        cairo_surface_destroy(copy);
        return NULL;
    }
    cairo_surface_flush(copy);
    return copy;
}

void CGContextSetInterpolationQuality(CGContextRef c, CGInterpolationQuality quality) {
    if (!c) return;
    _CRCGData *d = _cr_cg_data(c);
    if (d) d->cur.interpolation = (int)quality;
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
