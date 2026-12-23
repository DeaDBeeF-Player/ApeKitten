/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRColorModel.h: the numbers of the colour panel (NSColorPanel.m): RGB and HSB, the hex notation, what may be typed
 * into its fields, and the basic colours. No views and no toolkit here.
 */
#ifndef APEKITTEN_CRCOLORMODEL_H
#define APEKITTEN_CRCOLORMODEL_H

#import <Foundation/Foundation.h>

/* 0...255 each */
typedef struct {
    int r, g, b;
} _CRColorRGB;

/* hue 0...360 (both ends are red), saturation and brightness 0...1 */
typedef struct {
    double h, s, b;
} _CRColorHSB;

extern _CRColorRGB _CRColorRGBFromHSB(_CRColorHSB hsb);
/* A grey has no hue: it gets that of `before`, so that the marker of a hue bar stays where it was */
extern _CRColorHSB _CRColorHSBFromRGB(_CRColorRGB rgb, _CRColorHSB before);

/* "#RRGGBB" */
extern NSString *_CRColorHexString(_CRColorRGB rgb);
/* "#RGB", "#RRGGBB" and, with allowsAlpha, "#RRGGBBAA", all also without the "#", in upper or lower case, with white
   space around it. NO for anything else. *alpha (0...255) is -1 when the text has none. */
extern BOOL _CRColorParseHex(NSString *text, BOOL allowsAlpha, _CRColorRGB *rgb, int *alpha);
/* A number as typed into a field, with white space around it and with a "%" behind it if percent is YES; NO for
   anything else. It is brought into the range 0...max. */
extern BOOL _CRColorParseNumber(NSString *text, double max, BOOL percent, double *value);

/* The basic colours: a row of greys, then nine hues in five steps from light to dark */
enum { _CRBasicColorColumns = 9, _CRBasicColorRows = 6 };
extern _CRColorRGB _CRBasicColor(int row, int column);

#endif /* APEKITTEN_CRCOLORMODEL_H */
