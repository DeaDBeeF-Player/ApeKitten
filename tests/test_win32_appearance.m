/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What view controllers and observers of the occlusion state are told when views of a window come to be seen or no
 * longer, as measured on macOS.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#undef interface
#include "occlusion_ticker.h"

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(50);
}

static NSMutableString *g_log;

@interface CROcclusionCount : NSObject {
@public
    int changes;
}
- (void)changed:(NSNotification *)n;
@end

@implementation CROcclusionCount
- (void)changed:(NSNotification *)n { (void)n; changes++; }
@end

/* Logs name+ / name++ (will, did appear) and name- / name-- (will, did disappear) */
@interface CRAppearanceController : NSViewController {
@public
    NSString *name;
}
@end

@implementation CRAppearanceController
- (void)log:(NSString *)what {
    [g_log appendString:name];
    [g_log appendString:what];
}
- (void)viewWillAppear { [self log:@"+ "]; }
- (void)viewDidAppear { [self log:@"++ "]; }
- (void)viewWillDisappear { [self log:@"- "]; }
- (void)viewDidDisappear { [self log:@"-- "]; }
@end

static CRAppearanceController *controller(NSString *name, NSRect frame) {
    CRAppearanceController *c = [[CRAppearanceController alloc] init];
    c->name = name;
    c.view = [[NSView alloc] initWithFrame:frame];
    return c;
}

static NSWindow *new_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    g_log = [NSMutableString string];
    return window;
}

#define ASSERT_SEEN(expected) do { \
    ASSERT_STR_EQ(g_log.UTF8String, expected); \
    [g_log setString:@""]; \
} while (0)

static void test_appearance_of_window(void) {
    NSWindow *window = new_window();
    CRAppearanceController *outer = controller(@"o", NSMakeRect(0, 0, 300, 200));
    CRAppearanceController *inner = controller(@"i", NSMakeRect(10, 10, 50, 50));
    [outer.view addSubview:inner.view];
    [window.contentView addSubview:outer.view];
    ASSERT_SEEN("");
    CROcclusionCount *count = [[CROcclusionCount alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:count selector:@selector(changed:)
                                                 name:NSWindowDidChangeOcclusionStateNotification object:window];
    ASSERT_TRUE(!(window.occlusionState & NSWindowOcclusionStateVisible));
    [window orderFront:nil];
    ASSERT_SEEN("o+ i+ o++ i++ ");
    pump();
    ASSERT_TRUE(window.occlusionState & NSWindowOcclusionStateVisible);
    ASSERT_EQ(count->changes, 1);

    /* minimized and restored */
    HWND hwnd = _cr_win32_window_hwnd(window);
    ShowWindow(hwnd, SW_MINIMIZE);
    pump();
    ASSERT_TRUE(window.miniaturized && !window.visible);
    ASSERT_TRUE(!(window.occlusionState & NSWindowOcclusionStateVisible));
    ASSERT_SEEN("o- i- o-- i-- ");
    ShowWindow(hwnd, SW_RESTORE);
    pump();
    ASSERT_TRUE(!window.miniaturized && window.visible);
    ASSERT_TRUE(window.occlusionState & NSWindowOcclusionStateVisible);
    ASSERT_SEEN("o+ i+ o++ i++ ");
    ASSERT_EQ(count->changes, 3);

    [window orderOut:nil];
    ASSERT_SEEN("o- i- o-- i-- ");
    pump();
    ASSERT_TRUE(!(window.occlusionState & NSWindowOcclusionStateVisible));
    ASSERT_EQ(count->changes, 4);
    [[NSNotificationCenter defaultCenter] removeObserver:count];
    [window close];
}

static void test_appearance_of_views(void) {
    NSWindow *window = new_window();
    [window orderFront:nil];
    pump();
    CRAppearanceController *outer = controller(@"o", NSMakeRect(0, 0, 300, 200));
    CRAppearanceController *inner = controller(@"i", NSMakeRect(10, 10, 50, 50));
    [outer.view addSubview:inner.view];

    /* the did comes a turn later, inner first */
    [window.contentView addSubview:outer.view];
    ASSERT_SEEN("o+ i+ ");
    pump();
    ASSERT_SEEN("i++ o++ ");

    inner.view.hidden = YES;
    ASSERT_SEEN("i- i-- ");
    inner.view.hidden = YES;
    ASSERT_SEEN("");
    inner.view.hidden = NO;
    ASSERT_SEEN("i+ i++ ");
    outer.view.hidden = YES;
    ASSERT_SEEN("o- i- o-- i-- ");
    outer.view.hidden = NO;
    ASSERT_SEEN("o+ i+ o++ i++ ");

    [outer.view removeFromSuperview];
    ASSERT_SEEN("o- i- i-- o-- ");
    [window orderOut:nil];
    pump();
    ASSERT_SEEN("");
    [window close];
}

static void test_appearance_in_split_and_tab_views(void) {
    NSWindow *window = new_window();
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    split.vertical = YES;
    CRAppearanceController *left = controller(@"l", NSMakeRect(0, 0, 100, 200));
    CRAppearanceController *right = controller(@"r", NSMakeRect(100, 0, 200, 200));
    [split addSubview:left.view];
    [split addSubview:right.view];
    window.contentView = split;
    [window orderFront:nil];
    pump();
    ASSERT_SEEN("l+ r+ l++ r++ ");
    [split setPosition:0 ofDividerAtIndex:0];
    pump();
    if ([split isSubviewCollapsed:left.view]) ASSERT_SEEN("l- l-- ");
    else ASSERT_SEEN("");

    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    CRAppearanceController *first = controller(@"1", NSMakeRect(0, 0, 100, 100));
    CRAppearanceController *second = controller(@"2", NSMakeRect(0, 0, 100, 100));
    for (CRAppearanceController *page in @[ first, second ]) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:page->name];
        item.view = page.view;
        [tabs addTabViewItem:item];
    }
    window.contentView = tabs;
    pump();
    [g_log setString:@""];
    [tabs selectTabViewItemAtIndex:1];
    pump();
    ASSERT_TRUE([g_log rangeOfString:@"1- "].location != NSNotFound);
    ASSERT_TRUE([g_log rangeOfString:@"2++ "].location != NSNotFound);
    [window close];
}

/* A view which animates only while its window is seen (a visualization): its timer stops and it is not drawn while
   the window is minimized or hidden, and goes on when the window is shown again */
static void test_animating_view_stops_while_window_is_minimized_or_hidden(void) {
    NSWindow *window = new_window();
    CROccController *occ = [[CROccController alloc] init];
    CROccView *view = [[CROccView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    occ.view = view;
    window.contentViewController = occ;
    [window orderFront:nil];
    pump();
    pump();
    int t0 = occ->ticks, d0 = view->draws;
    for (int i = 0; i < 6; i++) pump();
    ASSERT_TRUE(occ->ticks - t0 >= 5);
    ASSERT_TRUE(view->draws - d0 >= 3);

    HWND hwnd = _cr_win32_window_hwnd(window);
    ShowWindow(hwnd, SW_MINIMIZE);
    pump();
    t0 = occ->ticks;
    d0 = view->draws;
    for (int i = 0; i < 6; i++) pump();
    ASSERT_EQ(occ->ticks, t0);
    ASSERT_EQ(view->draws, d0);
    ASSERT_EQ(occ->disappeared, 1);

    ShowWindow(hwnd, SW_RESTORE);
    pump();
    t0 = occ->ticks;
    for (int i = 0; i < 6; i++) pump();
    ASSERT_TRUE(occ->ticks - t0 >= 5);

    [window orderOut:nil];
    pump();
    t0 = occ->ticks;
    d0 = view->draws;
    for (int i = 0; i < 6; i++) pump();
    ASSERT_EQ(occ->ticks, t0);
    ASSERT_EQ(view->draws, d0);
    [window close];
}

void run_win32_appearance_tests(void) {
    RUN_TEST(test_animating_view_stops_while_window_is_minimized_or_hidden);
    RUN_TEST(test_appearance_of_window);
    RUN_TEST(test_appearance_of_views);
    RUN_TEST(test_appearance_in_split_and_tab_views);
}

#endif /* _WIN32 */
