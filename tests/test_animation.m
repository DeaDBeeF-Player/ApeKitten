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
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "win32/quiet_pump.h"
#else
#import "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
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
    }, ^{ done++; });
    ASSERT_EQ(done, 1);
    view.frame = NSMakeRect(1, 2, 3, 4);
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

/* As in AppKit a view has animations for the parts of its frame, not for the frame, and a window for its frame */
static void test_animations_by_default(void) {
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    ASSERT_TRUE([view animationForKey:@"frame"] == nil && [view animationForKey:@"hidden"] == nil);
    ASSERT_TRUE([[view animationForKey:@"frameOrigin"] isKindOfClass:[CABasicAnimation class]]);
    ASSERT_TRUE([[view animationForKey:@"frameSize"] isKindOfClass:[CABasicAnimation class]]);
    ASSERT_TRUE([[NSWindow defaultAnimationForKey:@"frame"] isKindOfClass:[CABasicAnimation class]]);
    ASSERT_TRUE([[NSLayoutConstraint defaultAnimationForKey:@"constant"] isKindOfClass:[CABasicAnimation class]]);
    ASSERT_TRUE([[NSLayoutConstraint defaultAnimationForKey:@"constant"] timingFunction] == nil);
    NSView *child = [[NSView alloc] initWithFrame:NSZeroRect];
    [view.animator addSubview:child];
    ASSERT_TRUE(child.superview == view);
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
    [window close];
}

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

/* What the system or the toolkit has been told, -1: nothing */
static double shown_opacity(NSWindow *window) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    BYTE alpha = 0;
    DWORD flags = 0;
    if (!(GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_LAYERED)) return -1;
    if (!GetLayeredWindowAttributes(hwnd, NULL, &alpha, &flags) || !(flags & LWA_ALPHA)) return -1;
    return alpha / 255.0;
#else
    return gtk_widget_get_opacity(_cr_window_peer_widget([window _windowPeer]));
#endif
}

/* A program hides a window under another one with it, which shows a picture of the window as it grows */
static void test_opacity_of_a_window_shows(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.alphaValue = 0;
    [window orderFront:nil];
    ASSERT_DOUBLE_EQ(shown_opacity(window), 0, 0.001);
    window.alphaValue = 0.5;
    ASSERT_DOUBLE_EQ(shown_opacity(window), 0.5, 0.005);
    window.alphaValue = 1;
    ASSERT_DOUBLE_EQ(shown_opacity(window), 1, 0.001);
    [window close];
}

/* --- The frame of a window --- */

/* Notes the frames it is given, and what the delegate is asked and told */
@interface AnimatedWindow : NSWindow <NSWindowDelegate>
@property (nonatomic, strong) NSMutableArray<NSValue *> *given;
@property (nonatomic, assign) int resized, asked;
@property (nonatomic, copy) void (^onGiven)(void);
@end

@implementation AnimatedWindow
- (void)setFrame:(NSRect)frame display:(BOOL)display {
    [_given addObject:[NSValue valueWithRect:frame]];
    [super setFrame:frame display:display];
    if (_onGiven) _onGiven();
}
- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    _resized++;
}
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)size {
    (void)sender;
    _asked++;
    return size;
}
- (NSRect)last { return _given.count ? _given.lastObject.rectValue : NSZeroRect; }
@end

static BOOL near_rect(NSRect a, NSRect b, double off) {
    return fabs(a.origin.x - b.origin.x) <= off && fabs(a.origin.y - b.origin.y) <= off &&
           fabs(a.size.width - b.size.width) <= off && fabs(a.size.height - b.size.height) <= off;
}

static AnimatedWindow *new_window(NSWindowStyleMask style, BOOL shown) {
    AnimatedWindow *window = [[AnimatedWindow alloc] initWithContentRect:NSMakeRect(150, 250, 300, 200) styleMask:style
                                                                 backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.delegate = window;
    if (shown) {
        [window makeKeyAndOrderFront:nil];
        (void)wait_until(^{ return (BOOL)(near_rect(window.frame, NSMakeRect(150, 250, 300, 200), 40) &&
                                          window.contentView.frame.size.height == 200); });
    }
    window.given = [NSMutableArray array];
    window.resized = window.asked = 0;
    return window;
}

/* The frame in the middle of the way */
static NSRect half(NSRect a, NSRect b) {
    return NSMakeRect((a.origin.x + b.origin.x) / 2, (a.origin.y + b.origin.y) / 2, (a.size.width + b.size.width) / 2,
                      (a.size.height + b.size.height) / 2);
}

/* A preferences window which becomes higher, then lower; its top stays where it is in each step */
static void test_window_frame_with_animate(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    double time = 0;
    for (int i = 0; i < 2; i++) {
        NSRect from = window.frame, to = from;
        to.size.height += i ? -160 : 200;
        to.origin.y -= i ? -160 : 200;
        [window.given removeAllObjects];
        window.resized = 0;
        double duration = [window animationResizeTime:to];
        ASSERT_DOUBLE_EQ(duration, i ? 0.2307 : 0.2652, 0.002);
        [window setFrame:to display:YES animate:YES];
        ASSERT_EQ(window.given.count, 0);
        ASSERT_TRUE(_CRAnimationIsRunning(window, @"frame"));
        _CRAnimationStep(time);
        _CRAnimationStep(time + duration / 4);
        double quarter = fabs(window.last.size.height - from.size.height) / fabs(to.size.height - from.size.height);
        ASSERT_DOUBLE_EQ(quarter, 0.1464, 0.01); /* a cosine */
        _CRAnimationStep(time + duration / 2);
        ASSERT_TRUE(near_rect(window.last, half(from, to), 1));
        /* the window itself is on its way too */
        NSRect middle = window.last;
        ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, middle, 1); }));
        for (NSValue *value in window.given) ASSERT_DOUBLE_EQ(NSMaxY(value.rectValue), NSMaxY(from), 1e-9);
        _CRAnimationStep(time + duration);
        ASSERT_TRUE(!_CRAnimationIsRunning(window, @"frame"));
        ASSERT_TRUE(NSEqualRects(window.last, to));
        ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, to, 0); }));
        ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, to.size.height, 0);
        ASSERT_TRUE(window.resized >= 2 && window.resized <= (int)window.given.count);
        NSUInteger count = window.given.count;
        _CRAnimationStep(time + 5);
        ASSERT_EQ(window.given.count, count);
        time += 10;
    }
    ASSERT_EQ(window.asked, 0);
    [window close];
}

/* Nothing to do, and nothing to be seen: at once */
static void test_window_frame_with_animate_at_once(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    [window setFrame:window.frame display:YES animate:YES];
    ASSERT_TRUE(!_CRAnimationIsRunning(window, @"frame"));
    NSRect to = window.frame;
    to.size.width += 50;
    _CRAnimationsSetWanted(0);
    [window setFrame:to display:YES animate:YES];
    _CRAnimationsSetWanted(1);
    ASSERT_TRUE(!_CRAnimationIsRunning(window, @"frame") && NSEqualRects(window.last, to));
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, to, 0); }));
    [window orderOut:nil];
    to.size.width += 50;
    [window setFrame:to display:YES animate:YES];
    ASSERT_TRUE(!_CRAnimationIsRunning(window, @"frame") && NSEqualRects(window.last, to));
    AnimatedWindow *never = new_window(NSWindowStyleMaskTitled, NO);
    [never setFrame:NSMakeRect(10, 20, 330, 220) display:YES animate:YES];
    ASSERT_TRUE(!_CRAnimationIsRunning(never, @"frame"));
    ASSERT_TRUE(NSEqualRects(never.frame, NSMakeRect(10, 20, 330, 220)));
}

static void test_window_frame_through_the_animator(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled | NSWindowStyleMaskResizable, YES);
    __block int done = 0;
    NSRect from = window.frame, to = NSMakeRect(from.origin.x + 60, from.origin.y - 40, 420, 320);
    group(1, ^{ [window.animator setFrame:to display:YES]; }, ^{ done++; });
    ASSERT_TRUE(window.given.count == 0 && NSEqualRects(window.animator.frame, to));
    _CRAnimationStep(0);
    _CRAnimationStep(0.25);
    ASSERT_TRUE(near_rect(window.last, half(from, half(from, to)), 1));
    _CRAnimationStep(0.5);
    ASSERT_TRUE(near_rect(window.last, half(from, to), 1));
    ASSERT_TRUE(window.last.size.width == floor(window.last.size.width) &&
                window.last.origin.y == floor(window.last.origin.y));
    ASSERT_TRUE(NSEqualRects(window.animator.frame, to));
    ASSERT_EQ(done, 0);
    /* pictures are left out: the end is the same */
    _CRAnimationStep(9);
    ASSERT_TRUE(NSEqualRects(window.last, to));
    ASSERT_EQ(done, 1);
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, to, 0); }));
    _CRAnimationStep(10);
    ASSERT_EQ(done, 1);
    ASSERT_EQ(window.asked, 0);
    /* the curve of the frame, and the duration of a context which has none of its own */
    [window.animator setFrame:from display:YES];
    _CRAnimationStep(20);
    _CRAnimationStep(20.125);
    ASSERT_DOUBLE_EQ((420 - window.last.size.width) / 120, 0.8024, 0.01);
    _CRAnimationStep(20.25);
    ASSERT_TRUE(NSEqualRects(window.last, from));
    [window close];
}

static void test_window_frame_animation_off(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    __block int done = 0;
    NSRect to = window.frame;
    to.size.height += 60;
    _CRAnimationsSetWanted(0);
    group(1, ^{
        [window.animator setFrame:to display:YES];
        window.animator.alphaValue = 0.5;
    }, ^{ done++; });
    _CRAnimationsSetWanted(1);
    ASSERT_TRUE(window.given.count == 1 && NSEqualRects(window.last, to) && window.alphaValue == 0.5);
    ASSERT_EQ(done, 0); /* later, as in AppKit */
    _CRAnimationStep(0);
    ASSERT_EQ(done, 1);
    _CRAnimationStep(1);
    ASSERT_TRUE(done == 1 && window.given.count == 1);
    /* the same for a window which is not shown */
    [window orderOut:nil];
    to.size.height += 60;
    group(1, ^{ [window.animator setFrame:to display:YES]; }, ^{ done++; });
    ASSERT_TRUE(NSEqualRects(window.last, to) && done == 1);
    _CRAnimationStep(2);
    ASSERT_EQ(done, 2);
}

/* Another frame on the way: from where it is */
static void test_window_frame_replaced_on_the_way(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    __block int first = 0, second = 0;
    NSRect from = window.frame, to = from, back = from;
    to.size.width += 200;
    back.size.width += 20;
    group(1, ^{ [window.animator setFrame:to display:YES]; }, ^{ first++; });
    _CRAnimationStep(0);
    _CRAnimationStep(0.5);
    group(1, ^{ [window.animator setFrame:back display:YES]; }, ^{ second++; });
    ASSERT_TRUE(first == 1 && second == 0);
    _CRAnimationStep(1);
    _CRAnimationStep(1.5);
    ASSERT_DOUBLE_EQ(window.last.size.width, from.size.width + 60, 1);
    _CRAnimationStep(2);
    ASSERT_TRUE(NSEqualRects(window.last, back) && first == 1 && second == 1);
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, back, 0); }));
    [window close];
}

/* The program does something else with the window on the way */
static void test_window_frame_set_on_the_way(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    __block int done = 0;
    NSRect from = window.frame, to = from;
    to.size.height += 100;
    to.origin.y -= 100;
    void (^begin)(double) = ^(double time) {
        group(1, ^{ [window.animator setFrame:to display:YES]; }, ^{ done++; });
        _CRAnimationStep(time);
        _CRAnimationStep(time + 0.5);
    };
    begin(0);
    NSRect other = NSMakeRect(from.origin.x + 10, from.origin.y + 10, 310, 210);
    [window setFrame:other display:YES];
    ASSERT_TRUE(!_CRAnimationIsRunning(window, @"frame") && NSEqualRects(window.animator.frame, window.frame));
    _CRAnimationStep(0.7);
    ASSERT_EQ(done, 1);
    ASSERT_TRUE(NSEqualRects(window.last, other));
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, other, 0); }));
    /* a move: the size is the one it was to get */
    begin(10);
    [window setFrameOrigin:NSMakePoint(200, 180)];
    _CRAnimationStep(10.7);
    ASSERT_EQ(done, 2);
    NSRect moved = NSMakeRect(200, 180, to.size.width, to.size.height);
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, moved, 0); }));
    /* a size: the place */
    begin(20);
    [window setContentSize:NSMakeSize(280, 260)];
    _CRAnimationStep(20.7);
    ASSERT_EQ(done, 3);
    NSRect sized = NSMakeRect(to.origin.x, NSMaxY(to) - 260, 280, 260);
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, sized, 0); }));
    [window close];
}

/* Another frame from inside of a step */
static void test_window_frame_animated_from_a_step(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    NSRect to = window.frame, last = to;
    to.size.width += 300;
    last.size.width += 60;
    __weak AnimatedWindow *weak = window;
    window.onGiven = ^{
        if (weak.given.count == 2) [weak setFrame:last display:YES animate:YES];
    };
    [window setFrame:to display:YES animate:YES];
    for (int i = 0; i < 60; i++) _CRAnimationStep(i / 60.0);
    ASSERT_TRUE(NSEqualRects(window.last, last));
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, last, 0); }));
    window.onGiven = nil;
    [window close];
}

static void test_window_closed_and_released_on_the_way(void) {
    __weak AnimatedWindow *weak = nil;
    __block int done = 0;
    @autoreleasepool {
        AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
        weak = window;
        NSRect to = window.frame;
        to.size.height += 100;
        group(1, ^{ [window.animator setFrame:to display:YES]; }, ^{ done++; });
        _CRAnimationStep(0);
        _CRAnimationStep(0.5);
        [window close];
        ASSERT_TRUE(!window.visible && NSEqualRects(window.last, to));
        ASSERT_EQ(done, 0);
        window = nil;
    }
    @autoreleasepool {
        _CRAnimationStep(0.6);
        ASSERT_EQ(done, 1);
        _CRAnimationStep(2);
        ASSERT_EQ(done, 1);
    }
    ASSERT_TRUE(wait_until(^{ return (BOOL)(weak == nil); }));
}

/* The page of a preferences window needs more room than the window has: the window grows over it, step by step */
static void test_window_grows_to_a_larger_content(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    NSRect from = window.frame;
    NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 420)];
    NSView *block = [[NSView alloc] initWithFrame:NSZeroRect];
    block.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:block];
    [NSLayoutConstraint activateConstraints:@[
        [block.topAnchor constraintEqualToAnchor:page.topAnchor constant:10],
        [block.bottomAnchor constraintEqualToAnchor:page.bottomAnchor constant:-10],
        [block.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:10],
        [block.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-10],
        [block.heightAnchor constraintEqualToConstant:400],
        [block.widthAnchor constraintGreaterThanOrEqualToConstant:200],
    ]];
    NSRect to = [window frameRectForContentRect:page.frame];
    to.origin.x = from.origin.x;
    to.origin.y = NSMaxY(from) - to.size.height;
    window.contentView = page;
    [window setFrame:to display:YES animate:YES];
    double duration = [window animationResizeTime:to];
    if (duration < 0.2) duration = 0.28; /* (the window has not the old frame any more) */
    ASSERT_TRUE(_CRAnimationIsRunning(window, @"frame"));
    _CRAnimationStep(0);
    _CRAnimationStep(duration / 2);
    NSRect middle = window.last;
    ASSERT_TRUE(middle.size.height > 260 && middle.size.height < 360);
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, middle, 1); }));
    /* what is in the page has its size, and its place from the top */
    ASSERT_TRUE(wait_until(^{ return (BOOL)(block.frame.size.height == 400); }));
    _CRAnimationStep(1);
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, to, 0); }));
    ASSERT_TRUE(wait_until(^{ return (BOOL)(page.frame.size.height == 420); }));
    ASSERT_TRUE(NSEqualRects(block.frame, NSMakeRect(10, 10, 280, 400)));
    /* and it is as large as the page needs from then on */
    NSRect small = to;
    small.size.height = 300;
    [window setFrame:small display:YES];
    ASSERT_TRUE(wait_until(^{ return (BOOL)(window.contentView.frame.size.height == 420); }));
    [window close];
}

static void test_sheet_frame_animated(void) {
    AnimatedWindow *parent = new_window(NSWindowStyleMaskTitled, YES);
    AnimatedWindow *sheet = new_window(NSWindowStyleMaskTitled, NO);
    [parent beginSheet:sheet completionHandler:nil];
    ASSERT_TRUE(wait_until(^{ return (BOOL)(sheet.visible && sheet.contentView.frame.size.height == 200); }));
    [sheet.given removeAllObjects];
    NSRect to = sheet.frame;
    to.size.height = 260;
    [sheet setFrame:to display:YES animate:YES];
    ASSERT_TRUE(_CRAnimationIsRunning(sheet, @"frame"));
    _CRAnimationStep(0);
    _CRAnimationStep(0.05);
    ASSERT_TRUE(sheet.last.size.height > 200 && sheet.last.size.height < 260);
    /* it is ended on the way */
    [parent endSheet:sheet];
    _CRAnimationStep(0.06);
    _CRAnimationStep(1);
    ASSERT_TRUE(!_CRAnimationIsRunning(sheet, @"frame") && NSEqualSizes(sheet.last.size, to.size));
    [parent close];
}

/* --- The frame of a view, and the constant of a constraint --- */

@interface FrameNotes : NSObject
@property (nonatomic, assign) int count;
@end
@implementation FrameNotes
- (void)note:(NSNotification *)note {
    (void)note;
    _count++;
}
@end

static void test_view_frame_through_the_animator(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
    [window.contentView addSubview:view];
    view.postsFrameChangedNotifications = YES;
    __block int done = 0;
    FrameNotes *notes = [[FrameNotes alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:notes selector:@selector(note:)
                                                 name:NSViewFrameDidChangeNotification object:view];
    NSRect from = view.frame, to = NSMakeRect(110, 40, 80, 60);
    group(1, ^{ view.animator.frame = to; }, ^{ done++; });
    ASSERT_TRUE(NSEqualRects(view.frame, from) && NSEqualRects(view.animator.frame, to));
    _CRAnimationStep(0);
    _CRAnimationStep(0.5);
    ASSERT_TRUE(NSEqualRects(view.frame, half(from, to)));
    ASSERT_TRUE(notes.count >= 1 && notes.count <= 2 && done == 0);
    _CRAnimationStep(3);
    ASSERT_TRUE(NSEqualRects(view.frame, to) && done == 1);
    ASSERT_TRUE(notes.count >= 2 && notes.count <= 4);
    double waited = CACurrentMediaTime() + 0.1; /* (the layout) */
    (void)wait_until(^{ return (BOOL)(CACurrentMediaTime() > waited); });
    ASSERT_TRUE(NSEqualRects(view.frame, to));
    /* the origin gets another target, the size keeps its own */
    group(1, ^{ view.animator.frame = from; }, ^{ done++; });
    _CRAnimationStep(10);
    _CRAnimationStep(10.5);
    group(1, ^{ [view.animator setFrameOrigin:NSMakePoint(5, 6)]; }, ^{ done++; });
    _CRAnimationStep(11);
    ASSERT_TRUE(NSEqualSizes(view.frame.size, from.size) && done == 2);
    _CRAnimationStep(12);
    ASSERT_TRUE(NSEqualRects(view.frame, NSMakeRect(5, 6, 30, 40)) && done == 3);
    group(1, ^{ [view.animator setFrameSize:NSMakeSize(50, 60)]; }, ^{ done++; });
    _CRAnimationStep(20);
    _CRAnimationStep(20.5);
    ASSERT_TRUE(NSEqualRects(view.frame, NSMakeRect(5, 6, 40, 50)));
    /* set without the animator, also to what it is */
    view.frame = view.frame;
    ASSERT_EQ(done, 4);
    _CRAnimationStep(21);
    ASSERT_TRUE(NSEqualRects(view.frame, NSMakeRect(5, 6, 40, 50)));
    [[NSNotificationCenter defaultCenter] removeObserver:notes];
    [window close];
}

static void test_view_frame_at_once_and_removed(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    __block int done = 0;
    NSRect to = NSMakeRect(100, 40, 80, 60);
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
    /* in no window; hidden; not wanted */
    for (int i = 0; i < 3; i++) {
        view.frame = NSMakeRect(10, 20, 30, 40);
        if (i > 0) [window.contentView addSubview:view];
        view.hidden = i == 1;
        if (i == 2) _CRAnimationsSetWanted(0);
        group(1, ^{ view.animator.frame = to; }, ^{ done++; });
        _CRAnimationsSetWanted(1);
        ASSERT_TRUE(NSEqualRects(view.frame, to) && done == i);
        _CRAnimationStep(i);
        ASSERT_EQ(done, i + 1);
    }
    /* taken out and let go on the way */
    __weak NSView *weak = nil;
    @autoreleasepool {
        NSView *gone = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
        weak = gone;
        [window.contentView addSubview:gone];
        group(1, ^{ gone.animator.frame = to; }, ^{ done++; });
        _CRAnimationStep(10);
        _CRAnimationStep(10.5);
        [gone removeFromSuperview];
        _CRAnimationStep(10.6);
        ASSERT_TRUE(NSEqualRects(gone.frame, to) && done == 4);
    }
    ASSERT_TRUE(weak == nil);
    [window close];
}

static void test_constant_of_a_constraint(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    NSView *content = window.contentView, *box = [[NSView alloc] initWithFrame:NSZeroRect];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:box];
    NSLayoutConstraint *width = [box.widthAnchor constraintEqualToConstant:20];
    __block int done = 0;
    /* not a part of a layout yet */
    group(1, ^{ width.animator.constant = 30; }, ^{ done++; });
    ASSERT_TRUE(width.constant == 30 && done == 0);
    _CRAnimationStep(0);
    ASSERT_EQ(done, 1);
    [NSLayoutConstraint activateConstraints:@[
        width, [box.heightAnchor constraintEqualToConstant:20],
        [box.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [box.topAnchor constraintEqualToAnchor:content.topAnchor],
    ]];
    [content layoutSubtreeIfNeeded];
    ASSERT_TRUE(box.frame.size.width == 30);
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 1;
        width.animator.constant = 130;
    } completionHandler:^{ done++; }];
    ASSERT_TRUE(width.constant == 30 && width.animator.constant == 130);
    _CRAnimationStep(1);
    _CRAnimationStep(1.25); /* at an even pace */
    ASSERT_TRUE(width.constant == 55);
    ASSERT_TRUE(wait_until(^{ return (BOOL)(box.frame.size.width == 55); }));
    _CRAnimationStep(2);
    ASSERT_TRUE(width.constant == 130 && done == 2);
    ASSERT_TRUE(wait_until(^{ return (BOOL)(box.frame.size.width == 130); }));
    width.animator.constant = 0;
    _CRAnimationStep(3);
    width.constant = 60;
    _CRAnimationStep(3.1);
    ASSERT_TRUE(width.constant == 60 && !_CRAnimationIsRunning(width, @"constant"));
    [window close];
}

/* --- The clock of the backend --- */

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

/* A window which gets its frame from the real clock, and is closed while another one is on its way */
static void test_animation_clock_of_a_windows_frame(void) {
    AnimatedWindow *window = new_window(NSWindowStyleMaskTitled, YES);
    NSRect to = window.frame;
    to.size.height += 200;
    to.origin.y -= 200;
    _CRAnimationSetTestClock(NO);
    double start = CACurrentMediaTime();
    [window setFrame:to display:YES animate:YES];
    ASSERT_TRUE(CACurrentMediaTime() - start < 0.2 && window.given.count == 0);
    ASSERT_TRUE(wait_until(^{ return (BOOL)!_CRAnimationIsRunning(window, @"frame"); }));
    ASSERT_TRUE(CACurrentMediaTime() - start >= 0.24);
    ASSERT_TRUE(window.given.count >= 3 && NSEqualRects(window.last, to));
    ASSERT_TRUE(wait_until(^{ return near_rect(window.frame, to, 0); }));
    to.size.height -= 200;
    [window setFrame:to display:YES animate:YES];
    [window close];
    _CRAnimationSetTestClock(YES);
    ASSERT_TRUE(NSEqualRects(window.last, to));
}

void run_animation_tests(void) {
    _CRAnimationSetTestClock(YES);
    _CRAnimationsSetWanted(1);
    RUN_TEST(test_timing_function_control_points);
    RUN_TEST(test_timing_function_names);
    RUN_TEST(test_animation_of_a_number);
    RUN_TEST(test_animation_of_other_types);
    RUN_TEST(test_animator_of_what_has_no_steps);
    RUN_TEST(test_animations_by_default);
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
    RUN_TEST(test_opacity_of_a_window_shows);
    RUN_TEST(test_window_frame_with_animate);
    RUN_TEST(test_window_frame_with_animate_at_once);
    RUN_TEST(test_window_frame_through_the_animator);
    RUN_TEST(test_window_frame_animation_off);
    RUN_TEST(test_window_frame_replaced_on_the_way);
    RUN_TEST(test_window_frame_set_on_the_way);
    RUN_TEST(test_window_frame_animated_from_a_step);
    RUN_TEST(test_window_closed_and_released_on_the_way);
    RUN_TEST(test_window_grows_to_a_larger_content);
    RUN_TEST(test_sheet_frame_animated);
    RUN_TEST(test_view_frame_through_the_animator);
    RUN_TEST(test_view_frame_at_once_and_removed);
    RUN_TEST(test_constant_of_a_constraint);
    RUN_TEST(test_animation_clock_of_a_shown_window);
    RUN_TEST(test_animation_clock_of_a_hidden_window);
    RUN_TEST(test_animation_clock_of_a_view_without_a_window);
    RUN_TEST(test_animation_clock_of_a_windows_frame);
    _CRAnimationsSetWanted(0);
    _CRAnimationSetTestClock(NO);
}
