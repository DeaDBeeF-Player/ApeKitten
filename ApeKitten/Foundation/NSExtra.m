/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <stdarg.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <math.h>
#import "_CRPlatform.h"
#import "_CRUtf.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The enumerator over a snapshot, below */
@interface NSEnumerator (CRSnapshotUse)
- (instancetype)initWithSnapshot:(NSArray *)array;
@end

NSRunLoopMode const NSDefaultRunLoopMode = @"NSDefaultRunLoopMode";
NSRunLoopMode const NSRunLoopCommonModes = @"NSRunLoopCommonModes";

/* --- NSNull --- */

@implementation NSNull

+ (NSNull *)null {
    static NSNull *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSNull alloc] init];
    });
    return shared;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

/* (Apple's) */
- (NSString *)description {
    return @"<null>";
}

@end

/* (NSCollections.m) */
@interface NSObject (CRCollectionDescription)
- (NSString *)_cr_descriptionInCollectionAtLevel:(NSUInteger)level;
@end

/* "{(\n    a,\n    b\n)}": the objects one to a line, written as in the description of an array; the description of a
   set and of an ordered set, each line `level` times indented. As Apple's, a set right in a set is laid out one level
   further in (in an array or a dictionary a set is a quoted string). */
static NSString *_cr_ordered_description(NSArray *objects, NSUInteger level) {
    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger i = 0; i < level; i++) [indent appendString:@"    "];
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@{(\n", indent];
    for (NSUInteger i = 0; i < objects.count; i++) {
        id object = objects[i];
        NSString *item;
        if ([object isKindOfClass:[NSSet class]]) {
            item = _cr_ordered_description([(NSSet *)object allObjects], level + 1);
        } else if ([object isKindOfClass:[NSOrderedSet class]]) {
            item = _cr_ordered_description([(NSOrderedSet *)object array], level + 1);
        } else {
            item = [object _cr_descriptionInCollectionAtLevel:level + 1];
        }
        [text appendFormat:@"%@    %@%@\n", indent, item, i + 1 < objects.count ? @"," : @""];
    }
    [text appendFormat:@"%@)}", indent];
    return text;
}

/* The objects of a nil terminated argument list (up to the first nil) */
static NSArray *_cr_objects_of_list(id first, va_list args) {
    NSMutableArray *list = [NSMutableArray array];
    for (id obj = first; obj; obj = va_arg(args, id)) {
        [list addObject:obj];
    }
    return list;
}

/* --- NSSet & NSMutableSet --- */

@implementation NSSet {
@protected
    NSMutableArray *_storage;
}

+ (instancetype)setWithObjects:(id)firstObj, ... {
    va_list args;
    va_start(args, firstObj);
    NSArray *list = _cr_objects_of_list(firstObj, args);
    va_end(args);
    return [[self alloc] initWithArray:list];
}

- (instancetype)initWithObjects:(id)firstObj, ... {
    va_list args;
    va_start(args, firstObj);
    NSArray *list = _cr_objects_of_list(firstObj, args);
    va_end(args);
    return [self initWithArray:list];
}

+ (instancetype)set {
    return [[self alloc] initWithArray:@[]];
}

+ (instancetype)setWithArray:(NSArray *)array {
    return [[self alloc] initWithArray:array];
}

+ (instancetype)setWithObject:(id)object {
    return [[self alloc] initWithArray:object ? @[ object ] : @[]];
}

+ (instancetype)setWithSet:(NSSet *)set {
    return [[self alloc] initWithSet:set];
}

- (instancetype)initWithSet:(NSSet *)set {
    return [self initWithArray:set ? set->_storage : @[]];
}

- (instancetype)init {
    return [self initWithArray:@[]];
}

- (instancetype)initWithArray:(NSArray *)array {
    self = [super init];
    if (self) {
        _storage = [NSMutableArray array];
        for (id obj in array) {
            if (![_storage containsObject:obj]) {
                [_storage addObject:obj];
            }
        }
    }
    return self;
}

- (NSUInteger)count { return _storage.count; }
- (NSArray *)allObjects { return [_storage copy]; }
- (BOOL)containsObject:(id)anObject { return anObject && [_storage containsObject:anObject]; }
- (id)anyObject { return _storage.count > 0 ? _storage[0] : nil; }

- (id)member:(id)object {
    if (!object) return nil;
    NSUInteger i = [_storage indexOfObject:object];
    return i == NSNotFound ? nil : _storage[i];
}

- (NSString *)description {
    return _cr_ordered_description(_storage, 0);
}

- (NSEnumerator *)objectEnumerator {
    return [[NSEnumerator alloc] initWithSnapshot:[NSArray arrayWithArray:_storage]];
}

- (NSSet *)setByAddingObject:(id)anObject {
    NSMutableArray *all = [NSMutableArray arrayWithArray:_storage];
    if (anObject) [all addObject:anObject];
    return [NSSet setWithArray:all];
}

- (BOOL)isSubsetOfSet:(NSSet *)otherSet {
    for (id object in _storage) {
        if (![otherSet containsObject:object]) return NO;
    }
    return YES;
}

- (BOOL)intersectsSet:(NSSet *)otherSet {
    for (id object in _storage) {
        if ([otherSet containsObject:object]) return YES;
    }
    return NO;
}

- (BOOL)isEqualToSet:(NSSet *)other {
    if (self == other) return YES;
    if (!other || _storage.count != other->_storage.count) return NO;
    for (id object in _storage) {
        if (![other containsObject:object]) return NO;
    }
    return YES;
}

/* As in Foundation: sets with equal members are equal, mutable or not, and the hash is the count */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSSet class]]) return NO;
    return [self isEqualToSet:object];
}

- (NSUInteger)hash { return _storage.count; }

/* An immutable set is its own copy, of a mutable one the copy is an immutable snapshot */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (![self isKindOfClass:[NSMutableSet class]]) return self;
    return [NSSet setWithArray:_storage];
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [NSMutableSet setWithArray:_storage];
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    return [_storage countByEnumeratingWithState:state objects:buffer count:len];
}

@end

@implementation NSMutableSet

+ (instancetype)setWithCapacity:(NSUInteger)numItems {
    (void)numItems;
    return [[self alloc] init];
}

- (void)addObject:(id)object {
    if (object && ![_storage containsObject:object]) {
        [_storage addObject:object];
    }
}

- (void)removeObject:(id)object {
    if (object) [_storage removeObject:object];
}

- (void)removeAllObjects {
    [_storage removeAllObjects];
}

- (instancetype)initWithCapacity:(NSUInteger)numItems {
    (void)numItems;
    return [self init];
}

- (void)addObjectsFromArray:(NSArray *)array {
    for (id object in array) [self addObject:object];
}

- (void)unionSet:(NSSet *)otherSet {
    for (id object in otherSet.allObjects) [self addObject:object];
}

/* (an NSCountedSet takes one off for each) */
- (void)minusSet:(NSSet *)otherSet {
    for (id object in otherSet.allObjects) [self removeObject:object];
}

- (void)intersectSet:(NSSet *)otherSet {
    for (id object in self.allObjects) {
        if (![otherSet containsObject:object]) {
            while ([self containsObject:object]) [self removeObject:object];
        }
    }
}

- (void)setSet:(NSSet *)otherSet {
    NSArray *objects = otherSet.allObjects; /* (the other set may be this one) */
    [self removeAllObjects];
    for (id object in objects) [self addObject:object];
}

@end

/* --- NSCountedSet --- */

@implementation NSCountedSet {
    NSMutableArray *_counts; /* NSNumber for each object of _storage */
}

- (instancetype)initWithArray:(NSArray *)array {
    self = [super initWithArray:@[]];
    if (self) {
        _counts = [NSMutableArray array];
        for (id object in array) [self addObject:object];
    }
    return self;
}

- (NSUInteger)countForObject:(id)object {
    NSUInteger i = object ? [_storage indexOfObject:object] : NSNotFound;
    return i == NSNotFound ? 0 : [_counts[i] unsignedIntegerValue];
}

- (void)addObject:(id)object {
    if (!object) return;
    NSUInteger i = [_storage indexOfObject:object];
    if (i == NSNotFound) {
        [_storage addObject:object];
        [_counts addObject:[NSNumber numberWithUnsignedInteger:1]];
    } else {
        _counts[i] = [NSNumber numberWithUnsignedInteger:[_counts[i] unsignedIntegerValue] + 1];
    }
}

- (void)removeObject:(id)object {
    NSUInteger i = object ? [_storage indexOfObject:object] : NSNotFound;
    if (i == NSNotFound) return;
    NSUInteger count = [_counts[i] unsignedIntegerValue];
    if (count > 1) {
        _counts[i] = [NSNumber numberWithUnsignedInteger:count - 1];
    } else {
        [_storage removeObjectAtIndex:i];
        [_counts removeObjectAtIndex:i];
    }
}

- (void)removeAllObjects {
    [_storage removeAllObjects];
    [_counts removeAllObjects];
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSCountedSet class]]) return [super isEqual:object];
    NSCountedSet *other = object;
    if (_storage.count != other->_storage.count) return NO;
    for (id member in _storage) {
        if ([self countForObject:member] != [other countForObject:member]) return NO;
    }
    return YES;
}

/* A counted set is mutable: copy and mutableCopy are both an NSCountedSet with the same counts */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSCountedSet *set = [[NSCountedSet alloc] init];
    set->_storage = [_storage mutableCopy];
    set->_counts = [_counts mutableCopy];
    return set;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

@end

/* --- NSOrderedSet --- */

@implementation NSOrderedSet {
@protected
    NSMutableArray *_storage;
}

+ (instancetype)orderedSetWithObjects:(id)firstObj, ... {
    va_list args;
    va_start(args, firstObj);
    NSArray *list = _cr_objects_of_list(firstObj, args);
    va_end(args);
    return [[self alloc] initWithArray:list];
}

- (instancetype)initWithObjects:(id)firstObj, ... {
    va_list args;
    va_start(args, firstObj);
    NSArray *list = _cr_objects_of_list(firstObj, args);
    va_end(args);
    return [self initWithArray:list];
}

+ (instancetype)orderedSet {
    return [[self alloc] initWithArray:@[]];
}

+ (instancetype)orderedSetWithObject:(id)object {
    return [[self alloc] initWithArray:object ? @[ object ] : @[]];
}

+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set {
    return [[self alloc] initWithOrderedSet:set];
}

- (instancetype)init {
    return [self initWithArray:@[]];
}

- (instancetype)initWithOrderedSet:(NSOrderedSet *)set {
    return [self initWithArray:set ? set->_storage : @[]];
}

- (id)firstObject { return _storage.firstObject; }
- (id)lastObject { return _storage.lastObject; }
- (NSSet *)set { return [NSSet setWithArray:_storage]; }
- (id)objectAtIndexedSubscript:(NSUInteger)idx { return [_storage objectAtIndex:idx]; }

- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes {
    NSMutableArray *objects = [NSMutableArray array];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        (void)stop;
        if (idx < self->_storage.count) [objects addObject:self->_storage[idx]];
    }];
    return objects;
}

- (NSEnumerator *)objectEnumerator {
    return [_storage objectEnumerator];
}

- (NSEnumerator *)reverseObjectEnumerator {
    return [_storage reverseObjectEnumerator];
}

- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    return [_storage indexesOfObjectsPassingTest:predicate];
}

- (NSArray *)sortedArrayUsingComparator:(NSComparator)cmptr {
    return [_storage sortedArrayUsingComparator:cmptr];
}

- (BOOL)isSubsetOfOrderedSet:(NSOrderedSet *)other {
    for (id object in _storage) {
        if (![other containsObject:object]) return NO;
    }
    return YES;
}

- (BOOL)intersectsOrderedSet:(NSOrderedSet *)other {
    for (id object in _storage) {
        if ([other containsObject:object]) return YES;
    }
    return NO;
}

- (NSString *)description {
    return _cr_ordered_description(_storage, 0);
}

+ (instancetype)orderedSetWithArray:(NSArray *)array {
    return [[self alloc] initWithArray:array];
}

- (instancetype)initWithArray:(NSArray *)array {
    self = [super init];
    if (self) {
        _storage = [NSMutableArray array];
        for (id obj in array) {
            if (![_storage containsObject:obj]) {
                [_storage addObject:obj];
            }
        }
    }
    return self;
}

- (NSUInteger)count { return _storage.count; }
- (NSArray *)array { return [_storage copy]; }
- (BOOL)containsObject:(id)object { return object && [_storage containsObject:object]; }
- (id)objectAtIndex:(NSUInteger)idx { return [_storage objectAtIndex:idx]; }
- (NSUInteger)indexOfObject:(id)object { return [_storage indexOfObject:object]; }

- (BOOL)isEqualToOrderedSet:(NSOrderedSet *)other {
    if (self == other) return YES;
    return other && [_storage isEqualToArray:other->_storage];
}

/* As in Foundation: the same members in the same order are equal; the hash is the count */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSOrderedSet class]]) return NO;
    return [self isEqualToOrderedSet:object];
}

- (NSUInteger)hash { return _storage.count; }

/* An immutable set is its own copy, of a mutable one the copy is an immutable snapshot */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (![self isKindOfClass:[NSMutableOrderedSet class]]) return self;
    return [[NSOrderedSet alloc] initWithArray:_storage];
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [[NSMutableOrderedSet alloc] initWithArray:_storage];
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    return [_storage countByEnumeratingWithState:state objects:buffer count:len];
}

@end

/* --- NSMutableOrderedSet --- */

@implementation NSMutableOrderedSet

+ (instancetype)orderedSetWithCapacity:(NSUInteger)numItems {
    return [[self alloc] initWithCapacity:numItems];
}

- (instancetype)initWithCapacity:(NSUInteger)numItems {
    (void)numItems;
    return [self init];
}

- (void)addObject:(id)object {
    if (object && ![_storage containsObject:object]) [_storage addObject:object];
}

- (void)addObjectsFromArray:(NSArray *)array {
    for (id object in array) [self addObject:object];
}

- (void)insertObject:(id)object atIndex:(NSUInteger)idx {
    if (!object || idx > _storage.count || [_storage containsObject:object]) return;
    [_storage insertObject:object atIndex:idx];
}

- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes {
    __block NSUInteger n = 0;
    [indexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (n >= objects.count) {
            *stop = YES;
            return;
        }
        [self insertObject:objects[n++] atIndex:idx];
    }];
}

- (void)removeObject:(id)object {
    if (object) [_storage removeObject:object];
}

- (void)removeObjectAtIndex:(NSUInteger)idx {
    if (idx < _storage.count) [_storage removeObjectAtIndex:idx];
}

- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    [_storage removeObjectsAtIndexes:indexes];
}

- (void)removeObjectsInRange:(NSRange)range {
    if (range.location >= _storage.count) return;
    if (range.length > _storage.count - range.location) range.length = _storage.count - range.location;
    [_storage removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:range]];
}

- (void)removeAllObjects {
    [_storage removeAllObjects];
}

- (void)replaceObjectAtIndex:(NSUInteger)idx withObject:(id)object {
    if (!object || idx >= _storage.count || [_storage containsObject:object]) return;
    _storage[idx] = object;
}

- (void)replaceObjectsInRange:(NSRange)range withObjects:(const id *)objects count:(NSUInteger)count {
    if (range.location > _storage.count) return;
    [self removeObjectsInRange:range];
    NSUInteger at = range.location;
    for (NSUInteger i = 0; objects && i < count; i++) {
        if (objects[i] && ![_storage containsObject:objects[i]]) [_storage insertObject:objects[i] atIndex:at++];
    }
}

- (void)setObject:(id)obj atIndexedSubscript:(NSUInteger)idx {
    if (idx == _storage.count) [self addObject:obj];
    else [self replaceObjectAtIndex:idx withObject:obj];
}

- (void)exchangeObjectAtIndex:(NSUInteger)idx1 withObjectAtIndex:(NSUInteger)idx2 {
    if (idx1 >= _storage.count || idx2 >= _storage.count || idx1 == idx2) return;
    id first = _storage[idx1];
    _storage[idx1] = _storage[idx2];
    _storage[idx2] = first;
}

- (void)moveObjectsAtIndexes:(NSIndexSet *)indexes toIndex:(NSUInteger)idx {
    NSArray *moved = [self objectsAtIndexes:indexes];
    [_storage removeObjectsAtIndexes:indexes];
    if (idx > _storage.count) idx = _storage.count;
    for (id object in moved) [_storage insertObject:object atIndex:idx++];
}

- (void)sortUsingComparator:(NSComparator)cmptr {
    NSArray *sorted = [_storage sortedArrayUsingComparator:cmptr];
    [_storage removeAllObjects];
    [_storage addObjectsFromArray:sorted];
}

- (void)unionOrderedSet:(NSOrderedSet *)other {
    for (id object in [NSArray arrayWithArray:other->_storage]) [self addObject:object];
}

- (void)intersectOrderedSet:(NSOrderedSet *)other {
    for (id object in [NSArray arrayWithArray:_storage]) {
        if (![other containsObject:object]) [_storage removeObject:object];
    }
}

- (void)minusOrderedSet:(NSOrderedSet *)other {
    for (id object in [NSArray arrayWithArray:other->_storage]) [_storage removeObject:object];
}

@end

/* --- NSEnumerator --- */

@interface NSEnumerator ()
- (instancetype)initWithSnapshot:(NSArray *)array;
@end

@implementation NSEnumerator {
    NSArray *_objects;
    NSUInteger _index;
    unsigned long _mutations;
}

- (instancetype)initWithSnapshot:(NSArray *)array {
    self = [super init];
    if (self) {
        _objects = array;
    }
    return self;
}

- (id)nextObject {
    return _index < _objects.count ? _objects[_index++] : nil;
}

- (NSArray *)allObjects {
    NSArray *rest = [_objects subarrayWithRange:NSMakeRange(_index, _objects.count - _index)];
    _index = _objects.count;
    return rest;
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    NSUInteger copied = 0;
    while (_index < _objects.count && copied < len) {
        buffer[copied++] = _objects[_index++];
    }
    state->itemsPtr = buffer;
    state->mutationsPtr = &_mutations;
    return copied;
}

@end

/* --- NSHashTable --- */

/* A slot of a table. The runtime sets _object to nil when the object goes away, which in a strong table cannot
   happen while the slot holds it. */
@interface CRHashSlot : NSObject {
@public
    __weak id _object;
    id _retained;
}
@end

@implementation CRHashSlot
@end

/* Reading methods do not change the slots (they may be called from several threads at once, as long as nothing is
   added or removed): the slots of objects which are gone are only dropped when an object is added. */
@implementation NSHashTable {
    NSMutableArray *_slots;
    BOOL _weak;
    BOOL _pointerCompare; /* objects are the same when the pointers are, not by isEqual: */
    BOOL _copyIn;
    NSPointerFunctionsOptions _options;
    unsigned long _mutations; /* additions and removals by the program, not objects going away */
}

+ (NSHashTable *)weakObjectsHashTable {
    NSHashTable *table = [[self alloc] init];
    table->_weak = YES;
    table->_options = NSPointerFunctionsWeakMemory;
    return table;
}

+ (NSHashTable *)hashTableWithOptions:(NSPointerFunctionsOptions)options {
    return [[self alloc] initWithOptions:options capacity:0];
}

- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options capacity:(NSUInteger)initialCapacity {
    (void)initialCapacity;
    self = [self init];
    if (self) {
        NSUInteger memory = options & 0xFF;
        _options = options;
        _weak = memory == NSPointerFunctionsZeroingWeakMemory || memory == NSPointerFunctionsWeakMemory ||
                memory == NSPointerFunctionsOpaqueMemory;
        _pointerCompare = (options & 0xFF00) != NSPointerFunctionsObjectPersonality;
        _copyIn = (options & NSPointerFunctionsCopyIn) != 0;
    }
    return self;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _slots = [NSMutableArray array];
    }
    return self;
}

/* Drop the slots of objects which are gone */
- (void)cr_compact {
    for (NSUInteger i = _slots.count; i > 0; i--) {
        CRHashSlot *slot = _slots[i - 1];
        if (!slot->_object) {
            [_slots removeObjectAtIndex:i - 1];
        }
    }
}

- (NSUInteger)cr_indexOfObject:(id)anObject {
    for (NSUInteger i = 0; anObject && i < _slots.count; i++) {
        CRHashSlot *slot = _slots[i];
        id object = slot->_object;
        if (object && (object == anObject || (!_pointerCompare && [object isEqual:anObject]))) {
            return i;
        }
    }
    return NSNotFound;
}

- (NSUInteger)count {
    NSUInteger count = 0;
    for (CRHashSlot *slot in _slots) {
        if (slot->_object) {
            count++;
        }
    }
    return count;
}

- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:_slots.count];
    for (CRHashSlot *slot in _slots) {
        id object = slot->_object;
        if (object) {
            [objects addObject:object];
        }
    }
    return [NSArray arrayWithArray:objects];
}

- (NSEnumerator *)objectEnumerator {
    return [[NSEnumerator alloc] initWithSnapshot:self.allObjects];
}

- (BOOL)containsObject:(id)anObject {
    return [self cr_indexOfObject:anObject] != NSNotFound;
}

- (void)addObject:(id)object {
    if (!object) return;
    [self cr_compact];
    if ([self cr_indexOfObject:object] != NSNotFound) return;
    CRHashSlot *slot = [[CRHashSlot alloc] init];
    if (_copyIn) object = [object copy];
    slot->_object = object;
    if (!_weak) {
        slot->_retained = object;
    }
    [_slots addObject:slot];
    _mutations++;
}

- (id)member:(id)object {
    NSUInteger index = [self cr_indexOfObject:object];
    return index == NSNotFound ? nil : ((CRHashSlot *)_slots[index])->_object;
}

- (id)anyObject {
    return self.allObjects.firstObject;
}

- (NSSet *)setRepresentation {
    return [NSSet setWithArray:self.allObjects];
}

- (void)unionHashTable:(NSHashTable *)other {
    for (id object in other.allObjects) [self addObject:object];
}

- (void)intersectHashTable:(NSHashTable *)other {
    for (id object in self.allObjects) {
        if (![other containsObject:object]) [self removeObject:object];
    }
}

- (void)minusHashTable:(NSHashTable *)other {
    for (id object in other.allObjects) [self removeObject:object];
}

- (BOOL)isSubsetOfHashTable:(NSHashTable *)other {
    for (id object in self.allObjects) {
        if (![other containsObject:object]) return NO;
    }
    return YES;
}

- (BOOL)intersectsHashTable:(NSHashTable *)other {
    for (id object in self.allObjects) {
        if ([other containsObject:object]) return YES;
    }
    return NO;
}

- (BOOL)isEqualToHashTable:(NSHashTable *)other {
    return [self isSubsetOfHashTable:other] && [other isSubsetOfHashTable:self];
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSHashTable *table = [[NSHashTable alloc] initWithOptions:_options & ~(NSUInteger)NSPointerFunctionsCopyIn capacity:0];
    for (id object in self.allObjects) [table addObject:object];
    return table;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

- (void)removeObject:(id)object {
    NSUInteger index = [self cr_indexOfObject:object];
    if (index == NSNotFound) return;
    [_slots removeObjectAtIndex:index];
    _mutations++;
}

- (void)removeAllObjects {
    [_slots removeAllObjects];
    _mutations++;
}

/* The loop goes over the objects which are alive when it starts, held by an autoreleased array: none of them can go
   away under it. state->extra[0] and on keep the address of that array, state->state the next index in it. */
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    void *address = NULL;
    if (state->state == 0) {
        __autoreleasing NSArray *started = self.allObjects;
        address = (__bridge void *)started;
        /* (copied: an unsigned long is too small for a pointer on Windows) */
        memcpy(state->extra, &address, sizeof(address));
    }
    memcpy(&address, state->extra, sizeof(address));
    NSArray *snapshot = (__bridge NSArray *)address;
    NSUInteger copied = 0;
    while (state->state < snapshot.count && copied < len) {
        buffer[copied++] = snapshot[state->state++];
    }
    state->itemsPtr = buffer;
    state->mutationsPtr = &_mutations;
    return copied;
}

@end

/* --- NSCache --- */

@interface _CRCacheEntry : NSObject {
  @public
    id _object;
    NSUInteger _cost;
    unsigned long long _used; /* the number of the last use: the lowest is dropped first */
}
@end

@implementation _CRCacheEntry
@end

/* A limit of 0 is none. As in Foundation, the object which was not used for the longest time is dropped first, and one
   which costs more than totalCostLimit does not stay (nor do the others then). */
@implementation NSCache {
    NSMutableDictionary<id, _CRCacheEntry *> *_entries;
    NSUInteger _totalCost;
    unsigned long long _uses;
}

- (instancetype)init {
    self = [super init];
    if (self) _entries = [NSMutableDictionary dictionary];
    return self;
}

- (void)_dropObjectsOverTheLimits {
    while ((_countLimit > 0 && _entries.count > _countLimit) || (_totalCostLimit > 0 && _totalCost > _totalCostLimit)) {
        id oldest = nil;
        unsigned long long used = 0;
        for (id key in _entries) {
            _CRCacheEntry *entry = [_entries objectForKey:key];
            if (!oldest || entry->_used < used) {
                oldest = key;
                used = entry->_used;
            }
        }
        [self removeObjectForKey:oldest];
    }
}

- (void)setCountLimit:(NSUInteger)limit {
    _countLimit = limit;
    [self _dropObjectsOverTheLimits];
}

- (void)setTotalCostLimit:(NSUInteger)limit {
    _totalCostLimit = limit;
    [self _dropObjectsOverTheLimits];
}

- (id)objectForKey:(id)key {
    _CRCacheEntry *entry = key ? [_entries objectForKey:key] : nil;
    if (!entry) return nil;
    entry->_used = ++_uses;
    return entry->_object;
}

- (void)setObject:(id)obj forKey:(id)key {
    [self setObject:obj forKey:key cost:0];
}

- (void)setObject:(id)obj forKey:(id)key cost:(NSUInteger)g {
    if (!key) return;
    [self removeObjectForKey:key];
    if (!obj) return;
    _CRCacheEntry *entry = [[_CRCacheEntry alloc] init];
    entry->_object = obj;
    entry->_cost = g;
    entry->_used = ++_uses;
    [_entries setObject:entry forKey:key];
    _totalCost += g;
    [self _dropObjectsOverTheLimits];
}

- (void)removeObjectForKey:(id)key {
    _CRCacheEntry *entry = key ? [_entries objectForKey:key] : nil;
    if (!entry) return;
    _totalCost -= entry->_cost;
    [_entries removeObjectForKey:key];
}

- (void)removeAllObjects {
    [_entries removeAllObjects];
    _totalCost = 0;
}

@end

/* --- NSFormatter & NSNumberFormatter --- */

@implementation NSFormatter

/* A formatter of its own (a subclass copies its settings) */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [[[self class] alloc] init];
}

- (NSString *)stringForObjectValue:(id)obj {
    return obj ? [obj description] : @"";
}

/* what a field starts an edit with; as in Foundation, the text shown unless a formatter has another */
- (NSString *)editingStringForObjectValue:(id)obj {
    return [self stringForObjectValue:obj];
}

- (BOOL)getObjectValue:(id *)obj forString:(NSString *)string errorDescription:(NSString **)error {
    (void)error;
    if (obj) *obj = string;
    return YES;
}

@end

@implementation NSNumberFormatter

- (instancetype)init {
    self = [super init];
    if (self) {
        _allowsFloats = YES;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    NSNumberFormatter *copy = [super copyWithZone:zone];
    copy->_numberStyle = _numberStyle;
    copy->_formatterBehavior = _formatterBehavior;
    copy->_allowsFloats = _allowsFloats;
    copy->_usesGroupingSeparator = _usesGroupingSeparator;
    copy->_localizesFormat = _localizesFormat;
    copy->_alwaysShowsDecimalSeparator = _alwaysShowsDecimalSeparator;
    copy->_minimumIntegerDigits = _minimumIntegerDigits;
    copy->_maximumIntegerDigits = _maximumIntegerDigits;
    copy->_maximumFractionDigits = _maximumFractionDigits;
    copy->_minimum = _minimum;
    copy->_maximum = _maximum;
    return copy;
}

/* (as on macOS: a number with a plus sign is none, nor is one too large for a double) */
- (NSNumber *)numberFromString:(NSString *)string {
    if (!string || string.length == 0) return nil;
    const char *s = [string UTF8String];
    while (isspace((unsigned char)*s)) s++;
    if (*s == '+') return nil;
    char *end = NULL;
    double val = _CRDecimalNumber(s, &end);
    if (end == s || !isfinite(val)) return nil;
    while (*end && isspace((unsigned char)*end)) end++;
    if (*end != '\0') return nil;
    if (!_allowsFloats) {
        return @((NSInteger)val);
    }
    return @(val);
}

/* Decimal style: rounded to the maximum number of fraction digits (3 unless set, as in AppKit), trailing zeros
   dropped. Numbers that do not allow fractions are rounded to whole numbers. */
- (NSString *)stringFromNumber:(NSNumber *)number {
    if (!number) return @"";
    if (_numberStyle != NSNumberFormatterDecimalStyle && _maximumFractionDigits == 0 && _allowsFloats) {
        return [number description];
    }
    NSUInteger digits = _allowsFloats ? (_maximumFractionDigits > 0 ? _maximumFractionDigits : 3) : 0;
    if (digits > 15) digits = 15;
    char buf[96];
    _CRPlatformSnprintf(buf, sizeof(buf), "%.*f", (int)digits, [number doubleValue]);
    char *dot = strchr(buf, '.');
    if (dot) {
        char *end = buf + strlen(buf);
        while (end > dot + 1 && end[-1] == '0') *--end = '\0';
        if (end[-1] == '.' && !_alwaysShowsDecimalSeparator) *--end = '\0';
    }
    if (strcmp(buf, "-0") == 0) return @"0";
    return [NSString stringWithUTF8String:buf];
}

- (NSString *)stringForObjectValue:(id)obj {
    if ([obj isKindOfClass:[NSNumber class]]) {
        return [self stringFromNumber:(NSNumber *)obj];
    }
    return [super stringForObjectValue:obj];
}

- (BOOL)getObjectValue:(id *)obj forString:(NSString *)string errorDescription:(NSString **)error {
    NSNumber *n = [self numberFromString:string];
    if (!n) {
        if (error) *error = @"Invalid number";
        return NO;
    }
    if (obj) *obj = n;
    return YES;
}

@end

/* --- NSScanner --- */

/* The scanner works on its own copy of the UTF-8 bytes with a byte position; scanLocation is the same position in
   UTF-16 units (kept up to date by the scans, and converted with an index when it is set). */
@implementation NSScanner {
    NSString *_string;
    char *_bytes;
    size_t _n;
    size_t _u16Length;
    BOOL _ascii;
    size_t _byteLoc;
    NSUInteger _u16Loc;
    CRUtfIndex _index;
    BOOL _indexBuilt;
}

+ (instancetype)scannerWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}

- (instancetype)initWithString:(NSString *)string {
    self = [super init];
    if (self) {
        _string = string ? [string copy] : @"";
        const char *s = [_string UTF8String];
        _n = s ? strlen(s) : 0;
        _bytes = (char *)malloc(_n + 1);
        if (!_bytes) {
            _n = 0;
        } else {
            if (_n) memcpy(_bytes, s, _n);
            _bytes[_n] = '\0';
        }
        _ascii = _bytes ? (BOOL)cr_utf8_is_ascii(_bytes, _n) : YES;
        _u16Length = _ascii ? _n : cr_utf8_utf16_len(_bytes, _n);
    }
    return self;
}

- (void)dealloc {
    free(_bytes);
    if (_indexBuilt) cr_utf_index_free(&_index);
}

/* A scanner of the same string which goes on from the same place on its own */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSScanner *copy = [[[self class] alloc] initWithString:_string];
    copy.scanLocation = _u16Loc;
    return copy;
}

- (NSString *)string { return _string; }

- (NSUInteger)scanLocation { return _u16Loc; }

/* A location inside a surrogate pair rounds down to the start of the character (a position between the halves does
   not exist in UTF-8); a location beyond the end is the end */
- (void)setScanLocation:(NSUInteger)location {
    if (location >= _u16Length) {
        _byteLoc = _n;
        _u16Loc = _u16Length;
        return;
    }
    if (_ascii) {
        _byteLoc = location;
        _u16Loc = location;
        return;
    }
    if (!_indexBuilt) _indexBuilt = (BOOL)cr_utf_index_build(&_index, _bytes, _n);
    if (!_indexBuilt) return;
    int mid = 0;
    _byteLoc = cr_utf_index_byte_of_utf16(&_index, _bytes, _n, NULL, location, &mid);
    _u16Loc = mid ? location - 1 : location;
}

- (BOOL)isAtEnd {
    return _byteLoc >= _n;
}

/* Moves the position to a later byte offset, counting the UTF-16 units passed */
- (void)_advanceTo:(size_t)byte {
    if (byte <= _byteLoc) return;
    _u16Loc += _ascii ? (byte - _byteLoc) : cr_utf8_utf16_len(_bytes + _byteLoc, byte - _byteLoc);
    _byteLoc = byte;
}

- (void)_skipWhitespace {
    size_t at = _byteLoc;
    while (at < _n && isspace((unsigned char)_bytes[at])) at++;
    [self _advanceTo:at];
}

- (BOOL)scanInt:(int *)result {
    NSInteger v = 0;
    if (![self scanInteger:&v]) return NO;
    if (result) *result = (int)v;
    return YES;
}

- (BOOL)scanInteger:(NSInteger *)result {
    [self _skipWhitespace];
    if (_byteLoc >= _n) return NO;
    char *end = NULL;
    long long v = strtoll(_bytes + _byteLoc, &end, 10); /* long is 32 bit on Windows */
    if (end == _bytes + _byteLoc) return NO;
    [self _advanceTo:(size_t)(end - _bytes)];
    if (result) *result = (NSInteger)v;
    return YES;
}

- (BOOL)scanDouble:(double *)result {
    [self _skipWhitespace];
    if (_byteLoc >= _n) return NO;
    char *end = NULL;
    double v = _CRDecimalNumber(_bytes + _byteLoc, &end);
    if (end == _bytes + _byteLoc) return NO;
    [self _advanceTo:(size_t)(end - _bytes)];
    if (result) *result = v;
    return YES;
}

- (BOOL)scanFloat:(float *)result {
    double v = 0.0;
    if (![self scanDouble:&v]) return NO;
    if (result) *result = (float)v;
    return YES;
}

- (BOOL)scanHexInt:(unsigned int *)result {
    [self _skipWhitespace];
    if (_byteLoc >= _n) return NO;
    char *end = NULL;
    unsigned long v = strtoul(_bytes + _byteLoc, &end, 16);
    if (end == _bytes + _byteLoc) return NO;
    [self _advanceTo:(size_t)(end - _bytes)];
    if (result) *result = (unsigned int)v;
    return YES;
}

- (BOOL)scanString:(NSString *)string intoString:(NSString **)result {
    [self _skipWhitespace];
    if (!string) return NO;
    const char *t = [string UTF8String];
    size_t tlen = strlen(t);
    if (strncmp(_bytes + _byteLoc, t, tlen) == 0) {
        [self _advanceTo:_byteLoc + tlen];
        if (result) *result = [string copy];
        return YES;
    }
    return NO;
}

@end

/* --- NSCondition --- */

@implementation NSCondition {
    pthread_mutex_t _mutex;
    pthread_cond_t _cond;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        pthread_mutex_init(&_mutex, NULL);
        pthread_cond_init(&_cond, NULL);
    }
    return self;
}

- (void)dealloc {
    pthread_cond_destroy(&_cond);
    pthread_mutex_destroy(&_mutex);
}

- (void)lock { pthread_mutex_lock(&_mutex); }
- (void)unlock { pthread_mutex_unlock(&_mutex); }
- (void)wait { pthread_cond_wait(&_cond, &_mutex); }
- (void)signal { pthread_cond_signal(&_cond); }
- (void)broadcast { pthread_cond_broadcast(&_cond); }

@end

/* --- NSRunLoop --- */

@interface NSTimer (CRRunLoopModes)
/* Starts the timer if it is not running yet (NSServices.m) */
- (void)_addToRunLoopMode:(NSString *)mode;
@end

@implementation NSRunLoop

+ (NSRunLoop *)mainRunLoop {
    static NSRunLoop *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSRunLoop alloc] init];
    });
    return shared;
}

+ (NSRunLoop *)currentRunLoop {
    return [self mainRunLoop];
}

/* The timer runs on the main loop, once, however often it is added; the mode says whether it fires in a modal session */
- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode {
    [timer _addToRunLoopMode:mode];
}

@end
