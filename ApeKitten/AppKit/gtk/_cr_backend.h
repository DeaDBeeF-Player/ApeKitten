/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_backend.h: what the shared AppKit files and the files of one GTK backend (gtk3/ or gtk4/) say to each other.
 *
 * _cr_gtk.h is the thin layer of one-line wrappers every shared file may use. The pieces which cannot be a wrapper
 * (a GObject type, a different input model) are written once for each backend and declared here:
 *   - the _cr_view_widget_* functions are implemented by gtk4/CRViewWidget.m and gtk3/CRViewWidget.m;
 *   - the _cr_al_*_impl functions (gtk/CRViewLayout.m, into the shared layout code) and the _cr_view_* functions
 *     (gtk/CRView.m, into the shared view code) are called by the view widget.
 * The build selects the backend directory by the GTK variable: ApeKitten/AppKit/gtk3 or gtk4, every .m file in it.
 */
#ifndef APEKITTEN_CR_BACKEND_H
#define APEKITTEN_CR_BACKEND_H

#include "_cr_gtk.h"

/* --- The view widget ---
   Every NSView with the default widget has one: it holds the widgets of the subviews, runs the Auto Layout solver for
   its tree and paints the layer tree and drawRect:. The measuring, allocating (gtk/CRViewLayout.m) and painting
   (gtk/CRView.m) are the same code on both backends; the type, the container handling and the entry points of GTK are
   the backend's. */

typedef struct {
#if CR_GTK == 3
    GtkContainer parent_instance;
#else
    GtkWidget parent_instance;
#endif
    void *objc_container;      /* unretained back-pointer to the owning NSView */
    gboolean has_draw;         /* the view's class overrides drawRect: */
    gboolean has_custom_layout;/* the view's class overrides _layoutSubviewsWidth:height: */
#if CR_GTK == 3
    GPtrArray *views;          /* the child widgets, in the order they were added (the container holds a reference) */
#endif
} _CRAutoLayoutGtkWidget;

/* Implemented by the backend */

/* A new view widget (not shown, not referenced by anyone: the caller sinks it) for the NSView objc_view */
extern GtkWidget *_cr_view_widget_new(void *objc_view, gboolean has_draw, gboolean has_custom_layout);
/* Whether the widget is a view widget (of any NSView) */
extern gboolean _cr_view_widget_is_view(GtkWidget *widget);
#if CR_GTK == 3
/* Object data of a view widget: the AtkObject of the row or item which is chosen in this menu or menu bar (gtk3/CRAccessible.m) */
#define CR_ACCESSIBLE_ROW_KEY "cr-accessible-row"
#endif
/* Whether Tab stops at the view of a view widget: its class says it accepts the first responder (an NSView does not
   unless a subclass does). Defined in gtk/CRView.m; the focus vfunc of the GTK 3 widget asks. */
extern gboolean _cr_view_widget_is_tab_stop(GtkWidget *widget);
/* Makes child a child of the view widget. The child is shown, unless the program hid it (_cr_gtk_set_visible).
   Take it out again with _cr_gtk_unparent. */
extern void _cr_view_widget_add(GtkWidget *widget, GtkWidget *child);
/* Takes old out of the view widget and puts child in its place among the other children */
extern void _cr_view_widget_replace(GtkWidget *widget, GtkWidget *old, GtkWidget *child);
/* Moves a child just above (or below) a sibling of it, in drawing and in picking */
extern void _cr_view_widget_restack(GtkWidget *widget, GtkWidget *child, GtkWidget *sibling, gboolean above);
#if CR_GTK == 3
/* Has the widget painted again. What shows outside of it may be other than at its last allocation: the view clips now, or
   no longer, or the shadow of its layer has changed. */
extern void _cr_view_widget_queue_draw(GtkWidget *widget);
#endif

/* Paints any widget and what is in it as it looks now, into cr, which has its origin at the top left of the widget */
extern void _cr_widget_paint_picture(GtkWidget *widget, cairo_t *cr);
/* Has a new text entry leave a drag which its text cannot take to the views around it (gtk3/CRDnd.m, gtk4/CRViewDnd.m) */
extern void _cr_dnd_install_entry(GtkWidget *entry);
/* Object data of an entry which lets the pointer through (the field of a cell which is not being edited), GTK 3 */
#define CR_ENTRY_INERT_KEY "cr-inert"

/* --- Input ---
   GTK 4: every view widget has its own event controllers (gtk4/CRViewInput.m). GTK 3: a windowless widget gets no
   events, so one router per toplevel (gtk3/CRInput.m) hit tests the views and calls the same dispatch bodies (_CRView*
   in _CREvents.h). */
/* Gives a new view widget what it needs for input (nothing on GTK 3); view is the unretained NSView */
extern void _cr_view_install_input(GtkWidget *widget, void *view);
#if CR_GTK == 3
/* Installs the router on the toplevel of an NSWindow; objc_window is the NSWindow (unretained). It is the data of the
   router's signal handlers, so _CRDisconnectWidgetSignals(toplevel, window) takes them away. */
extern void _cr_input_install_window(GtkWidget *toplevel, void *objc_window);
/* The notice that GTK has taken the pointer for a drag, so the press which started it is over (no more drag events,
   no mouse up: as AppKit). The router also answers the drop site, see _cr_input_view_at in _cr_internal_gtk.h. */
extern void _cr_input_drag_started(GtkWidget *toplevel);
/* The name of the cursor the router has put on the toplevel's window (NULL: the default one), for the tests */
extern const char *_cr_input_cursor_name(GtkWidget *toplevel);

/* Drag and drop (gtk3/CRDnd.m). The toplevel of an NSWindow is the drop site (a view widget has no GdkWindow to be one);
   installed with the router. objc_window as for the router. */
extern void _cr_dnd_install_window(GtkWidget *toplevel, void *objc_window);

/* --- Popup windows (gtk3/CRPopup.m) --- */

/* Every event of the display goes through a handler of ApeKitten's from now on (gtk/CRWindow.m), which gives it to
   _cr_popup_take_event first and to gtk_main_do_event last */
extern void _cr_install_event_handler(void);
/* While a session of popups is open: TRUE if the event is not GTK's any more. The events which the tests make go
   through it as well (tests/gtk_test_helpers.h). */
extern gboolean _cr_popup_take_event(GdkEvent *event);
/* Object data of a widget whose caret and input method the text field of a popup uses for now: it gets "focus-out-event"
   and "focus-in-event" for that, and is still the focus of its window */
#define CR_FOCUS_LENT_KEY "cr-focus-lent"
#endif

/* Implemented by gtk/CRViewLayout.m (_cr_al_*) and gtk/CRView.m (_cr_view_*), for the backend's entry points */

extern GtkSizeRequestMode _cr_al_get_request_mode_impl(GtkWidget *widget);
/* The minimum and natural size in one orientation; for_size is the size in the other one, or -1 */
extern void _cr_al_measure_impl(GtkWidget *widget, GtkOrientation orientation, int for_size, int *minimum, int *natural);
/* The widget got its size: lays out the subviews (which the backend then does not have to know about) */
extern void _cr_al_allocate_impl(GtkWidget *widget, int width, int height);
/* Around code which GTK runs while it allocates widgets */
extern void _cr_layout_begin(void);
extern void _cr_layout_end(void);
/* After gtk_widget_queue_resize or gtk_widget_queue_allocate for a view, which GTK may ignore (gtk/CRViewLayout.m) */
extern void _cr_layout_queued(GtkWidget *widget);
/* After that for a request which always places the view again: asks once more if the next layout has not (GTK 3) */
extern void _cr_layout_await(GtkWidget *view);
/* Whether the widget paints anything of its own (a drawRect: or a layer) at this size */
extern gboolean _cr_view_paint_needed(GtkWidget *widget, int width, int height);
/* Paints the layer tree and drawRect: (under the sublayers) into cr, which has its origin at the top left of the widget */
extern void _cr_view_paint(GtkWidget *widget, cairo_t *cr, int width, int height);
/* Whether the layer of the view clips the children of the widget to its size, with corners of `radius` */
extern gboolean _cr_view_clips_children(GtkWidget *widget, int width, int height, double *radius);
/* Clips cr, which has its origin at the top left of the widget, to that shape if it does */
extern void _cr_view_clip_children(GtkWidget *widget, cairo_t *cr, int width, int height);
/* The border of the view's layer, which is painted after the children: whether there is one, and painting it */
extern gboolean _cr_view_has_border(GtkWidget *widget, int width, int height);
extern void _cr_view_paint_border(GtkWidget *widget, cairo_t *cr, int width, int height);
/* The shadow of the view's layer, which is painted first and shows outside of the widget: whether there is one, with what it
   covers (from the top left of the widget), and painting it */
extern gboolean _cr_view_has_shadow(GtkWidget *widget, int width, int height, GdkRectangle *rect);
extern void _cr_view_paint_shadow(GtkWidget *widget, cairo_t *cr, int width, int height);

#endif /* APEKITTEN_CR_BACKEND_H */
