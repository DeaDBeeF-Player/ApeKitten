/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _cr_events_gtk.h: translation between GDK key values and states and those of the shared event code (CREvents.m) */
#ifndef APEKITTEN_CR_EVENTS_GTK_H
#define APEKITTEN_CR_EVENTS_GTK_H

#include "_cr_gtk.h"
#import "../backend/_crb_events.h"

extern CRKey _CRKeyFromGdk(guint keyval);
/* The key value of a key which is named or typed as a character, GDK_KEY_VoidSymbol for CRKeyNone */
extern guint _CRGdkKeyvalFromKey(CRKey key);
extern NSEventModifierFlags _CRModifierFlagsFromGdk(GdkModifierType state);
/* The state of the modifier keys held for the flags (Caps Lock is no part of it) */
extern GdkModifierType _CRGdkStateFromModifierFlags(NSEventModifierFlags flags);
/* A key of a window goes down or up: GDK does not say that a press is a repeat of a key which is held, it is one when
   there was no release before it. The release can go to another window, so a change of the active one ends the hold. */
extern void _CRGtkKeyWentDown(guint keycode);
extern void _CRGtkKeyWentUp(guint keycode);
extern void _CRGtkForgetHeldKey(void);
#if CR_GTK == 3
/* gdk_keymap_get_entries_for_keycode. The tests set another one, which answers as GDK does on Wayland. */
extern gboolean (*_cr_gtk_keymap_entries)(GdkKeymap *keymap, guint keycode, GdkKeymapKey **keys, guint **keyvals, gint *count);
#endif

#endif /* APEKITTEN_CR_EVENTS_GTK_H */
