/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSFONT_H
#define APEKITTEN_APPKIT_NSFONT_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSFont : NSObject

@property (readonly, copy) NSString *fontName;
@property (nullable, readonly, copy) NSString *familyName;
@property (readonly) CGFloat pointSize;
@property (readonly, getter=isBold) BOOL bold;

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight;
+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight;
+ (NSFont *)labelFontOfSize:(CGFloat)fontSize NS_SWIFT_NAME(labelFont(ofSize:));
+ (NSFont *)controlContentFontOfSize:(CGFloat)fontSize;
+ (NSFont *)toolTipsFontOfSize:(CGFloat)fontSize;
+ (NSFont *)menuFontOfSize:(CGFloat)fontSize;
+ (NSFont *)titleBarFontOfSize:(CGFloat)fontSize;
+ (nullable NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
+ (NSFont *)preferredFontForTextStyle:(NSString *)style options:(NSDictionary *)options;
+ (CGFloat)systemFontSize;
+ (CGFloat)smallSystemFontSize;
+ (CGFloat)labelFontSize NS_SWIFT_NAME(labelFontSize());
+ (CGFloat)systemFontSizeForControlSize:(NSUInteger)controlSize;

@end

typedef NS_OPTIONS(NSUInteger, NSFontTraitMask) {
    NSItalicFontMask     = 0x00000001,
    NSBoldFontMask       = 0x00000002,
    NSUnboldFontMask     = 0x00000004,
    NSUnitalicFontMask   = 0x01000000
};

@interface NSFontManager : NSObject

+ (NSFontManager *)sharedFontManager;
- (NSFont *)convertFont:(NSFont *)fontObj toHaveTrait:(NSFontTraitMask)trait;
- (NSFont *)convertFont:(NSFont *)fontObj toNotHaveTrait:(NSFontTraitMask)trait;
- (NSArray<NSString *> *)availableFontFamilies;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSFONT_H */
