/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Debugging aids on GTK (see docs/DEBUGGING.md) */

#import "../_CRAppKitInternal.h"
#import "../backend/_crb_app.h"
#import <glib-unix.h>
#import <signal.h>
#import <stdlib.h>
#import <string.h>

static void _cr_dump_child(GtkWidget *c, gpointer depth);

static void _cr_dump_widget(GtkWidget *w, int depth) {
    int hmin = 0, hnat = 0, vmin = 0, vnat = 0;
    _cr_gtk_measure(w, GTK_ORIENTATION_HORIZONTAL, -1, &hmin, &hnat);
    _cr_gtk_measure(w, GTK_ORIENTATION_VERTICAL, -1, &vmin, &vnat);
    const char *name = gtk_widget_get_name(w);
    const char *typeName = G_OBJECT_TYPE_NAME(w);
    /* NSView widgets are named after their Objective-C class; GTK's own default is the type name */
    BOOL isView = name && typeName && strcmp(name, typeName) != 0 && name[0] != '\0';
    GdkRectangle b = { 0, 0, 0, 0 };
    GtkWidget *parent = gtk_widget_get_parent(w);
    if (parent) _cr_gtk_bounds(w, parent, &b);
    fprintf(stderr, "[apekitten] %*s%s%s%s%s  alloc=%dx%d+%d+%d  w(min=%d nat=%d)  h(min=%d nat=%d)%s%s%s%s\n",
            depth * 2, "", typeName,
            isView ? " <" : "", isView ? name : "", isView ? ">" : "",
            _cr_gtk_width(w), _cr_gtk_height(w),
            b.x, b.y,
            hmin, hnat, vmin, vnat,
            gtk_widget_get_visible(w) ? "" : "  HIDDEN",
            gtk_widget_get_hexpand(w) ? "  hexpand" : "",
            gtk_widget_get_vexpand(w) ? "  vexpand" : "",
            (hnat > 4000 || vnat > 4000) ? "  <-- HUGE REQUEST" : "");
    /* Hidden subtrees and popovers (menus) are noise; their root line above says they exist */
    if (!gtk_widget_get_visible(w) || GTK_IS_POPOVER(w)) return;
    _cr_gtk_foreach_child(w, _cr_dump_child, GINT_TO_POINTER(depth + 1));
}

static void _cr_dump_child(GtkWidget *c, gpointer depth) {
    _cr_dump_widget(c, GPOINTER_TO_INT(depth));
}

/* Prints every toplevel window and its widget tree to stderr. Callable from gdb. */
void CRDebugDumpWidgetTrees(void) {
    GList *tops = _cr_gtk_toplevels();
    fprintf(stderr, "[apekitten] ---- widget tree dump: %u toplevel(s) ----\n", g_list_length(tops));
    for (GList *l = tops; l; l = l->next) {
        GtkWindow *win = GTK_WINDOW(l->data);
        int dw = 0, dh = 0;
        gtk_window_get_default_size(win, &dw, &dh);
        fprintf(stderr, "[apekitten] window \"%s\" default=%dx%d visible=%d\n",
                gtk_window_get_title(win) ?: "", dw, dh, gtk_widget_get_visible(GTK_WIDGET(win)));
        _cr_dump_widget(GTK_WIDGET(win), 1);
    }
    _cr_gtk_toplevels_free(tops);
    fprintf(stderr, "[apekitten] ---- end of dump ----\n");
}

static gboolean _cr_debug_signal_cb(gpointer data) {
    (void)data;
    CRDebugDumpWidgetTrees();
    return G_SOURCE_CONTINUE;
}

static gboolean _cr_debug_timeout_cb(gpointer data) {
    (void)data;
    CRDebugDumpWidgetTrees();
    return G_SOURCE_REMOVE;
}

/* Called once from -[NSApplication run]; does nothing unless the environment asks for it. */
void _crb_app_debug_install(void) {
    const char *delay = getenv("APEKITTEN_DUMP_TREE");
    if (delay && *delay) {
        int secs = atoi(delay);
        g_timeout_add_seconds((guint)(secs > 0 ? secs : 1), _cr_debug_timeout_cb, NULL);
    }
    const char *dbg = getenv("APEKITTEN_DEBUG");
    if ((dbg && *dbg) || (delay && *delay)) {
        g_unix_signal_add(SIGUSR1, _cr_debug_signal_cb, NULL);
    }
}
