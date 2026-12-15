#import <QuartzCore/QuartzCore.h>
#include <time.h>

CATextLayerAlignmentMode const kCAAlignmentNatural = @"natural";
CATextLayerAlignmentMode const kCAAlignmentLeft = @"left";
CATextLayerAlignmentMode const kCAAlignmentRight = @"right";
CATextLayerAlignmentMode const kCAAlignmentCenter = @"center";
CATextLayerAlignmentMode const kCAAlignmentJustified = @"justified";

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

@implementation CALayer {
    __weak CALayer *_superlayer;
    NSMutableArray *_sublayers;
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
        _contentsScale = 1.0;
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
}

- (void)removeFromSuperlayer {
    CALayer *parent = _superlayer;
    if (parent) {
        [parent->_sublayers removeObject:self];
        _superlayer = nil;
    }
}

- (void)setNeedsDisplay {
    /* No-op stub */
}

- (void)display {
    id<CALayerDelegate> del = _delegate;
    if (del && [del respondsToSelector:@selector(displayLayer:)]) {
        [del displayLayer:self];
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

@implementation CATextLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _fontSize = 36.0;
        _alignmentMode = kCAAlignmentNatural;
    }
    return self;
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
