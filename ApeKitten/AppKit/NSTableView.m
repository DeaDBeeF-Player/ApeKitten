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
#import <float.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* the data source and delegate methods of the editing of a table without views */
@interface NSObject (CRTableEditing)
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
@end

@interface NSTableColumn (CRTable)
- (void)_setTableView:(NSTableView *)table;
@end

@implementation CRTableRow
@end

/* The text of a cell of a table without views */
@interface _CRTableTextCell : NSView
@end

@implementation _CRTableTextCell
- (CRViewPeer)_createPeer {
    return _crb_table_text_create();
}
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

/* As in AppKit, the width stays between the least and the most */
- (void)setWidth:(CGFloat)width {
    width = MAX(MIN(width, _maxWidth), _minWidth);
    if (_width == width) return;
    _width = width;
    [_table _columnLayoutChanged];
}

- (void)setMinWidth:(CGFloat)minWidth {
    _minWidth = minWidth;
    if (_width < minWidth) self.width = minWidth;
}

- (void)setMaxWidth:(CGFloat)maxWidth {
    _maxWidth = maxWidth;
    if (_width > maxWidth) self.width = maxWidth;
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    BOOL filled = [_table _columnsFill];
    _hidden = hidden;
    /* as AppKit: when a column of those which filled the table is hidden, the others still fill it */
    if (hidden && filled) [_table _refitColumns];
    [_table _columnLayoutChanged];
}

- (instancetype)initWithIdentifier:(NSString *)identifier {
    self = [super init];
    if (self) {
        _identifier = identifier ? [identifier copy] : @"";
        _title = @"";
        _width = 100.0;
        _minWidth = 10.0;
        _maxWidth = FLT_MAX; /* as AppKit's */
        _resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    }
    return self;
}

@end

/* As in AppKit, an ordinary view: it places nothing by itself, its picture and text are subviews which the program
   places (by their frames, autoresizing masks or constraints) */
@implementation NSTableCellView
@end

/* Who hears of a background style, as measured on macOS: the cell views and the controls, with their cells, however
   deep in the row; no other view */
static void _cr_tell_background_style(NSView *view, NSBackgroundStyle style) {
    BOOL control = [view isKindOfClass:[NSControl class]];
    if ((control || [view isKindOfClass:[NSTableCellView class]]) &&
        [view respondsToSelector:@selector(setBackgroundStyle:)]) {
        [(NSTableCellView *)view setBackgroundStyle:style];
    }
    if (control) ((NSControl *)view).cell.backgroundStyle = style;
    if ([view isKindOfClass:[NSTextField class]]) {
        [(NSTextField *)view _setOnEmphasizedBackground:style == NSBackgroundStyleEmphasized];
    }
    for (NSView *subview in [view.subviews copy]) _cr_tell_background_style(subview, style);
}

@implementation NSTableHeaderView
@end

/* A row: it gives each cell view the frame of its column, which resizes the cell's subviews as their autoresizing
   masks and constraints say */
@implementation NSTableRowView

- (BOOL)isFlipped { return YES; }

- (NSBackgroundStyle)interiorBackgroundStyle {
    return self.selected && self.emphasized ? NSBackgroundStyleEmphasized : NSBackgroundStyleNormal;
}

/* The cells hear of the style which the selection gives their background, as in AppKit, when it changes */
- (void)_tellCellsTheStyle {
    NSBackgroundStyle style = self.interiorBackgroundStyle;
    if (_styleTold && style == _toldStyle) return;
    _styleTold = YES;
    _toldStyle = style;
    if (_cells) {
        for (NSView *cell in [_cells copy]) {
            if (cell->_superview == self) _cr_tell_background_style(cell, style);
        }
    } else {
        for (NSView *cell in [self.subviews copy]) _cr_tell_background_style(cell, style);
    }
}

- (void)setSelected:(BOOL)selected {
    _selected = selected;
    [self _tellCellsTheStyle];
}

- (void)setEmphasized:(BOOL)emphasized {
    _emphasized = emphasized;
    [self _tellCellsTheStyle];
}

/* A view which comes into the row hears of the style at once */
- (void)didAddSubview:(NSView *)subview {
    if (!_cells) { /* (the cells of the old table are told with the row's) */
        _cr_tell_background_style(subview, self.interiorBackgroundStyle);
    }
}

- (void)_crSetSelected:(BOOL)selected emphasized:(BOOL)emphasized {
    self.selected = selected;
    self.emphasized = emphasized;
}

- (void)_addCell:(NSView *)cell column:(NSUInteger)column {
    if (!_cells) {
        _cells = [NSMutableArray array];
        _cellColumns = [NSMutableArray array];
    }
    [self addSubview:cell];
    [_cells addObject:cell];
    [_cellColumns addObject:@(column)];
}

- (id)viewAtColumn:(NSInteger)column {
    for (NSUInteger i = 0; i < _cells.count; i++) {
        if (_cellColumns[i].integerValue == column) return _cells[i];
    }
    return nil;
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    (void)W;
    (void)H;
    NSTableView *table = _table;
    if (!table) { /* a row of the outline: its cells have frames of their own, which the row places */
        for (NSView *cell in _subviews) {
            NSRect frame = cell->_designFrame;
            [cell _allocateInParentX:(int)lround(frame.origin.x) y:(int)lround(frame.origin.y)
                               width:(int)lround(frame.size.width) height:(int)lround(frame.size.height)];
        }
        return;
    }
    for (NSUInteger i = 0; i < _cells.count; i++) {
        NSView *cell = _cells[i];
        NSUInteger column = _cellColumns[i].unsignedIntegerValue;
        if (cell->_superview != self) continue; /* the delegate has given it to another row */
        BOOL hidden = column < table->_columns.count && table->_columns[column].hidden;
        if (hidden != cell.hidden) cell.hidden = hidden;
        if (hidden) continue;
        NSRect frame = [table _cellFrameForColumn:column row:_row];
        if (!NSEqualRects(cell->_designFrame, frame)) cell.frame = frame;
        [cell _allocateInParentX:(int)lround(frame.origin.x) y:(int)lround(frame.origin.y)
                           width:(int)lround(frame.size.width) height:(int)lround(frame.size.height)];
    }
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

@synthesize rowHeight = _rowHeight;

- (CRViewPeer)_createPeer {
    /* The outline (NSOutlineView.m) is an ordinary view which draws its rows and keeps views for those which show; the
       table will be too (N179), and this is then the one place which goes */
    if ([self isKindOfClass:[NSOutlineView class]]) return [super _createPeer];
    return _crb_table_create((__bridge void *)self);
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
        _rowHeight = 24.0;
        _intercellSpacing = NSMakeSize(17.0, 0.0);
        _columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    }
    return self;
}

/* A table in a scroll view which already has a size keeps its columns as they are while they leave room in it */
- (void)_setSuperview:(NSView *)sv {
    [super _setSuperview:sv];
    if ([sv isKindOfClass:[NSScrollView class]]) _designedClipWidth = sv.frame.size.width;
}

/* --- Geometry, as AppKit's (measured on macOS) ---
   The columns lie between margins which the table's style gives, intercellSpacing.width apart; a cell is as wide as
   its column. Rows are rowHeight (or what the delegate says) plus intercellSpacing.height apart, with the cell in the
   middle of its row. Nothing depends on what the cells hold. */

- (NSInteger)_effectiveStyle {
    if (_style != NSTableViewStyleAutomatic) return _style;
    return _selectionHighlightStyle == NSTableViewSelectionHighlightStyleSourceList ? NSTableViewStyleSourceList
                                                                                    : NSTableViewStyleInset;
}

- (void)_getMarginsLeft:(CGFloat *)left right:(CGFloat *)right vertical:(CGFloat *)vertical {
    switch ([self _effectiveStyle]) {
        case NSTableViewStyleFullWidth: *left = 6; *right = 6; *vertical = 0; break;
        case NSTableViewStylePlain: *left = 8; *right = 9; *vertical = 0; break;
        case NSTableViewStyleSourceList: *left = 16; *right = 16; *vertical = 10; break;
        default: *left = 16; *right = 16; *vertical = _headerView ? 5 : 10; break;
    }
}

/* The default row size style follows the system's size of sidebar icons (medium here) */
- (CGFloat)rowHeight {
    if (_rowSizeStyle != NSTableViewRowSizeStyleDefault) return _rowHeight;
    return [self _effectiveStyle] == NSTableViewStyleSourceList ? 32.0 : 24.0;
}

- (void)setRowHeight:(CGFloat)rowHeight {
    _rowHeight = rowHeight;
    [self _columnLayoutChanged];
}

- (void)setIntercellSpacing:(NSSize)intercellSpacing {
    _intercellSpacing = intercellSpacing;
    [self _columnLayoutChanged];
}

- (void)setRowSizeStyle:(NSInteger)rowSizeStyle {
    _rowSizeStyle = rowSizeStyle;
    [self _columnLayoutChanged];
}

- (void)setStyle:(NSInteger)style {
    _style = style;
    [self _columnLayoutChanged];
}

- (CGFloat)_heightOfRow:(NSInteger)r {
    id delegate = _delegate;
    if ([delegate respondsToSelector:@selector(tableView:heightOfRow:)]) {
        return [delegate tableView:self heightOfRow:r];
    }
    return self.rowHeight;
}

/* The x of a column's cells */
- (CGFloat)_xOfColumn:(NSUInteger)column {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    for (NSUInteger i = 0; i < column && i < _columns.count; i++) {
        if (!_columns[i].hidden) left += _columns[i].width + _intercellSpacing.width;
    }
    return left;
}

/* All columns and margins */
- (CGFloat)_columnsWidth {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    CGFloat width = left + right;
    NSUInteger shown = 0;
    for (NSTableColumn *column in _columns) {
        if (column.hidden) continue;
        width += column.width + (shown++ ? _intercellSpacing.width : 0.0);
    }
    return width;
}

- (NSRect)_cellFrameForColumn:(NSUInteger)column row:(NSInteger)r {
    CGFloat width;
    if (column < _columns.count) {
        width = _columns[column].width;
    } else {
        CGFloat left, right, vertical;
        [self _getMarginsLeft:&left right:&right vertical:&vertical];
        width = MAX(_visibleWidth, [self _columnsWidth]) - left - right; /* a table without columns */
    }
    return NSMakeRect([self _xOfColumn:column], floor(_intercellSpacing.height / 2.0), MAX(width, 0.0),
                      [self _heightOfRow:r]);
}

- (NSRect)frameOfCellAtColumn:(NSInteger)column row:(NSInteger)row {
    NSRect rowFrame;
    if (column < 0 || (NSUInteger)column >= _columns.count || _columns[(NSUInteger)column].hidden || !_peer ||
        !_crb_table_row_frame(_peer, row, &rowFrame)) {
        return NSZeroRect;
    }
    NSRect frame = [self _cellFrameForColumn:(NSUInteger)column row:row];
    frame.origin.y += rowFrame.origin.y;
    return frame;
}

- (NSView *)_newTextCell:(NSString *)text font:(NSFont *)font {
    _CRTableTextCell *cell = [[_CRTableTextCell alloc] initWithFrame:NSZeroRect];
    _crb_table_text_set([cell _peer], text, font);
    return cell;
}

- (NSTableRowView *)_newRowViewForRow:(NSInteger)r {
    NSTableRowView *view = [self _delegateRowViewForRow:r] ?: [[NSTableRowView alloc] initWithFrame:NSZeroRect];
    view->_table = self;
    view->_row = r;
    [view _setSuperview:self];
    return view;
}

- (NSTableRowView *)_delegateRowViewForRow:(NSInteger)r {
    id<NSTableViewDelegate> delegate = _delegate;
    return [delegate respondsToSelector:@selector(tableView:rowViewForRow:)] ? [delegate tableView:self rowViewForRow:r]
                                                                             : nil;
}

- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows {
    id<NSTableViewDelegate> delegate = _delegate;
    return [delegate respondsToSelector:@selector(tableView:selectionIndexesForProposedSelection:)]
        ? [delegate tableView:self selectionIndexesForProposedSelection:rows]
        : rows;
}

/* --- Column widths ---
   As AppKit does: the columns do not follow the table by themselves. When the width the table is seen in changes, and
   the columns filled the old one or do not fit the new one, those which columnAutoresizingStyle names take up the
   difference, within their least and most. */

- (NSArray<NSTableColumn *> *)_autoresizableColumns {
    NSMutableArray<NSTableColumn *> *columns = [NSMutableArray array];
    for (NSTableColumn *column in _columns) {
        if (!column.hidden) [columns addObject:column];
    }
    switch (_columnAutoresizingStyle) {
        case NSTableViewNoColumnAutoresizing:
            [columns removeAllObjects];
            break;
        case NSTableViewReverseSequentialColumnAutoresizingStyle:
        case NSTableViewUniformColumnAutoresizingStyle:
            break;
        case NSTableViewSequentialColumnAutoresizingStyle:
            for (NSUInteger i = 0, n = columns.count; i < n / 2; i++) {
                NSTableColumn *column = columns[i];
                columns[i] = columns[n - 1 - i];
                columns[n - 1 - i] = column;
            }
            break;
        case NSTableViewFirstColumnOnlyAutoresizingStyle:
            while (columns.count > 1) [columns removeLastObject];
            break;
        default:
            while (columns.count > 1) [columns removeObjectAtIndex:0];
            break;
    }
    for (NSUInteger i = columns.count; i > 0; i--) {
        if (!(columns[i - 1].resizingMask & NSTableColumnAutoresizingMask)) [columns removeObjectAtIndex:i - 1];
    }
    return columns;
}

- (void)_distributeWidth:(CGFloat)delta {
    NSMutableArray<NSTableColumn *> *columns = [NSMutableArray arrayWithArray:[self _autoresizableColumns]];
    BOOL uniform = _columnAutoresizingStyle == NSTableViewUniformColumnAutoresizingStyle;
    while (columns.count > 0 && fabs(delta) > 0.01) {
        CGFloat share = uniform ? delta / (CGFloat)columns.count : delta;
        NSTableColumn *first = columns[0];
        for (NSUInteger i = 0, n = uniform ? columns.count : 1; i < n; i++) {
            NSTableColumn *column = columns[i];
            CGFloat old = column.width;
            column.width = old + share;
            delta -= column.width - old;
        }
        /* those at a limit take no more */
        for (NSUInteger i = columns.count; i > 0; i--) {
            NSTableColumn *column = columns[i - 1];
            if (delta < 0 ? column.width <= column.minWidth : column.width >= column.maxWidth) {
                [columns removeObjectAtIndex:i - 1];
            }
        }
        if (!uniform && columns.count > 0 && columns[0] == first) break;
    }
}

- (void)_fitColumns {
    _fitScheduled = NO;
    CGFloat width = _pendingVisibleWidth;
    if (width == _visibleWidth || _columns.count == 0) return;
    CGFloat old = _visibleWidth > 0 ? _visibleWidth : _designedClipWidth;
    CGFloat total = [self _columnsWidth];
    _visibleWidth = width;
    /* only a change of the width moves the columns: not the first layout at the size the scroll view had */
    if (width != old && (total >= old - 0.5 || total > width + 0.5)) [self _distributeWidth:width - total];
    [self _columnLayoutChanged];
}

/* Whether the columns take up all there is to see */
- (BOOL)_columnsFill {
    return _visibleWidth > 0 && [self _columnsWidth] >= _visibleWidth - 0.5;
}

- (void)_refitColumns {
    [self _distributeWidth:_visibleWidth - [self _columnsWidth]];
}

/* Applied from the main loop: the report comes from inside the toolkit's layout */
- (void)_peerVisibleWidthChanged:(CGFloat)width {
    if (width <= 1) return;
    _pendingVisibleWidth = width;
    if (_fitScheduled || width == _visibleWidth) return;
    _fitScheduled = YES;
    _crb_app_perform_when_idle(^{ [self _fitColumns]; });
}

- (void)setColumnAutoresizingStyle:(NSUInteger)columnAutoresizingStyle {
    _columnAutoresizingStyle = columnAutoresizingStyle;
    [self _columnLayoutChanged];
}

- (void)sizeLastColumnToFit {
    CGFloat visible = _visibleWidth > 0 ? _visibleWidth : self.frame.size.width;
    for (NSUInteger i = _columns.count; i > 0; i--) {
        NSTableColumn *column = _columns[i - 1];
        if (column.hidden) continue;
        column.width += visible - [self _columnsWidth];
        return;
    }
}

/* --- Columns and header --- */

- (void)_pushColumns {
    if (!_peer) return;
    NSUInteger count = _columns.count;
    CRTableColumnLayout *layout = count ? calloc(count, sizeof(*layout)) : NULL;
    for (NSUInteger i = 0; i < count; i++) {
        layout[i].x = [self _xOfColumn:i];
        layout[i].width = _columns[i].width;
        layout[i].hidden = _columns[i].hidden;
    }
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    CRTableGeometry geometry = { 0 };
    geometry.spacing = _intercellSpacing.width;
    geometry.top = geometry.bottom = vertical;
    geometry.naturalWidth = [self _columnsWidth];
    /* The table can be as narrow as its columns at their least, so that they can follow it. Columns which are wider
       than a table that scrolls sideways keep their width. */
    CGFloat least = geometry.naturalWidth;
    for (NSTableColumn *column in [self _autoresizableColumns]) least -= MAX(column.width - column.minWidth, 0.0);
    NSScrollView *scroll = self.enclosingScrollView;
    BOOL scrolls = scroll.hasHorizontalScroller && _visibleWidth > 0 && geometry.naturalWidth > _visibleWidth + 0.5;
    geometry.requestWidth = scrolls ? geometry.naturalWidth : least;
    _crb_table_set_columns(_peer, layout, count, geometry);
    free(layout);
}

/* The width or visibility of a column changed (or columns came or went, or the geometry): the title and the cells
   follow */
- (void)_columnLayoutChanged {
    if (!_peer) return;
    [self _pushColumns];
    _crb_table_apply_columns(_peer);
    [self _layoutRows];
}

- (void)_layoutRows {
    for (NSUInteger r = 0; r < _rowViews.count; r++) {
        _crb_table_set_row_height(_peer, (NSInteger)r,
                                  [self _heightOfRow:(NSInteger)r] + _intercellSpacing.height);
        CRViewPeer row = [_rowViews[r] _peer];
        if (row) _crb_view_queue_layout(row);
    }
}

- (void)noteHeightOfRowsWithIndexesChanged:(NSIndexSet *)indexSet {
    (void)indexSet;
    [self _columnLayoutChanged];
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
    [self _columnLayoutChanged]; /* the margin above the rows */
}

- (void)setUsesAlternatingRowBackgroundColors:(BOOL)flag {
    _usesAlternatingRowBackgroundColors = flag;
    if (_peer) _crb_table_set_striped(_peer, flag);
}

- (void)setSelectionHighlightStyle:(NSInteger)selectionHighlightStyle {
    _selectionHighlightStyle = selectionHighlightStyle;
    if (_peer) _crb_table_set_source_list(_peer, selectionHighlightStyle == NSTableViewSelectionHighlightStyleSourceList);
    [self _columnLayoutChanged]; /* the style, and with it the margins */
}

/* The selection of the table which is the first responder is in the accent colour */
- (BOOL)becomeFirstResponder {
    BOOL became = [super becomeFirstResponder];
    if (became && _peer) _crb_table_set_emphasized(_peer, YES);
    return became;
}

- (BOOL)resignFirstResponder {
    BOOL resigned = [super resignFirstResponder];
    if (resigned && _peer) _crb_table_set_emphasized(_peer, NO);
    return resigned;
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

/* The rows are not among the subviews: a cell which has the focus is found in them */
- (NSView *)_deepestViewContainingPeer:(CRViewPeer)target {
    for (NSTableRowView *row in _rowViews) {
        NSView *found = [row _deepestViewContainingPeer:target];
        if (found) return found;
    }
    return [super _deepestViewContainingPeer:target];
}

/* The field of the cells of a row which is being edited */
static NSTextField *_cr_editing_field(NSView *view) {
    if ([view isKindOfClass:[NSTextField class]] && ((NSTextField *)view)->_cellEditing) return (NSTextField *)view;
    for (NSView *sub in view.subviews) {
        NSTextField *found = _cr_editing_field(sub);
        if (found) return found;
    }
    return nil;
}

- (void)_clearRows {
    if (!_crb_table_has_list(_peer)) return;
    /* as AppKit, an edit is committed before its row goes; the program may reload again then */
    NSTextField *editing = nil;
    for (NSTableRowView *row in _rowViews) {
        for (NSView *cell in row->_cells) {
            if (!editing) editing = _cr_editing_field(cell);
        }
    }
    [editing _endCellEditing];
    /* the cell views may be shown again, and live longer than the row */
    for (NSTableRowView *row in _rowViews) {
        for (NSView *cell in row->_cells) {
            if (cell->_superview == row) [cell removeFromSuperview];
        }
        row->_table = nil;
    }
    _crb_table_remove_rows(_peer);
    for (NSTableRowView *row in _rowViews) [row _setSuperview:nil];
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
        NSTableColumn *column = _columns[(NSUInteger)c];
        if (![source respondsToSelector:@selector(tableView:setObjectValue:forTableColumn:row:)] ||
            row >= [source numberOfRowsInTableView:self]) {
            return;
        }
        /* as AppKit: a value which was not changed is not set (Return sends the action for one too) */
        if ([source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)] &&
            [[field stringValue] isEqualToString:_cr_cell_value_string(
                [source tableView:self objectValueForTableColumn:column row:row]) ?: @""]) {
            return;
        }
        [source tableView:self setObjectValue:[field stringValue] forTableColumn:column row:row];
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
    /* removing the row which has the keyboard focus would lose it */
    BOOL focused = self.window.firstResponder == self;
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
    if (focused) [self.window makeFirstResponder:self];

    /* AppKit asks for the values when it draws, so a program may change them after -reloadData, in the same event.
       Read them again from the main loop. */
    if (!hasViewDelegate && rows > 0 && !_refreshScheduled) {
        _refreshScheduled = YES;
        _crb_app_perform_when_idle(^{ [self _refreshValues]; });
    }
}

- (CRTableRow *)_peerRow:(NSInteger)r {
    CRTableRow *row = [[CRTableRow alloc] init];
    NSTableRowView *rowView = [self _newRowViewForRow:r];
    [_rowViews addObject:rowView];
    row.view = rowView;
    row.height = [self _heightOfRow:r] + _intercellSpacing.height;
    BOOL hasViewDelegate = [self _hasViewDelegate];
    NSUInteger colCount = _columns.count > 0 ? _columns.count : 1;
    for (NSUInteger c = 0; c < colCount; c++) {
        NSTableColumn *col = _columns.count > 0 ? _columns[c] : nil;
        NSView *cellView = nil;
        if (hasViewDelegate) {
            cellView = [_delegate tableView:self viewForTableColumn:col row:r];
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
                cellView = tf;
            } else {
                cellView = [self _newTextCell:text font:_cr_cell_value_font(val)];
            }
        }
        if (cellView) [rowView _addCell:cellView column:c];
    }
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
    for (NSInteger r = 0; r < _rowCount && (NSUInteger)r < _rowViews.count; r++) {
        for (NSUInteger c = 0; c < _columns.count; c++) {
            NSView *cell = [_rowViews[(NSUInteger)r] viewAtColumn:(NSInteger)c];
            if (!cell) continue;
            id val = [source tableView:self objectValueForTableColumn:_columns[c] row:r];
            NSString *text = _cr_cell_value_string(val);
            if ([cell isKindOfClass:[_CRTableTextCell class]]) {
                _crb_table_text_set([cell _peer], text, _cr_cell_value_font(val));
            } else if ([cell isKindOfClass:[NSTextField class]] && !((NSTextField *)cell)->_cellEditing) {
                /* a field being edited keeps its text */
                [(NSTextField *)cell setStringValue:text];
            }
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
    return [self _delegateSelectionForProposed:rows];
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
    if (row < 0 || (NSUInteger)row >= _rowViews.count) return nil;
    return _rowViews[(NSUInteger)row];
}

- (NSView *)viewAtColumn:(NSInteger)column row:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    (void)makeIfNecessary;
    if (row < 0 || (NSUInteger)row >= _rowViews.count) return nil;
    return [_rowViews[(NSUInteger)row] viewAtColumn:column];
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

/* Edits a cell; its whole text gets selected */
- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(NSEvent *)event select:(BOOL)select {
    (void)event; (void)select;
    NSTextField *field = nil;
    for (_CRTableField *cell in _cellFields) {
        if (cell->_row == row && cell->_column == column) field = cell->_field;
    }
    if (!field && row >= 0 && (NSUInteger)row < _rowViews.count && column >= 0) {
        NSView *view = [_rowViews[(NSUInteger)row] viewAtColumn:column];
        if ([view isKindOfClass:[NSTextField class]]) field = (NSTextField *)view;
        else if ([view isKindOfClass:[NSTableCellView class]]) field = ((NSTableCellView *)view).textField;
    }
    [field _cellMapped];
    [field _beginCellEditing];
}

@end
