/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H
#define APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H

#import <AppKit/NSView.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NSProgressIndicatorStyle) {
    NSProgressIndicatorStyleBar = 0,
    NSProgressIndicatorStyleSpinning = 1
} NS_SWIFT_NAME(NSProgressIndicator.Style);

@interface NSProgressIndicator : NSView

@property (nonatomic, assign) NSProgressIndicatorStyle style;
/* A new indicator is indeterminate */
@property (nonatomic, assign, getter=isIndeterminate) BOOL indeterminate;
/* An indicator which is not indeterminate shows its value whether it is started or not */
@property (nonatomic, assign, getter=isDisplayedWhenStopped) BOOL displayedWhenStopped;
@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;
/* Kept within the range as it is when the value is set */
@property (nonatomic, assign) double doubleValue;
/* An NSControlSize: the size the indicator asks for */
@property (nonatomic, assign) NSUInteger controlSize;
/* Kept, without an effect: the toolkit draws and animates the indicator */
@property (nonatomic, assign, getter=isBezeled) BOOL bezeled;
@property (nonatomic, assign) BOOL usesThreadedAnimation;

- (void)incrementBy:(double)delta;
- (void)startAnimation:(nullable id)sender;
- (void)stopAnimation:(nullable id)sender;
- (void)sizeToFit;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H */
