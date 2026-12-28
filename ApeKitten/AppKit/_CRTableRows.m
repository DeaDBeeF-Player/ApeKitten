/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The row machinery of the table and the outline: one implementation for every backend, made of ordinary views and
 * nothing else. The table (or the outline, which sits on a tree model) is the document view of a scroll view, as tall as
 * all its rows; only the rows which show (and a few more) have views, and the views of the rows which scroll away are
 * reused. The table draws the background, the selection and the stripes, takes the mouse and the keys, and keeps the
 * header at the top; the cells are the delegate's views (or text fields for values).
 *
 * The rows come from a row model through the hooks of "CRRowModel" in _CRTables.h: the plain list (NSTableView.m) and the
 * tree (NSOutlineView.m). Only AppKit's public API is used here, apart from the table's own geometry helpers.
 */

#import "_CRTables.h"
#import "_CREvents.h"
#import "backend/_crb_app.h"
#import "backend/_crb_layout.h"
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
/* NSTableView's implementation is split in two files: the public methods which are in this category are declared in
   NSTableView.h, and the primary @implementation (NSTableView.m) does not have them */
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"

/* The rows which have views above and below the rows which show */
#define CR_TABLE_SPARE_ROWS 4
#define CR_TABLE_SIDEBAR_INSET 10.0
#define CR_TABLE_SIDEBAR_RADIUS 8.0
/* The line between two selected rows of a source list (see -_selectionSeparatorStartInPill:row:) */
#define CR_TABLE_SEPARATOR_START_INSET 36.0
#define CR_TABLE_SEPARATOR_END_INSET 6.0
#define CR_TABLE_SEPARATOR_ALPHA 0.1
/* The ring around the selected rows while their context menu is open (see "The context menu highlight"): its line, and
   the distance of the fill from the outer edge (the line and the 2 pt gap) */
#define CR_TABLE_CONTEXT_RING_LINE 1.0
#define CR_TABLE_CONTEXT_RING_INSET 3.0
/* The views kept for reuse, of each identifier, and rows */
#define CR_TABLE_QUEUE_LIMIT 120

/* The characters of the function keys (AppKit's NSUpArrowFunctionKey and the others) */
enum {
    kTableKeyUp = 0xF700,
    kTableKeyDown = 0xF701,
    kTableKeyF2 = 0xF705,
    kTableKeyHome = 0xF729,
    kTableKeyEnd = 0xF72B,
    kTablePageUp = 0xF72C,
    kTablePageDown = 0xF72D,
};

static NSString *const CRTableTextCellIdentifier = @"_CRTableTextCell";

/* The data source and delegate methods of the editing of a table without views */
@interface NSObject (CRTableRowEditing)
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
@end

/* The text of a cell value: the string of an attributed string, the description of any other object, "" for nil */
static NSString *_cr_cell_value_string(id val) {
    if (!val) return @"";
    if ([val isKindOfClass:[NSAttributedString class]]) return [(NSAttributedString *)val string];
    return [val description] ?: @"";
}

@implementation NSTableView (CRRows)

/* --- Loading and size --- */

/* AppKit loads the rows when the data source is set; here the load is done once, from the main loop (see NSTableView.m),
   or before anything asks for what is loaded */
- (void)_flushReload {
    if (_reloadScheduled) [self _deferredReload];
}

- (CGFloat)_rowsTop {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    return vertical;
}

- (CGFloat)_headerCover {
    NSScrollView *scroll = self.enclosingScrollView;
    return scroll.documentView == self ? [scroll _tableHeaderHeight] : 0.0;
}

- (CGFloat)_rowsBottom {
    CGFloat left, right, vertical;
    [self _getMarginsLeft:&left right:&right vertical:&vertical];
    return vertical;
}

- (NSRect)_frameOfRow:(NSInteger)row {
    return NSMakeRect(0, [self _rowsTop] + [self _modelOffsetOfRow:row], self.frame.size.width, [self _modelHeightOfRow:row]);
}

/* The part of the table which shows */
- (NSRect)_visibleRect {
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll && scroll.documentView == self) return scroll.contentView.documentVisibleRect;
    return self.bounds;
}

- (NSSize)_idealSize {
    NSScrollView *scroll = self.enclosingScrollView;
    NSSize clip = scroll ? scroll.contentSize : self.frame.size;
    CGFloat width = MAX(clip.width, [self _columnsWidth]);
    CGFloat height = MAX([self _rowsTop] + [self _modelTotalHeight] + [self _rowsBottom],
                         scroll ? clip.height - [self _headerCover] : 0.0);
    return NSMakeSize(width, height);
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(MAX([self _requestWidth], 1.0), MAX([self _rowsTop] + [self _modelTotalHeight] + [self _rowsBottom], 1.0));
}

/* The table is as tall as its rows and as wide as the scroll view (or its columns) */
- (void)_syncSize { [self _syncSizeWithScrollView:NO]; }

/* resized: what the scroll view shows changed. As in AppKit the table gets a frame then, which a subclass hears of by
   -setFrame:, and a size alone when its rows or columns are other. */
- (void)_syncSizeWithScrollView:(BOOL)resized {
    if (_syncing) return;
    _syncing = YES;
    NSScrollView *scroll = self.enclosingScrollView;
    if (scroll && scroll.documentView == self) {
        /* the columns follow the width the scroll view shows (as AppKit's column autoresizing) */
        CGFloat visible = scroll.contentSize.width;
        if (visible > 0.0) [self _peerVisibleWidthChanged:visible];
    } else if (self.superview && self.frame.size.width > 0.0) {
        /* a table which is not in a scroll view is as wide as its place gives: the columns follow */
        [self _peerVisibleWidthChanged:self.frame.size.width];
    }
    NSSize size = [self _idealSize];
    NSRect frame = self.frame;
    if (!NSEqualSizes(size, frame.size)) {
        if (resized) [self setFrame:NSMakeRect(frame.origin.x, frame.origin.y, size.width, size.height)];
        else [self setFrameSize:size];
    }
    /* (it comes here in every step of a scroll too, which changes no size: the window is not laid out for that. Nor for the
       size which the layout that goes on gives the table.) */
    NSSize intrinsic = [self intrinsicContentSize], now = self.frame.size;
    BOOL given = resized && NSEqualSizes(intrinsic, _syncedIntrinsicSize);
    if (given) _syncedSize = now;
    if (!NSEqualSizes(intrinsic, _syncedIntrinsicSize) || !NSEqualSizes(now, _syncedSize)) {
        _syncedIntrinsicSize = intrinsic;
        _syncedSize = now;
        [self invalidateIntrinsicContentSize];
    }
    _syncing = NO;
}

/* The rows are other: the size, the rows with views, the picture */
- (void)_contentChanged {
    [self _recycleAllRows];
    _rowsStale = YES;
    if (_updatesDepth > 0) {
        /* Between beginUpdates and endUpdates (as AppKit) the size and the picture follow once, at the end: a
           program which expands thousands of items there does not resize the table for every one of them */
        _updatesDirty = YES;
        [self _scheduleUpdate];
        return;
    }
    [self _syncSize];
    [self setNeedsDisplay:YES];
    [self _scheduleUpdate];
}

- (void)_scheduleUpdate {
    if (_updateScheduled) return;
    _updateScheduled = YES;
    __weak NSTableView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTableView *strongSelf = weakSelf;
        if (strongSelf) [strongSelf _updateRows];
    });
}

/* The cells of the rows which have views are placed again (the widths of the columns changed) */
- (void)_reframeCells {
    for (_CRLiveRow *live in _live) {
        NSTableRowView *view = live->view;
        for (NSUInteger i = 0; i < view->_cells.count; i++) {
            view->_cells[i].frame = [self _cellFrameForColumn:view->_cellColumns[i].unsignedIntegerValue row:live->row];
        }
    }
}

/* The widths of the columns changed: the cells of the rows which have views follow */
- (void)_columnLayoutChanged {
    [self _syncSize];
    [self _reframeCells];
    [self _rebuildHeader];
    [self setNeedsDisplay:YES];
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
    if (queue.count < CR_TABLE_QUEUE_LIMIT) [queue addObject:cell];
}

- (void)_recycleLive:(_CRLiveRow *)live {
    for (NSView *cell in [live->view _takeCells]) [self _recycleCell:cell];
    [live->view removeFromSuperview];
    if (live->ownView && _rowQueue.count < CR_TABLE_QUEUE_LIMIT) {
        live->view.selected = NO;
        live->view.emphasized = NO;
        [_rowQueue addObject:live->view];
    }
    live->view = nil;
}

- (void)_recycleAllRows {
    for (_CRLiveRow *live in _live) [self _recycleLive:live];
    [_live removeAllObjects];
    _liveFirst = 0;
    _liveHasGaps = NO;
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
    for (NSResponder *responder = window.firstResponder; responder;
         responder = [responder isKindOfClass:[NSView class]] ? ((NSView *)responder).superview : nil) {
        if (responder == self) return YES;
    }
    return NO;
}

- (BOOL)_hasViewDelegate {
    id delegate = self.delegate;
    return delegate && [delegate respondsToSelector:@selector(tableView:viewForTableColumn:row:)];
}

/* A table which makes its cells itself (the delegate has no views for it), as AppKit's cell based table */
- (BOOL)_cellBased {
    id delegate = self.delegate;
    if (!delegate) return YES;
    return ![delegate respondsToSelector:@selector(tableView:viewForTableColumn:row:)] &&
           ![delegate respondsToSelector:NSSelectorFromString(@"outlineView:viewForTableColumn:item:")];
}

/* The field of a cell: the cell itself or the text field of a cell view */
- (NSTextField *)_textFieldOfCell:(NSView *)cell {
    if ([cell isKindOfClass:[NSTextField class]]) return (NSTextField *)cell;
    if ([cell isKindOfClass:[NSTableCellView class]]) return ((NSTableCellView *)cell).textField;
    return nil;
}

/* The cell of a table without views (or of a column the delegate has no view for): a text */
- (NSView *)_makeCellViewForColumn:(NSTableColumn *)column row:(NSInteger)row {
    id delegate = self.delegate;
    if ([self _hasViewDelegate]) return [delegate tableView:self viewForTableColumn:column row:row];
    id source = self.dataSource;
    id value = nil;
    if ([source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
        value = [source tableView:self objectValueForTableColumn:column row:row];
    }
    BOOL editable = column && column.editable && [source respondsToSelector:@selector(tableView:setObjectValue:forTableColumn:row:)];
    if (editable && [delegate respondsToSelector:@selector(tableView:shouldEditTableColumn:row:)]) {
        editable = [delegate tableView:self shouldEditTableColumn:column row:row];
    }
    NSTextField *field;
    if (editable) {
        /* a plain field, edited as AppKit does: a click on the field of the selected row, or Return */
        field = [[NSTextField alloc] initWithFrame:NSZeroRect];
        field.bezeled = NO;
        field.drawsBackground = NO;
        field.editable = YES;
        field.target = self;
        field.action = @selector(_cellFieldEdited:);
        field.delegate = (id)self;
    } else {
        field = (NSTextField *)[self makeViewWithIdentifier:CRTableTextCellIdentifier owner:self];
        if (!field) {
            field = [NSTextField labelWithString:@""];
            field.identifier = CRTableTextCellIdentifier;
        }
    }
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *dataFont = nil;
    if (column.dataCell && [column.dataCell respondsToSelector:@selector(font)]) dataFont = [column.dataCell font];
    if (dataFont) field.font = dataFont;
    field.formatter = nil;
    if ([value isKindOfClass:[NSAttributedString class]]) {
        field.attributedStringValue = value;
    } else {
        field.stringValue = _cr_cell_value_string(value);
    }
    /* as AppKit: the delegate may set the formatter, the font and so on of the cell (the NSTextFieldCell of the field
       here, whose settings are the field's) before it is shown; a formatter makes the text shown, and the text an edit
       starts with, from the value */
    if ([delegate respondsToSelector:@selector(tableView:willDisplayCell:forTableColumn:row:)]) {
        [delegate tableView:self willDisplayCell:field.cell forTableColumn:column row:row];
        if (field.formatter && ![value isKindOfClass:[NSAttributedString class]]) [field _setCellObjectValue:value];
    }
    return field;
}

/* An edited cell of a table without views: the new text goes to the data source */
- (void)_cellFieldEdited:(NSTextField *)field {
    NSInteger row = [self rowForView:field];
    NSInteger c = -1;
    for (_CRLiveRow *live in _live) {
        if (live->row != row) continue;
        for (NSUInteger i = 0; i < live->view->_cells.count; i++) {
            if (live->view->_cells[i] == field) c = live->view->_cellColumns[i].integerValue;
        }
    }
    if (row < 0 || c < 0 || (NSUInteger)c >= _columns.count) return;
    id source = self.dataSource;
    NSTableColumn *column = _columns[(NSUInteger)c];
    if (![source respondsToSelector:@selector(tableView:setObjectValue:forTableColumn:row:)] ||
        row >= [source numberOfRowsInTableView:self]) {
        return;
    }
    /* The end of the edit and then its action both come here, also when nothing was typed. Only the first time the field
       still has the text of the edit: then it shows what its formatter makes of the value, which may be less. */
    if (field->_valueSent) return;
    field->_valueSent = YES;
    /* the value the text stands for: a formatter makes it from the text (it may refuse) */
    id newValue = [field stringValue];
    NSFormatter *formatter = field.formatter;
    if (formatter) {
        id parsed = nil;
        NSString *error = nil;
        if (![formatter getObjectValue:&parsed forString:[field stringValue] errorDescription:&error]) return;
        newValue = parsed;
    }
    /* as AppKit: a value which was not changed is not set (Return sends the action for one too) */
    BOOL hasValue = [source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)];
    id oldValue = hasValue ? [source tableView:self objectValueForTableColumn:column row:row] : nil;
    BOOL same = formatter ? (oldValue == newValue || [oldValue isEqual:newValue])
                          : [[field stringValue] isEqualToString:_cr_cell_value_string(oldValue)];
    if (hasValue && same) return;
    [source tableView:self setObjectValue:newValue forTableColumn:column row:row];
    if (formatter && hasValue) [field _setCellObjectValue:[source tableView:self objectValueForTableColumn:column row:row]];
}

/* The cells of a table without views are edited by the table, which is their control and the delegate of their fields:
   what the fields tell goes on to the delegate of the table with the table as the control (the end of editing first,
   then the value is set, as in AppKit) */
- (void)_forwardTextNotification:(NSNotification *)notification to:(SEL)selector {
    id delegate = self.delegate;
    if (![delegate respondsToSelector:selector]) return;
    NSNotification *own = [NSNotification notificationWithName:notification.name object:self userInfo:notification.userInfo];
    IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
    ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, own);
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    [self _forwardTextNotification:notification to:_cmd];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self _forwardTextNotification:notification to:_cmd];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    id object = notification.object;
    if (![object isKindOfClass:[NSTextField class]] || !sel_isEqual(((NSTextField *)object).action, @selector(_cellFieldEdited:))) return;
    [self _forwardTextNotification:notification to:_cmd];
    [self _cellFieldEdited:object];
}

- (BOOL)control:(NSControl *)control isValidObject:(id)object {
    (void)control;
    id delegate = self.delegate;
    return ![delegate respondsToSelector:_cmd] || [delegate control:self isValidObject:object];
}

- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)fieldEditor {
    (void)control;
    id delegate = self.delegate;
    return ![delegate respondsToSelector:_cmd] || [delegate control:self textShouldEndEditing:fieldEditor];
}

/* The row of a node: its row view, with its cell views (not yet in the table when `attach` is NO) */
- (_CRLiveRow *)_makeLiveForRow:(NSInteger)row attach:(BOOL)attach {
    _CRLiveRow *live = [[_CRLiveRow alloc] init];
    live->row = row;
    NSTableRowView *rowView = [self _delegateRowViewForRow:row];
    if (rowView) {
        live->ownView = NO;
    } else {
        rowView = _rowQueue.lastObject;
        if (rowView) {
            [_rowQueue removeLastObject];
        } else {
            rowView = [[NSTableRowView alloc] initWithFrame:NSZeroRect];
        }
        live->ownView = YES;
    }
    live->view = rowView;
    rowView->_row = row;
    CGFloat y = [self _rowsTop] + [self _modelOffsetOfRow:row];
    rowView.frame = NSMakeRect(0, y, self.frame.size.width, [self _modelHeightOfRow:row]);
    rowView.selected = [self _rowShowsSelected:row];
    rowView.emphasized = [self _rowShowsEmphasized:row];
    if (attach) {
        /* The table goes by its row model, not by the views of the rows: they come and go without a layout around them. (Only
           what a scroll view shows has a layout of its own; elsewhere the views around the table place its rows too.) */
        _crb_view_set_layout_inside([rowView _peer], self.enclosingScrollView.documentView == self);
        [self addSubview:rowView];
    }
    NSUInteger columns = MAX(_columns.count, (NSUInteger)1);
    for (NSUInteger i = 0; i < columns; i++) {
        NSTableColumn *column = _columns.count ? _columns[i] : nil;
        if (column.hidden) continue;
        NSView *cell = [self _makeCellViewForColumn:column row:row];
        if (!cell) continue;
        [self _styleCell:cell ofRow:row];
        cell.frame = [self _cellFrameForColumn:i row:row];
        [rowView _addCell:cell column:i];
    }
    [self _applySelectionFontToRow:live];
    return live;
}

/* Makes the views of the rows which show, and a few more, and takes away the others */
- (void)_updateRows {
    _updateScheduled = NO;
    [self _flushReload];
    if (!_loaded) return;
    [self _completeNewRows];
    [self _syncSize];
    [self _updateEmphasis];

    NSInteger count = [self _modelRowCount];
    NSRect visible = [self _visibleRect];
    CGFloat top = [self _rowsTop];
    CGFloat spare = CR_TABLE_SPARE_ROWS * MAX(self.rowHeight, 16.0);
    CGFloat from = MAX(visible.origin.y - spare - top, 0.0);
    CGFloat to = NSMaxY(visible) + spare - top;

    NSInteger firstRow = count > 0 ? [self _modelRowAtOffset:from] : -1;
    if (firstRow < 0) {
        [self _recycleAllRows];
        _rowsStale = NO;
        return;
    }
    NSInteger last = [self _modelRowAtOffset:to];
    NSInteger end = last < 0 ? count : MIN(last + 1, count);
    if (end <= firstRow) end = firstRow + 1;

    if (_rowsStale || _live.count == 0 || _liveFirst > end || _liveFirst + (NSInteger)_live.count < firstRow) {
        [self _recycleAllRows];
        for (NSInteger row = firstRow; row < end; row++) [_live addObject:[self _makeLiveForRow:row attach:YES]];
        _liveFirst = firstRow;
        _rowsStale = NO;
        [self _layoutNow];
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
    if (_live.count == 0) _liveFirst = firstRow;
    /* rows which scrolled in above */
    if (_liveFirst > firstRow) {
        NSMutableArray<_CRLiveRow *> *above = [NSMutableArray array];
        for (NSInteger row = firstRow; row < _liveFirst; row++) [above addObject:[self _makeLiveForRow:row attach:YES]];
        [above addObjectsFromArray:_live];
        _live = above;
        _liveFirst = firstRow;
    }
    /* and below */
    for (NSInteger row = _liveFirst + (NSInteger)_live.count; row < end; row++) {
        [_live addObject:[self _makeLiveForRow:row attach:YES]];
    }
    [self _layoutNow];
}

- (void)_updateRowsIfNeeded {
    if (_rowsChanging) return; /* (not from data which may not be there yet) */
    if (_rowsStale || _updateScheduled) [self _updateRows];
}

/* The rows which have views are where the row model has them */
- (void)_placeLiveRows {
    CGFloat top = [self _rowsTop];
    CGFloat width = self.frame.size.width;
    for (_CRLiveRow *live in _live) {
        NSTableRowView *view = live->view;
        view.frame = NSMakeRect(0, top + [self _modelOffsetOfRow:live->row], width, [self _modelHeightOfRow:live->row]);
        view.selected = [self _rowShowsSelected:live->row];
        for (NSUInteger i = 0; i < view->_cells.count; i++) {
            view->_cells[i].frame = [self _cellFrameForColumn:view->_cellColumns[i].unsignedIntegerValue row:live->row];
        }
        [self _applySelectionFontToRow:live];
    }
}

/* The delegate is asked for the heights of the rows which came, and for the views of those between rows which have
   views: these are one run again */
- (void)_completeNewRows {
    if (_newRows.count == 0 && !_liveHasGaps) return;
    [self _askHeightsOfNewRows];
    if (_liveHasGaps) {
        _liveHasGaps = NO;
        NSMutableArray<_CRLiveRow *> *run = [NSMutableArray array];
        for (_CRLiveRow *live in _live) {
            NSInteger next = run.count ? run.lastObject->row + 1 : live->row;
            for (NSInteger row = next; row < live->row; row++) [run addObject:[self _makeLiveForRow:row attach:YES]];
            [run addObject:live];
        }
        _live = run;
    }
    [self _placeLiveRows];
}

/* Rows came, went or moved (the row model has the new rows already): as AppKit, the rows which have views keep them,
   with their cells, at their new places; the views of the rows which went are taken away, and only rows which are new
   ask the delegate for views (at the last endUpdates, when their data is there). map gives the new row of an old one,
   -1 for one which went. */
- (void)_remapLiveRows:(NSInteger (^)(NSInteger row))map {
    if (_rowsStale || _live.count == 0) {
        if (_updatesDepth == 0) [self _askHeightsOfNewRows];
        [self _contentChanged];
        return;
    }
    NSInteger count = [self _modelRowCount];
    NSMutableArray<_CRLiveRow *> *kept = [NSMutableArray array];
    for (_CRLiveRow *live in _live) {
        NSInteger row = map(live->row);
        if (row < 0 || row >= count) {
            [self _recycleLive:live];
            continue;
        }
        live->row = row;
        live->view->_row = row;
        [kept addObject:live];
    }
    [kept sortUsingComparator:^NSComparisonResult(_CRLiveRow *a, _CRLiveRow *b) {
        return a->row < b->row ? NSOrderedAscending : a->row > b->row ? NSOrderedDescending : NSOrderedSame;
    }];
    _live = kept;
    _liveFirst = kept.count ? kept[0]->row : 0;
    _liveHasGaps = kept.count && kept.lastObject->row - _liveFirst + 1 != (NSInteger)kept.count;
    if (kept.count == 0) _rowsStale = YES;
    [self _placeLiveRows];
    if (_updatesDepth > 0) {
        _updatesDirty = YES;
    } else {
        [self _completeNewRows];
        [self _syncSize];
        [self setNeedsDisplay:YES];
    }
    [self _scheduleUpdate];
}

/* The cells of these columns (nil: all) of these rows which have views are made again with what the data source and
   the delegate give now; the row views stay */
- (void)_remakeCellsOfRows:(NSIndexSet *)rows columns:(NSIndexSet *)columns {
    if (_rowsStale) return; /* (all of them are made again anyway) */
    for (_CRLiveRow *live in _live) {
        if (![rows containsIndex:(NSUInteger)live->row]) continue;
        NSTableRowView *view = live->view;
        NSUInteger total = MAX(_columns.count, (NSUInteger)1);
        for (NSUInteger c = 0; c < total; c++) {
            if (columns && ![columns containsIndex:c]) continue;
            NSTableColumn *column = _columns.count ? _columns[c] : nil;
            if (column.hidden) continue;
            NSView *old = [view viewAtColumn:(NSInteger)c];
            if (old) {
                [view _removeCell:old];
                [self _recycleCell:old];
            }
            NSView *cell = [self _makeCellViewForColumn:column row:live->row];
            if (!cell) continue;
            [self _styleCell:cell ofRow:live->row];
            cell.frame = [self _cellFrameForColumn:c row:live->row];
            [view _addCell:cell column:c];
        }
        [self _applySelectionFontToRow:live];
    }
    [self _layoutNow];
}

- (id)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    [self _flushReload];
    [self _updateRowsIfNeeded];
    NSInteger index = row - _liveFirst;
    if (_liveHasGaps) {
        for (_CRLiveRow *live in _live) {
            if (live->row == row) return live->view;
        }
    } else if (index >= 0 && index < (NSInteger)_live.count) {
        return _live[(NSUInteger)index]->view;
    }
    if (makeIfNecessary && row >= 0 && row < [self _modelRowCount]) {
        /* a row outside of what shows: made for the caller, not kept */
        return [self _makeLiveForRow:row attach:NO]->view;
    }
    return nil;
}

- (NSView *)viewAtColumn:(NSInteger)column row:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary {
    NSTableRowView *view = [self rowViewAtRow:row makeIfNecessary:makeIfNecessary];
    return [view viewAtColumn:column];
}

- (NSInteger)rowForView:(NSView *)view {
    [self _flushReload];
    [self _updateRowsIfNeeded];
    for (NSView *up = view; up; up = up.superview) {
        for (_CRLiveRow *live in _live) {
            if (live->view == up) return live->row;
        }
    }
    return -1;
}

- (NSInteger)columnForView:(NSView *)view {
    [self rowForView:view];
    for (NSView *up = view; up; up = up.superview) {
        NSView *parent = up.superview;
        if (![parent isKindOfClass:[NSTableRowView class]]) continue;
        NSTableRowView *row = (NSTableRowView *)parent;
        for (NSUInteger i = 0; i < row->_cells.count; i++) {
            if (row->_cells[i] == up) return row->_cellColumns[i].integerValue;
        }
    }
    return -1;
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    [self _flushReload];
    return [self _modelRowAtOffset:point.y - [self _rowsTop]];
}

- (NSInteger)_columnAtX:(CGFloat)x {
    for (NSUInteger i = 0; i < _columns.count; i++) {
        if (_columns[i].hidden) continue;
        CGFloat left = [self _xOfColumn:i];
        CGFloat half = self.intercellSpacing.width / 2.0;
        if (x >= left - half && x < left + _columns[i].width + half) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (void)scrollRowToVisible:(NSInteger)row {
    [self _flushReload];
    if (row < 0 || row >= [self _modelRowCount]) return;
    NSRect rowFrame = [self _frameOfRow:row];
    NSRect visible = [self _visibleRect];
    CGFloat y = visible.origin.y;
    CGFloat header = [self _headerCover];
    if (rowFrame.origin.y < y + header) {
        y = rowFrame.origin.y - [self _rowsTop] - header; /* (a row is not left under the header) */
    } else if (NSMaxY(rowFrame) > NSMaxY(visible)) {
        y = NSMaxY(rowFrame) - visible.size.height;
    } else {
        return;
    }
    [self scrollPoint:NSMakePoint(visible.origin.x, MAX(y, -header))];
}

/* --- Selection --- */

/* As on macOS, the text of a selected row of a source list is bold and that of the others is regular (a field which has
   a font of its own, not the system one, keeps it) */
- (void)_applySelectionFontToRow:(_CRLiveRow *)live {
    if (![self _isSourceList] || [self _modelRowIsGroup:live->row]) return;
    /* (the bold text goes with the fill: an outline in place of the fill has the normal text) */
    BOOL selected = [self _rowShowsSelected:live->row];
    for (NSView *cell in live->view->_cells) {
        NSTextField *field = [self _textFieldOfCell:cell];
        if (!field) continue;
        NSFont *font = field.font ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
        if (![font.fontName isEqualToString:[NSFont systemFontOfSize:font.pointSize].fontName]) continue;
        if (font.isBold == selected) continue;
        field.font = selected ? [NSFont boldSystemFontOfSize:font.pointSize] : [NSFont systemFontOfSize:font.pointSize];
    }
}

- (void)_refreshSelectionOfRows {
    for (_CRLiveRow *live in _live) {
        live->view.selected = [self _rowShowsSelected:live->row];
        live->view.emphasized = [self _rowShowsEmphasized:live->row];
        [self _applySelectionFontToRow:live];
    }
    [self setNeedsDisplay:YES];
}

/* As measured on macOS: the row a drop is on looks like a selected row of the active table, also in a window which is not
   active. As long as the table shows where a drop goes, on a row or between two, its selected rows look like those of a
   table which is not active. The selection itself does not change. */
- (BOOL)_rowShowsSelected:(NSInteger)row {
    if (_dropLook && row == _dropLookRow) return YES;
    return [self _modelRowSelected:row] && ![self _contextMenuHidesSelectionOfRow:row];
}

- (BOOL)_rowShowsEmphasized:(NSInteger)row {
    return _dropLook ? row == _dropLookRow : _emphasizedNow;
}

- (void)_setDropLook:(BOOL)shown row:(NSInteger)row {
    if (!shown) row = -1;
    if (shown == _dropLook && (!shown || row == _dropLookRow)) return;
    _dropLook = shown;
    _dropLookRow = row;
    [self _refreshSelectionOfRows];
}

/* What a click on a row selects, with shift (from the anchor) and the toggle modifier (Command, see toggleSelectionModifierMask) as AppKit does it */
- (void)_userSelectRowsForClick:(NSInteger)row modifiers:(NSEventModifierFlags)modifiers {
    NSMutableIndexSet *proposed = [NSMutableIndexSet indexSet];
    BOOL multiple = self.allowsMultipleSelection;
    NSInteger anchor = [self _anchorRowValue];
    BOOL toggle = (modifiers & self.toggleSelectionModifierMask) != 0;
    BOOL selected = [self _modelRowSelected:row];
    if (multiple && (modifiers & NSEventModifierFlagShift) && anchor >= 0) {
        NSInteger lo = MIN(anchor, row), hi = MAX(anchor, row);
        [proposed addIndexesInRange:NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1))];
    } else if (multiple && toggle) {
        NSIndexSet *current = [self selectedRowIndexes];
        for (NSUInteger i = current.firstIndex; i != (NSUInteger)NSNotFound; i = [current indexGreaterThanIndex:i]) {
            if ((NSInteger)i != row) [proposed addIndex:i];
        }
        if (!selected) [proposed addIndex:(NSUInteger)row];
        [self _setAnchorRowValue:row];
    } else if (!multiple && toggle && selected) {
        if (!self.allowsEmptySelection) return;
        [self _setAnchorRowValue:row];
    } else {
        [proposed addIndex:(NSUInteger)row];
        [self _setAnchorRowValue:row];
    }
    NSIndexSet *rows = [self _delegateSelectionForProposed:proposed];
    [self _applySelectionRows:rows extend:NO];
}

/* --- Emphasis (the selection of the table which has the focus is in the accent colour) --- */

- (void)_updateEmphasis {
    BOOL now = [self _isEmphasized];
    if (now == _emphasizedNow) return;
    _emphasizedNow = now;
    for (_CRLiveRow *live in _live) live->view.emphasized = [self _rowShowsEmphasized:live->row];
    [self setNeedsDisplay:YES];
}

- (BOOL)becomeFirstResponder {
    BOOL ok = [super becomeFirstResponder];
    _focusFromPointer = NO; /* (-mouseDown: says so after this) */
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

/* --- The mark of the focus ---
   The selection shows where the focus is. A table without one has a mark instead, as the lists of GTK and Windows do:
   around the row where the arrow keys begin, or around all that shows when it has no rows or that row is not in sight.
   As there, the mark is for the keyboard: a click into the table shows none. (AppKit marks no such table.) */

- (BOOL)_showsFocusMark {
    return !_focusFromPointer && self.focusRingType != NSFocusRingTypeNone && self.window.firstResponder == self &&
           [self _isEmphasized] && [self _modelNumberOfSelected] == 0;
}

- (void)_setFocusFromPointer:(BOOL)pointer {
    _focusFromPointer = pointer;
    /* (also when it was so before: the first key in a window makes GTK show the focus) */
    if ([self _modelNumberOfSelected] == 0) [self setNeedsDisplay:YES];
}

- (NSRect)_focusMarkRect {
    if (![self _showsFocusMark]) return NSZeroRect;
    NSRect mark = [self _visibleRect];
    CGFloat header = [self _headerCover];
    mark.origin.y += header;
    mark.size.height -= header;
    NSInteger count = [self _modelRowCount], row = 0;
    while (row + 1 < count && [self _modelRowIsGroup:row]) row++; /* (the arrow keys skip it) */
    if (count > 0) {
        NSRect first = [self rectOfRow:row];
        if (NSMinY(first) >= NSMinY(mark) && NSMaxY(first) <= NSMaxY(mark)) {
            mark = [self _isSourceList] ? NSInsetRect(first, CR_TABLE_SIDEBAR_INSET, 0) : first;
        }
    }
    return NSIsEmptyRect(mark) ? NSZeroRect : mark;
}

- (void)_drawFocusMark {
    _drawnFocusMark = [self _focusMarkRect];
    if (NSIsEmptyRect(_drawnFocusMark)) return;
    CGContextRef c = [NSGraphicsContext currentContext].CGContext;
    _focusMarkReach = _crb_view_draw_focus_mark(_peer, c, _drawnFocusMark);
    if (_focusMarkReach == 0) _drawnFocusMark = NSZeroRect;
}

- (void)_displayEdgesOf:(NSRect)mark {
    CGFloat width = mark.size.width, height = mark.size.height, reach = _focusMarkReach;
    [self setNeedsDisplayInRect:NSMakeRect(NSMinX(mark), NSMinY(mark), width, reach)];
    [self setNeedsDisplayInRect:NSMakeRect(NSMinX(mark), NSMaxY(mark) - reach, width, reach)];
    [self setNeedsDisplayInRect:NSMakeRect(NSMinX(mark), NSMinY(mark), reach, height)];
    [self setNeedsDisplayInRect:NSMakeRect(NSMaxX(mark) - reach, NSMinY(mark), reach, height)];
}

/* The table was scrolled: a mark around all that shows stays there, and what was drawn has moved with the rows. (Without
   one there is none now either: the table is painted whole when that changes.) */
- (void)_focusMarkScrolled {
    if (NSIsEmptyRect(_drawnFocusMark)) return;
    NSRect mark = [self _focusMarkRect];
    if (NSEqualRects(mark, _drawnFocusMark)) return;
    [self _displayEdgesOf:_drawnFocusMark];
    [self _displayEdgesOf:mark];
}

/* --- Scrolling and size --- */

- (void)_scrolled:(NSNotification *)notification {
    (void)notification;
    [self _updateRows];
    [self _focusMarkScrolled];
}

- (void)_scrollViewResized:(NSNotification *)notification {
    (void)notification;
    [self _syncSizeWithScrollView:YES]; /* the columns follow the width which shows */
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
    for (_CRLiveRow *live in _live) {
        NSRect frame = live->view.frame;
        frame.size.width = newSize.width;
        live->view.frame = frame;
    }
    [self setNeedsDisplay:YES];
}

/* --- Drawing --- */

/* Where the line between two selected rows starts: at the text of the row's cell when there is one, else a fixed
   distance from the left end of the block (measured in AppKit: 36 pt, a line 1 pt tall at the bottom of the upper row,
   ending 6 pt before the right end, black or white at 10 % depending on the appearance) */
- (CGFloat)_selectionSeparatorStartInPill:(NSRect)pill row:(NSInteger)row {
    CGFloat start = pill.origin.x + CR_TABLE_SEPARATOR_START_INSET;
    NSView *cell = [self viewAtColumn:0 row:row makeIfNecessary:NO];
    if ([cell isKindOfClass:[NSTableCellView class]]) {
        NSTextField *field = ((NSTableCellView *)cell).textField;
        if (field && field.superview) {
            CGFloat x = [self convertRect:field.bounds fromView:field].origin.x;
            if (x > pill.origin.x + CR_TABLE_SIDEBAR_RADIUS) start = x;
        }
    }
    return start;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSColor *background = self.backgroundColor;
    if (!background) background = [self _isSourceList] ? [NSColor windowBackgroundColor] : [NSColor controlBackgroundColor];
    [background setFill];
    NSRectFill(dirtyRect);
    if (!_loaded) return;

    if ([self _isEmphasized] != _emphasizedNow) [self _updateEmphasis]; /* (the rows show what the table shows) */
    BOOL sourceList = [self _isSourceList];
    CGFloat top = [self _rowsTop];
    NSInteger count = [self _modelRowCount];
    NSInteger row = count > 0 ? [self _modelRowAtOffset:MAX(dirtyRect.origin.y - top, 0.0)] : -1;
    if (row < 0) {
        [self _drawFocusMark];
        [self _drawDropMark];
        return;
    }
    CGFloat y = top + [self _modelOffsetOfRow:row];
    CGFloat width = self.bounds.size.width;
    [self _drawContextMenuRingsInRect:dirtyRect];
    for (; row < count && y < NSMaxY(dirtyRect); row++) {
        CGFloat height = [self _modelHeightOfRow:row];
        NSRect rowRect = NSMakeRect(0, y, width, height);
        BOOL selected = [self _rowShowsSelected:row], emphasized = [self _rowShowsEmphasized:row];
        if (selected) {
            [(emphasized ? [NSColor selectedContentBackgroundColor] : [NSColor unemphasizedSelectedContentBackgroundColor]) setFill];
            /* A run of adjacent selected rows is one block: only its outer corners are round, and the rows are
               told apart by a thin line (a single row stays a pill). The row a drop is on has another colour than the
               selected ones and stays on its own. */
            BOOL alone = _dropLook && row == _dropLookRow;
            BOOL joinsAbove = row > 0 && !alone && [self _modelRowSelected:row - 1] && !(_dropLook && row - 1 == _dropLookRow);
            BOOL joinsBelow = row + 1 < count && !alone && [self _modelRowSelected:row + 1] && !(_dropLook && row + 1 == _dropLookRow);
            /* (while the menu of a selected row is open, the block is drawn smaller, inside of the ring) */
            BOOL ringed = [self _contextMenuRingsRow:row];
            CGFloat gap = ringed ? CR_TABLE_CONTEXT_RING_INSET : 0.0;
            CGFloat radius = ringed ? CR_TABLE_SIDEBAR_RADIUS - CR_TABLE_CONTEXT_RING_INSET : CR_TABLE_SIDEBAR_RADIUS;
            if (sourceList) {
                NSRect pill = NSInsetRect(rowRect, CR_TABLE_SIDEBAR_INSET + gap, 0);
                if (!joinsAbove) { pill.origin.y += gap; pill.size.height -= gap; }
                if (!joinsBelow) pill.size.height -= gap;
                [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:radius yRadius:radius] fill];
                if (joinsAbove) {
                    NSRectFill(NSMakeRect(pill.origin.x, pill.origin.y, pill.size.width, radius));
                }
                if (joinsBelow) {
                    NSRectFill(NSMakeRect(pill.origin.x, NSMaxY(pill) - radius, pill.size.width, radius));
                    CGFloat start = [self _selectionSeparatorStartInPill:pill row:row];
                    CGFloat end = NSMaxX(pill) - CR_TABLE_SEPARATOR_END_INSET;
                    if (end > start) {
                        [[[NSColor labelColor] colorWithAlphaComponent:CR_TABLE_SEPARATOR_ALPHA] setFill];
                        NSRectFill(NSMakeRect(start, NSMaxY(rowRect) - 1.0, end - start, 1.0));
                    }
                }
            } else {
                NSRect block = NSInsetRect(rowRect, gap, 0);
                if (!joinsAbove) { block.origin.y += gap; block.size.height -= gap; }
                if (!joinsBelow) block.size.height -= gap;
                NSRectFill(block);
            }
        } else if (!sourceList && self.usesAlternatingRowBackgroundColors && (row & 1)) {
            [[[NSColor labelColor] colorWithAlphaComponent:0.04] setFill];
            NSRectFill(rowRect);
        }
        [self _drawDecorationsOfRow:row rect:rowRect selected:selected emphasized:emphasized];
        y += height;
    }
    [self _drawContextMenuHighlightInRect:dirtyRect];
    [self _drawFocusMark];
    [self _drawDropMark];
}

/* --- The context menu highlight. Measured in AppKit (a source list; the outer edge of every shape is the row, without
   the 10 pt of each side, with round corners of 8 pt; the selection itself does not change; the rows of a run of
   adjacent rows have one shape; the look is chosen when the menu opens):
   - the clicked row is not selected: a 2 pt outline in a darker shade of the accent (AppKit: the selected content
     background colour; the accent itself is the fill), the row keeps its background and text; the selected rows
     elsewhere keep their fill (both in an active and an inactive window);
   - the clicked row is selected, the window is active: the fill and the text of the selected rows stay; each run of
     them is surrounded by a ring: 1 pt in the accent, then 2 pt of the view's background colour, then the fill, which is
     drawn 3 pt smaller on every side (corner radius 8 - 3 = 5);
   - the clicked row is selected, the window is not active: the fill of the selected rows is replaced by the 2 pt
     outline (this variant was measured on a window which was not key; the outline colour here is assumed to be the
     one of the unselected row).
   Not measured, assumed alike: the other styles (the whole row, square corners) and the dark appearance (the white of
   the gap is the view's background colour). --- */

#define CR_TABLE_CONTEXT_LINE 2.0

- (void)_beginContextMenuHighlightForRow:(NSInteger)row {
    NSIndexSet *rows = nil;
    if (row >= 0 && row < [self _modelRowCount]) {
        rows = [self _modelRowSelected:row] ? [self selectedRowIndexes] : [NSIndexSet indexSetWithIndex:(NSUInteger)row];
    }
    if (rows == _contextRows || [rows isEqualToIndexSet:_contextRows]) return;
    _contextRows = rows;
    _contextActive = rows != nil && [self _isEmphasized];
    [self _refreshSelectionOfRows];
}

/* Whether the fill (and the selected text style) of a selected row is replaced by the outline while the menu is open */
- (BOOL)_contextMenuHidesSelectionOfRow:(NSInteger)row {
    return !_contextActive && [_contextRows containsIndex:(NSUInteger)row];
}

/* Whether a selected row is part of a ringed block (the active table, the menu of a selected row) */
- (BOOL)_contextMenuRingsRow:(NSInteger)row {
    return _contextActive && [_contextRows containsIndex:(NSUInteger)row];
}

/* The outline's colour: the accent, a little darker and more saturated (AppKit's selected content background colour is
   that next to its accent colour: 0xC4262B next to 0xE0383E in light mode) */
- (NSColor *)_contextMenuOutlineColor {
    CGFloat h, s, b, a;
    [[NSColor selectedContentBackgroundColor] getHue:&h saturation:&s brightness:&b alpha:&a];
    return [NSColor colorWithHue:h saturation:MIN(1.0, s + 0.06) brightness:b * 0.85 alpha:a];
}

/* The rings of the selected rows (before the rows, which draw the smaller fill in them) */
- (void)_drawContextMenuRingsInRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (!_contextActive || _contextRows.count == 0 || ![self _modelRowSelected:(NSInteger)_contextRows.firstIndex]) return;
    NSInteger count = [self _modelRowCount];
    BOOL sourceList = [self _isSourceList];
    CGFloat inset = sourceList ? CR_TABLE_SIDEBAR_INSET : 0.0;
    CGFloat top = [self _rowsTop];
    CGFloat width = self.bounds.size.width;
    NSColor *accent = [NSColor selectedContentBackgroundColor];
    NSUInteger i = _contextRows.firstIndex;
    while (i != (NSUInteger)NSNotFound) {
        NSUInteger first = i, last = i;
        while ((i = [_contextRows indexGreaterThanIndex:i]) != (NSUInteger)NSNotFound && i == last + 1) last = i;
        if ((NSInteger)last >= count) break;
        CGFloat y0 = top + [self _modelOffsetOfRow:(NSInteger)first];
        CGFloat y1 = top + [self _modelOffsetOfRow:(NSInteger)last] + [self _modelHeightOfRow:(NSInteger)last];
        NSRect outer = NSMakeRect(inset, y0, width - 2.0 * inset, y1 - y0);
        CGFloat w = CR_TABLE_CONTEXT_RING_LINE;
        if (sourceList) {
            NSRect line = NSInsetRect(outer, w / 2.0, w / 2.0);
            NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:line xRadius:CR_TABLE_SIDEBAR_RADIUS - w / 2.0
                                                                 yRadius:CR_TABLE_SIDEBAR_RADIUS - w / 2.0];
            [[NSColor textBackgroundColor] setFill];
            [path fill];
            [accent setStroke];
            path.lineWidth = w;
            [path stroke];
        } else {
            [accent setFill];
            NSRectFill(outer);
            [[NSColor textBackgroundColor] setFill];
            NSRectFill(NSInsetRect(outer, w, w));
        }
    }
}

/* Shows the menu and returns when it has closed (the tests stand in for the real one) */
- (void)_showContextMenu:(NSMenu *)menu forEvent:(NSEvent *)event {
    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}

- (void)_endContextMenuHighlight {
    if (!_contextRows) return;
    _contextRows = nil;
    [self _refreshSelectionOfRows];
}

- (NSIndexSet *)_contextMenuHighlightRows { return _contextRows; }

- (void)_drawContextMenuHighlightInRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    /* (an active table whose selected rows are clicked shows the rings instead) */
    if (_contextRows.count == 0 || (_contextActive && [self _modelRowSelected:(NSInteger)_contextRows.firstIndex])) return;
    NSInteger count = [self _modelRowCount];
    BOOL sourceList = [self _isSourceList];
    CGFloat inset = sourceList ? CR_TABLE_SIDEBAR_INSET : 0.0;
    NSColor *color = [self _contextMenuOutlineColor];
    [color setStroke];
    CGFloat top = [self _rowsTop];
    CGFloat width = self.bounds.size.width;
    NSUInteger i = _contextRows.firstIndex;
    while (i != (NSUInteger)NSNotFound) {
        NSUInteger first = i, last = i;
        while ((i = [_contextRows indexGreaterThanIndex:i]) != (NSUInteger)NSNotFound && i == last + 1) last = i;
        if ((NSInteger)last >= count) break;
        CGFloat y0 = top + [self _modelOffsetOfRow:(NSInteger)first];
        CGFloat y1 = top + [self _modelOffsetOfRow:(NSInteger)last] + [self _modelHeightOfRow:(NSInteger)last];
        NSRect outer = NSMakeRect(inset, y0, width - 2.0 * inset, y1 - y0);
        NSRect line = NSInsetRect(outer, CR_TABLE_CONTEXT_LINE / 2.0, CR_TABLE_CONTEXT_LINE / 2.0);
        if (sourceList) {
            NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:line xRadius:CR_TABLE_SIDEBAR_RADIUS - 1.0
                                                                 yRadius:CR_TABLE_SIDEBAR_RADIUS - 1.0];
            path.lineWidth = CR_TABLE_CONTEXT_LINE;
            [path stroke];
        } else {
            /* (four bars: the corners are square, whatever the line joins of the backend are) */
            [color setFill];
            CGFloat w = CR_TABLE_CONTEXT_LINE;
            NSRectFill(NSMakeRect(outer.origin.x, outer.origin.y, outer.size.width, w));
            NSRectFill(NSMakeRect(outer.origin.x, NSMaxY(outer) - w, outer.size.width, w));
            NSRectFill(NSMakeRect(outer.origin.x, outer.origin.y + w, w, outer.size.height - 2.0 * w));
            NSRectFill(NSMakeRect(NSMaxX(outer) - w, outer.origin.y + w, w, outer.size.height - 2.0 * w));
        }
    }
}

/* --- Events --- */

- (BOOL)_fieldTakesClick:(NSTextField *)field {
    if (self.window.firstResponder == field) return YES; /* being edited */
    NSInteger row = [self rowForView:field];
    /* (a click in a selection of several rows makes the row the only one, it does not edit) */
    return row >= 0 && [self _modelRowSelected:row] && [self selectedRowIndexes].count == 1;
}

/* The rows belong to the table; a control which acts on a click keeps it. Text which can be edited (or selected) takes
   the click when its row is selected, or it is being edited: the first click on a row only selects it, as on macOS.
   (A backend which gives the press to the field itself, as the GTK 3 router does for a native entry, gets the same
   from -[NSTextField mouseDown:], which hands the click over to the table.) */
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (!hit || hit == self) return hit;
    for (NSView *view = hit; view && view != self; view = view.superview) {
        if (![view isKindOfClass:[NSControl class]] || [view isKindOfClass:[NSImageView class]]) continue;
        if ([view isKindOfClass:[NSTextField class]]) {
            NSTextField *field = (NSTextField *)view;
            if (!field.editable && !field.selectable) continue;
            if (![self _fieldTakesClick:field]) continue;
        }
        return hit;
    }
    return self;
}

- (void)_activateRow {
    SEL action = self.doubleAction ? self.doubleAction : self.action;
    if (action) [self sendAction:action to:self.target];
}

- (BOOL)_modelRowCanDragOnPress:(NSInteger)row {
    return [self _dndHasWriters] && [self _modelRowCanDrag:row];
}

- (void)mouseDown:(NSEvent *)event {
    _CRTrackingTablePressed(self);
    [self _flushReload];
    [self _updateRows];
    NSWindow *window = self.window;
    if (window.firstResponder != self) [window makeFirstResponder:self];
    [self _setFocusFromPointer:YES];
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:point];
    _pressRowForDrag = -1;
    _deferredClickRow = -1;
    if (row < 0) {
        _clickedRow = -1;
        _clickedColumn = -1;
        if (self.allowsEmptySelection) [self deselectAll:nil];
        return;
    }
    _clickedRow = row;
    _clickedColumn = [self _columnAtX:point.x];
    NSEventModifierFlags modifiers = event.modifierFlags;
    if ([self _mouseDownHandledOnRow:row point:point event:event]) return;
    BOOL group = [self _modelRowIsGroup:row];
    BOOL plain = (modifiers & (NSEventModifierFlagShift | self.toggleSelectionModifierMask)) == 0;
    BOOL canDrag = [self _modelRowCanDragOnPress:row] && !group;
    if (!group) {
        if (plain && [self _modelRowSelected:row] && [self _modelNumberOfSelected] > 1 && canDrag) {
            /* it may be the start of a drag of all of them: the click is done when the mouse goes up */
            _deferredClickRow = row;
            _deferredClickModifiers = modifiers;
            [self _setLeadRowValue:row];
        } else {
            [self _userSelectRowsForClick:row modifiers:modifiers];
        }
    }
    if (canDrag) {
        _pressRowForDrag = row;
        _pressPoint = point;
        _pressEvent = event;
    }
    if (event.clickCount == 2) {
        _deferredClickRow = -1;
        [self _activateRow];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    [self _pressDragMoved:event];
}

- (void)_pressDragMoved:(NSEvent *)event {
    if (_pressRowForDrag < 0) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat dx = point.x - _pressPoint.x, dy = point.y - _pressPoint.y;
    if (dx * dx + dy * dy < CR_TABLE_DRAG_DISTANCE * CR_TABLE_DRAG_DISTANCE) return;
    NSInteger row = _pressRowForDrag;
    _pressRowForDrag = -1;
    _deferredClickRow = -1;
    if (row >= [self _modelRowCount]) return;
    if (![self _modelRowSelected:row]) [self _applySelectionRows:[NSIndexSet indexSetWithIndex:(NSUInteger)row] extend:NO];
    [self _dndBeginDragForRows:[self selectedRowIndexes]];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    _pressRowForDrag = -1;
    if (_deferredClickRow >= 0) {
        if (_deferredClickRow < [self _modelRowCount]) [self _userSelectRowsForClick:_deferredClickRow modifiers:_deferredClickModifiers];
        _deferredClickRow = -1;
    }
    _pressEvent = nil;
    if (_clickedRow >= 0 && event.clickCount < 2) {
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
    _clickedColumn = [self _columnAtX:point.x];
    NSMenu *menu = [self menuForEvent:event];
    if (menu) {
        /* The menu runs until it closes: the row shows the highlight meanwhile, the selection does not change */
        [self _beginContextMenuHighlightForRow:_clickedRow];
        [self _showContextMenu:menu forEvent:event];
        [self _endContextMenuHighlight];
    } else {
        /* (what NSView does, without asking for the menu a second time) */
        void (*next)(id, SEL, NSEvent *) = (void (*)(id, SEL, NSEvent *))(void *)class_getMethodImplementation([NSResponder class], _cmd);
        next(self, _cmd, event);
    }
    _clickedRow = -1;
    _clickedColumn = -1;
}

/* --- The context menu by keyboard: that of the selected row --- */

/* (as AppKit's: the rect of one row, also out of sight, and none without a selection) */
- (NSRect)selectionAnchorRect {
    NSInteger row = self.selectedRow;
    return row >= 0 ? [self rectOfRow:row] : CGRectNull;
}

- (void)showContextMenuForSelection:(id)sender {
    /* The row counts as the clicked one, which a program asks for when it fills the menu. (AppKit leaves it at -1.) */
    _clickedRow = self.selectedRow;
    [super showContextMenuForSelection:sender];
    _clickedRow = -1;
}

- (NSRect)_crMenuArea {
    NSRect area = [self _visibleRect];
    CGFloat header = MIN([self _headerCover], area.size.height);
    return NSMakeRect(area.origin.x, area.origin.y + header, area.size.width, area.size.height - header);
}

- (void)_crShowContextMenu:(NSMenu *)menu beside:(NSRect)rect {
    [self _beginContextMenuHighlightForRow:_clickedRow];
    [super _crShowContextMenu:menu beside:rect];
    [self _endContextMenuHighlight];
}

- (BOOL)_moveLeadByRows:(NSInteger)delta extend:(BOOL)extend {
    NSInteger count = [self _modelRowCount];
    if (count == 0) return NO;
    NSInteger row = [self selectedRow];
    NSInteger target = row < 0 ? (delta > 0 ? 0 : count - 1) : row + delta;
    target = MAX(0, MIN(count - 1, target));
    /* a group row is skipped */
    NSInteger step = delta > 0 ? 1 : -1;
    while ([self _modelRowIsGroup:target] && target + step >= 0 && target + step < count) target += step;
    if ([self _modelRowIsGroup:target]) return YES;
    NSInteger anchor = [self _anchorRowValue];
    if (anchor < 0) anchor = row; /* (the anchor was hidden) */
    NSIndexSet *proposed;
    if (extend && self.allowsMultipleSelection && anchor >= 0) {
        NSInteger lo = MIN(anchor, target), hi = MAX(anchor, target);
        proposed = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1))];
    } else {
        proposed = [NSIndexSet indexSetWithIndex:(NSUInteger)target];
        [self _setAnchorRowValue:target];
    }
    [self _applySelectionRows:[self _delegateSelectionForProposed:proposed] extend:NO];
    [self _setLeadRowValue:target];
    [self scrollRowToVisible:target];
    return YES;
}

- (void)_scrollByPages:(CGFloat)pages {
    NSRect visible = [self _visibleRect];
    CGFloat y = visible.origin.y + pages * visible.size.height;
    y = MAX(-[self _headerCover], MIN(y, self.frame.size.height - visible.size.height));
    [self scrollPoint:NSMakePoint(visible.origin.x, y)];
}

- (void)_autoscrollForPoint:(NSPoint)point {
    NSRect visible = [self _visibleRect];
    CGFloat edge = 24.0, header = [self _headerCover]; /* (a drag over the header is not over the table) */
    if (point.y < visible.origin.y + header + edge) {
        [self scrollPoint:NSMakePoint(visible.origin.x, MAX(visible.origin.y - 12.0, -header))];
    } else if (point.y > NSMaxY(visible) - edge) {
        [self scrollPoint:NSMakePoint(visible.origin.x, MIN(visible.origin.y + 12.0, MAX(self.frame.size.height - visible.size.height, -header)))];
    }
}

/* The row and column of the cell which holds `view` (the view is the cell or inside it) */
- (BOOL)_locateView:(NSView *)view row:(NSInteger *)row column:(NSInteger *)column {
    for (NSView *v = view; v && v != self; v = v.superview) {
        if (![v.superview isKindOfClass:[NSTableRowView class]]) continue;
        NSTableRowView *rowView = (NSTableRowView *)v.superview;
        for (NSUInteger i = 0; i < rowView->_cells.count; i++) {
            if (rowView->_cells[i] != v) continue;
            *row = rowView->_row;
            *column = rowView->_cellColumns[i].integerValue;
            return YES;
        }
    }
    return NO;
}

- (BOOL)_locateEditedRow:(NSInteger *)row column:(NSInteger *)column {
    NSResponder *responder = self.window.firstResponder;
    if (![responder isKindOfClass:[NSTextField class]]) return NO;
    return [self _locateView:(NSView *)responder row:row column:column];
}

- (BOOL)_cellField:(NSTextField *)field key:(NSInteger)kind {
    NSInteger row = -1, column = -1;
    if (![self _locateView:field row:&row column:&column]) return NO;
    if (kind == 0) {
        /* cancelOperation: not handled by the delegate goes up the responder chain from the field (to this table,
           unless a view between has it) */
        for (NSResponder *r = field.nextResponder; r; r = r.nextResponder) {
            if (![r respondsToSelector:@selector(cancelOperation:)]) continue;
            [(id)r cancelOperation:nil];
            return YES;
        }
        [field _revertEditing];
        [self.window makeFirstResponder:self];
        return YES;
    }
    /* Tab ends the edit (the field sends what it should as it loses the focus) and goes on to the next editable cell of
       the row: it does not go on to the next row, past the last cell the table has the focus */
    if (![field _mayEndEditing]) return YES; /* the delegate keeps the edit going: the key is used up */
    [field _setPendingMovement:kind == 2 ? NSTextMovementBacktab : NSTextMovementTab];
    if (![self.window makeFirstResponder:self]) {
        [field _setPendingMovement:0];
        return YES;
    }
    NSInteger step = kind == 2 ? -1 : 1;
    for (NSInteger c = column + step; c >= 0 && c < (NSInteger)_columns.count; c += step) {
        if (!_columns[(NSUInteger)c].hidden && [self _beginEditingColumn:c row:row select:YES]) break;
    }
    return YES;
}

/* The first column of a row which has a field that can be edited */
- (NSInteger)_firstEditableColumnOfRow:(NSInteger)row {
    NSTableRowView *view = [self rowViewAtRow:row makeIfNecessary:YES];
    for (NSUInteger i = 0; i < view->_cells.count; i++) {
        NSTextField *field = [self _textFieldOfCell:view->_cells[i]];
        if (field && field.editable && field.enabled) return view->_cellColumns[i].integerValue;
    }
    return -1;
}

- (NSInteger)_editableColumnOfSelectedRow {
    [self _flushReload];
    NSInteger row = [self selectedRow];
    return row < 0 ? -1 : [self _firstEditableColumnOfRow:row];
}

/* Starts editing the field of a cell: it gets the keyboard focus, with its text selected as asked */
- (BOOL)_beginEditingColumn:(NSInteger)column row:(NSInteger)row select:(BOOL)select {
    NSView *cell = [self viewAtColumn:column row:row makeIfNecessary:NO];
    NSTextField *field = [self _textFieldOfCell:cell];
    if (!field || !field.editable || !field.enabled || !self.window) return NO;
    [self scrollRowToVisible:row];
    if (![self.window makeFirstResponder:field]) return NO;
    if (select) [field _selectForEditing];
    [self _updateEmphasis];
    return YES;
}

- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(NSEvent *)event select:(BOOL)select {
    (void)event;
    [self _flushReload];
    [self _beginEditingColumn:column row:row select:select];
}

/* Gives up the edit of a cell: the text is as it was, no end of editing is told. NO when no cell is being edited. */
- (BOOL)abortEditing {
    NSResponder *responder = self.window.firstResponder;
    if (![responder isKindOfClass:[NSTextField class]]) return NO;
    NSInteger row = -1, column = -1;
    if (![self _locateView:(NSView *)responder row:&row column:&column]) return NO;
    [(NSTextField *)responder _revertEditing];
    return YES;
}

- (void)cancelOperation:(id)sender {
    if ([self abortEditing]) {
        [self.window makeFirstResponder:self];
        return;
    }
    for (NSResponder *r = self.nextResponder; r; r = r.nextResponder) {
        if (![r respondsToSelector:@selector(cancelOperation:)]) continue;
        [(id)r cancelOperation:sender];
        return;
    }
}

/* The editor of a cell which has no delegate of its own (the cells a table without views makes) reports to the
   delegate of the table */
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    (void)control;
    id<NSTableViewDelegate> delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(control:textView:doCommandBySelector:)]) return NO;
    return [delegate control:self textView:textView doCommandBySelector:command]; /* (the table is the control, as in AppKit) */
}

- (void)keyDown:(NSEvent *)event {
    NSString *characters = event.characters;
    unichar key = characters.length ? [characters characterAtIndex:0] : 0;
    NSEventModifierFlags modifiers = event.modifierFlags;
    BOOL shift = (modifiers & NSEventModifierFlagShift) != 0;
    [self _flushReload];
    [self _setFocusFromPointer:NO];
    if ([self _keyDownHandled:event]) return;
    switch (key) {
        case kTableKeyUp:
            if ([self _moveLeadByRows:-1 extend:shift]) return;
            break;
        case kTableKeyDown:
            if ([self _moveLeadByRows:1 extend:shift]) return;
            break;
        case kTableKeyHome:
            [self scrollPoint:NSMakePoint(0, -[self _headerCover])];
            return;
        case kTableKeyEnd:
            [self scrollPoint:NSMakePoint(0, MAX(self.frame.size.height - [self _visibleRect].size.height, -[self _headerCover]))];
            return;
        case kTablePageUp:
            [self _scrollByPages:-0.9];
            return;
        case kTablePageDown:
            [self _scrollByPages:0.9];
            return;
        case '\r':
        case 3: {
            NSInteger row = [self selectedRow];
            if (row < 0) break; /* (the window's default button) */
            NSInteger column = (modifiers & (NSEventModifierFlagShift | NSEventModifierFlagControl)) ? -1 : [self _firstEditableColumnOfRow:row];
            if (column >= 0) [self _beginEditingColumn:column row:row select:YES];
            else [self _activateRow];
            return;
        }
        case kTableKeyF2: {
            /* the key for it on Linux and Windows (in AppKit it is Tab, which goes to the next control here) */
            if (modifiers & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption |
                             NSEventModifierFlagCommand)) {
                break;
            }
            NSInteger column = [self _editableColumnOfSelectedRow];
            if (column >= 0 && [self _beginEditingColumn:column row:[self selectedRow] select:YES]) return;
            break;
        }
        default:
            break;
    }
    if ((modifiers & self.toggleSelectionModifierMask) && (key == 'a' || key == 'A')) {
        [self selectAll:nil];
        return;
    }
    [super keyDown:event];
}

/* --- Drag and drop ---
   Source: a press and a move on a row starts a dragging session of the table's selected rows when the data source can
   write them (-pasteboardWriterForRow: or the legacy -writeRowsWithIndexes:...). A press on a row which is not selected
   drags that row alone. The table is the session's source.
   Destination: the table is a drop site for the types it registered (registerForDraggedTypes:); the drop target comes
   from the pointer: the middle of a row is "on" it, the edges are "above" it (the lower edge: above the next row), the
   space after the last row is above the row after it. The data source validates (it may retarget with
   -setDropRow:dropOperation:), the answer other than None shows the feedback (a line, or the row filled), and a drop calls
   -acceptDrop:. */

- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)isLocal {
    if (isLocal) { _dragMaskLocal = mask; _dragMaskLocalSet = YES; }
    else { _dragMaskRemote = mask; _dragMaskRemoteSet = YES; }
}

/* the hooks the outline overrides */
- (id)_dndDataSource { return self.dataSource; }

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

/* The proposal of a point of the window: the row (-1: no rows) and where in it */
- (BOOL)_dndLocateWindowPoint:(NSPoint)wp row:(NSInteger *)row fraction:(CGFloat *)fraction {
    if (!self.window) return NO;
    NSPoint tp = [self convertPoint:wp fromView:nil];
    NSInteger count = [self _modelRowCount];
    CGFloat offset = tp.y - [self _rowsTop];
    *row = [self _modelRowAtOffset:offset];
    *fraction = 0.5;
    if (*row >= 0) {
        *fraction = (offset - [self _modelOffsetOfRow:*row]) / MAX([self _modelHeightOfRow:*row], 1.0);
    } else if (count > 0) {
        BOOL above = offset < 0;
        *row = above ? 0 : count - 1;
        *fraction = above ? 0.0 : 2.0; /* above the first row, or below the last one */
    }
    return YES;
}

- (void)_dndShowRow:(NSInteger)row kind:(CRTableDrop)kind {
    BOOL had = _hlKind != CRTableDropNone;
    _hlKind = CRTableDropNone;
    if (kind != CRTableDropNone && self.draggingDestinationFeedbackStyle !=NSTableViewDraggingDestinationFeedbackStyleNone &&
        (kind == CRTableDropWholeTable || (row >= 0 && row < [self _modelRowCount]))) {
        _hlRow = row;
        _hlKind = kind;
    }
    [self _setDropLook:_hlKind != CRTableDropNone row:_hlKind == CRTableDropOnRow ? _hlRow : -1];
    if (had || _hlKind != CRTableDropNone) [self setNeedsDisplay:YES];
}

/* the feedback of the current (retargeted) proposal */
- (void)_dndHighlightProposal {
    NSInteger count = [self _modelRowCount];
    if (_dropOperation == NSTableViewDropOn) {
        [self _dndShowRow:_dropRow kind:(_dropRow < 0 || _dropRow >= count) ? CRTableDropWholeTable : CRTableDropOnRow];
    } else if (count == 0) {
        [self _dndShowRow:-1 kind:CRTableDropWholeTable];
    } else if (_dropRow >= count) {
        [self _dndShowRow:count - 1 kind:CRTableDropBelowRow];
    } else {
        [self _dndShowRow:MAX(_dropRow, 0) kind:CRTableDropAboveRow];
    }
}

- (void)_dndClear {
    [self _dndShowRow:-1 kind:CRTableDropNone];
    _dropValidated = NO;
}

/* draggingEntered: and draggingUpdated:, and a drop that came without them: find the target, ask the data source */
- (NSDragOperation)_dndUpdate:(id<NSDraggingInfo>)info {
    NSInteger row;
    CGFloat f;
    _dropValidated = NO;
    if (![self _dndHasDropMethods] || ![self _dndLocateWindowPoint:info.draggingLocation row:&row fraction:&f]) {
        [self _dndShowRow:-1 kind:CRTableDropNone];
        return NSDragOperationNone;
    }
    [self _autoscrollForPoint:[self convertPoint:info.draggingLocation fromView:nil]];
    [self _dndProposeForRow:row fraction:f];
    NSDragOperation op = [self _dndCallValidate:info];
    if (op == NSDragOperationNone) {
        [self _dndShowRow:-1 kind:CRTableDropNone];
        return op;
    }
    _dropValidated = YES;
    [self _dndHighlightProposal];
    return op;
}

/* The items of the writers of the rows, each with the frame and the picture of its row */
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows {
    NSMutableArray<NSDraggingItem *> *items = [NSMutableArray array];
    if (rows.count == 0 || ![self _dndHasWriters]) return items;
    NSUInteger pictured = 0;
    for (NSUInteger r = rows.firstIndex; r != (NSUInteger)NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        id<NSPasteboardWriting> w = [self _dndWriterForRow:(NSInteger)r];
        if (!w) continue;
        NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:w];
        NSRect frame = [self _frameOfRow:(NSInteger)r];
        NSImage *picture = nil;
        NSInteger index = (NSInteger)r - _liveFirst;
        NSRect shown = NSMakeRect(frame.origin.x, frame.origin.y, MIN(frame.size.width, 360.0), frame.size.height);
        /* the pictures of the first rows which are on the screen only: a drag of a thousand rows shows as many as fit
           (the rows above the visible ones, selected too, have no view and no picture, and are not counted) */
        if (pictured < 24 && index >= 0 && index < (NSInteger)_live.count) {
            NSView *rowView = _live[(NSUInteger)index]->view;
            picture = _CRViewSnapshotImage(rowView, NSMakeRect(0.0, 0.0, shown.size.width, rowView.bounds.size.height));
            if (picture) pictured++;
        }
        [di setDraggingFrame:shown contents:picture];
        [items addObject:di];
    }
    return items;
}

/* Starts the drag of the rows: the writers' items (or what the legacy method put on the pasteboard) are on the drag
   pasteboard. Returns the session (nil: nothing to drag). */
- (NSDraggingSession *)_dndBeginDragForRows:(NSIndexSet *)rows {
    if (rows.count == 0 || ![self _dndHasWriters]) return nil;
    NSArray<NSDraggingItem *> *items = [self _dndItemsForRows:rows];
    NSDraggingSession *session = nil;
    /* the data source hears of the session before the picture of the drag is made, so that it can change the pictures
       of the items (-imageComponentsProvider) */
    void (^willBegin)(NSDraggingSession *) = ^(NSDraggingSession *s) {
        [self _dndSession:s willBeginAtPoint:[NSEvent mouseLocation] rows:rows];
    };
    if (items.count > 0) {
        session = [self _beginDraggingSessionWithItems:items event:(NSEvent * _Nonnull)_pressEvent source:self
                                             willBegin:willBegin];
    } else {
        /* the legacy way: the data source puts the rows on the drag pasteboard itself */
        session = [[NSDraggingSession alloc] init];
        [session.draggingPasteboard clearContents];
        if (![self _dndLegacyWriteRows:rows toPasteboard:session.draggingPasteboard]) return nil;
        session.draggingSource = self;
        __weak NSDraggingSession *weakSession = session;
        [session _crSetWillBegin:^{
            NSDraggingSession *s = weakSession;
            if (s) willBegin(s);
        }];
        [self _startDragForSession:session source:self items:@[] event:_pressEvent];
    }
    [session _crRunWillBegin];
    return session;
}

@end
