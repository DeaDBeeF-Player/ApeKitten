/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* A toolbar's stretching items and the system's sidebar button */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#undef interface

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

@interface CRToolbarSource : NSObject <NSToolbarDelegate> {
@public
    NSSlider *slider;
}
@end

@implementation CRToolbarSource
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ NSToolbarToggleSidebarItemIdentifier, @"seek" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)inserted {
    (void)toolbar;
    (void)inserted;
    if (![identifier isEqualToString:@"seek"]) return nil;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
    item.view = slider;
    item.minSize = NSMakeSize(100, 24);
    item.maxSize = NSMakeSize(10000, 24);
    return item;
}
@end

static void test_toolbar_stretching_item(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    CRToolbarSource *source = [[CRToolbarSource alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"cr toolbar test"];
    toolbar.delegate = source;
    window.toolbar = toolbar;
    [window orderFront:nil];
    _CRPlatformPumpMainLoop(50);
    double narrow = source->slider.frame.size.width;
    ASSERT_TRUE(narrow > 250 && narrow < 400);
    [window setContentSize:NSMakeSize(700, 200)];
    _CRPlatformPumpMainLoop(50);
    ASSERT_DOUBLE_EQ(source->slider.frame.size.width - narrow, 300, 2);
    [window close];
}

static void test_toolbar_sidebar_toggle(void) {
    NSSplitViewController *split = [[NSSplitViewController alloc] init];
    NSViewController *side = [[NSViewController alloc] init], *main = [[NSViewController alloc] init];
    side.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    main.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, 200)];
    NSSplitViewItem *sidebar = [NSSplitViewItem sidebarWithViewController:side];
    [split addSplitViewItem:sidebar];
    [split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:main]];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.contentViewController = split;
    CRToolbarSource *source = [[CRToolbarSource alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"cr toolbar test 2"];
    toolbar.delegate = source;
    window.toolbar = toolbar;
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(50);
    ASSERT_TRUE(!sidebar.collapsed);
    ASSERT_TRUE([NSApp sendAction:@selector(toggleSidebar:) to:nil from:nil]);
    _CRPlatformPumpMainLoop(50);
    ASSERT_TRUE(sidebar.collapsed);
    [window close];
}

void run_win32_toolbar_tests(void) {
    RUN_TEST(test_toolbar_stretching_item);
    RUN_TEST(test_toolbar_sidebar_toggle);
}

#endif /* _WIN32 */
