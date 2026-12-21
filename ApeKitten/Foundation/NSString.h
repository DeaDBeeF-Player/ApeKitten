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

/*
 * Lengths, indices and ranges of NSString count UTF-16 code units, as in Apple's Foundation (an emoji has length 2),
 * although the text is stored as UTF-8: UTF8String, lengthOfBytesUsingEncoding:NSUTF8StringEncoding and
 * dataUsingEncoding: are bytes. Differences from Apple's strings: UTF-8 cannot hold an unpaired surrogate, so one
 * (from initWithCharacters:, or the cut half of a range which splits a surrogate pair) becomes U+FFFD; ill-formed UTF-8
 * given to initWithUTF8String: and the like is sanitized (each bad subpart becomes U+FFFD), so UTF8String returns the
 * sanitized text; U+0000 ends the text. Out of range arguments are clamped or ignored, not raised.
 */
@interface NSString : NSObject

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

@property (nullable, readonly) const char *UTF8String;
@property (readonly) NSUInteger length;
@property (readonly) int intValue;
@property (readonly) NSInteger integerValue;
@property (readonly) double doubleValue;
@property (readonly) float floatValue;
@property (readonly) BOOL boolValue;
@property (readonly, copy) NSString *lowercaseString NS_SWIFT_NAME(lowercased);
@property (readonly, copy) NSString *uppercaseString NS_SWIFT_NAME(uppercased);
@property (readonly, copy) NSString *lastPathComponent;
@property (readonly, copy) NSString *pathExtension;
@property (readonly, copy) NSString *stringByDeletingLastPathComponent;
@property (readonly, copy) NSString *stringByDeletingPathExtension;

- (BOOL)isEqualToString:(NSString *)aString;
- (unichar)characterAtIndex:(NSUInteger)index;
- (NSComparisonResult)compare:(NSString *)string;
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)string;
- (NSComparisonResult)localizedStandardCompare:(NSString *)string;
- (BOOL)hasPrefix:(NSString *)str;
- (BOOL)hasSuffix:(NSString *)str;
- (NSRange)rangeOfString:(NSString *)searchString;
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
