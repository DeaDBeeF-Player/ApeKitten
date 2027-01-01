/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Tab views and text views of the Win32 backend, operated with messages posted to their native controls. Nothing here
 * copies to the clipboard.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#include <commctrl.h>
#include <richedit.h>
#undef interface

#include "win32/quiet_pump.h"

static void pump(void) {
    cr_test_pump_until_quiet(50);
}

static NSWindow *new_window(int width, int height) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

static HWND hwnd_of(NSView *view) {
    return _cr_win32_view([view _peer])->hwnd;
}

/* Keys as typed: the message loop makes the characters */
static void key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

/* --- Tab view --- */

@interface CRTabRecorder : NSObject <NSTabViewDelegate> {
@public
    NSMutableString *log;
    BOOL veto;
}
@end

@implementation CRTabRecorder
- (BOOL)tabView:(NSTabView *)tabView shouldSelectTabViewItem:(NSTabViewItem *)item {
    [log appendString:[NSString stringWithFormat:@"should %@;", item.label]];
    return !veto;
}
- (void)tabView:(NSTabView *)tabView willSelectTabViewItem:(NSTabViewItem *)item {
    [log appendString:[NSString stringWithFormat:@"will %@;", item.label]];
}
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item {
    [log appendString:[NSString stringWithFormat:@"did %@;", item.label]];
}
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabView {
    [log appendString:[NSString stringWithFormat:@"count %d;", (int)tabView.numberOfTabViewItems]];
}
@end

static NSTabViewItem *tab_item(NSString *label) {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:label];
    item.label = label;
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    return item;
}

#define ASSERT_LOG(recorder, expected) do { \
    ASSERT_STR_EQ((recorder)->log.UTF8String, expected); \
    [(recorder)->log setString:@""]; \
} while (0)

static void test_tab_delegate_and_selection(void) {
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    CRTabRecorder *d = [[CRTabRecorder alloc] init];
    d->log = [NSMutableString string];
    tabs.delegate = d;
    ASSERT_TRUE(tabs.selectedTabViewItem == nil);
    NSTabViewItem *a = tab_item(@"A"), *b = tab_item(@"B"), *c = tab_item(@"C");
    [tabs addTabViewItem:a];
    ASSERT_LOG(d, "should A;will A;did A;count 1;");
    [tabs addTabViewItem:b];
    [tabs addTabViewItem:c];
    ASSERT_LOG(d, "count 2;count 3;");
    ASSERT_TRUE(a.tabView == tabs && tabs.selectedTabViewItem == a);
    [tabs selectTabViewItem:b];
    ASSERT_LOG(d, "should B;will B;did B;");
    [tabs selectTabViewItem:b];
    ASSERT_LOG(d, "");
    d->veto = YES;
    [tabs selectTabViewItemAtIndex:2];
    ASSERT_LOG(d, "should C;");
    ASSERT_TRUE(tabs.selectedTabViewItem == b);
    d->veto = NO;
    /* the one before takes the selection of a removed item, the one after the first */
    [tabs removeTabViewItem:b];
    ASSERT_LOG(d, "should A;will A;did A;count 2;");
    ASSERT_TRUE(tabs.selectedTabViewItem == a && b.tabView == nil && b.view.superview == nil);
    [tabs removeTabViewItem:a];
    ASSERT_LOG(d, "should C;will C;did C;count 1;");
    [tabs insertTabViewItem:a atIndex:0];
    ASSERT_LOG(d, "count 2;");
    ASSERT_TRUE(tabs.selectedTabViewItem == c);
    ASSERT_EQ([tabs indexOfTabViewItem:c], 1);
    ASSERT_EQ([tabs indexOfTabViewItemWithIdentifier:@"A"], 0);
    tabs.tabViewItems = @[];
    ASSERT_TRUE(tabs.selectedTabViewItem == nil && c.view.superview == nil);
    ASSERT_EQ(SendMessageW(hwnd_of(tabs), TCM_GETITEMCOUNT, 0, 0), 0);
}

static void test_tab_pages_and_geometry(void) {
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(20, 20, 400, 300)];
    NSTabViewItem *a = tab_item(@"General"), *b = tab_item(@"Other & more");
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    /* as measured on macOS */
    NSEdgeInsets insets = tabs.alignmentRectInsets;
    ASSERT_TRUE(insets.top == 6 && insets.left == 7 && insets.bottom == 10 && insets.right == 7);
    ASSERT_TRUE(NSEqualRects(tabs.contentRect, NSMakeRect(10, 33, 380, 254)));
    ASSERT_TRUE(NSEqualRects(a.view.frame, NSMakeRect(10, 33, 380, 254)));
    NSRect inTabs = [a.view convertRect:a.view.bounds toView:tabs];
    ASSERT_TRUE(NSEqualRects(inTabs, NSMakeRect(10, 33, 380, 254)));
    ASSERT_TRUE(a.view.superview == tabs && a.view.window == window);
    ASSERT_TRUE(b.view.superview == nil && b.view.window == nil);
    ASSERT_EQ(tabs.subviews.count, 1);
    ASSERT_TRUE(IsWindowVisible(hwnd_of(tabs)));
    ASSERT_EQ(SendMessageW(hwnd_of(tabs), TCM_GETITEMCOUNT, 0, 0), 2);
    b.label = @"Second";
    WCHAR text[32];
    TCITEMW item = { 0 };
    item.mask = TCIF_TEXT;
    item.pszText = text;
    item.cchTextMax = 32;
    ASSERT_TRUE(SendMessageW(hwnd_of(tabs), TCM_GETITEMW, 1, (LPARAM)&item));
    ASSERT_TRUE(wcscmp(item.pszText, L"Second") == 0);

    tabs.tabPosition = NSTabPositionNone;
    tabs.tabViewBorderType = NSTabViewBorderTypeNone;
    pump();
    ASSERT_EQ(tabs.tabViewType, NSNoTabsNoBorder);
    ASSERT_TRUE(!IsWindowVisible(hwnd_of(tabs)));
    ASSERT_TRUE(NSEqualRects(a.view.frame, NSMakeRect(0, 0, 400, 300)));
    [window close];
}

static void test_tab_user_picks(void) {
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(20, 20, 400, 300)];
    CRTabRecorder *d = [[CRTabRecorder alloc] init];
    d->log = [NSMutableString string];
    NSTabViewItem *a = tab_item(@"First"), *b = tab_item(@"Second");
    NSButton *inPage = [NSButton buttonWithTitle:@"In page" target:nil action:NULL];
    inPage.frame = NSMakeRect(10, 10, 100, 32);
    [b.view addSubview:inPage];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    tabs.delegate = d;
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND control = hwnd_of(tabs);
    RECT second;
    ASSERT_TRUE(SendMessageW(control, TCM_GETITEMRECT, 1, (LPARAM)&second));
    LPARAM at = MAKELPARAM((second.left + second.right) / 2, (second.top + second.bottom) / 2);
    PostMessageW(control, WM_LBUTTONDOWN, MK_LBUTTON, at);
    PostMessageW(control, WM_LBUTTONUP, 0, at);
    pump();
    ASSERT_LOG(d, "should Second;will Second;did Second;");
    ASSERT_TRUE(tabs.selectedTabViewItem == b && inPage.window == window);
    ASSERT_TRUE(IsWindowVisible(hwnd_of(inPage)));
    d->veto = YES;
    key(control, VK_LEFT);
    ASSERT_LOG(d, "should First;");
    ASSERT_TRUE(tabs.selectedTabViewItem == b);
    ASSERT_EQ(SendMessageW(control, TCM_GETCURSEL, 0, 0), 1);
    d->veto = NO;
    key(control, VK_LEFT);
    ASSERT_LOG(d, "should First;will First;did First;");
    ASSERT_TRUE(!IsWindowVisible(hwnd_of(inPage)) && inPage.window == nil);
    [window close];
}

static void test_tab_size_follows_page(void) {
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSZeroRect];
    NSTabViewItem *a = tab_item(@"A"), *b = tab_item(@"B");
    NSView *wide = [[NSView alloc] initWithFrame:NSZeroRect];
    wide.translatesAutoresizingMaskIntoConstraints = NO;
    [b.view addSubview:wide];
    [NSLayoutConstraint activateConstraints:@[
        [wide.widthAnchor constraintEqualToConstant:600],
        [wide.heightAnchor constraintEqualToConstant:100],
        [wide.leadingAnchor constraintEqualToAnchor:b.view.leadingAnchor],
        [wide.trailingAnchor constraintEqualToAnchor:b.view.trailingAnchor],
        [wide.topAnchor constraintEqualToAnchor:b.view.topAnchor],
        [wide.bottomAnchor constraintEqualToAnchor:b.view.bottomAnchor],
    ]];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    ASSERT_TRUE(tabs.minimumSize.width < 200);
    [tabs selectTabViewItem:b];
    ASSERT_EQ(tabs.minimumSize.width, 620);
    ASSERT_EQ(tabs.minimumSize.height, 146);
}

/* --- Text view --- */

static NSDictionary *attributes_of(CGFloat size, BOOL bold, NSColor *color) {
    return @{
        NSFontAttributeName : bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
        NSForegroundColorAttributeName : color,
    };
}

static CHARFORMATW format_at(HWND hwnd, LONG cp) {
    CHARRANGE old, one = { cp, cp + 1 };
    SendMessageW(hwnd, EM_EXGETSEL, 0, (LPARAM)&old);
    SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&one);
    CHARFORMATW f;
    memset(&f, 0, sizeof(f));
    f.cbSize = sizeof(f);
    SendMessageW(hwnd, EM_GETCHARFORMAT, SCF_SELECTION, (LPARAM)&f);
    SendMessageW(hwnd, EM_EXSETSEL, 0, (LPARAM)&old);
    return f;
}

static NSAttributedString *attributed(NSString *string, NSDictionary *attributes) {
    return [[NSAttributedString alloc] initWithString:string attributes:attributes];
}

static void test_text_strings_and_attributes(void) {
    NSScrollView *scroll = [NSTextView scrollableTextView];
    NSTextView *view = scroll.documentView;
    ASSERT_STR_EQ(view.string.UTF8String, "");
    ASSERT_TRUE(view.editable && view.selectable && view.font.pointSize == 12);
    /* the program's line breaks stay */
    view.string = @"one\r\ntwo";
    ASSERT_STR_EQ(view.string.UTF8String, "one\r\ntwo");
    ASSERT_EQ(view.selectedRange.location, 8);
    ASSERT_STR_EQ(view.textStorage.string.UTF8String, "one\r\ntwo");

    NSColor *red = [NSColor colorWithRed:1 green:0 blue:0 alpha:1];
    NSColor *blue = [NSColor colorWithRed:0 green:0 blue:1 alpha:1];
    view.textStorage.attributedString = attributed(@"", attributes_of(12, NO, red));
    [view.textStorage appendAttributedString:attributed(@"Head\n", attributes_of(16, YES, red))];
    [view.textStorage appendAttributedString:attributed(@"body", attributes_of(12, NO, blue))];
    ASSERT_STR_EQ(view.string.UTF8String, "Head\nbody");
    NSRange range;
    NSFont *font = [view.textStorage attributesAtIndex:6 effectiveRange:&range][NSFontAttributeName];
    ASSERT_TRUE(font.pointSize == 12 && range.location == 5 && range.length == 4);
    HWND hwnd = hwnd_of(view);
    CHARFORMATW head = format_at(hwnd, 0), body = format_at(hwnd, 6);
    ASSERT_EQ(head.yHeight, 240);
    ASSERT_TRUE((head.dwEffects & CFE_BOLD) && head.crTextColor == RGB(255, 0, 0));
    ASSERT_EQ(body.yHeight, 180);
    ASSERT_TRUE(!(body.dwEffects & CFE_BOLD) && body.crTextColor == RGB(0, 0, 255));

    /* a colour set later is that of all the text, and the rest stays */
    view.textColor = blue;
    ASSERT_EQ(format_at(hwnd, 0).crTextColor, RGB(0, 0, 255));
    ASSERT_EQ(format_at(hwnd, 0).yHeight, 240);

    /* a centred paragraph */
    NSMutableParagraphStyle *centred = [[NSMutableParagraphStyle alloc] init];
    centred.alignment = NSTextAlignmentCenter;
    NSMutableAttributedString *lyrics = [[NSMutableAttributedString alloc] initWithString:@""];
    [lyrics appendAttributedString:attributed(@"Title\n", @{
        NSFontAttributeName : [NSFont boldSystemFontOfSize:16], NSParagraphStyleAttributeName : centred
    })];
    [lyrics appendAttributedString:attributed(@"line", @{ NSParagraphStyleAttributeName : centred })];
    [view.textStorage setAttributedString:lyrics];
    view.selectedRange = NSMakeRange(8, 0);
    PARAFORMAT2 paragraph;
    memset(&paragraph, 0, sizeof(paragraph));
    paragraph.cbSize = sizeof(paragraph);
    SendMessageW(hwnd, EM_GETPARAFORMAT, 0, (LPARAM)&paragraph);
    ASSERT_EQ(paragraph.wAlignment, PFA_CENTER);
    ASSERT_STR_EQ(view.textStorage.string.UTF8String, "Title\nline");
}

static void test_text_selection_indexes(void) {
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    /* the NSString indexes are UTF-16 units (the emoji is two); the control counts a CR LF as one */
    view.string = @"\u00e9\r\n\U0001F3B5x";
    view.selectedRange = NSMakeRange(5, 1);
    CHARRANGE selection;
    SendMessageW(hwnd_of(view), EM_EXGETSEL, 0, (LPARAM)&selection);
    ASSERT_EQ(selection.cpMin, 4);
    ASSERT_EQ(selection.cpMax, 5);
    ASSERT_EQ(view.selectedRange.location, 5);
    ASSERT_EQ(view.selectedRange.length, 1);
    /* a selection stays where it is when text comes, an insertion point at the end moves along */
    [view.textStorage appendAttributedString:attributed(@"yz", nil)];
    ASSERT_EQ(view.selectedRange.location, 5);
    ASSERT_EQ(view.selectedRange.length, 1);
    view.selectedRange = NSMakeRange(view.string.length, 0);
    [view.textStorage appendAttributedString:attributed(@"!", nil)];
    ASSERT_EQ(view.selectedRange.location, view.string.length);
}

static BOOL at_end(NSScrollView *scroll) {
    NSRect visible = scroll.contentView.documentVisibleRect;
    NSTextView *view = scroll.documentView;
    return visible.origin.y + visible.size.height >= view.frame.size.height;
}

static void test_text_scrolls_as_a_log(void) {
    NSWindow *window = new_window(400, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 400, 200);
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [window.contentView addSubview:scroll];
    /* before there is a size: kept for later */
    for (int i = 0; i < 100; i++) {
        [view.textStorage appendAttributedString:attributed([NSString stringWithFormat:@"line %d\n", i], nil)];
    }
    [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
    [window makeKeyAndOrderFront:nil];
    pump();
    NSRect visible = scroll.contentView.documentVisibleRect;
    ASSERT_TRUE(view.frame.size.height > 1000);
    ASSERT_TRUE(visible.size.height > 150 && visible.size.height <= 200);
    ASSERT_TRUE(at_end(scroll));
    CGFloat before = view.frame.size.height;
    [view.textStorage appendAttributedString:attributed(@"a\nb\nc\nd\ne\nf\n", nil)];
    ASSERT_TRUE(view.frame.size.height > before);
    /* the program follows the end */
    ASSERT_TRUE(!at_end(scroll));
    [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
    pump();
    ASSERT_TRUE(at_end(scroll));
    [view scrollRangeToVisible:NSMakeRange(0, 0)];
    ASSERT_DOUBLE_EQ(scroll.contentView.documentVisibleRect.origin.y, 0, 1);
    [view.textStorage appendAttributedString:attributed(@"more\n", nil)];
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0, 1);
    ASSERT_TRUE(!at_end(scroll));
    /* the wheel over the control */
    HWND hwnd = hwnd_of(view);
    RECT r;
    GetWindowRect(hwnd, &r);
    PostMessageW(hwnd, WM_MOUSEWHEEL, MAKEWPARAM(0, -WHEEL_DELTA), MAKELPARAM(r.left + 20, r.top + 20));
    /* (the control scrolls smoothly, by timers of its own which pump() does not wait for: up to two seconds) */
    for (int i = 0; i < 100 && scroll.contentView.documentVisibleRect.origin.y <= 0; i++) _CRPlatformPumpMainLoop(20);
    ASSERT_TRUE(scroll.contentView.documentVisibleRect.origin.y > 0);
    [view.textStorage setAttributedString:attributed(@"", nil)];
    ASSERT_TRUE(at_end(scroll));
    ASSERT_DOUBLE_EQ(view.frame.size.height, scroll.contentView.documentVisibleRect.size.height, 0.5);
    [window close];
}

/* How many pixels are left to scroll, up to a line; asks the control itself, not the view */
static int hidden_below(NSTextView *view) {
    HWND hwnd = hwnd_of(view);
    POINTL before = { 0, 0 }, now = { 0, 0 };
    POINT place = { 0, 0 };
    SendMessageW(hwnd, EM_GETSCROLLPOS, 0, (LPARAM)&place);
    SendMessageW(hwnd, EM_POSFROMCHAR, (WPARAM)&before, 0);
    SendMessageW(hwnd, EM_LINESCROLL, 0, 1);
    SendMessageW(hwnd, EM_POSFROMCHAR, (WPARAM)&now, 0);
    SendMessageW(hwnd, EM_SETSCROLLPOS, 0, (LPARAM)&place);
    return (int)(before.y - now.y);
}

/* As a log window does: it goes on to the end after new lines when the end showed before them. The most pixels which
   were hidden after a line. */
static int follow_as_a_log(NSScrollView *scroll, NSFont *font) {
    NSTextView *view = scroll.documentView;
    NSDictionary *attributes = @{ NSFontAttributeName : font };
    int hidden = 0;
    for (int i = 0; i < 6; i++) {
        BOOL follow = at_end(scroll);
        NSString *line = i == 3 ? @"two\nlines\n" : [NSString stringWithFormat:@"new line %d\n", i];
        [view.textStorage appendAttributedString:attributed(line, attributes)];
        if (follow) [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
        pump();
        int now = hidden_below(view);
        if (now > hidden) hidden = now;
    }
    return hidden;
}

/* A control which stops before the end when it is told to go there */
static LRESULT CALLBACK stops_short(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR idOfSubclass,
                                    DWORD_PTR data) {
    (void)idOfSubclass;
    LRESULT result = DefSubclassProc(hwnd, message, wparam, lparam);
    if (message == WM_VSCROLL && LOWORD(wparam) == SB_BOTTOM) DefSubclassProc(hwnd, EM_LINESCROLL, 0, -(LPARAM)data);
    return result;
}

static void test_a_log_follows_its_end_at_any_size(void) {
    const CGFloat heights[] = { 200, 207, 213.4, 150.7 };
    const CGFloat sizes[] = { 12, 13, 15.5 };
    for (int short_by = 0; short_by < 3; short_by++) {
        for (size_t h = 0; h < sizeof(heights) / sizeof(*heights); h++) {
            for (size_t s = 0; s < sizeof(sizes) / sizeof(*sizes); s++) {
                NSFont *font = [NSFont monospacedSystemFontOfSize:sizes[s] weight:NSFontWeightRegular];
                NSWindow *window = new_window(400, 260);
                NSScrollView *scroll = [NSTextView scrollableTextView];
                scroll.frame = NSMakeRect(0, 0, 400, heights[h]);
                NSTextView *view = scroll.documentView;
                view.editable = NO;
                [window.contentView addSubview:scroll];
                [window makeKeyAndOrderFront:nil];
                pump();
                if (short_by) SetWindowSubclass(hwnd_of(view), stops_short, 77, (DWORD_PTR)short_by);
                for (int i = 0; i < 40; i++) {
                    [view.textStorage appendAttributedString:attributed([NSString stringWithFormat:@"line %d\n", i],
                                                                        @{ NSFontAttributeName : font })];
                }
                [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
                pump();
                int first = hidden_below(view), hidden = follow_as_a_log(scroll, font);
                int point = (int)ceil(GetDpiForWindow(hwnd_of(view)) / 96.0);
                if (first > point || hidden > point) {
                    fprintf(stderr, "  height %g, font %g, stops %d lines short: hidden %d, later %d\n",
                            (double)heights[h], (double)sizes[s], short_by, first, hidden);
                }
                if (short_by) RemoveWindowSubclass(hwnd_of(view), stops_short, 77);
                [window close];
                pump();
                ASSERT_TRUE(first <= point);
                ASSERT_TRUE(hidden <= point);
            }
        }
    }
}

/* Where the text has gone, in pixels: 0 at the top */
static LONG scrolled_by(HWND hwnd) {
    POINTL start = { 0, 0 };
    SendMessageW(hwnd, EM_POSFROMCHAR, (WPARAM)&start, 0);
    return -start.y;
}

static LONG line_top(HWND hwnd, int line) {
    POINTL p = { 0, 0 };
    SendMessageW(hwnd, EM_POSFROMCHAR, (WPARAM)&p, SendMessageW(hwnd, EM_LINEINDEX, (WPARAM)line, 0));
    return p.y;
}

/* A control which scrolls down by whole lines only, so that a line always begins at its top, and refuses the last line
   when only a part of it is left to scroll */
static LRESULT CALLBACK keeps_whole_lines(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR idOfSubclass,
                                          DWORD_PTR data) {
    (void)idOfSubclass;
    (void)data;
    LRESULT result = DefSubclassProc(hwnd, message, wparam, lparam);
    if ((message == WM_VSCROLL && LOWORD(wparam) == SB_BOTTOM) || (message == EM_LINESCROLL && lparam > 0)) {
        LONG pitch = line_top(hwnd, 1) - line_top(hwnd, 0), cut = scrolled_by(hwnd) % pitch;
        POINT at = { 0, 0 };
        DefSubclassProc(hwnd, EM_GETSCROLLPOS, 0, (LPARAM)&at);
        at.y -= cut;
        DefSubclassProc(hwnd, EM_SETSCROLLPOS, 0, (LPARAM)&at);
    }
    return result;
}

static void test_a_log_follows_its_end_past_a_part_of_a_line(void) {
    for (int extra = 0; extra < 16; extra += 3) {
        NSFont *font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
        NSDictionary *attributes = @{ NSFontAttributeName : font };
        NSWindow *window = new_window(480, 270);
        NSScrollView *scroll = [NSTextView scrollableTextView];
        scroll.frame = NSMakeRect(0, 0, 480, 224 + extra);
        NSTextView *view = scroll.documentView;
        view.editable = NO;
        [window.contentView addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump();
        HWND hwnd = hwnd_of(view);
        for (int i = 0; i < 60; i++) {
            [view.textStorage appendAttributedString:attributed([NSString stringWithFormat:@"line %d\n", i], attributes)];
        }
        [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
        pump();
        BOOL atStart = at_end(scroll);
        SetWindowSubclass(hwnd, keeps_whole_lines, 78, 0);
        int missed = 0;
        LONG hidden = 0, pitch = line_top(hwnd, 1) - line_top(hwnd, 0);
        for (int i = 0; i < 4; i++) {
            BOOL follow = at_end(scroll);
            if (!follow) missed++;
            [view.textStorage appendAttributedString:attributed(@"a message which is so long that it is wrapped, and which "
                                                                @"takes two lines of the log window\n", attributes)];
            if (follow) [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
            pump();
            RECT client;
            GetClientRect(hwnd, &client);
            LONG below = line_top(hwnd, (int)SendMessageW(hwnd, EM_GETLINECOUNT, 0, 0) - 1) + pitch - client.bottom;
            if (below > hidden) hidden = below;
        }
        if (missed || hidden > pitch / 4) {
            fprintf(stderr, "  height %d: did not follow %d times, %ld pixels hidden\n", 224 + extra, missed, hidden);
        }
        RemoveWindowSubclass(hwnd, keeps_whole_lines, 78);
        [window close];
        pump();
        ASSERT_TRUE(atStart);
        ASSERT_EQ(missed, 0);
        ASSERT_TRUE(hidden <= pitch / 4);
    }
}

/* Text at the end does not move what the user looks at, also when the first line is cut */
static void test_text_append_keeps_the_place_to_the_pixel(void) {
    NSFont *font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    NSDictionary *attributes = @{ NSFontAttributeName : font };
    NSWindow *window = new_window(480, 270);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 480, 225);
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    for (int i = 0; i < 60; i++) {
        [view.textStorage appendAttributedString:attributed([NSString stringWithFormat:@"line %d\n", i], attributes)];
    }
    pump();
    HWND hwnd = hwnd_of(view);
    for (int cut = 0; cut < 16; cut += 5) {
        POINT at = { 0, 20 * (line_top(hwnd, 1) - line_top(hwnd, 0)) + cut };
        SendMessageW(hwnd, EM_SETSCROLLPOS, 0, (LPARAM)&at);
        LONG before = scrolled_by(hwnd);
        ASSERT_EQ(before, at.y);
        [view.textStorage appendAttributedString:attributed(@"more\nand more\n", attributes)];
        ASSERT_EQ(scrolled_by(hwnd), before);
        pump();
        ASSERT_EQ(scrolled_by(hwnd), before);
    }
    [window close];
}

@interface NSTextView (CRTestValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

@interface CRReturnTarget : NSObject {
@public
    int pressed;
}
@end
@implementation CRReturnTarget
- (void)press:(id)sender { pressed++; }
@end

static void test_text_typing_and_menu(void) {
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 50, 300, 150);
    NSTextView *view = scroll.documentView;
    CRReturnTarget *target = [[CRReturnTarget alloc] init];
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(press:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(0, 0, 80, 32);
    [window.contentView addSubview:scroll];
    [window.contentView addSubview:ok];
    [window makeKeyAndOrderFront:nil];
    view.string = @"a\r\nb";
    ASSERT_TRUE([window makeFirstResponder:view]);
    pump();
    HWND hwnd = hwnd_of(view);
    ASSERT_TRUE(GetFocus() == hwnd);
    NSMenuItem *undo = [[NSMenuItem alloc] initWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@""];
    ASSERT_TRUE(![view validateMenuItem:undo]);
    view.allowsUndo = YES;
    NSMutableAttributedString *storage = view.textStorage;
    PostMessageW(hwnd, WM_CHAR, 'c', 0);
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "a\r\nbc");
    ASSERT_STR_EQ(view.textStorage.string.UTF8String, "a\r\nbc");
    ASSERT_TRUE(view.textStorage == storage);
    key(hwnd, VK_RETURN);
    key(hwnd, VK_TAB);
    ASSERT_EQ(target->pressed, 0);
    ASSERT_STR_EQ(view.string.UTF8String, "a\r\nbc\r\n\t");
    ASSERT_TRUE(GetFocus() == hwnd);
    key(hwnd, VK_ESCAPE);
    ASSERT_TRUE(IsWindow(hwnd) && window.isVisible);
    ASSERT_TRUE([view validateMenuItem:undo]);
    [view performSelector:@selector(undo:) withObject:nil];
    ASSERT_TRUE(view.string.length < 8);

    NSMenuItem *all = [[NSMenuItem alloc] initWithTitle:@"All" action:@selector(selectAll:) keyEquivalent:@""];
    NSMenuItem *cut = [[NSMenuItem alloc] initWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@""];
    view.string = @"xyz";
    ASSERT_TRUE([view validateMenuItem:all] && ![view validateMenuItem:cut]);
    [view selectAll:nil];
    ASSERT_EQ(view.selectedRange.length, 3);
    ASSERT_TRUE([view validateMenuItem:cut]);
    [view delete:nil];
    ASSERT_STR_EQ(view.string.UTF8String, "");

    /* read only: the text stays, Tab leaves */
    view.string = @"fixed";
    view.editable = NO;
    ASSERT_TRUE(view.selectable);
    ASSERT_TRUE(![view validateMenuItem:cut]);
    PostMessageW(hwnd, WM_CHAR, 'c', 0);
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "fixed");
    key(hwnd, VK_TAB);
    ASSERT_TRUE(GetFocus() != hwnd);
    [window close];
}

/* --- Plain key items of a menu and text inputs --- */

@interface CRPlainKeyTarget : NSObject {
@public
    int performed;
}
- (void)perform:(id)sender;
@end

@implementation CRPlainKeyTarget
- (void)perform:(id)sender { (void)sender; performed++; }
@end

/* A view which can have the focus and takes no text */
@interface CRPlainFocusView : NSView
@end

@implementation CRPlainFocusView
- (BOOL)acceptsFirstResponder { return YES; }
@end

static void hold_key(int virtualKey) {
    BYTE state[256] = { 0 };
    if (virtualKey) state[virtualKey] = 0x80;
    SetKeyboardState(state);
}

/* A player's menu has z x c v b n and Delete with no modifier, and Command+K (Control here): typing in a text field or
   a text view reaches the field and runs no item, Control+K runs its item in the field too. With a first responder
   which takes no text, the plain keys run the items. */
static void test_plain_key_items_stay_out_of_text_inputs(void) {
    CRPlainKeyTarget *target = [[CRPlainKeyTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"Playback" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Playback"];
    for (NSString *letter in @[ @"z", @"x", @"c", @"v", @"b", @"n", @"\b" ]) {
        NSMenuItem *item = [menu addItemWithTitle:letter action:@selector(perform:) keyEquivalent:letter];
        item.keyEquivalentModifierMask = 0;
        item.target = target;
    }
    NSMenuItem *command = [menu addItemWithTitle:@"K" action:@selector(perform:) keyEquivalent:@"k"];
    command.keyEquivalentModifierMask = NSEventModifierFlagControl;
    command.target = target;
    top.submenu = menu;
    [main addItem:top];
    NSMenu *saved = NSApp.mainMenu;
    NSApp.mainMenu = main;

    NSWindow *window = new_window(300, 300);
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(10, 250, 200, 24);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(10, 100, 200, 100);
    NSTextView *text = scroll.documentView;
    CRPlainFocusView *plain = [[CRPlainFocusView alloc] initWithFrame:NSMakeRect(10, 10, 100, 50)];
    [window.contentView addSubview:field];
    [window.contentView addSubview:scroll];
    [window.contentView addSubview:plain];
    [window makeKeyAndOrderFront:nil];
    pump();

    static const int letters[] = { 'Z', 'X', 'C', 'V', 'B', 'N' };
    NSArray<NSView *> *inputs = @[ field, text ];
    for (NSView *input in inputs) {
        ASSERT_TRUE([window makeFirstResponder:input]);
        pump();
        HWND hwnd = hwnd_of(input);
        ASSERT_TRUE(GetFocus() == hwnd);
        hold_key(0);
        for (size_t i = 0; i < sizeof(letters) / sizeof(letters[0]); i++) key(hwnd, letters[i]);
        ASSERT_EQ(target->performed, 0);
        NSString *typed = [input isKindOfClass:[NSTextView class]] ? ((NSTextView *)input).string
                                                                  : ((NSTextField *)input).stringValue;
        ASSERT_STR_EQ(typed.UTF8String, "zxcvbn");
        /* Delete at the end of the text does nothing, no item runs for it either */
        key(hwnd, VK_DELETE);
        key(hwnd, VK_BACK);
        ASSERT_EQ(target->performed, 0);
        /* Control+K is no editing key of the field */
        hold_key(VK_CONTROL);
        key(hwnd, 'K');
        hold_key(0);
        ASSERT_EQ(target->performed, 1);
        target->performed = 0;
    }

    /* the first responder takes no text: the items run for the plain keys */
    ASSERT_TRUE([window makeFirstResponder:plain]);
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    hold_key(0);
    for (size_t i = 0; i < sizeof(letters) / sizeof(letters[0]); i++) key(hwnd, letters[i]);
    ASSERT_EQ(target->performed, 6);
    key(hwnd, VK_BACK);
    ASSERT_EQ(target->performed, 7);
    key(hwnd, VK_DELETE);
    ASSERT_EQ(target->performed, 8);

    NSApp.mainMenu = saved;
    [window close];
}

/* Control+Z undoes the typing of a text view, Control+Shift+Z and Control+Y redo it, as AppKit's Command+Z and
   Command+Shift+Z do */
static void test_text_undo_and_redo_keys(void) {
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    view.allowsUndo = YES;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    view.string = @"a";
    ASSERT_TRUE([window makeFirstResponder:view]);
    view.selectedRange = NSMakeRange(1, 0);
    pump();
    HWND hwnd = hwnd_of(view);
    PostMessageW(hwnd, WM_CHAR, 'b', 0);
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "ab");
    hold_key(VK_CONTROL);
    key(hwnd, 'Z');
    ASSERT_STR_EQ(view.string.UTF8String, "a");
    BYTE state[256] = { 0 };
    state[VK_CONTROL] = state[VK_SHIFT] = 0x80;
    SetKeyboardState(state);
    key(hwnd, 'Z');
    ASSERT_STR_EQ(view.string.UTF8String, "ab");
    hold_key(VK_CONTROL);
    key(hwnd, 'Z');
    ASSERT_STR_EQ(view.string.UTF8String, "a");
    key(hwnd, 'Y');
    ASSERT_STR_EQ(view.string.UTF8String, "ab");
    hold_key(0);
    [window close];
}

static void test_text_find(void) {
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    view.usesFindPanel = YES;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    view.string = @"one two One two";
    pump();
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Find"
                                                  action:@selector(performFindPanelAction:)
                                           keyEquivalent:@""];
    view.selectedRange = NSMakeRange(0, 3);
    item.tag = 7; /* use the selection */
    [view performFindPanelAction:item];
    item.tag = 2;
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 8);
    [view performFindPanelAction:item]; /* wraps around */
    ASSERT_EQ(view.selectedRange.location, 0);
    item.tag = 3;
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 8);
    item.tag = 1;
    [view performFindPanelAction:item];
    pump();
    HWND dialog = GetActiveWindow();
    ASSERT_TRUE(dialog && GetWindow(dialog, GW_OWNER) == GetAncestor(hwnd_of(view), GA_ROOT));
    view.selectedRange = NSMakeRange(0, 0);
    PostMessageW(dialog, WM_COMMAND, IDOK, 0); /* Find Next */
    pump();
    ASSERT_EQ(view.selectedRange.location, 0);
    ASSERT_EQ(view.selectedRange.length, 3);
    PostMessageW(dialog, WM_COMMAND, IDCANCEL, 0);
    pump();
    ASSERT_TRUE(!IsWindow(dialog));
    [window close];
}

static void test_text_in_tab_page(void) {
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    NSTabViewItem *a = tab_item(@"Info"), *b = tab_item(@"License");
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.borderType = NSBezelBorder;
    scroll.frame = NSMakeRect(8, 8, 300, 150);
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [b.view addSubview:scroll];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    view.string = @"text of the page";
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(!IsWindowVisible(hwnd_of(view)));
    [tabs selectTabViewItem:b];
    pump();
    ASSERT_TRUE(IsWindowVisible(hwnd_of(view)));
    ASSERT_STR_EQ(view.string.UTF8String, "text of the page");
    RECT r;
    GetWindowRect(hwnd_of(view), &r);
    double scale = GetDpiForWindow(GetParent(hwnd_of(view))) / 96.0;
    ASSERT_DOUBLE_EQ((r.right - r.left) / scale, 298, 1);
    [tabs selectTabViewItem:a];
    pump();
    ASSERT_TRUE(!IsWindowVisible(hwnd_of(view)));
    [window close];
}

void run_win32_tabs_text_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_tab_delegate_and_selection);
    RUN_TEST(test_tab_pages_and_geometry);
    RUN_TEST(test_tab_user_picks);
    RUN_TEST(test_tab_size_follows_page);
    RUN_TEST(test_text_strings_and_attributes);
    RUN_TEST(test_text_selection_indexes);
    RUN_TEST(test_text_scrolls_as_a_log);
    RUN_TEST(test_a_log_follows_its_end_at_any_size);
    RUN_TEST(test_a_log_follows_its_end_past_a_part_of_a_line);
    RUN_TEST(test_text_append_keeps_the_place_to_the_pixel);
    RUN_TEST(test_text_typing_and_menu);
    RUN_TEST(test_plain_key_items_stay_out_of_text_inputs);
    RUN_TEST(test_text_undo_and_redo_keys);
    RUN_TEST(test_text_find);
    RUN_TEST(test_text_in_tab_page);
}

#endif /* _WIN32 */
