/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#ifdef _WIN32
extern void _CRDispatchBridgeInstall(void);
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import <AppKit/AppKit.h>
#import <AppKit/gtk/_cr_gtk.h>
#endif
#import "test_harness.h"

/* The application's start connects the main queue to the main loop; pumping runs the loop for about 10 ms */
static void cr_test_start_main_loop(void) {
#ifdef _WIN32
    _CRDispatchBridgeInstall();
#else
    [NSApplication sharedApplication];
#endif
}

static void cr_test_pump_main_loop(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(10);
#else
    while (g_main_context_pending(NULL)) {
        g_main_context_iteration(NULL, FALSE);
    }
    g_usleep(10000);
#endif
}

static void test_dispatch_once_and_serial_sync(void) {
    static dispatch_once_t onceToken;
    __block int onceCount = 0;
    for (int i = 0; i < 5; i++) {
        dispatch_once(&onceToken, ^{
            onceCount++;
        });
    }
    ASSERT_EQ(onceCount, 1);

    dispatch_queue_t serial = dispatch_queue_create("com.apekitten.test.serial", DISPATCH_QUEUE_SERIAL);
    __block int acc = 0;
    for (int i = 1; i <= 10; i++) {
        dispatch_async(serial, ^{
            acc += i;
        });
    }
    dispatch_sync(serial, ^{
        /* Barrier: all prior async blocks on serial queue have completed */
    });
    ASSERT_EQ(acc, 55);
}

static void test_dispatch_semaphore_and_global_queue(void) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block int ran = 0;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        ran = 42;
        dispatch_semaphore_signal(sem);
    });
    long waitRes = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    ASSERT_EQ(waitRes, 0);
    ASSERT_EQ(ran, 42);
}

static void test_dispatch_main_queue_and_after_on_glib(void) {
    cr_test_start_main_loop();

    __block int mainRan = 0;
    __block int afterRan = 0;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            mainRan = 1;
        });
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        afterRan = 1;
    });

    for (int i = 0; i < 100 && !(mainRan && afterRan); i++) {
        cr_test_pump_main_loop();
    }

    ASSERT_EQ(mainRan, 1);
    ASSERT_EQ(afterRan, 1);
}

static void test_dispatch_block_cancel(void) {
    dispatch_queue_t q = dispatch_queue_create("com.apekitten.test.cancel", DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    __block int cancelledRan = 0;

    dispatch_async(q, ^{
        dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
    });

    dispatch_block_t blk = dispatch_block_create(0, ^{
        cancelledRan = 1;
    });
    dispatch_async(q, blk);
    dispatch_block_cancel(blk);
    dispatch_semaphore_signal(gate);

    dispatch_sync(q, ^{});
    ASSERT_EQ(cancelledRan, 0);
}

void run_dispatch_tests(void) {
    RUN_TEST(test_dispatch_once_and_serial_sync);
    RUN_TEST(test_dispatch_semaphore_and_global_queue);
    RUN_TEST(test_dispatch_main_queue_and_after_on_glib);
    RUN_TEST(test_dispatch_block_cancel);
}
