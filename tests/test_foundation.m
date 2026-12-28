/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "test_harness.h"
#include "comma_locale.h"
#include <errno.h>
#include <locale.h>
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef _WIN32
#include <io.h> /* chmod */
#include <process.h>
#else
#include <sys/wait.h>
#endif

@interface TestCodedTrack : NSObject <NSSecureCoding>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger trackIndex;
@property (nonatomic, assign) double duration;
@property (nonatomic, strong) NSData *rawTag;
@end

@implementation TestCodedTrack

+ (BOOL)supportsSecureCoding { return YES; }

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.title forKey:@"title"];
    [coder encodeInteger:self.trackIndex forKey:@"trackIndex"];
    [coder encodeDouble:self.duration forKey:@"duration"];
    [coder encodeObject:self.rawTag forKey:@"rawTag"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) {
        _title = [coder decodeObjectOfClass:[NSString class] forKey:@"title"];
        _trackIndex = [coder decodeIntegerForKey:@"trackIndex"];
        _duration = [coder decodeDoubleForKey:@"duration"];
        _rawTag = [coder decodeObjectOfClass:[NSData class] forKey:@"rawTag"];
    }
    return self;
}

@end

@interface TestNotifObserver : NSObject
@property (nonatomic, assign) int count;
@property (nonatomic, copy) NSString *lastName;
@property (nonatomic, copy) NSString *lastPayload;
- (void)onNotify:(NSNotification *)n;
@end

@implementation TestNotifObserver
- (void)onNotify:(NSNotification *)n {
    self.count++;
    self.lastName = n.name;
    self.lastPayload = n.userInfo[@"msg"];
}
@end

@interface TestUndoTarget : NSObject
@property (nonatomic, assign) NSInteger value;
- (void)applyValue:(NSNumber *)n;
@end

@implementation TestUndoTarget
- (void)applyValue:(NSNumber *)n {
    self.value = [n integerValue];
}
@end

static void test_nsobject_basics(void) {
    NSObject *a = [[NSObject alloc] init];
    NSObject *b = [[NSObject alloc] init];

    ASSERT_TRUE(a != nil);
    ASSERT_TRUE(b != nil);
    ASSERT_TRUE([a self] == a);
    ASSERT_TRUE([a isEqual:a]);
    ASSERT_TRUE(![a isEqual:b]);
    ASSERT_TRUE([a class] == [NSObject class]);
}

@interface PerformTarget : NSObject
@property (nonatomic, strong) id last;
@end
@implementation PerformTarget
- (id)takeObject:(id)object {
    self.last = object;
    return object;
}
- (Class)takeClass:(id)object {
    self.last = object;
    return [NSString class];
}
+ (id)takeForClass:(id)object { return object; }
@end

/* What a void method or one which returns a number may leave in the register of the result: here the argument */
static void *leave_argument(id self, SEL _cmd, id object) {
    (void)_cmd;
    ((PerformTarget *)self).last = object;
    return (__bridge void *)object;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks" /* selectors made at run time */
/* performSelector: returns the object of a method which returns one, and nil for any other: the leftover in the
   register is not retained. (Apple's returns the leftover: its documentation says not to use the result of such a
   method.) */
static void test_perform_selector_result(void) {
    Class cls = [PerformTarget class];
    ASSERT_TRUE(class_addMethod(cls, sel_registerName("leaveVoid:"), (IMP)(void *)leave_argument, "v24@0:8@16"));
    ASSERT_TRUE(class_addMethod(cls, sel_registerName("leaveOneway:"), (IMP)(void *)leave_argument, "Vv24@0:8@16"));
    ASSERT_TRUE(class_addMethod(cls, sel_registerName("leaveInteger:"), (IMP)(void *)leave_argument, "q24@0:8@16"));
    ASSERT_TRUE(class_addMethod(cls, sel_registerName("leaveUnknown:"), (IMP)(void *)leave_argument, NULL));
    PerformTarget *target = [[PerformTarget alloc] init];
    const char *const without[] = { "leaveVoid:", "leaveOneway:", "leaveInteger:" };
    for (int i = 0; i < 3; i++) {
        NSObject *argument = [[NSObject alloc] init];
        id result = [target performSelector:sel_registerName(without[i]) withObject:argument];
        ASSERT_TRUE(target.last == argument); /* it was called */
#ifdef __APPLE__
        (void)result;
#else
        ASSERT_TRUE(result == nil);
#endif
    }
    NSObject *argument = [[NSObject alloc] init];
    ASSERT_TRUE([target performSelector:@selector(takeObject:) withObject:argument] == argument);
    ASSERT_TRUE([target performSelector:@selector(takeClass:) withObject:argument] == (id)[NSString class]);
    ASSERT_TRUE([target performSelector:sel_registerName("leaveUnknown:") withObject:argument] == argument);
    ASSERT_TRUE([(id)cls performSelector:@selector(takeForClass:) withObject:argument] == argument);
}
#pragma clang diagnostic pop

static void test_nsstring_tiny_literals(void) {
    NSString *empty = @"";
    NSString *one = @"A";
    NSString *ok = @"OK";
    NSString *eight = @"12345678";

    ASSERT_EQ([empty length], 0);
    ASSERT_STR_EQ([empty UTF8String], "");
    ASSERT_EQ([one length], 1);
    ASSERT_STR_EQ([one UTF8String], "A");
    ASSERT_EQ([ok length], 2);
    ASSERT_STR_EQ([ok UTF8String], "OK");
    ASSERT_EQ([eight length], 8);
    ASSERT_STR_EQ([eight UTF8String], "12345678");
}

static void test_nsstring_constant_literals(void) {
    NSString *s = @"Hello from ApeKitten";
    ASSERT_EQ([s length], 20);
    ASSERT_STR_EQ([s UTF8String], "Hello from ApeKitten");
}

static void test_nsstring_heap_strings(void) {
    NSString *s1 = [NSString stringWithUTF8String:"dynamic string"];
    ASSERT_TRUE(s1 != nil);
    ASSERT_EQ([s1 length], 14);
    ASSERT_STR_EQ([s1 UTF8String], "dynamic string");

    NSString *s2 = [[NSString alloc] initWithUTF8String:"allocated"];
    ASSERT_TRUE(s2 != nil);
    ASSERT_EQ([s2 length], 9);
    ASSERT_STR_EQ([s2 UTF8String], "allocated");
}

static void test_nsstring_operations_and_format(void) {
    NSString *fmt = [NSString stringWithFormat:@"Track %d: %@ (%.1fs)", 3, @"Intro", 12.5];
    ASSERT_STR_EQ([fmt UTF8String], "Track 3: Intro (12.5s)");
    ASSERT_TRUE([fmt hasPrefix:@"Track 3"]);
    ASSERT_TRUE([fmt hasSuffix:@"(12.5s)"]);
    ASSERT_EQ([fmt rangeOfString:@"Intro"].location, 9);

    NSString *path = [@"/music/album" stringByAppendingPathComponent:@"01.flac"];
    ASSERT_STR_EQ([path UTF8String], "/music/album/01.flac");
    ASSERT_STR_EQ([[path lastPathComponent] UTF8String], "01.flac");
    ASSERT_STR_EQ([[path pathExtension] UTF8String], "flac");
    ASSERT_STR_EQ([[path stringByDeletingLastPathComponent] UTF8String], "/music/album");
    ASSERT_STR_EQ([[path stringByDeletingPathExtension] UTF8String], "/music/album/01");

    NSArray<NSString *> *parts = [@"a,b,c" componentsSeparatedByString:@","];
    ASSERT_EQ(parts.count, 3);
    ASSERT_STR_EQ([[parts componentsJoinedByString:@"-"] UTF8String], "a-b-c");

    NSMutableString *ms = [NSMutableString string];
    [ms appendString:@"foo"];
    [ms appendFormat:@"_%d", 9];
    ASSERT_STR_EQ([ms UTF8String], "foo_9");
}

/* %p is written as on macOS on every platform: "0x", lower case digits, "0x0" for NULL (the expected values are those of
   macOS 27) */
static void test_nsstring_format_of_pointers(void) {
    void *p = (void *)(uintptr_t)0xABCDEF12u;
    ASSERT_STR_EQ(([NSString stringWithFormat:@"[%p] [%p]", p, NULL].UTF8String), "[0xabcdef12] [0x0]");
    ASSERT_STR_EQ(([NSString stringWithFormat:@"[%20p] [%-20p] [%5p] [%020p]", p, p, p, p].UTF8String),
                  "[          0xabcdef12] [0xabcdef12          ] [0xabcdef12] [0x0000000000abcdef12]");
    ASSERT_STR_EQ(([NSString stringWithFormat:@"[%8p] [%-8p] [%08p]", NULL, NULL, NULL].UTF8String),
                  "[     0x0] [0x0     ] [0x000000]");
    ASSERT_STR_EQ(([NSString stringWithFormat:@"%p %d %@", p, 7, @"x"].UTF8String), "0xabcdef12 7 x");

    NSObject *object = [[TestNotifObserver alloc] init];
    char expected[64];
    snprintf(expected, sizeof(expected), "<TestNotifObserver: 0x%llx>",
             (unsigned long long)(uintptr_t)(__bridge void *)object);
    ASSERT_STR_EQ(object.description.UTF8String, expected);
    ASSERT_STR_EQ(([NSString stringWithFormat:@"%@", object].UTF8String), expected);
}

#define ASSERT_FORMAT(expected, ...) ASSERT_STR_EQ(([NSString stringWithFormat:__VA_ARGS__].UTF8String), expected)

/* (the expected values of this and the next tests are those of macOS 27, but for %s: UTF-8 here, the system's encoding
   there) */
static void test_nsstring_format_wide_numbers(void) {
    char spaces[301], zeros[301], expected[340];
    memset(spaces, ' ', 300);
    memset(zeros, '0', 300);
    spaces[300] = zeros[300] = '\0';

    snprintf(expected, sizeof(expected), "%s7|8", spaces + 1);
    ASSERT_FORMAT(expected, @"%300d|%d", 7, 8);
    ASSERT_FORMAT(expected, @"%*d|%d", 300, 7, 8);
    snprintf(expected, sizeof(expected), "7%s|8", spaces + 1);
    ASSERT_FORMAT(expected, @"%-300d|%d", 7, 8);
    snprintf(expected, sizeof(expected), "%s7|8", zeros + 1);
    ASSERT_FORMAT(expected, @"%0300d|%d", 7, 8);
    ASSERT_FORMAT(expected, @"%.300d|%d", 7, 8);
    snprintf(expected, sizeof(expected), "0.5%s|8", zeros + 1);
    ASSERT_FORMAT(expected, @"%.300f|%d", 0.5, 8);
    snprintf(expected, sizeof(expected), "%s1.50|8", spaces + 4);
    ASSERT_FORMAT(expected, @"%300.2Lf|%d", 1.5L, 8);
    snprintf(expected, sizeof(expected), "%sx|8", spaces + 1);
    ASSERT_FORMAT(expected, @"%300c|%d", 'x', 8);
    ASSERT_FORMAT(expected, @"%300s|%d", "x", 8);
    snprintf(expected, sizeof(expected), "%s0x12|8", spaces + 4);
    ASSERT_FORMAT(expected, @"%300p|%d", (void *)(uintptr_t)0x12, 8);

    /* around the size of a buffer of 256 bytes */
    for (int width = 254; width <= 258; width++) {
        snprintf(expected, sizeof(expected), "%s7|8", spaces + 301 - width);
        ASSERT_FORMAT(expected, @"%*d|%d", width, 7, 8);
    }

    /* 10^300 has 301 digits */
    NSString *large = [NSString stringWithFormat:@"%f|%d", 1e300, 8];
    ASSERT_EQ(large.length, 310);
    ASSERT_TRUE([large hasPrefix:@"1000000000000000"]);
    ASSERT_TRUE([large hasSuffix:@".000000|8"]);
    large = [NSString stringWithFormat:@"%Lf|%d", 1e300L, 8];
    ASSERT_EQ(large.length, 310);
    ASSERT_TRUE([large hasSuffix:@".000000|8"]);

    /* a specifier which is long itself */
    ASSERT_FORMAT("00007|8", @"%00000000000000000000000000000000000000000000000000000000000000000000000000005d|%d", 7, 8);

    NSMutableString *appended = [NSMutableString stringWithString:@"s:"];
    [appended appendFormat:@"%.*s,%*d", 2, "abc", 4, 7];
    ASSERT_STR_EQ(appended.UTF8String, "s:ab,   7");
}

static void test_nsstring_format_of_strings(void) {
    static const char notTerminated[3] = { 'x', 'y', 'z' };
    ASSERT_FORMAT("ab|8", @"%.2s|%d", "abcdef", 8);
    ASSERT_FORMAT("|8", @"%.0s|%d", "abcdef", 8);
    ASSERT_FORMAT("abcdef|8", @"%.s|%d", "abcdef", 8);
    ASSERT_FORMAT("xyz|8", @"%.3s|%d", notTerminated, 8);
    ASSERT_FORMAT("       abc|abc       |       abc|", @"%10s|%-10s|%010s|", "abc", "abc", "abc");
    ASSERT_FORMAT("        ab|ab        |", @"%10.2s|%-10.2s|", "abc", "abc");
    ASSERT_FORMAT("abcdefg|abcdefg|", @"%5s|%-5s|", "abcdefg", "abcdefg");
    ASSERT_FORMAT("(null)|(null)|(null)|8", @"%s|%10s|%.2s|%d", NULL, NULL, NULL, 8);
    ASSERT_FORMAT("abc|8", @"%hs|%d", "abc", 8);
#ifndef __APPLE__
    /* UTF-8: the width counts characters, the precision bytes, and a character is not cut. (Apple's reads the bytes of
       %s in the encoding of the system, which depends on the user's language and is Mac Roman for English) */
    ASSERT_FORMAT("   \u00e9x|", @"%5s|", "\u00e9x");
    ASSERT_FORMAT("|\u00e9|\u00e9x|", @"%.1s|%.2s|%.3s|", "\u00e9x", "\u00e9x", "\u00e9x");
    ASSERT_FORMAT("|\u20ac|\u20ac", @"%.2s|%.3s|%.5s", "\u20ac\u20ac", "\u20ac\u20ac", "\u20ac\u20ac");
    ASSERT_FORMAT("|\U0001F600", @"%.3s|%.4s", "\U0001F600", "\U0001F600");
#endif

    /* %@ has neither width nor precision */
    ASSERT_FORMAT("abc|abc|abc|8", @"%6@|%-6@|%.2@|%d", @"abc", @"abc", @"abc", 8);
    ASSERT_FORMAT("(null)|42|8", @"%.3@|%5@|%d", nil, @42, 8);

    static const unichar wide[] = { 'a', 0xe9, 0x20ac, 0xd83d, 0xde00, 'z', 0 };
    static const unichar wideNotTerminated[] = { 'x', 'y', 'z' };
    ASSERT_FORMAT("a\u00e9\u20ac\U0001F600z|8", @"%S|%d", wide, 8);
    ASSERT_FORMAT("a\u00e9\u20ac\U0001F600z|8", @"%hS|%d", wide, 8);
    ASSERT_FORMAT("a\u00e9|a\u00e9\u20ac\U0001F600|", @"%.2S|%.5S|", wide, wide);
    ASSERT_FORMAT("xyz|8", @"%.3S|%d", wideNotTerminated, 8);
    ASSERT_FORMAT("    a\u00e9\u20ac\U0001F600z|a\u00e9        |", @"%10S|%-10.2S|", wide, wide);
    ASSERT_FORMAT("(null)|(null)|8", @"%S|%10S|%d", NULL, NULL, 8);

    ASSERT_FORMAT("x|    x|x    |0000x|x    |8", @"%c|%5c|%-5c|%05c|%-05c|%d", 'x', 'x', 'x', 'x', 'x', 8);
    ASSERT_FORMAT("\u00e9||8", @"%c|%c|%d", 0xe9, 0, 8);
    ASSERT_FORMAT("\u20ac|\u20ac|\u20ac|8", @"%C|%5C|%-5C|%d", 0x20ac, 0x20ac, 0x20ac, 8);
    ASSERT_FORMAT("\U0001F600|\U0001F600\U0001F600|", @"%C%C|%C%C%C%C|", 0xd83d, 0xde00, 0xd83d, 0xde00, 0xd83d, 0xde00);
#ifndef __APPLE__
    /* (macOS has the halves in the string, which then has no UTF-8 form; here a half alone cannot be stored) */
    ASSERT_FORMAT("\ufffd-\ufffd\ufffdx", @"%C-%C%C%C", 0xd83d, 0xde00, 0xd83d, 'x');
#endif
}

static void test_nsstring_format_width_and_precision_arguments(void) {
    ASSERT_FORMAT("   42|42   |42   |8", @"%*d|%*d|%-*d|%d", 5, 42, -5, 42, -5, 42, 8);
    ASSERT_FORMAT("00042|42   |8", @"%0*d|%0*d|%d", 5, 42, -5, 42, 8);
    ASSERT_FORMAT("00042|42|8", @"%.*d|%.*d|%d", 5, 42, -5, 42, 8);
    ASSERT_FORMAT("      3.14|3.141590|3.14      |8", @"%*.*f|%.*f|%-*.*f|%d", 10, 2, 3.14159, -2, 3.14159, 10, 2, 3.14159, 8);
    ASSERT_FORMAT("   x|      0x12|0x000012|8", @"%*c|%*p|%.*p|%d", 4, 'x', 10, (void *)(uintptr_t)0x12, 6,
                  (void *)(uintptr_t)0x12, 8);
    ASSERT_FORMAT("ab|abcdef||8", @"%.*s|%.*s|%.*s|%d", 2, "abcdef", -2, "abcdef", 0, "abcdef", 8);
    ASSERT_FORMAT("   abc|abc   |    ab|8", @"%*s|%-*s|%*.*s|%d", 6, "abc", 6, "abc", 6, 2, "abc", 8);
    /* a negative width pads no strings */
    ASSERT_FORMAT("abc|abc|8", @"%*s|%-*s|%d", -6, "abc", -6, "abc", 8);
    static const unichar wide[] = { 'a', 0xe9, 0x20ac, 'z', 0 };
    ASSERT_FORMAT("    a\u00e9\u20acz|a\u00e9\u20acz|a\u00e9||8", @"%*S|%*S|%.*S|%.*S|%d", 8, wide, -8, wide, 2, wide, -1, wide, 8);
    ASSERT_FORMAT("abc|abc|abc|8", @"%*@|%.*@|%*.*@|%d", 6, @"abc", 2, @"abc", -6, 2, @"abc", 8);
    ASSERT_FORMAT("x|8", @"%*C|%d", 5, 'x', 8);
}

static void test_nsstring_format_of_numbers(void) {
    ASSERT_FORMAT("   42|42   |00042|+42| 42|42   |+0042|8", @"%5d|%-5d|%05d|%+d|% d|%-05d|%+05d|%d", 42, 42, 42, 42, 42, 42,
                  42, 8);
    ASSERT_FORMAT("-0042|042|     042|042     |     042||   42|8", @"%05d|%.3d|%8.3d|%-8.3d|%08.3d|%.0d|%5.d|%d", -42, 42, 42,
                  42, 42, 0, 42, 8);
    ASSERT_FORMAT("ff|FF|0xff|0XFF|010|000000ff|0x000000ff|-3|4000000000|10", @"%x|%X|%#x|%#X|%#o|%08x|%#010x|%i|%u|%o", 255,
                  255, 255, 255, 8, 255, 255, -3, 4000000000u, 8);
    ASSERT_FORMAT("-5|-6000000000|5|6000000000|ff|ABCDEF0123|10", @"%ld|%lld|%lu|%llu|%lx|%llX|%lo", -5L, -6000000000LL, 5UL,
                  6000000000ULL, 255UL, 0xABCDEF0123ULL, 8UL);
    ASSERT_FORMAT("77|-77|ff|   77|77   |", @"%zu|%zd|%zx|%5zu|%-5zu|", (size_t)77, (ptrdiff_t)-77, (size_t)255, (size_t)77,
                  (size_t)77);
    ASSERT_FORMAT("4464|44|4464|44|2345|23", @"%hd|%hhd|%hu|%hhu|%hx|%hhx", 70000, 300, 70000, 300, 0x12345, 0x123);
    ASSERT_FORMAT("-6000000000|6000000000|-9|9|-6000000000|6000000000|8", @"%jd|%ju|%td|%tu|%qd|%qu|%d", -6000000000LL,
                  6000000000ULL, (ptrdiff_t)-9, (ptrdiff_t)9, -6000000000LL, 6000000000ULL, 8);
    ASSERT_FORMAT("-5|5|10|8", @"%D|%U|%O|%d", -5L, 5UL, 8UL, 8);

    ASSERT_FORMAT("1.500000|1.5|  1.2|1.50    |-0001.50|+1.5| 1.5|2.", @"%f|%lg|%5.1f|%-8.2f|%08.2f|%+.1f|% .1f|%#.0f", 1.5, 1.5,
                  1.25, 1.5, -1.5, 1.5, 1.5, 2.0);
    ASSERT_FORMAT("1.500000e+00|1.500000E+00|1e+10|1E-10|8", @"%e|%E|%g|%G|%d", 1.5, 1.5, 1e10, 1e-10, 8);
    ASSERT_FORMAT("inf| -inf|  inf|INF|8", @"%f|%5f|%05f|%F|%d", INFINITY, -INFINITY, INFINITY, INFINITY, 8);
    ASSERT_FORMAT("1.500000|2.250|      3.50|1.500000e+03|0.5|8", @"%Lf|%.3Lf|%10.2Lf|%Le|%Lg|%d", 1.5L, 2.25L, 3.5L, 1500.0L,
                  0.5L, 8);
    /* (how the digits are written is up to the C library) */
    ASSERT_TRUE([[NSString stringWithFormat:@"%a|%A|%La|%d", 1.5, 1.5, 1.5L, 8] hasSuffix:@"|8"]);
}

/* What is no conversion takes no argument */
static void test_nsstring_format_of_other_text(void) {
    int untouched = 5;
    ASSERT_FORMAT("100%|5%|-5%|8", @"100%%|%5%|%-5%|%d", 8);
    ASSERT_FORMAT("abck|8", @"abc%k|%d", 8);
    ASSERT_FORMAT("abc5!x|8", @"abc%5!x|%d", 8);
    ASSERT_FORMAT("m|8", @"%m|%d", 8);
    ASSERT_FORMAT("abc", @"abc%");
    ASSERT_FORMAT("abc", @"abc%5");
    ASSERT_FORMAT("abc", @"abc%-5.3l");
    ASSERT_FORMAT("|8", @"%n|%d", &untouched, 8);
    ASSERT_EQ(untouched, 5);
    ASSERT_FORMAT("1 x\u20ac 2", @"%d %s\u20ac %d", 1, "x", 2);
    ASSERT_FORMAT("", @"");
}

static void test_sort_comparator_magnitude_and_stability(void) {
    /* Comparators that return strcmp-style values of any magnitude, not only -1/0/1. */
    NSArray *words = @[ @"pear", @"Apple", @"zebra", @"banana", @"apple", @"Zebra", @"cherry" ];
    NSComparator ci = ^NSComparisonResult(NSString *x, NSString *y) {
        return (NSComparisonResult)strcasecmp([x UTF8String], [y UTF8String]);
    };
    NSArray *sorted = [words sortedArrayUsingComparator:ci];
    const char *expect[] = { "Apple", "apple", "banana", "cherry", "pear", "zebra", "Zebra" };
    for (NSUInteger i = 0; i < 7; i++) {
        ASSERT_STR_EQ([sorted[i] UTF8String], expect[i]);   /* equal keys keep input order: stable */
    }

    NSArray *nums = @[ @30, @10, @20, @10, @-5 ];
    NSArray *down = [nums sortedArrayUsingComparator:^NSComparisonResult(NSNumber *x, NSNumber *y) {
        return (NSComparisonResult)([y intValue] - [x intValue]);   /* large negative/positive */
    }];
    ASSERT_EQ([down[0] intValue], 30);
    ASSERT_EQ([down[1] intValue], 20);
    ASSERT_EQ([down[2] intValue], 10);
    ASSERT_EQ([down[3] intValue], 10);
    ASSERT_EQ([down[4] intValue], -5);

    NSMutableArray *m = [NSMutableArray arrayWithArray:words];
    [m sortUsingComparator:ci];
    for (NSUInteger i = 0; i < 7; i++) {
        ASSERT_STR_EQ([m[i] UTF8String], expect[i]);
    }
}

/* Every length up to 70 and a long one, many equal keys: in order, equal ones as they were, the source untouched. The
   number of comparisons grows with n log n: a long list does not take seconds. */
static void test_sort_of_any_length_is_stable_and_quick(void) {
    for (int n = 0; n <= 4000; n = n == 70 ? 4000 : n + 1) {
        NSMutableArray *source = [NSMutableArray array];
        for (int i = 0; i < n; i++) [source addObject:@[ @((i * 7919) % 13), @(i) ]];
        __block long calls = 0;
        NSArray *sorted = [source sortedArrayUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) {
            calls++;
            return (NSComparisonResult)(100 * ([x[0] intValue] - [y[0] intValue]));
        }];
        ASSERT_EQ(sorted.count, n);
        for (int i = 0; i < n; i++) ASSERT_EQ([source[(NSUInteger)i][1] intValue], i);
        for (int i = 1; i < n; i++) {
            NSArray *before = sorted[(NSUInteger)i - 1], *after = sorted[(NSUInteger)i];
            int step = [after[0] intValue] - [before[0] intValue];
            ASSERT_TRUE(step > 0 || (step == 0 && [after[1] intValue] > [before[1] intValue]));
        }
        int levels = 0;
        while ((1 << levels) < n) levels++;
        ASSERT_TRUE(calls <= (long)n * (levels + 1));
    }
}

static void test_collections_and_indexset(void) {
    NSMutableArray *arr = [NSMutableArray array];
    [arr addObject:@"c"];
    [arr addObject:@"a"];
    [arr addObject:@"b"];
    NSArray *sorted = [arr sortedArrayUsingComparator:^NSComparisonResult(NSString *x, NSString *y) {
        return [x compare:y];
    }];
    ASSERT_STR_EQ([sorted[0] UTF8String], "a");
    ASSERT_STR_EQ([sorted[1] UTF8String], "b");
    ASSERT_STR_EQ([sorted[2] UTF8String], "c");

    NSDictionary *dict = @{ @"name": @"ApeKitten", @"tracks": @(42), @"pi": @3.14 };
    ASSERT_STR_EQ([dict[@"name"] UTF8String], "ApeKitten");
    ASSERT_EQ([dict[@"tracks"] integerValue], 42);
    ASSERT_DOUBLE_EQ([dict[@"pi"] doubleValue], 3.14, 1e-6);

    NSMutableIndexSet *iset = [NSMutableIndexSet indexSet];
    [iset addIndex:5];
    [iset addIndexesInRange:NSMakeRange(1, 3)];
    ASSERT_EQ(iset.count, 4);
    ASSERT_EQ(iset.firstIndex, 1);
    ASSERT_EQ(iset.lastIndex, 5);
    ASSERT_TRUE([iset containsIndex:2]);
    ASSERT_TRUE(![iset containsIndex:4]);
    ASSERT_EQ([iset indexGreaterThanIndex:3], 5);
}

static void test_notifications_json_and_undo(void) {
    TestNotifObserver *obs = [[TestNotifObserver alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:obs
                                             selector:@selector(onNotify:)
                                                 name:@"TrackChanged"
                                               object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"TrackChanged"
                                                        object:nil
                                                      userInfo:@{ @"msg": @"playing" }];
    ASSERT_EQ(obs.count, 1);
    ASSERT_STR_EQ([obs.lastName UTF8String], "TrackChanged");
    ASSERT_STR_EQ([obs.lastPayload UTF8String], "playing");
    [[NSNotificationCenter defaultCenter] removeObserver:obs];

    NSDictionary *orig = @{ @"k": @"v", @"arr": @[ @(1), @(2) ] };
    NSData *json = [NSJSONSerialization dataWithJSONObject:orig options:0 error:nil];
    ASSERT_TRUE(json != nil && json.length > 0);
    NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    ASSERT_STR_EQ([parsed[@"k"] UTF8String], "v");
    ASSERT_EQ([(NSArray *)parsed[@"arr"] count], 2);

    NSUndoManager *undo = [[NSUndoManager alloc] init];
    TestUndoTarget *ut = [[TestUndoTarget alloc] init];
    ut.value = 10;
    [undo registerUndoWithTarget:ut selector:@selector(applyValue:) object:@(5)];
    [undo setActionName:@"Change Value"];
    ASSERT_TRUE(undo.canUndo);
    ASSERT_STR_EQ([undo.undoActionName UTF8String], "Change Value");
    [undo undo];
    ASSERT_EQ(ut.value, 5);
}

static void test_keyed_archiver_roundtrip(void) {
    /* 1. Dictionary roundtrip (like the description of a window's layout) */
    NSDictionary *widgetDict = @{ @"type": @"splitter", @"ratio": @0.35, @"children": @[ @"list", @"picture" ] };
    NSData *dictData = [NSKeyedArchiver archivedDataWithRootObject:widgetDict];
    ASSERT_TRUE(dictData != nil && dictData.length > 0);
    NSDictionary *restoredDict = [NSKeyedUnarchiver unarchiveObjectWithData:dictData];
    ASSERT_TRUE([restoredDict isKindOfClass:[NSDictionary class]]);
    ASSERT_STR_EQ([restoredDict[@"type"] UTF8String], "splitter");
    ASSERT_DOUBLE_EQ([restoredDict[@"ratio"] doubleValue], 0.35, 1e-6);
    ASSERT_EQ([(NSArray *)restoredDict[@"children"] count], 2);

    /* 2. Custom NSSecureCoding object roundtrip (like a pasteboard serializer for list items) */
    TestCodedTrack *t = [[TestCodedTrack alloc] init];
    t.title = @"Bohemian Rhapsody";
    t.trackIndex = 7;
    t.duration = 354.5;
    const uint8_t bytes[4] = { 0xDE, 0xAD, 0xBE, 0xEF };
    t.rawTag = [NSData dataWithBytes:bytes length:4];

    NSError *err = nil;
    NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:t requiringSecureCoding:YES error:&err];
    ASSERT_TRUE(archived != nil && err == nil);

    TestCodedTrack *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:[TestCodedTrack class]
                                                                fromData:archived
                                                                   error:&err];
    ASSERT_TRUE(decoded != nil && err == nil);
    ASSERT_STR_EQ([decoded.title UTF8String], "Bohemian Rhapsody");
    ASSERT_EQ(decoded.trackIndex, 7);
    ASSERT_DOUBLE_EQ(decoded.duration, 354.5, 1e-6);
    ASSERT_EQ(decoded.rawTag.length, 4);
    ASSERT_EQ(((const uint8_t *)decoded.rawTag.bytes)[0], 0xDE);
    ASSERT_EQ(((const uint8_t *)decoded.rawTag.bytes)[3], 0xEF);
}

/* A class which names another class than the one it archived (a blob of data, decoded "as an array") */
@interface TestWrongClassCoded : NSObject <NSSecureCoding>
@property (nonatomic, strong) NSData *blob;
@end

@implementation TestWrongClassCoded
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.blob forKey:@"blob"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) _blob = [coder decodeObjectOfClass:[NSArray class] forKey:@"blob"];
    return self;
}
@end

/* Only an unarchiver which requires secure coding checks the class: unarchiveObjectWithData: does not (the pasteboard
   reads a program's class so), unarchivedObjectOfClass:fromData:error: does. An object of another class fails the whole
   archive, but strings, numbers and data are let through whatever class is asked for, as on macOS (measured). */
static void test_keyed_archiver_secure_class_check(void) {
    TestWrongClassCoded *c = [[TestWrongClassCoded alloc] init];
    c.blob = [NSData dataWithBytes:"abc" length:3];
    NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:c requiringSecureCoding:NO error:nil];
    ASSERT_TRUE(archived != nil);

    TestWrongClassCoded *loose = [NSKeyedUnarchiver unarchiveObjectWithData:archived];
    ASSERT_TRUE(loose != nil);
    ASSERT_EQ(loose.blob.length, 3);

    NSError *error = nil;
    TestWrongClassCoded *strict = [NSKeyedUnarchiver unarchivedObjectOfClass:[TestWrongClassCoded class]
                                                                    fromData:archived
                                                                       error:&error];
    ASSERT_TRUE(strict != nil && error == nil);
    ASSERT_EQ(strict.blob.length, 3);

    c.blob = (id)[NSURL URLWithString:@"http://h.com/x"];
    NSData *address = [NSKeyedArchiver archivedDataWithRootObject:c requiringSecureCoding:NO error:nil];
    loose = [NSKeyedUnarchiver unarchiveObjectWithData:address];
    ASSERT_TRUE([loose.blob isKindOfClass:[NSURL class]]);
    strict = [NSKeyedUnarchiver unarchivedObjectOfClass:[TestWrongClassCoded class] fromData:address error:&error];
    ASSERT_TRUE(strict == nil);
    ASSERT_STR_EQ(error.domain.UTF8String, "NSCocoaErrorDomain");
    ASSERT_EQ(error.code, 4864);

    /* and the strict one does not leave the setting behind, nor its failure */
    loose = [NSKeyedUnarchiver unarchiveObjectWithData:archived];
    ASSERT_EQ(loose.blob.length, 3);
    strict = [NSKeyedUnarchiver unarchivedObjectOfClass:[TestWrongClassCoded class] fromData:archived error:NULL];
    ASSERT_EQ(strict.blob.length, 3);
}

/* What unarchivedObjectOfClass:fromData:error: makes of `root` when `cls` is asked for: 1 an object of the class, 2 another
   object, 0 nil with the error for a wrong class, -1 anything else */
static int unarchived_as(id root, Class cls) {
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:root requiringSecureCoding:YES error:NULL];
    NSError *error = nil;
    id result = [NSKeyedUnarchiver unarchivedObjectOfClass:cls fromData:data error:&error];
    if (!result) return error.code == 4864 && [error.domain isEqualToString:NSCocoaErrorDomain] ? 0 : -1;
    if (error || ![result isEqual:root]) return -1;
    return [result isKindOfClass:cls] ? 1 : 2;
}

/* The root object is checked like the objects in it (measured on macOS): strings, numbers and data come out whatever class
   was asked for, but not mutable ones, and nothing else does */
static void test_keyed_archiver_class_of_the_root(void) {
    NSArray *classes = @[ [NSArray class], [NSDictionary class], [NSURL class], [TestCodedTrack class] ];
    NSString *text = @"a text", *mutableText = [NSMutableString stringWithString:@"a longer text which can change"];
    NSData *data = [NSData dataWithBytes:"abc" length:3], *mutableData = [NSMutableData dataWithBytes:"abcd" length:4];
    for (Class cls in classes) {
        for (id root in @[ text, @"", @5, @1.5, @YES, data, [NSData data] ]) ASSERT_EQ(unarchived_as(root, cls), 2);
        ASSERT_EQ(unarchived_as(mutableText, cls), 0);
        ASSERT_EQ(unarchived_as(mutableData, cls), 0);
        ASSERT_EQ(unarchived_as(@[ @"x" ], cls), cls == [NSArray class]);
        ASSERT_EQ(unarchived_as(@{ @"k" : @"v" }, cls), cls == [NSDictionary class]);
        ASSERT_EQ(unarchived_as([NSURL URLWithString:@"http://h.com/x"], cls), cls == [NSURL class]);
    }
    TestWrongClassCoded *object = [[TestWrongClassCoded alloc] init];
    NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:NULL];
    for (Class cls in classes) {
        NSError *error = nil;
        ASSERT_TRUE([NSKeyedUnarchiver unarchivedObjectOfClass:cls fromData:archived error:&error] == nil);
        ASSERT_EQ(error.code, 4864);
    }
    ASSERT_EQ(unarchived_as(text, [NSString class]), 1);
    ASSERT_EQ(unarchived_as(text, [NSNumber class]), 2);
    ASSERT_EQ(unarchived_as(@5, [NSString class]), 2);
    ASSERT_EQ(unarchived_as(data, [NSString class]), 2);

    /* what was mutable is mutable again */
    ASSERT_EQ(unarchived_as(mutableText, [NSString class]), 1);
    ASSERT_EQ(unarchived_as(mutableText, [NSMutableString class]), 1);
    ASSERT_EQ(unarchived_as(mutableText, [NSData class]), 0);
    ASSERT_EQ(unarchived_as(mutableData, [NSData class]), 1);
    ASSERT_EQ(unarchived_as(mutableData, [NSMutableData class]), 1);
    ASSERT_EQ(unarchived_as(mutableData, [NSString class]), 0);

    /* mutable data in an object fails it too */
    object.blob = mutableData;
    archived = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:NO error:NULL];
    NSError *error = nil;
    ASSERT_TRUE([NSKeyedUnarchiver unarchivedObjectOfClass:[TestWrongClassCoded class] fromData:archived error:&error] == nil);
    ASSERT_EQ(error.code, 4864);
    TestWrongClassCoded *loose = [NSKeyedUnarchiver unarchiveObjectWithData:archived];
    ASSERT_TRUE([loose.blob isEqualToData:mutableData]);
}

static NSUserDefaults *defaults_of(NSString *suite) {
    return [[NSUserDefaults alloc] initWithSuiteName:suite];
}

#ifndef __APPLE__
/* (the files are ApeKitten's own; those of macOS belong to a process of the system) */
static NSString *defaults_file(NSString *suite) {
    return [NSString stringWithFormat:@"%s/config/apekitten/%@.json", cr_test_scratch_dir(), suite];
}

/* What is on the disk */
static NSDictionary *saved_defaults(NSString *suite) {
    NSData *data = [NSData dataWithContentsOfFile:defaults_file(suite)];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}
#endif

static void test_user_defaults_persistence(void) {
    NSString *suite = @"apekitten_test_suite_persist";
    NSUserDefaults *ud1 = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [ud1 registerDefaults:@{ @"fallbackKey": @"defaultVal" }];
    ASSERT_STR_EQ([[ud1 stringForKey:@"fallbackKey"] UTF8String], "defaultVal");

    [ud1 setObject:@"hello" forKey:@"strKey"];
    [ud1 setInteger:42 forKey:@"intKey"];
    [ud1 setBool:YES forKey:@"boolKey"];
    [ud1 setDouble:3.5 forKey:@"dblKey"];
    ASSERT_TRUE([ud1 synchronize]);

#ifndef __APPLE__
    NSDictionary *saved = saved_defaults(suite);
    ASSERT_TRUE([saved isEqual:@{ @"strKey" : @"hello", @"intKey" : @42, @"boolKey" : @YES, @"dblKey" : @3.5 }]);
#endif
    NSUserDefaults *ud2 = [[NSUserDefaults alloc] initWithSuiteName:suite];
    ASSERT_STR_EQ([[ud2 stringForKey:@"strKey"] UTF8String], "hello");
    ASSERT_EQ([ud2 integerForKey:@"intKey"], 42);
    ASSERT_TRUE([ud2 boolForKey:@"boolKey"]);
    ASSERT_DOUBLE_EQ([ud2 doubleForKey:@"dblKey"], 3.5, 0.001);

    /* Clean up */
    [ud2 removeObjectForKey:@"strKey"];
    ASSERT_TRUE([ud2 stringForKey:@"strKey"] == nil);
    [ud2 synchronize];
}

/* Two objects for one suite have the same values at once, saved or not; those of another suite are others. What is
   registered through any object is there in all of them. (measured on macOS) */
static void test_user_defaults_objects_of_a_suite_share_their_values(void) {
    NSString *suite = @"shared-values";
    NSUserDefaults *a = defaults_of(suite), *b = defaults_of(suite), *other = defaults_of(@"shared-values-other");
    [a setObject:@"by a" forKey:@"key"];
    ASSERT_STR_EQ([b stringForKey:@"key"].UTF8String, "by a");
    [b setObject:@"by b" forKey:@"key"];
    ASSERT_STR_EQ([a stringForKey:@"key"].UTF8String, "by b");
    ASSERT_STR_EQ([defaults_of(suite) stringForKey:@"key"].UTF8String, "by b");
    ASSERT_TRUE([other objectForKey:@"key"] == nil);
    [b removeObjectForKey:@"key"];
    ASSERT_TRUE([a objectForKey:@"key"] == nil);
    ASSERT_TRUE([defaults_of(suite) objectForKey:@"key"] == nil);
    @autoreleasepool { /* (an object may go before its changes are saved) */
        [defaults_of(suite) setInteger:7 forKey:@"gone"];
    }
    ASSERT_EQ([a integerForKey:@"gone"], 7);

    [a registerDefaults:@{ @"shared-values-registered" : @"registered" }];
    for (NSUserDefaults *defaults in @[ a, b, defaults_of(suite), other, [NSUserDefaults standardUserDefaults] ]) {
        ASSERT_STR_EQ([defaults stringForKey:@"shared-values-registered"].UTF8String, "registered");
    }
    [b setObject:@"set" forKey:@"shared-values-registered"];
    ASSERT_STR_EQ([a stringForKey:@"shared-values-registered"].UTF8String, "set");
    ASSERT_STR_EQ([other stringForKey:@"shared-values-registered"].UTF8String, "registered");
    [a removeObjectForKey:@"shared-values-registered"];
    ASSERT_STR_EQ([b stringForKey:@"shared-values-registered"].UTF8String, "registered");
}

#ifndef __APPLE__
/* Nobody calls -synchronize: the changes are on the disk soon, those which come together at once */
static void test_user_defaults_save_by_themselves(void) {
    NSString *suite = @"saves-by-itself";
    double start = [NSDate date].timeIntervalSince1970;
    @autoreleasepool { /* (the object may go before its changes are saved) */
        NSUserDefaults *defaults = defaults_of(suite);
        for (int i = 0; i < 200; i++) [defaults setInteger:i forKey:[NSString stringWithFormat:@"key%d", i % 20]];
    }
    BOOL early = [[NSFileManager defaultManager] fileExistsAtPath:defaults_file(suite)];
    if ([NSDate date].timeIntervalSince1970 - start < 0.4) ASSERT_TRUE(!early);
    NSInteger last = 0;
    for (int i = 0; i < 100 && last != 199; i++) {
        usleep(50000);
        last = [saved_defaults(suite)[@"key19"] integerValue];
    }
    ASSERT_EQ(last, 199);
    ASSERT_EQ([saved_defaults(suite)[@"key0"] integerValue], 180);
}

/* Another program saves while this one has changes of its own: neither undoes the other's */
static void test_user_defaults_keep_the_changes_of_others(void) {
    NSString *suite = @"two-programs";
    NSUserDefaults *defaults = defaults_of(suite);
    [defaults setObject:@"old" forKey:@"both"];
    [defaults setObject:@"old" forKey:@"removed"];
    ASSERT_TRUE([defaults synchronize]);
    [defaults setObject:@"here" forKey:@"fromHere"];
    /* what the other program does: "removed" is gone, "both" is another one */
    NSData *theirs = [NSJSONSerialization dataWithJSONObject:@{ @"fromThere" : @"there", @"both" : @"there" } options:0 error:NULL];
    ASSERT_TRUE([theirs writeToFile:defaults_file(suite) atomically:YES]);
    ASSERT_STR_EQ([defaults stringForKey:@"both"].UTF8String, "old");
    ASSERT_TRUE([defaults synchronize]);
    NSDictionary *all = @{ @"fromHere" : @"here", @"fromThere" : @"there", @"both" : @"there" };
    ASSERT_TRUE([saved_defaults(suite) isEqual:all]);
    ASSERT_STR_EQ([defaults stringForKey:@"both"].UTF8String, "there"); /* sees what the other saved */
    ASSERT_STR_EQ([defaults stringForKey:@"fromThere"].UTF8String, "there");
    ASSERT_TRUE([defaults objectForKey:@"removed"] == nil);

    /* a new object reads the file again: all objects see what is in it, and a change which is not saved stays */
    [defaults setObject:@"not saved" forKey:@"fromHere"];
    theirs = [NSJSONSerialization dataWithJSONObject:@{ @"fromHere" : @"there", @"both" : @"later" } options:0 error:NULL];
    ASSERT_TRUE([theirs writeToFile:defaults_file(suite) atomically:YES]);
    NSUserDefaults *another = defaults_of(suite);
    for (NSUserDefaults *each in @[ defaults, another ]) {
        ASSERT_STR_EQ([each stringForKey:@"both"].UTF8String, "later");
        ASSERT_STR_EQ([each stringForKey:@"fromHere"].UTF8String, "not saved");
        ASSERT_TRUE([each objectForKey:@"fromThere"] == nil);
    }
}
#endif

/* A value belongs to the defaults once it is set, and one which cannot be saved does not keep the others from it. (The
   files here are JSON, which has no dates and no NaN; the property lists of macOS have both) */
static void test_user_defaults_values(void) {
    NSString *suite = @"values";
    NSUserDefaults *defaults = defaults_of(suite);
    NSMutableArray *array = [NSMutableArray arrayWithObject:@1.5];
    [defaults setObject:array forKey:@"array"];
    [array addObject:@2];
    ASSERT_EQ([defaults arrayForKey:@"array"].count, 1);
    [defaults setObject:@"saved before" forKey:@"date"];
    ASSERT_TRUE([defaults synchronize]);
    NSDate *date = [NSDate date];
    [defaults setObject:date forKey:@"date"];
    [defaults setDouble:NAN forKey:@"nan"];
    [defaults setObject:@{ @"list" : @[ @"x", @{ @"y" : @YES } ] } forKey:@"nested"];
    ASSERT_TRUE([defaults synchronize]);
    ASSERT_TRUE([defaults objectForKey:@"date"] == date);
    NSUserDefaults *again = defaults_of(suite);
    ASSERT_TRUE([[again objectForKey:@"date"] isEqual:date]);
    ASSERT_TRUE(isnan([again doubleForKey:@"nan"]));
#ifndef __APPLE__
    NSDictionary *nested = @{ @"list" : @[ @"x", @{ @"y" : @YES } ] };
    ASSERT_TRUE([saved_defaults(suite) isEqual:@{ @"array" : @[ @1.5 ], @"nested" : nested }]);
#endif
    ASSERT_DOUBLE_EQ([[again arrayForKey:@"array"][0] doubleValue], 1.5, 0.0);
    ASSERT_TRUE([[again dictionaryForKey:@"nested"] isEqual:@{ @"list" : @[ @"x", @{ @"y" : @YES } ] }]);
}

#ifndef __APPLE__
/* A file which holds something else is made again; a place where none can be written keeps the changes for later */
static void test_user_defaults_files_which_fail(void) {
    NSString *suite = @"broken";
    NSUserDefaults *defaults = defaults_of(suite);
    [defaults setObject:@"kept" forKey:@"before"];
    ASSERT_TRUE([defaults synchronize]);
    NSString *path = defaults_file(suite);
    ASSERT_TRUE([[@"{\"before\":\"ke" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO]);
    ASSERT_STR_EQ([defaults_of(suite) stringForKey:@"before"].UTF8String, "kept"); /* (this process still knows it) */
    [defaults setObject:@"new" forKey:@"after"];
    ASSERT_TRUE([defaults synchronize]);
    ASSERT_TRUE([saved_defaults(suite) isEqual:@{ @"before" : @"kept", @"after" : @"new" }]);

    NSFileManager *files = [NSFileManager defaultManager];
    ASSERT_TRUE([files removeItemAtPath:path error:NULL]);
    ASSERT_TRUE([files createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL]);
    [defaults setObject:@"later" forKey:@"after"];
    ASSERT_TRUE(![defaults synchronize]);
    ASSERT_STR_EQ([defaults stringForKey:@"after"].UTF8String, "later");
    ASSERT_TRUE([files removeItemAtPath:path error:NULL]);
    ASSERT_TRUE([defaults synchronize]);
    ASSERT_TRUE([saved_defaults(suite) isEqual:@{ @"before" : @"kept", @"after" : @"later" }]);
}
#endif

#define DEFAULTS_PROCESSES 3
#define DEFAULTS_KEYS 20

/* A process of its own: saves its keys one at a time, then ends with a change it did not save */
int run_defaults_scenario(const char *number) {
    NSUserDefaults *defaults = defaults_of(@"processes");
    for (int i = 0; i < DEFAULTS_KEYS; i++) {
        [defaults setInteger:i + 1 forKey:[NSString stringWithFormat:@"p%s-%d", number, i]];
        if (![defaults synchronize]) return 1;
    }
    [defaults setInteger:1 forKey:[NSString stringWithFormat:@"p%s-end", number]];
    return 0;
}

extern char *_CRPlatformExecutablePath(void);

/* Several processes save at the same time, and end without saving their last change: every value is there */
static void test_user_defaults_of_several_processes(void) {
    char *program = _CRPlatformExecutablePath();
    ASSERT_TRUE(program != NULL);
    intptr_t processes[DEFAULTS_PROCESSES];
    for (int i = 0; i < DEFAULTS_PROCESSES; i++) {
        char argument[64];
        snprintf(argument, sizeof(argument), "--defaults-scenario=%d", i);
#ifdef _WIN32
        processes[i] = _spawnl(_P_NOWAIT, program, "tests", argument, NULL);
#else
        processes[i] = fork();
        if (processes[i] == 0) {
            execl(program, program, argument, (char *)NULL);
            _exit(127);
        }
#endif
    }
    int failed = 0;
    for (int i = 0; i < DEFAULTS_PROCESSES; i++) {
        int status = -1;
#ifdef _WIN32
        if (processes[i] == -1 || _cwait(&status, processes[i], 0) == -1) status = -1;
#else
        if (processes[i] < 0 || waitpid((pid_t)processes[i], &status, 0) < 0) status = -1;
#endif
        if (status != 0) failed++;
    }
    free(program);
    ASSERT_EQ(failed, 0);
    NSUserDefaults *defaults = defaults_of(@"processes");
    int missing = 0;
    for (int p = 0; p < DEFAULTS_PROCESSES; p++) {
        for (int i = 0; i < DEFAULTS_KEYS; i++) {
            if ([defaults integerForKey:[NSString stringWithFormat:@"p%d-%d", p, i]] != i + 1) missing++;
        }
    }
    ASSERT_EQ(missing, 0);
    for (int p = 0; p < DEFAULTS_PROCESSES; p++) {
        NSString *key = [NSString stringWithFormat:@"p%d-end", p];
        ASSERT_EQ([defaults integerForKey:key], 1);
    }
}

/* Only decimal numbers are numbers (the expected values are those of macOS): "0x10" is a 0 before an "x", "inf" and "nan"
   are none. A formatter takes no plus sign either, and nothing which is too large. */
static void test_only_decimal_numbers_are_read(void) {
    static const struct {
        const char *text;
        double value;   /* doubleValue and what the scanner reads */
        int length;     /* what the scanner takes, -1 when there is no number */
        BOOL formatter; /* whether the formatter takes it */
    } cases[] = {
        { "0x10", 0, 1, NO }, { "0X1p3", 0, 1, NO }, { "-0x10", 0, 2, NO }, { "+0x1", 0, 2, NO },
        { "inf", 0, -1, NO }, { "-inf", 0, -1, NO }, { "INFINITY", 0, -1, NO }, { "+inf", 0, -1, NO },
        { "nan", 0, -1, NO }, { "NaN", 0, -1, NO }, { "nan(12)", 0, -1, NO },
        { "+5", 5, 2, NO }, { " +5", 5, 3, NO }, { "+.5", 0.5, 3, NO }, { "+-5", 0, -1, NO }, { "- 5", 0, -1, NO },
        { "-5", -5, 2, YES }, { ".5", 0.5, 2, YES }, { "-.5", -0.5, 3, YES }, { "5.", 5, 2, YES }, { "  7", 7, 3, YES },
        { "0", 0, 1, YES }, { "00012", 12, 5, YES }, { "1e3", 1000, 3, YES }, { "1E+3", 1000, 4, YES }, { "1.5e-3", 0.0015, 6, YES },
        { "1e", 1, 1, NO }, { "1ex", 1, 1, NO }, { "7x", 7, 1, NO }, { "1,5", 1, 1, NO }, { "1.2.3", 1.2, 3, NO },
        { "1e400", INFINITY, 5, NO }, { "-1e400", -INFINITY, 6, NO },
        { ".", 0, -1, NO }, { "-", 0, -1, NO }, { "+", 0, -1, NO }, { "", 0, -1, NO }, { "e3", 0, -1, NO }, { ".e3", 0, -1, NO },
    };
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSString *text = @(cases[i].text);
        double scanned = -7;
        float scannedFloat = -7;
        NSScanner *scanner = [NSScanner scannerWithString:text], *floatScanner = [NSScanner scannerWithString:text];
        BOOL found = [scanner scanDouble:&scanned], foundFloat = [floatScanner scanFloat:&scannedFloat];
        BOOL number = cases[i].length >= 0;
        NSNumber *formatted = [formatter numberFromString:text];
        BOOL right = text.doubleValue == cases[i].value && text.floatValue == (float)cases[i].value && found == number
            && foundFloat == number && scanned == (number ? cases[i].value : -7)
            && scannedFloat == (number ? (float)cases[i].value : -7) && (formatted != nil) == cases[i].formatter
            && (!formatted || formatted.doubleValue == cases[i].value);
        if (number) right = right && (int)scanner.scanLocation == cases[i].length && (int)floatScanner.scanLocation == cases[i].length;
        if (!right) {
            fprintf(stderr, "  \"%s\": doubleValue %g, scanned %d %g to %d, formatter %s\n", cases[i].text, text.doubleValue, found,
                    scanned, (int)scanner.scanLocation, formatted.description.UTF8String);
        }
        ASSERT_TRUE(right);
    }
    ASSERT_TRUE(signbit(@"-0x10".doubleValue));
}

/* Foundation reads numbers with a decimal point, whatever locale the program has set for the C library */
static void test_reading_numbers_in_a_locale_with_a_decimal_comma(void) {
    char before[128];
    if (!cr_test_set_comma_locale(before)) SKIP_TEST(CR_TEST_NO_COMMA_LOCALE);
    double point = [@"0.5" doubleValue], comma = [@"0,5" doubleValue], small = [@"-1.25e-3" doubleValue];
    float single = [@" 2.5x" floatValue];

    NSScanner *scanner = [NSScanner scannerWithString:@"0.5 0,5"];
    double scanned[2] = { -1, -1 };
    BOOL first = [scanner scanDouble:&scanned[0]];
    NSUInteger firstEnd = scanner.scanLocation;
    BOOL second = [scanner scanDouble:&scanned[1]];
    NSUInteger secondEnd = scanner.scanLocation; /* the comma is not a part of the number */
    float scannedFloat = -1;
    BOOL third = [[NSScanner scannerWithString:@"1.5"] scanFloat:&scannedFloat];

    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    NSNumber *formatterPoint = [formatter numberFromString:@"0.5"];
    NSNumber *formatterComma = [formatter numberFromString:@"0,5"];
    BOOL kept = cr_test_c_library_writes_a_comma();
    setlocale(LC_NUMERIC, before);

    ASSERT_TRUE(point == 0.5);
    ASSERT_TRUE(comma == 0);
    ASSERT_TRUE(small == -1.25e-3);
    ASSERT_TRUE(single == 2.5f);
    ASSERT_TRUE(first && scanned[0] == 0.5);
    ASSERT_EQ(firstEnd, 3);
    ASSERT_TRUE(second && scanned[1] == 0);
    ASSERT_EQ(secondEnd, 5);
    ASSERT_TRUE(third && scannedFloat == 1.5f);
    ASSERT_TRUE(formatterPoint != nil && formatterPoint.doubleValue == 0.5);
    ASSERT_TRUE(formatterComma == nil);
    ASSERT_TRUE(kept); /* the locale of the program is as it was */
}

/* It writes them so too */
static void test_writing_numbers_in_a_locale_with_a_decimal_comma(void) {
    char before[128];
    if (!cr_test_set_comma_locale(before)) SKIP_TEST(CR_TEST_NO_COMMA_LOCALE);
    NSString *formatted = [NSString stringWithFormat:@"%g %.2f %8.1f|%-6.1f|%e %@", 0.5, 1234.5, -0.5, 2.5, 1.5, @(0.25)];
    NSString *longDouble = [NSString stringWithFormat:@"%.3Lf %6.1Lf", 0.125L, 2.5L];
    NSString *longText = [NSString stringWithFormat:@"%.300f", 0.5]; /* more than the buffer on the stack holds */
    NSMutableString *appended = [NSMutableString string];
    [appended appendFormat:@"%.1f", 0.5];
    NSString *value = [@(-0.25) stringValue];
#ifndef __APPLE__
    /* (macOS gives nil for a number with a fraction in such a locale) */
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    NSString *decimal = [formatter stringFromNumber:@(0.5)];
#endif
    BOOL kept = cr_test_c_library_writes_a_comma();
    setlocale(LC_NUMERIC, before);

    ASSERT_STR_EQ(formatted.UTF8String, "0.5 1234.50     -0.5|2.5   |1.500000e+00 0.25");
    ASSERT_STR_EQ(longDouble.UTF8String, "0.125    2.5");
    ASSERT_EQ(longText.length, 302);
    ASSERT_TRUE([longText hasPrefix:@"0.5000"]);
    ASSERT_STR_EQ(appended.UTF8String, "0.5");
    ASSERT_STR_EQ(value.UTF8String, "-0.25");
#ifndef __APPLE__
    ASSERT_STR_EQ(decimal.UTF8String, "0.5");
#endif
    ASSERT_TRUE(kept);
}

/* JSON has a decimal point, whatever the locale of the program writes (GTK sets the one of the user). The number of
   digits written is not promised (Apple's writes 17: 1.2499999999999999e-30), so what is written here has the same text
   with 17 digits as with the fewest which give the number back. */
static void test_json_numbers_in_a_locale_with_a_decimal_comma(void) {
    char before[128];
    if (!cr_test_set_comma_locale(before)) SKIP_TEST(CR_TEST_NO_COMMA_LOCALE);
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[ @0.5, @-1.5e-10, @7 ] options:0 error:NULL];
    NSArray *read = [NSJSONSerialization JSONObjectWithData:[@"[0.5,-1.25e-30,7]" dataUsingEncoding:NSUTF8StringEncoding]
                                                    options:0
                                                      error:NULL];
    setlocale(LC_NUMERIC, before);
    NSString *written = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    ASSERT_STR_EQ(written.UTF8String, "[0.5,-1.5e-10,7]");
    ASSERT_EQ(read.count, 3);
    ASSERT_TRUE([read[0] doubleValue] == 0.5 && [read[1] doubleValue] == -1.25e-30 && [read[2] integerValue] == 7);
}

/* The digits of the keys k0 to k7 which the cache holds. This uses them, in this order. */
static const char *cache_keys(NSCache *cache) {
    static char keys[9];
    int n = 0;
    for (int i = 0; i < 8; i++) {
        if ([cache objectForKey:[NSString stringWithFormat:@"k%d", i]]) keys[n++] = (char)('0' + i);
    }
    keys[n] = '\0';
    return keys;
}

static NSCache *cache_with(NSUInteger costLimit, const NSUInteger *costs, int count) {
    NSCache *cache = [[NSCache alloc] init];
    cache.totalCostLimit = costLimit;
    for (int i = 0; i < count; i++) {
        [cache setObject:@(i) forKey:[NSString stringWithFormat:@"k%d", i] cost:costs[i]];
    }
    return cache;
}

static void test_nscache_cost_limit(void) {
    ASSERT_STR_EQ(cache_keys(cache_with(0, (NSUInteger[]){ 4, 4, 4 }, 3)), "012");
    ASSERT_STR_EQ(cache_keys(cache_with(12, (NSUInteger[]){ 4, 4, 4 }, 3)), "012");
    ASSERT_STR_EQ(cache_keys(cache_with(10, (NSUInteger[]){ 4, 4, 4 }, 3)), "12");
    /* an object which costs more than the limit does not stay, nor do the others */
    ASSERT_STR_EQ(cache_keys(cache_with(10, (NSUInteger[]){ 2, 3, 20 }, 3)), "");

    /* the cost of what is removed does not count any more */
    NSCache *cache = cache_with(10, (NSUInteger[]){ 5, 5 }, 2);
    [cache removeObjectForKey:@"k0"];
    [cache setObject:@2 forKey:@"k2" cost:5];
    ASSERT_STR_EQ(cache_keys(cache), "12");
    [cache removeAllObjects];
    [cache setObject:@3 forKey:@"k3" cost:9];
    ASSERT_STR_EQ(cache_keys(cache), "3");

    /* nor that of an object which is replaced */
    [cache setObject:@4 forKey:@"k3" cost:2];
    [cache setObject:@4 forKey:@"k4" cost:8];
    ASSERT_STR_EQ(cache_keys(cache), "34");
    ASSERT_EQ([[cache objectForKey:@"k3"] intValue], 4);

    /* a lower limit counts at once */
    cache = cache_with(0, (NSUInteger[]){ 4, 4, 4 }, 3);
    cache.totalCostLimit = 10;
    ASSERT_STR_EQ(cache_keys(cache), "12");
    cache.countLimit = 1;
    ASSERT_STR_EQ(cache_keys(cache), "2");
}

static void test_nscache_drops_the_object_not_used_for_the_longest_time(void) {
    NSCache *cache = cache_with(10, (NSUInteger[]){ 4, 4 }, 2);
    ASSERT_TRUE([cache objectForKey:@"k0"] != nil);
    [cache setObject:@2 forKey:@"k2" cost:4];
    ASSERT_STR_EQ(cache_keys(cache), "02");

    cache = [[NSCache alloc] init];
    cache.countLimit = 2;
    [cache setObject:@0 forKey:@"k0"];
    [cache setObject:@1 forKey:@"k1"];
    ASSERT_TRUE([cache objectForKey:@"k0"] != nil);
    [cache setObject:@2 forKey:@"k2"];
    ASSERT_STR_EQ(cache_keys(cache), "02");
}

static void test_foundation_extras_and_geometry(void) {
    /* NSSet / NSMutableSet / NSOrderedSet / NSHashTable / NSCache / NSNull */
    ASSERT_TRUE([NSNull null] == [NSNull null]);
    NSMutableSet *ms = [NSMutableSet setWithCapacity:4];
    [ms addObject:@"a"];
    [ms addObject:@"b"];
    [ms addObject:@"a"];
    ASSERT_EQ(ms.count, 2);
    ASSERT_TRUE([ms containsObject:@"b"]);

    NSOrderedSet *os = [NSOrderedSet orderedSetWithArray:@[ @"x", @"y", @"x" ]];
    ASSERT_EQ(os.count, 2);
    ASSERT_STR_EQ([[os objectAtIndex:1] UTF8String], "y");

    NSCache *cache = [[NSCache alloc] init];
    cache.countLimit = 2;
    [cache setObject:@"v1" forKey:@"k1"];
    [cache setObject:@"v2" forKey:@"k2"];
    [cache setObject:@"v3" forKey:@"k3"];
    ASSERT_TRUE([cache objectForKey:@"k1"] == nil);
    ASSERT_STR_EQ([[cache objectForKey:@"k3"] UTF8String], "v3");

    /* NSNumberFormatter & NSScanner */
    NSNumberFormatter *nf = [[NSNumberFormatter alloc] init];
    NSNumber *num = [nf numberFromString:@"42.5"];
    ASSERT_TRUE(num != nil);
    ASSERT_DOUBLE_EQ(num.doubleValue, 42.5, 1e-6);

    NSScanner *sc = [NSScanner scannerWithString:@"  123 0xFF"];
    int iv = 0;
    unsigned int hv = 0;
    ASSERT_TRUE([sc scanInt:&iv] && iv == 123);
    ASSERT_TRUE([sc scanHexInt:&hv] && hv == 255);

    /* Geometry helpers */
    NSRect r = NSMakeRect(10, 20, 100, 50);
    ASSERT_DOUBLE_EQ(NSWidth(r), 100.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSHeight(r), 50.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSMaxX(r), 110.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSMidY(r), 45.0, 1e-6);
    ASSERT_TRUE(NSPointInRect(NSMakePoint(50, 40), r));
    ASSERT_TRUE(CGRectIntersectsRect(NSRectToCGRect(r), CGRectMake(50, 40, 20, 20)));
    NSRect inset = NSInsetRect(r, 5, 10);
    ASSERT_DOUBLE_EQ(NSWidth(inset), 90.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSHeight(inset), 30.0, 1e-6);
}

static int g_hash_items_deallocated = 0;

@interface TestHashItem : NSObject
@property (nonatomic, assign) int index;
@end

@implementation TestHashItem
- (void)dealloc {
    g_hash_items_deallocated++;
}
@end

/* More than one batch of fast enumeration, which asks for 16 objects at a time */
#define HASH_ITEM_COUNT 40

static NSMutableArray *fill_hash_table(NSHashTable *table) {
    NSMutableArray *items = [NSMutableArray array];
    for (int i = 0; i < HASH_ITEM_COUNT; i++) {
        TestHashItem *item = [[TestHashItem alloc] init];
        item.index = i;
        [items addObject:item];
        [table addObject:item];
    }
    return items;
}

static void test_nshashtable_fast_enumeration(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    int empty = 0;
    for (id obj in table) {
        (void)obj;
        empty++;
    }
    ASSERT_EQ(empty, 0);

    NSMutableArray *items = fill_hash_table(table);
    int seen[HASH_ITEM_COUNT] = { 0 };
    for (TestHashItem *item in table) {
        seen[item.index]++;
    }
    for (int i = 0; i < HASH_ITEM_COUNT; i++) {
        ASSERT_EQ(seen[i], 1);
    }
    ASSERT_EQ(items.count, HASH_ITEM_COUNT);
}

/* How many objects a weak table has. Its count is exact here; Apple's counts those which have gone away too until the
   table is changed. */
#ifdef __APPLE__
#define WEAK_COUNT(table) ((table).allObjects.count)
#else
#define WEAK_COUNT(table) ((table).count)
#endif

static void test_nshashtable_holds_its_objects_weakly(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    g_hash_items_deallocated = 0;
    NSMutableArray *items = nil;
    @autoreleasepool {
        items = fill_hash_table(table);
        /* every even one goes away */
        for (int i = HASH_ITEM_COUNT - 2; i >= 0; i -= 2) {
            [items removeObjectAtIndex:(NSUInteger)i];
        }
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT / 2);
    @autoreleasepool {
        ASSERT_EQ(WEAK_COUNT(table), HASH_ITEM_COUNT / 2);
        ASSERT_EQ(table.allObjects.count, HASH_ITEM_COUNT / 2);
        int visited = 0;
        for (TestHashItem *item in table) {
            ASSERT_EQ(item.index % 2, 1);
            visited++;
        }
        ASSERT_EQ(visited, HASH_ITEM_COUNT / 2);
        items = nil;
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT);
    ASSERT_EQ(WEAK_COUNT(table), 0);
    for (id obj in table) {
        ASSERT_TRUE(obj == nil);
    }
}

/* (more than Apple's table does: there the objects which are not visited yet go away with their last reference) */
static void test_nshashtable_enumeration_keeps_objects_alive(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    g_hash_items_deallocated = 0;
    NSMutableArray *items = nil;
    @autoreleasepool {
        items = fill_hash_table(table);
    }
    @autoreleasepool {
        int visited = 0;
        int sum = 0;
        for (TestHashItem *item in table) {
            /* the last strong references of the program go away, between the batches too */
            [items removeAllObjects];
            @autoreleasepool {
                sum += item.index;
            }
            visited++;
        }
#ifdef __APPLE__
        ASSERT_TRUE(visited >= 1 && sum >= 0);
#else
        ASSERT_EQ(visited, HASH_ITEM_COUNT);
        ASSERT_EQ(sum, HASH_ITEM_COUNT * (HASH_ITEM_COUNT - 1) / 2);
        ASSERT_EQ(g_hash_items_deallocated, 0);
#endif
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT);
    ASSERT_EQ(WEAK_COUNT(table), 0);
}

static void test_nshashtable_methods(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    NSMutableArray *items = fill_hash_table(table);
    TestHashItem *first = items[0];
    [table addObject:first];
    [table addObject:nil];
    ASSERT_EQ(table.count, HASH_ITEM_COUNT);
    ASSERT_TRUE([table containsObject:first]);
    ASSERT_TRUE(![table containsObject:nil]);

    [table removeObject:first];
    [table removeObject:nil];
    ASSERT_TRUE(![table containsObject:first]);
    ASSERT_EQ(table.count, HASH_ITEM_COUNT - 1);

    /* each of the others once, in any order: a hash table promises none */
    int seen[HASH_ITEM_COUNT] = { 0 };
    NSEnumerator *enumerator = [table objectEnumerator];
    TestHashItem *next = [enumerator nextObject];
    ASSERT_TRUE(next != nil);
    seen[next.index]++;
    int rest = 0;
    for (TestHashItem *obj in enumerator) {
        seen[obj.index]++;
        rest++;
    }
    ASSERT_EQ(rest, HASH_ITEM_COUNT - 2);
    for (int i = 0; i < HASH_ITEM_COUNT; i++) {
        ASSERT_EQ(seen[i], i != first.index);
    }
    ASSERT_TRUE([enumerator nextObject] == nil);
    enumerator = [table objectEnumerator];
    ASSERT_TRUE([enumerator nextObject] != nil);
    ASSERT_EQ(enumerator.allObjects.count, HASH_ITEM_COUNT - 2);
    ASSERT_TRUE([enumerator nextObject] == nil);

    [table removeAllObjects];
    ASSERT_EQ(table.count, 0);
    ASSERT_TRUE([[table objectEnumerator] nextObject] == nil);
}

/* A table which is not asked to be weak retains its objects, as Apple's */
static void test_nshashtable_from_init_retains(void) {
    NSHashTable *table = [[NSHashTable alloc] init];
    g_hash_items_deallocated = 0;
    @autoreleasepool {
        NSMutableArray *items = fill_hash_table(table);
        [items removeAllObjects];
    }
    ASSERT_EQ(g_hash_items_deallocated, 0);
    @autoreleasepool {
        ASSERT_EQ(table.count, HASH_ITEM_COUNT);
        int visited = 0;
        for (id obj in table) {
            (void)obj;
            visited++;
        }
        ASSERT_EQ(visited, HASH_ITEM_COUNT);
        [table removeAllObjects];
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT);
}

@interface TestKVOChild : NSObject
@property (nonatomic, assign, getter=isVisible) BOOL visible;
@end

@implementation TestKVOChild
@end

@interface TestKVOModel : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger preset;
@property (nonatomic, assign) double gain;
@property (nonatomic, strong) TestKVOChild *child;
@end

@implementation TestKVOModel
@end

static void *kTestKVOCtx = &kTestKVOCtx;

@interface TestKVOObserver : NSObject
@property (nonatomic, assign) int count;
@property (nonatomic, copy) NSString *lastKeyPath;
@property (nonatomic, strong) id lastOld;
@property (nonatomic, strong) id lastNew;
@property (nonatomic, assign) void *lastContext;
@end

@implementation TestKVOObserver

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    (void)object;
    _count++;
    _lastKeyPath = keyPath;
    _lastOld = [change objectForKey:NSKeyValueChangeOldKey];
    _lastNew = [change objectForKey:NSKeyValueChangeNewKey];
    _lastContext = context;
}

@end

static void test_kvc_and_kvo(void) {
    TestKVOModel *model = [[TestKVOModel alloc] init];
    model.title = @"Initial";
    model.preset = 1;
    model.gain = 0.5;
    TestKVOChild *c1 = [[TestKVOChild alloc] init];
    c1.visible = NO;
    model.child = c1;

    /* KVC get/set */
    ASSERT_STR_EQ([[model valueForKey:@"title"] UTF8String], "Initial");
    [model setValue:@(7) forKey:@"preset"];
    ASSERT_EQ(model.preset, 7);
    ASSERT_EQ([[model valueForKeyPath:@"child.visible"] boolValue], NO);
    [model setValue:@(YES) forKeyPath:@"child.visible"];
    ASSERT_TRUE(c1.isVisible);

    /* Single-key KVO with New + Old + Initial */
    TestKVOObserver *obs = [[TestKVOObserver alloc] init];
    [model addObserver:obs
            forKeyPath:@"preset"
               options:(NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld | NSKeyValueObservingOptionInitial)
               context:kTestKVOCtx];
    ASSERT_EQ(obs.count, 1);
    ASSERT_EQ([obs.lastNew integerValue], 7);
    ASSERT_TRUE(obs.lastContext == kTestKVOCtx);

    /* isa-swizzling must hide the KVO subclass from [model class] */
    ASSERT_TRUE([model class] == [TestKVOModel class]);

    model.preset = 42;
    ASSERT_EQ(obs.count, 2);
    ASSERT_EQ([obs.lastOld integerValue], 7);
    ASSERT_EQ([obs.lastNew integerValue], 42);

    [model removeObserver:obs forKeyPath:@"preset" context:kTestKVOCtx];
    model.preset = 99;
    ASSERT_EQ(obs.count, 2);

    /* Dotted keyPath KVO ("child.visible") + swapping intermediate child */
    TestKVOObserver *pathObs = [[TestKVOObserver alloc] init];
    [model addObserver:pathObs
            forKeyPath:@"child.visible"
               options:(NSKeyValueObservingOptionNew | NSKeyValueObservingOptionInitial)
               context:kTestKVOCtx];
    ASSERT_EQ(pathObs.count, 1);
    ASSERT_TRUE([pathObs.lastNew boolValue] == YES);

    c1.visible = NO;
    ASSERT_EQ(pathObs.count, 2);
    ASSERT_TRUE([pathObs.lastNew boolValue] == NO);

    TestKVOChild *c2 = [[TestKVOChild alloc] init];
    c2.visible = YES;
    model.child = c2;
    ASSERT_EQ(pathObs.count, 3);
    ASSERT_TRUE([pathObs.lastNew boolValue] == YES);

    /* Old child changes should no longer notify; new child should */
    c1.visible = YES;
    ASSERT_EQ(pathObs.count, 3);
    c2.visible = NO;
    ASSERT_EQ(pathObs.count, 4);
    ASSERT_TRUE([pathObs.lastNew boolValue] == NO);

    [model removeObserver:pathObs forKeyPath:@"child.visible" context:kTestKVOCtx];
    c2.visible = YES;
    ASSERT_EQ(pathObs.count, 4);
}

typedef struct {
    double a, b, c;
    int d;
} TestKVOOwnStruct;

@interface TestKVOStructs : NSObject
@property (nonatomic, assign) NSRect rect;
@property (nonatomic, assign) NSPoint point;
@property (nonatomic, assign) NSSize size;
@property (nonatomic, assign) NSRange range;
@property (nonatomic, assign) NSEdgeInsets insets;
@property (nonatomic, assign) TestKVOOwnStruct own;
@property (nonatomic, assign) unsigned char byte;
@property (nonatomic, assign) const char *text;
@property (nonatomic, assign) SEL action;
@end
@implementation TestKVOStructs
@end

/* The values of Apple's Foundation */
static void test_kvc_structs(void) {
    TestKVOStructs *x = [[TestKVOStructs alloc] init];
    [x setValue:[NSValue valueWithRect:NSMakeRect(1.5, -2, 300, 4)] forKey:@"rect"];
    ASSERT_TRUE(NSEqualRects(x.rect, NSMakeRect(1.5, -2, 300, 4)));
    ASSERT_TRUE(NSEqualRects([[x valueForKey:@"rect"] rectValue], NSMakeRect(1.5, -2, 300, 4)));
    [x setValue:[NSValue valueWithPoint:NSMakePoint(5, 6)] forKey:@"point"];
    ASSERT_TRUE(NSEqualPoints(x.point, NSMakePoint(5, 6)));
    ASSERT_TRUE(NSEqualPoints([[x valueForKey:@"point"] pointValue], NSMakePoint(5, 6)));
    [x setValue:[NSValue valueWithSize:NSMakeSize(7, 8)] forKey:@"size"];
    ASSERT_TRUE(NSEqualSizes(x.size, NSMakeSize(7, 8)));
    ASSERT_TRUE(NSEqualSizes([[x valueForKey:@"size"] sizeValue], NSMakeSize(7, 8)));
    [x setValue:[NSValue valueWithRange:NSMakeRange(9, 10)] forKey:@"range"];
    ASSERT_TRUE(NSEqualRanges(x.range, NSMakeRange(9, 10)));
    ASSERT_TRUE(NSEqualRanges([[x valueForKey:@"range"] rangeValue], NSMakeRange(9, 10)));
    [x setValue:[NSValue valueWithEdgeInsets:NSEdgeInsetsMake(1, 2, 3, 4)] forKey:@"insets"];
    NSEdgeInsets insets = [[x valueForKey:@"insets"] edgeInsetsValue];
    ASSERT_DOUBLE_EQ(x.insets.right, 4, 0);
    ASSERT_DOUBLE_EQ(insets.top, 1, 0);
    ASSERT_DOUBLE_EQ(insets.left, 2, 0);
    ASSERT_DOUBLE_EQ(insets.bottom, 3, 0);
    ASSERT_DOUBLE_EQ(insets.right, 4, 0);
    /* zeros from a value of another type */
    [x setValue:[NSValue valueWithPoint:NSMakePoint(1, 2)] forKey:@"rect"];
    ASSERT_TRUE(NSEqualRects(x.rect, NSZeroRect));
}

static void test_kvo_structs(void) {
    TestKVOStructs *x = [[TestKVOStructs alloc] init];
    TestKVOObserver *obs = [[TestKVOObserver alloc] init];
    NSArray<NSString *> *keys = @[ @"rect", @"point", @"size", @"range", @"insets" ];
    for (NSString *key in keys) {
        [x addObserver:obs forKeyPath:key options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld context:NULL];
    }
    x.rect = NSMakeRect(1.5, -2, 300, 4);
    ASSERT_TRUE(NSEqualRects(x.rect, NSMakeRect(1.5, -2, 300, 4)));
    ASSERT_EQ(obs.count, 1);
    ASSERT_STR_EQ([obs.lastKeyPath UTF8String], "rect");
    ASSERT_TRUE(NSEqualRects([obs.lastOld rectValue], NSZeroRect));
    ASSERT_TRUE(NSEqualRects([obs.lastNew rectValue], NSMakeRect(1.5, -2, 300, 4)));

    x.point = NSMakePoint(5, 6);
    ASSERT_TRUE(NSEqualPoints(x.point, NSMakePoint(5, 6)));
    ASSERT_EQ(obs.count, 2);
    ASSERT_TRUE(NSEqualPoints([obs.lastOld pointValue], NSZeroPoint));
    ASSERT_TRUE(NSEqualPoints([obs.lastNew pointValue], NSMakePoint(5, 6)));

    x.size = NSMakeSize(7, 8);
    ASSERT_TRUE(NSEqualSizes(x.size, NSMakeSize(7, 8)));
    ASSERT_EQ(obs.count, 3);
    ASSERT_TRUE(NSEqualSizes([obs.lastNew sizeValue], NSMakeSize(7, 8)));

    x.range = NSMakeRange(9, 10);
    ASSERT_TRUE(NSEqualRanges(x.range, NSMakeRange(9, 10)));
    ASSERT_EQ(obs.count, 4);
    ASSERT_TRUE(NSEqualRanges([obs.lastNew rangeValue], NSMakeRange(9, 10)));

    x.insets = NSEdgeInsetsMake(1, 2, 3, 4);
    ASSERT_DOUBLE_EQ(x.insets.top, 1, 0);
    ASSERT_DOUBLE_EQ(x.insets.right, 4, 0);
    ASSERT_EQ(obs.count, 5);
    ASSERT_DOUBLE_EQ([obs.lastNew edgeInsetsValue].left, 2, 0);
    ASSERT_DOUBLE_EQ([obs.lastNew edgeInsetsValue].bottom, 3, 0);

    /* a new value set by its key is told once as well */
    [x setValue:[NSValue valueWithRect:NSMakeRect(1, 2, 3, 4)] forKey:@"rect"];
    ASSERT_EQ(obs.count, 6);
    ASSERT_TRUE(NSEqualRects([obs.lastOld rectValue], NSMakeRect(1.5, -2, 300, 4)));
    ASSERT_TRUE(NSEqualRects(x.rect, NSMakeRect(1, 2, 3, 4)));

    for (NSString *key in keys) [x removeObserver:obs forKeyPath:key];
    x.rect = NSZeroRect;
    ASSERT_EQ(obs.count, 6);
}

/* Values which are no objects, numbers or known structs arrive as they were set while their key is observed. As Apple's,
   the observer is not told of a pointer or a selector. */
static void test_kvo_other_values_arrive_undamaged(void) {
    TestKVOStructs *x = [[TestKVOStructs alloc] init];
    TestKVOObserver *obs = [[TestKVOObserver alloc] init];
    NSArray<NSString *> *keys = @[ @"own", @"byte", @"text", @"action" ];
    for (NSString *key in keys) [x addObserver:obs forKeyPath:key options:0 context:NULL];
    x.byte = 201;
    ASSERT_EQ(x.byte, 201);
    ASSERT_EQ(obs.count, 1);
    static const char text[] = "text";
    x.text = text + 1; /* not aligned as an object is */
    ASSERT_TRUE(x.text == text + 1);
    x.action = @selector(description);
    ASSERT_TRUE(sel_isEqual(x.action, @selector(description)));
    ASSERT_EQ(obs.count, 1);
    x.own = (TestKVOOwnStruct){ 1, 2, 3, 4 };
    ASSERT_DOUBLE_EQ(x.own.a, 1, 0);
    ASSERT_DOUBLE_EQ(x.own.b, 2, 0);
    ASSERT_DOUBLE_EQ(x.own.c, 3, 0);
    ASSERT_EQ(x.own.d, 4);
    for (NSString *key in keys) [x removeObserver:obs forKeyPath:key];
}

/* +[NSMutableString stringWithString:] (and the other constructors, and -mutableCopy) must return a mutable string:
   appendFormat: on the result crashed with "unrecognized selector sent to class '_NSHeapString'" */
static void test_nsmutablestring_constructors_are_mutable(void) {
    NSMutableString *a = [NSMutableString stringWithString:@"abc"];
    ASSERT_TRUE([a isKindOfClass:[NSMutableString class]]);
    [a appendFormat:@"-%d", 7];
    [a appendString:@"!"];
    ASSERT_STR_EQ([a UTF8String], "abc-7!");
    ASSERT_EQ([a length], 6);

    NSMutableString *b = [NSMutableString stringWithString:@"a string longer than eight characters"];
    [b appendString:@"+"];
    ASSERT_STR_EQ([b UTF8String], "a string longer than eight characters+");

    NSMutableString *c = [NSMutableString stringWithUTF8String:"utf"];
    [c appendFormat:@"%s", "8"];
    ASSERT_STR_EQ([c UTF8String], "utf8");

    NSMutableString *d = [NSMutableString stringWithFormat:@"%d:%@", 1, @"x"];
    [d appendString:@"y"];
    ASSERT_STR_EQ([d UTF8String], "1:xy");

    NSMutableString *e = [[NSMutableString alloc] initWithString:@"init"];
    [e appendString:@"ed"];
    ASSERT_STR_EQ([e UTF8String], "inited");

    /* the source string is untouched, and a mutable copy is independent of it */
    NSString *src = @"literal";
    NSMutableString *f = [src mutableCopy];
    ASSERT_TRUE([f isKindOfClass:[NSMutableString class]]);
    [f appendString:@"+more"];
    ASSERT_STR_EQ([src UTF8String], "literal");
    ASSERT_STR_EQ([f UTF8String], "literal+more");

    NSMutableString *g = [a mutableCopy];
    [g appendString:@"?"];
    ASSERT_STR_EQ([a UTF8String], "abc-7!");
    ASSERT_STR_EQ([g UTF8String], "abc-7!?");

    NSMutableString *h = [NSMutableString stringWithString:@"x"];
    [h setString:@"reset"];
    ASSERT_STR_EQ([h UTF8String], "reset");
}

/* The expected values of the URL tests are those of Apple's Foundation. It also decomposes the accented letters of a path
   which becomes a URL, as the file systems of macOS did; here names keep their bytes, which is what finds a file on
   other systems. */
#ifdef __APPLE__
#define E_ACUTE_OF_A_PATH "e%CC%81"
#define E_ACUTE_DECODED "e\u0301"
#else
#define E_ACUTE_OF_A_PATH "%C3%A9"
#define E_ACUTE_DECODED "\u00e9"
#endif
#define ASSERT_URL(url, absolute, thePath) do { \
    NSURL *_u = (url); \
    ASSERT_STR_EQ(_u.absoluteString.UTF8String, (absolute)); \
    ASSERT_STR_EQ(_u.path.UTF8String, (thePath)); \
} while (0)

static void test_nsurl_file_paths_are_encoded(void) {
#ifdef _WIN32
#define ROOT "C:"
#define URL_ROOT "file:///C:"
#else
#define ROOT ""
#define URL_ROOT "file://"
    ASSERT_URL([NSURL fileURLWithPath:@"/nx/\\" isDirectory:NO], "file:///nx/%5C", "/nx/\\");
#endif
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/ !\"#$%&'()*+,-.:;<=>?@[]^_`{|}~" isDirectory:NO],
               URL_ROOT "/nx/%20!%22%23$%25&'()*+,-.:%3B%3C=%3E%3F@%5B%5D%5E_%60%7B%7C%7D~",
               ROOT "/nx/ !\"#$%&'()*+,-.:;<=>?@[]^_`{|}~");

    NSURL *url = [NSURL fileURLWithPath:@ROOT "/nx/a b/100% #1 [x];\u00e9 \u65e5.flac"];
    ASSERT_URL(url, URL_ROOT "/nx/a%20b/100%25%20%231%20%5Bx%5D%3B" E_ACUTE_OF_A_PATH "%20%E6%97%A5.flac",
               ROOT "/nx/a b/100% #1 [x];" E_ACUTE_DECODED " \u65e5.flac");
    ASSERT_TRUE(url.isFileURL);
    ASSERT_STR_EQ(url.scheme.UTF8String, "file");
    ASSERT_STR_EQ(url.lastPathComponent.UTF8String, "100% #1 [x];" E_ACUTE_DECODED " \u65e5.flac");
    ASSERT_STR_EQ(url.pathExtension.UTF8String, "flac");
    /* and back from the string */
    NSURL *parsed = [NSURL URLWithString:url.absoluteString];
    ASSERT_URL(parsed, url.absoluteString.UTF8String, url.path.UTF8String);

    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/a b" isDirectory:YES], URL_ROOT "/nx/a%20b/", ROOT "/nx/a b");
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/a/"], URL_ROOT "/nx/a/", ROOT "/nx/a");
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/a/" isDirectory:NO], URL_ROOT "/nx/a", ROOT "/nx/a");
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/"], URL_ROOT "/", ROOT "/");
    ASSERT_STR_EQ([NSURL fileURLWithPath:@ROOT "/"].lastPathComponent.UTF8String,
#ifdef _WIN32
                  "C:");
#else
                  "/");
#endif
    ASSERT_TRUE([NSURL fileURLWithPath:@""] == nil);

    /* a relative path is in the current directory */
    NSURL *relative = [NSURL fileURLWithPath:@"nx/./b/../c d" isDirectory:NO];
    ASSERT_TRUE([relative.absoluteString hasPrefix:@"file:///"]);
    ASSERT_TRUE([relative.absoluteString hasSuffix:@"/nx/c%20d"]);
    ASSERT_TRUE([relative.path hasSuffix:@"/nx/c d"]);
    ASSERT_TRUE(relative.path.length > strlen("/nx/c d"));
}

static void test_nsurl_strings_are_parsed(void) {
    NSURL *url = [NSURL URLWithString:@"file:///tmp/a%20b/%23%C3%A9.mp3"];
    ASSERT_URL(url, "file:///tmp/a%20b/%23%C3%A9.mp3", "/tmp/a b/#\u00e9.mp3");
    ASSERT_STR_EQ(url.pathExtension.UTF8String, "mp3");
    ASSERT_URL([NSURL URLWithString:@"file://localhost/tmp/a"], "file://localhost/tmp/a", "/tmp/a");
    ASSERT_URL([NSURL URLWithString:@"file:/tmp/x?q=1#f"], "file:/tmp/x?q=1#f", "/tmp/x");
    ASSERT_URL([NSURL URLWithString:@"file:///tmp/dir/"], "file:///tmp/dir/", "/tmp/dir");
    ASSERT_URL([NSURL URLWithString:@"file:///tmp/a%2Fb%00"], "file:///tmp/a%2Fb%00", "/tmp/a%2Fb%00");
    ASSERT_URL([NSURL URLWithString:@"file:///a%20b c/%zz/[x]\u00e9"],
               "file:///a%20b%20c/%25zz/%5Bx%5D%C3%A9", "/a b c/%zz/[x]\u00e9");
    ASSERT_TRUE([NSURL URLWithString:@"FILE:///tmp/x"].isFileURL);
    ASSERT_TRUE([NSURL URLWithString:@"file://"].path == nil);

    NSURL *http = [NSURL URLWithString:@"http://[::1]:80/a%20b/c d.txt?q=/z.mp3&x=[1]#f#g"];
    ASSERT_STR_EQ(http.absoluteString.UTF8String, "http://[::1]:80/a%20b/c%20d.txt?q=/z.mp3&x=%5B1%5D#f%23g");
    ASSERT_STR_EQ(http.scheme.UTF8String, "http");
    ASSERT_TRUE(!http.isFileURL);
    ASSERT_STR_EQ(http.lastPathComponent.UTF8String, "c d.txt");
    ASSERT_STR_EQ(http.pathExtension.UTF8String, "txt");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com"].lastPathComponent.UTF8String, "");

#ifdef _WIN32
    ASSERT_URL([NSURL URLWithString:@"file:///C:/Music/a%20b.flac"], "file:///C:/Music/a%20b.flac",
               "C:/Music/a b.flac");
    ASSERT_URL([NSURL URLWithString:@"file://localhost/C:/x"], "file://localhost/C:/x", "C:/x");
    ASSERT_URL([NSURL URLWithString:@"file://C:/x"], "file://C:/x", "C:/x");
    ASSERT_URL([NSURL URLWithString:@"file:///C%3A%5Cx%5Cy"], "file:///C%3A%5Cx%5Cy", "C:/x/y");
    ASSERT_URL([NSURL URLWithString:@"file:///C:/"], "file:///C:/", "C:/");
    ASSERT_URL([NSURL URLWithString:@"file://server/share/x%20y.mp3"], "file://server/share/x%20y.mp3",
               "//server/share/x y.mp3");
    ASSERT_URL([NSURL URLWithString:@"file:////server/share"], "file:////server/share", "//server/share");
#else
    /* the host is not part of the path */
    ASSERT_URL([NSURL URLWithString:@"file://server/share/x.mp3"], "file://server/share/x.mp3", "/share/x.mp3");
    ASSERT_URL([NSURL URLWithString:@"file:////srv/sh"], "file:////srv/sh", "//srv/sh");
#endif
}

static void test_nsurl_appending_components(void) {
    NSURL *base = [NSURL fileURLWithPath:@ROOT "/nx/a" isDirectory:YES];
    NSURL *url = [base URLByAppendingPathComponent:@"b c#.txt"];
    ASSERT_URL(url, URL_ROOT "/nx/a/b%20c%23.txt", ROOT "/nx/a/b c#.txt");
    ASSERT_STR_EQ(url.lastPathComponent.UTF8String, "b c#.txt");
    ASSERT_STR_EQ(url.pathExtension.UTF8String, "txt");
    /* (the base ends with "/" and the component begins with one: both stay, as on macOS) */
    ASSERT_URL([base URLByAppendingPathComponent:@"/100%20" isDirectory:NO], URL_ROOT "/nx/a//100%2520",
               ROOT "/nx/a//100%20");
    ASSERT_URL([base URLByAppendingPathComponent:@"s" isDirectory:YES], URL_ROOT "/nx/a/s/", ROOT "/nx/a/s");
    ASSERT_URL([base URLByAppendingPathComponent:@""], URL_ROOT "/nx/a/", ROOT "/nx/a");
    ASSERT_URL([[NSURL fileURLWithPath:@ROOT "/"] URLByAppendingPathComponent:@"x"], URL_ROOT "/x", ROOT "/x");
    ASSERT_STR_EQ([[NSURL URLWithString:@"http://h.com/a?q=1"] URLByAppendingPathComponent:@"b c"]
                      .absoluteString.UTF8String, "http://h.com/a/b%20c?q=1");
    ASSERT_STR_EQ([[NSURL URLWithString:@"http://h.com"] URLByAppendingPathComponent:@"b"].absoluteString.UTF8String,
                  "http://h.com/b");
    ASSERT_STR_EQ([[NSURL URLWithString:@"file://server/share"] URLByAppendingPathComponent:@"a b" isDirectory:NO]
                      .absoluteString.UTF8String, "file://server/share/a%20b");

    ASSERT_STR_EQ(@"/".lastPathComponent.UTF8String, "/");
    ASSERT_STR_EQ(@"/a".stringByDeletingLastPathComponent.UTF8String, "/");
}

/* A directory which is there gets a trailing separator in its URL, and the path leads to what was written */
static void test_nsurl_on_the_file_system(void) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *top = [NSString stringWithFormat:@"%s/url test \u00e9", cr_test_scratch_dir()];
    NSURL *topURL = [NSURL fileURLWithPath:top isDirectory:YES];
    NSURL *sub = [topURL URLByAppendingPathComponent:@"sub #1" isDirectory:YES];
    ASSERT_TRUE([files createDirectoryAtURL:sub withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSURL *file = [sub URLByAppendingPathComponent:@"100% \u65e5.txt"];
    ASSERT_TRUE([[NSData dataWithBytes:"here" length:4] writeToURL:file options:0 error:NULL]);

    ASSERT_TRUE([[NSURL fileURLWithPath:top].absoluteString hasSuffix:@"/url%20test%20" E_ACUTE_OF_A_PATH "/"]);
    ASSERT_TRUE([[topURL URLByAppendingPathComponent:@"sub #1"].absoluteString hasSuffix:@"/sub%20%231/"]);
    ASSERT_EQ([NSData dataWithContentsOfURL:[NSURL URLWithString:file.absoluteString]].length, 4);
    NSArray<NSURL *> *listed = [files contentsOfDirectoryAtURL:sub includingPropertiesForKeys:nil options:0 error:NULL];
    ASSERT_EQ(listed.count, 1);
    ASSERT_STR_EQ(listed[0].absoluteString.UTF8String, file.absoluteString.UTF8String);
    ASSERT_STR_EQ(listed[0].path.UTF8String, file.path.UTF8String);

    ASSERT_TRUE([files removeItemAtPath:file.path error:NULL]);
    ASSERT_TRUE([files removeItemAtPath:sub.path error:NULL]);
    ASSERT_TRUE([files removeItemAtPath:topURL.path error:NULL]);
}

/* The folder the tests write their files in is absolute (so it does not depend on the working directory or on where
   the checkout is), there, and this run's own (a file in it is not seen by another run) */
static void test_scratch_folder_is_absolute_and_of_this_run(void) {
    NSString *folder = @(cr_test_scratch_dir());
    BOOL isDirectory = NO;
    ASSERT_TRUE([[NSFileManager defaultManager] fileExistsAtPath:folder isDirectory:&isDirectory] && isDirectory);
    ASSERT_TRUE([folder hasPrefix:@"/"] || (folder.length > 2 && [folder characterAtIndex:1] == ':'));
    ASSERT_TRUE(getenv("CR_TEST_FILES") != NULL || [folder rangeOfString:@"apekitten-tests-"].location != NSNotFound);
    ASSERT_STR_EQ(cr_test_scratch_dir(), folder.UTF8String);
}

#ifdef _WIN32
static void test_nsurl_windows_paths(void) {
    NSURL *url = [NSURL fileURLWithPath:@"C:\\Music\\A & B\\\u00e9.flac"];
    ASSERT_URL(url, "file:///C:/Music/A%20&%20B/%C3%A9.flac", "C:/Music/A & B/\u00e9.flac");
    ASSERT_STR_EQ(url.lastPathComponent.UTF8String, "\u00e9.flac");
    ASSERT_STR_EQ([url URLByAppendingPathComponent:@"x\\y" isDirectory:NO].path.UTF8String,
                  "C:/Music/A & B/\u00e9.flac/x/y");
    ASSERT_URL([NSURL fileURLWithPath:@"C:\\"], "file:///C:/", "C:/");
    ASSERT_URL([NSURL fileURLWithPath:@"\\\\server\\share\\a b.mp3" isDirectory:NO],
               "file://server/share/a%20b.mp3", "//server/share/a b.mp3");
    ASSERT_URL([NSURL fileURLWithPath:@"//server/share/dir" isDirectory:YES], "file://server/share/dir/",
               "//server/share/dir");
    ASSERT_URL([NSURL fileURLWithPath:@"\\\\?\\C:\\long\\x" isDirectory:NO], "file:///C:/long/x", "C:/long/x");
    ASSERT_URL([NSURL fileURLWithPath:@"\\\\?\\UNC\\server\\share\\x" isDirectory:NO], "file://server/share/x",
               "//server/share/x");
    /* rooted: on the current drive */
    NSString *rooted = [NSURL fileURLWithPath:@"\\nx\\a" isDirectory:NO].path;
    ASSERT_EQ(rooted.length, strlen("C:/nx/a"));
    ASSERT_TRUE([rooted hasSuffix:@":/nx/a"]);

    NSString *path = @"C:\\dir.x\\name.tar.gz";
    ASSERT_STR_EQ(path.lastPathComponent.UTF8String, "name.tar.gz");
    ASSERT_STR_EQ(path.pathExtension.UTF8String, "gz");
    ASSERT_STR_EQ(path.stringByDeletingLastPathComponent.UTF8String, "C:\\dir.x");
    ASSERT_STR_EQ(path.stringByDeletingPathExtension.UTF8String, "C:\\dir.x\\name.tar");
    ASSERT_STR_EQ(@"C:\\dir.x\\name".stringByDeletingPathExtension.UTF8String, "C:\\dir.x\\name");
    ASSERT_STR_EQ(@"C:\\dir\\".lastPathComponent.UTF8String, "dir");
    ASSERT_STR_EQ(@"C:\\x".stringByDeletingLastPathComponent.UTF8String, "C:\\");
    ASSERT_STR_EQ(@"C:/".stringByDeletingLastPathComponent.UTF8String, "C:/");
    ASSERT_STR_EQ([@"C:\\dir\\" stringByAppendingPathComponent:@"a"].UTF8String, "C:\\dir/a");
}
#endif
#undef ROOT
#undef URL_ROOT

/* The expected values below are those of Foundation on macOS 27 (probed with the same calls) */

#define ASSERT_NIL(x) ASSERT_TRUE((x) == nil)

/* The parts of a URL which is not a file URL: path, host, port, user, password, query, fragment */
static void test_nsurl_parts_of_network_addresses(void) {
    NSURL *u = [NSURL URLWithString:@"http://h.com/a%20b/c.txt?q=1#f"];
    ASSERT_STR_EQ(u.path.UTF8String, "/a b/c.txt");
    ASSERT_STR_EQ(u.host.UTF8String, "h.com");
    ASSERT_NIL(u.port);
    ASSERT_STR_EQ(u.query.UTF8String, "q=1");
    ASSERT_STR_EQ(u.fragment.UTF8String, "f");
    ASSERT_NIL(u.user);
    ASSERT_NIL(u.password);

    u = [NSURL URLWithString:@"http://user:pw@H.Com:8080/x"];
    ASSERT_STR_EQ(u.host.UTF8String, "H.Com");
    ASSERT_EQ(u.port.integerValue, 8080);
    ASSERT_STR_EQ(u.user.UTF8String, "user");
    ASSERT_STR_EQ(u.password.UTF8String, "pw");
    ASSERT_STR_EQ(u.path.UTF8String, "/x");
    u = [NSURL URLWithString:@"http://u:@h.com:0/x"];
    ASSERT_STR_EQ(u.password.UTF8String, "");
    ASSERT_TRUE(u.port != nil && u.port.integerValue == 0);
    ASSERT_STR_EQ([NSURL URLWithString:@"http://@h.com/x"].user.UTF8String, "");
    ASSERT_NIL([NSURL URLWithString:@"http://h.com:/a"].port);
    ASSERT_NIL([NSURL URLWithString:@"http://h.com:12ab/x"]);

    u = [NSURL URLWithString:@"http://[::1]:80/a"];
    ASSERT_STR_EQ(u.host.UTF8String, "::1");
    ASSERT_EQ(u.port.integerValue, 80);
    ASSERT_STR_EQ([NSURL URLWithString:@"http://[fe80::1%25en0]:8/x"].host.UTF8String, "fe80::1%en0");
    ASSERT_STR_EQ([NSURL URLWithString:@"https://h%41.com/a"].host.UTF8String, "hA.com");
    ASSERT_NIL([NSURL URLWithString:@"http://h%ff.com/"].host);
    ASSERT_NIL([NSURL URLWithString:@"http:///x"].host);

    /* the path: empty without one, one trailing "/" less, all escapes decoded, nil when that is not UTF-8 */
    u = [NSURL URLWithString:@"http://h.com"];
    ASSERT_STR_EQ(u.path.UTF8String, "");
    ASSERT_STR_EQ(u.lastPathComponent.UTF8String, "");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/"].path.UTF8String, "/");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/"].lastPathComponent.UTF8String, "/");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/a/"].path.UTF8String, "/a");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com//a//b//"].path.UTF8String, "//a//b/");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com//a//b//"].lastPathComponent.UTF8String, "b");
    ASSERT_STR_EQ([NSURL URLWithString:@"ftp://h.com/a%2Fb"].path.UTF8String, "/a/b");
    ASSERT_STR_EQ([NSURL URLWithString:@"x://h/%7e%2e"].path.UTF8String, "/~.");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/%E6%97%A5"].path.UTF8String, "/\u65e5");
    ASSERT_NIL([NSURL URLWithString:@"http://h.com/%ff"].path);
    ASSERT_NIL([NSURL URLWithString:@"http://h.com/%ff"].lastPathComponent);
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/a.b/"].pathExtension.UTF8String, "b");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/a.tar.gz?x.y"].pathExtension.UTF8String, "gz");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com/a;p?q"].path.UTF8String, "/a;p");
    ASSERT_STR_EQ([NSURL URLWithString:@"scheme:/abs/path"].path.UTF8String, "/abs/path");
    ASSERT_STR_EQ([NSURL URLWithString:@"//h.com/x"].host.UTF8String, "h.com");
    ASSERT_STR_EQ([NSURL URLWithString:@"//h.com/x"].path.UTF8String, "/x");
    ASSERT_STR_EQ([NSURL URLWithString:@"rel/path"].path.UTF8String, "rel/path");

    /* the query and the fragment as they are written */
    u = [NSURL URLWithString:@"http://h.com/a%20b?x=%20y&z#f%20g"];
    ASSERT_STR_EQ(u.query.UTF8String, "x=%20y&z");
    ASSERT_STR_EQ(u.fragment.UTF8String, "f%20g");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com?q"].query.UTF8String, "q");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com?q"].path.UTF8String, "");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com#f"].fragment.UTF8String, "f");
    ASSERT_NIL([NSURL URLWithString:@"http://h.com#f"].query);

    /* no path of folders */
    for (NSString *opaque in @[ @"mailto:a@b.c", @"tel:123", @"news:comp.lang", @"urn:isbn:0451450523", @"http:a/b" ]) {
        u = [NSURL URLWithString:opaque];
        ASSERT_TRUE(u != nil);
        ASSERT_NIL(u.path);
        ASSERT_NIL(u.host);
        ASSERT_NIL(u.lastPathComponent);
        ASSERT_NIL(u.pathExtension);
        ASSERT_NIL([u URLByAppendingPathComponent:@"c" isDirectory:NO]);
    }

    /* file URLs: the host, and a path where "%2F" stays */
    ASSERT_STR_EQ([NSURL URLWithString:@"file://localhost/tmp/a"].host.UTF8String, "localhost");
    ASSERT_NIL([NSURL URLWithString:@"file:///tmp/a"].host);
    ASSERT_NIL([NSURL fileURLWithPath:@"/tmp/x" isDirectory:NO].host);
    ASSERT_NIL([NSURL fileURLWithPath:@"/tmp/x" isDirectory:NO].port);
    ASSERT_NIL([NSURL fileURLWithPath:@"/tmp/x" isDirectory:NO].query);
    ASSERT_NIL([NSURL fileURLWithPath:@"/tmp/x" isDirectory:NO].fragment);
    ASSERT_STR_EQ([NSURL URLWithString:@"file:///tmp/a%2Fb"].lastPathComponent.UTF8String, "a%2Fb");
    ASSERT_NIL([NSURL URLWithString:@"file:"].path);
    ASSERT_NIL([NSURL URLWithString:@"file:a/b"].path);
    ASSERT_STR_EQ([NSURL URLWithString:@"file:/"].path.UTF8String, "/");
    ASSERT_STR_EQ([NSURL URLWithString:@"file:///"].path.UTF8String, "/");
}

/* Repeated separators in URLs: the path loses one trailing "/", the joins of URLByAppendingPathComponent: */
static void test_nsurl_paths_with_repeated_separators(void) {
    ASSERT_STR_EQ([NSURL URLWithString:@"file:///tmp//a//"].path.UTF8String, "/tmp//a/");
    ASSERT_STR_EQ([NSURL URLWithString:@"file:///a///"].path.UTF8String, "/a//");
    ASSERT_STR_EQ([NSURL URLWithString:@"file:///a///"].lastPathComponent.UTF8String, "a");

#ifndef _WIN32
    NSURL *f = [NSURL fileURLWithPath:@"/tmp//a//" isDirectory:YES];
    ASSERT_STR_EQ(f.absoluteString.UTF8String, "file:///tmp//a//");
    ASSERT_STR_EQ(f.path.UTF8String, "/tmp//a/");
    f = [NSURL fileURLWithPath:@"/nx/a//"];
    ASSERT_STR_EQ(f.absoluteString.UTF8String, "file:///nx/a//");
    ASSERT_STR_EQ(f.path.UTF8String, "/nx/a/");
    f = [NSURL fileURLWithPath:@"/tmp/a///" isDirectory:NO];
    ASSERT_STR_EQ(f.absoluteString.UTF8String, "file:///tmp/a");
    ASSERT_STR_EQ(f.path.UTF8String, "/tmp/a");
    ASSERT_STR_EQ([NSURL fileURLWithPath:@"/nx//a//b" isDirectory:NO].absoluteString.UTF8String, "file:///nx//a//b");
    ASSERT_STR_EQ([NSURL fileURLWithPath:@"//tmp" isDirectory:NO].absoluteString.UTF8String, "file:////tmp");

    NSURL *base = [NSURL fileURLWithPath:@"/nx/a" isDirectory:YES];
    ASSERT_STR_EQ([base URLByAppendingPathComponent:@"//b" isDirectory:NO].absoluteString.UTF8String, "file:///nx/a///b");
    ASSERT_STR_EQ([base URLByAppendingPathComponent:@"b//" isDirectory:NO].absoluteString.UTF8String, "file:///nx/a/b");
    ASSERT_STR_EQ([base URLByAppendingPathComponent:@"b/" isDirectory:YES].absoluteString.UTF8String, "file:///nx/a/b/");
    ASSERT_STR_EQ([base URLByAppendingPathComponent:@"a//b" isDirectory:NO].absoluteString.UTF8String, "file:///nx/a/a//b");
    ASSERT_STR_EQ([base URLByAppendingPathComponent:@"" isDirectory:NO].absoluteString.UTF8String, "file:///nx/a/");
    NSURL *file = [NSURL fileURLWithPath:@"/nx/a" isDirectory:NO];
    ASSERT_STR_EQ([file URLByAppendingPathComponent:@"/b" isDirectory:NO].absoluteString.UTF8String, "file:///nx/a/b");
    ASSERT_STR_EQ([[NSURL fileURLWithPath:@"/"] URLByAppendingPathComponent:@"/x"].absoluteString.UTF8String, "file:////x");
    ASSERT_STR_EQ([[NSURL fileURLWithPath:@"/"] URLByAppendingPathComponent:@"/x"].path.UTF8String, "//x");
#endif
    ASSERT_STR_EQ([[NSURL URLWithString:@"file:///tmp/"] URLByAppendingPathComponent:@"/b" isDirectory:NO]
                      .absoluteString.UTF8String, "file:///tmp//b");

    struct { const char *base, *component; int directory; const char *url, *path; } joins[] = {
        { "http://h.com/a//", "b", -1, "http://h.com/a//b", "/a//b" },
        { "http://h.com/a/", "/b", -1, "http://h.com/a//b", "/a//b" },
        { "http://h.com/a/", "//b", -1, "http://h.com/a///b", "/a///b" },
        { "http://h.com/a", "/b", -1, "http://h.com/a/b", "/a/b" },
        { "http://h.com/a", "b/", -1, "http://h.com/a/b/", "/a/b" },
        { "http://h.com/a", "b/", 0, "http://h.com/a/b/", "/a/b" },
        { "http://h.com/a", "b//", 0, "http://h.com/a/b//", "/a/b/" },
        { "http://h.com/a", "b", 1, "http://h.com/a/b/", "/a/b" },
        { "http://h.com/a", "b/", 1, "http://h.com/a/b//", "/a/b/" },
        { "http://h.com/a", "", -1, "http://h.com/a/", "/a" },
        { "http://h.com/a/", "", 0, "http://h.com/a/", "/a" },
        { "http://h.com/a", "", 1, "http://h.com/a//", "/a/" },
        { "http://h.com/a", "/", -1, "http://h.com/a/", "/a" },
        { "http://h.com", "b", -1, "http://h.com/b", "/b" },
        { "http://h.com", "/b", -1, "http://h.com/b", "/b" },
        { "http://h.com", "", -1, "http://h.com/", "/" },
        { "http://h.com/", "b", -1, "http://h.com/b", "/b" },
        { "http://h.com?q=1", "b", -1, "http://h.com/b?q=1", "/b" },
        { "http://h.com/a", "b c?#", 0, "http://h.com/a/b%20c%3F%23", "/a/b c?#" },
        { "scheme:/a", "b", -1, "scheme:/a/b", "/a/b" },
        { "rel/a", "b", -1, "rel/a/b", "rel/a/b" },
        { "//h.com", "b", -1, "//h.com/b", "/b" },
    };
    for (size_t i = 0; i < sizeof joins / sizeof joins[0]; i++) {
        NSURL *b = [NSURL URLWithString:@(joins[i].base)];
        NSString *c = @(joins[i].component);
        NSURL *r = joins[i].directory < 0 ? [b URLByAppendingPathComponent:c]
                                          : [b URLByAppendingPathComponent:c isDirectory:joins[i].directory == 1];
        ASSERT_STR_EQ(r.absoluteString.UTF8String, joins[i].url);
        ASSERT_STR_EQ(r.path.UTF8String, joins[i].path);
    }
}

/* The path methods of NSString with repeated and trailing separators */
static void test_nsstring_path_methods_with_repeated_separators(void) {
    struct { const char *path, *last, *deletingLast, *extension, *deletingExtension, *appended; } paths[] = {
        { "//", "/", "/", "", "/", "/x" },
        { "///", "/", "/", "", "/", "/x" },
        { "/a//b", "b", "/a", "", "/a/b", "/a/b/x" },
        { "a//b", "b", "a", "", "a/b", "a/b/x" },
        { "/a//b//", "b", "/a", "", "/a/b", "/a/b/x" },
#ifndef _WIN32
        { "//a", "a", "/", "", "/a", "/a/x" }, /* (on Windows "//" begins a network path and stays) */
        { "//srv.name", "srv.name", "/", "name", "/srv", "/srv.name/x" },
#else
        { "//srv/sh//x.y/", "x.y", "//srv/sh", "y", "//srv/sh/x", "//srv/sh/x.y/x" },
        { "C:\\a\\\\b", "b", "C:\\a", "", "C:\\a\\b", "C:\\a\\b/x" },
        /* nothing is above a server: not "/", the root of the current drive (no reference: not on macOS) */
        { "//a", "a", "//a", "", "//a", "//a/x" },
        { "\\\\a\\", "a", "\\\\a", "", "\\\\a", "\\\\a/x" },
        { "//a/b", "b", "//a", "", "//a/b", "//a/b/x" },
        /* the name of a server is not one with an extension */
        { "//srv.name", "srv.name", "//srv.name", "", "//srv.name", "//srv.name/x" },
        { "\\\\srv.name\\", "srv.name", "\\\\srv.name", "", "\\\\srv.name", "\\\\srv.name/x" },
        { "//srv.name/b.c", "b.c", "//srv.name", "c", "//srv.name/b", "//srv.name/b.c/x" },
#endif
        { "a/", "a", "", "", "a", "a/x" },
        { "a//", "a", "", "", "a", "a/x" },
        { "/", "/", "/", "", "/", "/x" },
        { "", "", "", "", "", "x" },
        { "/a/b.c/", "b.c", "/a", "c", "/a/b", "/a/b.c/x" },
        { "/a/.c", ".c", "/a", "", "/a/.c", "/a/.c/x" },
        { "a.b.", "a.b.", "", "", "a.b.", "a.b./x" },
        { "/a//b.c//", "b.c", "/a", "c", "/a/b", "/a/b.c/x" },
        { "~/x", "x", "~", "", "~/x", "~/x/x" },
        { "/a/./b/../c", "c", "/a/./b/..", "", "/a/./b/../c", "/a/./b/../c/x" },
        { "..", "..", "", "", "..", "../x" },
        { "/..", "..", "/", "", "/..", "/../x" },
        { ".hidden", ".hidden", "", "", ".hidden", ".hidden/x" },
        { "a/.b", ".b", "a", "", "a/.b", "a/.b/x" },
    };
    for (size_t i = 0; i < sizeof paths / sizeof paths[0]; i++) {
        NSString *p = @(paths[i].path);
        ASSERT_STR_EQ(p.lastPathComponent.UTF8String, paths[i].last);
        ASSERT_STR_EQ(p.stringByDeletingLastPathComponent.UTF8String, paths[i].deletingLast);
        ASSERT_STR_EQ(p.pathExtension.UTF8String, paths[i].extension);
        ASSERT_STR_EQ(p.stringByDeletingPathExtension.UTF8String, paths[i].deletingExtension);
        ASSERT_STR_EQ([p stringByAppendingPathComponent:@"x"].UTF8String, paths[i].appended);
    }
    ASSERT_STR_EQ([@"/a/" stringByAppendingPathComponent:@"/b/"].UTF8String, "/a/b");
    ASSERT_STR_EQ([@"" stringByAppendingPathComponent:@"b"].UTF8String, "b");
    ASSERT_STR_EQ([@"/" stringByAppendingPathComponent:@"b"].UTF8String, "/b");
    ASSERT_STR_EQ([@"a//" stringByAppendingPathComponent:@"//b//c//"].UTF8String, "a/b/c");
    ASSERT_STR_EQ([@"a" stringByAppendingPathComponent:@""].UTF8String, "a");
    ASSERT_STR_EQ([@"/a/b/" stringByAppendingPathExtension:@"x"].UTF8String, "/a/b.x");
    ASSERT_STR_EQ([@"/a//b//" stringByAppendingPathExtension:@"x"].UTF8String, "/a/b.x");
    ASSERT_NIL([@"" stringByAppendingPathExtension:@"x"]);
}

/* NSString counts UTF-16 units (a character beyond the BMP is two) */
static void test_nsstring_indexes_are_utf16_units(void) {
    NSString *s = @"a\u00e9\U0001F600b";
    ASSERT_EQ(s.length, 5);
    ASSERT_EQ([s characterAtIndex:2], 0xd83d);
    ASSERT_EQ([s characterAtIndex:3], 0xde00);
    ASSERT_STR_EQ([s substringFromIndex:4].UTF8String, "b");
    ASSERT_EQ([s rangeOfString:@"b"].location, 4);
    ASSERT_EQ([s rangeOfString:@"b"].length, 1);
    ASSERT_EQ([s rangeOfComposedCharacterSequenceAtIndex:3].location, 2);
    ASSERT_EQ([s rangeOfComposedCharacterSequenceAtIndex:3].length, 2);
}

/* A folder of this test in the scratch folder, empty */
static NSString *fresh_folder(NSString *name) {
    NSString *folder = [@(cr_test_scratch_dir()) stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] removeItemAtPath:folder error:NULL];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    return folder;
}

static BOOL write_text(NSString *path, const char *text) {
    return [[NSData dataWithBytes:text length:strlen(text)] writeToFile:path atomically:NO];
}

/* The error is a Cocoa error with this code, the path, its URL (that of the current directory for an empty path) and the
   errno value underneath */
#define ASSERT_FILE_ERROR(error, theCode, thePath, theErrno) do { \
    NSError *_e = (error); \
    ASSERT_TRUE(_e != nil); \
    ASSERT_STR_EQ(_e.domain.UTF8String, "NSCocoaErrorDomain"); \
    ASSERT_EQ(_e.code, (theCode)); \
    ASSERT_STR_EQ([_e.userInfo[NSFilePathErrorKey] UTF8String], [(thePath) UTF8String]); \
    NSURL *_url = [(thePath) length] ? [NSURL fileURLWithPath:(thePath) isDirectory:NO] \
                                     : [NSURL fileURLWithPath:@"." isDirectory:YES]; \
    ASSERT_TRUE(_url != nil && [_e.userInfo[NSURLErrorKey] isEqual:_url]); \
    NSError *_u = _e.userInfo[NSUnderlyingErrorKey]; \
    ASSERT_STR_EQ(_u.domain.UTF8String, "NSPOSIXErrorDomain"); \
    ASSERT_EQ(_u.code, (theErrno)); \
} while (0)

/* The same for listing a directory. Apple's has an error of Carbon's file manager (NSOSStatusErrorDomain, fnfErr)
   underneath when the directory is not there, and a slash at the end of the URL when it is a file: neither is
   documented, and Carbon's errors do not exist here. */
#ifdef __APPLE__
#define ASSERT_LIST_ERROR(error, theCode, thePath, theErrno) do { \
    ASSERT_STR_EQ((error).domain.UTF8String, "NSCocoaErrorDomain"); \
    ASSERT_EQ((error).code, (theCode)); \
    ASSERT_STR_EQ([(error).userInfo[NSFilePathErrorKey] UTF8String], [(thePath) UTF8String]); \
    ASSERT_TRUE((error).userInfo[NSUnderlyingErrorKey] != nil); \
} while (0)
#else
#define ASSERT_LIST_ERROR ASSERT_FILE_ERROR
#endif

/* The data is these bytes */
#define ASSERT_DATA(data, bytes, count) ASSERT_TRUE([(data) isEqualToData:[NSData dataWithBytes:(bytes) length:(count)]])

/* createDirectoryAtPath:, removeItemAtPath: and contentsOfDirectoryAtPath: succeed and fail as on macOS */
static void test_file_manager_as_on_macos(void) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *top = fresh_folder(@"file manager");
    NSError *error = nil;
    /* a directory which is there: an error, unless with the intermediate ones */
    ASSERT_TRUE(![files createDirectoryAtPath:top withIntermediateDirectories:NO attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteFileExistsError, top, EEXIST);
    error = nil;
    ASSERT_TRUE([files createDirectoryAtPath:top withIntermediateDirectories:YES attributes:nil error:&error]);
    ASSERT_NIL(error);
    /* a file there: always an error */
    NSString *file = [top stringByAppendingPathComponent:@"f"];
    ASSERT_TRUE(write_text(file, "x"));
    ASSERT_TRUE(![files createDirectoryAtPath:file withIntermediateDirectories:YES attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteFileExistsError, file, EEXIST);
    ASSERT_TRUE(![files createDirectoryAtPath:file withIntermediateDirectories:NO attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteFileExistsError, file, EEXIST);
    NSString *underFile = [file stringByAppendingPathComponent:@"sub"];
    ASSERT_TRUE(![files createDirectoryAtPath:underFile withIntermediateDirectories:YES attributes:nil error:&error]);
    /* (names the file which is in the way, unless only the last directory is to be made) */
    ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, file, ENOTDIR);
    ASSERT_TRUE(![files createDirectoryAtPath:[underFile stringByAppendingPathComponent:@"a/b"] withIntermediateDirectories:YES
                                   attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, file, ENOTDIR);
    ASSERT_TRUE(![files createDirectoryAtPath:underFile withIntermediateDirectories:NO attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, underFile, ENOTDIR);
    NSString *missingParent = [top stringByAppendingPathComponent:@"n/o"];
    ASSERT_TRUE(![files createDirectoryAtPath:missingParent withIntermediateDirectories:NO attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, missingParent, ENOENT);
    ASSERT_TRUE([files createDirectoryAtPath:[top stringByAppendingString:@"/d1//d2/"] withIntermediateDirectories:YES
                                  attributes:nil error:NULL]);
    BOOL isDirectory = NO;
    ASSERT_TRUE([files fileExistsAtPath:[top stringByAppendingString:@"/d1/d2"] isDirectory:&isDirectory] && isDirectory);
    ASSERT_TRUE(![files createDirectoryAtPath:@"" withIntermediateDirectories:YES attributes:nil error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, @"", ENOENT);

    /* listing */
    NSString *nope = [top stringByAppendingPathComponent:@"nope"];
    ASSERT_NIL([files contentsOfDirectoryAtPath:nope error:&error]);
    ASSERT_LIST_ERROR(error, NSFileReadNoSuchFileError, nope, ENOENT);
    ASSERT_NIL([files contentsOfDirectoryAtPath:file error:&error]);
    ASSERT_LIST_ERROR(error, NSFileReadUnknownError, file, ENOTDIR);

    /* removing: what is not there, then the whole tree */
    ASSERT_TRUE(![files removeItemAtPath:nope error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, nope, ENOENT);
    ASSERT_TRUE(write_text([top stringByAppendingString:@"/d1/d2/deep.txt"], "deep"));
    ASSERT_TRUE(![files removeItemAtPath:@"" error:&error]);
    ASSERT_EQ(error.code, NSFileNoSuchFileError);
    /* the address of something else than a file, with the path of a file which is there: it is not touched */
    NSURL *web = [NSURL URLWithString:@"http://example.com/no%20such/thing?a=b"];
    ASSERT_TRUE(![files removeItemAtURL:web error:&error]);
    ASSERT_STR_EQ(error.domain.UTF8String, "NSCocoaErrorDomain");
    ASSERT_EQ(error.code, NSFileReadUnsupportedSchemeError);
    ASSERT_STR_EQ([error.userInfo[NSFilePathErrorKey] UTF8String], "/no such/thing");
    ASSERT_TRUE([error.userInfo[NSURLErrorKey] isEqual:web]);
    ASSERT_EQ(error.userInfo.count, 2);
    NSString *address = [@"http://example.com" stringByAppendingString:[file stringByReplacingOccurrencesOfString:@" "
                                                                                                       withString:@"%20"]];
    ASSERT_TRUE([NSURL URLWithString:address] != nil);
    ASSERT_TRUE(![files removeItemAtURL:[NSURL URLWithString:address] error:NULL]);
    ASSERT_TRUE([files fileExistsAtPath:file]);
    error = nil;
    ASSERT_TRUE([files removeItemAtPath:top error:&error]);
    ASSERT_NIL(error);
    ASSERT_TRUE(![files fileExistsAtPath:top]);
}

#ifndef _WIN32
/* Removing a directory removes a symbolic link in it, not what the link leads to */
static void test_file_manager_removes_links_not_their_targets(void) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *top = fresh_folder(@"links");
    NSString *kept = fresh_folder(@"links kept");
    NSString *keptFile = [kept stringByAppendingPathComponent:@"k.txt"];
    ASSERT_TRUE(write_text(keptFile, "keep"));
    ASSERT_EQ(symlink(kept.UTF8String, [top stringByAppendingPathComponent:@"to dir"].UTF8String), 0);
    ASSERT_EQ(symlink(keptFile.UTF8String, [top stringByAppendingPathComponent:@"to file"].UTF8String), 0);
    ASSERT_TRUE([files removeItemAtPath:top error:NULL]);
    ASSERT_TRUE(![files fileExistsAtPath:top]);
    ASSERT_TRUE([files fileExistsAtPath:keptFile]);
    ASSERT_TRUE([files removeItemAtPath:kept error:NULL]);
}
#endif

/* The errors of reading and writing files: those of macOS */
static void test_data_file_errors_as_on_macos(void) {
    NSString *top = fresh_folder(@"data errors");
    NSError *error = nil;
    NSString *missing = [top stringByAppendingPathComponent:@"missing/x"];
    NSURL *missingURL = [NSURL fileURLWithPath:missing];
    ASSERT_NIL([NSData dataWithContentsOfURL:missingURL options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileReadNoSuchFileError, missingURL.path, ENOENT);
    ASSERT_NIL([NSData dataWithContentsOfFile:missing options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileReadNoSuchFileError, missing, ENOENT);
    ASSERT_NIL([NSData dataWithContentsOfFile:top options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileReadUnknownError, top, EISDIR);
    ASSERT_NIL([NSData dataWithContentsOfURL:[NSURL URLWithString:@"mailto:a@b"] options:0 error:&error]);
    ASSERT_EQ(error.code, NSFileReadUnknownError);
    ASSERT_STR_EQ([error.userInfo[NSURLErrorKey] absoluteString].UTF8String, "mailto:a@b");
    ASSERT_EQ(error.userInfo.count, 1);
    ASSERT_NIL([NSString stringWithContentsOfFile:missing encoding:NSUTF8StringEncoding error:&error]);
    ASSERT_FILE_ERROR(error, NSFileReadNoSuchFileError, missing, ENOENT);

    /* an empty path: reading has a code of its own and says nothing more, writing is as with a missing folder */
    NSString *none = nil;
    for (int i = 0; i < 3; i++) {
        error = nil;
        if (i == 0) ASSERT_NIL([NSData dataWithContentsOfFile:@"" options:0 error:&error]);
        else ASSERT_NIL([NSString stringWithContentsOfFile:i == 1 ? @"" : none encoding:NSUTF8StringEncoding error:&error]);
        ASSERT_STR_EQ(error.domain.UTF8String, "NSCocoaErrorDomain");
        ASSERT_EQ(error.code, NSFileReadInvalidFileNameError);
        ASSERT_EQ(error.userInfo.count, 0);
    }
    ASSERT_NIL([NSData dataWithContentsOfFile:@""]);
    ASSERT_TRUE(![[NSData data] writeToFile:@"" options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, @"", ENOENT);
    ASSERT_TRUE(![[NSData data] writeToFile:@"" options:NSDataWritingAtomic error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, @"", ENOENT);

    NSData *data = [NSData dataWithBytes:"abc" length:3];
    ASSERT_TRUE(![data writeToURL:missingURL options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, missingURL.path, ENOENT);
    ASSERT_TRUE(![data writeToFile:missing options:NSDataWritingAtomic error:&error]);
    ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, missing, ENOENT);
    ASSERT_TRUE(![data writeToFile:top options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, top, EISDIR);
    ASSERT_TRUE(![data writeToURL:[NSURL URLWithString:@"http://h.com/x"] options:0 error:&error]);
    ASSERT_STR_EQ(error.domain.UTF8String, "NSCocoaErrorDomain");
    ASSERT_EQ(error.code, NSFileWriteUnsupportedSchemeError);
    ASSERT_STR_EQ([error.userInfo[NSURLErrorKey] absoluteString].UTF8String, "http://h.com/x");
    ASSERT_EQ(error.userInfo.count, 1);

    /* without overwriting: a file which is there is an error */
    NSString *file = [top stringByAppendingPathComponent:@"f.bin"];
    ASSERT_TRUE([data writeToFile:file options:NSDataWritingWithoutOverwriting error:&error]);
    ASSERT_TRUE(![data writeToFile:file options:NSDataWritingWithoutOverwriting error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteFileExistsError, file, EEXIST);
    ASSERT_TRUE([[NSData dataWithContentsOfFile:file] isEqualToData:data]);

    /* reading to the end of a file and an empty file */
    ASSERT_TRUE([[NSData data] writeToFile:file atomically:YES]);
    NSData *empty = [NSData dataWithContentsOfFile:file options:0 error:&error];
    ASSERT_TRUE(empty != nil);
    ASSERT_EQ(empty.length, 0);
    ASSERT_TRUE([[NSFileManager defaultManager] removeItemAtPath:top error:NULL]);
}

/* An atomic write replaces the file in one step: the old one stays as it was until the new one is complete, and no
   other file is left in the folder */
static void test_data_atomic_write_replaces_the_file(void) {
    NSString *top = fresh_folder(@"atomic");
    NSString *file = [top stringByAppendingPathComponent:@"f.txt"];
    ASSERT_TRUE(write_text(file, "old contents"));
#ifndef _WIN32
    ASSERT_EQ(chmod(file.UTF8String, 0600), 0);
    FILE *reader = fopen(file.UTF8String, "rb"); /* holds the old file */
    ASSERT_TRUE(reader != NULL);
#endif
    NSData *data = [NSData dataWithBytes:"new" length:3];
    NSError *error = nil;
    ASSERT_TRUE([data writeToFile:file options:NSDataWritingAtomic error:&error]);
    ASSERT_NIL(error);
    ASSERT_TRUE([[NSData dataWithContentsOfFile:file] isEqualToData:data]);
#ifndef _WIN32
    char old[32] = { 0 };
    size_t n = fread(old, 1, sizeof old - 1, reader);
    fclose(reader);
    ASSERT_EQ(n, strlen("old contents")); /* (written in place, the old file would have been cut) */
    struct stat st;
    ASSERT_EQ(stat(file.UTF8String, &st), 0);
    ASSERT_EQ(st.st_mode & 0777, 0600);
#endif
    ASSERT_TRUE([data writeToURL:[NSURL fileURLWithPath:[top stringByAppendingPathComponent:@"g.txt"]] atomically:YES]);
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:top error:NULL];
    ASSERT_EQ(names.count, 2);
    ASSERT_TRUE([names containsObject:@"f.txt"] && [names containsObject:@"g.txt"]);
    ASSERT_TRUE([[NSFileManager defaultManager] removeItemAtPath:top error:NULL]);
}

#ifndef _WIN32
/* An atomic write to a symbolic link replaces the link: what it leads to keeps its contents and permissions, and the new
   file has those of the link (0777 less the umask), as on macOS. A plain write goes through the link. */
static void test_data_atomic_write_replaces_a_symbolic_link(void) {
    NSString *top = fresh_folder(@"atomic link");
    NSString *target = [top stringByAppendingPathComponent:@"target"];
    NSString *link = [top stringByAppendingPathComponent:@"link"];
    NSData *data = [NSData dataWithBytes:"new" length:3];
    struct stat st;
    ASSERT_TRUE(write_text(target, "old"));
    ASSERT_EQ(chmod(target.UTF8String, 0600), 0);
    ASSERT_EQ(symlink("target", link.UTF8String), 0);
    ASSERT_TRUE([data writeToFile:link options:0 error:NULL]);
    ASSERT_DATA([NSData dataWithContentsOfFile:target], "new", 3);
    ASSERT_TRUE(lstat(link.UTF8String, &st) == 0 && S_ISLNK(st.st_mode));

    ASSERT_TRUE(write_text(target, "old"));
    mode_t mask = umask(022);
    ASSERT_TRUE([data writeToFile:link options:NSDataWritingAtomic error:NULL]);
    umask(mask);
    ASSERT_TRUE(lstat(link.UTF8String, &st) == 0 && S_ISREG(st.st_mode));
    ASSERT_EQ(st.st_mode & 07777, 0755);
    ASSERT_DATA([NSData dataWithContentsOfFile:link], "new", 3);
    ASSERT_DATA([NSData dataWithContentsOfFile:target], "old", 3);
    ASSERT_TRUE(stat(target.UTF8String, &st) == 0 && (st.st_mode & 07777) == 0600);

    /* a link to nothing: replaced too */
    NSString *dangling = [top stringByAppendingPathComponent:@"dangling"];
    ASSERT_EQ(symlink("nothing", dangling.UTF8String), 0);
    ASSERT_TRUE([data writeToFile:dangling options:NSDataWritingAtomic error:NULL]);
    ASSERT_TRUE(lstat(dangling.UTF8String, &st) == 0 && S_ISREG(st.st_mode));
    ASSERT_EQ([[NSFileManager defaultManager] contentsOfDirectoryAtPath:top error:NULL].count, 3);

    /* a link to a directory: replaced too, the directory keeps what is in it; a plain write fails */
    NSString *directory = [top stringByAppendingPathComponent:@"directory"];
    NSString *inside = [directory stringByAppendingPathComponent:@"inside"];
    NSString *toDirectory = [top stringByAppendingPathComponent:@"to directory"];
    ASSERT_EQ(mkdir(directory.UTF8String, 0755), 0);
    ASSERT_TRUE(write_text(inside, "keep"));
    ASSERT_EQ(symlink("directory", toDirectory.UTF8String), 0);
    NSError *error = nil;
    ASSERT_TRUE(![data writeToFile:toDirectory options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, toDirectory, EISDIR);
    ASSERT_TRUE(lstat(toDirectory.UTF8String, &st) == 0 && S_ISLNK(st.st_mode));
    ASSERT_TRUE([data writeToFile:toDirectory options:NSDataWritingAtomic error:NULL]);
    ASSERT_TRUE(lstat(toDirectory.UTF8String, &st) == 0 && S_ISREG(st.st_mode));
    ASSERT_DATA([NSData dataWithContentsOfFile:toDirectory], "new", 3);
    ASSERT_DATA([NSData dataWithContentsOfFile:inside], "keep", 4);
    ASSERT_EQ([[NSFileManager defaultManager] contentsOfDirectoryAtPath:top error:NULL].count, 5);
    ASSERT_TRUE([[NSFileManager defaultManager] removeItemAtPath:top error:NULL]);
}
#endif

/* -[NSString writeToFile:atomically:encoding:error:]: the bytes, the replaced file, its permissions and the errors, as on
   macOS */
static void test_string_is_written_to_a_file(void) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *top = fresh_folder(@"string files");
    for (int atomically = 0; atomically < 2; atomically++) {
        NSString *file = [top stringByAppendingPathComponent:atomically ? @"atomic" : @"plain \u00e9"];
        NSError *error = nil;
        ASSERT_TRUE([@"a\u00e9\U0001F600" writeToFile:file atomically:atomically encoding:NSUTF8StringEncoding error:&error]);
        ASSERT_NIL(error);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "a\xc3\xa9\xf0\x9f\x98\x80", 7);
#ifndef _WIN32
        ASSERT_EQ(chmod(file.UTF8String, 0600), 0);
#endif
        ASSERT_TRUE([@"2" writeToFile:file atomically:atomically encoding:NSUTF8StringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "2", 1);
        struct stat st;
#ifndef _WIN32
        ASSERT_EQ(stat(file.UTF8String, &st), 0);
        ASSERT_EQ(st.st_mode & 07777, 0600);
#endif
        ASSERT_TRUE([@"a\u00e9" writeToFile:file atomically:atomically encoding:NSUTF16StringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "\xff\xfe" "a\0\xe9\0", 6);
        ASSERT_TRUE([@"a\u00e9" writeToFile:file atomically:atomically encoding:NSUTF16LittleEndianStringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "a\0\xe9\0", 4);
        ASSERT_TRUE([@"a\u00e9" writeToFile:file atomically:atomically encoding:NSUTF16BigEndianStringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "\0a\0\xe9", 4);
        ASSERT_TRUE([@"" writeToFile:file atomically:atomically encoding:NSUTF8StringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "", 0);

        ASSERT_TRUE([@"a\u00e9" writeToFile:file atomically:atomically encoding:NSISOLatin1StringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "a\xe9", 2);
        ASSERT_STR_EQ([NSString stringWithContentsOfFile:file encoding:NSISOLatin1StringEncoding error:NULL].UTF8String, "a\u00e9");
        ASSERT_NIL([NSString stringWithContentsOfFile:file encoding:9999 error:&error]);
        ASSERT_EQ(error.code, NSFileReadInapplicableStringEncodingError);
        ASSERT_EQ([error.userInfo[NSStringEncodingErrorKey] integerValue], 9999);
        ASSERT_STR_EQ([error.userInfo[NSFilePathErrorKey] UTF8String], file.UTF8String);
        ASSERT_TRUE([@"ab" writeToFile:file atomically:atomically encoding:NSASCIIStringEncoding error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "ab", 2);

        /* the errors; the file there stays as it was */
        ASSERT_TRUE([@"keep" writeToFile:file atomically:atomically encoding:NSUTF8StringEncoding error:NULL]);
        ASSERT_TRUE(![@"\u00e9" writeToFile:file atomically:atomically encoding:1 /* ASCII */ error:&error]);
        ASSERT_STR_EQ(error.domain.UTF8String, "NSCocoaErrorDomain");
        ASSERT_EQ(error.code, NSFileWriteInapplicableStringEncodingError);
        ASSERT_EQ([error.userInfo[NSStringEncodingErrorKey] integerValue], 1);
        ASSERT_STR_EQ([error.userInfo[NSFilePathErrorKey] UTF8String], file.UTF8String);
        ASSERT_NIL(error.userInfo[NSUnderlyingErrorKey]);
        ASSERT_NIL(error.userInfo[NSURLErrorKey]);
        ASSERT_TRUE(![@"x" writeToFile:file atomically:atomically encoding:9999 error:NULL]);
        ASSERT_DATA([NSData dataWithContentsOfFile:file], "keep", 4);
        NSString *missing = [top stringByAppendingPathComponent:@"no/x"];
        ASSERT_TRUE(![@"x" writeToFile:missing atomically:atomically encoding:NSUTF8StringEncoding error:&error]);
        ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, missing, ENOENT);
        ASSERT_TRUE(![@"x" writeToFile:top atomically:atomically encoding:NSUTF8StringEncoding error:&error]);
        ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, top, EISDIR);
        NSString *underFile = [file stringByAppendingPathComponent:@"x"];
        ASSERT_TRUE(![@"x" writeToFile:underFile atomically:atomically encoding:NSUTF8StringEncoding error:&error]);
        ASSERT_FILE_ERROR(error, NSFileWriteUnknownError, underFile, ENOTDIR);
        ASSERT_TRUE(![@"x" writeToFile:@"" atomically:atomically encoding:NSUTF8StringEncoding error:&error]);
        ASSERT_FILE_ERROR(error, NSFileNoSuchFileError, @"", ENOENT);

        /* a read-only file is replaced when it is written atomically, and stays read-only */
        if (atomically) {
            ASSERT_EQ(chmod(file.UTF8String, 0444), 0);
            ASSERT_TRUE([@"over" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
            ASSERT_DATA([NSData dataWithContentsOfFile:file], "over", 4);
            ASSERT_EQ(stat(file.UTF8String, &st), 0);
            ASSERT_EQ(st.st_mode & 0222, 0);
            ASSERT_EQ(chmod(file.UTF8String, 0644), 0);
        }
    }
    ASSERT_EQ([files contentsOfDirectoryAtPath:top error:NULL].count, 2); /* (no temporary file is left) */
    ASSERT_TRUE([files removeItemAtPath:top error:NULL]);
}

#ifdef __linux__
/* A failure which shows only when the file is closed (the buffered bytes cannot be written) fails the write */
static void test_data_write_fails_when_closing_fails(void) {
    NSError *error = nil;
    ASSERT_TRUE(![[NSData dataWithBytes:"abc" length:3] writeToFile:@"/dev/full" options:0 error:&error]);
    ASSERT_FILE_ERROR(error, NSFileWriteOutOfSpaceError, @"/dev/full", ENOSPC);
}
#endif

/* NSError keeps its user info; its description is that of macOS */
static void test_error_user_info_and_description(void) {
    NSError *mine = [NSError errorWithDomain:@"X" code:5 userInfo:@{ NSLocalizedDescriptionKey : @"Mine" }];
    ASSERT_STR_EQ(mine.localizedDescription.UTF8String, "Mine");
    ASSERT_STR_EQ([mine.userInfo[NSLocalizedDescriptionKey] UTF8String], "Mine");
    NSError *plain = [NSError errorWithDomain:@"X" code:5 userInfo:nil];
    ASSERT_TRUE(plain.userInfo != nil && plain.userInfo.count == 0);
    ASSERT_STR_EQ(plain.localizedDescription.UTF8String, "The operation couldn\u2019t be completed. (X error 5.)");
    NSError *posix = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOENT userInfo:nil];
    NSString *expected = [NSString stringWithFormat:@"The operation couldn\u2019t be completed. %s", strerror(ENOENT)];
    ASSERT_STR_EQ(posix.localizedDescription.UTF8String, expected.UTF8String);
    ASSERT_STR_EQ(NSCocoaErrorDomain.UTF8String, "NSCocoaErrorDomain");
    ASSERT_STR_EQ(NSUnderlyingErrorKey.UTF8String, "NSUnderlyingError");
    ASSERT_STR_EQ(NSFilePathErrorKey.UTF8String, "NSFilePath");
}

/* copy and mutableCopy give a set of its own, equality, ranges, bulk add and remove, and shifting for inserted rows */
static void test_index_set_copies_and_bulk_operations(void) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    [set addIndex:1];
    [set addIndex:3];
    NSMutableIndexSet *mutable = [set mutableCopy];
    [mutable addIndex:0];
    ASSERT_EQ(set.count, 2);     /* the copy is not the set */
    ASSERT_EQ(mutable.count, 3);
    NSIndexSet *frozen = [set copy];
    [set addIndex:7];
    ASSERT_EQ(frozen.count, 2);  /* nor is an immutable copy of a mutable set */
    ASSERT_TRUE([frozen isEqualToIndexSet:[NSIndexSet indexSetWithIndex:1]] == NO);
    NSMutableIndexSet *same = [NSMutableIndexSet indexSet];
    [same addIndex:1];
    [same addIndex:3];
    ASSERT_TRUE([frozen isEqualToIndexSet:same]);
    ASSERT_TRUE(![frozen isEqualToIndexSet:set]);
    ASSERT_TRUE([[NSIndexSet indexSet] isEqualToIndexSet:[NSIndexSet indexSet]]);

    NSMutableIndexSet *bulk = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 10)];
    ASSERT_EQ([bulk countOfIndexesInRange:NSMakeRange(2, 5)], 5);
    ASSERT_EQ([bulk countOfIndexesInRange:NSMakeRange(8, 10)], 2);
    ASSERT_EQ([bulk countOfIndexesInRange:NSMakeRange(20, 4)], 0);
    [bulk removeIndexesInRange:NSMakeRange(2, 3)];
    ASSERT_EQ(bulk.count, 7);
    ASSERT_TRUE(![bulk containsIndex:3]);
    [bulk removeIndexes:same]; /* (1 is in the set, 3 is not) */
    ASSERT_EQ(bulk.count, 6);
    [bulk addIndexes:same];
    ASSERT_EQ(bulk.count, 8);
    ASSERT_TRUE([bulk containsIndex:3]);

    /* two rows are inserted at 4: what is at 4 or after moves by 2; one is removed at 1: those after move back */
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    [rows addIndex:2];
    [rows addIndex:4];
    [rows addIndex:9];
    [rows shiftIndexesStartingAtIndex:4 by:2];
    ASSERT_TRUE([rows containsIndex:2] && [rows containsIndex:6] && [rows containsIndex:11]);
    ASSERT_EQ(rows.count, 3);
    [rows shiftIndexesStartingAtIndex:2 by:-1];
    ASSERT_TRUE([rows containsIndex:1] && [rows containsIndex:5] && [rows containsIndex:10]);
}

/* An index set of many indexes is built, searched and shrunk by bisection, not by scanning */
static void test_index_set_with_many_indexes(void) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    const NSUInteger n = 200000;
    for (NSUInteger i = 0; i < n; i++) {
        [set addIndex:i * 2]; /* in order: appended */
    }
    for (NSUInteger i = 1000; i > 0; i--) {
        [set addIndex:i * 2 - 1]; /* in between, from the end */
    }
    ASSERT_EQ(set.count, n + 1000);
    ASSERT_EQ(set.firstIndex, 0);
    ASSERT_EQ(set.lastIndex, (n - 1) * 2);
    for (NSUInteger i = 0; i < n * 2; i += 997) {
        ASSERT_TRUE([set containsIndex:i] == (i % 2 == 0 || i < 2000));
    }
    ASSERT_TRUE(![set containsIndex:n * 2]);
    ASSERT_EQ([set indexGreaterThanIndex:41], 42);
    ASSERT_EQ([set indexGreaterThanIndex:(n - 1) * 2], NSNotFound);
    ASSERT_EQ([set indexGreaterThanIndex:NSUIntegerMax], NSNotFound);
    for (NSUInteger i = 1000; i > 0; i--) {
        [set removeIndex:i * 2 - 1]; /* the odd ones, from the end */
    }
    ASSERT_EQ(set.count, n);
    ASSERT_TRUE(![set containsIndex:7]);
    ASSERT_TRUE([set containsIndex:8]);
    ASSERT_EQ([set indexGreaterThanIndex:7], 8);
    [set removeIndex:5]; /* not there */
    ASSERT_EQ(set.count, n);
}

/* Values with the same type and contents are equal, so that an array finds one and a set holds one */
static void test_values_with_the_same_contents_are_equal(void) {
    int a[8];
    NSArray<NSValue *> *values = @[
        [NSValue valueWithPointer:&a[0]], [NSValue valueWithPointer:&a[4]], [NSValue valueWithPointer:NULL],
        [NSValue valueWithRange:NSMakeRange(1, 2)], [NSValue valueWithRange:NSMakeRange(2, 1)],
        [NSValue valueWithPoint:NSMakePoint(1, 2)], [NSValue valueWithPoint:NSMakePoint(1, 3)],
        [NSValue valueWithSize:NSMakeSize(1, 2)], [NSValue valueWithRect:NSMakeRect(1, 2, 3, 4)],
        [NSValue valueWithRect:NSMakeRect(1, 2, 3, 5)], [NSValue valueWithEdgeInsets:NSEdgeInsetsMake(1, 2, 3, 4)],
    ];
    NSArray<NSValue *> *same = @[
        [NSValue valueWithPointer:&a[0]], [NSValue valueWithPointer:&a[4]], [NSValue valueWithPointer:NULL],
        [NSValue valueWithRange:NSMakeRange(1, 2)], [NSValue valueWithRange:NSMakeRange(2, 1)],
        [NSValue valueWithPoint:NSMakePoint(1, 2)], [NSValue valueWithPoint:NSMakePoint(1, 3)],
        [NSValue valueWithSize:NSMakeSize(1, 2)], [NSValue valueWithRect:NSMakeRect(1, 2, 3, 4)],
        [NSValue valueWithRect:NSMakeRect(1, 2, 3, 5)], [NSValue valueWithEdgeInsets:NSEdgeInsetsMake(1, 2, 3, 4)],
    ];
    for (NSUInteger i = 0; i < values.count; i++) {
        for (NSUInteger j = 0; j < same.count; j++) {
            ASSERT_TRUE([values[i] isEqual:same[j]] == (i == j));
        }
        ASSERT_EQ(values[i].hash, same[i].hash);
        ASSERT_EQ([values indexOfObject:same[i]], i);
        ASSERT_TRUE(![values[i] isEqual:@1] && ![@1 isEqual:values[i]] && ![values[i] isEqual:nil]);
    }
    ASSERT_EQ([NSSet setWithArray:[values arrayByAddingObject:same[0]]].count, values.count);

    NSValue *zero = [NSValue valueWithPoint:NSMakePoint(0, 0)];
    NSValue *negativeZero = [NSValue valueWithPoint:NSMakePoint(-0.0, 0)];
    ASSERT_TRUE([zero isEqual:negativeZero]);
    ASSERT_EQ(zero.hash, negativeZero.hash);

    NSMutableArray<NSValue *> *array = [values mutableCopy];
    [array removeObject:same[1]];
    ASSERT_EQ(array.count, values.count - 1);
}

void run_foundation_tests(void) {
    RUN_TEST(test_values_with_the_same_contents_are_equal);
    RUN_TEST(test_index_set_copies_and_bulk_operations);
    RUN_TEST(test_index_set_with_many_indexes);
#ifdef _WIN32
    RUN_TEST(test_nsurl_windows_paths);
#endif
    RUN_TEST(test_nsurl_file_paths_are_encoded);
    RUN_TEST(test_nsurl_strings_are_parsed);
    RUN_TEST(test_nsurl_appending_components);
    RUN_TEST(test_nsurl_on_the_file_system);
    RUN_TEST(test_nsurl_parts_of_network_addresses);
    RUN_TEST(test_nsurl_paths_with_repeated_separators);
    RUN_TEST(test_nsstring_path_methods_with_repeated_separators);
    RUN_TEST(test_nsstring_indexes_are_utf16_units);
    RUN_TEST(test_file_manager_as_on_macos);
#ifndef _WIN32
    RUN_TEST(test_file_manager_removes_links_not_their_targets);
#endif
    RUN_TEST(test_data_file_errors_as_on_macos);
    RUN_TEST(test_data_atomic_write_replaces_the_file);
#ifndef _WIN32
    RUN_TEST(test_data_atomic_write_replaces_a_symbolic_link);
#endif
    RUN_TEST(test_string_is_written_to_a_file);
#ifdef __linux__
    RUN_TEST(test_data_write_fails_when_closing_fails);
#endif
    RUN_TEST(test_error_user_info_and_description);
    RUN_TEST(test_scratch_folder_is_absolute_and_of_this_run);
    RUN_TEST(test_nsobject_basics);
    RUN_TEST(test_perform_selector_result);
    RUN_TEST(test_nsstring_tiny_literals);
    RUN_TEST(test_nsstring_constant_literals);
    RUN_TEST(test_nsstring_heap_strings);
    RUN_TEST(test_nsstring_operations_and_format);
    RUN_TEST(test_nsstring_format_of_pointers);
    RUN_TEST(test_nsstring_format_wide_numbers);
    RUN_TEST(test_nsstring_format_of_strings);
    RUN_TEST(test_nsstring_format_width_and_precision_arguments);
    RUN_TEST(test_nsstring_format_of_numbers);
    RUN_TEST(test_nsstring_format_of_other_text);
    RUN_TEST(test_nsmutablestring_constructors_are_mutable);
    RUN_TEST(test_collections_and_indexset);
    RUN_TEST(test_sort_comparator_magnitude_and_stability);
    RUN_TEST(test_sort_of_any_length_is_stable_and_quick);
    RUN_TEST(test_notifications_json_and_undo);
    RUN_TEST(test_keyed_archiver_roundtrip);
    RUN_TEST(test_keyed_archiver_secure_class_check);
    RUN_TEST(test_keyed_archiver_class_of_the_root);
    RUN_TEST(test_user_defaults_persistence);
    RUN_TEST(test_user_defaults_objects_of_a_suite_share_their_values);
    RUN_TEST(test_user_defaults_values);
#ifndef __APPLE__
    RUN_TEST(test_user_defaults_save_by_themselves);
    RUN_TEST(test_user_defaults_keep_the_changes_of_others);
    RUN_TEST(test_user_defaults_files_which_fail);
#endif
    RUN_TEST(test_user_defaults_of_several_processes);
    RUN_TEST(test_only_decimal_numbers_are_read);
    RUN_TEST(test_reading_numbers_in_a_locale_with_a_decimal_comma);
    RUN_TEST(test_writing_numbers_in_a_locale_with_a_decimal_comma);
    RUN_TEST(test_json_numbers_in_a_locale_with_a_decimal_comma);
    RUN_TEST(test_nscache_cost_limit);
    RUN_TEST(test_nscache_drops_the_object_not_used_for_the_longest_time);
    RUN_TEST(test_foundation_extras_and_geometry);
    RUN_TEST(test_nshashtable_fast_enumeration);
    RUN_TEST(test_nshashtable_holds_its_objects_weakly);
    RUN_TEST(test_nshashtable_enumeration_keeps_objects_alive);
    RUN_TEST(test_nshashtable_methods);
    RUN_TEST(test_nshashtable_from_init_retains);
    RUN_TEST(test_kvc_and_kvo);
    RUN_TEST(test_kvc_structs);
    RUN_TEST(test_kvo_structs);
    RUN_TEST(test_kvo_other_values_arrive_undamaged);
}
