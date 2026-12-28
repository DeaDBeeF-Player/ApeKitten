/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRMenuBarVisibility.h: +[NSMenu setMenuBarVisible:], and what brings a hidden menu bar back for a moment: Alt pressed and
 * released alone, or F10. The bar is then used as a visible one, and hides when the user has left it. The same for the bar
 * which ApeKitten draws and for that of the toolkit; while a bar is visible, all input goes to it as if this was not here.
 */
#ifndef APEKITTEN_CRMENUBARVISIBILITY_H
#define APEKITTEN_CRMENUBARVISIBILITY_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* +[NSMenu menuBarVisible] and its setter */
extern BOOL _CRMenuBarVisible(void);
extern void _CRMenuBarSetVisible(BOOL visible);

/* The menu bar is to be seen now: it is visible, or shown for a moment */
extern BOOL _CRMenuBarShows(void);

/* --- What the window gets: for a visible bar passed on to _CRModernMenuWindow... --- */

/* A key, or a modifier key alone; YES: it was used up */
extern BOOL _CRMenuBarKeyEvent(NSWindow *window, NSEvent *event);
extern void _CRMenuBarWindowPressed(NSWindow *window, unsigned button, NSPoint point);
/* Opens the menu with the search field, for which a hidden bar is shown */
extern BOOL _CRMenuBarOpenSearch(NSWindow *window);

/* Something else happens while Alt may be held: its release shows no hidden bar. For what the functions above don't see: the
   wheel, a key which something else has used, a window which is moved with Alt and the pointer by the window manager. */
extern void _CRMenuBarForgetAlt(void);
/* The window has lost the keys: the release of Alt will not be seen */
extern void _CRMenuBarLostKeys(void);

/* The user has left the menu bar: one which was shown for a moment is hidden soon. Called after each use of a bar, also by the
   backend for that of the toolkit. */
extern void _CRMenuBarWasLeft(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMENUBARVISIBILITY_H */
