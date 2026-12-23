/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#import "_CRUtf.h"
#import "_CRCharSetTables.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

#define CR_CHARSET_MAX 0x10FFFFu
#define CR_RUN_STRIDE2 0x80000000u /* see _CRCharSetTables.h */

/* --- The ranges --- */

/* A sorted list of disjoint ranges {first, last} (inclusive) which do not touch each other: the code points
   are the members */
typedef struct {
    uint32_t (*range)[2];
    size_t count, capacity;
} CRRanges;

static void _cr_ranges_free(CRRanges *r) {
    free(r->range);
    r->range = NULL;
    r->count = r->capacity = 0;
}

/* Make room for one more range; NO when out of memory */
static BOOL _cr_ranges_reserve(CRRanges *r, size_t extra) {
    if (r->count + extra <= r->capacity) return YES;
    size_t capacity = r->capacity ? r->capacity * 2 : 8;
    while (capacity < r->count + extra) capacity *= 2;
    void *grown = realloc(r->range, capacity * sizeof(r->range[0]));
    if (!grown) return NO;
    r->range = grown;
    r->capacity = capacity;
    return YES;
}

/* The index of the first range which ends at or after cp (r->count when none) */
static size_t _cr_ranges_find(const CRRanges *r, uint32_t cp) {
    size_t low = 0, high = r->count;
    while (low < high) {
        size_t mid = low + (high - low) / 2;
        if (r->range[mid][1] < cp) low = mid + 1;
        else high = mid;
    }
    return low;
}

static BOOL _cr_ranges_contains(const CRRanges *r, uint32_t cp) {
    size_t i = _cr_ranges_find(r, cp);
    return i < r->count && r->range[i][0] <= cp;
}

/* Adds first ... last (clamped to the code space) */
static void _cr_ranges_add(CRRanges *r, uint32_t first, uint32_t last) {
    if (first > last || first > CR_CHARSET_MAX) return;
    if (last > CR_CHARSET_MAX) last = CR_CHARSET_MAX;
    /* the ranges which overlap or touch [first, last] become one */
    size_t from = first > 0 ? _cr_ranges_find(r, first - 1) : 0;
    size_t to = from;
    while (to < r->count && (last == CR_CHARSET_MAX || r->range[to][0] <= last + 1)) to++;
    if (to > from) {
        if (r->range[from][0] < first) first = r->range[from][0];
        if (r->range[to - 1][1] > last) last = r->range[to - 1][1];
    }
    size_t replaced = to - from;
    if (replaced == 0 && !_cr_ranges_reserve(r, 1)) return;
    if (replaced == 0) {
        memmove(r->range + from + 1, r->range + from, (r->count - from) * sizeof(r->range[0]));
        r->count++;
    } else if (replaced > 1) {
        memmove(r->range + from + 1, r->range + to, (r->count - to) * sizeof(r->range[0]));
        r->count -= replaced - 1;
    }
    r->range[from][0] = first;
    r->range[from][1] = last;
}

/* Removes first ... last */
static void _cr_ranges_remove(CRRanges *r, uint32_t first, uint32_t last) {
    if (first > last || first > CR_CHARSET_MAX) return;
    if (last > CR_CHARSET_MAX) last = CR_CHARSET_MAX;
    size_t from = _cr_ranges_find(r, first);
    if (from >= r->count || r->range[from][0] > last) return;
    size_t to = from;
    while (to < r->count && r->range[to][0] <= last) to++;
    /* ranges from ... to-1 overlap; the first may keep a part before `first`, the last a part behind `last` */
    uint32_t keepBefore[2] = { r->range[from][0], first - 1 };
    uint32_t keepAfter[2] = { last + 1, r->range[to - 1][1] };
    BOOL hasBefore = r->range[from][0] < first;
    BOOL hasAfter = r->range[to - 1][1] > last;
    size_t parts = (hasBefore ? 1 : 0) + (hasAfter ? 1 : 0);
    size_t replaced = to - from;
    if (parts > replaced && !_cr_ranges_reserve(r, parts - replaced)) return;
    if (parts != replaced) {
        memmove(r->range + from + parts, r->range + to, (r->count - to) * sizeof(r->range[0]));
        r->count = r->count - replaced + parts;
    }
    size_t at = from;
    if (hasBefore) { r->range[at][0] = keepBefore[0]; r->range[at][1] = keepBefore[1]; at++; }
    if (hasAfter) { r->range[at][0] = keepAfter[0]; r->range[at][1] = keepAfter[1]; }
}

static void _cr_ranges_invert(CRRanges *r) {
    CRRanges out = { NULL, 0, 0 };
    uint32_t next = 0; /* the first code point not yet decided */
    BOOL open = YES;   /* next <= CR_CHARSET_MAX */
    for (size_t i = 0; i < r->count && _cr_ranges_reserve(&out, 1); i++) {
        if (r->range[i][0] > next) {
            out.range[out.count][0] = next;
            out.range[out.count][1] = r->range[i][0] - 1;
            out.count++;
        }
        if (r->range[i][1] >= CR_CHARSET_MAX) { open = NO; break; }
        next = r->range[i][1] + 1;
    }
    if (open && _cr_ranges_reserve(&out, 1)) {
        out.range[out.count][0] = next;
        out.range[out.count][1] = CR_CHARSET_MAX;
        out.count++;
    }
    free(r->range);
    *r = out;
}

static void _cr_ranges_copy(CRRanges *to, const CRRanges *from) {
    _cr_ranges_free(to);
    if (from->count > 0 && _cr_ranges_reserve(to, from->count)) {
        memcpy(to->range, from->range, from->count * sizeof(from->range[0]));
        to->count = from->count;
    }
}

/* Adds the pairs of a table of _CRCharSetTables.h (n is the number of uint32 values) */
static void _cr_ranges_add_table(CRRanges *r, const uint32_t *table, size_t n) {
    for (size_t i = 0; i + 1 < n; i += 2) {
        uint32_t first = table[i], last = table[i + 1];
        if (last & CR_RUN_STRIDE2) {
            last &= ~CR_RUN_STRIDE2;
            for (uint32_t cp = first; cp <= last; cp += 2) _cr_ranges_add(r, cp, cp);
        } else {
            _cr_ranges_add(r, first, last);
        }
    }
}

/* Calls `edit` with every code point of the string */
static void _cr_each_code_point(NSString *string, void (^edit)(uint32_t cp)) {
    const char *s = [string UTF8String];
    size_t n = s ? strlen(s) : 0;
    while (n > 0) {
        uint32_t cp;
        size_t step = cr_utf8_decode(s, n, &cp);
        if (step == 0) break;
        edit(cp);
        s += step;
        n -= step;
    }
}

/* --- NSCharacterSet --- */

enum {
    CRSetControl, CRSetWhitespace, CRSetWhitespaceAndNewline, CRSetDigit, CRSetLetter, CRSetLower, CRSetUpper,
    CRSetNonBase, CRSetAlphanumeric, CRSetPunctuation, CRSetCapitalized, CRSetSymbol, CRSetNewline, CRSetCount
};

static const uint32_t cr_set_whitespace[] = {
    0x9, 0x9, 0x20, 0x20, 0xA0, 0xA0, 0x1680, 0x1680, 0x2000, 0x200B, 0x202F, 0x202F, 0x205F, 0x205F, 0x3000, 0x3000
};
static const uint32_t cr_set_whitespace_newline[] = {
    0x9, 0xD, 0x20, 0x20, 0x85, 0x85, 0xA0, 0xA0, 0x1680, 0x1680, 0x2000, 0x200B, 0x2028, 0x2029, 0x202F, 0x202F,
    0x205F, 0x205F, 0x3000, 0x3000
};
static const uint32_t cr_set_newline[] = { 0xA, 0xD, 0x85, 0x85, 0x2028, 0x2029 };

#define CR_TABLE(t) t, sizeof(t) / sizeof(t[0])

@interface NSCharacterSet () {
@protected
    CRRanges _set;
}
+ (NSCharacterSet *)cr_standardSet:(int)which;
- (instancetype)initCRWithRanges:(const CRRanges *)ranges;
@end

@implementation NSCharacterSet

+ (NSCharacterSet *)cr_standardSet:(int)which {
    static NSCharacterSet *shared[CRSetCount];
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    if (!shared[which]) {
        NSCharacterSet *set = [[NSCharacterSet alloc] init];
        CRRanges *r = &set->_set;
        switch (which) {
            case CRSetControl: _cr_ranges_add_table(r, CR_TABLE(cr_set_control)); break;
            case CRSetWhitespace: _cr_ranges_add_table(r, CR_TABLE(cr_set_whitespace)); break;
            case CRSetWhitespaceAndNewline: _cr_ranges_add_table(r, CR_TABLE(cr_set_whitespace_newline)); break;
            case CRSetDigit: _cr_ranges_add_table(r, CR_TABLE(cr_set_digit)); break;
            case CRSetLetter: _cr_ranges_add_table(r, CR_TABLE(cr_set_letter)); break;
            case CRSetLower: _cr_ranges_add_table(r, CR_TABLE(cr_set_lower)); break;
            case CRSetUpper: _cr_ranges_add_table(r, CR_TABLE(cr_set_upper)); break;
            case CRSetNonBase: _cr_ranges_add_table(r, CR_TABLE(cr_set_nonbase)); break;
            case CRSetAlphanumeric:
                _cr_ranges_add_table(r, CR_TABLE(cr_set_letter));
                _cr_ranges_add_table(r, CR_TABLE(cr_set_digit));
                _cr_ranges_add_table(r, CR_TABLE(cr_set_alnum_extra));
                break;
            case CRSetPunctuation: _cr_ranges_add_table(r, CR_TABLE(cr_set_punct)); break;
            case CRSetCapitalized: _cr_ranges_add_table(r, CR_TABLE(cr_set_capital)); break;
            case CRSetSymbol: _cr_ranges_add_table(r, CR_TABLE(cr_set_symbol)); break;
            default: _cr_ranges_add_table(r, CR_TABLE(cr_set_newline)); break;
        }
        shared[which] = set;
    }
    NSCharacterSet *set = shared[which];
    pthread_mutex_unlock(&lock);
    /* NSMutableCharacterSet answers a mutable copy */
    return [self isSubclassOfClass:[NSMutableCharacterSet class]] ? [set mutableCopy] : set;
}

+ (NSCharacterSet *)controlCharacterSet { return [self cr_standardSet:CRSetControl]; }
+ (NSCharacterSet *)whitespaceCharacterSet { return [self cr_standardSet:CRSetWhitespace]; }
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet { return [self cr_standardSet:CRSetWhitespaceAndNewline]; }
+ (NSCharacterSet *)decimalDigitCharacterSet { return [self cr_standardSet:CRSetDigit]; }
+ (NSCharacterSet *)letterCharacterSet { return [self cr_standardSet:CRSetLetter]; }
+ (NSCharacterSet *)lowercaseLetterCharacterSet { return [self cr_standardSet:CRSetLower]; }
+ (NSCharacterSet *)uppercaseLetterCharacterSet { return [self cr_standardSet:CRSetUpper]; }
+ (NSCharacterSet *)nonBaseCharacterSet { return [self cr_standardSet:CRSetNonBase]; }
+ (NSCharacterSet *)alphanumericCharacterSet { return [self cr_standardSet:CRSetAlphanumeric]; }
+ (NSCharacterSet *)punctuationCharacterSet { return [self cr_standardSet:CRSetPunctuation]; }
+ (NSCharacterSet *)capitalizedLetterCharacterSet { return [self cr_standardSet:CRSetCapitalized]; }
+ (NSCharacterSet *)symbolCharacterSet { return [self cr_standardSet:CRSetSymbol]; }
+ (NSCharacterSet *)newlineCharacterSet { return [self cr_standardSet:CRSetNewline]; }

+ (NSCharacterSet *)characterSetWithRange:(NSRange)aRange {
    NSCharacterSet *set = [[self alloc] init];
    if (aRange.length > 0 && aRange.location <= CR_CHARSET_MAX) {
        NSUInteger last = aRange.length - 1 > CR_CHARSET_MAX - aRange.location ? CR_CHARSET_MAX : aRange.location + aRange.length - 1;
        _cr_ranges_add(&set->_set, (uint32_t)aRange.location, (uint32_t)last);
    }
    return set;
}

+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)aString {
    NSCharacterSet *set = [[self alloc] init];
    CRRanges *ranges = &set->_set;
    _cr_each_code_point(aString, ^(uint32_t cp) { _cr_ranges_add(ranges, cp, cp); });
    return set;
}

- (instancetype)initCRWithRanges:(const CRRanges *)ranges {
    self = [super init];
    if (self) _cr_ranges_copy(&_set, ranges);
    return self;
}

- (void)dealloc {
    _cr_ranges_free(&_set);
}

- (BOOL)characterIsMember:(unichar)aCharacter {
    return _cr_ranges_contains(&_set, aCharacter);
}

- (BOOL)longCharacterIsMember:(UTF32Char)theLongChar {
    return theLongChar <= CR_CHARSET_MAX && _cr_ranges_contains(&_set, theLongChar);
}

- (BOOL)hasMemberInPlane:(uint8_t)thePlane {
    if (thePlane > 16) return NO;
    uint32_t first = (uint32_t)thePlane << 16;
    size_t i = _cr_ranges_find(&_set, first);
    return i < _set.count && _set.range[i][0] <= (first | 0xFFFFu);
}

- (BOOL)isSupersetOfSet:(NSCharacterSet *)theOtherSet {
    for (size_t i = 0; i < theOtherSet->_set.count; i++) {
        /* ranges which touch are one, so a range of the other set lies in one range of this one or not at all */
        size_t at = _cr_ranges_find(&_set, theOtherSet->_set.range[i][0]);
        if (at >= _set.count || _set.range[at][0] > theOtherSet->_set.range[i][0] ||
            _set.range[at][1] < theOtherSet->_set.range[i][1]) {
            return NO;
        }
    }
    return YES;
}

- (NSCharacterSet *)invertedSet {
    NSCharacterSet *set = [[NSCharacterSet alloc] initCRWithRanges:&_set];
    _cr_ranges_invert(&set->_set);
    return set;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[NSCharacterSet class]]) return NO;
    NSCharacterSet *other = object;
    return _set.count == other->_set.count &&
           (_set.count == 0 || memcmp(_set.range, other->_set.range, _set.count * sizeof(_set.range[0])) == 0);
}

- (NSUInteger)hash {
    uint64_t h = 1469598103934665603ULL; /* FNV-1a over the ranges */
    for (size_t i = 0; i < _set.count; i++) {
        h = (h ^ _set.range[i][0]) * 1099511628211ULL;
        h = (h ^ _set.range[i][1]) * 1099511628211ULL;
    }
    return (NSUInteger)h;
}

/* A set which cannot change is its own copy, of a mutable set the copy is an immutable snapshot */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (![self isKindOfClass:[NSMutableCharacterSet class]]) return self;
    return [[NSCharacterSet alloc] initCRWithRanges:&_set];
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [[NSMutableCharacterSet alloc] initCRWithRanges:&_set];
}

@end

/* --- NSMutableCharacterSet --- */

@implementation NSMutableCharacterSet

+ (NSMutableCharacterSet *)characterSetWithRange:(NSRange)aRange {
    return (NSMutableCharacterSet *)[super characterSetWithRange:aRange];
}

+ (NSMutableCharacterSet *)characterSetWithCharactersInString:(NSString *)aString {
    return (NSMutableCharacterSet *)[super characterSetWithCharactersInString:aString];
}

+ (NSMutableCharacterSet *)whitespaceCharacterSet {
    return (NSMutableCharacterSet *)[super whitespaceCharacterSet];
}

+ (NSMutableCharacterSet *)whitespaceAndNewlineCharacterSet {
    return (NSMutableCharacterSet *)[super whitespaceAndNewlineCharacterSet];
}

- (void)addCharactersInRange:(NSRange)aRange {
    if (aRange.length == 0 || aRange.location > CR_CHARSET_MAX) return;
    NSUInteger last = aRange.length - 1 > CR_CHARSET_MAX - aRange.location ? CR_CHARSET_MAX : aRange.location + aRange.length - 1;
    _cr_ranges_add(&_set, (uint32_t)aRange.location, (uint32_t)last);
}

- (void)removeCharactersInRange:(NSRange)aRange {
    if (aRange.length == 0 || aRange.location > CR_CHARSET_MAX) return;
    NSUInteger last = aRange.length - 1 > CR_CHARSET_MAX - aRange.location ? CR_CHARSET_MAX : aRange.location + aRange.length - 1;
    _cr_ranges_remove(&_set, (uint32_t)aRange.location, (uint32_t)last);
}

- (void)addCharactersInString:(NSString *)aString {
    _cr_each_code_point(aString, ^(uint32_t cp) { _cr_ranges_add(&self->_set, cp, cp); });
}

- (void)removeCharactersInString:(NSString *)aString {
    _cr_each_code_point(aString, ^(uint32_t cp) { _cr_ranges_remove(&self->_set, cp, cp); });
}

- (void)formUnionWithCharacterSet:(NSCharacterSet *)otherSet {
    CRRanges copy = { NULL, 0, 0 };
    _cr_ranges_copy(&copy, &otherSet->_set); /* (the other set may be this one) */
    for (size_t i = 0; i < copy.count; i++) _cr_ranges_add(&_set, copy.range[i][0], copy.range[i][1]);
    _cr_ranges_free(&copy);
}

- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)otherSet {
    /* what is in this set and not in the other: remove the other's complement */
    CRRanges outside = { NULL, 0, 0 };
    _cr_ranges_copy(&outside, &otherSet->_set);
    _cr_ranges_invert(&outside);
    for (size_t i = 0; i < outside.count; i++) _cr_ranges_remove(&_set, outside.range[i][0], outside.range[i][1]);
    _cr_ranges_free(&outside);
}

- (void)invert {
    _cr_ranges_invert(&_set);
}

@end
