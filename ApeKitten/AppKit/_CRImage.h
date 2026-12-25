/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRImage.h: the parts of NSImage (NSImage.m, the bitmap cache of _CRImageCache.m, the built-in images of
 * _CRBuiltinImages.m). No toolkit header and no toolkit type here: what the code needs beyond CG* is in
 * backend/_crb_image.h.
 */
#ifndef APEKITTEN_CRIMAGE_H
#define APEKITTEN_CRIMAGE_H

#import <AppKit/AppKit.h>
#import "_CRDrawing.h"
#import "backend/_crb_image.h"
#import "PDF/pdficon_cg.h"

#define CR_PDF_MIN_SCALE 2.0       /* the old PNGs were 2x; the real scale of the destination is HIDPI.4 */

/* --- The bitmap cache (_CRImageCache.m) --- */

typedef struct CRPDFBox {
    struct CRPDFBox *next;
    uint64_t hash;
    size_t length;
    uint32_t ident;
    int refs;
    pdficon_t *icon;
} CRPDFBox;

/* A box for the bytes of a PDF with one more reference, parsing them when no image has them yet; NULL if they are no
   PDF */
extern CRPDFBox *_CRPDFBoxRetain(const unsigned char *bytes, size_t length);
/* One more reference to a box the caller has already */
extern CRPDFBox *_CRPDFBoxRetainAgain(CRPDFBox *box);
extern void _CRPDFBoxRelease(CRPDFBox *box);
/* The name of a new image drawn by a handler in the cache */
extern uint32_t _CRImageCacheNewIdent(void);
/* Drops the bitmaps of an image which goes away (a PDF box, or an image drawn by a handler) */
extern void _CRImageCacheDropIdent(uint32_t ident);
/* Drops the bitmaps of all images drawn by a handler: the handlers draw again when they are wanted */
extern void _CRImageCacheDropHandlerBitmaps(void);
/* The bitmap of the PDF icon at the pixel size, with a reference of its own (CGImageRelease); NULL when it cannot be
   made. tint: the colour of a template image (nil: the label colour). */
extern CGImageRef _CRPDFBitmapCopy(CRPDFBox *box, int width, int height, BOOL isTemplate, NSColor *tint);
/* The same for an image drawn by a handler: the handler draws the size in points, the context is scaled to the
   pixels */
extern CGImageRef _CRHandlerBitmapCopy(uint32_t ident, BOOL (^handler)(NSRect dstRect), BOOL flipped, NSSize size,
                                       int width, int height, BOOL isTemplate, NSColor *tint);
/* Makes every pixel of a template picture the given colour, keeping its alpha (what AppKit does when it draws one) */
extern void _CRImageTint(CGImageRef image, NSColor *color);
/* A new transparent picture of the size in pixels (CGImageRelease), NULL when it cannot be made */
extern CGImageRef _CRImageCreateBlank(int width, int height);
/* A new picture with the same pixels (CGImageRelease), NULL when it cannot be made */
extern CGImageRef _CRImageCreateCopy(CGImageRef image);

/* --- NSImage --- */

@interface NSImage () {
@public
    CGImageRef _surface;
    NSSize _size;
    CRPDFBox *_pdf;                    /* a PDF image: the parsed icon, drawn at the size it is wanted at */
    CGImageRef _pdfHeld;               /* the bitmap CGImageForProposedRect: returned last (PDF and handler images) */
    BOOL (^_handler)(NSRect dstRect);  /* an image drawn by a handler: drawn again at the pixel size it is wanted at */
    BOOL _handlerFlipped;
    uint32_t _handlerIdent;            /* the name of its bitmaps in the cache */
}
- (CGImageRef)_copySurfaceForPixelWidth:(int)width height:(int)height tint:(NSColor *)tint;
/* The bitmap an NSImageView or a draw wants: the pixels of a destination of the size in points on the context */
- (CGImageRef)_copySurfaceForDestination:(NSSize)points context:(CGContextRef)c;
- (instancetype)_initWithPixelSize:(NSSize)size;
@end

/* --- The built-in images (_CRBuiltinImages.m) --- */

/* The system image or SF Symbol of the name, nil if there is none */
extern NSImage *_CRBuiltinImage(NSString *name);

@interface NSImage (CRGenericIcons)
+ (NSImage *)_genericFolderIcon;
@end

#endif /* APEKITTEN_CRIMAGE_H */
