/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_COREGRAPHICS_COREGRAPHICS_H
#define APEKITTEN_COREGRAPHICS_COREGRAPHICS_H

#import <Foundation/NSGeometry.h>
#import <CoreGraphics/CGBase.h>
#import <CoreGraphics/CGImage.h>
#import <CoreGraphics/CGColorSpace.h>
#import <CoreGraphics/CGContext.h>
#import <CoreGraphics/CGBitmapContext.h>

typedef struct CGGradient *CGGradientRef;

typedef enum {
    kCGPathFill = 0,
    kCGPathEOFill = 1,
    kCGPathStroke = 2,
    kCGPathFillStroke = 3,
    kCGPathEOFillStroke = 4
} CGPathDrawingMode;

typedef enum { kCGLineCapButt = 0, kCGLineCapRound = 1, kCGLineCapSquare = 2 } CGLineCap;
typedef enum { kCGLineJoinMiter = 0, kCGLineJoinRound = 1, kCGLineJoinBevel = 2 } CGLineJoin;

/* Transforms */
/* x' = a*x + c*y + tx, y' = b*x + d*y + ty */
typedef struct CGAffineTransform {
    CGFloat a, b, c, d;
    CGFloat tx, ty;
} CGAffineTransform;
extern void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
extern void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);
/* The transform applies to user coordinates first, then the current matrix */
extern void CGContextConcatCTM(CGContextRef c, CGAffineTransform transform);
/* ApeKitten extension: nonzero if the space which the drawing starts with has y pointing down, as in a flipped view; zero
   if y points up. In a view, an image and a context of CGBitmapContextCreate the transforms made since do not matter; in
   any other context it is the sign of the y scale. pdficon_cg_draw and -[NSImage drawInRect:] use it to draw upright.
   CGContextDrawImage does not: as in CoreGraphics the first row of the image is at the end of the rectangle with the
   greatest y, so the image is upside down where y points down (a flipped view, CGBitmapContextCreateARGB32). */
extern int CGContextIsFlipped(CGContextRef c);

/* Clipping & alpha masking */
extern void CGContextClipToRect(CGContextRef c, CGRect rect);
extern void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask);
/* The smallest rectangle in user space which holds the current clip; with no clip the area of the context's target.
   CGRectZero for an empty clip or a NULL context. Under a transform which cannot be inverted (a scale of 0) it is in the
   space which the drawing started with. */
extern CGRect CGContextGetClipBoundingBox(CGContextRef c);
/* Intersect the clip with the current path (nonzero winding / even-odd), which is then consumed. An empty current
   path clips everything away. */
extern void CGContextClip(CGContextRef c);
extern void CGContextEOClip(CGContextRef c);

/* Colors & drawing. Fill and stroke colours are separate, as in CoreGraphics; the colour of a call which has not
   been set is whatever the underlying source is (so code which only sets one colour keeps working). */
extern void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
extern void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
/* A global alpha, part of the graphics state, multiplied into everything which is painted afterwards: colours
   (whenever they were set), images, gradients, shadows and text. A new value replaces the old one. As in AppKit,
   -[NSImage drawInRect:...] draws with its fraction in place of this alpha. */
extern void CGContextSetAlpha(CGContextRef c, CGFloat alpha);
/* The smoothing of text, part of the graphics state. Without these calls text is smoothed as the system's setting says
   (Windows: the font smoothing and ClearType settings; GTK: the xft settings of GtkSettings; the user's own choice,
   whatever it is). The flags can only take away from it: shouldAntialias or allowsAntialiasing false draw text with
   edges which are on or off; shouldSmoothFonts or allowsFontSmoothing false leave out the colour fringes of LCD
   smoothing (grey smoothing at most). Both of a pair must be true, as in Core Graphics. The subpixel positioning and
   quantization calls are accepted and have no effect: the text engines place glyphs by their own rules. */
extern void CGContextSetShouldAntialias(CGContextRef c, bool shouldAntialias);
extern void CGContextSetAllowsAntialiasing(CGContextRef c, bool allowsAntialiasing);
extern void CGContextSetShouldSmoothFonts(CGContextRef c, bool shouldSmoothFonts);
extern void CGContextSetAllowsFontSmoothing(CGContextRef c, bool allowsFontSmoothing);
extern void CGContextSetShouldSubpixelPositionFonts(CGContextRef c, bool shouldSubpixelPositionFonts);
extern void CGContextSetAllowsFontSubpixelPositioning(CGContextRef c, bool allowsFontSubpixelPositioning);
extern void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef c, bool shouldSubpixelQuantizeFonts);
extern void CGContextSetAllowsFontSubpixelQuantization(CGContextRef c, bool allowsFontSubpixelQuantization);
/* In user space, 1 at first. With 0 no line is drawn (0 is a line of one device pixel for NSBezierPath only). */
extern void CGContextSetLineWidth(CGContextRef c, CGFloat width);
extern void CGContextSetLineCap(CGContextRef c, CGLineCap cap);
extern void CGContextSetLineJoin(CGContextRef c, CGLineJoin join);
extern void CGContextSetMiterLimit(CGContextRef c, CGFloat limit);
/* count == 0 or lengths == NULL: solid. Lengths which are negative or add up to 0 also give a solid line. */
extern void CGContextSetLineDash(CGContextRef c, CGFloat phase, const CGFloat *lengths, size_t count);
extern void CGContextFillRect(CGContextRef c, CGRect rect);
extern void CGContextStrokeRect(CGContextRef c, CGRect rect);
extern void CGContextBeginPath(CGContextRef c);
extern void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y);
extern void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y);
extern void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y,
                                     CGFloat x, CGFloat y);
extern void CGContextClosePath(CGContextRef c);
extern void CGContextAddRect(CGContextRef c, CGRect rect);
/* An arc around (x, y), angles in radians from the x axis towards the y axis. clockwise == 0: the angle increases.
   A line joins the current point, if there is one, with the start of the arc. */
extern void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat radius, CGFloat startAngle,
                            CGFloat endAngle, int clockwise);
extern void CGContextStrokePath(CGContextRef c);
extern void CGContextFillPath(CGContextRef c);
extern void CGContextEOFillPath(CGContextRef c);
/* Fill and/or stroke the current path, which is then consumed */
extern void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode);

/* Gradients. There are only RGB colour spaces: four components (red, green, blue, alpha) for every location. */
typedef enum {
    kCGGradientDrawsBeforeStartLocation = 1,
    kCGGradientDrawsAfterEndLocation = 2
} CGGradientDrawingOptions;
/* locations == NULL: evenly spaced from 0 to 1. They may be in any order; NULL when one of them is not from 0 to 1. */
extern CGGradientRef CGGradientCreateWithColorComponents(CGColorSpaceRef space, const CGFloat *components,
                                                         const CGFloat *locations, size_t count);
extern void CGGradientRelease(CGGradientRef gradient);
/* Paints the clip area along the line from startPoint to endPoint */
extern void CGContextDrawLinearGradient(CGContextRef c, CGGradientRef gradient, CGPoint startPoint, CGPoint endPoint,
                                        CGGradientDrawingOptions options);
/* Paints the circles from the one at startCenter to the one at endCenter, later ones over earlier ones */
extern void CGContextDrawRadialGradient(CGContextRef c, CGGradientRef gradient, CGPoint startCenter, CGFloat startRadius,
                                        CGPoint endCenter, CGFloat endRadius, CGGradientDrawingOptions options);

/* ApeKitten extension: a bitmap context of its own with ARGB32 pixels, premultiplied alpha, native endian, cleared
   to transparent, y pointing down, one device pixel per user unit (CGBitmapContextCreate is the CoreGraphics one) */
extern CGContextRef CGBitmapContextCreateARGB32(size_t width, size_t height);

#endif /* APEKITTEN_COREGRAPHICS_COREGRAPHICS_H */
