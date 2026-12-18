/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSBOX_H
#define APEKITTEN_APPKIT_NSBOX_H

#import <AppKit/NSView.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NSBoxType) {
    NSBoxPrimary = 0,
    NSBoxSecondary = 1,
    NSBoxSeparator = 2,
    NSBoxOldStyle = 3,
    NSBoxCustom = 4
} NS_SWIFT_NAME(NSBox.BoxType);

@class NSColor;

@interface NSBox : NSView
/* A box of any type but NSBoxSeparator is a view which draws its background and border and holds subviews: the ones
   added to the box itself, and the ones of contentView, a view inside the box, inset by contentViewMargins. NSBoxSeparator
   is a line. */
@property (nonatomic, assign) NSBoxType boxType;
@property (nonatomic, strong) NSColor *borderColor;
/* NSBoxCustom only: the background, the border width (default 1), the corner radius (default 0) */
@property (nonatomic, strong) NSColor *fillColor;
@property (nonatomic, assign) CGFloat borderWidth;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nullable, nonatomic, strong) NSView *contentView;
@property (nonatomic, assign) NSSize contentViewMargins; /* default 5, 5 */
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSBOX_H */
