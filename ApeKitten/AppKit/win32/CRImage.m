/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Pictures on Windows (backend/_crb_image.h): decoding with GDI+, and the pixels of a CGImage */
#ifdef _WIN32

#import "../backend/_crb_image.h"
#import "_cr_win32.h"

CGImageRef _crb_image_decode(const void *bytes, size_t length) {
    return _cr_image_decode(bytes, length);
}

CGContextRef _crb_image_context(CGImageRef image) {
    return _cr_gfx_create(image);
}

BOOL _crb_image_lock_pixels(CGImageRef image, unsigned char **pixels, size_t *stride) {
    if (!image) return NO;
    *pixels = _cr_image_pixels(image, stride);
    return *pixels != NULL;
}

/* GDI+ draws from the same memory: nothing to tell it */
void _crb_image_unlock_pixels(CGImageRef image, BOOL changed) {
    (void)image;
    (void)changed;
}

double _crb_context_pixel_scale(CGContextRef c) {
    return _cr_gfx_pixel_scale(c);
}

#endif /* _WIN32 */
