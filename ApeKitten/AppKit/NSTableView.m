/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The table: columns, data source and delegate, rows and cell views, selection, editing, drag and drop. The list
   itself is the backend's (backend/_crb_table.h). NSTableColumn, NSTableCellView, NSTableRowView and the header view
   are here too; NSOutlineView is in NSOutlineView.m. */

#import "_CRTables.h"
#import "backend/_crb_app.h"
#import <objc/runtime.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* the data source and delegate methods of the editing of a table without views */
@interface NSObject (CRTableEditing)
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
@end

/* what a column tells its table */
@interface NSTableView (CRColumnLayout)
- (void)_columnLayoutChanged;
@end

@interface NSTableColumn (CRTable)
- (void)_setTableView:(NSTableView *)table;
@end

@implementation CRTableCell
@end

@implementation CRTableRow
@end

/* The field of an editable cell of a table without views, and where it is */
@interface _CRTableField : NSObject {
@public
    NSTextField *_field;
    NSInteger _row;
    NSInteger _column;
}
@end

@implementation _CRTableField
@end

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
    return _crb_table_cell_view_create();
}

/* the cell lays out its picture and text itself, they are not subviews of the view tree */
- (void)addSubview:(NSView *)view {
    if (!view || !_peer) return;
    [view _setSuperview:self];
    CRViewPeer w = [view _peer];
    if (w) _crb_table_cell_view_add(_peer, w, [view isKindOfClass:[NSImageView class]], view.frame.size);
}

@end

@implementation NSTableHeaderView
@end

@implementation NSTableRowView
- (id)viewAtColumn:(NSInteger)column {
    return column == 0 ? self._firstCellView : nil;
}
@end

/* The text of a cell value: the string of an attributed string, the description of any other object, "" for nil */
static NSString *_cr_cell_value_string(id val) {
    if (!val) return @"";
    if ([val isKindOfClass:[NSAttributedString class]]) return [(NSAttributedString *)val string];
    return [val description] ?: @"";
}

/* The font of an attributed string, nil for any other value */
static NSFont *_cr_cell_value_font(id val) {
    NSFont *font = [val isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)val attributes][NSFontAttributeName] : nil;
    return [font isKindOfClass:[NSFont class]] ? font : nil;
}

@implementation NSTableView

- (CRViewPeer)_createPeer {
    return _crb_table_create((__bridge void *)self, [self isKindOfClass:[NSOutlineView class]]);
}

/* As in AppKit, rows count from the top: points converted to the table have their origin there, which is what
   -rowAtPoint: takes */
- (BOOL)isFlipped { return YES; }

- (void)dealloc {
    if (_peer) _crb_table_release(_peer, (__bridge void *)self);
}

/* AppKit loads the rows when the data source is set. Programs assign the data source and the delegate one
   after the other, so the reload is done once, from the main loop, when both are in place. */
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
    _crb_app_perform_when_idle(^{ [self _deferredReload]; });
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
        _anchorRow = -1;
        _pressRow = -1;
    }
    return self;
}

/* --- Columns and header --- */

/* A column's width is the least a cell gets. The last column takes the rest of the table, as AppKit's last-column
   resizing does, so a single column fills the table and follows it when the window is resized. */
- (void)_pushColumns {
    if (!_peer) return;
    NSUInteger count = _columns.count;
    /* the last column that is shown, the others keep their widths */
    NSUInteger last = NSNotFound;
    for (NSUInteger i = 0; i < count; i++) {
        if (!_columns[i].hidden) last = i;
    }
    CRTableColumnLayout *layout = count ? calloc(count, sizeof(*layout)) : NULL;
    for (NSUInteger i = 0; i < count; i++) {
        layout[i].width = _columns[i].width;
        layout[i].hidden = _columns[i].hidden;
        layout[i].fills = (i == last);
    }
    _crb_table_set_columns(_peer, layout, count);
    free(layout);
}

/* The width or visibility of a column changed (or columns came or went): the title and the cells follow */
- (void)_columnLayoutChanged {
    if (!_peer) return;
    [self _pushColumns];
    _crb_table_apply_columns(_peer);
}

- (void)_rebuildHeader {
    if (!_peer) return;
    [self _pushColumns];
    NSMutableArray<NSString *> *titles = nil;
    if (_headerView != nil && _columns.count > 0) {
        titles = [NSMutableArray array];
        for (NSTableColumn *col in _columns) [titles addObject:col.title ?: @""];
    }
    _crb_table_set_header(_peer, titles);
}

- (NSTableHeaderView *)headerView { return _headerView; }
- (void)setHeaderView:(NSTableHeaderView *)headerView {
    _headerView = headerView;
    if (_headerView) _headerView.tableView = self;
    [self _rebuildHeader];
}

- (void)setUsesAlternatingRowBackgroundColors:(BOOL)flag {
    _usesAlternatingRowBackgroundColors = flag;
    if (_peer) _crb_table_set_striped(_peer, flag);
}

- (void)setSelectionHighlightStyle:(NSInteger)selectionHighlightStyle {
    _selectionHighlightStyle = selectionHighlightStyle;
    if (_peer) _crb_table_set_source_list(_peer, selectionHighlightStyle == NSTableViewSelectionHighlightStyleSourceList);
}

- (void)setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    _allowsMultipleSelection = allowsMultipleSelection;
    if (_peer) _crb_table_set_allows_multiple(_peer, allowsMultipleSelection);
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

- (void)removeTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn && [_columns containsObject:tableColumn]) {
        [tableColumn _setTableView:nil];
        [_columns removeObject:tableColumn];
        /* the cells of the removed column are rebuilt with the rows, as for any other change of the columns */
        [self _rebuildHeader];
        [self _scheduleReload];
    }
}

/* --- Rows --- */

- (void)_clearRows {
    if (!_crb_table_has_list(_peer)) return;
    _crb_table_remove_rows(_peer);
    [_rowViews removeAllObjects];
    [_cellFields removeAllObjects];
    _rowCount = 0;
}

/* An edited cell of a table without views: the new text goes to the data source */
- (void)_cellFieldEdited:(NSTextField *)field {
    for (_CRTableField *cell in _cellFields) {
        if (cell->_field != field) continue;
        NSInteger row = cell->_row, c = cell->_column;
        if (row < 0 || c < 0 || (NSUInteger)c >= _columns.count) return;
        id source = _dataSource;
        if ([source respondsToSelector:@selector(tableView:setObjectValue:forTableColumn:row:)]) {
            [source tableView:self setObjectValue:[field stringValue] forTableColumn:_columns[(NSUInteger)c] row:row];
        }
        return;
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

- (BOOL)_hasViewDelegate {
    return _delegate && [_delegate respondsToSelector:@selector(tableView:viewForTableColumn:row:)];
}

- (void)reloadData {
    NSIndexSet *pendingSel = [self _takePendingSelectionAndCancelScheduledReload];
    NSIndexSet *oldSel = pendingSel ?: [self selectedRowIndexes];
    [self _clearRows];
    [self _rebuildHeader];
    if (!_crb_table_has_list(_peer) || !_dataSource) return;

    NSInteger rows = 0;
    if ([_dataSource respondsToSelector:@selector(numberOfRowsInTableView:)]) {
        rows = [_dataSource numberOfRowsInTableView:self];
    }
    _rowCount = rows;

    BOOL hasViewDelegate = [self _hasViewDelegate];
    _crb_table_add_rows(_peer, rows);
    _crb_table_apply_columns(_peer);
    [self _restoreSelection:oldSel];

    /* AppKit asks for the values when it draws, so a program may change them after -reloadData, in the same event.
       Read them again from the main loop. */
    if (!hasViewDelegate && rows > 0 && !_refreshScheduled) {
        _refreshScheduled = YES;
        _crb_app_perform_when_idle(^{ [self _refreshValues]; });
    }
}

- (CRTableRow *)_peerRow:(NSInteger)r {
    CRTableRow *row = [[CRTableRow alloc] init];
    row.height = self.rowHeight;
    NSMutableArray<CRTableCell *> *cells = [NSMutableArray array];
    BOOL hasViewDelegate = [self _hasViewDelegate];
    NSUInteger colCount = _columns.count > 0 ? _columns.count : 1;
    for (NSUInteger c = 0; c < colCount; c++) {
        NSTableColumn *col = _columns.count > 0 ? _columns[c] : nil;
        CRTableCell *cell = [[CRTableCell alloc] init];
        cell.column = c;
        if (hasViewDelegate) {
            NSView *cellView = [_delegate tableView:self viewForTableColumn:col row:r];
            if (!cellView) continue;
            if (c == 0) [_rowViews addObject:cellView];
            cell.view = cellView;
        } else {
            id val = nil;
            if ([_dataSource respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
                val = [_dataSource tableView:self objectValueForTableColumn:col row:r];
            }
            NSString *text = _cr_cell_value_string(val);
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
                tf.stringValue = text;
                tf.target = self;
                tf.action = @selector(_cellFieldEdited:);
                _CRTableField *field = [[_CRTableField alloc] init];
                field->_field = tf;
                field->_row = r;
                field->_column = (NSInteger)c;
                if (!_cellFields) _cellFields = [NSMutableArray array];
                [_cellFields addObject:field];
                cell.view = tf;
            } else {
                cell.text = text;
                cell.font = _cr_cell_value_font(val);
            }
        }
        [cells addObject:cell];
    }
    row.cells = cells;
    return row;
}

/* The texts of the cells of a table without views, from the data source; the rows and the selection stay */
- (void)_refreshValues {
    _refreshScheduled = NO;
    id source = _dataSource;
    if (!_crb_table_has_list(_peer) || ![source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)] ||
        [source numberOfRowsInTableView:self] != _rowCount) {
        return;
    }
    for (NSInteger r = 0; r < _rowCount; r++) {
        NSInteger cells = _crb_table_cell_count(_peer, r);
        for (NSUInteger c = 0; (NSInteger)c < cells && c < _columns.count; c++) {
            id val = [source tableView:self objectValueForTableColumn:_columns[c] row:r];
            _crb_table_set_cell_text(_peer, r, (NSInteger)c, _cr_cell_value_string(val), _cr_cell_value_font(val));
        }
    }
}

/* --- Selection --- */

- (NSInteger)selectedRow {
    return _peer ? _crb_table_selected_row(_peer) : -1;
}

- (NSIndexSet *)selectedRowIndexes {
    return _peer ? _crb_table_selected_rows(_peer) : [NSMutableIndexSet indexSet];
}

/* Sets the selection the way AppKit does: nothing is posted when the selection stays the same (a program that selects
   the current item from its own selection handler would otherwise loop for ever), and a change is posted once, with
   the final selection, not once for the unselect and once for each row. */
- (void)_setSelection:(NSIndexSet *)rows extend:(BOOL)extend {
    if (!_peer) return;
    NSIndexSet *current = _crb_table_selected_rows(_peer);
    NSInteger count = _crb_table_row_count(_peer);
    NSMutableIndexSet *want = [NSMutableIndexSet indexSet];
    if (extend) {
        for (NSUInteger i = current.firstIndex; i != (NSUInteger)NSNotFound; i = [current indexGreaterThanIndex:i]) {
            [want addIndex:i];
        }
    }
    for (NSUInteger i = rows ? rows.firstIndex : (NSUInteger)NSNotFound; i != (NSUInteger)NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        if ((NSInteger)i < count) [want addIndex:i];
    }
    BOOL same = want.count == current.count;
    for (NSUInteger i = current.firstIndex; same && i != (NSUInteger)NSNotFound; i = [current indexGreaterThanIndex:i]) {
        if (![want containsIndex:i]) same = NO;
    }
    if (same) return;
    _crb_table_select_rows(_peer, rows ?: [NSIndexSet indexSet], extend);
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
    [self _setSelection:indexes extend:extend];
}

- (void)selectRow:(NSInteger)row byExtendingSelection:(BOOL)extend {
    if (row >= 0) {
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:extend];
    }
}

- (BOOL)isRowSelected:(NSInteger)row {
    return row >= 0 && [[self selectedRowIndexes] containsIndex:(NSUInteger)row];
}

- (void)deselectAll:(id)sender {
    (void)sender;
    if (_peer) _crb_table_deselect_all(_peer);
}

/* Selection by mouse in a table that allows several rows, as AppKit does it: a plain click selects only that row,
   shift extends from the anchor row, control (Command on a Mac) toggles the row */
- (NSIndexSet *)_peerSelectionForClickOnRow:(NSInteger)row modifiers:(NSEventModifierFlags)modifiers {
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSInteger anchor = _anchorRow;
    if (modifiers & NSEventModifierFlagShift && anchor >= 0) {
        NSInteger lo = anchor < row ? anchor : row, hi = anchor < row ? row : anchor;
        for (NSInteger i = lo; i <= hi; i++) [rows addIndex:(NSUInteger)i];
    } else if (modifiers & NSEventModifierFlagCommand) {
        NSIndexSet *selected = [self selectedRowIndexes];
        for (NSUInteger i = selected.firstIndex; i != (NSUInteger)NSNotFound; i = [selected indexGreaterThanIndex:i]) {
            if ((NSInteger)i != row) [rows addIndex:i];
        }
        if (![selected containsIndex:(NSUInteger)row]) [rows addIndex:(NSUInteger)row];
        _anchorRow = row;
    } else {
        [rows addIndex:(NSUInteger)row];
        _anchorRow = row;
    }
    return rows;
}

- (void)_peerApplyClickSelection:(NSIndexSet *)rows {
    [self _setSelection:rows extend:NO];
}

- (void)_peerSelectionChanged {
    if (self.delegate && [self.delegate respondsToSelector:@selector(tableViewSelectionDidChange:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSTableViewSelectionDidChangeNotification" object:self];
        [self.delegate tableViewSelectionDidChange:n];
    }
}

- (void)_peerRowActivated {
    id target = self.target;
    SEL act = self.doubleAction ? self.doubleAction : self.action;
    if (target && act) {
        IMP imp = class_getMethodImplementation(object_getClass(target), act);
        if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, self);
    }
}

- (void)_peerDisclosureClickedForRow:(NSInteger)row {
    (void)row; /* an outline's */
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

- (id)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    (void)makeIfNecessary;
    /* There are no row views kept; the answer holds the row's first cell view */
    if (row < 0 || (NSUInteger)row >= _rowViews.count) return nil;
    NSTableRowView *rowView = [[NSTableRowView alloc] init];
    rowView._firstCellView = _rowViews[(NSUInteger)row];
    return rowView;
}

- (NSInteger)rowForView:(NSView *)view {
    CRViewPeer w = view ? [view _peer] : NULL;
    if (!w || !_peer) return -1;
    return _crb_table_row_for_view(_peer, w);
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    return _peer ? _crb_table_row_at_point(_peer, point.x, point.y) : -1;
}

- (void)scrollRowToVisible:(NSInteger)row {
    if (!_peer || row < 0) return;
    _crb_table_scroll_row_to_visible(_peer, row);
}

- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner {
    (void)identifier;
    (void)owner;
    return nil;
}

- (NSInteger)clickedRow { return [self selectedRow]; }
- (NSInteger)clickedColumn { return 0; }

/* --- Drag and drop ---
   Source: a press and a move on a row (the backend reports them) starts a dragging session of the table's selected
   rows when the data source can write them (-pasteboardWriterForRow: or the legacy -writeRowsWithIndexes:...). A press
   on a row which is not selected drags that row alone. The table is the session's source.
   Destination: the table is a drop site for the types it registered (registerForDraggedTypes:); the drop target comes
   from the pointer: the middle of a row is "on" it, the edges are "above" it (the lower edge: above the next row), the
   space after the last row is above the row after it. The data source validates (it may retarget with
   -setDropRow:dropOperation:), the answer other than None shows the feedback (a mark on the row), and a drop calls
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
    if (!_peer) return NO;
    NSPoint tp = [self convertPoint:wp fromView:nil];
    BOOL above = NO;
    if (!_crb_table_locate_point(_peer, tp.x, tp.y, row, fraction, &above)) return NO;
    if (*row < 0 && _rowCount > 0) {
        *row = above ? 0 : _rowCount - 1;
        *fraction = above ? 0.0 : 2.0; /* above the first row, or below the last one */
    }
    return YES;
}

- (void)_dndShowRow:(NSInteger)row kind:(CRTableDrop)kind {
    if (!_crb_table_has_list(_peer)) return;
    if (_hlKind != CRTableDropNone) _crb_table_mark_drop(_peer, _hlRow, _hlKind, NO);
    _hlKind = CRTableDropNone;
    if (kind == CRTableDropNone || _draggingDestinationFeedbackStyle == NSTableViewDraggingDestinationFeedbackStyleNone) return;
    if (!_crb_table_mark_drop(_peer, row, kind, YES)) return;
    _hlRow = row;
    _hlKind = kind;
}

/* the feedback of the current (retargeted) proposal */
- (void)_dndHighlightProposal {
    if (_dropOperation == NSTableViewDropOn) {
        [self _dndShowRow:_dropRow kind:(_dropRow < 0 || _dropRow >= _rowCount) ? CRTableDropWholeTable : CRTableDropOnRow];
    } else if (_rowCount == 0) {
        [self _dndShowRow:-1 kind:CRTableDropWholeTable];
    } else if (_dropRow >= _rowCount) {
        [self _dndShowRow:_rowCount - 1 kind:CRTableDropBelowRow];
    } else {
        [self _dndShowRow:MAX(_dropRow, 0) kind:CRTableDropAboveRow];
    }
}

- (void)_dndClear {
    [self _dndShowRow:-1 kind:CRTableDropNone];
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
        [self _dndShowRow:-1 kind:CRTableDropNone];
        return NSDragOperationNone;
    }
    [self _dndProposeForRow:row fraction:f];
    NSDragOperation op = [self _dndCallValidate:info];
    _lastDropOp = op;
    if (op == NSDragOperationNone) {
        [self _dndShowRow:-1 kind:CRTableDropNone];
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
    if (!_crb_table_has_list(_peer) || ![self _dndHasWriters]) return;
    _pressRow = _crb_table_row_at_list_y(_peer, y);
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

/* The items of the writers of the rows, each with the frame and the picture of its row */
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows {
    NSMutableArray<NSDraggingItem *> *items = [NSMutableArray array];
    if (rows.count == 0 || ![self _dndHasWriters]) return items;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        id<NSPasteboardWriting> w = [self _dndWriterForRow:(NSInteger)r];
        if (!w) continue;
        NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:w];
        NSRect b;
        if (_peer && _crb_table_row_frame(_peer, (NSInteger)r, &b)) {
            NSImage *picture = _crb_table_row_picture(_peer, (NSInteger)r, NSMakeSize(MIN(b.size.width, 360), b.size.height));
            [di setDraggingFrame:b contents:picture];
        }
        [items addObject:di];
    }
    return items;
}

/* Starts the drag of the rows: the writers' items (or what the legacy method put on the pasteboard) are on the drag
   pasteboard, the drag itself starts where the toolkit allows it. Returns the session (nil: nothing to drag). */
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
    for (_CRTableField *cell in _cellFields) {
        if (cell->_row == row && cell->_column == column) {
            [cell->_field _beginCellEditing];
            return;
        }
    }
}

@end
