/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Pictures of the tables and the outline of the Win32 backend, for looking at (they check nothing): a source list in the
 * style of a sidebar with music (the section, the folders, the tracks with a picture, expanded by an Option-click on the
 * section, a selected row, text which is cut with an ellipsis), a table with a header, and a table with a cell which
 * is being edited. Without CR_TEST_SHOTS (a folder) the tests are skipped. Suite "win32_pictures".
 */
#ifdef _WIN32
#import <Cocoa/Cocoa.h>
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "win32/test_png.h"
#import "test_harness.h"
#include <stdlib.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(300);
}

/* The client area of a window of the test, from its own device context */
static void write_picture(NSWindow *window, const char *path) {
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    CGContextRef shot = CGBitmapContextCreateARGB32((size_t)client.right, (size_t)client.bottom);
    CGImageRef image = CGBitmapContextCreateImage(shot);
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    HDC dc = GetWindowDC(hwnd);
    BitBlt(memory, 0, 0, client.right, client.bottom, dc, origin.x - outer.left, origin.y - outer.top, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();
    SelectObject(memory, old);
    DeleteDC(memory);
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride); /* (GDI leaves the alpha at 0) */
    for (int y = 0; y < client.bottom; y++) {
        for (int x = 0; x < client.right; x++) pixels[(size_t)y * stride + (size_t)x * 4 + 3] = 255;
    }
    NSData *data = png_data(image);
    FILE *file = fopen(path, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(shot);
}

/* --- A source list with a tree --- */

@interface PicNode : NSObject {
@public
    NSString *title;
    NSArray<PicNode *> *children;
    BOOL group;
}
@end
@implementation PicNode
@end

static PicNode *node(NSString *title, NSArray *children) {
    PicNode *n = [PicNode new];
    n->title = title;
    n->children = children ?: @[];
    return n;
}

@interface PicTree : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate> {
@public
    PicNode *root;
}
@end

@implementation PicTree
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item {
    return item ? (NSInteger)((PicNode *)item)->children.count : 1;
}
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)i ofItem:(id)item {
    return item ? ((PicNode *)item)->children[(NSUInteger)i] : root;
}
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item { return ((PicNode *)item)->children.count > 0; }
- (BOOL)outlineView:(NSOutlineView *)ov isGroupItem:(id)item { return item == root; }
- (NSView *)outlineView:(NSOutlineView *)ov viewForTableColumn:(NSTableColumn *)column item:(id)item {
    PicNode *n = item;
    NSTableCellView *view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 262, 28)];
    NSTextField *field = [NSTextField labelWithString:n->title];
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    view.textField = field;
    if (n != root) {
        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
        iv.image = [NSImage imageWithSize:NSMakeSize(28, 28) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [(n->children.count ? [NSColor systemBlueColor] : [NSColor systemOrangeColor]) setFill];
            NSRectFill(NSInsetRect(r, 2, 2));
            return YES;
        }];
        view.imageView = iv;
        [view addSubview:iv];
        field.frame = NSMakeRect(38, 4, 220, 20);
    } else {
        field.frame = NSMakeRect(0, 4, 250, 20);
    }
    field.autoresizingMask = NSViewWidthSizable;
    [view addSubview:field];
    return view;
}
@end

static void test_picture_of_a_source_list_tree(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    [NSApplication sharedApplication];
    PicTree *tree = [PicTree new];
    tree->root = node(@"All Music", @[
        node(@"Bob Dylan - Highway 61 Revisited (Remastered Deluxe Anniversary Edition)", @[
            node(@"01 - Like a Rolling Stone", nil), node(@"02 - Tombstone Blues", nil),
            node(@"03 - It Takes a Lot to Laugh, It Takes a Train to Cry and a Very Long Title", nil) ]),
        node(@"Miles Davis - Kind of Blue", @[ node(@"01 - So What", nil), node(@"02 - Freddie Freeloader", nil) ]),
        node(@"Radiohead - OK Computer", @[ node(@"01 - Airbag", nil) ]),
    ]);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 280, 320)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 280, 320)];
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 280, 320)];
    outline.headerView = nil;
    outline.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    outline.allowsMultipleSelection = YES;
    outline.rowHeight = 28;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 262;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.dataSource = tree;
    outline.delegate = tree;
    scroll.documentView = outline;
    window.contentView = scroll;
    [window makeKeyAndOrderFront:nil];
    pump();
    /* Option-click on the section: all of it opens */
    NSRect row = [outline rectOfRow:0];
    NSPoint inWindow = [outline convertPoint:NSMakePoint(40, NSMidY(row)) toView:nil];
    NSView *hit = [outline hitTest:[outline.superview convertPoint:NSMakePoint(40, NSMidY(row)) fromView:outline]];
    _CRViewMouseDown(hit, 1, 1, NSEventModifierFlagOption, inWindow);
    _CRViewMouseUp(hit, 1, 1, NSEventModifierFlagOption, inWindow);
    pump();
    ASSERT_TRUE(outline.numberOfRows > 8); /* the section, 3 folders and their 6 tracks */
    [window makeFirstResponder:outline];
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
    pump();
    write_picture(window, [NSString stringWithFormat:@"%s/source-list-tree.png", folder].UTF8String);
    [window close];
}

/* --- A table --- */

@interface PicTable : NSObject <NSTableViewDataSource>
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *rows;
@end
@implementation PicTable
- (instancetype)init {
    if ((self = [super init])) {
        _rows = [NSMutableArray array];
        NSArray *names = @[ @"Artist", @"Album", @"Title", @"Year", @"[Multiple Values]" ];
        NSArray *values = @[ @"Bob Dylan", @"Highway 61 Revisited (Remastered Deluxe Anniversary Edition)", @"Like a Rolling Stone", @"1965", @"" ];
        for (NSUInteger i = 0; i < names.count; i++) [_rows addObject:[@[ names[i], values[i] ] mutableCopy]];
    }
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { return (NSInteger)_rows.count; }
- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    return _rows[(NSUInteger)row][[c.identifier isEqualToString:@"name"] ? 0 : 1];
}
- (void)tableView:(NSTableView *)tv setObjectValue:(id)v forTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    _rows[(NSUInteger)row][[c.identifier isEqualToString:@"name"] ? 0 : 1] = v;
}
@end

static void test_picture_of_a_table_with_a_cell_being_edited(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    [NSApplication sharedApplication];
    PicTable *ds = [PicTable new];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 190)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 360, 190)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 360, 190)];
    table.usesAlternatingRowBackgroundColors = YES;
    NSTableColumn *name = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    name.title = @"Name";
    name.width = 90;
    NSTableColumn *value = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    value.title = @"Value";
    value.width = 240;
    value.editable = YES;
    [table addTableColumn:name];
    [table addTableColumn:value];
    table.dataSource = ds;
    scroll.documentView = table;
    window.contentView = scroll;
    [window makeKeyAndOrderFront:nil];
    pump();
    [window makeFirstResponder:table];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    [table editColumn:1 row:2 withEvent:nil select:YES];
    pump();
    write_picture(window, [NSString stringWithFormat:@"%s/table-cell-editing.png", folder].UTF8String);
    [window close];
}

void run_win32_pictures_tests(void) {
    RUN_TEST(test_picture_of_a_source_list_tree);
    RUN_TEST(test_picture_of_a_table_with_a_cell_being_edited);
}
#endif
