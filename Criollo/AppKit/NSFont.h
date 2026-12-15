#ifndef CRIOLLO_APPKIT_NSFONT_H
#define CRIOLLO_APPKIT_NSFONT_H

#import <Foundation/Foundation.h>

@interface NSFont : NSObject

@property (readonly, copy) NSString *fontName;
@property (readonly) CGFloat pointSize;
@property (readonly, getter=isBold) BOOL bold;

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
+ (CGFloat)systemFontSize;
+ (CGFloat)smallSystemFontSize;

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

#endif /* CRIOLLO_APPKIT_NSFONT_H */
