/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <ctype.h>
#import <errno.h>
#import <math.h>
#import <pthread.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>
#import "_CRPlatform.h"
#import "_CRFileErrors.h"
#import "_CRLocalization.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSNotification & NSNotificationCenter --- */

@implementation NSNotification

+ (instancetype)notificationWithName:(NSString *)aName object:(id)anObject {
    return [self notificationWithName:aName object:anObject userInfo:nil];
}

+ (instancetype)notificationWithName:(NSString *)aName object:(id)anObject userInfo:(NSDictionary *)aUserInfo {
    NSNotification *n = [[self alloc] init];
    if (n) {
        n->_name = [aName copy];
        n->_object = anObject;
        n->_userInfo = [aUserInfo copy];
    }
    return n;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

@end

/* (the ivars are public: a post looks at every entry, and the properties' accessors cost more than the comparison) */
@interface _CRObserverEntry : NSObject {
@public
    __weak id _observer;
    SEL _selector;
    NSString *_name;
    __weak id _object;
    BOOL _ofObject; /* for the posts of one object: of none, once that is gone */
    BOOL _leaves;   /* it was removed, also for the posts which run (atomic: they read it without the lock) */
}
@end

@implementation _CRObserverEntry
@end

/* Any thread may add and remove observers and post. The lock is held only while the list itself is read or changed: the
   observers are called, and the weak references looked at (which may turn out to be the last to keep an object, whose
   -dealloc removes it from here), without it, on a copy of the list. What a post reads of an entry does not change once
   it is in the list, but for _leaves. As on macOS (probed) an observer which is removed during a post is not called by it any
   more, and one which is added is not called yet, also when it was removed and is added again. */
@implementation NSNotificationCenter {
    NSMutableArray<_CRObserverEntry *> *_entries;
    NSArray<_CRObserverEntry *> *_snapshot; /* the copy, kept until the list changes: most posts follow another one */
    pthread_mutex_t _lock;
}

+ (NSNotificationCenter *)defaultCenter {
    static NSNotificationCenter *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSNotificationCenter alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _entries = [NSMutableArray array];
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc {
    pthread_mutex_destroy(&_lock);
}

- (NSArray<_CRObserverEntry *> *)_crSnapshot {
    pthread_mutex_lock(&_lock);
    if (!_snapshot) _snapshot = [_entries copy];
    NSArray<_CRObserverEntry *> *snapshot = _snapshot;
    pthread_mutex_unlock(&_lock);
    return snapshot;
}

- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject {
    if (!observer || !aSelector) return;
    _CRObserverEntry *e = [[_CRObserverEntry alloc] init];
    e->_observer = observer;
    e->_selector = aSelector;
    e->_name = [aName copy];
    e->_object = anObject;
    e->_ofObject = anObject != nil;
    pthread_mutex_lock(&_lock);
    [_entries addObject:e];
    _snapshot = nil;
    pthread_mutex_unlock(&_lock);
}

- (void)removeObserver:(id)observer {
    [self removeObserver:observer name:nil object:nil];
}

- (void)removeObserver:(id)observer name:(NSString *)aName object:(id)anObject {
    if (!observer) return;
    /* those of the observer, and of observers which are gone */
    NSMutableArray<_CRObserverEntry *> *leaving = nil;
    for (_CRObserverEntry *e in [self _crSnapshot]) {
        id obs = e->_observer;
        if (obs == nil || (obs == observer &&
            (!aName || [aName isEqualToString:e->_name]) &&
            (!anObject || anObject == e->_object))) {
            if (!leaving) leaving = [NSMutableArray array];
            [leaving addObject:e];
        }
    }
    if (!leaving) return;
    pthread_mutex_lock(&_lock);
    for (_CRObserverEntry *e in leaving) __atomic_store_n(&e->_leaves, YES, __ATOMIC_RELEASE);
    NSMutableArray<_CRObserverEntry *> *staying = [NSMutableArray arrayWithCapacity:_entries.count];
    for (_CRObserverEntry *e in _entries) {
        if (!e->_leaves) [staying addObject:e];
    }
    _entries = staying;
    _snapshot = nil;
    pthread_mutex_unlock(&_lock);
}

- (void)postNotificationName:(NSString *)aName object:(id)anObject {
    [self postNotificationName:aName object:anObject userInfo:nil];
}

- (void)postNotificationName:(NSString *)aName object:(id)anObject userInfo:(NSDictionary *)aUserInfo {
    /* Most notifications (the expansion of every item of an outline, for one) have no observer: find those which have
       before anything is made for them. The observers are called from a snapshot: they may add and remove observers. */
    NSMutableArray<_CRObserverEntry *> *matching = nil;
    for (_CRObserverEntry *e in [self _crSnapshot]) {
        if (e->_name && e->_name != aName && ![e->_name isEqualToString:aName]) continue;
        if (e->_ofObject && (!anObject || e->_object != anObject)) continue;
        if (!matching) matching = [NSMutableArray array];
        [matching addObject:e];
    }
    if (!matching) return;
    NSNotification *notif = [NSNotification notificationWithName:aName object:anObject userInfo:aUserInfo];
    for (_CRObserverEntry *e in matching) {
        if (__atomic_load_n(&e->_leaves, __ATOMIC_ACQUIRE)) continue;
        id obs = e->_observer;
        if (!obs) continue;
        IMP imp = class_getMethodImplementation(object_getClass(obs), e->_selector);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(obs, e->_selector, notif);
        }
    }
}

@end

/* --- NSTimer (on the timers of the main loop, _CRPlatform.h) --- */

@interface NSTimer () {
@public
    id _target; /* retained, with the user info and the block, until the timer is invalid (as in AppKit) */
    SEL _selector;
    id _userInfo;
    void (^_block)(NSTimer *);
    BOOL _repeats;
    BOOL _valid;
    BOOL _firesOutside;  /* of modal sessions: added for the default mode or the common modes */
    BOOL _firesInModal;  /* added for the modal panel mode or the common modes */
    BOOL _firesTracking; /* added for the event tracking mode or the common modes */
    BOOL _scheduled;     /* added to the run loop: the timer has a reference to itself */
    BOOL _held;          /* due, but not in this mode: it is in g_heldTimers and fires when the mode changes */
    BOOL _setToThePast;  /* its date had passed when it was set: the next one counts from the call */
    BOOL _delayIsCapped; /* the timer of the main loop ends before the date (it takes no more than 24 days) */
    NSTimeInterval _interval; /* 0: does not repeat */
    double _fireTime;         /* when it is due (_CRPlatformUnixTime) */
    unsigned long _timerId;   /* the timer of the main loop which waits for that, 0: none */
}
@end

/* The run loop modes, as far as timers see them: a modal session (-runModalForWindow:, -[NSAlert runModal],
   -[NSSavePanel runModal]: AppKit's modal panel mode), or none. A timer of the default mode (scheduledTimer...) does not
   fire in a session, one which was added for NSModalPanelRunLoopMode only does not fire outside of one; the common modes
   are both, and the tracking mode too.
   A loop which tracks the mouse (a loop of the program, an open menu, a press on a table and others: _CRTrackingLoopRuns)
   is a mode of its own, in a session and outside of one: only timers of the event tracking mode and of the common modes
   fire, as measured on macOS 27. While the button is held on another control those of the default mode go on, as there,
   and those of the tracking mode fire as well.
   No loop runs in a mode which the program invented, so a timer which was added only for one never fires.
   A timer which comes due in the wrong mode is held, and fires once when the mode changes, as in AppKit.
   Timers fire on the main thread and sessions run there; the lock is for a timer which another thread invalidates. */
static int g_modalDepth;
static int g_trackingModalDepth; /* g_modalDepth when a loop which tracks the mouse began */
/* AppKit's answers: whether the mouse is tracked now, and whether that is in a loop which holds back the other modes */
BOOL (*_CRMouseIsTrackedHook)(void);
BOOL (*_CRTrackingLoopRunsHook)(void);
void (*_CRModalModeBeginsHook)(void); /* AppKit hears that a session begins */
#define CR_TRACKING_RETRY_MS 20
static pthread_mutex_t g_heldTimersLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray<NSTimer *> *g_heldTimers;

@interface NSTimer (CRRunLoopModes)
- (void)_addToRunLoopMode:(NSString *)mode;
@end

static void _cr_timer_start(NSTimer *timer);

/* (not in a session which was started from inside of the loop: that is the inner one) */
static BOOL _cr_tracking_loop_is_inner(void) {
    return g_modalDepth <= g_trackingModalDepth;
}

static BOOL _cr_tracking_loop_runs(void) {
    return _cr_tracking_loop_is_inner() && _CRTrackingLoopRunsHook && _CRTrackingLoopRunsHook();
}

static BOOL _cr_timer_fires_now(NSTimer *timer) {
    if (_cr_tracking_loop_runs()) return timer->_firesTracking;
    if (timer->_firesTracking && _cr_tracking_loop_is_inner() && _CRMouseIsTrackedHook && _CRMouseIsTrackedHook()) {
        return YES;
    }
    return g_modalDepth > 0 ? timer->_firesInModal : timer->_firesOutside;
}

static void _cr_timer_hold(NSTimer *timer) {
    pthread_mutex_lock(&g_heldTimersLock);
    if (!timer->_held) {
        timer->_held = YES;
        if (!g_heldTimers) g_heldTimers = [NSMutableArray array];
        [g_heldTimers addObject:timer];
    }
    pthread_mutex_unlock(&g_heldTimersLock);
}

static void _cr_timer_unhold(NSTimer *timer) {
    pthread_mutex_lock(&g_heldTimersLock);
    if (timer->_held) {
        timer->_held = NO;
        [g_heldTimers removeObject:timer];
    }
    pthread_mutex_unlock(&g_heldTimersLock);
}

/* The held timers which may fire now do so from the main loop, after the code which began or ended the session. (Not from
   the main queue: it stands still in a session which a block of that queue runs.) While a loop tracks the mouse the
   others are started too, to ask again until it ends: nothing tells of its end (a session inside of it held them). */
static void _cr_timers_mode_changed(void) {
    pthread_mutex_lock(&g_heldTimersLock);
    NSArray<NSTimer *> *held = g_heldTimers.count ? [NSArray arrayWithArray:g_heldTimers] : nil;
    pthread_mutex_unlock(&g_heldTimersLock);
    for (NSTimer *timer in held) {
        if (!_cr_timer_fires_now(timer) && !_cr_tracking_loop_runs()) continue;
        _cr_timer_unhold(timer);
        if (timer->_valid) _cr_timer_start(timer);
    }
}

void _CRTimersEnterModalMode(void) {
    if (_CRModalModeBeginsHook) _CRModalModeBeginsHook();
    if (g_modalDepth++ == 0) _cr_timers_mode_changed();
}

void _CRTimersLeaveModalMode(void) {
    if (g_modalDepth > 0 && --g_modalDepth == 0) _cr_timers_mode_changed();
}

/* (nothing is to be done at the end: a timer which came due meanwhile asks again every few milliseconds) */
void _CRTimersTrackingBegan(void) {
    g_trackingModalDepth = g_modalDepth;
    _cr_timers_mode_changed();
}

/* Calls what the timer calls (which may invalidate the timer: the locals keep the target and the block) */
static void _cr_timer_call(NSTimer *timer) {
    __attribute__((objc_precise_lifetime)) void (^block)(NSTimer *) = timer->_block;
    if (block) {
        block(timer);
        return;
    }
    __attribute__((objc_precise_lifetime)) id target = timer->_target;
    if (!target) return;
    IMP imp = class_getMethodImplementation(object_getClass(target), timer->_selector);
    if (imp) {
        ((void (*)(id, SEL, id))(void *)imp)(target, timer->_selector, timer);
    }
}

/* The time after the one which has just fired: a multiple of the interval later, times which have passed are left out */
static void _cr_timer_advance(NSTimer *timer) {
    double now = _CRPlatformUnixTime();
    double next = now + timer->_interval;
    if (!timer->_setToThePast) {
        double steps = floor((now - timer->_fireTime) / timer->_interval) + 1;
        double onSchedule = timer->_fireTime + (steps > 1 ? steps : 1) * timer->_interval;
        /* (much later than the interval: the clock was set back) */
        if (onSchedule < next + 1) next = onSchedule;
    }
    timer->_fireTime = next;
    timer->_setToThePast = NO;
}

/* A timer of the main loop is for one time only */
static int _cr_timer_cb(void *context) {
    __attribute__((objc_precise_lifetime)) NSTimer *timer = (__bridge NSTimer *)context;
    timer->_timerId = 0;
    if (!timer->_valid) return 0;
    if (timer->_delayIsCapped) {
        _cr_timer_start(timer);
        return 0;
    }
    if (!_cr_timer_fires_now(timer)) {
        /* The end of the tracking has many ways (a release, a drag which takes the pointer, a window which is closed):
           asking again misses none of them */
        if (_cr_tracking_loop_runs()) {
            timer->_timerId = _CRPlatformTimerStart(CR_TRACKING_RETRY_MS, _cr_timer_cb, context);
        } else {
            _cr_timer_hold(timer);
        }
        return 0;
    }
    _cr_timer_call(timer);
    if (!timer->_valid) return 0; /* invalidated by what it called */
    if (!timer->_repeats) {
        [timer invalidate];
    } else if (!timer->_timerId) { /* (what it called has not set another date) */
        _cr_timer_advance(timer);
        _cr_timer_start(timer);
    }
    return 0;
}

/* Waits for the date of the timer, which is scheduled */
static void _cr_timer_start(NSTimer *timer) {
    const double longest = 0x7fffffff; /* of a timer of Windows, in milliseconds */
    double left = ceil((timer->_fireTime - _CRPlatformUnixTime()) * 1000.0);
    timer->_delayIsCapped = left > longest;
    unsigned int milliseconds = left > longest ? (unsigned int)longest : left > 1 ? (unsigned int)left : 1;
    timer->_timerId = _CRPlatformTimerStart(milliseconds, _cr_timer_cb, (__bridge void *)timer);
}

@implementation NSTimer

static void _cr_timer_set_time(NSTimer *timer, double unixTime) {
    timer->_fireTime = unixTime;
    timer->_setToThePast = unixTime < _CRPlatformUnixTime();
}

/* A timer which is in no run loop yet */
static void _cr_timer_init(NSTimer *timer, double unixTime, NSTimeInterval interval, BOOL repeats) {
    timer->_interval = !repeats ? 0 : interval > 0 ? interval : 0.0001; /* (Apple's least interval) */
    timer->_repeats = repeats;
    timer->_valid = YES;
    _cr_timer_set_time(timer, unixTime);
}

- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)ti
                          target:(id)t
                        selector:(SEL)s
                        userInfo:(id)ui
                         repeats:(BOOL)rep {
    self = [super init];
    if (self) {
        _cr_timer_init(self, date.timeIntervalSince1970, ti, rep);
        _target = t;
        _selector = s;
        _userInfo = ui;
    }
    return self;
}

- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)interval
                         repeats:(BOOL)repeats
                           block:(void (^)(NSTimer *timer))block {
    self = [super init];
    if (self) {
        _cr_timer_init(self, date.timeIntervalSince1970, interval, repeats);
        _block = [block copy];
    }
    return self;
}

+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)ti
                            target:(id)aTarget
                          selector:(SEL)aSelector
                          userInfo:(id)userInfo
                           repeats:(BOOL)yesOrNo {
    return [[self alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:ti]
                                 interval:ti
                                   target:aTarget
                                 selector:aSelector
                                 userInfo:userInfo
                                  repeats:yesOrNo];
}

+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)interval
                           repeats:(BOOL)repeats
                             block:(void (^)(NSTimer *timer))block {
    return [[self alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:interval]
                                 interval:interval
                                  repeats:repeats
                                    block:block];
}

+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)aTarget
                                   selector:(SEL)aSelector
                                   userInfo:(id)userInfo
                                    repeats:(BOOL)yesOrNo {
    NSTimer *t = [self timerWithTimeInterval:ti target:aTarget selector:aSelector userInfo:userInfo repeats:yesOrNo];
    [t _addToRunLoopMode:NSDefaultRunLoopMode];
    return t;
}

+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)interval
                                    repeats:(BOOL)repeats
                                      block:(void (^)(NSTimer *timer))block {
    NSTimer *t = [self timerWithTimeInterval:interval repeats:repeats block:block];
    [t _addToRunLoopMode:NSDefaultRunLoopMode];
    return t;
}

- (BOOL)isValid { return _valid; }
- (id)userInfo { return _userInfo; }

/* As in AppKit: what the timer calls, now; a timer which does not repeat is invalidated, one which repeats keeps its
   schedule */
- (void)fire {
    if (!_valid) return;
    __attribute__((objc_precise_lifetime)) NSTimer *keep = self;
    _cr_timer_call(keep);
    if (!keep->_repeats) [keep invalidate];
}

- (NSTimeInterval)timeInterval { return _interval; }

/* As in AppKit: while the timer calls its target the date is still the one which has come, and an invalid timer has the
   reference date */
- (NSDate *)fireDate {
    if (!_valid) return [NSDate dateWithTimeIntervalSinceReferenceDate:0];
    return [NSDate dateWithTimeIntervalSince1970:_fireTime];
}

- (void)setFireDate:(NSDate *)fireDate {
    if (!_valid || !fireDate) return;
    _cr_timer_set_time(self, fireDate.timeIntervalSince1970);
    if (!_scheduled) return;
    _cr_timer_unhold(self);
    if (_timerId) _CRPlatformTimerStop(_timerId);
    _cr_timer_start(self);
}

/* -[NSRunLoop addTimer:forMode:]. The first call starts the timer. A mode which is none of those here is one which the
   program invented: the timer is retained as any other, and held when it comes due. */
- (void)_addToRunLoopMode:(NSString *)mode {
    if (!_valid) return;
    if (!mode || [mode isEqualToString:NSDefaultRunLoopMode]) {
        _firesOutside = YES;
    } else if ([mode isEqualToString:@"NSModalPanelRunLoopMode"]) { /* (AppKit's constant) */
        _firesInModal = YES;
    } else if ([mode isEqualToString:@"NSEventTrackingRunLoopMode"]) { /* (AppKit's too) */
        _firesTracking = YES;
    } else if ([mode isEqualToString:NSRunLoopCommonModes]) {
        _firesOutside = _firesInModal = _firesTracking = YES;
    }
    if (!_scheduled) {
        _scheduled = YES;
        (void)(__bridge_retained void *)self; /* -invalidate gives it up */
        _cr_timer_start(self);
    } else if (_held && _cr_timer_fires_now(self)) {
        _cr_timer_unhold(self);
        _cr_timer_start(self);
    }
}

- (void)invalidate {
    if (!_valid) return;
    __attribute__((objc_precise_lifetime)) NSTimer *keep = self;
    keep->_valid = NO;
    if (keep->_timerId) {
        _CRPlatformTimerStop(keep->_timerId);
        keep->_timerId = 0;
    }
    _cr_timer_unhold(keep);
    keep->_target = nil;
    keep->_userInfo = nil;
    keep->_block = nil;
    if (keep->_scheduled) {
        keep->_scheduled = NO;
        /* the reference of -_addToRunLoopMode: */
        NSTimer *own = (__bridge_transfer NSTimer *)(__bridge void *)keep;
        (void)own;
    }
}

@end

/* --- NSFileManager --- */

@implementation NSFileManager

+ (NSFileManager *)defaultManager {
    static NSFileManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSFileManager alloc] init];
    });
    return shared;
}

- (BOOL)fileExistsAtPath:(NSString *)path {
    return [self fileExistsAtPath:path isDirectory:NULL];
}

- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (!path) return NO;
    int directory = 0;
    if (_CRPlatformStat([path UTF8String], &directory) != 0) return NO;
    if (isDirectory) *isDirectory = directory ? YES : NO;
    return YES;
}

static void _cr_collect_name(const char *name, void *context) {
    NSMutableArray<NSString *> *names = (__bridge NSMutableArray *)context;
    NSString *s = [NSString stringWithUTF8String:name];
    if (s) [names addObject:s];
}

- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
    NSMutableArray<NSString *> *res = [NSMutableArray array];
    int err = path.length > 0 ? _CRPlatformListDirectory([path UTF8String], _cr_collect_name, (__bridge void *)res)
                              : ENOENT;
    if (err != 0) {
        if (error) *error = _CRFileError(err, NO, path);
        return nil;
    }
    return res;
}

/* 0, or the errno value of the failure */
static int _cr_make_directory(const char *path, BOOL createIntermediates) {
    if (!*path) return ENOENT;
    if (!createIntermediates) return _CRPlatformMakeDirectory(path); /* EEXIST for a directory too */
    int isDirectory = 0;
    if (_CRPlatformStat(path, &isDirectory) == 0) return isDirectory ? 0 : EEXIST;
    char *copy = strdup(path);
    if (!copy) return ENOMEM;
    /* the directories on the way (those which are there say EEXIST; a file on the way makes the last one fail) */
    for (char *s = copy + 1; *s; s++) {
        if (_cr_is_path_separator(*s)) {
            char separator = *s;
            *s = '\0';
            _CRPlatformMakeDirectory(copy);
            *s = separator;
        }
    }
    int err = _CRPlatformMakeDirectory(copy);
    /* (with a trailing separator the directory was made on the way) */
    if (err == EEXIST && _CRPlatformStat(copy, &isDirectory) == 0 && isDirectory) err = 0;
    free(copy);
    return err;
}

/* The file on the way to `path` which is no directory; `path` when there is none */
static NSString *_cr_file_in_the_way(NSString *path) {
    for (NSString *at = path; at.length > 0;) {
        int isDirectory = 0;
        if (_CRPlatformStat([at UTF8String], &isDirectory) == 0) return isDirectory ? path : at;
        NSString *parent = at.stringByDeletingLastPathComponent;
        if (parent.length >= at.length) break;
        at = parent;
    }
    return path;
}

/* As on macOS: a directory which is there already is an error (NSFileWriteFileExistsError) unless createIntermediates
   is YES, a file there always is; the errors are those of _CRFileError. When the directories on the way are to be made
   and one of them is a file, the error names that file. */
- (BOOL)createDirectoryAtPath:(NSString *)path
  withIntermediateDirectories:(BOOL)createIntermediates
                   attributes:(NSDictionary *)attributes
                        error:(NSError **)error {
    (void)attributes;
    int err = _cr_make_directory(path ? [path UTF8String] : "", createIntermediates);
    if (err == 0) return YES;
    if (error) *error = _CRFileError(err, YES, createIntermediates && err == ENOTDIR ? _cr_file_in_the_way(path) : path);
    return NO;
}

/* A directory goes with all it holds; a symbolic link is removed itself, not what it leads to */
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error {
    int err = path.length > 0 ? _CRPlatformRemoveTree([path UTF8String]) : ENOENT;
    if (err == 0) return YES;
    if (error) *error = _CRFileError(err, YES, path);
    return NO;
}

/* (the error for another address than a file's is the one of reading on macOS, with the path of the address) */
- (BOOL)removeItemAtURL:(NSURL *)URL error:(NSError **)error {
    if (!URL.isFileURL) {
        if (error) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            NSString *path = URL.path;
            if (path) info[NSFilePathErrorKey] = path;
            if (URL) info[NSURLErrorKey] = URL;
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnsupportedSchemeError userInfo:info];
        }
        return NO;
    }
    return [self removeItemAtPath:URL.path error:error];
}

- (BOOL)createDirectoryAtURL:(NSURL *)url
 withIntermediateDirectories:(BOOL)createIntermediates
                  attributes:(NSDictionary *)attributes
                       error:(NSError **)error {
    return [self createDirectoryAtPath:url.path
           withIntermediateDirectories:createIntermediates
                            attributes:attributes
                                 error:error];
}

- (NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url
                    includingPropertiesForKeys:(NSArray *)keys
                                       options:(NSUInteger)mask
                                         error:(NSError **)error {
    (void)keys; (void)mask;
    NSArray<NSString *> *names = [self contentsOfDirectoryAtPath:url.path error:error];
    if (!names) return nil;
    NSMutableArray<NSURL *> *res = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *n in names) {
        [res addObject:[url URLByAppendingPathComponent:n]];
    }
    return res;
}

@end

/* --- NSBundle --- */

@implementation NSBundle

+ (NSBundle *)mainBundle {
    static NSBundle *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSBundle alloc] init];
    });
    return shared;
}

- (NSString *)bundlePath {
    char *path = _CRPlatformExecutablePath();
    NSString *dir = path ? [[NSString stringWithUTF8String:path] stringByDeletingLastPathComponent] : @".";
    free(path);
    return dir;
}

- (NSString *)resourcePath {
    return [self bundlePath];
}

- (NSURL *)resourceURL {
    return [NSURL fileURLWithPath:[self resourcePath]];
}

/* Added by the program; any thread may add one while others load their pictures */
static NSMutableArray<NSString *> *g_resourceDirectories;
static pthread_mutex_t g_resourceLock = PTHREAD_MUTEX_INITIALIZER;

/* The directories to look in, in order: from the environment, added by the program, the program's own */
static NSArray<NSString *> *_cr_resource_directories(NSBundle *bundle) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    const char *env = getenv("APEKITTEN_RESOURCE_PATH");
    if (env && *env) {
        NSString *separator = [NSString stringWithFormat:@"%c", _CRPlatformPathListSeparator()];
        for (NSString *d in [[NSString stringWithUTF8String:env] componentsSeparatedByString:separator]) {
            if (d.length > 0) [dirs addObject:d];
        }
    }
    pthread_mutex_lock(&g_resourceLock);
    if (g_resourceDirectories) [dirs addObjectsFromArray:g_resourceDirectories];
    pthread_mutex_unlock(&g_resourceLock);
    [dirs addObject:[bundle resourcePath]];
    return dirs;
}

+ (void)addResourceDirectory:(NSString *)path {
    if (!path || path.length == 0) return;
    pthread_mutex_lock(&g_resourceLock);
    if (!g_resourceDirectories) g_resourceDirectories = [NSMutableArray array];
    if (![g_resourceDirectories containsObject:path]) [g_resourceDirectories addObject:path];
    pthread_mutex_unlock(&g_resourceLock);
}

- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (!name) return nil;
    NSString *fname = (ext && ext.length > 0) ? [NSString stringWithFormat:@"%@.%@", name, ext] : name;
    for (NSString *dir in _cr_resource_directories(self)) {
        NSString *p = [dir stringByAppendingPathComponent:fname];
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
    }
    return nil;
}

- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
    NSString *p = [self pathForResource:name ofType:ext];
    return p ? [NSURL fileURLWithPath:p] : nil;
}

/* APEKITTEN STUB: always nil (docs/STUBS.md) */
- (id)objectForInfoDictionaryKey:(NSString *)key {
    (void)key;
    return nil;
}

- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    (void)tableName;
    if (value && value.length > 0) return value;
    return key ? key : @"";
}

@end

/* --- NSUserDefaults ---
   The values are in a JSON file. As on macOS a program does not have to say when they are saved: a change is written
   half a second later, together with those which followed it, and what is left when the program ends is written then.

   The values of a suite are in one store, which all objects of the suite in this process use: what is set through one is
   there in the others at once. Defaults which are registered are those of the whole process, whatever suite the object is
   for (both as on macOS).

   Several processes may use a file. A store remembers what was changed in this one, not the whole state: to save, it
   takes the file's lock, reads the file, puts its changes in and replaces the file. So processes do not undo each other's
   changes, but for the same key, where the last one to save wins; and a process finds out what others saved when it saves
   itself, with -synchronize, or when it makes another object of the suite. The file is replaced in one step: it is the
   old one or the new one, whole, when the program or the computer fails meanwhile or the disk is full. A save which
   fails is tried again with the next change and at the end of the program.

   Any thread may use an object. g_defaultsLock is for what is in memory and is held for moments only; g_defaultsFileLock
   is for one save at a time, and is taken first. */

#define DEFAULTS_SAVE_DELAY_MS 500
#define DEFAULTS_LOCK_WAIT_MS 1000 /* then it saves without the lock: a process which hangs does not stop this one */

static pthread_mutex_t g_defaultsLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_defaultsFileLock = PTHREAD_MUTEX_INITIALIZER;
static BOOL g_defaultsSaveScheduled;

/* The values of a suite (all but the path under g_defaultsLock) */
@interface _CRDefaultsStore : NSObject {
@public
    NSString *_filePath;
    NSDictionary *_saved;            /* what the file held when it was last read or written */
    NSMutableDictionary *_changes;   /* what is to be put into the file; NSNull for a key to take out */
    NSMutableDictionary *_unsavable; /* values which a file cannot hold: kept until the program ends */
    NSUInteger _saves;               /* how often it was saved */
}
- (instancetype)initWithPath:(NSString *)path;
- (void)readAgain;
- (BOOL)save;
@end

static NSMutableDictionary<NSString *, _CRDefaultsStore *> *g_defaultsStores; /* by path, kept until the program ends */
static NSMutableArray<_CRDefaultsStore *> *g_unsavedDefaults; /* those with changes which are not in the file */
static NSMutableDictionary *g_registeredDefaults; /* replaced by a new one, never changed */

/* Writes the data to the disk in place of the file (NSFoundationNet.m): 0 or an errno value */
extern int _CRDataReplaceFile(NSData *data, NSString *path);

/* An immutable copy of a value which a file can hold (strings, finite numbers, arrays and dictionaries of them), with all
   that is in it: the program may go on changing its own. nil for anything else. */
static id _cr_defaults_copy(id value) {
    if ([value isKindOfClass:[NSString class]]) return [value copy];
    if ([value isKindOfClass:[NSNumber class]]) return isfinite([value doubleValue]) ? value : nil;
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *items = [NSMutableArray array];
        for (id item in value) {
            id copy = _cr_defaults_copy(item);
            if (!copy) return nil;
            [items addObject:copy];
        }
        return [items copy];
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *items = [NSMutableDictionary dictionary];
        for (id key in value) {
            id copy = [key isKindOfClass:[NSString class]] ? _cr_defaults_copy([value objectForKey:key]) : nil;
            if (!copy) return nil;
            [items setObject:copy forKey:key];
        }
        return [items copy];
    }
    return nil;
}

/* Saves every store which has changes */
static void _cr_defaults_save_all(void) {
    pthread_mutex_lock(&g_defaultsLock);
    NSArray<_CRDefaultsStore *> *unsaved = [g_unsavedDefaults copy];
    pthread_mutex_unlock(&g_defaultsLock);
    for (_CRDefaultsStore *store in unsaved) [store save];
}

/* The end of the application (NSApplication.m): while its threads still run */
void _CRUserDefaultsSaveAll(void) {
    @autoreleasepool {
        _cr_defaults_save_all();
    }
}

static void _cr_defaults_save_at_exit(void) {
#ifdef _WIN32
    /* A library is told of the end after the other threads were stopped, wherever they were: a lock which one of them had
       is never released */
    pthread_mutex_t *locks[] = { &g_defaultsFileLock, &g_defaultsLock };
    for (int i = 0; i < 2; i++) {
        for (int attempt = 0; pthread_mutex_trylock(locks[i]) != 0; attempt++) {
            if (attempt == 50) return;
            usleep(10000);
        }
        pthread_mutex_unlock(locks[i]);
    }
#endif
    _CRUserDefaultsSaveAll();
}

/* The store has a change to save; g_defaultsLock is held */
static void _cr_defaults_changed(_CRDefaultsStore *store) {
    static BOOL registered;
    if (!registered) {
        registered = YES;
        g_unsavedDefaults = [NSMutableArray array];
        atexit(_cr_defaults_save_at_exit);
    }
    if (![g_unsavedDefaults containsObject:store]) [g_unsavedDefaults addObject:store];
    if (g_defaultsSaveScheduled) return;
    g_defaultsSaveScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, DEFAULTS_SAVE_DELAY_MS * (int64_t)NSEC_PER_MSEC),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        pthread_mutex_lock(&g_defaultsLock);
        g_defaultsSaveScheduled = NO; /* a change from now on is for the next save */
        pthread_mutex_unlock(&g_defaultsLock);
        _CRUserDefaultsSaveAll();
    });
}

static NSString *_cr_user_defaults_path(NSString *suite) {
    char *config = _CRPlatformConfigDirectory();
    NSString *baseDir = config ? [NSString stringWithUTF8String:config] : @".";
    free(config);
    NSString *dir = [baseDir stringByAppendingPathComponent:@"apekitten"];
    NSString *name = (suite && suite.length > 0) ? suite : @"defaults";
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.json", name]];
}

/* The one store of the suite, with what is in the file now */
static _CRDefaultsStore *_cr_defaults_store(NSString *suite) {
    NSString *path = _cr_user_defaults_path(suite);
    pthread_mutex_lock(&g_defaultsLock);
    if (!g_defaultsStores) g_defaultsStores = [NSMutableDictionary dictionary];
    _CRDefaultsStore *store = [g_defaultsStores objectForKey:path];
    if (!store) {
        store = [[_CRDefaultsStore alloc] initWithPath:path];
        [g_defaultsStores setObject:store forKey:path];
    }
    pthread_mutex_unlock(&g_defaultsLock);
    [store readAgain];
    return store;
}

@implementation NSUserDefaults {
    _CRDefaultsStore *_store;
}

+ (NSUserDefaults *)standardUserDefaults {
    static NSUserDefaults *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSUserDefaults alloc] initWithSuiteName:nil];
    });
    return shared;
}

- (instancetype)init {
    return [self initWithSuiteName:nil];
}

- (instancetype)initWithSuiteName:(NSString *)suitename {
    self = [super init];
    if (self) _store = _cr_defaults_store(suitename);
    return self;
}

- (void)registerDefaults:(NSDictionary *)registrationDictionary {
    if (!registrationDictionary) return;
    NSDictionary *added = [NSDictionary dictionaryWithDictionary:registrationDictionary];
    pthread_mutex_lock(&g_defaultsLock);
    NSMutableDictionary *registered = g_registeredDefaults ? [g_registeredDefaults mutableCopy] : [NSMutableDictionary dictionary];
    for (id k in added) [registered setObject:[added objectForKey:k] forKey:k];
    /* (released without the lock: the values of the program may do anything when they go) */
    __attribute__((objc_precise_lifetime)) NSMutableDictionary *before = g_registeredDefaults;
    g_registeredDefaults = registered;
    pthread_mutex_unlock(&g_defaultsLock);
    (void)before;
}

/* Set by the AppKit part, when it is linked: whether the desktop's theme is dark. (A hook and not a weak symbol, which
   Windows does not have.) */
BOOL (*_CRThemeIsDarkHook)(void);

- (id)objectForKey:(NSString *)defaultName {
    if (!defaultName) return nil;
    pthread_mutex_lock(&g_defaultsLock);
    id v = [_store->_unsavable objectForKey:defaultName];
    if (!v) v = [_store->_changes objectForKey:defaultName] ?: [_store->_saved objectForKey:defaultName];
    if (!v || v == [NSNull null]) v = [g_registeredDefaults objectForKey:defaultName];
    pthread_mutex_unlock(&g_defaultsLock);
    if (v != nil) return v;
    /* The system's setting that programs read to find out whether the dark appearance is on */
    if ([defaultName isEqualToString:@"AppleInterfaceStyle"] && _CRThemeIsDarkHook && _CRThemeIsDarkHook()) return @"Dark";
    return nil;
}

- (void)setObject:(id)value forKey:(NSString *)defaultName {
    if (!defaultName) return;
    id copy = _cr_defaults_copy(value);
    if (value && !copy) {
        /* (AppKit's Foundation raises for a value which is not of a property list, and can save dates and data) */
        fprintf(stderr, "NSUserDefaults: the value for %s cannot be saved, it is kept until the program ends\n",
                defaultName.UTF8String);
    }
    pthread_mutex_lock(&g_defaultsLock);
    /* (released without the lock, as above) */
    __attribute__((objc_precise_lifetime)) id before = [_store->_unsavable objectForKey:defaultName];
    if (value && !copy) {
        [_store->_unsavable setObject:value forKey:defaultName];
    } else if (before) {
        [_store->_unsavable removeObjectForKey:defaultName];
    }
    [_store->_changes setObject:copy ?: [NSNull null] forKey:defaultName];
    _cr_defaults_changed(_store);
    pthread_mutex_unlock(&g_defaultsLock);
    (void)before;
}

- (void)removeObjectForKey:(NSString *)defaultName {
    [self setObject:nil forKey:defaultName];
}

- (NSString *)stringForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

- (NSArray *)arrayForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v isKindOfClass:[NSArray class]] ? v : nil;
}

- (NSDictionary *)dictionaryForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v isKindOfClass:[NSDictionary class]] ? v : nil;
}

- (NSInteger)integerForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}

- (void)setInteger:(NSInteger)value forKey:(NSString *)defaultName {
    [self setObject:@(value) forKey:defaultName];
}

- (BOOL)boolForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

- (void)setBool:(BOOL)value forKey:(NSString *)defaultName {
    [self setObject:@(value) forKey:defaultName];
}

- (float)floatForKey:(NSString *)defaultName {
    return (float)[self doubleForKey:defaultName];
}

- (void)setFloat:(float)value forKey:(NSString *)defaultName {
    [self setDouble:(double)value forKey:defaultName];
}

- (double)doubleForKey:(NSString *)defaultName {
    id v = [self objectForKey:defaultName];
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0.0;
}

- (void)setDouble:(double)value forKey:(NSString *)defaultName {
    [self setObject:@(value) forKey:defaultName];
}

/* Saves the changes now, and sees those which others saved */
- (BOOL)synchronize {
    return [_store save];
}

@end

/* The values of `file` with the changes put in */
static NSDictionary *_cr_defaults_merge(NSDictionary *file, NSDictionary *changes) {
    NSMutableDictionary *merged = [file mutableCopy];
    for (NSString *key in changes) {
        id value = [changes objectForKey:key];
        if (value == [NSNull null]) [merged removeObjectForKey:key];
        else [merged setObject:value forKey:key];
    }
    return merged;
}

/* Replaces the file. Another program may have it open for a moment, which refuses that on Windows. */
static BOOL _cr_defaults_write(NSDictionary *values, NSString *path) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:values options:0 error:NULL];
    if (!data) return NO;
    int error = _CRDataReplaceFile(data, path);
    for (int attempt = 0; (error == EACCES || error == EPERM || error == EBUSY) && attempt < 5; attempt++) {
        usleep(20000);
        error = _CRDataReplaceFile(data, path);
    }
    if (error != 0) fprintf(stderr, "NSUserDefaults: cannot write %s: %s\n", path.UTF8String, strerror(error));
    return error == 0;
}

@implementation _CRDefaultsStore

- (instancetype)initWithPath:(NSString *)path {
    self = [super init];
    if (self) {
        _filePath = path;
        _saved = @{};
        _changes = [NSMutableDictionary dictionary];
        _unsavable = [NSMutableDictionary dictionary];
    }
    return self;
}

/* What is in the file; nil when there is no file or it holds something else, or when it cannot be read now (`failed`) */
- (NSDictionary *)readFile:(BOOL *)failed {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:_filePath options:0 error:&error];
    *failed = !data && error.code != NSFileReadNoSuchFileError;
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [parsed isKindOfClass:[NSDictionary class]] ? parsed : nil;
}

/* Takes what others saved from the file; one which is gone or holds something else changes nothing */
- (void)readAgain {
    pthread_mutex_lock(&g_defaultsLock);
    NSUInteger saves = _saves;
    pthread_mutex_unlock(&g_defaultsLock);
    BOOL failed = NO;
    NSDictionary *file = [self readFile:&failed];
    pthread_mutex_lock(&g_defaultsLock);
    if (file && _saves == saves) _saved = file; /* (else it was saved meanwhile, and what was read may be older) */
    pthread_mutex_unlock(&g_defaultsLock);
}

- (BOOL)save {
    pthread_mutex_lock(&g_defaultsFileLock);
    pthread_mutex_lock(&g_defaultsLock);
    NSDictionary *changes = [_changes copy];
    NSDictionary *values = _saved;
    pthread_mutex_unlock(&g_defaultsLock);

    [[NSFileManager defaultManager] createDirectoryAtPath:[_filePath stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    void *lock = _CRPlatformLockFile([_filePath stringByAppendingString:@".lock"].UTF8String, DEFAULTS_LOCK_WAIT_MS);
    BOOL failed = NO;
    NSDictionary *file = [self readFile:&failed];
    BOOL ok = !failed; /* (a file which is there and cannot be read is not replaced: it would lose what others saved) */
    if (ok) {
        /* a file which is gone or holds something else is made again, from what was in it */
        values = _cr_defaults_merge(file ?: values, changes);
        if (!file || ![values isEqual:file]) ok = _cr_defaults_write(values, _filePath);
    }
    _CRPlatformUnlockFile(lock);

    if (ok) {
        pthread_mutex_lock(&g_defaultsLock);
        _saved = values;
        _saves++;
        for (NSString *key in changes) { /* but for those which changed again meanwhile */
            if ([_changes objectForKey:key] == [changes objectForKey:key]) [_changes removeObjectForKey:key];
        }
        if (_changes.count == 0) [g_unsavedDefaults removeObject:self];
        pthread_mutex_unlock(&g_defaultsLock);
    }
    pthread_mutex_unlock(&g_defaultsFileLock);
    return ok;
}

@end

/* --- NSJSONSerialization --- */

/* Appends n bytes of UTF-8 which are whole characters (a string is valid UTF-8 from the moment it is made: bytes cannot
   be appended one at a time) */
static void _cr_json_append_bytes(NSMutableString *out, const char *bytes, size_t n) {
    if (!n) return;
    char *copy = (char *)malloc(n + 1);
    if (!copy) return;
    memcpy(copy, bytes, n);
    copy[n] = '\0';
    [out appendString:[NSString stringWithUTF8String:copy]];
    free(copy);
}

static void _cr_json_append_escaped(NSMutableString *out, NSString *s) {
    [out appendString:@"\""];
    const char *p = [s UTF8String];
    const char *run = p; /* the bytes since the last escape, copied together */
    while (*p) {
        unsigned char c = (unsigned char)*p++;
        if (c >= 0x20 && c != '"' && c != '\\') continue;
        _cr_json_append_bytes(out, run, (size_t)(p - 1 - run));
        run = p;
        switch (c) {
            case '"':  [out appendString:@"\\\""]; break;
            case '\\': [out appendString:@"\\\\"]; break;
            case '\b': [out appendString:@"\\b"]; break;
            case '\f': [out appendString:@"\\f"]; break;
            case '\n': [out appendString:@"\\n"]; break;
            case '\r': [out appendString:@"\\r"]; break;
            case '\t': [out appendString:@"\\t"]; break;
            default:
                [out appendFormat:@"\\u%04x", (unsigned int)c];
                break;
        }
    }
    _cr_json_append_bytes(out, run, (size_t)(p - run));
    [out appendString:@"\""];
}

/* NO for a number which JSON cannot hold (infinite, or none) */
static BOOL _cr_json_append_number(NSMutableString *out, NSNumber *number) {
    if (!isfinite([number doubleValue])) return NO;
    [out appendString:[number stringValue]];
    return YES;
}

static BOOL _cr_json_write_val(NSMutableString *out, id obj) {
    if (!obj) {
        [out appendString:@"null"];
        return YES;
    }
    if ([obj isKindOfClass:[NSString class]]) {
        _cr_json_append_escaped(out, (NSString *)obj);
        return YES;
    }
    if ([obj isKindOfClass:[NSNumber class]]) {
        return _cr_json_append_number(out, (NSNumber *)obj);
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        [out appendString:@"["];
        for (NSUInteger i = 0; i < arr.count; i++) {
            if (i > 0) [out appendString:@","];
            if (!_cr_json_write_val(out, arr[i])) return NO;
        }
        [out appendString:@"]"];
        return YES;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        [out appendString:@"{"];
        NSArray *keys = [dict allKeys];
        for (NSUInteger i = 0; i < keys.count; i++) {
            if (i > 0) [out appendString:@","];
            id k = keys[i];
            _cr_json_append_escaped(out, [k description]);
            [out appendString:@":"];
            if (!_cr_json_write_val(out, [dict objectForKey:k])) return NO;
        }
        [out appendString:@"}"];
        return YES;
    }
    return NO;
}

typedef struct {
    const char *s;
    size_t pos;
    size_t len;
} _CRJsonParser;

static void _cr_jp_skip(_CRJsonParser *jp) {
    while (jp->pos < jp->len && isspace((unsigned char)jp->s[jp->pos])) jp->pos++;
}

static id _cr_jp_parse_value(_CRJsonParser *jp);

static NSString *_cr_jp_parse_string(_CRJsonParser *jp) {
    if (jp->pos >= jp->len || jp->s[jp->pos] != '"') return nil;
    jp->pos++;
    NSMutableString *ms = [NSMutableString string];
    while (jp->pos < jp->len) {
        /* the plain bytes up to the next quote or backslash, together (they are whole characters) */
        size_t run = jp->pos;
        while (run < jp->len && jp->s[run] != '"' && jp->s[run] != '\\') run++;
        _cr_json_append_bytes(ms, jp->s + jp->pos, run - jp->pos);
        jp->pos = run;
        if (jp->pos >= jp->len) break;
        char c = jp->s[jp->pos++];
        if (c == '"') return [ms copy];
        if (c == '\\' && jp->pos < jp->len) {
            char e = jp->s[jp->pos++];
            switch (e) {
                case '"':  [ms appendString:@"\""]; break;
                case '\\': [ms appendString:@"\\"]; break;
                case '/':  [ms appendString:@"/"]; break;
                case 'b':  [ms appendString:@"\b"]; break;
                case 'f':  [ms appendString:@"\f"]; break;
                case 'n':  [ms appendString:@"\n"]; break;
                case 'r':  [ms appendString:@"\r"]; break;
                case 't':  [ms appendString:@"\t"]; break;
                case 'u': {
                    /* \uXXXX, a surrogate pair for a character beyond the BMP (an unpaired one becomes U+FFFD) */
                    unichar units[2];
                    NSUInteger count = 0;
                    for (int k = 0; k < 2; k++) {
                        size_t at = jp->pos;
                        if (k == 1) {
                            if (at + 6 > jp->len || jp->s[at] != '\\' || jp->s[at + 1] != 'u') break;
                            at += 2;
                        }
                        if (at + 4 > jp->len) break;
                        unsigned int v = 0;
                        int digits = 0;
                        for (; digits < 4; digits++) {
                            char h = jp->s[at + (size_t)digits];
                            int d = h >= '0' && h <= '9' ? h - '0' : h >= 'a' && h <= 'f' ? h - 'a' + 10
                                  : h >= 'A' && h <= 'F' ? h - 'A' + 10 : -1;
                            if (d < 0) break;
                            v = v * 16 + (unsigned int)d;
                        }
                        if (digits < 4) break;
                        if (k == 1 && (v & 0xFC00) != 0xDC00) break;
                        units[count++] = (unichar)v;
                        jp->pos = at + 4;
                        if ((v & 0xFC00) != 0xD800) break;
                    }
                    if (count) [ms appendString:[NSString stringWithCharacters:units length:count]];
                    break;
                }
                default: {
                    if ((unsigned char)e >= 0x80) {
                        jp->pos--; /* the first byte of a character: it is text, not an escape */
                        break;
                    }
                    char tmp[2] = { e, '\0' };
                    [ms appendString:[NSString stringWithUTF8String:tmp]];
                    break;
                }
            }
        } else {
            char tmp[2] = { c, '\0' };
            [ms appendString:[NSString stringWithUTF8String:tmp]];
        }
    }
    return nil;
}

static id _cr_jp_parse_value(_CRJsonParser *jp) {
    _cr_jp_skip(jp);
    if (jp->pos >= jp->len) return nil;
    char c = jp->s[jp->pos];
    if (c == '"') return _cr_jp_parse_string(jp);
    if (c == '[') {
        jp->pos++;
        NSMutableArray *arr = [NSMutableArray array];
        _cr_jp_skip(jp);
        if (jp->pos < jp->len && jp->s[jp->pos] == ']') { jp->pos++; return arr; }
        while (jp->pos < jp->len) {
            id v = _cr_jp_parse_value(jp);
            if (v) [arr addObject:v];
            _cr_jp_skip(jp);
            if (jp->pos < jp->len && jp->s[jp->pos] == ',') { jp->pos++; continue; }
            if (jp->pos < jp->len && jp->s[jp->pos] == ']') { jp->pos++; return arr; }
            break;
        }
        return nil;
    }
    if (c == '{') {
        jp->pos++;
        NSMutableDictionary *dict = [NSMutableDictionary dictionary];
        _cr_jp_skip(jp);
        if (jp->pos < jp->len && jp->s[jp->pos] == '}') { jp->pos++; return dict; }
        while (jp->pos < jp->len) {
            _cr_jp_skip(jp);
            NSString *k = _cr_jp_parse_string(jp);
            if (!k) return nil;
            _cr_jp_skip(jp);
            if (jp->pos >= jp->len || jp->s[jp->pos] != ':') return nil;
            jp->pos++;
            id v = _cr_jp_parse_value(jp);
            if (v) [dict setObject:v forKey:k];
            _cr_jp_skip(jp);
            if (jp->pos < jp->len && jp->s[jp->pos] == ',') { jp->pos++; continue; }
            if (jp->pos < jp->len && jp->s[jp->pos] == '}') { jp->pos++; return dict; }
            break;
        }
        return nil;
    }
    if (jp->pos + 4 <= jp->len && strncmp(jp->s + jp->pos, "true", 4) == 0) {
        jp->pos += 4;
        return [NSNumber numberWithBool:YES];
    }
    if (jp->pos + 5 <= jp->len && strncmp(jp->s + jp->pos, "false", 5) == 0) {
        jp->pos += 5;
        return [NSNumber numberWithBool:NO];
    }
    if (jp->pos + 4 <= jp->len && strncmp(jp->s + jp->pos, "null", 4) == 0) {
        jp->pos += 4;
        return nil;
    }
    if (c == '-' || isdigit((unsigned char)c)) {
        char number[512];
        size_t length = 0, end = jp->pos;
        int isFloat = 0;
        for (; end < jp->len && length + 1 < sizeof(number); end++) {
            char q = jp->s[end];
            if (!isdigit((unsigned char)q) && q != '.' && q != '-' && q != '+' && q != 'e' && q != 'E') break;
            number[length++] = q;
            if (q == '.' || q == 'e' || q == 'E') isFloat = 1;
        }
        number[length] = '\0';
        char *numberEnd = NULL;
        double d = _CRPlatformStrtod(number, &numberEnd);
        if (numberEnd != number + length) return nil;
        jp->pos = end;
        if (isFloat) return [NSNumber numberWithDouble:d];
        return [NSNumber numberWithLongLong:strtoll(number, NULL, 10)];
    }
    return nil;
}

@implementation NSJSONSerialization

+ (NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError **)error {
    (void)opt;
    NSMutableString *ms = [NSMutableString stringWithCapacity:128];
    if (!_cr_json_write_val(ms, obj)) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:3840 userInfo:nil];
        return nil;
    }
    const char *s = [ms UTF8String];
    return [NSData dataWithBytes:s length:strlen(s)];
}

+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    (void)opt;
    if (!data || !data.bytes || data.length == 0) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:3840 userInfo:nil];
        return nil;
    }
    _CRJsonParser jp = { (const char *)data.bytes, 0, (size_t)data.length };
    id res = _cr_jp_parse_value(&jp);
    if (!res && error) {
        *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:3840 userInfo:nil];
    }
    return res;
}

@end

/* --- NSUndoManager --- */

/* One registration: what to call on the target to undo */
@interface _CRUndoItem : NSObject
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL selector;
@property (nonatomic, strong) id object;
@property (nonatomic, copy) void (^handler)(id target);
@end

@implementation _CRUndoItem
@end

/* A group: registrations (_CRUndoItem) and groups ended inside of it, in the order they came. Undoing runs them
   last to first. */
@interface _CRUndoGroup : NSObject
@property (nonatomic, strong) NSMutableArray *entries;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL discardable;
@end

@implementation _CRUndoGroup
- (instancetype)init {
    self = [super init];
    if (self) {
        _entries = [NSMutableArray array];
        _name = @"";
    }
    return self;
}

- (void)perform {
    for (NSInteger i = (NSInteger)_entries.count - 1; i >= 0; i--) {
        id entry = _entries[(NSUInteger)i];
        if ([entry isKindOfClass:[_CRUndoGroup class]]) {
            [(_CRUndoGroup *)entry perform];
            continue;
        }
        _CRUndoItem *item = entry;
        id target = item.target;
        if (!target) continue;
        if (item.handler) {
            item.handler(target);
        } else if (item.selector) {
            IMP imp = class_getMethodImplementation(object_getClass(target), item.selector);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, item.selector, item.object);
        }
    }
}

/* Takes out what is for `target` (nil: all dead targets only); the number of registrations left */
- (NSUInteger)removeTarget:(id)target {
    NSUInteger left = 0;
    for (NSInteger i = (NSInteger)_entries.count - 1; i >= 0; i--) {
        id entry = _entries[(NSUInteger)i];
        if ([entry isKindOfClass:[_CRUndoGroup class]]) {
            if ([(_CRUndoGroup *)entry removeTarget:target] == 0) {
                [_entries removeObjectAtIndex:(NSUInteger)i];
            } else {
                left++;
            }
            continue;
        }
        id itemTarget = ((_CRUndoItem *)entry).target;
        if (!itemTarget || itemTarget == target) {
            [_entries removeObjectAtIndex:(NSUInteger)i];
        } else {
            left++;
        }
    }
    return left;
}
@end

static void _cr_undo_misuse(const char *what) {
    fprintf(stderr, "NSUndoManager: %s\n", what);
}

@implementation NSUndoManager {
    NSMutableArray<_CRUndoGroup *> *_undoStack;   /* ended groups, the last one is undone first */
    NSMutableArray<_CRUndoGroup *> *_redoStack;
    NSMutableArray<_CRUndoGroup *> *_openGroups;  /* begun and not ended, the last one is the innermost */
    BOOL _implicitOpen;                           /* _openGroups[0] was opened by the first registration of an event */
    NSUInteger _implicitEpoch;                    /* tells the end-of-pass block of an older group from this one */
    BOOL _isUndoing;
    BOOL _isRedoing;
    BOOL _groupsByEvent;
    NSUInteger _levelsOfUndo;
    NSInteger _disabledCount;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _undoStack = [NSMutableArray array];
        _redoStack = [NSMutableArray array];
        _openGroups = [NSMutableArray array];
        _groupsByEvent = YES;
    }
    return self;
}

- (BOOL)groupsByEvent { return _groupsByEvent; }
- (void)setGroupsByEvent:(BOOL)groupsByEvent { _groupsByEvent = groupsByEvent; }
- (NSUInteger)levelsOfUndo { return _levelsOfUndo; }
- (void)setLevelsOfUndo:(NSUInteger)levels {
    _levelsOfUndo = levels;
    [self _trimUndoStack];
}
- (NSInteger)groupingLevel { return (NSInteger)_openGroups.count; }
- (BOOL)isUndoRegistrationEnabled { return _disabledCount == 0; }
- (BOOL)isUndoing { return _isUndoing; }
- (BOOL)isRedoing { return _isRedoing; }

/* The group which is being built for the undo stack (not the redo group which an undo builds) */
- (_CRUndoGroup *)_pendingUndoGroup {
    return (!_isUndoing && !_isRedoing && _openGroups.count > 0) ? _openGroups[0] : nil;
}

- (BOOL)canUndo {
    _CRUndoGroup *open = [self _pendingUndoGroup];
    return _undoStack.count > 0 || (open && open.entries.count > 0);
}

- (BOOL)canRedo { return _redoStack.count > 0; }

- (NSString *)undoActionName {
    _CRUndoGroup *open = [self _pendingUndoGroup];
    if (open && open.entries.count > 0) return open.name;
    return _undoStack.count > 0 ? [_undoStack lastObject].name : @"";
}

- (NSString *)redoActionName { return _redoStack.count > 0 ? [_redoStack lastObject].name : @""; }

- (BOOL)undoActionIsDiscardable {
    _CRUndoGroup *open = [self _pendingUndoGroup];
    if (open && open.entries.count > 0) return open.discardable;
    return _undoStack.count > 0 && [_undoStack lastObject].discardable;
}

- (BOOL)redoActionIsDiscardable { return _redoStack.count > 0 && [_redoStack lastObject].discardable; }

- (NSString *)undoMenuTitleForUndoActionName:(NSString *)actionName {
    if (!actionName.length) return _CRLocalized(@"Undo");
    return [NSString stringWithFormat:_CRLocalized(@"Undo %@"), actionName];
}

- (NSString *)redoMenuTitleForUndoActionName:(NSString *)actionName {
    if (!actionName.length) return _CRLocalized(@"Redo");
    return [NSString stringWithFormat:_CRLocalized(@"Redo %@"), actionName];
}

- (NSString *)undoMenuItemTitle { return [self undoMenuTitleForUndoActionName:self.undoActionName]; }
- (NSString *)redoMenuItemTitle { return [self redoMenuTitleForUndoActionName:self.redoActionName]; }

- (void)_trimUndoStack {
    if (_levelsOfUndo == 0) return;
    while (_undoStack.count > _levelsOfUndo) [_undoStack removeObjectAtIndex:0];
}

/* The first registration (or name) of an event opens its group; it ends when the main queue next runs, that is when
   what is running now has returned to the run loop */
- (void)_openEventGroup {
    [_openGroups addObject:[[_CRUndoGroup alloc] init]];
    _implicitOpen = YES;
    NSUInteger epoch = ++_implicitEpoch;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_implicitOpen && self->_implicitEpoch == epoch) {
            while (self->_openGroups.count > 0) [self endUndoGrouping];
        }
    });
}

/* The innermost open group, opened by the event when there is none (nil: there is none and it cannot be) */
- (_CRUndoGroup *)_currentGroupForRegistration {
    if (_openGroups.count == 0) {
        if (!_groupsByEvent) return nil;
        [self _openEventGroup];
    }
    return [_openGroups lastObject];
}

- (void)_register:(_CRUndoItem *)item {
    if (_disabledCount > 0) return;
    _CRUndoGroup *group = [self _currentGroupForRegistration];
    if (!group) {
        _cr_undo_misuse("a registration needs beginUndoGrouping when groupsByEvent is NO; ignored");
        return;
    }
    [group.entries addObject:item];
    /* a new action ends what could be redone, but what is registered while redoing is the action again */
    if (!_isUndoing && !_isRedoing) [_redoStack removeAllObjects];
}

- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(id)anObject {
    if (!target || !selector) return;
    _CRUndoItem *item = [[_CRUndoItem alloc] init];
    item.target = target;
    item.selector = selector;
    item.object = anObject;
    [self _register:item];
}

- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))undoHandler {
    if (!target || !undoHandler) return;
    _CRUndoItem *item = [[_CRUndoItem alloc] init];
    item.target = target;
    item.handler = undoHandler;
    [self _register:item];
}

- (void)beginUndoGrouping {
    if (_openGroups.count == 0 && _groupsByEvent) [self _openEventGroup];
    [_openGroups addObject:[[_CRUndoGroup alloc] init]];
}

- (void)endUndoGrouping {
    if (_openGroups.count == 0) {
        _cr_undo_misuse("endUndoGrouping without beginUndoGrouping; ignored");
        return;
    }
    _CRUndoGroup *group = [_openGroups lastObject];
    [_openGroups removeLastObject];
    if (_openGroups.count == 0) _implicitOpen = NO;
    if (group.entries.count == 0) return;
    _CRUndoGroup *parent = [_openGroups lastObject];
    if (parent) {
        /* an unnamed group takes the name of what ended in it */
        if (parent.name.length == 0) parent.name = group.name;
        parent.discardable = parent.discardable || group.discardable;
        [parent.entries addObject:group];
    } else if (_isUndoing) {
        [_redoStack addObject:group];
    } else {
        [_undoStack addObject:group];
        [self _trimUndoStack];
    }
}

- (void)enableUndoRegistration {
    if (_disabledCount > 0) _disabledCount--;
    else _cr_undo_misuse("enableUndoRegistration without disableUndoRegistration; ignored");
}

- (void)disableUndoRegistration { _disabledCount++; }

- (void)setActionName:(NSString *)actionName {
    _CRUndoGroup *group = [self _currentGroupForRegistration];
    if (!group) {
        _cr_undo_misuse("setActionName needs beginUndoGrouping when groupsByEvent is NO; ignored");
        return;
    }
    group.name = actionName ? actionName : @"";
}

- (void)setActionIsDiscardable:(BOOL)discardable {
    [[_openGroups lastObject] setDiscardable:discardable];
}

/* Undoes `group` (taken off its stack): what it registers meanwhile is the opposite step, with the same name unless
   the call names it */
- (void)_perform:(_CRUndoGroup *)group undoing:(BOOL)undoing {
    _CRUndoGroup *opposite = [[_CRUndoGroup alloc] init];
    opposite.name = group.name;
    NSMutableArray<_CRUndoGroup *> *savedOpen = [_openGroups copy];
    BOOL savedImplicit = _implicitOpen;
    [_openGroups removeAllObjects];
    _implicitOpen = NO;
    [_openGroups addObject:opposite];
    _isUndoing = undoing;
    _isRedoing = !undoing;
    [group perform];
    while (_openGroups.count > 1) [self endUndoGrouping];
    if (_openGroups.count == 1) {
        [_openGroups removeLastObject];
        if (opposite.entries.count > 0) {
            if (undoing) {
                [_redoStack addObject:opposite];
            } else {
                [_undoStack addObject:opposite];
                [self _trimUndoStack];
            }
        }
    }
    _isUndoing = NO;
    _isRedoing = NO;
    [_openGroups removeAllObjects];
    for (_CRUndoGroup *saved in savedOpen) [_openGroups addObject:saved];
    _implicitOpen = savedImplicit;
}

/* The group of this pass (opened by a registration) ends before undoing; open groups of the caller's are an error */
- (BOOL)_closeOpenGroupBeforeUndo {
    if (_openGroups.count > 1) {
        _cr_undo_misuse("undo with open groups; ignored");
        return NO;
    }
    if (_openGroups.count == 1) [self endUndoGrouping];
    return YES;
}

- (void)undo {
    if (_isUndoing || _isRedoing) return;
    if (![self _closeOpenGroupBeforeUndo]) return;
    if (_undoStack.count == 0) return;
    _CRUndoGroup *group = [_undoStack lastObject];
    [_undoStack removeLastObject];
    [self _perform:group undoing:YES];
}

- (void)undoNestedGroup { [self undo]; }

- (void)redo {
    if (_isUndoing || _isRedoing) return;
    if (_redoStack.count == 0) return;
    _CRUndoGroup *group = [_redoStack lastObject];
    [_redoStack removeLastObject];
    [self _perform:group undoing:NO];
}

- (void)removeAllActions {
    [_undoStack removeAllObjects];
    [_redoStack removeAllObjects];
    [_openGroups removeAllObjects];
    _implicitOpen = NO;
}

- (void)removeAllActionsWithTarget:(id)target {
    if (!target) return;
    for (NSMutableArray<_CRUndoGroup *> *stack in @[_undoStack, _redoStack, _openGroups]) {
        for (NSInteger i = (NSInteger)stack.count - 1; i >= 0; i--) {
            if ([stack[(NSUInteger)i] removeTarget:target] == 0 && stack != _openGroups) {
                [stack removeObjectAtIndex:(NSUInteger)i];
            }
        }
    }
}

@end

/* --- NSParagraphStyle & NSAttributedString --- */

NSString *const NSFontAttributeName = @"NSFont";
NSString *const NSForegroundColorAttributeName = @"NSColor";
NSString *const NSParagraphStyleAttributeName = @"NSParagraphStyle";
NSString *const NSBackgroundColorAttributeName = @"NSBackgroundColor";
NSString *const NSUnderlineStyleAttributeName = @"NSUnderline";
NSString *const NSStrikethroughStyleAttributeName = @"NSStrikethrough";
NSString *const NSLinkAttributeName = @"NSLink";
NSString *const NSKernAttributeName = @"NSKern";
NSString *const NSBaselineOffsetAttributeName = @"NSBaselineOffset";
NSString *const NSObliquenessAttributeName = @"NSObliqueness";
NSString *const NSShadowAttributeName = @"NSShadow";

@interface NSParagraphStyle ()
- (void)_crCopyFrom:(NSParagraphStyle *)o;
@end

@implementation NSParagraphStyle
+ (NSParagraphStyle *)defaultParagraphStyle {
    return [[NSParagraphStyle alloc] init];
}

- (void)_crCopyFrom:(NSParagraphStyle *)o {
    self.alignment = o.alignment;
    self.lineBreakMode = o.lineBreakMode;
    self.lineSpacing = o.lineSpacing;
    self.paragraphSpacing = o.paragraphSpacing;
    self.firstLineHeadIndent = o.firstLineHeadIndent;
    self.headIndent = o.headIndent;
    self.tailIndent = o.tailIndent;
    self.lineHeightMultiple = o.lineHeightMultiple;
    self.minimumLineHeight = o.minimumLineHeight;
    self.maximumLineHeight = o.maximumLineHeight;
}

/* always a new object: the properties are settable here also on the immutable class */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSParagraphStyle *c = [[NSParagraphStyle alloc] init];
    [c _crCopyFrom:self];
    return c;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    NSMutableParagraphStyle *c = [[NSMutableParagraphStyle alloc] init];
    [c _crCopyFrom:self];
    return c;
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSParagraphStyle class]]) return NO;
    NSParagraphStyle *o = object;
    return self.alignment == o.alignment && self.lineBreakMode == o.lineBreakMode && self.lineSpacing == o.lineSpacing &&
           self.paragraphSpacing == o.paragraphSpacing && self.firstLineHeadIndent == o.firstLineHeadIndent &&
           self.headIndent == o.headIndent && self.tailIndent == o.tailIndent &&
           self.lineHeightMultiple == o.lineHeightMultiple && self.minimumLineHeight == o.minimumLineHeight &&
           self.maximumLineHeight == o.maximumLineHeight;
}

- (NSUInteger)hash {
    return (NSUInteger)self.alignment * 31u + self.lineBreakMode * 7u + (NSUInteger)self.lineSpacing;
}
@end

@implementation NSMutableParagraphStyle
@end

/* The text of a mutable attributed string. Changing it from outside goes through the owner (its runs follow, the
   attributes of the text come from replaceCharactersInRange:withString:); the owner itself changes it with _internal set. */
@interface _CRAttrMutableString : NSMutableString {
@public
    __unsafe_unretained NSMutableAttributedString *_owner;
    BOOL _internal;
}
@end

@implementation _CRAttrMutableString

- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)aString {
    if (_owner && !_internal) [_owner replaceCharactersInRange:range withString:aString];
    else [super replaceCharactersInRange:range withString:aString];
}

- (void)deleteCharactersInRange:(NSRange)range {
    if (_owner && !_internal) [_owner replaceCharactersInRange:range withString:@""];
    else [super deleteCharactersInRange:range];
}

- (void)appendString:(NSString *)aString {
    if (_owner && !_internal) {
        if (aString) [_owner replaceCharactersInRange:NSMakeRange(self.length, 0) withString:aString];
    } else {
        [super appendString:aString];
    }
}

- (void)setString:(NSString *)aString {
    if (_owner && !_internal) [_owner replaceCharactersInRange:NSMakeRange(0, self.length) withString:aString ?: @""];
    else [super setString:aString];
}

@end

static inline BOOL _cr_value_equal(id a, id b) {
    return a == b || (a && b && [a isEqual:b]);
}

/* The same keys with equal values (either may be nil: nil equals nil) */
static BOOL _cr_attrs_equal(NSDictionary *a, NSDictionary *b) {
    if (a == b) return YES;
    if (!a || !b || [a count] != [b count]) return NO;
    for (id k in [a allKeys]) {
        id other = [b objectForKey:k];
        if (!other || !_cr_value_equal([a objectForKey:k], other)) return NO;
    }
    return YES;
}

/* The part of range inside limit */
static NSRange _cr_range_inside(NSRange range, NSRange limit) {
    NSUInteger from = range.location > limit.location ? range.location : limit.location;
    NSUInteger re = range.location + range.length, le = limit.location + limit.length;
    NSUInteger to = re < le ? re : le;
    return to > from ? NSMakeRange(from, to - from) : NSMakeRange(from, 0);
}

/* A range inside a text of len units: the start is limited to the end, the length to what is left */
static NSRange _cr_clamp_range(NSRange range, NSUInteger len) {
    if (range.location > len) range.location = len;
    if (range.length > len - range.location) range.length = len - range.location;
    return range;
}

/* The runs: starts[i] is where run i starts (the first is 0), it ends where the next starts or at the end of the text;
   attrs[i] is its NSDictionary (retained by hand). Neighbours never have equal attributes. */
#define CR_RUN_ATTRS(i) ((__bridge NSDictionary *)_attrs[i])

@interface NSAttributedString () {
@protected
    NSString *_string;            /* the text; of a mutable one a snapshot, nil when it is stale */
    _CRAttrMutableString *_mstr;  /* the text of a mutable one */
    NSDictionary *_attributes;    /* of a string which is empty */
    NSUInteger _len;              /* of the text, UTF-16 units */
    NSUInteger *_starts;
    void **_attrs;
    NSUInteger _count, _cap;
}
- (NSUInteger)_runIndexAt:(NSUInteger)loc;
- (NSUInteger)_runEnd:(NSUInteger)i;
- (void)_openRunsAt:(NSUInteger)at count:(NSUInteger)n;
- (void)_removeRunsAt:(NSUInteger)at count:(NSUInteger)n;
- (void)_setRunsFrom:(NSAttributedString *)src range:(NSRange)r;
- (void)_fixRunsToLength;
- (NSUInteger)_splitAt:(NSUInteger)loc;
- (NSUInteger)_boundaryIndexAt:(NSUInteger)loc;
- (void)_coalesceFrom:(NSUInteger)lo to:(NSUInteger)hi;
@end

@implementation NSAttributedString

- (instancetype)init {
    return [self initWithString:@"" attributes:nil];
}

- (instancetype)initWithString:(NSString *)str {
    return [self initWithString:str attributes:nil];
}

- (instancetype)initWithString:(NSString *)str attributes:(NSDictionary *)attrs {
    self = [super init];
    if (self) {
        _string = str ? [str copy] : @"";
        _attributes = attrs ? [attrs copy] : [NSDictionary dictionary];
        _len = _string.length;
        if (_len) {
            [self _openRunsAt:0 count:1];
            _starts[0] = 0;
            _attrs[0] = (__bridge_retained void *)_attributes;
        }
    }
    return self;
}

- (instancetype)initWithAttributedString:(NSAttributedString *)attrStr {
    self = [self initWithString:attrStr ? attrStr.string : @"" attributes:nil];
    if (self && attrStr) {
        [self _setRunsFrom:attrStr range:NSMakeRange(0, attrStr->_len)];
        _attributes = [attrStr.attributes copy];
    }
    return self;
}

- (void)dealloc {
    if (_mstr) _mstr->_owner = nil;
    [self _removeRunsAt:0 count:_count];
    free(_starts);
    free(_attrs);
}

- (NSString *)string { return _string ? _string : @""; }
- (NSDictionary *)attributes {
    if (_count) return CR_RUN_ATTRS(0);
    return _attributes ? _attributes : @{};
}
- (NSUInteger)length { return _len; }

/* --- storage --- */

/* The run which has the location: the last whose start is not behind it (there is a run, and loc < the length) */
- (NSUInteger)_runIndexAt:(NSUInteger)loc {
    NSUInteger lo = 0, hi = _count;
    while (hi - lo > 1) {
        NSUInteger mid = lo + (hi - lo) / 2;
        if (_starts[mid] <= loc) lo = mid;
        else hi = mid;
    }
    return lo;
}

- (NSUInteger)_runEnd:(NSUInteger)i {
    return i + 1 < _count ? _starts[i + 1] : _len;
}

/* Makes room for n runs at index at (the slots are empty: the caller fills starts and attrs) */
- (void)_openRunsAt:(NSUInteger)at count:(NSUInteger)n {
    if (!n) return;
    if (_count + n > _cap) {
        NSUInteger cap = _cap ? _cap * 2 : 4;
        while (cap < _count + n) cap *= 2;
        _starts = (NSUInteger *)realloc(_starts, cap * sizeof(NSUInteger));
        _attrs = (void **)realloc(_attrs, cap * sizeof(void *));
        _cap = cap;
    }
    if (at < _count) {
        memmove(&_starts[at + n], &_starts[at], (_count - at) * sizeof(NSUInteger));
        memmove(&_attrs[at + n], &_attrs[at], (_count - at) * sizeof(void *));
    }
    for (NSUInteger i = at; i < at + n; i++) {
        _starts[i] = 0;
        _attrs[i] = NULL;
    }
    _count += n;
}

- (void)_removeRunsAt:(NSUInteger)at count:(NSUInteger)n {
    if (!n || at >= _count) return;
    if (n > _count - at) n = _count - at;
    for (NSUInteger i = at; i < at + n; i++) {
        id old = (__bridge_transfer id)_attrs[i];
        (void)old;
    }
    if (at + n < _count) {
        memmove(&_starts[at], &_starts[at + n], (_count - at - n) * sizeof(NSUInteger));
        memmove(&_attrs[at], &_attrs[at + n], (_count - at - n) * sizeof(void *));
    }
    _count -= n;
}

/* The runs of the receiver are those of src over the range r, the text (of r.length units) is already the receiver's */
- (void)_setRunsFrom:(NSAttributedString *)src range:(NSRange)r {
    [self _removeRunsAt:0 count:_count];
    r = _cr_clamp_range(r, src->_len);
    if (r.length && src->_count) {
        NSUInteger first = [src _runIndexAt:r.location], end = r.location + r.length, n = 0;
        while (first + n < src->_count && src->_starts[first + n] < end) n++;
        [self _openRunsAt:0 count:n];
        for (NSUInteger k = 0; k < n; k++) {
            NSUInteger st = src->_starts[first + k];
            _starts[k] = (st > r.location ? st : r.location) - r.location;
            _attrs[k] = (__bridge_retained void *)((__bridge NSDictionary *)src->_attrs[first + k]);
        }
    }
    [self _fixRunsToLength];
}

/* The runs cover the text again after a change which left them short or too long (a cut surrogate pair, a source which
   did not match): the last run takes what is missing, runs behind the end go */
- (void)_fixRunsToLength {
    if (!_len) {
        [self _removeRunsAt:0 count:_count];
        return;
    }
    if (!_count) {
        [self _openRunsAt:0 count:1];
        _attrs[0] = (__bridge_retained void *)@{};
    }
    _starts[0] = 0;
    while (_count > 1 && _starts[_count - 1] >= _len) [self _removeRunsAt:_count - 1 count:1];
}

/* Makes a run start at loc and returns its index (the number of runs when loc is the end of the text) */
- (NSUInteger)_splitAt:(NSUInteger)loc {
    if (loc >= _len || !_count) return _count;
    NSUInteger i = [self _runIndexAt:loc];
    if (_starts[i] == loc) return i;
    [self _openRunsAt:i + 1 count:1];
    _starts[i + 1] = loc;
    _attrs[i + 1] = (__bridge_retained void *)CR_RUN_ATTRS(i);
    return i + 1;
}

/* The index of the run which starts at loc (a boundary which exists) */
- (NSUInteger)_boundaryIndexAt:(NSUInteger)loc {
    return (loc >= _len || !_count) ? _count : [self _runIndexAt:loc];
}

/* Merges the neighbours with equal attributes among the runs lo-1 ... hi+1 */
- (void)_coalesceFrom:(NSUInteger)lo to:(NSUInteger)hi {
    if (_count < 2) return;
    if (lo > 0) lo--;
    hi = hi + 1 < _count ? hi + 1 : _count - 1;
    if (lo >= hi) return;
    NSUInteger w = lo;
    for (NSUInteger r = lo + 1; r <= hi; r++) {
        if (_cr_attrs_equal(CR_RUN_ATTRS(w), CR_RUN_ATTRS(r))) continue;
        w++;
        if (w != r) {
            NSUInteger st = _starts[w];
            void *at = _attrs[w];
            _starts[w] = _starts[r];
            _attrs[w] = _attrs[r];
            _starts[r] = st;
            _attrs[r] = at;
        }
    }
    if (w < hi) [self _removeRunsAt:w + 1 count:hi - w];
}

/* --- reading --- */

/* AppKit raises for an index which is out of range; here there are no attributes and no range */
- (NSDictionary<NSString *, id> *)attributesAtIndex:(NSUInteger)location effectiveRange:(NSRangePointer)range {
    if (location >= _len || !_count) {
        if (range) *range = (location == 0 && _len == 0) ? NSMakeRange(0, 0) : NSMakeRange((NSUInteger)NSNotFound, 0);
        return @{};
    }
    NSUInteger i = [self _runIndexAt:location];
    if (range) *range = NSMakeRange(_starts[i], [self _runEnd:i] - _starts[i]);
    return CR_RUN_ATTRS(i);
}

/* Runs are merged, so a run is the longest range of one set of attributes */
- (NSDictionary<NSString *, id> *)attributesAtIndex:(NSUInteger)location longestEffectiveRange:(NSRangePointer)range inRange:(NSRange)limit {
    limit = _cr_clamp_range(limit, _len);
    if (location < limit.location || location - limit.location >= limit.length) {
        if (range) *range = NSMakeRange((NSUInteger)NSNotFound, 0);
        return @{};
    }
    NSRange run;
    NSDictionary *d = [self attributesAtIndex:location effectiveRange:&run];
    if (range) *range = _cr_range_inside(run, limit);
    return d;
}

/* The range of the run, as in AppKit (not the longest with this attribute: that is the next method) */
- (id)attribute:(NSString *)attrName atIndex:(NSUInteger)location effectiveRange:(NSRangePointer)range {
    NSDictionary *d = [self attributesAtIndex:location effectiveRange:range];
    return attrName ? [d objectForKey:attrName] : nil;
}

- (id)attribute:(NSString *)attrName atIndex:(NSUInteger)location longestEffectiveRange:(NSRangePointer)range inRange:(NSRange)limit {
    limit = _cr_clamp_range(limit, _len);
    if (!attrName || location < limit.location || location - limit.location >= limit.length) {
        if (range) *range = NSMakeRange((NSUInteger)NSNotFound, 0);
        return nil;
    }
    NSUInteger limitEnd = limit.location + limit.length;
    NSUInteger i = [self _runIndexAt:location], j = i, k = i;
    id value = [CR_RUN_ATTRS(i) objectForKey:attrName];
    while (j > 0 && _starts[j] > limit.location && _cr_value_equal([CR_RUN_ATTRS(j - 1) objectForKey:attrName], value)) j--;
    while (k + 1 < _count && _starts[k + 1] < limitEnd && _cr_value_equal([CR_RUN_ATTRS(k + 1) objectForKey:attrName], value)) k++;
    if (range) *range = _cr_range_inside(NSMakeRange(_starts[j], [self _runEnd:k] - _starts[j]), limit);
    return value;
}

- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    range = _cr_clamp_range(range, _len);
    NSAttributedString *s = [[NSAttributedString alloc] initWithString:[self.string substringWithRange:range] attributes:nil];
    [s _setRunsFrom:self range:range];
    return s;
}

/* Enumeration: the pieces of the range in order (or reversed); the first and last piece are cut to the range. The text
   must not change meanwhile. */
- (void)enumerateAttributesInRange:(NSRange)enumerationRange options:(NSAttributedStringEnumerationOptions)opts
                        usingBlock:(void (^)(NSDictionary<NSString *, id> *attrs, NSRange range, BOOL *stop))block {
    NSRange r = _cr_clamp_range(enumerationRange, _len);
    if (!block || !r.length || !_count) return;
    NSUInteger first = [self _runIndexAt:r.location], last = [self _runIndexAt:r.location + r.length - 1];
    BOOL stop = NO;
    if (opts & NSAttributedStringEnumerationReverse) {
        for (NSUInteger i = last + 1; i-- > first && !stop;) {
            block(CR_RUN_ATTRS(i), _cr_range_inside(NSMakeRange(_starts[i], [self _runEnd:i] - _starts[i]), r), &stop);
        }
    } else {
        for (NSUInteger i = first; i <= last && !stop; i++) {
            block(CR_RUN_ATTRS(i), _cr_range_inside(NSMakeRange(_starts[i], [self _runEnd:i] - _starts[i]), r), &stop);
        }
    }
}

/* The pieces are the longest ranges with an equal value, unless LongestEffectiveRangeNotRequired: then one per run */
- (void)enumerateAttribute:(NSString *)attrName inRange:(NSRange)enumerationRange options:(NSAttributedStringEnumerationOptions)opts
                usingBlock:(void (^)(id value, NSRange range, BOOL *stop))block {
    NSRange r = _cr_clamp_range(enumerationRange, _len);
    if (!block || !attrName || !r.length || !_count) return;
    NSUInteger first = [self _runIndexAt:r.location], last = [self _runIndexAt:r.location + r.length - 1];
    BOOL merge = !(opts & NSAttributedStringEnumerationLongestEffectiveRangeNotRequired), stop = NO;
    if (opts & NSAttributedStringEnumerationReverse) {
        NSUInteger i = last;
        while (!stop) {
            id value = [CR_RUN_ATTRS(i) objectForKey:attrName];
            NSUInteger j = i;
            while (merge && j > first && _cr_value_equal([CR_RUN_ATTRS(j - 1) objectForKey:attrName], value)) j--;
            block(value, _cr_range_inside(NSMakeRange(_starts[j], [self _runEnd:i] - _starts[j]), r), &stop);
            if (j == first) break;
            i = j - 1;
        }
    } else {
        NSUInteger i = first;
        while (i <= last && !stop) {
            id value = [CR_RUN_ATTRS(i) objectForKey:attrName];
            NSUInteger j = i;
            while (merge && j < last && _cr_value_equal([CR_RUN_ATTRS(j + 1) objectForKey:attrName], value)) j++;
            block(value, _cr_range_inside(NSMakeRange(_starts[i], [self _runEnd:j] - _starts[i]), r), &stop);
            i = j + 1;
        }
    }
}

- (BOOL)isEqualToAttributedString:(NSAttributedString *)other {
    if (other == self) return YES;
    if (!other || _len != other->_len || _count != other->_count) return NO;
    if (![self.string isEqualToString:other.string]) return NO;
    for (NSUInteger i = 0; i < _count; i++) {
        if (_starts[i] != other->_starts[i] || !_cr_attrs_equal(CR_RUN_ATTRS(i), (__bridge NSDictionary *)other->_attrs[i])) return NO;
    }
    return YES;
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSAttributedString class]]) return NO;
    return [self isEqualToAttributedString:object];
}

- (NSUInteger)hash {
    return [self.string hash];
}

/* An immutable one is its own copy; of a mutable one a snapshot */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return _mstr ? [[NSAttributedString alloc] initWithAttributedString:self] : self;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [[NSMutableAttributedString alloc] initWithAttributedString:self];
}

@end

@implementation NSMutableAttributedString

/* Edits and queries are the base class's; a mutable one keeps its text in _mstr and _string only as a snapshot of it */

- (instancetype)initWithString:(NSString *)str attributes:(NSDictionary *)attrs {
    self = [super initWithString:str attributes:attrs];
    if (self) {
        _CRAttrMutableString *m = [_CRAttrMutableString stringWithCapacity:_len];
        m->_internal = YES;
        [m appendString:_string];
        m->_internal = NO;
        m->_owner = self;
        _mstr = m;
    }
    return self;
}

- (NSString *)string {
    if (!_string) _string = [_mstr copy];
    return _string;
}

- (NSMutableString *)mutableString {
    return _mstr;
}

- (void)beginEditing {}
- (void)endEditing {}

/* r inside the text. The new text is `text`; its runs are those of src over sr, or one run with the attributes `single`
   (none when the text is empty). */
- (void)_replaceRange:(NSRange)r text:(NSString *)text single:(NSDictionary *)single source:(NSAttributedString *)src sourceRange:(NSRange)sr {
    NSUInteger nl = text.length, end = r.location + r.length;
    [self _splitAt:end];
    NSUInteger s = [self _splitAt:r.location];
    NSUInteger e = [self _boundaryIndexAt:end];
    [self _removeRunsAt:s count:e - s];
    NSUInteger delta = nl - r.length; /* (wraps for a text which gets shorter; the sum is right) */
    for (NSUInteger i = s; i < _count; i++) _starts[i] += delta;
    NSUInteger n = 0, first = 0;
    if (src) {
        sr = _cr_clamp_range(sr, src->_len);
        if (sr.length && src->_count) {
            first = [src _runIndexAt:sr.location];
            while (first + n < src->_count && src->_starts[first + n] < sr.location + sr.length) n++;
        }
    } else if (nl) {
        n = 1;
    }
    [self _openRunsAt:s count:n];
    for (NSUInteger k = 0; k < n; k++) {
        if (src) {
            NSUInteger st = src->_starts[first + k];
            _starts[s + k] = r.location + (st > sr.location ? st : sr.location) - sr.location;
            _attrs[s + k] = (__bridge_retained void *)((__bridge NSDictionary *)src->_attrs[first + k]);
        } else {
            _starts[s + k] = r.location;
            _attrs[s + k] = (__bridge_retained void *)single;
        }
    }
    _len = _len - r.length + nl;
    _mstr->_internal = YES;
    if (!r.length && r.location == _len - nl) [_mstr appendString:text]; /* (at the end of the old text: no copy of it) */
    else [_mstr replaceCharactersInRange:r withString:text];
    _mstr->_internal = NO;
    _string = nil;
    if (_mstr.length != _len) { /* a surrogate pair was cut by the range: its half became one unit */
        _len = _mstr.length;
        [self _fixRunsToLength];
    }
    [self _coalesceFrom:s to:s + (n ? n - 1 : 0)];
}

/* As in AppKit: the new text gets the attributes of the first replaced character; for an insertion those of the
   character before (of the first one at 0); in an empty string none */
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)str {
    if (range.location > _len) return;
    range = _cr_clamp_range(range, _len);
    if (!str) str = @"";
    if (!range.length && !str.length) return;
    NSDictionary *a = @{};
    if (_len) {
        NSUInteger at = range.length ? range.location : (range.location ? range.location - 1 : 0);
        a = CR_RUN_ATTRS([self _runIndexAt:at]);
    }
    [self _replaceRange:range text:str single:a source:nil sourceRange:NSMakeRange(0, 0)];
}

- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)attrString {
    if (range.location > _len) return;
    range = _cr_clamp_range(range, _len);
    if (!attrString) {
        [self replaceCharactersInRange:range withString:@""];
        return;
    }
    if (attrString == self) attrString = [attrString copy]; /* (a snapshot) */
    if (!range.length && !attrString->_len) return;
    [self _replaceRange:range text:attrString.string single:nil source:attrString sourceRange:NSMakeRange(0, attrString->_len)];
}

- (void)insertAttributedString:(NSAttributedString *)attrString atIndex:(NSUInteger)loc {
    [self replaceCharactersInRange:NSMakeRange(loc, 0) withAttributedString:attrString];
}

- (void)deleteCharactersInRange:(NSRange)range {
    [self replaceCharactersInRange:range withString:@""];
}

- (void)appendAttributedString:(NSAttributedString *)attrString {
    if (!attrString) return;
    [self replaceCharactersInRange:NSMakeRange(_len, 0) withAttributedString:attrString];
}

- (void)setAttributedString:(NSAttributedString *)attrString {
    if (attrString == self) return;
    NSDictionary *attributes = attrString ? [attrString.attributes copy] : @{};
    [self replaceCharactersInRange:NSMakeRange(0, _len) withAttributedString:attrString];
    _attributes = attributes;
}

/* The runs of r (clamped) get what transform makes of their attributes (called once for a run of the same dictionary
   as the one before) */
- (void)_modifyRange:(NSRange)r with:(NSDictionary * (^)(NSDictionary *))transform {
    r = _cr_clamp_range(r, _len);
    if (!r.length) return;
    NSUInteger end = r.location + r.length;
    [self _splitAt:end];
    NSUInteger s = [self _splitAt:r.location];
    NSUInteger e = [self _boundaryIndexAt:end];
    NSDictionary *lastIn = nil, *lastOut = nil;
    for (NSUInteger i = s; i < e; i++) {
        NSDictionary *d = CR_RUN_ATTRS(i), *nd;
        if (d == lastIn) {
            nd = lastOut;
        } else {
            nd = transform(d);
            lastIn = d;
            lastOut = nd;
        }
        if (nd != d) {
            id old = (__bridge_transfer id)_attrs[i];
            (void)old;
            _attrs[i] = (__bridge_retained void *)nd;
        }
    }
    if (e > s) [self _coalesceFrom:s to:e - 1];
}

- (void)setAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range {
    NSDictionary *fresh = attrs ? [attrs copy] : @{};
    [self _modifyRange:range with:^NSDictionary *(NSDictionary *d) { (void)d; return fresh; }];
}

- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range {
    if (!name || !value) return;
    [self addAttributes:@{ name: value } range:range];
}

- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range {
    if (!attrs || ![attrs count]) return;
    [self _modifyRange:range with:^NSDictionary *(NSDictionary *d) {
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        for (id k in [d allKeys]) [m setObject:[d objectForKey:k] forKey:k];
        for (id k in [attrs allKeys]) [m setObject:[attrs objectForKey:k] forKey:k];
        return [m copy];
    }];
}

- (void)removeAttribute:(NSString *)name range:(NSRange)range {
    if (!name) return;
    [self _modifyRange:range with:^NSDictionary *(NSDictionary *d) {
        if (![d objectForKey:name]) return d;
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        for (id k in [d allKeys]) {
            if (![k isEqual:name]) [m setObject:[d objectForKey:k] forKey:k];
        }
        return [m copy];
    }];
}

@end
