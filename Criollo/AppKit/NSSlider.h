#ifndef CRIOLLO_APPKIT_NSSLIDER_H
#define CRIOLLO_APPKIT_NSSLIDER_H

#import <AppKit/NSControl.h>

@interface NSSlider : NSControl

@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;

+ (instancetype)sliderWithValue:(double)value
                       minValue:(double)minValue
                       maxValue:(double)maxValue
                         target:(id)target
                         action:(SEL)action;

@end

#endif /* CRIOLLO_APPKIT_NSSLIDER_H */
