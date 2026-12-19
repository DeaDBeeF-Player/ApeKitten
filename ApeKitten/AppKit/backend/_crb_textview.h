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

/* Wraps at words. A new peer which nobody references yet (_crb_view_adopt does). */
extern CRViewPeer _crb_text_view_create(void);
extern NSString *_crb_text_view_string(CRViewPeer peer);
extern void _crb_text_view_set_string(CRViewPeer peer, NSString *_Nullable string);
/* Text at the end, with the font (NSFontAttributeName) and colour (NSForegroundColorAttributeName) of attributes */
extern void _crb_text_view_append(CRViewPeer peer, NSString *string, NSDictionary *_Nullable attributes);
extern void _crb_text_view_set_editable(CRViewPeer peer, BOOL editable);
/* Brings the character at the offset into view, -1: the end */
extern void _crb_text_view_scroll_to(CRViewPeer peer, NSInteger offset);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TEXTVIEW_H */
