/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The images which are not simply files of the program: the picture which stands for a missing one, and the folder. There
   are no system images and no SF Symbols: a program brings its own (docs/ARCHITECTURE.md, "Icons of the program"). */

#import "_CRImage.h"
#import "backend/_crb_drawing.h"
#import <math.h>

/* A face with crosses for eyes and an open mouth, so that a missing icon is seen, and can be clicked. A new image each
   time, since the caller may change its size. */
NSImage *_CRPlaceholderImage(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [[NSColor blackColor] set];
        NSBezierPath *head = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1.5, 1.5, 13, 13)];
        head.lineWidth = 1.3;
        [head stroke];
        NSBezierPath *eyes = [NSBezierPath bezierPath]; /* (its lines have round ends here) */
        eyes.lineWidth = 1.1;
        for (int i = 0; i < 2; i++) {
            CGFloat x = i ? 9.5 : 4.5;
            [eyes moveToPoint:NSMakePoint(x, 5)];
            [eyes lineToPoint:NSMakePoint(x + 2, 7)];
            [eyes moveToPoint:NSMakePoint(x + 2, 5)];
            [eyes lineToPoint:NSMakePoint(x, 7)];
        }
        [eyes stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.5, 9.25, 3, 3)] fill];
        return YES;
    }];
    image.template = YES;
    return image;
}

/* The colour of a pixel in shades of grey, premultiplied: the middle grey (0x80) becomes the colour, lighter ones are mixed
   with white and darker ones with black */
static uint32_t _cr_recoloured(uint32_t pixel, const CGFloat rgb[3]) {
    unsigned alpha = pixel >> 24;
    if (alpha == 0) return 0;
    double grey = (double)((pixel >> 8) & 0xff) / alpha * 255.0 / 128.0; /* 1: the middle grey */
    uint32_t out = alpha << 24;
    for (int i = 0; i < 3; i++) {
        double v = grey <= 1.0 ? rgb[i] * grey : rgb[i] + (1.0 - rgb[i]) * fmin((grey - 1.0) * 128.0 / 127.0, 1.0);
        out |= (uint32_t)(v * alpha + 0.5) << (16 - 8 * i);
    }
    return out;
}

/* The generic folder icon (the file type icon of a folder): the program's icon in shades of grey, in the accent colour.
   A handler draws it, so it is made once for each size, and again when the theme changes, also in the views which show it. */
@implementation NSImage (CRGenericIcons)

+ (NSImage *)_genericFolderIcon {
    static NSImage *icon;
    @synchronized(self) {
        if (icon) return icon;
    }
    NSImage *grey = [NSImage imageNamed:CR_ICON_FOLDER];
    if (grey.template) return grey; /* what stands for a missing icon; the program may still name its directory */
    NSSize size = grey.size;
    NSImage *made = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        CGContextRef c = [NSGraphicsContext currentContext].CGContext;
        double scale = _crb_context_pixel_scale(c);
        CGImageRef shades = [grey _copySurfaceForPixelWidth:(int)lround(size.width * scale)
                                                     height:(int)lround(size.height * scale)
                                                       tint:nil];
        CGImageRef picture = shades ? _CRImageCreateCopy(shades) : NULL; /* (that one is in the cache) */
        CGImageRelease(shades);
        unsigned char *data = NULL;
        size_t stride = 0;
        if (!picture || !_crb_image_lock_pixels(picture, &data, &stride)) {
            CGImageRelease(picture);
            return NO;
        }
        CGFloat rgb[3] = { 0, 0, 0 };
        [[NSColor controlAccentColor] getRed:&rgb[0] green:&rgb[1] blue:&rgb[2] alpha:NULL];
        size_t width = CGImageGetWidth(picture), height = CGImageGetHeight(picture);
        for (size_t y = 0; y < height; y++) {
            uint32_t *row = (uint32_t *)(data + y * stride);
            for (size_t x = 0; x < width; x++) row[x] = _cr_recoloured(row[x], rgb);
        }
        _crb_image_unlock_pixels(picture, YES);
        _crb_draw_image(c, rect, picture, 1.0);
        CGImageRelease(picture);
        return YES;
    }];
    @synchronized(self) {
        if (!icon) icon = made;
        return icon;
    }
}

@end
