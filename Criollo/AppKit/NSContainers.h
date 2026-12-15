#ifndef CRIOLLO_APPKIT_NSCONTAINERS_H
#define CRIOLLO_APPKIT_NSCONTAINERS_H

#import <AppKit/NSView.h>
#import <AppKit/NSImage.h>

@interface NSClipView : NSView
@property (nonatomic, strong) NSView *documentView;
@end

@interface NSScrollView : NSView
@property (nonatomic, strong) NSView *documentView;
@property (nonatomic, readonly, strong) NSClipView *contentView;
@property (nonatomic, assign) BOOL hasVerticalScroller;
@property (nonatomic, assign) BOOL hasHorizontalScroller;
@end

@interface NSSplitView : NSView
@property (nonatomic, assign, getter=isVertical) BOOL vertical;
- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)dividerIndex;
@end

typedef NSString *NSToolbarItemIdentifier;
extern NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier;
extern NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier;

@interface NSToolbarItem : NSObject
@property (readonly, copy) NSToolbarItemIdentifier itemIdentifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, strong) NSView *view;
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier;
@end

@class NSToolbar;

@protocol NSToolbarDelegate <NSObject>
@optional
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag;
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar;
@end

@interface NSToolbar : NSObject
@property (readonly, copy) NSString *identifier;
@property (nonatomic, weak) id<NSToolbarDelegate> delegate;
- (instancetype)initWithIdentifier:(NSString *)identifier;
@end

#endif /* CRIOLLO_APPKIT_NSCONTAINERS_H */
