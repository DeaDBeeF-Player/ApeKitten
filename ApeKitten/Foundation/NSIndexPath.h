/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSINDEXPATH_H
#define APEKITTEN_FOUNDATION_NSINDEXPATH_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

/*
 * A path of indexes, for example of an item in a tree: {1, 2, 3}. Immutable, so `copy` is the object itself. Two paths
 * are equal when they have the same indexes. Not Apple's: equal paths are not the same object.
 */
@interface NSIndexPath : NSObject <NSCopying>

@property (readonly) NSUInteger length;

+ (instancetype)indexPathWithIndex:(NSUInteger)index;
+ (instancetype)indexPathWithIndexes:(nullable const NSUInteger *)indexes length:(NSUInteger)length;
- (instancetype)init NS_DESIGNATED_INITIALIZER; /* the empty path */
- (instancetype)initWithIndex:(NSUInteger)index;
- (instancetype)initWithIndexes:(nullable const NSUInteger *)indexes length:(NSUInteger)length NS_DESIGNATED_INITIALIZER;

- (NSIndexPath *)indexPathByAddingIndex:(NSUInteger)index;
- (NSIndexPath *)indexPathByRemovingLastIndex;
/* NSNotFound for a position which is not in the path (Apple raises nothing here either) */
- (NSUInteger)indexAtPosition:(NSUInteger)position;
/* Copies the indexes of the range (clamped to the path) */
- (void)getIndexes:(NSUInteger *)indexes range:(NSRange)positionRange;
/* The first index which differs decides; a path which is a prefix of another is the smaller */
- (NSComparisonResult)compare:(NSIndexPath *)otherObject;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSINDEXPATH_H */
