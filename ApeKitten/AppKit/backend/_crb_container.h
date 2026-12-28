/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_container.h: what the shared container code (NSScrollView.m, NSSplitView.m, NSTabView.m) asks of the toolkit
 * beyond _crb_view.h and _crb_layout.h. A backend without scroll and tab widgets of its own needs little here: a scroll
 * view is a view peer with scrollbars which moves the peer of its content, a split view a plain view peer (its dividers
 * are drawn and dragged by the shared code), a tab view a view peer with a row of tabs which shows one page.
 *
 * A `create` returns a new peer which nobody references yet (_crb_view_adopt does).
 */
#ifndef APEKITTEN_CRB_CONTAINER_H
#define APEKITTEN_CRB_CONTAINER_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"

NS_ASSUME_NONNULL_BEGIN

/* The peer takes extra room which its parent has, both ways */
extern void _crb_view_set_expands(CRViewPeer peer);

/* --- Scroll view --- */

/* Expands, as with _crb_view_set_expands */
extern CRViewPeer _crb_scroll_view_create(void);
/* The one peer which is scrolled, NULL for none */
extern void _crb_scroll_view_set_content(CRViewPeer peer, CRViewPeer _Nullable content);
/* The content (the one which is set) has its natural size on an axis, also when more shows; else it fills what shows, as
   new content does. atBottom: content which is lower than what shows is at the bottom, not at the top. */
extern void _crb_scroll_view_set_fit(CRViewPeer peer, BOOL width, BOOL height, BOOL atBottom);
/* A scroller which is allowed shows when the content does not fit. Without a vertical one the content scrolls up and
   down all the same, without a horizontal one it scrolls to the sides if `sideways` says so; else the scroll view asks
   for the width which the content needs, and gives it no more than what shows. */
extern void _crb_scroll_view_set_scrollers(CRViewPeer peer, BOOL horizontal, BOOL vertical, BOOL sideways);
/* Whether the toolkit scrolls to what gets the keyboard focus in the content (NO: the program does). For a toolkit which
   does that; new content starts with YES. */
extern void _crb_scroll_view_set_scrolls_to_focus(CRViewPeer peer, BOOL scrolls);
/* A frame around the content, so many points wide: 0 none, 1 a line, 2 a groove */
extern void _crb_scroll_view_set_border(CRViewPeer peer, int width);
/* The part of the scroll view where its content shows, from the top left; NO when it is not known */
extern BOOL _crb_scroll_view_viewport(CRViewPeer peer, NSRect *viewport);
/* How far the content is scrolled, from the top left; NO when it is not known */
extern BOOL _crb_scroll_view_offset(CRViewPeer peer, NSPoint *offset);
/* Scrolls the content; an offset beyond it is limited to it */
extern void _crb_scroll_view_scroll_to(CRViewPeer peer, NSPoint offset);
/* YES: a scroll moves what the content has drawn and has only what comes into sight painted. NO: the content is painted
   again (which may be the scrolled peer without the views in it). */
extern BOOL _crb_scroll_view_moves_picture(void);
/* The content which is set will have this size with the next layout, and so much of it will show; it is scrolled to an
   offset which counts on that */
extern void _crb_scroll_view_expect_content_size(CRViewPeer peer, NSSize size, NSSize shown, NSPoint offset);
/* The vertical scroller begins so far below the top of what shows, below the header of a table; what it scrolls stays the
   same. A backend whose scroller has room of its own fills what is above it as the header is drawn. */
extern void _crb_scroll_view_set_scroller_inset(CRViewPeer peer, int top);
/* For the backend: the content has been scrolled (NSScrollView.m) */
extern void _CRScrollViewScrolled(NSView *view);
/* The size of what shows changed, with the size of the scroll view or because a scroller came or went */
extern void _CRScrollViewViewportChanged(NSView *view);

/* --- Split view (the peer is that of a view which places its subviews itself) --- */

/* Shows or hides the peer of a pane. Unlike _crb_view_set_visible this leaves no lasting mark: it is the split view's
   doing, not the program's. */
extern void _crb_split_view_show_pane(CRViewPeer pane, BOOL visible);
/* Like _crb_view_queue_place(peer) for the peer of a split view, when the pane only gets another place there: it keeps its
   size, and nothing in it has to be laid out for that */
extern void _crb_split_view_slide_pane(CRViewPeer peer, CRViewPeer pane);
/* The peer of a split view, whose panes have just been placed outside of a layout pass: lays out what is in them now. For
   a backend where placing a view does not do that. */
extern void _crb_split_view_layout_panes(CRViewPeer peer);
/* The peer of a split view: the dividers take presses on their grab margin, which lies on the panes. For a toolkit which
   gives a press to the control under the pointer (GTK 4) and not to the view found by hit testing from the top. The
   backend calls back with mouseDown:, mouseDragged: and mouseUp: of the split view (_CRViewMouseDown...) for such a
   press; a toolkit which hit tests from the top has nothing to do. */
extern void _crb_split_view_grab_dividers(CRViewPeer peer, void *splitView);
/* The peer cuts off what it or its children draw outside of it */
extern void _crb_view_set_clips(CRViewPeer peer);
/* The shape of the pointer over the peer, a CSS cursor name; NULL for the default one */
extern void _crb_view_set_cursor(CRViewPeer peer, const char *_Nullable name);

/* --- Tab view. The backend keeps the pages and which of them is shown; the user picks with the tabs. --- */

extern CRViewPeer _crb_tab_view_create(void);
/* The NSTabView of the peer, unretained; NULL when it is going away */
extern void _crb_tab_view_set_owner(CRViewPeer peer, void *_Nullable tabView);
/* Implemented by the shared code (NSTabView.m), for the backend to call with that owner: the user picked a tab. The
   shared code then calls _crb_tab_view_select with what is to be shown. */
extern void _CRTabViewPageSwitched(void *tabView, NSInteger index);
extern void _crb_tab_view_set_label(CRViewPeer peer, NSInteger index, NSString *label);
/* position: an NSTabPosition, border: an NSTabViewBorderType */
extern void _crb_tab_view_set_style(CRViewPeer peer, NSInteger position, NSInteger border);
/* How far inside the frame a page is, and the alignment rect; each top, left, bottom, right, all 0 when not set */
extern void _crb_tab_view_insets(CRViewPeer peer, CGFloat content[_Nonnull 4], CGFloat alignment[_Nonnull 4]);
/* The tab at a point from the top left of the peer, -1: none */
extern NSInteger _crb_tab_view_item_at(CRViewPeer peer, double x, double y);
/* page: the peer of the item's view, NULL for an empty page. index: -1 at the end. */
extern void _crb_tab_view_insert(CRViewPeer peer, CRViewPeer _Nullable page, NSString *_Nullable label,
                                 NSInteger index);
extern void _crb_tab_view_remove(CRViewPeer peer, NSInteger index);
extern void _crb_tab_view_select(CRViewPeer peer, NSInteger index);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_CONTAINER_H */
