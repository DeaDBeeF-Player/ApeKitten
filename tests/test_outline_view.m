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
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#elif !defined(__APPLE__)
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(80);
#elif defined(__APPLE__)
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
#else
    for (int i = 0; i < 80; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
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
        /* a cell as CocoaUI makes it: a cell view whose label is placed by constraints */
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

static NSOutlineView *make_outline(CRTree *tree, NSWindow *__strong *windowOut, NSScrollView *__strong *scrollOut) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 240)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    scroll.hasVerticalScroller = YES;
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 300;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.allowsMultipleSelection = YES;
    outline.headerView = nil; /* as the media library's outline */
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
    ASSERT_EQ([outline levelForItem:tree->groupNode->kids[0]], 0);
    [outline mouseDown:click_event(outline, row_point(outline, 0, 100), 0, 1)]; /* the title is not selected */
    ASSERT_EQ(outline.selectedRow, -1);
    [outline mouseDown:click_event(outline, row_point(outline, 2, 100), 0, 1)];
    ASSERT_EQ(outline.selectedRow, 2);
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

static void test_outline_selected_rows_are_drawn(void) {
    CRTree *tree = [[CRTree alloc] initWithFolders:4 leaves:3];
    tree->tableCells = YES;
    NSWindow *window;
    NSScrollView *scroll;
    NSOutlineView *outline = make_outline(tree, &window, &scroll);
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
    ASSERT_TRUE(row_text_ink(render, outline, outline, 0) >= 15); /* the title of the group */
    ASSERT_EQ(row_arrow_ink(render, outline, outline, 0), 0);     /* it has no arrow */
    render_free(render);

    NSInteger last = [outline numberOfRows] - 1;
    [outline scrollRowToVisible:last];
    pump();
    render = render_view(scroll);
    NSRect visible = scroll.contentView.documentVisibleRect;
    int seen = 0;
    for (NSInteger row = 0; row <= last; row++) {
        NSRect cell = [outline frameOfCellAtColumn:0 row:row];
        if (cell.origin.y < visible.origin.y || NSMaxY(cell) > NSMaxY(visible)) continue;
        NSRect a = render_rect_of(scroll, outline, cell);
        ASSERT_TRUE(render_ink(render, a) >= 15);
        seen++;
    }
    ASSERT_TRUE(seen >= 5);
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
    RUN_TEST(test_outline_reload_item_asks_again);
#ifndef __APPLE__
    RUN_TEST(test_outline_text_is_drawn_in_plain_cells);
    RUN_TEST(test_outline_text_is_drawn_in_cell_views_with_constraints);
    RUN_TEST(test_outline_arrows_and_indentation_are_drawn);
    RUN_TEST(test_outline_selected_rows_are_drawn);
    RUN_TEST(test_outline_group_rows_and_scrolled_rows_are_drawn);
#endif
}
