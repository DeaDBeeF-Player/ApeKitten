/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Animations (NSAnimationContext, the animator of views and windows, the timing curves). Suite "animation"
 * (--suite=animation). The clock is the test's own, except in the tests of the backend's clock at the end.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRAnimation.h"
#import "../ApeKitten/QuartzCore/_CRTimingFunction.h"
#ifdef _WIN32
#import "win32/quiet_pump.h"
#endif
#include <math.h>
#include <pthread.h>

/* --- The curves --- */

static void test_timing_function_control_points(void) {
    float at[2];
    CAMediaTimingFunction *function = [CAMediaTimingFunction functionWithControlPoints:0.1f :0.2f :0.3f :1.5f];
    [function getControlPointAtIndex:0 values:at];
    ASSERT_TRUE(at[0] == 0 && at[1] == 0);
    [function getControlPointAtIndex:1 values:at];
    ASSERT_TRUE(at[0] == 0.1f && at[1] == 0.2f);
    [function getControlPointAtIndex:2 values:at];
    ASSERT_TRUE(at[0] == 0.3f && at[1] == 1.5f);
    [function getControlPointAtIndex:3 values:at];
    ASSERT_TRUE(at[0] == 1 && at[1] == 1);
}

static void test_timing_function_names(void) {
    struct { CAMediaTimingFunctionName name; float points[4]; double middle; } expected[] = {
        { kCAMediaTimingFunctionLinear, { 0, 0, 1, 1 }, 0.5 },
        { kCAMediaTimingFunctionEaseIn, { 0.42f, 0, 1, 1 }, 0.3154 },
        { kCAMediaTimingFunctionEaseOut, { 0, 0, 0.58f, 1 }, 0.6846 },
        { kCAMediaTimingFunctionEaseInEaseOut, { 0.42f, 0, 0.58f, 1 }, 0.5 },
        { kCAMediaTimingFunctionDefault, { 0.25f, 0.1f, 0.25f, 1 }, 0.8024 },
    };
    for (int i = 0; i < 5; i++) {
        CAMediaTimingFunction *function = [CAMediaTimingFunction functionWithName:expected[i].name];
        float first[2], second[2];
        [function getControlPointAtIndex:1 values:first];
        [function getControlPointAtIndex:2 values:second];
        ASSERT_TRUE(first[0] == expected[i].points[0] && first[1] == expected[i].points[1]);
        ASSERT_TRUE(second[0] == expected[i].points[2] && second[1] == expected[i].points[3]);
        ASSERT_DOUBLE_EQ([function _valueAtTime:0.5], expected[i].middle, 0.001);
        ASSERT_TRUE([function _valueAtTime:0] == 0 && [function _valueAtTime:-1] == 0);
        ASSERT_TRUE([function _valueAtTime:1] == 1 && [function _valueAtTime:2] == 1);
    }
}

/* --- A view with properties of every kind --- */

@interface AnimatedView : NSView
@property (nonatomic, assign) CGFloat amount;
@property (nonatomic, assign) float small;
@property (nonatomic, assign) NSPoint place;
@property (nonatomic, assign) NSSize extent;
@property (nonatomic, assign) NSRect area;
@property (nonatomic, assign) NSInteger count;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) int timesSet;
@end

@implementation AnimatedView
- (void)setAmount:(CGFloat)amount {
    _amount = amount;
    _timesSet++;
}
+ (id)defaultAnimationForKey:(NSString *)key {
    if ([@[ @"amount", @"small", @"place", @"extent", @"area", @"count", @"label" ] containsObject:key]) {
        return [CABasicAnimation animation];
    }
    return [super defaultAnimationForKey:key];
}
@end

static AnimatedView *new_view(void) {
    return [[AnimatedView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
}

/* Runs the changes in a group of one second with an even curve */
static void group(NSTimeInterval duration, void (^changes)(void), void (^completion)(void)) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = duration;
        context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        changes();
    } completionHandler:completion];
}

static void test_animation_of_a_number(void) {
    AnimatedView *view = new_view();
    __block int done = 0;
    group(2, ^{ view.animator.amount = 10; }, ^{ done++; });
    ASSERT_TRUE(view.amount == 0 && view.timesSet == 0);
    ASSERT_TRUE(_CRAnimationIsRunning(view, @"amount"));
    /* the time begins with the first picture */
    _CRAnimationStep(100);
    ASSERT_DOUBLE_EQ(view.amount, 0, 1e-9);
    _CRAnimationStep(100.5);
    ASSERT_DOUBLE_EQ(view.amount, 2.5, 1e-9);
    _CRAnimationStep(101.9);
    ASSERT_DOUBLE_EQ(view.amount, 9.5, 1e-6);
    ASSERT_EQ(done, 0);
    _CRAnimationStep(107);
    ASSERT_TRUE(view.amount == 10);
    ASSERT_EQ(done, 1);
    ASSERT_TRUE(!_CRAnimationIsRunning(view, @"amount"));
    int times = view.timesSet;
    _CRAnimationStep(108);
    ASSERT_EQ(view.timesSet, times);
    ASSERT_EQ(done, 1);
}

static void test_animation_of_other_types(void) {
    AnimatedView *view = new_view();
    view.area = NSMakeRect(0, 10, 20, 30);
    group(1, ^{
        AnimatedView *animator = view.animator;
        animator.small = 4;
        animator.place = NSMakePoint(2, 4);
        animator.extent = NSMakeSize(20, 40);
        animator.area = NSMakeRect(100, 110, 120, 130);
    }, nil);
    ASSERT_TRUE(view.small == 0 && view.place.x == 0 && view.extent.width == 0);
    _CRAnimationStep(1);
    _CRAnimationStep(1.5);
    ASSERT_DOUBLE_EQ(view.small, 2, 1e-6);
    ASSERT_TRUE(fabs(view.place.x - 1) < 1e-6 && fabs(view.place.y - 2) < 1e-6);
    ASSERT_TRUE(fabs(view.extent.width - 10) < 1e-6 && fabs(view.extent.height - 20) < 1e-6);
    ASSERT_TRUE(fabs(view.area.origin.x - 50) < 1e-6 && fabs(view.area.size.height - 80) < 1e-6);
    _CRAnimationStep(2);
    ASSERT_TRUE(view.small == 4 && NSEqualPoints(view.place, NSMakePoint(2, 4)));
    ASSERT_TRUE(NSEqualSizes(view.extent, NSMakeSize(20, 40)) && NSEqualRects(view.area, NSMakeRect(100, 110, 120, 130)));
}

/* What cannot be on the way between two values is set at once, although it has an animation */
static void test_animator_of_what_has_no_steps(void) {
    AnimatedView *view = new_view();
    __block int done = 0;
    group(1, ^{
        view.animator.count = 7;
        view.animator.label = @"text";
        view.animator.frame = NSMakeRect(1, 2, 3, 4);
    }, ^{ done++; });
    ASSERT_EQ(done, 1);
    ASSERT_EQ(view.count, 7);
    ASSERT_STR_EQ([view.label UTF8String], "text");
    ASSERT_TRUE(NSEqualRects(view.frame, NSMakeRect(1, 2, 3, 4)));
    /* other messages reach the view, with their results */
    NSView *child = [[NSView alloc] initWithFrame:NSZeroRect];
    [view.animator addSubview:child];
    ASSERT_TRUE(child.superview == view);
    ASSERT_TRUE(NSEqualRects(view.animator.frame, NSMakeRect(1, 2, 3, 4)));
    ASSERT_TRUE([view.animator isKindOfClass:[AnimatedView class]] && [view.animator respondsToSelector:@selector(amount)]);
}

/* A view without animations is its own animator */
static void test_animator_of_a_plain_view(void) {
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    ASSERT_TRUE(view.animator == view);
    ASSERT_TRUE([view animationForKey:@"frame"] == nil);
}

static void test_animations_of_an_object(void) {
    AnimatedView *view = new_view();
    CABasicAnimation *slow = [CABasicAnimation animation];
    slow.duration = 4;
    slow.fromValue = @8;
    slow.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    view.animations = @{ @"amount": slow };
    ASSERT_TRUE([view animationForKey:@"amount"] == slow);
    ASSERT_TRUE([[view animationForKey:@"small"] isKindOfClass:[CABasicAnimation class]]);
    /* its own values go before those of the context */
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 1;
        view.animator.amount = 0;
    }];
    ASSERT_DOUBLE_EQ(view.amount, 8, 1e-9);
    _CRAnimationStep(0);
    _CRAnimationStep(1);
    ASSERT_DOUBLE_EQ(view.amount, 6, 1e-6);
    _CRAnimationStep(4);
    ASSERT_TRUE(view.amount == 0);
    CABasicAnimation *copy = [slow copy];
    ASSERT_TRUE(copy != slow && copy.duration == 4 && [copy.fromValue isEqual:@8] && copy.timingFunction == slow.timingFunction);
}

/* --- Changing it on the way --- */

static void test_animation_new_value_starts_from_the_present_one(void) {
    AnimatedView *view = new_view();
    __block int first = 0, second = 0;
    group(1, ^{ view.animator.amount = 10; }, ^{ first++; });
    _CRAnimationStep(0);
    _CRAnimationStep(0.4);
    group(1, ^{ view.animator.amount = 0; }, ^{ second++; });
    ASSERT_DOUBLE_EQ(view.amount, 4, 1e-6);
    ASSERT_TRUE(first == 1 && second == 0);
    _CRAnimationStep(0.5);
    ASSERT_DOUBLE_EQ(view.amount, 4, 1e-6);
    _CRAnimationStep(1);
    ASSERT_DOUBLE_EQ(view.amount, 2, 1e-6);
    _CRAnimationStep(1.5);
    ASSERT_TRUE(view.amount == 0);
    ASSERT_TRUE(first == 1 && second == 1);
}

static void test_animation_ended_by_setting_the_value(void) {
    AnimatedView *view = new_view();
    __block int done = 0;
    group(1, ^{ view.animator.amount = 10; }, ^{ done++; });
    _CRAnimationStep(0);
    _CRAnimationStep(0.4);
    view.amount = 1;
    _CRAnimationStep(0.5);
    ASSERT_TRUE(view.amount == 1);
    ASSERT_EQ(done, 1);
    ASSERT_TRUE(!_CRAnimationIsRunning(view, @"amount"));
    /* stopped where it is */
    group(1, ^{ view.animator.amount = 11; }, ^{ done++; });
    _CRAnimationStep(1);
    _CRAnimationStep(1.5);
    _CRAnimationStop(view, @"amount");
    ASSERT_EQ(done, 2);
    _CRAnimationStep(1.8);
    ASSERT_DOUBLE_EQ(view.amount, 6, 1e-6);
    /* a duration of nothing sets it at once, also when it is on its way; the completion comes later */
    group(1, ^{ view.animator.amount = 0; }, ^{ done++; });
    group(0, ^{ view.animator.amount = 3; }, ^{ done++; });
    ASSERT_TRUE(view.amount == 3);
    ASSERT_EQ(done, 3);
    _CRAnimationStep(2);
    ASSERT_TRUE(view.amount == 3);
    ASSERT_EQ(done, 4);
}

/* The property has the value of the moment, the animator the one it goes to */
static void test_animator_gives_the_target(void) {
    AnimatedView *view = new_view();
    group(1, ^{
        AnimatedView *animator = view.animator;
        animator.amount = 10;
        ASSERT_TRUE(view.amount == 0 && animator.amount == 10);
        animator.small = 4;
        animator.place = NSMakePoint(2, 4);
        animator.extent = NSMakeSize(20, 40);
        animator.area = NSMakeRect(100, 110, 120, 130);
    }, nil);
    _CRAnimationStep(0);
    _CRAnimationStep(0.5);
    AnimatedView *animator = view.animator;
    ASSERT_DOUBLE_EQ(view.amount, 5, 1e-6);
    ASSERT_TRUE(animator.amount == 10 && animator.small == 4 && [[animator valueForKey:@"amount"] doubleValue] == 10);
    ASSERT_TRUE(NSEqualPoints(animator.place, NSMakePoint(2, 4)) && NSEqualSizes(animator.extent, NSMakeSize(20, 40)));
    ASSERT_TRUE(NSEqualRects(animator.area, NSMakeRect(100, 110, 120, 130)));
    ASSERT_TRUE(NSEqualRects(animator.frame, view.frame) && animator.count == 0);
    view.amount = 1;
    ASSERT_TRUE(animator.amount == 1);
    _CRAnimationStep(1);
    ASSERT_TRUE(NSEqualRects(animator.area, view.area));
}

/* How far it is in the middle of the time */
static double middle(AnimatedView *view, CAMediaTimingFunction *function) {
    view.amount = 0;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 1;
        context.timingFunction = function;
        view.animator.amount = 1;
    }];
    _CRAnimationStep(0);
    _CRAnimationStep(0.5);
    return view.amount;
}

/* The function of the context, then that of the animation, then an even pace */
static void test_animation_which_timing_function(void) {
    AnimatedView *view = new_view();
    CAMediaTimingFunction *slow = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    ASSERT_DOUBLE_EQ(middle(view, nil), 0.5, 1e-6);
    ASSERT_DOUBLE_EQ(middle(view, slow), 0.3154, 0.001);
    CABasicAnimation *own = [CABasicAnimation animation];
    own.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    view.animations = @{ @"amount": own };
    ASSERT_DOUBLE_EQ(middle(view, nil), 0.6846, 0.001);
    ASSERT_DOUBLE_EQ(middle(view, slow), 0.3154, 0.001);
    view.amount = 0;
    float first[2], second[2];
    CAMediaTimingFunction *ofWindow = [[NSWindow defaultAnimationForKey:@"alphaValue"] timingFunction];
    [ofWindow getControlPointAtIndex:1 values:first];
    [ofWindow getControlPointAtIndex:2 values:second];
    ASSERT_TRUE(first[0] == 0.25f && first[1] == 0.1f && second[0] == 0.25f && second[1] == 1);
}

static void test_animation_to_the_same_value_takes_its_time(void) {
    AnimatedView *view = new_view();
    view.amount = 7;
    __block int done = 0;
    group(1, ^{ view.animator.amount = 7; }, ^{ done++; });
    _CRAnimationStep(0);
    _CRAnimationStep(0.9);
    ASSERT_TRUE(done == 0 && view.amount == 7);
    _CRAnimationStep(1);
    ASSERT_TRUE(done == 1 && view.amount == 7);
}

/* --- Groups --- */

static void test_animation_groups_nested(void) {
    AnimatedView *view = new_view();
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSAnimationContext *outside = [NSAnimationContext currentContext];
    ASSERT_DOUBLE_EQ(outside.duration, 0.25, 1e-9);
    [NSAnimationContext beginGrouping];
    NSAnimationContext *outer = [NSAnimationContext currentContext];
    outer.duration = 1;
    outer.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    outer.completionHandler = ^{ [order addObject:@"outer"]; };
    view.animator.amount = 10;
    [NSAnimationContext beginGrouping];
    NSAnimationContext *inner = [NSAnimationContext currentContext];
    ASSERT_TRUE(inner != outer && inner.duration == 1 && inner.timingFunction == outer.timingFunction);
    inner.duration = 2;
    inner.completionHandler = ^{ [order addObject:@"inner"]; };
    view.animator.small = 10;
    [NSAnimationContext endGrouping];
    ASSERT_TRUE([NSAnimationContext currentContext] == outer && outer.duration == 1);
    [NSAnimationContext endGrouping];
    ASSERT_TRUE([NSAnimationContext currentContext] == outside && outside.duration == 0.25);
    [NSAnimationContext endGrouping]; /* one too many */
    _CRAnimationStep(0);
    _CRAnimationStep(1);
    ASSERT_TRUE(view.amount == 10);
    ASSERT_DOUBLE_EQ(view.small, 5, 1e-6);
    ASSERT_EQ(order.count, 0);
    _CRAnimationStep(2);
    ASSERT_STR_EQ([[order componentsJoinedByString:@" "] UTF8String], "inner outer");
}

static void test_animation_completion_without_animations(void) {
    __block int done = 0, inside = 0;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.allowsImplicitAnimation = YES;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *nested) { (void)nested; } completionHandler:^{ inside++; }];
        ASSERT_TRUE(inside == 1 && done == 0);
    } completionHandler:^{ done++; }];
    ASSERT_EQ(done, 1);
}

/* A completion which begins the next one */
static void test_animation_from_a_completion(void) {
    AnimatedView *view = new_view();
    __block int done = 0;
    group(1, ^{ view.animator.amount = 10; }, ^{
        group(1, ^{ view.animator.amount = 0; }, ^{ done++; });
    });
    _CRAnimationStep(0);
    _CRAnimationStep(1);
    ASSERT_TRUE(view.amount == 10 && _CRAnimationIsRunning(view, @"amount"));
    _CRAnimationStep(1);
    _CRAnimationStep(1.5);
    ASSERT_DOUBLE_EQ(view.amount, 5, 1e-6);
    _CRAnimationStep(2);
    ASSERT_TRUE(view.amount == 0 && done == 1);
}

static void *other_thread_body(void *argument) {
    AnimatedView *view = (__bridge AnimatedView *)argument;
    @autoreleasepool {
        view.animator.amount = 5;
    }
    return NULL;
}

static void test_animator_on_another_thread(void) {
    AnimatedView *view = new_view();
    pthread_t thread;
    ASSERT_EQ(pthread_create(&thread, NULL, other_thread_body, (__bridge void *)view), 0);
    pthread_join(thread, NULL);
    ASSERT_TRUE(view.amount == 5 && !_CRAnimationIsRunning(view, @"amount"));
}

/* --- Windows --- */

static void test_animation_of_a_windows_opacity(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:YES];
    ASSERT_TRUE(window.alphaValue == 1);
    __block int done = 0;
    group(1, ^{ window.animator.alphaValue = 0; }, ^{ done++; });
    _CRAnimationStep(0);
    _CRAnimationStep(0.25);
    ASSERT_DOUBLE_EQ(window.alphaValue, 0.75, 1e-6);
    ASSERT_TRUE(window.animator.alphaValue == 0);
    /* here also a value is seen which is the same as that of the moment */
    window.alphaValue = window.alphaValue;
    ASSERT_EQ(done, 1);
    ASSERT_TRUE(!_CRAnimationIsRunning(window, @"alphaValue"));
    /* the frame is set at once, and nothing is waited for */
    NSRect frame = window.frame;
    frame.size.width += 40;
    group(1, ^{ [window.animator setFrame:frame display:YES]; }, ^{ done++; });
    ASSERT_EQ(done, 2);
    ASSERT_TRUE(window.frame.size.width == frame.size.width);
    [window close];
}

/* --- The clock of the backend --- */

static BOOL wait_until(BOOL (^condition)(void)) {
    for (int i = 0; i < 400 && !condition(); i++) {
#ifdef _WIN32
        _CRPlatformPumpMainLoop(5);
#else
        cr_test_pump_steps(1, 5000);
#endif
    }
    return condition();
}

static void run_with_the_real_clock(NSWindow *window, AnimatedView *view) {
    __block BOOL done = NO;
    _CRAnimationSetTestClock(NO);
    double start = CACurrentMediaTime();
    group(0.15, ^{
        view.animator.amount = 100;
        window.animator.alphaValue = 0.5;
    }, ^{ done = YES; });
    _CRAnimationSetTestClock(YES);
    ASSERT_TRUE(view.amount == 0); /* not from inside of the call */
    ASSERT_TRUE(wait_until(^{ return done; }));
    ASSERT_TRUE(CACurrentMediaTime() - start >= 0.14);
    ASSERT_TRUE(view.amount == 100 && window.alphaValue == 0.5);
}

static void test_animation_clock_of_a_shown_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(50, 50, 100, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    AnimatedView *view = new_view();
    [window.contentView addSubview:view];
    [window orderFront:nil];
    run_with_the_real_clock(window, view);
    /* more than the first and the last value: how many depends on the load */
    ASSERT_TRUE(view.timesSet >= 3);
    [window close];
}

/* A window which is not on the screen has no pictures, but its animations end */
static void test_animation_clock_of_a_hidden_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(50, 50, 100, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    AnimatedView *view = new_view();
    [window.contentView addSubview:view];
    run_with_the_real_clock(window, view);
    [window close];
}

static void test_animation_clock_of_a_view_without_a_window(void) {
    AnimatedView *view = new_view();
    __block BOOL done = NO;
    _CRAnimationSetTestClock(NO);
    group(0.05, ^{ view.animator.amount = 100; }, ^{ done = YES; });
    _CRAnimationSetTestClock(YES);
    ASSERT_TRUE(wait_until(^{ return done; }));
    ASSERT_TRUE(view.amount == 100);
}

void run_animation_tests(void) {
    _CRAnimationSetTestClock(YES);
    RUN_TEST(test_timing_function_control_points);
    RUN_TEST(test_timing_function_names);
    RUN_TEST(test_animation_of_a_number);
    RUN_TEST(test_animation_of_other_types);
    RUN_TEST(test_animator_of_what_has_no_steps);
    RUN_TEST(test_animator_of_a_plain_view);
    RUN_TEST(test_animations_of_an_object);
    RUN_TEST(test_animation_new_value_starts_from_the_present_one);
    RUN_TEST(test_animation_ended_by_setting_the_value);
    RUN_TEST(test_animator_gives_the_target);
    RUN_TEST(test_animation_which_timing_function);
    RUN_TEST(test_animation_to_the_same_value_takes_its_time);
    RUN_TEST(test_animation_groups_nested);
    RUN_TEST(test_animation_completion_without_animations);
    RUN_TEST(test_animation_from_a_completion);
    RUN_TEST(test_animator_on_another_thread);
    RUN_TEST(test_animation_of_a_windows_opacity);
    RUN_TEST(test_animation_clock_of_a_shown_window);
    RUN_TEST(test_animation_clock_of_a_hidden_window);
    RUN_TEST(test_animation_clock_of_a_view_without_a_window);
    _CRAnimationSetTestClock(NO);
}
