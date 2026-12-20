/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The table of reference counts under churn: many short-lived objects, with a number of live ones which stays the
   same */

#import <Foundation/Foundation.h>
#include <objc/runtime.h>
#include <stdlib.h>
#import "test_harness.h"

/* Enough to use up every empty slot of a table many times larger than the one the earlier tests leave */
#define CHURN_OBJECTS 1000000

static void **g_blocks;
static int g_deallocs;

/* -dealloc which keeps the memory, so that each object has an address which no earlier one had */
static void keep_memory_dealloc(id self, SEL _cmd) {
    (void)_cmd;
    g_blocks[g_deallocs++] = (__bridge void *)self;
}

static void test_ref_table_churn(void) {
    Class cls = objc_allocateClassPair([NSObject class], "TestChurnTarget", 0);
    ASSERT_TRUE(cls != Nil);
    ASSERT_TRUE(class_addMethod(cls, sel_registerName("dealloc"), (IMP)(void *)keep_memory_dealloc, "v16@0:8"));
    objc_registerClassPair(cls);
    g_blocks = (void **)calloc(CHURN_OBJECTS, sizeof(void *));
    ASSERT_TRUE(g_blocks != NULL);

    int created = 0;
    int weak_left = 0;
    while (created < CHURN_OBJECTS && g_deallocs == created && !weak_left) {
        __weak id weak = nil;
        {
            id obj = class_createInstance(cls, 0);
            weak = obj;
        }
        created++;
        weak_left = weak != nil;
    }
    /* an object which the table does not have is never deallocated, and its weak references are not cleared */
    ASSERT_EQ(g_deallocs, created);
    ASSERT_EQ(weak_left, 0);
    ASSERT_EQ(created, CHURN_OBJECTS);

    for (int i = 0; i < g_deallocs; i++) {
        object_dispose((__bridge id)g_blocks[i]);
    }
    free(g_blocks);
}

void run_ref_table_tests(void) {
    RUN_TEST(test_ref_table_churn);
}
