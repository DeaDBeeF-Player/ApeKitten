/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSEVENT_H
#define APEKITTEN_APPKIT_NSEVENT_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(NSUInteger, NSEventModifierFlags) {
    NSEventModifierFlagCapsLock = 1 << 16,
    NSEventModifierFlagShift    = 1 << 17,
    NSEventModifierFlagControl  = 1 << 18,
    NSEventModifierFlagOption   = 1 << 19,
    NSEventModifierFlagCommand  = 1 << 20,
    NSEventModifierFlagNumericPad = 1 << 21,
    NSEventModifierFlagHelp     = 1 << 22,
    NSEventModifierFlagFunction = 1 << 23
} NS_SWIFT_NAME(NSEvent.ModifierFlags);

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
    NSEventTypeCursorUpdate     = 17,
    NSEventTypeScrollWheel      = 22,
    NSEventTypeOtherMouseDown   = 25,
    NSEventTypeOtherMouseUp     = 26,
    NSEventTypeOtherMouseDragged = 27
} NS_SWIFT_NAME(NSEvent.EventType);

typedef NS_OPTIONS(unsigned long long, NSEventMask) {
    NSEventMaskLeftMouseDown    = 1ULL << NSEventTypeLeftMouseDown,
    NSEventMaskLeftMouseUp      = 1ULL << NSEventTypeLeftMouseUp,
    NSEventMaskLeftMouseDragged = 1ULL << NSEventTypeLeftMouseDragged,
    NSEventMaskKeyDown          = 1ULL << NSEventTypeKeyDown,
    NSEventMaskFlagsChanged     = 1ULL << 12,
    NSEventMaskOtherMouseUp     = 1ULL << NSEventTypeOtherMouseUp,
    NSEventMaskAny              = NSUIntegerMax
} NS_SWIFT_NAME(NSEvent.EventTypeMask);

typedef NS_OPTIONS(NSUInteger, NSEventPhase) {
    NSEventPhaseNone    = 0,
    NSEventPhaseBegan   = 1 << 0,
    NSEventPhaseChanged = 1 << 2,
    NSEventPhaseEnded   = 1 << 3
} NS_SWIFT_NAME(NSEvent.Phase);

@class NSWindow;
@class NSTrackingArea;

@interface NSEvent : NSObject <NSCopying>

@property (nonatomic, assign) NSEventType type;
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic, assign) NSPoint locationInWindow;
@property (nonatomic, assign) NSInteger clickCount;
@property (nonatomic, assign) NSInteger buttonNumber;
@property (nonatomic, assign) NSEventModifierFlags modifierFlags;
@property (class, readonly) NSEventModifierFlags modifierFlags;
@property (nullable, nonatomic, copy) NSString *characters;
@property (nullable, nonatomic, copy) NSString *charactersIgnoringModifiers;
@property (nonatomic, assign) unsigned short keyCode;
/* A key down of a key which is held: not the first one of the press */
@property (nonatomic, assign, getter=isARepeat) BOOL ARepeat;
@property (nonatomic, assign) CGFloat deltaX;
@property (nonatomic, assign) CGFloat deltaY;
@property (nonatomic, assign) CGFloat scrollingDeltaX;
@property (nonatomic, assign) CGFloat scrollingDeltaY;
@property (nonatomic, assign) BOOL hasPreciseScrollingDeltas;
@property (nonatomic, assign, getter=isDirectionInvertedFromDevice) BOOL directionInvertedFromDevice;
@property (nonatomic, assign) NSEventPhase phase;
@property (nonatomic, assign) NSEventPhase momentumPhase;
/* The area which the pointer entered or left (mouseEntered:, mouseExited:), else nil */
@property (nullable, nonatomic, strong) NSTrackingArea *trackingArea;

@property (class, readonly) NSPoint mouseLocation;
@property (class, readonly) NSUInteger pressedMouseButtons;
+ (nullable id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block;
+ (void)removeMonitor:(id)eventMonitor;

@end

@interface NSResponder : NSObject

@property (nonatomic, weak) NSResponder *nextResponder NS_SWIFT_NAME(nextResponder);
@property (nonatomic, readonly) BOOL acceptsFirstResponder;
/* The undo manager of whoever is next in the responder chain (a view: its window's); nil when nobody has one */
@property (nullable, nonatomic, readonly, strong) NSUndoManager *undoManager;

- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
/* Asked of a view, and by way of the responder chain of those around it, before a click makes `responder` (the view
   itself) the first responder (Windows) */
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(nullable NSEvent *)event;

- (void)mouseDown:(NSEvent *)event NS_SWIFT_NAME(mouseDown(with:));
- (void)mouseUp:(NSEvent *)event NS_SWIFT_NAME(mouseUp(with:));
- (void)mouseDragged:(NSEvent *)event NS_SWIFT_NAME(mouseDragged(with:));
- (void)mouseMoved:(NSEvent *)event NS_SWIFT_NAME(mouseMoved(with:));
- (void)mouseEntered:(NSEvent *)event NS_SWIFT_NAME(mouseEntered(with:));
- (void)mouseExited:(NSEvent *)event NS_SWIFT_NAME(mouseExited(with:));
/* The pointer came into a tracking area with NSTrackingCursorUpdate: the place to -set the cursor for it. A view with a
   cursor rect at the point leaves it to that; otherwise the next responder is asked. */
- (void)cursorUpdate:(NSEvent *)event NS_SWIFT_NAME(cursorUpdate(with:));
- (void)rightMouseDown:(NSEvent *)event NS_SWIFT_NAME(rightMouseDown(with:));
- (void)rightMouseUp:(NSEvent *)event NS_SWIFT_NAME(rightMouseUp(with:));
- (void)rightMouseDragged:(NSEvent *)event NS_SWIFT_NAME(rightMouseDragged(with:));
/* The other buttons: buttonNumber 2 is the middle one, 3 and up the side buttons (GDK 8 and 9 are 3 and 4) */
- (void)otherMouseDown:(NSEvent *)event NS_SWIFT_NAME(otherMouseDown(with:));
- (void)otherMouseUp:(NSEvent *)event NS_SWIFT_NAME(otherMouseUp(with:));
- (void)otherMouseDragged:(NSEvent *)event NS_SWIFT_NAME(otherMouseDragged(with:));
/* A modifier key (Shift, Control, Option, Command, Caps Lock) went down or up alone; modifierFlags are the new ones */
- (void)flagsChanged:(NSEvent *)event NS_SWIFT_NAME(flagsChanged(with:));
- (void)scrollWheel:(NSEvent *)event NS_SWIFT_NAME(scrollWheel(with:));
- (void)keyDown:(NSEvent *)event NS_SWIFT_NAME(keyDown(with:));
- (void)keyUp:(NSEvent *)event NS_SWIFT_NAME(keyUp(with:));
/* APEKITTEN STUB: other keys than AppKit's, a hotkey of the system (Control+Return): Shift+F10 and the Menu key.
   The key for the context menu, which nobody took as a key equivalent or in -keyDown:. Overridden to do something else, with
   a call of super to pass it on; if nobody in the responder chain takes it, the first responder gets
   -showContextMenuForSelection:. */
- (void)contextMenuKeyDown:(NSEvent *)event NS_SWIFT_NAME(contextMenuKeyDown(_:));
/* Opens a context menu at the selection. A view does it with what -menuForEvent: answers (see NSViewContentSelectionInfo in
   NSView.h); a responder without a menu passes it on to the next one (here also by a call of super). */
- (void)showContextMenuForSelection:(nullable id)sender NS_SWIFT_NAME(showContextMenuForSelection(_:));

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSEVENT_H */
