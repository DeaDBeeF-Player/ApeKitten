/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_image.h: what the shared image code (NSImage.m and its cache) asks of the backend beyond the CG* functions of
 * CoreGraphics.h: decoding picture files, and reaching and drawing into the pixels of a CGImage. A CGImage here has 32
 * bits per pixel, ARGB in native byte order with premultiplied alpha, as those of CGBitmapContextCreateARGB32.
 */
#ifndef APEKITTEN_CRB_IMAGE_H
#define APEKITTEN_CRB_IMAGE_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

/* The picture of the bytes of a file (PNG, JPEG, ... whatever the system decodes), released with CGImageRelease; NULL
   when they are no picture */
extern CGImageRef _Nullable _crb_image_decode(const void *_Nonnull bytes, size_t length);

/* A context which draws into the pixels of the image, y pointing down, one pixel per user unit (CGContextRelease) */
extern CGContextRef _Nullable _crb_image_context(CGImageRef _Nonnull image);

/* The pixels, rows `stride` bytes apart; NO if the image has none to give. Unlock afterwards, saying whether they were
   changed. */
extern BOOL _crb_image_lock_pixels(CGImageRef _Nonnull image, unsigned char *_Nullable *_Nonnull pixels,
                                   size_t *_Nonnull stride);
extern void _crb_image_unlock_pixels(CGImageRef _Nonnull image, BOOL changed);

/* The device pixels per unit of the user space of a context (its transform and the scale of its target), the larger of
   the two directions */
extern double _crb_context_pixel_scale(CGContextRef _Nonnull c);

/* Implemented by the shared code (NSImage.m), for the backend to call after the theme changed: template pictures take
   the new label colour */
extern void _CRRetintTemplateImages(void);

/* The icons which the program provides for what is drawn here, as files in its resources ("name.pdf", see
   docs/ARCHITECTURE.md). The sizes in a search field are those of NSSearchField. */
#define CR_ICON_SEARCH @"crSearchTemplate"
#define CR_ICON_CLEAR @"crClearTemplate"
#define CR_ICON_SIDEBAR @"crSidebarTemplate"
#define CR_ICON_EYEDROPPER @"crEyedropperTemplate"
#define CR_ICON_FOLDER @"crFolder"
#define CR_SEARCH_LENS_SIZE 12.5
#define CR_SEARCH_CLEAR_SIZE 13.0

/* Implemented by the shared code (NSImage.m): draws the template icon of the name in the colour, upright, as a square of
   `size` around the point. It is made at the pixel size of the destination and lies on whole pixels. */
@class NSColor;
extern void _CRDrawIcon(CGContextRef _Nullable c, NSString *_Nonnull name, CGPoint center, CGFloat size,
                        NSColor *_Nonnull color);

#endif /* APEKITTEN_CRB_IMAGE_H */
