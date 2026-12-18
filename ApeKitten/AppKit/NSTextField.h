/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSTEXTFIELD_H
#define APEKITTEN_APPKIT_NSTEXTFIELD_H

#import <AppKit/NSControl.h>
#import <AppKit/NSCell.h>
#import <AppKit/NSColor.h>

@interface NSTextField : NSControl

@property (nonatomic, copy) NSString *placeholderString;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nonatomic, assign) BOOL usesSingleLineMode;
@property (nonatomic, weak) id delegate;
@property (nonatomic, strong) NSColor *textColor;
@property (nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign, getter=isBordered) BOOL bordered;
@property (nonatomic, assign, getter=isBezeled) BOOL bezeled;
@property (nonatomic, assign) NSUInteger bezelStyle;
@property (nonatomic, assign) NSInteger maximumNumberOfLines;
@property (nonatomic, assign) BOOL allowsEditingTextAttributes;
@property (nonatomic, assign) BOOL allowsExpansionToolTips;
@property (nonatomic, assign) CGFloat preferredMaxLayoutWidth;
@property (nonatomic, strong) NSFormatter *formatter;

+ (instancetype)labelWithString:(NSString *)stringValue;
+ (instancetype)wrappingLabelWithString:(NSString *)stringValue;
+ (instancetype)textFieldWithString:(NSString *)stringValue;

@end

#endif /* APEKITTEN_APPKIT_NSTEXTFIELD_H */
