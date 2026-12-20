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

@interface NSOutlineView (CRSidebarTest)
- (CGFloat)_heightOfRow:(NSInteger)row;
@end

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
    ASSERT_DOUBLE_EQ([outline _heightOfRow:0], 28, 0.5);

    outline.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    [outline reloadData];
    _CRPlatformPumpMainLoop(50);
    ASSERT_DOUBLE_EQ([outline _heightOfRow:0], 19, 0.5);
    ASSERT_DOUBLE_EQ([outline _heightOfRow:1], 28, 0.5);

    NSView *heading = [outline viewAtColumn:0 row:0 makeIfNecessary:YES];
    NSView *item = [outline viewAtColumn:0 row:1 makeIfNecessary:YES];
    ASSERT_TRUE(heading && item);
    ASSERT_TRUE([_cr_win32_view([heading _peer]) onSourceListHeading]);
    ASSERT_TRUE(![_cr_win32_view([item _peer]) onSourceListHeading]);
    [window close];
}

void run_win32_sidebar_tests(void) {
    RUN_TEST(test_source_list);
}

#endif /* _WIN32 */
