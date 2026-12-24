/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCOLOR_H
#define APEKITTEN_APPKIT_NSCOLOR_H

#import <Foundation/Foundation.h>

@class NSImage;

NS_ASSUME_NONNULL_BEGIN

@interface NSColor : NSObject <NSCopying>

@property (readonly) CGFloat redComponent;
@property (readonly) CGFloat greenComponent;
@property (readonly) CGFloat blueComponent;
@property (readonly) CGFloat alphaComponent;
@property (readonly) CGColorRef CGColor NS_RETURNS_INNER_POINTER;

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithDeviceRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithColorSpace:(id)space components:(const CGFloat *)components count:(NSInteger)numberOfComponents;
/* Fills, strokes, and the background and border of layers show the picture, which repeats. APEKITTEN STUB (partly): text and
   the backgrounds of windows, fields and text views stay clear with such a colour; its components are 0 (AppKit raises), and
   it has no colour in another space, with another alpha, nor mixed with another one (nil, as in AppKit). */
+ (NSColor *)colorWithPatternImage:(NSImage *)image;
/* Ends the program for a colour which is no pattern (AppKit raises) */
@property (readonly, strong) NSImage *patternImage;
+ (NSColor *)colorWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
@property (class, readonly, strong) NSArray<NSColor *> *controlAlternatingRowBackgroundColors;
@property (class, readonly, strong) NSArray<NSColor *> *alternatingContentBackgroundColors;

/* class properties, as on macOS: Swift sees NSColor.red */
@property (class, readonly, strong) NSColor *blackColor;
@property (class, readonly, strong) NSColor *whiteColor;
@property (class, readonly, strong) NSColor *clearColor;
@property (class, readonly, strong) NSColor *grayColor;
@property (class, readonly, strong) NSColor *lightGrayColor;
@property (class, readonly, strong) NSColor *darkGrayColor;
@property (class, readonly, strong) NSColor *redColor;
@property (class, readonly, strong) NSColor *greenColor;
@property (class, readonly, strong) NSColor *blueColor;
@property (class, readonly, strong) NSColor *orangeColor;

@property (class, readonly, strong) NSColor *labelColor NS_SWIFT_NAME(labelColor);
@property (class, readonly, strong) NSColor *secondaryLabelColor NS_SWIFT_NAME(secondaryLabelColor);
@property (class, readonly, strong) NSColor *tertiaryLabelColor NS_SWIFT_NAME(tertiaryLabelColor);
@property (class, readonly, strong) NSColor *quaternaryLabelColor NS_SWIFT_NAME(quaternaryLabelColor);
@property (class, readonly, strong) NSColor *textColor NS_SWIFT_NAME(textColor);
@property (class, readonly, strong) NSColor *textBackgroundColor NS_SWIFT_NAME(textBackgroundColor);
@property (class, readonly, strong) NSColor *controlBackgroundColor NS_SWIFT_NAME(controlBackgroundColor);
@property (class, readonly, strong) NSColor *windowBackgroundColor NS_SWIFT_NAME(windowBackgroundColor);
@property (class, readonly, strong) NSColor *selectedContentBackgroundColor NS_SWIFT_NAME(selectedContentBackgroundColor);
@property (class, readonly, strong) NSColor *alternateSelectedControlColor NS_SWIFT_NAME(alternateSelectedControlColor);
@property (class, readonly, strong) NSColor *selectedControlColor NS_SWIFT_NAME(selectedControlColor);
@property (class, readonly, strong) NSColor *selectedTextBackgroundColor NS_SWIFT_NAME(selectedTextBackgroundColor);
@property (class, readonly, strong) NSColor *selectedTextColor NS_SWIFT_NAME(selectedTextColor);
@property (class, readonly, strong) NSColor *unemphasizedSelectedTextBackgroundColor NS_SWIFT_NAME(unemphasizedSelectedTextBackgroundColor);
@property (class, readonly, strong) NSColor *unemphasizedSelectedTextColor NS_SWIFT_NAME(unemphasizedSelectedTextColor);
@property (class, readonly, strong) NSColor *separatorColor NS_SWIFT_NAME(separatorColor);
@property (class, readonly, strong) NSColor *controlTextColor NS_SWIFT_NAME(controlTextColor);
@property (class, readonly, strong) NSColor *alternateSelectedControlTextColor NS_SWIFT_NAME(alternateSelectedControlTextColor);
@property (class, readonly, strong) NSColor *gridColor NS_SWIFT_NAME(gridColor);
@property (class, readonly, strong) NSColor *headerColor NS_SWIFT_NAME(headerColor);
@property (class, readonly, strong) NSColor *headerTextColor NS_SWIFT_NAME(headerTextColor);
@property (class, readonly, strong) NSColor *controlColor NS_SWIFT_NAME(controlColor);
@property (class, readonly, strong) NSColor *controlShadowColor NS_SWIFT_NAME(controlShadowColor);
@property (class, readonly, strong) NSColor *controlAccentColor NS_SWIFT_NAME(controlAccentColor);
@property (class, readonly, strong) NSColor *unemphasizedSelectedContentBackgroundColor NS_SWIFT_NAME(unemphasizedSelectedContentBackgroundColor);
@property (class, readonly, strong) NSColor *secondarySelectedControlColor NS_SWIFT_NAME(secondarySelectedControlColor);
@property (class, readonly, strong) NSColor *placeholderTextColor NS_SWIFT_NAME(placeholderTextColor);
@property (class, readonly, strong) NSColor *underPageBackgroundColor NS_SWIFT_NAME(underPageBackgroundColor);
@property (class, readonly, strong) NSColor *systemGrayColor;
@property (class, readonly, strong) NSColor *systemRedColor;
@property (class, readonly, strong) NSColor *systemOrangeColor;
@property (class, readonly, strong) NSColor *systemYellowColor;
@property (class, readonly, strong) NSColor *systemGreenColor;
@property (class, readonly, strong) NSColor *systemTealColor;
@property (class, readonly, strong) NSColor *systemBlueColor;
@property (class, readonly, strong) NSColor *systemIndigoColor;
@property (class, readonly, strong) NSColor *systemPurpleColor;
@property (class, readonly, strong) NSColor *systemPinkColor;
@property (class, readonly, strong) NSColor *systemBrownColor;
@property (class, readonly, strong) NSColor *systemMintColor;
@property (class, readonly, strong) NSColor *systemCyanColor;

- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (nullable NSColor *)colorUsingColorSpace:(id)space;
- (nullable NSColor *)shadowWithLevel:(CGFloat)val;
- (nullable NSColor *)highlightWithLevel:(CGFloat)val;
- (nullable NSColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(NSColor *)color NS_SWIFT_NAME(blended(withFraction:of:));
- (void)getComponents:(CGFloat *)components;
- (void)getRed:(nullable CGFloat *)red green:(nullable CGFloat *)green blue:(nullable CGFloat *)blue alpha:(nullable CGFloat *)alpha;
- (void)getHue:(nullable CGFloat *)hue saturation:(nullable CGFloat *)saturation brightness:(nullable CGFloat *)brightness alpha:(nullable CGFloat *)alpha;

- (void)setFill;
- (void)setStroke;
- (void)set;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCOLOR_H */
