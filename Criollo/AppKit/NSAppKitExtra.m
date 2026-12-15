#import "_CRAppKitInternal.h"
#import <pango/pangocairo.h>
#import <objc/runtime.h>
#import <stdlib.h>

/* --- NSTableColumn, NSTableCellView, NSTableView, NSOutlineView (GTK4 GtkListBox) --- */

@implementation NSTableColumn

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
    if (w) gtk_box_append(GTK_BOX(_gtkWidget), w);
}

@end

@implementation NSTableHeaderView
@end

static void _cr_listbox_row_selected_cb(GtkListBox *box, GtkListBoxRow *row, gpointer user_data) {
    (void)box; (void)row;
    NSTableView *tv = (__bridge NSTableView *)user_data;
    if (tv.delegate && [tv.delegate respondsToSelector:@selector(tableViewSelectionDidChange:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSTableViewSelectionDidChangeNotification" object:tv];
        [tv.delegate tableViewSelectionDidChange:n];
    }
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

@implementation NSTableView {
@protected
    GtkWidget *_headerBox;
    GtkWidget *_headerSep;
    GtkWidget *_listBox;
    NSTableHeaderView *_headerView;
    NSMutableArray<NSTableColumn *> *_columns;
    NSMutableArray<NSView *> *_rowViews;
    NSInteger _rowCount;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_hexpand(vbox, TRUE);
    gtk_widget_set_vexpand(vbox, TRUE);

    _headerBox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_set_margin_start(_headerBox, 4);
    gtk_widget_set_margin_end(_headerBox, 4);
    gtk_widget_set_margin_top(_headerBox, 2);
    gtk_widget_set_margin_bottom(_headerBox, 2);
    gtk_widget_set_visible(_headerBox, FALSE);
    gtk_box_append(GTK_BOX(vbox), _headerBox);

    _headerSep = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
    gtk_widget_set_visible(_headerSep, FALSE);
    gtk_box_append(GTK_BOX(vbox), _headerSep);

    _listBox = gtk_list_box_new();
    gtk_widget_set_hexpand(_listBox, TRUE);
    gtk_widget_set_vexpand(_listBox, TRUE);
    gtk_list_box_set_selection_mode(GTK_LIST_BOX(_listBox), GTK_SELECTION_SINGLE);
    g_signal_connect(_listBox, "row-selected", G_CALLBACK(_cr_listbox_row_selected_cb), (__bridge void *)self);
    g_signal_connect(_listBox, "row-activated", G_CALLBACK(_cr_listbox_row_activated_cb), (__bridge void *)self);
    gtk_box_append(GTK_BOX(vbox), _listBox);
    return vbox;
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

- (void)_rebuildHeader {
    if (!_headerBox || !_headerSep) return;
    GtkWidget *child;
    while ((child = gtk_widget_get_first_child(_headerBox)) != NULL) {
        gtk_box_remove(GTK_BOX(_headerBox), child);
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
        if (col.width > 0.0) {
            gtk_widget_set_size_request(lbl, (int)col.width, -1);
        }
        gtk_box_append(GTK_BOX(_headerBox), lbl);
    }
}

- (NSTableHeaderView *)headerView { return _headerView; }
- (void)setHeaderView:(NSTableHeaderView *)headerView {
    _headerView = headerView;
    if (_headerView) _headerView.tableView = self;
    [self _rebuildHeader];
}

- (void)setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    _allowsMultipleSelection = allowsMultipleSelection;
    if (_listBox) {
        gtk_list_box_set_selection_mode(GTK_LIST_BOX(_listBox),
                                        allowsMultipleSelection ? GTK_SELECTION_MULTIPLE : GTK_SELECTION_SINGLE);
    }
}

- (NSArray<NSTableColumn *> *)tableColumns { return [_columns copy]; }
- (NSInteger)numberOfRows { return _rowCount; }

- (void)addTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn) {
        [_columns addObject:tableColumn];
        [self _rebuildHeader];
    }
}

- (void)_clearRows {
    if (!_listBox) return;
    GtkWidget *child;
    while ((child = gtk_widget_get_first_child(_listBox)) != NULL) {
        gtk_list_box_remove(GTK_LIST_BOX(_listBox), child);
    }
    [_rowViews removeAllObjects];
    _rowCount = 0;
}

- (void)reloadData {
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
        for (NSUInteger c = 0; c < colCount; c++) {
            NSTableColumn *col = _columns.count > 0 ? _columns[c] : nil;
            if (hasViewDelegate) {
                NSView *cellView = [_delegate tableView:self viewForTableColumn:col row:r];
                if (cellView) {
                    [_rowViews addObject:cellView];
                    GtkWidget *cw = [cellView _gtkWidget];
                    if (cw) {
                        if (col && col.width > 0.0) {
                            gtk_widget_set_size_request(cw, (int)col.width, -1);
                        }
                        gtk_box_append(GTK_BOX(hbox), cw);
                    }
                }
            } else {
                id val = nil;
                if ([_dataSource respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
                    val = [_dataSource tableView:self objectValueForTableColumn:col row:r];
                }
                const char *txt = val ? [[val description] UTF8String] : "";
                GtkWidget *lbl = gtk_label_new(txt);
                gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
                if (col && col.width > 0.0) {
                    gtk_widget_set_size_request(lbl, (int)col.width, -1);
                }
                gtk_box_append(GTK_BOX(hbox), lbl);
            }
        }
        gtk_list_box_append(GTK_LIST_BOX(_listBox), hbox);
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
    if (!_listBox) return;
    if (!extend) {
        gtk_list_box_unselect_all(GTK_LIST_BOX(_listBox));
    }
    if (!indexes || indexes.count == 0) return;
    NSUInteger idx = indexes.firstIndex;
    while (idx != (NSUInteger)NSNotFound) {
        GtkListBoxRow *row = gtk_list_box_get_row_at_index(GTK_LIST_BOX(_listBox), (int)idx);
        if (row) gtk_list_box_select_row(GTK_LIST_BOX(_listBox), row);
        idx = [indexes indexGreaterThanIndex:idx];
    }
}

- (void)removeTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn) [_columns removeObject:tableColumn];
}

- (void)reloadDataForRowIndexes:(NSIndexSet *)rowIndexes columnIndexes:(NSIndexSet *)columnIndexes {
    (void)rowIndexes;
    (void)columnIndexes;
    [self reloadData];
}

- (void)beginUpdates {}
- (void)endUpdates {}

- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions {
    (void)indexes; (void)animationOptions;
    [self reloadData];
}

- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions {
    (void)indexes; (void)animationOptions;
    [self reloadData];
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
    (void)row; (void)makeIfNecessary;
    return nil;
}

- (NSInteger)rowForView:(NSView *)view {
    (void)view;
    return -1;
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    (void)point;
    return -1;
}

- (void)deselectAll:(id)sender {
    (void)sender;
    if (_listBox) gtk_list_box_unselect_all(GTK_LIST_BOX(_listBox));
}

- (void)scrollRowToVisible:(NSInteger)row {
    (void)row;
}

- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner {
    (void)identifier;
    (void)owner;
    return nil;
}

- (NSInteger)clickedRow { return [self selectedRow]; }
- (NSInteger)clickedColumn { return 0; }

- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)isLocal {
    (void)mask; (void)isLocal;
}
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex {
    (void)oldIndex; (void)newIndex;
    [self reloadData];
}
- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(NSEvent *)event select:(BOOL)select {
    (void)column; (void)row; (void)event; (void)select;
}

@end

@implementation NSOutlineView {
    NSMutableArray *_expandedItems;
}

@dynamic delegate;

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _expandedItems = [NSMutableArray array];
    }
    return self;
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

- (void)expandItem:(id)item expandChildren:(BOOL)expandChildren {
    (void)expandChildren;
    [self expandItem:item];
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

- (NSInteger)rowForItem:(id)item {
    (void)item;
    return -1;
}

- (id)itemAtRow:(NSInteger)row {
    (void)row;
    return nil;
}

- (id)parentForItem:(id)item {
    (void)item;
    return nil;
}

- (void)_appendOutlineChildrenOf:(id)parent depth:(int)depth {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if (!ds || ![ds respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)]) return;
    NSInteger n = [ds outlineView:self numberOfChildrenOfItem:parent];
    NSTableColumn *col = _columns.count > 0 ? _columns[0] : nil;

    for (NSInteger i = 0; i < n; i++) {
        id child = [ds outlineView:self child:i ofItem:parent];
        id val = [ds respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)]
            ? [ds outlineView:self objectValueForTableColumn:col byItem:child]
            : child;
        const char *txt = val ? [[val description] UTF8String] : "";
        GtkWidget *lbl = gtk_label_new(txt);
        gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
        gtk_widget_set_margin_start(lbl, depth * 16 + 4);
        gtk_list_box_append(GTK_LIST_BOX(_listBox), lbl);
        _rowCount++;

        if ([self isItemExpanded:child]) {
            [self _appendOutlineChildrenOf:child depth:depth + 1];
        }
    }
}

- (void)reloadData {
    [self _clearRows];
    [self _rebuildHeader];
    if (!_listBox || !_outlineDataSource) return;
    [self _appendOutlineChildrenOf:nil depth:0];
}

@end

/* --- NSPopUpButton (GTK4 GtkDropDown) --- */

static void _cr_dropdown_selected_cb(GObject *obj, GParamSpec *pspec, gpointer user_data) {
    (void)obj; (void)pspec;
    NSPopUpButton *pb = (__bridge NSPopUpButton *)user_data;
    id target = pb.target;
    SEL act = pb.action;
    if (target && act) {
        IMP imp = class_getMethodImplementation(object_getClass(target), act);
        if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, pb);
    }
}

@implementation NSPopUpButton {
    GtkStringList *_stringList;
    NSMutableArray<NSString *> *_titles;
}

- (GtkWidget *)_createGtkWidget {
    _stringList = gtk_string_list_new(NULL);
    GtkWidget *dd = gtk_drop_down_new(G_LIST_MODEL(_stringList), NULL);
    g_signal_connect(dd, "notify::selected", G_CALLBACK(_cr_dropdown_selected_cb), (__bridge void *)self);
    return dd;
}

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
    guint idx = gtk_drop_down_get_selected(GTK_DROP_DOWN(_gtkWidget));
    return idx == GTK_INVALID_LIST_POSITION ? -1 : (NSInteger)idx;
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
    if (_stringList) gtk_string_list_append(_stringList, [t UTF8String]);
}

- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles {
    for (NSString *t in itemTitles) {
        [self addItemWithTitle:t];
    }
}

- (void)removeAllItems {
    NSUInteger n = _titles.count;
    [_titles removeAllObjects];
    if (_stringList && n > 0) {
        gtk_string_list_splice(_stringList, 0, (guint)n, NULL);
    }
}

- (void)selectItemAtIndex:(NSInteger)index {
    if (_gtkWidget && index >= 0 && (NSUInteger)index < _titles.count) {
        gtk_drop_down_set_selected(GTK_DROP_DOWN(_gtkWidget), (guint)index);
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

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = [NSMutableArray array];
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
    if (_gtkWidget) {
        GtkWidget *page = tabViewItem.view ? [tabViewItem.view _gtkWidget] : gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
        GtkWidget *lbl = gtk_label_new(tabViewItem.label ? [tabViewItem.label UTF8String] : "");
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
    if (_gtkWidget) {
        GtkWidget *page = tabViewItem.view ? [tabViewItem.view _gtkWidget] : gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
        GtkWidget *lbl = gtk_label_new(tabViewItem.label ? [tabViewItem.label UTF8String] : "");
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
    if (_gtkWidget) {
        gtk_notebook_remove_page(GTK_NOTEBOOK(_gtkWidget), (gint)idx);
    }
}

@end

/* --- NSSegmentedControl (GTK4 linked GtkBox of GtkToggleButton) --- */

@implementation NSSegmentedControl {
    NSInteger _segmentCount;
    NSInteger _selectedSegment;
    NSMutableArray<NSString *> *_labels;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_add_css_class(box, "linked");
    return box;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _labels = [NSMutableArray array];
        _selectedSegment = -1;
    }
    return self;
}

- (NSInteger)segmentCount { return _segmentCount; }
- (void)setSegmentCount:(NSInteger)segmentCount {
    _segmentCount = segmentCount > 0 ? segmentCount : 0;
    [_labels removeAllObjects];
    if (_gtkWidget) {
        GtkWidget *c;
        while ((c = gtk_widget_get_first_child(_gtkWidget)) != NULL) {
            gtk_box_remove(GTK_BOX(_gtkWidget), c);
        }
        GtkWidget *firstGroup = NULL;
        for (NSInteger i = 0; i < _segmentCount; i++) {
            [_labels addObject:@""];
            GtkWidget *tb = gtk_toggle_button_new_with_label("");
            if (firstGroup) {
                gtk_toggle_button_set_group(GTK_TOGGLE_BUTTON(tb), GTK_TOGGLE_BUTTON(firstGroup));
            } else {
                firstGroup = tb;
            }
            gtk_box_append(GTK_BOX(_gtkWidget), tb);
        }
    }
}

- (void)setLabel:(NSString *)label forSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _labels.count) return;
    _labels[(NSUInteger)segment] = label ? [label copy] : @"";
    if (_gtkWidget) {
        GtkWidget *c = gtk_widget_get_first_child(_gtkWidget);
        for (NSInteger i = 0; c && i < segment; i++) c = gtk_widget_get_next_sibling(c);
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
        GtkWidget *c = gtk_widget_get_first_child(_gtkWidget);
        for (NSInteger i = 0; c && i < selectedSegment; i++) c = gtk_widget_get_next_sibling(c);
        if (c && GTK_IS_TOGGLE_BUTTON(c)) {
            gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(c), TRUE);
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
    (void)width;
    (void)segment;
}

- (CGFloat)widthForSegment:(NSInteger)segment {
    (void)segment;
    return 0.0;
}

- (NSInteger)indexOfSelectedItem {
    return _selectedSegment;
}

- (void)setImageScaling:(NSUInteger)scaling forSegment:(NSInteger)segment {
    (void)scaling;
    (void)segment;
}

- (void)setToolTip:(NSString *)toolTip forSegment:(NSInteger)segment {
    (void)toolTip;
    (void)segment;
}

- (void)setImage:(NSImage *)image forSegment:(NSInteger)segment {
    (void)image;
    (void)segment;
}

- (void)setEnabled:(BOOL)flag forSegment:(NSInteger)segment {
    (void)flag;
    (void)segment;
}

@end

/* --- NSSearchField (GTK4 GtkSearchEntry) --- */

@implementation NSSearchField

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        // Like AppKit, a search field uses a search field cell (apps access its cancel/search button cells)
        self.cell = [[NSSearchFieldCell alloc] init];
    }
    return self;
}

- (GtkWidget *)_createGtkWidget {
    return gtk_search_entry_new();
}

@end

/* --- NSColorWell (GTK4 GtkColorDialogButton) --- */

@implementation NSColorWell {
    NSColor *_color;
}

- (GtkWidget *)_createGtkWidget {
    GtkColorDialog *dlg = gtk_color_dialog_new();
    return gtk_color_dialog_button_new(dlg);
}

- (NSColor *)color { return _color ? _color : [NSColor blackColor]; }
- (void)setColor:(NSColor *)color {
    _color = color;
    if (_gtkWidget && color) {
        GdkRGBA rgba = { (float)color.redComponent, (float)color.greenComponent,
                         (float)color.blueComponent, (float)color.alphaComponent };
        gtk_color_dialog_button_set_rgba(GTK_COLOR_DIALOG_BUTTON(_gtkWidget), &rgba);
    }
}

@end

/* --- NSGridView (GTK4 GtkGrid) --- */

@implementation NSGridView {
    int _rowCount;
    int _colCount;
    NSMutableArray<NSView *> *_ownedViews;
    NSMutableArray<NSGridRow *> *_rows;
    NSMutableArray<NSGridColumn *> *_cols;
}

- (GtkWidget *)_createGtkWidget {
    return gtk_grid_new();
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _ownedViews = [NSMutableArray array];
        _rows = [NSMutableArray array];
        _cols = [NSMutableArray array];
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

- (NSGridRow *)addRowWithViews:(NSArray<NSView *> *)views {
    NSGridRow *rowObj = [[NSGridRow alloc] init];
    [_rows addObject:rowObj];
    if (!_gtkWidget || !views) return rowObj;
    int col = 0;
    for (NSView *v in views) {
        [_ownedViews addObject:v];
        [v _setSuperview:self];
        GtkWidget *w = [v _gtkWidget];
        if (w) gtk_grid_attach(GTK_GRID(_gtkWidget), w, col, _rowCount, 1, 1);
        col++;
    }
    if (col > _colCount) {
        while ((int)_cols.count < col) {
            [_cols addObject:[[NSGridColumn alloc] init]];
        }
        _colCount = col;
    }
    _rowCount++;
    return rowObj;
}

- (NSGridColumn *)columnAtIndex:(NSInteger)index {
    while ((NSInteger)_cols.count <= index && index >= 0) {
        [_cols addObject:[[NSGridColumn alloc] init]];
    }
    return (index >= 0 && (NSUInteger)index < _cols.count) ? _cols[(NSUInteger)index] : nil;
}

- (NSGridRow *)rowAtIndex:(NSInteger)index {
    return (index >= 0 && (NSUInteger)index < _rows.count) ? _rows[(NSUInteger)index] : nil;
}

- (NSGridCell *)cellForView:(NSView *)view {
    NSGridCell *c = [[NSGridCell alloc] init];
    c.contentView = view;
    return c;
}

- (void)setRowSpacing:(CGFloat)rowSpacing {
    _rowSpacing = rowSpacing;
    if (_gtkWidget) gtk_grid_set_row_spacing(GTK_GRID(_gtkWidget), (guint)rowSpacing);
}

- (void)setColumnSpacing:(CGFloat)columnSpacing {
    _columnSpacing = columnSpacing;
    if (_gtkWidget) gtk_grid_set_column_spacing(GTK_GRID(_gtkWidget), (guint)columnSpacing);
}

@end

/* --- NSTextView (GTK4 GtkTextView) --- */

@implementation NSLayoutManager
@end

@implementation NSTextView {
    NSMutableAttributedString *_textStorage;
    NSLayoutManager *_layoutManager;
}

- (NSMutableAttributedString *)textStorage {
    if (!_textStorage) {
        _textStorage = [[NSMutableAttributedString alloc] initWithString:self.string];
    }
    return _textStorage;
}

- (NSLayoutManager *)layoutManager {
    if (!_layoutManager) {
        _layoutManager = [[NSLayoutManager alloc] init];
    }
    return _layoutManager;
}

- (GtkWidget *)_createGtkWidget {
    return gtk_text_view_new();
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
    (void)range;
}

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
} _CRFileDialogState;

static void _cr_file_dialog_done_cb(GObject *source, GAsyncResult *res, gpointer user_data) {
    _CRFileDialogState *st = (_CRFileDialogState *)user_data;
    GtkFileDialog *dlg = GTK_FILE_DIALOG(source);
    GError *err = NULL;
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

@implementation NSSavePanel {
@protected
    NSURL *_url;
}

+ (NSSavePanel *)savePanel {
    return [[NSSavePanel alloc] init];
}

- (NSURL *)URL { return _url; }

- (NSModalResponse)runModal {
    [NSApplication sharedApplication];
    GtkFileDialog *dlg = gtk_file_dialog_new();
    if (self.title) gtk_file_dialog_set_title(dlg, [self.title UTF8String]);
    if (self.nameFieldStringValue) gtk_file_dialog_set_initial_name(dlg, [self.nameFieldStringValue UTF8String]);

    _CRFileDialogState st = { g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL, NO, NO, NO };
    gtk_file_dialog_save(dlg, NULL, NULL, _cr_file_dialog_done_cb, &st);
    g_main_loop_run(st.loop);
    g_main_loop_unref(st.loop);
    g_object_unref(dlg);

    if (st.singleFile) {
        gchar *p = g_file_get_path(st.singleFile);
        if (p) {
            _url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
            g_free(p);
        }
        g_object_unref(st.singleFile);
    }
    return st.response;
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    (void)sheetWindow;
    NSModalResponse resp = [self runModal];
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

- (NSModalResponse)runModal {
    [NSApplication sharedApplication];
    _urls = [NSMutableArray array];
    GtkFileDialog *dlg = gtk_file_dialog_new();
    if (self.title) gtk_file_dialog_set_title(dlg, [self.title UTF8String]);

    _CRFileDialogState st = {
        g_main_loop_new(NULL, FALSE), NSModalResponseCancel, NULL, NULL,
        YES, (_canChooseDirectories && !_canChooseFiles), _allowsMultipleSelection
    };
    if (st.isFolder) {
        gtk_file_dialog_select_folder(dlg, NULL, NULL, _cr_file_dialog_done_cb, &st);
    } else if (st.isMulti) {
        gtk_file_dialog_open_multiple(dlg, NULL, NULL, _cr_file_dialog_done_cb, &st);
    } else {
        gtk_file_dialog_open(dlg, NULL, NULL, _cr_file_dialog_done_cb, &st);
    }
    g_main_loop_run(st.loop);
    g_main_loop_unref(st.loop);
    g_object_unref(dlg);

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

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    (void)sheetWindow;
    NSModalResponse resp = [self runModal];
    if (handler) {
        handler(resp);
    }
}

@end

@implementation NSPopover {
    GtkWidget *_popover;
    BOOL _shown;
}

- (BOOL)isShown { return _shown; }

- (void)showRelativeToRect:(NSRect)positioningRect ofView:(NSView *)positioningView preferredEdge:(NSRectEdge)preferredEdge {
    (void)preferredEdge;
    if (!positioningView || !_contentViewController) return;
    GtkWidget *parent = [positioningView _gtkWidget];
    if (!parent) return;

    if (!_popover) {
        _popover = gtk_popover_new();
        gtk_widget_set_parent(_popover, parent);
    }
    gtk_popover_set_child(GTK_POPOVER(_popover), [_contentViewController.view _gtkWidget]);
    GdkRectangle rect = { (int)positioningRect.origin.x, (int)positioningRect.origin.y,
                          (int)(positioningRect.size.width > 0 ? positioningRect.size.width : 1),
                          (int)(positioningRect.size.height > 0 ? positioningRect.size.height : 1) };
    gtk_popover_set_pointing_to(GTK_POPOVER(_popover), &rect);
    gtk_popover_popup(GTK_POPOVER(_popover));
    _shown = YES;
}

- (void)close {
    if (_popover) {
        gtk_popover_popdown(GTK_POPOVER(_popover));
    }
    _shown = NO;
}

- (void)dealloc {
    if (_popover) {
        gtk_widget_unparent(_popover);
        _popover = NULL;
    }
}

@end

@implementation NSWorkspace

+ (NSWorkspace *)sharedWorkspace {
    static NSWorkspace *shared = nil;
    if (!shared) shared = [[NSWorkspace alloc] init];
    return shared;
}

- (BOOL)openURL:(NSURL *)url {
    if (!url || !url.absoluteString) return NO;
    GtkUriLauncher *launcher = gtk_uri_launcher_new([url.absoluteString UTF8String]);
    gtk_uri_launcher_launch(launcher, NULL, NULL, NULL, NULL);
    g_object_unref(launcher);
    return YES;
}

- (NSImage *)iconForFileType:(NSString *)fileType {
    return [NSImage imageNamed:fileType ?: @"folder"];
}

- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs {
    if (fileURLs.count > 0) {
        [self openURL:fileURLs[0]];
    }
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
}

@end
