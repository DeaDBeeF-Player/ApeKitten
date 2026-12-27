/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The colours of the menus in a theme with a high contrast: see _CRModernMenuContrast.h */

#import "_CRModernMenuContrast.h"
#import <math.h>

static BOOL g_forced;
static CRThemeContrast g_forcedColours;

static const CRThemeContrast *_cr_mm_contrast(void) {
    if (g_forced) return &g_forcedColours;
    const CRTheme *theme = _crb_theme();
    return theme->hasContrast ? &theme->contrast : NULL;
}

BOOL _CRModernMenuHasContrast(void) {
    return _cr_mm_contrast() != NULL;
}

CGFloat _CRModernMenuBorderNow(void) {
    return _CRModernMenuBorder(_CRModernMenuHasContrast() ? _CRModernMenuStyleContrast : _CRModernMenuStyleShadow);
}

void _CRModernMenuForceContrast(const CRThemeContrast *colours) {
    g_forced = colours != NULL;
    if (colours) g_forcedColours = *colours;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"NSSystemColorsDidChangeNotification" object:nil];
}

static uint32_t _cr_mm_argb(CRThemeRGB c) {
    return 0xFF000000u | (uint32_t)lround(c.r * 255.0) << 16 | (uint32_t)lround(c.g * 255.0) << 8 |
           (uint32_t)lround(c.b * 255.0);
}

/* As WinUI's dictionaries for these themes (HighContrast), except: a row whose submenu is open and the items of the bar look
   as the chosen row does. WinUI gives the first one a text in the colour of the highlight and the others a frame in it, but
   that colour is only made to be seen below the text of the highlight. */
const _CRModernMenuColors *_CRModernMenuContrastColors(void) {
    static _CRModernMenuColors colors;
    const CRThemeContrast *c = _cr_mm_contrast();
    if (!c) return NULL;
    uint32_t background = _cr_mm_argb(c->background), text = _cr_mm_argb(c->text), detail = _cr_mm_argb(c->detail);
    uint32_t border = _cr_mm_argb(c->border), disabled = _cr_mm_argb(c->disabled);
    uint32_t highlight = _cr_mm_argb(c->highlight), highlightText = _cr_mm_argb(c->highlightText);
    uint32_t fieldText = _cr_mm_argb(c->fieldText);
    colors = (_CRModernMenuColors){
        .text = text,
        .secondary = detail,
        .symbol = text,
        .disabled = disabled,
        .rowHighlight = highlight,
        .rowHighlightText = highlightText,
        .highlight = highlight,
        .pressed = highlight,
        .openBarItem = highlight,
        .highlightText = highlightText,
        .highlightSecondary = highlightText,
        .disabledFrame = text,
        .separator = border,
        .border = border,
        .plainBorder = border,
        .menuBackground = background,
        .barBackground = background,
        .focusOuter = detail,
        .focusInner = background,
        .keyBackground = detail,
        .keyText = background,
        .scrollBar = text,
        .fieldBackground = _cr_mm_argb(c->fieldBackground),
        .fieldBorder = fieldText,
        .fieldLine = fieldText,
        .fieldText = fieldText,
        .fieldSymbol = fieldText,
        .fieldPlaceholder = disabled,
        .marker = highlight,
        .markerBorder = detail,
        .markerOutline = background, /* its tip can lie on a chosen row, which may have the colour of the border too */
    };
    return &colors;
}
