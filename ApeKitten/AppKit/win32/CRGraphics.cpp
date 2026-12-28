/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Images and graphics contexts on GDI+ (_cr_win32.h). C++14 without exceptions, RTTI or a C++ library: the own types
 * are plain structs from calloc.
 *
 * An image is a top down 32 bit DIB section, which GDI+ sees as a premultiplied ARGB bitmap over the same memory. A
 * context keeps the graphics state itself. As in Cairo, the points of the path are transformed when they are added
 * (the path is in device space); a stroke takes the shape of its pen from the transform at the time of the stroke.
 */
#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <objbase.h>
#include <objidl.h>
#include <gdiplus.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "_cr_win32.h"

#define CR_PI 3.14159265358979323846
#define CR_MAX_DASH 32
#define CR_MAX_SIDE 32767

struct CGImage {
    LONG refs;
    int w, h;
    uint32_t *px;
    HBITMAP dib;
    Gdiplus::Bitmap *bmp;
    size_t row;    /* pixels from a row to the next: w, unless the pixels are the caller's */
    void *memory;  /* the pixels of an image without a DIB section which it owns */
    int external;  /* what a context draws into it has to be in the pixels at once (_cr_image_create_over) */
    int opaque;    /* the alpha byte of the pixels means nothing */
};

namespace {

/* x' = a x + c y + tx, y' = b x + d y + ty */
struct Mat {
    double a, b, c, d, tx, ty;
};

/* The product of the masks of CGContextClipToMask as they lie on the target, one byte for each of its pixels (after the
   struct) */
struct Coverage {
    LONG refs;
    int w, h;
    BYTE *at(int y) { return (BYTE *)(this + 1) + (size_t)y * (size_t)w; }
};

/* The pixels of the target which clips made from paths cover in part: their index and how much, 1 to 254 (after the
   struct). The clip of the GDI+ context lets all of such a pixel through; begin_paint and end_paint see to the rest. */
struct EdgePixel {
    uint32_t at;
    uint32_t coverage;
};

struct Edges {
    LONG refs;
    size_t count;
    EdgePixel *pixels() { return (EdgePixel *)(this + 1); }
};

/* The colour of the fills or of the strokes */
struct Colour {
    double rgba[4];
    int is_pattern; /* the picture of _cr_gfx_set_pattern is in place of the colour */
    CGImage *tile;  /* a reference of each state, or NULL */
    double place[6];
};

struct State {
    Colour fill, stroke;
    double alpha;
    double width;
    int hairline;
    int cap, join;
    double miter;
    double dash[CR_MAX_DASH], dash_phase;
    int ndash;
    int interpolation; /* CGInterpolationQuality */
    int text_flags;    /* CRContextText*: what the program asked of the smoothing of text */
    Mat ctm;
    int orientation; /* 1 y points down, -1 up, 0 not set */
    Mat base;        /* the transform when it was set */
    Coverage *mask; /* NULL without one; a reference of each state */
    Edges *edges;   /* the same */
};

struct Saved {
    State state;
    Gdiplus::GraphicsState token;
};

/* What a context draws into outside of a group (_cr_gfx_begin_group); target is NULL if there was no memory for one */
struct Group {
    Group *outer;
    CGImage *target;
    Gdiplus::Graphics *g;
    int sp; /* states below it are not restored inside of the group */
};

} // namespace

struct CGContext {
    LONG refs;
    CGImage *target;
    Gdiplus::Graphics *g;
    State cur;
    Saved *stack;
    int sp, cap;
    Group *group; /* the innermost one */
    /* during a painting operation under a mask (begin_paint): what `target` and `g` are otherwise */
    CGImage *parent;
    Gdiplus::Graphics *parent_g;
    uint32_t *behind; /* the pixels of the edges before the operation */
    /* the path, in device space */
    Gdiplus::PointF *pts;
    BYTE *types;
    int npts, apts;
    double cur_x, cur_y, start_x, start_y; /* device space */
    int has_current, need_start;
};

namespace {

BOOL CALLBACK start_gdiplus(PINIT_ONCE once, PVOID param, PVOID *context) {
    (void)once;
    (void)param;
    (void)context;
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    return Gdiplus::GdiplusStartup(&token, &input, NULL) == Gdiplus::Ok;
}

int ensure_gdiplus(void) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    return InitOnceExecuteOnce(&once, start_gdiplus, NULL, NULL) != 0;
}

/* Waits until what GDI+ and GDI have drawn is in the pixels */
void flush(CGContext *c) {
    if (c->g) c->g->Flush(Gdiplus::FlushIntentionSync);
    GdiFlush();
}

/* The caller of CGBitmapContextCreate reads the pixels without any call which would flush */
void painted(CGContext *c) {
    if (c->target->external) flush(c);
}

void apply(const Mat &m, double x, double y, double *ox, double *oy) {
    *ox = m.a * x + m.c * y + m.tx;
    *oy = m.b * x + m.d * y + m.ty;
}

int invert(const Mat &m, Mat *out) {
    double det = m.a * m.d - m.b * m.c;
    if (det == 0.0 || !isfinite(det)) return 0;
    out->a = m.d / det;
    out->b = -m.b / det;
    out->c = -m.c / det;
    out->d = m.a / det;
    out->tx = (m.c * m.ty - m.d * m.tx) / det;
    out->ty = (m.b * m.tx - m.a * m.ty) / det;
    return 1;
}

void set_identity(Gdiplus::Graphics *g) {
    g->ResetTransform();
}

/* 0 for a transform which GDI+ refuses (one without an inverse, as of a scale of 0): it would draw with the previous one,
   and nothing is visible under this one */
int set_transform(Gdiplus::Graphics *g, const Mat &m) {
    Mat inverse;
    if (!invert(m, &inverse) || !isfinite(m.tx) || !isfinite(m.ty)) return 0;
    Gdiplus::Matrix matrix((Gdiplus::REAL)m.a, (Gdiplus::REAL)m.b, (Gdiplus::REAL)m.c, (Gdiplus::REAL)m.d,
                           (Gdiplus::REAL)m.tx, (Gdiplus::REAL)m.ty);
    if (matrix.GetLastStatus() == Gdiplus::Ok && g->SetTransform(&matrix) == Gdiplus::Ok) return 1;
    set_identity(g);
    return 0;
}

void setup_graphics(Gdiplus::Graphics *g) {
    g->SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g->SetPixelOffsetMode(Gdiplus::PixelOffsetModeHalf);
    g->SetCompositingMode(Gdiplus::CompositingModeSourceOver);
}

BYTE to_byte(double v) {
    if (!(v > 0.0)) return 0;
    if (v >= 1.0) return 255;
    return (BYTE)(v * 255.0 + 0.5);
}

Gdiplus::Color to_color(const double rgba[4]) {
    return Gdiplus::Color(to_byte(rgba[3]), to_byte(rgba[0]), to_byte(rgba[1]), to_byte(rgba[2]));
}

uint32_t premultiplied(double r, double g, double b, double a) {
    unsigned alpha = to_byte(a);
    unsigned red = (unsigned)(to_byte(r) * alpha + 127) / 255;
    unsigned green = (unsigned)(to_byte(g) * alpha + 127) / 255;
    unsigned blue = (unsigned)(to_byte(b) * alpha + 127) / 255;
    return (alpha << 24) | (red << 16) | (green << 8) | blue;
}

/* Every channel times k / 255 */
uint32_t scale_pixel(uint32_t p, unsigned k) {
    unsigned a = ((p >> 24) * k + 127) / 255;
    unsigned r = (((p >> 16) & 255) * k + 127) / 255;
    unsigned g = (((p >> 8) & 255) * k + 127) / 255;
    unsigned b = ((p & 255) * k + 127) / 255;
    return (a << 24) | (r << 16) | (g << 8) | b;
}

uint32_t add_pixels(uint32_t p, uint32_t q) {
    uint32_t sum = 0;
    for (int shift = 0; shift < 32; shift += 8) {
        unsigned k = ((p >> shift) & 255) + ((q >> shift) & 255);
        sum |= (k > 255 ? 255u : k) << shift;
    }
    return sum;
}

/* --- NSCompositingOperation, by its numbers --- */

double luminosity(const double k[3]) {
    return 0.3 * k[0] + 0.59 * k[1] + 0.11 * k[2];
}

double smallest(const double k[3]) { return fmin(k[0], fmin(k[1], k[2])); }
double largest(const double k[3]) { return fmax(k[0], fmax(k[1], k[2])); }

/* The colour with another luminosity, brought back into the range */
void set_luminosity(double k[3], double wanted) {
    double d = wanted - luminosity(k);
    for (int i = 0; i < 3; i++) k[i] += d;
    double low = smallest(k), high = largest(k);
    for (int i = 0; i < 3; i++) {
        if (low < 0) k[i] = wanted + (k[i] - wanted) * wanted / (wanted - low);
        if (high > 1) k[i] = wanted + (k[i] - wanted) * (1 - wanted) / (high - wanted);
    }
}

void set_saturation(double k[3], double wanted) {
    double low = smallest(k), range = largest(k) - low;
    for (int i = 0; i < 3; i++) k[i] = range > 0 ? (k[i] - low) * wanted / range : 0;
}

/* One channel of the blend modes 14 to 24: the colour s of the picture over the colour d */
double blend_channel(double s, double d, int operation) {
    switch (operation) {
    case 14: return s * d;
    case 15: return s + d - s * d;
    case 16: return d <= 0.5 ? 2 * s * d : 1 - 2 * (1 - s) * (1 - d);
    case 17: return fmin(s, d);
    case 18: return fmax(s, d);
    case 19: return d <= 0 ? 0 : (s >= 1 ? 1 : fmin(1, d / (1 - s)));
    case 20: return d >= 1 ? 1 : (s <= 0 ? 0 : 1 - fmin(1, (1 - d) / s));
    case 21: return d * (d + 2 * s * (1 - d)); /* without a square root, as CoreGraphics */
    case 22: return s <= 0.5 ? 2 * s * d : 1 - 2 * (1 - s) * (1 - d);
    case 23: return fabs(s - d);
    default: return s + d - 2 * s * d;
    }
}

/* The blend modes, 14 (multiply) to 28 (luminosity) */
uint32_t blend_pixel(uint32_t src, uint32_t dst, int operation) {
    double sa = (src >> 24) / 255.0, da = (dst >> 24) / 255.0;
    if (sa <= 0) return dst;
    if (da <= 0) return src;
    double s[3], d[3], both[3];
    for (int i = 0; i < 3; i++) {
        s[i] = fmin(1, ((src >> (16 - 8 * i)) & 255) / 255.0 / sa);
        d[i] = fmin(1, ((dst >> (16 - 8 * i)) & 255) / 255.0 / da);
        both[i] = operation < 25 ? blend_channel(s[i], d[i], operation) : (operation == 28 ? d[i] : s[i]);
    }
    if (operation == 25) {
        set_saturation(both, largest(d) - smallest(d));
    } else if (operation == 26) {
        memcpy(both, d, sizeof(both));
        set_saturation(both, largest(s) - smallest(s));
    }
    if (operation >= 25) set_luminosity(both, luminosity(operation == 28 ? s : d));
    uint32_t result = (uint32_t)to_byte(sa + da - sa * da) << 24;
    for (int i = 0; i < 3; i++) {
        double k = s[i] * sa * (1 - da) + d[i] * da * (1 - sa) + both[i] * sa * da;
        result |= (uint32_t)to_byte(k) << (16 - 8 * i);
    }
    return result;
}

/* Both pixels are premultiplied */
uint32_t composite_pixel(uint32_t src, uint32_t dst, int operation) {
    unsigned sa = src >> 24, da = dst >> 24, s = 255, d = 255 - sa;
    switch (operation) {
    case 0: return 0;                                /* clear */
    case 1: return src;                              /* copy */
    case 3: s = da; d = 0; break;                    /* source in */
    case 4: s = 255 - da; d = 0; break;              /* source out */
    case 5: s = da; break;                           /* source atop */
    case 6: s = 255 - da; d = 255; break;            /* destination over */
    case 7: s = 0; d = sa; break;                    /* destination in */
    case 8: s = 0; break;                            /* destination out */
    case 9: s = 255 - da; d = sa; break;             /* destination atop */
    case 10: s = 255 - da; break;                    /* xor */
    case 13: return add_pixels(src, dst);            /* plus lighter */
    case 11: {                                       /* plus darker: what both lack of white is added */
        int alpha = (int)(sa + da > 255 ? 255 : sa + da);
        uint32_t result = (uint32_t)alpha << 24;
        for (int shift = 0; shift < 24; shift += 8) {
            int k = alpha - (int)(sa - ((src >> shift) & 255)) - (int)(da - ((dst >> shift) & 255));
            if (k > 0) result |= (uint32_t)k << shift;
        }
        return result;
    }
    default:
        if (operation >= 14 && operation <= 28) return blend_pixel(src, dst, operation);
        break;                                       /* source over, highlight */
    }
    return add_pixels(scale_pixel(src, s), scale_pixel(dst, d));
}

/* --- the path --- */

int reserve_points(CGContext *c, int more) {
    if (c->npts + more <= c->apts) return 1;
    int n = c->apts ? c->apts * 2 : 64;
    while (n < c->npts + more) n *= 2;
    Gdiplus::PointF *pts = (Gdiplus::PointF *)realloc((void *)c->pts, (size_t)n * sizeof(*pts));
    if (!pts) return 0;
    c->pts = pts;
    BYTE *types = (BYTE *)realloc(c->types, (size_t)n);
    if (!types) return 0;
    c->types = types;
    c->apts = n;
    return 1;
}

void push_point(CGContext *c, double x, double y, BYTE type) {
    c->pts[c->npts] = Gdiplus::PointF((Gdiplus::REAL)x, (Gdiplus::REAL)y);
    c->types[c->npts] = type;
    c->npts++;
}

void clear_path(CGContext *c) {
    c->npts = 0;
    c->has_current = 0;
    c->need_start = 0;
}

void device_move(CGContext *c, double x, double y) {
    if (!isfinite(x) || !isfinite(y) || !reserve_points(c, 1)) return;
    /* a move right after a move replaces it */
    if (c->npts > 0 && c->types[c->npts - 1] == Gdiplus::PathPointTypeStart) c->npts--;
    push_point(c, x, y, Gdiplus::PathPointTypeStart);
    c->cur_x = c->start_x = x;
    c->cur_y = c->start_y = y;
    c->has_current = 1;
    c->need_start = 0;
}

/* After a close the next segment starts a new figure where the closed one started */
void restart_figure(CGContext *c) {
    if (c->need_start) device_move(c, c->start_x, c->start_y);
}

void device_line(CGContext *c, double x, double y) {
    if (!c->has_current) {
        device_move(c, x, y);
        return;
    }
    restart_figure(c);
    if (!isfinite(x) || !isfinite(y) || !reserve_points(c, 1)) return;
    push_point(c, x, y, Gdiplus::PathPointTypeLine);
    c->cur_x = x;
    c->cur_y = y;
}

void device_curve(CGContext *c, double x1, double y1, double x2, double y2, double x, double y) {
    if (!isfinite(x1) || !isfinite(y1) || !isfinite(x2) || !isfinite(y2) || !isfinite(x) || !isfinite(y)) return;
    if (!c->has_current) device_move(c, x1, y1);
    restart_figure(c);
    if (!reserve_points(c, 3)) return;
    push_point(c, x1, y1, Gdiplus::PathPointTypeBezier);
    push_point(c, x2, y2, Gdiplus::PathPointTypeBezier);
    push_point(c, x, y, Gdiplus::PathPointTypeBezier);
    c->cur_x = x;
    c->cur_y = y;
}

/* The path without a trailing move, for GraphicsPath; 0 when there is nothing to draw */
int usable_points(const CGContext *c) {
    int n = c->npts;
    if (n > 0 && (c->types[n - 1] & Gdiplus::PathPointTypePathTypeMask) == Gdiplus::PathPointTypeStart) n--;
    return n >= 2 ? n : 0;
}

/* --- masks --- */

void release_coverage(Coverage *mask) {
    if (mask && --mask->refs == 0) free(mask);
}

void release_edges(Edges *edges) {
    if (edges && --edges->refs == 0) free(edges);
}

/* Keeps the pixels at the edges of the clip as they are before an operation */
void keep_edges(CGContext *c) {
    Edges *edges = c->cur.edges;
    if (!edges) return;
    c->behind = (uint32_t *)malloc(edges->count * sizeof(uint32_t));
    if (!c->behind) return;
    flush(c);
    const EdgePixel *p = edges->pixels();
    for (size_t i = 0; i < edges->count; i++) c->behind[i] = c->target->px[p[i].at];
}

/* Mixes what was there with what the operation made of it. For every operation this is what a clip with an alpha does. */
void blend_edges(CGContext *c) {
    if (!c->behind) return;
    flush(c);
    Edges *edges = c->cur.edges;
    const EdgePixel *p = edges->pixels();
    for (size_t i = 0; i < edges->count; i++) {
        uint32_t *pixel = c->target->px + p[i].at, before = c->behind[i];
        if (*pixel == before) continue;
        *pixel = add_pixels(scale_pixel(*pixel, p[i].coverage), scale_pixel(before, 255 - p[i].coverage));
    }
    free(c->behind);
    c->behind = NULL;
}

/* How far off the bounds of a clip are, in pixels: with PixelOffsetModeHalf the GDI+ of Windows says that all of a bitmap
   begins at 0.5, 0.5, the one of Wine that it begins at 0, 0. */
float clip_bounds_offset() {
    static float offset = -1;
    if (offset < 0) {
        Gdiplus::Bitmap bitmap(1, 1, PixelFormat32bppRGB);
        Gdiplus::Graphics g(&bitmap);
        Gdiplus::RectF all;
        setup_graphics(&g);
        if (g.GetVisibleClipBounds(&all) != Gdiplus::Ok) return 0;
        offset = all.X > 0 ? all.X : 0;
    }
    return offset;
}

/* The box around what of the clip is within the target, in device space; 0: there is none */
int visible_clip(CGContext *c, Gdiplus::RectF *bounds) {
    set_identity(c->g);
    if (c->g->GetVisibleClipBounds(bounds) != Gdiplus::Ok || !(bounds->Width > 0) || !(bounds->Height > 0)) return 0;
    bounds->Offset(-clip_bounds_offset(), -clip_bounds_offset());
    return 1;
}

/* The pixel bounds of the clip */
int clip_bounds(CGContext *c, int *x0, int *y0, int *x1, int *y1) {
    Gdiplus::RectF bounds;
    if (c->g->IsClipEmpty() || !visible_clip(c, &bounds)) return 0;
    double left = floor(bounds.X), top = floor(bounds.Y);
    double right = ceil(bounds.X + bounds.Width), bottom = ceil(bounds.Y + bounds.Height);
    *x0 = left > 0 ? (int)left : 0;
    *y0 = top > 0 ? (int)top : 0;
    *x1 = right < c->target->w ? (int)right : c->target->w;
    *y1 = bottom < c->target->h ? (int)bottom : c->target->h;
    return *x1 > *x0 && *y1 > *y0;
}

/* Every painting operation is between begin_paint and end_paint. GDI+ has no clip with an alpha: under a mask the
   operation goes into a layer, which end_paint composites through the mask at once. So the target always has everything
   which was drawn, whether a state is saved and restored or not. 0: there is nothing to paint, and no end_paint. */
int begin_paint(CGContext *c) {
    if (!c->cur.mask) {
        keep_edges(c);
        return 1;
    }
    int x0, y0, x1, y1;
    if (!clip_bounds(c, &x0, &y0, &x1, &y1)) return 0;
    CGImage *layer = _cr_image_create((size_t)c->target->w, (size_t)c->target->h);
    Gdiplus::Graphics *g = layer ? new Gdiplus::Graphics(layer->bmp) : NULL;
    if (!g || g->GetLastStatus() != Gdiplus::Ok) {
        delete g;
        _cr_image_release(layer);
        return 0;
    }
    flush(c);
    keep_edges(c);
    setup_graphics(g);
    Gdiplus::Region clip;
    c->g->GetClip(&clip);
    g->SetClip(&clip);
    c->parent = c->target;
    c->parent_g = c->g;
    c->target = layer;
    c->g = g;
    return 1;
}

void end_paint(CGContext *c) {
    if (c->parent) {
        CGImage *layer = c->target, *parent = c->parent;
        Coverage *mask = c->cur.mask;
        flush(c);
        int x0, y0, x1, y1;
        if (clip_bounds(c, &x0, &y0, &x1, &y1)) {
            for (int y = y0; y < y1; y++) {
                const uint32_t *src = layer->px + (size_t)y * layer->row;
                uint32_t *dst = parent->px + (size_t)y * parent->row;
                const BYTE *coverage = mask->at(y);
                for (int x = x0; x < x1; x++) {
                    if (!(src[x] >> 24) || !coverage[x]) continue;
                    uint32_t s = scale_pixel(src[x], coverage[x]);
                    dst[x] = s + scale_pixel(dst[x], 255 - (s >> 24));
                }
            }
        }
        delete c->g;
        _cr_image_release(layer);
        c->target = parent;
        c->g = c->parent_g;
        c->parent = NULL;
        c->parent_g = NULL;
    }
    blend_edges(c);
    painted(c);
}

/* --- painting --- */

/* A colour as it is painted: with the global alpha */
Gdiplus::Color painted_color(const CGContext *c, const double rgba[4]) {
    const double faded[4] = { rgba[0], rgba[1], rgba[2], rgba[3] * c->cur.alpha };
    return to_color(faded);
}

void fill_current(CGContext *c, const double rgba[4], int even_odd) {
    int n = usable_points(c);
    if (!n) return;
    Gdiplus::GraphicsPath path(c->pts, c->types, n, even_odd ? Gdiplus::FillModeAlternate : Gdiplus::FillModeWinding);
    Gdiplus::SolidBrush brush(painted_color(c, rgba));
    if (!begin_paint(c)) return;
    set_identity(c->g);
    c->g->FillPath(&brush, &path);
    end_paint(c);
}

/* One device pixel in user units */
double hairline_width(const Mat &m) {
    Mat inv;
    if (!invert(m, &inv)) return 1.0;
    double w = (hypot(inv.a, inv.b) + hypot(inv.c, inv.d)) / 2.0;
    return w > 0.0 ? w : 1.0;
}

void set_dashes(Gdiplus::Pen *pen, const State &s, double width) {
    /* GDI+ counts dashes in pen widths, and takes a pen thinner than a pixel as one pixel */
    double pixel = hairline_width(s.ctm);
    double unit = width > pixel ? width : pixel;
    Gdiplus::REAL d[CR_MAX_DASH * 2];
    int n = 0;
    double total = 0.0;
    int count = (s.ndash & 1) ? s.ndash * 2 : s.ndash; /* an odd pattern is repeated, so that dashes and gaps alternate */
    for (int i = 0; i < count; i++) {
        double len = s.dash[i % s.ndash] / unit;
        if (len < 0.001) len = 0.001;
        d[n++] = (Gdiplus::REAL)len;
        total += len;
    }
    pen->SetDashPattern(d, n);
    double offset = fmod(s.dash_phase / unit, total);
    if (offset < 0) offset += total;
    pen->SetDashOffset((Gdiplus::REAL)offset);
    pen->SetDashCap(s.cap == 1 ? Gdiplus::DashCapRound : Gdiplus::DashCapFlat);
}

/* GDI+ has no square caps for dashes, and the one of Wine ignores their offset: a path with a figure for each dash, whose
   ends get the caps of the line. NULL when there would be too many. */
Gdiplus::GraphicsPath *dashed_path(const State &s, Gdiplus::GraphicsPath *path) {
    path->Flatten(NULL, (Gdiplus::REAL)(hairline_width(s.ctm) * 0.1));
    int count = path->GetPointCount(), left = 100000; /* dashes */
    double total = 0;
    for (int i = 0; i < s.ndash; i++) total += s.dash[i];
    Gdiplus::PointF *pts = (Gdiplus::PointF *)malloc((size_t)(count + 1) * sizeof(*pts));
    BYTE *types = (BYTE *)malloc((size_t)count + 1);
    Gdiplus::GraphicsPath *dashes = new Gdiplus::GraphicsPath();
    int ok = pts && types && count > 0 && total > 0 && path->GetPathPoints(pts, count) == Gdiplus::Ok
             && path->GetPathTypes(types, count) == Gdiplus::Ok;
    double least = hairline_width(s.ctm) * 1e-3; /* a dash without a length still has caps, and so a direction */
    int start = 0, index = 0, on = 1;
    double rest = 0;
    for (int i = 0; ok && i < count; i++) {
        if ((types[i] & Gdiplus::PathPointTypePathTypeMask) == Gdiplus::PathPointTypeStart) {
            start = i;
            /* each figure begins with the phase; an odd pattern is repeated, so that dashes and gaps alternate */
            double phase = fmod(s.dash_phase, total * (s.ndash & 1 ? 2 : 1));
            if (phase < 0) phase += total * (s.ndash & 1 ? 2 : 1);
            index = 0;
            on = 1;
            while (phase >= s.dash[index] && phase > 0) {
                phase -= s.dash[index];
                index = (index + 1) % s.ndash;
                on = !on;
            }
            rest = s.dash[index] - phase;
            dashes->StartFigure();
        }
        for (int closing = 0; ok && closing < 2; closing++) {
            if (closing ? !(types[i] & Gdiplus::PathPointTypeCloseSubpath) : i == start) continue;
            Gdiplus::PointF p = pts[closing ? i : i - 1], q = pts[closing ? start : i];
            double length = hypot(q.X - p.X, q.Y - p.Y), at = 0;
            if (!(length > 0)) continue;
            double dx = (q.X - p.X) / length, dy = (q.Y - p.Y) / length;
            while (at < length) {
                double to = at + rest < length ? at + rest : length;
                double shown = to - at < least && rest < least ? at + least : to;
                if (on) {
                    dashes->AddLine((Gdiplus::REAL)(p.X + dx * at), (Gdiplus::REAL)(p.Y + dy * at),
                                    (Gdiplus::REAL)(p.X + dx * shown), (Gdiplus::REAL)(p.Y + dy * shown));
                }
                rest -= to - at;
                at = to;
                if (rest > 0) break; /* it goes on in the next segment */
                if (on) dashes->StartFigure();
                index = (index + 1) % s.ndash;
                on = !on;
                rest = s.dash[index];
                if (--left < 0) {
                    ok = 0;
                    break;
                }
            }
        }
    }
    free((void *)pts);
    free(types);
    if (ok) return dashes;
    delete dashes;
    return NULL;
}

/* Under a transform which cannot be inverted the round pen is a line (or a point, which draws nothing): each segment of the
   path, which was made before, covers what the pen passes over. As with CoreGraphics without caps, joins and dashes. */
void stroke_flat(CGContext *c, const double rgba[4], int n) {
    const State &s = c->cur;
    double first = hypot(s.ctm.a, s.ctm.b), second = hypot(s.ctm.c, s.ctm.d), longer = fmax(first, second);
    double length = s.hairline ? 0.0 : hypot(first, second) * s.width / 2;
    if (!(length > 0) || !isfinite(length)) return;
    double px = (first > second ? s.ctm.a : s.ctm.c) / longer * length;
    double py = (first > second ? s.ctm.b : s.ctm.d) / longer * length;
    Gdiplus::GraphicsPath path(c->pts, c->types, n), covered(Gdiplus::FillModeWinding);
    path.Flatten(NULL, 0.1f);
    int count = path.GetPointCount();
    Gdiplus::PointF *pts = (Gdiplus::PointF *)malloc((size_t)(count + 1) * sizeof(*pts));
    BYTE *types = (BYTE *)malloc((size_t)count + 1);
    if (pts && types && count > 0 && path.GetPathPoints(pts, count) == Gdiplus::Ok
        && path.GetPathTypes(types, count) == Gdiplus::Ok) {
        int start = 0;
        for (int i = 0; i < count; i++) {
            if ((types[i] & Gdiplus::PathPointTypePathTypeMask) == Gdiplus::PathPointTypeStart) start = i;
            /* the segment to this point, and the one which closes the figure */
            for (int closing = 0; closing < 2; closing++) {
                if (closing ? !(types[i] & Gdiplus::PathPointTypeCloseSubpath) : i == start) continue;
                Gdiplus::PointF p = pts[closing ? i : i - 1], q = pts[closing ? start : i];
                /* all of them turn the same way, so that they add up where they overlap */
                double turn = (q.X - p.X) * py - (q.Y - p.Y) * px;
                if (turn == 0) continue;
                Gdiplus::REAL x = (Gdiplus::REAL)(turn < 0 ? -px : px), y = (Gdiplus::REAL)(turn < 0 ? -py : py);
                Gdiplus::PointF corners[4] = { Gdiplus::PointF(p.X - x, p.Y - y), Gdiplus::PointF(q.X - x, q.Y - y),
                                               Gdiplus::PointF(q.X + x, q.Y + y), Gdiplus::PointF(p.X + x, p.Y + y) };
                covered.AddPolygon(corners, 4);
            }
        }
        Gdiplus::SolidBrush brush(painted_color(c, rgba));
        if (covered.GetPointCount() > 0 && begin_paint(c)) {
            set_identity(c->g);
            c->g->FillPath(&brush, &covered);
            end_paint(c);
        }
    }
    free((void *)pts);
    free(types);
}

void stroke_current(CGContext *c, const double rgba[4]) {
    int n = usable_points(c);
    if (!n) return;
    const State &s = c->cur;
    Mat inv;
    if (!invert(s.ctm, &inv)) {
        stroke_flat(c, rgba, n);
        return;
    }
    /* GDI+ would draw a line of width 0 one pixel wide; CoreGraphics draws nothing */
    if (!s.hairline && s.width == 0.0) return;
    Gdiplus::PointF *pts = (Gdiplus::PointF *)malloc((size_t)n * sizeof(*pts));
    if (!pts) return;
    for (int i = 0; i < n; i++) {
        double x, y;
        apply(inv, c->pts[i].X, c->pts[i].Y, &x, &y);
        pts[i] = Gdiplus::PointF((Gdiplus::REAL)x, (Gdiplus::REAL)y);
    }
    {
        Gdiplus::GraphicsPath path(pts, c->types, n);
        double width = s.hairline ? hairline_width(s.ctm) : s.width;
        Gdiplus::Pen pen(painted_color(c, rgba), (Gdiplus::REAL)width);
        Gdiplus::LineCap cap = s.cap == 1 ? Gdiplus::LineCapRound
                               : s.cap == 2 ? Gdiplus::LineCapSquare : Gdiplus::LineCapFlat;
        pen.SetLineCap(cap, cap, s.cap == 1 ? Gdiplus::DashCapRound : Gdiplus::DashCapFlat);
        /* MiterClipped bevels a join beyond the limit, as CoreGraphics does */
        pen.SetLineJoin(s.join == 1 ? Gdiplus::LineJoinRound
                        : s.join == 2 ? Gdiplus::LineJoinBevel : Gdiplus::LineJoinMiterClipped);
        pen.SetMiterLimit((Gdiplus::REAL)s.miter);
        Gdiplus::GraphicsPath *dashes = s.ndash > 0 && (s.cap == 2 || s.dash_phase != 0.0) ? dashed_path(s, &path) : NULL;
        if (s.ndash > 0 && !dashes) set_dashes(&pen, s, width);
        if (begin_paint(c)) {
            if (set_transform(c->g, s.ctm)) {
                c->g->DrawPath(&pen, dashes ? dashes : &path);
                set_identity(c->g);
            }
            end_paint(c);
        }
        delete dashes;
    }
    free((void *)pts);
}

/* The source pixel of each device pixel from `first` on, along one axis (device = scale * source + offset): the one
   under its centre, the earlier one when the centre is between two, as CoreGraphics takes it */
void sample_axis(int *source, int count, int first, double scale, double offset, int size) {
    for (int i = 0; i < count; i++) {
        double u = (first + i + 0.5 - offset) / scale;
        int s = (int)ceil(u - 1e-7) - 1;
        source[i] = s < 0 ? 0 : (s >= size ? size - 1 : s);
    }
}

/* The device pixels of one axis of the target whose centres the image covers */
int covered(double scale, double offset, int size, int target, int *first) {
    double a = offset, b = offset + scale * size;
    double lo = ceil(fmin(a, b) - 0.5), hi = ceil(fmax(a, b) - 0.5);
    if (lo < 0) lo = 0;
    if (hi > target) hi = target;
    *first = (int)lo;
    return hi > lo ? (int)(hi - lo) : 0;
}

void draw_bitmap(CGContext *c, CGImage *image, const Mat &m, double alpha, int margin = 0);

/* Without interpolation GDI+ picks other pixels than CoreGraphics does: the scaled picture is made here, and drawn
   pixel for pixel */
void draw_nearest(CGContext *c, CGImage *image, const Mat &m, double alpha, int margin) {
    int left, top;
    int w = covered(m.a, m.tx, image->w, c->target->w, &left);
    int h = covered(m.d, m.ty, image->h, c->target->h, &top);
    if (margin) { /* the pixels which the edges only touch too */
        int right = left + w < c->target->w ? left + w + 1 : left + w;
        int bottom = top + h < c->target->h ? top + h + 1 : top + h;
        if (left > 0) left--;
        if (top > 0) top--;
        w = right - left;
        h = bottom - top;
    }
    if (!w || !h) return;
    CGImage *scaled = _cr_image_create((size_t)w, (size_t)h);
    int *xs = (int *)malloc((size_t)(w + h) * sizeof(*xs));
    if (scaled && xs) {
        int *ys = xs + w;
        sample_axis(xs, w, left, m.a, m.tx, image->w);
        sample_axis(ys, h, top, m.d, m.ty, image->h);
        for (int y = 0; y < h; y++) {
            const uint32_t *src = image->px + (size_t)ys[y] * image->row;
            uint32_t *dst = scaled->px + (size_t)y * scaled->row;
            for (int x = 0; x < w; x++) dst[x] = src[xs[x]];
        }
        Mat place = {1, 0, 0, 1, (double)left, (double)top};
        draw_bitmap(c, scaled, place, alpha);
        flush(c);
    }
    free(xs);
    _cr_image_release(scaled);
}

/* Draws the image with its pixels mapped to the device by m, its opacity multiplied with the global alpha. With a margin
   the picture goes on (mirrored) for a few device pixels beyond its edges, so that these are not soft: the caller cuts it
   off. */
void draw_bitmap(CGContext *c, CGImage *image, const Mat &m, double alpha, int margin) {
    if (!image || !(alpha * c->cur.alpha > 0.0)) return;
    int exact = m.a == 1.0 && m.d == 1.0 && m.b == 0.0 && m.c == 0.0 && m.tx == floor(m.tx) && m.ty == floor(m.ty);
    if (!exact && c->cur.interpolation == 1 && m.b == 0.0 && m.c == 0.0 && m.a != 0.0 && m.d != 0.0) {
        draw_nearest(c, image, m, alpha, margin);
        return;
    }
    if (m.b == 0.0 && m.c == 0.0 && (m.a < 0.0 || m.d < 0.0)) {
        /* GDI+ would move a mirrored picture by a pixel: one with its pixels the other way around is drawn */
        CGImage *turned = _cr_image_create((size_t)image->w, (size_t)image->h);
        if (!turned) return;
        turned->opaque = image->opaque;
        for (int y = 0; y < image->h; y++) {
            const uint32_t *src = image->px + (size_t)(m.d < 0.0 ? image->h - 1 - y : y) * image->row;
            uint32_t *dst = turned->px + (size_t)y * turned->row;
            for (int x = 0; x < image->w; x++) dst[x] = src[m.a < 0.0 ? image->w - 1 - x : x];
        }
        Mat place = m;
        if (m.a < 0.0) {
            place.a = -m.a;
            place.tx += m.a * image->w;
        }
        if (m.d < 0.0) {
            place.d = -m.d;
            place.ty += m.d * image->h;
        }
        draw_bitmap(c, turned, place, alpha, margin);
        flush(c);
        _cr_image_release(turned);
        return;
    }
    alpha *= c->cur.alpha;
    if (!begin_paint(c)) return;
    if (!set_transform(c->g, m)) {
        end_paint(c);
        return;
    }
    Gdiplus::ImageAttributes attributes;
    /* without it the edges of a scaled picture blend with transparency */
    attributes.SetWrapMode(Gdiplus::WrapModeTileFlipXY);
    if (alpha < 1.0) {
        Gdiplus::ColorMatrix matrix = {{{1, 0, 0, 0, 0},
                                        {0, 1, 0, 0, 0},
                                        {0, 0, 1, 0, 0},
                                        {0, 0, 0, (Gdiplus::REAL)alpha, 0},
                                        {0, 0, 0, 0, 1}}};
        attributes.SetColorMatrix(&matrix);
    }
    int quality = c->cur.interpolation;
    c->g->SetInterpolationMode(exact || quality == 1   ? Gdiplus::InterpolationModeNearestNeighbor
                               : quality == 2          ? Gdiplus::InterpolationModeBilinear
                                                       : Gdiplus::InterpolationModeHighQualityBilinear);
    double across = 0, down = 0;
    if (margin) {
        across = ceil(2 / hypot(m.a, m.b));
        down = ceil(2 / hypot(m.c, m.d));
    }
    Gdiplus::RectF dst((Gdiplus::REAL)-across, (Gdiplus::REAL)-down, (Gdiplus::REAL)(image->w + 2 * across),
                       (Gdiplus::REAL)(image->h + 2 * down));
    /* a bitmap of its own over the same pixels: other threads may draw this image now, and a GDI+ object is busy for
       all but one of them */
    Gdiplus::Bitmap source(image->w, image->h, (INT)image->row * 4, PixelFormat32bppPARGB, (BYTE *)image->px);
    c->g->DrawImage(&source, dst, dst.X, dst.Y, dst.Width, dst.Height, Gdiplus::UnitPixel, &attributes);
    set_identity(c->g);
    end_paint(c);
}

} // namespace

extern "C" {

struct CGImage *_cr_image_create(size_t width, size_t height) {
    if (!width || !height || width > CR_MAX_SIDE || height > CR_MAX_SIDE || !ensure_gdiplus()) return NULL;
    CGImage *image = (CGImage *)calloc(1, sizeof(*image));
    if (!image) return NULL;
    image->refs = 1;
    image->w = (int)width;
    image->h = (int)height;
    image->row = width;
    BITMAPINFO info;
    memset(&info, 0, sizeof(info));
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = image->w;
    info.bmiHeader.biHeight = -image->h; /* top down */
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void *bits = NULL;
    image->dib = CreateDIBSection(NULL, &info, DIB_RGB_COLORS, &bits, NULL, 0); /* zeroed: transparent */
    if (image->dib) {
        image->px = (uint32_t *)bits;
        image->bmp = new Gdiplus::Bitmap(image->w, image->h, image->w * 4, PixelFormat32bppPARGB, (BYTE *)bits);
    }
    if (!image->bmp || image->bmp->GetLastStatus() != Gdiplus::Ok) {
        _cr_image_release(image);
        return NULL;
    }
    return image;
}

struct CGImage *_cr_image_create_opaque(size_t width, size_t height) {
    CGImage *image = _cr_image_create(width, height);
    if (!image) return NULL;
    /* the same pixels seen as 32bppRGB: GDI+ draws ClearType text into such a bitmap (not into one with alpha) */
    Gdiplus::Bitmap *rgb = new Gdiplus::Bitmap(image->w, image->h, image->w * 4, PixelFormat32bppRGB,
                                               (BYTE *)image->px);
    if (!rgb || rgb->GetLastStatus() != Gdiplus::Ok) {
        delete rgb;
        return image; /* a plain one: text is smoothed in grey */
    }
    delete image->bmp;
    image->bmp = rgb;
    image->opaque = 1;
    for (size_t i = 0; i < (size_t)image->w * (size_t)image->h; i++) image->px[i] = 0xFF000000u;
    return image;
}

void _cr_image_fix_alpha(struct CGImage *image) {
    if (!image || !image->opaque || !image->px) return;
    GdiFlush();
    for (int y = 0; y < image->h; y++) {
        uint32_t *row = image->px + (size_t)y * image->row;
        for (int x = 0; x < image->w; x++) row[x] |= 0xFF000000u;
    }
}

int _cr_gfx_target_opaque(struct CGContext *c) {
    return c && c->target && c->target->opaque;
}

struct CGImage *_cr_image_create_over(void *data, size_t width, size_t height, size_t stride, int opaque) {
    if (!width || !height || width > CR_MAX_SIDE || height > CR_MAX_SIDE || !ensure_gdiplus()) return NULL;
    CGImage *image = (CGImage *)calloc(1, sizeof(*image));
    if (!image) return NULL;
    image->refs = 1;
    image->w = (int)width;
    image->h = (int)height;
    image->row = stride / 4;
    image->external = 1;
    image->opaque = opaque;
    if (!data) data = image->memory = calloc(height, stride);
    if (data) {
        image->px = (uint32_t *)data;
        image->bmp = new Gdiplus::Bitmap(image->w, image->h, (INT)stride,
                                         opaque ? PixelFormat32bppRGB : PixelFormat32bppPARGB, (BYTE *)data);
    }
    if (!image->bmp || image->bmp->GetLastStatus() != Gdiplus::Ok) {
        _cr_image_release(image);
        return NULL;
    }
    return image;
}

struct CGImage *_cr_image_copy(struct CGImage *image) {
    if (!image) return NULL;
    CGImage *copy = _cr_image_create((size_t)image->w, (size_t)image->h);
    if (!copy) return NULL;
    GdiFlush();
    uint32_t alpha = image->opaque ? 0xFF000000u : 0;
    for (int y = 0; y < image->h; y++) {
        const uint32_t *src = image->px + (size_t)y * image->row;
        uint32_t *dst = copy->px + (size_t)y * copy->row;
        for (int x = 0; x < image->w; x++) dst[x] = src[x] | alpha;
    }
    return copy;
}

struct CGImage *_cr_image_retain(struct CGImage *image) {
    if (image) InterlockedIncrement(&image->refs);
    return image;
}

void _cr_image_release(struct CGImage *image) {
    if (!image || InterlockedDecrement(&image->refs) > 0) return;
    delete image->bmp;
    if (image->dib) DeleteObject(image->dib);
    free(image->memory);
    free(image);
}

size_t _cr_image_width(struct CGImage *image) {
    return image ? (size_t)image->w : 0;
}

size_t _cr_image_height(struct CGImage *image) {
    return image ? (size_t)image->h : 0;
}

unsigned char *_cr_image_pixels(struct CGImage *image, size_t *stride) {
    if (!image) return NULL;
    GdiFlush();
    if (stride) *stride = image->row * 4;
    return (unsigned char *)image->px;
}

void *_cr_image_hbitmap(struct CGImage *image) {
    return image ? image->dib : NULL;
}

struct CGImage *_cr_image_decode(const void *bytes, size_t length) {
    if (!bytes || !length || length > 0x7fffffff || !ensure_gdiplus()) return NULL;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, length);
    if (!memory) return NULL;
    void *p = GlobalLock(memory);
    if (!p) {
        GlobalFree(memory);
        return NULL;
    }
    memcpy(p, bytes, length);
    GlobalUnlock(memory);
    IStream *stream = NULL;
    if (FAILED(CreateStreamOnHGlobal(memory, TRUE, &stream))) {
        GlobalFree(memory);
        return NULL;
    }
    CGImage *image = NULL;
    {
        Gdiplus::Bitmap source(stream);
        if (source.GetLastStatus() == Gdiplus::Ok) {
            UINT w = source.GetWidth(), h = source.GetHeight();
            image = _cr_image_create(w, h);
            if (image) {
                Gdiplus::Rect rect(0, 0, (INT)w, (INT)h);
                Gdiplus::BitmapData data;
                memset((void *)&data, 0, sizeof(data));
                data.Width = w;
                data.Height = h;
                data.Stride = (INT)w * 4;
                data.PixelFormat = PixelFormat32bppPARGB;
                data.Scan0 = image->px;
                if (source.LockBits(&rect, Gdiplus::ImageLockModeRead | Gdiplus::ImageLockModeUserInputBuf,
                                    PixelFormat32bppPARGB, &data) == Gdiplus::Ok) {
                    source.UnlockBits(&data);
                } else {
                    _cr_image_release(image);
                    image = NULL;
                }
            }
        }
    }
    stream->Release();
    return image;
}

/* What a copy of a state holds */
static void retain_state(State &s) {
    if (s.mask) s.mask->refs++;
    if (s.edges) s.edges->refs++;
    if (s.fill.tile) _cr_image_retain(s.fill.tile);
    if (s.stroke.tile) _cr_image_retain(s.stroke.tile);
}

static void release_state(State &s) {
    release_coverage(s.mask);
    release_edges(s.edges);
    if (s.fill.tile) _cr_image_release(s.fill.tile);
    if (s.stroke.tile) _cr_image_release(s.stroke.tile);
}

struct CGContext *_cr_gfx_create(struct CGImage *target) {
    if (!target) return NULL;
    CGContext *c = (CGContext *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    c->refs = 1;
    c->g = new Gdiplus::Graphics(target->bmp);
    if (!c->g || c->g->GetLastStatus() != Gdiplus::Ok) {
        delete c->g;
        free(c);
        return NULL;
    }
    setup_graphics(c->g);
    c->target = _cr_image_retain(target);
    State &s = c->cur;
    s.fill.rgba[3] = s.stroke.rgba[3] = 1.0; /* black */
    s.alpha = 1.0;
    s.width = 1.0;
    s.miter = 10.0;
    s.ctm.a = s.ctm.d = 1.0;
    s.base = s.ctm;
    return c;
}

struct CGContext *_cr_gfx_retain(struct CGContext *c) {
    if (c) InterlockedIncrement(&c->refs);
    return c;
}

void _cr_gfx_release(struct CGContext *c) {
    if (!c || InterlockedDecrement(&c->refs) > 0) return;
    while (c->group) _cr_gfx_end_group(c, 1.0);
    flush(c);
    delete c->g;
    _cr_image_release(c->target);
    release_state(c->cur);
    for (int i = 0; i < c->sp; i++) release_state(c->stack[i].state);
    free(c->stack);
    free((void *)c->pts);
    free(c->types);
    free(c);
}

struct CGImage *_cr_gfx_target(struct CGContext *c) {
    if (!c) return NULL;
    flush(c);
    return c->target;
}

void _cr_gfx_save(struct CGContext *c) {
    if (!c) return;
    if (c->sp == c->cap) {
        int n = c->cap ? c->cap * 2 : 8;
        Saved *stack = (Saved *)realloc((void *)c->stack, (size_t)n * sizeof(*stack));
        if (!stack) return;
        c->stack = stack;
        c->cap = n;
    }
    c->stack[c->sp].state = c->cur;
    retain_state(c->cur);
    c->stack[c->sp].token = c->g->Save();
    c->sp++;
}

void _cr_gfx_restore(struct CGContext *c) {
    if (!c || c->sp <= (c->group ? c->group->sp : 0)) return;
    release_state(c->cur);
    c->sp--;
    c->cur = c->stack[c->sp].state;
    c->g->Restore(c->stack[c->sp].token);
}

/* The group is drawn into an image as big as the target, so that the transform stays. The clip is only there to save time:
   its soft edges and the mask count when the group is painted. */
void _cr_gfx_begin_group(struct CGContext *c) {
    if (!c) return;
    Group *group = (Group *)calloc(1, sizeof(*group));
    if (!group) return;
    int depth = c->sp;
    _cr_gfx_save(c);
    if (c->sp == depth) {
        free(group);
        return;
    }
    group->sp = c->sp;
    group->outer = c->group;
    c->group = group;
    CGImage *layer = _cr_image_create((size_t)c->target->w, (size_t)c->target->h);
    Gdiplus::Graphics *g = layer ? new Gdiplus::Graphics(layer->bmp) : NULL;
    if (!g || g->GetLastStatus() != Gdiplus::Ok) {
        delete g;
        _cr_image_release(layer);
        return;
    }
    flush(c);
    setup_graphics(g);
    Gdiplus::Region clip;
    set_identity(c->g);
    c->g->GetClip(&clip);
    g->SetClip(&clip);
    group->target = c->target;
    group->g = c->g;
    c->target = layer;
    c->g = g;
    release_coverage(c->cur.mask);
    release_edges(c->cur.edges);
    c->cur.mask = NULL;
    c->cur.edges = NULL;
    c->cur.alpha = 1.0;
}

void _cr_gfx_end_group(struct CGContext *c, double alpha) {
    Group *group = c ? c->group : NULL;
    if (!group) return;
    while (c->sp > group->sp) _cr_gfx_restore(c);
    CGImage *layer = NULL;
    if (group->target) {
        flush(c);
        layer = c->target;
        delete c->g;
        c->target = group->target;
        c->g = group->g;
    }
    c->group = group->outer;
    free(group);
    _cr_gfx_restore(c);
    if (!layer) return;
    Mat place = {1, 0, 0, 1, 0, 0};
    draw_bitmap(c, layer, place, alpha);
    flush(c);
    _cr_image_release(layer);
}

void _cr_gfx_translate(struct CGContext *c, double tx, double ty) {
    if (!c) return;
    Mat &m = c->cur.ctm;
    m.tx += m.a * tx + m.c * ty;
    m.ty += m.b * tx + m.d * ty;
}

void _cr_gfx_scale(struct CGContext *c, double sx, double sy) {
    if (!c) return;
    Mat &m = c->cur.ctm;
    m.a *= sx;
    m.b *= sx;
    m.c *= sy;
    m.d *= sy;
}

void _cr_gfx_concat(struct CGContext *c, const double t[6]) {
    if (!c) return;
    const Mat m = c->cur.ctm;
    Mat &r = c->cur.ctm;
    r.a = m.a * t[0] + m.c * t[1];
    r.b = m.b * t[0] + m.d * t[1];
    r.c = m.a * t[2] + m.c * t[3];
    r.d = m.b * t[2] + m.d * t[3];
    r.tx = m.a * t[4] + m.c * t[5] + m.tx;
    r.ty = m.b * t[4] + m.d * t[5] + m.ty;
}

void _cr_gfx_get_ctm(struct CGContext *c, double t[6]) {
    Mat m = {1, 0, 0, 1, 0, 0};
    if (c) m = c->cur.ctm;
    t[0] = m.a;
    t[1] = m.b;
    t[2] = m.c;
    t[3] = m.d;
    t[4] = m.tx;
    t[5] = m.ty;
}

void _cr_gfx_set_ctm(struct CGContext *c, const double t[6]) {
    if (!c) return;
    Mat m = {t[0], t[1], t[2], t[3], t[4], t[5]};
    c->cur.ctm = m;
}

int _cr_gfx_is_flipped(struct CGContext *c) {
    if (!c) return 0;
    return c->cur.orientation ? c->cur.orientation > 0 : c->cur.ctm.d > 0.0;
}

void _cr_gfx_set_flipped(struct CGContext *c, int flipped) {
    if (!c) return;
    c->cur.orientation = flipped ? 1 : -1;
    c->cur.base = c->cur.ctm;
}

double _cr_gfx_pixel_scale(struct CGContext *c) {
    if (!c) return 1.0;
    const Mat &m = c->cur.ctm;
    return sqrt(fabs(m.a * m.d - m.b * m.c));
}

/* Whether the path has only horizontal and vertical lines between whole pixels: such a clip has no partial pixels */
static int on_pixels(const CGContext *c, int n) {
    int start = 0;
    for (int i = 0; i < n; i++) {
        int type = c->types[i] & Gdiplus::PathPointTypePathTypeMask;
        if (type == Gdiplus::PathPointTypeBezier) return 0;
        if (type == Gdiplus::PathPointTypeStart) start = i;
        const Gdiplus::PointF &p = c->pts[i], &before = c->pts[i > start ? i - 1 : i], &first = c->pts[start];
        if (fabs(p.X - floor(p.X + 0.5)) > 1e-3 || fabs(p.Y - floor(p.Y + 0.5)) > 1e-3) return 0;
        if (fabs(p.X - before.X) > 1e-3 && fabs(p.Y - before.Y) > 1e-3) return 0;
        /* a figure is closed by a line to its start */
        int last = i + 1 == n || (c->types[i + 1] & Gdiplus::PathPointTypePathTypeMask) == Gdiplus::PathPointTypeStart;
        if (last && fabs(p.X - first.X) > 1e-3 && fabs(p.Y - first.Y) > 1e-3) return 0;
    }
    return 1;
}

/* A region of GDI+ takes a pixel or leaves it. This one takes each pixel which the path touches, and the ones it covers in
   part go to the edges of the state. 0 when that is not possible. */
static int clip_smoothly(CGContext *c, const Gdiplus::GraphicsPath &path) {
    int x0, y0, x1, y1;
    Gdiplus::RectF bounds;
    if (!clip_bounds(c, &x0, &y0, &x1, &y1) || path.GetBounds(&bounds) != Gdiplus::Ok) return 0;
    double left = floor(bounds.X), top = floor(bounds.Y);
    double right = ceil((double)bounds.X + bounds.Width), bottom = ceil((double)bounds.Y + bounds.Height);
    if (left > x0) x0 = (int)fmin(left, x1);
    if (top > y0) y0 = (int)fmin(top, y1);
    if (right < x1) x1 = (int)fmax(right, x0);
    if (bottom < y1) y1 = (int)fmax(bottom, y0);
    if (x1 <= x0 || y1 <= y0) return 0;
    int w = x1 - x0, h = y1 - y0;
    CGImage *shape = _cr_image_create((size_t)w, (size_t)h);
    if (!shape) return 0;
    {
        Gdiplus::Graphics g(shape->bmp);
        setup_graphics(&g);
        g.TranslateTransform((Gdiplus::REAL)-x0, (Gdiplus::REAL)-y0);
        Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
        g.FillPath(&white, &path);
        g.Flush(Gdiplus::FlushIntentionSync);
    }
    /* count, then fill in: the runs of touched pixels and the partial ones */
    size_t partial = 0, runs = 0;
    for (int y = 0; y < h; y++) {
        const uint32_t *row = shape->px + (size_t)y * shape->row;
        unsigned before = 0;
        for (int x = 0; x < w; x++) {
            unsigned k = row[x] >> 24;
            partial += k > 0 && k < 255;
            runs += k && !before;
            before = k;
        }
    }
    Edges *old = c->cur.edges;
    size_t room = partial + (old ? old->count : 0);
    RGNDATA *data = runs ? (RGNDATA *)calloc(1, sizeof(RGNDATAHEADER) + runs * sizeof(RECT)) : NULL;
    Edges *edges = room ? (Edges *)malloc(sizeof(Edges) + room * sizeof(EdgePixel)) : NULL;
    int ok = data && (edges || !room);
    if (ok) {
        RECT *rects = (RECT *)data->Buffer;
        DWORD count = 0;
        for (int y = 0; y < h; y++) {
            const uint32_t *row = shape->px + (size_t)y * shape->row;
            DWORD first = count;
            for (int x = 0; x < w; x++) {
                if (!(row[x] >> 24)) continue;
                int from = x;
                while (x < w && row[x] >> 24) x++;
                SetRect(&rects[count++], x0 + from, y0 + y, x0 + x, y0 + y + 1);
            }
            /* a row with the same single run as the one above makes it higher */
            if (count == first + 1 && first > 0) {
                RECT *above = &rects[first - 1], *here = &rects[first];
                if (above->left == here->left && above->right == here->right && above->bottom == here->top
                    && (first == 1 || rects[first - 2].top != above->top)) {
                    above->bottom = here->bottom;
                    count--;
                }
            }
        }
        data->rdh.dwSize = sizeof(data->rdh);
        data->rdh.iType = RDH_RECTANGLES;
        data->rdh.nCount = count;
        data->rdh.nRgnSize = count * (DWORD)sizeof(RECT);
        SetRect(&data->rdh.rcBound, x0, y0, x1, y1);
        HRGN region = ExtCreateRegion(NULL, (DWORD)sizeof(RGNDATAHEADER) + data->rdh.nRgnSize, data);
        ok = region && c->g->SetClip(region, Gdiplus::CombineModeIntersect) == Gdiplus::Ok;
        if (region) DeleteObject(region);
    }
    if (ok) {
        size_t count = 0;
        EdgePixel *out = edges ? edges->pixels() : NULL;
        /* the edges of the clip before, as far as they are in the new one */
        for (size_t i = 0; old && i < old->count; i++) {
            EdgePixel p = old->pixels()[i];
            int x = (int)(p.at % c->target->row) - x0, y = (int)(p.at / c->target->row) - y0;
            if (x < 0 || y < 0 || x >= w || y >= h) continue;
            uint32_t *there = shape->px + (size_t)y * shape->row + x;
            p.coverage = (p.coverage * (*there >> 24) + 127) / 255;
            if (*there >> 24) out[count++] = p;
            *there = 0; /* done */
        }
        for (int y = 0; y < h; y++) {
            const uint32_t *row = shape->px + (size_t)y * shape->row;
            for (int x = 0; x < w; x++) {
                unsigned k = row[x] >> 24;
                if (!k || k == 255) continue;
                out[count].at = (uint32_t)((size_t)(y0 + y) * c->target->row + (size_t)(x0 + x));
                out[count++].coverage = k;
            }
        }
        if (count) {
            edges->refs = 1;
            edges->count = count;
        } else {
            free(edges);
            edges = NULL;
        }
        release_edges(old);
        c->cur.edges = edges;
    } else {
        free(edges);
    }
    free(data);
    _cr_image_release(shape);
    return ok;
}

void _cr_gfx_clip_path(struct CGContext *c, int even_odd) {
    if (!c) return;
    set_identity(c->g);
    int n = usable_points(c);
    if (n) {
        Gdiplus::GraphicsPath path(c->pts, c->types, n,
                                   even_odd ? Gdiplus::FillModeAlternate : Gdiplus::FillModeWinding);
        if (on_pixels(c, n) || !clip_smoothly(c, path)) c->g->SetClip(&path, Gdiplus::CombineModeIntersect);
    } else {
        Gdiplus::Region nothing;
        nothing.MakeEmpty();
        c->g->SetClip(&nothing, Gdiplus::CombineModeIntersect);
    }
    clear_path(c);
}

void _cr_gfx_clip_rect(struct CGContext *c, double x, double y, double w, double h) {
    if (!c) return;
    const Mat &m = c->cur.ctm;
    if (c->npts == 0 && m.b == 0.0 && m.c == 0.0) {
        double x0, y0, x1, y1;
        apply(m, x, y, &x0, &y0);
        apply(m, x + w, y + h, &x1, &y1);
        Gdiplus::RectF rect((Gdiplus::REAL)fmin(x0, x1), (Gdiplus::REAL)fmin(y0, y1), (Gdiplus::REAL)fabs(x1 - x0),
                            (Gdiplus::REAL)fabs(y1 - y0));
        set_identity(c->g);
        if (rect.Width > 0 && rect.Height > 0) {
            c->g->SetClip(rect, Gdiplus::CombineModeIntersect);
            clear_path(c);
            return;
        }
    }
    _cr_gfx_add_rect(c, x, y, w, h);
    _cr_gfx_clip_path(c, 0);
}

int _cr_gfx_clip_bounds(struct CGContext *c, double out[4]) {
    if (!c) return 0;
    /* the clip is kept in device space; the visible bounds are the clip within the target */
    Gdiplus::RectF dev;
    if (!visible_clip(c, &dev)) return 0;
    Mat back;
    /* without a way back to user space the box is in the space which the drawing started with, as in CoreGraphics */
    if (!invert(c->cur.ctm, &back) && !invert(c->cur.base, &back)) return 0;
    double xs[4], ys[4];
    apply(back, dev.X, dev.Y, &xs[0], &ys[0]);
    apply(back, dev.X + dev.Width, dev.Y, &xs[1], &ys[1]);
    apply(back, dev.X, dev.Y + dev.Height, &xs[2], &ys[2]);
    apply(back, dev.X + dev.Width, dev.Y + dev.Height, &xs[3], &ys[3]);
    double x0 = xs[0], x1 = xs[0], y0 = ys[0], y1 = ys[0];
    for (int i = 1; i < 4; i++) {
        x0 = fmin(x0, xs[i]);
        x1 = fmax(x1, xs[i]);
        y0 = fmin(y0, ys[i]);
        y1 = fmax(y1, ys[i]);
    }
    out[0] = x0;
    out[1] = y0;
    out[2] = x1 - x0;
    out[3] = y1 - y0;
    return 1;
}

void _cr_gfx_clip_mask(struct CGContext *c, double x, double y, double w, double h, struct CGImage *mask) {
    if (!c || !mask) return;
    clear_path(c); /* used up, as by the other clips */
    Mat to_user;
    if (!(w > 0) || !(h > 0) || !invert(c->cur.ctm, &to_user)) {
        _cr_gfx_clip_path(c, 0); /* nothing is left */
        return;
    }
    /* nothing is visible outside of the rectangle: the pixels it touches */
    double left = INFINITY, top = INFINITY, right = -INFINITY, bottom = -INFINITY;
    for (int i = 0; i < 4; i++) {
        double dx, dy;
        apply(c->cur.ctm, x + (i & 1 ? w : 0), y + (i & 2 ? h : 0), &dx, &dy);
        left = fmin(left, dx);
        right = fmax(right, dx);
        top = fmin(top, dy);
        bottom = fmax(bottom, dy);
    }
    left = fmax(floor(left + 1e-6), 0);
    top = fmax(floor(top + 1e-6), 0);
    right = fmin(ceil(right - 1e-6), c->target->w);
    bottom = fmin(ceil(bottom - 1e-6), c->target->h);
    if (!(right > left) || !(bottom > top)) {
        _cr_gfx_clip_path(c, 0);
        return;
    }
    Coverage *all = (Coverage *)calloc(1, sizeof(*all) + (size_t)c->target->w * (size_t)c->target->h);
    if (!all) return;
    all->refs = 1;
    all->w = c->target->w;
    all->h = c->target->h;
    GdiFlush();
    for (int py = (int)top; py < (int)bottom; py++) {
        BYTE *row = all->at(py);
        const BYTE *before = c->cur.mask ? c->cur.mask->at(py) : NULL;
        for (int px = (int)left; px < (int)right; px++) {
            double ux, uy;
            apply(to_user, px + 0.5, py + 0.5, &ux, &uy);
            /* the first row of the mask is at the far end of the rectangle */
            double u = (ux - x) / w * mask->w, v = (y + h - uy) / h * mask->h;
            if (u < 0 || v < 0 || u >= mask->w || v >= mask->h) continue;
            unsigned k = mask->opaque ? 255 : mask->px[(size_t)(int)v * mask->row + (size_t)(int)u] >> 24;
            row[px] = (BYTE)(before ? (k * before[px] + 127) / 255 : k);
        }
    }
    release_coverage(c->cur.mask);
    c->cur.mask = all;
    set_identity(c->g);
    c->g->SetClip(Gdiplus::RectF((Gdiplus::REAL)left, (Gdiplus::REAL)top, (Gdiplus::REAL)(right - left),
                                 (Gdiplus::REAL)(bottom - top)), Gdiplus::CombineModeIntersect);
}

void _cr_gfx_set_color(struct CGContext *c, int stroke, const double rgba[4]) {
    if (!c) return;
    Colour &colour = stroke ? c->cur.stroke : c->cur.fill;
    if (colour.tile) _cr_image_release(colour.tile);
    colour.tile = NULL;
    colour.is_pattern = 0;
    memcpy(colour.rgba, rgba, sizeof(colour.rgba));
}

void _cr_gfx_set_pattern(struct CGContext *c, int stroke, struct CGImage *tile, const double place[6]) {
    if (!c) return;
    Colour &colour = stroke ? c->cur.stroke : c->cur.fill;
    CGImage *before = colour.tile;
    colour.tile = tile ? _cr_image_retain(tile) : NULL;
    colour.is_pattern = 1;
    memcpy(colour.place, place, sizeof(colour.place));
    if (before) _cr_image_release(before);
}

void _cr_gfx_set_alpha(struct CGContext *c, double alpha) {
    if (c) c->cur.alpha = alpha < 0.0 ? 0.0 : (alpha > 1.0 ? 1.0 : alpha);
}

void _cr_gfx_set_interpolation(struct CGContext *c, int quality) {
    if (c) c->cur.interpolation = quality;
}

void _cr_gfx_set_text_flags(struct CGContext *c, int flags) {
    if (c) c->cur.text_flags = flags;
}

int _cr_gfx_text_flags(struct CGContext *c) {
    return c ? c->cur.text_flags : 0;
}

double _cr_gfx_alpha(struct CGContext *c) {
    return c ? c->cur.alpha : 1.0;
}

void _cr_gfx_set_line_width(struct CGContext *c, double width) {
    if (!c || !(width >= 0.0) || !isfinite(width)) return; /* a negative width changes nothing */
    c->cur.hairline = 0;
    c->cur.width = width;
}

void _cr_gfx_set_hairline(struct CGContext *c) {
    if (c) c->cur.hairline = 1;
}

void _cr_gfx_set_line_cap(struct CGContext *c, int cap) {
    if (c) c->cur.cap = cap;
}

void _cr_gfx_set_line_join(struct CGContext *c, int join) {
    if (c) c->cur.join = join;
}

void _cr_gfx_set_miter_limit(struct CGContext *c, double limit) {
    if (c && limit >= 1.0) c->cur.miter = limit;
}

void _cr_gfx_set_dash(struct CGContext *c, double phase, const double *lengths, size_t count) {
    if (!c) return;
    double sum = 0.0;
    int ok = lengths && count > 0 && count < 1024;
    for (size_t i = 0; ok && i < count; i++) {
        if (!(lengths[i] >= 0.0)) ok = 0;
        sum += lengths[i];
    }
    if (!ok || !(sum > 0.0)) {
        c->cur.ndash = 0;
        return;
    }
    if (count > CR_MAX_DASH) count = CR_MAX_DASH;
    memcpy(c->cur.dash, lengths, count * sizeof(double));
    c->cur.ndash = (int)count;
    c->cur.dash_phase = isfinite(phase) ? phase : 0.0;
}

void _cr_gfx_begin_path(struct CGContext *c) {
    if (c) clear_path(c);
}

void _cr_gfx_move_to(struct CGContext *c, double x, double y) {
    if (!c) return;
    double dx, dy;
    apply(c->cur.ctm, x, y, &dx, &dy);
    device_move(c, dx, dy);
}

void _cr_gfx_line_to(struct CGContext *c, double x, double y) {
    if (!c) return;
    double dx, dy;
    apply(c->cur.ctm, x, y, &dx, &dy);
    device_line(c, dx, dy);
}

void _cr_gfx_curve_to(struct CGContext *c, double x1, double y1, double x2, double y2, double x, double y) {
    if (!c) return;
    const Mat &m = c->cur.ctm;
    double ax, ay, bx, by, ex, ey;
    apply(m, x1, y1, &ax, &ay);
    apply(m, x2, y2, &bx, &by);
    apply(m, x, y, &ex, &ey);
    device_curve(c, ax, ay, bx, by, ex, ey);
}

void _cr_gfx_close_path(struct CGContext *c) {
    if (!c || !c->has_current || c->need_start) return;
    c->types[c->npts - 1] |= Gdiplus::PathPointTypeCloseSubpath;
    c->cur_x = c->start_x;
    c->cur_y = c->start_y;
    c->need_start = 1;
}

void _cr_gfx_add_rect(struct CGContext *c, double x, double y, double w, double h) {
    _cr_gfx_move_to(c, x, y);
    _cr_gfx_line_to(c, x + w, y);
    _cr_gfx_line_to(c, x + w, y + h);
    _cr_gfx_line_to(c, x, y + h);
    _cr_gfx_close_path(c);
}

void _cr_gfx_add_arc(struct CGContext *c, double x, double y, double radius, double start, double end, int clockwise) {
    if (!c || !isfinite(start) || !isfinite(end) || !isfinite(radius) || radius < 0) return;
    /* as cairo_arc and cairo_arc_negative: the end is brought to the right side of the start */
    if (!clockwise && end < start) {
        end = start + fmod(end - start, 2 * CR_PI);
        if (end < start) end += 2 * CR_PI;
    } else if (clockwise && end > start) {
        end = start + fmod(end - start, 2 * CR_PI);
        if (end > start) end -= 2 * CR_PI;
    }
    double sweep = end - start;
    if (sweep > 4 * CR_PI) sweep = 4 * CR_PI;
    if (sweep < -4 * CR_PI) sweep = -4 * CR_PI;
    _cr_gfx_line_to(c, x + radius * cos(start), y + radius * sin(start)); /* a move without a current point */
    int n = (int)ceil(fabs(sweep) / (CR_PI / 2) - 1e-9);
    if (n < 1) return;
    double step = sweep / n;
    double k = 4.0 / 3.0 * tan(step / 4) * radius;
    for (int i = 0; i < n; i++) {
        double a = start + step * i, b = a + step;
        _cr_gfx_curve_to(c, x + radius * cos(a) - k * sin(a), y + radius * sin(a) + k * cos(a),
                         x + radius * cos(b) + k * sin(b), y + radius * sin(b) - k * cos(b),
                         x + radius * cos(b), y + radius * sin(b));
    }
}

void _cr_gfx_paint_path(struct CGContext *c, int stroke, const double rgba[4]) {
    if (!c) return;
    if (stroke) stroke_current(c, rgba);
    else fill_current(c, rgba, 0);
    clear_path(c);
}

static int wrap(double at, int size) {
    int k = (int)fmod(at, size);
    return k < 0 ? k + size : k;
}

/* The colour of the repeated picture at a point in its pixels: that of the pixel there, or mixed from the four around */
static uint32_t sample_tile(const CGImage *tile, double u, double v, int exact) {
    if (exact) return tile->px[(size_t)wrap(floor(v), tile->h) * tile->row + (size_t)wrap(floor(u), tile->w)];
    double left = floor(u - 0.5), top = floor(v - 0.5), fx = u - 0.5 - left, fy = v - 0.5 - top;
    int x0 = wrap(left, tile->w), x1 = x0 + 1 < tile->w ? x0 + 1 : 0;
    int y0 = wrap(top, tile->h), y1 = y0 + 1 < tile->h ? y0 + 1 : 0;
    const uint32_t *upper = tile->px + (size_t)y0 * tile->row, *lower = tile->px + (size_t)y1 * tile->row;
    uint32_t result = 0;
    for (int shift = 0; shift < 32; shift += 8) {
        double k = (1 - fy) * ((1 - fx) * ((upper[x0] >> shift) & 255) + fx * ((upper[x1] >> shift) & 255)) +
                   fy * ((1 - fx) * ((lower[x0] >> shift) & 255) + fx * ((lower[x1] >> shift) & 255));
        result |= (uint32_t)(k + 0.5) << shift;
    }
    return result;
}

/* The shape is painted into a group in white, its pixels take the colours of the picture, and the group is painted: so it
   has the soft edges, the clip and the masks of any other shape. The path stays. */
static void paint_pattern(CGContext *c, int even_odd, int stroke, CGImage *tile, const double place[6], double alpha) {
    Mat m = {place[0], place[1], place[2], place[3], place[4], place[5]}, to_tile;
    int exact = fabs(m.a - 1) < 1e-6 && fabs(m.d - 1) < 1e-6 && fabs(m.b) < 1e-6 && fabs(m.c) < 1e-6;
    if (exact) { /* a picture at its own size goes pixel for pixel */
        Mat whole = {1, 0, 0, 1, floor(m.tx + 0.5), floor(m.ty + 0.5)};
        m = whole;
    }
    Group *outer = c->group;
    if (tile && tile != c->target && invert(m, &to_tile) && alpha > 0.0) _cr_gfx_begin_group(c);
    if (c->group != outer) {
        if (c->group->target) {
            const double white[4] = {1, 1, 1, 1};
            if (stroke) stroke_current(c, white);
            else fill_current(c, white, even_odd);
            flush(c);
            CGImage *layer = c->target;
            for (int y = 0; y < layer->h; y++) {
                uint32_t *row = layer->px + (size_t)y * layer->row;
                for (int x = 0; x < layer->w; x++) {
                    unsigned coverage = row[x] >> 24;
                    if (!coverage) continue;
                    double u = to_tile.a * (x + 0.5) + to_tile.c * (y + 0.5) + to_tile.tx;
                    double v = to_tile.b * (x + 0.5) + to_tile.d * (y + 0.5) + to_tile.ty;
                    uint32_t k = sample_tile(tile, u, v, exact);
                    row[x] = scale_pixel(tile->opaque ? k | 0xff000000u : k, coverage);
                }
            }
        }
        _cr_gfx_end_group(c, alpha);
    }
}

void _cr_gfx_paint_path_pattern(struct CGContext *c, int even_odd, int stroke, struct CGImage *tile,
                                const double place[6], double alpha) {
    if (!c) return;
    paint_pattern(c, even_odd, stroke, tile, place, alpha);
    clear_path(c);
}

void _cr_gfx_draw_path(struct CGContext *c, int fill, int even_odd, int stroke) {
    if (!c) return;
    const State &s = c->cur;
    if (fill) {
        if (s.fill.is_pattern) paint_pattern(c, even_odd, 0, s.fill.tile, s.fill.place, 1.0);
        else fill_current(c, s.fill.rgba, even_odd);
    }
    if (stroke) {
        if (s.stroke.is_pattern) paint_pattern(c, 0, 1, s.stroke.tile, s.stroke.place, 1.0);
        else stroke_current(c, s.stroke.rgba);
    }
    clear_path(c);
}

/* The transform from the pixels of an image which is drawn in the rectangle to the device */
static Mat image_matrix(CGContext *c, double x, double y, double w, double h, const CGImage *image, int upright) {
    Mat m = c->cur.ctm;
    /* the first row of the image is at the greatest y; upright: at the end of the rectangle which is the top one before
       any transform of the program */
    int down = upright && _cr_gfx_is_flipped(c);
    double ox = x, oy = down ? y : y + h;
    double sx = w / image->w, sy = down ? h / image->h : -h / image->h;
    m.tx += m.a * ox + m.c * oy;
    m.ty += m.b * ox + m.d * oy;
    m.a *= sx;
    m.b *= sx;
    m.c *= sy;
    m.d *= sy;
    /* a picture at its own size goes pixel for pixel */
    if (fabs(fabs(m.a) - 1) < 1e-6 && fabs(fabs(m.d) - 1) < 1e-6 && fabs(m.b) < 1e-6 && fabs(m.c) < 1e-6) {
        m.a = m.a < 0 ? -1 : 1;
        m.d = m.d < 0 ? -1 : 1;
        m.b = m.c = 0;
        m.tx = floor(m.tx + 0.5);
        m.ty = floor(m.ty + 0.5);
    }
    return m;
}

void _cr_gfx_draw_image(struct CGContext *c, double x, double y, double w, double h, struct CGImage *image,
                        int upright, double alpha) {
    if (!c || !image || !(w > 0) || !(h > 0) || image == c->target) return;
    draw_bitmap(c, image, image_matrix(c, x, y, w, h, image, upright), alpha);
}

void _cr_gfx_composite_image(struct CGContext *c, const double rect[4], const double whole[4], struct CGImage *image,
                             int upright, int operation, double alpha) {
    if (!c || !image || image == c->target || !(rect[2] > 0) || !(rect[3] > 0) || !(whole[2] > 0) || !(whole[3] > 0)) {
        return;
    }
    Mat inverse;
    int x0, y0, x1, y1;
    if (!invert(c->cur.ctm, &inverse) || !clip_bounds(c, &x0, &y0, &x1, &y1)) return;
    /* the rectangle on the device, and the pixels it touches */
    Gdiplus::PointF corners[4];
    double left = INFINITY, top = INFINITY, right = -INFINITY, bottom = -INFINITY;
    for (int i = 0; i < 4; i++) {
        double x, y;
        apply(c->cur.ctm, rect[0] + (i == 1 || i == 2 ? rect[2] : 0), rect[1] + (i > 1 ? rect[3] : 0), &x, &y);
        corners[i] = Gdiplus::PointF((Gdiplus::REAL)x, (Gdiplus::REAL)y);
        left = fmin(left, x);
        right = fmax(right, x);
        top = fmin(top, y);
        bottom = fmax(bottom, y);
    }
    if (left > x0) x0 = (int)fmin(floor(left), x1);
    if (top > y0) y0 = (int)fmin(floor(top), y1);
    if (right < x1) x1 = (int)fmax(ceil(right), x0);
    if (bottom < y1) y1 = (int)fmax(ceil(bottom), y0);
    if (x1 <= x0 || y1 <= y0) return;

    /* the picture with its opacity on a layer, and on another one how much of each pixel the rectangle and the clip
       leave to it */
    CGImage *picture = _cr_image_create((size_t)(x1 - x0), (size_t)(y1 - y0));
    CGImage *shape = _cr_image_create((size_t)(x1 - x0), (size_t)(y1 - y0));
    CGContext *layer = _cr_gfx_create(picture);
    if (layer && shape) {
        Mat m = image_matrix(c, whole[0], whole[1], whole[2], whole[3], image, upright);
        m.tx -= x0;
        m.ty -= y0;
        layer->cur.interpolation = c->cur.interpolation;
        layer->cur.alpha = c->cur.alpha;
        draw_bitmap(layer, image, m, alpha, 1);
        flush(layer);
        {
            Gdiplus::Graphics g(shape->bmp);
            setup_graphics(&g);
            Gdiplus::Region clip;
            set_identity(c->g);
            c->g->GetClip(&clip);
            clip.Translate((Gdiplus::REAL)-x0, (Gdiplus::REAL)-y0);
            g.SetClip(&clip);
            g.TranslateTransform((Gdiplus::REAL)-x0, (Gdiplus::REAL)-y0);
            Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
            g.FillPolygon(&white, corners, 4);
            g.Flush(Gdiplus::FlushIntentionSync);
        }
        flush(c);
        keep_edges(c);
        uint32_t opaque = c->target->opaque ? 0xFF000000u : 0;
        for (int y = y0; y < y1; y++) {
            const uint32_t *src = picture->px + (size_t)(y - y0) * picture->row;
            const uint32_t *part = shape->px + (size_t)(y - y0) * shape->row;
            const BYTE *mask = c->cur.mask ? c->cur.mask->at(y) : NULL;
            uint32_t *dst = c->target->px + (size_t)y * c->target->row;
            for (int x = x0; x < x1; x++) {
                unsigned k = part[x - x0] >> 24;
                if (mask) k = (k * mask[x] + 127) / 255;
                if (!k) continue;
                uint32_t there = dst[x] | opaque;
                uint32_t result = composite_pixel(src[x - x0], there, operation);
                if (k < 255) result = add_pixels(scale_pixel(result, k), scale_pixel(there, 255 - k));
                dst[x] = result | opaque;
            }
        }
        blend_edges(c);
    }
    _cr_gfx_release(layer);
    _cr_image_release(shape);
    _cr_image_release(picture);
}

void *_cr_gfx_begin_text(struct CGContext *c) {
    if (!c || !begin_paint(c)) return NULL;
    if (set_transform(c->g, c->cur.ctm)) return c->g;
    end_paint(c);
    return NULL;
}

void _cr_gfx_end_text(struct CGContext *c) {
    if (!c) return;
    set_identity(c->g);
    end_paint(c);
}

/* The place of a point along a linear gradient: 0 at (x0, y0), 1 at (x1, y1). 0 when there is no colour at the point. */
static int linear_place(const double line[6], double x, double y, int before, int after, double *t) {
    double dx = line[3] - line[0], dy = line[4] - line[1], length2 = dx * dx + dy * dy;
    if (length2 > 0) {
        *t = ((x - line[0]) * dx + (y - line[1]) * dy) / length2;
    } else {
        *t = x < line[0] ? -1 : 2; /* as CoreGraphics: the two ends are side by side */
    }
    return (*t >= 0 || before) && (*t <= 1 || after);
}

/* The same for a radial one, whose circles go from (x0, y0, r0) to (x1, y1, r1): of the circles through the point the one
   which is the furthest along the gradient */
static int radial_place(const double circles[6], double x, double y, int before, int after, double *t) {
    double dx = circles[3] - circles[0], dy = circles[4] - circles[1], r0 = circles[2], dr = circles[5] - r0;
    double px = x - circles[0], py = y - circles[1];
    /* |p - t d| = r0 + t dr, that is a t^2 - 2 b t + c = 0 */
    double size = dx * dx + dy * dy + dr * dr;
    double a = dx * dx + dy * dy - dr * dr, b = px * dx + py * dy + r0 * dr, c = px * px + py * py - r0 * r0;
    double roots[2];
    int count = 0;
    if (!(size > 0)) return 0;
    if (fabs(a) <= 1e-9 * size) {
        if (b != 0) roots[count++] = c / (2 * b);
    } else if (b * b - a * c >= 0) {
        double root = sqrt(b * b - a * c) / fabs(a);
        roots[count++] = b / a + root;
        roots[count++] = b / a - root;
    }
    for (int i = 0; i < count; i++) {
        *t = roots[i];
        if (r0 + *t * dr >= 0 && (*t >= 0 || before) && (*t <= 1 || after)) return 1;
    }
    return 0;
}

void _cr_gfx_draw_gradient(struct CGContext *c, const double (*stops)[5], size_t count, int radial,
                           const double ends[6], int extend_before, int extend_after) {
    if (!c || !stops || !count) return;
    int left, top, right, bottom;
    Mat inv;
    if (!invert(c->cur.ctm, &inv) || !clip_bounds(c, &left, &top, &right, &bottom)) return;
    CGImage *image = _cr_image_create((size_t)(right - left), (size_t)(bottom - top));
    if (!image) return;
    for (int y = 0; y < image->h; y++) {
        uint32_t *row = image->px + (size_t)y * image->w;
        for (int x = 0; x < image->w; x++) {
            double ux, uy, t;
            apply(inv, left + x + 0.5, top + y + 0.5, &ux, &uy);
            if (!(radial ? radial_place : linear_place)(ends, ux, uy, extend_before, extend_after, &t)) continue;
            /* between the last stop at or before t and the next one; the end colours go on beyond them */
            size_t i = 0;
            while (i < count && stops[i][0] <= t) i++;
            const double *a = stops[i ? i - 1 : 0];
            const double *b = stops[i < count ? i : count - 1];
            double f = b[0] > a[0] ? (t - a[0]) / (b[0] - a[0]) : 0.0;
            if (f < 0) f = 0;
            if (f > 1) f = 1;
            row[x] = premultiplied(a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f,
                                   a[4] + (b[4] - a[4]) * f);
        }
    }
    Mat place = {1, 0, 0, 1, (double)left, (double)top};
    draw_bitmap(c, image, place, 1.0);
    flush(c);
    _cr_image_release(image);
}

/* One pass of a box blur over n values `step` apart, the end values repeated outwards */
static void blur_line(BYTE *data, BYTE *tmp, int n, int step, int r) {
    int window = 2 * r + 1;
    for (int i = 0; i < n; i++) tmp[i] = data[i * step];
    int sum = 0;
    for (int k = -r; k <= r; k++) sum += tmp[k < 0 ? 0 : (k >= n ? n - 1 : k)];
    for (int i = 0; i < n; i++) {
        data[i * step] = (BYTE)((sum + window / 2) / window);
        int out = i - r < 0 ? 0 : i - r;
        int in = i + r + 1 >= n ? n - 1 : i + r + 1;
        sum += tmp[in] - tmp[out];
    }
}

void _cr_gfx_draw_blurred(struct CGContext *c, struct CGImage *shape, int pad, int box_radius, const double rgba[4]) {
    if (!c || !shape) return;
    GdiFlush();
    int w = shape->w, h = shape->h;
    BYTE *alpha = (BYTE *)malloc((size_t)w * h);
    BYTE *tmp = (BYTE *)malloc((size_t)(w > h ? w : h));
    if (alpha && tmp) {
        for (int i = 0; i < w * h; i++) alpha[i] = (BYTE)(shape->px[i] >> 24);
        for (int pass = 0; pass < 3; pass++) {
            for (int y = 0; y < h; y++) blur_line(alpha + (size_t)y * w, tmp, w, 1, box_radius);
            for (int x = 0; x < w; x++) blur_line(alpha + x, tmp, h, w, box_radius);
        }
        uint32_t color = premultiplied(rgba[0], rgba[1], rgba[2], rgba[3]);
        for (int i = 0; i < w * h; i++) shape->px[i] = scale_pixel(color, alpha[i]);
        Mat m = c->cur.ctm;
        m.tx -= m.a * pad + m.c * pad;
        m.ty -= m.b * pad + m.d * pad;
        draw_bitmap(c, shape, m, 1.0);
    }
    free(alpha);
    free(tmp);
}

} // extern "C"

#endif /* _WIN32 */
