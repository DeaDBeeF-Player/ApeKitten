/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSBezierPath.h>
#import <AppKit/NSGraphicsContext.h>
#import <math.h>
#include <stdarg.h>
#include <stdlib.h>

/* -init is not overridden: a gradient without colours is of no use (NS_DESIGNATED_INITIALIZER as in Apple's headers) */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

static BOOL is_empty(NSRect rect) {
    return !(rect.size.width > 0 && rect.size.height > 0);
}

@implementation NSGradient {
    NSArray<NSColor *> *_colors;    /* at least two, ordered by location */
    NSArray<NSNumber *> *_locations;
}

- (instancetype)initWithColors:(NSArray<NSColor *> *)colorArray
                   atLocations:(const CGFloat *)locations
                    colorSpace:(NSColorSpace *)colorSpace {
    self = [super init];
    if (self) {
        NSMutableArray<NSColor *> *colors = [NSMutableArray array];
        NSMutableArray<NSNumber *> *positions = [NSMutableArray array];
        NSUInteger count = colorArray.count;
        for (NSUInteger i = 0; i < count; i++) {
            double location = locations ? locations[i] : (count > 1 ? (double)i / (double)(count - 1) : 0.0);
            NSUInteger at = positions.count;
            while (at > 0 && positions[at - 1].doubleValue > location) at--;
            [colors insertObject:colorArray[i] atIndex:at];
            [positions insertObject:@(location) atIndex:at];
        }
        /* as on macOS: two stops of the only colour, or of black when there is none */
        if (count < 2) {
            NSColor *only = count ? colorArray[0] : [NSColor blackColor];
            [colors removeAllObjects];
            [positions removeAllObjects];
            [colors addObject:only];
            [colors addObject:only];
            [positions addObject:@0.0];
            [positions addObject:@1.0];
        }
        _colors = colors;
        _locations = positions;
        _colorSpace = colorSpace ? colorSpace : [NSColorSpace sRGBColorSpace];
    }
    return self;
}

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

- (instancetype)initWithColors:(NSArray<NSColor *> *)colorArray {
    return [self initWithColors:colorArray atLocations:NULL colorSpace:[NSColorSpace sRGBColorSpace]];
}

- (instancetype)initWithStartingColor:(NSColor *)startingColor endingColor:(NSColor *)endingColor {
    return [self initWithColors:@[ startingColor ? startingColor : [NSColor blackColor],
                                   endingColor ? endingColor : [NSColor whiteColor] ]];
}

- (instancetype)initWithColorsAndLocations:(NSColor *)firstColor, ... {
    NSMutableArray<NSColor *> *colors = [NSMutableArray array];
    NSMutableArray<NSNumber *> *positions = [NSMutableArray array];
    va_list args;
    va_start(args, firstColor);
    for (NSColor *color = firstColor; color; color = va_arg(args, id)) {
        [colors addObject:color];
        [positions addObject:@(va_arg(args, double))];
    }
    va_end(args);
    CGFloat *locations = calloc(colors.count + 1, sizeof(*locations));
    if (!locations) return nil;
    for (NSUInteger i = 0; i < positions.count; i++) locations[i] = positions[i].doubleValue;
    self = [self initWithColors:colors atLocations:locations colorSpace:[NSColorSpace sRGBColorSpace]];
    free(locations);
    return self;
}

- (NSInteger)numberOfColorStops {
    return (NSInteger)_colors.count;
}

- (void)getColor:(NSColor **)color location:(CGFloat *)location atIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_colors.count) return;
    if (color) *color = _colors[(NSUInteger)index];
    if (location) *location = _locations[(NSUInteger)index].doubleValue;
}

- (NSColor *)interpolatedColorAtLocation:(CGFloat)location {
    NSUInteger next = 0, count = _colors.count;
    while (next < count && _locations[next].doubleValue <= location) next++;
    if (next == 0) return _colors[0];
    if (next == count) return _colors[count - 1];
    double from = _locations[next - 1].doubleValue, to = _locations[next].doubleValue;
    return [_colors[next - 1] blendedColorWithFraction:(location - from) / (to - from) ofColor:_colors[next]];
}

/* What is drawn is the part of the gradient from 0 to 1, with the colours which stops outside of it give its ends; those
   go on where the drawing goes beyond the ends. To be released; NULL without memory. */
- (CGGradientRef)_createCGGradient {
    NSUInteger count = _colors.count, used = 0;
    CGFloat *stops = calloc(count + 2, 5 * sizeof(*stops)); /* four components each, then the locations */
    if (!stops) return NULL;
    CGFloat *locations = stops + (count + 2) * 4;
    for (NSUInteger i = 0; i < count; i++) {
        double location = _locations[i].doubleValue;
        if (!(location >= 0 && location <= 1)) continue;
        if (used == 0 && location > 0) {
            [[self interpolatedColorAtLocation:0] getComponents:stops];
            used++;
        }
        [_colors[i] getComponents:stops + used * 4];
        locations[used++] = location;
    }
    if (used == 0) [[self interpolatedColorAtLocation:0] getComponents:stops + 4 * used++];
    if (locations[used - 1] < 1) {
        [[self interpolatedColorAtLocation:1] getComponents:stops + used * 4];
        locations[used++] = 1;
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, stops, locations, used);
    CGColorSpaceRelease(space);
    free(stops);
    return gradient;
}

- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    double rad = angle * 3.14159265358979323846 / 180.0;
    double cx = rect.origin.x + rect.size.width * 0.5;
    double cy = rect.origin.y + rect.size.height * 0.5;
    /* as on macOS: the line goes through the centre, and is long enough for the two end colours to be reached at
       opposite corners of the rectangle only */
    double half = (fabs(cos(rad)) * rect.size.width + fabs(sin(rad)) * rect.size.height) * 0.5;
    double dx = cos(rad) * half;
    double dy = sin(rad) * half;

    CGGradientRef gradient = [self _createCGGradient];
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(rect));
    CGContextDrawLinearGradient(cg, gradient, CGPointMake(cx - dx, cy - dy), CGPointMake(cx + dx, cy + dy),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(cg);
    CGGradientRelease(gradient);
}

- (void)drawInBezierPath:(NSBezierPath *)path angle:(CGFloat)angle {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg || is_empty(path.bounds)) return;
    /* the ends are where the path itself begins and ends in the direction of the angle, not its bounds */
    NSAffineTransform *turn = [NSAffineTransform transform];
    [turn rotateByDegrees:-angle];
    NSRect extent = [path _pathTransformedBy:turn].bounds;
    double rad = angle * 3.14159265358979323846 / 180.0, from = NSMinX(extent), to = NSMaxX(extent);
    CGContextSaveGState(cg);
    [path setClip];
    [self drawFromPoint:NSMakePoint(cos(rad) * from, sin(rad) * from)
                toPoint:NSMakePoint(cos(rad) * to, sin(rad) * to)
                options:NSGradientDrawsBeforeStartingLocation | NSGradientDrawsAfterEndingLocation];
    CGContextRestoreGState(cg);
}

- (void)drawFromPoint:(NSPoint)startingPoint toPoint:(NSPoint)endingPoint options:(NSGradientDrawingOptions)options {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    CGGradientRef gradient = [self _createCGGradient];
    CGContextDrawLinearGradient(cg, gradient, NSPointToCGPoint(startingPoint), NSPointToCGPoint(endingPoint),
                                (CGGradientDrawingOptions)(options & 3));
    CGGradientRelease(gradient);
}

- (void)drawFromCenter:(NSPoint)startCenter
                radius:(CGFloat)startRadius
              toCenter:(NSPoint)endCenter
                radius:(CGFloat)endRadius
               options:(NSGradientDrawingOptions)options {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    double radius = fabs(startRadius);
    if (NSEqualPoints(startCenter, endCenter) && radius == fabs(endRadius)) {
        /* CoreGraphics draws nothing for a single circle, AppKit the start inside of it and the end around it */
        CGContextSaveGState(cg);
        for (int end = 0; end < 2; end++) {
            if (!(options & (end ? NSGradientDrawsAfterEndingLocation : NSGradientDrawsBeforeStartingLocation))) continue;
            CGFloat rgba[4];
            [[self interpolatedColorAtLocation:end] getComponents:rgba];
            CGContextSetRGBFillColor(cg, rgba[0], rgba[1], rgba[2], rgba[3]);
            CGContextBeginPath(cg);
            if (end) {
                CGContextAddRect(cg, CGContextGetClipBoundingBox(cg));
                CGContextMoveToPoint(cg, startCenter.x + radius, startCenter.y);
            }
            CGContextAddArc(cg, startCenter.x, startCenter.y, radius, 0, 2 * 3.14159265358979323846, 0);
            CGContextEOFillPath(cg);
        }
        CGContextRestoreGState(cg);
        return;
    }
    CGGradientRef gradient = [self _createCGGradient];
    CGContextDrawRadialGradient(cg, gradient, NSPointToCGPoint(startCenter), radius, NSPointToCGPoint(endCenter),
                                fabs(endRadius), (CGGradientDrawingOptions)(options & 3));
    CGGradientRelease(gradient);
}

- (void)drawInRect:(NSRect)rect relativeCenterPosition:(NSPoint)position {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg || is_empty(rect)) return;
    double halfWidth = rect.size.width * 0.5, halfHeight = rect.size.height * 0.5;
    NSPoint centre = NSMakePoint(NSMidX(rect) + position.x * halfWidth, NSMidY(rect) + position.y * halfHeight);
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(rect));
    [self drawFromCenter:centre
                  radius:0
                toCenter:centre
                  radius:hypot((1 + fabs(position.x)) * halfWidth, (1 + fabs(position.y)) * halfHeight)
                 options:NSGradientDrawsAfterEndingLocation];
    CGContextRestoreGState(cg);
}

- (void)drawInBezierPath:(NSBezierPath *)path relativeCenterPosition:(NSPoint)position {
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg || is_empty(path.bounds)) return;
    CGContextSaveGState(cg);
    [path setClip];
    [self drawInRect:path.bounds relativeCenterPosition:position];
    CGContextRestoreGState(cg);
}

@end
