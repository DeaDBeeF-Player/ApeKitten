/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_QUARTZCORE_CALAYER_H
#define APEKITTEN_QUARTZCORE_CALAYER_H

#import <Foundation/Foundation.h>

@class CALayer;

typedef NSString *CALayerContentsGravity;
extern CALayerContentsGravity const kCAGravityCenter;
extern CALayerContentsGravity const kCAGravityTop;
extern CALayerContentsGravity const kCAGravityBottom;
extern CALayerContentsGravity const kCAGravityLeft;
extern CALayerContentsGravity const kCAGravityRight;
extern CALayerContentsGravity const kCAGravityTopLeft;
extern CALayerContentsGravity const kCAGravityTopRight;
extern CALayerContentsGravity const kCAGravityBottomLeft;
extern CALayerContentsGravity const kCAGravityBottomRight;
extern CALayerContentsGravity const kCAGravityResize;
extern CALayerContentsGravity const kCAGravityResizeAspect;
extern CALayerContentsGravity const kCAGravityResizeAspectFill;

@protocol CALayerDelegate <NSObject>
@optional
- (void)displayLayer:(CALayer *)layer;
- (void)drawLayer:(CALayer *)layer inContext:(void *)ctx;
- (void)layoutSublayersOfLayer:(CALayer *)layer;
@end

@interface CALayer : NSObject

@property (nonatomic, assign) CGRect frame;
@property (nonatomic, assign) CGRect bounds;
@property (nonatomic, assign) CGPoint position;
@property (nonatomic, strong) id contents;
@property (nonatomic, copy) CALayerContentsGravity contentsGravity;
@property (nonatomic, assign) CGFloat contentsScale;
@property (nonatomic, assign) CGColorRef backgroundColor;
@property (nonatomic, assign) CGFloat borderWidth;
@property (nonatomic, assign) CGColorRef borderColor;
@property (nonatomic, assign) CGFloat shadowRadius;
@property (nonatomic, assign) float shadowOpacity;
@property (nonatomic, assign) CGSize shadowOffset;
@property (nonatomic, assign) CGColorRef shadowColor;
@property (nonatomic, copy) NSArray *backgroundFilters;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) BOOL masksToBounds;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
@property (nonatomic, assign) float opacity;
@property (nonatomic, weak) id<CALayerDelegate> delegate;
@property (nonatomic, readonly, weak) CALayer *superlayer;
@property (nonatomic, readonly, copy) NSArray<CALayer *> *sublayers;

+ (instancetype)layer;

/* The view that shows this layer tree (set on the root layer by the view): changes to any layer of the tree
   make it redraw */
- (void)_setHostView:(id)view;
/* The colours as the objects they were made from (a CGColorRef here is an unretained NSColor, which a layer
   keeps alive) */
- (id)_backgroundColorObject;
- (id)_borderColorObject;
- (id)_shadowColorObject;

- (void)addSublayer:(CALayer *)layer;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (void)display;
- (void)drawInContext:(void *)ctx;

@end

#endif /* APEKITTEN_QUARTZCORE_CALAYER_H */
