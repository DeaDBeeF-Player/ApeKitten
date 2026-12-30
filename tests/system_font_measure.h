/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The measures of the system font, asked of Pango itself (not of the library under test), for the expectations which
 * depend on the font: which font the desktop has decides how high a line is and how wide a text. GTK only.
 */
#ifndef APEKITTEN_TEST_SYSTEM_FONT_MEASURE_H
#define APEKITTEN_TEST_SYSTEM_FONT_MEASURE_H

#import <gtk/gtk.h>
#include <stdio.h>

/* The size of a text of one line in the family of the desktop's font, `size` pixels high, as whole pixels. bold without
   a bold face for the family: says so and returns 0 x 0. */
static inline CGSize system_font_text_size(const char *utf8, CGFloat size, BOOL bold) {
    char *name = NULL;
    g_object_get(gtk_settings_get_default(), "gtk-font-name", &name, NULL);
    PangoFontDescription *description = pango_font_description_from_string(name && *name ? name : "Sans");
    g_free(name);
    pango_font_description_set_absolute_size(description, size * PANGO_SCALE);
    pango_font_description_set_weight(description, bold ? PANGO_WEIGHT_BOLD : PANGO_WEIGHT_NORMAL);
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
    cairo_t *cr = cairo_create(surface);
    PangoLayout *layout = pango_cairo_create_layout(cr);
    pango_layout_set_font_description(layout, description);
    pango_layout_set_text(layout, utf8, -1);
    int width = 0, height = 0;
    pango_layout_get_pixel_size(layout, &width, &height);
    if (bold) {
        PangoLayoutIter *iter = pango_layout_get_iter(layout);
        PangoLayoutRun *run = pango_layout_iter_get_run_readonly(iter);
        PangoFontDescription *face = run ? pango_font_describe(run->item->analysis.font) : NULL;
        if (!face || pango_font_description_get_weight(face) < PANGO_WEIGHT_SEMIBOLD) {
            fprintf(stderr, "    no bold face is installed for the font \"%s\" (on Debian and Ubuntu the package "
                            "fonts-noto-core has that of Noto Sans)\n", pango_font_description_get_family(description));
            width = height = 0;
        }
        if (face) pango_font_description_free(face);
        pango_layout_iter_free(iter);
    }
    g_object_unref(layout);
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
    pango_font_description_free(description);
    return CGSizeMake(width, height);
}

/* The height of a line of the system font */
static inline CGFloat system_font_line_height(CGFloat size) {
    return system_font_text_size("Hxgp", size, NO).height;
}

#endif
