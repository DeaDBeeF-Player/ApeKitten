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

BOOL _crb_scroll_view_moves_picture(void) {
    return _crb_view_paint_keeps_hidden_parts();
}

/* Another part of the content shows: it was scrolled, or what shows got another size. GTK 4 keeps what the content drew
   and only moves it, or shows more of it, but a view drew only the part which showed
   (_crb_view_paint_keeps_hidden_parts): it paints again what shows now. */
static void _cr_scroll_content_shows_other_part(GtkScrolledWindow *sw) {
#if CR_GTK == 4
    GtkWidget *viewport = gtk_scrolled_window_get_child(sw);
    GtkWidget *content = viewport && GTK_IS_VIEWPORT(viewport) ? gtk_viewport_get_child(GTK_VIEWPORT(viewport)) : NULL;
    if (content) gtk_widget_queue_draw(content);
#else
    (void)sw;
#endif
}

/* The user (or the program) scrolled: the clip view says so, as on AppKit (NSViewBoundsDidChangeNotification) */
static void _cr_scroll_adjustment_changed(GtkAdjustment *adjustment, gpointer scrolledWindow) {
    (void)adjustment;
    _cr_scroll_content_shows_other_part(GTK_SCROLLED_WINDOW(scrolledWindow));
    void *view = g_object_get_data(G_OBJECT(scrolledWindow), "cr-nsview");
    if (view) {
        _CRScrollViewScrolled((__bridge NSView *)view);
    }
}

#if CR_GTK == 3
/* A scroll bar of GTK 3 asks for another size of itself for every change of the value, only to move its slider: GTK then
   measures everything around it up to the window and lays the whole window out again, in every step of a scroll. The
   size does not depend on the value, so the scroll bar is only allocated again, which puts the slider in its place and
   touches nothing around it. */
static void _cr_scroll_bar_value_changed(GtkAdjustment *adjustment, gpointer scrollBar) {
    (void)adjustment;
    gtk_widget_queue_allocate(GTK_WIDGET(scrollBar));
    _cr_layout_queued(GTK_WIDGET(scrollBar));
}

static void _cr_scroll_bar_keeps_size(GtkAdjustment *adjustment, GtkWidget *scrollBar) {
    guint own = g_signal_handlers_block_matched(adjustment, G_SIGNAL_MATCH_ID | G_SIGNAL_MATCH_DATA,
                                                g_signal_lookup("value-changed", GTK_TYPE_ADJUSTMENT), 0, NULL, NULL,
                                                scrollBar);
    if (own == 0) return; /* (it follows the value in another way) */
    g_signal_connect_object(adjustment, "value-changed", G_CALLBACK(_cr_scroll_bar_value_changed), scrollBar, 0);
}
#endif

/* The page size of an adjustment is the size of what shows: it changes with the size of the scrolled window */
static void _cr_scroll_page_changed(GtkAdjustment *adjustment, gpointer scrolledWindow) {
    double page = gtk_adjustment_get_page_size(adjustment);
    double known = (double)GPOINTER_TO_INT(g_object_get_data(G_OBJECT(adjustment), "cr-page"));
    if ((int)page == (int)known) return;
    g_object_set_data(G_OBJECT(adjustment), "cr-page", GINT_TO_POINTER((int)page));
    _cr_scroll_content_shows_other_part(GTK_SCROLLED_WINDOW(scrolledWindow));
    void *view = g_object_get_data(G_OBJECT(scrolledWindow), "cr-nsview");
    if (!view) return;
    /* (it changes only while GTK allocates the scrolled window, which need not be inside of a view of ours) */
    _cr_layout_begin();
    _CRScrollViewViewportChanged((__bridge NSView *)view);
    _cr_layout_end();
}

/* GTK counts on when the wheel turns past an end of the content, up to 100 pixels, for the glow it draws there. Turned
   back, the wheel first used these up, and nothing moved meanwhile (also while GTK takes them back, which begins after
   50 ms). So they are forgotten before GTK gets the turn back. GTK has no call for it: without kinetic scrolling it
   stops taking them back, and it starts to count from the value again when that changes. */
static void _cr_scroll_forget_overshoot(GtkScrolledWindow *sw, GtkAdjustment *adjustment, double delta) {
    double value = gtk_adjustment_get_value(adjustment), lower = gtk_adjustment_get_lower(adjustment);
    double end = gtk_adjustment_get_upper(adjustment) - gtk_adjustment_get_page_size(adjustment);
    if (end <= lower || !((delta > 0 && value <= lower) || (delta < 0 && value >= end))) return;
    if (gtk_scrolled_window_get_kinetic_scrolling(sw)) {
        gtk_scrolled_window_set_kinetic_scrolling(sw, FALSE);
        gtk_scrolled_window_set_kinetic_scrolling(sw, TRUE);
    }
    /* (nothing was scrolled: not for the observers of the clip view) */
    g_signal_handlers_block_by_func(adjustment, _cr_scroll_adjustment_changed, sw);
    g_signal_emit_by_name(adjustment, "value-changed");
    g_signal_handlers_unblock_by_func(adjustment, _cr_scroll_adjustment_changed, sw);
}

static void _cr_scroll_turned(GtkScrolledWindow *sw, double dx, double dy, GdkModifierType state) {
    BOOL across = (state & GDK_SHIFT_MASK) != 0; /* GTK scrolls sideways then */
    _cr_scroll_forget_overshoot(sw, gtk_scrolled_window_get_hadjustment(sw), across ? dy : dx);
    _cr_scroll_forget_overshoot(sw, gtk_scrolled_window_get_vadjustment(sw), across ? dx : dy);
}

#if CR_GTK == 3
/* (a wheel without smooth scrolling has no deltas, and GTK doesn't count past the ends for it) */
static gboolean _cr_scroll_event_cb(GtkWidget *sw, GdkEvent *event, gpointer data) {
    (void)data;
    double dx = 0, dy = 0;
    GdkModifierType state = 0;
    gdk_event_get_state(event, &state);
    if (gdk_event_get_scroll_deltas(event, &dx, &dy)) _cr_scroll_turned(GTK_SCROLLED_WINDOW(sw), dx, dy, state);
    return FALSE;
}
#else
static gboolean _cr_scroll_captured_cb(GtkEventControllerScroll *scroll, double dx, double dy, gpointer sw) {
    _cr_scroll_turned(GTK_SCROLLED_WINDOW(sw), dx, dy,
                      gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(scroll)));
    return FALSE;
}
#endif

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
#if CR_GTK == 3
        g_signal_connect(sw, "scroll-event", G_CALLBACK(_cr_scroll_event_cb), NULL);
#else
        GtkEventController *scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
        gtk_event_controller_set_propagation_phase(scroll, GTK_PHASE_CAPTURE);
        g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_scroll_captured_cb), sw);
        gtk_widget_add_controller(GTK_WIDGET(sw), scroll);
#endif
#if CR_GTK == 3
        _cr_scroll_bar_keeps_size(gtk_scrolled_window_get_hadjustment(sw), gtk_scrolled_window_get_hscrollbar(sw));
        _cr_scroll_bar_keeps_size(gtk_scrolled_window_get_vadjustment(sw), gtk_scrolled_window_get_vscrollbar(sw));
#endif
    }
    _crb_scroll_view_set_fit(peer, NO, NO, NO); /* the old content leaves as it came */
    _cr_gtk_set_child((GtkWidget *)peer, (GtkWidget *)content);
}

/* The viewport gives its child all of what shows; the child takes as much of it as its alignment says */
void _crb_scroll_view_set_fit(CRViewPeer peer, BOOL width, BOOL height, BOOL atBottom) {
#if CR_GTK == 4
    GtkWidget *viewport = gtk_scrolled_window_get_child(GTK_SCROLLED_WINDOW(peer));
    GtkWidget *content = viewport && GTK_IS_VIEWPORT(viewport) ? gtk_viewport_get_child(GTK_VIEWPORT(viewport)) : NULL;
#else
    GtkWidget *viewport = gtk_bin_get_child(GTK_BIN(peer));
    GtkWidget *content = viewport && GTK_IS_VIEWPORT(viewport) ? gtk_bin_get_child(GTK_BIN(viewport)) : NULL;
#endif
    if (!content) return;
    gtk_widget_set_halign(content, width ? GTK_ALIGN_START : GTK_ALIGN_FILL);
    gtk_widget_set_valign(content, !height ? GTK_ALIGN_FILL : atBottom ? GTK_ALIGN_END : GTK_ALIGN_START);
}

/* Without a scroller the content scrolls all the same, as in AppKit (with GTK_POLICY_NEVER the scrolled window wants the
   size of its content, and the content gets the size of what shows) */
void _crb_scroll_view_set_scrollers(CRViewPeer peer, BOOL horizontal, BOOL vertical, BOOL sideways) {
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(peer),
                                   horizontal ? GTK_POLICY_AUTOMATIC : sideways ? GTK_POLICY_EXTERNAL : GTK_POLICY_NEVER,
                                   vertical ? GTK_POLICY_AUTOMATIC : GTK_POLICY_EXTERNAL);
}

/* (the scrolled window makes a new viewport for new content, or connects the old one to its adjustments again) */
void _crb_scroll_view_set_scrolls_to_focus(CRViewPeer peer, BOOL scrolls) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
#if CR_GTK == 4
    GtkWidget *viewport = gtk_scrolled_window_get_child(sw);
    if (viewport && GTK_IS_VIEWPORT(viewport)) {
        gtk_viewport_set_scroll_to_focus(GTK_VIEWPORT(viewport), scrolls ? TRUE : FALSE);
    }
#else
    GtkWidget *viewport = gtk_bin_get_child(GTK_BIN(sw));
    if (viewport && GTK_IS_VIEWPORT(viewport)) {
        gtk_container_set_focus_hadjustment(GTK_CONTAINER(viewport),
                                            scrolls ? gtk_scrolled_window_get_hadjustment(sw) : NULL);
        gtk_container_set_focus_vadjustment(GTK_CONTAINER(viewport),
                                            scrolls ? gtk_scrolled_window_get_vadjustment(sw) : NULL);
    }
#endif
}

void _crb_scroll_view_set_border(CRViewPeer peer, int width) {
    GtkWidget *sw = peer;
    _cr_gtk_scrolled_set_frame(sw, width > 0 ? TRUE : FALSE);
    if (width > 1) _cr_gtk_add_class(sw, "cr-groove");
    else _cr_gtk_remove_class(sw, "cr-groove");
    g_object_set_data(G_OBJECT(sw), "cr-border", GINT_TO_POINTER(width));
}

/* (GTK's scrollers lie over the content: what shows is the view without its border) */
BOOL _crb_scroll_view_viewport(CRViewPeer peer, NSRect *viewport) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    double w = gtk_adjustment_get_page_size(gtk_scrolled_window_get_hadjustment(sw));
    double h = gtk_adjustment_get_page_size(gtk_scrolled_window_get_vadjustment(sw));
    if (w < 1.0 || h < 1.0) return NO; /* not allocated yet: the frame says */
    int border = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(sw), "cr-border"));
    *viewport = NSMakeRect(border, border, floor(w), floor(h));
    return YES;
}

/* A smooth scroll (the wheel's animation, a touchpad) leaves the adjustments between two pixels, but the viewport puts
   the content at whole pixels: at the value without its fraction. The offset is where the content is, else a view
   placed at the top of what shows (a pinned title) would be placed a pixel lower than that top, with the content
   showing above it. */
BOOL _crb_scroll_view_offset(CRViewPeer peer, NSPoint *offset) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    offset->x = floor(gtk_adjustment_get_value(gtk_scrolled_window_get_hadjustment(sw)));
    offset->y = floor(gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment(sw)));
    return YES;
}

void _crb_scroll_view_scroll_to(CRViewPeer peer, NSPoint offset) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    gtk_adjustment_set_value(gtk_scrolled_window_get_hadjustment(sw), offset.x);
    gtk_adjustment_set_value(gtk_scrolled_window_get_vadjustment(sw), offset.y);
}

static void _cr_adjustment_expect(GtkAdjustment *adjustment, double size, double page, double value) {
    double upper = fmax(size, page);
    gtk_adjustment_configure(adjustment, fmin(fmax(value, 0.0), upper - page), 0.0, upper,
                             gtk_adjustment_get_step_increment(adjustment),
                             gtk_adjustment_get_page_increment(adjustment), page);
}

/* (the viewport gives the adjustments the same sizes when it is laid out, and keeps the value; until then the one which
   GTK 3 makes for new content says that one pixel shows) */
void _crb_scroll_view_expect_content_size(CRViewPeer peer, NSSize size, NSSize shown, NSPoint offset) {
    GtkScrolledWindow *sw = GTK_SCROLLED_WINDOW(peer);
    _cr_adjustment_expect(gtk_scrolled_window_get_hadjustment(sw), size.width, shown.width, offset.x);
    _cr_adjustment_expect(gtk_scrolled_window_get_vadjustment(sw), size.height, shown.height, offset.y);
}

void _crb_scroll_view_set_scroller_inset(CRViewPeer peer, int top) {
    gtk_widget_set_margin_top(gtk_scrolled_window_get_vscrollbar(GTK_SCROLLED_WINDOW(peer)), top);
}

/* --- Split view --- */

void _crb_split_view_show_pane(CRViewPeer pane, BOOL visible) {
    gtk_widget_set_visible((GtkWidget *)pane, visible ? TRUE : FALSE);
}

/* (GTK lays out what is in a widget only when that has another size, or asks for it) */
void _crb_split_view_slide_pane(CRViewPeer peer, CRViewPeer pane) {
    (void)pane;
    _crb_view_queue_place(peer);
}

/* (GTK lays out what is in a widget when it is placed) */
void _crb_split_view_layout_panes(CRViewPeer peer) { (void)peer; }

void _crb_view_set_clips(CRViewPeer peer) {
    _cr_gtk_set_clip_to_allocation((GtkWidget *)peer);
}

void _crb_view_set_cursor(CRViewPeer peer, const char *name) {
    _cr_gtk_set_cursor((GtkWidget *)peer, name);
}

/* --- Tab view --- */

/* After a page change the whole notebook has to be repainted. Seen with two pages of labels and controls: the top of a
   label of the old page (a few pixels, in the gap between two controls of the new page) stayed on screen until the
   window was resized. GTK repaints only the region that changed between the two
   frames, and that region missed the area where the old page had painted, although the old page was gone. Queueing a
   draw does not widen it, but a change of the notebook's opacity makes GTK repaint all of it, so the opacity is
   lowered by one percent for two frames (not visible) and then restored. */
static gboolean _cr_tab_view_repaint_tick(GtkWidget *widget, GdkFrameClock *clock, gpointer userData) {
    (void)clock; (void)userData;
    int frame = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(widget), "cr-tab-repaint-frame"));
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-frame", GINT_TO_POINTER(frame + 1));
    void *owner = g_object_get_data(G_OBJECT(widget), "cr-tab-owner");
    double opacity = owner ? _CRViewLayerOpacity((__bridge NSView *)owner) : 1.0;
    if (frame < 2) {
        gtk_widget_set_opacity(widget, 0.99 * opacity);
        return G_SOURCE_CONTINUE;
    }
    gtk_widget_set_opacity(widget, opacity);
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

/* The position of the tabs and the border: NSTabPosition (none, top, left, bottom, right: 0 to 4 as in AppKit) and
   NSTabViewBorderType (none, line, bezel). The notebook keeps its own look. */
void _crb_tab_view_set_style(CRViewPeer peer, NSInteger position, NSInteger border) {
    GtkNotebook *notebook = GTK_NOTEBOOK(peer);
    switch (position) {
        case NSTabPositionLeft: gtk_notebook_set_tab_pos(notebook, GTK_POS_LEFT); break;
        case NSTabPositionBottom: gtk_notebook_set_tab_pos(notebook, GTK_POS_BOTTOM); break;
        case NSTabPositionRight: gtk_notebook_set_tab_pos(notebook, GTK_POS_RIGHT); break;
        default: gtk_notebook_set_tab_pos(notebook, GTK_POS_TOP); break;
    }
    gtk_notebook_set_show_tabs(notebook, position != NSTabPositionNone);
    gtk_notebook_set_show_border(notebook, border != NSTabViewBorderTypeNone);
}

/* Where the page starts, from the corner of the view, outside the border of the notebook */
static BOOL _cr_tab_view_page_origin(GtkWidget *page, GtkWidget *notebook, double *x, double *y) {
#if CR_GTK == 3
    /* the allocations are relative to the same window: no need to be realized for this */
    GtkAllocation pa, na;
    gtk_widget_get_allocation(page, &pa);
    gtk_widget_get_allocation(notebook, &na);
    *x = pa.x - na.x;
    *y = pa.y - na.y;
    return YES;
#else
    return _crb_view_translate_point(page, notebook, 0, 0, x, y);
#endif
}

/* The insets of the page of a notebook which is in no window (GTK gives it no place): those in another one like it */
static void _cr_tab_view_insets_outside_a_window(GtkNotebook *notebook, CGFloat content[4]) {
    const int side = 400;
    GtkWidget *other = g_object_ref_sink(gtk_notebook_new());
    GtkWidget *page = gtk_label_new(NULL), *label = gtk_label_new("Tab");
    gtk_notebook_set_tab_pos(GTK_NOTEBOOK(other), gtk_notebook_get_tab_pos(notebook));
    gtk_notebook_set_show_tabs(GTK_NOTEBOOK(other), gtk_notebook_get_show_tabs(notebook));
    gtk_notebook_set_show_border(GTK_NOTEBOOK(other), gtk_notebook_get_show_border(notebook));
    gtk_notebook_append_page(GTK_NOTEBOOK(other), page, label);
    _cr_gtk_show_new(page);
    _cr_gtk_show_new(label);
    _cr_gtk_show_new(other);
    _cr_gtk_measure(other, GTK_ORIENTATION_HORIZONTAL, -1, NULL, NULL); /* (GTK wants it before it gives a place) */
    _cr_gtk_measure(other, GTK_ORIENTATION_VERTICAL, side, NULL, NULL);
    _cr_gtk_allocate_child(other, 0, 0, side, side);
    double x = 0, y = 0;
    if (_cr_tab_view_page_origin(page, other, &x, &y)) {
        content[0] = y;
        content[1] = x;
        content[2] = side - (y + _cr_gtk_height(page));
        content[3] = side - (x + _cr_gtk_width(page));
    }
    g_object_unref(other);
}

/* Where the page is in the notebook, as the notebook has put it (top, left, bottom, right); the insets which the
   page has when it has no place yet are zero. */
void _crb_tab_view_insets(CRViewPeer peer, CGFloat content[4], CGFloat alignment[4]) {
    GtkNotebook *notebook = GTK_NOTEBOOK(peer);
    GtkWidget *widget = GTK_WIDGET(peer);
    if (!_cr_gtk_toplevel(widget)) {
        _cr_tab_view_insets_outside_a_window(notebook, content);
        return;
    }
    GtkWidget *page = gtk_notebook_get_nth_page(notebook, gtk_notebook_get_current_page(notebook));
    /* the size the tab view has as its view knows it (GTK 4 has more than one idea of a widget's size) */
    int width = _cr_gtk_width(widget), height = _cr_gtk_height(widget);
    NSView *owner = (__bridge NSView *)g_object_get_data(G_OBJECT(widget), "cr-tab-owner");
    if (owner) {
        width = (int)owner.bounds.size.width;
        height = (int)owner.bounds.size.height;
    }
    double x, y;
    if (!page || width <= 1 || height <= 1) return;
    if (!_cr_tab_view_page_origin(page, widget, &x, &y)) return;
    /* and the page, as it was given its size */
    int pageWidth = _cr_gtk_width(page), pageHeight = _cr_gtk_height(page);
    if (_cr_view_widget_is_view(page) && ((_CRAutoLayoutGtkWidget *)page)->objc_container) {
        NSSize size = ((__bridge NSView *)((_CRAutoLayoutGtkWidget *)page)->objc_container).frame.size;
        pageWidth = (int)size.width;
        pageHeight = (int)size.height;
    }
    if (pageWidth <= 1) return;
    content[0] = y;
    content[1] = x;
    content[2] = height - (y + pageHeight);
    content[3] = width - (x + pageWidth);
    (void)alignment;
}

/* The tab under the point, from the corner of the view: the strip along the side of the tabs, between the middles of
   the gaps of the labels */
NSInteger _crb_tab_view_item_at(CRViewPeer peer, double x, double y) {
    GtkNotebook *notebook = GTK_NOTEBOOK(peer);
    GtkWidget *widget = GTK_WIDGET(peer);
    double left, top;
    _cr_gtk_origin(widget, &left, &top); /* the places of the labels are in the notebook's own coordinates */
    x += left;
    y += top;
    if (!gtk_notebook_get_show_tabs(notebook)) return -1;
    GtkPositionType side = gtk_notebook_get_tab_pos(notebook);
    BOOL horizontal = side == GTK_POS_TOP || side == GTK_POS_BOTTOM;
    GtkWidget *current = gtk_notebook_get_nth_page(notebook, gtk_notebook_get_current_page(notebook));
    GdkRectangle page;
    if (!current || !_cr_gtk_bounds(current, widget, &page)) return -1;
    BOOL inStrip = horizontal ? (side == GTK_POS_TOP ? y >= 0 && y < page.y : y >= page.y + page.height)
                              : (side == GTK_POS_LEFT ? x >= 0 && x < page.x : x >= page.x + page.width);
    if (!inStrip) return -1;
    double along = horizontal ? x : y;
    /* the labels' places along the strip; a tab is as wide as its label and its padding, 12 points each side */
    int count = gtk_notebook_get_n_pages(notebook);
    double previousEnd = 0;
    for (int i = 0; i < count; i++) {
        GtkWidget *label = gtk_notebook_get_tab_label(notebook, gtk_notebook_get_nth_page(notebook, i));
        GdkRectangle r;
        if (!label || !_cr_gtk_bounds(label, widget, &r)) continue;
        double start = horizontal ? r.x : r.y, end = start + (horizontal ? r.width : r.height);
        double from = i == 0 ? start - 12 : (previousEnd + start) / 2;
        if (along < from) return -1;
        previousEnd = end;
        double next = end + 12;
        if (i + 1 < count) {
            GtkWidget *after = gtk_notebook_get_tab_label(notebook, gtk_notebook_get_nth_page(notebook, i + 1));
            GdkRectangle n;
            if (after && _cr_gtk_bounds(after, widget, &n)) next = (end + (horizontal ? n.x : n.y)) / 2;
        }
        if (along < next) return i;
    }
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

void _crb_tab_view_select(CRViewPeer peer, NSInteger index) {
    gtk_notebook_set_current_page(GTK_NOTEBOOK(peer), (gint)index);
}
