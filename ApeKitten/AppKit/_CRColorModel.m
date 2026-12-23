/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The numbers of the colour panel, see _CRColorModel.h */

#import "_CRColorModel.h"
#include <math.h>
#include <string.h>

static double _cr_hsb_part(_CRColorHSB c, double n) {
    double k = fmod(n + c.h / 60.0, 6.0);
    double ramp = fmax(0.0, fmin(fmin(k, 4.0 - k), 1.0));
    return 255.0 * (c.b - c.b * c.s * ramp);
}

_CRColorRGB _CRColorRGBFromHSB(_CRColorHSB c) {
    _CRColorRGB rgb = { (int)lround(_cr_hsb_part(c, 5)), (int)lround(_cr_hsb_part(c, 3)),
                        (int)lround(_cr_hsb_part(c, 1)) };
    return rgb;
}

_CRColorHSB _CRColorHSBFromRGB(_CRColorRGB c, _CRColorHSB before) {
    int max = c.r > c.g ? (c.r > c.b ? c.r : c.b) : (c.g > c.b ? c.g : c.b);
    int min = c.r < c.g ? (c.r < c.b ? c.r : c.b) : (c.g < c.b ? c.g : c.b);
    double d = max - min;
    _CRColorHSB hsb = { before.h, max ? d / max : 0.0, max / 255.0 };
    if (max == min) return hsb;
    double h;
    if (max == c.r) h = fmod((c.g - c.b) / d + 6.0, 6.0);
    else if (max == c.g) h = (c.b - c.r) / d + 2.0;
    else h = (c.r - c.g) / d + 4.0;
    hsb.h = h * 60.0;
    return hsb;
}

NSString *_CRColorHexString(_CRColorRGB c) {
    return [NSString stringWithFormat:@"#%02X%02X%02X", c.r, c.g, c.b];
}

static NSString *_cr_trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static int _cr_hex_digit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

BOOL _CRColorParseHex(NSString *text, BOOL allowsAlpha, _CRColorRGB *rgb, int *alpha) {
    const char *s = _cr_trimmed(text).UTF8String;
    if (!s) return NO;
    if (*s == '#') s++;
    size_t length = strlen(s);
    if (length != 3 && length != 6 && !(length == 8 && allowsAlpha)) return NO;
    int digits[8];
    for (size_t i = 0; i < length; i++) {
        digits[i] = _cr_hex_digit(s[i]);
        if (digits[i] < 0) return NO;
    }
    if (length == 3) {
        *rgb = (_CRColorRGB){ digits[0] * 17, digits[1] * 17, digits[2] * 17 };
    } else {
        *rgb = (_CRColorRGB){ digits[0] * 16 + digits[1], digits[2] * 16 + digits[3], digits[4] * 16 + digits[5] };
    }
    *alpha = length == 8 ? digits[6] * 16 + digits[7] : -1;
    return YES;
}

BOOL _CRColorParseNumber(NSString *text, double max, BOOL percent, double *value) {
    const char *s = _cr_trimmed(text).UTF8String;
    if (!s) return NO;
    BOOL negative = *s == '-';
    if (negative) s++;
    double number = 0.0, unit = 1.0;
    int digits = 0;
    BOOL fraction = NO;
    for (; (*s >= '0' && *s <= '9') || ((*s == '.' || *s == ',') && !fraction); s++) {
        if (*s == '.' || *s == ',') {
            fraction = YES;
            continue;
        }
        digits++;
        if (fraction) number += (*s - '0') * (unit /= 10.0);
        else number = number * 10.0 + (*s - '0');
    }
    if (percent) {
        while (*s == ' ') s++;
        if (*s == '%') s++;
    }
    if (!digits || *s) return NO;
    *value = negative ? 0.0 : fmin(number, max);
    return YES;
}

_CRColorRGB _CRBasicColor(int row, int column) {
    static const double hues[_CRBasicColorColumns] = { 0, 28, 50, 95, 170, 205, 230, 275, 325 };
    static const double steps[_CRBasicColorRows - 1][2] = {
        { 0.3, 1.0 }, { 0.6, 1.0 }, { 0.85, 0.95 }, { 0.9, 0.7 }, { 0.9, 0.45 },
    };
    if (row == 0) {
        int grey = (int)lround(255.0 - column * 255.0 / (_CRBasicColorColumns - 1));
        return (_CRColorRGB){ grey, grey, grey };
    }
    return _CRColorRGBFromHSB((_CRColorHSB){ hues[column], steps[row - 1][0], steps[row - 1][1] });
}
