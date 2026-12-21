/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Times of NSTableView with a large table: `rows` rows of one text column (values from the data source) and the same
 * with cell views from the delegate, then with rows of variable heights. Public API only, so that the same program
 * measures any implementation. Usage: table-bench [rows]
 */

#import <AppKit/AppKit.h>
#include <windows.h>
#include <psapi.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

@interface BenchSource : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    NSInteger rows;
    long views, values;
}
@end

@implementation BenchSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return rows;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView; (void)column;
    values++;
    return [NSString stringWithFormat:@"Track %ld of the library", (long)row];
}
@end

/* Cells which are views made by the delegate */
@interface ViewSource : BenchSource
@end

@implementation ViewSource
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)column;
    views++;
    NSTableCellView *view = [tableView makeViewWithIdentifier:@"TextCell" owner:self];
    if (!view) {
        view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
        view.identifier = @"TextCell";
        NSTextField *field = [NSTextField labelWithString:@""];
        field.frame = NSMakeRect(0, 2, 260, 20);
        field.autoresizingMask = NSViewWidthSizable;
        [view addSubview:field];
        view.textField = field;
    }
    view.textField.stringValue = [NSString stringWithFormat:@"Track %ld of the library", (long)row];
    return view;
}
@end

/* The rows have heights of their own */
@interface VariableSource : BenchSource
@end

@implementation VariableSource
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    (void)tableView;
    return 20.0 + (CGFloat)(row % 5) * 4.0;
}
@end

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec * 1000.0 + (double)t.tv_nsec / 1e6;
}

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

/* What the program does from its event loop: deferred reloads, layout, painting */
static void pump(void) {
    for (int i = 0; i < 3; i++) {
        @autoreleasepool {
            _CRPlatformPumpMainLoop(1);
        }
    }
}

#define TIMED(name, ...) do { \
    double start = now(); \
    @autoreleasepool { __VA_ARGS__; } \
    double done = now(); \
    pump(); \
    printf("%-44s %10.1f ms  (+ %.1f ms layout/paint)\n", name, done - start, now() - done); \
    fflush(stdout); \
} while (0)

static size_t process_memory(BOOL peak) {
    PROCESS_MEMORY_COUNTERS counters;
    memset(&counters, 0, sizeof(counters));
    counters.cb = sizeof(counters);
    GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters));
    return peak ? counters.PeakWorkingSetSize : counters.WorkingSetSize;
}

static void print_memory(const char *what, size_t from, size_t now_bytes, long rows) {
    printf("%-44s %8.2f MB  (%+.2f MB, %.0f bytes per row)\n", what, (double)now_bytes / 1048576.0,
           ((double)now_bytes - (double)from) / 1048576.0, rows ? ((double)now_bytes - (double)from) / (double)rows : 0.0);
}

static void run(const char *title, int rows, BOOL cellViews, BOOL variable) {
    @autoreleasepool {
        printf("\n== %s, %d rows ==\n", title, rows);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 600)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 600)];
        NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 600)];
        table.allowsMultipleSelection = YES;
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
        column.title = @"Title";
        column.width = 260;
        [table addTableColumn:column];
        scroll.documentView = table;
        [window.contentView addSubview:scroll];
        BenchSource *source = variable ? [VariableSource new] : cellViews ? [ViewSource new] : [BenchSource new];
        source->rows = rows;
        [window makeKeyAndOrderFront:nil];
        pump();
        size_t memoryStart = process_memory(NO);
        double start = now();
        table.dataSource = source;
        table.delegate = source;
        pump();
        [table numberOfRows]; /* (the load is done when something asks for it) */
        printf("%-44s %10.1f ms\n", "set the data source and load", now() - start);
        print_memory("memory: loaded table", memoryStart, process_memory(NO), rows);

        TIMED("reloadData", [table reloadData]);
        TIMED("scroll to the last row", [table scrollRowToVisible:rows - 1]);
        TIMED("scroll to the middle row", [table scrollRowToVisible:rows / 2]);
        TIMED("scroll to the first row", [table scrollRowToVisible:0]);
        TIMED("1000 rectOfRow + rowAtPoint", {
            for (int i = 0; i < 1000; i++) {
                NSRect r = [table rectOfRow:(i * 7919) % rows];
                (void)[table rowAtPoint:NSMakePoint(10, NSMidY(r))];
            }
        });
        TIMED("select 1000 rows", [table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(10, 1000)]
                                     byExtendingSelection:NO]);
        TIMED("select all", [table selectAll:nil]);
        TIMED("deselect all", [table deselectAll:nil]);
        source->rows = rows + 100;
        TIMED("insert 100 rows in the middle", [table insertRowsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)rows / 2, 100)]
                                                            withAnimation:0]);
        source->rows = rows;
        TIMED("remove 100 rows from the middle", [table removeRowsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)rows / 2, 100)]
                                                              withAnimation:0]);
        TIMED("reload 100 rows", [table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 100)]
                                                  columnIndexes:[NSIndexSet indexSetWithIndex:0]]);
        printf("rows %ld, cell views asked for %ld, values read %ld\n", (long)table.numberOfRows, source->views, source->values);
        size_t before = process_memory(NO);
        TIMED("scroll through all rows", {
            for (NSInteger row = 0; row < table.numberOfRows; row += 40) {
                @autoreleasepool { [table scrollRowToVisible:row]; }
            }
        });
        print_memory("memory: after scrolling through, now", before, process_memory(NO), rows);
        size_t afterFirst = process_memory(NO);
        for (int pass = 0; pass < 2; pass++) {
            for (NSInteger row = 0; row < table.numberOfRows; row += 40) {
                @autoreleasepool { [table scrollRowToVisible:row]; }
            }
        }
        print_memory("memory: after two more passes", afterFirst, process_memory(NO), rows);
        [window close];
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        int rows = argc > 1 ? atoi(argv[1]) : 100000;
        [NSApplication sharedApplication];
        size_t base = process_memory(NO);
        run("values from the data source", rows, NO, NO);
        run("cell views from the delegate", rows, YES, NO);
        run("variable row heights", rows, NO, YES);
        print_memory("memory: peak of the process", base, process_memory(YES), rows);
    }
    return 0;
}
