/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H
#define APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H

#import <AppKit/NSView.h>

typedef NS_ENUM(NSUInteger, NSProgressIndicatorStyle) {
    NSProgressIndicatorStyleBar = 0,
    NSProgressIndicatorStyleSpinning = 1
};

@interface NSProgressIndicator : NSView

@property (nonatomic, assign) NSProgressIndicatorStyle style;
@property (nonatomic, assign, getter=isIndeterminate) BOOL indeterminate;
@property (nonatomic, assign, getter=isDisplayedWhenStopped) BOOL displayedWhenStopped;
@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;
@property (nonatomic, assign) double doubleValue;

- (void)startAnimation:(id)sender;
- (void)stopAnimation:(id)sender;

@end

#endif /* APEKITTEN_APPKIT_NSPROGRESSINDICATOR_H */
