/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRInput.m (GTK 3): the input router of a toplevel. The GTK 4 counterpart is the per-view controllers in
 * gtk4/CRViewInput.m.
 *
 * A GTK 3 view widget has no GdkWindow, so GTK never sends it a pointer event, and
 * a capture phase controller only runs on the toplevel. So every NSWindow gets one set of capture phase controllers on
 * its GtkWindow: press and release (a multi press gesture for any button, and a drag gesture, whose end always
 * comes), motion, scroll and keys. For a pointer event the router
 *   1. asks the window (-sendEvent:) about a press, as the GTK 4 window controller does;
 *   2. looks at the widget under the pointer: a native control with a window of its own (button, entry, scale,
 *      scrollbar, notebook tab) keeps the event, it is not taken from GTK (claiming a sequence suppresses the
 *      widget's own handling, not claiming leaves it alone); only a secondary click goes to the view of the control,
 *      which may have a context menu;
 *   3. finds the NSView under the pointer (the deepest widget, the view widget around it, -[NSView hitTest:]) and gives
 *      the event to it through the same _CRView* functions the GTK 4 callbacks use (_CREvents.h);
 *   4. claims the GTK sequence only if a responder took the event (a mouseDown: which does not hand it on to super),
 *      so that a view which does nothing with a click leaves it to the native widgets behind it (the rows of a table).
 * After a press the same view gets the drag and the release, wherever the pointer goes (AppKit's mouse down view).
 * Keys: the window's key equivalents and Escape/Return buttons first (as the GTK 4 toplevel controller), then the
 * view which has the keyboard focus; a focused native widget (entry, text view, button, list) has the key before the
 * views, so typing into a text field is left alone: its views see what it did not use, in the bubble phase.
 */
#import <AppKit/AppKit.h>
#import "../gtk/_cr_internal_gtk.h"

@interface _CRInputRouter : NSObject {
@public
    __weak NSWindow *window;
    GtkWidget *toplevel;          /* unretained: the router is kept by the toplevel */
    NSView *pressView;            /* the view which got the mouse down which has not been released yet */
    guint pressButton;
    BOOL pressActive;
    BOOL replayingScroll;         /* a scroll event which no view took is being given to the widgets */
    double dragX, dragY;          /* toplevel coordinates of the last drag event */
    double lastX, lastY;          /* of the last motion */
    char *cursorName;             /* the cursor now set on the toplevel's window, NULL for the default one */
}
@end

@implementation _CRInputRouter
- (void)dealloc {
    g_free(cursorName);
}
@end

static void _cr_router_release_cb(gpointer data) {
    (void)CFBridgingRelease(data);
}

static _CRInputRouter *_cr_router_for(GtkWidget *toplevel) {
    return toplevel ? (__bridge _CRInputRouter *)g_object_get_data(G_OBJECT(toplevel), "cr-input-router") : nil;
}

/* The NSWindow of the signal data, and its router, or nil when the window is going away */
static _CRInputRouter *_cr_router_of(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    GtkWidget *tl = win ? [win _gtkWindowWidget] : NULL;
    return _cr_router_for(tl);
}

/* --- What is under the pointer --- */

static void _cr_router_collect(GtkWidget *child, gpointer data) {
    g_ptr_array_add((GPtrArray *)data, child);
}

static GtkWidget *_cr_router_deepest(GtkWidget *w, int x, int y);

/* The deepest widget at (x, y) of w inside the child c, or NULL if the point is not over the visible child */
static GtkWidget *_cr_router_deepest_in_child(GtkWidget *w, GtkWidget *c, int x, int y) {
    if (!gtk_widget_get_visible(c) || !gtk_widget_get_child_visible(c) || !gtk_widget_get_mapped(c)) return NULL;
    int cx, cy;
    if (!gtk_widget_translate_coordinates(w, c, x, y, &cx, &cy)) return NULL;
    if (cx < 0 || cy < 0 || cx >= gtk_widget_get_allocated_width(c) || cy >= gtk_widget_get_allocated_height(c)) return NULL;
    return _cr_router_deepest(c, cx, cy);
}

/* The deepest visible widget at a point given in the coordinates of w. Children are tried from the last one (the
   topmost: a container draws them in order) and include the internal ones (scrollbars, notebook tabs). The popovers
   of a window come first: they are over everything, though forall lists them before the window's child. */
static GtkWidget *_cr_router_deepest(GtkWidget *w, int x, int y) {
    if (!GTK_IS_CONTAINER(w)) return w;
    GPtrArray *children = g_ptr_array_new();
    gtk_container_forall(GTK_CONTAINER(w), _cr_router_collect, children);
    GtkWidget *found = NULL;
    for (guint i = children->len; i > 0 && !found; i--) {
        GtkWidget *c = g_ptr_array_index(children, i - 1);
        if (GTK_IS_POPOVER(c)) found = _cr_router_deepest_in_child(w, c, x, y);
    }
    for (guint i = children->len; i > 0 && !found; i--) {
        GtkWidget *c = g_ptr_array_index(children, i - 1);
        if (!GTK_IS_POPOVER(c)) found = _cr_router_deepest_in_child(w, c, x, y);
    }
    g_ptr_array_unref(children);
    return found ? found : w;
}

/* The view whose widget is a view widget (the default widget of an NSView, which hosts subviews), or nil */
static NSView *_cr_router_view_of_widget(GtkWidget *w) {
    if (!_cr_view_widget_is_view(w)) return nil;
    return (__bridge NSView *)((_CRAutoLayoutGtkWidget *)w)->objc_container;
}

/* The NSView which has this widget, of any kind (a button, a table), or nil */
static NSView *_cr_router_any_view_of_widget(GtkWidget *w) {
    return (__bridge NSView *)g_object_get_data(G_OBJECT(w), "cr-nsview");
}

/* The views around the widget d from the innermost outwards: every NSView whose widget is d or above it
   (customOnly: those with a view widget, which are the ones that get entered and exited) */
static NSMutableArray<NSView *> *_cr_router_view_chain(GtkWidget *d, BOOL customOnly) {
    NSMutableArray<NSView *> *chain = [NSMutableArray array];
    for (GtkWidget *w = d; w; w = gtk_widget_get_parent(w)) {
        NSView *v = customOnly ? _cr_router_view_of_widget(w) : _cr_router_any_view_of_widget(w);
        if (v) [chain addObject:v];
    }
    return chain;
}

/* The event's widget is the one which owns the GdkWindow the event came to. A widget without a window of its own (the
   views, labels, boxes) never is; the types below have a window but only paint (they are of no concern to the router) */
static BOOL _cr_router_passes_events(GtkWidget *e) {
    return GTK_IS_WINDOW(e) || GTK_IS_VIEWPORT(e) || GTK_IS_SCROLLED_WINDOW(e) || GTK_IS_LIST_BOX(e) ||
           GTK_IS_LIST_BOX_ROW(e) || GTK_IS_DRAWING_AREA(e) || GTK_IS_EVENT_BOX(e) || GTK_IS_BOX(e) ||
           GTK_IS_GRID(e) || GTK_IS_FIXED(e) || GTK_IS_IMAGE(e) || GTK_IS_LABEL(e) || GTK_IS_SEPARATOR(e) ||
           GTK_IS_OVERLAY(e) || _cr_view_widget_is_view(e);
}

/* Whether a view is in front of the widget which owns the event's window: the widget is one which passes events on,
   or a view widget lies between the deepest widget d and it (a page of a notebook, the content of a popover). A native
   control, a button or an entry or a scale or a scrollbar, is not behind a view: it keeps the event. */
static BOOL _cr_router_view_in_front(GtkWidget *e, GtkWidget *d) {
    if (!e || _cr_router_passes_events(e)) return YES;
    for (GtkWidget *w = d; w && w != e; w = gtk_widget_get_parent(w)) {
        if (_cr_view_widget_is_view(w)) return YES;
        if (gtk_widget_get_parent(w) == NULL) return NO; /* e is not above d */
    }
    return NO;
}

/* The widget whose window the current event is for, or NULL */
static GtkWidget *_cr_router_event_widget(void) {
    GdkEvent *ev = gtk_get_current_event();
    GtkWidget *e = ev ? gtk_get_event_widget(ev) : NULL;
    if (ev) gdk_event_free(ev);
    return e;
}

/* The view under a point of the toplevel, with the view widget around the deepest widget there (the view the router
   starts at), and the deepest widget. NULL when no view is there. */
static NSView *_cr_router_hit(_CRInputRouter *r, double x, double y, GtkWidget **deepest) {
    GtkWidget *d = _cr_router_deepest(r->toplevel, (int)x, (int)y);
    if (deepest) *deepest = d;
    /* The view to ask: the one whose view widget is the innermost around the deepest widget (as in GTK 4, where its
       controllers get the event, a native widget below it has none), else the outermost view there is (a table which is
       the content view of a window). hitTest: finds the view below it, if there is one. */
    NSMutableArray<NSView *> *chain = _cr_router_view_chain(d, NO);
    NSView *c = _cr_router_view_chain(d, YES).firstObject;
    if (!c) c = chain.lastObject;
    if (!c) return nil;
    /* hitTest: takes the point in the superview of the view (its own space, if it has none, or is the document of a
       scroll view: the clip view above it has the space of the document) */
    NSView *sv = c.superview == c->_superview ? c->_superview : nil;
    GtkWidget *svw = sv ? [sv _gtkWidget] : NULL;
    GtkWidget *cw = [c _gtkWidget];
    int gx, gy;
    NSPoint p;
    if (svw && gtk_widget_translate_coordinates(r->toplevel, svw, (int)x, (int)y, &gx, &gy)) {
        p = NSMakePoint(gx, [sv isFlipped] ? gy : _cr_gtk_height(svw) - gy);
    } else if (cw && gtk_widget_translate_coordinates(r->toplevel, cw, (int)x, (int)y, &gx, &gy)) {
        p = NSMakePoint(gx, [c isFlipped] ? gy : _cr_gtk_height(cw) - gy);
    } else {
        return c;
    }
    NSView *hit = [c hitTest:p];
    return hit ? hit : c;
}

/* A point of the toplevel in window coordinates of the NSWindow (the content view's origin, Y up) */
static NSPoint _cr_router_window_point(_CRInputRouter *r, double x, double y) {
    NSView *content = r->window.contentView;
    GtkWidget *root = content ? [content _gtkWidget] : NULL;
    int cx, cy;
    if (root && gtk_widget_translate_coordinates(r->toplevel, root, (int)x, (int)y, &cx, &cy)) {
        return NSMakePoint(cx, (CGFloat)_cr_gtk_height(root) - cy);
    }
    return NSMakePoint(x, (CGFloat)gtk_widget_get_allocated_height(r->toplevel) - y);
}

/* The view a press or a motion of the pointer is for: the view under the pointer, or a split view whose divider (with
   its grab margin, which is on the panes and may be a scroll bar of one) is there. Not for a drop: there the view
   under the pointer is the drop site. */
static NSView *_cr_router_pointer_hit(_CRInputRouter *r, double x, double y, GtkWidget **deepest, BOOL dividers) {
    NSView *hit = _cr_router_hit(r, x, y, deepest);
    NSView *divider = hit && dividers ? _CRSplitViewDividerGrabbing(hit, _cr_router_window_point(r, x, y)) : nil;
    return divider ? divider : hit;
}

/* For the drop site of the toplevel (gtk3/CRDnd.m) */
NSView *_cr_input_view_at(GtkWidget *toplevel, double x, double y) {
    _CRInputRouter *r = _cr_router_for(toplevel);
    return r ? _cr_router_hit(r, x, y, NULL) : nil;
}

NSPoint _cr_input_window_point(GtkWidget *toplevel, double x, double y) {
    _CRInputRouter *r = _cr_router_for(toplevel);
    return r ? _cr_router_window_point(r, x, y) : NSMakePoint(x, y);
}

/* GTK has the pointer for a drag which a view started from mouseDragged: the press is over. The release is never
   reported (the drag grabs the pointer), and AppKit gives the view no mouseUp after a dragging session either. */
void _cr_input_drag_started(GtkWidget *toplevel) {
    _CRInputRouter *r = _cr_router_for(toplevel);
    if (!r) return;
    r->pressActive = NO;
    r->pressView = nil;
    _CRPressedButtonsMask &= ~(NSUInteger)1;
}

static NSEventModifierFlags _cr_router_flags(void) {
    GdkModifierType state = 0;
    gtk_get_current_event_state(&state);
    return _CRModifierFlagsFromGdk(state);
}

/* --- The pointer shape --- */

/* The shape the pointer has over the toplevel, set on its window (a view has none): what a view said with -[NSCursor set]
   while it handled the motion, else what a widget asked for with _cr_gtk_set_cursor (the nearest ancestor of the
   widget under the pointer which did), else the cursor rect of the views there, else the default one. The router which
   the pointer is over now is where -[NSCursor set] outside of a motion puts its cursor. */
static __weak _CRInputRouter *g_cursorRouter;

static void _cr_router_set_cursor(_CRInputRouter *r, const char *name);

/* A windowless view widget gets no events from GTK: the router finds the view by hit testing. A secondary click on a
   native widget which belongs to a view (the rows of a table, an image view's drawing area) is hit tested like any
   other, so there is nothing to forward either. */
void _cr_view_install_input(GtkWidget *widget, void *view) {
    (void)widget; (void)view;
}

void _CRViewForwardSecondaryClicks(NSView *view, GtkWidget *widget) {
    (void)view; (void)widget;
}

/* The router gives the view of a native control its secondary clicks (_cr_router_secondary_view) */
void _cr_control_install_menu_click(GtkWidget *widget, void *view) {
    (void)widget; (void)view;
}

/* The router of the toplevel asks the split views itself (_cr_router_pointer_hit) */
void _crb_split_view_grab_dividers(CRViewPeer peer, void *splitView) {
    (void)peer; (void)splitView;
}

void _crb_cursor_apply(const char *name) {
    _CRInputRouter *r = g_cursorRouter;
    if (r) _cr_router_set_cursor(r, name);
}

/* The name of the cursor on the toplevel's window now (NULL: the default one), for the tests */
const char *_cr_input_cursor_name(GtkWidget *toplevel) {
    _CRInputRouter *r = _cr_router_for(toplevel);
    return r ? r->cursorName : NULL;
}

static void _cr_router_set_cursor(_CRInputRouter *r, const char *name) {
    if (g_strcmp0(r->cursorName, name) == 0) return;
    GdkWindow *gw = gtk_widget_get_window(r->toplevel);
    if (!gw) return;
    GdkCursor *cursor = name ? gdk_cursor_new_from_name(gdk_window_get_display(gw), name) : NULL;
    gdk_window_set_cursor(gw, cursor);
    if (cursor) g_object_unref(cursor);
    g_free(r->cursorName);
    r->cursorName = g_strdup(name);
}

/* --- Mouse buttons --- */

/* A controller of a popover (it has a window of its own, see _cr_input_install_popover) gives points in the popover:
   they become points of the toplevel, which the rest of the router works in. A press or a motion without a button
   which is not in the popover (a modal popover is sent every event of the window) is none of its views: NO. */
static BOOL _cr_router_point_in_toplevel(_CRInputRouter *r, GtkEventController *c, double *x, double *y, BOOL mustBeInside) {
    GtkWidget *w = gtk_event_controller_get_widget(c);
    if (!w || w == r->toplevel) return YES;
    if (mustBeInside && (*x < 0 || *y < 0 || *x >= gtk_widget_get_allocated_width(w) || *y >= gtk_widget_get_allocated_height(w))) {
        return NO;
    }
    int tx, ty;
    if (gtk_widget_translate_coordinates(w, r->toplevel, (int)*x, (int)*y, &tx, &ty)) {
        *x = tx;
        *y = ty;
    }
    return YES;
}

/* The view which gets a secondary click on a native control: the one of the control, which shows its menu or hands the click
   on to its superview, as in AppKit. nil for a scroll bar, and for a text widget whose view has no answer of its own:
   the widget shows its menu (cut, copy, paste). */
static NSView *_cr_router_secondary_view(GtkWidget *e) {
    if (!e || GTK_IS_SCROLLBAR(e)) return nil;
    NSView *view = _cr_router_view_chain(e, NO).firstObject;
    if ((GTK_IS_ENTRY(e) || GTK_IS_TEXT_VIEW(e)) && !_CRViewAnswersSecondaryClick(view)) return nil;
    return view;
}

/* A press on a native control which opens a modern menu in the place of the control's own */
static BOOL _cr_router_open_modern_menu(GtkWidget *e, guint btn, NSPoint point) {
    if (!e || !gtk_widget_is_sensitive(e)) return NO;
    if (btn == GDK_BUTTON_SECONDARY) {
        return (GTK_IS_ENTRY(e) || GTK_IS_TEXT_VIEW(e)) && _cr_text_open_modern_menu(e, point, btn);
    }
    if (btn == GDK_BUTTON_PRIMARY && GTK_IS_ENTRY(e)) return _cr_combo_box_open_modern_list(e, point, btn);
    GtkWidget *combo = btn == GDK_BUTTON_PRIMARY ? gtk_widget_get_ancestor(e, GTK_TYPE_COMBO_BOX) : NULL;
    return combo && _cr_combo_open_modern_menu(combo, btn);
}

static void _cr_router_pressed_cb(GtkGestureMultiPress *gesture, gint n_press, gdouble x, gdouble y, gpointer data) {
    _CRInputRouter *r = _cr_router_of(data);
    if (!r) return;
    if (!_cr_router_point_in_toplevel(r, GTK_EVENT_CONTROLLER(gesture), &x, &y, YES)) return;
    NSWindow *win = r->window;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    NSEventModifierFlags flags = _cr_router_flags();
    NSPoint point = _cr_router_window_point(r, x, y);

    /* the window sees every press first; a window subclass which swallows it takes it from everybody */
    if (win && !_CRWindowSendMouseDown(win, btn, n_press, flags, point)) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
        return;
    }
    GtkWidget *d = NULL;
    NSView *hit = _cr_router_pointer_hit(r, x, y, &d, btn == GDK_BUTTON_PRIMARY);
    /* a divider (a split view) takes the press from whatever lies on its grab margin: a native widget with a window of
       its own too (the scroll bar of the pane, which is at the edge of it), so no view has to be in front of it */
    BOOL onDivider = hit && [hit isKindOfClass:[NSSplitView class]];
    GtkWidget *e = _cr_router_event_widget();
    if (!onDivider && !_cr_router_view_in_front(e, d)) {
        /* a native control: a secondary click is for its view all the same */
        hit = btn == GDK_BUTTON_SECONDARY ? _cr_router_secondary_view(e) : nil;
        if (!hit && _cr_router_open_modern_menu(e, btn, point)) {
            gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
            return;
        }
    }
    if (!hit) return;

    /* a primary click on a view (not on a native widget, which takes the focus by itself) makes it the first responder
       and puts the keyboard focus there; a secondary click which opens a context menu leaves the focus where it is, as
       GTK 4 and AppKit do */
    NSView *focusView = onDivider ? nil : _cr_router_view_chain(d, NO).firstObject;
    if (win && btn == GDK_BUTTON_PRIMARY && focusView && _cr_view_widget_is_view([focusView _gtkWidget]) && win.firstResponder != focusView &&
        _CRViewTakesFocusByClick(focusView, n_press, flags, point)) {
        [win makeFirstResponder:focusView];
    }

    r->pressView = hit;
    r->pressButton = btn;
    r->pressActive = YES;
    r->dragX = x;
    r->dragY = y;
    BOOL taken = _CRViewMouseDown(hit, btn, n_press, flags, point);
    if (taken) gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
}

/* The end of a press: the release goes to the view which got the press, wherever the pointer is now */
static void _cr_router_finish_press(_CRInputRouter *r, guint btn, int nPress, double x, double y) {
    if (!r->pressActive || r->pressButton != btn) return;
    NSView *view = r->pressView;
    r->pressActive = NO;
    r->pressView = nil;
    if (view) _CRViewMouseUp(view, btn, nPress, _cr_router_flags(), _cr_router_window_point(r, x, y));
}

static void _cr_router_released_cb(GtkGestureMultiPress *gesture, gint n_press, gdouble x, gdouble y, gpointer data) {
    _CRInputRouter *r = _cr_router_of(data);
    if (!r) return;
    _cr_router_point_in_toplevel(r, GTK_EVENT_CONTROLLER(gesture), &x, &y, NO);
    _cr_router_finish_press(r, gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture)), n_press, x, y);
}

/* The multi press gesture gives up on a press that turns into a drag and then reports no release; the drag gesture
   always ends with the button */
static void _cr_router_drag_end_cb(GtkGestureDrag *gesture, gdouble ox, gdouble oy, gpointer data) {
    _CRInputRouter *r = _cr_router_of(data);
    if (!r || !r->pressActive) return;
    double sx = 0, sy = 0;
    gtk_gesture_drag_get_start_point(gesture, &sx, &sy);
    double ex = sx + ox, ey = sy + oy;
    _cr_router_point_in_toplevel(r, GTK_EVENT_CONTROLLER(gesture), &ex, &ey, NO);
    /* GTK 3 gestures know the buttons 1 to 5 only: they end at the first motion of a side button (8, 9), which has
       no state bit: those are released by the button-release-event of the toplevel (below) */
    if (r->pressButton >= 8) return;
    _cr_router_finish_press(r, gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture)), 1, ex, ey);
}

/* The release of a side button (8, 9): see _cr_router_drag_end_cb. The event is the toplevel's own signal, which GTK
   sends to the widgets from the one the event window belongs to upwards. */
static gboolean _cr_router_button_release_event_cb(GtkWidget *widget, GdkEventButton *event, gpointer data) {
    (void)widget;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r || !r->pressActive || event->button < 8 || r->pressButton != event->button) return FALSE;
    GdkWindow *gw = gtk_widget_get_window(r->toplevel);
    int ox = 0, oy = 0;
    if (gw) gdk_window_get_origin(gw, &ox, &oy);
    _cr_router_finish_press(r, event->button, 1, event->x_root - ox, event->y_root - oy);
    return FALSE;
}

/* --- Motion --- */

/* The pointer is at a point of the toplevel, with no button down. moved: the views hear of the motion too, not only of
   what they are entered and left by. */
static void _cr_router_pointer_over(_CRInputRouter *r, double x, double y, BOOL moved) {
    NSPoint point = _cr_router_window_point(r, x, y);
    NSUInteger cursorSerial = _CRCursorSetSerial;
    GtkWidget *d = NULL;
    NSView *hit = _cr_router_pointer_hit(r, x, y, &d, YES);
    if (!hit) _CRWindowPointerLeft(r->window);
    else if (moved) _CRViewMouseMoved(hit, point);
    else _CRViewMouseEntered(hit, point);
    /* the views may have changed the cursor they ask for, in mouseMoved: */
    const char *name = NULL;
    if (cursorSerial != _CRCursorSetSerial) {
        name = _CRCursorSetName();
    } else {
        name = d ? _cr_gtk_requested_cursor_name(d) : NULL;
        if (!name && hit) name = [[r->window _cursorRectCursorAtPoint:point] _cursorName];
    }
    _cr_router_set_cursor(r, _CRCursorVisibleName(name));
}

/* GDK gives no motion for the one which takes the pointer into another of its windows (a scrolled area, a native control,
   and back), only that it left the one and came into the other. If the pointer rests after that, in a view far away from
   the one it was over, this is all there is to hear of it: it counts like a motion. (Between two such windows beside
   each other the toplevel hears of neither.) */
static void _cr_router_crossed(_CRInputRouter *r) {
    GdkEvent *ev = gtk_get_current_event();
    GdkWindow *gw = gtk_widget_get_window(r->toplevel);
    if (ev && gw && (ev->type == GDK_ENTER_NOTIFY || ev->type == GDK_LEAVE_NOTIFY) &&
        ev->crossing.mode == GDK_CROSSING_NORMAL && !r->pressActive) {
        int ox = 0, oy = 0;
        gdk_window_get_origin(gw, &ox, &oy);
        r->lastX = ev->crossing.x_root - ox;
        r->lastY = ev->crossing.y_root - oy;
        g_cursorRouter = r;
        _cr_router_pointer_over(r, r->lastX, r->lastY, NO);
    }
    if (ev) gdk_event_free(ev);
}

static void _cr_router_motion_cb(GtkEventControllerMotion *ctrl, gdouble x, gdouble y, gpointer data) {
    (void)ctrl;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r) return;
    if (!_cr_router_point_in_toplevel(r, GTK_EVENT_CONTROLLER(ctrl), &x, &y, !r->pressActive)) return;
    r->lastX = x;
    r->lastY = y;
    g_cursorRouter = r;
    _CRCursorMouseMoved();
    GdkModifierType state = 0;
    gtk_get_current_event_state(&state);
    NSPoint point = _cr_router_window_point(r, x, y);

    if (r->pressActive) {
        /* GDK 3 has a state bit for the buttons 1 to 5 only: the side buttons (8, 9) are taken as held until released */
        guint mask = r->pressButton == 1 ? GDK_BUTTON1_MASK : r->pressButton == 2 ? GDK_BUTTON2_MASK :
                     r->pressButton == 3 ? GDK_BUTTON3_MASK : 0;
        if (mask && !(state & mask)) {
            /* the button went up without a release reaching us (a grab elsewhere): end the press here */
            _cr_router_finish_press(r, r->pressButton, 1, x, y);
        } else {
            if (r->pressView) {
                NSView *view = r->pressView;
                double dx = x - r->dragX, dy = y - r->dragY;
                r->dragX = x;
                r->dragY = y;
                _CRViewMouseDraggedButton(view, r->pressButton, _CRModifierFlagsFromGdk(state), point, dx, dy);
            }
            return;
        }
    }

    _cr_router_pointer_over(r, x, y, YES);
}

static void _cr_router_enter_cb(GtkEventControllerMotion *ctrl, gdouble x, gdouble y, gpointer data) {
    (void)ctrl; (void)x; (void)y;
    _CRInputRouter *r = _cr_router_of(data);
    if (r) _cr_router_crossed(r);
}

static void _cr_router_leave_cb(GtkEventControllerMotion *ctrl, gpointer data) {
    (void)ctrl;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r) return;
    /* leaving into a native child with a window of its own is no leaving of the toplevel */
    GdkEvent *ev = gtk_get_current_event();
    BOOL inferior = ev && (ev->type == GDK_LEAVE_NOTIFY) && ev->crossing.detail == GDK_NOTIFY_INFERIOR;
    BOOL tip = _cr_expansion_tip_made_leave(r->toplevel, ev);
    if (ev) gdk_event_free(ev);
    if (tip) return;
    if (inferior) _cr_router_crossed(r);
    if (inferior || r->pressActive) return;
    _CRWindowPointerLeft(r->window);
    _cr_router_set_cursor(r, NULL);
    if (g_cursorRouter == r) g_cursorRouter = nil;
}

/* --- Scroll --- */

static void _cr_router_scroll_cb(GtkEventControllerScroll *ctrl, gdouble dx, gdouble dy, gpointer data) {
    (void)ctrl;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r || r->replayingScroll) return;
    GdkWindow *gw = gtk_widget_get_window(r->toplevel);
    if (!gw) return;
    /* the scroll controller does not say where: the root coordinates of the event, in the toplevel's window */
    int ix = 0, iy = 0;
    GdkEvent *ev = gtk_get_current_event();
    double rx, ry;
    if (ev && gdk_event_get_root_coords(ev, &rx, &ry)) {
        int ox = 0, oy = 0;
        gdk_window_get_origin(gw, &ox, &oy);
        ix = (int)(rx - ox);
        iy = (int)(ry - oy);
    } else {
        GdkSeat *seat = gdk_display_get_default_seat(gdk_window_get_display(gw));
        gdk_window_get_device_position(gw, gdk_seat_get_pointer(seat), &ix, &iy, NULL);
    }
    GtkWidget *cw = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(ctrl));
    if (cw != r->toplevel) { /* a popover's scroll: only what is over the popover */
        int px, py;
        if (!gtk_widget_translate_coordinates(r->toplevel, cw, ix, iy, &px, &py) || px < 0 || py < 0 ||
            px >= gtk_widget_get_allocated_width(cw) || py >= gtk_widget_get_allocated_height(cw)) {
            if (ev) gdk_event_free(ev);
            return;
        }
    }
    GtkWidget *d = NULL;
    NSView *hit = _cr_router_hit(r, ix, iy, &d);
    BOOL taken = hit && _cr_router_view_in_front(_cr_router_event_widget(), d) && _CRViewScroll(hit, dx, dy);
    if (!taken && ev) {
        /* the scroll controller used the event up (it has no way to let it go on): give it to the widgets again, the
           way GTK would have, so a scrolled window, a scale or a native control under the pointer scrolls */
        GtkWidget *target = gtk_get_event_widget(ev);
        if (target) {
            r->replayingScroll = YES;
            gtk_propagate_event(target, ev);
            r->replayingScroll = NO;
        }
    }
    if (ev) gdk_event_free(ev);
}

/* --- Keys --- */

/* The view which has the keyboard focus, if the focus is on a view widget itself */
static NSView *_cr_router_focus_view(GtkWidget *toplevel) {
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(toplevel));
    return focus ? _cr_router_view_of_widget(focus) : nil;
}

/* The nearest view around a native widget which has the focus */
static NSView *_cr_router_focus_ancestor_view(GtkWidget *toplevel) {
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(toplevel));
    for (GtkWidget *w = focus; w; w = gtk_widget_get_parent(w)) {
        NSView *v = _cr_router_view_of_widget(w);
        if (v) return v;
    }
    return nil;
}

/* Capture: the window's own keys, then a focused view. A focused native widget has the key first (bubble phase). */
static gboolean _cr_router_key_pressed_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                          GdkModifierType state, gpointer data) {
    (void)ctrl;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r || !r->window) return FALSE;
    CRKey key = _CRKeyFromGdk(keyval);
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (_CRKeyModifierFlag(key)) {
        /* a modifier key alone: -flagsChanged: for the first responder; GTK has the key as well */
        _CRWindowFlagsChanged(r->window, key, keycode, flags, YES);
        return FALSE;
    }
    _CRGtkKeyWentDown(keycode);
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(r->toplevel));
    if (_CRWindowKeyPressed(r->window, focus, key, keycode, flags)) return TRUE;
    /* (the window may have given it to keyDown: already, looking for someone who cancels on Escape) */
    if (_CRWindowKeyReachedView()) return FALSE;
    NSView *view = _cr_router_focus_view(r->toplevel);
    if (view) return _CRViewKeyDown(view, key, keycode, flags) ? TRUE : FALSE;
    return FALSE;
}

static gboolean _cr_router_key_pressed_bubble_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                                 GdkModifierType state, gpointer data) {
    (void)ctrl;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r || _cr_router_focus_view(r->toplevel)) return FALSE; /* a focused view had its chance already */
    if (_CRWindowKeyReachedView()) return FALSE;
    NSView *view = _cr_router_focus_ancestor_view(r->toplevel);
    if (view) {
        return _CRViewKeyDown(view, _CRKeyFromGdk(keyval), keycode, _CRModifierFlagsFromGdk(state)) ? TRUE : FALSE;
    }
    return FALSE;
}

static void _cr_router_key_released_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                       GdkModifierType state, gpointer data) {
    (void)ctrl;
    _CRInputRouter *r = _cr_router_of(data);
    if (!r) return;
    CRKey key = _CRKeyFromGdk(keyval);
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(r->window, key, keycode, flags, NO);
        return;
    }
    _CRGtkKeyWentUp(keycode);
    NSView *view = _cr_router_focus_view(r->toplevel);
    if (!view) view = _cr_router_focus_ancestor_view(r->toplevel);
    if (view) _CRViewKeyUp(view, key, keycode, flags);
}

/* --- Installation --- */

/* The controllers of the router on a widget which gets the events itself: the toplevel, or a popover */
static void _cr_router_add_controllers(GtkWidget *w, void *objc_window, GtkPropagationPhase phase) {
    gtk_widget_add_events(w, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK | GDK_POINTER_MOTION_MASK |
                             GDK_BUTTON_MOTION_MASK | GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK |
                             GDK_SCROLL_MASK | GDK_SMOOTH_SCROLL_MASK | GDK_KEY_PRESS_MASK |
                             GDK_KEY_RELEASE_MASK);

    GtkGesture *click = _cr_gtk_add_click(w, 0, phase);
    g_signal_connect(click, "pressed", G_CALLBACK(_cr_router_pressed_cb), objc_window);
    g_signal_connect(click, "released", G_CALLBACK(_cr_router_released_cb), objc_window);

    GtkGesture *drag = gtk_gesture_drag_new(w);
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(drag), 0);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(drag), phase);
    _cr_gtk_keep_controller(w, drag);
    g_signal_connect(drag, "drag-end", G_CALLBACK(_cr_router_drag_end_cb), objc_window);
    g_signal_connect(w, "button-release-event", G_CALLBACK(_cr_router_button_release_event_cb), objc_window);

    GtkEventController *motion = gtk_event_controller_motion_new(w);
    gtk_event_controller_set_propagation_phase(motion, phase);
    _cr_gtk_keep_controller(w, motion);
    g_signal_connect(motion, "motion", G_CALLBACK(_cr_router_motion_cb), objc_window);
    g_signal_connect(motion, "enter", G_CALLBACK(_cr_router_enter_cb), objc_window);
    g_signal_connect(motion, "leave", G_CALLBACK(_cr_router_leave_cb), objc_window);

    GtkEventController *scroll = _cr_gtk_add_scroll(w, (GtkEventControllerScrollFlags)(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES), phase);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_router_scroll_cb), objc_window);

    GtkEventController *keys = _cr_gtk_add_key(w, phase);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_router_key_pressed_cb), objc_window);
    g_signal_connect(keys, "key-released", G_CALLBACK(_cr_router_key_released_cb), objc_window);

    GtkEventController *keysAfter = _cr_gtk_add_key(w, GTK_PHASE_BUBBLE);
    g_signal_connect(keysAfter, "key-pressed", G_CALLBACK(_cr_router_key_pressed_bubble_cb), objc_window);
}

void _cr_input_install_window(GtkWidget *toplevel, void *objc_window) {
    if (!toplevel || g_object_get_data(G_OBJECT(toplevel), "cr-input-router")) return;
    _CRInputRouter *r = [[_CRInputRouter alloc] init];
    r->window = (__bridge NSWindow *)objc_window;
    r->toplevel = toplevel;
    g_object_set_data_full(G_OBJECT(toplevel), "cr-input-router", (void *)CFBridgingRetain(r), _cr_router_release_cb);
    _cr_router_add_controllers(toplevel, objc_window, GTK_PHASE_CAPTURE);

    _cr_dnd_install_window(toplevel, objc_window);
}

/* A GTK 3 popover has a GdkWindow of its own, and a modal one is given every event of the application (it holds a
   grab), so the router of the toplevel does not see the events for the views in it: it gets its own controllers. They
   work in the popover's coordinates, which _cr_router_point_in_toplevel turns into the toplevel's. */
void _cr_input_install_popover(GtkWidget *popover, NSWindow *window) {
    if (!popover || !window || !_cr_router_for([window _gtkWindowWidget])) return;
    _cr_router_add_controllers(popover, (__bridge void *)window, GTK_PHASE_CAPTURE);
}
