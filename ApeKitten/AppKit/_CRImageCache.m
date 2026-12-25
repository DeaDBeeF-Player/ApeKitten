/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* --- PDF images: the parsed icon, shared by content, and the bitmaps made from it ---
 *
 * A PDF image holds a CRPDFBox: the pdficon_t parsed from the bytes of the file. Boxes are shared through a
 * process-wide list keyed by a hash of the bytes (the same file loaded twice, or by two names, is parsed once) and
 * counted: the last NSImage which releases a box frees the icon.
 *
 * The bitmaps are rendered on demand at the pixel size of the destination (size in points times the scale of the
 * destination, at least 2 as the PNGs of the old path were 2x) and kept in one bounded LRU cache of CR_PDF_CACHE_MAX
 * entries and CR_PDF_CACHE_BYTES bytes, keyed by integers: (box id, pixel width, pixel height, template, tint). A
 * template image is rendered black with alpha and tinted before it is cached, so the tint is part of the key and a
 * theme change makes new entries, the old ones age out. A bitmap handed out has its own reference: eviction never
 * pulls one from under a caller.
 *
 * Images are drawn on any thread: the boxes, the cache and the counters are behind one lock. Bitmaps are rendered
 * without it (a handler may draw other images), so two threads may render the same one; the first to finish is kept. */

#import "_CRImage.h"
#import <pthread.h>
#import <stdlib.h>
#import <stdio.h>

#define CR_PDF_CACHE_MAX 64
#define CR_PDF_CACHE_BYTES (16u * 1024u * 1024u)
#define CR_PDF_MAX_PIXELS 1024     /* a bigger destination gets the bitmap of this size, scaled when drawn */

typedef struct {
    uint32_t ident;
    int width, height;
    uint8_t is_template;
    uint8_t handler;        /* the bitmap of an image drawn by a handler: counted apart from the PDF ones */
    uint32_t tint;          /* ARGB8888 of the tint colour; 0 for an image in its own colours */
    CGImageRef surface;
    size_t bytes;
    uint64_t stamp;
} CRPDFBitmap;

typedef struct {
    unsigned renders, hits, entries;
    size_t bytes;
    unsigned parses, live_icons;
} CRImageStats;

static pthread_mutex_t g_cacheLock = PTHREAD_MUTEX_INITIALIZER;
static CRPDFBox *g_pdfBoxes;
static uint32_t g_pdfNextIdent = 1;
static CRPDFBitmap g_pdfBitmaps[CR_PDF_CACHE_MAX];
static unsigned g_pdfBitmapCount;
static size_t g_pdfBitmapBytes;
static uint64_t g_pdfClock;
static unsigned g_pdfRenders, g_pdfHits, g_pdfParses;
static unsigned g_handlerRenders, g_handlerHits;

CGImageRef _CRImageCreateBlank(int width, int height) {
    if (width < 1 || height < 1) return NULL;
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)width, (size_t)height);
    if (!c) return NULL;
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

CGImageRef _CRImageCreateCopy(CGImageRef image) {
    unsigned char *from = NULL, *to = NULL;
    size_t fromStride = 0, toStride = 0;
    if (!image || !_crb_image_lock_pixels(image, &from, &fromStride)) return NULL;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    CGImageRef copy = _CRImageCreateBlank((int)width, (int)height);
    if (copy && _crb_image_lock_pixels(copy, &to, &toStride)) {
        for (size_t y = 0; y < height; y++) memcpy(to + y * toStride, from + y * fromStride, width * 4);
        _crb_image_unlock_pixels(copy, YES);
    }
    _crb_image_unlock_pixels(image, NO);
    return copy;
}

static uint64_t _cr_hash_bytes(const unsigned char *bytes, size_t length) {
    uint64_t h = 1469598103934665603ull;
    for (size_t i = 0; i < length; i++) {
        h = (h ^ bytes[i]) * 1099511628211ull;
    }
    return h;
}

static CRPDFBox *_cr_box_retain_locked(const unsigned char *bytes, size_t length) {
    uint64_t hash = _cr_hash_bytes(bytes, length);
    for (CRPDFBox *b = g_pdfBoxes; b; b = b->next) {
        if (b->hash == hash && b->length == length) {
            b->refs++;
            return b;
        }
    }
    pdficon_t *icon = NULL;
    if (pdficon_parse(bytes, length, &icon) != PDFICON_OK || !icon) return NULL;
    g_pdfParses++;
    CRPDFBox *box = calloc(1, sizeof(*box));
    if (!box) {
        pdficon_free(icon);
        return NULL;
    }
    box->hash = hash;
    box->length = length;
    box->ident = g_pdfNextIdent++;
    box->refs = 1;
    box->icon = icon;
    box->next = g_pdfBoxes;
    g_pdfBoxes = box;
    return box;
}

CRPDFBox *_CRPDFBoxRetain(const unsigned char *bytes, size_t length) {
    pthread_mutex_lock(&g_cacheLock);
    CRPDFBox *box = _cr_box_retain_locked(bytes, length);
    pthread_mutex_unlock(&g_cacheLock);
    return box;
}

CRPDFBox *_CRPDFBoxRetainAgain(CRPDFBox *box) {
    if (!box) return NULL;
    pthread_mutex_lock(&g_cacheLock);
    box->refs++;
    pthread_mutex_unlock(&g_cacheLock);
    return box;
}

uint32_t _CRImageCacheNewIdent(void) {
    pthread_mutex_lock(&g_cacheLock);
    uint32_t ident = g_pdfNextIdent++;
    if (!g_pdfNextIdent) g_pdfNextIdent = 1;
    pthread_mutex_unlock(&g_cacheLock);
    return ident;
}

static void _cr_pdf_bitmap_drop(unsigned index) {
    CRPDFBitmap *e = &g_pdfBitmaps[index];
    g_pdfBitmapBytes -= e->bytes;
    CGImageRelease(e->surface);
    g_pdfBitmaps[index] = g_pdfBitmaps[--g_pdfBitmapCount];
}

static void _cr_drop_ident_locked(uint32_t ident) {
    for (unsigned i = 0; i < g_pdfBitmapCount;) {
        if (g_pdfBitmaps[i].ident == ident) _cr_pdf_bitmap_drop(i);
        else i++;
    }
}

void _CRImageCacheDropIdent(uint32_t ident) {
    pthread_mutex_lock(&g_cacheLock);
    _cr_drop_ident_locked(ident);
    pthread_mutex_unlock(&g_cacheLock);
}

void _CRImageCacheDropHandlerBitmaps(void) {
    pthread_mutex_lock(&g_cacheLock);
    for (unsigned i = 0; i < g_pdfBitmapCount;) {
        if (g_pdfBitmaps[i].handler) _cr_pdf_bitmap_drop(i);
        else i++;
    }
    pthread_mutex_unlock(&g_cacheLock);
}

void _CRPDFBoxRelease(CRPDFBox *box) {
    if (!box) return;
    pthread_mutex_lock(&g_cacheLock);
    if (--box->refs <= 0) {
        _cr_drop_ident_locked(box->ident);
        for (CRPDFBox **p = &g_pdfBoxes; *p; p = &(*p)->next) {
            if (*p == box) {
                *p = box->next;
                break;
            }
        }
        pdficon_free(box->icon);
        free(box);
    }
    pthread_mutex_unlock(&g_cacheLock);
}

static uint32_t _cr_color_argb(NSColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    #define CR_BYTE(v) ((uint32_t)((v) < 0 ? 0 : (v) > 1 ? 255 : (v) * 255.0 + 0.5))
    return (CR_BYTE(a) << 24) | (CR_BYTE(r) << 16) | (CR_BYTE(g) << 8) | CR_BYTE(b);
    #undef CR_BYTE
}

void _CRImageTint(CGImageRef image, NSColor *color) {
    unsigned char *data = NULL;
    size_t stride = 0;
    if (!image || !_crb_image_lock_pixels(image, &data, &stride)) return;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    for (int y = 0; y < h; y++) {
        uint32_t *row = (uint32_t *)(data + (size_t)y * stride);
        for (int x = 0; x < w; x++) {
            unsigned int alpha = row[x] >> 24;
            /* premultiplied */
            row[x] = (alpha << 24) | ((unsigned int)(r * alpha + 0.5) << 16) | ((unsigned int)(g * alpha + 0.5) << 8)
                   | (unsigned int)(b * alpha + 0.5);
        }
    }
    _crb_image_unlock_pixels(image, YES);
}

/* The entry with the key, marked as used now; the lock is held */
static CRPDFBitmap *_cr_find_bitmap_locked(uint32_t ident, int width, int height, BOOL is_template, uint32_t tint) {
    for (unsigned i = 0; i < g_pdfBitmapCount; i++) {
        CRPDFBitmap *e = &g_pdfBitmaps[i];
        if (e->ident == ident && e->width == width && e->height == height &&
            e->is_template == (uint8_t)is_template && e->tint == tint) {
            e->stamp = ++g_pdfClock;
            return e;
        }
    }
    return NULL;
}

/* The bitmap of an image (a PDF box, or an image drawn by a handler: `ident` names it) at the pixel size, made by
   `render` when the cache has none; with a reference of its own (CGImageRelease it); NULL when it cannot be made.
   tint: the colour of a template image (nil: the label colour, as it is now); it says nothing for an image in its own
   colours. */
static CGImageRef _cr_cached_bitmap(uint32_t ident, BOOL handler, int width, int height, BOOL is_template,
                                    NSColor *tint, CGImageRef (^render)(int width, int height)) {
    if (width < 1 || height < 1) return NULL;
    if (width > CR_PDF_MAX_PIXELS) width = CR_PDF_MAX_PIXELS;
    if (height > CR_PDF_MAX_PIXELS) height = CR_PDF_MAX_PIXELS;
    /* (the colour itself, not "none": it is another one after a change of the theme) */
    if (is_template && !tint) tint = [NSColor labelColor];
    uint32_t tint_key = is_template ? _cr_color_argb(tint) : 0;
    pthread_mutex_lock(&g_cacheLock);
    CRPDFBitmap *found = _cr_find_bitmap_locked(ident, width, height, is_template, tint_key);
    if (found) {
        if (handler) g_handlerHits++;
        else g_pdfHits++;
        CGImageRef hit = CGImageRetain(found->surface);
        pthread_mutex_unlock(&g_cacheLock);
        return hit;
    }
    pthread_mutex_unlock(&g_cacheLock);

    CGImageRef surf = render(width, height);
    if (!surf) return NULL;
    if (is_template) _CRImageTint(surf, tint);
    size_t bytes = CGImageGetWidth(surf) * 4 * (size_t)height;

    pthread_mutex_lock(&g_cacheLock);
    if (handler) g_handlerRenders++;
    else g_pdfRenders++;
    if (getenv("APEKITTEN_DEBUG_PDF")) {
        fprintf(stderr, "apekitten: %s render %dx%d%s tint %08x (%u renders)\n", handler ? "handler" : "pdf", width,
                height, is_template ? " template" : "", tint_key, handler ? g_handlerRenders : g_pdfRenders);
    }
    found = _cr_find_bitmap_locked(ident, width, height, is_template, tint_key);
    if (found) {
        /* another thread has made it meanwhile */
        CGImageRef first = CGImageRetain(found->surface);
        pthread_mutex_unlock(&g_cacheLock);
        CGImageRelease(surf);
        return first;
    }
    /* make room: the least recently used entries go first */
    while (g_pdfBitmapCount > 0 && (g_pdfBitmapCount >= CR_PDF_CACHE_MAX || g_pdfBitmapBytes + bytes > CR_PDF_CACHE_BYTES)) {
        unsigned oldest = 0;
        for (unsigned i = 1; i < g_pdfBitmapCount; i++) {
            if (g_pdfBitmaps[i].stamp < g_pdfBitmaps[oldest].stamp) oldest = i;
        }
        _cr_pdf_bitmap_drop(oldest);
    }
    CRPDFBitmap *e = &g_pdfBitmaps[g_pdfBitmapCount++];
    e->ident = ident;
    e->width = width;
    e->height = height;
    e->handler = (uint8_t)handler;
    e->is_template = (uint8_t)is_template;
    e->tint = tint_key;
    e->surface = surf;
    e->bytes = bytes;
    e->stamp = ++g_pdfClock;
    g_pdfBitmapBytes += bytes;
    CGImageRef result = CGImageRetain(surf);
    pthread_mutex_unlock(&g_cacheLock);
    return result;
}

CGImageRef _CRPDFBitmapCopy(CRPDFBox *box, int width, int height, BOOL is_template, NSColor *tint) {
    if (!box) return NULL;
    return _cr_cached_bitmap(box->ident, NO, width, height, is_template, tint, ^CGImageRef(int w, int h) {
        return pdficon_cg_render_bitmap(box->icon, w, h, is_template);
    });
}

/* A bigger bitmap of a handler image is as sharp as the pixels allow */
CGImageRef _CRHandlerBitmapCopy(uint32_t ident, BOOL (^handler)(NSRect dstRect), BOOL flipped, NSSize size,
                                int width, int height, BOOL is_template, NSColor *tint) {
    if (!handler || size.width <= 0.0 || size.height <= 0.0) return NULL;
    return _cr_cached_bitmap(ident, YES, width, height, is_template, tint, ^CGImageRef(int w, int h) {
        CGContextRef c = CGBitmapContextCreateARGB32((size_t)w, (size_t)h);
        if (!c) return NULL;
        CGContextScaleCTM(c, (double)w / size.width, (double)h / size.height);
        _CRGraphicsContextPush(c, size.height, flipped);
        handler(NSMakeRect(0.0, 0.0, size.width, size.height));
        _CRGraphicsContextPop();
        CGImageRef image = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        return image;
    });
}

/* Statistics and a reset, for the tests (declared there) */
void _CRImageCacheGetStats(CRImageStats *out) {
    if (!out) return;
    pthread_mutex_lock(&g_cacheLock);
    out->renders = g_pdfRenders;
    out->hits = g_pdfHits;
    out->entries = 0;
    out->bytes = 0;
    for (unsigned i = 0; i < g_pdfBitmapCount; i++) {
        if (g_pdfBitmaps[i].handler) continue; /* the bitmaps of the handler images are counted by the call below */
        out->entries++;
        out->bytes += g_pdfBitmaps[i].bytes;
    }
    out->parses = g_pdfParses;
    out->live_icons = 0;
    for (CRPDFBox *b = g_pdfBoxes; b; b = b->next) out->live_icons++;
    pthread_mutex_unlock(&g_cacheLock);
}

/* The same for the bitmaps of the images drawn by a handler (they share the cache and its limits with the PDF ones) */
void _CRImageCacheGetHandlerStats(unsigned *renders, unsigned *hits, unsigned *entries) {
    pthread_mutex_lock(&g_cacheLock);
    if (renders) *renders = g_handlerRenders;
    if (hits) *hits = g_handlerHits;
    if (entries) {
        *entries = 0;
        for (unsigned i = 0; i < g_pdfBitmapCount; i++) *entries += g_pdfBitmaps[i].handler ? 1 : 0;
    }
    pthread_mutex_unlock(&g_cacheLock);
}

/* Drops every bitmap and zeroes the counters (the parsed icons stay as long as an image holds them) */
void _CRImageCacheReset(void) {
    pthread_mutex_lock(&g_cacheLock);
    while (g_pdfBitmapCount > 0) _cr_pdf_bitmap_drop(g_pdfBitmapCount - 1);
    g_pdfRenders = g_pdfHits = g_pdfParses = 0;
    g_handlerRenders = g_handlerHits = 0;
    pthread_mutex_unlock(&g_cacheLock);
}
