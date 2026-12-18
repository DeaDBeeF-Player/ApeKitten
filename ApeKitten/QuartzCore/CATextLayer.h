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

@interface CATextLayer : CALayer

@property (nonatomic, copy) id string;
@property (nonatomic, assign) const void *font;
@property (nonatomic, assign) CGFloat fontSize;
@property (nonatomic, assign) CGColorRef foregroundColor;
@property (nonatomic, copy) CATextLayerAlignmentMode alignmentMode;

@end

#endif /* APEKITTEN_QUARTZCORE_CATEXTLAYER_H */
