/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSFont.h>
#import <AppKit/NSAppKitCompat.h>
#import "_CRDrawing.h"
#import "backend/_crb_text.h"
#import "backend/_crb_theme.h"
#import <dispatch/dispatch.h>

NSFontTextStyle const NSFontTextStyleTitle1 = @"NSFontTextStyleTitle1";
NSFontTextStyle const NSFontTextStyleTitle3 = @"NSFontTextStyleTitle3";
NSFontTextStyle const NSFontTextStyleBody = @"NSFontTextStyleBody";

NSString *_CRSystemFontFamily(void) {
    return _crb_system_font_family();
}

@implementation NSFont {
    NSString *_fontName;
    BOOL _isSystemFont;
}

NSFont *_CRFontWithFamily(NSString *family, CGFloat size, BOOL bold) {
    NSFont *f = [NSFont fontWithName:family ?: @"" size:size];
    f->_bold = bold;
    return f;
}

/* The same family (the system font stays the system font) and size, bold or not */
static NSFont *_cr_font_with_bold(NSFont *font, BOOL bold) {
    if (font.isBold == bold) return font;
    return _CRFontWithFamily(font->_isSystemFont ? nil : font->_fontName, font.pointSize, bold);
}

- (NSString *)fontName {
    return _isSystemFont ? _CRSystemFontFamily() : (_fontName ?: _CRSystemFontFamily());
}

- (NSString *)familyName {
    return [self fontName];
}

+ (CGFloat)systemFontSize { return 13.0; }
+ (CGFloat)smallSystemFontSize { return 11.0; }
+ (CGFloat)labelFontSize { return 10.0; }

+ (CGFloat)systemFontSizeForControlSize:(NSUInteger)controlSize {
    if (controlSize == 1) return 11.0;
    if (controlSize == 2) return 9.0;
    return 13.0;
}

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_isSystemFont = YES;
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = NO;
    return f;
}

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    NSFont *f = [self systemFontOfSize:fontSize];
    f->_bold = (weight >= 0.25);
    return f;
}

+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_isSystemFont = YES;
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = YES;
    return f;
}

+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    NSFont *f = [self fontWithName:@"Monospace" size:fontSize];
    f->_bold = (weight >= 0.25);
    return f;
}

+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    return [self systemFontOfSize:fontSize weight:weight];
}

+ (NSFont *)labelFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:(fontSize > 0.0 ? fontSize : [self labelFontSize])];
}

+ (NSFont *)controlContentFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:fontSize];
}

+ (NSFont *)toolTipsFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:(fontSize > 0.0 ? fontSize : 11.0)];
}

+ (NSFont *)menuFontOfSize:(CGFloat)fontSize {
    return [self systemFontOfSize:(fontSize > 0.0 ? fontSize : [self systemFontSize])];
}

+ (NSFont *)titleBarFontOfSize:(CGFloat)fontSize {
    return [self boldSystemFontOfSize:(fontSize > 0.0 ? fontSize : [self systemFontSize])];
}

+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    if (fontName && fontName.length > 0) {
        f->_fontName = [fontName copy];
        f->_isSystemFont = NO;
    } else {
        f->_isSystemFont = YES;
    }
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_bold = NO;
    return f;
}

+ (NSFont *)preferredFontForTextStyle:(NSString *)style options:(NSDictionary *)options {
    (void)options;
    if (style && [style rangeOfString:@"Title1"].location != (NSUInteger)NSNotFound) return [self boldSystemFontOfSize:22.0];
    if (style && [style rangeOfString:@"Title3"].location != (NSUInteger)NSNotFound) return [self boldSystemFontOfSize:15.0];
    return [self systemFontOfSize:[self systemFontSize]];
}

@end

@implementation NSFontManager

+ (NSFontManager *)sharedFontManager {
    static NSFontManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSFontManager alloc] init];
    });
    return shared;
}

- (NSFont *)convertFont:(NSFont *)fontObj toHaveTrait:(NSFontTraitMask)trait {
    if (!fontObj) return nil;
    if (trait & NSBoldFontMask) {
        return _cr_font_with_bold(fontObj, YES);
    }
    return fontObj;
}

- (NSFont *)convertFont:(NSFont *)fontObj toNotHaveTrait:(NSFontTraitMask)trait {
    if (!fontObj) return nil;
    if (trait & NSBoldFontMask) {
        return _cr_font_with_bold(fontObj, NO);
    }
    return fontObj;
}

- (NSArray<NSString *> *)availableFontFamilies {
    return _crb_font_families();
}

@end
