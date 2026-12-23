/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menus on GTK: a GMenu with the actions of the items is built from the model (_CRMenus.h) and shown as a menu bar or a
 * context menu (GtkMenuBar and GtkMenu on GTK 3, GtkPopoverMenuBar and GtkPopoverMenu on GTK 4).
 */

#import "_cr_internal_gtk.h"
#import "../_CRMenus.h"
#import "../backend/_crb_menu.h"
#import <objc/runtime.h>

/* The view a context menu was opened on, kept with the menu's actions; nil for the menu bar */
static NSView *_cr_menu_context_view(GSimpleActionGroup *group) {
    return group ? (__bridge NSView *)g_object_get_data(G_OBJECT(group), "cr-context-view") : nil;
}

/* The name under which the actions of a menu are put into its widget. A context menu has one of its own: the widget it
   opens on is below the window which has the actions of the menu bar, and GTK 3 gives an item the state of the action
   of that name further up when the menu is attached, so a disabled item looked enabled. */
#define CR_BAR_ACTIONS "cr"
#define CR_CONTEXT_ACTIONS "crmenu"

static const char *_cr_menu_action_prefix(GSimpleActionGroup *group) {
    return _cr_menu_context_view(group) ? CR_CONTEXT_ACTIONS : CR_BAR_ACTIONS;
}

static void _cr_menu_action_activate_cb(GSimpleAction *action, GVariant *param, gpointer user_data) {
    (void)param;
    GSimpleActionGroup *group = g_object_get_data(G_OBJECT(action), "cr-group");
    _CRMenuItemPerform((__bridge NSMenuItem *)user_data, _cr_menu_context_view(group));
}

/* The accelerator GTK shows for an item's key equivalent (_CRMenuItemKey), NULL if it has none */
static char *_cr_item_accel_name(NSMenuItem *item) {
    CRKey key; NSEventModifierFlags flags;
    if (!_CRMenuItemKey(item, &key, &flags)) return NULL;
    return gtk_accelerator_name(_CRGdkKeyvalFromKey(key), _CRGdkStateFromModifierFlags(flags));
}

/* What was put into the GMenu for an item, to bring it up to date before a menu is shown */
typedef struct {
    void *item;      /* NSMenuItem, retained */
    GMenu *section;  /* the section that holds the entry (referenced by the group) */
    guint position;
    GSimpleAction *action;
    char *actName;
    char *fullAction;
    char *title;
    char *accel;
    BOOL checked;
} _CRMenuEntry;

static void _cr_cf_release_cb(gpointer data) {
    (void)CFBridgingRelease(data);
}

static GSimpleAction *_cr_menu_make_action(GSimpleActionGroup *group, const char *actName, NSMenuItem *item, BOOL checked) {
    /* A stateful boolean action with TRUE draws a checkmark in GtkPopoverMenu; a stateless action draws no
       indicator at all (avoiding empty checkboxes on ordinary items and unchecked toggle items, matching AppKit). */
    GSimpleAction *act = checked
        ? g_simple_action_new_stateful(actName, NULL, g_variant_new_boolean(TRUE))
        : g_simple_action_new(actName, NULL);
    g_simple_action_set_enabled(act, item.isEnabled ? TRUE : FALSE);
    g_object_set_data(G_OBJECT(act), "cr-group", group); /* the group owns the action */
    g_signal_connect(act, "activate", G_CALLBACK(_cr_menu_action_activate_cb), (__bridge void *)item);
    g_action_map_add_action(G_ACTION_MAP(group), G_ACTION(act));
    g_object_unref(act); /* the group keeps it */
    return act;
}

/* The label to give GMenuModel for a title. A menu built from a model (GTK 3 and GTK 4 alike: the labels of the
   GtkPopoverMenu items use underline too) reads "_" in a label as a mnemonic (it is dropped and the next letter
   underlined); AppKit has none, so the title "my_playlist" has to reach the screen as it is: "_" becomes "__". Nothing
   else in a label is special (no markup). The one place which does this: every label which goes into a GMenu comes
   through here. Free the result with g_free. */
static char *_cr_menu_model_label(const char *title) {
    GString *s = g_string_new(NULL);
    for (const char *p = title ?: ""; *p; p++) {
        if (*p == '_') g_string_append_c(s, '_');
        g_string_append_c(s, *p);
    }
    return g_string_free(s, FALSE);
}

static void _cr_menu_put_item(GMenu *section, gint position, const char *title, const char *fullAction, const char *accel) {
    char *label = _cr_menu_model_label(title);
    GMenuItem *mi = g_menu_item_new(label, fullAction);
    g_free(label);
    if (accel) g_menu_item_set_attribute(mi, "accel", "s", accel);
    if (position < 0) g_menu_append_item(section, mi);
    else g_menu_insert_item(section, position, mi);
    g_object_unref(mi);
}

static void _cr_menu_entries_free(gpointer data) {
    GArray *entries = data;
    for (guint i = 0; i < entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(entries, _CRMenuEntry, i);
        (void)CFBridgingRelease(e->item);
        g_object_unref(e->section);
        g_free(e->actName);
        g_free(e->fullAction);
        g_free(e->title);
        g_free(e->accel);
    }
    g_array_free(entries, TRUE);
}

static GArray *_cr_menu_entries(GSimpleActionGroup *group) {
    GArray *entries = g_object_get_data(G_OBJECT(group), "cr-entries");
    if (!entries) {
        entries = g_array_new(FALSE, TRUE, sizeof(_CRMenuEntry));
        g_object_set_data_full(G_OBJECT(group), "cr-entries", entries, _cr_menu_entries_free);
    }
    return entries;
}

/* Validates every item again: delegate updates, enabled state, checkmarks and titles follow what the targets say now */
static void _cr_menu_refresh_group(GSimpleActionGroup *group) {
    g_object_ref(group);
    void *rootPtr = g_object_get_data(G_OBJECT(group), "cr-root-menu");
    _CRMenuRefreshBegin((__bridge NSMenu *)rootPtr);
    GArray *entries = g_object_get_data(G_OBJECT(group), "cr-entries");
    if (entries) {
        for (guint i = 0; i < entries->len; i++) {
            _CRMenuEntry *e = &g_array_index(entries, _CRMenuEntry, i);
            NSMenuItem *item = (__bridge NSMenuItem *)e->item;
            _CRMenuItemValidate(item, _cr_menu_context_view(group));
            BOOL checked = (item.state != NSControlStateValueOff);
            if (checked != e->checked) {
                e->action = _cr_menu_make_action(group, e->actName, item, checked);
                e->checked = checked;
            } else {
                g_simple_action_set_enabled(e->action, item.isEnabled ? TRUE : FALSE);
            }
            const char *title = [item.title UTF8String];
            if (title && g_strcmp0(title, e->title) != 0) {
                g_menu_remove(e->section, e->position);
                _cr_menu_put_item(e->section, (gint)e->position, title, e->fullAction, e->accel);
                g_free(e->title);
                e->title = g_strdup(title);
            }
        }
    }
    _CRMenuRefreshEnd();
    g_object_unref(group);
}

/* GtkPopoverMenu keeps every submenu of a popover as a page of one GtkStack, named by the submenu's label, and
   "main" is the top page. Two submenus with the same label ("Replace with…" of an item and of its parent) would open
   the same page, so a repeated label gets zero width spaces until it is different. */
static NSString *_cr_unique_submenu_title(NSString *title, NSMutableSet<NSString *> *used) {
#if CR_GTK == 3
    /* a GtkMenu has a GtkMenu of its own for every submenu, the titles may repeat */
    (void)used;
    return title ?: @"";
#else
    NSString *unique = title ?: @"";
    while ([used containsObject:unique] || [unique isEqualToString:@"main"]) {
        unique = [unique stringByAppendingString:@"​"];
    }
    [used addObject:unique];
    return unique;
#endif
}

/* Both versions draw the top-level items of a menu bar from the label of the submenu entries of the model, and an empty
   label is an empty title in the bar (_CRMenuSubmenuTitle names every one). */
static GMenu *_cr_build_gmenu(NSMenu *menu, GSimpleActionGroup *group, int *counter,
                              NSMutableSet<NSString *> *submenuTitles) {
    GMenu *gmenu = g_menu_new();
    __block GMenu *section = g_menu_new();
    _CRMenuEnumerate(menu, ^(NSMenuItem *item, BOOL startsGroup) {
        if (startsGroup) {
            g_menu_append_section(gmenu, NULL, G_MENU_MODEL(section));
            g_object_unref(section);
            section = g_menu_new();
        }
        if (item.submenu) {
            /* reserved before the submenu's own items, so the outer of two equal labels stays as it is */
            NSString *title = _cr_unique_submenu_title(_CRMenuSubmenuTitle(menu, item), submenuTitles);
            GMenu *sub = _cr_build_gmenu(item.submenu, group, counter, submenuTitles);
            char *label = _cr_menu_model_label([title UTF8String]);
            g_menu_append_submenu(section, label, G_MENU_MODEL(sub));
            g_free(label);
            g_object_unref(sub);
        } else {
            char actName[32], fullAct[48];
            int idx = (*counter)++;
            snprintf(actName, sizeof(actName), "item%d", idx);
            snprintf(fullAct, sizeof(fullAct), "%s.%s", _cr_menu_action_prefix(group), actName);
            _CRMenuItemValidate(item, _cr_menu_context_view(group));
            BOOL checked = (item.state != NSControlStateValueOff);
            GSimpleAction *act = _cr_menu_make_action(group, actName, item, checked);
            char *accel = _cr_item_accel_name(item);
            _cr_menu_put_item(section, -1, [item.title UTF8String], fullAct, accel);
            _CRMenuEntry entry = { (void *)CFBridgingRetain(item), g_object_ref(section),
                                   (guint)g_menu_model_get_n_items(G_MENU_MODEL(section)) - 1, act,
                                   g_strdup(actName), g_strdup(fullAct), g_strdup([item.title UTF8String]),
                                   accel, checked };
            g_array_append_val(_cr_menu_entries(group), entry);
        }
    });
    if (g_menu_model_get_n_items(G_MENU_MODEL(section)) > 0) {
        g_menu_append_section(gmenu, NULL, G_MENU_MODEL(section));
    }
    g_object_unref(section);
    return gmenu;
}

NSString *_crb_menu_program_name(void) {
    const char *name = g_get_prgname();
    return name ? @(name) : nil;
}

#if CR_GTK == 3
/* GTK 3 context menu: a GtkMenu built from the same GMenuModel as the GTK 4 popover (so validation, check marks,
   accelerator labels, separators, submenus and the actions are the same code), shown at the event or under the
   view, and run in a nested loop until it is dismissed. A GtkMenu holds a grab, not the keyboard focus, so the first
   responder and the GTK focus do not move, and it has no arrow (a GtkPopover cannot lose it).
   Order inside GTK 3.24 (gtk_menu_shell_activate_item): "deactivate" and "selection-done" come first, the item's
   "activate" (here the GAction, which sends the NSMenuItem's action) follows in the same call. The loop is therefore
   left from an idle source queued by "deactivate", which runs after the action, so the call returns after the action
   has been sent, as in AppKit. */
typedef struct {
    GMainLoop *loop;
    guint idle;
    gboolean done;
    GdkEvent *repost; /* the press of the secondary button outside of the menu which dismissed it */
} _CRContextMenuState;

/* The grab of the menu consumes the press which dismisses it. AppKit hands the secondary button press on to what is
   under the pointer (a right click on another row closes the menu and opens the menu of that row), so the press is
   kept (the handler runs before the class handler, which dismisses the menu) and put back into the queue once the
   menu is gone. A press of the primary button only dismisses, as in AppKit. */
static gboolean _cr_context_menu_press_cb(GtkWidget *menu, GdkEvent *event, gpointer user_data) {
    (void)menu;
    _CRContextMenuState *st = user_data;
    if (event->type != GDK_BUTTON_PRESS || event->button.button != GDK_BUTTON_SECONDARY || st->repost) return GDK_EVENT_PROPAGATE;
    GtkWidget *target = gtk_get_event_widget(event);
    if (!target || gtk_widget_get_ancestor(target, GTK_TYPE_MENU_SHELL)) return GDK_EVENT_PROPAGATE; /* inside a menu */
    st->repost = gdk_event_copy(event);
    return GDK_EVENT_PROPAGATE;
}

static gboolean _cr_context_menu_quit_idle(gpointer user_data) {
    _CRContextMenuState *st = user_data;
    st->idle = 0;
    if (st->loop && g_main_loop_is_running(st->loop)) g_main_loop_quit(st->loop);
    return G_SOURCE_REMOVE;
}

static void _cr_context_menu_done_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    _CRContextMenuState *st = user_data;
    st->done = TRUE;
    if (!st->idle) st->idle = g_idle_add_full(G_PRIORITY_LOW, _cr_context_menu_quit_idle, st, NULL);
}

/* The rectangle of a point of the widget in the coordinates of the GdkWindow the widget draws into (a widget without
   a window of its own has its allocation relative to the window of its parent) */
static GdkRectangle _cr_widget_rect_in_window(GtkWidget *widget, int x, int y, int w, int h) {
    GtkAllocation a;
    gtk_widget_get_allocation(widget, &a);
    if (gtk_widget_get_has_window(widget)) a.x = a.y = 0;
    GdkRectangle r = { a.x + x, a.y + y, w, h };
    return r;
}

void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *where) {
    GtkWidget *parent = [view _peer];
    GdkWindow *window = parent ? gtk_widget_get_window(parent) : NULL;
    if (!window || !gtk_widget_get_mapped(parent)) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-context-view", (void *)CFBridgingRetain(view), _cr_cf_release_cb);
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter, [NSMutableSet setWithCapacity:8]);
    if (g_menu_model_get_n_items(G_MENU_MODEL(gmenu)) == 0) {
        g_object_unref(gmenu);
        g_object_unref(group);
        return;
    }

    GtkWidget *gtkMenu = gtk_menu_new_from_model(G_MENU_MODEL(gmenu));
    g_object_ref_sink(gtkMenu);
    gtk_widget_insert_action_group(gtkMenu, CR_CONTEXT_ACTIONS, G_ACTION_GROUP(group));
    gtk_menu_attach_to_widget(GTK_MENU(gtkMenu), parent, NULL);

    /* the event which opens the menu decides the device and the time; outside an event handler (a timer, a
       programmatic call) GTK would warn about a missing trigger event, so a press of the pointer is made up */
    GdkEvent *trigger = gtk_get_current_event();
    if (!trigger) {
        GdkDisplay *display = gtk_widget_get_display(parent);
        trigger = gdk_event_new(GDK_BUTTON_PRESS);
        trigger->button.window = g_object_ref(window);
        trigger->button.send_event = TRUE;
        trigger->button.time = GDK_CURRENT_TIME;
        trigger->button.button = GDK_BUTTON_SECONDARY;
        gdk_event_set_device(trigger, gdk_seat_get_pointer(gdk_display_get_default_seat(display)));
    }

    _CRContextMenuState st = { g_main_loop_new(NULL, FALSE), 0, FALSE, NULL };
    g_signal_connect(gtkMenu, "button-press-event", G_CALLBACK(_cr_context_menu_press_cb), &st);
    g_signal_connect(gtkMenu, "deactivate", G_CALLBACK(_cr_context_menu_done_cb), &st);
    g_signal_connect(gtkMenu, "destroy", G_CALLBACK(_cr_context_menu_done_cb), &st);

    if (where) {
        /* at the event: the top left corner of the menu is at the point, as for a menu of GTK */
        NSPoint at = [view _gtkPointFromViewPoint:*where];
        GdkRectangle rect = _cr_widget_rect_in_window(parent, (int)at.x, (int)at.y, 1, 1);
        gtk_menu_popup_at_rect(GTK_MENU(gtkMenu), window, &rect, GDK_GRAVITY_NORTH_WEST, GDK_GRAVITY_NORTH_WEST, trigger);
    } else {
        /* no position: under the view, left edges together (GTK 4: the popover of the whole view) */
        gtk_menu_popup_at_widget(GTK_MENU(gtkMenu), parent, GDK_GRAVITY_SOUTH_WEST, GDK_GRAVITY_NORTH_WEST, trigger);
    }
    gdk_event_free(trigger);

    if (!st.done) _CRNestedLoopRun(st.loop);

    g_signal_handlers_disconnect_by_data(gtkMenu, &st);
    if (st.idle) g_source_remove(st.idle);
    g_main_loop_unref(st.loop);
    gtk_menu_popdown(GTK_MENU(gtkMenu)); /* ended by termination: the menu is still up and holds the grab */
    gtk_widget_destroy(gtkMenu);         /* detaches it too */
    g_object_unref(gtkMenu);
    g_object_unref(gmenu);
    g_object_unref(group);
    if (st.repost) {
        gdk_event_put(st.repost); /* the view under the pointer gets the press, as if the menu had not been there */
        gdk_event_free(st.repost);
    }
}
#endif /* CR_GTK == 3 */

#if CR_GTK == 4
typedef struct {
    GMainLoop *loop;
    BOOL closed;
} _CRContextMenuState;

static void _cr_context_menu_closed_cb(GtkPopover *popover, gpointer user_data) {
    (void)popover;
    _CRContextMenuState *st = (_CRContextMenuState *)user_data;
    st->closed = YES;
    if (st->loop && g_main_loop_is_running(st->loop)) {
        g_main_loop_quit(st->loop);
    }
}

static gboolean _cr_popover_cleanup_idle(gpointer user_data) {
    GtkWidget *popover = GTK_WIDGET(user_data);
    if (gtk_widget_get_parent(popover) != NULL) {
        gtk_widget_unparent(popover);
    }
    g_object_unref(popover);
    return G_SOURCE_REMOVE;
}

void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *where) {
    GtkWidget *parent = [view _peer];
    if (!parent) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-context-view", (void *)CFBridgingRetain(view), _cr_cf_release_cb);
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter, [NSMutableSet setWithCapacity:8]);

    GtkWidget *popover = gtk_popover_menu_new_from_model(G_MENU_MODEL(gmenu));
    gtk_popover_set_has_arrow(GTK_POPOVER(popover), FALSE);
    gtk_widget_set_halign(popover, GTK_ALIGN_START);
    gtk_widget_insert_action_group(popover, CR_CONTEXT_ACTIONS, G_ACTION_GROUP(group));
    gtk_widget_set_parent(popover, parent);

    if (where) {
        /* the popover is a child of the view's widget: give it the point in that widget's space */
        NSPoint at = [view _gtkPointFromViewPoint:*where];
        GdkRectangle rect = { (int)at.x, (int)at.y, 1, 1 };
        gtk_popover_set_pointing_to(GTK_POPOVER(popover), &rect);
    }

    /* Run modally until the menu closes, matching AppKit (callers may show a temporary highlight
       around popUpContextMenu: and tear it down once this call returns). */
    g_object_ref(popover);
    _CRContextMenuState st = { g_main_loop_new(NULL, FALSE), NO };
    gulong closedId = g_signal_connect(popover, "closed", G_CALLBACK(_cr_context_menu_closed_cb), &st);
    gulong destroyId = g_signal_connect(popover, "destroy", G_CALLBACK(_cr_context_menu_closed_cb), &st);

    gtk_popover_popup(GTK_POPOVER(popover));
    if (!st.closed) _CRNestedLoopRun(st.loop);

    if (g_signal_handler_is_connected(popover, closedId)) {
        g_signal_handler_disconnect(popover, closedId);
    }
    if (g_signal_handler_is_connected(popover, destroyId)) {
        g_signal_handler_disconnect(popover, destroyId);
    }
    g_main_loop_unref(st.loop);

    g_idle_add(_cr_popover_cleanup_idle, popover);
    g_object_unref(gmenu);
    g_object_unref(group);
}
#endif /* CR_GTK == 4 */

/* --- Menu bar --- */

/* The submenu of the main menu which the index-th item of the bar opens: the bar has an item for each item of the main
   menu which is shown (_CRMenuEnumerate), in order */
static NSMenu *_cr_menubar_submenu_at(gpointer group, int index) {
    void *rootPtr = g_object_get_data(G_OBJECT(group), "cr-root-menu");
    if (!rootPtr || index < 0) return nil;
    for (NSMenuItem *mi in ((__bridge NSMenu *)rootPtr).itemArray) {
        if (mi.isHidden || mi.isSeparatorItem || _CRMenuItemUnavailable(mi)) continue;
        if (index-- == 0) return mi.submenu;
    }
    return nil;
}

/* A menu of the bar opened (the GTK 3 item was selected, the GTK 4 popover shown) or closed: its delegate hears of
   it (menuWillOpen:, menuDidClose:), once for each opening; the object remembers the menu which is open */
static void _cr_menubar_menu_opened(GObject *object, gpointer group, int index) {
    NSMenu *menu = _cr_menubar_submenu_at(group, index);
    if (!menu || g_object_get_data(object, "cr-menu-open")) return;
    g_object_set_data_full(object, "cr-menu-open", (void *)CFBridgingRetain(menu), _cr_cf_release_cb);
    _CRMenuWillOpen(menu);
}

static void _cr_menubar_menu_closed(GObject *object) {
    void *open = g_object_get_data(object, "cr-menu-open");
    if (!open) return;
    NSMenu *menu = (__bridge NSMenu *)open; /* (kept by this reference when the data lets go of it) */
    g_object_set_data(object, "cr-menu-open", NULL);
    _CRMenuDidClose(menu);
}

#if CR_GTK == 3
/* The press reaches the menu bar's own event window before the bar opens a menu (the handler runs before the class
   handler of the signal); the bar is not a toplevel, so a capture gesture would never see it */
static gboolean _cr_menubar_pressed_cb(GtkWidget *bar, GdkEvent *event, gpointer user_data) {
    (void)bar; (void)event;
    g_object_set_data(G_OBJECT(user_data), "cr-last-refresh-time", GUINT_TO_POINTER(gtk_get_current_event_time()));
    _cr_menu_refresh_group(user_data);
    return GDK_EVENT_PROPAGATE;
}

/* A menu of the bar is also opened without a press: F10 and Alt+mnemonic select the first item or the one of the
   mnemonic, and moving along the bar with the arrow keys or the pointer selects the next. The item emits "select"
   before its menu is shown, so the validation is done there. The press that selects an item (the "select" follows
   the press, with the same event time) has validated already, so it is not done twice. */
static void _cr_menubar_item_selected_cb(GtkMenuItem *item, gpointer user_data) {
    (void)item;
    guint32 now = gtk_get_current_event_time();
    guint32 last = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(user_data), "cr-last-refresh-time"));
    if (now != 0 && now == last) return;
    g_object_set_data(G_OBJECT(user_data), "cr-last-refresh-time", GUINT_TO_POINTER(now));
    _cr_menu_refresh_group(user_data);
}

/* The menu of an item of the bar opens when the item is selected, and closes when it is not any more */
static void _cr_menubar_item_opened_cb(GtkMenuItem *item, gpointer user_data) {
    GtkWidget *bar = gtk_widget_get_parent(GTK_WIDGET(item));
    if (!bar) return;
    GList *children = gtk_container_get_children(GTK_CONTAINER(bar));
    int index = g_list_index(children, item);
    g_list_free(children);
    _cr_menubar_menu_opened(G_OBJECT(item), user_data, index);
}

static void _cr_menubar_item_closed_cb(GtkMenuItem *item, gpointer user_data) {
    (void)user_data;
    _cr_menubar_menu_closed(G_OBJECT(item));
}

static void _cr_menubar_connect_item_cb(GtkWidget *widget, gpointer user_data) {
    if (GTK_IS_MENU_ITEM(widget)) {
        g_signal_connect(widget, "select", G_CALLBACK(_cr_menubar_item_selected_cb), user_data);
        g_signal_connect_after(widget, "select", G_CALLBACK(_cr_menubar_item_opened_cb), user_data);
        g_signal_connect(widget, "deselect", G_CALLBACK(_cr_menubar_item_closed_cb), user_data);
    }
}
#else
static void _cr_menubar_pressed_cb(GtkGestureClick *gesture, gint n_press, gdouble x, gdouble y, gpointer user_data) {
    (void)gesture; (void)n_press; (void)x; (void)y;
    _cr_menu_refresh_group(user_data);
}

/* Each item of a GTK 4 bar has its menu in a popover of its own */
static void _cr_menubar_popover_shown_cb(GtkWidget *popover, gpointer user_data) {
    _cr_menubar_menu_opened(G_OBJECT(popover), user_data,
                            GPOINTER_TO_INT(g_object_get_data(G_OBJECT(popover), "cr-bar-index")));
}

static void _cr_menubar_popover_hidden_cb(GtkWidget *popover, gpointer user_data) {
    (void)user_data;
    _cr_menubar_menu_closed(G_OBJECT(popover));
}

static GtkWidget *_cr_find_popover_menu(GtkWidget *widget) {
    if (GTK_IS_POPOVER_MENU(widget)) return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = _cr_find_popover_menu(c);
        if (found) return found;
    }
    return NULL;
}

static void _cr_menubar_connect_popovers(GtkWidget *bar, gpointer group) {
    int index = 0;
    for (GtkWidget *item = gtk_widget_get_first_child(bar); item; item = gtk_widget_get_next_sibling(item), index++) {
        GtkWidget *popover = _cr_find_popover_menu(item);
        if (!popover) continue;
        g_object_set_data(G_OBJECT(popover), "cr-bar-index", GINT_TO_POINTER(index));
        g_signal_connect(popover, "show", G_CALLBACK(_cr_menubar_popover_shown_cb), group);
        g_signal_connect(popover, "hide", G_CALLBACK(_cr_menubar_popover_hidden_cb), group);
    }
}
#endif

GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget) {
    if (!menu || !actionTargetWidget) return NULL;
    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-root-menu", (void *)CFBridgingRetain(menu), _cr_cf_release_cb);
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter, [NSMutableSet setWithCapacity:8]);
    gtk_widget_insert_action_group(actionTargetWidget, CR_BAR_ACTIONS, G_ACTION_GROUP(group));
#if CR_GTK == 3
    GtkWidget *bar = gtk_menu_bar_new_from_model(G_MENU_MODEL(gmenu));
#else
    GtkWidget *bar = gtk_popover_menu_bar_new_from_model(G_MENU_MODEL(gmenu));
#endif
    g_object_unref(gmenu);
    /* the items are validated again when the bar is pressed, before a menu opens (the other menus then open on
       hover with what was validated at that press) */
    g_object_set_data_full(G_OBJECT(bar), "cr-group", group, g_object_unref);
#if CR_GTK == 3
    gtk_widget_add_events(bar, GDK_BUTTON_PRESS_MASK);
    g_signal_connect(bar, "button-press-event", G_CALLBACK(_cr_menubar_pressed_cb), group);
    gtk_container_forall(GTK_CONTAINER(bar), _cr_menubar_connect_item_cb, group);
#else
    GtkGesture *press = gtk_gesture_click_new();
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(press), GTK_PHASE_CAPTURE);
    g_signal_connect(press, "pressed", G_CALLBACK(_cr_menubar_pressed_cb), group);
    gtk_widget_add_controller(bar, GTK_EVENT_CONTROLLER(press));
    _cr_menubar_connect_popovers(bar, group);
#endif
    gtk_widget_set_hexpand(bar, TRUE);
    return bar;
}
