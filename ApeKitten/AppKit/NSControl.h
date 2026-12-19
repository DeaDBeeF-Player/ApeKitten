/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCONTROL_H
#define APEKITTEN_APPKIT_NSCONTROL_H

#import <AppKit/NSView.h>
#import <AppKit/NSCell.h>
#import <AppKit/NSFont.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSControl : NSView

@property (nonatomic, weak) id target;
@property (nullable, nonatomic, assign) SEL action;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign, getter=isContinuous) BOOL continuous;
@property (nullable, nonatomic, strong) NSFont *font;
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, assign) NSUInteger lineBreakMode;
@property (nonatomic, assign) NSUInteger controlSize;
@property (nonatomic, copy) NSString *stringValue;
@property (nonatomic, copy) NSAttributedString *attributedStringValue;
@property (nullable, nonatomic, strong) NSFormatter *formatter;
@property (nonatomic, assign) double doubleValue;
@property (nonatomic, assign) float floatValue;
@property (nonatomic, assign) NSInteger integerValue;
@property (nonatomic, assign) int intValue;
@property (nullable, nonatomic, strong) __kindof NSCell *cell;

- (void)sizeToFit;
- (BOOL)sendAction:(SEL _Nullable)action to:(nullable id)target;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCONTROL_H */
