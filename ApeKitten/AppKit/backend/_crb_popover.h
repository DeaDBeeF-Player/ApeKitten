/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_popover.h: what the shared popover code (NSPopover.m) asks of the toolkit. The NSPopover keeps the content, the
 * behaviour, the delegate calls and the rect it points at; the backend's popover is a popup with an arrow next to that
 * rect of another peer (the anchor). It reports to the NSPopover with the methods of _CRContainers.h: that it was
 * closed, that the anchor moved, that its window took it with it, and Return and Escape. A popover which the toolkit
 * could not place (no room on any side) is shown over the rect by the backend itself.
 */
#ifndef APEKITTEN_CRB_POPOVER_H
#define APEKITTEN_CRB_POPOVER_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"

@class NSPopover, NSWindow;

NS_ASSUME_NONNULL_BEGIN

/* A popover of the toolkit, opaque to the shared code */
typedef void *CRPopoverPeer;

/* The side of the rect on which a popover goes; top and bottom as on the screen */
typedef NS_ENUM(NSInteger, CRPopoverSide) {
    CRPopoverSideLeft,
    CRPopoverSideRight,
    CRPopoverSideTop,
    CRPopoverSideBottom
};

/* A new popover of the anchor, not shown yet. owner is not retained. modal: a click outside or Escape closes it.
   window: that of the anchor. */
extern CRPopoverPeer _crb_popover_create(NSPopover *owner, CRViewPeer anchor, BOOL modal, BOOL animates,
                                         NSWindow *_Nullable window);
/* Takes it away and frees it; it reports nothing from now on, and the content is let go of */
extern void _crb_popover_destroy(CRPopoverPeer popover);
/* Frees one whose window took it along (after -_peerDestroyed) */
extern void _crb_popover_release(CRPopoverPeer popover);

extern CRViewPeer _Nullable _crb_popover_anchor(CRPopoverPeer popover);
/* The NSPopover whose content contains the widget which has the window's focus, nil if the focus is not in a popover
   (the first responder of the window follows the focus into the popover's views) */
extern NSPopover *_Nullable _crb_popover_owner_of_focus(CRViewPeer focus);
extern void _crb_popover_set_content(CRPopoverPeer popover, CRViewPeer content);
extern void _crb_popover_set_modal(CRPopoverPeer popover, BOOL modal);
extern void _crb_popover_set_animates(CRPopoverPeer popover, BOOL animates);
extern void _crb_popover_set_side(CRPopoverPeer popover, CRPopoverSide side);
/* The rect it points at, in the coordinates of the anchor (y down) */
extern void _crb_popover_point_at(CRPopoverPeer popover, int x, int y, int width, int height);
/* Shows it */
extern void _crb_popover_popup(CRPopoverPeer popover);
/* The program closes it: at once */
extern void _crb_popover_popdown(CRPopoverPeer popover);
/* After a close which was not the program's: a popover which is still up, hidden with its window, goes away too */
extern void _crb_popover_after_close(CRPopoverPeer popover);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_POPOVER_H */
