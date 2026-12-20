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

/* Puts a control's font on its (possibly new) peer */
@interface NSControl (CRFont)
- (void)_applyFont;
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
@end

@interface NSSlider (CRPeerEvents)
- (void)_peerValueChanged;
@end

@interface NSImageView (CRPeerDraw)
/* Paints the view's picture into c, which has its origin at the top left of the view, y pointing down */
- (void)_drawInContext:(CGContextRef)c width:(int)width height:(int)height;
@end

/* --- Text field --- */

@interface NSTextField () {
@public
    BOOL _isLabel;
    BOOL _cellMode;    /* a plain editable field in a table row: edited like AppKit does */
    BOOL _cellEditing;
    /* A press which may begin the editing of a cell, and where: the backend's */
    BOOL _cellPressReady;
    double _cellPressX;
    double _cellPressY;
    NSString *_cellOriginal; /* the text when editing began, for Escape and for telling whether it changed */
    BOOL _settingText;      /* the program is setting the text, which sends no text notifications */
    BOOL _textEditingBegun; /* the user changed the text since the field got focus or Return */
    NSString *_focusText;   /* the text when the field got the focus, which Escape puts back */
}
/* Escape in a field whose text the user changed: the old text is back and editing ends (the action is not sent).
   NO when there is nothing to cancel, then Escape goes on to the window. */
- (BOOL)_cancelUserEditing;
- (void)_cellMapped;
- (void)_endCellEditing;
- (void)_cancelCellEditing;
- (void)_cellReturnPressed;
- (void)_sendFieldAction;
- (void)_peerFocused;
- (void)_peerUnfocused;
@end

@interface NSTextField (CRCellEditing)
/* Starts editing a plain editable field in a table row; does nothing for other fields */
- (void)_beginCellEditing;
@end

@interface NSTextField (CRTextNotifications)
/* Posts the notification (object: the control, no field editor here) and calls the delegate's method of the same
   name, like AppKit's text controls do */
- (void)_postTextNotification:(NSString *)name delegateSelector:(SEL)selector;
- (void)_textChangedByUser;
- (void)_textEndedEditing;
@end

/* What the peer of a combo box tells (NSTextField.m) */
@interface NSComboBox (CRPeer)
- (void)_peerWillPopUp;
- (void)_peerWillDismiss;
- (void)_peerChoseItemAtIndex:(NSInteger)index;
@end

@interface NSSearchField (CRSignals)
- (void)_searchTextChanged;
- (void)_searchDelayElapsed;
- (void)_sendSearchAction;
@end

/* Whether the action is one of the Edit menu's, which text takes (NSTextField.m) */
extern BOOL _CRIsEditAction(SEL action);

#endif /* APEKITTEN_CRCONTROLS_H */
