/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRViewWidget.m (GTK 4): the widget of an NSView, a GtkWidget with its own layout. The measuring and the allocation of
 * the subviews are in gtk/CRViewLayout.m (_cr_al_*_impl), the painting in gtk/CRView.m (_cr_view_*); this file is the
 * GObject type and the entry points of GTK 4 for them. The GTK 3 counterpart is gtk3/CRViewWidget.m.
 */
#include "../gtk/_cr_backend.h"
#import "../backend/_crb_view.h"

/* --- Custom GTK4 Widget for Auto Layout Container (Cassowary-driven) --- */

typedef struct {
    GtkWidgetClass parent_class;
} _CRAutoLayoutGtkWidgetClass;

G_DEFINE_TYPE(_CRAutoLayoutGtkWidget, _cr_auto_layout_gtk_widget, GTK_TYPE_WIDGET)

static GtkSizeRequestMode _cr_al_get_request_mode(GtkWidget *widget) {
    return _cr_al_get_request_mode_impl(widget);
}

static void _cr_al_measure(GtkWidget *widget, GtkOrientation orientation, int for_size,
                           int *minimum, int *natural, int *min_baseline, int *nat_baseline) {
    *min_baseline = -1;
    *nat_baseline = -1;
    _cr_al_measure_impl(widget, orientation, for_size, minimum, natural);
}

static void _cr_al_size_allocate(GtkWidget *widget, int width, int height, int baseline) {
    (void)baseline;
    _cr_al_allocate_impl(widget, width, height);
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        if (GTK_IS_POPOVER(c)) {
            gtk_popover_present(GTK_POPOVER(c));
        }
    }
}

static void _cr_al_snapshot(GtkWidget *widget, GtkSnapshot *snapshot) {
    int w = gtk_widget_get_width(widget);
    int h = gtk_widget_get_height(widget);
    double radius = 0;
    gboolean clips = _cr_view_clips_children(widget, w, h, &radius);
    if (_cr_view_paint_needed(widget, w, h)) {
        /* what the painting autoreleases goes when it is done (not when the program ends) */
        @autoreleasepool {
            graphene_rect_t bounds = GRAPHENE_RECT_INIT(0, 0, (float)w, (float)h);
            GdkRectangle shadow;
            if (_cr_view_has_shadow(widget, w, h, &shadow)) {
                graphene_rect_t outside = GRAPHENE_RECT_INIT((float)shadow.x, (float)shadow.y, (float)shadow.width,
                                                             (float)shadow.height);
                cairo_t *cr = gtk_snapshot_append_cairo(snapshot, clips ? &bounds : &outside);
                _cr_view_paint_shadow(widget, cr, w, h);
                cairo_destroy(cr);
            }
            cairo_t *cr = gtk_snapshot_append_cairo(snapshot, &bounds);
            _cr_view_paint(widget, cr, w, h);
            cairo_destroy(cr);
        }
    }
    if (clips) {
        GskRoundedRect shape;
        gsk_rounded_rect_init_from_rect(&shape, &GRAPHENE_RECT_INIT(0, 0, (float)w, (float)h), (float)radius);
        gtk_snapshot_push_rounded_clip(snapshot, &shape);
    }
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        gtk_widget_snapshot_child(widget, c, snapshot);
    }
    if (clips) gtk_snapshot_pop(snapshot);
    if (_cr_view_has_border(widget, w, h)) {
        @autoreleasepool {
            graphene_rect_t bounds = GRAPHENE_RECT_INIT(0, 0, (float)w, (float)h);
            cairo_t *cr = gtk_snapshot_append_cairo(snapshot, &bounds);
            _cr_view_paint_border(widget, cr, w, h);
            cairo_destroy(cr);
        }
    }
}

static void _cr_al_dispose(GObject *object) {
    GtkWidget *widget = GTK_WIDGET(object);
    GtkWidget *child;
    while ((child = gtk_widget_get_first_child(widget)) != NULL) {
        gtk_widget_unparent(child);
    }
    G_OBJECT_CLASS(_cr_auto_layout_gtk_widget_parent_class)->dispose(object);
}

static void _cr_auto_layout_gtk_widget_class_init(_CRAutoLayoutGtkWidgetClass *klass) {
    G_OBJECT_CLASS(klass)->dispose = _cr_al_dispose;
    GTK_WIDGET_CLASS(klass)->get_request_mode = _cr_al_get_request_mode;
    GTK_WIDGET_CLASS(klass)->measure = _cr_al_measure;
    GTK_WIDGET_CLASS(klass)->size_allocate = _cr_al_size_allocate;
    GTK_WIDGET_CLASS(klass)->snapshot = _cr_al_snapshot;
}

static void _cr_auto_layout_gtk_widget_init(_CRAutoLayoutGtkWidget *self) {
    self->objc_container = NULL;
    self->has_draw = FALSE;
}

/* --- The interface of _cr_backend.h --- */

GtkWidget *_cr_view_widget_new(void *objc_view, gboolean has_draw, gboolean has_custom_layout) {
    _CRAutoLayoutGtkWidget *custom = g_object_new(_cr_auto_layout_gtk_widget_get_type(), NULL);
    custom->objc_container = objc_view;
    custom->has_draw = has_draw;
    custom->has_custom_layout = has_custom_layout;
    return GTK_WIDGET(custom);
}

gboolean _cr_view_widget_is_view(GtkWidget *widget) {
    return widget && G_TYPE_CHECK_INSTANCE_TYPE(widget, _cr_auto_layout_gtk_widget_get_type());
}

/* (not painted on GTK 4 yet) */
int _crb_view_draw_focus_mark(CRViewPeer peer, CGContextRef c, CGRect rect) {
    (void)peer; (void)c; (void)rect;
    return 0;
}

void _cr_widget_paint_picture(GtkWidget *widget, cairo_t *cr) {
    GdkPaintable *paintable = gtk_widget_paintable_new(widget);
    int width = gdk_paintable_get_intrinsic_width(paintable), height = gdk_paintable_get_intrinsic_height(paintable);
    if (width > 0 && height > 0) {
        GtkSnapshot *snapshot = gtk_snapshot_new();
        gdk_paintable_snapshot(paintable, snapshot, width, height);
        GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
        if (node) {
            gsk_render_node_draw(node, cr);
            gsk_render_node_unref(node);
        }
    }
    g_object_unref(paintable);
}

void _cr_view_widget_add(GtkWidget *widget, GtkWidget *child) {
    gtk_widget_set_parent(child, widget);
}

void _cr_view_widget_replace(GtkWidget *widget, GtkWidget *old, GtkWidget *child) {
    gtk_widget_insert_before(child, widget, old);
    gtk_widget_unparent(old);
}

void _cr_view_widget_restack(GtkWidget *widget, GtkWidget *child, GtkWidget *sibling, gboolean above) {
    /* both move a child which has this parent already */
    if (above) gtk_widget_insert_after(child, widget, sibling);
    else gtk_widget_insert_before(child, widget, sibling);
    gtk_widget_queue_draw(widget);
}
