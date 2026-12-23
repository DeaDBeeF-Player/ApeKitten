/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_QUARTZCORE_CATEXTLAYER_H
#define APEKITTEN_QUARTZCORE_CATEXTLAYER_H

#import <QuartzCore/CALayer.h>

typedef NSString *CATextLayerAlignmentMode;
extern CATextLayerAlignmentMode const kCAAlignmentNatural;
extern CATextLayerAlignmentMode const kCAAlignmentLeft;
extern CATextLayerAlignmentMode const kCAAlignmentRight;
extern CATextLayerAlignmentMode const kCAAlignmentCenter;
extern CATextLayerAlignmentMode const kCAAlignmentJustified;

typedef NSString *CATextLayerTruncationMode;
extern CATextLayerTruncationMode const kCATruncationNone;
extern CATextLayerTruncationMode const kCATruncationStart;
extern CATextLayerTruncationMode const kCATruncationEnd;
extern CATextLayerTruncationMode const kCATruncationMiddle;

@interface CATextLayer : CALayer

/* An NSString, or an NSAttributedString: its own attributes count then, not the font, the size and the colour of the layer
   (without them it is in Helvetica 12, black). The paragraph styles in it have no effect. */
@property (nonatomic, copy) id string;
/* An NSFont, of which the size does not count, or the name of a font; Helvetica at first */
@property (nonatomic, assign) const void *font;
/* 36 at first */
@property (nonatomic, assign) CGFloat fontSize;
/* White at first; NULL is black */
@property (nonatomic, assign) CGColorRef foregroundColor;
/* NO at first: a paragraph is one line. YES: the text is wrapped at word boundaries, with as many lines as go into the
   height as a whole */
@property (nonatomic, assign, getter=isWrapped) BOOL wrapped;
@property (nonatomic, copy) CATextLayerAlignmentMode alignmentMode;
/* Where an ellipsis stands for what does not go into a line, or into the last line of wrapped text; at first the text is
   only cut off */
@property (nonatomic, copy) CATextLayerTruncationMode truncationMode;

@end

#endif /* APEKITTEN_QUARTZCORE_CATEXTLAYER_H */
