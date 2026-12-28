/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_window.h: what the shared window code (NSWindow.m, NSScreen.m, NSCursor.m) asks of the toolkit. The life cycle,
 * the delegates, key and main window, the first responder, sheets and their order are the shared code's; a window peer
 * is the toolkit's toplevel with what it shows of its own around the content (menu bar, toolbar). The other direction:
 * the toolkit tells a window what happened to it through the _CRWindow* functions of _CRWindow.h, and gives it input
 * through the functions of _CREvents.h.
 *
 * Sizes are in points and are those of the window without the title bar and borders the system draws: the menu bar and
 * toolbar are inside them. A peer is never NULL in a call unless the function says it may be.
 *
 * `window` arguments of type void * are the unretained NSWindow the peer belongs to (they are also passed from
 * -dealloc, where the window must not be retained).
 */
#ifndef APEKITTEN_CRB_WINDOW_H
#define APEKITTEN_CRB_WINDOW_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include "CRViewPeer.h"
#include "CRWindowPeer.h"

@class NSMenu, NSToolbar;

/* --- Life --- */

/* A new window, not shown; NULL if the toolkit cannot make one. When the toolkit destroys it on its own, the peer is
   gone after _CRWindowPeerDestroyed. */
extern CRWindowPeer _Nullable _crb_window_create(void *_Nonnull window, NSSize contentSize, BOOL resizable);
/* Whether the title bar has a close button (it has for a new window). otherButtons: the window can be minimized or
   resized, so there are other buttons, and the close button may stay with them, disabled. */
extern void _crb_window_set_closable(CRWindowPeer _Nonnull peer, BOOL closable, BOOL otherButtons);
/* The NSWindow goes away: the window is destroyed and tells it nothing from now on */
extern void _crb_window_destroy(CRWindowPeer _Nonnull peer, void *_Nonnull window);
/* The peer of the view around the chrome and the content (contentView.superview), a reference of its own for the view
   which gets it (released with _crb_view_release) */
extern CRViewPeer _Nullable _crb_window_retain_root_peer(CRWindowPeer _Nonnull peer);

/* --- Title and size --- */

extern void _crb_window_set_title(CRWindowPeer _Nonnull peer, NSString *_Nullable title);
/* The icon of the window (NSApplication's applicationIconImage), also for a new window; NULL: the icon of the program's
   file, or the toolkit's own. Not every toolkit has window icons: the GTK backends leave them to the icon theme. */
extern void _crb_window_set_icon(CRWindowPeer _Nonnull peer, CGImageRef _Nullable image);
/* The size the window is to have, shown or not. All three without a title bar and shadow, also where the toolkit draws
   them inside its window. */
extern void _crb_window_set_size(CRWindowPeer _Nonnull peer, int width, int height);
/* The same after the window got another content: it need not have the size before the next layout (as in AppKit), and does
   not get it when another size is set or an animation of its frame begins until then */
extern void _crb_window_fit(CRWindowPeer _Nonnull peer, int width, int height);
extern void _crb_window_set_min_size(CRWindowPeer _Nonnull peer, int width, int height);
/* YES: from now on the window gets another place and size for each picture (_crb_window_move_to, then _crb_window_set_size),
   and is to be painted before the next ones; NO: before the last of them, or when they have ended in another way */
extern void _crb_window_set_animated(CRWindowPeer _Nonnull peer, BOOL animated);
/* The whole window with its title bar, 0 (not to be seen) to 1. Not for the popup windows (_crb_popup_set_opacity). It
   does nothing where the desktop does not blend windows. */
extern void _crb_window_set_opacity(CRWindowPeer _Nonnull peer, CGFloat opacity);
/* The largest size the user can give the window, 0: no limit in this direction. The room which the content needs wins
   over it. Not every toolkit can do it: then the user can make the window larger. */
extern void _crb_window_set_max_size(CRWindowPeer _Nonnull peer, int width, int height);
/* The size it has; 0 before it has one */
extern void _crb_window_size(CRWindowPeer _Nonnull peer, int *_Nonnull width, int *_Nonnull height);

/* --- Show, hide, state --- */

/* Shows the window, raised and active */
extern void _crb_window_present(CRWindowPeer _Nonnull peer);
/* Shows the window raised, without activating it (the keyboard focus stays where it is); `floating` keeps it above the
   other windows where the toolkit and the window manager allow that */
extern void _crb_window_present_inactive(CRWindowPeer _Nonnull peer, BOOL floating);
/* Whether the window may become the active one: NO for a window which -canBecomeKeyWindow refuses (no click and no
   window manager focus gives it the keys) */
extern void _crb_window_set_accepts_key(CRWindowPeer _Nonnull peer, BOOL accepts);
extern void _crb_window_hide(CRWindowPeer _Nonnull peer);
extern BOOL _crb_window_is_visible(CRWindowPeer _Nonnull peer);
/* The window stays above the owner (NULL: no owner any more) and is minimized with it; it outlives the owner. For a
   window which is not shown. */
extern void _crb_window_set_owner(CRWindowPeer _Nonnull peer, CRWindowPeer _Nullable owner);
/* The window is the active one of the desktop */
extern BOOL _crb_window_is_active(CRWindowPeer _Nonnull peer);
extern void _crb_window_minimize(CRWindowPeer _Nonnull peer);
extern void _crb_window_toggle_zoom(CRWindowPeer _Nonnull peer);
extern BOOL _crb_window_is_zoomed(CRWindowPeer _Nonnull peer);
extern void _crb_window_toggle_fullscreen(CRWindowPeer _Nonnull peer);
/* The window fills the screen now (as far as the window manager has made it so) */
extern BOOL _crb_window_is_fullscreen(CRWindowPeer _Nonnull peer);

/* --- Chrome: what the window shows around the content --- */

/* Makes the chrome again and puts the content in: menu (nil: no menu bar), toolbar (nil: none) and the peer of the
   content view (NULL: none). The array keeps what the toolbar's items need to stay alive, it is emptied first. */
extern void _crb_window_set_chrome(CRWindowPeer _Nonnull peer, NSMenu *_Nullable menu, NSToolbar *_Nullable toolbar,
                                   NSMutableArray *_Nonnull toolbarItems, CRViewPeer _Nullable content);
/* Replaces only the content (the peer of the content view, NULL: none); menu bar and toolbar are left alone */
extern void _crb_window_set_content(CRWindowPeer _Nonnull peer, CRViewPeer _Nullable content);
/* Replaces only the menu bar */
extern void _crb_window_set_menu(CRWindowPeer _Nonnull peer, NSMenu *_Nullable menu);
/* Puts a view above the toolbar, in the place of the menu bar; NULL: takes it away. It has the width of the window, and
   the height it asks for, which is part of the chrome's. _crb_window_set_chrome and _crb_window_set_menu take it away
   too. Only called where there are popup windows (_crb_popup.h). */
extern void _crb_window_set_menu_view(CRWindowPeer _Nonnull peer, CRViewPeer _Nullable view);
/* NO: the menu bar, either kind, now or later, takes no room; the window keeps its size, and the content gets the room. YES:
   the bar has its place in the window when this returns. A new window shows it. */
extern void _crb_window_set_menu_visible(CRWindowPeer _Nonnull peer, BOOL visible);
/* The keyboard goes to the toolkit's own menu bar, as with F10; _CRMenuBarWasLeft is called when the user has left it. NO: it
   can't be, or there is none */
extern BOOL _crb_window_enter_menu(CRWindowPeer _Nonnull peer);
/* The user is in the toolkit's own menu bar now, or is about to be after _crb_window_enter_menu */
extern BOOL _crb_window_is_in_menu(CRWindowPeer _Nonnull peer);
extern void _crb_window_set_toolbar_visible(CRWindowPeer _Nonnull peer, BOOL visible);
/* The height the chrome takes above the content */
extern CGFloat _crb_window_chrome_height(CRWindowPeer _Nonnull peer);
/* The least width the chrome needs: the window does not get narrower */
extern CGFloat _crb_window_chrome_width(CRWindowPeer _Nonnull peer);

/* --- Sheets --- */

/* Makes sheet a window which is over parent and blocks it, and only it; a sheet shows no title. The caller shows it. */
extern void _crb_window_attach_sheet(CRWindowPeer _Nonnull parent, CRWindowPeer _Nonnull sheet);
/* Undoes it and hides the sheet. The caller puts its title back. */
extern void _crb_window_detach_sheet(CRWindowPeer _Nonnull sheet);
/* The last sheet of parent has gone */
extern void _crb_window_sheets_ended(CRWindowPeer _Nonnull parent);

/* --- Modal sessions --- */

/* A blocked window takes no input (mouse, keys, its menu bar, its close button); it looks as before. A new window is
   not blocked. This is apart from what sheets block. */
extern void _crb_window_set_modal_blocked(CRWindowPeer _Nonnull peer, BOOL blocked);

/* --- Position on the screen: points, Y up from the bottom left of the primary monitor --- */

/* Where the origin of window coordinates (the bottom left of content, or of the window without one) is, shown or not;
   NO if the platform does not tell */
extern BOOL _crb_window_screen_origin(CRWindowPeer _Nonnull peer, CRViewPeer _Nullable content,
                                      NSPoint *_Nonnull origin);
/* Puts the window in the horizontal middle of its monitor, above the vertical middle; width and height are the size it
   is to have. Does nothing where the platform does not let a program place its windows. */
extern void _crb_window_center(CRWindowPeer _Nonnull peer, int width, int height);
/* Puts the window in the middle of another one (both in the same place on the screen as they are), kept inside its
   monitor; the window is centred on its monitor when the other one is not shown or its place is not known. As above,
   a window which is not shown yet takes the place when it is. */
extern void _crb_window_center_over(CRWindowPeer _Nonnull peer, CRWindowPeer _Nullable other, int width, int height);
/* The top left of the window on the screen (Y up from the bottom of the primary monitor); NO if the platform does not
   tell. width and height are the size of a window which is not shown yet. */
extern BOOL _crb_window_top_left(CRWindowPeer _Nonnull peer, int width, int height, NSPoint *_Nonnull topLeft);
/* Moves the window so that its top left is there (taken when it is shown, if it is not yet); does nothing where the
   platform does not let a program place its windows. */
extern void _crb_window_move_to(CRWindowPeer _Nonnull peer, NSPoint topLeft, int width, int height);

/* The popover which the view is in, all of it, as it is on the screen; NO if it is in none, the popover is not shown or
   the platform does not tell */
extern BOOL _crb_view_popover_frame(CRViewPeer _Nonnull view, NSRect *_Nonnull frame);

/* --- Keyboard focus (of a view: _crb_view_grab_focus) --- */

/* No widget of the window has the focus afterwards */
extern void _crb_window_clear_focus(CRWindowPeer _Nonnull peer);
/* What Tab and Shift+Tab do */
extern void _crb_window_move_focus(CRWindowPeer _Nonnull peer, BOOL forward);

/* --- Pointer and cursor --- */

/* The pointer in window coordinates (the origin of the content, or of the window without one; Y up): the point is set
   when it is known, YES if it is over the window */
extern BOOL _crb_window_pointer_location(CRWindowPeer _Nonnull peer, CRViewPeer _Nullable content,
                                         NSPoint *_Nonnull point);
/* Puts the shape with this CSS cursor name on what the pointer is over, NULL for the default one */
extern void _crb_cursor_apply(const char *_Nullable name);

/* --- Screens and scale --- */

/* The scale factor the window has (that of its monitor) */
extern CGFloat _crb_window_scale(CRWindowPeer _Nonnull peer);
/* The monitor the window is on: its frame (Y up, as above) and scale factor; the primary one for NULL or a window which
   is not shown yet. NO if there is no screen to ask about. */
extern BOOL _crb_screen_info(CRWindowPeer _Nullable peer, NSRect *_Nonnull frame, CGFloat *_Nonnull scale);
/* Every monitor, the primary one first, at most max of them: its frame, the part of it which windows may use (without
   the panels and the task bar; the frame where the system does not tell) and its scale factor, all as above. The count
   given; 0 if there is no screen to ask about. */
extern int _crb_screens(NSRect *_Nonnull frames, NSRect *_Nonnull visibleFrames, CGFloat *_Nonnull scales, int max);
/* YES if the backend calls _CRScreensChanged (_CRWindow.h) from now on when a monitor comes, goes or gets another scale
   and when a window is on another monitor; NO if it cannot tell, then a scale must not be kept */
extern BOOL _crb_screens_watch(void);

#endif /* APEKITTEN_CRB_WINDOW_H */
