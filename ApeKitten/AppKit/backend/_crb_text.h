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

/* The names of the installed font families */
extern NSArray<NSString *> *_crb_font_families(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TEXT_H */
