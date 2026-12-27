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
#include <pthread.h>

NSFontTextStyle const NSFontTextStyleTitle1 = @"NSFontTextStyleTitle1";
NSFontTextStyle const NSFontTextStyleTitle3 = @"NSFontTextStyleTitle3";
NSFontTextStyle const NSFontTextStyleBody = @"NSFontTextStyleBody";

NSString *_CRSystemFontFamily(void) {
    return _crb_system_font_family();
}

/* --- Descriptors --- */

@interface NSFontDescriptor ()
+ (NSFontDescriptor *)descriptorWithFamily:(nullable NSString *)family size:(CGFloat)size traits:(CRFontTraits)traits;
- (CRFontTraits)crTraits;
- (nullable NSString *)familyOrNil;
@end

@implementation NSFontDescriptor {
@public
    NSString *_family; /* nil: the system font */
    CGFloat _size;
    CRFontTraits _traits;
    BOOL _ofFont;   /* the family is that of a font which was made: it is not looked up again */
    BOOL _ofSystem; /* another family was asked for than that of the system font, which stands in for it when it is missing */
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

+ (NSFontDescriptor *)descriptorWithFamily:(NSString *)family size:(CGFloat)size traits:(CRFontTraits)traits {
    NSFontDescriptor *d = [[NSFontDescriptor alloc] init];
    d->_family = [family copy];
    d->_size = size;
    d->_traits = traits;
    return d;
}

+ (NSFontDescriptor *)fontDescriptorWithName:(NSString *)fontName size:(CGFloat)size {
    return [self descriptorWithFamily:fontName ?: @"" size:size traits:0];
}

/* The same family with another size or other traits */
- (NSFontDescriptor *)descriptorWithSize:(CGFloat)size traits:(CRFontTraits)traits {
    NSFontDescriptor *d = [NSFontDescriptor descriptorWithFamily:_family size:size traits:traits];
    d->_ofFont = _ofFont;
    d->_ofSystem = _ofSystem;
    return d;
}

- (CRFontTraits)crTraits {
    return _traits;
}

- (NSString *)familyOrNil {
    return _family;
}

- (NSString *)postscriptName {
    return _family ?: _CRSystemFontFamily();
}

- (CGFloat)pointSize {
    return _size;
}

- (NSFontDescriptorSymbolicTraits)symbolicTraits {
    NSFontDescriptorSymbolicTraits t = 0;
    if (_traits & CRFontTraitBold) t |= NSFontDescriptorTraitBold;
    if (_traits & CRFontTraitItalic) t |= NSFontDescriptorTraitItalic;
    if ([_family isEqualToString:@"Monospace"]) t |= NSFontDescriptorTraitMonoSpace;
    return t;
}

/* Bold and italic as the traits say; a weight between (medium, semibold) stays while bold stays as it was */
- (NSFontDescriptor *)fontDescriptorWithSymbolicTraits:(NSFontDescriptorSymbolicTraits)symbolicTraits {
    CRFontTraits t = _traits & (CRFontTraitBold | CRFontTraitSemibold | CRFontTraitMedium);
    BOOL wantBold = (symbolicTraits & NSFontDescriptorTraitBold) != 0;
    if (wantBold && !(_traits & CRFontTraitBold)) t = CRFontTraitBold;
    else if (!wantBold && (_traits & CRFontTraitBold)) t = 0;
    if (symbolicTraits & NSFontDescriptorTraitItalic) t |= CRFontTraitItalic;
    return [self descriptorWithSize:_size traits:t];
}

- (NSFontDescriptor *)fontDescriptorWithSize:(CGFloat)newPointSize {
    return [self descriptorWithSize:newPointSize traits:_traits];
}

- (NSFontDescriptor *)fontDescriptorWithFamily:(NSString *)newFamily {
    NSFontDescriptor *d = [NSFontDescriptor descriptorWithFamily:newFamily.length ? newFamily : nil size:_size
                                                          traits:_traits];
    d->_ofSystem = !_family || _ofSystem;
    return d;
}

- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:[NSFontDescriptor class]]) return NO;
    NSFontDescriptor *o = other;
    return _size == o->_size && _traits == o->_traits && (_family == o->_family || [_family isEqualToString:o->_family]);
}

- (NSUInteger)hash {
    return [_family hash] ^ (NSUInteger)(_size * 64) ^ (_traits << 24);
}

@end

/* --- Fonts --- */

/* The traits of a weight of AppKit (NSFontWeight): 0.25 and up is bold, as it was before the weights between, of which
   semibold is bold too for a backend which has only regular and bold */
static CRFontTraits _cr_traits_for_weight(CGFloat weight) {
    if (weight >= 0.35) return CRFontTraitBold;
    if (weight >= 0.25) return CRFontTraitBold | CRFontTraitSemibold;
    if (weight >= 0.115) return CRFontTraitMedium;
    return CRFontTraitsRegular;
}

@implementation NSFont {
    NSString *_fontName;
    BOOL _isSystemFont;
    CRFontTraits _traits;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

CRFontTraits _CRFontTraits(NSFont *font) {
    return font ? font->_traits : CRFontTraitsRegular;
}

/* The family is not looked up: one which does not exist is drawn with the replacement of the system */
NSFont *_CRFontWithFamilyTraits(NSString *family, CGFloat size, NSUInteger traits) {
    NSFont *f = [[NSFont alloc] init];
    if (family.length > 0) f->_fontName = [family copy];
    else f->_isSystemFont = YES;
    f->_pointSize = size > 0.0 ? size : [NSFont systemFontSize];
    f->_traits = (CRFontTraits)traits;
    return f;
}

/* Whether fontWithName: has a font for the name. The names found are kept (a view may ask in every drawing); a name
   which was not found is looked up again, its font may be installed meanwhile. */
static BOOL _cr_font_name_exists(NSString *name) {
    static NSMutableSet<NSString *> *found;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    BOOL known = [found containsObject:name];
    pthread_mutex_unlock(&lock);
    if (known) return YES;
    /* (the name of the system font is always good, also when the theme names a font which is not installed) */
    if (![name isEqualToString:_CRSystemFontFamily()] && !_crb_font_family_exists(name)) return NO;
    pthread_mutex_lock(&lock);
    if (!found) found = [[NSMutableSet alloc] init];
    [found addObject:[name copy]];
    pthread_mutex_unlock(&lock);
    return YES;
}

/* The same family (the system font stays the system font) and size, with other traits */
static NSFont *_cr_font_with_traits(NSFont *font, CRFontTraits traits) {
    if (font->_traits == traits) return font;
    return _CRFontWithFamilyTraits(font->_isSystemFont ? nil : font->_fontName, font.pointSize, traits);
}

- (BOOL)isBold {
    return (_traits & CRFontTraitBold) != 0;
}

- (BOOL)isItalic {
    return (_traits & CRFontTraitItalic) != 0;
}

- (NSFontDescriptor *)fontDescriptor {
    NSFontDescriptor *d = [NSFontDescriptor descriptorWithFamily:_isSystemFont ? nil : _fontName size:_pointSize
                                                          traits:_traits];
    d->_ofFont = YES;
    return d;
}

+ (NSFont *)fontWithDescriptor:(NSFontDescriptor *)fontDescriptor size:(CGFloat)fontSize {
    if (!fontDescriptor) return nil;
    CGFloat size = fontSize > 0.0 ? fontSize : fontDescriptor.pointSize;
    NSString *family = fontDescriptor.familyOrNil;
    /* nil for a font which does not exist, as in AppKit; a descriptor of the system font which got the family has the
       system font to fall back on there */
    if (family && !fontDescriptor->_ofFont && (family.length == 0 || !_cr_font_name_exists(family))) {
        if (!fontDescriptor->_ofSystem) return nil;
        family = nil;
    }
    return _CRFontWithFamilyTraits(family, size, fontDescriptor.crTraits);
}

- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:[NSFont class]]) return NO;
    NSFont *o = other;
    return _pointSize == o->_pointSize && _traits == o->_traits && [self.fontName isEqualToString:o.fontName];
}

- (NSUInteger)hash {
    return [self.fontName hash] ^ (NSUInteger)(_pointSize * 64) ^ (_traits << 24);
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
    f->_traits = CRFontTraitsRegular;
    return f;
}

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    NSFont *f = [self systemFontOfSize:fontSize];
    f->_traits = _cr_traits_for_weight(weight);
    return f;
}

+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize {
    NSFont *f = [[NSFont alloc] init];
    f->_isSystemFont = YES;
    f->_pointSize = fontSize > 0.0 ? fontSize : [self systemFontSize];
    f->_traits = CRFontTraitBold;
    return f;
}

+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(CGFloat)weight {
    return _CRFontWithFamilyTraits(@"Monospace", fontSize, _cr_traits_for_weight(weight));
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

+ (NSFont *)menuBarFontOfSize:(CGFloat)fontSize {
    return [self menuFontOfSize:fontSize];
}

+ (NSFont *)titleBarFontOfSize:(CGFloat)fontSize {
    return [self boldSystemFontOfSize:(fontSize > 0.0 ? fontSize : [self systemFontSize])];
}

+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize {
    /* nil for a font which does not exist, as in AppKit */
    if (fontName.length == 0 || !_cr_font_name_exists(fontName)) return nil;
    return _CRFontWithFamilyTraits(fontName, fontSize, CRFontTraitsRegular);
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

/* The traits of the font with bold and italic set or cleared; any weight between regular and bold goes with the bold */
static CRFontTraits _cr_traits_changed(CRFontTraits traits, BOOL setBold, BOOL clearBold, BOOL setItalic,
                                       BOOL clearItalic) {
    if (setBold) traits = (traits & CRFontTraitItalic) | CRFontTraitBold;
    if (clearBold && (traits & CRFontTraitBold)) traits &= CRFontTraitItalic;
    if (setItalic) traits |= CRFontTraitItalic;
    if (clearItalic) traits &= ~(CRFontTraits)CRFontTraitItalic;
    return traits;
}

- (NSFont *)convertFont:(NSFont *)fontObj toHaveTrait:(NSFontTraitMask)trait {
    if (!fontObj) return nil;
    CRFontTraits t = _CRFontTraits(fontObj);
    /* (a bold font stays as it is: it may be a semibold one) */
    BOOL setBold = (trait & NSBoldFontMask) && !(t & CRFontTraitBold);
    return _cr_font_with_traits(fontObj, _cr_traits_changed(t, setBold, (trait & NSUnboldFontMask) != 0,
                                                            (trait & NSItalicFontMask) != 0,
                                                            (trait & NSUnitalicFontMask) != 0));
}

- (NSFont *)convertFont:(NSFont *)fontObj toNotHaveTrait:(NSFontTraitMask)trait {
    if (!fontObj) return nil;
    CRFontTraits t = _CRFontTraits(fontObj);
    BOOL setBold = (trait & NSUnboldFontMask) && !(t & CRFontTraitBold);
    return _cr_font_with_traits(fontObj, _cr_traits_changed(t, setBold, (trait & NSBoldFontMask) != 0,
                                                            (trait & NSUnitalicFontMask) != 0,
                                                            (trait & NSItalicFontMask) != 0));
}

- (NSFontTraitMask)traitsOfFont:(NSFont *)fontObj {
    CRFontTraits t = _CRFontTraits(fontObj);
    return ((t & CRFontTraitBold) ? NSBoldFontMask : NSUnboldFontMask) |
           ((t & CRFontTraitItalic) ? NSItalicFontMask : NSUnitalicFontMask);
}

- (NSInteger)weightOfFont:(NSFont *)fontObj {
    CRFontTraits t = _CRFontTraits(fontObj);
    return (t & CRFontTraitSemibold) ? 8 : (t & CRFontTraitBold) ? 9 : (t & CRFontTraitMedium) ? 6 : 5;
}

- (NSArray<NSString *> *)availableFontFamilies {
    return _crb_font_families();
}

@end
