/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSMENU_H
#define APEKITTEN_APPKIT_NSMENU_H

#import <Foundation/Foundation.h>
#import <AppKit/NSApplication.h>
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

typedef NS_ENUM(NSInteger, NSMenuItemImageVisibility) {
    NSMenuItemImageVisibilityAutomatic = 0,
    NSMenuItemImageVisibilityVisible = 1,
    NSMenuItemImageVisibilityHidden = 2 /* and no room is kept for it */
};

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
/* An alternate shares the row of the item before it when both have the same key equivalent, or none, and different
   modifier masks. It shows while the Shift and Option (Alt) keys of its mask are held; Command and Control in the masks
   don't count for that. On the first item of a menu, or with another key equivalent, it has no effect. NO at first.
   APEKITTEN STUB: only the menus of CRModernMenu.h show alternates; all others, and the search in the menus, leave them
   out. Their key equivalents work everywhere (docs/STUBS.md). */
@property (nonatomic, assign, getter=isAlternate) BOOL alternate;
/* The menus of CRModernMenu.h show it: a template in the colour of the text, any other in its own colours, also on a disabled
   row. Those of the system and of the toolkits show none. */
@property (nullable, nonatomic, strong) NSImage *image;
/* Automatic, the default, shows the image here, where a menu usually has icons. (macOS 27 hides nearly all of them then: a
   program which wants its images there too says Visible.) */
@property (nonatomic, assign) NSMenuItemImageVisibility preferredImageVisibility;
@property (nullable, nonatomic, strong) NSMenu *submenu;
@property (nonatomic, weak) NSMenu *menu;
@property (nullable, nonatomic, strong) id representedObject;
@property (readonly, getter=isSeparatorItem) BOOL separatorItem;

/* A view in the place of the row, as in AppKit. It draws all of it, and the row is as high as the view is. The menu is at
   least as wide as the view; with NSViewWidthSizable in its autoresizing mask the view gets the width of the menu, and the
   width it has when it is set here is its least one. The view gets the mouse, also a drag and a release whose press was
   elsewhere, and if it makes itself the first responder of its window (in -viewDidMoveToWindow) the keys, but not Escape.
   What it does not do with a key the menu does. A click does not close the menu: the view calls -cancelTracking of
   enclosingMenuItem.menu. It is in a window only while the menu is open. A copy of the item has no view.
   Up and Down stop at it only when it, or a view in it, accepts the first responder; macOS never stops there.
   APEKITTEN STUB: only the menus of CRModernMenu.h show it, those of the system and of the toolkits show the title of the
   item (docs/STUBS.md) */
@property (nullable, nonatomic, strong) NSView *view;
/* With the pointer or the keyboard on it, or with its submenu open: for the drawing of the view, which is drawn again when
   that changes. A disabled item never is.
   APEKITTEN STUB: always NO in the menus of the system and of the toolkits (docs/STUBS.md) */
@property (readonly, getter=isHighlighted) BOOL highlighted;

+ (NSMenuItem *)separatorItem;
- (instancetype)initWithTitle:(NSString *)string action:(SEL _Nullable)selector keyEquivalent:(NSString *)charCode NS_DESIGNATED_INITIALIZER;

@end

@interface NSView (NSViewEnclosingMenuItem)
/* The item whose view this is, or is in; nil for none */
@property (nullable, readonly, strong) NSMenuItem *enclosingMenuItem;
@end

@interface NSMenu : NSObject <NSCopying>

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, weak) id<NSMenuDelegate> delegate;
@property (nonatomic, assign) BOOL autoenablesItems;
/* APEKITTEN STUB: only its size counts, and only in the menus of CRModernMenu.h without a menu bar (docs/STUBS.md) */
@property (null_unspecified, nonatomic, strong) NSFont *font;
/* That of the application until it is set; a submenu does not take over the one of the menu it is in. That of the main menu
   is the direction of the menu bar.
   APEKITTEN STUB: only the menus of CRModernMenu.h follow it (docs/STUBS.md) */
@property (nonatomic) NSUserInterfaceLayoutDirection userInterfaceLayoutDirection;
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

/* NO: the menu bar takes no room, and the views of its window get that; the frame of the window stays as it is. The key
   equivalents of the main menu go on working. Pressing and releasing Alt alone, or F10, shows the bar until the user leaves
   it; this doesn't change the property. It may be set before there is a menu or a window. (AppKit hides the menu bar of the
   screen, and shows it at no key.) */
@property (class, nonatomic) BOOL menuBarVisible;

/* Closes the menu, which is open, with all others which are open with it. No item is performed. (The menus have no
   animation when they close: both do the same.)
   APEKITTEN STUB: only for the menus of CRModernMenu.h, does nothing with those of the system and of the toolkits
   (docs/STUBS.md) */
- (void)cancelTracking;
- (void)cancelTrackingWithoutAnimation;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSMENU_H */
