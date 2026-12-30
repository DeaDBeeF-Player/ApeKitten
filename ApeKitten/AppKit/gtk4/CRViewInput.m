/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Input to views, GTK 4: per-view controllers and their callbacks, which translate the GTK events and call the shared
 * dispatch functions (_CREvents.h). The GTK 3 input router of the toplevel (gtk3/CRInput.m; a windowless GTK 3 widget
 * gets no events, so there is one router per window instead) does the same.
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../_CRContainers.h"
#import "../_CRTables.h"

/* The modifier keys held for the event a gesture is handling */
NSEventModifierFlags _cr_gesture_modifiers(GtkGesture *gesture) {
    return _CRModifierFlagsFromGdk(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(gesture)));
}

/* A GTK controller in the bubble phase fires on the hit view and then on every ancestor view for the
   same GdkEvent. AppKit delivers an event only to the hit view, which forwards unhandled events up
   the responder chain. Holding a ref on the last few handled GdkEvents keeps their pointers unique
   even across nested tracking loops, so ancestors ignore the bubbled duplicate. */
typedef struct {
    GdkEvent *events[4];
    unsigned next;
} _CREventRing;

static BOOL _cr_event_already_handled(GtkEventController *ctrl, _CREventRing *ring) {
    GdkEvent *ev = gtk_event_controller_get_current_event(ctrl);
    if (!ev) return NO;
    for (unsigned i = 0; i < 4; i++) {
        if (ring->events[i] == ev) return YES;
    }
    if (ring->events[ring->next]) gdk_event_unref(ring->events[ring->next]);
    ring->events[ring->next] = gdk_event_ref(ev);
    ring->next = (ring->next + 1) & 3;
    return NO;
}

static _CREventRing g_pressedEvents, g_releasedEvents;

/* The entry of a table cell has no controllers of its views (it is a native widget), so a press on it comes to the view
   around it. When the table lets the field at (x, y) of the widget have the click (its row is selected already, or it is
   being edited) the press, its drag and its release are the field's, which starts the edit; else nil. */
static NSTextField *_cr_cell_field_for_press(GtkWidget *widget, double x, double y) {
    for (GtkWidget *w = gtk_widget_pick(widget, x, y, GTK_PICK_DEFAULT); w && w != widget; w = gtk_widget_get_parent(w)) {
        NSView *view = (__bridge NSView *)g_object_get_data(G_OBJECT(w), "cr-nsview");
        if (!view) continue; /* a part of a native widget */
        if (![view isKindOfClass:[NSTextField class]]) return nil;
        NSTextField *field = (NSTextField *)view;
        return field.editable && field.enabled && [[field _cellTable] _fieldTakesClick:field] ? field : nil;
    }
    return nil;
}

static __weak NSTextField *g_pressedCellField; /* the field which has the primary press, until the next one */

static void _cr_view_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_pressedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    if (btn == 0) btn = GDK_BUTTON_PRIMARY; /* the signal emitted without an event (the tests): the primary button */
    if (btn == GDK_BUTTON_PRIMARY) {
        NSTextField *field = _cr_cell_field_for_press(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture)), x, y);
        g_pressedCellField = field;
        if (field) {
            _CRViewMouseDown(field, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                             [view _windowPointFromGtkX:x y:y]);
            return;
        }
    }
    /* a primary click on a view which accepts the first responder makes it the first responder (the view which is hit
       only: AppKit does not look at its superviews); a click on any other view leaves the focus where it is */
    if (btn == GDK_BUTTON_PRIMARY && view.window && view.window.firstResponder != view && _CRViewTakesFocusByClick(view, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                                   [view _windowPointFromGtkX:x y:y])) {
        [view.window makeFirstResponder:view];
    }
    _CRViewMouseDown(view, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                     [view _windowPointFromGtkX:x y:y]);
}

/* A point of the gesture's widget, which belongs to the view, in the window of the view */
static BOOL _cr_forwarded_point(GtkGestureClick *gesture, NSView *view, double x, double y, NSPoint *point) {
    GtkWidget *source = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (!view->_peer || !gtk_widget_compute_point(source, view->_peer, &in, &out)) return NO;
    *point = [view _windowPointFromGtkX:out.x y:out.y];
    return YES;
}

static __weak NSView *g_forwardedSecondaryPress; /* the view which got the press, until it gets the release */

static void _cr_forwarded_secondary_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y,
                                               gpointer user_data) {
    /* a view below the pointer with its own controller has handled it already */
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_pressedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    NSPoint point;
    if (!_cr_forwarded_point(gesture, view, x, y, &point)) return;
    NSEventModifierFlags flags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    g_forwardedSecondaryPress = nil; /* (a release while the view's menu is open is the menu's) */
    _CRViewForwardedSecondaryDown(view, n_press, flags, point);
    g_forwardedSecondaryPress = view;
}

static void _cr_forwarded_secondary_released_cb(GtkGestureClick *gesture, int n_press, double x, double y,
                                                gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    NSPoint point;
    if (g_forwardedSecondaryPress != view) return;
    g_forwardedSecondaryPress = nil;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_releasedEvents)) return;
    if (!_cr_forwarded_point(gesture, view, x, y, &point)) return;
    _CRViewMouseUp(view, GDK_BUTTON_SECONDARY, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)), point);
}

void _CRViewForwardSecondaryClicks(NSView *view, GtkWidget *widget) {
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), GDK_BUTTON_SECONDARY);
    g_signal_connect(click, "pressed", G_CALLBACK(_cr_forwarded_secondary_pressed_cb), (__bridge void *)view);
    g_signal_connect(click, "released", G_CALLBACK(_cr_forwarded_secondary_released_cb), (__bridge void *)view);
    gtk_widget_add_controller(widget, GTK_EVENT_CONTROLLER(click));
}

/* A native control: in the capture phase, before the widget's own gestures (a GtkScale moves on a secondary click, a
   text shows its menu). A click the view has no answer to is left to the widget, and then to the views around it; but a
   GtkScale would keep it, so the view of a slider gets it all the same and hands it on to its superview. */
static void _cr_control_secondary_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y,
                                             gpointer user_data) {
    GtkWidget *widget = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
    if (!GTK_IS_SCALE(widget) && !_CRViewAnswersSecondaryClick((__bridge NSView *)user_data)) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_DENIED);
        return;
    }
    _cr_forwarded_secondary_pressed_cb(gesture, n_press, x, y, user_data);
}

void _cr_control_install_menu_click(GtkWidget *widget, void *view) {
    GtkGesture *click = _cr_gtk_add_click(widget, GDK_BUTTON_SECONDARY, GTK_PHASE_CAPTURE);
    g_signal_connect(click, "pressed", G_CALLBACK(_cr_control_secondary_pressed_cb), view);
    g_signal_connect(click, "released", G_CALLBACK(_cr_forwarded_secondary_released_cb), view);
}

static void _cr_view_released_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_releasedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    if (btn == 0) btn = GDK_BUTTON_PRIMARY;
    NSView *field = btn == GDK_BUTTON_PRIMARY ? g_pressedCellField : nil;
    _CRViewMouseUp(field ?: view, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                   [view _windowPointFromGtkX:x y:y]);
}

static void _cr_view_drag_begin_cb(GtkGestureDrag *gesture, double start_x, double start_y, gpointer user_data) {
    static _CREventRing g_dragBeginEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_dragBeginEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    view->_dragStartX = start_x;
    view->_dragStartY = start_y;
    view->_lastDragOffsetX = 0.0;
    view->_lastDragOffsetY = 0.0;
}

static void _cr_view_drag_update_cb(GtkGestureDrag *gesture, double offset_x, double offset_y, gpointer user_data) {
    static _CREventRing g_dragUpdateEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_dragUpdateEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    double curX = view->_dragStartX + offset_x;
    double curY = view->_dragStartY + offset_y;
    double dx = offset_x - view->_lastDragOffsetX;
    double dy = offset_y - view->_lastDragOffsetY;
    view->_lastDragOffsetX = offset_x;
    view->_lastDragOffsetY = offset_y;
    NSView *field = g_pressedCellField;
    _CRViewMouseDragged(field ?: view, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                        [view _windowPointFromGtkX:curX y:curY], dx, dy);
}

/* The click gesture can give up on a press that turns into a drag, and then never reports the release.
   A tracking loop still needs its mouse up, so the drag gesture's end provides it. */
static void _cr_view_drag_end_cb(GtkGestureDrag *gesture, double offset_x, double offset_y, gpointer user_data) {
    static _CREventRing g_dragEndEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_dragEndEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    /* the drag gesture is the left button's: it is up */
    _CRViewPrimaryDragEnded(view, [view _windowPointFromGtkX:view->_dragStartX + offset_x y:view->_dragStartY + offset_y]);
}

/* The pointer shape (GTK 4): the widget which the pointer is over, and the widget which has the shape of the views (a
   cursor rect, or -[NSCursor set]) on top of what it asked for itself. Both are weak references. */
static GtkWidget *g_cursorPointerWidget;
static GtkWidget *g_cursorOverrideWidget;

static void _cr_cursor_widget_assign(GtkWidget **slot, GtkWidget *w) {
    if (*slot == w) return;
    if (*slot) g_object_remove_weak_pointer(G_OBJECT(*slot), (gpointer *)slot);
    *slot = w;
    if (w) g_object_add_weak_pointer(G_OBJECT(w), (gpointer *)slot);
}

/* The shape of the views for the widget the pointer is over (NULL: what the widget has of itself) */
static void _cr_cursor_override(GtkWidget *w, const char *name) {
    if (g_cursorOverrideWidget && g_cursorOverrideWidget != w) {
        _cr_gtk_set_cursor_override(g_cursorOverrideWidget, NULL);
    }
    _cr_gtk_set_cursor_override(w, name);
    _cr_cursor_widget_assign(&g_cursorOverrideWidget, name ? w : NULL);
}

void _crb_cursor_apply(const char *name) {
    if (g_cursorPointerWidget) _cr_cursor_override(g_cursorPointerWidget, name);
}

static void _cr_view_motion_cb(GtkEventControllerMotion *ctrl, double x, double y, gpointer user_data) {
    static _CREventRing g_motionEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_motionEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    NSPoint point = [view _windowPointFromGtkX:x y:y];
    GtkEventController *base = GTK_EVENT_CONTROLLER(ctrl);
    unsigned otherButton = 0;
    NSView *otherView = _CRViewOtherPress(&otherButton);
    if (otherView && otherButton && otherButton <= 3 && gtk_event_controller_get_current_event(base) &&
        !(gtk_event_controller_get_current_event_state(base) & (GDK_BUTTON2_MASK | GDK_BUTTON3_MASK))) {
        _CRViewClearOtherPress(); /* the release did not reach us */
        otherView = nil;
    }
    if (otherView && otherButton) {
        /* the right or another button is held: the pointer drags (the click gesture of the view is the only one for
           these buttons, there is no drag gesture) and the view which got the press gets the drag */
        GdkModifierType state = gtk_event_controller_get_current_event_state(base);
        _CRViewOtherPressDragged(_CRModifierFlagsFromGdk(state), point);
        return;
    }
    GtkWidget *widget = view->_peer;
    if (widget) _cr_cursor_widget_assign(&g_cursorPointerWidget, widget);
    _CRCursorMouseMoved();
    NSUInteger cursorSerial = _CRCursorSetSerial;
    _CRViewMouseMoved(view, point);
    if (!widget) return;
    /* what a view set while it handled the motion, else what the widget asked for (GTK has it), else a cursor rect */
    const char *name = NULL;
    if (cursorSerial != _CRCursorSetSerial) {
        name = _CRCursorSetName();
    } else if (!_cr_gtk_requested_cursor_name(widget)) {
        name = [[view.window _cursorRectCursorAtPoint:point] _cursorName];
    }
    _cr_cursor_override(widget, _CRCursorVisibleName(name));
}

static void _cr_view_enter_cb(GtkEventControllerMotion *ctrl, double x, double y, gpointer user_data) {
    (void)ctrl;
    NSView *view = (__bridge NSView *)user_data;
    /* GTK reports top-edge entry at y = 0, which flips to y = height (just outside NSPointInRect) */
    double h = view->_peer ? (double)gtk_widget_get_height(view->_peer) : 0.0;
    double cy = (y <= 0.0 && h > 1.0) ? 0.5 : y;
    _CRViewMouseEntered(view, [view _windowPointFromGtkX:x y:cy]);
}

static void _cr_view_leave_cb(GtkEventControllerMotion *ctrl, gpointer user_data) {
    (void)ctrl;
    NSView *view = (__bridge NSView *)user_data;
    GtkWidget *widget = view->_peer;
    if (widget && widget == g_cursorOverrideWidget) _cr_cursor_override(widget, NULL);
    if (widget && widget == g_cursorPointerWidget) _cr_cursor_widget_assign(&g_cursorPointerWidget, NULL);
    _CRViewMouseExited(view);
}

static gboolean _cr_view_scroll_cb(GtkEventControllerScroll *ctrl, double dx, double dy, gpointer user_data) {
    static _CREventRing g_scrollEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_scrollEvents)) return FALSE;
    _CRViewScroll((__bridge NSView *)user_data, dx, dy);
    return FALSE;
}

static gboolean _cr_view_key_pressed_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                        GdkModifierType state, gpointer user_data) {
    static _CREventRing g_keyPressedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_keyPressedEvents)) return FALSE;
    /* the window has given the key to keyDown: already, looking for someone who cancels on Escape */
    if (_CRWindowTakeKeyReachedView()) return FALSE;
    return _CRViewKeyDown((__bridge NSView *)user_data, _CRKeyFromGdk(keyval), keycode,
                          _CRModifierFlagsFromGdk(state)) ? TRUE : FALSE;
}

static void _cr_view_key_released_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                     GdkModifierType state, gpointer user_data) {
    static _CREventRing g_keyReleasedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_keyReleasedEvents)) return;
    _CRViewKeyUp((__bridge NSView *)user_data, _CRKeyFromGdk(keyval), keycode, _CRModifierFlagsFromGdk(state));
}

/* --- The dividers of a split view ---
   A press on the grab margin of a divider lies on a pane, which has controllers (and native widgets, a scroll bar) of its
   own and would have it. So the split view has a drag gesture in the capture phase: it looks at the press first, takes it
   (claims the sequence, which keeps the panes out) when it is on a divider, and gives the drag to the split view, which
   does not move with the divider as a pane does (the offsets of a gesture are in the coordinates of its widget). */

static void _cr_split_drag_begin_cb(GtkGestureDrag *gesture, double x, double y, gpointer user_data) {
    NSView *split = (__bridge NSView *)user_data;
    NSPoint point = [split _windowPointFromGtkX:x y:y];
    if (![(NSSplitView *)split _dividerGrabsPoint:[split convertPoint:point fromView:nil]]) {
        g_object_set_data(G_OBJECT(gesture), "cr-grabbing", GINT_TO_POINTER(0));
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_DENIED);
        return;
    }
    g_object_set_data(G_OBJECT(gesture), "cr-grabbing", GINT_TO_POINTER(1));
    gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    split->_dragStartX = x;
    split->_dragStartY = y;
    split->_lastDragOffsetX = 0.0;
    split->_lastDragOffsetY = 0.0;
    _CRViewMouseDown(split, CRButtonPrimary, 1, _cr_gesture_modifiers(GTK_GESTURE(gesture)), point);
}

static void _cr_split_drag_update_cb(GtkGestureDrag *gesture, double offset_x, double offset_y, gpointer user_data) {
    if (!GPOINTER_TO_INT(g_object_get_data(G_OBJECT(gesture), "cr-grabbing"))) return;
    NSView *split = (__bridge NSView *)user_data;
    double dx = offset_x - split->_lastDragOffsetX, dy = offset_y - split->_lastDragOffsetY;
    split->_lastDragOffsetX = offset_x;
    split->_lastDragOffsetY = offset_y;
    _CRViewMouseDragged(split, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                        [split _windowPointFromGtkX:split->_dragStartX + offset_x y:split->_dragStartY + offset_y], dx, dy);
}

static void _cr_split_drag_end_cb(GtkGestureDrag *gesture, double offset_x, double offset_y, gpointer user_data) {
    if (!GPOINTER_TO_INT(g_object_get_data(G_OBJECT(gesture), "cr-grabbing"))) return;
    g_object_set_data(G_OBJECT(gesture), "cr-grabbing", GINT_TO_POINTER(0));
    NSView *split = (__bridge NSView *)user_data;
    _CRViewMouseUp(split, CRButtonPrimary, 1, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                   [split _windowPointFromGtkX:split->_dragStartX + offset_x y:split->_dragStartY + offset_y]);
}

void _crb_split_view_grab_dividers(CRViewPeer peer, void *splitView) {
    GtkGesture *drag = gtk_gesture_drag_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(drag), GDK_BUTTON_PRIMARY);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(drag), GTK_PHASE_CAPTURE);
    g_signal_connect(drag, "drag-begin", G_CALLBACK(_cr_split_drag_begin_cb), splitView);
    g_signal_connect(drag, "drag-update", G_CALLBACK(_cr_split_drag_update_cb), splitView);
    g_signal_connect(drag, "drag-end", G_CALLBACK(_cr_split_drag_end_cb), splitView);
    gtk_widget_add_controller((GtkWidget *)peer, GTK_EVENT_CONTROLLER(drag));
}

void _cr_view_install_input(GtkWidget *area, void *view) {
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), 0);
    g_signal_connect(click, "pressed", G_CALLBACK(_cr_view_pressed_cb), view);
    g_signal_connect(click, "released", G_CALLBACK(_cr_view_released_cb), view);
    gtk_widget_add_controller(area, GTK_EVENT_CONTROLLER(click));

    GtkGesture *drag = gtk_gesture_drag_new();
    g_signal_connect(drag, "drag-begin", G_CALLBACK(_cr_view_drag_begin_cb), view);
    g_signal_connect(drag, "drag-update", G_CALLBACK(_cr_view_drag_update_cb), view);
    g_signal_connect(drag, "drag-end", G_CALLBACK(_cr_view_drag_end_cb), view);
    gtk_widget_add_controller(area, GTK_EVENT_CONTROLLER(drag));

    GtkEventController *motion = gtk_event_controller_motion_new();
    g_signal_connect(motion, "motion", G_CALLBACK(_cr_view_motion_cb), view);
    g_signal_connect(motion, "enter", G_CALLBACK(_cr_view_enter_cb), view);
    g_signal_connect(motion, "leave", G_CALLBACK(_cr_view_leave_cb), view);
    gtk_widget_add_controller(area, motion);

    GtkEventController *scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_view_scroll_cb), view);
    gtk_widget_add_controller(area, scroll);

    GtkEventController *key = gtk_event_controller_key_new();
    g_signal_connect(key, "key-pressed", G_CALLBACK(_cr_view_key_pressed_cb), view);
    g_signal_connect(key, "key-released", G_CALLBACK(_cr_view_key_released_cb), view);
    gtk_widget_add_controller(area, key);
}
