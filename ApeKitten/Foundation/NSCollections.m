/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdarg.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "_CRPlatform.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The enumerator over a snapshot (NSExtra.m) */
@interface NSEnumerator (CRSnapshot)
- (instancetype)initWithSnapshot:(NSArray *)array;
@end

#ifdef CR_RUNTIME_APPLE
/* clang compiles the literals @[] and @{} with -fobjc-runtime=macosx to a load of these two globals (Apple's
 * Foundation defines them). They are set after the classes are registered (the constructor of the runtime has
 * priority 101). */
NSArray *__NSArray0__;
NSDictionary *__NSDictionary0__;

__attribute__((constructor(110))) static void _cr_make_empty_collections(void) {
    __NSArray0__ = [NSArray array];
    __NSDictionary0__ = [NSDictionary dictionary];
}
#endif

/* --- NSValue & NSNumber --- */

typedef enum {
    _CRValPointer = 0,
    _CRValRange,
    _CRValPoint,
    _CRValSize,
    _CRValRect,
    _CRValBool,
    _CRValInt64,
    _CRValUInt64,
    _CRValDouble,
    _CRValEdgeInsets
} _CRValKind;

@implementation NSValue {
@protected
    _CRValKind _kind;
    union {
        void *ptr;
        NSRange range;
        NSPoint point;
        NSSize size;
        NSRect rect;
        NSEdgeInsets insets;
        BOOL b;
        int64_t i64;
        uint64_t u64;
        double d;
    } _u;
}

+ (NSValue *)valueWithPointer:(const void *)pointer {
    NSValue *v = [[NSValue alloc] init];
    v->_kind = _CRValPointer;
    v->_u.ptr = (void *)pointer;
    return v;
}

+ (NSValue *)valueWithRange:(NSRange)range {
    NSValue *v = [[NSValue alloc] init];
    v->_kind = _CRValRange;
    v->_u.range = range;
    return v;
}

+ (NSValue *)valueWithPoint:(NSPoint)point {
    NSValue *v = [[NSValue alloc] init];
    v->_kind = _CRValPoint;
    v->_u.point = point;
    return v;
}

+ (NSValue *)valueWithSize:(NSSize)size {
    NSValue *v = [[NSValue alloc] init];
    v->_kind = _CRValSize;
    v->_u.size = size;
    return v;
}

+ (NSValue *)valueWithRect:(NSRect)rect {
    NSValue *v = [[NSValue alloc] init];
    v->_kind = _CRValRect;
    v->_u.rect = rect;
    return v;
}

+ (NSValue *)valueWithEdgeInsets:(NSEdgeInsets)insets {
    NSValue *v = [[NSValue alloc] init];
    v->_kind = _CRValEdgeInsets;
    v->_u.insets = insets;
    return v;
}

- (const char *)objCType {
    switch (_kind) {
        case _CRValPointer:    return @encode(void *);
        case _CRValRange:      return @encode(NSRange);
        case _CRValPoint:      return @encode(NSPoint);
        case _CRValSize:       return @encode(NSSize);
        case _CRValRect:       return @encode(NSRect);
        case _CRValEdgeInsets: return @encode(NSEdgeInsets);
        case _CRValBool:       return @encode(signed char); /* as Apple's */
        case _CRValInt64:      return @encode(long long);
        case _CRValUInt64:     return @encode(unsigned long long);
        case _CRValDouble:     return @encode(double);
    }
    return "";
}

- (NSEdgeInsets)edgeInsetsValue { return _u.insets; }
- (void *)pointerValue { return _u.ptr; }
- (NSRange)rangeValue { return _u.range; }
- (NSPoint)pointValue { return _u.point; }
- (NSSize)sizeValue { return _u.size; }
- (NSRect)rectValue { return _u.rect; }

/* The numbers of a geometry value: how many there are */
- (int)_crGetComponents:(double[4])numbers {
    switch (_kind) {
        case _CRValPoint:
            numbers[0] = _u.point.x;
            numbers[1] = _u.point.y;
            return 2;
        case _CRValSize:
            numbers[0] = _u.size.width;
            numbers[1] = _u.size.height;
            return 2;
        case _CRValRect:
            numbers[0] = _u.rect.origin.x;
            numbers[1] = _u.rect.origin.y;
            numbers[2] = _u.rect.size.width;
            numbers[3] = _u.rect.size.height;
            return 4;
        case _CRValEdgeInsets:
            numbers[0] = _u.insets.top;
            numbers[1] = _u.insets.left;
            numbers[2] = _u.insets.bottom;
            numbers[3] = _u.insets.right;
            return 4;
        default:
            return 0;
    }
}

/* Values of the same type with the same contents are equal (NSNumber has its own comparison) */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSValue class]]) return NO;
    NSValue *other = object;
    if (_kind != other->_kind) return NO;
    if (_kind == _CRValPointer) return _u.ptr == other->_u.ptr;
    if (_kind == _CRValRange) return NSEqualRanges(_u.range, other->_u.range);
    double a[4], b[4];
    int count = [self _crGetComponents:a];
    [other _crGetComponents:b];
    for (int i = 0; i < count; i++) {
        if (a[i] != b[i]) return NO;
    }
    return count != 0;
}

- (NSUInteger)hash {
    if (_kind == _CRValPointer) return (NSUInteger)((uintptr_t)_u.ptr >> 4);
    if (_kind == _CRValRange) return _u.range.location * 31 + _u.range.length;
    double numbers[4];
    int count = [self _crGetComponents:numbers];
    uint64_t hash = 0;
    for (int i = 0; i < count; i++) {
        double number = numbers[i] == 0.0 ? 0.0 : numbers[i]; /* -0.0 */
        uint64_t bits;
        memcpy(&bits, &number, sizeof(bits));
        hash = (hash ^ bits) * 1099511628211ULL;
    }
    return (NSUInteger)(hash ^ (hash >> 32));
}

/* Immutable: its own copy, a number too */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

@end

@implementation NSNumber

+ (NSNumber *)numberWithBool:(BOOL)value {
    NSNumber *n = [[NSNumber alloc] init];
    n->_kind = _CRValBool;
    n->_u.b = value ? YES : NO;
    return n;
}

+ (NSNumber *)numberWithChar:(char)value { return [self numberWithLongLong:(long long)value]; }
+ (NSNumber *)numberWithUnsignedChar:(unsigned char)value { return [self numberWithUnsignedLongLong:(unsigned long long)value]; }
+ (NSNumber *)numberWithShort:(short)value { return [self numberWithLongLong:(long long)value]; }
+ (NSNumber *)numberWithUnsignedShort:(unsigned short)value { return [self numberWithUnsignedLongLong:(unsigned long long)value]; }
+ (NSNumber *)numberWithInt:(int)value { return [self numberWithLongLong:(long long)value]; }
+ (NSNumber *)numberWithUnsignedInt:(unsigned int)value { return [self numberWithUnsignedLongLong:(unsigned long long)value]; }
+ (NSNumber *)numberWithLong:(long)value { return [self numberWithLongLong:(long long)value]; }
+ (NSNumber *)numberWithUnsignedLong:(unsigned long)value { return [self numberWithUnsignedLongLong:(unsigned long long)value]; }
+ (NSNumber *)numberWithInteger:(NSInteger)value { return [self numberWithLongLong:(long long)value]; }
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)value { return [self numberWithUnsignedLongLong:(unsigned long long)value]; }
+ (NSNumber *)numberWithFloat:(float)value { return [self numberWithDouble:(double)value]; }

+ (NSNumber *)numberWithLongLong:(long long)value {
    NSNumber *n = [[NSNumber alloc] init];
    n->_kind = _CRValInt64;
    n->_u.i64 = (int64_t)value;
    return n;
}

+ (NSNumber *)numberWithUnsignedLongLong:(unsigned long long)value {
    NSNumber *n = [[NSNumber alloc] init];
    n->_kind = _CRValUInt64;
    n->_u.u64 = (uint64_t)value;
    return n;
}

+ (NSNumber *)numberWithDouble:(double)value {
    NSNumber *n = [[NSNumber alloc] init];
    n->_kind = _CRValDouble;
    n->_u.d = value;
    return n;
}

- (BOOL)boolValue {
    switch (_kind) {
        case _CRValBool:   return _u.b;
        case _CRValInt64:  return _u.i64 != 0;
        case _CRValUInt64: return _u.u64 != 0;
        case _CRValDouble: return _u.d != 0.0;
        default:           return NO;
    }
}

- (long long)longLongValue {
    switch (_kind) {
        case _CRValBool:   return _u.b ? 1 : 0;
        case _CRValInt64:  return (long long)_u.i64;
        case _CRValUInt64: return (long long)_u.u64;
        case _CRValDouble: return (long long)_u.d;
        default:           return 0;
    }
}

- (int)intValue { return (int)[self longLongValue]; }
- (unsigned int)unsignedIntValue { return (unsigned int)[self unsignedIntegerValue]; }
- (NSInteger)integerValue { return (NSInteger)[self longLongValue]; }

- (NSUInteger)unsignedIntegerValue {
    switch (_kind) {
        case _CRValBool:   return _u.b ? 1 : 0;
        case _CRValInt64:  return (NSUInteger)_u.i64;
        case _CRValUInt64: return (NSUInteger)_u.u64;
        case _CRValDouble: return (NSUInteger)_u.d;
        default:           return 0;
    }
}

- (double)doubleValue {
    switch (_kind) {
        case _CRValBool:   return _u.b ? 1.0 : 0.0;
        case _CRValInt64:  return (double)_u.i64;
        case _CRValUInt64: return (double)_u.u64;
        case _CRValDouble: return _u.d;
        default:           return 0.0;
    }
}

- (float)floatValue { return (float)[self doubleValue]; }

- (NSString *)stringValue {
    char buf[64];
    switch (_kind) {
        case _CRValBool:   return _u.b ? @"1" : @"0";
        case _CRValInt64:  snprintf(buf, sizeof(buf), "%lld", (long long)_u.i64); return [NSString stringWithUTF8String:buf];
        case _CRValUInt64: snprintf(buf, sizeof(buf), "%llu", (unsigned long long)_u.u64); return [NSString stringWithUTF8String:buf];
        case _CRValDouble: _CRPlatformSnprintf(buf, sizeof(buf), "%.15g", _u.d); return [NSString stringWithUTF8String:buf];
        default:           return @"0";
    }
}

- (NSString *)description {
    return [self stringValue];
}

/* The value as a double the way Apple's compare: takes it: an unsigned long long as the signed one of the same bits */
- (double)_crComparedDouble {
    switch (_kind) {
        case _CRValBool:   return _u.b ? 1.0 : 0.0;
        case _CRValInt64:  return (double)_u.i64;
        case _CRValUInt64: return (double)(int64_t)_u.u64;
        case _CRValDouble: return _u.d;
        default:           return 0.0;
    }
}

- (NSComparisonResult)compare:(NSNumber *)otherNumber {
    if (![otherNumber isKindOfClass:[NSNumber class]]) return NSOrderedSame;
    NSNumber *other = otherNumber;
    if (_kind != _CRValDouble && other->_kind != _CRValDouble) {
        BOOL aUnsigned = _kind == _CRValUInt64, bUnsigned = other->_kind == _CRValUInt64;
        if (aUnsigned && bUnsigned) {
            return _u.u64 < other->_u.u64 ? NSOrderedAscending : _u.u64 > other->_u.u64 ? NSOrderedDescending : NSOrderedSame;
        }
        if (aUnsigned) { /* the other is signed: a negative one is smaller */
            int64_t b = [other longLongValue];
            if (b < 0) return NSOrderedDescending;
            return _u.u64 < (uint64_t)b ? NSOrderedAscending : _u.u64 > (uint64_t)b ? NSOrderedDescending : NSOrderedSame;
        }
        if (bUnsigned) {
            int64_t a = [self longLongValue];
            if (a < 0) return NSOrderedAscending;
            return (uint64_t)a < other->_u.u64 ? NSOrderedAscending : (uint64_t)a > other->_u.u64 ? NSOrderedDescending : NSOrderedSame;
        }
        int64_t a = [self longLongValue], b = [other longLongValue];
        return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
    }
    double a = [self _crComparedDouble], b = [other _crComparedDouble];
    BOOL aNaN = isnan(a), bNaN = isnan(b);
    if (aNaN || bNaN) {
        if (aNaN && bNaN) return NSOrderedSame;
        /* NaN is after the negative numbers (signbit, -0.0 too) and before the others */
        double x = aNaN ? b : a;
        NSComparisonResult nanIsGreater = signbit(x) ? NSOrderedDescending : NSOrderedAscending;
        if (aNaN) return nanIsGreater;
        return nanIsGreater == NSOrderedDescending ? NSOrderedAscending : NSOrderedDescending;
    }
    return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
}

- (BOOL)isEqualToNumber:(NSNumber *)number {
    if (self == number) return YES;
    if (![number isKindOfClass:[NSNumber class]]) return NO;
    return [self compare:number] == NSOrderedSame;
}

- (BOOL)isEqual:(id)object {
    return [self isEqualToNumber:object];
}

/* Numbers which are equal have the same hash: it is that of the value as the double which compare: uses */
- (NSUInteger)hash {
    double d = [self _crComparedDouble];
    if (isnan(d)) return 0x7ff8;
    if (d == 0.0) d = 0.0; /* -0.0 */
    uint64_t bits;
    memcpy(&bits, &d, sizeof(bits));
    return (NSUInteger)(bits * 2654435761ULL);
}

@end

/* --- The descriptions of collections --- */

/* "    " `level` times */
static void _cr_append_indent(NSMutableString *text, NSUInteger level) {
    for (NSUInteger i = 0; i < level; i++) [text appendString:@"    "];
}

/* As Apple's Foundation writes a string in the description of a collection: as it is when it has only ASCII letters
   and digits, else in quotes, with \" \\ \n \t \a \b \f \v escaped and every UTF-16 unit beyond ASCII as \Uxxxx (the
   other control characters stay as they are) */
static NSString *_cr_quoted_if_needed(NSString *string) {
    NSUInteger length = string.length;
    unichar *units = length ? (unichar *)malloc(length * sizeof(unichar)) : NULL;
    if (length && !units) return string;
    if (length) [string getCharacters:units range:NSMakeRange(0, length)];
    BOOL plain = length > 0;
    for (NSUInteger i = 0; i < length && plain; i++) {
        unichar c = units[i];
        plain = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
    }
    if (plain) {
        free(units);
        return string;
    }
    NSMutableString *text = [NSMutableString stringWithString:@"\""];
    char buf[8];
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = units[i];
        const char *escape = NULL;
        switch (c) {
            case '"':  escape = "\\\""; break;
            case '\\': escape = "\\\\"; break;
            case '\n': escape = "\\n"; break;
            case '\t': escape = "\\t"; break;
            case '\a': escape = "\\a"; break;
            case '\b': escape = "\\b"; break;
            case '\f': escape = "\\f"; break;
            case '\v': escape = "\\v"; break;
            default: break;
        }
        if (escape) {
            [text appendString:[NSString stringWithUTF8String:escape]];
        } else if (c >= 0x80) {
            snprintf(buf, sizeof(buf), "\\U%04x", (unsigned)c);
            [text appendString:[NSString stringWithUTF8String:buf]];
        } else {
            buf[0] = (char)c;
            buf[1] = 0;
            [text appendString:[NSString stringWithUTF8String:buf]];
        }
    }
    [text appendString:@"\""];
    free(units);
    return text;
}

@interface NSObject (CRCollectionDescription)
- (NSString *)_cr_descriptionInCollectionAtLevel:(NSUInteger)level;
@end

@implementation NSObject (CRCollectionDescription)

/* The text of an object as an item (or a key) of a collection whose items are at `level`, as Apple's Foundation
   writes it: an array or a dictionary as its description at that level, data as its description, every other object
   as its description quoted when needed (a number like "-4" or "1.5" too, and a set, which is laid out only in
   another set) */
- (NSString *)_cr_descriptionInCollectionAtLevel:(NSUInteger)level {
    if ([self isKindOfClass:[NSArray class]] || [self isKindOfClass:[NSDictionary class]]) {
        return [(NSArray *)self descriptionWithLocale:nil indent:level];
    }
    NSString *description = [self description];
    if (!description) return @"(null)";
    if ([self isKindOfClass:[NSData class]]) return description;
    return _cr_quoted_if_needed(description);
}

@end

/* --- NSArray & NSMutableArray --- */

@implementation NSArray {
@protected
    void **_items;
    NSUInteger _count;
    NSUInteger _capacity;
    unsigned long _mutations;
}

+ (instancetype)array {
    return [[self alloc] init];
}

+ (instancetype)arrayWithObject:(id)anObject {
    if (!anObject) return [self array];
    return [self arrayWithObjects:&anObject count:1];
}

+ (instancetype)arrayWithObjects:(const id *)objects count:(NSUInteger)cnt {
    NSArray *arr = [[self alloc] init];
    if (arr && cnt > 0 && objects) {
        arr->_items = (void **)calloc(cnt, sizeof(void *));
        if (arr->_items) {
            arr->_count = cnt;
            arr->_capacity = cnt;
            for (NSUInteger i = 0; i < cnt; i++) {
                arr->_items[i] = (__bridge_retained void *)objects[i];
            }
        }
    }
    return arr;
}

+ (instancetype)arrayWithObjects:(id)firstObj, ... {
    NSMutableArray *list = [NSMutableArray array];
    va_list args;
    va_start(args, firstObj);
    for (id obj = firstObj; obj; obj = va_arg(args, id)) {
        [list addObject:obj];
    }
    va_end(args);
    return [[self alloc] initWithArray:list];
}

- (instancetype)initWithObjects:(id)firstObj, ... {
    NSMutableArray *list = [NSMutableArray array];
    va_list args;
    va_start(args, firstObj);
    for (id obj = firstObj; obj; obj = va_arg(args, id)) {
        [list addObject:obj];
    }
    va_end(args);
    return [self initWithArray:list];
}

+ (instancetype)arrayWithArray:(NSArray *)array {
    return [[self alloc] initWithArray:array];
}

- (instancetype)initWithArray:(NSArray *)array {
    return [self initWithArray:array copyItems:NO];
}

- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)flag {
    self = [super init];
    if (self && array && array.count > 0) {
        NSUInteger n = array.count;
        _items = (void **)calloc(n, sizeof(void *));
        if (_items) {
            _count = n;
            _capacity = n;
            for (NSUInteger i = 0; i < n; i++) {
                id obj = [array objectAtIndex:i];
                if (flag && obj) obj = [obj copy];
                _items[i] = (__bridge_retained void *)obj;
            }
        }
    }
    return self;
}

- (void)dealloc {
    for (NSUInteger i = 0; i < _count; i++) {
        id obj = (__bridge_transfer id)_items[i];
        (void)obj;
    }
    free(_items);
}

- (NSArray *)subarrayWithRange:(NSRange)range {
    NSMutableArray *res = [NSMutableArray array];
    NSUInteger end = range.location + range.length;
    if (end > _count) end = _count;
    for (NSUInteger i = range.location; i < end; i++) {
        [res addObject:(__bridge id)_items[i]];
    }
    return res;
}

- (NSArray *)arrayByAddingObject:(id)anObject {
    NSMutableArray *res = [NSMutableArray arrayWithArray:self];
    if (anObject) [res addObject:anObject];
    return res;
}

- (NSArray *)sortedArrayUsingSelector:(SEL)comparator {
    return [self sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        if (!obj1 || !comparator) return NSOrderedSame;
        IMP imp = class_getMethodImplementation(object_getClass(obj1), comparator);
        if (!imp) return NSOrderedSame;
        return ((NSComparisonResult (*)(id, SEL, id))(void *)imp)(obj1, comparator, obj2);
    }];
}

- (void)enumerateObjectsUsingBlock:(void (^)(id obj, NSUInteger idx, BOOL *stop))block {
    if (!block) return;
    BOOL stop = NO;
    for (NSUInteger i = 0; i < _count && !stop; i++) {
        block((__bridge id)_items[i], i, &stop);
    }
}

- (NSUInteger)count {
    return _count;
}

- (id)firstObject {
    return _count > 0 ? [self objectAtIndex:0] : nil;
}

- (id)lastObject {
    return _count > 0 ? [self objectAtIndex:_count - 1] : nil;
}

- (id)objectAtIndex:(NSUInteger)index {
    if (index >= _count || !_items) return nil;
    return (__bridge id)_items[index];
}

- (id)objectAtIndexedSubscript:(NSUInteger)idx {
    return [self objectAtIndex:idx];
}

- (NSUInteger)indexOfObject:(id)anObject {
    for (NSUInteger i = 0; i < _count; i++) {
        id item = (__bridge id)_items[i];
        if (item == anObject || [item isEqual:anObject]) {
            return i;
        }
    }
    return (NSUInteger)NSNotFound;
}

- (BOOL)containsObject:(id)anObject {
    return [self indexOfObject:anObject] != (NSUInteger)NSNotFound;
}

/* The common search: calls the block for the indexes of the set (all of the array for nil) in order, or in reverse
   order, until it sets *stop; every index for which it returns YES goes to `found`, and with `firstOnly` the search
   ends at the first. Indexes which are out of the array are skipped (AppKit's Foundation raises). */
- (void)_cr_searchIndexes:(NSIndexSet *)indexSet
                  options:(NSEnumerationOptions)opts
                    block:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate
                 firstOnly:(BOOL)firstOnly
                    found:(NSMutableIndexSet *)found {
    if (!predicate) return;
    NSMutableArray *order = [NSMutableArray array];
    NSUInteger count = _count;
    if (indexSet) {
        for (NSUInteger i = indexSet.firstIndex; i != (NSUInteger)NSNotFound; i = [indexSet indexGreaterThanIndex:i]) {
            if (i < count) [order addObject:@(i)];
        }
    }
    else {
        for (NSUInteger i = 0; i < count; i++) [order addObject:@(i)];
    }
    BOOL reverse = (opts & NSEnumerationReverse) != 0;
    BOOL stop = NO;
    for (NSUInteger n = 0; n < order.count && !stop; n++) {
        NSUInteger idx = [order[reverse ? order.count - 1 - n : n] unsignedIntegerValue];
        if (predicate([self objectAtIndex:idx], idx, &stop)) {
            [found addIndex:idx];
            if (firstOnly) return;
        }
    }
}

- (NSUInteger)indexOfObjectAtIndexes:(NSIndexSet *)indexSet options:(NSEnumerationOptions)opts passingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
    [self _cr_searchIndexes:indexSet options:opts block:predicate firstOnly:YES found:found];
    return found.count ? found.firstIndex : (NSUInteger)NSNotFound;
}

- (NSUInteger)indexOfObjectWithOptions:(NSEnumerationOptions)opts passingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
    [self _cr_searchIndexes:nil options:opts block:predicate firstOnly:YES found:found];
    return found.count ? found.firstIndex : (NSUInteger)NSNotFound;
}

- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    return [self indexOfObjectWithOptions:0 passingTest:predicate];
}

- (NSIndexSet *)indexesOfObjectsAtIndexes:(NSIndexSet *)indexSet options:(NSEnumerationOptions)opts passingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
    [self _cr_searchIndexes:indexSet options:opts block:predicate firstOnly:NO found:found];
    return found;
}

- (NSIndexSet *)indexesOfObjectsWithOptions:(NSEnumerationOptions)opts passingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
    [self _cr_searchIndexes:nil options:opts block:predicate firstOnly:NO found:found];
    return found;
}

- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id obj, NSUInteger idx, BOOL *stop))predicate {
    return [self indexesOfObjectsWithOptions:0 passingTest:predicate];
}

- (NSArray *)sortedArrayUsingComparator:(NSComparator)cmptr {
    /* (it keeps the objects until the end, whatever the comparator does to the receiver) */
    __attribute__((objc_precise_lifetime)) NSMutableArray *res = [self mutableCopy];
    NSUInteger n = res.count;
    if (!cmptr || n < 2) return res;
    /* Stable merge sort, bottom up. Callers often return a strcmp-style value of any magnitude, so
       treat any positive result as NSOrderedDescending (as AppKit does), not only 1. */
    void **buffer = (void **)malloc(2 * n * sizeof(void *));
    if (!buffer) abort();
    void **from = buffer, **to = buffer + n;
    for (NSUInteger i = 0; i < n; i++) from[i] = (__bridge void *)[res objectAtIndex:i];
    for (NSUInteger width = 1; width < n; width = width > n / 2 ? n : 2 * width) {
        for (NSUInteger start = 0; start < n;) {
            NSUInteger middle = n - start > width ? start + width : n;
            NSUInteger end = n - middle > width ? middle + width : n;
            NSUInteger left = start, right = middle, out = start;
            /* (two runs which are in order already take one comparison) */
            if (middle < end && (NSInteger)cmptr((__bridge id)from[middle - 1], (__bridge id)from[middle]) > 0) {
                while (left < middle && right < end) {
                    BOOL swap = (NSInteger)cmptr((__bridge id)from[left], (__bridge id)from[right]) > 0;
                    to[out++] = swap ? from[right++] : from[left++];
                }
            }
            while (left < middle) to[out++] = from[left++];
            while (right < end) to[out++] = from[right++];
            start = end;
        }
        void **merged = to;
        to = from;
        from = merged;
    }
    NSMutableArray *sorted = [NSMutableArray arrayWithCapacity:n];
    for (NSUInteger i = 0; i < n; i++) [sorted addObject:(__bridge id)from[i]];
    free(buffer);
    return sorted;
}

- (NSString *)componentsJoinedByString:(NSString *)separator {
    NSMutableString *ms = [NSMutableString string];
    for (NSUInteger i = 0; i < _count; i++) {
        if (i > 0 && separator) {
            [ms appendString:separator];
        }
        id item = (__bridge id)_items[i];
        if (item) {
            [ms appendString:[item description]];
        }
    }
    return [ms copy];
}

/* "(\n    a,\n    b\n)" as Apple's: one item to a line, each indented one level more than the array */
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level {
    (void)locale;
    NSMutableString *text = [NSMutableString string];
    _cr_append_indent(text, level);
    [text appendString:@"(\n"];
    for (NSUInteger i = 0; i < _count; i++) {
        _cr_append_indent(text, level + 1);
        [text appendString:[(__bridge id)_items[i] _cr_descriptionInCollectionAtLevel:level + 1]];
        [text appendString:i + 1 < _count ? @",\n" : @"\n"];
    }
    _cr_append_indent(text, level);
    [text appendString:@")"];
    return text;
}

- (NSString *)descriptionWithLocale:(id)locale {
    return [self descriptionWithLocale:locale indent:0];
}

- (NSString *)description {
    return [self descriptionWithLocale:nil indent:0];
}

- (NSEnumerator *)objectEnumerator {
    NSMutableArray *snapshot = [NSMutableArray arrayWithCapacity:_count];
    for (NSUInteger i = 0; i < _count; i++) {
        [snapshot addObject:(__bridge id)_items[i]];
    }
    return [[NSEnumerator alloc] initWithSnapshot:snapshot];
}

- (NSEnumerator *)reverseObjectEnumerator {
    NSMutableArray *snapshot = [NSMutableArray arrayWithCapacity:_count];
    for (NSUInteger i = _count; i > 0; i--) {
        [snapshot addObject:(__bridge id)_items[i - 1]];
    }
    return [[NSEnumerator alloc] initWithSnapshot:snapshot];
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    NSMutableArray *m = [NSMutableArray arrayWithCapacity:_count];
    for (NSUInteger i = 0; i < _count; i++) {
        [m addObject:(__bridge id)_items[i]];
    }
    return m;
}

/* As in Foundation: an immutable array is its own copy, of a mutable one the copy is an immutable snapshot */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (![self isKindOfClass:[NSMutableArray class]]) return self;
    return [NSArray arrayWithArray:self];
}

- (BOOL)isEqualToArray:(NSArray *)other {
    if (self == other) return YES;
    if (!other || _count != other->_count) return NO;
    for (NSUInteger i = 0; i < _count; i++) {
        id a = (__bridge id)_items[i], b = (__bridge id)other->_items[i];
        if (a != b && ![a isEqual:b]) return NO;
    }
    return YES;
}

/* As in Foundation: arrays with equal objects in the same order are equal, mutable or not, and the hash is the count */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSArray class]]) return NO;
    return [self isEqualToArray:object];
}

- (NSUInteger)hash {
    return _count;
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    NSUInteger idx = (NSUInteger)state->state;
    if (idx >= _count || !_items) return 0;
    NSUInteger copied = 0;
    while (idx < _count && copied < len) {
        buffer[copied++] = (__bridge id)_items[idx++];
    }
    state->state = (unsigned long)idx;
    state->itemsPtr = buffer;
    state->mutationsPtr = &_mutations;
    return copied;
}

@end

@implementation NSMutableArray

- (void)addObjectsFromArray:(NSArray *)otherArray {
    for (id obj in otherArray) {
        [self addObject:obj];
    }
}

- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    if (!indexes || indexes.count == 0) return;
    NSMutableArray *kept = [NSMutableArray array];
    for (NSUInteger i = 0; i < _count; i++) {
        if (![indexes containsIndex:i]) {
            [kept addObject:(__bridge id)_items[i]];
        }
    }
    [self removeAllObjects];
    [self addObjectsFromArray:kept];
}

- (void)sortUsingComparator:(NSComparator)cmptr {
    NSArray *sorted = [self sortedArrayUsingComparator:cmptr];
    [self removeAllObjects];
    [self addObjectsFromArray:sorted];
}

- (void)sortUsingSelector:(SEL)comparator {
    NSArray *sorted = [self sortedArrayUsingSelector:comparator];
    [self removeAllObjects];
    [self addObjectsFromArray:sorted];
}

+ (instancetype)arrayWithCapacity:(NSUInteger)numItems {
    return [[self alloc] initWithCapacity:numItems];
}

- (instancetype)initWithCapacity:(NSUInteger)numItems {
    self = [super init];
    if (self && numItems > 0) {
        _items = (void **)calloc(numItems, sizeof(void *));
        _capacity = _items ? numItems : 0;
    }
    return self;
}

- (void)_ensureCapacity:(NSUInteger)needed {
    if (needed <= _capacity) return;
    NSUInteger newCap = _capacity ? _capacity * 2 : 8;
    while (newCap < needed) newCap *= 2;
    void **next = (void **)realloc(_items, newCap * sizeof(void *));
    if (next) {
        _items = next;
        _capacity = newCap;
    }
}

- (void)addObject:(id)anObject {
    if (!anObject) return;
    [self _ensureCapacity:_count + 1];
    if (_items) {
        _items[_count++] = (__bridge_retained void *)anObject;
        _mutations++;
    }
}

- (void)insertObject:(id)anObject atIndex:(NSUInteger)index {
    if (!anObject || index > _count) return;
    [self _ensureCapacity:_count + 1];
    if (_items) {
        if (index < _count) {
            memmove(&_items[index + 1], &_items[index], (_count - index) * sizeof(void *));
        }
        _items[index] = (__bridge_retained void *)anObject;
        _count++;
        _mutations++;
    }
}

- (void)removeObjectAtIndex:(NSUInteger)index {
    if (index >= _count || !_items) return;
    id old = (__bridge_transfer id)_items[index];
    (void)old;
    if (index + 1 < _count) {
        memmove(&_items[index], &_items[index + 1], (_count - index - 1) * sizeof(void *));
    }
    _count--;
    _mutations++;
}

- (void)removeObject:(id)anObject {
    NSUInteger idx = [self indexOfObject:anObject];
    if (idx != (NSUInteger)NSNotFound) {
        [self removeObjectAtIndex:idx];
    }
}

- (void)removeLastObject {
    if (_count > 0) {
        [self removeObjectAtIndex:_count - 1];
    }
}

- (void)removeAllObjects {
    for (NSUInteger i = 0; i < _count; i++) {
        id old = (__bridge_transfer id)_items[i];
        (void)old;
    }
    _count = 0;
    _mutations++;
}

- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)anObject {
    if (index >= _count || !anObject || !_items) return;
    id old = (__bridge_transfer id)_items[index];
    (void)old;
    _items[index] = (__bridge_retained void *)anObject;
    _mutations++;
}

- (void)setObject:(id)obj atIndexedSubscript:(NSUInteger)idx {
    if (idx == _count) {
        [self addObject:obj];
    } else {
        [self replaceObjectAtIndex:idx withObject:obj];
    }
}

@end

/* --- NSSortDescriptor --- */

/* (NSKeyedArchiver.m) */
@interface NSCoder (CREncodingFailure)
- (void)_cr_cannotEncode;
@end

@implementation NSSortDescriptor {
    NSString *_key;
    BOOL _ascending;
    SEL _selector;
    NSComparator _comparator;
    BOOL _evaluationDisabled; /* from an archive decoded with secure coding, until allowEvaluation */
}

+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending {
    return [[self alloc] initWithKey:key ascending:ascending selector:NULL];
}

+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector {
    return [[self alloc] initWithKey:key ascending:ascending selector:selector];
}

+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)cmptr {
    return [[self alloc] initWithKey:key ascending:ascending comparator:cmptr];
}

- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending {
    return [self initWithKey:key ascending:ascending selector:NULL];
}

- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector {
    self = [super init];
    if (self) {
        _key = [key copy];
        _ascending = ascending;
        _selector = selector ? selector : @selector(compare:);
    }
    return self;
}

- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)cmptr {
    self = [super init];
    if (self) {
        _key = [key copy];
        _ascending = ascending;
        _comparator = [cmptr copy];
    }
    return self;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

+ (BOOL)supportsSecureCoding { return YES; }

- (void)encodeWithCoder:(NSCoder *)coder {
    if (_comparator) {
        [coder _cr_cannotEncode]; /* a block has no archived form */
        return;
    }
    [coder encodeObject:_key forKey:@"NSKey"];
    [coder encodeBool:_ascending forKey:@"NSAscending"];
    [coder encodeObject:NSStringFromSelector(_selector) forKey:@"NSSelector"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *selector = [coder decodeObjectOfClass:[NSString class] forKey:@"NSSelector"];
    self = [self initWithKey:[coder decodeObjectOfClass:[NSString class] forKey:@"NSKey"]
                   ascending:[coder decodeBoolForKey:@"NSAscending"]
                    selector:selector.length > 0 ? NSSelectorFromString(selector) : NULL];
    if (self) _evaluationDisabled = coder.requiresSecureCoding;
    return self;
}

- (void)allowEvaluation { _evaluationDisabled = NO; }

- (NSString *)key { return _key; }
- (BOOL)ascending { return _ascending; }
- (SEL)selector { return _comparator ? NULL : _selector; }

- (NSComparator)comparator { return _comparator; }

- (id)reversedSortDescriptor {
    if (_comparator) return [[NSSortDescriptor alloc] initWithKey:_key ascending:!_ascending comparator:_comparator];
    return [[NSSortDescriptor alloc] initWithKey:_key ascending:!_ascending selector:_selector];
}

- (NSComparisonResult)compareObject:(id)object1 toObject:(id)object2 {
    if (_evaluationDisabled) {
        /* (Apple's raises NSInternalInconsistencyException) */
        fprintf(stderr, "[Foundation] a sort descriptor from a secure archive is used without allowEvaluation\n");
        abort();
    }
    id a = _key ? [object1 valueForKeyPath:_key] : object1;
    id b = _key ? [object2 valueForKeyPath:_key] : object2;
    if (a == [NSNull null]) a = nil;
    if (b == [NSNull null]) b = nil;
    NSComparisonResult r;
    if (!a || !b) {
        r = a == b ? NSOrderedSame : !a ? NSOrderedAscending : NSOrderedDescending;
    } else if (_comparator) {
        r = _comparator(a, b);
    } else {
        IMP imp = class_getMethodImplementation(object_getClass(a), _selector);
        r = ((NSComparisonResult (*)(id, SEL, id))(void *)imp)(a, _selector, b);
    }
    /* any negative or positive result counts (callers often return a strcmp-style value) */
    NSInteger v = (NSInteger)r;
    r = v < 0 ? NSOrderedAscending : v > 0 ? NSOrderedDescending : NSOrderedSame;
    if (!_ascending) r = (NSComparisonResult)-(NSInteger)r;
    return r;
}

/* (immutable: the copy of NSObject, the object itself, is right) */

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSSortDescriptor class]]) return NO;
    NSSortDescriptor *other = object;
    return (_key == other->_key || [_key isEqualToString:other->_key]) && _ascending == other->_ascending &&
        sel_isEqual(_selector, other->_selector) && _comparator == other->_comparator;
}

- (NSUInteger)hash {
    return [_key hash] ^ (NSUInteger)_ascending;
}

/* "(key, ascending, NO, compare:)" as Apple's ("BLOCK(0x...)" for a comparator) */
- (NSString *)description {
    /* (not %p, which is written without "0x" on Windows) */
    NSString *how = _comparator ? [NSString stringWithFormat:@"BLOCK(0x%llx)", (unsigned long long)(uintptr_t)(__bridge void *)_comparator]
                                : [NSString stringWithUTF8String:sel_getName(_selector)];
    return [NSString stringWithFormat:@"(%@, %@, NO, %@)", _key ?: @"", _ascending ? @"ascending" : @"descending", how];
}

@end

@implementation NSArray (NSSortDescriptorSorting)

- (NSArray *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors {
    NSArray *descriptors = [sortDescriptors copy];
    return [self sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        for (NSSortDescriptor *descriptor in descriptors) {
            NSComparisonResult r = [descriptor compareObject:obj1 toObject:obj2];
            if (r != NSOrderedSame) return r;
        }
        return NSOrderedSame;
    }];
}

@end

@implementation NSMutableArray (NSSortDescriptorSorting)

- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors {
    NSArray *sorted = [self sortedArrayUsingDescriptors:sortDescriptors];
    [self removeAllObjects];
    [self addObjectsFromArray:sorted];
}

@end

/* --- NSDictionary & NSMutableDictionary --- */

@implementation NSDictionary {
@protected
    void **_keys;
    void **_values;
    NSUInteger _count;
    NSUInteger _capacity;
    unsigned long _mutations;
}

+ (instancetype)dictionary {
    return [[self alloc] init];
}

/* The storage is the dictionary's own, so an immutable NSDictionary is filled here, and NSMutableDictionary changes
   it through the same two methods */
- (void)_ensureCapacity:(NSUInteger)needed {
    if (needed <= _capacity) return;
    NSUInteger newCap = _capacity ? _capacity * 2 : 8;
    while (newCap < needed) newCap *= 2;
    void **nk = (void **)realloc(_keys, newCap * sizeof(void *));
    if (nk) _keys = nk;
    void **nv = (void **)realloc(_values, newCap * sizeof(void *));
    if (nv) _values = nv;
    if (nk && nv) _capacity = newCap;
}

/* Sets the value of the key, adding the key (copied) when it is not in yet */
- (void)_putObject:(id)anObject forKey:(id)aKey {
    for (NSUInteger i = 0; i < _count; i++) {
        id k = (__bridge id)_keys[i];
        if (k == aKey || [k isEqual:aKey]) {
            id oldV = (__bridge_transfer id)_values[i];
            (void)oldV;
            _values[i] = (__bridge_retained void *)anObject;
            _mutations++;
            return;
        }
    }
    [self _ensureCapacity:_count + 1];
    if (_count < _capacity) {
        id keyCopy = [aKey copy];
        _keys[_count] = (__bridge_retained void *)keyCopy;
        _values[_count] = (__bridge_retained void *)anObject;
        _count++;
        _mutations++;
    }
}

+ (instancetype)dictionaryWithObjects:(const id *)objects
                              forKeys:(const id *)keys
                                count:(NSUInteger)cnt {
    NSDictionary *d = [[self alloc] init];
    [d _ensureCapacity:cnt];
    for (NSUInteger i = 0; i < cnt; i++) {
        if (keys[i] && objects[i]) {
            [d _putObject:objects[i] forKey:keys[i]];
        }
    }
    return d;
}

/* The pairs value, key of the list up to the first nil value or key */
- (void)_cr_putObjectsAndKeys:(id)firstObject list:(va_list)args {
    for (id object = firstObject; object; object = va_arg(args, id)) {
        id key = va_arg(args, id);
        if (!key) break; /* (Apple's raises: the key of the pair is nil) */
        [self _putObject:object forKey:key];
    }
}

+ (instancetype)dictionaryWithObjectsAndKeys:(id)firstObject, ... {
    NSDictionary *d = [[self alloc] init];
    va_list args;
    va_start(args, firstObject);
    [d _cr_putObjectsAndKeys:firstObject list:args];
    va_end(args);
    return d;
}

- (instancetype)initWithObjectsAndKeys:(id)firstObject, ... {
    self = [self init];
    if (self) {
        va_list args;
        va_start(args, firstObject);
        [self _cr_putObjectsAndKeys:firstObject list:args];
        va_end(args);
    }
    return self;
}

+ (instancetype)dictionaryWithDictionary:(NSDictionary *)dict {
    NSDictionary *d = [[self alloc] init];
    if (!dict) return d;
    [d _ensureCapacity:dict->_count];
    for (NSUInteger i = 0; i < dict->_count; i++) {
        [d _putObject:(__bridge id)dict->_values[i] forKey:(__bridge id)dict->_keys[i]];
    }
    return d;
}

- (BOOL)isEqualToDictionary:(NSDictionary *)other {
    if (self == other) return YES;
    if (!other || _count != other->_count) return NO;
    for (NSUInteger i = 0; i < _count; i++) {
        id value = [other objectForKey:(__bridge id)_keys[i]];
        id mine = (__bridge id)_values[i];
        if (!value || !(value == mine || [mine isEqual:value])) return NO;
    }
    return YES;
}

/* As in Foundation: dictionaries with equal keys and values are equal, mutable or not, and the hash is the count */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSDictionary class]]) return NO;
    return [self isEqualToDictionary:object];
}

- (NSUInteger)hash {
    return _count;
}

- (void)dealloc {
    for (NSUInteger i = 0; i < _count; i++) {
        id k = (__bridge_transfer id)_keys[i];
        id v = (__bridge_transfer id)_values[i];
        (void)k;
        (void)v;
    }
    free(_keys);
    free(_values);
}

- (NSUInteger)count {
    return _count;
}

- (id)objectForKey:(id)aKey {
    if (!aKey) return nil;
    for (NSUInteger i = 0; i < _count; i++) {
        id k = (__bridge id)_keys[i];
        if (k == aKey || [k isEqual:aKey]) {
            return (__bridge id)_values[i];
        }
    }
    return nil;
}

- (id)objectForKeyedSubscript:(id)key {
    return [self objectForKey:key];
}

- (NSArray *)allKeys {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:_count];
    for (NSUInteger i = 0; i < _count; i++) {
        [arr addObject:(__bridge id)_keys[i]];
    }
    return arr;
}

- (NSArray *)allValues {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:_count];
    for (NSUInteger i = 0; i < _count; i++) {
        [arr addObject:(__bridge id)_values[i]];
    }
    return arr;
}

- (NSEnumerator *)keyEnumerator {
    return [[NSEnumerator alloc] initWithSnapshot:[self allKeys]];
}

- (NSEnumerator *)objectEnumerator {
    return [[NSEnumerator alloc] initWithSnapshot:[self allValues]];
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [NSMutableDictionary dictionaryWithDictionary:self];
}

/* As in Foundation: an immutable dictionary is its own copy, of a mutable one the copy is an immutable snapshot */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (![self isKindOfClass:[NSMutableDictionary class]]) return self;
    return [NSDictionary dictionaryWithDictionary:self];
}

/* "{\n    key = value;\n}" as Apple's: one entry to a line, each indented one level more than the dictionary; the keys
   in the order of compare: when they are all strings or all numbers, else in the order of the dictionary */
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level {
    (void)locale;
    NSArray *keys = [self allKeys];
    BOOL strings = YES, numbers = YES;
    for (id key in keys) {
        strings = strings && [key isKindOfClass:[NSString class]];
        numbers = numbers && [key isKindOfClass:[NSNumber class]];
    }
    if (keys.count > 1 && (strings || numbers)) keys = [keys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableString *text = [NSMutableString string];
    _cr_append_indent(text, level);
    [text appendString:@"{\n"];
    for (id key in keys) {
        _cr_append_indent(text, level + 1);
        [text appendString:[key _cr_descriptionInCollectionAtLevel:level + 1]];
        [text appendString:@" = "];
        [text appendString:[[self objectForKey:key] _cr_descriptionInCollectionAtLevel:level + 1]];
        [text appendString:@";\n"];
    }
    _cr_append_indent(text, level);
    [text appendString:@"}"];
    return text;
}

- (NSString *)descriptionWithLocale:(id)locale {
    return [self descriptionWithLocale:locale indent:0];
}

- (NSString *)description {
    return [self descriptionWithLocale:nil indent:0];
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    NSUInteger idx = (NSUInteger)state->state;
    if (idx >= _count || !_keys) return 0;
    NSUInteger copied = 0;
    while (idx < _count && copied < len) {
        buffer[copied++] = (__bridge id)_keys[idx++];
    }
    state->state = (unsigned long)idx;
    state->itemsPtr = buffer;
    state->mutationsPtr = &_mutations;
    return copied;
}

@end

@implementation NSMutableDictionary

+ (instancetype)dictionaryWithCapacity:(NSUInteger)numItems {
    return [[self alloc] initWithCapacity:numItems];
}

- (instancetype)initWithCapacity:(NSUInteger)numItems {
    self = [super init];
    if (self && numItems > 0) {
        _keys = (void **)calloc(numItems, sizeof(void *));
        _values = (void **)calloc(numItems, sizeof(void *));
        _capacity = (_keys && _values) ? numItems : 0;
    }
    return self;
}

- (void)setObject:(id)anObject forKey:(id)aKey {
    if (!aKey) return;
    if (!anObject) {
        [self removeObjectForKey:aKey];
        return;
    }
    [self _putObject:anObject forKey:aKey];
}

- (void)setObject:(id)obj forKeyedSubscript:(id)key {
    [self setObject:obj forKey:key];
}

- (void)removeObjectForKey:(id)aKey {
    if (!aKey) return;
    for (NSUInteger i = 0; i < _count; i++) {
        id k = (__bridge id)_keys[i];
        if (k == aKey || [k isEqual:aKey]) {
            id oldK = (__bridge_transfer id)_keys[i];
            id oldV = (__bridge_transfer id)_values[i];
            (void)oldK;
            (void)oldV;
            if (i + 1 < _count) {
                memmove(&_keys[i], &_keys[i + 1], (_count - i - 1) * sizeof(void *));
                memmove(&_values[i], &_values[i + 1], (_count - i - 1) * sizeof(void *));
            }
            _count--;
            _mutations++;
            return;
        }
    }
}

- (void)removeAllObjects {
    for (NSUInteger i = 0; i < _count; i++) {
        id oldK = (__bridge_transfer id)_keys[i];
        id oldV = (__bridge_transfer id)_values[i];
        (void)oldK;
        (void)oldV;
    }
    _count = 0;
    _mutations++;
}

@end

/* --- NSIndexSet & NSMutableIndexSet --- */

/* The position of the first index which is not less than value (count: there is none), by bisection */
static NSUInteger index_lower_bound(const NSUInteger *indices, NSUInteger count, NSUInteger value) {
    NSUInteger low = 0, high = count;
    while (low < high) {
        NSUInteger mid = low + (high - low) / 2;
        if (indices[mid] < value) {
            low = mid + 1;
        }
        else {
            high = mid;
        }
    }
    return low;
}

@implementation NSIndexSet {
@protected
    NSUInteger *_indices;
    NSUInteger _count;
    NSUInteger _capacity;
}

+ (instancetype)indexSet {
    return [[self alloc] init];
}

+ (instancetype)indexSetWithIndex:(NSUInteger)value {
    return [[self alloc] initWithIndex:value];
}

- (instancetype)initWithIndex:(NSUInteger)value {
    self = [super init];
    if (self) {
        _indices = (NSUInteger *)malloc(sizeof(NSUInteger));
        if (_indices) {
            _indices[0] = value;
            _count = 1;
            _capacity = 1;
        }
    }
    return self;
}

+ (instancetype)indexSetWithIndexesInRange:(NSRange)range {
    NSMutableIndexSet *s = [[NSMutableIndexSet alloc] init];
    [s addIndexesInRange:range];
    return s;
}

- (void)dealloc {
    free(_indices);
}

- (NSUInteger)count { return _count; }

- (NSUInteger)firstIndex {
    return _count > 0 ? _indices[0] : (NSUInteger)NSNotFound;
}

- (NSUInteger)lastIndex {
    return _count > 0 ? _indices[_count - 1] : (NSUInteger)NSNotFound;
}

- (BOOL)containsIndex:(NSUInteger)value {
    NSUInteger pos = index_lower_bound(_indices, _count, value);
    return pos < _count && _indices[pos] == value;
}

- (NSUInteger)indexGreaterThanIndex:(NSUInteger)value {
    if (value == NSUIntegerMax) return (NSUInteger)NSNotFound;
    NSUInteger pos = index_lower_bound(_indices, _count, value + 1);
    return pos < _count ? _indices[pos] : (NSUInteger)NSNotFound;
}

- (void)enumerateIndexesUsingBlock:(void (^)(NSUInteger idx, BOOL *stop))block {
    if (!block) return;
    BOOL stop = NO;
    for (NSUInteger i = 0; i < _count && !stop; i++) {
        block(_indices[i], &stop);
    }
}

- (BOOL)isEqualToIndexSet:(NSIndexSet *)indexSet {
    if (indexSet == self) return YES;
    if (!indexSet || indexSet->_count != _count) return NO;
    return _count == 0 || memcmp(_indices, indexSet->_indices, _count * sizeof(NSUInteger)) == 0;
}

/* Index sets with the same indexes are equal, mutable or not, and have the same hash */
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSIndexSet class]]) return NO;
    return [self isEqualToIndexSet:object];
}

- (NSUInteger)hash {
    uint64_t h = 1469598103934665603ULL; /* FNV-1a over the indexes */
    for (NSUInteger i = 0; i < _count; i++) {
        h = (h ^ (uint64_t)_indices[i]) * 1099511628211ULL;
    }
    return (NSUInteger)h;
}

/* A copy which does not change when this set does: this set itself if it cannot change */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if ([self class] == [NSIndexSet class]) return self;
    NSIndexSet *copy = [[NSIndexSet alloc] init];
    if (_count > 0) {
        copy->_indices = (NSUInteger *)malloc(_count * sizeof(NSUInteger));
        if (!copy->_indices) return copy;
        memcpy(copy->_indices, _indices, _count * sizeof(NSUInteger));
        copy->_count = copy->_capacity = _count;
    }
    return copy;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    NSMutableIndexSet *copy = [[NSMutableIndexSet alloc] init];
    [copy addIndexes:self];
    return copy;
}

- (NSUInteger)countOfIndexesInRange:(NSRange)range {
    if (range.length == 0) return 0;
    NSUInteger from = index_lower_bound(_indices, _count, range.location);
    NSUInteger end = range.location + range.length;
    NSUInteger to = end < range.location ? _count : index_lower_bound(_indices, _count, end);
    return to > from ? to - from : 0;
}

@end

@implementation NSMutableIndexSet

- (void)addIndexes:(NSIndexSet *)indexSet {
    if (!indexSet || indexSet == self) return;
    for (NSUInteger i = indexSet.firstIndex; i != (NSUInteger)NSNotFound; i = [indexSet indexGreaterThanIndex:i]) {
        [self addIndex:i];
    }
}

- (void)removeIndexes:(NSIndexSet *)indexSet {
    if (!indexSet) return;
    if (indexSet == self) {
        [self removeAllIndexes];
        return;
    }
    for (NSUInteger i = indexSet.firstIndex; i != (NSUInteger)NSNotFound; i = [indexSet indexGreaterThanIndex:i]) {
        [self removeIndex:i];
    }
}

- (void)removeIndexesInRange:(NSRange)range {
    if (range.length == 0) return;
    NSUInteger from = index_lower_bound(_indices, _count, range.location);
    NSUInteger end = range.location + range.length;
    NSUInteger to = end < range.location ? _count : index_lower_bound(_indices, _count, end);
    if (to <= from) return;
    if (to < _count) memmove(&_indices[from], &_indices[to], (_count - to) * sizeof(NSUInteger));
    _count -= to - from;
}

- (void)shiftIndexesStartingAtIndex:(NSUInteger)index by:(NSInteger)delta {
    if (delta == 0) return;
    if (delta < 0) {
        NSUInteger down = (NSUInteger)(-delta);
        NSUInteger low = index > down ? index - down : 0;
        [self removeIndexesInRange:NSMakeRange(low, index - low)];
    }
    NSUInteger from = index_lower_bound(_indices, _count, index);
    for (NSUInteger i = from; i < _count; i++) _indices[i] = (NSUInteger)((NSInteger)_indices[i] + delta);
}

- (void)addIndex:(NSUInteger)value {
    /* (appending in order, the usual way sets are built, is the first test) */
    NSUInteger pos = (_count == 0 || _indices[_count - 1] < value) ? _count : index_lower_bound(_indices, _count, value);
    if (pos < _count && _indices[pos] == value) return;
    if (_count == _capacity) {
        NSUInteger newCap = _capacity ? _capacity * 2 : 16;
        NSUInteger *next = (NSUInteger *)realloc(_indices, newCap * sizeof(NSUInteger));
        if (!next) return;
        _indices = next;
        _capacity = newCap;
    }
    if (pos < _count) {
        memmove(&_indices[pos + 1], &_indices[pos], (_count - pos) * sizeof(NSUInteger));
    }
    _indices[pos] = value;
    _count++;
}

- (void)addIndexesInRange:(NSRange)range {
    for (NSUInteger i = 0; i < range.length; i++) {
        [self addIndex:range.location + i];
    }
}

- (void)removeIndex:(NSUInteger)value {
    NSUInteger i = index_lower_bound(_indices, _count, value);
    if (i < _count && _indices[i] == value) {
        if (i + 1 < _count) {
            memmove(&_indices[i], &_indices[i + 1], (_count - i - 1) * sizeof(NSUInteger));
        }
        _count--;
    }
}

- (void)removeAllIndexes {
    _count = 0;
}

@end
