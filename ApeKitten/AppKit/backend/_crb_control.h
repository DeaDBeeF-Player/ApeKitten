/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_control.h: what the shared control code (NSControl.m, NSButton.m, NSSlider.m, NSTextField.m,
 * NSProgressIndicator.m, NSImageView.m, NSBox.m) asks of the toolkit. A control's peer is the peer of its view
 * (CRViewPeer): the backend makes one of the kind asked for, and the functions of _crb_view.h and _crb_layout.h work on
 * it as on any other. The control keeps the state, the target and the action; the peer shows the state and tells what
 * the user did by calling the methods of _CRControls.h.
 *
 * A `create` returns a new peer which nobody references yet (_crb_view_adopt does). `view` and `field` arguments of
 * type void * are the unretained object the peer belongs to (also passed from -dealloc, where it must not be retained).
 * What the program changes through a function here is not reported back as a change made by the user, unless said
 * otherwise.
 */
#ifndef APEKITTEN_CRB_CONTROL_H
#define APEKITTEN_CRB_CONTROL_H

#import <AppKit/AppKit.h>
#include "CRViewPeer.h"

NS_ASSUME_NONNULL_BEGIN

/* --- Any control --- */

extern void _crb_control_set_enabled(CRViewPeer peer, BOOL enabled);
/* The font of whatever text the control shows; nil: the toolkit's own */
extern void _crb_control_set_font(CRViewPeer _Nullable peer, NSFont *_Nullable font);

/* --- Buttons: a push button, a check box, a radio button. A click calls -[NSButton _peerClicked] (not the switching
   off of a radio button which another one of its group replaces). --- */

extern CRViewPeer _crb_button_create(void *view);
extern CRViewPeer _crb_check_create(void *view, BOOL radio);
/* A click made by the program, done when the call returns; nothing for a disabled button */
extern void _crb_button_perform_click(CRViewPeer _Nullable peer);

/* A push button */
extern void _crb_button_set_label(CRViewPeer peer, NSString *label);
extern void _crb_button_set_circular(CRViewPeer peer, BOOL circular);
extern void _crb_button_set_framed(CRViewPeer peer, BOOL framed);
/* The button Return presses looks it */
extern void _crb_button_set_default(CRViewPeer peer, BOOL isDefault);
/* The picture, with the title next to it when there is one; no picture: the title alone */
extern void _crb_button_set_content(CRViewPeer peer, NSImage *_Nullable image, NSString *_Nullable title);

/* A check box or a radio button */
extern void _crb_check_set_title(CRViewPeer peer, NSString *_Nullable title);
extern BOOL _crb_check_is_on(CRViewPeer peer);
/* notify: a change to "on" or "off" is reported like a click */
extern void _crb_check_set_on(CRViewPeer peer, BOOL radio, BOOL on, BOOL notify);
/* The radio button joins the exclusive group of `leader`; NULL: it leaves its group */
extern void _crb_radio_join(CRViewPeer peer, CRViewPeer _Nullable leader);

/* --- Popup button: a list of titles of which one is shown. The user's choice calls
   -[NSPopUpButton _peerSelectionChanged] (changes made by the program may call it too, the button tells them apart).
   --- */

extern CRViewPeer _crb_popup_create(void *view);
/* -1 for none */
extern NSInteger _crb_popup_selected(CRViewPeer peer);
/* first: the list was empty before; the item becomes the selected one */
extern void _crb_popup_add(CRViewPeer peer, NSString *title, BOOL first);
/* count: how many items there are */
extern void _crb_popup_remove_all(CRViewPeer peer, NSUInteger count);
extern void _crb_popup_select(CRViewPeer peer, NSInteger index);

/* --- Slider. The user's changes call -[NSSlider _peerValueChanged]; scrolling over it calls -scrollWheel: and does
   not move the slider by itself. --- */

extern CRViewPeer _crb_slider_create(void *view);
extern void _crb_slider_set_vertical(CRViewPeer peer, BOOL vertical); /* the maximum of a vertical one is at the top */
extern void _crb_slider_set_range(CRViewPeer peer, double low, double high, double value);
extern void _crb_slider_set_value(CRViewPeer peer, double value);
extern double _crb_slider_value(CRViewPeer peer);

/* --- Text fields: a label (static text, never edited) or an entry. An entry calls, in this order on Return,
   -_textEndedEditing, -_sendFieldAction and -_cellReturnPressed; -_textChangedByUser for each edit (also for the
   program's own, the field tells them apart); -_peerFocused and -_peerUnfocused. --- */

extern CRViewPeer _crb_label_create(void);
extern CRViewPeer _crb_field_create(void *field);
/* An entry which is a search field: calls -_searchTextChanged, -_searchDelayElapsed (a moment after the last key
   press) and -_sendSearchAction (Return) instead */
extern CRViewPeer _crb_search_field_create(void *field);
/* The text of an entry is not shown (a password) */
extern void _crb_field_set_secure(CRViewPeer peer);

extern NSString *_crb_field_text(CRViewPeer peer, BOOL isLabel);
/* YES if the text of an entry is not what it was (NO for a label) */
extern BOOL _crb_field_set_text(CRViewPeer peer, BOOL isLabel, NSString *_Nullable text);
extern void _crb_label_set_wrap(CRViewPeer peer);
extern void _crb_field_set_alignment(CRViewPeer peer, BOOL isLabel, NSTextAlignment alignment);
extern NSString *_Nullable _crb_field_placeholder(CRViewPeer peer);
extern void _crb_field_set_placeholder(CRViewPeer peer, NSString *_Nullable placeholder);
extern NSString *_Nullable _crb_search_field_placeholder(CRViewPeer peer);
extern void _crb_search_field_set_placeholder(CRViewPeer peer, NSString *_Nullable placeholder);
extern void _crb_field_set_editable(CRViewPeer peer, BOOL editable);
/* The width an entry needs to show its text */
extern int _crb_field_text_width(CRViewPeer peer);
/* The room a label (and a field which looks like one) leaves at its left and right: its frame is that much wider than
   the rect layout aligns. 2 on macOS; 0 where the toolkit's labels have none. */
extern int _crb_label_padding(void);

typedef NS_ENUM(NSInteger, CRFieldWidth) {
    CRFieldWidthDefault,   /* the toolkit's own wish for an entry */
    CRFieldWidthAsAsked,   /* no wish of its own: as wide as the width it is given */
    CRFieldWidthShrinkable /* may be made narrower than the toolkit's wish, which stays its natural width */
};
extern void _crb_field_set_width(CRViewPeer peer, CRFieldWidth width);

/* How an entry looks and takes part. plain: nothing which makes it look like an entry. inert: neither focus nor
   pointer. idleCell: a table cell which is not being edited: no focus, the pointer goes to its row. */
extern void _crb_field_set_look(CRViewPeer peer, BOOL plain, BOOL inert, BOOL idleCell);

/* A label in a row whose background is the emphasized selection shows the selection's text colour. The backend which
   asks the field when it paints (Windows) has nothing to do here. */
extern void _crb_field_set_on_emphasized(CRViewPeer peer, BOOL on);

/* --- The Edit menu's cut:, copy:, paste:, selectAll:, delete:, undo: and redo: on the text of a field or a text
   view --- */

/* Whether the action is available now */
extern BOOL _crb_edit_validate(CRViewPeer _Nullable peer, SEL action);
extern void _crb_edit_perform(CRViewPeer _Nullable peer, SEL action);

/* --- A text field as the cell of a table. The field keeps the state (NSTextField.m); the backend starts the editing
   the user asks for (-_beginCellEditing) and ends it (-_endCellEditing, -_cancelCellEditing). --- */

/* The entry is in a row of a table */
extern BOOL _crb_field_is_in_table(CRViewPeer peer);
/* Text of a row which is never edited: the pointer and the focus go to the row */
extern void _crb_cell_set_table_text(CRViewPeer peer);
/* The field becomes an editable cell of its table, or stops being one */
extern void _crb_cell_enter(CRViewPeer peer, void *field);
extern void _crb_cell_leave(CRViewPeer peer, BOOL editable);
/* Before the field starts to be edited: ends the editing of another one and notes this one as the edited one */
extern void _crb_cell_will_begin(CRViewPeer peer, NSTextField *field);
/* The entry takes the focus, with all of its text selected */
extern void _crb_cell_begin(CRViewPeer peer);
/* The entry is inert again. wasEditing: the focus, when it is on the entry, goes back to the table; then YES if the
   field has to give up being the first responder. */
extern BOOL _crb_cell_end(CRViewPeer peer, void *field, BOOL wasEditing);
/* The field goes away */
extern void _crb_field_release(CRViewPeer peer, void *field);

/* --- Combo box: a text field with a list of values to choose from --- */

/* A field peer (the calls for fields above apply to it). A backend without a list makes a plain field and ignores the
   rest. It tells the field of the list opening and closing and of the item the user chose (-_peerWillPopUp,
   -_peerWillDismiss, -_peerChoseItemAtIndex:, of NSComboBox). */
extern CRViewPeer _crb_combo_box_create(void *comboBox);
extern void _crb_combo_box_set_items(CRViewPeer peer, NSArray<NSString *> *titles);
/* The item marked in the list, -1: none. The text is not changed. */
extern void _crb_combo_box_select(CRViewPeer peer, NSInteger index);
/* How many items the list shows before it scrolls */
extern void _crb_combo_box_set_visible_items(CRViewPeer peer, NSInteger count);

/* --- Spinner --- */

extern CRViewPeer _crb_spinner_create(void); /* hidden */
extern void _crb_spinner_set_visible(CRViewPeer peer, BOOL visible);
extern void _crb_spinner_set_running(CRViewPeer peer, BOOL running);

/* --- Box --- */

extern CRViewPeer _crb_separator_create(void);
/* What kind of widget a peer is, for messages */
extern NSString *_crb_view_kind_name(CRViewPeer peer);
/* The new peer (of a separator or of a view) takes the place of the old one, which is let go. parent: what the old one
   is in, or NULL. hidden, width, height: the view's state for the new peer (a size of 0: none asked). */
extern void _crb_box_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, NSView *view, CRViewPeer _Nullable parent,
                                  BOOL hidden, int width, int height);

/* --- Segmented control: buttons in a row, numbered from 0, on or off. A click calls -[NSSegmentedControl
   _segmentClicked:], which may also come for a segment switched by the functions here (the control tells them apart).
   --- */

extern CRViewPeer _crb_segmented_create(void);
/* Replaces the segments by count new ones, off and without a title. selectOne: they are a group of which one is on. */
extern void _crb_segmented_set_count(CRViewPeer peer, NSSegmentedControl *control, NSInteger count, BOOL selectOne);
/* The control goes away: the segments tell it nothing from now on */
extern void _crb_segmented_release(CRViewPeer peer, void *control);
/* The segment functions do nothing (return NO) for a segment which there is not */
extern void _crb_segment_set_label(CRViewPeer peer, NSInteger segment, NSString *_Nullable label);
extern BOOL _crb_segment_is_on(CRViewPeer peer, NSInteger segment);
extern void _crb_segment_set_on(CRViewPeer peer, NSInteger segment, BOOL on);
/* For a selectOne control whose toolkit does not keep the group by itself: the user clicked `segment`, which stays
   on alone / the others go off before the program switches `segment` on */
extern void _crb_segmented_keep_one(CRViewPeer peer, NSInteger segment);
extern void _crb_segmented_turn_off_others(CRViewPeer peer, NSInteger segment);
/* 0: as wide as it needs */
extern void _crb_segment_set_width(CRViewPeer peer, NSInteger segment, CGFloat width);
extern void _crb_segment_set_tooltip(CRViewPeer peer, NSInteger segment, NSString *_Nullable toolTip);
/* The picture in place of the title; the title when there is none */
extern BOOL _crb_segment_set_image(CRViewPeer peer, NSInteger segment, NSImage *_Nullable image, NSString *label);
/* Makes the pictures again (the theme changed) */
extern void _crb_segmented_refresh_images(CRViewPeer peer);
extern void _crb_segment_set_enabled(CRViewPeer peer, NSInteger segment, BOOL enabled);

/* --- Color well: a button showing a colour, which the user picks in a dialog. That calls
   -[NSColorWell _peerColorChanged] (changes made by the program may call it too). --- */

extern CRViewPeer _crb_color_well_create(void *well);
extern void _crb_color_well_set_color(CRViewPeer peer, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
extern BOOL _crb_color_well_color(CRViewPeer peer, CGFloat *red, CGFloat *green, CGFloat *blue, CGFloat *alpha);

/* --- Image view: paints with -[NSImageView _drawInContext:width:height:]; a secondary click reaches the view --- */

extern CRViewPeer _crb_image_view_create(NSView *view);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_CONTROL_H */
