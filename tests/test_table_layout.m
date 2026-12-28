/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Where a table puts its cells and the views in them, how wide its columns get and what a window gives the focus to.
 * The numbers are what the same code does on macOS. Suite "tablelayout" (--suite=tablelayout), also part of the
 * Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <math.h>
/* the delegate methods take what AppKit gives them */
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
#import "../ApeKitten/AppKit/_CRView.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#include "win32/quiet_pump.h"
#elif !defined(__APPLE__)
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(80);
#elif defined(__APPLE__)
    /* (on macOS the file checks its own numbers against AppKit) */
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
#else
    cr_test_pump_steps_until_quiet(80, 1000);
#endif
}

/* What the main loop has to do now, and one frame */
static void turn(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(5);
#elif defined(__APPLE__)
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
#else
    for (int i = 0; i < 10; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
#endif
}

typedef NSView *(^CellMaker)(NSTableColumn *column, NSInteger row);

@interface LayoutOwner : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    NSInteger rows;
    CellMaker make;
}
@end

@implementation LayoutOwner
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return rows; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return @"value";
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return make ? make(column, row) : nil;
}
@end

@interface TallRowOwner : LayoutOwner
@end
@implementation TallRowOwner
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row { return row == 1 ? 50 : 30; }
@end

/* one item with one child */
@interface TreeSource : NSObject <NSOutlineViewDataSource>
@end
@implementation TreeSource
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    return item == nil || [item isEqual:@"parent"] ? 1 : 0;
}
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    return item == nil ? @"parent" : @"child";
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item { return [item isEqual:@"parent"]; }
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item {
    return item;
}
@end

static NSWindow *new_window(CGFloat w, CGFloat h) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

static NSTableView *table_of(LayoutOwner *owner, NSArray<NSNumber *> *widths) {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    for (NSUInteger i = 0; i < widths.count; i++) {
        NSString *name = [NSString stringWithFormat:@"%d", (int)i];
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
        column.width = widths[i].doubleValue;
        [table addTableColumn:column];
    }
    table.dataSource = owner;
    table.delegate = owner;
    return table;
}

/* Shows the table in a scroll view which fills a window. A scroll view which has its size when the table goes into it
   leaves columns which do not fill it as they are; one which has none yet lets them fill it. */
static NSWindow *show_table(NSTableView *table, CGFloat width, BOOL sized) {
    NSWindow *window = new_window(width, 240);
    NSScrollView *scroll =
        [[NSScrollView alloc] initWithFrame:sized ? NSMakeRect(0, 0, width, 240) : NSZeroRect];
    scroll.documentView = table;
    window.contentView = scroll;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* A view's place from the top left corner of the first row, downwards */
static NSRect place_of(NSTableView *table, NSView *view) {
    NSRect r = [view convertRect:view.bounds toView:table];
    NSRect first = [table frameOfCellAtColumn:0 row:0];
    r.origin.y -= first.origin.y;
    return r;
}

#define ASSERT_PLACE(table, view, px, py, pw, ph)                                                                  \
    do {                                                                                                           \
        NSRect got = place_of(table, view);                                                                        \
        ASSERT_DOUBLE_EQ(got.origin.x, px, 0.6);                                                                   \
        ASSERT_DOUBLE_EQ(got.origin.y, py, 0.6);                                                                   \
        ASSERT_DOUBLE_EQ(got.size.width, pw, 0.6);                                                                 \
        ASSERT_DOUBLE_EQ(got.size.height, ph, 0.6);                                                                \
    } while (0)

static void test_table_defaults(void) {
    [NSApplication sharedApplication];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    ASSERT_EQ(table.rowHeight, 24);
    ASSERT_EQ(table.intercellSpacing.width, 17);
    ASSERT_EQ(table.intercellSpacing.height, 0);
    ASSERT_EQ(table.columnAutoresizingStyle, NSTableViewLastColumnOnlyAutoresizingStyle);
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    ASSERT_EQ(column.width, 100);
    ASSERT_EQ(column.minWidth, 10);
    column.width = 1;
    ASSERT_EQ(column.width, 10);
    /* a source list whose rows follow the system's size */
    table.rowHeight = 28;
    table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    table.rowSizeStyle = NSTableViewRowSizeStyleDefault;
    ASSERT_EQ(table.rowHeight, 32);
}

/* A cell view is as large as its column and row, and places nothing: the views in it stay where their frames say */
static void test_cell_view_places_nothing(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 2;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        NSView *picture = [[NSView alloc] initWithFrame:NSMakeRect(3, 4, 12, 11)];
        NSView *text = [[NSView alloc] initWithFrame:NSMakeRect(30, 2, 40, 14)];
        [cell addSubview:picture];
        [cell addSubview:text];
        return cell;
    };
    NSTableView *table = table_of(owner, @[ @100, @120 ]);
    NSWindow *window = show_table(table, 400, YES);
    NSView *second = [table viewAtColumn:1 row:1 makeIfNecessary:NO];
    ASSERT_PLACE(table, [table viewAtColumn:0 row:0 makeIfNecessary:NO], 16, 0, 100, 24);
    ASSERT_PLACE(table, second, 133, 24, 120, 24);
    ASSERT_PLACE(table, second.subviews[0], 136, 33, 12, 11);
    ASSERT_PLACE(table, second.subviews[1], 163, 32, 40, 14);
    ASSERT_EQ([table rowForView:second.subviews[1]], 1);
    [window close];
}

/* Masks resize from the size the cell was made with */
static void test_cell_view_autoresizing_masks(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 3;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 17)];
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 17)];
        view.autoresizingMask = row == 0   ? (NSViewWidthSizable | NSViewMinYMargin)
                                : row == 1 ? (NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin)
                                           : (NSViewWidthSizable | NSViewHeightSizable);
        [cell addSubview:view];
        return cell;
    };
    NSTableView *table = table_of(owner, @[ @100 ]);
    table.rowHeight = 40;
    NSWindow *window = show_table(table, 400, YES);
    NSView *(^content)(NSInteger) = ^(NSInteger row) {
        return [table viewAtColumn:0 row:row makeIfNecessary:NO].subviews[0];
    };
    ASSERT_PLACE(table, content(0), 16, 0, 100, 17);
    ASSERT_PLACE(table, content(1), 16, 40 + 11.5, 100, 17);
    ASSERT_PLACE(table, content(2), 16, 80, 100, 40);
    table.tableColumns[0].width = 150;
    pump();
    ASSERT_PLACE(table, content(2), 16, 80, 150, 40);
    [window close];
}

static void test_cell_view_constraints(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 2;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        NSView *picture = [[NSView alloc] initWithFrame:NSZeroRect];
        NSView *text = [[NSView alloc] initWithFrame:NSZeroRect];
        picture.translatesAutoresizingMaskIntoConstraints = NO;
        text.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:picture];
        [cell addSubview:text];
        [NSLayoutConstraint activateConstraints:@[
            [picture.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
            [picture.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [picture.widthAnchor constraintEqualToConstant:18],
            [picture.heightAnchor constraintEqualToConstant:18],
            [text.leadingAnchor constraintEqualToAnchor:picture.trailingAnchor constant:6],
            [text.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [text.heightAnchor constraintEqualToConstant:16],
        ]];
        return cell;
    };
    NSTableView *table = table_of(owner, @[ @100, @120 ]);
    NSWindow *window = show_table(table, 400, YES);
    NSView *cell = [table viewAtColumn:1 row:1 makeIfNecessary:NO];
    ASSERT_PLACE(table, cell.subviews[0], 133, 27, 18, 18);
    ASSERT_PLACE(table, cell.subviews[1], 157, 28, 94, 16);
    table.tableColumns[1].width = 160;
    pump();
    ASSERT_PLACE(table, cell.subviews[1], 157, 28, 134, 16);
    [window close];
}

static void test_custom_row_heights(void) {
    TallRowOwner *owner = [[TallRowOwner alloc] init];
    owner->rows = 3;
    NSTableView *table = table_of(owner, @[ @100 ]);
    NSWindow *window = show_table(table, 400, YES);
    CGFloat top = [table frameOfCellAtColumn:0 row:0].origin.y;
    ASSERT_DOUBLE_EQ([table frameOfCellAtColumn:0 row:0].size.height, 30, 0.6);
    ASSERT_DOUBLE_EQ([table frameOfCellAtColumn:0 row:1].origin.y - top, 30, 0.6);
    ASSERT_DOUBLE_EQ([table frameOfCellAtColumn:0 row:1].size.height, 50, 0.6);
    ASSERT_DOUBLE_EQ([table frameOfCellAtColumn:0 row:2].origin.y - top, 80, 0.6);
    [window close];
}

static NSArray<NSTableColumn *> *resized(NSTableView *table, NSWindow *window, CGFloat width) {
    [window setContentSize:NSMakeSize(width, 240)];
    pump();
    return table.tableColumns;
}

/* The last column takes what the window gains and gives what it loses */
static void test_columns_follow_the_width(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSTableView *table = table_of(owner, @[ @100, @120 ]);
    NSWindow *window = show_table(table, 400, NO);
    ASSERT_EQ(table.tableColumns[0].width, 100);
    ASSERT_EQ(table.tableColumns[1].width, 251);
    ASSERT_EQ(resized(table, window, 600)[1].width, 451);
    ASSERT_EQ(resized(table, window, 300)[1].width, 151);
    ASSERT_EQ(table.tableColumns[0].width, 100);
    /* a width the program sets stays */
    table.tableColumns[0].width = 150;
    pump();
    ASSERT_EQ(table.tableColumns[1].width, 151);
    [window close];
}

/* Counts its pictures, and those in which the last column or a cell of it does not end where the table shows it */
@interface DrawnTable : NSTableView {
@public
    int pictures, wrong;
}
@end
@implementation DrawnTable
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    pictures++;
    CGFloat end = self.enclosingScrollView.contentSize.width - 16;
    NSRect last = [self frameOfCellAtColumn:1 row:0];
    NSView *cell = [self viewAtColumn:1 row:0 makeIfNecessary:NO];
    NSRect shown = [cell convertRect:cell.bounds toView:self];
    if (fabs(NSMaxX(last) - end) > 1 || fabs(NSMaxX(shown) - end) > 1) wrong++;
}
@end

/* A new width is laid out once: there is no picture with the columns of the old one, and no second picture */
static void test_columns_follow_the_width_in_the_same_picture(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 30;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        return [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 17)];
    };
    DrawnTable *table = [[DrawnTable alloc] initWithFrame:NSZeroRect];
    for (NSString *name in @[ @"0", @"1" ]) {
        [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:name]];
    }
    table.dataSource = owner;
    table.delegate = owner;
    NSWindow *window = show_table(table, 400, NO);
    ASSERT_TRUE(table->pictures > 0);
    for (int i = 0; i < 6; i++) {
        CGFloat width = i < 3 ? 420 + i * 20 : 440 - i * 15;
        table->pictures = table->wrong = 0;
        resized(table, window, width);
        ASSERT_DOUBLE_EQ(NSMaxX([table frameOfCellAtColumn:1 row:0]), table.enclosingScrollView.contentSize.width - 16, 1);
        if (table->wrong || table->pictures != 1) {
            fprintf(stderr, "    width %g: %d pictures, %d wrong\n", width, table->pictures, table->wrong);
        }
        ASSERT_EQ(table->wrong, 0);
        ASSERT_EQ(table->pictures, 1);
    }
    [window close];
}

/* The cells, and what constraints place in them, follow every step of a divider, the last one too */
static void check_cells_follow_a_divider(BOOL header) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 30;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        NSTextField *text = [NSTextField labelWithString:@"a long text which does not fit in any of the widths used here at all"];
        text.lineBreakMode = NSLineBreakByTruncatingTail;
        text.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:text];
        cell.textField = text;
        [NSLayoutConstraint activateConstraints:@[
            [text.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
            [text.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
            [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
        return cell;
    };
    NSTableView *table = table_of(owner, @[ @100 ]);
    if (!header) table.headerView = nil;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.documentView = table;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    [pane addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:pane.topAnchor constant:20],
        [scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor],
        [scroll.widthAnchor constraintGreaterThanOrEqualToConstant:200],
    ]];
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 600, 240)];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    [split addArrangedSubview:pane];
    [split addArrangedSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)]];
    NSWindow *window = new_window(600, 240);
    window.contentView = split;
    [window makeKeyAndOrderFront:nil];
    pump();
    const CGFloat stops[] = { 400, 300, 390, 250, 260, 200, 350, 340, 200 };
    CGFloat position = 300;
    for (size_t i = 0; i < sizeof(stops) / sizeof(stops[0]); i++) {
        /* as a drag does it: some steps in one turn of the main loop, some in turns of their own */
        for (int n = 0; position != stops[i]; n++) {
            position += position < stops[i] ? 5 : -5;
            [split setPosition:position ofDividerAtIndex:0];
            if (n % 3 != 0) turn();
        }
        pump();
        CGFloat width = table.tableColumns[0].width;
        ASSERT_DOUBLE_EQ(width, scroll.contentSize.width - 32, 0.6);
        NSTableCellView *cell = [table viewAtColumn:0 row:1 makeIfNecessary:NO];
        ASSERT_TRUE(cell != nil);
        ASSERT_DOUBLE_EQ(cell.textField.frame.size.width, width, 4.5); /* (AppKit's label is wider than its text) */
    }
    [window close];
}

static void test_cells_follow_a_divider(void) { check_cells_follow_a_divider(NO); }
static void test_cells_under_a_header_follow_a_divider(void) { check_cells_follow_a_divider(YES); }

/* Columns which leave room in a scroll view that already had a size keep their widths */
static void test_columns_with_room_to_spare(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSTableView *table = table_of(owner, @[ @100, @120 ]);
    NSWindow *window = show_table(table, 400, YES);
    ASSERT_EQ(table.tableColumns[1].width, 120);
    ASSERT_EQ(resized(table, window, 600)[1].width, 120);
    [table sizeLastColumnToFit];
    ASSERT_EQ(table.tableColumns[1].width, 451);
    [window close];
}

/* A table which is a little wider than what shows takes that from its column, a wider one keeps the column and is as wide
   as its columns are (the widths at which macOS does the one and the other), also without a horizontal scroller */
static void test_columns_a_little_too_wide_are_fitted(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 2;
    static const CGFloat fitted[] = { 258, 264 }, kept[] = { 270, 300 };
    for (int i = 0; i < 2; i++) {
        NSTableView *table = table_of(owner, @[ @(fitted[i]) ]);
        NSWindow *window = show_table(table, 285, YES);
        ASSERT_DOUBLE_EQ(table.frame.size.width, 285, 0.6);
        ASSERT_TRUE(table.tableColumns[0].width <= 253.5);
        [window close];
        table = table_of(owner, @[ @(kept[i]) ]);
        window = show_table(table, 285, YES);
        ASSERT_DOUBLE_EQ(table.tableColumns[0].width, kept[i], 0.01);
        ASSERT_DOUBLE_EQ(table.frame.size.width, kept[i] + 32, 0.6);
        [table scrollPoint:NSMakePoint(500, table.enclosingScrollView.documentVisibleRect.origin.y)];
        ASSERT_DOUBLE_EQ(table.enclosingScrollView.documentVisibleRect.origin.x, kept[i] + 32 - 285, 0.6);
        [window close];
    }
}

static void test_uniform_column_autoresizing(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSTableView *table = table_of(owner, @[ @300, @120 ]);
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    NSWindow *window = show_table(table, 400, YES);
    ASSERT_EQ(table.tableColumns[0].width, 300);
    NSArray<NSTableColumn *> *columns = resized(table, window, 700);
    ASSERT_DOUBLE_EQ(columns[0].width, 415.5, 0.6);
    ASSERT_DOUBLE_EQ(columns[1].width, 235.5, 0.6);
    columns = resized(table, window, 200);
    ASSERT_DOUBLE_EQ(columns[0].width, 141, 0.6);
    ASSERT_DOUBLE_EQ(columns[1].width, 10, 0.6);
    [window close];
}

/* A table of one column which is wider than what shows once the table's margins are counted, in a bordered scroll view
   with both scrollers on automatic: the last column takes what there is, nothing scrolls, the table is as wide as what
   shows (a list of folders in a preferences pane) */
static void test_single_column_that_fits_does_not_scroll(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSWindow *window = new_window(520, 300);
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 300)];
    window.contentView = root;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.headerView = nil;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    table.rowHeight = 17;
    table.intercellSpacing = NSMakeSize(3, 2);
    table.dataSource = owner;
    table.delegate = owner;
    owner->rows = 1;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"Folder"];
    column.width = 450;
    column.minWidth = 40;
    column.maxWidth = 1000;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [table addTableColumn:column];
    scroll.documentView = table;
    [root addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(table.frame.size.width <= scroll.contentSize.width + 0.5);
    [window close];
}

/* The last row which has a view */
static NSInteger last_row_with_view(NSTableView *table) {
    for (NSInteger row = table.numberOfRows - 1; row >= 0; row--) {
        if ([table rowViewAtRow:row makeIfNecessary:NO]) return row;
    }
    return -1;
}

/* The scroll view keeps its size, but more of the table shows (or less) when the horizontal scroller goes (or comes) */
static void test_rows_follow_a_scroller_which_goes(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 200;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    };
    NSWindow *window = new_window(320, 240);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    NSTableView *table = table_of(owner, @[ @100 ]);
    table.headerView = nil;
    table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    table.rowHeight = 4; /* (a scroller is higher than a row) */
    table.intercellSpacing = NSMakeSize(3, 2);
    scroll.documentView = table;
    window.contentView = scroll;
    [window makeKeyAndOrderFront:nil];
    pump();
    CGFloat shown = scroll.contentSize.height;
    NSInteger last = last_row_with_view(table);
    ASSERT_TRUE(last > 0 && last < 199);
    table.tableColumns[0].width = 900;
    pump();
    pump();
    CGFloat shownWithScroller = scroll.contentSize.height;
    NSInteger lastWithScroller = last_row_with_view(table);
    table.tableColumns[0].width = 100;
    pump();
    pump();
    ASSERT_DOUBLE_EQ(scroll.contentSize.height, shown, 0);
    ASSERT_EQ(last_row_with_view(table), last);
    /* (where the scrollers lie over the document it stays the same) */
    if (shownWithScroller < shown - 7) ASSERT_TRUE(lastWithScroller < last);
#ifdef _WIN32
    ASSERT_TRUE(shownWithScroller < shown - 7);
#endif
    [window close];
}

static void test_hidden_column_leaves_its_width(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSTableView *table = table_of(owner, @[ @240, @180, @140 ]);
    NSWindow *window = show_table(table, 900, NO);
    table.tableColumns[1].hidden = YES;
    pump();
    ASSERT_EQ(table.tableColumns[0].width, 240);
    ASSERT_EQ(table.tableColumns[2].width, 611);
    table.tableColumns[2].hidden = YES;
    pump();
    ASSERT_EQ(table.tableColumns[0].width, 868);
    [window close];
}

static void test_outline_cells_are_indented(void) {
    [NSApplication sharedApplication];
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 200;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.indentationPerLevel = 13;
    outline.autoresizesOutlineColumn = NO;
    TreeSource *source = [[TreeSource alloc] init];
    outline.dataSource = (id)source;
    NSWindow *window = show_table(outline, 400, YES);
    [outline expandItem:[outline itemAtRow:0]];
    pump();
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:0].origin.x, 25, 0.6);
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:0].size.width, 191, 0.6);
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:1].origin.x, 38, 0.6);
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:1].size.width, 178, 0.6);
    [window close];
}

static BOOL is_editing(NSWindow *window, NSTextField *field) {
    id responder = window.firstResponder;
    /* (macOS edits a field through a text view) */
    if ([responder isKindOfClass:[NSTextView class]]) responder = [responder delegate];
    return responder == field;
}

static NSWindow *show_views(NSArray<NSView *> *views) {
    NSWindow *window = new_window(400, 300);
    for (NSView *view in views) [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* A window whose program names no first responder gives the focus to a table or a text, from the top left */
static void test_initial_first_responder(void) {
    [NSApplication sharedApplication];
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0, 250, 80, 30)];
    NSTextField *label = [NSTextField labelWithString:@"label"];
    label.frame = NSMakeRect(0, 220, 80, 20);
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"a"]];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    scroll.documentView = table;
    NSWindow *window = show_views(@[ scroll, button, label ]);
    ASSERT_TRUE(window.firstResponder == table);
    [window close];

    /* of two beside each other the left one, whatever the order they were added in */
    NSTextField *right = [[NSTextField alloc] initWithFrame:NSMakeRect(200, 110, 100, 22)];
    NSTextField *left = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 100, 100, 22)];
    window = show_views(@[ right, left ]);
    ASSERT_TRUE(is_editing(window, left));
    [window close];

    /* else the higher one */
    NSTextField *low = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 100, 100, 22)];
    NSTextField *high = [[NSTextField alloc] initWithFrame:NSMakeRect(200, 130, 100, 22)];
    window = show_views(@[ low, high ]);
    ASSERT_TRUE(is_editing(window, high));
    [window close];
}

/* A view which goes into a cell of a selected row later hears the row's background style when it is added, also deep
   in a plain view and when it goes into the row view itself; it keeps the style when it leaves (measured on macOS 27) */
static void test_views_added_later_hear_the_row_style(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 3;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 17)];
        NSTextField *text = [NSTextField labelWithString:@"x"];
        [cell addSubview:text];
        cell.textField = text;
        return cell;
    };
    NSTableView *table = table_of(owner, @[ @200 ]);
    NSWindow *window = show_table(table, 300, YES);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    pump();
    NSTableRowView *row = [table rowViewAtRow:0 makeIfNecessary:NO];
    NSTableCellView *cell = [table viewAtColumn:0 row:0 makeIfNecessary:NO];
    ASSERT_TRUE(row != nil && cell != nil);
    row.emphasized = YES;
    ASSERT_EQ(row.interiorBackgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleEmphasized);

    NSTextField *late = [NSTextField labelWithString:@"late"];
    ASSERT_EQ(late.cell.backgroundStyle, NSBackgroundStyleNormal);
    [cell addSubview:late];
    ASSERT_EQ(late.cell.backgroundStyle, NSBackgroundStyleEmphasized);
    NSView *box = [[NSView alloc] initWithFrame:NSZeroRect];
    NSTextField *deep = [NSTextField labelWithString:@"deep"];
    [box addSubview:deep];
    [cell addSubview:box];
    ASSERT_EQ(deep.cell.backgroundStyle, NSBackgroundStyleEmphasized);
    NSTextField *inRow = [NSTextField labelWithString:@"row"];
    [row addSubview:inRow];
    ASSERT_EQ(inRow.cell.backgroundStyle, NSBackgroundStyleEmphasized);
    [late removeFromSuperview];
    ASSERT_EQ(late.cell.backgroundStyle, NSBackgroundStyleEmphasized);

    /* a row which is not selected leaves the style of a view which goes into it as it is */
    NSTableCellView *other = [table viewAtColumn:0 row:1 makeIfNecessary:NO];
    NSTextField *plainLate = [NSTextField labelWithString:@"plain"];
    plainLate.cell.backgroundStyle = NSBackgroundStyleEmphasized;
    [other addSubview:plainLate];
    ASSERT_EQ(plainLate.cell.backgroundStyle, NSBackgroundStyleEmphasized);
    [window close];
}

@interface MarkedRowView : NSTableRowView
@end
@implementation MarkedRowView
@end

/* A delegate which makes the row views of the even rows only */
@interface SomeRowViewsOwner : LayoutOwner
@end
@implementation SomeRowViewsOwner
- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    return row % 2 == 0 ? [[MarkedRowView alloc] initWithFrame:NSZeroRect] : nil;
}
@end

/* Where the delegate gives no row view (the table makes its own) or no cell view for some rows, every row still has
   its own row view, and the cells are found by their column and row, as in AppKit */
static void test_row_views_where_the_delegate_gives_none(void) {
    SomeRowViewsOwner *owner = [[SomeRowViewsOwner alloc] init];
    owner->rows = 5;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        if (row == 1 || (row == 3 && [column.identifier isEqual:@"0"])) return nil;
        NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = [NSString stringWithFormat:@"%@-%d", column.identifier, (int)row];
        return cell;
    };
    NSTableView *table = table_of(owner, @[ @100, @100 ]);
    NSWindow *window = show_table(table, 400, YES);
    for (NSInteger row = 0; row < 5; row++) {
        NSTableRowView *view = [table rowViewAtRow:row makeIfNecessary:NO];
        ASSERT_TRUE(view != nil);
        ASSERT_EQ([view isKindOfClass:[MarkedRowView class]], row % 2 == 0);
        ASSERT_EQ([table rowForView:view], row);
        ASSERT_DOUBLE_EQ([view convertRect:view.bounds toView:table].origin.y, [table rectOfRow:row].origin.y, 0.6);
    }
    ASSERT_TRUE([table viewAtColumn:0 row:1 makeIfNecessary:NO] == nil);
    ASSERT_TRUE([table viewAtColumn:1 row:1 makeIfNecessary:NO] == nil);
    ASSERT_TRUE([table viewAtColumn:0 row:3 makeIfNecessary:NO] == nil);
    ASSERT_TRUE([[table viewAtColumn:1 row:3 makeIfNecessary:NO].identifier isEqual:@"1-3"]);
    ASSERT_TRUE([[table viewAtColumn:0 row:4 makeIfNecessary:NO].identifier isEqual:@"0-4"]);
    ASSERT_EQ([table columnForView:[table viewAtColumn:1 row:3 makeIfNecessary:NO]], 1);
    [window close];
}

/* As AppKit: inserted, removed and moved rows leave the views of the other rows as they are (only new rows ask the
   delegate), the selection moves with its rows, and a reload of some rows and columns makes only those cells again */
static void test_row_changes_keep_the_views_of_the_other_rows(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 6;
    __block int made = 0;
    owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
        made++;
        return [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    };
    NSTableView *table = table_of(owner, @[ @100, @100 ]);
    NSWindow *window = show_table(table, 400, YES);
    NSView *(^cell)(NSInteger, NSInteger) = ^NSView *(NSInteger column, NSInteger row) {
        return [table viewAtColumn:column row:row makeIfNecessary:NO];
    };
    NSMutableArray<NSView *> *before = [NSMutableArray array];
    for (NSInteger r = 0; r < 6; r++) {
        ASSERT_TRUE(cell(0, r) != nil);
        [before addObject:cell(0, r)];
    }
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];

    int was = made;
    owner->rows = 7;
    [table insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:2] withAnimation:NSTableViewAnimationEffectNone];
    pump();
    ASSERT_EQ(made - was, 2); /* the two cells of the new row */
    ASSERT_TRUE(cell(0, 0) == before[0] && cell(0, 1) == before[1]);
    ASSERT_TRUE(cell(0, 3) == before[2] && cell(0, 6) == before[5]);
    ASSERT_TRUE(cell(0, 2) != nil && ![before containsObject:cell(0, 2)]);
    ASSERT_EQ(table.selectedRow, 4);
    ASSERT_DOUBLE_EQ([cell(0, 3) convertRect:cell(0, 3).bounds toView:table].origin.y,
                     [table frameOfCellAtColumn:0 row:3].origin.y, 0.6);

    was = made;
    owner->rows = 6;
    [table removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:0] withAnimation:NSTableViewAnimationEffectNone];
    pump();
    ASSERT_EQ(made, was);
    ASSERT_TRUE(cell(0, 0) == before[1] && cell(0, 2) == before[2] && cell(0, 5) == before[5]);
    ASSERT_EQ(table.numberOfRows, 6);
    ASSERT_EQ(table.selectedRow, 3);
    ASSERT_TRUE(before[0].window == nil); /* (AppKit may keep it in the view of the row which went) */

    [table moveRowAtIndex:0 toIndex:3];
    pump();
    ASSERT_EQ(made, was);
    ASSERT_TRUE(cell(0, 3) == before[1] && cell(0, 2) == before[3] && cell(0, 0) != before[1]);
    ASSERT_EQ(table.selectedRow, 2);
    ASSERT_DOUBLE_EQ([cell(0, 3) convertRect:cell(0, 3).bounds toView:table].origin.y,
                     [table frameOfCellAtColumn:0 row:3].origin.y, 0.6);

    NSView *keep = cell(1, 1);
    NSView *old = cell(0, 1);
    [table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:1] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    pump();
    ASSERT_EQ(made - was, 1);
    ASSERT_TRUE(cell(0, 1) != old && cell(0, 1) != nil);
    ASSERT_TRUE(cell(1, 1) == keep);
    ASSERT_TRUE(cell(0, 2) == before[3]);
    [window close];
}

/* A list whose rows show its items */
@interface ItemsOwner : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    NSMutableArray<NSString *> *items;
    int counted, viewed, measured, selections;
    NSInteger outside; /* a row which was asked for and which the list does not have, -1 for none */
}
@end
@implementation ItemsOwner
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    counted++;
    return (NSInteger)items.count;
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    viewed++;
    if (row >= (NSInteger)items.count) outside = row;
    NSTextField *field = [tableView makeViewWithIdentifier:@"item" owner:nil];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = @"item";
    }
    field.stringValue = row < (NSInteger)items.count ? items[(NSUInteger)row] : @"(none)";
    return field;
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification { selections++; }
@end

@interface TallItemsOwner : ItemsOwner
@end
@implementation TallItemsOwner
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    measured++;
    if (row >= (NSInteger)items.count) {
        outside = row;
        return 10;
    }
    return [items[(NSUInteger)row] hasPrefix:@"tall"] ? 40 : 20;
}
@end

static NSTableView *table_of_items(ItemsOwner *owner, int count) {
    owner->items = [NSMutableArray array];
    owner->outside = -1;
    for (int i = 0; i < count; i++) [owner->items addObject:[NSString stringWithFormat:@"%d", i]];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.headerView = nil;
    table.rowHeight = 20;
    table.intercellSpacing = NSMakeSize(3, 0);
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"0"];
    column.width = 200;
    [table addTableColumn:column];
    table.dataSource = owner;
    table.delegate = owner;
    return table;
}

/* Whether the table has the rows of the list, and each shows its item at its place */
static BOOL shows_items(NSTableView *table, ItemsOwner *owner) {
    if (table.numberOfRows != (NSInteger)owner->items.count || owner->outside >= 0) return NO;
    CGFloat y = owner->items.count ? [table rectOfRow:0].origin.y : 0;
    for (NSInteger r = 0; r < table.numberOfRows; r++) {
        NSRect rect = [table rectOfRow:r];
        if (fabs(rect.origin.y - y) > 0.6) return NO;
        y += rect.size.height;
        NSTextField *field = [table viewAtColumn:0 row:r makeIfNecessary:NO];
        if (!field) continue;
        if (![field.stringValue isEqualToString:owner->items[(NSUInteger)r]]) return NO;
#ifndef __APPLE__ /* (AppKit's rows are on their way there for a while) */
        if (fabs([field convertRect:field.bounds toView:table].origin.y - [table frameOfCellAtColumn:0 row:r].origin.y) > 0.6) return NO;
#endif
    }
    return YES;
}

static NSIndexSet *only(NSInteger row) { return [NSIndexSet indexSetWithIndex:(NSUInteger)row]; }

static void remove_before_the_data(NSTableView *table, ItemsOwner *owner, NSInteger row) {
    [table beginUpdates];
    [table removeRowsAtIndexes:only(row) withAnimation:NSTableViewAnimationSlideUp];
    [table endUpdates];
    [owner->items removeObjectAtIndex:(NSUInteger)row];
}

static void insert_before_the_data(NSTableView *table, ItemsOwner *owner, NSInteger row, NSString *item) {
    [table beginUpdates];
    [table insertRowsAtIndexes:only(row) withAnimation:NSTableViewAnimationSlideDown];
    [owner->items insertObject:item atIndex:(NSUInteger)row];
    [table endUpdates];
}

/* A program may tell the table of its rows before it changes its data: the table counts for itself, as AppKit's, and
   does not ask for the number of rows, which is still the old one */
static void test_rows_change_before_the_data(void) {
    ItemsOwner *owner = [[ItemsOwner alloc] init];
    NSTableView *table = table_of_items(owner, 3);
    NSWindow *window = show_table(table, 300, YES);
    ASSERT_TRUE(shows_items(table, owner));
    [table selectRowIndexes:only(0) byExtendingSelection:NO];
    owner->counted = owner->viewed = owner->selections = 0;

    remove_before_the_data(table, owner, 0);
    ASSERT_EQ(table.numberOfRows, 2);
    ASSERT_EQ(table.selectedRow, -1);
    ASSERT_EQ(owner->selections, 1);
    ASSERT_TRUE(shows_items(table, owner));
    pump();
    ASSERT_TRUE(shows_items(table, owner));
    ASSERT_EQ(owner->viewed, 0);

    /* the last row, which is selected and is the one a program adds after */
    [table selectRowIndexes:only(1) byExtendingSelection:NO];
    remove_before_the_data(table, owner, 1);
    ASSERT_EQ(table.numberOfRows, 1);
    ASSERT_EQ(table.selectedRow, -1);

    insert_before_the_data(table, owner, 1, @"new");
    ASSERT_EQ(table.numberOfRows, 2);
    ASSERT_TRUE([table viewAtColumn:0 row:1 makeIfNecessary:NO] != nil);
    [table selectRowIndexes:only(1) byExtendingSelection:NO];
    ASSERT_EQ(table.selectedRow, 1);
    pump();
    ASSERT_TRUE(shows_items(table, owner));

    /* between rows which stay: the selection moves with its row, and nothing is told of that */
    owner->selections = owner->viewed = 0;
    insert_before_the_data(table, owner, 1, @"between");
    ASSERT_EQ(owner->viewed, 1);
    ASSERT_TRUE(shows_items(table, owner));
    ASSERT_EQ(table.selectedRow, 2);
    ASSERT_EQ(owner->selections, 0);

    /* down to none and up again */
    while (owner->items.count) remove_before_the_data(table, owner, 0);
    ASSERT_EQ(table.numberOfRows, 0);
    pump();
    insert_before_the_data(table, owner, 0, @"first");
    ASSERT_TRUE(shows_items(table, owner));
    ASSERT_EQ(owner->counted, 0);
    [window close];
}

/* Several changes in one update, told before the data changes: views are asked for at the last endUpdates */
static void test_several_row_changes_in_one_update(void) {
    ItemsOwner *owner = [[ItemsOwner alloc] init];
    NSTableView *table = table_of_items(owner, 4);
    NSWindow *window = show_table(table, 300, YES);
    [table selectRowIndexes:only(3) byExtendingSelection:NO];
    owner->counted = owner->viewed = owner->selections = 0;
    [table beginUpdates];
    [table removeRowsAtIndexes:only(0) withAnimation:NSTableViewAnimationEffectNone];
    ASSERT_EQ(table.numberOfRows, 3);
    [table beginUpdates];
    [table insertRowsAtIndexes:only(1) withAnimation:NSTableViewAnimationEffectNone];
    [table endUpdates];
    ASSERT_EQ(table.numberOfRows, 4);
    [table moveRowAtIndex:3 toIndex:0];
    ASSERT_EQ(owner->viewed, 0);
    ASSERT_EQ(table.selectedRow, 0);
    owner->items = [@[ @"3", @"1", @"new", @"2" ] mutableCopy];
    [table endUpdates];
    ASSERT_EQ(owner->viewed, 1);
    ASSERT_EQ(owner->counted, 0);
    ASSERT_EQ(owner->selections, 0);
    ASSERT_EQ(table.selectedRow, 0);
    ASSERT_TRUE(shows_items(table, owner));
    pump();
    ASSERT_TRUE(shows_items(table, owner));

    /* a row which came and went */
    owner->viewed = 0;
    [table beginUpdates];
    [table insertRowsAtIndexes:only(1) withAnimation:NSTableViewAnimationEffectNone];
    [table removeRowsAtIndexes:only(1) withAnimation:NSTableViewAnimationEffectNone];
    [table endUpdates];
    ASSERT_EQ(owner->viewed, 0);
    ASSERT_TRUE(shows_items(table, owner));
    [window close];
}

/* Only the heights of new rows are asked for, when their data is there */
static void test_heights_of_rows_told_before_the_data(void) {
    TallItemsOwner *owner = [[TallItemsOwner alloc] init];
    NSTableView *table = table_of_items(owner, 3);
    NSWindow *window = show_table(table, 300, YES);
    [table layoutSubtreeIfNeeded];
    owner->measured = 0;
    insert_before_the_data(table, owner, 1, @"tall");
#ifndef __APPLE__
    ASSERT_EQ(owner->measured, 1); /* (AppKit may ask again for one it shows) */
#endif
    ASSERT_TRUE(shows_items(table, owner));
    ASSERT_DOUBLE_EQ([table rectOfRow:1].size.height, 40, 0.6);
    ASSERT_DOUBLE_EQ([table rectOfRow:2].size.height, 20, 0.6);

    owner->measured = 0;
    [table beginUpdates];
    [table moveRowAtIndex:1 toIndex:3];
    owner->items = [@[ @"0", @"1", @"2", @"tall" ] mutableCopy];
    [table endUpdates];
    ASSERT_TRUE(shows_items(table, owner));
    ASSERT_DOUBLE_EQ([table rectOfRow:1].size.height, 20, 0.6);
    ASSERT_DOUBLE_EQ([table rectOfRow:3].size.height, 40, 0.6);
    remove_before_the_data(table, owner, 3);
    remove_before_the_data(table, owner, 0);
    ASSERT_TRUE(shows_items(table, owner));
    ASSERT_DOUBLE_EQ([table rectOfRow:1].size.height, 20, 0.6);
    pump();
    ASSERT_TRUE(shows_items(table, owner));
    [window close];
}

#ifndef __APPLE__
/* A table which has not read its rows yet reads them once, with the changes (AppKit may read them when it is told of
   the change, and then counts it twice if the data had it already) */
static void test_rows_change_before_they_are_read(void) {
    for (int remove = 0; remove < 2; remove++) {
        ItemsOwner *owner = [[ItemsOwner alloc] init];
        NSTableView *table = table_of_items(owner, 3);
        if (remove) {
            [owner->items removeObjectAtIndex:1];
            [table removeRowsAtIndexes:only(1) withAnimation:NSTableViewAnimationEffectNone];
        } else {
            [owner->items addObject:@"new"];
            [table insertRowsAtIndexes:only(3) withAnimation:NSTableViewAnimationEffectNone];
        }
        NSWindow *window = show_table(table, 300, YES);
        ASSERT_TRUE(shows_items(table, owner));
        [window close];
    }
}

/* Rows which are not there are refused (AppKit raises an exception, and has the same rows after it) */
static void test_rows_which_are_not_there_are_refused(void) {
    ItemsOwner *owner = [[ItemsOwner alloc] init];
    NSTableView *table = table_of_items(owner, 3);
    NSWindow *window = show_table(table, 300, YES);
    [table removeRowsAtIndexes:only(3) withAnimation:NSTableViewAnimationEffectNone];
    [table insertRowsAtIndexes:only(4) withAnimation:NSTableViewAnimationEffectNone];
    [table moveRowAtIndex:3 toIndex:0];
    [table moveRowAtIndex:0 toIndex:3];
    [table moveRowAtIndex:-1 toIndex:0];
    pump();
    ASSERT_TRUE(shows_items(table, owner));
    [window close];
}
#endif

/* --- Selecting rows which the table does not know --- */

@interface SelectionOwner : LayoutOwner {
@public
    int changes; /* how often the table told that its selection changed */
}
@end
@implementation SelectionOwner
- (void)tableViewSelectionDidChange:(NSNotification *)notification { changes++; }
@end

/* A program adds an item to its data and selects it before it tells the table: the table keeps its selection and tells
   nothing, so the program does not take it for a choice of the user. It is the same when only one of several rows is
   unknown. After the reload the new row can be selected. */
static void test_selecting_a_row_which_is_not_there_keeps_the_selection(void) {
    for (int multiple = 0; multiple < 2; multiple++) {
        SelectionOwner *owner = [[SelectionOwner alloc] init];
        owner->rows = 3;
        NSTableView *table = table_of(owner, @[ @100 ]);
        table.allowsMultipleSelection = multiple;
        NSWindow *window = show_table(table, 300, YES);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        owner->changes = 0;

        owner->rows = 4;
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
        ASSERT_EQ(table.selectedRow, 1);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:YES];
        ASSERT_EQ(table.selectedRow, 1);
        NSMutableIndexSet *known_and_unknown = [NSMutableIndexSet indexSetWithIndex:0];
        [known_and_unknown addIndex:3];
        [table selectRowIndexes:known_and_unknown byExtendingSelection:NO];
        ASSERT_EQ(table.selectedRow, 1);
        ASSERT_EQ((int)table.numberOfSelectedRows, 1);
        ASSERT_EQ(owner->changes, 0);

        [table reloadData];
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
        ASSERT_EQ(table.selectedRow, 3);
        ASSERT_EQ(owner->changes, 1);

        /* an empty set is no unknown row: it takes the selection away */
        [table selectRowIndexes:[NSIndexSet indexSet] byExtendingSelection:NO];
        ASSERT_EQ(table.selectedRow, -1);
        ASSERT_EQ(owner->changes, 2);
        [window close];
    }
}

static void test_selecting_a_row_which_is_not_there_keeps_the_selection_of_an_outline(void) {
    TreeSource *source = [[TreeSource alloc] init];
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"0"];
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.dataSource = source;
    NSWindow *window = show_table(outline, 300, YES);
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    ASSERT_EQ(outline.selectedRow, 0);
    /* (the child has no row while its parent is collapsed) */
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    ASSERT_EQ(outline.selectedRow, 0);
    [outline expandItem:@"parent"];
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    ASSERT_EQ(outline.selectedRow, 1);
    [window close];
}

static void test_deselect_all_keeps_the_selection_when_it_may_not_be_empty(void) {
    SelectionOwner *owner = [[SelectionOwner alloc] init];
    owner->rows = 3;
    NSTableView *table = table_of(owner, @[ @100 ]);
    NSWindow *window = show_table(table, 300, YES);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    owner->changes = 0;
    table.allowsEmptySelection = NO;
    [table deselectAll:nil];
    ASSERT_EQ(table.selectedRow, 1);
    ASSERT_EQ(owner->changes, 0);
    table.allowsEmptySelection = YES;
    [table deselectAll:nil];
    ASSERT_EQ(table.selectedRow, -1);
    ASSERT_EQ(owner->changes, 1);
    [window close];
}

/* --- The header and the coordinates of the rows ---
   The header is not in the table: the coordinates of the table begin at its first row, the header lies over the top of
   what shows, and the table can be scrolled until its top is just below it. */

/* 100 rows of 20 points, a header of 28 or none, in a scroll view of 320 x 240 */
static NSTableView *table_of_hundred(LayoutOwner *owner, BOOL header, NSWindow **window) {
    owner->rows = 100;
    NSTableView *table = table_of(owner, @[ @100, @100 ]);
    table.style = NSTableViewStylePlain;
    table.intercellSpacing = NSMakeSize(17, 0);
    table.rowHeight = 20;
    if (!header) table.headerView = nil;
    *window = show_table(table, 320, YES);
    [table reloadData];
    pump();
    return table;
}

static BOOL is_in(NSView *view, NSView *other) {
    while (view && view != other) view = view.superview;
    return view != nil;
}

/* The row whose view is at a point this far below the top of the scroll view, by the window's points; -2: the header is */
static NSInteger row_below_top(NSTableView *table, CGFloat below) {
    NSScrollView *scroll = table.enclosingScrollView;
    NSPoint inWindow = [scroll convertPoint:NSMakePoint(60, below) toView:nil];
    if (fabs(inWindow.y - (240 - below)) > 0.6) return -3;
    NSView *hit = [scroll hitTest:[scroll.superview convertPoint:inWindow fromView:nil]];
    if ([hit isKindOfClass:[NSTableHeaderView class]]) return hit == table.headerView ? -2 : -3;
    if (!is_in(hit, table)) return -3;
    return [table rowAtPoint:[table convertPoint:inWindow fromView:nil]];
}

/* The same for a scroll view of any height, by the coordinates alone */
static NSInteger row_at_height(NSTableView *table, CGFloat below) {
    return [table rowAtPoint:[table convertPoint:NSMakePoint(60, below) fromView:table.enclosingScrollView]];
}

/* What shows of the table begins this far below its top */
#define ASSERT_SHOWS_FROM(table, start)                                                                            \
    do {                                                                                                           \
        ASSERT_DOUBLE_EQ(table.enclosingScrollView.documentVisibleRect.origin.y, start, 0.6);                      \
        ASSERT_DOUBLE_EQ(table.enclosingScrollView.contentView.documentVisibleRect.origin.y, start, 0.6);          \
        ASSERT_DOUBLE_EQ(table.visibleRect.origin.y, start, 0.6);                                                  \
        ASSERT_DOUBLE_EQ([table convertPoint:NSZeroPoint toView:table.enclosingScrollView].y, -(start), 0.6);      \
    } while (0)

static void check_row_places(BOOL header) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSWindow *window = nil;
    NSTableView *table = table_of_hundred(owner, header, &window);
    NSScrollView *scroll = table.enclosingScrollView;
    CGFloat top = header ? 28 : 0, from = -top;

    /* the table's own coordinates know nothing of the header, scrolled or not */
    for (int scrolled = 0; scrolled < 2; scrolled++) {
        if (scrolled) [table scrollRowToVisible:50];
        ASSERT_DOUBLE_EQ(table.frame.origin.y, 0, 0);
        ASSERT_DOUBLE_EQ(table.frame.size.height, 2000, 0.6);
        ASSERT_DOUBLE_EQ([table rectOfRow:0].origin.y, 0, 0);
        ASSERT_DOUBLE_EQ([table rectOfRow:3].origin.y, 60, 0);
        ASSERT_DOUBLE_EQ([table frameOfCellAtColumn:1 row:3].origin.y, 60, 0);
        ASSERT_EQ([table rowAtPoint:NSMakePoint(5, 0)], 0);
        ASSERT_EQ([table rowAtPoint:NSMakePoint(5, 28)], 1);
        ASSERT_EQ([table rowAtPoint:NSMakePoint(5, -10)], -1);
        ASSERT_DOUBLE_EQ(scroll.contentView.frame.origin.y, 0, 0);
        ASSERT_DOUBLE_EQ(scroll.contentView.frame.size.height, 240, 0);
        ASSERT_DOUBLE_EQ(scroll.contentSize.height, 240, 0);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.size.height, 240, 0);
        /* row 50 is at the bottom (macOS 27 leaves 16 points below it, for the round corner of the window) */
        if (scrolled) {
            from = scroll.documentVisibleRect.origin.y;
            ASSERT_TRUE(from >= 779.4 && from <= 796.6);
        }
        ASSERT_SHOWS_FROM(table, from);
        ASSERT_EQ(row_below_top(table, 5), header ? -2 : (NSInteger)((from + 5) / 20));
        ASSERT_EQ(row_below_top(table, 21), header ? -2 : (NSInteger)((from + 21) / 20));
        ASSERT_EQ(row_below_top(table, 41), (NSInteger)((from + 41) / 20));
        ASSERT_EQ(row_below_top(table, 150), (NSInteger)((from + 150) / 20));
    }

    /* a row which shows stays; one above comes out from under the header; the first one with all above it */
    [table scrollRowToVisible:44];
    ASSERT_SHOWS_FROM(table, from);
    [table scrollRowToVisible:10];
    ASSERT_SHOWS_FROM(table, 200 - top);
    [table scrollRowToVisible:0];
    ASSERT_SHOWS_FROM(table, -top);
    /* a point goes to the top of the clip view, which is under the header; there is nothing beyond the header's room */
    [table scrollPoint:NSMakePoint(0, 300)];
    ASSERT_SHOWS_FROM(table, 300);
    [table scrollPoint:NSMakePoint(0, 0)];
    ASSERT_SHOWS_FROM(table, 0);
    [table scrollPoint:NSMakePoint(0, -100)];
    ASSERT_SHOWS_FROM(table, -top);
    [scroll.contentView scrollToPoint:NSMakePoint(0, 100)];
    ASSERT_SHOWS_FROM(table, 100);
    [table scrollPoint:NSMakePoint(0, 5000)];
    ASSERT_SHOWS_FROM(table, 1760);
    [table scrollRectToVisible:NSMakeRect(0, 200, 10, 20)];
    ASSERT_SHOWS_FROM(table, 200 - top);
    [window close];
}

static void test_rows_of_a_table_with_a_header(void) { check_row_places(YES); }
static void test_rows_of_a_table_without_a_header(void) { check_row_places(NO); }

static void test_header_is_in_a_clip_view_of_its_own(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSWindow *window = nil;
    NSTableView *table = table_of_hundred(owner, YES, &window);
    NSScrollView *scroll = table.enclosingScrollView;
    NSTableHeaderView *header = table.headerView;
    for (int scrolled = 0; scrolled < 2; scrolled++) {
        if (scrolled) [table scrollPoint:NSMakePoint(0, 300)];
        NSView *clip = header.superview;
        ASSERT_TRUE([clip isKindOfClass:[NSClipView class]] && clip != scroll.contentView);
        ASSERT_TRUE(clip.superview == scroll && table.superview == scroll.contentView);
        ASSERT_TRUE(![table.subviews containsObject:header] && !is_in(header, table));
        ASSERT_TRUE(header.enclosingScrollView != scroll);
        ASSERT_TRUE(header.window == window);
        ASSERT_DOUBLE_EQ(clip.frame.origin.y, 0, 0);
        ASSERT_DOUBLE_EQ(clip.frame.size.height, 28, 0);
        ASSERT_DOUBLE_EQ(header.frame.origin.y, 0, 0);
        ASSERT_DOUBLE_EQ(header.frame.size.height, 28, 0);
        ASSERT_DOUBLE_EQ(header.frame.size.width, table.frame.size.width, 0.6);
        NSRect r = [header convertRect:header.bounds toView:nil];
        ASSERT_DOUBLE_EQ(r.origin.x, 0, 0.6);
        ASSERT_DOUBLE_EQ(r.origin.y, 212, 0.6);
        ASSERT_DOUBLE_EQ(r.size.height, 28, 0.6);
    }
    [window close];
}

/* The rows move up when the header goes; a new one shows, and the table keeps the focus */
static void test_header_set_and_taken_away_later(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSWindow *window = nil;
    NSTableView *table = table_of_hundred(owner, NO, &window);
    [window makeFirstResponder:table];
    ASSERT_EQ(row_below_top(table, 5), 0);
    NSTableHeaderView *header = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 320, 28)];
    table.headerView = header;
    pump();
    ASSERT_TRUE(header.superview != nil);
    ASSERT_TRUE(window.firstResponder == table);
    [table scrollRowToVisible:0];
    ASSERT_SHOWS_FROM(table, -28);
    ASSERT_EQ(row_below_top(table, 5), -2);
    ASSERT_EQ(row_below_top(table, 40), 0);
    table.headerView = nil;
    pump();
    ASSERT_TRUE(!is_in(header, table.enclosingScrollView));
    ASSERT_TRUE(window.firstResponder == table);
    ASSERT_SHOWS_FROM(table, 0);
    ASSERT_EQ(row_below_top(table, 5), 0);
    ASSERT_DOUBLE_EQ(table.frame.size.height, 2000, 0.6);
    [window close];
}

/* A table stays where it is scrolled to when it gets a header, another one or none: the header lies over what showed at
   the top. Rows which leave room for the header are all below it. */
static void test_header_set_later_keeps_the_place(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSWindow *window = nil;
    NSTableView *table = table_of_hundred(owner, NO, &window);
    const CGFloat starts[] = { 0, 500, 1760 };
    for (int i = 0; i < 3; i++) {
        table.headerView = nil;
        pump();
        [table scrollPoint:NSMakePoint(0, starts[i])];
        ASSERT_SHOWS_FROM(table, starts[i]);
        for (int k = 0; k < 2; k++) { /* the first header, and a higher one in its place */
            table.headerView = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 320, k ? 40 : 28)];
            ASSERT_DOUBLE_EQ(table.enclosingScrollView.documentVisibleRect.origin.y, starts[i], 0.6);
            pump();
            ASSERT_SHOWS_FROM(table, starts[i]);
            ASSERT_EQ(row_below_top(table, 5), -2);
            ASSERT_EQ(row_below_top(table, 45), (NSInteger)((starts[i] + 45) / 20));
        }
        table.headerView = nil;
        ASSERT_DOUBLE_EQ(table.enclosingScrollView.documentVisibleRect.origin.y, starts[i], 0.6);
        pump();
        ASSERT_SHOWS_FROM(table, starts[i]);
    }
    [window close];

    owner->rows = 3;
    table = table_of(owner, @[ @100, @100 ]);
    table.style = NSTableViewStylePlain;
    table.headerView = nil;
    window = show_table(table, 320, YES);
    ASSERT_SHOWS_FROM(table, 0);
    table.headerView = [[NSTableHeaderView alloc] init];
    ASSERT_DOUBLE_EQ(table.enclosingScrollView.documentVisibleRect.origin.y, -28, 0.6);
    pump();
    ASSERT_SHOWS_FROM(table, -28);
    ASSERT_EQ(row_below_top(table, 5), -2);
    ASSERT_EQ(row_below_top(table, 33), 0);
    [window close];
}

/* Where the vertical scroller of a scroll view is, from its top left; NSZeroRect when it does not show */
static NSRect scroller_place(NSScrollView *scroll) {
#ifdef __APPLE__
    return scroll.verticalScroller.frame;
#elif defined(_WIN32)
    for (_CRWin32View *part in _cr_win32_view([scroll _peer])->children) {
        if (!part->visible || part->height <= part->width || ![part isKindOfClass:[_CRWin32Control class]]) continue;
        return NSMakeRect(part->x, part->y, part->width, part->height);
    }
    return NSZeroRect;
#else
    GtkWidget *peer = (GtkWidget *)[scroll _peer];
    GtkWidget *bar = gtk_scrolled_window_get_vscrollbar(GTK_SCROLLED_WINDOW(peer));
    GdkRectangle r;
    if (!gtk_widget_get_visible(bar) || !_cr_gtk_bounds(bar, peer, &r)) return NSZeroRect;
    double x, y; /* (GTK 4 counts from inside of the border) */
    _cr_gtk_origin(peer, &x, &y);
    return NSMakeRect(r.x - x, r.y - y, r.width, r.height);
#endif
}

/* The header is as high as its frame says, and the vertical scroller is below it, not beside it */
static void test_header_height_and_the_scroller_below_it(void) {
    ASSERT_DOUBLE_EQ([[NSTableHeaderView alloc] init].frame.size.height, 28, 0);
    ASSERT_DOUBLE_EQ([[NSTableView alloc] init].headerView.frame.size.height, 28, 0);
    for (int border = 0; border < 2; border++) {
        const CGFloat heights[] = { 28, 17, 40, 0 };
        for (int i = 0; i < 4; i++) {
            LayoutOwner *owner = [[LayoutOwner alloc] init];
            owner->rows = 100;
            CGFloat h = heights[i];
            NSTableView *table = table_of(owner, @[ @100, @100 ]);
            table.style = NSTableViewStylePlain;
            table.intercellSpacing = NSMakeSize(17, 0);
            table.rowHeight = 20;
            if (i > 0) table.headerView = h ? [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 10, h)] : nil;
            /* (away from the round corners of the window, which macOS keeps scrollers out of) */
            NSWindow *window = new_window(400, 300);
            NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(40, 30, 320, 240)];
            scroll.hasVerticalScroller = YES;
            scroll.borderType = border ? NSLineBorder : NSNoBorder;
            scroll.documentView = table;
            [window.contentView addSubview:scroll];
            [window makeKeyAndOrderFront:nil];
            pump();
            ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, -h, 0.6);
            ASSERT_DOUBLE_EQ([table convertPoint:NSZeroPoint toView:scroll].y, border + h, 0.6);
            NSRect bar = scroller_place(scroll);
            ASSERT_DOUBLE_EQ(bar.origin.y, border + h, 0.6);
            ASSERT_DOUBLE_EQ(bar.size.height, 240 - 2 * border - h, 0.6);
            if (h) {
                NSTableHeaderView *header = table.headerView;
                ASSERT_DOUBLE_EQ(header.superview.frame.size.height, h, 0);
                ASSERT_DOUBLE_EQ(header.frame.size.height, h, 0);
                ASSERT_DOUBLE_EQ([header convertRect:header.bounds toView:scroll].origin.y, border, 0.6);
                /* another height counts when the scroll view places its parts again */
                [table scrollPoint:NSMakePoint(0, 300)];
                [header setFrameSize:NSMakeSize(header.frame.size.width, 50)];
                ASSERT_DOUBLE_EQ(header.superview.frame.size.height, h, 0);
                [scroll tile];
                pump();
                ASSERT_DOUBLE_EQ(header.superview.frame.size.height, 50, 0);
                ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 300, 0.6);
                ASSERT_DOUBLE_EQ(scroller_place(scroll).origin.y, border + 50, 0.6);
                /* no header: the scroller has all the height */
                table.headerView = nil;
                pump();
                ASSERT_DOUBLE_EQ(scroller_place(scroll).origin.y, border, 0.6);
                ASSERT_DOUBLE_EQ(scroller_place(scroll).size.height, 240 - 2 * border, 0.6);
            }
            [window close];
        }
    }
}

/* Outside of a scroll view a table has a header which nothing shows; in one again the header shows again */
static void test_table_moves_out_of_its_scroll_view(void) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    NSWindow *window = nil;
    NSTableView *table = table_of_hundred(owner, YES, &window);
    NSTableHeaderView *header = table.headerView;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    window.contentView = content;
    table.frame = NSMakeRect(0, 0, 320, 240);
    [content addSubview:table];
    pump();
    ASSERT_TRUE(table.headerView == header && !is_in(header, content));
    ASSERT_TRUE(table.superview == content);
    ASSERT_DOUBLE_EQ([table rectOfRow:0].origin.y, 0, 0);

    NSScrollView *second = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    window.contentView = second;
    second.documentView = table;
    pump();
    ASSERT_TRUE(header.superview.superview == second);
    ASSERT_EQ(row_below_top(table, 5), -2);
    ASSERT_EQ(row_below_top(table, 40), 0);

    /* another document in its place */
    second.documentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    pump();
    ASSERT_TRUE(!is_in(header, second));
    ASSERT_DOUBLE_EQ(second.documentVisibleRect.origin.x, 0, 0);
    [window close];
}

/* Overrides -setFrame:, and notes what it is told */
@interface FrameToldTable : NSTableView {
@public
    int frames, sizes;
    NSRect last;
}
@end
@implementation FrameToldTable
- (void)setFrame:(NSRect)frame {
    frames++;
    last = frame;
    [super setFrame:frame];
}
- (void)setFrameSize:(NSSize)size {
    sizes++;
    [super setFrameSize:size];
}
@end

/* As AppKit: a table is given its frame with -setFrame: when what shows of it changes, with a header and without; the
   frame's origin is that of its own coordinates, not the place below the header. More rows change its size alone. */
static void test_a_table_hears_of_its_frame(void) {
    for (int header = 0; header < 2; header++) {
        LayoutOwner *owner = [[LayoutOwner alloc] init];
        owner->rows = 3;
        FrameToldTable *table = [[FrameToldTable alloc] initWithFrame:NSZeroRect];
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"0"];
        column.width = 100;
        [table addTableColumn:column];
        table.style = NSTableViewStylePlain;
        table.rowHeight = 20;
        table.intercellSpacing = NSMakeSize(17, 0);
        if (!header) table.headerView = nil;
        table.dataSource = owner;
        table.delegate = owner;
        NSWindow *window = show_table(table, 320, YES);
        table->frames = 0;
        [window setContentSize:NSMakeSize(400, 240)];
        pump();
        ASSERT_TRUE(table->frames >= 1);
        ASSERT_TRUE(NSEqualPoints(table->last.origin, NSZeroPoint));
        ASSERT_DOUBLE_EQ(table->last.size.width, 400, 0.6);
        ASSERT_DOUBLE_EQ(table.frame.size.width, 400, 0.6);
        table->frames = 0;
        [window setContentSize:NSMakeSize(400, 300)];
        pump();
        ASSERT_TRUE(table->frames >= 1);
        ASSERT_DOUBLE_EQ(table->last.size.height, header ? 272 : 300, 0.6);
        ASSERT_EQ(row_at_height(table, header ? 33 : 5), 0);
        /* at rest */
        table->frames = table->sizes = 0;
        pump();
        ASSERT_EQ(table->frames + table->sizes, 0);

        owner->rows = 50;
        [table reloadData];
        pump();
        ASSERT_TRUE(table->sizes >= 1);
        ASSERT_DOUBLE_EQ(table.frame.size.height, 1000, 0.6);
        ASSERT_EQ(row_at_height(table, header ? 33 : 5), 0);
        [window close];
    }
}

/* A table is as tall as its rows, and at least as what shows below its header, wherever its scroll view is; its
   autoresizing mask changes nothing in that */
static void check_table_scrolls(NSTableView *table, LayoutOwner *owner) {
    NSScrollView *scroll = table.enclosingScrollView;
    CGFloat header = table.headerView ? table.headerView.frame.size.height : 0;
    NSInteger last = owner->rows - 1;
    CGFloat rowsEnd = NSMaxY([table rectOfRow:last]), room = scroll.contentSize.height - header;
    ASSERT_TRUE(room > 20);
    ASSERT_DOUBLE_EQ(table.frame.size.height, rowsEnd > room ? rowsEnd : room, 1.1);
    [table scrollRowToVisible:last];
    pump();
    ASSERT_TRUE(NSMaxY(scroll.contentView.documentVisibleRect) >= rowsEnd - 1.1);
    ASSERT_TRUE(NSMinY(scroll.contentView.documentVisibleRect) <= NSMinY([table rectOfRow:last]));
    [table scrollRowToVisible:0];
    pump();
    ASSERT_TRUE(NSMinY(scroll.contentView.documentVisibleRect) <= 0);
}

static void check_table_scrolls_in_a_page(BOOL tabs, BOOL header, NSUInteger mask, BOOL views) {
    LayoutOwner *owner = [[LayoutOwner alloc] init];
    owner->rows = 17;
    if (views) {
        owner->make = ^NSView *(NSTableColumn *column, NSInteger row) {
            return [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        };
    }
    NSTableView *table = table_of(owner, @[ @100, @120 ]);
    table.style = NSTableViewStyleFullWidth;
    table.autoresizingMask = mask;
    if (!header) table.headerView = nil;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.hasVerticalScroller = YES;
    scroll.documentView = table;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 380, 180)];
    [page addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:page.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:page.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:page.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:page.bottomAnchor],
    ]];
    NSWindow *window = new_window(400, 240);
    NSTabView *tabView = nil;
    if (tabs) {
        tabView = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 400, 240)];
        for (int i = 0; i < 2; i++) {
            NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:@(i)];
            item.label = i ? @"Other" : @"Table";
            item.view = i ? [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 380, 180)] : page;
            [tabView addTabViewItem:item];
        }
    }
    window.contentView = tabView ?: page;
    [window makeKeyAndOrderFront:nil];
    pump();
    check_table_scrolls(table, owner);
    [window setContentSize:NSMakeSize(400, 700)];
    pump();
    check_table_scrolls(table, owner);
    [window setContentSize:NSMakeSize(400, 200)];
    pump();
    check_table_scrolls(table, owner);
    if (tabView) {
        /* (rows which come while another page shows) */
        [tabView selectTabViewItemAtIndex:1];
        pump();
        owner->rows = 25;
        [table reloadData];
        [tabView selectTabViewItemAtIndex:0];
        pump();
        check_table_scrolls(table, owner);
    }
    [window close];
}

static void test_a_table_with_a_header_scrolls_in_a_tab_view(void) {
    check_table_scrolls_in_a_page(YES, YES, 0, NO);
    check_table_scrolls_in_a_page(YES, YES, NSViewWidthSizable | NSViewHeightSizable, NO);
    check_table_scrolls_in_a_page(YES, YES, NSViewWidthSizable | NSViewHeightSizable, YES);
}

static void test_a_table_without_a_header_scrolls_in_a_tab_view(void) {
    check_table_scrolls_in_a_page(YES, NO, 0, NO);
    check_table_scrolls_in_a_page(YES, NO, NSViewWidthSizable | NSViewHeightSizable, YES);
}

static void test_the_autoresizing_mask_of_a_table_does_not_change_its_height(void) {
    check_table_scrolls_in_a_page(NO, YES, NSViewWidthSizable | NSViewHeightSizable, NO);
    check_table_scrolls_in_a_page(NO, NO, NSViewWidthSizable | NSViewHeightSizable, NO);
    check_table_scrolls_in_a_page(NO, YES, NSViewWidthSizable | NSViewHeightSizable, YES);
}

void run_table_layout_tests(void) {
    RUN_TEST(test_a_table_with_a_header_scrolls_in_a_tab_view);
    RUN_TEST(test_a_table_without_a_header_scrolls_in_a_tab_view);
    RUN_TEST(test_the_autoresizing_mask_of_a_table_does_not_change_its_height);
    RUN_TEST(test_a_table_hears_of_its_frame);
    RUN_TEST(test_rows_of_a_table_with_a_header);
    RUN_TEST(test_rows_of_a_table_without_a_header);
    RUN_TEST(test_header_is_in_a_clip_view_of_its_own);
    RUN_TEST(test_header_set_and_taken_away_later);
    RUN_TEST(test_header_set_later_keeps_the_place);
    RUN_TEST(test_header_height_and_the_scroller_below_it);
    RUN_TEST(test_table_moves_out_of_its_scroll_view);
    RUN_TEST(test_table_defaults);
    RUN_TEST(test_row_views_where_the_delegate_gives_none);
    RUN_TEST(test_row_changes_keep_the_views_of_the_other_rows);
    RUN_TEST(test_rows_change_before_the_data);
    RUN_TEST(test_several_row_changes_in_one_update);
    RUN_TEST(test_heights_of_rows_told_before_the_data);
#ifndef __APPLE__
    RUN_TEST(test_rows_change_before_they_are_read);
    RUN_TEST(test_rows_which_are_not_there_are_refused);
#endif
    RUN_TEST(test_selecting_a_row_which_is_not_there_keeps_the_selection);
    RUN_TEST(test_selecting_a_row_which_is_not_there_keeps_the_selection_of_an_outline);
    RUN_TEST(test_deselect_all_keeps_the_selection_when_it_may_not_be_empty);
    RUN_TEST(test_views_added_later_hear_the_row_style);
    RUN_TEST(test_cell_view_places_nothing);
    RUN_TEST(test_cell_view_autoresizing_masks);
    RUN_TEST(test_cell_view_constraints);
    RUN_TEST(test_custom_row_heights);
    RUN_TEST(test_columns_follow_the_width);
    RUN_TEST(test_columns_follow_the_width_in_the_same_picture);
    RUN_TEST(test_cells_follow_a_divider);
    RUN_TEST(test_cells_under_a_header_follow_a_divider);
    RUN_TEST(test_columns_with_room_to_spare);
    RUN_TEST(test_columns_a_little_too_wide_are_fitted);
    RUN_TEST(test_uniform_column_autoresizing);
    RUN_TEST(test_single_column_that_fits_does_not_scroll);
    RUN_TEST(test_rows_follow_a_scroller_which_goes);
    RUN_TEST(test_hidden_column_leaves_its_width);
    RUN_TEST(test_outline_cells_are_indented);
    RUN_TEST(test_initial_first_responder);
}
