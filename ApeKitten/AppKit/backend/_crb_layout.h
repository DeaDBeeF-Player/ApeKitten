/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_layout.h: what the shared layout code asks of the toolkit's widgets. A backend implements these functions; its
 * own measure and allocate callbacks go the other way and call the _CRViewLayout* functions of _CRViewLayout.h.
 * Sizes and positions are in points, origin at the top left of the parent widget.
 */
#ifndef APEKITTEN_CRB_LAYOUT_H
#define APEKITTEN_CRB_LAYOUT_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"

/* --- What a widget is --- */

/* Whether the widget is that of a view which hosts the widgets of subviews (NO for NULL and for a control) */
extern BOOL _crb_view_hosts_subviews(CRViewPeer peer);
/* For a widget which hosts subviews: the view's class places them itself (-_layoutSubviewsWidth:height:), so the
   constraint solver of an enclosing view does not look inside */
extern BOOL _crb_view_has_custom_layout(CRViewPeer peer);
/* The widget this one is in, whatever it is, or NULL */
extern CRViewPeer _crb_view_parent(CRViewPeer peer);
/* The widget is what a scroll view scrolls, directly in the scrolled area */
extern BOOL _crb_view_is_scrolled_content(CRViewPeer peer);

/* --- Measuring --- */

/* The minimum and natural size along one axis; forSize is the size along the other one, or -1 */
extern void _crb_view_measure(CRViewPeer peer, BOOL vertical, int forSize, int *minimum, int *natural);
/* The natural height and the first text baseline for it (-1: none; a hidden widget has neither, height 0) */
extern void _crb_view_measure_baseline(CRViewPeer peer, int *natural, int *baseline);
/* Both axes at once, the height for the width the widget prefers */
extern void _crb_view_preferred_size(CRViewPeer peer, int *minWidth, int *minHeight, int *natWidth, int *natHeight);
/* The height of the widget depends on its width (a wrapping label) */
extern BOOL _crb_view_height_depends_on_width(CRViewPeer peer);

/* --- Sizing and placing --- */

/* The smallest size the widget is to ask for, -1: its own */
extern void _crb_view_set_size_request(CRViewPeer peer, int width, int height);
/* Gives the widget its place in its parent view's widget. Nothing happens for a hidden one. Also outside of a layout: what
   it covered and covers now is painted again. */
extern void _crb_view_place(CRViewPeer peer, int x, int y, int width, int height);
/* The widget was given its place outside of a layout, for good: a backend whose places hold only until the next layout asks
   for that of the widget around it, one whose places hold brings what goes with them (native controls) there now */
extern void _crb_view_was_placed(CRViewPeer peer);
/* The size the widget asks for is to be measured again, and the widget placed again */
extern void _crb_view_queue_layout(CRViewPeer peer);
/* The widget (that of a row in a table) asks for no size, and nothing around it goes by it: what is in it is laid out
   without the widgets around it, and when it comes into its parent or leaves it, only that places its children again. A
   backend whose toolkit looks after this itself says NO in the second function, and is told of every change. */
extern void _crb_view_set_layout_inside(CRViewPeer peer, BOOL inside);
extern BOOL _crb_view_has_layout_inside(CRViewPeer peer);

#endif /* APEKITTEN_CRB_LAYOUT_H */
