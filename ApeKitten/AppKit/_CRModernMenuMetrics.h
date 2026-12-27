/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuMetrics.h: every size, colour and time of the menus which ApeKitten draws itself (_CRModernMenuLayout.m,
 * _CRModernMenuView.m). No other file has a number of its own, so the style is changed here.
 *
 * Sizes are points. Where a value comes from:
 *   WinUI     the source of WinUI (github.com/microsoft/microsoft-ui-xaml, commit 340ddcd, MIT license)
 *   measured  the menus of Notepad 11.2609 on Windows 11 at 100 %, where a pixel is a point
 *   own       ours, neither has it
 *
 * The menus are those of WinUI, but smaller, between them and the menus of Win32 (a text of 12, rows of about 22): the text
 * is as large as that of the controls. The chosen row has the colours of a selected row of a table.
 */
#ifndef APEKITTEN_CRMODERNMENUMETRICS_H
#define APEKITTEN_CRMODERNMENUMETRICS_H

#import <Foundation/Foundation.h>
#include <stdint.h>

/* --- The menu bar --- */

#define CR_MM_BAR_HEIGHT 28.0         /* own (measured: 32, WinUI: 40) */
#define CR_MM_BAR_MARGIN 4.0          /* measured, WinUI: free before the first item and after the last */
#define CR_MM_BAR_ITEM_GAP 0.0        /* own: free between two items, as on macOS (WinUI: 8) */
#define CR_MM_BAR_ITEM_PADDING 10.0   /* WinUI, measured: left and right of the title */
#define CR_MM_BAR_ITEM_RADIUS 4.0     /* WinUI: of the highlight, which fills the whole item */
#define CR_MM_BAR_FOCUS_OUTSET 0.0    /* own: the focus frame is that much wider than the item on each side (WinUI: 1) */
#define CR_MM_BAR_DOT_SIZE 2.0        /* own: the three dots of the item for what doesn't fit */
#define CR_MM_BAR_DOT_DISTANCE 5.0    /* own: from dot to dot */

/* --- The menu --- */

#define CR_MM_MENU_RADIUS 8.0         /* WinUI */
#define CR_MM_MENU_BORDER 1.0         /* WinUI */
#define CR_MM_MENU_BORDER_CONTRAST 2.0 /* WinUI: in a theme with a high contrast; own: also the frame of a disabled row */
#define CR_MM_MENU_PADDING 2.0        /* WinUI: above the first row and below the last */
#define CR_MM_MENU_MIN_HEIGHT 32.0    /* WinUI */
#define CR_MM_MENU_MIN_WIDTH 215.0    /* own, with the border (measured: 231, WinUI: 96) */
#define CR_MM_SUBMENU_OVERLAP 4.0     /* WinUI, measured: a submenu lies that far over the menu it belongs to */

/* --- Rows --- */

#define CR_MM_ROW_HEIGHT 26.0         /* own: 22 of highlight and the margin (measured: 32) */
/* own: a command in a menu where any command has a shortcut, also if it has none itself; a row with a submenu has
   CR_MM_ROW_HEIGHT there too (measured: 33, the text of the shortcut makes it higher) */
#define CR_MM_ROW_HEIGHT_SHORTCUTS 26.0
#define CR_MM_SEPARATOR_HEIGHT 1.0    /* WinUI: the line, from border to border */
#define CR_MM_SEPARATOR_MARGIN 1.0    /* WinUI: above and below it */
#define CR_MM_HIGHLIGHT_MARGIN_X 4.0  /* WinUI: free left and right of the highlight of a row */
#define CR_MM_HIGHLIGHT_MARGIN_Y 2.0  /* WinUI: above and below */
#define CR_MM_HIGHLIGHT_RADIUS 4.0    /* WinUI */
#define CR_MM_ROW_PADDING_X 10.0      /* own: in the highlight, left and right (WinUI: 11) */
#define CR_MM_ROW_PADDING_TOP 4.0     /* WinUI: in the highlight, for mouse and keyboard */
#define CR_MM_ROW_PADDING_BOTTOM 5.0  /* WinUI */
#define CR_MM_CHECK_SIZE 12.0         /* WinUI: the square of the check mark */
#define CR_MM_CHECK_COLUMN 28.0       /* WinUI: the check mark and 16 free */
#define CR_MM_ICON_SIZE 16.0          /* WinUI */
#define CR_MM_ICON_COLUMN 28.0        /* WinUI: the icon and 12 free */
#define CR_MM_ARROW_SIZE 12.0         /* WinUI: the square of the arrow of a submenu */
#define CR_MM_ARROW_GAP 24.0          /* WinUI: at least that much between the title and the arrow */
#define CR_MM_ARROW_DOWN 0.5          /* WinUI (a margin of -1 below it): lower than the middle of the text */
#define CR_MM_SHORTCUT_GAP 24.0       /* WinUI: at least that much between the title and the column of the shortcuts */
#define CR_MM_SHORTCUT_DOWN 4.0       /* WinUI: free above the text of a shortcut */
/* WinUI, measured: 1 aligns the shortcuts at the right edge of their column, 0 at the left one. The source says right
   (TextAlignment), and most pictures have it; the older version in the pictures falls back to left in some menus. */
#define CR_MM_SHORTCUT_ALIGN_RIGHT 1
#define CR_MM_PATH_GAP 12.0           /* own: between the title of a search result and its path */

/* --- The search field, a row of its menu --- */

#define CR_MM_SEARCH_WIDTH 400.0      /* own: the menu is at least that wide (macOS: 360, but it shows no shortcuts) */
#define CR_MM_SEARCH_ROW_HEIGHT 40.0  /* own: the field and 4 above and below */
#define CR_MM_SEARCH_FIELD_HEIGHT 32.0 /* WinUI: a text field */
#define CR_MM_SEARCH_FIELD_RADIUS 4.0 /* WinUI */
#define CR_MM_SEARCH_TEXT_HEIGHT 22.0 /* own: the view in which the text is typed */
#define CR_MM_SEARCH_ACCENT 2.0       /* WinUI: the line at the lower edge of a field with the focus */
#define CR_MM_SEARCH_ICON 16.0        /* own: the square of the magnifier, whose left edge is that of the titles */
#define CR_MM_SEARCH_ICON_GAP 8.0     /* own: between it and the text */
#define CR_MM_SEARCH_LENS { 1.5, 1.5, 9.5, 9.5 } /* own: the circle in that square (x, y, width, height)... */
#define CR_MM_SEARCH_HANDLE { { 9.7, 9.7 }, { 14.0, 14.0 } } /* ...and the line from it */
#define CR_MM_SEARCH_CLEAR_WIDTH 30.0 /* WinUI: the button at the right end */
#define CR_MM_SEARCH_CLEAR_MARGIN 4.0 /* WinUI: free around what is drawn when it is pressed */
#define CR_MM_SEARCH_CROSS 8.0        /* own: the square of its cross */

/* --- The menus which show where a search result is (_CRModernMenuResult.h), all own --- */

#define CR_MM_RESULT_INDENT 24.0      /* a submenu which lies over its menu begins that far to the right of it */
/* What points at the row: two arrowheads behind each other, each of them two lines with round ends and a border */
#define CR_MM_MARKER_ARM_X 9.0        /* from the point of an arrowhead to the end of a line, in the middle of the line */
#define CR_MM_MARKER_ARM_Y 10.0
#define CR_MM_MARKER_LINE 8.0         /* the thickness of a line, with the border at both sides */
#define CR_MM_MARKER_STEP 13.0        /* from the first arrowhead to the second */
#define CR_MM_MARKER_BORDER 1.5
#define CR_MM_MARKER_BORDER_CONTRAST 1.25 /* the border and what is around it, so that enough is left of the line */
#define CR_MM_MARKER_SECOND 0.45      /* so much white is in the colour of the second one */
#define CR_MM_MARKER_WIDTH (CR_MM_MARKER_LINE + CR_MM_MARKER_ARM_X + CR_MM_MARKER_STEP)
#define CR_MM_MARKER_HEIGHT (CR_MM_MARKER_LINE + 2 * CR_MM_MARKER_ARM_Y)
#define CR_MM_MARKER_OVERLAP 8.0      /* its tip lies that far over the menu */

/* --- Text --- */

#define CR_MM_TITLE_FONT_SIZE 13.0    /* own: rows and bar, the size of +menuFontOfSize:0 (WinUI: 14) */
#define CR_MM_SHORTCUT_FONT_SIZE 11.0 /* own: shortcuts, and the path of a search result (WinUI: 12) */
/* measured: how far the baseline is below the middle of the line, as a part of the font size. It's that of Segoe UI ((ascent -
   descent) / 2); with the metrics of other fonts, their texts would not be in the middle of the highlight. */
#define CR_MM_BASELINE_DOWN 0.414
/* WinUI: the first of these which is installed, else the system font. ("Text" is the optical size for 14 points: programs
   which can't choose it by the size see it as a family.) */
#define CR_MM_FONT_FAMILIES @[ @"Segoe UI Variable Text", @"Segoe UI Variable" ]

/* --- A menu with a font of another size (-[_CRModernMenuLayout factor]) ---
   The sizes above of the texts, rows (their paddings and gaps, icon, check mark, arrow, columns), the least size of a menu and
   the labels of the access keys are for the default size of a menu font, and get larger or smaller with it. Border, corners,
   shadow, separators, the margin of the highlight, the focus frame and the scroll mark stay. */

#define CR_MM_FACTOR_MIN (9.0 / 13)   /* own: the font of a mini control, the smallest of AppKit's; the text stays readable */
#define CR_MM_ROW_HEIGHT_MIN 24.0     /* WCAG 2.2, 2.5.8: the least size of what is to be hit with a pointer */

/* --- Check mark, mixed mark and arrow: paths in the square of their size, y down (measured from the glyphs) --- */

#define CR_MM_GLYPH_LINE 1.0
#define CR_MM_CHECK_POINTS { { 1.6, 7.1 }, { 4.5, 9.9 }, { 10.4, 3.9 } }
#define CR_MM_MIXED_POINTS { { 2.0, 6.0 }, { 10.0, 6.0 } } /* own */
#define CR_MM_ARROW_POINTS { { 4.7, 1.6 }, { 8.9, 6.0 }, { 4.7, 10.4 } }

/* --- The focus frame, which appears when the keyboard is used --- */

#define CR_MM_FOCUS_OUTER 2.0         /* measured: the strong line; its outer edge is that of the row */
#define CR_MM_FOCUS_INNER 1.0         /* measured: the line of the other colour inside of it */
#define CR_MM_FOCUS_RADIUS 4.0        /* measured: of the outer edge */

/* --- Access keys --- */

#define CR_MM_KEY_HEIGHT 20.0         /* own: the label left of a row, in the middle of its height (measured: 24) */
#define CR_MM_KEY_PADDING 4.5         /* measured: left and right of the letter */
#define CR_MM_KEY_OVERLAP 4.0         /* measured: the label ends that far inside of the menu */
#define CR_MM_KEY_FONT_SIZE 11.0      /* own (measured: 12) */
/* own: in the plain style nothing is outside of the menu, so the label is narrow and lies between border and text */
#define CR_MM_KEY_PLAIN_WIDTH 14.0
#define CR_MM_KEY_UNDERLINE 1.0       /* own: the line below the letter in the title of a bar item... */
#define CR_MM_KEY_UNDERLINE_DOWN 1.0  /* own: ...and what is free between them */

/* --- A menu which is higher than the room (WinUI: a scroll view whose bar is a thin line until it's used) --- */

#define CR_MM_SCROLL_BAR_WIDTH 2.0    /* WinUI */
#define CR_MM_SCROLL_BAR_MARGIN 2.0   /* WinUI: at the right edge */
#define CR_MM_SCROLL_BAR_MIN 32.0     /* WinUI: the shortest */
#define CR_MM_SCROLL_STEP_MIN 48.0    /* WinUI: a notch of the wheel goes that far, or... */
#define CR_MM_SCROLL_STEP_PART 0.15   /* ...WinUI: this part of the visible height if that is more */

/* --- The shadow (WinUI, DropShadowRecipe.h): black, from a height z --- */

#define CR_MM_SHADOW_Z 32.0           /* a menu */
#define CR_MM_SHADOW_Z_LEVEL 8.0      /* more for each level of submenus */
#define CR_MM_SHADOW_E_TWO_LAYERS 16.0 /* above this e (half of z) there is the second layer */
#define CR_MM_SHADOW_E_MAX 64.0
#define CR_MM_SHADOW_DOWN 0.5         /* of e: how far the first layer lies lower; its blur reaches out by e */
#define CR_MM_SHADOW_2_BLUR (1.0 / 3) /* of e: the second layer */
#define CR_MM_SHADOW_2_DOWN 2.0
/* The standard deviation of the blur is this part of how far it reaches (measured: about 0.35) */
#define CR_MM_SHADOW_SIGMA (1.0 / 3)

/* --- Animation (WinUI, MenuPopupThemeTransition), in milliseconds --- */

#define CR_MM_OPEN_MS 250.0           /* the curve is cubic-bezier(0, 0, 0, 1), see _CRModernMenuOpeningProgress */
#define CR_MM_CLOSE_MS 83.0           /* linear, only the opacity */
#define CR_MM_OPEN_MISSING 0.5        /* the part of the height which is missing at the start */
#define CR_MM_OPEN_MISSING_SUBMENU 0.67

/* --- The keyboard, in seconds --- */

#define CR_MM_TYPE_PAUSE 1.0          /* own: after this long, what is typed to choose a row begins anew */

/* --- Colours: 0xAARRGGBB, not premultiplied --- */

typedef struct {
    uint32_t text;
    uint32_t secondary;          /* shortcut, path */
    uint32_t symbol;             /* arrow, check mark */
    uint32_t disabled;           /* all of these in a disabled row */
    /* The chosen row of a menu, and one whose submenu is open: the background and everything on it. 0: the colours of a
       selected row of a table, the accent colour of the system and the text on it. */
    uint32_t rowHighlight, rowHighlightText;
    /* in the bar item with the pointer: the text; and what is weaker, on the button of the search field */
    uint32_t highlightText, highlightSecondary;
    /* 0, or: a disabled row which is chosen has a frame in this colour, not a highlight, on which its text can't be read */
    uint32_t disabledFrame;
    uint32_t highlight;          /* the bar item with the pointer, a disabled search result which is chosen */
    uint32_t pressed;            /* the same while the button is held */
    uint32_t openBarItem;        /* a bar item whose menu is open, without the pointer on it */
    uint32_t separator;
    uint32_t border;
    uint32_t plainBorder;        /* of the plain style */
    uint32_t menuBackground;
    uint32_t barBackground;
    uint32_t focusOuter, focusInner;
    uint32_t keyBackground, keyText; /* the label with an access key */
    uint32_t scrollBar;
    uint32_t fieldBackground, fieldBorder; /* the search field, which has the focus */
    uint32_t fieldLine;          /* its lower edge; 0: the accent colour of the system */
    uint32_t fieldText, fieldSymbol, fieldPlaceholder;
    /* The arrow at a search result. 0: the accent colour of the system, and a lighter one for its second arrowhead. */
    uint32_t marker;
    uint32_t markerBorder;
    uint32_t markerOutline;      /* around the border, as wide as it; 0: none */
    double shadowOpacity;        /* one layer */
    double shadowOpacityFirst;   /* the first of two */
    double shadowOpacitySecond;
} _CRModernMenuColors;

/* Those of a theme with a high contrast, NULL when the user has none (_CRModernMenuContrast.m) */
extern const _CRModernMenuColors *_CRModernMenuContrastColors(void);

static inline const _CRModernMenuColors *_CRModernMenuColorsFor(BOOL dark) {
    static const _CRModernMenuColors light = {
        .text = 0xE4000000,           /* WinUI */
        .secondary = 0x9E000000,      /* WinUI */
        .symbol = 0x9E000000,         /* WinUI */
        .disabled = 0x5C000000,       /* WinUI */
        .highlightText = 0xE4000000,  /* WinUI */
        .highlightSecondary = 0x9E000000, /* WinUI */
        .highlight = 0x09000000,      /* WinUI, measured */
        .pressed = 0x06000000,        /* WinUI */
        .openBarItem = 0x06000000,    /* WinUI, measured */
        .separator = 0x0F000000,      /* WinUI, measured */
        .border = 0x0F000000,         /* WinUI, measured; it lies on the shadow, not on the background */
        .plainBorder = 0xFF8A8A8A,    /* own: more than 3:1 against a light and a dark window */
        .menuBackground = 0xFFF9F9F9, /* measured */
        .barBackground = 0xFFF8F8F8,  /* measured */
        .focusOuter = 0xE4000000,     /* WinUI, measured */
        .focusInner = 0xB3FFFFFF,     /* WinUI, measured */
        .keyBackground = 0xFF767676,  /* measured */
        .keyText = 0xFFFFFFFF,        /* measured */
        .scrollBar = 0x72000000,      /* WinUI */
        .fieldBackground = 0xFFFFFFFF, /* WinUI */
        .fieldBorder = 0x1F000000,    /* own (WinUI: 0x0F, which is hard to see on the menu) */
        .fieldText = 0xE4000000,      /* WinUI */
        .fieldSymbol = 0x9E000000,    /* WinUI */
        .fieldPlaceholder = 0x9E000000, /* WinUI */
        .markerBorder = 0xFFFFFFFF,   /* own */
        .shadowOpacity = 0.14,        /* WinUI */
        .shadowOpacityFirst = 0.19,   /* WinUI */
        .shadowOpacitySecond = 0.15,  /* WinUI */
    };
    static const _CRModernMenuColors night = {
        .text = 0xFFFFFFFF,           /* WinUI */
        .secondary = 0xC5FFFFFF,      /* WinUI */
        .symbol = 0xC5FFFFFF,         /* WinUI */
        .disabled = 0x5DFFFFFF,       /* WinUI */
        .highlightText = 0xFFFFFFFF,  /* WinUI */
        .highlightSecondary = 0xC5FFFFFF, /* WinUI */
        .highlight = 0x0FFFFFFF,      /* WinUI, measured */
        .pressed = 0x0AFFFFFF,        /* WinUI */
        .openBarItem = 0x0AFFFFFF,    /* WinUI, measured */
        .separator = 0x15FFFFFF,      /* WinUI, measured */
        .border = 0x33000000,         /* WinUI, measured */
        .plainBorder = 0xFF8A8A8A,    /* own */
        .menuBackground = 0xFF2C2C2C, /* measured */
        .barBackground = 0xFF2C2C2C,  /* measured */
        .focusOuter = 0xFFFFFFFF,     /* WinUI, measured */
        .focusInner = 0xB3000000,     /* WinUI, measured */
        .keyBackground = 0xFF767676,  /* measured */
        .keyText = 0xFFFFFFFF,        /* measured */
        .scrollBar = 0x8BFFFFFF,      /* WinUI */
        .fieldBackground = 0xB31E1E1E, /* WinUI */
        .fieldBorder = 0x1FFFFFFF,    /* own (WinUI: 0x12) */
        .fieldText = 0xFFFFFFFF,      /* WinUI */
        .fieldSymbol = 0xC5FFFFFF,    /* WinUI */
        .fieldPlaceholder = 0xC5FFFFFF, /* WinUI */
        .markerBorder = 0xFFFFFFFF,   /* own */
        .shadowOpacity = 0.26,        /* WinUI */
        .shadowOpacityFirst = 0.37,   /* WinUI */
        .shadowOpacitySecond = 0.37,  /* WinUI */
    };
    const _CRModernMenuColors *contrast = _CRModernMenuContrastColors();
    return contrast ? contrast : dark ? &night : &light;
}

#endif /* APEKITTEN_CRMODERNMENUMETRICS_H */
