/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRModernMenu.h: menus which ApeKitten draws itself, in the style of current Windows programs, in the place of the
 * menus of the system or the toolkit. The program keeps using NSMenu and the classes around it.
 *
 * This is not a part of AppKit, so AppKit.h does not include it. A program which is also built for macOS can write:
 *
 *   #if __has_include(<AppKit/CRModernMenu.h>)
 *   #import <AppKit/CRModernMenu.h>
 *   #endif
 *
 * Programs have them by default, where ApeKitten can show them (GTK 3 and Windows).
 *
 * Two environment variables of the user win over the functions; any other value than 1 and 0 counts as not set:
 *   APEKITTEN_SYSTEM_MENU               1: the menus of the system or the toolkit, 0: the modern ones
 *   APEKITTEN_MODERN_MENU_TRANSPARENCY  1: with transparency, 0: without
 *
 * The menus slide open, and those with transparency fade away, unless the user has switched off animations in the system
 * (Windows: the animation effects; GTK: gtk-enable-animations).
 *
 * Call the functions on the main thread.
 */
#ifndef APEKITTEN_APPKIT_CRMODERNMENU_H
#define APEKITTEN_APPKIT_CRMODERNMENU_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* Switches the modern menus off or on. On by default. Call it at the start of the program, before it sets a menu: the first
   menu which is built decides for the whole run, and a later call changes nothing. */
extern void CRSetModernMenusEnabled(BOOL enabled);

/* Are the modern menus wanted? Before the first menu is built: what would hold if it were built now, that is the
   environment variable, else the last call of the function, else YES. Asking does not decide anything. Afterwards: what
   was decided then. It says what is wanted: where ApeKitten cannot show modern menus, the menus stay those of the system
   although this is YES. */
extern BOOL CRModernMenusEnabled(void);

/* Does the program really show the modern menus: are they wanted, and can ApeKitten show them here? Asking does not
   decide anything either: before the first menu is built this is what would hold if it were built now, and a call of
   CRSetModernMenusEnabled can still change it; afterwards it is final. Ask once the application object exists, since
   the answer can depend on the display. */
extern BOOL CRModernMenusInUse(void);

/* The two styles of the modern menus: with transparency (round corners and a shadow, YES, the default), or opaque
   (square corners, no shadow, NO). This may change at any time, and holds for the next menu which opens. */
extern void CRSetModernMenuTransparencyEnabled(BOOL enabled);

/* Is transparency wanted: the environment variable, else the last call of the function, else YES. It does not say
   whether the system can do it: where it has no transparent windows, the menus are opaque although this is YES. So they
   are while the user has a theme with a high contrast, whose colours they take then. */
extern BOOL CRModernMenuTransparencyEnabled(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_CRMODERNMENU_H */
