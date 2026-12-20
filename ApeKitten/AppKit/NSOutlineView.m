/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The outline: one implementation for every backend, made of ordinary views and nothing else. The items which were asked
 * for are in a tree with partial sums (_CROutlineModel.m), so that the row of an item, the item of a row, the place of a
 * row, expanding and collapsing cost the depth of the tree times the logarithm of the number of siblings, and what is
 * collapsed costs nothing. The outline is the document view of a scroll view, as tall as all its rows; only the rows
 * which show (and a few more) have views, and the views of the rows which scroll away are reused. The outline draws the
 * background, the selection and the disclosure arrows, and takes the mouse and the keys; the cells are the delegate's
 * views.
 *
 * Memory: a loaded item costs one node (about 110 bytes), a place in the hash table of the items (24 to 48 bytes) and
 * 16 bytes of partial sums; the views are those of the rows which show, and the reuse queues hold no more than a screen.
 *
 * Only AppKit's public API is used here (the table's internal geometry helpers apart: NSTableView.m). Not there: type
 * select, the header (it is not shown), column reordering and resizing by the user, insertItemsAtIndexes: and friends
 * (reloadItem:reloadChildren: does it), the drag of items by -outlineView:writeItems:toPasteboard:.
 */

#import "_CRTables.h"
#import "_CROutlineModel.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSOutlineViewItemDidExpandNotification = @"NSOutlineViewItemDidExpandNotification";
NSString *const NSOutlineViewItemDidCollapseNotification = @"NSOutlineViewItemDidCollapseNotification";
NSString *const NSOutlineViewSelectionDidChangeNotification = @"NSOutlineViewSelectionDidChangeNotification";

/* The rows which have views above and below the rows which show */
#define CR_OUTLINE_SPARE_ROWS 4
/* The width of the place of the disclosure arrow */
#define CR_OUTLINE_ARROW_WIDTH 9.0
#define CR_OUTLINE_SIDEBAR_INSET 10.0
#define CR_OUTLINE_SIDEBAR_RADIUS 8.0
/* The views kept for reuse, of each identifier, and rows */
#define CR_OUTLINE_QUEUE_LIMIT 120
/* How far the pointer goes before a press becomes a drag */
#define CR_OUTLINE_DRAG_DISTANCE 6.0

/* The characters of the function keys (AppKit's NSUpArrowFunctionKey and the others) */
enum {
    kOutlineKeyUp = 0xF700,
    kOutlineKeyDown = 0xF701,
    kOutlineKeyLeft = 0xF702,
    kOutlineKeyRight = 0xF703,
    kOutlineKeyHome = 0xF729,
    kOutlineKeyEnd = 0xF72B,
    kOutlineKeyPageUp = 0xF72C,
    kOutlineKeyPageDown = 0xF72D,
};

static NSString *const CROutlineTextCellIdentifier = @"_CROutlineTextCell";

/* A row which has a view */
@interface _CROutlineLive : NSObject {
@public
    CROutlineNode *node;
    NSInteger row;
    NSTableRowView *view;
    BOOL ownView;                      /* made here, so that it can be reused (not the delegate's) */
    NSMutableArray<NSView *> *cells;
    NSMutableArray<NSNumber *> *columns; /* the column of each cell */
}
@end

@implementation _CROutlineLive
@end

@interface NSOutlineView () <CROutlineModelSource>
@end

@implementation NSOutlineView {
    CROutlineModel *_model;
    NSMutableArray<_CROutlineLive *> *_live; /* the rows which have views, in row order */
    NSInteger _liveFirst;                    /* the row of _live[0] */
    NSMutableDictionary<NSString *, NSMutableArray<NSView *> *> *_cellQueue;
    NSMutableArray<NSTableRowView *> *_rowQueue;
    BOOL _loaded;        /* the model has been loaded from the data source */
    BOOL _rowsStale;     /* the rows which have views have to be made again */
    BOOL _updateScheduled;
    BOOL _syncing;
    BOOL _emphasizedNow;
    BOOL _resigning;
    id _leadItem;        /* the item most recently selected (selectedRow) */
    id _anchorItem;      /* where a selection with shift starts */
    NSInteger _clickedRow;
    id _dropItem;        /* the drop target: an item and a place among its children, or on the item */
    NSInteger _dropChildIndex;
    BOOL _dropShown;
    NSPoint _pressPoint; /* a press which may become a drag */
    id _pressItem;
    BOOL _pressActive;
    id _deferredClickItem; /* a click on a selected item of several: selects it alone when the mouse goes up */
    NSEventModifierFlags _deferredClickModifiers;
    NSEvent *_pressEvent;
    __weak NSView *_observedClip;
    __weak NSScrollView *_observedScroll;
    __weak NSWindow *_observedWindow;
    BOOL _autoSized;
}

@dynamic delegate;
@dynamic dataSource;

/* AppKit's outline views take their items from `dataSource`; the data source is an outline data source */
- (void)setDataSource:(id)dataSource {
    [super setDataSource:dataSource];
    self.outlineDataSource = (id<NSOutlineViewDataSource>)dataSource;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _model = [[CROutlineModel alloc] init];
        _model.source = self;
        _live = [NSMutableArray array];
        _cellQueue = [NSMutableDictionary dictionary];
        _rowQueue = [NSMutableArray array];
        _clickedRow = -1;
        _dropChildIndex = NSOutlineViewDropOnItemIndex;
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)isFlipped {
    return YES;
}

/* --- The model's source --- */

- (NSInteger)_modelNumberOfChildrenOfItem:(id)item {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if (![ds respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)]) return 0;
    return [ds outlineView:self numberOfChildrenOfItem:item];
}

- (id)_modelChild:(NSInteger)index ofItem:(id)item {
    return [_outlineDataSource outlineView:self child:index ofItem:item];
}

- (BOOL)_isSourceList {
    return [self _effectiveStyle] == NSTableViewStyleSourceList;
}

/* The height of a row with the space between rows */
- (CGFloat)_heightForItem:(id)item group:(BOOL)group {
    id<NSOutlineViewDelegate> delegate = self.delegate;
    CGFloat height;
    if ([delegate respondsToSelector:@selector(outlineView:heightOfRowByItem:)]) {
        height = [delegate outlineView:self heightOfRowByItem:item];
    }
    else if (group && [self _isSourceList]) {
        /* as AppKit: a section title of a source list is shorter than the other rows */
        height = 19.0;
    }
    else {
        height = self.rowHeight;
    }
    return height + self.intercellSpacing.height;
}

- (void)_modelDescribeItem:(id)item expandable:(BOOL *)expandable group:(BOOL *)group height:(CGFloat *)height {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    id<NSOutlineViewDelegate> delegate = self.delegate;
    *expandable = [ds respondsToSelector:@selector(outlineView:isItemExpandable:)] && [ds outlineView:self isItemExpandable:item];
    *group = [delegate respondsToSelector:@selector(outlineView:isGroupItem:)] && [delegate outlineView:self isGroupItem:item];
    *height = [self _heightForItem:item group:*group];
}

/* --- Loading --- */

/* AppKit loads the items when the data source is set; here the load is done once, from the main loop (see NSTableView.m),
   or before anything asks for what is loaded */
- (void)_flushReload {
    if (_reloadScheduled) [self _deferredReload];
}

- (CROutlineNode *)_nodeForItem:(id)item {
    [self _flushReload];
    return item ? [_model nodeForItem:item] : _model.root;
}

- (id)_itemOfNode:(const CROutlineNode *)node {
    return node && node->item ? (__bridge id)node->item : nil;
}

- (void)reloadData {
    NSIndexSet *pending = [self _takePendingSelectionAndCancelScheduledReload];
    NSMutableArray *selectedItems = [NSMutableArray array];
    for (NSInteger i = 0; i < [_model numberOfSelectedNodes]; i++) {
        [selectedItems addObject:[self _itemOfNode:[_model selectedNodeAtIndex:i]]];
    }
    NSInteger selectedBefore = (NSInteger)selectedItems.count;
    [self _recycleAllRows];
    if (_outlineDataSource) {
        [_model reload];
        _loaded = YES;
    }
    else {
        [_model clear];
        _loaded = NO;
    }
    for (id item in selectedItems) {
        CROutlineNode *node = [_model nodeForItem:item];
        if (node && !node->group) [_model selectNode:node];
    }
    [_model deselectHidden];
    if (_leadItem && ![_model nodeForItem:_leadItem]) _leadItem = nil;
    if (_anchorItem && ![_model nodeForItem:_anchorItem]) _anchorItem = nil;
    _clickedRow = -1;
    [self _contentChanged];
    if (pending) [self selectRowIndexes:pending byExtendingSelection:NO];
    if ([_model numberOfSelectedNodes] != selectedBefore) [self _postSelectionChanged];
}

/* The rows are other: the size, the rows with views, the picture */
- (void)_contentChanged {
    [self _recycleAllRows];
    _rowsStale = YES;
    [self _syncSize];
    [self setNeedsDisplay:YES];
    [self _scheduleUpdate];
}

- (void)_scheduleUpdate {
    if (_updateScheduled) return;
    _updateScheduled = YES;
    __weak NSOutlineView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSOutlineView *strongSelf = weakSelf;
        if (strongSelf) [strongSelf _updateRows];
    });
}

- (void)beginUpdates {
}

- (void)endUpdates {
    [self _updateRows];
}

- (void)reloadItem:(id)item {
    [self reloadItem:item reloadChildren:NO];
}

- (void)reloadItem:(id)item reloadChildren:(BOOL)reloadChildren {
    [self _flushReload];
    if (!item) {
        [self reloadData];
        return;
    }
    CROutlineNode *node = [_model nodeForItem:item];
    if (!node || !_loaded) return;
    NSInteger selectedBefore = [_model numberOfSelectedNodes];
    [self _recycleAllRows];
    if (reloadChildren) {
        [_model reloadChildrenOfNode:node];
        [_model deselectHidden];
    }
    else {
        BOOL expandable, group;
        CGFloat height;
        [self _modelDescribeItem:item expandable:&expandable group:&group height:&height];
        node->expandable = expandable;
        node->group = group;
        [_model setHeight:height ofNode:node];
    }
    [self _contentChanged];
    if ([_model numberOfSelectedNodes] != selectedBefore) [self _postSelectionChanged];
}

- (void)reloadDataForRowIndexes:(NSIndexSet *)rowIndexes columnIndexes:(NSIndexSet *)columnIndexes {
    (void)rowIndexes;
    (void)columnIndexes;
    [self _flushReload];
    [self _contentChanged];
}

- (void)noteHeightOfRowsWithIndexesChanged:(NSIndexSet *)indexSet {
    [self _flushReload];
    BOOL changed = NO;
    for (NSUInteger row = indexSet.firstIndex; row != NSNotFound; row = [indexSet indexGreaterThanIndex:row]) {
        CROutlineNode *node = [_model nodeAtRow:(NSInteger)row];
        if (!node) continue;
        id item = [self _itemOfNode:node];
        [_model setHeight:[self _heightForItem:item group:node->group] ofNode:node];
        changed = YES;
    }
    if (changed) [self _contentChanged];
}

/* The widths of the columns changed: the cells of the rows which have views follow */
- (void)_columnLayoutChanged {
    if (!_loaded) return;
    [self _syncSize];
    for (_CROutlineLive *live in _live) {
        for (NSUInteger i = 0; i < live->cells.count; i++) {
            live->cells[i].frame = [self _cellFrameOfColumn:live->columns[i].unsignedIntegerValue node:live->node];
        }
    }
    [self setNeedsDisplay:YES];
}

/* The row height, the spacing and the style are in the heights of the rows */
- (void)_heightsChanged {
    if (!_loaded) return;
    [_model reloadHeights];
    [self _contentChanged];
}

- (void)setRowHeight:(CGFloat)rowHeight {
    [super setRowHeight:rowHeight];
    [self _heightsChanged];
}

- (void)setIntercellSpacing:(NSSize)intercellSpacing {
    [super setIntercellSpacing:intercellSpacing];
    [self _heightsChanged];
}

- (void)setRowSizeStyle:(NSInteger)rowSizeStyle {
    [super setRowSizeStyle:rowSizeStyle];
    [self _heightsChanged];
}

- (void)setStyle:(NSInteger)style {
    [super setStyle:style];
    [self _heightsChanged];
}

- (void)setIndentationPerLevel:(CGFloat)indentationPerLevel {
    _indentationPerLevel = indentationPerLevel;
    if (_loaded) [self _contentChanged];
}

- (void)setOutlineTableColumn:(NSTableColumn *)outlineTableColumn {
    _outlineTableColumn = outlineTableColumn;
    if (_loaded) [self _contentChanged];
}

- (void)setUsesAlternatingRowBackgroundColors:(BOOL)flag {
    [super setUsesAlternatingRowBackgroundColors:flag];
    [self setNeedsDisplay:YES];
}

- (void)setSelectionHighlightStyle:(NSInteger)selectionHighlightStyle {
    [super setSelectionHighlightStyle:selectionHighlightStyle];
    [self _heightsChanged];
}

- (void)setHeaderView:(NSTableHeaderView *)headerView {
    [super setHeaderView:headerView]; /* (not shown, but it gives the margin above the rows) */
    [self _heightsChanged];
}

/* --- Geometry --- */

- (NSTableColumn *)_outlineColumn {
    if (_outlineTableColumn) return _outlineTableColumn;
    for (NSTableColumn *column in _columns) {
        if (!column.hidden) return column;
    }
    return nil;
}

- (CGFloat)_verticalMargin {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    return vertical;
}

/* The level which shows: the children of a group row are not further in than the group */
- (NSInteger)_visualLevelOfNode:(const CROutlineNode *)node {
    NSInteger level = 0;
    for (const CROutlineNode *up = node->parent; up && up->parent; up = up->parent) {
        if (!up->group) level++;
    }
    return level;
}

- (CGFloat)_arrowLeftOfNode:(const CROutlineNode *)node {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    CGFloat indent = _indentationPerLevel > 0.0 ? _indentationPerLevel : 16.0;
    return left + (CGFloat)[self _visualLevelOfNode:node] * indent;
}

/* A cell's frame in its row */
- (NSRect)_cellFrameOfColumn:(NSUInteger)column node:(const CROutlineNode *)node {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    NSTableColumn *tableColumn = _columns[column];
    CGFloat x = [self _xOfColumn:column];
    CGFloat width = tableColumn.width;
    if (tableColumn == [self _outlineColumn] && !node->group) {
        CGFloat indent = [self _arrowLeftOfNode:node] - left + CR_OUTLINE_ARROW_WIDTH;
        x += indent;
        width -= indent;
    }
    CGFloat spacing = self.intercellSpacing.height;
    return NSMakeRect(x, floor(spacing / 2.0), MAX(width, 0.0), MAX(node->height - spacing, 0.0));
}

- (NSRect)frameOfCellAtColumn:(NSInteger)column row:(NSInteger)row {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node || column < 0 || (NSUInteger)column >= _columns.count || _columns[(NSUInteger)column].hidden) {
        return NSZeroRect;
    }
    NSRect frame = [self _cellFrameOfColumn:(NSUInteger)column node:node];
    frame.origin.y += [self _verticalMargin] + [_model offsetOfNode:node];
    return frame;
}

- (NSRect)_frameOfRowNode:(const CROutlineNode *)node {
    return NSMakeRect(0, [self _verticalMargin] + [_model offsetOfNode:node], self.frame.size.width, node->height);
}

/* The part of the outline which shows */
- (NSRect)_visibleRect {
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll && scroll.documentView == self) return scroll.contentView.documentVisibleRect;
    return self.bounds;
}

- (NSSize)_idealSize {
    NSScrollView *scroll = self.enclosingScrollView;
    NSSize clip = scroll ? scroll.contentSize : self.frame.size;
    CGFloat width = MAX(clip.width, [self _columnsWidth]);
    CGFloat height = MAX([self _verticalMargin] * 2.0 + [_model height], scroll ? clip.height : 0.0);
    return NSMakeSize(width, height);
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(MAX([self _columnsWidth], 1.0), MAX([self _verticalMargin] * 2.0 + [_model height], 1.0));
}

/* The outline is as tall as its rows and as wide as the scroll view (or its columns) */
- (void)_syncSize {
    if (_syncing) return;
    _syncing = YES;
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll && scroll.documentView == self) {
        /* the columns follow the width the scroll view shows (as AppKit's column autoresizing) */
        CGFloat visible = scroll.contentSize.width;
        if (visible > 0.0) [self _peerVisibleWidthChanged:visible];
    }
    NSSize size = [self _idealSize];
    if (!NSEqualSizes(size, self.frame.size)) {
        [self setFrameSize:size];
    }
    [self invalidateIntrinsicContentSize];
    _syncing = NO;
}

/* --- Rows which have views --- */

- (void)_recycleCell:(NSView *)cell {
    [cell removeFromSuperview];
    NSString *identifier = cell.identifier;
    if (!identifier.length) return;
    NSMutableArray *queue = _cellQueue[identifier];
    if (!queue) {
        queue = [NSMutableArray array];
        _cellQueue[identifier] = queue;
    }
    if (queue.count < CR_OUTLINE_QUEUE_LIMIT) [queue addObject:cell];
}

- (void)_recycleLive:(_CROutlineLive *)live {
    for (NSView *cell in live->cells) [self _recycleCell:cell];
    [live->view removeFromSuperview];
    if (live->ownView && _rowQueue.count < CR_OUTLINE_QUEUE_LIMIT) {
        live->view.selected = NO;
        live->view.emphasized = NO;
        [_rowQueue addObject:live->view];
    }
    live->node = NULL;
    live->view = nil;
    live->cells = nil;
}

- (void)_recycleAllRows {
    for (_CROutlineLive *live in _live) [self _recycleLive:live];
    [_live removeAllObjects];
    _liveFirst = 0;
    _rowsStale = YES;
}

- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner {
    (void)owner;
    NSMutableArray<NSView *> *queue = _cellQueue[identifier];
    NSView *view = queue.lastObject;
    if (view) [queue removeLastObject];
    return view;
}

- (BOOL)_isEmphasized {
    NSWindow *window = self.window;
    if (!window || !window.keyWindow || _resigning) return NO;
    for (NSResponder *responder = window.firstResponder; responder; responder = [responder isKindOfClass:[NSView class]] ? ((NSView *)responder).superview : nil) {
        if (responder == self) return YES;
    }
    return NO;
}

- (NSView *)_textCellForItem:(id)item column:(NSTableColumn *)column {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    id value = [ds respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)]
        ? [ds outlineView:self objectValueForTableColumn:column byItem:item]
        : item;
    NSTextField *field = (NSTextField *)[self makeViewWithIdentifier:CROutlineTextCellIdentifier owner:self];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = CROutlineTextCellIdentifier;
    }
    if ([value isKindOfClass:[NSAttributedString class]]) {
        field.attributedStringValue = value;
    }
    else {
        field.stringValue = value ? ([value description] ?: @"") : @"";
    }
    return field;
}

/* As AppKit: the text of a section title of a source list is small, bold and grey */
- (void)_styleTitleCell:(NSView *)cell {
    NSTextField *field = nil;
    if ([cell isKindOfClass:[NSTextField class]]) field = (NSTextField *)cell;
    else if ([cell isKindOfClass:[NSTableCellView class]]) field = [(NSTableCellView *)cell textField];
    if (!field) return;
    field.font = [NSFont boldSystemFontOfSize:11.0];
    field.textColor = [NSColor secondaryLabelColor];
}

/* The row of a node: its row view, with its cell views */
- (_CROutlineLive *)_makeLiveForNode:(CROutlineNode *)node row:(NSInteger)row y:(CGFloat)y {
    _CROutlineLive *live = [[_CROutlineLive alloc] init];
    live->node = node;
    live->row = row;
    live->cells = [NSMutableArray array];
    live->columns = [NSMutableArray array];
    id item = [self _itemOfNode:node];
    id<NSOutlineViewDelegate> delegate = self.delegate;

    NSTableRowView *rowView = nil;
    if ([delegate respondsToSelector:@selector(outlineView:rowViewForItem:)]) {
        rowView = [delegate outlineView:self rowViewForItem:item];
    }
    if (rowView) {
        live->ownView = NO;
    }
    else {
        rowView = _rowQueue.lastObject;
        if (rowView) {
            [_rowQueue removeLastObject];
        }
        else {
            rowView = [[NSTableRowView alloc] initWithFrame:NSZeroRect];
        }
        live->ownView = YES;
    }
    live->view = rowView;
    rowView.frame = NSMakeRect(0, y, self.frame.size.width, node->height);
    BOOL selected = node->selectedSlot >= 0;
    rowView.selected = selected;
    rowView.emphasized = _emphasizedNow;
    [self addSubview:rowView];

    BOOL viewDelegate = [delegate respondsToSelector:@selector(outlineView:viewForTableColumn:item:)];
    for (NSUInteger i = 0; i < _columns.count; i++) {
        NSTableColumn *column = _columns[i];
        if (column.hidden) continue;
        NSView *cell = viewDelegate ? [delegate outlineView:self viewForTableColumn:column item:item]
                                    : [self _textCellForItem:item column:column];
        if (!cell) continue;
        if (node->group && [self _isSourceList]) [self _styleTitleCell:cell];
        cell.frame = [self _cellFrameOfColumn:i node:node];
        [rowView addSubview:cell];
        [live->cells addObject:cell];
        [live->columns addObject:@(i)];
    }
    return live;
}

/* Makes the views of the rows which show, and a few more, and takes away the others */
- (void)_updateRows {
    _updateScheduled = NO;
    [self _flushReload];
    if (!_loaded) return;
    [self _syncSize];
    [self _updateEmphasis];

    NSRect visible = [self _visibleRect];
    CGFloat vertical = [self _verticalMargin];
    CGFloat spare = CR_OUTLINE_SPARE_ROWS * MAX(self.rowHeight, 16.0);
    CGFloat top = MAX(visible.origin.y - spare - vertical, 0.0);
    CGFloat bottom = NSMaxY(visible) + spare - vertical;

    CROutlineNode *first = [_model nodeAtOffset:top];
    if (!first) {
        [self _recycleAllRows];
        _rowsStale = NO;
        return;
    }
    NSInteger firstRow = [_model rowOfNode:first];
    CGFloat firstY = [_model offsetOfNode:first];

    /* the rows which are wanted, from first until below bottom */
    NSInteger count = 0;
    {
        CGFloat y = firstY;
        for (CROutlineNode *node = first; node && y < bottom; node = [_model nodeAfter:node]) {
            y += node->height;
            count++;
        }
    }
    NSInteger end = firstRow + count;

    if (_rowsStale || _live.count == 0 || _liveFirst > end || _liveFirst + (NSInteger)_live.count < firstRow) {
        [self _recycleAllRows];
        CGFloat y = firstY;
        CROutlineNode *node = first;
        for (NSInteger row = firstRow; row < end && node; row++) {
            [_live addObject:[self _makeLiveForNode:node row:row y:vertical + y]];
            y += node->height;
            node = [_model nodeAfter:node];
        }
        _liveFirst = firstRow;
        _rowsStale = NO;
        return;
    }

    /* rows which scrolled out of the range */
    while (_live.count > 0 && _liveFirst < firstRow) {
        [self _recycleLive:_live[0]];
        [_live removeObjectAtIndex:0];
        _liveFirst++;
    }
    while (_live.count > 0 && _liveFirst + (NSInteger)_live.count > end) {
        [self _recycleLive:_live.lastObject];
        [_live removeLastObject];
    }
    if (_live.count == 0) {
        _liveFirst = firstRow;
    }
    /* rows which scrolled in above */
    if (_liveFirst > firstRow) {
        NSMutableArray<_CROutlineLive *> *above = [NSMutableArray array];
        CGFloat y = firstY;
        CROutlineNode *node = first;
        for (NSInteger row = firstRow; row < _liveFirst && node; row++) {
            [above addObject:[self _makeLiveForNode:node row:row y:vertical + y]];
            y += node->height;
            node = [_model nodeAfter:node];
        }
        [above addObjectsFromArray:_live];
        _live = above;
        _liveFirst = firstRow;
    }
    /* and below */
    NSInteger have = _liveFirst + (NSInteger)_live.count;
    if (have < end) {
        CROutlineNode *node = _live.count ? [_model nodeAfter:_live.lastObject->node] : first;
        CGFloat y = node ? [_model offsetOfNode:node] : 0.0;
        for (NSInteger row = have; row < end && node; row++) {
            [_live addObject:[self _makeLiveForNode:node row:row y:vertical + y]];
            y += node->height;
            node = [_model nodeAfter:node];
        }
    }
}

- (id)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    (void)makeIfNecessary;
    [self _flushReload];
    if (_rowsStale || _updateScheduled) [self _updateRows];
    NSInteger index = row - _liveFirst;
    if (index < 0 || index >= (NSInteger)_live.count) return nil;
    return _live[(NSUInteger)index]->view;
}

- (NSView *)viewAtColumn:(NSInteger)column row:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    (void)makeIfNecessary;
    [self rowViewAtRow:row makeIfNecessary:NO];
    NSInteger index = row - _liveFirst;
    if (index < 0 || index >= (NSInteger)_live.count) return nil;
    _CROutlineLive *live = _live[(NSUInteger)index];
    for (NSUInteger i = 0; i < live->columns.count; i++) {
        if (live->columns[i].integerValue == column) return live->cells[i];
    }
    return nil;
}

- (NSInteger)rowForView:(NSView *)view {
    [self rowViewAtRow:0 makeIfNecessary:NO];
    for (NSView *up = view; up; up = up.superview) {
        for (_CROutlineLive *live in _live) {
            if (live->view == up) return live->row;
        }
    }
    return -1;
}

/* --- Rows and items --- */

- (NSInteger)numberOfRows {
    [self _flushReload];
    return [_model numberOfRows];
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtOffset:point.y - [self _verticalMargin]];
    return node ? [_model rowOfNode:node] : -1;
}

- (NSInteger)rowForItem:(id)item {
    if (!item) return -1;
    CROutlineNode *node = [self _nodeForItem:item];
    return node ? [_model rowOfNode:node] : -1;
}

- (id)itemAtRow:(NSInteger)row {
    [self _flushReload];
    return [self _itemOfNode:[_model nodeAtRow:row]];
}

- (id)parentForItem:(id)item {
    CROutlineNode *node = item ? [self _nodeForItem:item] : NULL;
    return node ? [self _itemOfNode:node->parent] : nil;
}

- (BOOL)isExpandable:(id)item {
    CROutlineNode *node = item ? [self _nodeForItem:item] : NULL;
    return node && node->expandable;
}

- (NSInteger)levelForItem:(id)item {
    CROutlineNode *node = item ? [self _nodeForItem:item] : NULL;
    return node ? [self _visualLevelOfNode:node] : -1;
}

- (NSInteger)levelForRow:(NSInteger)row {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtRow:row];
    return node ? [self _visualLevelOfNode:node] : -1;
}

- (void)scrollRowToVisible:(NSInteger)row {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node) return;
    NSRect rowFrame = [self _frameOfRowNode:node];
    NSRect visible = [self _visibleRect];
    CGFloat y = visible.origin.y;
    if (rowFrame.origin.y < y) {
        y = rowFrame.origin.y;
    }
    else if (NSMaxY(rowFrame) > NSMaxY(visible)) {
        y = NSMaxY(rowFrame) - visible.size.height;
    }
    else {
        return;
    }
    [self scrollPoint:NSMakePoint(visible.origin.x, MAX(y, 0.0))];
}

/* --- Expanding and collapsing --- */

/* As AppKit: the notification, which the delegate gets as a method call too, names the item under "NSObject" */
- (void)_didExpand:(BOOL)expanded item:(id)item {
    NSString *name = expanded ? NSOutlineViewItemDidExpandNotification : NSOutlineViewItemDidCollapseNotification;
    NSNotification *n = [NSNotification notificationWithName:name object:self userInfo:@{@"NSObject": item}];
    id<NSOutlineViewDelegate> delegate = self.delegate;
    if (expanded && [delegate respondsToSelector:@selector(outlineViewItemDidExpand:)]) {
        [delegate outlineViewItemDidExpand:n];
    }
    else if (!expanded && [delegate respondsToSelector:@selector(outlineViewItemDidCollapse:)]) {
        [delegate outlineViewItemDidCollapse:n];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:self userInfo:n.userInfo];
}

- (BOOL)isItemExpanded:(id)item {
    CROutlineNode *node = item ? [self _nodeForItem:item] : NULL;
    return node && node->expanded;
}

- (void)_expandNode:(CROutlineNode *)node deep:(BOOL)deep {
    if (!_loaded) return;
    NSMutableArray *changed = [NSMutableArray array];
    [_model expandNode:node deep:deep changed:changed];
    if (changed.count == 0) return;
    [self _contentChanged];
    for (id item in changed) [self _didExpand:YES item:item];
}

- (void)_collapseNode:(CROutlineNode *)node deep:(BOOL)deep {
    if (!_loaded) return;
    NSMutableArray *changed = [NSMutableArray array];
    [_model collapseNode:node deep:deep changed:changed];
    if (changed.count == 0) return;
    BOOL selectionChanged = [_model deselectHidden];
    [self _contentChanged];
    for (id item in changed) [self _didExpand:NO item:item];
    if (selectionChanged) [self _postSelectionChanged];
}

- (void)expandItem:(id)item {
    [self expandItem:item expandChildren:NO];
}

- (void)expandItem:(id)item expandChildren:(BOOL)expandChildren {
    CROutlineNode *node = [self _nodeForItem:item];
    if (node) [self _expandNode:node deep:expandChildren];
}

- (void)collapseItem:(id)item {
    [self collapseItem:item collapseChildren:NO];
}

- (void)collapseItem:(id)item collapseChildren:(BOOL)collapseChildren {
    CROutlineNode *node = [self _nodeForItem:item];
    if (node) [self _collapseNode:node deep:collapseChildren];
}

/* What the user did to an item: the delegate may refuse */
- (void)_userToggleNode:(CROutlineNode *)node deep:(BOOL)deep {
    id item = [self _itemOfNode:node];
    id<NSOutlineViewDelegate> delegate = self.delegate;
    if (node->expanded) {
        if ([delegate respondsToSelector:@selector(outlineView:shouldCollapseItem:)] &&
            ![delegate outlineView:self shouldCollapseItem:item]) {
            return;
        }
        [self _collapseNode:node deep:deep];
    }
    else {
        if ([delegate respondsToSelector:@selector(outlineView:shouldExpandItem:)] &&
            ![delegate outlineView:self shouldExpandItem:item]) {
            return;
        }
        [self _expandNode:node deep:deep];
    }
}

/* --- Selection --- */

static int _cr_compare_rows(const void *a, const void *b) {
    NSInteger x = *(const NSInteger *)a, y = *(const NSInteger *)b;
    return x < y ? -1 : (x > y ? 1 : 0);
}

- (NSIndexSet *)selectedRowIndexes {
    [self _flushReload];
    NSInteger count = [_model numberOfSelectedNodes];
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    if (count == 0) return set;
    NSInteger *rows = malloc((size_t)count * sizeof(NSInteger));
    if (!rows) return set;
    NSInteger n = 0;
    for (NSInteger i = 0; i < count; i++) {
        NSInteger row = [_model rowOfNode:[_model selectedNodeAtIndex:i]];
        if (row >= 0) rows[n++] = row;
    }
    qsort(rows, (size_t)n, sizeof(NSInteger), _cr_compare_rows);
    for (NSInteger i = 0; i < n; i++) [set addIndex:(NSUInteger)rows[i]];
    free(rows);
    return set;
}

- (NSInteger)numberOfSelectedRows {
    return [_model numberOfSelectedNodes];
}

- (NSInteger)selectedRow {
    [self _flushReload];
    CROutlineNode *lead = _leadItem ? [_model nodeForItem:_leadItem] : NULL;
    if (lead && lead->selectedSlot >= 0) return [_model rowOfNode:lead];
    NSIndexSet *rows = [self selectedRowIndexes];
    return rows.count ? (NSInteger)rows.lastIndex : -1;
}

- (BOOL)isRowSelected:(NSInteger)row {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtRow:row];
    return node && node->selectedSlot >= 0;
}

- (NSInteger)clickedRow {
    return _clickedRow;
}

- (NSInteger)clickedColumn {
    return _clickedRow < 0 ? -1 : 0;
}

- (void)_postSelectionChanged {
    id<NSOutlineViewDelegate> delegate = self.delegate;
    NSNotification *n = [NSNotification notificationWithName:NSOutlineViewSelectionDidChangeNotification object:self];
    if ([delegate respondsToSelector:@selector(outlineViewSelectionDidChange:)]) {
        [delegate outlineViewSelectionDidChange:n];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSOutlineViewSelectionDidChangeNotification object:self];
}

/* The nodes of rows, in order */
- (NSArray<NSValue *> *)_nodesOfRows:(NSIndexSet *)rows {
    NSMutableArray<NSValue *> *nodes = [NSMutableArray array];
    CROutlineNode *node = NULL;
    NSInteger nodeRow = -2;
    for (NSUInteger row = rows.firstIndex; row != NSNotFound; row = [rows indexGreaterThanIndex:row]) {
        if (nodeRow + 1 == (NSInteger)row && node) {
            node = [_model nodeAfter:node];
        }
        else {
            node = [_model nodeAtRow:(NSInteger)row];
        }
        nodeRow = (NSInteger)row;
        if (!node) break;
        [nodes addObject:[NSValue valueWithPointer:node]];
    }
    return nodes;
}

/* Makes these nodes the selection (or adds them); posts the change once, and nothing when there is none */
- (void)_applySelectionNodes:(NSArray<NSValue *> *)nodes extend:(BOOL)extend {
    NSInteger before = [_model numberOfSelectedNodes];
    BOOL changed = NO;
    if (!extend) {
        /* (the nodes are those of different rows: the same as the selected ones when as many and all selected) */
        BOOL same = (NSInteger)nodes.count == before;
        for (NSUInteger i = 0; same && i < nodes.count; i++) {
            CROutlineNode *node = [nodes[i] pointerValue];
            if (node->selectedSlot < 0) same = NO;
        }
        if (same) return;
        [_model deselectAll];
        changed = before > 0;
    }
    for (NSValue *value in nodes) {
        CROutlineNode *node = value.pointerValue;
        if (node->selectedSlot < 0) {
            [_model selectNode:node];
            changed = YES;
        }
        _leadItem = [self _itemOfNode:node];
    }
    if (!changed) return;
    [self _refreshSelectionOfRows];
    [self _postSelectionChanged];
}

- (void)_refreshSelectionOfRows {
    for (_CROutlineLive *live in _live) {
        live->view.selected = live->node->selectedSlot >= 0;
    }
    [self setNeedsDisplay:YES];
}

- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend {
    if (_reloadScheduled) {
        if (extend && _pendingSelection) {
            NSMutableIndexSet *merged = [_pendingSelection mutableCopy];
            if (indexes) {
                for (NSUInteger i = indexes.firstIndex; i != NSNotFound; i = [indexes indexGreaterThanIndex:i]) [merged addIndex:i];
            }
            _pendingSelection = merged;
        }
        else {
            _pendingSelection = indexes ? [indexes copy] : [NSIndexSet indexSet];
        }
        return;
    }
    NSMutableIndexSet *valid = [NSMutableIndexSet indexSet];
    NSInteger count = [_model numberOfRows];
    for (NSUInteger i = indexes ? indexes.firstIndex : NSNotFound; i != NSNotFound; i = [indexes indexGreaterThanIndex:i]) {
        if ((NSInteger)i < count) [valid addIndex:i];
    }
    if (!self.allowsMultipleSelection && valid.count > 1) {
        NSUInteger last = valid.lastIndex;
        valid = [NSMutableIndexSet indexSetWithIndex:last];
    }
    NSMutableArray<NSValue *> *nodes = [[self _nodesOfRows:valid] mutableCopy];
    [self _applySelectionNodes:nodes extend:extend];
}

- (void)selectRow:(NSInteger)row byExtendingSelection:(BOOL)extend {
    if (row >= 0) [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:extend];
}

- (void)deselectAll:(id)sender {
    (void)sender;
    [self _flushReload];
    if ([_model numberOfSelectedNodes] == 0) return;
    [_model deselectAll];
    [self _refreshSelectionOfRows];
    [self _postSelectionChanged];
}

- (void)selectAll:(id)sender {
    (void)sender;
    [self _flushReload];
    if (!self.allowsMultipleSelection) return;
    NSInteger count = [_model numberOfRows];
    if (count > 0) [self selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)count)] byExtendingSelection:NO];
}

/* What the delegate makes of the selection which the user proposes: a set of rows */
- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows {
    id<NSOutlineViewDelegate> delegate = self.delegate;
    NSIndexSet *result = rows;
    if ([delegate respondsToSelector:@selector(outlineView:selectionIndexesForProposedSelection:)]) {
        result = [delegate outlineView:self selectionIndexesForProposedSelection:rows];
    }
    else if ([delegate respondsToSelector:@selector(tableView:selectionIndexesForProposedSelection:)]) {
        result = [(id<NSTableViewDelegate>)delegate tableView:self selectionIndexesForProposedSelection:rows];
    }
    else if ([delegate respondsToSelector:@selector(outlineView:shouldSelectItem:)]) {
        NSMutableIndexSet *allowed = [NSMutableIndexSet indexSet];
        for (NSUInteger row = rows.firstIndex; row != NSNotFound; row = [rows indexGreaterThanIndex:row]) {
            if ([delegate outlineView:self shouldSelectItem:[self itemAtRow:(NSInteger)row]]) [allowed addIndex:row];
        }
        result = allowed;
    }
    /* a group row is a title and is not selected by the user */
    NSMutableIndexSet *filtered = [NSMutableIndexSet indexSet];
    for (NSUInteger row = result.firstIndex; row != NSNotFound; row = [result indexGreaterThanIndex:row]) {
        CROutlineNode *node = [_model nodeAtRow:(NSInteger)row];
        if (node && !node->group) [filtered addIndex:row];
    }
    return filtered;
}

/* What a click on a row selects, with shift (from the anchor) and command or control (toggle) as AppKit does it */
- (void)_clickSelectNode:(CROutlineNode *)node modifiers:(NSEventModifierFlags)modifiers {
    NSInteger row = [_model rowOfNode:node];
    NSMutableIndexSet *proposed = [NSMutableIndexSet indexSet];
    BOOL multiple = self.allowsMultipleSelection;
    CROutlineNode *anchor = _anchorItem ? [_model nodeForItem:_anchorItem] : NULL;
    NSInteger anchorRow = anchor ? [_model rowOfNode:anchor] : -1;
    BOOL toggle = (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0;
    if (multiple && (modifiers & NSEventModifierFlagShift) && anchorRow >= 0) {
        NSInteger lo = MIN(anchorRow, row), hi = MAX(anchorRow, row);
        [proposed addIndexesInRange:NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1))];
    }
    else if (multiple && toggle) {
        NSIndexSet *selected = [self selectedRowIndexes];
        for (NSUInteger i = selected.firstIndex; i != NSNotFound; i = [selected indexGreaterThanIndex:i]) {
            if ((NSInteger)i != row) [proposed addIndex:i];
        }
        if (node->selectedSlot < 0) [proposed addIndex:(NSUInteger)row];
        _anchorItem = [self _itemOfNode:node];
    }
    else {
        [proposed addIndex:(NSUInteger)row];
        _anchorItem = [self _itemOfNode:node];
    }
    NSIndexSet *rows = [self _delegateSelectionForProposed:proposed];
    [self _applySelectionNodes:[self _nodesOfRows:rows] extend:NO];
}

/* --- Emphasis (the selection of the outline which has the focus is in the accent colour) --- */

- (void)_updateEmphasis {
    BOOL now = [self _isEmphasized];
    if (now == _emphasizedNow) return;
    _emphasizedNow = now;
    for (_CROutlineLive *live in _live) live->view.emphasized = now;
    [self setNeedsDisplay:YES];
}

- (BOOL)becomeFirstResponder {
    BOOL ok = [super becomeFirstResponder];
    [self _updateEmphasis];
    return ok;
}

- (BOOL)resignFirstResponder {
    BOOL ok = [super resignFirstResponder];
    if (ok) { /* (the window still lists this view as the first responder at this moment) */
        _resigning = YES;
        [self _updateEmphasis];
        _resigning = NO;
    }
    return ok;
}

- (void)_windowKeyChanged:(NSNotification *)notification {
    (void)notification;
    [self _updateEmphasis];
}

/* --- Scrolling and size --- */

- (void)_scrolled:(NSNotification *)notification {
    (void)notification;
    [self _updateRows];
}

- (void)_scrollViewResized:(NSNotification *)notification {
    (void)notification;
    [self _scheduleUpdate];
}

- (void)_observeScrollView {
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll == _observedScroll) return;
    if (_observedClip) [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewBoundsDidChangeNotification object:_observedClip];
    if (_observedScroll) [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewFrameDidChangeNotification object:_observedScroll];
    _observedScroll = scroll;
    _observedClip = scroll.contentView;
    if (scroll) {
        scroll.contentView.postsBoundsChangedNotifications = YES;
        scroll.postsFrameChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_scrolled:)
                                                   name:NSViewBoundsDidChangeNotification object:scroll.contentView];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_scrollViewResized:)
                                                   name:NSViewFrameDidChangeNotification object:scroll];
    }
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    [self _observeScrollView];
    [self _scheduleUpdate];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self _observeScrollView];
    NSWindow *window = self.window;
    if (_observedWindow) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidBecomeKeyNotification object:_observedWindow];
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidResignKeyNotification object:_observedWindow];
    }
    _observedWindow = window;
    if (window) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_windowKeyChanged:)
                                                   name:NSWindowDidBecomeKeyNotification object:window];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_windowKeyChanged:)
                                                   name:NSWindowDidResignKeyNotification object:window];
    }
    [self _scheduleUpdate];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    for (_CROutlineLive *live in _live) {
        NSRect frame = live->view.frame;
        frame.size.width = newSize.width;
        live->view.frame = frame;
    }
    [self setNeedsDisplay:YES];
}

/* --- Drawing --- */

- (void)_strokeArrowForNode:(const CROutlineNode *)node atY:(CGFloat)y color:(NSColor *)color {
    CGFloat left = [self _arrowLeftOfNode:node];
    CGFloat middle = y + (node->height - self.intercellSpacing.height) / 2.0 + floor(self.intercellSpacing.height / 2.0);
    NSBezierPath *path = [NSBezierPath bezierPath];
    BOOL expanded = node->expanded;
    if ([self _isSourceList]) {
        /* a chevron, pointing right or down */
        if (expanded) {
            [path moveToPoint:NSMakePoint(left, middle - 2)];
            [path lineToPoint:NSMakePoint(left + 4, middle + 2)];
            [path lineToPoint:NSMakePoint(left + 8, middle - 2)];
        }
        else {
            [path moveToPoint:NSMakePoint(left + 2, middle - 4)];
            [path lineToPoint:NSMakePoint(left + 6, middle)];
            [path lineToPoint:NSMakePoint(left + 2, middle + 4)];
        }
        path.lineWidth = 1.5;
        [color setStroke];
        [path stroke];
    }
    else {
        /* the disclosure triangle */
        if (expanded) {
            [path moveToPoint:NSMakePoint(left, middle - 2)];
            [path lineToPoint:NSMakePoint(left + 8, middle - 2)];
            [path lineToPoint:NSMakePoint(left + 4, middle + 3)];
        }
        else {
            [path moveToPoint:NSMakePoint(left + 2, middle - 4)];
            [path lineToPoint:NSMakePoint(left + 7, middle)];
            [path lineToPoint:NSMakePoint(left + 2, middle + 4)];
        }
        [color setFill];
        [path fill];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    NSColor *background = self.backgroundColor;
    if (!background) background = [self _isSourceList] ? [NSColor windowBackgroundColor] : [NSColor controlBackgroundColor];
    [background setFill];
    NSRectFill(dirtyRect);
    if (!_loaded) return;

    BOOL emphasized = [self _isEmphasized];
    if (emphasized != _emphasizedNow) [self _updateEmphasis]; /* (the rows show what the outline shows) */
    BOOL sourceList = [self _isSourceList];
    CGFloat vertical = [self _verticalMargin];
    CROutlineNode *node = [_model nodeAtOffset:MAX(dirtyRect.origin.y - vertical, 0.0)];
    if (!node) {
        [self _drawDropMark];
        return;
    }
    NSInteger row = [_model rowOfNode:node];
    CGFloat y = vertical + [_model offsetOfNode:node];
    CGFloat width = self.bounds.size.width;
    for (; node && y < NSMaxY(dirtyRect); node = [_model nodeAfter:node], row++) {
        NSRect rowRect = NSMakeRect(0, y, width, node->height);
        BOOL selected = node->selectedSlot >= 0;
        if (selected) {
            [(emphasized ? [NSColor selectedContentBackgroundColor] : [NSColor unemphasizedSelectedContentBackgroundColor]) setFill];
            if (sourceList) {
                NSRect pill = NSInsetRect(rowRect, CR_OUTLINE_SIDEBAR_INSET, 0);
                [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:CR_OUTLINE_SIDEBAR_RADIUS
                                                 yRadius:CR_OUTLINE_SIDEBAR_RADIUS] fill];
            }
            else {
                NSRectFill(rowRect);
            }
        }
        else if (!sourceList && self.usesAlternatingRowBackgroundColors && (row & 1)) {
            [[[NSColor labelColor] colorWithAlphaComponent:0.04] setFill];
            NSRectFill(rowRect);
        }
        if (node->expandable && !node->group) {
            NSColor *arrow = selected && emphasized ? [NSColor alternateSelectedControlTextColor]
                                                     : [[NSColor labelColor] colorWithAlphaComponent:0.6];
            [self _strokeArrowForNode:node atY:y color:arrow];
        }
        y += node->height;
    }
    [self _drawDropMark];
}

/* --- Events --- */

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (!hit || hit == self) return hit;
    /* the rows belong to the outline; a control which acts on a click keeps it */
    for (NSView *view = hit; view && view != self; view = view.superview) {
        if (![view isKindOfClass:[NSControl class]] || [view isKindOfClass:[NSImageView class]]) continue;
        if ([view isKindOfClass:[NSTextField class]] && !((NSTextField *)view).editable && !((NSTextField *)view).selectable) {
            continue;
        }
        return hit;
    }
    return self;
}

- (void)_activateRow {
    SEL action = self.doubleAction ? self.doubleAction : self.action;
    if (action) [self sendAction:action to:self.target];
}

- (void)mouseDown:(NSEvent *)event {
    [self _flushReload];
    [self _updateRows];
    NSWindow *window = self.window;
    if (window.firstResponder != self) [window makeFirstResponder:self];
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    CROutlineNode *node = [_model nodeAtOffset:point.y - [self _verticalMargin]];
    _pressActive = NO;
    _deferredClickItem = nil;
    if (!node) {
        _clickedRow = -1;
        if (self.allowsEmptySelection) [self deselectAll:nil];
        return;
    }
    _clickedRow = [_model rowOfNode:node];
    NSEventModifierFlags modifiers = event.modifierFlags;
    /* the disclosure arrow */
    if (node->expandable && !node->group && [self _outlineColumn]) {
        CGFloat left = [self _arrowLeftOfNode:node];
        if (point.x >= left - 4.0 && point.x <= left + CR_OUTLINE_ARROW_WIDTH + 2.0) {
            [self _userToggleNode:node deep:(modifiers & NSEventModifierFlagOption) != 0];
            return;
        }
    }
    id item = [self _itemOfNode:node];
    BOOL plain = (modifiers & (NSEventModifierFlagShift | NSEventModifierFlagCommand | NSEventModifierFlagControl)) == 0;
    BOOL canDrag = [_outlineDataSource respondsToSelector:@selector(outlineView:pasteboardWriterForItem:)];
    if (plain && node->selectedSlot >= 0 && [_model numberOfSelectedNodes] > 1 && canDrag) {
        /* it may be the start of a drag of all of them: the click is done when the mouse goes up */
        _deferredClickItem = item;
        _deferredClickModifiers = modifiers;
    }
    else {
        [self _clickSelectNode:node modifiers:modifiers];
    }
    if (canDrag && !node->group) {
        _pressActive = YES;
        _pressPoint = point;
        _pressItem = item;
        _pressEvent = event;
    }
    if (event.clickCount == 2) {
        _deferredClickItem = nil;
        [self _activateRow];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (!_pressActive) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat dx = point.x - _pressPoint.x, dy = point.y - _pressPoint.y;
    if (dx * dx + dy * dy < CR_OUTLINE_DRAG_DISTANCE * CR_OUTLINE_DRAG_DISTANCE) return;
    _pressActive = NO;
    _deferredClickItem = nil;
    CROutlineNode *node = _pressItem ? [_model nodeForItem:_pressItem] : NULL;
    if (!node) return;
    if (node->selectedSlot < 0) [self _applySelectionNodes:@[[NSValue valueWithPointer:node]] extend:NO];
    [self _beginDragWithEvent:event];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    _pressActive = NO;
    if (_deferredClickItem) {
        CROutlineNode *node = [_model nodeForItem:_deferredClickItem];
        if (node) [self _clickSelectNode:node modifiers:_deferredClickModifiers];
        _deferredClickItem = nil;
    }
    _pressItem = nil;
    _pressEvent = nil;
    if (_clickedRow >= 0) {
        if (self.action && !self.doubleAction) [self sendAction:self.action to:self.target];
    }
    _clickedRow = -1;
}

- (void)rightMouseDown:(NSEvent *)event {
    [self _flushReload];
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSWindow *window = self.window;
    if (window.firstResponder != self) [window makeFirstResponder:self];
    _clickedRow = [self rowAtPoint:point];
    [super rightMouseDown:event];
    _clickedRow = -1;
}

- (BOOL)_moveLeadByRows:(NSInteger)delta extend:(BOOL)extend {
    NSInteger count = [_model numberOfRows];
    if (count == 0) return NO;
    NSInteger row = [self selectedRow];
    NSInteger target = row < 0 ? (delta > 0 ? 0 : count - 1) : row + delta;
    target = MAX(0, MIN(count - 1, target));
    /* a group row is skipped */
    CROutlineNode *node = [_model nodeAtRow:target];
    while (node && node->group && target + (delta > 0 ? 1 : -1) >= 0 && target + (delta > 0 ? 1 : -1) < count) {
        target += delta > 0 ? 1 : -1;
        node = [_model nodeAtRow:target];
    }
    if (!node || node->group) return YES;
    NSIndexSet *proposed;
    CROutlineNode *anchor = _anchorItem ? [_model nodeForItem:_anchorItem] : NULL;
    NSInteger anchorRow = anchor ? [_model rowOfNode:anchor] : row;
    if (anchorRow < 0) anchorRow = row; /* (the anchor was hidden) */
    if (extend && self.allowsMultipleSelection && anchorRow >= 0) {
        NSInteger lo = MIN(anchorRow, target), hi = MAX(anchorRow, target);
        proposed = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1))];
    }
    else {
        proposed = [NSIndexSet indexSetWithIndex:(NSUInteger)target];
        _anchorItem = [self _itemOfNode:node];
    }
    NSIndexSet *rows = [self _delegateSelectionForProposed:proposed];
    [self _applySelectionNodes:[self _nodesOfRows:rows] extend:NO];
    _leadItem = [self _itemOfNode:node];
    [self scrollRowToVisible:target];
    return YES;
}

- (void)_scrollByPages:(CGFloat)pages {
    NSRect visible = [self _visibleRect];
    CGFloat y = visible.origin.y + pages * visible.size.height;
    y = MAX(0.0, MIN(y, self.frame.size.height - visible.size.height));
    [self scrollPoint:NSMakePoint(visible.origin.x, y)];
}

- (void)keyDown:(NSEvent *)event {
    NSString *characters = event.characters;
    unichar key = characters.length ? [characters characterAtIndex:0] : 0;
    NSEventModifierFlags modifiers = event.modifierFlags;
    BOOL shift = (modifiers & NSEventModifierFlagShift) != 0;
    BOOL option = (modifiers & NSEventModifierFlagOption) != 0;
    [self _flushReload];
    switch (key) {
        case kOutlineKeyUp:
            if ([self _moveLeadByRows:-1 extend:shift]) return;
            break;
        case kOutlineKeyDown:
            if ([self _moveLeadByRows:1 extend:shift]) return;
            break;
        case kOutlineKeyLeft: {
            NSInteger row = [self selectedRow];
            CROutlineNode *node = row >= 0 ? [_model nodeAtRow:row] : NULL;
            if (!node) return;
            if (node->expandable && node->expanded && !node->group) {
                [self _userToggleNode:node deep:option];
            }
            else if (node->parent && node->parent->parent) {
                NSInteger parentRow = [_model rowOfNode:node->parent];
                if (parentRow >= 0) {
                    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)parentRow] byExtendingSelection:NO];
                    [self scrollRowToVisible:parentRow];
                }
            }
            return;
        }
        case kOutlineKeyRight: {
            NSInteger row = [self selectedRow];
            CROutlineNode *node = row >= 0 ? [_model nodeAtRow:row] : NULL;
            if (node && node->expandable && !node->expanded && !node->group) [self _userToggleNode:node deep:option];
            return;
        }
        case kOutlineKeyHome:
            [self scrollPoint:NSMakePoint(0, 0)];
            return;
        case kOutlineKeyEnd:
            [self scrollPoint:NSMakePoint(0, MAX(self.frame.size.height - [self _visibleRect].size.height, 0.0))];
            return;
        case kOutlineKeyPageUp:
            [self _scrollByPages:-0.9];
            return;
        case kOutlineKeyPageDown:
            [self _scrollByPages:0.9];
            return;
        case '\r':
        case 3:
            if ([self selectedRow] >= 0) [self _activateRow];
            return;
        default:
            break;
    }
    if ((modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) && (key == 'a' || key == 'A')) {
        [self selectAll:nil];
        return;
    }
    [super keyDown:event];
}

/* --- Drag and drop --- */

- (id)_dndDataSource {
    return _outlineDataSource;
}

- (void)setDropItem:(id)item dropChildIndex:(NSInteger)index {
    _dropItem = item;
    _dropChildIndex = index;
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return [super draggingSession:session sourceOperationMaskForDraggingContext:context];
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if ([ds respondsToSelector:@selector(outlineView:draggingSession:endedAtPoint:operation:)]) {
        [ds outlineView:self draggingSession:session endedAtPoint:screenPoint operation:operation];
    }
}

- (NSArray *)_itemsOfRows:(NSIndexSet *)rows {
    NSMutableArray *items = [NSMutableArray array];
    for (NSValue *value in [self _nodesOfRows:rows]) {
        [items addObject:[self _itemOfNode:value.pointerValue]];
    }
    return items;
}

/* The selected rows are dragged: each with its writer, and the picture of its row when it has a view */
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    NSMutableArray<NSDraggingItem *> *items = [NSMutableArray array];
    if (![ds respondsToSelector:@selector(outlineView:pasteboardWriterForItem:)]) return items;
    for (NSValue *value in [self _nodesOfRows:rows]) {
        CROutlineNode *node = value.pointerValue;
        id<NSPasteboardWriting> writer = [ds outlineView:self pasteboardWriterForItem:[self _itemOfNode:node]];
        if (!writer) continue;
        NSDraggingItem *dragItem = [[NSDraggingItem alloc] initWithPasteboardWriter:writer];
        NSRect frame = [self _frameOfRowNode:node];
        NSImage *picture = nil;
        NSInteger index = [_model rowOfNode:node] - _liveFirst;
        if (index >= 0 && index < (NSInteger)_live.count) {
            NSView *rowView = _live[(NSUInteger)index]->view;
            NSBitmapImageRep *rep = [rowView bitmapImageRepForCachingDisplayInRect:rowView.bounds];
            if (rep) {
                [rowView cacheDisplayInRect:rowView.bounds toBitmapImageRep:rep];
                picture = [[NSImage alloc] initWithSize:rowView.bounds.size];
                [picture addRepresentation:rep];
            }
        }
        [dragItem setDraggingFrame:NSMakeRect(frame.origin.x, frame.origin.y, MIN(frame.size.width, 360.0), frame.size.height)
                          contents:picture];
        [items addObject:dragItem];
    }
    return items;
}

- (void)_beginDragWithEvent:(NSEvent *)event {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    NSIndexSet *rows = [self selectedRowIndexes];
    NSArray<NSDraggingItem *> *items = [self _dndItemsForRows:rows];
    if (items.count == 0) return;
    NSDraggingSession *session = [self beginDraggingSessionWithItems:items event:event source:self];
    if ([ds respondsToSelector:@selector(outlineView:draggingSession:willBeginAtPoint:forItems:)]) {
        [ds outlineView:self draggingSession:session willBeginAtPoint:[NSEvent mouseLocation] forItems:[self _itemsOfRows:rows]];
    }
}

/* The proposal for the point: on an item (the middle of its row), or a place among the children of its parent (the
   edges of its row; below an item which shows its children: their first place) */
- (void)_proposeForPoint:(NSPoint)point {
    CGFloat vertical = [self _verticalMargin];
    CROutlineNode *node = [_model nodeAtOffset:point.y - vertical];
    if (!node) {
        _dropItem = nil;
        _dropChildIndex = _model.root->childCount;
        if (point.y < vertical) _dropChildIndex = 0;
        return;
    }
    CGFloat top = vertical + [_model offsetOfNode:node];
    CGFloat f = (point.y - top) / MAX(node->height, 1.0);
    CROutlineNode *parent = node->parent;
    id parentItem = parent->parent ? [self _itemOfNode:parent] : nil;
    if (f < 0.25) {
        _dropItem = parentItem;
        _dropChildIndex = node->index;
    }
    else if (f > 0.75) {
        if (node->expanded && node->childCount > 0) {
            _dropItem = [self _itemOfNode:node];
            _dropChildIndex = 0;
        }
        else {
            _dropItem = parentItem;
            _dropChildIndex = node->index + 1;
        }
    }
    else {
        _dropItem = [self _itemOfNode:node];
        _dropChildIndex = NSOutlineViewDropOnItemIndex;
    }
}

- (void)_autoscrollForPoint:(NSPoint)point {
    NSRect visible = [self _visibleRect];
    CGFloat edge = 24.0;
    if (point.y < visible.origin.y + edge) {
        [self scrollPoint:NSMakePoint(visible.origin.x, MAX(visible.origin.y - 12.0, 0.0))];
    }
    else if (point.y > NSMaxY(visible) - edge) {
        [self scrollPoint:NSMakePoint(visible.origin.x, MIN(visible.origin.y + 12.0, MAX(self.frame.size.height - visible.size.height, 0.0)))];
    }
}

- (NSDragOperation)_dropUpdate:(id<NSDraggingInfo>)info {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    _dropShown = NO;
    if (![ds respondsToSelector:@selector(outlineView:validateDrop:proposedItem:proposedChildIndex:)]) {
        [self setNeedsDisplay:YES];
        return NSDragOperationNone;
    }
    NSPoint point = [self convertPoint:info.draggingLocation fromView:nil];
    [self _autoscrollForPoint:point];
    [self _flushReload];
    [self _proposeForPoint:point];
    NSDragOperation operation = [ds outlineView:self validateDrop:info proposedItem:_dropItem proposedChildIndex:_dropChildIndex];
    _dropShown = operation != NSDragOperationNone;
    [self setNeedsDisplay:YES];
    return operation;
}

- (void)_dropClear {
    _dropShown = NO;
    [self setNeedsDisplay:YES];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return [self _dropUpdate:sender];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return [self _dropUpdate:sender];
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self _dropClear];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    if (!_dropShown) [self _dropUpdate:sender];
    if (!_dropShown) [self _dropClear];
    return _dropShown;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (!_dropShown) [self _dropUpdate:sender];
    BOOL ok = NO;
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if (_dropShown && [ds respondsToSelector:@selector(outlineView:acceptDrop:item:childIndex:)]) {
        ok = [ds outlineView:self acceptDrop:sender item:_dropItem childIndex:_dropChildIndex];
    }
    [self _dropClear];
    return ok;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self _dropClear];
}

/* What the drop mark shows, for the tests: "on N" (a frame around row N), "above N" (a line over row N), "below N" (a
   line under the last row N), "all" (a frame around the outline); nil when there is none */
- (NSString *)_dropMarkDescription {
    if (!_dropShown || self.draggingDestinationFeedbackStyle == NSTableViewDraggingDestinationFeedbackStyleNone) return nil;
    CROutlineNode *parent = _dropItem ? [_model nodeForItem:_dropItem] : _model.root;
    if (!parent) return nil;
    if (_dropChildIndex == NSOutlineViewDropOnItemIndex) {
        if (!_dropItem) return @"all";
        NSInteger row = [_model rowOfNode:parent];
        return row < 0 ? nil : [NSString stringWithFormat:@"on %ld", (long)row];
    }
    if (_dropChildIndex < parent->childCount) {
        return [NSString stringWithFormat:@"above %ld", (long)[_model rowOfNode:parent->children[_dropChildIndex]]];
    }
    NSInteger next = parent->parent ? [_model rowOfNode:parent] + (NSInteger)[_model numberOfRowsOfNode:parent] : [_model numberOfRows];
    if (next >= [_model numberOfRows]) return [NSString stringWithFormat:@"below %ld", (long)([_model numberOfRows] - 1)];
    return [NSString stringWithFormat:@"above %ld", (long)next];
}

/* The mark of the drop target: a frame around the item, a line between rows, a frame around the outline */
- (void)_drawDropMark {
    if (!_dropShown || self.draggingDestinationFeedbackStyle == NSTableViewDraggingDestinationFeedbackStyleNone) return;
    CGFloat vertical = [self _verticalMargin];
    NSColor *color = [NSColor selectedContentBackgroundColor];
    [color setStroke];
    [color setFill];
    CROutlineNode *parent = _dropItem ? [_model nodeForItem:_dropItem] : _model.root;
    if (!parent) return;
    if (_dropChildIndex == NSOutlineViewDropOnItemIndex) {
        if (!_dropItem) {
            NSBezierPath *frame = [NSBezierPath bezierPathWithRect:NSInsetRect(self.bounds, 1, 1)];
            frame.lineWidth = 2.0;
            [frame stroke];
            return;
        }
        if ([_model rowOfNode:parent] < 0) return;
        NSRect rect = NSInsetRect([self _frameOfRowNode:parent], 1, 1);
        NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:4 yRadius:4];
        frame.lineWidth = 2.0;
        [frame stroke];
        return;
    }
    CGFloat y;
    if (_dropChildIndex < parent->childCount) {
        y = vertical + [_model offsetOfNode:parent->children[_dropChildIndex]];
    }
    else if (parent->parent) {
        if ([_model rowOfNode:parent] < 0) return;
        y = vertical + [_model offsetOfNode:parent] + parent->height + (parent->expanded || parent->group ? parent->below.height : 0.0);
    }
    else {
        y = vertical + [_model height];
    }
    NSRectFill(NSMakeRect(0, y - 1.0, self.bounds.size.width, 2.0));
}

@end
