/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * gtk_test_helpers.h: what the widget tests (test_appkit.m) need from GTK, for GTK 4 and GTK 3 (3.24 or newer).
 *
 * test_appkit.m looks at the live widget tree and sends signals to widgets. It does that only through this header
 * and through _cr_gtk.h, so it has no GTK 4 only call in it. The rules are those of _cr_gtk.h:
 *  - GTK 4 is a 1:1 forward to the call the tests made before; nothing a test checks changes there.
 *  - GTK 3 has a working implementation. A test which cannot run on GTK 3 says so at its start with
 *    CR_GTK_TEST_SKIP_ON_GTK3 (a GTK 3 run then reports "skipped") or is listed in tests/gtk3_expected_failures.txt.
 *  - Functionality which only the tests need lives here; whatever the library needs too is in _cr_gtk.h.
 * The GTK 3 branches are compiled and run by `make test`, and compile-checked alone by `make syntax3-tests`.
 *
 * The tests still name the type GtkWidget, the key symbols GDK_KEY_* and the plain data types GdkRectangle and
 * GdkRGBA: they are the same in both versions.
 */
#ifndef APEKITTEN_GTK_TEST_HELPERS_H
#define APEKITTEN_GTK_TEST_HELPERS_H

#include <string.h>
#include <AppKit/gtk/_cr_gtk.h>
#include "test_harness.h"

/* A test which cannot run on GTK 3: `why` is the reason, a string literal. Place it first in the test. GTK 4 does
   nothing. */
#if CR_GTK == 3
#define CR_GTK_TEST_SKIP_ON_GTK3(why) SKIP_TEST("skipped on GTK3: " why)
#else
#define CR_GTK_TEST_SKIP_ON_GTK3(why) do { } while (0)
#endif

#if CR_GTK == 3
/* An event as if it had come from the display: an open menu of popup windows gets it first (gtk3/CRPopup.m) */
extern gboolean _cr_popup_take_event(GdkEvent *event);
static inline void _cr_gtk_test_do_event(GdkEvent *event) {
    if (!_cr_popup_take_event(event)) gtk_main_do_event(event);
}
#endif

/* --- The messages of GTK, GDK and GLib ---
   cr_test_count_messages() starts to count those of the levels (G_LOG_LEVEL_CRITICAL, G_LOG_LEVEL_WARNING),
   cr_test_counted_messages() stops and tells how many there were; they are printed as usual. GTK and GDK log with
   g_log_structured(), of which a handler set with g_log_set_handler() hears nothing (tests/gtk_test_messages.m). */
extern void cr_test_count_messages(GLogLevelFlags levels);
extern int cr_test_counted_messages(void);

/* --- Kinds of widgets the tests look for --- */

typedef enum {
    _CR_TEST_LIST_BOX,      /* the list of a table */
    _CR_TEST_ENTRY,         /* a text entry */
    _CR_TEST_POPOVER,       /* the popover of an NSPopover (GTK 4: also a menu popover) */
    _CR_TEST_CONTEXT_MENU,  /* a context menu: GTK 4 the popover menu of the view, GTK 3 the GtkMenu attached to the view */
    _CR_TEST_MENU_BAR       /* the menu bar of a window */
} _CRGtkTestKind;

static inline GType _cr_gtk_test_kind_type(_CRGtkTestKind kind) {
    switch (kind) {
    case _CR_TEST_LIST_BOX: return GTK_TYPE_LIST_BOX;
    case _CR_TEST_ENTRY: return GTK_TYPE_ENTRY;
    case _CR_TEST_POPOVER: return GTK_TYPE_POPOVER;
    case _CR_TEST_CONTEXT_MENU:
#if CR_GTK == 3
        return GTK_TYPE_MENU;
#else
        return GTK_TYPE_POPOVER_MENU;
#endif
    case _CR_TEST_MENU_BAR:
#if CR_GTK == 3
        return GTK_TYPE_MENU_BAR;
#else
        return GTK_TYPE_POPOVER_MENU_BAR;
#endif
    }
    return G_TYPE_INVALID;
}

/* --- Walking the widget tree --- */

/* The last child of a widget, or NULL */
static inline GtkWidget *_cr_gtk_test_last_child(GtkWidget *w) {
#if CR_GTK == 3
    GtkWidget *last = NULL;
    if (GTK_IS_CONTAINER(w)) {
        GList *children = gtk_container_get_children(GTK_CONTAINER(w));
        GList *end = g_list_last(children);
        if (end) last = end->data;
        g_list_free(children);
    }
    return last;
#else
    return gtk_widget_get_last_child(w);
#endif
}

/* The widget itself or the first one below it (depth first) which is of the type, or NULL */
static inline GtkWidget *_cr_gtk_test_find_type(GtkWidget *w, GType type) {
    if (!w || type == G_TYPE_INVALID) return NULL;
    if (G_TYPE_CHECK_INSTANCE_TYPE(w, type)) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *found = _cr_gtk_test_find_type(c, type);
        if (found) return found;
    }
    return NULL;
}

#if CR_GTK == 3
/* A GTK 3 popover is not a child of the widget it belongs to (its parent is the window), so it is looked for in the
   whole window: the first one which belongs to the widget or to a widget below it. Compile-checked only (6.6). */
typedef struct {
    GtkWidget *owner;
    GtkWidget *found;
} _CRGtkTestPopoverSearch;

static inline void _cr_gtk_test_popover_search_cb(GtkWidget *child, gpointer data) {
    _CRGtkTestPopoverSearch *s = data;
    if (s->found) return;
    if (GTK_IS_POPOVER(child)) {
        GtkWidget *relative_to = gtk_popover_get_relative_to(GTK_POPOVER(child));
        if (relative_to && (relative_to == s->owner || gtk_widget_is_ancestor(relative_to, s->owner))) {
            s->found = child;
            return;
        }
    }
    _cr_gtk_foreach_child(child, _cr_gtk_test_popover_search_cb, data);
}
#endif

/* The first widget of this kind in the tree below w (or w itself) */
static inline GtkWidget *_cr_gtk_test_find(GtkWidget *w, _CRGtkTestKind kind) {
#if CR_GTK == 3
    if (kind == _CR_TEST_POPOVER) {
        GtkWidget *top = w ? _cr_gtk_toplevel(w) : NULL;
        _CRGtkTestPopoverSearch s = { w, NULL };
        if (top) _cr_gtk_foreach_child(top, _cr_gtk_test_popover_search_cb, &s);
        return s.found;
    }
    if (kind == _CR_TEST_CONTEXT_MENU) {
        /* a GtkMenu is a toplevel of its own, attached to the widget it was opened on */
        GList *menus = w ? gtk_menu_get_for_attach_widget(w) : NULL;
        return menus ? GTK_WIDGET(menus->data) : NULL;
    }
#else
    if (kind == _CR_TEST_CONTEXT_MENU) {
        /* in the view, or next to it: the menu of a native control is a child of the widget the control is in */
        GtkWidget *found = _cr_gtk_test_find_type(w, GTK_TYPE_POPOVER_MENU);
        for (GtkWidget *c = w && !found ? gtk_widget_get_next_sibling(w) : NULL; c && !found;
             c = gtk_widget_get_next_sibling(c)) {
            if (GTK_IS_POPOVER_MENU(c)) found = c;
        }
        return found;
    }
#endif
    return _cr_gtk_test_find_type(w, _cr_gtk_test_kind_type(kind));
}

/* How many widgets of this kind there are in the tree below w (or w itself) */
static inline int _cr_gtk_test_count(GtkWidget *w, _CRGtkTestKind kind) {
    GType type = _cr_gtk_test_kind_type(kind);
    if (!w || type == G_TYPE_INVALID) return 0;
    int count = g_type_check_instance_is_a((GTypeInstance *)w, type) ? 1 : 0;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        count += _cr_gtk_test_count(c, kind);
    }
    return count;
}

/* The first toplevel window with this title, or NULL */
static inline GtkWidget *_cr_gtk_test_find_window_titled(const char *title) {
    GtkWidget *found = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !found; l = l->next) {
        const char *t = gtk_window_get_title(GTK_WINDOW(l->data));
        if (t && strcmp(t, title) == 0) found = l->data;
    }
    _cr_gtk_toplevels_free(tops); /* the window is still there: the program owns it */
    return found;
}

/* --- Type tests and plain access --- */

/* A push button (GTK 3 check and radio buttons are buttons too; in GTK 4 they are not, so they do not count) */
static inline gboolean _cr_gtk_test_is_button(GtkWidget *w) {
#if CR_GTK == 3
    return GTK_IS_BUTTON(w) && !GTK_IS_CHECK_BUTTON(w);
#else
    return GTK_IS_BUTTON(w);
#endif
}

static inline gboolean _cr_gtk_test_is_check(GtkWidget *w) { return GTK_IS_CHECK_BUTTON(w); }
static inline gboolean _cr_gtk_test_is_scale(GtkWidget *w) { return GTK_IS_SCALE(w); }

static inline const char *_cr_gtk_test_button_label(GtkWidget *button) {
    return gtk_button_get_label(GTK_BUTTON(button));
}

/* The text of a label or of an entry, NULL for any other widget */
static inline const char *_cr_gtk_test_widget_text(GtkWidget *w) {
    if (GTK_IS_LABEL(w)) return gtk_label_get_text(GTK_LABEL(w));
    if (GTK_IS_ENTRY(w)) return _cr_gtk_editable_get_text(w);
    return NULL;
}

/* The text of the label of a check button (the child of the button), NULL if it has none */
static inline const char *_cr_gtk_test_check_label_text(GtkWidget *check) {
    GtkWidget *child = _cr_gtk_get_child(check);
    return GTK_IS_LABEL(child) ? gtk_label_get_text(GTK_LABEL(child)) : NULL;
}

static inline gboolean _cr_gtk_test_mapped(GtkWidget *w) { return gtk_widget_get_mapped(w); }

static inline gboolean _cr_gtk_test_is_ancestor(GtkWidget *w, GtkWidget *ancestor) {
    return gtk_widget_is_ancestor(w, ancestor);
}

static inline double _cr_gtk_test_opacity(GtkWidget *w) { return gtk_widget_get_opacity(w); }

/* The position of a widget among the children of its parent, in the order they are drawn; -1: it has no parent */
static inline int _cr_gtk_test_child_index(GtkWidget *w) {
    GtkWidget *parent = gtk_widget_get_parent(w);
    int i = 0;
    for (GtkWidget *c = parent ? _cr_gtk_first_child(parent) : NULL; c; c = _cr_gtk_next_sibling(c), i++) {
        if (c == w) return i;
    }
    return -1;
}

/* Whether the pointer finds button a before button b where the two overlap. GTK 3 buttons have input windows of their
   own, stacked apart from the order of drawing; GTK 4 picks in the order of drawing. */
static inline gboolean _cr_gtk_test_button_takes_pointer_before(GtkWidget *a, GtkWidget *b) {
#if CR_GTK == 3
    GdkWindow *wa = gtk_button_get_event_window(GTK_BUTTON(a));
    GdkWindow *wb = gtk_button_get_event_window(GTK_BUTTON(b));
    if (!wa || !wb) return FALSE;
    GList *stack = gdk_window_peek_children(gdk_window_get_parent(wa)); /* the topmost one first */
    return g_list_index(stack, wa) >= 0 && g_list_index(stack, wa) < g_list_index(stack, wb);
#else
    return _cr_gtk_test_child_index(a) > _cr_gtk_test_child_index(b);
#endif
}

/* Stands for a click on a button */
static inline void _cr_gtk_test_click(GtkWidget *button) {
    g_signal_emit_by_name(button, "clicked");
}

/* The natural width of a widget in pixels */
static inline int _cr_gtk_test_natural_width(GtkWidget *w) {
    int width = 0;
#if CR_GTK == 3
    /* GTK 3 measures a widget which is not visible as 0 (and a new widget is hidden until it is shown); GTK 4 measures
       it anyway. The widgets of the tests are not in a window, so show the one to measure. */
    gtk_widget_show(w);
#endif
    _cr_gtk_measure(w, GTK_ORIENTATION_HORIZONTAL, -1, NULL, &width);
    return width;
}

/* The bounds of w in the coordinates of target, with the fractions GTK 4 has. FALSE if there is no such transformation. */
static inline gboolean _cr_gtk_test_bounds(GtkWidget *w, GtkWidget *target, double *x, double *y, double *width, double *height) {
#if CR_GTK == 3
    GdkRectangle r;
    if (!target || !_cr_gtk_bounds(w, target, &r)) return FALSE;
    *x = r.x;
    *y = r.y;
    *width = r.width;
    *height = r.height;
    return TRUE;
#else
    graphene_rect_t b;
    if (!gtk_widget_compute_bounds(w, target, &b)) return FALSE;
    *x = b.origin.x;
    *y = b.origin.y;
    *width = b.size.width;
    *height = b.size.height;
    return TRUE;
#endif
}

/* The size of the area a widget draws (with its CSS padding and border), in whole pixels; 0 x 0 when unknown */
static inline void _cr_gtk_test_size(GtkWidget *w, int *width, int *height) {
    double x, y, wd = 0, ht = 0;
    if (!_cr_gtk_test_bounds(w, w, &x, &y, &wd, &ht)) wd = ht = 0;
    *width = (int)wd;
    *height = (int)ht;
}

/* Window y of the first text baseline of a widget; controls centre their text in extra height. -1000 if the widget
   has no window to measure in. */
static inline double _cr_gtk_test_first_baseline_y(GtkWidget *w) {
    int natH = 0, natBase = -1;
    _cr_gtk_measure_baseline(w, GTK_ORIENTATION_VERTICAL, -1, NULL, &natH, NULL, &natBase);
    if (natBase < 0) natBase = _cr_popup_list_baseline(w, natH); /* a popup button reports none itself */
    double x, y, width, height;
    if (!_cr_gtk_test_bounds(w, _cr_gtk_toplevel(w), &x, &y, &width, &height)) return -1000.0;
    return y + natBase + (height - natH) / 2.0;
}

/* The width of "Wxyz Wxyz" as the widget's own text (a label, the text of an entry, the label of a button) draws it */
static inline int _cr_gtk_test_text_width(GtkWidget *w) {
    GtkWidget *text = w;
    if (GTK_IS_EDITABLE(w)) {
        text = _cr_gtk_editable_text_widget(w);
    } else if (GTK_IS_BUTTON(w) || GTK_IS_CHECK_BUTTON(w)) {
        GtkWidget *child = _cr_gtk_get_child(w);
        if (child) text = child;
    }
    PangoLayout *layout = gtk_widget_create_pango_layout(text, "Wxyz Wxyz");
    int width = 0;
    pango_layout_get_pixel_size(layout, &width, NULL);
    g_object_unref(layout);
    return width;
}

/* --- Scale, entries, colour well --- */

static inline void _cr_gtk_test_scale_set_value(GtkWidget *scale, double value) {
    gtk_range_set_value(GTK_RANGE(scale), value);
}

/* Types text at the end of an entry, as the user does (the entry's own signals run) */
static inline void _cr_gtk_test_type_text(GtkWidget *entry, const char *text) {
    int position = -1;
    gtk_editable_insert_text(GTK_EDITABLE(entry), text, (int)strlen(text), &position);
}

static inline gboolean _cr_gtk_test_editable(GtkWidget *entry) {
    return gtk_editable_get_editable(GTK_EDITABLE(entry));
}

/* Return in an entry */
static inline void _cr_gtk_test_activate(GtkWidget *entry) {
    g_signal_emit_by_name(entry, "activate");
}

/* --- Windows (a window is passed as its widget) --- */

/* The window manager gives the window the keyboard focus (in) or takes it away: GTK 3 gets the GDK_FOCUS_CHANGE which
   the X server sends (the container has no window manager, so none comes by itself), through gtk_main_do_event as
   the key and button helpers do. GTK 4 has no way to send one; the answer is FALSE there and nothing happened. */
static inline gboolean _cr_gtk_test_window_focus_change(GtkWidget *window, gboolean in) {
#if CR_GTK == 3
    GdkEvent *ev = gdk_event_new(GDK_FOCUS_CHANGE);
    ev->focus_change.window = g_object_ref(gtk_widget_get_window(window));
    ev->focus_change.send_event = TRUE;
    ev->focus_change.in = in ? 1 : 0;
    /* (the X server's have the keyboard as their device; GDK warns about an event without one) */
    gdk_event_set_device(ev, gdk_seat_get_keyboard(gdk_display_get_default_seat(gtk_widget_get_display(window))));
    _cr_gtk_test_do_event(ev);
    gdk_event_free(ev);
    return TRUE;
#else
    (void)window; (void)in;
    return FALSE;
#endif
}

static inline gboolean _cr_gtk_test_window_modal(GtkWidget *window) {
    return gtk_window_get_modal(GTK_WINDOW(window));
}

static inline GtkWidget *_cr_gtk_test_window_transient_for(GtkWidget *window) {
    return GTK_WIDGET(gtk_window_get_transient_for(GTK_WINDOW(window)));
}

/* The window group (compare with ==) */
static inline gpointer _cr_gtk_test_window_group(GtkWidget *window) {
    return gtk_window_get_group(GTK_WINDOW(window));
}

static inline gboolean _cr_gtk_test_window_has_group(GtkWidget *window) {
    return gtk_window_has_group(GTK_WINDOW(window));
}

static inline const char *_cr_gtk_test_window_title(GtkWidget *window) {
    return gtk_window_get_title(GTK_WINDOW(window));
}

static inline GtkWidget *_cr_gtk_test_window_default(GtkWidget *window) {
    return gtk_window_get_default_widget(GTK_WINDOW(window));
}

/* The request to close, as the window manager's close button makes it */
static inline void _cr_gtk_test_window_close(GtkWidget *window) {
    gtk_window_close(GTK_WINDOW(window));
#if CR_GTK == 3
    /* GTK 3 queues the delete event, GTK 4 emits close-request before gtk_window_close() returns: let the queued
       event be handled, so that the callers see the result at once, as on GTK 4 */
    while (g_main_context_pending(NULL)) {
        g_main_context_iteration(NULL, FALSE);
    }
#endif
}

/* --- List boxes (the lists of tables) --- */

static inline GtkWidget *_cr_gtk_test_list_row(GtkWidget *list, int index) {
    return GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), index));
}

static inline GtkWidget *_cr_gtk_test_list_row_child(GtkWidget *row) {
    return _cr_gtk_list_row_child(GTK_LIST_BOX_ROW(row));
}

static inline void _cr_gtk_test_list_select(GtkWidget *list, int index) {
    gtk_list_box_select_row(GTK_LIST_BOX(list), gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), index));
}

/* --- Event controllers --- */

/* Calls fn for every event controller of the widget. GTK 4: all of them, GTK's own too. GTK 3 cannot list the
   controllers of a widget: only the ones made by _cr_gtk_add_key/click/scroll are known (the list kept by
   _cr_gtk_keep_controller; the key must be the one used there), so GTK's own, for example the click gesture of an
   entry, are not counted. */
static inline void _cr_gtk_test_foreach_controller(GtkWidget *w, void (*fn)(GObject *controller, gpointer data), gpointer data) {
#if CR_GTK == 3
    GPtrArray *list = g_object_get_data(G_OBJECT(w), "cr-gtk3-controllers");
    if (list) {
        for (guint i = 0; i < list->len; i++) fn(list->pdata[i], data);
    }
#else
    GListModel *controllers = gtk_widget_observe_controllers(w);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GObject *c = g_list_model_get_item(controllers, i);
        fn(c, data);
        g_object_unref(c);
    }
    g_object_unref(controllers);
#endif
}

static inline void _cr_gtk_test_secondary_click_cb(GObject *c, gpointer data) {
    if (GTK_IS_GESTURE_CLICK(c) && gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) == GDK_BUTTON_SECONDARY) {
        *(GObject **)data = c;
    }
}

/* The click gesture of the widget for the secondary button (the last one if there are several), or NULL */
static inline GObject *_cr_gtk_test_secondary_click(GtkWidget *w) {
    GObject *found = NULL;
    _cr_gtk_test_foreach_controller(w, _cr_gtk_test_secondary_click_cb, &found);
    return found;
}

static inline void _cr_gtk_test_capture_click_cb(GObject *c, gpointer data) {
    if (GTK_IS_GESTURE_CLICK(c) && gtk_event_controller_get_propagation_phase(GTK_EVENT_CONTROLLER(c)) == GTK_PHASE_CAPTURE &&
        gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) != GDK_BUTTON_SECONDARY) {
        *(GObject **)data = c;
    }
}

/* The click gesture of the widget which listens in the capture phase for any button but the secondary one (the last
   one if there are several), or NULL */
static inline GObject *_cr_gtk_test_capture_click(GtkWidget *w) {
    GObject *found = NULL;
    _cr_gtk_test_foreach_controller(w, _cr_gtk_test_capture_click_cb, &found);
    return found;
}

/* Propagation phases for _cr_gtk_test_click_gestures_in_phase */
#define CR_TEST_PHASE_NONE GTK_PHASE_NONE
#define CR_TEST_PHASE_BUBBLE GTK_PHASE_BUBBLE

typedef struct {
    GtkPropagationPhase phase;
    int count;
} _CRGtkTestPhaseCount;

static inline void _cr_gtk_test_phase_count_cb(GObject *c, gpointer data) {
    _CRGtkTestPhaseCount *pc = data;
    if (GTK_IS_GESTURE_CLICK(c) && gtk_event_controller_get_propagation_phase(GTK_EVENT_CONTROLLER(c)) == pc->phase) pc->count++;
}

/* How many click gestures of the widget are in the given propagation phase */
static inline int _cr_gtk_test_click_gestures_in_phase(GtkWidget *w, GtkPropagationPhase phase) {
    _CRGtkTestPhaseCount pc = { phase, 0 };
    _cr_gtk_test_foreach_controller(w, _cr_gtk_test_phase_count_cb, &pc);
    return pc.count;
}

/* Whether the pointer reaches an entry (a click puts the caret there) or goes through it to what is below: the table
   cells which are not being edited are inert. GTK 4 puts the entry's own click gesture to sleep (no phase) and it
   listens (bubble phase) when the entry is live; GTK 3 cannot list the controllers of an entry, so the windows of the
   entry (its text area is a child window of its parent's) are asked whether they are pass-through. */
static inline gboolean _cr_gtk_test_entry_takes_pointer(GtkWidget *entry) {
#if CR_GTK == 3
    GdkWindow *win = gtk_widget_get_window(entry);
    gboolean found = FALSE, takes = FALSE;
    for (GList *l = win ? gdk_window_peek_children(win) : NULL; l; l = l->next) {
        gpointer owner = NULL;
        gdk_window_get_user_data(l->data, &owner);
        if (owner == (gpointer)entry) {
            found = TRUE;
            if (!gdk_window_get_pass_through(l->data)) takes = TRUE;
        }
    }
    return found ? takes : TRUE;
#else
    return _cr_gtk_test_click_gestures_in_phase(entry, CR_TEST_PHASE_BUBBLE) == 1;
#endif
}

/* A click gesture reports a press / release of one click at (x, y) in the coordinates of its widget */
static inline void _cr_gtk_test_emit_pressed(GObject *gesture, double x, double y) {
    g_signal_emit_by_name(gesture, "pressed", 1, x, y);
}

static inline void _cr_gtk_test_emit_released(GObject *gesture, double x, double y) {
    g_signal_emit_by_name(gesture, "released", 1, x, y);
}

typedef struct {
    guint keyval;
    guint keycode;
    gboolean result;
    guint state;
} _CRGtkTestKeyPress;

static inline void _cr_gtk_test_key_press_cb(GObject *c, gpointer data) {
    _CRGtkTestKeyPress *k = data;
    if (GTK_IS_EVENT_CONTROLLER_KEY(c) && !k->result) {
        gboolean handled = FALSE;
        g_signal_emit_by_name(c, "key-pressed", k->keyval, k->keycode, k->state, &handled);
        k->result = handled;
    }
}

/* Sends a key press to the key controllers of a widget and says whether the last one took it (TRUE stops GTK's own
   handling of the key) */
static inline gboolean _cr_gtk_test_key_press_handled(GtkWidget *w, guint keyval, guint keycode) {
    _CRGtkTestKeyPress k = { keyval, keycode, FALSE, 0 };
    _cr_gtk_test_foreach_controller(w, _cr_gtk_test_key_press_cb, &k);
    return k.result;
}

/* --- Pointer and key input to widgets ---
   GTK 3: real GdkEvents through gtk_main_do_event, for a widget in a shown window (they go the way a user's input
   goes: the capture controllers of the toplevel, the input router). GTK 4 cannot make events, so the signals of the
   controllers of the view widget are emitted (no button number, no modifiers: the view's own gestures get none then).
   The coordinates are those of the widget. The time is made up: 20 ms per event, _cr_gtk_test_advance_time() moves it
   (two presses within the double click time and distance are a double click). */

#if CR_GTK == 3
static guint32 g_cr_test_event_time = 100000;

static inline guint32 _cr_gtk_test_next_time(void) {
    g_cr_test_event_time += 20;
    return g_cr_test_event_time;
}

static inline void _cr_gtk_test_advance_time(guint ms) { g_cr_test_event_time += ms; }
#else
static inline void _cr_gtk_test_advance_time(unsigned ms) { (void)ms; } /* GTK 4: no events with a time */
#endif

#if CR_GTK == 3

static inline GdkDevice *_cr_gtk_test_pointer_device(GtkWidget *w) {
    return gdk_seat_get_pointer(gdk_display_get_default_seat(gtk_widget_get_display(w)));
}

/* The window an event for the widget is for, and the point in it (windowless widgets are drawn in the window of their
   parent, at their allocation) */
static inline GdkWindow *_cr_gtk_test_event_window(GtkWidget *w, double x, double y, double *wx, double *wy) {
    GdkWindow *win = gtk_widget_get_window(w);
    GtkAllocation a;
    gtk_widget_get_allocation(w, &a);
    if (gtk_widget_get_has_window(w)) {
        *wx = x;
        *wy = y;
        return win;
    }
    *wx = a.x + x;
    *wy = a.y + y;
    /* a widget without a window which has an input window (a button, a notebook) gets its events there: look for a
       child of its parent window which belongs to it */
    for (GList *l = gdk_window_peek_children(win); l; l = l->next) {
        gpointer owner = NULL;
        gdk_window_get_user_data(l->data, &owner);
        if (owner == w) {
            int cx = 0, cy = 0;
            gdk_window_get_position(l->data, &cx, &cy);
            *wx -= cx;
            *wy -= cy;
            return l->data;
        }
    }
    return win;
}

static inline void _cr_gtk_test_send_button(GtkWidget *w, GdkEventType type, double x, double y, guint button, guint state) {
    double wx, wy;
    GdkWindow *win = _cr_gtk_test_event_window(w, x, y, &wx, &wy);
    GdkEvent *ev = gdk_event_new(type);
    ev->button.window = g_object_ref(win);
    ev->button.send_event = TRUE;
    ev->button.time = _cr_gtk_test_next_time();
    ev->button.x = wx;
    ev->button.y = wy;
    int rx = 0, ry = 0;
    gdk_window_get_root_coords(win, (int)wx, (int)wy, &rx, &ry);
    ev->button.x_root = rx;
    ev->button.y_root = ry;
    ev->button.state = state;
    ev->button.button = button;
    gdk_event_set_device(ev, _cr_gtk_test_pointer_device(w));
    _cr_gtk_test_do_event(ev);
    gdk_event_free(ev);
}

static inline void _cr_gtk_test_send_motion(GtkWidget *w, double x, double y, guint state) {
    double wx, wy;
    GdkWindow *win = _cr_gtk_test_event_window(w, x, y, &wx, &wy);
    GdkEvent *ev = gdk_event_new(GDK_MOTION_NOTIFY);
    ev->motion.window = g_object_ref(win);
    ev->motion.send_event = TRUE;
    ev->motion.time = _cr_gtk_test_next_time();
    ev->motion.x = wx;
    ev->motion.y = wy;
    int rx = 0, ry = 0;
    gdk_window_get_root_coords(win, (int)wx, (int)wy, &rx, &ry);
    ev->motion.x_root = rx;
    ev->motion.y_root = ry;
    ev->motion.state = state;
    gdk_event_set_device(ev, _cr_gtk_test_pointer_device(w));
    _cr_gtk_test_do_event(ev);
    gdk_event_free(ev);
}

/* GDK_SCROLL_UP/DOWN style event for dy, smooth for fractions */
static inline void _cr_gtk_test_send_scroll(GtkWidget *w, double x, double y, double dx, double dy, guint state) {
    double wx, wy;
    GdkWindow *win = _cr_gtk_test_event_window(w, x, y, &wx, &wy);
    GdkEvent *ev = gdk_event_new(GDK_SCROLL);
    ev->scroll.window = g_object_ref(win);
    ev->scroll.send_event = TRUE;
    ev->scroll.time = _cr_gtk_test_next_time();
    ev->scroll.x = wx;
    ev->scroll.y = wy;
    int rx = 0, ry = 0;
    gdk_window_get_root_coords(win, (int)wx, (int)wy, &rx, &ry);
    ev->scroll.x_root = rx;
    ev->scroll.y_root = ry;
    ev->scroll.state = state;
    ev->scroll.direction = GDK_SCROLL_SMOOTH;
    ev->scroll.delta_x = dx;
    ev->scroll.delta_y = dy;
    gdk_event_set_device(ev, _cr_gtk_test_pointer_device(w));
    _cr_gtk_test_do_event(ev);
    gdk_event_free(ev);
}
#endif

/* The first controller of the widget which is of the GType, with the click button 0 (any) when it is a click */
typedef struct {
    GType type;
    guint button;     /* for a click gesture: wanted button, 0 any, 1000 not the secondary-only one */
    GObject *found;
} _CRGtkTestFindController;

static inline void _cr_gtk_test_find_controller_cb(GObject *c, gpointer data) {
    _CRGtkTestFindController *f = data;
    if (f->found || !G_TYPE_CHECK_INSTANCE_TYPE(c, f->type)) return;
    if (GTK_IS_GESTURE_SINGLE(c) && f->button != 1000 &&
        gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) != f->button) return;
    if (GTK_IS_GESTURE_SINGLE(c) && f->button == 1000 &&
        gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) == GDK_BUTTON_SECONDARY) return;
    f->found = c;
}

static inline GObject *_cr_gtk_test_controller_of_type(GtkWidget *w, GType type, guint button) {
    _CRGtkTestFindController f = { type, button, NULL };
    _cr_gtk_test_foreach_controller(w, _cr_gtk_test_find_controller_cb, &f);
    return f.found;
}

#if CR_GTK == 4
static double g_cr_test_press_x, g_cr_test_press_y;
#endif

/* A mouse button goes down at (x, y) of the widget; nPress 2 is the second press of a double click */
static inline void _cr_gtk_test_press(GtkWidget *w, double x, double y, guint button, int nPress, guint state) {
#if CR_GTK == 3
    (void)nPress; /* the multi press gesture counts by time and place */
    _cr_gtk_test_send_button(w, GDK_BUTTON_PRESS, x, y, button, state);
#else
    (void)state;
    g_cr_test_press_x = x;
    g_cr_test_press_y = y;
    GObject *click = button == GDK_BUTTON_SECONDARY ? _cr_gtk_test_secondary_click(w)
                                                    : _cr_gtk_test_controller_of_type(w, GTK_TYPE_GESTURE_CLICK, 1000);
    GObject *drag = _cr_gtk_test_controller_of_type(w, GTK_TYPE_GESTURE_DRAG, 1000);
    if (click) g_signal_emit_by_name(click, "pressed", nPress, x, y);
    if (drag && button == GDK_BUTTON_PRIMARY) g_signal_emit_by_name(drag, "drag-begin", x, y);
#endif
}

static inline void _cr_gtk_test_release(GtkWidget *w, double x, double y, guint button, guint state) {
#if CR_GTK == 3
    _cr_gtk_test_send_button(w, GDK_BUTTON_RELEASE, x, y, button, state | (button == 1 ? GDK_BUTTON1_MASK : button == 2 ? GDK_BUTTON2_MASK : GDK_BUTTON3_MASK));
#else
    (void)state;
    GObject *click = button == GDK_BUTTON_SECONDARY ? _cr_gtk_test_secondary_click(w)
                                                    : _cr_gtk_test_controller_of_type(w, GTK_TYPE_GESTURE_CLICK, 1000);
    GObject *drag = _cr_gtk_test_controller_of_type(w, GTK_TYPE_GESTURE_DRAG, 1000);
    if (click) g_signal_emit_by_name(click, "released", 1, x, y);
    if (drag && button == GDK_BUTTON_PRIMARY) g_signal_emit_by_name(drag, "drag-end", x - g_cr_test_press_x, y - g_cr_test_press_y);
#endif
}

/* The pointer moves to (x, y); with the primary button down (state GDK_BUTTON1_MASK) it is a drag */
static inline void _cr_gtk_test_motion(GtkWidget *w, double x, double y, guint state) {
#if CR_GTK == 3
    _cr_gtk_test_send_motion(w, x, y, state);
#else
    if (state & GDK_BUTTON1_MASK) {
        GObject *drag = _cr_gtk_test_controller_of_type(w, GTK_TYPE_GESTURE_DRAG, 1000);
        if (drag) g_signal_emit_by_name(drag, "drag-update", x - g_cr_test_press_x, y - g_cr_test_press_y);
    } else {
        GObject *motion = _cr_gtk_test_controller_of_type(w, GTK_TYPE_EVENT_CONTROLLER_MOTION, 0);
        if (motion) g_signal_emit_by_name(motion, "motion", x, y);
    }
#endif
}

/* The wheel turns by (dx, dy) over (x, y) of the widget (GTK's signs: up is negative) */
static inline void _cr_gtk_test_scroll(GtkWidget *w, double x, double y, double dx, double dy) {
#if CR_GTK == 3
    _cr_gtk_test_send_scroll(w, x, y, dx, dy, 0);
#else
    (void)x; (void)y;
    GObject *scroll = _cr_gtk_test_controller_of_type(w, GTK_TYPE_EVENT_CONTROLLER_SCROLL, 0);
    if (scroll) {
        gboolean handled = FALSE; /* the signal returns a gboolean, GObject needs a place for it */
        g_signal_emit_by_name(scroll, "scroll", dx, dy, &handled);
    }
#endif
}

#if CR_GTK == 3
static inline void _cr_gtk_test_key_probe_cb(GtkWidget *w, GdkEvent *ev, gpointer data) {
    (void)w; (void)ev;
    *(gboolean *)data = TRUE;
}

static inline gboolean _cr_gtk_test_key_probe_signal(GtkWidget *w, GdkEvent *ev, gpointer data) {
    _cr_gtk_test_key_probe_cb(w, ev, data);
    return FALSE;
}

static inline void _cr_gtk_test_send_key_code(GtkWidget *window, GdkEventType type, guint keyval, guint keycode,
                                              guint state) {
    GdkEvent *ev = gdk_event_new(type);
    ev->key.window = g_object_ref(gtk_widget_get_window(window));
    ev->key.send_event = TRUE;
    ev->key.time = _cr_gtk_test_next_time();
    ev->key.state = state;
    ev->key.keyval = keyval;
    GdkKeymapKey *keys = NULL;
    int n = 0;
    GdkKeymap *keymap = gdk_keymap_get_for_display(gtk_widget_get_display(window));
    if (gdk_keymap_get_entries_for_keyval(keymap, keyval, &keys, &n) && n > 0) {
        /* the physical key is the caller's, if there is one: with two layouts several keys type the same character ("?" is
           Shift+/ on a US one and Shift+7 on a Russian one) */
        int at = 0;
        for (int i = n - 1; i >= 0; i--) {
            if (keys[i].keycode == keycode) at = i;
        }
        ev->key.hardware_keycode = (guint16)keys[at].keycode;
        ev->key.group = (guint8)keys[at].group;
    }
    g_free(keys);
    if (keycode) ev->key.hardware_keycode = (guint16)keycode;
    guint32 uc = gdk_keyval_to_unicode(keyval);
    char buf[8] = { 0 };
    if (uc) g_unichar_to_utf8(uc, buf);
    ev->key.string = g_strdup(buf);
    ev->key.length = (gint)strlen(buf);
    gdk_event_set_device(ev, gdk_seat_get_keyboard(gdk_display_get_default_seat(gtk_widget_get_display(window))));
    _cr_gtk_test_do_event(ev);
    gdk_event_free(ev);
}

static inline void _cr_gtk_test_send_key(GtkWidget *window, GdkEventType type, guint keyval, guint state) {
    _cr_gtk_test_send_key_code(window, type, keyval, 0, state);
}

typedef struct {
    void (*fn)(gpointer data);
    gpointer data;
} _CRGtkTestKeyWork;

static inline gboolean _cr_gtk_test_key_work_cb(GtkWidget *w, GdkEvent *ev, gpointer data) {
    (void)w; (void)ev;
    _CRGtkTestKeyWork *work = data;
    if (work->fn) work->fn(work->data);
    work->fn = NULL;
    return TRUE;
}

/* Runs fn while GTK handles a key press in the toplevel of w (a key which nothing uses): a menu which opens needs an
   event which opened it, as it has when the user opens it with the keyboard; GTK warns about one without. While a menu
   is open the keys go to the one with the grab, the first of the open ones (or the menu bar). */
static inline void _cr_gtk_test_in_key_press(GtkWidget *w, void (*fn)(gpointer data), gpointer data) {
    GtkWidget *window = gtk_widget_get_toplevel(w);
    GtkWidget *grab = GTK_IS_WINDOW(window) ? gtk_window_group_get_current_grab(gtk_window_get_group(GTK_WINDOW(window))) : NULL;
    if (grab) window = gtk_widget_get_toplevel(grab);
    _CRGtkTestKeyWork work = { fn, data };
    gulong id = g_signal_connect(window, "event", G_CALLBACK(_cr_gtk_test_key_work_cb), &work);
    _cr_gtk_test_send_key(window, GDK_KEY_PRESS, GDK_KEY_VoidSymbol, 0);
    g_signal_handler_disconnect(window, id);
}

static inline void _cr_gtk_test_select_bar_item_cb(gpointer item) {
    gtk_menu_shell_select_item(GTK_MENU_SHELL(gtk_widget_get_parent(item)), item);
}

/* Opens the menu of an item of a menu bar in a window, or of an item of an open menu, as the keyboard does */
static inline void _cr_gtk_test_open_bar_item(GtkWidget *item) {
    _cr_gtk_test_in_key_press(item, _cr_gtk_test_select_bar_item_cb, item);
}

static inline void _cr_gtk_test_popup_open_cb(gpointer popup) {
    gtk_combo_box_popup(GTK_COMBO_BOX(popup));
}
#endif

/* A key press for the toplevel window; the key release follows. YES if the key was used up before GTK's own handling of
   it (a capture handler of the window took it, a focused view's keyDown: consumed it), NO if GTK got it (focus
   navigation, the focused widget, the default button). */
static inline gboolean _cr_gtk_test_window_key(GtkWidget *window, guint keyval, guint keycode, guint state) {
#if CR_GTK == 3
    gboolean reachedGtk = FALSE;
    gulong id = g_signal_connect(window, "key-press-event", G_CALLBACK(_cr_gtk_test_key_probe_signal), &reachedGtk);
    _cr_gtk_test_send_key_code(window, GDK_KEY_PRESS, keyval, keycode, state);
    g_signal_handler_disconnect(window, id);
    _cr_gtk_test_send_key_code(window, GDK_KEY_RELEASE, keyval, keycode, state);
    return !reachedGtk;
#else
    _CRGtkTestKeyPress k = { keyval, keycode, FALSE, state };
    _cr_gtk_test_foreach_controller(window, _cr_gtk_test_key_press_cb, &k);
    if (!k.result) {
        GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(window));
        if (focus) {
            k.result = FALSE;
            /* the focused widget, then the widgets around it (the entry of a field has the focus in its text) */
            for (GtkWidget *w = focus; w && w != window && !k.result; w = gtk_widget_get_parent(w)) {
                _cr_gtk_test_foreach_controller(w, _cr_gtk_test_key_press_cb, &k);
            }
        }
    }
    return k.result;
#endif
}

/* --- Popovers and menus --- */

/* Where a popover points: the rectangle in the coordinates of its widget. FALSE if it points nowhere. */
static inline gboolean _cr_gtk_test_popover_pointing_to(GtkWidget *popover, GdkRectangle *rect) {
    return gtk_popover_get_pointing_to(GTK_POPOVER(popover), rect);
}

/* The popover opens above the rectangle it points to */
static inline gboolean _cr_gtk_test_popover_opens_above(GtkWidget *popover) {
    return gtk_popover_get_position(GTK_POPOVER(popover)) == GTK_POS_TOP;
}

static inline void _cr_gtk_test_popover_popup(GtkWidget *popover) { gtk_popover_popup(GTK_POPOVER(popover)); }
static inline void _cr_gtk_test_popover_popdown(GtkWidget *popover) {
#if CR_GTK == 3
    if (GTK_IS_MENU(popover)) { /* a context menu: the user dismisses it */
        gtk_menu_shell_deactivate(GTK_MENU_SHELL(popover));
        return;
    }
#endif
    gtk_popover_popdown(GTK_POPOVER(popover));
}

#if CR_GTK == 3
/* The items of a GtkMenu made from a GMenuModel carry no action name a program can read (they are not GtkActionable),
   so "crmenu.itemN" is the N-th item without a submenu, separators left out, counted depth first as the menu builder does */
static inline GtkWidget *_cr_gtk_test_menu_nth_action_item(GtkWidget *menu, int *index) {
    GtkWidget *found = NULL;
    GList *items = gtk_container_get_children(GTK_CONTAINER(menu));
    for (GList *l = items; l && !found; l = l->next) {
        GtkWidget *item = l->data;
        if (!GTK_IS_MENU_ITEM(item) || GTK_IS_SEPARATOR_MENU_ITEM(item)) continue;
        GtkWidget *sub = gtk_menu_item_get_submenu(GTK_MENU_ITEM(item));
        if (sub) {
            found = _cr_gtk_test_menu_nth_action_item(sub, index);
        } else if ((*index)-- == 0) {
            found = item;
        }
    }
    g_list_free(items);
    return found;
}

/* The item of a GtkMenu (or of a submenu below it) which runs this action, or NULL */
static inline GtkWidget *_cr_gtk_test_menu_item_for_action(GtkWidget *menu, const char *action) {
    if (!g_str_has_prefix(action, "crmenu.item")) return NULL;
    int index = atoi(action + strlen("crmenu.item"));
    return _cr_gtk_test_menu_nth_action_item(menu, &index);
}
#endif

/* The user's choice of the item of a context menu with this action name */
static inline void _cr_gtk_test_menu_activate(GtkWidget *menu, const char *action) {
#if CR_GTK == 3
    /* what a click on the item does: the menu is taken down, then the item activates (gtk_menu_shell_activate_item) */
    GtkWidget *item = _cr_gtk_test_menu_item_for_action(menu, action);
    if (item) gtk_menu_shell_activate_item(GTK_MENU_SHELL(gtk_widget_get_parent(item)), item, TRUE);
#else
    gtk_widget_activate_action(menu, action, NULL);
#endif
}

#if CR_GTK == 4
static inline GtkWidget *_cr_gtk_test_menu_stack(GtkWidget *menu) {
    return _cr_gtk_test_find_type(menu, GTK_TYPE_STACK);
}

/* The entry of a menu page (a GtkModelButton) with this label, or NULL; the label of a repeated submenu title may
   carry invisible characters after the visible ones */
static inline GtkWidget *_cr_gtk_test_menu_entry_in(GtkWidget *widget, const char *label) {
    if (g_strcmp0(G_OBJECT_TYPE_NAME(widget), "GtkModelButton") == 0) {
        char *text = NULL;
        g_object_get(widget, "text", &text, NULL);
        gboolean found = text && g_str_has_prefix(text, label);
        g_free(text);
        if (found) return widget;
    }
    for (GtkWidget *child = _cr_gtk_first_child(widget); child; child = _cr_gtk_next_sibling(child)) {
        GtkWidget *found = _cr_gtk_test_menu_entry_in(child, label);
        if (found) return found;
    }
    return NULL;
}
#endif

/* The first page of the menu of a context menu popover, or NULL */
static inline GtkWidget *_cr_gtk_test_menu_main_page(GtkWidget *menu) {
#if CR_GTK == 3
    return menu; /* the GtkMenu itself: every submenu is a GtkMenu of its own */
#else
    GtkWidget *stack = _cr_gtk_test_menu_stack(menu);
    return stack ? gtk_stack_get_child_by_name(GTK_STACK(stack), "main") : NULL;
#endif
}

/* The entry with this label below a page of the menu, or NULL */
static inline GtkWidget *_cr_gtk_test_menu_entry(GtkWidget *page, const char *label) {
#if CR_GTK == 3
    GtkWidget *found = NULL;
    GList *items = page ? gtk_container_get_children(GTK_CONTAINER(page)) : NULL;
    for (GList *l = items; l && !found; l = l->next) {
        if (GTK_IS_MENU_ITEM(l->data) && !GTK_IS_SEPARATOR_MENU_ITEM(l->data)) {
            const char *text = gtk_menu_item_get_label(GTK_MENU_ITEM(l->data));
            if (text && g_str_has_prefix(text, label)) found = l->data;
        }
    }
    g_list_free(items);
    return found;
#else
    return page ? _cr_gtk_test_menu_entry_in(page, label) : NULL;
#endif
}

/* The page of the menu that a submenu entry opens, or NULL */
static inline GtkWidget *_cr_gtk_test_menu_submenu_page(GtkWidget *menu, GtkWidget *entry) {
#if CR_GTK == 3
    (void)menu;
    return entry ? gtk_menu_item_get_submenu(GTK_MENU_ITEM(entry)) : NULL;
#else
    if (!entry) return NULL;
    GtkWidget *stack = _cr_gtk_test_menu_stack(menu);
    char *name = NULL;
    g_object_get(entry, "menu-name", &name, NULL);
    GtkWidget *page = (stack && name) ? gtk_stack_get_child_by_name(GTK_STACK(stack), name) : NULL;
    g_free(name);
    return page;
#endif
}

/* --- Display --- */

/* Whether the pointer of the default seat is grabbed (a popover which closes on a click outside holds the grab) */
static inline gboolean _cr_gtk_test_pointer_grabbed(void) {
    GdkDisplay *display = gdk_display_get_default();
    return gdk_display_device_is_grabbed(display, gdk_seat_get_pointer(gdk_display_get_default_seat(display)));
}

/* --- Popup button --- */

/* The user chooses item index in the popup list: the widget's own selection change, which sends the action
   (GTK 3: GtkComboBox "changed"; GTK 4: GtkDropDown "notify::selected"). Used when the program is not changing it. */
static inline void _cr_gtk_test_popup_choose(GtkWidget *popup, int index) {
#if CR_GTK == 3
    gtk_combo_box_set_active(GTK_COMBO_BOX(popup), index);
#else
    gtk_drop_down_set_selected(GTK_DROP_DOWN(popup), (guint)index);
#endif
}

/* Opens the popup list of a popup button as a click or a key would, and closes it. The list is a GtkMenu (GTK 3) or a
   popover (GTK 4). */
static inline void _cr_gtk_test_popup_open(GtkWidget *popup) {
#if CR_GTK == 3
    _cr_gtk_test_in_key_press(popup, _cr_gtk_test_popup_open_cb, popup);
#else
    _cr_gtk_test_popover_popup(_cr_gtk_test_find(popup, _CR_TEST_POPOVER));
#endif
}

static inline void _cr_gtk_test_popup_close(GtkWidget *popup) {
#if CR_GTK == 3
    gtk_combo_box_popdown(GTK_COMBO_BOX(popup));
#else
    _cr_gtk_test_popover_popdown(_cr_gtk_test_find(popup, _CR_TEST_POPOVER));
#endif
}

/* Whether the popup list is showing */
static inline gboolean _cr_gtk_test_popup_showing(GtkWidget *popup) {
#if CR_GTK == 3
    gboolean showing = FALSE;
    g_object_get(popup, "popup-shown", &showing, NULL);
    return showing;
#else
    GtkWidget *list = _cr_gtk_test_find(popup, _CR_TEST_POPOVER);
    return list != NULL && gtk_widget_get_mapped(list);
#endif
}

/* A real pointer, for a drag and drop which GTK itself runs (GTK 3, on X11: the X server moves the pointer, presses
   the button and the Escape key, through the XTEST extension of libXtst, which is loaded when it is there; gdk's own
   gdk_test_simulate_button sends nothing on Xvfb. GTK 4 has no such API; the tests which need it skip there). x, y are in
   the toplevel. */
#if CR_GTK == 3
#include <dlfcn.h>
extern void *gdk_x11_display_get_xdisplay(GdkDisplay *display);

typedef int (*_CRXTestFakeButtonFn)(void *dpy, unsigned int button, int is_press, unsigned long delay);
typedef int (*_CRXTestFakeKeyFn)(void *dpy, unsigned int keycode, int is_press, unsigned long delay);

static inline void *_cr_gtk_test_xtest_symbol(const char *name) {
    static void *lib;
    if (!lib) lib = dlopen("libXtst.so.6", RTLD_NOW | RTLD_GLOBAL);
    return lib ? dlsym(lib, name) : NULL;
}
#endif

/* Puts the pointer into the upper right corner of the screen (the X server takes it no further), away from the windows of the
   tests: over one of them it enters and leaves views while a test makes its own events (GTK 4 gives a program no such means) */
static inline void _cr_gtk_test_park_pointer(void) {
#if CR_GTK == 3
    GdkDisplay *display = gdk_display_get_default();
    gdk_device_warp(gdk_seat_get_pointer(gdk_display_get_default_seat(display)), gdk_display_get_default_screen(display), 30000, 0);
    gdk_display_sync(display);
#endif
}

static inline gboolean _cr_gtk_test_real_pointer_available(GtkWidget *toplevel) {
#if CR_GTK == 3
    return toplevel && gtk_widget_get_realized(toplevel) &&
           g_str_has_prefix(G_OBJECT_TYPE_NAME(gtk_widget_get_display(toplevel)), "GdkX11") &&
           _cr_gtk_test_xtest_symbol("XTestFakeButtonEvent") && _cr_gtk_test_xtest_symbol("XTestFakeKeyEvent");
#else
    (void)toplevel;
    return FALSE;
#endif
}

#if CR_GTK == 3
static inline void _cr_gtk_test_real_move(GtkWidget *toplevel, double x, double y) {
    GdkWindow *gw = gtk_widget_get_window(toplevel);
    int ox = 0, oy = 0;
    gdk_window_get_origin(gw, &ox, &oy);
    GdkSeat *seat = gdk_display_get_default_seat(gtk_widget_get_display(toplevel));
    gdk_device_warp(gdk_seat_get_pointer(seat), gdk_window_get_screen(gw), ox + (int)x, oy + (int)y);
    gdk_display_sync(gtk_widget_get_display(toplevel));
}

/* A button (1 primary, 3 secondary) goes down or up where the pointer is (move it first with _cr_gtk_test_real_move) */
static inline gboolean _cr_gtk_test_real_button_n(GtkWidget *toplevel, unsigned int button, gboolean press) {
    _CRXTestFakeButtonFn fake = (_CRXTestFakeButtonFn)_cr_gtk_test_xtest_symbol("XTestFakeButtonEvent");
    GdkDisplay *display = gtk_widget_get_display(toplevel);
    if (!fake) return FALSE;
    fake(gdk_x11_display_get_xdisplay(display), button, press ? 1 : 0, 0);
    gdk_display_sync(display);
    return TRUE;
}

/* The primary button goes down or up where the pointer is */
static inline gboolean _cr_gtk_test_real_button(GtkWidget *toplevel, gboolean press) {
    return _cr_gtk_test_real_button_n(toplevel, GDK_BUTTON_PRIMARY, press);
}

static inline gboolean _cr_gtk_test_real_escape(GtkWidget *toplevel) {
    _CRXTestFakeKeyFn fake = (_CRXTestFakeKeyFn)_cr_gtk_test_xtest_symbol("XTestFakeKeyEvent");
    GdkDisplay *display = gtk_widget_get_display(toplevel);
    GdkKeymapKey *keys = NULL;
    int n = 0;
    if (!fake || !gdk_keymap_get_entries_for_keyval(gdk_keymap_get_for_display(display), GDK_KEY_Escape, &keys, &n) || n < 1) {
        g_free(keys);
        return FALSE;
    }
    guint keycode = keys[0].keycode;
    g_free(keys);
    fake(gdk_x11_display_get_xdisplay(display), keycode, 1, 0);
    fake(gdk_x11_display_get_xdisplay(display), keycode, 0, 0);
    gdk_display_sync(display);
    return TRUE;
}

/* The picture of a drag is on the screen: a window under the pointer. After a drag which was cancelled or dropped where
   nothing takes it GTK slides the picture back to where it came from, for about half a second after the end of the drag:
   a test waits until it is gone, or it takes the pointer's place from the windows of the next test. */
static inline gboolean _cr_gtk_test_drag_icon_shown(void) {
    GList *windows = gtk_window_list_toplevels();
    gboolean shown = FALSE;
    for (GList *l = windows; l && !shown; l = l->next) {
        shown = gtk_window_get_type_hint(l->data) == GDK_WINDOW_TYPE_HINT_DND && gtk_widget_get_mapped(l->data);
    }
    g_list_free(windows);
    return shown;
}
#endif

#endif /* APEKITTEN_GTK_TEST_HELPERS_H */
