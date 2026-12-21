/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#import "_CRUtf.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSRunLoopMode const NSDefaultRunLoopMode = @"NSDefaultRunLoopMode";
NSRunLoopMode const NSRunLoopCommonModes = @"NSRunLoopCommonModes";

/* --- NSNull --- */

@implementation NSNull

+ (NSNull *)null {
    static NSNull *shared = nil;
    if (!shared) shared = [[NSNull alloc] init];
    return shared;
}

@end

/* --- NSSet & NSMutableSet --- */

@implementation NSSet {
@protected
    NSMutableArray *_storage;
}

+ (instancetype)set {
    return [[self alloc] initWithArray:@[]];
}

+ (instancetype)setWithArray:(NSArray *)array {
    return [[self alloc] initWithArray:array];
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
- (id)copy {
    if (![self isKindOfClass:[NSMutableSet class]]) return self;
    return [NSSet setWithArray:_storage];
}

- (id)mutableCopy {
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

@end

/* --- NSOrderedSet --- */

@implementation NSOrderedSet {
    NSMutableArray *_storage;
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

/* There is no mutable ordered set: the set is its own copy */
- (id)copy { return self; }

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    return [_storage countByEnumeratingWithState:state objects:buffer count:len];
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
    unsigned long _mutations; /* additions and removals by the program, not objects going away */
}

+ (NSHashTable *)weakObjectsHashTable {
    NSHashTable *table = [[self alloc] init];
    table->_weak = YES;
    return table;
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
        if (object && [object isEqual:anObject]) {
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
    slot->_object = object;
    if (!_weak) {
        slot->_retained = object;
    }
    [_slots addObject:slot];
    _mutations++;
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

@implementation NSCache {
    NSMutableDictionary *_dict;
    NSMutableArray *_order;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _dict = [NSMutableDictionary dictionary];
        _order = [NSMutableArray array];
    }
    return self;
}

- (id)objectForKey:(id)key {
    return key ? [_dict objectForKey:key] : nil;
}

- (void)setObject:(id)obj forKey:(id)key {
    [self setObject:obj forKey:key cost:0];
}

- (void)setObject:(id)obj forKey:(id)key cost:(NSUInteger)g {
    (void)g;
    if (!key) return;
    if (!obj) {
        [self removeObjectForKey:key];
        return;
    }
    if (![_dict objectForKey:key]) {
        [_order addObject:key];
    }
    [_dict setObject:obj forKey:key];
    if (_countLimit > 0) {
        while (_order.count > _countLimit) {
            id oldest = _order[0];
            [_order removeObjectAtIndex:0];
            [_dict removeObjectForKey:oldest];
        }
    }
}

- (void)removeObjectForKey:(id)key {
    if (!key) return;
    [_dict removeObjectForKey:key];
    [_order removeObject:key];
}

- (void)removeAllObjects {
    [_dict removeAllObjects];
    [_order removeAllObjects];
}

@end

/* --- NSFormatter & NSNumberFormatter --- */

@implementation NSFormatter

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

- (NSNumber *)numberFromString:(NSString *)string {
    if (!string || string.length == 0) return nil;
    const char *s = [string UTF8String];
    char *end = NULL;
    double val = strtod(s, &end);
    if (end == s) return nil;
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
    snprintf(buf, sizeof(buf), "%.*f", (int)digits, [number doubleValue]);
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
    double v = strtod(_bytes + _byteLoc, &end);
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

@implementation NSRunLoop

+ (NSRunLoop *)mainRunLoop {
    static NSRunLoop *shared = nil;
    if (!shared) shared = [[NSRunLoop alloc] init];
    return shared;
}

+ (NSRunLoop *)currentRunLoop {
    return [self mainRunLoop];
}

- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode {
    (void)timer;
    (void)mode;
    /* NSTimer already schedules on the GLib main loop */
}

@end

/* --- NSURLRequest (NSHTTPURLResponse is in NSFoundationNet.m) --- */

@implementation NSURLRequest {
@protected
    NSURL *_URL;
    NSString *_HTTPMethod;
}

+ (instancetype)requestWithURL:(NSURL *)URL {
    return [[self alloc] initWithURL:URL];
}

- (instancetype)initWithURL:(NSURL *)URL {
    self = [super init];
    if (self) {
        _URL = URL;
        _HTTPMethod = @"GET";
    }
    return self;
}

- (NSURL *)URL { return _URL; }
- (NSString *)HTTPMethod { return _HTTPMethod; }

@end

@implementation NSMutableURLRequest
@dynamic HTTPMethod;

- (void)setHTTPMethod:(NSString *)HTTPMethod {
    _HTTPMethod = HTTPMethod ? [HTTPMethod copy] : @"GET";
}

@end
