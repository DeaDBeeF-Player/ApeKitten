/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _crb_theme.h: the colours and the font of the desktop's theme, from which the shared code makes the semantic
   NSColors and the system font */
#ifndef APEKITTEN_CRB_THEME_H
#define APEKITTEN_CRB_THEME_H

#import <Foundation/Foundation.h>

typedef struct {
    CGFloat r, g, b;
} CRThemeRGB;

/* What a theme with a high contrast has for the menus which ApeKitten draws itself. Each text can be read on the background
   named with it. */
typedef struct {
    CRThemeRGB background;                /* of a menu and of the bar */
    CRThemeRGB text;                      /* titles, on it */
    CRThemeRGB detail;                    /* shortcuts, paths and the focus frame, on it */
    CRThemeRGB disabled;                  /* on it, and in an empty field */
    CRThemeRGB border;                    /* of a menu, and the separators */
    CRThemeRGB highlight, highlightText;  /* the chosen row */
    CRThemeRGB fieldBackground, fieldText;
} CRThemeContrast;

typedef struct {
    CRThemeRGB windowBackground, windowForeground;
    CRThemeRGB viewBackground, viewForeground; /* lists, tables, text */
    CRThemeRGB accentBackground, accentForeground; /* selections */
    BOOL dark;
    BOOL hasContrast;         /* the theme is one with a high contrast... */
    CRThemeContrast contrast; /* ...and only then this is set */
} CRTheme;

/* The theme now: it is loaded when needed, defaults while the toolkit is not up yet. Never NULL. */
extern const CRTheme *_Nonnull _crb_theme(void);

extern NSString *_Nonnull _crb_system_font_family(void);

/* NSApp.appearance: -1 the desktop's, 0 light, 1 dark */
extern void _crb_set_appearance(int dark);

/* Implemented by the shared code (NSColor.m), for the backend to call after the theme changed: the semantic colours,
   which are long-lived objects, take the new values */
extern void _CRColorsRefresh(void);

/* It is one of those: a backend which has made a number of the colour has to do that again after a change of the theme */
@class NSColor;
extern BOOL _CRColorIsDynamic(NSColor *_Nullable color);

#endif /* APEKITTEN_CRB_THEME_H */
