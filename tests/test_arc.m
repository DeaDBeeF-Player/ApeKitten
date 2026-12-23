/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import "test_harness.h"
#include <pthread.h>
#include <string.h>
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

typedef NSInteger (^NumberBlock)(void);

/* The runtime's functions under other names, which ARC does not forbid to call */
extern void *arc_test_retain(void *obj) __asm__("objc_retain");
extern void arc_test_release(void *obj) __asm__("objc_release");
extern void arc_test_store_strong(void **location, void *obj) __asm__("objc_storeStrong");

/* The compiler uses the result of objc_retain and its argument as the same pointer: for a block on the stack too, which
   has to stay there */
static void test_arc_retain_returns_its_argument_for_a_stack_block(void) {
    NSInteger number = g_dealloc_count;
    __unsafe_unretained NumberBlock block = ^NSInteger(void) { return number; };
    void *pointer;
    memcpy(&pointer, &block, sizeof pointer);
    ASSERT_TRUE(arc_test_retain(pointer) == pointer);
    arc_test_release(pointer);
    void *stored = NULL;
    arc_test_store_strong(&stored, pointer);
    ASSERT_TRUE(stored == pointer);
    arc_test_store_strong(&stored, NULL);
    ASSERT_TRUE(stored == NULL);
    ASSERT_EQ(block(), number);
}

static NSMutableArray *g_kept_blocks;

static void __attribute__((noinline)) keep_block(NumberBlock block) {
    [g_kept_blocks addObject:[block copy]];
}

/* Passes its block on inside another one, without a copy of its own. It is meant to be inlined: the fault showed only
   when the compiler saw the caller's loop and the retain of the captured block together. */
static inline __attribute__((always_inline)) void keep_wrapped(NumberBlock inner) {
    keep_block(^NSInteger(void) { return inner(); });
}

static void test_arc_blocks_of_a_loop_passed_on_in_a_block(void) {
    g_dealloc_count = 0;
    @autoreleasepool {
        g_kept_blocks = [NSMutableArray new];
        for (NSInteger i = 0; i < 5; i++) {
            for (NSInteger j = 0; j < 2; j++) {
                TrackedObject *object = [[TrackedObject alloc] init];
                object.tag = 100;
                keep_wrapped(^NSInteger(void) { return object.tag + i * 10 + j; });
            }
        }
        ASSERT_EQ(g_kept_blocks.count, 10);
        ASSERT_EQ(g_dealloc_count, 0);
        for (NSInteger n = 0; n < 10; n++) {
            NumberBlock block = g_kept_blocks[n];
            ASSERT_EQ(block(), 100 + n / 2 * 10 + n % 2);
        }
        g_kept_blocks = nil;
    }
    /* the blocks are gone, with what they captured */
    ASSERT_EQ(g_dealloc_count, 10);
}

/* The same with numbers only, which the compiler does not have to release after each round */
static void test_arc_blocks_of_a_loop_with_numbers(void) {
    @autoreleasepool {
        g_kept_blocks = [NSMutableArray new];
        for (NSInteger i = 0; i < 5; i++) {
            for (NSInteger j = 0; j < 2; j++) {
                keep_wrapped(^NSInteger(void) { return i * 10 + j; });
            }
        }
        ASSERT_EQ(g_kept_blocks.count, 10);
        for (NSInteger n = 0; n < 10; n++) {
            NumberBlock block = g_kept_blocks[n];
            ASSERT_EQ(block(), n / 2 * 10 + n % 2);
        }
        g_kept_blocks = nil;
    }
}

@interface BlockProperties : NSObject
@property (copy) NumberBlock atomicCopy;
@property (nonatomic, copy) NumberBlock nonatomicCopy;
@property (nonatomic, strong) id object;
@end

@implementation BlockProperties
@end

static void __attribute__((noinline)) fill_block_properties(BlockProperties *properties, NSInteger number) {
    TrackedObject *object = [[TrackedObject alloc] init];
    object.tag = number;
    properties.atomicCopy = ^NSInteger(void) { return object.tag + 1; };
    properties.nonatomicCopy = ^NSInteger(void) { return object.tag + 2; };
    properties.object = ^NSInteger(void) { return object.tag + 3; };
}

/* A property keeps the block when the function which made it has returned */
static void test_arc_block_properties_keep_a_heap_copy(void) {
    g_dealloc_count = 0;
    @autoreleasepool {
        BlockProperties *properties = [BlockProperties new];
        fill_block_properties(properties, 10);
        BlockProperties *others = [BlockProperties new];
        fill_block_properties(others, 20); /* uses the same part of the stack */
        ASSERT_EQ(properties.atomicCopy(), 11);
        ASSERT_EQ(properties.nonatomicCopy(), 12);
        ASSERT_EQ(((NumberBlock)properties.object)(), 13);
        ASSERT_EQ(g_dealloc_count, 0);
    }
    ASSERT_EQ(g_dealloc_count, 2);
}

#ifndef _WIN32
@interface TrackedParent : TrackedObject
@end

@implementation TrackedParent

/* Autoreleases another object while the thread's own are released */
- (void)dealloc {
    (void)[TrackedObject trackedWithTag:2];
}

@end

static void *autorelease_without_a_pool(void *unused) {
    (void)unused;
    (void)[TrackedParent trackedWithTag:1];
    TrackedParent *__autoreleasing parent = [[TrackedParent alloc] init];
    parent.tag = 3;
    @autoreleasepool { /* a pool of its own takes nothing from outside of it */
        (void)[TrackedObject trackedWithTag:4];
    }
    return NULL;
}
#endif

/* A thread which ends releases what was autoreleased outside of a pool */
static void test_arc_thread_end_releases_its_autoreleased_objects(void) {
#ifdef _WIN32
    SKIP_TEST("the objects stay on Windows: the end of a thread may come under the loader lock");
#else
    g_dealloc_count = 0;
    for (int i = 0; i < 20; i++) {
        pthread_t thread;
        ASSERT_EQ(pthread_create(&thread, NULL, autorelease_without_a_pool, NULL), 0);
        pthread_join(thread, NULL);
    }
    /* (+trackedWithTag: makes a TrackedObject whatever the class) */
    ASSERT_EQ(g_dealloc_count, 20 * 4);
#endif
}

void run_arc_tests(void) {
    RUN_TEST(test_arc_thread_end_releases_its_autoreleased_objects);
    RUN_TEST(test_arc_retain_returns_its_argument_for_a_stack_block);
    RUN_TEST(test_arc_blocks_of_a_loop_passed_on_in_a_block);
    RUN_TEST(test_arc_blocks_of_a_loop_with_numbers);
    RUN_TEST(test_arc_block_properties_keep_a_heap_copy);
    RUN_TEST(test_arc_weak_many_references_to_one_object);
    RUN_TEST(test_arc_weak_cost_does_not_grow_with_count);
    RUN_TEST(test_arc_scope_dealloc);
    RUN_TEST(test_arc_strong_ivar_cxx_destruct);
    RUN_TEST(test_arc_autoreleasepool_drains);
    RUN_TEST(test_arc_weak_zeroing);
    RUN_TEST(test_arc_property_reassignment_releases_old);
}
