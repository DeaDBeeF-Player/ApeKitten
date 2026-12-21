/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRDrawing.h: what the shared drawing code offers to the rest of AppKit; no toolkit header or type */
#ifndef APEKITTEN_APPKIT_CRDRAWING_H
#define APEKITTEN_APPKIT_CRDRAWING_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class CALayer, NSFont, NSView;

NS_ASSUME_NONNULL_BEGIN

/* Makes c the context of +[NSGraphicsContext currentContext] until the matching pop. c has its y axis pointing down;
   for a view which is not flipped it is turned, so that (0, 0) is at the bottom left of the height. */
extern void _CRGraphicsContextPush(CGContextRef c, CGFloat height, BOOL flipped);
/* The same, not flipped, for a context which the stack takes over: its pop releases c (-lockFocus) */
extern void _CRGraphicsContextPushOwned(CGContextRef c, CGFloat height);
extern void _CRGraphicsContextPop(void);
/* The stack of these is that of the calling thread. Is that the main one, which alone may ask the toolkit? */
extern BOOL _CRIsMainThread(void);
/* Takes back every transform applied to the current graphics context since it was made */
extern void _CRGraphicsContextResetCTM(void);

/* The colour set in the current graphics context with -[NSColor setFill] or -setStroke; NO without a context */
extern BOOL _CRGetCurrentColor(BOOL stroke, CGFloat rgba[_Nonnull 4]);
extern void _CRSetCurrentColor(BOOL stroke, const CGFloat rgba[_Nonnull 4]);


/* Paints the layer tree of a view, whose size is width x height, into c (y axis pointing down) */
extern void _CRViewPaintLayerTree(NSView *view, CALayer *root, CGContextRef c, int width, int height);

extern NSString *_CRSystemFontFamily(void);
/* A font of a family (nil: the system's), which may be bold; NSFont has no public way to make a bold named font */
extern NSFont *_CRFontWithFamily(NSString *_Nullable family, CGFloat size, BOOL bold);
/* The same with the traits of backend/_crb_text.h (CRFontTraits: bold, italic, medium, semibold) */
extern NSFont *_CRFontWithFamilyTraits(NSString *_Nullable family, CGFloat size, NSUInteger traits);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_CRDRAWING_H */
