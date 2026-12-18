/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCOLOR_H
#define APEKITTEN_APPKIT_NSCOLOR_H

#import <Foundation/Foundation.h>

@interface NSColor : NSObject

@property (readonly) CGFloat redComponent;
@property (readonly) CGFloat greenComponent;
@property (readonly) CGFloat blueComponent;
@property (readonly) CGFloat alphaComponent;
@property (readonly) CGColorRef CGColor;

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithDeviceRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithColorSpace:(id)space components:(const CGFloat *)components count:(NSInteger)numberOfComponents;
+ (NSColor *)colorWithPatternImage:(id)image;
+ (NSColor *)colorWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSArray<NSColor *> *)controlAlternatingRowBackgroundColors;
+ (NSArray<NSColor *> *)alternatingContentBackgroundColors;

+ (NSColor *)blackColor;
+ (NSColor *)whiteColor;
+ (NSColor *)clearColor;
+ (NSColor *)grayColor;
+ (NSColor *)lightGrayColor;
+ (NSColor *)darkGrayColor;
+ (NSColor *)redColor;
+ (NSColor *)greenColor;
+ (NSColor *)blueColor;
+ (NSColor *)orangeColor;

+ (NSColor *)labelColor;
+ (NSColor *)secondaryLabelColor;
+ (NSColor *)tertiaryLabelColor;
+ (NSColor *)quaternaryLabelColor;
+ (NSColor *)textColor;
+ (NSColor *)textBackgroundColor;
+ (NSColor *)controlBackgroundColor;
+ (NSColor *)windowBackgroundColor;
+ (NSColor *)selectedContentBackgroundColor;
+ (NSColor *)alternateSelectedControlColor;
+ (NSColor *)selectedControlColor;
+ (NSColor *)selectedTextBackgroundColor;
+ (NSColor *)separatorColor;
+ (NSColor *)controlTextColor;
+ (NSColor *)alternateSelectedControlTextColor;
+ (NSColor *)gridColor;
+ (NSColor *)headerColor;
+ (NSColor *)headerTextColor;
+ (NSColor *)controlColor;
+ (NSColor *)controlShadowColor;
+ (NSColor *)controlAccentColor;
+ (NSColor *)unemphasizedSelectedContentBackgroundColor;
+ (NSColor *)secondarySelectedControlColor;
+ (NSColor *)placeholderTextColor;
+ (NSColor *)underPageBackgroundColor;
+ (NSColor *)systemGrayColor;
+ (NSColor *)systemRedColor;
+ (NSColor *)systemOrangeColor;
+ (NSColor *)systemYellowColor;
+ (NSColor *)systemGreenColor;
+ (NSColor *)systemTealColor;
+ (NSColor *)systemBlueColor;
+ (NSColor *)systemIndigoColor;
+ (NSColor *)systemPurpleColor;
+ (NSColor *)systemPinkColor;
+ (NSColor *)systemBrownColor;
+ (NSColor *)systemMintColor;
+ (NSColor *)systemCyanColor;

- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (NSColor *)colorUsingColorSpace:(id)space;
- (NSColor *)shadowWithLevel:(CGFloat)val;
- (NSColor *)highlightWithLevel:(CGFloat)val;
- (NSColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(NSColor *)color;
- (void)getComponents:(CGFloat *)components;
- (void)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha;
- (void)getHue:(CGFloat *)hue saturation:(CGFloat *)saturation brightness:(CGFloat *)brightness alpha:(CGFloat *)alpha;

- (void)setFill;
- (void)setStroke;
- (void)set;

@end

#endif /* APEKITTEN_APPKIT_NSCOLOR_H */
