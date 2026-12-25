/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* CoreGraphics and the painting of _crb_drawing.h on Windows; the work is done in CRGraphics.cpp (GDI+) */
#ifdef _WIN32

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "../backend/_crb_bitmap.h"
#import "../backend/_crb_drawing.h"
#import "_cr_win32.h"
#include <math.h>
#include <stdlib.h>

/* --- State, transforms, clipping --- */

void CGContextSaveGState(CGContextRef c) { _cr_gfx_save(c); }
void CGContextRestoreGState(CGContextRef c) { _cr_gfx_restore(c); }
void _crb_begin_group(CGContextRef c) { _cr_gfx_begin_group(c); }
void _crb_end_group(CGContextRef c, CGFloat alpha) { _cr_gfx_end_group(c, alpha); }
void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty) { _cr_gfx_translate(c, tx, ty); }
void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy) { _cr_gfx_scale(c, sx, sy); }
void _crb_set_flipped(CGContextRef c, BOOL flipped) { _cr_gfx_set_flipped(c, flipped ? 1 : 0); }
int CGContextIsFlipped(CGContextRef c) { return _cr_gfx_is_flipped(c); }

void CGContextConcatCTM(CGContextRef c, CGAffineTransform t) {
    const double m[6] = { t.a, t.b, t.c, t.d, t.tx, t.ty };
    _cr_gfx_concat(c, m);
}

CGAffineTransform _crb_get_ctm(CGContextRef c) {
    double m[6];
    _cr_gfx_get_ctm(c, m);
    CGAffineTransform t = { m[0], m[1], m[2], m[3], m[4], m[5] };
    return t;
}

void _crb_set_ctm(CGContextRef c, CGAffineTransform t) {
    const double m[6] = { t.a, t.b, t.c, t.d, t.tx, t.ty };
    _cr_gfx_set_ctm(c, m);
}

void CGContextClip(CGContextRef c) { _cr_gfx_clip_path(c, 0); }
void CGContextEOClip(CGContextRef c) { _cr_gfx_clip_path(c, 1); }

void CGContextClipToRect(CGContextRef c, CGRect rect) {
    _cr_gfx_clip_rect(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
}

CGRect CGContextGetClipBoundingBox(CGContextRef c) {
    double r[4];
    if (!_cr_gfx_clip_bounds(c, r)) return CGRectZero;
    return CGRectMake(r[0], r[1], r[2], r[3]);
}

void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask) {
    _cr_gfx_clip_mask(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, mask);
}

/* --- Colours and line attributes --- */

void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    double rgba[4] = { red, green, blue, alpha };
    _cr_gfx_set_color(c, 0, rgba);
}

void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    double rgba[4] = { red, green, blue, alpha };
    _cr_gfx_set_color(c, 1, rgba);
}

void _crb_set_pattern(CGContextRef c, BOOL stroke, CGImageRef tile, CGAffineTransform place) {
    const double m[6] = { place.a, place.b, place.c, place.d, place.tx, place.ty };
    _cr_gfx_set_pattern(c, stroke, tile, m);
}

void CGContextSetAlpha(CGContextRef c, CGFloat alpha) { _cr_gfx_set_alpha(c, alpha); }
CGFloat _crb_context_alpha(CGContextRef c) { return _cr_gfx_alpha(c); }

/* --- The smoothing of text: the flags of the state, with the system's setting under them (CRTextGDIPlus.cpp) --- */

int _crb_context_text_flags(CGContextRef c) { return _cr_gfx_text_flags(c); }

static void _cr_set_text_flag(CGContextRef c, int flag, BOOL on) {
    if (c) _cr_gfx_set_text_flags(c, on ? (_cr_gfx_text_flags(c) | flag) : (_cr_gfx_text_flags(c) & ~flag));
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
void CGContextSetLineWidth(CGContextRef c, CGFloat width) { _cr_gfx_set_line_width(c, width); }
void _crb_set_hairline(CGContextRef c) { _cr_gfx_set_hairline(c); }
void CGContextSetLineCap(CGContextRef c, CGLineCap cap) { _cr_gfx_set_line_cap(c, (int)cap); }
void CGContextSetLineJoin(CGContextRef c, CGLineJoin join) { _cr_gfx_set_line_join(c, (int)join); }
void CGContextSetMiterLimit(CGContextRef c, CGFloat limit) { _cr_gfx_set_miter_limit(c, limit); }

void CGContextSetLineDash(CGContextRef c, CGFloat phase, const CGFloat *lengths, size_t count) {
    _cr_gfx_set_dash(c, phase, lengths, count);
}

/* --- Paths --- */

void CGContextBeginPath(CGContextRef c) { _cr_gfx_begin_path(c); }
void CGContextClosePath(CGContextRef c) { _cr_gfx_close_path(c); }
void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y) { _cr_gfx_move_to(c, x, y); }
void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y) { _cr_gfx_line_to(c, x, y); }

void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y, CGFloat x,
                              CGFloat y) {
    _cr_gfx_curve_to(c, cp1x, cp1y, cp2x, cp2y, x, y);
}

void CGContextAddRect(CGContextRef c, CGRect rect) {
    _cr_gfx_add_rect(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
}

void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat radius, CGFloat startAngle, CGFloat endAngle,
                     int clockwise) {
    _cr_gfx_add_arc(c, x, y, radius, startAngle, endAngle, clockwise);
}

/* --- Painting --- */

void CGContextFillRect(CGContextRef c, CGRect rect) {
    CGContextAddRect(c, rect);
    _cr_gfx_draw_path(c, 1, 0, 0);
}

void CGContextStrokeRect(CGContextRef c, CGRect rect) {
    CGContextAddRect(c, rect);
    _cr_gfx_draw_path(c, 0, 0, 1);
}

void CGContextStrokePath(CGContextRef c) { _cr_gfx_draw_path(c, 0, 0, 1); }
void CGContextFillPath(CGContextRef c) { _cr_gfx_draw_path(c, 1, 0, 0); }
void CGContextEOFillPath(CGContextRef c) { _cr_gfx_draw_path(c, 1, 1, 0); }

void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode) {
    int fill = mode != kCGPathStroke;
    int stroke = mode == kCGPathStroke || mode == kCGPathFillStroke || mode == kCGPathEOFillStroke;
    _cr_gfx_draw_path(c, fill, mode == kCGPathEOFill || mode == kCGPathEOFillStroke, stroke);
}

void _crb_fill_path(CGContextRef c, const CGFloat rgba[4]) { _cr_gfx_paint_path(c, 0, rgba); }
void _crb_stroke_path(CGContextRef c, const CGFloat rgba[4]) { _cr_gfx_paint_path(c, 1, rgba); }

void _crb_paint_path_pattern(CGContextRef c, BOOL stroke, BOOL evenOdd, CGImageRef tile, CGAffineTransform place,
                             CGFloat alpha) {
    const double m[6] = { place.a, place.b, place.c, place.d, place.tx, place.ty };
    _cr_gfx_paint_path_pattern(c, evenOdd, stroke, tile, m, alpha);
}

void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image) {
    _cr_gfx_draw_image(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, image, 0, 1.0);
}

void _crb_draw_image(CGContextRef c, CGRect rect, CGImageRef image, CGFloat alpha) {
    _cr_gfx_draw_image(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, image, 1, alpha);
}

void _crb_composite_image(CGContextRef c, CGRect rect, CGRect whole, CGImageRef image, BOOL upright,
                          NSUInteger operation, CGFloat alpha) {
    const double part[4] = { rect.origin.x, rect.origin.y, rect.size.width, rect.size.height };
    const double all[4] = { whole.origin.x, whole.origin.y, whole.size.width, whole.size.height };
    _cr_gfx_composite_image(c, part, all, image, upright, (int)operation, alpha);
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

void CGContextDrawLinearGradient(CGContextRef c, CGGradientRef gradient, CGPoint startPoint, CGPoint endPoint,
                                 CGGradientDrawingOptions options) {
    if (!c || !gradient) return;
    const double ends[6] = { startPoint.x, startPoint.y, 0, endPoint.x, endPoint.y, 0 };
    _cr_gfx_draw_gradient(c, (const double (*)[5])gradient->stops, gradient->count, 0, ends,
                          (options & kCGGradientDrawsBeforeStartLocation) != 0,
                          (options & kCGGradientDrawsAfterEndLocation) != 0);
}

void CGContextDrawRadialGradient(CGContextRef c, CGGradientRef gradient, CGPoint startCenter, CGFloat startRadius,
                                 CGPoint endCenter, CGFloat endRadius, CGGradientDrawingOptions options) {
    if (!c || !gradient) return;
    const double ends[6] = { startCenter.x, startCenter.y, fabs(startRadius), endCenter.x, endCenter.y, fabs(endRadius) };
    _cr_gfx_draw_gradient(c, (const double (*)[5])gradient->stops, gradient->count, 1, ends,
                          (options & kCGGradientDrawsBeforeStartLocation) != 0,
                          (options & kCGGradientDrawsAfterEndLocation) != 0);
}

/* --- Blurred shadows: the blurred alpha of the shape, painted with the colour --- */

void _crb_fill_blurred_rounded_rect(CGContextRef c, CGSize size, CGFloat cornerRadius, CGFloat blurRadius,
                                    const CGFloat rgba[4]) {
    if (!c) return;
    int boxR = (int)floor(sqrt(4.0 * blurRadius * blurRadius + 1.0) * 0.5);
    if (boxR < 1) boxR = 1;
    int pad = 3 * boxR + 2;
    int sw = (int)ceil(size.width) + 2 * pad;
    int sh = (int)ceil(size.height) + 2 * pad;
    if (sw <= 0 || sh <= 0) return;
    CGContextRef mask = CGBitmapContextCreateARGB32((size_t)sw, (size_t)sh);
    if (!mask) return;
    CGContextTranslateCTM(mask, pad, pad);
    _CRContextAddRoundedRect(mask, size.width, size.height, cornerRadius);
    const CGFloat black[4] = { 0.0, 0.0, 0.0, 1.0 };
    _crb_fill_path(mask, black);
    CGImageRef shape = CGBitmapContextCreateImage(mask);
    CGContextRelease(mask);
    _cr_gfx_draw_blurred(c, shape, pad, boxR, rgba);
    CGImageRelease(shape);
}

/* --- Bitmap contexts and images --- */

CGContextRef CGBitmapContextCreateARGB32(size_t width, size_t height) {
    CGImageRef image = _cr_image_create(width, height);
    if (!image) return NULL;
    CGContextRef c = _cr_gfx_create(image);
    _cr_image_release(image);
    return c;
}

CGContextRef CGBitmapContextCreate(void *data, size_t width, size_t height, size_t bitsPerComponent,
                                   size_t bytesPerRow, CGColorSpaceRef space, CGBitmapInfo bitmapInfo) {
    BOOL opaque;
    if (!_crb_bitmap_format(data, width, height, bitsPerComponent, &bytesPerRow, space, bitmapInfo, &opaque)) {
        return NULL;
    }
    CGImageRef image = _cr_image_create_over(data, width, height, bytesPerRow, opaque);
    if (!image) return NULL;
    CGContextRef c = _cr_gfx_create(image);
    _cr_image_release(image);
    if (!c) return NULL;
    /* y points up */
    CGContextTranslateCTM(c, 0, (CGFloat)height);
    CGContextScaleCTM(c, 1, -1);
    _crb_set_flipped(c, NO);
    return c;
}

CGImageRef CGBitmapContextCreateImage(CGContextRef c) {
    return _cr_image_copy(_cr_gfx_target(c));
}

void CGContextSetInterpolationQuality(CGContextRef c, CGInterpolationQuality quality) {
    _cr_gfx_set_interpolation(c, (int)quality);
}

CGContextRef CGContextRetain(CGContextRef c) { return _cr_gfx_retain(c); }
void CGContextRelease(CGContextRef c) { _cr_gfx_release(c); }

size_t CGImageGetWidth(CGImageRef image) { return _cr_image_width(image); }
size_t CGImageGetHeight(CGImageRef image) { return _cr_image_height(image); }
CGImageRef CGImageRetain(CGImageRef image) { return _cr_image_retain(image); }
void CGImageRelease(CGImageRef image) { _cr_image_release(image); }

#endif /* _WIN32 */
