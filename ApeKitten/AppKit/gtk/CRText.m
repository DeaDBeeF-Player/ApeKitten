/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Text with Pango, drawn with Cairo (_crb_text.h); the same for both GTK versions */
#import "../backend/_crb_drawing.h"
#import "../backend/_crb_text.h"
#import <pango/pangocairo.h>

#import "_cr_cg_gtk.h"
#import "_cr_gtk.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <limits.h>
#include <string.h>

/* --- How text is smoothed: what GtkSettings says (the xft settings of the desktop), under the flags of the context --- */

/* The font options of the desktop. On GTK 4.16 and newer "gtk-font-rendering" may say the desktop's own settings are
   not to be followed (automatic): then grey smoothing, as GTK draws its own text. */
static cairo_font_options_t *_cr_font_options(int flags) {
    cairo_font_options_t *options = cairo_font_options_create();
    GtkSettings *s = gtk_settings_get_default();
    gint antialias = -1, hinting = -1;
    gchar *hintstyle = NULL, *rgba = NULL;
    BOOL manual = YES;
    if (s) {
        g_object_get(s, "gtk-xft-antialias", &antialias, "gtk-xft-hinting", &hinting, "gtk-xft-hintstyle", &hintstyle,
                     "gtk-xft-rgba", &rgba, NULL);
        if (g_object_class_find_property(G_OBJECT_GET_CLASS(s), "gtk-font-rendering")) {
            gint rendering = 0;
            g_object_get(s, "gtk-font-rendering", &rendering, NULL);
            manual = rendering == 1; /* GTK_FONT_RENDERING_MANUAL */
        }
    }
    cairo_antialias_t mode = CAIRO_ANTIALIAS_GRAY;
    cairo_subpixel_order_t order = CAIRO_SUBPIXEL_ORDER_DEFAULT;
    if (manual) {
        if (antialias == 0) {
            mode = CAIRO_ANTIALIAS_NONE;
        } else if (rgba && strcmp(rgba, "none") != 0) {
            mode = CAIRO_ANTIALIAS_SUBPIXEL;
            order = !strcmp(rgba, "bgr")    ? CAIRO_SUBPIXEL_ORDER_BGR
                    : !strcmp(rgba, "vrgb") ? CAIRO_SUBPIXEL_ORDER_VRGB
                    : !strcmp(rgba, "vbgr") ? CAIRO_SUBPIXEL_ORDER_VBGR
                                            : CAIRO_SUBPIXEL_ORDER_RGB;
        }
        if (hinting == 0) {
            cairo_font_options_set_hint_style(options, CAIRO_HINT_STYLE_NONE);
        } else if (hintstyle) {
            cairo_font_options_set_hint_style(options, !strcmp(hintstyle, "hintnone")     ? CAIRO_HINT_STYLE_NONE
                                                       : !strcmp(hintstyle, "hintslight") ? CAIRO_HINT_STYLE_SLIGHT
                                                       : !strcmp(hintstyle, "hintmedium") ? CAIRO_HINT_STYLE_MEDIUM
                                                       : !strcmp(hintstyle, "hintfull")   ? CAIRO_HINT_STYLE_FULL
                                                                                          : CAIRO_HINT_STYLE_DEFAULT);
        }
    }
    g_free(hintstyle);
    g_free(rgba);
    if (flags & (CRContextTextNoAntialias | CRContextTextAntialiasDisallowed)) {
        mode = CAIRO_ANTIALIAS_NONE;
    } else if ((flags & (CRContextTextNoSmoothing | CRContextTextSmoothingDisallowed)) &&
               mode == CAIRO_ANTIALIAS_SUBPIXEL) {
        mode = CAIRO_ANTIALIAS_GRAY; /* what macOS calls smoothing is the heavier, fringed kind */
    }
    cairo_font_options_set_antialias(options, mode);
    cairo_font_options_set_subpixel_order(options, order);
    return options;
}

/* A change of the settings: the text is drawn again with the new options (every layout is made at its drawing) */
static void _cr_queue_draw_all(GtkWidget *w) {
    gtk_widget_queue_draw(w);
#if CR_GTK == 4
    /* (each widget keeps the render node of its last drawing: the children are not redrawn with the window) */
    for (GtkWidget *child = gtk_widget_get_first_child(w); child; child = gtk_widget_get_next_sibling(child)) {
        _cr_queue_draw_all(child);
    }
#endif
}

static void _cr_font_settings_changed(GObject *settings, GParamSpec *pspec, gpointer data) {
    (void)settings; (void)pspec; (void)data;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l; l = l->next) _cr_queue_draw_all(GTK_WIDGET(l->data));
    _cr_gtk_toplevels_free(tops);
}

static void _cr_observe_font_settings(void) {
    static BOOL observing;
    GtkSettings *s = observing ? NULL : gtk_settings_get_default();
    if (!s) return;
    observing = YES;
    static const char *const names[] = { "notify::gtk-xft-antialias", "notify::gtk-xft-hinting",
                                         "notify::gtk-xft-hintstyle", "notify::gtk-xft-rgba",
                                         "notify::gtk-font-rendering" };
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        /* (a property which this GTK does not have is not connected) */
        if (g_object_class_find_property(G_OBJECT_GET_CLASS(s), names[i] + 8)) {
            g_signal_connect(s, names[i], G_CALLBACK(_cr_font_settings_changed), NULL);
        }
    }
}

/* A CRTextLayoutRef is a PangoLayout */
static PangoLayout *_cr_layout(CRTextLayoutRef layout) {
    return (PangoLayout *)layout;
}

/* The text of a layout. Bytes which are not UTF-8 (a run cut inside of a character) are shown as question marks: Pango
   warns about them. One byte for one, so that the places in the text stay the same. */
static void _cr_layout_set_text(PangoLayout *layout, const char *utf8, int length) {
    const char *end = utf8;
    size_t n = length < 0 ? strlen(utf8) : strnlen(utf8, (size_t)length);
    if (g_utf8_validate(utf8, (gssize)n, &end)) {
        pango_layout_set_text(layout, utf8, (int)n);
        return;
    }
    char *text = g_strndup(utf8, n);
    size_t at = (size_t)(end - utf8);
    while (at < n) {
        text[at] = '?';
        const char *bad = NULL;
        g_utf8_validate(text + at, (gssize)(n - at), &bad);
        at = (size_t)(bad - text);
    }
    pango_layout_set_text(layout, text, (int)n);
    g_free(text);
}

/* The layout of _crb_text_create, of the UTF-8 bytes of the text (length -1: up to the NUL) */
static CRTextLayoutRef _cr_make_layout(CGContextRef context, const char *utf8, int length, NSString *family,
                                       CGFloat size, CRFontTraits traits, CRTextAlignment alignment, CGFloat maxWidth) {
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
    _cr_observe_font_settings();
    cairo_font_options_t *fontOptions = _cr_font_options(context ? _crb_context_text_flags(context) : 0);
    pango_cairo_context_set_font_options(pango_layout_get_context(layout), fontOptions);
    cairo_font_options_destroy(fontOptions);
    if (tmpSurf) {
        cairo_destroy(cr);
        cairo_surface_destroy(tmpSurf);
    }
    _cr_layout_set_text(layout, utf8 ? utf8 : "", length);

    PangoFontDescription *desc = pango_font_description_new();
    pango_font_description_set_family(desc, [family UTF8String]);
    /* AppKit points are device pixels at 1x. Pango's plain size is in points scaled by the 96/72 screen
       resolution, which made every string a third too large. */
    pango_font_description_set_absolute_size(desc, size * PANGO_SCALE);
    if (traits & CRFontTraitSemibold) {
        pango_font_description_set_weight(desc, PANGO_WEIGHT_SEMIBOLD);
    } else if (traits & CRFontTraitBold) {
        pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
    } else if (traits & CRFontTraitMedium) {
        pango_font_description_set_weight(desc, (PangoWeight)500);
    }
    if (traits & CRFontTraitItalic) {
        /* the italic face, else the oblique one, else fontconfig slants the regular one */
        pango_font_description_set_style(desc, PANGO_STYLE_ITALIC);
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

CRTextLayoutRef _crb_text_create(CGContextRef context, NSString *text, NSString *family, CGFloat size,
                                 CRFontTraits traits, CRTextAlignment alignment, CGFloat maxWidth) {
    return _cr_make_layout(context, text ? [text UTF8String] : "", -1, family, size, traits, alignment, maxWidth);
}

/* --- Single line runs (the pieces of an attributed string laid out by shared code) --- */

/* The layout of a run, measured on a surface of its own or made for the context */
static CRTextLayoutRef _cr_run_layout(CGContextRef context, NSString *family, CGFloat size,
                                      CRFontTraits traits, const char *utf8, size_t byteLength) {
    if (byteLength > (size_t)INT_MAX) byteLength = INT_MAX;
    return _cr_make_layout(context, utf8, utf8 ? (int)byteLength : 0, family, size, traits, CRTextAlignmentLeft, 0);
}

void _crb_font_metrics(NSString *family, CGFloat size, CRFontTraits traits, CGFloat *ascent, CGFloat *descent,
                       CGFloat *leading) {
    CGFloat a = 0, d = 0, l = 0;
    CRTextLayoutRef layout = _cr_run_layout(NULL, family, size, traits, "H", 1);
    if (layout) {
        PangoLayout *pl = _cr_layout(layout);
        PangoFontMetrics *metrics = pango_context_get_metrics(pango_layout_get_context(pl),
                                                              pango_layout_get_font_description(pl), NULL);
        a = (CGFloat)pango_font_metrics_get_ascent(metrics) / PANGO_SCALE;
        d = (CGFloat)pango_font_metrics_get_descent(metrics) / PANGO_SCALE;
        pango_font_metrics_unref(metrics);
        PangoRectangle logical;
        pango_layout_line_get_extents(pango_layout_get_line_readonly(pl, 0), NULL, &logical);
        l = (CGFloat)logical.height / PANGO_SCALE - a - d;
        if (l < 0) l = 0;
        _crb_text_release(layout);
    }
    if (ascent) *ascent = a;
    if (descent) *descent = d;
    if (leading) *leading = l;
}

/* (gives the layout back) */
static CGFloat _cr_run_advance(CRTextLayoutRef layout) {
    if (!layout) return 0;
    PangoRectangle logical;
    pango_layout_line_get_extents(pango_layout_get_line_readonly(_cr_layout(layout), 0), NULL, &logical);
    _crb_text_release(layout);
    return (CGFloat)logical.width / PANGO_SCALE;
}

CGFloat _crb_text_measure_run(NSString *family, CGFloat size, CRFontTraits traits, const char *utf8,
                              size_t byteLength) {
    if (!utf8 || !byteLength) return 0;
    return _cr_run_advance(_cr_run_layout(NULL, family, size, traits, utf8, byteLength));
}

/* Pango rounds the places of the letters in the user space, as its transform is: the scale of a window's surface doesn't
   count, one which is set for a bitmap does. */
CGFloat _crb_text_measure_drawn_run(CGContextRef context, NSString *family, CGFloat size, CRFontTraits traits,
                                    const char *utf8, size_t byteLength) {
    if (!context || !utf8 || !byteLength || _cr_cg_singular(context)) return 0;
    return _cr_run_advance(_cr_run_layout(context, family, size, traits, utf8, byteLength));
}

void _crb_text_draw_run(CGContextRef context, CGFloat x, CGFloat baselineY, NSString *family, CGFloat size,
                        CRFontTraits traits, const CGFloat rgba[4], const char *utf8, size_t byteLength) {
    if (!context || !utf8 || !byteLength || _cr_cg_singular(context)) return;
    CRTextLayoutRef layout = _cr_run_layout(context, family, size, traits, utf8, byteLength);
    if (!layout) return;
    cairo_set_source_rgba(context, rgba[0], rgba[1], rgba[2], rgba[3] * _crb_context_alpha(context));
    /* the origin of a line of Pango is on its baseline */
    cairo_move_to(context, x, baselineY);
    _cr_cg_begin_mask(context);
    pango_cairo_show_layout_line(context, pango_layout_get_line_readonly(_cr_layout(layout), 0));
    _cr_cg_end_mask(context);
    cairo_set_source_rgba(context, rgba[0], rgba[1], rgba[2], rgba[3]);
    _crb_text_release(layout);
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
    if (!layout || !context || _cr_cg_singular(context)) return;
    cairo_set_source_rgba(context, rgba[0], rgba[1], rgba[2], rgba[3] * _crb_context_alpha(context));
    _cr_cg_begin_mask(context);
    pango_cairo_show_layout(context, _cr_layout(layout));
    _cr_cg_end_mask(context);
    cairo_set_source_rgba(context, rgba[0], rgba[1], rgba[2], rgba[3]);
}

void _crb_text_release(CRTextLayoutRef layout) {
    if (layout) g_object_unref(_cr_layout(layout));
}

/* --- Whether a family exists --- */

/* Fontconfig compares family names without regard to case and blanks */
static BOOL _cr_same_family(const char *a, const char *b) {
    for (;;) {
        while (*a == ' ') a++;
        while (*b == ' ') b++;
        if (g_ascii_tolower(*a) != g_ascii_tolower(*b)) return NO;
        if (!*a) return YES;
        a++;
        b++;
    }
}

static BOOL _cr_family_installed(PangoFontFamily **families, int count, const char *name) {
    for (int i = 0; i < count; i++) {
        const char *family = pango_font_family_get_name(families[i]);
        if (family && _cr_same_family(family, name)) return YES;
    }
    return NO;
}

static BOOL _cr_family_generic(const char *name) {
    static const char *const generic[] = { "sans-serif", "sans", "serif", "monospace", "mono", "cursive", "fantasy",
                                           "system-ui", "emoji", "math" };
    for (size_t i = 0; i < sizeof(generic) / sizeof(generic[0]); i++) {
        if (_cr_same_family(generic[i], name)) return YES;
    }
    return NO;
}

/* The few functions of fontconfig used here. Pango has loaded the library, but its headers and its name for the linker
   are not there wherever GTK is, so they are looked up. */
typedef struct {
    int type;
    union { const char *string; double number; } u;
} CRFcValue;                                /* FcValue */
enum { CRFcTypeString = 3, CRFcWeak = 0 };  /* FcTypeString, FcValueBindingWeak */
typedef struct {
    void *(*create)(void);
    int (*addString)(void *pattern, const char *object, const unsigned char *string);
    int (*substitute)(void *config, void *pattern, int kind);
    int (*get)(const void *pattern, const char *object, int index, CRFcValue *value, int *binding);
    void (*destroy)(void *pattern);
} CRFontconfig;

static const CRFontconfig *_cr_fontconfig(void) {
    static CRFontconfig fc;
    static BOOL found;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *lib = dlopen("libfontconfig.so.1", RTLD_LAZY);
        if (!lib) return;
        *(void **)&fc.create = dlsym(lib, "FcPatternCreate");
        *(void **)&fc.addString = dlsym(lib, "FcPatternAddString");
        *(void **)&fc.substitute = dlsym(lib, "FcConfigSubstitute");
        *(void **)&fc.get = dlsym(lib, "FcPatternGetWithBinding");
        *(void **)&fc.destroy = dlsym(lib, "FcPatternDestroy");
        found = fc.create && fc.addString && fc.substitute && fc.get && fc.destroy;
    });
    return found ? &fc : NULL;
}

/* A family which is not installed exists all the same when the configuration of fontconfig has an alias for it. Every
   name, also an unknown one, gets families to fall back to: those are bound weakly and come after the name. An alias
   made on purpose is bound as strongly as the name ("Helvetica" is Nimbus Sans or Liberation Sans, "mono" is
   monospace), or, for the <prefer> of a user's own configuration, comes before the name. */
static BOOL _cr_family_aliased(PangoFontFamily **families, int count, const char *name) {
    const CRFontconfig *fc = _cr_fontconfig();
    if (!fc) return YES; /* (not to be told: the replacement is better than no font) */
    void *pattern = fc->create();
    if (!pattern) return YES;
    fc->addString(pattern, "family", (const unsigned char *)name);
    fc->substitute(NULL, pattern, 0 /* FcMatchPattern */);
    BOOL aliased = NO, before = YES;
    CRFcValue value;
    int binding = CRFcWeak;
    for (int i = 0; !aliased && fc->get(pattern, "family", i, &value, &binding) == 0 /* FcResultMatch */; i++) {
        if (value.type != CRFcTypeString || !value.u.string) continue;
        if (_cr_same_family(value.u.string, name)) before = NO;
        if (!before && binding == CRFcWeak) continue;
        aliased = _cr_family_generic(value.u.string) || _cr_family_installed(families, count, value.u.string);
    }
    fc->destroy(pattern);
    return aliased;
}

BOOL _crb_font_family_exists(NSString *family) {
    const char *name = [family UTF8String];
    PangoFontMap *fm = pango_cairo_font_map_get_default();
    if (!name || !*name || !fm) return NO;
    PangoFontFamily **families = NULL;
    int count = 0;
    pango_font_map_list_families(fm, &families, &count);
    BOOL exists = _cr_family_installed(families, count, name) || _cr_family_aliased(families, count, name);
    g_free(families);
    return exists;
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
