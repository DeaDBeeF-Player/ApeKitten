/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSDICTIONARY_H
#define APEKITTEN_FOUNDATION_NSDICTIONARY_H

#import <Foundation/NSObject.h>
#import <Foundation/NSArray.h>

@class NSMutableDictionary;

@interface NSDictionary<KeyType, ObjectType> : NSObject <NSFastEnumeration>

@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<KeyType> *allKeys;
@property (readonly, copy) NSArray<ObjectType> *allValues;

+ (instancetype)dictionary;
+ (instancetype)dictionaryWithObjects:(const ObjectType *)objects
                              forKeys:(const KeyType *)keys
                                count:(NSUInteger)cnt;
+ (instancetype)dictionaryWithDictionary:(NSDictionary<KeyType, ObjectType> *)dict;

- (ObjectType)objectForKey:(KeyType)aKey;
- (ObjectType)objectForKeyedSubscript:(KeyType)key;
- (NSMutableDictionary *)mutableCopy;

@end

@interface NSMutableDictionary<KeyType, ObjectType> : NSDictionary<KeyType, ObjectType>

+ (instancetype)dictionaryWithCapacity:(NSUInteger)numItems;
- (instancetype)initWithCapacity:(NSUInteger)numItems;
- (void)setObject:(ObjectType)anObject forKey:(KeyType)aKey;
- (void)setObject:(ObjectType)obj forKeyedSubscript:(KeyType)key;
- (void)removeObjectForKey:(KeyType)aKey;
- (void)removeAllObjects;

@end

#endif /* APEKITTEN_FOUNDATION_NSDICTIONARY_H */
