/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSGRAPHICSCONTEXT_H
#define APEKITTEN_APPKIT_NSGRAPHICSCONTEXT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

typedef NS_ENUM(NSUInteger, NSImageInterpolation) {
    NSImageInterpolationDefault = 0,
    NSImageInterpolationNone = 1,
    NSImageInterpolationLow = 2,
    NSImageInterpolationMedium = 4,
    NSImageInterpolationHigh = 3
};

@interface NSGraphicsContext : NSObject

@property (readonly) CGContextRef CGContext;
@property (nonatomic, assign) NSImageInterpolation imageInterpolation;

+ (NSGraphicsContext *)currentContext;
+ (void)saveGraphicsState;
+ (void)restoreGraphicsState;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;

@end

extern void NSRectFill(NSRect rect);

@interface NSString (NSStringDrawing)
- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attrs;
- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs;
- (NSSize)sizeWithAttributes:(NSDictionary *)attrs;
@end

@interface NSAttributedString (NSAttributedStringDrawing)
- (void)drawAtPoint:(NSPoint)point;
- (void)drawInRect:(NSRect)rect;
- (NSSize)size;
@end

#endif /* APEKITTEN_APPKIT_NSGRAPHICSCONTEXT_H */
