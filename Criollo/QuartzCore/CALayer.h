#ifndef CRIOLLO_QUARTZCORE_CALAYER_H
#define CRIOLLO_QUARTZCORE_CALAYER_H

#import <Foundation/Foundation.h>

@class CALayer;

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

- (void)addSublayer:(CALayer *)layer;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (void)display;

@end

#endif /* CRIOLLO_QUARTZCORE_CALAYER_H */
