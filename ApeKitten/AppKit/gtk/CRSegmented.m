/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The segmented control (a linked GtkBox of GtkToggleButton) and the color well on GTK (backend/_crb_control.h) */

#import "_cr_internal_gtk.h"
#import "../_CRContainers.h"

/* --- Segmented control --- */

static void _cr_seg_release_image(gpointer p) { if (p) (void)CFBridgingRelease(p); }

#if CR_GTK == 3
/* GTK 3 toggle buttons have no group (_cr_gtk_toggle_set_group does nothing there): a control which selects one
   segment turns the others off itself. Used with _cr_gtk_foreach_child; `keep` is the segment which stays on. */
static void _cr_segment_deactivate_cb(GtkWidget *button, gpointer keep) {
    if (button != keep && GTK_IS_TOGGLE_BUTTON(button) && gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(button))) {
        /* sends "clicked" as well as "toggled": -[NSSegmentedControl _segmentClicked:] ignores it */
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(button), FALSE);
    }
}
#endif

static void _cr_segment_clicked_cb(GtkWidget *button, gpointer user_data) {
    NSSegmentedControl *sc = (__bridge NSSegmentedControl *)user_data;
    int tag = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button), "cr-segment"));
    if (tag > 0) {
        [sc _segmentClicked:tag - 1];
    }
}

/* The button for a segment, or NULL */
static GtkWidget *_cr_segment_button(CRViewPeer peer, NSInteger segment) {
    if (segment < 0) return NULL;
    GtkWidget *c = _cr_gtk_first_child((GtkWidget *)peer);
    for (NSInteger i = 0; c && i < segment; i++) c = _cr_gtk_next_sibling(c);
    return c;
}

CRViewPeer _crb_segmented_create(void) {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    _cr_gtk_add_class(box, "linked");
    _cr_gtk_add_class(box, "cr-segmented");
    return box;
}

void _crb_segmented_set_count(CRViewPeer peer, NSSegmentedControl *control, NSInteger count, BOOL selectOne) {
    GtkWidget *box = (GtkWidget *)peer;
    GtkWidget *c;
    while ((c = _cr_gtk_first_child(box)) != NULL) {
        _cr_gtk_box_remove(box, c);
    }
    GtkWidget *firstGroup = NULL;
    for (NSInteger i = 0; i < count; i++) {
        GtkWidget *tb = gtk_toggle_button_new_with_label("");
        _cr_gtk_button_ellipsize(tb);
        if (selectOne) {
            if (firstGroup) {
                _cr_gtk_toggle_set_group(tb, firstGroup);
            } else {
                firstGroup = tb;
            }
        }
        g_object_set_data(G_OBJECT(tb), "cr-segment", GINT_TO_POINTER((int)i + 1));
        g_signal_connect(tb, "clicked", G_CALLBACK(_cr_segment_clicked_cb), (__bridge void *)control);
        gtk_widget_set_hexpand(tb, gtk_box_get_homogeneous(GTK_BOX(box))); /* equal segments, see _crb_segmented_set_equal */
        _cr_gtk_box_append(box, tb);
    }
    _CRViewApplyFocusPolicy(control, box);
}

void _crb_segmented_release(CRViewPeer peer, void *control) {
    _CRDisconnectWidgetTreeSignals((GtkWidget *)peer, control);
}

void _crb_segment_set_label(CRViewPeer peer, NSInteger segment, NSString *label) {
    GtkWidget *c = _cr_segment_button(peer, segment);
    if (c && GTK_IS_BUTTON(c)) {
        gtk_button_set_label(GTK_BUTTON(c), label ? [label UTF8String] : "");
        _cr_gtk_button_ellipsize(c);
    }
}

BOOL _crb_segment_is_on(CRViewPeer peer, NSInteger segment) {
    GtkWidget *b = _cr_segment_button(peer, segment);
    return b && GTK_IS_TOGGLE_BUTTON(b) && gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(b));
}

void _crb_segment_set_on(CRViewPeer peer, NSInteger segment, BOOL on) {
    GtkWidget *b = _cr_segment_button(peer, segment);
    if (b && GTK_IS_TOGGLE_BUTTON(b)) {
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(b), on ? TRUE : FALSE);
    }
}

void _crb_segmented_keep_one(CRViewPeer peer, NSInteger segment) {
#if CR_GTK == 3
    GtkWidget *b = _cr_segment_button(peer, segment);
    /* the chosen segment stays on, also when it was on before (a group of GTK 4 does that) */
    if (b && GTK_IS_TOGGLE_BUTTON(b) && !gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(b))) {
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(b), TRUE);
    }
    _cr_gtk_foreach_child((GtkWidget *)peer, _cr_segment_deactivate_cb, b);
#else
    (void)peer; (void)segment;
#endif
}

void _crb_segmented_turn_off_others(CRViewPeer peer, NSInteger segment) {
#if CR_GTK == 3
    GtkWidget *b = _cr_segment_button(peer, segment);
    if (b && GTK_IS_TOGGLE_BUTTON(b)) {
        _cr_gtk_foreach_child((GtkWidget *)peer, _cr_segment_deactivate_cb, b);
    }
#else
    (void)peer; (void)segment;
#endif
}

void _crb_segment_set_width(CRViewPeer peer, NSInteger segment, CGFloat width) {
    GtkWidget *b = _cr_segment_button(peer, segment);
    if (b) {
        /* A width of 0 means automatic */
        gtk_widget_set_size_request(b, width > 0.0 ? (int)width : -1, -1);
    }
}

void _crb_segment_set_tooltip(CRViewPeer peer, NSInteger segment, NSString *toolTip) {
    GtkWidget *b = _cr_segment_button(peer, segment);
    if (b) {
        gtk_widget_set_tooltip_text(b, toolTip ? [toolTip UTF8String] : NULL);
    }
}

BOOL _crb_segment_set_image(CRViewPeer peer, NSInteger segment, NSImage *image, NSString *label) {
    GtkWidget *b = _cr_segment_button(peer, segment);
    if (!b || !GTK_IS_BUTTON(b)) return NO;
    GtkWidget *img = _cr_image_widget_for_nsimage(image, 16);
    /* kept to build the picture again after a theme change (a widget holds a copy of the pixels) */
    g_object_set_data_full(G_OBJECT(b), "cr-seg-image", image ? (void *)CFBridgingRetain(image) : NULL,
                           image ? _cr_seg_release_image : NULL);
    if (img) {
        _cr_gtk_set_child(b, img);
    } else {
        /* no image: fall back to the label */
        gtk_button_set_label(GTK_BUTTON(b), [label UTF8String]);
        _cr_gtk_button_ellipsize(b);
    }
    return YES;
}

void _crb_segmented_refresh_images(CRViewPeer peer) {
    for (GtkWidget *b = _cr_gtk_first_child((GtkWidget *)peer); b; b = _cr_gtk_next_sibling(b)) {
        NSImage *image = (__bridge NSImage *)g_object_get_data(G_OBJECT(b), "cr-seg-image");
        if (!image || !GTK_IS_BUTTON(b)) continue;
        GtkWidget *img = _cr_image_widget_for_nsimage(image, 16);
        if (img) _cr_gtk_set_child(b, img);
    }
}

/* Equal segments: the buttons share the width (homogeneous box) and take what the control is given */
void _crb_segmented_set_equal(CRViewPeer peer, BOOL equal) {
    GtkWidget *box = (GtkWidget *)peer;
    gtk_box_set_homogeneous(GTK_BOX(box), equal ? TRUE : FALSE);
    for (GtkWidget *c = _cr_gtk_first_child(box); c; c = _cr_gtk_next_sibling(c)) {
        gtk_widget_set_hexpand(c, equal ? TRUE : FALSE);
    }
    gtk_widget_set_hexpand(box, equal ? TRUE : FALSE);
}

/* GTK's "linked" buttons are rounded at the ends of the row and square inside; a square group only gets a class */
void _crb_segmented_set_square(CRViewPeer peer, BOOL square) {
    GtkWidget *box = (GtkWidget *)peer;
    if (square) _cr_gtk_add_class(box, "cr-segmented-square");
    else _cr_gtk_remove_class(box, "cr-segmented-square");
}

void _crb_segment_set_enabled(CRViewPeer peer, NSInteger segment, BOOL enabled) {
    GtkWidget *b = _cr_segment_button(peer, segment);
    if (b) {
        gtk_widget_set_sensitive(b, enabled ? TRUE : FALSE);
    }
}

/* --- Color well (GTK4 GtkColorDialogButton) --- */

#if CR_GTK == 4
/* Fires when the user picks a colour in the dialog (and also for set_rgba, which -setColor: filters out). */
static void _cr_color_well_rgba_cb(GObject *button, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    (void)button;
    [(__bridge NSColorWell *)user_data _peerColorChanged];
}
#else
/* GTK 3: a GtkColorButton, which opens a GtkColorChooserDialog. "color-set" comes only for a colour
   picked by the user, not for gtk_color_chooser_set_rgba. */
static void _cr_color_well_color_set_cb(GtkColorButton *button, gpointer user_data) {
    (void)button;
    [(__bridge NSColorWell *)user_data _peerColorChanged];
}
#endif

CRViewPeer _crb_color_well_create(void *well) {
#if CR_GTK == 4
    GtkColorDialog *dlg = gtk_color_dialog_new();
    gtk_color_dialog_set_with_alpha(dlg, TRUE);
    GtkWidget *button = gtk_color_dialog_button_new(dlg);
    g_signal_connect(button, "notify::rgba", G_CALLBACK(_cr_color_well_rgba_cb), well);
    return button;
#else
    GtkWidget *button = gtk_color_button_new();
    gtk_color_chooser_set_use_alpha(GTK_COLOR_CHOOSER(button), TRUE);
    g_signal_connect(button, "color-set", G_CALLBACK(_cr_color_well_color_set_cb), well);
    return button;
#endif
}

void _crb_color_well_set_color(CRViewPeer peer, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    GdkRGBA rgba = { (float)red, (float)green, (float)blue, (float)alpha };
#if CR_GTK == 4
    gtk_color_dialog_button_set_rgba(GTK_COLOR_DIALOG_BUTTON(peer), &rgba);
#else
    gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(peer), &rgba);
#endif
}

BOOL _crb_color_well_color(CRViewPeer peer, CGFloat *red, CGFloat *green, CGFloat *blue, CGFloat *alpha) {
#if CR_GTK == 4
    const GdkRGBA *rgba = gtk_color_dialog_button_get_rgba(GTK_COLOR_DIALOG_BUTTON(peer));
#else
    GdkRGBA picked;
    gtk_color_chooser_get_rgba(GTK_COLOR_CHOOSER(peer), &picked);
    const GdkRGBA *rgba = &picked;
#endif
    if (!rgba) return NO;
    *red = rgba->red;
    *green = rgba->green;
    *blue = rgba->blue;
    *alpha = rgba->alpha;
    return YES;
}
