/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSNUMBER_H
#define APEKITTEN_FOUNDATION_NSNUMBER_H

#import <Foundation/NSObject.h>
#import <Foundation/NSGeometry.h>

NS_ASSUME_NONNULL_BEGIN

@class NSString;
/* (NSComparisonResult is in NSObjCRuntime.h) */

@interface NSValue : NSObject <NSCopying>

+ (NSValue *)valueWithPointer:(nullable const void *)pointer;
+ (NSValue *)valueWithRange:(NSRange)range;
+ (NSValue *)valueWithPoint:(NSPoint)point;
+ (NSValue *)valueWithSize:(NSSize)size;
+ (NSValue *)valueWithRect:(NSRect)rect;
+ (NSValue *)valueWithEdgeInsets:(NSEdgeInsets)insets;

/* The @encode of the value; of a number that of the widest type of its kind (an int gives "q", Apple's gives "i") */
@property (readonly) const char *objCType;

@property (nullable, readonly) void *pointerValue;
@property (readonly) NSRange rangeValue;
@property (readonly) NSPoint pointValue;
@property (readonly) NSSize sizeValue;
@property (readonly) NSRect rectValue;
@property (readonly) NSEdgeInsets edgeInsetsValue;

@end

@interface NSNumber : NSValue

+ (NSNumber *)numberWithBool:(BOOL)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithChar:(char)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithUnsignedChar:(unsigned char)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithShort:(short)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithUnsignedShort:(unsigned short)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithInt:(int)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithUnsignedInt:(unsigned int)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithLong:(long)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithUnsignedLong:(unsigned long)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithLongLong:(long long)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithUnsignedLongLong:(unsigned long long)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithInteger:(NSInteger)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithFloat:(float)value NS_SWIFT_UNAVAILABLE("");
+ (NSNumber *)numberWithDouble:(double)value NS_SWIFT_UNAVAILABLE("");

@property (readonly) BOOL boolValue;
@property (readonly) int intValue NS_SWIFT_NAME(int32Value);
@property (readonly) unsigned int unsignedIntValue NS_SWIFT_NAME(uint32Value);
@property (readonly) long long longLongValue NS_SWIFT_NAME(int64Value);
@property (readonly) NSInteger integerValue NS_SWIFT_NAME(intValue);
@property (readonly) NSUInteger unsignedIntegerValue NS_SWIFT_NAME(uintValue);
@property (readonly) float floatValue;
@property (readonly) double doubleValue;
@property (readonly, copy) NSString *stringValue;

/*
 * Orders the numbers by value (macOS's order). Numbers of the integer kinds (and BOOL) are compared exactly, signed
 * with unsigned too; when one of the two is a floating point number, both are compared as doubles (so 2^53+1 and 2^53.0
 * are the same), where an unsigned long long is first taken as the signed one of the same bits (as Apple does). NaN is
 * the same as NaN, and sorts after every negative number (also -0.0) and before 0.0 and every positive one.
 * Apple raises NSInvalidArgumentException for nil or an object which is not a number; this library has no exceptions
 * and answers NSOrderedSame.
 */
- (NSComparisonResult)compare:(NSNumber *)otherNumber;
/* compare: is NSOrderedSame (so NaN equals NaN, and 2^53+1 equals 2^53.0); NO for nil (Apple raises) */
- (BOOL)isEqualToNumber:(NSNumber *)number;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSNUMBER_H */
