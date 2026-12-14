#import <Foundation/Foundation.h>
#import "test_harness.h"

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

static void test_nsstring_tiny_literals(void) {
    /* Short ASCII literals (<= 8 chars) are encoded as gnustep-2.0 tag-4 small objects */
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

    NSString *copied = [ok copy];
    ASSERT_STR_EQ([copied UTF8String], "OK");
}

static void test_nsstring_constant_literals(void) {
    /* Literals > 8 chars are emitted as NSConstantString structs */
    NSString *s = @"Hello from AppKitLinux";
    ASSERT_EQ([s length], 22);
    ASSERT_STR_EQ([s UTF8String], "Hello from AppKitLinux");

    NSString *copied = [s copy];
    ASSERT_STR_EQ([copied UTF8String], "Hello from AppKitLinux");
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

void run_foundation_tests(void) {
    RUN_TEST(test_nsobject_basics);
    RUN_TEST(test_nsstring_tiny_literals);
    RUN_TEST(test_nsstring_constant_literals);
    RUN_TEST(test_nsstring_heap_strings);
}
