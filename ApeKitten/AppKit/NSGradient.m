/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSGraphicsContext.h>
#import <math.h>

@implementation NSGradient {
    NSColor *_start;
    NSColor *_end;
}

- (instancetype)initWithStartingColor:(NSColor *)startingColor endingColor:(NSColor *)endingColor {
    self = [super init];
    if (self) {
        _start = startingColor ? startingColor : [NSColor blackColor];
        _end = endingColor ? endingColor : [NSColor whiteColor];
    }
    return self;
}

- (instancetype)initWithColors:(NSArray<NSColor *> *)colorArray {
    NSColor *s = colorArray.count > 0 ? colorArray[0] : [NSColor blackColor];
    NSColor *e = colorArray.count > 1 ? colorArray[colorArray.count - 1] : s;
    return [self initWithStartingColor:s endingColor:e];
}

- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    double rad = angle * 3.14159265358979323846 / 180.0;
    double cx = rect.origin.x + rect.size.width * 0.5;
    double cy = rect.origin.y + rect.size.height * 0.5;
    double dx = cos(rad) * rect.size.width * 0.5;
    double dy = sin(rad) * rect.size.height * 0.5;

    CGFloat components[8] = {
        _start.redComponent, _start.greenComponent, _start.blueComponent, _start.alphaComponent,
        _end.redComponent, _end.greenComponent, _end.blueComponent, _end.alphaComponent
    };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGColorSpaceRelease(space);
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(rect));
    CGContextDrawLinearGradient(cg, gradient, CGPointMake(cx - dx, cy - dy), CGPointMake(cx + dx, cy + dy),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(cg);
    CGGradientRelease(gradient);
}

@end
