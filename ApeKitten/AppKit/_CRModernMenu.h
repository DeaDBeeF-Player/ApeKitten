/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenu.h: what the menu code asks about the modern menus (CRModernMenu.h has the functions of the program). No
 * toolkit header and no toolkit type here.
 */
#ifndef APEKITTEN_CRMODERNMENU_INTERNAL_H
#define APEKITTEN_CRMODERNMENU_INTERNAL_H

#import <AppKit/CRModernMenu.h>

NS_ASSUME_NONNULL_BEGIN

/* Does this program show the modern menus? The one question for the menu code, to be asked when it builds or opens a
   menu: YES when they are asked for and the backend can show them. The first call decides, all later ones answer the
   same. (CRModernMenusInUse is the question of the program, which decides nothing.) */
extern BOOL _CRModernMenusInUse(void);

/* For tests: forgets the decision and what the functions of the program have set. available: whether the backend can
   show modern menus, 0 or 1; -1 asks the backend, as in a program. */
extern void _CRModernMenuResetForTests(int available);
/* For tests: what holds as long as the program sets nothing, YES in a program. The test programs begin with NO, since most
   of their suites are about the menus of the system or the toolkit. */
extern void _CRModernMenuSetDefaultForTests(BOOL enabled);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENU_INTERNAL_H */
