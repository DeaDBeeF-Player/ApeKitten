/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The header of a table: the titles of the columns over their cells, a thin line between titles (none after the last
   shown column), and a line under the strip. Dragging near a line resizes the column on its left, dragging a title
   moves the column, a click on a title tells the delegate. The table keeps the header at the top of what shows. */

#import "_CRTables.h"

@interface NSObject (CRTableHeaderDelegate)
- (void)tableView:(NSTableView *)tableView didClickTableColumn:(NSTableColumn *)tableColumn;
@end

/* How far from a line a press resizes */
#define CR_HEADER_GRAB 4.0

/* The title as it is shown in `room` points: whole, or cut with an ellipsis. The cut is at the start of a composed
   character sequence (an emoji, which is two UTF-16 units, or a letter with its combining marks, is never cut in the
   middle); at least the ellipsis is shown. Not static: the tests call it. */
NSString *_CRHeaderTitleToFit(NSString *title, NSDictionary *attributes, CGFloat room) {
    /* (a title of one character, however many units it has, is not cut: nothing would be left of it) */
    if (!title.length || [title rangeOfComposedCharacterSequenceAtIndex:0].length >= title.length ||
        [title sizeWithAttributes:attributes].width <= room) {
        return title;
    }
    NSUInteger cut = title.length;
    NSString *shown = @"\u2026";
    while (cut > 0) {
        cut = [title rangeOfComposedCharacterSequenceAtIndex:cut - 1].location;
        shown = [[title substringToIndex:cut] stringByAppendingString:@"\u2026"];
        if ([shown sizeWithAttributes:attributes].width <= room) break;
    }
    return shown;
}

@implementation NSTableHeaderView {
    NSInteger _dragColumn;       /* the column which a press began on, -1 for none */
    BOOL _resizing, _moving, _moved;
    CGFloat _pressX, _startWidth;
}

- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) _dragColumn = -1;
    return self;
}

/* As in AppKit a header has a height of its own only when no frame is given; the frame says it else */
- (instancetype)init {
    return [self initWithFrame:NSMakeRect(0, 0, 0, CR_TABLE_HEADER_HEIGHT)];
}

/* The right edge of the shown column's header cell: half the space between columns after its cells */
- (CGFloat)_rightOfColumn:(NSUInteger)i {
    NSTableView *table = _tableView;
    NSTableColumn *column = table->_columns[i];
    CGFloat spacing = table.intercellSpacing.width;
    return [table _xOfColumn:i] + column.width + spacing - floor(spacing / 2.0);
}

- (NSInteger)_lastShownColumn {
    NSTableView *table = _tableView;
    for (NSInteger i = (NSInteger)table->_columns.count - 1; i >= 0; i--) {
        if (!table->_columns[(NSUInteger)i].hidden) return i;
    }
    return -1;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSTableView *table = _tableView;
    NSRect bounds = self.bounds;
    [[NSColor controlBackgroundColor] setFill];
    NSRectFill(bounds);
    if (!table) return;
    NSColor *line = [[NSColor labelColor] colorWithAlphaComponent:0.16];
    NSInteger last = [self _lastShownColumn];
    for (NSUInteger i = 0; i < table->_columns.count; i++) {
        NSTableColumn *column = table->_columns[i];
        if (column.hidden) continue;
        CGFloat x = [table _xOfColumn:i];
        NSString *title = column.title ?: @"";
        NSFont *font = column.headerCell.font ?: [NSFont systemFontOfSize:11.0];
        NSDictionary *attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [NSColor secondaryLabelColor]};
        NSSize size = [title sizeWithAttributes:attributes];
        /* cut with an ellipsis when it does not fit */
        CGFloat room = MAX(column.width - 2.0, 0.0);
        NSString *shown = title;
        if (size.width > room) {
            shown = _CRHeaderTitleToFit(title, attributes, room);
            size = [shown sizeWithAttributes:attributes];
        }
        [shown drawAtPoint:NSMakePoint(x, floor((bounds.size.height - size.height) / 2.0)) withAttributes:attributes];
        if ((NSInteger)i != last) {
            [line setFill];
            NSRectFill(NSMakeRect([self _rightOfColumn:i] - 1.0, 4.0, 1.0, bounds.size.height - 9.0));
        }
    }
    [line setFill];
    NSRectFill(NSMakeRect(0, bounds.size.height - 1.0, bounds.size.width, 1.0));
}

/* The column whose resize line is near x, -1 for none */
- (NSInteger)_resizeColumnAtX:(CGFloat)x {
    NSTableView *table = _tableView;
    if (!table.allowsColumnResizing) return -1;
    for (NSUInteger i = 0; i < table->_columns.count; i++) {
        NSTableColumn *column = table->_columns[i];
        if (column.hidden || !(column.resizingMask & NSTableColumnUserResizingMask)) continue;
        if (fabs(x - [self _rightOfColumn:i]) <= CR_HEADER_GRAB) return (NSInteger)i;
    }
    return -1;
}

- (void)resetCursorRects {
    NSTableView *table = _tableView;
    if (!table || !table.allowsColumnResizing) return;
    for (NSUInteger i = 0; i < table->_columns.count; i++) {
        NSTableColumn *column = table->_columns[i];
        if (column.hidden || !(column.resizingMask & NSTableColumnUserResizingMask)) continue;
        CGFloat x = [self _rightOfColumn:i];
        [self addCursorRect:NSMakeRect(x - CR_HEADER_GRAB, 0, 2 * CR_HEADER_GRAB, self.bounds.size.height)
                     cursor:[NSCursor resizeLeftRightCursor]];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSTableView *table = _tableView;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    _dragColumn = -1;
    _resizing = _moving = _moved = NO;
    if (!table) return;
    NSInteger resize = [self _resizeColumnAtX:point.x];
    if (resize >= 0) {
        _dragColumn = resize;
        _resizing = YES;
        _pressX = point.x;
        _startWidth = table->_columns[(NSUInteger)resize].width;
        return;
    }
    NSInteger column = [table _columnAtX:point.x];
    if (column < 0) return;
    _dragColumn = column;
    _pressX = point.x;
    _moving = table.allowsColumnReordering;
}

- (void)mouseDragged:(NSEvent *)event {
    NSTableView *table = _tableView;
    if (!table || _dragColumn < 0) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (_resizing) {
        /* also where the pointer is ahead of the line, whose cursor rect follows only now, or the column is at a limit */
        [[NSCursor resizeLeftRightCursor] set];
        NSTableColumn *column = table->_columns[(NSUInteger)_dragColumn];
        CGFloat before = column.width;
        column.width = _startWidth + (point.x - _pressX);
        if (column.width != before) {
            [[NSNotificationCenter defaultCenter] postNotificationName:NSTableViewColumnDidResizeNotification object:table
                                                              userInfo:@{@"NSTableColumn": column, @"NSOldWidth": @(before)}];
        }
        return;
    }
    if (!_moving) return;
    if (!_moved && fabs(point.x - _pressX) < 4.0) return;
    _moved = YES;
    /* the column goes where the pointer is: over the middle of the next column it swaps with it */
    NSInteger over = [table _columnAtX:point.x];
    if (over >= 0 && over != _dragColumn) {
        [table moveColumn:_dragColumn toColumn:over];
        _dragColumn = over;
    }
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    NSTableView *table = _tableView;
    if (table && _dragColumn >= 0 && !_resizing && !_moved && (NSUInteger)_dragColumn < table->_columns.count) {
        id delegate = table.delegate;
        if ([delegate respondsToSelector:@selector(tableView:didClickTableColumn:)]) {
            [delegate tableView:table didClickTableColumn:table->_columns[(NSUInteger)_dragColumn]];
        }
    }
    _dragColumn = -1;
    _resizing = _moving = _moved = NO;
}

@end
