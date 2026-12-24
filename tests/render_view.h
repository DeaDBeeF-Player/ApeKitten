/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a view draws, as pixels, for the tests which check that the text, the arrows and the selection are on the
 * screen and not only in the model: the view (with the views in it) is rendered into an image, on Windows through the
 * painting of the peers, on GTK through the widget's snapshot. Not for macOS (the tests which use it run on the two
 * backends).
 */
#ifndef APEKITTEN_TEST_RENDER_VIEW_H
#define APEKITTEN_TEST_RENDER_VIEW_H

#import <Cocoa/Cocoa.h>
#include <stdlib.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/backend/_crb_drawing.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#undef interface
#else
#include "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

#ifndef _WIN32
static inline gboolean render_theme_wait_over(gpointer over) {
    *(gboolean *)over = TRUE;
    return G_SOURCE_REMOVE;
}
#endif

/* Brings the program up and puts it in the state the tests of colours expect, so that such a test does not depend on
   an earlier suite for that: NSApp exists (without it NSApp.appearance and NSApp.mainMenu go nowhere, and on GTK
   there is no GtkSettings yet) and, on GTK, the theme is GTK's own Adwaita, which has a dark variant (the machine's
   setting may name a theme that is not installed, the Docker image says Yaru, and the colours are then others). The
   appearance is the system's again. The library takes over the colours of another theme a moment after the setting
   has changed (120 ms), so the first test which changes it waits for that: otherwise the colours change in the middle
   of the test, between the colour it asked for and the drawing it looks at. */
static inline void render_prepare_colours(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = nil;
#ifndef _WIN32
    GtkSettings *settings = gtk_settings_get_default();
    gchar *name = NULL;
    g_object_get(settings, "gtk-theme-name", &name, NULL);
    if (!name || strcmp(name, "Adwaita") != 0) {
        g_object_set(settings, "gtk-theme-name", "Adwaita", NULL);
        /* a timer set after the library's own, and longer: that one has run when this one does */
        gboolean over = FALSE;
        g_timeout_add(200, render_theme_wait_over, &over);
        while (!over) g_main_context_iteration(NULL, TRUE);
    }
    g_free(name);
#endif
}

/* Makes the window the key window, which a selection needs to be drawn in the accent colour (a table whose window is
   not key shows it grey). On GTK the container has no window manager to give the focus, so the focus is a synthetic
   one (the tests passed in a full run only because an earlier test had left such a focus on some window). */
static inline void render_make_key(NSWindow *window) {
    [window makeKeyAndOrderFront:nil];
#ifndef _WIN32
    _cr_gtk_test_window_focus_change([window _gtkWindowWidget], TRUE);
#endif
}

/* The pixels as 0xRRGGBB, the first row at the top */
typedef struct {
    int width, height;
    unsigned *pixels;
} CRRender;

static inline unsigned render_pixel(CRRender r, int x, int y) {
    if (x < 0 || y < 0 || x >= r.width || y >= r.height) return 0;
    return r.pixels[(size_t)y * (size_t)r.width + (size_t)x];
}

static inline void render_free(CRRender r) {
    free(r.pixels);
}

#ifdef _WIN32

/* A view and what is in it (the content of a scroll view as scrolled); with `clip` (in pixels from the top left of the
   view) only that part is exposed to the painting, as when the toolkit paints a part of the window */
static inline CRRender render_view_clipped(NSView *view, BOOL hasClip, NSRect clip) {
    CRRender r = { 0, 0, NULL };
    _CRWin32View *peer = _cr_win32_view([view _peer]);
    if (!peer) return r;
    r.width = peer->width;
    r.height = peer->height;
    if (r.width <= 0 || r.height <= 0) return r;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    unsigned *buffer = calloc((size_t)r.width * (size_t)r.height, 4);
    CGContextRef context = CGBitmapContextCreate(buffer, (size_t)r.width, (size_t)r.height, 8, (size_t)r.width * 4,
                                                 space, kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(space);
    /* white behind the view, as the window is */
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillRect(context, CGRectMake(0, 0, r.width, r.height));
    /* the peers paint with the origin at the top left */
    CGContextTranslateCTM(context, 0, r.height);
    CGContextScaleCTM(context, 1, -1);
    _crb_set_flipped(context, YES);
    CGContextTranslateCTM(context, -peer->x, -peer->y);
    if (hasClip) CGContextClipToRect(context, CGRectMake(peer->x + clip.origin.x, peer->y + clip.origin.y, clip.size.width, clip.size.height));
    _cr_win32_view_paint(peer, context, NSMakeRect(peer->x, peer->y, r.width, r.height));
    CGContextRelease(context);
    for (size_t i = 0; i < (size_t)r.width * (size_t)r.height; i++) buffer[i] &= 0xffffff;
    r.pixels = buffer;
    return r;
}

static inline CRRender render_view(NSView *view) {
    return render_view_clipped(view, NO, NSZeroRect);
}

#else

/* A widget (with its children) on white; for the tests which build the GTK widgets without a view of their own */
static inline CRRender render_gtk_widget_clipped(GtkWidget *w, BOOL hasClip, NSRect clip) {
    CRRender r = { 0, 0, NULL };
    if (!w) return r;
#if CR_GTK == 3
    /* The layout which is still to be done comes first, as in a frame of the window: GTK draws nothing of a widget that
       waits for its place, and complains */
    GtkWidget *top = gtk_widget_get_toplevel(w);
    if (GTK_IS_WINDOW(top)) gtk_container_check_resize(GTK_CONTAINER(top));
#endif
    _cr_gtk_test_size(w, &r.width, &r.height);
    if (r.width <= 0 || r.height <= 0) return r;
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, r.width, r.height);
    cairo_t *cr = cairo_create(surface);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    /* (GTK 4 records the widget's drawing first and only then draws it through the clip: the view's drawing never
       sees it, a test of the clip is for GTK 3 and Windows) */
    if (hasClip) {
        cairo_rectangle(cr, clip.origin.x, clip.origin.y, clip.size.width, clip.size.height);
        cairo_clip(cr);
    }
#if CR_GTK == 3
    gtk_widget_draw(w, cr);
#else
    GdkPaintable *paintable = gtk_widget_paintable_new(w);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot, r.width, r.height);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    if (node) {
        gsk_render_node_draw(node, cr);
        gsk_render_node_unref(node);
    }
    g_object_unref(paintable);
#endif
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    r.pixels = calloc((size_t)r.width * (size_t)r.height, sizeof(unsigned));
    const unsigned char *data = cairo_image_surface_get_data(surface);
    int stride = cairo_image_surface_get_stride(surface);
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            r.pixels[(size_t)y * (size_t)r.width + (size_t)x] = *(const unsigned *)(data + y * stride + x * 4) & 0xffffff;
        }
    }
    cairo_surface_destroy(surface);
    return r;
}

static inline CRRender render_gtk_widget(GtkWidget *w) {
    return render_gtk_widget_clipped(w, NO, NSZeroRect);
}

static inline CRRender render_view_clipped(NSView *view, BOOL hasClip, NSRect clip) {
    return render_gtk_widget_clipped([view _gtkWidget], hasClip, clip);
}

static inline CRRender render_view(NSView *view) {
    return render_view_clipped(view, NO, NSZeroRect);
}

#endif

/* The rectangle of pixels in the render of `root` which `rect` of `view` covers */
static inline NSRect render_rect_of(NSView *root, NSView *view, NSRect rect) {
    NSRect inRoot = [view convertRect:rect toView:root];
    CGFloat top = root.isFlipped ? inRoot.origin.y : root.bounds.size.height - NSMaxY(inRoot);
    return NSMakeRect(inRoot.origin.x, top, inRoot.size.width, inRoot.size.height);
}

static inline int render_colour_distance(unsigned a, unsigned b) {
    return abs((int)((a >> 16) & 255) - (int)((b >> 16) & 255)) + abs((int)((a >> 8) & 255) - (int)((b >> 8) & 255)) +
           abs((int)(a & 255) - (int)(b & 255));
}

/* How many pixels of the rectangle differ from the colour of its first pixel by more than a little: ink on a
   background */
static inline int render_ink(CRRender r, NSRect rect) {
    int x0 = (int)rect.origin.x, y0 = (int)rect.origin.y, x1 = (int)NSMaxX(rect), y1 = (int)NSMaxY(rect);
    unsigned background = render_pixel(r, x0, y0);
    int count = 0;
    for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
            if (render_colour_distance(render_pixel(r, x, y), background) > 90) count++;
        }
    }
    return count;
}

/* The pixel of the rectangle which is the furthest from the colour of its first pixel (the colour of the text) */
static inline unsigned render_strongest_ink(CRRender r, NSRect rect) {
    int x0 = (int)rect.origin.x, y0 = (int)rect.origin.y, x1 = (int)NSMaxX(rect), y1 = (int)NSMaxY(rect);
    unsigned background = render_pixel(r, x0, y0), best = background;
    int bestDistance = 0;
    for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
            unsigned p = render_pixel(r, x, y);
            int d = render_colour_distance(p, background);
            if (d > bestDistance) {
                bestDistance = d;
                best = p;
            }
        }
    }
    return best;
}

static inline double render_luminance(unsigned p) {
    return (0.299 * ((p >> 16) & 255) + 0.587 * ((p >> 8) & 255) + 0.114 * (p & 255)) / 255.0;
}

/* The leftmost x of such ink, or -1 */
static inline int render_first_ink_x(CRRender r, NSRect rect) {
    int x0 = (int)rect.origin.x, y0 = (int)rect.origin.y, x1 = (int)NSMaxX(rect), y1 = (int)NSMaxY(rect);
    unsigned background = render_pixel(r, x0, y0);
    for (int x = x0; x < x1; x++) {
        for (int y = y0; y < y1; y++) {
            if (render_colour_distance(render_pixel(r, x, y), background) > 90) return x;
        }
    }
    return -1;
}

#endif /* APEKITTEN_TEST_RENDER_VIEW_H */
