/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite string16: NSString counts UTF-16 code units like Apple's Foundation although it stores UTF-8.
 * The expected values are those printed by a probe against Apple's Foundation (lengths, characters, ranges, scanner
 * locations); the places where this implementation differs on purpose (an unpaired surrogate becomes U+FFFD, since
 * UTF-8 cannot hold it) say so.
 */

#import <Foundation/Foundation.h>
#import <pthread.h>
#import <string.h>
#import <time.h>
#import "test_harness.h"

/* "a", an emoji (2 units), "b", e acute, "c", U+10000 (2 units), "z": 9 units, 14 bytes */
#define MIXED @"a\U0001F600b\u00E9c\U00010000z"

static BOOL units_are(NSString *s, const unichar *want, NSUInteger count) {
    if (s.length != count) return NO;
    for (NSUInteger i = 0; i < count; i++) {
        if ([s characterAtIndex:i] != want[i]) return NO;
    }
    return YES;
}

static BOOL range_is(NSRange r, NSUInteger loc, NSUInteger len) {
    return r.location == loc && r.length == len;
}

static void test_string16_lengths_of_scripts(void) {
    ASSERT_EQ(@"\U0001F600".length, 2);
    ASSERT_EQ([@"\U0001F600" lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 4);
    ASSERT_EQ(strlen([@"\U0001F600" UTF8String]), 4);
    ASSERT_EQ(@"e\u0301".length, 2);
    ASSERT_EQ([@"e\u0301" lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 3);
    ASSERT_EQ(@"\u65E5\u672C\u8A9E".length, 3);
    ASSERT_EQ([@"\u65E5\u672C\u8A9E" lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 9);
    ASSERT_EQ(@"\u041F\u0440\u0438\u0432\u0435\u0442".length, 6);
    ASSERT_EQ([@"\u041F\u0440\u0438\u0432\u0435\u0442" lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 12);
    ASSERT_EQ(MIXED.length, 9);
    ASSERT_EQ([MIXED lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 14);
    ASSERT_EQ([MIXED lengthOfBytesUsingEncoding:NSUTF16StringEncoding], 18);
    ASSERT_EQ(@"".length, 0);
    ASSERT_EQ(@"plain ASCII".length, 11);
    /* the same text made on the heap (stringWithUTF8String:, concatenation) */
    NSString *heap = [NSString stringWithUTF8String:"a\xF0\x9F\x98\x80" "b\xC3\xA9" "c\xF0\x90\x80\x80" "z"];
    ASSERT_EQ(heap.length, 9);
    ASSERT_TRUE([heap isEqualToString:MIXED]);
    ASSERT_EQ([[@"a\U0001F600" stringByAppendingString:@"\u00E9"] length], 4);
    NSString *formatted = [NSString stringWithFormat:@"%@-%@", @"\U0001F600", @"\u00E9"];
    ASSERT_EQ(formatted.length, 4);
}

static void test_string16_character_at_index(void) {
    const unichar want[] = { 0x0061, 0xD83D, 0xDE00, 0x0062, 0x00E9, 0x0063, 0xD800, 0xDC00, 0x007A };
    ASSERT_TRUE(units_are(MIXED, want, 9));
    NSString *heap = [NSString stringWithUTF8String:[MIXED UTF8String]];
    ASSERT_TRUE(units_are(heap, want, 9));
    NSMutableString *growing = [NSMutableString stringWithString:MIXED];
    ASSERT_TRUE(units_are(growing, want, 9));
    ASSERT_EQ([MIXED characterAtIndex:9], 0);          /* out of range: 0, not an exception */
    ASSERT_EQ([@"plain" characterAtIndex:1], 'l');
    /* random access, backwards and forwards, with the per thread cursor */
    for (int round = 0; round < 3; round++) {
        for (NSInteger i = 8; i >= 0; i--) ASSERT_EQ([heap characterAtIndex:(NSUInteger)i], want[i]);
        for (NSUInteger i = 0; i < 9; i += 2) ASSERT_EQ([heap characterAtIndex:i], want[i]);
    }
    unichar buffer[8] = { 0 };
    [MIXED getCharacters:buffer range:NSMakeRange(1, 3)];
    ASSERT_EQ(buffer[0], 0xD83D);
    ASSERT_EQ(buffer[1], 0xDE00);
    ASSERT_EQ(buffer[2], 0x0062);
    [MIXED getCharacters:buffer range:NSMakeRange(7, 3)];  /* beyond the end: nothing written */
    ASSERT_EQ(buffer[0], 0xD83D);
}

static void test_string16_range_of_string(void) {
    ASSERT_TRUE(range_is([MIXED rangeOfString:@"b"], 3, 1));
    ASSERT_TRUE(range_is([MIXED rangeOfString:@"\U0001F600"], 1, 2));
    ASSERT_TRUE(range_is([MIXED rangeOfString:@"z"], 8, 1));
    ASSERT_TRUE(range_is([MIXED rangeOfString:@"c\U00010000"], 5, 3));
    ASSERT_TRUE(range_is([@"\u041F\u0440\u0438\u0432\u0435\u0442" rangeOfString:@"\u0438\u0432"], 2, 2));
    ASSERT_EQ([MIXED rangeOfString:@"q"].location, NSNotFound);
    ASSERT_EQ([MIXED rangeOfString:@""].location, NSNotFound);
    /* ASCII only strings are unchanged */
    ASSERT_TRUE(range_is([@"hello world" rangeOfString:@"o w"], 4, 3));
    /* the heap and mutable strings answer the same */
    NSString *heap = [NSString stringWithUTF8String:[MIXED UTF8String]];
    ASSERT_TRUE(range_is([heap rangeOfString:@"c\U00010000"], 5, 3));
    NSMutableString *m = [NSMutableString stringWithString:MIXED];
    ASSERT_TRUE(range_is([m rangeOfString:@"\u00E9"], 4, 1));
    ASSERT_TRUE([MIXED hasPrefix:@"a\U0001F600"]);
    ASSERT_TRUE([MIXED hasSuffix:@"z"]);
}

static void test_string16_substrings(void) {
    NSString *s;
    s = [MIXED substringWithRange:NSMakeRange(1, 2)];
    {
        const unichar w[] = { 0xD83D, 0xDE00 };
        ASSERT_TRUE(units_are(s, w, 2));
        ASSERT_TRUE([s isEqualToString:@"\U0001F600"]);
    }
    s = [MIXED substringWithRange:NSMakeRange(3, 3)];
    {
        const unichar w[] = { 0x0062, 0x00E9, 0x0063 };
        ASSERT_TRUE(units_are(s, w, 3));
    }
    s = [MIXED substringFromIndex:3];
    ASSERT_EQ(s.length, 6);
    ASSERT_TRUE([s isEqualToString:@"b\u00E9c\U00010000z"]);
    s = [MIXED substringToIndex:3];
    ASSERT_TRUE([s isEqualToString:@"a\U0001F600"]);
    ASSERT_TRUE([[MIXED substringFromIndex:9] isEqualToString:@""]);
    ASSERT_TRUE([[MIXED substringToIndex:0] isEqualToString:@""]);
    /* a range past the end is clamped (Apple raises) */
    ASSERT_TRUE([[MIXED substringWithRange:NSMakeRange(6, 10)] isEqualToString:@"\U00010000z"]);
    ASSERT_TRUE([[MIXED substringWithRange:NSMakeRange(7, 10)] isEqualToString:@"\uFFFDz"]);
    /* a range which cuts a pair: the cut half is U+FFFD (Apple keeps the lone surrogate) */
    s = [MIXED substringWithRange:NSMakeRange(0, 2)];
    {
        const unichar w[] = { 0x0061, 0xFFFD };
        ASSERT_TRUE(units_are(s, w, 2));
    }
    s = [MIXED substringWithRange:NSMakeRange(2, 2)];
    {
        const unichar w[] = { 0xFFFD, 0x0062 };
        ASSERT_TRUE(units_are(s, w, 2));
    }
    s = [MIXED substringWithRange:NSMakeRange(2, 1)];
    {
        const unichar w[] = { 0xFFFD };
        ASSERT_TRUE(units_are(s, w, 1));
    }
    s = [MIXED substringToIndex:2];
    ASSERT_EQ(s.length, 2);
}

static void test_string16_mutable_string(void) {
    NSMutableString *m = [NSMutableString stringWithString:@"a\U0001F600b"];
    ASSERT_EQ(m.length, 4);
    [m insertString:@"\u00E9" atIndex:3];
    {
        const unichar w[] = { 0x0061, 0xD83D, 0xDE00, 0x00E9, 0x0062 };
        ASSERT_TRUE(units_are(m, w, 5));
        ASSERT_EQ([m lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 8);
    }
    [m replaceCharactersInRange:NSMakeRange(1, 2) withString:@"XY"];
    {
        const unichar w[] = { 0x0061, 0x0058, 0x0059, 0x00E9, 0x0062 };
        ASSERT_TRUE(units_are(m, w, 5));
        ASSERT_EQ([m lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 6);
    }
    [m deleteCharactersInRange:NSMakeRange(0, 1)];
    {
        const unichar w[] = { 0x0058, 0x0059, 0x00E9, 0x0062 };
        ASSERT_TRUE(units_are(m, w, 4));
        ASSERT_EQ([m lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 5);
    }
    /* out of range: ignored (Apple raises) */
    [m deleteCharactersInRange:NSMakeRange(3, 5)];
    ASSERT_EQ(m.length, 4);
    [m insertString:@"!" atIndex:5];
    ASSERT_EQ(m.length, 4);
    [m insertString:@"!" atIndex:4];
    ASSERT_TRUE([m isEqualToString:@"XY\u00E9b!"]);

    /* the index is rebuilt after a mutation (a stale one would answer for the old text) */
    NSMutableString *n = [NSMutableString stringWithString:@"\u00E9\u00E9\u00E9"];
    ASSERT_EQ([n characterAtIndex:2], 0x00E9);
    [n appendString:@"\U0001F600x"];
    ASSERT_EQ(n.length, 6);
    ASSERT_EQ([n characterAtIndex:3], 0xD83D);
    ASSERT_EQ([n characterAtIndex:5], 'x');
    [n setString:@"abc"];
    ASSERT_EQ(n.length, 3);
    ASSERT_EQ([n characterAtIndex:2], 'c');
    [n appendFormat:@"%@", @"\u65E5"];
    ASSERT_EQ(n.length, 4);
    ASSERT_EQ([n characterAtIndex:3], 0x65E5);
    ASSERT_EQ([n rangeOfString:@"\u65E5"].location, 3);

    /* a cut pair: the half left over is U+FFFD */
    NSMutableString *cut = [NSMutableString stringWithString:@"a\U0001F600b"];
    [cut replaceCharactersInRange:NSMakeRange(2, 1) withString:@"X"];
    {
        const unichar w[] = { 0x0061, 0xFFFD, 0x0058, 0x0062 };
        ASSERT_TRUE(units_are(cut, w, 4));
    }
    cut = [NSMutableString stringWithString:@"a\U0001F600b"];
    [cut insertString:@"X" atIndex:2];
    {
        const unichar w[] = { 0x0061, 0xFFFD, 0x0058, 0xFFFD, 0x0062 };
        ASSERT_TRUE(units_are(cut, w, 5));
    }
    cut = [NSMutableString stringWithString:@"a\U0001F600b"];
    [cut deleteCharactersInRange:NSMakeRange(1, 1)];
    {
        const unichar w[] = { 0x0061, 0xFFFD, 0x0062 };
        ASSERT_TRUE(units_are(cut, w, 3));
    }
    /* editing a string with itself */
    NSMutableString *self_ = [NSMutableString stringWithString:@"\u00E9\U0001F600"];
    [self_ appendString:self_];
    ASSERT_EQ(self_.length, 6);
    ASSERT_TRUE([self_ isEqualToString:@"\u00E9\U0001F600\u00E9\U0001F600"]);
    [self_ replaceCharactersInRange:NSMakeRange(1, 2) withString:self_];
    ASSERT_EQ(self_.length, 10);
    [self_ setString:self_];
    ASSERT_EQ(self_.length, 10);
}

static void test_string16_scanner(void) {
    NSScanner *sc = [NSScanner scannerWithString:@"\U0001F600 42 \u00E9 7"];
    ASSERT_EQ(sc.scanLocation, 0);
    sc.scanLocation = 3;
    NSInteger v = 0;
    ASSERT_TRUE([sc scanInteger:&v]);
    ASSERT_EQ(v, 42);
    ASSERT_EQ(sc.scanLocation, 5);
    ASSERT_TRUE([sc scanString:@"\u00E9" intoString:NULL]);
    ASSERT_EQ(sc.scanLocation, 7);
    ASSERT_TRUE(!sc.atEnd);
    ASSERT_TRUE([sc scanInteger:&v]);
    ASSERT_EQ(v, 7);
    ASSERT_EQ(sc.scanLocation, 9);
    ASSERT_TRUE(sc.atEnd);
    ASSERT_TRUE(![sc scanInteger:&v]);
    /* moving back and scanning a string which starts with astral characters */
    sc.scanLocation = 0;
    NSString *got = nil;
    ASSERT_TRUE([sc scanString:@"\U0001F600" intoString:&got]);
    ASSERT_TRUE([got isEqualToString:@"\U0001F600"]);
    ASSERT_EQ(sc.scanLocation, 2);
    sc.scanLocation = 100;                              /* past the end: the end (Apple raises) */
    ASSERT_EQ(sc.scanLocation, 9);
    ASSERT_TRUE(sc.atEnd);
    /* the ASCII scanner is as it was */
    NSScanner *plain = [NSScanner scannerWithString:@"  123 0xFF 2.5"];
    ASSERT_TRUE([plain scanInteger:&v]);
    ASSERT_EQ(v, 123);
    ASSERT_EQ(plain.scanLocation, 5);
    unsigned int hex = 0;
    ASSERT_TRUE([plain scanHexInt:&hex]);
    ASSERT_EQ(hex, 255);
    double d = 0;
    ASSERT_TRUE([plain scanDouble:&d]);
    ASSERT_DOUBLE_EQ(d, 2.5, 1e-9);
    ASSERT_EQ(plain.scanLocation, 14);
}

static void test_string16_composed_character_sequences(void) {
    ASSERT_TRUE(range_is([MIXED rangeOfComposedCharacterSequenceAtIndex:1], 1, 2));
    ASSERT_TRUE(range_is([MIXED rangeOfComposedCharacterSequenceAtIndex:2], 1, 2));
    ASSERT_TRUE(range_is([MIXED rangeOfComposedCharacterSequenceAtIndex:0], 0, 1));
    ASSERT_TRUE(range_is([MIXED rangeOfComposedCharacterSequenceAtIndex:6], 6, 2));
    ASSERT_TRUE(range_is([MIXED rangeOfComposedCharacterSequenceAtIndex:7], 6, 2));
    ASSERT_TRUE(range_is([@"e\u0301" rangeOfComposedCharacterSequenceAtIndex:0], 0, 2));
    ASSERT_TRUE(range_is([@"e\u0301" rangeOfComposedCharacterSequenceAtIndex:1], 0, 2));
    ASSERT_TRUE(range_is([@"abc" rangeOfComposedCharacterSequenceAtIndex:1], 1, 1));
}

static void test_string16_characters_and_surrogates(void) {
    const unichar pair[] = { 0xD83D, 0xDE00 };
    NSString *emoji = [NSString stringWithCharacters:pair length:2];
    ASSERT_EQ(emoji.length, 2);
    ASSERT_TRUE([emoji isEqualToString:@"\U0001F600"]);
    ASSERT_EQ([emoji hash], [@"\U0001F600" hash]);
    ASSERT_EQ(strlen([emoji UTF8String]), 4);
    /* an unpaired surrogate cannot be stored in UTF-8: U+FFFD (Apple keeps it; the length is the same) */
    const unichar lone[] = { 0xD83D, 'x', 0xDE00, 'y' };
    NSString *s = [[NSString alloc] initWithCharacters:lone length:4];
    {
        const unichar w[] = { 0xFFFD, 'x', 0xFFFD, 'y' };
        ASSERT_TRUE(units_are(s, w, 4));
    }
    const unichar bmp[] = { 'A', 0x00E9, 0x65E5, 0xFFFF };
    s = [NSString stringWithCharacters:bmp length:4];
    ASSERT_TRUE(units_are(s, bmp, 4));
    const unichar *none = NULL;
    ASSERT_TRUE([[NSString stringWithCharacters:none length:0] isEqualToString:@""]);
    NSMutableString *m = [[NSMutableString alloc] initWithCharacters:pair length:2];
    [m appendString:@"!"];
    ASSERT_EQ(m.length, 3);
    ASSERT_TRUE([m isEqualToString:@"\U0001F600!"]);
}

static void test_string16_invalid_utf8_is_sanitized(void) {
    NSString *s = [NSString stringWithUTF8String:"a\xFF" "b"];
    ASSERT_EQ(s.length, 3);
    ASSERT_STR_EQ([s UTF8String], "a\xEF\xBF\xBD" "b");
    ASSERT_EQ([s characterAtIndex:1], 0xFFFD);
    s = [NSString stringWithUTF8String:"x\xE2\x82"];       /* cut short: one U+FFFD */
    ASSERT_EQ(s.length, 2);
    ASSERT_STR_EQ([s UTF8String], "x\xEF\xBF\xBD");
    s = [NSString stringWithUTF8String:"\xED\xA0\x80"];     /* an encoded surrogate: 3 x U+FFFD */
    ASSERT_EQ(s.length, 3);
    s = [[NSString alloc] initWithUTF8String:"ok\xC0\xAF"];
    ASSERT_EQ(s.length, 4);
    NSMutableString *m = [[NSMutableString alloc] initWithUTF8String:"q\x80"];
    ASSERT_EQ(m.length, 2);
    ASSERT_STR_EQ([m UTF8String], "q\xEF\xBF\xBD");
    NSData *d = [NSData dataWithBytes:"\xEF\xBB\xBF" "hi\xFE" length:6];   /* BOM is not text; \xFE is invalid */
    s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    ASSERT_EQ(s.length, 3);
    ASSERT_STR_EQ([s UTF8String], "hi\xEF\xBF\xBD");
}

static void test_string16_compare_hash_equal(void) {
    /* Apple orders by code point here ("\U00010000" is after U+FFFD and U+E000), as UTF-8 does */
    ASSERT_EQ([@"\U00010000" compare:@"\uFFFD"], NSOrderedDescending);
    ASSERT_EQ([@"\U00010000" compare:@"\uE000"], NSOrderedDescending);
    ASSERT_EQ([@"a" compare:@"b"], NSOrderedAscending);
    ASSERT_EQ([@"b" compare:@"a\u00E9"], NSOrderedDescending);
    ASSERT_EQ([MIXED compare:MIXED], NSOrderedSame);
    NSString *heap = [NSString stringWithUTF8String:[MIXED UTF8String]];
    ASSERT_TRUE([heap isEqual:MIXED]);
    ASSERT_TRUE([MIXED isEqualToString:heap]);
    ASSERT_EQ([heap hash], [MIXED hash]);
    NSMutableString *m = [NSMutableString stringWithString:MIXED];
    ASSERT_TRUE([m isEqualToString:MIXED]);
    ASSERT_EQ([m hash], [MIXED hash]);
}

static void test_string16_encodings(void) {
    /* bytes stay bytes */
    NSData *u8 = [MIXED dataUsingEncoding:NSUTF8StringEncoding];
    ASSERT_EQ(u8.length, 14);
    ASSERT_TRUE(memcmp(u8.bytes, [MIXED UTF8String], 14) == 0);
    /* UTF-16 */
    NSData *le = [MIXED dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    ASSERT_EQ(le.length, 18);
    const unsigned char *b = (const unsigned char *)le.bytes;
    ASSERT_EQ(b[0], 'a'); ASSERT_EQ(b[1], 0);
    ASSERT_EQ(b[2], 0x3D); ASSERT_EQ(b[3], 0xD8);      /* D83D little endian */
    NSData *be = [MIXED dataUsingEncoding:NSUTF16BigEndianStringEncoding];
    ASSERT_EQ(be.length, 18);
    b = (const unsigned char *)be.bytes;
    ASSERT_EQ(b[0], 0); ASSERT_EQ(b[1], 'a');
    ASSERT_EQ(b[2], 0xD8); ASSERT_EQ(b[3], 0x3D);
    NSData *bom = [@"ab" dataUsingEncoding:NSUnicodeStringEncoding];
    ASSERT_EQ(bom.length, 6);
    b = (const unsigned char *)bom.bytes;
    ASSERT_EQ(b[0], 0xFF); ASSERT_EQ(b[1], 0xFE); ASSERT_EQ(b[2], 'a');
    /* and back */
    ASSERT_TRUE([[[NSString alloc] initWithData:le encoding:NSUTF16LittleEndianStringEncoding] isEqualToString:MIXED]);
    ASSERT_TRUE([[[NSString alloc] initWithData:be encoding:NSUTF16BigEndianStringEncoding] isEqualToString:MIXED]);
    ASSERT_TRUE([[[NSString alloc] initWithData:bom encoding:NSUnicodeStringEncoding] isEqualToString:@"ab"]);
    const unsigned char swapped[] = { 0xFE, 0xFF, 0x00, 'x', 0x65, 0xE5 };    /* a big endian mark decides */
    NSString *s = [[NSString alloc] initWithData:[NSData dataWithBytes:swapped length:6] encoding:NSUnicodeStringEncoding];
    ASSERT_TRUE([s isEqualToString:@"x\u65E5"]);
    s = [[NSString alloc] initWithBytes:"h\xC3\xA9" length:3 encoding:NSUTF8StringEncoding];
    ASSERT_EQ(s.length, 2);
}

/* ASCII and Latin-1 are one byte for a character; an encoding which does not have the text, or is not known, gives nil
   (values from Apple's Foundation) */
static void test_string16_single_byte_and_unknown_encodings(void) {
    ASSERT_EQ(NSASCIIStringEncoding, 1);
    ASSERT_EQ(NSISOLatin1StringEncoding, 5);
    NSString *text = @("a\xc3\xa9\xc3\xbf\xc2\x80"); /* U+00E9, U+00FF, U+0080 */
    NSData *data = [text dataUsingEncoding:NSISOLatin1StringEncoding];
    ASSERT_TRUE([data isEqualToData:[NSData dataWithBytes:"a\xe9\xff\x80" length:4]]);
    ASSERT_TRUE([[[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] isEqualToString:text]);
    ASSERT_TRUE([[[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding] isEqualToString:text]);
    ASSERT_TRUE([[@"ab" dataUsingEncoding:NSASCIIStringEncoding] isEqualToData:[NSData dataWithBytes:"ab" length:2]]);
    ASSERT_TRUE([@"a\u00e9" dataUsingEncoding:NSASCIIStringEncoding] == nil);
    ASSERT_TRUE([@"\u0100" dataUsingEncoding:NSISOLatin1StringEncoding] == nil);
    ASSERT_TRUE([MIXED dataUsingEncoding:NSISOLatin1StringEncoding] == nil);
    for (int i = 0; i < 2; i++) {
        NSData *empty = [@"" dataUsingEncoding:i ? NSASCIIStringEncoding : NSISOLatin1StringEncoding];
        ASSERT_TRUE(empty != nil && empty.length == 0);
    }
    ASSERT_TRUE([@"a" dataUsingEncoding:999] == nil);
    ASSERT_TRUE([@"" dataUsingEncoding:999] == nil);
    ASSERT_TRUE([[NSString alloc] initWithBytes:"a" length:1 encoding:999] == nil);

    ASSERT_EQ([@"a\u00e9" lengthOfBytesUsingEncoding:NSASCIIStringEncoding], 0);
    ASSERT_EQ([@"ab" lengthOfBytesUsingEncoding:NSASCIIStringEncoding], 2);
    ASSERT_EQ([@"a\u00e9" lengthOfBytesUsingEncoding:NSISOLatin1StringEncoding], 2);
    ASSERT_EQ([@"a\u00e9" lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 3);
    ASSERT_EQ([@"a\u00e9" lengthOfBytesUsingEncoding:999], 0);
}

/* The string of these bytes is this text (nil: there is none), and gives the bytes again if `back` */
static BOOL converts(NSStringEncoding encoding, const char *bytes, NSUInteger count, NSString *text, BOOL back) {
    NSString *s = [[NSString alloc] initWithBytes:bytes length:count encoding:encoding];
    if (!text) return s == nil;
    if (![s isEqualToString:text]) return NO;
    return !back || ([[text dataUsingEncoding:encoding] isEqualToData:[NSData dataWithBytes:bytes length:count]] &&
                     [text lengthOfBytesUsingEncoding:encoding] == count);
}

/* A number for all which the bytes from `first` to `last`, one or two for a character, are read as and written again;
   *count: how many of them come back as they were */
static uint32_t table_checksum(NSStringEncoding encoding, unsigned first, unsigned last, int *count) {
    uint32_t sum = 2166136261u;
    *count = 0;
    for (unsigned code = first; code <= last; code++) {
        unsigned char bytes[2] = { (unsigned char)(code >> 8), (unsigned char)code };
        NSData *data = [NSData dataWithBytes:code > 0xFF ? bytes : bytes + 1 length:code > 0xFF ? 2 : 1];
        @autoreleasepool {
            NSString *s = [[NSString alloc] initWithData:data encoding:encoding];
            if (s.length != 1 || ![[s dataUsingEncoding:encoding] isEqualToData:data]) continue;
            sum = (sum ^ code) * 16777619u;
            sum = (sum ^ [s characterAtIndex:0]) * 16777619u;
            (*count)++;
        }
    }
    return sum;
}

/* The encodings which come from the tables of the system (all values, the checksums too, from Apple's Foundation) */
static void test_string16_code_pages(void) {
    ASSERT_TRUE(converts(NSShiftJISStringEncoding, "a\x93\xfa\x96\x7b\xb1", 6, @"a\u65e5\u672c\uff71", YES));
    ASSERT_TRUE(converts(NSISOLatin2StringEncoding, "\xb1\xe8\xd8", 3, @"\u0105\u010d\u0158", YES));
    ASSERT_TRUE(converts(NSWindowsCP1250StringEncoding, "\xb9\xe8\x80", 3, @"\u0105\u010d\u20ac", YES));
    ASSERT_TRUE(converts(NSWindowsCP1251StringEncoding, "\xcf\xf0\xb3", 3, @"\u041f\u0440\u0456", YES));
    ASSERT_TRUE(converts(NSWindowsCP1252StringEncoding, "\x93\xe9\x94", 3, @"\u201c\u00e9\u201d", YES));
    ASSERT_TRUE(converts(NSWindowsCP1253StringEncoding, "\xc1\xfe\xaf", 3, @"\u0391\u03ce\u2015", YES));
    ASSERT_TRUE(converts(NSWindowsCP1254StringEncoding, "\xf0\xdd\xfe", 3, @"\u011f\u0130\u015f", YES));

    const struct { NSStringEncoding encoding; unsigned last; int count; uint32_t sum; } tables[] = {
        { NSShiftJISStringEncoding, 0xFCFF, 9396, 0x13582697 },
        { NSISOLatin2StringEncoding, 0xFF, 223, 0x0f2d4e5e },
        { NSWindowsCP1250StringEncoding, 0xFF, 250, 0xfff7307d },
        { NSWindowsCP1251StringEncoding, 0xFF, 254, 0x85dbcca3 },
        { NSWindowsCP1252StringEncoding, 0xFF, 250, 0xa8c7b527 },
        { NSWindowsCP1253StringEncoding, 0xFF, 238, 0x9124e01b },
        { NSWindowsCP1254StringEncoding, 0xFF, 248, 0xb7ef1795 },
    };
    int unlike = 0;
    for (size_t i = 0; i < sizeof(tables) / sizeof(tables[0]); i++) {
        int count;
        uint32_t sum = table_checksum(tables[i].encoding, 1, tables[i].last, &count);
        if (count == tables[i].count && sum == tables[i].sum) continue;
        fprintf(stderr, "  encoding %lu: %d characters, checksum %#x\n", (unsigned long)tables[i].encoding, count, sum);
        unlike++;
    }
    ASSERT_EQ(unlike, 0);

    /* read, but written in another way: the additions of IBM, and the long dash, for which there is one code only */
    ASSERT_TRUE(converts(NSShiftJISStringEncoding, "\xfa\x40\xfa\x5c\xfc\x4b", 6, @"\u2170\u7e8a\u9ed1", NO));
    ASSERT_TRUE([[@"\u2170\u7e8a\u9ed1" dataUsingEncoding:NSShiftJISStringEncoding]
        isEqualToData:[NSData dataWithBytes:"\xee\xef\xed\x40\xee\xec" length:6]]);
    ASSERT_TRUE([[@"\u2014\u2015" dataUsingEncoding:NSShiftJISStringEncoding]
        isEqualToData:[NSData dataWithBytes:"\x81\x5c\x81\x5c" length:4]]);

    /* bytes which are not used, or half of a character */
    ASSERT_TRUE(converts(NSWindowsCP1252StringEncoding, "a\x81z", 3, nil, NO));
    ASSERT_TRUE(converts(NSWindowsCP1253StringEncoding, "a\xaaz", 3, nil, NO));
    ASSERT_TRUE(converts(NSWindowsCP1251StringEncoding, "a\x98", 2, nil, NO));
    ASSERT_TRUE(converts(NSShiftJISStringEncoding, "a\x82", 2, nil, NO));
    ASSERT_TRUE(converts(NSShiftJISStringEncoding, "\x80", 1, nil, NO));
    ASSERT_TRUE(converts(NSShiftJISStringEncoding, "\xa0", 1, nil, NO));
    ASSERT_TRUE(converts(NSShiftJISStringEncoding, "\xfd", 1, nil, NO));
    ASSERT_TRUE(converts(NSISOLatin2StringEncoding, "\x85", 1, @("\xc2\x85"), NO));

    /* characters which the encoding does not have, some of them with a similar one */
    ASSERT_TRUE([@"\u4e2d" dataUsingEncoding:NSWindowsCP1252StringEncoding] == nil);
    ASSERT_TRUE([@"\u0100" dataUsingEncoding:NSWindowsCP1252StringEncoding] == nil);
    ASSERT_TRUE([@"\u00a5" dataUsingEncoding:NSShiftJISStringEncoding] == nil);
    ASSERT_TRUE([@"\u00e9" dataUsingEncoding:NSShiftJISStringEncoding] == nil);
    ASSERT_TRUE([@"\u0416" dataUsingEncoding:NSISOLatin2StringEncoding] == nil);
    ASSERT_TRUE([@("\xc2\x85") dataUsingEncoding:NSISOLatin2StringEncoding] == nil);
    ASSERT_TRUE([MIXED dataUsingEncoding:NSWindowsCP1250StringEncoding] == nil);
    ASSERT_EQ([@"a\u4e2d" lengthOfBytesUsingEncoding:NSWindowsCP1252StringEncoding], 0);

    NSData *empty = [@"" dataUsingEncoding:NSShiftJISStringEncoding];
    ASSERT_TRUE(empty != nil && empty.length == 0);
    ASSERT_EQ([[NSString alloc] initWithData:empty encoding:NSWindowsCP1250StringEncoding].length, 0);
}

/* (values from Apple's Foundation) */
static void test_string16_utf32(void) {
    NSString *text = @"a\u00e9\U0001F600";
    const char big[] = "\0\0\0a\0\0\0\xe9\0\1\xf6\0", little[] = "a\0\0\0\xe9\0\0\0\0\xf6\1\0";
    ASSERT_TRUE(converts(NSUTF32BigEndianStringEncoding, big, 12, text, YES));
    ASSERT_TRUE(converts(NSUTF32LittleEndianStringEncoding, little, 12, text, YES));
    ASSERT_TRUE(converts(NSUTF32StringEncoding, big, 12, text, NO));
    ASSERT_TRUE([[text dataUsingEncoding:NSUTF32StringEncoding]
        isEqualToData:[NSData dataWithBytes:"\xff\xfe\0\0a\0\0\0\xe9\0\0\0\0\xf6\1\0" length:16]]);
    ASSERT_EQ([text lengthOfBytesUsingEncoding:NSUTF32StringEncoding], 12);
    ASSERT_EQ([@"" dataUsingEncoding:NSUTF32StringEncoding].length, 4);
    ASSERT_EQ([@"" dataUsingEncoding:NSUTF32LittleEndianStringEncoding].length, 0);

    /* the byte order mark */
    ASSERT_TRUE(converts(NSUTF32StringEncoding, "\xff\xfe\0\0a\0\0\0", 8, @"a", YES) == NO); /* (the length is without it) */
    ASSERT_TRUE(converts(NSUTF32StringEncoding, "\xff\xfe\0\0a\0\0\0", 8, @"a", NO));
    ASSERT_TRUE(converts(NSUTF32StringEncoding, "\0\0\xfe\xff\0\0\0a", 8, @"a", NO));
    ASSERT_TRUE(converts(NSUTF32StringEncoding, "\xff\xfe\0\0", 4, @"", NO));
    ASSERT_TRUE(converts(NSUTF32LittleEndianStringEncoding, "\xff\xfe\0\0a\0\0\0", 8, @"\ufeffa", YES));

    /* a part of a character at the end is left out, alone it is no text; surrogates and values over 10FFFF are none */
    ASSERT_TRUE(converts(NSUTF32LittleEndianStringEncoding, "a\0\0\0b\0", 6, @"a", NO));
    ASSERT_TRUE(converts(NSUTF32StringEncoding, "a\0\0", 3, nil, NO));
    ASSERT_TRUE(converts(NSUTF32LittleEndianStringEncoding, "\x3d\xd8\0\0\0\xde\0\0", 8, nil, NO));
    ASSERT_TRUE(converts(NSUTF32BigEndianStringEncoding, "\0\0\0a\0\x11\0\0", 8, nil, NO));
}

static void test_string16_other_operations(void) {
    /* trimming works on characters, whatever their width */
    NSString *t = [@" \t\u00E9x \n" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    ASSERT_EQ(t.length, 2);
    ASSERT_TRUE([t isEqualToString:@"\u00E9x"]);
    t = [@"\U0001F600 x \U0001F600" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    ASSERT_EQ(t.length, 7);
    /* components and replacement, with a separator beyond the BMP */
    NSArray *parts = [@"a\U0001F600,b\u00E9,c" componentsSeparatedByString:@","];
    ASSERT_EQ(parts.count, 3);
    ASSERT_EQ([parts[0] length], 3);
    ASSERT_EQ([parts[1] length], 2);
    NSString *r = [MIXED stringByReplacingOccurrencesOfString:@"\U0001F600" withString:@"-"];
    ASSERT_EQ(r.length, 8);
    ASSERT_TRUE([r isEqualToString:@"a-b\u00E9c\U00010000z"]);
    /* path helpers cut at byte offsets internally, not at UTF-16 indexes */
    NSString *path = @"/tmp/\u00E9\U0001F600/\u00E9.txt";
    ASSERT_TRUE([[path lastPathComponent] isEqualToString:@"\u00E9.txt"]);
    ASSERT_EQ([[path lastPathComponent] length], 5);
    ASSERT_TRUE([[path pathExtension] isEqualToString:@"txt"]);
    ASSERT_TRUE([[path stringByDeletingLastPathComponent] isEqualToString:@"/tmp/\u00E9\U0001F600"]);
    ASSERT_TRUE([[path stringByDeletingPathExtension] isEqualToString:@"/tmp/\u00E9\U0001F600/\u00E9"]);
    ASSERT_TRUE([[@"/tmp/\u00E9" stringByAppendingPathComponent:@"\U0001F600"] isEqualToString:@"/tmp/\u00E9/\U0001F600"]);
    ASSERT_EQ([[@"/tmp/\u00E9" stringByAppendingPathComponent:@"\U0001F600"] length], 9);
    /* attributed strings follow the string */
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:MIXED];
    ASSERT_EQ(as.length, 9);
}

static void test_string16_json_and_file_urls_keep_characters(void) {
    /* text built from bytes one at a time would turn every multi byte character into U+FFFD */
    NSDictionary *object = @{ @"k\u00E9": @"\u65E5\U0001F600 \"quoted\"\n" };
    NSData *json = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    ASSERT_TRUE(json != nil);
    NSDictionary *back = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    ASSERT_TRUE([back[@"k\u00E9"] isEqualToString:object[@"k\u00E9"]]);
    ASSERT_EQ([back[@"k\u00E9"] length], 13);
    const char *escaped = "{\"a\":\"\\u00e9\\ud83d\\ude00\\u0041\",\"b\":\"\\ud83d x\"}";
    back = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:escaped length:strlen(escaped)] options:0 error:nil];
    ASSERT_TRUE([back[@"a"] isEqualToString:@"\u00E9\U0001F600" "A"]);
    ASSERT_TRUE([back[@"b"] isEqualToString:@"\uFFFD x"]);
    /* file URLs: percent encoding works on the bytes of the UTF-8 */
    NSURL *url = [NSURL fileURLWithPath:@"/tmp/\u00E9 \U0001F600.mp3"];
    ASSERT_TRUE([url.absoluteString hasSuffix:@"/tmp/%C3%A9%20%F0%9F%98%80.mp3"]);
    ASSERT_TRUE([url.path hasSuffix:@"/tmp/\u00E9 \U0001F600.mp3"]);   /* (a drive letter in front on Windows) */
    ASSERT_EQ(url.lastPathComponent.length, 8);
    ASSERT_TRUE([[NSURL URLWithString:@"file:///tmp/%C3%A9"].path isEqualToString:@"/tmp/\u00E9"]);
}

static void test_string16_constants_and_copies(void) {
    NSString *c = @"\u00E9\U0001F600\u00E9";
    ASSERT_EQ(c.length, 4);
    ASSERT_EQ([c characterAtIndex:1], 0xD83D);
    ASSERT_EQ([c characterAtIndex:2], 0xDE00);
    ASSERT_EQ([c characterAtIndex:3], 0x00E9);
    ASSERT_STR_EQ([c UTF8String], "\xC3\xA9\xF0\x9F\x98\x80\xC3\xA9");
    ASSERT_TRUE([c copy] == c);
    /* a long constant with characters beyond ASCII: the UTF-8 form is not cut short */
    NSString *longer = @"\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9"
                        "\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9\u00E9";
    ASSERT_EQ(longer.length, 32);
    ASSERT_EQ(strlen([longer UTF8String]), 64);
    ASSERT_EQ([longer lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 64);
    ASSERT_EQ([[longer substringFromIndex:30] length], 2);
    /* the pointer of a constant stays valid whatever else is asked */
    const char *p = [c UTF8String];
    for (int i = 0; i < 40; i++) (void)[[NSString stringWithFormat:@"%d\u00E9", i] UTF8String];
    ASSERT_STR_EQ(p, "\xC3\xA9\xF0\x9F\x98\x80\xC3\xA9");
    NSMutableString *m = [c mutableCopy];
    ASSERT_EQ(m.length, 4);
    [m appendString:@"\U0001F600"];
    ASSERT_EQ(m.length, 6);
    ASSERT_EQ(c.length, 4);
}

/* A 100000 character non ASCII string: every index in a loop (forwards, backwards, strided) is fast */
static void test_string16_long_string_loops_are_fast(void) {
    NSMutableString *m = [NSMutableString string];
    for (int i = 0; i < 25000; i++) [m appendString:@"a\u00E9\u65E5\U0001F600"];   /* 1 + 1 + 1 + 2 = 5 units */
    NSString *s = [NSString stringWithString:m];
    ASSERT_EQ(s.length, 125000);
    clock_t start = clock();
    unsigned long sum = 0;
    for (NSUInteger i = 0; i < s.length; i++) sum += [s characterAtIndex:i];
    for (NSUInteger i = s.length; i > 0; i--) sum += [s characterAtIndex:i - 1];
    for (NSUInteger i = 0; i < s.length; i += 7) sum += [s characterAtIndex:i];
    double seconds = (double)(clock() - start) / CLOCKS_PER_SEC;
    unsigned long once = 0x61u + 0xE9u + 0x65E5u + 0xD83Du + 0xDE00u;
    unsigned long expected = 2 * 25000ul * once;
    for (NSUInteger i = 0; i < 125000; i += 7) {
        static const unsigned short unitsOf[5] = { 0x61, 0xE9, 0x65E5, 0xD83D, 0xDE00 };
        expected += unitsOf[i % 5];
    }
    ASSERT_TRUE(sum == expected);
    fprintf(stderr, "  3 passes over 125000 units: %.3f s\n", seconds);
    ASSERT_TRUE(seconds < 1.0);
    /* ranges and searches on it */
    ASSERT_TRUE(range_is([s rangeOfString:@"\U0001F600a"], 3, 3));
    NSString *tail = [s substringFromIndex:124990];
    ASSERT_EQ(tail.length, 10);
    ASSERT_TRUE([tail hasSuffix:@"\U0001F600"]);
    start = clock();
    for (int i = 0; i < 2000; i++) {
        NSRange r = [s rangeOfString:@"\u65E5\U0001F600a\u00E9" ];
        if (r.location != 2) { ASSERT_TRUE(NO); }
    }
    for (NSUInteger i = 0; i < 20000; i++) (void)[s substringWithRange:NSMakeRange(i * 5 + 1, 3)];
    seconds = (double)(clock() - start) / CLOCKS_PER_SEC;
    fprintf(stderr, "  2000 searches and 20000 substrings: %.3f s\n", seconds);
    /* a few hundredths of a second: a search reads no further than its match. Reading the whole text for each of them
       takes one to four seconds */
    ASSERT_TRUE(seconds < 0.5);
}

typedef struct {
    __unsafe_unretained NSString *string;
    unsigned long sum;
} Share16;

static void *share16_body(void *arg) {
    Share16 *share = (Share16 *)arg;
    @autoreleasepool {
        NSString *string = share->string;
        NSUInteger n = string.length;
        unsigned long sum = 0;
        for (NSUInteger i = 0; i < n; i++) sum += [string characterAtIndex:i];
        for (NSUInteger i = n; i > 0; i -= (i > 3 ? 3 : i)) sum += [string characterAtIndex:i - 1];
        share->sum = sum;
    }
    return NULL;
}

/* several threads index one immutable string which has no index yet: the index is built once (or by several and
   one wins), all of them see correct characters */
static void test_string16_threads_share_an_immutable_string(void) {
    enum { THREADS = 8 };
    for (int round = 0; round < 20; round++) {
        NSMutableString *m = [NSMutableString string];
        for (int i = 0; i < 2000; i++) [m appendString:@"x\u00E9\U0001F600"];
        NSString *s = [NSString stringWithString:m];
        Share16 shares[THREADS];
        pthread_t threads[THREADS];
        for (int i = 0; i < THREADS; i++) {
            shares[i].string = s;
            shares[i].sum = 0;
        }
        int started = 0;
        for (int i = 0; i < THREADS; i++) {
            if (pthread_create(&threads[i], NULL, share16_body, &shares[i]) != 0) break;
            started++;
        }
        for (int i = 0; i < started; i++) pthread_join(threads[i], NULL);
        ASSERT_EQ(started, THREADS);
        for (int i = 1; i < THREADS; i++) ASSERT_TRUE(shares[i].sum == shares[0].sum);
        ASSERT_TRUE(shares[0].sum != 0);
    }
}

void run_string16_tests(void) {
    RUN_TEST(test_string16_lengths_of_scripts);
    RUN_TEST(test_string16_character_at_index);
    RUN_TEST(test_string16_range_of_string);
    RUN_TEST(test_string16_substrings);
    RUN_TEST(test_string16_mutable_string);
    RUN_TEST(test_string16_scanner);
    RUN_TEST(test_string16_composed_character_sequences);
    RUN_TEST(test_string16_characters_and_surrogates);
    RUN_TEST(test_string16_invalid_utf8_is_sanitized);
    RUN_TEST(test_string16_compare_hash_equal);
    RUN_TEST(test_string16_encodings);
    RUN_TEST(test_string16_single_byte_and_unknown_encodings);
    RUN_TEST(test_string16_code_pages);
    RUN_TEST(test_string16_utf32);
    RUN_TEST(test_string16_other_operations);
    RUN_TEST(test_string16_json_and_file_urls_keep_characters);
    RUN_TEST(test_string16_constants_and_copies);
    RUN_TEST(test_string16_long_string_loops_are_fast);
    RUN_TEST(test_string16_threads_share_an_immutable_string);
}
