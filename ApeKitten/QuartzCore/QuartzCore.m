/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <QuartzCore/QuartzCore.h>
#import <AppKit/NSColor.h>
#include <time.h>

CATextLayerAlignmentMode const kCAAlignmentNatural = @"natural";
CATextLayerAlignmentMode const kCAAlignmentLeft = @"left";
CATextLayerAlignmentMode const kCAAlignmentRight = @"right";
CATextLayerAlignmentMode const kCAAlignmentCenter = @"center";
CATextLayerAlignmentMode const kCAAlignmentJustified = @"justified";

CATextLayerTruncationMode const kCATruncationNone = @"none";
CATextLayerTruncationMode const kCATruncationStart = @"start";
CATextLayerTruncationMode const kCATruncationEnd = @"end";
CATextLayerTruncationMode const kCATruncationMiddle = @"middle";

CALayerContentsGravity const kCAGravityCenter = @"center";
CALayerContentsGravity const kCAGravityTop = @"top";
CALayerContentsGravity const kCAGravityBottom = @"bottom";
CALayerContentsGravity const kCAGravityLeft = @"left";
CALayerContentsGravity const kCAGravityRight = @"right";
CALayerContentsGravity const kCAGravityTopLeft = @"topLeft";
CALayerContentsGravity const kCAGravityTopRight = @"topRight";
CALayerContentsGravity const kCAGravityBottomLeft = @"bottomLeft";
CALayerContentsGravity const kCAGravityBottomRight = @"bottomRight";
CALayerContentsGravity const kCAGravityResize = @"resize";
CALayerContentsGravity const kCAGravityResizeAspect = @"resizeAspect";
CALayerContentsGravity const kCAGravityResizeAspectFill = @"resizeAspectFill";

CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear = @"linear";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseIn = @"easeIn";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseOut = @"easeOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseInEaseOut = @"easeInEaseOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionDefault = @"default";

CFTimeInterval CACurrentMediaTime(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0.0;
    }
    return (CFTimeInterval)ts.tv_sec + (CFTimeInterval)ts.tv_nsec * 1e-9;
}

/* --- CALayer --- */

/* Layers do not draw themselves: the view that has them draws the tree when it paints (NSView.m). Every change
   to a layer asks the view of its tree to paint again, except while it is painting (the delegate's layout does
   set frames then). */
BOOL _cr_layer_painting = NO;

@protocol _CRLayerHost <NSObject>
- (void)setNeedsDisplay:(BOOL)flag;
@optional
- (CGFloat)_backingScale;
- (void)_layerOpacityChanged;
@end

@implementation CALayer {
    __weak CALayer *_superlayer;
    NSMutableArray *_sublayers;
    __weak id _hostView;
    BOOL _contentsScaleSet; /* the program set a scale: until then the layer follows the scale of its view's window */
    id _backgroundColorObject, _borderColorObject, _shadowColorObject;
}

- (void)_setHostView:(id)view { _hostView = view; }

@synthesize contentsScale = _contentsScale;

/* The scale of the window the layer's view is in (2 on a HiDPI display) unless a scale was set; 1 without a view */
- (CGFloat)contentsScale {
    if (_contentsScaleSet) return _contentsScale;
    CALayer *root = self;
    while (root->_superlayer) root = root->_superlayer;
    id<_CRLayerHost> host = root->_hostView;
    if (host && [host respondsToSelector:@selector(_backingScale)]) return [host _backingScale];
    return _contentsScale;
}

- (void)setContentsScale:(CGFloat)scale {
    _contentsScale = scale;
    _contentsScaleSet = YES;
    [self _invalidate];
}
- (id)_backgroundColorObject { return _backgroundColorObject; }
- (id)_borderColorObject { return _borderColorObject; }
- (id)_shadowColorObject { return _shadowColorObject; }

- (void)_invalidate {
    if (_cr_layer_painting) return;
    CALayer *root = self;
    while (root->_superlayer) root = root->_superlayer;
    id<_CRLayerHost> host = root->_hostView;
    if (host && [host respondsToSelector:@selector(setNeedsDisplay:)]) {
        [host setNeedsDisplay:YES];
    }
}

#define CR_LAYER_SETTER(Type, Name, ivar) \
    - (void)set##Name:(Type)value { ivar = value; [self _invalidate]; }
- (void)setFrame:(CGRect)frame {
    _frame = frame;
    _bounds.size = frame.size;
    _position = CGPointMake(frame.origin.x + frame.size.width * 0.5,
                            frame.origin.y + frame.size.height * 0.5);
    [self _invalidate];
}
CR_LAYER_SETTER(CGRect, Bounds, _bounds)
CR_LAYER_SETTER(CGFloat, BorderWidth, _borderWidth)
CR_LAYER_SETTER(CGFloat, ShadowRadius, _shadowRadius)
CR_LAYER_SETTER(float, ShadowOpacity, _shadowOpacity)
CR_LAYER_SETTER(CGSize, ShadowOffset, _shadowOffset)
CR_LAYER_SETTER(CGFloat, CornerRadius, _cornerRadius)
CR_LAYER_SETTER(BOOL, MasksToBounds, _masksToBounds)

/* The view of a root layer is faded and hidden with its subviews, which the view has to pass on (also while it is painting) */
- (void)_opacityChanged {
    id<_CRLayerHost> host = _hostView;
    if ([host respondsToSelector:@selector(_layerOpacityChanged)]) [host _layerOpacityChanged];
    [self _invalidate];
}

- (void)setOpacity:(float)opacity {
    _opacity = opacity;
    [self _opacityChanged];
}

- (void)setHidden:(BOOL)hidden {
    _hidden = hidden;
    [self _opacityChanged];
}

- (CGColorRef)backgroundColor { return (__bridge CGColorRef)_backgroundColorObject; }
- (void)setBackgroundColor:(CGColorRef)color { _backgroundColorObject = (__bridge id)color; [self _invalidate]; }
- (CGColorRef)borderColor { return (__bridge CGColorRef)_borderColorObject; }
- (void)setBorderColor:(CGColorRef)color { _borderColorObject = (__bridge id)color; [self _invalidate]; }
- (CGColorRef)shadowColor { return (__bridge CGColorRef)_shadowColorObject; }
- (void)setShadowColor:(CGColorRef)color { _shadowColorObject = (__bridge id)color; [self _invalidate]; }

- (void)setContents:(id)contents {
    _contents = contents;
    [self _invalidate];
}

- (void)setContentsGravity:(CALayerContentsGravity)contentsGravity {
    _contentsGravity = contentsGravity ? [contentsGravity copy] : kCAGravityResize;
    [self _invalidate];
}

+ (instancetype)layer {
    return [[self alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _frame = CGRectZero;
        _bounds = CGRectZero;
        _position = CGPointZero;
        _contentsGravity = kCAGravityResize;
        _contentsScale = 1.0;
        _shadowRadius = 3.0;
        _shadowOffset = CGSizeMake(0.0, -3.0);
        _opacity = 1.0f;
        _sublayers = [NSMutableArray array];
    }
    return self;
}

- (CALayer *)superlayer {
    return _superlayer;
}

- (NSArray<CALayer *> *)sublayers {
    return [_sublayers copy];
}

- (void)addSublayer:(CALayer *)layer {
    if (!layer || layer == self) {
        return;
    }
    [layer removeFromSuperlayer];
    layer->_superlayer = self;
    [_sublayers addObject:layer];
    [self _invalidate];
}

- (void)removeFromSuperlayer {
    CALayer *parent = _superlayer;
    if (parent) {
        [parent->_sublayers removeObject:self];
        _superlayer = nil;
        [parent _invalidate];
    }
}

- (void)setNeedsDisplay {
    [self _invalidate];
}

- (void)display {
    id<CALayerDelegate> del = _delegate;
    if (del && [del respondsToSelector:@selector(displayLayer:)]) {
        [del displayLayer:self];
    }
}

- (void)drawInContext:(void *)ctx {
    id<CALayerDelegate> del = _delegate;
    if (del && [del respondsToSelector:@selector(drawLayer:inContext:)]) {
        [del drawLayer:self inContext:ctx];
    }
}

@end

/* --- CAMetalLayer --- */

@implementation CAMetalLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _pixelFormat = MTLPixelFormatBGRA8Unorm;
        _drawableSize = CGSizeZero;
        _framebufferOnly = YES;
        _presentsWithTransaction = NO;
    }
    return self;
}

- (id<CAMetalDrawable>)nextDrawable {
    return nil;
}

@end

/* --- CATextLayer --- */

@implementation CATextLayer {
    id _fontObject; /* retained, as Core Animation does */
    id _foregroundColorObject;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _fontObject = @"Helvetica";
        _fontSize = 36.0;
        _foregroundColorObject = [NSColor whiteColor];
        _alignmentMode = kCAAlignmentNatural;
        _truncationMode = kCATruncationNone;
    }
    return self;
}

- (void)setString:(id)string {
    /* (as in AppKit, an object which is no string and cannot be copied is taken too) */
    _string = [string conformsToProtocol:@protocol(NSCopying)] ? [string copy] : string;
    [self _invalidate];
}

- (const void *)font {
    return (__bridge const void *)_fontObject;
}

- (void)setFont:(const void *)font {
    _fontObject = (__bridge id)font;
    [self _invalidate];
}

- (void)setFontSize:(CGFloat)fontSize {
    _fontSize = fontSize;
    [self _invalidate];
}

- (CGColorRef)foregroundColor {
    return (__bridge CGColorRef)_foregroundColorObject;
}

- (void)setForegroundColor:(CGColorRef)foregroundColor {
    _foregroundColorObject = (__bridge id)foregroundColor;
    [self _invalidate];
}

- (void)setAlignmentMode:(CATextLayerAlignmentMode)alignmentMode {
    _alignmentMode = [alignmentMode copy];
    [self _invalidate];
}

- (void)setTruncationMode:(CATextLayerTruncationMode)truncationMode {
    _truncationMode = [truncationMode copy];
    [self _invalidate];
}

- (void)setWrapped:(BOOL)wrapped {
    _wrapped = wrapped;
    [self _invalidate];
}

@end

/* --- CATransaction --- */

NSString *const kCATransactionDisableActions = @"disableActions";

static BOOL _cr_ca_disable_actions = NO;
static CFTimeInterval _cr_ca_animation_duration = 0.25;

@implementation CATransaction

+ (void)begin {}
+ (void)commit {}
+ (void)flush {}

+ (BOOL)disableActions {
    return _cr_ca_disable_actions;
}

+ (void)setDisableActions:(BOOL)flag {
    _cr_ca_disable_actions = flag;
}

+ (CFTimeInterval)animationDuration {
    return _cr_ca_animation_duration;
}

+ (void)setAnimationDuration:(CFTimeInterval)dur {
    _cr_ca_animation_duration = dur;
}

+ (void)setValue:(id)anObject forKey:(NSString *)key {
    if ([key isEqualToString:kCATransactionDisableActions] && [anObject respondsToSelector:@selector(boolValue)]) {
        _cr_ca_disable_actions = [anObject boolValue];
    }
}

@end

/* --- CAMediaTimingFunction --- */

@implementation CAMediaTimingFunction

+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name {
    (void)name;
    return [[self alloc] init];
}

@end
