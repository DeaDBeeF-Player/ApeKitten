/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSMENU_H
#define APEKITTEN_APPKIT_NSMENU_H

#import <Foundation/Foundation.h>
#import <AppKit/NSButton.h>

NS_ASSUME_NONNULL_BEGIN

@class NSMenu;
@class NSEvent;
@class NSView;

@protocol NSMenuDelegate <NSObject>
@optional
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (void)menuWillOpen:(NSMenu *)menu;
- (void)menuDidClose:(NSMenu *)menu;
@end

@interface NSMenuItem : NSObject <NSCopying>

@property (nonatomic, copy) NSString *title;
@property (nullable, nonatomic, copy) NSString *toolTip;
@property (nonatomic, weak) id target;
@property (nullable, nonatomic, assign) SEL action;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic, assign) NSUInteger keyEquivalentModifierMask;
@property (nonatomic, assign) NSInteger tag;
@property (nonatomic, assign) NSControlStateValue state;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
@property (nullable, nonatomic, strong) NSImage *image;
@property (nullable, nonatomic, strong) NSMenu *submenu;
@property (nonatomic, weak) NSMenu *menu;
@property (nullable, nonatomic, strong) id representedObject;
@property (readonly, getter=isSeparatorItem) BOOL separatorItem;

+ (NSMenuItem *)separatorItem;
- (instancetype)initWithTitle:(NSString *)string action:(SEL _Nullable)selector keyEquivalent:(NSString *)charCode NS_DESIGNATED_INITIALIZER;

@end

@interface NSMenu : NSObject <NSCopying>

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, weak) id<NSMenuDelegate> delegate;
@property (nonatomic, assign) BOOL autoenablesItems;
/* APEKITTEN STUB: only its size counts, and only in the menus of CRModernMenu.h without a menu bar (docs/STUBS.md) */
@property (null_unspecified, nonatomic, strong) NSFont *font;
@property (readonly, copy) NSArray<NSMenuItem *> *itemArray NS_SWIFT_NAME(items);

- (instancetype)initWithTitle:(NSString *)title NS_DESIGNATED_INITIALIZER;
- (void)addItem:(NSMenuItem *)newItem NS_SWIFT_NAME(addItem(_:));
- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL _Nullable)selector keyEquivalent:(NSString *)charCode;
- (NSMenuItem *)insertItemWithTitle:(NSString *)string action:(SEL _Nullable)selector keyEquivalent:(NSString *)charCode atIndex:(NSInteger)index;
- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index NS_SWIFT_NAME(insertItem(_:at:));
- (void)removeItem:(NSMenuItem *)item NS_SWIFT_NAME(removeItem(_:));
- (void)removeItemAtIndex:(NSInteger)index;
- (void)removeAllItems;
@property (readonly) NSInteger numberOfItems;
- (nullable NSMenuItem *)itemAtIndex:(NSInteger)index;
- (nullable NSMenuItem *)itemWithTag:(NSInteger)tag;
- (nullable NSMenuItem *)itemWithTitle:(NSString *)title;
- (NSInteger)indexOfItem:(NSMenuItem *)item;
/* The index of the first item with the title (compared as strings, case sensitive), or -1 */
- (NSInteger)indexOfItemWithTitle:(NSString *)title;
/* The first item with the tag, or -1 */
- (NSInteger)indexOfItemWithTag:(NSInteger)tag;
/* The first item whose representedObject isEqual: the object, or -1. For nil: the first item without one which is
   neither a separator nor has a submenu (as AppKit does) */
- (NSInteger)indexOfItemWithRepresentedObject:(nullable id)object;
/* The first item with this very submenu (nil: the first item without a submenu), or -1 */
- (NSInteger)indexOfItemWithSubmenu:(nullable NSMenu *)submenu;
/* The first item with this very target (nil: none) and this action (NULL: any), or -1. An item with a submenu which
   has neither a target nor an action is never found (as AppKit) */
- (NSInteger)indexOfItemWithTarget:(nullable id)target andAction:(nullable SEL)actionSelector;

+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSMENU_H */
