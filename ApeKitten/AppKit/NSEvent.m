/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CREvents.h"
#import "_CRWindow.h"

/* A handler added with +addLocalMonitorForEventsMatchingMask:handler: */
@interface _CRLocalMonitor : NSObject {
@public
    NSEventMask _mask;
    NSEvent *(^_block)(NSEvent *);
}
@end
@implementation _CRLocalMonitor
@end
static NSMutableArray *g_localMonitors;

NSPoint _CRMouseLocation = { -1e6, -1e6 };
/* The buttons held, kept from the presses and releases the views get: the pointer device does not always report
   its buttons (the state read from it is empty during a drag) */
NSUInteger _CRPressedButtonsMask;

/* -[NSApplication currentEvent]: the event whose handler runs now (see _CREvents.h) */
static NSEvent *g_currentEvent;

NSEvent *_CRCurrentEvent(void) { return g_currentEvent; }

NSEvent *_CRSetCurrentEvent(NSEvent *event) {
    NSEvent *previous = g_currentEvent;
    g_currentEvent = event;
    /* (an event of the user may change what the toolbar items can do, as AppKit's -[NSWindow update] assumes) */
    if (event && event.type != NSEventTypeMouseMoved) _CRToolbarsNeedValidation();
    return previous;
}

@implementation NSEvent
/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}
/* The pointer on the screen, Y up from the bottom of the primary monitor. Where the toolkit cannot tell where the
   pointer is (GTK 4 outside of its windows), it is the last position a view saw (in window coordinates), or far off
   after the pointer left. */
+ (NSPoint)mouseLocation {
    NSPoint point;
    if (_crb_pointer_on_screen(&point)) return point;
    return _CRMouseLocation;
}
+ (NSUInteger)pressedMouseButtons {
    return _CRPressedButtonsMask | _crb_pressed_mouse_buttons();
}
+ (NSEventModifierFlags)modifierFlags {
    return _crb_modifier_flags();
}
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block {
    _CRLocalMonitor *monitor = [[_CRLocalMonitor alloc] init];
    monitor->_mask = mask;
    monitor->_block = [block copy];
    if (!g_localMonitors) g_localMonitors = [NSMutableArray array];
    [g_localMonitors addObject:monitor];
    return monitor;
}
+ (void)removeMonitor:(id)eventMonitor {
    if (eventMonitor) [g_localMonitors removeObject:eventMonitor];
}
@end

BOOL _CRRunLocalKeyMonitors(NSEvent *event) {
    NSEventMask bit = (NSEventMask)1 << event.type;
    for (_CRLocalMonitor *monitor in [g_localMonitors copy]) {
        if (!(monitor->_mask & bit) || ![g_localMonitors containsObject:monitor]) continue;
        if (monitor->_block(event) == nil) return YES;
    }
    return NO;
}
