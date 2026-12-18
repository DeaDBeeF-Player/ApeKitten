/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCONTAINERS_H
#define APEKITTEN_APPKIT_NSCONTAINERS_H

#import <AppKit/NSView.h>
#import <AppKit/NSImage.h>

@interface NSClipView : NSView
@property (nonatomic, strong) NSView *documentView;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign) BOOL copiesOnScroll;
@property (nonatomic, readonly) NSRect documentVisibleRect;
- (void)scrollToPoint:(NSPoint)newOrigin;
@end

@interface NSScrollView : NSView
@property (nonatomic, strong) NSView *documentView;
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

@interface NSSplitView : NSView
@property (nonatomic, assign, getter=isVertical) BOOL vertical;
@property (nonatomic, weak) id delegate;
@property (nonatomic, assign) NSInteger dividerStyle;
@property (nonatomic, assign) BOOL arrangesAllSubviews;
@property (nonatomic, copy) NSString *autosaveName;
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

typedef NSString *NSToolbarItemIdentifier;
extern NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier;
extern NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier;
extern NSToolbarItemIdentifier const NSToolbarToggleSidebarItemIdentifier;

@interface NSToolbarItem : NSObject
@property (readonly, copy) NSToolbarItemIdentifier itemIdentifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *paletteLabel;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, strong) NSView *view;
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
@property (nonatomic, assign) NSSize minSize;
@property (nonatomic, assign) NSSize maxSize;
@property (nonatomic, assign) NSInteger visibilityPriority;
@property (nonatomic, assign, getter=isBordered) BOOL bordered;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier;
@end

@class NSToolbar;

@protocol NSToolbarDelegate <NSObject>
@optional
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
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
@property (nonatomic, copy) NSToolbarItemIdentifier selectedItemIdentifier;
@property (nonatomic, assign, getter=isVisible) BOOL visible;
- (instancetype)initWithIdentifier:(NSString *)identifier;
- (void)removeItemAtIndex:(NSInteger)index;
@end

#endif /* APEKITTEN_APPKIT_NSCONTAINERS_H */
