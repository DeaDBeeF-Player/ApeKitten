/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The popover on GTK (backend/_crb_popover.h): a GtkPopover on both backends (it has an arrow, as in AppKit). GTK 3: the
 * popover is a child of the window, shown with relative_to = the positioning view's widget; "modal" gives the transient
 * behaviour (a click outside or Escape closes it, nothing outside gets input); the popover keeps itself inside the window
 * and takes the other side of the rect when there is no room on the preferred one (constrain-to), so there is no retry at
 * the centre as on GTK 4; the regrab code below is GTK 4 only (a GTK 3 menu inside a popover gives the grab back by
 * itself). A GTK 3 popover has a window of its own: the input router of the toplevel (gtk3/CRInput.m) is installed on it
 * as well (_cr_input_install_popover) so the views in the popover get the mouse and the keys.
 */

#import "_cr_internal_gtk.h"
#import "../_CRContainers.h"
#import "../_CRWindow.h"

/* What a CRPopoverPeer points to */
@interface _CRGtkPopover : NSObject {
@public
    __unsafe_unretained NSPopover *owner;
    GtkWidget *popover;        /* NULL once it is destroyed */
    GdkRectangle pointingRect;
    gint64 shownAt;            /* monotonic time of the last popup call */
    BOOL retriedAtCentre;      /* GTK 4: the fallback has been tried for this show */
    BOOL retryPending;
    BOOL fitPending;           /* GTK 3: where the popover ended up has not been looked at since it was shown */
    BOOL modal;                /* GTK 3: asked for; in effect only while the positioning view is mapped */
    GtkWidget *previousFocus;  /* GTK 4: the widget with the window's focus before the popover took it (weak) */
    GtkWidget *colorPanel;     /* GTK 4: the window of the open colour panel which the popover is out of the way of
                                  (only compared) */
}
@end

@implementation _CRGtkPopover
#if CR_GTK == 4
- (void)dealloc {
    if (previousFocus) g_object_remove_weak_pointer(G_OBJECT(previousFocus), (gpointer *)&previousFocus);
}
#endif
@end

static _CRGtkPopover *_cr_popover_of(CRPopoverPeer peer) {
    return (__bridge _CRGtkPopover *)peer;
}

#if CR_GTK == 3
/* A modal popover takes a GTK grab when it is shown, which needs it to be realized: for a view which is not on screen
   yet (its window has not been shown) the popover becomes modal when it gets mapped */
static void _cr_popover_apply_modal(_CRGtkPopover *p) {
    GtkWidget *anchor = gtk_popover_get_relative_to(GTK_POPOVER(p->popover));
    _cr_gtk_popover_set_modal(p->popover, p->modal && anchor && gtk_widget_get_mapped(anchor));
}

static void _cr_popover_map_cb(GtkWidget *popover, gpointer user_data) {
    (void)popover;
    _cr_popover_apply_modal((__bridge _CRGtkPopover *)user_data);
}
#else
/* A GtkPopover whose focus handling works in a window where nothing has the focus: GtkPopover passes that NULL to
 * gtk_widget_is_ancestor when the focus does not move into a popover with autohide (every time it is shown with nothing
 * in it to focus, for example), which logs a critical warning. */
typedef struct { GtkPopover parent_instance; } _CRPopoverWidget;
typedef struct { GtkPopoverClass parent_class; } _CRPopoverWidgetClass;
G_DEFINE_TYPE(_CRPopoverWidget, _cr_popover_widget, GTK_TYPE_POPOVER)

static gboolean _cr_popover_widget_focus(GtkWidget *widget, GtkDirectionType direction) {
    GtkRoot *root = gtk_widget_get_root(widget);
    if (!root || gtk_root_get_focus(root)) {
        return GTK_WIDGET_CLASS(_cr_popover_widget_parent_class)->focus(widget, direction);
    }
    /* what GtkPopover does then: the focus moves in if something takes it, and does not leave a popover with autohide */
    if (!gtk_widget_get_visible(widget)) return FALSE;
    GtkWidget *contents = gtk_widget_get_first_child(widget);
    if (!contents) return FALSE;
    return gtk_widget_child_focus(contents, direction) || gtk_popover_get_autohide(GTK_POPOVER(widget));
}

static void _cr_popover_widget_class_init(_CRPopoverWidgetClass *klass) {
    GTK_WIDGET_CLASS(klass)->focus = _cr_popover_widget_focus;
}

static void _cr_popover_widget_init(_CRPopoverWidget *self) {
    (void)self;
}
#endif

#if CR_GTK == 4
/* GtkPopover moves the focus inside itself when it is shown, but only within the popover: the window's own focus
 * stays on the widget it had (a list under the popover) when it has one, so the keys the user types do not reach the
 * field which looks focused (nothing is typed until it is clicked). The widget the popover focused takes the window's
 * focus, like the first responder of a window; the widget that had it gets it back when the popover closes. */
static gboolean _cr_widget_in_popover(GtkWidget *widget) {
    for (GtkWidget *w = widget; w; w = gtk_widget_get_parent(w)) {
        if (GTK_IS_POPOVER(w)) return TRUE;
    }
    return FALSE;
}

/* The widget of the window which has the focus when the popover is shown (not one in a menu or another popover) */
static void _cr_popover_note_previous_focus(_CRGtkPopover *p) {
    GtkRoot *root = p->popover ? gtk_widget_get_root(p->popover) : NULL;
    GtkWidget *current = root ? gtk_root_get_focus(root) : NULL;
    if (!current || p->previousFocus || _cr_widget_in_popover(current)) return;
    p->previousFocus = current;
    g_object_add_weak_pointer(G_OBJECT(current), (gpointer *)&p->previousFocus);
}

static void _cr_popover_take_focus(_CRGtkPopover *p) {
    GtkWidget *popover = p->popover;
    if (!popover || !gtk_widget_get_mapped(popover)) return;
    GtkRoot *root = gtk_widget_get_root(popover);
    if (!root) return;
    GtkWidget *current = gtk_root_get_focus(root);
    if (current && gtk_widget_is_ancestor(current, popover)) return; /* it has the window's focus */
    GtkWidget *contents = gtk_widget_get_first_child(popover);
    if (!contents) return;
    _cr_popover_note_previous_focus(p);
    gtk_widget_child_focus(contents, GTK_DIR_TAB_FORWARD); /* what GtkPopover did when it was shown */
}

static void _cr_popover_restore_focus(_CRGtkPopover *p) {
    GtkWidget *previous = p->previousFocus;
    if (!previous) return;
    g_object_remove_weak_pointer(G_OBJECT(previous), (gpointer *)&p->previousFocus);
    p->previousFocus = NULL;
    GtkRoot *root = gtk_widget_get_root(previous);
    GtkWidget *current = root ? gtk_root_get_focus(root) : NULL;
    if (!root || !gtk_widget_get_mapped(previous)) return;
    if (!current || (p->popover && gtk_widget_is_ancestor(current, p->popover))) _crb_view_grab_focus((CRViewPeer)previous);
}

static gboolean _cr_popover_focus_idle(gpointer data) {
    NSArray *kept = (__bridge_transfer NSArray *)data;
    _CRGtkPopover *p = kept[0];
    _cr_popover_take_focus(p);
    return G_SOURCE_REMOVE;
}
#endif

static void _cr_popover_gtk_popup(_CRGtkPopover *p) {
#if CR_GTK == 3
    p->fitPending = YES;
    _cr_popover_apply_modal(p);
#else
    _cr_popover_note_previous_focus(p);
#endif
    gtk_popover_popup(GTK_POPOVER(p->popover));
#if CR_GTK == 4
    g_idle_add(_cr_popover_focus_idle, (__bridge_retained void *)@[ p ]);
#endif
    p->shownAt = g_get_monotonic_time();
}

#if CR_GTK == 4
/* When neither side of the rect a popover points at has room for it (a view as high as the screen, a small screen),
 * GTK cannot place it and closes it again within a frame or two, so it never shows. AppKit then places the popover
 * over the view. GTK does not say where a popup will end up on screen, so there is no telling beforehand: when the
 * popover closes by itself right after it was shown (no user can click or press Escape that fast), point it at the
 * centre of the rect instead, once. A small rect (a clicked point) is not affected: it always has room somewhere. */
#define CR_POPOVER_SELF_CLOSE_US (400 * 1000)

static gboolean _cr_popover_retry_idle(gpointer data) {
    NSArray *kept = (__bridge_transfer NSArray *)data;
    _CRGtkPopover *p = kept[0];
    BOOL pending = p->retryPending;
    p->retryPending = NO;
    /* closed or shown again in the meantime */
    if (!pending || !p->popover || gtk_widget_get_mapped(p->popover)) return G_SOURCE_REMOVE;
    GdkRectangle centre = { p->pointingRect.x + p->pointingRect.width / 2, p->pointingRect.y + p->pointingRect.height / 2, 1, 1 };
    gtk_popover_set_pointing_to(GTK_POPOVER(p->popover), &centre);
    _cr_popover_gtk_popup(p);
    [p->owner _peerSetShown:YES];
    return G_SOURCE_REMOVE;
}
#endif

/* The popover is gone: the user dismissed it (a click outside, Escape), GTK closed it, or its window was hidden */
static void _cr_popover_did_close(_CRGtkPopover *p) {
    NSPopover *pop = p->owner;
#if CR_GTK == 4
    _cr_popover_restore_focus(p);
    BOOL selfClosed = pop.isShown && !p->retriedAtCentre && (g_get_monotonic_time() - p->shownAt) < CR_POPOVER_SELF_CLOSE_US
        && (p->pointingRect.width > 1 || p->pointingRect.height > 1)
        && p->popover && gtk_widget_get_mapped(gtk_widget_get_parent(p->popover)); /* (its window did not go away) */
    if (selfClosed) {
        [pop _peerSetShown:NO];
        p->retriedAtCentre = YES;
        p->retryPending = YES;
        /* the popover is still closing: show it again from the main loop; both objects are kept until then */
        g_idle_add(_cr_popover_retry_idle, (__bridge_retained void *)@[ p, pop ]);
        return;
    }
#endif
    [pop _peerClosed];
}

static void _cr_popover_closed_cb(GtkPopover *popover, gpointer user_data) {
    (void)popover;
    _cr_popover_did_close((__bridge _CRGtkPopover *)user_data);
}

#if CR_GTK == 4
static GPtrArray *_cr_popover_widgets; /* the GtkPopovers of all NSPopovers */

/* the positioning view left the window, which GTK does not report as a close: the popover closes, as in AppKit */
static gboolean _cr_popover_left_idle(gpointer data) {
    NSArray *kept = (__bridge_transfer NSArray *)data;
    _CRGtkPopover *p = kept[0];
    if (p->popover && p->owner.isShown && !gtk_widget_get_realized(p->popover)) gtk_popover_popdown(GTK_POPOVER(p->popover));
    return G_SOURCE_REMOVE;
}

static void _cr_popover_unrealize_cb(GtkWidget *popover, gpointer user_data) {
    (void)popover;
    _CRGtkPopover *p = (__bridge _CRGtkPopover *)user_data;
    NSPopover *owner = p->owner;
    if (owner.isShown) g_idle_add(_cr_popover_left_idle, (__bridge_retained void *)@[ p, owner ]);
}

/* the widget the popover belongs to went away and let go of it: the popover is freed after this */
static void _cr_popover_parent_cb(GtkWidget *popover, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    if (gtk_widget_get_parent(popover)) return;
    _CRGtkPopover *p = (__bridge _CRGtkPopover *)user_data;
    NSPopover *owner = p->owner;
    g_ptr_array_remove_fast(_cr_popover_widgets, popover);
    _CRDisconnectWidgetSignals(popover, user_data);
    g_object_set_data(G_OBJECT(popover), "cr-nspopover-object", NULL);
    _cr_gtk_set_child(popover, NULL); /* the content view lives on, its owner is the view controller */
    p->popover = NULL;
    [owner _peerDestroyed];
}
#endif

#if CR_GTK == 3
extern void _cr_input_install_popover(GtkWidget *popover, NSWindow *window);

/* the popover went away without "closed": its window was hidden (the app ordered the window out) */
static void _cr_popover_unmap_cb(GtkWidget *popover, gpointer user_data) {
    (void)popover;
    _cr_popover_did_close((__bridge _CRGtkPopover *)user_data);
}

/* the popover was destroyed with its window (it is a child of it) */
static void _cr_popover_destroy_cb(GtkWidget *popover, gpointer user_data) {
    (void)popover;
    _CRGtkPopover *p = (__bridge _CRGtkPopover *)user_data;
    NSPopover *owner = p->owner;
    GtkWidget *gone = p->popover;
    if (gone) {
        _cr_gtk_set_child(gone, NULL); /* the content view lives on, its owner is the view controller */
        /* the backend object is freed now */
        _CRDisconnectWidgetSignals(gone, user_data);
        g_object_set_data(G_OBJECT(gone), "cr-nspopover-object", NULL);
    }
    p->popover = NULL;
    [owner _peerDestroyed];
}

/* the positioning view moved or changed its size: the rect it points at (an empty one is the bounds) follows */
static void _cr_popover_anchor_allocate_cb(GtkWidget *anchor, GdkRectangle *alloc, gpointer popover) {
    (void)anchor; (void)alloc;
    _CRGtkPopover *p = (__bridge _CRGtkPopover *)g_object_get_data(G_OBJECT(popover), "cr-nspopover-object");
    if (p) [p->owner _peerAnchorChanged];
}

/* GTK 3 keeps a popover inside its window when it can (the other side of the rect, along the edge), but when no side
   has room (a view as big as the window) it puts it outside, where nobody sees it. AppKit shows it over the view then:
   point it at the centre of the rect instead, once (a small rect always has room somewhere). data: the backend object
   and the NSPopover, retained. */
static gboolean _cr_popover_fit_idle(gpointer data) {
    NSArray *kept = (__bridge_transfer NSArray *)data;
    _CRGtkPopover *p = kept[0];
    GtkWidget *popover = p->popover;
    if (!popover || !p->owner.isShown || !gtk_widget_get_mapped(popover)) return G_SOURCE_REMOVE;
    if (p->pointingRect.width <= 1 && p->pointingRect.height <= 1) return G_SOURCE_REMOVE;
    GtkWidget *child = _cr_gtk_get_child(popover);
    GtkWidget *top = _cr_gtk_toplevel(popover);
    GdkRectangle r;
    if (!child || !top || !_cr_gtk_bounds(child, top, &r)) return G_SOURCE_REMOVE;
    if (r.x >= 0 && r.y >= 0 && r.x + r.width <= _cr_gtk_width(top) && r.y + r.height <= _cr_gtk_height(top)) return G_SOURCE_REMOVE;
    GdkRectangle centre = { p->pointingRect.x + p->pointingRect.width / 2, p->pointingRect.y + p->pointingRect.height / 2, 1, 1 };
    gtk_popover_set_pointing_to(GTK_POPOVER(popover), &centre);
    return G_SOURCE_REMOVE;
}

/* the popover has its first allocation since it was shown: where it ended up is known a moment later */
static void _cr_popover_allocate_cb(GtkWidget *popover, GdkRectangle *alloc, gpointer user_data) {
    (void)popover; (void)alloc;
    _CRGtkPopover *p = (__bridge _CRGtkPopover *)user_data;
    if (!p->fitPending || !p->owner.isShown) return;
    p->fitPending = NO;
    NSPopover *owner = p->owner;
    g_idle_add(_cr_popover_fit_idle, (__bridge_retained void *)@[ p, owner ]);
}
#endif

#if CR_GTK == 4
/* GTK ends the input grab of an autohide popover when a popover inside it (the list of a dropdown, the context
 * menu of a text field) takes its own, and does not give it back when that one closes: clicks outside then no
 * longer close the outer popover. Showing it again is the only way GTK 4 offers to take the grab again. */
static gboolean _cr_popover_regrab_idle(gpointer data) {
    GtkWidget *popover = data;
    g_object_set_data(G_OBJECT(popover), "cr-regrab-pending", NULL);
    /* it may have been closed in the meantime, for example by a button next to the dropdown */
    if (!gtk_widget_get_visible(popover) || !gtk_widget_get_mapped(popover)) return G_SOURCE_REMOVE;

    GtkRoot *root = gtk_widget_get_root(popover);
    GtkWidget *focus = root ? gtk_root_get_focus(root) : NULL;
    if (focus) g_object_ref(focus);

    /* this is not a close: the NSPopover stays shown */
    g_signal_handlers_block_matched(popover, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (void *)_cr_popover_closed_cb, NULL);
    gtk_popover_popdown(GTK_POPOVER(popover));
    gtk_popover_popup(GTK_POPOVER(popover));
    g_signal_handlers_unblock_matched(popover, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (void *)_cr_popover_closed_cb, NULL);

    if (focus) {
        if (gtk_widget_is_ancestor(focus, popover)) gtk_widget_grab_focus(focus);
        g_object_unref(focus);
    }
    return G_SOURCE_REMOVE;
}

static gboolean _cr_nested_popover_unmap_hook(GSignalInvocationHint *hint, guint n_values,
                                              const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!GTK_IS_POPOVER(object) || !gtk_popover_get_autohide(GTK_POPOVER(object))) return TRUE;

    for (GtkWidget *w = gtk_widget_get_parent(GTK_WIDGET(object)); w; w = gtk_widget_get_parent(w)) {
        if (!g_object_get_data(G_OBJECT(w), "cr-nspopover")) continue;
        if (gtk_widget_get_visible(w) && !g_object_get_data(G_OBJECT(w), "cr-regrab-pending")) {
            g_object_set_data(G_OBJECT(w), "cr-regrab-pending", GINT_TO_POINTER(1));
            g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_popover_regrab_idle, g_object_ref(w), g_object_unref);
        }
        break;
    }
    return TRUE; /* keep the hook */
}

/* The colour panel opened from a popover (a colour well in it). AppKit keeps a transient popover open while the colour
 * panel is used. On GTK 4 the popover with autohide keeps its input grab: the first click in the panel would only close
 * the popover, and the popover is drawn above the panel. So the popover is out of the way while the panel is open,
 * without a close (the NSPopover stays shown, the delegate hears nothing), and is back when the panel is gone. GTK 3
 * needs none of this: its popover gives up the grab when the window loses the focus, and the panel is above it. */
static BOOL _cr_is_color_panel(gpointer object) {
    if (!GTK_IS_WINDOW(object)) return NO;
    for (NSWindow *window in _CRAllWindows()) {
        if ([window _crLeavesPopoversOpen] && [window _gtkWindowWidget] == object) return YES;
    }
    return NO;
}

static _CRGtkPopover *_cr_popover_of_widget(GtkWidget *popover) {
    return (__bridge _CRGtkPopover *)g_object_get_data(G_OBJECT(popover), "cr-nspopover-object");
}

static gboolean _cr_popover_return_idle(gpointer data) {
    NSArray *kept = (__bridge_transfer NSArray *)data;
    _CRGtkPopover *p = kept[0];
    /* closed, shown again, or out of the way of the panel again in the meantime */
    if (!p->popover || p->colorPanel || !p->owner.isShown || gtk_widget_get_mapped(p->popover)) return G_SOURCE_REMOVE;
    if (!gtk_widget_get_mapped(gtk_widget_get_parent(p->popover))) {
        _cr_popover_did_close(p); /* its window went away while the panel was open */
        return G_SOURCE_REMOVE;
    }
    _cr_popover_gtk_popup(p);
    return G_SOURCE_REMOVE;
}

static gboolean _cr_color_panel_map_hook(GSignalInvocationHint *hint, guint n_values, const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!_cr_is_color_panel(object)) return TRUE;
    GtkWindow *parent = gtk_window_get_transient_for(GTK_WINDOW(object));
    for (guint i = 0; i < _cr_popover_widgets->len; i++) {
        GtkWidget *popover = g_ptr_array_index(_cr_popover_widgets, i);
        _CRGtkPopover *p = _cr_popover_of_widget(popover);
        if (!p || !gtk_widget_get_mapped(popover) || !gtk_popover_get_autohide(GTK_POPOVER(popover))) continue;
        if (parent && gtk_widget_get_root(popover) != GTK_ROOT(parent)) continue;
        p->colorPanel = GTK_WIDGET(object);
        g_signal_handlers_block_matched(popover, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (void *)_cr_popover_closed_cb, NULL);
        gtk_popover_popdown(GTK_POPOVER(popover));
        g_signal_handlers_unblock_matched(popover, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (void *)_cr_popover_closed_cb, NULL);
    }
    return TRUE; /* keep the hook */
}

static gboolean _cr_color_panel_unmap_hook(GSignalInvocationHint *hint, guint n_values, const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!GTK_IS_WINDOW(object)) return TRUE;
    for (guint i = 0; i < _cr_popover_widgets->len; i++) {
        _CRGtkPopover *p = _cr_popover_of_widget(g_ptr_array_index(_cr_popover_widgets, i));
        if (!p || p->colorPanel != GTK_WIDGET(object)) continue;
        p->colorPanel = NULL;
        NSPopover *owner = p->owner;
        g_idle_add(_cr_popover_return_idle, (__bridge_retained void *)@[ p, owner ]);
    }
    return TRUE; /* keep the hook */
}

static void _cr_watch_popovers(void) {
    static gulong hook = 0;
    if (!hook) {
        g_type_class_ref(GTK_TYPE_WIDGET); /* the signals exist once the class is initialised */
        _cr_popover_widgets = g_ptr_array_new();
        guint unmap = g_signal_lookup("unmap", GTK_TYPE_WIDGET);
        hook = g_signal_add_emission_hook(unmap, 0, _cr_nested_popover_unmap_hook, NULL, NULL);
        g_signal_add_emission_hook(unmap, 0, _cr_color_panel_unmap_hook, NULL, NULL);
        g_signal_add_emission_hook(g_signal_lookup("map", GTK_TYPE_WIDGET), 0, _cr_color_panel_map_hook, NULL, NULL);
    }
}
#endif

static gboolean _cr_popover_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)keycode; (void)state;
    _CRGtkPopover *p = (__bridge _CRGtkPopover *)ud;
    NSPopover *owner = p->owner; /* kept: the key may close and drop it */
    BOOL capture = gtk_event_controller_get_propagation_phase(GTK_EVENT_CONTROLLER(c)) == GTK_PHASE_CAPTURE;
    if (keyval == GDK_KEY_Return || keyval == GDK_KEY_KP_Enter) {
        /* Return is taken in the capture phase (a GtkEntry uses Return up for its own "activate" before it gets to the
           popover): a button with the focus presses itself and a text view takes a new line. A text field with an
           action of its own sends it (-_peerReturnPressed knows). */
        if (!capture) return FALSE;
        GtkWidget *popover = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c));
#if CR_GTK == 3
        GtkWidget *top = popover ? gtk_widget_get_toplevel(popover) : NULL;
        GtkWidget *focus = top && GTK_IS_WINDOW(top) ? gtk_window_get_focus(GTK_WINDOW(top)) : NULL;
#else
        GtkRoot *root = popover ? gtk_widget_get_root(popover) : NULL;
        GtkWidget *focus = root ? gtk_root_get_focus(root) : NULL;
#endif
        if (focus && (GTK_IS_TEXT_VIEW(focus) || GTK_IS_BUTTON(focus))) return FALSE;
        if ([owner _peerReturnPressed]) return TRUE;
    } else if (keyval == GDK_KEY_Escape) {
#if CR_GTK == 4
        if (capture) return FALSE; /* Escape goes to what has the focus first (a drop down of the popover) */
#endif
        if ([owner _peerEscapePressed]) return TRUE;
    }
    return FALSE;
}

CRPopoverPeer _crb_popover_create(NSPopover *owner, CRViewPeer anchor, BOOL modal, BOOL animates, NSWindow *window) {
    _CRGtkPopover *p = [[_CRGtkPopover alloc] init];
    void *data = (__bridge void *)p;
    GtkWidget *parent = (GtkWidget *)anchor;
#if CR_GTK == 3
    GtkWidget *popover = _cr_gtk_popover_new();
#else
    GtkWidget *popover = g_object_new(_cr_popover_widget_get_type(), NULL);
#endif
    p->owner = owner;
    p->popover = popover;
    p->modal = modal;
    _cr_gtk_popover_set_modal(popover, modal);
    g_signal_connect(popover, "closed", G_CALLBACK(_cr_popover_closed_cb), data);
#if CR_GTK == 3
    GtkEventController *keys = _cr_gtk_add_key(popover, GTK_PHASE_CAPTURE);
#else
    GtkEventController *keys = _cr_gtk_add_key(popover, GTK_PHASE_BUBBLE);
    /* Return before the focused field has it (its "activate" would use it up) */
    GtkEventController *returnKeys = _cr_gtk_add_key(popover, GTK_PHASE_CAPTURE);
    g_signal_connect(returnKeys, "key-pressed", G_CALLBACK(_cr_popover_key_cb), data);
#endif
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_popover_key_cb), data);
    _cr_gtk_popover_attach(popover, parent);
    g_object_set_data(G_OBJECT(popover), "cr-nspopover", GINT_TO_POINTER(1));
    g_object_set_data(G_OBJECT(popover), "cr-nspopover-object", data);
#if CR_GTK == 4
    (void)animates; (void)window;
    _cr_watch_popovers();
    g_ptr_array_add(_cr_popover_widgets, popover);
    g_signal_connect(popover, "unrealize", G_CALLBACK(_cr_popover_unrealize_cb), data);
    g_signal_connect(popover, "notify::parent", G_CALLBACK(_cr_popover_parent_cb), data);
#else
    gtk_popover_set_constrain_to(GTK_POPOVER(popover), GTK_POPOVER_CONSTRAINT_WINDOW);
    g_object_set(popover, "transitions-enabled", animates ? TRUE : FALSE, NULL);
    g_signal_connect(popover, "unmap", G_CALLBACK(_cr_popover_unmap_cb), data);
    g_signal_connect(popover, "destroy", G_CALLBACK(_cr_popover_destroy_cb), data);
    g_signal_connect_after(popover, "map", G_CALLBACK(_cr_popover_map_cb), data);
    g_signal_connect_after(popover, "size-allocate", G_CALLBACK(_cr_popover_allocate_cb), data);
    g_signal_connect_object(parent, "size-allocate", G_CALLBACK(_cr_popover_anchor_allocate_cb), popover, (GConnectFlags)0);
    if (window) _cr_input_install_popover(popover, window);
#endif
    return (__bridge_retained void *)p;
}

void _crb_popover_destroy(CRPopoverPeer peer) {
    _CRGtkPopover *p = (__bridge_transfer _CRGtkPopover *)peer;
    GtkWidget *popover = p->popover;
    p->popover = NULL;
    p->retryPending = NO;
#if CR_GTK == 4
    if (p->previousFocus) {
        g_object_remove_weak_pointer(G_OBJECT(p->previousFocus), (gpointer *)&p->previousFocus);
        p->previousFocus = NULL;
    }
    p->colorPanel = NULL;
    if (popover) g_ptr_array_remove_fast(_cr_popover_widgets, popover);
#endif
    if (!popover) return;
    _CRDisconnectWidgetSignals(popover, (__bridge void *)p);
    g_object_set_data(G_OBJECT(popover), "cr-nspopover-object", NULL);
    _cr_gtk_set_child(popover, NULL);
    _cr_gtk_popover_destroy(popover);
}

void _crb_popover_release(CRPopoverPeer peer) {
    (void)CFBridgingRelease(peer);
}

NSPopover *_crb_popover_owner_of_focus(CRViewPeer focus) {
    for (GtkWidget *w = (GtkWidget *)focus; w; w = gtk_widget_get_parent(w)) {
        void *data = g_object_get_data(G_OBJECT(w), "cr-nspopover-object");
        if (data) return ((__bridge _CRGtkPopover *)data)->owner;
    }
    return nil;
}

CRViewPeer _crb_popover_anchor(CRPopoverPeer peer) {
    GtkWidget *popover = _cr_popover_of(peer)->popover;
    return popover ? _cr_gtk_popover_relative_to(popover) : NULL;
}

void _crb_popover_set_content(CRPopoverPeer peer, CRViewPeer content) {
    _cr_gtk_set_child(_cr_popover_of(peer)->popover, (GtkWidget *)content);
}

void _crb_popover_set_modal(CRPopoverPeer peer, BOOL modal) {
    _CRGtkPopover *p = _cr_popover_of(peer);
    p->modal = modal;
#if CR_GTK == 3
    _cr_popover_apply_modal(p);
#else
    _cr_gtk_popover_set_modal(p->popover, modal);
#endif
}

void _crb_popover_set_animates(CRPopoverPeer peer, BOOL animates) {
#if CR_GTK == 3
    g_object_set(_cr_popover_of(peer)->popover, "transitions-enabled", animates ? TRUE : FALSE, NULL); /* the setter is deprecated */
#else
    (void)peer; (void)animates;
#endif
}

void _crb_popover_set_side(CRPopoverPeer peer, CRPopoverSide side) {
    GtkPositionType pos = GTK_POS_BOTTOM;
    if (side == CRPopoverSideLeft) pos = GTK_POS_LEFT;
    else if (side == CRPopoverSideRight) pos = GTK_POS_RIGHT;
    else if (side == CRPopoverSideTop) pos = GTK_POS_TOP;
    gtk_popover_set_position(GTK_POPOVER(_cr_popover_of(peer)->popover), pos);
}

void _crb_popover_point_at(CRPopoverPeer peer, int x, int y, int width, int height) {
    _CRGtkPopover *p = _cr_popover_of(peer);
    /* (the rect is counted from the corner of the view) */
    GtkWidget *anchor = _cr_gtk_popover_relative_to(p->popover);
    double left = 0, top = 0;
    if (anchor) _cr_gtk_origin(anchor, &left, &top);
    GdkRectangle rect = { (int)left + x, (int)top + y, width, height };
    gtk_popover_set_pointing_to(GTK_POPOVER(p->popover), &rect);
    p->pointingRect = rect;
#if CR_GTK == 3
    p->fitPending = YES;
#endif
}

void _crb_popover_popup(CRPopoverPeer peer) {
    _CRGtkPopover *p = _cr_popover_of(peer);
    p->retriedAtCentre = NO;
    p->retryPending = NO;
    p->colorPanel = NULL;
    _cr_popover_gtk_popup(p);
}

void _crb_popover_popdown(CRPopoverPeer peer) {
    _CRGtkPopover *p = _cr_popover_of(peer);
    p->retryPending = NO;
    p->colorPanel = NULL;
    if (!p->popover) return;
#if CR_GTK == 3
    /* closed by the app: at once, no fade out (one which is still fading when the popover is shown again would
       close it again); the user's dismissal fades as GTK does it */
    gboolean transitions = FALSE;
    g_object_get(p->popover, "transitions-enabled", &transitions, NULL);
    g_object_set(p->popover, "transitions-enabled", FALSE, NULL);
    gtk_popover_popdown(GTK_POPOVER(p->popover));
    g_object_set(p->popover, "transitions-enabled", transitions, NULL);
#else
    gtk_popover_popdown(GTK_POPOVER(p->popover));
#endif
}

void _crb_popover_after_close(CRPopoverPeer peer) {
#if CR_GTK == 3
    /* closed because its window is hidden: make sure it does not come back with the window */
    GtkWidget *popover = _cr_popover_of(peer)->popover;
    if (popover && gtk_widget_get_visible(popover)) gtk_popover_popdown(GTK_POPOVER(popover));
#else
    (void)peer;
#endif
}
