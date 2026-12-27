/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Timing curves and the descriptions of animations. What runs them is AppKit/NSAnimationContext.m. */

#import <QuartzCore/CAAnimation.h>
#import "_CRTimingFunction.h"
#include <math.h>

CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear = @"linear";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseIn = @"easeIn";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseOut = @"easeOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseInEaseOut = @"easeInEaseOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionDefault = @"default";

@implementation CAMediaTimingFunction {
    float _points[4]; /* x and y of the two inner control points */
}

+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name {
    if ([name isEqualToString:kCAMediaTimingFunctionLinear]) return [self functionWithControlPoints:0 :0 :1 :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseIn]) return [self functionWithControlPoints:0.42f :0 :1 :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseOut]) return [self functionWithControlPoints:0 :0 :0.58f :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseInEaseOut]) return [self functionWithControlPoints:0.42f :0 :0.58f :1];
    return [self functionWithControlPoints:0.25f :0.1f :0.25f :1];
}

+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y {
    return [[self alloc] initWithControlPoints:c1x :c1y :c2x :c2y];
}

- (instancetype)init {
    return [self initWithControlPoints:0 :0 :1 :1];
}

- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y {
    self = [super init];
    if (!self) return nil;
    _points[0] = fminf(fmaxf(c1x, 0), 1);
    _points[1] = c1y;
    _points[2] = fminf(fmaxf(c2x, 0), 1);
    _points[3] = c2y;
    return self;
}

- (void)getControlPointAtIndex:(size_t)index values:(float[2])values {
    if (index == 1 || index == 2) {
        values[0] = _points[2 * index - 2];
        values[1] = _points[2 * index - 1];
    } else {
        values[0] = values[1] = index == 0 ? 0 : 1;
    }
}

static double _cr_bezier(double p1, double p2, double s) {
    double r = 1.0 - s;
    return 3.0 * r * r * s * p1 + 3.0 * r * s * s * p2 + s * s * s;
}

/* With both x within 0 to 1 the time only grows along the curve, so the place on it is found by halving */
- (double)_valueAtTime:(double)time {
    if (!(time > 0.0)) return 0.0;
    if (time >= 1.0) return 1.0;
    double low = 0.0, high = 1.0;
    for (int i = 0; i < 40; i++) {
        double middle = (low + high) / 2;
        if (_cr_bezier(_points[0], _points[2], middle) < time) low = middle;
        else high = middle;
    }
    return _cr_bezier(_points[1], _points[3], (low + high) / 2);
}

@end

@implementation CAAnimation

+ (instancetype)animation {
    return [[self alloc] init];
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    CAAnimation *copy = [[[self class] alloc] init];
    copy.duration = self.duration;
    copy.timingFunction = self.timingFunction;
    return copy;
}

@end

@implementation CAPropertyAnimation

+ (instancetype)animationWithKeyPath:(NSString *)path {
    CAPropertyAnimation *animation = [self animation];
    animation.keyPath = path;
    return animation;
}

- (id)copyWithZone:(NSZone *)zone {
    CAPropertyAnimation *copy = [super copyWithZone:zone];
    copy.keyPath = self.keyPath;
    return copy;
}

@end

@implementation CABasicAnimation

- (id)copyWithZone:(NSZone *)zone {
    CABasicAnimation *copy = [super copyWithZone:zone];
    copy.fromValue = self.fromValue;
    copy.toValue = self.toValue;
    return copy;
}

@end
