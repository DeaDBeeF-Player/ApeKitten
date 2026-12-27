/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_popup.h: what the shared code of popup windows (_CRPopupWindow.m) asks of the toolkit, and what the toolkit
 * reports back. A popup window has no title bar and no border, lies above the window it belongs to (its owner) and may
 * reach beyond its edges, is in no task bar and never takes the activation or the keyboard focus. Popups are open only
 * during a session: while it lasts the backend gives every mouse and key event of the program to _CRPopupMouseInput and
 * _CRPopupKeyInput first, wherever the pointer is. There is one session at a time.
 *
 * The peer of a popup is a window peer: the functions of _crb_window.h for the content, the size, the scale and the end
 * (_crb_window_set_content, _set_size, _size, _scale, _is_visible, _destroy) are used for it too. The others are not.
 *
 * A platform need not know where its windows are on the screen (Wayland does not). So nothing here is a point on the
 * screen: a popup is placed beside a rectangle of its parent, and the backend says where it went.
 */
#ifndef APEKITTEN_CRB_POPUP_H
#define APEKITTEN_CRB_POPUP_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <AppKit/NSEvent.h>
#include "CRKey.h"
#include "CRViewPeer.h"
#include "CRWindowPeer.h"

/* The side of the rectangle on which a popup is to open. When there is no room it opens on the other side; when there is
   none on that one either, on the side with more room (where the platform decides: on the side asked for), and it is as
   high as there is room. It does not cover the rectangle, except for CRPopupSideRight without room on both sides, and
   CRPopupSideAtPoint. */
typedef NS_ENUM(NSInteger, CRPopupSide) {
    CRPopupSideBelow,   /* below or above, the left edges in line (moved to the left as far as the screen needs it) */
    CRPopupSideRight,   /* right or left of it, the top edges in line (moved up as far as the screen needs it) */
    CRPopupSideAtPoint, /* the top left corner at the rectangle's top right one, or the top right corner at its top left one.
                           The rectangle has no height, and no width or that of the pointer. Moved up as far as the screen
                           needs it, never above the point. */
    CRPopupSideMirrored = 16 /* with one of those above (|): left and right change places, for menus which are read from right
                                to left. Below: the right edges in line. Right: left of it, if there is room. AtPoint: the top
                                right corner first. */
};

/* Where a popup is */
typedef struct {
    BOOL above;     /* CRPopupSideBelow: it opened upwards */
    BOOL left;      /* CRPopupSideRight, AtPoint: it opened to the left */
    CGFloat height; /* of its visible part: less than asked for when there is no more room */
    CGFloat room;   /* the greatest height which would fit there; `height` where the platform does not tell */
} CRPopupPlacement;

/* --- What the shared code asks --- */

/* NO: there are no popups here, and none of the others is called */
extern BOOL _crb_popup_available(void);
/* Whether a popup of the window can be seen through now (rounded corners, a shadow). It can change while the program
   runs: on X11 with the compositing manager. */
extern BOOL _crb_popup_can_be_transparent(CRWindowPeer _Nullable owner);

/* A new popup, not shown; NULL if the toolkit cannot make one. transparent: nothing is painted where its views draw
   nothing. A popup which is not works everywhere, its views have to fill it. window: the NSWindow, not retained.
   (_crb_popup_create is the pop-up button's, _crb_control.h.) */
extern CRWindowPeer _Nullable _crb_popup_window_create(void *_Nonnull window, NSSize size, BOOL transparent);

/* Shows the popup beside rect. parent is the owner of the session or the popup shown last which is still shown;
   parentContent the peer of its content view; rect is in the parent's window coordinates (the origin of the content
   view, Y up). insets are the margins of the popup (its shadow) which do not count: neither for the place nor for the
   room, and the mouse goes through them. _CRPopupPlaced is called before the views are drawn for the first time, during
   this call or later. The popup appears with its views drawn. NO: it could not be shown. */
extern BOOL _crb_popup_show(CRWindowPeer _Nonnull popup, CRWindowPeer _Nonnull parent, CRViewPeer _Nullable parentContent,
                            NSRect rect, CRPopupSide side, NSEdgeInsets insets);
/* Gives a shown popup another size (with the insets) beside the same rectangle, on the side it is on. NO if the platform
   cannot do it: nothing has changed then. Calls _CRPopupPlaced as above. */
extern BOOL _crb_popup_resize(CRWindowPeer _Nonnull popup, NSSize size);
/* Takes it away. The popups which have it as their parent were hidden before. */
extern void _crb_popup_hide(CRWindowPeer _Nonnull popup);
/* The session has done with it, but it stays to be seen until _crb_popup_hide: it gets neither the mouse nor the keys any
   more. Those which have it as their parent went before. The platform may take it away earlier: with its owner, or for a
   popup which is shown next. NO: it cannot stay, and nothing has changed. */
extern BOOL _crb_popup_let_go(CRWindowPeer _Nonnull popup);

/* Whether _crb_popup_set_opacity does something for this popup */
extern BOOL _crb_popup_has_opacity(CRWindowPeer _Nonnull popup);
/* The whole popup, 0 to 1 */
extern void _crb_popup_set_opacity(CRWindowPeer _Nonnull popup, CGFloat opacity);
/* Only this part of the popup is on the screen (its coordinates, Y down), for one which unfolds: its size and its views
   stay as they are. An empty rectangle: all of it. */
extern void _crb_popup_set_shown_part(CRWindowPeer _Nonnull popup, NSRect part);

/* --- One popup for several things which are shown over another popup (-[_CRPopupSession openPiecesFromEdge:upwards:]) --- */

/* Whether the owner's popups can have such a one over them, here and now */
extern BOOL _crb_popup_can_lie_over(CRWindowPeer _Nullable owner);
/* Shows the popup over parent, the one shown last, and to both sides of it as far as the screen goes: from the edge down to
   the end of the screen, or (upwards) from its beginning down to the edge. edge: a distance from the upper edge of the
   owner's content view. _CRPopupPlacedOver tells where it is, before it is drawn for the first time, during this call or
   later. NO: it could not be shown. */
extern BOOL _crb_popup_show_over(CRWindowPeer _Nonnull popup, CRWindowPeer _Nonnull parent, CRWindowPeer _Nonnull owner,
                                 CRViewPeer _Nonnull ownerContent, CGFloat edge, BOOL upwards);
/* What of such a popup is there, in its coordinates, Y down. Elsewhere the mouse goes to what is below, and a popup which
   is not transparent is cut out. */
typedef struct {
    const NSPoint *_Nonnull corners; /* of a polygon */
    NSUInteger count;
    BOOL hasMouse; /* NO: here too the mouse goes to what is below */
} CRPopupPart;
extern void _crb_popup_set_parts(CRWindowPeer _Nonnull popup, const CRPopupPart *_Nullable parts, NSUInteger count);

/* Begins a session: the input goes to the shared code from now on. A mouse button may be down already (the press which
   opens a menu). NO if the system does not give the input to the program; there is no session then. */
extern BOOL _crb_popup_session_begin(CRWindowPeer _Nonnull owner);
/* Ends it. passOn: called from inside of _CRPopupMouseInput for a press in the owner, which the owner is to get after all
   (it closed a menu, and does what it does without one). Popups may still be shown afterwards, and get no input. */
extern void _crb_popup_session_end(BOOL passOn);

/* Runs the event loop until _crb_popup_stop, or until the program ends */
extern void _crb_popup_run(void);
extern void _crb_popup_stop(void);

/* --- What the backend reports --- */

typedef NS_ENUM(NSInteger, CRPopupPlace) {
    CRPopupPlacePopup,  /* in a popup, its insets do not count */
    CRPopupPlaceOwner,  /* in the owner, and in no popup above it */
    CRPopupPlaceOutside /* anywhere else, also in another window of the program */
};

typedef struct {
    NSEventType type; /* a press, a release, a drag, NSEventTypeMouseMoved or NSEventTypeScrollWheel */
    CRPopupPlace place;
    void *_Nonnull window; /* the NSWindow the point belongs to: the popup, else the owner (also for one outside of it) */
    NSPoint point;         /* window coordinates */
    unsigned button;       /* CRButton... of a press, a release and a drag */
    double dx, dy;         /* of the wheel: positive is right and down */
    NSEventModifierFlags flags;
} CRPopupMouse;

/* YES: that was all. NO: the views get the event as they do in any window if it was in a popup, and nobody gets it if it
   was not. */
extern BOOL _CRPopupMouseInput(const CRPopupMouse *_Nonnull mouse);
/* A key, also a modifier key alone. NO: the text field gets it which has the keyboard (the first responder of a popup, if
   it edits text), else nobody. A key which an input method uses for the text it is composing is not told. */
extern BOOL _CRPopupKeyInput(BOOL press, CRKey key, unsigned keycode, NSEventModifierFlags flags);
/* That text appears in the field, or is gone. Not told when the field loses the keyboard. */
extern void _CRPopupComposing(BOOL composing);

extern void _CRPopupPlaced(void *_Nonnull window, CRPopupPlacement placement);
/* The place of one shown with _crb_popup_show_over, and of what is seen of its parent (without the insets), from the upper
   left corner of the owner's content view, Y down */
extern void _CRPopupPlacedOver(void *_Nonnull window, NSRect frame, NSRect parent);

/* The session cannot go on; the backend has not ended anything itself */
typedef NS_ENUM(NSInteger, CRPopupEnd) {
    CRPopupEndByProgram,   /* the caller ended it */
    CRPopupEndDeactivated, /* another window or program became the active one */
    CRPopupEndOwnerGone,   /* the owner was closed, hidden or minimized */
    CRPopupEndDismissed,   /* the system closed the popups or took the input away (on Wayland: a press outside) */
    CRPopupEndTerminated   /* the program ends */
};
extern void _CRPopupSessionBroken(CRPopupEnd reason);

/* For backends which know the screen: the place of a popup of this size (without insets) beside rect in the area, by the
   rules above. The rectangles have Y down. */
extern NSRect _CRPopupPlaceInArea(NSRect rect, NSSize size, CRPopupSide side, NSRect area,
                                  CRPopupPlacement *_Nonnull placement);

#endif /* APEKITTEN_CRB_POPUP_H */
