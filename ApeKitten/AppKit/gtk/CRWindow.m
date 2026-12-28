/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The GTK side of a window, the same for both versions: a GtkWindow with a vertical box holding the menu bar, the
 * toolbar and the content (backend/_crb_window.h). What happens to the window goes to the shared code (_CRWindow.h),
 * and so does its input (_CREvents.h): GTK 4 calls the dispatch functions from controllers of the toplevel (below), GTK 3
 * from its input router (gtk3/CRInput.m). The focus GTK moves about by itself (mapping, menu popovers) is dealt with
 * here, the first responder follows it.
 */

#import "_cr_internal_gtk.h"
#import "../_CRMenuBarVisibility.h"
#import "../_CRToolbar.h"
#if CR_GTK == 4
#include <dlfcn.h>
#endif

#define CR_MODAL_BLOCKED "cr-modal-blocked" /* object data of a toplevel which a modal session blocks */

extern void _CRApplyThemeClass(GtkWidget *window);

@interface _CRGtkWindow : NSObject {
@public
    GtkWidget *window; /* NULL once it is destroyed */
    GtkWidget *rootBox;
    GtkWidget *menuBarWidget;
    GtkWidget *toolbarWidget;
    GtkWidget *contentWidget;
    BOOL menuHidden;      /* the menu bar takes no room */
    BOOL focusSettling;  /* GTK 4: the window has just been mapped, GTK's focus changes do not reach the first responder */
    BOOL focusShowing;    /* GTK 3: the window is being shown, which gives the focus to its first control */
    BOOL menuFocusActive; /* the GTK focus is in (or was just in) a menu popover: the first responder is kept */
    BOOL ownsSheetGroup;  /* this window made the GTK window group which keeps its sheet's modality to itself */
    BOOL placed;          /* -center chose a position which the window, not shown yet, takes when it is */
    int placedX, placedY, placedHeight; /* of its top left, Y down */
    /* A centred window is centred again by the size it really gets when it is shown (its content may need more or
       less than was known before): 1 over a point, 2 on the monitor's area */
    int centreMode;
    double centreX, centreY; /* mode 1: the point (Y down) */
    GdkRectangle centreArea; /* the area it stays in */
    int centreWidth, centreHeight; /* the size the position was worked out for */
    int allocatedWidth, allocatedHeight; /* the window's last size: only another size is told to the shared code */
#if CR_GTK == 4
    int wantedWidth, wantedHeight; /* the size without what GTK draws around it, not known before the window is realized */
#else
    int maxWidth, maxHeight;       /* the largest size, 0: none */
    int givenMaxWidth, givenMaxHeight; /* ... as GTK has it, 0: it was not given one */
#endif
}
@end

@implementation _CRGtkWindow
@end

static _CRGtkWindow *_cr_peer(CRWindowPeer peer) {
    return (__bridge _CRGtkWindow *)peer;
}

/* The GTK side of a window, nil once its GtkWindow is gone */
static _CRGtkWindow *_cr_state(NSWindow *win) {
    return _cr_peer([win _windowPeer]);
}

GtkWidget *_cr_window_peer_widget(CRWindowPeer peer) {
    return peer ? _cr_peer(peer)->window : NULL;
}

@implementation NSWindow (CRGtk)
- (GtkWidget *)_gtkWindowWidget { return _cr_window_peer_widget([self _windowPeer]); }
@end

/* The NSWindow of a toplevel (unretained; cleared before the window goes) */
NSWindow *_cr_window_for_widget(GtkWidget *widget) {
    GtkWidget *root = widget ? _cr_gtk_toplevel(widget) : NULL;
    if (!root) return nil;
    return (__bridge NSWindow *)g_object_get_data(G_OBJECT(root), "cr-nswindow");
}

/* --- What happens to the window --- */

static void _cr_window_destroy_cb(GtkWidget *widget, gpointer user_data) {
    NSWindow *win = (__bridge NSWindow *)user_data;
    CRWindowPeer peer = [win _windowPeer];
    if (!peer) return;
    g_object_set_data(G_OBJECT(widget), "cr-nswindow", NULL);
    _CRGtkWindow *state = CFBridgingRelease(peer);
    state->window = NULL;
    state->rootBox = NULL;
    state->menuBarWidget = NULL;
    state->toolbarWidget = NULL;
    state->contentWidget = NULL;
    _CRWindowPeerDestroyed(win);
}

/* The close button of the title bar: ask the delegate, then hide. Returning TRUE stops GTK from destroying it. */
static gboolean _cr_window_close_request_cb(GtkWindow *window, gpointer user_data) {
    if (g_object_get_data(G_OBJECT(window), CR_MODAL_BLOCKED)) return TRUE;
    NSWindow *win = (__bridge NSWindow *)user_data;
    [win performClose:nil];
    return TRUE;
}

/* --- Modal sessions ---
   GTK's own modality works within a window group, which the sheets use already (and it would leave the sheets' groups
   usable), so the input of a blocked window is taken away instead. */

static BOOL _cr_event_is_input(GdkEventType type) {
#if CR_GTK == 3
    return type == GDK_BUTTON_PRESS || type == GDK_2BUTTON_PRESS || type == GDK_3BUTTON_PRESS ||
           type == GDK_MOTION_NOTIFY || type == GDK_KEY_PRESS || type == GDK_SCROLL || type == GDK_TOUCH_BEGIN ||
           type == GDK_TOUCH_UPDATE;
#else
    return type == GDK_BUTTON_PRESS || type == GDK_MOTION_NOTIFY || type == GDK_KEY_PRESS || type == GDK_SCROLL ||
           type == GDK_TOUCH_BEGIN || type == GDK_TOUCH_UPDATE || type == GDK_TOUCHPAD_SWIPE ||
           type == GDK_TOUCHPAD_PINCH;
#endif
}

#if CR_GTK == 3
/* The pointer is used, or the window manager does something with the window: with Alt and a button it takes the pointer, of
   which the window hears only that it has left, and then that the window is at another place */
static BOOL _cr_event_uses_pointer(GdkEvent *event) {
    switch (event->type) {
        case GDK_BUTTON_PRESS: case GDK_SCROLL: case GDK_CONFIGURE: case GDK_TOUCH_BEGIN: return YES;
        case GDK_ENTER_NOTIFY: return event->crossing.mode != GDK_CROSSING_NORMAL;
        case GDK_LEAVE_NOTIFY:
            return event->crossing.mode != GDK_CROSSING_NORMAL ||
                   (event->crossing.detail != GDK_NOTIFY_INFERIOR && event->crossing.window &&
                    gdk_window_get_effective_toplevel(event->crossing.window) == event->crossing.window);
        default: return NO;
    }
}

/* In the place of GTK's own handler of the display's events, which it calls */
static void _cr_modal_event_handler(GdkEvent *event, gpointer data) {
    (void)data;
    if (_cr_event_uses_pointer(event)) _CRMenuBarForgetAlt();
    if (_cr_popup_take_event(event)) return;
    if (_cr_event_is_input(event->type)) {
        GtkWidget *widget = gtk_get_event_widget(event);
        GtkWidget *top = widget ? gtk_widget_get_toplevel(widget) : NULL;
        if (top && g_object_get_data(G_OBJECT(top), CR_MODAL_BLOCKED)) return;
    }
    gtk_main_do_event(event);
}

void _cr_install_event_handler(void) {
    static BOOL installed;
    if (installed) return;
    installed = YES;
    gdk_event_handler_set(_cr_modal_event_handler, NULL, NULL);
}
#else
/* Before everything else of the window; its own controllers ask too (one which handles an event does not keep the
   others of the same widget from it) */
static gboolean _cr_window_modal_cb(GtkEventControllerLegacy *controller, GdkEvent *event, gpointer user_data) {
    (void)user_data;
    GtkWidget *window = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(controller));
    return g_object_get_data(G_OBJECT(window), CR_MODAL_BLOCKED) && _cr_event_is_input(gdk_event_get_event_type(event));
}
#endif

void _crb_window_set_modal_blocked(CRWindowPeer peer, BOOL blocked) {
    GtkWidget *window = _cr_peer(peer)->window;
    if (!window) return;
#if CR_GTK == 3
    if (blocked) _cr_install_event_handler();
#endif
    g_object_set_data(G_OBJECT(window), CR_MODAL_BLOCKED, blocked ? GINT_TO_POINTER(1) : NULL);
}

/* --- Position on the screen ---
   GTK 3 knows it, but for Wayland, which tells a program nothing about where its windows are. GTK 4 has no call for it:
   on X11 the X server is asked, through functions looked up in the libraries GTK has loaded. */

#if CR_GTK == 4
typedef struct {
    void *display;
    unsigned long xid; /* 0 before the window is realized */
    int (*translate)(void *, unsigned long, unsigned long, int, int, int *, int *, unsigned long *);
    unsigned long (*root)(void *);
    int (*move)(void *, unsigned long, int, int);
    int (*flush)(void *);
} _CRX11Window;

/* NO if the display is not an X11 one */
static BOOL _cr_x11_window(GtkWidget *window, _CRX11Window *x) {
    GdkDisplay *display = gtk_widget_get_display(window);
    if (strcmp(G_OBJECT_TYPE_NAME(display), "GdkX11Display") != 0) return NO;
    void *(*xdisplay)(GdkDisplay *) = (void *(*)(GdkDisplay *))dlsym(RTLD_DEFAULT, "gdk_x11_display_get_xdisplay");
    unsigned long (*xid)(GdkSurface *) =
        (unsigned long (*)(GdkSurface *))dlsym(RTLD_DEFAULT, "gdk_x11_surface_get_xid");
    *(void **)&x->translate = dlsym(RTLD_DEFAULT, "XTranslateCoordinates");
    *(void **)&x->root = dlsym(RTLD_DEFAULT, "XDefaultRootWindow");
    *(void **)&x->move = dlsym(RTLD_DEFAULT, "XMoveWindow");
    *(void **)&x->flush = dlsym(RTLD_DEFAULT, "XFlush");
    if (!xdisplay || !xid || !x->translate || !x->root || !x->move || !x->flush) return NO;
    x->display = xdisplay(display);
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
    x->xid = surface ? xid(surface) : 0;
    return YES;
}

/* Moves the window so that its top left (without the shadow around it) is there */
static void _cr_x11_move(GtkWidget *window, int left, int top) {
    _CRX11Window x;
    if (!_cr_x11_window(window, &x) || !x.xid) return;
    double tx = 0, ty = 0;
    gtk_native_get_surface_transform(GTK_NATIVE(window), &tx, &ty);
    int scale = gtk_widget_get_scale_factor(window);
    x.move(x.display, x.xid, (int)((left - tx) * scale), (int)((top - ty) * scale));
    x.flush(x.display);
}

/* How far the window is inside the title bar and borders which a window manager has put around it, in points: a move
   places those. (0 with the title bar GTK draws itself.) */
static void _cr_x11_frame_extents(GtkWidget *window, double *left, double *top) {
    *left = *top = 0;
    _CRX11Window x;
    if (!_cr_x11_window(window, &x) || !x.xid) return;
    unsigned long (*atom)(void *, const char *, int);
    int (*property)(void *, unsigned long, unsigned long, long, long, int, unsigned long, unsigned long *, int *,
                    unsigned long *, unsigned long *, unsigned char **);
    int (*release)(void *);
    *(void **)&atom = dlsym(RTLD_DEFAULT, "XInternAtom");
    *(void **)&property = dlsym(RTLD_DEFAULT, "XGetWindowProperty");
    *(void **)&release = dlsym(RTLD_DEFAULT, "XFree");
    if (!atom || !property || !release) return;
    unsigned long type = 0, count = 0, rest = 0;
    int format = 0;
    unsigned char *data = NULL;
    if (property(x.display, x.xid, atom(x.display, "_NET_FRAME_EXTENTS", 0), 0, 4, 0, 0, &type, &format, &count, &rest,
                 &data) == 0 && data && format == 32 && count == 4) {
        const long *extents = (const long *)(const void *)data; /* left, right, top, bottom */
        int scale = gtk_widget_get_scale_factor(window);
        *left = (double)extents[0] / scale;
        *top = (double)extents[2] / scale;
    }
    if (data) release(data);
}
#endif

/* The top left of the window's surface on the screen and, in it, the origin of window coordinates; Y down */
static BOOL _cr_window_position(GtkWidget *window, GtkWidget *content, double *x, double *y) {
    if (!gtk_widget_get_realized(window)) return NO;
    int height = content ? _cr_gtk_height(content) : 0;
    double px = 0, py = 0;
    if (height <= 1 || !_cr_gtk_translate_point(content, window, 0, height, &px, &py)) {
        px = 0;
        py = _cr_gtk_height(window);
    }
#if CR_GTK == 3
    if (strcmp(G_OBJECT_TYPE_NAME(gtk_widget_get_display(window)), "GdkWaylandDisplay") == 0) return NO;
    int ox = 0, oy = 0;
    gdk_window_get_origin(gtk_widget_get_window(window), &ox, &oy);
    *x = ox + px;
    *y = oy + py;
#else
    _CRX11Window x11;
    if (!_cr_x11_window(window, &x11) || !x11.xid) return NO;
    int ox = 0, oy = 0;
    unsigned long child = 0;
    x11.translate(x11.display, x11.xid, x11.root(x11.display), 0, 0, &ox, &oy, &child);
    double tx = 0, ty = 0;
    gtk_native_get_surface_transform(GTK_NATIVE(window), &tx, &ty);
    int scale = gtk_widget_get_scale_factor(window);
    *x = (double)ox / scale + tx + px;
    *y = (double)oy / scale + ty + py;
#endif
    return YES;
}

BOOL _crb_window_screen_origin(CRWindowPeer peer, CRViewPeer content, NSPoint *origin) {
    _CRGtkWindow *s = _cr_peer(peer);
    GdkRectangle primary;
    if (!s->window || !_cr_gtk_monitor_geometry(0, &primary, NULL)) return NO;
    double x, y;
    if (s->placed) {
        x = s->placedX;
        y = s->placedY + s->placedHeight;
    } else if (!_cr_window_position(s->window, (GtkWidget *)content, &x, &y)) {
        return NO;
    }
    *origin = NSMakePoint(x, primary.y + primary.height - y);
    return YES;
}

/* A popover has a window (GTK 3) or a surface (GTK 4) of its own, as a window has */
BOOL _crb_view_popover_frame(CRViewPeer view, NSRect *frame) {
    GtkWidget *popover = gtk_widget_get_ancestor((GtkWidget *)view, GTK_TYPE_POPOVER);
    GdkRectangle primary;
    double x, y;
    if (!popover || !gtk_widget_get_mapped(popover) || !_cr_gtk_monitor_geometry(0, &primary, NULL) ||
        !_cr_window_position(popover, NULL, &x, &y)) {
        return NO;
    }
    *frame = NSMakeRect(x, primary.y + primary.height - y, _cr_gtk_width(popover), _cr_gtk_height(popover));
    return YES;
}

/* The size a window which is not shown yet will have: what the program asked for (its default size), or the least room
   its content needs if that is more (the layout of the program's views can need more than it asked for) */
static void _cr_window_expected_size(_CRGtkWindow *s, int *width, int *height) {
    if (gtk_widget_get_mapped(s->window)) {
        *width = _cr_gtk_width(s->rootBox);
        *height = _cr_gtk_height(s->rootBox);
        return;
    }
    int w = 0, h = 0;
    _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_HORIZONTAL, -1, &w, NULL);
    if (w < *width) w = *width;
    _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_VERTICAL, w, &h, NULL);
    *width = w;
    if (h > *height) *height = h;
}

/* Puts the top left of the window at x, y (Y down); a window which is not mapped yet takes the place when it is */
static void _cr_window_place(_CRGtkWindow *s, int x, int y, int height) {
    GtkWidget *window = s->window;
    BOOL mapped = gtk_widget_get_mapped(window) ? YES : NO;
#if CR_GTK == 3
    gtk_window_move(GTK_WINDOW(window), x, y);
#else
    if (mapped) _cr_x11_move(window, x, y);
#endif
    s->placed = !mapped;
    s->placedX = x;
    s->placedY = y;
    s->placedHeight = height;
    s->centreMode = 0;
}

/* The top left of a window of this size which is centred as the window asked (centreMode) */
static void _cr_window_centred_position(_CRGtkWindow *s, int width, int height, int *x, int *y) {
    GdkRectangle area = s->centreArea;
    if (s->centreMode == 1) {
        *x = (int)(s->centreX - width / 2.0);
        *y = (int)(s->centreY - height / 2.0);
        if (*x + width > area.x + area.width) *x = area.x + area.width - width;
        if (*y + height > area.y + area.height) *y = area.y + area.height - height;
        if (*x < area.x) *x = area.x;
        if (*y < area.y) *y = area.y;
    } else {
        *x = area.x + (area.width - width) / 2;
        *y = area.y + (area.height > height ? (area.height - height) / 3 : 0);
    }
}

static void _cr_window_release_cb(gpointer data) {
    if (data) (void)(__bridge_transfer id)data;
}

/* The window has been shown and laid out: if it got another size than the position was worked out for, it is
   centred again (once) */
static gboolean _cr_window_recentre_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    _CRGtkWindow *s = _cr_state(win);
    if (!s || !s->window || !s->centreMode) return G_SOURCE_REMOVE;
    GtkWidget *window = s->window;
    int mode = s->centreMode;
    s->centreMode = 0;
    int width = _cr_gtk_width(s->rootBox), height = _cr_gtk_height(s->rootBox);
    if (mode == 0 || width <= 1 || height <= 1 || (width == s->centreWidth && height == s->centreHeight)) {
        return G_SOURCE_REMOVE;
    }
    s->centreMode = mode;
    int x, y;
    _cr_window_centred_position(s, width, height, &x, &y);
    s->centreMode = 0;
#if CR_GTK == 3
    gtk_window_move(GTK_WINDOW(window), x, y);
#else
    _cr_x11_move(window, x, y);
#endif
    return G_SOURCE_REMOVE;
}

void _crb_window_center(CRWindowPeer peer, int width, int height) {
    _CRGtkWindow *s = _cr_peer(peer);
    GtkWidget *window = s->window;
    if (!window) return;
    _cr_window_expected_size(s, &width, &height);
    GdkRectangle area;
    if (!_cr_gtk_widget_monitor(window, &area, NULL)) return;
#if CR_GTK == 3
    if (strcmp(G_OBJECT_TYPE_NAME(gtk_widget_get_display(window)), "GdkWaylandDisplay") == 0) return;
    GdkDisplay *display = gtk_widget_get_display(window);
    GdkMonitor *monitor = gtk_widget_get_realized(window)
                              ? gdk_display_get_monitor_at_window(display, gtk_widget_get_window(window))
                              : gdk_display_get_primary_monitor(display);
    if (monitor) gdk_monitor_get_workarea(monitor, &area); /* without the panels */
#else
    _CRX11Window x11;
    if (!_cr_x11_window(window, &x11)) return;
#endif
    s->centreArea = area;
    s->centreMode = 2;
    int x, y;
    _cr_window_centred_position(s, width, height, &x, &y);
    _cr_window_place(s, x, y, height);
    s->centreMode = 2;
    s->centreWidth = width;
    s->centreHeight = height;
}

/* Whether the program can place its windows here (not on Wayland) */
static BOOL _cr_window_can_place(GtkWidget *window) {
#if CR_GTK == 3
    return strcmp(G_OBJECT_TYPE_NAME(gtk_widget_get_display(window)), "GdkWaylandDisplay") != 0;
#else
    _CRX11Window x11;
    return _cr_x11_window(window, &x11);
#endif
}

/* The top left of the window (Y down, without the shadow around it), as far as the system tells */
static BOOL _cr_window_top_left_down(_CRGtkWindow *s, int width, int height, double *x, double *y) {
    GtkWidget *window = s->window;
    if (s->placed) {
        *x = s->placedX;
        *y = s->placedY;
        return YES;
    }
    if (!window || !gtk_widget_get_mapped(window) || !_cr_window_can_place(window)) return NO;
    (void)width;
    (void)height;
#if CR_GTK == 3
    int ix = 0, iy = 0;
    gtk_window_get_position(GTK_WINDOW(window), &ix, &iy);
    *x = ix;
    *y = iy;
    return YES;
#else
    double bx, by, left, top;
    if (!_cr_window_position(window, NULL, &bx, &by)) return NO;
    _cr_x11_frame_extents(window, &left, &top);
    *x = bx - left;
    *y = by - _cr_gtk_height(window) - top;
    return YES;
#endif
}

BOOL _crb_window_top_left(CRWindowPeer peer, int width, int height, NSPoint *topLeft) {
    _CRGtkWindow *s = _cr_peer(peer);
    GdkRectangle primary;
    double x, y;
    if (!s->window || !_cr_gtk_monitor_geometry(0, &primary, NULL) ||
        !_cr_window_top_left_down(s, width, height, &x, &y)) {
        return NO;
    }
    *topLeft = NSMakePoint(x, primary.y + primary.height - y);
    return YES;
}

void _crb_window_move_to(CRWindowPeer peer, NSPoint topLeft, int width, int height) {
    _CRGtkWindow *s = _cr_peer(peer);
    GdkRectangle primary;
    if (!s->window || !_cr_window_can_place(s->window) || !_cr_gtk_monitor_geometry(0, &primary, NULL)) return;
    if (gtk_widget_get_mapped(s->window)) height = _cr_gtk_height(s->window);
    (void)width;
    _cr_window_place(s, (int)topLeft.x, (int)(primary.y + primary.height - topLeft.y), height);
}

void _crb_window_center_over(CRWindowPeer peer, CRWindowPeer other, int width, int height) {
    _CRGtkWindow *s = _cr_peer(peer);
    _CRGtkWindow *o = other ? _cr_peer(other) : NULL;
    double ox, oy;
    if (!s->window || !o || o == s || !o->window || !gtk_widget_get_mapped(o->window) ||
        !_cr_window_can_place(s->window) || !_cr_window_top_left_down(o, 0, 0, &ox, &oy)) {
        _crb_window_center(peer, width, height);
        return;
    }
    _cr_window_expected_size(s, &width, &height);
    int ow = _cr_gtk_width(o->window), oh = _cr_gtk_height(o->window);
    GdkRectangle area;
    if (!_cr_gtk_widget_monitor(o->window, &area, NULL)) {
        _crb_window_center(peer, width, height);
        return;
    }
#if CR_GTK == 3
    GdkMonitor *monitor = gdk_display_get_monitor_at_window(gtk_widget_get_display(o->window),
                                                            gtk_widget_get_window(o->window));
    if (monitor) gdk_monitor_get_workarea(monitor, &area);
#endif
    s->centreArea = area;
    s->centreMode = 1;
    s->centreX = ox + ow / 2.0;
    s->centreY = oy + oh / 2.0;
    int x, y;
    _cr_window_centred_position(s, width, height, &x, &y);
    _cr_window_place(s, x, y, height);
    s->centreMode = 1;
    s->centreWidth = width;
    s->centreHeight = height;
}

#if CR_GTK == 4
static gboolean _cr_window_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
    NSWindow *window = (__bridge NSWindow *)user_data;
    if (g_object_get_data(G_OBJECT(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))), CR_MODAL_BLOCKED)) {
        return TRUE;
    }
    CRKey key = _CRKeyFromGdk(keyval);
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(window, key, keycode, flags, YES);
        return FALSE;
    }
    _CRGtkKeyWentDown(keycode);
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
    return _CRWindowKeyPressed(window, focus, key, keycode, flags) ? TRUE : FALSE;
}

static void _cr_window_key_released_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state,
                                       gpointer user_data) {
    (void)c;
    _CRGtkKeyWentUp(keycode);
    _CRWindowFlagsChanged((__bridge NSWindow *)user_data, _CRKeyFromGdk(keyval), keycode,
                          _CRModifierFlagsFromGdk(state), NO);
}

static void _cr_window_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = _cr_state(win);
    GtkWidget *window = s ? s->window : NULL;
    if (window && g_object_get_data(G_OBJECT(window), CR_MODAL_BLOCKED)) return;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    NSPoint point;
    NSView *content = win.contentView;
    GtkWidget *contentWidget = content ? [content _peer] : NULL;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (window && contentWidget && gtk_widget_compute_point(window, contentWidget, &in, &out)) {
        point = NSMakePoint(out.x, (CGFloat)gtk_widget_get_height(contentWidget) - out.y);
    } else {
        int wh = window ? gtk_widget_get_height(window) : 0;
        point = NSMakePoint(x, (CGFloat)wh - y);
    }
    if (!_CRWindowSendMouseDown(win, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)), point)) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    }
}
#endif

static void _cr_window_active_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !_cr_state(win)) return;
    _CRGtkForgetHeldKey();
    _CRWindowKeyStateChanged(win, gtk_window_is_active(GTK_WINDOW(object)) ? YES : NO);
}

/* "notify::scale-factor" of the toplevel (both GTK versions emit it when the window gets another scale factor, for
   instance on another monitor) */
static void _cr_window_scale_factor_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)object;
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && _cr_state(win)) [win _backingScaleMayHaveChanged];
}

/* --- The focus ---
   The first responder follows the GTK focus (the NSView whose widget, or a widget inside it, has the focus), on both
   backends. */

/* GTK gives the focus of a window which has none to the first widget Tab would stop at. A button does not get it so: as in
   AppKit the first focus goes to a text field, a table or a view like these (NSWindow.m), or to nothing. */
static BOOL _cr_focus_is_on_push_control(GtkWidget *focus) {
    NSView *view = focus ? _crb_focus_view(focus) : nil;
    return view && _CRViewIsPushControl(view) && !_CRViewAcceptsFocusByItself(view);
}

#if CR_GTK == 3
/* "set-focus", before GTK moves the focus and tells the widget which loses it */
static void _cr_window_will_set_focus_cb(GtkWindow *window, GtkWidget *widget, gpointer user_data) {
    (void)user_data;
    _cr_text_focus_will_move(window, widget);
}

/* "set-focus" (connected with _after: the focus has moved when it runs; GTK 3 has no focus-widget property) */
static void _cr_window_set_focus_cb(GtkWindow *window, GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (!s || _CRWindowIsChangingFirstResponder(win)) return;
    if (s->focusShowing && _cr_focus_is_on_push_control(gtk_window_get_focus(window))) {
        gtk_window_set_focus(window, NULL);
        return;
    }
    if (_cr_text_keeps_responder(win, gtk_window_get_focus(window))) return;
    _CRWindowFocusChanged(win, gtk_window_get_focus(window));
}
#endif

#if CR_GTK == 4
/* The menus (popovers) which take the focus while they are open. On GTK 3 there is nothing of this: a menu is a window
   of its own which grabs the pointer, and the focus of the window stays where it was. */
static BOOL _cr_focus_is_in_menu_popover(GtkWidget *focus);

static void _cr_window_focus_widget_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (!s || _CRWindowIsChangingFirstResponder(win)) return;
    if (s->focusSettling) return; /* GTK is still moving the focus about while it maps the window */
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(object));
    /* A menu (a context menu, the list of a popup button, the context menu of a text field) takes the GTK keyboard
     * focus while it is open, and GTK puts it somewhere else when the menu closes. AppKit's menus do not touch the
     * first responder, so while one is open the window keeps the responder it had, and when the last one has closed
     * the GTK focus is moved back to it (_cr_menu_popover_unmap_hook). */
    if (_cr_focus_is_in_menu_popover(focus)) {
        s->menuFocusActive = YES;
        return;
    }
    if (s->menuFocusActive) return;
    _CRWindowFocusChanged(win, focus);
}

/* A GtkPopover that is a menu of the window: not an NSPopover (its contents are views, which can be first responder)
 * and not inside one (the list of a popup button in a popover is left to the popover's own focus handling) */
static BOOL _cr_popover_is_window_menu(GtkWidget *popover) {
    if (!GTK_IS_POPOVER(popover) || g_object_get_data(G_OBJECT(popover), "cr-nspopover")) return NO;
    for (GtkWidget *w = gtk_widget_get_parent(popover); w; w = gtk_widget_get_parent(w)) {
        if (g_object_get_data(G_OBJECT(w), "cr-nspopover")) return NO;
    }
    return YES;
}

static BOOL _cr_focus_is_in_menu_popover(GtkWidget *focus) {
    for (GtkWidget *w = focus; w; w = gtk_widget_get_parent(w)) {
        if (GTK_IS_POPOVER(w)) return _cr_popover_is_window_menu(w);
    }
    return NO;
}

static void _cr_release_cb(gpointer data) {
    if (data) (void)(__bridge_transfer id)data;
}

static gboolean _cr_menu_focus_restore_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    _CRGtkWindow *s = _cr_state(win);
    if (!s || !s->menuFocusActive) return G_SOURCE_REMOVE;
    s->menuFocusActive = NO;
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(s->window));
    if (_cr_focus_is_in_menu_popover(focus)) {
        /* another menu is open: wait for it */
        s->menuFocusActive = YES;
        return G_SOURCE_REMOVE;
    }
    NSResponder *responder = win.firstResponder;
    GtkWidget *w = [responder isKindOfClass:[NSView class]] ? [(NSView *)responder _peer] : NULL;
    if (w && w != focus && gtk_widget_get_mapped(w)) {
        _CRWindowGrabFocus(win, w);
    } else if (!w && focus) {
        /* no responder: nothing to give the focus back to, follow GTK (but not to the button whose list was open) */
        if (_cr_focus_is_on_push_control(focus)) gtk_window_set_focus(GTK_WINDOW(s->window), NULL);
        else _CRWindowFocusChanged(win, focus);
    }
    return G_SOURCE_REMOVE;
}

static gboolean _cr_menu_popover_unmap_hook(GSignalInvocationHint *hint, guint n_values, const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!GTK_IS_WIDGET(object) || !_cr_popover_is_window_menu(GTK_WIDGET(object))) return TRUE;
    NSWindow *win = _cr_window_for_widget(GTK_WIDGET(object));
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (s && s->menuFocusActive) {
        /* after GTK has moved the focus out of the closing menu */
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_menu_focus_restore_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
    return TRUE; /* keep the hook */
}

/* GTK 4 clears the focus while it maps a window for the first time and then picks a widget of its own, which would
   replace the first responder chosen before the window was shown. After the mapping has settled the GTK focus is put
   back on the first responder's widget; until then GTK's focus changes are not passed on to the first responder. */
static gboolean _cr_window_focus_settled_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    _CRGtkWindow *s = _cr_state(win);
    if (!s) return G_SOURCE_REMOVE;
    s->focusSettling = NO;
    NSResponder *responder = win.firstResponder; /* the window itself when no responder is chosen */
    NSView *view = [responder isKindOfClass:[NSView class]] ? (NSView *)responder : nil;
    GtkWidget *w = (view && view.window == win) ? [view _peer] : NULL;
    if (w && !_cr_gtk_focus_within(w)) {
        _CRWindowGrabFocus(win, w);
    } else if (responder == win) {
        GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(s->window));
        if (_cr_focus_is_on_push_control(focus)) gtk_window_set_focus(GTK_WINDOW(s->window), NULL);
        else _CRWindowFocusChanged(win, focus); /* none chosen: follow GTK */
    }
    return G_SOURCE_REMOVE;
}
#endif

#if CR_GTK == 4
static void _cr_window_x11_poll_start(GtkWidget *w);
#endif

static void _cr_window_map_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
#if CR_GTK == 4
    _CRWindowOnScreenChanged(win, YES);
    _cr_window_x11_poll_start(widget);
    _CRGtkWindow *s = _cr_state(win);
    if (s && !s->focusSettling) {
        s->focusSettling = YES;
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_window_focus_settled_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
#endif
    _CRGtkWindow *placed = _cr_state(win);
    if (placed && placed->placed) {
        placed->placed = NO;
#if CR_GTK == 4
        _cr_x11_move(placed->window, placed->placedX, placed->placedY);
#endif
        if (placed->centreMode) {
            g_idle_add_full(G_PRIORITY_LOW, _cr_window_recentre_idle, (__bridge_retained void *)win,
                            _cr_window_release_cb);
        }
    }
    _CRWindowDidShow(win);
}

/* --- The size the window has ---
   Told to the shared code, which would give the window its earlier size back when it is shown again. GTK 4 keeps the
   default size of a shown window at its real one (not that of a maximized or full screen window); on GTK 3 it is the
   allocation.
   Where nobody else does it (most Wayland compositors), GTK draws the title bar and the shadow itself, inside its
   window. The size of a window is always the one without them, that of the root box, as when the window manager draws
   them. GTK 3 adds them to the default size by itself, GTK 4 leaves only the shadow out of it. */

/* After the layout, not from inside of it: the delegate may change views or the window */
static void _cr_window_tell_size_later(NSWindow *win) {
    __weak NSWindow *weak = win;
    _crb_app_perform_when_idle(^{
        NSWindow *strong = weak;
        if (strong) _CRWindowFrameSizeChanged(strong);
    });
}

#if CR_GTK == 3
static void _cr_window_allocate_cb(GtkWidget *widget, GtkAllocation *windowAllocation, gpointer user_data) {
    (void)windowAllocation;
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (!s || !s->rootBox) return;
    int width = _cr_gtk_width(s->rootBox), height = _cr_gtk_height(s->rootBox); /* allocated before this runs */
    if (width == s->allocatedWidth && height == s->allocatedHeight) return;
    s->allocatedWidth = width;
    s->allocatedHeight = height;
    _cr_window_tell_size_later(win);
    if (!gtk_widget_get_mapped(widget) || gtk_window_is_maximized(GTK_WINDOW(widget)) ||
        _cr_gtk_window_is_fullscreen(widget)) {
        return;
    }
    _CRWindowResizedBySystem(win, width, height);
}
#else
/* The room of what GTK draws around the content inside the default size: its title bar, and the border it draws instead
   of a shadow without a compositor. 0 without them, and before the window is realized, when GTK decides about them. */
static void _cr_window_decoration(_CRGtkWindow *s, int *width, int *height) {
    *width = *height = 0;
    if (!gtk_widget_get_realized(s->window)) return;
    int whole = 0, content = 0;
    _cr_gtk_measure(s->window, GTK_ORIENTATION_VERTICAL, -1, &whole, NULL);
    _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_VERTICAL, -1, &content, NULL);
    if (whole > content) *height = whole - content;
    /* not measured: a title bar can need more width than the content */
    GtkBorder border, padding;
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    GtkStyleContext *style = gtk_widget_get_style_context(s->window);
    gtk_style_context_get_border(style, &border);
    gtk_style_context_get_padding(style, &padding);
    G_GNUC_END_IGNORE_DEPRECATIONS
    *width = border.left + border.right + padding.left + padding.right;
}

static void _cr_window_apply_wanted_size(_CRGtkWindow *s) {
    int width, height;
    _cr_window_decoration(s, &width, &height);
    _cr_gtk_window_set_size(s->window, s->wantedWidth + width, s->wantedHeight + height);
}

static void _cr_window_default_size_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (!s || !s->rootBox || !gtk_widget_get_mapped(GTK_WIDGET(object))) return;
    int width = 0, height = 0;
    gtk_window_get_default_size(GTK_WINDOW(object), &width, &height);
    int aroundWidth, aroundHeight;
    _cr_window_decoration(s, &aroundWidth, &aroundHeight);
    s->wantedWidth = width - aroundWidth;
    s->wantedHeight = height - aroundHeight;
    _CRWindowResizedBySystem(win, s->wantedWidth, s->wantedHeight);
}
#endif

/* --- Minimized, and kept off the screen by the window manager ---
   The window manager iconifies a window (the title bar button, a taskbar click), or unmaps it when its workspace goes
   out of view. The toolkit's own "visible" stays on for both: they are told from here. A window which is covered by
   others cannot be told on X11 (there is no occlusion state of a toplevel there). */

#if CR_GTK == 3
/* The focus event which GDK did not send, so that the window is not the key one any more. Not while a menu is open: the
   focus comes back from it. */
static gboolean _cr_window_focus_out_cb(gpointer data) {
    GtkWidget *w = GTK_WIDGET(data);
    if (gtk_widget_get_mapped(w) && _cr_gtk_window_missed_focus_out(w)) {
        if (_cr_menu_has_focus()) return G_SOURCE_CONTINUE;
        GdkEvent *event = gdk_event_new(GDK_FOCUS_CHANGE);
        event->focus_change.window = g_object_ref(gtk_widget_get_window(w));
        event->focus_change.send_event = TRUE;
        event->focus_change.in = FALSE;
        gdk_event_set_device(event, gdk_seat_get_keyboard(gdk_display_get_default_seat(gtk_widget_get_display(w))));
        gtk_main_do_event(event);
        gdk_event_free(event);
    }
    g_object_set_data(G_OBJECT(w), "cr-focus-out", NULL);
    return G_SOURCE_REMOVE;
}

static gboolean _cr_window_state_event_cb(GtkWidget *widget, GdkEventWindowState *event, gpointer user_data) {
    if ((event->changed_mask & GDK_WINDOW_STATE_FOCUSED) && _cr_gtk_window_missed_focus_out(widget)
        && !g_object_get_data(G_OBJECT(widget), "cr-focus-out")) {
        /* (the event may still come) */
        g_object_set_data(G_OBJECT(widget), "cr-focus-out", GINT_TO_POINTER(1));
        g_timeout_add_full(G_PRIORITY_DEFAULT, 50, _cr_window_focus_out_cb, g_object_ref(widget), g_object_unref);
    }
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && _cr_state(win) && (event->changed_mask & GDK_WINDOW_STATE_ICONIFIED)) {
        _CRWindowShowStateChanged(win, (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0);
    }
    return FALSE;
}

static gboolean _cr_window_map_event_cb(GtkWidget *widget, GdkEvent *event, gpointer user_data) {
    (void)widget;
    (void)event;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && _cr_state(win)) _CRWindowOnScreenChanged(win, YES);
    return FALSE;
}

static gboolean _cr_window_unmap_event_cb(GtkWidget *widget, GdkEvent *event, gpointer user_data) {
    (void)widget;
    (void)event;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && _cr_state(win)) _CRWindowOnScreenChanged(win, NO);
    return FALSE;
}
#else
/* The state of the toplevel surface: minimized, and (where the system tells it) not to be seen: suspended */
static void _cr_window_surface_state_cb(GObject *surface, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !_cr_state(win)) return;
    GdkToplevelState state = gdk_toplevel_get_state(GDK_TOPLEVEL(surface));
    _CRWindowShowStateChanged(win, (state & GDK_TOPLEVEL_STATE_MINIMIZED) != 0);
#if GTK_CHECK_VERSION(4, 12, 0)
    /* (the system which tells it, Wayland: the surface is not drawn for being hidden or on another workspace) */
    BOOL suspended = (state & GDK_TOPLEVEL_STATE_SUSPENDED) != 0;
    if (suspended != (g_object_get_data(surface, "cr-suspended") != NULL)) {
        g_object_set_data(surface, "cr-suspended", suspended ? GINT_TO_POINTER(1) : NULL);
        _CRWindowOnScreenChanged(win, !suspended);
    }
#endif
}

/* XWindowAttributes of Xlib (a stable ABI), without its header, whose macros (Bool, None, Status...) collide with ours */
typedef struct {
    int x, y, width, height, border_width, depth;
    void *visual;
    unsigned long root;
    int windowClass, bit_gravity, win_gravity, backing_store;
    unsigned long backing_planes, backing_pixel;
    int save_under;
    unsigned long colormap;
    int map_installed, map_state;
    long all_event_masks, your_event_masks, do_not_propagate_mask;
    int override_redirect;
    void *screen;
    char reserved[64];
} _CRXWindowAttributes;
enum { _CRXIsViewable = 2 };

/* GTK 4 on X11 hears of the window manager unmapping a window (another workspace) and does not tell: it is asked
   of the X server while the window is shown */
static gboolean _cr_window_x11_poll_cb(gpointer data) {
    GtkWidget *w = GTK_WIDGET(data);
    NSWindow *win = (__bridge NSWindow *)g_object_get_data(G_OBJECT(w), "cr-nswindow");
    if (!win || !gtk_widget_get_mapped(w)) {
        g_object_set_data(G_OBJECT(w), "cr-x11-poll", NULL);
        return G_SOURCE_REMOVE;
    }
    _CRX11Window x;
    int (*attributes)(void *, unsigned long, _CRXWindowAttributes *) = NULL;
    *(void **)&attributes = dlsym(RTLD_DEFAULT, "XGetWindowAttributes");
    _CRXWindowAttributes a;
    memset(&a, 0, sizeof(a));
    if (attributes && _cr_x11_window(w, &x) && x.xid && attributes(x.display, x.xid, &a)) {
        /* Only a change after the window was seen on the display (the display maps it a little after GTK does): the
           other sources, the surface, are not argued with */
        int now = a.map_state == _CRXIsViewable ? 1 : 2;
        int before = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-x11-viewable")); /* 0: not seen yet */
        if (before == 0) {
            int misses = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-x11-misses"));
            if (now == 1) {
                g_object_set_data(G_OBJECT(w), "cr-x11-viewable", GINT_TO_POINTER(1));
            } else if (++misses >= 3) { /* not on the display for long: kept off it */
                g_object_set_data(G_OBJECT(w), "cr-x11-viewable", GINT_TO_POINTER(2));
                _CRWindowOnScreenChanged(win, NO);
            }
            g_object_set_data(G_OBJECT(w), "cr-x11-misses", GINT_TO_POINTER(misses));
        } else if (before != now) {
            g_object_set_data(G_OBJECT(w), "cr-x11-viewable", GINT_TO_POINTER(now));
            _CRWindowOnScreenChanged(win, now == 1);
        }
    }
    return G_SOURCE_CONTINUE;
}

static void _cr_window_x11_poll_start(GtkWidget *w) {
    g_object_set_data(G_OBJECT(w), "cr-x11-viewable", NULL); /* shown again: not seen on the display yet */
    g_object_set_data(G_OBJECT(w), "cr-x11-misses", NULL);
    if (g_object_get_data(G_OBJECT(w), "cr-x11-poll")) return;
    if (strcmp(G_OBJECT_TYPE_NAME(gtk_widget_get_display(w)), "GdkX11Display") != 0) return;
    g_object_set_data(G_OBJECT(w), "cr-x11-poll", GINT_TO_POINTER(1));
    g_timeout_add_full(G_PRIORITY_DEFAULT, 250, _cr_window_x11_poll_cb, g_object_ref(w), g_object_unref);
}

/* The display unmaps (or maps) the surface of a window of another workspace, and the widget stays shown */
static void _cr_window_surface_mapped_cb(GObject *surface, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && _cr_state(win)) _CRWindowOnScreenChanged(win, gdk_surface_get_mapped(GDK_SURFACE(surface)));
}

/* GTK's own handler has given the widgets their sizes */
static void _cr_window_surface_layout_cb(GdkSurface *surface, int width, int height, gpointer user_data) {
    (void)surface; (void)width; (void)height;
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (!s || !s->rootBox) return;
    int w = _cr_gtk_width(s->rootBox), h = _cr_gtk_height(s->rootBox);
    if (w == s->allocatedWidth && h == s->allocatedHeight) return;
    s->allocatedWidth = w;
    s->allocatedHeight = h;
    if (!gtk_window_get_resizable(GTK_WINDOW(s->window)) && !gtk_window_is_fullscreen(GTK_WINDOW(s->window))) {
        /* a window which its content has made larger stays so when the content needs less again, as in AppKit; GTK would
           give one which cannot be resized its former size */
        int leastWidth = 0, leastHeight = 0;
        _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_HORIZONTAL, -1, &leastWidth, NULL);
        _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_VERTICAL, w, &leastHeight, NULL);
        if (s->wantedWidth > 0 && s->wantedHeight > 0 && (leastWidth > s->wantedWidth || leastHeight > s->wantedHeight)) {
            s->wantedWidth = MAX(s->wantedWidth, leastWidth);
            s->wantedHeight = MAX(s->wantedHeight, leastHeight);
            _cr_window_apply_wanted_size(s);
        }
    }
    _cr_window_tell_size_later(win);
}

/* "enter-monitor" and "leave-monitor": the window is on another monitor, or on one more or less */
static void _cr_window_surface_monitor_cb(GdkSurface *surface, GdkMonitor *monitor, gpointer user_data) {
    (void)surface; (void)monitor; (void)user_data;
    _CRScreensChanged();
}

static void _cr_window_realize_cb(GtkWidget *widget, gpointer user_data) {
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(widget));
    _CRScreensChanged(); /* (without a surface the window counted as one on the primary monitor) */
    if (surface) {
        g_signal_connect(surface, "enter-monitor", G_CALLBACK(_cr_window_surface_monitor_cb), user_data);
        g_signal_connect(surface, "leave-monitor", G_CALLBACK(_cr_window_surface_monitor_cb), user_data);
    }
    if (surface && GDK_IS_TOPLEVEL(surface)) {
        g_signal_connect_after(surface, "layout", G_CALLBACK(_cr_window_surface_layout_cb), user_data);
        g_signal_connect(surface, "notify::state", G_CALLBACK(_cr_window_surface_state_cb), user_data);
        g_signal_connect(surface, "notify::mapped", G_CALLBACK(_cr_window_surface_mapped_cb), user_data);
    }
    /* now there is a title bar of GTK's own or not: the window gets room for it before it is shown */
    _CRGtkWindow *s = _cr_state((__bridge NSWindow *)user_data);
    if (s && s->rootBox && s->wantedWidth > 0 && s->wantedHeight > 0) _cr_window_apply_wanted_size(s);
}

static void _cr_window_unrealize_cb(GtkWidget *widget, gpointer user_data) {
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(widget));
    if (surface) g_signal_handlers_disconnect_by_data(surface, user_data);
    _CRScreensChanged();
}

/* The toplevel is not shown any more (hidden, or unmapped by the window manager) or is again */
static void _cr_window_unmap_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && _cr_state(win)) _CRWindowOnScreenChanged(win, NO);
}
#endif

/* --- Life --- */

#if CR_GTK == 3
/* A popup is told about by gtk3/CRPopup.m: only what is the same for every window is connected here */
CRWindowPeer _cr_popup_window_peer_create(GtkWidget *w, void *window, NSSize size) {
    _CRApplyThemeClass(w);
    _CRGtkWindow *s = [[_CRGtkWindow alloc] init];
    s->window = w;
    gtk_window_set_default_size(GTK_WINDOW(w), (gint)size.width, (gint)size.height);
    gtk_window_set_resizable(GTK_WINDOW(w), FALSE); /* it is as large as it is asked to be: _crb_window_set_size */
    g_object_set_data(G_OBJECT(w), "cr-nswindow", window);
    g_signal_connect(w, "notify::scale-factor", G_CALLBACK(_cr_window_scale_factor_cb), window);
    g_signal_connect(w, "destroy", G_CALLBACK(_cr_window_destroy_cb), window);
    _cr_input_install_window(w, window);
    s->rootBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    _cr_gtk_set_child(w, s->rootBox);
    return (CRWindowPeer)CFBridgingRetain(s);
}
#endif

CRWindowPeer _crb_window_create(void *window, NSSize contentSize, BOOL resizable) {
#if CR_GTK == 4
    static gulong menuUnmapHook = 0;
    if (!menuUnmapHook) {
        /* the signals of GtkWidget exist only once its class is initialised, which happens with the first widget
           (the lookup found nothing before the first window and GLib logged a CRITICAL) */
        g_type_class_ref(GTK_TYPE_WIDGET);
        menuUnmapHook = g_signal_add_emission_hook(g_signal_lookup("unmap", GTK_TYPE_WIDGET), 0,
                                                   _cr_menu_popover_unmap_hook, NULL, NULL);
    }
#endif
    GtkWidget *w = _cr_gtk_window_new();
    if (!w) return NULL;
    _CRApplyThemeClass(w);
    _CRGtkWindow *s = [[_CRGtkWindow alloc] init];
    s->window = w;
    gtk_window_set_default_size(GTK_WINDOW(w), (gint)contentSize.width, (gint)contentSize.height);
#if CR_GTK == 4
    s->wantedWidth = (int)contentSize.width;
    s->wantedHeight = (int)contentSize.height;
#endif
    gtk_window_set_resizable(GTK_WINDOW(w), resizable ? TRUE : FALSE);
    g_object_set_data(G_OBJECT(w), "cr-nswindow", window);
    g_signal_connect(w, "notify::is-active", G_CALLBACK(_cr_window_active_cb), window);
    g_signal_connect(w, "notify::scale-factor", G_CALLBACK(_cr_window_scale_factor_cb), window);
#if CR_GTK == 4
    g_signal_connect(w, "notify::focus-widget", G_CALLBACK(_cr_window_focus_widget_cb), window);
    GtkEventController *keyEquivalents = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keyEquivalents, GTK_PHASE_CAPTURE);
    g_signal_connect(keyEquivalents, "key-pressed", G_CALLBACK(_cr_window_key_cb), window);
    g_signal_connect(keyEquivalents, "key-released", G_CALLBACK(_cr_window_key_released_cb), window);
    gtk_widget_add_controller(w, keyEquivalents);

    GtkEventController *modal = gtk_event_controller_legacy_new();
    gtk_event_controller_set_propagation_phase(modal, GTK_PHASE_CAPTURE);
    g_signal_connect(modal, "event", G_CALLBACK(_cr_window_modal_cb), NULL);
    gtk_widget_add_controller(w, modal);

    GtkGesture *winClick = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(winClick), 0);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(winClick), GTK_PHASE_CAPTURE);
    g_signal_connect(winClick, "pressed", G_CALLBACK(_cr_window_pressed_cb), window);
    gtk_widget_add_controller(w, GTK_EVENT_CONTROLLER(winClick));
#else
    /* One input router on the toplevel: mouse, scroll and keys for the views, the key equivalents, the Escape
       and Return buttons and -sendEvent: for presses (gtk3/CRInput.m). The first responder follows the GTK
       focus through "set-focus" (after GTK has moved it). */
    _cr_input_install_window(w, window);
    g_signal_connect(w, "set-focus", G_CALLBACK(_cr_window_will_set_focus_cb), NULL);
    g_signal_connect_after(w, "set-focus", G_CALLBACK(_cr_window_set_focus_cb), window);
#endif

    g_signal_connect(w, "destroy", G_CALLBACK(_cr_window_destroy_cb), window);
    _cr_gtk_window_connect_close(w, _cr_window_close_request_cb, window);
    g_signal_connect(w, "map", G_CALLBACK(_cr_window_map_cb), window);
#if CR_GTK == 3
    g_signal_connect(w, "window-state-event", G_CALLBACK(_cr_window_state_event_cb), window);
    g_signal_connect(w, "map-event", G_CALLBACK(_cr_window_map_event_cb), window);
    g_signal_connect(w, "unmap-event", G_CALLBACK(_cr_window_unmap_event_cb), window);
    g_signal_connect(w, "size-allocate", G_CALLBACK(_cr_window_allocate_cb), window);
#else
    g_signal_connect(w, "notify::default-width", G_CALLBACK(_cr_window_default_size_cb), window);
    g_signal_connect(w, "notify::default-height", G_CALLBACK(_cr_window_default_size_cb), window);
    g_signal_connect(w, "unmap", G_CALLBACK(_cr_window_unmap_cb), window);
    g_signal_connect(w, "realize", G_CALLBACK(_cr_window_realize_cb), window);
    g_signal_connect(w, "unrealize", G_CALLBACK(_cr_window_unrealize_cb), window);
#endif

    s->rootBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    _cr_gtk_set_child(w, s->rootBox);
    return (CRWindowPeer)CFBridgingRetain(s);
}

void _crb_window_destroy(CRWindowPeer peer, void *window) {
    _CRGtkWindow *s = CFBridgingRelease(peer);
    GtkWidget *w = s->window;
    s->window = NULL;
    if (!w) return;
    g_object_set_data(G_OBJECT(w), "cr-nswindow", NULL);
    _CRDisconnectWidgetSignals(w, window);
#if CR_GTK == 3
    /* a menu of the bar that is still open when the window goes (SIGTERM, the program quits) must be closed
       first, else GTK 3 reaches for the window of a menu that is already gone: "GTK_IS_WINDOW (window)" CRITICAL */
    if (GTK_IS_MENU_SHELL(s->menuBarWidget)) gtk_menu_shell_cancel(GTK_MENU_SHELL(s->menuBarWidget));
    _cr_popups_make_way(w);
#endif
    _cr_gtk_window_destroy(w);
}

CRViewPeer _crb_window_retain_root_peer(CRWindowPeer peer) {
    GtkWidget *rootBox = _cr_peer(peer)->rootBox;
    return rootBox ? g_object_ref(rootBox) : NULL;
}

/* --- Title and size --- */

void _crb_window_set_title(CRWindowPeer peer, NSString *title) {
    gtk_window_set_title(GTK_WINDOW(_cr_peer(peer)->window), title ? [title UTF8String] : NULL);
}

/* The windows have the icon of the theme with the program's name (CRApp.m) */
void _crb_window_set_icon(CRWindowPeer peer, CGImageRef image) {
    (void)peer;
    (void)image;
}

#if CR_GTK == 3
/* A window which cannot be resized and has a new size, with a window manager: when an answer to an earlier change (the
   move which comes with the size) arrives first, GTK 3 may keep the old size, also as the least and the largest one,
   and not ask for the new one any more. So the size is looked at a few times, and asked for again if the window has
   another one. */
typedef struct {
    GtkWidget *window, *box;
    int checks;
} _CRSizeCheck;

static void _cr_size_check_free(gpointer data) {
    _CRSizeCheck *check = data;
    g_object_unref(check->window);
    g_object_unref(check->box);
    g_free(check);
}

static int _cr_length_missing(int length, int least, int natural) {
    return length < least ? least - length : length > natural ? natural - length : 0;
}

static gboolean _cr_size_check_cb(gpointer data) {
    _CRSizeCheck *check = data;
    GdkWindow *gdk = gtk_widget_get_window(check->window);
    if (!gdk || !gtk_widget_get_mapped(check->window) || gtk_window_get_resizable(GTK_WINDOW(check->window)) ||
        (gdk_window_get_state(gdk) & (GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_MAXIMIZED))) {
        return G_SOURCE_REMOVE;
    }
    GtkRequisition least, natural;
    gtk_widget_get_preferred_size(check->box, &least, &natural);
    int dw = _cr_length_missing(_cr_gtk_width(check->box), least.width, natural.width);
    int dh = _cr_length_missing(_cr_gtk_height(check->box), least.height, natural.height);
    if (dw || dh) {
        /* (through GTK, not to the window manager directly: that has the old size as the least and the largest one) */
        _cr_gtk_window_set_size(check->window, _cr_gtk_width(check->box) + dw, _cr_gtk_height(check->box) + dh);
        gtk_widget_queue_resize(check->window);
    }
    return --check->checks > 0 ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
}

static void _cr_window_check_size_later(_CRGtkWindow *s) {
    if (!gtk_widget_get_mapped(s->window)) return;
    _CRSizeCheck *check = g_new0(_CRSizeCheck, 1);
    check->window = g_object_ref(s->window);
    check->box = g_object_ref(s->rootBox);
    check->checks = 5;
    g_timeout_add_full(G_PRIORITY_DEFAULT, 50, _cr_size_check_cb, check, _cr_size_check_free);
}
#endif

void _crb_window_set_size(CRWindowPeer peer, int width, int height) {
    _CRGtkWindow *s = _cr_peer(peer);
#if CR_GTK == 3
    GtkWidget *window = s->window;
    _cr_gtk_window_set_size(window, width, height);
    /* GTK 3 gives a window which cannot be resized the size its content asks for, not its default size, and a content
       which asks for nothing (the views place themselves) makes that 200 x 200: the root box asks for the size (the
       size request of the window itself would count GTK's own title bar and shadow) */
    if (!gtk_window_get_resizable(GTK_WINDOW(window))) {
        gtk_widget_set_size_request(s->rootBox, width, height);
        _cr_window_check_size_later(s);
    }
#else
    s->wantedWidth = width;
    s->wantedHeight = height;
    _cr_window_apply_wanted_size(s);
#endif
}

/* (GTK gives a window its size later as it is) */
void _crb_window_fit(CRWindowPeer peer, int width, int height) {
    _crb_window_set_size(peer, width, height);
}

/* (a change of the size is drawn with the next picture as it is) */
void _crb_window_set_animated(CRWindowPeer peer, BOOL animated) {
    (void)peer;
    (void)animated;
}

void _crb_window_set_opacity(CRWindowPeer peer, CGFloat opacity) {
    GtkWidget *window = _cr_window_peer_widget(peer);
    if (window) gtk_widget_set_opacity(window, opacity);
}

void _crb_window_set_min_size(CRWindowPeer peer, int width, int height) {
    _CRGtkWindow *s = _cr_peer(peer);
#if CR_GTK == 3
    if (!gtk_window_get_resizable(GTK_WINDOW(s->window))) return; /* (it asks for its size: see above) */
#endif
    gtk_widget_set_size_request(s->rootBox, width, height);
}

#if CR_GTK == 3
/* GTK 3 takes the largest size from the program, for the user and for itself, and would cut off a content which needs
   more: so it gets what the content needs now, if that is more */
static void _cr_window_apply_max_size(_CRGtkWindow *s) {
    if (!s->window || !s->rootBox || !gtk_window_get_resizable(GTK_WINDOW(s->window))) return;
    int width = G_MAXSHORT, height = G_MAXSHORT;
    if (s->maxWidth > 0) {
        int least = 0;
        _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_HORIZONTAL, -1, &least, NULL);
        width = MAX(s->maxWidth, least);
    }
    if (s->maxHeight > 0) {
        int least = 0;
        _cr_gtk_measure(s->rootBox, GTK_ORIENTATION_VERTICAL, -1, &least, NULL);
        height = MAX(s->maxHeight, least);
    }
    if (width == s->givenMaxWidth && height == s->givenMaxHeight) return;
    s->givenMaxWidth = width;
    s->givenMaxHeight = height;
    GdkGeometry geometry;
    memset(&geometry, 0, sizeof(geometry));
    geometry.max_width = width;
    geometry.max_height = height;
    gtk_window_set_geometry_hints(GTK_WINDOW(s->window), NULL, &geometry, GDK_HINT_MAX_SIZE);
}

/* The content may need another size: before GTK works out the size of the window */
static void _cr_window_check_resize_cb(GtkContainer *container, gpointer user_data) {
    (void)container;
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = win ? _cr_state(win) : nil;
    if (s) _cr_window_apply_max_size(s);
}
#endif

/* APEKITTEN STUB: GTK 4 has no largest size (docs/STUBS.md) */
void _crb_window_set_max_size(CRWindowPeer peer, int width, int height) {
#if CR_GTK == 3
    _CRGtkWindow *s = _cr_peer(peer);
    if (!s->window) return;
    if (!s->givenMaxWidth && (width || height)) {
        g_signal_connect(s->window, "check-resize", G_CALLBACK(_cr_window_check_resize_cb),
                         g_object_get_data(G_OBJECT(s->window), "cr-nswindow"));
    }
    s->maxWidth = width;
    s->maxHeight = height;
    if (s->givenMaxWidth || width || height) _cr_window_apply_max_size(s);
#else
    (void)peer;
    (void)width;
    (void)height;
#endif
}

void _crb_window_size(CRWindowPeer peer, int *width, int *height) {
    *width = _cr_gtk_width(_cr_peer(peer)->rootBox);
    *height = _cr_gtk_height(_cr_peer(peer)->rootBox);
}

/* --- Show, hide, state --- */

void _crb_window_present(CRWindowPeer peer) {
    _CRGtkWindow *s = _cr_peer(peer);
    GtkWidget *window = s->window;
#if CR_GTK == 3
    _cr_popups_make_way(NULL);
    gtk_window_set_focus_on_map(GTK_WINDOW(window), TRUE); /* it may have been shown without the focus before */
#endif
    s->focusShowing = !gtk_widget_get_visible(window);
    gtk_window_present(GTK_WINDOW(window));
    s->focusShowing = NO;
}

/* (a window manager may ignore it: -performClose: then does nothing) */
void _crb_window_set_closable(CRWindowPeer peer, BOOL closable, BOOL otherButtons) {
    (void)otherButtons;
    gtk_window_set_deletable(GTK_WINDOW(_cr_peer(peer)->window), closable ? TRUE : FALSE);
}

/* (GTK lets go of the owner by itself when that one is destroyed) */
void _crb_window_set_owner(CRWindowPeer peer, CRWindowPeer owner) {
    gtk_window_set_transient_for(GTK_WINDOW(_cr_peer(peer)->window), owner ? GTK_WINDOW(_cr_peer(owner)->window) : NULL);
}

/* A window shown without taking the keys (a non-activating panel, a window which cannot be the key one): the window
   manager is told not to focus it when it maps. GTK 3 has the hint ("focus on map": a user time of 0); GTK 4 dropped it
   from the API but the X11 backend still has the user time, which is looked up in the library GTK has loaded. No
   focus hint exists on Wayland: there a new window gets focus as the compositor decides. A floating panel stays over
   the window which has the keys now (transient for it; "keep above" where GTK has it). */
void _crb_window_present_inactive(CRWindowPeer peer, BOOL floating) {
    GtkWidget *window = _cr_peer(peer)->window;
    if (floating && !gtk_widget_get_visible(window)) {
        GtkWindow *owner = NULL;
        GList *all = gtk_window_list_toplevels();
        for (GList *l = all; l; l = l->next) {
            GtkWindow *candidate = GTK_WINDOW(l->data);
            if (GTK_WIDGET(candidate) == window || !gtk_widget_get_visible(GTK_WIDGET(candidate))) continue;
            if (gtk_window_is_active(candidate)) owner = candidate;
        }
        g_list_free(all);
        gtk_window_set_transient_for(GTK_WINDOW(window), owner); /* NULL: none has the keys, no stale owner */
    }
#if CR_GTK == 3
    GtkWindow *w = GTK_WINDOW(window);
    gtk_window_set_focus_on_map(w, FALSE);
    gtk_window_set_keep_above(w, floating ? TRUE : FALSE);
    if (gtk_widget_get_visible(window)) {
        GdkWindow *gdkWindow = gtk_widget_get_window(window);
        if (gdkWindow) gdk_window_raise(gdkWindow);
    } else {
        _cr_peer(peer)->focusShowing = YES;
        gtk_widget_show(window);
        _cr_peer(peer)->focusShowing = NO;
    }
#else
    if (!gtk_widget_get_visible(window)) {
        gtk_widget_realize(window);
        GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
        void (*setUserTime)(GdkSurface *, guint32) =
            (void (*)(GdkSurface *, guint32))dlsym(RTLD_DEFAULT, "gdk_x11_surface_set_user_time");
        if (surface && setUserTime && strcmp(G_OBJECT_TYPE_NAME(gtk_widget_get_display(window)), "GdkX11Display") == 0) {
            setUserTime(surface, 0);
        }
        gtk_widget_set_visible(window, TRUE);
    }
#endif
}

/* GTK 3 can refuse the focus for good. GTK 4 has no such call: a window which cannot be the key one is only kept
   from the focus when it is shown (_crb_window_present_inactive). */
void _crb_window_set_accepts_key(CRWindowPeer peer, BOOL accepts) {
#if CR_GTK == 3
    gtk_window_set_accept_focus(GTK_WINDOW(_cr_peer(peer)->window), accepts ? TRUE : FALSE);
#else
    (void)peer;
    (void)accepts;
#endif
}

void _crb_window_hide(CRWindowPeer peer) {
#if CR_GTK == 3
    _cr_popups_make_way(_cr_peer(peer)->window);
#endif
    gtk_widget_set_visible(_cr_peer(peer)->window, FALSE);
}

BOOL _crb_window_is_visible(CRWindowPeer peer) {
    return gtk_widget_get_visible(_cr_peer(peer)->window) ? YES : NO;
}

BOOL _crb_window_is_active(CRWindowPeer peer) {
    return gtk_window_is_active(GTK_WINDOW(_cr_peer(peer)->window)) ? YES : NO;
}

void _crb_window_minimize(CRWindowPeer peer) {
    _cr_gtk_window_minimize(_cr_peer(peer)->window);
}

void _crb_window_toggle_zoom(CRWindowPeer peer) {
    GtkWindow *w = GTK_WINDOW(_cr_peer(peer)->window);
    if (gtk_window_is_maximized(w)) gtk_window_unmaximize(w);
    else gtk_window_maximize(w);
}

BOOL _crb_window_is_zoomed(CRWindowPeer peer) {
    return gtk_window_is_maximized(GTK_WINDOW(_cr_peer(peer)->window)) ? YES : NO;
}

void _crb_window_toggle_fullscreen(CRWindowPeer peer) {
    GtkWidget *w = _cr_peer(peer)->window;
    if (_cr_gtk_window_is_fullscreen(w)) gtk_window_unfullscreen(GTK_WINDOW(w));
    else gtk_window_fullscreen(GTK_WINDOW(w));
}

BOOL _crb_window_is_fullscreen(CRWindowPeer peer) {
    return _cr_gtk_window_is_fullscreen(_cr_peer(peer)->window) ? YES : NO;
}

/* --- Chrome --- */

static void _cr_remove_menu(_CRGtkWindow *s) {
    if (s->menuBarWidget) {
        _cr_gtk_box_remove(s->rootBox, s->menuBarWidget);
        s->menuBarWidget = NULL;
    }
}

/* The content is taken out of the window only where it still is: a program can have moved the content view into
   another view before it sets the new one (as the Windows backend, which checks the same) */
static void _cr_remove_content(_CRGtkWindow *s) {
    if (s->contentWidget) {
        if (gtk_widget_get_parent(s->contentWidget) == s->rootBox) _cr_gtk_box_remove(s->rootBox, s->contentWidget);
        s->contentWidget = NULL;
    }
}

void _crb_window_set_menu(CRWindowPeer peer, NSMenu *menu) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (!s->rootBox) return;
    _cr_remove_menu(s);
    if (menu) {
        s->menuBarWidget = _CRMenuCreateMenuBarWidget(menu, s->window);
        if (s->menuBarWidget) {
            _cr_gtk_set_visible(s->menuBarWidget, !s->menuHidden);
            _cr_gtk_box_prepend(s->rootBox, s->menuBarWidget);
        }
    }
}

void _crb_window_set_menu_view(CRWindowPeer peer, CRViewPeer view) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (!s->rootBox || s->menuBarWidget == (GtkWidget *)view) return;
    _cr_remove_menu(s);
    s->menuBarWidget = (GtkWidget *)view;
    if (!view) return;
    gtk_widget_set_hexpand(s->menuBarWidget, TRUE);
    gtk_widget_set_vexpand(s->menuBarWidget, FALSE);
    _cr_gtk_set_visible(s->menuBarWidget, !s->menuHidden);
    _cr_gtk_box_prepend(s->rootBox, s->menuBarWidget);
}

void _crb_window_set_chrome(CRWindowPeer peer, NSMenu *menu, NSToolbar *toolbar, NSMutableArray *toolbarItems,
                            CRViewPeer content) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (!s->rootBox) return;
    _cr_remove_menu(s);
    if (s->toolbarWidget) {
        _cr_gtk_box_remove(s->rootBox, s->toolbarWidget);
        s->toolbarWidget = NULL;
    }
    _cr_remove_content(s);

    if (menu) {
        s->menuBarWidget = _CRMenuCreateMenuBarWidget(menu, s->window);
        if (s->menuBarWidget) {
            _cr_gtk_set_visible(s->menuBarWidget, !s->menuHidden);
            _cr_gtk_box_append(s->rootBox, s->menuBarWidget);
        }
    }

    [toolbarItems removeAllObjects];
    if (toolbar) {
        NSView *bar = _CRToolbarCreateView(toolbar, toolbarItems);
        s->toolbarWidget = bar ? (GtkWidget *)[bar _peer] : NULL;
        if (s->toolbarWidget) {
            _cr_gtk_set_visible(s->toolbarWidget, toolbar.visible ? TRUE : FALSE);
            _cr_gtk_box_append(s->rootBox, s->toolbarWidget);
        }
    }

    s->contentWidget = (GtkWidget *)content;
    if (s->contentWidget) {
        gtk_widget_set_hexpand(s->contentWidget, TRUE);
        gtk_widget_set_vexpand(s->contentWidget, TRUE);
        _cr_gtk_box_append(s->rootBox, s->contentWidget);
    }
}

/* Replaces only the content: the menu bar and the toolbar stay as they are (not made again) */
void _crb_window_set_content(CRWindowPeer peer, CRViewPeer content) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (!s->rootBox) return;
    if (s->contentWidget == (GtkWidget *)content) return;
    _cr_remove_content(s);
    s->contentWidget = (GtkWidget *)content;
    if (s->contentWidget) {
        gtk_widget_set_hexpand(s->contentWidget, TRUE);
        gtk_widget_set_vexpand(s->contentWidget, TRUE);
        _cr_gtk_box_append(s->rootBox, s->contentWidget);
    }
}

void _crb_window_set_menu_visible(CRWindowPeer peer, BOOL visible) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (s->menuHidden == !visible) return;
    s->menuHidden = !visible;
    if (!s->menuBarWidget) return;
    _cr_gtk_set_visible(s->menuBarWidget, visible);
#if CR_GTK == 3
    /* (a menu may be opened at the bar before the next picture) */
    if (visible && gtk_widget_get_mapped(s->window)) gtk_container_check_resize(GTK_CONTAINER(s->window));
#endif
}

#if CR_GTK == 3
static void _cr_menu_left_cb(GtkMenuShell *bar, gpointer user_data) {
    (void)bar;
    (void)user_data;
    _CRMenuBarWasLeft();
}
#else
/* APEKITTEN STUB: with GTK 4 the first menu of the bar opens at once, and the bar counts as left when that is closed
   (docs/STUBS.md) */
static GtkPopover *_cr_first_menu(GtkWidget *bar) {
    GtkWidget *item = bar ? gtk_widget_get_first_child(bar) : NULL;
    for (GtkWidget *w = item ? gtk_widget_get_first_child(item) : NULL; w; w = gtk_widget_get_next_sibling(w)) {
        if (GTK_IS_POPOVER(w)) return GTK_POPOVER(w);
    }
    return NULL;
}

static BOOL _cr_has_open_menu(GtkWidget *bar) {
    for (GtkWidget *item = bar ? gtk_widget_get_first_child(bar) : NULL; item; item = gtk_widget_get_next_sibling(item)) {
        for (GtkWidget *w = gtk_widget_get_first_child(item); w; w = gtk_widget_get_next_sibling(w)) {
            if (GTK_IS_POPOVER(w) && gtk_widget_get_visible(w)) return YES;
        }
    }
    return NO;
}

static void _cr_menu_left_cb(GtkPopover *menu, gpointer user_data) {
    (void)menu;
    (void)user_data;
    _CRMenuBarWasLeft();
}
#endif

/* As GTK's own F10 (which finds no bar while it is hidden) */
BOOL _crb_window_enter_menu(CRWindowPeer peer) {
    GtkWidget *bar = _cr_peer(peer)->menuBarWidget;
    if (!bar) return NO;
#if CR_GTK == 3
    if (!GTK_IS_MENU_SHELL(bar)) return NO;
    g_signal_handlers_disconnect_by_func(bar, G_CALLBACK(_cr_menu_left_cb), NULL);
    g_signal_connect(bar, "deactivate", G_CALLBACK(_cr_menu_left_cb), NULL);
    gtk_menu_shell_select_first(GTK_MENU_SHELL(bar), FALSE);
    return gtk_menu_shell_get_selected_item(GTK_MENU_SHELL(bar)) != NULL;
#else
    if (!_cr_first_menu(bar)) return NO;
    for (GtkWidget *item = gtk_widget_get_first_child(bar); item; item = gtk_widget_get_next_sibling(item)) {
        for (GtkWidget *w = gtk_widget_get_first_child(item); w; w = gtk_widget_get_next_sibling(w)) {
            if (!GTK_IS_POPOVER(w)) continue;
            g_signal_handlers_disconnect_by_func(w, G_CALLBACK(_cr_menu_left_cb), NULL);
            g_signal_connect(w, "closed", G_CALLBACK(_cr_menu_left_cb), NULL);
        }
    }
    gtk_popover_popup(_cr_first_menu(bar));
    return YES;
#endif
}

BOOL _crb_window_is_in_menu(CRWindowPeer peer) {
    GtkWidget *bar = _cr_peer(peer)->menuBarWidget;
#if CR_GTK == 3
    return bar && GTK_IS_MENU_SHELL(bar) && gtk_menu_shell_get_selected_item(GTK_MENU_SHELL(bar)) != NULL;
#else
    return _cr_has_open_menu(bar);
#endif
}

void _crb_window_set_toolbar_visible(CRWindowPeer peer, BOOL visible) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (s->toolbarWidget) _cr_gtk_set_visible(s->toolbarWidget, visible ? TRUE : FALSE);
}

/* The height of what ApeKitten puts above the content inside the GTK window: the menu bar and the toolbar */
CGFloat _crb_window_chrome_height(CRWindowPeer peer) {
    _CRGtkWindow *s = _cr_peer(peer);
    CGFloat total = 0.0;
    GtkWidget *parts[2] = { s->menuBarWidget, s->toolbarWidget };
    for (int i = 0; i < 2; i++) {
        if (!parts[i]) continue;
        int minimum = 0;
        _cr_gtk_measure(parts[i], GTK_ORIENTATION_VERTICAL, -1, &minimum, NULL);
        total += (CGFloat)minimum;
    }
    return total;
}

CGFloat _crb_window_chrome_width(CRWindowPeer peer) {
    _CRGtkWindow *s = _cr_peer(peer);
    GtkWidget *parts[2] = { s->menuBarWidget, s->toolbarWidget };
    int width = 0;
    for (int i = 0; i < 2; i++) {
        int minimum = 0;
        if (parts[i]) _cr_gtk_measure(parts[i], GTK_ORIENTATION_HORIZONTAL, -1, &minimum, NULL);
        if (minimum > width) width = minimum;
    }
    return (CGFloat)width;
}

/* --- Sheets ---
   A sheet is modal to its parent only: the two get a GTK window group of their own, so the program's other windows stay
   usable. The window manager is told that it is a modal dialog of its parent, to be put over it. Where it appears is the
   window manager's choice in the end (a tiling one may have its own idea): it is never moved afterwards. */

void _crb_window_attach_sheet(CRWindowPeer parent, CRWindowPeer sheetPeer) {
    _CRGtkWindow *s = _cr_peer(parent);
    GtkWidget *sheet = _cr_peer(sheetPeer)->window;
    if (!gtk_window_has_group(GTK_WINDOW(s->window))) {
        GtkWindowGroup *group = gtk_window_group_new();
        gtk_window_group_add_window(group, GTK_WINDOW(s->window));
        g_object_unref(group); /* its windows hold it */
        s->ownsSheetGroup = YES;
    }
    gtk_window_group_add_window(gtk_window_get_group(GTK_WINDOW(s->window)), GTK_WINDOW(sheet));
    gtk_window_set_transient_for(GTK_WINDOW(sheet), GTK_WINDOW(s->window));
    gtk_window_set_modal(GTK_WINDOW(sheet), TRUE);
    _cr_gtk_window_set_dialog(sheet, TRUE);
    gtk_window_set_title(GTK_WINDOW(sheet), ""); /* sheets show no title */
    if (_cr_peer(sheetPeer)->placed) {
        /* -center (or a frame) chose a place on the screen before the window became a sheet: over the parent instead */
        int width = 0, height = 0;
        gtk_window_get_default_size(GTK_WINDOW(sheet), &width, &height);
        _crb_window_center_over(sheetPeer, parent, width, height);
    }
}

void _crb_window_detach_sheet(CRWindowPeer sheetPeer) {
    GtkWidget *sheet = _cr_peer(sheetPeer)->window;
    gtk_window_set_modal(GTK_WINDOW(sheet), FALSE);
    gtk_widget_set_visible(sheet, FALSE);
    gtk_window_set_transient_for(GTK_WINDOW(sheet), NULL);
    _cr_gtk_window_set_dialog(sheet, FALSE);
    if (gtk_window_has_group(GTK_WINDOW(sheet))) {
        gtk_window_group_remove_window(gtk_window_get_group(GTK_WINDOW(sheet)), GTK_WINDOW(sheet));
    }
}

void _crb_window_sheets_ended(CRWindowPeer parent) {
    _CRGtkWindow *s = _cr_peer(parent);
    if (s->ownsSheetGroup && gtk_window_has_group(GTK_WINDOW(s->window))) {
        gtk_window_group_remove_window(gtk_window_get_group(GTK_WINDOW(s->window)), GTK_WINDOW(s->window));
    }
    s->ownsSheetGroup = NO;
}

/* --- Focus --- */

void _crb_window_clear_focus(CRWindowPeer peer) {
    gtk_window_set_focus(GTK_WINDOW(_cr_peer(peer)->window), NULL);
}

/* The key view loop is GTK's focus chain (what Tab walks) */
void _crb_window_move_focus(CRWindowPeer peer, BOOL forward) {
    gtk_widget_child_focus(_cr_peer(peer)->window, forward ? GTK_DIR_TAB_FORWARD : GTK_DIR_TAB_BACKWARD);
}

/* --- Pointer, scale, screens --- */

BOOL _crb_window_pointer_location(CRWindowPeer peer, CRViewPeer content, NSPoint *point) {
    double x = 0, y = 0;
    GtkWidget *top = _cr_peer(peer)->window;
    if (!top || !_cr_gtk_pointer_in_toplevel(top, &x, &y)) return NO;
    GtkWidget *root = (GtkWidget *)content;
    double ox, oy;
    if (root && _cr_gtk_translate_point(top, root, x, y, &ox, &oy)) {
        *point = NSMakePoint(ox, (CGFloat)_cr_gtk_height(root) - oy);
    } else {
        *point = NSMakePoint(x, (CGFloat)_cr_gtk_height(top) - y);
    }
    return x >= 0 && y >= 0 && x < _cr_gtk_width(top) && y < _cr_gtk_height(top);
}

CGFloat _crb_window_scale(CRWindowPeer peer) {
    return (CGFloat)_cr_gtk_widget_scale(_cr_peer(peer)->window);
}

BOOL _crb_screen_info(CRWindowPeer peer, NSRect *frame, CGFloat *outScale) {
    if (!gdk_display_get_default()) return NO;
    GtkWidget *widget = _cr_window_peer_widget(peer);
    GdkRectangle geo;
    int scale = 1;
    BOOL ok = widget ? _cr_gtk_widget_monitor(widget, &geo, &scale) : _cr_gtk_monitor_geometry(0, &geo, &scale);
    if (!ok) return NO;
    GdkRectangle primary = geo;
    _cr_gtk_monitor_geometry(0, &primary, NULL);
    *frame = NSMakeRect(geo.x, primary.y + primary.height - (geo.y + geo.height), geo.width, geo.height);
    *outScale = (CGFloat)scale;
    return YES;
}

/* The part of monitor i which windows may use, without the panels (logical coordinates of the display). GTK 3 asks the
   window manager; GTK 4 has the call on X11 only. Where nothing tells, it is the whole monitor. */
static void _cr_monitor_workarea(int i, GdkRectangle *rect) {
    GdkDisplay *display = gdk_display_get_default();
#if CR_GTK == 3
    GdkMonitor *monitor = gdk_display_get_monitor(display, i);
    if (monitor) gdk_monitor_get_workarea(monitor, rect);
#else
    static void (*workarea)(GdkMonitor *, GdkRectangle *);
    static BOOL looked;
    if (!looked) {
        looked = YES;
        *(void **)&workarea = dlsym(RTLD_DEFAULT, "gdk_x11_monitor_get_workarea");
    }
    if (!workarea || strcmp(G_OBJECT_TYPE_NAME(display), "GdkX11Display") != 0) return;
    GdkMonitor *monitor = GDK_MONITOR(g_list_model_get_item(gdk_display_get_monitors(display), (guint)i));
    if (!monitor) return;
    GdkRectangle area = *rect;
    workarea(monitor, &area);
    if (area.width > 0 && area.height > 0) *rect = area;
    g_object_unref(monitor);
#endif
}

int _crb_screens(NSRect *frames, NSRect *visibleFrames, CGFloat *scales, int max) {
    GdkRectangle primary;
    if (!gdk_display_get_default() || !_cr_gtk_monitor_geometry(0, &primary, NULL)) return 0;
    CGFloat top = primary.y + primary.height; /* Y up from the bottom of the primary monitor */
    int count = 0;
    for (int i = 0; i < _cr_gtk_monitor_count() && count < max; i++) {
        GdkRectangle geo;
        int scale = 1;
        if (!_cr_gtk_monitor_geometry(i, &geo, &scale)) continue;
        GdkRectangle area = geo;
        _cr_monitor_workarea(i, &area);
        frames[count] = NSMakeRect(geo.x, top - (geo.y + geo.height), geo.width, geo.height);
        visibleFrames[count] = NSMakeRect(area.x, top - (area.y + area.height), area.width, area.height);
        scales[count] = (CGFloat)scale;
        count++;
    }
    return count;
}

/* "notify::scale-factor" and "notify::geometry" of a monitor */
static void _cr_monitor_notify_cb(void) { _CRScreensChanged(); }

static void _cr_watch_monitor(GdkMonitor *monitor) {
    g_signal_handlers_disconnect_by_func(monitor, (gpointer)_cr_monitor_notify_cb, NULL); /* (never twice) */
    g_signal_connect(monitor, "notify::scale-factor", G_CALLBACK(_cr_monitor_notify_cb), NULL);
    g_signal_connect(monitor, "notify::geometry", G_CALLBACK(_cr_monitor_notify_cb), NULL);
}

#if CR_GTK == 3
static void _cr_monitor_added_cb(GdkDisplay *display, GdkMonitor *monitor) {
    (void)display;
    _cr_watch_monitor(monitor);
    _CRScreensChanged();
}

static void _cr_monitor_removed_cb(void) { _CRScreensChanged(); }
#else
static void _cr_monitors_changed_cb(GListModel *monitors, guint position, guint removed, guint added) {
    (void)removed;
    for (guint i = position; i < position + added; i++) {
        GdkMonitor *monitor = GDK_MONITOR(g_list_model_get_item(monitors, i));
        if (!monitor) continue;
        _cr_watch_monitor(monitor);
        g_object_unref(monitor);
    }
    _CRScreensChanged();
}
#endif

BOOL _crb_screens_watch(void) {
    static GdkDisplay *watched;
    GdkDisplay *display = gdk_display_get_default();
    if (!display) return NO;
#if CR_GTK == 3
    /* On X11 all monitors have the same scale. On Wayland they may differ, and GTK 3 does not say when a window leaves one
       of two monitors; there it asks nobody for the monitor of a window, it knows it. */
    if (strcmp(G_OBJECT_TYPE_NAME(display), "GdkX11Display") != 0) return NO;
    if (watched == display) return YES;
    watched = display;
    g_signal_connect(display, "monitor-added", G_CALLBACK(_cr_monitor_added_cb), NULL);
    g_signal_connect(display, "monitor-removed", G_CALLBACK(_cr_monitor_removed_cb), NULL);
    for (int i = 0; i < gdk_display_get_n_monitors(display); i++) _cr_watch_monitor(gdk_display_get_monitor(display, i));
#else
    if (watched == display) return YES;
    watched = display;
    GListModel *monitors = gdk_display_get_monitors(display);
    g_signal_connect(monitors, "items-changed", G_CALLBACK(_cr_monitors_changed_cb), NULL);
    _cr_monitors_changed_cb(monitors, 0, 0, g_list_model_get_n_items(monitors));
#endif
    return YES;
}
