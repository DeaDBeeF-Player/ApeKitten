/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRControls.h: what the shared control code (NSControl.m, NSButton.m, NSSlider.m, NSTextField.m, NSImageView.m, ...)
 * offers to the backend and to the rest of AppKit. No toolkit header and no toolkit type here: what the code needs from
 * the toolkit is in backend/_crb_control.h.
 */
#ifndef APEKITTEN_CRCONTROLS_H
#define APEKITTEN_CRCONTROLS_H

#import <AppKit/AppKit.h>
#import "_CRView.h"
#import "backend/_crb_control.h"
#import "backend/_crb_popup.h"

/* Puts a control's font on its (possibly new) peer */
@interface NSControl (CRFont)
- (void)_applyFont;
@end

@interface NSCell (CRControl)
/* The cell becomes the cell of the control: the settings it holds itself go to the control, from then on the control's
   are the cell's (NSCell.m) */
- (void)_attachToControl:(NSControl *)control;
@end

@interface NSControl (CRPeerAction)
/* Calls the action on the target, when there are both */
- (void)_performPeerAction;
@end

/* --- What the peers report --- */

@interface NSButton (CRPeerEvents)
- (void)_peerClicked;
@end

@interface NSPopUpButton (CRPeerEvents)
- (void)_peerSelectionChanged;
/* The list is to open. Shows it as a modern menu, where those are in use, and returns when it is closed and the choice is
   made. NO: it was not shown, the peer opens its own. button: the one (CRButton...) which is held, 0: opened by a key. */
- (BOOL)_showModernMenu:(unsigned)button;
@end

/* The menu of a text (cut, copy, paste, ...) as a modern one, beside a rectangle of the view of the text, for a backend whose
   text widgets have a menu of their own. NO: it was not shown, the widget shows its own. side: CRPopupSideAtPoint for a
   menu opened by the mouse, another one for the keyboard. button: the one which is held, 0: none. (_CRTextMenu.m) */
extern BOOL _CRTextMenuShow(NSView *view, NSRect rect, CRPopupSide side, unsigned button);

@interface NSView (CRTextMenu)
/* The last command of that menu: the toolkit's picker of emoji opens at the text */
- (void)_insertEmoji:(id)sender;
@end

@interface NSSlider (CRPeerEvents)
- (void)_peerValueChanged;
@end

/* How far an arrow key moves a slider: 1 in a range of up to 100, else a hundredth of the range (a small range, 0 to 1,
   has no whole numbers in between: a hundredth too) */
extern double _CRSliderStep(double low, double high);

@interface NSButton (CRKeyboard)
/* It is a radio button whose group is moved through with the arrow keys */
- (BOOL)_changesWithArrowKeys;
@end

@interface NSImageView (CRPeerDraw)
/* Paints the view's picture into c, which has its origin at the top left of the view, y pointing down */
- (void)_drawInContext:(CGContextRef)c width:(int)width height:(int)height;
@end

/* --- Text field --- */

@interface NSTextField () {
@public
    BOOL _isLabel;
    BOOL _cellFocused;      /* a field in a table row is being edited (until then it is text which the peer paints) */
    BOOL _settingText;    /* the program is setting the text, which sends no text notifications */
    BOOL _textEditingBegun; /* the user changed the text since the field got focus or Return */
    NSString *_focusText;   /* the text when the field got the focus, which Escape puts back */
    NSString *_lastText;    /* the text before the user's latest change (textShouldBeginEditing: may take it back) */
    BOOL _sessionOpen;      /* the field is edited (it got the focus and nothing ended the edit yet) */
    BOOL _endChecked;       /* the delegate agreed to the end of this edit (it is not asked again) */
    BOOL _valueSent;        /* a cell of a table without views gave what was edited to the table (until the next change) */
    id _cellObject;        /* the value which a field with a formatter stands for (-_setCellObjectValue:) */
    BOOL _editsObject;     /* the text is the editing string for _cellObject, or what the user made of it */
    NSString *_givenText;   /* the text the program set, when the toolkit's control made another one of it... */
    NSString *_givenShown;  /* ...which is this one: as long as the control has it the text is _givenText */
    NSInteger _pendingMovement; /* what moves the user on when the edit ends (NSTextMovement), 0: nothing in particular */
    /* The user's changes of the text are undone with the undo manager of the field (its window's), as the field
       editor's are in AppKit (NSTextField.m, "Undo") */
    id _typingTarget;                        /* the target of the field's registrations (made when first needed) */
    __weak NSUndoManager *_typingUndoManager; /* where they are */
    NSUInteger _typingEnd;                   /* where typing goes on in the step being built, NSNotFound: no typing */
    BOOL _typingPass;                        /* a change of this pass of the run loop is registered already */
    BOOL _applyingUndo;                      /* the text is changed by an undo or redo */
}
/* Escape in a field which is not a cell and has no use for the key itself: the delegate's cancel: command. NO when nothing
   used the key up, then Escape goes on up the responder chain. */
- (BOOL)_cancelUserEditing;
- (void)_sendFieldAction;
- (void)_peerFocused;
- (void)_peerUnfocused;
/* All of the text is selected as at the start of an edit, with its beginning in view */
- (void)_selectForEditing;
/* Return: the edit ends (the end of editing notification, movement Return, also when the text was not changed) unless
   the delegate keeps it going (NO: nothing else may happen with the key, no action). The action follows. */
- (BOOL)_endEditingByReturn;
/* The delegate is asked whether the edit may end (isValidObject, textShouldEndEditing: only when the user changed the
   text); NO keeps the edit going. Asked once per edit. */
- (BOOL)_mayEndEditing;
/* Whether the delegate lets the first change of an edit happen (textShouldBeginEditing:), and what tells that it did */
- (BOOL)_mayBeginEditing;
- (void)_beginTextEditing;
/* What moves the user on when the edit ends next (NSTextMovement), as the key of a cell says */
- (void)_setPendingMovement:(NSInteger)movement;
/* The field is told that the first responder changes away from it (NSWindow) */
- (void)_firstResponderLost;
/* Return ended an edit (the action has been sent): in the cell of a table the table has the focus again */
- (void)_returnPressed;
/* The table the field is a cell of, nil: none */
- (NSTableView *)_cellTable;
/* The field has become a cell of a table (or stopped being one): until it is edited it is text, whose clicks the table
   decides on */
- (void)_cellTableChanged;
/* A key of a field which is the cell of a table (0: Escape, 1: Tab, 2: Shift-Tab): YES when the table took it */
- (BOOL)_tableCellKey:(NSInteger)kind;
/* Tab (1) or Shift-Tab (2) in a field which is not a cell: the edit ends with that movement when the focus moves
   (YES: the key is used up, the delegate handled it or keeps the edit going) */
- (BOOL)_plainFieldTab:(NSInteger)kind;
/* The action a field which is not a cell sends when an edit ends other than by Return (see NSTextField.m) */
- (void)_actionAfterEndOfEdit;
/* A search field's own use of Escape: a text is cleared (YES), an empty field does not use the key. Comes after the
   delegate's cancelOperation: and before the window's Cancel button. */
- (BOOL)_cancelSearchEditing;
/* A command of the field editor (insertNewline:, cancelOperation:, insertTab:, insertBacktab:) is offered to the
   delegate, -control:textView:doCommandBySelector: (with an editor object holding the text): YES when it handled it */
- (BOOL)_delegateDoesCommand:(SEL)command;
/* A field editor object holding the text of the field, which the delegate is given with its commands and questions */
- (NSTextView *)_fieldEditorForDelegate;
/* The value of a field with a formatter: what it shows (the formatter's string for the value) and what it starts an edit
   with (its editing string). The value which an edit ends with is made by the formatter from the text. */
- (void)_setCellObjectValue:(id)value;
/* The next change of the text is an undo step of its own, not a part of the typing before it */
- (void)_endTypingStep;
/* Editing ends without telling anyone, the text stays */
- (void)_forgetEditing;
/* The text is put back as it was when the field got the focus, and editing ends without telling anyone */
- (void)_revertEditing;
@end

@interface NSTextField (CRTextNotifications)
/* Posts the notification (object: the control, no field editor here) and calls the delegate's method of the same
   name, like AppKit's text controls do */
- (void)_postTextNotification:(NSString *)name delegateSelector:(SEL)selector;
- (void)_postTextNotification:(NSString *)name userInfo:(NSDictionary *)userInfo delegateSelector:(SEL)selector;
/* NO: the delegate's control:textShouldBeginEditing: said no and the text is as it was */
- (BOOL)_textChangedByUser;
@end

/* What the peer of a combo box tells (NSTextField.m) */
@interface NSComboBox (CRPeer)
- (void)_peerWillPopUp;
- (void)_peerWillDismiss;
- (void)_peerChoseItemAtIndex:(NSInteger)index;
/* The list is to open. Shows it as a modern menu, where those are in use, tells of it as the three methods above do, and
   returns when it is closed and the choice is made. NO: the peer opens its own. button: the one (CRButton...) which is held,
   0: opened by a key. */
- (BOOL)_showModernList:(unsigned)button;
@end

@interface NSSearchField (CRSignals)
- (void)_searchTextChanged;
- (void)_searchDelayElapsed;
- (void)_sendSearchAction;
/* Return in a search field: the end of the edit and the action (see NSTextField.m) */
- (void)_searchReturnPressed;
@end

/* Whether the action is one of the Edit menu's, which text takes (NSTextField.m) */
extern BOOL _CRIsEditAction(SEL action);

#endif /* APEKITTEN_CRCONTROLS_H */
