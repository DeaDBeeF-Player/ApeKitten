/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * APEKITTEN STUB: NSText, the superclass of NSTextView, for AppKit's signatures. An NSText which is not an NSTextView
 * keeps the values it is given and shows nothing. NSTextView (NSTextView.m) overrides the properties and actions which
 * it can back with its widget. See docs/STUBS.md.
 */

#import <AppKit/AppKit.h>

NSString *const NSTextDidBeginEditingNotification = @"NSTextDidBeginEditingNotification";
NSString *const NSTextDidEndEditingNotification = @"NSTextDidEndEditingNotification";
NSString *const NSTextDidChangeNotification = @"NSTextDidChangeNotification";

@implementation NSText {
    NSString *_stubString;
    NSRange _stubSelectedRange;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _editable = YES;
        _selectable = YES;
        _drawsBackground = YES;
        _maxSize = NSMakeSize(10000000, 10000000);
    }
    return self;
}

/* APEKITTEN STUB: the string of a text which is not an NSTextView is just kept (NSTextView overrides it) */
- (NSString *)string { return _stubString ?: @""; }

- (void)setString:(NSString *)string {
    _stubString = [string copy];
    NSUInteger length = _stubString.length;
    if (NSMaxRange(_stubSelectedRange) > length) _stubSelectedRange = NSMakeRange(length, 0);
}

/* APEKITTEN STUB: the selection is just kept (NSTextView overrides it) */
- (NSRange)selectedRange { return _stubSelectedRange; }

- (void)setSelectedRange:(NSRange)selectedRange {
    NSUInteger length = self.string.length;
    if (selectedRange.location > length) selectedRange.location = length;
    if (NSMaxRange(selectedRange) > length) selectedRange.length = length - selectedRange.location;
    _stubSelectedRange = selectedRange;
}

- (BOOL)isRulerVisible { return NO; }

- (void)setRichText:(BOOL)richText {
    _richText = richText;
    if (!richText) _importsGraphics = NO;
}

- (void)setImportsGraphics:(BOOL)importsGraphics {
    _importsGraphics = importsGraphics;
    if (importsGraphics) _richText = YES;
}

- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
    NSString *text = self.string;
    if (NSMaxRange(range) > text.length) return;
    NSString *before = [text substringToIndex:range.location];
    NSString *after = [text substringFromIndex:NSMaxRange(range)];
    [self setString:[NSString stringWithFormat:@"%@%@%@", before, string ?: @"", after]];
}

/* APEKITTEN STUB: no scrolling in the NSText itself (NSTextView overrides it) */
- (void)scrollRangeToVisible:(NSRange)range { (void)range; }
/* APEKITTEN STUB: the size is not changed */
- (void)sizeToFit {}

/* APEKITTEN STUB: the edit actions do nothing in an NSText which is not an NSTextView */
- (void)copy:(id)sender { (void)sender; }
- (void)cut:(id)sender { (void)sender; }
- (void)delete:(id)sender { (void)sender; }
- (void)paste:(id)sender { (void)sender; }
- (void)selectAll:(id)sender {
    (void)sender;
    _stubSelectedRange = NSMakeRange(0, self.string.length);
}

/* APEKITTEN STUB: alignment is set, nothing is laid out */
- (void)alignLeft:(id)sender { (void)sender; self.alignment = NSTextAlignmentLeft; }
- (void)alignRight:(id)sender { (void)sender; self.alignment = NSTextAlignmentRight; }
- (void)alignCenter:(id)sender { (void)sender; self.alignment = NSTextAlignmentCenter; }

/* APEKITTEN STUB: these do nothing */
- (void)changeFont:(id)sender { (void)sender; }
- (void)copyFont:(id)sender { (void)sender; }
- (void)pasteFont:(id)sender { (void)sender; }
- (void)copyRuler:(id)sender { (void)sender; }
- (void)pasteRuler:(id)sender { (void)sender; }
- (void)toggleRuler:(id)sender { (void)sender; }
- (void)underline:(id)sender { (void)sender; }
- (void)subscript:(id)sender { (void)sender; }
- (void)superscript:(id)sender { (void)sender; }
- (void)unscript:(id)sender { (void)sender; }
- (void)checkSpelling:(id)sender { (void)sender; }
- (void)showGuessPanel:(id)sender { (void)sender; }

@end
