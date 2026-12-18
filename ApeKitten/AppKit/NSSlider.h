/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSSLIDER_H
#define APEKITTEN_APPKIT_NSSLIDER_H

#import <AppKit/NSControl.h>

typedef NS_ENUM(NSUInteger, NSTickMarkPosition) {
    NSTickMarkPositionBelow = 0,
    NSTickMarkPositionAbove = 1,
    NSTickMarkPositionLeading = 1,
    NSTickMarkPositionTrailing = 0
};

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
                         target:(id)target
                         action:(SEL)action;

@end

#endif /* APEKITTEN_APPKIT_NSSLIDER_H */
