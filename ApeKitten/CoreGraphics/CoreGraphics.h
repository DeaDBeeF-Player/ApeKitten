#ifndef APEKITTEN_COREGRAPHICS_COREGRAPHICS_H
#define APEKITTEN_COREGRAPHICS_COREGRAPHICS_H

#import <Foundation/NSGeometry.h>

typedef struct _cairo *CGContextRef;
typedef struct _cairo_surface *CGImageRef;

/* State management */
extern void CGContextSaveGState(CGContextRef c);
extern void CGContextRestoreGState(CGContextRef c);

/* Transforms */
extern void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
extern void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);

/* Clipping & alpha masking */
extern void CGContextClipToRect(CGContextRef c, CGRect rect);
extern void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask);

/* Colors & drawing */
extern void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
extern void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
extern void CGContextSetLineWidth(CGContextRef c, CGFloat width);
extern void CGContextFillRect(CGContextRef c, CGRect rect);
extern void CGContextStrokeRect(CGContextRef c, CGRect rect);
extern void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y);
extern void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y);
extern void CGContextStrokePath(CGContextRef c);
extern void CGContextFillPath(CGContextRef c);
extern void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image);

/* CGImage helpers */
extern size_t CGImageGetWidth(CGImageRef image);
extern size_t CGImageGetHeight(CGImageRef image);
extern CGImageRef CGImageRetain(CGImageRef image);
extern void CGImageRelease(CGImageRef image);

#endif /* APEKITTEN_COREGRAPHICS_COREGRAPHICS_H */
