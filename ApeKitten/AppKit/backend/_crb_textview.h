/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_textview.h: what the shared text view code (NSTextView.m) asks of the toolkit: a multi line text widget which
 * holds the text. The Edit menu's actions on it are those of a text field (_crb_edit_validate and _crb_edit_perform of
 * _crb_control.h); a backend whose widget can undo adds -undo: and -redo: to NSTextView itself.
 */
#ifndef APEKITTEN_CRB_TEXTVIEW_H
#define APEKITTEN_CRB_TEXTVIEW_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"

NS_ASSUME_NONNULL_BEGIN

@class NSColor, NSFont;

/* Wraps at words. A new peer which nobody references yet (_crb_view_adopt does). */
extern CRViewPeer _crb_text_view_create(void);
extern NSString *_crb_text_view_string(CRViewPeer peer);
extern void _crb_text_view_set_string(CRViewPeer peer, NSString *_Nullable string);
/* Text at the end, with the font (NSFontAttributeName), colour (NSForegroundColorAttributeName) and paragraph style
   (NSParagraphStyleAttributeName) of attributes. The view stays where it is scrolled; a selection which is an insertion
   point at the end moves with the end. */
extern void _crb_text_view_append(CRViewPeer peer, NSString *string, NSDictionary *_Nullable attributes);
extern void _crb_text_view_set_editable(CRViewPeer peer, BOOL editable);
/* Brings the character at the offset into view, -1: the end */
extern void _crb_text_view_scroll_to(CRViewPeer peer, NSInteger offset);
/* The font and colour of all the text there is and of text given without attributes; nil: the system's */
extern void _crb_text_view_set_font(CRViewPeer peer, NSFont *_Nullable font);
extern void _crb_text_view_set_text_color(CRViewPeer peer, NSColor *_Nullable color);
/* nil: none of its own */
extern void _crb_text_view_set_background(CRViewPeer peer, NSColor *_Nullable color);
/* NSTextView's textContainerInset */
extern void _crb_text_view_set_inset(CRViewPeer peer, CGFloat width, CGFloat height);
/* findable: -performFindPanelAction: searches it */
extern void _crb_text_view_set_options(CRViewPeer peer, BOOL selectable, BOOL allowsUndo, BOOL findable);
/* The selection, in the indexes of the string. NO: the backend does not tell.
   ALL INDEXES, OFFSETS AND RANGES OF THIS HEADER (selection, scroll_to) ARE UTF-16 UNITS of the string, as NSString
   counts them: an emoji is two, a line break CR LF is two. The backend converts to what its widget counts (GTK: code
   points; Windows: UTF-16 units with CR LF as one). An index between the two halves of an emoji is taken as after the
   emoji (a selection never starts or ends inside one; a range which is only the low half is empty); an index or a
   length past the end is the end. */
extern BOOL _crb_text_view_selection(CRViewPeer peer, NSRange *range);
extern void _crb_text_view_set_selection(CRViewPeer peer, NSRange range);
/* For a view which is what a scroll view shows and which scrolls itself: the part of the whole text which shows, from
   its top, and the height of the whole text (at least that of the part). NO otherwise, or when it has no size yet. */
extern BOOL _crb_text_view_visible_rect(CRViewPeer peer, NSRect *visible, CGFloat *contentHeight);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TEXTVIEW_H */
