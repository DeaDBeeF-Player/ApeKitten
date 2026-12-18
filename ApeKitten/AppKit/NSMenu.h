/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSMENU_H
#define APEKITTEN_APPKIT_NSMENU_H

#import <Foundation/Foundation.h>
#import <AppKit/NSButton.h>

@class NSMenu;
@class NSEvent;
@class NSView;

@protocol NSMenuDelegate <NSObject>
@optional
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (void)menuWillOpen:(NSMenu *)menu;
- (void)menuDidClose:(NSMenu *)menu;
@end

@interface NSMenuItem : NSObject

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic, assign) NSUInteger keyEquivalentModifierMask;
@property (nonatomic, assign) NSInteger tag;
@property (nonatomic, assign) NSControlStateValue state;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, strong) NSMenu *submenu;
@property (nonatomic, weak) NSMenu *menu;
@property (nonatomic, strong) id representedObject;
@property (readonly, getter=isSeparatorItem) BOOL separatorItem;

+ (NSMenuItem *)separatorItem;
- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;

@end

@interface NSMenu : NSObject

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, weak) id<NSMenuDelegate> delegate;
@property (nonatomic, assign) BOOL autoenablesItems;
@property (nonatomic, strong) NSFont *font;
@property (readonly, copy) NSArray<NSMenuItem *> *itemArray;

- (instancetype)initWithTitle:(NSString *)title;
- (void)addItem:(NSMenuItem *)newItem;
- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
- (NSMenuItem *)insertItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode atIndex:(NSInteger)index;
- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index;
- (void)removeItem:(NSMenuItem *)item;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)removeAllItems;
- (NSInteger)numberOfItems;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;
- (NSMenuItem *)itemWithTag:(NSInteger)tag;
- (NSMenuItem *)itemWithTitle:(NSString *)title;
- (NSInteger)indexOfItem:(NSMenuItem *)item;

+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view;

@end

#endif /* APEKITTEN_APPKIT_NSMENU_H */
