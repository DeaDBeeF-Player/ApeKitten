/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Not Cairo: the few calls with which shared tests read the pixels of a CGImage, on the Windows backend
 * (Makefile.windows puts this folder in front of the include path of those tests).
 */
#ifndef APEKITTEN_TEST_WIN32_CAIRO_H
#define APEKITTEN_TEST_WIN32_CAIRO_H

#import <CoreGraphics/CoreGraphics.h>
#import "../../ApeKitten/AppKit/backend/_crb_image.h"

typedef struct CGImage cairo_surface_t;

static inline int cairo_image_surface_get_width(cairo_surface_t *s) {
    return (int)CGImageGetWidth(s);
}

static inline int cairo_image_surface_get_height(cairo_surface_t *s) {
    return (int)CGImageGetHeight(s);
}

static inline unsigned char *cairo_image_surface_get_data(cairo_surface_t *s) {
    unsigned char *pixels = NULL;
    size_t stride = 0;
    return _crb_image_lock_pixels(s, &pixels, &stride) ? pixels : NULL;
}

static inline int cairo_image_surface_get_stride(cairo_surface_t *s) {
    unsigned char *pixels = NULL;
    size_t stride = 0;
    return _crb_image_lock_pixels(s, &pixels, &stride) ? (int)stride : 0;
}

static inline void cairo_surface_flush(cairo_surface_t *s) {
    (void)s;
}

#endif /* APEKITTEN_TEST_WIN32_CAIRO_H */
