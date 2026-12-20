/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The list of a table or an outline on Windows (backend/_crb_table.h). The rows are windowless peers of the view tree,
 * so that cell views are what they are anywhere else; the header is the system's header control, which stays at the top
 * of a scroll view. Cells are edited in place (CRTextField.m). Rows are dragged and dropped on by the shared code
 * (NSTableView.m), which the peer tells of the pointer and which has it show where a drop would go. A source list (the
 * list of a sidebar) has the window's background, a rounded selection, chevrons and small grey section titles.
 */
#ifdef _WIN32

#import "_cr_win32_control.h"
#import "../_CRTables.h"
#import "../_CRViewLayout.h"
#import "../backend/_crb_container.h"
#import "../backend/_crb_control.h"
#import "../backend/_crb_image.h"
#import "../backend/_crb_table.h"
#import "../backend/_crb_theme.h"
#include <math.h>
#include <stdlib.h>

#define CR_HEADER_HEIGHT 28 /* as AppKit's */
/* The selection of a source list: its distance from the sides and its corners, as measured on macOS */
#define CR_SIDEBAR_INSET 10.0
#define CR_SIDEBAR_RADIUS 8.0

static void _cr_add_rounded_rect(CGContextRef c, CGRect r, CGFloat radius) {
    CGFloat left = r.origin.x, top = r.origin.y, right = left + r.size.width, bottom = top + r.size.height;
    radius = MIN(radius, MIN(r.size.width, r.size.height) / 2);
    CGContextBeginPath(c);
    CGContextAddArc(c, right - radius, top + radius, radius, -M_PI / 2, 0, 0);
    CGContextAddArc(c, right - radius, bottom - radius, radius, 0, M_PI / 2, 0);
    CGContextAddArc(c, left + radius, bottom - radius, radius, M_PI / 2, M_PI, 0);
    CGContextAddArc(c, left + radius, top + radius, radius, M_PI, M_PI * 3 / 2, 0);
    CGContextClosePath(c);
}

/* The scroll view's peer (CRContainer.m) is found by this */
@protocol _CRWin32Scrolling
- (void)scrollToX:(double)ox y:(double)oy;
@end

/* --- Rows: each shows its row view, which places the cells --- */

@class _CRWin32Table;

/* The table, or something in it, has the focus of the active window */
static BOOL _cr_table_has_focus(_CRWin32View *table) {
    _CRWin32Window *w = _cr_win32_view_window(table);
    if (!w || !w->active) return NO;
    for (_CRWin32View *v = w->focus; v; v = v->parent) {
        if (v == table) return YES;
    }
    return NO;
}

@interface _CRWin32Row : _CRWin32View {
@public
    __unsafe_unretained _CRWin32Table *table;
    NSInteger index;
    NSView *kept; /* the row view */
    CGFloat indent;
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
    CRTableGeometry geometry;
    NSMutableIndexSet *selection;
    BOOL multiple, striped, outline, sourceList;
    NSInteger cursor; /* the row the keys move from */
    /* a press on a row of a selection of several, which selects that row alone when it is let go without a drag */
    NSInteger deferredRow;
    BOOL pressedRow;    /* a press which may become a drag of rows */
    CRTableDrop dropKind; /* the mark of a drop, and its row */
    NSInteger dropRow;
}
- (int)headerHeight;
- (void)placeRows;
@end

@implementation _CRWin32Row

- (int)arrowLeft {
    return (int)indent;
}

- (void)layoutNativeChildren {
    for (_CRWin32View *child in children) {
        child->x = 0;
        child->y = 0;
        child->width = width;
        child->height = height;
    }
}

/* As in AppKit: the selection of the table which has the focus (or whose cell has it), in the key window, is in the
   accent colour with the selection's text colour; any other is grey with the usual text */
- (BOOL)onEmphasizedSelection {
    if (!table || ![table->selection containsIndex:(NSUInteger)index]) return NO;
    return _cr_table_has_focus(table);
}

/* The section title of a source list: its text is small, bold and grey */
- (BOOL)onSourceListHeading {
    return group && table && table->sourceList;
}

- (void)paintInContext:(CGContextRef)c {
    const CRTheme *theme = _crb_theme();
    CRThemeRGB accent = theme->accentBackground, fg = theme->viewForeground;
    BOOL sidebar = table && table->sourceList;
    if ([table->selection containsIndex:(NSUInteger)index]) {
        if ([self onEmphasizedSelection]) CGContextSetRGBFillColor(c, accent.r, accent.g, accent.b, 1.0);
        else CGContextSetRGBFillColor(c, fg.r, fg.g, fg.b, 0.12);
        if (sidebar) {
            _cr_add_rounded_rect(c, CGRectMake(CR_SIDEBAR_INSET, 0, width - 2 * CR_SIDEBAR_INSET, height),
                                 CR_SIDEBAR_RADIUS);
            CGContextFillPath(c);
        } else {
            CGContextFillRect(c, CGRectMake(0, 0, width, height));
        }
    } else if (!sidebar && table->striped && (index & 1)) {
        CGContextSetRGBFillColor(c, fg.r, fg.g, fg.b, 0.04);
        CGContextFillRect(c, CGRectMake(0, 0, width, height));
    }
    if (outline && expandable && !group && sidebar) {
        /* a chevron, pointing right or down */
        CGFloat left = [self arrowLeft], middle = height / 2.0;
        CRThemeRGB arrow = [self onEmphasizedSelection] ? theme->accentForeground : fg;
        CGContextSetRGBStrokeColor(c, arrow.r, arrow.g, arrow.b, [self onEmphasizedSelection] ? 1.0 : 0.6);
        CGContextSetLineWidth(c, 1.5);
        CGContextBeginPath(c);
        if (expanded) {
            CGContextMoveToPoint(c, left, middle - 2);
            CGContextAddLineToPoint(c, left + 4, middle + 2);
            CGContextAddLineToPoint(c, left + 8, middle - 2);
        } else {
            CGContextMoveToPoint(c, left + 2, middle - 4);
            CGContextAddLineToPoint(c, left + 6, middle);
            CGContextAddLineToPoint(c, left + 2, middle + 4);
        }
        CGContextStrokePath(c);
    } else if (outline && expandable && !group) {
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

/* The items lie over the columns, in pixels of the window. One ends where AppKit draws its line: half the space
   between columns before the next one's cells; the first begins at the edge and the last ends there. */
- (void)syncNativeAtScale:(double)scale x:(int)px y:(int)py shown:(BOOL)shown {
    [super syncNativeAtScale:scale x:px y:py shown:shown];
    int last = -1;
    for (int i = 0; table && i < items && (NSUInteger)i < table->columnCount; i++) {
        if (!table->columns[i].hidden) last = i;
    }
    double left = 0;
    for (int i = 0; hwnd && table && i < items && (NSUInteger)i < table->columnCount; i++) {
        CRTableColumnLayout column = table->columns[i];
        double right = left;
        if (i == last) right = width;
        else if (!column.hidden) {
            right = column.x + column.width + table->geometry.spacing - floor(table->geometry.spacing / 2);
        }
        HDITEMW item = { 0 };
        item.mask = HDI_WIDTH;
        item.cxy = (int)(right * scale + 0.5) - (int)(left * scale + 0.5);
        SendMessageW(hwnd, HDM_SETITEMW, (WPARAM)i, (LPARAM)&item);
        left = right;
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
        deferredRow = -1;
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
    return header->visible ? CR_HEADER_HEIGHT : 0;
}

- (void)placeRows {
    int at = [self headerHeight] + (int)geometry.top;
    for (_CRWin32Row *row in rows) {
        row->y = at;
        at += row->height;
    }
}

- (void)measureVertical:(BOOL)vertical forSize:(int)forSize minimum:(int *)minimum natural:(int *)natural {
    (void)forSize;
    int size = 0;
    if (vertical) {
        _CRWin32Row *last = rows.lastObject;
        size = last ? last->y + last->height + (int)geometry.bottom : [self headerHeight];
    } else {
        size = (int)geometry.requestWidth;
    }
    *minimum = *natural = size;
}

- (void)layoutNativeChildren {
    if (view) _CRViewLayoutAllocate((__bridge NSView *)view, (__bridge CRViewPeer)self, width, height);
    for (_CRWin32Row *row in rows) row->width = width;
    header->width = width;
    header->height = [self headerHeight];
    [self contentScrolled];
    /* in a scroll view what can be seen is the clip, the table may be wider and scroll sideways */
    [[self tableView] _peerVisibleWidthChanged:scrolledContent && parent ? parent->width : width];
}

- (void)contentScrolled {
    header->y = scrolledContent && y < 0 ? -y : 0;
}

- (BOOL)isTabStop {
    return view && rows.count > 0;
}

- (void)paintInContext:(CGContextRef)c {
    CRThemeRGB bg = sourceList ? _crb_theme()->windowBackground : _crb_theme()->viewBackground;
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
    /* the first and the last row take the table's margin with them, as AppKit does */
    if (index == 0) top = 0;
    if ((NSUInteger)index == rows.count - 1) bottom += (int)geometry.bottom;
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
        /* (the delegate has its say on this selection too) */
        [tv _peerApplyClickSelection:[tv _peerSelectionForClickOnRow:index modifiers:0]];
    }
}

- (void)pointerPressed:(unsigned)button clicks:(int)clicks modifiers:(NSEventModifierFlags)flags x:(double)px
                     y:(double)py {
    NSTableView *tv = [self tableView];
    deferredRow = -1;
    pressedRow = NO;
    if (!tv || (button != CRButtonPrimary && button != CRButtonSecondary)) return;
    if (tv.window.firstResponder != tv && !tv.refusesFirstResponder) [tv.window makeFirstResponder:tv];
    NSInteger index = [self rowAt:py];
    if (index < 0) return;
    _CRWin32Row *row = rows[(NSUInteger)index];
    BOOL wasSelected = _cr_win32_table_only_selected(row);
    if (outline && row->expandable && !row->group && button == CRButtonPrimary && px >= [row arrowLeft] - 4 &&
        px < [row arrowLeft] + CR_TABLE_ARROW_WIDTH + 2) {
        [tv _peerDisclosureClickedForRow:index];
        return;
    }
    BOOL unmodified = !(flags & (NSEventModifierFlagShift | NSEventModifierFlagControl));
    pressedRow = button == CRButtonPrimary;
    /* as AppKit: pressing on one of several selected rows leaves them selected, so that they can all be dragged */
    if (pressedRow && unmodified && clicks == 1 && selection.count > 1 && [selection containsIndex:(NSUInteger)index] &&
        [tv _dndHasWriters]) {
        deferredRow = index;
        cursor = index;
    } else {
        [self selectByUserRow:index modifiers:flags secondary:button == CRButtonSecondary];
    }
    if (pressedRow) [tv _dndPressedAtY:py - [self headerHeight]];
    if (button != CRButtonPrimary || (NSUInteger)index >= rows.count) return;
    /* (the program may have reloaded while it was told of the selection) */
    row = rows[(NSUInteger)index];
    _CRWin32Window *w = _cr_win32_view_window(self);
    _CRWin32View *hit = _cr_win32_view_at(row, px, py);
    if (w && unmodified && _cr_win32_cell_click(w, hit, clicks, wasSelected)) return;
    if (clicks == 2) [tv _peerRowActivated];
}

- (void)pointerDraggedByX:(double)dx y:(double)dy {
    if (pressedRow) [[self tableView] _dndMovedByX:dx y:dy];
}

- (void)pointerReleased {
    NSInteger index = deferredRow;
    deferredRow = -1;
    pressedRow = NO;
    if (index < 0 || (NSUInteger)index >= rows.count) return;
    NSTableView *tv = [self tableView];
    [tv _peerApplyClickSelection:[tv _peerSelectionForClickOnRow:index modifiers:0]];
}

/* The mark of a drop: a frame around the row (or the table), or a line between two rows */
- (void)paintOverChildrenInContext:(CGContextRef)c {
    if (dropKind == CRTableDropNone) return;
    CRThemeRGB accent = _crb_theme()->accentBackground;
    CGContextSetRGBFillColor(c, accent.r, accent.g, accent.b, 1.0);
    CGRect frame = CGRectMake(0, [self headerHeight], width, height - [self headerHeight]);
    if (dropKind != CRTableDropWholeTable) {
        if (dropRow < 0 || (NSUInteger)dropRow >= rows.count) return;
        _CRWin32Row *row = rows[(NSUInteger)dropRow];
        frame = CGRectMake(0, row->y, width, row->height);
    }
    if (dropKind == CRTableDropAboveRow || dropKind == CRTableDropBelowRow) {
        CGFloat at = dropKind == CRTableDropAboveRow ? frame.origin.y : frame.origin.y + frame.size.height;
        /* (all of the line inside the table, also above the first row) */
        at = MAX(1, MIN(at, height - 1));
        CGContextFillRect(c, CGRectMake(0, at - 1, width, 2));
        return;
    }
    CGContextFillRect(c, CGRectMake(frame.origin.x, frame.origin.y, frame.size.width, 2));
    CGContextFillRect(c, CGRectMake(frame.origin.x, frame.origin.y + frame.size.height - 2, frame.size.width, 2));
    CGContextFillRect(c, CGRectMake(frame.origin.x, frame.origin.y, 2, frame.size.height));
    CGContextFillRect(c, CGRectMake(frame.origin.x + frame.size.width - 2, frame.origin.y, 2, frame.size.height));
}

- (BOOL)keyUnused:(CRKey)key modifiers:(NSEventModifierFlags)flags {
    NSTableView *tv = [self tableView];
    NSInteger count = (NSInteger)rows.count;
    if (!tv || !count) return NO;
    if (key == CRKeyReturn || key == CRKeyKeypadEnter) {
        /* as AppKit: the selected row is edited if it has a cell for that */
        NSInteger selected = selection.count ? (NSInteger)selection.firstIndex : -1;
        if (selected < 0 || selected >= count || flags & (NSEventModifierFlagShift | NSEventModifierFlagControl) ||
            !_cr_win32_cell_edit_row(rows[(NSUInteger)selected])) {
            [tv _peerRowActivated];
        }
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

/* --- For the cells which are edited (CRTextField.m) --- */

_CRWin32View *_cr_win32_table_row_of(_CRWin32View *v, _CRWin32View **table) {
    for (; v; v = v->parent) {
        if ([v isKindOfClass:[_CRWin32Row class]] && ((_CRWin32Row *)v)->table) {
            if (table) *table = ((_CRWin32Row *)v)->table;
            return v;
        }
    }
    return nil;
}

_CRWin32View *_cr_win32_table_row(_CRWin32View *table, NSInteger index) {
    _CRWin32Table *t = (_CRWin32Table *)table;
    return index >= 0 && (NSUInteger)index < t->rows.count ? t->rows[(NSUInteger)index] : nil;
}

NSInteger _cr_win32_table_row_index(_CRWin32View *row) {
    return ((_CRWin32Row *)row)->index;
}

BOOL _cr_win32_table_only_selected(_CRWin32View *row) {
    _CRWin32Row *r = (_CRWin32Row *)row;
    return r && r->table && r->table->selection.count == 1 && [r->table->selection containsIndex:(NSUInteger)r->index];
}

void _cr_win32_table_scroll_to(_CRWin32View *row) {
    _CRWin32Row *r = (_CRWin32Row *)row;
    if (r) [r->table scrollRowToVisible:r->index];
}

/* --- The background styles of the cells --- */

/* (as -onEmphasizedSelection says, for every row) */
static void _cr_table_update_styles(_CRWin32Table *t) {
    BOOL emphasized = _cr_table_has_focus(t);
    for (_CRWin32Row *row in [t->rows copy]) {
        [(NSTableRowView *)row->kept _crSetSelected:[t->selection containsIndex:(NSUInteger)row->index]
                                         emphasized:emphasized];
    }
}

void _cr_win32_tables_update_styles(_CRWin32View *root) {
    if ([root isKindOfClass:[_CRWin32Table class]]) _cr_table_update_styles((_CRWin32Table *)root);
    for (_CRWin32View *child in [root->children copy]) _cr_win32_tables_update_styles(child);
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

void _crb_table_set_columns(CRViewPeer peer, const CRTableColumnLayout *columns, NSUInteger count,
                            CRTableGeometry geometry) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    free(t->columns);
    t->columns = count ? malloc(count * sizeof(*columns)) : NULL;
    for (NSUInteger i = 0; t->columns && i < count; i++) t->columns[i] = columns[i];
    t->columnCount = t->columns ? count : 0;
    t->geometry = geometry;
}

void _crb_table_apply_columns(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    [t placeRows];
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
        [t placeRows]; /* they start below it */
    }
    _cr_win32_schedule_layout(t);
}

/* --- Rows --- */

void _crb_table_remove_rows(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    for (_CRWin32Row *row in [t->rows copy]) {
        _crb_view_remove_from_parent((__bridge CRViewPeer)row);
        /* the row view goes with the row view object, not with this one */
        for (_CRWin32View *view in [row->children copy]) _crb_view_remove_from_parent((__bridge CRViewPeer)view);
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
        row->height = (int)model.height;
        row->kept = model.view;
        CRViewPeer view = [model.view _peer];
        if (view) {
            _CRWin32View *v = _cr_win32_view(view);
            if (v->parent) _crb_view_remove_from_parent(view);
            v->parent = row;
            [row->children addObject:v];
        }
        _CRWin32Row *last = t->rows.lastObject;
        row->y = last ? last->y + last->height : [t headerHeight] + (int)t->geometry.top;
        row->width = t->width;
        row->parent = t;
        [t->rows addObject:row];
        [t->children insertObject:row atIndex:t->children.count - 1];
    }
    if (t) {
        _cr_table_update_styles(t);
        _cr_win32_schedule_layout(t);
    }
}

NSInteger _crb_table_row_count(CRViewPeer peer) {
    _CRWin32Table *t = _cr_table(peer);
    return t ? (NSInteger)t->rows.count : 0;
}

void _crb_table_set_row_height(CRViewPeer peer, NSInteger row, CGFloat height) {
    _CRWin32Table *t = _cr_table(peer);
    _CRWin32Row *r = _cr_row(peer, row);
    if (!r || r->height == (int)height) return;
    r->height = (int)height;
    [t placeRows];
    _cr_win32_schedule_layout(t);
}

/* --- The text of a cell of a table without views --- */

CRViewPeer _crb_table_text_create(void) {
    return _crb_label_create();
}

void _crb_table_text_set(CRViewPeer peer, NSString *text, NSFont *font) {
    if (!peer) return;
    _crb_field_set_text(peer, YES, text);
    if (font) _crb_control_set_font(peer, font);
}

/* --- Look --- */

void _crb_table_set_striped(CRViewPeer peer, BOOL striped) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    t->striped = striped;
    [t redraw];
}

void _crb_table_set_source_list(CRViewPeer peer, BOOL sourceList) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t) return;
    t->sourceList = sourceList;
    [t redraw];
}

/* The rows paint the selection as the window's focus says (-onEmphasizedSelection) */
void _crb_table_set_emphasized(CRViewPeer peer, BOOL emphasized) {
    (void)emphasized;
    [_cr_table(peer) redraw];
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
    _cr_table_update_styles(t);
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

NSImage *_crb_table_row_picture(CRViewPeer peer, NSInteger row, NSSize size) {
    _CRWin32Table *t = _cr_table(peer);
    _CRWin32Row *r = _cr_row(peer, row);
    _CRWin32Window *w = t ? _cr_win32_view_window(t) : nil;
    if (!r || !w || size.width < 1 || size.height < 1) return nil;
    double scale = _cr_win32_window_scale(w);
    CGContextRef canvas = CGBitmapContextCreateARGB32((size_t)(size.width * scale + 0.5),
                                                      (size_t)(size.height * scale + 0.5));
    CGImageRef image = canvas ? CGBitmapContextCreateImage(canvas) : NULL;
    if (canvas) CGContextRelease(canvas);
    CGContextRef c = image ? _crb_image_context(image) : NULL;
    if (!c) {
        if (image) CGImageRelease(image);
        return nil;
    }
    CRThemeRGB bg = t->sourceList ? _crb_theme()->windowBackground : _crb_theme()->viewBackground;
    CGContextScaleCTM(c, scale, scale);
    CGContextSetRGBFillColor(c, bg.r, bg.g, bg.b, 1.0);
    CGContextFillRect(c, CGRectMake(0, 0, size.width, size.height));
    CGContextTranslateCTM(c, -r->x, -r->y);
    _cr_win32_view_paint(r, c, NSMakeRect(r->x, r->y, size.width, size.height));
    CGContextRelease(c);
    NSImage *picture = [[NSImage alloc] initWithCGImage:image size:size];
    CGImageRelease(image);
    return picture;
}

BOOL _crb_table_mark_drop(CRViewPeer peer, NSInteger row, CRTableDrop kind, BOOL show) {
    _CRWin32Table *t = _cr_table(peer);
    if (!t || (show && kind != CRTableDropWholeTable && !_cr_row(peer, row))) return NO;
    t->dropKind = show ? kind : CRTableDropNone;
    t->dropRow = row;
    [t redraw];
    return YES;
}

#endif /* _WIN32 */
