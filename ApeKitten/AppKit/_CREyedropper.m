/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The picture of the eyedropper, see _CREyedropper.h */

#import "_CREyedropper.h"
#import "_CRDrawing.h"
#import "backend/_crb_image.h"
#import <AppKit/AppKit.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* In points */
#define CELL 11      /* a magnified pixel */
#define RING 3       /* the white line around the lens; a dark one of a point is around it */
#define TAG_GAP 7
#define TAG_HEIGHT 20
#define TAG_PADDING 9

@implementation _CREyedropperPicture {
    uint32_t *_screen; /* as it was */
    uint32_t *_frame;  /* with the lens */
    NSRect _lens;      /* where the lens and its value are in the frame */
}

- (instancetype)initWithPixels:(uint32_t *)pixels width:(int)width height:(int)height {
    self = [super init];
    size_t size = (size_t)width * (size_t)height * 4;
    _screen = pixels;
    _frame = self ? malloc(size) : NULL;
    if (!_frame) {
        if (!self) free(pixels);
        return nil; /* (-dealloc frees the pixels) */
    }
    memcpy(_frame, pixels, size);
    _width = width;
    _height = height;
    return self;
}

- (void)dealloc {
    free(_screen);
    free(_frame);
}

- (const uint32_t *)pixels { return _frame; }

- (_CRColorRGB)colorAtX:(int)x y:(int)y {
    x = x < 0 ? 0 : x >= _width ? _width - 1 : x;
    y = y < 0 ? 0 : y >= _height ? _height - 1 : y;
    uint32_t p = _screen[(size_t)y * (size_t)_width + (size_t)x];
    return (_CRColorRGB){ (int)((p >> 16) & 255), (int)((p >> 8) & 255), (int)(p & 255) };
}

static void _cr_circle(CGContextRef c, double middle, double radius) {
    CGContextBeginPath(c);
    CGContextAddArc(c, middle, middle, radius, 0, 2 * M_PI, 0);
    CGContextClosePath(c);
}

/* The lens in the middle of a square of `side` pixels, with the magnified pixels around (x, y) */
- (void)drawLens:(CGContextRef)c side:(int)side cell:(int)cell atX:(int)x y:(int)y scale:(double)scale {
    double middle = side / 2.0, radius = cell * _CREyedropperCells / 2.0;
    int first = (side - cell * _CREyedropperCells) / 2;
    CGContextSaveGState(c);
    _cr_circle(c, middle, radius);
    CGContextClip(c);
    for (int row = 0; row < _CREyedropperCells; row++) {
        for (int column = 0; column < _CREyedropperCells; column++) {
            int px = x + column - _CREyedropperCells / 2, py = y + row - _CREyedropperCells / 2;
            BOOL outside = px < 0 || py < 0 || px >= _width || py >= _height;
            _CRColorRGB rgb = outside ? (_CRColorRGB){ 40, 40, 40 } : [self colorAtX:px y:py];
            CGRect r = CGRectMake(first + column * cell, first + row * cell, cell, cell);
            CGContextSetRGBFillColor(c, rgb.r / 255.0, rgb.g / 255.0, rgb.b / 255.0, 1);
            CGContextFillRect(c, r);
            CGContextSetRGBFillColor(c, 0, 0, 0, 0.13); /* the lines between them */
            CGContextFillRect(c, CGRectMake(r.origin.x, r.origin.y, cell, 1));
            CGContextFillRect(c, CGRectMake(r.origin.x, r.origin.y + 1, 1, cell - 1));
        }
    }
    CGContextRestoreGState(c);
    /* the pixel of the pointer */
    CGRect own = CGRectMake(first + _CREyedropperCells / 2 * cell, first + _CREyedropperCells / 2 * cell, cell, cell);
    CGContextSetLineWidth(c, scale);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    CGContextStrokeRect(c, CGRectInset(own, -scale / 2, -scale / 2));
    CGContextSetLineWidth(c, 2 * scale);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
    CGContextStrokeRect(c, CGRectInset(own, scale, scale));
    _cr_circle(c, middle, radius + (RING + 0.5) * scale);
    CGContextSetLineWidth(c, scale);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 0.67);
    CGContextStrokePath(c);
    _cr_circle(c, middle, radius + RING / 2.0 * scale);
    CGContextSetLineWidth(c, RING * scale);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
    CGContextStrokePath(c);
}

/* The value of the colour below the lens, or above it where there is no room; `screen` is relative to the square */
- (void)drawValue:(NSString *)value context:(CGContextRef)c side:(int)side scale:(double)scale screen:(NSRect)screen {
    NSDictionary *attributes = @{ NSFontAttributeName : [NSFont systemFontOfSize:12 * scale],
                                  NSForegroundColorAttributeName : [NSColor whiteColor] };
    NSSize text = [value sizeWithAttributes:attributes];
    double w = ceil(text.width + 2 * TAG_PADDING * scale), h = floor(TAG_HEIGHT * scale);
    double x = floor((side - w) / 2), y = side - h;
    if (NSMaxY(screen) < side) y = 0;
    if (x + w > NSMaxX(screen)) x = NSMaxX(screen) - w;
    if (x < NSMinX(screen)) x = NSMinX(screen);
    x = fmax(0, fmin(side - w, x));
    double radius = 4 * scale;
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, x + radius, y);
    CGContextAddArc(c, x + w - radius, y + radius, radius, -M_PI_2, 0, 0);
    CGContextAddArc(c, x + w - radius, y + h - radius, radius, 0, M_PI_2, 0);
    CGContextAddArc(c, x + radius, y + h - radius, radius, M_PI_2, M_PI, 0);
    CGContextAddArc(c, x + radius, y + radius, radius, M_PI, 3 * M_PI_2, 0);
    CGContextClosePath(c);
    CGContextSetRGBFillColor(c, 0x1b / 255.0, 0x1b / 255.0, 0x1b / 255.0, 1);
    CGContextFillPath(c);
    [value drawAtPoint:NSMakePoint(floor(x + (w - text.width) / 2), floor(y + (h - text.height) / 2)) withAttributes:attributes];
}

/* Puts the square over the screen as it was, its top left at (left, top), and returns the part which is in the picture */
- (NSRect)putImage:(CGImageRef)image side:(int)side left:(int)left top:(int)top {
    unsigned char *bytes = NULL;
    size_t stride = 0;
    if (!_crb_image_lock_pixels(image, &bytes, &stride)) return NSZeroRect;
    int x0 = left < 0 ? 0 : left, y0 = top < 0 ? 0 : top;
    int x1 = left + side > _width ? _width : left + side, y1 = top + side > _height ? _height : top + side;
    for (int y = y0; y < y1; y++) {
        const uint32_t *from = (const uint32_t *)(bytes + (size_t)(y - top) * stride);
        uint32_t *to = _frame + (size_t)y * (size_t)_width;
        for (int x = x0; x < x1; x++) {
            uint32_t over = from[x - left], under = to[x], rest = 255 - (over >> 24), sum = 0;
            for (int shift = 0; shift < 24; shift += 8) {
                uint32_t v = ((over >> shift) & 255) + (((under >> shift) & 255) * rest + 127) / 255;
                sum |= (v > 255 ? 255 : v) << shift;
            }
            to[x] = sum;
        }
    }
    _crb_image_unlock_pixels(image, NO);
    return x1 > x0 && y1 > y0 ? NSMakeRect(x0, y0, x1 - x0, y1 - y0) : NSZeroRect;
}

- (NSRect)moveLensToX:(int)x y:(int)y scale:(double)scale screen:(NSRect)screen {
    NSRect before = _lens;
    for (int row = (int)NSMinY(before); row < (int)NSMaxY(before); row++) {
        size_t at = (size_t)row * (size_t)_width + (size_t)before.origin.x;
        memcpy(_frame + at, _screen + at, (size_t)before.size.width * 4);
    }
    _lens = NSZeroRect;
    int cell = (int)lround(CELL * scale);
    int side = cell * _CREyedropperCells + 2 * (int)ceil((RING + 1 + TAG_GAP + TAG_HEIGHT) * scale);
    int left = x - side / 2, top = y - side / 2;
    CGContextRef c = CGBitmapContextCreateARGB32((size_t)side, (size_t)side);
    if (c) {
        _CRGraphicsContextPush(c, side, YES);
        [self drawLens:c side:side cell:cell atX:x y:y scale:scale];
        [self drawValue:_CRColorHexString([self colorAtX:x y:y])
                context:c
                   side:side
                  scale:scale
                 screen:NSOffsetRect(screen, -left, -top)];
        _CRGraphicsContextPop();
        CGImageRef image = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        if (image) _lens = [self putImage:image side:side left:left top:top];
        CGImageRelease(image);
    }
    if (NSIsEmptyRect(before)) return _lens;
    return NSIsEmptyRect(_lens) ? before : NSUnionRect(before, _lens);
}

@end
