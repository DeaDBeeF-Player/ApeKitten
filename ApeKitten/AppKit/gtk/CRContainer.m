/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The containers on GTK (backend/_crb_container.h), the same for both versions: the scroll view (GtkScrolledWindow),
   what the split view asks of widgets, and the tab view (GtkNotebook) */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_container.h"

void _crb_view_set_expands(CRViewPeer peer) {
    gtk_widget_set_hexpand((GtkWidget *)peer, TRUE);
    gtk_widget_set_vexpand((GtkWidget *)peer, TRUE);
}

/* --- Scroll view --- */

CRViewPeer _crb_scroll_view_create(void) {
    GtkWidget *sw = _cr_gtk_scrolled_new();
    _crb_view_set_expands(sw);
    return sw;
}

/* The user (or the program) scrolled: the clip view says so, as on AppKit (NSViewBoundsDidChangeNotification) */
static void _cr_scroll_adjustment_changed(GtkAdjustment *adjustment, gpointer scrolledWindow) {
    (void)adjustment;
    void *view = g_object_get_data(G_OBJECT(scrolledWindow), "cr-nsview");
    if (view) {
        _CRScrollViewScrolled((__bridge NSView *)view);
    }
}

/* The page size of an adjustment is the size of what shows: it changes with the size of the scrolled window */
static void _cr_scroll_page_changed(GtkAdjustment *adjustment, gpointer scrolledWindow) {
    double page = gtk_adjustment_get_page_size(adjustment);
    double known = (double)GPOINTER_TO_INT(g_object_get_data(G_OBJECT(adjustment), "cr-page"));
    if ((int)page == (int)known) return;
    g_object_set_data(G_OBJECT(adjustment), "cr-page", GINT_TO_POINTER((int)page));
    void *view = g_object_get_data(G_OBJECT(scrolledWindow), "cr-nsview");
    if (view) _CRScrollViewViewportChanged((__bridge NSView *)view);
}

void _crb_scroll_view_set_content(CRViewPeer peer, CRViewPeer content) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    if (!g_object_get_data(G_OBJECT(sw), "cr-scroll-hooked")) {
        g_object_set_data(G_OBJECT(sw), "cr-scroll-hooked", GINT_TO_POINTER(1));
        /* (the adjustments belong to the scrolled window and go with it) */
        g_signal_connect(gtk_scrolled_window_get_hadjustment(sw), "value-changed",
                         G_CALLBACK(_cr_scroll_adjustment_changed), sw);
        g_signal_connect(gtk_scrolled_window_get_vadjustment(sw), "value-changed",
                         G_CALLBACK(_cr_scroll_adjustment_changed), sw);
        g_signal_connect(gtk_scrolled_window_get_hadjustment(sw), "changed", G_CALLBACK(_cr_scroll_page_changed), sw);
        g_signal_connect(gtk_scrolled_window_get_vadjustment(sw), "changed", G_CALLBACK(_cr_scroll_page_changed), sw);
    }
    _cr_gtk_set_child((GtkWidget *)peer, (GtkWidget *)content);
}

void _crb_scroll_view_set_scrollers(CRViewPeer peer, BOOL horizontal, BOOL vertical) {
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(peer),
                                   horizontal ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER,
                                   vertical ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER);
}

void _crb_scroll_view_set_border(CRViewPeer peer, BOOL border) {
    _cr_gtk_scrolled_set_frame((GtkWidget *)peer, border ? TRUE : FALSE);
}

/* (GTK's scrollers lie over the content: what shows is the view without its border) */
BOOL _crb_scroll_view_viewport(CRViewPeer peer, NSRect *viewport) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    double w = gtk_adjustment_get_page_size(gtk_scrolled_window_get_hadjustment(sw));
    double h = gtk_adjustment_get_page_size(gtk_scrolled_window_get_vadjustment(sw));
    if (w < 1.0 || h < 1.0) return NO; /* not allocated yet: the frame says */
    *viewport = NSMakeRect(0, 0, floor(w), floor(h));
    return YES;
}

BOOL _crb_scroll_view_offset(CRViewPeer peer, NSPoint *offset) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    offset->x = gtk_adjustment_get_value(gtk_scrolled_window_get_hadjustment(sw));
    offset->y = gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment(sw));
    return YES;
}

void _crb_scroll_view_scroll_to(CRViewPeer peer, NSPoint offset) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    gtk_adjustment_set_value(gtk_scrolled_window_get_hadjustment(sw), offset.x);
    gtk_adjustment_set_value(gtk_scrolled_window_get_vadjustment(sw), offset.y);
}

/* --- Split view --- */

void _crb_split_view_show_pane(CRViewPeer pane, BOOL visible) {
    gtk_widget_set_visible((GtkWidget *)pane, visible ? TRUE : FALSE);
}

void _crb_view_set_clips(CRViewPeer peer) {
    _cr_gtk_set_clip_to_allocation((GtkWidget *)peer);
}

void _crb_view_set_cursor(CRViewPeer peer, const char *name) {
    _cr_gtk_set_cursor((GtkWidget *)peer, name);
}

/* --- Tab view --- */

/* After a page change the whole notebook has to be repainted. Seen in Preferences > GUI/Misc: going from the Player
   page to the Playlist page left the top of a label of the Player page (a few pixels, in the gap between two controls
   of the new page) on screen until the window was resized. GTK repaints only the region that changed between the two
   frames, and that region missed the area where the old page had painted, although the old page was gone. Queueing a
   draw does not widen it, but a change of the notebook's opacity makes GTK repaint all of it, so the opacity is
   lowered by one percent for two frames (not visible) and then restored. */
static gboolean _cr_tab_view_repaint_tick(GtkWidget *widget, GdkFrameClock *clock, gpointer userData) {
    (void)clock; (void)userData;
    int frame = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(widget), "cr-tab-repaint-frame"));
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-frame", GINT_TO_POINTER(frame + 1));
    if (frame < 2) {
        gtk_widget_set_opacity(widget, 0.99);
        return G_SOURCE_CONTINUE;
    }
    gtk_widget_set_opacity(widget, 1.0);
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-tick", GUINT_TO_POINTER(0));
    return G_SOURCE_REMOVE;
}

static void _cr_tab_view_page_switched(GtkNotebook *notebook, GtkWidget *page, guint pageNum, gpointer userData) {
    (void)page; (void)userData;
    GtkWidget *widget = GTK_WIDGET(notebook);
    void *owner = g_object_get_data(G_OBJECT(widget), "cr-tab-owner");
    if (owner) _CRTabViewPageSwitched(owner, (NSInteger)pageNum);
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-frame", GINT_TO_POINTER(0));
    if (g_object_get_data(G_OBJECT(widget), "cr-tab-repaint-tick")) return; /* one is running, it starts over */
    guint tick = gtk_widget_add_tick_callback(widget, _cr_tab_view_repaint_tick, NULL, NULL);
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-tick", GUINT_TO_POINTER(tick));
}

CRViewPeer _crb_tab_view_create(void) {
    GtkWidget *notebook = gtk_notebook_new();
    g_signal_connect_after(notebook, "switch-page", G_CALLBACK(_cr_tab_view_page_switched), NULL);
    return notebook;
}

void _crb_tab_view_set_owner(CRViewPeer peer, void *tabView) {
    g_object_set_data(G_OBJECT(peer), "cr-tab-owner", tabView);
}

void _crb_tab_view_set_label(CRViewPeer peer, NSInteger index, NSString *label) {
    GtkWidget *page = gtk_notebook_get_nth_page(GTK_NOTEBOOK(peer), (gint)index);
    if (page) gtk_notebook_set_tab_label_text(GTK_NOTEBOOK(peer), page, label ? [label UTF8String] : "");
}

/* The notebook keeps its tabs at the top, and its own look and geometry */
void _crb_tab_view_set_style(CRViewPeer peer, NSInteger position, NSInteger border) {
    (void)peer; (void)position; (void)border;
}

void _crb_tab_view_insets(CRViewPeer peer, CGFloat content[4], CGFloat alignment[4]) {
    (void)peer; (void)content; (void)alignment;
}

NSInteger _crb_tab_view_item_at(CRViewPeer peer, double x, double y) {
    (void)peer; (void)x; (void)y;
    return -1;
}

void _crb_tab_view_insert(CRViewPeer peer, CRViewPeer pagePeer, NSString *label, NSInteger index) {
    GtkWidget *page = pagePeer ? (GtkWidget *)pagePeer : gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    GtkWidget *lbl = gtk_label_new(label ? [label UTF8String] : "");
    _cr_gtk_show_new(page); /* GTK 3 does not switch to a page which is not shown */
    _cr_gtk_show_new(lbl);
    if (index < 0) {
        gtk_notebook_append_page(GTK_NOTEBOOK(peer), page, lbl);
    } else {
        gtk_notebook_insert_page(GTK_NOTEBOOK(peer), page, lbl, (gint)index);
    }
}

void _crb_tab_view_remove(CRViewPeer peer, NSInteger index) {
    gtk_notebook_remove_page(GTK_NOTEBOOK(peer), (gint)index);
}

NSInteger _crb_tab_view_selected(CRViewPeer peer) {
    return gtk_notebook_get_current_page(GTK_NOTEBOOK(peer));
}

void _crb_tab_view_select(CRViewPeer peer, NSInteger index) {
    gtk_notebook_set_current_page(GTK_NOTEBOOK(peer), (gint)index);
}
