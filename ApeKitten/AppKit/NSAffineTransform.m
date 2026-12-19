/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSGraphicsContext.h>

@implementation NSAffineTransform {
    CGFloat _tx, _ty, _sx, _sy;
}

+ (NSAffineTransform *)transform {
    return [[self alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sx = 1.0;
        _sy = 1.0;
    }
    return self;
}

- (void)translateXBy:(CGFloat)deltaX yBy:(CGFloat)deltaY { _tx += deltaX; _ty += deltaY; }
- (void)scaleBy:(CGFloat)scale { _sx *= scale; _sy *= scale; }
- (void)scaleXBy:(CGFloat)scaleX yBy:(CGFloat)scaleY { _sx *= scaleX; _sy *= scaleY; }

- (void)concat {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    CGContextTranslateCTM(cg, _tx, _ty);
    CGContextScaleCTM(cg, _sx, _sy);
}

@end
