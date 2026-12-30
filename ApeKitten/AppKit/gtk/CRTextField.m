/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Text fields on GTK (backend/_crb_control.h): a GtkLabel for a label, a GtkEntry or GtkSearchEntry for a field, and the
   Edit menu's actions on text widgets. For both versions. A field which is the cell of a table is an entry which is
   inert (the pointer goes through it to the table) until it is edited; the table decides about the clicks. */

#import "_cr_internal_gtk.h"
#import "../_CRModernMenu.h"
#import "../backend/_crb_image.h"
#import <objc/runtime.h>
#import <string.h>

/* every edit of the text by the user (the program's setStringValue: is told apart by the field) */
static void _cr_entry_changed_cb(GtkEditable *editable, gpointer user_data) {
    (void)editable;
    [(__bridge NSTextField *)user_data _textChangedByUser];
}

/* Return is a command of the field editor, insertNewline:, which the delegate has first: when it handles it, nothing
   else (end of editing, the action, the window's default button) happens. Connected before the other handlers. */
static void _cr_entry_command_cb(GtkEntry *entry, gpointer user_data) {
    if ([(__bridge NSTextField *)user_data _delegateDoesCommand:@selector(insertNewline:)]) {
        g_signal_stop_emission_by_name(entry, "activate");
    }
}

/* Return ends editing before the action is sent, as in AppKit */
static void _cr_entry_end_editing_cb(GtkEntry *entry, gpointer user_data) {
    /* the delegate may keep the edit going: then Return does nothing else (no action, no default button) */
    if (![(__bridge NSTextField *)user_data _endEditingByReturn]) g_signal_stop_emission_by_name(entry, "activate");
}

static void _cr_entry_activate_cb(GtkEntry *entry, gpointer user_data) {
    (void)entry;
    [(__bridge NSTextField *)user_data _sendFieldAction];
}

/* In the cell of a table the table has the focus again */
static void _cr_entry_returned_cb(GtkEntry *entry, gpointer user_data) {
    (void)entry;
    [(__bridge NSTextField *)user_data _returnPressed];
}

#if CR_GTK == 4
static void _cr_entry_set_delegate_interactive(GtkWidget *entry, gboolean interactive) {
    if (!entry || !GTK_IS_EDITABLE(entry)) return;
    GtkEditable *del = gtk_editable_get_delegate(GTK_EDITABLE(entry));
    if (del && GTK_IS_WIDGET(del)) {
        gtk_widget_set_can_target(GTK_WIDGET(del), interactive);
        gtk_widget_set_can_focus(GTK_WIDGET(del), interactive);
    }
    /* GtkEntry's own click gesture (for its icons) claims every press that lands on the entry: only an entry being
       edited needs it. */
    GListModel *controllers = gtk_widget_observe_controllers(entry);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_GESTURE_CLICK(c)) {
            gtk_event_controller_set_propagation_phase(c, interactive ? GTK_PHASE_BUBBLE : GTK_PHASE_NONE);
        }
        g_object_unref(c);
    }
    g_object_unref(controllers);
}
#else
/* GTK 3: a GtkEntry is its own editable and has no windows of its own besides its text area (and icon windows), which
   are children of the window of its parent and take every pointer event over the entry. An inert entry (a table cell
   which is not being edited, static text) gets those windows set to pass-through: GDK then gives the event to the
   window below, so the table is clicked, and the entry neither takes the focus nor shows a caret. The windows are made
   again when the entry is realized again, so the state is kept on the widget. */
static int _cr_entry_pass_through_windows(GdkWindow *parent, GtkWidget *entry, gboolean pass) {
    int n = 0;
    gpointer data = NULL;
    gdk_window_get_user_data(parent, &data);
    if (data == (gpointer)entry) {
        gdk_window_set_pass_through(parent, pass);
        n++;
    }
    GList *children = gdk_window_get_children(parent);
    for (GList *l = children; l; l = l->next) {
        data = NULL;
        gdk_window_get_user_data(l->data, &data);
        if (data == (gpointer)entry) {
            gdk_window_set_pass_through(l->data, pass);
            n++;
        }
    }
    g_list_free(children);
    return n;
}

static void _cr_entry_apply_inert(GtkWidget *entry) {
    GdkWindow *w = gtk_widget_get_window(entry);
    if (!w) return;
    _cr_entry_pass_through_windows(w, entry, g_object_get_data(G_OBJECT(entry), CR_ENTRY_INERT_KEY) != NULL);
}

static void _cr_entry_realize_cb(GtkWidget *entry, gpointer ud) {
    (void)ud;
    _cr_entry_apply_inert(entry);
}

static void _cr_entry_set_delegate_interactive(GtkWidget *entry, gboolean interactive) {
    if (!entry || !GTK_IS_ENTRY(entry)) return;
    g_object_set_data(G_OBJECT(entry), CR_ENTRY_INERT_KEY, interactive ? NULL : GINT_TO_POINTER(1));
    _cr_entry_apply_inert(entry);
}
#endif

#if CR_GTK == 4
static void _cr_cell_focus_leave_cb(GtkEventControllerFocus *c, gpointer ud) {
    (void)c;
    [(__bridge NSTextField *)ud _peerUnfocused];
}

static void _cr_entry_focus_entered(GtkWidget *entry);

static void _cr_field_focus_enter_cb(GtkEventControllerFocus *c, gpointer ud) {
    _cr_entry_focus_entered(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c)));
    [(__bridge NSTextField *)ud _peerFocused];
}
#else
/* Object data of a text widget at which GTK's picker of emoji is open (_cr_text_focus_will_move) */
#define CR_PICKER_KEY "cr-emoji-picker"

static BOOL _cr_entry_lends_focus(GtkWidget *entry) {
    return g_object_get_data(G_OBJECT(entry), CR_FOCUS_LENT_KEY) || g_object_get_data(G_OBJECT(entry), CR_PICKER_KEY);
}

/* losing the keyboard focus ends editing, as the focus controller's "leave" does on GTK 4. Not while a field of a popup
   has borrowed the caret, or the picker of emoji is open: this one is still the first responder of its window. */
static gboolean _cr_entry_focus_out_cb(GtkWidget *entry, GdkEvent *event, gpointer ud) {
    (void)event;
    if (_cr_entry_lends_focus(entry)) return FALSE;
    [(__bridge NSTextField *)ud _peerUnfocused];
    return FALSE;
}

static gboolean _cr_entry_focus_in_cb(GtkWidget *entry, GdkEvent *event, gpointer ud) {
    (void)event;
    if (_cr_entry_lends_focus(entry)) return FALSE;
    [(__bridge NSTextField *)ud _peerFocused];
    return FALSE;
}
#endif /* CR_GTK == 4 */

/* Escape and Tab in the field of a cell of a table belong to the table (the entry keeps the others). Tab in another field
   gives the delegate the command and tells the field which way the focus moves (it ends the edit when it has moved). */
static gboolean _cr_cell_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK | GDK_META_MASK)) return FALSE;
    /* (a cell of a table without views: the window had Escape before, see _CRWindowKeyPressed) */
    if (keyval == GDK_KEY_Escape) return [field _tableCellKey:0] ? TRUE : FALSE;
    if (keyval == GDK_KEY_Tab || keyval == GDK_KEY_ISO_Left_Tab || keyval == GDK_KEY_KP_Tab) {
        BOOL backward = keyval == GDK_KEY_ISO_Left_Tab || (state & GDK_SHIFT_MASK);
        return [field _tableCellKey:backward ? 2 : 1] ? TRUE : FALSE;
    }
    return FALSE;
}

/* --- The start of an edit ---
   As in AppKit the whole text is selected and its beginning stays in view. GTK scrolls to the caret, which it leaves at the
   end of what it selects: so the caret is put at the beginning, and the first key which extends the selection finds it at
   the end, from where AppKit extends it ("cr-fresh-selection" on the text widget says that this is still to do). */

static gboolean _cr_entry_is_all_selected(GtkWidget *text) {
    gint start = 0, end = 0;
    if (!gtk_editable_get_selection_bounds(GTK_EDITABLE(text), &start, &end)) return FALSE;
    return start == 0 && end == (gint)g_utf8_strlen(_cr_gtk_editable_get_text(text), -1);
}

/* Any change of the caret or of the selection makes it the user's own */
static void _cr_entry_selection_notify_cb(GObject *text, GParamSpec *pspec, gpointer ud) {
    (void)pspec; (void)ud;
    g_object_set_data(text, "cr-fresh-selection", NULL);
}

static void _cr_entry_move_cursor_cb(GtkWidget *text, GtkMovementStep step, gint count, gboolean extend, gpointer ud) {
    (void)step; (void)count; (void)ud;
    if (!extend || !g_object_get_data(G_OBJECT(text), "cr-fresh-selection")) return;
    if (_cr_entry_is_all_selected(text)) gtk_editable_select_region(GTK_EDITABLE(text), 0, -1);
}

static void _cr_entry_select_from_beginning(GtkWidget *entry) {
    GtkWidget *text = _cr_gtk_editable_text_widget(entry);
    gint length = (gint)g_utf8_strlen(_cr_gtk_editable_get_text(entry), -1);
    gtk_editable_select_region(GTK_EDITABLE(text), length, 0);
    g_object_set_data(G_OBJECT(text), "cr-fresh-selection", GINT_TO_POINTER(1));
}

/* GTK itself selects the text of an entry which gets the focus (by Tab or by the program, not by a click) */
#if CR_GTK == 4
/* It does so after it told of the focus. */
static gboolean _cr_entry_focused_idle(gpointer entry) {
    GtkWidget *text = _cr_gtk_editable_text_widget(entry);
    if (gtk_widget_has_focus(text) && _cr_entry_is_all_selected(text)) _cr_entry_select_from_beginning(entry);
    return G_SOURCE_REMOVE;
}

/* (all of it selected already: the window is the active one again, the edit goes on as it was) */
static void _cr_entry_focus_entered(GtkWidget *entry) {
    if (_cr_entry_is_all_selected(_cr_gtk_editable_text_widget(entry))) return;
    g_idle_add_full(G_PRIORITY_HIGH, _cr_entry_focused_idle, g_object_ref(entry), g_object_unref);
}
#else
static void _cr_entry_grab_focus_cb(GtkWidget *entry, gpointer ud) {
    (void)ud;
    if (_cr_entry_is_all_selected(entry)) _cr_entry_select_from_beginning(entry);
}
#endif

static void _cr_entry_connect_selection(GtkWidget *entry) {
    GtkWidget *text = _cr_gtk_editable_text_widget(entry);
    g_signal_connect(text, "move-cursor", G_CALLBACK(_cr_entry_move_cursor_cb), NULL);
    g_signal_connect(text, "notify::cursor-position", G_CALLBACK(_cr_entry_selection_notify_cb), NULL);
    g_signal_connect(text, "notify::selection-bound", G_CALLBACK(_cr_entry_selection_notify_cb), NULL);
#if CR_GTK != 4
    g_signal_connect_after(entry, "grab-focus", G_CALLBACK(_cr_entry_grab_focus_cb), NULL);
#endif
}

/* --- Making the peers --- */

CRViewPeer _crb_label_create(void) {
    GtkWidget *lbl = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
    _cr_gtk_add_class(lbl, "cr-text-label"); /* its padding: _crb_label_padding */
    return lbl;
}

/* --- Combo boxes --- */

#if CR_GTK == 3
/* A field with an arrow (the icon of the entry), so all that a field does it does too. Its list is a GtkMenu, as that of a
   popup button: GTK moves the highlight, scrolls it and closes it with Escape. */
typedef struct {
    GtkMenu parent;
    int visibleItems; /* 0: all */
    int marked;       /* the selected item, -1: none */
} _CRComboList;
typedef GtkMenuClass _CRComboListClass;

G_DEFINE_TYPE(_CRComboList, _cr_combo_list, GTK_TYPE_MENU)

static _CRComboList *_cr_combo_list_of(gpointer entry) {
    return g_object_get_data(G_OBJECT(entry), "cr-combo-list");
}

/* A menu is as high as its items. With more of them than are to be seen at once it scrolls, and has arrows above and
   below, which take the room of about two items (so a list which fits there shows all). */
static void _cr_combo_list_height(GtkWidget *widget, gint width, gint *minimum, gint *natural) {
    GTK_WIDGET_CLASS(_cr_combo_list_parent_class)->get_preferred_height_for_width(widget, width, minimum, natural);
    int most = ((_CRComboList *)widget)->visibleItems, i = 0, hidden = 0;
    if (most <= 0) return;
    GList *items = gtk_container_get_children(GTK_CONTAINER(widget));
    for (GList *l = items; l; l = l->next) {
        int height = 0;
        gtk_widget_get_preferred_height(l->data, NULL, &height);
        if (i++ >= most + 2) hidden += height;
    }
    g_list_free(items);
    *natural = MAX(*natural - hidden, 1);
    *minimum = MIN(*minimum, *natural);
}

static void _cr_combo_list_class_init(_CRComboListClass *klass) {
    GTK_WIDGET_CLASS(klass)->get_preferred_height_for_width = _cr_combo_list_height;
}

static void _cr_combo_list_init(_CRComboList *list) {
    list->marked = -1;
}

/* The highlight starts at the item which the field shows, else at the selected one */
static GtkWidget *_cr_combo_first_highlight(GtkWidget *entry, _CRComboList *list) {
    const char *text = gtk_entry_get_text(GTK_ENTRY(entry));
    GtkWidget *found = NULL;
    GList *items = gtk_container_get_children(GTK_CONTAINER(list));
    for (GList *l = items; l && !found; l = l->next) {
        if (g_strcmp0(gtk_menu_item_get_label(l->data), text) == 0) found = l->data;
    }
    if (!found && list->marked >= 0) found = g_list_nth_data(items, (guint)list->marked);
    g_list_free(items);
    return found;
}

/* button: which is held, 0: a key opens the list */
static void _cr_combo_open(GtkWidget *entry, gpointer comboBox, guint button) {
    _CRComboList *list = _cr_combo_list_of(entry);
    NSComboBox *combo = (__bridge NSComboBox *)comboBox;
    if ([combo _showModernList:button]) return;
    if (gtk_widget_get_visible(GTK_WIDGET(list))) return;
    [combo _peerWillPopUp]; /* (the delegate may fill the list now) */
    gtk_widget_set_size_request(GTK_WIDGET(list), gtk_widget_get_allocated_width(entry), -1);
    if (combo.numberOfItems > 0) {
        gtk_menu_popup_at_widget(GTK_MENU(list), entry, GDK_GRAVITY_SOUTH_WEST, GDK_GRAVITY_NORTH_WEST, NULL);
    }
    if (!gtk_widget_get_visible(GTK_WIDGET(list))) { /* (no items, or another program holds the pointer) */
        [combo _peerWillDismiss];
        return;
    }
    GtkWidget *item = _cr_combo_first_highlight(entry, list);
    if (item) gtk_menu_shell_select_item(GTK_MENU_SHELL(list), item);
}

static void _cr_combo_arrow_cb(GtkEntry *entry, GtkEntryIconPosition position, GdkEvent *event, gpointer comboBox) {
    guint button = 0;
    if (position != GTK_ENTRY_ICON_SECONDARY || !gdk_event_get_button(event, &button) || button != GDK_BUTTON_PRIMARY) return;
    /* (a double click comes after its second press, which has closed the modern list) */
    BOOL again = event->type == GDK_2BUTTON_PRESS || event->type == GDK_3BUTTON_PRESS;
    if (again && _CRModernMenusInUse()) return;
    if (!gtk_widget_has_focus(GTK_WIDGET(entry))) gtk_widget_grab_focus(GTK_WIDGET(entry));
    _cr_combo_open(GTK_WIDGET(entry), comboBox, button);
}

BOOL _cr_combo_box_open_modern_list(GtkWidget *entry, NSPoint point, unsigned button) {
    _CRComboList *list = _cr_combo_list_of(entry);
    NSComboBox *combo = list ? (__bridge NSComboBox *)g_object_get_data(G_OBJECT(list), "cr-combo-box") : nil;
    if (!combo || !_CRModernMenusInUse()) return NO;
    NSPoint at = [combo convertPoint:point fromView:nil];
    int y = (int)floor(combo.isFlipped ? at.y : combo.bounds.size.height - at.y);
    if (gtk_entry_get_icon_at_pos(GTK_ENTRY(entry), (int)floor(at.x), y) != GTK_ENTRY_ICON_SECONDARY) return NO;
    if (!gtk_widget_has_focus(entry)) gtk_widget_grab_focus(entry);
    return [combo _showModernList:button];
}

/* Down and Up open the list, as on macOS; also with Alt, as in GTK. (GTK would move the focus with them.) */
static gboolean _cr_combo_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer comboBox) {
    (void)keycode;
    if (state & (GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_SUPER_MASK | GDK_META_MASK)) return FALSE;
    if (keyval != GDK_KEY_Down && keyval != GDK_KEY_Up && keyval != GDK_KEY_KP_Down && keyval != GDK_KEY_KP_Up) return FALSE;
    _cr_combo_open(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c)), comboBox, 0);
    return TRUE;
}

static void _cr_combo_closed_cb(GtkMenuShell *list, gpointer comboBox) {
    (void)list;
    [(__bridge NSComboBox *)comboBox _peerWillDismiss];
}

/* (the list has closed before) */
static void _cr_combo_item_cb(GtkMenuItem *item, gpointer comboBox) {
    int index = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(item), "cr-index"));
    NSComboBox *combo = (__bridge NSComboBox *)comboBox;
    [combo _peerChoseItemAtIndex:index];
}

CRViewPeer _crb_combo_box_create(void *comboBox) {
    GtkWidget *entry = _crb_field_create(comboBox);
    gtk_entry_set_icon_from_icon_name(GTK_ENTRY(entry), GTK_ENTRY_ICON_SECONDARY, "pan-down-symbolic");
    g_signal_connect(entry, "icon-press", G_CALLBACK(_cr_combo_arrow_cb), comboBox);
    GtkEventController *keys = _cr_gtk_add_key(entry, GTK_PHASE_BUBBLE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_combo_key_cb), comboBox);
    GtkWidget *list = g_object_new(_cr_combo_list_get_type(), NULL);
    gtk_menu_set_reserve_toggle_size(GTK_MENU(list), FALSE);
    gtk_menu_attach_to_widget(GTK_MENU(list), entry, NULL); /* (it goes with the entry) */
    g_signal_connect(list, "deactivate", G_CALLBACK(_cr_combo_closed_cb), comboBox);
    g_object_set_data(G_OBJECT(list), "cr-combo-box", comboBox);
    g_object_set_data(G_OBJECT(entry), "cr-combo-list", list);
    return entry;
}

void _crb_combo_box_set_items(CRViewPeer peer, NSArray<NSString *> *titles) {
    _CRComboList *list = _cr_combo_list_of(peer);
    if (!list) return;
    GList *old = gtk_container_get_children(GTK_CONTAINER(list));
    for (GList *l = old; l; l = l->next) gtk_widget_destroy(l->data);
    g_list_free(old);
    int index = 0;
    for (NSString *title in titles) {
        GtkWidget *item = gtk_menu_item_new_with_label([title UTF8String]);
        g_object_set_data(G_OBJECT(item), "cr-index", GINT_TO_POINTER(index++));
        g_signal_connect(item, "activate", G_CALLBACK(_cr_combo_item_cb), g_object_get_data(G_OBJECT(list), "cr-combo-box"));
        gtk_widget_show(item);
        gtk_menu_shell_append(GTK_MENU_SHELL(list), item);
    }
}

void _crb_combo_box_select(CRViewPeer peer, NSInteger index) {
    _CRComboList *list = _cr_combo_list_of(peer);
    if (list) list->marked = (int)index;
}

void _crb_combo_box_set_visible_items(CRViewPeer peer, NSInteger count) {
    _CRComboList *list = _cr_combo_list_of(peer);
    if (!list) return;
    list->visibleItems = (int)count;
    gtk_widget_queue_resize(GTK_WIDGET(list));
}

/* The combo box goes away, its list may be open */
static void _cr_combo_release(GtkWidget *entry, void *comboBox) {
    _CRComboList *list = _cr_combo_list_of(entry);
    if (!list) return;
    g_signal_handlers_disconnect_by_data(list, comboBox);
    if (gtk_widget_get_visible(GTK_WIDGET(list))) gtk_menu_popdown(GTK_MENU(list));
}
#else
/* (no list yet: a combo box is a plain field) */
CRViewPeer _crb_combo_box_create(void *comboBox) {
    return _crb_field_create(comboBox);
}

void _crb_combo_box_set_items(CRViewPeer peer, NSArray<NSString *> *titles) {
    (void)peer;
    (void)titles;
}

void _crb_combo_box_select(CRViewPeer peer, NSInteger index) {
    (void)peer;
    (void)index;
}

void _crb_combo_box_set_visible_items(CRViewPeer peer, NSInteger count) {
    (void)peer;
    (void)count;
}

static void _cr_combo_release(GtkWidget *entry, void *comboBox) {
    (void)entry;
    (void)comboBox;
}
#endif

/* The focus of an entry (also a search entry, whose text is inside it on GTK 4) tells the field: -_peerFocused,
   -_peerUnfocused (ends editing, drops the selected text) */
static void _cr_entry_connect_focus(GtkWidget *entry, void *field) {
    _cr_entry_connect_selection(entry);
    _cr_dnd_install_entry(entry);
#if CR_GTK == 4
    GtkEventController *focus = gtk_event_controller_focus_new();
    g_signal_connect(focus, "leave", G_CALLBACK(_cr_cell_focus_leave_cb), field);
    g_signal_connect(focus, "enter", G_CALLBACK(_cr_field_focus_enter_cb), field);
    gtk_widget_add_controller(entry, focus);
#else /* GTK 3 has no focus controller: the focus is "focus-in/out-event" (out also with the window) */
    g_signal_connect(entry, "focus-out-event", G_CALLBACK(_cr_entry_focus_out_cb), field);
    g_signal_connect(entry, "focus-in-event", G_CALLBACK(_cr_entry_focus_in_cb), field);
    _cr_text_connect_menu_keys(entry);
#endif
}

#if CR_GTK == 3
/* --- The modern menu of a text widget, in the place of GTK's --- */

BOOL _cr_text_open_modern_menu(GtkWidget *text, NSPoint point, unsigned button) {
    NSView *view = (__bridge NSView *)g_object_get_data(G_OBJECT(text), "cr-nsview");
    if (!view || !_CRModernMenusInUse()) return NO;
    /* as with GTK's own menu, the text gets the focus and keeps its selection */
    if (!gtk_widget_has_focus(text)) {
        if (GTK_IS_ENTRY(text)) gtk_entry_grab_focus_without_selecting(GTK_ENTRY(text));
        else gtk_widget_grab_focus(text);
    }
    NSPoint at = [view convertPoint:point fromView:nil];
    return _CRTextMenuShow(view, NSMakeRect(at.x, at.y, 0.0, 0.0), CRPopupSideAtPoint, button);
}

/* "popup-menu": below the caret of a text view, below a field */
static gboolean _cr_text_popup_menu_cb(GtkWidget *text, gpointer data) {
    (void)data;
    NSView *view = (__bridge NSView *)g_object_get_data(G_OBJECT(text), "cr-nsview");
    if (!view) return FALSE;
    NSRect rect = view.bounds;
    if (GTK_IS_TEXT_VIEW(text)) {
        GtkTextView *tv = GTK_TEXT_VIEW(text);
        GdkRectangle caret, shown;
        gtk_text_view_get_cursor_locations(tv, NULL, &caret, NULL);
        gtk_text_view_get_visible_rect(tv, &shown);
        /* (the caret may be scrolled away) */
        int x = CLAMP(caret.x, shown.x, shown.x + shown.width);
        int y = CLAMP(caret.y, shown.y, shown.y + MAX(shown.height - caret.height, 0));
        gtk_text_view_buffer_to_window_coords(tv, GTK_TEXT_WINDOW_WIDGET, x, y, &x, &y);
        NSWindow *window = view.window;
        NSView *content = window.contentView;
        GtkWidget *root = content ? [content _gtkWidget] : NULL;
        if (root && gtk_widget_translate_coordinates(text, root, x, y, &x, &y)) {
            NSRect inWindow = NSMakeRect(x, _cr_gtk_height(root) - y - caret.height, 0.0, caret.height);
            rect = [view convertRect:inWindow fromView:nil];
        }
    }
    return _CRTextMenuShow(view, rect, CRPopupSideBelow, 0) ? TRUE : FALSE;
}

void _cr_text_connect_menu_keys(GtkWidget *text) {
    g_signal_connect(text, "popup-menu", G_CALLBACK(_cr_text_popup_menu_cb), NULL);
}

/* --- GTK's picker of emoji ---
   It is a popover in the window of the text and has the focus while it is open; what is picked goes to the caret of the text.
   Until it is closed the text stays the first responder: the end of its edit would move the caret, and give a cell of a
   table back to the table before it has the emoji. Our own menu opens it, and GTK by itself: with Control+. and Control+;,
   and from its own menu (without the signal "insert-emoji"). All of them move the focus, which is where it is noticed. */

/* The picker in which the focus is, or NULL (its type is private in GTK 3; an NSPopover is another one) */
static GtkWidget *_cr_picker_with_focus(GtkWidget *focus) {
    GtkWidget *popover = focus ? gtk_widget_get_ancestor(focus, GTK_TYPE_POPOVER) : NULL;
    return popover && strcmp(G_OBJECT_TYPE_NAME(popover), "GtkEmojiChooser") == 0 ? popover : NULL;
}

static BOOL _cr_focus_is_in_picker_of(GtkWidget *focus, GtkWidget *text) {
    GtkWidget *picker = _cr_picker_with_focus(focus);
    return picker && gtk_popover_get_relative_to(GTK_POPOVER(picker)) == text;
}

BOOL _cr_text_keeps_responder(NSWindow *window, GtkWidget *focus) {
    NSResponder *responder = window.firstResponder;
    GtkWidget *text = [responder isKindOfClass:[NSView class]] ? [(NSView *)responder _peer] : NULL;
    if (!text || !g_object_get_data(G_OBJECT(text), CR_PICKER_KEY)) return NO;
    return !focus || _cr_focus_is_in_picker_of(focus, text); /* (there is no focus for a moment when it closes) */
}

/* The picker is gone: usually the text has the focus again. If something else has it, the text has lost it now. */
static gboolean _cr_picker_gone_idle(gpointer text) {
    GtkWidget *top = _cr_gtk_toplevel(text);
    GtkWidget *focus = top ? gtk_window_get_focus(GTK_WINDOW(top)) : NULL;
    if (_cr_focus_is_in_picker_of(focus, text)) return G_SOURCE_REMOVE; /* (open again) */
    g_object_set_data(text, CR_PICKER_KEY, NULL);
    if (focus == text) return G_SOURCE_REMOVE;
    NSView *view = (__bridge NSView *)g_object_get_data(text, "cr-nsview");
    if ([view isKindOfClass:[NSTextField class]]) [(NSTextField *)view _peerUnfocused];
    NSWindow *window = view.window;
    if (window && window.firstResponder == view) _CRWindowFocusChanged(window, focus);
    return G_SOURCE_REMOVE;
}

static void _cr_picker_unmap_cb(GtkWidget *picker, gpointer text) {
    g_signal_handlers_disconnect_by_func(picker, (gpointer)_cr_picker_unmap_cb, text);
    /* (GTK moves the focus after this) */
    g_idle_add_full(G_PRIORITY_DEFAULT, _cr_picker_gone_idle, g_object_ref(text), g_object_unref);
}

void _cr_text_focus_will_move(GtkWindow *window, GtkWidget *focus) {
    /* (a popover which opens takes the grab, then the focus from the text, and only then gives it to what is in it) */
    if (!focus) focus = gtk_window_group_get_current_grab(gtk_window_get_group(window));
    GtkWidget *picker = _cr_picker_with_focus(focus);
    GtkWidget *text = picker ? gtk_popover_get_relative_to(GTK_POPOVER(picker)) : NULL;
    if (!text) return;
    g_object_set_data(G_OBJECT(text), CR_PICKER_KEY, GINT_TO_POINTER(1));
    /* (once: the focus also moves inside the picker) */
    g_signal_handlers_disconnect_by_func(picker, (gpointer)_cr_picker_unmap_cb, text);
    g_signal_connect_object(picker, "unmap", G_CALLBACK(_cr_picker_unmap_cb), text, 0);
}
#endif

CRViewPeer _crb_field_create(void *field) {
    GtkWidget *entry = gtk_entry_new();
    _cr_gtk_entry_disable_own_undo(entry);
    g_signal_connect(entry, "changed", G_CALLBACK(_cr_entry_changed_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_command_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_end_editing_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_activate_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_returned_cb), field);
    _cr_entry_connect_focus(entry, field);
#if CR_GTK != 4 /* the windows of an inert entry are made pass-through when it is realized */
    g_signal_connect_after(entry, "realize", G_CALLBACK(_cr_entry_realize_cb), NULL);
#endif
    /* GTK 3: a capture controller only works on a toplevel, and an entry does not use Escape: the bubble phase does */
    GtkEventController *keys = _cr_gtk_add_key(entry, CR_GTK == 4 ? GTK_PHASE_CAPTURE : GTK_PHASE_BUBBLE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_cell_key_cb), field);
    return entry;
}

static void _cr_search_changed_cb(GtkEditable *editable, gpointer user_data) {
    (void)editable;
    [(__bridge NSSearchField *)user_data _searchTextChanged];
}

/* "search-changed" comes a moment after the last key press */
static void _cr_search_delayed_cb(GtkSearchEntry *entry, gpointer user_data) {
    (void)entry;
    [(__bridge NSSearchField *)user_data _searchDelayElapsed];
}

static void _cr_search_activate_cb(GtkSearchEntry *entry, gpointer user_data) {
    (void)entry;
    [(__bridge NSSearchField *)user_data _searchReturnPressed];
}

#if CR_GTK == 3
/* GTK 3 paints the icons of the theme in the entry; those of the program are painted in their places (GTK 4 keeps the
   theme's, which are widgets of their own there). The entry still decides when the clear button is there. */
static gboolean _cr_search_draw_cb(GtkWidget *entry, cairo_t *cr, gpointer user_data) {
    (void)user_data;
    GtkStyleContext *style = gtk_widget_get_style_context(entry);
    GdkRGBA color;
    gtk_style_context_get_color(style, gtk_style_context_get_state(style), &color);
    NSColor *ink = [NSColor colorWithSRGBRed:color.red green:color.green blue:color.blue alpha:color.alpha * 0.5];
    static const GtkEntryIconPosition positions[] = { GTK_ENTRY_ICON_PRIMARY, GTK_ENTRY_ICON_SECONDARY };
    for (int i = 0; i < 2; i++) {
        if (gtk_entry_get_icon_storage_type(GTK_ENTRY(entry), positions[i]) == GTK_IMAGE_EMPTY) continue;
        GdkRectangle area;
        gtk_entry_get_icon_area(GTK_ENTRY(entry), positions[i], &area);
        if (area.width <= 0 || area.height <= 0) continue;
        _CRDrawIcon(cr, i == 0 ? CR_ICON_SEARCH : CR_ICON_CLEAR,
                    CGPointMake(area.x + area.width / 2.0, area.y + area.height / 2.0),
                    i == 0 ? CR_SEARCH_LENS_SIZE : CR_SEARCH_CLEAR_SIZE, ink);
    }
    return FALSE;
}
#endif

CRViewPeer _crb_search_field_create(void *field) {
    GtkWidget *entry = gtk_search_entry_new();
#if CR_GTK == 3
    _cr_gtk_add_class(entry, "cr-search-icons");
    g_signal_connect_after(entry, "draw", G_CALLBACK(_cr_search_draw_cb), NULL);
#endif
    _cr_gtk_entry_disable_own_undo(entry);
    g_signal_connect(entry, "changed", G_CALLBACK(_cr_search_changed_cb), field);
    g_signal_connect(entry, "search-changed", G_CALLBACK(_cr_search_delayed_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_search_activate_cb), field);
    _cr_entry_connect_focus(entry, field);
    /* Tab ends the edit with its movement (see _crb_field_create) */
    GtkEventController *keys = _cr_gtk_add_key(entry, CR_GTK == 4 ? GTK_PHASE_CAPTURE : GTK_PHASE_BUBBLE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_cell_key_cb), field);
    return entry;
}

void _crb_field_set_secure(CRViewPeer peer) {
    if (GTK_IS_ENTRY(peer)) {
        gtk_entry_set_visibility(GTK_ENTRY(peer), FALSE);
        /* (GTK offers its emoji in a password too) */
        gtk_entry_set_input_hints(GTK_ENTRY(peer), gtk_entry_get_input_hints(GTK_ENTRY(peer)) | GTK_INPUT_HINT_NO_EMOJI);
    }
}

/* --- Text and appearance --- */

NSString *_crb_field_text(CRViewPeer peer, BOOL isLabel) {
    const char *text = isLabel
        ? gtk_label_get_text(GTK_LABEL(peer))
        : _cr_gtk_editable_get_text(peer);
    return text ? [NSString stringWithUTF8String:text] : @"";
}

BOOL _crb_field_set_text(CRViewPeer peer, BOOL isLabel, NSString *text) {
    const char *cstr = text ? [text UTF8String] : "";
    if (isLabel) {
        gtk_label_set_text(GTK_LABEL(peer), cstr);
        return NO;
    }
    BOOL changed = strcmp(_cr_gtk_editable_get_text(peer), cstr) != 0;
    _cr_gtk_editable_set_text(peer, cstr);
    return changed;
}

void _crb_label_set_wrap(CRViewPeer peer) {
    _cr_gtk_label_set_wrap(peer, TRUE, PANGO_WRAP_WORD); /* WORD is the default mode */
}

void _crb_label_set_line_break_mode(CRViewPeer peer, NSUInteger mode) {
    gtk_label_set_ellipsize(GTK_LABEL(peer), _cr_ellipsize_for_line_break_mode(mode));
}

void _crb_field_set_alignment(CRViewPeer peer, BOOL isLabel, NSTextAlignment alignment) {
    float x = alignment == NSTextAlignmentCenter ? 0.5f : (alignment == NSTextAlignmentRight ? 1.0f : 0.0f);
    if (isLabel) {
        gtk_label_set_xalign(GTK_LABEL(peer), x);
        GtkJustification just = alignment == NSTextAlignmentCenter ? GTK_JUSTIFY_CENTER
                              : (alignment == NSTextAlignmentRight ? GTK_JUSTIFY_RIGHT : GTK_JUSTIFY_LEFT);
        gtk_label_set_justify(GTK_LABEL(peer), just);
    } else {
        _cr_gtk_editable_set_alignment(peer, x);
    }
}

NSString *_crb_field_placeholder(CRViewPeer peer) {
    const char *ph = gtk_entry_get_placeholder_text(GTK_ENTRY(peer));
    return ph ? [NSString stringWithUTF8String:ph] : nil;
}

void _crb_field_set_placeholder(CRViewPeer peer, NSString *placeholder) {
    gtk_entry_set_placeholder_text(GTK_ENTRY(peer), placeholder ? [placeholder UTF8String] : NULL);
}

/* a GtkSearchEntry is not a GtkEntry: its placeholder is a property of its own */
NSString *_crb_search_field_placeholder(CRViewPeer peer) {
    char *text = NULL;
    g_object_get(peer, "placeholder-text", &text, NULL);
    NSString *result = text ? [NSString stringWithUTF8String:text] : nil;
    g_free(text);
    return result;
}

void _crb_search_field_set_placeholder(CRViewPeer peer, NSString *placeholder) {
    g_object_set(peer, "placeholder-text", placeholder ? [placeholder UTF8String] : NULL, NULL);
}

void _crb_field_set_editable(CRViewPeer peer, BOOL editable) {
    gtk_editable_set_editable(GTK_EDITABLE(peer), editable ? TRUE : FALSE);
}

/* AppKit's labels draw two points inside their frame; the CSS of "label.cr-text-label" (CRApp.m) does that */
int _crb_label_padding(void) {
    return 2;
}

int _crb_field_text_width(CRViewPeer peer) {
    GtkWidget *text = _cr_gtk_editable_text_widget(peer);
    PangoLayout *layout = gtk_widget_create_pango_layout(text, _cr_gtk_editable_get_text(peer));
    int width = 0;
    pango_layout_get_pixel_size(layout, &width, NULL);
    g_object_unref(layout);
    /* room for the cursor, without which GtkText scrolls the text */
    return width + 2;
}

void _crb_field_set_width(CRViewPeer peer, CRFieldWidth width) {
    int chars = -1, maxChars = -1;
    if (width == CRFieldWidthAsAsked) {
        chars = 1;
        maxChars = 1;
    } else if (width == CRFieldWidthShrinkable) {
        chars = 4;
        maxChars = 20;
    }
    _cr_gtk_editable_set_width_chars(peer, chars);
    _cr_gtk_editable_set_max_width_chars(peer, maxChars);
}

void _crb_field_set_look(CRViewPeer peer, BOOL plain, BOOL inert, BOOL idleCell) {
    if (plain) {
        _cr_gtk_add_class(peer, "cr-plain-field");
    } else {
        _cr_gtk_remove_class(peer, "cr-plain-field");
    }
    gtk_widget_set_can_focus(peer, (inert || idleCell) ? FALSE : TRUE);
    _cr_gtk_set_can_target(peer, inert ? FALSE : TRUE);
    _cr_entry_set_delegate_interactive(peer, (inert || idleCell) ? FALSE : TRUE);
    /* the field of a cell which is edited looks like an edit again (CRApp.m) */
    if (plain && !inert && !idleCell && g_object_get_data(G_OBJECT(peer), "cr-keeps-return")) {
        _cr_gtk_add_class(peer, "cr-cell-editing");
    } else {
        _cr_gtk_remove_class(peer, "cr-cell-editing");
    }
}

void _crb_field_set_on_emphasized(CRViewPeer peer, BOOL on) {
    if (on) {
        _cr_gtk_add_class(peer, "cr-on-emphasized");
    } else {
        _cr_gtk_remove_class(peer, "cr-on-emphasized");
    }
}

/* The colour as a CSS colour, its alpha times `fade` */
static char *_cr_css_color(NSColor *color, double fade) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    /* (NSString writes a decimal point whatever locale the program has set) */
    NSString *css = [NSString stringWithFormat:@"rgba(%d,%d,%d,%.3f)", (int)(r * 255 + 0.5), (int)(g * 255 + 0.5),
                                               (int)(b * 255 + 0.5), (double)a * fade];
    return g_strdup([css UTF8String]);
}

/* The declarations of the colour: as it is, and faded like the theme's text when the widget is disabled */
static char *_cr_color_rules(const char *selector, const char *disabledSelector, NSColor *color) {
    char *value = _cr_css_color(color, 1.0), *faded = _cr_css_color(color, 0.5);
    char *css = g_strdup_printf("%s { color: %s; } %s { color: %s; }", selector, value, disabledSelector, faded);
    g_free(value);
    g_free(faded);
    return css;
}

#if CR_GTK == 3
/* A style provider of the widget alone, above the application's style sheet (which gives a label on an emphasized row
   the selection's colour: the field passes no colour there, see -[NSTextField _peerTextColor]) */
void _crb_field_set_text_color(CRViewPeer peer, NSColor *color) {
    if (!peer) return;
    GtkStyleContext *sc = gtk_widget_get_style_context(peer);
    GtkCssProvider *old = (GtkCssProvider *)g_object_get_data(G_OBJECT(peer), "cr-color-provider");
    if (!old && !color) return;
    if (old) {
        gtk_style_context_remove_provider(sc, GTK_STYLE_PROVIDER(old));
        g_object_set_data(G_OBJECT(peer), "cr-color-provider", NULL); /* releases the provider */
    }
    if (!color) return;
    char *css = _cr_color_rules("label, entry", "label:disabled, entry:disabled", color);
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css);
    g_free(css);
    gtk_style_context_add_provider(sc, GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    g_object_set_data_full(G_OBJECT(peer), "cr-color-provider", provider, g_object_unref);
}
#else
/* GTK 4 deprecates the style providers of a single widget: each distinct colour is a rule of an application-wide style
   sheet, chosen by a style class of its own which the widget carries (the text node of an entry too) */
void _crb_field_set_text_color(CRViewPeer peer, NSColor *color) {
    static GHashTable *classes; /* CSS colour -> class name, kept for the life of the program like the rules */
    if (!peer) return;
    const char *old = g_object_get_data(G_OBJECT(peer), "cr-color-class");
    if (old) {
        gtk_widget_remove_css_class(peer, old);
        g_object_set_data(G_OBJECT(peer), "cr-color-class", NULL);
    }
    if (!color) return;
    if (!classes) classes = g_hash_table_new(g_str_hash, g_str_equal);
    char *value = _cr_css_color(color, 1.0);
    char *name = g_hash_table_lookup(classes, value);
    if (name) {
        g_free(value);
    } else {
        name = g_strdup_printf("cr-color-%u", g_hash_table_size(classes));
        char *selector = g_strdup_printf(".%s, .%s > text", name, name);
        char *disabled = g_strdup_printf(".%s:disabled, .%s:disabled > text", name, name);
        char *css = _cr_color_rules(selector, disabled, color);
        g_free(selector);
        g_free(disabled);
        GtkCssProvider *provider = gtk_css_provider_new();
        _cr_gtk_css_load(provider, css);
        g_free(css);
        _cr_gtk_css_install_screen(provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
        g_object_unref(provider); /* the display holds it */
        g_hash_table_insert(classes, value, name);
    }
    gtk_widget_add_css_class(peer, name);
    g_object_set_data(G_OBJECT(peer), "cr-color-class", name);
}
#endif

void _crb_field_clear_selection(CRViewPeer peer) {
    if (!peer || !GTK_IS_EDITABLE(peer)) return;
    int position = gtk_editable_get_position(GTK_EDITABLE(peer));
    gtk_editable_select_region(GTK_EDITABLE(peer), position, position);
}

void _crb_field_select_from_beginning(CRViewPeer peer) {
    if (peer && GTK_IS_EDITABLE(peer)) _cr_entry_select_from_beginning(peer);
}

static gboolean _cr_text_show_beginning_idle(gpointer text) {
    /* (the focus is back: another edit has started) */
    if (gtk_widget_get_parent(text) && !gtk_widget_has_focus(text)) gtk_editable_select_region(GTK_EDITABLE(text), 0, 0);
    return G_SOURCE_REMOVE;
}

/* GTK scrolls to the caret. While the text has the focus still, this waits until it is gone: a text with the focus which
   drops its selection gives up the primary selection, and when the next text takes that in the same millisecond, GTK 4
   believes that another program has taken it, and drops the selection of the next text. */
void _crb_field_show_beginning(CRViewPeer peer) {
    if (!peer || !GTK_IS_EDITABLE(peer)) return;
    GtkWidget *text = _cr_gtk_editable_text_widget(peer);
    if (gtk_widget_has_focus(text)) {
        g_idle_add_full(G_PRIORITY_HIGH, _cr_text_show_beginning_idle, g_object_ref(text), g_object_unref);
    } else {
        gtk_editable_select_region(GTK_EDITABLE(text), 0, 0);
    }
}

/* (GTK counts characters, the range UTF-16 units) */
void _crb_field_set_selection(CRViewPeer peer, NSRange range) {
    if (!peer || !GTK_IS_EDITABLE(peer)) return;
    const char *text = _cr_gtk_editable_get_text(peer);
    NSString *string = text ? [NSString stringWithUTF8String:text] : @"";
    NSUInteger start = MIN(range.location, string.length), end = MIN(NSMaxRange(range), string.length);
    int from = (int)g_utf8_strlen([[string substringToIndex:start] UTF8String], -1);
    int to = (int)g_utf8_strlen([[string substringToIndex:end] UTF8String], -1);
    gtk_editable_select_region(GTK_EDITABLE(peer), from, to);
}

/* Return belongs to the view (the field of a cell of a table, the table): the window's default button does not get it */
void _crb_view_set_keeps_return(CRViewPeer peer, BOOL keeps) {
    g_object_set_data(G_OBJECT(peer), "cr-keeps-return", keeps ? GINT_TO_POINTER(1) : NULL);
}

BOOL _crb_view_keeps_return(CRViewPeer peer) {
    return g_object_get_data(G_OBJECT(peer), "cr-keeps-return") != NULL;
}

void _crb_field_release(CRViewPeer peer, void *field) {
    _cr_combo_release(peer, field);
}

/* --- Edit actions: the Edit menu's cut:, copy:, paste:, selectAll:, delete:, undo:, redo: for the text widget of a
   field or a text view (NSTextView uses the same two functions) --- */

/* Whether the action is available now: cut and delete need a selection in a text which can be changed, copy a
   selection, paste text on the clipboard, select all some text. Undo and redo are a text view's: a field's changes are
   undone with the window's undo manager (NSTextField.m). */
BOOL _crb_edit_validate(CRViewPeer peer, SEL action) {
    GtkWidget *target = _cr_gtk_edit_target(peer);
    if (!target) return NO;
    const char *name = sel_getName(action);
    BOOL editable = _cr_gtk_edit_is_editable(target);
    if (strcmp(name, "cut:") == 0 || strcmp(name, "delete:") == 0) return editable && _cr_gtk_edit_has_selection(target);
    if (strcmp(name, "copy:") == 0) return _cr_gtk_edit_has_selection(target);
    if (strcmp(name, "paste:") == 0) return editable && _cr_gtk_clipboard_has_text();
    if (strcmp(name, "selectAll:") == 0) return _cr_gtk_edit_has_text(target);
    /* a text view: the history the user made, when the program allows undo (there is no state to ask for in an entry) */
    if (GTK_IS_TEXT_VIEW(target) && (strcmp(name, "undo:") == 0 || strcmp(name, "redo:") == 0)) {
        return editable && _cr_text_view_can_undo(target, strcmp(name, "redo:") == 0);
    }
    if (strcmp(name, "undo:") == 0 || strcmp(name, "redo:") == 0) return NO;
    if (strcmp(name, "_insertEmoji:") == 0) return _cr_gtk_edit_takes_emoji(target);
    return YES;
}

void _crb_edit_perform(CRViewPeer peer, SEL action) {
    GtkWidget *target = _cr_gtk_edit_target(peer);
    if (!target || !_crb_edit_validate(peer, action)) return;
    const char *name = sel_getName(action);
    if (strcmp(name, "cut:") == 0) _cr_gtk_edit_cut(target);
    else if (strcmp(name, "copy:") == 0) _cr_gtk_edit_copy(target);
    else if (strcmp(name, "paste:") == 0) _cr_gtk_edit_paste(target);
    else if (strcmp(name, "selectAll:") == 0) _cr_gtk_edit_select_all(target);
    else if (strcmp(name, "delete:") == 0) _cr_gtk_edit_delete_selection(target);
    else if (GTK_IS_TEXT_VIEW(target) && (strcmp(name, "undo:") == 0 || strcmp(name, "redo:") == 0)) {
        _cr_text_view_undo(target, strcmp(name, "redo:") == 0);
    } else if (strcmp(name, "_insertEmoji:") == 0) {
#if CR_GTK == 3
        _cr_popups_make_way(NULL); /* (the window gets no keys while a menu fades away over it) */
#endif
        _cr_gtk_edit_insert_emoji(target);
    }
}

/* The titles of GTK's own menu, from its translations */
NSString *_crb_edit_title(SEL action) {
    static const char *const titles[][2] = {
        { "cut:", "Cu_t" }, { "copy:", "_Copy" }, { "paste:", "_Paste" }, { "delete:", "_Delete" },
        { "selectAll:", "Select _All" }, { "_insertEmoji:", "Insert _Emoji" },
    };
    for (size_t i = 0; i < sizeof(titles) / sizeof(titles[0]); i++) {
        if (strcmp(sel_getName(action), titles[i][0]) != 0) continue;
        const char *title = g_dgettext(CR_GTK == 4 ? "gtk40" : "gtk30", titles[i][1]);
        return [[NSString stringWithUTF8String:title] stringByReplacingOccurrencesOfString:@"_" withString:@"&"];
    }
    return nil;
}
