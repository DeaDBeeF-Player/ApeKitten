/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSAnimationContext.m: groups of animations, the animator, and what runs the animations.
 *
 * An animator is a stand-in for the object: the messages it gets go to the object (-forwardingTargetForSelector:), but the
 * setter of a property which has an animation goes to a catcher, an object with just that method, which begins the
 * animation, and the getter of one which is on its way to another, which gives the value it goes to. An animation sets the
 * property once for every picture (backend/_crb_animation.h says when), through its setter, so the object needs to know
 * nothing about it. Its first step is never larger than that of one picture.
 */

#import "_CRAnimation.h"
#import "_CRAppKitInternal.h"
#import "backend/_crb_animation.h"
#import "../QuartzCore/_CRTimingFunction.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* --- Groups --- */

/* What a group waits for: its animations, the groups in it, and its own end */
@interface _CRAnimationGroup : NSObject
@property (nonatomic, strong) _CRAnimationGroup *parent;
@property (nonatomic, assign) NSUInteger open;
@property (nonatomic, copy) void (^completion)(void);
@end

@implementation _CRAnimationGroup

- (void)enter {
    _open++;
}

- (void)leave {
    if (--_open > 0) return;
    void (^completion)(void) = _completion;
    _completion = nil;
    if (completion) completion();
    [_parent leave];
    _parent = nil;
}

@end

@interface NSAnimationContext ()
@property (nonatomic, strong) _CRAnimationGroup *group; /* nil for the one outside of all groups */
@end

/* The contexts of the open groups of this thread: a retained NSMutableArray, NULL without any */
static _Thread_local void *g_contexts;

@implementation NSAnimationContext

+ (NSAnimationContext *)currentContext {
    static NSAnimationContext *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSAnimationContext alloc] init];
    });
    NSAnimationContext *context = [(__bridge NSMutableArray *)g_contexts lastObject];
    return context ?: shared;
}

- (instancetype)init {
    self = [super init];
    if (self) _duration = 0.25;
    return self;
}

+ (void)beginGrouping {
    NSAnimationContext *outer = [self currentContext];
    NSAnimationContext *context = [[NSAnimationContext alloc] init];
    context.duration = outer.duration;
    context.timingFunction = outer.timingFunction;
    context.allowsImplicitAnimation = outer.allowsImplicitAnimation;
    context.group = [[_CRAnimationGroup alloc] init];
    [context.group enter];
    context.group.parent = outer.group;
    [outer.group enter];
    if (!g_contexts) g_contexts = (__bridge_retained void *)[[NSMutableArray alloc] init];
    [(__bridge NSMutableArray *)g_contexts addObject:context];
}

+ (void)endGrouping {
    if (!g_contexts) return;
    NSMutableArray *contexts = (__bridge NSMutableArray *)g_contexts;
    NSAnimationContext *context = contexts.lastObject;
    [contexts removeLastObject];
    if (contexts.count == 0) {
        contexts = (__bridge_transfer NSMutableArray *)g_contexts;
        g_contexts = NULL;
    }
    context.group.completion = context.completionHandler;
    [context.group leave];
}

+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(void (^)(void))completionHandler {
    [self beginGrouping];
    NSAnimationContext *context = [self currentContext];
    context.completionHandler = completionHandler;
    if (changes) changes(context);
    [self endGrouping];
}

+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes {
    [self runAnimationGroup:changes completionHandler:nil];
}

@end

/* --- Values: numbers, and NSValues of a point, a size or a rectangle --- */

/* How many numbers, 0 for another kind of value */
static int _cr_components(id value, double numbers[4]) {
    if ([value isKindOfClass:[NSNumber class]]) {
        numbers[0] = [value doubleValue];
        return 1;
    }
    if (![value isKindOfClass:[NSValue class]]) return 0;
    const char *type = [value objCType];
    if (strcmp(type, @encode(NSPoint)) == 0) {
        NSPoint point = [value pointValue];
        numbers[0] = point.x, numbers[1] = point.y;
        return 2;
    }
    if (strcmp(type, @encode(NSSize)) == 0) {
        NSSize size = [value sizeValue];
        numbers[0] = size.width, numbers[1] = size.height;
        return 2;
    }
    if (strcmp(type, @encode(NSRect)) == 0) {
        NSRect rect = [value rectValue];
        numbers[0] = rect.origin.x, numbers[1] = rect.origin.y, numbers[2] = rect.size.width, numbers[3] = rect.size.height;
        return 4;
    }
    return 0;
}

static BOOL _cr_same_kind(id a, id b) {
    double numbers[4];
    int count = _cr_components(a, numbers);
    if (count == 0 || count != _cr_components(b, numbers)) return NO;
    return count == 1 || strcmp([a objCType], [b objCType]) == 0;
}

/* The value between two of the same kind. whole: in whole points, and an edge of a rectangle which is the same in both stays
   where it is. */
static id _cr_between(id from, id to, double part, BOOL whole) {
    double a[4], b[4];
    int count = _cr_components(from, a);
    _cr_components(to, b);
    for (int i = 0; i < count; i++) a[i] += (b[i] - a[i]) * part;
    if (whole && count == 4) {
        double right = floor(a[0] + a[2] + 0.5), top = floor(a[1] + a[3] + 0.5);
        for (int i = 0; i < 2; i++) a[i] = floor(a[i] + 0.5);
        a[2] = right - a[0];
        a[3] = top - a[1];
    } else if (whole) {
        for (int i = 0; i < count; i++) a[i] = floor(a[i] + 0.5);
    }
    if (count == 1) return @(a[0]);
    if (count == 4) return [NSValue valueWithRect:NSMakeRect(a[0], a[1], a[2], a[3])];
    if (strcmp([to objCType], @encode(NSPoint)) == 0) return [NSValue valueWithPoint:NSMakePoint(a[0], a[1])];
    return [NSValue valueWithSize:NSMakeSize(a[0], a[1])];
}

static BOOL _cr_same_value(id a, id b) {
    double x[4], y[4];
    int count = _cr_components(a, x);
    if (count != _cr_components(b, y)) return NO;
    for (int i = 0; i < count; i++) {
        if (x[i] != y[i]) return NO;
    }
    return YES;
}

/* --- The running animations --- */

@interface _CRRunningAnimation : NSObject
@property (nonatomic, strong) NSObject *object;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, strong) id from, to;
@property (nonatomic, strong) id last; /* the property after it was set last, as the object has it */
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) double begun; /* when it was asked for; with the clock of a test INFINITY: at the first picture */
@property (nonatomic, assign) double start; /* the time from which it runs, below 0 before the first picture */
@property (nonatomic, strong) CAMediaTimingFunction *timing;
@property (nonatomic, strong) _CRAnimationGroup *group;
@property (nonatomic, assign) BOOL setting; /* the setter is called by the animation */
@property (nonatomic, assign) BOOL ended;   /* only the completion is still to come */
@property (nonatomic, assign) void *frames; /* NULL with the clock of a test */
@end

@implementation _CRRunningAnimation
@end

@implementation NSObject (CRAnimatedValues)
- (id)_crAnimatedValueForKey:(NSString *)key { return [self valueForKey:key]; }
- (void)_crSetAnimatedValue:(id)value forKey:(NSString *)key { [self setValue:value forKey:key]; }
- (BOOL)_crTellsOfNewValueForKey:(NSString *)key {
    (void)key;
    return NO;
}
- (BOOL)_crShowsAnimationOfKey:(NSString *)key {
    (void)key;
    return YES;
}
- (void)_crAnimationOfKey:(NSString *)key goesTo:(id)to {
    (void)key;
    (void)to;
}
@end

#define CR_USUAL_FRAME (1.0 / 60.0)

/* The main thread only */
static NSMutableArray<_CRRunningAnimation *> *g_running;
static BOOL g_testClock;

static _CRRunningAnimation *_cr_running(id object, NSString *key) {
    for (_CRRunningAnimation *animation in g_running) {
        if (animation.object == object && [animation.key isEqualToString:key]) return animation;
    }
    return nil;
}

/* The property is no longer on its way (unless another animation has it already) */
static void _cr_end(_CRRunningAnimation *animation) {
    if (animation.ended) return;
    animation.ended = YES;
    for (_CRRunningAnimation *other in g_running) {
        if (!other.ended && other.object == animation.object && [other.key isEqualToString:animation.key]) return;
    }
    [animation.object _crAnimationOfKey:animation.key goesTo:nil];
}

/* The property keeps the value it has; the group hears of it, which may call its completion */
static void _cr_finish(_CRRunningAnimation *animation) {
    if (!animation || ![g_running containsObject:animation]) return;
    [g_running removeObject:animation];
    if (animation.frames) _crb_frames_stop(animation.frames);
    animation.frames = NULL;
    _cr_end(animation);
    [animation.group leave];
}

static void _cr_set(_CRRunningAnimation *animation, id value) {
    BOOL setting = animation.setting;
    animation.setting = YES;
    [animation.object _crSetAnimatedValue:value forKey:animation.key];
    animation.setting = setting;
    animation.last = [animation.object _crTellsOfNewValueForKey:animation.key]
                         ? value : [animation.object _crAnimatedValueForKey:animation.key];
}

/* Nobody else has set the property since the last step */
static BOOL _cr_has_last_value(_CRRunningAnimation *animation) {
    return [animation.object _crTellsOfNewValueForKey:animation.key] ||
           _cr_same_value([animation.object _crAnimatedValueForKey:animation.key], animation.last);
}

static void _cr_frame(_CRRunningAnimation *animation, double time) {
    if (animation.ended || !_cr_has_last_value(animation)) {
        _cr_finish(animation);
        return;
    }
    /* The time runs from the beginning, but whatever was drawn meanwhile, the first step is no larger than a usual one */
    if (animation.start < 0) animation.start = fmin(fmax(animation.begun, time - CR_USUAL_FRAME), time);
    double part = (time - animation.start) / animation.duration;
    if (part < 0) part = 0; /* (the two clocks of a backend) */
    if (part >= 1 || ![animation.object _crShowsAnimationOfKey:animation.key]) {
        _cr_end(animation);
        _cr_set(animation, animation.to);
        _cr_finish(animation); /* (the setter may have begun another one) */
        return;
    }
    id value = _cr_between(animation.from, animation.to, [animation.timing _valueAtTime:part],
                           [animation.object _crTellsOfNewValueForKey:animation.key]);
    /* (a slow start, or the clock is faster than a point) */
    if (_cr_same_value(value, animation.last) && [animation.object _crTellsOfNewValueForKey:animation.key]) return;
    _cr_set(animation, value);
}

void _CRAnimationFrame(void *data, double time) {
    @autoreleasepool {
        _CRRunningAnimation *animation = (__bridge _CRRunningAnimation *)data; /* (keeps it to the end) */
        _cr_frame(animation, time);
    }
}

static int g_wanted = -1;

BOOL _CRAnimationsAreWanted(void) {
    return g_wanted < 0 ? _crb_animations_wanted() : g_wanted > 0;
}

void _CRAnimationsSetWanted(int wanted) {
    g_wanted = wanted;
}

void _CRAnimationSetTestClock(BOOL test) {
    g_testClock = test;
}

void _CRAnimationStep(double time) {
    for (_CRRunningAnimation *animation in [g_running copy]) {
        if (!animation.frames && [g_running containsObject:animation]) _cr_frame(animation, time);
    }
}

BOOL _CRAnimationIsRunning(id object, NSString *key) {
    if (!_CRIsMainThread()) return NO;
    _CRRunningAnimation *animation = _cr_running(object, key);
    return animation && !animation.ended;
}

void _CRAnimationEnd(id object, NSString *key, BOOL atTarget) {
    if (!_CRIsMainThread() || g_running.count == 0) return;
    _CRRunningAnimation *animation = _cr_running(object, key);
    if (!animation || animation.ended) return;
    _cr_end(animation);
    if (atTarget) _cr_set(animation, animation.to);
}

void _CRAnimationStop(id object, NSString *key) {
    if (_CRIsMainThread() && g_running.count > 0) _cr_finish(_cr_running(object, key));
}

void _CRAnimationValueWasSet(id object, NSString *key) {
    if (!_CRIsMainThread() || g_running.count == 0) return;
    _CRRunningAnimation *animation = _cr_running(object, key);
    if (!animation.setting) _cr_finish(animation);
}

static NSWindow *_cr_window_of(id object) {
    if ([object isKindOfClass:[NSWindow class]]) return object;
    if ([object isKindOfClass:[NSLayoutConstraint class]]) return [(NSLayoutConstraint *)object _crWindow];
    if ([object isKindOfClass:[NSSplitViewItem class]]) return [(NSSplitViewItem *)object _crWindow];
    return [object isKindOfClass:[NSView class]] ? [(NSView *)object window] : nil;
}

/* The animation for a property which is set through the animator, nil: it is to be set at once */
static CABasicAnimation *_cr_animation_for(id object, NSString *key) {
    if (!_CRIsMainThread()) return nil;
    id animation = [object animationForKey:key];
    return [animation isKindOfClass:[CABasicAnimation class]] ? animation : nil;
}

/* fromValue: nil: from the value which the property has */
static void _cr_begin(NSObject *object, NSString *key, id fromValue, id value, double duration,
                      CAMediaTimingFunction *timing, _CRAnimationGroup *group) {
    _CRRunningAnimation *before = _cr_running(object, key);
    /* (the window of GTK has a new size only later, but it goes on from the last one it was given) */
    BOOL goesOn = before && !before.ended && [object _crTellsOfNewValueForKey:key];
    id from = fromValue ?: goesOn ? before.last : [object _crAnimatedValueForKey:key];
    if (!_cr_same_kind(from, value)) {
        [object _crSetAnimatedValue:value forKey:key];
        _cr_finish(before);
        return;
    }
    BOOL moves = duration > 0 && _CRAnimationsAreWanted() && [object _crShowsAnimationOfKey:key];
    _CRRunningAnimation *animation = [[_CRRunningAnimation alloc] init];
    animation.object = object;
    animation.key = key;
    animation.from = from;
    animation.to = value;
    animation.duration = duration;
    animation.ended = !moves;
    animation.begun = g_testClock ? INFINITY : CACurrentMediaTime();
    animation.start = -1;
    animation.timing = timing ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    animation.group = group;
    [animation.group enter];
    if (!g_running) g_running = [[NSMutableArray alloc] init];
    [g_running addObject:animation];
    if (!g_testClock) {
        animation.frames = _crb_frames_start([_cr_window_of(object) _windowPeer], (__bridge void *)animation);
    }
    /* (the one before is found first: it has to be gone before the setter is called) */
    _cr_finish(before);
    if (![g_running containsObject:animation]) return; /* by a completion */
    animation.last = from;
    if (!moves) {
        _cr_set(animation, value); /* (only the completion comes later) */
        return;
    }
    [object _crAnimationOfKey:key goesTo:value];
    if (fromValue) _cr_set(animation, from);
}

void _CRAnimate(NSObject *object, NSString *key, id value, double duration, CAMediaTimingFunction *timing) {
    _cr_begin(object, key, nil, value, duration, timing, nil);
}

/* What is set through an animator */
static void _cr_animate(NSObject *object, NSString *key, id value) {
    CABasicAnimation *description = _cr_animation_for(object, key);
    if (!description) {
        [object _crSetAnimatedValue:value forKey:key];
        if (_CRIsMainThread()) _cr_finish(_cr_running(object, key));
        return;
    }
    /* (as in AppKit: the duration of the animation goes before that of the context, but the curve of the context before
       that of the animation) */
    NSAnimationContext *context = [NSAnimationContext currentContext];
    _cr_begin(object, key, description.fromValue, value,
              description.duration > 0 ? description.duration : context.duration,
              context.timingFunction ?: description.timingFunction, context.group);
}

/* --- The animator --- */

/* The name of the property for its setter, nil for another method */
static NSString *_cr_key_of_setter(SEL selector) {
    const char *name = sel_getName(selector);
    size_t length = strlen(name);
    if (length < 5 || strncmp(name, "set", 3) != 0 || strchr(name, ':') != name + length - 1) return nil;
    char *key = strdup(name + 3);
    if (!key) return nil;
    key[length - 4] = '\0';
    key[0] = (char)tolower((unsigned char)key[0]);
    NSString *string = [NSString stringWithUTF8String:key];
    free(key);
    return string;
}

/* The setters which an animator catches are methods of these, and so are the getters of what is on its way, added when they
   are first used: a class for each type of value, as each is passed in its own way */
@interface _CRCatcher : NSObject
@property (nonatomic, strong) NSObject *object;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, strong) id target; /* what a getter gives */
@end
@implementation _CRCatcher
@end

#define CR_FOR_EACH_CAUGHT(X) \
    X(CGFloat, CGFloat, @(value), doubleValue) \
    X(float, Float, @(value), floatValue) \
    X(NSPoint, Point, [NSValue valueWithPoint:value], pointValue) \
    X(NSSize, Size, [NSValue valueWithSize:value], sizeValue) \
    X(NSRect, Rect, [NSValue valueWithRect:value], rectValue)

#define CR_CATCHER(TYPE, NAME, BOXED, UNBOX) \
    @interface _CR##NAME##Catcher : _CRCatcher \
    @end \
    @implementation _CR##NAME##Catcher \
    @end \
    static void _cr_caught_##NAME(_CRCatcher *self, SEL _cmd, TYPE value) { \
        (void)_cmd; \
        _cr_animate(self.object, self.key, BOXED); \
    } \
    static TYPE _cr_target_##NAME(_CRCatcher *self, SEL _cmd) { \
        (void)_cmd; \
        return [self.target UNBOX]; \
    }
CR_FOR_EACH_CAUGHT(CR_CATCHER)

/* The type of the only argument in the encoding of a method: after those of the result, self and _cmd, each followed by a
   number */
static const char *_cr_argument_type(const char *types) {
    const char *at = types ? strchr(types, ':') : NULL;
    if (!at) return "";
    at++;
    while (isdigit((unsigned char)*at)) at++;
    return at;
}

/* For the setter of the property; with a target, for its getter */
static _CRCatcher *_cr_catcher(NSObject *object, SEL selector, NSString *key, id target) {
    const char *types = class_getMethodTypeEncoding(object_getClass(object), selector);
    const char *type = target ? (types ?: "") : _cr_argument_type(types);
    _CRCatcher *catcher = nil;
#define CR_MAKE_CATCHER(TYPE, NAME, BOXED, UNBOX) \
    if (!catcher && strncmp(type, @encode(TYPE), strlen(@encode(TYPE))) == 0) { \
        IMP method = target ? (IMP)(void *)_cr_target_##NAME : (IMP)(void *)_cr_caught_##NAME; \
        class_addMethod([_CR##NAME##Catcher class], selector, method, types); \
        catcher = [[_CR##NAME##Catcher alloc] init]; \
    }
    CR_FOR_EACH_CAUGHT(CR_MAKE_CATCHER)
    catcher.object = object;
    catcher.key = key;
    catcher.target = target;
    return catcher;
}

/* A view has animations for the two parts of its frame, as in AppKit, unless the program has one for the frame itself */
static void _cr_animate_view_frame(NSView *view, NSRect frame) {
    if (_cr_animation_for(view, @"frame")) {
        _cr_animate(view, @"frame", [NSValue valueWithRect:frame]);
    } else if (_cr_animation_for(view, @"frameOrigin") || _cr_animation_for(view, @"frameSize")) {
        _cr_animate(view, @"frameOrigin", [NSValue valueWithPoint:frame.origin]);
        _cr_animate(view, @"frameSize", [NSValue valueWithSize:frame.size]);
    } else {
        view.frame = frame;
    }
}

/* For the setters of frames which are not those of a single property */
@interface _CRFrameCatcher : _CRCatcher
@end
@implementation _CRFrameCatcher
- (void)setFrame:(NSRect)frame {
    _cr_animate_view_frame((NSView *)self.object, frame);
}
- (void)setFrame:(NSRect)frame display:(BOOL)display {
    if (_cr_animation_for(self.object, @"frame")) _cr_animate(self.object, @"frame", [NSValue valueWithRect:frame]);
    else [(NSWindow *)self.object setFrame:frame display:display];
}
@end

/* For the item of a split view: a BOOL has no steps, but its pane has */
@interface _CRItemCatcher : _CRCatcher
@end
@implementation _CRItemCatcher
- (void)setCollapsed:(BOOL)collapsed {
    _cr_animate(self.object, @"collapsed", @(collapsed));
}
@end

/* Where a property is on its way to, nil: it is not */
static id _cr_target(NSObject *object, NSString *key) {
    if (!_CRIsMainThread() || g_running.count == 0) return nil;
    _CRRunningAnimation *animation = _cr_running(object, key);
    /* (not when somebody else has set it since the last picture) */
    if (animation && !animation.ended && _cr_has_last_value(animation)) return animation.to;
    if (![object isKindOfClass:[NSView class]] || ![key isEqualToString:@"frame"]) return nil;
    NSValue *origin = _cr_target(object, @"frameOrigin"), *size = _cr_target(object, @"frameSize");
    if (!origin && !size) return nil;
    NSRect frame = [(NSView *)object frame];
    if (origin) frame.origin = origin.pointValue;
    if (size) frame.size = size.sizeValue;
    return [NSValue valueWithRect:frame];
}

/* What NSObject has itself is not forwarded: here is what of that makes a difference */
@interface _CRAnimator : NSObject
@property (nonatomic, strong) NSObject *animatedObject;
@property (nonatomic, strong) _CRCatcher *catcher; /* has to live until the message has reached it */
@end

@implementation _CRAnimator

- (id)forwardingTargetForSelector:(SEL)selector {
    if (([_animatedObject isKindOfClass:[NSView class]] && sel_isEqual(selector, @selector(setFrame:))) ||
        ([_animatedObject isKindOfClass:[NSWindow class]] && sel_isEqual(selector, @selector(setFrame:display:)))) {
        self.catcher = [[_CRFrameCatcher alloc] init];
        _catcher.object = _animatedObject;
        return _catcher;
    }
    if ([_animatedObject isKindOfClass:[NSSplitViewItem class]] && sel_isEqual(selector, @selector(setCollapsed:))) {
        self.catcher = [[_CRItemCatcher alloc] init];
        _catcher.object = _animatedObject;
        return _catcher;
    }
    NSString *key = _cr_key_of_setter(selector);
    if (key && _cr_animation_for(_animatedObject, key)) {
        self.catcher = _cr_catcher(_animatedObject, selector, key, nil);
        if (_catcher) return _catcher;
    }
    if (g_running.count > 0 && !strchr(sel_getName(selector), ':')) {
        NSString *property = NSStringFromSelector(selector);
        id target = _cr_target(_animatedObject, property);
        if (target) self.catcher = _cr_catcher(_animatedObject, selector, property, target);
        if (target && _catcher) return _catcher;
    }
    return _animatedObject;
}

- (Class)class { return [_animatedObject class]; }
- (BOOL)isKindOfClass:(Class)aClass { return [_animatedObject isKindOfClass:aClass]; }
- (BOOL)isMemberOfClass:(Class)aClass { return [_animatedObject isMemberOfClass:aClass]; }
- (BOOL)conformsToProtocol:(Protocol *)aProtocol { return [_animatedObject conformsToProtocol:aProtocol]; }
- (BOOL)respondsToSelector:(SEL)aSelector { return [_animatedObject respondsToSelector:aSelector]; }
- (BOOL)isEqual:(id)object { return [_animatedObject isEqual:object]; }
- (NSUInteger)hash { return [_animatedObject hash]; }
- (NSString *)description { return [_animatedObject description]; }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks" /* (as for every caller of it) */
- (id)performSelector:(SEL)aSelector withObject:(id)object {
    return [_animatedObject performSelector:aSelector withObject:object];
}
#pragma clang diagnostic pop
- (id)valueForKey:(NSString *)key {
    return _cr_target(_animatedObject, key) ?: [_animatedObject _crAnimatedValueForKey:key];
}
- (id)valueForKeyPath:(NSString *)keyPath { return [_animatedObject valueForKeyPath:keyPath]; }
- (void)setValue:(id)value forKey:(NSString *)key {
    if ([_animatedObject isKindOfClass:[NSView class]] && [key isEqualToString:@"frame"]) {
        _cr_animate_view_frame((NSView *)_animatedObject, [value rectValue]);
    } else {
        _cr_animate(_animatedObject, key, value);
    }
}

@end

id _CRAnimatorOf(NSObject<NSAnimatablePropertyContainer> *object) {
    _CRAnimator *animator = [[_CRAnimator alloc] init];
    animator.animatedObject = object;
    return animator;
}
