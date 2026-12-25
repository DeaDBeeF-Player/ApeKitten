/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The looks of the toolbar's widgets on GTK (the classes are styled in CRApp.m) */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_theme.h"
#import "../backend/_crb_toolbar.h"

static void _cr_release_object(void *p) { if (p) (void)CFBridgingRelease(p); }
static void _cr_toolbar_item_state_flags_cb(GtkWidget *w, GtkStateFlags previous, gpointer user_data);

void _crb_toolbar_set_expands(CRViewPeer peer, BOOL horizontally) {
    gtk_widget_set_hexpand((GtkWidget *)peer, horizontally ? TRUE : FALSE);
    gtk_widget_set_vexpand((GtkWidget *)peer, FALSE);
}

void _crb_toolbar_style_sidebar_toggle(CRViewPeer peer) {
    _cr_gtk_add_class((GtkWidget *)peer, "cr-sidebar-toggle");
}

void _crb_toolbar_style_button(CRViewPeer peer) {
    _cr_gtk_add_class((GtkWidget *)peer, "cr-toolbar-item");
}

BOOL _crb_toolbar_button_set_picture(CRViewPeer peer, NSImage *image, NSString *label) {
    GtkWidget *button = (GtkWidget *)peer;
    /* As AppKit's preferences toolbar: the whole picture at its size in points (a 32 pt canvas with the glyph inside,
       not cut to the glyph), at the top of an item 48 pt high, the label (11 pt, CSS) under it */
    GtkWidget *icon = _cr_trimmed_image_widget_for_nsimage(image, 0, nil, NO);
    if (!icon) return NO;
    g_object_set_data_full(G_OBJECT(button), "cr-icon-image", (void *)CFBridgingRetain(image),
                           (GDestroyNotify)_cr_release_object);
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    _cr_gtk_box_append(box, icon);
    GtkWidget *text = gtk_label_new(label ? [label UTF8String] : "");
    gtk_widget_set_valign(text, GTK_ALIGN_START);
    gtk_widget_set_valign(box, GTK_ALIGN_START);
    _cr_gtk_box_append(box, text);
    gtk_widget_set_size_request(button, -1, 48);
    _cr_gtk_set_child(button, box);
    _cr_gtk_add_class(button, "cr-with-icon");
    /* the picture follows the window's active state */
    g_signal_connect(button, "state-flags-changed", G_CALLBACK(_cr_toolbar_item_state_flags_cb), NULL);
    return YES;
}

/* AppKit selects a selectable toolbar item when it is clicked, before the program's action runs; here after,
   which only matters to an action that reads the selection */
static void _cr_toolbar_item_clicked_cb(GtkButton *button, gpointer user_data) {
    NSToolbar *toolbar = (__bridge NSToolbar *)user_data;
    const char *ident = g_object_get_data(G_OBJECT(button), "cr-toolbar-ident");
    if (ident) toolbar.selectedItemIdentifier = @(ident);
}

void _crb_toolbar_button_selects(CRViewPeer peer, NSToolbar *toolbar, NSString *identifier) {
    g_object_set_data_full(G_OBJECT(peer), "cr-toolbar-ident", g_strdup([identifier UTF8String]), g_free);
    g_signal_connect(peer, "clicked", G_CALLBACK(_cr_toolbar_item_clicked_cb), (__bridge void *)toolbar);
}

/* The template picture of an item is drawn in the accent colour while the item is selected and its window is the
   active one; in a window which is not, at half strength (as AppKit does); a picture which is not a template keeps
   its colours. The colour is part of the picture's pixels, so the picture is made again when its colour changes (the
   item's selection, its window's backdrop state or the theme, which the CSS follows for the label and the
   background). */

/* The accent colour for a picture and a text. Themes make it for a background with white text on it, so on a dark
   window it is too dark: there it is a lighter shade, the same as the label's in CRApp.m. */
static NSColor *_cr_toolbar_accent_colour(void) {
    const CRTheme *theme = _crb_theme();
    if (!theme->dark) return [NSColor controlAccentColor];
    const double white = 0.6;
    CRThemeRGB c = theme->accentBackground;
    return [NSColor colorWithRed:c.r + (1.0 - c.r) * white
                           green:c.g + (1.0 - c.g) * white
                            blue:c.b + (1.0 - c.b) * white
                           alpha:1.0];
}

static void _cr_toolbar_item_refresh_picture(GtkWidget *w) {
    NSImage *image = (__bridge NSImage *)g_object_get_data(G_OBJECT(w), "cr-icon-image");
    if (!image || !image.isTemplate) return;
    BOOL selected = g_object_get_data(G_OBJECT(w), "cr-selected") != NULL;
    BOOL inactive = (gtk_widget_get_state_flags(w) & GTK_STATE_FLAG_BACKDROP) != 0;
    NSColor *colour = inactive ? [[NSColor labelColor] colorWithAlphaComponent:0.5]
                      : selected ? _cr_toolbar_accent_colour()
                                 : [NSColor labelColor];
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [colour getRed:&r green:&g blue:&b alpha:&a];
    char tint[64];
    snprintf(tint, sizeof tint, "%.3f %.3f %.3f %.3f", r, g, b, a);
    if (g_strcmp0(g_object_get_data(G_OBJECT(w), "cr-icon-tint"), tint) == 0) return;
    GtkWidget *box = GTK_IS_BUTTON(w) ? _cr_gtk_get_child(w) : NULL;
    GtkWidget *oldIcon = box ? _cr_gtk_first_child(box) : NULL;
    if (!oldIcon) return;
    GtkWidget *newIcon = _cr_trimmed_image_widget_for_nsimage(image, 0, colour, NO);
    if (!newIcon) return;
    _cr_gtk_box_remove(box, oldIcon);
    _cr_gtk_box_prepend(box, newIcon);
    g_object_set_data_full(G_OBJECT(w), "cr-icon-tint", g_strdup(tint), g_free);
}

static void _cr_toolbar_item_state_flags_cb(GtkWidget *w, GtkStateFlags previous, gpointer user_data) {
    (void)user_data;
    if ((previous ^ gtk_widget_get_state_flags(w)) & GTK_STATE_FLAG_BACKDROP) _cr_toolbar_item_refresh_picture(w);
}

void _crb_toolbar_item_set_selected(CRViewPeer peer, BOOL selected) {
    GtkWidget *w = (GtkWidget *)peer;
    g_object_set_data(G_OBJECT(w), "cr-selected", selected ? GINT_TO_POINTER(1) : NULL);
    if (selected) {
        _cr_gtk_add_class(w, "cr-selected");
    } else {
        _cr_gtk_remove_class(w, "cr-selected");
    }
    _cr_toolbar_item_refresh_picture(w);
}
