/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSFONT_H
#define APEKITTEN_APPKIT_NSFONT_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* As in AppKit's NSFontDescriptor.h (only the traits that mean something here) */
typedef uint32_t NSFontDescriptorSymbolicTraits;
enum {
    NSFontDescriptorTraitItalic NS_SWIFT_NAME(italic) = 1u << 0,
    NSFontDescriptorTraitBold NS_SWIFT_NAME(bold) = 1u << 1,
    NSFontDescriptorTraitMonoSpace NS_SWIFT_NAME(monoSpace) = 1u << 10
};

/* What a font is made of: a family (nil: the system font), a size and traits. fontAttributes and the other keys of
   AppKit's descriptors are not there. */
@interface NSFontDescriptor : NSObject <NSCopying>

@property (readonly) NSFontDescriptorSymbolicTraits symbolicTraits;
@property (readonly) CGFloat pointSize;
/* The family; the name of the system font's family for the system font */
@property (nullable, readonly, copy) NSString *postscriptName;

+ (NSFontDescriptor *)fontDescriptorWithName:(NSString *)fontName size:(CGFloat)size;
- (NSFontDescriptor *)fontDescriptorWithSymbolicTraits:(NSFontDescriptorSymbolicTraits)symbolicTraits;
- (NSFontDescriptor *)fontDescriptorWithSize:(CGFloat)newPointSize;
- (NSFontDescriptor *)fontDescriptorWithFamily:(NSString *)newFamily;

@end

/* Fonts are the family, the size and the traits: regular, bold, italic and the weights between (medium, semibold; the
   Windows backend has regular and bold only). fontName is the family, also for an italic or bold font (not the
   PostScript name of the face, as on macOS). */
@interface NSFont : NSObject <NSCopying>

@property (readonly, copy) NSString *fontName;
@property (nullable, readonly, copy) NSString *familyName;
@property (readonly) CGFloat pointSize;
@property (readonly, getter=isBold) BOOL bold;
@property (readonly, getter=isItalic) BOOL italic;
@property (readonly) NSFontDescriptor *fontDescriptor;

/* nil when there is no font of the descriptor's family (like fontWithName:size:) */
+ (nullable NSFont *)fontWithDescriptor:(NSFontDescriptor *)fontDescriptor size:(CGFloat)fontSize;

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight;
+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight;
+ (NSFont *)labelFontOfSize:(CGFloat)fontSize NS_SWIFT_NAME(labelFont(ofSize:));
+ (NSFont *)controlContentFontOfSize:(CGFloat)fontSize;
+ (NSFont *)toolTipsFontOfSize:(CGFloat)fontSize;
+ (NSFont *)menuFontOfSize:(CGFloat)fontSize;
/* The font of the menu bar, the same as that of the menus */
+ (NSFont *)menuBarFontOfSize:(CGFloat)fontSize NS_SWIFT_NAME(menuBarFont(ofSize:));
+ (NSFont *)titleBarFontOfSize:(CGFloat)fontSize;
+ (nullable NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
+ (NSFont *)preferredFontForTextStyle:(NSString *)style options:(NSDictionary *)options;
@property (class, readonly) CGFloat systemFontSize;
@property (class, readonly) CGFloat smallSystemFontSize;
@property (class, readonly) CGFloat labelFontSize NS_SWIFT_NAME(labelFontSize);
+ (CGFloat)systemFontSizeForControlSize:(NSUInteger)controlSize;

@end

typedef NS_OPTIONS(NSUInteger, NSFontTraitMask) {
    NSItalicFontMask     = 0x00000001,
    NSBoldFontMask       = 0x00000002,
    NSUnboldFontMask     = 0x00000004,
    NSUnitalicFontMask   = 0x01000000
};

@interface NSFontManager : NSObject

@property (class, readonly, strong) NSFontManager *sharedFontManager;
- (NSFont *)convertFont:(NSFont *)fontObj toHaveTrait:(NSFontTraitMask)trait;
- (NSFont *)convertFont:(NSFont *)fontObj toNotHaveTrait:(NSFontTraitMask)trait;
/* NSBoldFontMask or NSUnboldFontMask, and NSItalicFontMask or NSUnitalicFontMask */
- (NSFontTraitMask)traitsOfFont:(NSFont *)fontObj;
/* 5 regular, 6 medium, 8 semibold, 9 bold (the scale of AppKit: 0 to 15) */
- (NSInteger)weightOfFont:(NSFont *)fontObj;
@property (readonly, copy) NSArray<NSString *> *availableFontFamilies;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSFONT_H */
