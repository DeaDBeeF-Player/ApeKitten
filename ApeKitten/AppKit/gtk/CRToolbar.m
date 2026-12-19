/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The looks of the toolbar's widgets on GTK (the classes are styled in CRApp.m) */

#import "../_CRAppKitInternal.h"
#import "../backend/_crb_toolbar.h"

static void _cr_release_object(void *p) { if (p) (void)CFBridgingRelease(p); }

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
    GtkWidget *icon = _cr_trimmed_image_widget_for_nsimage(image, 20, nil);
    if (!icon) return NO;
    g_object_set_data_full(G_OBJECT(button), "cr-icon-image", (void *)CFBridgingRetain(image),
                           (GDestroyNotify)_cr_release_object);
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    _cr_gtk_box_append(box, icon);
    _cr_gtk_box_append(box, gtk_label_new(label ? [label UTF8String] : ""));
    _cr_gtk_set_child(button, box);
    _cr_gtk_add_class(button, "cr-with-icon");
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

void _crb_toolbar_item_set_selected(CRViewPeer peer, BOOL selected) {
    GtkWidget *w = (GtkWidget *)peer;
    if (selected) {
        _cr_gtk_add_class(w, "cr-selected");
    } else {
        _cr_gtk_remove_class(w, "cr-selected");
    }
    /* The picture of an item with one is drawn in the accent colour while it is selected */
    NSImage *image = (__bridge NSImage *)g_object_get_data(G_OBJECT(w), "cr-icon-image");
    GtkWidget *box = GTK_IS_BUTTON(w) ? _cr_gtk_get_child(w) : NULL;
    GtkWidget *oldIcon = box ? _cr_gtk_first_child(box) : NULL;
    if (image && oldIcon) {
        GtkWidget *newIcon = _cr_trimmed_image_widget_for_nsimage(image, 20, selected ? [NSColor controlAccentColor] : nil);
        if (newIcon) {
            _cr_gtk_box_remove(box, oldIcon);
            _cr_gtk_box_prepend(box, newIcon);
        }
    }
}
