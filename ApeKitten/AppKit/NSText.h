/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSTEXT_H
#define APEKITTEN_APPKIT_NSTEXT_H

#import <AppKit/NSView.h>
#import <Foundation/NSServices.h> /* NSTextAlignment */

NS_ASSUME_NONNULL_BEGIN

@class NSColor, NSFont;
@protocol NSTextDelegate;

/* The characters of the two Enter keys in an NSEvent and in a key equivalent, same values as AppKit's NSText.h */
enum {
    NSEnterCharacter          = 0x0003, /* the one of the keypad */
    NSCarriageReturnCharacter = 0x000d
};

/*
 * APEKITTEN STUB: NSText is the abstract superclass of NSTextView, as in AppKit, here for the signatures only.
 * An NSText which is not an NSTextView keeps what it is given (string, font, colours, flags) and shows nothing;
 * NSTextView overrides what it can back with its widget: string, selectedRange, font, textColor, backgroundColor,
 * drawsBackground, editable, selectable, richText, importsGraphics, usesFontPanel, horizontally/verticallyResizable,
 * scrollRangeToVisible:, selectAll:, cut:, copy:, paste:, delete:. Everything else listed in docs/STUBS.md does nothing.
 */
@interface NSText : NSView

@property (nonatomic, copy) NSString *string;
@property (nullable, nonatomic, weak) id<NSTextDelegate> delegate;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nonatomic, assign, getter=isRichText) BOOL richText;
@property (nonatomic, assign) BOOL importsGraphics;
@property (nonatomic, assign, getter=isFieldEditor) BOOL fieldEditor;
@property (nonatomic, assign) BOOL usesFontPanel;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nullable, nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, assign) NSRange selectedRange;
@property (nullable, nonatomic, strong) NSFont *font;
@property (nullable, nonatomic, strong) NSColor *textColor;
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, assign) NSSize maxSize;
@property (nonatomic, assign) NSSize minSize;
@property (nonatomic, assign, getter=isHorizontallyResizable) BOOL horizontallyResizable;
@property (nonatomic, assign, getter=isVerticallyResizable) BOOL verticallyResizable;
@property (nonatomic, readonly, getter=isRulerVisible) BOOL rulerVisible; /* APEKITTEN STUB: always NO */

- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
- (void)scrollRangeToVisible:(NSRange)range; /* APEKITTEN STUB in NSText (NSTextView implements it) */
- (void)sizeToFit; /* APEKITTEN STUB: does nothing */

- (void)copy:(nullable id)sender;      /* APEKITTEN STUB in NSText (NSTextView implements it) */
- (void)cut:(nullable id)sender;       /* APEKITTEN STUB in NSText (NSTextView implements it) */
- (void)delete:(nullable id)sender;    /* APEKITTEN STUB in NSText (NSTextView implements it) */
- (void)paste:(nullable id)sender;     /* APEKITTEN STUB in NSText (NSTextView implements it) */
- (void)selectAll:(nullable id)sender; /* APEKITTEN STUB in NSText (NSTextView implements it) */
- (void)alignLeft:(nullable id)sender;   /* APEKITTEN STUB: sets alignment only */
- (void)alignRight:(nullable id)sender;  /* APEKITTEN STUB: sets alignment only */
- (void)alignCenter:(nullable id)sender; /* APEKITTEN STUB: sets alignment only */
- (void)changeFont:(nullable id)sender;  /* APEKITTEN STUB: does nothing */
- (void)copyFont:(nullable id)sender;    /* APEKITTEN STUB: does nothing */
- (void)pasteFont:(nullable id)sender;   /* APEKITTEN STUB: does nothing */
- (void)copyRuler:(nullable id)sender;   /* APEKITTEN STUB: does nothing */
- (void)pasteRuler:(nullable id)sender;  /* APEKITTEN STUB: does nothing */
- (void)toggleRuler:(nullable id)sender; /* APEKITTEN STUB: does nothing */
- (void)underline:(nullable id)sender;   /* APEKITTEN STUB: does nothing */
- (void)subscript:(nullable id)sender;   /* APEKITTEN STUB: does nothing */
- (void)superscript:(nullable id)sender; /* APEKITTEN STUB: does nothing */
- (void)unscript:(nullable id)sender;    /* APEKITTEN STUB: does nothing */
- (void)checkSpelling:(nullable id)sender;  /* APEKITTEN STUB: does nothing */
- (void)showGuessPanel:(nullable id)sender; /* APEKITTEN STUB: does nothing */

@end

/* The delegate of a text (AppKit's names and signatures) */
@protocol NSTextDelegate <NSObject>
@optional
- (BOOL)textShouldBeginEditing:(NSText *)textObject;
- (BOOL)textShouldEndEditing:(NSText *)textObject;
- (void)textDidBeginEditing:(NSNotification *)notification;
- (void)textDidEndEditing:(NSNotification *)notification;
- (void)textDidChange:(NSNotification *)notification;
@end

/* APEKITTEN STUB: declared for the names; no ApeKitten view posts them (fields post the NSControlText... ones) */
extern NSString *const NSTextDidBeginEditingNotification NS_SWIFT_NAME(NSText.didBeginEditingNotification);
extern NSString *const NSTextDidEndEditingNotification NS_SWIFT_NAME(NSText.didEndEditingNotification);
extern NSString *const NSTextDidChangeNotification NS_SWIFT_NAME(NSText.didChangeNotification);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSTEXT_H */
