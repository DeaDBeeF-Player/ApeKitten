/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The GTK side of a view, the same for both versions: the peer (backend/_crb_view.h), the focus policy of widgets, the
 * painting entry points of the view widget (_cr_backend.h), the points of the GTK input code and what a drag offers.
 * The input controllers and the drag and drop of one version are in gtk3/ and gtk4/.
 */

#import "_cr_cg_gtk.h"
#import "_cr_internal_gtk.h"
#import <objc/runtime.h>

/* --- Life --- */

CRViewPeer _crb_view_create(void *view, BOOL hasDraw, BOOL hasCustomLayout) {
    GtkWidget *area = _cr_view_widget_new(view, hasDraw, hasCustomLayout);
    _cr_gtk_set_focusable(area, TRUE);
    _cr_view_install_input(area, view);
    return area;
}

void _crb_view_adopt(CRViewPeer peer, void *view) {
    GtkWidget *widget = (GtkWidget *)peer;
    NSView *owner = (__bridge NSView *)view;
    g_object_ref_sink(widget);
    _CRViewApplyFocusPolicy(owner, widget);
    /* The view of a widget, for the input router (unretained; cleared before the widget goes) */
    g_object_set_data(G_OBJECT(widget), "cr-nsview", view);
    /* Lets the widget tree dump (see docs/DEBUGGING.md) show the owning NSView class */
    gtk_widget_set_name(widget, class_getName(object_getClass(owner)));
    if (_cr_widget_is_native_control(widget)) {
        _cr_control_install_menu_click(widget, view);
    }
    if (_cr_widget_is_native_control(widget) || GTK_IS_NOTEBOOK(widget)) {
        _cr_gtk_add_class(widget, "cr-control"); /* (the font size) */
        _cr_widget_keep_font(widget);
    }
}

gboolean _cr_widget_is_native_control(GtkWidget *widget) {
    return !_cr_view_widget_is_view(widget) && !GTK_IS_DRAWING_AREA(widget) && !GTK_IS_SCROLLED_WINDOW(widget) &&
           !GTK_IS_NOTEBOOK(widget);
}

void _CRDisconnectWidgetSignals(GtkWidget *widget, gpointer data) {
    if (!widget || !data) return;
    g_signal_handlers_disconnect_by_data(widget, data);
    _cr_gtk_disconnect_controllers(widget, data);
}

static void _cr_disconnect_tree_child(GtkWidget *child, gpointer data) {
    _CRDisconnectWidgetTreeSignals(child, data);
}

void _CRDisconnectWidgetTreeSignals(GtkWidget *widget, gpointer data) {
    if (!widget || !data) return;
    _CRDisconnectWidgetSignals(widget, data);
    _cr_gtk_foreach_child(widget, _cr_disconnect_tree_child, data);
}

void _crb_view_release(CRViewPeer peer, void *view) {
    GtkWidget *widget = (GtkWidget *)peer;
    if (GTK_IS_DRAWING_AREA(widget)) {
        _cr_gtk_drawing_area_clear_draw(widget);
    }
    if (_cr_view_widget_is_view(widget)) {
        /* The widget can outlive its view (GTK may still hold a reference) */
        ((_CRAutoLayoutGtkWidget *)widget)->objc_container = NULL;
    }
    _CRDisconnectWidgetSignals(widget, view);
    g_object_set_data(G_OBJECT(widget), "cr-nsview", NULL);
    g_object_unref(widget);
}

/* --- Parent and order, frame and visibility --- */

void _crb_view_add_child(CRViewPeer parent, CRViewPeer child) {
    if (_cr_view_widget_is_view((GtkWidget *)parent) && gtk_widget_get_parent((GtkWidget *)child) == NULL) {
        _cr_view_widget_add((GtkWidget *)parent, (GtkWidget *)child);
    }
}

void _crb_view_restack(CRViewPeer peer, CRViewPeer sibling, BOOL above) {
    GtkWidget *parent = gtk_widget_get_parent((GtkWidget *)peer);
    if (peer == sibling || !_cr_view_widget_is_view(parent) || gtk_widget_get_parent((GtkWidget *)sibling) != parent) {
        return;
    }
    _cr_view_widget_restack(parent, (GtkWidget *)peer, (GtkWidget *)sibling, above ? TRUE : FALSE);
}

void _crb_view_remove_from_parent(CRViewPeer peer) {
    GtkWidget *widget = (GtkWidget *)peer;
    GtkWidget *parent = gtk_widget_get_parent(widget);
    if (parent) {
        if (GTK_IS_VIEWPORT(parent)) {
            /* the scroll view's (_crb_scroll_view_set_fit) */
            gtk_widget_set_halign(widget, GTK_ALIGN_FILL);
            gtk_widget_set_valign(widget, GTK_ALIGN_FILL);
        }
        if (GTK_IS_BOX(parent)) {
            _cr_gtk_box_remove(parent, widget);
        } else {
            _cr_gtk_unparent(widget);
        }
    }
}

/* What a container has set on a widget it holds: its size and place, and the column of a table it follows */
static void _cr_copy_placement(GtkWidget *old, GtkWidget *neu) {
    int width = -1, height = -1;
    gtk_widget_get_size_request(old, &width, &height);
    gtk_widget_set_size_request(neu, width, height);
    gtk_widget_set_halign(neu, gtk_widget_get_halign(old));
    gtk_widget_set_valign(neu, gtk_widget_get_valign(old));
    gboolean set = FALSE;
    g_object_get(old, "hexpand-set", &set, NULL);
    if (set) gtk_widget_set_hexpand(neu, gtk_widget_get_hexpand(old));
    g_object_get(old, "vexpand-set", &set, NULL);
    if (set) gtk_widget_set_vexpand(neu, gtk_widget_get_vexpand(old));
    gtk_widget_set_margin_start(neu, gtk_widget_get_margin_start(old));
    gtk_widget_set_margin_end(neu, gtk_widget_get_margin_end(old));
    gtk_widget_set_margin_top(neu, gtk_widget_get_margin_top(old));
    gtk_widget_set_margin_bottom(neu, gtk_widget_get_margin_bottom(old));
    g_object_set_data(G_OBJECT(neu), "cr-col", g_object_get_data(G_OBJECT(old), "cr-col"));
}

void _crb_view_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, void *view) {
    GtkWidget *old = (GtkWidget *)oldPeer, *neu = (GtkWidget *)newPeer;
    GtkWidget *parent = gtk_widget_get_parent(old);
    _cr_copy_placement(old, neu);
    if (parent && _cr_view_widget_is_view(parent)) {
        _cr_view_widget_replace(parent, old, neu);
    } else if (parent && GTK_IS_BOX(parent)) {
#if CR_GTK == 3
        int position = 0;
        gtk_container_child_get(GTK_CONTAINER(parent), old, "position", &position, NULL);
        _cr_gtk_box_remove(parent, old);
        _cr_gtk_box_append(parent, neu);
        gtk_box_reorder_child(GTK_BOX(parent), neu, position);
#else
        gtk_box_insert_child_after(GTK_BOX(parent), neu, old);
        _cr_gtk_box_remove(parent, old);
#endif
    } else if (parent) {
        _cr_gtk_set_child(parent, neu);
    }
    _crb_view_release(oldPeer, view);
}

void _crb_view_size(CRViewPeer peer, int *width, int *height) {
    GtkWidget *widget = (GtkWidget *)peer;
    *width = _cr_gtk_width(widget);
    *height = _cr_gtk_height(widget);
#if CR_GTK == 4
    /* GTK 4's width and height are those of the content: the view is the widget with its CSS padding and border */
    GdkRectangle whole;
    if ((*width > 0 || *height > 0) && _cr_gtk_bounds(widget, widget, &whole)) {
        *width = whole.width;
        *height = whole.height;
    }
#endif
}

void _crb_view_queue_place(CRViewPeer peer) {
    gtk_widget_queue_allocate((GtkWidget *)peer);
    _cr_layout_queued((GtkWidget *)peer);
    _cr_layout_await((GtkWidget *)peer);
}

void _crb_view_set_visible(CRViewPeer peer, BOOL visible) {
    _cr_gtk_set_visible((GtkWidget *)peer, visible ? TRUE : FALSE);
}

BOOL _crb_view_is_visible(CRViewPeer peer) {
    return gtk_widget_is_visible((GtkWidget *)peer) ? YES : NO;
}

void _crb_view_set_opacity(CRViewPeer peer, CGFloat opacity) {
    gtk_widget_set_opacity((GtkWidget *)peer, opacity);
}

/* (GTK shows the tool tip of the widget under the pointer, else of the nearest one around it which has one) */
void _crb_view_set_tooltip(CRViewPeer peer, NSString *toolTip) {
    gtk_widget_set_tooltip_text((GtkWidget *)peer, toolTip.length > 0 ? toolTip.UTF8String : NULL);
}

void _crb_view_invalidate(CRViewPeer peer) {
#if CR_GTK == 3
    if (_cr_view_widget_is_view((GtkWidget *)peer)) {
        _cr_view_widget_queue_draw((GtkWidget *)peer);
        return;
    }
#endif
    gtk_widget_queue_draw((GtkWidget *)peer);
}

void _crb_view_invalidate_rect(CRViewPeer peer, double x, double y, double width, double height) {
#if CR_GTK == 3
    /* the parts which are invalidated one after another make one region, and the next paint is clipped to it */
    int left = (int)floor(x), top = (int)floor(y);
    int right = (int)ceil(x + width), bottom = (int)ceil(y + height);
    GtkWidget *widget = (GtkWidget *)peer;
    GtkAllocation in = { 0, 0, 0, 0 };
    /* GTK takes the area in the coordinates of the GdkWindow, which a view shares with the widgets around it */
    if (!gtk_widget_get_has_window(widget)) gtk_widget_get_allocation(widget, &in);
    gtk_widget_queue_draw_area(widget, in.x + left, in.y + top, right - left, bottom - top);
#else
    /* GTK 4 draws a widget as a whole, a part of it is not invalidated */
    (void)x; (void)y; (void)width; (void)height;
    gtk_widget_queue_draw((GtkWidget *)peer);
#endif
}

BOOL _crb_view_paint_keeps_hidden_parts(void) {
#if CR_GTK == 3
    /* the viewport of a scrolled window keeps a picture of its child which is a little larger than what shows (GTK's
       pixel cache) and paints into its edges what scrolls into sight next: the clip of such a paint lies outside of
       what shows */
    return YES;
#else
    /* GTK 4 records the whole widget; the scrolled window paints the content again when it scrolls (CRContainer.m) */
    return NO;
#endif
}

void _crb_view_paint_picture(CRViewPeer peer, CGContextRef c) {
    GtkWidget *widget = (GtkWidget *)peer;
    if (!gtk_widget_get_mapped(widget)) return;
    cairo_save(c);
    _cr_widget_paint_picture(widget, c);
    cairo_restore(c);
}

/* --- Points --- */

#if CR_GTK == 4
/* How far the adjustment is ahead of the content, whose corner is at `place` in the viewport. (Content which does not
   scroll is where its alignment puts it.) */
static double _cr_adjustment_ahead(GtkAdjustment *adjustment, double place) {
    double range = gtk_adjustment_get_upper(adjustment) - gtk_adjustment_get_page_size(adjustment);
    return range > 0.0 ? -floor(gtk_adjustment_get_value(adjustment)) - place : 0.0;
}

/* GTK 4 moves what is scrolled with the next layout, but a view is at once where the program has scrolled it: how far
   the widget has still to go, in all the scrolled areas it is in. (GTK 3 moves it at once.) */
static void _cr_scroll_ahead(GtkWidget *widget, double *x, double *y) {
    *x = 0.0;
    *y = 0.0;
    for (GtkWidget *w = widget, *parent; (parent = gtk_widget_get_parent(w)); w = parent) {
        graphene_rect_t bounds;
        if (!GTK_IS_VIEWPORT(parent) || !gtk_widget_compute_bounds(w, parent, &bounds)) continue;
        GtkScrollable *viewport = GTK_SCROLLABLE(parent);
        *x += _cr_adjustment_ahead(gtk_scrollable_get_hadjustment(viewport), bounds.origin.x);
        *y += _cr_adjustment_ahead(gtk_scrollable_get_vadjustment(viewport), bounds.origin.y);
    }
}
#endif

/* (from the corner of a view, as _crb_view_size counts: the whole widget) */
BOOL _crb_view_translate_point(CRViewPeer from, CRViewPeer to, double x, double y, double *outX, double *outY) {
    double fromX, fromY, toX, toY;
    _cr_gtk_origin((GtkWidget *)from, &fromX, &fromY);
    if (!_cr_gtk_translate_point((GtkWidget *)from, (GtkWidget *)to, fromX + x, fromY + y, outX, outY)) return NO;
    _cr_gtk_origin((GtkWidget *)to, &toX, &toY);
    *outX -= toX;
    *outY -= toY;
#if CR_GTK == 4
    /* (areas which both are in cancel out) */
    _cr_scroll_ahead((GtkWidget *)from, &fromX, &fromY);
    _cr_scroll_ahead((GtkWidget *)to, &toX, &toY);
    *outX += fromX - toX;
    *outY += fromY - toY;
#endif
    return YES;
}

BOOL _crb_view_contains(CRViewPeer peer, CRViewPeer other) {
    return other == peer || gtk_widget_is_ancestor((GtkWidget *)other, (GtkWidget *)peer);
}

/* The window which shows the widget; a page of a tab view which is not the selected one is in no window, though the
   notebook keeps its widget */
NSWindow *_crb_view_window(CRViewPeer peer) {
    for (GtkWidget *child = (GtkWidget *)peer, *parent = gtk_widget_get_parent(child); parent;
         child = parent, parent = gtk_widget_get_parent(child)) {
        if (GTK_IS_NOTEBOOK(parent) && gtk_notebook_get_nth_page(GTK_NOTEBOOK(parent),
                gtk_notebook_get_current_page(GTK_NOTEBOOK(parent))) != child) return nil;
    }
    return _cr_window_for_widget((GtkWidget *)peer);
}

/* --- Keyboard focus --- */

/* Makes the widgets of a control which GTK made focusable (the button of a combo box, not the box around it) that, or
   not */
static void _cr_set_subtree_focusable(GtkWidget *w, gboolean focusable) {
#if CR_GTK == 3
    BOOL skip = GTK_IS_MENU_SHELL(w) || GTK_IS_WINDOW(w);
#else
    BOOL skip = GTK_IS_POPOVER(w) || GTK_IS_WINDOW(w);
#endif
    if (skip) return;
    enum { Unknown, No, Yes };
    int natural = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-focusable"));
    if (natural == Unknown) {
        natural = _cr_gtk_is_focusable(w) ? Yes : No;
        g_object_set_data(G_OBJECT(w), "cr-focusable", GINT_TO_POINTER(natural));
    }
    if (natural == Yes) _cr_gtk_set_focusable(w, focusable);
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) _cr_set_subtree_focusable(c, focusable);
}

static void _cr_set_subtree_focus_on_click(GtkWidget *w, gboolean takes) {
    gtk_widget_set_focus_on_click(w, takes);
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) _cr_set_subtree_focus_on_click(c, takes);
}

/* Called for the widget of a view when it is made, and when what decides has changed: a push control takes no focus by a
   click unless it opts in, and one which is kept from Tab is not focusable at all */
void _CRViewApplyFocusPolicy(NSView *view, GtkWidget *widget) {
    if (!widget) return;
    if (_CRViewIsPushControl(view)) {
        BOOL optsIn = _CRViewAcceptsFocusByItself(view), kept = !optsIn && _CRViewIsKeptFromTab(view);
        g_object_set_data(G_OBJECT(widget), "cr-no-focus", GINT_TO_POINTER(kept ? 2 : 0)); /* 2: with what is inside it */
        _cr_set_subtree_focusable(widget, kept ? FALSE : TRUE);
        _cr_set_subtree_focus_on_click(widget, optsIn ? TRUE : FALSE);
        if ([view isKindOfClass:[NSSegmentedControl class]] && !kept) _cr_segmented_update_tab_stop(widget);
    }
#if CR_GTK == 4
    /* GTK 4 puts every focusable widget in the Tab chain (GTK 3's view widgets have their own, see CRViewWidget.m) */
    else if (_cr_view_widget_is_view(widget) && !_CRViewAcceptsFocusByItself(view)) {
        g_object_set_data(G_OBJECT(widget), "cr-no-focus", GINT_TO_POINTER(1)); /* the widget only */
        _cr_gtk_set_focusable(widget, FALSE);
    }
#endif
}

/* GTK scrolls a viewport to the widget in it which gets the focus: a table, which is higher than what shows, to its top.
   In AppKit a view which becomes the first responder is not scrolled to, so the viewports around the widget leave their
   place alone while it gets the focus (Tab, which GTK handles itself, still scrolls to the next control). */
static void _cr_grab_focus_without_scrolling(GtkWidget *widget) {
#if CR_GTK == 4
    GSList *viewports = NULL;
    for (GtkWidget *w = gtk_widget_get_parent(widget); w; w = gtk_widget_get_parent(w)) {
        if (!GTK_IS_VIEWPORT(w) || !gtk_viewport_get_scroll_to_focus(GTK_VIEWPORT(w))) continue;
        viewports = g_slist_prepend(viewports, g_object_ref(w));
        gtk_viewport_set_scroll_to_focus(GTK_VIEWPORT(w), FALSE);
    }
    gtk_widget_grab_focus(widget);
    for (GSList *l = viewports; l; l = l->next) gtk_viewport_set_scroll_to_focus(GTK_VIEWPORT(l->data), TRUE);
    g_slist_free_full(viewports, g_object_unref);
#else
    GSList *saved = NULL; /* container, its horizontal and its vertical adjustment, and so on */
    for (GtkWidget *w = gtk_widget_get_parent(widget); w; w = gtk_widget_get_parent(w)) {
        GtkAdjustment *h = gtk_container_get_focus_hadjustment(GTK_CONTAINER(w));
        GtkAdjustment *v = gtk_container_get_focus_vadjustment(GTK_CONTAINER(w));
        if (!h && !v) continue;
        saved = g_slist_prepend(saved, v ? g_object_ref(v) : NULL);
        saved = g_slist_prepend(saved, h ? g_object_ref(h) : NULL);
        saved = g_slist_prepend(saved, g_object_ref(w));
        gtk_container_set_focus_hadjustment(GTK_CONTAINER(w), NULL);
        gtk_container_set_focus_vadjustment(GTK_CONTAINER(w), NULL);
    }
    gtk_widget_grab_focus(widget);
    for (GSList *l = saved; l; l = l->next->next->next) {
        gtk_container_set_focus_hadjustment(GTK_CONTAINER(l->data), l->next->data);
        gtk_container_set_focus_vadjustment(GTK_CONTAINER(l->data), l->next->next->data);
    }
    for (GSList *l = saved; l; l = l->next) {
        if (l->data) g_object_unref(l->data);
    }
    g_slist_free(saved);
#endif
}

void _crb_view_update_tab_stop(CRViewPeer peer, void *view) {
    if (_CRViewIsPushControl((__bridge NSView *)view)) {
        _CRViewApplyFocusPolicy((__bridge NSView *)view, (GtkWidget *)peer);
    }
}

/* The program makes a view the first responder: a widget which is not focusable for the user takes the focus anyway */
void _crb_view_grab_focus(CRViewPeer peer) {
    GtkWidget *widget = (GtkWidget *)peer;
    int mode = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(widget), "cr-no-focus"));
    GtkWidget *segment = _cr_segmented_tab_stop(widget);
    if (segment) {
        _cr_gtk_set_focusable(segment, TRUE);
        _cr_grab_focus_without_scrolling(segment);
        if (mode == 2) _cr_gtk_set_focusable(segment, FALSE);
        return;
    }
#if CR_GTK == 4
    /* As in AppKit the text of a field which gets the focus is selected. The text widget of an entry does that, but a
       search entry hands the focus to it without selecting (unlike its Tab), so it is asked directly. */
    if (GTK_IS_SEARCH_ENTRY(widget)) widget = _cr_gtk_editable_text_widget(widget);
#endif
    if (mode == 2) _cr_set_subtree_focusable(widget, TRUE);
    else if (mode == 1) _cr_gtk_set_focusable(widget, TRUE);
    _cr_grab_focus_without_scrolling(widget);
    if (mode == 2) _cr_set_subtree_focusable(widget, FALSE);
    else if (mode == 1) _cr_gtk_set_focusable(widget, FALSE);
}

void _crb_view_drop_focus(CRViewPeer peer) {
    GtkWidget *widget = (GtkWidget *)peer;
    GtkWidget *root = _cr_gtk_toplevel(widget);
    GtkWidget *focus = root && GTK_IS_WINDOW(root) ? _cr_gtk_focus(root) : NULL;
    if (focus && (focus == widget || gtk_widget_is_ancestor(focus, widget))) {
        gtk_window_set_focus(GTK_WINDOW(root), NULL);
    }
}

/* --- The view widget's entry points (the type is in gtk3/ and gtk4/CRViewWidget.m) --- */

static NSView *_cr_view_of_view_widget(GtkWidget *widget) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    return self->objc_container ? (__bridge NSView *)self->objc_container : nil;
}

gboolean _cr_view_widget_is_tab_stop(GtkWidget *widget) {
    return _CRViewIsTabStop(_cr_view_of_view_widget(widget)) ? TRUE : FALSE;
}

gboolean _cr_view_paint_needed(GtkWidget *widget, int w, int h) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    return _CRViewNeedsDraw(_cr_view_of_view_widget(widget), self->has_draw, w, h) ? TRUE : FALSE;
}

void _cr_view_paint(GtkWidget *widget, cairo_t *cr, int w, int h) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    NSView *view = _cr_view_of_view_widget(widget);
#if CR_GTK == 4
    NSWindow *window = view.window;
    if (window) _cr_cg_set_device_scale(cr, window.backingScaleFactor);
#endif
    _CRViewDraw(view, self->has_draw, cr, w, h);
}

gboolean _cr_view_clips_children(GtkWidget *widget, int w, int h, double *radius) {
    return _CRViewLayerClipsSubviews(_cr_view_of_view_widget(widget), w, h, radius) ? TRUE : FALSE;
}

void _cr_view_clip_children(GtkWidget *widget, cairo_t *cr, int w, int h) {
    _CRViewClipToLayer(_cr_view_of_view_widget(widget), cr, w, h);
}

gboolean _cr_view_has_border(GtkWidget *widget, int w, int h) {
    return _CRViewHasBorder(_cr_view_of_view_widget(widget), w, h) ? TRUE : FALSE;
}

void _cr_view_paint_border(GtkWidget *widget, cairo_t *cr, int w, int h) {
    _CRViewDrawBorder(_cr_view_of_view_widget(widget), cr, w, h);
}

gboolean _cr_view_has_shadow(GtkWidget *widget, int w, int h, GdkRectangle *rect) {
    CGRect r;
    if (!_CRViewHasShadow(_cr_view_of_view_widget(widget), w, h, &r)) return FALSE;
    *rect = (GdkRectangle){ (int)r.origin.x, (int)r.origin.y, (int)r.size.width, (int)r.size.height };
    return TRUE;
}

void _cr_view_paint_shadow(GtkWidget *widget, cairo_t *cr, int w, int h) {
    _CRViewDrawShadow(_cr_view_of_view_widget(widget), cr, w, h);
}

/* --- Points and widgets of a view, in GTK's terms --- */

@implementation NSView (CRGtkGeometry)

- (GtkWidget *)_gtkWidget { return (GtkWidget *)_peer; }

/* A point in this widget's GTK space (top left origin), as the position of a mouse event, in window space */
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y {
    GtkWidget *w = _peer;
    NSView *content = self.window.contentView;
    GtkWidget *root = content ? [content _peer] : NULL;
    double outX, outY;
    if (w && root && _cr_gtk_translate_point(w, root, x, y, &outX, &outY)) {
        return NSMakePoint(outX, (CGFloat)_cr_gtk_height(root) - outY);
    }
    return NSMakePoint(x, (w ? (double)_cr_gtk_height(w) : 0.0) - y);
}

/* A point in this view's space, in the GTK space of this view's widget */
- (NSPoint)_gtkPointFromViewPoint:(NSPoint)p {
    if (!_peer) return p;
    int width = 0, height = 0;
    double x, y;
    _crb_view_size(_peer, &width, &height);
    _cr_gtk_origin(_peer, &x, &y);
    return NSMakePoint(x + p.x, y + ([self isFlipped] ? p.y : (CGFloat)height - p.y));
}

@end

/* --- What a drag carries out to other programs --- */

/* The string a pasteboard value gives (NSString, or UTF-8 data), nil for anything else */
static NSString *_cr_drag_plist_string(id plist) {
    if ([plist isKindOfClass:[NSString class]]) return plist;
    if ([plist isKindOfClass:[NSData class]] && [(NSData *)plist length] > 0) {
        return [[NSString alloc] initWithData:plist encoding:4 /* NSUTF8StringEncoding */];
    }
    return nil;
}

/* What the dragging items carry out to other programs, taken from their pasteboard writers: the URIs of their
   public.file-url strings and NSFilenamesPboardType paths (as text/uri-list holds them), and the text of their
   public.utf8-plain-text strings joined by newlines. The writers are asked, not the drag pasteboard: that one keeps one
   value for each type, whatever the number of items. */
void _CRDragOutboundData(NSArray<NSDraggingItem *> *items, NSArray<NSString *> **outUris, NSString **outText) {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    NSMutableArray<NSString *> *uris = [NSMutableArray array];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSDraggingItem *di in items) {
        id<NSPasteboardWriting> writer = di.item;
        if (!writer) continue;
        NSArray<NSPasteboardType> *types = [writer writableTypesForPasteboard:pb];
        BOOL gotFile = NO;
        if ([types containsObject:NSPasteboardTypeFileURL]) {
            NSString *s = _cr_drag_plist_string([writer pasteboardPropertyListForType:NSPasteboardTypeFileURL]);
            if (s.length > 0 && [s rangeOfString:@":"].location != NSNotFound) {
                if ([s hasPrefix:@"file:"]) {
                    /* a URI of text/uri-list has its characters escaped, the string of a URL object may not (a space) */
                    char *path = g_filename_from_uri([s UTF8String], NULL, NULL);
                    char *uri = path ? g_filename_to_uri(path, NULL, NULL) : NULL;
                    if (uri) s = [NSString stringWithUTF8String:uri];
                    g_free(uri);
                    g_free(path);
                }
                [uris addObject:s];
                gotFile = YES;
            }
        }
        if (!gotFile && [types containsObject:NSFilenamesPboardType]) {
            id plist = [writer pasteboardPropertyListForType:NSFilenamesPboardType];
            if ([plist isKindOfClass:[NSData class]]) plist = [NSKeyedUnarchiver unarchiveObjectWithData:plist];
            NSArray *paths = [plist isKindOfClass:[NSArray class]] ? plist : nil;
            for (id p in paths) {
                if (![p isKindOfClass:[NSString class]] || ![(NSString *)p hasPrefix:@"/"]) continue;
                char *uri = g_filename_to_uri([(NSString *)p UTF8String], NULL, NULL);
                if (uri) {
                    [uris addObject:[NSString stringWithUTF8String:uri]];
                    g_free(uri);
                }
            }
        }
        if ([types containsObject:NSPasteboardTypeString]) {
            NSString *s = _cr_drag_plist_string([writer pasteboardPropertyListForType:NSPasteboardTypeString]);
            if (s.length > 0) [texts addObject:s];
        }
    }
    *outUris = uris;
    *outText = texts.count > 0 ? [texts componentsJoinedByString:@"\n"] : nil;
}

/* The picture of a drag as a surface (see _cr_internal_gtk.h): _CRDragPicture drawn at the pixels of the default image
   scale, the hot spot scaled to them */
cairo_surface_t *_cr_dnd_picture(NSView *view, NSArray<NSDraggingItem *> *items, NSEvent *event, double *ptW,
                                 double *ptH, double *hotX, double *hotY) {
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _CRDragPicture(view, items, &origin);
    if (!picture) return NULL;
    NSSize size = picture.size;
    NSRect proposed = NSMakeRect(0, 0, size.width, size.height);
    cairo_surface_t *surf = (cairo_surface_t *)[picture CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!surf || cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) return NULL;
    NSPoint hot = _CRDragPictureHotspot(view, event, origin, size);
    *ptW = size.width;
    *ptH = size.height;
    *hotX = hot.x * cairo_image_surface_get_width(surf) / size.width;
    *hotY = hot.y * cairo_image_surface_get_height(surf) / size.height;
    return surf;
}
