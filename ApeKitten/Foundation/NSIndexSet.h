/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSINDEXSET_H
#define APEKITTEN_FOUNDATION_NSINDEXSET_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSIndexSet : NSObject <NSCopying, NSMutableCopying>

@property (readonly) NSUInteger count;
@property (readonly) NSUInteger firstIndex;
@property (readonly) NSUInteger lastIndex;

+ (instancetype)indexSet;
+ (instancetype)indexSetWithIndex:(NSUInteger)value;
+ (instancetype)indexSetWithIndexesInRange:(NSRange)range;
- (instancetype)initWithIndex:(NSUInteger)value;

- (BOOL)containsIndex:(NSUInteger)value;
- (NSUInteger)indexGreaterThanIndex:(NSUInteger)value;
- (void)enumerateIndexesUsingBlock:(void (^)(NSUInteger idx, BOOL *stop))block;
- (BOOL)isEqualToIndexSet:(NSIndexSet *)indexSet;
/* How many of the indexes lie in the range */
- (NSUInteger)countOfIndexesInRange:(NSRange)range;

@end

@interface NSMutableIndexSet : NSIndexSet

- (void)addIndex:(NSUInteger)value;
- (void)addIndexes:(NSIndexSet *)indexSet;
- (void)addIndexesInRange:(NSRange)range;
- (void)removeIndex:(NSUInteger)value;
- (void)removeIndexes:(NSIndexSet *)indexSet;
- (void)removeIndexesInRange:(NSRange)range;
- (void)removeAllIndexes;
/* Moves every index which is not less than `index` by `delta` (negative: toward 0; indexes which would go below `index`
   - for a negative delta, those in [index + delta, index) - are removed first) */
- (void)shiftIndexesStartingAtIndex:(NSUInteger)index by:(NSInteger)delta;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSINDEXSET_H */
