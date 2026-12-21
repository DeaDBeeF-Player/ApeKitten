/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSTEXTFIELD_H
#define APEKITTEN_APPKIT_NSTEXTFIELD_H

#import <AppKit/NSControl.h>
#import <AppKit/NSCell.h>
#import <AppKit/NSColor.h>

NS_ASSUME_NONNULL_BEGIN

@protocol NSTextFieldDelegate;

@interface NSTextField : NSControl

@property (nullable, nonatomic, copy) NSString *placeholderString;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nonatomic, assign) BOOL usesSingleLineMode;
@property (nullable, weak) id<NSTextFieldDelegate> delegate;
@property (nullable, nonatomic, strong) NSColor *textColor;
@property (nullable, nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign, getter=isBordered) BOOL bordered;
@property (nonatomic, assign, getter=isBezeled) BOOL bezeled;
@property (nonatomic, assign) NSUInteger bezelStyle;
@property (nonatomic, assign) NSInteger maximumNumberOfLines;
@property (nonatomic, assign) BOOL allowsEditingTextAttributes;
@property (nonatomic, assign) BOOL allowsExpansionToolTips;
@property (nonatomic, assign) CGFloat preferredMaxLayoutWidth;

+ (instancetype)labelWithString:(NSString *)stringValue NS_SWIFT_NAME(init(labelWithString:));
+ (instancetype)wrappingLabelWithString:(NSString *)stringValue NS_SWIFT_NAME(init(wrappingLabelWithString:));
+ (instancetype)textFieldWithString:(NSString *)stringValue;

/* Makes the field the first responder (its window's) and selects all its text */
- (void)selectText:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSTEXTFIELD_H */
