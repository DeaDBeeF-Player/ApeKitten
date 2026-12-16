#import <CoreGraphics/CoreGraphics.h>
#import <cairo.h>

typedef struct {
    CGContextRef ctx;
    int depth;
    CGRect rect;
    CGImageRef mask;
} _CRCGMaskEntry;

#define CR_CG_MAX_MASKS 16
static __thread _CRCGMaskEntry g_cgMasks[CR_CG_MAX_MASKS];
static __thread int g_cgMaskCount = 0;
static __thread int g_cgStateDepth = 0;

void CGContextSaveGState(CGContextRef c) {
    if (!c) return;
    g_cgStateDepth++;
    cairo_save(c);
}

void CGContextRestoreGState(CGContextRef c) {
    if (!c) return;
    while (g_cgMaskCount > 0 &&
           g_cgMasks[g_cgMaskCount - 1].ctx == c &&
           g_cgMasks[g_cgMaskCount - 1].depth == g_cgStateDepth) {
        _CRCGMaskEntry entry = g_cgMasks[--g_cgMaskCount];
        cairo_pattern_t *groupPat = cairo_pop_group(c);
        if (groupPat && entry.mask) {
            double imgW = (double)cairo_image_surface_get_width(entry.mask);
            double imgH = (double)cairo_image_surface_get_height(entry.mask);
            if (imgW > 0.0 && imgH > 0.0 && entry.rect.size.width > 0.0 && entry.rect.size.height > 0.0) {
                cairo_save(c);
                cairo_set_source(c, groupPat);
                cairo_translate(c, entry.rect.origin.x, entry.rect.origin.y + entry.rect.size.height);
                cairo_scale(c, entry.rect.size.width / imgW, -entry.rect.size.height / imgH);
                cairo_mask_surface(c, entry.mask, 0.0, 0.0);
                cairo_restore(c);
            }
            cairo_surface_destroy(entry.mask);
        }
        if (groupPat) {
            cairo_pattern_destroy(groupPat);
        }
    }
    cairo_restore(c);
    if (g_cgStateDepth > 0) g_cgStateDepth--;
}

void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty) {
    if (c) cairo_translate(c, tx, ty);
}

void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy) {
    if (c) cairo_scale(c, sx, sy);
}

void CGContextClipToRect(CGContextRef c, CGRect rect) {
    if (!c) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_clip(c);
}

void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask) {
    if (!c || !mask) return;
    if (g_cgMaskCount < CR_CG_MAX_MASKS) {
        cairo_push_group(c);
        _CRCGMaskEntry *e = &g_cgMasks[g_cgMaskCount++];
        e->ctx = c;
        e->depth = g_cgStateDepth;
        e->rect = rect;
        e->mask = cairo_surface_reference(mask);
    }
}

void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    if (c) cairo_set_source_rgba(c, red, green, blue, alpha);
}

void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    if (c) cairo_set_source_rgba(c, red, green, blue, alpha);
}

void CGContextSetLineWidth(CGContextRef c, CGFloat width) {
    if (c) cairo_set_line_width(c, width);
}

void CGContextFillRect(CGContextRef c, CGRect rect) {
    if (!c) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_fill(c);
}

void CGContextStrokeRect(CGContextRef c, CGRect rect) {
    if (!c) return;
    cairo_rectangle(c, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_stroke(c);
}

void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y) {
    if (c) cairo_move_to(c, x, y);
}

void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y) {
    if (c) cairo_line_to(c, x, y);
}

void CGContextStrokePath(CGContextRef c) {
    if (c) cairo_stroke(c);
}

void CGContextFillPath(CGContextRef c) {
    if (c) cairo_fill(c);
}

void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image) {
    if (!c || !image) return;
    double imgW = (double)cairo_image_surface_get_width(image);
    double imgH = (double)cairo_image_surface_get_height(image);
    if (imgW <= 0.0 || imgH <= 0.0 || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;

    cairo_save(c);
    cairo_matrix_t m;
    cairo_get_matrix(c, &m);
    if (m.yy > 0.0) {
        /* A flipped context (Y down): the image is already upright when drawn top-down, as NSImage does it */
        cairo_translate(c, rect.origin.x, rect.origin.y);
        cairo_scale(c, rect.size.width / imgW, rect.size.height / imgH);
    } else {
        cairo_translate(c, rect.origin.x, rect.origin.y + rect.size.height);
        cairo_scale(c, rect.size.width / imgW, -rect.size.height / imgH);
    }
    cairo_set_source_surface(c, image, 0.0, 0.0);
    cairo_paint(c);
    cairo_restore(c);
}

size_t CGImageGetWidth(CGImageRef image) {
    return image ? (size_t)cairo_image_surface_get_width(image) : 0;
}

size_t CGImageGetHeight(CGImageRef image) {
    return image ? (size_t)cairo_image_surface_get_height(image) : 0;
}

CGImageRef CGImageRetain(CGImageRef image) {
    return image ? cairo_surface_reference(image) : NULL;
}

void CGImageRelease(CGImageRef image) {
    if (image) cairo_surface_destroy(image);
}
