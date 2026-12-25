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
#import "_crb_textflags.h"

/* The CRContextText* flags of the graphics state of the context (0: text is smoothed as the system says) */
extern int _crb_context_text_flags(CGContextRef _Nullable c);

/* Makes a picture which repeats in both directions the fill or the stroke colour of the graphics state, in place of the one of
   CGContextSetRGBFillColor or CGContextSetRGBStrokeColor, which takes its place again. The state keeps the picture; NULL is a
   colour with which nothing is painted. `place` as for _crb_paint_path_pattern. */
extern void _crb_set_pattern(CGContextRef _Nullable c, BOOL stroke, CGImageRef _Nullable tile, CGAffineTransform place);

/* Fill (by the nonzero winding rule) or stroke the current path, which is then consumed, with a colour of its own (red,
   green, blue, alpha): the fill and stroke colours of the graphics state have no part in it and stay. As with the CG*
   functions, nothing happens for a NULL context (or picture). */
extern void _crb_fill_path(CGContextRef _Nullable c, const CGFloat rgba[_Nonnull 4]);
extern void _crb_stroke_path(CGContextRef _Nullable c, const CGFloat rgba[_Nonnull 4]);
/* The same with a picture which repeats in both directions, with an opacity which is multiplied with the context's alpha.
   `place` leads from the pixels of the picture, the first row at y = 0, to the space of _crb_get_ctm: the pattern lies
   there, whatever the transform is now. */
extern void _crb_paint_path_pattern(CGContextRef _Nullable c, BOOL stroke, BOOL evenOdd, CGImageRef _Nullable tile,
                                    CGAffineTransform place, CGFloat alpha);

/* Lines are one device pixel wide, whatever the transform and the scale of the window, until CGContextSetLineWidth: the
   line width 0 of NSBezierPath (with CoreGraphics' own width of 0 nothing is drawn). A part of the graphics state. */
extern void _crb_set_hairline(CGContextRef _Nullable c);

/* Says which way y points in the space which the drawing starts with: down (flipped) or up. A part of the graphics state.
   Text and the pictures of _crb_draw_image are drawn upright in that space, and turn and mirror with every transform after
   that, as in AppKit. CGContextIsFlipped answers it; without this call it goes by the sign of the y scale at the time. */
extern void _crb_set_flipped(CGContextRef _Nullable c, BOOL flipped);

/* The whole current transform, in the backend's own device space: only for putting back what was read before */
extern CGAffineTransform _crb_get_ctm(CGContextRef _Nullable c);
extern void _crb_set_ctm(CGContextRef _Nullable c, CGAffineTransform ctm);

/* The alpha of CGContextSetAlpha, which every backend applies to all it paints, text included */
extern CGFloat _crb_context_alpha(CGContextRef _Nullable c);

/* What is drawn between the two calls is one picture, which the end call paints with the opacity (multiplied with the
   context's alpha, which is 1 inside of the group): what overlaps in it does not show through. The graphics state is saved
   by the first call and restored by the second. Groups nest. */
extern void _crb_begin_group(CGContextRef _Nullable c);
extern void _crb_end_group(CGContextRef _Nullable c, CGFloat alpha);

/* Draws the picture upright, also where y points down (CGContextDrawImage draws upside down there), with an opacity which
   is multiplied with the context's alpha: what controls, layers and image views show */
extern void _crb_draw_image(CGContextRef _Nullable c, CGRect rect, CGImageRef _Nullable image, CGFloat alpha);

/* Combines the part of the picture within `rect` with what is there, by an NSCompositingOperation; the whole picture would
   lie at `whole`, `upright` as by _crb_draw_image or else as by CGContextDrawImage. Nothing changes outside of `rect`,
   whatever the operation. `alpha` as for _crb_draw_image; the current path stays. */
extern void _crb_composite_image(CGContextRef _Nullable c, CGRect rect, CGRect whole, CGImageRef _Nullable image,
                                 BOOL upright, NSUInteger operation, CGFloat alpha);

/* The blurred silhouette of the rounded rectangle from (0, 0) to size (a shadow) */
extern void _crb_fill_blurred_rounded_rect(CGContextRef _Nullable c, CGSize size, CGFloat cornerRadius,
                                           CGFloat blurRadius, const CGFloat rgba[_Nonnull 4]);

/* Implemented by the shared code: makes the current path that of a rectangle from (0, 0) with rounded corners */
extern void _CRContextAddRoundedRect(CGContextRef _Nullable c, CGFloat width, CGFloat height, CGFloat radius);

#endif /* APEKITTEN_CRB_DRAWING_H */
