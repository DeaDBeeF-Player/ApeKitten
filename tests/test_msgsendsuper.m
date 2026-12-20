/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * objc_msgSendSuper and objc_msgSendSuper_stret, called through function pointer casts the way non-ObjC code
 * (a C or Swift binding) has to call them. Suite "msgsendsuper" (--suite=msgsendsuper).
 */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "test_harness.h"

typedef struct {
    long a, b, c, d;
} BigStruct;

@interface SuperBase : NSObject
- (long)valueWith:(long)x and:(double)y;
- (double)half:(double)x;
- (BigStruct)bigWith:(long)x;
- (id)selfPointer;
@end

@implementation SuperBase
- (long)valueWith:(long)x and:(double)y {
    return x * 10 + (long)y;
}
- (double)half:(double)x {
    return x / 2;
}
- (BigStruct)bigWith:(long)x {
    return (BigStruct){x, x + 1, x + 2, x + 3};
}
- (id)selfPointer {
    return self;
}
@end

@interface SuperChild : SuperBase
@end

@implementation SuperChild
- (long)valueWith:(long)x and:(double)y {
    return -1;
}
- (double)half:(double)x {
    return -1;
}
- (BigStruct)bigWith:(long)x {
    return (BigStruct){-1, -1, -1, -1};
}
- (id)selfPointer {
    return nil;
}
@end

static void test_msgsendsuper_calls_superclass_method(void) {
    SuperChild *obj = [[SuperChild alloc] init];
    ASSERT_EQ([obj valueWith:3 and:4], -1);

    struct objc_super sup = { (__bridge id)(__bridge void *)obj, [SuperBase class] };
    long (*send)(struct objc_super *, SEL, long, double) =
        (long (*)(struct objc_super *, SEL, long, double))(void *)objc_msgSendSuper;
    ASSERT_EQ(send(&sup, @selector(valueWith:and:), 3, 4.0), 34);
}

static void test_msgsendsuper_passes_receiver_as_self(void) {
    SuperChild *obj = [[SuperChild alloc] init];
    struct objc_super sup = { (__bridge id)(__bridge void *)obj, [SuperBase class] };
    void *(*send)(struct objc_super *, SEL) = (void *(*)(struct objc_super *, SEL))(void *)objc_msgSendSuper;
    ASSERT_TRUE(send(&sup, @selector(selfPointer)) == (__bridge void *)obj);
}

static void test_msgsendsuper_fp_argument_and_return(void) {
    SuperChild *obj = [[SuperChild alloc] init];
    struct objc_super sup = { (__bridge id)(__bridge void *)obj, [SuperBase class] };
    double (*send)(struct objc_super *, SEL, double) =
        (double (*)(struct objc_super *, SEL, double))(void *)objc_msgSendSuper;
    ASSERT_TRUE(send(&sup, @selector(half:), 5.0) == 2.5);
}

static void test_msgsendsuper_stret(void) {
    SuperChild *obj = [[SuperChild alloc] init];
    struct objc_super sup = { (__bridge id)(__bridge void *)obj, [SuperBase class] };
    BigStruct (*send)(struct objc_super *, SEL, long) =
        (BigStruct (*)(struct objc_super *, SEL, long))(void *)objc_msgSendSuper_stret;
    BigStruct r = send(&sup, @selector(bigWith:), 7);
    ASSERT_EQ(r.a, 7);
    ASSERT_EQ(r.d, 10);
}

static void test_msgsendsuper_nil_receiver_returns_zero(void) {
    struct objc_super sup = { nil, [SuperBase class] };
    long (*send)(struct objc_super *, SEL, long, double) =
        (long (*)(struct objc_super *, SEL, long, double))(void *)objc_msgSendSuper;
    ASSERT_EQ(send(&sup, @selector(valueWith:and:), 3, 4.0), 0);
    ASSERT_EQ(send(NULL, @selector(valueWith:and:), 3, 4.0), 0);
}

void run_msgsendsuper_tests(void) {
    RUN_TEST(test_msgsendsuper_calls_superclass_method);
    RUN_TEST(test_msgsendsuper_passes_receiver_as_self);
    RUN_TEST(test_msgsendsuper_fp_argument_and_return);
    RUN_TEST(test_msgsendsuper_stret);
    RUN_TEST(test_msgsendsuper_nil_receiver_returns_zero);
}
