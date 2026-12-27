/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_gtk.h: the compatibility layer between GTK 4 and GTK 3 (3.24 or newer) for the shared AppKit files.
 *
 * CR_GTK selects the backend (3 or 4). The build systems define it with -DCR_GTK=3|4; a build which does not
 * define it gets GTK 3, the default backend.
 *
 * Rules of this header:
 *  - On GTK 4 every function is a 1:1 forward to the call the code used before; nothing changes there.
 *  - Every function has a working GTK 3 implementation (GTK 3.24); a GTK 3 call which cannot do what the GTK 4 one
 *    does is documented where it is written, together with the fallback.
 *  - A function is added when a shared file first needs it. Code which is the same on both (gtk_box_new,
 *    gtk_label_*, GtkListBox, GdkRGBA, GDK_KEY_*, Pango, Cairo) has no wrapper.
 *  - Pieces which cannot be a thin wrapper are not here: they are per-backend files behind _cr_backend.h.
 */
#ifndef APEKITTEN_CR_GTK_H
#define APEKITTEN_CR_GTK_H

#ifndef CR_GTK
#define CR_GTK 3
#endif

#if CR_GTK != 3 && CR_GTK != 4
#error "CR_GTK must be 3 or 4"
#endif

#include <gtk/gtk.h>

/* --- Types and constants --- */

#if CR_GTK == 3

/* GTK 3 calls the click gesture GtkGestureMultiPress; the signals (pressed, released) are the same */
#define GtkGestureClick GtkGestureMultiPress
#define GTK_GESTURE_CLICK(obj) GTK_GESTURE_MULTI_PRESS(obj)
#define GTK_IS_GESTURE_CLICK(obj) GTK_IS_GESTURE_MULTI_PRESS(obj)
#define GDK_ALT_MASK GDK_MOD1_MASK

/* GTK 3 themes do not know the libadwaita colour names; the selection colours are the accent */
#define _CR_THEME_ACCENT_BG_NAME "theme_selected_bg_color"
#define _CR_THEME_ACCENT_FG_NAME "theme_selected_fg_color"

#else

#define _CR_THEME_ACCENT_BG_NAME "accent_bg_color"
#define _CR_THEME_ACCENT_FG_NAME "accent_fg_color"

#endif

/* --- Init --- */

/* Opens the display. GTK 3 wants the command line; GTK 4 does not take it. */
static inline gboolean _cr_gtk_init(int *argc, char ***argv) {
#if CR_GTK == 3
    return gtk_init_check(argc, argv);
#else
    (void)argc; (void)argv;
    return gtk_init_check();
#endif
}

static inline gboolean _cr_gtk_is_initialized(void) {
#if CR_GTK == 3
    return gdk_display_get_default() != NULL;
#else
    return gtk_is_initialized();
#endif
}

/* --- Containers --- */

/* Shows or hides a widget the program controls (an NSView). GTK 3 widgets start hidden and a container which gets a
   child shows it, which cannot tell a widget never shown from one the program hid: the hidden ones carry the mark
   "cr-hidden", and _cr_gtk_show_new leaves them alone. GTK 4 has no use for the mark. */
static inline void _cr_gtk_set_visible(GtkWidget *w, gboolean visible) {
#if CR_GTK == 3
    g_object_set_data(G_OBJECT(w), "cr-hidden", visible ? NULL : GINT_TO_POINTER(1));
#endif
    gtk_widget_set_visible(w, visible);
}

/* A widget which GTK 3 would leave hidden (a child just added, a notebook page and its tab label) is shown, unless the
   program hid it with _cr_gtk_set_visible. GTK 4 widgets are visible from the start, so nothing happens there and a
   widget the program hid stays hidden. */
static inline void _cr_gtk_show_new(GtkWidget *w) {
#if CR_GTK == 3
    if (!g_object_get_data(G_OBJECT(w), "cr-hidden")) gtk_widget_show(w);
#else
    (void)w;
#endif
}

#if CR_GTK == 3
/* A GTK 4 box gives extra room to the children which expand along its orientation (hexpand in a horizontal box,
   vexpand in a vertical one; a container that holds an expanding child expands too) and lets every child fill the room
   it gets. A GTK 3 box takes both from the packing, so the packing is derived from the child's expand flags the same
   way: expand = the child's computed expand along the orientation, fill = always (a child which does not expand gets
   exactly its natural size, as in GTK 4; its own halign/valign still place it inside its cell). GTK 3 also reads
   the computed expand again at every layout, so a hexpand set after the child was added still counts. */
static inline void _cr_gtk_box_pack(GtkWidget *box, GtkWidget *child) {
    GtkOrientation o = gtk_orientable_get_orientation(GTK_ORIENTABLE(box));
    gtk_box_pack_start(GTK_BOX(box), child, gtk_widget_compute_expand(child, o), TRUE, 0);
}
#endif

/* GTK 3 widgets start hidden: a child added here is shown, like in GTK 4 */
static inline void _cr_gtk_box_append(GtkWidget *box, GtkWidget *child) {
#if CR_GTK == 3
    _cr_gtk_box_pack(box, child);
    _cr_gtk_show_new(child);
#else
    gtk_box_append(GTK_BOX(box), child);
#endif
}

static inline void _cr_gtk_box_prepend(GtkWidget *box, GtkWidget *child) {
#if CR_GTK == 3
    _cr_gtk_box_pack(box, child);
    gtk_box_reorder_child(GTK_BOX(box), child, 0);
    _cr_gtk_show_new(child);
#else
    gtk_box_prepend(GTK_BOX(box), child);
#endif
}

static inline void _cr_gtk_box_remove(GtkWidget *box, GtkWidget *child) {
#if CR_GTK == 3
    gtk_container_remove(GTK_CONTAINER(box), child);
#else
    gtk_box_remove(GTK_BOX(box), child);
#endif
}

/* Sets the single child of a window, scrolled window or button (GTK 3: any GtkBin), dropping the one it had before.
   GTK 3 shows the child; a scrolled window wraps a child which cannot scroll in a viewport, as GTK 4 does. */
static inline void _cr_gtk_set_child(GtkWidget *parent, GtkWidget *child) {
#if CR_GTK == 3
    GtkWidget *old = gtk_bin_get_child(GTK_BIN(parent));
    if (old == child) return;
    if (old) gtk_container_remove(GTK_CONTAINER(parent), old);
    if (child) {
        gtk_container_add(GTK_CONTAINER(parent), child);
        _cr_gtk_show_new(child);
    }
#else
    if (GTK_IS_WINDOW(parent)) gtk_window_set_child(GTK_WINDOW(parent), child);
    else if (GTK_IS_SCROLLED_WINDOW(parent)) gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(parent), child);
    else if (GTK_IS_CHECK_BUTTON(parent)) gtk_check_button_set_child(GTK_CHECK_BUTTON(parent), child);
    else if (GTK_IS_BUTTON(parent)) gtk_button_set_child(GTK_BUTTON(parent), child);
    else if (GTK_IS_POPOVER(parent)) gtk_popover_set_child(GTK_POPOVER(parent), child);
    else g_warning("_cr_gtk_set_child: %s has no single child", G_OBJECT_TYPE_NAME(parent));
#endif
}

/* The single child of a window, button or check button, or NULL. A check button's child is its label (GTK 3: the
   label made by gtk_check_button_new_with_label). */
static inline GtkWidget *_cr_gtk_get_child(GtkWidget *parent) {
#if CR_GTK == 3
    return GTK_IS_BIN(parent) ? gtk_bin_get_child(GTK_BIN(parent)) : NULL;
#else
    if (GTK_IS_WINDOW(parent)) return gtk_window_get_child(GTK_WINDOW(parent));
    if (GTK_IS_CHECK_BUTTON(parent)) return gtk_check_button_get_child(GTK_CHECK_BUTTON(parent));
    if (GTK_IS_BUTTON(parent)) return gtk_button_get_child(GTK_BUTTON(parent));
    return NULL;
#endif
}

/* The first child of a box (or any widget which has children), or NULL. The widget is not referenced. */
static inline GtkWidget *_cr_gtk_first_child(GtkWidget *w) {
#if CR_GTK == 3
    GtkWidget *first = NULL;
    if (GTK_IS_CONTAINER(w)) {
        GList *children = gtk_container_get_children(GTK_CONTAINER(w));
        if (children) first = children->data;
        g_list_free(children);
    }
    return first;
#else
    return gtk_widget_get_first_child(w);
#endif
}

/* The sibling after w in its parent, or NULL. GTK 3 looks it up in the parent's list of children, so a loop over many
   children is quadratic: use it for the few children of a row or a segmented control. */
static inline GtkWidget *_cr_gtk_next_sibling(GtkWidget *w) {
#if CR_GTK == 3
    GtkWidget *parent = gtk_widget_get_parent(w);
    GtkWidget *next = NULL;
    if (parent && GTK_IS_CONTAINER(parent)) {
        GList *children = gtk_container_get_children(GTK_CONTAINER(parent));
        GList *l = g_list_find(children, w);
        if (l && l->next) next = l->next->data;
        g_list_free(children);
    }
    return next;
#else
    return gtk_widget_get_next_sibling(w);
#endif
}

/* The rows of a GtkListBox: the child of a row is the widget the program added */
static inline GtkWidget *_cr_gtk_list_row_child(GtkListBoxRow *row) {
#if CR_GTK == 3
    return gtk_bin_get_child(GTK_BIN(row));
#else
    return gtk_list_box_row_get_child(row);
#endif
}

/* Takes a widget out of the container it is in (a box, a view widget, a window...), the program keeps its own
   reference. GTK 4: gtk_widget_unparent; GTK 3: gtk_container_remove on its parent. */
static inline void _cr_gtk_unparent(GtkWidget *w) {
#if CR_GTK == 3
    GtkWidget *parent = gtk_widget_get_parent(w);
    if (parent && GTK_IS_CONTAINER(parent)) gtk_container_remove(GTK_CONTAINER(parent), w);
#else
    gtk_widget_unparent(w);
#endif
}

/* Calls fn for every child of a widget, including the ones a widget keeps for itself (GTK 4: the sibling list;
   GTK 3: gtk_container_forall). Widgets which cannot have children have none. fn may not add or remove children. */
typedef void (*_CRGtkChildFunc)(GtkWidget *child, gpointer data);

static inline void _cr_gtk_foreach_child(GtkWidget *w, _CRGtkChildFunc fn, gpointer data) {
#if CR_GTK == 3
    if (GTK_IS_CONTAINER(w)) gtk_container_forall(GTK_CONTAINER(w), (GtkCallback)fn, data);
#else
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        fn(c, data);
    }
#endif
}

/* --- Geometry --- */

/* The allocated size of a widget */
static inline int _cr_gtk_width(GtkWidget *w) {
#if CR_GTK == 3
    return gtk_widget_get_allocated_width(w);
#else
    return gtk_widget_get_width(w);
#endif
}

static inline int _cr_gtk_height(GtkWidget *w) {
#if CR_GTK == 3
    return gtk_widget_get_allocated_height(w);
#else
    return gtk_widget_get_height(w);
#endif
}

/* The minimum and natural size of a widget in one orientation; for_size is the size in the other orientation,
   or -1. Either result pointer may be NULL. */
static inline void _cr_gtk_measure(GtkWidget *w, GtkOrientation orientation, int for_size, int *minimum, int *natural) {
    int mn = 0, nat = 0;
#if CR_GTK == 3
    if (orientation == GTK_ORIENTATION_HORIZONTAL) {
        if (for_size < 0) gtk_widget_get_preferred_width(w, &mn, &nat);
        else gtk_widget_get_preferred_width_for_height(w, for_size, &mn, &nat);
    } else {
        if (for_size < 0) gtk_widget_get_preferred_height(w, &mn, &nat);
        else gtk_widget_get_preferred_height_for_width(w, for_size, &mn, &nat);
    }
#else
    gtk_widget_measure(w, orientation, for_size, &mn, &nat, NULL, NULL);
#endif
    if (minimum) *minimum = mn;
    if (natural) *natural = nat;
}

/* Like _cr_gtk_measure, and the baseline (-1: none) of the text for the minimum and natural size. GTK 3 knows
   baselines only for the vertical orientation. */
static inline void _cr_gtk_measure_baseline(GtkWidget *w, GtkOrientation orientation, int for_size, int *minimum, int *natural,
                                            int *min_baseline, int *nat_baseline) {
    int mn = 0, nat = 0, mb = -1, nb = -1;
#if CR_GTK == 3
    if (orientation == GTK_ORIENTATION_VERTICAL) {
        gtk_widget_get_preferred_height_and_baseline_for_width(w, for_size, &mn, &nat, &mb, &nb);
        if (nb < 0) {
            /* GTK 3 gives a baseline only to a widget whose vertical alignment is GTK_ALIGN_BASELINE, but these
               views are placed by their own layout, which must not change that alignment (it would shrink the
               widget to its natural height). The class function reports the baseline whatever the alignment is;
               the public function adds the top margin to it, and so does this. */
            int vmn = 0, vnat = 0, vmb = -1, vnb = -1;
            GtkWidgetClass *klass = GTK_WIDGET_GET_CLASS(w);
            if (klass->get_preferred_height_and_baseline_for_width) {
                klass->get_preferred_height_and_baseline_for_width(w, for_size, &vmn, &vnat, &vmb, &vnb);
                int top = gtk_widget_get_margin_top(w);
                if (vmb >= 0) mb = vmb + top;
                if (vnb >= 0) nb = vnb + top;
            }
        }
    } else {
        _cr_gtk_measure(w, orientation, for_size, &mn, &nat);
    }
#else
    gtk_widget_measure(w, orientation, for_size, &mn, &nat, &mb, &nb);
#endif
    if (minimum) *minimum = mn;
    if (natural) *natural = nat;
    if (min_baseline) *min_baseline = mb;
    if (nat_baseline) *nat_baseline = nb;
}

/* Gives a child of a view widget its place: x, y, width, height in the coordinates of the parent view widget (top left
   origin). Nothing happens for a child which is not visible (GTK 4: gtk_widget_should_layout). GTK 3 allocations are
   relative to the window of the parent widget, not to the parent, and a view widget has no window of its own: the
   position is moved by the allocation of the parent. */
static inline void _cr_gtk_allocate_child(GtkWidget *child, int x, int y, int width, int height) {
#if CR_GTK == 3
    if (!gtk_widget_get_visible(child)) return;
    GtkWidget *parent = gtk_widget_get_parent(child);
    GtkAllocation pa = { 0, 0, 0, 0 };
    if (parent) gtk_widget_get_allocation(parent, &pa);
    GtkAllocation alloc = { pa.x + x, pa.y + y, width, height };
    gtk_widget_size_allocate(child, &alloc);
#else
    if (!gtk_widget_should_layout(child)) return;
    GtkAllocation alloc = { x, y, width, height };
    gtk_widget_size_allocate(child, &alloc, -1);
#endif
}

/* The popup button widget: GtkDropDown (GTK 4) or GtkComboBox (GTK 3). */
static inline gboolean _cr_popup_list_is_widget(GtkWidget *w) {
#if CR_GTK == 3
    return w && GTK_IS_COMBO_BOX(w);
#else
    return w && GTK_IS_DROP_DOWN(w);
#endif
}

/* The first text baseline of a popup button of natural height nat_height, or -1. Neither a GtkDropDown nor a
   GtkComboBox (not its GtkToggleButton, GtkBox and GtkCellView either: measured on GTK 3.24) reports a baseline. The
   text is one line, centred in the button, so the baseline is the one of a layout of the widget's font, centred. */
static inline int _cr_popup_list_baseline(GtkWidget *w, int nat_height) {
    if (!_cr_popup_list_is_widget(w) || nat_height <= 0) return -1;
    PangoLayout *layout = gtk_widget_create_pango_layout(w, "x");
    int textH = 0;
    pango_layout_get_pixel_size(layout, NULL, &textH);
    int base = (nat_height - textH) / 2 + PANGO_PIXELS(pango_layout_get_baseline(layout));
    g_object_unref(layout);
    return base;
}

/* The point (x, y) of widget w in the coordinates of target (an ancestor or another widget of the same window).
   Returns FALSE and leaves the result alone when there is no such transformation. GTK 3 works with whole numbers. */
static inline gboolean _cr_gtk_translate_point(GtkWidget *w, GtkWidget *target, double x, double y, double *out_x, double *out_y) {
#if CR_GTK == 3
    int tx = 0, ty = 0;
    if (!gtk_widget_translate_coordinates(w, target, (int)x, (int)y, &tx, &ty)) return FALSE;
    *out_x = tx;
    *out_y = ty;
    return TRUE;
#else
    graphene_point_t src = GRAPHENE_POINT_INIT((float)x, (float)y);
    graphene_point_t dst;
    if (!gtk_widget_compute_point(w, target, &src, &dst)) return FALSE;
    *out_x = dst.x;
    *out_y = dst.y;
    return TRUE;
#endif
}

/* The bounds of a widget in the coordinates of target (an ancestor or another widget of the same window), whole
   numbers. Returns FALSE and leaves r alone when there is no such transformation. */
static inline gboolean _cr_gtk_bounds(GtkWidget *w, GtkWidget *target, GdkRectangle *r) {
#if CR_GTK == 3
    int x = 0, y = 0;
    if (!gtk_widget_translate_coordinates(w, target, 0, 0, &x, &y)) return FALSE;
    r->x = x;
    r->y = y;
    r->width = gtk_widget_get_allocated_width(w);
    r->height = gtk_widget_get_allocated_height(w);
    return TRUE;
#else
    graphene_rect_t b;
    if (!gtk_widget_compute_bounds(w, target, &b)) return FALSE;
    r->x = (int)b.origin.x;
    r->y = (int)b.origin.y;
    r->width = (int)b.size.width;
    r->height = (int)b.size.height;
    return TRUE;
#endif
}

/* Where the whole widget begins in its own coordinates: on GTK 4 these start inside the CSS padding and border of the
   widget, which are a part of the view (the result is 0 or negative then); on GTK 3 at the corner of the widget. */
static inline void _cr_gtk_origin(GtkWidget *w, double *x, double *y) {
    *x = 0;
    *y = 0;
#if CR_GTK == 4
    graphene_rect_t b;
    if (gtk_widget_compute_bounds(w, w, &b)) {
        *x = b.origin.x;
        *y = b.origin.y;
    }
#else
    (void)w;
#endif
}

/* --- CSS --- */

static inline void _cr_gtk_add_class(GtkWidget *w, const char *name) {
#if CR_GTK == 3
    gtk_style_context_add_class(gtk_widget_get_style_context(w), name);
#else
    gtk_widget_add_css_class(w, name);
#endif
}

static inline void _cr_gtk_remove_class(GtkWidget *w, const char *name) {
#if CR_GTK == 3
    gtk_style_context_remove_class(gtk_widget_get_style_context(w), name);
#else
    gtk_widget_remove_css_class(w, name);
#endif
}

static inline gboolean _cr_gtk_has_class(GtkWidget *w, const char *name) {
#if CR_GTK == 3
    return gtk_style_context_has_class(gtk_widget_get_style_context(w), name);
#else
    return gtk_widget_has_css_class(w, name);
#endif
}

/* How many CSS parsing errors the style sheets of the library had (CRApp.m): GTK only prints them as warnings, the
   tests check that it stays 0 */
extern int _cr_css_error_count;

static inline void _cr_gtk_css_error_cb(GtkCssProvider *provider, gpointer section, GError *error, gpointer user_data) {
    (void)provider; (void)section; (void)error; (void)user_data;
    _cr_css_error_count++;
}

static inline void _cr_gtk_css_load(GtkCssProvider *provider, const char *css) {
    g_signal_connect(provider, "parsing-error", G_CALLBACK(_cr_gtk_css_error_cb), NULL);
#if CR_GTK == 3
    gtk_css_provider_load_from_data(provider, css, -1, NULL);
#else
    gtk_css_provider_load_from_string(provider, css);
#endif
}

/* Makes a style sheet apply to the whole application */
static inline void _cr_gtk_css_install_screen(GtkCssProvider *provider, guint priority) {
#if CR_GTK == 3
    gtk_style_context_add_provider_for_screen(gdk_screen_get_default(), GTK_STYLE_PROVIDER(provider), priority);
#else
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(provider), priority);
#endif
}

/* --- Toplevel windows --- */

/* A new list of all toplevel windows (GtkWidget *), each with a reference of its own. Free it with
   _cr_gtk_toplevels_free, which drops the references, so windows closed while the caller walks the list stay valid. */
static inline GList *_cr_gtk_toplevels(void) {
#if CR_GTK == 3
    GList *list = gtk_window_list_toplevels(); /* a new list, the windows are not referenced */
    for (GList *l = list; l; l = l->next) g_object_ref(l->data);
    return list;
#else
    GListModel *tops = gtk_window_get_toplevels();
    GList *list = NULL;
    guint n = g_list_model_get_n_items(tops);
    for (guint i = 0; i < n; i++) list = g_list_prepend(list, g_list_model_get_item(tops, i));
    return g_list_reverse(list);
#endif
}

static inline void _cr_gtk_toplevels_free(GList *list) {
    g_list_free_full(list, g_object_unref);
}

/* The window a widget is in, or NULL when it is not in one (GTK 4 gtk_widget_get_root; GTK 3 gtk_widget_get_toplevel
   gives the widget itself then) */
static inline GtkWidget *_cr_gtk_toplevel(GtkWidget *w) {
#if CR_GTK == 3
    GtkWidget *top = gtk_widget_get_toplevel(w);
    return GTK_IS_WINDOW(top) ? top : NULL;
#else
    return GTK_WIDGET(gtk_widget_get_root(w));
#endif
}

/* The widget of a window which has the keyboard focus, or NULL */
static inline GtkWidget *_cr_gtk_focus(GtkWidget *window) {
#if CR_GTK == 3
    return window ? gtk_window_get_focus(GTK_WINDOW(window)) : NULL;
#else
    return gtk_root_get_focus(GTK_ROOT(window));
#endif
}

/* Whether the keyboard focus of the window is the widget or one of its descendants (GTK 4: the focus-within state,
   which GTK 3 does not have) */
static inline gboolean _cr_gtk_focus_within(GtkWidget *w) {
#if CR_GTK == 3
    GtkWidget *top = gtk_widget_get_toplevel(w);
    GtkWidget *focus = GTK_IS_WINDOW(top) ? gtk_window_get_focus(GTK_WINDOW(top)) : NULL;
    return focus && (focus == w || gtk_widget_is_ancestor(focus, w));
#else
    return (gtk_widget_get_state_flags(w) & GTK_STATE_FLAG_FOCUS_WITHIN) != 0;
#endif
}

/* Whether a widget can take the keyboard focus by a click or by Tab */
static inline void _cr_gtk_set_focusable(GtkWidget *w, gboolean focusable) {
#if CR_GTK == 3
    gtk_widget_set_can_focus(w, focusable);
#else
    gtk_widget_set_focusable(w, focusable);
#endif
}

static inline gboolean _cr_gtk_is_focusable(GtkWidget *w) {
#if CR_GTK == 3
    return gtk_widget_get_can_focus(w);
#else
    return gtk_widget_get_focusable(w);
#endif
}

/* Whether a widget takes part in picking by the pointer. GTK 3 has no such switch for a widget: one which has a window
   of its own always takes the pointer. The text fields of tables do without it (CRTextField.m,
   _cr_entry_set_delegate_interactive sets the windows of an entry to pass-through), so this stays a no-op there. */
static inline void _cr_gtk_set_can_target(GtkWidget *w, gboolean can_target) {
#if CR_GTK == 3
    (void)w; (void)can_target;
#else
    gtk_widget_set_can_target(w, can_target);
#endif
}

/* --- Window life cycle --- */

static inline GtkWidget *_cr_gtk_window_new(void) {
#if CR_GTK == 3
    return gtk_window_new(GTK_WINDOW_TOPLEVEL);
#else
    return gtk_window_new();
#endif
}

#if CR_GTK == 3
/* Asks for a dialog without the buttons to minimize and maximize it: minimized, it would leave its parent blocked by a
   window which is not to be seen. A window manager may ignore this (openbox shows the buttons all the same). */
static inline void _cr_gtk_dialog_realize_cb(GtkWidget *window, gpointer data) {
    (void)data;
    GdkWindow *gdkWindow = gtk_widget_get_window(window);
    int functions = GDK_FUNC_MOVE | GDK_FUNC_RESIZE;
    if (gtk_window_get_deletable(GTK_WINDOW(window))) functions |= GDK_FUNC_CLOSE; /* (GTK's own hint is replaced here) */
    gdk_window_set_functions(gdkWindow, (GdkWMFunction)functions);
    gdk_window_set_decorations(gdkWindow, (GdkWMDecoration)(GDK_DECOR_BORDER | GDK_DECOR_RESIZEH | GDK_DECOR_TITLE |
                                                            GDK_DECOR_MENU));
}
#endif

/* Tells the window manager that a window (not shown yet) is a dialog of the one it is transient for, so that it gets the
   place and the buttons of a dialog; or that it is a normal window again. The place is asked for once, when the window is
   shown: a window manager which arranges windows itself is free to choose another. GTK 4 has no such calls, there the
   modal hint of the window makes it a dialog on X11. */
static inline void _cr_gtk_window_set_dialog(GtkWidget *window, gboolean dialog) {
#if CR_GTK == 3
    GdkWindowTypeHint hint = dialog ? GDK_WINDOW_TYPE_HINT_DIALOG : GDK_WINDOW_TYPE_HINT_NORMAL;
    gtk_window_set_type_hint(GTK_WINDOW(window), hint);
    /* GTK passes the hint on when it realizes the window, or while it is mapped, but not in between */
    GdkWindow *gdkWindow = gtk_widget_get_window(window);
    if (gdkWindow) gdk_window_set_type_hint(gdkWindow, hint);
    g_signal_handlers_disconnect_by_func(window, (gpointer)_cr_gtk_dialog_realize_cb, NULL);
    if (dialog) {
        g_signal_connect(window, "realize", G_CALLBACK(_cr_gtk_dialog_realize_cb), NULL);
        if (gdkWindow) _cr_gtk_dialog_realize_cb(window, NULL);
    } else if (gdkWindow) {
        /* (with GDK_FUNC_ALL the others are those which are left out) */
        int functions = GDK_FUNC_ALL | (gtk_window_get_deletable(GTK_WINDOW(window)) ? 0 : GDK_FUNC_CLOSE);
        gdk_window_set_functions(gdkWindow, (GdkWMFunction)functions);
        gdk_window_set_decorations(gdkWindow, GDK_DECOR_ALL);
    }
    gtk_window_set_position(GTK_WINDOW(window), dialog ? GTK_WIN_POS_CENTER_ON_PARENT : GTK_WIN_POS_NONE);
#else
    (void)window; (void)dialog;
#endif
}

static inline void _cr_gtk_window_destroy(GtkWidget *window) {
#if CR_GTK == 3
    gtk_widget_destroy(window);
#else
    gtk_window_destroy(GTK_WINDOW(window));
#endif
}

/* The widget which Return activates */
static inline void _cr_gtk_window_set_default(GtkWidget *window, GtkWidget *def) {
#if CR_GTK == 3
    /* a GTK 3 widget has to be allowed to be the default one */
    if (def) gtk_widget_set_can_default(def, TRUE);
    gtk_window_set_default(GTK_WINDOW(window), def);
#else
    gtk_window_set_default_widget(GTK_WINDOW(window), def);
#endif
}

/* Iconifies the window (whether it happens is up to the window manager) */
static inline void _cr_gtk_window_minimize(GtkWidget *window) {
#if CR_GTK == 3
    gtk_window_iconify(GTK_WINDOW(window));
#else
    gtk_window_minimize(GTK_WINDOW(window));
#endif
}

/* The size the window should have: before it is shown, its default size; when it is shown already, GTK 4 follows the
   default size, GTK 3 needs gtk_window_resize() (the default size of a shown window does nothing there). */
static inline void _cr_gtk_window_set_size(GtkWidget *window, int width, int height) {
    gtk_window_set_default_size(GTK_WINDOW(window), width, height);
#if CR_GTK == 3
    if (gtk_widget_get_realized(window)) gtk_window_resize(GTK_WINDOW(window), width, height);
#endif
}

static inline gboolean _cr_gtk_window_is_fullscreen(GtkWidget *window) {
#if CR_GTK == 3
    GdkWindow *gdk = gtk_widget_get_window(window);
    return gdk && (gdk_window_get_state(gdk) & GDK_WINDOW_STATE_FULLSCREEN) != 0;
#else
    return gtk_window_is_fullscreen(GTK_WINDOW(window));
#endif
}

/* The window manager's or the program's request to close a window (GTK 4 close-request, GTK 3 delete-event): fn
   returns TRUE to keep the window open, as in both. */
typedef gboolean (*_CRGtkCloseFunc)(GtkWindow *window, gpointer data);

#if CR_GTK == 3
typedef struct {
    _CRGtkCloseFunc fn;
    gpointer data;
} _CRGtkCloseAdapter;

static inline gboolean _cr_gtk_delete_event_cb(GtkWidget *window, GdkEvent *event, gpointer user_data) {
    (void)event;
    _CRGtkCloseAdapter *adapter = user_data;
    return adapter->fn(GTK_WINDOW(window), adapter->data);
}

static inline void _cr_gtk_close_adapter_free(gpointer data, GClosure *closure) {
    (void)closure;
    g_free(data);
}
#endif

static inline void _cr_gtk_window_connect_close(GtkWidget *window, _CRGtkCloseFunc fn, gpointer data) {
#if CR_GTK == 3
    _CRGtkCloseAdapter *adapter = g_new(_CRGtkCloseAdapter, 1);
    adapter->fn = fn;
    adapter->data = data;
    g_signal_connect_data(window, "delete-event", G_CALLBACK(_cr_gtk_delete_event_cb), adapter,
                          _cr_gtk_close_adapter_free, 0);
#else
    g_signal_connect(window, "close-request", G_CALLBACK(fn), data);
#endif
}

/* --- Event controllers --- */

/* The controllers below are created for a widget and owned by it from then on (GTK 4: gtk_widget_add_controller).
   A GTK 3 controller made with its widget belongs to the caller and is finalized when the last reference goes, so
   the widget keeps it. Connect the signals on the returned object. */
#if CR_GTK == 3
static inline void _cr_gtk_pointer_array_unref(gpointer array) {
    g_ptr_array_unref(array);
}

static inline void _cr_gtk_keep_controller(GtkWidget *w, gpointer controller) {
    GPtrArray *list = g_object_get_data(G_OBJECT(w), "cr-gtk3-controllers");
    if (!list) {
        list = g_ptr_array_new_with_free_func(g_object_unref);
        g_object_set_data_full(G_OBJECT(w), "cr-gtk3-controllers", list, _cr_gtk_pointer_array_unref);
    }
    g_ptr_array_add(list, controller);
}
#endif

/* A key controller; signals key-pressed, key-released. On GTK 3 a capture phase controller only works on a toplevel. */
static inline GtkEventController *_cr_gtk_add_key(GtkWidget *w, GtkPropagationPhase phase) {
#if CR_GTK == 3
    GtkEventController *c = gtk_event_controller_key_new(w);
    gtk_event_controller_set_propagation_phase(c, phase);
    _cr_gtk_keep_controller(w, c);
#else
    GtkEventController *c = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(c, phase);
    gtk_widget_add_controller(w, c);
#endif
    return c;
}

/* A click gesture for one button (0: any); signals pressed, released */
static inline GtkGesture *_cr_gtk_add_click(GtkWidget *w, guint button, GtkPropagationPhase phase) {
#if CR_GTK == 3
    GtkGesture *g = gtk_gesture_multi_press_new(w);
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(g), button);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(g), phase);
    _cr_gtk_keep_controller(w, g);
#else
    GtkGesture *g = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(g), button);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(g), phase);
    gtk_widget_add_controller(w, GTK_EVENT_CONTROLLER(g));
#endif
    return g;
}

/* A scroll controller; signal scroll (dx, dy). On GTK 3 a capture phase controller only works on a toplevel (the input
   router of the window, gtk3/CRInput.m, is the one there), and it uses the event up: what no view took is passed on
   again to the widgets by the router. */
static inline GtkEventController *_cr_gtk_add_scroll(GtkWidget *w, GtkEventControllerScrollFlags flags, GtkPropagationPhase phase) {
#if CR_GTK == 3
    GtkEventController *c = gtk_event_controller_scroll_new(w, flags);
    gtk_event_controller_set_propagation_phase(c, phase);
    _cr_gtk_keep_controller(w, c);
#else
    GtkEventController *c = gtk_event_controller_scroll_new(flags);
    gtk_event_controller_set_propagation_phase(c, phase);
    gtk_widget_add_controller(w, c);
#endif
    return c;
}

/* Disconnects every signal handler with this user data from the controllers of a widget (the widget's own handlers
   are the caller's business) */
static inline void _cr_gtk_disconnect_controllers(GtkWidget *w, gpointer data) {
#if CR_GTK == 3
    GPtrArray *list = g_object_get_data(G_OBJECT(w), "cr-gtk3-controllers");
    if (list) {
        for (guint i = 0; i < list->len; i++) g_signal_handlers_disconnect_by_data(list->pdata[i], data);
    }
#else
    GListModel *ctrls = gtk_widget_observe_controllers(w);
    if (ctrls) {
        guint n = g_list_model_get_n_items(ctrls);
        for (guint i = 0; i < n; i++) {
            gpointer c = g_list_model_get_item(ctrls, i);
            if (c) {
                g_signal_handlers_disconnect_by_data(c, data);
                g_object_unref(c);
            }
        }
        g_object_unref(ctrls);
    }
#endif
}

/* --- Popovers --- */

/* A popover which is not attached yet; _cr_gtk_popover_attach points it at a widget. */
static inline GtkWidget *_cr_gtk_popover_new(void) {
#if CR_GTK == 3
    return gtk_popover_new(NULL);
#else
    return gtk_popover_new();
#endif
}

/* The popover belongs to the widget and is placed relative to it (GTK 4: its parent; GTK 3: relative_to, while the
   parent of a GTK 3 popover is the window) */
static inline void _cr_gtk_popover_attach(GtkWidget *popover, GtkWidget *widget) {
#if CR_GTK == 3
    gtk_popover_set_relative_to(GTK_POPOVER(popover), widget);
#else
    gtk_widget_set_parent(popover, widget);
#endif
}

static inline GtkWidget *_cr_gtk_popover_relative_to(GtkWidget *popover) {
#if CR_GTK == 3
    return gtk_popover_get_relative_to(GTK_POPOVER(popover));
#else
    return gtk_widget_get_parent(popover);
#endif
}

/* A modal popover closes on a click outside or Escape (GTK 4 calls this autohide) */
static inline void _cr_gtk_popover_set_modal(GtkWidget *popover, gboolean modal) {
#if CR_GTK == 3
    gtk_popover_set_modal(GTK_POPOVER(popover), modal);
#else
    gtk_popover_set_autohide(GTK_POPOVER(popover), modal);
#endif
}

/* Takes an attached popover off its widget and drops it. A child it still has is let go (GTK 3 would destroy it
   with the popover; GTK 4 only drops the popover's reference), so its owner can use it again. */
static inline void _cr_gtk_popover_destroy(GtkWidget *popover) {
#if CR_GTK == 3
    GtkWidget *child = gtk_bin_get_child(GTK_BIN(popover));
    if (child) gtk_container_remove(GTK_CONTAINER(popover), child);
    gtk_widget_destroy(popover);
#else
    gtk_widget_unparent(popover);
#endif
}

/* --- Images, labels, scrolled windows --- */

/* An icon of the theme at a size in pixels */
static inline GtkWidget *_cr_gtk_image_new_icon(const char *name, int pixel_size) {
#if CR_GTK == 3
    GtkWidget *image = gtk_image_new_from_icon_name(name, GTK_ICON_SIZE_DIALOG);
#else
    GtkWidget *image = gtk_image_new_from_icon_name(name);
#endif
    gtk_image_set_pixel_size(GTK_IMAGE(image), pixel_size);
    return image;
}

/* A picture from premultiplied BGRA pixels (a cairo ARGB32 image), `stride` bytes per row. The widget keeps the bytes
   alive. GTK 4 shows it as an icon of 16 points unless the caller sets a size (gtk_image_set_pixel_size); a GTK 3 image
   from a surface does not scale by itself, so fit_size (0: none) makes the longer side that many pixels there. */
static inline GtkWidget *_cr_gtk_image_new_from_bgra(GBytes *bytes, int width, int height, gsize stride, int fit_size) {
#if CR_GTK == 3
    cairo_surface_t *surface = cairo_image_surface_create_for_data((unsigned char *)g_bytes_get_data(bytes, NULL),
                                                                   CAIRO_FORMAT_ARGB32, width, height, (int)stride);
    static const cairo_user_data_key_t bytes_key;
    cairo_surface_set_user_data(surface, &bytes_key, g_bytes_ref(bytes), (cairo_destroy_func_t)g_bytes_unref);
    int longer = width > height ? width : height;
    if (fit_size > 0 && longer > 0) {
        double scale = (double)longer / (double)fit_size;
        cairo_surface_set_device_scale(surface, scale, scale);
    }
    GtkWidget *image = gtk_image_new_from_surface(surface);
    cairo_surface_destroy(surface);
    return image;
#else
    (void)fit_size;
    GdkTexture *texture = gdk_memory_texture_new(width, height, GDK_MEMORY_B8G8R8A8_PREMULTIPLIED, bytes, stride);
    GtkWidget *image = gtk_image_new_from_paintable(GDK_PAINTABLE(texture));
    g_object_unref(texture);
    return image;
#endif
}

/* Wrapping on or off; mode is how a line breaks (GTK 4 set_wrap + set_wrap_mode, GTK 3 set_line_wrap(_mode)) */
static inline void _cr_gtk_label_set_wrap(GtkWidget *label, gboolean wrap, PangoWrapMode mode) {
#if CR_GTK == 3
    gtk_label_set_line_wrap(GTK_LABEL(label), wrap);
    gtk_label_set_line_wrap_mode(GTK_LABEL(label), mode);
#else
    gtk_label_set_wrap(GTK_LABEL(label), wrap);
    gtk_label_set_wrap_mode(GTK_LABEL(label), mode);
#endif
}

/* Where Pango leaves out the text which does not fit for an NSLineBreakMode (the values of AppKit's enum: 3 head, 4 tail,
   5 middle); the other modes cut it at the edge */
static inline PangoEllipsizeMode _cr_ellipsize_for_line_break_mode(unsigned long mode) {
    switch (mode) {
    case 3: return PANGO_ELLIPSIZE_START;
    case 4: return PANGO_ELLIPSIZE_END;
    case 5: return PANGO_ELLIPSIZE_MIDDLE;
    default: return PANGO_ELLIPSIZE_NONE;
    }
}

/* The label inside a button (a text button's child; the label of a button with an icon is in its box), or NULL */
static inline GtkWidget *_cr_gtk_button_label(GtkWidget *button) {
    GtkWidget *child = _cr_gtk_get_child(button);
    if (!child) return NULL;
    if (GTK_IS_LABEL(child)) return child;
    for (GtkWidget *c = _cr_gtk_first_child(child); c; c = _cr_gtk_next_sibling(c)) {
        if (GTK_IS_LABEL(c)) return c;
    }
    return NULL;
}

/* The title of a button which does not fit ends with an ellipsis, as AppKit's does (the label is the button's child, which
   the toolkit makes again each time the title is set) */
static inline void _cr_gtk_button_ellipsize(GtkWidget *button) {
    GtkWidget *label = _cr_gtk_button_label(button);
    if (label) gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
}

static inline GtkWidget *_cr_gtk_scrolled_new(void) {
#if CR_GTK == 3
    return gtk_scrolled_window_new(NULL, NULL);
#else
    return gtk_scrolled_window_new();
#endif
}

/* A frame around the content of a scrolled window, or none */
static inline void _cr_gtk_scrolled_set_frame(GtkWidget *scrolled, gboolean frame) {
#if CR_GTK == 3
    gtk_scrolled_window_set_shadow_type(GTK_SCROLLED_WINDOW(scrolled), frame ? GTK_SHADOW_IN : GTK_SHADOW_NONE);
#else
    gtk_scrolled_window_set_has_frame(GTK_SCROLLED_WINDOW(scrolled), frame);
#endif
}

/* --- Buttons --- */

/* A button with or without its frame (GTK 3: normal or no relief) */
static inline void _cr_gtk_button_set_framed(GtkWidget *button, gboolean framed) {
#if CR_GTK == 3
    gtk_button_set_relief(GTK_BUTTON(button), framed ? GTK_RELIEF_NORMAL : GTK_RELIEF_NONE);
#else
    gtk_button_set_has_frame(GTK_BUTTON(button), framed);
#endif
}

/* Makes toggle buttons a group of which one is active (GTK 4). GTK 3 toggle buttons have no group: there the
   program keeps one active itself (the segmented control does). */
static inline void _cr_gtk_toggle_set_group(GtkWidget *toggle, GtkWidget *leader) {
#if CR_GTK == 3
    (void)toggle; (void)leader;
#else
    gtk_toggle_button_set_group(GTK_TOGGLE_BUTTON(toggle), GTK_TOGGLE_BUTTON(leader));
#endif
}

/* Opens an address (a web page, a file) in the program the desktop has for it; the window is the one the request
   comes from, or NULL. Returns at once, the result is not reported. */
static inline void _cr_gtk_open_uri(GtkWidget *window, const char *uri) {
#if CR_GTK == 3
    gtk_show_uri_on_window(window ? GTK_WINDOW(window) : NULL, uri, GDK_CURRENT_TIME, NULL);
#else
    GtkUriLauncher *launcher = gtk_uri_launcher_new(uri);
    gtk_uri_launcher_launch(launcher, window ? GTK_WINDOW(window) : NULL, NULL, NULL, NULL);
    g_object_unref(launcher);
#endif
}

/* What assistive technology calls the widget */
static inline void _cr_gtk_set_accessible_name(GtkWidget *widget, const char *name) {
#if CR_GTK == 3
    atk_object_set_name(gtk_widget_get_accessible(widget), name);
#else
    gtk_accessible_update_property(GTK_ACCESSIBLE(widget), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
#endif
}

/* Check boxes and radio buttons (GTK 3: toggle buttons) */
static inline gboolean _cr_gtk_check_get_active(GtkWidget *check) {
#if CR_GTK == 3
    return gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(check));
#else
    return gtk_check_button_get_active(GTK_CHECK_BUTTON(check));
#endif
}

static inline void _cr_gtk_check_set_active(GtkWidget *check, gboolean active) {
#if CR_GTK == 3
    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(check), active);
#else
    gtk_check_button_set_active(GTK_CHECK_BUTTON(check), active);
#endif
}

/* Radio buttons which are exclusive in a group (the buttons of one superview which have the same action and target).
   GTK 4: check buttons which are in a group (also what gives them the round look); none selected is possible.
   GTK 3: GtkRadioButton, whose group always has exactly one active button, and a new one is active alone. "None
   selected" needs one more button in the group which nobody sees (not shown, in no container): each radio button holds
   a reference to the one of the group it is in, the group keeps it as long as one of them is there, and it is the
   active one when no real button is. Nothing of that shows to the caller. */
#if CR_GTK == 3
/* The button of the group of radio which stands for "none selected" */
static inline GtkWidget *_cr_gtk_radio_none_of_group(GtkWidget *radio) {
    for (GSList *l = gtk_radio_button_get_group(GTK_RADIO_BUTTON(radio)); l; l = l->next) {
        if (g_object_get_data(G_OBJECT(l->data), "cr-radio-none")) return GTK_WIDGET(l->data);
    }
    return NULL;
}

/* radio alone in a group: with a new "none" button, which is active */
static inline void _cr_gtk_radio_own_group(GtkWidget *radio) {
    GtkWidget *none = g_object_ref_sink(gtk_radio_button_new(NULL));
    g_object_set_data(G_OBJECT(none), "cr-radio-none", GINT_TO_POINTER(1));
    gtk_radio_button_join_group(GTK_RADIO_BUTTON(radio), NULL);
    gtk_radio_button_join_group(GTK_RADIO_BUTTON(radio), GTK_RADIO_BUTTON(none)); /* the radio button is off now */
    g_object_set_data_full(G_OBJECT(radio), "cr-radio-none-ref", none, g_object_unref);
}

static inline GtkWidget *_cr_gtk_radio_new(void) {
    GtkWidget *radio = gtk_radio_button_new(NULL);
    _cr_gtk_radio_own_group(radio);
    return radio;
}

static inline void _cr_gtk_radio_set_active(GtkWidget *radio, gboolean active) {
    if (active) {
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(radio), TRUE);
    } else if (gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(radio))) {
        GtkWidget *none = _cr_gtk_radio_none_of_group(radio);
        if (none) gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(none), TRUE);
    }
}

/* Puts the radio button in the group of leader, or (NULL) back in a group of its own. The state it had stays. */
static inline void _cr_gtk_radio_join(GtkWidget *radio, GtkWidget *leader) {
    gboolean was = gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(radio));
    if (leader && g_slist_find(gtk_radio_button_get_group(GTK_RADIO_BUTTON(leader)), radio)) return; /* already there */
    if (leader) {
        GtkWidget *none = _cr_gtk_radio_none_of_group(leader);
        gtk_radio_button_join_group(GTK_RADIO_BUTTON(radio), GTK_RADIO_BUTTON(leader));
        if (none) g_object_set_data_full(G_OBJECT(radio), "cr-radio-none-ref", g_object_ref(none), g_object_unref);
    } else {
        _cr_gtk_radio_own_group(radio);
    }
    if (was) gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(radio), TRUE);
}
#else
static inline GtkWidget *_cr_gtk_radio_new(void) {
    return gtk_check_button_new();
}

static inline void _cr_gtk_radio_set_active(GtkWidget *radio, gboolean active) {
    gtk_check_button_set_active(GTK_CHECK_BUTTON(radio), active);
}

static inline void _cr_gtk_radio_join(GtkWidget *radio, GtkWidget *leader) {
    gtk_check_button_set_group(GTK_CHECK_BUTTON(radio), leader ? GTK_CHECK_BUTTON(leader) : NULL);
}
#endif

/* --- Pointer, clipboard, clipping --- */

/* The modifier keys and mouse buttons of a device of the default seat (GTK 3: the keymap for the keyboard, the
   pointer's state on the root window for a pointer) */
static inline GdkModifierType _cr_gtk_device_modifier_state(GdkDevice *device) {
#if CR_GTK == 3
    GdkDisplay *display = gdk_device_get_display(device);
    if (gdk_device_get_source(device) == GDK_SOURCE_KEYBOARD) {
        return (GdkModifierType)gdk_keymap_get_modifier_state(gdk_keymap_get_for_display(display));
    }
    GdkModifierType mask = (GdkModifierType)0;
    gdk_device_get_state(device, gdk_screen_get_root_window(gdk_display_get_default_screen(display)), NULL, &mask);
    return mask;
#else
    return gdk_device_get_modifier_state(device);
#endif
}

/* The pointer in the coordinates of the toplevel window widget (the space of its widgets' allocations); FALSE if it is
   not known (no window yet, no pointer device). The point may lie outside the window. */
static inline gboolean _cr_gtk_pointer_in_toplevel(GtkWidget *toplevel, double *x, double *y) {
    GdkDisplay *display = gtk_widget_get_display(toplevel);
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    GdkDevice *pointer = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (!pointer) return FALSE;
#if CR_GTK == 3
    GdkWindow *gw = gtk_widget_get_window(toplevel);
    if (!gw) return FALSE;
    int ix = 0, iy = 0;
    gdk_window_get_device_position(gw, pointer, &ix, &iy, NULL);
    *x = ix;
    *y = iy;
#else
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(toplevel));
    if (!surface) return FALSE;
    double sx = 0, sy = 0, ox = 0, oy = 0;
    gdk_surface_get_device_position(surface, pointer, &sx, &sy, NULL);
    gtk_native_get_surface_transform(GTK_NATIVE(toplevel), &ox, &oy);
    *x = sx - ox;
    *y = sy - oy;
#endif
    return TRUE;
}

#if CR_GTK == 3
static inline gboolean _cr_gtk_is_wayland(GtkWidget *widget) {
    return strcmp(G_OBJECT_TYPE_NAME(gtk_widget_get_display(widget)), "GdkWaylandDisplay") == 0;
}

/* On Wayland GDK tells only one window that the focus has gone: the menu, when one was open. The window under it is
   active for GTK from then on, but no longer focused for the system. */
static inline gboolean _cr_gtk_window_missed_focus_out(GtkWidget *window) {
    GdkWindow *gdk = gtk_widget_get_window(window);
    return gdk && gtk_window_is_active(GTK_WINDOW(window)) && _cr_gtk_is_wayland(window)
        && !(gdk_window_get_state(gdk) & GDK_WINDOW_STATE_FOCUSED);
}
#endif

/* The pointer on the screen (root coordinates, Y down, the top left of the screen is the origin). GTK 4 does not tell a
   client where the pointer is on the screen (Wayland has no such thing, GTK 3 gives the place in the window there), so
   there it is FALSE. */
static inline gboolean _cr_gtk_pointer_on_screen(double *x, double *y) {
#if CR_GTK == 3
    GdkDisplay *display = gdk_display_get_default();
    if (display && strcmp(G_OBJECT_TYPE_NAME(display), "GdkWaylandDisplay") == 0) return FALSE;
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    GdkDevice *pointer = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (!pointer) return FALSE;
    int ix = 0, iy = 0;
    gdk_device_get_position(pointer, NULL, &ix, &iy);
    *x = ix;
    *y = iy;
    return TRUE;
#else
    (void)x; (void)y;
    return FALSE;
#endif
}

/* The pointer shape which a widget asked for with _cr_gtk_set_cursor, or that of the nearest ancestor which did; NULL if
   none did (the name is kept on the widget on both backends) */
static inline const char *_cr_gtk_requested_cursor_name(GtkWidget *w) {
    for (; w; w = gtk_widget_get_parent(w)) {
        const char *name = (const char *)g_object_get_data(G_OBJECT(w), "cr-cursor-name");
        if (name) return name;
    }
    return NULL;
}

/* The pointer shape while it is over the widget; NULL for the one of the parent. A GTK 3 view has no window of its
   own to set a cursor on, so the name is only kept on the widget ("cr-cursor-name"); the input router of the toplevel
   (gtk3/CRInput.m) sets it on the toplevel's window while the pointer is over the view. */
static inline void _cr_gtk_set_cursor(GtkWidget *w, const char *name) {
    g_object_set_data_full(G_OBJECT(w), "cr-cursor-name", g_strdup(name), g_free);
#if CR_GTK == 4
    gtk_widget_set_cursor_from_name(w, name);
#endif
}

/* The cursor of the views (cursor rects, -[NSCursor set]) on top of what the widgets asked for: GTK 4 puts it on the
   widget, name NULL gives the widget its own again. GTK 3 has the router set it on the toplevel's window. */
static inline void _cr_gtk_set_cursor_override(GtkWidget *w, const char *name) {
#if CR_GTK == 4
    const char *own = (const char *)g_object_get_data(G_OBJECT(w), "cr-cursor-name");
    gtk_widget_set_cursor_from_name(w, name ? name : own);
#else
    (void)w; (void)name;
#endif
}

/* The widget cuts off what it or its children draw outside its allocation. GTK 3 has nothing for that: the widget of a
   view looks for the mark when it draws (gtk3/CRViewWidget.m). */
#define CR_GTK_CLIPS_KEY "cr-clips"
static inline void _cr_gtk_set_clip_to_allocation(GtkWidget *w) {
#if CR_GTK == 3
    g_object_set_data(G_OBJECT(w), CR_GTK_CLIPS_KEY, w);
#else
    gtk_widget_set_overflow(w, GTK_OVERFLOW_HIDDEN);
#endif
}

/* --- Text entries --- */

/* The text of an entry (GtkEntry, and in GTK 3 its subclasses; GTK 4 any GtkEditable). The string belongs to the widget. */
static inline const char *_cr_gtk_editable_get_text(GtkWidget *w) {
#if CR_GTK == 3
    return gtk_entry_get_text(GTK_ENTRY(w));
#else
    return gtk_editable_get_text(GTK_EDITABLE(w));
#endif
}

static inline void _cr_gtk_editable_set_text(GtkWidget *w, const char *text) {
#if CR_GTK == 3
    gtk_entry_set_text(GTK_ENTRY(w), text);
#else
    gtk_editable_set_text(GTK_EDITABLE(w), text);
#endif
}

static inline void _cr_gtk_editable_set_width_chars(GtkWidget *w, int n) {
#if CR_GTK == 3
    gtk_entry_set_width_chars(GTK_ENTRY(w), n);
#else
    gtk_editable_set_width_chars(GTK_EDITABLE(w), n);
#endif
}

static inline void _cr_gtk_editable_set_max_width_chars(GtkWidget *w, int n) {
#if CR_GTK == 3
    gtk_entry_set_max_width_chars(GTK_ENTRY(w), n);
#else
    gtk_editable_set_max_width_chars(GTK_EDITABLE(w), n);
#endif
}

/* Horizontal alignment of the text: 0 left, 0.5 centre, 1 right */
static inline void _cr_gtk_editable_set_alignment(GtkWidget *w, float xalign) {
#if CR_GTK == 3
    gtk_entry_set_alignment(GTK_ENTRY(w), xalign);
#else
    gtk_editable_set_alignment(GTK_EDITABLE(w), xalign);
#endif
}

/* The widget which shows the text and gets the focus (GTK 4: the GtkText inside a GtkEntry; GTK 3: the entry itself) */
static inline GtkWidget *_cr_gtk_editable_text_widget(GtkWidget *w) {
#if CR_GTK == 3
    return w;
#else
    GtkEditable *delegate = gtk_editable_get_delegate(GTK_EDITABLE(w));
    return delegate ? GTK_WIDGET(delegate) : w;
#endif
}

/* --- Edit actions (the Edit menu) on text entries and text views --- */

/* The widget which an edit action works on: the text widget of an entry (a GtkEditable), or a GtkTextView; NULL for
   anything else (a label) */
static inline GtkWidget *_cr_gtk_edit_target(GtkWidget *w) {
    if (!w) return NULL;
    if (GTK_IS_TEXT_VIEW(w)) return w;
    if (GTK_IS_EDITABLE(w)) return _cr_gtk_editable_text_widget(w);
    return NULL;
}

static inline gboolean _cr_gtk_edit_is_editable(GtkWidget *target) {
    if (GTK_IS_TEXT_VIEW(target)) return gtk_text_view_get_editable(GTK_TEXT_VIEW(target));
    return gtk_editable_get_editable(GTK_EDITABLE(target));
}

static inline gboolean _cr_gtk_edit_has_selection(GtkWidget *target) {
    if (GTK_IS_TEXT_VIEW(target)) {
        return gtk_text_buffer_get_has_selection(gtk_text_view_get_buffer(GTK_TEXT_VIEW(target)));
    }
    return gtk_editable_get_selection_bounds(GTK_EDITABLE(target), NULL, NULL);
}

static inline gboolean _cr_gtk_edit_has_text(GtkWidget *target) {
    if (GTK_IS_TEXT_VIEW(target)) {
        return gtk_text_buffer_get_char_count(gtk_text_view_get_buffer(GTK_TEXT_VIEW(target))) > 0;
    }
    char *text = gtk_editable_get_chars(GTK_EDITABLE(target), 0, -1);
    gboolean has = text && text[0];
    g_free(text);
    return has;
}

/* The clipboard of the Edit menu holds text (GTK 3 asks its owner, which can take a main loop round) */
static inline gboolean _cr_gtk_clipboard_has_text(void) {
    GdkDisplay *disp = gdk_display_get_default();
    if (!disp) return FALSE;
#if CR_GTK == 3
    GtkClipboard *clip = gtk_clipboard_get_default(disp);
    return clip && gtk_clipboard_wait_is_text_available(clip);
#else
    GdkClipboard *clip = gdk_display_get_clipboard(disp);
    return clip && gdk_content_formats_contain_gtype(gdk_clipboard_get_formats(clip), G_TYPE_STRING);
#endif
}

/* cut, copy and paste are the key bindings' own signals, the same on GtkEntry (GTK 3), GtkText (GTK 4) and GtkTextView
   (gtk_editable_cut_clipboard and its relatives are GTK 3 only) */
static inline void _cr_gtk_edit_cut(GtkWidget *target) { g_signal_emit_by_name(target, "cut-clipboard"); }
static inline void _cr_gtk_edit_copy(GtkWidget *target) { g_signal_emit_by_name(target, "copy-clipboard"); }
static inline void _cr_gtk_edit_paste(GtkWidget *target) { g_signal_emit_by_name(target, "paste-clipboard"); }

static inline void _cr_gtk_edit_select_all(GtkWidget *target) {
    if (GTK_IS_TEXT_VIEW(target)) {
        GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(target));
        GtkTextIter start, end;
        gtk_text_buffer_get_bounds(buf, &start, &end);
        gtk_text_buffer_select_range(buf, &start, &end);
    } else {
        gtk_editable_select_region(GTK_EDITABLE(target), 0, -1);
    }
}

static inline void _cr_gtk_edit_delete_selection(GtkWidget *target) {
    if (GTK_IS_TEXT_VIEW(target)) {
        gtk_text_buffer_delete_selection(gtk_text_view_get_buffer(GTK_TEXT_VIEW(target)), TRUE,
                                         gtk_text_view_get_editable(GTK_TEXT_VIEW(target)));
    } else {
        gtk_editable_delete_selection(GTK_EDITABLE(target));
    }
}

/* The text can be changed, wants emoji, and GTK has its picker of them (GTK 3 since 3.22.27) */
static inline gboolean _cr_gtk_edit_takes_emoji(GtkWidget *target) {
    GtkInputHints hints;
    if (GTK_IS_TEXT_VIEW(target)) hints = gtk_text_view_get_input_hints(GTK_TEXT_VIEW(target));
#if CR_GTK == 3
    else if (GTK_IS_ENTRY(target)) hints = gtk_entry_get_input_hints(GTK_ENTRY(target));
#else
    else if (GTK_IS_TEXT(target)) hints = gtk_text_get_input_hints(GTK_TEXT(target));
#endif
    else return FALSE;
    return _cr_gtk_edit_is_editable(target) && !(hints & GTK_INPUT_HINT_NO_EMOJI) &&
           g_signal_lookup("insert-emoji", G_OBJECT_TYPE(target)) != 0;
}

/* Opens the picker at the text */
static inline void _cr_gtk_edit_insert_emoji(GtkWidget *target) {
#if CR_GTK == 3
    g_signal_emit_by_name(target, "insert-emoji");
#else
    gtk_widget_activate_action(target, "misc.insert-emoji", NULL);
#endif
}

/* GTK 4's entries keep an undo history of their own, GTK 3's do not: a field's changes are undone with its window's
   undo manager instead (NSTextField.m), so the entry's own is turned off */
static inline void _cr_gtk_entry_disable_own_undo(GtkWidget *entry) {
#if CR_GTK == 4
    if (entry && GTK_IS_EDITABLE(entry)) gtk_editable_set_enable_undo(GTK_EDITABLE(entry), FALSE);
#else
    (void)entry;
#endif
}

/* --- Drawing areas --- */

/* The paint function of a drawing area: draws into cr, in the coordinates of the area, which is width x height */
typedef void (*_CRGtkDrawFunc)(GtkDrawingArea *area, cairo_t *cr, int width, int height, gpointer data);

#if CR_GTK == 3
typedef struct {
    _CRGtkDrawFunc fn;
    gpointer data;
} _CRGtkDrawAdapter;

static inline gboolean _cr_gtk_draw_cb(GtkWidget *area, cairo_t *cr, gpointer user_data) {
    _CRGtkDrawAdapter *adapter = user_data;
    adapter->fn(GTK_DRAWING_AREA(area), cr, gtk_widget_get_allocated_width(area), gtk_widget_get_allocated_height(area),
                adapter->data);
    return FALSE;
}

static inline void _cr_gtk_draw_adapter_free(gpointer data, GClosure *closure) {
    (void)closure;
    g_free(data);
}
#endif

static inline void _cr_gtk_drawing_area_set_draw(GtkWidget *area, _CRGtkDrawFunc fn, gpointer data) {
#if CR_GTK == 3
    _CRGtkDrawAdapter *adapter = g_new(_CRGtkDrawAdapter, 1);
    adapter->fn = fn;
    adapter->data = data;
    g_signal_connect_data(area, "draw", G_CALLBACK(_cr_gtk_draw_cb), adapter, _cr_gtk_draw_adapter_free, 0);
#else
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), fn, data, NULL);
#endif
}

/* Takes the paint function off again (the owner of its data is going away) */
static inline void _cr_gtk_drawing_area_clear_draw(GtkWidget *area) {
#if CR_GTK == 3
    g_signal_handlers_disconnect_matched(area, G_SIGNAL_MATCH_ID | G_SIGNAL_MATCH_FUNC, g_signal_lookup("draw", GTK_TYPE_WIDGET),
                                         0, NULL, (gpointer)_cr_gtk_draw_cb, NULL);
#else
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), NULL, NULL, NULL);
#endif
}

/* --- Monitors --- */

static inline int _cr_gtk_monitor_count(void) {
    GdkDisplay *disp = gdk_display_get_default();
    if (!disp) return 0;
#if CR_GTK == 3
    return gdk_display_get_n_monitors(disp);
#else
    GListModel *monitors = gdk_display_get_monitors(disp);
    return monitors ? (int)g_list_model_get_n_items(monitors) : 0;
#endif
}

/* The geometry in the logical coordinates of the display, and the scale factor, of monitor i. FALSE if there is none. */
static inline gboolean _cr_gtk_monitor_geometry(int i, GdkRectangle *rect, int *scale) {
    GdkDisplay *disp = gdk_display_get_default();
    if (!disp || i < 0 || i >= _cr_gtk_monitor_count()) return FALSE;
#if CR_GTK == 3
    GdkMonitor *mon = gdk_display_get_monitor(disp, i);
    if (!mon) return FALSE;
    gdk_monitor_get_geometry(mon, rect);
    if (scale) *scale = gdk_monitor_get_scale_factor(mon);
#else
    GdkMonitor *mon = GDK_MONITOR(g_list_model_get_item(gdk_display_get_monitors(disp), (guint)i));
    if (!mon) return FALSE;
    gdk_monitor_get_geometry(mon, rect);
    if (scale) *scale = gdk_monitor_get_scale_factor(mon);
    g_object_unref(mon);
#endif
    return TRUE;
}

/* The integer scale factor of the window (or any widget in it): 2 on a HiDPI display or with GDK_SCALE=2, 1 when the
   widget is NULL. An unrealized toplevel answers with the scale of the primary monitor. */
static inline int _cr_gtk_widget_scale(GtkWidget *widget) {
    if (!widget) return 1;
    int scale = gtk_widget_get_scale_factor(widget);
    return scale > 0 ? scale : 1;
}

/* The geometry (logical coordinates of the display) and the scale factor of the monitor the widget's window is on;
   the primary monitor for a window which is not shown yet. FALSE if there is no monitor. */
static inline gboolean _cr_gtk_widget_monitor(GtkWidget *widget, GdkRectangle *rect, int *scale) {
    GdkDisplay *disp = gdk_display_get_default();
    if (!disp) return FALSE;
    GdkMonitor *mon = NULL;
#if CR_GTK == 3
    GdkWindow *window = widget ? gtk_widget_get_window(widget) : NULL;
    if (window) mon = gdk_display_get_monitor_at_window(disp, window);
#else
    GtkNative *native = widget ? gtk_widget_get_native(widget) : NULL;
    GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
    if (surface) mon = gdk_display_get_monitor_at_surface(disp, surface);
#endif
    if (!mon) return _cr_gtk_monitor_geometry(0, rect, scale);
    gdk_monitor_get_geometry(mon, rect);
    if (scale) *scale = gdk_monitor_get_scale_factor(mon);
    return TRUE;
}

#endif /* APEKITTEN_CR_GTK_H */
