/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSMAPTABLE_H
#define APEKITTEN_FOUNDATION_NSMAPTABLE_H

#import <Foundation/NSObject.h>
#import <Foundation/NSPointerFunctions.h>

NS_ASSUME_NONNULL_BEGIN

@class NSArray;
@class NSDictionary;
@class NSEnumerator;

static const NSPointerFunctionsOptions NSMapTableStrongMemory = NSPointerFunctionsStrongMemory;
static const NSPointerFunctionsOptions NSMapTableCopyIn = NSPointerFunctionsCopyIn;
static const NSPointerFunctionsOptions NSMapTableObjectPointerPersonality = NSPointerFunctionsObjectPointerPersonality;
static const NSPointerFunctionsOptions NSMapTableWeakMemory = NSPointerFunctionsWeakMemory;
typedef NSUInteger NSMapTableOptions;

/*
 * A dictionary whose keys and values may be held weakly (an entry goes when its key or value goes away), compared by
 * pointer, or copied in. See NSPointerFunctions.h for the options. Not thread safe (reads from several threads at once
 * are fine as long as nothing is added or removed). Unlike Apple's, `count` does not count the entries whose object is
 * already gone. The order of the enumerators is the order of insertion (Apple's is by hash).
 */
@interface NSMapTable<KeyType, ObjectType> : NSObject <NSCopying, NSFastEnumeration>

- (instancetype)initWithKeyOptions:(NSPointerFunctionsOptions)keyOptions valueOptions:(NSPointerFunctionsOptions)valueOptions capacity:(NSUInteger)initialCapacity NS_DESIGNATED_INITIALIZER;
+ (NSMapTable<KeyType, ObjectType> *)mapTableWithKeyOptions:(NSPointerFunctionsOptions)keyOptions valueOptions:(NSPointerFunctionsOptions)valueOptions;
+ (NSMapTable<KeyType, ObjectType> *)strongToStrongObjectsMapTable;
+ (NSMapTable<KeyType, ObjectType> *)weakToStrongObjectsMapTable;
+ (NSMapTable<KeyType, ObjectType> *)strongToWeakObjectsMapTable;
+ (NSMapTable<KeyType, ObjectType> *)weakToWeakObjectsMapTable;

@property (readonly) NSUInteger count;

- (nullable ObjectType)objectForKey:(nullable KeyType)aKey;
- (void)removeObjectForKey:(nullable KeyType)aKey;
/* Nothing happens for a nil key or a nil object (as on macOS) */
- (void)setObject:(nullable ObjectType)anObject forKey:(nullable KeyType)aKey;
/* The keys and the objects as they are at the call; the enumerators do not change when the table does */
- (NSEnumerator<KeyType> *)keyEnumerator;
- (nullable NSEnumerator<ObjectType> *)objectEnumerator;
- (void)removeAllObjects;
/* A dictionary with the entries (the keys are copied, so they must be NSCopying) */
- (NSDictionary<KeyType, ObjectType> *)dictionaryRepresentation;

/* A map table with the same options and entries; what copy and mutableCopy give */
- (id)copyWithZone:(nullable NSZone *)zone;
- (id)mutableCopyWithZone:(nullable NSZone *)zone;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSMAPTABLE_H */
