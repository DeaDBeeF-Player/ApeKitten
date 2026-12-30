/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the layout, the same for both versions: what the shared code asks of widgets
   (backend/_crb_layout.h), and the measure and allocate entry points of the view widget (_cr_backend.h). */

#import "_cr_internal_gtk.h"

BOOL _crb_view_hosts_subviews(CRViewPeer peer) {
    return _cr_view_widget_is_view((GtkWidget *)peer) ? YES : NO;
}

BOOL _crb_view_has_custom_layout(CRViewPeer peer) {
    return _crb_view_hosts_subviews(peer) && ((_CRAutoLayoutGtkWidget *)peer)->has_custom_layout;
}

CRViewPeer _crb_view_parent(CRViewPeer peer) {
    return gtk_widget_get_parent((GtkWidget *)peer);
}

BOOL _crb_view_is_scrolled_content(CRViewPeer peer) {
    GtkWidget *parent = gtk_widget_get_parent((GtkWidget *)peer);
    return parent && GTK_IS_VIEWPORT(parent);
}

/* (a view which is in no other view yet has its size too: GTK 3 measures only what is shown) */
void _crb_view_measure(CRViewPeer peer, BOOL vertical, int forSize, int *minimum, int *natural) {
    _cr_gtk_show_new((GtkWidget *)peer);
    _cr_gtk_measure((GtkWidget *)peer, vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL, forSize,
                    minimum, natural);
    if (!vertical) _cr_button_measured((GtkWidget *)peer, minimum, natural);
}

void _crb_view_measure_baseline(CRViewPeer peer, int *natural, int *baseline) {
    GtkWidget *gw = (GtkWidget *)peer;
    int minH = 0, natH = 0, minBase = -1, natBase = -1;
    if (gtk_widget_get_visible(gw)) {
        _cr_gtk_measure_baseline(gw, GTK_ORIENTATION_VERTICAL, -1, &minH, &natH, &minBase, &natBase);
    }
    if (natBase < 0 && natH > 0 && _cr_popup_list_is_widget(gw)) {
        /* the popup button reports no baseline; its text is one line, centred */
        natBase = _cr_popup_list_baseline(gw, natH);
    }
    *natural = natH;
    *baseline = natBase;
}

void _crb_view_preferred_size(CRViewPeer peer, int *minWidth, int *minHeight, int *natWidth, int *natHeight) {
    GtkRequisition minReq, natReq;
    gtk_widget_get_preferred_size((GtkWidget *)peer, &minReq, &natReq);
    *minWidth = minReq.width;
    *minHeight = minReq.height;
    *natWidth = natReq.width;
    *natHeight = natReq.height;
    _cr_button_measured((GtkWidget *)peer, minWidth, natWidth);
}

BOOL _crb_view_height_depends_on_width(CRViewPeer peer) {
    return gtk_widget_get_request_mode((GtkWidget *)peer) == GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
}

void _crb_view_set_size_request(CRViewPeer peer, int width, int height) {
    gtk_widget_set_size_request((GtkWidget *)peer, width, height);
    _cr_layout_queued((GtkWidget *)peer);
}

void _crb_view_place(CRViewPeer peer, int x, int y, int width, int height) {
#if CR_GTK == 4
    /* GtkText centres its line with the ascent and the descent of the font, which it reads only when it is measured:
       in a field with a frame (the cell of a table) which nothing has measured the text would be at the top. (GTK
       keeps the result until the field changes.) */
    if (GTK_IS_EDITABLE(peer)) _cr_gtk_measure((GtkWidget *)peer, GTK_ORIENTATION_VERTICAL, -1, NULL, NULL);
#endif
    /* A text field without a width or a height (a place is at least 1 x 1): there is nothing of it to see. GTK cannot give
       it such a size, the room inside its frame would be negative, so it is not shown and has the least size it can
       have. */
    BOOL shown = YES;
    if ((width <= 1 || height <= 1) && GTK_IS_EDITABLE(peer)) {
        int minWidth = 0, minHeight = 0;
        _cr_gtk_measure((GtkWidget *)peer, GTK_ORIENTATION_HORIZONTAL, -1, &minWidth, NULL);
        _cr_gtk_measure((GtkWidget *)peer, GTK_ORIENTATION_VERTICAL, -1, &minHeight, NULL);
        width = MAX(width, minWidth);
        height = MAX(height, minHeight);
        shown = NO;
    }
    /* In a place lower than the line of its font a label has half of what is too much above it and half below, the
       entry of a field without a frame would keep its line at the top: it gets the height of its line, around the place,
       so that the text of a row of labels and fields is on one line. */
    if (shown && GTK_IS_ENTRY(peer) && _cr_gtk_has_class((GtkWidget *)peer, "cr-plain-field")) {
        int line = 0;
        _cr_gtk_measure((GtkWidget *)peer, GTK_ORIENTATION_VERTICAL, -1, &line, NULL);
        if (line > height) {
            y -= (line - height + 1) / 2;
            height = line;
        }
    }
    _cr_gtk_allocate_child((GtkWidget *)peer, x, y, width, height);
    if (GTK_IS_EDITABLE(peer) && gtk_widget_get_child_visible((GtkWidget *)peer) != shown) {
        gtk_widget_set_child_visible((GtkWidget *)peer, shown);
    }
}

void _crb_view_was_placed(CRViewPeer peer) {
    CRViewPeer parent = _crb_view_parent(peer);
    if (parent) _crb_view_queue_place(parent);
}

/* --- Layout requests which GTK would lose ---
   GTK notes a queued resize or allocation in the widget and in every widget around it, and stops at the first one which
   has the note already: the rest of the way was told before. A request which comes from inside of a layout breaks that:
   the widgets around drop their notes when their own allocation ends, while the widget keeps its note if it was placed
   before in the same pass. From then on GTK ignores every request at that widget and below it, until something else
   allocates it: the rows of a table kept the width which the scroll view had a step earlier in the drag of a divider.
   So the widgets of a request from inside of a layout are marked, and the next request from outside which meets a mark
   tells all the widgets around it once more. (Not at the end of the layout itself: a view which queues something in every
   layout would then never come to rest.) */

static int g_layoutDepth;

void _cr_layout_begin(void) { g_layoutDepth++; }
void _cr_layout_end(void) { g_layoutDepth--; }

static GQuark _cr_layout_mark(void) {
    static GQuark quark;
    if (!quark) quark = g_quark_from_static_string("cr-queued-in-layout");
    return quark;
}

void _cr_layout_queued(GtkWidget *widget) {
    GQuark mark = _cr_layout_mark();
    if (g_layoutDepth > 0) {
        for (GtkWidget *w = widget; w; w = gtk_widget_get_parent(w)) {
            g_object_set_qdata(G_OBJECT(w), mark, GINT_TO_POINTER(1));
        }
        return;
    }
    BOOL marked = NO;
    for (GtkWidget *w = widget; w; w = gtk_widget_get_parent(w)) {
        if (!g_object_get_qdata(G_OBJECT(w), mark)) continue;
        g_object_set_qdata(G_OBJECT(w), mark, NULL);
        marked = YES;
    }
    if (!marked) return;
    for (GtkWidget *w = gtk_widget_get_parent(widget); w; w = gtk_widget_get_parent(w)) {
#if CR_GTK == 3
        gtk_widget_queue_resize_no_redraw(w);
#else
        gtk_widget_queue_resize(w);
#endif
    }
}

/* GTK 3 also asks by itself inside of a layout: when a widget is shown or hidden, when a scroller comes or goes. Nothing is
   marked then, and a sidebar stopped on its way when the pointer came to a button of the toolbar or left it: the box
   around the toolbar and the content view, which was laid out for the button, dropped its note, and the content view kept
   the one it got from a pane. So a view which asks from outside of a layout is looked at after the next one: if it was not
   placed in it, all the widgets around it are told. GTK then goes on with the layout before it draws. */
#if CR_GTK == 3
static GQuark _cr_layout_awaited(void) {
    static GQuark quark;
    if (!quark) quark = g_quark_from_static_string("cr-awaits-layout");
    return quark;
}

static void _cr_layout_free_weak(gpointer ref) {
    g_weak_ref_clear(ref);
    g_free(ref);
}

static void _cr_layout_free_views(gpointer views, GClosure *closure) {
    (void)closure;
    g_ptr_array_unref(views);
}

static void _cr_layout_done_cb(GdkFrameClock *clock, gpointer data) {
    GPtrArray *views = g_ptr_array_ref(data);
    g_object_set_qdata(G_OBJECT(clock), _cr_layout_awaited(), NULL);
    g_signal_handlers_disconnect_by_func(clock, _cr_layout_done_cb, data);
    for (guint i = 0; i < views->len; i++) {
        GtkWidget *view = g_weak_ref_get(g_ptr_array_index(views, i));
        if (!view) continue;
        if (g_object_get_qdata(G_OBJECT(view), _cr_layout_awaited())) {
            g_object_set_qdata(G_OBJECT(view), _cr_layout_awaited(), NULL);
            for (GtkWidget *w = gtk_widget_get_mapped(view) ? view : NULL; w; w = gtk_widget_get_parent(w)) {
                gtk_widget_queue_resize_no_redraw(w);
            }
        }
        g_object_unref(view);
    }
    g_ptr_array_unref(views);
}
#endif

void _cr_layout_await(GtkWidget *view) {
#if CR_GTK == 3
    if (g_layoutDepth > 0 || !_cr_view_widget_is_view(view) || !gtk_widget_get_mapped(view)) return;
    GdkFrameClock *clock = gtk_widget_get_frame_clock(view);
    if (!clock || g_object_get_qdata(G_OBJECT(view), _cr_layout_awaited())) return;
    g_object_set_qdata(G_OBJECT(view), _cr_layout_awaited(), GINT_TO_POINTER(1));
    GPtrArray *views = g_object_get_qdata(G_OBJECT(clock), _cr_layout_awaited());
    if (!views) {
        views = g_ptr_array_new_with_free_func(_cr_layout_free_weak);
        g_object_set_qdata(G_OBJECT(clock), _cr_layout_awaited(), views);
        g_signal_connect_data(clock, "layout", G_CALLBACK(_cr_layout_done_cb), views, _cr_layout_free_views, G_CONNECT_AFTER);
    }
    GWeakRef *ref = g_new0(GWeakRef, 1);
    g_weak_ref_init(ref, view);
    g_ptr_array_add(views, ref);
    gdk_frame_clock_request_phase(clock, GDK_FRAME_CLOCK_PHASE_LAYOUT); /* (GTK does not when it has lost the request) */
#else
    (void)view;
#endif
}

void _crb_view_queue_layout(CRViewPeer peer) {
    gtk_widget_queue_resize((GtkWidget *)peer);
    _cr_layout_queued((GtkWidget *)peer);
    _cr_layout_await((GtkWidget *)peer);
}

/* (GTK asks for a layout of the widgets around by itself when a widget comes or goes, and leaves out those which keep their
   size and have not asked) */
void _crb_view_set_layout_inside(CRViewPeer peer, BOOL inside) {
    (void)peer;
    (void)inside;
}

BOOL _crb_view_has_layout_inside(CRViewPeer peer) {
    (void)peer;
    return NO;
}

/* --- The view widget's entry points --- */

GtkSizeRequestMode _cr_al_get_request_mode_impl(GtkWidget *widget) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (self->objc_container && _CRViewLayoutDependsOnWidth((__bridge NSView *)self->objc_container, widget)) {
        return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
    }
    return GTK_SIZE_REQUEST_CONSTANT_SIZE;
}

void _cr_al_measure_impl(GtkWidget *widget, GtkOrientation orientation, int for_size, int *minimum, int *natural) {
    *minimum = 0;
    *natural = 0;
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (!self->objc_container) return;
    NSView *view = (__bridge NSView *)self->objc_container;
    /* GTK's notebook has room for the largest of its pages; in AppKit only the page which is shown counts, the others
       are in no view. (Only a page: a view inside of one may have no superview either, like the holder of a table with a
       header, NSScrollView.m, which would get no more than what shows of it, and could not scroll.) */
    if (!view.superview) {
        GtkWidget *notebook = gtk_widget_get_ancestor(widget, GTK_TYPE_NOTEBOOK);
        if (notebook && gtk_notebook_page_num(GTK_NOTEBOOK(notebook), widget) >= 0) return;
    }
    _CRViewLayoutMeasure(view, widget, orientation == GTK_ORIENTATION_VERTICAL, for_size, minimum, natural);
}

void _cr_al_allocate_impl(GtkWidget *widget, int width, int height) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
#if CR_GTK == 3
    g_object_set_qdata(G_OBJECT(widget), _cr_layout_awaited(), NULL);
#endif
    if (self->objc_container && width > 0 && height > 0) {
        NSView *view = (__bridge NSView *)self->objc_container;
        _cr_layout_begin();
        _CRViewLayoutAllocate(view, widget, width, height);
        _cr_layout_end();
    }
}
