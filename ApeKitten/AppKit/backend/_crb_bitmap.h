/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What CGBitmapContextCreate accepts, for the backends' implementations of it */

#ifndef APEKITTEN_APPKIT_CRB_BITMAP_H
#define APEKITTEN_APPKIT_CRB_BITMAP_H

#import <CoreGraphics/CoreGraphics.h>

#define _CRB_BITMAP_MAX_SIDE 32767
#define _CRB_BITMAP_MAX_ROW ((size_t)_CRB_BITMAP_MAX_SIDE * 8)

/* Is this a supported format? *bytesPerRow gets its value when it was 0 (allowed without data), *opaque says that the
   alpha byte of the pixels has no meaning. */
static inline BOOL _crb_bitmap_format(const void *_Nullable data, size_t width, size_t height, size_t bitsPerComponent,
                                      size_t *_Nonnull bytesPerRow, CGColorSpaceRef _Nullable space,
                                      CGBitmapInfo bitmapInfo, BOOL *_Nonnull opaque) {
    CGBitmapInfo alpha = bitmapInfo & kCGBitmapAlphaInfoMask;
    if (space == NULL || bitsPerComponent != 8) return NO;
    if ((bitmapInfo & ~(CGBitmapInfo)kCGBitmapAlphaInfoMask) != kCGBitmapByteOrder32Little) return NO;
    if (alpha != (CGBitmapInfo)kCGImageAlphaPremultipliedFirst && alpha != (CGBitmapInfo)kCGImageAlphaNoneSkipFirst) {
        return NO;
    }
    if (width < 1 || height < 1 || width > _CRB_BITMAP_MAX_SIDE || height > _CRB_BITMAP_MAX_SIDE) return NO;
    if (*bytesPerRow == 0 && data == NULL) *bytesPerRow = width * 4;
    if (*bytesPerRow < width * 4 || *bytesPerRow % 4 != 0 || *bytesPerRow > _CRB_BITMAP_MAX_ROW) return NO;
    *opaque = alpha == (CGBitmapInfo)kCGImageAlphaNoneSkipFirst;
    return YES;
}

#endif /* APEKITTEN_APPKIT_CRB_BITMAP_H */
