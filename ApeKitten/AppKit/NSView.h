/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSVIEW_H
#define APEKITTEN_APPKIT_NSVIEW_H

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

typedef NS_ENUM(NSUInteger, NSFocusRingType) {
    NSFocusRingTypeDefault = 0,
    NSFocusRingTypeNone = 1,
    NSFocusRingTypeExterior = 2
};

typedef NSString *NSUserInterfaceItemIdentifier;

@class NSView;
@class NSWindow;
@class NSScrollView;
@class NSMenu;
@class CALayer;
@class NSAppearance;
@class NSTrackingArea;
@class NSCursor;

@interface NSLayoutConstraint : NSObject
@property (nonatomic, assign, getter=isActive) BOOL active;
@property (nonatomic, assign) NSLayoutPriority priority;
@property (nonatomic, assign) CGFloat constant;
+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
+ (void)deactivateConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
@end

@interface NSLayoutAnchor : NSObject
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
@end

@interface NSLayoutXAxisAnchor : NSLayoutAnchor
@end

@interface NSLayoutYAxisAnchor : NSLayoutAnchor
@end

@interface NSLayoutDimension : NSLayoutAnchor
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c;
@end

@interface NSView : NSResponder

@property (nonatomic, assign) NSRect frame;
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, readonly) NSSize intrinsicContentSize;
@property (nonatomic, readonly) NSSize fittingSize;
@property (nonatomic, assign) NSFocusRingType focusRingType;
@property (nonatomic, assign) NSEdgeInsets additionalSafeAreaInsets;
@property (nonatomic, assign) BOOL translatesAutoresizingMaskIntoConstraints;
@property (nonatomic, assign) BOOL wantsLayer;
@property (nonatomic, strong) CALayer *layer;
@property (nonatomic, assign) NSInteger layerContentsRedrawPolicy;
@property (nonatomic, readonly, weak) NSView *superview;
@property (nonatomic, readonly, copy) NSArray<NSView *> *subviews;
@property (nonatomic, readonly, weak) NSWindow *window;
@property (nonatomic, readonly, weak) NSScrollView *enclosingScrollView;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
@property (nonatomic, readonly) BOOL isHiddenOrHasHiddenAncestor;
@property (nonatomic, assign) NSUInteger autoresizingMask;
@property (nonatomic, assign) BOOL autoresizesSubviews;
@property (nonatomic, assign) BOOL postsBoundsChangedNotifications;
@property (nonatomic, readonly) id safeAreaLayoutGuide;
@property (nonatomic, readonly) NSEdgeInsets safeAreaInsets;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, strong) NSMenu *menu;
/* The menu to show for a secondary click at this event; the view's menu unless a subclass chooses otherwise */
- (NSMenu *)menuForEvent:(NSEvent *)event;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, assign) NSInteger tag;
@property (nonatomic, assign) BOOL needsLayout;
@property (nonatomic, assign) BOOL needsDisplay;
@property (nonatomic, assign) BOOL refusesFirstResponder;
@property (nonatomic, readonly, copy) NSArray<NSPasteboardType> *registeredDraggedTypes;

@property (nonatomic, readonly) NSLayoutXAxisAnchor *leadingAnchor;
@property (nonatomic, readonly) NSLayoutXAxisAnchor *trailingAnchor;
@property (nonatomic, readonly) NSLayoutXAxisAnchor *leftAnchor;
@property (nonatomic, readonly) NSLayoutXAxisAnchor *rightAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *topAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *bottomAnchor;
@property (nonatomic, readonly) NSLayoutXAxisAnchor *centerXAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *centerYAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *firstBaselineAnchor;
@property (nonatomic, readonly) NSLayoutYAxisAnchor *lastBaselineAnchor;
@property (nonatomic, readonly) NSLayoutDimension *widthAnchor;
@property (nonatomic, readonly) NSLayoutDimension *heightAnchor;

- (instancetype)initWithFrame:(NSRect)frameRect;
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)addSubview:(NSView *)view;
- (void)addSubview:(NSView *)view positioned:(NSInteger)place relativeTo:(NSView *)otherView;
- (void)removeFromSuperview;
- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (void)setNeedsDisplay:(BOOL)flag;
- (void)setNeedsDisplayInRect:(NSRect)invalidRect;
- (void)layout;
- (void)layoutSubtreeIfNeeded;
- (void)invalidateIntrinsicContentSize;
- (void)setFrameSize:(NSSize)newSize;
- (NSView *)hitTest:(NSPoint)point;
- (void)didAddSubview:(NSView *)subview;
- (BOOL)autoscroll:(NSEvent *)event;
- (void)addTrackingArea:(id)trackingArea;
- (void)removeTrackingArea:(id)trackingArea;
- (NSArray<NSTrackingArea *> *)trackingAreas;
/* Cursor rects: where in the view (its coordinates) the pointer has which cursor. A view says so in -resetCursorRects,
   which is called when it has none yet, and again when the view is invalidated (-[NSWindow invalidateCursorRectsForView:])
   or when its size, position, window or hidden state changed. Of overlapping rects the one added last counts, and
   the rects of a subview come before those of its superview. */
- (void)resetCursorRects;
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
- (void)removeCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
- (void)discardCursorRects;
@property (nonatomic, readonly, strong) NSAppearance *effectiveAppearance;
- (id)bitmapImageRepForCachingDisplayInRect:(NSRect)rect;
- (void)cacheDisplayInRect:(NSRect)rect toBitmapImageRep:(id)bitmapImageRep;
- (void)scrollPoint:(NSPoint)point;
- (instancetype)animator;
- (BOOL)isFlipped;
- (void)drawRect:(NSRect)dirtyRect;
- (CALayer *)makeBackingLayer;
- (void)viewDidChangeBackingProperties;
- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view;
- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect fromView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view;
- (NSSize)convertSizeToBacking:(NSSize)size;
- (NSSize)convertSizeFromBacking:(NSSize)size;
- (NSPoint)convertPointToBacking:(NSPoint)point;
- (NSPoint)convertPointFromBacking:(NSPoint)point;
- (NSRect)convertRectToBacking:(NSRect)rect;
- (NSRect)convertRectFromBacking:(NSRect)rect;
- (void)registerForDraggedTypes:(NSArray<NSPasteboardType> *)newTypes;
- (void)unregisterDraggedTypes;
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                               event:(NSEvent *)event
                                              source:(id<NSDraggingSource>)source;

@end

#endif /* APEKITTEN_APPKIT_NSVIEW_H */
