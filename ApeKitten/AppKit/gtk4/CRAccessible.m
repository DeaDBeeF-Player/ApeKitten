/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRAccessible.m (GTK 4): the menus which tell assistive technology something (backend/_crb_accessible.h) need popup windows,
 * which there are none of. GTK's popovers tell it themselves.
 * APEKITTEN STUB: what is told of a menu with GTK 4 (docs/STUBS.md)
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../backend/_crb_accessible.h"

BOOL _crb_accessible_has_reader(void) { return NO; }

/* None of these is called */

void _crb_accessible_set_row(CRViewPeer view, NSString *name, NSMenuItem *shortcut, CRAccessibleStates states,
                             NSRect frame) {
    (void)view; (void)name; (void)shortcut; (void)states; (void)frame;
}

void _crb_accessible_say(CRViewPeer view, NSString *text) { (void)view; (void)text; }

void _crb_accessible_set_name(CRViewPeer view, NSString *name) { (void)view; (void)name; }
void _crb_accessible_tell_focus(CRWindowPeer window, CRViewPeer view) { (void)window; (void)view; }
