/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRControls.h"
#import "_CRImage.h"
#import "backend/_crb_drawing.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSImageView {
    NSImage *_image;
}

- (CRViewPeer)_createPeer {
    return _crb_image_view_create(self);
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self && _peer && (frameRect.size.width > 0.0 || frameRect.size.height > 0.0)) {
        _requestedWidth = frameRect.size.width > 0.0 ? (int)frameRect.size.width : -1;
        _requestedHeight = frameRect.size.height > 0.0 ? (int)frameRect.size.height : -1;
        _crb_view_set_size_request(_peer, _requestedWidth, _requestedHeight);
    }
    return self;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 0;
    if (outH) *outH = 0;
}

- (NSImage *)image { return _image; }
- (void)setImage:(NSImage *)image {
    _image = image;
    if (_peer) {
        _crb_view_invalidate(_peer);
    }
}

- (void)_drawInContext:(CGContextRef)c width:(int)viewW height:(int)viewH {
    NSImage *img = self.image;
    /* an image view without a picture shows nothing, as in AppKit */
    if (!img || (!img->_surface && !img->_pdf && !img->_handler) || viewW <= 0 || viewH <= 0) return;

    /* The image is as big as its size in points (NSImage.size): a PDF image its page, a picture file its pixels, an
       "@2x" picture half of its pixels. The pixels are only the source: the picture is drawn at the size in points
       the scaling mode makes of it, and the vectors (PDF, handler) are drawn again at the pixels of that size. */
    double imgW = (double)img->_size.width;
    double imgH = (double)img->_size.height;
    if (imgW <= 0.0 || imgH <= 0.0) return;

    double scaleX = (double)viewW / imgW;
    double scaleY = (double)viewH / imgH;
    double scale = 1.0;
    double drawW = imgW, drawH = imgH;

    switch (self.imageScaling) {
        case NSImageScaleProportionallyUpOrDown:
            scale = scaleX < scaleY ? scaleX : scaleY;
            break;
        case NSImageScaleProportionallyDown:
            scale = scaleX < scaleY ? scaleX : scaleY;
            if (scale > 1.0) scale = 1.0;
            break;
        case NSImageScaleAxesIndependently:
            /* the picture fills the view: the alignment has nothing to decide */
            drawW = (double)viewW;
            drawH = (double)viewH;
            break;
        case NSImageScaleNone:
        default:
            scale = 1.0;
            break;
    }

    if (self.imageScaling != NSImageScaleAxesIndependently) {
        drawW = imgW * scale;
        drawH = imgH * scale;
    }
    double offsetX = ((double)viewW - drawW) * 0.5;
    double offsetY = ((double)viewH - drawH) * 0.5;
    switch (self.imageAlignment) {
        case NSImageAlignTopLeft: case NSImageAlignLeft: case NSImageAlignBottomLeft:
            offsetX = 0.0;
            break;
        case NSImageAlignTopRight: case NSImageAlignRight: case NSImageAlignBottomRight:
            offsetX = (double)viewW - drawW;
            break;
        default:
            break;
    }
    switch (self.imageAlignment) {
        case NSImageAlignTop: case NSImageAlignTopLeft: case NSImageAlignTopRight:
            offsetY = 0.0;
            break;
        case NSImageAlignBottom: case NSImageAlignBottomLeft: case NSImageAlignBottomRight:
            offsetY = (double)viewH - drawH;
            break;
        default:
            break;
    }

    CGContextSaveGState(c);
    CGContextTranslateCTM(c, offsetX, offsetY);
    /* the bitmap of the picture: its own pixels, or the vectors drawn at the pixels of this destination; it is
       stretched from its pixels to drawW x drawH points */
    CGImageRef bitmap = [img _copySurfaceForDestination:NSMakeSize(drawW, drawH) context:c];
    if (bitmap) {
        _crb_draw_image(c, CGRectMake(0.0, 0.0, drawW, drawH), bitmap, 1.0);
        CGImageRelease(bitmap);
    }
    CGContextRestoreGState(c);
}

/* Tests: what the view draws into a context of viewW x viewH points */
void _CRImageViewDrawForTest(NSImageView *view, CGContextRef c, int viewW, int viewH) {
    [view _drawInContext:c width:viewW height:viewH];
}

@end
