/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSEXTRA_H
#define APEKITTEN_FOUNDATION_NSEXTRA_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSTimer.h>
#import <Foundation/NSURL.h>

typedef NSUInteger NSStringEncoding;
static const NSStringEncoding NSUTF8StringEncoding = 4;

typedef NSUInteger NSDataWritingOptions;
static const NSDataWritingOptions NSDataWritingAtomic = 1 << 0;

typedef NSUInteger NSDirectoryEnumerationOptions;
static const NSDirectoryEnumerationOptions NSDirectoryEnumerationSkipsHiddenFiles = 1 << 2;

typedef NSString *NSNibName;
typedef NSString *NSRunLoopMode;
extern NSRunLoopMode const NSDefaultRunLoopMode;
extern NSRunLoopMode const NSRunLoopCommonModes;

@interface NSNull : NSObject
+ (NSNull *)null;
@end

@interface NSSet<ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (instancetype)set;
+ (instancetype)setWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (BOOL)containsObject:(ObjectType)anObject;
- (ObjectType)anyObject;
@end

@interface NSMutableSet<ObjectType> : NSSet<ObjectType>
+ (instancetype)setWithCapacity:(NSUInteger)numItems;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (void)removeAllObjects;
@end

@interface NSOrderedSet<ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *array;
+ (instancetype)orderedSetWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (BOOL)containsObject:(ObjectType)object;
- (ObjectType)objectAtIndex:(NSUInteger)idx;
- (NSUInteger)indexOfObject:(ObjectType)object;
@end

@interface NSHashTable<ObjectType> : NSObject
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (NSHashTable<ObjectType> *)weakObjectsHashTable;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (BOOL)containsObject:(ObjectType)anObject;
- (void)removeAllObjects;
@end

@interface NSCache<KeyType, ObjectType> : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSUInteger countLimit;
@property (nonatomic, assign) NSUInteger totalCostLimit;
- (ObjectType)objectForKey:(KeyType)key;
- (void)setObject:(ObjectType)obj forKey:(KeyType)key;
- (void)setObject:(ObjectType)obj forKey:(KeyType)key cost:(NSUInteger)g;
- (void)removeObjectForKey:(KeyType)key;
- (void)removeAllObjects;
@end

@interface NSFormatter : NSObject
- (NSString *)stringForObjectValue:(id)obj;
- (BOOL)getObjectValue:(id *)obj forString:(NSString *)string errorDescription:(NSString **)error;
@end

typedef NS_ENUM(NSUInteger, NSNumberFormatterStyle) {
    NSNumberFormatterNoStyle = 0,
    NSNumberFormatterDecimalStyle = 1
};

typedef NS_ENUM(NSUInteger, NSNumberFormatterBehavior) {
    NSNumberFormatterBehaviorDefault = 0,
    NSNumberFormatterBehavior10_4 = 1040
};

@interface NSNumberFormatter : NSFormatter
@property (nonatomic, assign) NSNumberFormatterStyle numberStyle;
@property (nonatomic, assign) NSNumberFormatterBehavior formatterBehavior;
@property (nonatomic, assign) BOOL allowsFloats;
@property (nonatomic, assign) BOOL usesGroupingSeparator;
@property (nonatomic, assign) BOOL localizesFormat;
@property (nonatomic, assign) BOOL alwaysShowsDecimalSeparator;
@property (nonatomic, assign) NSUInteger minimumIntegerDigits;
@property (nonatomic, assign) NSUInteger maximumIntegerDigits;
@property (nonatomic, assign) NSUInteger maximumFractionDigits;
@property (nonatomic, strong) NSNumber *minimum;
@property (nonatomic, strong) NSNumber *maximum;
- (NSNumber *)numberFromString:(NSString *)string;
- (NSString *)stringFromNumber:(NSNumber *)number;
@end

@interface NSScanner : NSObject
@property (readonly, copy) NSString *string;
@property (nonatomic, assign) NSUInteger scanLocation;
@property (readonly, getter=isAtEnd) BOOL atEnd;
+ (instancetype)scannerWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string;
- (BOOL)scanInt:(int *)result;
- (BOOL)scanInteger:(NSInteger *)result;
- (BOOL)scanDouble:(double *)result;
- (BOOL)scanFloat:(float *)result;
- (BOOL)scanHexInt:(unsigned int *)result;
- (BOOL)scanString:(NSString *)string intoString:(NSString **)result;
@end

@interface NSCondition : NSObject
- (void)lock;
- (void)unlock;
- (void)wait;
- (void)signal;
- (void)broadcast;
@end

@interface NSRunLoop : NSObject
+ (NSRunLoop *)mainRunLoop;
+ (NSRunLoop *)currentRunLoop;
- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode;
@end

@interface NSURLRequest : NSObject
@property (readonly, strong) NSURL *URL;
@property (readonly, copy) NSString *HTTPMethod;
+ (instancetype)requestWithURL:(NSURL *)URL;
- (instancetype)initWithURL:(NSURL *)URL;
@end

@interface NSMutableURLRequest : NSURLRequest
@property (nonatomic, copy) NSString *HTTPMethod;
@end

@interface NSHTTPURLResponse : NSURLResponse
@property (readonly) NSInteger statusCode;
@property (readonly, copy) NSDictionary *allHeaderFields;
@end

#endif /* APEKITTEN_FOUNDATION_NSEXTRA_H */
