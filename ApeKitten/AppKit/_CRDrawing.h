/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRDrawing.h: what the shared drawing code offers to the rest of AppKit; no toolkit header or type */
#ifndef APEKITTEN_APPKIT_CRDRAWING_H
#define APEKITTEN_APPKIT_CRDRAWING_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class CALayer, NSColor, NSFont, NSImage, NSView;

NS_ASSUME_NONNULL_BEGIN

/* Makes c the context of +[NSGraphicsContext currentContext] until the matching pop. c has its y axis pointing down;
   for a view which is not flipped it is turned, so that (0, 0) is at the bottom left of the height. */
extern void _CRGraphicsContextPush(CGContextRef c, CGFloat height, BOOL flipped);
/* The same for a context which the stack takes over: its pop releases c (-lockFocus) */
extern void _CRGraphicsContextPushOwned(CGContextRef c, CGFloat height, BOOL flipped);
extern void _CRGraphicsContextPop(void);
/* The stack of these is that of the calling thread. Is that the main one, which alone may ask the toolkit? */
extern BOOL _CRIsMainThread(void);
/* Takes back every transform applied to the current graphics context since it was made */
extern void _CRGraphicsContextResetCTM(void);

/* The colour of the current graphics context: what -[NSColor setFill] or -setStroke set */
extern void _CRSetCurrentColor(BOOL stroke, const CGFloat rgba[_Nonnull 4]);
/* The same with a colour which is a pattern (+[NSColor colorWithPatternImage:]) */
extern void _CRSetCurrentPattern(BOOL stroke, NSColor *pattern);
/* Fills or strokes the current path of the current graphics context with that colour. The pattern begins at the bottom left
   corner of what is drawn into (the view, the image), upright, whatever transform the program made: so it is in AppKit in a
   view of a window, flipped or not. */
extern void _CRFillCurrentPath(BOOL evenOdd);
extern void _CRStrokeCurrentPath(void);
/* Fills or strokes the current path of c with a pattern whose first picture stands upright on `bottom` at x = 0 in the space
   of `base`, a transform of _crb_get_ctm in which y points down if it is flipped */
extern void _CRPaintPathWithPattern(CGContextRef c, BOOL stroke, BOOL evenOdd, NSColor *pattern, CGAffineTransform base,
                                    BOOL flipped, CGFloat bottom, CGFloat alpha);
/* The picture of a colour which is a pattern, or nil */
extern NSImage *_Nullable _CRColorPattern(NSColor *_Nullable color);

/* Paints the layer tree of a view, whose size is width x height, into c (y axis pointing down) */
extern void _CRViewPaintLayerTree(NSView *view, CALayer *root, CGContextRef c, int width, int height);
/* The same with what the view draws itself: it lies over the background of the root layer and under its sublayers and its
   border, and is clipped with them by masksToBounds. It takes the place of the contents of the root layer, which are not
   painted. All of it is faded by `opacity`, not by that of the root layer: whoever fades the view with its subviews
   (_crb_view_set_opacity) passes 1. content is not called if the root layer is hidden or the opacity 0. */
extern void _CRViewPaintLayerTreeAndContent(NSView *view, CALayer *root, CGContextRef c, int width, int height,
                                            CGFloat opacity, void (^_Nullable content)(void));
/* The same, not faded and without the border and the shadow of the root layer; and these two: the border lies over the
   subviews, the shadow under everything, outside of the view too. The rect is what the shadow covers, from the top left of
   the view, y pointing down; empty if there is none. */
extern void _CRViewPaintLayersUnderSubviews(NSView *view, CALayer *root, CGContextRef c, int width, int height,
                                            void (^_Nullable content)(void));
extern void _CRViewPaintLayerBorder(NSView *view, CALayer *root, CGContextRef c, int width, int height);
extern void _CRViewPaintLayerShadow(NSView *view, CALayer *root, CGContextRef c, int width, int height);
extern CGRect _CRViewLayerShadowRect(NSView *view, CALayer *root, int width, int height);

extern NSString *_CRSystemFontFamily(void);
/* A font of a family (nil: the system's) with the traits of backend/_crb_text.h (CRFontTraits: bold, italic, medium,
   semibold); NSFont has no public way to make a bold named font */
extern NSFont *_CRFontWithFamilyTraits(NSString *_Nullable family, CGFloat size, NSUInteger traits);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_CRDRAWING_H */
