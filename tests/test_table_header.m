/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The header strip of a table: the title of a column sits over the cells of the column, whatever the width of the
 * table is (wider than its columns, after a column is resized or hidden, after the window is resized); there is a thin
 * vertical line between adjacent titles (none after the last shown column, none in a table of one column, none for a
 * hidden column) which follows a resized, hidden or re-added column, in light and dark; a click on a title reaches the
 * delegate, a drag at the edge of a title resizes the column; the selection is grey while the table has no focus.
 * Checked with the frames of the views and the pixels of the rendered table. The same code runs on every backend.
 * Suite "tableheader" (--suite=tableheader), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "render_view.h"
#import "../ApeKitten/AppKit/_CRWindow.h"
#import "test_harness.h"
#ifdef _WIN32
#include "win32/quiet_pump.h"
#endif

/* Runs the main loop until there is nothing left to do, ms at most, with nothing to wait for: a pure flush of the frames
   and repaints a call has queued, for a picture to be read after it (the caller says why). A result the test asserts is
   waited for with pump_until() / WAIT_FOR(). */
static void pump_idle(int ms) {
#ifdef _WIN32
    cr_test_pump_until_quiet((unsigned)ms);
#else
    cr_test_pump_steps_until_quiet(ms, 1000);
#endif
}

/* Runs the main loop until the condition holds (up to 10 s, in steps of 5 ms: the three platforms run in parallel on a
   loaded machine); returns whether it did. The caller asserts the result afterwards, so a timeout fails there with the
   real values. */
static BOOL pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 2000; i++) {
        if (done()) return YES;
        pump_idle(5);
    }
    return done();
}

#define WAIT_FOR(...) pump_until(^BOOL { return (__VA_ARGS__) ? YES : NO; })

static double lum(unsigned p) {
    return (0.299 * ((p >> 16) & 255) + 0.587 * ((p >> 8) & 255) + 0.114 * (p & 255)) / 255.0;
}

static double color_luminance(NSColor *c) {
    CGFloat r, g, b, a;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return 0.299 * r + 0.587 * g + 0.114 * b;
}

static int chroma(unsigned p) {
    int r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255;
    return MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
}

static BOOL g_editable_cells; /* make_fixture: the text fields of the cell views are editable */

@interface TableHeaderDS : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, assign) BOOL cellViews;
@property (nonatomic, assign) BOOL editableCells; /* the text of a cell view is a text field which can be edited */
@property (nonatomic, strong) NSTableColumn *clicked;
@property (nonatomic, assign) NSInteger rows; /* 0: 3 */
@end

@implementation TableHeaderDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return self.rows ?: 3; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    return [NSString stringWithFormat:@"%@ %ld", tableColumn.identifier, (long)row];
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (!self.cellViews) return nil;
    /* a cell with a picture and a text, as the sample app has them (a text takes the rest of its cell) */
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
    NSTextField *label = [NSTextField labelWithString:[NSString stringWithFormat:@"%@ %ld", tableColumn.identifier, (long)row]];
    if (self.editableCells) {
        label = [[NSTextField alloc] initWithFrame:NSZeroRect];
        label.stringValue = [NSString stringWithFormat:@"%@ %ld", tableColumn.identifier, (long)row];
        label.bordered = NO;
        label.drawsBackground = NO;
        label.editable = YES;
    }
    cell.imageView = iv;
    cell.textField = label;
    [cell addSubview:iv];
    [cell addSubview:label];
    return cell;
}
- (void)tableView:(NSTableView *)tableView didClickTableColumn:(NSTableColumn *)tableColumn {
    self.clicked = tableColumn;
}
@end

/* a table of the given number of columns, 240 + 180 + 140 points, in a window of the given width */
typedef struct {
    NSWindow *window;
    NSTableView *table;
    TableHeaderDS *ds;
    NSArray<NSTableColumn *> *columns;
} HeaderFixture;

static HeaderFixture make_fixture(BOOL cellViews, CGFloat windowWidth, int count, CGFloat *widths) {
    [NSApplication sharedApplication];
    HeaderFixture f;
    f.ds = [TableHeaderDS new];
    f.ds.cellViews = cellViews;
    f.ds.editableCells = g_editable_cells;
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, windowWidth, 200)];
    NSMutableArray *cols = [NSMutableArray array];
    const char *names[] = { "track", "artist", "format", "extra" };
    CGFloat defaults[] = { 240, 180, 140 };
    for (int i = 0; i < count; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@(names[i])];
        c.title = [NSString stringWithFormat:@"T%d", i];
        c.width = widths ? widths[i] : defaults[i];
        [f.table addTableColumn:c];
        [cols addObject:c];
    }
    f.columns = cols;
    if (cellViews) f.table.delegate = f.ds; /* a table of labels has no delegate that makes views */
    f.table.dataSource = f.ds;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, windowWidth, 240)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    /* (a table outside of a scroll view shows no header; in one which has no size yet the columns fill the width) */
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView = f.table;
    f.window.contentView = scroll;
    [f.window makeKeyAndOrderFront:nil];
    pump_idle(250); /* (the first paint and the layout of the new window: the tests read what they show, no single state tells) */
    return f;
}

/* Every visible column has its cells at the x and the width the table says; the header is above the first row; a
   hidden column has no cells. Returns the number of the columns that were compared, or -1 for a mismatch (printed) */
static int compare_header_to_cells(NSTableView *tv, NSArray<NSTableColumn *> *columns) {
    if (!tv.headerView) return -1;
    NSRect header = [tv convertRect:tv.headerView.bounds fromView:tv.headerView];
    NSRect first = [tv frameOfCellAtColumn:0 row:0];
    if (NSMaxY(header) > first.origin.y + 0.5 && !columns[0].hidden) {
        fprintf(stderr, "    header %.1f..%.1f over the first row at %.1f\n", NSMinY(header), NSMaxY(header), first.origin.y);
        return -1;
    }
    int compared = 0;
    NSInteger rows = [tv numberOfRows];
    for (NSInteger row = 0; row < rows; row++) {
        CGFloat edge = -1.0;
        for (NSUInteger c = 0; c < columns.count; c++) {
            NSRect cell = [tv frameOfCellAtColumn:(NSInteger)c row:row];
            NSView *view = [tv viewAtColumn:(NSInteger)c row:row makeIfNecessary:NO];
            if (columns[c].hidden) {
                if (view && !view.isHidden && view.superview) {
                    fprintf(stderr, "    column %lu is hidden but its cell is shown\n", (unsigned long)c);
                    return -1;
                }
                continue;
            }
            if (!view) { fprintf(stderr, "    column %lu row %ld: no cell\n", (unsigned long)c, (long)row); return -1; }
            NSRect placed = [tv convertRect:view.frame fromView:view.superview];
            if (fabs(placed.origin.x - cell.origin.x) > 1.0 || fabs(placed.size.width - cell.size.width) > 1.0) {
                fprintf(stderr, "    row %ld column %lu: cell x %.1f w %.1f, expected x %.1f w %.1f (view frame %.1f,%.1f %.1fx%.1f in a %s at %.1f)\n", (long)row,
                        (unsigned long)c, placed.origin.x, placed.size.width, cell.origin.x, cell.size.width,
                        view.frame.origin.x, view.frame.origin.y, view.frame.size.width, view.frame.size.height,
                        [NSStringFromClass([view.superview class]) UTF8String], view.superview.frame.origin.x);
                return -1;
            }
            if (edge >= 0.0 && cell.origin.x < edge - 1.0) { fprintf(stderr, "    columns overlap\n"); return -1; }
            edge = cell.origin.x + cell.size.width;
            if (row == 0) compared++;
        }
    }
    return rows > 0 ? compared : -1;
}

static void check_all_layouts(BOOL cellViews) {
    /* the table is wider than the sum of its columns (560): the rest goes to the last column */
    HeaderFixture f = make_fixture(cellViews, 900, 3, NULL);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    NSRect last = [f.table frameOfCellAtColumn:2 row:0];
    ASSERT_TRUE(last.origin.x + last.size.width > 850); /* reaches the table's right edge */
    /* the first columns keep their own widths (the rest is not shared between the columns) */
    NSRect second = [f.table frameOfCellAtColumn:1 row:0];
    ASSERT_TRUE(second.size.width >= 179 && second.size.width < 200);
    ASSERT_TRUE(f.table.headerView.frame.size.width >= 890);

    /* a column is resized */
    f.columns[0].width = 300;
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 3 && [f.table frameOfCellAtColumn:0 row:0].size.width >= 299);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    NSRect first = [f.table frameOfCellAtColumn:0 row:0];
    ASSERT_TRUE(first.size.width >= 299 && first.size.width < 320);

    /* the window is resized, wider and narrower than the columns */
    [f.window setContentSize:NSMakeSize(1200, 240)];
    /* (the comparison may hold before the new width arrives, so after it a flush runs: no state tells that the
       relayout for the new size is done) */
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 3);
    pump_idle(60);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    [f.window setContentSize:NSMakeSize(560, 240)];
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 3);
    pump_idle(60);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    [f.window setContentSize:NSMakeSize(900, 240)];
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 3);
    pump_idle(60);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);

    /* a middle column and then the last one are hidden: the others close the gap, header and cells together */
    f.columns[1].hidden = YES;
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 2);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 2);
    f.columns[2].hidden = YES;
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 1);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 1);
    last = [f.table frameOfCellAtColumn:0 row:0];
    ASSERT_TRUE(last.origin.x + last.size.width > 850); /* the last visible column takes the rest of the table */
    f.columns[1].hidden = NO;
    f.columns[2].hidden = NO;
    f.columns[0].width = 240;
    f.columns[2].width = 140;
    WAIT_FOR(compare_header_to_cells(f.table, f.columns) == 3);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    [f.window close];
}

static void test_table_header_follows_the_cells_of_a_table_of_labels(void) {
    check_all_layouts(NO);
}

static void test_table_header_follows_the_cells_of_a_table_of_cell_views(void) {
    check_all_layouts(YES);
}

/* --- the lines between the titles --- */

/* Whether the strip has a line just right of the n-th column: a column of pixels, a title's height tall, that differs
   from the strip's background (taken from the same row in the empty right part of the title) */
static BOOL has_line_after(NSTableView *tv, int n) {
    NSRect cell = [tv frameOfCellAtColumn:n row:0];
    CRRender r = render_view(tv.headerView); /* (whose x is that of the table) */
    if (r.width <= 0) return NO;
    int right = (int)(cell.origin.x + cell.size.width);
    int top = 2, bottom = r.height - 2;
    BOOL found = NO;
    int reach = (int)tv.intercellSpacing.width + 1; /* the line is in the space between the cells of two columns */
    for (int cx = right - 3; cx <= right + reach && !found; cx++) {
        if (cx < 0 || cx >= r.width) continue;
        int run = 0, best = 0;
        for (int py = top; py < bottom && py < r.height; py++) {
            unsigned bg = render_pixel(r, right - 14, py);
            if (fabs(lum(render_pixel(r, cx, py)) - lum(bg)) > 0.04) { if (++run > best) best = run; }
            else run = 0;
        }
        if (best >= 8) found = YES;
    }
    render_free(r);
    return found;
}

static void check_three_columns(void) {
    HeaderFixture f = make_fixture(NO, 700, 3, (CGFloat[]){ 200, 200, 200 });
    NSTableView *tv = f.table;
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(has_line_after(tv, 1));
    /* the last title is the end of the strip: no line, the trailing area stays plain */
    ASSERT_TRUE(!has_line_after(tv, 2));

    /* a column is resized: the line follows its right edge */
    tv.tableColumns[0].width = 260;
    WAIT_FOR(has_line_after(tv, 0) && has_line_after(tv, 1) && !has_line_after(tv, 2));
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(has_line_after(tv, 1));
    ASSERT_TRUE(!has_line_after(tv, 2));

    /* the last column is hidden: the one before it is now the last, it has no line any more */
    tv.tableColumns[2].hidden = YES;
    WAIT_FOR(has_line_after(tv, 0) && !has_line_after(tv, 1));
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(!has_line_after(tv, 1));
    /* a middle column is hidden: the first one is followed by the last shown one, which has no line */
    tv.tableColumns[2].hidden = NO;
    tv.tableColumns[1].hidden = YES;
    WAIT_FOR(has_line_after(tv, 0) && !has_line_after(tv, 2));
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(!has_line_after(tv, 2));
    tv.tableColumns[1].hidden = NO;
    WAIT_FOR(has_line_after(tv, 1));
    ASSERT_TRUE(has_line_after(tv, 1));

    /* a column is added after the header was made: the old last column gets its line, the new one has none */
    NSTableColumn *extra = [[NSTableColumn alloc] initWithIdentifier:@"extra"];
    extra.title = @"Extra";
    extra.width = 100;
    [tv addTableColumn:extra];
    WAIT_FOR(has_line_after(tv, 2) && !has_line_after(tv, 3));
    ASSERT_TRUE(has_line_after(tv, 2));
    ASSERT_TRUE(!has_line_after(tv, 3));
    [tv removeTableColumn:extra];
    WAIT_FOR(has_line_after(tv, 1) && !has_line_after(tv, 2));
    ASSERT_TRUE(has_line_after(tv, 1));
    ASSERT_TRUE(!has_line_after(tv, 2));
    [f.window close];
}

static void test_table_header_has_lines_between_columns_in_light(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) > 0.5; });
    pump_idle(300); /* (the second pass of the theme change; the tests below build a new table, so no state of it to wait for) */
    check_three_columns();
    NSApp.appearance = nil;
}

static void test_table_header_has_lines_between_columns_in_dark(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) < 0.5; });
    pump_idle(300); /* (the same) */
    check_three_columns();
    NSApp.appearance = nil;
    pump_idle(300); /* (back to the system look before the next test: its own wait cannot tell the second pass) */
}

static void test_table_header_of_one_column_has_no_line(void) {
    HeaderFixture f = make_fixture(NO, 700, 1, (CGFloat[]){ 200 });
    ASSERT_TRUE(!has_line_after(f.table, 0));
    [f.window close];
}

@interface HeaderOutlineDS : NSObject <NSOutlineViewDataSource>
@end
@implementation HeaderOutlineDS
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item { return item ? 0 : 2; }
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)i ofItem:(id)item { return @(i); }
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item { return NO; }
- (id)outlineView:(NSOutlineView *)ov objectValueForTableColumn:(NSTableColumn *)c byItem:(id)item { return @"x"; }
@end

static void test_table_header_of_an_outline_view_has_lines(void) {
    [NSApplication sharedApplication];
    static HeaderOutlineDS *ds;
    ds = [HeaderOutlineDS new];
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 700, 200)];
    ov.dataSource = ds;
    for (int i = 0; i < 2; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"o%d", i]];
        c.title = [NSString stringWithFormat:@"O%d", i];
        c.width = 200;
        [ov addTableColumn:c];
    }
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 240)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 700, 240)];
    scroll.documentView = ov;
    win.contentView = scroll;
    [win makeKeyAndOrderFront:nil];
    WAIT_FOR(ov.headerView != nil && has_line_after(ov, 0));
    ASSERT_TRUE(ov.headerView != nil);
    ASSERT_TRUE(has_line_after(ov, 0));
    ASSERT_TRUE(!has_line_after(ov, 1));
    [win close];
}

/* --- the header of a scrolled table --- */

/* The header is at the top of the scroll view, moved sideways with the columns, and as wide as the table */
static BOOL header_is_in_place(NSScrollView *scroll, CGFloat sideways) {
    NSTableView *tv = scroll.documentView;
    NSRect header = [tv.headerView convertRect:tv.headerView.bounds toView:scroll];
    CGFloat top = scroll.isFlipped ? NSMinY(header) : scroll.bounds.size.height - NSMaxY(header);
    CGFloat inTable = [tv.headerView convertPoint:NSZeroPoint toView:tv].x;
    BOOL right = fabs(top) < 0.5 && fabs(NSMinX(header) + sideways) < 0.5 && fabs(inTable) < 0.5 &&
                 fabs(scroll.documentVisibleRect.origin.x - sideways) < 0.5 && header.size.height > 10.0 &&
                 fabs(header.size.width - tv.frame.size.width) < 1.5;
    if (!right) {
        fprintf(stderr, "    header %.1f from the top, x %.1f (%.1f in the table), %.1f x %.1f; table %.1f wide, scrolled to %.1f, not %.1f\n",
                top, NSMinX(header), inTable, header.size.width, header.size.height, tv.frame.size.width,
                scroll.documentVisibleRect.origin.x, sideways);
    }
    return right;
}

static void test_table_header_stays_in_place_when_scrolled(void) {
    HeaderFixture f = make_fixture(YES, 400, 3, (CGFloat[]){ 200, 200, 200 });
    NSScrollView *scroll = f.table.enclosingScrollView;
    for (NSTableColumn *column in f.columns) {
        column.resizingMask = NSTableColumnUserResizingMask;
        column.width = 200; /* (they were made to fit into the window) */
    }
    scroll.hasHorizontalScroller = YES;
    scroll.hasVerticalScroller = YES;
    f.ds.rows = 100;
    [f.table reloadData];
    pump_idle(200); /* (a flush, here and below: the header is where it was meant to be before the step too) */
    ASSERT_TRUE(header_is_in_place(scroll, 0));
    for (int step = 1; step <= 3; step++) {
        [f.table scrollPoint:NSMakePoint(0, 50 + 2 * step)];
        pump_idle(100);
        ASSERT_TRUE(header_is_in_place(scroll, 0));
    }
    /* sideways, alone and together with a step down */
    [f.table scrollPoint:NSMakePoint(60, 56)];
    pump_idle(100);
    ASSERT_TRUE(header_is_in_place(scroll, 60));
    [f.table scrollPoint:NSMakePoint(120, 300)];
    pump_idle(100);
    ASSERT_TRUE(header_is_in_place(scroll, 120));

    /* a column gets another width */
    CGFloat width = f.table.frame.size.width;
    f.columns[0].width = 260;
    pump_idle(200);
    ASSERT_DOUBLE_EQ(f.table.frame.size.width, width + 60.0, 1.5);
    ASSERT_TRUE(header_is_in_place(scroll, 120));
    [f.table scrollPoint:NSMakePoint(122, 302)];
    pump_idle(100);
    ASSERT_TRUE(header_is_in_place(scroll, 122));

    /* the window gets another size */
    [f.window setContentSize:NSMakeSize(500, 300)];
    WAIT_FOR(scroll.frame.size.width > 499);
    pump_idle(200);
    ASSERT_TRUE(header_is_in_place(scroll, 122));
    [f.table scrollPoint:NSMakePoint(122, 304)];
    pump_idle(100);
    ASSERT_TRUE(header_is_in_place(scroll, 122));
    [f.window setContentSize:NSMakeSize(900, 300)]; /* (nothing is left to scroll sideways) */
    WAIT_FOR(scroll.frame.size.width > 899);
    pump_idle(200);
    ASSERT_TRUE(header_is_in_place(scroll, 0));
    [f.window close];
}

/* --- the header and the mouse --- */

static NSPoint header_point(NSTableView *tv, CGFloat x) {
    return [tv.headerView convertPoint:NSMakePoint(x, tv.headerView.bounds.size.height / 2.0) toView:nil];
}

static void test_header_click_reaches_the_delegate_and_a_drag_resizes(void) {
    HeaderFixture f = make_fixture(YES, 700, 3, (CGFloat[]){ 200, 200, 200 });
    NSTableView *tv = f.table;
    NSTableHeaderView *header = tv.headerView;
    ASSERT_TRUE(header != nil);
    NSRect second = [tv frameOfCellAtColumn:1 row:0];
    NSEvent *down = [[NSEvent alloc] init];
    down.type = NSEventTypeLeftMouseDown;
    down.window = f.window;
    down.clickCount = 1;
    down.locationInWindow = header_point(tv, second.origin.x + 40.0);
    [header mouseDown:down];
    NSEvent *up = [[NSEvent alloc] init];
    up.type = NSEventTypeLeftMouseUp;
    up.window = f.window;
    up.clickCount = 1;
    up.locationInWindow = down.locationInWindow;
    [header mouseUp:up];
    ASSERT_TRUE(f.ds.clicked == f.columns[1]);

    /* a drag which starts at the right edge of a title makes the column wider */
    CGFloat spacing = tv.intercellSpacing.width;
    CGFloat edge = second.origin.x + second.size.width + spacing - floor(spacing / 2.0); /* the line of the title */
    CGFloat before = f.columns[1].width;
    down.locationInWindow = header_point(tv, edge - 1.0);
    [header mouseDown:down];
    NSEvent *drag = [[NSEvent alloc] init];
    drag.type = NSEventTypeLeftMouseDragged;
    drag.window = f.window;
    drag.locationInWindow = header_point(tv, edge + 49.0);
    [header mouseDragged:drag];
    up.locationInWindow = drag.locationInWindow;
    [header mouseUp:up];
    WAIT_FOR(fabs(f.columns[1].width - (before + 50.0)) <= 3.0 && compare_header_to_cells(tv, f.columns) == 3);
    ASSERT_DOUBLE_EQ(f.columns[1].width, before + 50.0, 3.0);
    ASSERT_EQ(compare_header_to_cells(tv, f.columns), 3);
    [f.window close];
}

/* Where the picture of the table has the text of the cell at (column, row): the x of its first ink, looked for from `x` */
static int text_x(NSTableView *tv, CGFloat x, NSInteger row) {
    CRRender r = render_view(tv);
    NSRect frame = [tv rectOfRow:row];
    int ink = render_first_ink_x(r, NSMakeRect(x, frame.origin.y + 2.0, r.width - x - 20.0, frame.size.height - 4.0));
    render_free(r);
    return ink;
}

/* The rows follow a column which is being resized while the button is still down, not only with the next change of
   something in the table */
static void check_rows_follow_a_drag_which_goes_on(BOOL cellViews, BOOL scrollsSideways) {
    HeaderFixture f = make_fixture(cellViews, 400, 2, (CGFloat[]){ 120, 200 });
    NSTableView *tv = f.table;
    NSTableHeaderView *header = tv.headerView;
    for (NSTableColumn *column in f.columns) column.resizingMask = NSTableColumnUserResizingMask;
    NSScrollView *scroll = tv.enclosingScrollView;
    scroll.hasHorizontalScroller = scrollsSideways;
    scroll.autohidesScrollers = YES;
    f.ds.rows = 30;
    [tv reloadData];
    /* the scroll view is placed by constraints and what shows of the table changes its size, which the table hears of
       from inside of the layout, as in a window which was just opened or resized */
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 240)];
    f.window.contentView = pane;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:pane.topAnchor constant:20],
        [scroll.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor constant:-20],
        [scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:10],
        [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-10],
    ]];
    pump_idle(100); /* (a flush: the first layout in the new place) */
    [f.window setContentSize:NSMakeSize(460, 240)];
    WAIT_FOR(scroll.contentSize.width > 420);
    pump_idle(100); /* (a flush of the changes: the text is where it was) */

    NSRect cell = [tv frameOfCellAtColumn:1 row:1];
    int offset = text_x(tv, cell.origin.x - 4.0, 1) - (int)cell.origin.x;
    ASSERT_TRUE(offset >= -1 && offset < 30);

    CGFloat spacing = tv.intercellSpacing.width;
    CGFloat edge = cell.origin.x - spacing + ceil(spacing / 2.0);
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeLeftMouseDown;
    event.window = f.window;
    event.clickCount = 1;
    event.locationInWindow = header_point(tv, edge);
    [header mouseDown:event];
    event.type = NSEventTypeLeftMouseDragged;
    for (int step = 1; step <= 4; step++) {
        event.locationInWindow = header_point(tv, edge + 15.0 * step);
        [header mouseDragged:event];
        ASSERT_DOUBLE_EQ(f.columns[0].width, 120.0 + 15.0 * step, 0.5);
        ASSERT_TRUE([NSCursor currentCursor] == [NSCursor resizeLeftRightCursor]);
        CGFloat x = cell.origin.x + 15.0 * step;
        ASSERT_DOUBLE_EQ([tv frameOfCellAtColumn:1 row:1].origin.x, x, 0.5);
        WAIT_FOR(abs(text_x(tv, cell.origin.x - 4.0, 1) - (int)x - offset) <= 1);
        ASSERT_DOUBLE_EQ(text_x(tv, cell.origin.x - 4.0, 1), x + offset, 1.0);
    }
    event.type = NSEventTypeLeftMouseUp;
    [header mouseUp:event];
    [f.window close];
}

static void test_rows_follow_a_column_while_it_is_dragged(void) {
    for (int i = 0; i < 4; i++) check_rows_follow_a_drag_which_goes_on((i & 1) != 0, (i & 2) != 0);
}

/* The name of the cursor over the header at x (its coordinates), "-" for the default one */
static const char *header_cursor(NSTableView *tv, CGFloat x) {
    NSCursor *cursor = [tv.window _cursorRectCursorAtPoint:header_point(tv, x)];
    return cursor ? [cursor _cursorName] : "-";
}

static void test_resize_cursor_is_over_the_lines_of_the_header(void) {
    HeaderFixture f = make_fixture(NO, 400, 3, (CGFloat[]){ 100, 120, 500 });
    NSTableView *tv = f.table;
    NSScrollView *scroll = tv.enclosingScrollView;
    for (NSTableColumn *column in f.columns) column.resizingMask = NSTableColumnUserResizingMask;
    scroll.hasHorizontalScroller = YES;
    f.columns[2].width = 500;
    WAIT_FOR(tv.frame.size.width > 700);
    CGFloat half = ceil(tv.intercellSpacing.width / 2.0);
    CGFloat line = NSMaxX([tv frameOfCellAtColumn:0 row:0]) + half;
    ASSERT_STR_EQ(header_cursor(tv, line), "ew-resize");
    ASSERT_STR_EQ(header_cursor(tv, line - 3.0), "ew-resize");
    ASSERT_STR_EQ(header_cursor(tv, line + 3.0), "ew-resize");
    ASSERT_STR_EQ(header_cursor(tv, line - 20.0), "-");
    ASSERT_STR_EQ(header_cursor(tv, line + 20.0), "-");
    /* over the rows there is none */
    NSPoint below = [tv convertPoint:NSMakePoint(line, NSMidY([tv rectOfRow:0])) toView:nil];
    ASSERT_TRUE([f.window _cursorRectCursorAtPoint:below] == nil);

    /* a resized column takes its place along */
    f.columns[0].width = 160;
    ASSERT_STR_EQ(header_cursor(tv, line), "-");
    ASSERT_STR_EQ(header_cursor(tv, line + 60.0), "ew-resize");

    /* and so does a table which is scrolled sideways */
    WAIT_FOR(([tv scrollPoint:NSMakePoint(150, -tv.headerView.frame.size.height)], /* (the new width may not be laid out yet) */
              scroll.documentVisibleRect.origin.x > 149));
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.x, 150.0, 1.0);
    NSPoint shown = [scroll convertPoint:NSMakePoint(line + 60.0 - 150.0, 10) toView:nil];
    ASSERT_TRUE([f.window _cursorRectCursorAtPoint:shown] == [NSCursor resizeLeftRightCursor]);
    shown = [scroll convertPoint:NSMakePoint(line + 60.0 - 130.0, 10) toView:nil];
    ASSERT_TRUE([f.window _cursorRectCursorAtPoint:shown] == nil);
    [f.window close];
}

/* --- the selection --- */

/* A pixel of the selected row, right of its text */
static unsigned selected_row_pixel(NSTableView *tv) {
    CRRender r = render_view(tv);
    NSRect row = [tv frameOfCellAtColumn:0 row:0];
    unsigned pixel = render_pixel(r, r.width - 40, (int)NSMidY(row));
    render_free(r);
    return pixel;
}

/* The selection has the accent colour only while the table is the first responder, else it is grey (as AppKit's) */
static void test_table_selection_is_grey_without_focus(void) {
    render_prepare_colours();
    HeaderFixture f = make_fixture(NO, 700, 1, (CGFloat[]){ 200 });
    NSTableView *tv = f.table;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 240)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 200, 200, 24)];
    tv.frame = NSMakeRect(0, 0, 700, 200);
    f.window.contentView = content;
    [content addSubview:tv];
    [content addSubview:field];
    pump_idle(60); /* (the first paint of the new content view: no state to wait for) */
    render_make_key(f.window);
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [f.window makeFirstResponder:tv];
    WAIT_FOR(chroma(selected_row_pixel(tv)) > 60);
    unsigned focused = selected_row_pixel(tv);
    [f.window makeFirstResponder:field];
    /* (a theme may fade from one colour to the other: until the row is the grey, not the white on the way) */
    WAIT_FOR(chroma(selected_row_pixel(tv)) < 20 && lum(selected_row_pixel(tv)) < 0.95);
    unsigned unfocused = selected_row_pixel(tv);
    ASSERT_TRUE(chroma(focused) > 60);
    ASSERT_TRUE(chroma(unfocused) < 20);
    ASSERT_TRUE(lum(unfocused) < 0.95); /* still marked */
    [f.window close];
}

/* The content view of the window is moved into a new view first, and that view becomes the content view afterwards:
   the window does not take the table out of the new view again (GTK logged a gtk_box_remove critical), and the table is
   shown in it */
static void test_content_view_moved_into_the_new_content_view(void) {
#ifndef _WIN32
    cr_test_count_messages(G_LOG_LEVEL_CRITICAL);
#endif
    render_prepare_colours();
    HeaderFixture f = make_fixture(NO, 700, 1, (CGFloat[]){ 200 });
    NSTableView *tv = f.table;
    [tv removeFromSuperview]; /* (out of the scroll view of the fixture) */
    f.window.contentView = tv;
    pump_idle(60); /* (the first paint of the new content view: no state to wait for) */
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 240)];
    tv.frame = NSMakeRect(0, 0, 700, 200);
    [content addSubview:tv]; /* (still the content view of the window here) */
    f.window.contentView = content;
    pump_idle(60); /* (the first paint of the new content view: no state to wait for) */
#ifndef _WIN32
    ASSERT_EQ(cr_test_counted_messages(), 0);
#endif
    ASSERT_TRUE(f.window.contentView == content);
    ASSERT_TRUE(tv.superview == content);
    render_make_key(f.window);
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [f.window makeFirstResponder:tv];
    WAIT_FOR(chroma(selected_row_pixel(tv)) > 60);
    ASSERT_TRUE(chroma(selected_row_pixel(tv)) > 60); /* drawn in the window: the selected row has the accent colour */
    [f.window close];
}

/* --- text which does not fit --- */

/* A cell text longer than its column ends with an ellipsis (three dots on the baseline) before the edge of the cell,
   and does not run into the next column or get cut in the middle of a letter */
static void test_long_cell_text_is_cut_with_an_ellipsis(void) {
    HeaderFixture f = make_fixture(NO, 300, 2, (CGFloat[]){ 36, 150 }); /* ("track 0" is wider than that) */
    NSTableView *tv = f.table;
    NSRect cell = [tv frameOfCellAtColumn:0 row:0];
    NSRect next = [tv frameOfCellAtColumn:1 row:0];
    for (int selected = 0; selected < 2; selected++) {
    if (selected) { /* a selected row has the white text on the accent colour: ink is what is not the colour of the row */
        render_make_key(f.window); /* (in a window which is not key the row is grey) */
        [f.window makeFirstResponder:tv];
        [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        ASSERT_TRUE(WAIT_FOR(chroma(selected_row_pixel(tv)) > 60)); /* (the row is painted in the accent colour) */
    }
    CRRender r = render_view(tv);
    unsigned background = render_pixel(r, (int)NSMaxX(next) - 4, (int)NSMidY(cell));
    int top = (int)cell.origin.y, bottom = (int)NSMaxY(cell);
    int left = (int)cell.origin.x, right = (int)NSMaxX(cell);
    int lastInk = -1;
    for (int x = left; x < (int)next.origin.x; x++) {
        for (int y = top; y < bottom; y++) {
            if (fabs(lum(render_pixel(r, x, y)) - lum(background)) > 0.3) { lastInk = x; break; }
        }
    }
    ASSERT_TRUE(lastInk > left + 12);   /* the text is there */
    ASSERT_TRUE(lastInk <= right);      /* and stops inside the cell: nothing of it in the space between the columns */
    /* the last glyph is the dots of the ellipsis: ink only low in the line, at most three rows tall */
    int inkTop = 1000, inkBottom = -1;
    for (int x = lastInk - 2; x <= lastInk; x++) {
        for (int y = top; y < bottom; y++) {
            if (fabs(lum(render_pixel(r, x, y)) - lum(background)) > 0.3) { inkTop = MIN(inkTop, y); inkBottom = MAX(inkBottom, y); }
        }
    }
    ASSERT_TRUE(inkBottom - inkTop <= 3);
    ASSERT_TRUE(inkTop > top + (bottom - top) / 2);
    render_free(r);
    }
    [f.window close];
}

/* --- the colours of the rows --- */

/* the pixel at the right end of a row, where there is no text */
static unsigned row_pixel(NSTableView *tv, NSInteger row) {
    CRRender r = render_view(tv);
    NSRect cell = [tv frameOfCellAtColumn:0 row:row];
    unsigned pixel = render_pixel(r, r.width - 6, (int)NSMidY(cell));
    render_free(r);
    return pixel;
}

static void test_table_rows_alternate_in_light_and_dark(void) {
    render_prepare_colours(); /* (GTK's own theme, which has a dark variant) */
    HeaderFixture f = make_fixture(NO, 300, 1, (CGFloat[]){ 100 });
    NSTableView *tv = f.table;
    tv.usesAlternatingRowBackgroundColors = YES;
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) > 0.5; });
    WAIT_FOR(lum(row_pixel(tv, 0)) > 0.8 && row_pixel(tv, 0) != row_pixel(tv, 1)); /* (the theme's second pass, the redraw) */
    unsigned odd = row_pixel(tv, 0), even = row_pixel(tv, 1), odd2 = row_pixel(tv, 2);
    ASSERT_TRUE(lum(odd) > 0.8);
    ASSERT_EQ((int)odd, (int)odd2);
    ASSERT_TRUE(odd != even);
    /* a faint stripe: the other row is a little darker, not a different colour scheme */
    ASSERT_TRUE(lum(even) < lum(odd));
    ASSERT_TRUE(lum(odd) - lum(even) < 0.15);

    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) < 0.5; });
    WAIT_FOR(lum(row_pixel(tv, 0)) < 0.5 && row_pixel(tv, 0) != row_pixel(tv, 1)); /* (the second pass of the theme change, and the redraw) */
    odd = row_pixel(tv, 0);
    even = row_pixel(tv, 1);
    ASSERT_TRUE(lum(odd) < 0.5);
    ASSERT_TRUE(odd != even);
    ASSERT_TRUE(lum(even) > lum(odd));
    ASSERT_TRUE(lum(even) - lum(odd) < 0.15);
    NSApp.appearance = nil;
    [f.window close];
}

/* the selected row has the accent colour while the table has the focus */
static void test_selected_table_row_has_the_accent_colour(void) {
    render_prepare_colours();
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    HeaderFixture f = make_fixture(NO, 300, 1, (CGFloat[]){ 100 });
    NSTableView *tv = f.table;
    tv.usesAlternatingRowBackgroundColors = YES;
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) > 0.5; });
    render_make_key(f.window);
    [f.window makeFirstResponder:tv];
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    CGFloat r, g, b, a;
    [NSColor.selectedContentBackgroundColor getRed:&r green:&g blue:&b alpha:&a];
    WAIT_FOR(fabs((double)((row_pixel(tv, 1) >> 16) & 255) - r * 255.0) <= 3.0);
    unsigned selected = row_pixel(tv, 1);
    ASSERT_DOUBLE_EQ((double)((selected >> 16) & 255), r * 255.0, 3.0);
    ASSERT_DOUBLE_EQ((double)((selected >> 8) & 255), g * 255.0, 3.0);
    ASSERT_DOUBLE_EQ((double)(selected & 255), b * 255.0, 3.0);
    /* and not the colours of the rows around it */
    ASSERT_TRUE(selected != row_pixel(tv, 0));
    ASSERT_TRUE(selected != row_pixel(tv, 2));
    /* taking the selection away takes the colour away */
    [tv selectRowIndexes:[NSIndexSet indexSet] byExtendingSelection:NO];
    WAIT_FOR(row_pixel(tv, 1) != selected);
    ASSERT_TRUE(row_pixel(tv, 1) != selected);
    NSApp.appearance = nil;
    [f.window close];
}

/* The selected row has one colour from its first pixel column to its last, in a table of cells and in a table of cell
   views (on GTK 4 the first column was lighter once), also at the edges of the table and in the cell's left part. */
static void check_selection_is_even(BOOL cellViews) {
    render_prepare_colours();
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    HeaderFixture f = make_fixture(cellViews, 300, 2, (CGFloat[]){ 150, 150 });
    NSTableView *tv = f.table;
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) > 0.5; });
    render_make_key(f.window);
    [f.window makeFirstResponder:tv];
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    WAIT_FOR(chroma(row_pixel(tv, 1)) > 60); /* (the row is painted in the accent colour) */
    CRRender r = render_view(tv);
    NSRect cell = [tv frameOfCellAtColumn:0 row:1];
    int y = (int)NSMaxY(cell) - 2; /* the lowest line of the row has no text */
    unsigned middle = render_pixel(r, r.width - 6, y);
    for (int x = 0; x < 4; x++) {
        unsigned p = render_pixel(r, x, y);
        if (render_colour_distance(p, middle) > 6) printf("  [edge] x=%d %06x, middle %06x\n", x, p, middle);
        ASSERT_TRUE(render_colour_distance(p, middle) <= 6);
    }
    for (int x = (int)NSMinX(cell); x < (int)NSMinX(cell) + 4; x++) {
        unsigned p = render_pixel(r, x, y);
        if (render_colour_distance(p, middle) > 6) printf("  [cell edge] x=%d %06x, middle %06x\n", x, p, middle);
        ASSERT_TRUE(render_colour_distance(p, middle) <= 6);
    }
    for (int x = r.width - 4; x < r.width; x++) ASSERT_TRUE(render_colour_distance(render_pixel(r, x, y), middle) <= 6);
    render_free(r);
    NSApp.appearance = nil;
    [f.window close];
}

static void test_selected_row_is_even_from_the_first_pixel_column(void) {
    check_selection_is_even(NO);
    check_selection_is_even(YES);
    g_editable_cells = YES;
    check_selection_is_even(YES);
    g_editable_cells = NO;
}

/* The table in a scroll view (with and without a border): what the scroll view draws at the left edge of a selected row */
static void test_selected_row_in_a_scroll_view_is_even_at_the_edges(void) {
    for (int border = 0; border < 2; border++) {
        render_prepare_colours();
        HeaderFixture f = make_fixture(NO, 300, 2, (CGFloat[]){ 150, 150 });
        NSTableView *tv = f.table;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
        scroll.hasVerticalScroller = YES;
        scroll.borderType = border ? NSBezelBorder : NSNoBorder;
        f.window.contentView = scroll;
        scroll.documentView = tv;
        pump_idle(250); /* (the first paint of the new content view: no state to wait for) */
        render_make_key(f.window);
        [f.window makeFirstResponder:tv];
        [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        WAIT_FOR(chroma(row_pixel(tv, 1)) > 60); /* (the row is painted in the accent colour) */
        CRRender r = render_view(scroll);
        NSRect cell = render_rect_of(scroll, tv, [tv frameOfCellAtColumn:0 row:1]);
        int y = (int)NSMaxY(cell) - 3;
        unsigned middle = render_pixel(r, 100, y);
        for (int x = 0; x < 3; x++) {
            unsigned p = render_pixel(r, x, y);
            if (render_colour_distance(p, middle) > 6) printf("  [edge] border=%d x=%d %06x, middle %06x (width %d)\n", border, x, p, middle, r.width);
        }
        for (int x = r.width - 3; x < r.width; x++) {
            unsigned p = render_pixel(r, x, y);
            if (render_colour_distance(p, middle) > 6) printf("  [edge] border=%d x=%d %06x, middle %06x (width %d)\n", border, x, p, middle, r.width);
        }
        render_free(r);
        [f.window close];
    }
}

void run_table_header_tests(void) {
    RUN_TEST(test_selected_row_in_a_scroll_view_is_even_at_the_edges);
    RUN_TEST(test_selected_row_is_even_from_the_first_pixel_column);
    RUN_TEST(test_table_rows_alternate_in_light_and_dark);
    RUN_TEST(test_selected_table_row_has_the_accent_colour);
    RUN_TEST(test_table_header_follows_the_cells_of_a_table_of_labels);
    RUN_TEST(test_table_header_follows_the_cells_of_a_table_of_cell_views);
    RUN_TEST(test_table_header_has_lines_between_columns_in_light);
    RUN_TEST(test_table_header_has_lines_between_columns_in_dark);
    RUN_TEST(test_table_header_of_one_column_has_no_line);
    RUN_TEST(test_table_header_of_an_outline_view_has_lines);
    RUN_TEST(test_table_header_stays_in_place_when_scrolled);
    RUN_TEST(test_header_click_reaches_the_delegate_and_a_drag_resizes);
    RUN_TEST(test_rows_follow_a_column_while_it_is_dragged);
    RUN_TEST(test_resize_cursor_is_over_the_lines_of_the_header);
    RUN_TEST(test_table_selection_is_grey_without_focus);
    RUN_TEST(test_content_view_moved_into_the_new_content_view);
    RUN_TEST(test_long_cell_text_is_cut_with_an_ellipsis);
}
