/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSSTATUSBAR_H
#define APEKITTEN_APPKIT_NSSTATUSBAR_H

#import <AppKit/NSButton.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSMenu.h>

NS_ASSUME_NONNULL_BEGIN

@class NSStatusItem;

/* (every item is one icon wide here) */
static const CGFloat NSVariableStatusItemLength NS_SWIFT_NAME(NSStatusItem.variableLength) = -1.0;
static const CGFloat NSSquareStatusItemLength NS_SWIFT_NAME(NSStatusItem.squareLength) = -2.0;

/* The icons in the notification area of the taskbar (the "system tray") on Windows. APEKITTEN STUB: on Linux items can be
   made, but none is ever shown. */
@interface NSStatusBar : NSObject

@property (class, readonly, strong) NSStatusBar *systemStatusBar;
@property (readonly, getter=isVertical) BOOL vertical;
@property (readonly) CGFloat thickness;

/* As in AppKit the bar does not keep the item: it goes away with its last reference */
- (NSStatusItem *)statusItemWithLength:(CGFloat)length NS_SWIFT_NAME(statusItem(withLength:));
- (void)removeStatusItem:(NSStatusItem *)item NS_SWIFT_NAME(removeStatusItem(_:));

@end

/* What an item shows and does. Of a button's looks the item takes the image (without one: the icon of the program) and the
   tool tip (without one: the title). */
@interface NSStatusBarButton : NSButton

/* Which mouse events send the action, by default NSEventMaskLeftMouseUp. Those of the releases of the left and of the
   middle button (NSEventMaskOtherMouseUp) can be asked for; NSApp.currentEvent tells them apart in the action. Returns
   the mask before. (In AppKit a method of every control.) */
- (NSInteger)sendActionOn:(NSEventMask)mask NS_SWIFT_NAME(sendAction(on:));

@end

@interface NSStatusItem : NSObject

@property (nullable, readonly, weak) NSStatusBar *statusBar;
@property (nonatomic, assign) CGFloat length;
@property (nullable, nonatomic, readonly, strong) NSStatusBarButton *button;
/* On macOS a click on an item with a menu opens the menu, and the button's action is not sent. On Windows, as is customary
   there, the secondary click opens the menu, and a click sends the action of the button; without an action it opens the
   menu too. */
@property (nullable, nonatomic, strong) NSMenu *menu;
/* YES at first. What it answers is whether the item is really there: NO while the taskbar does not take it, and always NO
   on Linux. An item which is wanted comes back by itself with the taskbar. */
@property (nonatomic, assign, getter=isVisible) BOOL visible;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSSTATUSBAR_H */
