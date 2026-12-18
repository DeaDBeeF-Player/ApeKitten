/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * pdficon: Flate decoding. The only file which uses zlib; replace this one function to drop the dependency.
 */
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

#include "pdficon_internal.h"

int pdf_flate_decode(const uint8_t *in, size_t n, uint8_t **out, size_t *outn, size_t maxout) {
    *out = NULL;
    *outn = 0;
    if (n > 0xffffffffu) {
        return -1;
    }
    z_stream zs;
    memset(&zs, 0, sizeof(zs));
    if (inflateInit(&zs) != Z_OK) {
        return -1;
    }
    size_t cap = n * 4 + 256;
    if (cap > maxout) {
        cap = maxout + 1;
    }
    uint8_t *buf = malloc(cap);
    if (!buf) {
        inflateEnd(&zs);
        return -1;
    }
    size_t used = 0;
    int rc = 0;
    zs.next_in = (Bytef *)in;
    zs.avail_in = (uInt)n;
    for (;;) {
        if (used == cap) {
            if (cap > maxout) {
                rc = -1;
                break;
            }
            size_t ncap = cap * 2;
            if (ncap > maxout + 1) {
                ncap = maxout + 1;
            }
            uint8_t *nb = realloc(buf, ncap);
            if (!nb) {
                rc = -1;
                break;
            }
            buf = nb;
            cap = ncap;
        }
        zs.next_out = buf + used;
        size_t room = cap - used;
        zs.avail_out = (uInt)(room > 0x40000000u ? 0x40000000u : room);
        uInt before = zs.avail_out;
        int zr = inflate(&zs, Z_NO_FLUSH);
        used += before - zs.avail_out;
        if (used > maxout) {
            rc = -1;
            break;
        }
        if (zr == Z_STREAM_END) {
            break;
        }
        if (zr == Z_OK) {
            continue;
        }
        if (zr == Z_BUF_ERROR && zs.avail_in == 0 && zs.avail_out != 0) {
            rc = 1;  /* truncated */
            break;
        }
        if (zr == Z_BUF_ERROR) {
            continue;
        }
        rc = 1;  /* Z_DATA_ERROR and others */
        break;
    }
    inflateEnd(&zs);
    if (rc < 0) {
        free(buf);
        return -1;
    }
    *out = buf;
    *outn = used;
    return rc;
}
