/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSImage: the model, loading, drawing (through CG), template tinting. Decoding and the pixels are the backend's
   (backend/_crb_image.h). */

#import "_CRImage.h"
#import "_CRWindow.h"
#import "backend/_crb_drawing.h"
#import <math.h>
#import <pthread.h>
#import <string.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSImageNameAddTemplate = @"NSAddTemplate";
NSString *const NSImageNameRemoveTemplate = @"NSRemoveTemplate";
NSString *const NSImageNameActionTemplate = @"NSActionTemplate";
NSString *const NSImageNameListViewTemplate = @"NSListViewTemplate";
NSString *const NSImageNameStopProgressTemplate = @"NSStopProgressTemplate";
NSString *const NSImageNameStopProgressFreestandingTemplate = @"NSStopProgressFreestandingTemplate";
NSString *const NSImageNameMultipleDocuments = @"NSMultipleDocuments";
NSString *const NSImageNameCaution = @"NSCaution";
NSString *const NSImageNameRefreshTemplate = @"NSRefreshTemplate";
NSString *const NSImageNameRefreshFreestandingTemplate = @"NSRefreshFreestandingTemplate";
NSString *const NSImageNameRevealFreestandingTemplate = @"NSRevealFreestandingTemplate";
NSString *const NSImageNameFollowLinkFreestandingTemplate = @"NSFollowLinkFreestandingTemplate";
NSString *const NSImageNameInvalidDataFreestandingTemplate = @"NSInvalidDataFreestandingTemplate";
NSString *const NSImageNameGoLeftTemplate = @"NSGoLeftTemplate";
NSString *const NSImageNameGoRightTemplate = @"NSGoRightTemplate";
NSString *const NSImageNameGoBackTemplate = @"NSGoBackTemplate";
NSString *const NSImageNameGoForwardTemplate = @"NSGoForwardTemplate";
NSString *const NSImageNameQuickLookTemplate = @"NSQuickLookTemplate";
NSString *const NSImageNameShareTemplate = @"NSShareTemplate";
NSString *const NSImageNameIconViewTemplate = @"NSIconViewTemplate";
NSString *const NSImageNameColumnViewTemplate = @"NSColumnViewTemplate";
NSString *const NSImageNameFlowViewTemplate = @"NSFlowViewTemplate";
NSString *const NSImageNamePathTemplate = @"NSPathTemplate";
NSString *const NSImageNameLockLockedTemplate = @"NSLockLockedTemplate";
NSString *const NSImageNameLockUnlockedTemplate = @"NSLockUnlockedTemplate";
NSString *const NSImageNameHomeTemplate = @"NSHomeTemplate";
NSString *const NSImageNameBookmarksTemplate = @"NSBookmarksTemplate";
NSString *const NSImageNameSmartBadgeTemplate = @"NSSmartBadgeTemplate";
NSString *const NSImageNameEnterFullScreenTemplate = @"NSEnterFullScreenTemplate";
NSString *const NSImageNameExitFullScreenTemplate = @"NSExitFullScreenTemplate";
NSString *const NSImageNameMenuOnStateTemplate = @"NSMenuOnStateTemplate";
NSString *const NSImageNameMenuMixedStateTemplate = @"NSMenuMixedStateTemplate";
NSString *const NSImageNameFolder = @"NSFolder";
NSString *const NSImageNameFolderSmart = @"NSFolderSmart";
NSString *const NSImageNameFolderBurnable = @"NSFolderBurnable";
NSString *const NSImageNameTrashEmpty = @"NSTrashEmpty";
NSString *const NSImageNameTrashFull = @"NSTrashFull";
NSString *const NSImageNameInfo = @"NSInfo";
NSString *const NSImageNameAdvanced = @"NSAdvanced";
NSString *const NSImageNamePreferencesGeneral = @"NSPreferencesGeneral";
NSString *const NSImageNameNetwork = @"NSNetwork";
NSString *const NSImageNameUser = @"NSUser";
NSString *const NSImageNameUserGroup = @"NSUserGroup";
NSString *const NSImageNameEveryone = @"NSEveryone";
NSString *const NSImageNameComputer = @"NSComputer";
NSString *const NSImageNameApplicationIcon = @"NSApplicationIcon";
NSString *const NSImageNameStatusAvailable = @"NSStatusAvailable";
NSString *const NSImageNameStatusPartiallyAvailable = @"NSStatusPartiallyAvailable";
NSString *const NSImageNameStatusUnavailable = @"NSStatusUnavailable";
NSString *const NSImageNameStatusNone = @"NSStatusNone";
NSString *const NSImageNameTouchBarPlayTemplate = @"NSTouchBarPlayTemplate";
NSString *const NSImageNameTouchBarPauseTemplate = @"NSTouchBarPauseTemplate";
NSString *const NSImageNameTouchBarPlayPauseTemplate = @"NSTouchBarPlayPauseTemplate";
NSString *const NSImageNameTouchBarSkipBackTemplate = @"NSTouchBarSkipBackTemplate";
NSString *const NSImageNameTouchBarSkipAheadTemplate = @"NSTouchBarSkipAheadTemplate";
NSString *const NSImageNameTouchBarRewindTemplate = @"NSTouchBarRewindTemplate";
NSString *const NSImageNameTouchBarFastForwardTemplate = @"NSTouchBarFastForwardTemplate";
NSString *const NSImageNameTouchBarAddTemplate = @"NSTouchBarAddTemplate";
NSString *const NSImageNameTouchBarDeleteTemplate = @"NSTouchBarDeleteTemplate";
NSString *const NSImageNameTouchBarSearchTemplate = @"NSTouchBarSearchTemplate";
NSString *const NSImageNameTouchBarFolderTemplate = @"NSTouchBarFolderTemplate";
NSString *const NSImageNameTouchBarSidebarTemplate = @"NSTouchBarSidebarTemplate";
NSString *const NSImageNameTouchBarAudioOutputMuteTemplate = @"NSTouchBarAudioOutputMuteTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeLowTemplate = @"NSTouchBarAudioOutputVolumeLowTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeMediumTemplate = @"NSTouchBarAudioOutputVolumeMediumTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeHighTemplate = @"NSTouchBarAudioOutputVolumeHighTemplate";
NSString *const NSImageNameTouchBarGoBackTemplate = @"NSTouchBarGoBackTemplate";
NSString *const NSImageNameTouchBarGoForwardTemplate = @"NSTouchBarGoForwardTemplate";
NSString *const NSImageNameTouchBarRefreshTemplate = @"NSTouchBarRefreshTemplate";
NSString *const NSImageNameTouchBarShareTemplate = @"NSTouchBarShareTemplate";

static BOOL _cr_data_is_pdf(const unsigned char *bytes, size_t length) {
    /* the header may follow a few bytes of junk, within the first 1024 */
    size_t limit = length < 1024 ? length : 1024;
    for (size_t i = 0; i + 5 <= limit; i++) {
        if (memcmp(bytes + i, "%PDF-", 5) == 0) return YES;
    }
    return NO;
}

/* A pixel count for a size in points at a scale: large sizes are rounded up to 16 pixels so that a view which is
   resized continuously makes few different bitmaps */
static int _cr_pdf_pixels(double points, double scale) {
    long px = lround(points * scale);
    if (px < 1) px = 1;
    if (px > 128) px = (px + 15) / 16 * 16;
    return (int)px;
}

static void _cr_register_tinted(NSImage *img);

/* What all images share, which threads that make pictures use at once: the images by name, the registry of the tinted
   templates and the bitmap an image keeps for CGImageForProposedRect: */
static pthread_mutex_t g_imageLock = PTHREAD_MUTEX_INITIALIZER;

/* The scale of the pictures which are made when no destination is known: that of the main screen (the key window's
   monitor), 1 or more. A handler image is as big as its size in points times this, a drawn image (lockFocus) too. */
static double _cr_default_image_scale(void) {
    double scale = _CRMainScreenScale();
    return scale >= 1.0 ? scale : 1.0;
}

/* Holds a bitmap until the current autorelease pool ends */
@interface _CRHeldBitmap : NSObject {
    CGImageRef _bitmap;
}
@end

@implementation _CRHeldBitmap

- (void)dealloc {
    CGImageRelease(_bitmap);
}

- (instancetype)_initWithBitmap:(CGImageRef)bitmap {
    self = [super init];
    if (self) _bitmap = bitmap;
    return self;
}

+ (CGImageRef)bitmapInPool:(CGImageRef)bitmap {
    if (!bitmap) return NULL;
    __autoreleasing _CRHeldBitmap *held = [[self alloc] _initWithBitmap:bitmap]; /* takes the reference */
    return held->_bitmap;
}

@end

@implementation NSImage

/* An empty picture of the size in points. Its bitmap has the pixels of the screen's scale (a 16 point image on a 2x
   screen: 32 pixels), -lockFocus draws into it with the points of the image, so what the program draws is sharp. */
- (instancetype)initWithSize:(NSSize)size {
    self = [super init];
    if (self) {
        _size = size;
        double scale = _cr_default_image_scale();
        int w = (int)(size.width * scale + 1e-6);
        int h = (int)(size.height * scale + 1e-6);
        if (size.width >= 1.0 && size.height >= 1.0 && w > 0 && h > 0) {
            _surface = _CRImageCreateBlank(w, h);
        }
    }
    return self;
}

- (instancetype)initWithCGImage:(CGImageRef)cgImage size:(NSSize)size {
    self = [super init];
    if (self && cgImage) {
        _surface = CGImageRetain(cgImage);
        /* NSZeroSize: the pixels of the picture */
        _size = size.width == 0 && size.height == 0
                    ? NSMakeSize((CGFloat)CGImageGetWidth(cgImage), (CGFloat)CGImageGetHeight(cgImage))
                    : size;
    }
    return self;
}

- (instancetype)initWithContentsOfFile:(NSString *)fileName {
    NSData *d = fileName ? [NSData dataWithContentsOfFile:fileName] : nil;
    self = d ? [self initWithData:d] : nil;
    /* a picture file named "...Template" is a template image (a PDF is tinted by the control which shows it) */
    if (self && self->_pdf && [[[fileName lastPathComponent] stringByDeletingPathExtension] hasSuffix:@"Template"]) {
        self.template = YES;
    }
    return self;
}

- (instancetype)initByReferencingFile:(NSString *)fileName {
    return [self initWithContentsOfFile:fileName];
}

- (instancetype)initWithData:(NSData *)data {
    if (!data || data.length == 0 || !data.bytes) return nil;
    if (_cr_data_is_pdf((const unsigned char *)data.bytes, data.length)) {
        /* a PDF: its page size is the size of the image; a file which does not parse is no image */
        CRPDFBox *box = _CRPDFBoxRetain((const unsigned char *)data.bytes, data.length);
        if (!box) return nil;
        self = [super init];
        if (!self) {
            _CRPDFBoxRelease(box);
            return nil;
        }
        _pdf = box;
        _size = NSMakeSize((CGFloat)box->icon->width, (CGFloat)box->icon->height);
        return self;
    }
    CGImageRef decoded = _crb_image_decode(data.bytes, data.length);
    if (!decoded) return nil;

    self = [super init];
    if (self) {
        _surface = decoded;
        _size = NSMakeSize((CGFloat)CGImageGetWidth(decoded), (CGFloat)CGImageGetHeight(decoded));
    } else {
        CGImageRelease(decoded);
    }
    return self;
}

- (void)dealloc {
    if (_surface) {
        CGImageRelease(_surface);
        _surface = NULL;
    }
    if (_pdfHeld) {
        CGImageRelease(_pdfHeld);
        _pdfHeld = NULL;
    }
    if (_pdf) {
        _CRPDFBoxRelease(_pdf);
        _pdf = NULL;
    }
    if (_handlerIdent) {
        _CRImageCacheDropIdent(_handlerIdent);
        _handlerIdent = 0;
    }
}

/* An image of its own with the same picture: drawing into one, its size and its template flag leave the other alone.
   The parsed PDF is shared, a handler too (with bitmaps of its own in the cache). */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSImage *copy = [[[self class] alloc] init];
    copy->_size = _size;
    copy->_template = _template;
    if (_pdf) copy->_pdf = _CRPDFBoxRetainAgain(_pdf);
    if (_handler) {
        copy->_handler = _handler;
        copy->_handlerFlipped = _handlerFlipped;
        copy->_handlerIdent = _CRImageCacheNewIdent();
    }
    if (_surface) {
        copy->_surface = _CRImageCreateCopy(_surface);
        if (_template) _cr_register_tinted(copy);
    }
    return copy;
}

/* The bitmap of a PDF image at a pixel size (<= 0: twice the size in points), tinted for a template image; with a
   reference of its own. The bitmap of an image drawn by a handler: the handler draws again at that pixel size (<= 0:
   the size in points times the scale of the screen). Any other image: its surface, whatever the size. */
- (CGImageRef)_copySurfaceForPixelWidth:(int)width height:(int)height tint:(NSColor *)tint {
    if (_handler) {
        double scale = _cr_default_image_scale();
        if (width <= 0) width = (int)lround(_size.width * scale);
        if (height <= 0) height = (int)lround(_size.height * scale);
        if (width < 1) width = 1;
        if (height < 1) height = 1;
        return _CRHandlerBitmapCopy(_handlerIdent, _handler, _handlerFlipped, _size, width, height, _template, tint);
    }
    if (!_pdf) return _surface ? CGImageRetain(_surface) : NULL;
    /* the default is exactly twice the size in points, as the 2x PNGs were (no rounding up: the layout of the
       widgets which show the bitmap at its size must not change) */
    if (width <= 0) width = (int)lround(_size.width * CR_PDF_MIN_SCALE);
    if (height <= 0) height = (int)lround(_size.height * CR_PDF_MIN_SCALE);
    if (width < 1) width = 1;
    if (height < 1) height = 1;
    return _CRPDFBitmapCopy(_pdf, width, height, _template, tint);
}

- (CGImageRef)_copySurfaceForDestination:(NSSize)points context:(CGContextRef)c {
    if (!_pdf && !_handler) return _surface ? CGImageRetain(_surface) : NULL;
    /* the pixels of the target per unit of the user space, but at least 2 for a PDF image, as the PNGs were; an image
       drawn by a handler: 1, it is as sharp as the destination */
    double scale = _pdf ? CR_PDF_MIN_SCALE : 1.0;
    if (c) {
        double s = _crb_context_pixel_scale(c);
        if (s > scale) scale = s;
    }
    return [self _copySurfaceForPixelWidth:_cr_pdf_pixels(points.width, scale)
                                    height:_cr_pdf_pixels(points.height, scale)
                                      tint:nil];
}

/* Tests: the bitmap at a pixel size, with a reference of its own; tint nil: the label colour for a template */
CGImageRef _CRImageCopySurface(NSImage *image, int pixelWidth, int pixelHeight, NSColor *tint) {
    return [image _copySurfaceForPixelWidth:pixelWidth height:pixelHeight tint:tint];
}

- (NSSize)size { return _size; }
- (void)setSize:(NSSize)size { _size = size; }

/* Drawing into the image: the program draws in the points of the image, the bitmap has the pixels of the scale it was
   made at (a 2x bitmap for an image of 16 points on a 2x screen), so the drawing is sharp and the size stays in points */
- (void)lockFocus {
    [self lockFocusFlipped:NO];
}

/* Flipped: y points down in the image. A picture of CGContextDrawImage is upside down in it then, as in a flipped view;
   text and -drawInRect: stay upright. */
- (void)lockFocusFlipped:(BOOL)flipped {
    if (!_surface && _size.width > 0 && _size.height > 0) {
        double scale = _cr_default_image_scale();
        int w = (int)(_size.width * scale + 1e-6), h = (int)(_size.height * scale + 1e-6);
        if (w > 0 && h > 0) _surface = _CRImageCreateBlank(w, h);
    }
    if (_surface) {
        CGContextRef c = _crb_image_context(_surface);
        if (c && _size.width > 0 && _size.height > 0) {
            CGContextScaleCTM(c, (double)CGImageGetWidth(_surface) / _size.width,
                              (double)CGImageGetHeight(_surface) / _size.height);
        }
        _CRGraphicsContextPushOwned(c, _size.height, flipped);
    }
}

- (void)unlockFocus {
    _CRGraphicsContextPop();
    if (_surface) {
        if (_template) {
            _CRImageTint(_surface, [NSColor labelColor]);
            _cr_register_tinted(self);
        }
    }
}

- (void)addRepresentation:(id)imageRep {
    (void)imageRep;
}

/* Upright, also in a flipped view: the only one of these methods beside the one which is asked to respect that */
- (void)drawInRect:(NSRect)rect {
    [self _drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 upright:YES];
}

- (void)drawAtPoint:(NSPoint)point
           fromRect:(NSRect)fromRect
          operation:(NSUInteger)op
           fraction:(CGFloat)delta {
    NSSize size = fromRect.size.width == 0 || fromRect.size.height == 0 ? _size : fromRect.size;
    [self drawInRect:NSMakeRect(point.x, point.y, size.width, size.height)
            fromRect:fromRect
           operation:op
            fraction:delta];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta
    respectFlipped:(BOOL)respectContextIsFlipped
             hints:(NSDictionary *)hints {
    (void)hints;
    [self _drawInRect:dstSpacePortionRect fromRect:srcSpacePortionRect operation:op fraction:delta
              upright:respectContextIsFlipped];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta {
    [self _drawInRect:dstSpacePortionRect fromRect:srcSpacePortionRect operation:op fraction:delta upright:NO];
}

/* The top of the picture is at the greatest y of the rectangle (upside down in a flipped view), as in AppKit; upright: at
   the top in a flipped view too */
- (void)_drawInRect:(NSRect)dstSpacePortionRect
           fromRect:(NSRect)srcSpacePortionRect
          operation:(NSUInteger)op
           fraction:(CGFloat)delta
            upright:(BOOL)upright {
    if (!_surface && !_pdf && !_handler) return;
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx) return;
    CGContextRef cg = ctx.CGContext;
    if (!cg) return;
    NSRect into = dstSpacePortionRect, from = srcSpacePortionRect;
    /* the size of an empty source rectangle is that of the image; its origin counts */
    if (from.size.width == 0 || from.size.height == 0) from.size = _size;
    if (!(into.size.width > 0) || !(into.size.height > 0) || !(from.size.width > 0) || !(from.size.height > 0)) return;

    /* The part of the image which the source rectangle covers: what is outside of the image changes nothing, whatever
       the operation. y goes up in the source rectangle. */
    CGFloat scaleX = into.size.width / from.size.width, scaleY = into.size.height / from.size.height;
    BOOL down = upright && CGContextIsFlipped(cg);
    NSRect whole = NSMakeRect(into.origin.x - from.origin.x * scaleX,
                              down ? into.origin.y + (NSMaxY(from) - _size.height) * scaleY
                                   : into.origin.y - from.origin.y * scaleY,
                              _size.width * scaleX, _size.height * scaleY);
    BOOL all = from.origin.x == 0 && from.origin.y == 0 && NSEqualSizes(from.size, _size);
    if (all) {
        whole = into; /* without rounding */
    } else {
        CGFloat left = MAX(NSMinX(into), NSMinX(whole)), right = MIN(NSMaxX(into), NSMaxX(whole));
        CGFloat low = MAX(NSMinY(into), NSMinY(whole)), high = MIN(NSMaxY(into), NSMaxY(whole));
        if (!(right > left) || !(high > low)) return;
        into = NSMakeRect(left, low, right - left, high - low);
    }

    /* A PDF or an image of a handler is drawn at the pixel size of the destination (an icon without geometry draws
       nothing) */
    CGImageRef bitmap = [self _copySurfaceForDestination:whole.size context:cg];
    if (!bitmap) return;
    CGContextSaveGState(cg);
    CGContextSetAlpha(cg, delta); /* in place of the context's alpha, as in AppKit */
    if (!all || op != NSCompositingOperationSourceOver) {
        _crb_composite_image(cg, into, whole, bitmap, upright, op, 1.0);
    } else if (upright) {
        _crb_draw_image(cg, into, bitmap, 1.0);
    } else {
        CGContextDrawImage(cg, into, bitmap);
    }
    CGContextRestoreGState(cg);
    CGImageRelease(bitmap);
}

/* Template pictures that were tinted with the label colour, repainted when the theme changes. The registry does not keep
   them alive. */
static NSHashTable<NSImage *> *g_tintedImages;

static void _cr_register_tinted(NSImage *img) {
    if (!img) return;
    pthread_mutex_lock(&g_imageLock);
    if (!g_tintedImages) {
        g_tintedImages = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory |
                                                           NSPointerFunctionsObjectPointerPersonality];
    }
    [g_tintedImages addObject:img];
    pthread_mutex_unlock(&g_imageLock);
}

- (void)setTemplate:(BOOL)flag {
    _template = flag;
    /* a PDF image and an image drawn by a handler are tinted when their bitmap is made (the tint is part of the cache
       key): nothing to repaint */
    if (flag && !_pdf && !_handler) {
        if (_surface) {
            _CRImageTint(_surface, [NSColor labelColor]);
        }
        _cr_register_tinted(self);
    }
}

void _CRRetintTemplateImages(void) {
    NSColor *label = [NSColor labelColor];
    pthread_mutex_lock(&g_imageLock);
    NSArray<NSImage *> *images = g_tintedImages.allObjects;
    pthread_mutex_unlock(&g_imageLock);
    for (NSImage *img in images) {
        _CRImageTint(img->_surface, label);
    }
    /* a handler may have drawn in the colours of the theme, also without a template */
    _CRImageCacheDropHandlerBitmaps();
}

/* The picture files of the program, found in the resource directories: "name.pdf" first (drawn from its vectors at
   the size it is wanted at, the size in points is the page size), then the PNGs "name@2x.png" (twice the pixels of
   the size in points) or "name.png". A name may carry ".pdf" or ".png", as AppKit allows no extension for some. */
static NSImage *_cr_load_named_image(NSString *name) {
    NSString *base = name;
    if ([base hasSuffix:@".pdf"] || [base hasSuffix:@".png"]) base = [base substringToIndex:base.length - 4];
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *pdfPath = [bundle pathForResource:base ofType:@"pdf"];
    if (pdfPath) {
        NSImage *pdf = [[NSImage alloc] initWithContentsOfFile:pdfPath];
        if (pdf) {
            if ([base hasSuffix:@"Template"]) pdf.template = YES;
            return pdf;
        }
        /* a PDF which does not parse: the PNG of the same name, if there is one, else nothing */
    }
    NSString *path = [bundle pathForResource:[base stringByAppendingString:@"@2x"] ofType:@"png"];
    CGFloat scale = 2.0;
    if (!path) {
        path = [bundle pathForResource:base ofType:@"png"];
        scale = 1.0;
    }
    if (!path) return nil;
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
    if (!img) return nil;
    img.size = NSMakeSize(img.size.width / scale, img.size.height / scale);
    if ([base hasSuffix:@"Template"]) {
        img.template = YES;
    }
    return img;
}

/* The images by name; g_imageLock is held */
static NSMutableDictionary<NSString *, NSImage *> *_cr_image_cache(void) {
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    return cache;
}

static NSImage *_cr_cached_image(NSString *name) {
    pthread_mutex_lock(&g_imageLock);
    NSImage *image = _cr_image_cache()[name];
    pthread_mutex_unlock(&g_imageLock);
    return image;
}

/* Keeps the image under the name, unless another thread was first: the one which is kept. The images are loaded
   without the lock, which they take themselves. */
static NSImage *_cr_cache_image(NSString *name, NSImage *image) {
    if (!image) return nil;
    pthread_mutex_lock(&g_imageLock);
    NSImage *first = _cr_image_cache()[name];
    if (!first) _cr_image_cache()[name] = first = image;
    pthread_mutex_unlock(&g_imageLock);
    return first;
}

+ (NSImage *)imageWithSystemSymbolName:(NSString *)name
              accessibilityDescription:(NSString *)description {
    (void)description;
    if (!name || name.length == 0) return nil;
    return _CRPlaceholderImage(); /* there are no symbols */
}

+ (NSImage *)imageNamed:(NSString *)name {
    if (!name || name.length == 0) return nil;
    NSImage *image = _cr_cached_image(name) ?: _cr_cache_image(name, _cr_load_named_image(name));
    if (image) return image;
    if ([name isEqualToString:NSImageNameFolder]) return [self _genericFolderIcon];
    /* (not kept under the name: the program may still name the directory which has the file) */
    return _CRPlaceholderImage();
}

void _CRDrawIcon(CGContextRef c, NSString *name, CGPoint center, CGFloat size, NSColor *color) {
    if (!c || !(size > 0)) return;
    NSImage *image = [NSImage imageNamed:name];
    double scale = _crb_context_pixel_scale(c);
    if (!(scale > 0)) scale = 1;
    int pixels = _cr_pdf_pixels(size, scale);
    CGImageRef bitmap = [image _copySurfaceForPixelWidth:pixels height:pixels tint:color];
    if (!bitmap) return;
    CGFloat side = pixels / scale;
    CGRect rect = CGRectMake(round((center.x - side / 2) * scale) / scale, round((center.y - side / 2) * scale) / scale,
                             side, side);
    CGContextSaveGState(c);
    CGContextSetAlpha(c, color.alphaComponent); /* (the tint has none) */
    _crb_draw_image(c, rect, bitmap, 1.0);
    CGContextRestoreGState(c);
    CGImageRelease(bitmap);
}

- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints {
    (void)referenceContext;
    (void)hints;
    if (!_pdf && !_handler) return _surface;
    /* The bitmap of a PDF image: at the size of the proposed rectangle times 2 when there is one, else at twice the
       size in points, as the 2x PNGs of the old path were. An image drawn by a handler: times the scale of the screen
       (at least 1). The image keeps the last one it returned alive, and each lives at least as long as the current
       autorelease pool, as in AppKit: another size, asked for meanwhile, does not free it. */
    int w = 0, h = 0;
    double scale = _pdf ? CR_PDF_MIN_SCALE : _cr_default_image_scale();
    if (proposedDestRect && proposedDestRect->size.width > 0 && proposedDestRect->size.height > 0) {
        w = (int)lround(proposedDestRect->size.width * scale);
        h = (int)lround(proposedDestRect->size.height * scale);
    }
    CGImageRef bitmap = [self _copySurfaceForPixelWidth:w height:h tint:nil];
    pthread_mutex_lock(&g_imageLock);
    CGImageRef previous = _pdfHeld;
    _pdfHeld = CGImageRetain(bitmap);
    pthread_mutex_unlock(&g_imageLock);
    if (previous) CGImageRelease(previous);
    return [_CRHeldBitmap bitmapInPool:bitmap];
}

+ (NSImage *)imageWithSize:(NSSize)size
                   flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
            drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler {
    int w = (int)size.width;
    int h = (int)size.height;
    if (w <= 0 || h <= 0) return nil;
    NSImage *img = [[NSImage alloc] init];
    img->_size = NSMakeSize((CGFloat)w, (CGFloat)h);
    if (drawingHandler) {
        /* The handler is kept and draws when a bitmap is wanted, at the pixel size of the destination: sharp at any
           scale (the bitmaps are in the image cache with those of the PDF images) */
        img->_handler = [drawingHandler copy];
        img->_handlerFlipped = drawingHandlerShouldBeCalledWithFlippedContext;
        img->_handlerIdent = _CRImageCacheNewIdent();
    } else {
        img->_surface = _CRImageCreateBlank(w, h);
    }
    return img;
}

@end
