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

/* The style of a font beyond its family and size. A plain BOOL "bold" converts to it (YES is CRFontTraitBold, NO is
   regular). Semibold also has the Bold bit, so a backend which knows only regular and bold (GDI+ on Windows) draws it
   bold; Medium has no Bold bit, there it is regular. Italic is the font's italic or oblique face; where the family has
   none, the backend slants the regular face (Pango does it itself, the Windows backend by a shear). */
typedef NS_OPTIONS(NSUInteger, CRFontTraits) {
    CRFontTraitsRegular = 0,
    CRFontTraitBold = 1,
    CRFontTraitItalic = 2,
    CRFontTraitMedium = 4,   /* weight 500 */
    CRFontTraitSemibold = 8  /* weight 600, with CRFontTraitBold */
};

@class NSFont;
/* The traits of a font as the text primitives take them (regular for nil) */
extern CRFontTraits _CRFontTraits(NSFont *_Nullable font);

/* size is the font size in points. maxWidth > 0: lines that long, truncated with an ellipsis at the end; the alignment
   is within that width. context: where the text is going to be drawn, with the transform it has now, NULL to only
   measure. */
extern CRTextLayoutRef _Nullable _crb_text_create(CGContextRef _Nullable context, NSString *_Nullable text,
                                                  NSString *family, CGFloat size, CRFontTraits traits,
                                                  CRTextAlignment alignment, CGFloat maxWidth);
/* In whole points */
extern NSSize _crb_text_size(CRTextLayoutRef _Nullable layout);
extern NSInteger _crb_text_line_count(CRTextLayoutRef _Nullable layout);
/* Draws with the top left corner at (0, 0) of a user space whose y axis points down */
extern void _crb_text_draw(CRTextLayoutRef _Nullable layout, CGContextRef context, const CGFloat rgba[_Nonnull 4]);
extern void _crb_text_release(CRTextLayoutRef _Nullable layout);

/* --- Single line runs: the pieces of an attributed string, laid out by shared code (the layout is not the backend's)
   and drawn run by run. A run is one font (family, size in points, traits: those of NSFont) and UTF-8 text
   (byteLength bytes, no NUL needed, no line breaks: a run is one line; invalid UTF-8 is drawn as far as it is valid).
   Nothing is wrapped, truncated or ellipsized. --- */

/* The metrics of the font in points at 1x: ascent and descent above and below the baseline (both >= 0), leading the
   gap the font wants between two lines (>= 0). Any of the three pointers may be NULL. */
extern void _crb_font_metrics(NSString *family, CGFloat size, CRFontTraits traits, CGFloat *_Nullable ascent,
                              CGFloat *_Nullable descent, CGFloat *_Nullable leading);

/* The advance of the run in points, trailing spaces included, 0 for an empty one. Kerning inside the run is
   included, between two runs it is not: the widths of runs add up to that of their concatenation to within rounding
   (and kerning). */
extern CGFloat _crb_text_measure_run(NSString *family, CGFloat size, CRFontTraits traits, const char *_Nullable utf8,
                                     size_t byteLength);
/* The same as _crb_text_draw_run draws it in this context: where a point has more than one pixel the letters may be a bit
   narrower or wider. For what is drawn right behind the run, or ends at a line. */
extern CGFloat _crb_text_measure_drawn_run(CGContextRef context, NSString *family, CGFloat size, CRFontTraits traits,
                                           const char *_Nullable utf8, size_t byteLength);

/* Draws the run with the left end of its baseline at (x, baselineY) of the user space of the context, whose y axis
   points down (the contract of _crb_text_draw: the same transform, scale, smoothing and colour handling; rgba is not
   premultiplied). The glyphs of letters without descenders end at baselineY.
   A run between U+202B and U+202C (the whole of it) is a text from right to left, also where its signs and spaces are;
   neither of the two is drawn or measured. */
extern void _crb_text_draw_run(CGContextRef context, CGFloat x, CGFloat baselineY, NSString *family, CGFloat size,
                               CRFontTraits traits, const CGFloat rgba[_Nonnull 4], const char *_Nullable utf8,
                               size_t byteLength);

/* The names of the installed font families */
extern NSArray<NSString *> *_crb_font_families(void);

/* Whether the system has the family: it is installed, it is one of the generic names ("Sans", "Serif", "Monospace"), or
   the system resolves the name on purpose (an alias of fontconfig, a font substitute of Windows). NO for a name which
   would only get the replacement that any unknown name gets. */
extern BOOL _crb_font_family_exists(NSString *family);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TEXT_H */
