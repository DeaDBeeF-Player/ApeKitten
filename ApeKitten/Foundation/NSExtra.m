/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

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

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    return [_storage countByEnumeratingWithState:state objects:buffer count:len];
}

@end

/* --- NSHashTable --- */

@implementation NSHashTable {
    NSMutableArray *_items;
}

+ (NSHashTable *)weakObjectsHashTable {
    return [[self alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSUInteger)count { return _items.count; }
- (NSArray *)allObjects { return [_items copy]; }
- (BOOL)containsObject:(id)anObject { return anObject && [_items containsObject:anObject]; }
- (void)addObject:(id)object { if (object && ![_items containsObject:object]) [_items addObject:object]; }
- (void)removeObject:(id)object { if (object) [_items removeObject:object]; }
- (void)removeAllObjects { [_items removeAllObjects]; }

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

@implementation NSScanner {
    NSString *_string;
}

+ (instancetype)scannerWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}

- (instancetype)initWithString:(NSString *)string {
    self = [super init];
    if (self) {
        _string = string ? [string copy] : @"";
        _scanLocation = 0;
    }
    return self;
}

- (NSString *)string { return _string; }

- (BOOL)isAtEnd {
    return _scanLocation >= _string.length;
}

- (void)_skipWhitespace {
    const char *s = [_string UTF8String];
    size_t len = strlen(s);
    while (_scanLocation < len && isspace((unsigned char)s[_scanLocation])) {
        _scanLocation++;
    }
}

- (BOOL)scanInt:(int *)result {
    NSInteger v = 0;
    if (![self scanInteger:&v]) return NO;
    if (result) *result = (int)v;
    return YES;
}

- (BOOL)scanInteger:(NSInteger *)result {
    [self _skipWhitespace];
    const char *s = [_string UTF8String];
    if (_scanLocation >= strlen(s)) return NO;
    char *end = NULL;
    long long v = strtoll(s + _scanLocation, &end, 10); /* long is 32 bit on Windows */
    if (end == s + _scanLocation) return NO;
    _scanLocation = (NSUInteger)(end - s);
    if (result) *result = (NSInteger)v;
    return YES;
}

- (BOOL)scanDouble:(double *)result {
    [self _skipWhitespace];
    const char *s = [_string UTF8String];
    if (_scanLocation >= strlen(s)) return NO;
    char *end = NULL;
    double v = strtod(s + _scanLocation, &end);
    if (end == s + _scanLocation) return NO;
    _scanLocation = (NSUInteger)(end - s);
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
    const char *s = [_string UTF8String];
    if (_scanLocation >= strlen(s)) return NO;
    char *end = NULL;
    unsigned long v = strtoul(s + _scanLocation, &end, 16);
    if (end == s + _scanLocation) return NO;
    _scanLocation = (NSUInteger)(end - s);
    if (result) *result = (unsigned int)v;
    return YES;
}

- (BOOL)scanString:(NSString *)string intoString:(NSString **)result {
    [self _skipWhitespace];
    if (!string) return NO;
    const char *s = [_string UTF8String];
    const char *t = [string UTF8String];
    size_t tlen = strlen(t);
    if (strncmp(s + _scanLocation, t, tlen) == 0) {
        _scanLocation += tlen;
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

/* --- NSURLRequest & NSHTTPURLResponse --- */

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

@implementation NSHTTPURLResponse

- (NSInteger)statusCode { return 200; }
- (NSDictionary *)allHeaderFields { return @{}; }

@end
