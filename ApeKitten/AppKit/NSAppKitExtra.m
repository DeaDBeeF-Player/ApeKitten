/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <pango/pangocairo.h>
#import <objc/runtime.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSTableColumn, NSTableCellView, NSTableView, NSOutlineView (GTK4 GtkListBox) --- */

/* the data source and delegate methods of the editing of a table without views */
@interface NSObject (CRTableEditing)
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
@end

/* what a column tells its table, and what the table does with it */
@interface NSTableView (CRColumnLayout)
- (void)_columnLayoutChanged;
- (void)_applyColumnLayoutToRows;
- (void)_fillIfLastColumn:(GtkWidget *)widget index:(NSUInteger)index;
@end

/* Drag and drop of a table or an outline (see "Drag and drop" in -[NSTableView ...] below). The outline overrides the
   hooks which know about items instead of rows. */
@interface NSTableView (CRDnd)
- (void)_dndPressedAtY:(double)y;
- (void)_dndMovedByX:(double)dx y:(double)dy;
- (NSDraggingSession *)_dndBeginDragForRows:(NSIndexSet *)rows;
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows;
- (id)_dndDataSource;
- (BOOL)_dndHasWriters;
- (id<NSPasteboardWriting>)_dndWriterForRow:(NSInteger)row;
- (BOOL)_dndLegacyWriteRows:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pb;
- (void)_dndSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)p rows:(NSIndexSet *)rows;
- (void)_dndSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op;
- (BOOL)_dndHasDropMethods;
- (void)_dndProposeForRow:(NSInteger)row fraction:(CGFloat)f;
- (NSDragOperation)_dndCallValidate:(id<NSDraggingInfo>)info;
- (BOOL)_dndCallAccept:(id<NSDraggingInfo>)info;
- (void)_dndHighlightProposal;
- (NSDragOperation)_dndUpdate:(id<NSDraggingInfo>)info;
- (void)_dndClear;
- (void)_dndShowRow:(NSInteger)row kind:(int)kind;
@end

/* kinds of drop feedback of a row */
enum { CRDropNone = 0, CRDropOnRow = 1, CRDropAboveRow = 2, CRDropBelowRow = 3, CRDropWholeTable = 4 };

static void _cr_table_drag_begin_cb(GtkGestureDrag *g, double x, double y, gpointer ud) {
    (void)g; (void)x;
    [(__bridge NSTableView *)ud _dndPressedAtY:y];
}

static void _cr_table_drag_update_cb(GtkGestureDrag *g, double dx, double dy, gpointer ud) {
    (void)g;
    [(__bridge NSTableView *)ud _dndMovedByX:dx y:dy];
}

@implementation NSTableColumn {
    __weak NSTableView *_table; /* the table the column is in, which lays its title and cells out again on a change */
}

- (void)_setTableView:(NSTableView *)table { _table = table; }

- (void)setWidth:(CGFloat)width {
    if (_width == width) return;
    _width = width;
    [_table _columnLayoutChanged];
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    [_table _columnLayoutChanged];
}

- (instancetype)initWithIdentifier:(NSString *)identifier {
    self = [super init];
    if (self) {
        _identifier = identifier ? [identifier copy] : @"";
        _title = @"";
        _width = 120.0;
    }
    return self;
}

@end

@implementation NSTableCellView

- (CRViewPeer)_createPeer {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_widget_set_valign(box, GTK_ALIGN_CENTER);
    return box;
}

- (void)addSubview:(NSView *)view {
    if (!view || !_peer) return;
    [view _setSuperview:self];
    GtkWidget *w = [view _peer];
    if (w) _cr_gtk_box_append(_peer, w);
    /* the cell is a box that ignores constraints: a text takes the rest of the cell and is cut with "…" */
    if (w && GTK_IS_LABEL(w)) {
        gtk_widget_set_hexpand(w, TRUE);
        gtk_widget_set_halign(w, GTK_ALIGN_FILL);
        gtk_label_set_xalign(GTK_LABEL(w), 0.0f);
        gtk_label_set_ellipsize(GTK_LABEL(w), PANGO_ELLIPSIZE_END);
        gtk_label_set_max_width_chars(GTK_LABEL(w), 1);
    }
    /* so does a text field that is a GtkEntry (an editable or selectable text): without this it keeps its own
       width (150 points) and cuts a longer name although the cell is wider */
    if (w && GTK_IS_ENTRY(w)) {
        gtk_widget_set_hexpand(w, TRUE);
        gtk_widget_set_halign(w, GTK_ALIGN_FILL);
    }
    /* a picture with a size keeps it (the text follows it); one without a size would get none, so it fills the cell */
    if (w && [view isKindOfClass:[NSImageView class]] && view.frame.size.width > 0 && view.frame.size.height > 0) {
        gtk_widget_set_size_request(w, (int)view.frame.size.width, (int)view.frame.size.height);
        gtk_widget_set_hexpand(w, FALSE);
        gtk_widget_set_halign(w, GTK_ALIGN_START);
        gtk_widget_set_valign(w, GTK_ALIGN_CENTER);
    } else if (w && [view isKindOfClass:[NSImageView class]]) {
        gtk_widget_set_hexpand(w, TRUE);
        gtk_widget_set_vexpand(w, TRUE);
        gtk_widget_set_halign(w, GTK_ALIGN_FILL);
        gtk_widget_set_valign(w, GTK_ALIGN_FILL);
        gtk_widget_set_valign(_peer, GTK_ALIGN_FILL);
    }
}

@end

@implementation NSTableHeaderView
@end

static void _cr_listbox_row_selected_cb(GtkListBox *box, GtkListBoxRow *row, gpointer user_data) {
    (void)row;
    /* a change made in several steps (unselect all, select the rows) is announced once, at its end */
    if (g_object_get_data(G_OBJECT(box), "cr-selection-quiet")) return;
    NSTableView *tv = (__bridge NSTableView *)user_data;
    if ([tv isKindOfClass:[NSOutlineView class]]) {
        id<NSOutlineViewDelegate> od = ((NSOutlineView *)tv).delegate;
        if (od && [od respondsToSelector:@selector(outlineViewSelectionDidChange:)]) {
            NSNotification *n = [NSNotification notificationWithName:@"NSOutlineViewSelectionDidChangeNotification" object:tv];
            [od outlineViewSelectionDidChange:n];
        }
        return;
    }
    if (tv.delegate && [tv.delegate respondsToSelector:@selector(tableViewSelectionDidChange:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSTableViewSelectionDidChangeNotification" object:tv];
        [tv.delegate tableViewSelectionDidChange:n];
    }
}

/* Selection by mouse in a table that allows several rows, as AppKit does it: a plain click selects only that row,
   shift extends from the anchor row, control (Command on a Mac) toggles the row. GTK's own handling adds rows. It
   runs first, so the wanted selection is applied from the main loop right after. */
typedef struct { GtkListBox *box; GArray *rows; } _CRSelectionFix;

/* Sets the selection the way AppKit does: nothing is posted when the selection stays the same (a program that selects
   the current item from its own selection handler would otherwise loop for ever), and a change is posted once, with
   the final selection, not once for the unselect and once for each row. */
static void _cr_listbox_set_selection(GtkListBox *box, const int *rows, guint n, BOOL extend) {
    GList *cur = gtk_list_box_get_selected_rows(box);
    GHashTable *want = g_hash_table_new(g_direct_hash, g_direct_equal);
    if (extend) {
        for (GList *l = cur; l; l = l->next) g_hash_table_add(want, GINT_TO_POINTER(gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(l->data)) + 1));
    }
    for (guint i = 0; i < n; i++) {
        if (gtk_list_box_get_row_at_index(box, rows[i])) g_hash_table_add(want, GINT_TO_POINTER(rows[i] + 1));
    }
    BOOL same = g_hash_table_size(want) == g_list_length(cur);
    for (GList *l = cur; same && l; l = l->next) {
        if (!g_hash_table_contains(want, GINT_TO_POINTER(gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(l->data)) + 1))) same = NO;
    }
    g_list_free(cur);
    g_hash_table_destroy(want);
    if (same) return;
    g_object_set_data(G_OBJECT(box), "cr-selection-quiet", GINT_TO_POINTER(1));
    if (!extend) gtk_list_box_unselect_all(box);
    for (guint i = 0; i < n; i++) {
        GtkListBoxRow *row = gtk_list_box_get_row_at_index(box, rows[i]);
        if (row) gtk_list_box_select_row(box, row);
    }
    g_object_set_data(G_OBJECT(box), "cr-selection-quiet", NULL);
    g_signal_emit_by_name(box, "row-selected", gtk_list_box_get_selected_row(box));
}

static gboolean _cr_selection_fix_cb(gpointer data) {
    _CRSelectionFix *fix = data;
    _cr_listbox_set_selection(fix->box, (const int *)(void *)fix->rows->data, fix->rows->len, NO);
    g_array_free(fix->rows, TRUE);
    g_object_unref(fix->box);
    g_free(fix);
    return G_SOURCE_REMOVE;
}

/* GtkListBox changes the selection when the button is released, so the wanted selection is applied from the release
   (before GTK's own handler runs, the idle comes after it). Doing it on the press worked only for a click so quick that
   press and release were handled in the same main loop iteration: GTK's own selection then won for a real click. The
   row is the one that was pressed. */
static void _cr_table_apply_click(GtkListBox *box, int index, GdkModifierType state) {
    int anchor = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(box), "cr-anchor")) - 1; /* stored +1 */
    GArray *rows = g_array_new(FALSE, FALSE, sizeof(int));
    if (state & GDK_SHIFT_MASK && anchor >= 0) {
        int lo = anchor < index ? anchor : index, hi = anchor < index ? index : anchor;
        for (int i = lo; i <= hi; i++) g_array_append_val(rows, i);
    } else if (state & (GDK_CONTROL_MASK | GDK_META_MASK)) {
        GList *sel = gtk_list_box_get_selected_rows(box);
        BOOL was = NO;
        for (GList *l = sel; l; l = l->next) {
            int i = gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(l->data));
            if (i == index) { was = YES; continue; }
            g_array_append_val(rows, i);
        }
        g_list_free(sel);
        if (!was) g_array_append_val(rows, index);
        g_object_set_data(G_OBJECT(box), "cr-anchor", GINT_TO_POINTER(index + 1));
    } else {
        g_array_append_val(rows, index);
        g_object_set_data(G_OBJECT(box), "cr-anchor", GINT_TO_POINTER(index + 1));
    }
    _CRSelectionFix *fix = g_new0(_CRSelectionFix, 1);
    fix->box = g_object_ref(box);
    fix->rows = rows;
    g_idle_add(_cr_selection_fix_cb, fix);
}

/* The other buttons (a context menu takes the release) are applied at once, as before */
static void _cr_table_pressed_cb(GtkGestureClick *g, int n, double x, double y, gpointer ud) {
    (void)n; (void)x;
    GtkListBox *box = GTK_LIST_BOX(ud);
    GtkListBoxRow *row = gtk_list_box_get_row_at_y(box, (int)y);
    g_object_set_data(G_OBJECT(box), "cr-press-row", GINT_TO_POINTER(row ? gtk_list_box_row_get_index(row) + 1 : 0));
    if (!row || gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(g)) <= GDK_BUTTON_PRIMARY) return;
    g_object_set_data(G_OBJECT(box), "cr-press-row", NULL);
    GdkModifierType state = _cr_gtk_current_state(GTK_EVENT_CONTROLLER(g));
    _cr_table_apply_click(box, gtk_list_box_row_get_index(row), state);
}

static void _cr_table_released_cb(GtkGestureClick *g, int n, double x, double y, gpointer ud) {
    (void)n; (void)x; (void)y;
    GtkListBox *box = GTK_LIST_BOX(ud);
    int pressed = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(box), "cr-press-row"));
    g_object_set_data(G_OBJECT(box), "cr-press-row", NULL);
    if (pressed <= 0) return;
    GdkModifierType state = _cr_gtk_current_state(GTK_EVENT_CONTROLLER(g));
    _cr_table_apply_click(box, pressed - 1, state);
}

static void _cr_listbox_row_activated_cb(GtkListBox *box, GtkListBoxRow *row, gpointer user_data) {
    (void)box; (void)row;
    NSTableView *tv = (__bridge NSTableView *)user_data;
    id target = tv.target;
    SEL act = tv.doubleAction ? tv.doubleAction : tv.action;
    if (target && act) {
        IMP imp = class_getMethodImplementation(object_getClass(target), act);
        if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, tv);
    }
}

@interface NSTableView (CRDeferredReload)
- (void)_deferredReload;
- (void)_refreshValues;
@end

static gboolean _cr_table_refresh_values_cb(gpointer user_data) {
    NSTableView *tv = (__bridge_transfer NSTableView *)user_data;
    [tv _refreshValues];
    return G_SOURCE_REMOVE;
}

/* The text of a cell value: the string of an attributed string, the description of any other object, "" for nil */
static NSString *_cr_cell_value_string(id val) {
    if (!val) return @"";
    if ([val isKindOfClass:[NSAttributedString class]]) return [(NSAttributedString *)val string];
    return [val description] ?: @"";
}

/* The label of a cell shows the value: its text, and for an attributed string its font (family, size, bold, italic)
   as Pango attributes; any other value has none. The foreground colour is left to the theme, so that a selected row
   keeps the selection's text colour. */
static void _cr_label_set_cell_value(GtkWidget *label, id val) {
    gtk_label_set_text(GTK_LABEL(label), [_cr_cell_value_string(val) UTF8String]);
    PangoAttrList *list = NULL;
    NSFont *font = [val isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)val attributes][NSFontAttributeName] : nil;
    if ([font isKindOfClass:[NSFont class]]) {
        list = pango_attr_list_new();
        NSString *fam = font.fontName;
        if (fam.length > 0 && ![fam isEqualToString:_CRSystemFontFamily()]) {
            pango_attr_list_insert(list, pango_attr_family_new([fam UTF8String]));
        }
        if (font.pointSize > 0.0) {
            /* AppKit points are pixels, as in the fonts of the controls */
            pango_attr_list_insert(list, pango_attr_size_new_absolute((int)(font.pointSize * PANGO_SCALE)));
        }
        pango_attr_list_insert(list, pango_attr_weight_new(font.isBold ? PANGO_WEIGHT_BOLD : PANGO_WEIGHT_NORMAL));
        NSString *name = [font.fontName lowercaseString];
        if ([name rangeOfString:@"italic"].location != NSNotFound || [name rangeOfString:@"oblique"].location != NSNotFound) {
            pango_attr_list_insert(list, pango_attr_style_new(PANGO_STYLE_ITALIC));
        }
    }
    gtk_label_set_attributes(GTK_LABEL(label), list);
    if (list) pango_attr_list_unref(list);
}

@implementation NSTableView {
@protected
    GtkWidget *_headerBox;
    GtkWidget *_headerSep;
    GtkWidget *_listBox;
    NSTableHeaderView *_headerView;
    NSMutableArray<NSTableColumn *> *_columns;
    NSMutableArray<NSView *> *_rowViews;
    NSMutableArray *_cellFields; /* the text fields of the editable cells of a table without views */
    NSInteger _rowCount;
    BOOL _reloadScheduled;
    BOOL _refreshScheduled;
    NSIndexSet *_pendingSelection;
    /* drag and drop */
    NSDragOperation _dragMaskLocal, _dragMaskRemote;
    BOOL _dragMaskLocalSet, _dragMaskRemoteSet;
    NSInteger _dropRow;                      /* the target a drop proposes (retargeted by setDropRow:dropOperation:) */
    NSTableViewDropOperation _dropOperation;
    BOOL _dropValidated;                     /* the last draggingUpdated: validated a target */
    NSDragOperation _lastDropOp;
    NSInteger _hlRow;                        /* the row showing the drop feedback, and which one */
    int _hlKind;
    NSInteger _pressRow;                     /* the row a press began on, while it can still start a drag */
}

- (CRViewPeer)_createPeer {
    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_hexpand(vbox, TRUE);
    gtk_widget_set_vexpand(vbox, TRUE);

    _headerBox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    _cr_gtk_add_class(_headerBox, "cr-table-header");
    /* hidden after it is added: GTK 3 shows a widget when it is added to a box */
    _cr_gtk_box_append(vbox, _headerBox);
    gtk_widget_set_visible(_headerBox, FALSE);

    _headerSep = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
    _cr_gtk_box_append(vbox, _headerSep);
    gtk_widget_set_visible(_headerSep, FALSE);

    _listBox = gtk_list_box_new();
    if ([self isKindOfClass:[NSOutlineView class]]) _cr_gtk_add_class(_listBox, "cr-outline");
    gtk_widget_set_hexpand(_listBox, TRUE);
    gtk_widget_set_vexpand(_listBox, TRUE);
    gtk_list_box_set_selection_mode(GTK_LIST_BOX(_listBox), GTK_SELECTION_SINGLE);
    gtk_list_box_set_activate_on_single_click(GTK_LIST_BOX(_listBox), FALSE);
    g_signal_connect(_listBox, "row-selected", G_CALLBACK(_cr_listbox_row_selected_cb), (__bridge void *)self);
    g_signal_connect(_listBox, "row-activated", G_CALLBACK(_cr_listbox_row_activated_cb), (__bridge void *)self);
    /* _listBox is not owned: the window destroys it (and GTK finalises it) before this table is released, when the
       table is released after the window. The weak pointer clears the ivar then, so -dealloc and the methods never
       touch a freed widget. */
    g_object_add_weak_pointer(G_OBJECT(_listBox), (gpointer *)&_listBox);
    _cr_gtk_box_append(vbox, _listBox);
    /* A press and move on a row starts a drag of the rows when the data source can write them (it does nothing
       otherwise); the press itself is left to the list for the selection. */
    _pressRow = -1;
    GtkGesture *dragGesture = _cr_gtk_add_drag(_listBox, GDK_BUTTON_PRIMARY, GTK_PHASE_CAPTURE);
    g_signal_connect(dragGesture, "drag-begin", G_CALLBACK(_cr_table_drag_begin_cb), (__bridge void *)self);
    g_signal_connect(dragGesture, "drag-update", G_CALLBACK(_cr_table_drag_update_cb), (__bridge void *)self);
    /* The rows are plain widgets: without this the table never hears of a secondary click (no context menu).
       A field being edited keeps its own text menu. */
    _CRViewForwardSecondaryClicks(self, _listBox);
    return vbox;
}

/* As in AppKit, rows count from the top: points converted to the table have their origin there, which is what
   -rowAtPoint: takes */
- (BOOL)isFlipped { return YES; }

- (void)dealloc {
    if (_listBox) {
        _CRDisconnectWidgetTreeSignals(_listBox, (__bridge void *)self);
        g_clear_weak_pointer(&_listBox);
    }
}

/* AppKit loads the rows when the data source is set. Programs assign the data source and the delegate one
   after the other, so the reload is done once, from the main loop, when both are in place. */
static gboolean _cr_table_deferred_reload_cb(gpointer user_data) {
    NSTableView *tv = (__bridge_transfer NSTableView *)user_data;
    [tv _deferredReload];
    return G_SOURCE_REMOVE;
}

- (void)_deferredReload {
    /* an explicit -reloadData since the schedule has done the work */
    if (!_reloadScheduled) return;
    _reloadScheduled = NO;
    NSIndexSet *pendingSel = _pendingSelection;
    _pendingSelection = nil;
    if (_dataSource) [self reloadData];
    if (pendingSel) [self selectRowIndexes:pendingSel byExtendingSelection:NO];
}

- (void)_scheduleReload {
    if (_reloadScheduled) return;
    _reloadScheduled = YES;
    g_idle_add(_cr_table_deferred_reload_cb, (__bridge_retained void *)self);
}

- (void)setDataSource:(id<NSTableViewDataSource>)dataSource {
    _dataSource = dataSource;
    if (dataSource) [self _scheduleReload];
}

- (void)setDelegate:(id<NSTableViewDelegate>)delegate {
    _delegate = delegate;
    if (_dataSource) [self _scheduleReload];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _columns = [NSMutableArray array];
        _rowViews = [NSMutableArray array];
        _headerView = [[NSTableHeaderView alloc] initWithFrame:NSZeroRect];
        _headerView.tableView = self;
    }
    return self;
}

/* A column's width is the least a cell gets (a size request). The last column takes the rest of the table, as
   AppKit's last-column resizing does, so a single column fills the table and follows it when the window is resized;
   a text in it is cut by "…" only at the table's edge. */
- (void)_fillIfLastColumn:(GtkWidget *)widget index:(NSUInteger)index {
    if (!widget || index >= _columns.count) return;
    NSTableColumn *col = _columns[index];
    /* the last column that is shown, the others keep their widths */
    NSUInteger last = NSNotFound;
    for (NSUInteger i = 0; i < _columns.count; i++) {
        if (!_columns[i].hidden) last = i;
    }
    BOOL fills = (index == last);
    /* The header's title and the cells of every row are styled alike, so the strip and the rows lay out the same
       whatever the width of the table is. The expansion is set explicitly: otherwise a cell whose text expands makes
       its whole cell expand, and the cells share the extra width while the titles do not. */
    gtk_widget_set_size_request(widget, col.width > 0.0 ? (int)col.width : -1, -1);
    gtk_widget_set_hexpand(widget, fills ? TRUE : FALSE);
    gtk_widget_set_halign(widget, GTK_ALIGN_FILL);
    if (GTK_IS_LABEL(widget) && col.width > 0.0) {
        /* a long text is cut at the column's edge, it does not widen the column */
        gtk_label_set_ellipsize(GTK_LABEL(widget), PANGO_ELLIPSIZE_END);
        gtk_label_set_max_width_chars(GTK_LABEL(widget), 1);
    }
    gtk_widget_set_visible(widget, col.hidden ? FALSE : TRUE);
    if (gtk_widget_get_parent(widget) == _headerBox) {
        /* a thin line after every title but the last shown one, as AppKit's header cells are separated */
        if (!col.hidden && !fills) _cr_gtk_add_class(widget, "cr-th-sep");
        else _cr_gtk_remove_class(widget, "cr-th-sep");
    }
    g_object_set_data(G_OBJECT(widget), "cr-col", GUINT_TO_POINTER((guint)index + 1));
}

/* The width or visibility of a column changed (or columns came or went): the title and the cells follow */
- (void)_columnLayoutChanged {
    if (!_headerBox || !_listBox) return;
    for (GtkWidget *w = _cr_gtk_first_child(_headerBox); w; w = _cr_gtk_next_sibling(w)) {
        guint tag = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(w), "cr-col"));
        if (tag > 0) [self _fillIfLastColumn:w index:tag - 1];
    }
    [self _applyColumnLayoutToRows];
}

- (void)_applyColumnLayoutToRows {
    if (!_listBox) return;
    for (GtkWidget *row = _cr_gtk_first_child(_listBox); row; row = _cr_gtk_next_sibling(row)) {
        GtkWidget *box = GTK_IS_LIST_BOX_ROW(row) ? _cr_gtk_list_row_child(GTK_LIST_BOX_ROW(row)) : NULL;
        for (GtkWidget *w = box ? _cr_gtk_first_child(box) : NULL; w; w = _cr_gtk_next_sibling(w)) {
            guint tag = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(w), "cr-col"));
            if (tag > 0) [self _fillIfLastColumn:w index:tag - 1];
        }
    }
}

- (void)_rebuildHeader {
    if (!_headerBox || !_headerSep) return;
    GtkWidget *child;
    while ((child = _cr_gtk_first_child(_headerBox)) != NULL) {
        _cr_gtk_box_remove(_headerBox, child);
    }
    BOOL show = (_headerView != nil && _columns.count > 0);
    gtk_widget_set_visible(_headerBox, show ? TRUE : FALSE);
    gtk_widget_set_visible(_headerSep, show ? TRUE : FALSE);
    if (!show) return;

    for (NSUInteger c = 0; c < _columns.count; c++) {
        NSTableColumn *col = _columns[c];
        const char *title = col.title ? [col.title UTF8String] : "";
        GtkWidget *lbl = gtk_label_new(title);
        gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
        _cr_gtk_box_append(_headerBox, lbl);
        [self _fillIfLastColumn:lbl index:c]; /* after it is added: that shows it, and a hidden column stays hidden */
    }
}

- (NSTableHeaderView *)headerView { return _headerView; }
- (void)setHeaderView:(NSTableHeaderView *)headerView {
    _headerView = headerView;
    if (_headerView) _headerView.tableView = self;
    [self _rebuildHeader];
}

- (void)setUsesAlternatingRowBackgroundColors:(BOOL)flag {
    _usesAlternatingRowBackgroundColors = flag;
    if (_listBox) {
        if (flag) _cr_gtk_add_class(_listBox, "cr-striped");
        else _cr_gtk_remove_class(_listBox, "cr-striped");
    }
}

- (void)setSelectionHighlightStyle:(NSInteger)selectionHighlightStyle {
    _selectionHighlightStyle = selectionHighlightStyle;
    if (_listBox) {
        if (selectionHighlightStyle == NSTableViewSelectionHighlightStyleSourceList) {
            _cr_gtk_add_class(_listBox, "cr-source-list");
        } else {
            _cr_gtk_remove_class(_listBox, "cr-source-list");
        }
    }
}

- (void)setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    _allowsMultipleSelection = allowsMultipleSelection;
    if (_listBox) {
        gtk_list_box_set_selection_mode(GTK_LIST_BOX(_listBox),
                                        allowsMultipleSelection ? GTK_SELECTION_MULTIPLE : GTK_SELECTION_SINGLE);
        if (allowsMultipleSelection && !g_object_get_data(G_OBJECT(_listBox), "cr-select-gesture")) {
            g_object_set_data(G_OBJECT(_listBox), "cr-select-gesture", GINT_TO_POINTER(1));
            /* the primary button only, which is what a new click gesture listens to */
            GtkGesture *click = _cr_gtk_add_click(_listBox, GDK_BUTTON_PRIMARY, GTK_PHASE_CAPTURE);
            g_signal_connect(click, "pressed", G_CALLBACK(_cr_table_pressed_cb), _listBox);
            g_signal_connect(click, "released", G_CALLBACK(_cr_table_released_cb), _listBox);
        }
    }
}

- (NSArray<NSTableColumn *> *)tableColumns { return [_columns copy]; }
- (NSInteger)numberOfRows { return _rowCount; }

- (void)addTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn) {
        [_columns addObject:tableColumn];
        [tableColumn _setTableView:self];
        [self _rebuildHeader];
        [self _columnLayoutChanged]; /* the column that was last no longer fills the table */
    }
}

- (void)_clearRows {
    if (!_listBox) return;
    GtkWidget *child;
    while ((child = _cr_gtk_first_child(_listBox)) != NULL) {
        _cr_gtk_list_remove(_listBox, child);
    }
    [_rowViews removeAllObjects];
    [_cellFields removeAllObjects];
    _rowCount = 0;
}

/* An edited cell of a table without views: the new text goes to the data source */
- (void)_cellFieldEdited:(NSTextField *)field {
    GtkWidget *w = [field _peer];
    if (!w) return;
    NSInteger row = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-table-row")) - 1;
    NSInteger c = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-table-col")) - 1;
    if (row < 0 || c < 0 || (NSUInteger)c >= _columns.count) return;
    id source = _dataSource;
    if ([source respondsToSelector:@selector(tableView:setObjectValue:forTableColumn:row:)]) {
        [source tableView:self setObjectValue:[field stringValue] forTableColumn:_columns[(NSUInteger)c] row:row];
    }
}

/* An explicit -reloadData satisfies a reload scheduled by setting the data source. Returns the selection that was
   waiting for that reload, if any. */
- (NSIndexSet *)_takePendingSelectionAndCancelScheduledReload {
    NSIndexSet *pending = _pendingSelection;
    _pendingSelection = nil;
    _reloadScheduled = NO;
    return pending;
}

/* AppKit keeps the selected rows by index across -reloadData, clamped to the new number of rows */
- (void)_restoreSelection:(NSIndexSet *)indexes {
    if (!indexes || indexes.count == 0 || _rowCount <= 0) return;
    NSMutableIndexSet *keep = [NSMutableIndexSet indexSet];
    for (NSUInteger i = indexes.firstIndex; i != (NSUInteger)NSNotFound; i = [indexes indexGreaterThanIndex:i]) {
        [keep addIndex:MIN(i, (NSUInteger)_rowCount - 1)];
    }
    [self selectRowIndexes:keep byExtendingSelection:NO];
}

- (void)reloadData {
    NSIndexSet *pendingSel = [self _takePendingSelectionAndCancelScheduledReload];
    NSIndexSet *oldSel = pendingSel ?: [self selectedRowIndexes];
    [self _clearRows];
    [self _rebuildHeader];
    if (!_listBox || !_dataSource) return;

    NSInteger rows = 0;
    if ([_dataSource respondsToSelector:@selector(numberOfRowsInTableView:)]) {
        rows = [_dataSource numberOfRowsInTableView:self];
    }
    _rowCount = rows;

    BOOL hasViewDelegate = (_delegate && [_delegate respondsToSelector:@selector(tableView:viewForTableColumn:row:)]);
    NSUInteger colCount = _columns.count > 0 ? _columns.count : 1;
    for (NSInteger r = 0; r < rows; r++) {
        GtkWidget *hbox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
        gtk_widget_set_margin_top(hbox, 3);
        gtk_widget_set_margin_bottom(hbox, 3);
        gtk_widget_set_margin_start(hbox, 4);
        gtk_widget_set_margin_end(hbox, 4);
        /* a taller row (picture rows) keeps the height the program asked for; text rows size themselves */
        if (self.rowHeight > 24.0) {
            gtk_widget_set_size_request(hbox, -1, (int)self.rowHeight - 6);
        }
        for (NSUInteger c = 0; c < colCount; c++) {
            NSTableColumn *col = _columns.count > 0 ? _columns[c] : nil;
            if (hasViewDelegate) {
                NSView *cellView = [_delegate tableView:self viewForTableColumn:col row:r];
                if (cellView) {
                    if (c == 0) [_rowViews addObject:cellView];
                    GtkWidget *cw = [cellView _peer];
                    if (cw) {
                        if (col && col.width > 0.0) {
                            gtk_widget_set_size_request(cw, (int)col.width, -1);
                        }
                        [self _fillIfLastColumn:cw index:c];
                        _cr_gtk_box_append(hbox, cw);
                    }
                }
            } else {
                id val = nil;
                if ([_dataSource respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
                    val = [_dataSource tableView:self objectValueForTableColumn:col row:r];
                }
                const char *txt = [_cr_cell_value_string(val) UTF8String];
                id source = _dataSource, anyDelegate = _delegate;
                BOOL editable = col && col.editable &&
                    [source respondsToSelector:@selector(tableView:setObjectValue:forTableColumn:row:)];
                if (editable && [anyDelegate respondsToSelector:@selector(tableView:shouldEditTableColumn:row:)]) {
                    editable = [anyDelegate tableView:self shouldEditTableColumn:col row:r];
                }
                if (editable) {
                    /* a plain field, edited like AppKit does (a click on the selected row, or Return) */
                    NSTextField *tf = [[NSTextField alloc] initWithFrame:NSZeroRect];
                    tf.bezeled = NO;
                    tf.drawsBackground = NO;
                    tf.editable = YES;
                    tf.stringValue = @(txt);
                    tf.target = self;
                    tf.action = @selector(_cellFieldEdited:);
                    GtkWidget *ew = [tf _peer];
                    g_object_set_data(G_OBJECT(ew), "cr-table-row", GINT_TO_POINTER((int)r + 1));
                    g_object_set_data(G_OBJECT(ew), "cr-table-col", GINT_TO_POINTER((int)c + 1));
                    if (col.width > 0.0) gtk_widget_set_size_request(ew, (int)col.width, -1);
                    [self _fillIfLastColumn:ew index:c];
                    if (!_cellFields) _cellFields = [NSMutableArray array];
                    [_cellFields addObject:tf];
                    _cr_gtk_box_append(hbox, ew);
                    continue;
                }
                GtkWidget *lbl = gtk_label_new("");
                _cr_label_set_cell_value(lbl, val);
                gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
                [self _fillIfLastColumn:lbl index:c];
                _cr_gtk_box_append(hbox, lbl);
            }
        }
        _cr_gtk_list_append(_listBox, hbox);
    }
    [self _applyColumnLayoutToRows];
    [self _restoreSelection:oldSel];

    /* AppKit asks for the values when it draws, so a program may change them after -reloadData, in the same event.
       Read them again from the main loop. */
    if (!hasViewDelegate && rows > 0 && !_refreshScheduled) {
        _refreshScheduled = YES;
        g_idle_add(_cr_table_refresh_values_cb, (__bridge_retained void *)self);
    }
}

/* The texts of the cells of a table without views, from the data source; the rows and the selection stay */
- (void)_refreshValues {
    _refreshScheduled = NO;
    id source = _dataSource;
    if (!_listBox || ![source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)] ||
        [source numberOfRowsInTableView:self] != _rowCount) {
        return;
    }
    for (NSInteger r = 0; r < _rowCount; r++) {
        GtkListBoxRow *row = gtk_list_box_get_row_at_index(GTK_LIST_BOX(_listBox), (int)r);
        GtkWidget *w = row ? _cr_gtk_list_row_child(row) : NULL;
        w = w ? _cr_gtk_first_child(w) : NULL;
        for (NSUInteger c = 0; w && c < _columns.count; c++, w = _cr_gtk_next_sibling(w)) {
            id val = [source tableView:self objectValueForTableColumn:_columns[c] row:r];
            const char *txt = [_cr_cell_value_string(val) UTF8String];
            if (GTK_IS_LABEL(w)) {
                _cr_label_set_cell_value(w, val);
            } else if (GTK_IS_EDITABLE(w) && !_cr_gtk_focus_within(w)) {
                _cr_gtk_editable_set_text(w, txt);
            }
        }
    }
}

- (NSInteger)selectedRow {
    if (!_listBox) return -1;
    GtkListBoxRow *row = gtk_list_box_get_selected_row(GTK_LIST_BOX(_listBox));
    return row ? (NSInteger)gtk_list_box_row_get_index(row) : -1;
}

- (NSIndexSet *)selectedRowIndexes {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    if (!_listBox) return set;
    GList *selected = gtk_list_box_get_selected_rows(GTK_LIST_BOX(_listBox));
    for (GList *l = selected; l != NULL; l = l->next) {
        int idx = gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(l->data));
        if (idx >= 0) [set addIndex:(NSUInteger)idx];
    }
    g_list_free(selected);
    return set;
}

- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend {
    if (_reloadScheduled) {
        if (extend && _pendingSelection) {
            NSMutableIndexSet *merged = [NSMutableIndexSet indexSet];
            for (NSUInteger i = _pendingSelection.firstIndex; i != (NSUInteger)NSNotFound; i = [_pendingSelection indexGreaterThanIndex:i]) {
                [merged addIndex:i];
            }
            if (indexes) {
                for (NSUInteger i = indexes.firstIndex; i != (NSUInteger)NSNotFound; i = [indexes indexGreaterThanIndex:i]) {
                    [merged addIndex:i];
                }
            }
            _pendingSelection = merged;
        } else {
            _pendingSelection = indexes ? [indexes copy] : [NSIndexSet indexSet];
        }
        return;
    }
    if (!_listBox) return;
    GArray *rows = g_array_new(FALSE, FALSE, sizeof(int));
    for (NSUInteger idx = indexes ? indexes.firstIndex : (NSUInteger)NSNotFound; idx != (NSUInteger)NSNotFound; idx = [indexes indexGreaterThanIndex:idx]) {
        int i = (int)idx;
        g_array_append_val(rows, i);
    }
    _cr_listbox_set_selection(GTK_LIST_BOX(_listBox), (const int *)(void *)rows->data, rows->len, extend);
    g_array_free(rows, TRUE);
}

- (void)removeTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn && [_columns containsObject:tableColumn]) {
        [tableColumn _setTableView:nil];
        [_columns removeObject:tableColumn];
        /* the cells of the removed column are rebuilt with the rows, as for any other change of the columns */
        [self _rebuildHeader];
        [self _scheduleReload];
    }
}

- (void)reloadDataForRowIndexes:(NSIndexSet *)rowIndexes columnIndexes:(NSIndexSet *)columnIndexes {
    (void)rowIndexes;
    (void)columnIndexes;
    [self reloadData];
}

- (void)beginUpdates {}
- (void)endUpdates {}

- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions {
    (void)animationOptions;
    _rowCount += (NSInteger)indexes.count;
    [self _scheduleReload];
}

- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions {
    (void)animationOptions;
    _rowCount = _rowCount > (NSInteger)indexes.count ? _rowCount - (NSInteger)indexes.count : 0;
    [self _scheduleReload];
}

- (void)selectRow:(NSInteger)row byExtendingSelection:(BOOL)extend {
    if (row >= 0) {
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:extend];
    }
}

- (BOOL)isRowSelected:(NSInteger)row {
    return row >= 0 && [[self selectedRowIndexes] containsIndex:(NSUInteger)row];
}

- (id)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    (void)makeIfNecessary;
    /* There are no row views kept; the answer holds the row's first cell view */
    if (row < 0 || (NSUInteger)row >= _rowViews.count) return nil;
    NSTableRowView *rowView = [[NSTableRowView alloc] init];
    rowView._firstCellView = _rowViews[(NSUInteger)row];
    return rowView;
}

- (NSInteger)rowForView:(NSView *)view {
    GtkWidget *w = view ? [view _peer] : NULL;
    if (!w || !_listBox) return -1;
    GtkWidget *row = gtk_widget_get_ancestor(w, GTK_TYPE_LIST_BOX_ROW);
    if (!row || gtk_widget_get_ancestor(row, GTK_TYPE_LIST_BOX) != _listBox) return -1;
    return (NSInteger)gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(row));
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    if (!_listBox || !_peer) return -1;
    double dstX, dstY;
    if (!_cr_gtk_translate_point(_peer, _listBox, point.x, point.y, &dstX, &dstY)) return -1;
    GtkListBoxRow *row = gtk_list_box_get_row_at_y(GTK_LIST_BOX(_listBox), (int)dstY);
    return row ? (NSInteger)gtk_list_box_row_get_index(row) : -1;
}

- (void)deselectAll:(id)sender {
    (void)sender;
    if (_listBox) gtk_list_box_unselect_all(GTK_LIST_BOX(_listBox));
}

- (void)scrollRowToVisible:(NSInteger)row {
    if (!_listBox || row < 0) return;
    GtkListBoxRow *r = gtk_list_box_get_row_at_index(GTK_LIST_BOX(_listBox), (int)row);
    GtkWidget *sw = r ? gtk_widget_get_ancestor(GTK_WIDGET(r), GTK_TYPE_SCROLLED_WINDOW) : NULL;
    if (!sw) return;
    GtkAdjustment *adj = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(sw));
    GdkRectangle b;
    if (!adj || !_cr_gtk_bounds(GTK_WIDGET(r), _peer, &b)) return;
    double top = b.y, bottom = b.y + b.height;
    double value = gtk_adjustment_get_value(adj), page = gtk_adjustment_get_page_size(adj);
    if (top < value) {
        gtk_adjustment_set_value(adj, top);
    } else if (bottom > value + page) {
        gtk_adjustment_set_value(adj, bottom - page);
    }
}

- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner {
    (void)identifier;
    (void)owner;
    return nil;
}

- (NSInteger)clickedRow { return [self selectedRow]; }
- (NSInteger)clickedColumn { return 0; }

/* --- Drag and drop ---
   Source: a press and a move on a row (a drag gesture on the list) starts a dragging session of the table's selected
   rows when the data source can write them (-pasteboardWriterForRow: or the legacy -writeRowsWithIndexes:...). A press
   on a row which is not selected drags that row alone. The table is the session's source.
   Destination: the table is a drop site for the types it registered (registerForDraggedTypes:); the drop target comes
   from the pointer: the middle of a row is "on" it, the edges are "above" it (the lower edge: above the next row), the
   space after the last row is above the row after it. The data source validates (it may retarget with
   -setDropRow:dropOperation:), the answer other than None shows the feedback (a CSS class on the row), and a drop calls
   -acceptDrop:. */

- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)isLocal {
    if (isLocal) { _dragMaskLocal = mask; _dragMaskLocalSet = YES; }
    else { _dragMaskRemote = mask; _dragMaskRemoteSet = YES; }
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    if (context == NSDraggingContextWithinApplication) {
        return _dragMaskLocalSet ? _dragMaskLocal : (NSDragOperation)(NSDragOperationCopy | NSDragOperationMove | NSDragOperationGeneric);
    }
    return _dragMaskRemoteSet ? _dragMaskRemote : NSDragOperationCopy;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    [self _dndSession:session endedAtPoint:screenPoint operation:operation];
}

/* the hooks the outline overrides */
- (id)_dndDataSource { return _dataSource; }

- (BOOL)_dndHasWriters {
    id ds = [self _dndDataSource];
    return [ds respondsToSelector:@selector(tableView:pasteboardWriterForRow:)] ||
           [ds respondsToSelector:@selector(tableView:writeRowsWithIndexes:toPasteboard:)];
}

- (id<NSPasteboardWriting>)_dndWriterForRow:(NSInteger)row {
    id ds = [self _dndDataSource];
    if (![ds respondsToSelector:@selector(tableView:pasteboardWriterForRow:)]) return nil;
    return [ds tableView:self pasteboardWriterForRow:row];
}

- (BOOL)_dndLegacyWriteRows:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pb {
    id ds = [self _dndDataSource];
    if (![ds respondsToSelector:@selector(tableView:writeRowsWithIndexes:toPasteboard:)]) return NO;
    return [ds tableView:self writeRowsWithIndexes:rows toPasteboard:pb];
}

- (void)_dndSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)p rows:(NSIndexSet *)rows {
    id ds = [self _dndDataSource];
    if ([ds respondsToSelector:@selector(tableView:draggingSession:willBeginAtPoint:forRowIndexes:)]) {
        [ds tableView:self draggingSession:session willBeginAtPoint:p forRowIndexes:rows];
    }
}

- (void)_dndSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    id ds = [self _dndDataSource];
    if ([ds respondsToSelector:@selector(tableView:draggingSession:endedAtPoint:operation:)]) {
        [ds tableView:self draggingSession:session endedAtPoint:p operation:op];
    }
}

- (BOOL)_dndHasDropMethods {
    id ds = [self _dndDataSource];
    return [ds respondsToSelector:@selector(tableView:validateDrop:proposedRow:proposedDropOperation:)];
}

/* the row is the one under the pointer and f where in it (0 top, 1 bottom); row -1: the table has no rows */
- (void)_dndProposeForRow:(NSInteger)row fraction:(CGFloat)f {
    if (row < 0) {
        _dropRow = 0;
        _dropOperation = NSTableViewDropAbove;
    } else if (f < 0.25) {
        _dropRow = row;
        _dropOperation = NSTableViewDropAbove;
    } else if (f > 0.75) {
        _dropRow = row + 1;
        _dropOperation = NSTableViewDropAbove;
    } else {
        _dropRow = row;
        _dropOperation = NSTableViewDropOn;
    }
}

- (NSDragOperation)_dndCallValidate:(id<NSDraggingInfo>)info {
    id ds = [self _dndDataSource];
    if (![self _dndHasDropMethods]) return NSDragOperationNone;
    return [ds tableView:self validateDrop:info proposedRow:_dropRow proposedDropOperation:_dropOperation];
}

- (BOOL)_dndCallAccept:(id<NSDraggingInfo>)info {
    id ds = [self _dndDataSource];
    if (![ds respondsToSelector:@selector(tableView:acceptDrop:row:dropOperation:)]) return NO;
    return [ds tableView:self acceptDrop:info row:_dropRow dropOperation:_dropOperation];
}

- (void)setDropRow:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation {
    _dropRow = row;
    _dropOperation = dropOperation;
}

/* The proposal of a point of the window: the row (-1: no rows) and where in it. NO when the table cannot say (not on
   screen). */
- (BOOL)_dndLocateWindowPoint:(NSPoint)wp row:(NSInteger *)row fraction:(CGFloat *)fraction {
    if (!_listBox || !_peer || !gtk_widget_get_mapped(_listBox)) return NO;
    NSPoint tp = [self convertPoint:wp fromView:nil];
    double dx, dy;
    if (!_cr_gtk_translate_point(_peer, _listBox, tp.x, tp.y, &dx, &dy)) return NO;
    GtkListBoxRow *r = gtk_list_box_get_row_at_y(GTK_LIST_BOX(_listBox), (int)dy);
    *row = -1;
    *fraction = 0.5;
    if (r) {
        GdkRectangle b;
        *row = (NSInteger)gtk_list_box_row_get_index(r);
        if (_cr_gtk_bounds(GTK_WIDGET(r), _listBox, &b) && b.height > 0) *fraction = (dy - b.y) / b.height;
    } else if (_rowCount > 0) {
        *row = dy < 0 ? 0 : _rowCount - 1;
        *fraction = dy < 0 ? 0.0 : 2.0; /* above the first row, or below the last one */
    }
    return YES;
}

- (void)_dndShowRow:(NSInteger)row kind:(int)kind {
    if (!_listBox) return;
    if (_hlKind != CRDropNone) {
        if (_hlKind == CRDropWholeTable) {
            _cr_gtk_remove_class(_listBox, "cr-drop-table");
        } else {
            GtkListBoxRow *old = gtk_list_box_get_row_at_index(GTK_LIST_BOX(_listBox), (int)_hlRow);
            if (old) {
                _cr_gtk_remove_class(GTK_WIDGET(old), "cr-drop-on");
                _cr_gtk_remove_class(GTK_WIDGET(old), "cr-drop-above");
                _cr_gtk_remove_class(GTK_WIDGET(old), "cr-drop-below");
            }
        }
    }
    _hlKind = CRDropNone;
    if (kind == CRDropNone || _draggingDestinationFeedbackStyle == NSTableViewDraggingDestinationFeedbackStyleNone) return;
    if (kind == CRDropWholeTable) {
        _cr_gtk_add_class(_listBox, "cr-drop-table");
    } else {
        GtkListBoxRow *r = gtk_list_box_get_row_at_index(GTK_LIST_BOX(_listBox), (int)row);
        if (!r) return;
        _cr_gtk_add_class(GTK_WIDGET(r), kind == CRDropOnRow ? "cr-drop-on" : kind == CRDropAboveRow ? "cr-drop-above" : "cr-drop-below");
    }
    _hlRow = row;
    _hlKind = kind;
}

/* the feedback of the current (retargeted) proposal */
- (void)_dndHighlightProposal {
    if (_dropOperation == NSTableViewDropOn) {
        [self _dndShowRow:_dropRow kind:(_dropRow < 0 || _dropRow >= _rowCount) ? CRDropWholeTable : CRDropOnRow];
    } else if (_rowCount == 0) {
        [self _dndShowRow:-1 kind:CRDropWholeTable];
    } else if (_dropRow >= _rowCount) {
        [self _dndShowRow:_rowCount - 1 kind:CRDropBelowRow];
    } else {
        [self _dndShowRow:MAX(_dropRow, 0) kind:CRDropAboveRow];
    }
}

- (void)_dndClear {
    [self _dndShowRow:-1 kind:CRDropNone];
    _dropValidated = NO;
    _lastDropOp = NSDragOperationNone;
}

/* draggingEntered: and draggingUpdated:, and a drop that came without them: find the target, ask the data source */
- (NSDragOperation)_dndUpdate:(id<NSDraggingInfo>)info {
    NSInteger row;
    CGFloat f;
    _dropValidated = NO;
    _lastDropOp = NSDragOperationNone;
    if (![self _dndHasDropMethods] || ![self _dndLocateWindowPoint:info.draggingLocation row:&row fraction:&f]) {
        [self _dndShowRow:-1 kind:CRDropNone];
        return NSDragOperationNone;
    }
    [self _dndProposeForRow:row fraction:f];
    NSDragOperation op = [self _dndCallValidate:info];
    _lastDropOp = op;
    if (op == NSDragOperationNone) {
        [self _dndShowRow:-1 kind:CRDropNone];
        return op;
    }
    _dropValidated = YES;
    [self _dndHighlightProposal];
    return op;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { return [self _dndUpdate:sender]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { return [self _dndUpdate:sender]; }
- (void)draggingExited:(id<NSDraggingInfo>)sender { (void)sender; [self _dndClear]; }

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    if (!_dropValidated) [self _dndUpdate:sender];
    if (!_dropValidated) [self _dndClear];
    return _dropValidated;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (!_dropValidated) [self _dndUpdate:sender];
    BOOL ok = NO;
    if (_dropValidated) ok = [self _dndCallAccept:sender];
    [self _dndClear];
    return ok;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)sender { (void)sender; [self _dndClear]; }

/* A press on the list: a row which may start a drag */
- (void)_dndPressedAtY:(double)y {
    _pressRow = -1;
    if (!_listBox || ![self _dndHasWriters]) return;
    GtkListBoxRow *r = gtk_list_box_get_row_at_y(GTK_LIST_BOX(_listBox), (int)y);
    if (r) _pressRow = (NSInteger)gtk_list_box_row_get_index(r);
}

/* The pointer moved with the button down: past the distance of a click, the drag starts */
- (void)_dndMovedByX:(double)dx y:(double)dy {
    if (_pressRow < 0 || dx * dx + dy * dy < 36.0) return;
    NSInteger row = _pressRow;
    _pressRow = -1;
    NSIndexSet *selected = [self selectedRowIndexes];
    NSIndexSet *rows = [selected containsIndex:(NSUInteger)row] ? selected : [NSIndexSet indexSetWithIndex:(NSUInteger)row];
    if (rows != selected) [self selectRowIndexes:rows byExtendingSelection:NO];
    [self _dndBeginDragForRows:rows];
}

/* Starts the drag of the rows: the writers' items (or what the legacy method put on the pasteboard) are on the drag
   pasteboard, the drag itself starts where the toolkit allows it. Returns the session (nil: nothing to drag). */
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows {
    NSMutableArray<NSDraggingItem *> *items = [NSMutableArray array];
    if (rows.count == 0 || ![self _dndHasWriters]) return items;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        id<NSPasteboardWriting> w = [self _dndWriterForRow:(NSInteger)r];
        if (!w) continue;
        NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:w];
        GtkListBoxRow *row = _listBox ? gtk_list_box_get_row_at_index(GTK_LIST_BOX(_listBox), (int)r) : NULL;
        GdkRectangle b;
        if (row && _cr_gtk_bounds(GTK_WIDGET(row), _peer, &b)) {
            /* the picture of the row is what the drag shows (GTK 3; GTK 4 draws no drag picture) */
            NSImage *picture = nil;
            if (b.width > 0 && b.height > 0 && gtk_widget_get_mapped(GTK_WIDGET(row))) {
                GtkWidget *rw = GTK_WIDGET(row);
                picture = [NSImage imageWithSize:NSMakeSize(MIN(b.width, 360), b.height) flipped:YES
                                  drawingHandler:^BOOL(NSRect dst) {
                    (void)dst;
                    /* a little see-through, so the feedback of the row under the pointer shows */
                    cairo_t *cr = [NSGraphicsContext currentContext].CGContext;
                    cairo_push_group(cr);
                    BOOL drawn = _cr_gtk_widget_draw(rw, cr);
                    cairo_pop_group_to_source(cr);
                    cairo_paint_with_alpha(cr, 0.65);
                    return drawn;
                }];
            }
            [di setDraggingFrame:NSMakeRect(b.x, b.y, b.width, b.height) contents:picture];
        }
        [items addObject:di];
    }
    return items;
}

- (NSDraggingSession *)_dndBeginDragForRows:(NSIndexSet *)rows {
    if (rows.count == 0 || ![self _dndHasWriters]) return nil;
    NSArray<NSDraggingItem *> *items = [self _dndItemsForRows:rows];
    NSDraggingSession *session = nil;
    if (items.count > 0) {
        session = [self beginDraggingSessionWithItems:items event:(NSEvent * _Nonnull)nil source:self];   /* Apple: the event is nonnull */
    } else {
        /* the legacy way: the data source puts the rows on the drag pasteboard itself */
        session = [[NSDraggingSession alloc] init];
        [session.draggingPasteboard clearContents];
        if (![self _dndLegacyWriteRows:rows toPasteboard:session.draggingPasteboard]) return nil;
        session.draggingSource = self;
        [self _startDragForSession:session source:self items:@[] event:nil];
    }
    [self _dndSession:session willBeginAtPoint:[NSEvent mouseLocation] rows:rows];
    return session;
}
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex {
    (void)oldIndex; (void)newIndex;
    [self _scheduleReload];
}
/* Edits a cell of a table without views; its whole text gets selected */
- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(NSEvent *)event select:(BOOL)select {
    (void)event; (void)select;
    for (NSTextField *field in _cellFields) {
        GtkWidget *w = [field _peer];
        if (GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-table-row")) == row + 1 &&
            GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "cr-table-col")) == column + 1) {
            [field _beginCellEditing];
            return;
        }
    }
}

@end

static void _cr_outline_disclosure_cb(GtkWidget *button, gpointer user_data);

/* the delegate method that makes an item a group row (a section title) */
@interface NSObject (CROutlineGroupRows)
- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item;
@end

@implementation NSOutlineView {
    NSMutableArray *_expandedItems;
    NSMutableArray *_visibleItems;   /* item for each row, in row order */
    NSMutableArray *_visibleParents; /* parent of each row's item; NSNull for top level */
    id _dropItem;                    /* the drop target: an item and a place among its children, or on the item */
    NSInteger _dropChildIndex;
}

@dynamic delegate;

/* AppKit's outline views take their items from `dataSource`; the data source is an outline data source */
- (void)setDataSource:(id)dataSource {
    [super setDataSource:dataSource];
    self.outlineDataSource = (id<NSOutlineViewDataSource>)dataSource;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _expandedItems = [NSMutableArray array];
        _visibleItems = [NSMutableArray array];
        _visibleParents = [NSMutableArray array];
    }
    return self;
}

- (void)_disclosureClickedForRow:(NSInteger)row {
    id item = [self itemAtRow:row];
    if (item) [self _toggleItem:item];
}

- (BOOL)isItemExpanded:(id)item {
    return item && [_expandedItems containsObject:item];
}

- (void)expandItem:(id)item {
    if (item && ![_expandedItems containsObject:item]) {
        [_expandedItems addObject:item];
        [self reloadData];
    }
}

/* Items below `parent` (the root when nil) that can be expanded, all levels when `deep` */
- (void)_collectExpandable:(id)parent into:(NSMutableArray *)out deep:(BOOL)deep {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if (![ds respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)]) return;
    NSInteger n = [ds outlineView:self numberOfChildrenOfItem:parent];
    for (NSInteger i = 0; i < n; i++) {
        id child = [ds outlineView:self child:i ofItem:parent];
        if (child && [self _isExpandable:child]) {
            [out addObject:child];
            if (deep) [self _collectExpandable:child into:out deep:YES];
        }
    }
}

- (void)expandItem:(id)item expandChildren:(BOOL)expandChildren {
    NSMutableArray *items = [NSMutableArray array];
    if (item) [items addObject:item];
    if (expandChildren) [self _collectExpandable:item into:items deep:YES];
    if (!item && !expandChildren) return; /* nil without children is the root, which is always open */
    BOOL changed = NO;
    for (id it in items) {
        if (![_expandedItems containsObject:it]) {
            [_expandedItems addObject:it];
            changed = YES;
        }
    }
    if (changed) [self reloadData];
}

- (void)collapseItem:(id)item {
    if (item && [_expandedItems containsObject:item]) {
        [_expandedItems removeObject:item];
        [self reloadData];
    }
}

- (void)collapseItem:(id)item collapseChildren:(BOOL)collapseChildren {
    (void)collapseChildren;
    [self collapseItem:item];
}

/* Items are compared by identity, as they are for the data source's own bookkeeping */
- (NSInteger)rowForItem:(id)item {
    if (!item) return -1;
    for (NSUInteger i = 0; i < _visibleItems.count; i++) {
        if (_visibleItems[i] == item) return (NSInteger)i;
    }
    return -1;
}

- (id)itemAtRow:(NSInteger)row {
    if (row < 0 || (NSUInteger)row >= _visibleItems.count) return nil;
    return _visibleItems[(NSUInteger)row];
}

- (id)parentForItem:(id)item {
    NSInteger row = [self rowForItem:item];
    if (row < 0) return nil;
    id parent = _visibleParents[(NSUInteger)row];
    return parent == [NSNull null] ? nil : parent;
}

/* --- Drag and drop: the same as the table's, with items and places among the children of an item --- */

- (id)_dndDataSource { return _outlineDataSource; }

- (BOOL)_dndHasWriters {
    id ds = _outlineDataSource;
    return [ds respondsToSelector:@selector(outlineView:pasteboardWriterForItem:)] ||
           [ds respondsToSelector:@selector(outlineView:writeItems:toPasteboard:)];
}

- (NSArray *)_dndItemsOfRows:(NSIndexSet *)rows {
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        id item = [self itemAtRow:(NSInteger)r];
        if (item) [items addObject:item];
    }
    return items;
}

- (id<NSPasteboardWriting>)_dndWriterForRow:(NSInteger)row {
    id ds = _outlineDataSource;
    id item = [self itemAtRow:row];
    if (!item || ![ds respondsToSelector:@selector(outlineView:pasteboardWriterForItem:)]) return nil;
    return [ds outlineView:self pasteboardWriterForItem:item];
}

- (BOOL)_dndLegacyWriteRows:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pb {
    id ds = _outlineDataSource;
    if (![ds respondsToSelector:@selector(outlineView:writeItems:toPasteboard:)]) return NO;
    return [ds outlineView:self writeItems:[self _dndItemsOfRows:rows] toPasteboard:pb];
}

- (void)_dndSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)p rows:(NSIndexSet *)rows {
    id ds = _outlineDataSource;
    if ([ds respondsToSelector:@selector(outlineView:draggingSession:willBeginAtPoint:forItems:)]) {
        [ds outlineView:self draggingSession:session willBeginAtPoint:p forItems:[self _dndItemsOfRows:rows]];
    }
}

- (void)_dndSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    id ds = _outlineDataSource;
    if ([ds respondsToSelector:@selector(outlineView:draggingSession:endedAtPoint:operation:)]) {
        [ds outlineView:self draggingSession:session endedAtPoint:p operation:op];
    }
}

- (BOOL)_dndHasDropMethods {
    return [_outlineDataSource respondsToSelector:@selector(outlineView:validateDrop:proposedItem:proposedChildIndex:)];
}

/* The place of the item of a row among the visible children of its parent */
- (NSInteger)_dndSiblingIndexOfRow:(NSInteger)row {
    id p = _visibleParents[(NSUInteger)row];
    NSInteger k = 0;
    for (NSInteger i = 0; i < row; i++) {
        if (_visibleParents[(NSUInteger)i] == p) k++;
    }
    return k;
}

- (NSInteger)_dndChildCountOf:(id)parent {
    id p = parent ?: (id)[NSNull null];
    NSInteger n = 0;
    for (id q in _visibleParents) {
        if (q == p) n++;
    }
    return n;
}

- (void)_dndProposeForRow:(NSInteger)row fraction:(CGFloat)f {
    if (row < 0 || (NSUInteger)row >= _visibleItems.count || f > 1.0) {
        _dropItem = nil;
        _dropChildIndex = [self _dndChildCountOf:nil];
        return;
    }
    id item = _visibleItems[(NSUInteger)row];
    id parent = _visibleParents[(NSUInteger)row];
    if (parent == [NSNull null]) parent = nil;
    NSInteger k = [self _dndSiblingIndexOfRow:row];
    if (f < 0.25) {
        _dropItem = parent;
        _dropChildIndex = k;
    } else if (f > 0.75) {
        if ((NSUInteger)row + 1 < _visibleParents.count && _visibleParents[(NSUInteger)row + 1] == item) {
            _dropItem = item; /* the item shows its children: below it is the first place among them */
            _dropChildIndex = 0;
        } else {
            _dropItem = parent;
            _dropChildIndex = k + 1;
        }
    } else {
        _dropItem = item;
        _dropChildIndex = NSOutlineViewDropOnItemIndex;
    }
}

- (NSDragOperation)_dndCallValidate:(id<NSDraggingInfo>)info {
    if (![self _dndHasDropMethods]) return NSDragOperationNone;
    return [_outlineDataSource outlineView:self validateDrop:info proposedItem:_dropItem proposedChildIndex:_dropChildIndex];
}

- (BOOL)_dndCallAccept:(id<NSDraggingInfo>)info {
    id ds = _outlineDataSource;
    if (![ds respondsToSelector:@selector(outlineView:acceptDrop:item:childIndex:)]) return NO;
    return [ds outlineView:self acceptDrop:info item:_dropItem childIndex:_dropChildIndex];
}

- (void)setDropItem:(id)item dropChildIndex:(NSInteger)index {
    _dropItem = item;
    _dropChildIndex = index;
}

/* Is the item of a row somewhere below `ancestor` (the root when nil) */
- (BOOL)_dndRow:(NSInteger)row isBelow:(id)ancestor {
    if (!ancestor) return YES;
    id q = _visibleParents[(NSUInteger)row];
    while (q && q != [NSNull null]) {
        if (q == ancestor) return YES;
        NSInteger pr = [self rowForItem:q];
        if (pr < 0) return NO;
        q = _visibleParents[(NSUInteger)pr];
    }
    return NO;
}

- (void)_dndHighlightProposal {
    NSInteger count = (NSInteger)_visibleItems.count;
    if (_dropChildIndex == NSOutlineViewDropOnItemIndex) {
        NSInteger row = _dropItem ? [self rowForItem:_dropItem] : -1;
        [self _dndShowRow:row kind:row < 0 ? CRDropWholeTable : CRDropOnRow];
        return;
    }
    NSInteger rowOfParent = _dropItem ? [self rowForItem:_dropItem] : -1;
    if (_dropItem && rowOfParent < 0) { /* a parent which is not shown */
        [self _dndShowRow:-1 kind:CRDropWholeTable];
        return;
    }
    NSInteger seen = 0, target = -1;
    id p = _dropItem ?: (id)[NSNull null];
    for (NSInteger i = rowOfParent + 1; i < count; i++) {
        if (_visibleParents[(NSUInteger)i] == p && seen++ == _dropChildIndex) { target = i; break; }
    }
    if (target < 0) { /* after the last child, which is after the last row below the parent */
        target = rowOfParent + 1;
        while (target < count && [self _dndRow:target isBelow:_dropItem]) target++;
    }
    if (target < count) [self _dndShowRow:target kind:CRDropAboveRow];
    else if (count > 0) [self _dndShowRow:count - 1 kind:CRDropBelowRow];
    else [self _dndShowRow:-1 kind:CRDropWholeTable];
}

- (BOOL)_isExpandable:(id)item {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if ([ds respondsToSelector:@selector(outlineView:isItemExpandable:)]) {
        return [ds outlineView:self isItemExpandable:item];
    }
    return NO;
}

- (void)_toggleItem:(id)item {
    if ([self isItemExpanded:item]) {
        [self collapseItem:item];
    } else {
        [self expandItem:item];
    }
}

- (void)_appendOutlineChildrenOf:(id)parent depth:(int)depth {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if (!ds || ![ds respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)]) return;
    NSInteger n = [ds outlineView:self numberOfChildrenOfItem:parent];
    NSTableColumn *col = _outlineTableColumn ?: (_columns.count > 0 ? _columns[0] : nil);
    id<NSOutlineViewDelegate> dg = self.delegate;
    BOOL hasViewDelegate = [dg respondsToSelector:@selector(outlineView:viewForTableColumn:item:)];
    CGFloat indent = _indentationPerLevel > 0.0 ? _indentationPerLevel : 16.0;

    for (NSInteger i = 0; i < n; i++) {
        id child = [ds outlineView:self child:i ofItem:parent];
        BOOL expandable = [self _isExpandable:child];
        /* A group row is a section title: small grey bold text, no disclosure arrow, its rows are not indented */
        id anyDelegate = dg;
        BOOL group = [anyDelegate respondsToSelector:@selector(outlineView:isGroupItem:)]
            && [anyDelegate outlineView:self isGroupItem:child];

        GtkWidget *content = NULL;
        NSView *firstCell = nil;
        /* The row is known before its cell is made: the delegate asks for the row of its item (rowForItem:) */
        NSUInteger rowIndex = _visibleItems.count;
        [_visibleItems addObject:child];
        [_visibleParents addObject:parent ?: (id)[NSNull null]];
        [_rowViews addObject:[[NSView alloc] init]];
        if (hasViewDelegate) {
            NSView *cell = [dg outlineView:self viewForTableColumn:col item:child];
            firstCell = cell;
            content = cell ? [cell _peer] : NULL;
            if (content) {
                /* The cell views are cached by the delegate; detach from any previous row */
                g_object_ref(content);
                GtkWidget *old = gtk_widget_get_parent(content);
                if (old && GTK_IS_BOX(old)) _cr_gtk_box_remove(old, content);
                gtk_widget_set_hexpand(content, TRUE);
            }
        } else {
            id val = [ds respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)]
                ? [ds outlineView:self objectValueForTableColumn:col byItem:child]
                : child;
            content = gtk_label_new("");
            _cr_label_set_cell_value(content, val);
            gtk_label_set_xalign(GTK_LABEL(content), 0.0f);
            gtk_widget_set_hexpand(content, TRUE);
            g_object_ref_sink(content);
        }

        /* The row: the outline column (disclosure arrow and content, indented by its level) and then the other
           columns, each as wide as its column */
        /* every row is as tall as the outline's row height (a group row too), without extra margins */
        GtkWidget *hbox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        if (self.rowHeight > 0.0) gtk_widget_set_size_request(hbox, -1, (int)self.rowHeight);
        BOOL otherColumns = hasViewDelegate && _columns.count > 1;
        GtkWidget *outer = hbox;
        if (otherColumns) {
            hbox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
            [self _fillIfLastColumn:hbox index:col ? [_columns indexOfObject:col] : 0];
            _cr_gtk_box_append(outer, hbox);
        }
        int firstMargin = (int)(depth * indent) + 4;
        if (content) {
            /* the delegate's cells are reused between rows */
            if (group) _cr_gtk_add_class(content, "cr-outline-group");
            else _cr_gtk_remove_class(content, "cr-outline-group");
        }

        if (group) {
            /* no arrow, and no room for one: the title sits at the left edge */
        } else if (expandable) {
            GtkWidget *arrow = _cr_gtk_icon_button_new([self isItemExpanded:child] ? "pan-down-symbolic"
                                                                                  : "pan-end-symbolic");
            _cr_gtk_button_set_framed(arrow, FALSE);
            _cr_gtk_add_class(arrow, "cr-outline-arrow");
            gtk_widget_set_valign(arrow, GTK_ALIGN_CENTER);
            _cr_gtk_set_focusable(arrow, FALSE);
            g_object_set_data(G_OBJECT(arrow), "cr-row", GINT_TO_POINTER((int)rowIndex + 1));
            g_signal_connect(arrow, "clicked", G_CALLBACK(_cr_outline_disclosure_cb), (__bridge void *)self);
            _cr_gtk_box_append(hbox, arrow);
        } else {
            /* keep leaf labels aligned with their expandable siblings */
            GtkWidget *spacer = gtk_image_new();
            gtk_image_set_pixel_size(GTK_IMAGE(spacer), 12);
            _cr_gtk_box_append(hbox, spacer);
        }
        if (content) {
            _cr_gtk_box_append(hbox, content);
            g_object_unref(content);
        }
        gtk_widget_set_margin_start(_cr_gtk_first_child(hbox), group ? 8 : firstMargin);
        if (otherColumns) {
            for (NSTableColumn *oc in _columns) {
                if (oc == col) continue;
                NSView *cell = [dg outlineView:self viewForTableColumn:oc item:child];
                GtkWidget *cw = cell ? [cell _peer] : NULL;
                if (cw) {
                    g_object_ref(cw);
                    GtkWidget *old = gtk_widget_get_parent(cw);
                    if (old && GTK_IS_BOX(old)) _cr_gtk_box_remove(old, cw);
                } else {
                    cw = g_object_ref_sink(gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)); /* keeps the next columns in place */
                }
                [self _fillIfLastColumn:cw index:[_columns indexOfObject:oc]];
                _cr_gtk_box_append(outer, cw);
                g_object_unref(cw);
            }
        }
        _cr_gtk_list_append(_listBox, outer);
        if (group) {
            /* a section title is not a row one can select */
            GtkWidget *lbrow = gtk_widget_get_parent(outer);
            if (lbrow && GTK_IS_LIST_BOX_ROW(lbrow)) {
                gtk_list_box_row_set_selectable(GTK_LIST_BOX_ROW(lbrow), FALSE);
                gtk_list_box_row_set_activatable(GTK_LIST_BOX_ROW(lbrow), FALSE);
            }
        }

        _rowViews[rowIndex] = firstCell ?: [[NSView alloc] init];
        _rowCount++;

        /* a group row (a section title) always shows what is below it */
        if (expandable && (group || [self isItemExpanded:child])) {
            [self _appendOutlineChildrenOf:child depth:group ? depth : depth + 1];
        }
    }
}

- (void)reloadData {
    /* Rebuilding the rows drops the selection; keep it across expand and collapse */
    NSIndexSet *pendingSel = [self _takePendingSelectionAndCancelScheduledReload];
    NSMutableArray *selectedItems = [NSMutableArray array];
    for (NSUInteger r = self.selectedRowIndexes.firstIndex; r != NSNotFound; r = [self.selectedRowIndexes indexGreaterThanIndex:r]) {
        id it = [self itemAtRow:(NSInteger)r];
        if (it) [selectedItems addObject:it];
    }
    [self _clearRows];
    [_visibleItems removeAllObjects];
    [_visibleParents removeAllObjects];
    [self _rebuildHeader];
    if (!_listBox || !_outlineDataSource) return;
    [self _appendOutlineChildrenOf:nil depth:0];
    [self _applyColumnLayoutToRows];

    NSMutableIndexSet *restore = [NSMutableIndexSet indexSet];
    for (id it in selectedItems) {
        NSInteger r = [self rowForItem:it];
        if (r >= 0) [restore addIndex:(NSUInteger)r];
    }
    if (restore.count > 0) {
        [self selectRowIndexes:restore byExtendingSelection:NO];
    }
    if (pendingSel) [self selectRowIndexes:pendingSel byExtendingSelection:NO];
}

@end

static void _cr_outline_disclosure_cb(GtkWidget *button, gpointer user_data) {
    NSOutlineView *ov = (__bridge NSOutlineView *)user_data;
    int tag = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button), "cr-row"));
    if (tag > 0) [ov _disclosureClickedForRow:tag - 1];
}

/* --- NSPanel, NSSavePanel, NSOpenPanel (GTK4 GtkFileDialog), NSWorkspace --- */

@implementation NSPanel
@end

typedef struct {
    GMainLoop *loop;
    NSModalResponse response;
    GFile *singleFile;
    GListModel *multiFiles;
    BOOL isOpen;
    BOOL isFolder;
    BOOL isMulti;
    BOOL finished;          /* the answer of the dialog has come (GTK 4: also when it was cancelled by us) */
    GCancellable *cancellable; /* GTK 4: ends the dialog when the application terminates */
} _CRFileDialogState;

/* Runs the nested loop of a file dialog. When the application terminates the loop is quit but the dialog is still
   up: it is closed here, so that no answer arrives later for a state which is gone. The answer is "cancel". */
static void _cr_file_dialog_run(_CRFileDialogState *st, gpointer dialog) {
    BOOL wasTerminating = _CRApplicationIsTerminating();
    _CRNestedLoopRun(st->loop);
    if (!wasTerminating && _CRApplicationIsTerminating() && !st->finished) {
#if CR_GTK == 3
        gtk_native_dialog_hide(GTK_NATIVE_DIALOG(dialog));
#else
        if (st->cancellable) g_cancellable_cancel(st->cancellable);
        gint64 end = g_get_monotonic_time() + 2 * G_USEC_PER_SEC;
        while (!st->finished && g_get_monotonic_time() < end) {
            g_main_context_iteration(NULL, FALSE);
            g_usleep(1000);
        }
#endif
        st->response = NSModalResponseCancel;
    }
}

#if CR_GTK == 3
/* CR-GTK3-STUB (6.7): the dialogs are GtkFileChooserNative (the desktop's own dialog through the portal when there
   is one, GTK's under X without it). The answer is the same as the GTK 4 one: a single file, or for several files a
   GListModel of GFile, so the code after the nested loop does not differ. */
static void _cr_file_chooser_response_cb(GtkNativeDialog *dialog, gint response, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    if (response == GTK_RESPONSE_ACCEPT) {
        if (st->isOpen && st->isMulti && !st->isFolder) {
            GListStore *store = g_list_store_new(G_TYPE_FILE);
            GSList *files = gtk_file_chooser_get_files(GTK_FILE_CHOOSER(dialog));
            for (GSList *l = files; l; l = l->next) g_list_store_append(store, l->data);
            g_slist_free_full(files, g_object_unref);
            st->multiFiles = G_LIST_MODEL(store);
        } else {
            st->singleFile = gtk_file_chooser_get_file(GTK_FILE_CHOOSER(dialog));
        }
    }
    st->response = (st->singleFile || st->multiFiles) ? NSModalResponseOK : NSModalResponseCancel;
    st->finished = YES;
    gtk_native_dialog_hide(dialog);
    if (st->loop && g_main_loop_is_running(st->loop)) {
        g_main_loop_quit(st->loop);
    }
}
#else
static void _cr_file_dialog_done_cb(GObject *source, GAsyncResult *res, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    GtkFileDialog *dlg = GTK_FILE_DIALOG(source);
    GError *err = NULL;
    st->finished = YES;
    if (st->isOpen) {
        if (st->isFolder) {
            st->singleFile = gtk_file_dialog_select_folder_finish(dlg, res, &err);
        } else if (st->isMulti) {
            st->multiFiles = gtk_file_dialog_open_multiple_finish(dlg, res, &err);
        } else {
            st->singleFile = gtk_file_dialog_open_finish(dlg, res, &err);
        }
    } else {
        st->singleFile = gtk_file_dialog_save_finish(dlg, res, &err);
    }
    if (err) {
        g_error_free(err);
        st->response = NSModalResponseCancel;
    } else if (st->singleFile || st->multiFiles) {
        st->response = NSModalResponseOK;
    } else {
        st->response = NSModalResponseCancel;
    }
    if (st->loop && g_main_loop_is_running(st->loop)) {
        g_main_loop_quit(st->loop);
    }
}
#endif

@implementation NSSavePanel {
@protected
    NSURL *_url;
}

+ (NSSavePanel *)savePanel {
    return [[NSSavePanel alloc] init];
}

- (NSURL *)URL { return _url; }

static BOOL g_fileDialogOpen = NO;

static GtkWindow *_cr_file_dialog_parent(NSWindow *win) {
    if (win) {
        GtkWidget *cw = [win.contentView _peer];
        GtkWidget *r = cw ? _cr_gtk_toplevel(cw) : NULL;
        if (r && GTK_IS_WINDOW(r)) return GTK_WINDOW(r);
    }
    GtkWindow *found = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !found; l = l->next) {
        GtkWindow *w = GTK_WINDOW(l->data);
        if (gtk_window_is_active(w)) found = w;
    }
    _cr_gtk_toplevels_free(tops); /* the windows stay alive, the application holds them */
    return found;
}

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
#if CR_GTK == 4
    GtkFileDialog *dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    if (self.title) gtk_file_dialog_set_title(dlg, [self.title UTF8String]);
    if (self.nameFieldStringValue) gtk_file_dialog_set_initial_name(dlg, [self.nameFieldStringValue UTF8String]);

    _CRFileDialogState st = { g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL, NO, NO, NO, NO, NULL };
    st.cancellable = g_cancellable_new();
    gtk_file_dialog_save(dlg, _cr_file_dialog_parent(parentWindow), st.cancellable, _cr_file_dialog_done_cb, &st);
#else
    GtkFileChooserNative *dlg = gtk_file_chooser_native_new(self.title ? [self.title UTF8String] : NULL,
                                                            _cr_file_dialog_parent(parentWindow),
                                                            GTK_FILE_CHOOSER_ACTION_SAVE, "_Save", "_Cancel");
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dlg), TRUE);
    if (self.nameFieldStringValue) {
        gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dlg), [self.nameFieldStringValue UTF8String]);
    }

    _CRFileDialogState st = { g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL, NO, NO, NO, NO, NULL };
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_file_chooser_response_cb), &st);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
#endif
    _cr_file_dialog_run(&st, dlg);
    g_main_loop_unref(st.loop);
    g_clear_object(&st.cancellable);
    g_object_unref(dlg);
    g_fileDialogOpen = NO;

    if (st.singleFile) {
        gchar *p = g_file_get_path(st.singleFile);
        if (p) {
            _url =[NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
            g_free(p);
        }
        g_object_unref(st.singleFile);
    }
    return st.response;
}

- (NSModalResponse)runModal {
    return [self _runModalForWindow:nil];
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    NSModalResponse resp = [self _runModalForWindow:sheetWindow];
    if (handler) {
        handler(resp);
    }
}

@end

@implementation NSOpenPanel {
    NSMutableArray<NSURL *> *_urls;
}

+ (NSOpenPanel *)openPanel {
    NSOpenPanel *p = [[NSOpenPanel alloc] init];
    p.canChooseFiles = YES;
    p.canChooseDirectories = NO;
    p.allowsMultipleSelection = NO;
    return p;
}

- (NSArray<NSURL *> *)URLs { return _urls ? [_urls copy] : [NSArray array]; }

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
    _urls = [NSMutableArray array];
#if CR_GTK == 4
    GtkFileDialog *dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    if (self.title) gtk_file_dialog_set_title(dlg, [self.title UTF8String]);

    GtkWindow *parent = _cr_file_dialog_parent(parentWindow);
    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        YES, (_canChooseDirectories && !_canChooseFiles), _allowsMultipleSelection, NO, NULL
    };
    st.cancellable = g_cancellable_new();
    if (st.isFolder) {
        gtk_file_dialog_select_folder(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else if (st.isMulti) {
        gtk_file_dialog_open_multiple(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    } else {
        gtk_file_dialog_open(dlg, parent, st.cancellable, _cr_file_dialog_done_cb, &st);
    }
#else
    GtkWindow *parent = _cr_file_dialog_parent(parentWindow);
    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        YES, (_canChooseDirectories && !_canChooseFiles), _allowsMultipleSelection, NO, NULL
    };
    GtkFileChooserNative *dlg = gtk_file_chooser_native_new(self.title ? [self.title UTF8String] : NULL, parent,
                                                            st.isFolder ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER
                                                                        : GTK_FILE_CHOOSER_ACTION_OPEN,
                                                            "_Open", "_Cancel");
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dlg), TRUE);
    if (st.isMulti && !st.isFolder) gtk_file_chooser_set_select_multiple(GTK_FILE_CHOOSER(dlg), TRUE);
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_file_chooser_response_cb), &st);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(dlg));
#endif
    _cr_file_dialog_run(&st, dlg);
    g_main_loop_unref(st.loop);
    g_clear_object(&st.cancellable);
    g_object_unref(dlg);
    g_fileDialogOpen = NO;

    if (st.singleFile) {
        gchar *p = g_file_get_path(st.singleFile);
        if (p) {
            NSURL *u = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
            _url = u;
            [_urls addObject:u];
            g_free(p);
        }
        g_object_unref(st.singleFile);
    } else if (st.multiFiles) {
        guint n = g_list_model_get_n_items(st.multiFiles);
        for (guint i = 0; i < n; i++) {
            GFile *f = G_FILE(g_list_model_get_item(st.multiFiles, i));
            gchar *p = g_file_get_path(f);
            if (p) {
                NSURL *u = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
                if (!_url) _url = u;
                [_urls addObject:u];
                g_free(p);
            }
            g_object_unref(f);
        }
        g_object_unref(st.multiFiles);
    }
    return st.response;
}

- (NSModalResponse)runModal {
    return [self _runModalForWindow:nil];
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    NSModalResponse resp = [self _runModalForWindow:sheetWindow];
    if (handler) {
        handler(resp);
    }
}

@end

@interface NSImage (CRGenericIcons)
+ (NSImage *)_genericFolderIcon;
@end

/* "Show in File Manager": the freedesktop way is org.freedesktop.FileManager1.ShowItems(as uris, s startup_id) on the
   session bus, which shows all the items selected in their folders. Without a session bus, without a file manager which
   offers the service, or when the call fails, the folder is opened with the default handler (the parent folder of the
   first item, the item itself when it is a folder; never the file, that would start the program which plays it). */
static void _cr_workspace_call_done(GObject *conn, GAsyncResult *r, gpointer data) {
    /* the reply block, retained for this callback */
    void (^reply)(BOOL) = (__bridge_transfer void (^)(BOOL))data;
    GVariant *result = g_dbus_connection_call_finish(G_DBUS_CONNECTION(conn), r, NULL);
    if (result) g_variant_unref(result);
    reply(result != NULL);
}

static void _cr_workspace_bus_ready(GObject *source, GAsyncResult *res, gpointer data) {
    (void)source;
    /* {reply block, array of URIs}, retained for this callback */
    NSArray *pair = (__bridge_transfer NSArray *)data;
    void (^reply)(BOOL) = pair[0];
    GDBusConnection *bus = g_bus_get_finish(res, NULL);
    if (!bus) {
        reply(NO);
        return;
    }
    NSArray<NSString *> *list = pair[1];
    gchar **strv = g_new0(gchar *, list.count + 1);
    for (NSUInteger i = 0; i < list.count; i++) strv[i] = g_strdup([list[i] UTF8String]);
    GVariant *params = g_variant_new("(^ass)", strv, "");
    g_strfreev(strv);
    g_dbus_connection_call(bus, "org.freedesktop.FileManager1", "/org/freedesktop/FileManager1",
                           "org.freedesktop.FileManager1", "ShowItems", params, NULL, G_DBUS_CALL_FLAGS_NONE, 2000, NULL,
                           _cr_workspace_call_done, (__bridge_retained void *)[reply copy]);
    g_object_unref(bus);
}

void _CRWorkspaceDBusShowItems(NSArray<NSString *> *uris, void (^reply)(BOOL ok)) {
    g_bus_get(G_BUS_TYPE_SESSION, NULL, _cr_workspace_bus_ready, (__bridge_retained void *)@[ [reply copy], [uris copy] ]);
}

void _CRWorkspaceShowItems(NSArray<NSURL *> *urls, void (^call)(NSArray<NSString *> *uris, void (^reply)(BOOL ok)),
                           void (^open)(NSString *uri)) {
    NSMutableArray<NSString *> *uris = [NSMutableArray array];
    NSString *folder = nil; /* what the fallback opens */
    NSString *other = nil;  /* the first URL which is not a file, when there is no file */
    for (NSURL *url in urls) {
        const char *path = url.isFileURL ? url.path.UTF8String : NULL;
        if (!path) {
            if (!other && url.absoluteString.length > 0) other = url.absoluteString;
            continue;
        }
        gchar *uri = g_filename_to_uri(path, NULL, NULL);
        if (!uri) continue;
        [uris addObject:@(uri)];
        g_free(uri);
        if (!folder) {
            gchar *dir = g_file_test(path, G_FILE_TEST_IS_DIR) ? g_strdup(path) : g_path_get_dirname(path);
            gchar *dirUri = g_filename_to_uri(dir, NULL, NULL);
            if (dirUri) folder = @(dirUri);
            g_free(dirUri);
            g_free(dir);
        }
    }
    if (!open) {
        open = ^(NSString *uri) { _cr_gtk_open_uri(NULL, [uri UTF8String]); };
    }
    if (uris.count == 0) {
        if (other) open(other);
        return;
    }
    if (!call) call = ^(NSArray<NSString *> *list, void (^reply)(BOOL)) { _CRWorkspaceDBusShowItems(list, reply); };
    void (^fallback)(NSString *) = [open copy];
    NSString *target = folder;
    call(uris, ^(BOOL ok) {
        if (!ok && target) fallback(target);
    });
}

@implementation NSWorkspace

+ (NSWorkspace *)sharedWorkspace {
    static NSWorkspace *shared = nil;
    if (!shared) shared = [[NSWorkspace alloc] init];
    return shared;
}

- (BOOL)openURL:(NSURL *)url {
    if (!url || !url.absoluteString) return NO;
    _cr_gtk_open_uri(NULL, [url.absoluteString UTF8String]);
    return YES;
}

- (NSImage *)iconForFileType:(NSString *)fileType {
    if (!fileType || [fileType isEqualToString:@"public.folder"] || [fileType isEqualToString:@"fldr"]) {
        return [NSImage _genericFolderIcon];
    }
    return [NSImage imageWithSystemSymbolName:fileType accessibilityDescription:nil]
        ?: [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
}

- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs {
    _CRWorkspaceShowItems(fileURLs, nil, nil);
}

- (void)recycleURLs:(NSArray<NSURL *> *)URLs
  completionHandler:(void (^)(NSDictionary<NSURL *, NSURL *> *newURLs, NSError *error))handler {
    for (NSURL *u in URLs) {
        if (u.path) [[NSFileManager defaultManager] removeItemAtPath:u.path error:NULL];
    }
    if (handler) handler(@{}, nil);
}

@end

/* --- NSColorPanel (GTK4 GtkColorDialog) --- */

#if CR_GTK == 3
/* CR-GTK3-STUB (6.7): a GtkColorChooserDialog, shown at once; the answer comes with "response" */
static void _cr_color_panel_response_cb(GtkDialog *dialog, gint response, gpointer user_data) {
    NSColorPanel *panel = (__bridge NSColorPanel *)user_data;
    if (response == GTK_RESPONSE_OK) {
        GdkRGBA rgba;
        gtk_color_chooser_get_rgba(GTK_COLOR_CHOOSER(dialog), &rgba);
        panel.color = [NSColor colorWithRed:rgba.red green:rgba.green blue:rgba.blue alpha:rgba.alpha];
        id target = panel.target;
        SEL act = panel.action;
        if (target && act) {
            IMP imp = class_getMethodImplementation(object_getClass(target), act);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, panel);
        }
    }
    gtk_widget_destroy(GTK_WIDGET(dialog));
}
#else
static void _cr_color_panel_chosen_cb(GObject *src, GAsyncResult *res, gpointer user_data) {
    NSColorPanel *panel = (__bridge NSColorPanel *)user_data;
    GdkRGBA *rgba = gtk_color_dialog_choose_rgba_finish(GTK_COLOR_DIALOG(src), res, NULL);
    if (rgba) {
        panel.color = [NSColor colorWithRed:rgba->red green:rgba->green blue:rgba->blue alpha:rgba->alpha];
        gdk_rgba_free(rgba);
        id target = panel.target;
        SEL act = panel.action;
        if (target && act) {
            IMP imp = class_getMethodImplementation(object_getClass(target), act);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, panel);
        }
    }
}
#endif

@implementation NSColorPanel

+ (NSColorPanel *)sharedColorPanel {
    static NSColorPanel *shared = nil;
    if (!shared) {
        shared = [[NSColorPanel alloc] initWithContentRect:NSMakeRect(0, 0, 240, 240)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
        shared.color = [NSColor whiteColor];
        shared.showsAlpha = YES;
    }
    return shared;
}

- (void)orderFront:(id)sender {
    (void)sender;
#if CR_GTK == 4
    GtkColorDialog *dlg = gtk_color_dialog_new();
    gtk_color_dialog_set_with_alpha(dlg, _showsAlpha ? TRUE : FALSE);
    GdkRGBA initial = {
        (float)(_color ? _color.redComponent : 1.0),
        (float)(_color ? _color.greenComponent : 1.0),
        (float)(_color ? _color.blueComponent : 1.0),
        (float)(_color ? _color.alphaComponent : 1.0)
    };
    gtk_color_dialog_choose_rgba(dlg, NULL, &initial, NULL, _cr_color_panel_chosen_cb, (__bridge void *)self);
    g_object_unref(dlg);
#else
    GtkWidget *dlg = gtk_color_chooser_dialog_new(NULL, NULL);
    gtk_color_chooser_set_use_alpha(GTK_COLOR_CHOOSER(dlg), _showsAlpha ? TRUE : FALSE);
    GdkRGBA initial = {
        (float)(_color ? _color.redComponent : 1.0),
        (float)(_color ? _color.greenComponent : 1.0),
        (float)(_color ? _color.blueComponent : 1.0),
        (float)(_color ? _color.alphaComponent : 1.0)
    };
    gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(dlg), &initial);
    g_signal_connect(dlg, "response", G_CALLBACK(_cr_color_panel_response_cb), (__bridge void *)self);
    gtk_window_present(GTK_WINDOW(dlg));
#endif
}

@end
