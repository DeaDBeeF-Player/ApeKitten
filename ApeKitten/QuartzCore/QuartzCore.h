/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_QUARTZCORE_QUARTZCORE_H
#define APEKITTEN_QUARTZCORE_QUARTZCORE_H

#import <Foundation/Foundation.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CATextLayer.h>
#import <QuartzCore/CATransaction.h>
#import <QuartzCore/CAMediaTimingFunction.h>
#import <QuartzCore/CAAnimation.h>

#ifndef CA_EXTERN
#define CA_EXTERN extern __attribute__((visibility("default")))
#endif

/* Seconds of a clock which only goes forwards */
CA_EXTERN CFTimeInterval CACurrentMediaTime(void);

#endif /* APEKITTEN_QUARTZCORE_QUARTZCORE_H */
