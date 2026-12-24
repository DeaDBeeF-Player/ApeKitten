/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Pictures on GTK, the same for both versions: decoding with GdkPixbuf and the pixels of a CGImage (a cairo image
   surface), for backend/_crb_image.h; and the GtkImage widgets which show an NSImage in buttons, menus, ... */

#import "_cr_cg_gtk.h"
#import "_cr_internal_gtk.h"
#import "../backend/_crb_image.h"
#import <gdk-pixbuf/gdk-pixbuf.h>
#import <math.h>
#import <string.h>

static cairo_surface_t *_cr_pixbuf_to_cairo_surface(GdkPixbuf *pb) {
    int w = gdk_pixbuf_get_width(pb);
    int h = gdk_pixbuf_get_height(pb);
    int nchan = gdk_pixbuf_get_n_channels(pb);
    int rowstride = gdk_pixbuf_get_rowstride(pb);
    const guchar *pixels = gdk_pixbuf_get_pixels(pb);

    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    unsigned char *dst = cairo_image_surface_get_data(surf);
    int dstStride = cairo_image_surface_get_stride(surf);

    for (int y = 0; y < h; y++) {
        const guchar *srcRow = pixels + y * rowstride;
        uint32_t *dstRow = (uint32_t *)(dst + y * dstStride);
        for (int x = 0; x < w; x++) {
            unsigned int r = srcRow[x * nchan + 0];
            unsigned int g = srcRow[x * nchan + 1];
            unsigned int b = srcRow[x * nchan + 2];
            unsigned int a = (nchan >= 4) ? srcRow[x * nchan + 3] : 255U;
            /* Cairo ARGB32 uses premultiplied alpha */
            r = (r * a + 127U) / 255U;
            g = (g * a + 127U) / 255U;
            b = (b * a + 127U) / 255U;
            dstRow[x] = (a << 24) | (r << 16) | (g << 8) | b;
        }
    }
    cairo_surface_mark_dirty(surf);
    return surf;
}

CGImageRef _crb_image_decode(const void *bytes, size_t length) {
    GdkPixbufLoader *loader = gdk_pixbuf_loader_new();
    if (!loader) return NULL;

    GError *err = NULL;
    gboolean ok = gdk_pixbuf_loader_write(loader, (const guchar *)bytes, (gsize)length, &err);
    if (err) { g_error_free(err); err = NULL; }
    gboolean closed = gdk_pixbuf_loader_close(loader, &err);
    if (err) { g_error_free(err); err = NULL; }

    GdkPixbuf *pb = (ok && closed) ? gdk_pixbuf_loader_get_pixbuf(loader) : NULL;
    cairo_surface_t *surf = pb ? _cr_pixbuf_to_cairo_surface(pb) : NULL;
    g_object_unref(loader);
    return surf;
}

CGContextRef _crb_image_context(CGImageRef image) {
    return image ? cairo_create(image) : NULL;
}

BOOL _crb_image_lock_pixels(CGImageRef image, unsigned char **pixels, size_t *stride) {
    if (!image || cairo_surface_get_type(image) != CAIRO_SURFACE_TYPE_IMAGE) return NO;
    cairo_surface_flush(image);
    *pixels = cairo_image_surface_get_data(image);
    *stride = (size_t)cairo_image_surface_get_stride(image);
    return *pixels != NULL;
}

void _crb_image_unlock_pixels(CGImageRef image, BOOL changed) {
    if (changed) cairo_surface_mark_dirty(image);
}

double _crb_context_pixel_scale(CGContextRef c) {
    cairo_matrix_t m;
    cairo_get_matrix(c, &m);
    double det = m.xx * m.yy - m.xy * m.yx;
    double s = sqrt(det < 0 ? -det : det);
    double dsx, dsy;
    _cr_cg_get_device_scale(c, &dsx, &dsy);
    return s * (dsx > dsy ? dsx : dsy);
}

/* --- Widgets which show an NSImage --- */

/* A widget with the picture of an NSImage (cairo ARGB32 surface), or NULL: a GtkImage; without a size also a GtkPicture. */
GtkWidget *_cr_image_widget_for_nsimage(NSImage *image, int pixelSize) {
    if (!image) return NULL;
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!surf || cairo_surface_get_type(surf) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    const unsigned char *data = cairo_image_surface_get_data(surf);
    if (w <= 0 || h <= 0 || !data) return NULL;
    GBytes *bytes = g_bytes_new(data, (gsize)stride * (gsize)h);
    /* Without a size of its own the picture is shown at the size of the NSImage in points (a 16 pt picture with 32
       pixels of data is 16 wide); GTK 4 ignores this argument */
    int fitSize = pixelSize, across = 0, down = 0;
    if (fitSize <= 0) {
        NSSize points = image.size;
        across = (int)(points.width + 0.5);
        down = (int)(points.height + 0.5);
        fitSize = MAX(across, down);
    }
    GtkWidget *img = _cr_gtk_image_new_from_bgra(bytes, w, h, (gsize)stride, fitSize);
    g_bytes_unref(bytes);
    if (pixelSize > 0) {
        gtk_image_set_pixel_size(GTK_IMAGE(img), pixelSize);
    }
#if CR_GTK == 4
    else if (across > 0 && down > 0) {
        /* A GtkImage of GTK 4 is an icon: a square of 16 points, unless it is told another one */
        if (across == down) {
            gtk_image_set_pixel_size(GTK_IMAGE(img), across);
            return img;
        }
        /* and one which is not square would ask for a square of its longer side: a GtkPicture has two sides */
        GtkSnapshot *snapshot = gtk_snapshot_new();
        gdk_paintable_snapshot(gtk_image_get_paintable(GTK_IMAGE(img)), GDK_SNAPSHOT(snapshot), across, down);
        GdkPaintable *paintable = gtk_snapshot_free_to_paintable(snapshot, &GRAPHENE_SIZE_INIT((float)across, (float)down));
        g_object_unref(g_object_ref_sink(img));
        img = gtk_picture_new_for_paintable(paintable);
        g_object_unref(paintable);
        gtk_picture_set_content_fit(GTK_PICTURE(img), GTK_CONTENT_FIT_SCALE_DOWN);
        gtk_widget_set_halign(img, GTK_ALIGN_CENTER);
        gtk_widget_set_valign(img, GTK_ALIGN_CENTER);
        _cr_gtk_add_class(img, "cr-points-picture");
    }
#endif
    return img;
}

/* Like the above, but tinted (a template takes `tint`) and, with `trim`, cut to the visible part of the picture and
   scaled to `size` points on its longer side. Without `trim` the whole picture is shown at its size in points. */
GtkWidget *_cr_trimmed_image_widget_for_nsimage(NSImage *image, int size, NSColor *tint, BOOL trim) {
    if (!image) return NULL;
    if (!trim) {
        NSSize points = image.size;
        size = (int)((points.width > points.height ? points.width : points.height) + 0.5);
    }
    if (!tint && image.isTemplate) tint = [NSColor labelColor]; /* a template takes the text colour of the theme */
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!surf || cairo_surface_get_type(surf) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    const unsigned char *data = cairo_image_surface_get_data(surf);
    if (w <= 0 || h <= 0 || !data) return NULL;
    int x0 = w, y0 = h, x1 = -1, y1 = -1;
    for (int y = 0; y < h; y++) {
        const unsigned char *row = data + (size_t)y * stride;
        for (int x = 0; x < w; x++) {
            if (row[x * 4 + 3] > 8) {
                if (x < x0) x0 = x;
                if (x > x1) x1 = x;
                if (y < y0) y0 = y;
                if (y > y1) y1 = y;
            }
        }
    }
    if (!trim) { x0 = 0; y0 = 0; x1 = w - 1; y1 = h - 1; } /* the whole picture, its padding included, as AppKit shows it */
    if (x1 < x0 || y1 < y0) return _cr_image_widget_for_nsimage(image, size);
    int cw = x1 - x0 + 1, ch = y1 - y0 + 1;
    GBytes *bytes = g_bytes_new(data + (size_t)y0 * stride + (size_t)x0 * 4, (gsize)stride * (gsize)ch - (size_t)x0 * 4);
    if (tint) {
        /* The pictures are templates (one colour, alpha is the shape): repaint them in the colour, premultiplied */
        gsize len = 0;
        const unsigned char *src = g_bytes_get_data(bytes, &len);
        unsigned char *copy = g_malloc(len);
        memcpy(copy, src, len);
        CGFloat tr = 0, tg = 0, tb = 0, ta = 1;
        [tint getRed:&tr green:&tg blue:&tb alpha:&ta];
        for (int y = 0; y < ch; y++) {
            unsigned char *row = copy + (size_t)y * stride;
            for (int x = 0; x < cw; x++) {
                unsigned char *p = row + x * 4;
                double a = p[3] / 255.0 * ta;
                p[0] = (unsigned char)(tb * a * 255.0 + 0.5);
                p[1] = (unsigned char)(tg * a * 255.0 + 0.5);
                p[2] = (unsigned char)(tr * a * 255.0 + 0.5);
                p[3] = (unsigned char)(a * 255.0 + 0.5); /* (the tint's own opacity too) */
            }
        }
        g_bytes_unref(bytes);
        bytes = g_bytes_new_take(copy, len);
    }
    GtkWidget *img = _cr_gtk_image_new_from_bgra(bytes, cw, ch, (gsize)stride, size);
    g_bytes_unref(bytes);
    /* The paintable is as wide as it is tall at most: a size request that keeps the longer side at `size` */
    int longer = cw > ch ? cw : ch;
    if (!trim) {
        NSSize points = image.size; /* its size in points, whatever the pixels */
        gtk_widget_set_size_request(img, (int)(points.width + 0.5), (int)(points.height + 0.5));
    } else {
        gtk_widget_set_size_request(img, cw * size / longer, size); /* the same height for all: labels line up */
    }
    gtk_widget_set_halign(img, GTK_ALIGN_CENTER);
    return img;
}
