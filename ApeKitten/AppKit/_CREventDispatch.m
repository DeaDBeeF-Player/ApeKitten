/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The NSEvent builders and the dispatch of input to views, and the queue of -[NSWindow nextEventMatchingMask:].
 * A backend only translates the events of its toolkit and calls these (see _CREvents.h).
 */

#import "_CREvents.h"
#import <objc/runtime.h>
#import <stdlib.h>
#import <stdio.h>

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
        /* the units given here are U+0800 and up: three bytes of UTF-8 */
        char utf8[4] = { (char)(0xE0 | (unit >> 12)), (char)(0x80 | ((unit >> 6) & 0x3F)),
                         (char)(0x80 | (unit & 0x3F)), '\0' };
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

/* A button went down on a view (point: window coordinates, Y up). YES if some responder took the press (a mouseDown:
   which does not hand it on to super), NO if it went through the whole chain: GTK 3 lets the native widgets have a
   press nobody took. */
BOOL _CRViewMouseDown(NSView *view, unsigned btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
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
    if (btn == CRButtonSecondary) {
        ev.type = NSEventTypeRightMouseDown;
        g_otherPressView = view;
        g_otherPressButton = btn;
        g_otherPressPoint = point;
        [view rightMouseDown:ev];
    } else if (btn == CRButtonPrimary) {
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

void _CRViewForwardedSecondaryDown(NSView *view, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = NSEventTypeRightMouseDown;
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(CRButtonSecondary);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view rightMouseDown:ev];
    _CRSetCurrentEvent(prevEvent);
}

void _CRViewMouseUp(NSView *view, unsigned btn, int nPress, NSEventModifierFlags flags, NSPoint point) {
    NSEvent *ev = [[NSEvent alloc] init];
    _CRPressedButtonsMask &= ~_cr_button_bit(btn);
    ev.window = view.window;
    ev.clickCount = (NSInteger)nPress;
    ev.buttonNumber = _cr_button_number(btn);
    ev.modifierFlags = flags;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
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
}

void _CRViewPrimaryDragEnded(NSView *view, NSPoint point) {
    _CRPressedButtonsMask &= ~_cr_button_bit(CRButtonPrimary);
    if (g_trackingDepth <= 0) return;
    NSEvent *ev = [[NSEvent alloc] init];
    ev.window = view.window;
    ev.type = NSEventTypeLeftMouseUp;
    ev.locationInWindow = point;
    _CRMouseLocation = ev.locationInWindow;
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
    _CRMouseLocation = ev.locationInWindow;
    ev.deltaX = dx;
    ev.deltaY = dy;
    if (btn == CRButtonPrimary) {
        if (_cr_queue_if_tracking(ev)) return;
    }
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    if (btn == CRButtonSecondary) [view rightMouseDragged:ev];
    else if (btn == CRButtonPrimary) [view mouseDragged:ev];
    else [view otherMouseDragged:ev];
    _CRSetCurrentEvent(prevEvent);
}

void _CRViewMouseDragged(NSView *view, NSEventModifierFlags flags, NSPoint point, double dx, double dy) {
    _CRViewMouseDraggedButton(view, CRButtonPrimary, flags, point, dx, dy);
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
    for (NSTrackingArea *area in [view _crTrackingAreas]) {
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
    for (NSTrackingArea *area in [view _crTrackingAreas]) {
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
    for (NSTrackingArea *area in [view _crTrackingAreas]) {
        if ((area.options & NSTrackingMouseEnteredAndExited) && area.owner && area.owner != view &&
            [area.owner respondsToSelector:@selector(mouseExited:)]) {
            [area.owner mouseExited:ev];
        }
    }
    _CRSetCurrentEvent(prevEvent);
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
        case CRKeyCapsLock: return NSEventModifierFlagCapsLock;
        default: return 0;
    }
}

/* A modifier key went down or up alone: -flagsChanged: of the window's first responder, with the modifier flags as they
   are after the key (the flags of a key event are the ones before it). Caps Lock is a toggle: the press changes it,
   its release is no change. Local event monitors for NSEventMaskFlagsChanged see it first. */
void _CRWindowFlagsChanged(NSWindow *window, CRKey key, unsigned keycode, NSEventModifierFlags flags, BOOL press) {
    NSEventModifierFlags bit = _CRKeyModifierFlag(key);
    if (!bit || !window) return;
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

NSEvent *_CRMakeKeyEvent(NSEventType type, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    NSEvent *ev = [[NSEvent alloc] init];
    ev.type = type;
    ev.keyCode = (unsigned short)keycode;
    ev.modifierFlags = flags;
    uint32_t uc = CRKeyUnicode(key);
    if (uc > 0 && uc < 128) {
        char buf[2] = { (char)uc, '\0' };
        ev.characters = [NSString stringWithUTF8String:buf];
    } else {
        ev.characters = @"";
    }
    /* the keys AppKit gives as private characters or controls */
    unichar special = 0;
    switch (key) {
    case CRKeyReturn: case CRKeyKeypadEnter: special = 0x0d; break;
    case CRKeyEscape: special = 0x1b; break;
    case CRKeyBackspace: special = 0x7f; break;
    case CRKeyTab: special = 0x09; break;
    case CRKeyDelete: special = 63272; break;
    case CRKeyPageUp: special = 63276; break;
    case CRKeyPageDown: special = 63277; break;
    case CRKeyHome: special = 63273; break;
    case CRKeyEnd: special = 63275; break;
    case CRKeyUp: special = 63232; break;
    case CRKeyDown: special = 63233; break;
    case CRKeyLeft: special = 63234; break;
    case CRKeyRight: special = 63235; break;
    default: break;
    }
    if (special) {
        ev.characters = special >= 0xF700 ? [[_CRKeyString alloc] initWithUnit:special]
                                          : [NSString stringWithFormat:@"%c", (char)special];
        ev.charactersIgnoringModifiers = ev.characters;
    } else {
        /* the character of the key without Shift (letters lower case) */
        uint32_t lower = CRKeyUnicode(_crb_key_to_lower(key));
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
   (to super or the next responder) consumes it (YES: the toolkit must not handle the key any more); one that does,
   with nobody taking it, leaves it to the toolkit's default handling: focus navigation with Tab and the arrows, the
   default button, and so on (NO). */
BOOL _CRViewKeyDown(NSView *view, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    /* a modifier key alone is no key down in AppKit: it is flagsChanged: (see _CRWindowFlagsChanged), which the
       toolkit still gets to see */
    if (_CRKeyModifierFlag(key) != 0) return NO;
    g_cr_key_down_unhandled = NO;
    NSEvent *ev = _CRMakeKeyEvent(NSEventTypeKeyDown, key, keycode, flags);
    NSEvent *prevEvent = _CRSetCurrentEvent(ev);
    [view keyDown:ev];
    _CRSetCurrentEvent(prevEvent);
    BOOL unhandled = g_cr_key_down_unhandled;
    g_cr_key_down_unhandled = NO;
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
    BOOL forwarded = [win _crSendEvent:ev];
    _CRSetCurrentEvent(prevEvent);
    return forwarded;
}
