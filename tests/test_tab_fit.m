/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The panes of a settings window which has a list on the left and a tab view on the right: the headerless table of
 * a scroll view with a border starts at the corner of the content (no space above the first row, margins of 6 points
 * at the sides, as measured on macOS), and a tab view wide enough for its labels shows all of them, with no arrows to
 * scroll the tabs. Suite "tabsfit" (--suite=tabsfit); on Windows also the native tab control is looked at (the
 * up-down control which scrolls tabs, the places of the tabs) and, when CR_TEST_SHOTS names a folder, a picture of the
 * window is written there.
 */
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "win32/test_png.h"
#import "test_harness.h"
#include <commctrl.h>
#undef interface
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    for (int i = 0; i < 80; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

@interface TFRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation TFRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return 30;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"Plugin %d", (int)row];
}
@end

/* The plugin list of the settings: a table without header in a scroll view with a border */
static NSScrollView *plugin_list(TFRows *rows, NSUInteger border, NSTableView **table) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 20, 200, 300)];
    scroll.borderType = border;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    NSTableView *t = [[NSTableView alloc] initWithFrame:NSZeroRect];
    t.headerView = nil;
    t.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    t.usesAlternatingRowBackgroundColors = YES;
    t.rowHeight = 17;
    t.rowSizeStyle = NSTableViewRowSizeStyleCustom;
    t.intercellSpacing = NSMakeSize(3, 2);
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"PluginName"];
    column.width = 180;
    column.minWidth = 40;
    column.maxWidth = 1000;
    [t addTableColumn:column];
    t.dataSource = rows;
    t.delegate = rows;
    scroll.documentView = t;
    *table = t;
    return scroll;
}

static NSWindow *new_window(int width, int height) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

/* A table in a scroll view with any border has the margins of full width: the first row is at the corner of the
   content (measured on macOS with a bezel, a line and a groove border); without a border the inset margins stay */
static void test_headerless_table_in_bordered_scroll_starts_at_the_corner(void) {
    TFRows *rows = [[TFRows alloc] init];
    NSUInteger borders[] = { NSBezelBorder, NSLineBorder, NSGrooveBorder };
    for (int i = 0; i < 3; i++) {
        NSWindow *window = new_window(703, 349);
        NSTableView *table = nil;
        NSScrollView *scroll = plugin_list(rows, borders[i], &table);
        [window.contentView addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump();
        NSRect row = [table rectOfRow:0], cell = [table frameOfCellAtColumn:0 row:0];
        ASSERT_TRUE(row.origin.y == 0 && row.origin.x == 0);
        ASSERT_TRUE(cell.origin.x == 6 && cell.origin.y == 1 && cell.size.width == 180);
        ASSERT_TRUE([table rectOfRow:1].origin.y == 19);
        [window close];
    }
}

/* A page with a tab view has its places when it is laid out in no window, and a label has its size */
static void test_tab_view_is_laid_out_outside_a_window(void) {
    ASSERT_TRUE([NSTextField labelWithString:@"+12.00 dB"].intrinsicContentSize.width > 30);
    NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 520)];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSZeroRect];
    tabs.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:tabs];
    for (int i = 0; i < 2; i++) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:i ? @"b" : @"a"];
        item.label = i ? @"Second" : @"First";
        item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 520)];
        [tabs addTabViewItem:item];
    }
    [NSLayoutConstraint activateConstraints:@[
        [tabs.topAnchor constraintEqualToAnchor:page.topAnchor constant:20],
        [tabs.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:20],
        [tabs.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-20],
        [tabs.bottomAnchor constraintEqualToAnchor:page.bottomAnchor constant:-20],
    ]];
    [page layoutSubtreeIfNeeded];
    NSRect first = tabs.contentRect;
    page.frameSize = NSMakeSize(600, 400);
    [page layoutSubtreeIfNeeded];
    NSRect second = tabs.contentRect;
    NSWindow *window = new_window(600, 400);
    window.releasedWhenClosed = NO;
    window.contentView = page;
    [window makeKeyAndOrderFront:nil];
    pump();
    NSRect shown = tabs.contentRect;
    ASSERT_DOUBLE_EQ(second.size.width, shown.size.width, 1.0);
    ASSERT_DOUBLE_EQ(second.size.height, shown.size.height, 1.0);
    ASSERT_DOUBLE_EQ(first.size.width, shown.size.width - 80, 1.0);
    ASSERT_DOUBLE_EQ(first.size.height, shown.size.height + 120, 1.0);
    ASSERT_TRUE(shown.size.height < 345);
    [window close];
}

/* A window with a tab view gets as large as the page needs, not larger: the least size of the tab view is one of its
   frame, the constraints are about its alignment rect */
static void test_tab_view_is_no_larger_than_its_page_needs(void) {
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSView *needs = [[NSView alloc] initWithFrame:NSZeroRect];
    needs.translatesAutoresizingMaskIntoConstraints = NO;
    [inner addSubview:needs];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSZeroRect];
    tabs.translatesAutoresizingMaskIntoConstraints = NO;
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:@"a"];
    item.label = @"First";
    item.view = inner;
    [tabs addTabViewItem:item];
    NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    [page addSubview:tabs];
    [NSLayoutConstraint activateConstraints:@[
        [needs.widthAnchor constraintEqualToConstant:300],
        [needs.heightAnchor constraintEqualToConstant:200],
        [needs.topAnchor constraintEqualToAnchor:inner.topAnchor],
        [needs.leadingAnchor constraintEqualToAnchor:inner.leadingAnchor],
        [inner.trailingAnchor constraintGreaterThanOrEqualToAnchor:needs.trailingAnchor],
        [inner.bottomAnchor constraintGreaterThanOrEqualToAnchor:needs.bottomAnchor],
        [tabs.topAnchor constraintEqualToAnchor:page.topAnchor constant:20],
        [tabs.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:20],
        [tabs.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-20],
        [tabs.bottomAnchor constraintEqualToAnchor:page.bottomAnchor constant:-20],
    ]];
    NSWindow *window = new_window(200, 100);
    window.releasedWhenClosed = NO;
    window.contentView = page;
    [window makeKeyAndOrderFront:nil];
    pump();
    pump();
    ASSERT_DOUBLE_EQ(tabs.contentRect.size.width, 300, 1.0);
    ASSERT_DOUBLE_EQ(tabs.contentRect.size.height, 200, 1.0);
    [window close];
}

static void test_headerless_table_without_border_keeps_the_inset(void) {
    TFRows *rows = [[TFRows alloc] init];
    NSWindow *window = new_window(703, 349);
    NSTableView *table = nil;
    NSScrollView *scroll = plugin_list(rows, NSNoBorder, &table);
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE([table rectOfRow:0].origin.y == 10);
    ASSERT_TRUE([table frameOfCellAtColumn:0 row:0].origin.x == 16);
    /* the border is given after the table was shown: the margins follow */
    scroll.borderType = NSBezelBorder;
    pump();
    ASSERT_TRUE([table rectOfRow:0].origin.y == 0);
    ASSERT_TRUE([table frameOfCellAtColumn:0 row:0].origin.x == 6);
    [window close];
}

/* The tab view of the plugin settings: 455 points wide, three labels */
static NSTabView *plugin_tabs(void) {
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(228, 20, 455, 300)];
    for (NSString *label in @[ @"Configuration", @"Info", @"License" ]) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:label];
        item.label = label;
        item.view = [[NSView alloc] initWithFrame:NSZeroRect];
        [tabs addTabViewItem:item];
    }
    return tabs;
}

/* Every tab can be reached by the pointer somewhere along the row of tabs: none is left out of the picture */
static void test_all_tabs_of_a_455_wide_tab_view_are_in_reach(void) {
    NSWindow *window = new_window(703, 349);
    NSTabView *tabs = plugin_tabs();
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(tabs.minimumSize.width <= 455);
    NSMutableSet *found = [NSMutableSet set];
    NSTabViewItem *previous = nil;
    int changes = 0;
    for (int x = 0; x < 455; x++) {
        NSTabViewItem *item = [tabs tabViewItemAtPoint:NSMakePoint(x, 19)];
        if (item) [found addObject:item.label];
        if (item && item != previous) changes++;
        if (item) previous = item;
    }
    ASSERT_EQ(found.count, 3);
    ASSERT_EQ(changes, 3); /* in order, each in one stretch */
    NSTabViewItem *last = [tabs tabViewItemAtIndex:2];
    ASSERT_TRUE([tabs tabViewItemAtPoint:NSMakePoint(0, 19)] != last);
    [window close];
}

/* A page with a view at its top which is as wide as the page */
static NSTabViewItem *page_with(NSView *view, CGFloat margin) {
    NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 474, 264)];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:page.topAnchor],
        [view.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:margin],
        [view.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-margin],
        [view.bottomAnchor constraintLessThanOrEqualToAnchor:page.bottomAnchor constant:-20],
    ]];
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:@"page"];
    item.label = @"Page";
    item.view = page;
    return item;
}

static NSTabViewItem *page_of_height(CGFloat height) {
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
    return page_with(view, 0);
}

static NSTabViewItem *page_of_text(void) {
    return page_with([NSTextField wrappingLabelWithString:
        @"This table defines the mapping between the content types of network streams and the decoders. For example, "
        @"files can have the content type \"audio/x-mpeg\", and need to be decoded by the first decoder, or by the "
        @"second one, which knows some more formats."], 17);
}

/* A window of 520 x 334 with a tab view of these pages, 20 points from the edges */
static NSWindow *window_of_pages(NSArray<NSTabViewItem *> *pages, NSTabView **tabs) {
    /* (not resizable: GTK 3 lets no other window be lower than its content is at its least width) */
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 520, 334)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 334)];
    NSTabView *t = [[NSTabView alloc] initWithFrame:NSZeroRect];
    t.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:t];
    for (NSTabViewItem *item in pages) [t addTabViewItem:item];
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
        [t.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [t.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [t.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20],
    ]];
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump();
    pump();
    *tabs = t;
    return window;
}

/* Only the page which is shown makes a window larger; the window stays large when a smaller page follows (measured on
   macOS 27) */
static void test_a_page_makes_the_window_larger_when_it_is_shown(void) {
    NSTabView *tabs = nil;
    NSWindow *window = window_of_pages(@[ page_of_height(100), page_of_height(500) ], &tabs);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, 334, 1.0);
    [tabs selectTabViewItemAtIndex:1];
    pump();
    pump();
    CGFloat large = window.contentView.frame.size.height;
    ASSERT_TRUE(large >= 540);
    [tabs selectTabViewItemAtIndex:0];
    pump();
    pump();
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, large, 1.0);
    [window close];
}

/* A text which wraps is as high as it is at the width of the page, not at the least width it could have */
static void test_a_page_with_wrapping_text_keeps_the_window(void) {
    NSTabView *tabs = nil;
    NSWindow *window = window_of_pages(@[ page_of_height(100), page_of_text() ], &tabs);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, 334, 1.0);
    [tabs selectTabViewItemAtIndex:1];
    pump();
    pump();
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, 334, 1.0);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.width, 520, 1.0);
    [window close];
}

#ifdef _WIN32

static HWND hwnd_of(NSView *view) {
    return _cr_win32_view([view _peer])->hwnd;
}

/* A picture of the window's client area as a PNG in CR_TEST_SHOTS, for looking at */
static void shot(HWND top, const char *name) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder || !top) return;
    RECT client;
    GetClientRect(top, &client);
    int width = client.right, height = client.bottom;
    if (width <= 0 || height <= 0) return;
    BITMAPINFO info = { { sizeof(BITMAPINFOHEADER), width, -height, 1, 32, BI_RGB, 0, 0, 0, 0, 0 }, { { 0 } } };
    void *pixels = NULL;
    HDC memory = CreateCompatibleDC(NULL);
    HBITMAP bitmap = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &pixels, NULL, 0);
    if (!bitmap) return;
    HGDIOBJ old = SelectObject(memory, bitmap);
    HDC dc = GetDC(top);
    BitBlt(memory, 0, 0, width, height, dc, 0, 0, SRCCOPY);
    ReleaseDC(top, dc);
    GdiFlush();
    CGContextRef context = CGBitmapContextCreateARGB32((size_t)width, (size_t)height);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    size_t stride;
    unsigned char *out = _cr_image_pixels(image, &stride);
    for (int y = 0; y < height; y++) {
        uint32_t *row = (uint32_t *)(void *)(out + (size_t)y * stride);
        for (int x = 0; x < width; x++) row[x] = ((uint32_t *)pixels)[y * width + x] | 0xFF000000u;
    }
    NSData *data = png_data(image);
    CGImageRelease(image);
    NSString *path = [NSString stringWithFormat:@"%s/%s.png", folder, name];
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
}

/* The system's tab control shows its tabs in a row of its own width: none is cut and it has no arrows */
static void test_native_tab_control_has_no_arrows_and_holds_all_tabs(void) {
    NSWindow *window = new_window(703, 349);
    TFRows *rows = [[TFRows alloc] init];
    NSTableView *table = nil;
    NSScrollView *scroll = plugin_list(rows, NSBezelBorder, &table);
    NSTabView *tabs = plugin_tabs();
    [window.contentView addSubview:scroll];
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND control = hwnd_of(tabs);
    ASSERT_TRUE(IsWindowVisible(control));
    RECT client;
    GetClientRect(control, &client);
    int count = (int)SendMessageW(control, TCM_GETITEMCOUNT, 0, 0);
    ASSERT_EQ(count, 3);
    RECT first, last;
    SendMessageW(control, TCM_GETITEMRECT, 0, (LPARAM)&first);
    SendMessageW(control, TCM_GETITEMRECT, 2, (LPARAM)&last);
    HWND arrows = FindWindowExW(control, NULL, L"msctls_updown32", NULL);
    printf("  [tabsfit] dpi=%u control=%ldx%ld first=%ld..%ld last=%ld..%ld arrows=%p visible=%d\n",
           GetDpiForWindow(GetParent(control)), client.right, client.bottom, first.left, first.right, last.left,
           last.right, (void *)arrows, arrows ? IsWindowVisible(arrows) : 0);
    ASSERT_TRUE(first.left >= 0 && last.right <= client.right);
    ASSERT_TRUE(!arrows || !IsWindowVisible(arrows));
    /* the control is not wider than the frame the view has */
    RECT outer;
    GetWindowRect(control, &outer);
    ASSERT_TRUE(outer.right - outer.left <= (LONG)(455 * GetDpiForWindow(GetParent(control)) / 96.0 + 1));
    /* what the control leaves free to the right of the tabs shows the window behind it, not the control's own colour */
    {
        HWND top = GetParent(control);
        RECT where;
        GetWindowRect(control, &where);
        POINT p = { where.right - 20, (where.top + where.bottom) / 2 }, above = { where.right - 20, where.top - 3 };
        ScreenToClient(top, &p);
        ScreenToClient(top, &above);
        HDC dc = GetDC(top);
        COLORREF inside = GetPixel(dc, p.x, p.y), outside = GetPixel(dc, above.x, above.y);
        ReleaseDC(top, dc);
        printf("  [tabsfit] right of the tabs %06lx, behind %06lx\n", (unsigned long)inside, (unsigned long)outside);
        shot(top, "tabsfit-plugins");
        ASSERT_TRUE(inside == outside);
    }
    [window close];
}

#endif

void run_tabsfit_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_headerless_table_in_bordered_scroll_starts_at_the_corner);
    RUN_TEST(test_headerless_table_without_border_keeps_the_inset);
    RUN_TEST(test_tab_view_is_laid_out_outside_a_window);
    RUN_TEST(test_tab_view_is_no_larger_than_its_page_needs);
    RUN_TEST(test_all_tabs_of_a_455_wide_tab_view_are_in_reach);
    RUN_TEST(test_a_page_makes_the_window_larger_when_it_is_shown);
    RUN_TEST(test_a_page_with_wrapping_text_keeps_the_window);
#ifdef _WIN32
    RUN_TEST(test_native_tab_control_has_no_arrows_and_holds_all_tabs);
#endif
}
