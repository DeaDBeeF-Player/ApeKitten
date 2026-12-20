/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCELL_H
#define APEKITTEN_APPKIT_NSCELL_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class NSFont;

/* What a cell or a cell view is drawn on: Emphasized on the accent colour of a selected row */
typedef NS_ENUM(NSInteger, NSBackgroundStyle) {
    NSBackgroundStyleNormal = 0,
    NSBackgroundStyleEmphasized = 1,
    NSBackgroundStyleRaised = 2,
    NSBackgroundStyleLowered = 3
} NS_SWIFT_NAME(NSView.BackgroundStyle);

@interface NSCell : NSObject
@property (nonatomic, assign) NSBackgroundStyle backgroundStyle;
@property (nonatomic, assign, getter=isScrollable) BOOL scrollable;
@property (nonatomic, assign) BOOL wraps;
@property (nonatomic, assign) BOOL sendsActionOnEndEditing;
@property (nonatomic, assign) NSUInteger lineBreakMode;
@property (nonatomic, assign) BOOL truncatesLastVisibleLine;
@property (nonatomic, assign) NSUInteger controlSize;
@property (nullable, nonatomic, strong) NSFont *font;
@property (nullable, nonatomic, strong) NSFormatter *formatter;
@property (nonatomic, assign) BOOL usesSingleLineMode;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCELL_H */
