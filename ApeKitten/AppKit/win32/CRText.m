/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Text on Windows (backend/_crb_text.h); a CRTextLayoutRef is that of CRTextGDIPlus.cpp */
#ifdef _WIN32

#import "../backend/_crb_drawing.h"
#import "../backend/_crb_text.h"
#import "_cr_win32.h"

CRTextLayoutRef _crb_text_create(CGContextRef context, NSString *text, NSString *family, CGFloat size, BOOL bold,
                                 CRTextAlignment alignment, CGFloat maxWidth) {
    return _cr_gp_text_create(context, text ? [text UTF8String] : "", [family UTF8String], size, bold,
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

static void _cr_add_family(const char *name, void *data) {
    NSString *family = [NSString stringWithUTF8String:name];
    if (family) [(__bridge NSMutableArray *)data addObject:family];
}

NSArray<NSString *> *_crb_font_families(void) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    _cr_gp_font_families(_cr_add_family, (__bridge void *)out);
    return out;
}

#endif /* _WIN32 */
