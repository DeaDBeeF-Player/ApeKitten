/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRControls.h"
#import "_CRViewLayout.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

double _CRSliderStep(double low, double high) {
    double range = high - low;
    return range > 2 && range < 100 ? 1 : range / 100;
}

@implementation NSSlider {
    double _minValue;
    double _maxValue;
    double _doubleValue;
    BOOL _updatingFromCode;
    BOOL _vertical;
}

+ (instancetype)sliderWithValue:(double)value
                       minValue:(double)minValue
                       maxValue:(double)maxValue
                         target:(id)target
                         action:(SEL)action {
    NSSlider *s = [[self alloc] initWithFrame:NSZeroRect];
    s.minValue = minValue;
    s.maxValue = maxValue;
    s.doubleValue = value;
    s.target = target;
    s.action = action;
    return s;
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    return _crb_slider_create((__bridge void *)self);
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _minValue = 0.0;
        _maxValue = 100.0;
        _doubleValue = 0.0;
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                         forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}

- (void)_peerValueChanged {
    [self _performPeerAction];
}

- (BOOL)isVertical { return _vertical; }

- (void)setVertical:(BOOL)vertical {
    _vertical = vertical;
    if (!_peer) return;
    _crb_slider_set_vertical(_peer, vertical);
}

/* AppKit's sizes across the track, which are those of the knob (measured on macOS 27) */
- (void)setControlSize:(NSUInteger)controlSize {
    if (self.controlSize == controlSize) return;
    [super setControlSize:controlSize];
    if (!_peer) return;
    _crb_slider_set_thickness(_peer, controlSize == NSControlSizeSmall ? 14 : controlSize == NSControlSizeMini ? 12 : 16);
    [self _invalidateAutoLayout];
}

- (void)_syncRange {
    if (!_peer) return;
    double lo = _minValue;
    double hi = _maxValue > _minValue ? _maxValue : (_minValue + 1.0);
    _updatingFromCode = YES;
    _crb_slider_set_range(_peer, lo, hi, _doubleValue);
    _updatingFromCode = NO;
}

- (double)minValue { return _minValue; }
- (void)setMinValue:(double)minValue { _minValue = minValue; [self _syncRange]; }
- (double)maxValue { return _maxValue; }
- (void)setMaxValue:(double)maxValue { _maxValue = maxValue; [self _syncRange]; }

- (double)doubleValue {
    if (_peer && !_updatingFromCode) {
        return _crb_slider_value(_peer);
    }
    return _doubleValue;
}

- (void)setDoubleValue:(double)doubleValue {
    _doubleValue = doubleValue;
    if (_peer) {
        _updatingFromCode = YES;
        _crb_slider_set_value(_peer, doubleValue);
        _updatingFromCode = NO;
    }
}

/* The value as a text (as AppKit writes it) */
- (NSString *)stringValue { return [NSString stringWithFormat:@"%g", self.doubleValue]; }
- (void)setStringValue:(NSString *)stringValue { self.doubleValue = stringValue.doubleValue; }

@end
