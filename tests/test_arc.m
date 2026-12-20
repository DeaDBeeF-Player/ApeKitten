/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import "test_harness.h"
#include <time.h>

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

@interface WeakHolder : NSObject
@property (nonatomic, weak) TrackedObject *ref;
@end

@implementation WeakHolder
@end

/* Several references to one object: some are redirected or go away before the object does, the rest become nil */
static void test_arc_weak_many_references_to_one_object(void) {
    TrackedObject *other = [[TrackedObject alloc] init];
    NSMutableArray<WeakHolder *> *holders = [NSMutableArray new];
    @autoreleasepool {
        TrackedObject *target = [[TrackedObject alloc] init];
        for (int i = 0; i < 100; i++) {
            WeakHolder *holder = [WeakHolder new];
            holder.ref = target;
            [holders addObject:holder];
        }
        for (int i = 0; i < 100; i += 4) {
            holders[i].ref = nil;
            holders[i + 1].ref = other;
        }
        /* the holders in the middle and at the ends of the list of the target's references are destroyed */
        [holders removeObjectAtIndex:99];
        [holders removeObjectAtIndex:50];
        [holders removeObjectAtIndex:2];
        @autoreleasepool {
            ASSERT_TRUE(holders[2].ref == target);
        }
    }
    @autoreleasepool {
        NSUInteger toOther = 0;
        NSUInteger cleared = 0;
        for (WeakHolder *holder in holders) {
            toOther += holder.ref == other;
            cleared += holder.ref == nil;
        }
        ASSERT_EQ(toOther, 25);
        ASSERT_EQ(cleared, 72);
    }
}

/* Storing, destroying and clearing a weak reference doesn't depend on how many there are: a window has several per view,
   and building thousands of rows of an outline view took minutes when every store scanned all of them */
static void test_arc_weak_cost_does_not_grow_with_count(void) {
    enum { kCount = 100000 };
    static __weak TrackedObject *refs[kCount];
    clock_t start = clock();
    @autoreleasepool {
        TrackedObject *first = [[TrackedObject alloc] init];
        TrackedObject *second = [[TrackedObject alloc] init];
        for (int i = 0; i < kCount; i++) {
            refs[i] = first;
        }
        for (int i = 0; i < kCount; i++) {
            refs[i] = second;
        }
        for (int i = 0; i < kCount; i += 2) {
            refs[i] = nil;
        }
        /* objects which nothing refers to weakly go away while the table is full */
        for (int i = 0; i < kCount; i++) {
            @autoreleasepool {
                (void)[[TrackedObject alloc] init];
            }
        }
    }
    for (int i = 0; i < kCount; i++) {
        ASSERT_TRUE(refs[i] == nil);
    }
    /* about 0.1 s of CPU time; scanning all the references takes minutes */
    ASSERT_TRUE((double)(clock() - start) / CLOCKS_PER_SEC < 5);
}

void run_arc_tests(void) {
    RUN_TEST(test_arc_weak_many_references_to_one_object);
    RUN_TEST(test_arc_weak_cost_does_not_grow_with_count);
    RUN_TEST(test_arc_scope_dealloc);
    RUN_TEST(test_arc_strong_ivar_cxx_destruct);
    RUN_TEST(test_arc_autoreleasepool_drains);
    RUN_TEST(test_arc_weak_zeroing);
    RUN_TEST(test_arc_property_reassignment_releases_old);
}
