/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* An outline with the look of a source list: the heights of its section titles, and what is painted differently */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#undef interface

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

/* One section "Library" with two items */
@interface CRSidebarSource : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate>
@end

@implementation CRSidebarSource
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item {
    (void)view;
    return !item ? 1 : [item isEqual:@"Library"] ? 2 : 0;
}
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item {
    (void)view;
    return !item ? @"Library" : index ? @"Artists" : @"Albums";
}
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item {
    (void)view;
    return [item isEqual:@"Library"];
}
- (BOOL)outlineView:(NSOutlineView *)view isGroupItem:(id)item {
    (void)view;
    return [item isEqual:@"Library"];
}
- (NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(id)item {
    (void)view;
    (void)column;
    return [NSTextField labelWithString:item];
}
@end

static void test_source_list(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 250, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 250, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    column.width = 200;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.headerView = nil;
    outline.rowHeight = 28;
    CRSidebarSource *source = [[CRSidebarSource alloc] init];
    outline.dataSource = source;
    outline.delegate = source;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 250, 200)];
    scroll.documentView = outline;
    window.contentView = scroll;
    [window orderFront:nil];
    [outline reloadData];
    [outline expandItem:@"Library"];
    _CRPlatformPumpMainLoop(50);
    ASSERT_EQ(outline.numberOfRows, 3);
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:0].size.height, 28, 0.5);

    outline.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    [outline reloadData];
    _CRPlatformPumpMainLoop(50);
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:0].size.height, 19, 0.5);
    ASSERT_DOUBLE_EQ([outline frameOfCellAtColumn:0 row:1].size.height, 28, 0.5);

    /* the title is small and bold, the items are not */
    NSTextField *heading = (NSTextField *)[outline viewAtColumn:0 row:0 makeIfNecessary:YES];
    NSTextField *item = (NSTextField *)[outline viewAtColumn:0 row:1 makeIfNecessary:YES];
    ASSERT_TRUE(heading && item);
    ASSERT_DOUBLE_EQ(heading.font.pointSize, 11, 0.01);
    ASSERT_TRUE(item.font.pointSize != 11);
    [window close];
}

void run_win32_sidebar_tests(void) {
    RUN_TEST(test_source_list);
}

#endif /* _WIN32 */
