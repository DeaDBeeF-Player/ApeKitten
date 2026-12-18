/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSIMAGEVIEW_H
#define APEKITTEN_APPKIT_NSIMAGEVIEW_H

#import <AppKit/NSControl.h>
#import <AppKit/NSImage.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NSImageScaling) {
    NSImageScaleProportionallyDown = 0,
    NSImageScaleAxesIndependently = 1,
    NSImageScaleNone = 2,
    NSImageScaleProportionallyUpOrDown = 3
};

typedef NS_ENUM(NSUInteger, NSImageAlignment) {
    NSImageAlignCenter = 0,
    NSImageAlignTop = 1,
    NSImageAlignTopLeft = 2,
    NSImageAlignTopRight = 3,
    NSImageAlignLeft = 4,
    NSImageAlignBottom = 5,
    NSImageAlignBottomLeft = 6,
    NSImageAlignBottomRight = 7,
    NSImageAlignRight = 8
};

@interface NSImageView : NSControl

@property (nullable, nonatomic, strong) NSImage *image;
@property (nonatomic, assign) NSImageScaling imageScaling;
@property (nonatomic, assign) NSImageAlignment imageAlignment;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSIMAGEVIEW_H */
