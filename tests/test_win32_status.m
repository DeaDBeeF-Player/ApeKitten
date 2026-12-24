/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Status items on Windows (NSStatusBar.m, win32/CRStatus.m). The taskbar is a stand-in which records what it is told; its
 * messages are sent to the window of the items as the system sends them.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "../ApeKitten/AppKit/backend/_crb_status.h"
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <shellapi.h>

/* --- The taskbar --- */

static struct {
    BOOL there;    /* a taskbar runs */
    BOOL icon;     /* it has the icon */
    UINT number;
    UINT version;
    HWND window;
    HICON picture;
    WCHAR tip[128];
    int adds, removes, iconChanges;
} g_bar;

static WINBOOL bar_call(DWORD message, void *pointer) {
    NOTIFYICONDATAW *data = pointer;
    if (!g_bar.there) return FALSE;
    switch (message) {
        case NIM_ADD:
            if (g_bar.icon) return FALSE;
            g_bar.icon = YES;
            g_bar.adds++;
            g_bar.number = data->uID;
            g_bar.window = data->hWnd;
            break;
        case NIM_SETVERSION:
            g_bar.version = data->uVersion;
            return TRUE;
        case NIM_DELETE:
            if (!g_bar.icon) return FALSE;
            g_bar.icon = NO;
            g_bar.removes++;
            return TRUE;
        case NIM_MODIFY:
            if (!g_bar.icon) return FALSE;
            if (data->uFlags & NIF_ICON) g_bar.iconChanges++;
            break;
    }
    if (data->uFlags & NIF_ICON) g_bar.picture = data->hIcon;
    if (data->uFlags & NIF_TIP) wcscpy(g_bar.tip, data->szTip);
    return TRUE;
}

static void bar_event(UINT event, int x, int y) {
    SendMessageW(g_bar.window, CR_WM_STATUS, MAKEWPARAM(x, y), MAKELPARAM(event, g_bar.number));
}

/* A click as the taskbar tells of it (version 4 of its messages) */
static void bar_click(void) {
    bar_event(WM_LBUTTONDOWN, 5, 5);
    bar_event(WM_LBUTTONUP, 5, 5);
    bar_event(NIN_SELECT, 5, 5);
}

static WINBOOL (*g_real)(DWORD message, void *data);

static void begin(void) {
    [NSApplication sharedApplication];
    memset(&g_bar, 0, sizeof(g_bar));
    g_bar.there = YES;
    if (!g_real) g_real = _cr_win32_notify_icon;
    _cr_win32_notify_icon = bar_call;
}

/* --- What the clicks reach --- */

@interface StatusTarget : NSObject <NSMenuDelegate> {
@public
    int _clicks, _middle, _chosen, _updates, _opened, _closed;
    BOOL _closedBeforeAction;
    id _sender;
    NSStatusItem *_dropped; /* let go in the action */
}
@end

@implementation StatusTarget
- (void)clicked:(id)sender {
    _sender = sender;
    if (NSApp.currentEvent.type == NSEventTypeOtherMouseUp && NSApp.currentEvent.buttonNumber == 2) _middle++;
    else if (NSApp.currentEvent.type == NSEventTypeLeftMouseUp) _clicks++;
    _dropped = nil;
}
- (void)chosen:(id)sender {
    (void)sender;
    _chosen++;
    _closedBeforeAction = _closed == 1;
}
- (void)menuNeedsUpdate:(NSMenu *)menu { (void)menu; _updates++; }
- (void)menuWillOpen:(NSMenu *)menu { (void)menu; _opened++; }
- (void)menuDidClose:(NSMenu *)menu { (void)menu; _closed++; }
@end

static NSStatusItem *new_item(StatusTarget *target) {
    NSStatusItem *item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    item.button.target = target;
    item.button.action = @selector(clicked:);
    return item;
}

static int picture_width(HICON icon) {
    ICONINFO info;
    BITMAP bitmap = { 0 };
    if (!icon || !GetIconInfo(icon, &info)) return 0;
    GetObjectW(info.hbmColor, sizeof(bitmap), &bitmap);
    DeleteObject(info.hbmColor);
    DeleteObject(info.hbmMask);
    return bitmap.bmWidth;
}

/* --- Tests --- */

static void test_status_item_is_shown_and_goes_away(void) {
    begin();
    @autoreleasepool {
        NSStatusItem *item = new_item(nil);
        item.button.toolTip = @"First";
        ASSERT_TRUE(item.visible);
        ASSERT_TRUE(g_bar.icon);
        ASSERT_EQ(g_bar.version, NOTIFYICON_VERSION_4);
        ASSERT_TRUE(!IsWindowVisible(g_bar.window));
        ASSERT_TRUE(wcscmp(g_bar.tip, L"First") == 0);
        ASSERT_EQ(picture_width(g_bar.picture), GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForSystem()));
        item.button.toolTip = @"Second";
        ASSERT_TRUE(wcscmp(g_bar.tip, L"Second") == 0);
        item.visible = NO;
        ASSERT_TRUE(!g_bar.icon && !item.visible);
        item.visible = YES;
        ASSERT_TRUE(g_bar.icon && item.visible);
        [[NSStatusBar systemStatusBar] removeStatusItem:item];
        ASSERT_TRUE(!g_bar.icon && !item.visible);
        item = new_item(nil);
        ASSERT_TRUE(item.visible);
    }
    ASSERT_TRUE(!g_bar.icon); /* with the last reference */
    ASSERT_EQ(g_bar.adds, 3);
    ASSERT_EQ(g_bar.removes, 3);
}

static void test_status_item_picture_and_long_tip(void) {
    begin();
    NSStatusItem *item = new_item(nil);
    ASSERT_TRUE(item.visible);
    HICON before = g_bar.picture;
    item.button.image = [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor redColor] setFill];
        NSRectFill(rect);
        return YES;
    }];
    ASSERT_EQ(g_bar.iconChanges, 1);
    ASSERT_TRUE(g_bar.picture != before);
    ASSERT_EQ(picture_width(g_bar.picture), GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForSystem()));
    /* the same scale: nothing to do */
    SendMessageW(g_bar.window, WM_DISPLAYCHANGE, 32, MAKELPARAM(800, 600));
    ASSERT_EQ(g_bar.iconChanges, 1);
    NSMutableString *text = [NSMutableString string];
    for (int i = 0; i < 30; i++) [text appendString:@"0123456789"];
    item.button.toolTip = text;
    ASSERT_EQ(wcslen(g_bar.tip), 127);
    ASSERT_EQ(g_bar.tip[126], 0x2026);
}

static void test_status_item_comes_back_with_the_taskbar(void) {
    begin();
    g_bar.there = NO;
    NSStatusItem *item = new_item(nil);
    ASSERT_TRUE(!item.visible);
    HWND window = FindWindowW(CR_STATUS_WINDOW_CLASS, NULL);
    ASSERT_TRUE(window != NULL);
    UINT created = RegisterWindowMessageW(L"TaskbarCreated");
    g_bar.there = YES;
    SendMessageW(window, created, 0, 0);
    ASSERT_TRUE(g_bar.icon);
    /* it ended without a word, and is made anew */
    g_bar.icon = g_bar.there = NO;
    ASSERT_TRUE(!item.visible);
    g_bar.there = YES;
    SendMessageW(window, created, 0, 0);
    ASSERT_TRUE(g_bar.icon && item.visible);
    /* one which is not wanted stays away */
    item.visible = NO;
    SendMessageW(window, created, 0, 0);
    ASSERT_TRUE(!g_bar.icon);
}

static void test_status_item_clicks(void) {
    begin();
    StatusTarget *target = [[StatusTarget alloc] init];
    NSStatusItem *item = new_item(target);
    ASSERT_TRUE(item.visible);
    bar_click();
    ASSERT_EQ(target->_clicks, 1);
    ASSERT_TRUE(target->_sender == item.button);
    /* a double click is one */
    bar_click();
    bar_event(WM_LBUTTONDBLCLK, 5, 5);
    bar_event(WM_LBUTTONUP, 5, 5);
    bar_event(NIN_SELECT, 5, 5);
    ASSERT_EQ(target->_clicks, 2);
    bar_click();
    ASSERT_EQ(target->_clicks, 3);
    /* Return on the icon, which the taskbar tells of twice */
    bar_event(NIN_KEYSELECT, 5, 5);
    bar_event(NIN_KEYSELECT, 5, 5);
    ASSERT_EQ(target->_clicks, 4);
    /* the middle button only when it is asked for */
    bar_event(WM_MBUTTONUP, 5, 5);
    ASSERT_EQ(target->_middle, 0);
    NSInteger before = [item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskOtherMouseUp];
    ASSERT_EQ(before, NSEventMaskLeftMouseUp);
    bar_event(WM_MBUTTONDOWN, 5, 5);
    bar_event(WM_MBUTTONUP, 5, 5);
    ASSERT_EQ(target->_middle, 1);
    ASSERT_EQ(target->_clicks, 4);
    ASSERT_TRUE(NSApp.currentEvent == nil);
}

static void test_status_item_let_go_in_its_action(void) {
    begin();
    StatusTarget *target = [[StatusTarget alloc] init];
    @autoreleasepool {
        target->_dropped = new_item(target);
        ASSERT_TRUE(target->_dropped.visible);
    }
    bar_click();
    ASSERT_EQ(target->_clicks, 1);
    ASSERT_TRUE(!g_bar.icon);
}

/* What the open menu shows; then its second item is chosen with the keys */
static int g_menuItems;
static WCHAR g_menuFirst[64];

static void CALLBACK menu_is_open(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)message; (void)time;
    HWND window = FindWindowW(L"#32768", NULL);
    HMENU menu = window ? (HMENU)SendMessageW(window, 0x01E1 /* MN_GETHMENU */, 0, 0) : NULL;
    if (!menu) return;
    KillTimer(hwnd, timer);
    g_menuItems = GetMenuItemCount(menu);
    GetMenuStringW(menu, 0, g_menuFirst, 64, MF_BYPOSITION);
    PostMessageW(g_bar.window, WM_KEYDOWN, VK_DOWN, 0);
    PostMessageW(g_bar.window, WM_KEYDOWN, VK_DOWN, 0);
    PostMessageW(g_bar.window, WM_KEYDOWN, VK_RETURN, 0);
}

static void open_menu(UINT event) {
    g_menuItems = 0;
    UINT_PTR timer = SetTimer(g_bar.window, 77, 50, menu_is_open);
    bar_event(event, 100, 100);
    KillTimer(g_bar.window, timer);
}

static void test_status_item_menu(void) {
    begin();
    StatusTarget *target = [[StatusTarget alloc] init];
    NSStatusItem *item = new_item(target);
    ASSERT_TRUE(item.visible);
    bar_event(WM_CONTEXTMENU, 100, 100); /* no menu: nothing */
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.delegate = target;
    [menu addItemWithTitle:@"First" action:@selector(clicked:) keyEquivalent:@""].target = target;
    [menu addItemWithTitle:@"Second" action:@selector(chosen:) keyEquivalent:@""].target = target;
    item.menu = menu;
    open_menu(WM_CONTEXTMENU);
    ASSERT_EQ(g_menuItems, 2);
    ASSERT_TRUE(wcscmp(g_menuFirst, L"First") == 0);
    ASSERT_EQ(target->_chosen, 1);
    ASSERT_EQ(target->_clicks, 0);
    ASSERT_TRUE(target->_updates >= 1);
    ASSERT_EQ(target->_opened, 1);
    ASSERT_EQ(target->_closed, 1);
    ASSERT_TRUE(target->_closedBeforeAction);
    /* a click opens it when the button does nothing itself */
    item.button.action = NULL;
    open_menu(NIN_SELECT);
    ASSERT_EQ(g_menuItems, 2);
    ASSERT_EQ(target->_chosen, 2);
}

/* Last: no item can be made after it which shows */
static void test_status_items_go_with_the_program(void) {
    begin();
    NSStatusItem *item = new_item(nil);
    ASSERT_TRUE(item.visible);
    _CRStatusItemsRemoveAll();
    ASSERT_TRUE(!g_bar.icon && !item.visible);
    item.button.toolTip = @"Later";
    item.visible = YES;
    ASSERT_TRUE(!g_bar.icon);
}

void run_win32_status_tests(void) {
    RUN_TEST(test_status_item_is_shown_and_goes_away);
    RUN_TEST(test_status_item_picture_and_long_tip);
    RUN_TEST(test_status_item_comes_back_with_the_taskbar);
    RUN_TEST(test_status_item_clicks);
    RUN_TEST(test_status_item_let_go_in_its_action);
    RUN_TEST(test_status_item_menu);
    RUN_TEST(test_status_items_go_with_the_program);
    if (g_real) _cr_win32_notify_icon = g_real;
}

#endif /* _WIN32 */
