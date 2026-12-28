/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRViewWidget.m (GTK 3): the widget of an NSView, a GtkContainer without a window of its own. The measuring and the
 * allocation of the subviews are in gtk/CRViewLayout.m (_cr_al_*_impl), the painting in gtk/CRView.m (_cr_view_*);
 * this file is the GObject type and the entry points of GTK 3 for them. The GTK 4 counterpart is gtk4/CRViewWidget.m.
 *
 * What differs from GTK 4 (measured):
 *  - the widget has no GdkWindow, so GTK sends it no input events: input to views is the job of the toplevel's event
 *    router (gtk3/CRInput.m), not of this widget;
 *  - a GTK 3 allocation is relative to the window of the parent, not to the parent widget: the children are placed by
 *    _cr_gtk_allocate_child, which adds the parent's own allocation origin;
 *  - the draw area is clipped by GTK to the clip of the widget (gtk_widget_set_clip: its allocation, with what sticks
 *    out of it added, _cr_al_own_clip), and the cairo origin of draw is the top left of the widget;
 *  - the container owns the children (a reference each, through gtk_widget_set_parent) and draws them itself, in the
 *    order they were added.
 */
#import <AppKit/AppKit.h>
#include "../gtk/_cr_backend.h"
#import "../_CRView.h"

typedef struct {
    GtkContainerClass parent_class;
} _CRAutoLayoutGtkWidgetClass;

G_DEFINE_TYPE(_CRAutoLayoutGtkWidget, _cr_auto_layout_gtk_widget, GTK_TYPE_CONTAINER)

/* --- Size negotiation --- */

static GtkSizeRequestMode _cr_al_get_request_mode(GtkWidget *widget) {
    return _cr_al_get_request_mode_impl(widget);
}

static void _cr_al_get_preferred_width(GtkWidget *widget, gint *minimum, gint *natural) {
    _cr_al_measure_impl(widget, GTK_ORIENTATION_HORIZONTAL, -1, minimum, natural);
}

static void _cr_al_get_preferred_height(GtkWidget *widget, gint *minimum, gint *natural) {
    _cr_al_measure_impl(widget, GTK_ORIENTATION_VERTICAL, -1, minimum, natural);
}

static void _cr_al_get_preferred_width_for_height(GtkWidget *widget, gint height, gint *minimum, gint *natural) {
    _cr_al_measure_impl(widget, GTK_ORIENTATION_HORIZONTAL, height, minimum, natural);
}

static void _cr_al_get_preferred_height_for_width(GtkWidget *widget, gint width, gint *minimum, gint *natural) {
    _cr_al_measure_impl(widget, GTK_ORIENTATION_VERTICAL, width, minimum, natural);
}

/* --- What shows outside of the widget ---
   GTK draws and invalidates only what is in the clip of a widget. The clip is the allocation until the widget sets another
   one, which GTK then adds to the clips of the widgets around it in the same window. A child which keeps its place is not
   allocated again with its parent and adds nothing then, so the parent goes by the clips of its children, as the containers
   of GTK do. */

/* Whether nothing shows outside: the subviews are cut off at the edges, and the shadow */
static gboolean _cr_al_clips(GtkWidget *widget, int w, int h) {
    double radius = 0;
    return g_object_get_data(G_OBJECT(widget), CR_GTK_CLIPS_KEY) || _cr_view_clips_children(widget, w, h, &radius);
}

static void _cr_al_own_clip(GtkWidget *widget, GtkAllocation *clip) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    gtk_widget_get_allocation(widget, clip);
    if (_cr_al_clips(widget, clip->width, clip->height)) return;
    GdkRectangle part;
    int x = clip->x, y = clip->y;
    if (_cr_view_has_shadow(widget, clip->width, clip->height, &part)) {
        part.x += x;
        part.y += y;
        gdk_rectangle_union(clip, &part, clip);
    }
    for (guint i = 0; i < self->views->len; i++) {
        GtkWidget *child = g_ptr_array_index(self->views, i);
        if (!gtk_widget_get_visible(child) || !gtk_widget_get_child_visible(child)) continue;
        gtk_widget_get_clip(child, &part);
        gdk_rectangle_union(clip, &part, clip);
    }
}

static void _cr_al_size_allocate(GtkWidget *widget, GtkAllocation *allocation) {
    /* the allocation first: the children are placed relative to it */
    gtk_widget_set_allocation(widget, allocation);
    _cr_al_allocate_impl(widget, allocation->width, allocation->height);
    GtkAllocation clip;
    _cr_al_own_clip(widget, &clip);
    gtk_widget_set_clip(widget, &clip);
}

void _cr_view_widget_queue_draw(GtkWidget *widget) {
    gtk_widget_queue_draw(widget);
    if (!gtk_widget_get_visible(widget)) return; /* (allocated when it is shown) */
    GtkAllocation old, clip;
    gtk_widget_get_clip(widget, &old);
    _cr_al_own_clip(widget, &clip);
    if (gdk_rectangle_equal(&old, &clip)) return;
    gtk_widget_set_clip(widget, &clip);
    gtk_widget_queue_draw(widget);
}

/* --- Drawing --- */

static void _cr_al_draw_child(GtkWidget *child, gpointer data) {
    void **args = data;
    gtk_container_propagate_draw(GTK_CONTAINER(args[0]), child, (cairo_t *)args[1]);
}

static gboolean _cr_al_draw(GtkWidget *widget, cairo_t *cr) {
    int w = gtk_widget_get_allocated_width(widget);
    int h = gtk_widget_get_allocated_height(widget);
    if (gtk_widget_get_opacity(widget) <= 0.0) return FALSE; /* (GTK would paint it all and then show nothing of it) */
    gboolean clips = _cr_al_clips(widget, w, h);
    if (_cr_view_paint_needed(widget, w, h)) {
        /* what the painting autoreleases goes when it is done (not when the program ends) */
        @autoreleasepool {
            cairo_save(cr);
            if (!clips) _cr_view_paint_shadow(widget, cr, w, h);
            cairo_rectangle(cr, 0, 0, w, h);
            cairo_clip(cr);
            if (clips) _cr_view_paint_shadow(widget, cr, w, h);
            _cr_view_paint(widget, cr, w, h);
            cairo_restore(cr);
        }
    }
    void *args[2] = { widget, cr };
    cairo_save(cr);
    if (clips) {
        cairo_rectangle(cr, 0, 0, w, h);
        cairo_clip(cr);
    }
    _cr_view_clip_children(widget, cr, w, h); /* (the round corners) */
    gtk_container_forall(GTK_CONTAINER(widget), _cr_al_draw_child, args);
    cairo_restore(cr);
    if (_cr_view_has_border(widget, w, h)) {
        @autoreleasepool {
            cairo_save(cr);
            _cr_view_paint_border(widget, cr, w, h);
            cairo_restore(cr);
        }
    }
    return FALSE;
}

/* --- Children --- */

static void _cr_al_add(GtkContainer *container, GtkWidget *child) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)container;
    g_ptr_array_add(self->views, child);
    gtk_widget_set_parent(child, GTK_WIDGET(container));
}

static void _cr_al_remove(GtkContainer *container, GtkWidget *child) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)container;
    g_ptr_array_remove(self->views, child);
    gtk_widget_unparent(child);
}

static void _cr_al_forall(GtkContainer *container, gboolean include_internals, GtkCallback callback, gpointer data) {
    (void)include_internals;
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)container;
    /* the callback may take children out: walk a copy which holds its own references */
    GPtrArray *copy = g_ptr_array_new_full(self->views->len, g_object_unref);
    for (guint i = 0; i < self->views->len; i++) g_ptr_array_add(copy, g_object_ref(g_ptr_array_index(self->views, i)));
    for (guint i = 0; i < copy->len; i++) callback(g_ptr_array_index(copy, i), data);
    g_ptr_array_unref(copy);
}

static GType _cr_al_child_type(GtkContainer *container) {
    (void)container;
    return GTK_TYPE_WIDGET;
}

/* --- Keyboard focus (Tab) ---
   Every view widget can take the focus (a program can make any view the first responder), but Tab stops only at the
   views which accept the first responder, and it walks the subviews: GtkContainer's own "focus" would stop at every
   container which can take the focus, so the controls inside never got it. The order is AppKit's (_CRKeyViewOrder). */

/* Adds the subviews in the order of Tab */
static void _cr_al_add_in_key_view_order(GPtrArray *seq, GPtrArray *views) {
    NSRect *rects = g_new(NSRect, views->len);
    NSUInteger *order = g_new(NSUInteger, views->len);
    for (guint i = 0; i < views->len; i++) {
        GtkAllocation a; /* (relative to the same parent) */
        gtk_widget_get_allocation(g_ptr_array_index(views, i), &a);
        rects[i] = NSMakeRect(a.x, a.y, a.width, a.height);
    }
    _CRKeyViewOrder(rects, views->len, order);
    for (guint i = 0; i < views->len; i++) g_ptr_array_add(seq, g_ptr_array_index(views, order[i]));
    g_free(rects);
    g_free(order);
}

static gboolean _cr_al_focus(GtkWidget *widget, GtkDirectionType direction) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (!gtk_widget_get_visible(widget) || !gtk_widget_is_sensitive(widget)) return FALSE;
    gboolean backward = direction == GTK_DIR_TAB_BACKWARD || direction == GTK_DIR_UP || direction == GTK_DIR_LEFT;

    /* the sequence: the view itself if it is a stop, then its subviews in order */
    GPtrArray *seq = g_ptr_array_new();
    if (_cr_view_widget_is_tab_stop(widget)) g_ptr_array_add(seq, widget);
    _cr_al_add_in_key_view_order(seq, self->views);

    /* where the focus is now: the view itself, a child, or (-1) outside */
    int current = -1;
    GtkWidget *focusChild = gtk_container_get_focus_child(GTK_CONTAINER(widget));
    for (guint i = 0; i < seq->len; i++) {
        GtkWidget *item = g_ptr_array_index(seq, i);
        if (item == widget ? gtk_widget_is_focus(widget) : item == focusChild) { current = (int)i; break; }
    }

    gboolean moved = FALSE;
    int step = backward ? -1 : 1;
    int i = current;
    if (current >= 0) {
        GtkWidget *item = g_ptr_array_index(seq, current);
        /* a child with the focus inside it may have a next stop of its own */
        if (item != widget && gtk_widget_child_focus(item, direction)) moved = TRUE;
        i += step;
    } else {
        i = backward ? (int)seq->len - 1 : 0;
    }
    for (; !moved && i >= 0 && i < (int)seq->len; i += step) {
        GtkWidget *item = g_ptr_array_index(seq, i);
        if (item == widget) {
            if (gtk_widget_get_mapped(widget)) { gtk_widget_grab_focus(widget); moved = TRUE; }
        } else if (gtk_widget_child_focus(item, direction)) {
            moved = TRUE;
        }
    }
    g_ptr_array_unref(seq);
    return moved;
}

/* Destroying the widget lets the children go, it does not destroy them: the NSViews own them (GTK 4: dispose) */
static void _cr_al_destroy(GtkWidget *widget) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    while (self->views && self->views->len > 0) {
        gtk_container_remove(GTK_CONTAINER(widget), g_ptr_array_index(self->views, self->views->len - 1));
    }
    GTK_WIDGET_CLASS(_cr_auto_layout_gtk_widget_parent_class)->destroy(widget);
}

static void _cr_al_finalize(GObject *object) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)object;
    g_clear_pointer(&self->views, g_ptr_array_unref);
    G_OBJECT_CLASS(_cr_auto_layout_gtk_widget_parent_class)->finalize(object);
}

static void _cr_auto_layout_gtk_widget_class_init(_CRAutoLayoutGtkWidgetClass *klass) {
    G_OBJECT_CLASS(klass)->finalize = _cr_al_finalize;
    GtkWidgetClass *widget_class = GTK_WIDGET_CLASS(klass);
    widget_class->destroy = _cr_al_destroy;
    widget_class->get_request_mode = _cr_al_get_request_mode;
    widget_class->get_preferred_width = _cr_al_get_preferred_width;
    widget_class->get_preferred_height = _cr_al_get_preferred_height;
    widget_class->get_preferred_width_for_height = _cr_al_get_preferred_width_for_height;
    widget_class->get_preferred_height_for_width = _cr_al_get_preferred_height_for_width;
    widget_class->size_allocate = _cr_al_size_allocate;
    widget_class->draw = _cr_al_draw;
    widget_class->focus = _cr_al_focus;
    gtk_widget_class_set_css_name(widget_class, "crview");
    GtkContainerClass *container_class = GTK_CONTAINER_CLASS(klass);
    container_class->add = _cr_al_add;
    container_class->remove = _cr_al_remove;
    container_class->forall = _cr_al_forall;
    container_class->child_type = _cr_al_child_type;
}

static void _cr_auto_layout_gtk_widget_init(_CRAutoLayoutGtkWidget *self) {
    gtk_widget_set_has_window(GTK_WIDGET(self), FALSE);
    self->objc_container = NULL;
    self->has_draw = FALSE;
    self->has_custom_layout = FALSE;
    self->views = g_ptr_array_new();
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

/* As GtkTreeView marks the row of its cursor, with the outline which the theme gives such a list */
int _crb_view_draw_focus_mark(CRViewPeer peer, CGContextRef c, CGRect rect) {
    static GtkWidget *list = NULL; /* (never shown: it has the style) */
    if (!c || !gtk_widget_has_visible_focus((GtkWidget *)peer)) return 0;
    if (!list) {
        list = gtk_tree_view_new();
        g_object_ref_sink(list);
    }
    GtkStyleContext *style = gtk_widget_get_style_context(list);
    gtk_style_context_save(style);
    gtk_style_context_set_state(style, GTK_STATE_FLAG_FOCUSED);
    cairo_save((cairo_t *)c);
    gtk_render_focus(style, (cairo_t *)c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_restore((cairo_t *)c);
    int offset = 0, width = 0;
    gtk_style_context_get(style, GTK_STATE_FLAG_FOCUSED, "outline-offset", &offset, "outline-width", &width, NULL);
    gtk_style_context_restore(style);
    return width + (offset < 0 ? -offset : 0) + 1; /* (its corners can be round) */
}

void _cr_widget_paint_picture(GtkWidget *widget, cairo_t *cr) {
    /* the layout which is still to be done comes first: GTK draws nothing of a widget which waits for its place */
    GtkWidget *top = gtk_widget_get_toplevel(widget);
    if (GTK_IS_WINDOW(top)) gtk_container_check_resize(GTK_CONTAINER(top));
    gtk_widget_draw(widget, cr);
}

void _cr_view_widget_add(GtkWidget *widget, GtkWidget *child) {
    gtk_container_add(GTK_CONTAINER(widget), child);
    _cr_gtk_show_new(child);
}

/* The input windows of widgets (a button's) are stacked in the order they were mapped: those of the children from
   this index on are mapped again, so that they are stacked as the children are */
static void _cr_al_remap_from(_CRAutoLayoutGtkWidget *self, guint index) {
    for (guint i = index; i < self->views->len; i++) {
        GtkWidget *child = g_ptr_array_index(self->views, i);
        if (gtk_widget_get_mapped(child)) {
            gtk_widget_unmap(child);
            gtk_widget_map(child);
        }
    }
}

void _cr_view_widget_restack(GtkWidget *widget, GtkWidget *child, GtkWidget *sibling, gboolean above) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    guint index = 0;
    if (!g_ptr_array_find(self->views, child, NULL) || !g_ptr_array_find(self->views, sibling, NULL)) return;
    g_ptr_array_remove(self->views, child);
    g_ptr_array_find(self->views, sibling, &index);
    if (above) index++;
    g_ptr_array_insert(self->views, (gint)index, child);
    _cr_al_remap_from(self, index);
    gtk_widget_queue_draw(widget);
}

void _cr_view_widget_replace(GtkWidget *widget, GtkWidget *old, GtkWidget *child) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    guint index = 0;
    if (!g_ptr_array_find(self->views, old, &index)) return;
    gtk_container_remove(GTK_CONTAINER(widget), old);
    _cr_view_widget_add(widget, child);
    g_ptr_array_remove(self->views, child);
    g_ptr_array_insert(self->views, (gint)index, child);
    /* the new one was mapped last, so it is on top */
    _cr_al_remap_from(self, index + 1);
}
