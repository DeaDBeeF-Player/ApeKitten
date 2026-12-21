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

NS_ASSUME_NONNULL_BEGIN

typedef NSUInteger NSStringEncoding;
static const NSStringEncoding NSUTF8StringEncoding = 4;
/* NSString converts UTF-8 (the others act as UTF-8) and the UTF-16 encodings: NSUnicodeStringEncoding writes a byte
   order mark and little endian, and reads by the mark (little endian without one) */
static const NSStringEncoding NSUnicodeStringEncoding = 10;
static const NSStringEncoding NSUTF16StringEncoding = 10;
static const NSStringEncoding NSUTF16BigEndianStringEncoding = 0x90000100;
static const NSStringEncoding NSUTF16LittleEndianStringEncoding = 0x94000100;

typedef NS_OPTIONS(NSUInteger, NSDataWritingOptions) {
    NSDataWritingAtomic NS_SWIFT_NAME(atomic) = 1 << 0
} NS_SWIFT_NAME(NSData.WritingOptions);

typedef NS_OPTIONS(NSUInteger, NSDirectoryEnumerationOptions) {
    NSDirectoryEnumerationSkipsHiddenFiles = 1 << 2
} NS_SWIFT_NAME(FileManager.DirectoryEnumerationOptions);

typedef NSString *NSNibName;
typedef NSString *NSRunLoopMode NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(RunLoop.Mode);
extern NSRunLoopMode const NSDefaultRunLoopMode NS_SWIFT_NAME(default);
extern NSRunLoopMode const NSRunLoopCommonModes NS_SWIFT_NAME(common);

@interface NSNull : NSObject
+ (NSNull *)null;
@end

@interface NSSet<__covariant ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (instancetype)set;
+ (instancetype)setWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (BOOL)containsObject:(ObjectType)anObject;
- (nullable ObjectType)anyObject;
- (BOOL)isEqualToSet:(NSSet<ObjectType> *)otherSet;
@end

@interface NSMutableSet<ObjectType> : NSSet<ObjectType>
+ (instancetype)setWithCapacity:(NSUInteger)numItems;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (void)removeAllObjects;
@end

@interface NSOrderedSet<__covariant ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *array;
+ (instancetype)orderedSetWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (BOOL)containsObject:(ObjectType)object;
- (ObjectType)objectAtIndex:(NSUInteger)idx;
- (NSUInteger)indexOfObject:(ObjectType)object;
- (BOOL)isEqualToOrderedSet:(NSOrderedSet<ObjectType> *)other;
@end

@interface NSEnumerator<__covariant ObjectType> : NSObject <NSFastEnumeration>
@property (readonly, copy) NSArray<ObjectType> *allObjects;
- (nullable ObjectType)nextObject;
@end

/* A table from weakObjectsHashTable does not retain its objects: one which goes away leaves the table. A table
   from init retains them. */
@interface NSHashTable<ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (NSHashTable<ObjectType> *)weakObjectsHashTable;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (void)addObject:(nullable ObjectType)object;
- (void)removeObject:(nullable ObjectType)object;
- (BOOL)containsObject:(nullable ObjectType)anObject;
- (void)removeAllObjects;
@end

@interface NSCache<KeyType, ObjectType> : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSUInteger countLimit;
@property (nonatomic, assign) NSUInteger totalCostLimit;
- (nullable ObjectType)objectForKey:(KeyType)key;
- (void)setObject:(ObjectType)obj forKey:(KeyType)key;
- (void)setObject:(ObjectType)obj forKey:(KeyType)key cost:(NSUInteger)g;
- (void)removeObjectForKey:(KeyType)key;
- (void)removeAllObjects;
@end

NS_SWIFT_NAME(Formatter)
@interface NSFormatter : NSObject
- (nullable NSString *)stringForObjectValue:(nullable id)obj;
- (nullable NSString *)editingStringForObjectValue:(id)obj;
- (BOOL)getObjectValue:(id _Nullable * _Nullable)obj forString:(NSString *)string errorDescription:(NSString * _Nullable * _Nullable)error;
@end

typedef NS_ENUM(NSUInteger, NSNumberFormatterStyle) {
    NSNumberFormatterNoStyle NS_SWIFT_NAME(none) = 0,
    NSNumberFormatterDecimalStyle NS_SWIFT_NAME(decimal) = 1
} NS_SWIFT_NAME(NumberFormatter.Style);

typedef NS_ENUM(NSUInteger, NSNumberFormatterBehavior) {
    NSNumberFormatterBehaviorDefault NS_SWIFT_NAME(default) = 0,
    NSNumberFormatterBehavior10_4 = 1040
} NS_SWIFT_NAME(NumberFormatter.Behavior);

NS_SWIFT_NAME(NumberFormatter)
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
@property (nullable, nonatomic, strong) NSNumber *minimum;
@property (nullable, nonatomic, strong) NSNumber *maximum;
- (nullable NSNumber *)numberFromString:(NSString *)string;
- (nullable NSString *)stringFromNumber:(NSNumber *)number;
@end

NS_SWIFT_NAME(Scanner)
@interface NSScanner : NSObject
@property (readonly, copy) NSString *string;
@property (nonatomic, assign) NSUInteger scanLocation;
@property (readonly, getter=isAtEnd) BOOL atEnd;
+ (instancetype)scannerWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string NS_DESIGNATED_INITIALIZER;
- (BOOL)scanInt:(nullable int *)result NS_SWIFT_NAME(scanInt32(_:));
- (BOOL)scanInteger:(nullable NSInteger *)result NS_SWIFT_NAME(scanInt(_:));
- (BOOL)scanDouble:(nullable double *)result;
- (BOOL)scanFloat:(nullable float *)result;
- (BOOL)scanHexInt:(nullable unsigned int *)result NS_SWIFT_NAME(scanHexInt32(_:));
- (BOOL)scanString:(NSString *)string intoString:(NSString * _Nullable * _Nullable)result;
@end

@interface NSCondition : NSObject
- (void)lock;
- (void)unlock;
- (void)wait;
- (void)signal;
- (void)broadcast;
@end

NS_SWIFT_NAME(RunLoop)
@interface NSRunLoop : NSObject
+ (NSRunLoop *)mainRunLoop;
+ (null_unspecified NSRunLoop *)currentRunLoop;
- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode;
@end

@interface NSURLRequest : NSObject
@property (nullable, readonly, strong) NSURL *URL;
@property (nullable, readonly, copy) NSString *HTTPMethod;
+ (instancetype)requestWithURL:(NSURL *)URL;
- (instancetype)initWithURL:(NSURL *)URL;
@end

@interface NSMutableURLRequest : NSURLRequest
@property (nonatomic, copy) NSString *HTTPMethod;
@end

NS_SWIFT_NAME(HTTPURLResponse)
@interface NSHTTPURLResponse : NSURLResponse
@property (readonly) NSInteger statusCode;
@property (readonly, copy) NSDictionary *allHeaderFields;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSEXTRA_H */
