/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_COREGRAPHICS_CGBITMAPCONTEXT_H
#define APEKITTEN_COREGRAPHICS_CGBITMAPCONTEXT_H

#import <CoreGraphics/CGBase.h>
#import <CoreGraphics/CGColorSpace.h>
#import <CoreGraphics/CGContext.h>
#import <CoreGraphics/CGImage.h>

CF_IMPLICIT_BRIDGING_ENABLED
CF_ASSUME_NONNULL_BEGIN

/* A context which draws into `data` (NULL: into memory of its own), y pointing up, the first row in memory at the top,
   line width 1. The pixels are 32 bit words 0xAARRGGBB: 8 bits per component, kCGBitmapByteOrder32Little with
   kCGImageAlphaPremultipliedFirst or kCGImageAlphaNoneSkipFirst, an RGB colour space; bytesPerRow at least 4 * width
   and a multiple of 4 (0 is allowed without data). NULL for anything else. The data stays the caller's, and has to
   live as long as the context. */
CG_EXTERN CGContextRef _Nullable CGBitmapContextCreate(void * _Nullable data, size_t width, size_t height,
    size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef _Nullable space, CGBitmapInfo bitmapInfo);

/* A copy of the pixels at the time of the call */
CG_EXTERN CGImageRef _Nullable CGBitmapContextCreateImage(CGContextRef cg_nullable context);

CF_ASSUME_NONNULL_END
CF_IMPLICIT_BRIDGING_DISABLED

#endif /* APEKITTEN_COREGRAPHICS_CGBITMAPCONTEXT_H */
