/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Times of NSOutlineView with a large tree: one section, `folders` folders in it, `items` leaves in each. Public API
 * only, so that the same program measures any implementation. Usage: outline-bench [folders] [items]
 */

#import <AppKit/AppKit.h>
#include <windows.h>
#include <psapi.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

@interface BenchItem : NSObject {
@public
    NSArray<BenchItem *> *children;
    NSString *title;
}
@end

@implementation BenchItem
@end

@interface BenchSource : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate> {
@public
    BenchItem *root;
    long views, childCalls;
}
@end

@implementation BenchSource
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    (void)outlineView;
    return item ? (NSInteger)((BenchItem *)item)->children.count : 1;
}
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    (void)outlineView;
    childCalls++;
    return item ? ((BenchItem *)item)->children[(NSUInteger)index] : root;
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    (void)outlineView;
    return ((BenchItem *)item)->children.count > 0;
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item {
    (void)outlineView;
    return item == root;
}
- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)column item:(id)item {
    (void)column;
    views++;
    NSTableCellView *view = [outlineView makeViewWithIdentifier:@"TextCell" owner:self];
    if (!view) {
        view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
        view.identifier = @"TextCell";
        NSTextField *field = [NSTextField labelWithString:@""];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:field];
        view.textField = field;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
            [field.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
            [field.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        ]];
    }
    view.textField.stringValue = ((BenchItem *)item)->title;
    return view;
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

static BenchItem *new_tree(int folders, int items) {
    BenchItem *root = [BenchItem new];
    root->title = @"All Music";
    NSMutableArray *top = [NSMutableArray array];
    for (int f = 0; f < folders; f++) {
        BenchItem *folder = [BenchItem new];
        folder->title = [NSString stringWithFormat:@"Folder %d", f];
        NSMutableArray *leaves = [NSMutableArray array];
        for (int i = 0; i < items; i++) {
            BenchItem *leaf = [BenchItem new];
            leaf->title = [NSString stringWithFormat:@"Track %d of folder %d", i, f];
            [leaves addObject:leaf];
        }
        folder->children = leaves;
        [top addObject:folder];
    }
    root->children = top;
    return root;
}

/* The memory of the process in bytes (the working set); the peak one when `peak` */
static size_t process_memory(BOOL peak) {
    PROCESS_MEMORY_COUNTERS counters;
    memset(&counters, 0, sizeof(counters));
    counters.cb = sizeof(counters);
    GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters));
    return peak ? counters.PeakWorkingSetSize : counters.WorkingSetSize;
}

static unsigned g_seed = 12345;
static int random_below(int n) {
    g_seed = g_seed * 1103515245u + 12345u;
    return (int)((g_seed >> 8) % (unsigned)n);
}

static int g_leaves = 0, g_folders = 0;

/* The shape of a real library: 6 music folders; the numbers are folders and audio files in each of them, 4349 audio
   files and 443 folders in all, 6 levels deep */
static BenchItem *new_real_tree(void) {
    static const int dirs[6] = { 35, 22, 6, 103, 7, 270 };
    static const int files[6] = { 216, 253, 387, 1750, 24, 1272 };
    BenchItem *root = [BenchItem new];
    root->title = @"All Music";
    NSMutableArray *top = [NSMutableArray array];
    for (int t = 0; t < 6; t++) {
        BenchItem *library = [BenchItem new];
        library->title = [NSString stringWithFormat:@"/Volumes/Music/Library %d", t];
        library->children = [NSMutableArray array];
        /* exactly dirs[t] folders below the library, each below a random earlier one, at most 5 levels down */
        NSMutableArray<BenchItem *> *all = [NSMutableArray array];
        NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
        for (int d = 0; d < dirs[t]; d++) {
            BenchItem *folder = [BenchItem new];
            folder->title = @"Artist or album folder name";
            folder->children = [NSMutableArray array];
            BenchItem *parent = library;
            int depth = 1;
            if (all.count > 0 && random_below(3) > 0) {
                int pick = random_below((int)all.count);
                if (depths[(NSUInteger)pick].intValue < 5) {
                    parent = all[(NSUInteger)pick];
                    depth = depths[(NSUInteger)pick].intValue + 1;
                }
            }
            [(NSMutableArray *)parent->children addObject:folder];
            [all addObject:folder];
            [depths addObject:@(depth)];
            g_folders++;
        }
        /* the tracks go to folders, unevenly */
        int count = files[t] * 4349 / 3902;
        for (int i = 0; i < count; i++) {
            int a = random_below((int)all.count), b = random_below((int)all.count);
            BenchItem *folder = all[(NSUInteger)MIN(a, b)];
            BenchItem *leaf = [BenchItem new];
            leaf->title = [NSString stringWithFormat:@"%02d - Track title number %d.flac", i, g_leaves];
            g_leaves++;
            [(NSMutableArray *)folder->children addObject:leaf];
        }
        [top addObject:library];
        g_folders++;
    }
    root->children = top;
    return root;
}

static void print_memory(const char *what, size_t from, size_t now_bytes, int items) {
    printf("%-44s %8.2f MB  (%+.2f MB, %.0f bytes per item)\n", what, (double)now_bytes / 1048576.0,
           ((double)now_bytes - (double)from) / 1048576.0, items ? ((double)now_bytes - (double)from) / items : 0.0);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        BOOL real = argc > 1 && !strcmp(argv[1], "real");
        BOOL stress = argc > 1 && !strcmp(argv[1], "stress");
        int folders = real ? 0 : stress ? 700 : argc > 1 ? atoi(argv[1]) : 1000;
        int items = real ? 0 : stress ? 50 : argc > 2 ? atoi(argv[2]) : 10;
        [NSApplication sharedApplication];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 600)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 600)];
        NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 300, 600)];
        outline.headerView = nil;
        outline.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
        outline.allowsMultipleSelection = YES;
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
        column.width = 260;
        [outline addTableColumn:column];
        outline.outlineTableColumn = column;
        scroll.documentView = outline;
        [window.contentView addSubview:scroll];
        BenchSource *source = [BenchSource new];
        [window makeKeyAndOrderFront:nil];
        pump();
        size_t memoryStart = process_memory(NO); /* (the window and the empty outline are in it) */
        source->root = real ? new_real_tree() : new_tree(folders, items);
        int total = real ? g_leaves + g_folders : folders * (items + 1);
        if (real) folders = (int)source->root->children.count;
        size_t memoryTree = process_memory(NO);
        outline.dataSource = source;
        outline.delegate = source;
        pump();
        if (real) printf("real shape: %d folders, %d audio files\n", g_folders, g_leaves);
        else printf("%d folders of %d items: %d rows when all is open\n", folders, items, 1 + folders * (items + 1));
        print_memory("memory: process with an empty outline", 0, memoryStart, 0);
        print_memory("memory: the tree of the data source", memoryStart, memoryTree, total);

        TIMED("reload, section only", [outline reloadData]);
        size_t memoryLoaded = process_memory(NO);
        print_memory("memory: view with the top level", memoryTree, memoryLoaded, total);
        TIMED("search: expand everything", [outline expandItem:source->root expandChildren:YES]);
        print_memory("memory: view, everything open", memoryTree, process_memory(NO), total);
        TIMED("search: restore state (expand open items)", {
            [outline beginUpdates];
            [outline expandItem:source->root];
            for (BenchItem *folder in source->root->children) {
                [outline expandItem:folder];
            }
            [outline endUpdates];
        });
        /* clearing the search field: a new tree, whose folders were all left open */
        source->root = real ? new_real_tree() : new_tree(folders, items);
        TIMED("clear: reload new tree", [outline reloadData]);
        TIMED("clear: restore state (folder by folder)", {
            [outline beginUpdates];
            [outline expandItem:source->root];
            for (BenchItem *folder in source->root->children) {
                [outline expandItem:folder];
            }
            [outline endUpdates];
        });
        TIMED("scroll to the last row", [outline scrollRowToVisible:outline.numberOfRows - 1]);
        TIMED("scroll to the middle row", [outline scrollRowToVisible:outline.numberOfRows / 2]);
        TIMED("collapse one folder", [outline collapseItem:source->root->children[folders / 2]]);
        TIMED("expand one folder", [outline expandItem:source->root->children[folders / 2]]);
        TIMED("1000 rowForItem + itemAtRow", {
            for (int i = 0; i < 1000; i++) {
                NSInteger row = [outline rowForItem:source->root->children[(NSUInteger)(i * 7919) % folders]];
                (void)[outline itemAtRow:row];
            }
        });
        TIMED("select 1000 rows", [outline selectRowIndexes:
            [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, (NSUInteger)MIN(1000, outline.numberOfRows - 1))]
                                        byExtendingSelection:NO]);
        printf("rows %ld, cell views asked for %ld, child:ofItem: calls %ld\n", (long)outline.numberOfRows,
               source->views, source->childCalls);
        /* all the way down, and back: what stays is what the view keeps */
        TIMED("scroll through all rows", {
            for (NSInteger row = 0; row < outline.numberOfRows; row += 40) {
                @autoreleasepool { /* (as an event of the run loop) */
                    [outline scrollRowToVisible:row];
                }
            }
        });
        print_memory("memory: view after scrolling, now", memoryTree, process_memory(NO), total);
        size_t afterFirst = process_memory(NO);
        for (int pass = 0; pass < 2; pass++) { /* more of it must not grow */
            for (NSInteger row = 0; row < outline.numberOfRows; row += 40) {
                @autoreleasepool {
                    [outline scrollRowToVisible:row];
                }
            }
        }
        print_memory("memory: after two more passes", afterFirst, process_memory(NO), total);
        print_memory("memory: peak of the process", 0, process_memory(YES), 0);
        [window close];
    }
    return 0;
}
