/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menus, toolbar, tables, scroll views, panels and clipboard of the Win32 backend, operated with messages posted
 * to their windows.
 *
 * CR_TEST_FILES (a folder): where the file which the open panel is told to choose is made.
 * CR_TEST_SHOTS (a folder): containers.png, a picture of a toolbar and a scrolled table, is written there.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "win32/test_png.h"
#import <objc/runtime.h>
#import "test_harness.h"
#include <commctrl.h>
#include <stdlib.h>
#include <wchar.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(50);
}

/* --- Helpers --- */

static NSWindow *new_window(int width, int height) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

static _CRWin32View *peer_of(NSView *view) {
    return _cr_win32_view([view _peer]);
}

static NSRect peer_frame(_CRWin32View *v) {
    int x, y;
    _cr_win32_view_origin(v, &x, &y);
    return NSMakeRect(x, y, v->width, v->height);
}

/* A message at a point of the window in points from its top left */
static void post_at(HWND hwnd, UINT message, WPARAM wparam, double x, double y) {
    double scale = GetDpiForWindow(hwnd) / 96.0;
    PostMessageW(hwnd, message, wparam, MAKELPARAM((int)(x * scale), (int)(y * scale)));
}

static void click_at(HWND hwnd, double x, double y) {
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, x, y);
    post_at(hwnd, WM_LBUTTONUP, 0, x, y);
    pump();
}

static void post_key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
}

static void key(HWND hwnd, int virtualKey) {
    post_key(hwnd, virtualKey);
    pump();
}

static void hold(int virtualKey) {
    BYTE state[256] = { 0 };
    if (virtualKey) state[virtualKey] = 0x80;
    SetKeyboardState(state);
}

/* --- Menus --- */

@interface CRMenuTarget : NSObject {
@public
    int plain, checked, disabled, context;
    BOOL allow;
}
@end

@implementation CRMenuTarget
- (void)plain:(id)sender { plain++; }
- (void)check:(NSMenuItem *)sender { checked++; }
- (void)never:(id)sender { disabled++; }
- (void)context:(id)sender { context++; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (sel_isEqual(item.action, @selector(never:))) return allow;
    if (sel_isEqual(item.action, @selector(check:))) item.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
@end

static NSString *menu_text(HMENU menu, int position) {
    WCHAR wide[128] = { 0 };
    GetMenuStringW(menu, (UINT)position, wide, 128, MF_BYPOSITION);
    char utf8[512] = { 0 };
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, sizeof(utf8), NULL, NULL);
    return [NSString stringWithUTF8String:utf8];
}

static NSMenu *test_menu(CRMenuTarget *target) {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Tools"];
    NSMenuItem *root = [[NSMenuItem alloc] init];
    root.submenu = menu;
    [bar addItem:root];
    NSMenuItem *plain = [menu addItemWithTitle:@"Run & stop" action:@selector(plain:) keyEquivalent:@"g"];
    plain.target = target;
    plain.keyEquivalentModifierMask = NSEventModifierFlagControl; /* (the default, Command, is the Windows key) */
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *check = [menu addItemWithTitle:@"Checked" action:@selector(check:) keyEquivalent:@"K"];
    check.target = target;
    check.keyEquivalentModifierMask = NSEventModifierFlagControl;
    NSMenuItem *never = [menu addItemWithTitle:@"Never" action:@selector(never:) keyEquivalent:@"j"];
    never.target = target;
    never.keyEquivalentModifierMask = NSEventModifierFlagControl;
    return bar;
}

static void test_menu_bar(void) {
    CRMenuTarget *target = [[CRMenuTarget alloc] init];
    NSMenu *previous = NSApp.mainMenu;
    NSWindow *window = new_window(300, 200);
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    RECT before, after;
    GetClientRect(hwnd, &before);
    NSApp.mainMenu = test_menu(target);
    /* (the menu bar is that of the program's first window: this one is given it directly) */
    _crb_window_set_menu([window _windowPeer], NSApp.mainMenu);
    pump();
    GetClientRect(hwnd, &after);
    ASSERT_EQ(after.bottom, before.bottom); /* the bar took its room from the frame */

    HMENU bar = GetMenu(hwnd);
    ASSERT_TRUE(bar != NULL);
    ASSERT_EQ(GetMenuItemCount(bar), 1);
    ASSERT_TRUE([menu_text(bar, 0) isEqualToString:@"Tools"]);
    HMENU tools = GetSubMenu(bar, 0);
    ASSERT_EQ(GetMenuItemCount(tools), 4);
    ASSERT_TRUE([menu_text(tools, 0) isEqualToString:@"Run && stop\tCtrl+G"]);
    ASSERT_TRUE([menu_text(tools, 2) isEqualToString:@"Checked\tCtrl+Shift+K"]);
    ASSERT_TRUE((GetMenuState(tools, 3, MF_BYPOSITION) & MF_GRAYED) != 0);
    ASSERT_TRUE((GetMenuState(tools, 2, MF_BYPOSITION) & MF_CHECKED) == 0);

    PostMessageW(hwnd, WM_COMMAND, GetMenuItemID(tools, 2), 0);
    PostMessageW(hwnd, WM_COMMAND, GetMenuItemID(tools, 3), 0);
    pump();
    ASSERT_EQ(target->checked, 1);
    ASSERT_EQ(target->disabled, 0);
    /* opening validates again */
    target->allow = YES;
    SendMessageW(hwnd, WM_INITMENUPOPUP, (WPARAM)tools, 0);
    ASSERT_EQ(GetMenuItemCount(tools), 4);
    ASSERT_TRUE((GetMenuState(tools, 3, MF_BYPOSITION) & MF_GRAYED) == 0);
    ASSERT_TRUE((GetMenuState(tools, 2, MF_BYPOSITION) & MF_CHECKED) != 0);
    SendMessageW(hwnd, WM_UNINITMENUPOPUP, (WPARAM)tools, 0);
    PostMessageW(hwnd, WM_COMMAND, GetMenuItemID(tools, 3), 0);
    pump();
    ASSERT_EQ(target->disabled, 1);

    /* Command is Control */
    hold(VK_CONTROL);
    key(hwnd, 'G');
    hold(0);
    ASSERT_EQ(target->plain, 1);

    NSApp.mainMenu = previous;
    _crb_window_set_menu([window _windowPeer], nil);
    ASSERT_TRUE(GetMenu(hwnd) == NULL);
    [window close];
}

/* The names of the keys are in the language of ApeKitten's texts, as they are printed on the keyboards */
static void test_menu_key_names(void) {
    NSWindow *window = new_window(300, 200);
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Tools"];
    NSMenuItem *root = [[NSMenuItem alloc] init];
    root.submenu = menu;
    [bar addItem:root];
    NSMenuItem *item = [menu addItemWithTitle:@"Item" action:NULL keyEquivalent:@"K"];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl | NSEventModifierFlagOption;
    unichar delete = NSDeleteFunctionKey;
    item = [menu addItemWithTitle:@"Item" action:NULL keyEquivalent:[NSString stringWithCharacters:&delete length:1]];
    item.keyEquivalentModifierMask = 0;
    item = [menu addItemWithTitle:@"Item" action:NULL keyEquivalent:@" "];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;

    HWND hwnd = _cr_win32_window_hwnd(window);
    _crb_window_set_menu([window _windowPeer], bar);
    HMENU tools = GetSubMenu(GetMenu(hwnd), 0);
    ASSERT_STR_EQ(menu_text(tools, 0).UTF8String, "Item\tCtrl+Alt+Shift+K");
    ASSERT_STR_EQ(menu_text(tools, 1).UTF8String, "Item\tDel");
    ASSERT_STR_EQ(menu_text(tools, 2).UTF8String, "Item\tCtrl+Space");

    /* (a build without translations stays English) */
    if ([NSBundle crUseLanguage:@"de"]) {
        SendMessageW(hwnd, WM_INITMENUPOPUP, (WPARAM)tools, 0);
        NSString *letter = menu_text(tools, 0), *forwardDelete = menu_text(tools, 1), *space = menu_text(tools, 2);
        SendMessageW(hwnd, WM_UNINITMENUPOPUP, (WPARAM)tools, 0);
        [NSBundle crUseLanguage:nil];
        ASSERT_STR_EQ(letter.UTF8String, "Item\tStrg+Alt+Umschalt+K");
        ASSERT_STR_EQ(forwardDelete.UTF8String, "Item\tEntf");
        ASSERT_STR_EQ(space.UTF8String, "Item\tStrg+Leertaste");
    }
    _crb_window_set_menu([window _windowPeer], nil);
    [window close];
}

/* What is posted once a context menu is open goes to its loop */
static HWND g_menuWindow;
static int g_menuKeys;

static void CALLBACK choose_in_menu(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)time;
    KillTimer(NULL, timer);
    for (int i = 0; i < g_menuKeys; i++) post_key(g_menuWindow, VK_DOWN);
    post_key(g_menuWindow, g_menuKeys ? VK_RETURN : VK_ESCAPE);
}

@interface CRMenuView : NSView
@end
@implementation CRMenuView
@end

static void test_context_menu(void) {
    CRMenuTarget *target = [[CRMenuTarget alloc] init];
    NSWindow *window = new_window(300, 200);
    CRMenuView *view = [[CRMenuView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *first = [menu addItemWithTitle:@"One" action:@selector(plain:) keyEquivalent:@""];
    first.target = target;
    NSMenuItem *second = [menu addItemWithTitle:@"Two" action:@selector(context:) keyEquivalent:@""];
    second.target = target;
    view.menu = menu;
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    g_menuWindow = _cr_win32_window_hwnd(window);

    g_menuKeys = 2;
    SetTimer(NULL, 0, 200, choose_in_menu);
    post_at(g_menuWindow, WM_RBUTTONDOWN, MK_RBUTTON, 50, 50);
    _CRPlatformPumpMainLoop(800);
    ASSERT_EQ(target->context, 1);
    ASSERT_EQ(target->plain, 0);

    g_menuKeys = 0;
    SetTimer(NULL, 0, 200, choose_in_menu);
    post_at(g_menuWindow, WM_RBUTTONDOWN, MK_RBUTTON, 50, 50);
    _CRPlatformPumpMainLoop(800);
    ASSERT_EQ(target->context, 1);
    [window close];
}

/* --- Toolbar --- */

@interface CRToolbarOwner : NSObject <NSToolbarDelegate> {
@public
    int actions;
}
@end

@implementation CRToolbarOwner
- (void)act:(id)sender { actions++; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[ @"left", NSToolbarFlexibleSpaceItemIdentifier, @"picture" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar {
    return @[ @"picture" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = [identifier isEqualToString:@"left"] ? @"Left" : @"Picture";
    item.target = self;
    item.action = @selector(act:);
    if ([identifier isEqualToString:@"picture"]) {
        item.image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [[NSColor redColor] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:r] fill];
            return YES;
        }];
    }
    return item;
}
@end

static void test_toolbar(void) {
    CRToolbarOwner *owner = [[CRToolbarOwner alloc] init];
    NSWindow *window = new_window(400, 200);
    NSView *content = window.contentView;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"test"];
    toolbar.delegate = owner;
    window.toolbar = toolbar;
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    _CRWin32Window *w = _cr_win32_window_peer(window);
    ASSERT_TRUE(w->toolbar != nil);
    int chrome = (int)_crb_window_chrome_height([window _windowPeer]);
    ASSERT_TRUE(chrome >= 38);
    ASSERT_EQ(w->content->y, chrome);
    ASSERT_EQ(w->content->height, 200); /* the window grew by the toolbar */
    ASSERT_EQ(content.frame.size.height, 200);

    HWND left = FindWindowExW(hwnd, NULL, L"BUTTON", L"Left");
    HWND picture = FindWindowExW(hwnd, NULL, L"BUTTON", L"Picture");
    ASSERT_TRUE(left != NULL && picture != NULL);
    RECT a, b, client;
    GetWindowRect(left, &a);
    GetWindowRect(picture, &b);
    GetWindowRect(hwnd, &client);
    ASSERT_TRUE(b.left - a.right > 100); /* the flexible space */
    ASSERT_TRUE(b.bottom - b.top > a.bottom - a.top); /* a picture above the label */

    PostMessageW(left, BM_CLICK, 0, 0);
    pump();
    ASSERT_EQ(owner->actions, 1);
    ASSERT_TRUE(toolbar.selectedItemIdentifier == nil);
    PostMessageW(picture, BM_CLICK, 0, 0);
    pump();
    ASSERT_EQ(owner->actions, 2);
    ASSERT_TRUE([toolbar.selectedItemIdentifier isEqualToString:@"picture"]);

    toolbar.visible = NO;
    pump();
    ASSERT_EQ((int)_crb_window_chrome_height([window _windowPeer]), 0);
    ASSERT_EQ(w->content->y, 0);
    ASSERT_TRUE(!IsWindowVisible(left));
    toolbar.visible = YES;
    pump();
    ASSERT_TRUE(IsWindowVisible(left));
    [window close];
}

/* --- Tables and scroll views --- */

@interface CRTableOwner : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    NSInteger rows;
    BOOL views;
    int changes, activations;
}
@end

@implementation CRTableOwner
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return rows; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"%@ %d", column.identifier, (int)row];
}
- (void)tableViewSelectionDidChange:(NSNotification *)note { changes++; }
- (void)activate:(id)sender { activations++; }
@end

@interface CRViewTableOwner : CRTableOwner
@end
@implementation CRViewTableOwner
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    NSImageView *image = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
    NSTextField *label = [NSTextField labelWithString:@"text"];
    cell.imageView = image;
    cell.textField = label;
    [cell addSubview:image];
    [cell addSubview:label];
    return cell;
}
@end

static NSTableView *new_table(CRTableOwner *owner, NSWindow *window, NSScrollView **scrollOut) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 160)];
    scroll.hasVerticalScroller = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 160)];
    for (NSString *name in @[ @"first", @"second" ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
        column.title = name;
        column.width = 100;
        [table addTableColumn:column];
    }
    table.dataSource = owner;
    table.delegate = owner;
    table.target = owner;
    table.doubleAction = @selector(activate:);
    [table reloadData];
    scroll.documentView = table;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    pump();
    *scrollOut = scroll;
    return table;
}

/* The middle of a row, in window points */
static NSPoint row_middle(NSTableView *table, int row) {
    NSRect frame = peer_frame(peer_of(table)), r = [table frameOfCellAtColumn:0 row:row];
    return NSMakePoint(frame.origin.x + 30, frame.origin.y + r.origin.y + r.size.height / 2);
}

static HWND child_of_class(HWND parent, const WCHAR *className) {
    return FindWindowExW(parent, NULL, className, NULL);
}

static void test_table_selection(void) {
    CRTableOwner *owner = [[CRTableOwner alloc] init];
    owner->rows = 4;
    NSWindow *window = new_window(300, 160);
    NSScrollView *scroll = nil;
    NSTableView *table = new_table(owner, window, &scroll);
    HWND hwnd = _cr_win32_window_hwnd(window);
    ASSERT_EQ(table.numberOfRows, 4);
    ASSERT_EQ(table.selectedRow, -1);

    /* the header is in a clip view of its own above the first row: titles over the cells, 28 points tall */
    ASSERT_TRUE(table.headerView != nil && [table.headerView.superview isKindOfClass:[NSClipView class]]);
    ASSERT_TRUE(table.headerView.superview != scroll.contentView && table.headerView.superview.superview == scroll);
    ASSERT_EQ((int)table.headerView.frame.size.height, 28);
    ASSERT_EQ((int)table.headerView.frame.size.width, 300);

    NSPoint at = row_middle(table, 2);
    click_at(hwnd, at.x, at.y);
    ASSERT_EQ(table.selectedRow, 2);
    ASSERT_EQ(owner->changes, 1);
    ASSERT_TRUE(window.firstResponder == table);
    ASSERT_EQ([table rowAtPoint:[table convertPoint:NSMakePoint(at.x, 160 - at.y) fromView:nil]], 2);
    ASSERT_EQ(owner->activations, 0);
    click_at(hwnd, at.x, at.y); /* at once again: a double click */
    ASSERT_EQ(owner->changes, 1);
    ASSERT_EQ(owner->activations, 1);

    key(hwnd, VK_DOWN);
    ASSERT_EQ(table.selectedRow, 3);
    key(hwnd, VK_DOWN);
    ASSERT_EQ(table.selectedRow, 3);
    key(hwnd, VK_HOME); /* as AppKit, Home scrolls and does not select */
    ASSERT_EQ(table.selectedRow, 3);
    key(hwnd, VK_UP);
    key(hwnd, VK_UP);
    key(hwnd, VK_UP);
    ASSERT_EQ(table.selectedRow, 0);
    key(hwnd, VK_RETURN);
    ASSERT_EQ(owner->activations, 2);

    at = row_middle(table, 1);
    click_at(hwnd, at.x, at.y);
    post_at(hwnd, WM_LBUTTONDBLCLK, MK_LBUTTON, at.x, at.y); /* the second press, as the system sends it */
    post_at(hwnd, WM_LBUTTONUP, 0, at.x, at.y);
    pump();
    ASSERT_EQ(table.selectedRow, 1);
    ASSERT_EQ(owner->activations, 3);

    /* several rows, with Shift and Control */
    table.allowsMultipleSelection = YES;
    at = row_middle(table, 0);
    click_at(hwnd, at.x, at.y); /* what a range starts at */
    at = row_middle(table, 1);
    click_at(hwnd, at.x, at.y);
    at = row_middle(table, 3);
    hold(VK_SHIFT);
    click_at(hwnd, at.x, at.y);
    hold(0);
    ASSERT_EQ(table.selectedRowIndexes.count, 3);
    at = row_middle(table, 2);
    hold(VK_LWIN); /* Command (the Windows key) toggles, as in AppKit; the library does not map Ctrl */
    click_at(hwnd, at.x, at.y);
    hold(0);
    ASSERT_EQ(table.selectedRowIndexes.count, 2);
    ASSERT_TRUE([table isRowSelected:1] && [table isRowSelected:3]);

    /* a reload keeps what is selected */
    owner->rows = 3;
    [table reloadData];
    pump();
    ASSERT_TRUE([table isRowSelected:1] && [table isRowSelected:2]);
    [table deselectAll:nil];
    ASSERT_EQ(table.selectedRow, -1);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    ASSERT_EQ(table.selectedRow, 1);
    [window close];
}

/* An outline of one section with two items; its delegate keeps the section from being selected, gives it a row view
   of its own and notes what expands and collapses */
@interface CRRowView : NSTableRowView
@end
@implementation CRRowView
@end

@interface CRChoosingOutlineOwner : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate> {
@public
    int expanded, collapsed, posted;
}
@end

@implementation CRChoosingOutlineOwner
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    return item == nil ? 1 : [item isEqual:@"section"] ? 2 : 0;
}
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    return item == nil ? @"section" : index == 0 ? @"one" : @"two";
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item { return [item isEqual:@"section"]; }
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item {
    return item;
}
- (NSTableRowView *)outlineView:(NSOutlineView *)outlineView rowViewForItem:(id)item {
    return [item isEqual:@"section"] ? [[CRRowView alloc] initWithFrame:NSZeroRect] : nil;
}
- (NSIndexSet *)outlineView:(NSOutlineView *)outlineView selectionIndexesForProposedSelection:(NSIndexSet *)rows {
    NSMutableIndexSet *allowed = [[NSMutableIndexSet alloc] init];
    for (NSUInteger i = rows.firstIndex; i != (NSUInteger)NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        if (i != 0) [allowed addIndex:i];
    }
    return allowed;
}
- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    if ([notification.userInfo[@"NSObject"] isEqual:@"section"]) expanded++;
}
- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    if ([notification.userInfo[@"NSObject"] isEqual:@"section"]) collapsed++;
}
- (void)posted:(NSNotification *)notification { posted++; }
@end

static void test_outline_delegate_choices(void) {
    CRChoosingOutlineOwner *owner = [[CRChoosingOutlineOwner alloc] init];
    NSWindow *window = new_window(300, 160);
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 300, 160)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 200;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.dataSource = owner;
    outline.delegate = owner;
    [[NSNotificationCenter defaultCenter] addObserver:owner
                                             selector:@selector(posted:)
                                                 name:NSOutlineViewItemDidExpandNotification
                                               object:outline];
    [outline reloadData];
    [window.contentView addSubview:outline];
    [window makeKeyAndOrderFront:nil];
    pump();

    [outline expandItem:@"section"];
    [outline expandItem:@"section"]; /* open already: nothing happens */
    pump();
    ASSERT_EQ(outline.numberOfRows, 3);
    ASSERT_EQ(owner->expanded, 1);
    ASSERT_EQ(owner->posted, 1);
    ASSERT_TRUE([[outline rowViewAtRow:0 makeIfNecessary:NO] isKindOfClass:[CRRowView class]]);
    ASSERT_TRUE(![[outline rowViewAtRow:1 makeIfNecessary:NO] isKindOfClass:[CRRowView class]]);

    HWND hwnd = _cr_win32_window_hwnd(window);
    NSPoint at = row_middle(outline, 1);
    click_at(hwnd, at.x, at.y);
    ASSERT_EQ(outline.selectedRow, 1);
    at = row_middle(outline, 0);
    click_at(hwnd, at.x + 60, at.y); /* (past the disclosure arrow) */
    ASSERT_TRUE(![outline isRowSelected:0]);
    outline.allowsMultipleSelection = YES;
    at = row_middle(outline, 2);
    click_at(hwnd, at.x, at.y);
    at = row_middle(outline, 0);
    hold(VK_SHIFT);
    click_at(hwnd, at.x + 60, at.y);
    hold(0);
    ASSERT_TRUE(![outline isRowSelected:0]);
    ASSERT_EQ(outline.selectedRowIndexes.count, 2);

    [outline collapseItem:@"section"];
    ASSERT_EQ(owner->collapsed, 1);
    [[NSNotificationCenter defaultCenter] removeObserver:owner];
    [window close];
}

static void test_table_cell_views(void) {
    CRViewTableOwner *owner = [[CRViewTableOwner alloc] init];
    owner->rows = 3;
    NSWindow *window = new_window(300, 160);
    NSScrollView *scroll = nil;
    NSTableView *table = new_table(owner, window, &scroll);
    ASSERT_EQ(table.numberOfRows, 3);
    /* each row shows its row view, which holds the cells where AppKit puts them */
    NSTableRowView *rowView = [table rowViewAtRow:1 makeIfNecessary:YES];
    ASSERT_TRUE(rowView.superview == table);
    NSTableCellView *cell = [table viewAtColumn:1 row:1 makeIfNecessary:NO];
    ASSERT_TRUE(cell.superview == rowView);
    ASSERT_EQ(peer_of(cell)->x, 133); /* the margin, the first column and the space between */
    ASSERT_EQ(peer_of(cell)->width, 100);
    ASSERT_EQ(peer_of(cell)->height, 24);
    /* the views in a cell are where their frames say */
    _CRWin32View *image = peer_of(cell.imageView), *label = peer_of(cell.textField);
    ASSERT_EQ(image->x, 0);
    ASSERT_EQ(image->width, 18);
    ASSERT_EQ(image->height, 18);
    ASSERT_EQ(label->x, 0);
    ASSERT_EQ([table rowForView:cell.textField], 1);
    ASSERT_EQ([table rowForView:[rowView viewAtColumn:0]], 1);
    [window close];
}

/* How many pixels of a row are of one colour (0xRRGGBB, within a little), in what the window painted last */
static int row_pixels(NSWindow *window, NSTableView *table, int row, uint32_t colour) {
    _CRWin32View *list = peer_of(table);
    _CRWin32Window *w = _cr_win32_view_window(list);
    UpdateWindow(w->hwnd);
    NSRect frame = peer_frame(list), r = [table rectOfRow:row];
    double scale = window.backingScaleFactor;
    int found = 0;
    for (int y = (int)((frame.origin.y + r.origin.y) * scale) + 1;
         y < (int)((frame.origin.y + r.origin.y + r.size.height) * scale) - 1; y++) {
        for (int x = (int)(frame.origin.x * scale) + 1; x < (int)((frame.origin.x + 300) * scale) - 1; x++) {
            uint32_t p = image_px(w->back, x, y);
            int close = 1;
            for (int shift = 0; shift < 24; shift += 8) {
                close = close && abs((int)((p >> shift) & 255) - (int)((colour >> shift) & 255)) <= 2;
            }
            found += close;
        }
    }
    return found;
}

static uint32_t rgb_of(CRThemeRGB c) {
    return (uint32_t)(c.r * 255 + 0.5) << 16 | (uint32_t)(c.g * 255 + 0.5) << 8 | (uint32_t)(c.b * 255 + 0.5);
}

/* Whether the system has the window active is not the tests' to say (another application may come forward at any
   time): the window is told what a test needs */
static void activate(NSWindow *window, BOOL active) {
    SendMessageW(_cr_win32_window_hwnd(window), WM_ACTIVATE, active ? WA_ACTIVE : WA_INACTIVE, 0);
}

/* As in AppKit: the selected row of the table which has the focus is in the accent colour and its text in the colour
   which goes with it; without the focus it is grey */
static void test_table_selection_colours(void) {
    CRViewTableOwner *owner = [[CRViewTableOwner alloc] init];
    owner->rows = 3;
    NSWindow *window = new_window(300, 160);
    NSScrollView *scroll = nil;
    NSTableView *table = new_table(owner, window, &scroll);
    uint32_t accent = rgb_of(_crb_theme()->accentBackground), text = rgb_of(_crb_theme()->accentForeground);
    activate(window, YES);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [window makeFirstResponder:table];
    pump();
    int filled = row_pixels(window, table, 1, accent), letters = row_pixels(window, table, 1, text);
    [window makeFirstResponder:nil];
    pump();
    int grey = row_pixels(window, table, 1, accent);
    [window close];
    ASSERT_TRUE(filled > 2000);
    ASSERT_TRUE(letters > 10);
    ASSERT_EQ(grey, 0);
}

/* --- Background styles of cells --- */

/* A cell view which draws by its style, as programs' own cells do */
@interface CRStyledCell : NSTableCellView {
@public
    int told;
}
@end

@implementation CRStyledCell
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    told++;
    [super setBackgroundStyle:style];
}
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    BOOL emphasized = self.backgroundStyle == NSBackgroundStyleEmphasized;
    [[NSColor colorWithRed:emphasized ? 0 : 1 green:emphasized ? 1 : 0 blue:emphasized ? 0 : 1 alpha:1] setFill];
    NSRectFill(NSMakeRect(200, 0, 10, 10));
}
@end

@interface CRStyledControl : NSControl {
@public
    NSBackgroundStyle style;
}
@end

@implementation CRStyledControl
- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    style = backgroundStyle;
}
@end

/* (a plain view hears nothing) */
@interface CRStyledView : NSView {
@public
    int told;
}
@end

@implementation CRStyledView
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    (void)style;
    told++;
}
@end

@interface CRStyleOwner : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    CRStyledCell *cells[2], *inner[2];
    CRStyledControl *controls[2];
    CRStyledView *views[2];
    NSTextField *labels[2], *reds[2];
}
@end

@implementation CRStyleOwner
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return 2;
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView;
    (void)column;
    CRStyledCell *cell = [[CRStyledCell alloc] initWithFrame:NSZeroRect];
    cells[row] = cell;
    labels[row] = [NSTextField labelWithString:@"MMMM"];
    reds[row] = [NSTextField labelWithString:@"MMMM"];
    reds[row].textColor = [NSColor redColor];
    labels[row].font = reds[row].font = [NSFont boldSystemFontOfSize:14];
    labels[row].frame = NSMakeRect(0, 0, 60, 20);
    reds[row].frame = NSMakeRect(70, 0, 60, 20);
    [cell addSubview:labels[row]];
    [cell addSubview:reds[row]];
    controls[row] = [[CRStyledControl alloc] initWithFrame:NSMakeRect(140, 0, 10, 10)];
    controls[row].cell = [[NSCell alloc] init];
    [cell addSubview:controls[row]];
    views[row] = [[CRStyledView alloc] initWithFrame:NSMakeRect(160, 0, 30, 10)];
    inner[row] = [[CRStyledCell alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [views[row] addSubview:inner[row]];
    [cell addSubview:views[row]];
    return cell;
}
@end

/* As measured on macOS: the cell views and controls of a selected row hear that they are on an emphasized background
   while the table has the focus in the key window; a label's own colour stays, the usual one gives way */
static void test_table_background_styles(void) {
    CRStyleOwner *owner = [[CRStyleOwner alloc] init];
    NSWindow *window = new_window(300, 120);
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 120)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"styles"];
    column.width = 250;
    [table addTableColumn:column];
    table.headerView = nil;
    table.dataSource = owner;
    table.delegate = owner;
    [window.contentView addSubview:table];
    [window makeKeyAndOrderFront:nil];
    [table reloadData];
    pump();
    activate(window, YES);
    CRStyledCell *cell = owner->cells[1];
    ASSERT_EQ(cell->told, 1);
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleNormal);

    uint32_t text = rgb_of(_crb_theme()->accentForeground);
    [window makeFirstResponder:table];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    pump();
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->inner[1].backgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->controls[1]->style, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->controls[1].cell.backgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->labels[1].cell.backgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->views[1]->told, 0);
    NSTableRowView *rowView = [table rowViewAtRow:1 makeIfNecessary:NO];
    ASSERT_EQ(rowView.interiorBackgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->cells[0].backgroundStyle, NSBackgroundStyleNormal);
    ASSERT_EQ(owner->cells[0]->told, 1); /* only changes are told */
    ASSERT_TRUE(row_pixels(window, table, 1, 0x00FF00) > 50);
    ASSERT_TRUE(row_pixels(window, table, 1, 0xFF0000) > 5);
    ASSERT_TRUE(row_pixels(window, table, 1, text) > 5);
    ASSERT_TRUE(row_pixels(window, table, 0, 0xFF00FF) > 50);

    activate(window, NO);
    pump();
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleNormal);
    ASSERT_TRUE(row_pixels(window, table, 1, 0xFF00FF) > 50);
    activate(window, YES);
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleEmphasized);
    [window makeFirstResponder:nil];
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleNormal);
    [window makeFirstResponder:table];
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleEmphasized);
    [table deselectAll:nil];
    ASSERT_EQ(cell.backgroundStyle, NSBackgroundStyleNormal);

    /* a reload tells the new cells, which the selection is restored to */
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [table reloadData];
    pump();
    ASSERT_TRUE(owner->cells[1] != cell);
    ASSERT_EQ(owner->cells[0].backgroundStyle, NSBackgroundStyleEmphasized);
    ASSERT_EQ(owner->cells[1].backgroundStyle, NSBackgroundStyleNormal);
    [window close];
}

/* Where the top of the table is in the window, from its top: below the header (28 points) when it is not scrolled */
static int table_top(NSTableView *table) {
    return (int)peer_frame(peer_of(table)).origin.y;
}

static void test_scrolling(void) {
    CRTableOwner *owner = [[CRTableOwner alloc] init];
    owner->rows = 40;
    NSWindow *window = new_window(300, 160);
    NSScrollView *scroll = nil;
    NSTableView *table = new_table(owner, window, &scroll);
    HWND hwnd = _cr_win32_window_hwnd(window);
    _CRWin32View *list = peer_of(table);
    HWND bar = NULL;
    for (HWND child = child_of_class(hwnd, L"SCROLLBAR"); child;
         child = FindWindowExW(hwnd, child, L"SCROLLBAR", NULL)) {
        if (IsWindowVisible(child)) {
            ASSERT_TRUE(bar == NULL); /* the vertical one only */
            bar = child;
        }
    }
    ASSERT_TRUE(bar != NULL);
    ASSERT_EQ(table_top(table), 28);
    ASSERT_TRUE(list->height > 160);
    ASSERT_TRUE(list->width < 300);
    /* the wheel: three lines a notch */
    POINT p = { 50, 80 };
    ClientToScreen(hwnd, &p);
    PostMessageW(hwnd, WM_MOUSEWHEEL, MAKEWPARAM(0, -WHEEL_DELTA), MAKELPARAM(p.x, p.y));
    pump();
    ASSERT_EQ(table_top(table), 28 - 54);
    ASSERT_EQ((int)peer_frame(peer_of(table.headerView)).origin.y, 0); /* the header stays at the top of what shows */
    PostMessageW(hwnd, WM_VSCROLL, SB_LINEDOWN, (LPARAM)bar);
    pump();
    ASSERT_EQ(table_top(table), 28 - 72);
    PostMessageW(hwnd, WM_VSCROLL, SB_PAGEUP, (LPARAM)bar);
    pump();
    ASSERT_EQ(table_top(table), 28);
    PostMessageW(hwnd, WM_VSCROLL, SB_BOTTOM, (LPARAM)bar);
    pump();
    ASSERT_EQ(table_top(table), 160 - list->height);
    SCROLLINFO info = { sizeof(info), SIF_POS, 0, 0, 0, 0, 0 };
    GetScrollInfo(bar, SB_CTL, &info);
    ASSERT_EQ(info.nPos, 28 - table_top(table));

    [table scrollRowToVisible:0];
    ASSERT_EQ(table_top(table), 28);
    [table scrollRowToVisible:30];
    NSRect r = [table rectOfRow:30];
    ASSERT_EQ((int)(r.origin.y + r.size.height) + table_top(table), 160);
    /* a click after scrolling finds the row which is there */
    NSPoint at = row_middle(table, 29);
    click_at(hwnd, at.x, at.y);
    ASSERT_EQ(table.selectedRow, 29);

    /* fewer rows: the bar goes and the list is at its top */
    owner->rows = 2;
    [table reloadData];
    pump();
    ASSERT_EQ(table_top(table), 28);
    ASSERT_TRUE(!IsWindowVisible(bar));
    ASSERT_EQ(list->width, 300);
    [window close];
}

/* --- A picture of them --- */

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
    /* GDI leaves the alpha at 0 */
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride);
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

/* A toolbar with a selected item, above a table which is scrolled both ways as far as it goes */
static void test_containers_picture(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    CRToolbarOwner *owner = [[CRToolbarOwner alloc] init];
    CRTableOwner *rows = [[CRTableOwner alloc] init];
    rows->rows = 30;
    NSWindow *window = new_window(300, 160);
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"picture"];
    toolbar.delegate = owner;
    window.toolbar = toolbar;
    NSScrollView *scroll = nil;
    NSTableView *table = new_table(rows, window, &scroll);
    scroll.hasHorizontalScroller = YES;
    table.tableColumns[0].width = 240;
    table.usesAlternatingRowBackgroundColors = YES;
    toolbar.selectedItemIdentifier = @"picture";
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:20] byExtendingSelection:NO];
    [table scrollRowToVisible:22];
    _CRPlatformPumpMainLoop(500);
    write_picture(window, [NSString stringWithFormat:@"%s/containers.png", folder].UTF8String);
    [window close];
}

/* --- Panels --- */

static const WCHAR *g_dialogText; /* typed into the file name of the dialog, NULL: it is cancelled */
static int g_dialogsSeen;
static UINT_PTR g_dialogTimer;

static WINBOOL CALLBACK find_edit(HWND hwnd, LPARAM lparam) {
    WCHAR name[32] = { 0 };
    GetClassNameW(hwnd, name, 32);
    if (wcsicmp(name, L"Edit") == 0 && IsWindowVisible(hwnd)) {
        *(HWND *)lparam = hwnd; /* the last one: that of the file name is below the others */
    }
    return TRUE;
}

static WINBOOL CALLBACK answer_dialog(HWND hwnd, LPARAM lparam) {
    (void)lparam;
    WCHAR name[32] = { 0 };
    GetClassNameW(hwnd, name, 32);
    if (wcscmp(name, L"#32770") != 0 || !IsWindowVisible(hwnd)) return TRUE;
    g_dialogsSeen++;
    KillTimer(NULL, g_dialogTimer);
    if (g_dialogText) {
        HWND edit = NULL;
        EnumChildWindows(hwnd, find_edit, (LPARAM)&edit);
        if (edit) SendMessageW(edit, WM_SETTEXT, 0, (LPARAM)g_dialogText);
        PostMessageW(hwnd, WM_COMMAND, IDOK, 0);
    } else {
        PostMessageW(hwnd, WM_COMMAND, IDCANCEL, 0);
    }
    return FALSE;
}

/* A timer of the thread runs in the dialog's loop too */
static void CALLBACK on_dialog(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd;
    (void)message;
    (void)timer;
    (void)time;
    EnumThreadWindows(GetCurrentThreadId(), answer_dialog, 0);
}

static void expect_dialog(const WCHAR *text) {
    g_dialogText = text;
    g_dialogsSeen = 0;
    g_dialogTimer = SetTimer(NULL, 0, 500, on_dialog);
}

static void test_open_panel(void) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    expect_dialog(NULL);
    ASSERT_EQ([panel runModal], NSModalResponseCancel);
    ASSERT_EQ(g_dialogsSeen, 1);
    ASSERT_EQ(panel.URLs.count, 0);

    const char *folder = cr_test_scratch_dir();
    NSString *relative = [NSString stringWithFormat:@"%s/chosen-by-test.txt", folder];
    WCHAR wide[MAX_PATH], full[MAX_PATH];
    MultiByteToWideChar(CP_UTF8, 0, relative.UTF8String, -1, wide, MAX_PATH);
    ASSERT_TRUE(GetFullPathNameW(wide, MAX_PATH, full, NULL) > 0);
    HANDLE file = CreateFileW(full, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    ASSERT_TRUE(file != INVALID_HANDLE_VALUE);
    CloseHandle(file);
    panel = [NSOpenPanel openPanel];
    expect_dialog(full);
    NSModalResponse response = [panel runModal];
    DeleteFileW(full);
    ASSERT_EQ(g_dialogsSeen, 1);
    ASSERT_EQ(response, NSModalResponseOK);
    ASSERT_EQ(panel.URLs.count, 1);
    ASSERT_TRUE([panel.URL.path.lastPathComponent isEqualToString:@"chosen-by-test.txt"]);
}

@interface CRFrameObserver : NSObject {
@public
    int changes;
}
@end
@implementation CRFrameObserver
- (void)changed:(NSNotification *)notification { (void)notification; changes++; }
@end

/* A view hears of its frame: set by the program, by an autoresizing mask and by Auto Layout */
static void test_frame_change_notification(void) {
    CRFrameObserver *observer = [[CRFrameObserver alloc] init];
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    NSView *child = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    child.autoresizingMask = NSViewWidthSizable;
    [parent addSubview:child];
    [NSNotificationCenter.defaultCenter addObserver:observer selector:@selector(changed:)
                                               name:NSViewFrameDidChangeNotification object:child];
    ASSERT_TRUE(child.postsFrameChangedNotifications);
    parent.frameSize = NSMakeSize(200, 100);
    ASSERT_EQ(observer->changes, 1);
    child.frame = child.frame;
    ASSERT_EQ(observer->changes, 1);
    child.frameOrigin = NSMakePoint(5, 5);
    ASSERT_EQ(observer->changes, 2);
    child.postsFrameChangedNotifications = NO;
    child.frameSize = NSMakeSize(10, 10);
    ASSERT_EQ(observer->changes, 2);

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *filled = [[NSView alloc] initWithFrame:NSZeroRect];
    filled.translatesAutoresizingMaskIntoConstraints = NO;
    [NSNotificationCenter.defaultCenter addObserver:observer selector:@selector(changed:)
                                               name:NSViewFrameDidChangeNotification object:filled];
    [window.contentView addSubview:filled];
    [filled.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor].active = YES;
    [filled.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor].active = YES;
    [filled.topAnchor constraintEqualToAnchor:window.contentView.topAnchor].active = YES;
    [filled.bottomAnchor constraintEqualToAnchor:window.contentView.bottomAnchor].active = YES;
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(200);
    ASSERT_TRUE(filled.frame.size.width > 0);
    ASSERT_TRUE(observer->changes > 2);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    [window close];
}

@interface CRFlippedDocument : NSView
@end
@implementation CRFlippedDocument
- (BOOL)isFlipped { return YES; }
@end

/* A view scrolls its scroll view, which tells where it is and that it moved */
static void test_scroll_point(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    scroll.hasHorizontalScroller = YES;
    NSView *document = [[CRFlippedDocument alloc] initWithFrame:NSMakeRect(0, 0, 500, 1000)];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = document;
    [document.widthAnchor constraintEqualToConstant:500].active = YES;
    [document.heightAnchor constraintEqualToConstant:1000].active = YES;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(200);
    CRFrameObserver *observer = [[CRFrameObserver alloc] init];
    scroll.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:observer selector:@selector(changed:)
                                               name:NSViewBoundsDidChangeNotification object:scroll.contentView];
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0.0, 0.5);
    [document scrollPoint:NSMakePoint(40, 300)];
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.x, 40.0, 0.5);
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 300.0, 0.5);
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.size.height, scroll.contentSize.height, 0.5);
    ASSERT_EQ(observer->changes, 1);
    [document scrollPoint:NSMakePoint(40, 5000)]; /* limited to the end */
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 1000.0 - scroll.contentSize.height, 0.5);
    ASSERT_EQ(observer->changes, 2);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    [window close];
}

void run_win32_container_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_scroll_point);
    RUN_TEST(test_frame_change_notification);
    RUN_TEST(test_menu_bar);
    RUN_TEST(test_menu_key_names);
    RUN_TEST(test_context_menu);
    RUN_TEST(test_toolbar);
    RUN_TEST(test_table_selection);
    RUN_TEST(test_outline_delegate_choices);
    RUN_TEST(test_table_cell_views);
    RUN_TEST(test_table_selection_colours);
    RUN_TEST(test_table_background_styles);
    RUN_TEST(test_scrolling);
    RUN_TEST(test_containers_picture);
    RUN_TEST(test_open_panel);
}

#endif /* _WIN32 */
