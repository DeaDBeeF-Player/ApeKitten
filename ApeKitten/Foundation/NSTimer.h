/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSTIMER_H
#define APEKITTEN_FOUNDATION_NSTIMER_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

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
   here, so one which is added too late for its first time fires at once */
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)ti
                            target:(id)aTarget
                          selector:(SEL)aSelector
                          userInfo:(nullable id)userInfo
                           repeats:(BOOL)yesOrNo NS_SWIFT_NAME(init(timeInterval:target:selector:userInfo:repeats:));
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)interval
                           repeats:(BOOL)repeats
                             block:(void (^)(NSTimer *timer))block;

- (void)fire;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSTIMER_H */
