/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSBezierPath.h>
#import <AppKit/NSGraphicsContext.h>
#import "_CRDrawing.h"
#import <math.h>

static const NSAffineTransformStruct g_identity = { 1.0, 0.0, 0.0, 1.0, 0.0, 0.0 };

/* The transform which applies `first`, then `then` */
static NSAffineTransformStruct combine(NSAffineTransformStruct first, NSAffineTransformStruct then) {
    NSAffineTransformStruct r;
    r.m11 = first.m11 * then.m11 + first.m12 * then.m21;
    r.m12 = first.m11 * then.m12 + first.m12 * then.m22;
    r.m21 = first.m21 * then.m11 + first.m22 * then.m21;
    r.m22 = first.m21 * then.m12 + first.m22 * then.m22;
    r.tX = first.tX * then.m11 + first.tY * then.m21 + then.tX;
    r.tY = first.tX * then.m12 + first.tY * then.m22 + then.tY;
    return r;
}

@implementation NSAffineTransform {
    NSAffineTransformStruct _m;
}

+ (NSAffineTransform *)transform {
    return [[self alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _m = g_identity;
    }
    return self;
}

- (instancetype)initWithTransform:(NSAffineTransform *)transform {
    self = [super init];
    if (self) {
        _m = transform ? transform->_m : g_identity;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [[NSAffineTransform alloc] initWithTransform:self];
}

- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSAffineTransform class]]) {
        return NO;
    }
    NSAffineTransformStruct o = ((NSAffineTransform *)object)->_m;
    return _m.m11 == o.m11 && _m.m12 == o.m12 && _m.m21 == o.m21 && _m.m22 == o.m22 && _m.tX == o.tX &&
        _m.tY == o.tY;
}

- (NSUInteger)hash {
    /* equal transforms have equal translations; + 0.0 turns -0 into 0 */
    double t[2] = { _m.tX + 0.0, _m.tY + 0.0 };
    NSUInteger h = 0;
    const unsigned char *bytes = (const unsigned char *)t;
    for (size_t i = 0; i < sizeof(t); i++) {
        h = h * 31 + bytes[i];
    }
    return h;
}

- (NSAffineTransformStruct)transformStruct {
    return _m;
}

- (void)setTransformStruct:(NSAffineTransformStruct)transformStruct {
    _m = transformStruct;
}

- (void)translateXBy:(CGFloat)deltaX yBy:(CGFloat)deltaY {
    NSAffineTransformStruct t = { 1.0, 0.0, 0.0, 1.0, deltaX, deltaY };
    _m = combine(t, _m);
}

- (void)rotateByDegrees:(CGFloat)angle {
    [self rotateByRadians:angle * M_PI / 180.0];
}

- (void)rotateByRadians:(CGFloat)angle {
    double s = sin(angle), c = cos(angle);
    NSAffineTransformStruct r = { c, s, -s, c, 0.0, 0.0 };
    _m = combine(r, _m);
}

- (void)scaleBy:(CGFloat)scale {
    [self scaleXBy:scale yBy:scale];
}

- (void)scaleXBy:(CGFloat)scaleX yBy:(CGFloat)scaleY {
    NSAffineTransformStruct s = { scaleX, 0.0, 0.0, scaleY, 0.0, 0.0 };
    _m = combine(s, _m);
}

- (void)invert {
    double det = _m.m11 * _m.m22 - _m.m12 * _m.m21;
    if (det == 0.0 || !isfinite(det)) {
        NSLog(@"NSAffineTransform: the transform has no inverse");
        return;
    }
    NSAffineTransformStruct r;
    r.m11 = _m.m22 / det;
    r.m12 = -_m.m12 / det;
    r.m21 = -_m.m21 / det;
    r.m22 = _m.m11 / det;
    r.tX = (_m.m21 * _m.tY - _m.m22 * _m.tX) / det;
    r.tY = (_m.m12 * _m.tX - _m.m11 * _m.tY) / det;
    _m = r;
}

- (void)appendTransform:(NSAffineTransform *)transform {
    _m = combine(_m, transform->_m);
}

- (void)prependTransform:(NSAffineTransform *)transform {
    _m = combine(transform->_m, _m);
}

- (NSPoint)transformPoint:(NSPoint)point {
    return NSMakePoint(_m.m11 * point.x + _m.m21 * point.y + _m.tX, _m.m12 * point.x + _m.m22 * point.y + _m.tY);
}

- (NSSize)transformSize:(NSSize)size {
    return NSMakeSize(_m.m11 * size.width + _m.m21 * size.height, _m.m12 * size.width + _m.m22 * size.height);
}

- (NSBezierPath *)transformBezierPath:(NSBezierPath *)path {
    return [path _pathTransformedBy:self];
}

- (void)concat {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    CGAffineTransform t = { _m.m11, _m.m12, _m.m21, _m.m22, _m.tX, _m.tY };
    CGContextConcatCTM(cg, t);
}

- (void)set {
    _CRGraphicsContextResetCTM();
    [self concat];
}

@end
