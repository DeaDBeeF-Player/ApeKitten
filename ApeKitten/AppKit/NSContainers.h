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
- (void)scrollToPoint:(NSPoint)newOrigin;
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
@end

/* The user scrolls (wheel, scroll bar, keys): the first change posts WillStartLiveScroll, every change DidLiveScroll,
   and a pause in the scrolling DidEndLiveScroll; the object is the scroll view. Scrolling by the program
   (-[NSView scrollPoint:], -[NSClipView scrollToPoint:]) posts none of them, as on AppKit. */
extern NSString *const NSScrollViewWillStartLiveScrollNotification;
extern NSString *const NSScrollViewDidLiveScrollNotification;
extern NSString *const NSScrollViewDidEndLiveScrollNotification;

@interface NSSplitView : NSView
@property (nonatomic, assign, getter=isVertical) BOOL vertical;
@property (nonatomic, weak) id delegate;
@property (nonatomic, assign) NSInteger dividerStyle;
@property (nonatomic, assign) BOOL arrangesAllSubviews;
@property (nullable, nonatomic, copy) NSString *autosaveName;
@property (nonatomic, readonly, copy) NSArray<NSView *> *arrangedSubviews;
@property (nonatomic, readonly) CGFloat dividerThickness;
- (BOOL)isSubviewCollapsed:(NSView *)subview;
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

@interface NSToolbarItem : NSObject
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
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier NS_DESIGNATED_INITIALIZER;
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
- (instancetype)initWithIdentifier:(NSString *)identifier NS_DESIGNATED_INITIALIZER;
- (void)removeItemAtIndex:(NSInteger)index;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCONTAINERS_H */
