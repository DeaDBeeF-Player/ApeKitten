#import "_CRAppKitInternal.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdlib.h>

/* The window a widget is in, found through its GTK root (defined with the window registry below) */
extern NSWindow *_cr_window_for_widget(GtkWidget *widget);

/* --- Auto Layout Anchors & Constraints --- */

typedef enum {
    _CRAnchorLeading = 0,
    _CRAnchorTrailing,
    _CRAnchorTop,
    _CRAnchorBottom,
    _CRAnchorCenterX,
    _CRAnchorCenterY,
    _CRAnchorWidth,
    _CRAnchorHeight
} _CRAnchorKind;

@interface NSLayoutConstraint () {
@public
    __weak NSView *_firstView;
    _CRAnchorKind _firstKind;
    __weak NSView *_secondView;
    _CRAnchorKind _secondKind;
    CGFloat _constant;
    CGFloat _multiplier;  /* applied to the second anchor's value; 1.0 unless given */
    int _relation;        /* -1: <=, 0: ==, +1: >= */
    BOOL _hasSecond;
    BOOL _active;
}
@end

@interface NSLayoutAnchor () {
@public
    __weak NSView *_view;
    _CRAnchorKind _kind;
}
@end

@interface _CRAutoLayoutContainerView : NSView
@end

@implementation NSLayoutConstraint

- (BOOL)isActive {
    return _active;
}

/* A constraint's constant is changed after activation to resize things (the playlist sets its content height
   this way, which a scroll view needs to scroll): hand the new value on to GTK, or ask for a new layout. */
- (void)setConstant:(CGFloat)constant {
    if (constant == _constant) return;
    _constant = constant;
    if (!_active) return;
    NSView *v1 = _firstView;
    if (!_hasSecond && v1 && _relation >= 0) {
        if (_firstKind == _CRAnchorWidth) [v1 _applyRequestedSizeWidth:(int)_constant height:-2];
        else if (_firstKind == _CRAnchorHeight) [v1 _applyRequestedSizeWidth:-2 height:(int)_constant];
        return;
    }
    NSView *container = v1.superview ?: _secondView.superview;
    GtkWidget *gw = [container _gtkWidget];
    if (gw) gtk_widget_queue_resize(gw);
}

- (CGFloat)constant {
    return _constant;
}

- (void)setActive:(BOOL)active {
    _active = active;
    if (!active) {
        return;
    }

    NSView *v1 = _firstView;
    NSView *v2 = _secondView;

    /* A "<= constant" size is an upper bound, not a request: the solver clamps to it.
       "== constant" and ">= constant" both act as a GTK size request (which is a minimum). */
    if (!_hasSecond && v1 && _relation < 0) {
        /* Upper bound only: nothing to request. A view with a generous maximum is the usual
           way to tell a native toolbar or stack "fill the available space", so let it expand. */
        GtkWidget *gw = [v1 _gtkWidget];
        if (gw && _firstKind == _CRAnchorWidth) gtk_widget_set_hexpand(gw, TRUE);
        if (_firstKind == _CRAnchorWidth) [v1 _setMaxRequestedWidth:(int)_constant];
        if (gw && _firstKind == _CRAnchorHeight) gtk_widget_set_vexpand(gw, TRUE);
    } else if (!_hasSecond && v1) {
        if (_firstKind == _CRAnchorWidth) {
            [v1 _applyRequestedSizeWidth:(int)_constant height:-2];
        } else if (_firstKind == _CRAnchorHeight) {
            [v1 _applyRequestedSizeWidth:-2 height:(int)_constant];
        }
    }

    NSView *container = nil;
    if (v1 && v2) {
        /* A constraint between two views belongs to their nearest common ancestor, which may be one of
           them (a view tied to its own child is evaluated by that view itself) */
        for (NSView *x = v1; x && !container; x = x.superview) {
            for (NSView *y = v2; y; y = y.superview) {
                if (x == y) { container = x; break; }
            }
        }
    }
    if (!container) {
        if (v1 && v1.superview) {
            container = v1.superview;
        } else if (v2 && v2.superview) {
            container = v2.superview;
        }
    }
    if (container) {
        [container _addConstraint:self];
    }
}

+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
    if (!constraints) return;
    NSUInteger count = [constraints count];
    for (NSUInteger i = 0; i < count; i++) {
        NSLayoutConstraint *c = [constraints objectAtIndex:i];
        [c setActive:YES];
    }
}

+ (void)deactivateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
    if (!constraints) return;
    NSUInteger count = [constraints count];
    for (NSUInteger i = 0; i < count; i++) {
        NSLayoutConstraint *c = [constraints objectAtIndex:i];
        [c setActive:NO];
    }
}

@end

@implementation NSLayoutAnchor

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_firstView = _view;
    constraint->_firstKind = _kind;
    constraint->_secondView = anchor ? anchor->_view : nil;
    constraint->_secondKind = anchor ? anchor->_kind : _CRAnchorLeading;
    constraint->_constant = c;
    constraint->_multiplier = 1.0;
    constraint->_hasSecond = (anchor != nil);
    constraint.priority = NSLayoutPriorityRequired;
    return constraint;
}

/* Inequalities between two anchors are still solved as equalities (the solver has no
   inequality support for those); the relation is recorded for debugging output. */
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintGreaterThanOrEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToAnchor:anchor constant:c];
    constraint->_relation = 1;
    return constraint;
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintLessThanOrEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToAnchor:anchor constant:c];
    constraint->_relation = -1;
    return constraint;
}

@end

@implementation NSLayoutXAxisAnchor
@end

@implementation NSLayoutYAxisAnchor
@end

@implementation NSLayoutDimension

- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_firstView = _view;
    constraint->_firstKind = _kind;
    constraint->_constant = c;
    constraint->_multiplier = 1.0;
    constraint->_hasSecond = NO;
    constraint.priority = NSLayoutPriorityRequired;
    return constraint;
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToConstant:c];
    constraint->_relation = 1;
    return constraint;
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToConstant:c];
    constraint->_relation = -1;
    return constraint;
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m {
    return [self constraintEqualToAnchor:anchor multiplier:m constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [self constraintEqualToAnchor:anchor constant:c];
    constraint->_multiplier = m;
    return constraint;
}

@end

/* --- NSView (a custom GTK4 layout widget by default, defined below) --- */

typedef struct {
    GtkWidget parent_instance;
    void *objc_container; /* unretained back-pointer to the owning NSView */
    gboolean has_draw;    /* the view's class overrides drawRect: */
} _CRAutoLayoutGtkWidget;

static GType _cr_auto_layout_gtk_widget_get_type(void);
static BOOL _cr_widget_is_view_container(GtkWidget *w);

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
        _translatesAutoresizingMaskIntoConstraints = YES;
        _subviews = [NSMutableArray array];

        _gtkWidget = [self _createGtkWidget];
        if (_gtkWidget) {
            g_object_ref_sink(_gtkWidget);
            /* Lets the widget tree dump (see docs/debugging.md) show the owning NSView class */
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
    GListModel *ctrls = gtk_widget_observe_controllers(widget);
    if (ctrls) {
        guint n = g_list_model_get_n_items(ctrls);
        for (guint i = 0; i < n; i++) {
            gpointer c = g_list_model_get_item(ctrls, i);
            if (c) {
                g_signal_handlers_disconnect_by_data(c, data);
                g_object_unref(c);
            }
        }
        g_object_unref(ctrls);
    }
}

void _CRDisconnectWidgetTreeSignals(GtkWidget *widget, gpointer data) {
    if (!widget || !data) return;
    _CRDisconnectWidgetSignals(widget, data);
    for (GtkWidget *child = gtk_widget_get_first_child(widget);
         child;
         child = gtk_widget_get_next_sibling(child)) {
        _CRDisconnectWidgetTreeSignals(child, data);
    }
}

- (void)dealloc {
    if (_gtkWidget) {
        if (GTK_IS_DRAWING_AREA(_gtkWidget)) {
            gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(_gtkWidget), NULL, NULL, NULL);
        }
        if (_cr_widget_is_view_container(_gtkWidget)) {
            /* The widget can outlive this view (GTK may still hold a reference) */
            ((_CRAutoLayoutGtkWidget *)_gtkWidget)->objc_container = NULL;
        }
        _CRDisconnectWidgetSignals(_gtkWidget, (__bridge void *)self);
        g_object_unref(_gtkWidget);
        _gtkWidget = NULL;
    }
}

/* Event tracking. A mouseDown: may run its own loop with -[NSWindow nextEventMatchingMask:] until the button
   goes up. While such a loop runs, the mouse events that GTK delivers are queued for it instead of being sent
   to the views, and the loop runs the GLib main context until a matching event shows up. */
static NSMutableArray<NSEvent *> *g_trackingQueue;
static int g_trackingDepth;

static BOOL _cr_queue_if_tracking(NSEvent *ev) {
    if (g_trackingDepth <= 0) return NO;
    if (!g_trackingQueue) g_trackingQueue = [NSMutableArray array];
    if (g_trackingQueue.count > 512) [g_trackingQueue removeObjectAtIndex:0];
    [g_trackingQueue addObject:ev];
    return YES;
}

/* Called around the delivery of a mouse down, so everything the user does until mouseDown: returns is queued */
static void _cr_tracking_begin(void) { g_trackingDepth++; }
static void _cr_tracking_end(void) {
    if (--g_trackingDepth == 0) {
        [g_trackingQueue removeAllObjects]; /* what the loop did not ask for is dropped, like AppKit's */
    }
}

NSEvent *_CRNextEventMatchingMask(NSEventMask mask) {
    BOOL ownScope = g_trackingDepth == 0; /* called outside of a mouse down: queue events for this call only */
    if (ownScope) _cr_tracking_begin();
    NSEvent *found = nil;
    GMainContext *ctx = g_main_context_default();
    if (getenv("CRIOLLO_DEBUG_EVENTS")) {
        fprintf(stderr, "[events] nextEventMatchingMask:0x%lx waiting (depth %d, queued %lu)\n",
                (unsigned long)mask, g_trackingDepth, (unsigned long)g_trackingQueue.count);
    }
    while (!found) {
        for (NSUInteger i = 0; i < g_trackingQueue.count; i++) {
            NSEvent *e = g_trackingQueue[i];
            if (mask & (1UL << (NSUInteger)e.type)) {
                found = e;
                [g_trackingQueue removeObjectAtIndex:i];
                break;
            }
        }
        if (found) break;
        /* Like AppKit (which waits until the distant future), keep waiting: an iteration that dispatched nothing
           (a wake-up of some other source) is not a reason to return without an event */
        g_main_context_iteration(ctx, TRUE);
    }
    if (ownScope) _cr_tracking_end();
    if (getenv("CRIOLLO_DEBUG_EVENTS")) {
        fprintf(stderr, "[events] nextEventMatchingMask:0x%lx -> %s\n", (unsigned long)mask,
                found ? [[NSString stringWithFormat:@"type %ld at %.0f,%.0f", (long)found.type,
                          found.locationInWindow.x, found.locationInWindow.y] UTF8String] : "nil");
    }
    return found;
}

/* GDK numbers the buttons 1 (primary), 2 (middle), 3 (secondary); AppKit 0 (left), 2 (other, middle), 1 (right) */
static NSInteger _cr_button_number(guint gdkButton) {
    switch (gdkButton) {
        case 1: return 0;
        case 3: return 1;
        default: return 2;
    }
}

/* The modifier keys held for the event a gesture is handling */
static NSEventModifierFlags _cr_gesture_modifiers(GtkGesture *gesture) {
    GdkModifierType state = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(gesture));
    NSEventModifierFlags flags = 0;
    if (state & GDK_SHIFT_MASK) flags |= NSEventModifierFlagShift;
    if (state & GDK_CONTROL_MASK) flags |= NSEventModifierFlagControl;
    if (state & GDK_ALT_MASK) flags |= NSEventModifierFlagOption;
    if (state & GDK_SUPER_MASK) flags |= NSEventModifierFlagCommand;
    return flags;
}

extern NSUInteger _CRPressedButtonsMask;

static NSUInteger _cr_button_bit(guint btn) {
    return btn == 1 ? (1 << 0) : btn == 3 ? (1 << 1) : btn == 2 ? (1 << 2) : 0;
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

static void _cr_view_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    static _CREventRing g_pressedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_pressedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    NSEvent *ev = [[NSEvent alloc] init];
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    _CRPressedButtonsMask |= _cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)n_press;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    ev.locationInWindow = [view _windowPointFromGtkX:x y:y];
    _CRMouseLocation = ev.locationInWindow;
    if (getenv("CRIOLLO_DEBUG_EVENTS")) {
        fprintf(stderr, "[events] press button %u clicks %d modifiers 0x%lx on %s at %.0f,%.0f%s\n", btn, n_press,
                (unsigned long)ev.modifierFlags,
                class_getName(object_getClass(view)), ev.locationInWindow.x, ev.locationInWindow.y,
                ([view isKindOfClass:[NSControl class]] && ![(NSControl *)view isEnabled]) ? " (disabled)" : "");
    }
    if (btn == 3) {
        ev.type = NSEventTypeRightMouseDown;
        [view rightMouseDown:ev];
    } else {
        ev.type = NSEventTypeLeftMouseDown;
        _cr_tracking_begin();
        [view mouseDown:ev];
        _cr_tracking_end();
    }
}

static void _cr_view_released_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    static _CREventRing g_releasedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_releasedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    NSEvent *ev = [[NSEvent alloc] init];
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    _CRPressedButtonsMask &= ~_cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)n_press;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    ev.locationInWindow = [view _windowPointFromGtkX:x y:y];
    _CRMouseLocation = ev.locationInWindow;
    if (btn == 3) {
        ev.type = NSEventTypeRightMouseUp;
        [view rightMouseUp:ev];
    } else {
        ev.type = NSEventTypeLeftMouseUp;
        if (_cr_queue_if_tracking(ev)) return;
        [view mouseUp:ev];
    }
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
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeLeftMouseDragged;
    ev.modifierFlags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    double curX = view->_dragStartX + offset_x;
    double curY = view->_dragStartY + offset_y;
    ev.locationInWindow = [view _windowPointFromGtkX:curX y:curY];
    _CRMouseLocation = ev.locationInWindow;
    ev.deltaX = offset_x - view->_lastDragOffsetX;
    ev.deltaY = offset_y - view->_lastDragOffsetY;
    view->_lastDragOffsetX = offset_x;
    view->_lastDragOffsetY = offset_y;
    if (_cr_queue_if_tracking(ev)) return;
    [view mouseDragged:ev];
}

/* The click gesture can give up on a press that turns into a drag, and then never reports the release.
   A tracking loop still needs its mouse up, so the drag gesture's end provides it. */
static void _cr_view_drag_end_cb(GtkGestureDrag *gesture, double offset_x, double offset_y, gpointer user_data) {
    static _CREventRing g_dragEndEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(gesture), &g_dragEndEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    _CRPressedButtonsMask &= ~(NSUInteger)1; /* the drag gesture is the left button's: it is up */
    if (g_trackingDepth <= 0) return;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeLeftMouseUp;
    ev.locationInWindow = [view _windowPointFromGtkX:view->_dragStartX + offset_x y:view->_dragStartY + offset_y];
    _CRMouseLocation = ev.locationInWindow;
    _cr_queue_if_tracking(ev);
}

static void _cr_view_motion_cb(GtkEventControllerMotion *ctrl, double x, double y, gpointer user_data) {
    static _CREventRing g_motionEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_motionEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseMoved;
    ev.locationInWindow = [view _windowPointFromGtkX:x y:y];
    _CRMouseLocation = ev.locationInWindow;
    if (_cr_queue_if_tracking(ev)) return;
    [view mouseMoved:ev];
    for (NSTrackingArea *area in [view->_trackingAreas copy]) {
        if ((area.options & NSTrackingMouseMoved) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseMoved:)]) {
            [area.owner mouseMoved:ev];
        }
    }
}

static void _cr_view_enter_cb(GtkEventControllerMotion *ctrl, double x, double y, gpointer user_data) {
    (void)ctrl;
    NSView *view = (__bridge NSView *)user_data;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseEntered;
    /* GTK reports top-edge entry at y = 0, which flips to y = height (just outside NSPointInRect) */
    double h = view->_gtkWidget ? (double)gtk_widget_get_height(view->_gtkWidget) : 0.0;
    double cy = (y <= 0.0 && h > 1.0) ? 0.5 : y;
    ev.locationInWindow = [view _windowPointFromGtkX:x y:cy];
    _CRMouseLocation = ev.locationInWindow;
    [view mouseEntered:ev];
    for (NSTrackingArea *area in [view->_trackingAreas copy]) {
        if ((area.options & NSTrackingMouseEnteredAndExited) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseEntered:)]) {
            [area.owner mouseEntered:ev];
        }
    }
}

static void _cr_view_leave_cb(GtkEventControllerMotion *ctrl, gpointer user_data) {
    (void)ctrl;
    NSView *view = (__bridge NSView *)user_data;
    _CRMouseLocation = NSMakePoint(-1e6, -1e6);
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseExited;
    [view mouseExited:ev];
    for (NSTrackingArea *area in [view->_trackingAreas copy]) {
        if ((area.options & NSTrackingMouseEnteredAndExited) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseExited:)]) {
            [area.owner mouseExited:ev];
        }
    }
}

static gboolean _cr_view_scroll_cb(GtkEventControllerScroll *ctrl, double dx, double dy, gpointer user_data) {
    static _CREventRing g_scrollEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_scrollEvents)) return FALSE;
    NSView *view = (__bridge NSView *)user_data;
    NSEvent *ev = [[NSEvent alloc] init];
    /* GTK reports scrolling up as a negative delta; AppKit's scrollingDeltaY is positive for up (and for left) */
    ev.type = NSEventTypeScrollWheel;
    ev.scrollingDeltaX = -dx;
    ev.scrollingDeltaY = -dy;
    ev.deltaX = -dx;
    ev.deltaY = -dy;
    [view scrollWheel:ev];
    return FALSE;
}

static NSEvent *_cr_make_key_event(NSEventType type, guint keyval, guint keycode, GdkModifierType state) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = type;
    ev.keyCode = (unsigned short)keycode;
    NSEventModifierFlags flags = 0;
    if (state & GDK_SHIFT_MASK) flags |= NSEventModifierFlagShift;
    if (state & GDK_CONTROL_MASK) flags |= NSEventModifierFlagControl;
    if (state & GDK_ALT_MASK) flags |= NSEventModifierFlagOption;
    if (state & GDK_SUPER_MASK) flags |= NSEventModifierFlagCommand;
    ev.modifierFlags = flags;
    guint32 uc = gdk_keyval_to_unicode(keyval);
    if (uc > 0 && uc < 128) {
        char buf[2] = { (char)uc, '\0' };
        ev.characters = [NSString stringWithUTF8String:buf];
    } else {
        ev.characters = @"";
    }
    /* the keys AppKit gives as private characters or controls */
    unichar special = 0;
    switch (keyval) {
    case GDK_KEY_Return: case GDK_KEY_KP_Enter: special = 0x0d; break;
    case GDK_KEY_Escape: special = 0x1b; break;
    case GDK_KEY_BackSpace: special = 0x7f; break;
    case GDK_KEY_Tab: special = 0x09; break;
    case GDK_KEY_Delete: special = 63272; break;
    case GDK_KEY_Page_Up: special = 63276; break;
    case GDK_KEY_Page_Down: special = 63277; break;
    case GDK_KEY_Home: special = 63273; break;
    case GDK_KEY_End: special = 63275; break;
    case GDK_KEY_Up: special = 63232; break;
    case GDK_KEY_Down: special = 63233; break;
    case GDK_KEY_Left: special = 63234; break;
    case GDK_KEY_Right: special = 63235; break;
    default: break;
    }
    if (special) {
        char utf8[4] = {0};
        gint n = g_unichar_to_utf8((gunichar)special, utf8);
        utf8[n] = '\0';
        ev.characters = [NSString stringWithUTF8String:utf8];
        ev.charactersIgnoringModifiers = ev.characters;
    } else {
        /* the character of the key without Shift (letters lower case) */
        guint32 lower = gdk_keyval_to_unicode(gdk_keyval_to_lower(keyval));
        if (lower > 0 && lower < 128) {
            char buf[2] = { (char)lower, '\0' };
            ev.charactersIgnoringModifiers = [NSString stringWithUTF8String:buf];
        } else {
            ev.charactersIgnoringModifiers = ev.characters;
        }
    }
    return ev;
}

static gboolean _cr_view_key_pressed_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                        GdkModifierType state, gpointer user_data) {
    static _CREventRing g_keyPressedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_keyPressedEvents)) return FALSE;
    NSView *view = (__bridge NSView *)user_data;
    [view keyDown:_cr_make_key_event(NSEventTypeKeyDown, keyval, keycode, state)];
    return FALSE;
}

static void _cr_view_key_released_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                     GdkModifierType state, gpointer user_data) {
    static _CREventRing g_keyReleasedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_keyReleasedEvents)) return;
    NSView *view = (__bridge NSView *)user_data;
    [view keyUp:_cr_make_key_event(NSEventTypeKeyUp, keyval, keycode, state)];
}

- (GtkWidget *)_createGtkWidget {
    /* A layout widget: it hosts subviews, runs the constraint solver, and draws drawRect: */
    _CRAutoLayoutGtkWidget *custom = g_object_new(_cr_auto_layout_gtk_widget_get_type(), NULL);
    custom->objc_container = (__bridge void *)self;
    custom->has_draw = (class_getMethodImplementation(object_getClass(self), @selector(drawRect:)) !=
                        class_getMethodImplementation([NSView class], @selector(drawRect:)));
    GtkWidget *area = GTK_WIDGET(custom);
    gtk_widget_set_focusable(area, TRUE);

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
    return area;
}

- (GtkWidget *)_gtkWidget { return _gtkWidget; }
- (NSView *)superview { return _superview; }
- (void)_setSuperview:(NSView *)sv { _superview = sv; }
- (void)_setWindow:(NSWindow *)win { _window = win; }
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
- (id)safeAreaLayoutGuide {
    NSLayoutGuide *g = [[NSLayoutGuide alloc] init];
    g.owningView = self;
    return g;
}
- (NSEdgeInsets)safeAreaInsets { return NSEdgeInsetsMake(0, 0, 0, 0); }
- (void)setHidden:(BOOL)hidden {
    _hidden = hidden;
    if (_gtkWidget) {
        gtk_widget_set_visible(_gtkWidget, hidden ? FALSE : TRUE);
    }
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
        gtk_widget_set_parent(child, _gtkWidget);
        gtk_widget_queue_allocate(_gtkWidget);
    }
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
    if (sv->_layoutConstraints) {
        for (NSInteger i = (NSInteger)sv->_layoutConstraints.count - 1; i >= 0; i--) {
            NSLayoutConstraint *c = sv->_layoutConstraints[(NSUInteger)i];
            if (c->_firstView == self || c->_secondView == self) {
                [sv->_layoutConstraints removeObjectAtIndex:(NSUInteger)i];
            }
        }
    }
    if (_gtkWidget) {
        GtkWidget *parent = gtk_widget_get_parent(_gtkWidget);
        if (parent) {
            if (GTK_IS_BOX(parent)) {
                gtk_box_remove(GTK_BOX(parent), _gtkWidget);
            } else {
                gtk_widget_unparent(_gtkWidget);
            }
        }
    }
    _superview = nil;
}

- (void)setNeedsDisplayInRect:(NSRect)invalidRect {
    (void)invalidRect;
    [self setNeedsDisplay:YES];
}

- (void)layout {}
- (void)layoutSubtreeIfNeeded { [self layout]; }
- (void)invalidateIntrinsicContentSize {}
- (void)setFrameSize:(NSSize)newSize {
    _frame.size = newSize;
}
- (NSView *)hitTest:(NSPoint)point {
    if (_hidden) return nil;
    NSPoint local;
    if (_gtkWidget) {
        if (!gtk_widget_is_visible(_gtkWidget)) return nil;
        GtkWidget *svWidget = _superview ? [_superview _gtkWidget] : NULL;
        if (svWidget) {
            BOOL svFlipped = [_superview isFlipped];
            BOOL selfFlipped = [self isFlipped];
            graphene_point_t in = GRAPHENE_POINT_INIT((float)point.x,
                                                      svFlipped ? (float)point.y : (float)gtk_widget_get_height(svWidget) - (float)point.y);
            graphene_point_t out;
            if (!gtk_widget_compute_point(svWidget, _gtkWidget, &in, &out)) return nil;
            local = NSMakePoint(out.x, selfFlipped ? out.y : (CGFloat)gtk_widget_get_height(_gtkWidget) - out.y);
        } else {
            local = point;
        }
        if (!NSPointInRect(local, self.bounds)) return nil;
    } else {
        if (!NSPointInRect(point, _frame)) return nil;
        local = NSMakePoint(point.x - _frame.origin.x, point.y - _frame.origin.y);
    }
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
- (NSArray<NSTrackingArea *> *)trackingAreas {
    return _trackingAreas ? [_trackingAreas copy] : @[];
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
   Conversions go through GTK: gtk_widget_compute_point maps between two widgets of the same window. */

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
    graphene_point_t in = GRAPHENE_POINT_INIT((float)p.x,
                                              ff ? (float)p.y : (float)gtk_widget_get_height(fw) - (float)p.y);
    graphene_point_t out;
    if (!gtk_widget_compute_point(fw, tw, &in, &out)) return p;
    return NSMakePoint(out.x, tf ? out.y : (CGFloat)gtk_widget_get_height(tw) - out.y);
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

- (NSSize)convertSizeToBacking:(NSSize)size {
    return size;
}

- (NSSize)convertSizeFromBacking:(NSSize)size {
    return size;
}

- (void)_applyRequestedSizeWidth:(int)w height:(int)h {
    if (w != -2) _requestedWidth = w;
    if (h != -2) _requestedHeight = h;
    if (_gtkWidget) {
        gtk_widget_set_size_request(_gtkWidget, _requestedWidth, _requestedHeight);
    }
}

/* The width and height a constraint asked for (0 or less: none) */
- (void)_requestedSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = _requestedWidth;
    if (outH) *outH = _requestedHeight;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    int w = 0, h = 0;
    if (_gtkWidget) {
        GtkRequisition minReq, natReq;
        gtk_widget_get_preferred_size(_gtkWidget, &minReq, &natReq);
        w = natReq.width > 0 ? natReq.width : minReq.width;
        h = natReq.height > 0 ? natReq.height : minReq.height;
    }
    if (_requestedWidth > 0) w = _requestedWidth;
    if (_requestedHeight > 0) h = _requestedHeight;
    if (outW) *outW = w;
    if (outH) *outH = h;
}

- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (!_gtkWidget) return;
    if (priority < NSLayoutPriorityDefaultLow) {
        if (orientation == NSLayoutConstraintOrientationHorizontal) {
            gtk_widget_set_hexpand(_gtkWidget, TRUE);
        } else {
            gtk_widget_set_vexpand(_gtkWidget, TRUE);
        }
    }
}
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    (void)priority; (void)orientation;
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
        int w = gtk_widget_get_width(_gtkWidget);
        int h = gtk_widget_get_height(_gtkWidget);
        if (w > 1 || h > 1) {
            return NSMakeRect(0.0, 0.0, (CGFloat)w, (CGFloat)h);
        }
    }
    return NSMakeRect(0.0, 0.0, _frame.size.width, _frame.size.height);
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (NSSize)fittingSize {
    int w = 0, h = 0;
    [self _preferredAutoLayoutSizeWidth:&w height:&h];
    return NSMakeSize((CGFloat)w, (CGFloat)h);
}

- (NSLayoutXAxisAnchor *)_xAnchor:(_CRAnchorKind)kind {
    NSLayoutXAxisAnchor *a = [[NSLayoutXAxisAnchor alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutYAxisAnchor *)_yAnchor:(_CRAnchorKind)kind {
    NSLayoutYAxisAnchor *a = [[NSLayoutYAxisAnchor alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutDimension *)_dimAnchor:(_CRAnchorKind)kind {
    NSLayoutDimension *a = [[NSLayoutDimension alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutXAxisAnchor *)leadingAnchor { return [self _xAnchor:_CRAnchorLeading]; }
- (NSLayoutXAxisAnchor *)trailingAnchor { return [self _xAnchor:_CRAnchorTrailing]; }
- (NSLayoutXAxisAnchor *)leftAnchor { return [self _xAnchor:_CRAnchorLeading]; }
- (NSLayoutXAxisAnchor *)rightAnchor { return [self _xAnchor:_CRAnchorTrailing]; }
- (NSLayoutYAxisAnchor *)topAnchor { return [self _yAnchor:_CRAnchorTop]; }
- (NSLayoutYAxisAnchor *)bottomAnchor { return [self _yAnchor:_CRAnchorBottom]; }
- (NSLayoutXAxisAnchor *)centerXAnchor { return [self _xAnchor:_CRAnchorCenterX]; }
- (NSLayoutYAxisAnchor *)centerYAnchor { return [self _yAnchor:_CRAnchorCenterY]; }
- (NSLayoutYAxisAnchor *)firstBaselineAnchor { return [self _yAnchor:_CRAnchorCenterY]; }
- (NSLayoutYAxisAnchor *)lastBaselineAnchor { return [self _yAnchor:_CRAnchorCenterY]; }
- (NSLayoutDimension *)widthAnchor { return [self _dimAnchor:_CRAnchorWidth]; }
- (NSLayoutDimension *)heightAnchor { return [self _dimAnchor:_CRAnchorHeight]; }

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

static GdkDragAction _cr_drag_op_to_gdk(NSDragOperation op) {
    if (op & NSDragOperationMove) return GDK_ACTION_MOVE;
    if (op & NSDragOperationCopy) return GDK_ACTION_COPY;
    if (op & NSDragOperationLink) return GDK_ACTION_LINK;
    if (op != NSDragOperationNone) return GDK_ACTION_COPY;
    return (GdkDragAction)0;
}

static GdkDragAction g_lastDropAction = GDK_ACTION_COPY;

static BOOL _cr_drop_is_copy(GtkDropTarget *target) {
    if (!target) return NO;
    GdkModifierType state = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(target));
    if (state & (GDK_CONTROL_MASK | GDK_ALT_MASK)) return YES;
    GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target));
    GdkDisplay *disp = w ? gtk_widget_get_display(w) : NULL;
    GdkSeat *seat = disp ? gdk_display_get_default_seat(disp) : NULL;
    GdkDevice *kb = seat ? gdk_seat_get_keyboard(seat) : NULL;
    if (kb && (gdk_device_get_modifier_state(kb) & (GDK_CONTROL_MASK | GDK_ALT_MASK))) return YES;
    GdkDrop *drop = gtk_drop_target_get_current_drop(target);
    if (drop) {
        GdkDrag *drag = gdk_drop_get_drag(drop);
        if (drag && gdk_drag_get_selected_action(drag) == GDK_ACTION_COPY) return YES;
        if (gdk_drop_get_actions(drop) == GDK_ACTION_COPY) return YES;
    }
    return NO;
}

static GdkDragAction _cr_drop_enter_cb(GtkDropTarget *target, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    BOOL copy = _cr_drop_is_copy(target);
    if ([view respondsToSelector:@selector(draggingEntered:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        info.draggingSourceOperationMask = copy ? NSDragOperationCopy : (NSDragOperationCopy | NSDragOperationMove);
        NSDragOperation op = [(id<NSDraggingDestination>)view draggingEntered:(id<NSDraggingInfo>)info];
        g_lastDropAction = (op != NSDragOperationNone && copy) ? GDK_ACTION_COPY : _cr_drag_op_to_gdk(op);
        return g_lastDropAction;
    }
    return GDK_ACTION_COPY;
}

static GdkDragAction _cr_drop_motion_cb(GtkDropTarget *target, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    BOOL copy = _cr_drop_is_copy(target);
    if ([view respondsToSelector:@selector(draggingUpdated:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        info.draggingSourceOperationMask = copy ? NSDragOperationCopy : (NSDragOperationCopy | NSDragOperationMove);
        NSDragOperation op = [(id<NSDraggingDestination>)view draggingUpdated:(id<NSDraggingInfo>)info];
        g_lastDropAction = (op != NSDragOperationNone && copy) ? GDK_ACTION_COPY : _cr_drag_op_to_gdk(op);
        return g_lastDropAction;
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
    if (value && G_VALUE_HOLDS_STRING(value) && g_strcmp0(g_value_get_string(value), "criollo-internal-drag") == 0) {
        /* a drag from this process: its data is already on the drag pasteboard */
    } else if (value && G_VALUE_HOLDS_STRING(value)) {
        const char *str = g_value_get_string(value);
        if (str) {
            [pb clearContents];
            [pb setString:[NSString stringWithUTF8String:str] forType:NSPasteboardTypeString];
        }
    } else if (value && G_VALUE_HOLDS(value, GDK_TYPE_FILE_LIST)) {
        GdkFileList *fl = (GdkFileList *)g_value_get_boxed(value);
        GSList *files = fl ? gdk_file_list_get_files(fl) : NULL;
        if (files && files->data) {
            char *uri = g_file_get_uri(G_FILE(files->data));
            if (uri) {
                [pb clearContents];
                [pb setString:[NSString stringWithUTF8String:uri] forType:NSPasteboardTypeFileURL];
                g_free(uri);
            }
        }
        if (files) g_slist_free(files);
    }
    if ([view respondsToSelector:@selector(performDragOperation:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        /* copy when Ctrl/Alt or GDK_ACTION_COPY is active on the drop, else move */
        BOOL isCopy = _cr_drop_is_copy(target) || (g_lastDropAction == GDK_ACTION_COPY);
        info.draggingSourceOperationMask = isCopy ? NSDragOperationCopy : NSDragOperationMove;
        return [(id<NSDraggingDestination>)view performDragOperation:(id<NSDraggingInfo>)info] ? TRUE : FALSE;
    }
    return FALSE;
}

- (void)registerForDraggedTypes:(NSArray<NSPasteboardType> *)newTypes {
    [self unregisterDraggedTypes];
    _registeredDraggedTypes = newTypes ? [newTypes copy] : @[];
    if (!_gtkWidget || _registeredDraggedTypes.count == 0) return;

    GType types[2] = { G_TYPE_STRING, GDK_TYPE_FILE_LIST };
    GtkDropTarget *dt = gtk_drop_target_new(G_TYPE_INVALID,
                                            (GdkDragAction)(GDK_ACTION_COPY | GDK_ACTION_MOVE));
    gtk_drop_target_set_gtypes(dt, types, 2);
    g_signal_connect(dt, "enter", G_CALLBACK(_cr_drop_enter_cb), (__bridge void *)self);
    g_signal_connect(dt, "motion", G_CALLBACK(_cr_drop_motion_cb), (__bridge void *)self);
    g_signal_connect(dt, "leave", G_CALLBACK(_cr_drop_leave_cb), (__bridge void *)self);
    g_signal_connect(dt, "drop", G_CALLBACK(_cr_drop_drop_cb), (__bridge void *)self);
    gtk_widget_add_controller(_gtkWidget, GTK_EVENT_CONTROLLER(dt));
    _dropTarget = dt;
}

- (void)unregisterDraggedTypes {
    if (_dropTarget && _gtkWidget) {
        gtk_widget_remove_controller(_gtkWidget, GTK_EVENT_CONTROLLER(_dropTarget));
        _dropTarget = NULL;
    }
    _registeredDraggedTypes = nil;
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
    [self _startGdkDragForSession:session source:source];
    return session;
}

/* What a drag started by this process carries on the GDK side: a marker only. The data is on the drag
   pasteboard, which the drop target of the same process reads. */
static NSString *const _cr_internal_drag_marker = @"criollo-internal-drag";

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

static void _cr_drag_finished_cb(GdkDrag *drag, gpointer ud) {
    _cr_drag_end(drag, (__bridge NSMutableDictionary *)ud, NSDragOperationMove);
}

static void _cr_drag_cancel_cb(GdkDrag *drag, GdkDragCancelReason reason, gpointer ud) {
    (void)reason;
    _cr_drag_end(drag, (__bridge NSMutableDictionary *)ud, NSDragOperationNone);
}

static void _cr_release_object_ptr(void *p) { if (p) (void)CFBridgingRelease(p); }

- (void)_startGdkDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source {
    if (!_gtkWidget) return;
    GtkNative *native = gtk_widget_get_native(_gtkWidget);
    GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
    if (!surface) return;
    GdkDisplay *display = gdk_surface_get_display(surface);
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    GdkDevice *device = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (!device) return;

    NSDragOperation mask = NSDragOperationCopy | NSDragOperationMove;
    if ([source respondsToSelector:@selector(draggingSession:sourceOperationMaskForDraggingContext:)]) {
        mask = [source draggingSession:session sourceOperationMaskForDraggingContext:NSDraggingContextWithinApplication];
    }
    GdkDragAction actions = (GdkDragAction)0;
    if (mask & NSDragOperationCopy) actions = (GdkDragAction)(actions | GDK_ACTION_COPY);
    if (mask & (NSDragOperationMove | NSDragOperationGeneric)) actions = (GdkDragAction)(actions | GDK_ACTION_MOVE);
    if (!actions) actions = GDK_ACTION_COPY;

    GdkContentProvider *content = gdk_content_provider_new_typed(G_TYPE_STRING, [_cr_internal_drag_marker UTF8String]);
    GdkDrag *drag = gdk_drag_begin(surface, device, content, actions, 0, 0);
    g_object_unref(content);
    if (!drag) return;

    NSMutableDictionary *end = [NSMutableDictionary dictionary];
    end[@"session"] = session;
    if (source) end[@"source"] = source;
    g_object_set_data_full(G_OBJECT(drag), "cr-drag-end", (void *)CFBridgingRetain(end), (GDestroyNotify)_cr_release_object_ptr);
    g_signal_connect(drag, "dnd-finished", G_CALLBACK(_cr_drag_finished_cb), (__bridge void *)end);
    g_signal_connect(drag, "cancel", G_CALLBACK(_cr_drag_cancel_cb), (__bridge void *)end);
    /* the reference from gdk_drag_begin is kept until the drag ends (_cr_drag_end) */
}

@end

/* --- Custom GTK4 Widget for Auto Layout Container (zero resize loops!) --- */

typedef struct {
    GtkWidgetClass parent_class;
} _CRAutoLayoutGtkWidgetClass;

G_DEFINE_TYPE(_CRAutoLayoutGtkWidget, _cr_auto_layout_gtk_widget, GTK_TYPE_WIDGET)

/* Height a view needs for its constraint chains, without allocating anything (see the solver below) */
@interface NSView (CRFitting)
- (int)_fittingHeightForWidth:(int)width;
@end

static GtkSizeRequestMode _cr_al_get_request_mode(GtkWidget *widget) {
    GtkWidget *parent = gtk_widget_get_parent(widget);
    if (parent && GTK_IS_VIEWPORT(parent)) {
        return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
    }
    return GTK_SIZE_REQUEST_CONSTANT_SIZE;
}

static void _cr_al_measure(GtkWidget *widget, GtkOrientation orientation, int for_size,
                           int *minimum, int *natural, int *min_baseline, int *nat_baseline) {
    *minimum = 0;
    *natural = 0;
    *min_baseline = -1;
    *nat_baseline = -1;
    /* A view is generally told its size. The document view of a scroll view is the exception: GTK has to
       learn how tall its content is, or the viewport never has anything to scroll. */
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (orientation == GTK_ORIENTATION_VERTICAL && self->objc_container) {
        GtkWidget *parent = gtk_widget_get_parent(widget);
        if (parent && GTK_IS_VIEWPORT(parent)) {
            NSView *view = (__bridge NSView *)self->objc_container;
            int width = for_size > 0 ? for_size : gtk_widget_get_width(parent);
            if (width <= 0) {
                width = (int)view.frame.size.width;
                if (width <= 0) width = 400;
            }
            int need = [view _fittingHeightForWidth:width];
            if (getenv("CRIOLLO_DEBUG_LAYOUT") && need > 0) {
                fprintf(stderr, "[layout] document view needs %d px at width %d (viewport %d)\n",
                        need, width, gtk_widget_get_height(parent));
            }
            if (need > 0) {
                *minimum = need;
                *natural = need;
            }
        }
    }
}

static void _cr_al_size_allocate(GtkWidget *widget, int width, int height, int baseline) {
    (void)baseline;
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (self->objc_container && width > 1 && height > 1) {
        NSView *view = (__bridge NSView *)self->objc_container;
        /* A view GTK sizes by itself (a scroll view's document view) has no allocated frame from the layout
           code: its frame is what GTK gave it, which is what programs read to draw across the view */
        [view _noteAllocatedWidth:width height:height];
        [view _layoutSubviewsWidth:width height:height];
    }
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        if (GTK_IS_POPOVER(c)) {
            gtk_popover_present(GTK_POPOVER(c));
        }
    }
}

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

static void _cr_al_snapshot(GtkWidget *widget, GtkSnapshot *snapshot) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    int w = gtk_widget_get_width(widget);
    int h = gtk_widget_get_height(widget);
    NSView *layerView = self->objc_container ? (__bridge NSView *)self->objc_container : nil;
    CALayer *rootLayer = layerView ? layerView.layer : nil;
    if (self->objc_container && (self->has_draw || rootLayer) && w > 0 && h > 0) {
        NSView *view = (__bridge NSView *)self->objc_container;
        graphene_rect_t bounds = GRAPHENE_RECT_INIT(0, 0, (float)w, (float)h);
        cairo_t *cr = gtk_snapshot_append_cairo(snapshot, &bounds);
        if (rootLayer && getenv("CRIOLLO_DEBUG_LAYERS")) {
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
        cairo_destroy(cr);
    }
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        gtk_widget_snapshot_child(widget, c, snapshot);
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

static BOOL _cr_widget_is_view_container(GtkWidget *w) {
    return w && G_TYPE_CHECK_INSTANCE_TYPE(w, _cr_auto_layout_gtk_widget_get_type());
}

/* --- Auto Layout Solver --- */

typedef struct {
    NSView * __unsafe_unretained view;
    int prefW, prefH;
    int hasX, hasRight, hasCX, hasW;
    double x, right, cx, w;
    int hasY, hasBottom, hasCY, hasH;
    double y, bottom, cy, h;
    /* Far edges that another view's constraint refers to: they are pinned by that constraint
       (possibly in reverse), so they must not be filled from the natural size */
    int rightReferenced, bottomReferenced;
    /* Near edges that a constraint to another view defines; they must not be derived from the far edge
       and the natural size, or the constraint chain through them is cut short */
    int leftConstrained, topConstrained;
} _CRLayoutBox;

/* The container behaviour (subviews, constraints, solver) lives on NSView itself, so any view can host
   subviews. _CRAutoLayoutContainerView is only a named plain view, used as a window's default content view. */
@implementation NSView (CRLayout)

- (void)_addConstraint:(NSLayoutConstraint *)constraint {
    if (!constraint) return;
    if (!_layoutConstraints) _layoutConstraints = [NSMutableArray array];
    [_layoutConstraints addObject:constraint];
    if (_gtkWidget) {
        GtkWidget *parent = gtk_widget_get_parent(_gtkWidget);
        if (parent && GTK_IS_VIEWPORT(parent)) {
            gtk_widget_queue_resize(_gtkWidget);
        } else {
            gtk_widget_queue_allocate(_gtkWidget);
        }
    }
}

/* The window a widget is in, found through its GTK root, for views that are not linked as subviews (tab pages) */
extern NSWindow *_cr_window_for_widget(GtkWidget *widget);

/* A point in this widget's GTK space (top left origin), as the position of a mouse event, in window space */
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y {
    GtkWidget *w = _gtkWidget;
    NSView *content = self.window.contentView;
    GtkWidget *root = content ? [content _gtkWidget] : NULL;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (w && root && gtk_widget_compute_point(w, root, &in, &out)) {
        return NSMakePoint(out.x, (CGFloat)gtk_widget_get_height(root) - out.y);
    }
    return NSMakePoint(x, (w ? (double)gtk_widget_get_height(w) : 0.0) - y);
}

/* A point in this view's space, in the GTK space of this view's widget */
- (NSPoint)_gtkPointFromViewPoint:(NSPoint)p {
    if ([self isFlipped] || !_gtkWidget) return p;
    return NSMakePoint(p.x, (CGFloat)gtk_widget_get_height(_gtkWidget) - p.y);
}

- (void)_setMaxRequestedWidth:(int)width { _maxRequestedWidth = width; }
- (int)_maxRequestedWidth { return _maxRequestedWidth; }

- (void)_noteAllocatedWidth:(int)w height:(int)h {
    if ((int)_frame.size.width != w || (int)_frame.size.height != h) {
        _frame.size = NSMakeSize((CGFloat)w, (CGFloat)h);
    }
}

- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h {
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    /* The allocated frame; the design frame (the autoresizing basis) is left alone */
    _frame = NSMakeRect((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
    if (_gtkWidget && gtk_widget_should_layout(_gtkWidget)) {
        GtkAllocation alloc = { x, y, w, h };
        gtk_widget_size_allocate(_gtkWidget, &alloc, -1);
    }
}

static int _cr_eval_anchor(NSView *container, int W, int H,
                           _CRLayoutBox *boxes, size_t count,
                           NSView *v, _CRAnchorKind kind, double *outVal) {
    if (v == container) {
        switch (kind) {
            case _CRAnchorLeading:  *outVal = 0.0; return 1;
            case _CRAnchorTrailing: *outVal = (double)W; return 1;
            case _CRAnchorTop:      *outVal = 0.0; return 1;
            case _CRAnchorBottom:   *outVal = (double)H; return 1;
            case _CRAnchorCenterX:  *outVal = (double)W * 0.5; return 1;
            case _CRAnchorCenterY:  *outVal = (double)H * 0.5; return 1;
            case _CRAnchorWidth:    *outVal = (double)W; return 1;
            case _CRAnchorHeight:   *outVal = (double)H; return 1;
        }
        return 0;
    }
    for (size_t i = 0; i < count; i++) {
        if (boxes[i].view == v) {
            _CRLayoutBox *b = &boxes[i];
            switch (kind) {
                case _CRAnchorLeading:  if (b->hasX)      { *outVal = b->x; return 1; } break;
                case _CRAnchorTrailing: if (b->hasRight)  { *outVal = b->right; return 1; } break;
                case _CRAnchorTop:      if (b->hasY)      { *outVal = b->y; return 1; } break;
                case _CRAnchorBottom:   if (b->hasBottom) { *outVal = b->bottom; return 1; } break;
                case _CRAnchorCenterX:  if (b->hasCX)     { *outVal = b->cx; return 1; } break;
                case _CRAnchorCenterY:  if (b->hasCY)     { *outVal = b->cy; return 1; } break;
                case _CRAnchorWidth:    if (b->hasW)      { *outVal = b->w; return 1; } break;
                case _CRAnchorHeight:   if (b->hasH)      { *outVal = b->h; return 1; } break;
            }
            return 0;
        }
    }
    return 0;
}

static void _cr_apply_anchor(_CRLayoutBox *b, _CRAnchorKind kind, double val) {
    switch (kind) {
        case _CRAnchorLeading:  b->x = val; b->hasX = 1; break;
        case _CRAnchorTrailing: b->right = val; b->hasRight = 1; break;
        case _CRAnchorTop:      b->y = val; b->hasY = 1; break;
        case _CRAnchorBottom:   b->bottom = val; b->hasBottom = 1; break;
        case _CRAnchorCenterX:  b->cx = val; b->hasCX = 1; break;
        case _CRAnchorCenterY:  b->cy = val; b->hasCY = 1; break;
        case _CRAnchorWidth:    b->w = val; b->hasW = 1; break;
        case _CRAnchorHeight:   b->h = val; b->hasH = 1; break;
    }
}

static BOOL _cr_box_has_anchor(_CRLayoutBox *b, _CRAnchorKind kind) {
    switch (kind) {
        case _CRAnchorLeading:  return b->hasX;
        case _CRAnchorTrailing: return b->hasRight;
        case _CRAnchorTop:      return b->hasY;
        case _CRAnchorBottom:   return b->hasBottom;
        case _CRAnchorCenterX:  return b->hasCX;
        case _CRAnchorCenterY:  return b->hasCY;
        case _CRAnchorWidth:    return b->hasW;
        case _CRAnchorHeight:   return b->hasH;
    }
    return NO;
}

static void _cr_propagate_box(_CRLayoutBox *b) {
    if (b->hasX && b->hasRight) {
        b->w = b->right - b->x; b->hasW = 1;
        b->cx = b->x + b->w * 0.5; b->hasCX = 1;
    } else if (b->hasX && b->hasW) {
        b->right = b->x + b->w; b->hasRight = 1;
        b->cx = b->x + b->w * 0.5; b->hasCX = 1;
    } else if (b->hasRight && b->hasW) {
        b->x = b->right - b->w; b->hasX = 1;
        b->cx = b->x + b->w * 0.5; b->hasCX = 1;
    } else if (b->hasCX && b->hasW) {
        b->x = b->cx - b->w * 0.5; b->hasX = 1;
        b->right = b->cx + b->w * 0.5; b->hasRight = 1;
    } else if (b->hasX && !b->hasRight && b->prefW > 0 && !b->rightReferenced) {
        b->right = b->x + (double)b->prefW; b->hasRight = 1;
        b->cx = b->x + (double)b->prefW * 0.5; b->hasCX = 1;
    } else if (b->hasCX && !b->hasX && !b->hasRight && b->prefW > 0) {
        b->x = b->cx - (double)b->prefW * 0.5; b->hasX = 1;
        b->right = b->cx + (double)b->prefW * 0.5; b->hasRight = 1;
    } else if (b->hasRight && !b->hasX && b->prefW > 0 && !b->leftConstrained) {
        b->x = b->right - (double)b->prefW; b->hasX = 1;
        b->cx = b->x + (double)b->prefW * 0.5; b->hasCX = 1;
    }

    if (b->hasY && b->hasBottom) {
        b->h = b->bottom - b->y; b->hasH = 1;
        b->cy = b->y + b->h * 0.5; b->hasCY = 1;
    } else if (b->hasY && b->hasH) {
        b->bottom = b->y + b->h; b->hasBottom = 1;
        b->cy = b->y + b->h * 0.5; b->hasCY = 1;
    } else if (b->hasBottom && b->hasH) {
        b->y = b->bottom - b->h; b->hasY = 1;
        b->cy = b->y + b->h * 0.5; b->hasCY = 1;
    } else if (b->hasCY && b->hasH) {
        b->y = b->cy - b->h * 0.5; b->hasY = 1;
        b->bottom = b->cy + b->h * 0.5; b->hasBottom = 1;
    } else if (b->hasY && !b->hasBottom && b->prefH > 0 && !b->bottomReferenced) {
        b->bottom = b->y + (double)b->prefH; b->hasBottom = 1;
        b->cy = b->y + (double)b->prefH * 0.5; b->hasCY = 1;
    } else if (b->hasCY && !b->hasY && !b->hasBottom && b->prefH > 0) {
        b->y = b->cy - (double)b->prefH * 0.5; b->hasY = 1;
        b->bottom = b->cy + (double)b->prefH * 0.5; b->hasBottom = 1;
    } else if (b->hasBottom && !b->hasY && b->prefH > 0 && !b->topConstrained) {
        b->y = b->bottom - (double)b->prefH; b->hasY = 1;
        b->cy = b->y + (double)b->prefH * 0.5; b->hasCY = 1;
    }
}

/* The frame a child would have in this view if only its autoresizing mask applied, in the parent's
   (non-flipped, origin at the bottom left) coordinates. */
- (NSRect)_autoresizedFrameForParentWidth:(int)W height:(int)H {
    NSRect f = _designFrame;
    NSSize base = _superview ? _superview->_designFrame.size : NSMakeSize((CGFloat)W, (CGFloat)H);
    CGFloat dW = (CGFloat)W - base.width;
    CGFloat dH = (CGFloat)H - base.height;
    NSUInteger m = self.autoresizingMask;

    int nx = ((m & NSViewMinXMargin) ? 1 : 0) + ((m & NSViewWidthSizable) ? 1 : 0) + ((m & NSViewMaxXMargin) ? 1 : 0);
    if (nx > 0) {
        CGFloat share = dW / (CGFloat)nx;
        if (m & NSViewMinXMargin) f.origin.x += share;
        if (m & NSViewWidthSizable) f.size.width += share;
    }
    int ny = ((m & NSViewMinYMargin) ? 1 : 0) + ((m & NSViewHeightSizable) ? 1 : 0) + ((m & NSViewMaxYMargin) ? 1 : 0);
    if (ny > 0) {
        CGFloat share = dH / (CGFloat)ny;
        if (m & NSViewMinYMargin) f.origin.y += share;
        if (m & NSViewHeightSizable) f.size.height += share;
    }
    if (f.size.width < 0.0) f.size.width = 0.0;
    if (f.size.height < 0.0) f.size.height = 0.0;
    return f;
}

/* The solver measures by running with a 1 px tall view: the controls pinned to both ends then show how much
   more height the chain needs. Nothing is allocated, and the nested measure calls this makes are not dry runs. */
static BOOL g_fittingDryRun;
static int g_fittingNeededHeight;

- (int)_fittingHeightForWidth:(int)width {
    if (g_fittingDryRun || _layoutConstraints.count == 0 || _subviews.count == 0) return 0;
    g_fittingDryRun = YES;
    g_fittingNeededHeight = 0;
    [self _layoutSubviewsWidth:width height:1];
    g_fittingDryRun = NO;
    return g_fittingNeededHeight;
}

/* Positions every subview: Auto Layout constraints where there are some, the (autoresized) frame
   for anything the constraints leave open. */
- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    size_t subviewCount = _subviews.count;
    size_t constraintCount = _layoutConstraints.count;
    if (subviewCount == 0 || !_gtkWidget) return;
    if (getenv("CRIOLLO_DEBUG_LAYOUT")) {
        fprintf(stderr, "[layout] %s %p %dx%d subviews=%zu constraints=%zu\n",
                class_getName(object_getClass(self)), (__bridge void *)self, W, H, subviewCount, constraintCount);
    }

    int originalH = H;
    BOOL retried = NO;
retry:;
    _CRLayoutBox *boxes = (_CRLayoutBox *)calloc(subviewCount, sizeof(_CRLayoutBox));
    if (!boxes) return;

    for (size_t i = 0; i < subviewCount; i++) {
        NSView *v = _subviews[i];
        boxes[i].view = v;
        [v _preferredAutoLayoutSizeWidth:&boxes[i].prefW height:&boxes[i].prefH];
        /* "width >= 200" is a minimum the view takes when nothing makes it wider, as the layout engine of AppKit
           settles on the smallest solution: the positions that hang off its far edge need it from the start */
        for (size_t cIdx = 0; cIdx < constraintCount; cIdx++) {
            NSLayoutConstraint *c = _layoutConstraints[cIdx];
            if (!c || !c->_active || c->_hasSecond || c->_relation <= 0 || c->_firstView != v) continue;
            if (c->_firstKind == _CRAnchorWidth && boxes[i].prefW < (int)(c->_constant + 0.5)) boxes[i].prefW = (int)(c->_constant + 0.5);
        }
    }

    for (size_t cIdx = 0; cIdx < constraintCount; cIdx++) {
        NSLayoutConstraint *c = _layoutConstraints[cIdx];
        if (!c || !c->_active || !c->_hasSecond || !c->_secondView) continue;
        for (size_t i = 0; i < subviewCount; i++) {
            if (boxes[i].view == c->_firstView && c->_secondView != self) {
                /* Same rule as for far edges below: only a stretchy view is defined by its neighbour
                   chain; a rigid one (a label, a button) is placed from whichever edge is known */
                GtkWidget *fw = [boxes[i].view _gtkWidget];
                BOOL flexH = boxes[i].prefW <= 1 || (fw && gtk_widget_get_hexpand(fw));
                BOOL flexV = boxes[i].prefH <= 1 || (fw && gtk_widget_get_vexpand(fw));
                if (c->_firstKind == _CRAnchorLeading && flexH) boxes[i].leftConstrained = 1;
                if (c->_firstKind == _CRAnchorTop && flexV) boxes[i].topConstrained = 1;
            }
        }
        for (size_t i = 0; i < subviewCount; i++) {
            if (boxes[i].view != c->_secondView) continue;
            /* Only a view that can stretch (it expands, or has no natural size) gets its far edge from
               the constraint chain; a control with a natural size keeps it and its neighbour stretches */
            GtkWidget *gw = [boxes[i].view _gtkWidget];
            BOOL flexH = boxes[i].prefW <= 1 || (gw && gtk_widget_get_hexpand(gw));
            BOOL flexV = boxes[i].prefH <= 1 || (gw && gtk_widget_get_vexpand(gw));
            if (c->_secondKind == _CRAnchorTrailing && flexH) boxes[i].rightReferenced = 1;
            if (c->_secondKind == _CRAnchorBottom && flexV) boxes[i].bottomReferenced = 1;
        }
    }

    for (int pass = 0; pass < 16 && constraintCount > 0; pass++) {
        if (pass == 8) {
            /* Second phase: a view whose size the constraints leave open takes its frame size (or its
               natural size), so constraints that hang off its far edge can resolve too */
            for (size_t i = 0; i < subviewCount; i++) {
                _CRLayoutBox *b = &boxes[i];
                NSRect fr = [b->view _autoresizedFrameForParentWidth:W height:H];
                BOOL wOpen = !b->hasW && !(b->hasX && b->hasRight) && !(b->hasCX && (b->hasX || b->hasRight));
                BOOL hOpen = !b->hasH && !(b->hasY && b->hasBottom) && !(b->hasCY && (b->hasY || b->hasBottom));
                if (wOpen) {
                    double ow = fr.size.width > 0.0 ? fr.size.width : (double)b->prefW;
                    if (ow > 0.0) { b->w = ow; b->hasW = 1; }
                }
                if (hOpen) {
                    double oh = fr.size.height > 0.0 ? fr.size.height : (double)b->prefH;
                    if (oh > 0.0) { b->h = oh; b->hasH = 1; }
                }
            }
        }
        for (size_t cIdx = 0; cIdx < constraintCount; cIdx++) {
            NSLayoutConstraint *c = _layoutConstraints[cIdx];
            if (!c || !c->_active) continue;
            NSView *v1 = c->_firstView;
            if (!v1) continue;
            _CRLayoutBox *b1 = NULL;
            for (size_t i = 0; i < subviewCount; i++) {
                if (boxes[i].view == v1) { b1 = &boxes[i]; break; }
            }
            /* A weak constraint (a priority below required) decides only what the others leave open: it never
               replaces an edge that has a value (a required constraint that is resolved later replaces its value).
               When firstView is self (e.g. "superview.bottom == child.bottom"), let reverse-solve fill child's open edge. */
            if (c.priority < NSLayoutPriorityRequired) {
                if (b1) {
                    if (_cr_box_has_anchor(b1, c->_firstKind)) continue;
                } else if (v1 != self || !c->_hasSecond || !c->_secondView) {
                    continue;
                }
            }
            /* Reverse solve: "A.top = B.bottom + 2" with A known pins B.bottom when B has no value yet,
               which is how a view above a fixed-height bar gets its extent. */
            if (c->_hasSecond && c->_secondView && c->_secondView != self) {
                double v1val = 0.0, v2val = 0.0;
                if (_cr_eval_anchor(self, W, H, boxes, subviewCount, v1, c->_firstKind, &v1val) &&
                    !_cr_eval_anchor(self, W, H, boxes, subviewCount, c->_secondView, c->_secondKind, &v2val)) {
                    for (size_t i = 0; i < subviewCount; i++) {
                        if (boxes[i].view == c->_secondView) {
                            /* only a view that can stretch is defined by its neighbour; a rigid one (a button with
                               a natural size) is placed by its own constraints */
                            GtkWidget *tw = [boxes[i].view _gtkWidget];
                            BOOL horizontal = c->_secondKind == _CRAnchorLeading || c->_secondKind == _CRAnchorTrailing || c->_secondKind == _CRAnchorCenterX;
                            BOOL flexible = horizontal ? (boxes[i].prefW <= 1 || (tw && gtk_widget_get_hexpand(tw)))
                                                       : (boxes[i].prefH <= 1 || (tw && gtk_widget_get_vexpand(tw)));
                            /* a rigid view gets this only late, when its own constraints could not place it */
                            if (!flexible && horizontal && pass < 9) break;
                            double m = c->_multiplier != 0.0 ? (double)c->_multiplier : 1.0;
                            _cr_apply_anchor(&boxes[i], c->_secondKind, (v1val - (double)c->_constant) / m);
                            break;
                        }
                    }
                }
            }
            if (!b1) continue;
            if (c->_hasSecond && c->_relation != 0 &&
                (c->_firstKind == _CRAnchorLeading || c->_firstKind == _CRAnchorTrailing)) {
                /* "leading >= other.trailing + 20" is a bound: a view with a natural width (a button) keeps it
                   instead of being stretched to make the bound an equality */
                GtkWidget *rw = [b1->view _gtkWidget];
                if (b1->prefW > 1 && !(rw && gtk_widget_get_hexpand(rw))) continue;
            }
            if (!c->_hasSecond) {
                /* <= and >= constants are bounds; they are applied after solving */
                if (c->_relation == 0) {
                    _cr_apply_anchor(b1, c->_firstKind, (double)c->_constant);
                }
            } else {
                NSView *v2 = c->_secondView;
                double val2 = 0.0;
                if (v2 && _cr_eval_anchor(self, W, H, boxes, subviewCount, v2, c->_secondKind, &val2)) {
                    _cr_apply_anchor(b1, c->_firstKind, val2 * (double)c->_multiplier + (double)c->_constant);
                }
            }
        }
        for (size_t i = 0; i < subviewCount; i++) {
            _cr_propagate_box(&boxes[i]);
        }
    }

    /* A chain of controls pinned to both ends of this view needs the sum of their natural heights. When the
       view is too short (controls taller than the design assumed, for example another theme or font), the
       solver would squeeze the one with a free height down to nothing and the rows would overlap. Measure
       the shortfall, solve again in a view that is tall enough and ask the window to grow by it. */
    if (!retried) {
        double deficit = 0.0;
        for (size_t i = 0; i < subviewCount; i++) {
            _CRLayoutBox *b = &boxes[i];
            if (b->prefH <= 1 || !b->hasY || !b->hasBottom) continue;
            GtkWidget *bw = [b->view _gtkWidget];
            if (bw && gtk_widget_get_vexpand(bw)) continue;
            BOOL explicitHeight = NO;
            for (size_t cIdx = 0; cIdx < constraintCount; cIdx++) {
                NSLayoutConstraint *c = _layoutConstraints[cIdx];
                if (c && c->_active && c->_firstView == b->view && c->_firstKind == _CRAnchorHeight) { explicitHeight = YES; break; }
            }
            if (explicitHeight) continue;
            int needH = b->prefH;
            if (bw && gtk_widget_get_request_mode(bw) == GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH) {
                int allocW = b->hasW ? (int)(b->w + 0.5)
                                     : (b->hasX && b->hasRight ? (int)(b->right - b->x + 0.5) : 0);
                if (allocW > 0) {
                    int minW = 0, minH = 0, natH = 0;
                    gtk_widget_measure(bw, GTK_ORIENTATION_HORIZONTAL, -1, &minW, NULL, NULL, NULL);
                    int measureW = allocW > minW ? allocW : minW;
                    gtk_widget_measure(bw, GTK_ORIENTATION_VERTICAL, measureW, &minH, &natH, NULL, NULL);
                    int hfw = natH > 0 ? natH : minH;
                    if (hfw > needH) needH = hfw;
                }
            }
            double h = b->bottom - b->y;
            if (h < (double)needH) deficit += (double)needH - h;
        }
        /* Rows that are not pinned to the bottom just run past it. On a tab page, where the content would be
           drawn outside the tab view's frame, ask the window for the missing height: the tab view is then
           made taller by the next layout. Not inside a scroll view, whose document is meant to be taller. */
        if (deficit < 1.0 && constraintCount > 0 && !g_fittingDryRun) {
            BOOL inTab = NO, inScroll = NO;
            /* A tab page is not linked to its tab view as a subview, so look at the GTK parents */
            for (GtkWidget *p = _gtkWidget; p; p = gtk_widget_get_parent(p)) {
                if (GTK_IS_SCROLLED_WINDOW(p)) { inScroll = YES; break; }
                if (GTK_IS_NOTEBOOK(p)) { inTab = YES; break; }
            }
            if (inTab && !inScroll) {
                double lowest = 0.0;
                for (size_t i = 0; i < subviewCount; i++) {
                    _CRLayoutBox *b = &boxes[i];
                    double edge = b->hasBottom ? b->bottom : (b->hasY ? b->y + (double)MAX(b->prefH, 0) : 0.0);
                    if (edge > lowest) lowest = edge;
                }
                double overflow = lowest - (double)H;
                if (overflow >= 2.0 && overflow < 120.0) {
                    if (getenv("CRIOLLO_DEBUG_LAYOUT")) {
                        fprintf(stderr, "[layout] %s page content runs %d px past its bottom, asking the window for room\n",
                                class_getName(object_getClass(self)), (int)(overflow + 0.5));
                    }
                    NSWindow *win = self.window ?: _cr_window_for_widget(_gtkWidget);
                    [win _requestContentGrowBy:(int)(overflow + 0.5)];
                }
            }
        }
        if (g_fittingDryRun) {
            /* Only measuring: report the height this chain needs and leave without allocating */
            g_fittingNeededHeight = deficit >= 1.0 ? H + (int)(deficit + 0.99) : 0;
            free(boxes);
            return;
        }
        if (deficit >= 1.0 && deficit < 600.0) {
            GtkWidget *parent = gtk_widget_get_parent(_gtkWidget);
            if (!(parent && GTK_IS_VIEWPORT(parent))) {
                if (getenv("CRIOLLO_DEBUG_LAYOUT")) {
                    fprintf(stderr, "[layout] %s is %d px too short for its controls, solving again with %d\n",
                            class_getName(object_getClass(self)), (int)(deficit + 0.5), H + (int)(deficit + 0.5));
                }
                free(boxes);
                H += (int)(deficit + 0.5);
                retried = YES;
                [self.window _requestContentGrowBy:H - originalH];
                goto retry;
            }
        }
    }

    for (size_t i = 0; i < subviewCount; i++) {
        _CRLayoutBox *b = &boxes[i];

        /* Anything the constraints left open comes from the view's frame and autoresizing mask */
        NSRect fr = [b->view _autoresizedFrameForParentWidth:W height:H];
        BOOL flipped = [self isFlipped];
        BOOL haveFrame = fr.size.width > 0.0 || fr.size.height > 0.0;
        BOOL xOpen = !b->hasX && !b->hasRight && !b->hasCX;
        BOOL yOpen = !b->hasY && !b->hasBottom && !b->hasCY;
        BOOL wOpen = !b->hasW && !(b->hasX && b->hasRight) && !(b->hasCX && (b->hasX || b->hasRight));
        BOOL hOpen = !b->hasH && !(b->hasY && b->hasBottom) && !(b->hasCY && (b->hasY || b->hasBottom));

        int x = b->hasX ? (int)(b->x + 0.5) : (xOpen && haveFrame ? (int)(fr.origin.x + 0.5) : 0);
        int y = b->hasY ? (int)(b->y + 0.5)
                        : (yOpen && haveFrame ? (int)((flipped ? fr.origin.y : (CGFloat)H - fr.origin.y - fr.size.height) + 0.5) : 0);
        int w = b->hasW ? (int)(b->w + 0.5) : (b->hasX && b->hasRight ? (int)(b->right - b->x + 0.5)
                                              : (wOpen && fr.size.width > 0.0 ? (int)(fr.size.width + 0.5) : b->prefW));
        int h = b->hasH ? (int)(b->h + 0.5) : (b->hasY && b->hasBottom ? (int)(b->bottom - b->y + 0.5)
                                              : (hOpen && fr.size.height > 0.0 ? (int)(fr.size.height + 0.5) : b->prefH));
        /* Apply single-constant bounds ("width <= 10000", "height >= 20") */
        for (size_t cIdx = 0; cIdx < constraintCount; cIdx++) {
            NSLayoutConstraint *c = _layoutConstraints[cIdx];
            if (!c || !c->_active || c->_hasSecond || c->_relation == 0 || c->_firstView != b->view) continue;
            int bound = (int)(c->_constant + 0.5);
            int *dim = (c->_firstKind == _CRAnchorWidth) ? &w : (c->_firstKind == _CRAnchorHeight) ? &h : NULL;
            if (!dim) continue;
            if (c->_relation < 0 && *dim > bound) *dim = bound;
            if (c->_relation > 0 && *dim < bound) *dim = bound;
        }
        if (getenv("CRIOLLO_DEBUG_LAYOUT")) {
            fprintf(stderr, "[layout]   %s #%zu -> x=%d y=%d w=%d h=%d | pref %dx%d | has x%d r%d cx%d w%d y%d b%d cy%d h%d | open x%d y%d w%d h%d\n",
                    class_getName(object_getClass(b->view)), i, x, y, w, h, b->prefW, b->prefH,
                    b->hasX, b->hasRight, b->hasCX, b->hasW, b->hasY, b->hasBottom, b->hasCY, b->hasH,
                    xOpen, yOpen, wOpen, hOpen);
        }
        if (w < 1) w = 1;
        if (h < 1) h = 1;

        /* The allocated frame; the design frame (the autoresizing basis) is left alone */
        [b->view _allocateInParentX:x y:y width:w height:h];
    }

    free(boxes);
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
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeScrollWheel;
    ev.scrollingDeltaX = -dx;
    ev.scrollingDeltaY = -dy;
    ev.deltaX = -dx;
    ev.deltaY = -dy;
    [slider scrollWheel:ev];
    return TRUE;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0.0, 100.0, 1.0);
    gtk_scale_set_draw_value(GTK_SCALE(scale), FALSE);
    gtk_widget_set_hexpand(scale, TRUE);
    GtkEventController *scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
    gtk_event_controller_set_propagation_phase(scroll, GTK_PHASE_CAPTURE);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_slider_scroll_cb), (__bridge void *)self);
    gtk_widget_add_controller(scale, scroll);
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

/* --- NSStackView (GTK4 GtkBox) --- */

@implementation NSStackView {
    NSUserInterfaceLayoutOrientation _orientation;
    CGFloat _spacing;
    NSEdgeInsets _edgeInsets;
    void **_arrangedSubviews;
    size_t _subviewCount;
    size_t _subviewCapacity;
}

- (GtkWidget *)_createGtkWidget {
    return gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _orientation = NSUserInterfaceLayoutOrientationVertical;
    }
    return self;
}

- (void)dealloc {
    for (size_t i = 0; i < _subviewCount; i++) {
        NSView *v = (__bridge_transfer NSView *)_arrangedSubviews[i];
        (void)v;
    }
    free(_arrangedSubviews);
}

- (NSUserInterfaceLayoutOrientation)orientation { return _orientation; }
- (void)setOrientation:(NSUserInterfaceLayoutOrientation)orientation {
    _orientation = orientation;
    if (_gtkWidget) {
        GtkOrientation gtkOrient = (orientation == NSUserInterfaceLayoutOrientationHorizontal)
            ? GTK_ORIENTATION_HORIZONTAL
            : GTK_ORIENTATION_VERTICAL;
        gtk_orientable_set_orientation(GTK_ORIENTABLE(_gtkWidget), gtkOrient);
        [self _updateChildExpand];
    }
}

- (CGFloat)spacing { return _spacing; }
- (void)setSpacing:(CGFloat)spacing {
    _spacing = spacing;
    if (_gtkWidget) {
        gtk_box_set_spacing(GTK_BOX(_gtkWidget), (gint)spacing);
    }
}

- (NSEdgeInsets)edgeInsets { return _edgeInsets; }
- (void)setEdgeInsets:(NSEdgeInsets)edgeInsets {
    _edgeInsets = edgeInsets;
    if (_gtkWidget) {
        gtk_widget_set_margin_top(_gtkWidget, (gint)edgeInsets.top);
        gtk_widget_set_margin_start(_gtkWidget, (gint)edgeInsets.left);
        gtk_widget_set_margin_bottom(_gtkWidget, (gint)edgeInsets.bottom);
        gtk_widget_set_margin_end(_gtkWidget, (gint)edgeInsets.right);
    }
}

+ (instancetype)stackViewWithViews:(NSArray<NSView *> *)views {
    NSStackView *sv = [[self alloc] initWithFrame:NSZeroRect];
    for (NSView *v in views) {
        [sv addArrangedSubview:v];
    }
    return sv;
}

- (NSArray<NSView *> *)arrangedSubviews {
    NSMutableArray<NSView *> *arr = [NSMutableArray arrayWithCapacity:_subviewCount];
    for (size_t i = 0; i < _subviewCount; i++) {
        NSView *v = (__bridge NSView *)_arrangedSubviews[i];
        if (v) [arr addObject:v];
    }
    return arr;
}

- (void)removeArrangedSubview:(NSView *)view {
    if (!view) return;
    for (size_t i = 0; i < _subviewCount; i++) {
        if ((__bridge NSView *)_arrangedSubviews[i] == view) {
            NSView *released = (__bridge_transfer NSView *)_arrangedSubviews[i];
            (void)released;
            for (size_t j = i + 1; j < _subviewCount; j++) {
                _arrangedSubviews[j - 1] = _arrangedSubviews[j];
            }
            _subviewCount--;
            break;
        }
    }
    GtkWidget *child = [view _gtkWidget];
    if (_gtkWidget && child && gtk_widget_get_parent(child) == _gtkWidget) {
        gtk_box_remove(GTK_BOX(_gtkWidget), child);
    }
}

- (void)setHuggingPriority:(NSLayoutPriority)huggingPriority forOrientation:(NSLayoutConstraintOrientation)orientation {
    [self setContentHuggingPriority:huggingPriority forOrientation:orientation];
}

- (void)addArrangedSubview:(NSView *)view {
    if (!view) return;
    if (_subviewCount == _subviewCapacity) {
        size_t newCap = _subviewCapacity ? _subviewCapacity * 2 : 8;
        void **next = (void **)realloc(_arrangedSubviews, newCap * sizeof(void *));
        if (!next) return;
        _arrangedSubviews = next;
        _subviewCapacity = newCap;
    }
    _arrangedSubviews[_subviewCount++] = (__bridge_retained void *)view;
    [view _setSuperview:self];

    GtkWidget *child = [view _gtkWidget];
    if (_gtkWidget && child) {
        gtk_widget_set_hexpand(child, TRUE);
        gtk_box_append(GTK_BOX(_gtkWidget), child);
        [self _updateChildExpand];
    }
}

/* In a horizontal row a view with a width of its own (a width constraint) keeps that width and the other views
   share what is left; in AppKit its hugging priority says the same. Without this every view of a row, such as
   a slider and its 100 px value field, would get an equal share. */
- (void)_updateChildExpand {
    if (!_gtkWidget) return;
    BOOL horizontal = _orientation == NSUserInterfaceLayoutOrientationHorizontal;
    for (size_t i = 0; i < _subviewCount; i++) {
        NSView *v = (__bridge NSView *)_arrangedSubviews[i];
        GtkWidget *child = [v _gtkWidget];
        if (!child) continue;
        int w = 0, h = 0;
        [v _requestedSizeWidth:&w height:&h];
        gtk_widget_set_hexpand(child, !(horizontal && w > 0));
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
    BOOL _changingFirstResponder;
}
- (void)_setFirstResponderInternal:(NSResponder *)responder;
- (void)_rebuildChrome;
- (void)_rebuildMenuBar;
- (void)_applyToolbarVisibility;
- (CGFloat)_chromeHeight;
- (void)_applyWantedContentSize;
- (BOOL)_reconcileContentSize;
- (void)_scheduleReconcile;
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

NSWindow *_cr_window_for_widget(GtkWidget *widget) {
    GtkRoot *root = widget ? gtk_widget_get_root(widget) : NULL;
    if (!root) return nil;
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] _gtkWindowWidget] == (GtkWidget *)root) return g_windows[i];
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

/* The window became or stopped being the active one: tell observers (views draw active/inactive colours) */
/* The button of a view tree with the given key equivalent ("\033" is Escape, "\r" the default button) */
static NSButton *_cr_find_key_button(NSView *root, NSString *key) {
    if ([root isKindOfClass:[NSButton class]] && [[(NSButton *)root keyEquivalent] isEqualToString:key]) {
        return (NSButton *)root;
    }
    for (NSView *sub in root.subviews) {
        NSButton *b = _cr_find_key_button(sub, key);
        if (b) return b;
    }
    return nil;
}

extern BOOL _CRPerformMenuKeyEquivalent(guint keyval, guint state);
extern BOOL _CRRunLocalKeyMonitors(NSEvent *event);
extern void _CRApplyThemeClass(GtkWidget *window);

/* Escape presses the button whose key equivalent is Escape (Cancel), Return the default button */
static gboolean _cr_window_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
    /* local event monitors see the key first (a shortcut field that records the next key pressed) */
    BOOL modifierOnly = (keyval >= GDK_KEY_Shift_L && keyval <= GDK_KEY_Hyper_R) || keyval == GDK_KEY_ISO_Level3_Shift;
    if (!modifierOnly && _CRRunLocalKeyMonitors(_cr_make_key_event(NSEventTypeKeyDown, keyval, keycode, state))) {
        return TRUE;
    }
    if (state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK)) {
        /* Key equivalents of the main menu (Command is Control here). The editing keys stay with a text field or
           text view that has the focus: they do their own cut, copy, paste, select all and undo. */
        GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
        BOOL editing = NO;
        for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
            if (GTK_IS_EDITABLE(p) || GTK_IS_TEXT_VIEW(p)) { editing = YES; break; }
        }
        guint lower = gdk_keyval_to_lower(keyval);
        BOOL editingKey = (state & GDK_CONTROL_MASK) && !(state & (GDK_ALT_MASK | GDK_SUPER_MASK)) &&
                          (lower == GDK_KEY_x || lower == GDK_KEY_c || lower == GDK_KEY_v || lower == GDK_KEY_a ||
                           lower == GDK_KEY_z || lower == GDK_KEY_y);
        if (editing && editingKey) return FALSE;
        return _CRPerformMenuKeyEquivalent(keyval, state) ? TRUE : FALSE;
    }
    NSWindow *window = (__bridge NSWindow *)user_data;
    NSString *key = nil;
    if (keyval == GDK_KEY_Escape) key = @"\033";
    else if (keyval == GDK_KEY_Return || keyval == GDK_KEY_KP_Enter) key = @"\r";
    if (!key) return FALSE;
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
    for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
        /* Return in a text view is a new line, on a focused button it is that button's own press */
        if (keyval != GDK_KEY_Escape && (GTK_IS_TEXT_VIEW(p) || GTK_IS_BUTTON(p))) return FALSE;
        /* Escape or Return while a cell is being edited ends the edit, handled by the cell */
        if (GTK_IS_ENTRY(p) && gtk_editable_get_editable(GTK_EDITABLE(p)) &&
            g_object_get_data(G_OBJECT(p), "cr-cell-field")) return FALSE;
    }
    NSButton *button = _cr_find_key_button(window.contentView, key);
    if (!button || !button.enabled) return FALSE;
    [button performClick:nil];
    return TRUE;
}

/* Mouse presses on the window pass through -[NSWindow sendEvent:] first, as in AppKit. If a window
   subclass intercepts the event without calling [super sendEvent:], the GTK sequence is claimed so child
   widgets do not also act on it. */
static void _cr_window_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    NSWindow *win = (__bridge NSWindow *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = win;
    ev.clickCount = (NSInteger)n_press;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    if (btn == 3) ev.type = NSEventTypeRightMouseDown;
    else if (btn == 1) ev.type = NSEventTypeLeftMouseDown;
    else ev.type = NSEventTypeOtherMouseDown;

    GtkWidget *contentWidget = win->_contentView ? [win->_contentView _gtkWidget] : NULL;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (win->_gtkWindow && contentWidget && gtk_widget_compute_point(win->_gtkWindow, contentWidget, &in, &out)) {
        ev.locationInWindow = NSMakePoint(out.x, (CGFloat)gtk_widget_get_height(contentWidget) - out.y);
    } else {
        int wh = win->_gtkWindow ? gtk_widget_get_height(win->_gtkWindow) : 0;
        ev.locationInWindow = NSMakePoint(x, (CGFloat)wh - y);
    }

    BOOL prev = win->_sendEventForwardedToSuper;
    win->_sendEventForwardedToSuper = NO;
    [win sendEvent:ev];
    BOOL forwarded = win->_sendEventForwardedToSuper;
    win->_sendEventForwardedToSuper = prev;
    if (!forwarded) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    }
}

static void _cr_window_active_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow) return;
    BOOL active = gtk_window_is_active(GTK_WINDOW(object)) ? YES : NO;
    if (active) g_lastKeyWindow = win;
    [[NSNotificationCenter defaultCenter] postNotificationName:active ? NSWindowDidBecomeKeyNotification
                                                                      : NSWindowDidResignKeyNotification
                                                        object:win];
}

static void _cr_window_focus_widget_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow || win->_changingFirstResponder) return;
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(object));
    NSView *target = (focus && win->_contentView) ? [win->_contentView _deepestViewContainingGtkWidget:focus] : nil;
    [win _setFirstResponderInternal:target];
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
        _toolbarItems = [NSMutableArray array];
        _cr_window_registry_add(self);
        _gtkWindow = gtk_window_new();
        if (_gtkWindow) {
            _CRApplyThemeClass(_gtkWindow);
            _wantedContentSize = contentRect.size;
            gtk_window_set_default_size(GTK_WINDOW(_gtkWindow),
                                        (gint)contentRect.size.width,
                                        (gint)contentRect.size.height);
            gtk_window_set_resizable(GTK_WINDOW(_gtkWindow),
                                     (style & NSWindowStyleMaskResizable) ? TRUE : FALSE);
            g_signal_connect(_gtkWindow, "notify::is-active", G_CALLBACK(_cr_window_active_cb), (__bridge void *)self);
            g_signal_connect(_gtkWindow, "notify::focus-widget", G_CALLBACK(_cr_window_focus_widget_cb), (__bridge void *)self);
            GtkEventController *keyEquivalents = gtk_event_controller_key_new();
            gtk_event_controller_set_propagation_phase(keyEquivalents, GTK_PHASE_CAPTURE);
            g_signal_connect(keyEquivalents, "key-pressed", G_CALLBACK(_cr_window_key_cb), (__bridge void *)self);
            gtk_widget_add_controller(_gtkWindow, keyEquivalents);

            GtkGesture *winClick = gtk_gesture_click_new();
            gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(winClick), 0);
            gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(winClick), GTK_PHASE_CAPTURE);
            g_signal_connect(winClick, "pressed", G_CALLBACK(_cr_window_pressed_cb), (__bridge void *)self);
            gtk_widget_add_controller(_gtkWindow, GTK_EVENT_CONTROLLER(winClick));

            g_signal_connect(_gtkWindow, "destroy", G_CALLBACK(_cr_window_destroy_cb), (__bridge void *)self);
            g_signal_connect(_gtkWindow, "close-request", G_CALLBACK(_cr_window_close_request_cb), (__bridge void *)self);

            _rootBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
            gtk_window_set_child(GTK_WINDOW(_gtkWindow), _rootBox);
            _frameView = [[_CRWindowFrameView alloc] initWithRootBox:_rootBox window:self];

            _CRAutoLayoutContainerView *defaultContent = [[_CRAutoLayoutContainerView alloc] initWithFrame:contentRect];
            self.contentView = defaultContent;
        }
    }
    return self;
}

- (void)dealloc {
    _cr_window_registry_remove(self);
    _changingFirstResponder = YES;
    _firstResponderView = nil;
    if (_gtkWindow) {
        GtkWidget *win = _gtkWindow;
        _gtkWindow = NULL;
        _CRDisconnectWidgetSignals(win, (__bridge void *)self);
        gtk_window_destroy(GTK_WINDOW(win));
    }
}

- (GtkWidget *)_gtkWindowWidget { return _gtkWindow; }

/* Replaces only the menu bar, after the main menu changed */
- (void)_rebuildMenuBar {
    if (!_gtkWindow || !_rootBox) return;
    if (_menuBarWidget) {
        gtk_box_remove(GTK_BOX(_rootBox), _menuBarWidget);
        _menuBarWidget = NULL;
    }
    /* The main menu belongs to the program's first window. The other windows (Preferences, dialogs) have none:
       a menu bar on each of them is not what a Mac program looks like. */
    if (g_menuWindow == self && NSApp && NSApp.mainMenu) {
        _menuBarWidget = _CRMenuCreateMenuBarWidget(NSApp.mainMenu, _gtkWindow);
        if (_menuBarWidget) gtk_box_prepend(GTK_BOX(_rootBox), _menuBarWidget);
    }
}

/* The height of what Criollo puts above the content inside the GTK window: the menu bar and the toolbar */
- (CGFloat)_chromeHeight {
    CGFloat total = 0.0;
    GtkWidget *parts[2] = { _menuBarWidget, _toolbarWidget };
    for (int i = 0; i < 2; i++) {
        if (!parts[i]) continue;
        int minimum = 0;
        gtk_widget_measure(parts[i], GTK_ORIENTATION_VERTICAL, -1, &minimum, NULL, NULL, NULL);
        total += (CGFloat)minimum;
    }
    return total;
}

/* A view found its controls need more room than it has: make the content area that much taller. The target is
   absolute (the content height now plus the shortfall), so repeated layouts before the resize do not add up. */
- (void)_requestContentGrowBy:(int)extra {
    if (extra < 1 || !_gtkWindow || !_contentView) return;
    GtkWidget *cw = [_contentView _gtkWidget];
    int current = cw ? gtk_widget_get_height(cw) : 0;
    if (current < 1) return;
    CGFloat target = (CGFloat)(current + extra);
    if (getenv("CRIOLLO_DEBUG_LAYOUT")) {
        fprintf(stderr, "[layout] window grow request: content %d + %d, wanted %d\n",
                current, extra, (int)_wantedContentSize.height);
    }
    if (target <= _wantedContentSize.height) return;
    _wantedContentSize.height = target;
    [self _applyWantedContentSize];
}

/* AppKit sizes a window by its content area; GTK sizes it with the chrome included */
- (void)_applyWantedContentSize {
    if (!_gtkWindow || _wantedContentSize.width <= 0.0 || _wantedContentSize.height <= 0.0) return;
    gtk_window_set_default_size(GTK_WINDOW(_gtkWindow),
                                (gint)_wantedContentSize.width,
                                (gint)(_wantedContentSize.height + [self _chromeHeight]));
}

/* The chrome is measured before the window is on screen, and a theme can make it taller once it is. Compare
   the content area the window really has with the one asked for, and make the window taller by the difference. */
- (BOOL)_reconcileContentSize {
    if (!_gtkWindow || !_contentView || _wantedContentSize.height <= 0.0) return NO;
    GtkWidget *cw = [_contentView _gtkWidget];
    if (!cw || !gtk_widget_get_mapped(_gtkWindow)) return NO;
    int actual = gtk_widget_get_height(cw);
    int missing = (int)(_wantedContentSize.height + 0.5) - actual;
    if (actual < 1 || missing < 2 || missing > 400) return NO;
    int dw = 0, dh = 0;
    gtk_window_get_default_size(GTK_WINDOW(_gtkWindow), &dw, &dh);
    if (dh < 1) dh = gtk_widget_get_height(_gtkWindow);
    if (getenv("CRIOLLO_DEBUG_LAYOUT")) {
        fprintf(stderr, "[layout] window content is %d, wanted %d: making the window %d px taller\n",
                actual, (int)(_wantedContentSize.height + 0.5), missing);
    }
    gtk_window_set_default_size(GTK_WINDOW(_gtkWindow), dw, dh + missing);
    return YES;
}

static gboolean _cr_window_reconcile_cb(gpointer user_data) {
    NSWindow *w = (__bridge_transfer NSWindow *)user_data;
    [w _reconcileContentSize];
    return G_SOURCE_REMOVE;
}

/* Checks a few times after the window appears, since sizes settle over several frames */
- (void)_scheduleReconcile {
    if (!_gtkWindow) return;
    int delays[3] = { 150, 500, 1200 };
    for (int i = 0; i < 3; i++) {
        g_timeout_add((guint)delays[i], _cr_window_reconcile_cb, (__bridge_retained void *)self);
    }
}

- (void)_rebuildChrome {
    if (!_gtkWindow || !_rootBox) return;

    if (_menuBarWidget) {
        gtk_box_remove(GTK_BOX(_rootBox), _menuBarWidget);
        _menuBarWidget = NULL;
    }
    if (_toolbarWidget) {
        gtk_box_remove(GTK_BOX(_rootBox), _toolbarWidget);
        _toolbarWidget = NULL;
    }
    if (_contentWidget) {
        gtk_box_remove(GTK_BOX(_rootBox), _contentWidget);
        _contentWidget = NULL;
    }

    if (g_menuWindow == self && NSApp && NSApp.mainMenu) {
        _menuBarWidget = _CRMenuCreateMenuBarWidget(NSApp.mainMenu, _gtkWindow);
        if (_menuBarWidget) {
            gtk_box_append(GTK_BOX(_rootBox), _menuBarWidget);
        }
    }

    [_toolbarItems removeAllObjects];
    if (_toolbar) {
        _toolbarWidget = _CRToolbarCreateWidget(_toolbar, _toolbarItems);
        if (_toolbarWidget) {
            gtk_widget_set_visible(_toolbarWidget, _toolbar.visible ? TRUE : FALSE);
            gtk_box_append(GTK_BOX(_rootBox), _toolbarWidget);
        }
    }

    if (_contentView) {
        _contentWidget = [_contentView _gtkWidget];
        if (_contentWidget) {
            gtk_widget_set_hexpand(_contentWidget, TRUE);
            gtk_widget_set_vexpand(_contentWidget, TRUE);
            gtk_box_append(GTK_BOX(_rootBox), _contentWidget);
        }
    }
    [self _applyWantedContentSize];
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
        gtk_widget_set_visible(_toolbarWidget, _toolbar.visible ? TRUE : FALSE);
        [self _scheduleReconcile];
    }
}

- (NSString *)title { return _title; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    if (_gtkWindow && _title) {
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
    int w = _gtkWindow ? gtk_widget_get_width(_gtkWindow) : 0;
    int h = _gtkWindow ? gtk_widget_get_height(_gtkWindow) : 0;
    return NSMakeRect(0, 0, w > 0 ? (CGFloat)w : _minSize.width, h > 0 ? (CGFloat)h : _minSize.height);
}

- (CGFloat)backingScaleFactor {
    return [[NSScreen mainScreen] backingScaleFactor];
}

- (NSScreen *)screen {
    return [NSScreen mainScreen];
}

- (NSWindow *)sheetParent {
    return nil;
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

- (NSWindow *)attachedSheet { return nil; }
- (NSResponder *)firstResponder { return _firstResponderView ?: self; }

- (void)setFrame:(NSRect)frameRect display:(BOOL)displayFlag animate:(BOOL)animateFlag {
    (void)animateFlag;
    [self setFrame:frameRect display:displayFlag];
}

- (void)sendEvent:(NSEvent *)event {
    (void)event;
    _sendEventForwardedToSuper = YES;
}
- (void)recalculateKeyViewLoop {}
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
    if (_gtkWindow) {
        gtk_widget_set_visible(_gtkWindow, FALSE);
    }
}

- (void)setFrame:(NSRect)frameRect display:(BOOL)flag {
    (void)flag;
    if (_gtkWindow && frameRect.size.width > 0 && frameRect.size.height > 0) {
        /* A frame already includes the chrome (see frameRectForContentRect:) */
        _wantedContentSize = NSMakeSize(frameRect.size.width, frameRect.size.height - [self _chromeHeight]);
        gtk_window_set_default_size(GTK_WINDOW(_gtkWindow),
                                    (gint)frameRect.size.width,
                                    (gint)frameRect.size.height);
        [self _scheduleReconcile];
    }
}

- (void)setContentSize:(NSSize)size {
    if (_gtkWindow && size.width > 0 && size.height > 0) {
        _wantedContentSize = size;
        [self _applyWantedContentSize];
        [self _scheduleReconcile];
    }
}

- (void)beginSheet:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler {
    if (sheetWindow) {
        [sheetWindow makeKeyAndOrderFront:nil];
    }
    if (handler) {
        handler(NSModalResponseOK);
    }
}

- (void)endSheet:(NSWindow *)sheetWindow {
    [self endSheet:sheetWindow returnCode:NSModalResponseOK];
}

- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSModalResponse)returnCode {
    (void)returnCode;
    [sheetWindow close];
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
        if (!g_menuWindow) g_menuWindow = self; /* the first window shown is the program's main window */
        g_lastKeyWindow = self;
        [self _rebuildChrome];
        if (!_countedOpen) {
            _countedOpen = YES;
            _CRAppWindowOpened();
        }
        gtk_window_present(GTK_WINDOW(_gtkWindow));
        [self _scheduleReconcile];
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
    [self _setFirstResponderInternal:responder];
    _changingFirstResponder = YES;
    if (_firstResponderView && [_firstResponderView isKindOfClass:[NSView class]]) {
        GtkWidget *w = [(NSView *)_firstResponderView _gtkWidget];
        if (w) {
            gtk_widget_grab_focus(w);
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
    if (!_gtkWindow || !gtk_widget_get_visible(_gtkWindow)) return;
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
}

- (void)performClose:(id)sender {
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
    if (_gtkWindow) gtk_window_minimize(GTK_WINDOW(_gtkWindow));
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
    if (gtk_window_is_fullscreen(GTK_WINDOW(_gtkWindow))) gtk_window_unfullscreen(GTK_WINDOW(_gtkWindow));
    else gtk_window_fullscreen(GTK_WINDOW(_gtkWindow));
}

@end
