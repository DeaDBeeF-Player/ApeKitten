/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The expansion tool tip (backend/_crb_view.h) on GTK 3: a popup window with the look which the theme gives tool tips (the
 * CSS node "tooltip"), but without their padding and round corners, so that the text covers the one it stands for. GTK's own
 * tool tips cannot be used: they come below the pointer. Each one is a new window, which is placed as it is made.
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../_CRControls.h"
#import "../_CRView.h"
#include <math.h>

#define CR_PADDING_X 2 /* at the sides: the CSS in gtk/CRApp.m */

typedef struct { GtkWindow parent_instance; } _CRExpansionTip;
typedef struct { GtkWindowClass parent_class; } _CRExpansionTipClass;
G_DEFINE_TYPE(_CRExpansionTip, _cr_expansion_tip, GTK_TYPE_WINDOW)

/* Themes make tool tips a little transparent: the text below, which begins in the same place, would show through */
static gboolean _cr_expansion_tip_draw(GtkWidget *widget, cairo_t *cr) {
    cairo_save(cr);
    cairo_set_source_rgb(cr, 0, 0, 0);
    cairo_paint(cr);
    cairo_restore(cr);
    return GTK_WIDGET_CLASS(_cr_expansion_tip_parent_class)->draw(widget, cr);
}

static void _cr_expansion_tip_class_init(_CRExpansionTipClass *klass) {
    GTK_WIDGET_CLASS(klass)->draw = _cr_expansion_tip_draw;
    gtk_widget_class_set_css_name(GTK_WIDGET_CLASS(klass), "tooltip");
}

static void _cr_expansion_tip_init(_CRExpansionTip *self) {
    (void)self;
}

static GtkWidget *g_tip;

void _crb_expansion_tip_hide(void) {
    if (g_tip) gtk_widget_destroy(g_tip);
}

/* The tool tip comes up under the pointer, and has input for the moment until its shape is set: X11 tells the window below
   that the pointer has left it, and right after that that it is back */
gboolean _cr_expansion_tip_made_leave(GtkWidget *toplevel, const GdkEvent *event) {
    GdkWindow *tip = g_tip && gtk_widget_get_mapped(g_tip) ? gtk_widget_get_window(g_tip) : NULL;
    GdkWindow *below = gtk_widget_get_window(toplevel);
    if (!tip || !below || !event || event->type != GDK_LEAVE_NOTIFY) return FALSE;
    GdkWindow *const windows[] = { tip, below };
    for (int i = 0; i < 2; i++) {
        int x = 0, y = 0;
        gdk_window_get_origin(windows[i], &x, &y);
        double dx = event->crossing.x_root - x, dy = event->crossing.y_root - y;
        if (dx < 0 || dy < 0 || dx >= gdk_window_get_width(windows[i]) || dy >= gdk_window_get_height(windows[i])) return FALSE;
    }
    return TRUE;
}

BOOL _crb_expansion_tip_show(CRViewPeer peer, NSString *text, NSFont *font, NSRect textRect) {
    _crb_expansion_tip_hide();
    GtkWidget *widget = (GtkWidget *)peer;
    GtkWidget *top = widget ? _cr_gtk_toplevel(widget) : NULL;
    GdkWindow *parent = top && gtk_widget_get_mapped(widget) ? gtk_widget_get_window(top) : NULL;
    int x = 0, y = 0;
    if (!parent || !gtk_widget_translate_coordinates(widget, top, 0, 0, &x, &y)) return NO;

    g_tip = g_object_new(_cr_expansion_tip_get_type(), "type", GTK_WINDOW_POPUP, NULL);
    g_object_add_weak_pointer(G_OBJECT(g_tip), (gpointer *)&g_tip);
    GtkWindow *window = GTK_WINDOW(g_tip);
    gtk_window_set_type_hint(window, GDK_WINDOW_TYPE_HINT_TOOLTIP);
    gtk_window_set_transient_for(window, GTK_WINDOW(top));
    gtk_window_set_destroy_with_parent(window, TRUE);
    gtk_window_set_accept_focus(window, FALSE);
    _cr_gtk_add_class(g_tip, "cr-expansion-tip");

    GtkWidget *label = gtk_label_new(text.UTF8String);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END); /* (only where the screen is too narrow for it) */
    gtk_container_add(GTK_CONTAINER(g_tip), label);
    gtk_widget_show(label);
    _crb_control_set_font((CRViewPeer)label, font);

    GtkRequisition size;
    gtk_widget_get_preferred_size(g_tip, NULL, &size);
    GdkRectangle monitor;
    if (_cr_gtk_widget_monitor(top, &monitor, NULL) && size.width > monitor.width) size.width = monitor.width;
    gtk_window_set_default_size(window, size.width, size.height);

    gtk_widget_realize(g_tip);
    /* its text has the middle of the one it stands for */
    GdkRectangle at = { x + (int)floor(NSMinX(textRect)) - CR_PADDING_X,
                        y + (int)floor(NSMidY(textRect) - size.height / 2.0 + 0.5), 1, 1 };
    gdk_window_move_to_rect(gtk_widget_get_window(g_tip), &at, GDK_GRAVITY_NORTH_WEST, GDK_GRAVITY_NORTH_WEST,
                            GDK_ANCHOR_SLIDE_X | GDK_ANCHOR_SLIDE_Y, 0, 0);
    gtk_widget_show(g_tip);
    /* it has no input (not before it is shown: GTK takes a shape which was set until then away as it shows the window) */
    cairo_region_t *none = cairo_region_create();
    gdk_window_input_shape_combine_region(gtk_widget_get_window(g_tip), none, 0, 0);
    cairo_region_destroy(none);
    return YES;
}
