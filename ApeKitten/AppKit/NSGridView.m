/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSGridView and its cells, rows and columns: a view which lays out its subviews with constraints; no toolkit header or
   type */

#import "_CRView.h"
#import "_CRViewLayout.h"
#import <stdio.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSGridView (CRGridInternal)
- (void)_gridLayoutChanged;
- (void)_mergeRow:(NSGridRow *)row cellsInRange:(NSRange)range;
- (NSGridCell *)_cellHoldingView:(NSView *)view;
- (void)_cell:(NSGridCell *)cell takesView:(NSView *)view;
@end

/* (Apple's raises an exception) */
__attribute__((noreturn)) static void grid_refuse(const char *what) {
    fprintf(stderr, "[AppKit] NSGridView: %s\n", what);
    abort();
}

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

- (NSGridRow *)row { return [_gridView rowAtIndex:_rowIndex]; }
- (NSGridColumn *)column { return [_gridView columnAtIndex:_colIndex]; }

/* As AppKit (measured on macOS 27): the view becomes a subview of the grid, and the one which was there stays one; a
   view can be in one cell only */
- (void)setContentView:(NSView *)contentView {
    if (contentView == [NSGridCell emptyContentView]) contentView = nil;
    if (contentView == _contentView) return;
    NSGridView *grid = _gridView;
    if (contentView && [grid _cellHoldingView:contentView]) grid_refuse("the view is in another cell of the grid");
    _contentView = contentView;
    if (contentView) [grid _cell:self takesView:contentView];
    [grid _gridLayoutChanged];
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

/* As in AppKit a row or column which is hidden hides the views of its cells, and one which is shown shows them, whatever
   hid them: the program, or the column or row they are in as well. (Merged cells have their view in the first one.) */
static void grid_hide_view(NSGridCell *cell, BOOL hidden) {
    cell.contentView.hidden = hidden;
}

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
    for (NSGridCell *cell in _cells) grid_hide_view(cell, hidden);
    [_gridView _gridLayoutChanged];
}

- (NSGridView *)gridView { return _gridView; }
- (NSInteger)numberOfCells { return (NSInteger)_cells.count; }

/* (merged cells are all the first of them) */
- (NSGridCell *)cellAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _cells.count) return nil;
    while (index > 0 && _cells[(NSUInteger)index]->_mergedIntoPrevious) index--;
    return _cells[(NSUInteger)index];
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
    for (NSInteger row = 0; row < _gridView.numberOfRows; row++) {
        grid_hide_view([_gridView rowAtIndex:row]->_cells[(NSUInteger)_colIndex], hidden);
    }
    [_gridView _gridLayoutChanged];
}

- (NSGridView *)gridView { return _gridView; }
- (NSInteger)numberOfCells { return _gridView.numberOfRows; }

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
        /* AppKit's defaults */
        _rowSpacing = 6;
        _columnSpacing = 6;
        _xPlacement = NSGridCellPlacementLeading;
        _yPlacement = NSGridCellPlacementTop;
        _rowAlignment = NSGridRowAlignmentNone;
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
    [g _addColumnsUpTo:columnCount];
    for (NSInteger r = 0; r < rowCount; r++) [g addRowWithViews:@[]];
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
    NSUInteger end = range.location + range.length;
    if (end > row->_cells.count) end = row->_cells.count;
    lead->_colSpan = (int)(end - range.location);

    for (NSUInteger c = range.location + 1; c < end; c++) {
        NSGridCell *other = row->_cells[c];
        other->_mergedIntoPrevious = YES;
        NSView *view = other.contentView;
        other.contentView = nil;
        [view removeFromSuperview];
    }
    [self _invalidateAutoLayout];
}

/* The cell whose view it is, not one which the view is deeper in */
- (NSGridCell *)_cellHoldingView:(NSView *)view {
    for (NSGridRow *row in _rows) {
        for (NSGridCell *cell in row->_cells) {
            if (cell.contentView == view) return cell;
        }
    }
    return nil;
}

/* As AppKit (measured on macOS 27): the row and the column say whether the view shows, whatever hid it before */
- (void)_cell:(NSGridCell *)cell takesView:(NSView *)view {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    grid_hide_view(cell, cell.row.isHidden || cell.column.isHidden);
    if (view.superview != self) [self addSubview:view];
}

/* As AppKit: the cell of a subview which leaves the grid is empty */
- (void)willRemoveSubview:(NSView *)subview {
    [super willRemoveSubview:subview];
    [self _cellHoldingView:subview].contentView = nil;
}

/* Every row has a cell in every column */
- (void)_addMissingCellsToRow:(NSGridRow *)row {
    while (row->_cells.count < _cols.count) {
        NSGridCell *cell = [[NSGridCell alloc] init];
        cell->_gridView = self;
        cell->_rowIndex = row->_rowIndex;
        cell->_colIndex = (int)row->_cells.count;
        [row->_cells addObject:cell];
    }
}

- (void)_addColumnsUpTo:(NSInteger)count {
    if (count <= _colCount) return;
    while ((NSInteger)_cols.count < count) {
        NSGridColumn *column = [[NSGridColumn alloc] init];
        column->_gridView = self;
        column->_colIndex = (int)_cols.count;
        [_cols addObject:column];
    }
    _colCount = (int)_cols.count;
    for (NSGridRow *row in _rows) [self _addMissingCellsToRow:row];
}

/* After rows or columns came or went */
- (void)_numberCells {
    _rowCount = (int)_rows.count;
    _colCount = (int)_cols.count;
    for (int c = 0; c < _colCount; c++) _cols[(NSUInteger)c]->_colIndex = c;
    for (int r = 0; r < _rowCount; r++) {
        NSGridRow *row = _rows[(NSUInteger)r];
        row->_rowIndex = r;
        for (int c = 0; c < (int)row->_cells.count; c++) {
            NSGridCell *cell = row->_cells[(NSUInteger)c];
            cell->_rowIndex = r;
            cell->_colIndex = c;
        }
    }
    [self _invalidateAutoLayout];
}

- (NSGridRow *)addRowWithViews:(NSArray<NSView *> *)views {
    return [self insertRowAtIndex:_rowCount withViews:views];
}

- (NSGridRow *)insertRowAtIndex:(NSInteger)index withViews:(NSArray<NSView *> *)views {
    if (index < 0 || index > _rowCount) grid_refuse("there is no place for a row at that index");
    [self _addColumnsUpTo:(NSInteger)views.count];
    NSGridRow *row = [[NSGridRow alloc] init];
    row->_gridView = self;
    [self _addMissingCellsToRow:row];
    [_rows insertObject:row atIndex:(NSUInteger)index];
    [self _numberCells];
    NSUInteger column = 0;
    for (NSView *view in views) row->_cells[column++].contentView = view;
    return row;
}

- (void)removeRowAtIndex:(NSInteger)index {
    NSGridRow *row = [self rowAtIndex:index];
    if (!row) grid_refuse("there is no row at that index");
    for (NSGridCell *cell in row->_cells) {
        if (cell->_colSpan > 1) grid_refuse("a row with a merged cell cannot be removed");
    }
    for (NSGridCell *cell in row->_cells) cell->_gridView = nil;
    [row->_cells removeAllObjects];
    row->_gridView = nil;
    [_rows removeObjectAtIndex:(NSUInteger)index];
    [self _numberCells];
}

- (void)removeColumnAtIndex:(NSInteger)index {
    NSGridColumn *column = [self columnAtIndex:index];
    if (!column) grid_refuse("there is no column at that index");
    for (NSGridRow *row in _rows) {
        NSGridCell *cell = row->_cells[(NSUInteger)index];
        if (cell->_colSpan > 1 || cell->_mergedIntoPrevious) grid_refuse("a column with a merged cell cannot be removed");
    }
    for (NSGridRow *row in _rows) {
        row->_cells[(NSUInteger)index]->_gridView = nil;
        [row->_cells removeObjectAtIndex:(NSUInteger)index];
    }
    column->_gridView = nil;
    [_cols removeObjectAtIndex:(NSUInteger)index];
    [self _numberCells];
}

- (NSGridColumn *)columnAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _cols.count) return nil;
    return _cols[(NSUInteger)index];
}

- (NSGridRow *)rowAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _rows.count) return nil;
    return _rows[(NSUInteger)index];
}

- (NSInteger)indexOfRow:(NSGridRow *)row {
    return (NSInteger)[_rows indexOfObject:row];
}

- (NSInteger)indexOfColumn:(NSGridColumn *)column {
    return (NSInteger)[_cols indexOfObject:column];
}

- (NSGridCell *)cellAtColumnIndex:(NSInteger)columnIndex rowIndex:(NSInteger)rowIndex {
    return [[self rowAtIndex:rowIndex] cellAtIndex:columnIndex];
}

- (NSGridCell *)cellForView:(NSView *)view {
    for (; view && view != self; view = view.superview) {
        NSGridCell *cell = [self _cellHoldingView:view];
        if (cell) return cell;
    }
    return nil;
}

/* (a hidden view keeps its place, one in a hidden row or column has none) */
- (BOOL)_leavesOutHiddenView:(NSView *)view {
    NSGridCell *cell = [self _cellHoldingView:view];
    return cell && ([self rowAtIndex:cell->_rowIndex].isHidden || [self columnAtIndex:cell->_colIndex].isHidden);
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

/* How a grid shares the room beyond the sizes of its views, as AppKit's own constraints do ('GridView.column_sizing',
   'GridView.row_sizing' and 'empty_size' in -constraints on macOS): every cell pulls the edge of its column and row
   to its view with a priority of 249, so the column or row with the fewest cells grows, one whose views fill it grows if
   they hug less than that, and one without views stays empty. When that leaves a choice AppKit takes any, mostly the
   first; here it is always the first, by constraints weaker than any priority a program can give.
   It is a little more here, so that a view which hugs its size with exactly 249 is stretched, which AppKit does too.
   (Weaker than a stack view's hold on its views, 250, so a stack in a wide column is placed, not stretched.) */
#define GRID_CELL_PULL 249.5

/* The size of column or row number `index` of those which are shown, from `start` to `end` */
static void grid_track_size(_CRLayoutSolveCtx *ctx, uint32_t start, uint32_t end, double explicitSize, BOOL empty,
                            int index) {
    uint32_t vs[2] = { end, start }; double cs[2] = { 1.0, -1.0 };
    _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 1, 1000.0);
    if (explicitSize > 0.0) {
        _cr_layout_ctx_add_eq(ctx, vs, cs, 2, -explicitSize, 0, 995.0);
    } else if (empty) {
        _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 995.0);
    } else {
        _cr_layout_ctx_add_eq(ctx, vs, cs, 2, 0.0, 0, 0.3 + 0.0001 * (double)(index < 9 ? index : 9));
    }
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

    /* The columns and rows with a view in them, hidden or not: as in AppKit a hidden view keeps its room, only a hidden
       row or column gives it up */
    NSView *empty = [NSGridCell emptyContentView];
    BOOL *colUsed = (BOOL *)calloc((size_t)_colCount, sizeof(BOOL));
    BOOL *rowUsed = (BOOL *)calloc((size_t)_rowCount, sizeof(BOOL));
    for (int r = 0; r < _rowCount; r++) {
        if (rowMap[r] < 0) continue;
        NSArray<NSGridCell *> *cells = _rows[(NSUInteger)r]->_cells;
        for (int c = 0; c < (int)cells.count; c++) {
            NSGridCell *cell = cells[(NSUInteger)c];
            NSView *v = cell.contentView;
            if (cell->_mergedIntoPrevious || !v || v == empty) continue;
            if (colMap[c] < 0 && v.isHidden) continue; /* (merged with a cell of a column which shows) */
            for (int k = c; k < c + MAX(cell->_colSpan, 1) && k < _colCount; k++) {
                if (colMap[k] < 0) continue;
                colUsed[k] = YES;
                rowUsed[r] = YES;
            }
        }
    }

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

        grid_track_size(ctx, colL[vc], colR[vc], col ? (double)col.width : 0.0, !colUsed[c], vc);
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

        grid_track_size(ctx, rowT[vr], rowB[vr], 0.0, !rowUsed[r], vr);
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
        uint32_t vs[3] = { rowB[visRows - 1], gT, gH }; double cs[3] = { 1.0, -1.0, -1.0 };
        _cr_layout_ctx_add_eq(ctx, vs, cs, 3, prevBotPad, 0, 1000.0);
    }

    /* Cell placement constraints */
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
                if (cell->_mergedIntoPrevious || !v || v == empty) continue;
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
            if (!v || v == empty) continue;
            if (colMap[c] < 0 && v.isHidden) continue; /* its column hides it, also when it reaches into one which shows */

            uint32_t vL = 0, vT = 0, vW = 0, vH = 0;
            _cr_layout_ctx_get_vars(ctx, v, &vL, &vT, &vW, &vH);
            if (!vL) continue;

            int ciStart = -1, ciEnd = -1;
            BOOL pullsX = NO; /* (not on a column of a given width) */
            int span = cell->_colSpan > 0 ? cell->_colSpan : 1;
            for (int k = 0; k < span && (int)c + k < _colCount; k++) {
                int mapped = colMap[(int)c + k];
                if (mapped >= 0) {
                    if (ciStart < 0) ciStart = mapped;
                    ciEnd = mapped;
                    if (_cols[(NSUInteger)c + (NSUInteger)k].width <= 0.0) pullsX = YES;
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
            /* (the edge at which the view is needs no pull) */
            if (pullsX && (xp == NSGridCellPlacementTrailing || xp == NSGridCellPlacementCenter)) {
                _cr_layout_ctx_add_eq(ctx, vMinX, cMinX, 2, 0.0, 0, GRID_CELL_PULL);
            }
            if (pullsX && xp != NSGridCellPlacementTrailing && xp != NSGridCellPlacementFill) {
                _cr_layout_ctx_add_eq(ctx, vMaxX, cMaxX, 3, 0.0, 0, GRID_CELL_PULL);
            }

            /* Baseline row alignment takes precedence over the grid's yPlacement, not over the cell's own */
            if (baselines > 1 && cell.yPlacement == NSGridCellPlacementInherited) {
                uint32_t baseline = _cr_layout_ctx_baseline_var(ctx, v);
                if (baseline) {
                    if (!rowBaseline) {
                        rowBaseline = _cr_layout_ctx_new_var(ctx);
                        /* the first view keeps the row's views at its top, as in AppKit */
                        _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, 650.0);
                    }
                    uint32_t vBaseline[2] = { baseline, rowBaseline }; double cBaseline[2] = { 1.0, -1.0 };
                    _cr_layout_ctx_add_eq(ctx, vBaseline, cBaseline, 2, 0.0, 0, 990.0);
                    _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, GRID_CELL_PULL);
                    _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, 0, GRID_CELL_PULL);
                    continue;
                }
            }

            /* Resolve yPlacement: cell -> grid */
            NSGridCellPlacement yp = cell.yPlacement;
            if (yp == NSGridCellPlacementInherited) {
                yp = (NSGridCellPlacement)_yPlacement;
            }
            if (yp == NSGridCellPlacementBottom) {
                _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, 0, 990.0);
            } else if (yp == NSGridCellPlacementFill) {
                _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, 990.0);
                _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, 0, 990.0);
            } else if (yp == NSGridCellPlacementCenter) {
                uint32_t vCY[4] = { vT, vH, rT, rB }; double cCY[4] = { 1.0, 0.5, -0.5, -0.5 };
                _cr_layout_ctx_add_eq(ctx, vCY, cCY, 4, 0.0, 0, 990.0);
            } else {
                /* Top (default) / None */
                _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, 990.0);
            }
            if (yp == NSGridCellPlacementBottom || yp == NSGridCellPlacementCenter) {
                _cr_layout_ctx_add_eq(ctx, vMinY, cMinY, 2, 0.0, 0, GRID_CELL_PULL);
            }
            if (yp != NSGridCellPlacementBottom && yp != NSGridCellPlacementFill) {
                _cr_layout_ctx_add_eq(ctx, vMaxY, cMaxY, 3, 0.0, 0, GRID_CELL_PULL);
            }
        }
    }

    free(colMap);
    free(rowMap);
    free(colUsed);
    free(rowUsed);
    free(colL);
    free(colR);
    free(rowT);
    free(rowB);
}

@end
