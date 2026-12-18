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

@interface NSString : NSObject

+ (instancetype)string;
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
