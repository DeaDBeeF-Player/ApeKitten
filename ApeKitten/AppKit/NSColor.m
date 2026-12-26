/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSColor.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSAppKitCompat.h>
#import "_CRDrawing.h"
#import "backend/_crb_theme.h"
#import <dispatch/dispatch.h>
#import <math.h>
#import <pthread.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

BOOL _CRThemeIsDark(void) {
    return _crb_theme()->dark;
}

/* NSUserDefaults answers "AppleInterfaceStyle" from the theme */
__attribute__((constructor)) static void _cr_install_theme_hook(void) {
    extern BOOL (*_CRThemeIsDarkHook)(void);
    _CRThemeIsDarkHook = _CRThemeIsDark;
}

static NSColor *_cr_mix(CRThemeRGB a, CRThemeRGB b, double f) {
    return [NSColor colorWithRed:a.r * (1.0 - f) + b.r * f
                           green:a.g * (1.0 - f) + b.g * f
                            blue:a.b * (1.0 - f) + b.b * f
                           alpha:1.0];
}

static NSColor *_cr_rgb(CRThemeRGB c) {
    return [NSColor colorWithRed:c.r green:c.g blue:c.b alpha:1.0];
}

/* What kind of colour it is. All are drawn alike, but only colours of one kind are equal, as in AppKit. */
typedef enum {
    _CRColorSRGB,
    _CRColorDevice, /* colorWithDeviceRed: */
    _CRColorGray,   /* colorWithWhite: and the named colours which AppKit has in its grey colour space */
    _CRColorDynamic, /* a semantic colour: its components change with the theme, so it is equal to itself only */
    _CRColorPatternImage /* colorWithPatternImage:, equal to itself only too */
} _CRColorKind;

@interface NSColor () {
    CGFloat _r, _g, _b, _a;
    _CRColorKind _kind;
    NSImage *_pattern;
}
- (NSColor *)_crWithKind:(_CRColorKind)kind;
@end

/* Any thread may be the first to ask for a colour. The lock is not held while one is computed: the theme which that
   reads may be loaded then, and loading refreshes the colours. */
static pthread_mutex_t g_dynLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary<NSString *, NSColor *> *g_dynColors;
static NSMutableDictionary<NSString *, id> *g_dynBlocks;

static NSColor *_cr_dyn(SEL sel, NSColor *(^compute)(void)) {
    NSString *key = NSStringFromSelector(sel);
    pthread_mutex_lock(&g_dynLock);
    NSColor *c = g_dynColors[key];
    pthread_mutex_unlock(&g_dynLock);
    if (c) return c;
    NSColor *fresh = [compute() _crWithKind:_CRColorDynamic];
    pthread_mutex_lock(&g_dynLock);
    if (!g_dynColors) {
        g_dynColors = [NSMutableDictionary dictionary];
        g_dynBlocks = [NSMutableDictionary dictionary];
    }
    c = g_dynColors[key];
    if (!c && fresh) {
        c = fresh;
        g_dynColors[key] = c;
        g_dynBlocks[key] = [compute copy];
    }
    pthread_mutex_unlock(&g_dynLock);
    return c;
}

@interface NSColor (CRDynamic)
+ (void)_crRefreshDynamic;
@end

void _CRColorsRefresh(void) {
    [NSColor _crRefreshDynamic];
}

@implementation NSColor

BOOL _CRColorIsDynamic(NSColor *color) {
    return color && color->_kind == _CRColorDynamic;
}

/* A new colour with the same components */
- (NSColor *)_crWithKind:(_CRColorKind)kind {
    NSColor *c = [NSColor colorWithRed:_r green:_g blue:_b alpha:_a];
    c->_kind = kind;
    return c;
}

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    NSColor *c = [[self alloc] init];
    if (c) {
        c->_r = red;
        c->_g = green;
        c->_b = blue;
        c->_a = alpha;
    }
    return c;
}

+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    return [self colorWithRed:red green:green blue:blue alpha:alpha];
}

+ (NSColor *)colorWithDeviceRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    NSColor *c = [self colorWithRed:red green:green blue:blue alpha:alpha];
    c->_kind = _CRColorDevice;
    return c;
}

+ (NSColor *)colorWithColorSpace:(id)space components:(const CGFloat *)components count:(NSInteger)numberOfComponents {
    (void)space;
    CGFloat r = (components && numberOfComponents > 0) ? components[0] : 0.0;
    CGFloat g = (components && numberOfComponents > 1) ? components[1] : r;
    CGFloat b = (components && numberOfComponents > 2) ? components[2] : r;
    CGFloat a = (components && numberOfComponents > 3) ? components[3] : 1.0;
    return [self colorWithRed:r green:g blue:b alpha:a];
}

/* The picture as it is now: what the program draws into it later does not count */
+ (NSColor *)colorWithPatternImage:(NSImage *)image {
    NSColor *c = [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0];
    c->_kind = _CRColorPatternImage;
    c->_pattern = [image copy];
    return c;
}

NSImage *_CRColorPattern(NSColor *color) {
    return [color isKindOfClass:[NSColor class]] ? color->_pattern : nil;
}

- (NSImage *)patternImage {
    if (_kind != _CRColorPatternImage) {
        /* (Apple's raises NSInvalidArgumentException) */
        fprintf(stderr, "[AppKit] patternImage: the colour is not a pattern\n");
        abort();
    }
    return _pattern;
}

+ (NSColor *)colorWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha {
    CGFloat h = fmod(hue, 1.0);
    if (h < 0.0) h += 1.0;
    CGFloat s = saturation, v = brightness;
    int i = (int)floor(h * 6.0);
    CGFloat f = h * 6.0 - (CGFloat)i;
    CGFloat p = v * (1.0 - s);
    CGFloat q = v * (1.0 - f * s);
    CGFloat t = v * (1.0 - (1.0 - f) * s);
    CGFloat r = 0, g = 0, b = 0;
    switch (i % 6) {
        case 0: r = v; g = t; b = p; break;
        case 1: r = q; g = v; b = p; break;
        case 2: r = p; g = v; b = t; break;
        case 3: r = p; g = q; b = v; break;
        case 4: r = t; g = p; b = v; break;
        case 5: r = v; g = p; b = q; break;
    }
    return [self colorWithRed:r green:g blue:b alpha:alpha];
}

+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    NSColor *c = [self colorWithRed:white green:white blue:white alpha:alpha];
    c->_kind = _CRColorGray;
    return c;
}

+ (NSArray<NSColor *> *)controlAlternatingRowBackgroundColors {
    const CRTheme *t = _crb_theme();
    return @[ _cr_rgb(t->viewBackground), _cr_mix(t->viewBackground, t->viewForeground, 0.04) ];
}

+ (NSArray<NSColor *> *)alternatingContentBackgroundColors {
    return [self controlAlternatingRowBackgroundColors];
}

+ (NSColor *)blackColor { return [self colorWithWhite:0.0 alpha:1.0]; }
+ (NSColor *)whiteColor { return [self colorWithWhite:1.0 alpha:1.0]; }
+ (NSColor *)clearColor { return [self colorWithWhite:0.0 alpha:0.0]; }
+ (NSColor *)grayColor { return [self colorWithWhite:0.5 alpha:1.0]; }
+ (NSColor *)lightGrayColor { return [self colorWithWhite:2.0 / 3.0 alpha:1.0]; }
+ (NSColor *)darkGrayColor { return [self colorWithWhite:1.0 / 3.0 alpha:1.0]; }
+ (NSColor *)redColor { return [self colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)greenColor { return [self colorWithRed:0.0 green:1.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)blueColor { return [self colorWithRed:0.0 green:0.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)orangeColor { return [self colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0]; }

/* The semantic colours are one long-lived object each, updated in place when the theme changes. theme is the theme
   at the time the colour is computed. */
#define CR_DYN(expr) return _cr_dyn(_cmd, ^NSColor *{ const CRTheme *theme = _crb_theme(); return (expr); })
+ (NSColor *)labelColor { CR_DYN(_cr_rgb(theme->viewForeground)); }
+ (NSColor *)secondaryLabelColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.62)); }
+ (NSColor *)tertiaryLabelColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.45)); }
+ (NSColor *)quaternaryLabelColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.25)); }
+ (NSColor *)textColor { CR_DYN(_cr_rgb(theme->viewForeground)); }
+ (NSColor *)textBackgroundColor { CR_DYN(_cr_rgb(theme->viewBackground)); }
+ (NSColor *)controlBackgroundColor { CR_DYN(_cr_rgb(theme->viewBackground)); }
+ (NSColor *)windowBackgroundColor { CR_DYN(_cr_rgb(theme->windowBackground)); }
+ (NSColor *)selectedContentBackgroundColor { CR_DYN(_cr_rgb(theme->accentBackground)); }
+ (NSColor *)alternateSelectedControlColor { CR_DYN(_cr_rgb(theme->accentBackground)); }
+ (NSColor *)selectedControlColor { CR_DYN(_cr_mix(theme->viewBackground, theme->accentBackground, 0.35)); }
+ (NSColor *)selectedTextBackgroundColor { CR_DYN(_cr_mix(theme->viewBackground, theme->accentBackground, 0.35)); }
/* (measured in AppKit: the text keeps its colour in a selection, in a window which is active or not; the grey of an
   inactive window is 14 % (light) to 18 % (dark) of the text colour on the background) */
+ (NSColor *)selectedTextColor { CR_DYN(_cr_rgb(theme->viewForeground)); }
+ (NSColor *)unemphasizedSelectedTextBackgroundColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.16)); }
+ (NSColor *)unemphasizedSelectedTextColor { CR_DYN(_cr_rgb(theme->viewForeground)); }
+ (NSColor *)separatorColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.16)); }
+ (NSColor *)controlTextColor { CR_DYN(_cr_rgb(theme->viewForeground)); }
+ (NSColor *)alternateSelectedControlTextColor { CR_DYN(_cr_rgb(theme->accentForeground)); }
+ (NSColor *)gridColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.10)); }
+ (NSColor *)headerColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.34)); }
+ (NSColor *)headerTextColor { CR_DYN(_cr_rgb(theme->viewForeground)); }
+ (NSColor *)controlColor { CR_DYN(_cr_mix(theme->windowBackground, theme->windowForeground, 0.06)); }
+ (NSColor *)controlShadowColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.40)); }
+ (NSColor *)unemphasizedSelectedContentBackgroundColor {
    CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.22));
}
+ (NSColor *)secondarySelectedControlColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.22)); }
/* (measured on macOS 27: the strength of secondaryLabelColor, light and dark; the backends draw placeholders with it too) */
+ (NSColor *)placeholderTextColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.62)); }
+ (NSColor *)underPageBackgroundColor { CR_DYN(_cr_mix(theme->windowBackground, theme->windowForeground, 0.08)); }
+ (NSColor *)systemGrayColor { CR_DYN(_cr_mix(theme->viewBackground, theme->viewForeground, 0.50)); }

/* The named system colours, the values macOS has for them in the light and in the dark appearance */
static NSColor *_cr_named(BOOL dark, int lr, int lg, int lb, int dr, int dg, int db) {
    return dark ? [NSColor colorWithRed:dr / 255.0 green:dg / 255.0 blue:db / 255.0 alpha:1.0]
                : [NSColor colorWithRed:lr / 255.0 green:lg / 255.0 blue:lb / 255.0 alpha:1.0];
}
+ (NSColor *)systemRedColor { CR_DYN(_cr_named(theme->dark, 255, 59, 48, 255, 69, 58)); }
+ (NSColor *)systemOrangeColor { CR_DYN(_cr_named(theme->dark, 255, 149, 0, 255, 159, 10)); }
+ (NSColor *)systemYellowColor { CR_DYN(_cr_named(theme->dark, 255, 204, 0, 255, 214, 10)); }
+ (NSColor *)systemGreenColor { CR_DYN(_cr_named(theme->dark, 52, 199, 89, 48, 209, 88)); }
+ (NSColor *)systemTealColor { CR_DYN(_cr_named(theme->dark, 48, 176, 199, 64, 200, 224)); }
+ (NSColor *)systemBlueColor { CR_DYN(_cr_named(theme->dark, 0, 122, 255, 10, 132, 255)); }
+ (NSColor *)systemIndigoColor { CR_DYN(_cr_named(theme->dark, 88, 86, 214, 94, 92, 230)); }
+ (NSColor *)systemPurpleColor { CR_DYN(_cr_named(theme->dark, 175, 82, 222, 191, 90, 242)); }
+ (NSColor *)systemPinkColor { CR_DYN(_cr_named(theme->dark, 255, 45, 85, 255, 55, 95)); }
+ (NSColor *)systemBrownColor { CR_DYN(_cr_named(theme->dark, 162, 132, 94, 172, 142, 104)); }
+ (NSColor *)systemMintColor { CR_DYN(_cr_named(theme->dark, 0, 199, 190, 99, 230, 226)); }
+ (NSColor *)systemCyanColor { CR_DYN(_cr_named(theme->dark, 50, 173, 230, 100, 210, 255)); }

+ (void)_crRefreshDynamic {
    pthread_mutex_lock(&g_dynLock);
    NSDictionary *colors = [g_dynColors copy];
    NSDictionary *blocks = [g_dynBlocks copy];
    pthread_mutex_unlock(&g_dynLock);
    for (NSString *key in [colors allKeys]) {
        NSColor *(^compute)(void) = blocks[key];
        NSColor *fresh = compute ? compute() : nil;
        NSColor *c = colors[key];
        if (fresh && c) {
            c->_r = fresh->_r; c->_g = fresh->_g; c->_b = fresh->_b; c->_a = fresh->_a;
        }
    }
}
+ (NSColor *)controlAccentColor { CR_DYN(_cr_rgb(theme->accentBackground)); }

- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha {
    if (_kind == _CRColorPatternImage) return (NSColor *_Nonnull)nil;
    NSColor *c = [NSColor colorWithRed:_r green:_g blue:_b alpha:alpha];
    c->_kind = _kind == _CRColorDynamic ? _CRColorSRGB : _kind;
    return c;
}

/* The one colour space is sRGB. A semantic colour gives the colour it has now, which does not change any more. */
- (NSColor *)colorUsingColorSpace:(id)space {
    (void)space;
    if (_kind == _CRColorPatternImage) return nil;
    return _kind == _CRColorSRGB ? self : [self _crWithKind:_CRColorSRGB];
}

/* Its own copy: a program cannot change it, and the copy of a semantic colour follows the theme as well */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

/* As in AppKit, which keeps the components as floats: equal when they are the same floats, in a colour of the same
   kind (a grey is not equal to the same grey in RGB); a semantic colour is equal to itself only, not to another one
   which looks the same. */
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSColor class]]) return NO;
    NSColor *o = object;
    if (_kind == _CRColorDynamic || _kind == _CRColorPatternImage) return NO;
    return _kind == o->_kind && (float)_r == (float)o->_r && (float)_g == (float)o->_g &&
        (float)_b == (float)o->_b && (float)_a == (float)o->_a;
}

- (NSUInteger)hash {
    if (_kind == _CRColorDynamic || _kind == _CRColorPatternImage) return [super hash];
    float parts[4] = { (float)_r, (float)_g, (float)_b, (float)_a };
    uint64_t h = 1469598103934665603ULL; /* FNV-1a */
    for (int i = 0; i < 4; i++) {
        float part = parts[i] == 0.0f ? 0.0f : parts[i]; /* -0.0 is 0.0 */
        uint32_t bits;
        memcpy(&bits, &part, sizeof(bits));
        h = (h ^ bits) * 1099511628211ULL;
    }
    return (NSUInteger)h;
}

- (NSColor *)shadowWithLevel:(CGFloat)val {
    if (_kind == _CRColorPatternImage) return nil;
    CGFloat f = 1.0 - (val < 0.0 ? 0.0 : (val > 1.0 ? 1.0 : val));
    return [NSColor colorWithRed:_r * f green:_g * f blue:_b * f alpha:_a];
}

- (NSColor *)highlightWithLevel:(CGFloat)val {
    if (_kind == _CRColorPatternImage) return nil;
    CGFloat f = (val < 0.0 ? 0.0 : (val > 1.0 ? 1.0 : val));
    return [NSColor colorWithRed:_r + (1.0 - _r) * f
                           green:_g + (1.0 - _g) * f
                            blue:_b + (1.0 - _b) * f
                           alpha:_a];
}

- (NSColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(NSColor *)color {
    if (!color) return self;
    if (_kind == _CRColorPatternImage || color->_kind == _CRColorPatternImage) return nil;
    CGFloat f = (fraction < 0.0 ? 0.0 : (fraction > 1.0 ? 1.0 : fraction));
    CGFloat inv = 1.0 - f;
    return [NSColor colorWithRed:_r * inv + color.redComponent * f
                           green:_g * inv + color.greenComponent * f
                            blue:_b * inv + color.blueComponent * f
                           alpha:_a * inv + color.alphaComponent * f];
}

- (CGColorRef)CGColor {
    return (__bridge CGColorRef)self;
}

- (CGFloat)redComponent { return _r; }
- (CGFloat)greenComponent { return _g; }
- (CGFloat)blueComponent { return _b; }
- (CGFloat)alphaComponent { return _a; }

- (void)getComponents:(CGFloat *)components {
    if (!components) return;
    components[0] = _r;
    components[1] = _g;
    components[2] = _b;
    components[3] = _a;
}

- (void)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha {
    if (red) *red = _r;
    if (green) *green = _g;
    if (blue) *blue = _b;
    if (alpha) *alpha = _a;
}

- (void)getHue:(CGFloat *)hue saturation:(CGFloat *)saturation brightness:(CGFloat *)brightness alpha:(CGFloat *)alpha {
    CGFloat maxV = _r > _g ? (_r > _b ? _r : _b) : (_g > _b ? _g : _b);
    CGFloat minV = _r < _g ? (_r < _b ? _r : _b) : (_g < _b ? _g : _b);
    CGFloat d = maxV - minV;
    CGFloat h = 0.0;
    if (d > 1e-6) {
        if (maxV == _r) h = fmod((_g - _b) / d + 6.0, 6.0) / 6.0;
        else if (maxV == _g) h = ((_b - _r) / d + 2.0) / 6.0;
        else h = ((_r - _g) / d + 4.0) / 6.0;
    }
    if (hue) *hue = h;
    if (saturation) *saturation = maxV > 1e-6 ? (d / maxV) : 0.0;
    if (brightness) *brightness = maxV;
    if (alpha) *alpha = _a;
}

- (void)_crSetForStroke:(BOOL)stroke {
    CGFloat rgba[4] = { _r, _g, _b, _a };
    if (_kind == _CRColorPatternImage) _CRSetCurrentPattern(stroke, self);
    else _CRSetCurrentColor(stroke, rgba);
}

- (void)setFill {
    [self _crSetForStroke:NO];
}

- (void)setStroke {
    [self _crSetForStroke:YES];
}

- (void)set {
    [self setFill];
    [self setStroke];
}

@end

@implementation NSColorSpace
+ (NSColorSpace *)sRGBColorSpace {
    static NSColorSpace *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [[NSColorSpace alloc] init];
    });
    return s;
}
+ (NSColorSpace *)genericRGBColorSpace { return [self sRGBColorSpace]; }
+ (NSColorSpace *)deviceRGBColorSpace { return [self sRGBColorSpace]; }
@end
