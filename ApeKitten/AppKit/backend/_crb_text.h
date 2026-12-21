/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _crb_text.h: font lookup, measuring and drawing of text, implemented by the backend */
#ifndef APEKITTEN_CRB_TEXT_H
#define APEKITTEN_CRB_TEXT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/* A piece of text laid out with a font */
typedef struct _CRTextLayout *CRTextLayoutRef;

typedef NS_ENUM(NSInteger, CRTextAlignment) {
    CRTextAlignmentLeft = 0,
    CRTextAlignmentCenter = 1,
    CRTextAlignmentRight = 2
};

/* size is the font size in points. maxWidth > 0: lines that long, truncated with an ellipsis at the end; the alignment
   is within that width. context: where the text is going to be drawn, with the transform it has now, NULL to only
   measure. */
extern CRTextLayoutRef _Nullable _crb_text_create(CGContextRef _Nullable context, NSString *_Nullable text,
                                                  NSString *family, CGFloat size, BOOL bold,
                                                  CRTextAlignment alignment, CGFloat maxWidth);
/* In whole points */
extern NSSize _crb_text_size(CRTextLayoutRef _Nullable layout);
extern NSInteger _crb_text_line_count(CRTextLayoutRef _Nullable layout);
/* Draws with the top left corner at (0, 0) of a user space whose y axis points down */
extern void _crb_text_draw(CRTextLayoutRef _Nullable layout, CGContextRef context, const CGFloat rgba[_Nonnull 4]);
extern void _crb_text_release(CRTextLayoutRef _Nullable layout);

/* --- Single line runs: the pieces of an attributed string, laid out by shared code (the layout is not the backend's)
   and drawn run by run. A run is one font (family, size in points, bold: the traits of NSFont here, there is no
   italic) and UTF-8 text (byteLength bytes, no NUL needed, no line breaks: a run is one line; invalid UTF-8 is drawn
   as far as it is valid). Nothing is wrapped, truncated or ellipsized. --- */

/* The metrics of the font in points at 1x: ascent and descent above and below the baseline (both >= 0), leading the
   gap the font wants between two lines (>= 0). Any of the three pointers may be NULL. */
extern void _crb_font_metrics(NSString *family, CGFloat size, BOOL bold, CGFloat *_Nullable ascent,
                              CGFloat *_Nullable descent, CGFloat *_Nullable leading);

/* The advance of the run in points, trailing spaces included, 0 for an empty one. Kerning inside the run is
   included, between two runs it is not: the widths of runs add up to that of their concatenation to within rounding
   (and kerning). */
extern CGFloat _crb_text_measure_run(NSString *family, CGFloat size, BOOL bold, const char *_Nullable utf8,
                                     size_t byteLength);

/* Draws the run with the left end of its baseline at (x, baselineY) of the user space of the context, whose y axis
   points down (the contract of _crb_text_draw: the same transform, scale, smoothing and colour handling; rgba is not
   premultiplied). The glyphs of letters without descenders end at baselineY. */
extern void _crb_text_draw_run(CGContextRef context, CGFloat x, CGFloat baselineY, NSString *family, CGFloat size,
                               BOOL bold, const CGFloat rgba[_Nonnull 4], const char *_Nullable utf8,
                               size_t byteLength);

/* The names of the installed font families */
extern NSArray<NSString *> *_crb_font_families(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TEXT_H */
