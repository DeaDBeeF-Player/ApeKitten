/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSTIMER_H
#define APEKITTEN_FOUNDATION_NSTIMER_H

#import <Foundation/NSObject.h>

typedef double NSTimeInterval;

@interface NSTimer : NSObject

@property (readonly, getter=isValid) BOOL valid;
@property (readonly, strong) id userInfo;

+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)aTarget
                                   selector:(SEL)aSelector
                                   userInfo:(id)userInfo
                                    repeats:(BOOL)yesOrNo;
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)interval
                                    repeats:(BOOL)repeats
                                      block:(void (^)(NSTimer *timer))block;
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)interval
                           repeats:(BOOL)repeats
                             block:(void (^)(NSTimer *timer))block;

- (void)invalidate;

@end

#endif /* APEKITTEN_FOUNDATION_NSTIMER_H */
