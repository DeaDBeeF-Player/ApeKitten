/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The NSEvent builders and the dispatch of input to views, and the queue of -[NSWindow nextEventMatchingMask:].
 * A backend only translates the events of its toolkit and calls these (see _CREvents.h).
 */

#import "_CREvents.h"
#import "_CRExpansionToolTip.h"
#import "_CRMenuBarVisibility.h"
#import "_CRWindow.h"
#import <objc/runtime.h>
#import <stdlib.h>
#import <stdio.h>

/* The characters of a key are one UTF-16 unit: a letter, or for a function key (arrows, Page Up, Delete...) a unit in
   the private use area, 0xF700 and up. NSString counts UTF-16 units itself, so an ordinary string made
   of that unit has length 1 as well; this string keeps the unit without a conversion, and reports the single unit AppKit
   does (for a program checking `characters.length == 1` and `characterAtIndex:0`). */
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
        /* the units given here are U+0080 and up: two or three bytes of UTF-8 */
        char utf8[4] = { 0 };
        if (unit < 0x800) {
            utf8[0] = (char)(0xC0 | (unit >> 6));
            utf8[1] = (char)(0x80 | (unit & 0x3F));
        } else {
            utf8[0] = (char)(0xE0 | (unit >> 12));
            utf8[1] = (char)(0x80 | ((unit >> 6) & 0x3F));
            utf8[2] = (char)(0x80 | (unit & 0x3F));
        }
        _utf8Text = [NSString stringWithUTF8String:utf8];
        _unit = unit;
    }
    return self;
}
- (const char *)UTF8String { return [_utf8Text UTF8String]; }
- (NSUInteger)length { return 1; }
- (unichar)characterAtIndex:(NSUInteger)index { return index == 0 ? _unit : 0; }
@end

/* Event tracking. A mouseDown: may run its own loop with -[NSWindow nextEventMatchingMask:] until the button
   goes up. While such a loop runs, the mouse events that the toolkit delivers are queued for it instead of being sent
   to the views, and the loop runs the event loop until a matching event shows up. */
static NSMutableArray<NSEvent *> *g_trackingQueue;
static int g_trackingDepth;
static BOOL g_trackingLoopRuns;   /* the program asked for an event since the press */
static BOOL g_pressIsTracked;     /* the last press of the left button was on something which AppKit tracks */

static __weak NSView *g_loopingView; /* what that was, if macOS 27 follows the mouse there in a loop of its own */

BOOL _CRMouseIsTracked(void) {
    return g_trackingLoopRuns || (g_pressIsTracked && (_CRPressedButtonsMask & 1)) || _CRMenuIsOpen();
}

BOOL _CRTrackingLoopRuns(void) {
    if (g_trackingLoopRuns || _CRMenuIsOpen()) return YES;
    if (!(_CRPressedButtonsMask & 1)) return NO;
    NSView *view = g_loopingView;
    return view.window.isVisible; /* (nobody tells of the release when the window went away) */
}

void _CRTrackingDragBegins(void) {
    g_trackingLoopRuns = NO;
    g_loopingView = nil;
}

void _CRTrackingTablePressed(NSTableView *table) {
    if (!(_CRPressedButtonsMask & 1)) return;
    g_pressIsTracked = YES;
    g_loopingView = table;
    _CRTimersTrackingBegan();
}

/* (the release may go to the window of the session, and nobody would tell of it) */
static void _cr_modal_mode_begins(void) {
    g_loopingView = nil;
}

__attribute__((constructor)) static void _cr_install_tracking_hook(void) {
    _CRMouseIsTrackedHook = _CRMouseIsTracked;
    _CRTrackingLoopRunsHook = _CRTrackingLoopRuns;
    _CRModalModeBeginsHook = _cr_modal_mode_begins;
}

/* Whether AppKit follows the mouse in a loop of its own, from the press on this view until the button is up. (Other views
   get mouseDragged: and mouseUp: from the ordinary loop.) */
static BOOL _cr_press_is_tracked(NSView *view) {
    if ([view isKindOfClass:[NSControl class]] && ![(NSControl *)view isEnabled]) return NO;
    if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        return field.isEditable || field.isSelectable;
    }
    static Class tracking[7];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class classes[] = { [NSButton class], [NSSlider class], [NSSegmentedControl class], [NSTableView class],
                            [NSTableHeaderView class], [NSSplitView class], [NSTextView class] };
        for (int i = 0; i < 7; i++) tracking[i] = classes[i];
    });
    for (int i = 0; i < 7; i++) {
        if ([view isKindOfClass:tracking[i]]) return YES;
    }
    return NO;
}

/* Whether macOS 27 does so on a view which is tracked: on a table always, on the others only in a subclass of the program
   which overrides mouseDown: (else gesture recognizers follow the mouse, in the ordinary loop) */
static BOOL _cr_press_runs_loop(NSView *view) {
    if ([view isKindOfClass:[NSTableView class]]) return YES;
    Class bases[] = { [NSButton class], [NSSlider class], [NSTableHeaderView class], [NSSplitView class], [NSTextView class] };
    for (int i = 0; i < 5; i++) {
        if (![view isKindOfClass:bases[i]]) continue;
        return class_getMethodImplementation(object_getClass(view), @selector(mouseDown:)) !=
               class_getMethodImplementation(bases[i], @selector(mouseDown:));
    }
    return NO;
}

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
        g_trackingLoopRuns = NO;
        [g_trackingQueue removeAllObjects]; /* what the loop did not ask for is dropped, like AppKit's */
    }
}

NSEvent *_CRNextEventMatchingMask(NSEventMask mask) {
    BOOL ownScope = g_trackingDepth == 0; /* called outside of a mouse down: queue events for this call only */
    if (ownScope) _cr_tracking_begin();
    g_trackingLoopRuns = YES;
    _CRTimersTrackingBegan(); /* (each time: a modal session may have begun or ended since the last event) */
    NSEvent *found = nil;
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
        _crb_wait_for_event();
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

/* --- Input to views --- */

/* The buttons are numbered 1 (primary), 2 (middle), 3 (secondary), 8 (back), 9 (forward) by the backends (CRKey.h);
   AppKit 0 (left), 1 (right), 2 (other, middle), 3, 4, ... (the buttons which follow). */
static NSInteger _cr_button_number(unsigned button) {
    switch (button) {
        case CRButtonPrimary: return 0;
        case CRButtonSecondary: return 1;
        case CRButtonMiddle: return 2;
        default: return button >= 8 ? (NSInteger)button - 5 : 2;
    }
}

NSInteger _CRButtonNumber(unsigned button) { return _cr_button_number(button); }

/* The bit of a button in +[NSEvent pressedMouseButtons]: the AppKit button number */
static NSUInteger _cr_button_bit(unsigned btn) {
    NSInteger n = _cr_button_number(btn);
    return n < 32 ? ((NSUInteger)1 << n) : 0;
}

/* The press of a button other than the left one which has not been released yet (see _CRViewOtherPress) */
static __weak NSView *g_otherPressView;
static unsigned g_otherPressButton;
static NSPoint g_otherPressPoint;

NSView *_CRViewOtherPress(unsigned *button) {
    *button = g_otherPressButton;
    return g_otherPressView;
}

void _CRViewClearOtherPress(void) {
    g_otherPressView = nil;
    g_otherPressButton = 0;
}

void _CRViewOtherPressDragged(NSEventModifierFlags flags, NSPoint point) {
    double dx = point.x - g_otherPressPoint.x, dy = g_otherPressPoint.y - point.y;
    g_otherPressPoint = point;
    _CRViewMouseDraggedButton(g_otherPressView, g_otherPressButton, flags, point, dx, dy);
}

static __weak NSWindow *g_pointerWindow; /* the one _CRMouseLocation is in */

static void _cr_pointer_at(NSWindow *window, NSPoint point) {
    g_pointerWindow = window;
    _CRMouseLocation = point;
}

NSPoint _CRLastPointerOnScreen(void) {
    NSWindow *window = g_pointerWindow;
    return window ? [window convertPointToScreen:_CRMouseLocation] : _CRMouseLocation;
}

/* A button went down on a view (point: window coordinates, Y up). YES if some responder took the press (a mouseDown:
   which does not hand it on to super), NO if it went through the whole chain: GTK 3 lets the native widgets have a
   press nobody took. */
BOOL _CRViewMouseDown(NSView *view, unsigned btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    _CRExpansionToolTipDismiss();
    if (btn == CRButtonPrimary) {
        /* a backend which does not hit test from the top (GTK 4 gives the press to the view whose controller it
           reached) still lets the divider of a split view take the press on its grab margin */
        NSView *divider = _CRSplitViewDividerGrabbing(view, point);
        if (divider) view = divider;
    }
    NSEvent *ev = [[NSEvent alloc] init];
    _CRPressedButtonsMask |= _cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _cr_pointer_at(ev.window, point);
    if (getenv("APEKITTEN_DEBUG_EVENTS")) {
        fprintf(stderr, "[events] press button %u clicks %d modifiers 0x%lx on %s at %.0f,%.0f%s\n", btn, nPress,
                (unsigned long)ev.modifierFlags,
                class_getName(object_getClass(view)), ev.locationInWindow.x, ev.locationInWindow.y,
                ([view isKindOfClass:[NSControl class]] && ![(NSControl *)view isEnabled]) ? " (disabled)" : "");
    }
    g_cr_mouse_unhandled = NO;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (btn == CRButtonSecondary) {
        ev.type = NSEventTypeRightMouseDown;
        g_otherPressView = view;
        g_otherPressButton = btn;
        g_otherPressPoint = point;
        [view rightMouseDown:ev];
    } else if (btn == CRButtonPrimary) {
        ev.type = NSEventTypeLeftMouseDown;
        g_pressIsTracked = _cr_press_is_tracked(view);
        g_loopingView = g_pressIsTracked && _cr_press_runs_loop(view) ? view : nil;
        if (g_pressIsTracked) _CRTimersTrackingBegan();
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

void _CRViewForwardedSecondaryDown(NSView *view, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeRightMouseDown;
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(CRButtonSecondary);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _cr_pointer_at(ev.window, point);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view rightMouseDown:ev];
    _CRSetCurrentEvent(prevEvent);
}

static BOOL _cr_view_overrides(NSView *view, SEL selector) {
    return class_getMethodImplementation(object_getClass(view), selector) !=
           class_getMethodImplementation([NSView class], selector);
}

BOOL _CRViewAnswersSecondaryClick(NSView *view) {
    if (!view || [view isKindOfClass:[NSPopUpButton class]]) return NO; /* (its menu is the list it opens) */
    return view.menu != nil || _cr_view_overrides(view, @selector(menuForEvent:)) ||
           _cr_view_overrides(view, @selector(rightMouseDown:));
}

static BOOL g_dragged; /* the pointer moved since the button went down */
static void _cr_tracking_dragged(NSView *root, NSPoint point);
static void _cr_tracking_update(NSView *root, NSPoint point, NSEvent *moved);

void _CRViewMouseUp(NSView *view, unsigned btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    _CRPressedButtonsMask &= ~_cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _cr_pointer_at(ev.window, point);
    if (btn == CRButtonSecondary) {
        ev.type = NSEventTypeRightMouseUp;
        if (g_otherPressButton == btn) _CRViewClearOtherPress();
        NSEvent *prevEvent = _CRSetCurrentEvent(ev);
        [view rightMouseUp:ev];
        _CRSetCurrentEvent(prevEvent);
    } else if (btn != CRButtonPrimary) {
        ev.type = NSEventTypeOtherMouseUp;
        if (g_otherPressButton == btn) _CRViewClearOtherPress();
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
    /* the areas the pointer was dragged into */
    if (g_dragged && view.window) _cr_tracking_update(_CRTrackingRoot(view), point, nil);
    g_dragged = NO;
}

void _CRViewPrimaryDragEnded(NSView *view, NSPoint point) {
    _CRPressedButtonsMask &= ~_cr_button_bit(CRButtonPrimary);
    if (g_trackingDepth <= 0) return;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeLeftMouseUp;
    ev.locationInWindow = point;
    _cr_pointer_at(ev.window, point);
    _cr_queue_if_tracking(ev);
}

/* The pointer moved with a button down (delta: since the last drag event). The left button gives mouseDragged:, the
   right one rightMouseDragged:, the others otherMouseDragged:. */
void _CRViewMouseDraggedButton(NSView *view, unsigned btn, NSEventModifierFlags flags, NSPoint point,
                               double dx, double dy) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = btn == CRButtonSecondary ? NSEventTypeRightMouseDragged
            : btn == CRButtonPrimary ? NSEventTypeLeftMouseDragged : NSEventTypeOtherMouseDragged;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _cr_pointer_at(ev.window, point);
    ev.deltaX = dx;
    ev.deltaY = dy;
    if (btn == CRButtonPrimary) {
        if (_cr_queue_if_tracking(ev)) return;
    }
    g_dragged = YES;
    _cr_tracking_dragged(_CRTrackingRoot(view), point);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (btn == CRButtonSecondary) [view rightMouseDragged:ev];
    else if (btn == CRButtonPrimary) [view mouseDragged:ev];
    else [view otherMouseDragged:ev];
    _CRSetCurrentEvent(prevEvent);
}

void _CRViewMouseDragged(NSView *view, NSEventModifierFlags flags, NSPoint point, double dx, double dy) {
    _CRViewMouseDraggedButton(view, CRButtonPrimary, flags, point, dx, dy);
}

/* --- Tracking areas ---
   As in AppKit they are rects in the window and have nothing to do with which view a click there would hit: a view
   behind another one has the pointer in its areas too. */

int _CRTrackingAppActive = -1;

BOOL _CRSystemSaysActive(void) {
    return _CRTrackingAppActive < 0 ? _crb_app_is_active() : _CRTrackingAppActive != 0;
}

/* Whether the area counts now (NSTrackingActive...). Where no window of the program has ever been the active one, there is
   nothing which says so (a display without a window manager): all areas count. */
BOOL _CRTrackingAreaIsActive(NSView *view, NSTrackingArea *area) {
    static BOOL wasActive;
    NSTrackingAreaOptions options = area.options;
    if (options & NSTrackingActiveAlways) return YES;
    NSWindow *window = view.window;
    if ((options & NSTrackingActiveWhenFirstResponder) && window && window.firstResponder == view) return YES;
    if (!(options & (NSTrackingActiveInActiveApp | NSTrackingActiveInKeyWindow))) {
        /* (AppKit refuses an area which does not say when it is active) */
        return !(options & NSTrackingActiveWhenFirstResponder);
    }
    BOOL active = _CRSystemSaysActive();
    if (active) wasActive = YES;
    else if (!wasActive && _CRTrackingAppActive < 0) return YES;
    if (options & NSTrackingActiveInActiveApp) return active;
    return active && window.isKeyWindow;
}

/* The pointer came into the area: its owner says which cursor it has there. It stays until the pointer leaves the area,
   except over views within which have a cursor of their own (-[NSView _cursorAtPoint:]). */
static void _cr_tracking_cursor(NSTrackingArea *area, NSWindow *window, NSPoint point) {
    /* (AppKit does not support it for areas which are always active) */
    if (area->_cursorAsked || !(area.options & NSTrackingCursorUpdate) || (area.options & NSTrackingActiveAlways)) return;
    area->_cursorAsked = YES;
    id owner = area.owner;
    if (!window || ![owner respondsToSelector:@selector(cursorUpdate:)]) return;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = window;
    ev.type = NSEventTypeCursorUpdate;
    ev.locationInWindow = point;
    ev.trackingArea = area;
    NSUInteger serial = _CRCursorSetSerial;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [owner cursorUpdate:ev];
    _CRSetCurrentEvent(prevEvent);
    if (serial == _CRCursorSetSerial) return;
    if (area->_cursorAsked) area->_cursor = [NSCursor currentCursor]; /* (not when the area was removed meanwhile) */
    _CRCursorSetSerial = serial; /* it is the area's cursor, not one for this motion */
}

static void _cr_tracking_crossed(NSTrackingArea *area, NSWindow *window, BOOL entered, NSPoint point) {
    area->_pointerInside = entered;
    if (!entered) {
        area->_cursorAsked = NO;
        area->_cursor = nil;
    } else if (area->_assumedInside) {
        area->_assumedInside = NO; /* the owner takes it to be there already */
        return;
    }
    id owner = area.owner;
    if (!(area.options & NSTrackingMouseEnteredAndExited) || !window) return;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = window;
    ev.type = entered ? NSEventTypeMouseEntered : NSEventTypeMouseExited;
    ev.locationInWindow = point;
    ev.trackingArea = area;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (entered) {
        if ([owner respondsToSelector:@selector(mouseEntered:)]) [owner mouseEntered:ev];
    } else {
        if ([owner respondsToSelector:@selector(mouseExited:)]) [owner mouseExited:ev];
    }
    _CRSetCurrentEvent(prevEvent);
}

BOOL _CRTrackingAreaHasPointer(NSView *view, NSTrackingArea *area) {
    NSWindow *window = g_pointerWindow;
    if (!window || view.window != window) return NO;
    return [[view _crTrackingAreasAtWindowPoint:_CRMouseLocation] containsObject:area];
}

/* The pointer is over none of the views below root, or of the window, any more. (It may be over another window or popover
   already, which was told first.) */
static void _cr_tracking_left(NSView *root, NSWindow *window) {
    for (NSView *view in _CRTrackingViews().reverseObjectEnumerator) {
        if (root ? _CRTrackingRoot(view) != root : view.window != window) continue;
        for (NSTrackingArea *area in [view _crTrackingAreas]) {
            if (area->_pointerInside) _cr_tracking_crossed(area, view.window, NO, _CRMouseLocation);
        }
    }
}

/* The pointer is at the point of the window, over views below root. The areas it has left are told first, from the inner
   views to the outer ones, then those it has entered, the other way round. */
static void _cr_tracking_update(NSView *root, NSPoint point, NSEvent *moved) {
    NSArray<NSView *> *views = _CRTrackingViews();
    NSMutableArray<NSTrackingArea *> *inside = [NSMutableArray array];
    for (NSView *view in views) {
        if (_CRTrackingRoot(view) == root) [view _crUpdateTrackingAreas]; /* (where the pointer was until now) */
    }
    _cr_pointer_at(root.window, point);
    for (NSView *view in views) {
        if (_CRTrackingRoot(view) != root) continue;
        [inside addObjectsFromArray:[view _crTrackingAreasAtWindowPoint:point]];
    }
    for (NSView *view in views.reverseObjectEnumerator) {
        for (NSTrackingArea *area in [view _crTrackingAreas]) {
            if (!area->_pointerInside || [inside containsObject:area]) continue;
            _cr_tracking_crossed(area, view.window, NO, point);
        }
    }
    for (NSTrackingArea *area in inside) {
        if (!area->_pointerInside) _cr_tracking_crossed(area, root.window, YES, point);
    }
    for (NSTrackingArea *area in inside) {
        if (area->_pointerInside) _cr_tracking_cursor(area, root.window, point);
    }
    if (!moved) return;
    NSMutableArray *told = [NSMutableArray array];
    for (NSTrackingArea *area in inside.reverseObjectEnumerator) {
        id owner = area.owner;
        if (!(area.options & NSTrackingMouseMoved) || !owner || [told containsObject:owner]) continue;
        [told addObject:owner];
        if ([owner respondsToSelector:@selector(mouseMoved:)]) [owner mouseMoved:moved];
    }
}

/* With a button down the areas are told that the pointer left them, but only those with NSTrackingEnabledDuringMouseDrag
   that it came; the others hear of that when the button is up again (_CRViewMouseUp) */
static void _cr_tracking_dragged(NSView *root, NSPoint point) {
    NSArray<NSView *> *views = _CRTrackingViews();
    NSMutableArray<NSTrackingArea *> *inside = [NSMutableArray array];
    for (NSView *view in views) {
        if (_CRTrackingRoot(view) == root) [inside addObjectsFromArray:[view _crTrackingAreasAtWindowPoint:point]];
    }
    for (NSView *view in views.reverseObjectEnumerator) {
        if (_CRTrackingRoot(view) != root) continue;
        for (NSTrackingArea *area in [view _crTrackingAreas]) {
            if (area->_pointerInside && ![inside containsObject:area]) _cr_tracking_crossed(area, view.window, NO, point);
        }
    }
    for (NSTrackingArea *area in inside) {
        if (area->_pointerInside || !(area.options & NSTrackingEnabledDuringMouseDrag)) continue;
        _cr_tracking_crossed(area, root.window, YES, point);
    }
}

void _CRViewMouseMoved(NSView *view, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeMouseMoved;
    ev.locationInWindow = point;
    if (_cr_queue_if_tracking(ev)) {
        _cr_pointer_at(ev.window, point);
        return;
    }
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    NSView *root = _CRTrackingRoot(view);
    _cr_tracking_update(root, point, ev);
    _CRSetCurrentEvent(prevEvent);
    _CRSplitViewsPointerMoved(view, point);
    _CRExpansionToolTipPointerAt(root, point);
}

void _CRViewMouseEntered(NSView *view, NSPoint point) {
    NSView *root = _CRTrackingRoot(view);
    _cr_tracking_update(root, point, nil);
    _CRExpansionToolTipPointerAt(root, point);
}

void _CRViewMouseExited(NSView *view) {
    _CRMouseLocation = NSMakePoint(-1e6, -1e6);
    if (!view || _CRTrackingRoot(view) != view) return;
    _cr_tracking_left(view, nil);
    _CRExpansionToolTipPointerLeft();
}

void _CRWindowPointerLeft(NSWindow *window) {
    _CRMouseLocation = NSMakePoint(-1e6, -1e6);
    if (window) _cr_tracking_left(nil, window);
    _CRExpansionToolTipPointerLeft();
}

/* The wheel: the toolkits report scrolling up as a negative delta; AppKit's scrollingDeltaY is positive for up (and
   for left). */
NSEvent *_CRMakeScrollEvent(double dx, double dy) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeScrollWheel;
    ev.scrollingDeltaX = -dx;
    ev.scrollingDeltaY = -dy;
    ev.deltaX = -dx;
    ev.deltaY = -dy;
    return ev;
}

/* YES if some responder took it (see _CRViewMouseDown) */
BOOL _CRViewScroll(NSView *view, double dx, double dy) {
    NSEvent *ev = _CRMakeScrollEvent(dx, dy);
    _CRExpansionToolTipPointerLeft(); /* (something else is under the pointer now) */
    _CRMenuBarForgetAlt();
    g_cr_mouse_unhandled = NO;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view scrollWheel:ev];
    _CRSetCurrentEvent(prevEvent);
    BOOL unhandled = g_cr_mouse_unhandled;
    g_cr_mouse_unhandled = NO;
    return !unhandled;
}

/* --- Keys --- */

/* The modifier flag a key changes when it is pressed or released alone, 0 for any other key */
NSEventModifierFlags _CRKeyModifierFlag(CRKey key) {
    switch (key) {
        case CRKeyShift: return NSEventModifierFlagShift;
        case CRKeyControl: return NSEventModifierFlagControl;
        case CRKeyOption: return NSEventModifierFlagOption;
        case CRKeyCommand: return NSEventModifierFlagCommand;
        case CRKeyCapsLock: case CRKeyShiftLock: return NSEventModifierFlagCapsLock;
        default: return 0;
    }
}

/* --- NSEvent.keyCode: the virtual key code of macOS (kVK_* of Carbon's Events.h) --- */

/* The keys which type characters, by position: the scan code of the PC keyboard and the code of the Mac key there */
static const struct {
    unsigned char scan, mac;
} g_positionalKeys[] = {
    /* 1 to 9, 0, minus, equals */
    { 0x02, 0x12 }, { 0x03, 0x13 }, { 0x04, 0x14 }, { 0x05, 0x15 }, { 0x06, 0x17 }, { 0x07, 0x16 }, { 0x08, 0x1A },
    { 0x09, 0x1C }, { 0x0A, 0x19 }, { 0x0B, 0x1D }, { 0x0C, 0x1B }, { 0x0D, 0x18 },
    /* Q to ] */
    { 0x10, 0x0C }, { 0x11, 0x0D }, { 0x12, 0x0E }, { 0x13, 0x0F }, { 0x14, 0x11 }, { 0x15, 0x10 }, { 0x16, 0x20 },
    { 0x17, 0x22 }, { 0x18, 0x1F }, { 0x19, 0x23 }, { 0x1A, 0x21 }, { 0x1B, 0x1E },
    /* A to ', the grave accent, the backslash */
    { 0x1E, 0x00 }, { 0x1F, 0x01 }, { 0x20, 0x02 }, { 0x21, 0x03 }, { 0x22, 0x05 }, { 0x23, 0x04 }, { 0x24, 0x26 },
    { 0x25, 0x28 }, { 0x26, 0x25 }, { 0x27, 0x29 }, { 0x28, 0x27 }, { 0x29, 0x32 }, { 0x2B, 0x2A },
    /* Z to /, the space bar, the extra key of ISO keyboards */
    { 0x2C, 0x06 }, { 0x2D, 0x07 }, { 0x2E, 0x08 }, { 0x2F, 0x09 }, { 0x30, 0x0B }, { 0x31, 0x2D }, { 0x32, 0x2E },
    { 0x33, 0x2B }, { 0x34, 0x2F }, { 0x35, 0x2C }, { 0x39, 0x31 }, { 0x56, 0x0A },
};

/* The keypad's code for a character which a second key types (CRKeyAlternate), 0 if the keypad has no such key */
static unsigned short _cr_keypad_key_code(CRKey key) {
    if (!(key & CRKeyAlternate)) return 0;
    uint32_t c = CRKeyUnicode(key);
    static const unsigned char digits[10] = { 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C };
    if (c >= '0' && c <= '9') return digits[c - '0'];
    switch (c) {
        case '.': case ',': return 0x41;
        case '*': return 0x43;
        case '+': return 0x45;
        case '/': return 0x4B;
        case '-': return 0x4E;
        case '=': return 0x51;
        default: return 0;
    }
}

/* `keycode` is the hardware key code the backend got. A key with no counterpart on a Mac gives 0xFFFF (0 is A). */
static unsigned short _cr_mac_key_code(CRKey key, unsigned keycode) {
    /* (F20 is the last one of a Mac keyboard) */
    static const unsigned char functionKeys[20] = { 0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
                                                    0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A };
    if (key >= CRKeyF1 && key <= CRKeyF35) return key - CRKeyF1 < 20 ? functionKeys[key - CRKeyF1] : 0xFFFF;
    unsigned scan = _crb_scan_code(keycode);
    switch (key) {
        case CRKeyReturn: return 0x24;
        case CRKeyKeypadEnter: return 0x4C;
        case CRKeyEscape: return 0x35;
        case CRKeyBackspace: return 0x33;
        case CRKeyTab: case CRKeyBackTab: return 0x30;
        case CRKeyDelete: return 0x75;
        case CRKeyInsert: return 0x72; /* where the Help key of a Mac keyboard is */
        case CRKeyHome: return 0x73;
        case CRKeyEnd: return 0x77;
        case CRKeyPageUp: return 0x74;
        case CRKeyPageDown: return 0x79;
        case CRKeyUp: return 0x7E;
        case CRKeyDown: return 0x7D;
        case CRKeyLeft: return 0x7B;
        case CRKeyRight: return 0x7C;
        case CRKeyMenu: return 0x6E; /* kVK_ContextualMenu: of a PC keyboard on a Mac */
        /* the right hand modifiers have codes of their own */
        case CRKeyShift: return scan == 0x36 ? 0x3C : 0x38;
        case CRKeyControl: return scan == 0x11D ? 0x3E : 0x3B;
        case CRKeyOption: return scan == 0x138 ? 0x3D : 0x3A;
        case CRKeyCommand: return scan == 0x15C ? 0x36 : 0x37;
        case CRKeyCapsLock: case CRKeyShiftLock: return 0x39;
        default: break;
    }
    unsigned short keypad = _cr_keypad_key_code(key);
    if (keypad) return keypad;
    for (size_t i = 0; i < sizeof(g_positionalKeys) / sizeof(g_positionalKeys[0]); i++) {
        if (g_positionalKeys[i].scan == scan) return g_positionalKeys[i].mac;
    }
    return 0xFFFF;
}

/* The flags AppKit adds to a key event for what the key is: the arrows and the keypad are on the "numeric pad", the
   arrows and the other keys without a character of their own are "function" keys */
static NSEventModifierFlags _cr_key_kind_flags(CRKey key) {
    switch (key) {
        case CRKeyUp: case CRKeyDown: case CRKeyLeft: case CRKeyRight:
            return NSEventModifierFlagFunction | NSEventModifierFlagNumericPad;
        case CRKeyDelete: case CRKeyHome: case CRKeyEnd: case CRKeyPageUp: case CRKeyPageDown:
        case CRKeyMenu:
            return NSEventModifierFlagFunction;
        case CRKeyInsert:
            return NSEventModifierFlagFunction | NSEventModifierFlagHelp;
        case CRKeyKeypadEnter:
            return NSEventModifierFlagNumericPad;
        default: break;
    }
    if (key >= CRKeyF1 && key <= CRKeyF35) return NSEventModifierFlagFunction;
    return _cr_keypad_key_code(key) ? NSEventModifierFlagNumericPad : 0;
}

/* A string of one UTF-16 unit, empty for a code point which is none (no character, or outside the BMP) */
static NSString *_cr_key_string(uint32_t c) {
    if (c == 0 || c > 0xFFFF || (c >= 0xD800 && c < 0xE000)) return @"";
    if (c >= 0x80) return [[_CRKeyString alloc] initWithUnit:(unichar)c];
    char buf[2] = { (char)c, '\0' };
    return [NSString stringWithUTF8String:buf];
}

/* The modifier flags are as they are after the key (the flags of a key event are the ones before it). Caps Lock is a
   toggle: the press changes it, its release is no change (nil). */
NSEvent *_CRMakeFlagsEvent(CRKey key, unsigned keycode, NSEventModifierFlags flags, BOOL press) {
    NSEventModifierFlags bit = _CRKeyModifierFlag(key);
    if (!bit) return nil;
    if (bit == NSEventModifierFlagCapsLock) {
        if (!press) return nil;
        flags ^= bit;
    } else if (press) {
        flags |= bit;
    } else {
        flags &= ~bit;
    }
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeFlagsChanged;
    ev.keyCode = _cr_mac_key_code(key, keycode);
    ev.modifierFlags = flags;
    return ev;
}

/* A modifier key went down or up alone: -flagsChanged: of the window's first responder. Local event monitors for
   NSEventMaskFlagsChanged see it first. */
void _CRWindowFlagsChanged(NSWindow *window, CRKey key, unsigned keycode, NSEventModifierFlags flags, BOOL press) {
    NSEvent *ev = window ? _CRMakeFlagsEvent(key, keycode, flags, press) : nil;
    if (!ev) return;
    ev.window = window;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (!_CRRunLocalKeyMonitors(ev)) {
        [window.firstResponder flagsChanged:ev];
        _CRMenuBarKeyEvent(window, ev); /* (Alt alone) */
    }
    _CRSetCurrentEvent(prevEvent);
}

BOOL _CRKeyRepeats; /* see _CREvents.h */

BOOL _CRViewTakesFocusByClick(NSView *view, NSInteger clickCount, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeLeftMouseDown;
    ev.window = view.window;
    ev.clickCount = clickCount;
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    BOOL takes = _CRViewAcceptsFocusByItself(view);
#ifdef _WIN32
    takes = takes && [view validateProposedFirstResponder:view forEvent:ev];
#endif
    _CRSetCurrentEvent(prevEvent);
    return takes;
}

NSEvent *_CRMakeKeyEvent(NSEventType type, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = type;
    ev.ARepeat = type == NSEventTypeKeyDown && _CRKeyRepeats;
    ev.keyCode = _cr_mac_key_code(key, keycode);
    ev->_key = key;
    ev->_hardwareKeyCode = keycode;
    ev.modifierFlags = flags | _cr_key_kind_flags(key);
    /* the keys AppKit gives as private characters (NS...FunctionKey) or controls */
    unichar special = 0;
    switch (key) {
    case CRKeyReturn: special = 0x0d; break;
    case CRKeyKeypadEnter: special = 0x03; break; /* NSEnterCharacter */
    case CRKeyEscape: special = 0x1b; break;
    case CRKeyBackspace: special = 0x7f; break;
    case CRKeyTab: special = 0x09; break;
    case CRKeyBackTab: special = 0x19; break; /* NSBackTabCharacter */
    case CRKeyUp: special = 0xF700; break;
    case CRKeyDown: special = 0xF701; break;
    case CRKeyLeft: special = 0xF702; break;
    case CRKeyRight: special = 0xF703; break;
    case CRKeyInsert: special = 0xF746; break; /* NSHelpFunctionKey: what a Mac makes of the Insert key */
    case CRKeyDelete: special = 0xF728; break;
    case CRKeyHome: special = 0xF729; break;
    case CRKeyEnd: special = 0xF72B; break;
    case CRKeyPageUp: special = 0xF72C; break;
    case CRKeyPageDown: special = 0xF72D; break;
    case CRKeyMenu: special = NSMenuFunctionKey; break;
    default:
        if (key >= CRKeyF1 && key <= CRKeyF35) special = (unichar)(0xF704 + (key - CRKeyF1));
        break;
    }
    if (special) {
        ev.characters = _cr_key_string(special);
        ev.charactersIgnoringModifiers = ev.characters;
    } else {
        uint32_t c = CRKeyUnicode(key);
        /* "ignoring modifiers" keeps Shift, as AppKit does; Caps Lock and Control are left out */
        ev.charactersIgnoringModifiers =
            _cr_key_string((flags & NSEventModifierFlagShift) ? c : CRKeyUnicode(_crb_key_to_lower(key)));
        /* Control with a letter types the control character: Control+A is U+0001. On a layout of another script
           (ф at the place of A) it is the control character of the Latin letter of that place, as on macOS. */
        if (flags & NSEventModifierFlagControl) {
            if (c >= 0x80) c = CRKeyUnicode(_crb_shortcut_key(key, keycode, flags)) ?: c;
            if (c < 0x80 && ((c | 0x20) >= 'a' && (c | 0x20) <= 'z')) c &= 0x1f;
        }
        ev.characters = _cr_key_string(c);
    }
    return ev;
}

_CRKeyLetters _CROtherLettersOfKeyEvent(NSEvent *event) {
    _CRKeyLetters other = { 0, { 0 } };
    if (!event->_hardwareKeyCode || CRKeyUnicode(event->_key) <= ' ') return other;
    /* (the backend looks for it only with Control or Command) */
    CRKey latin = _crb_shortcut_key(event->_key, event->_hardwareKeyCode, NSEventModifierFlagControl);
    if (latin != event->_key) other.letters[other.count++] = CRKeyUnicode(latin);
    other.count += _crb_letters_in_layouts(event->_hardwareKeyCode, other.letters + other.count,
                                           sizeof(other.letters) / sizeof(other.letters[0]) - other.count);
    return other;
}

/* Shift+F10 and the Menu key ask for the context menu on Windows and Linux. A key which is held asks once. */
static BOOL _cr_key_asks_for_menu(CRKey key, NSEventModifierFlags flags) {
    NSEventModifierFlags held = flags & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption |
                                         NSEventModifierFlagCommand);
    if (_CRKeyRepeats) return NO;
    return key == CRKeyMenu ? held == 0 : key == CRKeyF1 + 9 && held == NSEventModifierFlagShift;
}

/* What the hotkey for context menus does in AppKit (macOS 15): contextMenuKeyDown: goes up the responder chain, and if
   nobody takes it showContextMenuForSelection: does. NO: no view has a menu, or the key is for the native text. */
static BOOL _cr_open_menu_for_key(NSView *view, NSEvent *event) {
    /* (a native text opens its own menu for the key: cut, copy, paste) */
    BOOL text = [view isKindOfClass:[NSText class]] || [view isKindOfClass:[NSTextField class]];
    if (text && !_CRViewAnswersSecondaryClick(view)) return NO;
    /* the view a backend names may be the one around the native widget of the first responder */
    NSResponder *first = view.window.firstResponder;
    if (![first isKindOfClass:[NSView class]] || ![(NSView *)first isDescendantOf:view]) first = view;
    g_cr_menu_key_unhandled = NO;
    [first contextMenuKeyDown:event];
    if (g_cr_menu_key_unhandled) {
        g_cr_menu_key_unhandled = NO;
        [first showContextMenuForSelection:nil];
    }
    BOOL opened = !g_cr_menu_key_unhandled;
    g_cr_menu_key_unhandled = NO;
    return opened;
}

/* A key went down for the view which has the keyboard focus. As in AppKit, a keyDown: that does not hand the event on
   (to super or the next responder) consumes it (YES: the toolkit must not handle the key any more); one that does,
   with nobody taking it, leaves it to the toolkit's default handling: focus navigation with Tab and the arrows, the
   default button, and so on (NO). Before that, the keys for the context menu open that of the view. */
BOOL _CRViewKeyDown(NSView *view, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    /* a modifier key alone is no key down in AppKit: it is flagsChanged: (see _CRWindowFlagsChanged), which the
       toolkit still gets to see */
    if (_CRKeyModifierFlag(key) != 0) return NO;
    g_cr_key_down_unhandled = NO;
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyDown, key, keycode, flags);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view keyDown:ev];
    BOOL unhandled = g_cr_key_down_unhandled;
    if (unhandled && _cr_key_asks_for_menu(key, flags)) unhandled = !_cr_open_menu_for_key(view, ev);
    g_cr_key_down_unhandled = NO;
    _CRSetCurrentEvent(prevEvent);
    return !unhandled;
}

void _CRViewKeyUp(NSView *view, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    if (_CRKeyModifierFlag(key) != 0) return;
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyUp, key, keycode, flags);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view keyUp:ev];
    _CRSetCurrentEvent(prevEvent);
}

/* Mouse presses on the window pass through -[NSWindow sendEvent:] first, as in AppKit. If a window
   subclass intercepts the event without calling [super sendEvent:], the toolkit's sequence is claimed so child
   widgets do not also act on it. */
BOOL _CRWindowSendMouseDown(NSWindow *win, unsigned btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    _CRExpansionToolTipDismiss();
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = win;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    if (btn == CRButtonSecondary) ev.type = NSEventTypeRightMouseDown;
    else if (btn == CRButtonPrimary) ev.type = NSEventTypeLeftMouseDown;
    else ev.type = NSEventTypeOtherMouseDown;
    ev.locationInWindow = point;

    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    _CRMenuBarWindowPressed(win, btn, point);
    BOOL forwarded = [win _crSendEvent:ev];
    _CRSetCurrentEvent(prevEvent);
    return forwarded;
}
