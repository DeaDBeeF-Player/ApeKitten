/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRPopup.m (GTK 3): popup windows and their session (backend/_crb_popup.h).
 *
 * A popup is a GTK_WINDOW_POPUP: on X11 an override redirect window, which the window manager leaves alone, on Wayland an
 * xdg_popup. Its peer is a window peer (gtk/CRWindow.m) with the input router of every window (CRInput.m).
 *
 * The session grabs the seat, and all events of the display are looked at before GTK gets them (_cr_popup_take_event):
 * GTK's own grab (gtk_grab_add) is not used for that. It would give the events outside of the grabbing window to that
 * window, but take them away from the other popups, and it resets the gestures of the widgets it shadows. A popup only
 * takes it for an event of its own while a modal owner has it. The popups are in the window group of the owner: GTK
 * gives the events of windows of other groups to the window with the seat's grab. That grab is on the owner, not on a
 * popup: for GDK the keyboard focus goes to the window which has the grab, so the owner keeps it, and popups come and go
 * under the same grab. On Wayland a popup whose transient parents have a grab asks the compositor for one of its own (GDK
 * does that), which is how a press outside of the program is noticed there.
 *
 * On Wayland some compositors then give the keyboard focus to the popup. GDK tells the owner that it has lost it: that is
 * kept back until it is known whether the focus has only gone to a popup.
 *
 * A text field in a popup is a GtkEntry which has the focus of a window which has none. The popup is told that it has the
 * focus when a text widget is its focus widget ("typing"), so the entry shows its caret and turns its input method on, and
 * it gets the keys. The widget of the owner which has the focus stays its focus widget, and the first responder, but is
 * told to take its caret and input method away meanwhile.
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../backend/_crb_popup.h"
#include <math.h>

typedef struct {
    GtkWidget *window;
    void *nsWindow;
    NSEdgeInsets insets;
    CRPopupSide side;      /* without CRPopupSideMirrored: */
    BOOL mirrored;
    CRPopupPlacement placement;
    GdkRectangle rect;    /* what it is beside: on the screen, on Wayland in the parent */
    GdkRectangle area;     /* X11: of the monitor */
    NSRect shownPart;
    /* One which lies over its parent (_crb_popup_show_over) */
    BOOL over, transparent;
    GtkWidget *ownerContent;
    cairo_region_t *parts, *mouseParts; /* what is there, and where it has the mouse */
    int width, height;     /* as opened, with the insets */
    BOOL placed;
    BOOL showing;          /* GTK picks a focus widget while it shows a window: not ours */
    BOOL leaving;          /* only to be seen (_crb_popup_let_go) */
} _CRPopup;

static struct {
    BOOL open;
    GtkWidget *owner;
    GPtrArray *popups;       /* _CRPopup, those which are shown, also after the end of the session */
    guint ownerButton;       /* went down in the owner before the session began, 0: none */
    GdkWindow *ownerPressWindow;
    GdkWindow *pressWindow;  /* the window of a popup which got a press: it gets the rest of it too */
    guint pressButton;
    guint heldButtons;       /* a bit for each button which is down */
    GdkWindow *heldWindow;   /* Wayland: the toplevel window in which the first of them went down */
    double pointerX, pointerY; /* where the last event was, on the screen */
    BOOL pointerKnown;
    GdkEvent *current;       /* the mouse event being handled */
    GtkWidget *typing;       /* the popup which is told that it has the focus */
    GtkWidget *typingWidget; /* its text widget */
    BOOL composing;          /* an input method has text in it which is not finished */
    GtkWidget *lender;       /* the focus widget of the owner whose caret is taken away meanwhile */
    GdkWindow *focused;      /* the window of ours which has the keyboard focus (X11: the owner, or none) */
    GdkEvent *keptFocusOut;  /* of the owner, which has not been told */
    guint focusTimer, activeTimer, leaveIdle;
    GdkWindow *active;       /* X11: the active window when the session began */
    GMainLoop *loop;
} g;

/* The last press which GTK got: it is still down when it opens a menu */
static guint g_lastButton;
static GdkWindow *g_lastPressWindow;

static void _cr_clear_window(GdkWindow **slot, GdkWindow *window) {
    if (window) g_object_ref(window);
    if (*slot) g_object_unref(*slot);
    *slot = window;
}

static GPtrArray *_cr_popups(void) {
    if (!g.popups) g.popups = g_ptr_array_new();
    return g.popups;
}

/* (its widget has gone) */
static void _cr_popup_free(gpointer data) {
    _CRPopup *p = data;
    g_ptr_array_remove(_cr_popups(), p);
    g_clear_pointer(&p->parts, cairo_region_destroy);
    g_clear_pointer(&p->mouseParts, cairo_region_destroy);
    g_free(p);
}

static void _cr_set_owner(GtkWidget *owner) {
    if (g.owner == owner) return;
    if (g.owner) g_object_remove_weak_pointer(G_OBJECT(g.owner), (gpointer *)&g.owner);
    g.owner = owner;
    if (owner) g_object_add_weak_pointer(G_OBJECT(owner), (gpointer *)&g.owner);
}

static _CRPopup *_cr_popup_of(GtkWidget *window) {
    for (guint i = 0; window && g.popups && i < g.popups->len; i++) {
        _CRPopup *p = g_ptr_array_index(g.popups, i);
        if (p->window == window) return p;
    }
    return NULL;
}

/* Where a window is on the screen. On Wayland GDK leaves the insets out of the place of a popup, and so out of that of the
   popups which are placed at it: the surface begins before it. */
static void _cr_window_origin(GdkWindow *window, int *x, int *y) {
    gdk_window_get_origin(window, x, y);
    GdkWindow *top = gdk_window_get_toplevel(window);
    for (guint i = 0; top && g.popups && i < g.popups->len; i++) {
        _CRPopup *p = g_ptr_array_index(g.popups, i);
        if (gtk_widget_get_window(p->window) != top) continue;
        if (!_cr_gtk_is_wayland(p->window)) return;
        for (; p; p = _cr_popup_of((GtkWidget *)gtk_window_get_transient_for(GTK_WINDOW(p->window)))) {
            *x -= (int)p->insets.left;
            *y -= (int)p->insets.top;
        }
        return;
    }
}

/* A popup which is not shown yet has its values with its widget */
static _CRPopup *_cr_popup_data(CRWindowPeer peer) {
    GtkWidget *window = _cr_window_peer_widget(peer);
    return window ? g_object_get_data(G_OBJECT(window), "cr-popup") : NULL;
}

BOOL _crb_popup_available(void) { return YES; }

BOOL _crb_popup_can_be_transparent(CRWindowPeer owner) {
    GtkWidget *window = _cr_window_peer_widget(owner);
    GdkScreen *screen = window ? gtk_widget_get_screen(window) : gdk_screen_get_default();
    return screen && gdk_screen_is_composited(screen) && gdk_screen_get_rgba_visual(screen) != NULL;
}

/* --- Typing --- */

static void _cr_send_focus(GtkWidget *widget, BOOL in, BOOL window) {
    GdkWindow *gdk = gtk_widget_get_window(widget);
    if (!gdk) return;
    GdkEvent *event = gdk_event_new(GDK_FOCUS_CHANGE);
    event->focus_change.window = g_object_ref(gdk);
    event->focus_change.send_event = TRUE;
    event->focus_change.in = in ? 1 : 0;
    gdk_event_set_device(event, gdk_seat_get_keyboard(gdk_display_get_default_seat(gtk_widget_get_display(widget))));
    if (window) gtk_main_do_event(event);
    else gtk_widget_send_focus_change(widget, event);
    gdk_event_free(event);
}

static void _cr_preedit_changed_cb(GtkWidget *widget, const char *text, gpointer data) {
    (void)widget; (void)data;
    BOOL composing = text && *text;
    if (composing == g.composing) return;
    g.composing = composing;
    _CRPopupComposing(composing);
}

static void _cr_typing_end(void) {
    GtkWidget *popup = g.typing;
    if (!popup) return;
    g.typing = NULL;
    g.composing = NO;
    if (g.typingWidget) {
        g_signal_handlers_disconnect_by_func(g.typingWidget, (gpointer)_cr_preedit_changed_cb, NULL);
        g_object_remove_weak_pointer(G_OBJECT(g.typingWidget), (gpointer *)&g.typingWidget);
        g.typingWidget = NULL;
    }
    _cr_send_focus(popup, NO, YES);
    GtkWidget *lender = g.lender;
    if (!lender) return;
    g_object_remove_weak_pointer(G_OBJECT(lender), (gpointer *)&g.lender);
    g.lender = NULL;
    GtkWidget *top = gtk_widget_get_toplevel(lender);
    if (GTK_IS_WINDOW(top) && gtk_window_get_focus(GTK_WINDOW(top)) == lender && gtk_window_is_active(GTK_WINDOW(top))) {
        _cr_send_focus(lender, YES, NO);
    }
    g_object_set_data(G_OBJECT(lender), CR_FOCUS_LENT_KEY, NULL);
}

static BOOL _cr_is_text(GtkWidget *widget) {
    return widget && ((GTK_IS_EDITABLE(widget) && gtk_editable_get_editable(GTK_EDITABLE(widget))) ||
                      (GTK_IS_TEXT_VIEW(widget) && gtk_text_view_get_editable(GTK_TEXT_VIEW(widget))));
}

/* The keys go to the text widget which is the focus widget of the innermost popup that has one. (One over the others only
   shows something: the keys stay where they are.) */
static void _cr_typing_update(void) {
    GtkWidget *popup = NULL, *widget = NULL;
    for (guint i = g.popups ? g.popups->len : 0; g.open && i > 0 && !popup; i--) {
        _CRPopup *p = g_ptr_array_index(g.popups, i - 1);
        GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(p->window));
        if (!p->showing && !p->over && !p->leaving && gtk_widget_get_visible(p->window) && _cr_is_text(focus)) {
            popup = p->window;
            widget = focus;
        }
    }
    if (popup == g.typing && widget == g.typingWidget) return;
    _cr_typing_end();
    if (!popup) return;
    GtkWidget *lender = g.owner ? gtk_window_get_focus(GTK_WINDOW(g.owner)) : NULL;
    if (lender && gtk_widget_has_focus(lender)) {
        g.lender = lender;
        g_object_add_weak_pointer(G_OBJECT(lender), (gpointer *)&g.lender);
        g_object_set_data(G_OBJECT(lender), CR_FOCUS_LENT_KEY, GINT_TO_POINTER(1));
        _cr_send_focus(lender, NO, NO);
    }
    g.typing = popup;
    g.typingWidget = widget;
    g_object_add_weak_pointer(G_OBJECT(widget), (gpointer *)&g.typingWidget);
    g_signal_connect(widget, "preedit-changed", G_CALLBACK(_cr_preedit_changed_cb), NULL);
    _cr_send_focus(popup, YES, YES);
}

/* "set-focus", after GTK has moved it */
static void _cr_popup_set_focus_cb(GtkWindow *window, GtkWidget *widget, gpointer data) {
    (void)widget;
    _CRPopup *p = g_object_get_data(G_OBJECT(window), "cr-popup");
    if (!p || p->showing) return;
    NSWindow *win = (__bridge NSWindow *)data;
    if (!_CRWindowIsChangingFirstResponder(win)) _CRWindowFocusChanged(win, gtk_window_get_focus(window));
    _cr_typing_update();
}

/* --- What of a popup is there --- */

/* The shown part in whole pixels: all of the window when no part is set */
static GdkRectangle _cr_popup_part(_CRPopup *p) {
    if (NSIsEmptyRect(p->shownPart)) {
        return (GdkRectangle){ 0, 0, gtk_widget_get_allocated_width(p->window), gtk_widget_get_allocated_height(p->window) };
    }
    int x = (int)floor(NSMinX(p->shownPart)), y = (int)floor(NSMinY(p->shownPart));
    return (GdkRectangle){ x, y, (int)ceil(NSMaxX(p->shownPart)) - x, (int)ceil(NSMaxY(p->shownPart)) - y };
}

/* Where the popup has the mouse: what is shown, without the insets */
static GdkRectangle _cr_popup_input_rect(_CRPopup *p) {
    GdkRectangle part = _cr_popup_part(p), input = { 0, 0, 0, 0 };
    GdkRectangle visible = { (int)p->insets.left, (int)p->insets.top,
                             gtk_widget_get_allocated_width(p->window) - (int)(p->insets.left + p->insets.right),
                             gtk_widget_get_allocated_height(p->window) - (int)(p->insets.top + p->insets.bottom) };
    if (visible.width > 0 && visible.height > 0 && !p->leaving) gdk_rectangle_intersect(&visible, &part, &input);
    return input;
}

/* On X11 the part which is not shown is cut out of the window, which needs no transparency. Wayland cannot do that; there
   it is wiped out after the views are drawn (every surface can be transparent). */
static void _cr_popup_update_shape(_CRPopup *p) {
    if (!gtk_widget_get_realized(p->window)) return;
    if (p->over) {
        gtk_widget_input_shape_combine_region(p->window, p->mouseParts);
        if (!p->transparent && !_cr_gtk_is_wayland(p->window)) gtk_widget_shape_combine_region(p->window, p->parts);
        gtk_widget_queue_draw(p->window);
        return;
    }
    GdkRectangle part = _cr_popup_part(p), input = _cr_popup_input_rect(p);
    BOOL whole = NSIsEmptyRect(p->shownPart);
    cairo_region_t *region = cairo_region_create_rectangle(&input);
    gtk_widget_input_shape_combine_region(p->window, region);
    cairo_region_destroy(region);
    gtk_widget_queue_draw(p->window); /* (GDK also sets a shape on X11 only when it paints the window) */
    if (_cr_gtk_is_wayland(p->window)) return;
    region = whole ? NULL : cairo_region_create_rectangle(&part);
    gtk_widget_shape_combine_region(p->window, region);
    if (region) cairo_region_destroy(region);
}

/* After the views are drawn */
static gboolean _cr_popup_draw_cb(GtkWidget *window, cairo_t *cr, gpointer data) {
    _CRPopup *p = data;
    if (NSIsEmptyRect(p->shownPart) || !_cr_gtk_is_wayland(window)) return FALSE;
    GdkRectangle part = _cr_popup_part(p);
    cairo_rectangle(cr, 0, 0, gtk_widget_get_allocated_width(window), gtk_widget_get_allocated_height(window));
    gdk_cairo_rectangle(cr, &part);
    cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
    cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
    cairo_fill(cr);
    return FALSE;
}

static void _cr_popup_allocate_cb(GtkWidget *window, GtkAllocation *allocation, gpointer data) {
    (void)window; (void)allocation;
    _cr_popup_update_shape(data);
}

CRWindowPeer _crb_popup_window_create(void *window, NSSize size, BOOL transparent) {
    GtkWidget *w = gtk_window_new(GTK_WINDOW_POPUP);
    if (!w) return NULL;
    if (transparent) {
        GdkVisual *visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(w));
        if (visual) gtk_widget_set_visual(w, visual);
    }
    /* No background of the theme. On Wayland never: with one GTK tells the compositor that the surface is opaque, and what
       is wiped out of it, or painted with an opacity, comes out black. */
    if (transparent || _cr_gtk_is_wayland(w)) gtk_widget_set_app_paintable(w, TRUE);
    CRWindowPeer peer = _cr_popup_window_peer_create(w, window, size);
    _CRPopup *p = g_new0(_CRPopup, 1);
    p->window = w;
    p->nsWindow = window;
    p->transparent = transparent;
    p->width = (int)size.width;
    p->height = (int)size.height;
    g_object_set_data_full(G_OBJECT(w), "cr-popup", p, _cr_popup_free);
    g_signal_connect_after(w, "set-focus", G_CALLBACK(_cr_popup_set_focus_cb), window);
    g_signal_connect_after(w, "draw", G_CALLBACK(_cr_popup_draw_cb), p);
    g_signal_connect(w, "size-allocate", G_CALLBACK(_cr_popup_allocate_cb), p);
    return peer;
}

BOOL _crb_popup_has_opacity(CRWindowPeer peer) {
    GtkWidget *w = _cr_window_peer_widget(peer);
    if (!w) return NO;
    /* a window with an alpha channel is painted with it; X11 has a property for the others, which the compositing
       manager reads */
    GdkScreen *screen = gtk_widget_get_screen(w);
    return gdk_screen_is_composited(screen);
}

void _crb_popup_set_opacity(CRWindowPeer peer, CGFloat opacity) {
    GtkWidget *w = _cr_window_peer_widget(peer);
    if (w) gtk_widget_set_opacity(w, opacity);
}

void _crb_popup_set_shown_part(CRWindowPeer peer, NSRect part) {
    _CRPopup *p = _cr_popup_data(peer);
    if (!p) return;
    p->shownPart = part;
    _cr_popup_update_shape(p);
}

static void _cr_add_polygon(cairo_region_t *region, const NSPoint *corners, NSUInteger count) {
    double left = G_MAXINT, top = G_MAXINT, right = -G_MAXINT, bottom = -G_MAXINT;
    for (NSUInteger i = 0; i < count; i++) {
        left = MIN(left, floor(corners[i].x));
        top = MIN(top, floor(corners[i].y));
        right = MAX(right, ceil(corners[i].x));
        bottom = MAX(bottom, ceil(corners[i].y));
    }
    if (count < 3 || right <= left || bottom <= top) return;
    BOOL upright = count == 4;
    for (NSUInteger i = 0; upright && i < count; i++) {
        NSPoint a = corners[i], b = corners[(i + 1) % count];
        upright = a.x == b.x || a.y == b.y;
    }
    if (upright) {
        cairo_region_union_rectangle(region, &(GdkRectangle){ (int)left, (int)top, (int)(right - left), (int)(bottom - top) });
        return;
    }
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_A1, (int)(right - left), (int)(bottom - top));
    cairo_t *cr = cairo_create(surface);
    cairo_set_antialias(cr, CAIRO_ANTIALIAS_NONE);
    for (NSUInteger i = 0; i < count; i++) cairo_line_to(cr, corners[i].x - left, corners[i].y - top);
    cairo_fill(cr);
    cairo_destroy(cr);
    cairo_region_t *polygon = gdk_cairo_region_create_from_surface(surface);
    cairo_surface_destroy(surface);
    cairo_region_translate(polygon, (int)left, (int)top);
    cairo_region_union(region, polygon);
    cairo_region_destroy(polygon);
}

void _crb_popup_set_parts(CRWindowPeer peer, const CRPopupPart *parts, NSUInteger count) {
    _CRPopup *p = _cr_popup_data(peer);
    if (!p || !p->over) return;
    cairo_region_t *all = cairo_region_create(), *mouse = cairo_region_create();
    for (NSUInteger i = 0; i < count; i++) {
        _cr_add_polygon(all, parts[i].corners, parts[i].count);
        if (parts[i].hasMouse) _cr_add_polygon(mouse, parts[i].corners, parts[i].count);
    }
    cairo_region_destroy(p->parts);
    cairo_region_destroy(p->mouseParts);
    p->parts = all;
    p->mouseParts = mouse;
    _cr_popup_update_shape(p);
}

/* --- The place --- */

static NSSize _cr_visible_size(_CRPopup *p, NSSize size) {
    return NSMakeSize(size.width - p->insets.left - p->insets.right, size.height - p->insets.top - p->insets.bottom);
}

/* X11: the place is worked out here and the window put there. The area is the one given. */
static void _cr_popup_place_on_screen(_CRPopup *p, NSSize size, NSRect area) {
    NSRect rect = NSMakeRect(p->rect.x, p->rect.y, p->rect.width, p->rect.height);
    CRPopupSide side = p->mirrored ? p->side | CRPopupSideMirrored : p->side;
    NSRect frame = _CRPopupPlaceInArea(rect, _cr_visible_size(p, size), side, area, &p->placement);
    p->placed = YES;
    _CRPopupPlaced(p->nsWindow, p->placement); /* (gives the window its size) */
    gtk_window_move(GTK_WINDOW(p->window), (int)(frame.origin.x - p->insets.left), (int)(frame.origin.y - p->insets.top));
}

/* Wayland: the compositor has chosen the place; final is without the insets, in the coordinates of the parent */
static void _cr_moved_to_rect_cb(GdkWindow *window, const GdkRectangle *flipped, const GdkRectangle *final,
                                 gboolean flippedX, gboolean flippedY, gpointer data) {
    (void)window; (void)flipped; (void)flippedX; (void)flippedY;
    _CRPopup *p = data;
    if (!final || p->placed || !_cr_popup_of(p->window)) return;
    p->placed = YES;
    p->placement.above = p->side == CRPopupSideBelow && final->y < p->rect.y;
    p->placement.left = p->side == CRPopupSideRight ? final->x < p->rect.x
                                                    : p->side == CRPopupSideAtPoint && final->x + final->width <= p->rect.x + 1;
    p->placement.height = p->placement.room = final->height;
    _CRPopupPlaced(p->nsWindow, p->placement);
}

static void _cr_popup_place_by_compositor(_CRPopup *p) {
    GdkWindow *gdk = gtk_widget_get_window(p->window);
    gdk_window_set_shadow_width(gdk, (int)p->insets.left, (int)p->insets.right, (int)p->insets.top, (int)p->insets.bottom);
    g_signal_connect(gdk, "moved-to-rect", G_CALLBACK(_cr_moved_to_rect_cb), p);
    if (p->side != CRPopupSideBelow) {
        /* (a rectangle without a width would count as one of 1) */
        GdkGravity corner = p->rect.width > 0 && !p->mirrored ? GDK_GRAVITY_NORTH_EAST : GDK_GRAVITY_NORTH_WEST;
        gdk_window_move_to_rect(gdk, &p->rect, corner, p->mirrored ? GDK_GRAVITY_NORTH_EAST : GDK_GRAVITY_NORTH_WEST,
                                GDK_ANCHOR_FLIP_X | GDK_ANCHOR_SLIDE | GDK_ANCHOR_RESIZE_Y, 0, 0);
    } else {
        gdk_window_move_to_rect(gdk, &p->rect, p->mirrored ? GDK_GRAVITY_SOUTH_EAST : GDK_GRAVITY_SOUTH_WEST,
                                p->mirrored ? GDK_GRAVITY_NORTH_EAST : GDK_GRAVITY_NORTH_WEST,
                                GDK_ANCHOR_FLIP_Y | GDK_ANCHOR_SLIDE_X | GDK_ANCHOR_RESIZE_Y, 0, 0);
    }
}

static void _cr_popup_hide(_CRPopup *p);

/* Wayland: the parent of a new popup has to be the one which was shown last, so those which are only to be seen go */
static void _cr_hide_leaving(void) {
    for (guint i = g.popups ? g.popups->len : 0; i > 0; i--) {
        _CRPopup *p = i <= g.popups->len ? g_ptr_array_index(g.popups, i - 1) : NULL;
        if (p && p->leaving && _cr_gtk_is_wayland(p->window)) _cr_popup_hide(p);
    }
}

/* A window comes to the front or goes, see _cr_internal_gtk.h */
void _cr_popups_make_way(GtkWidget *going) {
    if (going && g.open && going == g.owner && _cr_gtk_is_wayland(going)) _CRPopupSessionBroken(CRPopupEndOwnerGone);
    _cr_hide_leaving();
}

/* ... also when it is a menu of GTK itself, which is shown before the window it is in, or any other window: a dialog of
   GTK. (That one is mapped when it has its first picture, which is later.) */
static BOOL g_showHooked;
static gboolean _cr_show_hook(GSignalInvocationHint *hint, guint count, const GValue *values, gpointer data) {
    (void)hint; (void)count; (void)data;
    GObject *widget = g_value_get_object(&values[0]);
    if (GTK_IS_MENU(widget) || (GTK_IS_WINDOW(widget) && !g_object_get_data(widget, "cr-popup"))) _cr_hide_leaving();
    for (guint i = 0; g.popups && i < g.popups->len; i++) {
        if (((_CRPopup *)g_ptr_array_index(g.popups, i))->leaving) return TRUE;
    }
    g_showHooked = NO;
    return FALSE; /* (until the next one is left to fade) */
}

BOOL _crb_popup_show(CRWindowPeer peer, CRWindowPeer parentPeer, CRViewPeer parentContent, NSRect rect, CRPopupSide side,
                     NSEdgeInsets insets) {
    _CRPopup *p = _cr_popup_data(peer);
    GtkWidget *parent = _cr_window_peer_widget(parentPeer), *content = (GtkWidget *)parentContent;
    if (!p || !parent || !gtk_widget_get_mapped(parent) || !g.open) return NO;
    _cr_hide_leaving();
    GtkWidget *w = p->window;
    double x = rect.origin.x, y = (content ? _cr_gtk_height(content) : gtk_widget_get_allocated_height(parent)) - NSMaxY(rect);
    if (content && !_cr_gtk_translate_point(content, parent, x, y, &x, &y)) return NO;
    p->rect = (GdkRectangle){ (int)floor(x), (int)floor(y), (int)ceil(rect.size.width), (int)ceil(rect.size.height) };
    p->mirrored = (side & CRPopupSideMirrored) != 0;
    p->side = side &= ~CRPopupSideMirrored;
    p->insets = insets;

    gtk_window_set_transient_for(GTK_WINDOW(w), GTK_WINDOW(parent)); /* (and into the group of the parent) */
    gtk_window_set_type_hint(GTK_WINDOW(w), side == CRPopupSideBelow ? GDK_WINDOW_TYPE_HINT_DROPDOWN_MENU
                                                                     : GDK_WINDOW_TYPE_HINT_POPUP_MENU);
    BOOL wayland = _cr_gtk_is_wayland(w);
    /* (the array has the popup until it is hidden; its values belong to the widget, which outlives that) */
    g_ptr_array_add(_cr_popups(), p);
    GtkWidget *chosen = gtk_window_get_focus(GTK_WINDOW(w));
    p->showing = YES;
    NSSize size = NSMakeSize(p->width, p->height);
    if (wayland) {
        gtk_widget_realize(w);
        _cr_popup_place_by_compositor(p);
    } else {
        int ox = 0, oy = 0;
        gdk_window_get_origin(gtk_widget_get_window(parent), &ox, &oy);
        p->rect.x += ox;
        p->rect.y += oy;
        GdkMonitor *monitor = gdk_display_get_monitor_at_point(gtk_widget_get_display(w), p->rect.x + p->rect.width / 2,
                                                               p->rect.y + p->rect.height / 2);
        gdk_monitor_get_workarea(monitor, &p->area);
        _cr_popup_place_on_screen(p, size, NSMakeRect(p->area.x, p->area.y, p->area.width, p->area.height));
        if (!_cr_popup_of(w)) return NO; /* closed meanwhile */
        gtk_widget_realize(w);
    }
    gtk_widget_show(w);
    if (!_cr_popup_of(w)) return NO;
    if (!chosen) gtk_window_set_focus(GTK_WINDOW(w), NULL);
    p->showing = NO;
    /* It is painted as a whole and in one go. On Wayland it is not there before that. On X11 GDK paints when the server has
       told that it is mapped; until then the window has no background, so what was on the screen is still to be seen. */
    _cr_typing_update();
    return YES;
}

/* --- A popup over another one ---
   On Wayland a popup has to touch its parent, and its parent has to be the popup which was shown last: menus under another
   item of the bar cannot be popups of their own. So this is one popup for all of them. Where the pointer is on nothing, and
   on what only points at something, it has no input region. */

BOOL _crb_popup_can_lie_over(CRWindowPeer owner) {
    return _cr_window_peer_widget(owner) != NULL;
}

/* The upper left corner of the owner's content view, in the coordinates of _cr_window_origin */
static BOOL _cr_content_origin(GtkWidget *content, int *x, int *y) {
    GtkWidget *top = gtk_widget_get_toplevel(content);
    int cx = 0, cy = 0;
    if (!gtk_widget_is_toplevel(top) || !gtk_widget_get_window(top) ||
        !gtk_widget_translate_coordinates(content, top, 0, 0, &cx, &cy)) return NO;
    _cr_window_origin(gtk_widget_get_window(top), x, y);
    *x += cx;
    *y += cy;
    return YES;
}

/* What is seen of the parent, there too */
static GdkRectangle _cr_visible_frame(_CRPopup *p) {
    GdkRectangle r = _cr_popup_input_rect(p);
    int x = 0, y = 0;
    _cr_window_origin(gtk_widget_get_window(p->window), &x, &y);
    r.x += x;
    r.y += y;
    return r;
}

static void _cr_popup_placed_over(_CRPopup *p, GdkRectangle frame) {
    GtkWidget *parent = GTK_WIDGET(gtk_window_get_transient_for(GTK_WINDOW(p->window)));
    _CRPopup *below = _cr_popup_of(parent);
    int x = 0, y = 0;
    p->placed = YES;
    if (!below || !_cr_content_origin(p->ownerContent, &x, &y)) return;
    GdkRectangle under = _cr_visible_frame(below);
    _CRPopupPlacedOver(p->nsWindow, NSMakeRect(frame.x - x, frame.y - y, frame.width, frame.height),
                       NSMakeRect(under.x - x, under.y - y, under.width, under.height));
}

static void _cr_moved_over_cb(GdkWindow *window, const GdkRectangle *flipped, const GdkRectangle *final, gboolean flippedX,
                              gboolean flippedY, gpointer data) {
    (void)flipped; (void)flippedX; (void)flippedY;
    _CRPopup *p = data;
    if (!final || p->placed || !_cr_popup_of(p->window)) return;
    int x = 0, y = 0;
    _cr_window_origin(window, &x, &y); /* (it is there already) */
    _cr_popup_placed_over(p, (GdkRectangle){ x, y, final->width, final->height });
}

BOOL _crb_popup_show_over(CRWindowPeer peer, CRWindowPeer parentPeer, CRWindowPeer ownerPeer, CRViewPeer ownerContent,
                          CGFloat edge, BOOL upwards) {
    _CRPopup *p = _cr_popup_data(peer), *below = _cr_popup_of(_cr_window_peer_widget(parentPeer));
    GtkWidget *owner = _cr_window_peer_widget(ownerPeer);
    int x = 0, y = 0;
    if (!p || !below || !below->placed || !owner || !g.open || !_cr_content_origin((GtkWidget *)ownerContent, &x, &y)) return NO;
    _cr_hide_leaving();
    GtkWidget *w = p->window;
    p->over = YES;
    p->ownerContent = (GtkWidget *)ownerContent;
    _crb_popup_set_parts(peer, NULL, 0);
    gtk_window_set_transient_for(GTK_WINDOW(w), GTK_WINDOW(below->window));
    gtk_window_set_type_hint(GTK_WINDOW(w), GDK_WINDOW_TYPE_HINT_POPUP_MENU);
    g_ptr_array_add(_cr_popups(), p);
    p->showing = YES;
    int line = y + (int)lround(edge);
    GdkRectangle under = _cr_visible_frame(below), area;
    GdkMonitor *monitor = gdk_display_get_monitor_at_window(gtk_widget_get_display(w), gtk_widget_get_window(owner));
    if (_cr_gtk_is_wayland(w)) {
        /* Asked for so large that it reaches the edges of the screen wherever the parent is; the compositor cuts it there */
        gdk_monitor_get_geometry(monitor, &area);
        gtk_window_resize(GTK_WINDOW(w), 2 * area.width, area.height);
        gtk_widget_realize(w);
        GdkWindow *gdk = gtk_widget_get_window(w);
        g_signal_connect(gdk, "moved-to-rect", G_CALLBACK(_cr_moved_over_cb), p);
        GdkRectangle rect = _cr_popup_input_rect(below);
        GdkGravity side = upwards ? GDK_GRAVITY_SOUTH : GDK_GRAVITY_NORTH;
        gdk_window_move_to_rect(gdk, &rect, side, side, GDK_ANCHOR_RESIZE_X | GDK_ANCHOR_RESIZE_Y, 0,
                                line - (upwards ? under.y + under.height : under.y));
    } else {
        monitor = gdk_display_get_monitor_at_point(gtk_widget_get_display(w), under.x + under.width / 2, under.y + under.height / 2);
        gdk_monitor_get_workarea(monitor, &area);
        int end = area.y + area.height;
        line = CLAMP(line, area.y, end);
        area.height = upwards ? line - area.y : end - line;
        if (!upwards) area.y = line;
        BOOL room = area.width > 0 && area.height > 0;
        if (room) {
            _cr_popup_placed_over(p, area);
            gtk_window_move(GTK_WINDOW(w), area.x, area.y);
        }
        if (!room || !_cr_popup_of(w)) {
            g_ptr_array_remove(_cr_popups(), p);
            return NO;
        }
        gtk_widget_realize(w);
        _cr_popup_update_shape(p);
    }
    gtk_widget_show(w);
    if (!_cr_popup_of(w)) return NO;
    gtk_window_set_focus(GTK_WINDOW(w), NULL);
    p->showing = NO;
    _cr_typing_update();
    return YES;
}

BOOL _crb_popup_resize(CRWindowPeer peer, NSSize size) {
    _CRPopup *p = _cr_popup_data(peer);
    if (!p || !_cr_popup_of(p->window) || !p->placed || p->over) return NO;
    if (_cr_gtk_is_wayland(p->window)) {
        /* The surface keeps its top left corner; nothing tells whether there is room for more than it was opened with */
        NSSize visible = _cr_visible_size(p, size);
        if (p->placement.above || size.width > p->width || visible.height > p->placement.room) return NO;
        if (p->mirrored ? size.width != p->width : p->placement.left) return NO; /* (the right edge would move) */
        p->placement.height = visible.height;
        _CRPopupPlaced(p->nsWindow, p->placement);
        return YES;
    }
    /* the same side: the area ends at the rectangle on the other one */
    NSRect area = NSMakeRect(p->area.x, p->area.y, p->area.width, p->area.height);
    CGFloat right = NSMaxX(area), bottom = NSMaxY(area);
    if (p->side == CRPopupSideRight) {
        if (p->placement.left) {
            area.size.width = p->rect.x - area.origin.x;
        } else {
            area.origin.x = MIN(p->rect.x + p->rect.width, right);
            area.size.width = right - area.origin.x;
        }
    } else if (p->side == CRPopupSideAtPoint) {
        /* (nothing is kept free) */
    } else if (p->placement.above) {
        area.size.height = p->rect.y - area.origin.y;
    } else {
        area.origin.y = p->rect.y + p->rect.height;
        area.size.height = bottom - area.origin.y;
    }
    _cr_popup_place_on_screen(p, size, area);
    return YES;
}

/* It has no part in the session any more */
static void _cr_popup_retire(_CRPopup *p) {
    if (g.pressWindow && gdk_window_get_toplevel(g.pressWindow) == gtk_widget_get_window(p->window)) {
        _cr_clear_window(&g.pressWindow, NULL);
    }
    if (g.heldWindow && g.heldWindow == gtk_widget_get_window(p->window)) _cr_clear_window(&g.heldWindow, NULL);
    _cr_typing_update();
    if (gtk_widget_get_window(p->window)) {
        g_signal_handlers_disconnect_by_func(gtk_widget_get_window(p->window), (gpointer)_cr_moved_to_rect_cb, p);
        g_signal_handlers_disconnect_by_func(gtk_widget_get_window(p->window), (gpointer)_cr_moved_over_cb, p);
    }
    if (gtk_widget_has_grab(p->window)) gtk_grab_remove(p->window);
}

static void _cr_popup_hide(_CRPopup *p) {
    /* (Wayland: the last one first, also of those which are only to be seen) */
    for (guint i = g.popups->len; i > 0; i--) {
        _CRPopup *child = i <= g.popups->len ? g_ptr_array_index(g.popups, i - 1) : NULL;
        if (child && child->leaving && gtk_window_get_transient_for(GTK_WINDOW(child->window)) == GTK_WINDOW(p->window)) {
            _cr_popup_hide(child);
        }
    }
    g_ptr_array_remove(g.popups, p);
    _cr_popup_retire(p);
    gtk_widget_hide(p->window);
}

void _crb_popup_hide(CRWindowPeer peer) {
    _CRPopup *p = _cr_popup_data(peer);
    if (p && g_ptr_array_find(_cr_popups(), p, NULL)) _cr_popup_hide(p);
}

/* The window from which the popups were opened, this one and those below it */
static GtkWidget *_cr_popup_root(_CRPopup *p) {
    GtkWindow *window = GTK_WINDOW(p->window);
    while (window && g_object_get_data(G_OBJECT(window), "cr-popup")) window = gtk_window_get_transient_for(window);
    return (GtkWidget *)window;
}

static void _cr_leaving_root_unmap_cb(GtkWidget *popup, GtkWidget *root) {
    (void)root;
    _CRPopup *p = _cr_popup_of(popup);
    if (p && p->leaving) _cr_popup_hide(p);
}

/* On Wayland it keeps the grab which it has from the compositor. The mouse goes to what is below, as nothing here takes it;
   the keys may still come here, and _cr_popup_take_event gives them to the window. */
BOOL _crb_popup_let_go(CRWindowPeer peer) {
    _CRPopup *p = _cr_popup_data(peer);
    if (!p || !_cr_popup_of(p->window) || !p->placed || !gtk_widget_get_mapped(p->window)) return NO;
    GtkWidget *root = _cr_popup_root(p);
    if (!root || !gtk_widget_get_mapped(root)) return NO;
    p->leaving = YES;
    _cr_popup_retire(p);
    _cr_popup_update_shape(p);
    g_signal_connect_object(root, "unmap", G_CALLBACK(_cr_leaving_root_unmap_cb), p->window, G_CONNECT_SWAPPED);
    if (!g_showHooked && _cr_gtk_is_wayland(p->window)) {
        g_showHooked = YES;
        g_signal_add_emission_hook(g_signal_lookup("show", GTK_TYPE_WIDGET), 0, _cr_show_hook, NULL, NULL);
    }
    return YES;
}

/* --- The end from outside --- */

static void _cr_owner_unmap_cb(GtkWidget *owner, gpointer data) {
    (void)owner; (void)data;
    _CRPopupSessionBroken(CRPopupEndOwnerGone);
}

/* X11: the window manager says which window is the active one. With the keyboard grabbed no event tells that the focus
   has gone. */
static gboolean _cr_active_window_cb(gpointer data) {
    (void)data;
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    GdkWindow *active = gdk_screen_get_active_window(gtk_widget_get_screen(g.owner));
    G_GNUC_END_IGNORE_DEPRECATIONS
    BOOL other = active && active != g.active && active != gtk_widget_get_window(g.owner);
    if (active) g_object_unref(active);
    if (!other) return G_SOURCE_CONTINUE;
    g.activeTimer = 0;
    _CRPopupSessionBroken(CRPopupEndDeactivated);
    return G_SOURCE_REMOVE;
}

/* The owner is told now that it has lost the focus */
static void _cr_deliver_focus_out(void) {
    GdkEvent *event = g.keptFocusOut;
    if (!event) return;
    g.keptFocusOut = NULL;
    gtk_main_do_event(event);
    gdk_event_free(event);
}

/* A moment after a window of ours has lost the focus: none of them has got it */
static gboolean _cr_focus_timer_cb(gpointer data) {
    (void)data;
    /* (Wayland: one which is only to be seen gives the focus back when it goes) */
    for (guint i = 0; !g.open && g.popups && i < g.popups->len; i++) {
        _CRPopup *p = g_ptr_array_index(g.popups, i);
        if (p->leaving && _cr_gtk_is_wayland(p->window)) return G_SOURCE_CONTINUE;
    }
    g.focusTimer = 0;
    if (g.focused) return G_SOURCE_REMOVE;
    if (g.open) _CRPopupSessionBroken(CRPopupEndDeactivated);
    if (g.focusTimer) g_source_remove(g.focusTimer);
    g.focusTimer = 0;
    _cr_deliver_focus_out();
    if (!g.open) _cr_set_owner(NULL);
    return G_SOURCE_REMOVE;
}

static BOOL _cr_is_session_window(GdkWindow *window) {
    GdkWindow *top = window ? gdk_window_get_toplevel(window) : NULL;
    if (!top) return NO;
    if (g.owner && top == gtk_widget_get_window(g.owner)) return YES;
    for (guint i = 0; g.popups && i < g.popups->len; i++) {
        _CRPopup *p = g_ptr_array_index(g.popups, i);
        if (top == gtk_widget_get_window(p->window)) return YES;
    }
    return NO;
}

/* TRUE: GTK does not get it */
static gboolean _cr_take_focus_change(GdkEvent *event) {
    GdkWindow *window = event->focus_change.window;
    BOOL owner = g.owner && window == gtk_widget_get_window(g.owner);
    if (!owner && !_cr_is_session_window(window)) return FALSE;
    BOOL in = event->focus_change.in != 0;
    if (!_cr_gtk_is_wayland(g.owner)) {
        if (!owner) return TRUE; /* what a popup has of the focus is said by _cr_typing_update */
        /* A grab and its end are told as changes of the focus too: that the one of the session before has ended comes when
           this one is open already, and right after it that the focus is here again. The owner does not hear of it: a
           window which is not the active one any more closes its menu. */
        if (!in && !g.open && !g.keptFocusOut) return FALSE;
    }
    if (in) {
        _cr_clear_window(&g.focused, window);
        if (!owner) return TRUE;
        if (!g.keptFocusOut) return FALSE;
        gdk_event_free(g.keptFocusOut); /* it has never heard that it was gone */
        g.keptFocusOut = NULL;
        return TRUE;
    }
    if (g.focused == window || owner) _cr_clear_window(&g.focused, NULL);
    if (owner && !g.keptFocusOut) g.keptFocusOut = gdk_event_copy(event);
    if (!g.focusTimer) g.focusTimer = g_timeout_add(80, _cr_focus_timer_cb, NULL);
    return TRUE;
}

/* --- The session --- */

BOOL _crb_popup_session_begin(CRWindowPeer ownerPeer) {
    GtkWidget *owner = _cr_window_peer_widget(ownerPeer);
    if (!owner || !gtk_widget_get_mapped(owner) || g.open) return NO;
    _cr_install_event_handler();
    GdkWindow *window = gtk_widget_get_window(owner);
    GdkSeat *seat = gdk_display_get_default_seat(gtk_widget_get_display(owner));
    GdkEvent *event = gtk_get_current_event();
    GdkGrabStatus status = gdk_seat_grab(seat, window, GDK_SEAT_CAPABILITY_ALL, TRUE, NULL,
                                         event && !event->any.send_event ? event : NULL, NULL, NULL);
    if (event && event->type == GDK_BUTTON_PRESS) {
        g_lastButton = event->button.button;
        _cr_clear_window(&g_lastPressWindow, event->button.window);
    }
    if (event) gdk_event_free(event);
    if (status != GDK_GRAB_SUCCESS) return NO;

    if (g.focusTimer) g_source_remove(g.focusTimer);
    g.focusTimer = 0;
    if (g.owner != owner) _cr_deliver_focus_out(); /* (of the session before) */
    g.open = YES;
    _cr_set_owner(owner);
    g.heldButtons = 0;
    _cr_clear_window(&g.heldWindow, NULL);
    g.pointerKnown = NO;
    g.ownerButton = 0;
    if (g_lastButton && g_lastPressWindow && gdk_window_get_toplevel(g_lastPressWindow) == window) {
        g.ownerButton = g_lastButton;
        g.heldButtons = 1u << (g_lastButton & 31);
        if (_cr_gtk_is_wayland(owner)) _cr_clear_window(&g.heldWindow, window);
        _cr_clear_window(&g.ownerPressWindow, g_lastPressWindow);
    }
    _cr_clear_window(&g.focused, g.keptFocusOut ? NULL : window);
    g_signal_connect(owner, "unmap", G_CALLBACK(_cr_owner_unmap_cb), NULL);
    if (!_cr_gtk_is_wayland(owner)) {
        G_GNUC_BEGIN_IGNORE_DEPRECATIONS
        g.active = gdk_screen_get_active_window(gtk_widget_get_screen(owner));
        G_GNUC_END_IGNORE_DEPRECATIONS
        if (g.active) g.activeTimer = g_timeout_add(200, _cr_active_window_cb, NULL);
    }
    return YES;
}

/* The event comes next, before those which wait already. gdk_event_put alone puts it behind them: the release of a press, which
   is there soon after it, would come first, and who gets the press would wait for its end. */
static void _cr_put_event_first(GdkEvent *event) {
    GdkDisplay *display = gdk_window_get_display(event->any.window);
    GQueue waiting = G_QUEUE_INIT;
    GdkEvent *next;
    while ((next = gdk_display_get_event(display))) g_queue_push_tail(&waiting, next);
    gdk_display_put_event(display, event);
    while ((next = g_queue_pop_head(&waiting))) {
        gdk_display_put_event(display, next);
        gdk_event_free(next);
    }
}

void _crb_popup_session_end(BOOL passOn) {
    if (!g.open) return;
    g.open = NO;
    _cr_typing_end();
    if (g.activeTimer) g_source_remove(g.activeTimer);
    g.activeTimer = 0;
    if (g.leaveIdle) g_source_remove(g.leaveIdle);
    g.leaveIdle = 0;
    _cr_clear_window(&g.active, NULL);
    _cr_clear_window(&g.pressWindow, NULL);
    _cr_clear_window(&g.heldWindow, NULL);
    _cr_clear_window(&g.ownerPressWindow, NULL);
    if (!g.ownerButton) g_lastButton = 0;
    g.ownerButton = 0;
    GtkWidget *owner = g.owner;
    g_signal_handlers_disconnect_by_func(owner, (gpointer)_cr_owner_unmap_cb, NULL);
    gdk_seat_ungrab(gdk_display_get_default_seat(gtk_widget_get_display(owner)));
    /* Wayland: the focus comes back from the popup; if it does not, the owner has lost it */
    if (g.keptFocusOut) {
        if (g.focusTimer) g_source_remove(g.focusTimer);
        _cr_clear_window(&g.focused, NULL);
        g.focusTimer = g_timeout_add(200, _cr_focus_timer_cb, NULL);
    } else {
        _cr_set_owner(NULL);
    }
    if (passOn && g.current && g.current->type == GDK_BUTTON_PRESS) _cr_put_event_first(g.current);
}

/* (a menu which is opened while another one is open ends that one: its loop has been told to stop, and returns after this
   one) */
void _crb_popup_run(void) {
    GMainLoop *outer = g.loop, *loop = g_main_loop_new(NULL, FALSE);
    g.loop = loop;
    _CRNestedLoopRun(loop);
    g.loop = outer;
    g_main_loop_unref(loop);
}

void _crb_popup_stop(void) {
    if (g.loop) g_main_loop_quit(g.loop);
}

/* --- Input --- */

/* The window of a popup the event came to, or NULL */
static _CRPopup *_cr_popup_of_event(GdkEvent *event) {
    GdkWindow *top = event->any.window ? gdk_window_get_toplevel(event->any.window) : NULL;
    for (guint i = 0; top && g.popups && i < g.popups->len; i++) {
        _CRPopup *p = g_ptr_array_index(g.popups, i);
        if (gtk_widget_get_window(p->window) == top) return p;
    }
    return NULL;
}

/* A copy of a mouse event for another window; the point stays where it is on the screen */
static GdkEvent *_cr_event_for_window(GdkEvent *event, GdkWindow *window) {
    int fromX = 0, fromY = 0, toX = 0, toY = 0;
    _cr_window_origin(event->any.window, &fromX, &fromY);
    _cr_window_origin(window, &toX, &toY);
    GdkEvent *copy = gdk_event_copy(event);
    g_object_unref(copy->any.window);
    copy->any.window = g_object_ref(window);
    double dx = fromX - toX, dy = fromY - toY;
    if (copy->type == GDK_MOTION_NOTIFY) {
        copy->motion.x += dx;
        copy->motion.y += dy;
    } else {
        copy->button.x += dx;
        copy->button.y += dy;
    }
    return copy;
}

/* X11 gives a press in the insets of a popup to the window of the popup, although it is for the owner under them. This is
   the press as the owner gets it when it is passed on, in its innermost window there. NULL: it is one of the owner's. */
static GdkEvent *_cr_press_for_owner(GdkEvent *event) {
    GdkWindow *window = gtk_widget_get_window(g.owner);
    if (event->type != GDK_BUTTON_PRESS || gdk_window_get_toplevel(event->any.window) == window) return NULL;
    GdkEvent *copy = _cr_event_for_window(event, window);
    GList *child = gdk_window_peek_children(window); /* (the one in front is the first) */
    while (child) {
        int x = 0, y = 0;
        gdk_window_get_position(child->data, &x, &y);
        double cx = copy->button.x - x, cy = copy->button.y - y;
        if (!gdk_window_is_visible(child->data) || gdk_window_get_pass_through(child->data) || cx < 0 || cy < 0 ||
            cx >= gdk_window_get_width(child->data) || cy >= gdk_window_get_height(child->data)) {
            child = child->next;
            continue;
        }
        window = child->data;
        copy->button.x = cx;
        copy->button.y = cy;
        child = gdk_window_peek_children(window);
    }
    g_object_unref(copy->any.window);
    copy->any.window = g_object_ref(window);
    return copy;
}

/* GTK handles an event of a popup. When the owner is modal (a sheet) GTK would give it to the owner: the popup is the
   modal one then, for as long as a button is down in it. */
static void _cr_do_popup_event(GdkEvent *event, GtkWidget *popup) {
    GtkWidget *modal = gtk_window_group_get_current_grab(gtk_window_get_group(GTK_WINDOW(popup)));
    g_object_ref(popup);
    if (modal && gtk_widget_get_toplevel(modal) != popup) gtk_grab_add(popup);
    gtk_main_do_event(event);
    if (!g.pressWindow && gtk_widget_has_grab(popup)) gtk_grab_remove(popup);
    g_object_unref(popup);
}

static void _cr_give_to_window(GdkEvent *event, GdkWindow *window) {
    if (gdk_window_is_destroyed(window)) return;
    GdkEvent *copy = _cr_event_for_window(event, window);
    _CRPopup *p = _cr_popup_of_event(copy);
    if (p) _cr_do_popup_event(copy, p->window);
    else gtk_main_do_event(copy);
    gdk_event_free(copy);
}

/* Where the point of an event is: in which popup, in the owner, or outside, with the point in window coordinates */
static BOOL _cr_locate(GdkWindow *window, double x, double y, CRPopupMouse *mouse) {
    int ox = 0, oy = 0;
    _cr_window_origin(window, &ox, &oy);
    x += ox;
    y += oy;
    GtkWidget *found = NULL;
    mouse->place = CRPopupPlaceOutside;
    for (guint i = g.popups->len; i > 0 && !found; i--) {
        _CRPopup *p = g_ptr_array_index(g.popups, i - 1);
        GdkWindow *gdk = gtk_widget_get_window(p->window);
        if (!gdk || !p->placed || !gtk_widget_get_mapped(p->window)) continue; /* (it is not there yet) */
        _cr_window_origin(gdk, &ox, &oy);
        if (p->over && !cairo_region_contains_point(p->mouseParts, (int)floor(x) - ox, (int)floor(y) - oy)) continue;
        GdkRectangle r = _cr_popup_input_rect(p);
        if (x >= ox + r.x && y >= oy + r.y && x < ox + r.x + r.width && y < oy + r.y + r.height) {
            found = p->window;
            mouse->place = CRPopupPlacePopup;
            mouse->window = p->nsWindow;
        }
    }
    if (!found) {
        found = g.owner;
        gdk_window_get_origin(gtk_widget_get_window(found), &ox, &oy);
        mouse->window = g_object_get_data(G_OBJECT(found), "cr-nswindow");
        /* (the events of the program's other windows come from these) */
        if (_cr_is_session_window(window) && x >= ox && y >= oy && x < ox + gtk_widget_get_allocated_width(found) &&
            y < oy + gtk_widget_get_allocated_height(found)) {
            mouse->place = CRPopupPlaceOwner;
        }
    }
    if (!mouse->window) return NO;
    x -= ox;
    y -= oy;
    GtkWidget *content = [((__bridge NSWindow *)mouse->window).contentView _gtkWidget];
    int cx = 0, cy = 0;
    int height = gtk_widget_get_allocated_height(content ?: found);
    /* (the fraction of the point is kept, GTK translates whole points) */
    if (content && gtk_widget_translate_coordinates(content, found, 0, 0, &cx, &cy)) {
        x -= cx;
        y -= cy;
    }
    mouse->point = NSMakePoint(x, height - y);
    return YES;
}

/* Wayland: the pointer is not followed outside of the program's windows. That it has left them all is told as one move
   outside. (When it goes from one to another the leave comes right before the enter.) */
static gboolean _cr_left_cb(gpointer data) {
    CRPopupMouse *mouse = data;
    g.leaveIdle = 0;
    if (g.open) _CRPopupMouseInput(mouse);
    return G_SOURCE_REMOVE;
}

static void _cr_forget_leave(void) {
    if (g.leaveIdle) g_source_remove(g.leaveIdle);
    g.leaveIdle = 0;
}

static gboolean _cr_take_mouse(GdkEvent *event);

/* Wayland, with a button down: the pointer is followed outside of the windows too, but the movement with which it leaves the
   window of the press, or comes back, is told only by the leave or the enter */
static void _cr_take_held_crossing(GdkEvent *event) {
    GdkEventCrossing *crossing = &event->crossing;
    if (!g.heldWindow || crossing->window != g.heldWindow || crossing->mode != GDK_CROSSING_NORMAL) return;
    GdkEvent *motion = gdk_event_new(GDK_MOTION_NOTIFY);
    motion->motion.window = g_object_ref(crossing->window);
    motion->motion.time = crossing->time;
    motion->motion.x = crossing->x;
    motion->motion.y = crossing->y;
    motion->motion.x_root = crossing->x_root;
    motion->motion.y_root = crossing->y_root;
    motion->motion.state = crossing->state;
    gdk_event_set_device(motion, gdk_event_get_device(event));
    _cr_take_mouse(motion);
    gdk_event_free(motion);
}

static void _cr_take_leave(GdkEvent *event) {
    GdkWindow *window = event->crossing.window;
    if (g.heldButtons && g.heldWindow) {
        _cr_take_held_crossing(event);
        return;
    }
    if (!_cr_gtk_is_wayland(g.owner) || event->crossing.mode != GDK_CROSSING_NORMAL || event->crossing.detail == GDK_NOTIFY_INFERIOR ||
        window != gdk_window_get_toplevel(window) || !_cr_is_session_window(window)) return;
    CRPopupMouse *mouse = g_new0(CRPopupMouse, 1);
    if (!_cr_locate(window, event->crossing.x, event->crossing.y, mouse)) {
        g_free(mouse);
        return;
    }
    if (mouse->place == CRPopupPlacePopup) {
        mouse->window = g_object_get_data(G_OBJECT(g.owner), "cr-nswindow");
        mouse->point = NSMakePoint(-1, -1); /* (somewhere outside) */
    }
    mouse->type = NSEventTypeMouseMoved;
    mouse->place = CRPopupPlaceOutside;
    _cr_forget_leave();
    g.leaveIdle = g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_left_cb, mouse, g_free);
}

/* Whether the pointer is at another point than at the last event (NO also when none is known) */
static BOOL _cr_pointer_moved(GdkWindow *window, double x, double y) {
    int ox = 0, oy = 0;
    _cr_window_origin(window, &ox, &oy);
    BOOL moved = g.pointerKnown && (fabs(x + ox - g.pointerX) >= 1 || fabs(y + oy - g.pointerY) >= 1);
    g.pointerX = x + ox;
    g.pointerY = y + oy;
    g.pointerKnown = YES;
    return moved;
}

/* Wayland: the movement which brings the pointer into a window comes as an enter alone. A window which appears under the
   pointer is entered too: that is no movement. */
static void _cr_take_enter(GdkEvent *event) {
    _cr_forget_leave();
    GdkWindow *window = event->crossing.window;
    if (g.heldButtons) _cr_take_held_crossing(event);
    if (!g.open || !_cr_gtk_is_wayland(g.owner) || event->crossing.mode != GDK_CROSSING_NORMAL || g.heldButtons ||
        window != gdk_window_get_toplevel(window) || !_cr_is_session_window(window)) return;
    if (!_cr_pointer_moved(window, event->crossing.x, event->crossing.y)) return;
    CRPopupMouse mouse;
    memset(&mouse, 0, sizeof(mouse));
    mouse.type = NSEventTypeMouseMoved;
    mouse.flags = _CRModifierFlagsFromGdk(event->crossing.state);
    if (_cr_locate(window, event->crossing.x, event->crossing.y, &mouse)) _CRPopupMouseInput(&mouse);
}

static NSEventType _cr_button_type(guint button, NSEventType left, NSEventType right, NSEventType other) {
    return button == GDK_BUTTON_PRIMARY ? left : button == GDK_BUTTON_SECONDARY ? right : other;
}

/* Wayland: as long as a button is down all events come to the surface in which it went down, with their points in it. When
   the pointer has left that surface GDK gives them to the window of the grab, the owner, but leaves the points as they are.
   Such an event as one of the surface it belongs to, else NULL. */
static GdkEvent *_cr_event_of_held_window(GdkEvent *event) {
    if (!g.heldButtons || !g.heldWindow || !event->any.window) return NULL;
    if (gdk_window_get_toplevel(event->any.window) == g.heldWindow) return NULL;
    GdkEvent *copy = gdk_event_copy(event);
    g_object_unref(copy->any.window);
    copy->any.window = g_object_ref(g.heldWindow);
    return copy;
}

static gboolean _cr_take_mouse_event(GdkEvent *event) {
    CRPopupMouse mouse;
    memset(&mouse, 0, sizeof(mouse));
    _cr_forget_leave();
    double x = 0, y = 0;
    GdkModifierType state = 0;
    gdk_event_get_coords(event, &x, &y);
    gdk_event_get_state(event, &state);
    _cr_pointer_moved(event->any.window, x, y);
    mouse.flags = _CRModifierFlagsFromGdk(state);
    guint button = 0;
    switch (event->type) {
        case GDK_BUTTON_PRESS:
        case GDK_TOUCH_BEGIN:
            button = event->type == GDK_BUTTON_PRESS ? event->button.button : GDK_BUTTON_PRIMARY;
            if (!g.heldButtons && _cr_gtk_is_wayland(g.owner)) {
                _cr_clear_window(&g.heldWindow, gdk_window_get_toplevel(event->any.window));
            }
            g.heldButtons |= 1u << (button & 31);
            mouse.type = _cr_button_type(button, NSEventTypeLeftMouseDown, NSEventTypeRightMouseDown, NSEventTypeOtherMouseDown);
            break;
        case GDK_BUTTON_RELEASE:
        case GDK_TOUCH_END:
        case GDK_TOUCH_CANCEL:
            button = event->type == GDK_BUTTON_RELEASE ? event->button.button : GDK_BUTTON_PRIMARY;
            g.heldButtons &= ~(1u << (button & 31));
            mouse.type = _cr_button_type(button, NSEventTypeLeftMouseUp, NSEventTypeRightMouseUp, NSEventTypeOtherMouseUp);
            break;
        case GDK_MOTION_NOTIFY:
        case GDK_TOUCH_UPDATE:
            for (guint i = 1; i < 32 && !button; i++) {
                if (g.heldButtons & (1u << i)) button = i;
            }
            mouse.type = button ? _cr_button_type(button, NSEventTypeLeftMouseDragged, NSEventTypeRightMouseDragged,
                                                  NSEventTypeOtherMouseDragged)
                                : NSEventTypeMouseMoved;
            break;
        default: /* GDK_SCROLL */
            mouse.type = NSEventTypeScrollWheel;
            if (event->scroll.direction == GDK_SCROLL_SMOOTH) {
                mouse.dx = event->scroll.delta_x;
                mouse.dy = event->scroll.delta_y;
            } else {
                mouse.dx = event->scroll.direction == GDK_SCROLL_LEFT ? -1 : event->scroll.direction == GDK_SCROLL_RIGHT ? 1 : 0;
                mouse.dy = event->scroll.direction == GDK_SCROLL_UP ? -1 : event->scroll.direction == GDK_SCROLL_DOWN ? 1 : 0;
            }
            break;
    }
    mouse.button = button;

    /* The press which opened the menu ends for the view which got it, before anything else comes of the release */
    if (event->type == GDK_BUTTON_RELEASE && button == g.ownerButton) {
        GdkWindow *window = g.ownerPressWindow ? g_object_ref(g.ownerPressWindow) : NULL;
        g.ownerButton = 0;
        g_lastButton = 0;
        if (window) {
            _cr_give_to_window(event, window);
            g_object_unref(window);
        }
        if (!g.open) return TRUE;
    }

    /* A press which the views of a popup got is theirs to the end, also when the pointer leaves the widget: X11 gives the
       events of a grab to the window under the pointer */
    BOOL ofPress = g.pressWindow && (mouse.type != NSEventTypeScrollWheel) && event->type != GDK_BUTTON_PRESS;
    GdkWindow *pressWindow = ofPress ? g_object_ref(g.pressWindow) : NULL;
    if (event->type == GDK_BUTTON_RELEASE && button == g.pressButton) _cr_clear_window(&g.pressWindow, NULL);

    /* The secondary button may open a menu of another window: the press goes on to that one if it ends the session */
    BOOL forOther = event->type == GDK_BUTTON_PRESS && button == GDK_BUTTON_SECONDARY &&
                    !_cr_is_session_window(event->any.window);

    GdkEvent *outer = g.current;
    BOOL located = _cr_locate(event->any.window, x, y, &mouse);
    GdkEvent *ofOwner = located && mouse.place == CRPopupPlaceOwner ? _cr_press_for_owner(event) : NULL;
    g.current = ofOwner ?: event;
    BOOL taken = !located || _CRPopupMouseInput(&mouse);
    g.current = outer;
    if (ofOwner) gdk_event_free(ofOwner);
    if (forOther && !g.open) {
        _cr_put_event_first(event);
        return TRUE;
    }

    /* (the release goes to the widget which has the press in any case: it would wait for it) */
    if (pressWindow) {
        if (!taken || event->type == GDK_BUTTON_RELEASE) _cr_give_to_window(event, pressWindow);
        g_object_unref(pressWindow);
        return TRUE;
    }
    _CRPopup *popup = _cr_popup_of_event(event);
    if (taken || !g.open || mouse.place != CRPopupPlacePopup || !popup) return TRUE;
    if (event->type == GDK_BUTTON_PRESS) {
        _cr_clear_window(&g.pressWindow, event->button.window);
        g.pressButton = button;
    }
    _cr_do_popup_event(event, popup->window);
    return TRUE;
}

static gboolean _cr_take_mouse(GdkEvent *event) {
    GdkEvent *copy = _cr_event_of_held_window(event);
    gboolean taken = _cr_take_mouse_event(copy ?: event);
    if (copy) gdk_event_free(copy);
    return taken;
}

/* The text widget has the key. It goes from the focus widget up to the popup, not through the window's own handling: the
   shortcuts of the main menu are not for a menu which is open. */
static gboolean _cr_type_key(GdkEvent *event) {
    GtkWidget *popup = g.typing;
    GdkWindow *window = popup ? gtk_widget_get_window(popup) : NULL;
    if (!window) return FALSE;
    GdkEvent *copy = gdk_event_copy(event);
    g_object_unref(copy->key.window);
    copy->key.window = g_object_ref(window);
    g_object_ref(popup);
    gboolean handled = gtk_window_propagate_key_event(GTK_WINDOW(popup), &copy->key);
    g_object_unref(popup);
    gdk_event_free(copy);
    return handled;
}

static void _cr_take_key(GdkEvent *event) {
    BOOL press = event->type == GDK_KEY_PRESS;
    guint keycode = event->key.hardware_keycode;
    if (g.composing) {
        /* Return, Escape and the arrows are the input method's now */
        if (_cr_type_key(event) || g.composing) return;
    }
    CRKey key = _CRKeyFromGdk(event->key.keyval);
    if (!_CRKeyModifierFlag(key)) {
        if (press) _CRGtkKeyWentDown(keycode);
        else _CRGtkKeyWentUp(keycode);
    }
    if (_CRPopupKeyInput(press, key, keycode, _CRModifierFlagsFromGdk(event->key.state))) return;
    if (g.open) _cr_type_key(event);
}

/* Not by this program. That ends the session, unless the popup has no part in it any more. */
static void _cr_popup_gone(_CRPopup *p) {
    if (p->leaving) _cr_popup_hide(p);
    else _CRPopupSessionBroken(CRPopupEndDismissed);
}

gboolean _cr_popup_take_event(GdkEvent *event) {
    if (!g.open) {
        if (event->type == GDK_KEY_PRESS || event->type == GDK_KEY_RELEASE) {
            _CRPopup *p = _cr_popup_of_event(event);
            GdkWindow *root = p && p->leaving && _cr_popup_root(p) ? gtk_widget_get_window(_cr_popup_root(p)) : NULL;
            if (root) {
                g_object_unref(event->key.window);
                event->key.window = g_object_ref(root);
            }
            return FALSE;
        }
        if (event->type == GDK_BUTTON_PRESS) {
            g_lastButton = event->button.button;
            _cr_clear_window(&g_lastPressWindow, event->button.window);
        } else if (event->type == GDK_BUTTON_RELEASE && event->button.button == g_lastButton) {
            g_lastButton = 0;
        }
        if (event->type == GDK_FOCUS_CHANGE && g.keptFocusOut && g.owner) {
            if (_cr_take_focus_change(event)) return TRUE;
        }
        return FALSE;
    }
    GdkWindow *window = event->any.window;
    switch (event->type) {
        case GDK_BUTTON_PRESS:
        case GDK_BUTTON_RELEASE:
        case GDK_MOTION_NOTIFY:
        case GDK_TOUCH_BEGIN:
        case GDK_TOUCH_UPDATE:
        case GDK_TOUCH_END:
        case GDK_TOUCH_CANCEL:
            return _cr_take_mouse(event);
        case GDK_SCROLL:
            /* (the end of a movement on a touchpad) */
            if (event->scroll.is_stop) return _cr_popup_of_event(event) == NULL;
            return _cr_take_mouse(event);
        case GDK_2BUTTON_PRESS:
        case GDK_3BUTTON_PRESS:
            /* comes after the press it belongs to */
            return !g.pressWindow || !_cr_popup_of_event(event);
        case GDK_KEY_PRESS:
        case GDK_KEY_RELEASE:
            _cr_take_key(event);
            return TRUE;
        case GDK_ENTER_NOTIFY:
            _cr_take_enter(event);
            return _cr_popup_of_event(event) == NULL;
        case GDK_LEAVE_NOTIFY:
            _cr_take_leave(event);
            return FALSE;
        case GDK_FOCUS_CHANGE:
            return _cr_take_focus_change(event);
        case GDK_GRAB_BROKEN:
            if (window == gtk_widget_get_window(g.owner) && !event->grab_broken.implicit &&
                event->grab_broken.grab_window != window) {
                _CRPopupSessionBroken(CRPopupEndDismissed);
            }
            return FALSE;
        case GDK_UNMAP:
            /* (not by this program: the owner has a signal, and a popup is not in the list any more then) */
            if (_cr_popup_of_event(event)) _cr_popup_gone(_cr_popup_of_event(event));
            else if (window == gtk_widget_get_window(g.owner)) _CRPopupSessionBroken(CRPopupEndOwnerGone);
            return FALSE;
        case GDK_WINDOW_STATE: {
            GdkWindowState changed = event->window_state.changed_mask, now = event->window_state.new_window_state;
            if (_cr_popup_of_event(event)) {
                /* the compositor has closed it */
                if (changed & now & GDK_WINDOW_STATE_WITHDRAWN) _cr_popup_gone(_cr_popup_of_event(event));
            } else if (window == gtk_widget_get_window(g.owner)) {
                if (changed & now & (GDK_WINDOW_STATE_WITHDRAWN | GDK_WINDOW_STATE_ICONIFIED)) {
                    _CRPopupSessionBroken(CRPopupEndOwnerGone);
                } else if ((changed & GDK_WINDOW_STATE_FOCUSED) && !(now & GDK_WINDOW_STATE_FOCUSED)) {
                    _CRPopupSessionBroken(CRPopupEndDeactivated);
                }
            }
            return FALSE;
        }
        default:
            return FALSE;
    }
}
