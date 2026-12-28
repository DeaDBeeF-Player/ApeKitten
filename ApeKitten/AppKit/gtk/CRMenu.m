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

static void _cr_cf_release_cb(gpointer data) {
    (void)CFBridgingRelease(data);
}

/* The item an action stands for, kept by the action */
static void _cr_menu_action_set_item(GSimpleAction *action, NSMenuItem *item) {
    g_object_set_data_full(G_OBJECT(action), "cr-item", (void *)CFBridgingRetain(item), _cr_cf_release_cb);
}

static void _cr_menu_action_activate_cb(GSimpleAction *action, GVariant *param, gpointer user_data) {
    (void)param; (void)user_data;
    GSimpleActionGroup *group = g_object_get_data(G_OBJECT(action), "cr-group");
    /* (a strong reference: the action can run a modal session, in which the menus are brought up to date) */
    NSMenuItem *item = (__bridge NSMenuItem *)g_object_get_data(G_OBJECT(action), "cr-item");
    if (item) _CRMenuItemPerform(item, _cr_menu_context_view(group));
}

/* The accelerator GTK shows for an item's key equivalent (_CRMenuItemKey), NULL if it has none */
static char *_cr_item_accel_name(NSMenuItem *item) {
    CRKey key; NSEventModifierFlags flags;
    if (!_CRMenuItemKey(item, &key, &flags)) return NULL;
    return gtk_accelerator_name(_CRGdkKeyvalFromKey(key), _CRGdkStateFromModifierFlags(flags));
}

typedef struct _CRMenuNode _CRMenuNode;

/* What was put into the GMenu for an item, to bring it up to date before a menu is shown */
typedef struct {
    void *item;           /* NSMenuItem, retained */
    BOOL startsGroup;     /* the first item of a section after another one */
    GMenu *section;       /* the section that holds the entry (referenced) */
    guint position;
    char *title;          /* as the item (or its submenu) has it */
    _CRMenuNode *submenu; /* of an item which opens a submenu */
    char *submenuLabel;   /* its title made unique */
    GSimpleAction *action; /* what the item does; of one with a submenu only its enabled state (GTK 4) or NULL */
    char *actName;
    char *fullAction;
    char *accel;
    BOOL checked;
} _CRMenuEntry;

/* A menu as it was built: the model GTK shows, which follows when it is changed, and what is in it */
struct _CRMenuNode {
    GMenu *gmenu;
    GArray *entries;
};

static GSimpleAction *_cr_menu_make_action(GSimpleActionGroup *group, const char *actName, NSMenuItem *item, BOOL checked) {
    /* A stateful boolean action with TRUE draws a checkmark in GtkPopoverMenu; a stateless action draws no
       indicator at all (avoiding empty checkboxes on ordinary items and unchecked toggle items, matching AppKit). */
    GSimpleAction *act = checked
        ? g_simple_action_new_stateful(actName, NULL, g_variant_new_boolean(TRUE))
        : g_simple_action_new(actName, NULL);
    g_simple_action_set_enabled(act, item.isEnabled ? TRUE : FALSE);
    g_object_set_data(G_OBJECT(act), "cr-group", group); /* the group owns the action */
    _cr_menu_action_set_item(act, item);
    g_signal_connect(act, "activate", G_CALLBACK(_cr_menu_action_activate_cb), NULL);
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

static _CRMenuNode *_cr_menu_node_new(void) {
    _CRMenuNode *node = g_new0(_CRMenuNode, 1);
    node->gmenu = g_menu_new();
    node->entries = g_array_new(FALSE, TRUE, sizeof(_CRMenuEntry));
    return node;
}

static void _cr_menu_node_free(_CRMenuNode *node, GSimpleActionGroup *group);

/* Forgets the entries of a node; their actions leave the group (NULL: the group itself goes away) */
static void _cr_menu_node_clear(_CRMenuNode *node, GSimpleActionGroup *group) {
    for (guint i = 0; i < node->entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, i);
        if (e->submenu) _cr_menu_node_free(e->submenu, group);
        if (group && e->actName) g_action_map_remove_action(G_ACTION_MAP(group), e->actName);
        (void)CFBridgingRelease(e->item);
        g_object_unref(e->section);
        g_free(e->title);
        g_free(e->submenuLabel);
        g_free(e->actName);
        g_free(e->fullAction);
        g_free(e->accel);
    }
    g_array_set_size(node->entries, 0);
}

static void _cr_menu_node_free(_CRMenuNode *node, GSimpleActionGroup *group) {
    _cr_menu_node_clear(node, group);
    g_array_free(node->entries, TRUE);
    g_object_unref(node->gmenu);
    g_free(node);
}

static void _cr_menu_root_node_free_cb(gpointer data) {
    _cr_menu_node_free(data, NULL);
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

/* A name for the action of an entry: the kind and a number. A number is not used again in the group, so an entry never
   gets the action of one which has gone. */
static char *_cr_menu_next_name(GSimpleActionGroup *group, const char *kind) {
    char *counter = g_strdup_printf("cr-next-%s", kind);
    int number = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(group), counter));
    g_object_set_data(G_OBJECT(group), counter, GINT_TO_POINTER(number + 1));
    g_free(counter);
    return g_strdup_printf("%s%d", kind, number);
}

/* Puts the items of a menu, with its submenus, into an empty node. updated: the delegates have been asked already.
   Both versions draw the top-level items of a menu bar from the label of the submenu entries of the model, and an empty
   label is an empty title in the bar (_CRMenuSubmenuTitle names every one). */
static void _cr_menu_node_fill(_CRMenuNode *node, NSMenu *menu, GSimpleActionGroup *group,
                               NSMutableSet<NSString *> *submenuTitles, BOOL updated) {
    __block GMenu *section = g_menu_new();
#if CR_GTK == 4
    BOOL inBar = node == g_object_get_data(G_OBJECT(group), "cr-root-node") && !_cr_menu_context_view(group);
#endif
    void (^add)(NSMenuItem *, BOOL) = ^(NSMenuItem *item, BOOL startsGroup) {
#if CR_GTK == 4
        /* the bar of GTK 4 has nothing but menus: an item without one does not show there, and GTK warns about it */
        if (inBar && !item.submenu) return;
#endif
        if (startsGroup) {
            g_menu_append_section(node->gmenu, NULL, G_MENU_MODEL(section));
            g_object_unref(section);
            section = g_menu_new();
        }
        _CRMenuEntry entry = { 0 };
        entry.item = (void *)CFBridgingRetain(item);
        entry.startsGroup = startsGroup;
        if (item.submenu) {
            NSString *title = _CRMenuSubmenuTitle(menu, item);
            /* reserved before the submenu's own items, so the outer of two equal labels stays as it is */
            NSString *unique = _cr_unique_submenu_title(title, submenuTitles);
            entry.title = g_strdup([title UTF8String]);
            entry.submenuLabel = g_strdup([unique UTF8String]);
            entry.submenu = _cr_menu_node_new();
            _cr_menu_node_fill(entry.submenu, item.submenu, group, submenuTitles, updated);
            char *label = _cr_menu_model_label(entry.submenuLabel);
            GMenuItem *mi = g_menu_item_new_submenu(label, G_MENU_MODEL(entry.submenu->gmenu));
            g_free(label);
#if CR_GTK == 4
            /* an action which does nothing, for its enabled state: GTK 4 draws the item of a disabled one grey and does
               not open its submenu (GTK 3 has no such thing, and no version has it for the items of the bar) */
            if (!inBar) {
                entry.actName = _cr_menu_next_name(group, "submenu");
                entry.fullAction = g_strdup_printf("%s.%s", _cr_menu_action_prefix(group), entry.actName);
                entry.action = g_simple_action_new(entry.actName, NULL);
                g_simple_action_set_enabled(entry.action, item.isEnabled ? TRUE : FALSE);
                g_action_map_add_action(G_ACTION_MAP(group), G_ACTION(entry.action));
                g_object_unref(entry.action); /* the group keeps it */
                g_menu_item_set_action_and_target_value(mi, entry.fullAction, NULL);
            }
#endif
            g_menu_append_item(section, mi);
            g_object_unref(mi);
        } else {
            entry.actName = _cr_menu_next_name(group, "item");
            entry.fullAction = g_strdup_printf("%s.%s", _cr_menu_action_prefix(group), entry.actName);
            _CRMenuItemValidate(item, _cr_menu_context_view(group));
            entry.checked = (item.state != NSControlStateValueOff);
            entry.action = _cr_menu_make_action(group, entry.actName, item, entry.checked);
            entry.title = g_strdup([item.title UTF8String]);
            entry.accel = _cr_item_accel_name(item);
            _cr_menu_put_item(section, -1, entry.title, entry.fullAction, entry.accel);
        }
        entry.section = g_object_ref(section);
        entry.position = (guint)g_menu_model_get_n_items(G_MENU_MODEL(section)) - 1;
        g_array_append_val(node->entries, entry);
    };
    if (updated) _CRMenuEnumerateUpdated(menu, add);
    else _CRMenuEnumerate(menu, add);
    if (g_menu_model_get_n_items(G_MENU_MODEL(section)) > 0) {
        g_menu_append_section(node->gmenu, NULL, G_MENU_MODEL(section));
    }
    g_object_unref(section);
}

/* The model of a menu, with its actions in the group, which keeps what was built; the caller does not own it */
static GMenuModel *_cr_menu_build(NSMenu *menu, GSimpleActionGroup *group) {
    _CRMenuNode *root = _cr_menu_node_new();
    g_object_set_data_full(G_OBJECT(group), "cr-root-node", root, _cr_menu_root_node_free_cb);
    _cr_menu_node_fill(root, menu, group, [NSMutableSet setWithCapacity:8], NO);
    return G_MENU_MODEL(root->gmenu);
}

/* --- Bringing the menus up to date --- */

static void _cr_menu_collect_submenu_labels(_CRMenuNode *node, NSMutableSet<NSString *> *labels) {
    for (guint i = 0; i < node->entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, i);
        if (!e->submenu) continue;
        [labels addObject:@(e->submenuLabel)];
        _cr_menu_collect_submenu_labels(e->submenu, labels);
    }
}

/* Whether the entries of a node can stand for these items: as many, in the same groups, with the same submenus and key
   equivalents. They need not be the same objects: a delegate which fills its menu anew makes others each time. */
static BOOL _cr_menu_node_fits(_CRMenuNode *node, NSMenu *menu, NSArray<NSMenuItem *> *items, NSIndexSet *groupStarts) {
    if (items.count != node->entries->len) return NO;
    for (guint i = 0; i < node->entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, i);
        NSMenuItem *item = items[i];
        if (e->startsGroup != [groupStarts containsIndex:i] || (e->submenu != NULL) != (item.submenu != nil)) return NO;
        if (e->submenu) {
            if (g_strcmp0(e->title, [_CRMenuSubmenuTitle(menu, item) UTF8String]) != 0) return NO;
        } else {
            char *accel = _cr_item_accel_name(item);
            BOOL same = g_strcmp0(accel, e->accel) == 0;
            g_free(accel);
            if (!same) return NO;
        }
    }
    return YES;
}

static void _cr_menu_entry_refresh(_CRMenuEntry *e, NSMenuItem *item, GSimpleActionGroup *group) {
    _CRMenuItemValidate(item, _cr_menu_context_view(group));
    BOOL checked = (item.state != NSControlStateValueOff);
    if (checked != e->checked) {
        e->action = _cr_menu_make_action(group, e->actName, item, checked);
        e->checked = checked;
    } else {
        _cr_menu_action_set_item(e->action, item);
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

/* Takes the items out of the model, those of the submenus first: GTK 4 has the pages of all submenus in one stack and
   removes the page of a submenu item when the item goes, but not those of the submenus in it */
static void _cr_menu_node_empty_model(_CRMenuNode *node) {
    for (guint i = 0; i < node->entries->len; i++) {
        _CRMenuNode *submenu = g_array_index(node->entries, _CRMenuEntry, i).submenu;
        if (submenu) _cr_menu_node_empty_model(submenu);
    }
    g_menu_remove_all(node->gmenu);
}

/* Brings what was built from a menu up to date. Only a menu which has other items than before is filled again, in
   place: GTK follows the model, and a menu which is open stays open. The items of the bar itself (root) stay as they
   are, one of them is just being opened. */
static void _cr_menu_node_refresh(_CRMenuNode *node, NSMenu *menu, GSimpleActionGroup *group, _CRMenuNode *root) {
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    if (node == root) {
        for (guint i = 0; i < node->entries->len; i++) {
            [items addObject:(__bridge NSMenuItem *)g_array_index(node->entries, _CRMenuEntry, i).item];
        }
    } else {
        NSMutableIndexSet *groupStarts = [NSMutableIndexSet indexSet];
        _CRMenuEnumerateUpdated(menu, ^(NSMenuItem *item, BOOL startsGroup) {
            if (startsGroup) [groupStarts addIndex:items.count];
            [items addObject:item];
        });
        if (!_cr_menu_node_fits(node, menu, items, groupStarts)) {
            _cr_menu_node_empty_model(node);
            _cr_menu_node_clear(node, group);
            NSMutableSet<NSString *> *labels = [NSMutableSet set];
            _cr_menu_collect_submenu_labels(root, labels);
            _cr_menu_node_fill(node, menu, group, labels, YES);
            return;
        }
    }
    for (guint i = 0; i < node->entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, i);
        NSMenuItem *item = items[i];
        if (e->item != (__bridge void *)item) {
            (void)CFBridgingRelease(e->item);
            e->item = (void *)CFBridgingRetain(item);
        }
        if (e->submenu && e->action) g_simple_action_set_enabled(e->action, item.isEnabled ? TRUE : FALSE);
        if (!e->submenu) _cr_menu_entry_refresh(e, item, group);
        else if (item.submenu) _cr_menu_node_refresh(e->submenu, item.submenu, group, root);
    }
}

/* Asks the delegates and validates every item again: the menus have the items, titles, check marks and enabled states
   which the program gives them now */
static void _cr_menu_refresh_group(GSimpleActionGroup *group) {
    g_object_ref(group);
    NSMenu *menu = (__bridge NSMenu *)g_object_get_data(G_OBJECT(group), "cr-root-menu");
    _CRMenuNode *root = g_object_get_data(G_OBJECT(group), "cr-root-node");
    _CRMenuRefreshBegin(menu);
    if (menu && root) _cr_menu_node_refresh(root, menu, group, root);
    _CRMenuRefreshEnd();
    g_object_unref(group);
}

NSString *_crb_menu_program_name(void) {
    const char *name = g_get_prgname();
    return name ? @(name) : nil;
}

/* --- The menus of the bar which are open ---
   The object of a menu of the bar (GTK 3: the item, GTK 4: its popover) remembers the menu while it is open, and the
   submenus which are open in it, the outer ones first */

static NSArray<NSMenu *> *_cr_bar_submenus(GObject *object) {
    return (__bridge NSArray<NSMenu *> *)g_object_get_data(object, "cr-open-submenus");
}

static void _cr_bar_submenus_are_open(GObject *object, NSArray<NSMenu *> *chain) {
    if (!g_object_get_data(object, "cr-menu-open")) return; /* what GTK takes down after the menu closed */
    NSArray<NSMenu *> *open = _cr_bar_submenus(object);
    g_object_set_data_full(object, "cr-open-submenus", chain.count ? (void *)CFBridgingRetain([chain copy]) : NULL,
                           chain.count ? _cr_cf_release_cb : NULL);
    _CRSubmenusChanged(open, chain);
}

/* A submenu which is a widget of its own, shown and hidden: a GtkMenu (GTK 3), or a popover in the popover of a menu of
   the bar (GTK 4, whose context menus have pages instead). The submenus from the outermost one to this one; *bar is the
   object of the menu of the bar they are in, or NULL (in a context menu). */
static NSArray<NSMenu *> *_cr_submenu_chain(GtkWidget *submenu, GObject **bar) {
    NSMutableArray<NSMenu *> *chain = [NSMutableArray array];
    *bar = NULL;
    for (GtkWidget *w = submenu; w;) {
        void *menu = g_object_get_data(G_OBJECT(w), "cr-submenu");
#if CR_GTK == 3
        GtkWidget *item = gtk_menu_get_attach_widget(GTK_MENU(w));
        GtkWidget *around = item ? gtk_widget_get_parent(item) : NULL;
        if (!menu) { /* the context menu itself, or the menu of the item of the bar */
            if (around && GTK_IS_MENU_BAR(around)) *bar = G_OBJECT(item);
            break;
        }
        if (around && !GTK_IS_MENU(around)) around = NULL;
#else
        GtkWidget *parent = gtk_widget_get_parent(w);
        GtkWidget *around = parent ? gtk_widget_get_ancestor(parent, GTK_TYPE_POPOVER_MENU) : NULL;
        if (!menu) {
            *bar = G_OBJECT(w);
            break;
        }
#endif
        [chain insertObject:(__bridge NSMenu *)menu atIndex:0];
        w = around;
    }
    return chain;
}

static void _cr_submenu_shown_cb(GtkWidget *submenu, gpointer user_data) {
    (void)user_data;
    GObject *bar;
    NSArray<NSMenu *> *chain = _cr_submenu_chain(submenu, &bar);
    if (bar) _cr_bar_submenus_are_open(bar, chain);
    else _CRContextSubmenusAreOpen(chain);
}

static void _cr_submenu_hidden_cb(GtkWidget *submenu, gpointer user_data) {
    (void)user_data;
    void *menu = g_object_get_data(G_OBJECT(submenu), "cr-submenu");
    if (!menu) return;
    GObject *bar;
    (void)_cr_submenu_chain(submenu, &bar);
    if (!bar) {
        _CRContextSubmenuClosed((__bridge NSMenu *)menu);
        return;
    }
    NSArray<NSMenu *> *open = _cr_bar_submenus(bar);
    for (NSUInteger i = 0; i < open.count; i++) {
        if (open[i] != (__bridge NSMenu *)menu) continue;
        _cr_bar_submenus_are_open(bar, [open subarrayWithRange:NSMakeRange(0, i)]);
        return;
    }
}

/* The widget of a submenu tells when it opens and closes. (Called again for a menu of the bar each time it opens: it may
   have other items then, and the same widget may stand for another submenu.) */
static void _cr_menu_connect_submenu(GtkWidget *widget, NSMenu *submenu) {
    BOOL connected = g_object_get_data(G_OBJECT(widget), "cr-submenu") != NULL;
    g_object_set_data_full(G_OBJECT(widget), "cr-submenu", (void *)CFBridgingRetain(submenu), _cr_cf_release_cb);
    if (connected) return;
    g_signal_connect(widget, "show", G_CALLBACK(_cr_submenu_shown_cb), NULL);
    g_signal_connect(widget, "hide", G_CALLBACK(_cr_submenu_hidden_cb), NULL);
}

/* A rectangle of the view in the coordinates of its widget */
static GdkRectangle _cr_widget_rect_of_view_rect(NSView *view, NSRect rect) {
    NSPoint a = [view _gtkPointFromViewPoint:rect.origin];
    NSPoint b = [view _gtkPointFromViewPoint:NSMakePoint(NSMaxX(rect), NSMaxY(rect))];
    GdkRectangle r = { (int)a.x, (int)MIN(a.y, b.y), MAX((int)(b.x - a.x), 1), MAX((int)fabs(b.y - a.y), 1) };
    return r;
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

/* The items of a GtkMenu made from the model of a node are those of the node, in order, with separators between them */
static void _cr_menu_connect_submenus(GtkWidget *gtkMenu, _CRMenuNode *node) {
    GList *children = gtk_container_get_children(GTK_CONTAINER(gtkMenu));
    guint index = 0;
    for (GList *l = children; l && index < node->entries->len; l = l->next) {
        if (GTK_IS_SEPARATOR_MENU_ITEM(l->data)) continue;
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, index++);
        GtkWidget *submenu = e->submenu ? gtk_menu_item_get_submenu(GTK_MENU_ITEM(l->data)) : NULL;
        if (!submenu) continue;
        _cr_menu_connect_submenu(submenu, ((__bridge NSMenuItem *)e->item).submenu);
        _cr_menu_connect_submenus(submenu, e->submenu);
    }
    g_list_free(children);
}

void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *where, const NSRect *beside) {
    GtkWidget *parent = [view _peer];
    GdkWindow *window = parent ? gtk_widget_get_window(parent) : NULL;
    if (!window || !gtk_widget_get_mapped(parent)) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-context-view", (void *)CFBridgingRetain(view), _cr_cf_release_cb);
    GMenuModel *model = _cr_menu_build(menu, group);
    if (g_menu_model_get_n_items(model) == 0) {
        g_object_unref(group);
        return;
    }

    GtkWidget *gtkMenu = gtk_menu_new_from_model(model);
    g_object_ref_sink(gtkMenu);
    gtk_widget_insert_action_group(gtkMenu, CR_CONTEXT_ACTIONS, G_ACTION_GROUP(group));
    gtk_menu_attach_to_widget(GTK_MENU(gtkMenu), parent, NULL);
    _cr_menu_connect_submenus(gtkMenu, g_object_get_data(G_OBJECT(group), "cr-root-node"));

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
    } else if (beside) {
        GdkRectangle in = _cr_widget_rect_of_view_rect(view, *beside);
        GdkRectangle rect = _cr_widget_rect_in_window(parent, in.x, in.y, in.width, in.height);
        gtk_menu_popup_at_rect(GTK_MENU(gtkMenu), window, &rect, GDK_GRAVITY_SOUTH_WEST, GDK_GRAVITY_NORTH_WEST, trigger);
        /* (as GTK does it for the menus of its own widgets) */
        gtk_menu_shell_select_first(GTK_MENU_SHELL(gtkMenu), FALSE);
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

/* The submenus which lead to the page of this name, the outer ones first; NO if the node has no such page */
static BOOL _cr_menu_node_path(_CRMenuNode *node, const char *page, NSMutableArray<NSMenu *> *path) {
    for (guint i = 0; i < node->entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, i);
        NSMenu *submenu = e->submenu ? ((__bridge NSMenuItem *)e->item).submenu : nil;
        if (!submenu) continue;
        char *label = _cr_menu_model_label(e->submenuLabel); /* what GTK names the page */
        BOOL found = strcmp(label, page) == 0;
        g_free(label);
        [path addObject:submenu];
        if (found || _cr_menu_node_path(e->submenu, page, path)) return YES;
        [path removeLastObject];
    }
    return NO;
}

/* The popover shows one menu at a time: the page of a submenu takes the place of the menu it is in ("main": the context
   menu itself), which stays open for the delegates */
static void _cr_context_menu_page_cb(GObject *popover, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    char *page = NULL;
    g_object_get(popover, "visible-submenu", &page, NULL);
    _CRMenuNode *root = g_object_get_data(G_OBJECT(user_data), "cr-root-node");
    NSMutableArray<NSMenu *> *path = [NSMutableArray array];
    if (page && root) _cr_menu_node_path(root, page, path);
    g_free(page);
    _CRContextSubmenusAreOpen(path);
}

static gboolean _cr_popover_cleanup_idle(gpointer user_data) {
    GtkWidget *popover = GTK_WIDGET(user_data);
    if (gtk_widget_get_parent(popover) != NULL) {
        gtk_widget_unparent(popover);
    }
    g_object_unref(popover);
    return G_SOURCE_REMOVE;
}

void _crb_menu_popup(NSMenu *menu, NSView *view, const NSPoint *where, const NSRect *beside) {
    GtkWidget *parent = [view _peer];
    if (!parent) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-context-view", (void *)CFBridgingRetain(view), _cr_cf_release_cb);
    GtkWidget *popover = gtk_popover_menu_new_from_model(_cr_menu_build(menu, group));
    gtk_popover_set_has_arrow(GTK_POPOVER(popover), FALSE);
    gtk_widget_set_halign(popover, GTK_ALIGN_START);
    gtk_widget_insert_action_group(popover, CR_CONTEXT_ACTIONS, G_ACTION_GROUP(group));
    /* a menu inside a native control (a slider) does not get the keys: it goes next to the control */
    GtkWidget *own = parent;
    if (_cr_widget_is_native_control(own) && gtk_widget_get_parent(own)) parent = gtk_widget_get_parent(own);
    gtk_widget_set_parent(popover, parent);

    if (where || beside) {
        /* the point or the rectangle in the space of the widget the popover is a child of */
        GdkRectangle rect = _cr_widget_rect_of_view_rect(view, beside ? *beside : NSMakeRect(where->x, where->y, 0, 0));
        double ax = rect.x, ay = rect.y;
        if (parent != own) _cr_gtk_translate_point(own, parent, ax, ay, &ax, &ay);
        rect.x = (int)ax;
        rect.y = (int)ay;
        gtk_popover_set_pointing_to(GTK_POPOVER(popover), &rect);
    }

    /* the tooltip of the view would come up over the menu: the pointer rests on the view, as far as GTK knows */
    GtkWidget *tipped = gtk_widget_get_has_tooltip(own) ? g_object_ref(own) : NULL;
    if (tipped) gtk_widget_set_has_tooltip(tipped, FALSE);

    /* Run modally until the menu closes, matching AppKit (callers may show a temporary highlight
       around popUpContextMenu: and tear it down once this call returns). */
    g_object_ref(popover);
    _CRContextMenuState st = { g_main_loop_new(NULL, FALSE), NO };
    gulong closedId = g_signal_connect(popover, "closed", G_CALLBACK(_cr_context_menu_closed_cb), &st);
    gulong destroyId = g_signal_connect(popover, "destroy", G_CALLBACK(_cr_context_menu_closed_cb), &st);
    gulong pageId = g_signal_connect(popover, "notify::visible-submenu", G_CALLBACK(_cr_context_menu_page_cb), group);

    gtk_popover_popup(GTK_POPOVER(popover));
    if (!st.closed) _CRNestedLoopRun(st.loop);
    if (tipped) {
        /* (the menu's action may have taken the text away; the text is GTK's own, not a copy) */
        gtk_widget_set_has_tooltip(tipped, gtk_widget_get_tooltip_text(tipped) != NULL);
        g_object_unref(tipped);
    }

    if (g_signal_handler_is_connected(popover, pageId)) {
        g_signal_handler_disconnect(popover, pageId);
    }
    if (g_signal_handler_is_connected(popover, closedId)) {
        g_signal_handler_disconnect(popover, closedId);
    }
    if (g_signal_handler_is_connected(popover, destroyId)) {
        g_signal_handler_disconnect(popover, destroyId);
    }
    g_main_loop_unref(st.loop);

    g_idle_add(_cr_popover_cleanup_idle, popover);
    g_object_unref(group);
}
#endif /* CR_GTK == 4 */

/* --- Menu bar --- */

/* The submenu of the main menu which the index-th item of the bar opens: the bar has an item for each item of the main
   menu which is shown (_CRMenuEnumerate), in order */
static NSMenu *_cr_menubar_submenu_at(gpointer group, int index) {
    void *rootPtr = g_object_get_data(G_OBJECT(group), "cr-root-menu");
    if (!rootPtr || index < 0) return nil;
    __block int left = index;
    __block NSMenu *submenu = nil;
    _CRMenuEnumerateUpdated((__bridge NSMenu *)rootPtr, ^(NSMenuItem *item, BOOL startsGroup) {
        (void)startsGroup;
        if (left-- == 0) submenu = item.submenu;
    });
    return submenu;
}

/* What was built from the menu of the index-th item of the bar, or NULL */
static _CRMenuNode *_cr_menubar_node_at(gpointer group, int index) {
    _CRMenuNode *root = g_object_get_data(G_OBJECT(group), "cr-root-node");
    if (!root || index < 0 || (guint)index >= root->entries->len) return NULL;
    return g_array_index(root->entries, _CRMenuEntry, index).submenu;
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
    _cr_bar_submenus_are_open(object, @[]);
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
    _CRMenuNode *node = _cr_menubar_node_at(user_data, index);
    GtkWidget *menu = gtk_menu_item_get_submenu(item);
    if (node && menu) _cr_menu_connect_submenus(menu, node);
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
        /* (a bar which goes away with an open menu) */
        g_signal_connect(widget, "destroy", G_CALLBACK(_cr_menubar_item_closed_cb), NULL);
    }
}
#else
static void _cr_menubar_pressed_cb(GtkGestureClick *gesture, gint n_press, gdouble x, gdouble y, gpointer user_data) {
    (void)gesture; (void)n_press; (void)x; (void)y;
    _cr_menu_refresh_group(user_data);
    g_object_set_data(G_OBJECT(user_data), "cr-last-press-ms", GUINT_TO_POINTER((guint)(g_get_monotonic_time() / 1000)));
}

static GtkWidget *_cr_find_popover_menu(GtkWidget *widget) {
    if (GTK_IS_POPOVER_MENU(widget)) return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = _cr_find_popover_menu(c);
        if (found) return found;
    }
    return NULL;
}

/* The buttons of the items in a menu, in order; those in the popover of a submenu, which is inside of its button, not */
static void _cr_menubar_collect_buttons(GtkWidget *widget, GPtrArray *buttons) {
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        if (g_strcmp0(G_OBJECT_TYPE_NAME(c), "GtkModelButton") == 0) g_ptr_array_add(buttons, c);
        else _cr_menubar_collect_buttons(c, buttons);
    }
}

/* The submenus in a menu of the bar are popovers of their own */
static void _cr_menubar_connect_submenus(GtkWidget *popover, _CRMenuNode *node) {
    GPtrArray *buttons = g_ptr_array_new();
    _cr_menubar_collect_buttons(popover, buttons);
    for (guint i = 0; i < node->entries->len && buttons->len == node->entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(node->entries, _CRMenuEntry, i);
        GtkWidget *submenu = e->submenu ? _cr_find_popover_menu(g_ptr_array_index(buttons, i)) : NULL;
        if (!submenu) continue;
        _cr_menu_connect_submenu(submenu, ((__bridge NSMenuItem *)e->item).submenu);
        _cr_menubar_connect_submenus(submenu, e->submenu);
    }
    g_ptr_array_free(buttons, TRUE);
}

/* Each item of a GTK 4 bar has its menu in a popover of its own. A menu is also opened without a press: from the
   keyboard, and when the pointer or the arrow keys move along the bar. The press that opens one (the same event, so a
   moment before) has brought it up to date already, so it is not done twice. */
static void _cr_menubar_popover_shown_cb(GtkWidget *popover, gpointer user_data) {
    guint pressed = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(user_data), "cr-last-press-ms"));
    if (!pressed || (guint)(g_get_monotonic_time() / 1000) - pressed > 100) _cr_menu_refresh_group(user_data);
    int index = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(popover), "cr-bar-index"));
    _cr_menubar_menu_opened(G_OBJECT(popover), user_data, index);
    _CRMenuNode *node = _cr_menubar_node_at(user_data, index);
    if (node) _cr_menubar_connect_submenus(popover, node);
}

static void _cr_menubar_popover_hidden_cb(GtkWidget *popover, gpointer user_data) {
    (void)user_data;
    _cr_menubar_menu_closed(G_OBJECT(popover));
}

static void _cr_menubar_connect_popovers(GtkWidget *bar, gpointer group) {
    int index = 0;
    for (GtkWidget *item = gtk_widget_get_first_child(bar); item; item = gtk_widget_get_next_sibling(item), index++) {
        GtkWidget *popover = _cr_find_popover_menu(item);
        if (!popover) continue;
        g_object_set_data(G_OBJECT(popover), "cr-bar-index", GINT_TO_POINTER(index));
        g_signal_connect(popover, "show", G_CALLBACK(_cr_menubar_popover_shown_cb), group);
        g_signal_connect(popover, "hide", G_CALLBACK(_cr_menubar_popover_hidden_cb), group);
        /* (a bar which goes away with an open menu) */
        g_signal_connect(popover, "destroy", G_CALLBACK(_cr_menubar_popover_hidden_cb), NULL);
    }
}
#endif

GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget) {
    if (!menu || !actionTargetWidget) return NULL;
    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-root-menu", (void *)CFBridgingRetain(menu), _cr_cf_release_cb);
    GMenuModel *model = _cr_menu_build(menu, group);
    gtk_widget_insert_action_group(actionTargetWidget, CR_BAR_ACTIONS, G_ACTION_GROUP(group));
#if CR_GTK == 3
    GtkWidget *bar = gtk_menu_bar_new_from_model(model);
#else
    GtkWidget *bar = gtk_popover_menu_bar_new_from_model(model);
#endif
    /* the menus are brought up to date when the bar is pressed, before a menu opens, and when one opens otherwise */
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
