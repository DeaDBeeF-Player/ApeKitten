/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_view.h: what the shared view code (NSView.m) asks of the toolkit about the peer of a view. The tree, frames,
 * hit testing, cursor and tracking rects and the order of drawing are the shared code's; a peer only has to follow
 * them. A peer needs no window of its own: it may be a record of parent, rectangle and visibility in a window which
 * draws the whole tree. _crb_layout.h has what the layout code asks (measure, place, parent, queue layout).
 *
 * Points and sizes are in points, a peer's points have their origin at its top left, y pointing down. The other
 * direction: the toolkit allocates a peer through the _CRViewLayout* functions (_CRViewLayout.h), paints it through
 * _CRViewDraw and gives it input through the functions of _CREvents.h.
 *
 * `view` arguments of type void * are the unretained NSView the peer belongs to (they are also passed from -dealloc,
 * where the view must not be retained).
 */
#ifndef APEKITTEN_CRB_VIEW_H
#define APEKITTEN_CRB_VIEW_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include "CRViewPeer.h"

@class NSFont, NSView, NSWindow, NSDraggingSession, NSDraggingItem, NSEvent;

/* --- Life --- */

/* The peer of a plain view: it hosts the peers of subviews, can draw and take input. It is not referenced by anyone
   yet (_crb_view_adopt does). has_draw: the view's class overrides -drawRect:. hasCustomLayout: it places its
   subviews itself. */
extern CRViewPeer _crb_view_create(void *view, BOOL hasDraw, BOOL hasCustomLayout);
/* The view takes its new peer (of any kind: a subclass makes the peer of a control) */
extern void _crb_view_adopt(CRViewPeer peer, void *view);
/* The view goes away: the peer is let go and tells it nothing from now on */
extern void _crb_view_release(CRViewPeer peer, void *view);

/* --- Parent and order --- */

/* Puts child into parent, above the children already there. Nothing happens if parent does not host subviews (a
   control, which looks after its own) or child has a parent. */
extern void _crb_view_add_child(CRViewPeer parent, CRViewPeer child);
/* Moves peer just above (or below) sibling, which is in the same parent; it stays in the parent (and keeps the
   focus) */
extern void _crb_view_restack(CRViewPeer peer, CRViewPeer sibling, BOOL above);
/* Takes the peer out of whatever it is in */
extern void _crb_view_remove_from_parent(CRViewPeer peer);
/* The view's peer is replaced: the new one (adopted) takes the old one's place in whatever that is in, among its
   siblings, with the size and alignment it was given there, and the old one is released. The view's own state (title,
   enabled, hidden, ...) is the caller's to set on the new peer. */
extern void _crb_view_replace_peer(CRViewPeer oldPeer, CRViewPeer newPeer, void *view);

/* --- Frame and visibility --- */

/* The size the peer has been given; 0 or 1 before it has been placed */
extern void _crb_view_size(CRViewPeer peer, int *width, int *height);
/* The children of this peer are to be placed again, its own size being unchanged */
extern void _crb_view_queue_place(CRViewPeer peer);
extern void _crb_view_set_visible(CRViewPeer peer, BOOL visible);
/* Visible itself and in everything it is in */
extern BOOL _crb_view_is_visible(CRViewPeer peer);
/* The peer and all that is in it are painted as one picture with this opacity (1 at first). At 0 nothing of it shows, but it
   keeps its place and its input. A backend may leave native controls which paint themselves opaque in between. */
extern void _crb_view_set_opacity(CRViewPeer peer, CGFloat opacity);
/* The text which shows when the pointer rests over the peer, nil or empty for none. Where the pointer is over a peer
   without one, the text of the nearest peer around it which has one shows (as AppKit does with views). */
extern void _crb_view_set_tooltip(CRViewPeer peer, NSString *toolTip);
/* Shows a tool tip over the peer, with nothing but this text in this font. Where the text goes: textRect, in the points of
   the peer, which may reach over its right edge and that of its window; on the screen it is moved to where all of it
   shows, if there is room. It is there only to be seen: it takes no input, and no focus. There is one at a time.
   NO: nothing shows (the peer is in no window on the screen). */
extern BOOL _crb_expansion_tip_show(CRViewPeer peer, NSString *text, NSFont *font, NSRect textRect);
extern void _crb_expansion_tip_hide(void);

/* --- Invalidating --- */

extern void _crb_view_invalidate(CRViewPeer peer);
/* Only this part of the view (in the widget's own space: the origin at the top left) is to be painted again. A backend
   which cannot invalidate a part invalidates the whole view. */
extern void _crb_view_invalidate_rect(CRViewPeer peer, double x, double y, double width, double height);

/* --- Painting --- */

/* YES: the toolkit keeps what a view in a scroll view draws around the part which shows and moves it into sight when
   the view scrolls, without painting it again (so all of the clip of a paint has to be drawn); NO: a paint of such a
   view needs only the part which shows, the toolkit paints the view again when it scrolls */
extern BOOL _crb_view_paint_keeps_hidden_parts(void);
/* Paints the peer and all that is in it as they look on the screen now, native controls too, into c, which has the origin
   at the top left of the peer, y pointing down. What is behind the peer is not painted: the picture is see-through there.
   Nothing is painted while the peer does not show in a window. */
extern void _crb_view_paint_picture(CRViewPeer peer, CGContextRef c);

/* --- Focus --- */

/* Gives the peer the keyboard focus, also when the user could not give it that */
extern void _crb_view_grab_focus(CRViewPeer peer);
/* What decides whether Tab stops at the view (_CRViewIsKeptFromTab) may have changed */
extern void _crb_view_update_tab_stop(CRViewPeer peer, void *view);
/* If the keyboard focus of the window is on the peer or inside it, the window has none afterwards */
extern void _crb_view_drop_focus(CRViewPeer peer);
/* Paints the toolkit's mark of the keyboard focus for a row of a list (or for the whole list) inside of `rect`, while the
   view paints itself. Nothing is painted when the toolkit shows no focus in the window now: none of its keys was used.
   GTK 4 paints none yet. Returns how many points from the edges of `rect` the mark reaches inside, 0: nothing was painted. */
extern int _crb_view_draw_focus_mark(CRViewPeer peer, CGContextRef c, CGRect rect);

/* --- Points --- */

/* The point of `from` as a point of `to`; NO if the two are not in one window (or cannot be related yet) */
extern BOOL _crb_view_translate_point(CRViewPeer from, CRViewPeer to, double x, double y, double *outX, double *outY);
/* `other` is the peer or inside it */
extern BOOL _crb_view_contains(CRViewPeer peer, CRViewPeer other);
/* The window the peer is in, or nil; for views which are not linked to it through superviews */
extern NSWindow *_crb_view_window(CRViewPeer peer);

/* --- Drag and drop --- */

/* The view accepts drops of these pasteboard types */
extern void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types);
extern void _crb_view_unregister_drag_types(CRViewPeer peer);
/* Starts the toolkit's drag of a session; the items are already on the drag pasteboard */
extern void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items,
                                 NSEvent *event, id source);

#endif /* APEKITTEN_CRB_VIEW_H */
