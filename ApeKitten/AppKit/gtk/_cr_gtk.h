/*
 * _cr_gtk.h: the compatibility layer between GTK 4 and GTK 3 (3.24 or newer) for the shared AppKit files.
 *
 * CR_GTK selects the backend (3 or 4). The build systems define it with -DCR_GTK=3|4; a build which does not
 * define it gets GTK 4, the original backend.
 *
 * Rules of this header:
 *  - On GTK 4 every function is a 1:1 forward to the call the code used before; nothing changes there.
 *  - Every function has a working GTK 3 implementation, or carries the tag CR-GTK3-STUB with a safe fallback.
 *  - A function is added when a shared file first needs it. Code which is the same on both (gtk_box_new,
 *    gtk_label_*, GtkListBox, GdkRGBA, GDK_KEY_*, Pango, Cairo) has no wrapper.
 *  - Pieces which cannot be a thin wrapper are not here: they are per-backend files behind _cr_backend.h.
 */
#ifndef APEKITTEN_CR_GTK_H
#define APEKITTEN_CR_GTK_H

#ifndef CR_GTK
#define CR_GTK 4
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

/* GTK 3 widgets start hidden: a child added here is shown, like in GTK 4 */
static inline void _cr_gtk_box_append(GtkWidget *box, GtkWidget *child) {
#if CR_GTK == 3
    gtk_box_pack_start(GTK_BOX(box), child, FALSE, FALSE, 0);
    gtk_widget_show(child);
#else
    gtk_box_append(GTK_BOX(box), child);
#endif
}

static inline void _cr_gtk_box_prepend(GtkWidget *box, GtkWidget *child) {
#if CR_GTK == 3
    gtk_box_pack_start(GTK_BOX(box), child, FALSE, FALSE, 0);
    gtk_box_reorder_child(GTK_BOX(box), child, 0);
    gtk_widget_show(child);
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

static inline void _cr_gtk_css_load(GtkCssProvider *provider, const char *css) {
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

#endif /* APEKITTEN_CR_GTK_H */
