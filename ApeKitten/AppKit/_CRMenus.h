/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRMenus.h: what the shared menu code (NSMenu.m) offers to the backend, which builds the native menus from the model.
 * No toolkit header and no toolkit type here: what the code needs from the toolkit is in backend/_crb_menu.h. The
 * validation, action and key equivalent of a single item are in _CREvents.h.
 */
#ifndef APEKITTEN_CRMENUS_H
#define APEKITTEN_CRMENUS_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* The items a menu shows, for a backend which builds it: asks the delegate to update the menu, then calls the block for
   every item which is neither hidden nor unavailable, in order. The separators are not passed on: startsGroup is YES for
   the first item after one, when items came before it. An alternate is left out when it shares the row of the item before
   it (_CRMenuAlternates.h). Submenus are not walked, the backend calls this for them. */
extern void _CRMenuEnumerate(NSMenu *menu, void (^block)(NSMenuItem *item, BOOL startsGroup));
/* The same without asking the delegate, for a backend which brings a menu up to date (_CRMenuRefreshBegin has asked) */
extern void _CRMenuEnumerateUpdated(NSMenu *menu, void (^block)(NSMenuItem *item, BOOL startsGroup));
/* The label of an item of menu which opens a submenu */
extern NSString *_CRMenuSubmenuTitle(NSMenu *menu, NSMenuItem *item);

@interface NSMenuItem (CRView)
/* What the menu has to be as wide as for the item's view */
- (CGFloat)_leastViewWidth;
@end

/* Around bringing a menu which is already built up to date: asks the delegates of the menu and of its submenus (menu may
   be nil) and, until _CRMenuRefreshEnd, a change of an item does not rebuild the menu bars */
extern void _CRMenuRefreshBegin(NSMenu *_Nullable menu);
extern void _CRMenuRefreshEnd(void);

/* A menu opens (after the delegate updated it) or closes, as the user sees it: its delegate hears menuWillOpen: or
   menuDidClose:. The shared code tells of a context menu itself; a backend tells of the menus of the bar and of
   submenus, where the toolkit says when they open. */
extern void _CRMenuWillOpen(NSMenu *menu);
extern void _CRMenuDidClose(NSMenu *menu);
/* The submenus which are open in a menu were `open` and are `chain` now, each one in the menu before it: the delegates of
   those which closed hear menuDidClose:, the inner ones first, then those which opened menuWillOpen: */
extern void _CRSubmenusChanged(NSArray<NSMenu *> *_Nullable open, NSArray<NSMenu *> *chain);
/* The context menu which is open is gone: its delegate hears menuDidClose:, once. Called by _CRMenuItemPerform, as in
   AppKit before the action of the chosen item, and when _crb_menu_popup returns. */
extern void _CRContextMenuDidClose(void);
/* Calls show, which opens the menu and returns when it is closed and the chosen action was sent, and tells the delegate of
   the menu what happens around it: for a context menu which a backend opens by itself (of a status item) */
extern void _CRContextMenuRun(NSMenu *menu, void (^show)(void));
/* Opens a context menu which was asked for by keyboard: below the rect (the view's coordinates), or above it without room
   there, and the arrow keys start at the first item. Returns when it is closed, as +popUpContextMenu:withEvent:forView:. */
extern void _CRContextMenuOpenBeside(NSMenu *menu, NSView *view, NSRect rect);
/* For a backend which does not tell of each submenu of a context menu by itself: exactly these submenus of the open
   context menu are open now, each one in the menu before it. The delegates of those which were not hear menuWillOpen:,
   of those which are not any more menuDidClose:, the inner ones first. _CRContextMenuDidClose closes them all. */
extern void _CRContextSubmenusAreOpen(NSArray<NSMenu *> *chain);
/* This submenu closed, with those in it; nothing if it is not open */
extern void _CRContextSubmenuClosed(NSMenu *submenu);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMENUS_H */
