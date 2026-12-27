/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRAccessible.m (GTK 3): what is told of the menus which ApeKitten draws (backend/_crb_accessible.h). The row which is chosen
 * has an object of its own, a new one each time: a reader says nothing about an object which it takes to have the focus
 * already, and keeps what it once asked it. It isn't found from above, only by the event that it has the focus.
 *
 * Its parent is a window, not the view. Orca drops the focus of an object which is in no active window, and a popup is none;
 * and it drops that of an object around the one which has the focus, as the view of a menu is around its search field.
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../_CREvents.h"
#import "../backend/_crb_accessible.h"
#include <gtk/gtk-a11y.h>

typedef struct {
    AtkObject parent;
    AtkObject *view;  /* the object of the menu or bar */
    GdkRectangle frame; /* in it */
    char *keybinding; /* NULL: the row has no shortcut */
    CRAccessibleStates states;
    BOOL focused;
} _CRRowAccessible;

typedef struct {
    AtkObjectClass parent_class;
} _CRRowAccessibleClass;

/* As with the menu items of GTK, which tell their shortcut like this. (No reader is known to press one, and it can't.) */

static gint _cr_ra_n_actions(AtkAction *action) { (void)action; return 1; }

static const gchar *_cr_ra_action_name(AtkAction *action, gint index) {
    (void)action;
    return index == 0 ? "click" : NULL;
}

static const gchar *_cr_ra_keybinding(AtkAction *action, gint index) {
    return index == 0 ? ((_CRRowAccessible *)action)->keybinding : NULL;
}

static void _cr_ra_action_init(AtkActionIface *iface) {
    iface->get_n_actions = _cr_ra_n_actions;
    iface->get_name = _cr_ra_action_name;
    iface->get_keybinding = _cr_ra_keybinding;
}

/* (for what follows the focus on the screen, such as a magnifier) */
static void _cr_ra_extents(AtkComponent *component, gint *x, gint *y, gint *width, gint *height, AtkCoordType type) {
    _CRRowAccessible *self = (_CRRowAccessible *)component;
    gint left = 0, top = 0, all;
    atk_component_get_extents(ATK_COMPONENT(self->view), &left, &top, &all, &all, type);
    *x = left + self->frame.x;
    *y = top + self->frame.y;
    *width = self->frame.width;
    *height = self->frame.height;
}

static void _cr_ra_component_init(AtkComponentIface *iface) { iface->get_extents = _cr_ra_extents; }

G_DEFINE_TYPE_WITH_CODE(_CRRowAccessible, _cr_row_accessible, ATK_TYPE_OBJECT,
                        G_IMPLEMENT_INTERFACE(ATK_TYPE_ACTION, _cr_ra_action_init)
                        G_IMPLEMENT_INTERFACE(ATK_TYPE_COMPONENT, _cr_ra_component_init))

static AtkStateSet *_cr_ra_states(AtkObject *object) {
    _CRRowAccessible *self = (_CRRowAccessible *)object;
    AtkStateSet *set = ATK_OBJECT_CLASS(_cr_row_accessible_parent_class)->ref_state_set(object);
    atk_state_set_add_state(set, ATK_STATE_VISIBLE);
    atk_state_set_add_state(set, ATK_STATE_SHOWING);
    atk_state_set_add_state(set, ATK_STATE_FOCUSABLE);
    atk_state_set_add_state(set, ATK_STATE_SELECTABLE);
    if (self->focused) {
        atk_state_set_add_state(set, ATK_STATE_FOCUSED);
        atk_state_set_add_state(set, ATK_STATE_SELECTED);
    }
    if (self->states & CRAccessibleChecked) atk_state_set_add_state(set, ATK_STATE_CHECKED);
    if (self->states & CRAccessibleMixed) atk_state_set_add_state(set, ATK_STATE_INDETERMINATE);
    if (self->states & CRAccessibleHasSubmenu) atk_state_set_add_state(set, ATK_STATE_EXPANDABLE);
    if (self->states & CRAccessibleExpanded) atk_state_set_add_state(set, ATK_STATE_EXPANDED);
    if (!(self->states & CRAccessibleDisabled)) {
        atk_state_set_add_state(set, ATK_STATE_ENABLED);
        atk_state_set_add_state(set, ATK_STATE_SENSITIVE);
    }
    return set;
}

static void _cr_ra_finalize(GObject *object) {
    _CRRowAccessible *self = (_CRRowAccessible *)object;
    g_free(self->keybinding);
    g_clear_object(&self->view);
    G_OBJECT_CLASS(_cr_row_accessible_parent_class)->finalize(object);
}

static void _cr_row_accessible_class_init(_CRRowAccessibleClass *klass) {
    G_OBJECT_CLASS(klass)->finalize = _cr_ra_finalize;
    ATK_OBJECT_CLASS(klass)->ref_state_set = _cr_ra_states;
}

static void _cr_row_accessible_init(_CRRowAccessible *self) { (void)self; }

/* As those of GtkMenuItem and GtkCheckMenuItem */
static AtkRole _cr_role_of(CRAccessibleStates states) {
    if (states & CRAccessibleHasSubmenu) return ATK_ROLE_MENU;
    return states & (CRAccessibleChecked | CRAccessibleMixed) ? ATK_ROLE_CHECK_MENU_ITEM : ATK_ROLE_MENU_ITEM;
}

/* The active window: the popup with a text field which has the keys, or else the one which the menus were opened from */
static GtkWidget *_cr_active_window_of(GtkWidget *view) {
    GtkWindow *window = GTK_WINDOW(gtk_widget_get_toplevel(view)), *below;
    while (!gtk_window_is_active(window) && (below = gtk_window_get_transient_for(window))) window = below;
    return GTK_WIDGET(window);
}

static void _cr_row_set_focused(_CRRowAccessible *row, BOOL focused) {
    row->focused = focused;
    atk_object_notify_state_change(ATK_OBJECT(row), ATK_STATE_FOCUSED, focused);
}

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

void _crb_accessible_set_row(CRViewPeer view, NSString *name, NSMenuItem *shortcut, CRAccessibleStates states,
                             NSRect frame) {
    GtkWidget *widget = (GtkWidget *)view;
    if (!_cr_view_widget_is_view(widget)) return;
    _CRRowAccessible *old = g_object_get_data(G_OBJECT(widget), CR_ACCESSIBLE_ROW_KEY);
    if (old) _cr_row_set_focused(old, NO);
    _CRRowAccessible *row = NULL;
    if (name) {
        row = g_object_new(_cr_row_accessible_get_type(), NULL);
        row->view = g_object_ref(gtk_widget_get_accessible(widget));
        row->states = states;
        row->frame = (GdkRectangle){ (int)floor(NSMinX(frame)), (int)floor(NSMinY(frame)), (int)ceil(NSWidth(frame)),
                                     (int)ceil(NSHeight(frame)) };
        CRKey key;
        NSEventModifierFlags flags;
        if (shortcut && _CRMenuItemKey(shortcut, &key, &flags)) {
            /* mnemonic;path of mnemonics;shortcut */
            char *keys = gtk_accelerator_name(_CRGdkKeyvalFromKey(key), _CRGdkStateFromModifierFlags(flags));
            row->keybinding = g_strconcat(";;", keys, NULL);
            g_free(keys);
        }
        AtkObject *object = ATK_OBJECT(row);
        atk_object_set_role(object, _cr_role_of(states));
        atk_object_set_name(object, name.UTF8String ?: "");
        atk_object_set_parent(object, gtk_widget_get_accessible(_cr_active_window_of(widget)));
    }
    g_object_set_data_full(G_OBJECT(widget), CR_ACCESSIBLE_ROW_KEY, row, row ? g_object_unref : NULL);
    if (row) _cr_row_set_focused(row, YES);
}

/* (ATK has the signal since 2.50; without it the text is not told) */
void _crb_accessible_say(CRViewPeer view, NSString *text) {
    if (!text || !g_signal_lookup("notification", ATK_TYPE_OBJECT)) return;
    enum { polite = 1 }; /* ATK_LIVE_POLITE */
    g_signal_emit_by_name(gtk_widget_get_accessible((GtkWidget *)view), "notification", text.UTF8String, polite);
}

void _crb_accessible_set_name(CRViewPeer view, NSString *name) {
    _cr_gtk_set_accessible_name((GtkWidget *)view, name.UTF8String ?: "");
}

void _crb_accessible_tell_focus(CRWindowPeer window, CRViewPeer view) {
    GtkWidget *focus = (GtkWidget *)view, *top = focus ? NULL : _cr_window_peer_widget(window);
    if (top && gtk_window_is_active(GTK_WINDOW(top))) focus = gtk_window_get_focus(GTK_WINDOW(top));
    if (focus) atk_object_notify_state_change(gtk_widget_get_accessible(focus), ATK_STATE_FOCUSED, TRUE);
}
