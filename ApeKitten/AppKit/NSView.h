/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSVIEW_H
#define APEKITTEN_APPKIT_NSVIEW_H

#import <Foundation/Foundation.h>
#import <AppKit/NSAnimationContext.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSPasteboard.h>

NS_ASSUME_NONNULL_BEGIN

static const CGFloat NSViewNoIntrinsicMetric NS_SWIFT_NAME(NSView.noIntrinsicMetric) = -1.0;

typedef float NSLayoutPriority NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSLayoutConstraint.Priority);
static const NSLayoutPriority NSLayoutPriorityRequired = 1000.0f;
static const NSLayoutPriority NSLayoutPriorityDefaultHigh = 750.0f;
static const NSLayoutPriority NSLayoutPriorityDefaultLow = 250.0f;

typedef NS_ENUM(NSInteger, NSLayoutConstraintOrientation) {
    NSLayoutConstraintOrientationHorizontal = 0,
    NSLayoutConstraintOrientationVertical = 1
} NS_SWIFT_NAME(NSLayoutConstraint.Orientation);

typedef NS_ENUM(NSUInteger, NSFocusRingType) {
    NSFocusRingTypeDefault = 0,
    NSFocusRingTypeNone = 1,
    NSFocusRingTypeExterior = 2
};

typedef NSString *NSUserInterfaceItemIdentifier NS_TYPED_EXTENSIBLE_ENUM;

@class NSView;
@class NSWindow;
@class NSScrollView;
@class NSMenu;
@class CALayer;
@class NSAppearance;
@class NSTrackingArea;
@class NSCursor;

@interface NSLayoutConstraint : NSObject <NSAnimatablePropertyContainer>
@property (nonatomic, assign, getter=isActive) BOOL active;
@property (nonatomic, assign) NSLayoutPriority priority;
/* As in AppKit it goes step by step when it is set through the animator, and the layout follows it */
@property (nonatomic, assign) CGFloat constant;
- (instancetype)animator;
+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
+ (void)deactivateConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
@end

@interface NSLayoutAnchor : NSObject <NSCopying>
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor NS_SWIFT_NAME(constraint(equalTo:));
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c NS_SWIFT_NAME(constraint(equalTo:constant:));
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor NS_SWIFT_NAME(constraint(greaterThanOrEqualTo:));
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c NS_SWIFT_NAME(constraint(greaterThanOrEqualTo:constant:));
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor NS_SWIFT_NAME(constraint(lessThanOrEqualTo:));
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c NS_SWIFT_NAME(constraint(lessThanOrEqualTo:constant:));
@end

@interface NSLayoutXAxisAnchor : NSLayoutAnchor
@end

@interface NSLayoutYAxisAnchor : NSLayoutAnchor
@end

@interface NSLayoutDimension : NSLayoutAnchor
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c NS_SWIFT_NAME(constraint(equalToConstant:));
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c NS_SWIFT_NAME(constraint(greaterThanOrEqualToConstant:));
- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c NS_SWIFT_NAME(constraint(lessThanOrEqualToConstant:));
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m NS_SWIFT_NAME(constraint(equalTo:multiplier:));
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c NS_SWIFT_NAME(constraint(equalTo:multiplier:constant:));
@end

@interface NSView : NSResponder <NSAnimatablePropertyContainer>

@property (nonatomic, assign) NSRect frame;
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, assign) NSFocusRingType focusRingType;
@property (nonatomic, assign) NSEdgeInsets additionalSafeAreaInsets;
@property (nonatomic, assign) BOOL translatesAutoresizingMaskIntoConstraints;
@property (nonatomic, assign) BOOL wantsLayer;
@property (nullable, nonatomic, strong) CALayer *layer;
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
@property (nonatomic, assign) BOOL postsFrameChangedNotifications;
@property (nonatomic, readonly) NSEdgeInsets safeAreaInsets;
@property (nullable, nonatomic, copy) NSString *identifier;
@property (nullable, nonatomic, strong) NSMenu *menu;
/* The menu to show for a secondary click at this event; the view's menu unless a subclass chooses otherwise */
- (nullable NSMenu *)menuForEvent:(NSEvent *)event;
@property (nullable, nonatomic, copy) NSString *toolTip;
@property (nonatomic, assign) NSInteger tag;
@property (nonatomic, assign) BOOL needsLayout;
@property (nonatomic, assign) BOOL needsDisplay;
@property (nonatomic, assign) BOOL refusesFirstResponder;
@property (nonatomic, readonly, copy) NSArray<NSPasteboardType> *registeredDraggedTypes;

- (instancetype)initWithFrame:(NSRect)frameRect NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (void)addSubview:(NSView *)view;
- (void)addSubview:(NSView *)view positioned:(NSInteger)place relativeTo:(nullable NSView *)otherView;
- (void)removeFromSuperview;
/* YES also for the view itself; the document of a scroll view is in its clip view and in the scroll view */
- (BOOL)isDescendantOf:(NSView *)view NS_SWIFT_NAME(isDescendant(of:));
- (void)setNeedsDisplay:(BOOL)flag;
- (void)setNeedsDisplayInRect:(NSRect)invalidRect NS_SWIFT_NAME(setNeedsDisplay(_:));
- (void)layout;
- (void)layoutSubtreeIfNeeded;
- (void)setFrameSize:(NSSize)newSize;
- (void)setFrameOrigin:(NSPoint)newOrigin;
- (nullable NSView *)hitTest:(NSPoint)point;
- (void)didAddSubview:(NSView *)subview;
/* Called before a subview is taken out of the view (removeFromSuperview, or when it moves to another view) */
- (void)willRemoveSubview:(NSView *)subview;
/* Called when the view (or one above it) is put into or taken out of a superview or a window; a view is in a window
   when the window's content view is that view or above it. As in AppKit the window is told of at every change of the
   superview, also when it stays the same one. */
- (void)viewWillMoveToSuperview:(nullable NSView *)newSuperview NS_SWIFT_NAME(viewWillMove(toSuperview:));
- (void)viewDidMoveToSuperview;
- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow NS_SWIFT_NAME(viewWillMove(toWindow:));
- (void)viewDidMoveToWindow;
- (BOOL)autoscroll:(NSEvent *)event NS_SWIFT_NAME(autoscroll(with:));
/* The owner of a tracking area gets mouseEntered:, mouseExited:, mouseMoved: and cursorUpdate: (as its options say) for
   the area's rect, in the view's coordinates, or with NSTrackingInVisibleRect for all that shows of the view. As in
   AppKit a view without a tracking area gets none of them. */
- (void)addTrackingArea:(id)trackingArea;
- (void)removeTrackingArea:(id)trackingArea;
/* Called when the view has moved, has another size or shows another part of itself: the place to make the areas again */
- (void)updateTrackingAreas;
@property (readonly, copy) NSArray<NSTrackingArea *> *trackingAreas;
/* Cursor rects: where in the view (its coordinates) the pointer has which cursor. A view says so in -resetCursorRects,
   which is called when it has none yet, and again when the view is invalidated (-[NSWindow invalidateCursorRectsForView:])
   or when its size, position, window or hidden state changed. Of overlapping rects the one added last counts, and
   the rects of a subview come before those of its superview. */
- (void)resetCursorRects;
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
- (void)removeCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
- (void)discardCursorRects;
@property (nonatomic, readonly, strong) NSAppearance *effectiveAppearance;
- (nullable id)bitmapImageRepForCachingDisplayInRect:(NSRect)rect;
- (void)cacheDisplayInRect:(NSRect)rect toBitmapImageRep:(id)bitmapImageRep;
- (void)scrollPoint:(NSPoint)point;
/* Scrolls the enclosing scroll view by the least that shows the rect (the view's coordinates); NO when nothing moved
   (the rect shows already, or there is no scroll view) */
- (BOOL)scrollRectToVisible:(NSRect)rect NS_SWIFT_NAME(scrollToVisible(_:));
/* What is not cut off by the window's content and by the views around it which clip (those of a scroll view do), in the
   view's coordinates. As in AppKit this is cut to the view itself only if the view clips: it can be more than the bounds.
   Without a window there is no limit but the views which clip; nothing shows of a hidden view. */
@property (nonatomic, readonly) NSRect visibleRect;
/* Whether what is in the view, and the shadow of its layer, is cut off at its bounds: NO, except for clip views and the
   rows of tables. The same as masksToBounds of the view's layer, if it has one. (What -drawRect: draws is always cut off
   here, whatever this says, and the dirty rect it gets is never more than the bounds, as it can be in AppKit.) */
@property (nonatomic, assign) BOOL clipsToBounds;
- (instancetype)animator;
@property (readonly, getter=isFlipped) BOOL flipped;
- (void)drawRect:(NSRect)dirtyRect;
- (CALayer *)makeBackingLayer;
- (void)viewDidChangeBackingProperties;
- (NSPoint)convertPoint:(NSPoint)point fromView:(nullable NSView *)view;
- (NSPoint)convertPoint:(NSPoint)point toView:(nullable NSView *)view;
- (NSRect)convertRect:(NSRect)rect fromView:(nullable NSView *)view;
- (NSRect)convertRect:(NSRect)rect toView:(nullable NSView *)view;
- (NSSize)convertSizeToBacking:(NSSize)size NS_SWIFT_NAME(convertToBacking(_:));
- (NSSize)convertSizeFromBacking:(NSSize)size NS_SWIFT_NAME(convertFromBacking(_:));
- (NSPoint)convertPointToBacking:(NSPoint)point NS_SWIFT_NAME(convertToBacking(_:));
- (NSPoint)convertPointFromBacking:(NSPoint)point NS_SWIFT_NAME(convertFromBacking(_:));
- (NSRect)convertRectToBacking:(NSRect)rect NS_SWIFT_NAME(convertToBacking(_:));
- (NSRect)convertRectFromBacking:(NSRect)rect NS_SWIFT_NAME(convertFromBacking(_:));
- (void)registerForDraggedTypes:(NSArray<NSPasteboardType> *)newTypes NS_SWIFT_NAME(registerForDraggedTypes(_:));
- (void)unregisterDraggedTypes;
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                               event:(NSEvent *)event
                                              source:(id<NSDraggingSource>)source;

@end

/* What a view tells of its selection. NSTableView has it; a view of the program which shows a selection may have it too. */
@protocol NSViewContentSelectionInfo <NSObject>
@optional
/* Where a context menu which is asked for by keyboard opens (-showContextMenuForSelection:): below this rect, in the view's
   coordinates, or at the edge of what shows of the view if the rect is scrolled out of it. -menuForEvent: gets a secondary
   mouse down in the middle of the rect (in the view's middle if there is no such property). CGRectNull: nothing is
   selected, and the next responder is asked. */
@property (readonly) NSRect selectionAnchorRect;
@end

/* Anchors and layout guides (NSLayoutConstraint.m) */
@interface NSView (NSLayoutAnchors)

@property (nonatomic, readonly) id safeAreaLayoutGuide;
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

@end

/* Intrinsic and fitting sizes, priorities (NSViewLayout.m) */
@interface NSView (NSConstraintBasedLayout)

@property (nonatomic, readonly) NSSize intrinsicContentSize;
@property (nonatomic, readonly) NSSize fittingSize;
- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (void)invalidateIntrinsicContentSize;
- (NSLayoutPriority)contentHuggingPriorityForOrientation:(NSLayoutConstraintOrientation)orientation;
- (NSLayoutPriority)contentCompressionResistancePriorityForOrientation:(NSLayoutConstraintOrientation)orientation;
/* How far the frame reaches beyond the rect which layout aligns: zero except for text which is not editable */
@property (nonatomic, readonly) NSEdgeInsets alignmentRectInsets;
- (NSRect)alignmentRectForFrame:(NSRect)frame;
- (NSRect)frameForAlignmentRect:(NSRect)rect;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSVIEW_H */
