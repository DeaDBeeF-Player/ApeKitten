/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The outline: a table (NSTableView.m) whose rows are the items of the outline data source which are shown, with the
   expansion state, group rows, and drop targets among the children of an item. No toolkit header or type. */

#import "_CRTables.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSOutlineViewItemDidExpandNotification = @"NSOutlineViewItemDidExpandNotification";
NSString *const NSOutlineViewItemDidCollapseNotification = @"NSOutlineViewItemDidCollapseNotification";

@implementation NSOutlineView {
    NSMutableArray *_expandedItems;
    NSMutableArray *_visibleItems;   /* item for each row, in row order */
    NSMutableArray *_visibleParents; /* parent of each row's item; NSNull for top level */
    NSMutableArray<NSNumber *> *_visibleDepths;     /* the level of each row */
    NSMutableArray<NSNumber *> *_visibleGroups;     /* whether it is a group row */
    NSMutableArray<NSNumber *> *_visibleExpandable; /* whether its item can be expanded */
    id _dropItem;                    /* the drop target: an item and a place among its children, or on the item */
    NSInteger _dropChildIndex;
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
        _expandedItems = [NSMutableArray array];
        _visibleItems = [NSMutableArray array];
        _visibleParents = [NSMutableArray array];
        _visibleDepths = [NSMutableArray array];
        _visibleGroups = [NSMutableArray array];
        _visibleExpandable = [NSMutableArray array];
    }
    return self;
}

- (void)_peerDisclosureClickedForRow:(NSInteger)row {
    id item = [self itemAtRow:row];
    if (item) [self _toggleItem:item];
}

- (void)_peerSelectionChanged {
    id<NSOutlineViewDelegate> od = self.delegate;
    if (od && [od respondsToSelector:@selector(outlineViewSelectionDidChange:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSOutlineViewSelectionDidChangeNotification" object:self];
        [od outlineViewSelectionDidChange:n];
    }
}

- (NSTableRowView *)_delegateRowViewForRow:(NSInteger)r {
    id<NSOutlineViewDelegate> od = self.delegate;
    return [od respondsToSelector:@selector(outlineView:rowViewForItem:)]
        ? [od outlineView:self rowViewForItem:[self itemAtRow:r]]
        : nil;
}

- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows {
    id<NSOutlineViewDelegate> od = self.delegate;
    return [od respondsToSelector:@selector(outlineView:selectionIndexesForProposedSelection:)]
        ? [od outlineView:self selectionIndexesForProposedSelection:rows]
        : rows;
}

/* As AppKit: the notification, which the delegate gets as a method call too, names the item under "NSObject" */
- (void)_didExpand:(BOOL)expanded item:(id)item {
    NSString *name = expanded ? NSOutlineViewItemDidExpandNotification : NSOutlineViewItemDidCollapseNotification;
    NSNotification *n = [NSNotification notificationWithName:name object:self userInfo:@{@"NSObject": item}];
    id<NSOutlineViewDelegate> od = self.delegate;
    if (expanded && [od respondsToSelector:@selector(outlineViewItemDidExpand:)]) {
        [od outlineViewItemDidExpand:n];
    } else if (!expanded && [od respondsToSelector:@selector(outlineViewItemDidCollapse:)]) {
        [od outlineViewItemDidCollapse:n];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:self userInfo:n.userInfo];
}

- (BOOL)isItemExpanded:(id)item {
    return item && [_expandedItems containsObject:item];
}

- (void)expandItem:(id)item {
    if (item && ![_expandedItems containsObject:item]) {
        [_expandedItems addObject:item];
        [self reloadData];
        [self _didExpand:YES item:item];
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
    NSMutableArray *changed = [NSMutableArray array];
    for (id it in items) {
        if (![_expandedItems containsObject:it]) {
            [_expandedItems addObject:it];
            [changed addObject:it];
        }
    }
    if (changed.count == 0) return;
    [self reloadData];
    for (id it in changed) [self _didExpand:YES item:it];
}

- (void)collapseItem:(id)item {
    if (item && [_expandedItems containsObject:item]) {
        [_expandedItems removeObject:item];
        [self reloadData];
        [self _didExpand:NO item:item];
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
        [self _dndShowRow:row kind:row < 0 ? CRTableDropWholeTable : CRTableDropOnRow];
        return;
    }
    NSInteger rowOfParent = _dropItem ? [self rowForItem:_dropItem] : -1;
    if (_dropItem && rowOfParent < 0) { /* a parent which is not shown */
        [self _dndShowRow:-1 kind:CRTableDropWholeTable];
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
    if (target < count) [self _dndShowRow:target kind:CRTableDropAboveRow];
    else if (count > 0) [self _dndShowRow:count - 1 kind:CRTableDropBelowRow];
    else [self _dndShowRow:-1 kind:CRTableDropWholeTable];
}

/* --- Rows --- */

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

/* Notes the rows shown below `parent`: its children and, below an expanded one, theirs */
- (void)_appendOutlineChildrenOf:(id)parent depth:(int)depth {
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    if (!ds || ![ds respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)]) return;
    NSInteger n = [ds outlineView:self numberOfChildrenOfItem:parent];

    for (NSInteger i = 0; i < n; i++) {
        id child = [ds outlineView:self child:i ofItem:parent];
        BOOL expandable = [self _isExpandable:child];
        /* A group row is a section title: small grey bold text, no disclosure arrow, its rows are not indented */
        id anyDelegate = self.delegate;
        BOOL group = [anyDelegate respondsToSelector:@selector(outlineView:isGroupItem:)]
            && [anyDelegate outlineView:self isGroupItem:child];

        [_visibleItems addObject:child];
        [_visibleParents addObject:parent ?: (id)[NSNull null]];
        [_visibleDepths addObject:@(depth)];
        [_visibleGroups addObject:@(group)];
        [_visibleExpandable addObject:@(expandable)];

        /* a group row (a section title) always shows what is below it */
        if (expandable && (group || [self isItemExpanded:child])) {
            [self _appendOutlineChildrenOf:child depth:group ? depth : depth + 1];
        }
    }
}

/* The row: the outline column (disclosure arrow and content, indented by its level) and then the other columns */
- (CRTableRow *)_peerRow:(NSInteger)r {
    CRTableRow *row = [[CRTableRow alloc] init];
    NSTableRowView *rowView = [self _newRowViewForRow:r];
    [_rowViews addObject:rowView];
    row.view = rowView;
    row.height = [self _heightOfRow:r] + self.intercellSpacing.height;
    id item = [self itemAtRow:r];
    if (!item) return row;
    id<NSOutlineViewDataSource> ds = _outlineDataSource;
    NSTableColumn *col = [self _outlineColumn];
    id<NSOutlineViewDelegate> dg = self.delegate;
    BOOL hasViewDelegate = [dg respondsToSelector:@selector(outlineView:viewForTableColumn:item:)];

    row.indent = [self _arrowLeftForRow:r];
    row.group = _visibleGroups[(NSUInteger)r].boolValue;
    row.expandable = _visibleExpandable[(NSUInteger)r].boolValue;
    row.expanded = [self isItemExpanded:item];

    NSUInteger mainColumn = col ? [_columns indexOfObject:col] : 0;
    NSView *main = nil;
    if (hasViewDelegate) {
        main = [dg outlineView:self viewForTableColumn:col item:item];
    } else {
        id val = [ds respondsToSelector:@selector(outlineView:objectValueForTableColumn:byItem:)]
            ? [ds outlineView:self objectValueForTableColumn:col byItem:item]
            : item;
        NSString *text = @"";
        if (val) {
            text = [val isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)val string] : ([val description] ?: @"");
        }
        NSFont *font = [val isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)val attributes][NSFontAttributeName] : nil;
        main = [self _newTextCell:text font:[font isKindOfClass:[NSFont class]] ? font : nil];
    }
    if (main) [rowView _addCell:main column:mainColumn];

    if (hasViewDelegate && _columns.count > 1) {
        for (NSTableColumn *oc in _columns) {
            if (oc == col) continue;
            NSView *cell = [dg outlineView:self viewForTableColumn:oc item:item]; /* without one the place stays empty */
            if (cell) [rowView _addCell:cell column:[_columns indexOfObject:oc]];
        }
    }
    return row;
}

- (NSTableColumn *)_outlineColumn {
    return _outlineTableColumn ?: (_columns.count > 0 ? _columns[0] : nil);
}

/* As AppKit: a section title of a source list is shorter than the other rows, unless the delegate gives the heights */
- (CGFloat)_heightOfRow:(NSInteger)r {
    if (r >= 0 && (NSUInteger)r < _visibleGroups.count && _visibleGroups[(NSUInteger)r].boolValue &&
        [self _effectiveStyle] == NSTableViewStyleSourceList &&
        ![(id)self.delegate respondsToSelector:@selector(tableView:heightOfRow:)]) {
        return 19.0;
    }
    return [super _heightOfRow:r];
}

/* As AppKit: each level is indentationPerLevel further in, after the margin of the table */
- (CGFloat)_arrowLeftForRow:(NSInteger)r {
    CGFloat left = [super _arrowLeftForRow:r];
    if (r < 0 || (NSUInteger)r >= _visibleDepths.count) return left;
    CGFloat indent = _indentationPerLevel > 0.0 ? _indentationPerLevel : 16.0;
    return left + _visibleDepths[(NSUInteger)r].intValue * indent;
}

/* The cell of the outline column begins after the arrow's place; that of a group row, which has none, does not */
- (CGFloat)_indentOfColumn:(NSUInteger)column row:(NSInteger)r {
    NSTableColumn *col = [self _outlineColumn];
    if (column != (col ? [_columns indexOfObject:col] : 0) || r < 0 || (NSUInteger)r >= _visibleGroups.count ||
        _visibleGroups[(NSUInteger)r].boolValue) {
        return 0;
    }
    return [self _arrowLeftForRow:r] - [super _arrowLeftForRow:r] + CR_TABLE_ARROW_WIDTH;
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
    [_visibleDepths removeAllObjects];
    [_visibleGroups removeAllObjects];
    [_visibleExpandable removeAllObjects];
    [self _rebuildHeader];
    if (!_crb_table_has_list(_peer) || !_outlineDataSource) return;
    [self _appendOutlineChildrenOf:nil depth:0];
    _rowCount = (NSInteger)_visibleItems.count;
    _crb_table_add_rows(_peer, _rowCount);
    _crb_table_apply_columns(_peer);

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
