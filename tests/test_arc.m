/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import "test_harness.h"

static int g_dealloc_count = 0;

@interface TrackedObject : NSObject
@property (nonatomic, assign) NSInteger tag;
@property (nonatomic, strong) TrackedObject *child;
@end

@implementation TrackedObject

+ (instancetype)trackedWithTag:(NSInteger)tag {
    TrackedObject *obj = [[TrackedObject alloc] init];
    obj.tag = tag;
    return obj;
}

- (void)dealloc {
    g_dealloc_count++;
}

@end

static void test_arc_scope_dealloc(void) {
    g_dealloc_count = 0;
    {
        TrackedObject *obj = [[TrackedObject alloc] init];
        obj.tag = 1;
        ASSERT_EQ(g_dealloc_count, 0);
    }
    ASSERT_EQ(g_dealloc_count, 1);
}

static void test_arc_strong_ivar_cxx_destruct(void) {
    g_dealloc_count = 0;
    {
        TrackedObject *parent = [[TrackedObject alloc] init];
        parent.child = [[TrackedObject alloc] init];
        ASSERT_EQ(g_dealloc_count, 0);
    }
    /* Both parent and child must be deallocated via .cxx_destruct */
    ASSERT_EQ(g_dealloc_count, 2);
}

static void test_arc_autoreleasepool_drains(void) {
    g_dealloc_count = 0;
    @autoreleasepool {
        /* Factory method returns autoreleased object */
        TrackedObject *obj = [TrackedObject trackedWithTag:42];
        ASSERT_EQ(obj.tag, 42);
        ASSERT_EQ(g_dealloc_count, 0);
        obj = nil;
        /* Still held by the autorelease pool until pool exits */
        ASSERT_EQ(g_dealloc_count, 0);
    }
    ASSERT_EQ(g_dealloc_count, 1);
}

static void test_arc_weak_zeroing(void) {
    g_dealloc_count = 0;
    __weak TrackedObject *weakRef = nil;

    {
        TrackedObject *strongRef = [[TrackedObject alloc] init];
        weakRef = strongRef;
        ASSERT_TRUE(weakRef == strongRef);
        ASSERT_EQ(g_dealloc_count, 0);
    }

    ASSERT_EQ(g_dealloc_count, 1);
    ASSERT_TRUE(weakRef == nil);
}

static void test_arc_property_reassignment_releases_old(void) {
    g_dealloc_count = 0;
    {
        TrackedObject *holder = [[TrackedObject alloc] init];
        holder.child = [[TrackedObject alloc] init];
        ASSERT_EQ(g_dealloc_count, 0);

        /* Replacing child must release the previous child immediately */
        holder.child = [[TrackedObject alloc] init];
        ASSERT_EQ(g_dealloc_count, 1);
    }
    /* Holder + second child deallocated */
    ASSERT_EQ(g_dealloc_count, 3);
}

void run_arc_tests(void) {
    RUN_TEST(test_arc_scope_dealloc);
    RUN_TEST(test_arc_strong_ivar_cxx_destruct);
    RUN_TEST(test_arc_autoreleasepool_drains);
    RUN_TEST(test_arc_weak_zeroing);
    RUN_TEST(test_arc_property_reassignment_releases_old);
}
