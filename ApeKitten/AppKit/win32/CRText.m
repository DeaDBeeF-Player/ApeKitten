/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Text on Windows (backend/_crb_text.h); a CRTextLayoutRef is that of CRTextGDIPlus.cpp */
#ifdef _WIN32

#import "../backend/_crb_drawing.h"
#import "../backend/_crb_image.h"
#import "../backend/_crb_text.h"
#import "_cr_win32.h"

CRTextLayoutRef _crb_text_create(CGContextRef context, NSString *text, NSString *family, CGFloat size,
                                 CRFontTraits traits, CRTextAlignment alignment, CGFloat maxWidth) {
    return _cr_gp_text_create(context, text ? [text UTF8String] : "", [family UTF8String], size, (int)traits,
                              (int)alignment, maxWidth);
}

NSSize _crb_text_size(CRTextLayoutRef layout) {
    double w = 0, h = 0;
    _cr_gp_text_size(layout, &w, &h);
    return NSMakeSize(w, h);
}

NSInteger _crb_text_line_count(CRTextLayoutRef layout) {
    return _cr_gp_text_line_count(layout);
}

void _crb_text_draw(CRTextLayoutRef layout, CGContextRef context, const CGFloat rgba[4]) {
    const double faded[4] = { rgba[0], rgba[1], rgba[2], rgba[3] * _crb_context_alpha(context) };
    _cr_gp_text_draw(layout, context, faded);
}

void _crb_text_release(CRTextLayoutRef layout) {
    _cr_gp_text_release(layout);
}

void _crb_font_metrics(NSString *family, CGFloat size, CRFontTraits traits, CGFloat *ascent, CGFloat *descent,
                       CGFloat *leading) {
    double a = 0, d = 0, l = 0;
    _cr_gp_run_metrics([family UTF8String], size, (int)traits, &a, &d, &l);
    if (ascent) *ascent = a;
    if (descent) *descent = d;
    if (leading) *leading = l;
}

CGFloat _crb_text_measure_run(NSString *family, CGFloat size, CRFontTraits traits, const char *utf8,
                              size_t byteLength) {
    return _cr_gp_run_measure([family UTF8String], size, (int)traits, utf8, byteLength);
}

/* GDI+ fits the letters to the pixels they are drawn with */
CGFloat _crb_text_measure_drawn_run(CGContextRef context, NSString *family, CGFloat size, CRFontTraits traits,
                                    const char *utf8, size_t byteLength) {
    double scale = _crb_context_pixel_scale(context);
    if (scale <= 0.0) scale = 1.0;
    return _crb_text_measure_run(family, size * scale, traits, utf8, byteLength) / scale;
}

void _crb_text_draw_run(CGContextRef context, CGFloat x, CGFloat baselineY, NSString *family, CGFloat size,
                        CRFontTraits traits, const CGFloat rgba[4], const char *utf8, size_t byteLength) {
    if (!context) return;
    const double faded[4] = { rgba[0], rgba[1], rgba[2], rgba[3] * _crb_context_alpha(context) };
    _cr_gp_run_draw(context, x, baselineY, [family UTF8String], size, (int)traits, faded, utf8, byteLength);
}

static void _cr_add_family(const char *name, void *data) {
    NSString *family = [NSString stringWithUTF8String:name];
    if (family) [(__bridge NSMutableArray *)data addObject:family];
}

BOOL _crb_font_family_exists(NSString *family) {
    return _cr_gp_font_family_exists([family UTF8String]) != 0;
}

NSArray<NSString *> *_crb_font_families(void) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    _cr_gp_font_families(_cr_add_family, (__bridge void *)out);
    return out;
}

#endif /* _WIN32 */
