/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSBEZIERPATH_H
#define APEKITTEN_APPKIT_NSBEZIERPATH_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class NSAffineTransform;

@interface NSBezierPath : NSObject

@property (nonatomic, assign) CGFloat lineWidth;
@property (class, nonatomic, assign) CGFloat defaultLineWidth;

+ (NSBezierPath *)bezierPath;
+ (NSBezierPath *)bezierPathWithRect:(NSRect)rect;
+ (NSBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius;
+ (NSBezierPath *)bezierPathWithOvalInRect:(NSRect)rect;
+ (void)fillRect:(NSRect)rect;
+ (void)strokeRect:(NSRect)rect;
+ (void)strokeLineFromPoint:(NSPoint)point1 toPoint:(NSPoint)point2;

- (void)moveToPoint:(NSPoint)point;
- (void)lineToPoint:(NSPoint)point;
- (void)curveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)controlPoint1 controlPoint2:(NSPoint)controlPoint2;
- (void)appendBezierPathWithRect:(NSRect)rect NS_SWIFT_NAME(appendRect(_:));
/* The smallest rectangle around the path, without the control points of its curves; NSZeroRect for an empty one */
@property (nonatomic, readonly) NSRect bounds;
- (void)setClip;
- (void)stroke;
- (void)fill;
- (void)transformUsingAffineTransform:(NSAffineTransform *)transform NS_SWIFT_NAME(transform(using:));

@end

/* ApeKitten internal: what -[NSAffineTransform transformBezierPath:] returns */
@interface NSBezierPath (_CRTransform)
- (NSBezierPath *)_pathTransformedBy:(NSAffineTransform *)transform;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSBEZIERPATH_H */
