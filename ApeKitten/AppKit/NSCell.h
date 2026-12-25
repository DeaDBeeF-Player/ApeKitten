/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCELL_H
#define APEKITTEN_APPKIT_NSCELL_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class NSFont, NSView, NSColor, NSText;

/* What a cell or a cell view is drawn on: Emphasized on the accent colour of a selected row */
typedef NS_ENUM(NSInteger, NSBackgroundStyle) {
    NSBackgroundStyleNormal = 0,
    NSBackgroundStyleEmphasized = 1,
    NSBackgroundStyleRaised = 2,
    NSBackgroundStyleLowered = 3
} NS_SWIFT_NAME(NSView.BackgroundStyle);

/*
 * APEKITTEN STUB (partly): a cell holds settings (font, formatter, flags, ...) and draws nothing: the control draws
 * and edits. The cell of a control which has one (NSTextField: an NSTextFieldCell, made when it is first asked for)
 * does not keep a copy of what the control has: font, formatter, string value, alignment, line break mode, control
 * size, enabled, editable, selectable, single line mode are the control's. A cell which belongs to no control (the
 * data cell of a table column) keeps them itself. What no control has (wraps, scrollable, backgroundStyle,
 * truncatesLastVisibleLine, sendsActionOnEndEditing) the cell keeps. See docs/STUBS.md.
 */
@interface NSCell : NSObject <NSCopying>
/* The control which has the cell, nil: none */
@property (nullable, nonatomic, weak) NSView *controlView;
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
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, copy) NSString *stringValue;
/* The value a formatter makes the string of (the string value without a formatter) */
@property (nullable, nonatomic, copy) id objectValue;
/* APEKITTEN STUB: kept, assistive technology is not told */
@property (nullable, nonatomic, copy) NSString *accessibilityLabel;
@property (nonatomic, assign, getter=isAccessibilityElement) BOOL accessibilityElement;
@end

/* APEKITTEN STUB: NSActionCell holds target, action and tag; with a control they are the control's (tag: the cell's) */
@interface NSActionCell : NSCell
@property (nullable, nonatomic, weak) id target;
@property (nullable, nonatomic, assign) SEL action;
@property (nonatomic, assign) NSInteger tag;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCELL_H */
