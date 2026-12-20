/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Text with Pango, drawn with Cairo (_crb_text.h); the same for both GTK versions */
#import "../backend/_crb_drawing.h"
#import "../backend/_crb_text.h"
#import <pango/pangocairo.h>

/* A CRTextLayoutRef is a PangoLayout */
static PangoLayout *_cr_layout(CRTextLayoutRef layout) {
    return (PangoLayout *)layout;
}

CRTextLayoutRef _crb_text_create(CGContextRef context, NSString *text, NSString *family, CGFloat size, BOOL bold,
                                 CRTextAlignment alignment, CGFloat maxWidth) {
    cairo_surface_t *tmpSurf = NULL;
    cairo_t *cr = context;
    if (!cr) {
        /* Measured on a surface without a device scale on purpose: Pango rounds the glyph positions in user space
           (whole points) whatever the device scale of the surface, so the width is the one the drawing gets in a window
           at scale 2 or 3 (the 1 point mismatch feared in HIDPI.6 does not occur; tests/test_hidpi.m checks it at 1 to
           3) */
        tmpSurf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
        cr = cairo_create(tmpSurf);
    }
    PangoLayout *layout = pango_cairo_create_layout(cr);
    if (tmpSurf) {
        cairo_destroy(cr);
        cairo_surface_destroy(tmpSurf);
    }
    pango_layout_set_text(layout, text ? [text UTF8String] : "", -1);

    PangoFontDescription *desc = pango_font_description_new();
    pango_font_description_set_family(desc, [family UTF8String]);
    /* AppKit points are device pixels at 1x. Pango's plain size is in points scaled by the 96/72 screen
       resolution, which made every string a third too large. */
    pango_font_description_set_absolute_size(desc, size * PANGO_SCALE);
    if (bold) {
        pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
    }
    pango_layout_set_font_description(layout, desc);
    pango_font_description_free(desc);

    if (maxWidth > 0.0) {
        pango_layout_set_width(layout, (int)(maxWidth * PANGO_SCALE));
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
    }

    pango_layout_set_alignment(layout, alignment == CRTextAlignmentCenter  ? PANGO_ALIGN_CENTER
                                       : alignment == CRTextAlignmentRight ? PANGO_ALIGN_RIGHT
                                                                           : PANGO_ALIGN_LEFT);
    return (CRTextLayoutRef)layout;
}

NSSize _crb_text_size(CRTextLayoutRef layout) {
    int w = 0, h = 0;
    if (layout) pango_layout_get_pixel_size(_cr_layout(layout), &w, &h);
    return NSMakeSize((CGFloat)w, (CGFloat)h);
}

NSInteger _crb_text_line_count(CRTextLayoutRef layout) {
    return layout ? pango_layout_get_line_count(_cr_layout(layout)) : 0;
}

void _crb_text_draw(CRTextLayoutRef layout, CGContextRef context, const CGFloat rgba[4]) {
    if (!layout || !context) return;
    cairo_set_source_rgba(context, rgba[0], rgba[1], rgba[2], rgba[3] * _crb_context_alpha(context));
    pango_cairo_show_layout(context, _cr_layout(layout));
    cairo_set_source_rgba(context, rgba[0], rgba[1], rgba[2], rgba[3]);
}

void _crb_text_release(CRTextLayoutRef layout) {
    if (layout) g_object_unref(_cr_layout(layout));
}

NSArray<NSString *> *_crb_font_families(void) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    PangoFontMap *fm = pango_cairo_font_map_get_default();
    if (!fm) return out;
    PangoFontFamily **families = NULL;
    int count = 0;
    pango_font_map_list_families(fm, &families, &count);
    for (int i = 0; i < count; i++) {
        const char *name = pango_font_family_get_name(families[i]);
        if (name) {
            [out addObject:[NSString stringWithUTF8String:name]];
        }
    }
    g_free(families);
    return out;
}
