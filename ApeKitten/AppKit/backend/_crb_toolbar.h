/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_toolbar.h: what the shared toolbar code (NSToolbar.m) asks of the toolkit. The toolbar is a view of the shared
 * code which places its items itself; the backend only gives the peers of the bar and of the items their looks.
 */
#ifndef APEKITTEN_CRB_TOOLBAR_H
#define APEKITTEN_CRB_TOOLBAR_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"

@class NSImage, NSToolbar;

NS_ASSUME_NONNULL_BEGIN

/* Whether the widget takes the free width of what it is in (the bar does, an item does not: the bar places it). Neither
   takes free height. */
extern void _crb_toolbar_set_expands(CRViewPeer peer, BOOL horizontally);

/* The system's button which shows and hides the sidebar */
extern void _crb_toolbar_style_sidebar_toggle(CRViewPeer peer);
/* The peer of a push button which is made for an item without a view of its own */
extern void _crb_toolbar_style_button(CRViewPeer peer);
/* Shows the picture above the label in such a button. NO if the picture cannot be shown. */
extern BOOL _crb_toolbar_button_set_picture(CRViewPeer peer, NSImage *image, NSString *_Nullable label);
/* A click on the button selects the item in the toolbar (after the button's own action). toolbar is not retained. */
extern void _crb_toolbar_button_selects(CRViewPeer peer, NSToolbar *toolbar, NSString *identifier);
/* Shows the item as the selected one, or not; also when the theme's colours have changed */
extern void _crb_toolbar_item_set_selected(CRViewPeer peer, BOOL selected);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TOOLBAR_H */
