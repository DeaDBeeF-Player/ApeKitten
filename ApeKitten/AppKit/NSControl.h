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
/* The cell of the control: NSTextField (and its subclasses) have a real NSTextFieldCell (NSSearchFieldCell for a search
   field), made when asked for, whose settings are the control's (see NSCell.h); the other controls have none (nil)
   unless a program sets one. APEKITTEN STUB for those. */
@property (nullable, nonatomic, strong) __kindof NSCell *cell;
/* The class of the cell the control makes, nil: it makes none */
@property (class, nullable, nonatomic, assign) Class cellClass;

- (void)sizeToFit;
- (BOOL)sendAction:(SEL _Nullable)action to:(nullable id)target;

@end

@class NSText, NSTextView, NSNotification;

/* The delegate methods of AppKit for editing text in a control (see NSTextFieldDelegate for what is called here) */
@protocol NSControlTextEditingDelegate <NSObject>
@optional
- (void)controlTextDidBeginEditing:(NSNotification *)obj;
- (void)controlTextDidEndEditing:(NSNotification *)obj;
- (void)controlTextDidChange:(NSNotification *)obj;
- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)fieldEditor;
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)fieldEditor;
- (BOOL)control:(NSControl *)control didFailToFormatString:(NSString *)string errorDescription:(nullable NSString *)error;
- (void)control:(NSControl *)control didFailToValidatePartialString:(NSString *)string errorDescription:(nullable NSString *)error;
- (BOOL)control:(NSControl *)control isValidObject:(nullable id)obj;
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector;
- (NSArray<NSString *> *)control:(NSControl *)control textView:(NSTextView *)textView completions:(NSArray<NSString *> *)words
             forPartialWordRange:(NSRange)charRange indexOfSelectedItem:(NSInteger *)index;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCONTROL_H */
