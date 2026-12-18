/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#define CR_CASSOWARY_IMPLEMENTATION
#import "CRCassowary.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <math.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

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
    _CRAnchorHeight,
    _CRAnchorFirstBaseline
} _CRAnchorKind;

@interface NSLayoutConstraint () {
@public
    __weak NSView *_firstView;
    _CRAnchorKind _firstKind;
    __weak NSView *_secondView;
    _CRAnchorKind _secondKind;
    __weak NSView *_ownerView;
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

- (void)setConstant:(CGFloat)constant {
    if (constant == _constant) return;
    _constant = constant;
    if (!_active) return;
    NSView *v1 = _firstView;
    if (!_hasSecond && v1) {
        [v1 _syncSizeConstraints];
    }
    NSView *target = _ownerView ?: (v1 ?: _secondView);
    [target _invalidateAutoLayout];
}

- (CGFloat)constant {
    return _constant;
}

- (void)setActive:(BOOL)active {
    if (active == _active) return;
    _active = active;
    NSView *v1 = _firstView;
    NSView *v2 = _secondView;

    if (!active) {
        NSView *owner = _ownerView;
        _ownerView = nil;
        if (owner) {
            [owner _removeConstraint:self];
        }
        if (!_hasSecond && v1) {
            [v1 _syncSizeConstraints];
        }
        [(owner ?: (v1 ?: v2)) _invalidateAutoLayout];
        return;
    }

    NSView *container = nil;
    if (v1 && v2 && v1 != v2) {
        /* A constraint between two views belongs to their nearest common ancestor, which may be one of
           them (a view tied to its own child is evaluated by that view itself). */
        for (NSView *x = v1; x && !container; x = x.superview) {
            for (NSView *y = v2; y; y = y.superview) {
                if (x == y) { container = x; break; }
            }
        }
    }
    if (!container) {
        /* Single-view constraints (width/height == C, width == height) live directly on v1 so they
           survive activation before v1 is added to a superview. */
        container = v1 ?: v2;
    }
    if (container) {
        _ownerView = container;
        [container _addConstraint:self];
    }
    if (!_hasSecond && v1) {
        [v1 _syncSizeConstraints];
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

/* The characters of a function key (arrows, Page Up, Delete...) are one UTF-16 unit in the private use area, 0xF700
   and up. ApeKitten's NSString counts bytes, so such a string would be 3 long with 0xEF as its first character, and a
   program checking `characters.length == 1` and `characterAtIndex:0` (as the playlist's keyDown: does) would ignore
   the key. This string reports the single unit AppKit does. */
@interface _CRKeyString : NSString {
    NSString *_utf8Text;
    unichar _unit;
}
- (instancetype)initWithUnit:(unichar)unit;
@end

@implementation _CRKeyString
- (instancetype)initWithUnit:(unichar)unit {
    self = [super init];
    if (self) {
        char utf8[8] = {0};
        gint n = g_unichar_to_utf8((gunichar)unit, utf8);
        utf8[n] = '\0';
        _utf8Text = [NSString stringWithUTF8String:utf8];
        _unit = unit;
    }
    return self;
}
- (const char *)UTF8String { return [_utf8Text UTF8String]; }
- (NSUInteger)length { return 1; }
- (unichar)characterAtIndex:(NSUInteger)index { return index == 0 ? _unit : 0; }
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
    if (getenv("APEKITTEN_DEBUG_EVENTS")) {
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
    /* the event a tracking loop got is the current one until the handler it runs in returns (which puts the
       event of the press back) */
    else if (found) _CRSetCurrentEvent(found);
    if (getenv("APEKITTEN_DEBUG_EVENTS")) {
        fprintf(stderr, "[events] nextEventMatchingMask:0x%lx -> %s\n", (unsigned long)mask,
                found ? [[NSString stringWithFormat:@"type %ld at %.0f,%.0f", (long)found.type,
                          found.locationInWindow.x, found.locationInWindow.y] UTF8String] : "nil");
    }
    return found;
}

/* --- Input to views ---
   The NSEvent builders and the dispatch bodies in this section are the same for both backends. The GTK 4 callbacks
   (per-view controllers, below) and the GTK 3 input router of the toplevel (gtk3/CRInput.m; a windowless GTK 3 widget
   gets no events, so there is one router per window instead) only translate their GTK events and call these. */

/* GDK numbers the buttons 1 (primary), 2 (middle), 3 (secondary), 8 (back), 9 (forward); AppKit 0 (left), 1 (right),
   2 (other, middle), 3, 4, ... (the buttons which follow). 4 to 7 are the wheel in GDK and never come here. */
static NSInteger _cr_button_number(guint gdkButton) {
    switch (gdkButton) {
        case 1: return 0;
        case 3: return 1;
        case 2: return 2;
        default: return gdkButton >= 8 ? (NSInteger)gdkButton - 5 : 2;
    }
}

/* The modifier keys of a GDK state */
NSEventModifierFlags _CRModifierFlagsFromGdk(GdkModifierType state) {
    NSEventModifierFlags flags = 0;
    if (state & GDK_SHIFT_MASK) flags |= NSEventModifierFlagShift;
    if (state & GDK_CONTROL_MASK) flags |= NSEventModifierFlagControl;
    if (state & GDK_ALT_MASK) flags |= NSEventModifierFlagOption;
    if (state & GDK_SUPER_MASK) flags |= NSEventModifierFlagCommand;
    if (state & GDK_LOCK_MASK) flags |= NSEventModifierFlagCapsLock;
    return flags;
}

extern NSUInteger _CRPressedButtonsMask;

/* The bit of a button in +[NSEvent pressedMouseButtons]: the AppKit button number */
static NSUInteger _cr_button_bit(guint btn) {
    NSInteger n = _cr_button_number(btn);
    return n < 32 ? ((NSUInteger)1 << n) : 0;
}

/* The press of a button other than the left and the right one which has not been released yet, for the GTK 4 motion
   callback (it has no drag gesture for these buttons) */
static __weak NSView *g_otherPressView;
static guint g_otherPressButton;
static NSPoint g_otherPressPoint;

/* A button went down on a view (point: window coordinates, Y up). YES if some responder took the press (a mouseDown:
   which does not hand it on to super), NO if it went through the whole chain: GTK 3 lets the native widgets have a
   press nobody took. */
BOOL _CRViewMouseDown(NSView *view, guint btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    _CRPressedButtonsMask |= _cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
    if (getenv("APEKITTEN_DEBUG_EVENTS")) {
        fprintf(stderr, "[events] press button %u clicks %d modifiers 0x%lx on %s at %.0f,%.0f%s\n", btn, nPress,
                (unsigned long)ev.modifierFlags,
                class_getName(object_getClass(view)), ev.locationInWindow.x, ev.locationInWindow.y,
                ([view isKindOfClass:[NSControl class]] && ![(NSControl *)view isEnabled]) ? " (disabled)" : "");
    }
    g_cr_mouse_unhandled = NO;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (btn == 3) {
        ev.type = NSEventTypeRightMouseDown;
        g_otherPressView = view;
        g_otherPressButton = btn;
        g_otherPressPoint = point;
        [view rightMouseDown:ev];
    } else if (btn == 1) {
        ev.type = NSEventTypeLeftMouseDown;
        _cr_tracking_begin();
        [view mouseDown:ev];
        _cr_tracking_end();
    } else {
        /* the middle and the side buttons are the "other" buttons of AppKit: otherMouseDown:, not mouseDown: */
        ev.type = NSEventTypeOtherMouseDown;
        g_otherPressView = view;
        g_otherPressButton = btn;
        g_otherPressPoint = point;
        [view otherMouseDown:ev];
    }
    _CRSetCurrentEvent(prevEvent);
    BOOL unhandled = g_cr_mouse_unhandled;
    g_cr_mouse_unhandled = NO;
    return !unhandled;
}

void _CRViewMouseUp(NSView *view, guint btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    _CRPressedButtonsMask &= ~_cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
    if (btn == 3) {
        ev.type = NSEventTypeRightMouseUp;
        if (g_otherPressButton == btn) {
            g_otherPressView = nil;
            g_otherPressButton = 0;
        }
        NSEvent *prevEvent = _CRSetCurrentEvent(ev);
        [view rightMouseUp:ev];
        _CRSetCurrentEvent(prevEvent);
    } else if (btn != 1) {
        ev.type = NSEventTypeOtherMouseUp;
        if (g_otherPressButton == btn) {
            g_otherPressView = nil;
            g_otherPressButton = 0;
        }
        NSEvent *prevEvent = _CRSetCurrentEvent(ev);
        [view otherMouseUp:ev];
        _CRSetCurrentEvent(prevEvent);
    } else {
        ev.type = NSEventTypeLeftMouseUp;
        if (_cr_queue_if_tracking(ev)) return;
        NSEvent *prevEvent = _CRSetCurrentEvent(ev);
        [view mouseUp:ev];
        _CRSetCurrentEvent(prevEvent);
    }
}

/* The pointer moved with a button down (delta: since the last drag event). btn is the GDK button: the left one gives
   mouseDragged:, the right one rightMouseDragged:, the others otherMouseDragged:. */
void _CRViewMouseDraggedButton(NSView *view, guint btn, NSEventModifierFlags flags, NSPoint point, double dx, double dy) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = btn == 3 ? NSEventTypeRightMouseDragged : btn == 1 ? NSEventTypeLeftMouseDragged : NSEventTypeOtherMouseDragged;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
    ev.deltaX = dx;
    ev.deltaY = dy;
    if (btn == 1) {
        if (_cr_queue_if_tracking(ev)) return;
    }
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (btn == 3) [view rightMouseDragged:ev];
    else if (btn == 1) [view mouseDragged:ev];
    else [view otherMouseDragged:ev];
    _CRSetCurrentEvent(prevEvent);
}

void _CRViewMouseDragged(NSView *view, NSEventModifierFlags flags, NSPoint point, double dx, double dy) {
    _CRViewMouseDraggedButton(view, 1, flags, point, dx, dy);
}

/* The pointer moved over the view, no button down; also tells the owners of the view's tracking areas */
void _CRViewMouseMoved(NSView *view, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseMoved;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
    if (_cr_queue_if_tracking(ev)) return;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view mouseMoved:ev];
    for (NSTrackingArea *area in [view->_trackingAreas copy]) {
        if ((area.options & NSTrackingMouseMoved) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseMoved:)]) {
            [area.owner mouseMoved:ev];
        }
    }
    _CRSetCurrentEvent(prevEvent);
}

void _CRViewMouseEntered(NSView *view, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseEntered;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view mouseEntered:ev];
    for (NSTrackingArea *area in [view->_trackingAreas copy]) {
        if ((area.options & NSTrackingMouseEnteredAndExited) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseEntered:)]) {
            [area.owner mouseEntered:ev];
        }
    }
    _CRSetCurrentEvent(prevEvent);
}

void _CRViewMouseExited(NSView *view) {
    _CRMouseLocation = NSMakePoint(-1e6, -1e6);
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseExited;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view mouseExited:ev];
    for (NSTrackingArea *area in [view->_trackingAreas copy]) {
        if ((area.options & NSTrackingMouseEnteredAndExited) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseExited:)]) {
            [area.owner mouseExited:ev];
        }
    }
    _CRSetCurrentEvent(prevEvent);
}

/* The wheel: GTK reports scrolling up as a negative delta; AppKit's scrollingDeltaY is positive for up (and for
   left). YES if some responder took it (see _CRViewMouseDown). */
BOOL _CRViewScroll(NSView *view, double dx, double dy) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeScrollWheel;
    ev.scrollingDeltaX = -dx;
    ev.scrollingDeltaY = -dy;
    ev.deltaX = -dx;
    ev.deltaY = -dy;
    g_cr_mouse_unhandled = NO;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view scrollWheel:ev];
    _CRSetCurrentEvent(prevEvent);
    BOOL unhandled = g_cr_mouse_unhandled;
    g_cr_mouse_unhandled = NO;
    return !unhandled;
}

/* The modifier flag a key changes when it is pressed or released alone (Shift, Control, Alt and AltGr as Option, Super
   as Command, Caps Lock), 0 for any other key */
NSEventModifierFlags _CRKeyModifierFlag(guint keyval) {
    switch (keyval) {
        case GDK_KEY_Shift_L: case GDK_KEY_Shift_R: return NSEventModifierFlagShift;
        case GDK_KEY_Control_L: case GDK_KEY_Control_R: return NSEventModifierFlagControl;
        case GDK_KEY_Alt_L: case GDK_KEY_Alt_R: case GDK_KEY_Meta_L: case GDK_KEY_Meta_R:
        case GDK_KEY_ISO_Level3_Shift: return NSEventModifierFlagOption;
        case GDK_KEY_Super_L: case GDK_KEY_Super_R: case GDK_KEY_Hyper_L: case GDK_KEY_Hyper_R:
            return NSEventModifierFlagCommand;
        case GDK_KEY_Caps_Lock: return NSEventModifierFlagCapsLock;
        default: return 0;
    }
}

/* A modifier key went down or up alone: -flagsChanged: of the window's first responder, with the modifier flags as they
   are after the key (the state of a GDK key event is the one before it). Caps Lock is a toggle: the press changes it,
   its release is no change. Local event monitors for NSEventMaskFlagsChanged see it first. */
void _CRWindowFlagsChanged(NSWindow *window, guint keyval, guint keycode, GdkModifierType state, BOOL press) {
    NSEventModifierFlags bit = _CRKeyModifierFlag(keyval);
    if (!bit || !window) return;
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (bit == NSEventModifierFlagCapsLock) {
        if (!press) return;
        flags ^= bit;
    } else if (press) {
        flags |= bit;
    } else {
        flags &= ~bit;
    }
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeFlagsChanged;
    ev.window = window;
    ev.keyCode = (unsigned short)keycode;
    ev.modifierFlags = flags;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (!_CRRunLocalKeyMonitors(ev)) [window.firstResponder flagsChanged:ev];
    _CRSetCurrentEvent(prevEvent);
}

NSEvent *_CRMakeKeyEvent(NSEventType type, guint keyval, guint keycode, GdkModifierType state) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = type;
    ev.keyCode = (unsigned short)keycode;
    ev.modifierFlags = _CRModifierFlagsFromGdk(state);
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
        ev.characters = special >= 0xF700 ? [[_CRKeyString alloc] initWithUnit:special]
                                          : [NSString stringWithFormat:@"%c", (char)special];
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

/* A key went down for the view which has the keyboard focus. As in AppKit, a keyDown: that does not hand the event on
   (to super or the next responder) consumes it (YES: GTK must not handle the key any more); one that does, with
   nobody taking it, leaves it to GTK's default handling: focus navigation with Tab and the arrows, the default
   button, and so on (NO). */
BOOL _CRViewKeyDown(NSView *view, guint keyval, guint keycode, GdkModifierType state) {
    /* a modifier key alone is no key down in AppKit: it is flagsChanged: (see _CRWindowFlagsChanged), which GTK still
       gets to see */
    if (_CRKeyModifierFlag(keyval) != 0) return NO;
    g_cr_key_down_unhandled = NO;
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyDown, keyval, keycode, state);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view keyDown:ev];
    _CRSetCurrentEvent(prevEvent);
    BOOL unhandled = g_cr_key_down_unhandled;
    g_cr_key_down_unhandled = NO;
    return !unhandled;
}

void _CRViewKeyUp(NSView *view, guint keyval, guint keycode, GdkModifierType state) {
    if (_CRKeyModifierFlag(keyval) != 0) return;
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyUp, keyval, keycode, state);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view keyUp:ev];
    _CRSetCurrentEvent(prevEvent);
}

#if CR_GTK == 4
/* Input to views, GTK 4: per-view controllers and their callbacks. */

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
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeRightMouseDown;
    ev.window = view.window;
    ev.clickCount = (NSInteger)n_press;
    ev.buttonNumber = 1;
    ev.modifierFlags = _cr_gesture_modifiers(GTK_GESTURE(gesture));
    ev.locationInWindow = [view _windowPointFromGtkX:out.x y:out.y];
    _CRMouseLocation = ev.locationInWindow;
    gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view rightMouseDown:ev];
    _CRSetCurrentEvent(prevEvent);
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
    _CRPressedButtonsMask &= ~(NSUInteger)1; /* the drag gesture is the left button's: it is up */
    if (g_trackingDepth <= 0) return;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeLeftMouseUp;
    ev.locationInWindow = [view _windowPointFromGtkX:view->_dragStartX + offset_x y:view->_dragStartY + offset_y];
    _CRMouseLocation = ev.locationInWindow;
    _cr_queue_if_tracking(ev);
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
    if (g_otherPressView && g_otherPressButton && g_otherPressButton <= 3 && gtk_event_controller_get_current_event(base) &&
        !(gtk_event_controller_get_current_event_state(base) & (GDK_BUTTON2_MASK | GDK_BUTTON3_MASK))) {
        g_otherPressView = nil; /* the release did not reach us */
        g_otherPressButton = 0;
    }
    if (g_otherPressView && g_otherPressButton) {
        /* the right or another button is held: the pointer drags (the click gesture of the view is the only one for
           these buttons, there is no drag gesture) and the view which got the press gets the drag */
        double dx = point.x - g_otherPressPoint.x, dy = g_otherPressPoint.y - point.y;
        g_otherPressPoint = point;
        GdkModifierType state = gtk_event_controller_get_current_event_state(base);
        _CRViewMouseDraggedButton(g_otherPressView, g_otherPressButton, _CRModifierFlagsFromGdk(state), point, dx, dy);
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
    return _CRViewKeyDown((__bridge NSView *)user_data, keyval, keycode, state) ? TRUE : FALSE;
}

static void _cr_view_key_released_cb(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
                                     GdkModifierType state, gpointer user_data) {
    static _CREventRing g_keyReleasedEvents;
    if (_cr_event_already_handled(GTK_EVENT_CONTROLLER(ctrl), &g_keyReleasedEvents)) return;
    _CRViewKeyUp((__bridge NSView *)user_data, keyval, keycode, state);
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
- (id)safeAreaLayoutGuide {
    NSLayoutGuide *g = [[NSLayoutGuide alloc] init];
    g.owningView = self;
    return g;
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
    for (NSView *anc = sv; anc; anc = anc->_superview) {
        if (!anc->_layoutConstraints) continue;
        for (NSInteger i = (NSInteger)anc->_layoutConstraints.count - 1; i >= 0; i--) {
            NSLayoutConstraint *c = anc->_layoutConstraints[(NSUInteger)i];
            if (c->_firstView == self || c->_secondView == self) {
                c->_active = NO;
                c->_ownerView = nil;
                [anc->_layoutConstraints removeObjectAtIndex:(NSUInteger)i];
            }
        }
    }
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
- (void)invalidateIntrinsicContentSize { [self _invalidateAutoLayout]; }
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

- (void)_syncSizeConstraints {
    int reqW = -1, reqH = -1, maxW = 0;
    NSSize intrinsic = [self intrinsicContentSize];
    if (intrinsic.width > 0.0) reqW = (int)intrinsic.width;
    if (intrinsic.height > 0.0) reqH = (int)intrinsic.height;

    if (_layoutConstraints) {
        for (NSLayoutConstraint *c in _layoutConstraints) {
            if (!c->_active || c->_hasSecond || c->_firstView != self) continue;
            if (c->_firstKind == _CRAnchorWidth) {
                if (c->_relation < 0) {
                    int bound = (int)c->_constant;
                    if (bound > 0 && (maxW == 0 || bound < maxW)) maxW = bound;
                } else if (c->_relation >= 0) {
                    int val = (int)c->_constant;
                    if (val > reqW) reqW = val;
                }
            } else if (c->_firstKind == _CRAnchorHeight) {
                if (c->_relation >= 0) {
                    int val = (int)c->_constant;
                    if (val > reqH) reqH = val;
                }
            }
        }
    }
    _maxRequestedWidth = maxW;
    if (reqW != _requestedWidth || reqH != _requestedHeight) {
        [self _applyRequestedSizeWidth:reqW height:reqH];
    }
}

- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (orientation == NSLayoutConstraintOrientationHorizontal) {
        _huggingH = priority;
    } else {
        _huggingV = priority;
    }
    [self _invalidateAutoLayout];
}

- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (orientation == NSLayoutConstraintOrientationHorizontal) {
        _compressionResistanceH = priority;
    } else {
        _compressionResistanceV = priority;
    }
    [self _invalidateAutoLayout];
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

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (NSSize)fittingSize {
    if (_gtkWidget && _cr_widget_is_view_container(_gtkWidget) &&
        !((_CRAutoLayoutGtkWidget *)_gtkWidget)->has_custom_layout &&
        (_subviews.count > 0 || _layoutConstraints.count > 0)) {
        int minW = 0, natW = 0, minH = 0, natH = 0;
        _cr_gtk_measure(_gtkWidget, GTK_ORIENTATION_HORIZONTAL, -1, &minW, &natW);
        _cr_gtk_measure(_gtkWidget, GTK_ORIENTATION_VERTICAL, natW > 0 ? natW : -1, &minH, &natH);
        return NSMakeSize((CGFloat)natW, (CGFloat)natH);
    }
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
- (NSLayoutYAxisAnchor *)firstBaselineAnchor { return [self _yAnchor:_CRAnchorFirstBaseline]; }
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

/* --- The bodies of the widget of an Auto Layout container (Cassowary-driven) ---
   The type itself and its entry points in GTK are in gtk3/ and gtk4/CRViewWidget.m (see gtk/_cr_backend.h); they call
   the _cr_al_*_impl and _cr_view_* functions here. */

static BOOL _cr_widget_is_al_root(GtkWidget *widget) {
    if (!widget) return NO;
    GtkWidget *parent = gtk_widget_get_parent(widget);
    if (!parent || !_cr_widget_is_view_container(parent)) return YES;
    return ((_CRAutoLayoutGtkWidget *)parent)->has_custom_layout ? YES : NO;
}

/* Forward declarations of Cassowary tree solver entry points (defined below) */
static void _cr_al_measure_tree(NSView *root, GtkOrientation orientation, int for_size,
                                int *outMin, int *outNat);
static void _cr_al_allocate_tree(NSView *root, int W, int H);
static void _cr_al_allocate_solved_children(NSView *parent);

GtkSizeRequestMode _cr_al_get_request_mode_impl(GtkWidget *widget) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (self->objc_container && !self->has_custom_layout && _cr_widget_is_al_root(widget)) {
        NSView *view = (__bridge NSView *)self->objc_container;
        if (view->_subviews.count > 0 || view->_layoutConstraints.count > 0) {
            return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
        }
    }
    return GTK_SIZE_REQUEST_CONSTANT_SIZE;
}

void _cr_al_measure_impl(GtkWidget *widget, GtkOrientation orientation, int for_size, int *minimum, int *natural) {
    *minimum = 0;
    *natural = 0;
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (!self->objc_container || self->has_custom_layout) return;
    if (!_cr_widget_is_al_root(widget)) return;

    NSView *view = (__bridge NSView *)self->objc_container;
    if (view->_subviews.count == 0 && view->_layoutConstraints.count == 0) {
        NSSize intrinsic = [view intrinsicContentSize];
        if (orientation == GTK_ORIENTATION_HORIZONTAL && intrinsic.width > 0.0) {
            *minimum = *natural = (int)ceil(intrinsic.width);
        } else if (orientation == GTK_ORIENTATION_VERTICAL && intrinsic.height > 0.0) {
            *minimum = *natural = (int)ceil(intrinsic.height);
        }
        return;
    }

    int minSz = 0, natSz = 0;
    _cr_al_measure_tree(view, orientation, for_size, &minSz, &natSz);
    if (minSz < 0) minSz = 0;
    if (natSz < minSz) natSz = minSz;

    /* Inside a GtkViewport without horizontal scrolling, report minimum as natural width so
       the viewport sizes the document to the visible width and wraps content instead of clipping. */
    GtkWidget *parent = gtk_widget_get_parent(widget);
    if (parent && GTK_IS_VIEWPORT(parent)) {
        if (orientation == GTK_ORIENTATION_HORIZONTAL) {
            NSScrollView *sv = view.enclosingScrollView;
            if (!sv || !sv.hasHorizontalScroller) {
                natSz = minSz;
            }
        } else {
            /* Vertical inside viewport: minimum == natural so the scrollbar covers all content. */
            minSz = natSz;
        }
    }

    *minimum = minSz;
    *natural = natSz;
}

void _cr_al_allocate_impl(GtkWidget *widget, int width, int height) {
    _CRAutoLayoutGtkWidget *self = (_CRAutoLayoutGtkWidget *)widget;
    if (self->objc_container && width > 0 && height > 0) {
        NSView *view = (__bridge NSView *)self->objc_container;
        [view _noteAllocatedWidth:width height:height];
        if (self->has_custom_layout) {
            [view _layoutSubviewsWidth:width height:height];
        } else if (_cr_widget_is_al_root(widget)) {
            _cr_al_allocate_tree(view, width, height);
        } else {
            _cr_al_allocate_solved_children(view);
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

/* --- Unified Tree-Wide Cassowary Auto Layout Engine --- */

typedef struct {
    NSView * __unsafe_unretained view;
    int parentIdx;
    cr_var_t vL, vT, vW, vH;
    BOOL isLeaf;
    BOOL isWrapping;
    BOOL hasIntrinsicW;
    BOOL hasIntrinsicH;
    int minW, natW, minH, natH;
    cr_cons_t cMinH, cCrH, cHugH;
    BOOL hasExplicitX;
    BOOL hasExplicitY;
    BOOL hasExplicitW; // a width constraint of its own (not a position)
    BOOL hasExplicitH;
    BOOL inContainer;
    BOOL visible;
    cr_var_t vBase; // first text baseline, made on demand; 0 when there is none
} _CRLayoutNode;

struct _CRLayoutSolveCtx {
    cr_solver_t *solver;
    _CRLayoutNode *nodes;
    int count;
    int cap;
    BOOL isMeasure;
};

static int _cr_layout_ctx_find(_CRLayoutSolveCtx *ctx, NSView *view) {
    for (int i = 0; i < ctx->count; i++) {
        if (ctx->nodes[i].view == view) return i;
    }
    return -1;
}

void _cr_layout_ctx_get_vars(_CRLayoutSolveCtx *ctx, NSView *view,
                             uint32_t *outL, uint32_t *outT, uint32_t *outW, uint32_t *outH) {
    int idx = _cr_layout_ctx_find(ctx, view);
    if (idx < 0) {
        if (outL) *outL = 0;
        if (outT) *outT = 0;
        if (outW) *outW = 0;
        if (outH) *outH = 0;
        return;
    }
    if (outL) *outL = ctx->nodes[idx].vL;
    if (outT) *outT = ctx->nodes[idx].vT;
    if (outW) *outW = ctx->nodes[idx].vW;
    if (outH) *outH = ctx->nodes[idx].vH;
}

uint32_t _cr_layout_ctx_new_var(_CRLayoutSolveCtx *ctx) {
    return cr_var_new(ctx->solver);
}

int _cr_layout_ctx_add_eq(_CRLayoutSolveCtx *ctx,
                          const uint32_t *vars, const double *coeffs, int n,
                          double constant, int rel, double priority) {
    if (n <= 0 || n > 16) return -1;
    cr_term_t terms[16];
    for (int i = 0; i < n; i++) {
        terms[i].var = vars[i];
        terms[i].coeff = coeffs[i];
    }
    cr_rel_t r = rel < 0 ? CR_LE : (rel > 0 ? CR_GE : CR_EQ);
    return cr_add_constraint(ctx->solver, terms, n, constant, r, priority, NULL);
}

/* The variable holding the first text baseline of a view, or 0 when neither the view nor a descendant has
   one. A container takes the baseline of its first subview that has one. */
uint32_t _cr_layout_ctx_baseline_var(_CRLayoutSolveCtx *ctx, NSView *view) {
    int idx = _cr_layout_ctx_find(ctx, view);
    if (idx < 0 || !ctx->nodes[idx].visible) return 0;
    _CRLayoutNode *nd = &ctx->nodes[idx];
    if (nd->vBase) return nd->vBase;

    GtkWidget *gw = view->_gtkWidget;
    int minH = 0, natH = 0, minBase = -1, natBase = -1;
    if (gw && gtk_widget_get_visible(gw)) {
        _cr_gtk_measure_baseline(gw, GTK_ORIENTATION_VERTICAL, -1, &minH, &natH, &minBase, &natBase);
    }
    if (natBase < 0 && natH > 0 && _cr_popup_list_is_widget(gw)) {
        /* the popup button reports no baseline; its text is one line, centred */
        natBase = _cr_popup_list_baseline(gw, natH);
    }
    if (natBase >= 0) {
        nd->vBase = cr_var_new(ctx->solver);
        /* Controls centre their text in extra height. The height of a wrapping label depends on its width,
           so there the offset is taken from the top. */
        double heightShare = nd->isWrapping ? 0.0 : 0.5;
        cr_term_t terms[3] = { { nd->vBase, 1.0 }, { nd->vT, -1.0 }, { nd->vH, -heightShare } };
        cr_add_constraint(ctx->solver, terms, 3, -((double)natBase - heightShare * (double)natH), CR_EQ,
                          CR_REQUIRED, NULL);
        return nd->vBase;
    }

    for (NSView *sub in view.subviews) {
        cr_var_t base = _cr_layout_ctx_baseline_var(ctx, sub);
        if (base) {
            nd->vBase = base;
            break;
        }
    }
    return nd->vBase;
}

static int _cr_ctx_add_node(_CRLayoutSolveCtx *ctx, NSView *view, int parentIdx, BOOL inContainer) {
    if (ctx->count == ctx->cap) {
        int ncap = ctx->cap ? ctx->cap * 2 : 32;
        _CRLayoutNode *nn = (_CRLayoutNode *)realloc(ctx->nodes, (size_t)ncap * sizeof(_CRLayoutNode));
        if (!nn) return -1;
        ctx->nodes = nn;
        ctx->cap = ncap;
    }
    int idx = ctx->count++;
    _CRLayoutNode *nd = &ctx->nodes[idx];
    memset(nd, 0, sizeof(*nd));
    nd->view = view;
    nd->parentIdx = parentIdx;
    nd->vL = cr_var_new(ctx->solver);
    nd->vT = cr_var_new(ctx->solver);
    nd->vW = cr_var_new(ctx->solver);
    nd->vH = cr_var_new(ctx->solver);
    nd->inContainer = inContainer;
    nd->visible = !view->_hidden;

    /* Dimensions are always >= 0 */
    cr_term_t tw = { nd->vW, 1.0 };
    cr_term_t th = { nd->vH, 1.0 };
    cr_add_constraint(ctx->solver, &tw, 1, 0.0, CR_GE, CR_REQUIRED, NULL);
    cr_add_constraint(ctx->solver, &th, 1, 0.0, CR_GE, CR_REQUIRED, NULL);

    GtkWidget *gw = view->_gtkWidget;
    BOOL isContainer = _cr_widget_is_view_container(gw) && !((_CRAutoLayoutGtkWidget *)gw)->has_custom_layout;
    BOOL isStackOrGrid = [view isKindOfClass:[NSStackView class]] || [view isKindOfClass:[NSGridView class]];
    if (isContainer && (view->_subviews.count > 0 || isStackOrGrid)) {
        nd->isLeaf = NO;
        for (NSView *sub in view->_subviews) {
            _cr_ctx_add_node(ctx, sub, idx, isStackOrGrid);
        }
    } else {
        nd->isLeaf = YES;
    }
    return idx;
}

static void _cr_ctx_measure_leaf(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd) {
    NSView *v = nd->view;
    GtkWidget *gw = v->_gtkWidget;
    if (!gw) return;

    NSSize intrinsic = [v intrinsicContentSize];
    BOOL hasW = (intrinsic.width != NSViewNoIntrinsicMetric && intrinsic.width >= 0.0);
    BOOL hasH = (intrinsic.height != NSViewNoIntrinsicMetric && intrinsic.height >= 0.0);
    int minW = hasW ? (int)ceil(intrinsic.width) : 0;
    int natW = minW;
    int minH = hasH ? (int)ceil(intrinsic.height) : 0;
    int natH = minH;

    if (!hasW || !hasH) {
        if ([v isKindOfClass:[NSScrollView class]] ||
            [v isKindOfClass:[NSSplitView class]] ||
            [v isKindOfClass:[NSImageView class]]) {
            /* Stretchy containers / image views have no intrinsic size */
        } else if ([v isKindOfClass:[NSBox class]]) {
            if (!hasW) { hasW = YES; minW = natW = 1; }
            if (!hasH) { hasH = YES; minH = natH = 2; }
        } else if ([v isKindOfClass:[NSProgressIndicator class]]) {
            if (!hasW) { hasW = YES; minW = natW = 32; }
            if (!hasH) { hasH = YES; minH = natH = 32; }
        } else if ([v isKindOfClass:[NSSlider class]]) {
            int gMinW = 0, gNatW = 0, gMinH = 0, gNatH = 0;
            _cr_gtk_measure(gw, GTK_ORIENTATION_HORIZONTAL, -1, &gMinW, &gNatW);
            _cr_gtk_measure(gw, GTK_ORIENTATION_VERTICAL, -1, &gMinH, &gNatH);
            if ([(NSSlider *)v isVertical]) {
                if (!hasW) { hasW = YES; minW = gMinW; natW = gNatW > gMinW ? gNatW : gMinW; }
                if (!hasH) { minH = gMinH; natH = 0; }
            } else {
                if (!hasW) { minW = gMinW; natW = 0; }
                if (!hasH) { hasH = YES; minH = gMinH; natH = gNatH > gMinH ? gNatH : gMinH; }
            }
        } else if ([v isKindOfClass:[NSTabView class]]) {
            /* NSTabView enforces its tab pages' minimum size, but stretches freely to fill
               available space (never hugging against sibling buttons/controls). */
            int gMinW = 0, gNatW = 0, gMinH = 0, gNatH = 0;
            _cr_gtk_measure(gw, GTK_ORIENTATION_HORIZONTAL, -1, &gMinW, &gNatW);
            _cr_gtk_measure(gw, GTK_ORIENTATION_VERTICAL, -1, &gMinH, &gNatH);
            if (!hasW) { minW = gMinW; natW = 0; }
            if (!hasH) { minH = gMinH; natH = 0; }
        } else if (!_cr_widget_is_view_container(gw)) {
            int gMinW = 0, gNatW = 0, gMinH = 0, gNatH = 0;
            _cr_gtk_measure(gw, GTK_ORIENTATION_HORIZONTAL, -1, &gMinW, &gNatW);
            _cr_gtk_measure(gw, GTK_ORIENTATION_VERTICAL, -1, &gMinH, &gNatH);
            if (!hasW) {
                hasW = (gNatW > 0 || gMinW > 0);
                minW = gMinW;
                natW = gNatW > gMinW ? gNatW : gMinW;
                int textW = [v isKindOfClass:[NSTextField class]] ? [(NSTextField *)v _staticTextWidth] : -1;
                if (textW >= 0) {
                    natW = textW;
                    if (minW > natW) minW = natW;
                }
            }
            if (!hasH) {
                hasH = (gNatH > 0 || gMinH > 0);
                minH = gMinH;
                natH = gNatH > gMinH ? gNatH : gMinH;
            }
            if (gtk_widget_get_request_mode(gw) == GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH) {
                nd->isWrapping = YES;
            }
        }
    }

    nd->hasIntrinsicW = hasW;
    nd->hasIntrinsicH = hasH;
    nd->minW = minW;
    nd->natW = natW;
    nd->minH = minH;
    nd->natH = natH;

    double crH = (double)v->_compressionResistanceH;
    double hugH = (double)v->_huggingH;
    double crV = (double)v->_compressionResistanceV;
    double hugV = (double)v->_huggingV;
    if (crH >= CR_REQUIRED) crH = 999.0;
    if (hugH >= CR_REQUIRED) hugH = 999.0;
    if (crV >= CR_REQUIRED) crV = 999.0;
    if (hugV >= CR_REQUIRED) hugV = 999.0;

    cr_term_t tw = { nd->vW, 1.0 };
    cr_term_t th = { nd->vH, 1.0 };

    if (minW > 0) {
        double minPri = (crH >= 250.0) ? 900.0 : crH;
        cr_add_constraint(ctx->solver, &tw, 1, -(double)minW, CR_GE, minPri, NULL);
    }
    if (hasW && natW > 0) {
        cr_add_constraint(ctx->solver, &tw, 1, -(double)natW, CR_GE, crH, NULL);
        cr_add_constraint(ctx->solver, &tw, 1, -(double)natW, CR_LE, hugH, NULL);
    }

    if (minH > 0) {
        double minPri = (crV >= 250.0) ? 900.0 : crV;
        cr_add_constraint(ctx->solver, &th, 1, -(double)minH, CR_GE, minPri, &nd->cMinH);
    }
    if (hasH && natH > 0) {
        cr_add_constraint(ctx->solver, &th, 1, -(double)natH, CR_GE, crV, &nd->cCrH);
        cr_add_constraint(ctx->solver, &th, 1, -(double)natH, CR_LE, hugV, &nd->cHugH);
    }
}

static void _cr_anchor_terms(const _CRLayoutNode *nd, _CRAnchorKind kind, double scale,
                             cr_term_t *terms, int *nt) {
    switch (kind) {
        case _CRAnchorLeading:
            terms[(*nt)++] = (cr_term_t){ nd->vL, scale };
            break;
        case _CRAnchorTrailing:
            terms[(*nt)++] = (cr_term_t){ nd->vL, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vW, scale };
            break;
        case _CRAnchorTop:
            terms[(*nt)++] = (cr_term_t){ nd->vT, scale };
            break;
        case _CRAnchorBottom:
            terms[(*nt)++] = (cr_term_t){ nd->vT, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vH, scale };
            break;
        case _CRAnchorCenterX:
            terms[(*nt)++] = (cr_term_t){ nd->vL, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vW, scale * 0.5 };
            break;
        case _CRAnchorFirstBaseline:
            if (nd->vBase) {
                terms[(*nt)++] = (cr_term_t){ nd->vBase, scale };
                break;
            }
            /* no text in this view: its centre */
            /* fallthrough */
        case _CRAnchorCenterY:
            terms[(*nt)++] = (cr_term_t){ nd->vT, scale };
            terms[(*nt)++] = (cr_term_t){ nd->vH, scale * 0.5 };
            break;
        case _CRAnchorWidth:
            terms[(*nt)++] = (cr_term_t){ nd->vW, scale };
            break;
        case _CRAnchorHeight:
            terms[(*nt)++] = (cr_term_t){ nd->vH, scale };
            break;
    }
}

static BOOL _cr_anchor_is_x(_CRAnchorKind kind) {
    return kind == _CRAnchorLeading || kind == _CRAnchorTrailing ||
           kind == _CRAnchorCenterX || kind == _CRAnchorWidth;
}

static void _cr_ctx_emit_autoresizing(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd) {
    if (nd->parentIdx < 0) return;
    _CRLayoutNode *pnd = &ctx->nodes[nd->parentIdx];
    NSView *v = nd->view;
    NSView *p = pnd->view;
    NSRect f = v->_designFrame;
    if (f.size.width <= 0.0 && f.size.height <= 0.0) return;

    NSSize base = p->_designFrame.size;
    NSUInteger m = v.autoresizingMask;

    if (!nd->hasExplicitX) {
        int nx = ((m & NSViewMinXMargin) ? 1 : 0) + ((m & NSViewWidthSizable) ? 1 : 0) + ((m & NSViewMaxXMargin) ? 1 : 0);
        double kMinX = (nx > 0 && (m & NSViewMinXMargin)) ? (1.0 / (double)nx) : 0.0;
        double kW    = (nx > 0 && (m & NSViewWidthSizable)) ? (1.0 / (double)nx) : 0.0;

        /* v.L - p.L - kMinX * p.W == f.x - kMinX * base.w */
        cr_term_t tL[3] = { { nd->vL, 1.0 }, { pnd->vL, -1.0 }, { pnd->vW, -kMinX } };
        cr_add_constraint(ctx->solver, tL, kMinX != 0.0 ? 3 : 2,
                          -(f.origin.x - kMinX * base.width), CR_EQ, 995.0, NULL);

        /* v.W - kW * p.W == f.w - kW * base.w */
        cr_term_t tW[2] = { { nd->vW, 1.0 }, { pnd->vW, -kW } };
        cr_add_constraint(ctx->solver, tW, kW != 0.0 ? 2 : 1,
                          -(f.size.width - kW * base.width), CR_EQ, 995.0, NULL);
    }

    if (!nd->hasExplicitY) {
        int ny = ((m & NSViewMinYMargin) ? 1 : 0) + ((m & NSViewHeightSizable) ? 1 : 0) + ((m & NSViewMaxYMargin) ? 1 : 0);
        double kMinY = (ny > 0 && (m & NSViewMinYMargin)) ? (1.0 / (double)ny) : 0.0;
        double kH    = (ny > 0 && (m & NSViewHeightSizable)) ? (1.0 / (double)ny) : 0.0;

        /* v.H - kH * p.H == f.h - kH * base.h */
        cr_term_t tH[2] = { { nd->vH, 1.0 }, { pnd->vH, -kH } };
        cr_add_constraint(ctx->solver, tH, kH != 0.0 ? 2 : 1,
                          -(f.size.height - kH * base.height), CR_EQ, 995.0, NULL);

        if ([p isFlipped]) {
            /* v.T - p.T - kMinY * p.H == f.y - kMinY * base.h */
            cr_term_t tT[3] = { { nd->vT, 1.0 }, { pnd->vT, -1.0 }, { pnd->vH, -kMinY } };
            cr_add_constraint(ctx->solver, tT, kMinY != 0.0 ? 3 : 2,
                              -(f.origin.y - kMinY * base.height), CR_EQ, 995.0, NULL);
        } else {
            /* Non-flipped: top = p.T + p.H - (y + h)
               => v.T - p.T - (1 - kMinY - kH) * p.H == -(f.y + f.h) + (kMinY + kH) * base.h */
            double kTop = 1.0 - kMinY - kH;
            double cTop = -(f.origin.y + f.size.height) + (kMinY + kH) * base.height;
            cr_term_t tT[3] = { { nd->vT, 1.0 }, { pnd->vT, -1.0 }, { pnd->vH, -kTop } };
            cr_add_constraint(ctx->solver, tT, fabs(kTop) > 1e-9 ? 3 : 2,
                              -cTop, CR_EQ, 995.0, NULL);
        }
    }
}

/* The size of the frame of a view which is laid out by constraints and has only a frame (translatesAutoresizingMask
   still YES): AppKit translates the frame into constraints, so a scroll view made with initWithFrame: in a stack view
   is as big as its frame, not zero. Only an axis on which the view has no size of its own: an intrinsic size or a
   width / height constraint rules. The frame size is a minimum which resists compression with the priority of the
   view, and no maximum: a stack which has room to spare still gives it to a view with no size of its own (a scroll
   view), as it did before, and the constraints of the stack and of the program win. Used for a view in a stack or grid, and for one with a constraint on its position only (the rest of
   the views of a plain superview get their position and size from the autoresizing mask above). */
static void _cr_ctx_emit_frame_size(_CRLayoutSolveCtx *ctx, _CRLayoutNode *nd) {
    NSView *v = nd->view;
    NSSize s = v->_designFrame.size;
    double crH = MIN((double)v->_compressionResistanceH, 999.0);
    double crV = MIN((double)v->_compressionResistanceV, 999.0);
    if (s.width > 0.0 && !nd->hasIntrinsicW && !nd->hasExplicitW) {
        cr_term_t t = { nd->vW, 1.0 };
        cr_add_constraint(ctx->solver, &t, 1, -(double)s.width, CR_GE, crH, NULL);
    }
    if (s.height > 0.0 && !nd->hasIntrinsicH && !nd->hasExplicitH) {
        cr_term_t t = { nd->vH, 1.0 };
        cr_add_constraint(ctx->solver, &t, 1, -(double)s.height, CR_GE, crV, NULL);
    }
}

static void _cr_ctx_update_wrapping_leaves(_CRLayoutSolveCtx *ctx) {
    for (int i = 0; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        if (!nd->isWrapping || !nd->visible) continue;
        GtkWidget *gw = nd->view->_gtkWidget;
        if (!gw) continue;

        int solvedW = (int)floor(cr_var_value(ctx->solver, nd->vW) + 0.5);
        if (solvedW <= 0) continue;
        int measureW = solvedW > nd->minW ? solvedW : nd->minW;
        int minH2 = 0, natH2 = 0;
        _cr_gtk_measure(gw, GTK_ORIENTATION_VERTICAL, measureW, &minH2, &natH2);
        int h2 = natH2 > 0 ? natH2 : minH2;
        if (h2 == nd->natH && minH2 == nd->minH) continue;

        if (nd->cMinH) { cr_remove_constraint(ctx->solver, nd->cMinH); nd->cMinH = 0; }
        if (nd->cCrH)  { cr_remove_constraint(ctx->solver, nd->cCrH);  nd->cCrH = 0; }
        if (nd->cHugH) { cr_remove_constraint(ctx->solver, nd->cHugH); nd->cHugH = 0; }

        nd->minH = minH2;
        nd->natH = h2;
        double crV = (double)nd->view->_compressionResistanceV;
        double hugV = (double)nd->view->_huggingV;
        if (crV >= CR_REQUIRED) crV = 999.0;
        if (hugV >= CR_REQUIRED) hugV = 999.0;

        cr_term_t th = { nd->vH, 1.0 };
        if (minH2 > 0) {
            double minPri = (crV >= 250.0) ? 900.0 : crV;
            cr_add_constraint(ctx->solver, &th, 1, -(double)minH2, CR_GE, minPri, &nd->cMinH);
        }
        if (h2 > 0) {
            cr_add_constraint(ctx->solver, &th, 1, -(double)h2, CR_GE, crV, &nd->cCrH);
            cr_add_constraint(ctx->solver, &th, 1, -(double)h2, CR_LE, hugV, &nd->cHugH);
        }
    }
}

static BOOL _cr_is_descendant(NSView *candidate, NSView *ancestor) {
    if (!candidate || !ancestor) return NO;
    for (NSView *p = candidate->_superview; p; p = p->_superview) {
        if (p == ancestor) return YES;
    }
    return NO;
}

static void _cr_ctx_build(_CRLayoutSolveCtx *ctx, NSView *root, BOOL isMeasure) {
    memset(ctx, 0, sizeof(*ctx));
    ctx->solver = cr_solver_new();
    ctx->isMeasure = isMeasure;
    _cr_ctx_add_node(ctx, root, -1, NO);

    /* Root origin is always (0, 0) */
    cr_term_t tL0 = { ctx->nodes[0].vL, 1.0 };
    cr_term_t tT0 = { ctx->nodes[0].vT, 1.0 };
    cr_add_constraint(ctx->solver, &tL0, 1, 0.0, CR_EQ, CR_REQUIRED, NULL);
    cr_add_constraint(ctx->solver, &tT0, 1, 0.0, CR_EQ, CR_REQUIRED, NULL);

    /* 1. Leaf intrinsic sizes (hugging + compression resistance) */
    for (int i = 0; i < ctx->count; i++) {
        if (ctx->nodes[i].isLeaf && ctx->nodes[i].visible) {
            _cr_ctx_measure_leaf(ctx, &ctx->nodes[i]);
        }
    }

    /* 2. All active NSLayoutConstraints anywhere in the tree (supports cross-hierarchy constraints!) */
    for (int i = 0; i < ctx->count; i++) {
        NSView *owner = ctx->nodes[i].view;
        if (!owner->_layoutConstraints) continue;
        for (NSLayoutConstraint *c in owner->_layoutConstraints) {
            if (!c || !c->_active) continue;
            NSView *v1 = c->_firstView;
            if (!v1) continue;
            int idx1 = _cr_layout_ctx_find(ctx, v1);
            if (idx1 < 0) continue;

            int idx2 = -1;
            if (c->_hasSecond) {
                NSView *v2 = c->_secondView;
                if (!v2) continue;
                idx2 = _cr_layout_ctx_find(ctx, v2);
                if (idx2 < 0) continue;
            }

            cr_term_t terms[8];
            int nt = 0;
            if (c->_firstKind == _CRAnchorFirstBaseline) _cr_layout_ctx_baseline_var(ctx, v1);
            if (idx2 >= 0 && c->_secondKind == _CRAnchorFirstBaseline) {
                _cr_layout_ctx_baseline_var(ctx, ctx->nodes[idx2].view);
            }
            _cr_anchor_terms(&ctx->nodes[idx1], c->_firstKind, 1.0, terms, &nt);
            if (idx2 >= 0) {
                double m = c->_multiplier != 0.0 ? (double)c->_multiplier : 1.0;
                _cr_anchor_terms(&ctx->nodes[idx2], c->_secondKind, -m, terms, &nt);
            }
            cr_rel_t rel = c->_relation < 0 ? CR_LE : (c->_relation > 0 ? CR_GE : CR_EQ);
            double pri = (double)c.priority;
            if (pri <= 0.0) pri = CR_REQUIRED;

            if (cr_add_constraint(ctx->solver, terms, nt, -(double)c->_constant, rel, pri, NULL) != 0 &&
                pri >= CR_REQUIRED) {
                /* Graceful fallback if two required constraints conflict: relax to 999 */
                cr_add_constraint(ctx->solver, terms, nt, -(double)c->_constant, rel, 999.0, NULL);
            }

            /* Only mark a view as explicitly constrained on X/Y when the other anchor is NOT a
               descendant of it (a child pinning to its parent does not position the parent in its superview). */
            if (idx2 < 0 || !_cr_is_descendant(ctx->nodes[idx2].view, v1)) {
                if (_cr_anchor_is_x(c->_firstKind)) ctx->nodes[idx1].hasExplicitX = YES;
                else ctx->nodes[idx1].hasExplicitY = YES;
            }
            if (idx2 >= 0 && !_cr_is_descendant(v1, ctx->nodes[idx2].view)) {
                if (_cr_anchor_is_x(c->_secondKind)) ctx->nodes[idx2].hasExplicitX = YES;
                else ctx->nodes[idx2].hasExplicitY = YES;
            }
            /* the size itself, whatever it is tied to */
            if (c->_firstKind == _CRAnchorWidth) ctx->nodes[idx1].hasExplicitW = YES;
            if (c->_firstKind == _CRAnchorHeight) ctx->nodes[idx1].hasExplicitH = YES;
            if (idx2 >= 0 && c->_secondKind == _CRAnchorWidth) ctx->nodes[idx2].hasExplicitW = YES;
            if (idx2 >= 0 && c->_secondKind == _CRAnchorHeight) ctx->nodes[idx2].hasExplicitH = YES;
        }
    }

    /* 3. Container-generated constraints (NSStackView, NSGridView) */
    for (int i = 0; i < ctx->count; i++) {
        if (!ctx->nodes[i].isLeaf) {
            [ctx->nodes[i].view _emitContainerConstraintsIntoSolver:ctx];
        }
    }

    /* 4. Autoresizing mask translation (during allocation) + weak origin tie-breakers */
    for (int i = 1; i < ctx->count; i++) {
        _CRLayoutNode *nd = &ctx->nodes[i];
        if (!isMeasure && nd->view.translatesAutoresizingMaskIntoConstraints && !nd->inContainer) {
            _cr_ctx_emit_autoresizing(ctx, nd);
        }
        if (nd->view.translatesAutoresizingMaskIntoConstraints &&
            (nd->inContainer || nd->hasExplicitX || nd->hasExplicitY)) {
            _cr_ctx_emit_frame_size(ctx, nd);
        }
        _CRLayoutNode *pnd = &ctx->nodes[nd->parentIdx];
        cr_term_t tieL[2] = { { nd->vL, 1.0 }, { pnd->vL, -1.0 } };
        cr_term_t tieT[2] = { { nd->vT, 1.0 }, { pnd->vT, -1.0 } };
        cr_add_constraint(ctx->solver, tieL, 2, 0.0, CR_EQ, 1.0, NULL);
        cr_add_constraint(ctx->solver, tieT, 2, 0.0, CR_EQ, 1.0, NULL);
    }
}

static void _cr_ctx_free(_CRLayoutSolveCtx *ctx) {
    cr_solver_free(ctx->solver);
    free(ctx->nodes);
}

static BOOL _cr_node_is_al_managed(const _CRLayoutNode *nd) {
    return !nd->view.translatesAutoresizingMaskIntoConstraints || nd->inContainer ||
           nd->hasExplicitX || nd->hasExplicitY;
}

static void _cr_al_measure_tree(NSView *root, GtkOrientation orientation, int for_size,
                                int *outMin, int *outNat) {
    _CRLayoutSolveCtx ctx;
    _cr_ctx_build(&ctx, root, YES);

    cr_var_t rootW = ctx.nodes[0].vW;
    cr_var_t rootH = ctx.nodes[0].vH;
    cr_term_t tw = { rootW, 1.0 };
    cr_term_t th = { rootH, 1.0 };

    if (orientation == GTK_ORIENTATION_HORIZONTAL) {
        cr_cons_t cMin = 0;
        cr_add_constraint(ctx.solver, &tw, 1, 0.0, CR_EQ, 850.0, &cMin);
        double minW = cr_var_value(ctx.solver, rootW);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (!nd->visible || !_cr_node_is_al_managed(nd)) continue;
            double r = cr_var_value(ctx.solver, nd->vL) + cr_var_value(ctx.solver, nd->vW);
            if (r > minW) minW = r;
        }
        cr_remove_constraint(ctx.solver, cMin);

        cr_add_constraint(ctx.solver, &tw, 1, 0.0, CR_EQ, 50.0, NULL);
        double natW = cr_var_value(ctx.solver, rootW);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (!nd->visible || !_cr_node_is_al_managed(nd)) continue;
            double r = cr_var_value(ctx.solver, nd->vL) + cr_var_value(ctx.solver, nd->vW);
            if (r > natW) natW = r;
        }
        if (natW < minW) natW = minW;
        *outMin = (int)ceil(minW - 1e-4);
        *outNat = (int)ceil(natW - 1e-4);
    } else {
        if (for_size > 0) {
            cr_add_constraint(ctx.solver, &tw, 1, -(double)for_size, CR_EQ, 999.0, NULL);
        } else {
            cr_add_constraint(ctx.solver, &tw, 1, 0.0, CR_EQ, 50.0, NULL);
        }

        cr_cons_t cNatH = 0;
        cr_add_constraint(ctx.solver, &th, 1, 0.0, CR_EQ, 50.0, &cNatH);
        _cr_ctx_update_wrapping_leaves(&ctx);

        double natH = cr_var_value(ctx.solver, rootH);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (!nd->visible || !_cr_node_is_al_managed(nd)) continue;
            double b = cr_var_value(ctx.solver, nd->vT) + cr_var_value(ctx.solver, nd->vH);
            if (b > natH) natH = b;
        }

        cr_remove_constraint(ctx.solver, cNatH);
        cr_add_constraint(ctx.solver, &th, 1, 0.0, CR_EQ, 850.0, NULL);
        double minH = cr_var_value(ctx.solver, rootH);
        for (int i = 1; i < ctx.count; i++) {
            _CRLayoutNode *nd = &ctx.nodes[i];
            if (!nd->visible || !_cr_node_is_al_managed(nd)) continue;
            double b = cr_var_value(ctx.solver, nd->vT) + cr_var_value(ctx.solver, nd->vH);
            if (b > minH) minH = b;
        }

        if (natH < minH) natH = minH;
        *outMin = (int)ceil(minH - 1e-4);
        *outNat = (int)ceil(natH - 1e-4);
    }

    _cr_ctx_free(&ctx);
}

static void _cr_al_allocate_solved_children(NSView *parent) {
    if (!parent || !parent->_subviews) return;
    for (NSView *sub in parent->_subviews) {
        if (sub->_hidden) continue;
        if (sub->_hasSolvedLayout) {
            [sub _allocateInParentX:sub->_solvedX y:sub->_solvedY width:sub->_solvedW height:sub->_solvedH];
        }
    }
}

static void _cr_al_allocate_tree(NSView *root, int W, int H) {
    if (!root || root->_subviews.count == 0) return;

    _CRLayoutSolveCtx ctx;
    _cr_ctx_build(&ctx, root, NO);

    cr_term_t tw = { ctx.nodes[0].vW, 1.0 };
    cr_term_t th = { ctx.nodes[0].vH, 1.0 };
    if (cr_add_constraint(ctx.solver, &tw, 1, -(double)W, CR_EQ, CR_REQUIRED, NULL) != 0) {
        cr_add_constraint(ctx.solver, &tw, 1, -(double)W, CR_EQ, 999.0, NULL);
    }
    if (cr_add_constraint(ctx.solver, &th, 1, -(double)H, CR_EQ, CR_REQUIRED, NULL) != 0) {
        cr_add_constraint(ctx.solver, &th, 1, -(double)H, CR_EQ, 999.0, NULL);
    }

    _cr_ctx_update_wrapping_leaves(&ctx);

    /* Store parent-relative solved frames on every node in the tree */
    for (int i = 1; i < ctx.count; i++) {
        _CRLayoutNode *nd = &ctx.nodes[i];
        _CRLayoutNode *pnd = &ctx.nodes[nd->parentIdx];
        double px = cr_var_value(ctx.solver, pnd->vL);
        double py = cr_var_value(ctx.solver, pnd->vT);
        double x = cr_var_value(ctx.solver, nd->vL) - px;
        double y = cr_var_value(ctx.solver, nd->vT) - py;
        double w = cr_var_value(ctx.solver, nd->vW);
        double h = cr_var_value(ctx.solver, nd->vH);

        NSView *v = nd->view;
        v->_solvedX = (int)floor(x + 0.5);
        v->_solvedY = (int)floor(y + 0.5);
        v->_solvedW = (int)floor(w + 0.5);
        v->_solvedH = (int)floor(h + 0.5);
        if (v->_solvedW < 1) v->_solvedW = 1;
        if (v->_solvedH < 1) v->_solvedH = 1;
        v->_hasSolvedLayout = YES;

        if (getenv("APEKITTEN_DEBUG_LAYOUT")) {
            fprintf(stderr, "[cassowary] %s -> (%d,%d %dx%d) parent=%s\n",
                    class_getName(object_getClass(v)),
                    v->_solvedX, v->_solvedY, v->_solvedW, v->_solvedH,
                    class_getName(object_getClass(pnd->view)));
        }
    }

    _cr_ctx_free(&ctx);

    /* Allocate direct children of root; nested containers allocate their own from _solved* */
    _cr_al_allocate_solved_children(root);
}

/* The container behaviour (subviews, constraints, solver) lives on NSView itself, so any view can host
   subviews. _CRAutoLayoutContainerView is only a named plain view, used as a window's default content view. */
@implementation NSView (CRLayout)

- (void)_invalidateAutoLayout {
    GtkWidget *w = _gtkWidget;
    if (!w) return;
    /* Walk up to the enclosing Auto Layout root so its measure & allocation re-run. */
    GtkWidget *cur = w;
    while (cur) {
        GtkWidget *p = gtk_widget_get_parent(cur);
        if (!p || !_cr_widget_is_view_container(p) || ((_CRAutoLayoutGtkWidget *)p)->has_custom_layout) {
            break;
        }
        cur = p;
    }
    /* The root re-solves the whole tree, but GTK allocates a nested container again only when that container is
       queued itself (it skips one whose allocation did not change), so every container on the way is queued too:
       a constant changed between a view and its superview, which is not the root, places the view again. */
    for (GtkWidget *q = w; q && q != cur; q = gtk_widget_get_parent(q)) {
        gtk_widget_queue_resize(q);
    }
    gtk_widget_queue_resize(cur);
}

- (void)_addConstraint:(NSLayoutConstraint *)constraint {
    if (!constraint) return;
    if (!_layoutConstraints) _layoutConstraints = [NSMutableArray array];
    if (![_layoutConstraints containsObject:constraint]) {
        [_layoutConstraints addObject:constraint];
    }
    [self _invalidateAutoLayout];
}

- (void)_removeConstraint:(NSLayoutConstraint *)constraint {
    if (!constraint || !_layoutConstraints) return;
    [_layoutConstraints removeObject:constraint];
    [self _invalidateAutoLayout];
}

- (void)_emitContainerConstraintsIntoSolver:(void *)ctx {
    (void)ctx;
}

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
    if (_gtkWidget) {
        _cr_gtk_allocate_child(_gtkWidget, x, y, w, h);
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

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    _cr_al_allocate_tree(self, W, H);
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

/* --- NSStackView (pure NSView / Cassowary Auto Layout container) --- */

@implementation NSStackView {
    NSUserInterfaceLayoutOrientation _orientation;
    CGFloat _spacing;
    NSEdgeInsets _edgeInsets;
    NSMutableArray<NSView *> *_arrangedSubviews;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _spacing = 0.0;
        _detachesHiddenViews = YES;
        _arrangedSubviews = [NSMutableArray array];
    }
    return self;
}

- (NSUserInterfaceLayoutOrientation)orientation { return _orientation; }
- (void)setOrientation:(NSUserInterfaceLayoutOrientation)orientation {
    if (_orientation == orientation) return;
    _orientation = orientation;
    [self _invalidateAutoLayout];
}

- (CGFloat)spacing { return _spacing; }
- (void)setSpacing:(CGFloat)spacing {
    if (_spacing == spacing) return;
    _spacing = spacing;
    [self _invalidateAutoLayout];
}

- (NSEdgeInsets)edgeInsets { return _edgeInsets; }
- (void)setEdgeInsets:(NSEdgeInsets)edgeInsets {
    _edgeInsets = edgeInsets;
    [self _invalidateAutoLayout];
}

- (void)setDistribution:(NSInteger)distribution {
    if (_distribution == distribution) return;
    _distribution = distribution;
    [self _invalidateAutoLayout];
}

- (void)setAlignment:(NSInteger)alignment {
    if (_alignment == alignment) return;
    _alignment = alignment;
    [self _invalidateAutoLayout];
}

- (void)setDetachesHiddenViews:(BOOL)detachesHiddenViews {
    if (_detachesHiddenViews == detachesHiddenViews) return;
    _detachesHiddenViews = detachesHiddenViews;
    [self _invalidateAutoLayout];
}

+ (instancetype)stackViewWithViews:(NSArray<NSView *> *)views {
    NSStackView *sv = [[self alloc] initWithFrame:NSZeroRect];
    for (NSView *v in views) {
        [sv addArrangedSubview:v];
    }
    return sv;
}

- (NSArray<NSView *> *)arrangedSubviews {
    return _arrangedSubviews ? [_arrangedSubviews copy] : @[];
}

- (void)addArrangedSubview:(NSView *)view {
    if (!view) return;
    if (!_arrangedSubviews) _arrangedSubviews = [NSMutableArray array];
    if (![_arrangedSubviews containsObject:view]) {
        [_arrangedSubviews addObject:view];
    }
    [self addSubview:view];
    [self _invalidateAutoLayout];
}

- (void)removeArrangedSubview:(NSView *)view {
    if (!view || !_arrangedSubviews) return;
    [_arrangedSubviews removeObject:view];
    [self _invalidateAutoLayout];
}

- (void)setHuggingPriority:(NSLayoutPriority)huggingPriority forOrientation:(NSLayoutConstraintOrientation)orientation {
    [self setContentHuggingPriority:huggingPriority forOrientation:orientation];
}

- (void)_emitContainerConstraintsIntoSolver:(void *)rawCtx {
    _CRLayoutSolveCtx *ctx = (_CRLayoutSolveCtx *)rawCtx;
    uint32_t sL = 0, sT = 0, sW = 0, sH = 0;
    _cr_layout_ctx_get_vars(ctx, self, &sL, &sT, &sW, &sH);
    if (!sL) return;

    NSMutableArray<NSView *> *vis = [NSMutableArray arrayWithCapacity:_arrangedSubviews.count];
    for (NSView *v in _arrangedSubviews) {
        if (_detachesHiddenViews && v.isHidden) continue;
        uint32_t cL = 0;
        _cr_layout_ctx_get_vars(ctx, v, &cL, NULL, NULL, NULL);
        if (cL) [vis addObject:v];
    }

    double inL = (double)_edgeInsets.left;
    double inR = (double)_edgeInsets.right;
    double inT = (double)_edgeInsets.top;
    double inB = (double)_edgeInsets.bottom;
    double sp  = (double)_spacing;

    NSUInteger n = vis.count;
    if (n == 0) {
        uint32_t vw[1] = { sW }; double cw[1] = { 1.0 };
        uint32_t vh[1] = { sH }; double ch[1] = { 1.0 };
        if (inL + inR > 0.0) _cr_layout_ctx_add_eq(ctx, vw, cw, 1, -(inL + inR), 1, 750.0);
        if (inT + inB > 0.0) _cr_layout_ctx_add_eq(ctx, vh, ch, 1, -(inT + inB), 1, 750.0);
        return;
    }

    BOOL horizontal = (_orientation == NSUserInterfaceLayoutOrientationHorizontal);
    BOOL fillEqually = (_distribution == NSStackViewDistributionFillEqually);
    BOOL gravityAreas = (_distribution == NSStackViewDistributionGravityAreas);

    uint32_t firstL = 0, firstT = 0, firstW = 0, firstH = 0;
    _cr_layout_ctx_get_vars(ctx, vis[0], &firstL, &firstT, &firstW, &firstH);

    uint32_t prevL = 0, prevT = 0, prevW = 0, prevH = 0;
    for (NSUInteger i = 0; i < n; i++) {
        uint32_t cL = 0, cT = 0, cW = 0, cH = 0;
        _cr_layout_ctx_get_vars(ctx, vis[i], &cL, &cT, &cW, &cH);

        if (horizontal) {
            /* Primary axis (X): chain leading -> trailing with spacing */
            if (i == 0) {
                uint32_t vs[2] = { cL, sL }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -inL, 0, CR_REQUIRED);
            } else {
                uint32_t vs[3] = { cL, prevL, prevW }; double cs[3] = { 1.0, -1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 0, CR_REQUIRED);
            }
            if (i + 1 == n) {
                uint32_t vs[4] = { cL, cW, sL, sW }; double cs[4] = { 1.0, 1.0, -1.0, -1.0 };
                if (gravityAreas) {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, -1, CR_REQUIRED);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, 0, 250.0);
                } else {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inR, 0, CR_REQUIRED);
                }
            }
            if (fillEqually && i > 0) {
                uint32_t vs[2] = { cW, firstW }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 995.0);
            }

            /* Cross axis (Y): containment + alignment */
            uint32_t vTop[2] = { cT, sT }; double cTop[2] = { 1.0, -1.0 };
            uint32_t vBot[4] = { cT, cH, sT, sH }; double cBot[4] = { 1.0, 1.0, -1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 1, CR_REQUIRED);
            _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, -1, CR_REQUIRED);

            /* The stack hugs its views, so a view with no height of its own (a plain view, a vertical slider)
               fills it. Weaker than the default content hugging: views with a height keep it. */
            _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, MIN(200.0, (double)_huggingV));
            _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, MIN(200.0, (double)_huggingV));

            if (_alignment == NSLayoutAttributeTop) {
                _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeBottom) {
                _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeHeight) {
                _cr_layout_ctx_add_eq(ctx, vTop, cTop, 2, -inT, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vBot, cBot, 4, inB, 0, 990.0);
            } else {
                /* Default / CenterY / FirstBaseline / LastBaseline: center vertically */
                uint32_t vCY[4] = { cT, cH, sT, sH }; double cCY[4] = { 1.0, 0.5, -1.0, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCY, cCY, 4, -0.5 * (inT - inB), 0, 990.0);
            }
        } else {
            /* Vertical stack — primary axis (Y) */
            if (i == 0) {
                uint32_t vs[2] = { cT, sT }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -inT, 0, CR_REQUIRED);
            } else {
                uint32_t vs[3] = { cT, prevT, prevH }; double cs[3] = { 1.0, -1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 3, -sp, 0, CR_REQUIRED);
            }
            if (i + 1 == n) {
                uint32_t vs[4] = { cT, cH, sT, sH }; double cs[4] = { 1.0, 1.0, -1.0, -1.0 };
                if (gravityAreas) {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, -1, CR_REQUIRED);
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, 0, 250.0);
                } else {
                    _cr_layout_ctx_add_eq(ctx, vs, cs, 4, inB, 0, CR_REQUIRED);
                }
            }
            if (fillEqually && i > 0) {
                uint32_t vs[2] = { cH, firstH }; double cs[2] = { 1.0, -1.0 };
                _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 995.0);
            }

            /* Cross axis (X): containment + alignment */
            uint32_t vLead[2] = { cL, sL }; double cLead[2] = { 1.0, -1.0 };
            uint32_t vTrail[4] = { cL, cW, sL, sW }; double cTrail[4] = { 1.0, 1.0, -1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 1, CR_REQUIRED);
            _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, -1, CR_REQUIRED);

            if (_alignment == NSLayoutAttributeLeading || _alignment == NSLayoutAttributeLeft) {
                _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeTrailing || _alignment == NSLayoutAttributeRight) {
                _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, 0, 990.0);
            } else if (_alignment == NSLayoutAttributeCenterX) {
                uint32_t vCX[4] = { cL, cW, sL, sW }; double cCX[4] = { 1.0, 0.5, -1.0, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCX, cCX, 4, -0.5 * (inL - inR), 0, 990.0);
            } else {
                /* Default / NSLayoutAttributeWidth: fill stack width (beaten by Required child width) */
                _cr_layout_ctx_add_eq(ctx, vLead, cLead, 2, -inL, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vTrail, cTrail, 4, inR, 0, 990.0);
            }
        }

        prevL = cL; prevT = cT; prevW = cW; prevH = cH;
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

/* Input to the window: the key equivalents and the Escape and Return buttons, and the press which -sendEvent: sees
   first. The same code for both backends: GTK 4 calls it from controllers of the toplevel (below), GTK 3 from its
   input router (gtk3/CRInput.m). */

extern BOOL _CRPerformMenuKeyEquivalent(guint keyval, guint state);
extern BOOL _CRRunLocalKeyMonitors(NSEvent *event);
extern BOOL _CRCellListEditsOnReturn(GtkWidget *list);

@interface NSTextField (CREscape)
- (BOOL)_cancelUserEditing;
@end

/* The first object which answers the action: the responder chain from the first responder (the views, their
   controllers, the window), the window's delegate, its window controller, then the application and its delegate */
static id _cr_escape_target(NSWindow *window, NSResponder *start, SEL action) {
    NSResponder *r = start;
    for (int depth = 0; r && depth < 128; depth++, r = r.nextResponder) {
        if ([r respondsToSelector:action]) return r;
    }
    if ([window respondsToSelector:action]) return window;
    id delegate = window.delegate;
    if (delegate && [delegate respondsToSelector:action]) return delegate;
    NSResponder *controller = window.windowController;
    if (controller && [controller respondsToSelector:action]) return controller;
    if ([NSApp respondsToSelector:action]) return NSApp;
    id appDelegate = NSApp.delegate;
    if (appDelegate && [appDelegate respondsToSelector:action]) return appDelegate;
    return nil;
}

/* Escape without a button for it: AppKit sends cancelOperation:, and when nobody has that, cancel:, along the
   responder chain. A text field whose text the user changed only gives up its edit. A window with no such handler
   does nothing (it is not closed). */
static BOOL _cr_escape_cancel(NSWindow *window, GtkWidget *focus, guint keycode, GdkModifierType state) {
    NSResponder *start = window.firstResponder;
    if (start == window) {
        /* the first responder is not known: the nearest view around the widget with the focus */
        for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
            NSView *v = (__bridge NSView *)g_object_get_data(G_OBJECT(p), "cr-nsview");
            if (v) { start = v; break; }
        }
    }
    if ([start isKindOfClass:[NSTextField class]] && [(NSTextField *)start _cancelUserEditing]) return YES;
    /* a focused view which handles keyDown: itself has the key first */
    if ([start isKindOfClass:[NSView class]] && _CRViewKeyDown((NSView *)start, GDK_KEY_Escape, keycode, state)) {
        return YES;
    }
    SEL actions[2] = { @selector(cancelOperation:), NSSelectorFromString(@"cancel:") };
    for (int i = 0; i < 2; i++) {
        id target = _cr_escape_target(window, start, actions[i]);
        if (target) {
            [target performSelector:actions[i] withObject:window];
            return YES;
        }
    }
    return NO;
}

/* Escape presses the button whose key equivalent is Escape (Cancel), Return the default button */
static BOOL _cr_window_key_pressed(NSWindow *window, NSEvent *event, GtkWidget *focus, guint keyval, GdkModifierType state) {
    /* local event monitors see the key first (a shortcut field that records the next key pressed) */
    BOOL modifierOnly = (keyval >= GDK_KEY_Shift_L && keyval <= GDK_KEY_Hyper_R) || keyval == GDK_KEY_ISO_Level3_Shift;
    if (!modifierOnly && _CRRunLocalKeyMonitors(event)) {
        return YES;
    }
    if (state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK)) {
        /* Key equivalents of the main menu (Command is Control here). The editing keys stay with a text field or
           text view that has the focus: they do their own cut, copy, paste, select all and undo. */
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
    /* A key with no Control, Alt or Super runs the main menu item whose key equivalent is that bare key (the program
       set the mask to 0, as the menus of a media player with single key shortcuts do), as in AppKit, before the view sees the key. Not
       while text is typed (a text field, a text view) or an open popup has the key, and not the keys which
       buttons and focus navigation use. */
    if (!modifierOnly && keyval != GDK_KEY_Escape && keyval != GDK_KEY_Return && keyval != GDK_KEY_KP_Enter &&
        keyval != GDK_KEY_Tab && keyval != GDK_KEY_ISO_Left_Tab && keyval != GDK_KEY_space) {
        BOOL typing = NO;
        for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
            if (GTK_IS_EDITABLE(p) || GTK_IS_TEXT_VIEW(p) || GTK_IS_POPOVER(p)) { typing = YES; break; }
        }
        if (!typing && _CRPerformMenuKeyEquivalent(keyval, state)) return TRUE;
    }
    NSString *key = nil;
    if (keyval == GDK_KEY_Escape) key = @"\033";
    else if (keyval == GDK_KEY_Return || keyval == GDK_KEY_KP_Enter) key = @"\r";
    if (!key) return FALSE;
    for (GtkWidget *p = focus; p; p = gtk_widget_get_parent(p)) {
        /* A popover which is open (a drop down list) closes itself on these keys, not the window under it */
        if (GTK_IS_POPOVER(p)) return FALSE;
        /* Return in a text view is a new line, on a focused button it is that button's own press */
        if (keyval != GDK_KEY_Escape && (GTK_IS_TEXT_VIEW(p) || GTK_IS_BUTTON(p))) return FALSE;
        /* Return on a table with a selected row which has an editable cell edits that cell: the table has the key
           before the default button (the table's keyDown: in AppKit) */
        if (keyval != GDK_KEY_Escape && GTK_IS_LIST_BOX(p) && _CRCellListEditsOnReturn(p)) return FALSE;
        /* Escape or Return while a cell is being edited ends the edit, handled by the cell */
        if (GTK_IS_ENTRY(p) && gtk_editable_get_editable(GTK_EDITABLE(p)) &&
            g_object_get_data(G_OBJECT(p), "cr-cell-field")) return FALSE;
    }
    NSButton *button = _cr_find_key_button(window.contentView, key);
    if (button && button.enabled) {
        [button performClick:nil];
        return TRUE;
    }
    if (keyval == GDK_KEY_Escape) return _cr_escape_cancel(window, focus, (guint)event.keyCode, state);
    return FALSE;
}

/* The key is the current event while the window handles it (monitors, key equivalents, the buttons it presses) */
BOOL _CRWindowKeyPressed(NSWindow *window, GtkWidget *focus, guint keyval, guint keycode, GdkModifierType state) {
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyDown, keyval, keycode, state);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    BOOL used = _cr_window_key_pressed(window, ev, focus, keyval, state);
    _CRSetCurrentEvent(prevEvent);
    return used;
}

/* Mouse presses on the window pass through -[NSWindow sendEvent:] first, as in AppKit. If a window
   subclass intercepts the event without calling [super sendEvent:], the GTK sequence is claimed so child
   widgets do not also act on it. */
BOOL _CRWindowSendMouseDown(NSWindow *win, guint btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = win;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    if (btn == 3) ev.type = NSEventTypeRightMouseDown;
    else if (btn == 1) ev.type = NSEventTypeLeftMouseDown;
    else ev.type = NSEventTypeOtherMouseDown;
    ev.locationInWindow = point;

    BOOL prev = win->_sendEventForwardedToSuper;
    win->_sendEventForwardedToSuper = NO;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [win sendEvent:ev];
    _CRSetCurrentEvent(prevEvent);
    BOOL forwarded = win->_sendEventForwardedToSuper;
    win->_sendEventForwardedToSuper = prev;
    return forwarded;
}

#if CR_GTK == 4
static gboolean _cr_window_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
    NSWindow *window = (__bridge NSWindow *)user_data;
    if (_CRKeyModifierFlag(keyval)) {
        _CRWindowFlagsChanged(window, keyval, keycode, state, YES);
        return FALSE;
    }
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
    return _CRWindowKeyPressed(window, focus, keyval, keycode, state) ? TRUE : FALSE;
}

static void _cr_window_key_released_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state,
                                       gpointer user_data) {
    (void)c;
    _CRWindowFlagsChanged((__bridge NSWindow *)user_data, keyval, keycode, state, NO);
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
    NSButton *cancel = _cr_find_key_button(_contentView, @"\033");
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
