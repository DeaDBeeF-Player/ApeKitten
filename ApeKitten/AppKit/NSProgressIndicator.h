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
@property (nonatomic, assign, getter=isIndeterminate) BOOL indeterminate;
@property (nonatomic, assign, getter=isDisplayedWhenStopped) BOOL displayedWhenStopped;
@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;
@property (nonatomic, assign) double doubleValue;

- (void)startAnimation:(nullable id)sender;
- (void)stopAnimation:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H */
