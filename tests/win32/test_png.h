/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The pixels of a CGImage and a PNG of it, for the tests of the Windows backend */
#ifndef APEKITTEN_TEST_PNG_H
#define APEKITTEN_TEST_PNG_H

#import <AppKit/AppKit.h>
#import <zlib.h>
#import "../../ApeKitten/AppKit/backend/_crb_image.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* Premultiplied ARGB; 0 outside of the image */
static inline uint32_t image_px(CGImageRef image, int x, int y) {
    unsigned char *pixels = NULL;
    size_t stride = 0;
    if (x < 0 || y < 0 || x >= (int)CGImageGetWidth(image) || y >= (int)CGImageGetHeight(image)) return 0;
    if (!_crb_image_lock_pixels(image, &pixels, &stride)) return 0;
    return ((const uint32_t *)(pixels + (size_t)y * stride))[x];
}

/* Writes a chunk at `out` and returns the end of it */
static inline unsigned char *png_chunk(unsigned char *out, const char *type, const unsigned char *data,
                                       size_t length) {
    unsigned char header[8] = { (unsigned char)(length >> 24), (unsigned char)(length >> 16),
                                (unsigned char)(length >> 8), (unsigned char)length, (unsigned char)type[0],
                                (unsigned char)type[1], (unsigned char)type[2], (unsigned char)type[3] };
    memcpy(out, header, 8);
    out += 8;
    if (length) memcpy(out, data, length);
    out += length;
    uLong crc = crc32(crc32(0, NULL, 0), header + 4, 4);
    if (length) crc = crc32(crc, data, (uInt)length);
    unsigned char tail[4] = { (unsigned char)(crc >> 24), (unsigned char)(crc >> 16), (unsigned char)(crc >> 8),
                              (unsigned char)crc };
    memcpy(out, tail, 4);
    return out + 4;
}

/* RGBA, 8 bits, not premultiplied */
static inline NSData *png_data(CGImageRef image) {
    int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    size_t row = (size_t)w * 4 + 1;
    unsigned char *raw = calloc((size_t)h, row);
    for (int y = 0; y < h; y++) {
        unsigned char *out = raw + (size_t)y * row + 1; /* the first byte of a row: no filter */
        for (int x = 0; x < w; x++) {
            uint32_t p = image_px(image, x, y);
            unsigned a = p >> 24;
            for (int i = 0; i < 3; i++) {
                unsigned v = (p >> (16 - 8 * i)) & 255;
                out[x * 4 + i] = (unsigned char)(a ? (v * 255 + a / 2) / a : 0);
            }
            out[x * 4 + 3] = (unsigned char)a;
        }
    }
    uLongf packed = compressBound((uLong)(row * h));
    unsigned char *z = malloc(packed);
    compress2(z, &packed, raw, (uLong)(row * h), 6);
    unsigned char *file = malloc(packed + 64);
    memcpy(file, "\x89PNG\r\n\x1a\n", 8);
    unsigned char ihdr[13] = { 0, 0, (unsigned char)(w >> 8), (unsigned char)w, 0, 0, (unsigned char)(h >> 8),
                               (unsigned char)h, 8, 6, 0, 0, 0 };
    unsigned char *end = png_chunk(file + 8, "IHDR", ihdr, 13);
    end = png_chunk(end, "IDAT", z, packed);
    end = png_chunk(end, "IEND", NULL, 0);
    NSData *out = [NSData dataWithBytes:file length:(NSUInteger)(end - file)];
    free(file);
    free(z);
    free(raw);
    return out;
}

#endif /* APEKITTEN_TEST_PNG_H */
