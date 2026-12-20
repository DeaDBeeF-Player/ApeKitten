/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Text fields on GTK (backend/_crb_control.h): a GtkLabel for a label, a GtkEntry or GtkSearchEntry for a field, the
   fields which are cells of a table (a GtkListBox), and the Edit menu's actions on text widgets. For both versions. */

#import "_cr_internal_gtk.h"
#import <objc/runtime.h>
#import <string.h>

/* every edit of the text by the user (the program's setStringValue: is told apart by the field) */
static void _cr_entry_changed_cb(GtkEditable *editable, gpointer user_data) {
    (void)editable;
    [(__bridge NSTextField *)user_data _textChangedByUser];
}

/* Return ends editing before the action is sent, as in AppKit */
static void _cr_entry_end_editing_cb(GtkEntry *entry, gpointer user_data) {
    (void)entry;
    [(__bridge NSTextField *)user_data _textEndedEditing];
}

static void _cr_entry_activate_cb(GtkEntry *entry, gpointer user_data) {
    (void)entry;
    [(__bridge NSTextField *)user_data _sendFieldAction];
}

static GtkWidget *_cr_cell_row(GtkWidget *w) {
    for (GtkWidget *p = w; p; p = gtk_widget_get_parent(p)) {
        if (GTK_IS_LIST_BOX_ROW(p)) return p;
    }
    return NULL;
}

/* the list of the row the widget is in, NULL when it is not in one */
static GtkWidget *_cr_cell_list(GtkWidget *w) {
    GtkWidget *row = _cr_cell_row(w);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    return list && GTK_IS_LIST_BOX(list) ? list : NULL;
}

#if CR_GTK == 4
static void _cr_entry_set_delegate_interactive(GtkWidget *entry, gboolean interactive) {
    if (!entry || !GTK_IS_EDITABLE(entry)) return;
    GtkEditable *del = gtk_editable_get_delegate(GTK_EDITABLE(entry));
    if (del && GTK_IS_WIDGET(del)) {
        gtk_widget_set_can_target(GTK_WIDGET(del), interactive);
        gtk_widget_set_can_focus(GTK_WIDGET(del), interactive);
    }
    /* GtkEntry's own click gesture (for its icons) claims every press that lands on the entry, so the list below never
       saw the click and the row was not selected. Only an entry being edited needs it. */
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

/* The text of a table cell which is not being edited shows the arrow (a click selects the row), not the text cursor.
   GTK 4 has no CSS property for it; the GtkText inside the entry has a cursor of its own. NULL: GTK's own. */
static void _cr_cell_set_cursor(GtkWidget *entry, gboolean arrow) {
    if (!entry || !GTK_IS_EDITABLE(entry)) return;
    const char *name = arrow ? "default" : NULL;
    gtk_widget_set_cursor_from_name(entry, name);
    GtkEditable *del = gtk_editable_get_delegate(GTK_EDITABLE(entry));
    if (del && GTK_IS_WIDGET(del)) gtk_widget_set_cursor_from_name(GTK_WIDGET(del), name);
}
#else
/* GTK 3: a GtkEntry is its own editable and has no windows of its own besides its text area (and icon windows), which
   are children of the window of its parent and take every pointer event over the entry. An inert entry (a table cell
   which is not being edited, static text) gets those windows set to pass-through: GDK then gives the event to the
   window below, so the row of the list is clicked and selected, and the entry neither takes the focus nor shows a
   caret. The windows are made again when the entry is realized again, so the state is kept on the widget. */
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
    _cr_entry_pass_through_windows(w, entry, g_object_get_data(G_OBJECT(entry), "cr-inert") != NULL);
}

static void _cr_entry_realize_cb(GtkWidget *entry, gpointer ud) {
    (void)ud;
    _cr_entry_apply_inert(entry);
}

static void _cr_entry_set_delegate_interactive(GtkWidget *entry, gboolean interactive) {
    if (!entry || !GTK_IS_ENTRY(entry)) return;
    g_object_set_data(G_OBJECT(entry), "cr-inert", interactive ? NULL : GINT_TO_POINTER(1));
    _cr_entry_apply_inert(entry);
}
#endif

static gboolean _cr_cell_begin_edit_idle_cb(gpointer ud) {
    NSTextField *field = (__bridge_transfer NSTextField *)ud;
    if (field->_cellMode && !field->_cellEditing) {
        GtkWidget *w = [field _peer];
        GtkWidget *row = w ? _cr_cell_row(w) : NULL;
        if (row && gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
            [field _beginCellEditing];
        }
    }
    return G_SOURCE_REMOVE;
}

#if CR_GTK == 4
static gboolean _cr_cell_event_cb(GtkEventControllerLegacy *c, GdkEvent *ev, gpointer ud) {
    (void)c;
    NSTextField *field = (__bridge NSTextField *)ud;
    GdkEventType type = gdk_event_get_event_type(ev);
    if (type == GDK_BUTTON_PRESS) {
        field->_cellPressReady = NO;
        if (!field->_cellMode || field->_cellEditing) return FALSE;
        if (gdk_button_event_get_button(ev) != GDK_BUTTON_PRIMARY) return FALSE;
        GdkModifierType state = gdk_event_get_modifier_state(ev);
        if (state & (GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_META_MASK)) return FALSE;
        GtkWidget *row = _cr_cell_row([field _peer]);
        /* capture phase: the list has not yet changed the selection for this click */
        if (row && gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
            double x = 0, y = 0;
            gdk_event_get_position(ev, &x, &y);
            field->_cellPressReady = YES;
            field->_cellPressX = x;
            field->_cellPressY = y;
        }
        return FALSE;
    }
    if (type == GDK_BUTTON_RELEASE) {
        if (!field->_cellPressReady) return FALSE;
        field->_cellPressReady = NO;
        if (!field->_cellMode || field->_cellEditing) return FALSE;
        if (gdk_button_event_get_button(ev) != GDK_BUTTON_PRIMARY) return FALSE;
        GtkWidget *w = [field _peer];
        double x = 0, y = 0;
        gdk_event_get_position(ev, &x, &y);
        if (!w || gtk_drag_check_threshold(w, (int)field->_cellPressX, (int)field->_cellPressY, (int)x, (int)y)) {
            return FALSE;
        }
        g_idle_add(_cr_cell_begin_edit_idle_cb, (__bridge_retained void *)field);
        return FALSE;
    }
    return FALSE;
}

static void _cr_cell_focus_leave_cb(GtkEventControllerFocus *c, gpointer ud) {
    (void)c;
    [(__bridge NSTextField *)ud _peerUnfocused];
}

static void _cr_field_focus_enter_cb(GtkEventControllerFocus *c, gpointer ud) {
    (void)c;
    [(__bridge NSTextField *)ud _peerFocused];
}
#else
/* losing the keyboard focus ends editing, as the focus controller's "leave" does on GTK 4 */
static gboolean _cr_entry_focus_out_cb(GtkWidget *entry, GdkEvent *event, gpointer ud) {
    (void)entry; (void)event;
    [(__bridge NSTextField *)ud _peerUnfocused];
    return FALSE;
}

static gboolean _cr_entry_focus_in_cb(GtkWidget *entry, GdkEvent *event, gpointer ud) {
    (void)entry; (void)event;
    [(__bridge NSTextField *)ud _peerFocused];
    return FALSE;
}

/* The click on a cell: GTK 3 has no controller on the cell field to see it (the field is inert, the pointer goes
   through it), so the input router of the toplevel (gtk3/CRInput.m) reports presses and releases. State is kept for the
   one press in flight. */
static __weak NSTextField *g_cellPressField;
static GtkWidget *g_cellPressToplevel;

void _CRCellPointerPress(GtkWidget *toplevel, GtkWidget *deepest, guint button, GdkModifierType state, double x, double y) {
    g_cellPressField = nil;
    g_cellPressToplevel = NULL;
    /* a press anywhere but on the field being edited ends that edit (before the press does its own work) */
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(toplevel), "cr-editing-cell");
    if (editing && editing->_cellEditing) {
        GtkWidget *fw = [editing _peer];
        if (!fw || !deepest || !(deepest == fw || gtk_widget_is_ancestor(deepest, fw))) [editing _endCellEditing];
    }
    if (!deepest || !GTK_IS_ENTRY(deepest) || button != GDK_BUTTON_PRIMARY) return;
    if (state & (GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_META_MASK)) return;
    NSTextField *field = (__bridge NSTextField *)g_object_get_data(G_OBJECT(deepest), "cr-cell-field");
    if (!field || !field->_cellMode || field->_cellEditing) return;
    GtkWidget *row = _cr_cell_row(deepest);
    /* the router sees the press before the list does: the row is still as it was before this click */
    if (row && gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
        field->_cellPressReady = YES;
        field->_cellPressX = x;
        field->_cellPressY = y;
        g_cellPressField = field;
        g_cellPressToplevel = toplevel;
    }
}

void _CRCellPointerRelease(GtkWidget *toplevel, double x, double y) {
    NSTextField *field = g_cellPressField;
    g_cellPressField = nil;
    if (!field || !field->_cellPressReady || g_cellPressToplevel != toplevel) return;
    field->_cellPressReady = NO;
    if (!field->_cellMode || field->_cellEditing) return;
    if (gtk_drag_check_threshold(toplevel, (int)field->_cellPressX, (int)field->_cellPressY, (int)x, (int)y)) return;
    g_idle_add(_cr_cell_begin_edit_idle_cb, (__bridge_retained void *)field);
}
#endif /* CR_GTK == 4 */

static void _cr_cell_activate_cb(GtkEntry *e, gpointer ud) {
    (void)e;
    [(__bridge NSTextField *)ud _cellReturnPressed];
}

/* The cell fields of a row or any widget, in the order of the columns */
static void _cr_cell_collect_fields(GtkWidget *w, NSMutableArray *out) {
    NSTextField *f = (__bridge NSTextField *)g_object_get_data(G_OBJECT(w), "cr-cell-field");
    if (f) {
        if (f->_cellMode) [out addObject:f];
        return;
    }
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) _cr_cell_collect_fields(c, out);
}

/* Tab and Shift-Tab in a cell editor: commit it and edit the next (previous) editable cell of the row, then of the
   next (previous) row, which becomes the selected one, as AppKit's NSTabTextMovement does. NO at the end of the table:
   the edit is committed and the key goes on. */
static BOOL _cr_cell_move(NSTextField *field, BOOL backward) {
    GtkWidget *row = _cr_cell_row([field _peer]);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    if (!list || !GTK_IS_LIST_BOX(list)) return NO;
    NSMutableArray *cells = [NSMutableArray array];
    _cr_cell_collect_fields(row, cells);
    NSUInteger i = [cells indexOfObject:field];
    NSTextField *target = nil;
    GtkWidget *targetRow = NULL;
    if (i != NSNotFound) {
        if (!backward && i + 1 < cells.count) target = cells[i + 1];
        else if (backward && i > 0) target = cells[i - 1];
    }
    if (!target) {
        int step = backward ? -1 : 1;
        for (int n = gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(row)) + step; n >= 0; n += step) {
            GtkListBoxRow *r = gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), n);
            if (!r) break;
            NSMutableArray *next = [NSMutableArray array];
            _cr_cell_collect_fields(GTK_WIDGET(r), next);
            if (next.count) {
                target = backward ? next.lastObject : next.firstObject;
                targetRow = GTK_WIDGET(r);
                break;
            }
        }
    }
    [field _endCellEditing];
    if (!target) return NO;
    if (targetRow) {
        /* the target row becomes the one selected row (the list may allow several) */
        gtk_list_box_unselect_all(GTK_LIST_BOX(list));
        gtk_list_box_select_row(GTK_LIST_BOX(list), GTK_LIST_BOX_ROW(targetRow));
    }
    [target _beginCellEditing];
    return YES;
}

static gboolean _cr_cell_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (field->_cellEditing && keyval == GDK_KEY_Escape) {
        [field _cancelCellEditing];
        return TRUE;
    }
    if (field->_cellEditing && (keyval == GDK_KEY_Tab || keyval == GDK_KEY_ISO_Left_Tab || keyval == GDK_KEY_KP_Tab) &&
        !(state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK | GDK_META_MASK))) {
        BOOL backward = keyval == GDK_KEY_ISO_Left_Tab || (state & GDK_SHIFT_MASK);
        return _cr_cell_move(field, backward) ? TRUE : FALSE;
    }
    return FALSE;
}

static void _cr_cell_map_cb(GtkWidget *w, gpointer ud) {
    (void)w;
    [(__bridge NSTextField *)ud _cellMapped];
}

static void _cr_cell_unmap_cb(GtkWidget *w, gpointer ud) {
    (void)w;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (field->_cellEditing) [field _endCellEditing];
}

static gboolean _cr_cell_sel_check_cb(gpointer ud) {
    GtkListBox *box = GTK_LIST_BOX(ud);
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(box), "cr-editing-cell");
    if (editing && editing->_cellEditing) {
        GtkWidget *row = _cr_cell_row([editing _peer]);
        if (!row || !gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
            [editing _endCellEditing];
        }
    }
    g_object_unref(box);
    return G_SOURCE_REMOVE;
}

static void _cr_cell_list_sel_cb(GtkListBox *box, gpointer ud) {
    (void)ud;
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(box), "cr-editing-cell");
    if (!editing || !editing->_cellEditing) return;
    /* Defer until after _cr_selection_fix_cb restores single-click selection in multi-select lists. */
    g_idle_add(_cr_cell_sel_check_cb, g_object_ref(box));
}

static GtkWidget *_cr_cell_find_field(GtkWidget *w) {
    if (g_object_get_data(G_OBJECT(w), "cr-cell-field")) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *f = _cr_cell_find_field(c);
        if (f) return f;
    }
    return NULL;
}

/* Whether Return on this list edits the selected row (the list has editable cells and a selected row with one): the
   window then leaves the key to the table instead of pressing its default button, as the first responder has the key
   before the key equivalents in AppKit */
BOOL _CRCellListEditsOnReturn(GtkWidget *list) {
    if (!list || !GTK_IS_LIST_BOX(list) || !g_object_get_data(G_OBJECT(list), "cr-cell-keys")) return NO;
    GtkListBoxRow *row = gtk_list_box_get_selected_row(GTK_LIST_BOX(list));
    NSMutableArray *cells = [NSMutableArray array];
    if (row) _cr_cell_collect_fields(GTK_WIDGET(row), cells);
    return cells.count > 0;
}

/* Return on a selected row of a list edits its first text cell; NO when there is no such cell */
static BOOL _cr_cell_list_edit_selected(GtkWidget *box) {
    GtkListBoxRow *row = gtk_list_box_get_selected_row(GTK_LIST_BOX(box));
    GtkWidget *f = row ? _cr_cell_find_field(GTK_WIDGET(row)) : NULL;
    if (!f) return NO;
    NSTextField *field = (__bridge NSTextField *)g_object_get_data(G_OBJECT(f), "cr-cell-field");
    [field _beginCellEditing];
    return YES;
}

#if CR_GTK == 4
static void _cr_cell_root_pressed_cb(GtkGestureClick *g, int n, double x, double y, gpointer ud) {
    (void)g; (void)n;
    GtkWidget *root = GTK_WIDGET(ud);
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(root), "cr-editing-cell");
    if (!editing || !editing->_cellEditing) return;
    GtkWidget *fw = [editing _peer];
    GtkWidget *picked = gtk_widget_pick(root, x, y, GTK_PICK_DEFAULT);
    if (fw && picked && (picked == fw || gtk_widget_is_ancestor(picked, fw))) return;
    [editing _endCellEditing];
}

static gboolean _cr_cell_list_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode; (void)state;
    GtkListBox *box = GTK_LIST_BOX(ud);
    if (keyval != GDK_KEY_Return && keyval != GDK_KEY_KP_Enter) return FALSE;
    GtkWidget *focus = gtk_root_get_focus(gtk_widget_get_root(GTK_WIDGET(box)));
    if (focus && GTK_IS_EDITABLE(focus) && gtk_editable_get_editable(GTK_EDITABLE(focus))) return FALSE; /* editing */
    return _cr_cell_list_edit_selected(GTK_WIDGET(box)) ? TRUE : FALSE;
}
#else
/* GTK 3: the router gives the key of the focused widget (gtk3/CRInput.m) */
BOOL _CRCellKeyPressed(GtkWidget *focus, guint keyval, GdkModifierType state) {
    if (keyval != GDK_KEY_Return && keyval != GDK_KEY_KP_Enter) return NO;
    if (state & (GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_MOD1_MASK | GDK_SUPER_MASK | GDK_META_MASK)) return NO;
    /* the focus is on the list or a row of it (GTK 3 puts it on the row), as GTK 4's controller of the list hears it */
    GtkWidget *list = focus;
    while (list && !GTK_IS_LIST_BOX(list)) list = gtk_widget_get_parent(list);
    if (!list || !g_object_get_data(G_OBJECT(list), "cr-cell-keys")) return NO;
    if (GTK_IS_EDITABLE(focus) && gtk_editable_get_editable(GTK_EDITABLE(focus))) return NO; /* editing */
    return _cr_cell_list_edit_selected(list);
}
#endif

/* --- Making the peers --- */

CRViewPeer _crb_label_create(void) {
    GtkWidget *lbl = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
    _cr_gtk_add_class(lbl, "cr-text-label"); /* its padding: _crb_label_padding */
    return lbl;
}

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

CRViewPeer _crb_field_create(void *field) {
    GtkWidget *entry = gtk_entry_new();
    g_signal_connect(entry, "changed", G_CALLBACK(_cr_entry_changed_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_end_editing_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_activate_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_cell_activate_cb), field);
    g_signal_connect(entry, "map", G_CALLBACK(_cr_cell_map_cb), field);
    g_signal_connect(entry, "unmap", G_CALLBACK(_cr_cell_unmap_cb), field);
#if CR_GTK == 4
    GtkEventController *click = gtk_event_controller_legacy_new();
    gtk_event_controller_set_propagation_phase(click, GTK_PHASE_CAPTURE);
    g_signal_connect(click, "event", G_CALLBACK(_cr_cell_event_cb), field);
    gtk_widget_add_controller(entry, click);
    GtkEventController *focus = gtk_event_controller_focus_new();
    g_signal_connect(focus, "leave", G_CALLBACK(_cr_cell_focus_leave_cb), field);
    g_signal_connect(focus, "enter", G_CALLBACK(_cr_field_focus_enter_cb), field);
    gtk_widget_add_controller(entry, focus);
#else /* GTK 3 has no legacy and focus controllers: the focus is "focus-in/out-event" (out also with the window), the
         click on a cell is seen by the router (_CRCellPointerPress), and the windows of an inert entry are made
         pass-through when it is realized */
    g_signal_connect(entry, "focus-out-event", G_CALLBACK(_cr_entry_focus_out_cb), field);
    g_signal_connect(entry, "focus-in-event", G_CALLBACK(_cr_entry_focus_in_cb), field);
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
    [(__bridge NSSearchField *)user_data _sendSearchAction];
}

CRViewPeer _crb_search_field_create(void *field) {
    GtkWidget *entry = gtk_search_entry_new();
    g_signal_connect(entry, "changed", G_CALLBACK(_cr_search_changed_cb), field);
    g_signal_connect(entry, "search-changed", G_CALLBACK(_cr_search_delayed_cb), field);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_search_activate_cb), field);
    return entry;
}

void _crb_field_set_secure(CRViewPeer peer) {
    if (GTK_IS_ENTRY(peer)) {
        gtk_entry_set_visibility(GTK_ENTRY(peer), FALSE);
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
}

void _crb_field_set_on_emphasized(CRViewPeer peer, BOOL on) {
    if (on) {
        _cr_gtk_add_class(peer, "cr-on-emphasized");
    } else {
        _cr_gtk_remove_class(peer, "cr-on-emphasized");
    }
}

/* --- A field as the cell of a table --- */

BOOL _crb_field_is_in_table(CRViewPeer peer) {
    return _cr_cell_list(peer) != NULL;
}

void _crb_cell_set_table_text(CRViewPeer peer) {
    gtk_widget_set_can_focus(peer, FALSE);
    _cr_gtk_set_can_target(peer, FALSE);
    gtk_editable_set_editable(GTK_EDITABLE(peer), FALSE);
    _cr_entry_set_delegate_interactive(peer, FALSE);
}

void _crb_cell_leave(CRViewPeer peer, BOOL editable) {
#if CR_GTK == 4
    _cr_cell_set_cursor(peer, FALSE);
#endif
    gtk_editable_set_editable(GTK_EDITABLE(peer), editable ? TRUE : FALSE);
    gtk_widget_set_can_focus(peer, TRUE);
    _cr_entry_set_delegate_interactive(peer, TRUE);
}

void _crb_cell_enter(CRViewPeer peer, void *field) {
    GtkWidget *list = _cr_cell_list(peer);
    if (!list) return;
    g_object_set_data(G_OBJECT(peer), "cr-cell-field", field);
    if (!g_object_get_data(G_OBJECT(list), "cr-cell-keys")) {
        g_object_set_data(G_OBJECT(list), "cr-cell-keys", GINT_TO_POINTER(1));
#if CR_GTK == 4
        GtkEventController *keys = gtk_event_controller_key_new();
        gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
        g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_cell_list_key_cb), list);
        gtk_widget_add_controller(list, keys);
#endif /* GTK 3: the router gives Return to _CRCellKeyPressed */
        g_signal_connect(list, "selected-rows-changed", G_CALLBACK(_cr_cell_list_sel_cb), NULL);
    }
}

void _crb_cell_will_begin(CRViewPeer peer, NSTextField *field) {
    void *fieldPointer = (__bridge void *)field;
    GtkWidget *root = _cr_gtk_toplevel(peer);
    if (root) {
        NSTextField *prev = (__bridge NSTextField *)g_object_get_data(G_OBJECT(root), "cr-editing-cell");
        if (prev && prev != field && prev->_cellEditing) [prev _endCellEditing];
#if CR_GTK == 4
        if (!g_object_get_data(G_OBJECT(root), "cr-cell-click-away")) {
            g_object_set_data(G_OBJECT(root), "cr-cell-click-away", GINT_TO_POINTER(1));
            GtkGesture *click = gtk_gesture_click_new();
            gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click), GTK_PHASE_CAPTURE);
            g_signal_connect(click, "pressed", G_CALLBACK(_cr_cell_root_pressed_cb), root);
            gtk_widget_add_controller(root, GTK_EVENT_CONTROLLER(click));
        }
#endif /* GTK 3: the router sees every press of the toplevel (_CRCellPointerPress) */
        g_object_set_data(G_OBJECT(root), "cr-editing-cell", fieldPointer);
    }
    GtkWidget *list = _cr_cell_list(peer);
    if (list) {
        g_object_set_data(G_OBJECT(list), "cr-editing-cell", fieldPointer);
    }
}

void _crb_cell_begin(CRViewPeer peer) {
    _cr_gtk_add_class(peer, "cr-cell-editing");
#if CR_GTK == 4
    _cr_cell_set_cursor(peer, FALSE);
#endif
    gtk_editable_set_editable(GTK_EDITABLE(peer), TRUE);
    gtk_widget_set_can_focus(peer, TRUE);
    _cr_entry_set_delegate_interactive(peer, TRUE);
    gtk_widget_grab_focus(peer);
    gtk_editable_select_region(GTK_EDITABLE(peer), 0, -1);
}

/* The field is no longer noted as the edited one of its window and list */
static void _cr_cell_forget_edited(GtkWidget *peer, void *field) {
    GtkWidget *root = _cr_gtk_toplevel(peer);
    if (root && g_object_get_data(G_OBJECT(root), "cr-editing-cell") == field) {
        g_object_set_data(G_OBJECT(root), "cr-editing-cell", NULL);
    }
    GtkWidget *list = _cr_cell_list(peer);
    if (list && g_object_get_data(G_OBJECT(list), "cr-editing-cell") == field) {
        g_object_set_data(G_OBJECT(list), "cr-editing-cell", NULL);
    }
}

BOOL _crb_cell_end(CRViewPeer peer, void *field, BOOL wasEditing) {
    GtkWidget *widget = peer;
    GtkWidget *root = _cr_gtk_toplevel(widget);
    GtkWidget *row = _cr_cell_row(widget);
    GtkWidget *list = _cr_cell_list(widget);
    _cr_cell_forget_edited(widget, field);
    _cr_gtk_remove_class(widget, "cr-cell-editing");
#if CR_GTK == 4
    _cr_cell_set_cursor(widget, TRUE);
#endif
    gtk_editable_select_region(GTK_EDITABLE(widget), 0, 0);
    gtk_editable_set_editable(GTK_EDITABLE(widget), FALSE);
    gtk_widget_set_can_focus(widget, FALSE);
    _cr_entry_set_delegate_interactive(widget, FALSE);
    if (wasEditing && root && GTK_IS_WINDOW(root)) {
        GtkWidget *focus = _cr_gtk_focus(root);
        if (focus && (focus == widget || gtk_widget_is_ancestor(focus, widget))) {
            /* the table keeps the keyboard focus (the row, as AppKit's table is the first responder again), so
               that Return edits again and no default button gets it */
            if (row && list && gtk_widget_get_mapped(row)) gtk_widget_grab_focus(row);
            else gtk_window_set_focus(GTK_WINDOW(root), NULL);
        }
        return YES;
    }
    return NO;
}

void _crb_field_release(CRViewPeer peer, void *field) {
    if (g_object_get_data(G_OBJECT(peer), "cr-cell-field") == field) {
        g_object_set_data(G_OBJECT(peer), "cr-cell-field", NULL);
    }
    _cr_cell_forget_edited(peer, field);
}

/* --- Edit actions: the Edit menu's cut:, copy:, paste:, selectAll:, delete:, undo:, redo: for the text widget of a
   field or a text view (NSTextView uses the same two functions) --- */

/* Whether the action is available now: cut and delete need a selection in a text which can be changed, copy a
   selection, paste text on the clipboard, select all some text. Undo and redo have no state to ask for. */
BOOL _crb_edit_validate(CRViewPeer peer, SEL action) {
    GtkWidget *target = _cr_gtk_edit_target(peer);
    if (!target) return NO;
    const char *name = sel_getName(action);
    BOOL editable = _cr_gtk_edit_is_editable(target);
    if (strcmp(name, "cut:") == 0 || strcmp(name, "delete:") == 0) return editable && _cr_gtk_edit_has_selection(target);
    if (strcmp(name, "copy:") == 0) return _cr_gtk_edit_has_selection(target);
    if (strcmp(name, "paste:") == 0) return editable && _cr_gtk_clipboard_has_text();
    if (strcmp(name, "selectAll:") == 0) return _cr_gtk_edit_has_text(target);
    if (strcmp(name, "undo:") == 0 || strcmp(name, "redo:") == 0) return editable;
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
#if CR_GTK == 4
    else if (strcmp(name, "undo:") == 0) _cr_gtk_edit_undo(target);
    else if (strcmp(name, "redo:") == 0) _cr_gtk_edit_redo(target);
#endif
}

#if CR_GTK == 4
/* GTK 4's entries can undo, GTK 3's cannot: only then does a field answer these */
@implementation NSTextField (CRUndo)
- (void)undo:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(undo:)); }
- (void)redo:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(redo:)); }
@end
#endif
