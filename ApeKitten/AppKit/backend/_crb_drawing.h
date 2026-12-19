/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_drawing.h: what the shared drawing code asks of the backend beyond the CG* functions of CoreGraphics.h (which
 * the backend implements as well).
 */
#ifndef APEKITTEN_CRB_DRAWING_H
#define APEKITTEN_CRB_DRAWING_H

#import <CoreGraphics/CoreGraphics.h>

/* Fill (nonzero winding) or stroke the current path, which is then consumed, with a colour of its own (red, green,
   blue, alpha): the fill and stroke colours and the global alpha of the graphics state have no part in it. */
extern void _crb_fill_path(CGContextRef c, const CGFloat rgba[_Nonnull 4]);
extern void _crb_stroke_path(CGContextRef c, const CGFloat rgba[_Nonnull 4]);

/* CGContextDrawImage with the opacity of the picture */
extern void _crb_draw_image(CGContextRef c, CGRect rect, CGImageRef image, CGFloat alpha);

/* The blurred silhouette of the rounded rectangle from (0, 0) to size (a shadow) */
extern void _crb_fill_blurred_rounded_rect(CGContextRef c, CGSize size, CGFloat cornerRadius, CGFloat blurRadius,
                                           const CGFloat rgba[_Nonnull 4]);

/* Implemented by the shared code: makes the current path that of a rectangle from (0, 0) with rounded corners */
extern void _CRContextAddRoundedRect(CGContextRef c, CGFloat width, CGFloat height, CGFloat radius);

#endif /* APEKITTEN_CRB_DRAWING_H */
