/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuContrast.h: whether the menus which ApeKitten draws itself take the colours of a theme with a high contrast, and
 * which of these goes where. The backend knows the theme (CRTheme.contrast). Main thread only.
 */
#ifndef APEKITTEN_CRMODERNMENUCONTRAST_H
#define APEKITTEN_CRMODERNMENUCONTRAST_H

#import "_CRModernMenuLayout.h"
#import "_CRModernMenuMetrics.h"
#import "backend/_crb_theme.h"

NS_ASSUME_NONNULL_BEGIN

/* The user has such a theme now: menus which open have _CRModernMenuStyleContrast, and everything has its colours */
extern BOOL _CRModernMenuHasContrast(void);

/* How wide the border is of a menu which opens now */
extern CGFloat _CRModernMenuBorderNow(void);

/* For the tests: these colours in the place of the theme's, as if the theme had changed; NULL: the theme's again */
extern void _CRModernMenuForceContrast(const CRThemeContrast *_Nullable colours);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENUCONTRAST_H */
