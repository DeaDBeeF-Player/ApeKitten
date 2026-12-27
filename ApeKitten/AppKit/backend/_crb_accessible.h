/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_accessible.h: what the menus which ApeKitten draws itself tell assistive technology, such as a screen reader
 * (_CRModernMenuReader.m). There is no tree of accessible objects: one object speaks for the row which is chosen in the view of
 * a menu, or of the menu bar, and is said to have the focus. On Windows that is the object of the view's window.
 */
#ifndef APEKITTEN_CRB_ACCESSIBLE_H
#define APEKITTEN_CRB_ACCESSIBLE_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"
#include "CRWindowPeer.h"

NS_ASSUME_NONNULL_BEGIN

@class NSMenuItem;

typedef NS_OPTIONS(NSUInteger, CRAccessibleStates) {
    CRAccessibleChecked = 1 << 0,
    CRAccessibleMixed = 1 << 1,
    CRAccessibleDisabled = 1 << 2,
    CRAccessibleHasSubmenu = 1 << 3,
    CRAccessibleExpanded = 1 << 4, /* the submenu is open */
};

/* Whether anybody listens. Cheap; the system may have to be asked first, so the first answers can be NO. While it is NO none
   of the other functions needs to be called. */
extern BOOL _crb_accessible_has_reader(void);

/* A menu item with this name is chosen in the view, and has the focus, which the system is told each time. shortcut: the item
   whose shortcut the row shows; nil: it shows none. frame: where it is in the view, from its top left (GTK 3; Windows tells
   the place of the window). name: nil: none is chosen any more, and nothing gets the focus. */
extern void _crb_accessible_set_row(CRViewPeer view, NSString *_Nullable name, NSMenuItem *_Nullable shortcut,
                                    CRAccessibleStates states, NSRect frame);

/* A text in the view which is to be spoken now, while the focus stays where it is. nil: it isn't there any more. */
extern void _crb_accessible_say(CRViewPeer view, NSString *_Nullable text);

/* The name of a view with an object of its own: a text field */
extern void _crb_accessible_set_name(CRViewPeer view, NSString *name);

/* Tells the system that the focus is in this view; NULL: where it is in the window, if that is the active one */
extern void _crb_accessible_tell_focus(CRWindowPeer window, CRViewPeer _Nullable view);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_ACCESSIBLE_H */
