/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_COREGRAPHICS_CGIMAGE_H
#define APEKITTEN_COREGRAPHICS_CGIMAGE_H

#import <CoreGraphics/CGBase.h>

#ifdef _WIN32
typedef struct CGImage *CGImageRef;
#else
/* On Linux a CGImageRef is a cairo image surface, which programs may rely on */
typedef struct _cairo_surface *CGImageRef;
#endif

CF_IMPLICIT_BRIDGING_ENABLED
CF_ASSUME_NONNULL_BEGIN

typedef CF_ENUM(uint32_t, CGImageAlphaInfo) {
    kCGImageAlphaNone,
    kCGImageAlphaPremultipliedLast,
    kCGImageAlphaPremultipliedFirst,
    kCGImageAlphaLast,
    kCGImageAlphaFirst,
    kCGImageAlphaNoneSkipLast,
    kCGImageAlphaNoneSkipFirst,
    kCGImageAlphaOnly
};

typedef CF_ENUM(uint32_t, CGImageComponentInfo) {
    kCGImageComponentInteger = (0 << 8),
    kCGImageComponentFloat = (1 << 8)
};

typedef CF_ENUM(uint32_t, CGImageByteOrderInfo) {
    kCGImageByteOrderMask = 0x7000,

    kCGImageByteOrderDefault = (0 << 12),
    kCGImageByteOrder16Little = (1 << 12),
    kCGImageByteOrder32Little = (2 << 12),
    kCGImageByteOrder16Big = (3 << 12),
    kCGImageByteOrder32Big = (4 << 12),
#ifdef __BIG_ENDIAN__
    kCGImageByteOrder16Host = kCGImageByteOrder16Big,
    kCGImageByteOrder32Host = kCGImageByteOrder32Big
#else
    kCGImageByteOrder16Host = kCGImageByteOrder16Little,
    kCGImageByteOrder32Host = kCGImageByteOrder32Little
#endif
};

typedef CF_OPTIONS(uint32_t, CGBitmapInfo) {
    kCGBitmapAlphaInfoMask = 0x1F,
    kCGBitmapComponentInfoMask = 0xF00,
    kCGBitmapByteOrderInfoMask = 0x7000,
    kCGBitmapPixelFormatInfoMask = 0xF0000,

    kCGBitmapFloatInfoMask = kCGBitmapComponentInfoMask,
    kCGBitmapByteOrderMask = kCGBitmapByteOrderInfoMask,

    kCGBitmapFloatComponents = kCGImageComponentFloat,
    kCGBitmapByteOrderDefault = kCGImageByteOrderDefault,
    kCGBitmapByteOrder16Little = kCGImageByteOrder16Little,
    kCGBitmapByteOrder32Little = kCGImageByteOrder32Little,
    kCGBitmapByteOrder16Big = kCGImageByteOrder16Big,
    kCGBitmapByteOrder32Big = kCGImageByteOrder32Big
};

static const CGBitmapInfo kCGBitmapByteOrder16Host = (CGBitmapInfo)kCGImageByteOrder16Host;
static const CGBitmapInfo kCGBitmapByteOrder32Host = (CGBitmapInfo)kCGImageByteOrder32Host;

CG_EXTERN size_t CGImageGetWidth(CGImageRef cg_nullable image);
CG_EXTERN size_t CGImageGetHeight(CGImageRef cg_nullable image);
CG_EXTERN CGImageRef cg_nullable CGImageRetain(CGImageRef cg_nullable image);
CG_EXTERN void CGImageRelease(CGImageRef cg_nullable image);

CF_ASSUME_NONNULL_END
CF_IMPLICIT_BRIDGING_DISABLED

#endif /* APEKITTEN_COREGRAPHICS_CGIMAGE_H */
