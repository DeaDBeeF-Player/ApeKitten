/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite attrstring (N192a): NSAttributedString and NSMutableAttributedString as in Apple's Foundation, cross-platform
 * Foundation code without a window: effective and longest effective ranges, the enumerations (order, options, the
 * pieces cut to the range), equality, copies, every edit (the attributes the new text gets), run merging, the live
 * mutableString, the extra attribute keys, NSParagraphStyle, strings of 10000 runs, and reading an immutable string
 * from several threads. Indexes are UTF-16 units. The expected values were printed by a probe against Apple's
 * Foundation (the places where this implementation differs on purpose, no raise for an index out of range, say so).
 */

#import <Foundation/Foundation.h>
#import <pthread.h>
#import <string.h>
#import <time.h>
#import "test_harness.h"

/* The blocks of the enumerations often ignore some arguments, and nil is passed on purpose where AppKit accepts it */
#pragma clang diagnostic ignored "-Wunused-parameter"
#pragma clang diagnostic ignored "-Wnonnull"

/* The attributes of the tests have the keys a, b, c, i, q, z and values which are strings */
static NSString *runs(NSAttributedString *a) {
    NSMutableString *out = [NSMutableString string];
    NSUInteger at = 0;
    while (at < a.length) {
        NSRange r = NSMakeRange(0, 0);
        NSDictionary *d = [a attributesAtIndex:at effectiveRange:&r];
        if (r.location != at || !r.length) {
            [out appendString:@"!bad"];
            break;
        }
        [out appendFormat:@"%@%d,%d:", at ? @"|" : @"", (int)r.location, (int)r.length];
        for (NSString *k in @[ @"a", @"b", @"c", @"i", @"j", @"q", @"z" ]) {
            id v = [d objectForKey:k];
            if (v) [out appendFormat:@"%@%@", k, v];
        }
        at = r.location + r.length;
    }
    return out;
}

#define ASSERT_RUNS(a, expected) ASSERT_STR_EQ([runs(a) UTF8String], expected)

/* "abcdef", a=1 everywhere, b=2 on "cd" */
static NSMutableAttributedString *base(void) {
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithString:@"abcdef" attributes:@{ @"a": @"1" }];
    [m addAttribute:@"b" value:@"2" range:NSMakeRange(2, 2)];
    return m;
}

static NSAttributedString *attr(NSString *s, NSDictionary *d) {
    return [[NSAttributedString alloc] initWithString:s attributes:d];
}

/* --- construction, the initial state --- */

static void test_attrstring_init(void) {
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:@"abc"];
    ASSERT_EQ(a.length, 3);
    ASSERT_TRUE([a.string isEqualToString:@"abc"]);
    NSRange r;
    NSDictionary *d = [a attributesAtIndex:1 effectiveRange:&r];
    ASSERT_EQ(d.count, 0);
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 3);
    a = attr(@"abc", @{ @"a": @"1" });
    ASSERT_RUNS(a, "0,3:a1");
    ASSERT_EQ(a.attributes.count, 1);
    ASSERT_STR_EQ([a.attributes[@"a"] UTF8String], "1");
    /* nil string: empty */
    a = [[NSAttributedString alloc] initWithString:nil attributes:nil];
    ASSERT_EQ(a.length, 0);
    /* initWithAttributedString: keeps the runs, and is a copy of the text */
    NSMutableAttributedString *m = base();
    NSAttributedString *c = [[NSAttributedString alloc] initWithAttributedString:m];
    ASSERT_RUNS(c, "0,2:a1|2,2:a1b2|4,2:a1");
    [m addAttribute:@"q" value:@"9" range:NSMakeRange(0, 6)];
    ASSERT_RUNS(c, "0,2:a1|2,2:a1b2|4,2:a1");
    NSMutableAttributedString *mc = [[NSMutableAttributedString alloc] initWithAttributedString:c];
    [mc appendAttributedString:attr(@"g", nil)];
    ASSERT_EQ(mc.length, 7);
    ASSERT_EQ(c.length, 6);
    /* the initial text is copied: changing the source string later does not show */
    NSMutableString *src = [NSMutableString stringWithString:@"xyz"];
    a = attr(src, nil);
    [src appendString:@"!"];
    ASSERT_EQ(a.length, 3);
}

static void test_attrstring_empty_string(void) {
    NSAttributedString *e = [[NSAttributedString alloc] initWithString:@""];
    NSRange r = NSMakeRange(7, 7);
    NSDictionary *d = [e attributesAtIndex:0 effectiveRange:&r];
    ASSERT_EQ(d.count, 0);
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 0);
    /* enumeration of nothing calls nothing */
    __block int calls = 0;
    [e enumerateAttributesInRange:NSMakeRange(0, 0) options:0 usingBlock:^(NSDictionary *a, NSRange rr, BOOL *stop) { calls++; }];
    [e enumerateAttribute:@"a" inRange:NSMakeRange(0, 0) options:0 usingBlock:^(id v, NSRange rr, BOOL *stop) { calls++; }];
    ASSERT_EQ(calls, 0);
    ASSERT_EQ([e attributedSubstringFromRange:NSMakeRange(0, 0)].length, 0);
    ASSERT_TRUE([e isEqual:[[NSAttributedString alloc] initWithString:@"" attributes:@{ @"a": @"1" }]]);
    /* the attributes of the first character is the one given when there is none (not Apple's property) */
    ASSERT_STR_EQ([[[NSAttributedString alloc] initWithString:@"" attributes:@{ @"a": @"1" }].attributes[@"a"] UTF8String], "1");
    /* an empty mutable string takes text with no attributes */
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithString:@"" attributes:@{ @"a": @"1" }];
    [m replaceCharactersInRange:NSMakeRange(0, 0) withString:@"xy"];
    ASSERT_RUNS(m, "0,2:");
    [m deleteCharactersInRange:NSMakeRange(0, 2)];
    ASSERT_EQ(m.length, 0);
    ASSERT_STR_EQ([m.string UTF8String], "");
}

/* No raise for what Apple raises for (NSRangeException): an index at or past the end has no attributes and no range */
static void test_attrstring_out_of_range(void) {
    NSMutableAttributedString *m = base();
    NSRange r = NSMakeRange(1, 1);
    NSDictionary *d = [m attributesAtIndex:99 effectiveRange:&r];
    ASSERT_EQ(d.count, 0);
    ASSERT_EQ(r.location, NSNotFound);
    ASSERT_EQ(r.length, 0);
    d = [m attributesAtIndex:6 effectiveRange:NULL]; /* (NULL is fine) */
    ASSERT_EQ(d.count, 0);
    ASSERT_TRUE([m attribute:@"a" atIndex:6 effectiveRange:NULL] == nil);
    /* a range is clamped */
    NSAttributedString *s = [m attributedSubstringFromRange:NSMakeRange(4, 99)];
    ASSERT_RUNS(s, "0,2:a1");
    ASSERT_EQ([m attributedSubstringFromRange:NSMakeRange(99, 3)].length, 0);
    [m addAttribute:@"q" value:@"9" range:NSMakeRange(5, 99)];
    ASSERT_RUNS(m, "0,2:a1|2,2:a1b2|4,1:a1|5,1:a1q9");
    [m addAttribute:@"z" value:@"9" range:NSMakeRange(10, 2)]; /* ignored */
    [m removeAttribute:@"a" range:NSMakeRange(10, 2)];
    [m setAttributes:nil range:NSMakeRange(10, 2)];
    [m replaceCharactersInRange:NSMakeRange(10, 2) withString:@"x"];
    [m deleteCharactersInRange:NSMakeRange(10, 2)];
    [m insertAttributedString:attr(@"x", nil) atIndex:10];
    ASSERT_RUNS(m, "0,2:a1|2,2:a1b2|4,1:a1|5,1:a1q9");
    ASSERT_EQ(m.length, 6);
    /* a range which starts inside and goes past the end is cut */
    [m deleteCharactersInRange:NSMakeRange(4, 99)];
    ASSERT_RUNS(m, "0,2:a1|2,2:a1b2");
    /* the enumerations clamp too */
    __block int calls = 0;
    [m enumerateAttributesInRange:NSMakeRange(1, 99) options:0 usingBlock:^(NSDictionary *a, NSRange rr, BOOL *stop) { calls++; }];
    ASSERT_EQ(calls, 2);
}

/* --- reading --- */

static void test_attrstring_effective_ranges(void) {
    NSMutableAttributedString *m = base();
    NSRange r;
    NSDictionary *d = [m attributesAtIndex:0 effectiveRange:&r];
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 2);
    ASSERT_STR_EQ([d[@"a"] UTF8String], "1");
    d = [m attributesAtIndex:2 effectiveRange:&r]; /* first of a run */
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 2);
    ASSERT_TRUE(d[@"b"] != nil);
    d = [m attributesAtIndex:3 effectiveRange:&r]; /* last of a run */
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 2);
    d = [m attributesAtIndex:4 effectiveRange:&r];
    ASSERT_EQ(r.location, 4);
    ASSERT_TRUE(d[@"b"] == nil);
    d = [m attributesAtIndex:5 effectiveRange:&r]; /* the last character */
    ASSERT_EQ(r.location, 4);
    ASSERT_EQ(r.length, 2);
    /* attribute:atIndex:effectiveRange: gives the range of the run, also for an attribute which is not there */
    ASSERT_TRUE([m attribute:@"zz" atIndex:1 effectiveRange:&r] == nil);
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 2);
    ASSERT_STR_EQ([[m attribute:@"b" atIndex:3 effectiveRange:&r] UTF8String], "2");
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 2);
    ASSERT_STR_EQ([[m attribute:@"a" atIndex:3 effectiveRange:NULL] UTF8String], "1");
}

static void test_attrstring_longest_effective_range(void) {
    NSMutableAttributedString *n = [[NSMutableAttributedString alloc] initWithString:@"abcdef"];
    [n addAttribute:@"c" value:@"1" range:NSMakeRange(0, 2)];
    [n addAttribute:@"c" value:@"2" range:NSMakeRange(2, 2)];
    [n addAttribute:@"c" value:@"1" range:NSMakeRange(4, 2)];
    NSRange r;
    /* an attribute which is absent everywhere: the runs differ in c, the range with no z is all of it */
    ASSERT_TRUE([n attribute:@"z" atIndex:3 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)] == nil);
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 6);
    /* cut to the limit */
    [n attribute:@"z" atIndex:3 longestEffectiveRange:&r inRange:NSMakeRange(1, 3)];
    ASSERT_EQ(r.location, 1);
    ASSERT_EQ(r.length, 3);
    /* c has three ranges */
    ASSERT_STR_EQ([[n attribute:@"c" atIndex:3 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)] UTF8String], "2");
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 2);
    ASSERT_STR_EQ([[n attribute:@"c" atIndex:5 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)] UTF8String], "1");
    ASSERT_EQ(r.location, 4);
    ASSERT_EQ(r.length, 2);
    /* with equal values over separate runs (a differs between them) it is the sum */
    NSMutableAttributedString *e = [[NSMutableAttributedString alloc] initWithString:@"abcdef"];
    [e addAttribute:@"k" value:@"1" range:NSMakeRange(0, 6)];
    [e addAttribute:@"a" value:@"1" range:NSMakeRange(1, 1)];
    [e addAttribute:@"a" value:@"2" range:NSMakeRange(3, 1)];
    ASSERT_RUNS(e, "0,1:|1,1:a1|2,1:|3,1:a2|4,2:");
    ASSERT_STR_EQ([[e attribute:@"k" atIndex:2 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)] UTF8String], "1");
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 6);
    [e attribute:@"k" atIndex:2 longestEffectiveRange:&r inRange:NSMakeRange(2, 3)];
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 3);
    /* all attributes: the run, cut to the limit */
    NSMutableAttributedString *m = base();
    NSDictionary *d = [m attributesAtIndex:4 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)];
    ASSERT_EQ(r.location, 4);
    ASSERT_EQ(r.length, 2);
    ASSERT_TRUE(d[@"a"] != nil);
    d = [m attributesAtIndex:3 longestEffectiveRange:&r inRange:NSMakeRange(3, 3)];
    ASSERT_EQ(r.location, 3);
    ASSERT_EQ(r.length, 1);
    d = [m attributesAtIndex:2 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)];
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 2);
    /* an index outside the limit: nothing */
    d = [m attributesAtIndex:0 longestEffectiveRange:&r inRange:NSMakeRange(1, 3)];
    ASSERT_EQ(d.count, 0);
    ASSERT_EQ(r.location, NSNotFound);
}

static void test_attrstring_run_merging(void) {
    /* neighbours with equal attributes are one run, however they came */
    NSMutableAttributedString *e = [[NSMutableAttributedString alloc] initWithString:@"abcdef"];
    ASSERT_RUNS(e, "0,6:");
    [e addAttribute:@"a" value:@"1" range:NSMakeRange(0, 3)];
    ASSERT_RUNS(e, "0,3:a1|3,3:");
    [e addAttribute:@"a" value:@"1" range:NSMakeRange(3, 3)];
    ASSERT_RUNS(e, "0,6:a1");
    [e addAttribute:@"b" value:@"2" range:NSMakeRange(2, 2)];
    ASSERT_RUNS(e, "0,2:a1|2,2:a1b2|4,2:a1");
    /* the same value again changes nothing */
    [e addAttribute:@"b" value:@"2" range:NSMakeRange(2, 2)];
    ASSERT_RUNS(e, "0,2:a1|2,2:a1b2|4,2:a1");
    /* removing it merges the three */
    [e removeAttribute:@"b" range:NSMakeRange(0, 6)];
    ASSERT_RUNS(e, "0,6:a1");
    /* values are compared with isEqual: (two NSString objects) */
    NSMutableAttributedString *f = [[NSMutableAttributedString alloc] initWithString:@"ab"];
    [f addAttribute:@"a" value:[NSString stringWithFormat:@"%d", 1] range:NSMakeRange(0, 1)];
    [f addAttribute:@"a" value:[NSString stringWithFormat:@"%d", 1] range:NSMakeRange(1, 1)];
    ASSERT_RUNS(f, "0,2:a1");
    /* appending a string with the same attributes extends the run */
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithString:@"ab" attributes:@{ @"a": @"1" }];
    [m appendAttributedString:attr(@"cd", @{ @"a": @"1" })];
    ASSERT_RUNS(m, "0,4:a1");
    [m appendAttributedString:attr(@"ef", @{ @"a": @"2" })];
    ASSERT_RUNS(m, "0,4:a1|4,2:a2");
    /* a value change which makes two neighbours equal merges them */
    [m addAttribute:@"a" value:@"1" range:NSMakeRange(4, 2)];
    ASSERT_RUNS(m, "0,6:a1");
}

static void test_attrstring_substring(void) {
    NSMutableAttributedString *m = base();
    NSAttributedString *s = [m attributedSubstringFromRange:NSMakeRange(1, 3)];
    ASSERT_TRUE([s.string isEqualToString:@"bcd"]);
    ASSERT_RUNS(s, "0,1:a1|1,2:a1b2");
    ASSERT_TRUE(![s isKindOfClass:[NSMutableAttributedString class]]);
    s = [m attributedSubstringFromRange:NSMakeRange(2, 2)];
    ASSERT_RUNS(s, "0,2:a1b2");
    s = [m attributedSubstringFromRange:NSMakeRange(0, 6)];
    ASSERT_TRUE([s isEqualToAttributedString:m]);
    s = [m attributedSubstringFromRange:NSMakeRange(6, 0)];
    ASSERT_EQ(s.length, 0);
    /* the substring is its own: changing the source later does not show */
    s = [m attributedSubstringFromRange:NSMakeRange(1, 3)];
    [m addAttribute:@"q" value:@"9" range:NSMakeRange(0, 6)];
    ASSERT_RUNS(s, "0,1:a1|1,2:a1b2");
    /* units: the emoji is 2, the substring of it whole */
    NSMutableAttributedString *u = [[NSMutableAttributedString alloc] initWithString:@"a\U0001F600b" attributes:@{ @"a": @"1" }];
    [u addAttribute:@"b" value:@"2" range:NSMakeRange(1, 2)];
    s = [u attributedSubstringFromRange:NSMakeRange(1, 2)];
    ASSERT_EQ(s.length, 2);
    ASSERT_TRUE([s.string isEqualToString:@"\U0001F600"]);
    ASSERT_RUNS(s, "0,2:a1b2");
}

/* --- the enumerations --- */

static NSString *enumerate_attributes(NSAttributedString *a, NSRange range, NSAttributedStringEnumerationOptions opts, int stopAfter) {
    NSMutableString *log = [NSMutableString string];
    __block int n = 0;
    [a enumerateAttributesInRange:range options:opts usingBlock:^(NSDictionary *attrs, NSRange r, BOOL *stop) {
        [log appendFormat:@"%d,%d:%@%@;", (int)r.location, (int)r.length, [attrs objectForKey:@"a"] ?: @"-", [attrs objectForKey:@"b"] ?: @"-"];
        if (++n == stopAfter) *stop = YES;
    }];
    return log;
}

static void test_attrstring_enumerate_attributes(void) {
    NSMutableAttributedString *m = base();
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(0, 6), 0, 0) UTF8String], "0,2:1-;2,2:12;4,2:1-;");
    /* the first and last pieces are cut to the range */
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(1, 4), 0, 0) UTF8String], "1,1:1-;2,2:12;4,1:1-;");
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(2, 2), 0, 0) UTF8String], "2,2:12;");
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(3, 1), 0, 0) UTF8String], "3,1:12;");
    /* reversed: the same pieces from the end */
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(1, 4), NSAttributedStringEnumerationReverse, 0) UTF8String],
                  "4,1:1-;2,2:12;1,1:1-;");
    /* LongestEffectiveRangeNotRequired changes nothing for attributes: the runs are already the longest */
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(0, 6), NSAttributedStringEnumerationLongestEffectiveRangeNotRequired, 0) UTF8String],
                  "0,2:1-;2,2:12;4,2:1-;");
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(0, 6),
                   NSAttributedStringEnumerationLongestEffectiveRangeNotRequired | NSAttributedStringEnumerationReverse, 0) UTF8String],
                  "4,2:1-;2,2:12;0,2:1-;");
    /* stop */
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(0, 6), 0, 1) UTF8String], "0,2:1-;");
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(0, 6), NSAttributedStringEnumerationReverse, 2) UTF8String], "4,2:1-;2,2:12;");
    /* an empty range, no block */
    ASSERT_STR_EQ([enumerate_attributes(m, NSMakeRange(3, 0), 0, 0) UTF8String], "");
    [m enumerateAttributesInRange:NSMakeRange(0, 6) options:0 usingBlock:nil];
    /* the pieces cover the range in units: an emoji is one piece of 2 when its attributes are whole */
    NSMutableAttributedString *u = [[NSMutableAttributedString alloc] initWithString:@"a\U0001F600b\U0001F3B5" attributes:@{ @"a": @"1" }];
    [u addAttribute:@"b" value:@"2" range:NSMakeRange(1, 2)];
    ASSERT_STR_EQ([enumerate_attributes(u, NSMakeRange(0, 6), 0, 0) UTF8String], "0,1:1-;1,2:12;3,3:1-;");
}

static NSString *enumerate_attribute(NSAttributedString *a, NSString *name, NSRange range, NSAttributedStringEnumerationOptions opts) {
    NSMutableString *log = [NSMutableString string];
    [a enumerateAttribute:name inRange:range options:opts usingBlock:^(id value, NSRange r, BOOL *stop) {
        [log appendFormat:@"%d,%d:%@;", (int)r.location, (int)r.length, value ?: @"-"];
    }];
    return log;
}

static void test_attrstring_enumerate_attribute(void) {
    NSMutableAttributedString *m = base();
    ASSERT_STR_EQ([enumerate_attribute(m, @"b", NSMakeRange(0, 6), 0) UTF8String], "0,2:-;2,2:2;4,2:-;");
    ASSERT_STR_EQ([enumerate_attribute(m, @"b", NSMakeRange(0, 6), NSAttributedStringEnumerationReverse) UTF8String],
                  "4,2:-;2,2:2;0,2:-;");
    ASSERT_STR_EQ([enumerate_attribute(m, @"b", NSMakeRange(1, 4), 0) UTF8String], "1,1:-;2,2:2;4,1:-;");
    /* the attribute which is on every run: one piece */
    ASSERT_STR_EQ([enumerate_attribute(m, @"a", NSMakeRange(0, 6), 0) UTF8String], "0,6:1;");
    ASSERT_STR_EQ([enumerate_attribute(m, @"a", NSMakeRange(1, 3), 0) UTF8String], "1,3:1;");
    /* the pieces of one value over runs which differ in other attributes: longest, or one per run when it is not required */
    NSMutableAttributedString *n = [[NSMutableAttributedString alloc] initWithString:@"abcdef"];
    [n addAttribute:@"c" value:@"1" range:NSMakeRange(0, 2)];
    [n addAttribute:@"c" value:@"2" range:NSMakeRange(2, 2)];
    [n addAttribute:@"c" value:@"1" range:NSMakeRange(4, 2)];
    ASSERT_STR_EQ([enumerate_attribute(n, @"z", NSMakeRange(0, 6), 0) UTF8String], "0,6:-;");
    ASSERT_STR_EQ([enumerate_attribute(n, @"z", NSMakeRange(0, 6), NSAttributedStringEnumerationReverse) UTF8String], "0,6:-;");
    ASSERT_STR_EQ([enumerate_attribute(n, @"z", NSMakeRange(0, 6), NSAttributedStringEnumerationLongestEffectiveRangeNotRequired) UTF8String],
                  "0,2:-;2,2:-;4,2:-;");
    ASSERT_STR_EQ([enumerate_attribute(n, @"z", NSMakeRange(1, 4),
                   NSAttributedStringEnumerationLongestEffectiveRangeNotRequired | NSAttributedStringEnumerationReverse) UTF8String],
                  "4,1:-;2,2:-;1,1:-;");
    ASSERT_STR_EQ([enumerate_attribute(n, @"c", NSMakeRange(0, 6), 0) UTF8String], "0,2:1;2,2:2;4,2:1;");
    /* stop, empty range, no name */
    __block int calls = 0;
    [n enumerateAttribute:@"c" inRange:NSMakeRange(0, 6) options:0 usingBlock:^(id v, NSRange r, BOOL *stop) { calls++; *stop = YES; }];
    ASSERT_EQ(calls, 1);
    ASSERT_STR_EQ([enumerate_attribute(n, @"c", NSMakeRange(2, 0), 0) UTF8String], "");
}

/* --- equality and copies --- */

static void test_attrstring_equality(void) {
    NSAttributedString *a1 = attr(@"ab", @{ @"a": @"1" });
    NSMutableAttributedString *a2 = [[NSMutableAttributedString alloc] initWithString:@"a" attributes:@{ @"a": @"1" }];
    [a2 appendAttributedString:attr(@"b", @{ @"a": @"1" })];
    /* built from two pieces, the same: one run, equal, same hash, equal also as different classes */
    ASSERT_TRUE([a1 isEqualToAttributedString:a2]);
    ASSERT_TRUE([a2 isEqualToAttributedString:a1]);
    ASSERT_TRUE([a1 isEqual:a2]);
    ASSERT_TRUE([a1 hash] == [a2 hash]);
    ASSERT_TRUE([a1 isEqual:a1]);
    /* another attribute, text, value, length */
    ASSERT_TRUE(![a1 isEqual:attr(@"ab", @{ @"a": @"2" })]);
    ASSERT_TRUE(![a1 isEqual:attr(@"ab", @{ @"b": @"1" })]);
    ASSERT_TRUE(![a1 isEqual:attr(@"ab", nil)]);
    ASSERT_TRUE(![a1 isEqual:attr(@"ac", @{ @"a": @"1" })]);
    ASSERT_TRUE(![a1 isEqual:attr(@"abc", @{ @"a": @"1" })]);
    ASSERT_TRUE(![a1 isEqual:@"ab"]);
    ASSERT_TRUE(![a1 isEqual:nil]);
    ASSERT_TRUE(![a1 isEqualToAttributedString:nil]);
    /* the same text, runs at other places */
    NSMutableAttributedString *x = base(), *y = base();
    ASSERT_TRUE([x isEqual:y]);
    [y addAttribute:@"b" value:@"2" range:NSMakeRange(4, 1)];
    ASSERT_TRUE(![x isEqual:y]);
    [y removeAttribute:@"b" range:NSMakeRange(4, 1)];
    ASSERT_TRUE([x isEqual:y]);
    /* empty strings are equal whatever attributes they were given */
    ASSERT_TRUE([attr(@"", nil) isEqual:attr(@"", @{ @"a": @"1" })]);
}

static void test_attrstring_copy_semantics(void) {
    NSAttributedString *im = attr(@"ab", @{ @"a": @"1" });
    ASSERT_TRUE([im copy] == im); /* immutable: itself */
    NSMutableAttributedString *m = base();
    NSAttributedString *c = [m copy];
    ASSERT_TRUE(![c isKindOfClass:[NSMutableAttributedString class]]);
    ASSERT_TRUE([c isEqual:m]);
    NSMutableAttributedString *mc = [m mutableCopy];
    ASSERT_TRUE([mc isKindOfClass:[NSMutableAttributedString class]]);
    ASSERT_TRUE(mc != m);
    ASSERT_TRUE([mc isEqual:m]);
    /* the copies are independent: the text, the runs, the live string */
    [m appendAttributedString:attr(@"ghi", @{ @"q": @"9" })];
    [m addAttribute:@"z" value:@"1" range:NSMakeRange(0, 2)];
    ASSERT_RUNS(c, "0,2:a1|2,2:a1b2|4,2:a1");
    ASSERT_RUNS(mc, "0,2:a1|2,2:a1b2|4,2:a1");
    ASSERT_EQ(mc.length, 6);
    [mc deleteCharactersInRange:NSMakeRange(0, 4)];
    [mc.mutableString appendString:@"!"];
    ASSERT_EQ(m.length, 9);
    ASSERT_EQ(c.length, 6);
    ASSERT_RUNS(mc, "0,3:a1");
    NSMutableAttributedString *im2 = [im mutableCopy];
    [im2 addAttribute:@"b" value:@"2" range:NSMakeRange(0, 1)];
    ASSERT_RUNS(im, "0,2:a1");
    /* a snapshot of the text: its string does not change with the mutable one */
    NSString *before = m.string;
    [m appendAttributedString:attr(@"x", nil)];
    ASSERT_EQ(before.length, 9);
    ASSERT_EQ(m.string.length, 10);
}

/* --- edits --- */

static void test_attrstring_replace_characters_inheritance(void) {
    /* the new text gets the attributes of the first replaced character */
    NSMutableAttributedString *x = base();
    [x replaceCharactersInRange:NSMakeRange(2, 2) withString:@"XYZ"];
    ASSERT_TRUE([x.string isEqualToString:@"abXYZef"]);
    ASSERT_RUNS(x, "0,2:a1|2,3:a1b2|5,2:a1");
    x = base();
    [x replaceCharactersInRange:NSMakeRange(1, 2) withString:@"XYZ"];
    ASSERT_TRUE([x.string isEqualToString:@"aXYZdef"]);
    ASSERT_RUNS(x, "0,4:a1|4,1:a1b2|5,2:a1");
    /* an insertion takes those of the character before it; at 0 those of the first */
    x = base();
    [x replaceCharactersInRange:NSMakeRange(2, 0) withString:@"XY"];
    ASSERT_TRUE([x.string isEqualToString:@"abXYcdef"]);
    ASSERT_RUNS(x, "0,4:a1|4,2:a1b2|6,2:a1");
    x = base();
    [x replaceCharactersInRange:NSMakeRange(0, 0) withString:@"XY"];
    ASSERT_RUNS(x, "0,4:a1|4,2:a1b2|6,2:a1");
    /* at the end those of the last */
    x = base();
    [x replaceCharactersInRange:NSMakeRange(6, 0) withString:@"XY"];
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2|4,4:a1");
    x = base();
    [x replaceCharactersInRange:NSMakeRange(4, 0) withString:@"XY"]; /* behind the b run */
    ASSERT_RUNS(x, "0,2:a1|2,4:a1b2|6,2:a1");
    /* everything replaced */
    x = base();
    [x replaceCharactersInRange:NSMakeRange(0, 6) withString:@"Q"];
    ASSERT_RUNS(x, "0,1:a1");
    /* nothing replaced by nothing, the empty string for a range: a deletion */
    x = base();
    [x replaceCharactersInRange:NSMakeRange(2, 0) withString:@""];
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2|4,2:a1");
    [x replaceCharactersInRange:NSMakeRange(2, 2) withString:@""];
    ASSERT_RUNS(x, "0,4:a1");
    ASSERT_TRUE([x.string isEqualToString:@"abef"]);
    /* a nil string deletes too */
    [x replaceCharactersInRange:NSMakeRange(0, 1) withString:nil];
    ASSERT_TRUE([x.string isEqualToString:@"bef"]);
}

static void test_attrstring_attributed_edits(void) {
    NSMutableAttributedString *x = base();
    [x insertAttributedString:attr(@"!!", @{ @"i": @"1" }) atIndex:3];
    ASSERT_TRUE([x.string isEqualToString:@"abc!!def"]);
    ASSERT_RUNS(x, "0,2:a1|2,1:a1b2|3,2:i1|5,1:a1b2|6,2:a1");
    x = base();
    [x replaceCharactersInRange:NSMakeRange(1, 2) withAttributedString:attr(@"!!!", @{ @"i": @"1" })];
    ASSERT_RUNS(x, "0,1:a1|1,3:i1|4,1:a1b2|5,2:a1");
    x = base();
    [x deleteCharactersInRange:NSMakeRange(1, 3)];
    ASSERT_TRUE([x.string isEqualToString:@"aef"]);
    ASSERT_RUNS(x, "0,3:a1");
    /* deleting a whole middle run lets the neighbours merge */
    x = base();
    [x deleteCharactersInRange:NSMakeRange(2, 2)];
    ASSERT_RUNS(x, "0,4:a1");
    /* an inserted string with the attributes of its neighbours joins them */
    x = base();
    [x insertAttributedString:attr(@"__", @{ @"a": @"1" }) atIndex:1];
    ASSERT_RUNS(x, "0,4:a1|4,2:a1b2|6,2:a1");
    x = base();
    [x insertAttributedString:attr(@"__", @{ @"a": @"1", @"b": @"2" }) atIndex:2]; /* at the start of the b run */
    ASSERT_RUNS(x, "0,2:a1|2,4:a1b2|6,2:a1");
    /* a source with several runs keeps them, at the place */
    NSMutableAttributedString *src = [[NSMutableAttributedString alloc] initWithString:@"1234" attributes:@{ @"q": @"1" }];
    [src addAttribute:@"z" value:@"2" range:NSMakeRange(1, 2)];
    x = base();
    [x replaceCharactersInRange:NSMakeRange(2, 2) withAttributedString:src];
    ASSERT_TRUE([x.string isEqualToString:@"ab1234ef"]);
    ASSERT_RUNS(x, "0,2:a1|2,1:q1|3,2:q1z2|5,1:q1|6,2:a1");
    /* nil: a deletion; a source which is the receiver */
    x = base();
    [x replaceCharactersInRange:NSMakeRange(0, 2) withAttributedString:nil];
    ASSERT_RUNS(x, "0,2:a1b2|2,2:a1");
    x = base();
    [x appendAttributedString:x];
    ASSERT_TRUE([x.string isEqualToString:@"abcdefabcdef"]);
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2|4,4:a1|8,2:a1b2|10,2:a1");
    [x insertAttributedString:x atIndex:0];
    ASSERT_EQ(x.length, 24);
    [x replaceCharactersInRange:NSMakeRange(0, 24) withAttributedString:x];
    ASSERT_EQ(x.length, 24);
    /* append nil, append empty */
    x = base();
    [x appendAttributedString:nil];
    [x appendAttributedString:attr(@"", @{ @"q": @"9" })];
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2|4,2:a1");
}

static void test_attrstring_set_attributed_string(void) {
    NSMutableAttributedString *x = base();
    NSMutableAttributedString *src = [[NSMutableAttributedString alloc] initWithString:@"xyz" attributes:@{ @"q": @"1" }];
    [x setAttributedString:src];
    ASSERT_TRUE([x.string isEqualToString:@"xyz"]);
    ASSERT_RUNS(x, "0,3:q1");
    [src appendAttributedString:attr(@"!", nil)];
    ASSERT_EQ(x.length, 3);
    [x setAttributedString:x]; /* itself: nothing */
    ASSERT_RUNS(x, "0,3:q1");
    [x setAttributedString:nil];
    ASSERT_EQ(x.length, 0);
    [x setAttributedString:src];
    ASSERT_RUNS(x, "0,3:q1|3,1:");
}

static void test_attrstring_set_and_remove_attributes(void) {
    NSMutableAttributedString *x = base();
    [x setAttributes:@{ @"q": @"9" } range:NSMakeRange(1, 2)];
    ASSERT_RUNS(x, "0,1:a1|1,2:q9|3,1:a1b2|4,2:a1");
    x = base();
    [x setAttributes:nil range:NSMakeRange(1, 2)];
    ASSERT_RUNS(x, "0,1:a1|1,2:|3,1:a1b2|4,2:a1");
    /* all of it, then equal neighbours are one run */
    [x setAttributes:@{ @"a": @"1" } range:NSMakeRange(0, 6)];
    ASSERT_RUNS(x, "0,6:a1");
    x = base();
    [x removeAttribute:@"a" range:NSMakeRange(0, 3)];
    ASSERT_RUNS(x, "0,2:|2,1:b2|3,1:a1b2|4,2:a1");
    [x removeAttribute:@"nothing" range:NSMakeRange(0, 6)];
    ASSERT_RUNS(x, "0,2:|2,1:b2|3,1:a1b2|4,2:a1");
    [x removeAttribute:nil range:NSMakeRange(0, 6)];
    [x removeAttribute:@"b" range:NSMakeRange(0, 6)];
    ASSERT_RUNS(x, "0,3:|3,3:a1");
    /* addAttributes: several at once, and over a part of a run: the run is cut */
    x = [[NSMutableAttributedString alloc] initWithString:@"abcdef" attributes:@{ @"a": @"1" }];
    [x addAttributes:@{ @"b": @"2", @"c": @"3" } range:NSMakeRange(2, 3)];
    ASSERT_RUNS(x, "0,2:a1|2,3:a1b2c3|5,1:a1");
    [x addAttributes:@{ @"a": @"9" } range:NSMakeRange(4, 2)];
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2c3|4,1:a9b2c3|5,1:a9");
    [x addAttributes:@{} range:NSMakeRange(0, 6)];
    [x addAttributes:nil range:NSMakeRange(0, 6)];
    [x addAttribute:@"a" value:nil range:NSMakeRange(0, 6)];
    [x addAttribute:nil value:@"1" range:NSMakeRange(0, 6)];
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2c3|4,1:a9b2c3|5,1:a9");
    /* a range of no length */
    [x addAttribute:@"z" value:@"1" range:NSMakeRange(3, 0)];
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2c3|4,1:a9b2c3|5,1:a9");
    /* edits at the boundary of runs */
    x = base();
    [x addAttribute:@"q" value:@"1" range:NSMakeRange(0, 2)]; /* exactly the first run */
    [x addAttribute:@"z" value:@"1" range:NSMakeRange(4, 2)]; /* exactly the last */
    [x addAttribute:@"i" value:@"1" range:NSMakeRange(2, 2)]; /* exactly the middle */
    ASSERT_RUNS(x, "0,2:a1q1|2,2:a1b2i1|4,2:a1z1");
    [x addAttribute:@"c" value:@"1" range:NSMakeRange(1, 4)]; /* from inside the first to inside the last */
    ASSERT_RUNS(x, "0,1:a1q1|1,1:a1c1q1|2,2:a1b2c1i1|4,1:a1c1z1|5,1:a1z1");
}

static void test_attrstring_mutable_string(void) {
    NSMutableAttributedString *x = base();
    NSMutableString *ms = x.mutableString;
    ASSERT_TRUE(ms == x.mutableString);
    ASSERT_TRUE([ms isEqualToString:@"abcdef"]);
    [ms appendString:@"ZZ"];
    ASSERT_TRUE([x.string isEqualToString:@"abcdefZZ"]);
    ASSERT_EQ(x.length, 8);
    ASSERT_RUNS(x, "0,2:a1|2,2:a1b2|4,4:a1");
    [ms replaceCharactersInRange:NSMakeRange(0, 1) withString:@"QQ"];
    ASSERT_TRUE([x.string isEqualToString:@"QQbcdefZZ"]);
    ASSERT_RUNS(x, "0,3:a1|3,2:a1b2|5,4:a1");
    [ms insertString:@"--" atIndex:4];
    ASSERT_RUNS(x, "0,3:a1|3,4:a1b2|7,4:a1");
    [ms deleteCharactersInRange:NSMakeRange(3, 4)];
    ASSERT_RUNS(x, "0,7:a1"); /* the run is gone, the neighbours are equal */
    [ms setString:@"new"];
    ASSERT_TRUE([x.string isEqualToString:@"new"]);
    ASSERT_EQ(x.length, 3);
    ASSERT_EQ(ms.length, 3);
    [ms appendFormat:@"%d", 42];
    ASSERT_TRUE([x.string isEqualToString:@"new42"]);
    /* the other way: the attributed edits show in the string */
    [x appendAttributedString:attr(@"!", nil)];
    ASSERT_TRUE([ms isEqualToString:@"new42!"]);
    [x deleteCharactersInRange:NSMakeRange(0, 3)];
    ASSERT_TRUE([ms isEqualToString:@"42!"]);
    /* beginEditing/endEditing are there and change nothing */
    [x beginEditing];
    [x addAttribute:@"a" value:@"1" range:NSMakeRange(0, 3)];
    [x endEditing];
    ASSERT_RUNS(x, "0,3:a1");
    /* the string of a text with an emoji: the units */
    [ms setString:@"a\U0001F600"];
    ASSERT_EQ(x.length, 3);
    [ms appendString:@"b"];
    ASSERT_EQ(x.length, 4);
    ASSERT_RUNS(x, "0,4:a1");
}

static void test_attrstring_split_emoji(void) {
    /* a range which cuts an emoji: the cut half becomes one unit, the runs cover the text anyway */
    NSMutableAttributedString *x = [[NSMutableAttributedString alloc] initWithString:@"a\U0001F600b" attributes:@{ @"a": @"1" }];
    [x deleteCharactersInRange:NSMakeRange(1, 1)];
    ASSERT_EQ(x.length, x.string.length);
    NSUInteger covered = 0, at = 0;
    while (at < x.length) {
        NSRange r;
        [x attributesAtIndex:at effectiveRange:&r];
        ASSERT_EQ(r.location, at);
        ASSERT_TRUE(r.length > 0);
        at += r.length;
        covered += r.length;
    }
    ASSERT_EQ(covered, x.length);
    x = [[NSMutableAttributedString alloc] initWithString:@"a\U0001F600b" attributes:@{ @"a": @"1" }];
    [x replaceCharactersInRange:NSMakeRange(2, 1) withString:@"Z"];
    ASSERT_EQ(x.length, x.string.length);
    at = 0;
    covered = 0;
    while (at < x.length) {
        NSRange r;
        [x attributesAtIndex:at effectiveRange:&r];
        ASSERT_TRUE(r.length > 0);
        at += r.length;
        covered += r.length;
    }
    ASSERT_EQ(covered, x.length);
}

/* --- keys, paragraph style --- */

static void test_attrstring_attribute_keys(void) {
    NSString *keys[] = { NSFontAttributeName, NSForegroundColorAttributeName, NSParagraphStyleAttributeName,
        NSBackgroundColorAttributeName, NSUnderlineStyleAttributeName, NSStrikethroughStyleAttributeName,
        NSLinkAttributeName, NSKernAttributeName, NSBaselineOffsetAttributeName, NSObliquenessAttributeName,
        NSShadowAttributeName };
    const int count = (int)(sizeof(keys) / sizeof(keys[0]));
    for (int i = 0; i < count; i++) {
        ASSERT_TRUE(keys[i].length > 0);
        for (int j = i + 1; j < count; j++) ASSERT_TRUE(![keys[i] isEqualToString:keys[j]]);
    }
    /* Apple's strings, as written in archives */
    ASSERT_STR_EQ([NSUnderlineStyleAttributeName UTF8String], "NSUnderline");
    ASSERT_STR_EQ([NSStrikethroughStyleAttributeName UTF8String], "NSStrikethrough");
    ASSERT_STR_EQ([NSBackgroundColorAttributeName UTF8String], "NSBackgroundColor");
    ASSERT_STR_EQ([NSLinkAttributeName UTF8String], "NSLink");
    ASSERT_STR_EQ([NSKernAttributeName UTF8String], "NSKern");
    ASSERT_STR_EQ([NSBaselineOffsetAttributeName UTF8String], "NSBaselineOffset");
    ASSERT_STR_EQ([NSObliquenessAttributeName UTF8String], "NSObliqueness");
    ASSERT_STR_EQ([NSShadowAttributeName UTF8String], "NSShadow");
    ASSERT_EQ(NSUnderlineStyleNone, 0);
    ASSERT_EQ(NSUnderlineStyleSingle, 1);
    ASSERT_EQ(NSUnderlineStyleThick, 2);
    ASSERT_EQ(NSUnderlineStyleDouble, 9);
    ASSERT_EQ(NSUnderlinePatternDot, 0x100);
    ASSERT_EQ(NSUnderlinePatternDashDotDot, 0x400);
    ASSERT_EQ(NSUnderlineByWord, 0x8000);
    /* values of any kind are kept as they are, also the key of a shadow which has no class here */
    NSURL *url = [NSURL URLWithString:@"https://example.com/"];
    NSMutableAttributedString *x = [[NSMutableAttributedString alloc] initWithString:@"link text"];
    [x addAttribute:NSLinkAttributeName value:url range:NSMakeRange(0, 4)];
    [x addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle | NSUnderlinePatternDot) range:NSMakeRange(0, 4)];
    [x addAttribute:NSKernAttributeName value:@1.5 range:NSMakeRange(2, 5)];
    [x addAttribute:NSBaselineOffsetAttributeName value:@(-2.0) range:NSMakeRange(5, 4)];
    [x addAttribute:NSObliquenessAttributeName value:@0.2 range:NSMakeRange(0, 9)];
    [x addAttribute:NSShadowAttributeName value:@"shadow" range:NSMakeRange(0, 1)];
    [x addAttribute:NSStrikethroughStyleAttributeName value:@(NSUnderlineStyleSingle) range:NSMakeRange(8, 1)];
    NSRange r;
    ASSERT_TRUE([[x attribute:NSLinkAttributeName atIndex:1 effectiveRange:&r] isEqual:url]);
    ASSERT_EQ(r.location, 1); /* (the shadow is on the first character only) */
    ASSERT_EQ(r.length, 1);
    ASSERT_TRUE([[x attribute:NSLinkAttributeName atIndex:1 longestEffectiveRange:&r inRange:NSMakeRange(0, 9)] isEqual:url]);
    ASSERT_EQ(r.length, 4);
    ASSERT_EQ([[x attribute:NSUnderlineStyleAttributeName atIndex:3 effectiveRange:NULL] intValue], 0x101);
    ASSERT_TRUE([[x attribute:NSKernAttributeName atIndex:6 effectiveRange:NULL] doubleValue] == 1.5);
    ASSERT_TRUE([[x attribute:NSBaselineOffsetAttributeName atIndex:8 effectiveRange:NULL] doubleValue] == -2.0);
    ASSERT_TRUE([[x attribute:NSObliquenessAttributeName atIndex:8 effectiveRange:NULL] doubleValue] == 0.2);
    ASSERT_STR_EQ([[x attribute:NSShadowAttributeName atIndex:0 effectiveRange:NULL] UTF8String], "shadow");
    ASSERT_TRUE([x attribute:NSStrikethroughStyleAttributeName atIndex:7 effectiveRange:NULL] == nil);
    ASSERT_TRUE([x attribute:NSStrikethroughStyleAttributeName atIndex:8 effectiveRange:NULL] != nil);
}

static void test_attrstring_paragraph_style(void) {
    NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
    ASSERT_EQ(p.alignment, NSTextAlignmentLeft);
    ASSERT_TRUE(p.lineSpacing == 0 && p.paragraphSpacing == 0 && p.firstLineHeadIndent == 0 && p.headIndent == 0 &&
                p.tailIndent == 0 && p.lineHeightMultiple == 0 && p.minimumLineHeight == 0 && p.maximumLineHeight == 0);
    p.alignment = NSTextAlignmentCenter;
    p.lineBreakMode = 4;
    p.lineSpacing = 2;
    p.paragraphSpacing = 3;
    p.firstLineHeadIndent = 4;
    p.headIndent = 5;
    p.tailIndent = -6;
    p.lineHeightMultiple = 1.5;
    p.minimumLineHeight = 10;
    p.maximumLineHeight = 20;
    ASSERT_TRUE(p.lineSpacing == 2 && p.paragraphSpacing == 3 && p.firstLineHeadIndent == 4 && p.headIndent == 5 &&
                p.tailIndent == -6 && p.lineHeightMultiple == 1.5 && p.minimumLineHeight == 10 && p.maximumLineHeight == 20);
    NSParagraphStyle *c = [p copy];
    ASSERT_TRUE([c isMemberOfClass:[NSParagraphStyle class]]);
    ASSERT_TRUE(c != p);
    ASSERT_TRUE([c isEqual:p]);
    ASSERT_TRUE([p isEqual:c]);
    ASSERT_TRUE([c hash] == [p hash]);
    ASSERT_EQ(c.alignment, NSTextAlignmentCenter);
    ASSERT_EQ(c.lineBreakMode, 4);
    ASSERT_TRUE(c.lineSpacing == 2 && c.paragraphSpacing == 3 && c.firstLineHeadIndent == 4 && c.headIndent == 5 &&
                c.tailIndent == -6 && c.lineHeightMultiple == 1.5 && c.minimumLineHeight == 10 && c.maximumLineHeight == 20);
    NSMutableParagraphStyle *m = [c mutableCopy];
    ASSERT_TRUE([m isMemberOfClass:[NSMutableParagraphStyle class]]);
    ASSERT_TRUE([m isEqual:c]);
    /* independent */
    m.headIndent = 7;
    ASSERT_TRUE(c.headIndent == 5);
    ASSERT_TRUE(![m isEqual:c]);
    p.lineSpacing = 99;
    ASSERT_TRUE(c.lineSpacing == 2);
    /* every property takes part in isEqual: */
    NSMutableParagraphStyle *a = [[NSMutableParagraphStyle alloc] init], *b = [[NSMutableParagraphStyle alloc] init];
    ASSERT_TRUE([a isEqual:b]);
    ASSERT_TRUE([a isEqual:[NSParagraphStyle defaultParagraphStyle]]);
    ASSERT_TRUE(![a isEqual:@"x"]);
    ASSERT_TRUE(![a isEqual:nil]);
    for (int i = 0; i < 10; i++) {
        NSMutableParagraphStyle *d = [[NSMutableParagraphStyle alloc] init];
        switch (i) {
        case 0: d.alignment = NSTextAlignmentRight; break;
        case 1: d.lineBreakMode = 3; break;
        case 2: d.lineSpacing = 1; break;
        case 3: d.paragraphSpacing = 1; break;
        case 4: d.firstLineHeadIndent = 1; break;
        case 5: d.headIndent = 1; break;
        case 6: d.tailIndent = 1; break;
        case 7: d.lineHeightMultiple = 1; break;
        case 8: d.minimumLineHeight = 1; break;
        default: d.maximumLineHeight = 1; break;
        }
        ASSERT_TRUE(![d isEqual:a]);
        ASSERT_TRUE(![a isEqual:d]);
    }
    /* as an attribute: two equal styles make one run, different ones two */
    NSMutableParagraphStyle *p1 = [[NSMutableParagraphStyle alloc] init], *p2 = [[NSMutableParagraphStyle alloc] init];
    p1.lineSpacing = 4;
    p2.lineSpacing = 4;
    NSMutableAttributedString *x = [[NSMutableAttributedString alloc] initWithString:@"abcd"];
    [x addAttribute:NSParagraphStyleAttributeName value:p1 range:NSMakeRange(0, 2)];
    [x addAttribute:NSParagraphStyleAttributeName value:p2 range:NSMakeRange(2, 2)];
    NSRange r;
    [x attributesAtIndex:0 effectiveRange:&r];
    ASSERT_EQ(r.length, 4);
    p2.lineSpacing = 5;
    NSMutableAttributedString *y = [[NSMutableAttributedString alloc] initWithString:@"abcd"];
    [y addAttribute:NSParagraphStyleAttributeName value:p1 range:NSMakeRange(0, 2)];
    [y addAttribute:NSParagraphStyleAttributeName value:p2 range:NSMakeRange(2, 2)];
    [y attributesAtIndex:0 effectiveRange:&r];
    ASSERT_EQ(r.length, 2);
}

/* --- big strings --- */

static double seconds_since(clock_t start) {
    return (double)(clock() - start) / CLOCKS_PER_SEC;
}

static void test_attrstring_many_runs(void) {
    enum { RUNS = 10000 };
    /* built by appending: the attributes alternate, so no two neighbours merge */
    clock_t start = clock();
    NSMutableAttributedString *x = [[NSMutableAttributedString alloc] init];
    NSDictionary *odd = @{ @"a": @"1" }, *even = @{ @"b": @"2" };
    for (int i = 0; i < RUNS; i++) [x appendAttributedString:attr(@"ab", (i & 1) ? odd : even)];
    double built = seconds_since(start);
    ASSERT_EQ(x.length, RUNS * 2);
    NSRange r;
    [x attributesAtIndex:RUNS * 2 - 1 effectiveRange:&r];
    ASSERT_EQ(r.location, (RUNS - 1) * 2);
    ASSERT_EQ(r.length, 2);
    /* all the runs, with a random access of each */
    start = clock();
    int n = 0;
    for (NSUInteger at = 0; at < x.length; at += 2) {
        NSDictionary *d = [x attributesAtIndex:at effectiveRange:&r];
        ASSERT_EQ(r.location, at);
        ASSERT_TRUE(((at / 2) & 1) ? [d objectForKey:@"a"] != nil : [d objectForKey:@"b"] != nil);
        n++;
    }
    for (NSUInteger at = x.length; at > 0; at -= 2) {
        [x attributesAtIndex:at - 1 effectiveRange:&r];
        ASSERT_EQ(r.location, at - 2);
    }
    double looked = seconds_since(start);
    ASSERT_EQ(n, RUNS);
    /* the enumerations */
    start = clock();
    __block int pieces = 0;
    __block NSUInteger next = 0;
    [x enumerateAttributesInRange:NSMakeRange(0, x.length) options:0 usingBlock:^(NSDictionary *attrs, NSRange rr, BOOL *stop) {
        if (rr.location != next) *stop = YES;
        next = rr.location + rr.length;
        pieces++;
    }];
    ASSERT_EQ(pieces, RUNS);
    ASSERT_EQ(next, RUNS * 2);
    pieces = 0;
    [x enumerateAttribute:@"a" inRange:NSMakeRange(0, x.length) options:NSAttributedStringEnumerationReverse usingBlock:^(id v, NSRange rr, BOOL *stop) {
        pieces++;
    }];
    ASSERT_EQ(pieces, RUNS);
    double enumerated = seconds_since(start);
    /* built by adding an attribute to every other character of one run */
    start = clock();
    NSMutableString *xs = [NSMutableString string];
    for (int i = 0; i < RUNS * 2; i++) [xs appendString:@"x"];
    NSMutableAttributedString *y = [[NSMutableAttributedString alloc] initWithString:xs attributes:nil];
    for (int i = 0; i < RUNS; i++) [y addAttribute:@"z" value:@"1" range:NSMakeRange((NSUInteger)i * 2, 1)];
    double added = seconds_since(start);
    int ys = 0;
    for (NSUInteger at = 0; at < y.length; ) {
        [y attributesAtIndex:at effectiveRange:&r];
        at = r.location + r.length;
        ys++;
    }
    ASSERT_EQ(ys, RUNS * 2);
    /* edits in the middle of a string of many runs, and their undoing */
    start = clock();
    for (int i = 0; i < 1000; i++) {
        [y replaceCharactersInRange:NSMakeRange(RUNS, 2) withString:@"ab"];
        [y insertAttributedString:attr(@"q", @{ @"q": @"1" }) atIndex:RUNS + 1];
        [y deleteCharactersInRange:NSMakeRange(RUNS + 1, 1)];
    }
    double edited = seconds_since(start);
    ASSERT_EQ(y.length, RUNS * 2);
    fprintf(stderr, "  attrstring 10000 runs: append %.3fs, lookups %.3fs, enumerate %.3fs, add %.3fs, 3000 edits %.3fs\n",
            built, looked, enumerated, added, edited);
    ASSERT_TRUE(built < 1.0);
    ASSERT_TRUE(looked < 1.0);
    ASSERT_TRUE(enumerated < 1.0);
    ASSERT_TRUE(added < 1.0);
    ASSERT_TRUE(edited < 1.0);
}

/* An immutable string is read from several threads at once: lookups, enumeration, the string, equality, copies */
typedef struct {
    NSAttributedString *string;
    long sum;
    int failed;
} Reader;

static void *reader_body(void *arg) {
    Reader *rd = (Reader *)arg;
    @autoreleasepool {
        for (int round = 0; round < 20; round++) {
            for (NSUInteger at = 0; at < rd->string.length; at++) {
                NSRange r;
                NSDictionary *d = [rd->string attributesAtIndex:at effectiveRange:&r];
                if (at < r.location || at >= r.location + r.length) rd->failed = 1;
                rd->sum += (long)r.length + (long)d.count;
            }
            __block long pieces = 0;
            [rd->string enumerateAttribute:@"b" inRange:NSMakeRange(0, rd->string.length) options:0
                                usingBlock:^(id v, NSRange r, BOOL *stop) { pieces++; }];
            rd->sum += pieces;
            if (![rd->string isEqual:[rd->string copy]]) rd->failed = 1;
            rd->sum += (long)[rd->string attributedSubstringFromRange:NSMakeRange(10, 50)].length + (long)rd->string.string.length;
        }
    }
    return NULL;
}

static void test_attrstring_threads(void) {
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] init];
    for (int i = 0; i < 500; i++) {
        [m appendAttributedString:attr(@"x\U0001F600y", (i % 3) ? @{ @"a": @"1" } : @{ @"b": @"2", @"a": @"1" })];
    }
    NSAttributedString *s = [m copy];
    enum { THREADS = 8 };
    Reader readers[THREADS];
    pthread_t threads[THREADS];
    for (int i = 0; i < THREADS; i++) {
        readers[i].string = s;
        readers[i].sum = 0;
        readers[i].failed = 0;
    }
    int started = 0;
    for (int i = 0; i < THREADS; i++) {
        if (pthread_create(&threads[i], NULL, reader_body, &readers[i]) != 0) break;
        started++;
    }
    for (int i = 0; i < started; i++) pthread_join(threads[i], NULL);
    ASSERT_EQ(started, THREADS);
    for (int i = 0; i < THREADS; i++) {
        ASSERT_EQ(readers[i].failed, 0);
        ASSERT_TRUE(readers[i].sum == readers[0].sum);
    }
    ASSERT_TRUE(readers[0].sum != 0);
}

void run_attrstring_tests(void) {
    RUN_TEST(test_attrstring_init);
    RUN_TEST(test_attrstring_empty_string);
    RUN_TEST(test_attrstring_out_of_range);
    RUN_TEST(test_attrstring_effective_ranges);
    RUN_TEST(test_attrstring_longest_effective_range);
    RUN_TEST(test_attrstring_run_merging);
    RUN_TEST(test_attrstring_substring);
    RUN_TEST(test_attrstring_enumerate_attributes);
    RUN_TEST(test_attrstring_enumerate_attribute);
    RUN_TEST(test_attrstring_equality);
    RUN_TEST(test_attrstring_copy_semantics);
    RUN_TEST(test_attrstring_replace_characters_inheritance);
    RUN_TEST(test_attrstring_attributed_edits);
    RUN_TEST(test_attrstring_set_attributed_string);
    RUN_TEST(test_attrstring_set_and_remove_attributes);
    RUN_TEST(test_attrstring_mutable_string);
    RUN_TEST(test_attrstring_split_emoji);
    RUN_TEST(test_attrstring_attribute_keys);
    RUN_TEST(test_attrstring_paragraph_style);
    RUN_TEST(test_attrstring_many_runs);
    RUN_TEST(test_attrstring_threads);
}
