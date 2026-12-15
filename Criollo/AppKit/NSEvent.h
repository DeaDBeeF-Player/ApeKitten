#ifndef CRIOLLO_APPKIT_NSEVENT_H
#define CRIOLLO_APPKIT_NSEVENT_H

#import <Foundation/Foundation.h>

typedef NS_OPTIONS(NSUInteger, NSEventModifierFlags) {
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
    NSEventTypeMouseEntered     = 8,
    NSEventTypeMouseExited      = 9,
    NSEventTypeKeyDown          = 10,
    NSEventTypeKeyUp            = 11,
    NSEventTypeScrollWheel      = 22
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
@property (nonatomic, assign) unsigned short keyCode;
@property (nonatomic, assign) CGFloat deltaX;
@property (nonatomic, assign) CGFloat deltaY;
@property (nonatomic, assign) CGFloat scrollingDeltaX;
@property (nonatomic, assign) CGFloat scrollingDeltaY;
@property (nonatomic, assign) BOOL hasPreciseScrollingDeltas;

+ (NSPoint)mouseLocation;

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
- (void)scrollWheel:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;

@end

#endif /* CRIOLLO_APPKIT_NSEVENT_H */
