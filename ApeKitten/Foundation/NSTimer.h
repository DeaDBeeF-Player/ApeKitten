/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSTIMER_H
#define APEKITTEN_FOUNDATION_NSTIMER_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@class NSDate;

/* A timer retains its target (and the user info, and the block) until it is invalid: until -invalidate, or until it has
   fired if it does not repeat */
NS_SWIFT_NAME(Timer)
@interface NSTimer : NSObject

@property (readonly, getter=isValid) BOOL valid;
@property (nullable, readonly, strong) id userInfo;

+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)aTarget
                                   selector:(SEL)aSelector
                                   userInfo:(nullable id)userInfo
                                    repeats:(BOOL)yesOrNo NS_SWIFT_NAME(scheduledTimer(timeInterval:target:selector:userInfo:repeats:));
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)interval
                                    repeats:(BOOL)repeats
                                      block:(void (^)(NSTimer *timer))block;
/* These do not fire before they are added to the run loop (-[NSRunLoop addTimer:forMode:]); the interval counts from
   here, so one which is added too late for its first time fires at once. One which is added only for AppKit's
   NSModalPanelRunLoopMode fires only in a modal session, one only for NSEventTrackingRunLoopMode only while the mouse
   is tracked, and one only for a mode of the program's own never. One of the default mode (the scheduled ones above)
   waits in a modal session, and while a loop of the program (-[NSWindow nextEventMatchingMask:]), a menu or a press on a
   table (or on a control whose class overrides mouseDown:) tracks the mouse; NSRunLoopCommonModes is for a timer which
   has to go on then. */
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)ti
                            target:(id)aTarget
                          selector:(SEL)aSelector
                          userInfo:(nullable id)userInfo
                           repeats:(BOOL)yesOrNo NS_SWIFT_NAME(init(timeInterval:target:selector:userInfo:repeats:));
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)interval
                           repeats:(BOOL)repeats
                             block:(void (^)(NSTimer *timer))block;
/* These too wait for the run loop */
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)ti
                          target:(id)t
                        selector:(SEL)s
                        userInfo:(nullable id)ui
                         repeats:(BOOL)rep NS_SWIFT_NAME(init(fireAt:interval:target:selector:userInfo:repeats:)) NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)interval
                         repeats:(BOOL)repeats
                           block:(void (^)(NSTimer *timer))block NS_SWIFT_NAME(init(fire:interval:repeats:block:));

/* When the timer is due next; settable, also while it is scheduled */
@property (copy) NSDate *fireDate;
/* 0 for a timer which does not repeat */
@property (readonly) NSTimeInterval timeInterval;

- (void)fire;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSTIMER_H */
