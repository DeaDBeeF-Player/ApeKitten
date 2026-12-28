/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_menu.h: what the shared menu code (NSMenu.m) asks of the toolkit. The menu model is the shared code's; a backend
 * builds native menus from it (_CRMenus.h) and reports a choice with _CRMenuItemPerform (_CREvents.h). The menu bar is
 * part of the chrome of a window (_crb_window.h).
 */
#ifndef APEKITTEN_CRB_MENU_H
#define APEKITTEN_CRB_MENU_H

#import <Foundation/Foundation.h>

@class NSMenu, NSView;

NS_ASSUME_NONNULL_BEGIN

/* Shows a context menu of view and returns when it is closed, after the action of the chosen item has been sent. The menu
   is taken down before _CRMenuItemPerform, which tells the delegate of the menu that it closed. at: where
   it opens, in the coordinates of the view; NULL: no position (it opens at the view). beside: it was asked for by keyboard,
   and opens below this rect of the view, or above it without room there; at is NULL then. The arrow keys work at once, as
   the users of the system expect it. */
extern void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *_Nullable at, const NSRect *_Nullable beside);
/* The name of the program, for the title of the application menu when nothing else names it; nil if not known */
extern NSString *_Nullable _crb_menu_program_name(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_MENU_H */
