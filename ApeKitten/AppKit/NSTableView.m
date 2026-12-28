/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The table: columns, data source and delegate, geometry and the plain list model (rows 0 ... n - 1, fixed heights
   without any per row data, variable heights as one prefix sum array, the selection as an index set). The rows with
   their views, the mouse, the keys, drag and drop and drawing are the shared row machinery (_CRTableRows.m), on which the
   outline (NSOutlineView.m) sits with a tree model. NSTableColumn, NSTableCellView and NSTableRowView are here too. */

#import "_CRTables.h"
#import "backend/_crb_app.h"
#import <objc/runtime.h>
#import <float.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
/* The implementation of NSTableView is in two files: the row machinery is a category in _CRTableRows.m */
#pragma clang diagnostic ignored "-Wincomplete-implementation"

static NSEventModifierFlags g_defaultToggleSelectionModifierMask = NSEventModifierFlagCommand;

NSString *const NSTableViewSelectionDidChangeNotification = @"NSTableViewSelectionDidChangeNotification";
NSString *const NSTableViewColumnDidResizeNotification = @"NSTableViewColumnDidResizeNotification";
NSString *const NSTableViewColumnDidMoveNotification = @"NSTableViewColumnDidMoveNotification";

/* the data source and delegate methods of the editing of a table without views */
@interface NSObject (CRTableEditing)
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row;
@end

@interface NSTableColumn (CRTable)
- (void)_setTableView:(NSTableView *)table;
@end

@implementation _CRLiveRow
@end

@implementation NSTableColumn {
    __weak NSTableView *_table; /* the table the column is in, which lays its title and cells out again on a change */
}

- (void)_setTableView:(NSTableView *)table { _table = table; }

- (NSTableView *)tableView { return _table; }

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

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    [_table _rebuildHeader];
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    BOOL filled = [_table _columnsFill];
    _hidden = hidden;
    /* as AppKit: when a column of those which filled the table is hidden, the others still fill it */
    if (hidden && filled) [_table _refitColumns];
    [_table _columnLayoutChanged];
    [_table _contentChanged]; /* the rows have cells for the columns which show only */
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

/* As measured on macOS: a view which goes into a row with a style (the row itself, a cell, any view in a cell) hears it
   at once; a row with the normal style tells nothing */
void _CRTableRowTellAddedView(NSView *superview, NSView *view) {
    static Class rowClass;
    if (!rowClass) rowClass = [NSTableRowView class];
    for (NSView *v = superview; v; v = v->_superview) {
        if (![v isKindOfClass:rowClass]) continue;
        NSBackgroundStyle style = ((NSTableRowView *)v).interiorBackgroundStyle;
        if (style != NSBackgroundStyleNormal) _cr_tell_background_style(view, style);
        return;
    }
}

/* A row: it places its cell views at their frames (which the table sets), and tells them the background style */
@implementation NSTableRowView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) _clipsToBounds = YES; /* as in AppKit */
    return self;
}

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
    for (NSView *cell in [_cells copy]) {
        if (cell->_superview == self) _cr_tell_background_style(cell, style);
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

- (void)_addCell:(NSView *)cell column:(NSUInteger)column {
    if (!_cells) {
        _cells = [NSMutableArray array];
        _cellColumns = [NSMutableArray array];
    }
    [self addSubview:cell];
    [_cells addObject:cell];
    [_cellColumns addObject:@(column)];
    _cr_tell_background_style(cell, self.interiorBackgroundStyle);
    if ([cell isKindOfClass:[NSTextField class]]) [(NSTextField *)cell _cellTableChanged];
    if ([cell isKindOfClass:[NSTableCellView class]]) [((NSTableCellView *)cell).textField _cellTableChanged];
}

- (NSArray<NSView *> *)_takeCells {
    NSArray<NSView *> *cells = _cells ? [_cells copy] : @[];
    [_cells removeAllObjects];
    [_cellColumns removeAllObjects];
    _styleTold = NO;
    return cells;
}

- (void)_removeCell:(NSView *)cell {
    for (NSUInteger i = 0; i < _cells.count; i++) {
        if (_cells[i] != cell) continue;
        [_cells removeObjectAtIndex:i];
        [_cellColumns removeObjectAtIndex:i];
        [cell removeFromSuperview];
        return;
    }
}

- (id)viewAtColumn:(NSInteger)column {
    for (NSUInteger i = 0; i < _cells.count; i++) {
        if (_cellColumns[i].integerValue == column) return _cells[i];
    }
    return nil;
}

/* The cells have frames of their own, which the row places */
- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    (void)W;
    (void)H;
    for (NSView *cell in _subviews) {
        NSRect frame = cell->_designFrame;
        [cell _allocateInParentX:(int)lround(frame.origin.x) y:(int)lround(frame.origin.y)
                           width:(int)lround(frame.size.width) height:(int)lround(frame.size.height)];
    }
}

@end

@implementation NSTableView

@synthesize rowHeight = _rowHeight;

/* As in AppKit, rows count from the top: points converted to the table have their origin there, which is what
   -rowAtPoint: takes */
- (BOOL)isFlipped { return YES; }

- (BOOL)acceptsFirstResponder { return YES; }

- (void)dealloc {
    free(_offsets);
    [NSNotificationCenter.defaultCenter removeObserver:self];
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
    [self _tellLostSelection];
}

- (void)_scheduleReload {
    if (_reloadScheduled) return;
    _reloadScheduled = YES;
    __weak NSTableView *weakSelf = self;
    _crb_app_perform_when_idle(^{ [weakSelf _deferredReload]; });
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
        _headerView = [[NSTableHeaderView alloc] init];
        _headerView.tableView = self; /* (it shows when the table is in a scroll view, which places it) */
        _anchorRow = -1;
        _leadRow = -1;
        _selected = [NSMutableIndexSet indexSet];
        _live = [NSMutableArray array];
        _cellQueue = [NSMutableDictionary dictionary];
        _rowQueue = [NSMutableArray array];
        _clickedRow = -1;
        _clickedColumn = -1;
        _pressRowForDrag = -1;
        _deferredClickRow = -1;
        _hlRow = -1;
        _rowHeight = 24.0;
        _allowsEmptySelection = YES;
        _allowsColumnReordering = YES;
        _allowsColumnResizing = YES;
        _intercellSpacing = NSMakeSize(17.0, 0.0);
        _columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
        _toggleSelectionModifierMask = g_defaultToggleSelectionModifierMask;
    }
    return self;
}

+ (NSEventModifierFlags)defaultToggleSelectionModifierMask {
    return g_defaultToggleSelectionModifierMask;
}

+ (void)setDefaultToggleSelectionModifierMask:(NSEventModifierFlags)mask {
    g_defaultToggleSelectionModifierMask = mask;
}

/* A table in a scroll view which already has a size keeps its columns as they are while they leave room in it */
- (void)_moveToSuperview:(NSView *)sv leaves:(BOOL)leaves arrives:(BOOL)arrives {
    [super _moveToSuperview:sv leaves:leaves arrives:arrives];
    if ([sv isKindOfClass:[NSScrollView class]]) {
        _designedClipWidth = sv.frame.size.width;
        if (_style == NSTableViewStyleAutomatic) [self _heightsChanged]; /* the margins depend on the scroll view's border */
    }
}

/* --- Geometry, as AppKit's (measured on macOS) ---
   The columns lie between margins which the table's style gives, intercellSpacing.width apart; a cell is as wide as
   its column. Rows are rowHeight (or what the delegate says) plus intercellSpacing.height apart, with the cell in the
   middle of its row. Nothing depends on what the cells hold. */

- (NSInteger)_effectiveStyle {
    if (_style != NSTableViewStyleAutomatic) return _style;
    if (_selectionHighlightStyle == NSTableViewSelectionHighlightStyleSourceList) return NSTableViewStyleSourceList;
    /* (measured on macOS: a table in a scroll view with a border of any kind has the margins of full width, 6 and no
       space above the first row, not the inset ones; the plugin list of the settings is such a table) */
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll && scroll.borderType != 0) return NSTableViewStyleFullWidth;
    return NSTableViewStyleInset;
}

- (BOOL)_isSourceList {
    return [self _effectiveStyle] == NSTableViewStyleSourceList;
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
    [self _heightsChanged];
}

- (void)setIntercellSpacing:(NSSize)intercellSpacing {
    _intercellSpacing = intercellSpacing;
    [self _heightsChanged];
}

- (void)setRowSizeStyle:(NSInteger)rowSizeStyle {
    _rowSizeStyle = rowSizeStyle;
    [self _heightsChanged];
}

- (void)setStyle:(NSInteger)style {
    _style = style;
    [self _heightsChanged];
}

- (void)setSelectionHighlightStyle:(NSInteger)selectionHighlightStyle {
    _selectionHighlightStyle = selectionHighlightStyle;
    [self _heightsChanged]; /* the style, and with it the margins */
}

- (void)setUsesAlternatingRowBackgroundColors:(BOOL)flag {
    _usesAlternatingRowBackgroundColors = flag;
    [self setNeedsDisplay:YES];
}

- (void)setBackgroundColor:(NSColor *)backgroundColor {
    _backgroundColor = backgroundColor;
    [self setNeedsDisplay:YES];
}

- (void)setGridColor:(NSColor *)gridColor {
    _gridColor = gridColor;
    [self setNeedsDisplay:YES];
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

- (CGFloat)_requestWidth {
    CGFloat natural = [self _columnsWidth];
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll.documentView == self && _visibleWidth > 0 && natural > _visibleWidth + 0.5) return natural;
    CGFloat least = natural;
    for (NSTableColumn *column in [self _autoresizableColumns]) least -= MAX(column.width - column.minWidth, 0.0);
    return least;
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
    CGFloat spacing = _intercellSpacing.height;
    return NSMakeRect([self _xOfColumn:column], floor(spacing / 2.0), MAX(width, 0.0),
                      MAX([self _modelHeightOfRow:r] - spacing, 0.0));
}

- (NSRect)frameOfCellAtColumn:(NSInteger)column row:(NSInteger)row {
    [self _flushReload];
    if (row < 0 || row >= [self _modelRowCount] || column < 0 ||
        (NSUInteger)column >= MAX(_columns.count, (NSUInteger)1) ||
        (_columns.count > 0 && _columns[(NSUInteger)column].hidden)) {
        return NSZeroRect;
    }
    NSRect frame = [self _cellFrameForColumn:(NSUInteger)column row:row];
    frame.origin.y += [self _rowsTop] + [self _modelOffsetOfRow:row];
    return frame;
}

- (NSRect)rectOfRow:(NSInteger)row {
    [self _flushReload];
    if (row < 0 || row >= [self _modelRowCount]) return NSZeroRect;
    return [self _frameOfRow:row];
}

- (NSInteger)columnAtPoint:(NSPoint)point {
    return [self _columnAtX:point.x];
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
    /* only a change of the width moves the columns: not the first layout at the size the scroll view had, unless they are
       too wide by no more than a scroller is (measured on macOS: wider ones stay, and the table scrolls sideways) */
    BOOL fits = total <= width + 0.5, nearly = !fits && total <= width + 15.0;
    if (width != old ? total >= old - 0.5 || !fits : nearly) [self _distributeWidth:width - total];
    [self _columnLayoutChanged];
}

/* Whether the columns take up all there is to see */
- (BOOL)_columnsFill {
    return _visibleWidth > 0 && [self _columnsWidth] >= _visibleWidth - 0.5;
}

- (void)_refitColumns {
    [self _distributeWidth:_visibleWidth - [self _columnsWidth]];
}

/* As in AppKit the columns follow at once, inside of the layout which changes the width: the table is laid out and painted
   once for it. Only the first width waits for the main loop, when the program has made all the columns. */
- (void)_peerVisibleWidthChanged:(CGFloat)width {
    if (width <= 1) return;
    _pendingVisibleWidth = width;
    if (_visibleWidth > 0) {
        [self _fitColumns];
        return;
    }
    if (_fitScheduled || width == _visibleWidth) return;
    _fitScheduled = YES;
    __weak NSTableView *weakSelf = self;
    _crb_app_perform_when_idle(^{ [weakSelf _fitColumns]; });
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

- (NSTableHeaderView *)headerView { return _headerView; }

- (void)setHeaderView:(NSTableHeaderView *)headerView {
    if (_headerView == headerView) return;
    [_headerView removeFromSuperview];
    _headerView = headerView;
    _headerView.tableView = self;
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll.documentView == self) [scroll _tableHeaderChanged];
    [self _heightsChanged]; /* the margin above the rows, and how much of the scroll view is left for them */
}

/* All that shows, with the part above the first row which is under the header */
- (NSRect)_crShownRect {
    return _headerView && self.enclosingScrollView.documentView == self ? [self _visibleRect] : [super _crShownRect];
}

/* The columns or their titles changed: the header is drawn again, and the places where it resizes are others */
- (void)_rebuildHeader {
    if (_headerView) _headerView->_cursorRectsValid = NO;
    [_headerView setNeedsDisplay:YES];
}

- (void)setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    _allowsMultipleSelection = allowsMultipleSelection;
}

- (NSArray<NSTableColumn *> *)tableColumns { return [_columns copy]; }

- (NSTableColumn *)tableColumnWithIdentifier:(NSString *)identifier {
    for (NSTableColumn *column in _columns) {
        if ([column.identifier isEqualToString:identifier]) return column;
    }
    return nil;
}

- (NSInteger)columnWithIdentifier:(NSString *)identifier {
    for (NSUInteger i = 0; i < _columns.count; i++) {
        if ([_columns[i].identifier isEqualToString:identifier]) return (NSInteger)i;
    }
    return -1;
}

- (NSInteger)numberOfColumns { return (NSInteger)_columns.count; }

- (void)addTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn) {
        [_columns addObject:tableColumn];
        [tableColumn _setTableView:self];
        [self _rebuildHeader];
        if (_loaded) [self _contentChanged];
        [self _columnLayoutChanged]; /* the column that was last no longer fills the table */
    }
}

- (void)removeTableColumn:(NSTableColumn *)tableColumn {
    if (tableColumn && [_columns containsObject:tableColumn]) {
        [tableColumn _setTableView:nil];
        [_columns removeObject:tableColumn];
        /* the cells of the removed column are rebuilt with the rows, as for any other change of the columns */
        [self _rebuildHeader];
        if (_loaded) [self _contentChanged];
        [self _columnLayoutChanged];
    }
}

- (void)moveColumn:(NSInteger)oldIndex toColumn:(NSInteger)newIndex {
    if (oldIndex < 0 || newIndex < 0 || (NSUInteger)oldIndex >= _columns.count || (NSUInteger)newIndex >= _columns.count ||
        oldIndex == newIndex) {
        return;
    }
    NSTableColumn *column = _columns[(NSUInteger)oldIndex];
    [_columns removeObjectAtIndex:(NSUInteger)oldIndex];
    [_columns insertObject:column atIndex:(NSUInteger)newIndex];
    [self _rebuildHeader];
    if (_loaded) [self _contentChanged];
    [self _columnLayoutChanged];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSTableViewColumnDidMoveNotification object:self
                                                      userInfo:@{@"NSOldColumn": @(oldIndex), @"NSNewColumn": @(newIndex)}];
}

/* --- The plain list model --- */

- (NSInteger)numberOfRows {
    [self _flushReload];
    return [self _modelRowCount];
}

- (NSInteger)_modelRowCount { return _rowCount; }

- (CGFloat)_modelHeightOfRow:(NSInteger)row {
    if (row < 0 || row >= _rowCount) return 0.0;
    return _offsets ? _offsets[row + 1] - _offsets[row] : _fixedHeight;
}

- (CGFloat)_modelOffsetOfRow:(NSInteger)row {
    if (row <= 0) return 0.0;
    if (row > _rowCount) row = _rowCount;
    return _offsets ? _offsets[row] : (CGFloat)row * _fixedHeight;
}

- (NSInteger)_modelRowAtOffset:(CGFloat)offset {
    if (offset < 0.0 || _rowCount == 0 || offset >= [self _modelTotalHeight]) return -1;
    if (!_offsets) return MIN((NSInteger)floor(offset / _fixedHeight), _rowCount - 1);
    NSInteger lo = 0, hi = _rowCount - 1;
    while (lo < hi) { /* the last row which starts at or above the offset */
        NSInteger mid = lo + (hi - lo + 1) / 2;
        if (_offsets[mid] <= offset) lo = mid; else hi = mid - 1;
    }
    return lo;
}

- (CGFloat)_modelTotalHeight {
    return _offsets ? _offsets[_rowCount] : (CGFloat)_rowCount * _fixedHeight;
}

- (BOOL)_modelRowIsGroup:(NSInteger)row {
    id delegate = _delegate;
    return [delegate respondsToSelector:@selector(tableView:isGroupRow:)] && [delegate tableView:self isGroupRow:row];
}

- (BOOL)_modelRowSelected:(NSInteger)row {
    return row >= 0 && [_selected containsIndex:(NSUInteger)row];
}

- (NSInteger)_modelNumberOfSelected { return (NSInteger)_selected.count; }

- (BOOL)_modelRowCanDrag:(NSInteger)row { (void)row; return YES; }

/* The heights of the rows: what the delegate says, or one height for all (no data per row then) */
- (void)_rebuildListHeights {
    free(_offsets);
    _offsets = NULL;
    [_newRows removeAllIndexes];
    CGFloat spacing = _intercellSpacing.height;
    _fixedHeight = MAX(self.rowHeight + spacing, 1.0);
    id delegate = _delegate;
    if (_rowCount > 0 && [delegate respondsToSelector:@selector(tableView:heightOfRow:)]) {
        _offsets = malloc(((size_t)_rowCount + 1) * sizeof(CGFloat));
        if (!_offsets) return;
        CGFloat y = 0.0;
        for (NSInteger r = 0; r < _rowCount; r++) {
            _offsets[r] = y;
            CGFloat height = [delegate tableView:self heightOfRow:r] + spacing; /* (MAX would ask twice) */
            y += MAX(height, 1.0);
        }
        _offsets[_rowCount] = y;
    }
}

/* The heights after rows came, went or moved: the rows which were there keep theirs, one which came has the height all
   rows have by default until _askHeightsOfNewRows. gone: rows as they were, came: rows as they are; both hold one row
   when a row moves. */
- (void)_changeListHeightsForRowsGone:(NSIndexSet *)gone came:(NSIndexSet *)came count:(NSInteger)count {
    CGFloat *offsets = NULL;
    if (count > 0 && [_delegate respondsToSelector:@selector(tableView:heightOfRow:)]) {
        offsets = malloc(((size_t)count + 1) * sizeof(CGFloat));
    }
    if (offsets) {
        CGFloat added = gone.count && came.count ? [self _modelHeightOfRow:(NSInteger)gone.firstIndex]
                                                 : MAX(self.rowHeight + _intercellSpacing.height, 1.0);
        CGFloat y = 0.0;
        NSInteger old = 0;
        for (NSInteger r = 0; r < count; r++) {
            offsets[r] = y;
            if ([came containsIndex:(NSUInteger)r]) {
                y += added;
                continue;
            }
            while ([gone containsIndex:(NSUInteger)old]) old++;
            y += [self _modelHeightOfRow:old++];
        }
        offsets[count] = y;
    }
    free(_offsets);
    _offsets = offsets;
}

- (void)_askHeightsOfNewRows {
    if (_newRows.count == 0) return;
    NSIndexSet *rows = [_newRows copy];
    [_newRows removeAllIndexes];
    id delegate = _delegate;
    if (!_offsets || ![delegate respondsToSelector:@selector(tableView:heightOfRow:)]) return;
    NSInteger first = (NSInteger)rows.firstIndex;
    CGFloat y = _offsets[first], top = y;
    for (NSInteger r = first; r < _rowCount; r++) {
        CGFloat height = _offsets[r + 1] - top;
        top = _offsets[r + 1];
        if ([rows containsIndex:(NSUInteger)r]) {
            height = [delegate tableView:self heightOfRow:r] + _intercellSpacing.height; /* (MAX would ask twice) */
            height = MAX(height, 1.0);
        }
        y += height;
        _offsets[r + 1] = y;
    }
}

- (void)_heightsChanged {
    if (_loaded) {
        [self _rebuildListHeights];
        [self _contentChanged];
    } else {
        _fixedHeight = MAX(self.rowHeight + _intercellSpacing.height, 1.0);
    }
    [self _columnLayoutChanged];
}

- (void)noteHeightOfRowsWithIndexesChanged:(NSIndexSet *)indexSet {
    (void)indexSet;
    [self _flushReload];
    if (!_loaded) return;
    [self _rebuildListHeights];
    [self _contentChanged];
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
- (NSIndexSet *)_clampedSelection:(NSIndexSet *)indexes {
    NSMutableIndexSet *keep = [NSMutableIndexSet indexSet];
    if (!indexes || indexes.count == 0 || _rowCount <= 0) return keep;
    for (NSUInteger i = indexes.firstIndex; i != (NSUInteger)NSNotFound; i = [indexes indexGreaterThanIndex:i]) {
        [keep addIndex:MIN(i, (NSUInteger)_rowCount - 1)];
    }
    return keep;
}

- (void)reloadData {
    NSIndexSet *pendingSel = [self _takePendingSelectionAndCancelScheduledReload];
    NSIndexSet *oldSel = pendingSel ?: [_selected copy];
    _rowsChanging = NO; /* (the data source has the rows which are to be shown now) */
    /* as AppKit, an edit is committed before its row goes */
    NSInteger editedRow = -1, editedColumn = -1;
    if ([self _locateEditedRow:&editedRow column:&editedColumn]) [self.window makeFirstResponder:self];
    [self _recycleAllRows];
    if (!_dataSource) {
        _rowCount = 0;
        _loaded = NO;
        [_selected removeAllIndexes];
        [self _contentChanged];
        return;
    }
    _rowCount = [_dataSource respondsToSelector:@selector(numberOfRowsInTableView:)]
        ? MAX([_dataSource numberOfRowsInTableView:self], 0) : 0;
    _loaded = YES;
    [self _rebuildListHeights];
    NSIndexSet *wanted = [self _clampedSelection:oldSel];
    BOOL changed = ![wanted isEqualToIndexSet:_selected];
    [_selected removeAllIndexes];
    [_selected addIndexes:wanted];
    if (_leadRow >= _rowCount || ![_selected containsIndex:(NSUInteger)MAX(_leadRow, 0)]) _leadRow = -1;
    if (_anchorRow >= _rowCount) _anchorRow = -1;
    _clickedRow = -1;
    [self _contentChanged];
    if (changed && pendingSel == nil && oldSel.count != wanted.count) [self _postSelectionChanged];
}

/* As AppKit: only the cells of these columns of these rows are made again (asked of the delegate, with the values the
   data source has now); the other cells and the row views stay */
- (void)reloadDataForRowIndexes:(NSIndexSet *)rowIndexes columnIndexes:(NSIndexSet *)columnIndexes {
    [self _flushReload];
    if (!_loaded || rowIndexes.count == 0 || columnIndexes.count == 0) return;
    [self _updateRowsIfNeeded];
    [self _remakeCellsOfRows:rowIndexes columns:columnIndexes];
}

- (void)beginUpdates {
    _updatesDepth++;
}

- (void)endUpdates {
    if (_updatesDepth > 0) _updatesDepth--;
    if (_updatesDepth > 0) return;
    if (_updatesDirty) {
        _updatesDirty = NO;
        [self setNeedsDisplay:YES];
    }
    _rowsChanging = NO;
    /* a reload which waits reads the rows from the main loop: the data may still follow the changes of the rows */
    if (_reloadScheduled) return;
    [self _updateRows];
    [self _tellLostSelection];
}

- (void)_tellLostSelection {
    if (!_selectionLost) return;
    _selectionLost = NO;
    [self _postSelectionChanged];
}

static NSMutableIndexSet *mapped_rows(NSIndexSet *rows, NSInteger (^map)(NSInteger row)) {
    NSMutableIndexSet *moved = [NSMutableIndexSet indexSet];
    for (NSUInteger i = rows.firstIndex; rows.count && i != (NSUInteger)NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        NSInteger r = map((NSInteger)i);
        if (r >= 0) [moved addIndex:(NSUInteger)r];
    }
    return moved;
}

/* Rows went (gone, as they were numbered), came (as they are numbered now), or one row moved (both). map gives the new
   row of an old one, -1 for one which went.
   As AppKit (measured on macOS) the table counts for itself: the data source is not asked for its number of rows, since
   a program may change its data before it tells the table or after it. The rows which are there keep their views and
   heights, and the delegate is asked for those of the new rows at the last endUpdates, or at once without updates. The
   selection moves with its rows, which is told only when a selected row went. */
- (void)_rowsGone:(NSIndexSet *)gone came:(NSIndexSet *)came map:(NSInteger (^)(NSInteger row))map {
    NSMutableIndexSet *selected = mapped_rows(_selected, map);
    if (selected.count != _selected.count) _selectionLost = YES;
    if (_reloadScheduled) {
        if (_pendingSelection) _selectionLost = NO; /* (the selection which waits is told when it is made) */
        /* the reload will read the rows as they are then */
        if (_pendingSelection) _pendingSelection = mapped_rows(_pendingSelection, map);
        else _selected = selected;
        return;
    }
    if (!_loaded) return;
    NSInteger count = _rowCount - (NSInteger)gone.count + (NSInteger)came.count;
    [self _changeListHeightsForRowsGone:gone came:came count:count];
    _newRows = mapped_rows(_newRows, map);
    if (_offsets && gone.count == 0) [_newRows addIndexes:came];
    _rowCount = count;
    _selected = selected;
    _leadRow = -1;
    _anchorRow = -1;
    if (_updatesDepth > 0) _rowsChanging = YES;
    [self _remapLiveRows:map];
    if (_updatesDepth == 0) [self _tellLostSelection];
}

/* AppKit raises an exception, which its main loop reports: the table stays as it is */
- (BOOL)_refusesRow:(NSInteger)row unless:(BOOL)valid {
    if (valid || _reloadScheduled || !_loaded) return NO;
    NSLog(@"NSTableView: cannot insert, remove or move row %ld (numberOfRows: %ld)", (long)row, (long)_rowCount);
    return YES;
}

- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions {
    (void)animationOptions;
    if (indexes.count == 0) return;
    /* (the indexes are of the final table: the last one says whether there is a gap before it) */
    NSInteger final = _rowCount + (NSInteger)indexes.count;
    if ([self _refusesRow:(NSInteger)indexes.lastIndex unless:(NSInteger)indexes.lastIndex < final]) return;
    /* one by one: each shifts the rows after it */
    [self _rowsGone:nil came:indexes map:^NSInteger(NSInteger row) {
        NSInteger at = row;
        for (NSUInteger n = indexes.firstIndex; n != (NSUInteger)NSNotFound; n = [indexes indexGreaterThanIndex:n]) {
            if ((NSInteger)n <= at) at++;
        }
        return at;
    }];
}

- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions {
    (void)animationOptions;
    if (indexes.count == 0) return;
    if ([self _refusesRow:(NSInteger)indexes.lastIndex unless:(NSInteger)indexes.lastIndex < _rowCount]) return;
    [self _rowsGone:indexes came:nil map:^NSInteger(NSInteger row) {
        if ([indexes containsIndex:(NSUInteger)row]) return -1;
        return row - (NSInteger)[indexes countOfIndexesInRange:NSMakeRange(0, (NSUInteger)row)];
    }];
}

- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex {
    if (oldIndex == newIndex) return;
    if ([self _refusesRow:oldIndex unless:oldIndex >= 0 && oldIndex < _rowCount]) return;
    if ([self _refusesRow:newIndex unless:newIndex >= 0 && newIndex < _rowCount]) return;
    if (oldIndex < 0 || newIndex < 0) return;
    /* the row view and the selection move with the row */
    NSIndexSet *gone = [NSIndexSet indexSetWithIndex:(NSUInteger)oldIndex];
    NSIndexSet *came = [NSIndexSet indexSetWithIndex:(NSUInteger)newIndex];
    [self _rowsGone:gone came:came map:^NSInteger(NSInteger row) {
        if (row == oldIndex) return newIndex;
        NSInteger r = row;
        if (r > oldIndex) r--;
        if (r >= newIndex) r++;
        return r;
    }];
}

/* --- Selection (the plain list) --- */

- (NSInteger)selectedRow {
    [self _flushReload];
    NSInteger lead = [self _leadRowValue];
    if (lead >= 0 && [self _modelRowSelected:lead]) return lead;
    NSIndexSet *rows = [self selectedRowIndexes];
    return rows.count ? (NSInteger)rows.lastIndex : -1;
}

- (NSIndexSet *)selectedRowIndexes {
    [self _flushReload];
    return [_selected copy];
}

- (NSInteger)numberOfSelectedRows {
    [self _flushReload];
    return [self _modelNumberOfSelected];
}

- (NSInteger)_leadRowValue { return _leadRow; }
- (void)_setLeadRowValue:(NSInteger)row { _leadRow = row; }
- (NSInteger)_anchorRowValue { return _anchorRow; }
- (void)_setAnchorRowValue:(NSInteger)row { _anchorRow = row; }

- (void)_postSelectionChanged {
    id<NSTableViewDelegate> delegate = _delegate;
    NSNotification *n = [NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:self];
    if ([delegate respondsToSelector:@selector(tableViewSelectionDidChange:)]) {
        [delegate tableViewSelectionDidChange:n];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSTableViewSelectionDidChangeNotification object:self];
}

/* Sets the selection the way AppKit does: nothing is posted when the selection stays the same (a program that selects
   the current item from its own selection handler would otherwise loop for ever), and a change is posted once, with
   the final selection, not once for the unselect and once for each row. */
- (void)_applySelectionRows:(NSIndexSet *)rows extend:(BOOL)extend {
    NSMutableIndexSet *want = extend ? [_selected mutableCopy] : [NSMutableIndexSet indexSet];
    for (NSUInteger i = rows ? rows.firstIndex : (NSUInteger)NSNotFound; i != (NSUInteger)NSNotFound;
         i = [rows indexGreaterThanIndex:i]) {
        if ((NSInteger)i < _rowCount) [want addIndex:i];
    }
    if (rows.count) _leadRow = (NSInteger)rows.lastIndex;
    if ([want isEqualToIndexSet:_selected]) return;
    [_selected removeAllIndexes];
    [_selected addIndexes:want];
    [self _refreshSelectionOfRows];
    [self _postSelectionChanged];
}

- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend {
    if (_reloadScheduled) {
        if (extend && _pendingSelection) {
            NSMutableIndexSet *merged = [_pendingSelection mutableCopy];
            if (indexes) [merged addIndexes:indexes];
            _pendingSelection = merged;
        } else {
            _pendingSelection = indexes ? [indexes copy] : [NSIndexSet indexSet];
        }
        return;
    }
    /* As AppKit: with a row which the table does not know the whole call does nothing. A program which selects a new item
       before it reloads the table would otherwise hear of an empty selection. */
    if (indexes.count > 0 && indexes.lastIndex >= (NSUInteger)[self _modelRowCount]) return;
    NSIndexSet *rows = indexes ?: [NSIndexSet indexSet];
    if (!self.allowsMultipleSelection && rows.count > 1) rows = [NSIndexSet indexSetWithIndex:rows.lastIndex];
    [self _applySelectionRows:rows extend:extend && self.allowsMultipleSelection];
}

- (void)selectRow:(NSInteger)row byExtendingSelection:(BOOL)extend {
    if (row >= 0) [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:extend];
}

- (BOOL)isRowSelected:(NSInteger)row {
    [self _flushReload];
    return row >= 0 && [self _modelRowSelected:row];
}

- (void)deselectAll:(id)sender {
    (void)sender;
    [self _flushReload];
    if (!self.allowsEmptySelection || [self _modelNumberOfSelected] == 0) return;
    [self _applySelectionRows:[NSIndexSet indexSet] extend:NO];
}

- (void)selectAll:(id)sender {
    (void)sender;
    [self _flushReload];
    if (!self.allowsMultipleSelection) return;
    NSInteger count = [self _modelRowCount];
    if (count > 0) {
        /* like the user's selection, Select All goes through the delegate: the rows it refuses (shouldSelect...,
           selectionIndexesForProposedSelection:) and the group rows stay unselected; -selectRowIndexes: does not
           filter (as on AppKit) */
        NSIndexSet *proposed = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)count)];
        [self _applySelectionRows:[self _delegateSelectionForProposed:proposed] extend:NO];
    }
}

/* What the delegate makes of the selection which the user proposes; group rows are titles and cannot be selected */
- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows {
    id<NSTableViewDelegate> delegate = _delegate;
    NSIndexSet *result = [delegate respondsToSelector:@selector(tableView:selectionIndexesForProposedSelection:)]
        ? [delegate tableView:self selectionIndexesForProposedSelection:rows]
        : rows;
    NSMutableIndexSet *filtered = [NSMutableIndexSet indexSet];
    for (NSUInteger row = result.firstIndex; row != (NSUInteger)NSNotFound; row = [result indexGreaterThanIndex:row]) {
        if (![self _modelRowIsGroup:(NSInteger)row]) [filtered addIndex:row];
    }
    return filtered;
}

- (NSTableRowView *)_delegateRowViewForRow:(NSInteger)r {
    id<NSTableViewDelegate> delegate = _delegate;
    return [delegate respondsToSelector:@selector(tableView:rowViewForRow:)] ? [delegate tableView:self rowViewForRow:r]
                                                                             : nil;
}

- (void)_drawDecorationsOfRow:(NSInteger)row rect:(NSRect)rect selected:(BOOL)selected emphasized:(BOOL)emphasized {
    (void)row; (void)rect; (void)selected; (void)emphasized;
}

- (void)_styleCell:(NSView *)cell ofRow:(NSInteger)row {
    (void)cell; (void)row;
}

- (BOOL)_mouseDownHandledOnRow:(NSInteger)row point:(NSPoint)point event:(NSEvent *)event {
    (void)row; (void)point; (void)event;
    return NO;
}

- (BOOL)_keyDownHandled:(NSEvent *)event {
    (void)event;
    return NO;
}

/* What the drop mark shows, for the tests: "on N", "above N", "below N" (under the last row N), "all"; nil: none */
- (NSString *)_dropMarkDescription {
    switch (_hlKind) {
        case CRTableDropWholeTable: return @"all";
        case CRTableDropOnRow: return [NSString stringWithFormat:@"on %ld", (long)_hlRow];
        case CRTableDropAboveRow: return [NSString stringWithFormat:@"above %ld", (long)_hlRow];
        case CRTableDropBelowRow: return [NSString stringWithFormat:@"below %ld", (long)_hlRow];
        default: return nil;
    }
}

- (void)_drawDropMark {
    if (_hlKind == CRTableDropNone) return;
    NSColor *color = [NSColor selectedContentBackgroundColor];
    [color setFill];
    [color setStroke];
    NSRect frame = NSInsetRect(self.bounds, 0, 0);
    CGFloat top = [self _rowsTop];
    if (_hlKind == CRTableDropWholeTable) {
        NSBezierPath *path = [NSBezierPath bezierPathWithRect:NSInsetRect(NSMakeRect(0, top, frame.size.width, frame.size.height - top), 1, 1)];
        path.lineWidth = 2.0;
        [path stroke];
        return;
    }
    if (_hlKind == CRTableDropOnRow) return; /* the row is drawn as a selected one is (see -_setDropLook:row:) */
    if (_hlRow < 0 || _hlRow >= _rowCount) return;
    NSRect row = [self _frameOfRow:_hlRow];
    CGFloat at = _hlKind == CRTableDropAboveRow ? row.origin.y : NSMaxY(row);
    at = MAX(1.0, MIN(at, self.bounds.size.height - 1.0));
    NSRectFill(NSMakeRect(0, at - 1.0, row.size.width, 2.0));
}

/* --- Drag and drop (the protocols' methods; the machinery is in _CRTableRows.m) --- */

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

/* The drop target code of a backend does not scroll for a drag over a table: the table does (-_autoscrollForPoint:) */
- (BOOL)_autoscrollsDuringDrag { return YES; }

/* --- Rows and views --- */

- (NSInteger)clickedRow { return _clickedRow; }
- (NSInteger)clickedColumn { return _clickedColumn; }
/* The cell being edited is the one whose view holds the keyboard focus. As in AppKit, only a table without views has
   one (measured: with views the table never knows the cell which is edited, -1, also with -editColumn:row:...). */
- (NSInteger)editedRow {
    NSInteger row = -1, column = -1;
    if ([self _hasViewDelegate]) return -1;
    return [self _locateEditedRow:&row column:&column] ? row : -1;
}

- (NSInteger)editedColumn {
    NSInteger row = -1, column = -1;
    if ([self _hasViewDelegate]) return -1;
    return [self _locateEditedRow:&row column:&column] ? column : -1;
}

@end
