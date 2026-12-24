/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite "foundationtypes" (GTK; "foundation_types" on Windows): NSMutableData, NSDate, NSIndexPath, NSCountedSet,
 * NSMutableOrderedSet, NSCharacterSet and NSMutableCharacterSet, NSMapTable, NSPointerArray, the options of NSHashTable
 * and the enumerators of the collections; the descriptions of arrays and dictionaries, the variadic constructors,
 * key-value coding, NSSortDescriptor, the equality of NSURL and NSContainsRect. Every expectation is what macOS
 * Foundation answers (probed there; this file uses only Foundation and builds against Apple's too: its tests pass on
 * macOS), except what a comment says is the behaviour of this library on its own (out of range arguments, where Apple
 * raises).
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <float.h>
#import <limits.h>
#import <math.h>
#ifndef _WIN32
#import <signal.h>
#import <sys/wait.h>
#import <unistd.h>
#endif
#import "test_harness.h"

/* The same text of two descriptions? */
#define ASSERT_DESC(object, text) ASSERT_STR_EQ([[(object) description] UTF8String], (text))

/* An object which is equal to the others with the same value (and its hash), to tell isEqual: and pointer from each other */
@interface TTObject : NSObject
@property (nonatomic, assign) int value;
+ (instancetype)objectWithValue:(int)value;
@end

@implementation TTObject
+ (instancetype)objectWithValue:(int)value {
    TTObject *object = [[TTObject alloc] init];
    object.value = value;
    return object;
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[TTObject class]] && ((TTObject *)other).value == _value;
}
- (NSUInteger)hash {
    return (NSUInteger)_value;
}
@end

static NSData *pattern_data(NSUInteger n) {
    unsigned char bytes[64];
    for (NSUInteger i = 0; i < sizeof(bytes); i++) bytes[i] = (unsigned char)(i * 7 + 1);
    return [NSData dataWithBytes:bytes length:n];
}

/* --- NSData and NSMutableData --- */

static void test_data_description(void) {
    ASSERT_DESC([NSData data], "{length = 0, bytes = 0x}");
    ASSERT_DESC(pattern_data(1), "{length = 1, bytes = 0x01}");
    ASSERT_DESC(pattern_data(4), "{length = 4, bytes = 0x01080f16}");
    ASSERT_DESC(pattern_data(24), "{length = 24, bytes = 0x01080f161d242b323940474e555c636a71787f868d949ba2}");
    ASSERT_DESC(pattern_data(25), "{length = 25, bytes = 0x01080f16 1d242b32 3940474e 555c636a ... 787f868d 949ba2a9 }");
    ASSERT_DESC(pattern_data(33), "{length = 33, bytes = 0x01080f16 1d242b32 3940474e 555c636a ... b0b7bec5 ccd3dae1 }");
    ASSERT_DESC([NSMutableData dataWithLength:2], "{length = 2, bytes = 0x0000}");
}

static void test_mutable_data_edits(void) {
    unsigned char b[] = { 1, 2, 3, 4, 5 };
    NSMutableData *m = [NSMutableData dataWithLength:3];
    ASSERT_EQ(m.length, 3);
    ASSERT_DESC(m, "{length = 3, bytes = 0x000000}");
    [m appendBytes:b length:5];
    ASSERT_DESC(m, "{length = 8, bytes = 0x0000000102030405}");
    [m setLength:2];
    ASSERT_DESC(m, "{length = 2, bytes = 0x0000}");
    [m setLength:6]; /* the bytes which come back are zero, not what was cut off */
    ASSERT_DESC(m, "{length = 6, bytes = 0x000000000000}");
    [m increaseLengthBy:2];
    ASSERT_DESC(m, "{length = 8, bytes = 0x0000000000000000}");
    [m replaceBytesInRange:NSMakeRange(1, 2) withBytes:b length:5]; /* longer: the tail moves up */
    ASSERT_DESC(m, "{length = 11, bytes = 0x0001020304050000000000}");
    [m replaceBytesInRange:NSMakeRange(1, 3) withBytes:b length:1]; /* shorter: the tail moves down */
    ASSERT_DESC(m, "{length = 9, bytes = 0x000104050000000000}");
    [m replaceBytesInRange:NSMakeRange(1, 1) withBytes:NULL length:0]; /* deletes */
    ASSERT_DESC(m, "{length = 8, bytes = 0x0004050000000000}");
    [m resetBytesInRange:NSMakeRange(0, 2)];
    ASSERT_DESC(m, "{length = 8, bytes = 0x0000050000000000}");
    [m setData:[NSData dataWithBytes:b length:3]];
    ASSERT_DESC(m, "{length = 3, bytes = 0x010203}");
    [m appendData:[NSData dataWithBytes:b length:2]];
    ASSERT_DESC(m, "{length = 5, bytes = 0x0102030102}");
    [m replaceBytesInRange:NSMakeRange(5, 0) withBytes:b + 4 length:1]; /* an insertion at the end */
    ASSERT_DESC(m, "{length = 6, bytes = 0x010203010205}");
    ASSERT_TRUE([NSMutableData data].mutableBytes != NULL); /* also for empty data */
    ASSERT_EQ([NSMutableData dataWithCapacity:100].length, 0);
    ASSERT_EQ([[NSMutableData alloc] initWithCapacity:5].length, 0);
    ASSERT_EQ([[NSMutableData alloc] initWithLength:5].length, 5);

    /* mutableBytes is the data */
    NSMutableData *w = [NSMutableData dataWithLength:4];
    memcpy(w.mutableBytes, "abcd", 4);
    ASSERT_DESC(w, "{length = 4, bytes = 0x61626364}");
    ASSERT_TRUE(memcmp(w.bytes, "abcd", 4) == 0);

    /* more than one growth step: appending many times */
    NSMutableData *big = [NSMutableData data];
    for (int i = 0; i < 1000; i++) {
        unsigned char c = (unsigned char)i;
        [big appendBytes:&c length:1];
    }
    ASSERT_EQ(big.length, 1000);
    ASSERT_EQ(((const unsigned char *)big.bytes)[999], (unsigned char)999);
    ASSERT_EQ(((const unsigned char *)big.bytes)[0], 0);
}

static void test_data_copies_and_equality(void) {
    unsigned char b[] = { 1, 2, 3, 1, 2 };
    NSMutableData *m = [NSMutableData dataWithBytes:b length:5];
    ASSERT_TRUE([m isKindOfClass:[NSMutableData class]]); /* a class method of the mutable class makes a mutable one */
    NSData *snapshot = [m copy];
    ASSERT_TRUE(snapshot != (id)m);
    ASSERT_TRUE(![snapshot isKindOfClass:[NSMutableData class]]);
    [m appendBytes:b length:1];
    ASSERT_EQ(snapshot.length, 5); /* the snapshot does not change with the data */
    [m setLength:5];
    ASSERT_TRUE([snapshot copy] == snapshot);
    ASSERT_TRUE([snapshot isEqual:m]);
    ASSERT_TRUE([m isEqual:snapshot]);
    ASSERT_TRUE([snapshot isEqualToData:m]);
    ASSERT_EQ([snapshot hash], [m hash]);
    ASSERT_TRUE(![snapshot isEqual:[NSData dataWithBytes:b length:4]]);

    NSData *immutable = [NSData dataWithBytes:b length:2];
    NSMutableData *mc = [immutable mutableCopy];
    ASSERT_TRUE([mc isKindOfClass:[NSMutableData class]]);
    [mc appendBytes:b length:1];
    ASSERT_EQ(immutable.length, 2);
    ASSERT_EQ(mc.length, 3);

    ASSERT_DESC([NSData dataWithData:m], "{length = 5, bytes = 0x0102030102}");
    ASSERT_EQ([[NSData alloc] initWithData:m].length, 5);
    ASSERT_TRUE([[[NSMutableData alloc] initWithBytes:b length:3] isKindOfClass:[NSMutableData class]]);

    /* bytes which the data takes over */
    void *taken = malloc(3);
    memcpy(taken, "xyz", 3);
    NSData *adopted = [NSData dataWithBytesNoCopy:taken length:3];
    ASSERT_TRUE(adopted.bytes == taken);
    ASSERT_DESC(adopted, "{length = 3, bytes = 0x78797a}");
}

static void test_data_sub_ranges(void) {
    unsigned char b[] = { 1, 2, 3, 1, 2 };
    NSData *d = [NSData dataWithBytes:b length:5];
    ASSERT_DESC([d subdataWithRange:NSMakeRange(1, 2)], "{length = 2, bytes = 0x0203}");
    ASSERT_TRUE(![[d subdataWithRange:NSMakeRange(1, 2)] isKindOfClass:[NSMutableData class]]);
    unsigned char out[8] = { 0 };
    [d getBytes:out length:3];
    ASSERT_EQ(out[0], 1);
    ASSERT_EQ(out[2], 3);
    [d getBytes:out range:NSMakeRange(1, 2)];
    ASSERT_EQ(out[0], 2);
    ASSERT_EQ(out[1], 3);

    NSData *find = [NSData dataWithBytes:b length:2]; /* 01 02 */
    NSRange r = [d rangeOfData:find options:0 range:NSMakeRange(0, 5)];
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 2);
    r = [d rangeOfData:find options:NSDataSearchBackwards range:NSMakeRange(0, 5)];
    ASSERT_EQ(r.location, 3);
    r = [d rangeOfData:find options:0 range:NSMakeRange(1, 4)];
    ASSERT_EQ(r.location, 3);
    r = [d rangeOfData:find options:NSDataSearchAnchored range:NSMakeRange(0, 5)];
    ASSERT_EQ(r.location, 0);
    r = [d rangeOfData:find options:(NSDataSearchAnchored | NSDataSearchBackwards) range:NSMakeRange(0, 5)];
    ASSERT_EQ(r.location, 3);
    r = [d rangeOfData:find options:NSDataSearchAnchored range:NSMakeRange(1, 4)];
    ASSERT_EQ(r.location, NSNotFound);
    ASSERT_EQ(r.length, 0);
    r = [d rangeOfData:[NSData dataWithBytes:b + 2 length:3] options:0 range:NSMakeRange(0, 5)]; /* 03 01 02 */
    ASSERT_EQ(r.location, 2);
    r = [d rangeOfData:[NSData dataWithBytes:b length:3] options:0 range:NSMakeRange(1, 4)]; /* 01 02 03: not in 02 03 01 02 */
    ASSERT_EQ(r.location, NSNotFound);
}

/* --- NSDate --- */

static NSString *ref_date(NSTimeInterval t) {
    return [[NSDate dateWithTimeIntervalSinceReferenceDate:t] description];
}

static NSString *unix_date(NSTimeInterval t) {
    return [[NSDate dateWithTimeIntervalSince1970:t] description];
}

static void test_date_description(void) {
    ASSERT_STR_EQ(ref_date(0).UTF8String, "2001-01-01 00:00:00 +0000");
    ASSERT_STR_EQ(unix_date(0).UTF8String, "1970-01-01 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(1.5).UTF8String, "2001-01-01 00:00:01 +0000");
    ASSERT_STR_EQ(unix_date(1700000000.75).UTF8String, "2023-11-14 22:13:20 +0000");
    ASSERT_STR_EQ(unix_date(951782400).UTF8String, "2000-02-29 00:00:00 +0000");
    ASSERT_STR_EQ(unix_date(253402300799).UTF8String, "9999-12-31 23:59:59 +0000");
    /* the fraction is dropped after rounding to the millisecond; before the reference date it counts down */
    ASSERT_STR_EQ(ref_date(0.0001).UTF8String, "2001-01-01 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(0.9999).UTF8String, "2001-01-01 00:00:01 +0000");
    ASSERT_STR_EQ(ref_date(-0.0004).UTF8String, "2001-01-01 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(-0.5).UTF8String, "2000-12-31 23:59:59 +0000");
    ASSERT_STR_EQ(ref_date(-1).UTF8String, "2000-12-31 23:59:59 +0000");
    ASSERT_STR_EQ(ref_date(-1.4).UTF8String, "2000-12-31 23:59:58 +0000");
    ASSERT_STR_EQ(ref_date(86399.999).UTF8String, "2001-01-01 23:59:59 +0000");
    ASSERT_STR_EQ(ref_date(59.9999).UTF8String, "2001-01-01 00:01:00 +0000");
    /* the Gregorian calendar from 1582-10-15, the Julian one before it, with a year 0 and negative years */
    ASSERT_STR_EQ(ref_date(-13197600000.0).UTF8String, "1582-10-15 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(-13197600001.0).UTF8String, "1582-10-04 23:59:59 +0000");
    ASSERT_STR_EQ(ref_date(-13197686400.0).UTF8String, "1582-10-04 00:00:00 +0000");
    ASSERT_STR_EQ(unix_date(-62135596800.0).UTF8String, "0001-01-03 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(-63145526400.0).UTF8String, "0000-01-03 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(-63145526401.0).UTF8String, "0000-01-02 23:59:59 +0000");
    ASSERT_STR_EQ(ref_date(-63177062400.0).UTF8String, "-0001-01-03 00:00:00 +0000");
    ASSERT_STR_EQ(ref_date(-1e11).UTF8String, "-1168-02-27 14:13:20 +0000");
    ASSERT_STR_EQ(ref_date(-2e11).UTF8String, "-4337-05-08 04:26:40 +0000");
    ASSERT_STR_EQ(ref_date(2e11).UTF8String, "8338-10-01 19:33:20 +0000");
    ASSERT_STR_EQ([[NSDate distantPast] description].UTF8String, "0001-01-01 00:00:00 +0000");
    ASSERT_STR_EQ([[NSDate distantFuture] description].UTF8String, "4001-01-01 00:00:00 +0000");
    ASSERT_DOUBLE_EQ([[NSDate distantPast] timeIntervalSinceReferenceDate], -63114076800.0, 0);
    ASSERT_DOUBLE_EQ([[NSDate distantFuture] timeIntervalSinceReferenceDate], 63113904000.0, 0);
    NSArray *dates = @[ [NSDate dateWithTimeIntervalSinceReferenceDate:0] ]; /* inside a collection too */
    ASSERT_TRUE([[dates[0] description] isEqualToString:@"2001-01-01 00:00:00 +0000"]);
}

static void test_date_arithmetic_and_comparison(void) {
    ASSERT_DOUBLE_EQ(NSTimeIntervalSince1970, 978307200.0, 0);
    NSDate *d = [NSDate dateWithTimeIntervalSinceReferenceDate:0];
    NSDate *e = [d dateByAddingTimeInterval:10];
    ASSERT_DOUBLE_EQ([e timeIntervalSinceReferenceDate], 10, 0);
    ASSERT_DOUBLE_EQ([e timeIntervalSinceDate:d], 10, 0);
    ASSERT_DOUBLE_EQ([d timeIntervalSinceDate:e], -10, 0);
    ASSERT_DOUBLE_EQ([d timeIntervalSince1970], 978307200.0, 0);
    ASSERT_DOUBLE_EQ([[NSDate dateWithTimeInterval:3 sinceDate:d] timeIntervalSinceReferenceDate], 3, 0);
    ASSERT_STR_EQ([[NSDate dateWithTimeInterval:3 sinceDate:d] description].UTF8String, "2001-01-01 00:00:03 +0000");
    ASSERT_EQ([d compare:e], NSOrderedAscending);
    ASSERT_EQ([e compare:d], NSOrderedDescending);
    ASSERT_EQ([d compare:[NSDate dateWithTimeIntervalSinceReferenceDate:0]], NSOrderedSame);
    NSDate *none = nil;
    ASSERT_EQ([d compare:none], NSOrderedSame); /* as Foundation answers */
    ASSERT_TRUE(isnan([d timeIntervalSinceDate:none]));
    ASSERT_TRUE(![d isEqualToDate:e]);
    NSDate *same = [NSDate dateWithTimeIntervalSinceReferenceDate:0];
    ASSERT_TRUE([d isEqualToDate:same]);
    ASSERT_TRUE([d isEqual:same]);
    ASSERT_EQ([d hash], [same hash]);
    ASSERT_TRUE(![d isEqual:@"2001-01-01"]);
    ASSERT_TRUE(![d isEqual:nil]);
    ASSERT_TRUE([d earlierDate:e] == d);
    ASSERT_TRUE([e earlierDate:d] == d);
    ASSERT_TRUE([d laterDate:e] == e);
    ASSERT_TRUE([e laterDate:d] == e);
    ASSERT_TRUE([d earlierDate:same] == d); /* equal: the receiver */
    ASSERT_TRUE([d laterDate:same] == d);
    ASSERT_TRUE([d copy] == d);
    ASSERT_TRUE([[NSDate distantPast] compare:[NSDate distantFuture]] == NSOrderedAscending);

    /* the clock */
    NSDate *now = [NSDate date];
    ASSERT_TRUE([now timeIntervalSince1970] > 1.7e9);
    ASSERT_TRUE(fabs([[NSDate date] timeIntervalSinceDate:now]) < 5);
    ASSERT_TRUE(fabs([[NSDate dateWithTimeIntervalSinceNow:5] timeIntervalSinceNow] - 5) < 0.5);
    ASSERT_TRUE(fabs([[[NSDate alloc] init] timeIntervalSinceNow]) < 0.5);
    ASSERT_TRUE([[NSDate dateWithTimeIntervalSince1970:100] timeIntervalSinceNow] < 0);
}

/* --- NSIndexPath --- */

static void test_index_path(void) {
    NSUInteger idx[] = { 1, 2, 3 };
    NSIndexPath *p = [NSIndexPath indexPathWithIndexes:idx length:3];
    ASSERT_EQ(p.length, 3);
    ASSERT_EQ([p indexAtPosition:0], 1);
    ASSERT_EQ([p indexAtPosition:1], 2);
    ASSERT_EQ([p indexAtPosition:2], 3);
    ASSERT_EQ([p indexAtPosition:5], NSNotFound);
    NSUInteger out[4] = { 0 };
    [p getIndexes:out range:NSMakeRange(1, 2)];
    ASSERT_EQ(out[0], 2);
    ASSERT_EQ(out[1], 3);

    ASSERT_EQ([NSIndexPath indexPathWithIndex:7].length, 1);
    ASSERT_EQ([[NSIndexPath indexPathWithIndex:7] indexAtPosition:0], 7);
    ASSERT_EQ([NSIndexPath indexPathWithIndexes:idx length:0].length, 0);
    ASSERT_EQ([[NSIndexPath alloc] init].length, 0);
    ASSERT_EQ([[[NSIndexPath alloc] initWithIndex:4] indexAtPosition:0], 4);
    ASSERT_EQ([[[NSIndexPath alloc] initWithIndexes:idx length:2] length], 2);

    NSIndexPath *longer = [p indexPathByAddingIndex:9];
    ASSERT_EQ(longer.length, 4);
    ASSERT_EQ([longer indexAtPosition:3], 9);
    ASSERT_EQ(p.length, 3); /* the path does not change */
    NSIndexPath *shorter = [p indexPathByRemovingLastIndex];
    ASSERT_EQ(shorter.length, 2);
    ASSERT_EQ([shorter indexAtPosition:1], 2);
    ASSERT_EQ([[NSIndexPath indexPathWithIndex:1] indexPathByRemovingLastIndex].length, 0);

    /* as the descriptions of Foundation (the address varies) */
    NSString *text = [p description];
    ASSERT_TRUE([text hasPrefix:@"<NSIndexPath: 0x"]);
    ASSERT_TRUE([text hasSuffix:@"> {length = 3, path = 1 - 2 - 3}"]);
    ASSERT_TRUE([[[NSIndexPath indexPathWithIndex:7] description] hasSuffix:@"> {length = 1, path = 7}"]);
    ASSERT_TRUE([[[NSIndexPath indexPathWithIndexes:idx length:0] description] hasSuffix:@"> {length = 0, path = }"]);

    NSIndexPath *q = [NSIndexPath indexPathWithIndexes:(NSUInteger[]){ 1, 2, 4 } length:3];
    NSIndexPath *prefix = [NSIndexPath indexPathWithIndexes:idx length:2];
    ASSERT_EQ([p compare:q], NSOrderedAscending);
    ASSERT_EQ([q compare:p], NSOrderedDescending);
    ASSERT_EQ([p compare:[p copy]], NSOrderedSame);
    ASSERT_EQ([prefix compare:p], NSOrderedAscending); /* a prefix is the smaller */
    ASSERT_EQ([p compare:prefix], NSOrderedDescending);
    ASSERT_EQ([[NSIndexPath indexPathWithIndex:2] compare:p], NSOrderedDescending); /* the first index decides */

    NSIndexPath *same = [NSIndexPath indexPathWithIndexes:idx length:3];
    ASSERT_TRUE([p isEqual:same]);
    ASSERT_EQ([p hash], [same hash]);
    ASSERT_TRUE(![p isEqual:prefix]);
    ASSERT_TRUE(![p isEqual:q]);
    ASSERT_TRUE(![p isEqual:@"1 - 2 - 3"]);
    ASSERT_TRUE([p copy] == p);
    NSDictionary *byPath = @{ p : @"found" };
    ASSERT_TRUE([byPath[same] isEqualToString:@"found"]);
}

/* --- NSCountedSet --- */

static void test_counted_set(void) {
    NSCountedSet *cs = [NSCountedSet set];
    [cs addObject:@"a"];
    [cs addObject:@"b"];
    [cs addObject:@"a"];
    [cs addObject:@"a"];
    ASSERT_EQ(cs.count, 2); /* the number of different objects */
    ASSERT_EQ([cs countForObject:@"a"], 3);
    ASSERT_EQ([cs countForObject:@"b"], 1);
    ASSERT_EQ([cs countForObject:@"c"], 0);
    [cs removeObject:@"a"];
    ASSERT_EQ([cs countForObject:@"a"], 2);
    ASSERT_EQ(cs.count, 2);
    [cs removeObject:@"a"];
    [cs removeObject:@"a"];
    ASSERT_EQ([cs countForObject:@"a"], 0);
    ASSERT_TRUE(![cs containsObject:@"a"]);
    ASSERT_EQ(cs.count, 1);
    [cs removeObject:@"never added"];
    ASSERT_EQ(cs.count, 1);
    ASSERT_DESC(cs, "{(\n    b\n)}"); /* the description of a set: no counts */
    ASSERT_DESC([NSCountedSet set], "{(\n)}");

    NSCountedSet *c2 = [[NSCountedSet alloc] initWithArray:@[ @1, @2, @1, @1, @3 ]];
    ASSERT_EQ(c2.count, 3);
    ASSERT_EQ([c2 countForObject:@1], 3);
    ASSERT_EQ(c2.allObjects.count, 3);
    NSCountedSet *twice = [NSCountedSet setWithArray:@[ @1, @1 ]];
    ASSERT_TRUE([twice isKindOfClass:[NSCountedSet class]]);
    ASSERT_EQ([twice countForObject:@1], 2);
    ASSERT_EQ([[[NSCountedSet alloc] initWithCapacity:3] count], 0);
    NSCountedSet *fromSet = [[NSCountedSet alloc] initWithSet:[NSSet setWithArray:@[ @1, @2 ]]];
    ASSERT_EQ(fromSet.count, 2);
    ASSERT_EQ([fromSet countForObject:@1], 1);

    /* a copy is a counted set (a mutable one) with the counts, and independent */
    NSCountedSet *c3 = [c2 copy];
    ASSERT_TRUE([c3 isKindOfClass:[NSCountedSet class]]);
    ASSERT_TRUE([c3 isKindOfClass:[NSMutableSet class]]);
    ASSERT_EQ([c3 countForObject:@1], 3);
    [c3 addObject:@1];
    ASSERT_EQ([c2 countForObject:@1], 3);
    ASSERT_EQ([c3 countForObject:@1], 4);
    ASSERT_TRUE([[c2 mutableCopy] isKindOfClass:[NSCountedSet class]]);

    /* equality: the counts count between counted sets only */
    NSCountedSet *x = [NSCountedSet setWithArray:@[ @1, @1, @2 ]];
    NSCountedSet *y = [NSCountedSet setWithArray:@[ @1, @2, @2 ]];
    NSCountedSet *z = [NSCountedSet setWithArray:@[ @1, @2 ]];
    ASSERT_TRUE(![x isEqual:y]);
    ASSERT_TRUE(![x isEqual:z]);
    ASSERT_TRUE([x isEqual:[NSCountedSet setWithArray:@[ @1, @1, @2 ]]]);
    ASSERT_TRUE([x isEqual:[x copy]]);
    ASSERT_TRUE([z isEqual:[NSSet setWithArray:@[ @1, @2 ]]]);
    ASSERT_TRUE([[NSSet setWithArray:@[ @1, @2 ]] isEqual:z]);
    ASSERT_EQ([x hash], 2);

    /* the set operations count too */
    NSCountedSet *u = [[NSCountedSet alloc] initWithSet:[NSSet setWithArray:@[ @1, @2 ]]];
    [u addObject:@1];
    [u unionSet:[NSSet setWithObject:@1]];
    ASSERT_EQ([u countForObject:@1], 3);
    [u minusSet:[NSSet setWithObject:@1]];
    ASSERT_EQ([u countForObject:@1], 2);
    [u intersectSet:[NSSet setWithObject:@1]];
    ASSERT_TRUE([u containsObject:@1]); /* (what the count of 1 is afterwards differs: not pinned) */
    ASSERT_TRUE(![u containsObject:@2]);
    ASSERT_EQ(u.count, 1);
    [u removeAllObjects];
    ASSERT_EQ(u.count, 0);

    int n = 0;
    for (id o in c2) {
        (void)o;
        n++;
    }
    ASSERT_EQ(n, 3);
    n = 0;
    NSEnumerator *e = [c2 objectEnumerator];
    while ([e nextObject]) n++;
    ASSERT_EQ(n, 3);
    ASSERT_TRUE([[c2 member:@1] isEqual:@1]);
}

static void test_set_additions(void) {
    NSSet *s = [NSSet setWithArray:@[ @1, @2 ]];
    ASSERT_TRUE([s member:@9] == nil);
    ASSERT_TRUE([[s member:@2] isEqual:@2]);
    ASSERT_EQ([s setByAddingObject:@3].count, 3);
    ASSERT_EQ(s.count, 2);
    ASSERT_TRUE([s isSubsetOfSet:[NSSet setWithArray:@[ @1, @2, @3 ]]]);
    ASSERT_TRUE(![s isSubsetOfSet:[NSSet setWithObject:@1]]);
    ASSERT_TRUE([s intersectsSet:[NSSet setWithObject:@2]]);
    ASSERT_TRUE(![s intersectsSet:[NSSet setWithObject:@7]]);
    ASSERT_EQ([NSSet setWithObject:@1].count, 1);
    ASSERT_EQ([NSSet setWithSet:s].count, 2);
    ASSERT_EQ([[NSSet alloc] initWithSet:s].count, 2);
    NSMutableSet *m = [NSMutableSet setWithCapacity:3];
    [m addObjectsFromArray:@[ @1, @2, @2, @3 ]];
    ASSERT_EQ(m.count, 3);
    [m unionSet:[NSSet setWithArray:@[ @3, @4 ]]];
    ASSERT_EQ(m.count, 4);
    [m minusSet:[NSSet setWithArray:@[ @1, @9 ]]];
    ASSERT_EQ(m.count, 3);
    ASSERT_TRUE(![m containsObject:@1]);
    [m intersectSet:[NSSet setWithArray:@[ @2, @4, @5 ]]];
    ASSERT_EQ(m.count, 2);
    [m setSet:[NSSet setWithObject:@8]];
    ASSERT_EQ(m.count, 1);
    ASSERT_TRUE([m containsObject:@8]);
    ASSERT_EQ([[NSMutableSet alloc] initWithCapacity:4].count, 0);
}

/* --- NSMutableOrderedSet --- */

static void test_mutable_ordered_set(void) {
    NSMutableOrderedSet *os = [NSMutableOrderedSet orderedSet];
    [os addObject:@"a"];
    [os addObject:@"b"];
    [os addObject:@"a"]; /* a member is not added again */
    ASSERT_EQ(os.count, 2);
    [os insertObject:@"c" atIndex:0];
    ASSERT_DESC(os, "{(\n    c,\n    a,\n    b\n)}");
    [os insertObject:@"a" atIndex:0]; /* a member: nothing */
    ASSERT_DESC(os, "{(\n    c,\n    a,\n    b\n)}");
    [os replaceObjectAtIndex:1 withObject:@"b"]; /* a member at another index: nothing */
    ASSERT_DESC(os, "{(\n    c,\n    a,\n    b\n)}");
    [os setObject:@"z" atIndexedSubscript:0];
    ASSERT_DESC(os, "{(\n    z,\n    a,\n    b\n)}");
    [os addObjectsFromArray:@[ @"q", @"c", @"r" ]];
    ASSERT_DESC(os, "{(\n    z,\n    a,\n    b,\n    q,\n    c,\n    r\n)}");
    [os removeObject:@"q"];
    [os removeObjectAtIndex:0];
    ASSERT_DESC(os, "{(\n    a,\n    b,\n    c,\n    r\n)}");
    [os exchangeObjectAtIndex:0 withObjectAtIndex:1];
    ASSERT_DESC(os, "{(\n    b,\n    a,\n    c,\n    r\n)}");
    [os moveObjectsAtIndexes:[NSIndexSet indexSetWithIndex:0] toIndex:2];
    ASSERT_DESC(os, "{(\n    a,\n    c,\n    b,\n    r\n)}");
    [os sortUsingComparator:^NSComparisonResult(id l, id r) { return [l compare:r]; }];
    ASSERT_DESC(os, "{(\n    a,\n    b,\n    c,\n    r\n)}");
    [os unionOrderedSet:[NSOrderedSet orderedSetWithArray:@[ @"b", @"w" ]]];
    ASSERT_DESC(os, "{(\n    a,\n    b,\n    c,\n    r,\n    w\n)}");
    [os intersectOrderedSet:[NSOrderedSet orderedSetWithArray:@[ @"w", @"b", @"x" ]]]; /* this set's order */
    ASSERT_DESC(os, "{(\n    b,\n    w\n)}");
    [os minusOrderedSet:[NSOrderedSet orderedSetWithArray:@[ @"w" ]]];
    ASSERT_DESC(os, "{(\n    b\n)}");
    [os removeAllObjects];
    ASSERT_EQ(os.count, 0);
    ASSERT_DESC(os, "{(\n)}");
    ASSERT_DESC([NSOrderedSet orderedSet], "{(\n)}");

    os = [NSMutableOrderedSet orderedSetWithArray:@[ @1, @2, @3, @4 ]];
    [os removeObjectsInRange:NSMakeRange(1, 2)];
    ASSERT_DESC(os, "{(\n    1,\n    4\n)}");
    [os removeObjectsAtIndexes:[NSIndexSet indexSetWithIndex:0]];
    ASSERT_DESC(os, "{(\n    4\n)}");
    [os insertObjects:@[ @7, @8 ] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)]];
    ASSERT_DESC(os, "{(\n    7,\n    8,\n    4\n)}");
    id replacements[] = { @9, @7 };
    [os replaceObjectsInRange:NSMakeRange(0, 1) withObjects:replacements count:2]; /* 7 comes back in its place */
    ASSERT_DESC(os, "{(\n    9,\n    7,\n    8,\n    4\n)}");
    [os insertObject:@8 atIndex:0];
    ASSERT_DESC(os, "{(\n    9,\n    7,\n    8,\n    4\n)}");
    ASSERT_EQ([NSMutableOrderedSet orderedSetWithCapacity:3].count, 0);
    ASSERT_EQ([[NSMutableOrderedSet alloc] initWithCapacity:3].count, 0);
}

static void test_ordered_set_reading(void) {
    NSOrderedSet *imm = [NSOrderedSet orderedSetWithArray:@[ @1, @2, @3 ]];
    NSMutableOrderedSet *x = [NSMutableOrderedSet orderedSetWithArray:@[ @1, @2, @3 ]];
    ASSERT_TRUE([[x copy] isKindOfClass:[NSOrderedSet class]]);
    ASSERT_TRUE(![[x copy] isKindOfClass:[NSMutableOrderedSet class]]);
    ASSERT_TRUE([x copy] != (id)x);
    ASSERT_TRUE([[x mutableCopy] isKindOfClass:[NSMutableOrderedSet class]]);
    ASSERT_TRUE([imm copy] == imm);
    ASSERT_TRUE([[imm mutableCopy] isKindOfClass:[NSMutableOrderedSet class]]);
    NSMutableOrderedSet *x2 = [x mutableCopy];
    [x2 addObject:@4];
    ASSERT_EQ(x.count, 3);
    ASSERT_EQ(x2.count, 4);
    ASSERT_TRUE([x isEqual:imm]);
    ASSERT_TRUE([imm isEqual:x]);
    ASSERT_EQ([x hash], [imm hash]);
    ASSERT_TRUE(![x isEqual:x2]);

    ASSERT_TRUE([[x firstObject] isEqual:@1]);
    ASSERT_TRUE([[x lastObject] isEqual:@3]);
    ASSERT_TRUE([x[1] isEqual:@2]);
    ASSERT_EQ([x indexOfObject:@9], NSNotFound);
    ASSERT_EQ([x indexOfObject:@3], 2);
    ASSERT_EQ(x.set.count, 3);
    ASSERT_TRUE([x.set isKindOfClass:[NSSet class]]);
    ASSERT_TRUE([imm isSubsetOfOrderedSet:x2]);
    ASSERT_TRUE(![x2 isSubsetOfOrderedSet:imm]);
    ASSERT_TRUE([imm intersectsOrderedSet:x2]);
    ASSERT_TRUE(![imm intersectsOrderedSet:[NSOrderedSet orderedSetWithObject:@7]]);
    NSArray *picked = [x objectsAtIndexes:[NSIndexSet indexSetWithIndex:1]];
    ASSERT_EQ(picked.count, 1);
    ASSERT_TRUE([picked[0] isEqual:@2]);
    NSIndexSet *big = [x indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *stop) {
        (void)i;
        (void)stop;
        return [o intValue] > 1;
    }];
    ASSERT_EQ(big.count, 2);
    NSArray *down = [x sortedArrayUsingComparator:^NSComparisonResult(id l, id r) {
        int a = [l intValue], b = [r intValue];
        return a < b ? NSOrderedDescending : a > b ? NSOrderedAscending : NSOrderedSame;
    }];
    ASSERT_TRUE([down[0] isEqual:@3]);
    ASSERT_EQ([NSOrderedSet orderedSetWithObject:@1].count, 1);
    ASSERT_EQ([NSOrderedSet orderedSetWithOrderedSet:x].count, 3);
    ASSERT_EQ([[NSOrderedSet alloc] initWithOrderedSet:x].count, 3);

    NSArray *forward = [x objectEnumerator].allObjects;
    NSArray *backward = [x reverseObjectEnumerator].allObjects;
    ASSERT_EQ(forward.count, 3);
    ASSERT_TRUE([forward[0] isEqual:@1]);
    ASSERT_TRUE([backward[0] isEqual:@3]);
    ASSERT_TRUE([backward[2] isEqual:@1]);
}

/* --- NSCharacterSet --- */

enum { SetCount = 13 };

static NSArray *standard_sets(void) {
    /* control, whitespace, whitespaceAndNewline, digit, letter, lowercase, uppercase, nonBase, alphanumeric,
       punctuation, capitalized, symbol, newline */
    return @[ [NSCharacterSet controlCharacterSet], [NSCharacterSet whitespaceCharacterSet],
              [NSCharacterSet whitespaceAndNewlineCharacterSet], [NSCharacterSet decimalDigitCharacterSet],
              [NSCharacterSet letterCharacterSet], [NSCharacterSet lowercaseLetterCharacterSet],
              [NSCharacterSet uppercaseLetterCharacterSet], [NSCharacterSet nonBaseCharacterSet],
              [NSCharacterSet alphanumericCharacterSet], [NSCharacterSet punctuationCharacterSet],
              [NSCharacterSet capitalizedLetterCharacterSet], [NSCharacterSet symbolCharacterSet],
              [NSCharacterSet newlineCharacterSet] ];
}

static int hex_nibble(char c) {
    return c <= '9' ? c - '0' : c - 'A' + 10;
}

/* The members of each standard set among U+0000 ... U+00FF, as macOS has them: 32 bytes, bit (c % 8) of byte (c / 8) */
static const char *const latin1_members[SetCount] = {
    "FFFFFFFF000000000000000000000080FFFFFFFF002000000000000000000000", /* control */
    "0002000001000000000000000000000000000000010000000000000000000000", /* whitespace */
    "003E000001000000000000000000000020000000010000000000000000000000", /* whitespaceAndNewline */
    "000000000000FF03000000000000000000000000000000000000000000000000", /* decimalDigit */
    "0000000000000000FEFFFF07FEFFFF070000000000042004FFFF7FFFFFFF7FFF", /* letter */
    "000000000000000000000000FEFFFF07000000000000200000000080FFFF7FFF", /* lowercase */
    "0000000000000000FEFFFF07000000000000000000000000FFFF7F7F00000000", /* uppercase */
    "0000000000000000000000000000000000000000000000000000000000000000", /* nonBase */
    "000000000000FF03FEFFFF07FEFFFF070000000000042C76FFFF7FFFFFFF7FFF", /* alphanumeric */
    "00000000EEF7008C010000B800000028000000008208C0880000000000000000", /* punctuation */
    "0000000000000000000000000000000000000000000000000000000000000000", /* capitalized */
    "00000000100800700000004001000050000000007CD313010000800000008000", /* symbol */
    "003C000000000000000000000000000020000000000000000000000000000000", /* newline */
};

static void test_standard_sets_latin1(void) {
    NSArray *sets = standard_sets();
    ASSERT_EQ(sets.count, SetCount);
    for (int s = 0; s < SetCount; s++) {
        NSCharacterSet *set = sets[(NSUInteger)s];
        for (int c = 0; c < 256; c++) {
            int byte = hex_nibble(latin1_members[s][(c / 8) * 2]) * 16 + hex_nibble(latin1_members[s][(c / 8) * 2 + 1]);
            int expected = (byte >> (c % 8)) & 1;
            if ([set characterIsMember:(unichar)c] != expected || [set longCharacterIsMember:(UTF32Char)c] != expected) {
                fprintf(stderr, "  set %d, U+%04X: expected %d\n", s, c, expected);
                ASSERT_TRUE(0);
            }
        }
    }
}

/* Samples beyond Latin-1: the code point, and a bit for each set in the order of standard_sets() which has it */
static const struct { UTF32Char cp; unsigned mask; } beyond_latin1[] = {
    { 0x100, 0x0150 }, { 0x101, 0x0130 }, { 0x131, 0x0130 }, { 0x1C5, 0x0550 }, { 0x1F2, 0x0550 }, { 0x391, 0x0150 },
    { 0x3B1, 0x0130 }, { 0x3C2, 0x0130 }, { 0x41F, 0x0150 }, { 0x430, 0x0130 }, { 0x5D0, 0x0110 }, { 0x61F, 0x0200 },
    { 0x660, 0x0108 }, { 0x6F0, 0x0108 }, { 0x903, 0x0190 }, { 0x966, 0x0108 }, { 0xE01, 0x0110 }, { 0x1F88, 0x0550 },
    { 0x2003, 0x0006 }, { 0x200B, 0x0007 }, { 0x2013, 0x0200 }, { 0x2028, 0x1004 }, { 0x2030, 0x0200 }, { 0x20AC, 0x0800 },
    { 0x2160, 0x0100 }, { 0x2460, 0x0100 }, { 0x2122, 0x0800 }, { 0x2190, 0x0800 }, { 0x2300, 0x0800 }, { 0x3000, 0x0006 },
    { 0x3001, 0x0200 }, { 0x3042, 0x0110 }, { 0x30FB, 0x0200 }, { 0x4E2D, 0x0110 }, { 0xAC00, 0x0110 }, { 0xD7A4, 0x0000 },
    { 0xFF10, 0x0108 }, { 0xFF21, 0x0150 }, { 0xFF41, 0x0130 }, { 0xFE0F, 0x0190 }, { 0x300, 0x0190 }, { 0x301, 0x0190 },
    { 0x36F, 0x0190 }, { 0x1F600, 0x0800 }, { 0x10400, 0x0150 }, { 0x10428, 0x0130 }, { 0x1D7CE, 0x0108 },
    { 0x1D400, 0x0150 }, { 0x1F100, 0x0100 }, { 0xE0100, 0x0190 }, { 0x20000, 0x0110 }, { 0xE0020, 0x0001 },
    { 0x10FFFF, 0x0000 },
};

static void test_standard_sets_beyond_latin1(void) {
    NSArray *sets = standard_sets();
    for (size_t i = 0; i < sizeof(beyond_latin1) / sizeof(beyond_latin1[0]); i++) {
        for (int s = 0; s < SetCount; s++) {
            int expected = (beyond_latin1[i].mask >> s) & 1;
            if ([sets[(NSUInteger)s] longCharacterIsMember:beyond_latin1[i].cp] != expected) {
                fprintf(stderr, "  set %d, U+%04X: expected %d\n", s, beyond_latin1[i].cp, expected);
                ASSERT_TRUE(0);
            }
            if (beyond_latin1[i].cp <= 0xFFFF && [sets[(NSUInteger)s] characterIsMember:(unichar)beyond_latin1[i].cp] != expected) {
                fprintf(stderr, "  set %d, unichar U+%04X: expected %d\n", s, beyond_latin1[i].cp, expected);
                ASSERT_TRUE(0);
            }
        }
    }
    /* a surrogate unit of a character beyond the BMP is no member (the sets hold code points) */
    ASSERT_TRUE(![[NSCharacterSet symbolCharacterSet] characterIsMember:0xD83D]);
    ASSERT_TRUE([[NSCharacterSet symbolCharacterSet] longCharacterIsMember:0x1F600]);
    ASSERT_TRUE(![[NSCharacterSet symbolCharacterSet] longCharacterIsMember:0x110000]);
}

static void test_character_set_basics(void) {
    NSCharacterSet *a = [NSCharacterSet characterSetWithCharactersInString:@"abc"];
    ASSERT_TRUE([a characterIsMember:'a']);
    ASSERT_TRUE([a characterIsMember:'c']);
    ASSERT_TRUE(![a characterIsMember:'d']);
    ASSERT_TRUE(![[NSCharacterSet characterSetWithCharactersInString:@""] characterIsMember:'a']);
    ASSERT_TRUE([[NSCharacterSet characterSetWithCharactersInString:@"a\U0001F600"] longCharacterIsMember:0x1F600]);
    ASSERT_TRUE([a copy] == a);
    ASSERT_TRUE([[a mutableCopy] isKindOfClass:[NSMutableCharacterSet class]]);
    ASSERT_TRUE([NSCharacterSet letterCharacterSet] == [NSCharacterSet letterCharacterSet]); /* shared */
    ASSERT_TRUE([[[NSCharacterSet whitespaceCharacterSet] mutableCopy] isKindOfClass:[NSMutableCharacterSet class]]);

    /* ranges */
    NSCharacterSet *range = [NSCharacterSet characterSetWithRange:NSMakeRange('a', 3)];
    ASSERT_TRUE([a isEqual:range]);
    ASSERT_TRUE([range isEqual:[NSCharacterSet characterSetWithCharactersInString:@"cba"]]);
    ASSERT_EQ([a hash], [range hash]);
    ASSERT_TRUE(![a isEqual:[NSCharacterSet characterSetWithRange:NSMakeRange('a', 4)]]);
    ASSERT_TRUE(![[NSCharacterSet characterSetWithRange:NSMakeRange(65, 0)] characterIsMember:65]);
    NSCharacterSet *emoji = [NSCharacterSet characterSetWithRange:NSMakeRange(0x1F600, 3)];
    ASSERT_TRUE([emoji longCharacterIsMember:0x1F601]);
    ASSERT_TRUE(![emoji longCharacterIsMember:0x1F603]);
    ASSERT_TRUE(![emoji characterIsMember:0xD83D]);
    ASSERT_TRUE([a isEqual:[a mutableCopy]]); /* mutable or not */
    ASSERT_EQ([a hash], [[a mutableCopy] hash]);

    /* planes */
    ASSERT_TRUE([a hasMemberInPlane:0]);
    ASSERT_TRUE(![a hasMemberInPlane:1]);
    ASSERT_TRUE([emoji hasMemberInPlane:1]);
    ASSERT_TRUE(![emoji hasMemberInPlane:0]);
    NSCharacterSet *inverted = [a invertedSet];
    ASSERT_TRUE(![inverted characterIsMember:'a']);
    ASSERT_TRUE([inverted characterIsMember:'d']);
    ASSERT_TRUE([inverted hasMemberInPlane:0]);
    ASSERT_TRUE([inverted hasMemberInPlane:1]);
    ASSERT_TRUE([inverted hasMemberInPlane:16]);
    ASSERT_TRUE([inverted longCharacterIsMember:0x10FFFF]);
    ASSERT_TRUE([[inverted invertedSet] isEqual:a]);

    /* supersets */
    ASSERT_TRUE([[NSCharacterSet whitespaceAndNewlineCharacterSet] isSupersetOfSet:[NSCharacterSet whitespaceCharacterSet]]);
    ASSERT_TRUE(![[NSCharacterSet whitespaceCharacterSet] isSupersetOfSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
    ASSERT_TRUE([[NSCharacterSet letterCharacterSet] isSupersetOfSet:a]);
    ASSERT_TRUE(![a isSupersetOfSet:[NSCharacterSet letterCharacterSet]]);
    ASSERT_TRUE([a isSupersetOfSet:[NSCharacterSet characterSetWithCharactersInString:@""]]);
    ASSERT_TRUE([a isSupersetOfSet:a]);
}

static void test_mutable_character_set(void) {
    NSMutableCharacterSet *m = [[NSCharacterSet characterSetWithCharactersInString:@"abc"] mutableCopy];
    ASSERT_TRUE([m isKindOfClass:[NSMutableCharacterSet class]]);
    [m addCharactersInString:@"xyz"];
    ASSERT_TRUE([m characterIsMember:'x']);
    [m addCharactersInRange:NSMakeRange('0', 10)];
    ASSERT_TRUE([m characterIsMember:'5']);
    [m removeCharactersInString:@"b5"];
    ASSERT_TRUE(![m characterIsMember:'b']);
    ASSERT_TRUE(![m characterIsMember:'5']);
    ASSERT_TRUE([m characterIsMember:'a']);
    [m removeCharactersInRange:NSMakeRange('0', 3)];
    ASSERT_TRUE(![m characterIsMember:'1']);
    ASSERT_TRUE([m characterIsMember:'3']);
    [m formUnionWithCharacterSet:[NSCharacterSet whitespaceCharacterSet]];
    ASSERT_TRUE([m characterIsMember:' ']);
    [m formIntersectionWithCharacterSet:[NSCharacterSet letterCharacterSet]];
    ASSERT_TRUE(![m characterIsMember:' ']);
    ASSERT_TRUE([m characterIsMember:'a']);
    ASSERT_TRUE(![m characterIsMember:'3']);
    [m invert];
    ASSERT_TRUE(![m characterIsMember:'a']);
    ASSERT_TRUE([m characterIsMember:'3']);
    [m invert];
    ASSERT_TRUE([m characterIsMember:'a']);

    /* overlapping and touching ranges make one set */
    NSMutableCharacterSet *r = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(10, 10)];
    ASSERT_TRUE([r isKindOfClass:[NSMutableCharacterSet class]]);
    [r addCharactersInRange:NSMakeRange(15, 10)];
    ASSERT_TRUE([r characterIsMember:24]);
    ASSERT_TRUE(![r characterIsMember:25]);
    ASSERT_TRUE(![r characterIsMember:9]);
    [r addCharactersInRange:NSMakeRange(25, 5)]; /* touching */
    ASSERT_TRUE([r characterIsMember:29]);
    ASSERT_TRUE([r isEqual:[NSCharacterSet characterSetWithRange:NSMakeRange(10, 20)]]);
    [r removeCharactersInRange:NSMakeRange(12, 3)]; /* a hole in the middle */
    ASSERT_TRUE([r characterIsMember:11]);
    ASSERT_TRUE(![r characterIsMember:12]);
    ASSERT_TRUE(![r characterIsMember:14]);
    ASSERT_TRUE([r characterIsMember:15]);
    [r removeCharactersInRange:NSMakeRange(0, 0x110000)];
    ASSERT_TRUE(![r characterIsMember:15]);
    ASSERT_TRUE(![r hasMemberInPlane:0]);

    ASSERT_TRUE([[NSMutableCharacterSet characterSetWithCharactersInString:@"q"] characterIsMember:'q']);
    ASSERT_TRUE([[NSMutableCharacterSet whitespaceCharacterSet] isKindOfClass:[NSMutableCharacterSet class]]);
    ASSERT_TRUE([[NSMutableCharacterSet whitespaceCharacterSet] characterIsMember:' ']);
    ASSERT_TRUE(![[[NSMutableCharacterSet alloc] init] characterIsMember:'a']);

    /* a mutable copy snapshot: the copy does not change with the set */
    NSCharacterSet *snapshot = [m copy];
    [m addCharactersInString:@"!"];
    ASSERT_TRUE(![snapshot characterIsMember:'!']);
    /* the shared sets do not change with the changes of a mutable copy of them */
    NSMutableCharacterSet *letters = [[NSCharacterSet letterCharacterSet] mutableCopy];
    [letters removeCharactersInString:@"a"];
    ASSERT_TRUE([[NSCharacterSet letterCharacterSet] characterIsMember:'a']);
}

static void test_character_set_trimming(void) {
    NSString *text = @"  hi\t\n";
    ASSERT_STR_EQ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].UTF8String, "hi\t\n");
    ASSERT_STR_EQ([[@"\t hi \n" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] UTF8String], "hi \n");
    ASSERT_STR_EQ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].UTF8String, "hi");
    ASSERT_STR_EQ([@"\u00A0hi\u3000" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].UTF8String, "hi");
    ASSERT_STR_EQ([@"12ab34" stringByTrimmingCharactersInSet:[NSCharacterSet decimalDigitCharacterSet]].UTF8String, "ab");
    /* the trimming looks at UTF-16 units: a character beyond the BMP is never trimmed, as on macOS */
    ASSERT_STR_EQ([@"\U0001F600x\U0001F600" stringByTrimmingCharactersInSet:[NSCharacterSet symbolCharacterSet]].UTF8String,
                  "\U0001F600x\U0001F600");
    ASSERT_STR_EQ([@"+x+" stringByTrimmingCharactersInSet:[NSCharacterSet symbolCharacterSet]].UTF8String, "x");
}

/* --- NSMapTable --- */

static void test_map_table_strong(void) {
    NSMapTable *mt = [NSMapTable strongToStrongObjectsMapTable];
    ASSERT_EQ(mt.count, 0);
    [mt setObject:@"v1" forKey:@"k1"];
    [mt setObject:@"v2" forKey:@"k2"];
    ASSERT_EQ(mt.count, 2);
    ASSERT_TRUE([[mt objectForKey:@"k1"] isEqual:@"v1"]);
    ASSERT_TRUE([mt objectForKey:@"k3"] == nil);
    [mt setObject:@"v1b" forKey:@"k1"];
    ASSERT_TRUE([[mt objectForKey:@"k1"] isEqual:@"v1b"]);
    ASSERT_EQ(mt.count, 2);
    [mt removeObjectForKey:@"k1"];
    ASSERT_EQ(mt.count, 1);
    [mt removeObjectForKey:@"nokey"];
    ASSERT_EQ(mt.count, 1);
    [mt setObject:nil forKey:@"k2"]; /* a nil value is ignored; it does not remove */
    ASSERT_EQ(mt.count, 1);
    ASSERT_TRUE([[mt objectForKey:@"k2"] isEqual:@"v2"]);

    NSMapTable *copy = [mt copy];
    ASSERT_TRUE([copy isKindOfClass:[NSMapTable class]]);
    ASSERT_TRUE(copy != mt);
    ASSERT_EQ(copy.count, 1);
    [mt removeAllObjects];
    ASSERT_EQ(mt.count, 0);
    ASSERT_EQ(copy.count, 1);
    NSDictionary *dictionary = copy.dictionaryRepresentation;
    ASSERT_TRUE([dictionary isKindOfClass:[NSDictionary class]]);
    ASSERT_EQ(dictionary.count, 1);
    ASSERT_TRUE([dictionary[@"k2"] isEqual:@"v2"]);
    NSArray *keys = [copy keyEnumerator].allObjects;
    NSArray *values = [copy objectEnumerator].allObjects;
    ASSERT_EQ(keys.count, 1);
    ASSERT_TRUE([keys[0] isEqual:@"k2"]);
    ASSERT_TRUE([values[0] isEqual:@"v2"]);
    int n = 0;
    for (id key in copy) {
        ASSERT_TRUE([key isEqual:@"k2"]); /* a loop gives the keys */
        n++;
    }
    ASSERT_EQ(n, 1);
    ASSERT_TRUE([[copy description] length] > 0);
    ASSERT_TRUE([[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory]
                    isKindOfClass:[NSMapTable class]]);
}

static void test_map_table_personalities_and_copy_in(void) {
    TTObject *k1 = [TTObject objectWithValue:1];
    TTObject *k1b = [TTObject objectWithValue:1];
    NSMapTable *byEquality = [NSMapTable strongToStrongObjectsMapTable];
    [byEquality setObject:@"x" forKey:k1];
    ASSERT_TRUE([byEquality objectForKey:k1b] != nil); /* isEqual: */
    NSMapTable *byPointer = [NSMapTable mapTableWithKeyOptions:(NSPointerFunctionsObjectPointerPersonality | NSPointerFunctionsStrongMemory)
                                                  valueOptions:NSPointerFunctionsStrongMemory];
    [byPointer setObject:@"x" forKey:k1];
    ASSERT_TRUE([byPointer objectForKey:k1b] == nil); /* the same object only */
    ASSERT_TRUE([byPointer objectForKey:k1] != nil);

    NSMapTable *copyIn = [NSMapTable mapTableWithKeyOptions:(NSPointerFunctionsStrongMemory | NSPointerFunctionsCopyIn)
                                               valueOptions:NSPointerFunctionsStrongMemory];
    NSMutableString *key = [NSMutableString stringWithString:@"key"];
    [copyIn setObject:@"v" forKey:key];
    [key appendString:@"2"];
    ASSERT_TRUE([copyIn objectForKey:@"key"] != nil); /* the key was copied in */

    /* a strong table holds its objects */
    NSMapTable *strong = [NSMapTable strongToStrongObjectsMapTable];
    @autoreleasepool {
        [strong setObject:[TTObject objectWithValue:7] forKey:[TTObject objectWithValue:8]];
    }
    TTObject *probe = [strong objectForKey:[TTObject objectWithValue:8]];
    ASSERT_TRUE(probe != nil);
    ASSERT_EQ(probe.value, 7);
}

static void test_map_table_weak(void) {
    NSMapTable *weakValues = [NSMapTable strongToWeakObjectsMapTable];
    NSMapTable *weakKeys = [NSMapTable weakToStrongObjectsMapTable];
    NSMapTable *weakBoth = [NSMapTable weakToWeakObjectsMapTable];
    TTObject *keep = [TTObject objectWithValue:1];
    [weakValues setObject:keep forKey:@"keep"];
    [weakKeys setObject:@"vk" forKey:keep];
    @autoreleasepool {
        TTObject *gone = [TTObject objectWithValue:2];
        [weakValues setObject:gone forKey:@"gone"];
        [weakKeys setObject:@"v" forKey:gone];
        [weakBoth setObject:keep forKey:gone];
        ASSERT_TRUE([weakValues objectForKey:@"gone"] != nil);
        ASSERT_TRUE([weakKeys objectForKey:gone] != nil);
    }
    /* what is gone is not found, and the enumerators skip it (Apple's count may lag behind; ours does not) */
    ASSERT_TRUE([weakValues objectForKey:@"gone"] == nil);
    ASSERT_TRUE([weakValues objectForKey:@"keep"] == keep);
    ASSERT_EQ([weakValues keyEnumerator].allObjects.count, 1);
    ASSERT_EQ([weakValues objectEnumerator].allObjects.count, 1);
    ASSERT_EQ([weakKeys keyEnumerator].allObjects.count, 1);
    ASSERT_EQ([weakKeys objectEnumerator].allObjects.count, 1);
    ASSERT_TRUE([weakKeys objectForKey:keep] != nil);
    ASSERT_EQ([weakBoth keyEnumerator].allObjects.count, 0);
    ASSERT_TRUE([[weakKeys copy] isKindOfClass:[NSMapTable class]]);
}

/* --- NSPointerArray --- */

static void test_pointer_array(void) {
    NSPointerArray *pa = [NSPointerArray strongObjectsPointerArray];
    ASSERT_EQ(pa.count, 0);
    [pa addPointer:(__bridge void *)@"a"];
    [pa addPointer:NULL];
    [pa addPointer:(__bridge void *)@"c"];
    ASSERT_EQ(pa.count, 3); /* NULLs count */
    ASSERT_TRUE([pa pointerAtIndex:1] == NULL);
    ASSERT_TRUE((__bridge id)[pa pointerAtIndex:0] != nil);
    ASSERT_EQ(pa.allObjects.count, 2); /* and are not in allObjects */
    ASSERT_TRUE([pa.allObjects[1] isEqual:@"c"]);
    [pa compact];
    ASSERT_EQ(pa.count, 2);
    [pa insertPointer:(__bridge void *)@"b" atIndex:1];
    ASSERT_TRUE([pa.allObjects[1] isEqual:@"b"]);
    ASSERT_EQ(pa.count, 3);
    [pa replacePointerAtIndex:0 withPointer:(__bridge void *)@"A"];
    ASSERT_TRUE([pa.allObjects[0] isEqual:@"A"]);
    [pa removePointerAtIndex:0];
    ASSERT_EQ(pa.count, 2);
    ASSERT_TRUE([pa.allObjects[0] isEqual:@"b"]);
    pa.count = 4; /* grows with NULLs */
    ASSERT_EQ(pa.count, 4);
    ASSERT_TRUE([pa pointerAtIndex:3] == NULL);
    ASSERT_EQ(pa.allObjects.count, 2);
    int n = 0, nulls = 0;
    for (id o in pa) { /* a loop gives the NULLs too, as nil */
        n++;
        if (!o) nulls++;
    }
    ASSERT_EQ(n, 4);
    ASSERT_EQ(nulls, 2);
    pa.count = 1;
    ASSERT_EQ(pa.count, 1);
    NSPointerArray *copy = [pa copy];
    ASSERT_TRUE([copy isKindOfClass:[NSPointerArray class]]);
    ASSERT_EQ(copy.count, 1);
    [pa addPointer:(__bridge void *)@"z"];
    ASSERT_EQ(copy.count, 1);
    ASSERT_TRUE([[NSPointerArray pointerArrayWithOptions:NSPointerFunctionsStrongMemory] isKindOfClass:[NSPointerArray class]]);
}

static void test_pointer_array_weak_and_opaque(void) {
    NSPointerArray *wa = [NSPointerArray weakObjectsPointerArray];
    TTObject *keep = [TTObject objectWithValue:1];
    @autoreleasepool {
        TTObject *gone = [TTObject objectWithValue:2];
        [wa addPointer:(__bridge void *)gone];
        [wa addPointer:(__bridge void *)keep];
        ASSERT_EQ(wa.allObjects.count, 2);
    }
    ASSERT_EQ(wa.count, 2); /* the place stays, as NULL */
    ASSERT_TRUE([wa pointerAtIndex:0] == NULL);
    ASSERT_TRUE([wa pointerAtIndex:1] == (__bridge void *)keep);
    ASSERT_EQ(wa.allObjects.count, 1);
    [wa addPointer:NULL]; /* (Apple's compact needs a NULL added first to notice the weak ones) */
    [wa compact];
    ASSERT_EQ(wa.count, 1);
    ASSERT_TRUE([wa pointerAtIndex:0] == (__bridge void *)keep);

    NSPointerArray *oa = [NSPointerArray pointerArrayWithOptions:(NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality)];
    int x = 1, y = 2;
    [oa addPointer:&x];
    [oa addPointer:&y];
    ASSERT_EQ(oa.count, 2);
    ASSERT_EQ(*(int *)[oa pointerAtIndex:1], 2);
    ASSERT_TRUE([oa pointerAtIndex:0] == &x);
}

/* --- NSHashTable options --- */

static void test_hash_table_options(void) {
    TTObject *k1 = [TTObject objectWithValue:1];
    TTObject *k1b = [TTObject objectWithValue:1];
    NSHashTable *byPointer = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    [byPointer addObject:k1];
    ASSERT_TRUE(![byPointer containsObject:k1b]);
    ASSERT_TRUE([byPointer containsObject:k1]);
    NSHashTable *byEquality = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory];
    [byEquality addObject:k1];
    ASSERT_TRUE([byEquality containsObject:k1b]);
    ASSERT_TRUE([byEquality member:k1b] == k1);
    ASSERT_TRUE([byEquality member:[TTObject objectWithValue:9]] == nil);
    ASSERT_TRUE([byEquality anyObject] == k1);
    ASSERT_EQ(byEquality.count, 1);
    ASSERT_TRUE([byEquality.setRepresentation isKindOfClass:[NSSet class]]);
    ASSERT_EQ(byEquality.setRepresentation.count, 1);
    ASSERT_EQ([[NSHashTable alloc] initWithOptions:0 capacity:3].count, 0);
    ASSERT_TRUE([[[NSHashTable alloc] init] anyObject] == nil);

    NSHashTable *copy = [byEquality copy];
    ASSERT_EQ(copy.count, 1);
    [copy removeObject:k1];
    ASSERT_EQ(byEquality.count, 1);
    ASSERT_EQ(copy.count, 0);

    NSHashTable *a = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory];
    NSHashTable *b = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory];
    [a addObject:@1];
    [a addObject:@2];
    [b addObject:@2];
    [b addObject:@3];
    ASSERT_TRUE([a intersectsHashTable:b]);
    ASSERT_TRUE(![a isSubsetOfHashTable:b]);
    ASSERT_TRUE(![a isEqualToHashTable:b]);
    ASSERT_TRUE([a isEqualToHashTable:[a copy]]);
    [a unionHashTable:b];
    ASSERT_EQ(a.count, 3);
    ASSERT_TRUE([b isSubsetOfHashTable:a]);
    [a intersectHashTable:b];
    ASSERT_EQ(a.count, 2);
    ASSERT_TRUE(![a containsObject:@1]);
    [a minusHashTable:b];
    ASSERT_EQ(a.count, 0);
    ASSERT_TRUE([[NSHashTable weakObjectsHashTable] isKindOfClass:[NSHashTable class]]);
}

/* --- Enumerators --- */

static void test_collection_enumerators(void) {
    NSArray *arr = @[ @1, @2, @3 ];
    NSArray *forward = [arr objectEnumerator].allObjects;
    NSArray *backward = [arr reverseObjectEnumerator].allObjects;
    ASSERT_EQ(forward.count, 3);
    ASSERT_TRUE([forward[0] isEqual:@1]);
    ASSERT_TRUE([forward[2] isEqual:@3]);
    ASSERT_TRUE([backward[0] isEqual:@3]);
    ASSERT_TRUE([backward[2] isEqual:@1]);
    NSEnumerator *e = [arr objectEnumerator];
    ASSERT_TRUE([[e nextObject] isEqual:@1]);
    ASSERT_TRUE([[e nextObject] isEqual:@2]);
    ASSERT_TRUE([[e nextObject] isEqual:@3]);
    ASSERT_TRUE([e nextObject] == nil);
    ASSERT_TRUE([e nextObject] == nil);

    ASSERT_EQ([[NSArray array] objectEnumerator].allObjects.count, 0);

    NSDictionary *d = @{ @"a" : @1 };
    ASSERT_TRUE([[d keyEnumerator].allObjects[0] isEqual:@"a"]);
    ASSERT_TRUE([[d objectEnumerator].allObjects[0] isEqual:@1]);
    ASSERT_TRUE([[d keyEnumerator] nextObject] != nil);
    ASSERT_TRUE([[[NSSet setWithObject:@7] objectEnumerator] nextObject] != nil);
    ASSERT_TRUE([[[NSSet setWithObject:@7] objectEnumerator].allObjects[0] isEqual:@7]);
}

/* compare: of two numbers, as -1, 0, 1 (NSComparisonResult), and that the other way round gives the opposite */
static NSInteger cmp(NSNumber *a, NSNumber *b) {
    NSInteger r = (NSInteger)[a compare:b];
    if ((NSInteger)[b compare:a] != -r) {
        fprintf(stderr, "  FAIL: %s compare: %s is %ld, the other way round is not the opposite\n",
                [[a description] UTF8String], [[b description] UTF8String], (long)r);
        g_current_test_failed = 1;
    }
    return r;
}

static void test_number_compare(void) {
    ASSERT_EQ(cmp(@1, @2), -1);
    ASSERT_EQ(cmp(@2, @1), 1);
    ASSERT_EQ(cmp(@1, @1), 0);
    ASSERT_EQ(cmp(@1.5, @1), 1);
    ASSERT_EQ(cmp(@1, @1.0), 0);
    ASSERT_EQ(cmp(@YES, @1), 0);
    ASSERT_EQ(cmp(@YES, @2), -1);
    ASSERT_EQ(cmp(@NO, @-1), 1);
    ASSERT_EQ(cmp(@YES, @1.0), 0);
    ASSERT_EQ(cmp(@(-1), @YES), -1);
    ASSERT_EQ(cmp([NSNumber numberWithChar:5], [NSNumber numberWithUnsignedShort:5]), 0);
    ASSERT_EQ(cmp(@0.0, @(-0.0)), 0);
    ASSERT_EQ(cmp(@(0.1f), @(0.1)), 1); /* the float is widened: 0.100000001490116 */
    ASSERT_EQ(cmp(@(0.1f), @(0.1f)), 0);

    /* integers exactly, signed with unsigned */
    ASSERT_EQ(cmp(@(ULLONG_MAX), @(-1LL)), 1);
    ASSERT_EQ(cmp(@(ULLONG_MAX), @(LLONG_MAX)), 1);
    ASSERT_EQ(cmp(@(9223372036854775808ULL), @(9223372036854775807LL)), 1);
    ASSERT_EQ(cmp(@(5ULL), @5), 0);
    ASSERT_EQ(cmp(@(5ULL), @(-5)), 1);
    ASSERT_EQ(cmp(@(9007199254740993LL), @(9007199254740993ULL)), 0);
    ASSERT_EQ(cmp(@(9007199254740993LL), @(9007199254740994LL)), -1);

    /* with a floating point number both are doubles: 2^53+1 is 2^53 */
    ASSERT_EQ(cmp(@(9007199254740993LL), @(9007199254740992.0)), 0);
    ASSERT_EQ(cmp(@(9007199254740993LL), @(9007199254740994.0)), -1);
    ASSERT_EQ(cmp(@(LLONG_MAX), @(9223372036854775808.0)), 0);
    ASSERT_EQ(cmp(@(LLONG_MIN), @(-9223372036854775808.0)), 0);
    /* an unsigned long long is taken as the signed one of the same bits (Apple's behaviour) */
    ASSERT_EQ(cmp(@(ULLONG_MAX), @(-1.0)), 0);
    ASSERT_EQ(cmp(@(ULLONG_MAX), @(0.5)), -1);
    ASSERT_EQ(cmp(@(ULLONG_MAX), @(INFINITY)), -1);
    ASSERT_EQ(cmp(@(1ULL << 63), @(1.0)), -1);
    ASSERT_EQ(cmp(@(5ULL), @(4.5)), 1);

    /* infinities */
    ASSERT_EQ(cmp(@(INFINITY), @(-INFINITY)), 1);
    ASSERT_EQ(cmp(@(INFINITY), @(DBL_MAX)), 1);
    ASSERT_EQ(cmp(@(-INFINITY), @(LLONG_MIN)), -1);
    ASSERT_EQ(cmp(@(INFINITY), @(LLONG_MAX)), 1);

    /* NaN: the same as NaN; after the negative numbers (and -0.0), before 0.0 and the positive ones */
    NSNumber *nan = @(NAN);
    ASSERT_EQ(cmp(nan, @(NAN)), 0);
    ASSERT_EQ(cmp(nan, @1), -1);
    ASSERT_EQ(cmp(nan, @0), -1);
    ASSERT_EQ(cmp(nan, @0.0), -1);
    ASSERT_EQ(cmp(nan, @(-0.0)), 1);
    ASSERT_EQ(cmp(nan, @(-1)), 1);
    ASSERT_EQ(cmp(nan, @(-1e300)), 1);
    ASSERT_EQ(cmp(nan, @(INFINITY)), -1);
    ASSERT_EQ(cmp(nan, @(-INFINITY)), 1);
    ASSERT_EQ(cmp(nan, @YES), -1);
    ASSERT_EQ(cmp(nan, @(5ULL)), -1);
    ASSERT_EQ(cmp(nan, @(ULLONG_MAX)), 1);
    ASSERT_EQ(cmp(nan, @(LLONG_MIN)), 1);
    ASSERT_EQ(cmp(nan, @(LLONG_MAX)), -1);
}

static void test_number_equality(void) {
    ASSERT_TRUE([@1 isEqualToNumber:@1.0]);
    ASSERT_TRUE(![@1 isEqualToNumber:@2]);
    ASSERT_TRUE([@YES isEqualToNumber:@1]);
    ASSERT_TRUE(![@(ULLONG_MAX) isEqualToNumber:@(-1LL)]);
    ASSERT_TRUE([@(NAN) isEqualToNumber:@(NAN)]); /* Apple: NaN equals NaN */
    ASSERT_TRUE([@(9007199254740993LL) isEqualToNumber:@(9007199254740992.0)]);
    /* (isEqualToNumber:nil and compare:nil raise on Apple; the library answers NO and NSOrderedSame) */
    ASSERT_TRUE([@1 isEqual:@1.0]);
    ASSERT_TRUE(![@(ULLONG_MAX) isEqual:@(-1LL)]);
    ASSERT_TRUE(![@1 isEqual:@"1"]);
    ASSERT_TRUE(![@1 isEqual:nil]);
    /* numbers which are equal have the same hash, so they are the same member of a set */
    ASSERT_EQ([@1 hash], [@1.0 hash]);
    ASSERT_EQ([@YES hash], [@1 hash]);
    ASSERT_EQ([@0.0 hash], [@(-0.0) hash]);
    ASSERT_EQ([@(NAN) hash], [@(NAN) hash]);
    ASSERT_EQ([@(9007199254740993LL) hash], [@(9007199254740992.0) hash]);
    NSSet *same = [NSSet setWithObjects:@1, @1.0, @YES, @2, nil];
    ASSERT_EQ(same.count, 2);
    NSSet *different = [NSSet setWithObjects:@(ULLONG_MAX), @(-1LL), nil];
    ASSERT_EQ(different.count, 2);
}

static void test_sort_with_selector(void) {
    NSArray *numbers = @[ @3, @1.5, @2, @YES, @(-4) ];
    NSArray *sorted = [numbers sortedArrayUsingSelector:@selector(compare:)];
    ASSERT_STR_EQ([[sorted componentsJoinedByString:@" "] UTF8String], "-4 1 1.5 2 3");
    ASSERT_EQ(numbers.count, 5); /* the original is not changed */
    ASSERT_TRUE([numbers[0] isEqual:@3]);

    NSMutableArray *mutable = [numbers mutableCopy];
    [mutable sortUsingSelector:@selector(compare:)];
    ASSERT_TRUE([mutable isEqualToArray:sorted]);
    ASSERT_EQ(mutable.count, 5);
    [mutable removeAllObjects];
    [mutable sortUsingSelector:@selector(compare:)];
    ASSERT_EQ(mutable.count, 0);

    /* a number which is equal keeps its place (stable) */
    NSArray *ties = @[ @1.0, @1, @YES, @0 ];
    NSArray *tiesSorted = [ties sortedArrayUsingSelector:@selector(compare:)];
    ASSERT_TRUE(tiesSorted[0] == ties[3]);
    ASSERT_TRUE(tiesSorted[1] == ties[0]);
    ASSERT_TRUE(tiesSorted[2] == ties[1]);
    ASSERT_TRUE(tiesSorted[3] == ties[2]);

    NSArray *strings = @[ @"b", @"B", @"a", @"A", @"10", @"9" ];
    NSArray *stringsSorted = [strings sortedArrayUsingSelector:@selector(compare:)];
    ASSERT_STR_EQ([[stringsSorted componentsJoinedByString:@" "] UTF8String], "10 9 A B a b");
    NSMutableArray *mutableStrings = [strings mutableCopy];
    [mutableStrings sortUsingSelector:@selector(compare:)];
    ASSERT_TRUE([mutableStrings isEqualToArray:stringsSorted]);
    [mutableStrings sortUsingSelector:@selector(caseInsensitiveCompare:)];
    ASSERT_TRUE([mutableStrings[0] isEqual:@"10"]);
    ASSERT_TRUE([mutableStrings[1] isEqual:@"9"]);
}

static void test_objects_lists(void) {
    NSArray *a = [NSArray arrayWithObjects:@1, @2, @3, nil];
    ASSERT_STR_EQ([[a componentsJoinedByString:@" "] UTF8String], "1 2 3");
    NSArray *upToNil = [NSArray arrayWithObjects:@1, nil, @3, nil];
    ASSERT_EQ(upToNil.count, 1); /* the list ends at the first nil */
    NSArray *xy = [[NSArray alloc] initWithObjects:@"x", @"y", nil];
    ASSERT_EQ(xy.count, 2);
    ASSERT_TRUE([xy[1] isEqual:@"y"]);
    NSMutableArray *m = [NSMutableArray arrayWithObjects:@"p", @"q", nil];
    [m addObject:@"r"];
    ASSERT_EQ(m.count, 3);
    NSMutableArray *m2 = [[NSMutableArray alloc] initWithObjects:@"p", nil];
    [m2 addObject:@"r"];
    ASSERT_EQ(m2.count, 2);

    NSSet *s = [NSSet setWithObjects:@1, @1, @2, nil];
    ASSERT_EQ(s.count, 2);
    ASSERT_TRUE([s containsObject:@1] && [s containsObject:@2]);
    NSSet *setUpToNil = [NSSet setWithObjects:@1, nil, @2, nil];
    ASSERT_EQ(setUpToNil.count, 1);
    NSSet *ab = [[NSSet alloc] initWithObjects:@"a", @"b", @"a", nil];
    ASSERT_EQ(ab.count, 2);
    NSMutableSet *ms = [NSMutableSet setWithObjects:@1, nil];
    [ms addObject:@2];
    ASSERT_EQ(ms.count, 2);
    NSMutableSet *ms2 = [[NSMutableSet alloc] initWithObjects:@1, @2, nil];
    ASSERT_EQ(ms2.count, 2);
    NSCountedSet *cs = [NSCountedSet setWithObjects:@1, @1, @2, nil];
    ASSERT_EQ(cs.count, 2);
    ASSERT_EQ([cs countForObject:@1], 2);
    ASSERT_EQ([cs countForObject:@2], 1);
    NSCountedSet *cs2 = [[NSCountedSet alloc] initWithObjects:@1, @1, nil];
    ASSERT_EQ([cs2 countForObject:@1], 2);

    NSOrderedSet *os = [NSOrderedSet orderedSetWithObjects:@3, @1, @3, @2, nil];
    ASSERT_DESC(os, "{(\n    3,\n    1,\n    2\n)}");
    NSOrderedSet *osUpToNil = [NSOrderedSet orderedSetWithObjects:@1, nil, @2, nil];
    ASSERT_EQ(osUpToNil.count, 1);
    NSOrderedSet *abSet = [[NSOrderedSet alloc] initWithObjects:@"a", @"b", nil];
    ASSERT_DESC(abSet, "{(\n    a,\n    b\n)}");
    NSMutableOrderedSet *mos = [NSMutableOrderedSet orderedSetWithObjects:@1, nil];
    [mos addObject:@2];
    ASSERT_EQ(mos.count, 2);
    ASSERT_TRUE([mos isKindOfClass:[NSMutableOrderedSet class]]);
    ASSERT_TRUE([ms isKindOfClass:[NSMutableSet class]]);
}

/* --- Descriptions of arrays and dictionaries --- */

static void test_array_description(void) {
    ASSERT_DESC(@[], "(\n)");
    ASSERT_DESC([NSMutableArray array], "(\n)");
    /* the description of every item, in quotes unless it is only ASCII letters and digits ("-4" and "1.5" too) */
    ASSERT_DESC((@[ @3, @1.5, @2, @YES, @(-4), @0.0, @(-0.5) ]),
                "(\n    3,\n    \"1.5\",\n    2,\n    1,\n    \"-4\",\n    0,\n    \"-0.5\"\n)");
    ASSERT_DESC((@[ @"a", @"a b", @"a_b", @"", @"A1", @"1a", @"\"q\"", @"x\ny", @"tab\tt", @"\u00e9", @"a\\b", @"\U0001F600", @"\r" ]),
                "(\n    a,\n    \"a b\",\n    \"a_b\",\n    \"\",\n    A1,\n    1a,\n    \"\\\"q\\\"\",\n    \"x\\ny\",\n"
                "    \"tab\\tt\",\n    \"\\U00e9\",\n    \"a\\\\b\",\n    \"\\Ud83d\\Ude00\",\n    \"\r\"\n)");
    ASSERT_DESC((@[ @"-", @"0", @"007" ]), "(\n    \"-\",\n    0,\n    007\n)");
    NSMutableArray *mutable = [NSMutableArray arrayWithObjects:@"p q", @1, nil];
    ASSERT_DESC(mutable, "(\n    \"p q\",\n    1\n)");
    /* arrays and dictionaries in it are laid out, one level further in; a set is written as a quoted string */
    ASSERT_DESC((@[ @1, @[ @2, @[ @3 ] ], @{ @"k" : @"v", @"a b" : @[ @1 ] } ]),
                "(\n    1,\n        (\n        2,\n                (\n            3\n        )\n    ),\n"
                "        {\n        \"a b\" =         (\n            1\n        );\n        k = v;\n    }\n)");
    ASSERT_DESC((@[ @[], @{} ]), "(\n        (\n    ),\n        {\n    }\n)");
    ASSERT_DESC(@[ [NSSet setWithObject:@4] ], "(\n    \"{(\\n    4\\n)}\"\n)");
    ASSERT_DESC(@[ [NSNull null] ], "(\n    \"<null>\"\n)");
    /* data is not quoted */
    ASSERT_DESC(@[ [NSData dataWithBytes:"ab" length:2] ], "(\n    {length = 2, bytes = 0x6162}\n)");
    NSString *object = [@[ [TTObject objectWithValue:1] ] description];
    ASSERT_TRUE([object hasPrefix:@"(\n    \"<TTObject: "]);
    ASSERT_TRUE([object hasSuffix:@">\"\n)"]);
    ASSERT_STR_EQ([[(@[ @1, @[ @2 ] ]) descriptionWithLocale:nil indent:1] UTF8String],
                  "    (\n        1,\n                (\n            2\n        )\n    )");
    ASSERT_STR_EQ([[@[ @1.5 ] descriptionWithLocale:nil] UTF8String], "(\n    \"1.5\"\n)");
    NSString *formatted = [NSString stringWithFormat:@"x %@ y", (@[ @1, @"a b" ])];
    ASSERT_STR_EQ([formatted UTF8String], "x (\n    1,\n    \"a b\"\n) y");
    ASSERT_STR_EQ([[(@[ @[ @1, @2 ], @3 ]) componentsJoinedByString:@"|"] UTF8String], "(\n    1,\n    2\n)|3");
}

static void test_dictionary_description(void) {
    ASSERT_DESC(@{}, "{\n}");
    /* keys which are all strings are in the order of compare: */
    ASSERT_DESC((@{ @"b" : @1, @"a" : @2, @"B" : @3, @"10" : @4, @"9" : @5 }),
                "{\n    10 = 4;\n    9 = 5;\n    B = 3;\n    a = 2;\n    b = 1;\n}");
    ASSERT_DESC((@{ @"a b" : @"c,d", @"x" : [NSNull null] }), "{\n    \"a b\" = \"c,d\";\n    x = \"<null>\";\n}");
    ASSERT_DESC((@{ @2 : @"two", @1 : @"o n e" }), "{\n    1 = \"o n e\";\n    2 = two;\n}");
    ASSERT_DESC((@{ @"d" : [NSData dataWithBytes:"ab" length:2], @"s" : [NSSet setWithObject:@1] }),
                "{\n    d = {length = 2, bytes = 0x6162};\n    s = \"{(\\n    1\\n)}\";\n}");
    ASSERT_STR_EQ([[@{ @"a" : @[ @1 ] } descriptionWithLocale:nil indent:2] UTF8String],
                  "        {\n            a =             (\n                1\n            );\n        }");
    NSMutableDictionary *mutable = [NSMutableDictionary dictionary];
    mutable[@"k"] = @[ @"v w" ];
    ASSERT_DESC(mutable, "{\n    k =     (\n        \"v w\"\n    );\n}");
}

static void test_set_description_quotes(void) {
    ASSERT_DESC([NSSet setWithObject:@"a b"], "{(\n    \"a b\"\n)}");
    ASSERT_DESC(([NSOrderedSet orderedSetWithObjects:@"a b", @"c", nil]), "{(\n    \"a b\",\n    c\n)}");
    ASSERT_DESC(([NSOrderedSet orderedSetWithObjects:@[ @1 ], @{ @"a" : @1 }, nil]),
                "{(\n        (\n        1\n    ),\n        {\n        a = 1;\n    }\n)}");
    ASSERT_DESC([NSSet setWithObject:(@[ @1, @2 ])], "{(\n        (\n        1,\n        2\n    )\n)}");
    /* a set right in a set is laid out, one level further in; in an array or a dictionary it is a quoted string */
    ASSERT_DESC([NSSet setWithObject:[NSSet setWithObject:@"a b"]], "{(\n        {(\n        \"a b\"\n    )}\n)}");
    ASSERT_DESC([NSSet setWithObject:[NSSet set]], "{(\n        {(\n    )}\n)}");
    ASSERT_DESC([NSSet setWithObject:[NSSet setWithObject:[NSSet setWithObject:@"x"]]],
                "{(\n        {(\n                {(\n            x\n        )}\n    )}\n)}");
    ASSERT_DESC([NSOrderedSet orderedSetWithObject:[NSSet setWithObject:@"z"]], "{(\n        {(\n        z\n    )}\n)}");
    ASSERT_DESC([NSSet setWithObject:[NSOrderedSet orderedSetWithObject:@"z"]], "{(\n        {(\n        z\n    )}\n)}");
    ASSERT_DESC([NSSet setWithObject:(@[ @"a", [NSSet setWithObject:@"v"] ])],
                "{(\n        (\n        a,\n        \"{(\\n    v\\n)}\"\n    )\n)}");
    ASSERT_DESC(@{ @"k" : [NSSet setWithObject:[NSSet setWithObject:@"v"]] },
                "{\n    k = \"{(\\n        {(\\n        v\\n    )}\\n)}\";\n}");
}

/* --- Variadic constructors --- */

static void test_dictionary_objects_and_keys(void) {
    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithObjectsAndKeys:@1, @"a", @2, @"b", nil];
    ASSERT_TRUE([m isKindOfClass:[NSMutableDictionary class]]);
    m[@"c"] = @3;
    ASSERT_EQ(m.count, 3);
    ASSERT_TRUE([m[@"a"] isEqual:@1]);
    ASSERT_TRUE([m[@"b"] isEqual:@2]);
    NSDictionary *d = [NSDictionary dictionaryWithObjectsAndKeys:@"x", @"k", nil];
    ASSERT_EQ(d.count, 1);
    ASSERT_TRUE([d[@"k"] isEqual:@"x"]);
    ASSERT_TRUE([[NSDictionary dictionaryWithObjectsAndKeys:@1, @"a", nil, @"b", nil] count] == 1); /* ends at the first nil value */
    NSDictionary *i = [[NSDictionary alloc] initWithObjectsAndKeys:@1, @"a", @2, @"b", nil];
    ASSERT_EQ(i.count, 2);
    ASSERT_TRUE([i[@"b"] isEqual:@2]);
    NSMutableDictionary *mi = [[NSMutableDictionary alloc] initWithObjectsAndKeys:@1, @"a", nil];
    [mi setObject:@2 forKey:@"b"];
    ASSERT_EQ(mi.count, 2);
    ASSERT_DESC(([NSMutableDictionary dictionaryWithObjectsAndKeys:@1, @"a", @2, @"b", nil]), "{\n    a = 1;\n    b = 2;\n}");

    NSMutableArray *a = [NSMutableArray arrayWithObjects:@1, @2, nil];
    ASSERT_TRUE([a isKindOfClass:[NSMutableArray class]]);
    [a addObject:@3];
    ASSERT_DESC(a, "(\n    1,\n    2,\n    3\n)");
}

/* --- NSString compare: and isEqualToString: with nil and with other objects --- */

static NSString *no_string(void) {
    return nil;
}

static void test_string_compare_with_nil_and_non_strings(void) {
    NSString *none = no_string();
    ASSERT_EQ([@"a" compare:none], NSOrderedDescending);
    ASSERT_EQ([@"" compare:none], NSOrderedDescending);
    ASSERT_EQ([@"a" compare:none options:NSCaseInsensitiveSearch], NSOrderedDescending);
    ASSERT_EQ([@"a" caseInsensitiveCompare:none], NSOrderedDescending);
    ASSERT_EQ([@"a" localizedCompare:none], NSOrderedDescending);
    ASSERT_EQ([@"a" localizedCaseInsensitiveCompare:none], NSOrderedDescending);
    ASSERT_EQ([@"a" localizedStandardCompare:none], NSOrderedDescending);
    ASSERT_EQ([[NSMutableString stringWithString:@"a"] compare:none], NSOrderedDescending);
    /* (compare: with an object which is not a string raises on Apple, an unrecognized selector; it is not tested) */
    ASSERT_TRUE(![@"a" isEqualToString:none]);
    ASSERT_TRUE(![@"1" isEqualToString:(NSString *)@1]);
    ASSERT_TRUE(![@"<null>" isEqualToString:(NSString *)[NSNull null]]);
    ASSERT_TRUE(![[NSMutableString stringWithString:@"1"] isEqualToString:(NSString *)@1]);
    ASSERT_TRUE(![@"1" isEqual:@1]);
    ASSERT_TRUE([@"1" isEqualToString:[NSMutableString stringWithString:@"1"]]);
}

/* --- Key-value coding --- */

@interface TTPerson : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) int age;
@property (nonatomic, strong) TTPerson *child;
@end

@implementation TTPerson
- (NSString *)getComputed { return @"got"; }
- (BOOL)isActive { return YES; }
- (NSString *)_under { return @"underscored"; }
- (unsigned char)small { return 200; }
- (NSString *)description { return [NSString stringWithFormat:@"P %@", _name]; }
@end

/* Methods of several of the names valueForKey: looks for */
@interface TTAccessors : NSObject
@end

@implementation TTAccessors
- (NSString *)getValue { return @"get"; }
- (NSString *)value { return @"plain"; }
- (NSString *)isValue { return @"is"; }
- (NSString *)_value { return @"underscore"; }
- (NSString *)isOther { return @"is-other"; }
- (NSString *)_other { return @"underscore-other"; }
- (NSString *)_third { return @"underscore-third"; }
@end

static TTPerson *person(NSString *name, int age) {
    TTPerson *p = [[TTPerson alloc] init];
    p.name = name;
    p.age = age;
    return p;
}

/* Getters of a short: only the low 16 bits of what the function leaves in the register are the value */
static unsigned int short_getter(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return 0x7A5AFFFEu;
}

static void test_key_value_coding_of_shorts(void) {
    class_addMethod([TTPerson class], sel_registerName("signedShort"), (IMP)(void *)short_getter, "s16@0:8");
    class_addMethod([TTPerson class], sel_registerName("unsignedShort"), (IMP)(void *)short_getter, "S16@0:8");
    TTPerson *x = person(@"x", 7);
    ASSERT_EQ([[x valueForKey:@"signedShort"] longLongValue], -2);
    ASSERT_EQ([[x valueForKey:@"unsignedShort"] longLongValue], 65534);
}

static void test_key_value_coding(void) {
    TTPerson *x = person(@"x", 7);
    x.child = person(@"child", 1);
    TTPerson *nameless = person(nil, 2);
    ASSERT_TRUE([[x valueForKey:@"name"] isEqual:@"x"]);
    ASSERT_TRUE([[x valueForKey:@"age"] isEqual:@7]);
    ASSERT_TRUE([[x valueForKey:@"computed"] isEqual:@"got"]);
    ASSERT_TRUE([[x valueForKey:@"active"] isEqual:@YES]);
    ASSERT_TRUE([[x valueForKey:@"under"] isEqual:@"underscored"]);
    ASSERT_TRUE([[x valueForKey:@"small"] isEqual:@200]);
    ASSERT_TRUE([nameless valueForKey:@"name"] == nil);
    ASSERT_TRUE([[x valueForKeyPath:@"child.name"] isEqual:@"child"]);
    ASSERT_TRUE([x valueForKeyPath:@"child.child.name"] == nil);
    ASSERT_TRUE([[x valueForKeyPath:@"name"] isEqual:@"x"]);

    TTAccessors *accessors = [[TTAccessors alloc] init];
    ASSERT_TRUE([[accessors valueForKey:@"value"] isEqual:@"get"]);
    ASSERT_TRUE([[accessors valueForKey:@"other"] isEqual:@"is-other"]);
    ASSERT_TRUE([[accessors valueForKey:@"third"] isEqual:@"underscore-third"]);

    ASSERT_TRUE([[@5 valueForKey:@"intValue"] isEqual:@5]);
    ASSERT_TRUE([[@"abc" valueForKey:@"length"] isEqual:@3]);
    ASSERT_TRUE([[@"abc" valueForKey:@"uppercaseString"] isEqual:@"ABC"]);

    /* a dictionary: the object of the key; "@count" is its own count */
    NSDictionary *d = @{ @"a" : @1, @"n" : @{ @"b" : @2 } };
    ASSERT_TRUE([[d valueForKey:@"a"] isEqual:@1]);
    ASSERT_TRUE([d valueForKey:@"missing"] == nil);
    ASSERT_TRUE([d valueForKey:@"count"] == nil);
    ASSERT_TRUE([[d valueForKey:@"@count"] isEqual:@2]);
    ASSERT_TRUE([[d valueForKeyPath:@"n.b"] isEqual:@2]);

    /* an array: the values of its objects, NSNull for nil */
    NSArray *people = @[ x, nameless ];
    ASSERT_TRUE([[people valueForKey:@"name"] isEqual:(@[ @"x", [NSNull null] ])]);
    ASSERT_TRUE([[people valueForKey:@"age"] isEqual:(@[ @7, @2 ])]);
    ASSERT_TRUE([[people valueForKey:@"@count"] isEqual:@2]);
    ASSERT_TRUE([[people valueForKeyPath:@"child.name"] isEqual:(@[ @"child", [NSNull null] ])]);
    ASSERT_TRUE([[people valueForKeyPath:@"@count"] isEqual:@2]);
    ASSERT_TRUE([[@[] valueForKey:@"name"] isEqual:@[]]);
    NSArray *nested = @[ @[ x ], @[ nameless, x ] ];
    ASSERT_TRUE([[nested valueForKey:@"name"] isEqual:(@[ @[ @"x" ], @[ [NSNull null], @"x" ] ])]);
    ASSERT_TRUE([[people valueForKeyPath:@"name"] isKindOfClass:[NSArray class]]);

    /* a set: a set of the values, nil left out */
    NSSet *names = [[NSSet setWithObjects:x, nameless, nil] valueForKey:@"name"];
    ASSERT_TRUE([names isEqual:[NSSet setWithObject:@"x"]]);
    ASSERT_TRUE([[[NSSet setWithObjects:x, nameless, nil] valueForKey:@"@count"] isEqual:@2]);
}

/* --- NSSortDescriptor --- */

static void test_sort_descriptors(void) {
    TTPerson *a = person(@"a", 7), *none = person(nil, 2), *b = person(@"b", 7), *B = person(@"B", 1);
    a.child = person(@"child", 0);
    NSArray *people = @[ a, none, b, B ];
    NSSortDescriptor *byName = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES];
    ASSERT_STR_EQ([byName.key UTF8String], "name");
    ASSERT_TRUE(byName.ascending);
    ASSERT_TRUE(sel_isEqual(byName.selector, @selector(compare:)));
    ASSERT_DESC(byName, "(name, ascending, NO, compare:)");
    ASSERT_DESC([byName reversedSortDescriptor], "(name, descending, NO, compare:)");
    ASSERT_DESC([NSSortDescriptor sortDescriptorWithKey:nil ascending:YES], "(, ascending, NO, compare:)");
    ASSERT_DESC([NSSortDescriptor sortDescriptorWithKey:@"name" ascending:NO selector:@selector(localizedCompare:)],
                "(name, descending, NO, localizedCompare:)");
    ASSERT_TRUE(sel_isEqual([[NSSortDescriptor alloc] initWithKey:@"a" ascending:YES selector:NULL].selector, @selector(compare:)));

    /* nil comes first */
    ASSERT_DESC([people sortedArrayUsingDescriptors:@[ byName ]], "(\n    \"P (null)\",\n    \"P B\",\n    \"P a\",\n    \"P b\"\n)");
    ASSERT_DESC([people sortedArrayUsingDescriptors:@[ [byName reversedSortDescriptor] ]],
                "(\n    \"P b\",\n    \"P a\",\n    \"P B\",\n    \"P (null)\"\n)");
    ASSERT_DESC(([people sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"age" ascending:YES], byName ]]),
                "(\n    \"P B\",\n    \"P (null)\",\n    \"P a\",\n    \"P b\"\n)");
    /* stable: b and B are the same case insensitively and keep their order */
    NSSortDescriptor *insensitive = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(caseInsensitiveCompare:)];
    ASSERT_DESC([people sortedArrayUsingDescriptors:@[ insensitive ]], "(\n    \"P (null)\",\n    \"P a\",\n    \"P b\",\n    \"P B\"\n)");
    ASSERT_DESC([people sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"child.name" ascending:YES] ]],
                "(\n    \"P (null)\",\n    \"P b\",\n    \"P B\",\n    \"P a\"\n)");
    ASSERT_DESC(([@[ @3, @1, @2 ] sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:nil ascending:YES] ]]), "(\n    1,\n    2,\n    3\n)");
    ASSERT_DESC(([@[ @3, @1, @2 ] sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"self" ascending:NO] ]]), "(\n    3,\n    2,\n    1\n)");
    ASSERT_DESC(([@[ @3, @1, @2 ] sortedArrayUsingDescriptors:@[]]), "(\n    3,\n    1,\n    2\n)");
    /* NSNull is taken as nil */
    ASSERT_DESC(([@[ @"b", [NSNull null], @"a" ] sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"self" ascending:YES] ]]),
                "(\n    \"<null>\",\n    a,\n    b\n)");
    ASSERT_EQ(people.count, 4); /* the original is not changed */
    ASSERT_TRUE(people[0] == a);

    ASSERT_EQ([byName compareObject:a toObject:b], NSOrderedAscending);
    ASSERT_EQ([byName compareObject:none toObject:b], NSOrderedAscending);
    ASSERT_EQ([byName compareObject:b toObject:none], NSOrderedDescending);
    ASSERT_EQ([byName compareObject:none toObject:none], NSOrderedSame);
    ASSERT_EQ([[byName reversedSortDescriptor] compareObject:a toObject:none], NSOrderedAscending);

    /* a comparator: not called for nil */
    __block int nilCalls = 0;
    NSSortDescriptor *byAge = [NSSortDescriptor sortDescriptorWithKey:@"age" ascending:NO comparator:^NSComparisonResult(id p, id q) {
        if (!p || !q) nilCalls++;
        return [p compare:q];
    }];
    ASSERT_TRUE(byAge.selector == NULL);
    ASSERT_TRUE(!byAge.ascending);
    ASSERT_DESC([people sortedArrayUsingDescriptors:@[ byAge ]], "(\n    \"P a\",\n    \"P b\",\n    \"P (null)\",\n    \"P B\"\n)");
    NSSortDescriptor *byNameBlock = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES comparator:^NSComparisonResult(id p, id q) {
        if (!p || !q) nilCalls++;
        return [p compare:q];
    }];
    ASSERT_DESC([people sortedArrayUsingDescriptors:@[ byNameBlock ]], "(\n    \"P (null)\",\n    \"P B\",\n    \"P a\",\n    \"P b\"\n)");
    ASSERT_EQ(nilCalls, 0);
    ASSERT_TRUE([[byAge.reversedSortDescriptor description] hasPrefix:@"(age, ascending, NO, BLOCK(0x"]);
    ASSERT_TRUE([[byAge description] hasPrefix:@"(age, descending, NO, BLOCK(0x"]);
    ASSERT_EQ(byAge.comparator(@1, @2), NSOrderedAscending); /* the block as it is, not reversed */
    ASSERT_TRUE(byName.comparator == nil);

    NSMutableArray *mutable = [people mutableCopy];
    [mutable sortUsingDescriptors:@[ byName ]];
    ASSERT_DESC(mutable, "(\n    \"P (null)\",\n    \"P B\",\n    \"P a\",\n    \"P b\"\n)");

    ASSERT_TRUE([byName isEqual:[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]);
    ASSERT_TRUE(![byName isEqual:[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:NO]]);
    ASSERT_TRUE(![byName isEqual:insensitive]);
    ASSERT_TRUE(![byName isEqual:[NSSortDescriptor sortDescriptorWithKey:@"age" ascending:YES]]);
    ASSERT_TRUE([byName copy] == byName);
}

static void test_sort_descriptors_are_archived(void) {
    ASSERT_TRUE([NSSortDescriptor supportsSecureCoding]);
    ASSERT_TRUE([NSSortDescriptor conformsToProtocol:@protocol(NSSecureCoding)]);
    NSDictionary *a = @{ @"n" : @"a" }, *B = @{ @"n" : @"B" };
    NSSortDescriptor *byName = [NSSortDescriptor sortDescriptorWithKey:@"n" ascending:NO selector:@selector(caseInsensitiveCompare:)];
    NSSortDescriptor *noKey = [NSSortDescriptor sortDescriptorWithKey:nil ascending:YES];
    for (NSSortDescriptor *descriptor in @[ byName, noKey ]) {
        for (int secure = 0; secure < 2; secure++) {
            NSError *error = nil;
            NSData *data = [NSKeyedArchiver archivedDataWithRootObject:descriptor requiringSecureCoding:secure error:&error];
            ASSERT_TRUE(data != nil && error == nil);
            NSSortDescriptor *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSSortDescriptor class] fromData:data error:&error];
            ASSERT_TRUE([back isEqual:descriptor]);
            ASSERT_STR_EQ([[back description] UTF8String], [[descriptor description] UTF8String]);
            [back allowEvaluation];
            if (descriptor == byName) {
                ASSERT_EQ([back compareObject:a toObject:B], NSOrderedDescending);
                ASSERT_TRUE([(@[ a, B ]) sortedArrayUsingDescriptors:@[ back ]][0] == B);
            } else {
                ASSERT_TRUE(back.key == nil);
                ASSERT_EQ([back compareObject:@1 toObject:@2], NSOrderedAscending);
            }
        }
    }

    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:byName requiringSecureCoding:YES error:&error];
    NSSortDescriptor *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSSortDescriptor class] fromData:data error:&error];
    /* the reversed one of a descriptor from a secure archive compares at once */
    ASSERT_EQ([back.reversedSortDescriptor compareObject:a toObject:B], NSOrderedAscending);
#ifndef _WIN32
    /* the descriptor itself does not before allowEvaluation: the program ends (in a process of its own here) */
    fflush(NULL);
    pid_t child = fork();
    if (child == 0) {
        fclose(stderr);
        [back compareObject:a toObject:B];
        _exit(0);
    }
    int status = 0;
    ASSERT_TRUE(child > 0 && waitpid(child, &status, 0) == child);
    ASSERT_TRUE(WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
#endif

    /* a comparator cannot be archived, nor what holds such a descriptor; the next archive is not affected */
    NSSortDescriptor *block = [NSSortDescriptor sortDescriptorWithKey:@"n" ascending:YES comparator:^NSComparisonResult(id p, id q) {
        return [p compare:q];
    }];
    ASSERT_TRUE([NSKeyedArchiver archivedDataWithRootObject:block requiringSecureCoding:YES error:&error] == nil);
    ASSERT_STR_EQ([error.domain UTF8String], "NSCocoaErrorDomain");
    ASSERT_EQ(error.code, 4866);
    ASSERT_TRUE([NSKeyedArchiver archivedDataWithRootObject:(@[ @"x", block ]) requiringSecureCoding:NO error:&error] == nil);
    ASSERT_EQ(error.code, 4866);
    ASSERT_TRUE([NSKeyedArchiver archivedDataWithRootObject:(@[ @"x", byName ]) requiringSecureCoding:NO error:&error] != nil);
}

/* --- NSURL equality --- */

static void test_url_equality_and_hash(void) {
    NSURL *u = [NSURL URLWithString:@"http://a.com/x"];
    NSURL *same = [NSURL URLWithString:@"http://a.com/x"];
    ASSERT_TRUE([u isEqual:same]);
    ASSERT_EQ([u hash], [same hash]);
    ASSERT_TRUE(![u isEqual:[NSURL URLWithString:@"HTTP://A.com/x"]]); /* the text as it is, no normalization */
    ASSERT_TRUE(![[NSURL URLWithString:@"http://a.com/%7E"] isEqual:[NSURL URLWithString:@"http://a.com/~"]]);
    ASSERT_TRUE([[NSURL URLWithString:[NSMutableString stringWithString:@"http://a.com/x"]] isEqual:u]);
    ASSERT_TRUE(![u isEqual:@"http://a.com/x"]);
    ASSERT_TRUE(![u isEqual:nil]);
    NSURL *f = [NSURL fileURLWithPath:@"/no-such-folder-for-a-test/a"];
    ASSERT_TRUE([f isEqual:[NSURL fileURLWithPath:@"/no-such-folder-for-a-test/a"]]);
    ASSERT_EQ([f hash], [[NSURL fileURLWithPath:@"/no-such-folder-for-a-test/a"] hash]);
    ASSERT_TRUE(![f isEqual:[NSURL fileURLWithPath:@"/no-such-folder-for-a-test/a/"]]); /* a directory URL */
    ASSERT_TRUE(![f isEqual:[NSURL fileURLWithPath:@"/no-such-folder-for-a-test/a" isDirectory:YES]]);
    /* so URLs work as members of sets and keys of dictionaries */
    ASSERT_EQ(([NSSet setWithObjects:u, same, [NSURL URLWithString:@"http://a.com/y"], nil].count), 2);
    ASSERT_TRUE([[@{ u : @"v" } objectForKey:same] isEqual:@"v"]);
    ASSERT_EQ([@[ f ] indexOfObject:[NSURL fileURLWithPath:@"/no-such-folder-for-a-test/a"]], 0);
    ASSERT_TRUE([u copy] == u);
}

/* --- NSRect --- */

static void test_contains_rect(void) {
    NSRect a = NSMakeRect(0, 0, 10, 10);
    ASSERT_TRUE(NSContainsRect(a, NSMakeRect(2, 2, 3, 3)));
    ASSERT_TRUE(NSContainsRect(a, a));
    ASSERT_TRUE(NSContainsRect(a, NSMakeRect(5, 5, 5, 5))); /* the edges touch */
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(5, 5, 6, 5)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(5, 5, 5, 6)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(-1, 2, 3, 3)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(2, -1, 3, 3)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(20, 20, 1, 1)));
    ASSERT_TRUE(!NSContainsRect(NSMakeRect(2, 2, 3, 3), a));
    /* an empty rectangle is in none, and holds none */
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(5, 5, 0, 0)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(5, 5, 0, 2)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(5, 5, 2, 0)));
    ASSERT_TRUE(!NSContainsRect(NSZeroRect, NSZeroRect));
    ASSERT_TRUE(!NSContainsRect(NSMakeRect(5, 5, 0, 5), NSMakeRect(5, 5, 0, 2)));
    ASSERT_TRUE(!NSContainsRect(a, NSMakeRect(8, 8, -3, -3)));
    ASSERT_TRUE(!NSContainsRect(NSMakeRect(10, 10, -10, -10), NSMakeRect(2, 2, 3, 3)));
}

/* --- Pointers into an object --- */

/* The pointer which UTF8String and bytes give is good until the autorelease pool is drained, also when nothing refers to
   the object any more. (Only optimized code lets go of the object at once without that.) */
static void test_pointers_into_an_object_outlive_the_last_use_of_it(void) {
    static const char first[] = "a text of its own, number one", second[] = "ANOTHER TEXT, OF THE SAME LEN";
    NSMutableArray *others = [NSMutableArray array]; /* (they take the memory, if it is free) */
    const char *text = [[NSString alloc] initWithUTF8String:first].UTF8String;
    for (int i = 0; i < 200; i++) [others addObject:[[NSString alloc] initWithUTF8String:second]];
    ASSERT_STR_EQ(text, first);
    const char *bytes = [[NSData alloc] initWithBytes:first length:sizeof(first)].bytes;
    for (int i = 0; i < 200; i++) [others addObject:[[NSData alloc] initWithBytes:second length:sizeof(second)]];
    ASSERT_STR_EQ(bytes, first);
    ASSERT_EQ(others.count, 400);
}

void run_foundation_types_tests(void) {
    RUN_TEST(test_contains_rect);
    RUN_TEST(test_pointers_into_an_object_outlive_the_last_use_of_it);
    RUN_TEST(test_array_description);
    RUN_TEST(test_dictionary_description);
    RUN_TEST(test_set_description_quotes);
    RUN_TEST(test_dictionary_objects_and_keys);
    RUN_TEST(test_string_compare_with_nil_and_non_strings);
    RUN_TEST(test_key_value_coding);
    RUN_TEST(test_key_value_coding_of_shorts);
    RUN_TEST(test_sort_descriptors);
    RUN_TEST(test_sort_descriptors_are_archived);
    RUN_TEST(test_url_equality_and_hash);
    RUN_TEST(test_number_compare);
    RUN_TEST(test_number_equality);
    RUN_TEST(test_sort_with_selector);
    RUN_TEST(test_objects_lists);
    RUN_TEST(test_data_description);
    RUN_TEST(test_mutable_data_edits);
    RUN_TEST(test_data_copies_and_equality);
    RUN_TEST(test_data_sub_ranges);
    RUN_TEST(test_date_description);
    RUN_TEST(test_date_arithmetic_and_comparison);
    RUN_TEST(test_index_path);
    RUN_TEST(test_counted_set);
    RUN_TEST(test_set_additions);
    RUN_TEST(test_mutable_ordered_set);
    RUN_TEST(test_ordered_set_reading);
    RUN_TEST(test_standard_sets_latin1);
    RUN_TEST(test_standard_sets_beyond_latin1);
    RUN_TEST(test_character_set_basics);
    RUN_TEST(test_mutable_character_set);
    RUN_TEST(test_character_set_trimming);
    RUN_TEST(test_map_table_strong);
    RUN_TEST(test_map_table_personalities_and_copy_in);
    RUN_TEST(test_map_table_weak);
    RUN_TEST(test_pointer_array);
    RUN_TEST(test_pointer_array_weak_and_opaque);
    RUN_TEST(test_hash_table_options);
    RUN_TEST(test_collection_enumerators);
}
