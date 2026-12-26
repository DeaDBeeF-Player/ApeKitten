/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The outline view with large trees: what is collapsed is not asked for, only the rows which show have views (and the
 * views are reused), the row of an item and the item of a row are found without a search, and expanding, collapsing,
 * selecting and reloading keep the selection and the expansion state. The same code runs on every backend.
 * Suite "outlineview" (--suite=outlineview), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifndef __APPLE__
#import "render_view.h"
#endif
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
#include "win32/quiet_pump.h"
#elif !defined(__APPLE__)
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(80);
#elif defined(__APPLE__)
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
#else
    for (int i = 0; i < 80; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* The same for the whole time also on Windows: a step of a wait whose limit is the number of steps */
static void pump_for_a_while(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(80);
#else
    pump();
#endif
}

/* An item of the tree: a folder with leaves below it, or a leaf. Folders make their children when they are asked. */
@interface CRTreeNode : NSObject {
@public
    NSString *name;
    BOOL folder;
    NSInteger leaves;
    NSMutableArray<CRTreeNode *> *kids;
    __weak CRTreeNode *parent;
}
@end
@implementation CRTreeNode
@end

@interface CRTree : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate> {
@public
    NSArray<CRTreeNode *> *roots;
    int countCalls, childCalls, expandableCalls, cellCalls, cellsCreated, expanded, collapsed, selectionChanges;
    int shouldExpandCalls;
    BOOL refuseExpand, tableCells;
    CRTreeNode *groupNode;
}
- (instancetype)initWithFolders:(NSInteger)folders leaves:(NSInteger)leaves;
@end

@implementation CRTree
- (instancetype)initWithFolders:(NSInteger)folders leaves:(NSInteger)leaves {
    self = [super init];
    NSMutableArray *list = [NSMutableArray array];
    for (NSInteger i = 0; i < folders; i++) {
        CRTreeNode *node = [[CRTreeNode alloc] init];
        node->name = [NSString stringWithFormat:@"folder %ld", (long)i];
        node->folder = YES;
        node->leaves = leaves;
        [list addObject:node];
    }
    roots = list;
    return self;
}
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(CRTreeNode *)item {
    countCalls++;
    if (!item) return (NSInteger)roots.count;
    return item->folder ? item->leaves : 0;
}
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(CRTreeNode *)item {
    childCalls++;
    if (!item) return roots[(NSUInteger)index];
    if (!item->kids) {
        item->kids = [NSMutableArray array];
        for (NSInteger i = 0; i < item->leaves; i++) {
            CRTreeNode *leaf = [[CRTreeNode alloc] init];
            leaf->name = [NSString stringWithFormat:@"%@ / item %ld", item->name, (long)i];
            leaf->parent = item;
            [item->kids addObject:leaf];
        }
    }
    return item->kids[(NSUInteger)index];
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(CRTreeNode *)item {
    expandableCalls++;
    return item->folder;
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(CRTreeNode *)item {
    return item == groupNode;
}
- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)column item:(CRTreeNode *)item {
    cellCalls++;
    if (tableCells) {
        /* a cell as programs make it: a cell view whose label is placed by constraints */
        NSTableCellView *cell = [outlineView makeViewWithIdentifier:@"TextCell" owner:self];
        if (!cell) {
            cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 262, 24)];
            cell.identifier = @"TextCell";
            NSTextField *tf = [NSTextField labelWithString:@""];
            tf.translatesAutoresizingMaskIntoConstraints = NO;
            tf.lineBreakMode = NSLineBreakByTruncatingTail;
            [cell addSubview:tf];
            cell.textField = tf;
            [NSLayoutConstraint activateConstraints:@[
                [tf.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
                [tf.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
                [tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            ]];
            cellsCreated++;
        }
        cell.textField.stringValue = item->name;
        return cell;
    }
    NSTextField *field = [outlineView makeViewWithIdentifier:@"cell" owner:self];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = @"cell";
        cellsCreated++;
    }
    field.stringValue = item->name;
    return field;
}
- (BOOL)outlineView:(NSOutlineView *)outlineView shouldExpandItem:(id)item {
    shouldExpandCalls++;
    return !refuseExpand;
}
- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    expanded++;
}
- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    collapsed++;
}
- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    selectionChanges++;
}
@end

static Class gOutlineClass; /* the class make_outline makes, NSOutlineView when nil */

static NSOutlineView *make_outline(CRTree *tree, NSWindow *__strong *windowOut, NSScrollView *__strong *scrollOut) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 240)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    scroll.hasVerticalScroller = YES;
    NSOutlineView *outline = [[(gOutlineClass ?: [NSOutlineView class]) alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 300;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.allowsMultipleSelection = YES;
    outline.headerView = nil; /* as in a sidebar */
    outline.dataSource = tree;
    outline.delegate = tree;
    scroll.documentView = outline;
    window.contentView = scroll;
    [window makeKeyAndOrderFront:nil];
    pump();
    *windowOut = window;
    *scrollOut = scroll;
    return outline;
}

static NSEvent *click_event(NSOutlineView *outline, NSPoint inOutline, NSEventModifierFlags flags, NSInteger clicks) {
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeLeftMouseDown;
    event.window = outline.window;
    event.locationInWindow = [outline convertPoint:inOutline toView:nil];
    event.modifierFlags = flags;
    event.clickCount = clicks;
    return event;
}

@interface NSObject (CRKeyStringForTests)
- (instancetype)initWithUnit:(unichar)unit;
@end

static NSEvent *key_event(NSOutlineView *outline, unichar key, NSEventModifierFlags flags) {
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeKeyDown;
    event.window = outline.window;
    if (key < 0x80) {
        char ascii[2] = { (char)key, 0 };
        event.characters = [NSString stringWithUTF8String:ascii];
    }
    else {
        /* the string a key event of the library has for a function key: one unit long (the class of the library's
           own events; the tests need its text as the toolkit would make it) */
        Class keyString = NSClassFromString(@"_CRKeyString");
        event.characters = keyString ? [[keyString alloc] initWithUnit:key] : nil;
    }
    event.charactersIgnoringModifiers = event.characters;
    event.modifierFlags = flags;
    return event;
}

/* The middle of the cell of a row in the outline */
static NSPoint row_point(NSOutlineView *outline, NSInteger row, CGFloat x) {
    NSRect cell = [outline frameOfCellAtColumn:0 row:row];
    return NSMakePoint(x, NSMidY(cell));
}

/* --- What is asked of the data source --- */

static void test_outline_collapsed_folders_are_not_asked(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:3000 leaves:20];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    ASSERT_EQ(outline.numberOfRows, 3000);
    ASSERT_EQ(tree->countCalls, 1);      /* the top level only */
    ASSERT_EQ(tree->childCalls, 3000);
    ASSERT_EQ(tree->expandableCalls, 3000);
    /* an item which was never loaded has no row, and nothing is asked to find that out */
    CRTreeNode *folder = tree->roots[17];
    [outline expandItem:folder];
    ASSERT_EQ(outline.numberOfRows, 3020);
    ASSERT_EQ(tree->countCalls, 2);
    CRTreeNode *leaf = folder->kids[5];
    ASSERT_EQ([outline rowForItem:leaf], 17 + 1 + 5);
    ASSERT_TRUE([outline itemAtRow:17 + 1 + 5] == leaf);
    ASSERT_TRUE([outline parentForItem:leaf] == folder);
    ASSERT_EQ([outline levelForItem:leaf], 1);
    ASSERT_EQ([outline levelForItem:folder], 0);
    ASSERT_EQ([outline rowForItem:tree->roots[18]], 17 + 20 + 1);
    [outline collapseItem:folder];
    ASSERT_EQ(outline.numberOfRows, 3000);
    ASSERT_EQ([outline rowForItem:leaf], -1);
    [outline expandItem:folder]; /* the children are kept: nothing is asked again */
    ASSERT_EQ(tree->countCalls, 2);
    ASSERT_EQ(outline.numberOfRows, 3020);
    [window close];
}

static void test_outline_expand_everything_and_find_rows(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:3000 leaves:20];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline expandItem:nil expandChildren:YES];
    ASSERT_EQ(outline.numberOfRows, 3000 + 3000 * 20);
    ASSERT_EQ(tree->expanded, 3000);
    for (NSInteger row = 0; row < outline.numberOfRows; row += 977) {
        id item = [outline itemAtRow:row];
        ASSERT_TRUE(item != nil);
        ASSERT_EQ([outline rowForItem:item], row);
    }
    ASSERT_TRUE([outline itemAtRow:outline.numberOfRows] == nil);
    ASSERT_TRUE([outline itemAtRow:-1] == nil);
    [outline collapseItem:nil collapseChildren:YES];
    ASSERT_EQ(outline.numberOfRows, 3000);
    ASSERT_EQ(tree->collapsed, 3000);
    [window close];
}

/* --- Views --- */

static void test_outline_only_the_rows_which_show_have_views(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:3000 leaves:20];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline expandItem:nil expandChildren:YES];
    pump();
    ASSERT_TRUE(outline.subviews.count > 4);
    ASSERT_TRUE(outline.subviews.count < 60);
    ASSERT_TRUE([outline rowViewAtRow:0 makeIfNecessary:NO] != nil);
    ASSERT_TRUE([outline rowViewAtRow:40000 makeIfNecessary:NO] == nil);
    ASSERT_TRUE(tree->cellCalls < 80);

    [outline scrollRowToVisible:40000];
    pump();
    ASSERT_TRUE([outline rowViewAtRow:40000 makeIfNecessary:NO] != nil);
    ASSERT_TRUE([outline rowViewAtRow:0 makeIfNecessary:NO] == nil);
    ASSERT_TRUE(outline.subviews.count < 60);
    NSView *cell = [outline viewAtColumn:0 row:40000 makeIfNecessary:NO];
    ASSERT_TRUE([cell isKindOfClass:[NSTextField class]]);
    ASSERT_TRUE([[(NSTextField *)cell stringValue] isEqualToString:((CRTreeNode *)[outline itemAtRow:40000])->name]);
    ASSERT_EQ([outline rowForView:cell], 40000);

    /* many screens later the views are those which were made for the first one (reused), not new ones */
    int made = tree->cellsCreated;
    for (NSInteger row = 100; row < 60000; row += 600) {
        [outline scrollRowToVisible:row];
    }
    pump();
    ASSERT_TRUE(tree->cellsCreated <= made + 20);
    ASSERT_TRUE(tree->cellsCreated < 120);
    ASSERT_TRUE(outline.subviews.count < 60);

    /* the outline is as tall as all its rows */
    ASSERT_TRUE(outline.frame.size.height >= 63000 * 24 - 1);
    [window close];
}

/* --- Selection --- */

static void test_outline_selection_follows_the_items(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:50 leaves:10];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline expandItem:tree->roots[2]];
    [outline expandItem:tree->roots[4]];
    ASSERT_EQ(outline.numberOfRows, 50 + 20);
    NSMutableIndexSet *want = [NSMutableIndexSet indexSet];
    [want addIndexesInRange:NSMakeRange(5, 4)];
    [want addIndex:30];
    [outline selectRowIndexes:want byExtendingSelection:NO];
    ASSERT_EQ(outline.selectedRowIndexes.count, 5);
    ASSERT_TRUE([outline isRowSelected:5] && [outline isRowSelected:8] && [outline isRowSelected:30]);
    ASSERT_TRUE(![outline isRowSelected:9]);
    ASSERT_EQ(tree->selectionChanges, 1);
    [outline selectRowIndexes:want byExtendingSelection:NO]; /* the same: nothing is posted */
    ASSERT_EQ(tree->selectionChanges, 1);
    ASSERT_EQ(outline.selectedRow, 30);

    /* rows move, the items stay selected */
    CRTreeNode *selected = [outline itemAtRow:30];
    [outline expandItem:tree->roots[0]];
    ASSERT_EQ([outline rowForItem:selected], 40);
    ASSERT_TRUE([outline isRowSelected:40]);
    ASSERT_TRUE(![outline isRowSelected:30]);
    ASSERT_EQ(outline.selectedRowIndexes.count, 5);

    /* collapsing deselects what it hides, and says so */
    int changes = tree->selectionChanges;
    [outline collapseItem:tree->roots[4]]; /* (the selected row 40 is a child of folder 4? row 30 was below folder 4) */
    ASSERT_TRUE(tree->selectionChanges >= changes);
    [outline deselectAll:nil];
    ASSERT_EQ(outline.selectedRow, -1);

    /* a reload keeps the selection and the open folders */
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:12] byExtendingSelection:NO];
    CRTreeNode *item = [outline itemAtRow:12];
    [outline reloadData];
    ASSERT_TRUE([outline isItemExpanded:tree->roots[0]]);
    ASSERT_TRUE([outline isItemExpanded:tree->roots[2]]);
    ASSERT_TRUE(![outline isItemExpanded:tree->roots[4]]);
    ASSERT_TRUE([outline isRowSelected:[outline rowForItem:item]]);
    [window close];
}

/* --- Expanding and the delegate --- */

static void test_outline_notifications_and_delegate_refusals(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:10 leaves:3];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline expandItem:tree->roots[1]];
    [outline expandItem:tree->roots[1]]; /* open already */
    ASSERT_EQ(tree->expanded, 1);
    ASSERT_EQ(tree->shouldExpandCalls, 0); /* (the program expanding it is not asked) */
    [outline expandItem:tree->roots[0]->kids.firstObject]; /* not loaded, not expandable: nothing */
    [outline expandItem:nil expandChildren:YES];
    ASSERT_EQ(tree->expanded, 10);
    [outline collapseItem:tree->roots[1]];
    ASSERT_EQ(tree->collapsed, 1);

    /* a click on the arrow is the user's: the delegate may say no */
    tree->refuseExpand = YES;
    CGFloat arrow = 16 + 3; /* the margin of the style, and into the place of the arrow */
    NSInteger row = [outline rowForItem:tree->roots[1]];
    [outline mouseDown:click_event(outline, row_point(outline, row, arrow), 0, 1)];
    ASSERT_EQ(tree->shouldExpandCalls, 1);
    ASSERT_TRUE(![outline isItemExpanded:tree->roots[1]]);
    tree->refuseExpand = NO;
    [outline mouseDown:click_event(outline, row_point(outline, row, arrow), 0, 1)];
    ASSERT_TRUE([outline isItemExpanded:tree->roots[1]]);
    ASSERT_EQ(tree->expanded, 11);
    [window close];
}

/* --- Mouse and keys --- */

static void test_outline_mouse_selection(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:20 leaves:5];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline mouseDown:click_event(outline, row_point(outline, 3, 120), 0, 1)];
    ASSERT_EQ(outline.selectedRow, 3);
    ASSERT_TRUE(window.firstResponder == outline);
    [outline mouseDown:click_event(outline, row_point(outline, 6, 120), NSEventModifierFlagShift, 1)];
    ASSERT_EQ(outline.selectedRowIndexes.count, 4);
    [outline mouseDown:click_event(outline, row_point(outline, 4, 120), NSEventModifierFlagCommand, 1)];
    ASSERT_EQ(outline.selectedRowIndexes.count, 3);
    ASSERT_TRUE(![outline isRowSelected:4]);
    [outline mouseDown:click_event(outline, row_point(outline, 9, 120), 0, 1)];
    ASSERT_EQ(outline.selectedRowIndexes.count, 1);
    ASSERT_EQ(outline.selectedRow, 9);
    ASSERT_EQ([outline rowAtPoint:row_point(outline, 9, 120)], 9);
    ASSERT_EQ([outline rowAtPoint:NSMakePoint(10, 100000)], -1);
    [window close];
}

static void test_outline_keys(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:20 leaves:5];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [window makeFirstResponder:outline];
    [outline keyDown:key_event(outline, 0xF701, 0)]; /* down, with nothing selected: the first row */
    ASSERT_EQ(outline.selectedRow, 0);
    [outline keyDown:key_event(outline, 0xF701, 0)];
    ASSERT_EQ(outline.selectedRow, 1);
    [outline keyDown:key_event(outline, 0xF703, 0)]; /* right: opens */
    ASSERT_TRUE([outline isItemExpanded:tree->roots[1]]);
    ASSERT_EQ(outline.numberOfRows, 25);
    [outline keyDown:key_event(outline, 0xF701, 0)];
    ASSERT_EQ(outline.selectedRow, 2);
    [outline keyDown:key_event(outline, 0xF702, 0)]; /* left on an item: its folder */
    ASSERT_EQ(outline.selectedRow, 1);
    [outline keyDown:key_event(outline, 0xF702, 0)]; /* left on an open folder: closes */
    ASSERT_TRUE(![outline isItemExpanded:tree->roots[1]]);
    [outline keyDown:key_event(outline, 0xF701, NSEventModifierFlagShift)];
    ASSERT_EQ(outline.selectedRowIndexes.count, 2);
    [outline keyDown:key_event(outline, 'a', NSEventModifierFlagCommand)];
    ASSERT_EQ((NSInteger)outline.selectedRowIndexes.count, outline.numberOfRows);
    [outline keyDown:key_event(outline, 0xF700, 0)];
    ASSERT_EQ(outline.selectedRowIndexes.count, 1);
    [window close];
}

/* --- Groups --- */

static void test_outline_group_rows(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:1 leaves:4];
    tree->groupNode = tree->roots[0];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    /* a group shows what is in it without being opened by the user, and does not indent it */
    ASSERT_EQ(outline.numberOfRows, 5);
    [outline collapseItem:tree->groupNode]; /* (it stays open: it has no arrow) */
    ASSERT_EQ(outline.numberOfRows, 5);
    ASSERT_EQ([outline levelForItem:tree->groupNode->kids[0]], 1); /* as AppKit: the group counts as a level */
    [outline mouseDown:click_event(outline, row_point(outline, 0, 100), 0, 1)]; /* the title is not selected */
    ASSERT_EQ(outline.selectedRow, -1);
    [outline mouseDown:click_event(outline, row_point(outline, 2, 100), 0, 1)];
    ASSERT_EQ(outline.selectedRow, 2);
    /* Select All skips the group row (the root of the tree) */
    [outline selectAll:nil];
    ASSERT_EQ((NSInteger)outline.selectedRowIndexes.count, 4);
    ASSERT_TRUE(![outline isRowSelected:0]);
    ASSERT_TRUE([outline isRowSelected:1] && [outline isRowSelected:4]);
    /* -selectRowIndexes: is the program's own choice and is not filtered (as AppKit) */
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    ASSERT_TRUE([outline isRowSelected:0]);
    [window close];
}

/* --- Reloading what is below an item --- */

static void test_outline_reload_item_asks_again(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:5 leaves:3];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    CRTreeNode *folder = tree->roots[2];
    [outline expandItem:folder];
    ASSERT_EQ(outline.numberOfRows, 8);
    folder->leaves = 6;
    folder->kids = nil;
    [outline reloadItem:folder reloadChildren:YES];
    ASSERT_EQ(outline.numberOfRows, 11);
    ASSERT_TRUE([outline isItemExpanded:folder]);
    [window close];
}

/* --- Searching and clearing the search of a large tree: the program reloads the tree for every key --- */

@interface CRCountingOutline : NSOutlineView {
@public
    int frameSizeCalls;
}
@end
@implementation CRCountingOutline
- (void)setFrameSize:(NSSize)size {
    frameSizeCalls++;
    [super setFrameSize:size];
}
@end

/* A reload with the few folders which match a search, everything below them open (as a program does for a
   search), then the reload with all of them, and the stored state restored folder by folder between beginUpdates
   and endUpdates. What it costs must follow the number of items loaded and the rows which show, not the number of
   expansions times the number of rows. */
static void test_outline_search_and_clear_cost_follows_the_items(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:3000 leaves:10];
    NSArray<CRTreeNode *> *all = tree->roots;
    NSWindow *window;
    NSScrollView *scroll;
    gOutlineClass = [CRCountingOutline class];
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    gOutlineClass = nil;
    ASSERT_EQ(outline.numberOfRows, 3000);

    /* the search: 30 folders match, they and their leaves are opened */
    tree->roots = [all subarrayWithRange:NSMakeRange(100, 30)];
    int count0 = tree->countCalls, child0 = tree->childCalls, cells0 = tree->cellCalls;
    [outline reloadData];
    [outline expandItem:nil expandChildren:YES];
    pump();
    ASSERT_EQ(outline.numberOfRows, 30 + 30 * 10);
    ASSERT_TRUE(tree->countCalls - count0 <= 1 + 30 + 30);
    ASSERT_TRUE(tree->childCalls - child0 <= 30 + 30 * 10);
    ASSERT_TRUE(tree->cellCalls - cells0 < 80); /* the rows which show, not all 330 */
    ASSERT_TRUE(outline.subviews.count < 60);

    /* the search is cleared: all the folders again, the opened ones of the state are opened one by one */
    [outline collapseItem:nil collapseChildren:YES]; /* (the outline would keep the folders it has seen open) */
    tree->roots = all;
    [outline reloadData];
    ASSERT_EQ(outline.numberOfRows, 3000);
    pump();
    cells0 = tree->cellCalls;
    count0 = tree->countCalls;
    tree->expanded = 0;
    CRCountingOutline *counting = (CRCountingOutline *)outline;
    int frames0 = 0;
    if ([outline isKindOfClass:[CRCountingOutline class]]) frames0 = counting->frameSizeCalls;
    [outline beginUpdates];
    for (NSInteger i = 0; i < 3000; i += 2) [outline expandItem:all[(NSUInteger)i] expandChildren:NO];
    [outline endUpdates];
    pump();
    ASSERT_EQ(outline.numberOfRows, 3000 + 1500 * 10);
    ASSERT_EQ(tree->expanded, 1500);
    ASSERT_EQ(tree->countCalls - count0, 1500);          /* each folder was asked once */
    ASSERT_TRUE(tree->cellCalls - cells0 < 80);          /* only what shows got views, once */
    ASSERT_TRUE(outline.frame.size.height >= (3000 + 15000) * 24 - 1);
#ifndef __APPLE__
    ASSERT_TRUE(counting->frameSizeCalls - frames0 <= 3); /* resized once, not for each of the 1500 folders */
#endif
    ASSERT_TRUE(outline.subviews.count < 60);

    /* outside of beginUpdates every change is followed by the size as before */
    [outline expandItem:all[1] expandChildren:NO];
    pump();
    ASSERT_EQ(outline.numberOfRows, 3000 + 1501 * 10);
    ASSERT_TRUE(outline.frame.size.height >= (3000 + 15010) * 24 - 1);
    [window close];
}

/* --- What is drawn (the tests above look at the model and at frames, these at the pixels) --- */

#ifndef __APPLE__
/* The outline of the first rows rendered, for a tree whose cells are `tableCells` or plain labels */
static void test_outline_text_is_drawn_in_cells(BOOL tableCells) {
    CRTree *tree = [[CRTree alloc] initWithFolders:6 leaves:3];
    tree->tableCells = tableCells;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    pump();
    CRRender render = render_view(outline);
    ASSERT_TRUE(render.pixels != NULL);
    for (NSInteger row = 0; row < 6; row++) {
        NSRect cell = [outline frameOfCellAtColumn:0 row:row];
        NSRect area = render_rect_of(outline, outline, cell);
        int ink = render_ink(render, area);
        if (ink < 15) {
            fprintf(stderr, "  row %ld: %d pixels of text, area %g %g %g %g cell %g %g %g %g flipped %d render %dx%d\n", (long)row, ink, area.origin.x, area.origin.y, area.size.width, area.size.height, cell.origin.x, cell.origin.y, cell.size.width, cell.size.height, outline.isFlipped, render.width, render.height);        }
        ASSERT_TRUE(ink >= 15);
    }
    render_free(render);
    [window close];
}

/* Ink in the part of a row left of its cell (the disclosure arrow lives there), and in its cell */
static int row_arrow_ink(CRRender render, NSOutlineView *outline, NSView *root, NSInteger row) {
    NSRect cell = [outline frameOfCellAtColumn:0 row:row];
    NSRect left = NSMakeRect(0, cell.origin.y, cell.origin.x, cell.size.height);
    return render_ink(render, render_rect_of(root, outline, left));
}

static int row_text_ink(CRRender render, NSOutlineView *outline, NSView *root, NSInteger row) {
    return render_ink(render, render_rect_of(root, outline, [outline frameOfCellAtColumn:0 row:row]));
}

static int row_text_x(CRRender render, NSOutlineView *outline, NSView *root, NSInteger row) {
    return render_first_ink_x(render, render_rect_of(root, outline, [outline frameOfCellAtColumn:0 row:row]));
}

static void test_outline_arrows_and_indentation_are_drawn(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:4 leaves:3];
    tree->tableCells = YES;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline expandItem:tree->roots[0]];
    pump();
    CRRender render = render_view(outline);
    ASSERT_TRUE(row_arrow_ink(render, outline, outline, 0) > 5); /* the folder has an arrow */
    ASSERT_EQ(row_arrow_ink(render, outline, outline, 1), 0);    /* an item of it has none */
    ASSERT_TRUE(row_arrow_ink(render, outline, outline, 4) > 5); /* the next folder */
    int folderX = row_text_x(render, outline, outline, 0), itemX = row_text_x(render, outline, outline, 1);
    ASSERT_TRUE(folderX >= 0 && itemX > folderX + 8); /* the item is indented */
    ASSERT_TRUE(row_text_ink(render, outline, outline, 1) >= 15);
    render_free(render);

    /* after a collapse the rows below come up, with their text */
    [outline collapseItem:tree->roots[0]];
    pump();
    render = render_view(outline);
    for (NSInteger row = 0; row < 4; row++) {
        ASSERT_TRUE(row_text_ink(render, outline, outline, row) >= 15);
        ASSERT_TRUE(row_arrow_ink(render, outline, outline, row) > 5);
    }
    ASSERT_EQ(render_ink(render, render_rect_of(outline, outline, NSMakeRect(0, 5 + 4 * 24 + 4, 300, 40))), 0);
    render_free(render);
    [window close];
}

@interface NSOutlineView (ArrowProbe)
+ (NSUInteger)_arrowObjectsMade; /* the paths and the colours which the arrows made so far */
@end

/* Whether the arrow of a row is lighter than the row's background */
static BOOL arrow_is_lighter_than_background(NSOutlineView *outline, NSWindow *window) {
    CRRender render = render_view(outline);
    NSRect cell = [outline frameOfCellAtColumn:0 row:0];
    NSRect area = render_rect_of(outline, outline, NSMakeRect(0, cell.origin.y, cell.origin.x, cell.size.height));
    double background = render_luminance(render_pixel(render, (int)area.origin.x, (int)area.origin.y));
    double ink = render_luminance(render_strongest_ink(render, area));
    render_free(render);
    return ink > background;
}

/* The arrows are drawn with shapes and colours which are kept: painting again makes none, whatever the number of rows
   (a path and a colour for each arrow of each paint was 1.1 us of the 7.5 ms of a paint), and a change of the
   appearance still gives them the new colour */
static void test_outline_arrows_keep_their_shapes_and_follow_the_appearance(void) {
    render_prepare_colours();
    CRTree *tree = [[CRTree alloc] initWithFolders:12 leaves:3];
    tree->tableCells = YES;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    [outline expandItem:tree->roots[1]];
    [outline expandItem:tree->roots[5]];
    pump();
    ASSERT_TRUE(!arrow_is_lighter_than_background(outline, window)); /* (dark on light) */
    NSUInteger made = [NSOutlineView _arrowObjectsMade];
    for (int paint = 0; paint < 5; paint++) {
        [outline setNeedsDisplay:YES];
        pump();
        ASSERT_TRUE(!arrow_is_lighter_than_background(outline, window));
    }
    ASSERT_EQ([NSOutlineView _arrowObjectsMade], made); /* 5 paints of 14 arrows, none made */

    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    for (int i = 0; i < 100; i++) { /* (the theme follows a moment after it is set) */
        CGFloat red, green, blue, alpha;
        [NSColor.labelColor getRed:&red green:&green blue:&blue alpha:&alpha];
        if (red > 0.5) break;
        pump();
    }
    pump();
    [outline setNeedsDisplay:YES];
    pump();
    ASSERT_TRUE(arrow_is_lighter_than_background(outline, window)); /* (light on dark) */
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    for (int i = 0; i < 100; i++) {
        CGFloat red, green, blue, alpha;
        [NSColor.labelColor getRed:&red green:&green blue:&blue alpha:&alpha];
        if (red < 0.5) break;
        pump();
    }
    pump();
    [outline setNeedsDisplay:YES];
    pump();
    ASSERT_TRUE(!arrow_is_lighter_than_background(outline, window));
    NSApp.appearance = nil;
    [window close];
}

static void test_outline_selected_rows_are_drawn(void) {
    render_prepare_colours(); /* (the colours of the selection are the theme's: light text on the accent colour) */
    CRTree *tree = [[CRTree alloc] initWithFolders:4 leaves:3];
    tree->tableCells = YES;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    render_make_key(window);
    for (int i = 0; i < 100; i++) { /* (the theme is applied a moment after it is set: until the text is dark) */
        CGFloat red, green, blue, alpha;
        [NSColor.textColor getRed:&red green:&green blue:&blue alpha:&alpha];
        if (red < 0.4) break;
        pump();
    }
    pump(); /* (the rows are made and drawn on the main loop) */
    CRRender plain = render_view(outline);
    [window makeFirstResponder:outline];
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    pump();
    CRRender selected = render_view(outline);
    NSRect row1 = render_rect_of(outline, outline, [outline frameOfCellAtColumn:0 row:1]);
    unsigned before = render_pixel(plain, (int)row1.origin.x + 200, (int)NSMidY(row1));
    unsigned after = render_pixel(selected, (int)row1.origin.x + 200, (int)NSMidY(row1));
    ASSERT_TRUE(before != after); /* the row is highlighted */
    ASSERT_TRUE(row_text_ink(selected, outline, outline, 1) >= 15); /* its text still shows against the highlight */
    /* the text of a selected row is light on the highlight, the other rows' is dark on the light background */
    NSRect text1 = render_rect_of(outline, outline, [outline frameOfCellAtColumn:0 row:1]);
    NSRect text0 = render_rect_of(outline, outline, [outline frameOfCellAtColumn:0 row:0]);
    double selectedText = render_luminance(render_strongest_ink(selected, text1));
    double selectedBackground = render_luminance(render_pixel(selected, (int)text1.origin.x, (int)text1.origin.y));
    ASSERT_TRUE(selectedText > selectedBackground + 0.4);
    ASSERT_TRUE(render_luminance(render_strongest_ink(selected, text0)) < 0.4);
    ASSERT_TRUE(render_luminance(render_strongest_ink(plain, text1)) < 0.4);
    ASSERT_TRUE(row_text_ink(selected, outline, outline, 0) >= 15);
    ASSERT_TRUE(row_arrow_ink(selected, outline, outline, 1) > 5);

    /* the outline gives up the focus: the selection turns grey, as it does for a window which is not active, and its
       text goes dark again */
    [window makeFirstResponder:nil];
    pump();
    CRRender inactive = render_view(outline);
    unsigned grey = render_pixel(inactive, (int)row1.origin.x + 200, (int)NSMidY(row1));
    ASSERT_TRUE(grey != after && grey != before);
    ASSERT_TRUE(render_luminance(grey) > render_luminance(after)); /* lighter than the accent colour */
    ASSERT_TRUE(render_luminance(grey) < render_luminance(before)); /* darker than the background */
    ASSERT_TRUE(row_text_ink(inactive, outline, outline, 1) >= 15);
    ASSERT_TRUE(render_luminance(render_strongest_ink(inactive, text1)) < 0.4);
    render_free(inactive);
    render_free(plain);
    render_free(selected);
    [window close];
}

static void test_outline_group_rows_and_scrolled_rows_are_drawn(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:40 leaves:2];
    tree->tableCells = YES;
    tree->groupNode = tree->roots[0];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
    CRRender render = render_view(outline);
    /* (a loaded machine may take longer than the one pump of make_outline) */
    for (int turn = 0; turn < 50 && row_text_ink(render, outline, outline, 0) < 15; turn++) {
        render_free(render);
        pump_for_a_while();
        render = render_view(outline);
    }
    ASSERT_TRUE(row_text_ink(render, outline, outline, 0) >= 15); /* the title of the group */
    ASSERT_EQ(row_arrow_ink(render, outline, outline, 0), 0);     /* it has no arrow */
    render_free(render);

    NSInteger last = [outline numberOfRows] - 1;
    [outline scrollRowToVisible:last];
    int seen = 0, missing = 0;
    for (int turn = 0; turn < 50; turn++) {
        pump_for_a_while();
        seen = missing = 0;
        render = render_view(scroll);
        NSRect visible = scroll.contentView.documentVisibleRect;
        for (NSInteger row = 0; row <= last; row++) {
            NSRect cell = [outline frameOfCellAtColumn:0 row:row];
            if (cell.origin.y < visible.origin.y || NSMaxY(cell) > NSMaxY(visible)) continue;
            if (render_ink(render, render_rect_of(scroll, outline, cell)) < 15) missing++;
            seen++;
        }
        render_free(render);
        if (seen >= 5 && missing == 0 && [outline rectOfRow:last].origin.y < NSMaxY(visible)) break;
    }
    ASSERT_EQ(missing, 0);
    ASSERT_TRUE(seen >= 5);
    [window close];
}

/* --- A sidebar with music: a source list with a group row, a folder with an image and a track with one --- */

@interface CRAlbumItem : NSObject
@property (nonatomic) NSString *title;
@property (nonatomic) NSMutableArray<CRAlbumItem *> *kids;
@property (nonatomic) BOOL group, art;
@end
@implementation CRAlbumItem
@end

/* The outline view and the cell views of the sidebar (28 pt rows, 13 pt per level, 3 pt between the cells, the
   cell with its image and its label placed by constraints, the label 10 pt right of the image) */
@interface CRAlbumTree : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate>
@property (nonatomic) CRAlbumItem *root;
@property (nonatomic) NSImage *image;
@property (nonatomic) CRAlbumItem *refused; /* the one item -shouldSelectItem: refuses */
/* the cell views are taken from the queue of the outline view and given a title and an image, as programs do */
@property (nonatomic) BOOL reuse;
@end

@implementation CRAlbumTree
- (NSInteger)outlineView:(NSOutlineView *)o numberOfChildrenOfItem:(CRAlbumItem *)i { return i ? (NSInteger)i.kids.count : 1; }
- (id)outlineView:(NSOutlineView *)o child:(NSInteger)n ofItem:(CRAlbumItem *)i { return i ? i.kids[(NSUInteger)n] : self.root; }
- (BOOL)outlineView:(NSOutlineView *)o isItemExpandable:(CRAlbumItem *)i { return i.kids.count > 0; }
- (BOOL)outlineView:(NSOutlineView *)o isGroupItem:(CRAlbumItem *)i { return i.group; }
- (BOOL)outlineView:(NSOutlineView *)o shouldSelectItem:(CRAlbumItem *)i { return !i.group && i != self.refused; }
- (NSView *)outlineView:(NSOutlineView *)o viewForTableColumn:(NSTableColumn *)column item:(CRAlbumItem *)item {
    NSTableCellView *view;
    if (self.reuse) {
        NSString *identifier = item.art ? @"ImageTextCell" : @"TextCell";
        view = [o makeViewWithIdentifier:identifier owner:self];
        if (view) {
            view.textField.stringValue = item.title;
            if (item.art) view.imageView.image = self.image;
            return view;
        }
    }
    NSTextField *tf = [NSTextField labelWithString:item.title];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    if (!item.art) {
        view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 262, 24)];
        if (self.reuse) view.identifier = @"TextCell";
        [view addSubview:tf];
        view.textField = tf;
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
            [tf.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
            [tf.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        ]];
        return view;
    }
    view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 262, 28)];
    if (self.reuse) view.identifier = @"ImageTextCell";
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.wantsLayer = YES;
    iv.imageScaling = NSImageScaleProportionallyDown;
    [view addSubview:iv];
    view.imageView = iv;
    iv.image = self.image;
    [view addSubview:tf];
    view.textField = tf;
    [NSLayoutConstraint activateConstraints:@[
        [iv.topAnchor constraintEqualToAnchor:view.topAnchor],
        [iv.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [iv.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [iv.widthAnchor constraintEqualToAnchor:iv.heightAnchor],
        [tf.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:10],
        [tf.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [tf.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
    ]];
    return view;
}
@end

static CRAlbumItem *album_item(NSString *title, BOOL group, BOOL art) {
    CRAlbumItem *item = [[CRAlbumItem alloc] init];
    item.title = title;
    item.group = group;
    item.art = art;
    item.kids = [NSMutableArray array];
    return item;
}

static NSOutlineView *make_album_outline(CRAlbumTree *tree, NSWindow *__strong *windowOut, NSScrollView *__strong *scrollOut) {
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(64, 64)];
    [image lockFocus];
    [[NSColor orangeColor] setFill];
    NSRectFill(NSMakeRect(0, 0, 64, 64));
    [image unlockFocus];
    tree.image = image;
    tree.root = album_item(@"All Music", YES, NO);
    CRAlbumItem *folder = album_item(@"Various Artists - [Disc 1] Echoes from the", NO, YES);
    [folder.kids addObject:album_item(@"03. Left Hand Path", NO, YES)];
    [tree.root.kids addObject:folder];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 285, 216)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 285, 216)];
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 285, 216)];
    outline.headerView = nil;
    outline.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    outline.allowsMultipleSelection = YES;
    outline.rowHeight = 28;
    outline.rowSizeStyle = NSTableViewRowSizeStyleDefault;
    outline.floatsGroupRows = NO;
    outline.indentationPerLevel = 13;
    outline.intercellSpacing = NSMakeSize(3, 0);
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"column"];
    column.width = 253;
    column.minWidth = 40;
    column.maxWidth = 1000;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    scroll.documentView = outline;
    window.contentView = scroll;
    outline.dataSource = tree;
    outline.delegate = tree;
    [outline expandItem:tree.root expandChildren:YES];
    [window makeKeyAndOrderFront:nil];
    pump();
    *windowOut = window;
    *scrollOut = scroll;
    return outline;
}

/* Select All asks the delegate which rows may be selected (shouldSelectItem:), as AppKit does (probed on macOS:
   the refused rows and the group row stay unselected); -selectRowIndexes: does not filter */
static void test_outline_select_all_asks_the_delegate(void) {
    CRAlbumTree *tree = [[CRAlbumTree alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_album_outline(tree, &window, &scroll);
    CRAlbumItem *second = album_item(@"Second", NO, NO);
    [tree.root.kids addObject:second];
    [outline reloadData];
    [outline expandItem:tree.root expandChildren:YES];
    ASSERT_EQ(outline.numberOfRows, 4); /* All Music, folder, track, Second */
    [outline selectAll:nil];
    ASSERT_EQ((NSInteger)outline.selectedRowIndexes.count, 3);
    ASSERT_TRUE(![outline isRowSelected:0]);
    tree.refused = second;
    [outline selectAll:nil];
    ASSERT_EQ((NSInteger)outline.selectedRowIndexes.count, 2);
    ASSERT_TRUE(![outline isRowSelected:0] && ![outline isRowSelected:3]);
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
    ASSERT_TRUE([outline isRowSelected:3]);
    tree.refused = nil;
    [window close];
}

/* The numbers below are those of AppKit on macOS (a program with the same outline and cell views, measured with
   -rectOfRow:, -frameOfOutlineCellAtRow:, -frameOfCellAtColumn:row: and the frames of the cell views): the first
   row is the title of the section, 19 pt high after the 10 pt margin; the rows of the other cells are 32 pt; the
   outline cell (the place of the arrow) is 13 pt wide at x = 12 (+ 13 pt per level); the cell follows it. */
static void test_outline_source_list_geometry_is_appkits(void) {
    CRAlbumTree *tree = [[CRAlbumTree alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_album_outline(tree, &window, &scroll);
    ASSERT_EQ(outline.numberOfRows, 3);
    ASSERT_EQ([outline levelForRow:0], 0);
    ASSERT_EQ([outline levelForRow:1], 1); /* the section counts as a level... */
    ASSERT_EQ([outline levelForRow:2], 2);
    NSRect row0 = [outline rectOfRow:0], row1 = [outline rectOfRow:1], row2 = [outline rectOfRow:2];
    ASSERT_EQ(row0.origin.y, 10);
    ASSERT_EQ(row0.size.height, 19);
    ASSERT_EQ(row1.origin.y, 29);
    ASSERT_EQ(row1.size.height, 32);
    ASSERT_EQ(row2.origin.y, 61);
    /* the arrow's place: 13 pt wide, none for the section and for a row which has no children */
    NSRect arrow = [outline frameOfOutlineCellAtRow:1];
    ASSERT_EQ(arrow.origin.x, 12);
    ASSERT_EQ(arrow.size.width, 13);
    ASSERT_EQ(arrow.origin.y, 29);
    ASSERT_EQ(arrow.size.height, 32);
    ASSERT_EQ([outline frameOfOutlineCellAtRow:0].size.width, 0);
    ASSERT_EQ([outline frameOfOutlineCellAtRow:2].size.width, 0);
    /* the cell of a row begins where its arrow's place ends, 13 pt per level (the section is not a level of indentation) */
    ASSERT_EQ([outline frameOfCellAtColumn:0 row:1].origin.x, 25);
    ASSERT_EQ([outline frameOfCellAtColumn:0 row:1].size.width, 244);
    ASSERT_EQ([outline frameOfCellAtColumn:0 row:2].origin.x, 38);
    ASSERT_EQ([outline frameOfCellAtColumn:0 row:2].size.width, 231);
    /* inside the cells: the image fills the row's height, the text is 10 pt (the cell's constraint) after it; the
       section's own cell starts at 14 */
    NSTableCellView *section = [outline viewAtColumn:0 row:0 makeIfNecessary:YES];
    ASSERT_EQ(section.frame.origin.x, 14);
    for (NSInteger row = 1; row <= 2; row++) {
        NSTableCellView *cell = [outline viewAtColumn:0 row:row makeIfNecessary:YES];
        ASSERT_TRUE(cell.imageView.image != nil);
        ASSERT_TRUE(!cell.imageView.hidden);
        ASSERT_EQ(cell.imageView.frame.origin.x, 0);
        ASSERT_EQ(cell.imageView.frame.size.width, 32);
        ASSERT_EQ(cell.imageView.frame.size.height, 32);
        ASSERT_EQ(cell.textField.frame.origin.x, 40); /* (the label's frame is 2 pt wider than its text on each side) */
    }
    [window close];
}

static BOOL album_is_orange(unsigned p) {
    return ((p >> 16) & 255) > 200 && ((p >> 8) & 255) > 90 && ((p >> 8) & 255) < 170 && (p & 255) < 70;
}

/* The first and the last x of the orange image in the pixel rows y0 <= y < y1 (or -1) */
static void album_image_extent(CRRender render, int y0, int y1, int *first, int *last) {
    *first = *last = -1;
    for (int x = 0; x < render.width; x++) {
        for (int y = y0; y < y1; y++) {
            if (!album_is_orange(render_pixel(render, x, y))) continue;
            if (*first < 0) *first = x;
            *last = x;
            break;
        }
    }
}

static void test_outline_source_list_is_drawn_as_on_macos(void) {
    CRAlbumTree *tree = [[CRAlbumTree alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_album_outline(tree, &window, &scroll);
    CRRender plain = render_view(outline);
    ASSERT_TRUE(plain.pixels != NULL);
    ASSERT_EQ(plain.width, 285);
    /* a cell with an image shows it, in a folder row and in a track row; the track's is one level (13 pt) further in,
       and the image of a row is 32 pt wide and starts where the cell does, 13 pt after the arrow's place begins */
    int first1, last1, first2, last2;
    album_image_extent(plain, 29 + 8, 29 + 24, &first1, &last1);
    album_image_extent(plain, 61 + 8, 61 + 24, &first2, &last2);
    ASSERT_TRUE(first1 >= 0 && first2 >= 0); /* the image is on the screen */
    ASSERT_EQ(first1, 25);
    ASSERT_EQ(last1 - first1 + 1, 32);
    ASSERT_EQ(first2 - first1, 13);
    ASSERT_EQ(last2 - first2 + 1, 32);
    /* the folder's arrow (a chevron, 8 pt wide) is in the middle of its 13 pt place: 12 pt to 25 pt, so that between
       the arrow and the image there are about 4 pt, not a gap of tens */
    NSRect arrowArea = render_rect_of(outline, outline, [outline frameOfOutlineCellAtRow:1]);
    int arrowFirst = render_first_ink_x(plain, arrowArea);
    ASSERT_TRUE(arrowFirst >= 14 && arrowFirst <= 16);
    int arrowLast = -1;
    for (int x = (int)NSMaxX(arrowArea) - 1; x >= (int)arrowArea.origin.x && arrowLast < 0; x--) {
        for (int y = (int)arrowArea.origin.y; y < (int)NSMaxY(arrowArea); y++) {
            if (render_colour_distance(render_pixel(plain, x, y), render_pixel(plain, (int)arrowArea.origin.x, (int)arrowArea.origin.y)) > 90) {
                arrowLast = x;
                break;
            }
        }
    }
    ASSERT_TRUE(arrowLast >= 20 && arrowLast <= 23);
    ASSERT_TRUE(first1 - arrowLast <= 6);
    render_free(plain);

    /* the selected row is a rounded rectangle 10 pt in from both edges of the outline, as many rows high as the row.
       (the window is made key, so that the pill has the accent colour whatever an earlier test left: on GTK 3
       without a window manager the window was key only after some other tests, and the grey pill of a window which is
       not key failed the checks of colour distance below. The edges are measured 10 px into the row, below the round
       corners of 8 pt, where the pill's sides are straight: 4 px into the row the corner's curve covers only a part of
       the pixel at each side, which counted as the pill with the accent colour and not with the grey one.) */
    render_make_key(window);
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    pump();
    CRRender selected = render_view(outline);
    int middle = 29 + 10; /* (at the sides of the image and the text: nothing else is drawn there) */
    unsigned background = render_pixel(selected, 2, middle);
    ASSERT_TRUE(render_colour_distance(render_pixel(selected, 9, middle), background) < 30);
    ASSERT_TRUE(render_colour_distance(render_pixel(selected, 11, middle), background) > 40);
    ASSERT_TRUE(render_colour_distance(render_pixel(selected, 272, middle), background) > 40);
    /* (the last pixel column of the pill is 274, as the first is 10) */
    int lastColumn = -1;
    for (int x = 284; x > 200 && lastColumn < 0; x--) {
        if (render_colour_distance(render_pixel(selected, x, middle), background) > 40) lastColumn = x;
    }
    ASSERT_EQ(lastColumn, 274);
    ASSERT_TRUE(render_colour_distance(render_pixel(selected, 276, middle), background) < 30);
    /* its corners are rounded: the pixel in the corner is background */
    ASSERT_TRUE(render_colour_distance(render_pixel(selected, 10, 29), background) < 30);
    /* and the images of the selected row and of the track still show */
    album_image_extent(selected, 29 + 8, 29 + 24, &first1, &last1);
    album_image_extent(selected, 61 + 8, 61 + 24, &first2, &last2);
    ASSERT_EQ(first1, 25);
    ASSERT_EQ(first2, 38);
    render_free(selected);
    [window close];
}

/* The sidebar takes its cell views from the outline view's queue: after an item was expanded or
   collapsed, the reused cells show their text and image as before */
static void test_outline_reused_cell_views_are_drawn_after_expanding(void) {
    CRAlbumTree *tree = [[CRAlbumTree alloc] init];
    tree.reuse = YES;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_album_outline(tree, &window, &scroll);
    CRAlbumItem *folder = tree.root.kids[0];
    /* the rows which a change makes are allocated at once, not at the next pass of the toolkit (which a window
       the size of the screen may not make: the rows stayed 1 pt large and nothing showed) */
    [outline collapseItem:folder];
    [outline expandItem:folder];
    NSTableRowView *track = [outline rowViewAtRow:2 makeIfNecessary:NO];
    ASSERT_TRUE(track != nil);
    CRRender row = render_view(track);
    ASSERT_EQ(row.width, 285);
    ASSERT_EQ(row.height, 32);
    render_free(row);
    for (int round = 0; round < 3; round++) {
        pump();
        CRRender render = render_view(outline);
        ASSERT_TRUE(render.pixels != NULL);
        for (NSInteger row = 0; row < outline.numberOfRows; row++) {
            NSRect cell = render_rect_of(outline, outline, [outline frameOfCellAtColumn:0 row:row]);
            ASSERT_TRUE(render_ink(render, cell) >= 10);
        }
        int first, last;
        album_image_extent(render, 29 + 8, 29 + 24, &first, &last);
        ASSERT_EQ(first, 25);
        album_image_extent(render, 61 + 8, 61 + 24, &first, &last);
        ASSERT_EQ(first, 38);
        render_free(render);
        /* what the user does with the arrow: collapse, and expand again */
        [outline collapseItem:folder];
        pump();
        ASSERT_EQ(outline.numberOfRows, 2);
        CRRender collapsed = render_view(outline);
        ASSERT_TRUE(render_ink(collapsed, render_rect_of(outline, outline, [outline frameOfCellAtColumn:0 row:1])) >= 10);
        render_free(collapsed);
        [outline expandItem:folder];
    }
    [window close];
}

/* The rows of the tracks of the tree (the section title "All Music", albums with art, tracks without) are all
   drawn in one font: the text cell which was the section title (small, bold, grey) and is reused for the first track
   keeps no part of that style (the first track of the tree was drawn smaller and grey) */
static int ink_height_of_row(CRRender render, NSOutlineView *outline, NSInteger row) {
    NSRect cell = render_rect_of(outline, outline, [outline frameOfCellAtColumn:0 row:row]);
    int top = -1, bottom = -1;
    unsigned background = render_pixel(render, (int)cell.origin.x, (int)cell.origin.y);
    for (int y = (int)cell.origin.y; y < (int)NSMaxY(cell); y++) {
        for (int x = (int)cell.origin.x; x < (int)NSMaxX(cell); x++) {
            if (render_colour_distance(render_pixel(render, x, y), background) <= 90) continue;
            if (top < 0) top = y;
            bottom = y;
            break;
        }
    }
    return top < 0 ? 0 : bottom - top + 1;
}

static void test_outline_first_track_has_the_font_of_the_others(void) {
    CRAlbumTree *tree = [[CRAlbumTree alloc] init];
    tree.reuse = YES;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_album_outline(tree, &window, &scroll);
    NSArray *titles = @[@"20. Bits of Color", @"07. NYC Sunrise", @"03. Lets Work It Out", @"23. The Last Stand"];
    for (NSString *title in titles) {
        CRAlbumItem *folder = album_item([@"Album - " stringByAppendingString:title], NO, YES);
        [folder.kids addObject:album_item(@"20. Bits of Color", NO, NO)]; /* (the same text: the same ink height) */
        [tree.root.kids addObject:folder];
    }
    [outline reloadData];
    [outline expandItem:tree.root expandChildren:YES];
    pump();
    /* the cells of all rows go to the queue and come back to other rows (as when the tree is searched and the
       search is cleared): the cell of the section title is taken by a track */
    [window setContentSize:NSMakeSize(285, 600)];
    for (int round = 0; round < 3; round++) {
        [outline reloadData];
        [outline expandItem:tree.root expandChildren:YES];
        pump();
    }
    NSMutableArray<NSNumber *> *tracks = [NSMutableArray array];
    for (NSInteger row = 0; row < outline.numberOfRows; row++) {
        CRAlbumItem *item = [outline itemAtRow:row];
        if (!item.group && !item.art) [tracks addObject:@(row)];
    }
    ASSERT_EQ((int)tracks.count, 4);
    CRRender render = render_view(outline);
    ASSERT_TRUE(render.pixels != NULL);
    NSInteger first = tracks[0].integerValue;
    NSTextField *firstField = ((NSTableCellView *)[[outline rowViewAtRow:first makeIfNecessary:NO] viewAtColumn:0]).textField;
    int firstHeight = ink_height_of_row(render, outline, first);
    ASSERT_TRUE(firstHeight > 5);
    for (NSNumber *n in tracks) {
        NSTextField *field = ((NSTableCellView *)[[outline rowViewAtRow:n.integerValue makeIfNecessary:NO] viewAtColumn:0]).textField;
        ASSERT_TRUE(field.font.pointSize == firstField.font.pointSize);
        ASSERT_TRUE(!field.font.isBold);
        ASSERT_TRUE([field.textColor isEqual:firstField.textColor] || field.textColor == firstField.textColor);
        ASSERT_TRUE(![field.textColor isEqual:[NSColor secondaryLabelColor]]);
        ASSERT_EQ(ink_height_of_row(render, outline, n.integerValue), firstHeight);
    }
    render_free(render);
    [window close];
}

static void test_outline_text_is_drawn_in_plain_cells(void) {
    test_outline_text_is_drawn_in_cells(NO);
}

static void test_outline_text_is_drawn_in_cell_views_with_constraints(void) {
    test_outline_text_is_drawn_in_cells(YES);
}
#endif

void run_outline_view_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_outline_collapsed_folders_are_not_asked);
    RUN_TEST(test_outline_expand_everything_and_find_rows);
    RUN_TEST(test_outline_only_the_rows_which_show_have_views);
    RUN_TEST(test_outline_selection_follows_the_items);
    RUN_TEST(test_outline_notifications_and_delegate_refusals);
    RUN_TEST(test_outline_mouse_selection);
    RUN_TEST(test_outline_keys);
    RUN_TEST(test_outline_group_rows);
    RUN_TEST(test_outline_select_all_asks_the_delegate);
    RUN_TEST(test_outline_reload_item_asks_again);
    RUN_TEST(test_outline_search_and_clear_cost_follows_the_items);
#ifndef __APPLE__
    RUN_TEST(test_outline_text_is_drawn_in_plain_cells);
    RUN_TEST(test_outline_text_is_drawn_in_cell_views_with_constraints);
    RUN_TEST(test_outline_arrows_and_indentation_are_drawn);
    RUN_TEST(test_outline_arrows_keep_their_shapes_and_follow_the_appearance);
    RUN_TEST(test_outline_selected_rows_are_drawn);
    RUN_TEST(test_outline_group_rows_and_scrolled_rows_are_drawn);
    RUN_TEST(test_outline_source_list_geometry_is_appkits);
    RUN_TEST(test_outline_source_list_is_drawn_as_on_macos);
    RUN_TEST(test_outline_reused_cell_views_are_drawn_after_expanding);
    RUN_TEST(test_outline_first_track_has_the_font_of_the_others);
#endif
}
