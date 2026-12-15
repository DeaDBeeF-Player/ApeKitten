#ifndef CRIOLLO_APPKIT_NSVIEW_H
#define CRIOLLO_APPKIT_NSVIEW_H

#import <Foundation/Foundation.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSPasteboard.h>

static const CGFloat NSViewNoIntrinsicMetric = -1.0;

typedef float NSLayoutPriority;
static const NSLayoutPriority NSLayoutPriorityRequired = 1000.0f;
static const NSLayoutPriority NSLayoutPriorityDefaultHigh = 750.0f;
static const NSLayoutPriority NSLayoutPriorityDefaultLow = 250.0f;

typedef NS_ENUM(NSInteger, NSLayoutConstraintOrientation) {
    NSLayoutConstraintOrientationHorizontal = 0,
    NSLayoutConstraintOrientationVertical = 1
};

@class NSView;
@class CALayer;

@interface NSLayoutConstraint : NSObject
@property (nonatomic, assign, getter=isActive) BOOL active;
+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
@end

@interface NSLayoutAnchor : NSObject
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
@end

@interface NSLayoutXAxisAnchor : NSLayoutAnchor
@end

@interface NSLayoutYAxisAnchor : NSLayoutAnchor
@end

@interface NSLayoutDimension : NSLayoutAnchor
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c;
@end

@interface NSView : NSResponder

@property (nonatomic, assign) NSRect frame;
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, readonly) NSSize intrinsicContentSize;
@property (nonatomic, assign) BOOL translatesAutoresizingMaskIntoConstraints;
@property (nonatomic, assign) BOOL wantsLayer;
@property (nonatomic, strong) CALayer *layer;
@property (nonatomic, readonly, weak) NSView *superview;
@property (nonatomic, readonly, copy) NSArray<NSPasteboardType> *registeredDraggedTypes;

@property (nonatomic, readonly) NSLayoutXAxisAnchor *leadingAnchor;
@property (nonatomic, readonly) NSLayoutXAxisAnchor *trailingAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *topAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *bottomAnchor;
@property (nonatomic, readonly) NSLayoutXAxisAnchor *centerXAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *centerYAnchor;
@property (nonatomic, readonly) NSLayoutDimension *widthAnchor;
@property (nonatomic, readonly) NSLayoutDimension *heightAnchor;

- (instancetype)initWithFrame:(NSRect)frameRect;
- (void)addSubview:(NSView *)view;
- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (void)setNeedsDisplay:(BOOL)flag;
- (void)drawRect:(NSRect)dirtyRect;
- (CALayer *)makeBackingLayer;
- (void)viewDidChangeBackingProperties;
- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view;
- (void)registerForDraggedTypes:(NSArray<NSPasteboardType> *)newTypes;
- (void)unregisterDraggedTypes;
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                               event:(NSEvent *)event
                                              source:(id<NSDraggingSource>)source;

@end

#endif /* CRIOLLO_APPKIT_NSVIEW_H */
