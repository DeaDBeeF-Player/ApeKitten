/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The context menu highlight of a table (as AppKit's): while the context menu of a row is open the row is outlined (2 pt
 * in the selection's colour; the rounded outline of a source list is inset by 10 pt, the other styles have a square one
 * across the row); when the row is one of the selected rows, the selected rows are outlined instead and not filled (a
 * run of adjacent rows has one outline); the selection does not change; the outline is gone when the menu closes.
 * The menu is stood in for by a table subclass which looks at the table inside -_showContextMenu:forEvent: while the
 * menu is "open" (the real menus run a loop of their own until they close, which the table's code waits for the same
 * way; the real popup is tried by the real-app run). Suite "contextmenuoutline" (--suite=contextmenuoutline), also part of the Windows test program.
 */
#ifndef __APPLE__
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "render_view.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import <objc/runtime.h>
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(80);
#else
    for (int i = 0; i < 80; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* (the table's own methods for the highlight) */
@interface NSTableView (CRContextMenuHighlight)
- (void)_beginContextMenuHighlightForRow:(NSInteger)row;
- (void)_endContextMenuHighlight;
- (NSIndexSet *)_contextMenuHighlightRows;
- (void)_showContextMenu:(NSMenu *)menu forEvent:(NSEvent *)event;
@end

@interface CRCtxSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation CRCtxSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)view {
    return 10;
}
- (NSView *)tableView:(NSTableView *)view viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSTextField labelWithString:[NSString stringWithFormat:@"Row %ld", (long)row]];
}
@end

/* --- the stand-in of the menu --- */

static int g_popups;
static NSIndexSet *g_rowsWhileOpen;
static NSIndexSet *g_selectionWhileOpen;
static NSInteger g_clickedWhileOpen;
static CRRender g_renderWhileOpen;

/* A table whose menu is the stand-in: the table asks for the menu to be shown after it has begun the highlight, and
   continues when that returns (a real menu returns when it has closed) */
@interface CRCtxTable : NSTableView
@end

@implementation CRCtxTable
- (void)_showContextMenu:(NSMenu *)menu forEvent:(NSEvent *)event {
    g_popups++;
    g_rowsWhileOpen = [self _contextMenuHighlightRows];
    g_selectionWhileOpen = [self selectedRowIndexes];
    g_clickedWhileOpen = self.clickedRow;
    pump(); /* (the table redraws while the menu is open) */
    if (g_renderWhileOpen.pixels) render_free(g_renderWhileOpen);
    g_renderWhileOpen = render_view(self);
}
@end

static void install_stand_in(void) {
    g_popups = 0;
    g_rowsWhileOpen = nil;
    g_selectionWhileOpen = nil;
    g_clickedWhileOpen = -2;
    g_renderWhileOpen.pixels = NULL;
}

static void remove_stand_in(void) {
    if (g_renderWhileOpen.pixels) render_free(g_renderWhileOpen);
    g_renderWhileOpen.pixels = NULL;
    pump(); /* (the table is redrawn when the menu has closed) */
}

/* --- the table --- */

static NSTableView *make_table(NSWindow *__strong *windowOut, CRCtxSource *source, BOOL sourceList, BOOL withMenu) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 285, 340)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 285, 340)];
    NSTableView *table = [[CRCtxTable alloc] initWithFrame:NSMakeRect(0, 0, 285, 340)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 265;
    [table addTableColumn:column];
    table.headerView = nil;
    if (sourceList) table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    table.allowsMultipleSelection = YES;
    table.rowHeight = 28;
    table.dataSource = source;
    table.delegate = source;
    if (withMenu) {
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        [menu addItemWithTitle:@"Item" action:NULL keyEquivalent:@""];
        table.menu = menu;
    }
    scroll.documentView = table;
    window.contentView = scroll;
    render_make_key(window);
    [window makeFirstResponder:table];
    pump();
    *windowOut = window;
    return table;
}

static NSRect row_pixels(NSTableView *table, NSInteger row) {
    return render_rect_of(table, table, [table rectOfRow:row]);
}

#define PX(render, x, y) render_pixel(render, (int)(x), (int)(y))

/* A right click in the middle of a row (window coordinates, Y up) */
static void right_click_row(NSTableView *table, NSInteger row) {
    NSRect rect = [table rectOfRow:row];
    NSPoint inTable = NSMakePoint(NSMidX(rect), NSMidY(rect));
    NSView *hit = [table hitTest:[table.superview convertPoint:inTable fromView:table]];
    NSPoint inWindow = [table convertPoint:inTable toView:nil];
    _CRViewMouseDown(hit, 3, 1, 0, inWindow);
}

static NSIndexSet *rows(NSUInteger first, NSUInteger count) {
    return [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(first, count)];
}

/* The colours of a table: the background, and the fill of a selected row (the accent) */
typedef struct {
    unsigned background, accent;
} CRCtxColours;

static CRCtxColours colours_of(NSTableView *table) {
    CRCtxColours c;
    NSIndexSet *before = [table selectedRowIndexes];
    [table deselectAll:nil];
    pump();
    CRRender r = render_view(table);
    c.background = PX(r, (NSMidX(row_pixels(table, 0))), NSMidY(row_pixels(table, 0)));
    render_free(r);
    [table selectRowIndexes:rows(9, 1) byExtendingSelection:NO];
    pump();
    r = render_view(table);
    c.accent = PX(r, NSMidX(row_pixels(table, 9)), NSMidY(row_pixels(table, 9)));
    render_free(r);
    [table selectRowIndexes:before byExtendingSelection:NO];
    pump();
    return c;
}

/* The outline of a source list's block of rows first..last: rounded, 10 pt inside of the table, 2 pt wide */
static BOOL has_rounded_outline(CRRender r, NSTableView *table, NSInteger first, NSInteger last, CRCtxColours c) {
    NSRect top = row_pixels(table, first), bottom = row_pixels(table, last);
    int left = (int)top.origin.x + 10, right = (int)NSMaxX(top) - 10 - 1;
    int mid = (left + right) / 2;
    int y0 = (int)top.origin.y, y1 = (int)NSMaxY(bottom) - 1;
    int midY = (y0 + y1) / 2;
    BOOL ok = YES;
    ok = ok && PX(r, mid, y0) == c.accent && PX(r, mid, y0 + 1) == c.accent && PX(r, mid, y0 + 2) == c.background;
    ok = ok && PX(r, mid, y1) == c.accent && PX(r, mid, y1 - 1) == c.accent && PX(r, mid, y1 - 2) == c.background;
    ok = ok && PX(r, left, midY) == c.accent && PX(r, left + 1, midY) == c.accent && PX(r, left + 2, midY) == c.background;
    ok = ok && PX(r, right, midY) == c.accent && PX(r, right - 1, midY) == c.accent && PX(r, right - 2, midY) == c.background;
    ok = ok && PX(r, left, y0) == c.background && PX(r, right, y1) == c.background; /* round corners */
    ok = ok && PX(r, left - 1, midY) == c.background && PX(r, right + 1, midY) == c.background;
    return ok;
}

static BOOL has_no_accent(CRRender r, NSTableView *table, NSInteger first, NSInteger last, CRCtxColours c) {
    NSRect top = row_pixels(table, first), bottom = row_pixels(table, last);
    int left = (int)top.origin.x + 10, right = (int)NSMaxX(top) - 10 - 1;
    for (int y = (int)top.origin.y; y < (int)NSMaxY(bottom); y++) {
        for (int x = left; x <= right; x++) {
            if (PX(r, x, y) == c.accent) return NO;
        }
    }
    return YES;
}

/* --- tests --- */

static void test_an_unselected_row_is_outlined_while_its_menu_is_open_and_the_selection_stays(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *table = make_table(&window, source, YES, YES);
    CRCtxColours c = colours_of(table);
    [table selectRowIndexes:rows(5, 1) byExtendingSelection:NO];
    pump();
    install_stand_in();
    right_click_row(table, 2);
    ASSERT_EQ(g_popups, 1);
    ASSERT_TRUE([g_rowsWhileOpen isEqualToIndexSet:rows(2, 1)]);
    ASSERT_TRUE([g_selectionWhileOpen isEqualToIndexSet:rows(5, 1)]);
    ASSERT_EQ(g_clickedWhileOpen, 2);
    ASSERT_TRUE([[table selectedRowIndexes] isEqualToIndexSet:rows(5, 1)]);
    ASSERT_TRUE(g_renderWhileOpen.pixels != NULL);
    ASSERT_TRUE(has_rounded_outline(g_renderWhileOpen, table, 2, 2, c));
    /* the interior is not filled, and the selected row 5 keeps its fill */
    NSRect r2 = row_pixels(table, 2), r5 = row_pixels(table, 5);
    ASSERT_EQ(PX(g_renderWhileOpen, NSMidX(r2), NSMidY(r2)), c.background);
    ASSERT_EQ(PX(g_renderWhileOpen, NSMidX(r5), NSMidY(r5)), c.accent);
    remove_stand_in();
    /* the menu is closed */
    ASSERT_TRUE([table _contextMenuHighlightRows] == nil);
    CRRender after = render_view(table);
    ASSERT_TRUE(has_no_accent(after, table, 2, 2, c));
    ASSERT_EQ(PX(after, NSMidX(r5), NSMidY(r5)), c.accent);
    render_free(after);
    ASSERT_TRUE([[table selectedRowIndexes] isEqualToIndexSet:rows(5, 1)]);
    ASSERT_EQ(table.clickedRow, -1);
    [window close];
}

static void test_a_selected_row_shows_the_outline_in_place_of_the_fill(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *table = make_table(&window, source, YES, YES);
    CRCtxColours c = colours_of(table);
    [table selectRowIndexes:rows(2, 1) byExtendingSelection:NO];
    pump();
    install_stand_in();
    right_click_row(table, 2);
    ASSERT_TRUE([g_rowsWhileOpen isEqualToIndexSet:rows(2, 1)]);
    ASSERT_TRUE([g_selectionWhileOpen isEqualToIndexSet:rows(2, 1)]);
    ASSERT_TRUE(has_rounded_outline(g_renderWhileOpen, table, 2, 2, c));
    NSRect r2 = row_pixels(table, 2);
    ASSERT_EQ(PX(g_renderWhileOpen, NSMidX(r2), NSMidY(r2)), c.background);
    remove_stand_in();
    CRRender after = render_view(table);
    ASSERT_EQ(PX(after, NSMidX(r2), NSMidY(r2)), c.accent); /* the fill is back */
    render_free(after);
    ASSERT_TRUE([[table selectedRowIndexes] isEqualToIndexSet:rows(2, 1)]);
    [window close];
}

static void test_the_selected_rows_are_outlined_by_run_when_one_of_them_is_clicked(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *table = make_table(&window, source, YES, YES);
    CRCtxColours c = colours_of(table);
    NSMutableIndexSet *selection = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 4)];
    [selection addIndex:7];
    [table selectRowIndexes:selection byExtendingSelection:NO];
    pump();
    install_stand_in();
    right_click_row(table, 3);
    ASSERT_TRUE([g_rowsWhileOpen isEqualToIndexSet:selection]);
    ASSERT_TRUE([g_selectionWhileOpen isEqualToIndexSet:selection]);
    ASSERT_EQ(g_clickedWhileOpen, 3);
    ASSERT_TRUE(has_rounded_outline(g_renderWhileOpen, table, 1, 4, c)); /* one outline for the run */
    ASSERT_TRUE(has_rounded_outline(g_renderWhileOpen, table, 7, 7, c)); /* its own for the single row */
    /* inside of the run: no line between the rows, no fill */
    NSRect r2 = row_pixels(table, 2), r1 = row_pixels(table, 1);
    int x = (int)NSMidX(r2);
    ASSERT_EQ(PX(g_renderWhileOpen, x, NSMaxY(r1) - 1), c.background);
    ASSERT_EQ(PX(g_renderWhileOpen, x, r2.origin.y), c.background);
    ASSERT_EQ(PX(g_renderWhileOpen, NSMidX(r2), NSMidY(r2)), c.background);
    ASSERT_TRUE(has_no_accent(g_renderWhileOpen, table, 5, 6, c));
    remove_stand_in();
    ASSERT_TRUE([[table selectedRowIndexes] isEqualToIndexSet:selection]);
    ASSERT_TRUE([table _contextMenuHighlightRows] == nil);
    [window close];
}

static void test_a_plain_table_has_a_square_outline_across_the_row(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *table = make_table(&window, source, NO, YES);
    CRCtxColours c = colours_of(table);
    install_stand_in();
    right_click_row(table, 4);
    ASSERT_TRUE([g_rowsWhileOpen isEqualToIndexSet:rows(4, 1)]);
    NSRect r = row_pixels(table, 4);
    int left = (int)r.origin.x, right = (int)NSMaxX(r) - 1, y0 = (int)r.origin.y, y1 = (int)NSMaxY(r) - 1;
    int mid = (left + right) / 2;
    CRRender o = g_renderWhileOpen;
    ASSERT_EQ(PX(o, left, y0), c.accent); /* square corners */
    ASSERT_EQ(PX(o, right, y0), c.accent);
    ASSERT_EQ(PX(o, left, y1), c.accent);
    ASSERT_EQ(PX(o, right, y1), c.accent);
    ASSERT_EQ(PX(o, mid, y0 + 1), c.accent);
    ASSERT_EQ(PX(o, mid, y0 + 2), c.background);
    ASSERT_EQ(PX(o, mid, y1 - 1), c.accent);
    ASSERT_EQ(PX(o, mid, y1 - 2), c.background);
    ASSERT_EQ(PX(o, left + 1, (y0 + y1) / 2), c.accent);
    ASSERT_EQ(PX(o, left + 2, (y0 + y1) / 2), c.background);
    ASSERT_EQ(PX(o, mid, y0 - 1), c.background);
    remove_stand_in();
    [window close];
}

static void test_the_outline_has_the_same_colour_when_the_table_is_not_active(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *table = make_table(&window, source, YES, YES);
    CRCtxColours c = colours_of(table); /* (the accent of the active table) */
    [window makeFirstResponder:nil];
    pump();
    install_stand_in();
    right_click_row(table, 6);
    ASSERT_TRUE([g_rowsWhileOpen isEqualToIndexSet:rows(6, 1)]);
    ASSERT_TRUE(has_rounded_outline(g_renderWhileOpen, table, 6, 6, c));
    remove_stand_in();
    [window close];
}

static void test_no_menu_no_outline_and_a_click_outside_of_the_rows_has_none(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *noMenu = make_table(&window, source, YES, NO);
    install_stand_in();
    right_click_row(noMenu, 2);
    ASSERT_EQ(g_popups, 0);
    ASSERT_TRUE([noMenu _contextMenuHighlightRows] == nil);
    ASSERT_EQ(noMenu.clickedRow, -1);
    remove_stand_in();
    [window close];

    NSWindow *window2;
    NSTableView *table = make_table(&window2, source, YES, YES);
    install_stand_in();
    NSRect rect = [table rectOfRow:9];
    NSPoint below = [table convertPoint:NSMakePoint(NSMidX(rect), NSMaxY(rect) + 20) toView:nil];
    _CRViewMouseDown(table, 3, 1, 0, below); /* (the rows end at the 10th, the table is taller) */
    ASSERT_EQ(g_popups, 1);
    ASSERT_TRUE(g_rowsWhileOpen == nil);
    ASSERT_EQ(g_clickedWhileOpen, -1);
    remove_stand_in();
    [window2 close];
}

static void test_the_highlight_can_be_begun_and_ended_directly(void) {
    CRCtxSource *source = [[CRCtxSource alloc] init];
    NSWindow *window;
    NSTableView *table = make_table(&window, source, YES, YES);
    CRCtxColours c = colours_of(table);
    [table _beginContextMenuHighlightForRow:3];
    [table _beginContextMenuHighlightForRow:3]; /* (again: no change) */
    ASSERT_TRUE([[table _contextMenuHighlightRows] isEqualToIndexSet:rows(3, 1)]);
    pump();
    CRRender r = render_view(table);
    ASSERT_TRUE(has_rounded_outline(r, table, 3, 3, c));
    render_free(r);
    [table _beginContextMenuHighlightForRow:8]; /* moves */
    pump();
    r = render_view(table);
    ASSERT_TRUE(has_rounded_outline(r, table, 8, 8, c));
    ASSERT_TRUE(has_no_accent(r, table, 3, 3, c));
    render_free(r);
    [table _beginContextMenuHighlightForRow:-1]; /* no row: none */
    ASSERT_TRUE([table _contextMenuHighlightRows] == nil);
    [table _beginContextMenuHighlightForRow:99];
    ASSERT_TRUE([table _contextMenuHighlightRows] == nil);
    [table _beginContextMenuHighlightForRow:2];
    [table _endContextMenuHighlight];
    [table _endContextMenuHighlight]; /* (again: no change) */
    ASSERT_TRUE([table _contextMenuHighlightRows] == nil);
    pump();
    r = render_view(table);
    ASSERT_TRUE(has_no_accent(r, table, 2, 2, c));
    render_free(r);
    ASSERT_EQ([[table selectedRowIndexes] count], 0);
    [window close];
}

#endif

void run_context_menu_outline_tests(void) {
    [NSApplication sharedApplication];
#ifndef __APPLE__
    RUN_TEST(test_an_unselected_row_is_outlined_while_its_menu_is_open_and_the_selection_stays);
    RUN_TEST(test_a_selected_row_shows_the_outline_in_place_of_the_fill);
    RUN_TEST(test_the_selected_rows_are_outlined_by_run_when_one_of_them_is_clicked);
    RUN_TEST(test_a_plain_table_has_a_square_outline_across_the_row);
    RUN_TEST(test_the_outline_has_the_same_colour_when_the_table_is_not_active);
    RUN_TEST(test_no_menu_no_outline_and_a_click_outside_of_the_rows_has_none);
    RUN_TEST(test_the_highlight_can_be_begun_and_ended_directly);
#endif
}
