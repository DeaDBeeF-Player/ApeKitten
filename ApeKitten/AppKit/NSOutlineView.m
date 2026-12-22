/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The outline: the table's row machinery (_CRTableRows.m) on a tree model. The items which were asked for are in a tree
 * with partial sums (_CROutlineModel.m), so that the row of an item, the item of a row, the place of a row, expanding and
 * collapsing cost the depth of the tree times the logarithm of the number of siblings, and what is collapsed costs
 * nothing. The outline overrides the row model hooks of "CRRowModel" (_CRTables.h): rows, heights, selection, the cells
 * and where they are, the arrows, the disclosure clicks, the keys which expand and collapse, and the drop proposal in
 * terms of items.
 *
 * Memory: a loaded item costs one node (about 110 bytes), a place in the hash table of the items (24 to 48 bytes) and
 * 16 bytes of partial sums; the views are those of the rows which show, and the reuse queues hold no more than a screen.
 *
 * Only AppKit's public API is used here (the table's internal geometry helpers apart). Not there: type select,
 * insertItemsAtIndexes: and friends (reloadItem:reloadChildren: does it), the drag of items by
 * -outlineView:writeItems:toPasteboard:.
 */

#import "_CRTables.h"
#import "_CROutlineModel.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSOutlineViewItemDidExpandNotification = @"NSOutlineViewItemDidExpandNotification";
NSString *const NSOutlineViewItemDidCollapseNotification = @"NSOutlineViewItemDidCollapseNotification";
NSString *const NSOutlineViewSelectionDidChangeNotification = @"NSOutlineViewSelectionDidChangeNotification";

/* The width of the outline cell (AppKit's -frameOfOutlineCellAtRow:, the place of the disclosure arrow; measured on
   macOS, where the cell of the row starts right after it) */
#define CR_OUTLINE_ARROW_WIDTH 13.0

/* The characters of the function keys (AppKit's NSLeftArrowFunctionKey and NSRightArrowFunctionKey) */
enum {
    kOutlineKeyLeft = 0xF702,
    kOutlineKeyRight = 0xF703,
};

static NSString *const CROutlineTextCellIdentifier = @"_CROutlineTextCell";

@interface NSOutlineView () <CROutlineModelSource>
@end

/* The shapes of the arrows (8 pt wide), with the arrow's left edge and middle at the origin: a chevron of a source list,
   pointing right or down, and the disclosure triangle; one path for each, made when first needed */
static NSBezierPath *g_arrowShapes[2][2];
static NSUInteger g_arrowShapesMade, g_arrowColorsMade;

static NSBezierPath *_CROutlineArrowShape(BOOL sourceList, BOOL expanded) {
    NSBezierPath *path = g_arrowShapes[sourceList ? 1 : 0][expanded ? 1 : 0];
    if (path) return path;
    path = [NSBezierPath bezierPath];
    if (sourceList) {
        if (expanded) {
            [path moveToPoint:NSMakePoint(0, -2)];
            [path lineToPoint:NSMakePoint(4, 2)];
            [path lineToPoint:NSMakePoint(8, -2)];
        } else {
            [path moveToPoint:NSMakePoint(2, -4)];
            [path lineToPoint:NSMakePoint(6, 0)];
            [path lineToPoint:NSMakePoint(2, 4)];
        }
        path.lineWidth = 1.5;
    } else if (expanded) {
        [path moveToPoint:NSMakePoint(0, -2)];
        [path lineToPoint:NSMakePoint(8, -2)];
        [path lineToPoint:NSMakePoint(4, 3)];
    } else {
        [path moveToPoint:NSMakePoint(2, -4)];
        [path lineToPoint:NSMakePoint(7, 0)];
        [path lineToPoint:NSMakePoint(2, 4)];
    }
    g_arrowShapes[sourceList ? 1 : 0][expanded ? 1 : 0] = path;
    g_arrowShapesMade++;
    return path;
}

@implementation NSOutlineView {
    CROutlineModel *_model;
    id _leadItem;        /* the item most recently selected (selectedRow) */
    id _anchorItem;      /* where a selection with shift starts */
    id _dropItem;        /* the drop target: an item and a place among its children, or on the item */
    NSInteger _dropChildIndex;
    BOOL _dropShown;
    NSMutableArray *_titleStyled; /* {field, font, colour} of the fields given the section title style */
    /* What the data source and the delegate answer to, found out once for the pair (asking for every item of a tree
       with 40,000 of them costs more than the answers do) */
    __unsafe_unretained id _capDelegate, _capSource; /* only compared, never used */
    BOOL _capValid, _capHasCount, _capHasExpandable, _capHasGroup, _capHasHeight;
    /* The colours of the arrows: the semantic colours are one long-lived object each which a change of the theme or of
       the appearance updates in place, so the objects are kept, and the 60 % label colour made from one is made again
       when its source has changed */
    NSColor *_arrowLabel, *_arrowSelected, *_arrowDim;
    CGFloat _arrowDimSource[4];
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
        _dropChildIndex = NSOutlineViewDropOnItemIndex;
        /* APEKITTEN STUB: autoresizesOutlineColumn is kept (YES by default, as in AppKit) and has no effect: the
           outline column is not resized when items expand or collapse */
        _autoresizesOutlineColumn = YES;
    }
    return self;
}

/* --- The model's source --- */

- (void)_ensureCapsForDelegate:(id)delegate {
    id ds = _outlineDataSource;
    if (_capValid && delegate == _capDelegate && ds == _capSource) return;
    _capDelegate = delegate;
    _capSource = ds;
    _capHasCount = [ds respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)];
    _capHasExpandable = [ds respondsToSelector:@selector(outlineView:isItemExpandable:)];
    _capHasGroup = [delegate respondsToSelector:@selector(outlineView:isGroupItem:)];
    _capHasHeight = [delegate respondsToSelector:@selector(outlineView:heightOfRowByItem:)];
    _capValid = YES;
}

- (void)setDelegate:(id<NSOutlineViewDelegate>)delegate {
    _capValid = NO;
    [super setDelegate:delegate];
}

- (NSInteger)_modelNumberOfChildrenOfItem:(id)item {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    [self _ensureCapsForDelegate:self.delegate];
    if (!_capHasCount) return 0;
    return [ds outlineView:self numberOfChildrenOfItem:item];
}

- (id)_modelChild:(NSInteger)index ofItem:(id)item {
    return [_outlineDataSource outlineView:self child:index ofItem:item];
}

/* The height of a row with the space between rows */
- (CGFloat)_heightForItem:(id)item group:(BOOL)group {
    return [self _heightForItem:item group:group delegate:self.delegate];
}

- (CGFloat)_heightForItem:(id)item group:(BOOL)group delegate:(id<NSOutlineViewDelegate>)delegate {
    [self _ensureCapsForDelegate:delegate];
    CGFloat height;
    if (_capHasHeight) {
        height = [delegate outlineView:self heightOfRowByItem:item];
    } else if (group && [self _isSourceList]) {
        /* as AppKit: a section title of a source list is shorter than the other rows */
        height = 19.0;
    } else {
        height = self.rowHeight;
    }
    return height + self.intercellSpacing.height;
}

- (void)_modelDescribeItem:(id)item expandable:(BOOL *)expandable group:(BOOL *)group height:(CGFloat *)height {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    id<NSOutlineViewDelegate> delegate = self.delegate;
    [self _ensureCapsForDelegate:delegate];
    *expandable = _capHasExpandable && [ds outlineView:self isItemExpandable:item];
    *group = _capHasGroup && [delegate outlineView:self isGroupItem:item];
    *height = [self _heightForItem:item group:*group delegate:delegate];
}

/* --- Loading --- */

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
    } else {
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
    } else {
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

/* The row height, the spacing and the style are in the heights of the rows */
- (void)_heightsChanged {
    if (!_loaded) return;
    [_model reloadHeights];
    [self _contentChanged];
}

- (void)setIndentationPerLevel:(CGFloat)indentationPerLevel {
    _indentationPerLevel = indentationPerLevel;
    if (_loaded) [self _contentChanged];
}

- (void)setOutlineTableColumn:(NSTableColumn *)outlineTableColumn {
    _outlineTableColumn = outlineTableColumn;
    if (_loaded) [self _contentChanged];
}

/* --- The row model --- */

- (NSInteger)_modelRowCount { return [_model numberOfRows]; }

- (CGFloat)_modelHeightOfRow:(NSInteger)row {
    CROutlineNode *node = [_model nodeAtRow:row];
    return node ? node->height : 0.0;
}

- (CGFloat)_modelOffsetOfRow:(NSInteger)row {
    CROutlineNode *node = [_model nodeAtRow:row];
    return node ? [_model offsetOfNode:node] : [_model height];
}

- (NSInteger)_modelRowAtOffset:(CGFloat)offset {
    CROutlineNode *node = [_model nodeAtOffset:offset];
    return node ? [_model rowOfNode:node] : -1;
}

- (CGFloat)_modelTotalHeight { return [_model height]; }

- (BOOL)_modelRowIsGroup:(NSInteger)row {
    CROutlineNode *node = [_model nodeAtRow:row];
    return node && node->group;
}

- (BOOL)_modelRowSelected:(NSInteger)row {
    CROutlineNode *node = [_model nodeAtRow:row];
    return node && node->selectedSlot >= 0;
}

- (NSInteger)_modelNumberOfSelected { return [_model numberOfSelectedNodes]; }

- (BOOL)_modelRowCanDrag:(NSInteger)row { return ![self _modelRowIsGroup:row]; }

- (NSTableColumn *)_outlineColumn {
    if (_outlineTableColumn) return _outlineTableColumn;
    for (NSTableColumn *column in _columns) {
        if (!column.hidden) return column;
    }
    return nil;
}

/* The level which shows: the children of a group row are not further in than the group */
- (NSInteger)_visualLevelOfNode:(const CROutlineNode *)node {
    NSInteger level = 0;
    for (const CROutlineNode *up = node->parent; up && up->parent; up = up->parent) {
        if (!up->group) level++;
    }
    return level;
}

/* How deep a node is, group rows counted (AppKit's level: a group is 0, its children 1) */
- (NSInteger)_depthOfNode:(const CROutlineNode *)node {
    NSInteger depth = 0;
    for (const CROutlineNode *up = node->parent; up && up->parent; up = up->parent) depth++;
    return depth;
}

/* The left of the outline cell of a node. As AppKit (measured with a source list, an inset and a full width table): the
   column's rectangle starts 6 pt left of its cells' margin (plain tables: at 0), the arrow's cell 2 pt in from there,
   and each level 'indentationPerLevel' further. */
- (CGFloat)_arrowLeftOfNode:(const CROutlineNode *)node {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    CGFloat indent = _indentationPerLevel > 0.0 ? _indentationPerLevel : 16.0;
    CGFloat column = [self _effectiveStyle] == NSTableViewStylePlain ? 0.0 : left - 6.0;
    return column + 2.0 + (CGFloat)[self _visualLevelOfNode:node] * indent;
}

- (NSRect)frameOfOutlineCellAtRow:(NSInteger)row {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node || !node->expandable || node->group) return NSZeroRect;
    CGFloat spacing = self.intercellSpacing.height;
    return NSMakeRect([self _arrowLeftOfNode:node], [self _rowsTop] + [_model offsetOfNode:node] + floor(spacing / 2.0),
                      CR_OUTLINE_ARROW_WIDTH, MAX(node->height - spacing, 0.0));
}

/* A cell's frame in its row */
- (NSRect)_cellFrameForColumn:(NSUInteger)column row:(NSInteger)row {
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node || column >= _columns.count) return NSZeroRect;
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    NSTableColumn *tableColumn = _columns[column];
    CGFloat x = [self _xOfColumn:column];
    CGFloat width = tableColumn.width;
    if (tableColumn == [self _outlineColumn] && !node->group) {
        CGFloat indent = [self _arrowLeftOfNode:node] - left + CR_OUTLINE_ARROW_WIDTH;
        x += indent;
        width -= indent;
    } else if (tableColumn == [self _outlineColumn] && [self _isSourceList]) {
        /* the title of a section of a source list starts 2 pt before the other cells (measured on macOS) */
        x -= 2.0;
        width += 2.0;
    }
    CGFloat spacing = self.intercellSpacing.height;
    return NSMakeRect(x, floor(spacing / 2.0), MAX(width, 0.0), MAX(node->height - spacing, 0.0));
}

- (NSRect)_frameOfRowNode:(const CROutlineNode *)node {
    return NSMakeRect(0, [self _rowsTop] + [_model offsetOfNode:node], self.frame.size.width, node->height);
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
        field.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    if ([value isKindOfClass:[NSAttributedString class]]) {
        field.attributedStringValue = value;
    } else {
        field.stringValue = value ? ([value description] ?: @"") : @"";
    }
    return field;
}

- (NSView *)_makeCellViewForColumn:(NSTableColumn *)column row:(NSInteger)row {
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node) return nil;
    id item = [self _itemOfNode:node];
    id<NSOutlineViewDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(outlineView:viewForTableColumn:item:)]) {
        return [delegate outlineView:self viewForTableColumn:column item:item];
    }
    return [self _textCellForItem:item column:column];
}

/* As AppKit: the text of a section title of a source list is small, bold and grey */
- (void)_styleCell:(NSView *)cell ofRow:(NSInteger)row {
    NSTextField *field = [self _textFieldOfCell:cell];
    if (!field) return;
    /* a cell view which was a section title and is reused for another row gets its own font and colour back */
    for (NSUInteger i = 0; i < _titleStyled.count; i++) {
        NSArray *saved = _titleStyled[i];
        if (saved[0] != field) continue;
        id font = saved[1], color = saved[2];
        field.font = font == NSNull.null ? nil : font;
        field.textColor = color == NSNull.null ? nil : color;
        [_titleStyled removeObjectAtIndex:i];
        break;
    }
    if (![self _isSourceList] || ![self _modelRowIsGroup:row]) return;
    if (!_titleStyled) _titleStyled = [NSMutableArray array];
    if (_titleStyled.count >= 64) [_titleStyled removeObjectAtIndex:0]; /* (cells which were never reused) */
    [_titleStyled addObject:@[field, field.font ?: NSNull.null, field.textColor ?: NSNull.null]];
    field.font = [NSFont boldSystemFontOfSize:11.0];
    field.textColor = [NSColor secondaryLabelColor];
}

- (NSTableRowView *)_delegateRowViewForRow:(NSInteger)row {
    id<NSOutlineViewDelegate> delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(outlineView:rowViewForItem:)]) return nil;
    return [delegate outlineView:self rowViewForItem:[self itemAtRow:row]];
}

/* --- Rows and items --- */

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
    return node ? [self _depthOfNode:node] : -1;
}

- (NSInteger)levelForRow:(NSInteger)row {
    [self _flushReload];
    CROutlineNode *node = [_model nodeAtRow:row];
    return node ? [self _depthOfNode:node] : -1;
}

/* --- Expanding and collapsing --- */

/* As AppKit: the notification, which the delegate gets as a method call too, names the item under "NSObject" */
- (void)_didExpand:(BOOL)expanded item:(id)item {
    NSString *name = expanded ? NSOutlineViewItemDidExpandNotification : NSOutlineViewItemDidCollapseNotification;
    NSNotification *n = [NSNotification notificationWithName:name object:self userInfo:@{@"NSObject": item}];
    id<NSOutlineViewDelegate> delegate = self.delegate;
    if (expanded && [delegate respondsToSelector:@selector(outlineViewItemDidExpand:)]) {
        [delegate outlineViewItemDidExpand:n];
    } else if (!expanded && [delegate respondsToSelector:@selector(outlineViewItemDidCollapse:)]) {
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
    } else {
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

- (NSInteger)_leadRowValue {
    CROutlineNode *lead = _leadItem ? [_model nodeForItem:_leadItem] : NULL;
    return lead ? [_model rowOfNode:lead] : -1;
}

- (void)_setLeadRowValue:(NSInteger)row {
    _leadItem = [self _itemOfNode:[_model nodeAtRow:row]];
}

- (NSInteger)_anchorRowValue {
    CROutlineNode *anchor = _anchorItem ? [_model nodeForItem:_anchorItem] : NULL;
    return anchor ? [_model rowOfNode:anchor] : -1;
}

- (void)_setAnchorRowValue:(NSInteger)row {
    _anchorItem = [self _itemOfNode:[_model nodeAtRow:row]];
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
        } else {
            node = [_model nodeAtRow:(NSInteger)row];
        }
        nodeRow = (NSInteger)row;
        if (!node) break;
        [nodes addObject:[NSValue valueWithPointer:node]];
    }
    return nodes;
}

/* Makes these rows the selection (or adds them); posts the change once, and nothing when there is none */
- (void)_applySelectionRows:(NSIndexSet *)rows extend:(BOOL)extend {
    NSArray<NSValue *> *nodes = [self _nodesOfRows:rows ?: [NSIndexSet indexSet]];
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

/* What the delegate makes of the selection which the user proposes: a set of rows */
- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows {
    id<NSOutlineViewDelegate> delegate = self.delegate;
    NSIndexSet *result = rows;
    if ([delegate respondsToSelector:@selector(outlineView:selectionIndexesForProposedSelection:)]) {
        result = [delegate outlineView:self selectionIndexesForProposedSelection:rows];
    } else if ([delegate respondsToSelector:@selector(tableView:selectionIndexesForProposedSelection:)]) {
        result = [(id<NSTableViewDelegate>)delegate tableView:self selectionIndexesForProposedSelection:rows];
    } else if ([delegate respondsToSelector:@selector(outlineView:shouldSelectItem:)]) {
        NSMutableIndexSet *allowed = [NSMutableIndexSet indexSet];
        for (NSUInteger row = rows.firstIndex; row != NSNotFound; row = [rows indexGreaterThanIndex:row]) {
            if ([delegate outlineView:self shouldSelectItem:[self itemAtRow:(NSInteger)row]]) [allowed addIndex:row];
        }
        result = allowed;
    }
    /* a group row is a title and is not selected by the user */
    NSMutableIndexSet *filtered = [NSMutableIndexSet indexSet];
    for (NSUInteger row = result.firstIndex; row != NSNotFound; row = [result indexGreaterThanIndex:row]) {
        if (![self _modelRowIsGroup:(NSInteger)row]) [filtered addIndex:row];
    }
    return filtered;
}

/* --- Drawing --- */

- (void)_strokeArrowForNode:(const CROutlineNode *)node atY:(CGFloat)y color:(NSColor *)color {
    /* (the shapes are 8 pt wide, in the middle of the outline cell) */
    CGFloat left = [self _arrowLeftOfNode:node] + (CR_OUTLINE_ARROW_WIDTH - 8.0) / 2.0;
    CGFloat middle = y + (node->height - self.intercellSpacing.height) / 2.0 + floor(self.intercellSpacing.height / 2.0);
    BOOL sourceList = [self _isSourceList];
    NSBezierPath *path = _CROutlineArrowShape(sourceList, node->expanded);
    /* (the shape is made once, with its left edge and middle at the origin, and drawn translated: the same numbers
       which the points had when each arrow made its own path) */
    NSGraphicsContext *context = [NSGraphicsContext currentContext];
    CGContextRef cg = context.CGContext;
    if (!cg) return;
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, left, middle);
    if (sourceList) {
        [color setStroke];
        [path stroke];
    } else {
        [color setFill];
        [path fill];
    }
    CGContextRestoreGState(cg);
}

/* The arrow colour of a row: the semantic colours are looked up once, not for each arrow of each paint */
- (NSColor *)_arrowColorSelectedAndEmphasized:(BOOL)selectedEmphasized {
    if (selectedEmphasized) {
        if (!_arrowSelected) _arrowSelected = [NSColor alternateSelectedControlTextColor];
        return _arrowSelected;
    }
    if (!_arrowLabel) _arrowLabel = [NSColor labelColor];
    CGFloat source[4];
    [_arrowLabel getRed:&source[0] green:&source[1] blue:&source[2] alpha:&source[3]];
    if (!_arrowDim || memcmp(source, _arrowDimSource, sizeof source) != 0) {
        memcpy(_arrowDimSource, source, sizeof source);
        _arrowDim = [_arrowLabel colorWithAlphaComponent:0.6];
        g_arrowColorsMade++;
    }
    return _arrowDim;
}

- (void)_drawDecorationsOfRow:(NSInteger)row rect:(NSRect)rect selected:(BOOL)selected emphasized:(BOOL)emphasized {
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node || !node->expandable || node->group) return;
    [self _strokeArrowForNode:node atY:rect.origin.y color:[self _arrowColorSelectedAndEmphasized:selected && emphasized]];
}

+ (NSUInteger)_arrowObjectsMade {
    return g_arrowShapesMade + g_arrowColorsMade;
}

/* --- Events --- */

/* The disclosure arrow, and Option-click (or Shift-click on the arrow, which GTK's and Windows' trees use) on a group row
   or an arrow: the whole subtree */
- (BOOL)_mouseDownHandledOnRow:(NSInteger)row point:(NSPoint)point event:(NSEvent *)event {
    CROutlineNode *node = [_model nodeAtRow:row];
    if (!node || !node->expandable) return NO;
    NSEventModifierFlags modifiers = event.modifierFlags;
    BOOL option = (modifiers & NSEventModifierFlagOption) != 0;
    if (node->group) {
        /* a group row has no arrow: Option-click opens or closes everything in it */
        if (!option) return NO;
        [self _userToggleNode:node deep:YES];
        return YES;
    }
    if ([self _outlineColumn]) {
        CGFloat left = [self _arrowLeftOfNode:node];
        if (point.x >= left - 2.0 && point.x <= left + CR_OUTLINE_ARROW_WIDTH) {
            [self _userToggleNode:node deep:option || (modifiers & NSEventModifierFlagShift) != 0];
            return YES;
        }
    }
    return NO;
}

/* Left and Right close and open (with Option or Shift the whole subtree: AppKit's and GTK's keys), the keypad's * opens
   the whole subtree (Windows' tree) */
- (BOOL)_keyDownHandled:(NSEvent *)event {
    NSString *characters = event.characters;
    unichar key = characters.length ? [characters characterAtIndex:0] : 0;
    NSEventModifierFlags modifiers = event.modifierFlags;
    BOOL deep = (modifiers & (NSEventModifierFlagOption | NSEventModifierFlagShift)) != 0;
    NSInteger row = [self selectedRow];
    CROutlineNode *node = row >= 0 ? [_model nodeAtRow:row] : NULL;
    switch (key) {
        case kOutlineKeyLeft:
            if (!node) return YES;
            if (node->expandable && node->expanded && !node->group) {
                [self _userToggleNode:node deep:deep];
            } else if (node->parent && node->parent->parent) {
                NSInteger parentRow = [_model rowOfNode:node->parent];
                if (parentRow >= 0) {
                    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)parentRow] byExtendingSelection:NO];
                    [self scrollRowToVisible:parentRow];
                }
            }
            return YES;
        case kOutlineKeyRight:
            if (node && node->expandable && !node->expanded && !node->group) [self _userToggleNode:node deep:deep];
            return YES;
        case '*':
            if (node && node->expandable && !node->group) {
                if (!node->expanded) [self _userToggleNode:node deep:YES];
                else [self _expandNode:node deep:YES];
                return YES;
            }
            return NO;
        default:
            return NO;
    }
}

/* --- Drag and drop (the rows are those of items) --- */

- (id)_dndDataSource {
    return _outlineDataSource;
}

- (BOOL)_dndHasWriters {
    return [_outlineDataSource respondsToSelector:@selector(outlineView:pasteboardWriterForItem:)];
}

- (id<NSPasteboardWriting>)_dndWriterForRow:(NSInteger)row {
    id item = [self itemAtRow:row];
    return item ? [_outlineDataSource outlineView:self pasteboardWriterForItem:item] : nil;
}

- (void)_dndSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)p rows:(NSIndexSet *)rows {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if ([ds respondsToSelector:@selector(outlineView:draggingSession:willBeginAtPoint:forItems:)]) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSValue *value in [self _nodesOfRows:rows]) [items addObject:[self _itemOfNode:value.pointerValue]];
        [ds outlineView:self draggingSession:session willBeginAtPoint:p forItems:items];
    }
}

- (void)_dndSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if ([ds respondsToSelector:@selector(outlineView:draggingSession:endedAtPoint:operation:)]) {
        [ds outlineView:self draggingSession:session endedAtPoint:p operation:op];
    }
}

- (void)setDropItem:(id)item dropChildIndex:(NSInteger)index {
    _dropItem = item;
    _dropChildIndex = index;
}

/* The proposal for the point: on an item (the middle of its row), or a place among the children of its parent (the
   edges of its row; below an item which shows its children: their first place) */
- (void)_proposeForPoint:(NSPoint)point {
    CGFloat vertical = [self _rowsTop];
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
    } else if (f > 0.75) {
        if (node->expanded && node->childCount > 0) {
            _dropItem = [self _itemOfNode:node];
            _dropChildIndex = 0;
        } else {
            _dropItem = parentItem;
            _dropChildIndex = node->index + 1;
        }
    } else {
        _dropItem = [self _itemOfNode:node];
        _dropChildIndex = NSOutlineViewDropOnItemIndex;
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
    CGFloat vertical = [self _rowsTop];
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
    } else if (parent->parent) {
        if ([_model rowOfNode:parent] < 0) return;
        y = vertical + [_model offsetOfNode:parent] + parent->height + (parent->expanded || parent->group ? parent->below.height : 0.0);
    } else {
        y = vertical + [_model height];
    }
    /* As AppKit (measured, 2x): a ring (8 pt outside, a 2 pt stroke) 3 pt left of the cells' margin, indented by the level
       of the drop, and a 2 pt line from the ring to the right margin, square at its end. Both are centred on the gap. */
    CGFloat left, right, margin;
    [self _getMarginsLeft:&left right:&right vertical:&margin];
    NSInteger level = parent->parent ? [self _visualLevelOfNode:parent] + 1 : 0;
    CGFloat indent = _indentationPerLevel > 0.0 ? _indentationPerLevel : 16.0;
    CGFloat ringX = left - 3.0 + (CGFloat)level * indent;
    NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(ringX + 1.0, y - 3.0, 6.0, 6.0)];
    ring.lineWidth = 2.0;
    [ring stroke];
    CGFloat lineLeft = ringX + 8.0;
    NSRectFill(NSMakeRect(lineLeft, y - 1.0, MAX(self.bounds.size.width - right - lineLeft, 0.0), 2.0));
}

@end
