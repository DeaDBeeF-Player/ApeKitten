/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <cairo.h>
#import <gdk-pixbuf/gdk-pixbuf.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import "../PDF/pdficon_cg.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSCell --- */

@implementation NSCell
@end

/* --- NSTextField (GTK4 GtkLabel / GtkEntry) --- */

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
    NSTextField *field = (__bridge NSTextField *)user_data;
    id target = field.target;
    SEL action = field.action;
    if (target && action) {
        IMP imp = class_getMethodImplementation(object_getClass(target), action);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, action, field);
        }
    }
}

@interface NSTextField () {
@public
    BOOL _isLabel;
    BOOL _cellMode;    /* a plain editable field in a table row: edited like AppKit does */
    BOOL _cellEditing;
    BOOL _cellPressReady;
    double _cellPressX;
    double _cellPressY;
    NSString *_cellOriginal; /* the text when editing began, for Escape and for telling whether it changed */
    BOOL _settingText;      /* the program is setting the text, which sends no text notifications */
    BOOL _textEditingBegun; /* the user changed the text since the field got focus or Return */
    NSString *_focusText;   /* the text when the field got the focus, which Escape puts back */
}
/* Escape in a field whose text the user changed: the old text is back and editing ends (the action is not sent).
   NO when there is nothing to cancel, then Escape goes on to the window. */
- (BOOL)_cancelUserEditing;
- (void)_cellMapped;
- (void)_beginCellEditing;
- (void)_endCellEditing;
- (void)_cancelCellEditing;
@end

/* Table cells (plain fields in a list row) are edited as on macOS: a click on the text of a row that was already
   selected, or Return on the selected row, starts editing; Return, Escape or leaving the field ends it. Before
   that the field is inert text and a click just selects the row. */
static GtkWidget *_cr_cell_row(GtkWidget *w) {
    for (GtkWidget *p = w; p; p = gtk_widget_get_parent(p)) {
        if (GTK_IS_LIST_BOX_ROW(p)) return p;
    }
    return NULL;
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
        GtkWidget *w = [field _gtkWidget];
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
        GtkWidget *row = _cr_cell_row([field _gtkWidget]);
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
        GtkWidget *w = [field _gtkWidget];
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
    NSTextField *field = (__bridge NSTextField *)ud;
    [field _textEndedEditing];
    [field _endCellEditing];
    if (!field.window) [field resignFirstResponder];
}

/* the field became the first responder (a subclass may record keys from now on) */
static void _cr_field_focus_enter_cb(GtkEventControllerFocus *c, gpointer ud) {
    (void)c;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (!field->_textEditingBegun) field->_focusText = [field stringValue];
    if (!field.window) [field becomeFirstResponder];
}
#else
/* losing the keyboard focus ends editing, as the focus controller's "leave" does on GTK 4 */
static gboolean _cr_entry_focus_out_cb(GtkWidget *entry, GdkEvent *event, gpointer ud) {
    (void)entry; (void)event;
    NSTextField *field = (__bridge NSTextField *)ud;
    [field _textEndedEditing];
    [field _endCellEditing];
    if (!field.window) [field resignFirstResponder];
    return FALSE;
}

/* the field became the first responder (a subclass may record keys from now on) */
static gboolean _cr_entry_focus_in_cb(GtkWidget *entry, GdkEvent *event, gpointer ud) {
    (void)entry; (void)event;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (!field->_textEditingBegun) field->_focusText = [field stringValue];
    if (!field.window) [field becomeFirstResponder];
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
        GtkWidget *fw = [editing _gtkWidget];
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
    NSTextField *field = (__bridge NSTextField *)ud;
    /* Return already sent the action (the other "activate" handler): the end of editing has nothing left to send */
    if (field->_cellEditing) field->_cellOriginal = [field stringValue];
    [field _endCellEditing];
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
    GtkWidget *row = _cr_cell_row([field _gtkWidget]);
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
        GtkWidget *row = _cr_cell_row([editing _gtkWidget]);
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
    GtkWidget *fw = [editing _gtkWidget];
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

/* --- Edit actions: the Edit menu's cut:, copy:, paste:, selectAll:, delete:, undo:, redo: for the text widget of a
   field or a text view (NSTextView uses the same two functions) --- */

BOOL _CRIsEditAction(SEL action) {
    static const char *const names[] = { "cut:", "copy:", "paste:", "selectAll:", "delete:", "undo:", "redo:" };
    const char *name = action ? sel_getName(action) : "";
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (strcmp(name, names[i]) == 0) return YES;
    }
    return NO;
}

/* Whether the action is available now: cut and delete need a selection in a text which can be changed, copy a
   selection, paste text on the clipboard, select all some text. Undo and redo have no state to ask for. */
BOOL _CRValidateEditAction(GtkWidget *widget, SEL action) {
    GtkWidget *target = _cr_gtk_edit_target(widget);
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

void _CRPerformEditAction(GtkWidget *widget, SEL action) {
    GtkWidget *target = _cr_gtk_edit_target(widget);
    if (!target || !_CRValidateEditAction(widget, action)) return;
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

@implementation NSTextField

+ (instancetype)labelWithString:(NSString *)stringValue {
    return [[self alloc] _initAsLabelWithString:stringValue];
}

+ (instancetype)wrappingLabelWithString:(NSString *)stringValue {
    NSTextField *lbl = [self labelWithString:stringValue];
    lbl.usesSingleLineMode = NO;
    if (lbl->_gtkWidget && lbl->_isLabel) {
        _cr_gtk_label_set_wrap(lbl->_gtkWidget, TRUE, PANGO_WRAP_WORD); /* WORD is the default mode */
    }
    return lbl;
}

+ (instancetype)textFieldWithString:(NSString *)stringValue {
    NSTextField *tf = [[self alloc] initWithFrame:NSZeroRect];
    if (stringValue) tf.stringValue = stringValue;
    return tf;
}

- (instancetype)_initAsLabelWithString:(NSString *)stringValue {
    _isLabel = YES;
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.cell = [[NSCell alloc] init];
        _editable = NO;
        _selectable = NO;
        if (_gtkWidget && stringValue) {
            gtk_label_set_text(GTK_LABEL(_gtkWidget), [stringValue UTF8String]);
        }
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    _isLabel = NO;
    self = [super initWithFrame:frameRect];
    if (self) {
        self.cell = [[NSCell alloc] init];
        _editable = YES;
        _selectable = YES;
        _bezeled = YES; /* AppKit's default for a text field */
        _drawsBackground = YES; /* AppKit's default for a text field */
        _usesSingleLineMode = YES;
    }
    return self;
}

- (GtkWidget *)_createGtkWidget {
    if (_isLabel) {
        GtkWidget *lbl = gtk_label_new("");
        gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
        return lbl;
    }
    GtkWidget *entry = gtk_entry_new();
    g_signal_connect(entry, "changed", G_CALLBACK(_cr_entry_changed_cb), (__bridge void *)self);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_end_editing_cb), (__bridge void *)self);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_activate_cb), (__bridge void *)self);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_cell_activate_cb), (__bridge void *)self);
    g_signal_connect(entry, "map", G_CALLBACK(_cr_cell_map_cb), (__bridge void *)self);
    g_signal_connect(entry, "unmap", G_CALLBACK(_cr_cell_unmap_cb), (__bridge void *)self);
#if CR_GTK == 4
    GtkEventController *click = gtk_event_controller_legacy_new();
    gtk_event_controller_set_propagation_phase(click, GTK_PHASE_CAPTURE);
    g_signal_connect(click, "event", G_CALLBACK(_cr_cell_event_cb), (__bridge void *)self);
    gtk_widget_add_controller(entry, click);
    GtkEventController *focus = gtk_event_controller_focus_new();
    g_signal_connect(focus, "leave", G_CALLBACK(_cr_cell_focus_leave_cb), (__bridge void *)self);
    g_signal_connect(focus, "enter", G_CALLBACK(_cr_field_focus_enter_cb), (__bridge void *)self);
    gtk_widget_add_controller(entry, focus);
#else /* GTK 3 has no legacy and focus controllers: the focus is "focus-in/out-event" (out also with the window), the
         click on a cell is seen by the router (_CRCellPointerPress), and the windows of an inert entry are made
         pass-through when it is realized */
    g_signal_connect(entry, "focus-out-event", G_CALLBACK(_cr_entry_focus_out_cb), (__bridge void *)self);
    g_signal_connect(entry, "focus-in-event", G_CALLBACK(_cr_entry_focus_in_cb), (__bridge void *)self);
    g_signal_connect_after(entry, "realize", G_CALLBACK(_cr_entry_realize_cb), NULL);
#endif
    /* GTK 3: a capture controller only works on a toplevel, and an entry does not use Escape: the bubble phase does */
    GtkEventController *keys = _cr_gtk_add_key(entry, CR_GTK == 4 ? GTK_PHASE_CAPTURE : GTK_PHASE_BUBBLE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_cell_key_cb), (__bridge void *)self);
    return entry;
}

- (void)_cellMapped {
    if (_isLabel || !_gtkWidget) return;
    BOOL plain = !_bordered && (!_bezeled || !_drawsBackground);
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    BOOL cell = plain && _editable && row && list && GTK_IS_LIST_BOX(list);
    if (plain && !_editable && row && list && GTK_IS_LIST_BOX(list)) {
        /* Selectable text in a table row cannot be clicked into (no caret, no focus): the click selects the row */
        gtk_widget_set_can_focus(_gtkWidget, FALSE);
        _cr_gtk_set_can_target(_gtkWidget, FALSE);
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), FALSE);
        _cr_entry_set_delegate_interactive(_gtkWidget, FALSE);
        return;
    }
    if (cell == _cellMode) return;
    _cellMode = cell;
    if (!cell) {
        _cellEditing = NO;
        _cellPressReady = NO;
#if CR_GTK == 4
        _cr_cell_set_cursor(_gtkWidget, FALSE);
#endif
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), _editable ? TRUE : FALSE);
        gtk_widget_set_can_focus(_gtkWidget, TRUE);
        _cr_entry_set_delegate_interactive(_gtkWidget, TRUE);
        return;
    }
    g_object_set_data(G_OBJECT(_gtkWidget), "cr-cell-field", (__bridge void *)self);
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
    [self _endCellEditing];
}

- (void)_beginCellEditing {
    if (!_cellMode || _cellEditing || !_gtkWidget) return;
    GtkWidget *root = _cr_gtk_toplevel(_gtkWidget);
    if (root) {
        NSTextField *prev = (__bridge NSTextField *)g_object_get_data(G_OBJECT(root), "cr-editing-cell");
        if (prev && prev != self && prev->_cellEditing) [prev _endCellEditing];
#if CR_GTK == 4
        if (!g_object_get_data(G_OBJECT(root), "cr-cell-click-away")) {
            g_object_set_data(G_OBJECT(root), "cr-cell-click-away", GINT_TO_POINTER(1));
            GtkGesture *click = gtk_gesture_click_new();
            gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click), GTK_PHASE_CAPTURE);
            g_signal_connect(click, "pressed", G_CALLBACK(_cr_cell_root_pressed_cb), root);
            gtk_widget_add_controller(root, GTK_EVENT_CONTROLLER(click));
        }
#endif /* GTK 3: the router sees every press of the toplevel (_CRCellPointerPress) */
        g_object_set_data(G_OBJECT(root), "cr-editing-cell", (__bridge void *)self);
    }
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    if (list && GTK_IS_LIST_BOX(list)) {
        g_object_set_data(G_OBJECT(list), "cr-editing-cell", (__bridge void *)self);
    }
    _cellEditing = YES;
    _cellPressReady = NO;
    _cellOriginal = [self stringValue];
    _cr_gtk_add_class(_gtkWidget, "cr-cell-editing");
#if CR_GTK == 4
    _cr_cell_set_cursor(_gtkWidget, FALSE);
#endif
    gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), TRUE);
    gtk_widget_set_can_focus(_gtkWidget, TRUE);
    _cr_entry_set_delegate_interactive(_gtkWidget, TRUE);
    gtk_widget_grab_focus(_gtkWidget);
    gtk_editable_select_region(GTK_EDITABLE(_gtkWidget), 0, -1);
}

/* Return and leaving the field end editing and send the action when the text changed; Escape puts the old text back */
- (void)_endCellEditing {
    if (!_cellMode || !_gtkWidget) return;
    BOOL wasEditing = _cellEditing;
    /* taking the focus away below makes the field lose it, which ends the edit again (GTK 3's focus-out is called
       from inside gtk_window_set_focus): that second call must find nothing left to do, and not forget the text */
    NSString *original = _cellOriginal;
    _cellOriginal = nil;
    _cellEditing = NO;
    _cellPressReady = NO;
    GtkWidget *root = _cr_gtk_toplevel(_gtkWidget);
    if (root && g_object_get_data(G_OBJECT(root), "cr-editing-cell") == (__bridge void *)self) {
        g_object_set_data(G_OBJECT(root), "cr-editing-cell", NULL);
    }
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    if (list && GTK_IS_LIST_BOX(list) && g_object_get_data(G_OBJECT(list), "cr-editing-cell") == (__bridge void *)self) {
        g_object_set_data(G_OBJECT(list), "cr-editing-cell", NULL);
    }
    _cr_gtk_remove_class(_gtkWidget, "cr-cell-editing");
#if CR_GTK == 4
    _cr_cell_set_cursor(_gtkWidget, TRUE);
#endif
    gtk_editable_select_region(GTK_EDITABLE(_gtkWidget), 0, 0);
    gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), FALSE);
    gtk_widget_set_can_focus(_gtkWidget, FALSE);
    _cr_entry_set_delegate_interactive(_gtkWidget, FALSE);
    if (wasEditing && root && GTK_IS_WINDOW(root)) {
        GtkWidget *focus = _cr_gtk_focus(root);
        if (focus && (focus == _gtkWidget || gtk_widget_is_ancestor(focus, _gtkWidget))) {
            /* the table keeps the keyboard focus (the row, as AppKit's table is the first responder again), so
               that Return edits again and no default button gets it */
            if (row && list && gtk_widget_get_mapped(row)) gtk_widget_grab_focus(row);
            else gtk_window_set_focus(GTK_WINDOW(root), NULL);
        }
        [self resignFirstResponder];
    }
    if (wasEditing && ![[self stringValue] isEqualToString:original ?: @""]) {
        id target = self.target;
        SEL action = self.action;
        if (target && action) {
            [NSApp sendAction:action to:target from:self];
        }
    }
}

- (void)_cancelCellEditing {
    if (_cellEditing && _cellOriginal) {
        [self setStringValue:_cellOriginal];
    }
    [self _endCellEditing];
}

- (void)dealloc {
    if (_gtkWidget) {
        if (g_object_get_data(G_OBJECT(_gtkWidget), "cr-cell-field") == (__bridge void *)self) {
            g_object_set_data(G_OBJECT(_gtkWidget), "cr-cell-field", NULL);
        }
        GtkWidget *root = _cr_gtk_toplevel(_gtkWidget);
        if (root && g_object_get_data(G_OBJECT(root), "cr-editing-cell") == (__bridge void *)self) {
            g_object_set_data(G_OBJECT(root), "cr-editing-cell", NULL);
        }
        GtkWidget *row = _cr_cell_row(_gtkWidget);
        GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
        if (list && GTK_IS_LIST_BOX(list) && g_object_get_data(G_OBJECT(list), "cr-editing-cell") == (__bridge void *)self) {
            g_object_set_data(G_OBJECT(list), "cr-editing-cell", NULL);
        }
    }
}

- (NSString *)stringValue {
    if (!_gtkWidget) return @"";
    const char *text = _isLabel
        ? gtk_label_get_text(GTK_LABEL(_gtkWidget))
        : _cr_gtk_editable_get_text(_gtkWidget);
    return text ? [NSString stringWithUTF8String:text] : @"";
}

- (void)setStringValue:(NSString *)stringValue {
    const char *cstr = stringValue ? [stringValue UTF8String] : "";
    if (!_gtkWidget) return;
    if (_isLabel) {
        gtk_label_set_text(GTK_LABEL(_gtkWidget), cstr);
    } else {
        BOOL changed = strcmp(_cr_gtk_editable_get_text(_gtkWidget), cstr) != 0;
        BOOL wasSetting = _settingText;
        _settingText = YES;
        _cr_gtk_editable_set_text(_gtkWidget, cstr);
        _settingText = wasSetting;
        _focusText = [NSString stringWithUTF8String:cstr]; /* what Escape puts back (no focus event may have come) */
        /* the width of static text follows the text, which GTK does not know about */
        /* (resizing the widget itself, so that every container above it places its views again) */
        if (changed && [self _staticTextWidth] >= 0) gtk_widget_queue_resize(_gtkWidget);
    }
}

- (void)_postTextNotification:(NSString *)name delegateSelector:(SEL)selector {
    NSNotification *note = [NSNotification notificationWithName:name object:self];
    id delegate = self.delegate;
    if (delegate && [delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:self];
}

/* The first edit begins editing (NSControlTextDidBeginEditing), each edit changes the text */
- (void)_textChangedByUser {
    if (_settingText || _isLabel) return;
    if (!_textEditingBegun) {
        _textEditingBegun = YES;
        [self _postTextNotification:NSControlTextDidBeginEditingNotification
                   delegateSelector:@selector(controlTextDidBeginEditing:)];
    }
    [self _postTextNotification:NSControlTextDidChangeNotification
               delegateSelector:@selector(controlTextDidChange:)];
}

- (BOOL)_cancelUserEditing {
    if (!_textEditingBegun || _isLabel) return NO;
    if (_focusText) [self setStringValue:_focusText];
    _textEditingBegun = NO;
    [self _postTextNotification:NSControlTextDidEndEditingNotification
               delegateSelector:@selector(controlTextDidEndEditing:)];
    return YES;
}

/* Return and losing the focus end editing, when the user changed the text */
- (void)_textEndedEditing {
    if (!_textEditingBegun) return;
    _textEditingBegun = NO;
    _focusText = [self stringValue];
    [self _postTextNotification:NSControlTextDidEndEditingNotification
               delegateSelector:@selector(controlTextDidEndEditing:)];
}

- (int)_staticTextWidth {
    if (_isLabel || !_gtkWidget || _editable || _bezeled || _bordered) return -1;
    GtkWidget *text = _cr_gtk_editable_text_widget(_gtkWidget);
    PangoLayout *layout = gtk_widget_create_pango_layout(text, _cr_gtk_editable_get_text(_gtkWidget));
    int width = 0;
    pango_layout_get_pixel_size(layout, &width, NULL);
    g_object_unref(layout);
    /* room for the cursor, without which GtkText scrolls the text */
    return width + 2;
}

/* An entry wants about 20 characters of width by itself, which a width constraint could only make larger.
   With a width of its own the entry is as wide as asked, no more. Reset when the width constraint is removed. */
- (void)_applyRequestedSizeWidth:(int)w height:(int)h {
    [super _applyRequestedSizeWidth:w height:h];
    if (_gtkWidget && !_isLabel) {
        if (w > 0) {
            _cr_gtk_editable_set_width_chars(_gtkWidget, 1);
            _cr_gtk_editable_set_max_width_chars(_gtkWidget, 1);
        } else if (w == -1) {
            _cr_gtk_editable_set_width_chars(_gtkWidget, -1);
            _cr_gtk_editable_set_max_width_chars(_gtkWidget, -1);
        }
    }
}

/* When allowed to compress horizontally, let an editable entry shrink below GTK's default ~20-char minimum
   while keeping a normal natural width. */
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    [super setContentCompressionResistancePriority:priority forOrientation:orientation];
    if (_gtkWidget && !_isLabel && orientation == NSLayoutConstraintOrientationHorizontal
        && priority < NSLayoutPriorityDefaultHigh) {
        int reqW = 0, reqH = 0;
        [self _requestedSizeWidth:&reqW height:&reqH];
        if (reqW <= 0) {
            _cr_gtk_editable_set_width_chars(_gtkWidget, 4);
            _cr_gtk_editable_set_max_width_chars(_gtkWidget, 20);
        }
    }
}

/* The numeric values of a text field are its text (AppKit has a number formatter do that; without one the
   number is written the way %g does, so 3.0 shows as "3" and 0.25 as "0.25"). */
- (double)doubleValue {
    return [[self stringValue] doubleValue];
}

- (void)setDoubleValue:(double)doubleValue {
    NSFormatter *formatter = self.formatter ?: self.cell.formatter;
    if (formatter) {
        [self setStringValue:[formatter stringForObjectValue:@(doubleValue)]];
        return;
    }
    char buf[64];
    snprintf(buf, sizeof(buf), "%g", doubleValue);
    [self setStringValue:[NSString stringWithUTF8String:buf]];
}

- (NSString *)placeholderString {
    if (!_gtkWidget || _isLabel) return nil;
    const char *ph = gtk_entry_get_placeholder_text(GTK_ENTRY(_gtkWidget));
    return ph ? [NSString stringWithUTF8String:ph] : nil;
}

- (void)setPlaceholderString:(NSString *)placeholderString {
    if (_gtkWidget && !_isLabel) {
        gtk_entry_set_placeholder_text(GTK_ENTRY(_gtkWidget),
                                       placeholderString ? [placeholderString UTF8String] : NULL);
    }
}

- (void)setEditable:(BOOL)editable {
    _editable = editable;
    if (_gtkWidget && !_isLabel) {
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), (editable && !(_cellMode && !_cellEditing)) ? TRUE : FALSE);
    }
    [self _updateEntryLook];
}

/* A field with neither bezel nor border is how programs make a label out of an NSTextField. It is backed by a
   GtkEntry, so take away what makes it look like one (frame, background, padding), and the focus when it can
   neither be edited nor selected. */
- (void)_updateEntryLook {
    if (!_gtkWidget || _isLabel) return;
    /* neither bezel nor border, or (the table cell idiom) no border and no background */
    BOOL plain = (!_bezeled && !_bordered) || (!_bordered && !_drawsBackground);
    if (plain) {
        _cr_gtk_add_class(_gtkWidget, "cr-plain-field");
    } else {
        _cr_gtk_remove_class(_gtkWidget, "cr-plain-field");
    }
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    BOOL tableReadOnly = plain && !_editable && row && list && GTK_IS_LIST_BOX(list);
    BOOL inert = (plain && !_editable && !_selectable) || tableReadOnly;
    BOOL nonEditingCell = _cellMode && !_cellEditing;
    gtk_widget_set_can_focus(_gtkWidget, (inert || nonEditingCell) ? FALSE : TRUE);
    _cr_gtk_set_can_target(_gtkWidget, inert ? FALSE : TRUE);
    _cr_entry_set_delegate_interactive(_gtkWidget, (inert || nonEditingCell) ? FALSE : TRUE);
}

- (void)setBezeled:(BOOL)bezeled { _bezeled = bezeled; [self _updateEntryLook]; }
- (void)setBordered:(BOOL)bordered { _bordered = bordered; [self _updateEntryLook]; }
- (void)setSelectable:(BOOL)selectable { _selectable = selectable; [self _updateEntryLook]; }
- (void)setDrawsBackground:(BOOL)drawsBackground { _drawsBackground = drawsBackground; [self _updateEntryLook]; }

- (void)setAlignment:(NSTextAlignment)alignment {
    [super setAlignment:alignment];
    float x = alignment == NSTextAlignmentCenter ? 0.5f : (alignment == NSTextAlignmentRight ? 1.0f : 0.0f);
    if (!_gtkWidget) return;
    if (_isLabel) {
        gtk_label_set_xalign(GTK_LABEL(_gtkWidget), x);
        GtkJustification just = alignment == NSTextAlignmentCenter ? GTK_JUSTIFY_CENTER
                              : (alignment == NSTextAlignmentRight ? GTK_JUSTIFY_RIGHT : GTK_JUSTIFY_LEFT);
        gtk_label_set_justify(GTK_LABEL(_gtkWidget), just);
    } else {
        _cr_gtk_editable_set_alignment(_gtkWidget, x);
    }
}

/* The Edit menu: the field which is the first responder takes these through the responder chain */
- (void)cut:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(cut:)); }
- (void)copy:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(copy:)); }
- (void)paste:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(paste:)); }
- (void)selectAll:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(selectAll:)); }
- (void)delete:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(delete:)); }
#if CR_GTK == 4
- (void)undo:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(undo:)); }
- (void)redo:(id)sender { (void)sender; _CRPerformEditAction(_gtkWidget, @selector(redo:)); }
#endif

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (!_CRIsEditAction(menuItem.action)) return YES;
    return _CRValidateEditAction(_gtkWidget, menuItem.action);
}

/* A field which is not the first responder is not the target of the Edit menu (the search of the views, which
   stands in for a first responder ApeKitten does not know, skips it) */
- (BOOL)_crSkipAsFallbackTargetForAction:(SEL)action { return _CRIsEditAction(action); }

@end

/* --- NSBox: a GtkSeparator for NSBoxSeparator, a view widget (it hosts subviews and draws) for every other type --- */

@implementation NSBox {
    NSColor *_borderColor;
    NSView *_contentView;
    NSArray<NSLayoutConstraint *> *_contentConstraints;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _borderWidth = 1.0;
        _contentViewMargins = NSMakeSize(5.0, 5.0);
    }
    return self;
}

/* Until the program sets one, a box's border is the text colour: programs draw their dividers with it, faded */
- (NSColor *)borderColor {
    return _borderColor ?: [NSColor labelColor];
}

/* A new box is of the type NSBoxPrimary (0), a view; programs make it a separator after creating it */
- (GtkWidget *)_createGtkWidget {
    return [super _createGtkWidget];
}

- (void)setBoxType:(NSBoxType)type {
    if (type == _boxType) return;
    BOOL toLine = (type == NSBoxSeparator);
    if (toLine != (_boxType == NSBoxSeparator)) {
        GtkWidget *parent = _gtkWidget ? gtk_widget_get_parent(_gtkWidget) : NULL;
        if (parent && !_cr_view_widget_is_view(parent)) {
            NSLog(@"NSBox: the type cannot change between separator and another type once the box is in a %s",
                  G_OBJECT_TYPE_NAME(parent));
            return;
        }
        [self _replaceWidgetWithSeparator:toLine parent:parent];
    }
    _boxType = type;
    [self setNeedsDisplay:YES];
}

/* The widget of the other kind takes the place of the one the box has (the box is a separator or a view widget, which
   is not something one widget can be both). Programs change the type right after creating the box, before it is in a
   view; a box in a view widget is moved over. */
- (void)_replaceWidgetWithSeparator:(BOOL)separator parent:(GtkWidget *)parent {
    GtkWidget *old = _gtkWidget;
    if (!old) return;
    if (separator) {
        /* a line has no content: the subviews go (their widgets are inside the old widget) */
        for (NSView *sub in [_subviews copy]) [sub removeFromSuperview];
        _contentView = nil;
        _contentConstraints = nil;
    }
    GtkWidget *neu = separator ? gtk_separator_new(GTK_ORIENTATION_HORIZONTAL) : [super _createGtkWidget];
    g_object_ref_sink(neu);
    g_object_set_data(G_OBJECT(neu), "cr-nsview", (__bridge void *)self);
    gtk_widget_set_name(neu, class_getName(object_getClass(self)));
    if (_hidden) _cr_gtk_set_visible(neu, FALSE);
    if (_requestedWidth > 0 || _requestedHeight > 0) gtk_widget_set_size_request(neu, _requestedWidth, _requestedHeight);
    if (parent) {
        _cr_gtk_unparent(old);
        _cr_view_widget_add(parent, neu);
    }
    if (_cr_view_widget_is_view(old)) ((_CRAutoLayoutGtkWidget *)old)->objc_container = NULL;
    _CRDisconnectWidgetSignals(old, (__bridge void *)self);
    g_object_set_data(G_OBJECT(old), "cr-nsview", NULL);
    _gtkWidget = neu;
    g_object_unref(old);
    [self _invalidateAutoLayout];
}

- (void)setFillColor:(NSColor *)color { _fillColor = color; [self setNeedsDisplay:YES]; }
- (void)setBorderColor:(NSColor *)color { _borderColor = color; [self setNeedsDisplay:YES]; }
- (void)setBorderWidth:(CGFloat)width { _borderWidth = width; [self setNeedsDisplay:YES]; }
- (void)setCornerRadius:(CGFloat)radius { _cornerRadius = radius; [self setNeedsDisplay:YES]; }

/* The view inside the box, there from the start (made when asked for); it fills the box, inset by the margins */
- (NSView *)contentView {
    if (!_contentView && _boxType != NSBoxSeparator) {
        self.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
    }
    return _contentView;
}

- (void)setContentView:(NSView *)view {
    if (view == _contentView || _boxType == NSBoxSeparator) return;
    if (_contentConstraints) [NSLayoutConstraint deactivateConstraints:_contentConstraints];
    [_contentView removeFromSuperview];
    _contentView = view;
    _contentConstraints = nil;
    if (!view) return;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:view];
    NSSize m = _contentViewMargins;
    _contentConstraints = @[
        [view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:m.width],
        [view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-m.width],
        [view.topAnchor constraintEqualToAnchor:self.topAnchor constant:m.height],
        [view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-m.height],
    ];
    [NSLayoutConstraint activateConstraints:_contentConstraints];
}

- (void)setContentViewMargins:(NSSize)margins {
    _contentViewMargins = margins;
    if (_contentConstraints.count == 4) {
        _contentConstraints[0].constant = margins.width;
        _contentConstraints[1].constant = -margins.width;
        _contentConstraints[2].constant = margins.height;
        _contentConstraints[3].constant = -margins.height;
        /* the box places the content view in its own allocation, which GTK repeats only when the box is queued */
        if (_gtkWidget) gtk_widget_queue_resize(_gtkWidget);
        [self _invalidateAutoLayout];
    }
}

/* Background and border of a box which is not a separator. Primary and Secondary are a faint panel (the text colour
   at a few percent over what is behind) with a hairline border, OldStyle only the border, Custom what the program set. */
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (_boxType == NSBoxSeparator) return;
    NSRect b = self.bounds;
    NSColor *fill = nil, *border = nil;
    CGFloat width = 1.0, radius = 0.0;
    switch (_boxType) {
    case NSBoxPrimary:
        fill = [[NSColor labelColor] colorWithAlphaComponent:0.05];
        border = _borderColor ?: [NSColor separatorColor];
        radius = 4.0;
        break;
    case NSBoxSecondary:
        fill = [[NSColor labelColor] colorWithAlphaComponent:0.09];
        border = _borderColor ?: [NSColor separatorColor];
        radius = 4.0;
        break;
    case NSBoxOldStyle:
        border = _borderColor ?: [NSColor separatorColor];
        break;
    default: /* NSBoxCustom */
        fill = _fillColor;
        border = _borderColor ?: [NSColor separatorColor];
        width = _borderWidth;
        radius = _cornerRadius;
        break;
    }
    if (fill && fill.alphaComponent > 0.0) {
        [fill setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:radius yRadius:radius] fill];
    }
    if (border && width > 0.0) {
        NSRect r = NSInsetRect(b, width / 2.0, width / 2.0);
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
        p.lineWidth = width;
        [border setStroke];
        [p stroke];
    }
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 1;
    if (outH) *outH = 2;
}

@end

/* --- NSImage (GdkPixbufLoader -> Cairo ARGB32 surface for GTK4) --- */

static cairo_surface_t *_cr_pixbuf_to_cairo_surface(GdkPixbuf *pb) {
    int w = gdk_pixbuf_get_width(pb);
    int h = gdk_pixbuf_get_height(pb);
    int nchan = gdk_pixbuf_get_n_channels(pb);
    int rowstride = gdk_pixbuf_get_rowstride(pb);
    const guchar *pixels = gdk_pixbuf_get_pixels(pb);

    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    unsigned char *dst = cairo_image_surface_get_data(surf);
    int dstStride = cairo_image_surface_get_stride(surf);

    for (int y = 0; y < h; y++) {
        const guchar *srcRow = pixels + y * rowstride;
        uint32_t *dstRow = (uint32_t *)(dst + y * dstStride);
        for (int x = 0; x < w; x++) {
            unsigned int r = srcRow[x * nchan + 0];
            unsigned int g = srcRow[x * nchan + 1];
            unsigned int b = srcRow[x * nchan + 2];
            unsigned int a = (nchan >= 4) ? srcRow[x * nchan + 3] : 255U;
            /* Cairo ARGB32 uses premultiplied alpha */
            r = (r * a + 127U) / 255U;
            g = (g * a + 127U) / 255U;
            b = (b * a + 127U) / 255U;
            dstRow[x] = (a << 24) | (r << 16) | (g << 8) | b;
        }
    }
    cairo_surface_mark_dirty(surf);
    return surf;
}

/* --- PDF images: the parsed icon, shared by content, and the bitmaps made from it ---
 *
 * A PDF image holds a CRPDFBox: the pdficon_t parsed from the bytes of the file. Boxes are shared through a
 * process-wide list keyed by a hash of the bytes (the same file loaded twice, or by two names, is parsed once) and
 * counted: the last NSImage which releases a box frees the icon.
 *
 * The bitmaps are rendered on demand at the pixel size of the destination (size in points times the scale of the
 * destination, at least 2 as the PNGs of the old path were 2x) and kept in one bounded LRU cache of CR_PDF_CACHE_MAX
 * entries and CR_PDF_CACHE_BYTES bytes, keyed by integers: (box id, pixel width, pixel height, template, tint). A
 * template image is rendered black with alpha and tinted before it is cached, so the tint is part of the key and a
 * theme change makes new entries, the old ones age out. A bitmap handed out has its own reference: eviction never
 * pulls one from under a caller. */

#define CR_PDF_CACHE_MAX 64
#define CR_PDF_CACHE_BYTES (16u * 1024u * 1024u)
#define CR_PDF_MAX_PIXELS 1024     /* a bigger destination gets the bitmap of this size, scaled by cairo */
#define CR_PDF_MIN_SCALE 2.0       /* the old PNGs were 2x; the real scale of the destination is HIDPI.4 */

typedef struct CRPDFBox {
    struct CRPDFBox *next;
    uint64_t hash;
    size_t length;
    uint32_t ident;
    int refs;
    pdficon_t *icon;
} CRPDFBox;

typedef struct {
    uint32_t ident;
    int width, height;
    uint8_t is_template;
    uint8_t handler;        /* the bitmap of an image drawn by a handler: counted apart from the PDF ones */
    uint32_t tint;          /* ARGB8888 of the tint colour; 0 for an image in its own colours */
    cairo_surface_t *surface;
    size_t bytes;
    uint64_t stamp;
} CRPDFBitmap;

typedef struct {
    unsigned renders, hits, entries;
    size_t bytes;
    unsigned parses, live_icons;
} CRImageStats;

static CRPDFBox *g_pdfBoxes;
static uint32_t g_pdfNextIdent = 1;
static CRPDFBitmap g_pdfBitmaps[CR_PDF_CACHE_MAX];
static unsigned g_pdfBitmapCount;
static size_t g_pdfBitmapBytes;
static uint64_t g_pdfClock;
static unsigned g_pdfRenders, g_pdfHits, g_pdfParses;
static unsigned g_handlerRenders, g_handlerHits;

static BOOL _cr_data_is_pdf(const unsigned char *bytes, size_t length) {
    /* the header may follow a few bytes of junk, within the first 1024 */
    size_t limit = length < 1024 ? length : 1024;
    for (size_t i = 0; i + 5 <= limit; i++) {
        if (memcmp(bytes + i, "%PDF-", 5) == 0) return YES;
    }
    return NO;
}

static uint64_t _cr_hash_bytes(const unsigned char *bytes, size_t length) {
    uint64_t h = 1469598103934665603ull;
    for (size_t i = 0; i < length; i++) {
        h = (h ^ bytes[i]) * 1099511628211ull;
    }
    return h;
}

/* A box for the bytes with one more reference, parsing them when no image has them yet; NULL if they are no PDF */
static CRPDFBox *_cr_pdf_box_retain(const unsigned char *bytes, size_t length) {
    uint64_t hash = _cr_hash_bytes(bytes, length);
    for (CRPDFBox *b = g_pdfBoxes; b; b = b->next) {
        if (b->hash == hash && b->length == length) {
            b->refs++;
            return b;
        }
    }
    pdficon_t *icon = NULL;
    if (pdficon_parse(bytes, length, &icon) != PDFICON_OK || !icon) return NULL;
    g_pdfParses++;
    CRPDFBox *box = calloc(1, sizeof(*box));
    if (!box) {
        pdficon_free(icon);
        return NULL;
    }
    box->hash = hash;
    box->length = length;
    box->ident = g_pdfNextIdent++;
    box->refs = 1;
    box->icon = icon;
    box->next = g_pdfBoxes;
    g_pdfBoxes = box;
    return box;
}

static void _cr_pdf_bitmap_drop(unsigned index) {
    CRPDFBitmap *e = &g_pdfBitmaps[index];
    g_pdfBitmapBytes -= e->bytes;
    cairo_surface_destroy(e->surface);
    g_pdfBitmaps[index] = g_pdfBitmaps[--g_pdfBitmapCount];
}

/* Drops the bitmaps of an image which goes away (a PDF box, or an image drawn by a handler) */
static void _cr_bitmaps_drop_ident(uint32_t ident) {
    for (unsigned i = 0; i < g_pdfBitmapCount;) {
        if (g_pdfBitmaps[i].ident == ident) _cr_pdf_bitmap_drop(i);
        else i++;
    }
}

static void _cr_pdf_box_release(CRPDFBox *box) {
    if (!box || --box->refs > 0) return;
    _cr_bitmaps_drop_ident(box->ident);
    for (CRPDFBox **p = &g_pdfBoxes; *p; p = &(*p)->next) {
        if (*p == box) {
            *p = box->next;
            break;
        }
    }
    pdficon_free(box->icon);
    free(box);
}

static uint32_t _cr_color_argb(NSColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    #define CR_BYTE(v) ((uint32_t)((v) < 0 ? 0 : (v) > 1 ? 255 : (v) * 255.0 + 0.5))
    return (CR_BYTE(a) << 24) | (CR_BYTE(r) << 16) | (CR_BYTE(g) << 8) | CR_BYTE(b);
    #undef CR_BYTE
}

static void _cr_tint_surface(cairo_surface_t *surf, NSColor *color);

/* The bitmap of an image (a PDF box, or an image drawn by a handler: `ident` names it) at the pixel size, made by
   `render` when the cache has none; with a reference of its own (cairo_surface_destroy it); NULL when it cannot be
   made. tint: the colour of a template image (an image in its own colours: nil). */
static cairo_surface_t *_cr_cached_bitmap(uint32_t ident, BOOL handler, int width, int height, BOOL is_template,
                                          NSColor *tint, cairo_surface_t *(^render)(int width, int height)) {
    if (width < 1 || height < 1) return NULL;
    if (width > CR_PDF_MAX_PIXELS) width = CR_PDF_MAX_PIXELS;
    if (height > CR_PDF_MAX_PIXELS) height = CR_PDF_MAX_PIXELS;
    uint32_t tint_key = is_template ? _cr_color_argb(tint) : 0;
    for (unsigned i = 0; i < g_pdfBitmapCount; i++) {
        CRPDFBitmap *e = &g_pdfBitmaps[i];
        if (e->ident == ident && e->width == width && e->height == height &&
            e->is_template == (uint8_t)is_template && e->tint == tint_key) {
            e->stamp = ++g_pdfClock;
            if (handler) g_handlerHits++;
            else g_pdfHits++;
            return cairo_surface_reference(e->surface);
        }
    }
    cairo_surface_t *surf = render(width, height);
    if (!surf) return NULL;
    if (handler) g_handlerRenders++;
    else g_pdfRenders++;
    if (getenv("APEKITTEN_DEBUG_PDF")) {
        fprintf(stderr, "apekitten: %s render %dx%d%s tint %08x (%u renders)\n", handler ? "handler" : "pdf", width,
                height, is_template ? " template" : "", tint_key, handler ? g_handlerRenders : g_pdfRenders);
    }
    if (is_template) _cr_tint_surface(surf, tint ?: [NSColor labelColor]);
    size_t bytes = (size_t)cairo_image_surface_get_stride(surf) * (size_t)height;
    /* make room: the least recently used entries go first */
    while (g_pdfBitmapCount > 0 && (g_pdfBitmapCount >= CR_PDF_CACHE_MAX || g_pdfBitmapBytes + bytes > CR_PDF_CACHE_BYTES)) {
        unsigned oldest = 0;
        for (unsigned i = 1; i < g_pdfBitmapCount; i++) {
            if (g_pdfBitmaps[i].stamp < g_pdfBitmaps[oldest].stamp) oldest = i;
        }
        _cr_pdf_bitmap_drop(oldest);
    }
    CRPDFBitmap *e = &g_pdfBitmaps[g_pdfBitmapCount++];
    e->ident = ident;
    e->width = width;
    e->height = height;
    e->handler = (uint8_t)handler;
    e->is_template = (uint8_t)is_template;
    e->tint = tint_key;
    e->surface = surf;
    e->bytes = bytes;
    e->stamp = ++g_pdfClock;
    g_pdfBitmapBytes += bytes;
    return cairo_surface_reference(surf);
}

/* The bitmap of the PDF icon at the pixel size (see _cr_cached_bitmap) */
static cairo_surface_t *_cr_pdf_bitmap(CRPDFBox *box, int width, int height, BOOL is_template, NSColor *tint) {
    if (!box) return NULL;
    return _cr_cached_bitmap(box->ident, NO, width, height, is_template, tint, ^cairo_surface_t *(int w, int h) {
        return (cairo_surface_t *)pdficon_cg_render_bitmap(box->icon, w, h, is_template);
    });
}

/* The bitmap of an image drawn by a handler (+imageWithSize:flipped:drawingHandler:) at the pixel size: the handler
   draws the size in points, the context is scaled to the pixels, so a bigger bitmap is as sharp as the pixels allow */
static cairo_surface_t *_cr_handler_bitmap(uint32_t ident, BOOL (^handler)(NSRect dstRect), BOOL flipped, NSSize size,
                                           int width, int height, BOOL is_template, NSColor *tint) {
    if (!handler || size.width <= 0.0 || size.height <= 0.0) return NULL;
    return _cr_cached_bitmap(ident, YES, width, height, is_template, tint, ^cairo_surface_t *(int w, int h) {
        cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
        if (cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) {
            cairo_surface_destroy(surf);
            return NULL;
        }
        cairo_t *cr = cairo_create(surf);
        cairo_scale(cr, (double)w / size.width, (double)h / size.height);
        _CRGraphicsContextPushCairo(cr, size.height, flipped);
        handler(NSMakeRect(0.0, 0.0, size.width, size.height));
        _CRGraphicsContextPop();
        cairo_destroy(cr);
        cairo_surface_flush(surf);
        return surf;
    });
}

/* Statistics and a reset, for the tests (declared there) */
void _CRImageCacheGetStats(CRImageStats *out) {
    if (!out) return;
    out->renders = g_pdfRenders;
    out->hits = g_pdfHits;
    out->entries = 0;
    out->bytes = 0;
    for (unsigned i = 0; i < g_pdfBitmapCount; i++) {
        if (g_pdfBitmaps[i].handler) continue; /* the bitmaps of the handler images are counted by the call below */
        out->entries++;
        out->bytes += g_pdfBitmaps[i].bytes;
    }
    out->parses = g_pdfParses;
    out->live_icons = 0;
    for (CRPDFBox *b = g_pdfBoxes; b; b = b->next) out->live_icons++;
}

/* The same for the bitmaps of the images drawn by a handler (they share the cache and its limits with the PDF ones) */
void _CRImageCacheGetHandlerStats(unsigned *renders, unsigned *hits, unsigned *entries) {
    if (renders) *renders = g_handlerRenders;
    if (hits) *hits = g_handlerHits;
    if (entries) {
        *entries = 0;
        for (unsigned i = 0; i < g_pdfBitmapCount; i++) *entries += g_pdfBitmaps[i].handler ? 1 : 0;
    }
}

/* Drops every bitmap and zeroes the counters (the parsed icons stay as long as an image holds them) */
void _CRImageCacheReset(void) {
    while (g_pdfBitmapCount > 0) _cr_pdf_bitmap_drop(g_pdfBitmapCount - 1);
    g_pdfRenders = g_pdfHits = g_pdfParses = 0;
    g_handlerRenders = g_handlerHits = 0;
}

/* The scale of a cairo context: the pixels of the target per unit of the user space, but at least `minimum` (a PDF
   image: 2 as the PNGs were; an image drawn by a handler: 1, it is as sharp as the destination) */
static double _cr_cairo_scale(cairo_t *cr, double minimum) {
    double scale = minimum;
    if (!cr) return scale;
    cairo_matrix_t m;
    cairo_get_matrix(cr, &m);
    double det = m.xx * m.yy - m.xy * m.yx;
    double s = sqrt(det < 0 ? -det : det);
    double dsx = 1, dsy = 1;
    cairo_surface_t *target = cairo_get_target(cr);
    if (target) cairo_surface_get_device_scale(target, &dsx, &dsy);
    s *= dsx > dsy ? dsx : dsy;
    return s > scale ? s : scale;
}

/* A pixel count for a size in points at a scale: large sizes are rounded up to 16 pixels so that a view which is
   resized continuously makes few different bitmaps */
static int _cr_pdf_pixels(double points, double scale) {
    long px = lround(points * scale);
    if (px < 1) px = 1;
    if (px > 128) px = (px + 15) / 16 * 16;
    return (int)px;
}

@interface NSImage () {
@public
    cairo_surface_t *_surface;
    NSSize _size;
    CRPDFBox *_pdf;                    /* a PDF image: the parsed icon, drawn at the size it is wanted at */
    cairo_surface_t *_pdfHeld;         /* the bitmap CGImageForProposedRect: returned last (PDF and handler images) */
    BOOL (^_handler)(NSRect dstRect);  /* an image drawn by a handler: drawn again at the pixel size it is wanted at */
    BOOL _handlerFlipped;
    uint32_t _handlerIdent;            /* the name of its bitmaps in the cache */
}
- (cairo_surface_t *)_copySurfaceForPixelWidth:(int)width height:(int)height tint:(NSColor *)tint;
- (cairo_surface_t *)_copySurfaceForDestination:(NSSize)points context:(cairo_t *)cr;
- (instancetype)_initWithPixelSize:(NSSize)size;
@end

static void _cr_register_tinted(NSImage *img);

/* The scale of the pictures which are made when no destination is known: that of the main screen (the key window's
   monitor), 1 or more. A handler image is as big as its size in points times this, a drawn image (lockFocus) too. */
static double _cr_default_image_scale(void) {
    double scale = [[NSScreen mainScreen] backingScaleFactor];
    return scale >= 1.0 ? scale : 1.0;
}

@implementation NSImage

/* An image whose bitmap has `size` pixels, whatever the scale of the screen: for the pictures AppKit draws itself on
   a canvas of pixels (the built-in images) */
- (instancetype)_initWithPixelSize:(NSSize)size {
    self = [super init];
    if (self) {
        _size = size;
        int w = (int)size.width;
        int h = (int)size.height;
        if (w > 0 && h > 0) {
            _surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
        }
    }
    return self;
}

/* An empty picture of the size in points. Its bitmap has the pixels of the screen's scale (a 16 point image on a 2x
   screen: 32 pixels), -lockFocus draws into it with the points of the image, so what the program draws is sharp. */
- (instancetype)initWithSize:(NSSize)size {
    self = [super init];
    if (self) {
        _size = size;
        double scale = _cr_default_image_scale();
        int w = (int)(size.width * scale + 1e-6);
        int h = (int)(size.height * scale + 1e-6);
        if (size.width >= 1.0 && size.height >= 1.0 && w > 0 && h > 0) {
            _surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
        }
    }
    return self;
}

/* The generic folder icon (the file type icon of a folder): a red folder, as macOS draws it */
+ (NSImage *)_genericFolderIcon {
    static NSImage *icon;
    if (icon) return icon;
    const int W = 56, H = 56; /* 2x of 28 points */
    NSImage *img = [[NSImage alloc] _initWithPixelSize:NSMakeSize(28, 28)];
    cairo_surface_destroy(img->_surface);
    img->_surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, W, H);
    cairo_t *cr = cairo_create(img->_surface);
    /* the back with its tab, then the front: both rounded */
    double r = 5.0;
    cairo_set_source_rgb(cr, 0.80, 0.22, 0.20);
    cairo_new_sub_path(cr);
    cairo_arc(cr, 6 + r, 8 + r, r, M_PI, 1.5 * M_PI);
    cairo_arc(cr, 24 - r, 8 + r, r, 1.5 * M_PI, 2 * M_PI);
    cairo_line_to(cr, 24, 12);
    cairo_line_to(cr, 50 - r, 12);
    cairo_arc(cr, 50 - r, 12 + r, r, 1.5 * M_PI, 2 * M_PI);
    cairo_line_to(cr, 50, 46 - r);
    cairo_arc(cr, 50 - r, 46 - r, r, 0, 0.5 * M_PI);
    cairo_arc(cr, 6 + r, 46 - r, r, 0.5 * M_PI, M_PI);
    cairo_close_path(cr);
    cairo_fill(cr);
    cairo_pattern_t *grad = cairo_pattern_create_linear(0, 18, 0, 46);
    cairo_pattern_add_color_stop_rgb(grad, 0, 0.95, 0.38, 0.34);
    cairo_pattern_add_color_stop_rgb(grad, 1, 0.85, 0.24, 0.22);
    cairo_set_source(cr, grad);
    cairo_new_sub_path(cr);
    cairo_arc(cr, 6 + r, 18 + r, r, M_PI, 1.5 * M_PI);
    cairo_arc(cr, 50 - r, 18 + r, r, 1.5 * M_PI, 2 * M_PI);
    cairo_arc(cr, 50 - r, 46 - r, r, 0, 0.5 * M_PI);
    cairo_arc(cr, 6 + r, 46 - r, r, 0.5 * M_PI, M_PI);
    cairo_close_path(cr);
    cairo_fill(cr);
    cairo_pattern_destroy(grad);
    cairo_destroy(cr);
    cairo_surface_flush(img->_surface);
    icon = img;
    return icon;
}

- (instancetype)initWithContentsOfFile:(NSString *)fileName {
    NSData *d = fileName ? [NSData dataWithContentsOfFile:fileName] : nil;
    self = d ? [self initWithData:d] : nil;
    /* a picture file named "...Template" is a template image (a PDF is tinted by the control which shows it) */
    if (self && self->_pdf && [[[fileName lastPathComponent] stringByDeletingPathExtension] hasSuffix:@"Template"]) {
        self.template = YES;
    }
    return self;
}

- (instancetype)initByReferencingFile:(NSString *)fileName {
    return [self initWithContentsOfFile:fileName];
}

- (instancetype)initWithData:(NSData *)data {
    if (!data || data.length == 0 || !data.bytes) return nil;
    if (_cr_data_is_pdf((const unsigned char *)data.bytes, data.length)) {
        /* a PDF: its page size is the size of the image; a file which does not parse is no image */
        CRPDFBox *box = _cr_pdf_box_retain((const unsigned char *)data.bytes, data.length);
        if (!box) return nil;
        self = [super init];
        if (!self) {
            _cr_pdf_box_release(box);
            return nil;
        }
        _pdf = box;
        _size = NSMakeSize((CGFloat)box->icon->width, (CGFloat)box->icon->height);
        return self;
    }
    GdkPixbufLoader *loader = gdk_pixbuf_loader_new();
    if (!loader) return nil;

    GError *err = NULL;
    gboolean ok = gdk_pixbuf_loader_write(loader, (const guchar *)data.bytes, (gsize)data.length, &err);
    if (err) { g_error_free(err); err = NULL; }
    gboolean closed = gdk_pixbuf_loader_close(loader, &err);
    if (err) { g_error_free(err); err = NULL; }

    GdkPixbuf *pb = (ok && closed) ? gdk_pixbuf_loader_get_pixbuf(loader) : NULL;
    if (!pb) {
        g_object_unref(loader);
        return nil;
    }

    self = [super init];
    if (self) {
        _surface = _cr_pixbuf_to_cairo_surface(pb);
        _size = NSMakeSize((CGFloat)gdk_pixbuf_get_width(pb), (CGFloat)gdk_pixbuf_get_height(pb));
    }
    g_object_unref(loader);
    return self;
}

- (void)dealloc {
    if (_surface) {
        cairo_surface_destroy(_surface);
        _surface = NULL;
    }
    if (_pdfHeld) {
        cairo_surface_destroy(_pdfHeld);
        _pdfHeld = NULL;
    }
    if (_pdf) {
        _cr_pdf_box_release(_pdf);
        _pdf = NULL;
    }
    if (_handlerIdent) {
        _cr_bitmaps_drop_ident(_handlerIdent);
        _handlerIdent = 0;
    }
}

/* The bitmap of a PDF image at a pixel size (<= 0: twice the size in points), tinted for a template image; with a
   reference of its own. The bitmap of an image drawn by a handler: the handler draws again at that pixel size (<= 0:
   the size in points times the scale of the screen). Any other image: its surface, whatever the size. */
- (cairo_surface_t *)_copySurfaceForPixelWidth:(int)width height:(int)height tint:(NSColor *)tint {
    if (_handler) {
        double scale = _cr_default_image_scale();
        if (width <= 0) width = (int)lround(_size.width * scale);
        if (height <= 0) height = (int)lround(_size.height * scale);
        if (width < 1) width = 1;
        if (height < 1) height = 1;
        return _cr_handler_bitmap(_handlerIdent, _handler, _handlerFlipped, _size, width, height, _template, tint);
    }
    if (!_pdf) return _surface ? cairo_surface_reference(_surface) : NULL;
    /* the default is exactly twice the size in points, as the 2x PNGs were (no rounding up: the layout of the
       widgets which show the bitmap at its size must not change) */
    if (width <= 0) width = (int)lround(_size.width * CR_PDF_MIN_SCALE);
    if (height <= 0) height = (int)lround(_size.height * CR_PDF_MIN_SCALE);
    if (width < 1) width = 1;
    if (height < 1) height = 1;
    return _cr_pdf_bitmap(_pdf, width, height, _template, tint);
}

/* The bitmap an NSImageView or a draw wants: the pixels of a destination of the size in points on the context */
- (cairo_surface_t *)_copySurfaceForDestination:(NSSize)points context:(cairo_t *)cr {
    if (!_pdf && !_handler) return _surface ? cairo_surface_reference(_surface) : NULL;
    double scale = _cr_cairo_scale(cr, _pdf ? CR_PDF_MIN_SCALE : 1.0);
    return [self _copySurfaceForPixelWidth:_cr_pdf_pixels(points.width, scale)
                                    height:_cr_pdf_pixels(points.height, scale)
                                      tint:nil];
}

/* Tests: the bitmap at a pixel size, with a reference of its own; tint nil: the label colour for a template */
cairo_surface_t *_CRImageCopySurface(NSImage *image, int pixelWidth, int pixelHeight, NSColor *tint) {
    return [image _copySurfaceForPixelWidth:pixelWidth height:pixelHeight tint:tint];
}

- (NSSize)size { return _size; }
- (void)setSize:(NSSize)size { _size = size; }

/* Drawing into the image: the program draws in the points of the image, the bitmap has the pixels of the scale it was
   made at (a 2x bitmap for an image of 16 points on a 2x screen), so the drawing is sharp and the size stays in points */
- (void)lockFocus {
    if (!_surface && _size.width > 0 && _size.height > 0) {
        double scale = _cr_default_image_scale();
        int w = (int)(_size.width * scale + 1e-6), h = (int)(_size.height * scale + 1e-6);
        if (w > 0 && h > 0) _surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    }
    if (_surface) {
        cairo_t *cr = cairo_create(_surface);
        if (_size.width > 0 && _size.height > 0) {
            cairo_scale(cr, (double)cairo_image_surface_get_width(_surface) / _size.width,
                        (double)cairo_image_surface_get_height(_surface) / _size.height);
        }
        _CRGraphicsContextPushCairo(cr, _size.height, NO);
    }
}

- (void)lockFocusFlipped:(BOOL)flipped {
    (void)flipped;
    [self lockFocus];
}

- (void)unlockFocus {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    cairo_t *cr = ctx ? (cairo_t *)ctx.CGContext : NULL;
    _CRGraphicsContextPop();
    if (cr) cairo_destroy(cr);
    if (_surface) {
        cairo_surface_flush(_surface);
        if (_template) {
            _cr_tint_surface(_surface, [NSColor labelColor]);
            _cr_register_tinted(self);
        }
    }
}

- (void)addRepresentation:(id)imageRep {
    (void)imageRep;
}

- (void)drawInRect:(NSRect)rect {
    [self drawInRect:rect fromRect:NSZeroRect operation:2 fraction:1.0];
}

- (void)drawAtPoint:(NSPoint)point
           fromRect:(NSRect)fromRect
          operation:(NSUInteger)op
           fraction:(CGFloat)delta {
    [self drawInRect:NSMakeRect(point.x, point.y, _size.width, _size.height)
            fromRect:fromRect
           operation:op
            fraction:delta];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta
    respectFlipped:(BOOL)respectContextIsFlipped
             hints:(NSDictionary *)hints {
    (void)respectContextIsFlipped;
    (void)hints;
    [self drawInRect:dstSpacePortionRect fromRect:srcSpacePortionRect operation:op fraction:delta];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta {
    (void)srcSpacePortionRect;
    (void)op;
    if (!_surface && !_pdf && !_handler) return;
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx) return;
    CGContextRef cg = ctx.CGContext;
    if (!cg) return;
    (void)delta;
    if (_pdf || _handler) {
        /* drawn from the vectors (or by the handler) at the pixel size of the destination (an icon without geometry
           draws nothing) */
        if (dstSpacePortionRect.size.width <= 0 || dstSpacePortionRect.size.height <= 0) return;
        cairo_surface_t *bitmap = [self _copySurfaceForDestination:dstSpacePortionRect.size context:cg];
        if (!bitmap) return;
        CGContextSaveGState(cg);
        CGContextDrawImage(cg, dstSpacePortionRect, (CGImageRef)bitmap);
        CGContextRestoreGState(cg);
        cairo_surface_destroy(bitmap);
        return;
    }
    CGContextSaveGState(cg);
    CGContextDrawImage(cg, dstSpacePortionRect, (CGImageRef)_surface);
    CGContextRestoreGState(cg);
}

/* Makes every pixel of a template image the given colour, keeping its alpha (what AppKit does when it draws one) */
static void _cr_tint_surface(cairo_surface_t *surf, NSColor *color) {
    if (!surf || cairo_surface_get_type(surf) != CAIRO_SURFACE_TYPE_IMAGE) return;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf), h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    unsigned char *data = cairo_image_surface_get_data(surf);
    for (int y = 0; y < h; y++) {
        uint32_t *row = (uint32_t *)(data + y * stride);
        for (int x = 0; x < w; x++) {
            unsigned int alpha = row[x] >> 24;
            /* premultiplied */
            row[x] = (alpha << 24) | ((unsigned int)(r * alpha + 0.5) << 16) | ((unsigned int)(g * alpha + 0.5) << 8)
                   | (unsigned int)(b * alpha + 0.5);
        }
    }
    cairo_surface_mark_dirty(surf);
}

/* Template pictures that were tinted with the label colour, repainted when the theme changes */
static NSMutableArray<NSImage *> *g_tintedImages;

static void _cr_register_tinted(NSImage *img) {
    if (!img) return;
    if (!g_tintedImages) g_tintedImages = [NSMutableArray array];
    if (![g_tintedImages containsObject:img]) {
        [g_tintedImages addObject:img];
    }
}

- (void)setTemplate:(BOOL)flag {
    _template = flag;
    /* a PDF image and an image drawn by a handler are tinted when their bitmap is made (the tint is part of the cache
       key): nothing to repaint */
    if (flag && !_pdf && !_handler) {
        if (_surface) {
            _cr_tint_surface(_surface, [NSColor labelColor]);
        }
        _cr_register_tinted(self);
    }
}

void _CRRetintTemplateImages(void) {
    NSColor *label = [NSColor labelColor];
    for (NSImage *img in g_tintedImages) {
        _cr_tint_surface(img->_surface, label);
    }
}

/* The picture files of the program, found in the resource directories: "name.pdf" first (drawn from its vectors at
   the size it is wanted at, the size in points is the page size), then the PNGs "name@2x.png" (twice the pixels of
   the size in points) or "name.png". A name may carry ".pdf" or ".png", as AppKit allows no extension for some. */
static NSImage *_cr_load_named_image(NSString *name) {
    NSString *base = name;
    if ([base hasSuffix:@".pdf"] || [base hasSuffix:@".png"]) base = [base substringToIndex:base.length - 4];
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *pdfPath = [bundle pathForResource:base ofType:@"pdf"];
    if (pdfPath) {
        NSImage *pdf = [[NSImage alloc] initWithContentsOfFile:pdfPath];
        if (pdf) {
            if ([base hasSuffix:@"Template"]) pdf.template = YES;
            return pdf;
        }
        /* a PDF which does not parse: the PNG of the same name, if there is one, else nothing */
    }
    NSString *path = [bundle pathForResource:[base stringByAppendingString:@"@2x"] ofType:@"png"];
    CGFloat scale = 2.0;
    if (!path) {
        path = [bundle pathForResource:base ofType:@"png"];
        scale = 1.0;
    }
    if (!path) return nil;
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
    if (!img) return nil;
    img.size = NSMakeSize(img.size.width / scale, img.size.height / scale);
    if ([base hasSuffix:@"Template"]) {
        img.template = YES;
    }
    return img;
}

/* Built-in AppKit system images and SF Symbols, drawn with cairo on a 16 pt @2x (32x32 px) canvas.
   Template images are drawn in solid black and tinted via `img.template = YES` (which also registers
   them for dark/light theme re-tinting). Non-template status/folder images keep their own colours. */
typedef enum {
    CRImgNone = 0,
    CRImgAdd,
    CRImgRemove,
    CRImgStopProgress,
    CRImgXMark,
    CRImgListView,
    CRImgAction,
    CRImgMultipleDocuments,
    CRImgDocument,
    CRImgCaution,
    CRImgRefresh,
    CRImgSearch,
    CRImgFollowLink,
    CRImgGoLeft,
    CRImgGoRight,
    CRImgChevronUp,
    CRImgChevronDown,
    CRImgQuickLook,
    CRImgShare,
    CRImgIconView,
    CRImgColumnView,
    CRImgFlowView,
    CRImgPath,
    CRImgSidebar,
    CRImgLockLocked,
    CRImgLockUnlocked,
    CRImgHome,
    CRImgBookmarks,
    CRImgEnterFullScreen,
    CRImgExitFullScreen,
    CRImgCheckmark,
    CRImgFolderTemplate,
    CRImgFolderSmart,
    CRImgFolderColor,
    CRImgTrashEmpty,
    CRImgTrashFull,
    CRImgInfo,
    CRImgAdvanced,
    CRImgNetwork,
    CRImgUser,
    CRImgUserGroup,
    CRImgComputer,
    CRImgStatusAvailable,
    CRImgStatusPartiallyAvailable,
    CRImgStatusUnavailable,
    CRImgStatusNone,
    CRImgPlay,
    CRImgPause,
    CRImgStop,
    CRImgPlayPause,
    CRImgSkipBack,
    CRImgSkipAhead,
    CRImgRewind,
    CRImgFastForward,
    CRImgVolumeMute,
    CRImgVolumeLow,
    CRImgVolumeMedium,
    CRImgVolumeHigh,
} _CRBuiltinImageKind;

static _CRBuiltinImageKind _cr_lookup_builtin_kind(NSString *name) {
    static const struct { const char *name; _CRBuiltinImageKind kind; } map[] = {
        /* Standard AppKit NSImageName* */
        { "NSAddTemplate", CRImgAdd },
        { "NSRemoveTemplate", CRImgRemove },
        { "NSStopProgressTemplate", CRImgStopProgress },
        { "NSStopProgressFreestandingTemplate", CRImgStopProgress },
        { "NSListViewTemplate", CRImgListView },
        { "NSActionTemplate", CRImgAction },
        { "NSPreferencesGeneral", CRImgAction },
        { "NSMultipleDocuments", CRImgMultipleDocuments },
        { "NSCaution", CRImgCaution },
        { "NSInvalidDataFreestandingTemplate", CRImgCaution },
        { "NSRefreshTemplate", CRImgRefresh },
        { "NSRefreshFreestandingTemplate", CRImgRefresh },
        { "NSRevealFreestandingTemplate", CRImgSearch },
        { "NSFollowLinkFreestandingTemplate", CRImgFollowLink },
        { "NSGoLeftTemplate", CRImgGoLeft },
        { "NSGoBackTemplate", CRImgGoLeft },
        { "NSGoRightTemplate", CRImgGoRight },
        { "NSGoForwardTemplate", CRImgGoRight },
        { "NSQuickLookTemplate", CRImgQuickLook },
        { "NSShareTemplate", CRImgShare },
        { "NSIconViewTemplate", CRImgIconView },
        { "NSColumnViewTemplate", CRImgColumnView },
        { "NSFlowViewTemplate", CRImgFlowView },
        { "NSPathTemplate", CRImgPath },
        { "NSLockLockedTemplate", CRImgLockLocked },
        { "NSLockUnlockedTemplate", CRImgLockUnlocked },
        { "NSHomeTemplate", CRImgHome },
        { "NSBookmarksTemplate", CRImgBookmarks },
        { "NSSmartBadgeTemplate", CRImgFolderSmart },
        { "NSEnterFullScreenTemplate", CRImgEnterFullScreen },
        { "NSExitFullScreenTemplate", CRImgExitFullScreen },
        { "NSMenuOnStateTemplate", CRImgCheckmark },
        { "NSMenuMixedStateTemplate", CRImgRemove },
        { "NSFolder", CRImgFolderColor },
        { "NSFolderBurnable", CRImgFolderColor },
        { "NSFolderSmart", CRImgFolderSmart },
        { "NSTrashEmpty", CRImgTrashEmpty },
        { "NSTrashFull", CRImgTrashFull },
        { "NSInfo", CRImgInfo },
        { "NSAdvanced", CRImgAdvanced },
        { "NSNetwork", CRImgNetwork },
        { "NSUser", CRImgUser },
        { "NSUserGroup", CRImgUserGroup },
        { "NSEveryone", CRImgUserGroup },
        { "NSComputer", CRImgComputer },
        { "NSApplicationIcon", CRImgComputer },
        { "NSStatusAvailable", CRImgStatusAvailable },
        { "NSStatusPartiallyAvailable", CRImgStatusPartiallyAvailable },
        { "NSStatusUnavailable", CRImgStatusUnavailable },
        { "NSStatusNone", CRImgStatusNone },
        /* TouchBar templates */
        { "NSTouchBarPlayTemplate", CRImgPlay },
        { "NSTouchBarPauseTemplate", CRImgPause },
        { "NSTouchBarPlayPauseTemplate", CRImgPlayPause },
        { "NSTouchBarSkipBackTemplate", CRImgSkipBack },
        { "NSTouchBarSkipAheadTemplate", CRImgSkipAhead },
        { "NSTouchBarRewindTemplate", CRImgRewind },
        { "NSTouchBarFastForwardTemplate", CRImgFastForward },
        { "NSTouchBarAddTemplate", CRImgAdd },
        { "NSTouchBarDeleteTemplate", CRImgTrashEmpty },
        { "NSTouchBarSearchTemplate", CRImgSearch },
        { "NSTouchBarFolderTemplate", CRImgFolderTemplate },
        { "NSTouchBarSidebarTemplate", CRImgSidebar },
        { "NSTouchBarAudioOutputMuteTemplate", CRImgVolumeMute },
        { "NSTouchBarAudioOutputVolumeLowTemplate", CRImgVolumeLow },
        { "NSTouchBarAudioOutputVolumeMediumTemplate", CRImgVolumeMedium },
        { "NSTouchBarAudioOutputVolumeHighTemplate", CRImgVolumeHigh },
        { "NSTouchBarGoBackTemplate", CRImgGoLeft },
        { "NSTouchBarGoForwardTemplate", CRImgGoRight },
        { "NSTouchBarRefreshTemplate", CRImgRefresh },
        { "NSTouchBarShareTemplate", CRImgShare },
        /* SF Symbols */
        { "plus", CRImgAdd },
        { "plus.circle", CRImgAdd },
        { "minus", CRImgRemove },
        { "minus.circle", CRImgRemove },
        { "xmark", CRImgXMark },
        { "xmark.circle", CRImgStopProgress },
        { "xmark.circle.fill", CRImgStopProgress },
        { "list.bullet", CRImgListView },
        { "gearshape", CRImgAction },
        { "gearshape.fill", CRImgAction },
        { "gear", CRImgAction },
        { "doc", CRImgDocument },
        { "doc.text", CRImgDocument },
        { "doc.on.doc", CRImgMultipleDocuments },
        { "exclamationmark.triangle", CRImgCaution },
        { "exclamationmark.triangle.fill", CRImgCaution },
        { "info.circle", CRImgInfo },
        { "info.circle.fill", CRImgInfo },
        { "magnifyingglass", CRImgSearch },
        { "arrow.clockwise", CRImgRefresh },
        { "arrow.counterclockwise", CRImgRefresh },
        { "arrow.right.circle", CRImgFollowLink },
        { "chevron.left", CRImgGoLeft },
        { "arrow.left", CRImgGoLeft },
        { "chevron.right", CRImgGoRight },
        { "arrow.right", CRImgGoRight },
        { "chevron.up", CRImgChevronUp },
        { "chevron.down", CRImgChevronDown },
        { "eye", CRImgQuickLook },
        { "eye.fill", CRImgQuickLook },
        { "square.and.arrow.up", CRImgShare },
        { "square.grid.2x2", CRImgIconView },
        { "rectangle.split.3x1", CRImgColumnView },
        { "sidebar.left", CRImgSidebar },
        { "lock", CRImgLockLocked },
        { "lock.fill", CRImgLockLocked },
        { "lock.open", CRImgLockUnlocked },
        { "lock.open.fill", CRImgLockUnlocked },
        { "house", CRImgHome },
        { "house.fill", CRImgHome },
        { "book", CRImgBookmarks },
        { "bookmark", CRImgBookmarks },
        { "folder", CRImgFolderTemplate },
        { "folder.fill", CRImgFolderTemplate },
        { "folder.badge.gearshape", CRImgFolderSmart },
        { "trash", CRImgTrashEmpty },
        { "trash.fill", CRImgTrashFull },
        { "globe", CRImgNetwork },
        { "network", CRImgNetwork },
        { "person", CRImgUser },
        { "person.fill", CRImgUser },
        { "person.2", CRImgUserGroup },
        { "person.2.fill", CRImgUserGroup },
        { "person.3", CRImgUserGroup },
        { "desktopcomputer", CRImgComputer },
        { "checkmark", CRImgCheckmark },
        { "play", CRImgPlay },
        { "play.fill", CRImgPlay },
        { "pause", CRImgPause },
        { "pause.fill", CRImgPause },
        { "stop", CRImgStop },
        { "stop.fill", CRImgStop },
        { "playpause", CRImgPlayPause },
        { "playpause.fill", CRImgPlayPause },
        { "backward.end", CRImgSkipBack },
        { "backward.end.fill", CRImgSkipBack },
        { "forward.end", CRImgSkipAhead },
        { "forward.end.fill", CRImgSkipAhead },
        { "backward", CRImgRewind },
        { "backward.fill", CRImgRewind },
        { "forward", CRImgFastForward },
        { "forward.fill", CRImgFastForward },
        { "speaker.slash", CRImgVolumeMute },
        { "speaker.slash.fill", CRImgVolumeMute },
        { "speaker.fill", CRImgVolumeLow },
        { "speaker.wave.1", CRImgVolumeLow },
        { "speaker.wave.2", CRImgVolumeMedium },
        { "speaker.wave.3", CRImgVolumeHigh },
        { "arrow.up.left.and.arrow.down.right", CRImgEnterFullScreen },
        { "arrow.down.right.and.arrow.up.left", CRImgExitFullScreen },
        { "sliders.horizontal", CRImgAdvanced },
    };
    const char *utf8 = [name UTF8String];
    if (!utf8) return CRImgNone;
    size_t count = sizeof(map) / sizeof(map[0]);
    for (size_t i = 0; i < count; i++) {
        if (strcmp(utf8, map[i].name) == 0) return map[i].kind;
    }
    return CRImgNone;
}

static void _cr_draw_speaker_cone(cairo_t *cr) {
    cairo_move_to(cr, 5, 12.5);
    cairo_line_to(cr, 10, 12.5);
    cairo_line_to(cr, 16, 7.5);
    cairo_line_to(cr, 16, 24.5);
    cairo_line_to(cr, 10, 19.5);
    cairo_line_to(cr, 5, 19.5);
    cairo_close_path(cr);
    cairo_fill(cr);
}

static void _cr_draw_status_dot(cairo_t *cr, double r, double g, double b) {
    cairo_arc(cr, 16, 16, 9.5, 0, 2.0 * M_PI);
    cairo_set_source_rgb(cr, r, g, b);
    cairo_fill_preserve(cr);
    cairo_set_source_rgba(cr, 0, 0, 0, 0.22);
    cairo_set_line_width(cr, 1.5);
    cairo_stroke(cr);
}

static NSImage *_cr_builtin_image(NSString *name) {
    _CRBuiltinImageKind kind = _cr_lookup_builtin_kind(name);
    if (kind == CRImgNone) return nil;
    if (kind == CRImgFolderColor) return [NSImage _genericFolderIcon];

    NSImage *img = [[NSImage alloc] _initWithPixelSize:NSMakeSize(32, 32)];
    if (!img->_surface) return nil;
    cairo_t *cr = cairo_create(img->_surface);
    cairo_set_line_width(cr, 2.4);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
    BOOL isTemplate = YES;

    switch (kind) {
        case CRImgAdd: /* + */
            cairo_move_to(cr, 8, 16); cairo_line_to(cr, 24, 16);
            cairo_move_to(cr, 16, 8); cairo_line_to(cr, 16, 24);
            cairo_stroke(cr);
            break;
        case CRImgRemove: /* - */
            cairo_move_to(cr, 8, 16); cairo_line_to(cr, 24, 16);
            cairo_stroke(cr);
            break;
        case CRImgStopProgress: /* x in a circle */
            cairo_arc(cr, 16, 16, 11, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_move_to(cr, 11.5, 11.5); cairo_line_to(cr, 20.5, 20.5);
            cairo_move_to(cr, 20.5, 11.5); cairo_line_to(cr, 11.5, 20.5);
            cairo_stroke(cr);
            break;
        case CRImgXMark: /* x */
            cairo_move_to(cr, 9, 9); cairo_line_to(cr, 23, 23);
            cairo_move_to(cr, 23, 9); cairo_line_to(cr, 9, 23);
            cairo_stroke(cr);
            break;
        case CRImgListView: /* list */
            for (int i = 0; i < 3; i++) {
                cairo_arc(cr, 8, 9 + i * 7, 1.4, 0, 2.0 * M_PI); cairo_fill(cr);
                cairo_move_to(cr, 13, 9 + i * 7); cairo_line_to(cr, 25, 9 + i * 7);
                cairo_stroke(cr);
            }
            break;
        case CRImgAction: { /* a gear: a body with 8 trapezoid teeth and a hole */
            const int teeth = 8;
            const double rOuter = 13.0, rRoot = 9.6, rHole = 4.3;
            const double pitch = 2.0 * M_PI / teeth;
            for (int i = 0; i < teeth; i++) {
                double a = i * pitch;
                double pts[4][2] = {
                    { a - pitch * 0.30, rRoot }, { a - pitch * 0.18, rOuter },
                    { a + pitch * 0.18, rOuter }, { a + pitch * 0.30, rRoot },
                };
                for (int k = 0; k < 4; k++) {
                    double x = 16 + pts[k][1] * __builtin_cos(pts[k][0]);
                    double y = 16 + pts[k][1] * __builtin_sin(pts[k][0]);
                    if (i == 0 && k == 0) cairo_move_to(cr, x, y); else cairo_line_to(cr, x, y);
                }
            }
            cairo_close_path(cr);
            cairo_new_sub_path(cr);
            cairo_arc(cr, 16, 16, rHole, 0, 2.0 * M_PI);
            cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
            cairo_fill(cr);
            break;
        }
        case CRImgMultipleDocuments: /* two sheets */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 6, 9, 14, 17); cairo_stroke(cr);
            cairo_rectangle(cr, 12, 5, 14, 17); cairo_stroke(cr);
            break;
        case CRImgDocument: /* single sheet with folded corner */
            cairo_set_line_width(cr, 2.0);
            cairo_move_to(cr, 8, 5); cairo_line_to(cr, 19, 5);
            cairo_line_to(cr, 24, 10); cairo_line_to(cr, 24, 27);
            cairo_line_to(cr, 8, 27); cairo_close_path(cr);
            cairo_stroke(cr);
            cairo_move_to(cr, 19, 5); cairo_line_to(cr, 19, 10); cairo_line_to(cr, 24, 10);
            cairo_stroke(cr);
            cairo_move_to(cr, 11.5, 15.5); cairo_line_to(cr, 20.5, 15.5);
            cairo_move_to(cr, 11.5, 20.5); cairo_line_to(cr, 18.5, 20.5);
            cairo_stroke(cr);
            break;
        case CRImgCaution: /* warning triangle */
            cairo_move_to(cr, 16, 5); cairo_line_to(cr, 28, 26); cairo_line_to(cr, 4, 26); cairo_close_path(cr);
            cairo_stroke(cr);
            cairo_move_to(cr, 16, 12); cairo_line_to(cr, 16, 19); cairo_stroke(cr);
            cairo_arc(cr, 16, 22.5, 1.3, 0, 2.0 * M_PI); cairo_fill(cr);
            break;
        case CRImgRefresh: /* circular arrow */
            cairo_arc(cr, 16, 16, 9.5, -0.35 * M_PI, 1.35 * M_PI);
            cairo_stroke(cr);
            cairo_move_to(cr, 18.5, 3.5);
            cairo_line_to(cr, 23.5, 8.5);
            cairo_line_to(cr, 17.5, 11.0);
            cairo_stroke(cr);
            break;
        case CRImgSearch: /* magnifying glass */
            cairo_arc(cr, 13.5, 13.5, 7.5, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_move_to(cr, 19.2, 19.2); cairo_line_to(cr, 26.5, 26.5);
            cairo_stroke(cr);
            break;
        case CRImgFollowLink: /* right arrow in circle */
            cairo_set_line_width(cr, 2.0);
            cairo_arc(cr, 16, 16, 11.0, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_move_to(cr, 10.5, 16); cairo_line_to(cr, 21.0, 16);
            cairo_move_to(cr, 16.5, 11.5); cairo_line_to(cr, 21.5, 16); cairo_line_to(cr, 16.5, 20.5);
            cairo_stroke(cr);
            break;
        case CRImgGoLeft:
            cairo_move_to(cr, 20, 7); cairo_line_to(cr, 11, 16); cairo_line_to(cr, 20, 25);
            cairo_stroke(cr);
            break;
        case CRImgGoRight:
            cairo_move_to(cr, 12, 7); cairo_line_to(cr, 21, 16); cairo_line_to(cr, 12, 25);
            cairo_stroke(cr);
            break;
        case CRImgChevronUp:
            cairo_move_to(cr, 7, 20); cairo_line_to(cr, 16, 11); cairo_line_to(cr, 25, 20);
            cairo_stroke(cr);
            break;
        case CRImgChevronDown:
            cairo_move_to(cr, 7, 12); cairo_line_to(cr, 16, 21); cairo_line_to(cr, 25, 12);
            cairo_stroke(cr);
            break;
        case CRImgQuickLook: /* eye */
            cairo_set_line_width(cr, 2.2);
            cairo_move_to(cr, 4, 16);
            cairo_curve_to(cr, 9.5, 7.5, 22.5, 7.5, 28, 16);
            cairo_curve_to(cr, 22.5, 24.5, 9.5, 24.5, 4, 16);
            cairo_stroke(cr);
            cairo_arc(cr, 16, 16, 4.0, 0, 2.0 * M_PI);
            cairo_fill(cr);
            break;
        case CRImgShare: /* box with upward arrow */
            cairo_set_line_width(cr, 2.2);
            cairo_move_to(cr, 11.5, 13); cairo_line_to(cr, 7.5, 13);
            cairo_line_to(cr, 7.5, 26.5); cairo_line_to(cr, 24.5, 26.5);
            cairo_line_to(cr, 24.5, 13); cairo_line_to(cr, 20.5, 13);
            cairo_stroke(cr);
            cairo_move_to(cr, 16, 19.5); cairo_line_to(cr, 16, 5.5);
            cairo_move_to(cr, 11.5, 10); cairo_line_to(cr, 16, 5.5); cairo_line_to(cr, 20.5, 10);
            cairo_stroke(cr);
            break;
        case CRImgIconView: /* 2x2 grid */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 6, 6, 8, 8);
            cairo_rectangle(cr, 18, 6, 8, 8);
            cairo_rectangle(cr, 6, 18, 8, 8);
            cairo_rectangle(cr, 18, 18, 8, 8);
            cairo_stroke(cr);
            break;
        case CRImgColumnView: /* 3-column rectangle */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 4.5, 6.5, 23, 19);
            cairo_move_to(cr, 12.2, 6.5); cairo_line_to(cr, 12.2, 25.5);
            cairo_move_to(cr, 19.8, 6.5); cairo_line_to(cr, 19.8, 25.5);
            cairo_stroke(cr);
            break;
        case CRImgFlowView: /* cover flow */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 10.5, 7, 11, 18);
            cairo_move_to(cr, 6, 10); cairo_line_to(cr, 6, 22);
            cairo_move_to(cr, 26, 10); cairo_line_to(cr, 26, 22);
            cairo_stroke(cr);
            break;
        case CRImgPath: /* path bar */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 4.5, 10.5, 23, 11);
            cairo_move_to(cr, 11, 13.5); cairo_line_to(cr, 13.5, 16); cairo_line_to(cr, 11, 18.5);
            cairo_move_to(cr, 18.5, 13.5); cairo_line_to(cr, 21, 16); cairo_line_to(cr, 18.5, 18.5);
            cairo_stroke(cr);
            break;
        case CRImgSidebar: /* sidebar toggle */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 4.5, 6.5, 23, 19);
            cairo_move_to(cr, 12.5, 6.5); cairo_line_to(cr, 12.5, 25.5);
            cairo_move_to(cr, 7.2, 11.5); cairo_line_to(cr, 9.8, 11.5);
            cairo_move_to(cr, 7.2, 16.0); cairo_line_to(cr, 9.8, 16.0);
            cairo_move_to(cr, 7.2, 20.5); cairo_line_to(cr, 9.8, 20.5);
            cairo_stroke(cr);
            break;
        case CRImgLockLocked:
            cairo_set_line_width(cr, 2.2);
            cairo_arc(cr, 16, 11.5, 5.0, M_PI, 2.0 * M_PI);
            cairo_move_to(cr, 11, 11.5); cairo_line_to(cr, 11, 15.5);
            cairo_move_to(cr, 21, 11.5); cairo_line_to(cr, 21, 15.5);
            cairo_stroke(cr);
            cairo_rectangle(cr, 7.5, 15.5, 17, 11.5);
            cairo_stroke(cr);
            cairo_arc(cr, 16, 21, 1.8, 0, 2.0 * M_PI);
            cairo_fill(cr);
            break;
        case CRImgLockUnlocked:
            cairo_set_line_width(cr, 2.2);
            cairo_arc(cr, 20, 10.0, 5.0, M_PI, 2.0 * M_PI);
            cairo_move_to(cr, 15, 10.0); cairo_line_to(cr, 15, 15.5);
            cairo_stroke(cr);
            cairo_rectangle(cr, 6.5, 15.5, 17, 11.5);
            cairo_stroke(cr);
            cairo_arc(cr, 15, 21, 1.8, 0, 2.0 * M_PI);
            cairo_fill(cr);
            break;
        case CRImgHome:
            cairo_set_line_width(cr, 2.2);
            cairo_move_to(cr, 4.5, 16); cairo_line_to(cr, 16, 5.5); cairo_line_to(cr, 27.5, 16);
            cairo_stroke(cr);
            cairo_move_to(cr, 8.5, 14.5); cairo_line_to(cr, 8.5, 26);
            cairo_line_to(cr, 23.5, 26); cairo_line_to(cr, 23.5, 14.5);
            cairo_stroke(cr);
            cairo_rectangle(cr, 13.5, 19, 5, 7);
            cairo_stroke(cr);
            break;
        case CRImgBookmarks: /* open book */
            cairo_set_line_width(cr, 2.0);
            cairo_move_to(cr, 16, 10); cairo_line_to(cr, 5, 8); cairo_line_to(cr, 5, 23.5); cairo_line_to(cr, 16, 25.5);
            cairo_line_to(cr, 27, 23.5); cairo_line_to(cr, 27, 8); cairo_close_path(cr);
            cairo_move_to(cr, 16, 10); cairo_line_to(cr, 16, 25.5);
            cairo_stroke(cr);
            break;
        case CRImgEnterFullScreen:
            cairo_move_to(cr, 18.5, 13.5); cairo_line_to(cr, 25.5, 6.5);
            cairo_move_to(cr, 19.5, 6.5); cairo_line_to(cr, 25.5, 6.5); cairo_line_to(cr, 25.5, 12.5);
            cairo_move_to(cr, 13.5, 18.5); cairo_line_to(cr, 6.5, 25.5);
            cairo_move_to(cr, 6.5, 19.5); cairo_line_to(cr, 6.5, 25.5); cairo_line_to(cr, 12.5, 25.5);
            cairo_stroke(cr);
            break;
        case CRImgExitFullScreen:
            cairo_move_to(cr, 25.5, 6.5); cairo_line_to(cr, 18.5, 13.5);
            cairo_move_to(cr, 18.5, 7.5); cairo_line_to(cr, 18.5, 13.5); cairo_line_to(cr, 24.5, 13.5);
            cairo_move_to(cr, 6.5, 25.5); cairo_line_to(cr, 13.5, 18.5);
            cairo_move_to(cr, 7.5, 18.5); cairo_line_to(cr, 13.5, 18.5); cairo_line_to(cr, 13.5, 24.5);
            cairo_stroke(cr);
            break;
        case CRImgCheckmark:
            cairo_move_to(cr, 7, 17); cairo_line_to(cr, 13.5, 23.5); cairo_line_to(cr, 25, 9.5);
            cairo_stroke(cr);
            break;
        case CRImgFolderTemplate:
            cairo_set_line_width(cr, 2.0);
            cairo_move_to(cr, 4.5, 8.5); cairo_line_to(cr, 13, 8.5);
            cairo_line_to(cr, 15.5, 11.5); cairo_line_to(cr, 27.5, 11.5);
            cairo_line_to(cr, 27.5, 25); cairo_line_to(cr, 4.5, 25);
            cairo_close_path(cr);
            cairo_stroke(cr);
            break;
        case CRImgFolderSmart:
            cairo_set_line_width(cr, 2.0);
            cairo_move_to(cr, 4.5, 8.5); cairo_line_to(cr, 13, 8.5);
            cairo_line_to(cr, 15.5, 11.5); cairo_line_to(cr, 27.5, 11.5);
            cairo_line_to(cr, 27.5, 25); cairo_line_to(cr, 4.5, 25);
            cairo_close_path(cr);
            cairo_stroke(cr);
            cairo_arc(cr, 16, 18.2, 3.2, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            break;
        case CRImgTrashEmpty:
        case CRImgTrashFull:
            cairo_set_line_width(cr, 2.0);
            cairo_move_to(cr, 6.5, 9.5); cairo_line_to(cr, 25.5, 9.5);
            cairo_move_to(cr, 12.5, 9.5); cairo_line_to(cr, 12.5, 6.5);
            cairo_line_to(cr, 19.5, 6.5); cairo_line_to(cr, 19.5, 9.5);
            cairo_move_to(cr, 9, 9.5); cairo_line_to(cr, 10.5, 26);
            cairo_line_to(cr, 21.5, 26); cairo_line_to(cr, 23, 9.5);
            cairo_move_to(cr, 13.8, 13.5); cairo_line_to(cr, 14.2, 22.5);
            cairo_move_to(cr, 18.2, 13.5); cairo_line_to(cr, 17.8, 22.5);
            if (kind == CRImgTrashFull) {
                cairo_move_to(cr, 11, 14); cairo_line_to(cr, 21, 14);
                cairo_move_to(cr, 11.5, 18.5); cairo_line_to(cr, 20.5, 18.5);
            }
            cairo_stroke(cr);
            break;
        case CRImgInfo: /* i in circle */
            cairo_set_line_width(cr, 2.2);
            cairo_arc(cr, 16, 16, 11.2, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_arc(cr, 16, 10.5, 1.4, 0, 2.0 * M_PI);
            cairo_fill(cr);
            cairo_move_to(cr, 16, 14.5); cairo_line_to(cr, 16, 22.5);
            cairo_stroke(cr);
            break;
        case CRImgAdvanced: { /* 3 horizontal sliders */
            cairo_set_line_width(cr, 2.0);
            const double ys[3] = { 9.0, 16.0, 23.0 };
            const double ks[3] = { 12.0, 20.5, 14.0 };
            for (int i = 0; i < 3; i++) {
                cairo_move_to(cr, 5.5, ys[i]); cairo_line_to(cr, ks[i] - 2.6, ys[i]);
                cairo_move_to(cr, ks[i] + 2.6, ys[i]); cairo_line_to(cr, 26.5, ys[i]);
                cairo_stroke(cr);
                cairo_arc(cr, ks[i], ys[i], 2.4, 0, 2.0 * M_PI);
                cairo_fill(cr);
            }
            break;
        }
        case CRImgNetwork: /* globe */
            cairo_set_line_width(cr, 2.0);
            cairo_arc(cr, 16, 16, 11.0, 0, 2.0 * M_PI);
            cairo_move_to(cr, 5, 16); cairo_line_to(cr, 27, 16);
            cairo_move_to(cr, 16, 5); cairo_line_to(cr, 16, 27);
            cairo_stroke(cr);
            cairo_save(cr);
            cairo_translate(cr, 16, 16);
            cairo_scale(cr, 0.52, 1.0);
            cairo_arc(cr, 0, 0, 11.0, 0, 2.0 * M_PI);
            cairo_restore(cr);
            cairo_stroke(cr);
            break;
        case CRImgUser:
            cairo_set_line_width(cr, 2.2);
            cairo_arc(cr, 16, 11, 4.5, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_arc(cr, 16, 27.5, 9.0, M_PI, 2.0 * M_PI);
            cairo_stroke(cr);
            break;
        case CRImgUserGroup:
            cairo_set_line_width(cr, 2.0);
            cairo_arc(cr, 12.5, 11.5, 4.0, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_arc(cr, 12.5, 26.5, 7.5, M_PI, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_arc(cr, 21.5, 12.5, 3.2, 0, 2.0 * M_PI);
            cairo_stroke(cr);
            cairo_arc(cr, 21.5, 26.0, 6.0, 1.25 * M_PI, 2.0 * M_PI);
            cairo_stroke(cr);
            break;
        case CRImgComputer:
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 4.5, 6.5, 23, 15.5);
            cairo_move_to(cr, 16, 22); cairo_line_to(cr, 16, 26);
            cairo_move_to(cr, 10, 26); cairo_line_to(cr, 22, 26);
            cairo_stroke(cr);
            break;
        case CRImgStatusAvailable:
            _cr_draw_status_dot(cr, 0.20, 0.78, 0.35);
            isTemplate = NO;
            break;
        case CRImgStatusPartiallyAvailable:
            _cr_draw_status_dot(cr, 0.96, 0.72, 0.12);
            isTemplate = NO;
            break;
        case CRImgStatusUnavailable:
            _cr_draw_status_dot(cr, 0.92, 0.26, 0.24);
            isTemplate = NO;
            break;
        case CRImgStatusNone:
            _cr_draw_status_dot(cr, 0.62, 0.62, 0.65);
            isTemplate = NO;
            break;
        case CRImgPlay:
            cairo_move_to(cr, 10, 7); cairo_line_to(cr, 25, 16); cairo_line_to(cr, 10, 25);
            cairo_close_path(cr);
            cairo_fill(cr);
            break;
        case CRImgPause:
            cairo_rectangle(cr, 9, 7, 5, 18);
            cairo_rectangle(cr, 18, 7, 5, 18);
            cairo_fill(cr);
            break;
        case CRImgStop:
            cairo_rectangle(cr, 8.5, 8.5, 15, 15);
            cairo_fill(cr);
            break;
        case CRImgPlayPause:
            cairo_move_to(cr, 5, 9); cairo_line_to(cr, 16, 16); cairo_line_to(cr, 5, 23);
            cairo_close_path(cr);
            cairo_rectangle(cr, 18.5, 9, 3.2, 14);
            cairo_rectangle(cr, 23.8, 9, 3.2, 14);
            cairo_fill(cr);
            break;
        case CRImgSkipBack:
            cairo_rectangle(cr, 7, 8, 3.2, 16);
            cairo_move_to(cr, 24.5, 8); cairo_line_to(cr, 11.5, 16); cairo_line_to(cr, 24.5, 24);
            cairo_close_path(cr);
            cairo_fill(cr);
            break;
        case CRImgSkipAhead:
            cairo_move_to(cr, 7.5, 8); cairo_line_to(cr, 20.5, 16); cairo_line_to(cr, 7.5, 24);
            cairo_close_path(cr);
            cairo_rectangle(cr, 21.8, 8, 3.2, 16);
            cairo_fill(cr);
            break;
        case CRImgRewind:
            cairo_move_to(cr, 16, 9); cairo_line_to(cr, 5, 16); cairo_line_to(cr, 16, 23); cairo_close_path(cr);
            cairo_move_to(cr, 27, 9); cairo_line_to(cr, 16, 16); cairo_line_to(cr, 27, 23); cairo_close_path(cr);
            cairo_fill(cr);
            break;
        case CRImgFastForward:
            cairo_move_to(cr, 5, 9); cairo_line_to(cr, 16, 16); cairo_line_to(cr, 5, 23); cairo_close_path(cr);
            cairo_move_to(cr, 16, 9); cairo_line_to(cr, 27, 16); cairo_line_to(cr, 16, 23); cairo_close_path(cr);
            cairo_fill(cr);
            break;
        case CRImgVolumeMute:
            _cr_draw_speaker_cone(cr);
            cairo_move_to(cr, 20, 12.5); cairo_line_to(cr, 26.5, 19.5);
            cairo_move_to(cr, 26.5, 12.5); cairo_line_to(cr, 20, 19.5);
            cairo_stroke(cr);
            break;
        case CRImgVolumeLow:
        case CRImgVolumeMedium:
        case CRImgVolumeHigh: {
            _cr_draw_speaker_cone(cr);
            int waves = (kind == CRImgVolumeLow) ? 1 : (kind == CRImgVolumeMedium ? 2 : 3);
            cairo_set_line_width(cr, 2.0);
            for (int i = 0; i < waves; i++) {
                double r = 4.2 + i * 3.4;
                cairo_new_sub_path(cr);
                cairo_arc(cr, 16.5, 16, r, -0.32 * M_PI, 0.32 * M_PI);
                cairo_stroke(cr);
            }
            break;
        }
        case CRImgFolderColor:
        case CRImgNone:
            break;
    }
    cairo_destroy(cr);
    cairo_surface_flush(img->_surface);
    img.size = NSMakeSize(16, 16);
    img.template = isTemplate;
    return img;
}

static NSMutableDictionary<NSString *, NSImage *> *_cr_image_cache(void) {
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    return cache;
}

+ (NSImage *)imageWithSystemSymbolName:(NSString *)name
              accessibilityDescription:(NSString *)description {
    (void)description;
    if (!name || name.length == 0) return nil;
    NSMutableDictionary<NSString *, NSImage *> *cache = _cr_image_cache();
    NSImage *cached = cache[name];
    if (cached) return cached;
    NSImage *img = _cr_builtin_image(name);
    if (img) {
        cache[name] = img;
    }
    return img;
}

+ (NSImage *)imageNamed:(NSString *)name {
    if (!name || name.length == 0) return nil;
    NSMutableDictionary<NSString *, NSImage *> *cache = _cr_image_cache();
    NSImage *cached = cache[name];
    if (cached) return cached;
    NSImage *loaded = _cr_load_named_image(name) ?: _cr_builtin_image(name);
    if (loaded) {
        cache[name] = loaded;
        return loaded;
    }
    /* No file for it: a dot, so there is something to see and to click */
    NSImage *dot = [self imageWithSize:NSMakeSize(16, 16)
                               flipped:NO
                        drawingHandler:^BOOL(NSRect dstRect) {
        (void)dstRect;
        [[NSColor labelColor] setFill];
        NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(2, 2, 12, 12)];
        [p fill];
        return YES;
    }];
    dot.template = YES;
    return dot;
}

- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints {
    (void)referenceContext;
    (void)hints;
    if (!_pdf && !_handler) return (CGImageRef)_surface;
    /* The bitmap of a PDF image: at the size of the proposed rectangle times 2 when there is one, else at twice the
       size in points, as the 2x PNGs of the old path were. An image drawn by a handler: times the scale of the screen
       (at least 1). The image keeps the last one it returned alive. */
    int w = 0, h = 0;
    double scale = _pdf ? CR_PDF_MIN_SCALE : _cr_default_image_scale();
    if (proposedDestRect && proposedDestRect->size.width > 0 && proposedDestRect->size.height > 0) {
        w = (int)lround(proposedDestRect->size.width * scale);
        h = (int)lround(proposedDestRect->size.height * scale);
    }
    cairo_surface_t *bitmap = [self _copySurfaceForPixelWidth:w height:h tint:nil];
    if (_pdfHeld) cairo_surface_destroy(_pdfHeld);
    _pdfHeld = bitmap;
    return (CGImageRef)bitmap;
}

+ (NSImage *)imageWithSize:(NSSize)size
                   flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
            drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler {
    int w = (int)size.width;
    int h = (int)size.height;
    if (w <= 0 || h <= 0) return nil;
    NSImage *img = [[NSImage alloc] init];
    img->_size = NSMakeSize((CGFloat)w, (CGFloat)h);
    if (drawingHandler) {
        /* The handler is kept and draws when a bitmap is wanted, at the pixel size of the destination: sharp at any
           scale (the bitmaps are in the image cache with those of the PDF images) */
        img->_handler = [drawingHandler copy];
        img->_handlerFlipped = drawingHandlerShouldBeCalledWithFlippedContext;
        img->_handlerIdent = g_pdfNextIdent++;
        if (!g_pdfNextIdent) g_pdfNextIdent = 1;
    } else {
        img->_surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    }
    return img;
}

@end

/* --- NSImageView (GTK4 GtkDrawingArea + Cairo scaling) --- */

static void _cr_imageview_draw_func(GtkDrawingArea *area, cairo_t *cr, int viewW, int viewH, gpointer user_data) {
    (void)area;
    NSImageView *iv = (__bridge NSImageView *)user_data;

    NSImage *img = iv.image;
    /* an image view without a picture shows nothing, as in AppKit */
    if (!img || (!img->_surface && !img->_pdf && !img->_handler) || viewW <= 0 || viewH <= 0) return;

    /* The image is as big as its size in points (NSImage.size): a PDF image its page, a picture file its pixels, an
       "@2x" picture half of its pixels. The pixels are only the source: the picture is drawn at the size in points
       the scaling mode makes of it, and the vectors (PDF, handler) are drawn again at the pixels of that size. */
    double imgW = (double)img->_size.width;
    double imgH = (double)img->_size.height;
    if (imgW <= 0.0 || imgH <= 0.0) return;

    double scaleX = (double)viewW / imgW;
    double scaleY = (double)viewH / imgH;
    double scale = 1.0;
    double drawW = imgW, drawH = imgH;

    switch (iv.imageScaling) {
        case NSImageScaleProportionallyUpOrDown:
            scale = scaleX < scaleY ? scaleX : scaleY;
            break;
        case NSImageScaleProportionallyDown:
            scale = scaleX < scaleY ? scaleX : scaleY;
            if (scale > 1.0) scale = 1.0;
            break;
        case NSImageScaleAxesIndependently:
            /* the picture fills the view: the alignment has nothing to decide */
            drawW = (double)viewW;
            drawH = (double)viewH;
            break;
        case NSImageScaleNone:
        default:
            scale = 1.0;
            break;
    }

    if (iv.imageScaling != NSImageScaleAxesIndependently) {
        drawW = imgW * scale;
        drawH = imgH * scale;
    }
    double offsetX = ((double)viewW - drawW) * 0.5;
    double offsetY = ((double)viewH - drawH) * 0.5;
    switch (iv.imageAlignment) {
        case NSImageAlignTopLeft: case NSImageAlignLeft: case NSImageAlignBottomLeft:
            offsetX = 0.0;
            break;
        case NSImageAlignTopRight: case NSImageAlignRight: case NSImageAlignBottomRight:
            offsetX = (double)viewW - drawW;
            break;
        default:
            break;
    }
    switch (iv.imageAlignment) {
        case NSImageAlignTop: case NSImageAlignTopLeft: case NSImageAlignTopRight:
            offsetY = 0.0;
            break;
        case NSImageAlignBottom: case NSImageAlignBottomLeft: case NSImageAlignBottomRight:
            offsetY = (double)viewH - drawH;
            break;
        default:
            break;
    }

    cairo_save(cr);
    cairo_translate(cr, offsetX, offsetY);
    /* the bitmap of the picture: its own pixels, or the vectors drawn at the pixels of this destination; it is
       stretched from its pixels to drawW x drawH points */
    cairo_surface_t *bitmap = [img _copySurfaceForDestination:NSMakeSize(drawW, drawH) context:cr];
    if (bitmap) {
        int pixelsW = cairo_image_surface_get_width(bitmap), pixelsH = cairo_image_surface_get_height(bitmap);
        if (pixelsW > 0 && pixelsH > 0) {
            cairo_scale(cr, drawW / pixelsW, drawH / pixelsH);
            cairo_set_source_surface(cr, bitmap, 0.0, 0.0);
            cairo_paint(cr);
        }
        cairo_surface_destroy(bitmap);
    }
    cairo_restore(cr);
}

/* Tests: what the view draws into a context of viewW x viewH points */
void _CRImageViewDrawForTest(NSImageView *view, cairo_t *cr, int viewW, int viewH) {
    _cr_imageview_draw_func(NULL, cr, viewW, viewH, (__bridge void *)view);
}

@implementation NSImageView {
    NSImage *_image;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *area = gtk_drawing_area_new();
    _cr_gtk_drawing_area_set_draw(area, _cr_imageview_draw_func, (__bridge void *)self);
    /* A plain drawing area hears of no click: without this a secondary click goes to the enclosing view, and the
       image view's own menu (-menu / -menuForEvent:) never shows. A view without a menu hands the event on to its
       superview, as in AppKit. */
    _CRViewForwardSecondaryClicks(self, area);
    return area;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self && _gtkWidget && (frameRect.size.width > 0.0 || frameRect.size.height > 0.0)) {
        _requestedWidth = frameRect.size.width > 0.0 ? (int)frameRect.size.width : -1;
        _requestedHeight = frameRect.size.height > 0.0 ? (int)frameRect.size.height : -1;
        gtk_widget_set_size_request(_gtkWidget, _requestedWidth, _requestedHeight);
    }
    return self;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 0;
    if (outH) *outH = 0;
}

- (NSImage *)image { return _image; }
- (void)setImage:(NSImage *)image {
    _image = image;
    if (_gtkWidget) {
        gtk_widget_queue_draw(_gtkWidget);
    }
}

@end

/* --- NSProgressIndicator (GTK4 GtkSpinner) --- */

@implementation NSProgressIndicator {
    BOOL _animating;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *spinner = gtk_spinner_new();
    gtk_widget_set_size_request(spinner, 32, 32);
    gtk_widget_set_visible(spinner, FALSE);
    return spinner;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 32;
    if (outH) *outH = 32;
}

- (void)setDisplayedWhenStopped:(BOOL)displayedWhenStopped {
    _displayedWhenStopped = displayedWhenStopped;
    if (_gtkWidget && !_animating) {
        gtk_widget_set_visible(_gtkWidget, displayedWhenStopped ? TRUE : FALSE);
    }
}

- (void)startAnimation:(id)sender {
    (void)sender;
    _animating = YES;
    if (_gtkWidget) {
        gtk_widget_set_visible(_gtkWidget, TRUE);
        gtk_spinner_start(GTK_SPINNER(_gtkWidget));
    }
}

- (void)stopAnimation:(id)sender {
    (void)sender;
    _animating = NO;
    if (_gtkWidget) {
        gtk_spinner_stop(GTK_SPINNER(_gtkWidget));
        if (!_displayedWhenStopped) {
            gtk_widget_set_visible(_gtkWidget, FALSE);
        }
    }
}

@end
