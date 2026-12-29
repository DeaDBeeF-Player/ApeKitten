/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The expansion tool tip (backend/_crb_view.h) on GTK 4: a popover without an arrow, a grab, or input of its own, with the
 * colours of a tool tip (the CSS in gtk/CRApp.m). GTK's own tool tips cannot be used: they come below the pointer.
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../_CRControls.h"
#import "../_CRView.h"
#include <math.h>

#define CR_PADDING_X 2 /* at the sides: the CSS in gtk/CRApp.m */

static GtkWidget *g_tip;

void _crb_expansion_tip_hide(void) {
    GtkWidget *tip = g_tip;
    if (!tip) return;
    gtk_popover_popdown(GTK_POPOVER(tip));
    if (gtk_widget_get_parent(tip)) gtk_widget_unparent(tip);
}

/* The window goes: it must not have the popover as its child any more when it is freed */
static void _cr_window_unmap_cb(GtkWidget *window, gpointer tip) {
    (void)window;
    if (tip == g_tip) _crb_expansion_tip_hide();
}

BOOL _crb_expansion_tip_show(CRViewPeer peer, NSString *text, NSFont *font, NSRect textRect) {
    _crb_expansion_tip_hide();
    GtkWidget *widget = (GtkWidget *)peer;
    GtkWidget *top = widget ? _cr_gtk_toplevel(widget) : NULL;
    double x = 0, y = 0;
    if (!top || !gtk_widget_get_mapped(widget) || !_cr_gtk_translate_point(widget, top, 0, 0, &x, &y)) return NO;

    g_tip = gtk_popover_new();
    g_object_add_weak_pointer(G_OBJECT(g_tip), (gpointer *)&g_tip);
    GtkPopover *popover = GTK_POPOVER(g_tip);
    gtk_popover_set_autohide(popover, FALSE);
    gtk_popover_set_has_arrow(popover, FALSE);
    gtk_popover_set_position(popover, GTK_POS_BOTTOM);
    gtk_widget_set_halign(g_tip, GTK_ALIGN_START); /* (its left edge is that of the rect it points at) */
    gtk_widget_set_can_target(g_tip, FALSE);
    gtk_widget_set_can_focus(g_tip, FALSE);
    gtk_widget_add_css_class(g_tip, "cr-expansion-tip");

    GtkWidget *label = gtk_label_new(text.UTF8String);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END); /* (only where the screen is too narrow for it) */
    gtk_popover_set_child(popover, label);
    _crb_control_set_font((CRViewPeer)label, font);

    gtk_widget_set_parent(g_tip, top); /* (the window places the popovers which are its children) */
    g_signal_connect_object(top, "unmap", G_CALLBACK(_cr_window_unmap_cb), g_tip, 0);
    int height = 0;
    gtk_widget_measure(label, GTK_ORIENTATION_VERTICAL, -1, NULL, &height, NULL, NULL);
    /* its text has the middle of the one it stands for; it opens below this rect */
    GdkRectangle at = { (int)floor(x + NSMinX(textRect)) - CR_PADDING_X,
                        (int)floor(y + NSMidY(textRect) - height / 2.0 + 0.5) - 1, 1, 1 };
    gtk_popover_set_pointing_to(popover, &at);
    gtk_popover_popup(popover);
    return YES;
}
