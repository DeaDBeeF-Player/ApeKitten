/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_events.h: what the shared event code asks of the toolkit. A backend implements these functions; the input
 * itself goes the other way, the backend calls the dispatch functions of _CREvents.h.
 */
#ifndef APEKITTEN_CRB_EVENTS_H
#define APEKITTEN_CRB_EVENTS_H

#import <Foundation/Foundation.h>
#import <AppKit/NSEvent.h>
#include "CRKey.h"
#include "CRViewPeer.h"

@class NSView;

/* --- The input devices --- */

/* The pointer on the screen, Y up from the bottom of the primary monitor; NO if the toolkit cannot tell */
extern BOOL _crb_pointer_on_screen(NSPoint *point);
/* The buttons the pointer device reports as held, as +[NSEvent pressedMouseButtons] numbers them */
extern NSUInteger _crb_pressed_mouse_buttons(void);
/* The modifier keys held now */
extern NSEventModifierFlags _crb_modifier_flags(void);

/* Runs one iteration of the event loop, waiting until there is something to do */
extern void _crb_wait_for_event(void);

/* --- Characters and keys --- */

/* The lower case key of a key which types a letter, else the key itself */
extern CRKey _crb_key_to_lower(CRKey key);
extern BOOL _crb_char_is_upper(uint32_t c);
extern uint32_t _crb_char_to_lower(uint32_t c);
/* The scan code of the PC keyboard (set 1, with 0x100 for an extended key) of a hardware key code as the backend gives
   it to the dispatch functions, 0 if it has none */
extern unsigned _crb_scan_code(unsigned keycode);
/* The key to look for a shortcut (a key equivalent of a menu item, the editing keys of a text field) when Control or
   Command is held: the Latin letter, digit or punctuation mark at the place of the physical key (`keycode` as the
   backend gives it) when the layout types another script (Cyrillic, Greek, Hebrew, ...), else `key` itself. The event
   keeps the key the layout typed. */
extern CRKey _crb_shortcut_key(CRKey key, unsigned keycode, NSEventModifierFlags flags);
/* What the hardware key which typed `key` with Shift types without it ("/" for "?" on a US keyboard); `key` itself if
   that is not known */
extern CRKey _crb_key_without_shift(CRKey key, unsigned keycode);
/* The letters of other scripts than Latin (code points) which the hardware key types without Shift in the keyboard
   layouts which are installed, whichever is active: ф for the key of A with a Russian one. The number of them, at most
   `max`, which is also 0 where the layouts are not known. */
extern NSUInteger _crb_letters_in_layouts(unsigned keycode, uint32_t *letters, NSUInteger max);
/* Whether the layout with which the hardware key typed `key` has the letters of another script than Latin. For the keys
   whose characters don't tell it: a Russian layout has "." and "," where a US one has "/" and "?". */
extern BOOL _crb_layout_has_other_script(CRKey key, unsigned keycode);

/* --- The widget with the keyboard focus ---
   `focus` is what the backend gave to _CRWindowKeyPressed, NULL if no widget has the focus. */

/* The view of the widget, or the nearest one around it, or nil */
extern NSView *_crb_focus_view(CRViewPeer focus);
/* The focus is in a text field or a text view, which do their own cut, copy, paste, select all and undo */
extern BOOL _crb_focus_is_editing_text(CRViewPeer focus);
/* Bare keys belong to the focus: text is being typed, or an open popup has the keys */
extern BOOL _crb_focus_is_typing(CRViewPeer focus);
/* Escape (escape YES) or Return is the focus widget's own, not a button of the window: an open popup, a text view or
   a focused button (Return), a table which edits a cell on Return, a cell being edited */
extern BOOL _crb_focus_keeps_key(CRViewPeer focus, BOOL escape);

#endif /* APEKITTEN_CRB_EVENTS_H */
