/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRAccessible.m (GTK 3): the accessible object of a view (backend/_crb_accessible.h). It is that of any container of GTK,
 * until it speaks for the row of a menu.
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../backend/_crb_accessible.h"
#include <gtk/gtk-a11y.h>

typedef struct {
    GtkContainerAccessible parent;
    char *name; /* of the row, NULL: none, it is the object of a view */
    char *shortcut;
    CRAccessibleStates states;
} _CRViewAccessible;

typedef struct {
    GtkContainerAccessibleClass parent_class;
} _CRViewAccessibleClass;

G_DEFINE_TYPE(_CRViewAccessible, _cr_view_accessible, GTK_TYPE_CONTAINER_ACCESSIBLE)

static const char *_cr_va_name(AtkObject *object) {
    _CRViewAccessible *self = (_CRViewAccessible *)object;
    return self->name ? self->name : ATK_OBJECT_CLASS(_cr_view_accessible_parent_class)->get_name(object);
}

/* (ATK has a place for shortcuts only with the actions of an object) */
static const char *_cr_va_description(AtkObject *object) {
    _CRViewAccessible *self = (_CRViewAccessible *)object;
    return self->name ? self->shortcut : ATK_OBJECT_CLASS(_cr_view_accessible_parent_class)->get_description(object);
}

/* As those of GtkMenuItem and GtkCheckMenuItem */
static AtkRole _cr_va_role(AtkObject *object) {
    _CRViewAccessible *self = (_CRViewAccessible *)object;
    if (!self->name) return ATK_OBJECT_CLASS(_cr_view_accessible_parent_class)->get_role(object);
    if (self->states & CRAccessibleHasSubmenu) return ATK_ROLE_MENU;
    return self->states & (CRAccessibleChecked | CRAccessibleMixed) ? ATK_ROLE_CHECK_MENU_ITEM : ATK_ROLE_MENU_ITEM;
}

static AtkStateSet *_cr_va_states(AtkObject *object) {
    _CRViewAccessible *self = (_CRViewAccessible *)object;
    AtkStateSet *set = ATK_OBJECT_CLASS(_cr_view_accessible_parent_class)->ref_state_set(object);
    if (!self->name) return set;
    atk_state_set_add_state(set, ATK_STATE_FOCUSABLE);
    atk_state_set_add_state(set, ATK_STATE_FOCUSED);
    atk_state_set_add_state(set, ATK_STATE_SELECTABLE);
    atk_state_set_add_state(set, ATK_STATE_SELECTED);
    if (self->states & CRAccessibleChecked) atk_state_set_add_state(set, ATK_STATE_CHECKED);
    if (self->states & CRAccessibleMixed) atk_state_set_add_state(set, ATK_STATE_INDETERMINATE);
    if (self->states & CRAccessibleHasSubmenu) atk_state_set_add_state(set, ATK_STATE_EXPANDABLE);
    if (self->states & CRAccessibleExpanded) atk_state_set_add_state(set, ATK_STATE_EXPANDED);
    if (self->states & CRAccessibleDisabled) {
        atk_state_set_remove_state(set, ATK_STATE_ENABLED);
        atk_state_set_remove_state(set, ATK_STATE_SENSITIVE);
    }
    return set;
}

static void _cr_va_finalize(GObject *object) {
    _CRViewAccessible *self = (_CRViewAccessible *)object;
    g_free(self->name);
    g_free(self->shortcut);
    G_OBJECT_CLASS(_cr_view_accessible_parent_class)->finalize(object);
}

static void _cr_view_accessible_class_init(_CRViewAccessibleClass *klass) {
    G_OBJECT_CLASS(klass)->finalize = _cr_va_finalize;
    AtkObjectClass *object_class = ATK_OBJECT_CLASS(klass);
    object_class->get_name = _cr_va_name;
    object_class->get_description = _cr_va_description;
    object_class->get_role = _cr_va_role;
    object_class->ref_state_set = _cr_va_states;
}

static void _cr_view_accessible_init(_CRViewAccessible *self) { (void)self; }

GType _cr_view_widget_accessible_type(void) { return _cr_view_accessible_get_type(); }

/* --- Is there a reader? --- */

/* What the accessibility bus says of itself: a screen reader sets one of the two properties, a desktop which has one switched
   on as well. The proxy is told of their changes, so an answer costs a look into a table. NULL: not known (yet). */
static GDBusProxy *g_status;

static void _cr_status_ready(GObject *source, GAsyncResult *result, gpointer data) {
    (void)source; (void)data;
    GError *error = NULL;
    g_status = g_dbus_proxy_new_for_bus_finish(result, &error);
    g_clear_error(&error); /* (no session bus: no reader) */
}

static BOOL _cr_status_is(const char *property) {
    GVariant *value = g_dbus_proxy_get_cached_property(g_status, property);
    if (!value) return NO;
    BOOL on = g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN) && g_variant_get_boolean(value);
    g_variant_unref(value);
    return on;
}

BOOL _crb_accessible_has_reader(void) {
    static BOOL asked = NO;
    if (!asked) {
        asked = YES;
        g_dbus_proxy_new_for_bus(G_BUS_TYPE_SESSION, G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, NULL, "org.a11y.Bus",
                                 "/org/a11y/bus", "org.a11y.Status", NULL, _cr_status_ready, NULL);
    }
    return g_status && (_cr_status_is("ScreenReaderEnabled") || _cr_status_is("IsEnabled"));
}

/* --- What is told --- */

void _crb_accessible_set_row(CRViewPeer view, NSString *name, NSString *shortcut, CRAccessibleStates states) {
    if (!_cr_view_widget_is_view((GtkWidget *)view)) return;
    AtkObject *object = gtk_widget_get_accessible((GtkWidget *)view);
    _CRViewAccessible *self = (_CRViewAccessible *)object;
    if (!name && !self->name) return;
    g_free(self->name);
    g_free(self->shortcut);
    self->name = name ? g_strdup(name.UTF8String ?: "") : NULL;
    self->shortcut = name && shortcut ? g_strdup(shortcut.UTF8String) : NULL;
    self->states = name ? states : 0;
    g_object_notify(G_OBJECT(object), "accessible-role");
    g_object_notify(G_OBJECT(object), "accessible-name");
    atk_object_notify_state_change(object, ATK_STATE_FOCUSED, name != nil);
}

void _crb_accessible_set_name(CRViewPeer view, NSString *name) {
    _cr_gtk_set_accessible_name((GtkWidget *)view, name.UTF8String ?: "");
}

void _crb_accessible_tell_focus(CRWindowPeer window, CRViewPeer view) {
    GtkWidget *focus = (GtkWidget *)view, *top = focus ? NULL : _cr_window_peer_widget(window);
    if (top && gtk_window_is_active(GTK_WINDOW(top))) focus = gtk_window_get_focus(GTK_WINDOW(top));
    if (focus) atk_object_notify_state_change(gtk_widget_get_accessible(focus), ATK_STATE_FOCUSED, TRUE);
}
