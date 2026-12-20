/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The calls of a context which have Apple's annotations; the drawing calls are in CoreGraphics.h */

#ifndef APEKITTEN_COREGRAPHICS_CGCONTEXT_H
#define APEKITTEN_COREGRAPHICS_CGCONTEXT_H

#import <CoreGraphics/CGBase.h>
#import <CoreGraphics/CGImage.h>

#ifdef _WIN32
typedef struct CGContext *CGContextRef;
#else
/* On Linux a CGContextRef is a cairo_t, which programs may rely on */
typedef struct _cairo *CGContextRef;
#endif

CF_IMPLICIT_BRIDGING_ENABLED
CF_ASSUME_NONNULL_BEGIN

typedef CF_ENUM(int32_t, CGInterpolationQuality) {
    kCGInterpolationDefault = 0,
    kCGInterpolationNone = 1,
    kCGInterpolationLow = 2,
    kCGInterpolationMedium = 4,
    kCGInterpolationHigh = 3
};

/* State management */
CG_EXTERN void CGContextSaveGState(CGContextRef cg_nullable c);
CG_EXTERN void CGContextRestoreGState(CGContextRef cg_nullable c);
CG_EXTERN CGContextRef cg_nullable CGContextRetain(CGContextRef cg_nullable c);
CG_EXTERN void CGContextRelease(CGContextRef cg_nullable c);

/* How images are scaled; part of the graphics state */
CG_EXTERN void CGContextSetInterpolationQuality(CGContextRef cg_nullable c, CGInterpolationQuality quality);

CG_EXTERN void CGContextDrawImage(CGContextRef cg_nullable c, CGRect rect, CGImageRef cg_nullable image);

CF_ASSUME_NONNULL_END
CF_IMPLICIT_BRIDGING_DISABLED

#endif /* APEKITTEN_COREGRAPHICS_CGCONTEXT_H */
