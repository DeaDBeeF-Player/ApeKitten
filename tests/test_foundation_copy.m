/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite "foundationcopy" (GTK; "foundation_copy" on Windows): what copy and mutableCopy give, and isEqual: with hash,
 * for the Foundation classes, as Foundation does it (probed on macOS):
 *  - an immutable object is its own copy; the copy of a mutable one is an immutable snapshot, of another object;
 *  - mutableCopy is a mutable object of its own;
 *  - equal contents are equal, mutable or not, with the same hash;
 * and the constant strings with characters beyond ASCII (the compiler emits them as UTF-16 for this runtime).
 *
 * NSMutableData, NSCountedSet, NSMutableOrderedSet, NSMutableCharacterSet, NSDate and NSIndexPath are in
 * test_foundation_types.m.
 */

#import <Foundation/Foundation.h>
#import "test_harness.h"

/* --- Arrays --- */

static void test_array_copy_and_equality(void) {
    NSArray *a = @[ @"a", @"b" ];
    ASSERT_TRUE([a copy] == a);
    ASSERT_TRUE(![[a copy] isKindOfClass:[NSMutableArray class]]);
    NSMutableArray *m = [a mutableCopy];
    ASSERT_TRUE([m isKindOfClass:[NSMutableArray class]]);
    ASSERT_TRUE(m != (id)a);
    [m addObject:@"c"];
    ASSERT_EQ(a.count, 2);
    ASSERT_EQ(m.count, 3);
    [m removeLastObject];

    ASSERT_TRUE([a isEqual:m]);
    ASSERT_TRUE([m isEqual:a]);
    ASSERT_TRUE([a isEqualToArray:m]);
    ASSERT_EQ([a hash], [m hash]);

    NSArray *snapshot = [m copy];
    ASSERT_TRUE(snapshot != (id)m);
    ASSERT_TRUE(![snapshot isKindOfClass:[NSMutableArray class]]);
    [m addObject:@"d"];
    ASSERT_EQ(snapshot.count, 2);
    ASSERT_TRUE([snapshot isEqual:a]);
    ASSERT_TRUE(![snapshot isEqual:m]);
    ASSERT_TRUE([snapshot copy] == snapshot);

    ASSERT_TRUE(![a isEqual:@[ @"b", @"a" ]]);
    ASSERT_TRUE(![a isEqual:@[ @"a" ]]);
    ASSERT_TRUE(![a isEqual:@[ @"a", @"c" ]]);
    ASSERT_TRUE([@[ @[ @1 ], @"x" ] isEqual:@[ @[ @1 ], @"x" ]]);
    ASSERT_TRUE(![a isEqual:@"ab"]);
    ASSERT_TRUE(![a isEqual:nil]);
    ASSERT_TRUE([@[] isEqual:[NSMutableArray array]]);
}

/* --- Dictionaries --- */

static void test_dictionary_copy_and_equality(void) {
    NSDictionary *d = @{ @"k" : @"v", @"j" : @"w" };
    ASSERT_TRUE(![d isKindOfClass:[NSMutableDictionary class]]); /* a literal is immutable */
    ASSERT_TRUE([d copy] == d);
    ASSERT_TRUE([[NSDictionary dictionaryWithDictionary:d] isKindOfClass:[NSDictionary class]]);
    ASSERT_TRUE(![[NSDictionary dictionaryWithDictionary:d] isKindOfClass:[NSMutableDictionary class]]);
    ASSERT_TRUE([[NSMutableDictionary dictionaryWithDictionary:d] isKindOfClass:[NSMutableDictionary class]]);
    NSMutableDictionary *m = [d mutableCopy];
    ASSERT_TRUE([m isKindOfClass:[NSMutableDictionary class]]);
    ASSERT_TRUE(m != (id)d);
    m[@"extra"] = @"x";
    ASSERT_EQ(d.count, 2);
    ASSERT_EQ(m.count, 3);
    [m removeObjectForKey:@"extra"];

    ASSERT_TRUE([d isEqual:m]);
    ASSERT_TRUE([m isEqual:d]);
    ASSERT_TRUE([d isEqualToDictionary:m]);
    ASSERT_EQ([d hash], [m hash]);

    NSDictionary *snapshot = [m copy];
    ASSERT_TRUE(snapshot != (id)m);
    ASSERT_TRUE(![snapshot isKindOfClass:[NSMutableDictionary class]]);
    m[@"k"] = @"changed";
    ASSERT_STR_EQ([snapshot[@"k"] UTF8String], "v");
    ASSERT_TRUE(![snapshot isEqual:m]);
    ASSERT_TRUE([snapshot isEqual:d]);

    ASSERT_TRUE(![d isEqual:@{ @"k" : @"v" }]);
    ASSERT_TRUE(![d isEqual:@{ @"k" : @"v", @"j" : @"other" }]);
    ASSERT_TRUE(![d isEqual:@{ @"k" : @"v", @"i" : @"w" }]);
    ASSERT_TRUE(![d isEqual:@[ @"k", @"j" ]]);
    ASSERT_TRUE([@{} isEqual:[NSMutableDictionary dictionary]]);
}

/* --- Sets --- */

static void test_set_copy_and_equality(void) {
    NSSet *s = [NSSet setWithArray:@[ @"a", @"b", @"a" ]];
    ASSERT_EQ(s.count, 2);
    ASSERT_TRUE([s copy] == s);
    ASSERT_TRUE(![[s copy] isKindOfClass:[NSMutableSet class]]);
    NSMutableSet *m = [s mutableCopy];
    ASSERT_TRUE([m isKindOfClass:[NSMutableSet class]]);
    ASSERT_TRUE(m != (id)s);
    [m addObject:@"c"];
    ASSERT_EQ(s.count, 2);
    ASSERT_EQ(m.count, 3);
    [m removeObject:@"c"];

    ASSERT_TRUE([s isEqual:m]);
    ASSERT_TRUE([m isEqual:s]);
    ASSERT_TRUE([s isEqualToSet:m]);
    ASSERT_EQ([s hash], [m hash]);

    NSSet *snapshot = [m copy];
    ASSERT_TRUE(snapshot != (id)m);
    ASSERT_TRUE(![snapshot isKindOfClass:[NSMutableSet class]]);
    [m addObject:@"d"];
    ASSERT_EQ(snapshot.count, 2);
    ASSERT_TRUE(![snapshot containsObject:@"d"]);
    ASSERT_TRUE([snapshot isEqual:s]);
    ASSERT_TRUE(![snapshot isEqual:m]);

    ASSERT_TRUE([s isEqual:[NSSet setWithArray:@[ @"b", @"a" ]]]); /* no order */
    ASSERT_TRUE(![s isEqual:[NSSet setWithArray:@[ @"a", @"c" ]]]);
    ASSERT_TRUE(![s isEqual:@[ @"a", @"b" ]]);
}

static void test_ordered_set_copy_and_equality(void) {
    NSOrderedSet *s = [NSOrderedSet orderedSetWithArray:@[ @"a", @"b", @"a" ]];
    ASSERT_EQ(s.count, 2);
    ASSERT_TRUE([s copy] == s);
    NSOrderedSet *same = [NSOrderedSet orderedSetWithArray:@[ @"a", @"b" ]];
    ASSERT_TRUE([s isEqual:same]);
    ASSERT_TRUE([s isEqualToOrderedSet:same]);
    ASSERT_EQ([s hash], [same hash]);
    ASSERT_TRUE(![s isEqual:[NSOrderedSet orderedSetWithArray:@[ @"b", @"a" ]]]); /* the order counts */
    ASSERT_TRUE(![s isEqual:[NSSet setWithArray:@[ @"a", @"b" ]]]);
}

/* --- Index sets --- */

static void test_index_set_equality_and_hash(void) {
    NSMutableIndexSet *m = [NSMutableIndexSet indexSet];
    [m addIndex:3];
    [m addIndexesInRange:NSMakeRange(10, 3)];
    NSIndexSet *frozen = [m copy];
    ASSERT_TRUE(frozen != (id)m);
    ASSERT_TRUE(![frozen isKindOfClass:[NSMutableIndexSet class]]);
    ASSERT_TRUE([frozen copy] == frozen);
    NSMutableIndexSet *again = [frozen mutableCopy];
    ASSERT_TRUE([again isKindOfClass:[NSMutableIndexSet class]]);
    ASSERT_TRUE([m isEqual:frozen]);
    ASSERT_TRUE([frozen isEqual:again]);
    ASSERT_EQ([m hash], [frozen hash]);
    ASSERT_EQ([frozen hash], [again hash]);
    [again addIndex:4];
    ASSERT_TRUE(![frozen isEqual:again]);
    ASSERT_TRUE(![frozen isEqual:@[ @3 ]]);
    ASSERT_TRUE([[NSIndexSet indexSet] isEqual:[NSMutableIndexSet indexSet]]);
}

/* --- Data, URLs, numbers --- */

static void test_data_url_and_number_equality(void) {
    NSData *d = [NSData dataWithBytes:"abc\0d" length:5];
    NSData *same = [NSData dataWithBytes:"abc\0d" length:5];
    ASSERT_TRUE([d copy] == d);
    ASSERT_TRUE(d != same);
    ASSERT_TRUE([d isEqual:same]);
    ASSERT_TRUE([d isEqualToData:same]);
    ASSERT_EQ([d hash], [same hash]);
    ASSERT_TRUE(![d isEqual:[NSData dataWithBytes:"abc\0e" length:5]]);
    ASSERT_TRUE(![d isEqual:[NSData dataWithBytes:"abc\0" length:4]]);
    ASSERT_TRUE(![d isEqual:@"abc"]);
    ASSERT_TRUE([[NSData data] isEqual:[NSData dataWithBytes:NULL length:0]]);

    NSURL *u = [NSURL URLWithString:@"http://example.com/a/b?c=d#e"];
    NSURL *same_url = [NSURL URLWithString:@"http://example.com/a/b?c=d#e"];
    ASSERT_TRUE(u != same_url);
    ASSERT_TRUE([u copy] == u);
    ASSERT_TRUE([u isEqual:same_url]);
    ASSERT_EQ([u hash], [same_url hash]);
    ASSERT_TRUE(![u isEqual:[NSURL URLWithString:@"http://example.com/a/c"]]);
    ASSERT_TRUE(![u isEqual:@"http://example.com/a/b?c=d#e"]);

    ASSERT_TRUE([@3 isEqual:@3]);
    ASSERT_EQ([@3 hash], [@3 hash]);
    ASSERT_TRUE(![@3 isEqual:@4]);
    NSNumber *three = @3;
    ASSERT_TRUE([three copy] == three);
    ASSERT_TRUE([@2.5 isEqual:@2.5]);
    ASSERT_EQ([@2.5 hash], [@2.5 hash]);
}

/* --- Strings --- */

static void test_string_copy_and_equality_across_kinds(void) {
    NSString *constant = @"a constant string longer than a tiny one";
    NSString *tiny = @"tiny";
    NSString *heap = [NSString stringWithFormat:@"%@", constant];
    NSMutableString *mutable_ = [NSMutableString stringWithString:constant];
    ASSERT_TRUE(constant != heap);
    ASSERT_TRUE([constant isEqual:heap]);
    ASSERT_TRUE([heap isEqual:constant]);
    ASSERT_TRUE([constant isEqual:mutable_]);
    ASSERT_TRUE([mutable_ isEqual:constant]);
    ASSERT_EQ([constant hash], [heap hash]);
    ASSERT_EQ([constant hash], [mutable_ hash]);
    NSString *tiny_heap = [NSString stringWithFormat:@"%@", tiny];
    ASSERT_TRUE([tiny isEqual:tiny_heap]);
    ASSERT_EQ([tiny hash], [tiny_heap hash]);
    ASSERT_EQ([tiny hash], [[NSMutableString stringWithString:tiny] hash]);

    ASSERT_TRUE([constant copy] == constant);
    ASSERT_TRUE([tiny copy] == tiny);
    ASSERT_TRUE([heap copy] == heap);
    NSString *snapshot = [mutable_ copy];
    ASSERT_TRUE(snapshot != (id)mutable_);
    ASSERT_TRUE(![snapshot isKindOfClass:[NSMutableString class]]);
    [mutable_ appendString:@"!"];
    ASSERT_TRUE([snapshot isEqualToString:constant]);
    ASSERT_TRUE(![snapshot isEqual:mutable_]);
    NSMutableString *copy = [constant mutableCopy];
    ASSERT_TRUE([copy isKindOfClass:[NSMutableString class]]);
    [copy appendString:@"?"];
    ASSERT_EQ(copy.length, constant.length + 1);
    ASSERT_TRUE([[tiny mutableCopy] isKindOfClass:[NSMutableString class]]);
    ASSERT_TRUE(![constant isEqual:@42]);
    ASSERT_TRUE(![constant isEqual:nil]);
}

static void test_attributed_string_copy_and_equality(void) {
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:@"abc"];
    ASSERT_TRUE([a copy] == a);
    NSMutableAttributedString *m = [a mutableCopy];
    ASSERT_TRUE([m isKindOfClass:[NSMutableAttributedString class]]);
    ASSERT_TRUE([a isEqual:m]);
    ASSERT_TRUE([m isEqual:a]);
    ASSERT_EQ([a hash], [m hash]);
    NSAttributedString *snapshot = [m copy];
    ASSERT_TRUE(snapshot != (id)m);
    ASSERT_TRUE(![snapshot isKindOfClass:[NSMutableAttributedString class]]);
    [m appendAttributedString:[[NSAttributedString alloc] initWithString:@"d"]];
    ASSERT_EQ(snapshot.length, 3);
    ASSERT_TRUE([snapshot isEqual:a]);
    ASSERT_TRUE(![snapshot isEqual:m]);
}

/* --- Constant strings with characters beyond ASCII --- */

typedef struct {
    NSString *string;
    NSUInteger length;      /* in UTF-16 units */
    unichar units[4];
    const char *utf8;
} Literal;

static void test_non_ascii_constant_strings(void) {
    /* the literals are in a table, as the key equivalents of the menus are */
    static NSString *const private_use = @"\uF728";
    const Literal literals[] = {
        { @"\uF728", 1, { 0xF728 }, "\xEF\x9C\xA8" },
        { private_use, 1, { 0xF728 }, "\xEF\x9C\xA8" },
        { @"\u00E9", 1, { 0x00E9 }, "\xC3\xA9" },
        { @"é", 1, { 0x00E9 }, "\xC3\xA9" },
        { @"日本", 2, { 0x65E5, 0x672C }, "\xE6\x97\xA5\xE6\x9C\xAC" },
        { @"\U0001F600", 2, { 0xD83D, 0xDE00 }, "\xF0\x9F\x98\x80" },
        { @"a\u00E9\U0001F600z", 5, { 'a', 0x00E9, 0xD83D, 0xDE00 }, "a\xC3\xA9\xF0\x9F\x98\x80z" },
        { @"\u20AC", 1, { 0x20AC }, "\xE2\x82\xAC" },
        { @"\uFFFD", 1, { 0xFFFD }, "\xEF\xBF\xBD" },
        { @"\u00A0", 1, { 0x00A0 }, "\xC2\xA0" },
        { @"\u07FF", 1, { 0x07FF }, "\xDF\xBF" },
        { @"\u0800", 1, { 0x0800 }, "\xE0\xA0\x80" },
        { @"\uE000", 1, { 0xE000 }, "\xEE\x80\x80" },
        { @"\uF8FF", 1, { 0xF8FF }, "\xEF\xA3\xBF" },
    };
    for (size_t i = 0; i < sizeof(literals) / sizeof(literals[0]); i++) {
        const Literal *l = &literals[i];
        NSString *s = l->string;
        ASSERT_EQ(s.length, l->length);
        ASSERT_STR_EQ(s.UTF8String, l->utf8);
        for (NSUInteger u = 0; u < l->length && u < 4; u++) {
            ASSERT_EQ([s characterAtIndex:u], l->units[u]);
        }
        unichar buffer[8] = { 0 };
        [s getCharacters:buffer range:NSMakeRange(0, l->length)];
        for (NSUInteger u = 0; u < l->length && u < 4; u++) ASSERT_EQ(buffer[u], l->units[u]);

        /* the same text made at run time (a heap string, as the event's characters are) */
        unichar units[8];
        for (NSUInteger u = 0; u < l->length; u++) units[u] = [s characterAtIndex:u];
        NSString *made = [NSString stringWithCharacters:units length:l->length];
        ASSERT_EQ(made.length, l->length);
        ASSERT_STR_EQ(made.UTF8String, l->utf8);
        ASSERT_TRUE([s isEqualToString:made]);
        ASSERT_TRUE([made isEqualToString:s]);
        ASSERT_TRUE([s isEqual:made]);
        ASSERT_TRUE([made isEqual:s]);
        ASSERT_EQ([s hash], [made hash]);
        NSString *from_utf8 = [NSString stringWithUTF8String:l->utf8];
        ASSERT_TRUE([s isEqualToString:from_utf8]);
        ASSERT_EQ([s hash], [from_utf8 hash]);
        ASSERT_TRUE([s compare:made] == NSOrderedSame);

        /* as a key, found by the string made at run time */
        NSDictionary *dict = @{ s : @"found" };
        ASSERT_TRUE(dict[made] != nil);
        NSMutableDictionary *mdict = [NSMutableDictionary dictionary];
        mdict[made] = @"found";
        ASSERT_TRUE(mdict[s] != nil);

        /* operations on it */
        ASSERT_TRUE([s copy] == s);
        NSString *joined = [@">" stringByAppendingString:s];
        ASSERT_EQ(joined.length, l->length + 1);
        ASSERT_TRUE([joined hasSuffix:s]);
        ASSERT_TRUE([s hasPrefix:made]);
        NSRange found = [joined rangeOfString:s];
        ASSERT_EQ(found.location, 1);
        ASSERT_EQ(found.length, l->length);
        NSString *formatted = [NSString stringWithFormat:@"<%@>", s];
        ASSERT_EQ(formatted.length, l->length + 2);
        ASSERT_TRUE([[formatted substringWithRange:NSMakeRange(1, l->length)] isEqualToString:s]);
        NSMutableString *m = [NSMutableString stringWithString:s];
        ASSERT_EQ(m.length, l->length);
        ASSERT_TRUE([m isEqualToString:s]);
        ASSERT_EQ([m hash], [s hash]);
    }
    ASSERT_TRUE(![@"\uF728" isEqualToString:@"\uF729"]);
    ASSERT_TRUE(![@"\uF728" isEqualToString:@"\u00E9"]);
    ASSERT_TRUE([@"\uF728" isEqual:@"\uF728"]);
}

/* The copy of a number formatter and of a scanner is another object with the same settings, which changes on its own */
static void test_formatter_and_scanner_copy(void) {
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    formatter.maximumFractionDigits = 4;
    formatter.minimum = @2;
    NSNumberFormatter *copy = [formatter copy];
    ASSERT_TRUE(copy != formatter);
    ASSERT_STR_EQ([copy stringFromNumber:@1.23456].UTF8String, "1.2346");
    ASSERT_TRUE([copy.minimum isEqual:@2]);
    copy.maximumFractionDigits = 1;
    ASSERT_EQ(formatter.maximumFractionDigits, 4);
    ASSERT_STR_EQ([copy stringFromNumber:@1.23456].UTF8String, "1.2");

    NSScanner *scanner = [NSScanner scannerWithString:@"\u00E912 34"];
    scanner.scanLocation = 1;
    int value = 0;
    ASSERT_TRUE([scanner scanInt:&value]);
    ASSERT_EQ(value, 12);
    NSScanner *other = [scanner copy];
    ASSERT_TRUE(other != scanner);
    ASSERT_EQ(other.scanLocation, 3);
    ASSERT_TRUE([other scanInt:&value]);
    ASSERT_EQ(value, 34);
    ASSERT_TRUE(other.isAtEnd);
    ASSERT_EQ(scanner.scanLocation, 3);
}

void run_foundation_copy_tests(void) {
    RUN_TEST(test_formatter_and_scanner_copy);
    RUN_TEST(test_array_copy_and_equality);
    RUN_TEST(test_dictionary_copy_and_equality);
    RUN_TEST(test_set_copy_and_equality);
    RUN_TEST(test_ordered_set_copy_and_equality);
    RUN_TEST(test_index_set_equality_and_hash);
    RUN_TEST(test_data_url_and_number_equality);
    RUN_TEST(test_string_copy_and_equality_across_kinds);
    RUN_TEST(test_attributed_string_copy_and_equality);
    RUN_TEST(test_non_ascii_constant_strings);
}
