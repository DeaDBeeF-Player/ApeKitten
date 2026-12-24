/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSPOINTERARRAY_H
#define APEKITTEN_FOUNDATION_NSPOINTERARRAY_H

#import <Foundation/NSObject.h>
#import <Foundation/NSPointerFunctions.h>

NS_ASSUME_NONNULL_BEGIN

@class NSArray;

/*
 * An array of pointers (objects or not) which may hold NULL, and whose count may be set. See NSPointerFunctions.h for
 * the options. With WeakMemory an object which goes away turns into NULL in its place (the count stays, `compact`
 * removes the NULLs; unlike Apple's, compact does that for the NULLs of weak entries too). Out of range indexes do
 * nothing (Apple raises): pointerAtIndex: gives NULL, the edits are ignored.
 */
@interface NSPointerArray : NSObject <NSCopying, NSFastEnumeration>

- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options NS_DESIGNATED_INITIALIZER;
+ (NSPointerArray *)pointerArrayWithOptions:(NSPointerFunctionsOptions)options;
+ (NSPointerArray *)strongObjectsPointerArray;
+ (NSPointerArray *)weakObjectsPointerArray;

/* The number of entries, NULL ones too. A larger count adds NULLs at the end, a smaller one cuts. */
@property NSUInteger count;
@property (readonly, copy) NSArray *allObjects; /* the entries which are not NULL, as objects */

- (nullable void *)pointerAtIndex:(NSUInteger)index;
- (void)addPointer:(nullable void *)pointer;
- (void)removePointerAtIndex:(NSUInteger)index;
- (void)insertPointer:(nullable void *)item atIndex:(NSUInteger)index;
- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(nullable void *)item;
- (void)compact;

/* An array with the same options and entries (for objects only, as Apple's); what copy gives */
- (id)copyWithZone:(nullable NSZone *)zone;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSPOINTERARRAY_H */
