/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* A toolbar's stretching items and the system's sidebar button */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRView.h"
#import "../ApeKitten/AppKit/backend/_crb_view.h"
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
    return @[ NSToolbarToggleSidebarItemIdentifier, @"slider" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)inserted {
    (void)toolbar;
    (void)inserted;
    if (![identifier isEqualToString:@"slider"]) return nil;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
    item.view = slider;
    item.minSize = NSMakeSize(100, 24);
    item.maxSize = NSMakeSize(10000, 24);
    return item;
}
@end

/* Gives the same view every time, as a program which owns its item views does */
@interface CRReusingToolbarSource : NSObject <NSToolbarDelegate> {
@public
    NSSlider *slider;
}
@end

@implementation CRReusingToolbarSource
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"slider" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)inserted {
    (void)toolbar;
    (void)inserted;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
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

/* A view outlives its superview: it can be added elsewhere */
static void test_subview_of_deallocated_view(void) {
    NSView *child = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    /* made first, so that it cannot take the dead view's place in memory */
    NSView *second = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    id held = nil; /* the dead view's peer, which something may still refer to */
    @autoreleasepool {
        NSView *first = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        [first addSubview:child];
        held = (__bridge id)[first _peer];
    }
    ASSERT_TRUE(held != nil && child.superview == nil);
    ASSERT_TRUE(_crb_view_parent([child _peer]) == NULL);
    [second addSubview:child];
    ASSERT_TRUE(child.superview == second);
    ASSERT_TRUE(_crb_view_parent([child _peer]) == [second _peer]);
}

/* Showing a window again makes its toolbar anew, with the same item views */
static void test_toolbar_item_view_survives_reorder_front(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    CRReusingToolbarSource *source = [[CRReusingToolbarSource alloc] init];
    source->slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"cr toolbar test 3"];
    toolbar.delegate = source;
    window.toolbar = toolbar;
    for (int i = 0; i < 3; i++) {
        @autoreleasepool {
            [window makeKeyAndOrderFront:nil];
            _CRPlatformPumpMainLoop(50);
        }
    }
    _CRWin32View *peer = (__bridge _CRWin32View *)[source->slider _peer];
    ASSERT_TRUE(source->slider.window == window);
    ASSERT_TRUE(source->slider.superview != nil);
    ASSERT_TRUE(_crb_view_parent([source->slider _peer]) == [source->slider.superview _peer]);
    ASSERT_TRUE(peer->hwnd && IsWindowVisible(peer->hwnd));
    ASSERT_TRUE(source->slider.frame.size.width > 250);
    [window close];
}

void run_win32_toolbar_tests(void) {
    RUN_TEST(test_toolbar_stretching_item);
    RUN_TEST(test_toolbar_sidebar_toggle);
    RUN_TEST(test_subview_of_deallocated_view);
    RUN_TEST(test_toolbar_item_view_survives_reorder_front);
}

#endif /* _WIN32 */
