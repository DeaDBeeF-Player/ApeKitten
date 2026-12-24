/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCONTAINERS_H
#define APEKITTEN_APPKIT_NSCONTAINERS_H

#import <AppKit/NSView.h>
#import <AppKit/NSImage.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSClipView : NSView
@property (nullable, nonatomic, strong) __kindof NSView *documentView;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign) BOOL copiesOnScroll;
@property (nonatomic, readonly) NSRect documentVisibleRect;
/* The origin of the bounds of a scroll view's clip view is how far the document is scrolled. Both methods scroll, not
   beyond the document (in AppKit -scrollToPoint: does). */
- (void)scrollToPoint:(NSPoint)newOrigin;
- (void)setBoundsOrigin:(NSPoint)newOrigin;
/* The bounds nearest to the proposed ones which show the document and nothing beyond it, 0 on an axis on which more shows
   than the document has. As in AppKit a subclass can say more, and is asked by -[NSView scrollPoint:],
   -scrollRectToVisible: and -setBoundsOrigin:, not by -scrollToPoint:, when the user scrolls, and when the size of what
   shows changes. Only the origin of the answer counts, and it is kept to the document (in AppKit a document smaller than
   what shows can be put into the middle this way). */
- (NSRect)constrainBoundsRect:(NSRect)proposedBounds;
@end

@interface NSScrollView : NSView
@property (nullable, nonatomic, strong) __kindof NSView *documentView;
@property (nonatomic, strong) NSClipView *contentView;
@property (nonatomic, readonly) NSSize contentSize;
@property (nonatomic, assign) BOOL hasVerticalScroller;
@property (nonatomic, assign) BOOL hasHorizontalScroller;
@property (nonatomic, assign) BOOL autohidesScrollers;
@property (nonatomic, assign) NSUInteger borderType;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, readonly) NSRect documentVisibleRect;
- (void)reflectScrolledClipView:(NSClipView *)cView;
/* Makes the room for the header of a table as high as the header is now. (The scroll view does not call it when it lays
   out its parts: the toolkit does that.) */
- (void)tile;
@end

/* The user scrolls (wheel, scroll bar, keys): the first change posts WillStartLiveScroll, every change DidLiveScroll,
   and a pause in the scrolling DidEndLiveScroll; the object is the scroll view. Scrolling by the program
   (-[NSView scrollPoint:], -[NSClipView scrollToPoint:]) posts none of them, as on AppKit. */
extern NSString *const NSScrollViewWillStartLiveScrollNotification NS_SWIFT_NAME(NSScrollView.willStartLiveScrollNotification);
extern NSString *const NSScrollViewDidLiveScrollNotification NS_SWIFT_NAME(NSScrollView.didLiveScrollNotification);
extern NSString *const NSScrollViewDidEndLiveScrollNotification NS_SWIFT_NAME(NSScrollView.didEndLiveScrollNotification);

@interface NSSplitView : NSView
@property (nonatomic, assign, getter=isVertical) BOOL vertical;
@property (nonatomic, weak) id delegate;
@property (nonatomic, assign) NSInteger dividerStyle;
@property (nonatomic, assign) BOOL arrangesAllSubviews;
@property (nullable, nonatomic, copy) NSString *autosaveName;
@property (nonatomic, readonly, copy) NSArray<NSView *> *arrangedSubviews;
@property (nonatomic, readonly) CGFloat dividerThickness;
- (BOOL)isSubviewCollapsed:(NSView *)subview;
- (CGFloat)minPossiblePositionOfDividerAtIndex:(NSInteger)dividerIndex;
- (CGFloat)maxPossiblePositionOfDividerAtIndex:(NSInteger)dividerIndex;
- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)dividerIndex;
- (void)addArrangedSubview:(NSView *)view;
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index;
- (void)removeArrangedSubview:(NSView *)view;
- (void)adjustSubviews;
- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)subviewIndex;
- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)subviewIndex;
@end

typedef NSString *NSToolbarItemIdentifier NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSToolbarItem.Identifier);
extern NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier NS_SWIFT_NAME(space);
extern NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier NS_SWIFT_NAME(flexibleSpace);
extern NSToolbarItemIdentifier const NSToolbarToggleSidebarItemIdentifier NS_SWIFT_NAME(toggleSidebar);

@class NSToolbar;

@interface NSToolbarItem : NSObject <NSCopying>
@property (readonly, copy) NSToolbarItemIdentifier itemIdentifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *paletteLabel;
@property (nullable, nonatomic, copy) NSString *toolTip;
@property (nullable, nonatomic, strong) NSImage *image;
@property (nullable, nonatomic, strong) NSView *view;
@property (nonatomic, weak) id target;
@property (nullable, nonatomic, assign) SEL action;
@property (nonatomic, assign) NSSize minSize;
@property (nonatomic, assign) NSSize maxSize;
@property (nonatomic, assign) NSInteger visibilityPriority;
@property (nonatomic, assign, getter=isBordered) BOOL bordered;
/* YES by default, as in AppKit; the button of the item follows it */
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign) BOOL autovalidates;
@property (nullable, readonly, weak) NSToolbar *toolbar;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier NS_DESIGNATED_INITIALIZER;
/* As in AppKit, for an item without a view of its own: enabled if its target (or, without one, whoever in the
   responder chain answers its action) says so in validateToolbarItem: (else validateUserInterfaceItem:), or else if
   there is one which does the action. The toolbar validates its items when it is shown, when a window becomes the
   key one and after each event (validateVisibleItems), the items which have autovalidates. */
- (void)validate;
@end

@protocol NSToolbarItemValidation <NSObject>
- (BOOL)validateToolbarItem:(NSToolbarItem *)item NS_SWIFT_NAME(validateToolbarItem(_:));
@end

@class NSToolbar;

@protocol NSToolbarDelegate <NSObject>
@optional
- (nullable NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag;
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar;
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar;
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar;
@end

@interface NSToolbar : NSObject
@property (readonly, copy) NSString *identifier;
@property (nonatomic, weak) id<NSToolbarDelegate> delegate;
@property (nonatomic, assign) BOOL allowsUserCustomization;
@property (nonatomic, assign) BOOL allowsDisplayModeCustomization;
@property (nonatomic, assign) BOOL autosavesConfiguration;
@property (nonatomic, assign) NSUInteger displayMode;
@property (nonatomic, assign) NSUInteger sizeMode;
@property (nonatomic, assign) BOOL showsBaselineSeparator;
@property (nullable, nonatomic, copy) NSToolbarItemIdentifier selectedItemIdentifier;
@property (nonatomic, assign, getter=isVisible) BOOL visible;
/* The items, the spaces included, as in AppKit: those the delegate names in toolbarDefaultItemIdentifiers: when the
   toolbar is first shown or asked, each made once by the delegate, and changed with -insertItemWithItemIdentifier:
   atIndex: and -removeItemAtIndex:. All of them are shown (ApeKitten has no overflow menu). */
@property (readonly, copy) NSArray<NSToolbarItem *> *items;
@property (nullable, readonly, copy) NSArray<NSToolbarItem *> *visibleItems;
- (instancetype)initWithIdentifier:(NSString *)identifier NS_DESIGNATED_INITIALIZER;
- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier atIndex:(NSInteger)index;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)validateVisibleItems;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCONTAINERS_H */
