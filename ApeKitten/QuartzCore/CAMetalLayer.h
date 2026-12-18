/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_QUARTZCORE_CAMETALLAYER_H
#define APEKITTEN_QUARTZCORE_CAMETALLAYER_H

#import <QuartzCore/CALayer.h>
#import <Metal/Metal.h>

@class CAMetalLayer;

@protocol CAMetalDrawable <MTLDrawable>
@property (readonly) id<MTLTexture> texture;
@property (readonly) CAMetalLayer *layer;
@end

@interface CAMetalLayer : CALayer

@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, assign) MTLPixelFormat pixelFormat;
@property (nonatomic, assign) CGSize drawableSize;
@property (nonatomic, assign) BOOL framebufferOnly;
@property (nonatomic, assign) BOOL presentsWithTransaction;

- (id<CAMetalDrawable>)nextDrawable;

@end

#endif /* APEKITTEN_QUARTZCORE_CAMETALLAYER_H */
