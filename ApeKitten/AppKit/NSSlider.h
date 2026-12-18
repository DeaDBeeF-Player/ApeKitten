/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSSLIDER_H
#define APEKITTEN_APPKIT_NSSLIDER_H

#import <AppKit/NSControl.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NSTickMarkPosition) {
    NSTickMarkPositionBelow = 0,
    NSTickMarkPositionAbove = 1,
    NSTickMarkPositionLeading = 1,
    NSTickMarkPositionTrailing = 0
} NS_SWIFT_NAME(NSSlider.TickMarkPosition);

@interface NSSlider : NSControl

@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;
@property (nonatomic, assign) NSInteger numberOfTickMarks;
@property (nonatomic, assign) NSTickMarkPosition tickMarkPosition;
@property (nonatomic, assign) BOOL allowsTickMarkValuesOnly;
@property (nonatomic, assign, getter=isVertical) BOOL vertical;

+ (instancetype)sliderWithValue:(double)value
                       minValue:(double)minValue
                       maxValue:(double)maxValue
                         target:(nullable id)target
                         action:(SEL _Nullable)action;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSSLIDER_H */
