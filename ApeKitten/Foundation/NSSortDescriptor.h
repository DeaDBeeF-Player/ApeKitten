/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSSORTDESCRIPTOR_H
#define APEKITTEN_FOUNDATION_NSSORTDESCRIPTOR_H

#import <Foundation/NSObject.h>
#import <Foundation/NSArray.h>

NS_ASSUME_NONNULL_BEGIN

@class NSString;

/*
 * The order of two objects by the value of a key path of each (valueForKeyPath:; the object itself for a nil key),
 * compared with a selector (compare: when none is given) or a comparator, ascending or descending. As Apple's, a nil
 * or NSNull value comes before any other (the comparator and the selector are not called for it), two of them are the
 * same. Immutable: a copy is the same object. Not archived (no NSSecureCoding).
 */
@interface NSSortDescriptor : NSObject

+ (instancetype)sortDescriptorWithKey:(nullable NSString *)key ascending:(BOOL)ascending;
+ (instancetype)sortDescriptorWithKey:(nullable NSString *)key ascending:(BOOL)ascending selector:(nullable SEL)selector;
+ (instancetype)sortDescriptorWithKey:(nullable NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)cmptr;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending selector:(nullable SEL)selector;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)cmptr;

@property (nullable, readonly, copy) NSString *key;
@property (readonly) BOOL ascending;
/* NULL for a descriptor made with a comparator */
@property (nullable, readonly) SEL selector;
/* The comparator it was made with (as it is: the order of a descending descriptor is not reversed in it); nil for
   a descriptor made with a selector */
@property (nullable, readonly) NSComparator comparator;
@property (readonly, strong) id reversedSortDescriptor;

- (NSComparisonResult)compareObject:(id)object1 toObject:(id)object2;

@end

@interface NSArray<ObjectType> (NSSortDescriptorSorting)
/* A stable sort by the first descriptor, the next one for objects which it finds the same, and so on */
- (NSArray<ObjectType> *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end

@interface NSMutableArray<ObjectType> (NSSortDescriptorSorting)
- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSSORTDESCRIPTOR_H */
