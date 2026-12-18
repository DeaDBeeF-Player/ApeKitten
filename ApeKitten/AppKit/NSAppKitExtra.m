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

/* the private start of the GDK drag of a view (NSView.m) */
@interface NSView (CRDndStart)
- (void)_startGdkDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                          items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event;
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

- (GtkWidget *)_createGtkWidget {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_widget_set_valign(box, GTK_ALIGN_CENTER);
    return box;
}

- (void)addSubview:(NSView *)view {
    if (!view || !_gtkWidget) return;
    [view _setSuperview:self];
    GtkWidget *w = [view _gtkWidget];
    if (w) _cr_gtk_box_append(_gtkWidget, w);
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
        gtk_widget_set_valign(_gtkWidget, GTK_ALIGN_FILL);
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

- (GtkWidget *)_createGtkWidget {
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
    GtkWidget *w = [field _gtkWidget];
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
                    GtkWidget *cw = [cellView _gtkWidget];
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
                    GtkWidget *ew = [tf _gtkWidget];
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
    GtkWidget *w = view ? [view _gtkWidget] : NULL;
    if (!w || !_listBox) return -1;
    GtkWidget *row = gtk_widget_get_ancestor(w, GTK_TYPE_LIST_BOX_ROW);
    if (!row || gtk_widget_get_ancestor(row, GTK_TYPE_LIST_BOX) != _listBox) return -1;
    return (NSInteger)gtk_list_box_row_get_index(GTK_LIST_BOX_ROW(row));
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    if (!_listBox || !_gtkWidget) return -1;
    double dstX, dstY;
    if (!_cr_gtk_translate_point(_gtkWidget, _listBox, point.x, point.y, &dstX, &dstY)) return -1;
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
    if (!adj || !_cr_gtk_bounds(GTK_WIDGET(r), _gtkWidget, &b)) return;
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
    if (!_listBox || !_gtkWidget || !gtk_widget_get_mapped(_listBox)) return NO;
    NSPoint tp = [self convertPoint:wp fromView:nil];
    double dx, dy;
    if (!_cr_gtk_translate_point(_gtkWidget, _listBox, tp.x, tp.y, &dx, &dy)) return NO;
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
        if (row && _cr_gtk_bounds(GTK_WIDGET(row), _gtkWidget, &b)) {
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
        [self _startGdkDragForSession:session source:self items:@[] event:nil];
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
        GtkWidget *w = [field _gtkWidget];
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
            content = cell ? [cell _gtkWidget] : NULL;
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
                GtkWidget *cw = cell ? [cell _gtkWidget] : NULL;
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

/* --- NSPopUpButton (GTK4 GtkDropDown) --- */

@interface NSPopUpButton ()
- (BOOL)_changingFromCode;
@end

static void _cr_dropdown_selected_cb(GObject *obj, GParamSpec *pspec, gpointer user_data) {
    (void)obj; (void)pspec;
    NSPopUpButton *pb = (__bridge NSPopUpButton *)user_data;
    /* AppKit sends the action only for a choice made by the user, not for changes made from code */
    if ([pb _changingFromCode]) return;
    id target = pb.target;
    SEL act = pb.action;
    if (target && act) {
        IMP imp = class_getMethodImplementation(object_getClass(target), act);
        if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, pb);
    }
}

@implementation NSPopUpButton {
#if CR_GTK == 4
    GtkStringList *_stringList;
#endif
    NSMutableArray<NSString *> *_titles;
    int _codeChangeDepth; /* > 0 while items or the selection are changed by the program */
}

- (BOOL)_changingFromCode { return _codeChangeDepth > 0; }

#if CR_GTK == 4
static void _cr_dropdown_btn_setup(GtkSignalListItemFactory *f, GtkListItem *item, gpointer ud) {
    (void)f; (void)ud;
    GtkWidget *lbl = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
    gtk_label_set_ellipsize(GTK_LABEL(lbl), PANGO_ELLIPSIZE_END);
    gtk_widget_set_hexpand(lbl, TRUE);
    gtk_list_item_set_child(item, lbl);
}

static void _cr_dropdown_list_setup(GtkSignalListItemFactory *f, GtkListItem *item, gpointer ud) {
    (void)f; (void)ud;
    GtkWidget *lbl = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
    gtk_list_item_set_child(item, lbl);
}

static void _cr_dropdown_item_bind(GtkSignalListItemFactory *f, GtkListItem *item, gpointer ud) {
    (void)f; (void)ud;
    GtkWidget *lbl = gtk_list_item_get_child(item);
    GtkStringObject *so = GTK_STRING_OBJECT(gtk_list_item_get_item(item));
    if (GTK_IS_LABEL(lbl) && so) {
        gtk_label_set_text(GTK_LABEL(lbl), gtk_string_object_get_string(so));
    }
}

- (GtkWidget *)_createGtkWidget {
    _stringList = gtk_string_list_new(NULL);
    GtkWidget *dd = gtk_drop_down_new(G_LIST_MODEL(_stringList), NULL);
    GtkListItemFactory *btnFactory = gtk_signal_list_item_factory_new();
    g_signal_connect(btnFactory, "setup", G_CALLBACK(_cr_dropdown_btn_setup), NULL);
    g_signal_connect(btnFactory, "bind", G_CALLBACK(_cr_dropdown_item_bind), NULL);
    gtk_drop_down_set_factory(GTK_DROP_DOWN(dd), btnFactory);
    g_object_unref(btnFactory);
    GtkListItemFactory *listFactory = gtk_signal_list_item_factory_new();
    g_signal_connect(listFactory, "setup", G_CALLBACK(_cr_dropdown_list_setup), NULL);
    g_signal_connect(listFactory, "bind", G_CALLBACK(_cr_dropdown_item_bind), NULL);
    gtk_drop_down_set_list_factory(GTK_DROP_DOWN(dd), listFactory);
    g_object_unref(listFactory);
    g_signal_connect(dd, "notify::selected", G_CALLBACK(_cr_dropdown_selected_cb), (__bridge void *)self);
    return dd;
}
#else
/* GTK 3: the popup button is a GtkComboBoxText (its list is a GtkMenu, opened by click or keys, closed by Escape
   or a choice; it sizes itself to the longest item). The solver gets its baseline from _cr_popup_list_baseline
   (_cr_gtk.h), as the combo box reports none. The user's choice sends "changed", which sends the action; changes
   made by the program do not (_codeChangeDepth). */
static void _cr_combo_changed_cb(GtkComboBox *combo, gpointer user_data) {
    (void)combo;
    _cr_dropdown_selected_cb(NULL, NULL, user_data);
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *combo = gtk_combo_box_text_new();
    g_signal_connect(combo, "changed", G_CALLBACK(_cr_combo_changed_cb), (__bridge void *)self);
    return combo;
}
#endif

- (instancetype)initWithFrame:(NSRect)frameRect {
    return [self initWithFrame:frameRect pullsDown:NO];
}

- (instancetype)initWithFrame:(NSRect)buttonFrame pullsDown:(BOOL)flag {
    self = [super initWithFrame:buttonFrame];
    if (self) {
        _pullsDown = flag;
        _titles = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSMenuItem *> *)itemArray {
    NSMutableArray<NSMenuItem *> *arr = [NSMutableArray arrayWithCapacity:_titles.count];
    for (NSString *t in _titles) {
        [arr addObject:[[NSMenuItem alloc] initWithTitle:t action:NULL keyEquivalent:@""]];
    }
    return arr;
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _titles.count) return nil;
    return [[NSMenuItem alloc] initWithTitle:_titles[(NSUInteger)index] action:NULL keyEquivalent:@""];
}

- (void)selectItemWithTitle:(NSString *)title {
    if (!title) return;
    for (NSUInteger i = 0; i < _titles.count; i++) {
        if ([_titles[i] isEqualToString:title]) {
            [self selectItemAtIndex:(NSInteger)i];
            return;
        }
    }
}

- (NSInteger)numberOfItems { return (NSInteger)_titles.count; }

- (NSInteger)indexOfSelectedItem {
    if (!_gtkWidget || _titles.count == 0) return -1;
#if CR_GTK == 4
    guint idx = gtk_drop_down_get_selected(GTK_DROP_DOWN(_gtkWidget));
    return idx == GTK_INVALID_LIST_POSITION ? -1 : (NSInteger)idx;
#else
    return (NSInteger)gtk_combo_box_get_active(GTK_COMBO_BOX(_gtkWidget)); /* -1 for none */
#endif
}

- (NSString *)titleOfSelectedItem {
    NSInteger idx = [self indexOfSelectedItem];
    if (idx < 0 || (NSUInteger)idx >= _titles.count) return nil;
    return _titles[(NSUInteger)idx];
}

- (NSMenuItem *)selectedItem {
    return [self itemAtIndex:[self indexOfSelectedItem]];
}

- (void)addItemWithTitle:(NSString *)title {
    NSString *t = title ? [title copy] : @"";
    [_titles addObject:t];
    _codeChangeDepth++;
#if CR_GTK == 4
    if (_stringList) gtk_string_list_append(_stringList, [t UTF8String]);
#else
    if (_gtkWidget) {
        gtk_combo_box_text_append_text(GTK_COMBO_BOX_TEXT(_gtkWidget), [t UTF8String]);
        /* a GtkDropDown selects its first item by itself, a combo box does not */
        if (_titles.count == 1) gtk_combo_box_set_active(GTK_COMBO_BOX(_gtkWidget), 0);
    }
#endif
    _codeChangeDepth--;
}

- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles {
    for (NSString *t in itemTitles) {
        [self addItemWithTitle:t];
    }
}

- (void)removeAllItems {
    NSUInteger n = _titles.count;
    [_titles removeAllObjects];
#if CR_GTK == 4
    if (_stringList && n > 0) {
        _codeChangeDepth++;
        gtk_string_list_splice(_stringList, 0, (guint)n, NULL);
        _codeChangeDepth--;
    }
#else
    if (_gtkWidget && n > 0) {
        _codeChangeDepth++;
        gtk_combo_box_text_remove_all(GTK_COMBO_BOX_TEXT(_gtkWidget));
        _codeChangeDepth--;
    }
#endif
}

- (void)selectItemAtIndex:(NSInteger)index {
    if (_gtkWidget && index >= 0 && (NSUInteger)index < _titles.count) {
        _codeChangeDepth++;
#if CR_GTK == 4
        gtk_drop_down_set_selected(GTK_DROP_DOWN(_gtkWidget), (guint)index);
#else
        gtk_combo_box_set_active(GTK_COMBO_BOX(_gtkWidget), (gint)index);
#endif
        _codeChangeDepth--;
    }
}

@end

/* --- NSTabView & NSTabViewItem (GTK4 GtkNotebook) --- */

@implementation NSTabViewItem

- (instancetype)initWithIdentifier:(NSString *)identifier {
    self = [super init];
    if (self) {
        _identifier = identifier ? [identifier copy] : @"";
        _label = @"";
    }
    return self;
}

@end

@implementation NSTabView {
    NSMutableArray<NSTabViewItem *> *_items;
}

- (GtkWidget *)_createGtkWidget {
    return gtk_notebook_new();
}

/* After a page change the whole notebook has to be repainted. Seen in Preferences > GUI/Misc: going from the Player
   page to the Playlist page left the top of a label of the Player page (a few pixels, in the gap between two controls
   of the new page) on screen until the window was resized. GTK repaints only the region that changed between the two
   frames, and that region missed the area where the old page had painted, although the old page was gone. Queueing a
   draw does not widen it, but a change of the notebook's opacity makes GTK repaint all of it, so the opacity is
   lowered by one percent for two frames (not visible) and then restored. */
static gboolean _cr_tab_view_repaint_tick(GtkWidget *widget, GdkFrameClock *clock, gpointer userData) {
    (void)clock; (void)userData;
    int frame = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(widget), "cr-tab-repaint-frame"));
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-frame", GINT_TO_POINTER(frame + 1));
    if (frame < 2) {
        gtk_widget_set_opacity(widget, 0.99);
        return G_SOURCE_CONTINUE;
    }
    gtk_widget_set_opacity(widget, 1.0);
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-tick", GUINT_TO_POINTER(0));
    return G_SOURCE_REMOVE;
}

static void _cr_tab_view_page_switched(GtkNotebook *notebook, GtkWidget *page, guint pageNum, gpointer userData) {
    (void)page; (void)pageNum; (void)userData;
    GtkWidget *widget = GTK_WIDGET(notebook);
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-frame", GINT_TO_POINTER(0));
    if (g_object_get_data(G_OBJECT(widget), "cr-tab-repaint-tick")) return; /* one is running, it starts over */
    guint tick = gtk_widget_add_tick_callback(widget, _cr_tab_view_repaint_tick, NULL, NULL);
    g_object_set_data(G_OBJECT(widget), "cr-tab-repaint-tick", GUINT_TO_POINTER(tick));
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = [NSMutableArray array];
        if (_gtkWidget) {
            g_signal_connect_after(_gtkWidget, "switch-page", G_CALLBACK(_cr_tab_view_page_switched), NULL);
        }
    }
    return self;
}

- (NSArray<NSTabViewItem *> *)tabViewItems { return [_items copy]; }
- (void)setTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    while (_items.count > 0) {
        [self removeTabViewItem:_items.lastObject];
    }
    for (NSTabViewItem *item in tabViewItems) {
        [self addTabViewItem:item];
    }
}
- (NSInteger)numberOfTabViewItems { return (NSInteger)_items.count; }

- (NSTabViewItem *)selectedTabViewItem {
    if (!_gtkWidget || _items.count == 0) return nil;
    gint idx = gtk_notebook_get_current_page(GTK_NOTEBOOK(_gtkWidget));
    if (idx < 0 || (NSUInteger)idx >= _items.count) return nil;
    return _items[(NSUInteger)idx];
}

- (void)addTabViewItem:(NSTabViewItem *)tabViewItem {
    if (!tabViewItem) return;
    [_items addObject:tabViewItem];
    if (tabViewItem.view) {
        [tabViewItem.view _setSuperview:self];
    }
    if (_gtkWidget) {
        GtkWidget *page = tabViewItem.view ? [tabViewItem.view _gtkWidget] : gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
        GtkWidget *lbl = gtk_label_new(tabViewItem.label ? [tabViewItem.label UTF8String] : "");
        _cr_gtk_show_new(page); /* GTK 3 does not switch to a page which is not shown */
        _cr_gtk_show_new(lbl);
        gtk_notebook_append_page(GTK_NOTEBOOK(_gtkWidget), page, lbl);
    }
}

- (void)insertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(NSInteger)index {
    if (!tabViewItem) return;
    if (index < 0 || (NSUInteger)index >= _items.count) {
        [self addTabViewItem:tabViewItem];
        return;
    }
    [_items insertObject:tabViewItem atIndex:(NSUInteger)index];
    if (tabViewItem.view) {
        [tabViewItem.view _setSuperview:self];
    }
    if (_gtkWidget) {
        GtkWidget *page = tabViewItem.view ? [tabViewItem.view _gtkWidget] : gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
        GtkWidget *lbl = gtk_label_new(tabViewItem.label ? [tabViewItem.label UTF8String] : "");
        _cr_gtk_show_new(page);
        _cr_gtk_show_new(lbl);
        gtk_notebook_insert_page(GTK_NOTEBOOK(_gtkWidget), page, lbl, (gint)index);
    }
}

- (void)selectTabViewItemAtIndex:(NSInteger)index {
    if (_gtkWidget && index >= 0 && (NSUInteger)index < _items.count) {
        gtk_notebook_set_current_page(GTK_NOTEBOOK(_gtkWidget), (gint)index);
    }
}

- (void)selectTabViewItem:(NSTabViewItem *)tabViewItem {
    NSInteger idx = [self indexOfTabViewItem:tabViewItem];
    if (idx != NSNotFound) {
        [self selectTabViewItemAtIndex:idx];
    }
}

- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)tabViewItem {
    if (!tabViewItem) return NSNotFound;
    NSUInteger idx = [_items indexOfObject:tabViewItem];
    return idx == (NSUInteger)NSNotFound ? NSNotFound : (NSInteger)idx;
}

- (void)removeTabViewItem:(NSTabViewItem *)tabViewItem {
    NSInteger idx = [self indexOfTabViewItem:tabViewItem];
    if (idx == NSNotFound) return;
    [_items removeObjectAtIndex:(NSUInteger)idx];
    if (tabViewItem.view && tabViewItem.view.superview == self) {
        [tabViewItem.view _setSuperview:nil];
    }
    if (_gtkWidget) {
        gtk_notebook_remove_page(GTK_NOTEBOOK(_gtkWidget), (gint)idx);
    }
}

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit == self) {
        NSView *pageView = self.selectedTabViewItem.view;
        if (pageView) {
            NSPoint local = [self convertPoint:point fromView:self.superview];
            NSView *pageHit = [pageView hitTest:local];
            if (pageHit) return pageHit;
        }
    }
    return hit;
}

@end

/* --- NSSegmentedControl (GTK4 linked GtkBox of GtkToggleButton) --- */

/* Creates a GdkTexture-backed GtkImage from an NSImage (cairo ARGB32 surface), or NULL. */
GtkWidget *_cr_image_widget_for_nsimage(NSImage *image, int pixelSize) {
    if (!image) return NULL;
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!surf || cairo_surface_get_type(surf) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    const unsigned char *data = cairo_image_surface_get_data(surf);
    if (w <= 0 || h <= 0 || !data) return NULL;
    GBytes *bytes = g_bytes_new(data, (gsize)stride * (gsize)h);
    /* Without a size of its own the picture is shown at the size of the NSImage in points (a 16 pt picture with 32
       pixels of data is 16 wide); GTK 3 needs that told, GTK 4 ignores the argument */
    int fitSize = pixelSize;
    if (fitSize <= 0) {
        NSSize points = image.size;
        double longer = points.width > points.height ? points.width : points.height;
        fitSize = longer >= 1.0 ? (int)(longer + 0.5) : 0;
    }
    GtkWidget *img = _cr_gtk_image_new_from_bgra(bytes, w, h, (gsize)stride, fitSize);
    g_bytes_unref(bytes);
    if (pixelSize > 0) gtk_image_set_pixel_size(GTK_IMAGE(img), pixelSize);
    return img;
}

/* Like the above, but trimmed to the visible part of the picture and scaled to `size` points on its longer side:
   toolbar pictures come with transparent padding, and the program expects the glyph itself to be about 20 pt */
GtkWidget *_cr_trimmed_image_widget_for_nsimage(NSImage *image, int size, NSColor *tint) {
    if (!image) return NULL;
    if (!tint && image.isTemplate) tint = [NSColor labelColor]; /* a template takes the text colour of the theme */
    cairo_surface_t *surf = (cairo_surface_t *)[image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!surf || cairo_surface_get_type(surf) != CAIRO_SURFACE_TYPE_IMAGE) return NULL;
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf);
    int h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    const unsigned char *data = cairo_image_surface_get_data(surf);
    if (w <= 0 || h <= 0 || !data) return NULL;
    int x0 = w, y0 = h, x1 = -1, y1 = -1;
    for (int y = 0; y < h; y++) {
        const unsigned char *row = data + (size_t)y * stride;
        for (int x = 0; x < w; x++) {
            if (row[x * 4 + 3] > 8) {
                if (x < x0) x0 = x;
                if (x > x1) x1 = x;
                if (y < y0) y0 = y;
                if (y > y1) y1 = y;
            }
        }
    }
    if (x1 < x0 || y1 < y0) return _cr_image_widget_for_nsimage(image, size);
    int cw = x1 - x0 + 1, ch = y1 - y0 + 1;
    GBytes *bytes = g_bytes_new(data + (size_t)y0 * stride + (size_t)x0 * 4, (gsize)stride * (gsize)ch - (size_t)x0 * 4);
    if (tint) {
        /* The pictures are templates (one colour, alpha is the shape): repaint them in the colour, premultiplied */
        gsize len = 0;
        const unsigned char *src = g_bytes_get_data(bytes, &len);
        unsigned char *copy = g_malloc(len);
        memcpy(copy, src, len);
        CGFloat tr = 0, tg = 0, tb = 0, ta = 1;
        [tint getRed:&tr green:&tg blue:&tb alpha:&ta];
        for (int y = 0; y < ch; y++) {
            unsigned char *row = copy + (size_t)y * stride;
            for (int x = 0; x < cw; x++) {
                unsigned char *p = row + x * 4;
                double a = p[3] / 255.0;
                p[0] = (unsigned char)(tb * a * 255.0 + 0.5);
                p[1] = (unsigned char)(tg * a * 255.0 + 0.5);
                p[2] = (unsigned char)(tr * a * 255.0 + 0.5);
            }
        }
        g_bytes_unref(bytes);
        bytes = g_bytes_new_take(copy, len);
    }
    GtkWidget *img = _cr_gtk_image_new_from_bgra(bytes, cw, ch, (gsize)stride, size);
    g_bytes_unref(bytes);
    /* The paintable is as wide as it is tall at most: a size request that keeps the longer side at `size` */
    int longer = cw > ch ? cw : ch;
    gtk_widget_set_size_request(img, cw * size / longer, size); /* the same height for all: labels line up */
    gtk_widget_set_halign(img, GTK_ALIGN_CENTER);
    return img;
}

static void _cr_segment_clicked_cb(GtkWidget *button, gpointer user_data);

static void _cr_seg_release_image(gpointer p) { if (p) (void)CFBridgingRelease(p); }

#if CR_GTK == 3
/* GTK 3 toggle buttons have no group (_cr_gtk_toggle_set_group does nothing there): a control which selects one
   segment turns the others off itself. Used with _cr_gtk_foreach_child; `keep` is the segment which stays on. */
static void _cr_segment_deactivate_cb(GtkWidget *button, gpointer keep) {
    if (button != keep && GTK_IS_TOGGLE_BUTTON(button) && gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(button))) {
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(button), FALSE); /* sends "toggled", not "clicked" */
    }
}
#endif

@implementation NSSegmentedControl {
    NSInteger _segmentCount;
    NSInteger _selectedSegment;
    NSMutableArray<NSString *> *_labels;
    NSMutableArray<NSNumber *> *_widths;
    BOOL _updatingFromCode;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    _cr_gtk_add_class(box, "linked");
    _cr_gtk_add_class(box, "cr-segmented");
    return box;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _labels = [NSMutableArray array];
        _widths = [NSMutableArray array];
        _selectedSegment = -1;
    }
    return self;
}

/* The button for a segment, or NULL */
- (GtkWidget *)_buttonForSegment:(NSInteger)segment {
    if (!_gtkWidget || segment < 0 || segment >= _segmentCount) return NULL;
    GtkWidget *c = _cr_gtk_first_child(_gtkWidget);
    for (NSInteger i = 0; c && i < segment; i++) c = _cr_gtk_next_sibling(c);
    return c;
}

- (void)_segmentClicked:(NSInteger)index {
    if (_updatingFromCode) return;
    if (self.trackingMode == NSSegmentSwitchTrackingMomentary) {
        /* No persistent state: pop the button back out, but report the segment that was pressed */
        _selectedSegment = index;
        GtkWidget *b = [self _buttonForSegment:index];
        if (b && GTK_IS_TOGGLE_BUTTON(b) && gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(b))) {
            _updatingFromCode = YES;
            gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(b), FALSE);
            _updatingFromCode = NO;
        }
    } else {
        _selectedSegment = index;
#if CR_GTK == 3
        if (self.trackingMode == NSSegmentSwitchTrackingSelectOne) {
            GtkWidget *b = [self _buttonForSegment:index];
            /* the chosen segment stays on, also when it was on before (a group of GTK 4 does that) */
            if (b && GTK_IS_TOGGLE_BUTTON(b) && !gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(b))) {
                gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(b), TRUE);
            }
            _cr_gtk_foreach_child(_gtkWidget, _cr_segment_deactivate_cb, b);
        }
#endif
    }
    [self sendAction:self.action to:self.target];
}

- (NSInteger)segmentCount { return _segmentCount; }
- (void)setSegmentCount:(NSInteger)segmentCount {
    _segmentCount = segmentCount > 0 ? segmentCount : 0;
    [_labels removeAllObjects];
    [_widths removeAllObjects];
    if (_gtkWidget) {
        GtkWidget *c;
        while ((c = _cr_gtk_first_child(_gtkWidget)) != NULL) {
            _cr_gtk_box_remove(_gtkWidget, c);
        }
        GtkWidget *firstGroup = NULL;
        BOOL grouped = (self.trackingMode == NSSegmentSwitchTrackingSelectOne);
        for (NSInteger i = 0; i < _segmentCount; i++) {
            [_labels addObject:@""];
            [_widths addObject:@0];
            GtkWidget *tb = gtk_toggle_button_new_with_label("");
            if (grouped) {
                if (firstGroup) {
                    _cr_gtk_toggle_set_group(tb, firstGroup);
                } else {
                    firstGroup = tb;
                }
            }
            g_object_set_data(G_OBJECT(tb), "cr-segment", GINT_TO_POINTER((int)i + 1));
            g_signal_connect(tb, "clicked", G_CALLBACK(_cr_segment_clicked_cb), (__bridge void *)self);
            _cr_gtk_box_append(_gtkWidget, tb);
        }
        _CRViewApplyFocusPolicy(self, _gtkWidget);
    }
}

- (void)setLabel:(NSString *)label forSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _labels.count) return;
    _labels[(NSUInteger)segment] = label ? [label copy] : @"";
    if (_gtkWidget) {
        GtkWidget *c = _cr_gtk_first_child(_gtkWidget);
        for (NSInteger i = 0; c && i < segment; i++) c = _cr_gtk_next_sibling(c);
        if (c && GTK_IS_BUTTON(c)) {
            gtk_button_set_label(GTK_BUTTON(c), label ? [label UTF8String] : "");
        }
    }
}

- (NSString *)labelForSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _labels.count) return @"";
    return _labels[(NSUInteger)segment];
}

- (NSInteger)selectedSegment { return _selectedSegment; }
- (void)setSelectedSegment:(NSInteger)selectedSegment {
    _selectedSegment = selectedSegment;
    if (_gtkWidget && selectedSegment >= 0 && selectedSegment < _segmentCount) {
        GtkWidget *c = [self _buttonForSegment:selectedSegment];
        if (c && GTK_IS_TOGGLE_BUTTON(c)) {
            _updatingFromCode = YES;
#if CR_GTK == 3
            if (self.trackingMode == NSSegmentSwitchTrackingSelectOne) {
                _cr_gtk_foreach_child(_gtkWidget, _cr_segment_deactivate_cb, c);
            }
#endif
            gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(c), TRUE);
            _updatingFromCode = NO;
        }
    }
}

+ (instancetype)segmentedControlWithImages:(NSArray<NSImage *> *)images
                              trackingMode:(NSUInteger)trackingMode
                                    target:(id)target
                                    action:(SEL)action {
    NSSegmentedControl *sc = [[self alloc] initWithFrame:NSZeroRect];
    sc.trackingMode = trackingMode;
    sc.segmentCount = (NSInteger)images.count;
    sc.target = target;
    sc.action = action;
    for (NSUInteger i = 0; i < images.count; i++) {
        [sc setImage:images[i] forSegment:(NSInteger)i];
    }
    return sc;
}

+ (instancetype)segmentedControlWithLabels:(NSArray<NSString *> *)labels
                              trackingMode:(NSUInteger)trackingMode
                                    target:(id)target
                                    action:(SEL)action {
    NSSegmentedControl *sc = [[self alloc] initWithFrame:NSZeroRect];
    sc.trackingMode = trackingMode;
    sc.segmentCount = (NSInteger)labels.count;
    sc.target = target;
    sc.action = action;
    for (NSUInteger i = 0; i < labels.count; i++) {
        [sc setLabel:labels[i] forSegment:(NSInteger)i];
    }
    return sc;
}

- (void)setWidth:(CGFloat)width forSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _widths.count) return;
    _widths[(NSUInteger)segment] = @(width);
    GtkWidget *b = [self _buttonForSegment:segment];
    if (b) {
        /* A width of 0 means automatic */
        gtk_widget_set_size_request(b, width > 0.0 ? (int)width : -1, -1);
    }
}

- (CGFloat)widthForSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _widths.count) return 0.0;
    return (CGFloat)_widths[(NSUInteger)segment].doubleValue;
}

- (NSInteger)indexOfSelectedItem {
    return _selectedSegment;
}

- (void)setImageScaling:(NSUInteger)scaling forSegment:(NSInteger)segment {
    (void)scaling;
    (void)segment;
}

- (void)setToolTip:(NSString *)toolTip forSegment:(NSInteger)segment {
    GtkWidget *b = [self _buttonForSegment:segment];
    if (b) {
        gtk_widget_set_tooltip_text(b, toolTip ? [toolTip UTF8String] : NULL);
    }
}

- (void)setImage:(NSImage *)image forSegment:(NSInteger)segment {
    GtkWidget *b = [self _buttonForSegment:segment];
    if (!b || !GTK_IS_BUTTON(b)) return;
    GtkWidget *img = _cr_image_widget_for_nsimage(image, 16);
    /* kept to build the picture again after a theme change (a widget holds a copy of the pixels) */
    g_object_set_data_full(G_OBJECT(b), "cr-seg-image", image ? (void *)CFBridgingRetain(image) : NULL,
                           image ? _cr_seg_release_image : NULL);
    if (image && !g_object_get_data(G_OBJECT(_gtkWidget), "cr-theme-observer")) {
        g_object_set_data(G_OBJECT(_gtkWidget), "cr-theme-observer", GINT_TO_POINTER(1));
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_themeChanged)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
    if (img) {
        _cr_gtk_set_child(b, img);
    } else {
        /* no image: fall back to the label */
        NSString *label = (segment >= 0 && (NSUInteger)segment < _labels.count) ? _labels[(NSUInteger)segment] : @"";
        gtk_button_set_label(GTK_BUTTON(b), [label UTF8String]);
    }
}

- (void)_themeChanged {
    for (NSInteger i = 0; i < _segmentCount; i++) {
        GtkWidget *b = [self _buttonForSegment:i];
        NSImage *image = b ? (__bridge NSImage *)g_object_get_data(G_OBJECT(b), "cr-seg-image") : nil;
        if (!image || !GTK_IS_BUTTON(b)) continue;
        GtkWidget *img = _cr_image_widget_for_nsimage(image, 16);
        if (img) _cr_gtk_set_child(b, img);
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_gtkWidget) {
        _CRDisconnectWidgetTreeSignals(_gtkWidget, (__bridge void *)self);
    }
}

- (void)setEnabled:(BOOL)flag forSegment:(NSInteger)segment {
    GtkWidget *b = [self _buttonForSegment:segment];
    if (b) {
        gtk_widget_set_sensitive(b, flag ? TRUE : FALSE);
    }
}

@end

static void _cr_segment_clicked_cb(GtkWidget *button, gpointer user_data) {
    NSSegmentedControl *sc = (__bridge NSSegmentedControl *)user_data;
    int tag = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button), "cr-segment"));
    if (tag > 0) {
        [sc _segmentClicked:tag - 1];
    }
}

/* --- NSSearchField (GTK4 GtkSearchEntry) --- */

@interface NSSearchField (CRSignals)
- (void)_searchTextChanged;
- (void)_searchDelayElapsed;
- (void)_sendSearchAction;
@end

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

@implementation NSSearchField {
    BOOL _settingText;  /* the program is setting the text, which sends nothing */
    BOOL _searchPending; /* the user changed the text and the action has not been sent */
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        // Like AppKit, a search field uses a search field cell (apps access its cancel/search button cells)
        self.cell = [[NSSearchFieldCell alloc] init];
        self.placeholderString = @"Search";
    }
    return self;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *entry = gtk_search_entry_new();
    g_signal_connect(entry, "changed", G_CALLBACK(_cr_search_changed_cb), (__bridge void *)self);
    g_signal_connect(entry, "search-changed", G_CALLBACK(_cr_search_delayed_cb), (__bridge void *)self);
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_search_activate_cb), (__bridge void *)self);
    return entry;
}

/* a GtkSearchEntry is not a GtkEntry: its placeholder is a property of its own */
- (NSString *)placeholderString {
    if (!_gtkWidget) return nil;
    char *text = NULL;
    g_object_get(_gtkWidget, "placeholder-text", &text, NULL);
    NSString *result = text ? [NSString stringWithUTF8String:text] : nil;
    g_free(text);
    return result;
}

- (void)setPlaceholderString:(NSString *)placeholderString {
    if (_gtkWidget) {
        g_object_set(_gtkWidget, "placeholder-text", placeholderString ? [placeholderString UTF8String] : NULL, NULL);
    }
}

- (void)setStringValue:(NSString *)stringValue {
    _settingText = YES;
    [super setStringValue:stringValue];
    _settingText = NO;
    _searchPending = NO;
}

- (void)_searchTextChanged {
    if (_settingText) return;
    _searchPending = YES;
    [self _postTextNotification:NSControlTextDidChangeNotification
               delegateSelector:@selector(controlTextDidChange:)];
    if (self.sendsSearchStringImmediately) [self _sendSearchAction];
}

- (void)_searchDelayElapsed {
    if (_searchPending) [self _sendSearchAction];
}

- (void)_sendSearchAction {
    _searchPending = NO;
    id target = self.target;
    SEL action = self.action;
    if (action) [NSApp sendAction:action to:target from:self];
}

- (void)dealloc {
    if (_gtkWidget) {
        g_signal_handlers_disconnect_by_data(_gtkWidget, (__bridge void *)self);
    }
}

@end

/* --- NSColorWell (GTK4 GtkColorDialogButton) --- */

@interface NSColorWell (CRInternal)
- (void)_gtkColorChanged;
@end

#if CR_GTK == 4
/* Fires when the user picks a colour in the dialog (and also for set_rgba, which -setColor: filters out). */
static void _cr_color_well_rgba_cb(GObject *button, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    (void)button;
    [(__bridge NSColorWell *)user_data _gtkColorChanged];
}
#else
/* CR-GTK3-STUB (6.7): a GtkColorButton, which opens a GtkColorChooserDialog. "color-set" comes only for a colour
   picked by the user, not for gtk_color_chooser_set_rgba. */
static void _cr_color_well_color_set_cb(GtkColorButton *button, gpointer user_data) {
    (void)button;
    [(__bridge NSColorWell *)user_data _gtkColorChanged];
}
#endif

@implementation NSColorWell {
    NSColor *_color;
    BOOL _settingColor;
}

- (GtkWidget *)_createGtkWidget {
#if CR_GTK == 4
    GtkColorDialog *dlg = gtk_color_dialog_new();
    gtk_color_dialog_set_with_alpha(dlg, TRUE);
    GtkWidget *button = gtk_color_dialog_button_new(dlg);
    g_signal_connect(button, "notify::rgba", G_CALLBACK(_cr_color_well_rgba_cb), (__bridge void *)self);
    return button;
#else
    GtkWidget *button = gtk_color_button_new();
    gtk_color_chooser_set_use_alpha(GTK_COLOR_CHOOSER(button), TRUE);
    g_signal_connect(button, "color-set", G_CALLBACK(_cr_color_well_color_set_cb), (__bridge void *)self);
    return button;
#endif
}

- (NSColor *)color { return _color ? _color : [NSColor blackColor]; }
- (void)setColor:(NSColor *)color {
    _color = color;
    if (_gtkWidget && color) {
        GdkRGBA rgba = { (float)color.redComponent, (float)color.greenComponent,
                         (float)color.blueComponent, (float)color.alphaComponent };
        _settingColor = YES;
#if CR_GTK == 4
        gtk_color_dialog_button_set_rgba(GTK_COLOR_DIALOG_BUTTON(_gtkWidget), &rgba);
#else
        gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(_gtkWidget), &rgba);
#endif
        _settingColor = NO;
    }
}

- (void)_gtkColorChanged {
    if (_settingColor || !_gtkWidget) return;
#if CR_GTK == 4
    const GdkRGBA *rgba = gtk_color_dialog_button_get_rgba(GTK_COLOR_DIALOG_BUTTON(_gtkWidget));
#else
    GdkRGBA picked;
    gtk_color_chooser_get_rgba(GTK_COLOR_CHOOSER(_gtkWidget), &picked);
    const GdkRGBA *rgba = &picked;
#endif
    if (!rgba) return;
    _color = [NSColor colorWithRed:rgba->red green:rgba->green blue:rgba->blue alpha:rgba->alpha];
    id target = self.target;
    SEL action = self.action;
    if (action) [NSApp sendAction:action to:target from:self];
}

- (void)dealloc {
    if (_gtkWidget) {
        g_signal_handlers_disconnect_by_data(_gtkWidget, (__bridge void *)self);
    }
}

@end

/* --- NSGridView (pure NSView / Cassowary Auto Layout container) --- */

@interface NSGridView (CRGridInternal)
- (void)_gridLayoutChanged;
- (void)_mergeRow:(NSGridRow *)row cellsInRange:(NSRange)range;
@end

@implementation NSGridCell {
@package
    __weak NSGridView *_gridView;
    int _rowIndex;
    int _colIndex;
    int _colSpan;
    BOOL _mergedIntoPrevious;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _colSpan = 1;
    }
    return self;
}

+ (NSView *)emptyContentView {
    static NSView *empty = nil;
    if (!empty) empty = [[NSView alloc] initWithFrame:NSZeroRect];
    return empty;
}

- (void)setXPlacement:(NSGridCellPlacement)xPlacement {
    _xPlacement = xPlacement;
    [_gridView _gridLayoutChanged];
}

- (void)setYPlacement:(NSGridCellPlacement)yPlacement {
    _yPlacement = yPlacement;
    [_gridView _gridLayoutChanged];
}

@end

@implementation NSGridRow {
@package
    __weak NSGridView *_gridView;
    int _rowIndex;
    NSMutableArray<NSGridCell *> *_cells;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cells = [NSMutableArray array];
    }
    return self;
}

- (void)setYAlignment:(NSGridRowAlignment)yAlignment {
    _yAlignment = yAlignment;
    [_gridView _gridLayoutChanged];
}

- (void)setRowAlignment:(NSGridRowAlignment)rowAlignment {
    _rowAlignment = rowAlignment;
    [_gridView _gridLayoutChanged];
}

- (void)setTopPadding:(CGFloat)topPadding {
    _topPadding = topPadding;
    [_gridView _gridLayoutChanged];
}

- (void)setBottomPadding:(CGFloat)bottomPadding {
    _bottomPadding = bottomPadding;
    [_gridView _gridLayoutChanged];
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    for (NSGridCell *cell in _cells) {
        if (cell.contentView && cell.contentView != [NSGridCell emptyContentView]) {
            cell.contentView.hidden = hidden;
        }
    }
    [_gridView _gridLayoutChanged];
}

- (NSGridCell *)cellAtIndex:(NSInteger)index {
    if (index >= 0 && (NSUInteger)index < _cells.count) {
        return _cells[(NSUInteger)index];
    }
    return nil;
}

- (void)mergeCellsInRange:(NSRange)range {
    [_gridView _mergeRow:self cellsInRange:range];
}

@end

@implementation NSGridColumn {
@package
    __weak NSGridView *_gridView;
    int _colIndex;
}

- (void)setXPlacement:(NSGridCellPlacement)xPlacement {
    _xPlacement = xPlacement;
    [_gridView _gridLayoutChanged];
}

- (void)setWidth:(CGFloat)width {
    _width = width;
    [_gridView _gridLayoutChanged];
}

- (void)setLeadingPadding:(CGFloat)leadingPadding {
    _leadingPadding = leadingPadding;
    [_gridView _gridLayoutChanged];
}

- (void)setTrailingPadding:(CGFloat)trailingPadding {
    _trailingPadding = trailingPadding;
    [_gridView _gridLayoutChanged];
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    [_gridView _gridLayoutChanged];
}

- (NSGridCell *)cellAtIndex:(NSInteger)index {
    NSGridRow *row = [_gridView rowAtIndex:index];
    return row ? [row cellAtIndex:_colIndex] : nil;
}

@end

@implementation NSGridView {
    int _rowCount;
    int _colCount;
    NSMutableArray<NSGridRow *> *_rows;
    NSMutableArray<NSGridColumn *> *_cols;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _rows = [NSMutableArray array];
        _cols = [NSMutableArray array];
        _xPlacement = NSGridCellPlacementLeading;
        _yPlacement = NSGridCellPlacementCenter;
    }
    return self;
}

+ (instancetype)gridViewWithViews:(NSArray<NSArray<NSView *> *> *)rows {
    NSGridView *g = [[self alloc] initWithFrame:NSZeroRect];
    for (NSArray<NSView *> *row in rows) {
        [g addRowWithViews:row];
    }
    return g;
}

+ (instancetype)gridViewWithNumberOfColumns:(NSInteger)columnCount rows:(NSInteger)rowCount {
    NSGridView *g = [[self alloc] initWithFrame:NSZeroRect];
    if (columnCount > 0) {
        for (NSInteger c = 0; c < columnCount; c++) {
            NSGridColumn *colObj = [[NSGridColumn alloc] init];
            colObj->_gridView = g;
            colObj->_colIndex = (int)c;
            [g->_cols addObject:colObj];
        }
        g->_colCount = (int)columnCount;
    }
    for (NSInteger r = 0; r < rowCount; r++) {
        NSMutableArray<NSView *> *row = [NSMutableArray array];
        for (NSInteger c = 0; c < columnCount; c++) {
            [row addObject:[NSGridCell emptyContentView]];
        }
        [g addRowWithViews:row];
    }
    return g;
}

- (NSInteger)numberOfRows { return _rowCount; }
- (NSInteger)numberOfColumns { return _colCount; }

- (void)_gridLayoutChanged {
    [self _invalidateAutoLayout];
}

- (void)_mergeRow:(NSGridRow *)row cellsInRange:(NSRange)range {
    if (!row || range.length <= 1) return;
    if (range.location >= row->_cells.count) return;
    NSGridCell *lead = row->_cells[range.location];
    NSUInteger end = MIN(range.location + range.length, row->_cells.count);
    lead->_colSpan = (int)(end - range.location);

    for (NSUInteger c = range.location + 1; c < end; c++) {
        NSGridCell *other = row->_cells[c];
        other->_mergedIntoPrevious = YES;
        if (other.contentView && other.contentView != [NSGridCell emptyContentView]) {
            [other.contentView removeFromSuperview];
            other.contentView = nil;
        }
    }
    [self _invalidateAutoLayout];
}

- (NSGridRow *)addRowWithViews:(NSArray<NSView *> *)views {
    NSGridRow *rowObj = [[NSGridRow alloc] init];
    rowObj->_gridView = self;
    rowObj->_rowIndex = _rowCount;
    [_rows addObject:rowObj];
    if (!views) {
        _rowCount++;
        return rowObj;
    }

    NSView *empty = [NSGridCell emptyContentView];
    if ((int)views.count > _colCount) {
        while ((int)_cols.count < (int)views.count) {
            NSGridColumn *colObj = [[NSGridColumn alloc] init];
            colObj->_gridView = self;
            colObj->_colIndex = (int)_cols.count;
            [_cols addObject:colObj];
        }
        _colCount = (int)views.count;
    }

    int col = 0;
    for (NSView *v in views) {
        NSGridCell *cell = [[NSGridCell alloc] init];
        cell->_gridView = self;
        cell->_rowIndex = _rowCount;
        cell->_colIndex = col;
        if (v && v != empty) {
            cell.contentView = v;
            [self addSubview:v];
        }
        [rowObj->_cells addObject:cell];
        col++;
    }
    _rowCount++;
    [self _invalidateAutoLayout];
    return rowObj;
}

- (NSGridColumn *)columnAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _cols.count) return nil;
    return _cols[(NSUInteger)index];
}

- (NSGridRow *)rowAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _rows.count) return nil;
    return _rows[(NSUInteger)index];
}

- (NSGridCell *)cellForView:(NSView *)view {
    if (!view) return nil;
    for (NSGridRow *row in _rows) {
        for (NSGridCell *cell in row->_cells) {
            if (cell.contentView == view) return cell;
        }
    }
    return nil;
}

- (void)setXPlacement:(NSInteger)xPlacement {
    _xPlacement = xPlacement;
    [self _invalidateAutoLayout];
}

- (void)setYPlacement:(NSInteger)yPlacement {
    _yPlacement = yPlacement;
    [self _invalidateAutoLayout];
}

- (void)setRowSpacing:(CGFloat)rowSpacing {
    _rowSpacing = rowSpacing;
    [self _invalidateAutoLayout];
}

- (void)setColumnSpacing:(CGFloat)columnSpacing {
    _columnSpacing = columnSpacing;
    [self _invalidateAutoLayout];
}

- (void)_emitContainerConstraintsIntoSolver:(void *)rawCtx {
    _CRLayoutSolveCtx *ctx = (_CRLayoutSolveCtx *)rawCtx;
    uint32_t gL = 0, gT = 0, gW = 0, gH = 0;
    _cr_layout_ctx_get_vars(ctx, self, &gL, &gT, &gW, &gH);
    if (!gL || _colCount <= 0 || _rowCount <= 0) return;

    int *colMap = (int *)malloc((size_t)_colCount * sizeof(int));
    int *rowMap = (int *)malloc((size_t)_rowCount * sizeof(int));
    int visCols = 0, visRows = 0;
    for (int c = 0; c < _colCount; c++) {
        NSGridColumn *col = (NSUInteger)c < _cols.count ? _cols[(NSUInteger)c] : nil;
        colMap[c] = (col && col.isHidden) ? -1 : visCols++;
    }
    for (int r = 0; r < _rowCount; r++) {
        NSGridRow *row = (NSUInteger)r < _rows.count ? _rows[(NSUInteger)r] : nil;
        rowMap[r] = (row && row.isHidden) ? -1 : visRows++;
    }
    if (visCols == 0 || visRows == 0) {
        free(colMap);
        free(rowMap);
        return;
    }

    uint32_t *colL = (uint32_t *)malloc((size_t)visCols * sizeof(uint32_t));
    uint32_t *colR = (uint32_t *)malloc((size_t)visCols * sizeof(uint32_t));
    uint32_t *rowT = (uint32_t *)malloc((size_t)visRows * sizeof(uint32_t));
    uint32_t *rowB = (uint32_t *)malloc((size_t)visRows * sizeof(uint32_t));

    /* Column guide variables and spacing */
    double prevTrailPad = 0.0;
    int vc = 0;
    for (int c = 0; c < _colCount; c++) {
        if (colMap[c] < 0) continue;
        NSGridColumn *col = (NSUInteger)c < _cols.count ? _cols[(NSUInteger)c] : nil;
        double leadPad = col ? (double)col.leadingPadding : 0.0;
        double trailPad = col ? (double)col.trailingPadding : 0.0;

        colL[vc] = _cr_layout_ctx_new_var(ctx);
        colR[vc] = _cr_layout_ctx_new_var(ctx);

        /* colR >= colL */
        uint32_t vge[2] = { colR[vc], colL[vc] }; double cge[2] = { 1.0, -1.0 };
        _cr_layout_ctx_add_eq(ctx, vge, cge, 2, 0.0, 1, 1000.0);
        /* Soft collapse for empty columns */
        _cr_layout_ctx_add_eq(ctx, vge, cge, 2, 0.0, 0, 10.0);

        if (col && col.width > 0.0) {
            _cr_layout_ctx_add_eq(ctx, vge, cge, 2, -(double)col.width, 0, 995.0);
        }
        if (vc == 0) {
            uint32_t vs[2] = { colL[0], gL }; double cs[2] = { 1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -leadPad, 0, 1000.0);
        } else {
            uint32_t vs[2] = { colL[vc], colR[vc - 1] }; double cs[2] = { 1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -(prevTrailPad + (double)_columnSpacing + leadPad), 0, 1000.0);
        }
        prevTrailPad = trailPad;
        vc++;
    }
    {
        uint32_t vs[3] = { colR[visCols - 1], gL, gW }; double cs[3] = { 1.0, -1.0, -1.0 };
        _cr_layout_ctx_add_eq(ctx, vs, cs, 3, prevTrailPad, 0, 1000.0);
    }

    /* Row guide variables and spacing */
    double prevBotPad = 0.0;
    int vr = 0;
    for (int r = 0; r < _rowCount; r++) {
        if (rowMap[r] < 0) continue;
        NSGridRow *row = (NSUInteger)r < _rows.count ? _rows[(NSUInteger)r] : nil;
        double topPad = row ? (double)row.topPadding : 0.0;
        double botPad = row ? (double)row.bottomPadding : 0.0;

        rowT[vr] = _cr_layout_ctx_new_var(ctx);
        rowB[vr] = _cr_layout_ctx_new_var(ctx);

        uint32_t vge[2] = { rowB[vr], rowT[vr] }; double cge[2] = { 1.0, -1.0 };
        _cr_layout_ctx_add_eq(ctx, vge, cge, 2, 0.0, 1, 1000.0);
        _cr_layout_ctx_add_eq(ctx, vge, cge, 2, 0.0, 0, 10.0);

        if (vr == 0) {
            uint32_t vs[2] = { rowT[0], gT }; double cs[2] = { 1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -topPad, 0, 1000.0);
        } else {
            uint32_t vs[2] = { rowT[vr], rowB[vr - 1] }; double cs[2] = { 1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -(prevBotPad + (double)_rowSpacing + topPad), 0, 1000.0);
        }
        prevBotPad = botPad;
        vr++;
    }
    {
        /* Rows pack from the top and never exceed grid bottom; when the grid is given extra
           vertical space (e.g. inside a viewport), extra space stays below the last row. */
        uint32_t vs[3] = { rowB[visRows - 1], gT, gH }; double cs[3] = { 1.0, -1.0, -1.0 };
        _cr_layout_ctx_add_eq(ctx, vs, cs, 3, prevBotPad, -1, 1000.0);
    }

    /* Cell placement constraints */
    NSView *empty = [NSGridCell emptyContentView];
    for (int r = 0; r < _rowCount; r++) {
        int ri = rowMap[r];
        if (ri < 0) continue;
        NSGridRow *row = _rows[(NSUInteger)r];
        NSGridRowAlignment alignment = row.rowAlignment;
        if (alignment == NSGridRowAlignmentInherited) {
            alignment = (NSGridRowAlignment)_rowAlignment;
        }
        /* Aligning needs two baselines: a lone one would only move its view to the top of the row */
        int baselines = 0;
        if (alignment == NSGridRowAlignmentFirstBaseline) {
            for (NSGridCell *cell in row->_cells) {
                NSView *v = cell.contentView;
                if (cell->_mergedIntoPrevious || !v || v == empty || v.isHidden) continue;
                if (cell.yPlacement == NSGridCellPlacementInherited && _cr_layout_ctx_baseline_var(ctx, v)) {
                    baselines++;
                }
            }
        }
        uint32_t rowBaseline = 0;
        for (NSUInteger c = 0; c < row->_cells.count; c++) {
            NSGridCell *cell = row->_cells[c];
            if (cell->_mergedIntoPrevious) continue;
            NSView *v = cell.contentView;
            if (!v || v == empty || v.isHidden) continue;

            uint32_t vL = 0, vT = 0, vW = 0, vH = 0;
            _cr_layout_ctx_get_vars(ctx, v, &vL, &vT, &vW, &vH);
            if (!vL) continue;

            int ciStart = -1, ciEnd = -1;
            int span = cell->_colSpan > 0 ? cell->_colSpan : 1;
            for (int k = 0; k < span && (int)c + k < _colCount; k++) {
                int mapped = colMap[(int)c + k];
                if (mapped >= 0) {
                    if (ciStart < 0) ciStart = mapped;
                    ciEnd = mapped;
                }
            }
            if (ciStart < 0) continue;

            uint32_t cL = colL[ciStart];
            uint32_t cR = colR[ciEnd];
            uint32_t rT = rowT[ri];
            uint32_t rB = rowB[ri];

            /* Containment inside cell bounds (Required) */
            uint32_t vMinX[2] = { vL, cL }; double cMinX[2] = { 1.0, -1.0 };
            uint32_t vMaxX[3] = { vL, vW, cR }; double cMaxX[3] = { 1.0, 1.0, -1.0 };
            uint32_t vMinY[2] = { vT, rT }; double cMinY[2] = { 1.0, -1.0 };
            uint32_t vMaxY[3] = { vT, vH, rB }; double cMaxY[3] = { 1.0, 1.0, -1.0 };
            _cr_layout_ctx_add_eq(ctx, vMinX, cMinX, 2, 0.0, 1, 1000.0);
            _cr_layout_ctx_add_eq(ctx, vMaxX, cMaxX, 3, 0.0, -1, 1000.0);
            _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 1, 1000.0);
            _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, -1, 1000.0);

            /* Resolve xPlacement: cell -> column -> grid */
            NSGridCellPlacement xp = cell.xPlacement;
            if (xp == NSGridCellPlacementInherited && c < _cols.count) {
                xp = _cols[c].xPlacement;
            }
            if (xp == NSGridCellPlacementInherited) {
                xp = (NSGridCellPlacement)_xPlacement;
            }
            if (xp == NSGridCellPlacementTrailing) {
                _cr_layout_ctx_add_eq(ctx, vMaxX, cMaxX, 3, 0.0, 0, 990.0);
            } else if (xp == NSGridCellPlacementCenter) {
                uint32_t vCX[4] = { vL, vW, cL, cR }; double cCX[4] = { 1.0, 0.5, -0.5, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCX, cCX, 4, 0.0, 0, 990.0);
            } else if (xp == NSGridCellPlacementFill) {
                _cr_layout_ctx_add_eq(ctx, vMinX, cMinX, 2, 0.0, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vMaxX, cMaxX, 3, 0.0, 0, 990.0);
            } else {
                /* Leading / None */
                _cr_layout_ctx_add_eq(ctx, vMinX, cMinX, 2, 0.0, 0, 990.0);
            }

            /* Baseline row alignment takes precedence over the grid's yPlacement, not over the cell's own */
            if (baselines > 1 && cell.yPlacement == NSGridCellPlacementInherited) {
                uint32_t baseline = _cr_layout_ctx_baseline_var(ctx, v);
                if (baseline) {
                    if (!rowBaseline) rowBaseline = _cr_layout_ctx_new_var(ctx);
                    uint32_t vBaseline[2] = { baseline, rowBaseline }; double cBaseline[2] = { 1.0, -1.0 };
                    _cr_layout_ctx_add_eq(ctx, vBaseline, cBaseline, 2, 0.0, 0, 990.0);
                    continue;
                }
            }

            /* Resolve yPlacement: cell -> grid */
            NSGridCellPlacement yp = cell.yPlacement;
            if (yp == NSGridCellPlacementInherited) {
                yp = (NSGridCellPlacement)_yPlacement;
            }
            if (yp == NSGridCellPlacementTop) {
                _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, 990.0);
            } else if (yp == NSGridCellPlacementBottom) {
                _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, 0, 990.0);
            } else if (yp == NSGridCellPlacementFill) {
                _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, 0, 990.0);
            } else {
                /* Center (default) */
                uint32_t vCY[4] = { vT, vH, rT, rB }; double cCY[4] = { 1.0, 0.5, -0.5, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCY, cCY, 4, 0.0, 0, 990.0);
            }
        }
    }

    free(colMap);
    free(rowMap);
    free(colL);
    free(colR);
    free(rowT);
    free(rowB);
}

@end

/* --- NSTextView (GTK4 GtkTextView) --- */

@implementation NSLayoutManager
@end

/* The text storage of a text view: changes made to it (what programs do to show text) go to the GtkTextBuffer. */
@interface _CRTextStorage : NSMutableAttributedString
@property (nonatomic, weak) NSTextView *owner;
@end

@interface NSTextView (CRStorage)
- (void)_storageAppended:(NSAttributedString *)text;
- (void)_storageReplaced;
@end

@implementation _CRTextStorage
- (void)appendAttributedString:(NSAttributedString *)attrString {
    [super appendAttributedString:attrString];
    [self.owner _storageAppended:attrString];
}
- (void)setAttributedString:(NSAttributedString *)attrString {
    [super setAttributedString:attrString];
    [self.owner _storageReplaced];
}
- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range {
    [super addAttribute:name value:value range:range];
    [self.owner _storageReplaced];
}
- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range {
    [super addAttributes:attrs range:range];
    [self.owner _storageReplaced];
}
@end

/* The tag for a set of text attributes (font, colour), made once; NULL for none */
static GtkTextTag *_cr_text_tag_for(GtkTextBuffer *buf, NSDictionary *attrs) {
    NSFont *font = attrs[NSFontAttributeName];
    NSColor *color = attrs[NSForegroundColorAttributeName];
    if (!font && !color) return NULL;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (color) [color getRed:&r green:&g blue:&b alpha:&a];
    char name[256];
    snprintf(name, sizeof(name), "cr-%s-%g-%d-%.3f-%.3f-%.3f-%.3f", font ? [font.fontName UTF8String] : "",
             font ? (double)font.pointSize : 0.0, font && font.isBold ? 1 : 0, (double)r, (double)g, (double)b, (double)a);
    GtkTextTagTable *table = gtk_text_buffer_get_tag_table(buf);
    GtkTextTag *tag = gtk_text_tag_table_lookup(table, name);
    if (tag) return tag;
    tag = gtk_text_buffer_create_tag(buf, name, NULL);
    if (font) {
        PangoFontDescription *desc = pango_font_description_new();
        NSString *fam = font.fontName ?: _CRSystemFontFamily();
        pango_font_description_set_family(desc, [fam UTF8String]);
        pango_font_description_set_absolute_size(desc, font.pointSize * PANGO_SCALE);
        if (font.isBold) pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
        g_object_set(tag, "font-desc", desc, NULL);
        pango_font_description_free(desc);
    }
    if (color) {
        GdkRGBA rgba = { (float)r, (float)g, (float)b, (float)a };
        g_object_set(tag, "foreground-rgba", &rgba, NULL);
    }
    return tag;
}

@implementation NSTextView {
    NSMutableAttributedString *_textStorage;
    NSLayoutManager *_layoutManager;
    BOOL _syncing;
}

- (NSMutableAttributedString *)textStorage {
    if (!_textStorage) {
        _CRTextStorage *ts = [[_CRTextStorage alloc] initWithString:self.string];
        ts.owner = self;
        _textStorage = ts;
    }
    return _textStorage;
}

- (void)_storageAppended:(NSAttributedString *)text {
    if (_syncing || !_gtkWidget || !text) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(_gtkWidget));
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    GtkTextTag *tag = _cr_text_tag_for(buf, text.attributes);
    const char *s = [text.string UTF8String];
    if (tag) gtk_text_buffer_insert_with_tags(buf, &end, s, -1, tag, NULL);
    else gtk_text_buffer_insert(buf, &end, s, -1);
}

/* The whole storage changed: show it again */
- (void)_storageReplaced {
    if (_syncing || !_gtkWidget) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(_gtkWidget));
    gtk_text_buffer_set_text(buf, "", 0);
    [self _storageAppended:_textStorage];
}

- (NSLayoutManager *)layoutManager {
    if (!_layoutManager) {
        _layoutManager = [[NSLayoutManager alloc] init];
    }
    return _layoutManager;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *tv = gtk_text_view_new();
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tv), 6);
    gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tv), 6);
    gtk_text_view_set_top_margin(GTK_TEXT_VIEW(tv), 4);
    gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(tv), 4);
    return tv;
}

- (NSString *)string {
    if (!_gtkWidget) return @"";
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(_gtkWidget));
    GtkTextIter start, end;
    gtk_text_buffer_get_bounds(buf, &start, &end);
    gchar *text = gtk_text_buffer_get_text(buf, &start, &end, FALSE);
    NSString *res = text ? [NSString stringWithUTF8String:text] : @"";
    g_free(text);
    return res;
}

- (void)setString:(NSString *)string {
    if (!_gtkWidget) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(_gtkWidget));
    gtk_text_buffer_set_text(buf, string ? [string UTF8String] : "", -1);
    if (_textStorage) {
        _syncing = YES;
        [_textStorage setAttributedString:[[NSAttributedString alloc] initWithString:string ?: @""]];
        _syncing = NO;
    }
}

- (void)setEditable:(BOOL)editable {
    _editable = editable;
    if (_gtkWidget) gtk_text_view_set_editable(GTK_TEXT_VIEW(_gtkWidget), editable ? TRUE : FALSE);
}

+ (NSScrollView *)scrollableTextView {
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.hasVerticalScroller = YES;
    NSTextView *tv = [[NSTextView alloc] initWithFrame:NSZeroRect];
    sv.documentView = tv;
    return sv;
}

- (void)scrollRangeToVisible:(NSRange)range {
    if (!_gtkWidget) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(_gtkWidget));
    GtkTextIter it;
    if (range.location >= self.string.length) gtk_text_buffer_get_end_iter(buf, &it);
    else gtk_text_buffer_get_iter_at_offset(buf, &it, (int)range.location);
    /* Right away the view may not have a size yet: the mark is scrolled to once it has */
    GtkTextMark *mark = gtk_text_buffer_create_mark(buf, NULL, &it, FALSE);
    gtk_text_view_scroll_to_mark(GTK_TEXT_VIEW(_gtkWidget), mark, 0.0, FALSE, 0.0, 0.0);
    gtk_text_buffer_delete_mark(buf, mark);
}

/* The Edit menu (the same as for a text field) */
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

- (BOOL)_crSkipAsFallbackTargetForAction:(SEL)action { return _CRIsEditAction(action); }

@end

/* --- NSPanel, NSSavePanel, NSOpenPanel (GTK4 GtkFileDialog), NSPopover, NSWorkspace --- */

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
        GtkWidget *cw = [win.contentView _gtkWidget];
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

@interface NSPopover ()
- (void)_didClose;
- (void)_anchorChanged;
- (void)_popoverDestroyed;
- (void)_allocated;
- (void)_checkFit;
@end

static void _cr_popover_closed_cb(GtkPopover *popover, gpointer user_data) {
    (void)popover;
    NSPopover *pop = (__bridge NSPopover *)user_data;
    [pop _didClose];
}

/* The NSPopover is a GtkPopover on both backends (it has an arrow, as in AppKit). GTK 3: the popover is a child of the
   window, shown with relative_to = the positioning view's widget; "modal" gives the transient behaviour (a click
   outside or Escape closes it, nothing outside gets input); the popover keeps itself inside the window and takes the
   other side of the rect when there is no room on the preferred one (constrain-to), so there is no retry at the centre
   as on GTK 4; the regrab code below is GTK 4 only (a GTK 3 menu inside a popover gives the grab back by itself).
   A GTK 3 popover has a window of its own: the input router of the toplevel (gtk3/CRInput.m) is installed on it as
   well (_cr_input_install_popover) so the views in the popover get the mouse and the keys. */
#if CR_GTK == 3
extern void _cr_input_install_popover(GtkWidget *popover, NSWindow *window);

/* the popover went away without "closed": its window was hidden (the app ordered the window out) */
static void _cr_popover_unmap_cb(GtkWidget *popover, gpointer user_data) {
    (void)popover;
    NSPopover *pop = (__bridge NSPopover *)user_data;
    [pop _didClose];
}

static void _cr_popover_destroy_cb(GtkWidget *popover, gpointer user_data) {
    (void)popover;
    NSPopover *pop = (__bridge NSPopover *)user_data;
    [pop _popoverDestroyed];
}

/* the positioning view moved or changed its size: the rect it points at (an empty one is the bounds) follows */
static void _cr_popover_anchor_allocate_cb(GtkWidget *anchor, GdkRectangle *alloc, gpointer popover) {
    (void)anchor; (void)alloc;
    NSPopover *pop = (__bridge NSPopover *)g_object_get_data(G_OBJECT(popover), "cr-nspopover-object");
    [pop _anchorChanged];
}

/* the popover has its first allocation since it was shown: where it ended up is known a moment later */
static void _cr_popover_allocate_cb(GtkWidget *popover, GdkRectangle *alloc, gpointer user_data) {
    (void)popover; (void)alloc;
    NSPopover *pop = (__bridge NSPopover *)user_data;
    [pop _allocated];
}
#endif

#if CR_GTK == 4
/* GTK ends the input grab of an autohide popover when a popover inside it (the list of a dropdown, the context
 * menu of a text field) takes its own, and does not give it back when that one closes: clicks outside then no
 * longer close the outer popover. Showing it again is the only way GTK 4 offers to take the grab again. */
static gboolean _cr_popover_regrab_idle(gpointer data) {
    GtkWidget *popover = data;
    g_object_set_data(G_OBJECT(popover), "cr-regrab-pending", NULL);
    /* it may have been closed in the meantime, for example by a button next to the dropdown */
    if (!gtk_widget_get_visible(popover) || !gtk_widget_get_mapped(popover)) return G_SOURCE_REMOVE;

    GtkRoot *root = gtk_widget_get_root(popover);
    GtkWidget *focus = root ? gtk_root_get_focus(root) : NULL;
    if (focus) g_object_ref(focus);

    /* this is not a close: the NSPopover stays shown */
    g_signal_handlers_block_matched(popover, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (void *)_cr_popover_closed_cb, NULL);
    gtk_popover_popdown(GTK_POPOVER(popover));
    gtk_popover_popup(GTK_POPOVER(popover));
    g_signal_handlers_unblock_matched(popover, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, (void *)_cr_popover_closed_cb, NULL);

    if (focus) {
        if (gtk_widget_is_ancestor(focus, popover)) gtk_widget_grab_focus(focus);
        g_object_unref(focus);
    }
    return G_SOURCE_REMOVE;
}

static gboolean _cr_nested_popover_unmap_hook(GSignalInvocationHint *hint, guint n_values,
                                              const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!GTK_IS_POPOVER(object) || !gtk_popover_get_autohide(GTK_POPOVER(object))) return TRUE;

    for (GtkWidget *w = gtk_widget_get_parent(GTK_WIDGET(object)); w; w = gtk_widget_get_parent(w)) {
        if (!g_object_get_data(G_OBJECT(w), "cr-nspopover")) continue;
        if (gtk_widget_get_visible(w) && !g_object_get_data(G_OBJECT(w), "cr-regrab-pending")) {
            g_object_set_data(G_OBJECT(w), "cr-regrab-pending", GINT_TO_POINTER(1));
            g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_popover_regrab_idle, g_object_ref(w), g_object_unref);
        }
        break;
    }
    return TRUE; /* keep the hook */
}

static void _cr_watch_nested_popovers(void) {
    static gulong hook = 0;
    if (!hook) {
        g_type_class_ref(GTK_TYPE_WIDGET); /* the signals exist once the class is initialised */
        hook = g_signal_add_emission_hook(g_signal_lookup("unmap", GTK_TYPE_WIDGET), 0,
                                          _cr_nested_popover_unmap_hook, NULL, NULL);
    }
}
#endif

static gboolean _cr_popover_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)keycode; (void)state;
    NSPopover *pop = (__bridge NSPopover *)ud;
    if (keyval == GDK_KEY_Return || keyval == GDK_KEY_KP_Enter) {
#if CR_GTK == 3
        /* the controller is a capture one on GTK 3 (a GtkEntry uses Return up before it gets to the popover): a button
           with the focus presses itself and a text view takes a new line */
        GtkWidget *popover = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c));
        GtkWidget *top = popover ? gtk_widget_get_toplevel(popover) : NULL;
        GtkWidget *focus = top && GTK_IS_WINDOW(top) ? gtk_window_get_focus(GTK_WINDOW(top)) : NULL;
        if (focus && (GTK_IS_TEXT_VIEW(focus) || GTK_IS_BUTTON(focus))) return FALSE;
#else
        (void)c;
#endif
        NSView *cv = pop.contentViewController.view;
        for (NSView *sub in cv.subviews) {
            if ([sub isKindOfClass:[NSButton class]] && [((NSButton *)sub).keyEquivalent isEqualToString:@"\r"]) {
                [(NSButton *)sub performClick:nil];
                return TRUE;
            }
        }
    } else if (keyval == GDK_KEY_Escape && pop.behavior != NSPopoverBehaviorApplicationDefined) {
        [pop performClose:nil];
        return TRUE;
    }
#if CR_GTK == 4
    (void)c;
#endif
    return FALSE;
}

typedef NS_ENUM(int, _CRPopoverEvent) { _CRPopoverWillShow, _CRPopoverDidShow, _CRPopoverWillClose, _CRPopoverDidClose };

/* The delegate's popoverWillShow: etc. */
static void _cr_popover_send(NSPopover *pop, _CRPopoverEvent event) {
    id delegate = pop.delegate;
    SEL sel = NULL;
    NSString *name = nil;
    switch (event) {
    case _CRPopoverWillShow: sel = @selector(popoverWillShow:); name = @"NSPopoverWillShowNotification"; break;
    case _CRPopoverDidShow: sel = @selector(popoverDidShow:); name = @"NSPopoverDidShowNotification"; break;
    case _CRPopoverWillClose: sel = @selector(popoverWillClose:); name = @"NSPopoverWillCloseNotification"; break;
    case _CRPopoverDidClose: sel = @selector(popoverDidClose:); name = @"NSPopoverDidCloseNotification"; break;
    }
    if (!delegate || ![delegate respondsToSelector:sel]) return;
    NSNotification *note = [NSNotification notificationWithName:name object:pop];
    IMP imp = class_getMethodImplementation(object_getClass(delegate), sel);
    if (imp) ((void (*)(id, SEL, NSNotification *))(void *)imp)(delegate, sel, note);
}

#if CR_GTK == 4
/* When neither side of the rect a popover points at has room for it (a view as high as the screen, a small screen),
 * GTK cannot place it and closes it again within a frame or two, so it never shows. AppKit then places the popover
 * over the view. GTK does not say where a popup will end up on screen, so there is no telling beforehand: when the
 * popover closes by itself right after it was shown (no user can click or press Escape that fast), point it at the
 * centre of the rect instead, once. A small rect (a clicked point) is not affected: it always has room somewhere. */
#define CR_POPOVER_SELF_CLOSE_US (400 * 1000)
#endif

@implementation NSPopover {
    GtkWidget *_popover;
    BOOL _shown;
    gint64 _shownAt;           /* monotonic time of the last popup call */
    BOOL _retriedAtCentre;     /* GTK 4: the fallback has been tried for this show */
    BOOL _retryPending;
    BOOL _fitPending;          /* GTK 3: where the popover ended up has not been looked at since it was shown */
    GdkRectangle _pointingRect;
    __weak NSView *_positioningView;
}

- (instancetype)init {
    self = [super init];
    if (self) _animates = YES;
    return self;
}

- (BOOL)isShown { return _shown; }

- (void)setBehavior:(NSPopoverBehavior)behavior {
    _behavior = behavior;
    if (_popover) _cr_gtk_popover_set_modal(_popover, behavior == NSPopoverBehaviorTransient);
}

- (void)setAnimates:(BOOL)animates {
    _animates = animates;
#if CR_GTK == 3
    if (_popover) g_object_set(_popover, "transitions-enabled", animates ? TRUE : FALSE, NULL); /* the setter is deprecated */
#endif
}

- (void)setPositioningRect:(NSRect)rect {
    _positioningRect = rect;
    if (_shown) [self _updatePointing];
}

- (void)_popup {
#if CR_GTK == 3
    _fitPending = YES;
#endif
    gtk_popover_popup(GTK_POPOVER(_popover));
    _shownAt = g_get_monotonic_time();
    _shown = YES;
}

#if CR_GTK == 3
static gboolean _cr_popover_fit_idle(gpointer data) {
    NSPopover *pop = (__bridge_transfer NSPopover *)data;
    [pop _checkFit];
    return G_SOURCE_REMOVE;
}

- (void)_allocated {
    if (!_fitPending || !_shown) return;
    _fitPending = NO;
    g_idle_add(_cr_popover_fit_idle, (__bridge_retained void *)self);
}

/* GTK 3 keeps a popover inside its window when it can (the other side of the rect, along the edge), but when no side
   has room (a view as big as the window) it puts it outside, where nobody sees it. AppKit shows it over the view then:
   point it at the centre of the rect instead, once (a small rect always has room somewhere). */
- (void)_checkFit {
    if (!_shown || !_popover || !gtk_widget_get_mapped(_popover)) return;
    if (_pointingRect.width <= 1 && _pointingRect.height <= 1) return;
    GtkWidget *child = _cr_gtk_get_child(_popover);
    GtkWidget *top = _cr_gtk_toplevel(_popover);
    GdkRectangle r;
    if (!child || !top || !_cr_gtk_bounds(child, top, &r)) return;
    if (r.x >= 0 && r.y >= 0 && r.x + r.width <= _cr_gtk_width(top) && r.y + r.height <= _cr_gtk_height(top)) return;
    GdkRectangle centre = { _pointingRect.x + _pointingRect.width / 2, _pointingRect.y + _pointingRect.height / 2, 1, 1 };
    gtk_popover_set_pointing_to(GTK_POPOVER(_popover), &centre);
}
#else
- (void)_allocated {}
- (void)_checkFit {}
#endif

/* The rect the popover points at, in the coordinates of the positioning view's widget (an empty positioningRect is the
   bounds of the view; the widget's Y runs down) */
- (void)_updatePointing {
    NSView *view = _positioningView;
    GtkWidget *parent = view ? [view _gtkWidget] : NULL;
    if (!_popover || !parent) return;
    NSRect r = _positioningRect;
    if (r.size.width <= 0 || r.size.height <= 0) r = view.bounds;

    int rx = (int)r.origin.x;
    int rw = (int)(r.size.width > 0 ? r.size.width : 1);
    int rh = (int)(r.size.height > 0 ? r.size.height : 1);
    int ry = (int)r.origin.y;
    if (![view isFlipped]) {
        int vh = _cr_gtk_height(parent);
        if (vh > 0) ry = vh - ry - rh;
    }
    GdkRectangle rect = { rx, ry, rw, rh };
    gtk_popover_set_pointing_to(GTK_POPOVER(_popover), &rect);
    _pointingRect = rect;
#if CR_GTK == 3
    _fitPending = YES;
#endif
}

#if CR_GTK == 4
static gboolean _cr_popover_retry_idle(gpointer data) {
    NSPopover *pop = (__bridge_transfer NSPopover *)data;
    [pop _showAtCentre];
    return G_SOURCE_REMOVE;
}

- (void)_showAtCentre {
    BOOL pending = _retryPending;
    _retryPending = NO;
    /* closed or shown again in the meantime */
    if (!pending || !_popover || gtk_widget_get_mapped(_popover)) return;
    GdkRectangle centre = { _pointingRect.x + _pointingRect.width / 2, _pointingRect.y + _pointingRect.height / 2, 1, 1 };
    gtk_popover_set_pointing_to(GTK_POPOVER(_popover), &centre);
    [self _popup];
}
#endif

/* The popover is gone: the user dismissed it (a click outside, Escape), GTK closed it, or its window was hidden */
- (void)_didClose {
    BOOL was = _shown;
#if CR_GTK == 4
    BOOL selfClosed = _shown && !_retriedAtCentre && (g_get_monotonic_time() - _shownAt) < CR_POPOVER_SELF_CLOSE_US
        && (_pointingRect.width > 1 || _pointingRect.height > 1);
    _shown = NO;
    if (selfClosed) {
        _retriedAtCentre = YES;
        _retryPending = YES;
        /* the popover is still closing: show it again from the main loop */
        g_idle_add(_cr_popover_retry_idle, (__bridge_retained void *)self);
        return;
    }
#else
    _shown = NO;
    /* closed because its window is hidden: make sure it does not come back with the window */
    if (was && _popover && gtk_widget_get_visible(_popover)) gtk_popover_popdown(GTK_POPOVER(_popover));
#endif
    if (was) {
        _cr_popover_send(self, _CRPopoverWillClose);
        _cr_popover_send(self, _CRPopoverDidClose);
    }
}

- (void)_anchorChanged {
    if (_shown) [self _updatePointing];
}

/* GTK 3: the popover was destroyed with its window (it is a child of it) */
- (void)_popoverDestroyed {
    BOOL was = _shown;
    _shown = NO;
    if (_popover) _cr_gtk_set_child(_popover, NULL); /* the content view lives on, its owner is the view controller */
    _popover = NULL;
    if (was) {
        _cr_popover_send(self, _CRPopoverWillClose);
        _cr_popover_send(self, _CRPopoverDidClose);
    }
}

- (void)showRelativeToRect:(NSRect)positioningRect ofView:(NSView *)positioningView preferredEdge:(NSRectEdge)preferredEdge {
    if (!positioningView || !_contentViewController) return;
    GtkWidget *parent = [positioningView _gtkWidget];
    if (!parent) return;

    NSView *cv = _contentViewController.view;
    GtkWidget *child = cv ? [cv _gtkWidget] : NULL;
    if (!child) return;

    /* If the popover's content view uses Auto Layout, _cr_al_measure reports its exact
       Cassowary fitting size to GtkPopover automatically. Only fall back to frame size
       when the view has an explicit frame and no constraints. */
    NSSize sz = cv.frame.size;
    if (_contentSize.width > 0 && _contentSize.height > 0) {
        gtk_widget_set_size_request(child, (int)_contentSize.width, (int)_contentSize.height);
    } else if (sz.width > 0 && sz.height > 0 && cv.subviews.count == 0) {
        gtk_widget_set_size_request(child, (int)sz.width, (int)sz.height);
    }

    BOOL wasShown = _shown;
    if (_popover && _cr_gtk_popover_relative_to(_popover) != parent) {
        if (wasShown) {
            _shown = NO;
            _cr_popover_send(self, _CRPopoverWillClose);
            _cr_popover_send(self, _CRPopoverDidClose);
            wasShown = NO;
        }
        GtkWidget *old = _popover;
        _CRDisconnectWidgetSignals(old, (__bridge void *)self);
        g_object_set_data(G_OBJECT(old), "cr-nspopover-object", NULL);
        _popover = NULL;
        _cr_gtk_set_child(old, NULL);
        _cr_gtk_popover_destroy(old);
    }
    if (!_popover) {
        _popover = _cr_gtk_popover_new();
        _cr_gtk_popover_set_modal(_popover, _behavior == NSPopoverBehaviorTransient);
        g_signal_connect(_popover, "closed", G_CALLBACK(_cr_popover_closed_cb), (__bridge void *)self);
#if CR_GTK == 3
        GtkEventController *keys = _cr_gtk_add_key(_popover, GTK_PHASE_CAPTURE);
#else
        GtkEventController *keys = _cr_gtk_add_key(_popover, GTK_PHASE_BUBBLE);
#endif
        g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_popover_key_cb), (__bridge void *)self);
        _cr_gtk_popover_attach(_popover, parent);
        g_object_set_data(G_OBJECT(_popover), "cr-nspopover", GINT_TO_POINTER(1));
        g_object_set_data(G_OBJECT(_popover), "cr-nspopover-object", (__bridge void *)self);
#if CR_GTK == 4
        _cr_watch_nested_popovers();
#else
        gtk_popover_set_constrain_to(GTK_POPOVER(_popover), GTK_POPOVER_CONSTRAINT_WINDOW);
        g_object_set(_popover, "transitions-enabled", _animates ? TRUE : FALSE, NULL);
        g_signal_connect(_popover, "unmap", G_CALLBACK(_cr_popover_unmap_cb), (__bridge void *)self);
        g_signal_connect(_popover, "destroy", G_CALLBACK(_cr_popover_destroy_cb), (__bridge void *)self);
        g_signal_connect_after(_popover, "size-allocate", G_CALLBACK(_cr_popover_allocate_cb), (__bridge void *)self);
        g_signal_connect_object(parent, "size-allocate", G_CALLBACK(_cr_popover_anchor_allocate_cb), _popover, (GConnectFlags)0);
        NSWindow *anchorWindow = positioningView.window;
        if (anchorWindow) _cr_input_install_popover(_popover, anchorWindow);
#endif
    }
    _cr_gtk_set_child(_popover, child);

    GtkPositionType pos = GTK_POS_BOTTOM;
    if (preferredEdge == NSRectEdgeMinX) pos = GTK_POS_LEFT;
    else if (preferredEdge == NSRectEdgeMaxX) pos = GTK_POS_RIGHT;
    else if (preferredEdge == NSRectEdgeMinY) pos = [positioningView isFlipped] ? GTK_POS_TOP : GTK_POS_BOTTOM;
    else if (preferredEdge == NSRectEdgeMaxY) pos = [positioningView isFlipped] ? GTK_POS_BOTTOM : GTK_POS_TOP;
    gtk_popover_set_position(GTK_POPOVER(_popover), pos);

    /* the rect is kept: an empty one is the bounds of the view, which follow the view when it is resized */
    _positioningView = positioningView;
    _positioningRect = positioningRect;
    [self _updatePointing];
    _retriedAtCentre = NO;
    _retryPending = NO;
    if (!wasShown) _cr_popover_send(self, _CRPopoverWillShow);
    [self _popup];
    if (!wasShown) _cr_popover_send(self, _CRPopoverDidShow);
}

- (void)performClose:(id)sender {
    (void)sender;
    if (!_shown) return;
    id delegate = _delegate;
    if ([delegate respondsToSelector:@selector(popoverShouldClose:)] && ![delegate popoverShouldClose:self]) return;
    [self close];
}

- (void)close {
    BOOL was = _shown;
    _retryPending = NO;
    if (was) _cr_popover_send(self, _CRPopoverWillClose);
    _shown = NO;
    if (_popover) {
#if CR_GTK == 3
        /* closed by the app: at once, no fade out (one which is still fading when the popover is shown again would
           close it again); the user's dismissal fades as GTK does it */
        gboolean transitions = FALSE;
        g_object_get(_popover, "transitions-enabled", &transitions, NULL);
        g_object_set(_popover, "transitions-enabled", FALSE, NULL);
        gtk_popover_popdown(GTK_POPOVER(_popover));
        g_object_set(_popover, "transitions-enabled", transitions, NULL);
#else
        gtk_popover_popdown(GTK_POPOVER(_popover));
#endif
    }
    if (was) _cr_popover_send(self, _CRPopoverDidClose);
}

- (void)dealloc {
    if (_popover) {
        _CRDisconnectWidgetSignals(_popover, (__bridge void *)self);
        g_object_set_data(G_OBJECT(_popover), "cr-nspopover-object", NULL);
        _cr_gtk_popover_destroy(_popover);
        _popover = NULL;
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

/* --- NSFontManager (Pango font families + trait conversion) --- */

@implementation NSFontManager

+ (NSFontManager *)sharedFontManager {
    static NSFontManager *shared = nil;
    if (!shared) shared = [[NSFontManager alloc] init];
    return shared;
}

- (NSFont *)convertFont:(NSFont *)fontObj toHaveTrait:(NSFontTraitMask)trait {
    if (!fontObj) return nil;
    if (trait & NSBoldFontMask) {
        return [NSFont boldSystemFontOfSize:fontObj.pointSize];
    }
    return fontObj;
}

- (NSFont *)convertFont:(NSFont *)fontObj toNotHaveTrait:(NSFontTraitMask)trait {
    if (!fontObj) return nil;
    if (trait & NSBoldFontMask) {
        return [NSFont systemFontOfSize:fontObj.pointSize];
    }
    return fontObj;
}

- (NSArray<NSString *> *)availableFontFamilies {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    PangoFontMap *fm = pango_cairo_font_map_get_default();
    if (!fm) return out;
    PangoFontFamily **families = NULL;
    int count = 0;
    pango_font_map_list_families(fm, &families, &count);
    for (int i = 0; i < count; i++) {
        const char *name = pango_font_family_get_name(families[i]);
        if (name) {
            [out addObject:[NSString stringWithUTF8String:name]];
        }
    }
    g_free(families);
    return out;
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
