/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The list of a table or an outline on Windows (backend/_crb_table.h). The rows are windowless peers of the view tree,
 * so that cell views are what they are anywhere else; the header is the system's header control, which stays at the top
 * of a scroll view. Editing in cells, drag and drop and the source list look are stubs.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../_CRTables.h"
#import "../_CRViewLayout.h"
#import "../backend/_crb_container.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_table.h"
#import "../backend/_crb_theme.h"
#include <math.h>
#include <stdlib.h>

#define CR_ROW_MINIMUM 24
#define CR_ROW_PADDING 3  /* above and below the cells */
#define CR_CELL_PADDING 6 /* left and right of a cell, as the titles of the header are indented */
#define CR_CELL_SPACING 6 /* between the picture and the text of a cell view */
#define CR_INDENT_ARROW 14

/* The scroll view's peer (CRContainer.m) is found by this */
@protocol _CRWin32Scrolling
- (void)scrollToX:(double)ox y:(double)oy;
@end

/* --- The peer of an NSTableCellView --- */

@interface _CRWin32CellView : _CRWin32View {
@public
    NSMutableArray<NSView *> *kept;       /* the views of the children, which nothing else may hold */
    NSMutableArray<NSValue *> *imageSizes; /* of each child; (-1, -1): not an image */
}
@end

static int _cr_natural(_CRWin32View *v, BOOL vertical) {
    int natural = 0;
    _crb_view_measure((__bridge CRViewPeer)v, vertical, -1, NULL, &natural);
    return natural;
}

@implementation _CRWin32CellView

- (instancetype)init {
    self = [super init];
    if (self) {
        kept = [NSMutableArray array];
        imageSizes = [NSMutableArray array];
    }
    return self;
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    int result = 0;
    for (NSUInteger i = 0; i < children.count; i++) {
        NSSize image = imageSizes[i].sizeValue;
        int size = image.width > 0 && image.height > 0 ? (int)(vertical ? image.height : image.width)
                                                       : _cr_natural(children[i], vertical);
        if (vertical) {
            if (size > result) result = size;
        } else {
            result += size + (i ? CR_CELL_SPACING : 0);
        }
    }
    *minimum = vertical ? result : 0;
    *natural = result;
}

/* A picture keeps its size, one without a size fills the cell; a text takes what is left */
- (void)layoutNativeChildren {
    if (view) _CRViewLayoutAllocate((__bridge NSView *)view, (__bridge CRViewPeer)self, width, height);
    int at = 0;
    for (NSUInteger i = 0; i < children.count; i++) {
        _CRWin32View *child = children[i];
        NSSize image = imageSizes[i].sizeValue;
        int w, h;
        if (image.width > 0 && image.height > 0) {
            w = (int)image.width;
            h = (int)image.height;
        } else if (image.width == 0 || image.height == 0) {
            w = width - at;
            h = height;
        } else {
            w = width - at;
            h = _cr_natural(child, YES);
            if (h <= 0 || h > height) h = height;
        }
        child->x = at;
        child->y = (height - h) / 2;
        child->width = w > 0 ? w : 0;
        child->height = h;
        at += w + CR_CELL_SPACING;
    }
}

@end

/* --- Rows --- */

@class _CRWin32Table;

@interface _CRWin32Row : _CRWin32View {
@public
    __unsafe_unretained _CRWin32Table *table;
    NSInteger index;
    NSMutableArray<NSNumber *> *columns; /* the column of each child */
    NSMutableArray<NSView *> *kept;      /* the cell views */
    CGFloat indent, wantedHeight;
    BOOL group, expandable, expanded, outline;
}
@end

@interface _CRWin32Header : _CRWin32Control {
@public
    __unsafe_unretained _CRWin32Table *table;
    int items;
}
@end

@interface _CRWin32Table : _CRWin32View {
@public
    NSMutableArray<_CRWin32Row *> *rows;
    _CRWin32Header *header;
    CRTableColumnLayout *columns;
    NSUInteger columnCount;
    NSMutableIndexSet *selection;
    BOOL multiple, striped, outline;
    NSInteger cursor; /* the row the keys move from */
}
- (int)headerHeight;
- (NSRect)columnFrame:(NSUInteger)column;
@end

@implementation _CRWin32Row

- (instancetype)init {
    self = [super init];
    if (self) {
        columns = [NSMutableArray array];
        kept = [NSMutableArray array];
    }
    return self;
}

- (int)arrowLeft {
    return (int)indent + CR_CELL_PADDING;
}

- (void)layoutNativeChildren {
    for (NSUInteger i = 0; i < children.count; i++) {
        _CRWin32View *cell = children[i];
        NSUInteger column = columns[i].unsignedIntegerValue;
        NSRect frame = [table columnFrame:column];
        int left = CR_CELL_PADDING, right = CR_CELL_PADDING;
        if (outline && i == 0 && !group) left += (int)indent + CR_INDENT_ARROW;
        int w = (int)frame.size.width - left - right;
        cell->visible = frame.size.width > 0;
        cell->x = (int)frame.origin.x + left;
        cell->y = CR_ROW_PADDING;
        cell->width = w > 0 ? w : 0;
        cell->height = height - 2 * CR_ROW_PADDING;
    }
}

/* As in AppKit: the selection of the table which has the focus, in the key window, is in the accent colour with the
   selection's text colour; any other is grey with the usual text */
- (BOOL)onEmphasizedSelection {
    if (!table || ![table->selection containsIndex:(NSUInteger)index]) return NO;
    _CRWin32Window *w = _cr_win32_view_window(self);
    return w && w->active && w->focus == table;
}

- (void)paintInContext:(CGContextRef)c {
    const CRTheme *theme = _crb_theme();
    CRThemeRGB accent = theme->accentBackground, fg = theme->viewForeground;
    if ([table->selection containsIndex:(NSUInteger)index]) {
        if ([self onEmphasizedSelection]) CGContextSetRGBFillColor(c, accent.r, accent.g, accent.b, 1.0);
        else CGContextSetRGBFillColor(c, fg.r, fg.g, fg.b, 0.12);
        CGContextFillRect(c, CGRectMake(0, 0, width, height));
    } else if (table->striped && (index & 1)) {
        CGContextSetRGBFillColor(c, fg.r, fg.g, fg.b, 0.04);
        CGContextFillRect(c, CGRectMake(0, 0, width, height));
    }
    if (outline && expandable && !group) {
        /* the disclosure triangle */
        CGFloat left = [self arrowLeft], middle = height / 2.0;
        CRThemeRGB arrow = [self onEmphasizedSelection] ? theme->accentForeground : fg;
        CGContextSetRGBFillColor(c, arrow.r, arrow.g, arrow.b, 0.6);
        CGContextBeginPath(c);
        if (expanded) {
            CGContextMoveToPoint(c, left, middle - 2);
            CGContextAddLineToPoint(c, left + 8, middle - 2);
            CGContextAddLineToPoint(c, left + 4, middle + 3);
        } else {
            CGContextMoveToPoint(c, left + 2, middle - 4);
            CGContextAddLineToPoint(c, left + 7, middle);
            CGContextAddLineToPoint(c, left + 2, middle + 4);
        }
        CGContextClosePath(c);
        CGContextFillPath(c);
    }
}

@end

@implementation _CRWin32Header

- (BOOL)isTabStop {
    return NO;
}

/* The widths of the items follow the columns, in pixels of the window */
- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    [super syncNativeAtScale:scale x:px y:py shown:shown];
    for (int i = 0; hwnd && table && i < items; i++) {
        NSRect frame = [table columnFrame:(NSUInteger)i];
        HDITEMW item = { 0 };
        item.mask = HDI_WIDTH;
        item.cxy = (int)((frame.origin.x + frame.size.width) * scale + 0.5) - (int)(frame.origin.x * scale + 0.5);
        SendMessageW(hwnd, HDM_SETITEMW, (WPARAM)i, (LPARAM)&item);
    }
}

@end

@implementation _CRWin32Table

- (instancetype)init {
    self = [super init];
    if (self) {
        rows = [NSMutableArray array];
        selection = [NSMutableIndexSet indexSet];
        cursor = -1;
        expands = YES;
    }
    return self;
}

- (void)dealloc {
    free(columns);
    header->table = nil;
    for (_CRWin32Row *row in rows) row->table = nil;
}

- (NSTableView *)tableView {
    return view ? (__bridge NSTableView *)view : nil;
}

- (int)headerHeight {
    if (!header->visible) return 0;
    double line, ascent;
    _cr_win32_font_metrics(header, &line, &ascent);
    return (int)ceil(line) + 8;
}

/* Where a column is: x and width in points. A hidden one has no width; the one which fills reaches the right edge. */
- (NSRect)columnFrame:(NSUInteger)column {
    if (!columnCount) return NSMakeRect(0, 0, column ? 0 : width, 0);
    CGFloat at = 0;
    for (NSUInteger i = 0; i < columnCount && i < column; i++) {
        if (!columns[i].hidden) at += columns[i].width;
    }
    if (column >= columnCount || columns[column].hidden) return NSMakeRect(at, 0, 0, 0);
    CGFloat w = columns[column].width;
    if (columns[column].fills && width - at > w) w = width - at;
    return NSMakeRect(at, 0, w, 0);
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    int size = 0;
    if (vertical) {
        _CRWin32Row *last = rows.lastObject;
        size = last ? last->y + last->height : [self headerHeight];
    } else {
        for (NSUInteger i = 0; i < columnCount; i++) {
            if (!columns[i].hidden) size += (int)columns[i].width;
        }
    }
    *minimum = *natural = size;
}

- (void)layoutNativeChildren {
    if (view) _CRViewLayoutAllocate((__bridge NSView *)view, (__bridge CRViewPeer)self, width, height);
    for (_CRWin32Row *row in rows) row->width = width;
    header->width = width;
    header->height = [self headerHeight];
    [self contentScrolled];
}

- (void)contentScrolled {
    header->y = scrolledContent && y < 0 ? -y : 0;
}

- (BOOL)isTabStop {
    return view && rows.count > 0;
}

- (void)paintInContext:(CGContextRef)c {
    CRThemeRGB bg = _crb_theme()->viewBackground;
    CGContextSetRGBFillColor(c, bg.r, bg.g, bg.b, 1.0);
    CGContextFillRect(c, CGRectMake(0, 0, width, height));
}

- (void)redraw {
    _CRWin32Window *w = _cr_win32_view_window(self);
    if (w && w->hwnd) InvalidateRect(w->hwnd, NULL, FALSE);
}

/* The row at a height of the peer, -1: none (the header is over the rows) */
- (NSInteger)rowAt:(double)py {
    if (header->visible && py >= header->y && py < header->y + header->height) return -1;
    NSInteger low = 0, high = (NSInteger)rows.count - 1;
    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        _CRWin32Row *row = rows[(NSUInteger)mid];
        if (py < row->y) high = mid - 1;
        else if (py >= row->y + row->height) low = mid + 1;
        else return mid;
    }
    return -1;
}

- (void)scrollRowToVisible:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= rows.count || !scrolledContent || !parent || !parent->parent) return;
    _CRWin32Row *row = rows[(NSUInteger)index];
    int top = row->y - [self headerHeight], bottom = row->y + row->height - parent->height;
    double offset = -y;
    if (offset > top) offset = top;
    else if (offset < bottom) offset = bottom;
    if (offset != -y) [(id<_CRWin32Scrolling>)parent->parent scrollToX:-x y:offset];
}

/* Applies a selection the user made (by the pointer or a key) on a row */
- (void)selectByUserRow:(NSInteger)index modifiers:(NSEventModifierFlags)flags secondary:(BOOL)secondary {
    NSTableView *tv = [self tableView];
    if (!tv || index < 0 || (NSUInteger)index >= rows.count || rows[(NSUInteger)index]->group) return;
    if (secondary && [selection containsIndex:(NSUInteger)index]) return;
    cursor = index;
    BOOL toggle = (flags & NSEventModifierFlagControl) != 0;
    if (multiple) {
        NSEventModifierFlags asMac = flags & NSEventModifierFlagShift;
        if (toggle) asMac |= NSEventModifierFlagCommand;
        [tv _peerApplyClickSelection:[tv _peerSelectionForClickOnRow:index modifiers:asMac]];
    } else if ([selection containsIndex:(NSUInteger)index]) {
        if (!toggle) return;
        _crb_table_deselect_all((__bridge CRViewPeer)self);
    } else {
        _crb_table_select_rows((__bridge CRViewPeer)self, [NSIndexSet indexSetWithIndex:(NSUInteger)index], NO);
    }
}

- (void)pointerPressed:(unsigned)button clicks:(int)clicks modifiers:(NSEventModifierFlags)flags x:(double)px
                     y:(double)py {
    NSTableView *tv = [self tableView];
    if (!tv || (button != CRButtonPrimary && button != CRButtonSecondary)) return;
    if (tv.window.firstResponder != tv && !tv.refusesFirstResponder) [tv.window makeFirstResponder:tv];
    NSInteger index = [self rowAt:py];
    if (index < 0) return;
    _CRWin32Row *row = rows[(NSUInteger)index];
    if (outline && row->expandable && !row->group && button == CRButtonPrimary && px >= [row arrowLeft] - 2 &&
        px < [row arrowLeft] + CR_INDENT_ARROW) {
        [tv _peerDisclosureClickedForRow:index];
        return;
    }
    [self selectByUserRow:index modifiers:flags secondary:button == CRButtonSecondary];
    if (button == CRButtonPrimary && clicks == 2) [tv _peerRowActivated];
}

- (BOOL)keyUnused:(CRKey)key modifiers:(NSEventModifierFlags)flags {
    NSTableView *tv = [self tableView];
    NSInteger count = (NSInteger)rows.count;
    if (!tv || !count) return NO;
    if (key == CRKeyReturn || key == CRKeyKeypadEnter) {
        [tv _peerRowActivated];
        return YES;
    }
    NSInteger from = cursor >= 0 && cursor < count && [selection containsIndex:(NSUInteger)cursor]
                         ? cursor
                         : (selection.count ? (NSInteger)selection.firstIndex : -1);
    int page = parent && scrolledContent && rows[0]->height > 0 ? parent->height / rows[0]->height - 1 : 10;
    if (page < 1) page = 1;
    NSInteger to, step = 1;
    if (key == CRKeyUp) {
        to = from < 0 ? count - 1 : from - 1;
        step = -1;
    } else if (key == CRKeyDown) {
        to = from + 1;
    } else if (key == CRKeyHome) {
        to = 0;
    } else if (key == CRKeyEnd) {
        to = count - 1;
        step = -1;
    } else if (key == CRKeyPageUp) {
        to = from - page;
        step = -1;
    } else if (key == CRKeyPageDown) {
        to = from + page;
    } else {
        return NO;
    }
    if (to < 0) to = 0;
    if (to >= count) to = count - 1;
    while (to >= 0 && to < count && rows[(NSUInteger)to]->group) to += step;
    if (to < 0 || to >= count) return YES;
    /* (Control does not toggle what the keys move to) */
    [self selectByUserRow:to modifiers:flags & NSEventModifierFlagShift secondary:NO];
    [self scrollRowToVisible:to];
    return YES;
}

@end

static _CRWin32Table *_cr_table(CRViewPeer peer) {
    _CRWin32View *v = peer ? _cr_win32_view(peer) : nil;
    return [v isKindOfClass:[_CRWin32Table class]] ? (_CRWin32Table *)v : nil;
}

static _CRWin32Row *_cr_row(CRViewPeer peer, NSInteger row) {
    _CRWin32Table *t = _cr_table(peer);
    return t && row >= 0 && (NSUInteger)row < t->rows.count ? t->rows[(NSUInteger)row] : nil;
}

/* --- Life --- */

CRViewPeer _crb_table_create(void *table, BOOL outline) {
    _CRWin32Table *t = [[_CRWin32Table alloc] init];
    t->view = table;
    t->outline = outline;
    t->header = [[_CRWin32Header alloc] init];
    t->header->table = t;
    t->header->fontSize = 12;
    t->header->visible = NO;
    _cr_win32_native_create(t->header, WC_HEADERW, HDS_HORZ | HDS_NOSIZING, 0);
    t->header->parent = t;
    [t->children addObject:t->header]; /* stays the last one: over the rows */
    return (CRViewPeer)CFBridgingRetain(t);
}

void _crb_table_release(CRViewPeer peer, void *table) {
    _CRWin32Table *t = _cr_table(peer);
    if (t && t->view == table) t->view = NULL;
}

BOOL _crb_table_has_list(CRViewPeer peer) {
    return _cr_table(peer) != nil;
}

/* --- Columns and header --- */

void _crb_table_set_columns(CRViewPeer peer, const CRTableColumnLayout *columns, NSUInteger count) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    free(t->columns);
    t->columns = count ? malloc(count * sizeof(*columns)) : NULL;
    for (NSUInteger i = 0; t->columns && i < count; i++) t->columns[i] = columns[i];
    t->columnCount = t->columns ? count : 0;
}

void _crb_table_apply_columns(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    _cr_win32_schedule_layout(t);
    [t redraw];
}

void _crb_table_set_header(CRViewPeer peer, NSArray<NSString *> *titles) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    _CRWin32Header *h = t->header;
    while (h->items > 0) SendMessageW(h->hwnd, HDM_DELETEITEM, (WPARAM)--h->items, 0);
    for (NSString *title in titles) {
        WCHAR *text = _cr_win32_wstring(title);
        HDITEMW item = { 0 };
        item.mask = HDI_TEXT | HDI_FORMAT | HDI_WIDTH;
        item.fmt = HDF_LEFT | HDF_STRING;
        item.pszText = text;
        item.cxy = 10; /* the layout gives it its width */
        SendMessageW(h->hwnd, HDM_INSERTITEMW, (WPARAM)h->items, (LPARAM)&item);
        h->items++;
        free(text);
    }
    BOOL show = titles.count > 0;
    if (h->visible != show) {
        h->visible = show;
        if (!show) ShowWindow(h->hwnd, SW_HIDE);
        /* the rows start below it */
        int at = [t headerHeight];
        for (_CRWin32Row *row in t->rows) {
            row->y = at;
            at += row->height;
        }
    }
    _cr_win32_schedule_layout(t);
}

/* --- Rows --- */

static void _cr_adopt_cell(_CRWin32Row *row, _CRWin32View *cell, NSUInteger column) {
    if (cell->parent) _crb_view_remove_from_parent((__bridge CRViewPeer)cell);
    cell->parent = row;
    [row->children addObject:cell];
    [row->columns addObject:@(column)];
}

static void _cr_row_measure(_CRWin32Row *row) {
    int h = 0;
    for (_CRWin32View *cell in row->children) {
        int natural = _cr_natural(cell, YES);
        if (natural > h) h = natural;
    }
    h += 2 * CR_ROW_PADDING;
    if (h < CR_ROW_MINIMUM) h = CR_ROW_MINIMUM;
    if (h < (int)row->wantedHeight) h = (int)row->wantedHeight;
    row->height = h;
}

void _crb_table_remove_rows(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    for (_CRWin32Row *row in [t->rows copy]) {
        _crb_view_remove_from_parent((__bridge CRViewPeer)row);
        /* the cell views may be shown again, and live longer than the row */
        for (_CRWin32View *cell in [row->children copy]) _crb_view_remove_from_parent((__bridge CRViewPeer)cell);
    }
    [t->rows removeAllObjects];
    [t->selection removeAllIndexes];
    t->cursor = -1;
    _cr_win32_schedule_layout(t);
}

void _crb_table_add_rows(CRViewPeer peer, NSInteger count) {
    _CRWin32Table *t = _cr_table(peer);
    for (NSInteger r = 0; t && r < count && t->view; r++) {
        CRTableRow *model = [[t tableView] _peerRow:r];
        _CRWin32Row *row = [[_CRWin32Row alloc] init];
        row->table = t;
        row->index = r;
        row->outline = t->outline;
        row->indent = model.indent;
        row->group = model.group;
        row->expandable = model.expandable;
        row->expanded = model.expanded;
        row->wantedHeight = model.height;
        for (CRTableCell *cell in model.cells) {
            NSUInteger column = cell.column == (NSUInteger)NSNotFound ? 0 : cell.column;
            CRViewPeer given = cell.view ? [cell.view _peer] : NULL;
            if (given) {
                [row->kept addObject:cell.view];
                _cr_adopt_cell(row, _cr_win32_view(given), column);
            } else {
                CRViewPeer label = _crb_label_create();
                _crb_field_set_text(label, YES, cell.text ?: @"");
                if (cell.font) _crb_control_set_font(label, cell.font);
                _cr_adopt_cell(row, _cr_win32_view(label), column);
                (void)CFBridgingRelease(label); /* the row holds it */
            }
        }
        _cr_row_measure(row);
        _CRWin32Row *last = t->rows.lastObject;
        row->y = last ? last->y + last->height : [t headerHeight];
        row->width = t->width;
        row->parent = t;
        [t->rows addObject:row];
        [t->children insertObject:row atIndex:t->children.count - 1];
    }
    if (t) _cr_win32_schedule_layout(t);
}

NSInteger _crb_table_row_count(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    return t ? (NSInteger)t->rows.count : 0;
}

NSInteger _crb_table_cell_count(CRViewPeer peer, NSInteger row) {
    _CRWin32Row *r = _cr_row(peer, row);
    return r ? (NSInteger)r->children.count : 0;
}

void _crb_table_set_cell_text(CRViewPeer peer, NSInteger row, NSInteger cell, NSString *text, NSFont *font) {
    _CRWin32Row *r = _cr_row(peer, row);
    if (!r || cell < 0 || (NSUInteger)cell >= r->children.count) return;
    _CRWin32View *v = r->children[(NSUInteger)cell];
    CRViewPeer p = (__bridge CRViewPeer)v;
    if (!v->view) { /* a label of the list's own */
        _crb_field_set_text(p, YES, text);
        if (font) _crb_control_set_font(p, font);
    } else if (v->hwnd && !v->editsText) {
        _crb_field_set_text(p, NO, text);
    } else if (v->hwnd && GetFocus() != v->hwnd) {
        _crb_field_set_text(p, NO, text);
    }
}

/* --- Look --- */

void _crb_table_set_striped(CRViewPeer peer, BOOL striped) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    t->striped = striped;
    [t redraw];
}

/* (stub: a source list looks like any other) */
void _crb_table_set_source_list(CRViewPeer peer, BOOL sourceList) {
    (void)peer;
    (void)sourceList;
}

/* --- Selection --- */

void _crb_table_set_allows_multiple(CRViewPeer peer, BOOL multiple) {
    _CRWin32Table *t = _cr_table(peer);
    if (t) t->multiple = multiple;
}

NSInteger _crb_table_selected_row(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    return t && t->selection.count ? (NSInteger)t->selection.firstIndex : -1;
}

NSIndexSet *_crb_table_selected_rows(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    NSIndexSet *selection = t ? t->selection : nil;
    for (NSUInteger i = selection ? selection.firstIndex : (NSUInteger)NSNotFound; i != (NSUInteger)NSNotFound;
         i = [selection indexGreaterThanIndex:i]) {
        [set addIndex:i];
    }
    return set;
}

static void _cr_selection_changed(_CRWin32Table *t) {
    NSTableView *tv = [t tableView]; /* kept while the program is told */
    [t redraw];
    [tv _peerSelectionChanged];
}

void _crb_table_select_rows(CRViewPeer peer, NSIndexSet *rows, BOOL extend) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    if (!extend) [t->selection removeAllIndexes];
    for (NSUInteger i = rows.firstIndex; i != (NSUInteger)NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        if (i >= t->rows.count || t->rows[i]->group) continue;
        if (!t->multiple) [t->selection removeAllIndexes];
        [t->selection addIndex:i];
    }
    _cr_selection_changed(t);
}

void _crb_table_deselect_all(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t || !t->selection.count) return;
    [t->selection removeAllIndexes];
    _cr_selection_changed(t);
}

/* --- Places --- */

void _crb_table_scroll_row_to_visible(CRViewPeer peer, NSInteger row) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    _CRWin32Window *w = _cr_win32_view_window(t);
    if (w) _cr_win32_window_layout_if_needed(w);
    [t scrollRowToVisible:row];
}

NSInteger _crb_table_row_for_view(CRViewPeer peer, CRViewPeer view) {
    _CRWin32Table *t = _cr_table(peer);
    for (_CRWin32View *v = view ? _cr_win32_view(view) : nil; t && v; v = v->parent) {
        if (v->parent == t && [v isKindOfClass:[_CRWin32Row class]]) return ((_CRWin32Row *)v)->index;
    }
    return -1;
}

NSInteger _crb_table_row_at_point(CRViewPeer peer, double x, double y) {
    _CRWin32Table *t = _cr_table(peer);
    return t && x >= 0 && x < t->width ? [t rowAt:y] : -1;
}

NSInteger _crb_table_row_at_list_y(CRViewPeer peer, double y) {
    _CRWin32Table *t = _cr_table(peer);
    return t ? [t rowAt:y + [t headerHeight]] : -1;
}

BOOL _crb_table_locate_point(CRViewPeer peer, double x, double y, NSInteger *row, CGFloat *fraction, BOOL *above) {
    (void)x;
    _CRWin32Table *t = _cr_table(peer);
    if (!t || !_cr_win32_view_window(t)) return NO;
    *row = [t rowAt:y];
    *fraction = 0.5;
    *above = y < [t headerHeight];
    _CRWin32Row *r = _cr_row(peer, *row);
    if (r && r->height > 0) *fraction = (y - r->y) / r->height;
    return YES;
}

BOOL _crb_table_row_frame(CRViewPeer peer, NSInteger row, NSRect *frame) {
    _CRWin32Row *r = _cr_row(peer, row);
    if (!r) return NO;
    *frame = NSMakeRect(0, r->y, r->width, r->height);
    return YES;
}

/* (stubs: there is no drag and drop) */
NSImage *_crb_table_row_picture(CRViewPeer peer, NSInteger row, NSSize size) {
    (void)peer;
    (void)row;
    (void)size;
    return nil;
}

BOOL _crb_table_mark_drop(CRViewPeer peer, NSInteger row, CRTableDrop kind, BOOL show) {
    (void)peer;
    (void)row;
    (void)kind;
    (void)show;
    return NO;
}

/* --- The cell view --- */

CRViewPeer _crb_table_cell_view_create(void) {
    return (CRViewPeer)CFBridgingRetain([[_CRWin32CellView alloc] init]);
}

void _crb_table_cell_view_add(CRViewPeer cell, CRViewPeer child, BOOL isImage, NSSize size) {
    _CRWin32View *v = _cr_win32_view(cell);
    if (![v isKindOfClass:[_CRWin32CellView class]]) return;
    _CRWin32CellView *c = (_CRWin32CellView *)v;
    _CRWin32View *part = _cr_win32_view(child);
    if (part->parent) _crb_view_remove_from_parent(child);
    if (part->view) [c->kept addObject:(__bridge NSView *)part->view];
    part->parent = c;
    [c->children addObject:part];
    [c->imageSizes addObject:[NSValue valueWithSize:isImage ? size : NSMakeSize(-1, -1)]];
    _cr_win32_schedule_layout(c);
}

#endif /* _WIN32 */
