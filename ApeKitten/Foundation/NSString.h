/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSSTRING_H
#define APEKITTEN_FOUNDATION_NSSTRING_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@class NSCharacterSet;
@class NSArray;
@class NSData;
@class NSError;

/* The options of compare:options: and rangeOfString:options: (the values of Apple's). NSWidthInsensitiveSearch,
 * NSForcedOrderingSearch and NSRegularExpressionSearch are accepted and ignored; NSNumericSearch does not apply to
 * rangeOfString:options:. */
typedef NS_OPTIONS(NSUInteger, NSStringCompareOptions) {
    NSCaseInsensitiveSearch NS_SWIFT_NAME(caseInsensitive) = 1,
    NSLiteralSearch NS_SWIFT_NAME(literal) = 2,
    NSBackwardsSearch NS_SWIFT_NAME(backwards) = 4,
    NSAnchoredSearch NS_SWIFT_NAME(anchored) = 8,
    NSNumericSearch NS_SWIFT_NAME(numeric) = 64,
    NSDiacriticInsensitiveSearch NS_SWIFT_NAME(diacriticInsensitive) = 128,
    NSWidthInsensitiveSearch NS_SWIFT_NAME(widthInsensitive) = 256,
    NSForcedOrderingSearch NS_SWIFT_NAME(forcedOrdering) = 512,
    NSRegularExpressionSearch NS_SWIFT_NAME(regularExpression) = 1024
} NS_SWIFT_NAME(NSString.CompareOptions);

/*
 * Lengths, indices and ranges of NSString count UTF-16 code units, as in Apple's Foundation (an emoji has length 2),
 * although the text is stored as UTF-8: UTF8String, lengthOfBytesUsingEncoding:NSUTF8StringEncoding and
 * dataUsingEncoding: are bytes. Differences from Apple's strings: UTF-8 cannot hold an unpaired surrogate, so one
 * (from initWithCharacters:, or the cut half of a range which splits a surrogate pair) becomes U+FFFD; ill-formed UTF-8
 * given to initWithUTF8String: and the like is sanitized (each bad subpart becomes U+FFFD), so UTF8String returns the
 * sanitized text; U+0000 ends the text. Out of range arguments are clamped or ignored, not raised.
 *
 * Case mapping, folding, comparison and search cover all of Unicode (the tables of Unicode 17, as macOS 27 has them),
 * without a locale: the localized methods behave like the default locale (en_US). The rules are those of macOS, see
 * _CRUtf.h (what is not done: Turkish/Lithuanian case rules, reordering of combining marks, the full collation of
 * the localized orders; the non-localized caseInsensitiveCompare: does not fold characters beyond the BMP, as on macOS).
 */
@interface NSString : NSObject <NSCopying, NSMutableCopying>

+ (instancetype)string;
+ (instancetype)stringWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (nullable instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)len encoding:(NSUInteger)encoding;
- (void)getCharacters:(unichar *)buffer range:(NSRange)range;
- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)index;
+ (nullable instancetype)stringWithUTF8String:(const char *)nullTerminatedCString;
+ (instancetype)stringWithString:(NSString *)string;
+ (instancetype)stringWithFormat:(NSString *)format, ...;
+ (nullable instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSUInteger)enc error:(NSError **)error;

- (nullable instancetype)initWithUTF8String:(const char *)nullTerminatedCString;
- (instancetype)initWithString:(NSString *)aString;
- (nullable instancetype)initWithData:(NSData *)data encoding:(NSUInteger)encoding;

@property (nullable, readonly) const char *UTF8String NS_RETURNS_INNER_POINTER;
@property (readonly) NSUInteger length;
@property (readonly) int intValue;
@property (readonly) NSInteger integerValue;
@property (readonly) double doubleValue;
@property (readonly) float floatValue;
@property (readonly) BOOL boolValue;
@property (readonly, copy) NSString *lowercaseString NS_SWIFT_NAME(lowercased);
@property (readonly, copy) NSString *uppercaseString NS_SWIFT_NAME(uppercased);
@property (readonly, copy) NSString *capitalizedString;
@property (readonly, copy) NSString *localizedLowercaseString;
@property (readonly, copy) NSString *localizedUppercaseString;
@property (readonly, copy) NSString *localizedCapitalizedString;
@property (readonly, copy) NSString *lastPathComponent;
@property (readonly, copy) NSString *pathExtension;
@property (readonly, copy) NSString *stringByDeletingLastPathComponent;
@property (readonly, copy) NSString *stringByDeletingPathExtension;

/* NO for nil and for an object which is not a string (as Apple's) */
- (BOOL)isEqualToString:(NSString *)aString;
- (unichar)characterAtIndex:(NSUInteger)index;
/* As Apple's, the compare methods put a string after nil (NSOrderedDescending for nil). An object which is not a
   string is an error: Apple's raises NSInvalidArgumentException (an unrecognized selector), this library ends the
   program with an unrecognized selector message, the same as an exception nobody catches. */
- (NSComparisonResult)compare:(NSString *)string;
- (NSComparisonResult)compare:(NSString *)string options:(NSStringCompareOptions)mask;
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)string;
- (NSComparisonResult)localizedCompare:(NSString *)string;
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)string;
- (NSComparisonResult)localizedStandardCompare:(NSString *)string;
- (BOOL)hasPrefix:(NSString *)str;
- (BOOL)hasSuffix:(NSString *)str;
/* As -rangeOfString: finds it: NO for an empty string */
- (BOOL)containsString:(NSString *)str;
- (NSRange)rangeOfString:(NSString *)searchString;
- (NSRange)rangeOfString:(NSString *)searchString options:(NSStringCompareOptions)mask;
- (NSString *)substringFromIndex:(NSUInteger)from;
- (NSString *)substringToIndex:(NSUInteger)to;
- (NSString *)substringWithRange:(NSRange)range;
- (NSString *)stringByAppendingString:(NSString *)aString;
- (NSString *)stringByAppendingFormat:(NSString *)format, ...;
- (NSString *)stringByAppendingPathComponent:(NSString *)str;
- (nullable NSString *)stringByAppendingPathExtension:(NSString *)str;
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)target withString:(NSString *)replacement;
- (NSArray *)componentsSeparatedByString:(NSString *)separator NS_SWIFT_NAME(components(separatedBy:));
/* Atomically: into a new file in the same folder, which then takes the place of the one at `path` (and gets its
   permissions); a failure leaves the old file as it was. A symbolic link is replaced itself, what it leads to stays, as on
   macOS. The errors are those of macOS (NSCocoaErrorDomain, with the path and the errno value underneath); an encoding
   which NSString does not know, or which does not have the text, is NSFileWriteInapplicableStringEncodingError. */
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile encoding:(NSUInteger)enc error:(NSError **)error;
- (nullable NSData *)dataUsingEncoding:(NSUInteger)encoding NS_SWIFT_NAME(data(using:));
- (NSUInteger)lengthOfBytesUsingEncoding:(NSUInteger)enc NS_SWIFT_NAME(lengthOfBytes(using:));

@end

@interface NSMutableString : NSString

+ (instancetype)stringWithCapacity:(NSUInteger)capacity;
- (void)appendString:(NSString *)aString;
- (void)appendFormat:(NSString *)format, ...;
- (void)setString:(NSString *)aString;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)aString;
- (void)insertString:(NSString *)aString atIndex:(NSUInteger)loc;
- (void)deleteCharactersInRange:(NSRange)range;

@end

#ifdef CR_RUNTIME_APPLE
/* The class of the @"..." literals: with -fobjc-runtime=macosx -fno-constant-cfstrings clang needs it declared
 * wherever a literal is used, and emits each literal as { isa, const char *, int length } (the layout of the ivars
 * below; the implementation is in Foundation.m) */
@interface NSConstantString : NSString {
    const char *_data;
    int _length;
}
@end
#endif

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSSTRING_H */
