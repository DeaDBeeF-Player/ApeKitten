/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * pdficon_cg: replays a pdficon_t (see pdficon.h) through the ApeKitten CoreGraphics layer. It calls only CG*
 * functions (no Cairo, no GTK) and depends on CoreGraphics.h and pdficon.h only.
 *
 * Geometry: the icon (its page of icon->width x icon->height points, y up) is scaled to fill the destination
 * rectangle exactly: x and y are scaled separately (sx = dest.width / width, sy = dest.height / height), so the
 * aspect ratio is not preserved, like -[NSImage drawInRect:]. The page is drawn upright: in a context whose y axis
 * points down (CGContextIsFlipped) the page is flipped (y' = dest.y + (height - y) * sy), in one whose y axis points
 * up it is not. A stroke is scaled like the geometry, as CoreGraphics does it: the pen is stretched by the same
 * non-uniform scale (an elliptical pen: a line of width w is w * sx wide across x and w * sy across y), and dash
 * lengths and phases are in the stretched space too. For uniform scaling this is the plain scale. A stroke of width 0
 * is drawn one user unit wide, and does not stretch.
 *
 * Clips: each path is clipped by the intersection of its clip chain (the clip and its parents, oldest first); the
 * clip state is kept from path to path while the clip index stays the same. A clip without segments clips
 * everything. The state of the context (clip, colours, line attributes) is saved on entry and restored on return.
 */
#ifndef PDFICON_CG_H
#define PDFICON_CG_H

#import <CoreGraphics/CoreGraphics.h>

#include "pdficon.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    /* 0: draw with the colours of the icon. Nonzero (a template image): every path is painted in tint_rgba, whose
       alpha is multiplied with the alpha of the path, which gives the same result as tinting the alpha mask of a
       template image. */
    int template_mode;
    double tint_rgba[4];    /* red, green, blue, alpha, 0..1; used when template_mode is set */
} pdficon_cg_options;

/* Draws the whole icon scaled to dest (in the user space of ctx). opts may be NULL: the colours of the icon. */
void pdficon_cg_draw(CGContextRef ctx, const pdficon_t *icon, CGRect dest, const pdficon_cg_options *opts);

/* Renders the icon into a new pixel_w x pixel_h image (a CGImageRef the caller releases with CGImageRelease), exactly
   that many pixels, ARGB32 with premultiplied alpha as the images of NSImage are, transparent where nothing is drawn.
   template_mode 0: the colours of the icon. Nonzero: every path painted black with its alpha (the alpha mask of a
   template image, which NSImage tints with _cr_tint_surface). Returns NULL for a NULL icon or a size outside
   1..32767. */
CGImageRef pdficon_cg_render_bitmap(const pdficon_t *icon, int pixel_w, int pixel_h, int template_mode);

#ifdef __cplusplus
}
#endif

#endif
