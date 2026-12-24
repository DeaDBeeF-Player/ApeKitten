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
#import <Foundation/NSData.h>
#import <Foundation/NSPointerFunctions.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSUInteger NSStringEncoding;
/* The encodings NSString converts; with any other, as with a text which the encoding does not have, the data and the
   string are nil. Bytes beyond ASCII are read as Latin-1 also with NSASCIIStringEncoding, as on macOS. */
static const NSStringEncoding NSASCIIStringEncoding = 1;
static const NSStringEncoding NSUTF8StringEncoding = 4;
static const NSStringEncoding NSISOLatin1StringEncoding = 5;
/* NSUnicodeStringEncoding writes a byte order mark and little endian, and reads by the mark (little endian without
   one) */
static const NSStringEncoding NSUnicodeStringEncoding = 10;
static const NSStringEncoding NSUTF16StringEncoding = 10;
static const NSStringEncoding NSUTF16BigEndianStringEncoding = 0x90000100;
static const NSStringEncoding NSUTF16LittleEndianStringEncoding = 0x94000100;
/* NSUTF32StringEncoding writes a byte order mark and little endian, and reads by the mark (big endian without one). A
   value which is no character makes the string nil. */
static const NSStringEncoding NSUTF32StringEncoding = 0x8c000100;
static const NSStringEncoding NSUTF32BigEndianStringEncoding = 0x98000100;
static const NSStringEncoding NSUTF32LittleEndianStringEncoding = 0x9c000100;
/* From the tables of the system. Bytes which the encoding does not use make the string nil. */
static const NSStringEncoding NSShiftJISStringEncoding = 8; /* with the characters of Windows (code page 932) */
static const NSStringEncoding NSISOLatin2StringEncoding = 9;
static const NSStringEncoding NSWindowsCP1251StringEncoding = 11; /* Cyrillic */
static const NSStringEncoding NSWindowsCP1252StringEncoding = 12; /* Western European */
static const NSStringEncoding NSWindowsCP1253StringEncoding = 13; /* Greek */
static const NSStringEncoding NSWindowsCP1254StringEncoding = 14; /* Turkish */
static const NSStringEncoding NSWindowsCP1250StringEncoding = 15; /* Central European */

typedef NS_OPTIONS(NSUInteger, NSDirectoryEnumerationOptions) {
    NSDirectoryEnumerationSkipsHiddenFiles = 1 << 2
} NS_SWIFT_NAME(FileManager.DirectoryEnumerationOptions);

typedef NSString *NSNibName;
typedef NSString *NSRunLoopMode NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(RunLoop.Mode);
extern NSRunLoopMode const NSDefaultRunLoopMode NS_SWIFT_NAME(default);
extern NSRunLoopMode const NSRunLoopCommonModes NS_SWIFT_NAME(common);

@interface NSNull : NSObject <NSCopying>
+ (NSNull *)null;
@end

@class NSIndexSet;

@interface NSEnumerator<__covariant ObjectType> : NSObject <NSFastEnumeration>
@property (readonly, copy) NSArray<ObjectType> *allObjects;
- (nullable ObjectType)nextObject;
@end

@interface NSSet<__covariant ObjectType> : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (instancetype)set;
+ (instancetype)setWithObject:(ObjectType)object;
/* The objects up to the first nil (the list ends with nil); equal objects once (an NSCountedSet counts them) */
+ (instancetype)setWithObjects:(ObjectType)firstObj, ... NS_REQUIRES_NIL_TERMINATION;
+ (instancetype)setWithArray:(NSArray<ObjectType> *)array;
+ (instancetype)setWithSet:(NSSet<ObjectType> *)set;
- (instancetype)initWithObjects:(ObjectType)firstObj, ... NS_REQUIRES_NIL_TERMINATION;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithSet:(NSSet<ObjectType> *)set;
- (BOOL)containsObject:(ObjectType)anObject;
/* The member which isEqual: to the object, nil when there is none */
- (nullable ObjectType)member:(ObjectType)object;
- (nullable ObjectType)anyObject;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (NSSet<ObjectType> *)setByAddingObject:(ObjectType)anObject;
- (BOOL)isSubsetOfSet:(NSSet<ObjectType> *)otherSet;
- (BOOL)intersectsSet:(NSSet<ObjectType> *)otherSet;
- (BOOL)isEqualToSet:(NSSet<ObjectType> *)otherSet;
@end

/* Key-value coding (NSKeyValueObserving.m): a set of the values of the key of its objects, nil left out; a key which
   starts with "@" is the key after it of the set itself ("@count") */
@interface NSSet<ObjectType> (NSKeyValueCoding)
- (id)valueForKey:(NSString *)key;
@end

@interface NSMutableSet<ObjectType> : NSSet<ObjectType>
+ (instancetype)setWithCapacity:(NSUInteger)numItems;
- (instancetype)initWithCapacity:(NSUInteger)numItems NS_DESIGNATED_INITIALIZER;
- (void)addObject:(ObjectType)object;
- (void)addObjectsFromArray:(NSArray<ObjectType> *)array;
- (void)removeObject:(ObjectType)object;
- (void)removeAllObjects;
- (void)unionSet:(NSSet<ObjectType> *)otherSet;
- (void)minusSet:(NSSet<ObjectType> *)otherSet;
- (void)intersectSet:(NSSet<ObjectType> *)otherSet;
- (void)setSet:(NSSet<ObjectType> *)otherSet;
@end

/*
 * A mutable set which counts how many times an object was added: addObject: of a member adds one to its count,
 * removeObject: takes one off (the object leaves the set at 0). `count` is the number of different objects. A copy
 * (copy and mutableCopy alike) is an NSCountedSet with the same counts. Two counted sets are equal when they have the
 * same objects with the same counts; a counted set and another kind of set, when they have the same objects.
 * unionSet: and minusSet: add and take off one for each object of the other set; intersectSet: removes the objects
 * which are not in the other set. The description is that of a set, "{(\n    a,\n    b\n)}", without the counts (the
 * order of the objects is that of their first addition, Apple's is by hash).
 */
@interface NSCountedSet<ObjectType> : NSMutableSet<ObjectType>
- (NSUInteger)countForObject:(ObjectType)object;
@end

/* copy gives the set itself for an immutable one; the copy of a mutable one is an immutable snapshot */
@interface NSOrderedSet<__covariant ObjectType> : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *array;
@property (nullable, nonatomic, readonly) ObjectType firstObject;
@property (nullable, nonatomic, readonly) ObjectType lastObject;
@property (readonly, copy) NSSet<ObjectType> *set;
+ (instancetype)orderedSet;
+ (instancetype)orderedSetWithObject:(ObjectType)object;
+ (instancetype)orderedSetWithArray:(NSArray<ObjectType> *)array;
/* The objects up to the first nil, equal objects once */
+ (instancetype)orderedSetWithObjects:(ObjectType)firstObj, ... NS_REQUIRES_NIL_TERMINATION;
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet<ObjectType> *)set;
- (instancetype)initWithObjects:(ObjectType)firstObj, ... NS_REQUIRES_NIL_TERMINATION;
- (instancetype)initWithArray:(NSArray<ObjectType> *)array;
- (instancetype)initWithOrderedSet:(NSOrderedSet<ObjectType> *)set;
- (BOOL)containsObject:(ObjectType)object;
- (ObjectType)objectAtIndex:(NSUInteger)idx;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)idx;
- (NSArray<ObjectType> *)objectsAtIndexes:(NSIndexSet *)indexes;
- (NSUInteger)indexOfObject:(ObjectType)object;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (NSEnumerator<ObjectType> *)reverseObjectEnumerator;
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(ObjectType obj, NSUInteger idx, BOOL *stop))predicate NS_SWIFT_NAME(indexes(ofObjectsPassingTest:));
- (NSArray<ObjectType> *)sortedArrayUsingComparator:(NSComparator)cmptr;
- (BOOL)isEqualToOrderedSet:(NSOrderedSet<ObjectType> *)other;
- (BOOL)isSubsetOfOrderedSet:(NSOrderedSet<ObjectType> *)other;
- (BOOL)intersectsOrderedSet:(NSOrderedSet<ObjectType> *)other;
/* "{(\n    a,\n    b\n)}" (the objects as their descriptions, one per line) */
- (NSString *)description;
@end

/*
 * An ordered set you can change. An object which is already a member is not added again: addObject: and
 * insertObject:atIndex: of a member do nothing, and replaceObjectAtIndex:withObject: with a member which sits at
 * another index does nothing (as macOS).
 * Out of range (Apple raises NSRangeException): indexes behind the end are ignored.
 */
@interface NSMutableOrderedSet<ObjectType> : NSOrderedSet<ObjectType>
+ (instancetype)orderedSetWithCapacity:(NSUInteger)numItems;
- (instancetype)initWithCapacity:(NSUInteger)numItems NS_DESIGNATED_INITIALIZER;
- (void)addObject:(ObjectType)object;
- (void)addObjectsFromArray:(NSArray<ObjectType> *)array;
- (void)insertObject:(ObjectType)object atIndex:(NSUInteger)idx;
- (void)insertObjects:(NSArray<ObjectType> *)objects atIndexes:(NSIndexSet *)indexes;
- (void)removeObject:(ObjectType)object;
- (void)removeObjectAtIndex:(NSUInteger)idx;
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes;
- (void)removeObjectsInRange:(NSRange)range;
- (void)removeAllObjects;
- (void)replaceObjectAtIndex:(NSUInteger)idx withObject:(ObjectType)object;
- (void)replaceObjectsInRange:(NSRange)range withObjects:(const ObjectType _Nonnull * _Nullable)objects count:(NSUInteger)count;
- (void)setObject:(ObjectType)obj atIndexedSubscript:(NSUInteger)idx;
- (void)exchangeObjectAtIndex:(NSUInteger)idx1 withObjectAtIndex:(NSUInteger)idx2;
/* The objects of the indexes move so that the first of them is at `idx` afterwards, in their order */
- (void)moveObjectsAtIndexes:(NSIndexSet *)indexes toIndex:(NSUInteger)idx;
- (void)sortUsingComparator:(NSComparator)cmptr;
/* The objects of the other set which are not members are added at the end */
- (void)unionOrderedSet:(NSOrderedSet<ObjectType> *)other;
/* Only the objects which are in the other set stay, in this set's order */
- (void)intersectOrderedSet:(NSOrderedSet<ObjectType> *)other;
- (void)minusOrderedSet:(NSOrderedSet<ObjectType> *)other;
@end

static const NSPointerFunctionsOptions NSHashTableStrongMemory = NSPointerFunctionsStrongMemory;
static const NSPointerFunctionsOptions NSHashTableCopyIn = NSPointerFunctionsCopyIn;
static const NSPointerFunctionsOptions NSHashTableObjectPointerPersonality = NSPointerFunctionsObjectPointerPersonality;
static const NSPointerFunctionsOptions NSHashTableWeakMemory = NSPointerFunctionsWeakMemory;
typedef NSUInteger NSHashTableOptions;

/* A table from weakObjectsHashTable does not retain its objects: one which goes away leaves the table. A table
   from init retains them. With options (see NSPointerFunctions.h): WeakMemory (OpaqueMemory too) is weak, anything
   else strong; ObjectPointerPersonality and the other personalities but ObjectPersonality compare by pointer;
   CopyIn puts in a copy. Unlike Apple's, `count` does not count the objects which are already gone. The order is
   the order of insertion. */
@interface NSHashTable<ObjectType> : NSObject <NSCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
@property (nullable, nonatomic, readonly) ObjectType anyObject;
@property (readonly, copy) NSSet<ObjectType> *setRepresentation;
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options capacity:(NSUInteger)initialCapacity NS_DESIGNATED_INITIALIZER;
+ (NSHashTable<ObjectType> *)hashTableWithOptions:(NSPointerFunctionsOptions)options;
+ (NSHashTable<ObjectType> *)weakObjectsHashTable;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (void)addObject:(nullable ObjectType)object;
- (void)removeObject:(nullable ObjectType)object;
- (BOOL)containsObject:(nullable ObjectType)anObject;
/* The member which matches the object (isEqual:, or the same pointer), nil when there is none */
- (nullable ObjectType)member:(nullable ObjectType)object;
- (void)removeAllObjects;
- (void)unionHashTable:(NSHashTable<ObjectType> *)other;
- (void)intersectHashTable:(NSHashTable<ObjectType> *)other;
- (void)minusHashTable:(NSHashTable<ObjectType> *)other;
- (BOOL)isSubsetOfHashTable:(NSHashTable<ObjectType> *)other;
- (BOOL)intersectsHashTable:(NSHashTable<ObjectType> *)other;
- (BOOL)isEqualToHashTable:(NSHashTable<ObjectType> *)other;
/* A table with the same options and objects; what copy and mutableCopy give */
- (id)copyWithZone:(nullable NSZone *)zone;
- (id)mutableCopyWithZone:(nullable NSZone *)zone;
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
@interface NSFormatter : NSObject <NSCopying>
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
@interface NSScanner : NSObject <NSCopying>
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
@property (class, readonly, strong) NSRunLoop *mainRunLoop;
@property (class, null_unspecified, readonly, strong) NSRunLoop *currentRunLoop;
- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode;
@end

NS_SWIFT_NAME(HTTPURLResponse)
@interface NSHTTPURLResponse : NSURLResponse
@property (readonly) NSInteger statusCode;
/* Looking up a field ignores the case of its name, here and in valueForHTTPHeaderField: */
@property (readonly, copy) NSDictionary *allHeaderFields;
- (nullable NSString *)valueForHTTPHeaderField:(NSString *)field;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSEXTRA_H */
