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

static int g_poolObjectsGone;
static void *volatile g_poolObject; /* (the compiler releases an object which nothing uses, without the pool) */

@interface CRPoolObject : NSObject
@end
@implementation CRPoolObject
- (void)dealloc { __atomic_add_fetch(&g_poolObjectsGone, 1, __ATOMIC_SEQ_CST); }
@end

/* As with AppKit, a block on a queue needs no pool of its own: what it autoreleases goes when the thread has done its work,
   not when the thread ends (or never) */
static void test_dispatch_queues_release_what_blocks_autorelease(void) {
    dispatch_queue_t queues[] = {
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0),
        dispatch_queue_create("com.apekitten.test.pool.serial", DISPATCH_QUEUE_SERIAL),
        dispatch_queue_create("com.apekitten.test.pool.concurrent", DISPATCH_QUEUE_CONCURRENT)
    };
    for (int q = 0; q < 3; q++) {
        g_poolObjectsGone = 0;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        for (int i = 0; i < 20; i++) {
            dispatch_async(queues[q], ^{
                __autoreleasing id object = [[CRPoolObject alloc] init];
                g_poolObject = (__bridge void *)object;
                dispatch_semaphore_signal(done);
            });
        }
        for (int i = 0; i < 20; i++) dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        dispatch_semaphore_t never = dispatch_semaphore_create(0);
        for (int i = 0; i < 100 && __atomic_load_n(&g_poolObjectsGone, __ATOMIC_SEQ_CST) < 20; i++) {
            dispatch_semaphore_wait(never, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC));
        }
        ASSERT_EQ(__atomic_load_n(&g_poolObjectsGone, __ATOMIC_SEQ_CST), 20);
    }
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

/* --- NSTimer and NSCondition (Foundation classes which ran only inside the application's tests so far) --- */

/* Runs the main loop until the condition holds (up to 10 s of wall clock, not a count of iterations) */
static BOOL cr_test_pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 1000; i++) {
        if (done()) return YES;
        cr_test_pump_main_loop();
    }
    return done();
}

/* Runs the main loop for about `ms` milliseconds: only for "nothing more happens" (a negative assertion follows) */
static void cr_test_pump_idle(int ms) {
    for (int i = 0; i < ms / 10; i++) cr_test_pump_main_loop();
}

@interface TestTimerTarget : NSObject
@property (nonatomic, assign) int ticks;
@property (nonatomic, strong) NSTimer *lastTimer;
@property (nonatomic, strong) id lastInfo;
- (void)tick:(NSTimer *)timer;
@end

@implementation TestTimerTarget
- (void)tick:(NSTimer *)timer {
    self.ticks++;
    self.lastTimer = timer;
    self.lastInfo = timer.userInfo;
}
@end

/* A timer which does not repeat fires once, hands itself to the block, and is not valid afterwards */
static void test_timer_one_shot_fires_once(void) {
    cr_test_start_main_loop();
    __block int fired = 0;
    __block NSTimer *seen = nil;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:NO block:^(NSTimer *t) {
        fired++;
        seen = t;
    }];
    ASSERT_TRUE(timer.valid);
    ASSERT_EQ(fired, 0); /* not from inside the call */
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return fired >= 1; }));
    ASSERT_EQ(fired, 1);
    ASSERT_TRUE(seen == timer);
    ASSERT_TRUE(!timer.valid);
    cr_test_pump_idle(100); /* negative: it must not fire again */
    ASSERT_EQ(fired, 1);
    [timer invalidate]; /* a timer which has ended: nothing */
    ASSERT_TRUE(!timer.valid);
}

/* A repeating timer fires again and again until it is invalidated; after that it is silent, and invalidating twice is harmless */
static void test_timer_repeats_until_invalidated(void) {
    cr_test_start_main_loop();
    __block int fired = 0;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *t) {
        (void)t;
        fired++;
    }];
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return fired >= 3; }));
    ASSERT_TRUE(timer.valid);
    [timer invalidate];
    ASSERT_TRUE(!timer.valid);
    int atInvalidation = fired;
    cr_test_pump_idle(100); /* negative: no more after invalidate */
    ASSERT_EQ(fired, atInvalidation);
    [timer invalidate];
    ASSERT_TRUE(!timer.valid);
}

/* A timer invalidated before it fires never fires */
static void test_timer_invalidated_before_it_fires(void) {
    cr_test_start_main_loop();
    __block int fired = 0;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:NO block:^(NSTimer *t) {
        (void)t;
        fired++;
    }];
    [timer invalidate];
    ASSERT_TRUE(!timer.valid);
    cr_test_pump_idle(150); /* negative: the interval passes, nothing fires */
    ASSERT_EQ(fired, 0);
}

/* A repeating timer which invalidates itself in its block fires no more */
static void test_timer_invalidates_itself_in_its_block(void) {
    cr_test_start_main_loop();
    __block int fired = 0;
    __block NSTimer *timer = nil;
    timer = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *t) {
        fired++;
        if (fired == 2) [t invalidate];
    }];
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return fired >= 2 && !timer.valid; }));
    cr_test_pump_idle(100); /* negative: no third call */
    ASSERT_EQ(fired, 2);
    ASSERT_TRUE(!timer.valid);
}

/* The target and selector form: the selector gets the timer, the user info comes with it, and a timer which does not
   repeat is invalid after the call */
static void test_timer_target_selector_and_user_info(void) {
    cr_test_start_main_loop();
    TestTimerTarget *target = [TestTimerTarget new];
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.01 target:target selector:@selector(tick:)
                                                    userInfo:@"payload" repeats:NO];
    ASSERT_TRUE([timer.userInfo isEqual:@"payload"]);
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return target.ticks >= 1; }));
    ASSERT_EQ(target.ticks, 1);
    ASSERT_TRUE(target.lastTimer == timer);
    ASSERT_TRUE([target.lastInfo isEqual:@"payload"]);
    ASSERT_TRUE(!timer.valid);
    cr_test_pump_idle(100); /* negative: once only */
    ASSERT_EQ(target.ticks, 1);

    /* a repeating one calls the target again and again, until it is invalidated */
    TestTimerTarget *shortLived = [TestTimerTarget new];
    NSTimer *repeating = [NSTimer scheduledTimerWithTimeInterval:0.01 target:shortLived selector:@selector(tick:)
                                                        userInfo:nil repeats:YES];
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return shortLived.ticks >= 2; }));
    [repeating invalidate];
}

/* timerWithTimeInterval: makes a timer which does not fire before it is in a run loop */
static void test_timer_waits_for_the_run_loop(void) {
    cr_test_start_main_loop();
    __block int fired = 0;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.02 repeats:NO block:^(NSTimer *t) {
        (void)t;
        fired++;
    }];
    TestTimerTarget *target = [TestTimerTarget new];
    NSTimer *targetTimer = [NSTimer timerWithTimeInterval:0.02 target:target selector:@selector(tick:)
                                                 userInfo:@"payload" repeats:NO];
    cr_test_pump_idle(200); /* negative: the interval passes, nothing fires */
    ASSERT_EQ(fired, 0);
    ASSERT_EQ(target.ticks, 0);
    ASSERT_TRUE(timer.valid);
    ASSERT_TRUE(targetTimer.valid);

    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    [[NSRunLoop currentRunLoop] addTimer:targetTimer forMode:NSRunLoopCommonModes];
    ASSERT_EQ(fired, 0); /* not from inside the call */
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return fired >= 1 && target.ticks >= 1; }));
    ASSERT_TRUE(!timer.valid);
    ASSERT_TRUE([target.lastInfo isEqual:@"payload"]);
    ASSERT_TRUE(target.lastTimer == targetTimer);
    /* a timer which has ended does not start again */
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    cr_test_pump_idle(150);
    ASSERT_EQ(fired, 1);
    ASSERT_EQ(target.ticks, 1);

    /* neither does one which was invalidated before it was added; without a run loop -fire still works */
    NSTimer *repeating = [NSTimer timerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) {
        (void)t;
        fired++;
    }];
    [repeating fire];
    ASSERT_EQ(fired, 2);
    ASSERT_TRUE(repeating.valid);
    [repeating invalidate];
    [[NSRunLoop currentRunLoop] addTimer:repeating forMode:NSDefaultRunLoopMode];
    cr_test_pump_idle(150);
    ASSERT_EQ(fired, 2);
    ASSERT_TRUE(!repeating.valid);
}

/* However often and for how many modes it is added, a timer fires once for each interval, and invalidating ends it */
static void test_timer_added_more_than_once(void) {
    cr_test_start_main_loop();
    __block int once = 0, repeated = 0, late = 0;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.02 repeats:NO block:^(NSTimer *t) {
        (void)t;
        once++;
    }];
    NSTimer *repeating = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *t) {
        (void)t;
        repeated++;
    }];
    NSTimer *lateTimer = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *t) {
        (void)t;
        late++;
    }];
    for (int i = 0; i < 2; i++) {
        for (NSTimer *t in @[ timer, repeating ]) {
            [[NSRunLoop currentRunLoop] addTimer:t forMode:NSDefaultRunLoopMode];
            [[NSRunLoop currentRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
        }
    }
    NSDate *start = [NSDate date];
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return repeated >= 4; }));
    ASSERT_TRUE(-[start timeIntervalSinceNow] > 0.7); /* 4 * 0.2 s: not twice as often */
    ASSERT_EQ(once, 1);
    [repeating invalidate];

    /* added too late for its first time: that one is at once, the next ones are on its schedule */
    ASSERT_EQ(late, 0);
    start = [NSDate date];
    [[NSRunLoop currentRunLoop] addTimer:lateTimer forMode:NSDefaultRunLoopMode];
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return late >= 1; }));
    ASSERT_TRUE(-[start timeIntervalSinceNow] < 0.18);
    ASSERT_TRUE(cr_test_pump_until(^BOOL { return late >= 4; }));
    ASSERT_TRUE(-[start timeIntervalSinceNow] > 0.5);
    [lateTimer invalidate];
    cr_test_pump_idle(300); /* negative: none of them goes on */
    ASSERT_EQ(repeated, 4);
    ASSERT_EQ(late, 4);
}

/* signal wakes one waiter, broadcast wakes all of them; a waiter holds the lock again when its wait returns */
static void test_condition_signal_and_broadcast(void) {
    NSCondition *condition = [NSCondition new];
    __block int waiting = 0, woken = 0, tickets = 0;
    __block BOOL go = NO;
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    for (int i = 0; i < 2; i++) {
        dispatch_async(queue, ^{
            [condition lock];
            waiting++;
            [condition broadcast];
            while (tickets == 0) [condition wait];
            tickets--;
            woken++;
            [condition broadcast];
            [condition unlock];
        });
    }
    [condition lock];
    while (waiting < 2) [condition wait];
    tickets = 1;
    [condition signal];
    while (woken < 1) [condition wait];
    int afterFirst = woken;
    tickets = 1;
    [condition signal];
    while (woken < 2) [condition wait];
    int afterSecond = woken;
    [condition unlock];
    ASSERT_EQ(afterFirst, 1);
    ASSERT_EQ(afterSecond, 2);

    /* broadcast: three waiters, all released by one call */
    waiting = 0;
    woken = 0;
    for (int i = 0; i < 3; i++) {
        dispatch_async(queue, ^{
            [condition lock];
            waiting++;
            [condition broadcast];
            while (!go) [condition wait];
            woken++;
            [condition broadcast];
            [condition unlock];
        });
    }
    [condition lock];
    while (waiting < 3) [condition wait];
    go = YES;
    [condition broadcast];
    while (woken < 3) [condition wait];
    int all = woken;
    [condition unlock];
    ASSERT_EQ(all, 3);
}

void run_dispatch_tests(void) {
    RUN_TEST(test_dispatch_once_and_serial_sync);
    RUN_TEST(test_dispatch_semaphore_and_global_queue);
    RUN_TEST(test_dispatch_queues_release_what_blocks_autorelease);
    RUN_TEST(test_dispatch_main_queue_and_after_on_glib);
    RUN_TEST(test_dispatch_block_cancel);
    RUN_TEST(test_timer_one_shot_fires_once);
    RUN_TEST(test_timer_repeats_until_invalidated);
    RUN_TEST(test_timer_invalidated_before_it_fires);
    RUN_TEST(test_timer_invalidates_itself_in_its_block);
    RUN_TEST(test_timer_target_selector_and_user_info);
    RUN_TEST(test_timer_waits_for_the_run_loop);
    RUN_TEST(test_timer_added_more_than_once);
    RUN_TEST(test_condition_signal_and_broadcast);
}
