/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The header strip of a table and its rows share one layout: the title of a column sits over the cells of the column,
 * whatever the width of the table is (wider than its columns, after a column is resized or hidden, after the window is
 * resized). Checked with the geometry GTK gives the widgets (allocations), not with the model values.
 * Suite "tableheader" (--suite=tableheader).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

@interface TableHeaderDS : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, assign) BOOL cellViews;
@end

@implementation TableHeaderDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 3; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    return [NSString stringWithFormat:@"%@ %ld", tableColumn.identifier, (long)row];
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (!self.cellViews) return nil;
    /* a cell with a picture and a text, as the sample app has them (a text takes the rest of its cell) */
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
    NSTextField *label = [NSTextField labelWithString:[NSString stringWithFormat:@"%@ %ld", tableColumn.identifier, (long)row]];
    cell.imageView = iv;
    cell.textField = label;
    [cell addSubview:iv];
    [cell addSubview:label];
    return cell;
}
@end

/* a table of three columns, 240 + 180 + 140 points, in a window of the given width */
typedef struct {
    NSWindow *window;
    NSTableView *table;
    TableHeaderDS *ds;
    NSArray<NSTableColumn *> *columns;
} HeaderFixture;

static HeaderFixture make_fixture(BOOL cellViews, CGFloat windowWidth) {
    [NSApplication sharedApplication];
    HeaderFixture f;
    f.ds = [TableHeaderDS new];
    f.ds.cellViews = cellViews;
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, windowWidth, 200)];
    NSMutableArray *cols = [NSMutableArray array];
    const char *names[] = { "track", "artist", "format" };
    CGFloat widths[] = { 240, 180, 140 };
    for (int i = 0; i < 3; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@(names[i])];
        c.title = [NSString stringWithFormat:@"Title %d", i];
        c.width = widths[i];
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
    f.window.contentView = f.table;
    [f.window makeKeyAndOrderFront:nil];
    pump(30);
    return f;
}

/* the titles lie over a spacer of the header's height */
static GtkWidget *header_box(NSTableView *tv) {
    return _cr_gtk_next_sibling(_cr_gtk_first_child(_cr_gtk_first_child([tv _gtkWidget])));
}

/* Every visible title lies over the cells of its column in every row: same left edge and same width, in the
   coordinates of the table. A hidden column has neither title nor cells on screen. Returns the number of the
   columns that were compared, or -1 for a mismatch (printed). */
static int compare_header_to_cells(NSTableView *tv, NSArray<NSTableColumn *> *columns) {
    GtkWidget *top = [tv _gtkWidget];
    GtkWidget *hbox = header_box(tv);
    GtkWidget *list = _cr_gtk_test_find(top, _CR_TEST_LIST_BOX);
    int compared = 0;
    int rows = 0;
    for (GtkWidget *row = _cr_gtk_test_list_row(list, 0); row; row = _cr_gtk_test_list_row(list, ++rows)) {
        NSTableRowView *rowView = [tv rowViewAtRow:rows makeIfNecessary:NO];
        GtkWidget *title = _cr_gtk_first_child(hbox);
        for (NSUInteger c = 0; c < columns.count; c++, title = _cr_gtk_next_sibling(title)) {
            GtkWidget *cell = (GtkWidget *)[(NSView *)[rowView viewAtColumn:(NSInteger)c] _peer];
            if (!title || !cell) { fprintf(stderr, "    column %lu: widget missing\n", (unsigned long)c); return -1; }
            if (columns[c].hidden) {
                if (gtk_widget_get_visible(title) || gtk_widget_get_visible(cell)) {
                    fprintf(stderr, "    column %lu hidden but shown (title %d cell %d)\n", (unsigned long)c,
                            gtk_widget_get_visible(title), gtk_widget_get_visible(cell));
                    return -1;
                }
                continue;
            }
            double tx, ty, tw, th, cx, cy, cw, ch;
            if (!_cr_gtk_test_bounds(title, top, &tx, &ty, &tw, &th) ||
                !_cr_gtk_test_bounds(cell, top, &cx, &cy, &cw, &ch)) return -1;
            if (fabs(tx - cx) > 1.0 || fabs(tw - cw) > 1.0) {
                fprintf(stderr, "    row %d column %lu: title x %.1f w %.1f, cell x %.1f w %.1f\n", rows, (unsigned long)c,
                        tx, tw, cx, cw);
                return -1;
            }
            if (rows == 0) compared++;
        }
    }
    return rows > 0 ? compared : -1;
}

static void check_all_layouts(BOOL cellViews) {
    /* the table is wider than the sum of its columns (560): the rest goes to the last column in the header too */
    HeaderFixture f = make_fixture(cellViews, 900);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    /* the last title now starts where the cells' last column starts, and reaches the table's right edge */
    double x, y, w, h, tw, th, tx, ty;
    GtkWidget *last = _cr_gtk_test_last_child(header_box(f.table));
    ASSERT_TRUE(_cr_gtk_test_bounds(last, [f.table _gtkWidget], &x, &y, &w, &h));
    ASSERT_TRUE(_cr_gtk_test_bounds([f.table _gtkWidget], [f.table _gtkWidget], &tx, &ty, &tw, &th));
    ASSERT_TRUE(x + w > 800); /* the 900 points of the window, less the table's margins */
    /* the first columns keep their own widths (the rest is not shared between the columns) */
    GtkWidget *second = _cr_gtk_next_sibling(_cr_gtk_first_child(header_box(f.table)));
    ASSERT_TRUE(_cr_gtk_test_bounds(second, [f.table _gtkWidget], &x, &y, &w, &h));
    ASSERT_TRUE(w >= 179 && w < 200);

    /* a column is resized */
    f.columns[0].width = 300;
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    GtkWidget *first = _cr_gtk_first_child(header_box(f.table));
    ASSERT_TRUE(_cr_gtk_test_bounds(first, [f.table _gtkWidget], &x, &y, &w, &h));
    ASSERT_TRUE(w >= 299 && w < 320);

    /* the window is resized, wider and narrower than the columns */
    [f.window setContentSize:NSMakeSize(1200, 240)];
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    [f.window setContentSize:NSMakeSize(560, 240)];
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
    [f.window setContentSize:NSMakeSize(900, 240)];
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);

    /* a middle column and then the last one are hidden: the others close the gap, header and cells together */
    f.columns[1].hidden = YES;
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 2);
    f.columns[2].hidden = YES;
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 1);
    /* the last visible column takes the rest of the table */
    last = _cr_gtk_first_child(header_box(f.table));
    ASSERT_TRUE(_cr_gtk_test_bounds(last, [f.table _gtkWidget], &x, &y, &w, &h));
    ASSERT_TRUE(x + w > 800);
    f.columns[1].hidden = NO;
    f.columns[2].hidden = NO;
    f.columns[0].width = 240;
    f.columns[2].width = 140;
    pump(30);
    ASSERT_EQ(compare_header_to_cells(f.table, f.columns), 3);
}

static void test_table_header_follows_the_cells_of_a_table_of_labels(void) {
    check_all_layouts(NO);
}

static void test_table_header_follows_the_cells_of_a_table_of_cell_views(void) {
    check_all_layouts(YES);
}

void run_table_header_tests(void) {
    RUN_TEST(test_table_header_follows_the_cells_of_a_table_of_labels);
    RUN_TEST(test_table_header_follows_the_cells_of_a_table_of_cell_views);
}
