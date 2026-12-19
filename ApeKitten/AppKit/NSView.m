/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <math.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The window a widget is in, found through its GTK root (defined with the window registry below) */
extern NSWindow *_cr_window_for_widget(GtkWidget *widget);

/* A named plain view, used as a window's default content view */
@interface _CRAutoLayoutContainerView : NSView
@end

/* --- NSView (a layout widget by default: _CRAutoLayoutGtkWidget, whose type is in gtk3/ or gtk4/CRViewWidget.m) --- */

static BOOL _cr_widget_is_view_container(GtkWidget *w) {
    return _cr_view_widget_is_view(w) ? YES : NO;
}

/* A cursor rect of a view */
@interface _CRCursorRect : NSObject {
@public
    NSRect rect;
    NSCursor *cursor;
}
@end
@implementation _CRCursorRect
@end

/* A view (a pane of a window, the content view) is going out of its window. As in AppKit, when the first responder is
   in it (or is it) the window becomes the first responder. The GTK focus must not stay on a widget which is no longer
   in the window either: GTK 4 then delivers no key to the window at all (Escape in Preferences after a pane was
   switched away from its focused list). */
static void _CRDropFocusInView(NSWindow *window, NSView *view) {
    if (!window || !view) return;
    NSResponder *fr = window.firstResponder;
    for (NSResponder *r = fr; [r isKindOfClass:[NSView class]]; r = [(NSView *)r superview]) {
        if (r == view) { [window makeFirstResponder:nil]; break; }
    }
    GtkWidget *widget = [view _gtkWidget];
    GtkWidget *root = widget ? _cr_gtk_toplevel(widget) : NULL;
    GtkWidget *focus = root && GTK_IS_WINDOW(root) ? _cr_gtk_focus(root) : NULL;
    if (focus && (focus == widget || gtk_widget_is_ancestor(focus, widget))) {
        gtk_window_set_focus(GTK_WINDOW(root), NULL);
    }
}

@implementation NSView

- (instancetype)init {
    return [self initWithFrame:NSZeroRect];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    (void)coder;
    return [self initWithFrame:NSZeroRect];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
        _frame = frameRect;
        _designFrame = frameRect;
        _requestedWidth = -1;
        _requestedHeight = -1;
        _huggingH = NSLayoutPriorityDefaultLow;
        _huggingV = NSLayoutPriorityDefaultLow;
        _compressionResistanceH = NSLayoutPriorityDefaultHigh;
        _compressionResistanceV = NSLayoutPriorityDefaultHigh;
        _translatesAutoresizingMaskIntoConstraints = YES;
        _subviews = [NSMutableArray array];

        _gtkWidget = [self _createGtkWidget];
        if (_gtkWidget) {
            g_object_ref_sink(_gtkWidget);
            _CRViewApplyFocusPolicy(self, _gtkWidget);
            /* The view of a widget, for the input router (unretained; cleared before the widget goes) */
            g_object_set_data(G_OBJECT(_gtkWidget), "cr-nsview", (__bridge void *)self);
            /* Lets the widget tree dump (see docs/DEBUGGING.md) show the owning NSView class */
            gtk_widget_set_name(_gtkWidget, class_getName(object_getClass(self)));
            NSSize intrinsic = [self intrinsicContentSize];
            if (intrinsic.width > 0.0) {
                _requestedWidth = (int)intrinsic.width;
            }
            if (intrinsic.height > 0.0) {
                _requestedHeight = (int)intrinsic.height;
            }
            if (_requestedWidth > 0 || _requestedHeight > 0) {
                gtk_widget_set_size_request(_gtkWidget, _requestedWidth, _requestedHeight);
            }
        }
    }
    return self;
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

- (void)dealloc {
    if (_gtkWidget) {
        if (GTK_IS_DRAWING_AREA(_gtkWidget)) {
            _cr_gtk_drawing_area_clear_draw(_gtkWidget);
        }
        if (_cr_widget_is_view_container(_gtkWidget)) {
            /* The widget can outlive this view (GTK may still hold a reference) */
            ((_CRAutoLayoutGtkWidget *)_gtkWidget)->objc_container = NULL;
        }
        _CRDisconnectWidgetSignals(_gtkWidget, (__bridge void *)self);
        g_object_set_data(G_OBJECT(_gtkWidget), "cr-nsview", NULL);
        g_object_unref(_gtkWidget);
        _gtkWidget = NULL;
    }
}

#if CR_GTK == 4
/* Input to views, GTK 4: per-view controllers and their callbacks, which translate the GTK events and call the shared
   dispatch functions (_CREvents.h). The GTK 3 input router of the toplevel (gtk3/CRInput.m; a windowless GTK 3 widget
   gets no events, so there is one router per window instead) does the same. */

/* The modifier keys held for the event a gesture is handling */
static NSEventModifierFlags _cr_gesture_modifiers(GtkGesture *gesture) {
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

static _CREventRing g_pressedEvents;

static void _cr_view_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_pressedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    if (btn == 0) btn = GDK_BUTTON_PRIMARY; /* the signal emitted without an event (the tests): the primary button */
    /* a primary click on a view which accepts the first responder makes it the first responder (the view which is hit
       only: AppKit does not look at its superviews); a click on any other view leaves the focus where it is */
    if (btn == GDK_BUTTON_PRIMARY && view.window && view.window.firstResponder != view && _CRViewAcceptsFocusByItself(view)) {
        [view.window makeFirstResponder:view];
    }
    _CRViewMouseDown(view, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
                     [view _windowPointFromGtkX:x y:y]);
}

static void _cr_forwarded_secondary_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y,
                                               gpointer user_data) {
    /* a view below the pointer with its own controller has handled it already */
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_pressedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    GtkWidget *source = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (!view->_gtkWidget || !gtk_widget_compute_point(source, view->_gtkWidget, &in, &out)) return;
    NSEventModifierFlags flags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    NSPoint point = [view _windowPointFromGtkX:out.x y:out.y];
    gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    _CRViewForwardedSecondaryDown(view, n_press, flags, point);
}

void _CRViewForwardSecondaryClicks(NSView *view, GtkWidget *widget) {
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), GDK_BUTTON_SECONDARY);
    g_signal_connect(click, "pressed", G_CALLBACK(_cr_forwarded_secondary_pressed_cb), (__bridge void *)view);
    gtk_widget_add_controller(widget, GTK_EVENT_CONTROLLER(click));
}

static void _cr_view_released_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    static _CREventRing g_releasedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_releasedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    if (btn == 0) btn = GDK_BUTTON_PRIMARY;
    _CRViewMouseUp(view, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)),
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
    _CRViewMouseDragged(view, _cr_gesture_modifiers(GTK_GESTURE(gesture)), [view _windowPointFromGtkX:curX y:curY], dx, dy);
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

void _CRCursorApply(const char *name) {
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
    GtkWidget *widget = view->_gtkWidget;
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
    double h = view->_gtkWidget ? (double)gtk_widget_get_height(view->_gtkWidget) : 0.0;
    double cy = (y <= 0.0 && h > 1.0) ? 0.5 : y;
    _CRViewMouseEntered(view, [view _windowPointFromGtkX:x y:cy]);
}

static void _cr_view_leave_cb(GtkEventControllerMotion *ctrl, gpointer user_data) {
    (void)ctrl;
    NSView *view = (__bridge NSView *)user_data;
    GtkWidget *widget = view->_gtkWidget;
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
    return _CRViewKeyDown((__bridge NSView *)user_data, _CRKeyFromGdk(keyval), keycode,
                          _CRModifierFlagsFromGdk(state)) ? TRUE : FALSE;
}

static void _cr_view_key_released_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                     GdkModifierType state, gpointer user_data) {
    static _CREventRing g_keyReleasedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_keyReleasedEvents)) return;
    _CRViewKeyUp((__bridge NSView *)user_data, _CRKeyFromGdk(keyval), keycode, _CRModifierFlagsFromGdk(state));
}
#else
/* GTK 3: a windowless view widget gets no events from GTK; the input router of the toplevel (gtk3/CRInput.m) finds the
   view by hit testing and gives the event to it. A secondary click on a native widget which belongs to a view (the
   rows of a table, an image view's drawing area) is hit tested like any other, so there is nothing to forward. */
void _CRViewForwardSecondaryClicks(NSView *view, GtkWidget *widget) {
    (void)view; (void)widget;
}
#endif

- (GtkWidget *)_createGtkWidget {
    /* A layout widget: it hosts subviews, runs the constraint solver, and draws drawRect: */
    BOOL hasDraw = (class_getMethodImplementation(object_getClass(self), @selector(drawRect:)) !=
                    class_getMethodImplementation([NSView class], @selector(drawRect:)));
    BOOL hasCustomLayout = (class_getMethodImplementation(object_getClass(self), @selector(_layoutSubviewsWidth:height:)) !=
                            class_getMethodImplementation([NSView class], @selector(_layoutSubviewsWidth:height:)));
    GtkWidget *area = _cr_view_widget_new((__bridge void *)self, hasDraw, hasCustomLayout);
    _cr_gtk_set_focusable(area, TRUE);

#if CR_GTK == 4
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), 0);
    g_signal_connect(click, "pressed", G_CALLBACK(_cr_view_pressed_cb), (__bridge void *)self);
    g_signal_connect(click, "released", G_CALLBACK(_cr_view_released_cb), (__bridge void *)self);
    gtk_widget_add_controller(area, GTK_EVENT_CONTROLLER(click));

    GtkGesture *drag = gtk_gesture_drag_new();
    g_signal_connect(drag, "drag-begin", G_CALLBACK(_cr_view_drag_begin_cb), (__bridge void *)self);
    g_signal_connect(drag, "drag-update", G_CALLBACK(_cr_view_drag_update_cb), (__bridge void *)self);
    g_signal_connect(drag, "drag-end", G_CALLBACK(_cr_view_drag_end_cb), (__bridge void *)self);
    gtk_widget_add_controller(area, GTK_EVENT_CONTROLLER(drag));

    GtkEventController *motion = gtk_event_controller_motion_new();
    g_signal_connect(motion, "motion", G_CALLBACK(_cr_view_motion_cb), (__bridge void *)self);
    g_signal_connect(motion, "enter", G_CALLBACK(_cr_view_enter_cb), (__bridge void *)self);
    g_signal_connect(motion, "leave", G_CALLBACK(_cr_view_leave_cb), (__bridge void *)self);
    gtk_widget_add_controller(area, motion);

    GtkEventController *scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_view_scroll_cb), (__bridge void *)self);
    gtk_widget_add_controller(area, scroll);

    GtkEventController *key = gtk_event_controller_key_new();
    g_signal_connect(key, "key-pressed", G_CALLBACK(_cr_view_key_pressed_cb), (__bridge void *)self);
    g_signal_connect(key, "key-released", G_CALLBACK(_cr_view_key_released_cb), (__bridge void *)self);
    gtk_widget_add_controller(area, key);
#else
    /* no controllers: the input router of the toplevel (gtk3/CRInput.m) finds the view by hit testing */
#endif
    return area;
}

- (GtkWidget *)_gtkWidget { return _gtkWidget; }
- (CRViewPeer)_peer { return _gtkWidget; }
/* As in AppKit, the superview of a scroll view's document view is the clip view, and programs rely on it. GTK
   scrolls the widget itself, so internally the document view hangs directly under the scroll view. */
- (NSView *)superview {
    NSView *sv = _superview;
    if ([sv isKindOfClass:[NSScrollView class]] && [(NSScrollView *)sv documentView] == self) {
        return [(NSScrollView *)sv contentView];
    }
    return sv;
}
- (void)_setSuperview:(NSView *)sv { _superview = sv; _cursorRectsValid = NO; }
- (void)_setWindow:(NSWindow *)win { _window = win; _cursorRectsValid = NO; }
- (NSArray<NSView *> *)subviews { return _subviews ? [_subviews copy] : @[]; }

- (NSViewController *)_owningController { return _owningController; }
- (void)_setOwningController:(NSViewController *)controller { _owningController = controller; }

- (NSResponder *)nextResponder {
    NSResponder *explicit = [super nextResponder];
    if (explicit) return explicit;
    if (_owningController) return _owningController;
    if (_superview) return _superview;
    return _window;
}

/* The menu a secondary click shows: the view's own menu, unless a subclass has something to say */
- (NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    return self.menu;
}

- (void)rightMouseDown:(NSEvent *)event {
    NSMenu *menu = [self menuForEvent:event];
    if (menu) {
        [NSMenu popUpContextMenu:menu withEvent:event forView:self];
        return;
    }
    [super rightMouseDown:event];
}

- (NSWindow *)window {
    if (_window) return _window;
    NSView *cur = _superview;
    while (cur) {
        if (cur->_window) return cur->_window;
        cur = cur->_superview;
    }
    /* Views the window shows outside its content view (toolbar items, tab pages) are not linked to it through
       superviews. Their widget is in the window, though. Without this a toolbar control, such as the seekbar
       with its tracking loop on `self.window`, would be talking to nil. */
    return _gtkWidget ? _cr_window_for_widget(_gtkWidget) : nil;
}

- (NSScrollView *)enclosingScrollView {
    NSView *cur = _superview;
    while (cur) {
        if ([cur isKindOfClass:[NSScrollView class]]) {
            return (NSScrollView *)cur;
        }
        cur = cur->_superview;
    }
    return nil;
}

- (BOOL)isHidden { return _hidden; }
- (BOOL)isHiddenOrHasHiddenAncestor {
    NSView *cur = self;
    while (cur) {
        if (cur->_hidden) return YES;
        cur = cur->_superview;
    }
    return NO;
}
- (NSEdgeInsets)safeAreaInsets { return NSEdgeInsetsMake(0, 0, 0, 0); }
- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    if (_gtkWidget) {
        _cr_gtk_set_visible(_gtkWidget, hidden ? FALSE : TRUE);
    }
    [self _invalidateAutoLayout];
}

- (void)addSubview:(NSView *)view {
    if (!view || view == self) return;
    if (view->_superview && view->_superview != self) {
        [view removeFromSuperview];
    }
    if (!_subviews) _subviews = [NSMutableArray array];
    if (![_subviews containsObject:view]) {
        [_subviews addObject:view];
    }
    [view _setSuperview:self];

    /* Only the layout widget hosts children; button, paned or box based views manage their own */
    GtkWidget *child = [view _gtkWidget];
    if (child && _cr_widget_is_view_container(_gtkWidget) && gtk_widget_get_parent(child) == NULL) {
        _cr_view_widget_add(_gtkWidget, child);
    }
    [self _invalidateAutoLayout];
}

- (void)addSubview:(NSView *)view positioned:(NSInteger)place relativeTo:(NSView *)otherView {
    (void)place;
    (void)otherView;
    [self addSubview:view];
}

- (void)removeFromSuperview {
    NSView *sv = _superview;
    if (!sv) return;
    if (sv->_subviews) {
        [sv->_subviews removeObject:self];
    }
    /* Remove any constraints referencing this view from ancestors */
    _CRViewRemoveConstraintsToView(sv, self);
    /* As in AppKit, taking the first responder (or the view around it) out of the window makes the window the first
       responder. The GTK focus must not stay on a widget which is no longer in the window: GTK 4 then delivers no
       key to the window at all (Escape in Preferences after a pane was switched away from its focused list). */
    _CRDropFocusInView(self.window, self);
    if (_gtkWidget) {
        GtkWidget *parent = gtk_widget_get_parent(_gtkWidget);
        if (parent) {
            if (GTK_IS_BOX(parent)) {
                _cr_gtk_box_remove(parent, _gtkWidget);
            } else {
                _cr_gtk_unparent(_gtkWidget);
            }
        }
    }
    _superview = nil;
    _hasSolvedLayout = NO;
    [sv _invalidateAutoLayout];
}

- (void)setNeedsDisplayInRect:(NSRect)invalidRect {
    (void)invalidRect;
    [self setNeedsDisplay:YES];
}

- (void)layout {}
- (void)layoutSubtreeIfNeeded { [self layout]; }
- (void)setFrameSize:(NSSize)newSize {
    _frame.size = newSize;
}
/* A point given in the coordinates of the superview (the window's, for the content view) in the coordinates of this
   view; NO if the view is hidden or the point is not inside it */
- (BOOL)_getLocalPoint:(NSPoint *)out fromSuperviewPoint:(NSPoint)point {
    if (_hidden) return NO;
    NSPoint local;
    if (_gtkWidget) {
        if (!gtk_widget_is_visible(_gtkWidget)) return NO;
        GtkWidget *svWidget = _superview ? [_superview _gtkWidget] : NULL;
        if (svWidget) {
            BOOL svFlipped = [_superview isFlipped];
            BOOL selfFlipped = [self isFlipped];
            /* the single precision arithmetic of the point GTK 4 takes is kept: the wrapper casts to float itself */
            double inY = svFlipped ? (double)(float)point.y : (double)((float)_cr_gtk_height(svWidget) - (float)point.y);
            double outX, outY;
            if (!_cr_gtk_translate_point(svWidget, _gtkWidget, point.x, inY, &outX, &outY)) return NO;
            local = NSMakePoint(outX, selfFlipped ? outY : (CGFloat)_cr_gtk_height(_gtkWidget) - outY);
        } else {
            local = point;
        }
        if (!NSPointInRect(local, self.bounds)) return NO;
    } else {
        if (!NSPointInRect(point, _frame)) return NO;
        local = NSMakePoint(point.x - _frame.origin.x, point.y - _frame.origin.y);
    }
    *out = local;
    return YES;
}

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local;
    if (![self _getLocalPoint:&local fromSuperviewPoint:point]) return nil;
    for (NSInteger i = (NSInteger)_subviews.count - 1; i >= 0; i--) {
        NSView *hit = [_subviews[(NSUInteger)i] hitTest:local];
        if (hit) return hit;
    }
    return self;
}
- (void)didAddSubview:(NSView *)subview { (void)subview; }
- (BOOL)autoscroll:(NSEvent *)event { (void)event; return NO; }
- (void)addTrackingArea:(id)trackingArea {
    if (!trackingArea) return;
    if (!_trackingAreas) _trackingAreas = [NSMutableArray array];
    if (![_trackingAreas containsObject:trackingArea]) {
        [_trackingAreas addObject:trackingArea];
    }
}
- (void)removeTrackingArea:(id)trackingArea {
    if (trackingArea && _trackingAreas) {
        [_trackingAreas removeObject:trackingArea];
    }
}
- (NSArray<NSTrackingArea *> *)_crTrackingAreas { return [_trackingAreas copy]; }

- (NSArray<NSTrackingArea *> *)trackingAreas {
    return _trackingAreas ? [_trackingAreas copy] : @[];
}

/* --- Cursor rects --- */

- (void)resetCursorRects {}

- (void)discardCursorRects {
    [_cursorRects removeAllObjects];
}

/* The cursor rects as they are now: made again (discard, then -resetCursorRects) if they were never made, were
   invalidated, or the view's size, position, window or hidden state changed since. Done when a pointer position asks
   for them, so a view which is never under the pointer costs nothing, and no timer is needed. */
- (NSArray *)_currentCursorRects {
    if (_cursorRectsBuilding) return _cursorRects;
    NSRect b = self.bounds;
    NSRect stamp = NSMakeRect(_frame.origin.x, _frame.origin.y, b.size.width, b.size.height);
    NSWindow *window = self.window;
    if (!_cursorRectsValid || !NSEqualRects(stamp, _cursorRectsStamp) || _hidden != _cursorRectsStampHidden ||
        window != _cursorRectsStampWindow) {
        _cursorRectsBuilding = YES;
        [self discardCursorRects];
        [self resetCursorRects];
        _cursorRectsBuilding = NO;
        _cursorRectsValid = YES;
        _cursorRectsStamp = stamp;
        _cursorRectsStampHidden = _hidden;
        _cursorRectsStampWindow = window;
    }
    return _cursorRects;
}

- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    if (!cursor || rect.size.width <= 0 || rect.size.height <= 0) return;
    [self _currentCursorRects]; /* rects the view has now are not lost by the first lookup */
    if (!_cursorRects) _cursorRects = [NSMutableArray array];
    _CRCursorRect *entry = [[_CRCursorRect alloc] init];
    entry->rect = rect;
    entry->cursor = cursor;
    [_cursorRects addObject:entry];
}

- (void)removeCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    for (NSInteger i = (NSInteger)_cursorRects.count - 1; i >= 0; i--) {
        _CRCursorRect *entry = _cursorRects[(NSUInteger)i];
        if (entry->cursor == cursor && NSEqualRects(entry->rect, rect)) {
            [_cursorRects removeObjectAtIndex:(NSUInteger)i];
            return;
        }
    }
}

/* The cursor of the topmost rect at a point given in the superview's coordinates (as for -hitTest:): the subviews, last
   (topmost) first, then the view's own rects, the one added last first */
- (NSCursor *)_cursorAtPoint:(NSPoint)point {
    NSPoint local;
    if (![self _getLocalPoint:&local fromSuperviewPoint:point]) return nil;
    for (NSInteger i = (NSInteger)_subviews.count - 1; i >= 0; i--) {
        NSCursor *cursor = [_subviews[(NSUInteger)i] _cursorAtPoint:local];
        if (cursor) return cursor;
    }
    NSArray *rects = [self _currentCursorRects];
    for (NSInteger i = (NSInteger)rects.count - 1; i >= 0; i--) {
        _CRCursorRect *entry = rects[(NSUInteger)i];
        if (NSPointInRect(local, entry->rect)) return entry->cursor;
    }
    return nil;
}
- (NSAppearance *)effectiveAppearance {
    return [NSAppearance currentAppearance];
}
- (id)bitmapImageRepForCachingDisplayInRect:(NSRect)rect {
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                   pixelsWide:(NSInteger)(rect.size.width > 1 ? rect.size.width : 1)
                                                   pixelsHigh:(NSInteger)(rect.size.height > 1 ? rect.size.height : 1)
                                                bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                               colorSpaceName:@"NSCalibratedRGBColorSpace"
                                                  bytesPerRow:0 bitsPerPixel:32];
}
- (void)cacheDisplayInRect:(NSRect)rect toBitmapImageRep:(id)bitmapImageRep {
    (void)rect; (void)bitmapImageRep;
}
- (void)scrollPoint:(NSPoint)point { (void)point; }
- (instancetype)animator { return self; }
- (BOOL)isFlipped { return NO; }

/* --- Coordinate spaces ---
   A view's own space has its origin at the bottom left, or at the top left if the view is flipped. The window
   space (a nil view) is the content area with the origin at the bottom left. GTK's space is always top left.
   Conversions go through GTK: _cr_gtk_translate_point maps between two widgets of the same window. */

/* The widget that defines a space and whether that space has Y pointing down; nil is the window's content */
static BOOL _cr_space(NSView *view, NSView *context, GtkWidget **widget, BOOL *flipped) {
    if (view) {
        *widget = [view _gtkWidget];
        *flipped = [view isFlipped];
    } else {
        NSView *content = context.window.contentView;
        *widget = content ? [content _gtkWidget] : NULL;
        *flipped = NO;
    }
    return *widget != NULL;
}

static NSPoint _cr_convert_point(NSView *from, NSView *to, NSPoint p) {
    GtkWidget *fw = NULL, *tw = NULL;
    BOOL ff = NO, tf = NO;
    NSView *context = from ? from : to;
    if (!_cr_space(from, context, &fw, &ff) || !_cr_space(to, context, &tw, &tf)) return p;
    double inY = ff ? (double)(float)p.y : (double)((float)_cr_gtk_height(fw) - (float)p.y); /* single precision as before */
    double outX, outY;
    if (!_cr_gtk_translate_point(fw, tw, p.x, inY, &outX, &outY)) return p;
    return NSMakePoint(outX, tf ? outY : (CGFloat)_cr_gtk_height(tw) - outY);
}

static NSRect _cr_convert_rect(NSView *from, NSView *to, NSRect r) {
    NSPoint a = _cr_convert_point(from, to, NSMakePoint(NSMinX(r), NSMinY(r)));
    NSPoint b = _cr_convert_point(from, to, NSMakePoint(NSMaxX(r), NSMaxY(r)));
    return NSMakeRect(fmin(a.x, b.x), fmin(a.y, b.y), fabs(b.x - a.x), fabs(b.y - a.y));
}

- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view {
    return _cr_convert_point(self, view, point);
}

- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view {
    return _cr_convert_point(view, self, point);
}

- (NSRect)convertRect:(NSRect)rect fromView:(NSView *)view {
    return _cr_convert_rect(view, self, rect);
}

- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view {
    return _cr_convert_rect(self, view, rect);
}

/* The scale of the window the view is in, that of the main screen when it is in none */
- (CGFloat)_backingScale {
    NSWindow *win = self.window;
    return win ? [win backingScaleFactor] : [[NSScreen mainScreen] backingScaleFactor];
}

- (NSSize)convertSizeToBacking:(NSSize)size {
    CGFloat s = [self _backingScale];
    return NSMakeSize(size.width * s, size.height * s);
}

- (NSSize)convertSizeFromBacking:(NSSize)size {
    CGFloat s = [self _backingScale];
    return NSMakeSize(size.width / s, size.height / s);
}

- (NSPoint)convertPointToBacking:(NSPoint)point {
    CGFloat s = [self _backingScale];
    return NSMakePoint(point.x * s, point.y * s);
}

- (NSPoint)convertPointFromBacking:(NSPoint)point {
    CGFloat s = [self _backingScale];
    return NSMakePoint(point.x / s, point.y / s);
}

- (NSRect)convertRectToBacking:(NSRect)rect {
    CGFloat s = [self _backingScale];
    return NSMakeRect(rect.origin.x * s, rect.origin.y * s, rect.size.width * s, rect.size.height * s);
}

- (NSRect)convertRectFromBacking:(NSRect)rect {
    CGFloat s = [self _backingScale];
    return NSMakeRect(rect.origin.x / s, rect.origin.y / s, rect.size.width / s, rect.size.height / s);
}

- (NSRect)frame { return _frame; }
- (void)setFrame:(NSRect)frame {
    _frame = frame;
    _designFrame = frame;
    GtkWidget *parentWidget = _superview ? _superview->_gtkWidget : NULL;
    if (_cr_widget_is_view_container(parentWidget)) {
        gtk_widget_queue_allocate(parentWidget);
    }
}

- (NSRect)bounds {
    if (_gtkWidget) {
        int w = _cr_gtk_width(_gtkWidget);
        int h = _cr_gtk_height(_gtkWidget);
        if (w > 1 || h > 1) {
            return NSMakeRect(0.0, 0.0, (CGFloat)w, (CGFloat)h);
        }
    }
    return NSMakeRect(0.0, 0.0, _frame.size.width, _frame.size.height);
}

- (void)setNeedsDisplay:(BOOL)flag {
    _needsDisplay = flag;
    if (flag && _gtkWidget) {
        gtk_widget_queue_draw(_gtkWidget);
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
}

- (BOOL)wantsLayer {
    return _wantsLayer;
}

- (void)setWantsLayer:(BOOL)wantsLayer {
    _wantsLayer = wantsLayer;
    if (_wantsLayer && !_layer) {
        _layer = [self makeBackingLayer];
        if (_layer) {
            _layer.frame = _frame;
            _layer.bounds = [self bounds];
            [_layer _setHostView:self];
        }
    }
}

- (CALayer *)layer {
    return _layer;
}

- (void)setLayer:(CALayer *)layer {
    _layer = layer;
    [_layer _setHostView:self];
    [self setNeedsDisplay:YES];
}

- (CALayer *)makeBackingLayer {
    return [CALayer layer];
}

- (void)viewDidChangeBackingProperties {
    /* Default no-op; subclasses override to update backing scale / drawableSize */
}

- (NSArray<NSPasteboardType> *)registeredDraggedTypes {
    return _registeredDraggedTypes ? [_registeredDraggedTypes copy] : @[];
}

#if CR_GTK == 4
static GdkDragAction _cr_drag_op_to_gdk(NSDragOperation op) {
    if (op & NSDragOperationMove) return GDK_ACTION_MOVE;
    if (op & NSDragOperationCopy) return GDK_ACTION_COPY;
    if (op & NSDragOperationLink) return GDK_ACTION_LINK;
    if (op != NSDragOperationNone) return GDK_ACTION_COPY;
    return (GdkDragAction)0;
}

static GdkDragAction g_lastDropAction = GDK_ACTION_COPY;
/* What the view of this process answered to the drag the last time, as the operation (the GDK action is within what
   the drag offers, which can be less) */
static NSDragOperation g_lastDropOp = NSDragOperationNone;
/* What a view of this process answered to the drop of the drag which is over, for the end of the drag */
static NSDragOperation g_inProcessDropOp = NSDragOperationNone;

/* A drag of this process whose actions are less than the source allows within the application (it carries files for
   other programs and offers COPY to all of them: _CRDragContentProvider): its destinations of this process get the
   source's own mask, and the action tells nothing */
static BOOL _cr_drop_is_restricted(GtkDropTarget *target) {
    GdkDrop *drop = target ? gtk_drop_target_get_current_drop(target) : NULL;
    GdkDrag *drag = drop ? gdk_drop_get_drag(drop) : NULL;
    return drag && g_object_get_data(G_OBJECT(drag), "cr-restricted") != NULL;
}

static BOOL _cr_drop_is_copy(GtkDropTarget *target) {
    if (!target) return NO;
    GdkModifierType state = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(target));
    if (state & (GDK_CONTROL_MASK | GDK_ALT_MASK)) return YES;
    GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target));
    GdkDisplay *disp = w ? gtk_widget_get_display(w) : NULL;
    GdkSeat *seat = disp ? gdk_display_get_default_seat(disp) : NULL;
    GdkDevice *kb = seat ? gdk_seat_get_keyboard(seat) : NULL;
    if (kb && (gdk_device_get_modifier_state(kb) & (GDK_CONTROL_MASK | GDK_ALT_MASK))) return YES;
    if (_cr_drop_is_restricted(target)) {
        /* a copy when the view answered a copy and nothing else */
        return g_lastDropOp != NSDragOperationNone && !(g_lastDropOp & (NSDragOperationMove | NSDragOperationGeneric));
    }
    GdkDrop *drop = gtk_drop_target_get_current_drop(target);
    if (drop) {
        GdkDrag *drag = gdk_drop_get_drag(drop);
        if (drag && gdk_drag_get_selected_action(drag) == GDK_ACTION_COPY) return YES;
        if (gdk_drop_get_actions(drop) == GDK_ACTION_COPY) return YES;
    }
    return NO;
}

/* A drag of another program: GDK has no GdkDrag of it in this process. Such a drag is only ever copied (a move
   would make the other program delete what the user dragged out of it), as on GTK 3 (gtk3/CRDnd.m). */
static BOOL _cr_drop_is_external(GtkDropTarget *target) {
    GdkDrop *drop = target ? gtk_drop_target_get_current_drop(target) : NULL;
    return drop && !gdk_drop_get_drag(drop);
}

/* Before the data is there the drag pasteboard names the types of the drop, with no data: what the views look at
   when they decide what to answer to draggingEntered: (a drag of another program only; an own drag has put its
   items on the pasteboard already) */
static void _cr_drop_declare_external_types(GtkDropTarget *target) {
    if (!_cr_drop_is_external(target)) return;
    GdkContentFormats *formats = gdk_drop_get_formats(gtk_drop_target_get_current_drop(target));
    if (!formats) return;
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    if (gdk_content_formats_contain_mime_type(formats, "text/uri-list") ||
        gdk_content_formats_contain_gtype(formats, GDK_TYPE_FILE_LIST)) {
        [pb setData:[NSData data] forType:NSPasteboardTypeFileURL];
        [pb setData:[NSData data] forType:NSFilenamesPboardType];
    }
    if (gdk_content_formats_contain_gtype(formats, G_TYPE_STRING) ||
        gdk_content_formats_contain_mime_type(formats, "text/plain") ||
        gdk_content_formats_contain_mime_type(formats, "text/plain;charset=utf-8")) {
        [pb setData:[NSData data] forType:NSPasteboardTypeString];
    }
}

/* What the source of a restricted drag of this process allows within the application, else copy and move */
static NSDragOperation _cr_drop_full_mask(GtkDropTarget *target) {
    if (_cr_drop_is_restricted(target)) {
        GdkDrag *drag = gdk_drop_get_drag(gtk_drop_target_get_current_drop(target));
        NSDragOperation mask = (NSDragOperation)(uintptr_t)g_object_get_data(G_OBJECT(drag), "cr-within-mask");
        if (mask != NSDragOperationNone) return mask;
    }
    return NSDragOperationCopy | NSDragOperationMove;
}

/* The action to answer: what the view said, but a restricted drag offers COPY only and is answered with it (the
   operation the view said is kept for the mask the next calls give, and for the end of the drag) */
static GdkDragAction _cr_drop_answer(GtkDropTarget *target, NSDragOperation op, BOOL copy) {
    g_lastDropOp = op;
    if (_cr_drop_is_restricted(target)) {
        g_lastDropAction = op != NSDragOperationNone ? GDK_ACTION_COPY : (GdkDragAction)0;
    } else {
        g_lastDropAction = (op != NSDragOperationNone && copy) ? GDK_ACTION_COPY : _cr_drag_op_to_gdk(op);
    }
    return g_lastDropAction;
}

static GdkDragAction _cr_drop_enter_cb(GtkDropTarget *target, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    _cr_drop_declare_external_types(target);
    g_lastDropOp = NSDragOperationNone;
    BOOL copy = _cr_drop_is_copy(target) || _cr_drop_is_external(target);
    if ([view respondsToSelector:@selector(draggingEntered:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        info.draggingSourceOperationMask = copy ? NSDragOperationCopy : _cr_drop_full_mask(target);
        NSDragOperation op = [(id<NSDraggingDestination>)view draggingEntered:(id<NSDraggingInfo>)info];
        return _cr_drop_answer(target, op, copy);
    }
    return GDK_ACTION_COPY;
}

static GdkDragAction _cr_drop_motion_cb(GtkDropTarget *target, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    BOOL copy = _cr_drop_is_copy(target) || _cr_drop_is_external(target);
    if ([view respondsToSelector:@selector(draggingUpdated:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        info.draggingSourceOperationMask = copy ? NSDragOperationCopy : _cr_drop_full_mask(target);
        NSDragOperation op = [(id<NSDraggingDestination>)view draggingUpdated:(id<NSDraggingInfo>)info];
        return _cr_drop_answer(target, op, copy);
    }
    return GDK_ACTION_COPY;
}

static void _cr_drop_leave_cb(GtkDropTarget *target, gpointer user_data) {
    (void)target;
    NSView *view = (__bridge NSView *)user_data;
    if ([view respondsToSelector:@selector(draggingExited:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        [(id<NSDraggingDestination>)view draggingExited:(id<NSDraggingInfo>)info];
    }
}

static gboolean _cr_drop_drop_cb(GtkDropTarget *target, const GValue *value, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    BOOL external = _cr_drop_is_external(target);
    GdkDrop *currentDrop = target ? gtk_drop_target_get_current_drop(target) : NULL;
    BOOL ownDrag = currentDrop && gdk_drop_get_drag(currentDrop); /* the drag has a GdkDrag here: it is this process's */
    if (ownDrag || (value && G_VALUE_HOLDS_STRING(value) && g_strcmp0(g_value_get_string(value), "apekitten-internal-drag") == 0)) {
        /* a drag from this process: its data is already on the drag pasteboard (the value is the marker, or the files and
           the text it offers to other programs: they are no new data) */
    } else if (value && G_VALUE_HOLDS_STRING(value)) {
        const char *str = g_value_get_string(value);
        if (str) {
            [pb clearContents];
            [pb setString:[NSString stringWithUTF8String:str] forType:NSPasteboardTypeString];
        }
    } else if (value && G_VALUE_HOLDS(value, GDK_TYPE_FILE_LIST)) {
        /* the files of another program: all of them (the same as gtk3/CRDnd.m puts there), the paths as the
           archived array NSFilenamesPboardType is and the first URL as public.file-url */
        external = YES;
        GdkFileList *fl = (GdkFileList *)g_value_get_boxed(value);
        GSList *files = fl ? gdk_file_list_get_files(fl) : NULL;
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSString *first = nil;
        for (GSList *l = files; l; l = l->next) {
            char *uri = g_file_get_uri(G_FILE(l->data));
            if (uri) {
                if (!first) first = [NSString stringWithUTF8String:uri];
                g_free(uri);
            }
            char *path = g_file_get_path(G_FILE(l->data));
            if (path) {
                [paths addObject:[NSString stringWithUTF8String:path]];
                g_free(path);
            }
        }
        if (files) g_slist_free(files);
        if (first) {
            [pb clearContents];
            [pb setString:first forType:NSPasteboardTypeFileURL];
            if (paths.count > 0) {
                [pb setData:[NSKeyedArchiver archivedDataWithRootObject:paths] forType:NSFilenamesPboardType];
            }
        }
    }
    if ([view respondsToSelector:@selector(performDragOperation:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        /* copy when Ctrl/Alt or GDK_ACTION_COPY is active on the drop, and always for a drag of another program;
           else move */
        BOOL isCopy = external || _cr_drop_is_copy(target) ||
                      (!_cr_drop_is_restricted(target) && g_lastDropAction == GDK_ACTION_COPY);
        info.draggingSourceOperationMask = isCopy ? NSDragOperationCopy : NSDragOperationMove;
        if (ownDrag) g_inProcessDropOp = isCopy ? NSDragOperationCopy : NSDragOperationMove;
        id<NSDraggingDestination> dest = (id<NSDraggingDestination>)view;
        id<NSDraggingInfo> sender = (id<NSDraggingInfo>)info;
        /* the sequence of AppKit: prepare, perform, conclude (the first and the last are optional) */
        if ([view respondsToSelector:@selector(prepareForDragOperation:)] && ![dest prepareForDragOperation:sender]) {
            return FALSE;
        }
        BOOL ok = [dest performDragOperation:sender];
        if (ok && [view respondsToSelector:@selector(concludeDragOperation:)]) [dest concludeDragOperation:sender];
        return ok ? TRUE : FALSE;
    }
    return FALSE;
}
#endif

- (void)registerForDraggedTypes:(NSArray<NSPasteboardType> *)newTypes {
    [self unregisterDraggedTypes];
    _registeredDraggedTypes = newTypes ? [newTypes copy] : @[];
    if (!_gtkWidget || _registeredDraggedTypes.count == 0) return;

#if CR_GTK == 4
    /* a drag of files usually offers its paths as text too: the view which asked for files gets the files */
    BOOL wantsFiles = [_registeredDraggedTypes containsObject:NSPasteboardTypeFileURL] ||
                      [_registeredDraggedTypes containsObject:NSFilenamesPboardType];
    GType types[2] = { wantsFiles ? GDK_TYPE_FILE_LIST : G_TYPE_STRING, wantsFiles ? G_TYPE_STRING : GDK_TYPE_FILE_LIST };
    GtkDropTarget *dt = gtk_drop_target_new(G_TYPE_INVALID,
                                            (GdkDragAction)(GDK_ACTION_COPY | GDK_ACTION_MOVE));
    gtk_drop_target_set_gtypes(dt, types, 2);
    g_signal_connect(dt, "enter", G_CALLBACK(_cr_drop_enter_cb), (__bridge void *)self);
    g_signal_connect(dt, "motion", G_CALLBACK(_cr_drop_motion_cb), (__bridge void *)self);
    g_signal_connect(dt, "leave", G_CALLBACK(_cr_drop_leave_cb), (__bridge void *)self);
    g_signal_connect(dt, "drop", G_CALLBACK(_cr_drop_drop_cb), (__bridge void *)self);
    gtk_widget_add_controller(_gtkWidget, GTK_EVENT_CONTROLLER(dt));
    _dropTarget = dt;
#else
    /* nothing to install: the toplevel of the window is the drop site and looks for the views which registered
       (gtk3/CRDnd.m), because a GTK 3 view widget has no window to be a drop site */
#endif
}

- (void)unregisterDraggedTypes {
#if CR_GTK == 4
    if (_dropTarget && _gtkWidget) {
        gtk_widget_remove_controller(_gtkWidget, GTK_EVENT_CONTROLLER(_dropTarget));
        _dropTarget = NULL;
    }
#endif
    _registeredDraggedTypes = nil;
}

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

/* What the source allows for a context; a source which does not say allows copying outside of the application */
NSDragOperation _CRDragSourceMask(id source, NSDraggingSession *session, NSDraggingContext context) {
    if ([source respondsToSelector:@selector(draggingSession:sourceOperationMaskForDraggingContext:)]) {
        return [source draggingSession:session sourceOperationMaskForDraggingContext:context];
    }
    return context == NSDraggingContextWithinApplication ? (NSDragOperationCopy | NSDragOperationMove) : NSDragOperationCopy;
}

- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                               event:(NSEvent *)event
                                              source:(id<NSDraggingSource>)source {
    (void)source;
    NSDraggingSession *session = [[NSDraggingSession alloc] init];
    if (event) {
        session.draggingLocation = event.locationInWindow;
    }
    NSPasteboard *pb = session.draggingPasteboard;
    [pb clearContents];
    NSMutableArray *writers = [NSMutableArray array];
    for (NSDraggingItem *di in items) {
        if (di.item) [writers addObject:di.item];
    }
    if (writers.count > 0) {
        [pb writeObjects:writers];
    }
    session.draggingSource = source;
    [self _startGdkDragForSession:session source:source items:items event:event];
    return session;
}

#if CR_GTK == 4
/* What a drag started by this process carries on the GDK side: a marker only. The data is on the drag
   pasteboard, which the drop target of the same process reads. */
static NSString *const _cr_internal_drag_marker = @"apekitten-internal-drag";

/* What a drag offers (GTK 4). The items stay on the drag pasteboard for a destination of this process. Other programs
   are offered what the pasteboard writers of the items carry: their file URLs as a GdkFileList (the text/uri-list and
   the portal formats follow from it) when the source allows copying outside of the application, and their text as a
   string; with neither, a marker string. A drag with file URLs offers COPY and nothing else, to every destination, as
   a file manager must never move the files of the user and GTK cannot restrict the action for one destination; the
   drop of this process then gets the source's own mask (restricted, see _cr_drop_is_restricted). A drag with text only
   offers what the source allows outside of the application. *actions: what the GdkDrag offers, *within: what the
   source allows within the application, *restricted: the actions are not those of *within. */
GdkContentProvider *_CRDragContentProvider(NSArray<NSDraggingItem *> *items, id source, NSDraggingSession *session,
                                           GdkDragAction *actions, NSDragOperation *within, BOOL *restricted) {
    NSDragOperation mask = _CRDragSourceMask(source, session, NSDraggingContextWithinApplication);
    NSDragOperation outside = _CRDragSourceMask(source, session, NSDraggingContextOutsideApplication);
    GdkDragAction inside = (GdkDragAction)0;
    if (mask & NSDragOperationCopy) inside = (GdkDragAction)(inside | GDK_ACTION_COPY);
    if (mask & (NSDragOperationMove | NSDragOperationGeneric)) inside = (GdkDragAction)(inside | GDK_ACTION_MOVE);
    if (!inside) inside = GDK_ACTION_COPY;

    NSArray<NSString *> *uris = nil;
    NSString *text = nil;
    _CRDragOutboundData(items, &uris, &text);
    if (!(outside & NSDragOperationCopy)) uris = nil;
    GdkDragAction outsideActions = (GdkDragAction)0;
    if (outside & NSDragOperationCopy) outsideActions = (GdkDragAction)(outsideActions | GDK_ACTION_COPY);
    if (outside & (NSDragOperationMove | NSDragOperationGeneric)) outsideActions = (GdkDragAction)(outsideActions | GDK_ACTION_MOVE);
    if (!outsideActions) text = nil;

    GdkDragAction offered = inside;
    GPtrArray *parts = g_ptr_array_new();
    if (uris.count > 0) {
        GFile **files = g_new0(GFile *, uris.count);
        for (NSUInteger i = 0; i < uris.count; i++) files[i] = g_file_new_for_uri([uris[i] UTF8String]);
        GdkFileList *list = gdk_file_list_new_from_array(files, uris.count);
        for (NSUInteger i = 0; i < uris.count; i++) g_object_unref(files[i]);
        g_free(files);
        g_ptr_array_add(parts, gdk_content_provider_new_typed(GDK_TYPE_FILE_LIST, list));
        g_boxed_free(GDK_TYPE_FILE_LIST, list);
        offered = GDK_ACTION_COPY;
    } else if (text) {
        offered = outsideActions;
    }
    if (text) g_ptr_array_add(parts, gdk_content_provider_new_typed(G_TYPE_STRING, [text UTF8String]));
    if (parts->len == 0) g_ptr_array_add(parts, gdk_content_provider_new_typed(G_TYPE_STRING, [_cr_internal_drag_marker UTF8String]));
    GdkContentProvider *content;
    if (parts->len == 1) {
        content = g_ptr_array_index(parts, 0);
    } else {
        content = gdk_content_provider_new_union((GdkContentProvider **)parts->pdata, parts->len); /* takes the parts */
    }
    g_ptr_array_free(parts, TRUE);
    *actions = offered;
    *within = mask;
    *restricted = offered != inside;
    return content;
}

static gboolean _cr_drag_unref_idle(gpointer drag) {
    g_object_unref(drag);
    return G_SOURCE_REMOVE;
}

/* `end` is a dictionary: session, source, done. The GdkDrag reference is released once the drag is over. */
static void _cr_drag_end(GdkDrag *drag, NSMutableDictionary *end, NSDragOperation op) {
    if ([end[@"done"] boolValue]) return;
    end[@"done"] = @YES;
    id source = end[@"source"];
    if ([source respondsToSelector:@selector(draggingSession:endedAtPoint:operation:)]) {
        [source draggingSession:end[@"session"] endedAtPoint:NSZeroPoint operation:op];
    }
    g_idle_add(_cr_drag_unref_idle, drag);
}

/* The drop was performed: the operation the drop was made with. A drop in this process is what its view did; another
   program's is the action it selected (copy for a drag which carries files). */
static void _cr_drag_finished_cb(GdkDrag *drag, gpointer ud) {
    NSDragOperation op = g_inProcessDropOp;
    if (op == NSDragOperationNone) {
        GdkDragAction a = gdk_drag_get_selected_action(drag);
        op = (a & GDK_ACTION_MOVE) ? NSDragOperationMove : (a & GDK_ACTION_COPY) ? NSDragOperationCopy :
             (a & GDK_ACTION_LINK) ? NSDragOperationLink : NSDragOperationMove;
    }
    g_inProcessDropOp = NSDragOperationNone;
    _cr_drag_end(drag, (__bridge NSMutableDictionary *)ud, op);
}

static void _cr_drag_cancel_cb(GdkDrag *drag, GdkDragCancelReason reason, gpointer ud) {
    (void)reason;
    _cr_drag_end(drag, (__bridge NSMutableDictionary *)ud, NSDragOperationNone);
}

static void _cr_release_object_ptr(void *p) { if (p) (void)CFBridgingRelease(p); }
#endif

- (void)_startGdkDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                          items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event {
#if CR_GTK == 4
    (void)event;
    if (!_gtkWidget) return;
    GtkNative *native = gtk_widget_get_native(_gtkWidget);
    GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
    if (!surface) return;
    GdkDisplay *display = gdk_surface_get_display(surface);
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    GdkDevice *device = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (!device) return;

    GdkDragAction actions = (GdkDragAction)0;
    NSDragOperation within = NSDragOperationNone;
    BOOL restricted = NO;
    GdkContentProvider *content = _CRDragContentProvider(items, source, session, &actions, &within, &restricted);
    g_lastDropOp = NSDragOperationNone;
    g_inProcessDropOp = NSDragOperationNone;
    GdkDrag *drag = gdk_drag_begin(surface, device, content, actions, 0, 0);
    g_object_unref(content);
    if (!drag) return;
    if (restricted) {
        g_object_set_data(G_OBJECT(drag), "cr-restricted", GINT_TO_POINTER(1));
        g_object_set_data(G_OBJECT(drag), "cr-within-mask", (gpointer)(uintptr_t)within);
    }

    NSMutableDictionary *end = [NSMutableDictionary dictionary];
    end[@"session"] = session;
    if (source) end[@"source"] = source;
    g_object_set_data_full(G_OBJECT(drag), "cr-drag-end", (void *)CFBridgingRetain(end), (GDestroyNotify)_cr_release_object_ptr);
    g_signal_connect(drag, "dnd-finished", G_CALLBACK(_cr_drag_finished_cb), (__bridge void *)end);
    g_signal_connect(drag, "cancel", G_CALLBACK(_cr_drag_cancel_cb), (__bridge void *)end);
    /* the reference from gdk_drag_begin is kept until the drag ends (_cr_drag_end) */
#else
    _cr_dnd_begin(self, session, items, event, source); /* gtk3/CRDnd.m */
#endif
}

@end

/* --- Painting of the widget of a view (NSView) ---
   The type itself and its entry points in GTK are in gtk3/ and gtk4/CRViewWidget.m (see gtk/_cr_backend.h); they call
   the _cr_view_* functions here. */

extern BOOL _cr_layer_painting; /* QuartzCore.m: layer changes do not ask for another paint while painting */

static void _cr_layer_color(cairo_t *cr, id color, double alpha) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [(NSColor *)color getRed:&r green:&g blue:&b alpha:&a];
    cairo_set_source_rgba(cr, r, g, b, a * alpha);
}

static void _cr_layer_path(cairo_t *cr, double w, double h, double radius) {
    if (radius <= 0.0) {
        cairo_rectangle(cr, 0, 0, w, h);
        return;
    }
    double r = radius;
    if (r > w / 2) r = w / 2;
    if (r > h / 2) r = h / 2;
    cairo_new_sub_path(cr);
    cairo_arc(cr, w - r, r, r, -M_PI / 2, 0);
    cairo_arc(cr, w - r, h - r, r, 0, M_PI / 2);
    cairo_arc(cr, r, h - r, r, M_PI / 2, M_PI);
    cairo_arc(cr, r, r, r, M_PI, 3 * M_PI / 2);
    cairo_close_path(cr);
}

static void _cr_box_blur_a8_pass(unsigned char *src, unsigned char *dst, int w, int h, int stride, int r) {
    int win = 2 * r + 1;
    /* Horizontal pass: src -> dst */
    for (int y = 0; y < h; y++) {
        unsigned char *srow = src + y * stride;
        unsigned char *drow = dst + y * stride;
        int sum = 0;
        for (int k = -r; k <= r; k++) {
            int x = k < 0 ? 0 : (k >= w ? w - 1 : k);
            sum += srow[x];
        }
        for (int x = 0; x < w; x++) {
            drow[x] = (unsigned char)((sum + win / 2) / win);
            int xOut = x - r;
            if (xOut < 0) xOut = 0;
            int xIn = x + r + 1;
            if (xIn >= w) xIn = w - 1;
            sum += srow[xIn] - srow[xOut];
        }
    }
    /* Vertical pass: dst -> src */
    for (int x = 0; x < w; x++) {
        int sum = 0;
        for (int k = -r; k <= r; k++) {
            int y = k < 0 ? 0 : (k >= h ? h - 1 : k);
            sum += dst[y * stride + x];
        }
        for (int y = 0; y < h; y++) {
            src[y * stride + x] = (unsigned char)((sum + win / 2) / win);
            int yOut = y - r;
            if (yOut < 0) yOut = 0;
            int yIn = y + r + 1;
            if (yIn >= h) yIn = h - 1;
            sum += dst[yIn * stride + x] - dst[yOut * stride + x];
        }
    }
}

static void _cr_blur_alpha_surface(cairo_surface_t *surf, int r) {
    if (!surf || r <= 0) return;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    unsigned char *data = cairo_image_surface_get_data(surf);
    if (!data || w <= 0 || h <= 0 || stride <= 0) return;
    unsigned char *tmp = (unsigned char *)malloc((size_t)stride * (size_t)h);
    if (!tmp) return;
    for (int pass = 0; pass < 3; pass++) {
        _cr_box_blur_a8_pass(data, tmp, w, h, stride, r);
    }
    free(tmp);
    cairo_surface_mark_dirty(surf);
}

static CGRect _cr_contents_rect(double w, double h, double imgW, double imgH,
                                CALayerContentsGravity gravity, BOOL yUp) {
    if (!gravity || [gravity isEqualToString:kCAGravityResize]) {
        return CGRectMake(0, 0, w, h);
    }
    if ([gravity isEqualToString:kCAGravityResizeAspect]) {
        double s = fmin(w / imgW, h / imgH);
        double dw = imgW * s, dh = imgH * s;
        return CGRectMake((w - dw) * 0.5, (h - dh) * 0.5, dw, dh);
    }
    if ([gravity isEqualToString:kCAGravityResizeAspectFill]) {
        double s = fmax(w / imgW, h / imgH);
        double dw = imgW * s, dh = imgH * s;
        return CGRectMake((w - dw) * 0.5, (h - dh) * 0.5, dw, dh);
    }
    double x = (w - imgW) * 0.5;
    double y = (h - imgH) * 0.5;
    if ([gravity isEqualToString:kCAGravityLeft] ||
        [gravity isEqualToString:kCAGravityTopLeft] ||
        [gravity isEqualToString:kCAGravityBottomLeft]) {
        x = 0.0;
    } else if ([gravity isEqualToString:kCAGravityRight] ||
               [gravity isEqualToString:kCAGravityTopRight] ||
               [gravity isEqualToString:kCAGravityBottomRight]) {
        x = w - imgW;
    }
    if ([gravity isEqualToString:kCAGravityTop] ||
        [gravity isEqualToString:kCAGravityTopLeft] ||
        [gravity isEqualToString:kCAGravityTopRight]) {
        y = yUp ? (h - imgH) : 0.0;
    } else if ([gravity isEqualToString:kCAGravityBottom] ||
               [gravity isEqualToString:kCAGravityBottomLeft] ||
               [gravity isEqualToString:kCAGravityBottomRight]) {
        y = yUp ? 0.0 : (h - imgH);
    }
    return CGRectMake(x, y, imgW, imgH);
}

/* Paints a layer and its sublayers: shadow (blurred when shadowRadius > 0), background, contents,
   delegate drawLayer:inContext: / drawInContext:, text, sublayers, and border.
   A sublayer's frame is in its parent's coordinates; the cairo space is the layer tree's (y up for a view that is
   not flipped, set up by the caller). */
static void _cr_paint_layer(CALayer *layer, cairo_t *cr, CGRect rect, int depth) {
    if (!layer || layer.hidden || layer.opacity <= 0.0f || depth > 32) return;
    double w = rect.size.width, h = rect.size.height;
    if (w <= 0 || h <= 0) return;
    double alpha = layer.opacity;
    cairo_save(cr);
    cairo_translate(cr, rect.origin.x, rect.origin.y);
    id bg = [layer _backgroundColorObject];
    id contents = layer.contents;

    if (layer.shadowOpacity > 0.0f && (bg || contents || layer.borderWidth > 0.0)) {
        id shadow = [layer _shadowColorObject] ?: [NSColor blackColor];
        double blurR = layer.shadowRadius;
        if (blurR > 64.0) blurR = 64.0;
        if (blurR > 0.0) {
            int boxR = (int)floor(sqrt(4.0 * blurR * blurR + 1.0) * 0.5);
            if (boxR < 1) boxR = 1;
            int pad = 3 * boxR + 2;
            int sw = (int)ceil(w) + 2 * pad;
            int sh = (int)ceil(h) + 2 * pad;
            cairo_surface_t *mask = cairo_image_surface_create(CAIRO_FORMAT_A8, sw, sh);
            if (cairo_surface_status(mask) == CAIRO_STATUS_SUCCESS) {
                cairo_t *mcr = cairo_create(mask);
                cairo_translate(mcr, pad, pad);
                _cr_layer_path(mcr, w, h, layer.cornerRadius);
                cairo_set_source_rgba(mcr, 0.0, 0.0, 0.0, 1.0);
                cairo_fill(mcr);
                cairo_destroy(mcr);
                _cr_blur_alpha_surface(mask, boxR);
                cairo_save(cr);
                cairo_translate(cr, layer.shadowOffset.width - pad, layer.shadowOffset.height - pad);
                _cr_layer_color(cr, shadow, alpha * layer.shadowOpacity);
                cairo_mask_surface(cr, mask, 0.0, 0.0);
                cairo_restore(cr);
            }
            cairo_surface_destroy(mask);
        } else {
            cairo_save(cr);
            cairo_translate(cr, layer.shadowOffset.width, layer.shadowOffset.height);
            _cr_layer_path(cr, w, h, layer.cornerRadius);
            _cr_layer_color(cr, shadow, alpha * layer.shadowOpacity);
            cairo_fill(cr);
            cairo_restore(cr);
        }
    }
    if (bg) {
        _cr_layer_path(cr, w, h, layer.cornerRadius);
        _cr_layer_color(cr, bg, alpha);
        cairo_fill(cr);
    }

    cairo_save(cr);
    if (layer.masksToBounds) {
        _cr_layer_path(cr, w, h, layer.cornerRadius);
        cairo_clip(cr);
    }
    if (contents && [contents isKindOfClass:[NSImage class]]) {
        cairo_surface_t *surf = (cairo_surface_t *)[(NSImage *)contents CGImageForProposedRect:NULL context:nil hints:nil];
        if (surf && cairo_surface_get_type(surf) == CAIRO_SURFACE_TYPE_IMAGE) {
            double imgW = (double)cairo_image_surface_get_width(surf);
            double imgH = (double)cairo_image_surface_get_height(surf);
            if (imgW > 0.0 && imgH > 0.0) {
                cairo_matrix_t m;
                cairo_get_matrix(cr, &m);
                BOOL yUp = (m.yy < 0.0);
                CGRect dst = _cr_contents_rect(w, h, imgW, imgH, layer.contentsGravity, yUp);
                if (dst.size.width > 0.0 && dst.size.height > 0.0) {
                    cairo_save(cr);
                    if (yUp) {
                        cairo_translate(cr, dst.origin.x, dst.origin.y + dst.size.height);
                        cairo_scale(cr, dst.size.width / imgW, -dst.size.height / imgH);
                    } else {
                        cairo_translate(cr, dst.origin.x, dst.origin.y);
                        cairo_scale(cr, dst.size.width / imgW, dst.size.height / imgH);
                    }
                    cairo_set_source_surface(cr, surf, 0.0, 0.0);
                    cairo_paint_with_alpha(cr, alpha);
                    cairo_restore(cr);
                }
            }
        }
    }
    BOOL customDraw = ([layer.delegate respondsToSelector:@selector(drawLayer:inContext:)] ||
                       class_getMethodImplementation(object_getClass(layer), @selector(drawInContext:)) !=
                       class_getMethodImplementation([CALayer class], @selector(drawInContext:)));
    if (customDraw) {
        _CRGraphicsContextPushCairo(cr, (CGFloat)h, YES);
        [layer drawInContext:cr];
        _CRGraphicsContextPop();
    }
    if ([layer isKindOfClass:[CATextLayer class]]) {
        CATextLayer *tl = (CATextLayer *)layer;
        id str = tl.string;
        NSString *text = [str isKindOfClass:[NSString class]] ? str : ([str respondsToSelector:@selector(string)] ? [str string] : nil);
        if (text.length > 0) {
            NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
            id fontObj = tl.font ? (__bridge id)tl.font : nil;
            NSFont *font = [fontObj isKindOfClass:[NSFont class]] ? fontObj : nil;
            CGFloat size = tl.fontSize > 0 ? tl.fontSize : (font ? font.pointSize : 13.0);
            attrs[NSFontAttributeName] = (font && font.isBold) ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size];
            id fg = tl.foregroundColor ? (__bridge id)tl.foregroundColor : nil;
            if ([fg isKindOfClass:[NSColor class]]) attrs[NSForegroundColorAttributeName] = fg;
            NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
            if ([tl.alignmentMode isEqualToString:kCAAlignmentCenter]) ps.alignment = NSTextAlignmentCenter;
            else if ([tl.alignmentMode isEqualToString:kCAAlignmentRight]) ps.alignment = NSTextAlignmentRight;
            attrs[NSParagraphStyleAttributeName] = ps;
            _CRGraphicsContextPushCairo(cr, (CGFloat)h, YES);
            [text drawInRect:NSMakeRect(0, 0, w, h) withAttributes:attrs];
            _CRGraphicsContextPop();
        }
    }
    if (depth > 0 && [layer.delegate respondsToSelector:@selector(layoutSublayersOfLayer:)]) {
        [layer.delegate layoutSublayersOfLayer:layer];
    }
    for (CALayer *sub in layer.sublayers) {
        _cr_paint_layer(sub, cr, sub.frame, depth + 1);
    }
    cairo_restore(cr);

    id border = [layer _borderColorObject];
    if (border && layer.borderWidth > 0.0) {
        double bw = layer.borderWidth;
        cairo_save(cr);
        cairo_translate(cr, bw / 2, bw / 2);
        _cr_layer_path(cr, w - bw, h - bw, layer.cornerRadius > bw / 2 ? layer.cornerRadius - bw / 2 : 0);
        cairo_set_line_width(cr, bw);
        _cr_layer_color(cr, border, alpha);
        cairo_stroke(cr);
        cairo_restore(cr);
    }
    cairo_restore(cr);
}

gboolean _cr_view_widget_is_tab_stop(GtkWidget *widget) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    NSView *view = self->objc_container ? (__bridge NSView *)self->objc_container : nil;
    if (!view) return FALSE;
    /* every NSView widget can take the keyboard focus (-makeFirstResponder:), but only the views of a class which
       says it accepts the first responder are in the Tab chain (AppKit's NSView says no) */
    SEL sel = @selector(acceptsFirstResponder);
    if (class_getMethodImplementation(object_getClass(view), sel) == class_getMethodImplementation([NSResponder class], sel)) {
        return FALSE;
    }
    return [view acceptsFirstResponder] ? TRUE : FALSE;
}

/* --- Which views take the keyboard focus by themselves ---
   AppKit: a click gives the focus only to a view whose class says it accepts the first responder (NSView's default is
   no), and push-type controls (buttons, checkboxes, radio buttons, popup buttons, segmented controls, sliders, color
   wells) neither take it by a click nor are Tab stops (that needs "full keyboard access", off by default); text
   fields, tables and text views take it. A program opts a control in with a subclass which overrides
   -acceptsFirstResponder. -makeFirstResponder: still works for every view. */
BOOL _CRViewAcceptsFocusByItself(NSView *view) {
    SEL sel = @selector(acceptsFirstResponder);
    if (class_getMethodImplementation(object_getClass(view), sel) == class_getMethodImplementation([NSResponder class], sel)) {
        return NO;
    }
    return !view.refusesFirstResponder && [view acceptsFirstResponder];
}

static void _cr_set_subtree_focusable(GtkWidget *w, gboolean focusable) {
#if CR_GTK == 3
    BOOL skip = GTK_IS_MENU_SHELL(w) || GTK_IS_WINDOW(w);
#else
    BOOL skip = GTK_IS_POPOVER(w) || GTK_IS_WINDOW(w);
#endif
    if (!skip) {
        _cr_gtk_set_focusable(w, focusable);
        for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) _cr_set_subtree_focusable(c, focusable);
    }
}

static BOOL _cr_view_is_push_control(NSView *view) {
    return [view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSPopUpButton class]] ||
           [view isKindOfClass:[NSSegmentedControl class]] || [view isKindOfClass:[NSSlider class]] ||
           [view isKindOfClass:[NSColorWell class]];
}

/* Called for the widget of a view when it is made: a push control which does not opt in is not focusable (by a click,
   nor by Tab) */
void _CRViewApplyFocusPolicy(NSView *view, GtkWidget *widget) {
    if (!widget || _CRViewAcceptsFocusByItself(view)) return;
    if (_cr_view_is_push_control(view)) {
        g_object_set_data(G_OBJECT(widget), "cr-no-focus", GINT_TO_POINTER(2)); /* the widget and what is inside it */
        _cr_set_subtree_focusable(widget, FALSE);
    }
#if CR_GTK == 4
    /* GTK 4 puts every focusable widget in the Tab chain (GTK 3's view widgets have their own, see CRViewWidget.m) */
    else if (_cr_view_widget_is_view(widget)) {
        g_object_set_data(G_OBJECT(widget), "cr-no-focus", GINT_TO_POINTER(1)); /* the widget only */
        _cr_gtk_set_focusable(widget, FALSE);
    }
#endif
}

/* The program makes a view the first responder: a widget which is not focusable for the user takes the focus anyway */
void _CRGrabViewFocus(GtkWidget *widget) {
    int mode = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(widget), "cr-no-focus"));
    if (mode == 2) _cr_set_subtree_focusable(widget, TRUE);
    else if (mode == 1) _cr_gtk_set_focusable(widget, TRUE);
    gtk_widget_grab_focus(widget);
    if (mode == 2) _cr_set_subtree_focusable(widget, FALSE);
    else if (mode == 1) _cr_gtk_set_focusable(widget, FALSE);
}

gboolean _cr_view_paint_needed(GtkWidget *widget, int w, int h) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    NSView *layerView = self->objc_container ? (__bridge NSView *)self->objc_container : nil;
    CALayer *rootLayer = layerView ? layerView.layer : nil;
    return (self->objc_container && (self->has_draw || rootLayer) && w > 0 && h > 0) ? TRUE : FALSE;
}

void _cr_view_paint(GtkWidget *widget, cairo_t *cr, int w, int h) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    NSView *layerView = self->objc_container ? (__bridge NSView *)self->objc_container : nil;
    CALayer *rootLayer = layerView ? layerView.layer : nil;
    if (self->objc_container) {
        NSView *view = (__bridge NSView *)self->objc_container;
        if (rootLayer && getenv("APEKITTEN_DEBUG_LAYERS")) {
            fprintf(stderr, "layer paint %s %dx%d sublayers=%lu\n", class_getName(object_getClass(view)), w, h,
                    (unsigned long)rootLayer.sublayers.count);
        }
        if (rootLayer) {
            /* the layer tree first, what drawRect: draws goes on top of it */
            BOOL wasPainting = _cr_layer_painting;
            _cr_layer_painting = YES;
            /* the root layer is as big as its view, which layout code of the program reads */
            if ((int)rootLayer.bounds.size.width != w || (int)rootLayer.bounds.size.height != h) {
                rootLayer.frame = CGRectMake(0, 0, w, h);
                rootLayer.bounds = CGRectMake(0, 0, w, h);
            }
            [view layout]; /* views set up their layers (colours, frames) here */
            id<CALayerDelegate> del = rootLayer.delegate;
            if ([del respondsToSelector:@selector(layoutSublayersOfLayer:)]) {
                [del layoutSublayersOfLayer:rootLayer];
            }
            cairo_save(cr);
            if (![view isFlipped]) {
                cairo_translate(cr, 0, h);
                cairo_scale(cr, 1, -1);
            }
            _cr_paint_layer(rootLayer, cr, CGRectMake(0, 0, w, h), 0);
            cairo_restore(cr);
            _cr_layer_painting = wasPainting;
        }
        if (self->has_draw) {
            _CRGraphicsContextPushCairo(cr, (CGFloat)h, [view isFlipped]);
            [view drawRect:NSMakeRect(0.0, 0.0, (CGFloat)w, (CGFloat)h)];
            _CRGraphicsContextPop();
        }
    }
}

/* --- Points and widgets of a view, in GTK's terms --- */

@implementation NSView (CRGtkGeometry)

/* The window a widget is in, found through its GTK root, for views that are not linked as subviews (tab pages) */
extern NSWindow *_cr_window_for_widget(GtkWidget *widget);

/* A point in this widget's GTK space (top left origin), as the position of a mouse event, in window space */
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y {
    GtkWidget *w = _gtkWidget;
    NSView *content = self.window.contentView;
    GtkWidget *root = content ? [content _gtkWidget] : NULL;
    double outX, outY;
    if (w && root && _cr_gtk_translate_point(w, root, x, y, &outX, &outY)) {
        return NSMakePoint(outX, (CGFloat)_cr_gtk_height(root) - outY);
    }
    return NSMakePoint(x, (w ? (double)_cr_gtk_height(w) : 0.0) - y);
}

/* A point in this view's space, in the GTK space of this view's widget */
- (NSPoint)_gtkPointFromViewPoint:(NSPoint)p {
    if ([self isFlipped] || !_gtkWidget) return p;
    return NSMakePoint(p.x, (CGFloat)_cr_gtk_height(_gtkWidget) - p.y);
}

- (NSView *)_deepestViewContainingGtkWidget:(GtkWidget *)target {
    if (!target) return nil;
    for (NSView *sv in _subviews) {
        NSView *found = [sv _deepestViewContainingGtkWidget:target];
        if (found) return found;
    }
    if (_gtkWidget && (target == _gtkWidget || gtk_widget_is_ancestor(target, _gtkWidget))) {
        return self;
    }
    return nil;
}

@end

@implementation _CRAutoLayoutContainerView
@end

/* --- NSControl & NSSlider --- */

@implementation NSControl

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _enabled = YES;
    }
    return self;
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    if (_gtkWidget) {
        gtk_widget_set_sensitive(_gtkWidget, enabled ? TRUE : FALSE);
    }
}

/* A control's font is a CSS rule of its own on its widget (family when it is not the system font, absolute size,
   bold or normal). CSS font properties are inherited, so it reaches whatever text the widget shows: a label, the
   text of an entry, the label inside a button, however GTK builds them and whenever they are replaced. Without a
   font the rule is removed and the widget has the application default (13 px). */
static void _cr_widget_apply_font(GtkWidget *w, NSFont *font) {
    if (!w) return;
    GtkStyleContext *sc = gtk_widget_get_style_context(w);
    GtkCssProvider *old = (GtkCssProvider *)g_object_get_data(G_OBJECT(w), "cr-font-provider");
    if (old) {
        gtk_style_context_remove_provider(sc, GTK_STYLE_PROVIDER(old));
        g_object_set_data(G_OBJECT(w), "cr-font-provider", NULL); /* releases the provider */
    }
    if (!font) return;
    GString *css = g_string_new("* { ");
    NSString *family = font.fontName;
    if (family.length > 0 && ![family isEqualToString:_CRSystemFontFamily()]) {
        /* a family name is data: keep quotes and backslashes out of the rule */
        NSString *clean = [[family stringByReplacingOccurrencesOfString:@"\"" withString:@""]
                           stringByReplacingOccurrencesOfString:@"\\" withString:@""];
        g_string_append_printf(css, "font-family: \"%s\"; ", [clean UTF8String]);
    }
    g_string_append_printf(css, "font-size: %gpx; font-weight: %s; }", (double)font.pointSize,
                           font.isBold ? "bold" : "normal");
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css->str);
    g_string_free(css, TRUE);
    gtk_style_context_add_provider(sc, GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    g_object_set_data_full(G_OBJECT(w), "cr-font-provider", provider, g_object_unref);
}

- (void)_applyFont {
    _cr_widget_apply_font(_gtkWidget, _font);
    if (_gtkWidget) gtk_widget_queue_resize(_gtkWidget);
}

- (void)setFont:(NSFont *)font {
    _font = font;
    [self _applyFont];
}

- (float)floatValue { return (float)self.doubleValue; }
- (void)setFloatValue:(float)floatValue { self.doubleValue = (double)floatValue; }
- (NSInteger)integerValue { return (NSInteger)self.doubleValue; }
- (void)setIntegerValue:(NSInteger)integerValue { self.doubleValue = (double)integerValue; }
- (int)intValue { return (int)self.doubleValue; }
- (void)setIntValue:(int)intValue { self.doubleValue = (double)intValue; }
- (void)sizeToFit {}

- (BOOL)sendAction:(SEL)action to:(id)target {
    if (!action) return NO;
    return [NSApp sendAction:action to:target from:self];
}

@end

static void _cr_slider_value_changed_cb(GtkRange *range, gpointer user_data) {
    (void)range;
    NSSlider *slider = (__bridge NSSlider *)user_data;
    id target = slider.target;
    SEL action = slider.action;
    if (target && action) {
        IMP imp = class_getMethodImplementation(object_getClass(target), action);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, action, slider);
        }
    }
}

@implementation NSSlider {
    double _minValue;
    double _maxValue;
    double _doubleValue;
    BOOL _updatingFromCode;
    BOOL _vertical;
}

+ (instancetype)sliderWithValue:(double)value
                       minValue:(double)minValue
                       maxValue:(double)maxValue
                         target:(id)target
                         action:(SEL)action {
    NSSlider *s = [[self alloc] initWithFrame:NSZeroRect];
    s.minValue = minValue;
    s.maxValue = maxValue;
    s.doubleValue = value;
    s.target = target;
    s.action = action;
    return s;
}

/* A GtkScale changes its value on scroll by itself, an AppKit slider does not. This controller runs first
   and takes the scroll events away from the scale; they go to scrollWheel:, so a subclass (the volume bar)
   that implements scrolling still gets them, with AppKit's sign (positive Y is up). */
static gboolean _cr_slider_scroll_cb(GtkEventControllerScroll *ctrl, double dx, double dy, gpointer user_data) {
    (void)ctrl;
    NSSlider *slider = (__bridge NSSlider *)user_data;
    [slider scrollWheel:_CRMakeScrollEvent(dx, dy)];
    return TRUE;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0.0, 100.0, 1.0);
    gtk_scale_set_draw_value(GTK_SCALE(scale), FALSE);
    gtk_widget_set_hexpand(scale, TRUE);
    GtkEventController *scroll = _cr_gtk_add_scroll(scale, GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES, GTK_PHASE_CAPTURE);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_slider_scroll_cb), (__bridge void *)self);
    g_signal_connect(scale, "value-changed", G_CALLBACK(_cr_slider_value_changed_cb), (__bridge void *)self);
    return scale;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _minValue = 0.0;
        _maxValue = 100.0;
        _doubleValue = 0.0;
    }
    return self;
}

- (BOOL)isVertical { return _vertical; }

/* A vertical slider has its maximum at the top (a GtkScale's minimum is at the top, so it is inverted) */
- (void)setVertical:(BOOL)vertical {
    _vertical = vertical;
    if (!_gtkWidget) return;
    gtk_orientable_set_orientation(GTK_ORIENTABLE(_gtkWidget),
                                   vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL);
    gtk_range_set_inverted(GTK_RANGE(_gtkWidget), vertical ? TRUE : FALSE);
    gtk_widget_set_hexpand(_gtkWidget, vertical ? FALSE : TRUE);
    gtk_widget_set_vexpand(_gtkWidget, vertical ? TRUE : FALSE);
    gtk_widget_queue_resize(_gtkWidget);
}

- (void)_syncRange {
    if (!_gtkWidget) return;
    double lo = _minValue;
    double hi = _maxValue > _minValue ? _maxValue : (_minValue + 1.0);
    _updatingFromCode = YES;
    g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
    gtk_range_set_range(GTK_RANGE(_gtkWidget), lo, hi);
    gtk_range_set_value(GTK_RANGE(_gtkWidget), _doubleValue);
    g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
    _updatingFromCode = NO;
}

- (double)minValue { return _minValue; }
- (void)setMinValue:(double)minValue { _minValue = minValue; [self _syncRange]; }
- (double)maxValue { return _maxValue; }
- (void)setMaxValue:(double)maxValue { _maxValue = maxValue; [self _syncRange]; }

- (double)doubleValue {
    if (_gtkWidget && !_updatingFromCode) {
        return gtk_range_get_value(GTK_RANGE(_gtkWidget));
    }
    return _doubleValue;
}

- (void)setDoubleValue:(double)doubleValue {
    _doubleValue = doubleValue;
    if (_gtkWidget) {
        _updatingFromCode = YES;
        g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
        gtk_range_set_value(GTK_RANGE(_gtkWidget), doubleValue);
        g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
        _updatingFromCode = NO;
    }
}

@end

/* The window's outer frame view (contentView.superview), wrapping _rootBox so coordinate conversions
   and hitTest: through window.contentView.superview work as in AppKit */
@interface _CRWindowFrameView : NSView
- (instancetype)initWithRootBox:(GtkWidget *)rootBox window:(NSWindow *)window;
@end

@implementation _CRWindowFrameView
- (GtkWidget *)_createGtkWidget { return NULL; }
- (instancetype)initWithRootBox:(GtkWidget *)rootBox window:(NSWindow *)window {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _gtkWidget = rootBox ? GTK_WIDGET(g_object_ref(rootBox)) : NULL;
        _window = window;
    }
    return self;
}
@end

/* --- NSWindow (GTK4 GtkWindow) --- */

/* One -beginSheet:completionHandler: which has not ended yet */
@interface _CRSheetEntry : NSObject
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) void (^handler)(NSModalResponse);
@end

@implementation _CRSheetEntry
@end

@interface NSWindow () {
@public
    GtkWidget *_gtkWindow;
    GtkWidget *_rootBox;
    GtkWidget *_menuBarWidget;
    GtkWidget *_toolbarWidget;
    GtkWidget *_contentWidget;
    NSString *_title;
    NSView *_frameView;
    NSView *_contentView;
    NSToolbar *_toolbar;
    NSMutableArray *_toolbarItems;
    __weak NSResponder *_firstResponderView;
    NSSize _minSize;
    NSSize _wantedContentSize; /* the content area the program asked for; the menu bar and toolbar come on top */
    BOOL _countedOpen;
    BOOL _sendEventForwardedToSuper;
    BOOL _cursorRectsDisabled;
    BOOL _changingFirstResponder;
    BOOL _focusSettling;           /* GTK 4: the window has just been mapped, GTK's focus changes do not reach the first responder */
    BOOL _menuFocusActive;         /* the GTK focus is in (or was just in) a menu popover: the first responder is kept */
    BOOL _keyNotified;             /* the last key window state the notifications told */
    BOOL _responderChosen;         /* -makeFirstResponder: was called (initialFirstResponder then does not apply) */
    BOOL _initialResponderDone;    /* initialFirstResponder was applied at the first show */
    CGFloat _backingScaleOverride; /* tests: the scale this window reports (0: the real one) */
    CGFloat _lastBackingScale;     /* the scale the observers were last told of (0: not asked yet) */
    /* Sheets of this window: the first one is attached, the others wait for their turn */
    NSMutableArray<_CRSheetEntry *> *_sheets;
    __weak NSWindow *_sheetParent; /* set while this window is attached to another one as its sheet */
    BOOL _ownsSheetGroup;          /* this window made the GTK window group which keeps its sheet's modality to itself */
}
- (BOOL)_hasSheet:(NSWindow *)sheetWindow;
- (void)_presentSheet;
- (void)_detachSheet:(NSWindow *)sheetWindow;
- (void)_endAllSheets;
- (void)_dismissAsSheet;
- (void)_setFirstResponderInternal:(NSResponder *)responder;
- (void)_backingScaleMayHaveChanged;
- (void)_rebuildChrome;
- (void)_rebuildMenuBar;
- (void)_applyToolbarVisibility;
- (CGFloat)_chromeHeight;
- (void)_applyWantedContentSize;
- (GtkWidget *)_gtkWindowWidget;
@end

/* The windows that exist, not retained, so a change to the main menu can reach every menu bar */
#define CR_MAX_WINDOWS 256
static __unsafe_unretained NSWindow *g_windows[CR_MAX_WINDOWS];
static int g_windowCount;
/* The window that carries the main menu */
static __unsafe_unretained NSWindow *g_menuWindow;
/* The window most recently shown: where actions go when no window is the key one */
static __unsafe_unretained NSWindow *g_lastKeyWindow;

static void _cr_window_registry_add(NSWindow *w) {
    if (g_windowCount < CR_MAX_WINDOWS) g_windows[g_windowCount++] = w;
}

static void _cr_window_registry_remove(NSWindow *w) {
    if (g_menuWindow == w) g_menuWindow = nil;
    if (g_lastKeyWindow == w) g_lastKeyWindow = nil;
    for (int i = 0; i < g_windowCount; i++) {
        if (g_windows[i] == w) {
            for (int j = i + 1; j < g_windowCount; j++) g_windows[j - 1] = g_windows[j]; /* keep the order */
            g_windowCount--;
            return;
        }
    }
}

void _CRWindowToolbarsChanged(void) {
    for (int i = 0; i < g_windowCount; i++) {
        [g_windows[i] _applyToolbarVisibility];
    }
}

NSWindow *_CRActiveWindow(void) {
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] isKeyWindow]) return g_windows[i];
    }
    return g_lastKeyWindow ?: g_menuWindow;
}

/* The window which has this one as a sheet, attached or waiting: for -[NSApp endSheet:], which names no parent */
NSWindow *_CRSheetParent(NSWindow *sheetWindow) {
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] _hasSheet:sheetWindow]) return g_windows[i];
    }
    return nil;
}

NSWindow *_cr_window_for_widget(GtkWidget *widget) {
    GtkWidget *root = widget ? _cr_gtk_toplevel(widget) : NULL;
    if (!root) return nil;
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] _gtkWindowWidget] == root) return g_windows[i];
    }
    return nil;
}

void _CRMenuBarsNeedRebuild(void) {
    for (int i = 0; i < g_windowCount; i++) {
        [g_windows[i] _rebuildMenuBar];
    }
}

static void _cr_window_destroy_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    win->_gtkWindow = NULL;
    win->_rootBox = NULL;
    win->_menuBarWidget = NULL;
    win->_toolbarWidget = NULL;
    win->_contentWidget = NULL;
    if (win->_countedOpen) {
        win->_countedOpen = NO;
        _CRAppWindowClosed();
    }
}

/* The close button of the title bar: ask the delegate, then hide. Returning TRUE stops GTK from destroying it. */
static gboolean _cr_window_close_request_cb(GtkWindow *window, gpointer user_data) {
    (void)window;
    NSWindow *win = (__bridge NSWindow *)user_data;
    [win performClose:nil];
    return TRUE;
}

extern void _CRApplyThemeClass(GtkWidget *window);

/* Input to the window: GTK 4 calls the shared dispatch functions (_CREvents.h) from controllers of the toplevel
   (below), GTK 3 from its input router (gtk3/CRInput.m). */

#if CR_GTK == 4
static gboolean _cr_window_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
    NSWindow *window = (__bridge NSWindow *)user_data;
    CRKey key = _CRKeyFromGdk(keyval);
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(window, key, keycode, flags, YES);
        return FALSE;
    }
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
    return _CRWindowKeyPressed(window, focus, key, keycode, flags) ? TRUE : FALSE;
}

static void _cr_window_key_released_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state,
                                       gpointer user_data) {
    (void)c;
    _CRWindowFlagsChanged((__bridge NSWindow *)user_data, _CRKeyFromGdk(keyval), keycode,
                          _CRModifierFlagsFromGdk(state), NO);
}

static void _cr_window_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    NSWindow *win = (__bridge NSWindow *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    NSPoint point;
    GtkWidget *contentWidget = win->_contentView ? [win->_contentView _gtkWidget] : NULL;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (win->_gtkWindow && contentWidget && gtk_widget_compute_point(win->_gtkWindow, contentWidget, &in, &out)) {
        point = NSMakePoint(out.x, (CGFloat)gtk_widget_get_height(contentWidget) - out.y);
    } else {
        int wh = win->_gtkWindow ? gtk_widget_get_height(win->_gtkWindow) : 0;
        point = NSMakePoint(x, (CGFloat)wh - y);
    }
    if (!_CRWindowSendMouseDown(win, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)), point)) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    }
}
#endif

/* The window became or stopped being the active one: tell observers (views draw active/inactive colours) */
static void _cr_window_active_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow) return;
    BOOL active = gtk_window_is_active(GTK_WINDOW(object)) ? YES : NO;
    if (active == win->_keyNotified) return; /* GTK notifies on every change of the property: tell only what changed */
    win->_keyNotified = active;
    if (active) g_lastKeyWindow = win;
    NSNotification *note = [NSNotification notificationWithName:active ? NSWindowDidBecomeKeyNotification
                                                                       : NSWindowDidResignKeyNotification
                                                          object:win];
    /* the delegate hears of it as in AppKit, before the observers */
    id delegate = win.delegate;
    SEL selector = active ? @selector(windowDidBecomeKey:) : @selector(windowDidResignKey:);
    if ([delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:note.name object:win];
}

/* "notify::scale-factor" of the toplevel (both GTK versions emit it when the window gets another scale factor, for
   instance on another monitor) */
static void _cr_window_scale_factor_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)object;
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && win->_gtkWindow) [win _backingScaleMayHaveChanged];
}

/* The first responder follows the GTK focus (the NSView whose widget, or a widget inside it, has the focus), on both
   backends. The new first responder is not told twice: -makeFirstResponder: sets _changingFirstResponder while it
   moves the focus itself. */
static void _cr_window_focus_changed(NSWindow *win, GtkWidget *focus) {
    NSView *target = (focus && win->_contentView) ? [win->_contentView _deepestViewContainingGtkWidget:focus] : nil;
    [win _setFirstResponderInternal:target];
}

#if CR_GTK == 3
/* "set-focus" (connected with _after: the focus has moved when it runs; GTK 3 has no focus-widget property) */
static void _cr_window_set_focus_cb(GtkWindow *window, GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow || win->_changingFirstResponder) return;
    _cr_window_focus_changed(win, gtk_window_get_focus(window));
}
#endif

#if CR_GTK == 4
/* The menus (popovers) which take the focus while they are open. On GTK 3 there is nothing of this: a menu is a window
   of its own which grabs the pointer, and the focus of the window stays where it was. */
static BOOL _cr_focus_is_in_menu_popover(GtkWidget *focus);

static void _cr_window_focus_widget_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow || win->_changingFirstResponder) return;
    if (win->_focusSettling) return; /* GTK is still moving the focus about while it maps the window */
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(object));
    /* A menu (a context menu, the list of a popup button, the context menu of a text field) takes the GTK keyboard
     * focus while it is open, and GTK puts it somewhere else when the menu closes. AppKit's menus do not touch the
     * first responder, so while one is open the window keeps the responder it had, and when the last one has closed
     * the GTK focus is moved back to it (_cr_menu_popover_unmap_hook). */
    if (_cr_focus_is_in_menu_popover(focus)) {
        win->_menuFocusActive = YES;
        return;
    }
    if (win->_menuFocusActive) return;
    _cr_window_focus_changed(win, focus);
}

/* A GtkPopover that is a menu of the window: not an NSPopover (its contents are views, which can be first responder)
 * and not inside one (the list of a popup button in a popover is left to the popover's own focus handling) */
static BOOL _cr_popover_is_window_menu(GtkWidget *popover) {
    if (!GTK_IS_POPOVER(popover) || g_object_get_data(G_OBJECT(popover), "cr-nspopover")) return NO;
    for (GtkWidget *w = gtk_widget_get_parent(popover); w; w = gtk_widget_get_parent(w)) {
        if (g_object_get_data(G_OBJECT(w), "cr-nspopover")) return NO;
    }
    return YES;
}

static BOOL _cr_focus_is_in_menu_popover(GtkWidget *focus) {
    for (GtkWidget *w = focus; w; w = gtk_widget_get_parent(w)) {
        if (GTK_IS_POPOVER(w)) return _cr_popover_is_window_menu(w);
    }
    return NO;
}

static void _cr_release_cb(gpointer data) {
    if (data) (void)(__bridge_transfer id)data;
}

static gboolean _cr_menu_focus_restore_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    if (!win->_menuFocusActive) return G_SOURCE_REMOVE;
    win->_menuFocusActive = NO;
    if (!win->_gtkWindow) return G_SOURCE_REMOVE;
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(win->_gtkWindow));
    if (_cr_focus_is_in_menu_popover(focus)) {
        /* another menu is open: wait for it */
        win->_menuFocusActive = YES;
        return G_SOURCE_REMOVE;
    }
    NSResponder *responder = win->_firstResponderView;
    GtkWidget *w = [responder isKindOfClass:[NSView class]] ? [(NSView *)responder _gtkWidget] : NULL;
    if (w && w != focus && gtk_widget_get_mapped(w)) {
        win->_changingFirstResponder = YES;
        _CRGrabViewFocus(w);
        win->_changingFirstResponder = NO;
    } else if (!w && focus) {
        /* no responder: nothing to give the focus back to, follow GTK */
        NSView *target = win->_contentView ? [win->_contentView _deepestViewContainingGtkWidget:focus] : nil;
        [win _setFirstResponderInternal:target];
    }
    return G_SOURCE_REMOVE;
}

static gboolean _cr_menu_popover_unmap_hook(GSignalInvocationHint *hint, guint n_values, const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!GTK_IS_WIDGET(object) || !_cr_popover_is_window_menu(GTK_WIDGET(object))) return TRUE;
    NSWindow *win = _cr_window_for_widget(GTK_WIDGET(object));
    if (win && win->_menuFocusActive) {
        /* after GTK has moved the focus out of the closing menu */
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_menu_focus_restore_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
    return TRUE; /* keep the hook */
}
#endif

#if CR_GTK == 4
/* GTK 4 clears the focus while it maps a window for the first time and then picks a widget of its own, which would
   replace the first responder chosen before the window was shown. After the mapping has settled the GTK focus is put
   back on the first responder's widget; until then GTK's focus changes are not passed on to the first responder. */
static gboolean _cr_window_focus_settled_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    if (!win->_gtkWindow) return G_SOURCE_REMOVE;
    win->_focusSettling = NO;
    NSView *view = [win->_firstResponderView isKindOfClass:[NSView class]] ? (NSView *)win->_firstResponderView : nil;
    GtkWidget *w = (view && view.window == win) ? [view _gtkWidget] : NULL;
    if (w && !_cr_gtk_focus_within(w)) {
        win->_changingFirstResponder = YES;
        _CRGrabViewFocus(w);
        win->_changingFirstResponder = NO;
    } else if (!win->_firstResponderView) {
        _cr_window_focus_changed(win, gtk_window_get_focus(GTK_WINDOW(win->_gtkWindow))); /* none chosen: follow GTK */
    }
    return G_SOURCE_REMOVE;
}
#endif

static void _cr_window_map_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
#if CR_GTK == 4
    if (!win->_focusSettling) {
        win->_focusSettling = YES;
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_window_focus_settled_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
#endif
    [win _applyWantedContentSize];
    /* the first time the window is shown, the view the program named gets the focus, unless it chose one itself */
    if (!win->_initialResponderDone) {
        win->_initialResponderDone = YES;
        NSView *initial = win.initialFirstResponder;
        if (initial && !win->_responderChosen && initial.window == win) [win makeFirstResponder:initial];
    }
}

@implementation NSWindow

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag {
    (void)backingStoreType;
    (void)flag;

    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
#if CR_GTK == 4
        static gulong menuUnmapHook = 0;
        if (!menuUnmapHook) {
            /* the signals of GtkWidget exist only once its class is initialised, which happens with the first widget
               (the lookup found nothing before the first window and GLib logged a CRITICAL) */
            g_type_class_ref(GTK_TYPE_WIDGET);
            menuUnmapHook = g_signal_add_emission_hook(g_signal_lookup("unmap", GTK_TYPE_WIDGET), 0,
                                                       _cr_menu_popover_unmap_hook, NULL, NULL);
        }
#endif
        _toolbarItems = [NSMutableArray array];
        _cr_window_registry_add(self);
        _gtkWindow = _cr_gtk_window_new();
        if (_gtkWindow) {
            _CRApplyThemeClass(_gtkWindow);
            _wantedContentSize = contentRect.size;
            gtk_window_set_default_size(GTK_WINDOW(_gtkWindow),
                                        (gint)contentRect.size.width,
                                        (gint)contentRect.size.height);
            gtk_window_set_resizable(GTK_WINDOW(_gtkWindow),
                                     (style & NSWindowStyleMaskResizable) ? TRUE : FALSE);
            g_signal_connect(_gtkWindow, "notify::is-active", G_CALLBACK(_cr_window_active_cb), (__bridge void *)self);
            g_signal_connect(_gtkWindow, "notify::scale-factor", G_CALLBACK(_cr_window_scale_factor_cb), (__bridge void *)self);
            _lastBackingScale = [self backingScaleFactor];
#if CR_GTK == 4
            g_signal_connect(_gtkWindow, "notify::focus-widget", G_CALLBACK(_cr_window_focus_widget_cb), (__bridge void *)self);
            GtkEventController *keyEquivalents = gtk_event_controller_key_new();
            gtk_event_controller_set_propagation_phase(keyEquivalents, GTK_PHASE_CAPTURE);
            g_signal_connect(keyEquivalents, "key-pressed", G_CALLBACK(_cr_window_key_cb), (__bridge void *)self);
            g_signal_connect(keyEquivalents, "key-released", G_CALLBACK(_cr_window_key_released_cb), (__bridge void *)self);
            gtk_widget_add_controller(_gtkWindow, keyEquivalents);

            GtkGesture *winClick = gtk_gesture_click_new();
            gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(winClick), 0);
            gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(winClick), GTK_PHASE_CAPTURE);
            g_signal_connect(winClick, "pressed", G_CALLBACK(_cr_window_pressed_cb), (__bridge void *)self);
            gtk_widget_add_controller(_gtkWindow, GTK_EVENT_CONTROLLER(winClick));
#else
            /* One input router on the toplevel: mouse, scroll and keys for the views, the key equivalents, the Escape
               and Return buttons and -sendEvent: for presses (gtk3/CRInput.m). The first responder follows the GTK
               focus through "set-focus" (after GTK has moved it). */
            _cr_input_install_window(_gtkWindow, (__bridge void *)self);
            g_signal_connect_after(_gtkWindow, "set-focus", G_CALLBACK(_cr_window_set_focus_cb), (__bridge void *)self);
#endif

            g_signal_connect(_gtkWindow, "destroy", G_CALLBACK(_cr_window_destroy_cb), (__bridge void *)self);
            _cr_gtk_window_connect_close(_gtkWindow, _cr_window_close_request_cb, (__bridge void *)self);
            g_signal_connect(_gtkWindow, "map", G_CALLBACK(_cr_window_map_cb), (__bridge void *)self);

            _rootBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
            _cr_gtk_set_child(_gtkWindow, _rootBox);
            _frameView = [[_CRWindowFrameView alloc] initWithRootBox:_rootBox window:self];

            _CRAutoLayoutContainerView *defaultContent = [[_CRAutoLayoutContainerView alloc] initWithFrame:contentRect];
            self.contentView = defaultContent;
        }
    }
    return self;
}

- (void)dealloc {
    for (_CRSheetEntry *entry in _sheets) {
        if (entry.window->_gtkWindow && entry == _sheets.firstObject) [self _detachSheet:entry.window];
    }
    _cr_window_registry_remove(self);
    _changingFirstResponder = YES;
    _firstResponderView = nil;
    if (_gtkWindow) {
        GtkWidget *win = _gtkWindow;
        _gtkWindow = NULL;
        _CRDisconnectWidgetSignals(win, (__bridge void *)self);
#if CR_GTK == 3
        /* a menu of the bar that is still open when the window goes (SIGTERM, the program quits) must be closed
           first, else GTK 3 reaches for the window of a menu that is already gone: "GTK_IS_WINDOW (window)" CRITICAL */
        if (_menuBarWidget) gtk_menu_shell_cancel(GTK_MENU_SHELL(_menuBarWidget));
#endif
        _cr_gtk_window_destroy(win);
    }
}

- (GtkWidget *)_gtkWindowWidget { return _gtkWindow; }

/* Replaces only the menu bar, after the main menu changed */
- (void)_rebuildMenuBar {
    if (!_gtkWindow || !_rootBox) return;
    if (_menuBarWidget) {
        _cr_gtk_box_remove(_rootBox, _menuBarWidget);
        _menuBarWidget = NULL;
    }
    /* The main menu belongs to the program's first window. The other windows (Preferences, dialogs) have none:
       a menu bar on each of them is not what a Mac program looks like. */
    if (g_menuWindow == self && NSApp && NSApp.mainMenu) {
        _menuBarWidget = _CRMenuCreateMenuBarWidget(NSApp.mainMenu, _gtkWindow);
        if (_menuBarWidget) _cr_gtk_box_prepend(_rootBox, _menuBarWidget);
    }
}

/* The height of what ApeKitten puts above the content inside the GTK window: the menu bar and the toolbar */
- (CGFloat)_chromeHeight {
    CGFloat total = 0.0;
    GtkWidget *parts[2] = { _menuBarWidget, _toolbarWidget };
    for (int i = 0; i < 2; i++) {
        if (!parts[i]) continue;
        int minimum = 0;
        _cr_gtk_measure(parts[i], GTK_ORIENTATION_VERTICAL, -1, &minimum, NULL);
        total += (CGFloat)minimum;
    }
    return total;
}

/* AppKit sizes a window by its content area; GTK sizes it with the chrome included.
   GTK4 automatically enforces the content view's Cassowary minimum size as a floor. */
- (void)_applyWantedContentSize {
    if (!_gtkWindow || _wantedContentSize.width <= 0.0 || _wantedContentSize.height <= 0.0) return;
    _cr_gtk_window_set_size(_gtkWindow, (gint)_wantedContentSize.width,
                            (gint)(_wantedContentSize.height + [self _chromeHeight]));
}

- (void)_rebuildChrome {
    if (!_gtkWindow || !_rootBox) return;

    /* taking the content widget out of the window drops GTK's focus (GTK 4 sets it to nothing and notifies), and a
       window which is not shown yet picks its own when it is: the first responder is kept, and the focus put back on
       its widget when the content is in again */
    NSResponder *keepResponder = _firstResponderView;
    BOOL wasChanging = _changingFirstResponder;
    _changingFirstResponder = YES;
    if (_menuBarWidget) {
        _cr_gtk_box_remove(_rootBox, _menuBarWidget);
        _menuBarWidget = NULL;
    }
    if (_toolbarWidget) {
        _cr_gtk_box_remove(_rootBox, _toolbarWidget);
        _toolbarWidget = NULL;
    }
    if (_contentWidget) {
        _cr_gtk_box_remove(_rootBox, _contentWidget);
        _contentWidget = NULL;
    }

    if (g_menuWindow == self && NSApp && NSApp.mainMenu) {
        _menuBarWidget = _CRMenuCreateMenuBarWidget(NSApp.mainMenu, _gtkWindow);
        if (_menuBarWidget) {
            _cr_gtk_box_append(_rootBox, _menuBarWidget);
        }
    }

    [_toolbarItems removeAllObjects];
    if (_toolbar) {
        _toolbarWidget = _CRToolbarCreateWidget(_toolbar, _toolbarItems);
        if (_toolbarWidget) {
            _cr_gtk_set_visible(_toolbarWidget, _toolbar.visible ? TRUE : FALSE);
            _cr_gtk_box_append(_rootBox, _toolbarWidget);
        }
    }

    if (_contentView) {
        _contentWidget = [_contentView _gtkWidget];
        if (_contentWidget) {
            gtk_widget_set_hexpand(_contentWidget, TRUE);
            gtk_widget_set_vexpand(_contentWidget, TRUE);
            _cr_gtk_box_append(_rootBox, _contentWidget);
        }
    }
    [self _applyWantedContentSize];
    _changingFirstResponder = wasChanging;
    if (keepResponder) {
        NSView *view = [keepResponder isKindOfClass:[NSView class]] ? (NSView *)keepResponder : nil;
        GtkWidget *w = (view && view.window == self) ? [view _gtkWidget] : NULL;
        if (w) {
            _changingFirstResponder = YES;
            _CRGrabViewFocus(w);
            _changingFirstResponder = wasChanging;
        } else {
            [self _setFirstResponderInternal:nil]; /* its view is not in the window any more */
        }
    }
}

/* View > Show Toolbar / Hide Toolbar */
- (void)toggleToolbarShown:(id)sender {
    (void)sender;
    if (_toolbar) _toolbar.visible = !_toolbar.visible;
}

/* The title of the View menu's item says what it does now, as AppKit does for this window action */
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(toggleToolbarShown:)) {
        if (!_toolbar) return NO;
        menuItem.title = _toolbar.visible ? @"Hide Toolbar" : @"Show Toolbar";
    }
    return YES;
}

- (void)_applyToolbarVisibility {
    if (_toolbarWidget && _toolbar) {
        _cr_gtk_set_visible(_toolbarWidget, _toolbar.visible ? TRUE : FALSE);
        [self _applyWantedContentSize];
    }
}

- (NSString *)title { return _title; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    if (_gtkWindow && _title && !_sheetParent) {
        gtk_window_set_title(GTK_WINDOW(_gtkWindow), [_title UTF8String]);
    }
}

- (NSSize)minSize { return _minSize; }
- (void)setMinSize:(NSSize)minSize {
    _minSize = minSize;
    if (_gtkWindow) {
        gtk_widget_set_size_request(_gtkWindow, (gint)minSize.width, (gint)minSize.height);
    }
}

- (NSView *)contentView { return _contentView; }
- (void)setContentView:(NSView *)contentView {
    if (_contentView) {
        if (_contentView != contentView) _CRDropFocusInView(self, _contentView); /* the same view keeps its focus */
        if (_contentView.superview == _frameView) {
            [_contentView _setSuperview:nil];
        }
        [_contentView _setWindow:nil];
    }
    _contentView = contentView;
    if (_contentView) {
        [_contentView _setWindow:self];
        [_contentView _setSuperview:_frameView];
    }
    [self _rebuildChrome];
}

- (void)setContentViewController:(NSViewController *)contentViewController {
    _contentViewController = contentViewController;
    if (contentViewController && contentViewController.view) {
        self.contentView = contentViewController.view;
    }
}

- (NSRect)frame {
    int w = _gtkWindow ? _cr_gtk_width(_gtkWindow) : 0;
    int h = _gtkWindow ? _cr_gtk_height(_gtkWindow) : 0;
    return NSMakeRect(0, 0, w > 0 ? (CGFloat)w : _minSize.width, h > 0 ? (CGFloat)h : _minSize.height);
}

/* The scale factor of this window: the one the test asked for, else the one GTK gives the window (that of its
   monitor, it follows the window to another monitor), else that of the main screen */
- (CGFloat)backingScaleFactor {
    if (_backingScaleOverride > 0.0) return _backingScaleOverride;
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    if (_gtkWindow) return (CGFloat)_cr_gtk_widget_scale(_gtkWindow);
    return [[NSScreen mainScreen] backingScaleFactor];
}

/* The screen (monitor) the window is on, with the scale factor of the window */
- (NSScreen *)screen {
    return [NSScreen _screenForGtkWidget:_gtkWindow];
}

static void _cr_view_backing_changed(NSView *view) {
    [view viewDidChangeBackingProperties];
    [view setNeedsDisplay:YES];
    for (NSView *sub in [view subviews]) _cr_view_backing_changed(sub);
}

/* The scale factor may have changed: when it did, tell the delegate, the observers and the views, which draw again.
   The first call only remembers the scale. */
- (void)_backingScaleMayHaveChanged {
    CGFloat now = [self backingScaleFactor];
    CGFloat old = _lastBackingScale;
    _lastBackingScale = now;
    if (old <= 0.0 || old == now) return;
    NSNotification *note = [NSNotification notificationWithName:NSWindowDidChangeBackingPropertiesNotification
                                                         object:self
                                                       userInfo:@{ NSBackingPropertyOldScaleFactorKey : @(old) }];
    id delegate = self.delegate;
    SEL selector = @selector(windowDidChangeBackingProperties:);
    if ([delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:note.name object:self userInfo:note.userInfo];
    if (_contentView) _cr_view_backing_changed(_contentView);
}

- (void)_setBackingScaleFactorOverride:(CGFloat)scale {
    [self _backingScaleMayHaveChanged]; /* remember the scale before the change */
    _backingScaleOverride = scale > 0.0 ? scale : 0.0;
    [self _backingScaleMayHaveChanged];
}

- (NSWindow *)sheetParent {
    return _sheetParent;
}

- (BOOL)isVisible {
    return (_gtkWindow && gtk_widget_get_visible(_gtkWindow)) ? YES : NO;
}

- (void)setVisible:(BOOL)visible {
    [self setIsVisible:visible];
}

- (void)setIsVisible:(BOOL)isVisible {
    if (isVisible) {
        [self orderFront:nil];
    } else {
        [self orderOut:nil];
    }
}

- (void)makeKeyWindow {
    [self makeKeyAndOrderFront:nil];
}

- (instancetype)animator {
    return self;
}

- (NSUndoManager *)undoManager {
    static NSUndoManager *um = nil;
    if (!um) um = [[NSUndoManager alloc] init];
    return um;
}

- (id)contentLayoutGuide {
    NSLayoutGuide *g = [[NSLayoutGuide alloc] init];
    g.owningView = _contentView;
    return g;
}

- (void)orderFrontRegardless {
    [self makeKeyAndOrderFront:nil];
}

- (BOOL)_getPointerLocation:(NSPoint *)point {
    double x = 0, y = 0;
    GtkWidget *top = _gtkWindow;
    if (!top || !_cr_gtk_pointer_in_toplevel(top, &x, &y)) return NO;
    GtkWidget *root = _contentView ? [_contentView _gtkWidget] : NULL;
    double ox, oy;
    if (root && _cr_gtk_translate_point(top, root, x, y, &ox, &oy)) {
        *point = NSMakePoint(ox, (CGFloat)_cr_gtk_height(root) - oy);
    } else {
        *point = NSMakePoint(x, (CGFloat)_cr_gtk_height(top) - y);
    }
    return x >= 0 && y >= 0 && x < _cr_gtk_width(top) && y < _cr_gtk_height(top);
}

/* The view makes its cursor rects again the next time a pointer position asks for them (see NSView) */
- (void)invalidateCursorRectsForView:(NSView *)view {
    if (view) view->_cursorRectsValid = NO;
}

static void _cr_invalidate_cursor_rects_in(NSView *view) {
    view->_cursorRectsValid = NO;
    for (NSView *sub in view->_subviews) _cr_invalidate_cursor_rects_in(sub);
}

- (void)resetCursorRects {
    if (_contentView) _cr_invalidate_cursor_rects_in(_contentView);
}

- (void)disableCursorRects { _cursorRectsDisabled = YES; }
- (void)enableCursorRects { _cursorRectsDisabled = NO; }
- (BOOL)areCursorRectsEnabled { return !_cursorRectsDisabled; }

- (NSCursor *)_cursorRectCursorAtPoint:(NSPoint)point {
    if (_cursorRectsDisabled || !_contentView) return nil;
    return [_contentView _cursorAtPoint:point];
}

- (NSPoint)mouseLocationOutsideOfEventStream {
    NSPoint p = NSZeroPoint;
    [self _getPointerLocation:&p];
    return p;
}

- (NSPoint)convertPointFromScreen:(NSPoint)point {
    return point;
}

- (NSPoint)convertPointToScreen:(NSPoint)point {
    return point;
}

- (NSRect)convertRectFromScreen:(NSRect)rect {
    return rect;
}

- (NSRect)convertRectToScreen:(NSRect)rect {
    return rect;
}

- (NSRect)frameRectForContentRect:(NSRect)contentRect {
    /* The menu bar and toolbar are part of the frame, not of the content */
    NSRect frame = contentRect;
    frame.size.height += [self _chromeHeight];
    return frame;
}

- (NSRect)contentLayoutRect {
    return _contentView ? _contentView.bounds : self.frame;
}

- (NSWindow *)attachedSheet {
    NSWindow *sheetWindow = _sheets.firstObject.window;
    return sheetWindow && sheetWindow->_sheetParent == self ? sheetWindow : nil;
}
- (NSResponder *)firstResponder { return _firstResponderView ?: self; }

- (void)setFrame:(NSRect)frameRect display:(BOOL)displayFlag animate:(BOOL)animateFlag {
    (void)animateFlag;
    [self setFrame:frameRect display:displayFlag];
}

- (void)sendEvent:(NSEvent *)event {
    (void)event;
    _sendEventForwardedToSuper = YES;
}

/* Whether a subclass's -sendEvent: handed the event on to the one above (_CRWindowSendMouseDown) */
- (BOOL)_crSendEvent:(NSEvent *)event {
    BOOL previous = _sendEventForwardedToSuper;
    _sendEventForwardedToSuper = NO;
    [self sendEvent:event];
    BOOL forwarded = _sendEventForwardedToSuper;
    _sendEventForwardedToSuper = previous;
    return forwarded;
}
- (void)recalculateKeyViewLoop {}

/* The key view loop is GTK's focus chain (what Tab walks): the focus moves, and the first responder follows it */
- (void)selectNextKeyView:(id)sender {
    (void)sender;
    if (_gtkWindow) gtk_widget_child_focus(_gtkWindow, GTK_DIR_TAB_FORWARD);
}

- (void)selectPreviousKeyView:(id)sender {
    (void)sender;
    if (_gtkWindow) gtk_widget_child_focus(_gtkWindow, GTK_DIR_TAB_BACKWARD);
}
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask { return _CRNextEventMatchingMask(mask); }

- (BOOL)isKeyWindow {
    return (_gtkWindow && gtk_window_is_active(GTK_WINDOW(_gtkWindow))) ? YES : NO;
}

- (NSWindowOcclusionState)occlusionState {
    return [self isVisible] ? NSWindowOcclusionStateVisible : 0;
}

- (void)orderFront:(id)sender {
    [self makeKeyAndOrderFront:sender];
}

- (void)orderOut:(id)sender {
    (void)sender;
    if (_sheetParent) {
        /* A sheet which is hidden must not leave its parent blocked */
        [_sheetParent endSheet:self returnCode:NSModalResponseStop];
        return;
    }
    if (_gtkWindow) {
        gtk_widget_set_visible(_gtkWindow, FALSE);
    }
    if (g_menuWindow == self) g_menuWindow = nil; /* a hidden window gives up the menu bar */
}

- (void)setFrame:(NSRect)frameRect display:(BOOL)flag {
    (void)flag;
    if (_gtkWindow && frameRect.size.width > 0 && frameRect.size.height > 0) {
        /* A frame already includes the chrome (see frameRectForContentRect:) */
        _wantedContentSize = NSMakeSize(frameRect.size.width, frameRect.size.height - [self _chromeHeight]);
        _cr_gtk_window_set_size(_gtkWindow, (gint)frameRect.size.width, (gint)frameRect.size.height);
    }
}

- (void)setContentSize:(NSSize)size {
    if (_gtkWindow && size.width > 0 && size.height > 0) {
        _wantedContentSize = size;
        [self _applyWantedContentSize];
    }
}

/* Sheets, as in AppKit: -beginSheet: returns at once, the handler runs when the sheet is ended, with the code
   it was ended with. A sheet is modal to its parent only: the two get a GTK window group of their own, so the
   program's other windows stay usable. Where it appears is the window manager's choice (GTK 4 cannot move a
   window); being modal and transient, it is put over its parent. */
- (void)beginSheet:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler {
    if (!sheetWindow || sheetWindow == self) return;
    _CRSheetEntry *entry = [[_CRSheetEntry alloc] init];
    entry.window = sheetWindow;
    entry.handler = handler;
    if (!_sheets) _sheets = [NSMutableArray array];
    [_sheets addObject:entry];
    if (_sheets.count == 1) [self _presentSheet];
}

- (BOOL)_hasSheet:(NSWindow *)sheetWindow {
    for (_CRSheetEntry *entry in _sheets) {
        if (entry.window == sheetWindow) return YES;
    }
    return NO;
}

- (void)_presentSheet {
    NSWindow *sheetWindow = _sheets.firstObject.window;
    if (!sheetWindow) return;
    sheetWindow->_sheetParent = self;
    GtkWidget *sheet = sheetWindow->_gtkWindow;
    if (sheet && _gtkWindow) {
        if (!gtk_window_has_group(GTK_WINDOW(_gtkWindow))) {
            GtkWindowGroup *group = gtk_window_group_new();
            gtk_window_group_add_window(group, GTK_WINDOW(_gtkWindow));
            g_object_unref(group); /* its windows hold it */
            _ownsSheetGroup = YES;
        }
        gtk_window_group_add_window(gtk_window_get_group(GTK_WINDOW(_gtkWindow)), GTK_WINDOW(sheet));
        gtk_window_set_transient_for(GTK_WINDOW(sheet), GTK_WINDOW(_gtkWindow));
        gtk_window_set_modal(GTK_WINDOW(sheet), TRUE);
        gtk_window_set_title(GTK_WINDOW(sheet), ""); /* sheets show no title */
    }
    [sheetWindow makeKeyAndOrderFront:nil];
}

/* Takes the attached sheet off this window and hides it. Unlike -close, this posts no notification. */
- (void)_detachSheet:(NSWindow *)sheetWindow {
    sheetWindow->_sheetParent = nil;
    GtkWidget *sheet = sheetWindow->_gtkWindow;
    if (!sheet) return;
    gtk_window_set_modal(GTK_WINDOW(sheet), FALSE);
    gtk_widget_set_visible(sheet, FALSE);
    gtk_window_set_transient_for(GTK_WINDOW(sheet), NULL);
    if (gtk_window_has_group(GTK_WINDOW(sheet))) {
        gtk_window_group_remove_window(gtk_window_get_group(GTK_WINDOW(sheet)), GTK_WINDOW(sheet));
    }
    gtk_window_set_title(GTK_WINDOW(sheet), sheetWindow->_title ? [sheetWindow->_title UTF8String] : NULL);
    if (sheetWindow->_countedOpen) {
        sheetWindow->_countedOpen = NO;
        if (!_CRAppWindowClosed()) sheetWindow->_countedOpen = YES;
    }
    if (g_lastKeyWindow == sheetWindow) g_lastKeyWindow = self;
}

- (void)endSheet:(NSWindow *)sheetWindow {
    [self endSheet:sheetWindow returnCode:NSModalResponseStop];
}

- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSModalResponse)returnCode {
    NSUInteger index = 0;
    while (index < _sheets.count && _sheets[index].window != sheetWindow) index++;
    if (!sheetWindow || index >= _sheets.count) return;

    _CRSheetEntry *entry = _sheets[index];
    BOOL attached = index == 0 && sheetWindow->_sheetParent == self;
    if (attached) [sheetWindow _endAllSheets]; /* its own sheets go first */
    [_sheets removeObjectAtIndex:index];
    if (attached) {
        [self _detachSheet:sheetWindow];
        if (_sheets.count) {
            [self _presentSheet];
        } else {
            if (_ownsSheetGroup && _gtkWindow && gtk_window_has_group(GTK_WINDOW(_gtkWindow))) {
                gtk_window_group_remove_window(gtk_window_get_group(GTK_WINDOW(_gtkWindow)), GTK_WINDOW(_gtkWindow));
            }
            _ownsSheetGroup = NO;
            if (_gtkWindow && gtk_widget_get_visible(_gtkWindow)) gtk_window_present(GTK_WINDOW(_gtkWindow));
        }
    }
    if (entry.handler) entry.handler(returnCode);
}

/* The window goes away: its sheets end without an answer, the waiting ones first so that none gets attached */
- (void)_endAllSheets {
    NSArray<_CRSheetEntry *> *entries = [_sheets copy];
    for (NSUInteger i = entries.count; i > 0; i--) {
        [self endSheet:entries[i - 1].window returnCode:NSModalResponseStop];
    }
}

/* The user closes a sheet (Ctrl+W, the window manager's close): the same as pressing its Cancel button */
- (void)_dismissAsSheet {
    NSButton *cancel = _CRFindKeyButton(_contentView, @"\033");
    if (cancel) {
        if (cancel.enabled) [cancel performClick:nil];
        return;
    }
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowShouldClose:)] && ![delegate windowShouldClose:self]) return;
    [_sheetParent endSheet:self returnCode:NSModalResponseCancel];
}

- (NSButton *)standardWindowButton:(NSUInteger)b {
    (void)b;
    return nil;
}

- (NSToolbar *)toolbar { return _toolbar; }
- (void)setToolbar:(NSToolbar *)toolbar {
    _toolbar = toolbar;
    [self _rebuildChrome];
}

- (void)center {
    /* GTK4 lets the compositor/WM position windows */
}

- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    if (_gtkWindow) {
        /* The first main window shown carries the menu bar, until it is closed: then the next one shown takes it.
           Panels (utility windows) and sheets never do. */
        if (!g_menuWindow && !_sheetParent && ![self isKindOfClass:NSClassFromString(@"NSPanel")]) {
            g_menuWindow = self;
        }
        g_lastKeyWindow = self;
        [self _rebuildChrome];
        if (!_countedOpen) {
            _countedOpen = YES;
            _CRAppWindowOpened();
        }
        gtk_window_present(GTK_WINDOW(_gtkWindow));
    }
}

- (void)_setFirstResponderInternal:(NSResponder *)responder {
    if (responder == self) responder = nil;
    NSResponder *old = _firstResponderView;
    if (old == responder) return;
    _changingFirstResponder = YES;
    if (old && ![old resignFirstResponder]) {
        _changingFirstResponder = NO;
        return;
    }
    _firstResponderView = responder;
    if (responder && ![responder becomeFirstResponder]) {
        _firstResponderView = nil;
    }
    /* views draw differently when they are the first responder (a focused list's selection) */
    if ([old isKindOfClass:[NSView class]]) [(NSView *)old setNeedsDisplay:YES];
    if ([_firstResponderView isKindOfClass:[NSView class]]) [(NSView *)_firstResponderView setNeedsDisplay:YES];
    _changingFirstResponder = NO;
}

- (BOOL)makeFirstResponder:(NSResponder *)responder {
    if (responder && responder != self && [responder isKindOfClass:[NSView class]] && ![responder acceptsFirstResponder]) {
        return NO;
    }
    _responderChosen = YES;
    [self _setFirstResponderInternal:responder];
    _changingFirstResponder = YES;
    if (_firstResponderView && [_firstResponderView isKindOfClass:[NSView class]]) {
        GtkWidget *w = [(NSView *)_firstResponderView _gtkWidget];
        if (w) {
            _CRGrabViewFocus(w);
        }
    } else if (_gtkWindow) {
        gtk_window_set_focus(GTK_WINDOW(_gtkWindow), NULL);
    }
    _changingFirstResponder = NO;
    return YES;
}

/* Closing hides the window instead of destroying its GTK window, so the same NSWindow can be shown again:
   window controllers keep their window (releasedWhenClosed = NO) and call showWindow: later. */
- (void)close {
    if (_sheetParent) {
        [_sheetParent endSheet:self returnCode:NSModalResponseStop];
        return;
    }
    if (!_gtkWindow || !gtk_widget_get_visible(_gtkWindow)) return;
    [self _endAllSheets];
    if (_countedOpen) {
        _countedOpen = NO;
        if (!_CRAppWindowClosed()) {
            _countedOpen = YES;
            return;
        }
    }
    NSNotification *note = [NSNotification notificationWithName:NSWindowWillCloseNotification object:self];
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowWillClose:)]) {
        [delegate windowWillClose:note];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowWillCloseNotification object:self];
    if (_gtkWindow) {
        gtk_widget_set_visible(_gtkWindow, FALSE);
    }
    if (g_menuWindow == self) g_menuWindow = nil; /* a closed window gives up the menu bar */
}

- (void)performClose:(id)sender {
    NSWindow *sheetWindow = self.attachedSheet;
    if (sheetWindow) {
        /* As on macOS, a window with a sheet cannot be closed: the sheet has to be answered first */
        if (sheetWindow->_gtkWindow) gtk_window_present(GTK_WINDOW(sheetWindow->_gtkWindow));
        return;
    }
    if (_sheetParent) {
        [self _dismissAsSheet];
        return;
    }
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowShouldClose:)] && ![delegate windowShouldClose:self]) {
        return;
    }
    (void)sender;
    [self close];
}

/* The Window and View menu actions. Whether they happen is up to the window manager. */
- (void)performMiniaturize:(id)sender {
    (void)sender;
    if (_gtkWindow) _cr_gtk_window_minimize(_gtkWindow);
}

- (void)performZoom:(id)sender {
    (void)sender;
    if (!_gtkWindow) return;
    if (gtk_window_is_maximized(GTK_WINDOW(_gtkWindow))) gtk_window_unmaximize(GTK_WINDOW(_gtkWindow));
    else gtk_window_maximize(GTK_WINDOW(_gtkWindow));
}

- (void)toggleFullScreen:(id)sender {
    (void)sender;
    if (!_gtkWindow) return;
    if (_cr_gtk_window_is_fullscreen(_gtkWindow)) gtk_window_unfullscreen(GTK_WINDOW(_gtkWindow));
    else gtk_window_fullscreen(GTK_WINDOW(_gtkWindow));
}

@end
