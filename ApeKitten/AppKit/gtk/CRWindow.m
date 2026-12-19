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

#import "../_CRAppKitInternal.h"
#import "../_CRToolbar.h"

extern void _CRApplyThemeClass(GtkWidget *window);

@interface _CRGtkWindow : NSObject {
@public
    GtkWidget *window; /* NULL once it is destroyed */
    GtkWidget *rootBox;
    GtkWidget *menuBarWidget;
    GtkWidget *toolbarWidget;
    GtkWidget *contentWidget;
    BOOL focusSettling;   /* GTK 4: the window has just been mapped, GTK's focus changes do not reach the first responder */
    BOOL menuFocusActive; /* the GTK focus is in (or was just in) a menu popover: the first responder is kept */
    BOOL ownsSheetGroup;  /* this window made the GTK window group which keeps its sheet's modality to itself */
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
    (void)window;
    NSWindow *win = (__bridge NSWindow *)user_data;
    [win performClose:nil];
    return TRUE;
}

#if CR_GTK == 4
static gboolean _cr_window_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
    NSWindow *window = (__bridge NSWindow *)user_data;
    CRKey key = _CRKeyFromGdk(keyval);
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(window, key, keycode, flags, YES);
        return FALSE;
    }
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
    return _CRWindowKeyPressed(window, focus, key, keycode, flags) ? TRUE : FALSE;
}

static void _cr_window_key_released_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state,
                                       gpointer user_data) {
    (void)c;
    _CRWindowFlagsChanged((__bridge NSWindow *)user_data, _CRKeyFromGdk(keyval), keycode,
                          _CRModifierFlagsFromGdk(state), NO);
}

static void _cr_window_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    NSWindow *win = (__bridge NSWindow *)user_data;
    _CRGtkWindow *s = _cr_state(win);
    GtkWidget *window = s ? s->window : NULL;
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

#if CR_GTK == 3
/* "set-focus" (connected with _after: the focus has moved when it runs; GTK 3 has no focus-widget property) */
static void _cr_window_set_focus_cb(GtkWindow *window, GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !_cr_state(win) || _CRWindowIsChangingFirstResponder(win)) return;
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
        /* no responder: nothing to give the focus back to, follow GTK */
        _CRWindowFocusChanged(win, focus);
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
        _CRWindowFocusChanged(win, gtk_window_get_focus(GTK_WINDOW(s->window))); /* none chosen: follow GTK */
    }
    return G_SOURCE_REMOVE;
}
#endif

static void _cr_window_map_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
#if CR_GTK == 4
    _CRGtkWindow *s = _cr_state(win);
    if (s && !s->focusSettling) {
        s->focusSettling = YES;
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_window_focus_settled_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
#endif
    _CRWindowDidShow(win);
}

/* --- Life --- */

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
    g_signal_connect_after(w, "set-focus", G_CALLBACK(_cr_window_set_focus_cb), window);
#endif

    g_signal_connect(w, "destroy", G_CALLBACK(_cr_window_destroy_cb), window);
    _cr_gtk_window_connect_close(w, _cr_window_close_request_cb, window);
    g_signal_connect(w, "map", G_CALLBACK(_cr_window_map_cb), window);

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
    if (s->menuBarWidget) gtk_menu_shell_cancel(GTK_MENU_SHELL(s->menuBarWidget));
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

void _crb_window_set_size(CRWindowPeer peer, int width, int height) {
    _cr_gtk_window_set_size(_cr_peer(peer)->window, width, height);
}

void _crb_window_set_min_size(CRWindowPeer peer, int width, int height) {
    gtk_widget_set_size_request(_cr_peer(peer)->window, width, height);
}

void _crb_window_size(CRWindowPeer peer, int *width, int *height) {
    *width = _cr_gtk_width(_cr_peer(peer)->window);
    *height = _cr_gtk_height(_cr_peer(peer)->window);
}

/* --- Show, hide, state --- */

void _crb_window_present(CRWindowPeer peer) {
    gtk_window_present(GTK_WINDOW(_cr_peer(peer)->window));
}

void _crb_window_hide(CRWindowPeer peer) {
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

void _crb_window_toggle_fullscreen(CRWindowPeer peer) {
    GtkWidget *w = _cr_peer(peer)->window;
    if (_cr_gtk_window_is_fullscreen(w)) gtk_window_unfullscreen(GTK_WINDOW(w));
    else gtk_window_fullscreen(GTK_WINDOW(w));
}

/* --- Chrome --- */

static void _cr_remove_menu(_CRGtkWindow *s) {
    if (s->menuBarWidget) {
        _cr_gtk_box_remove(s->rootBox, s->menuBarWidget);
        s->menuBarWidget = NULL;
    }
}

void _crb_window_set_menu(CRWindowPeer peer, NSMenu *menu) {
    _CRGtkWindow *s = _cr_peer(peer);
    if (!s->rootBox) return;
    _cr_remove_menu(s);
    if (menu) {
        s->menuBarWidget = _CRMenuCreateMenuBarWidget(menu, s->window);
        if (s->menuBarWidget) _cr_gtk_box_prepend(s->rootBox, s->menuBarWidget);
    }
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
    if (s->contentWidget) {
        _cr_gtk_box_remove(s->rootBox, s->contentWidget);
        s->contentWidget = NULL;
    }

    if (menu) {
        s->menuBarWidget = _CRMenuCreateMenuBarWidget(menu, s->window);
        if (s->menuBarWidget) {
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

/* --- Sheets ---
   A sheet is modal to its parent only: the two get a GTK window group of their own, so the program's other windows stay
   usable. Where it appears is the window manager's choice (GTK 4 cannot move a window); being modal and transient, it is
   put over its parent. */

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
    gtk_window_set_title(GTK_WINDOW(sheet), ""); /* sheets show no title */
}

void _crb_window_detach_sheet(CRWindowPeer sheetPeer) {
    GtkWidget *sheet = _cr_peer(sheetPeer)->window;
    gtk_window_set_modal(GTK_WINDOW(sheet), FALSE);
    gtk_widget_set_visible(sheet, FALSE);
    gtk_window_set_transient_for(GTK_WINDOW(sheet), NULL);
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
    *frame = NSMakeRect(geo.x, geo.y, geo.width, geo.height);
    *outScale = (CGFloat)scale;
    return YES;
}
