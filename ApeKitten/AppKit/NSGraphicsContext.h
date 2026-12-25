/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSGRAPHICSCONTEXT_H
#define APEKITTEN_APPKIT_NSGRAPHICSCONTEXT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NSImageInterpolation) {
    NSImageInterpolationDefault = 0,
    NSImageInterpolationNone = 1,
    NSImageInterpolationLow = 2,
    NSImageInterpolationMedium = 4,
    NSImageInterpolationHigh = 3
};

@interface NSGraphicsContext : NSObject

@property (readonly) CGContextRef CGContext NS_RETURNS_INNER_POINTER;
@property (nonatomic, assign) NSImageInterpolation imageInterpolation;

@property (class, nullable, readonly, strong) NSGraphicsContext *currentContext;
+ (void)saveGraphicsState;
+ (void)restoreGraphicsState;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;

@end

extern void NSRectFill(NSRect rect);

typedef NS_OPTIONS(NSInteger, NSStringDrawingOptions) {
    NSStringDrawingUsesLineFragmentOrigin = (1 << 0),
    NSStringDrawingUsesFontLeading = (1 << 1),
    NSStringDrawingUsesDeviceMetrics = (1 << 3),
    NSStringDrawingTruncatesLastVisibleLine = (1 << 5)
};

/* Text with one font and colour is drawn by the backend as a whole (and wrapped or truncated by it: a rectangle
   shows one line, truncated at the end). Text of several runs (and any text with an underline, a strikethrough, a
   background colour, a kern or a baseline offset) is laid out by _CRTextLayout and drawn run by run: the line break
   mode of its paragraph style counts (truncating tail without one).
   As in AppKit, the text leaves its colour (that of its last run, black without a colour attribute) as the fill and the
   stroke colour of the context; the rest of the graphics state stays as it was. */
@interface NSString (NSStringDrawing)
- (void)drawAtPoint:(NSPoint)point withAttributes:(nullable NSDictionary *)attrs;
- (void)drawInRect:(NSRect)rect withAttributes:(nullable NSDictionary *)attrs;
- (NSSize)sizeWithAttributes:(nullable NSDictionary *)attrs NS_SWIFT_NAME(size(withAttributes:));
/* The rectangle (origin 0, 0) which the text takes. With NSStringDrawingUsesLineFragmentOrigin the text is wrapped to
   the width of `size` (word wrapping unless the paragraph style says another mode) and its height counts; without
   it the text is one line. A width <= 0 does not limit the lines. */
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options attributes:(nullable NSDictionary *)attrs;
@end

@interface NSAttributedString (NSAttributedStringDrawing)
- (void)drawAtPoint:(NSPoint)point;
- (void)drawInRect:(NSRect)rect;
- (NSSize)size;
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSGRAPHICSCONTEXT_H */
