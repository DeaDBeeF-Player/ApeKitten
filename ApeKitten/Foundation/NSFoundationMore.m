/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSDate, NSIndexPath, NSMapTable and NSPointerArray */

#import <Foundation/Foundation.h>
#include <math.h>
#include <objc/runtime.h>
#include <stdint.h>
#include <string.h>
#import "_CRPlatform.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The enumerator over a snapshot (NSExtra.m) */
@interface NSEnumerator (CRSnapshot)
- (instancetype)initWithSnapshot:(NSArray *)array;
@end

/* --- NSDate --- */

@implementation NSDate {
    NSTimeInterval _time; /* seconds since 2001-01-01 00:00:00 UTC */
}

static NSTimeInterval _cr_now(void) {
    return _CRPlatformUnixTime() - NSTimeIntervalSince1970;
}

+ (instancetype)date {
    return [[self alloc] init];
}

+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)secs {
    return [[self alloc] initWithTimeIntervalSinceNow:secs];
}

+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)secs {
    return [[self alloc] initWithTimeIntervalSince1970:secs];
}

+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)ti {
    return [[self alloc] initWithTimeIntervalSinceReferenceDate:ti];
}

+ (instancetype)dateWithTimeInterval:(NSTimeInterval)secsToBeAdded sinceDate:(NSDate *)date {
    return [[self alloc] initWithTimeInterval:secsToBeAdded sinceDate:date];
}

+ (NSDate *)distantFuture {
    static NSDate *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSDate alloc] initWithTimeIntervalSinceReferenceDate:63113904000.0];
    });
    return shared;
}

+ (NSDate *)distantPast {
    static NSDate *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSDate alloc] initWithTimeIntervalSinceReferenceDate:-63114076800.0];
    });
    return shared;
}

- (instancetype)init {
    return [self initWithTimeIntervalSinceReferenceDate:_cr_now()];
}

- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)ti {
    self = [super init];
    if (self) _time = ti;
    return self;
}

- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)secs {
    return [self initWithTimeIntervalSinceReferenceDate:_cr_now() + secs];
}

- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)secs {
    return [self initWithTimeIntervalSinceReferenceDate:secs - NSTimeIntervalSince1970];
}

- (instancetype)initWithTimeInterval:(NSTimeInterval)secsToBeAdded sinceDate:(NSDate *)date {
    return [self initWithTimeIntervalSinceReferenceDate:date->_time + secsToBeAdded];
}

- (NSTimeInterval)timeIntervalSinceReferenceDate { return _time; }
- (NSTimeInterval)timeIntervalSince1970 { return _time + NSTimeIntervalSince1970; }
- (NSTimeInterval)timeIntervalSinceNow { return _time - _cr_now(); }

- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)anotherDate {
    return anotherDate ? _time - anotherDate->_time : NAN;
}

- (instancetype)dateByAddingTimeInterval:(NSTimeInterval)ti {
    return [[[self class] alloc] initWithTimeIntervalSinceReferenceDate:_time + ti];
}

- (NSDate *)earlierDate:(NSDate *)anotherDate {
    return (anotherDate && anotherDate->_time < _time) ? anotherDate : self;
}

- (NSDate *)laterDate:(NSDate *)anotherDate {
    return (anotherDate && anotherDate->_time > _time) ? anotherDate : self;
}

- (NSComparisonResult)compare:(NSDate *)other {
    if (!other) return NSOrderedSame;
    if (_time < other->_time) return NSOrderedAscending;
    if (_time > other->_time) return NSOrderedDescending;
    return NSOrderedSame;
}

- (BOOL)isEqualToDate:(NSDate *)otherDate {
    return otherDate && _time == otherDate->_time;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSDate class]]) return NO;
    return [self isEqualToDate:object];
}

- (NSUInteger)hash {
    double t = _time + 0.0; /* -0.0 is 0.0 */
    uint64_t bits;
    memcpy(&bits, &t, sizeof(bits));
    return (NSUInteger)(bits ^ (bits >> 32)) * 2654435761u;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

/* The date of a day number (Julian day number, the day which starts at noon UTC of that number; Gregorian from
   2299161 = 1582-10-15, Julian before, as Foundation prints it), after Richards' algorithm */
static void _cr_civil_from_jdn(int64_t j, int64_t *year, int *month, int *day) {
    int64_t f = j + 1401;
    if (j >= 2299161) f += (((4 * j + 274277) / 146097) * 3) / 4 - 38;
    int64_t e = 4 * f + 3;
    int64_t g = (e % 1461) / 4;
    int64_t h = 5 * g + 2;
    *day = (int)((h % 153) / 5 + 1);
    *month = (int)(((h / 153 + 2) % 12) + 1);
    *year = e / 1461 - 4716 + (12 + 2 - *month) / 12;
}

- (NSString *)description {
    /* seconds from the reference date, the part before 0 counted down: floor. 1e15 s is 30 million years: more is
       clamped (the calendar arithmetic stays in range; the day number of the algorithm must not go below -1401). */
    double t = _time;
    if (isnan(t)) t = 0;
    if (t > 1e15) t = 1e15;
    if (t < -2.1e11) t = -2.1e11; /* about year -4500; before 4700 BC the day number would go negative */
    /* Foundation rounds to the millisecond first (59.9999 is 00:01:00), then drops the fraction */
    int64_t millis = (int64_t)round(t * 1000.0);
    int64_t seconds = millis / 1000;
    if (millis % 1000 < 0) seconds--;
    int64_t days = seconds / 86400, rest = seconds % 86400;
    if (rest < 0) { rest += 86400; days--; }
    int64_t year;
    int month, day;
    _cr_civil_from_jdn(2451911 + days, &year, &month, &day); /* 2001-01-01 is day number 2451911 */
    char buffer[96];
    snprintf(buffer, sizeof(buffer), "%s%04lld-%02d-%02d %02d:%02d:%02d +0000", year < 0 ? "-" : "",
             (long long)(year < 0 ? -year : year), month, day, (int)(rest / 3600), (int)(rest % 3600 / 60), (int)(rest % 60));
    return [NSString stringWithUTF8String:buffer];
}

@end

/* --- NSIndexPath --- */

@implementation NSIndexPath {
    NSUInteger *_indexes;
    NSUInteger _length;
}

+ (instancetype)indexPathWithIndex:(NSUInteger)index {
    return [[self alloc] initWithIndex:index];
}

+ (instancetype)indexPathWithIndexes:(const NSUInteger *)indexes length:(NSUInteger)length {
    return [[self alloc] initWithIndexes:indexes length:length];
}

- (instancetype)init {
    return [self initWithIndexes:NULL length:0];
}

- (instancetype)initWithIndex:(NSUInteger)index {
    return [self initWithIndexes:&index length:1];
}

- (instancetype)initWithIndexes:(const NSUInteger *)indexes length:(NSUInteger)length {
    self = [super init];
    if (self && indexes && length > 0) {
        _indexes = malloc(length * sizeof(NSUInteger));
        if (_indexes) {
            memcpy(_indexes, indexes, length * sizeof(NSUInteger));
            _length = length;
        }
    }
    return self;
}

- (void)dealloc {
    free(_indexes);
}

- (NSUInteger)length { return _length; }

- (NSIndexPath *)indexPathByAddingIndex:(NSUInteger)index {
    NSUInteger *all = malloc((_length + 1) * sizeof(NSUInteger));
    if (!all) return self;
    if (_length > 0) memcpy(all, _indexes, _length * sizeof(NSUInteger));
    all[_length] = index;
    NSIndexPath *path = [[[self class] alloc] initWithIndexes:all length:_length + 1];
    free(all);
    return path;
}

- (NSIndexPath *)indexPathByRemovingLastIndex {
    return [[[self class] alloc] initWithIndexes:_indexes length:_length > 0 ? _length - 1 : 0];
}

- (NSUInteger)indexAtPosition:(NSUInteger)position {
    return position < _length ? _indexes[position] : NSNotFound;
}

- (void)getIndexes:(NSUInteger *)indexes range:(NSRange)positionRange {
    if (!indexes || positionRange.location >= _length) return;
    NSUInteger n = positionRange.length;
    if (n > _length - positionRange.location) n = _length - positionRange.location;
    if (n > 0) memcpy(indexes, _indexes + positionRange.location, n * sizeof(NSUInteger));
}

- (NSComparisonResult)compare:(NSIndexPath *)other {
    NSUInteger common = _length < other->_length ? _length : other->_length;
    for (NSUInteger i = 0; i < common; i++) {
        if (_indexes[i] < other->_indexes[i]) return NSOrderedAscending;
        if (_indexes[i] > other->_indexes[i]) return NSOrderedDescending;
    }
    if (_length < other->_length) return NSOrderedAscending;
    if (_length > other->_length) return NSOrderedDescending;
    return NSOrderedSame;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSIndexPath class]]) return NO;
    return [self compare:object] == NSOrderedSame;
}

- (NSUInteger)hash {
    uint64_t h = 1469598103934665603ULL; /* FNV-1a over the indexes */
    for (NSUInteger i = 0; i < _length; i++) h = (h ^ (uint64_t)_indexes[i]) * 1099511628211ULL;
    return (NSUInteger)h;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

/* "<NSIndexPath: 0x600000a8c0c0> {length = 3, path = 1 - 2 - 3}" */
- (NSString *)description {
    NSMutableString *path = [NSMutableString string];
    for (NSUInteger i = 0; i < _length; i++) {
        [path appendFormat:@"%@%lu", i ? @" - " : @"", (unsigned long)_indexes[i]];
    }
    return [NSString stringWithFormat:@"<%s: 0x%llx> {length = %lu, path = %@}", class_getName([self class]), (unsigned long long)(uintptr_t)self,
            (unsigned long)_length, path];
}

@end

/* --- The slots of NSMapTable and NSPointerArray --- */

/* A pointer held as the options say: strong (retained), weak (zeroing) or opaque (as it is) */
@interface CRPtrSlot : NSObject {
@public
    id _strong;
    __weak id _weak;
    void *_opaque;
    NSUInteger _memory; /* 0 strong, 1 weak, 2 opaque */
}
@end

@implementation CRPtrSlot
@end

static NSUInteger _cr_memory_kind(NSPointerFunctionsOptions options) {
    switch (options & 0xFF) {
        case NSPointerFunctionsZeroingWeakMemory:
        case NSPointerFunctionsWeakMemory:
            return 1;
        case NSPointerFunctionsOpaqueMemory:
            return 2;
        default:
            return 0;
    }
}

/* Is a pointer compared as an object (isEqual:)? Else by address. */
static BOOL _cr_object_personality(NSPointerFunctionsOptions options) {
    return (options & 0xFF00) == NSPointerFunctionsObjectPersonality;
}

static CRPtrSlot *_cr_slot_make(void *pointer, NSPointerFunctionsOptions options) {
    CRPtrSlot *slot = [[CRPtrSlot alloc] init];
    slot->_memory = _cr_memory_kind(options);
    id copied = nil;
    if (pointer && (options & NSPointerFunctionsCopyIn) && slot->_memory != 2) {
        copied = [(__bridge id)pointer copy];
        pointer = (__bridge void *)copied; /* (held by `copied` until the slot has it) */
    }
    switch (slot->_memory) {
        case 0: slot->_strong = (__bridge id)pointer; break;
        case 1: slot->_weak = (__bridge id)pointer; break;
        default: slot->_opaque = pointer; break;
    }
    return slot;
}

/* The pointer, NULL for nothing or a weak object which is gone. For a weak slot it is valid while something else holds
   the object. */
static void *_cr_slot_pointer(CRPtrSlot *slot) {
    switch (slot->_memory) {
        case 0: return (__bridge void *)slot->_strong;
        case 1: { id object = slot->_weak; return (__bridge void *)object; }
        default: return slot->_opaque;
    }
}

static BOOL _cr_pointers_match(void *a, void *b, NSPointerFunctionsOptions options) {
    if (a == b) return YES;
    if (!a || !b) return NO;
    return _cr_object_personality(options) && [(__bridge id)a isEqual:(__bridge id)b];
}

/* The loop of a fast enumeration over a snapshot made when it starts (as NSHashTable does it) */
static NSUInteger _cr_enumerate_snapshot(NSArray *(^make)(void), NSFastEnumerationState *state,
                                         id __unsafe_unretained buffer[], NSUInteger len, unsigned long *mutations) {
    void *address = NULL;
    if (state->state == 0) {
        __autoreleasing NSArray *started = make();
        address = (__bridge void *)started;
        memcpy(state->extra, &address, sizeof(address)); /* (an unsigned long is too small for a pointer on Windows) */
    }
    memcpy(&address, state->extra, sizeof(address));
    NSArray *snapshot = (__bridge NSArray *)address;
    NSUInteger copied = 0;
    while (state->state < snapshot.count && copied < len) {
        buffer[copied++] = snapshot[state->state++];
    }
    state->itemsPtr = buffer;
    state->mutationsPtr = mutations;
    return copied;
}

/* --- NSMapTable --- */

@implementation NSMapTable {
    NSMutableArray *_keys;   /* CRPtrSlot */
    NSMutableArray *_values; /* CRPtrSlot, parallel to _keys */
    NSPointerFunctionsOptions _keyOptions, _valueOptions;
    unsigned long _mutations;
}

- (instancetype)initWithKeyOptions:(NSPointerFunctionsOptions)keyOptions valueOptions:(NSPointerFunctionsOptions)valueOptions
                          capacity:(NSUInteger)initialCapacity {
    self = [super init];
    if (self) {
        _keyOptions = keyOptions;
        _valueOptions = valueOptions;
        _keys = [NSMutableArray arrayWithCapacity:initialCapacity];
        _values = [NSMutableArray arrayWithCapacity:initialCapacity];
    }
    return self;
}

- (instancetype)init {
    return [self initWithKeyOptions:0 valueOptions:0 capacity:0];
}

+ (NSMapTable *)mapTableWithKeyOptions:(NSPointerFunctionsOptions)keyOptions valueOptions:(NSPointerFunctionsOptions)valueOptions {
    return [[self alloc] initWithKeyOptions:keyOptions valueOptions:valueOptions capacity:0];
}

+ (NSMapTable *)strongToStrongObjectsMapTable {
    return [self mapTableWithKeyOptions:NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory];
}

+ (NSMapTable *)weakToStrongObjectsMapTable {
    return [self mapTableWithKeyOptions:NSPointerFunctionsWeakMemory valueOptions:NSPointerFunctionsStrongMemory];
}

+ (NSMapTable *)strongToWeakObjectsMapTable {
    return [self mapTableWithKeyOptions:NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsWeakMemory];
}

+ (NSMapTable *)weakToWeakObjectsMapTable {
    return [self mapTableWithKeyOptions:NSPointerFunctionsWeakMemory valueOptions:NSPointerFunctionsWeakMemory];
}

/* Is entry `i` there: its key and its value are (a value of nil or NULL is never stored) */
- (BOOL)cr_alive:(NSUInteger)i {
    CRPtrSlot *key = _keys[i], *value = _values[i];
    return _cr_slot_pointer(key) != NULL && _cr_slot_pointer(value) != NULL;
}

/* Drop the entries whose key or value is gone */
- (void)cr_compact {
    for (NSUInteger i = _keys.count; i > 0; i--) {
        if (![self cr_alive:i - 1]) {
            [_keys removeObjectAtIndex:i - 1];
            [_values removeObjectAtIndex:i - 1];
        }
    }
}

- (NSUInteger)cr_indexOfKey:(void *)key {
    for (NSUInteger i = 0; key && i < _keys.count; i++) {
        void *at = _cr_slot_pointer(_keys[i]);
        if (at && _cr_pointers_match(at, key, _keyOptions) && [self cr_alive:i]) return i;
    }
    return NSNotFound;
}

- (NSUInteger)count {
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < _keys.count; i++) {
        if ([self cr_alive:i]) count++;
    }
    return count;
}

- (id)objectForKey:(id)aKey {
    NSUInteger i = [self cr_indexOfKey:(__bridge void *)aKey];
    return i == NSNotFound ? nil : (__bridge id)_cr_slot_pointer(_values[i]);
}

- (void)removeObjectForKey:(id)aKey {
    NSUInteger i = [self cr_indexOfKey:(__bridge void *)aKey];
    if (i == NSNotFound) return;
    [_keys removeObjectAtIndex:i];
    [_values removeObjectAtIndex:i];
    _mutations++;
}

- (void)setObject:(id)anObject forKey:(id)aKey {
    if (!anObject || !aKey) return;
    [self cr_compact];
    NSUInteger i = [self cr_indexOfKey:(__bridge void *)aKey];
    CRPtrSlot *value = _cr_slot_make((__bridge void *)anObject, _valueOptions);
    if (i != NSNotFound) {
        _values[i] = value; /* the key stays as it was put in first */
    } else {
        [_keys addObject:_cr_slot_make((__bridge void *)aKey, _keyOptions)];
        [_values addObject:value];
    }
    _mutations++;
}

- (void)removeAllObjects {
    [_keys removeAllObjects];
    [_values removeAllObjects];
    _mutations++;
}

/* The live keys (or values) as an array */
- (NSArray *)cr_live:(NSMutableArray *)slots {
    NSMutableArray *live = [NSMutableArray arrayWithCapacity:slots.count];
    for (NSUInteger i = 0; i < slots.count; i++) {
        id object = (__bridge id)_cr_slot_pointer(slots[i]);
        if (object && [self cr_alive:i]) [live addObject:object];
    }
    return live;
}

- (NSEnumerator *)keyEnumerator {
    return [[NSEnumerator alloc] initWithSnapshot:[self cr_live:_keys]];
}

- (NSEnumerator *)objectEnumerator {
    return [[NSEnumerator alloc] initWithSnapshot:[self cr_live:_values]];
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < _keys.count; i++) {
        id key = (__bridge id)_cr_slot_pointer(_keys[i]);
        id value = (__bridge id)_cr_slot_pointer(_values[i]);
        if (key && value) dictionary[[key copy]] = value;
    }
    return dictionary;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSMapTable *table = [[NSMapTable alloc] initWithKeyOptions:_keyOptions valueOptions:_valueOptions capacity:_keys.count];
    for (NSUInteger i = 0; i < _keys.count; i++) {
        id key = (__bridge id)_cr_slot_pointer(_keys[i]);
        id value = (__bridge id)_cr_slot_pointer(_values[i]);
        if (key && value) {
            [table->_keys addObject:_cr_slot_make((__bridge void *)key, _keyOptions & ~(NSUInteger)NSPointerFunctionsCopyIn)];
            [table->_values addObject:_cr_slot_make((__bridge void *)value, _valueOptions & ~(NSUInteger)NSPointerFunctionsCopyIn)];
        }
    }
    return table;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    return _cr_enumerate_snapshot(^NSArray *{ return [self cr_live:self->_keys]; }, state, buffer, len, &_mutations);
}

/* "NSMapTable {\n[0] key -> value\n...}\n", as Foundation's (whose numbers are the places in its hash table) */
- (NSString *)description {
    NSMutableString *text = [NSMutableString stringWithString:@"NSMapTable {\n"];
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < _keys.count; i++) {
        id key = (__bridge id)_cr_slot_pointer(_keys[i]);
        id value = (__bridge id)_cr_slot_pointer(_values[i]);
        if (key && value) [text appendFormat:@"[%lu] %@ -> %@\n", (unsigned long)n++, key, value];
    }
    [text appendString:@"}\n"];
    return text;
}

@end

/* --- NSPointerArray --- */

@implementation NSPointerArray {
    NSMutableArray *_slots; /* CRPtrSlot; a slot of NULL is a NULL entry */
    NSPointerFunctionsOptions _options;
    unsigned long _mutations;
}

- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options {
    self = [super init];
    if (self) {
        _options = options;
        _slots = [NSMutableArray array];
    }
    return self;
}

- (instancetype)init {
    return [self initWithOptions:0];
}

+ (NSPointerArray *)pointerArrayWithOptions:(NSPointerFunctionsOptions)options {
    return [[self alloc] initWithOptions:options];
}

+ (NSPointerArray *)strongObjectsPointerArray {
    return [self pointerArrayWithOptions:NSPointerFunctionsStrongMemory];
}

+ (NSPointerArray *)weakObjectsPointerArray {
    return [self pointerArrayWithOptions:NSPointerFunctionsWeakMemory];
}

- (NSUInteger)count { return _slots.count; }

- (void)setCount:(NSUInteger)count {
    while (_slots.count > count) [_slots removeLastObject];
    while (_slots.count < count) [_slots addObject:_cr_slot_make(NULL, _options)];
    _mutations++;
}

- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:_slots.count];
    for (CRPtrSlot *slot in _slots) {
        id object = (__bridge id)_cr_slot_pointer(slot);
        if (object) [objects addObject:object];
    }
    return [NSArray arrayWithArray:objects];
}

- (void *)pointerAtIndex:(NSUInteger)index {
    return index < _slots.count ? _cr_slot_pointer(_slots[index]) : NULL;
}

- (void)addPointer:(void *)pointer {
    [_slots addObject:_cr_slot_make(pointer, _options)];
    _mutations++;
}

- (void)removePointerAtIndex:(NSUInteger)index {
    if (index >= _slots.count) return;
    [_slots removeObjectAtIndex:index];
    _mutations++;
}

- (void)insertPointer:(void *)item atIndex:(NSUInteger)index {
    if (index > _slots.count) return;
    [_slots insertObject:_cr_slot_make(item, _options) atIndex:index];
    _mutations++;
}

- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(void *)item {
    if (index >= _slots.count) return;
    _slots[index] = _cr_slot_make(item, _options);
    _mutations++;
}

- (void)compact {
    for (NSUInteger i = _slots.count; i > 0; i--) {
        if (!_cr_slot_pointer(_slots[i - 1])) [_slots removeObjectAtIndex:i - 1];
    }
    _mutations++;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSPointerArray *array = [[NSPointerArray alloc] initWithOptions:_options & ~(NSUInteger)NSPointerFunctionsCopyIn];
    for (CRPtrSlot *slot in _slots) [array addPointer:_cr_slot_pointer(slot)];
    return array;
}

/* Every entry, NULL ones too (as nil) */
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    NSUInteger copied = 0;
    while (state->state < _slots.count && copied < len) {
        buffer[copied++] = (__bridge id)_cr_slot_pointer(_slots[state->state++]);
    }
    state->itemsPtr = buffer;
    state->mutationsPtr = &_mutations;
    return copied;
}

@end
