/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * +[NSMenu setMenuBarVisible:]: a hidden menu bar takes no room, and the frame of the window stays as it is; the shortcuts of
 * its items go on working; Alt alone and F10 show it until it is left, other uses of Alt don't; a visible bar is as always.
 * With the bar which ApeKitten draws and with that of the toolkit. The events are those of the user (menu_events.h).
 * Suite "menubarvisible", on Windows "menu_bar_visible".
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"
#import "../ApeKitten/AppKit/_CRWindow.h"
#import "../ApeKitten/AppKit/backend/_crb_view.h"
#import "../ApeKitten/AppKit/backend/_crb_window.h"
#include <math.h>

@interface CRBarTestTarget : NSObject
@property (nonatomic) int chosen;
@end
@implementation CRBarTestTarget
- (void)choose:(id)sender {
    (void)sender;
    self.chosen++;
}
@end

typedef struct {
    NSWindow *window;
    CRBarTestTarget *target;
    NSMenuItem *item;
} BarTest;

static NSTimeInterval bar_clock(void) { return 100.0; }

static BarTest make_bar(BOOL modern) {
    render_prepare_colours();
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = bar_clock;
    BarTest t;
    t.target = [[CRBarTestTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    for (NSString *title in @[ @"File", @"View" ]) {
        NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
        [main addItemWithTitle:title action:NULL keyEquivalent:@""].submenu = menu;
        t.item = [menu addItemWithTitle:@"Item" action:@selector(choose:) keyEquivalent:@""];
        t.item.target = t.target;
    }
    t.item.keyEquivalent = @"j";
    t.item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    NSApp.mainMenu = main;
    t.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                     NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    t.window.releasedWhenClosed = NO;
    render_make_key(t.window);
    menu_pump();
    return t;
}

static void end_bar(BarTest t) {
    [t.window close];
    NSApp.mainMenu = nil;
    [NSMenu setMenuBarVisible:YES];
    menu_pump();
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

static void hide_bar(void) {
    [NSMenu setMenuBarVisible:NO];
    menu_pump();
}

static int content_height(BarTest t) { return (int)t.window.contentView.frame.size.height; }

/* The size of the window itself, with the menu bar wherever the toolkit has it */
static NSSize whole_size(NSWindow *window) {
#ifdef _WIN32
    RECT r;
    GetWindowRect(_cr_win32_window_hwnd(window), &r);
    return NSMakeSize(r.right - r.left, r.bottom - r.top);
#else
    return window.frame.size;
#endif
}

/* Is there a bar to see now? */
static BOOL bar_shows(BarTest t) {
    _CRModernMenuBarView *bar = [t.window _modernMenu].bar;
#ifdef _WIN32
    if (!bar) return GetMenu(_cr_win32_window_hwnd(t.window)) != NULL;
    return _crb_view_is_visible([bar _peer]);
#else
    GtkWidget *widget = bar ? [bar _gtkWidget] : _cr_gtk_test_find([t.window _gtkWindowWidget], _CR_TEST_MENU_BAR);
    return widget && gtk_widget_get_mapped(widget);
#endif
}

/* --- The room --- */

static void check_room(BOOL modern) {
    BarTest t = make_bar(modern);
    ASSERT_TRUE([NSMenu menuBarVisible]);
    ASSERT_TRUE(bar_shows(t));
    ASSERT_EQ(content_height(t), 200);
    NSSize whole = whole_size(t.window);
    hide_bar();
    ASSERT_TRUE(![NSMenu menuBarVisible]);
    ASSERT_TRUE(!bar_shows(t));
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    int hidden = content_height(t);
    ASSERT_TRUE(hidden >= 200 + 15);
#ifndef _WIN32
    ASSERT_EQ(hidden, (int)whole.height); /* there is nothing else in it */
#endif
    /* a change in the menu brings no bar */
    [NSApp.mainMenu addItemWithTitle:@"Help" action:NULL keyEquivalent:@""].submenu = [[NSMenu alloc] initWithTitle:@"Help"];
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    ASSERT_EQ(content_height(t), hidden);
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    [NSMenu setMenuBarVisible:YES];
    menu_pump();
    ASSERT_TRUE(bar_shows(t));
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    ASSERT_EQ(content_height(t), 200);
    end_bar(t);
}

static void test_bar_room_modern(void) { check_room(YES); }
static void test_bar_room_native(void) { check_room(NO); }

/* The size which the program or the user gives the window later is kept too */
static void test_bar_room_after_a_new_size(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    [t.window setContentSize:NSMakeSize(500, 300)];
    menu_pump();
    ASSERT_EQ(content_height(t), 300);
    NSSize whole = whole_size(t.window);
    [NSMenu setMenuBarVisible:YES];
    menu_pump();
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    ASSERT_TRUE(content_height(t) <= 300 - 15);
    t.window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"menubarvisible"];
    menu_pump();
    whole = whole_size(t.window);
    hide_bar();
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

/* Hidden before there is a window: it never shows, and the window has the size of its content */
static void check_hidden_from_the_start(BOOL modern) {
    [NSMenu setMenuBarVisible:NO];
    BarTest t = make_bar(modern);
    ASSERT_TRUE(!bar_shows(t));
    ASSERT_EQ(content_height(t), 200);
    NSRect frame = t.window.frame;
    [t.window orderOut:nil];
    menu_pump();
    render_make_key(t.window);
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    ASSERT_TRUE(NSEqualSizes(t.window.frame.size, frame.size));
    end_bar(t);
}

static void test_bar_hidden_from_the_start_modern(void) { check_hidden_from_the_start(YES); }
static void test_bar_hidden_from_the_start_native(void) { check_hidden_from_the_start(NO); }

#ifdef HAS_POPUPS

static void test_bar_room_in_a_maximized_window(void) {
    BarTest t = make_bar(YES);
    NSSize before = whole_size(t.window);
    [t.window zoom:nil];
    menu_pump();
    if (!_crb_window_is_zoomed([t.window _windowPeer])) { /* (GTK needs a window manager for it) */
        end_bar(t);
        return;
    }
    NSSize whole = whole_size(t.window);
    int height = content_height(t);
    hide_bar();
    ASSERT_TRUE(_crb_window_is_zoomed([t.window _windowPeer]));
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    ASSERT_EQ(content_height(t), height + (int)CR_MM_BAR_HEIGHT);
    [t.window zoom:nil];
    menu_pump();
    ASSERT_TRUE(NSEqualSizes(whole_size(t.window), before));
    end_bar(t);
}

/* --- The keyboard --- */

static void check_shortcut(BOOL modern) {
    BarTest t = make_bar(modern);
    hide_bar();
    user_key(t.window, 'j', NSEventModifierFlagControl);
    ASSERT_EQ(t.target.chosen, 1);
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

static void test_bar_shortcut_works_modern(void) { check_shortcut(YES); }
static void test_bar_shortcut_works_native(void) { check_shortcut(NO); }

static void tap_alt(BarTest t) {
    user_alt(t.window, YES);
    user_alt(t.window, NO);
}

static BOOL in_bar(BarTest t) {
    _CRModernMenuController *menu = [t.window _modernMenu];
    return menu.session != nil && menu.bar.focusedItem == 0;
}

static void check_shown_for_a_moment(BarTest t) {
    ASSERT_TRUE(bar_shows(t));
    ASSERT_TRUE(in_bar(t));
    ASSERT_EQ((int)[t.window _modernMenu].bar.frame.size.width, (int)t.window.frame.size.width);
    ASSERT_TRUE(![NSMenu menuBarVisible]); /* (what the program has set) */
}

static void test_bar_alt_shows_it_until_escape(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    NSSize whole = whole_size(t.window);
    int height = content_height(t);
    for (int i = 0; i < 2; i++) {
        user_alt(t.window, YES);
        ASSERT_TRUE(!bar_shows(t));
        user_alt(t.window, NO);
        check_shown_for_a_moment(t);
        menu_pump();
        check_shown_for_a_moment(t);
        ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
        user_key(t.window, UserKeyEscape, 0);
        menu_pump();
        ASSERT_TRUE(!bar_shows(t));
        ASSERT_EQ(content_height(t), height);
        ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    }
    end_bar(t);
}

static void test_bar_f10_shows_it_until_an_item_is_chosen(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    user_key(t.window, UserKeyF10, 0);
    check_shown_for_a_moment(t);
    user_key(t.window, UserKeyDown, 0); /* the menu opens */
    menu_pump();
    ASSERT_EQ((int)[t.window _modernMenu].menuViews.count, 1);
    ASSERT_TRUE(bar_shows(t));
    user_key(t.window, UserKeyReturn, 0);
    ASSERT_EQ(t.target.chosen, 1);
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

static void test_bar_alt_and_f10_leave_it_again(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    tap_alt(t);
    ASSERT_TRUE(bar_shows(t));
    tap_alt(t);
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    user_key(t.window, UserKeyF10, 0);
    ASSERT_TRUE(bar_shows(t));
    user_key(t.window, UserKeyF10, 0);
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

/* The view below gets the click where the user saw it: the bar goes after the release */
static void test_bar_hides_after_a_click_elsewhere(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    tap_alt(t);
    menu_pump();
    ASSERT_TRUE(bar_shows(t));
    NSView *content = t.window.contentView;
    user_act(content, NSMakePoint(200, 100), DOWN, 1);
    menu_pump();
    ASSERT_TRUE([t.window _modernMenu].session == nil);
    user_act(content, NSMakePoint(200, 100), UP, 1);
    for (int i = 0; i < 4; i++) menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

/* With the pointer: View opens with a click, its item is chosen */
static void test_bar_is_used_with_the_pointer(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    tap_alt(t);
    menu_pump();
    _CRModernMenuController *menu = [t.window _modernMenu];
    NSRect item = menu.bar.barLayout.items[1].frame;
    user_act(menu.bar, NSMakePoint(floor(NSMidX(item)), 10), MOVE, 0);
    user_act(menu.bar, NSMakePoint(floor(NSMidX(item)), 10), DOWN, 1);
    user_act(menu.bar, NSMakePoint(floor(NSMidX(item)), 10), UP, 1);
    menu_pump();
    ASSERT_EQ((int)menu.menuViews.count, 1);
    ASSERT_TRUE(bar_shows(t));
    if (menu.menuViews.count == 1) {
        _CRModernMenuView *view = menu.menuViews[0];
        NSRect row = [view rectOfRow:0];
        NSPoint at = NSMakePoint(floor(NSMidX(row)), floor(NSMidY(row)));
        user_act(view, NSMakePoint(at.x, at.y + 1), MOVE, 0);
        user_act(view, at, MOVE, 0);
        user_act(view, at, DOWN, 1);
        user_act(view, at, UP, 1);
    }
    ASSERT_EQ(t.target.chosen, 1);
    for (int i = 0; i < 4; i++) menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

static void test_bar_hides_with_the_loss_of_the_keys(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    tap_alt(t);
    ASSERT_TRUE(bar_shows(t));
    _CRWindowKeyStateChanged(t.window, NO);
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

/* The item which it was opened for shows it for good */
static void test_bar_stays_when_it_is_set_visible_meanwhile(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    tap_alt(t);
    [NSMenu setMenuBarVisible:YES];
    user_key(t.window, UserKeyEscape, 0);
    menu_pump();
    ASSERT_TRUE(bar_shows(t));
    /* and hidden while it is in use, it is left */
    tap_alt(t);
    ASSERT_TRUE(in_bar(t));
    hide_bar();
    ASSERT_TRUE(!bar_shows(t));
    ASSERT_TRUE([t.window _modernMenu].session == nil);
    end_bar(t);
}

/* Alt with another key, a button or the wheel, and what the window manager does with Alt and the pointer */
static void test_bar_other_uses_of_alt_leave_it_hidden(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    NSView *content = t.window.contentView;
    for (int i = 0; i < 4; i++) {
        user_alt(t.window, YES);
        switch (i) {
            case 0: user_key(t.window, 'f', NSEventModifierFlagOption); break; /* (the letter of File) */
            case 1:
                user_act(content, NSMakePoint(200, 100), DOWN, 1);
                user_act(content, NSMakePoint(200, 100), UP, 1);
                break;
            case 2: user_scroll(content, NSMakePoint(200, 100)); break;
            default: {
#ifdef _WIN32
                SetWindowPos(_cr_win32_window_hwnd(t.window), NULL, 130, 140, 0, 0,
                             SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
#else
                /* the window manager takes the pointer */
                GtkWidget *w = [t.window _gtkWindowWidget];
                GdkEvent *event = gdk_event_new(GDK_LEAVE_NOTIFY);
                event->crossing.window = g_object_ref(gtk_widget_get_window(w));
                event->crossing.mode = GDK_CROSSING_GRAB;
                event->crossing.detail = GDK_NOTIFY_ANCESTOR;
                gdk_event_set_device(event, gdk_seat_get_pointer(gdk_display_get_default_seat(gdk_display_get_default())));
                gdk_event_put(event);
                gdk_event_free(event);
                menu_pump();
#endif
                break;
            }
        }
        user_alt(t.window, NO);
        menu_pump();
        ASSERT_TRUE(!bar_shows(t));
        ASSERT_TRUE([t.window _modernMenu].session == nil);
    }
    tap_alt(t); /* (and then alone again) */
    ASSERT_TRUE(bar_shows(t));
    end_bar(t);
}

/* A sheet blocks the window: its bar is not to be used */
static void test_bar_stays_hidden_under_a_sheet(void) {
    BarTest t = make_bar(YES);
    hide_bar();
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 50)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    sheet.releasedWhenClosed = NO;
    [t.window beginSheet:sheet completionHandler:nil];
    menu_pump();
    tap_alt(t);
    user_key(t.window, UserKeyF10, 0);
    ASSERT_TRUE(!bar_shows(t));
    [t.window endSheet:sheet];
    menu_pump();
    end_bar(t);
}

/* A menu item with F10 has the key */
static void test_bar_f10_of_an_item_wins(void) {
    BarTest t = make_bar(YES);
    unichar f10 = NSF10FunctionKey;
    t.item.keyEquivalent = [NSString stringWithCharacters:&f10 length:1];
    t.item.keyEquivalentModifierMask = 0;
    hide_bar();
    user_key(t.window, UserKeyF10, 0);
    ASSERT_EQ(t.target.chosen, 1);
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

static void test_bar_visible_is_as_always(void) {
    BarTest t = make_bar(YES);
    tap_alt(t);
    ASSERT_TRUE(in_bar(t));
    user_key(t.window, UserKeyEscape, 0);
    menu_pump();
    ASSERT_TRUE(bar_shows(t));
    user_key(t.window, UserKeyF10, 0);
    ASSERT_TRUE(in_bar(t));
    user_key(t.window, UserKeyEscape, 0);
    user_alt(t.window, YES);
    user_key(t.window, 'f', NSEventModifierFlagOption);
    ASSERT_EQ((int)[t.window _modernMenu].menuViews.count, 1);
    user_alt(t.window, NO);
    [[t.window _modernMenu] endSession];
    menu_pump();
    ASSERT_TRUE(bar_shows(t));
    end_bar(t);
}

/* --- The bar of the toolkit --- */

#ifdef _WIN32
static BOOL g_nativeOpened;

/* While the loop of the system's menu runs */
static void CALLBACK leave_native_menu(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)message; (void)time;
    GUITHREADINFO info = { .cbSize = sizeof(info) };
    GetGUIThreadInfo(GetCurrentThreadId(), &info);
    KillTimer(hwnd, timer);
    g_nativeOpened = (info.flags & GUI_INMENUMODE) && GetMenu(hwnd) != NULL;
    EndMenu();
}
#endif

static void test_bar_native_shows_for_a_moment(void) {
    BarTest t = make_bar(NO);
    hide_bar();
    NSSize whole = whole_size(t.window);
    for (int i = 0; i < 2; i++) {
#ifdef _WIN32
        g_nativeOpened = NO;
        SetTimer(_cr_win32_window_hwnd(t.window), 77, 100, leave_native_menu);
        if (i == 0) tap_alt(t);
        else user_key(t.window, UserKeyF10, 0);
        for (int n = 0; n < 4; n++) menu_pump();
        ASSERT_TRUE(g_nativeOpened);
#else
        if (i == 0) tap_alt(t);
        else user_key(t.window, UserKeyF10, 0);
        menu_pump();
        ASSERT_TRUE(bar_shows(t));
        ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
        GtkWidget *bar = _cr_gtk_test_find([t.window _gtkWindowWidget], _CR_TEST_MENU_BAR);
        ASSERT_TRUE(bar && gtk_menu_shell_get_selected_item(GTK_MENU_SHELL(bar)) != NULL);
        if (bar) gtk_menu_shell_cancel(GTK_MENU_SHELL(bar)); /* (as Escape does) */
#endif
        for (int n = 0; n < 4; n++) menu_pump();
        ASSERT_TRUE(!bar_shows(t));
        ASSERT_TRUE(NSEqualSizes(whole_size(t.window), whole));
    }
    user_alt(t.window, YES);
    user_key(t.window, 'x', NSEventModifierFlagOption);
    user_alt(t.window, NO);
    menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    end_bar(t);
}

#ifdef _WIN32
#define STRIP_WIDTH 200
#define STRIP_HEIGHT 36

@interface CRBarTestToolbar : NSObject <NSToolbarDelegate>
@end
@implementation CRBarTestToolbar
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"button", @"segments", @"slider" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    if ([identifier isEqualToString:@"button"]) {
        item.view = [NSButton buttonWithTitle:@"B" target:nil action:NULL];
    } else if ([identifier isEqualToString:@"segments"]) {
        item.view = [NSSegmentedControl segmentedControlWithLabels:@[ @"1", @"2", @"3" ]
                                                      trackingMode:NSSegmentSwitchTrackingMomentary
                                                            target:nil
                                                            action:NULL];
    } else {
        NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 60, 20)];
        [slider.widthAnchor constraintEqualToConstant:60].active = YES;
        item.view = slider;
    }
    return item;
}
@end

/* What is painted at the top of the client area */
static void read_strip(BarTest t, COLORREF *pixels) {
    HWND hwnd = _cr_win32_window_hwnd(t.window);
    HDC dc = GetDC(hwnd);
    for (int y = 0; y < STRIP_HEIGHT; y++) {
        for (int x = 0; x < STRIP_WIDTH; x++) pixels[y * STRIP_WIDTH + x] = GetPixel(dc, x, y);
    }
    ReleaseDC(hwnd, dc);
}

/* The client area moves with the bar: nothing of the bar stays in it, also in the part which doesn't change its size */
static void test_bar_native_leaves_nothing_behind(void) {
    static COLORREF before[STRIP_WIDTH * STRIP_HEIGHT], after[STRIP_WIDTH * STRIP_HEIGHT];
    BarTest t = make_bar(NO);
    CRBarTestToolbar *delegate = [[CRBarTestToolbar alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"menubarstrip"];
    toolbar.delegate = delegate;
    t.window.toolbar = toolbar;
    menu_pump();
    hide_bar();
    for (int n = 0; n < 4; n++) menu_pump();
    read_strip(t, before);
    SetTimer(_cr_win32_window_hwnd(t.window), 77, 300, leave_native_menu);
    tap_alt(t);
    for (int n = 0; n < 6; n++) menu_pump();
    ASSERT_TRUE(!bar_shows(t));
    read_strip(t, after);
    ASSERT_EQ(memcmp(before, after, sizeof(before)), 0);
    end_bar(t);
}
#endif

#endif /* HAS_POPUPS */

void run_menu_bar_visible_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_bar_room_modern);
    RUN_TEST(test_bar_room_native);
    RUN_TEST(test_bar_room_after_a_new_size);
    RUN_TEST(test_bar_hidden_from_the_start_modern);
    RUN_TEST(test_bar_hidden_from_the_start_native);
#ifdef HAS_POPUPS
    RUN_TEST(test_bar_room_in_a_maximized_window);
    RUN_TEST(test_bar_shortcut_works_modern);
    RUN_TEST(test_bar_shortcut_works_native);
    RUN_TEST(test_bar_alt_shows_it_until_escape);
    RUN_TEST(test_bar_f10_shows_it_until_an_item_is_chosen);
    RUN_TEST(test_bar_alt_and_f10_leave_it_again);
    RUN_TEST(test_bar_hides_after_a_click_elsewhere);
    RUN_TEST(test_bar_is_used_with_the_pointer);
    RUN_TEST(test_bar_hides_with_the_loss_of_the_keys);
    RUN_TEST(test_bar_stays_when_it_is_set_visible_meanwhile);
    RUN_TEST(test_bar_other_uses_of_alt_leave_it_hidden);
    RUN_TEST(test_bar_stays_hidden_under_a_sheet);
    RUN_TEST(test_bar_f10_of_an_item_wins);
    RUN_TEST(test_bar_visible_is_as_always);
    RUN_TEST(test_bar_native_shows_for_a_moment);
#ifdef _WIN32
    RUN_TEST(test_bar_native_leaves_nothing_behind);
#endif
#endif
}
