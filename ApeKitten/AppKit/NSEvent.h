/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSEVENT_H
#define APEKITTEN_APPKIT_NSEVENT_H

#import <Foundation/Foundation.h>

typedef NS_OPTIONS(NSUInteger, NSEventModifierFlags) {
    NSEventModifierFlagCapsLock = 1 << 16,
    NSEventModifierFlagShift    = 1 << 17,
    NSEventModifierFlagControl  = 1 << 18,
    NSEventModifierFlagOption   = 1 << 19,
    NSEventModifierFlagCommand  = 1 << 20,
    NSEventModifierFlagFunction = 1 << 23
};

typedef NS_ENUM(NSUInteger, NSEventType) {
    NSEventTypeLeftMouseDown    = 1,
    NSEventTypeLeftMouseUp      = 2,
    NSEventTypeRightMouseDown   = 3,
    NSEventTypeRightMouseUp     = 4,
    NSEventTypeMouseMoved       = 5,
    NSEventTypeLeftMouseDragged = 6,
    NSEventTypeRightMouseDragged = 7,
    NSEventTypeMouseEntered     = 8,
    NSEventTypeMouseExited      = 9,
    NSEventTypeKeyDown          = 10,
    NSEventTypeKeyUp            = 11,
    NSEventTypeFlagsChanged     = 12,
    NSEventTypeScrollWheel      = 22,
    NSEventTypeOtherMouseDown   = 25,
    NSEventTypeOtherMouseUp     = 26,
    NSEventTypeOtherMouseDragged = 27
};

typedef NSUInteger NSEventMask;
static const NSEventMask NSEventMaskLeftMouseDown    = 1UL << NSEventTypeLeftMouseDown;
static const NSEventMask NSEventMaskLeftMouseDragged = 1UL << NSEventTypeLeftMouseDragged;
static const NSEventMask NSEventMaskKeyDown          = 1UL << NSEventTypeKeyDown;
static const NSEventMask NSEventMaskFlagsChanged     = 1UL << 12;
static const NSEventMask NSEventMaskAny              = NSUIntegerMax;

typedef NS_OPTIONS(NSUInteger, NSEventPhase) {
    NSEventPhaseNone    = 0,
    NSEventPhaseBegan   = 1 << 0,
    NSEventPhaseChanged = 1 << 2,
    NSEventPhaseEnded   = 1 << 3
};

@class NSWindow;

@interface NSEvent : NSObject

@property (nonatomic, assign) NSEventType type;
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic, assign) NSPoint locationInWindow;
@property (nonatomic, assign) NSInteger clickCount;
@property (nonatomic, assign) NSInteger buttonNumber;
@property (nonatomic, assign) NSEventModifierFlags modifierFlags;
@property (class, readonly) NSEventModifierFlags modifierFlags;
@property (nonatomic, copy) NSString *characters;
@property (nonatomic, copy) NSString *charactersIgnoringModifiers;
@property (nonatomic, assign) unsigned short keyCode;
@property (nonatomic, assign) CGFloat deltaX;
@property (nonatomic, assign) CGFloat deltaY;
@property (nonatomic, assign) CGFloat scrollingDeltaX;
@property (nonatomic, assign) CGFloat scrollingDeltaY;
@property (nonatomic, assign) BOOL hasPreciseScrollingDeltas;
@property (nonatomic, assign, getter=isDirectionInvertedFromDevice) BOOL directionInvertedFromDevice;
@property (nonatomic, assign) NSEventPhase phase;
@property (nonatomic, assign) NSEventPhase momentumPhase;

+ (NSPoint)mouseLocation;
+ (NSUInteger)pressedMouseButtons;
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block;
+ (void)removeMonitor:(id)eventMonitor;

@end

@interface NSResponder : NSObject

@property (nonatomic, weak) NSResponder *nextResponder;
@property (nonatomic, readonly) BOOL acceptsFirstResponder;

- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;

- (void)mouseDown:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)mouseEntered:(NSEvent *)event;
- (void)mouseExited:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)rightMouseDragged:(NSEvent *)event;
/* The other buttons: buttonNumber 2 is the middle one, 3 and up the side buttons (GDK 8 and 9 are 3 and 4) */
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event;
/* A modifier key (Shift, Control, Option, Command, Caps Lock) went down or up alone; modifierFlags are the new ones */
- (void)flagsChanged:(NSEvent *)event;
- (void)scrollWheel:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;

@end

#endif /* APEKITTEN_APPKIT_NSEVENT_H */
