/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The runtime while it changes: +initialize, class registration and class_addMethod against other threads which send
   messages and look classes up */

#import <Foundation/Foundation.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>
#import "test_harness.h"

extern id objc_msgSend(id self, SEL op, ...);

#define THREADS 8
#define METHODS_PER_THREAD 400
#define SHARED_METHODS 200
#define NEW_CLASSES 2000

static int g_go;
static int g_done;

static void wait_for_go(void) {
    while (!__atomic_load_n(&g_go, __ATOMIC_ACQUIRE)) {
    }
}

/* Runs `body` on THREADS threads which start together, and `meanwhile` (which may be NULL) on this one */
static void run_threads(void *(*body)(void *), void (*meanwhile)(void)) {
    pthread_t threads[THREADS];
    __atomic_store_n(&g_go, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&g_done, 0, __ATOMIC_RELEASE);
    for (intptr_t i = 0; i < THREADS; i++) {
        if (pthread_create(&threads[i], NULL, body, (void *)i) != 0) {
            abort();
        }
    }
    __atomic_store_n(&g_go, 1, __ATOMIC_RELEASE);
    if (meanwhile) {
        meanwhile();
    }
    __atomic_store_n(&g_done, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < THREADS; i++) {
        pthread_join(threads[i], NULL);
    }
}

/* --- +initialize --- */

static int g_base_initialized;
static int g_derived_initialized;
static int g_base_ready;
static int g_derived_ready;

@interface TestSlowBase : NSObject
+ (int)baseReady;
@end

@implementation TestSlowBase

+ (void)initialize {
    if (self == [TestSlowBase class]) { /* a message to the class from its own +initialize must not wait */
        __atomic_add_fetch(&g_base_initialized, 1, __ATOMIC_SEQ_CST);
        usleep(100000);
        g_base_ready = 1;
    }
}

+ (int)baseReady {
    return g_base_ready;
}

@end

@interface TestSlowDerived : TestSlowBase
+ (int)derivedReady;
@end

@implementation TestSlowDerived

+ (void)initialize {
    __atomic_add_fetch(&g_derived_initialized, 1, __ATOMIC_SEQ_CST);
    usleep(100000);
    g_derived_ready = 1;
}

+ (int)derivedReady {
    return g_derived_ready && [self baseReady];
}

@end

static int g_ready_results[THREADS];

static void *initialize_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    g_ready_results[index] = [TestSlowDerived derivedReady];
    return NULL;
}

static void test_runtime_threads_wait_for_initialize(void) {
    run_threads(initialize_body, NULL);
    ASSERT_EQ(g_base_initialized, 1);
    ASSERT_EQ(g_derived_initialized, 1);
    for (int i = 0; i < THREADS; i++) {
        ASSERT_EQ(g_ready_results[i], 1);
    }
}

/* --- class_addMethod --- */

static Class g_target;
static SEL g_own[THREADS][METHODS_PER_THREAD];
static SEL g_shared[SHARED_METHODS];
static int g_shared_added;

static long seven(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return 7;
}

static long send_long(id obj, SEL sel) {
    return ((long (*)(id, SEL))(void *)objc_msgSend)(obj, sel);
}

static void *add_method_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    for (int i = 0; i < METHODS_PER_THREAD; i++) {
        class_addMethod(g_target, g_own[index][i], (IMP)(void *)seven, "q16@0:8");
        if (i < SHARED_METHODS && class_addMethod(g_target, g_shared[i], (IMP)(void *)seven, "q16@0:8")) {
            __atomic_add_fetch(&g_shared_added, 1, __ATOMIC_SEQ_CST);
        }
    }
    return NULL;
}

static void test_runtime_threads_add_methods(void) {
    char name[64];
    for (int t = 0; t < THREADS; t++) {
        for (int i = 0; i < METHODS_PER_THREAD; i++) {
            snprintf(name, sizeof(name), "threadMethod%d_%d", t, i);
            g_own[t][i] = sel_registerName(name);
        }
    }
    for (int i = 0; i < SHARED_METHODS; i++) {
        snprintf(name, sizeof(name), "sharedMethod%d", i);
        g_shared[i] = sel_registerName(name);
    }
    g_target = objc_allocateClassPair([NSObject class], "TestAddTarget", 0);
    ASSERT_TRUE(g_target != Nil);
    objc_registerClassPair(g_target);

    run_threads(add_method_body, NULL);

    int missing = 0;
    for (int t = 0; t < THREADS; t++) {
        for (int i = 0; i < METHODS_PER_THREAD; i++) {
            missing += class_respondsToSelector(g_target, g_own[t][i]) ? 0 : 1;
        }
    }
    ASSERT_EQ(missing, 0);
    ASSERT_EQ(g_shared_added, SHARED_METHODS);
}

/* --- Messages and class lookups while classes and methods are added --- */

static SEL g_stable;
static id g_receiver;
static Class g_first_new_class;
static int g_reader_errors;

static void *reader_body(void *arg) {
    (void)arg;
    wait_for_go();
    while (!__atomic_load_n(&g_done, __ATOMIC_ACQUIRE)) {
        if (send_long(g_receiver, g_stable) != 7 || objc_getClass("TestNoSuchClass") != Nil
            || objc_getClass("TestNewClass0") != g_first_new_class) {
            __atomic_add_fetch(&g_reader_errors, 1, __ATOMIC_SEQ_CST);
        }
    }
    return NULL;
}

static void register_classes(void) {
    char name[64];
    for (int i = 1; i < NEW_CLASSES; i++) {
        snprintf(name, sizeof(name), "TestNewClass%d", i);
        Class cls = objc_allocateClassPair([NSObject class], name, 0);
        objc_registerClassPair(cls);
        snprintf(name, sizeof(name), "laterMethod%d", i);
        class_addMethod(object_getClass(g_receiver), sel_registerName(name), (IMP)(void *)seven, "q16@0:8");
    }
}

static void test_runtime_threads_read_while_registering(void) {
    Class cls = objc_allocateClassPair([NSObject class], "TestReadTarget", 0);
    ASSERT_TRUE(cls != Nil);
    g_stable = sel_registerName("stableMethod");
    ASSERT_TRUE(class_addMethod(cls, g_stable, (IMP)(void *)seven, "q16@0:8"));
    objc_registerClassPair(cls);
    g_receiver = class_createInstance(cls, 0);
    g_first_new_class = objc_allocateClassPair([NSObject class], "TestNewClass0", 0);
    objc_registerClassPair(g_first_new_class);

    run_threads(reader_body, register_classes);

    ASSERT_EQ(g_reader_errors, 0);
    ASSERT_TRUE(objc_getClass("TestNewClass1999") != Nil);
    g_receiver = nil;
}

void run_runtime_thread_tests(void) {
    RUN_TEST(test_runtime_threads_wait_for_initialize);
    RUN_TEST(test_runtime_threads_add_methods);
    RUN_TEST(test_runtime_threads_read_while_registering);
}
