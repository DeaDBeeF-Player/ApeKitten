/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The menus without a menu bar which ApeKitten draws on Windows in the place of the system's: the lists of pop-up buttons
 * and combo boxes, the menus of text fields and text views, those of status items; and the search field in the Help menu, as far as the
 * native control does not do it by itself: the mouse, what is behind its text, its shortcut. Suite "win32_menus"; the
 * parts which all backends share are tested in test_modern_context.m and test_modern_field.m.
 *
 * A menu runs its loop until it is closed, so the user of a test acts from the main loop. No test performs Cut, Copy or
 * Paste of a native control: they would use the clipboard of the computer.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#import "menu_events.h"
#import "win32/test_png.h"
#import "../ApeKitten/AppKit/_CRAppKitInternal.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuContrast.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRModernMenuMetrics.h"
#import "../ApeKitten/AppKit/_CRModernMenuSearch.h"
#import "../ApeKitten/AppKit/backend/_crb_app.h"
#include <imm.h>
#include <richedit.h>
#include <shellapi.h>
#undef interface /* (a macro of the system's headers) */

/* --- The program --- */

static NSMutableArray<NSString *> *g_told;

@interface CRWinMenusTarget : NSObject <NSMenuDelegate, NSComboBoxDelegate>
@property (nonatomic, copy) void (^willOpen)(void); /* the list of a combo box */
@end
@implementation CRWinMenusTarget
- (void)act:(NSMenuItem *)sender {
    [g_told addObject:[@"do " stringByAppendingString:sender.title]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (void)choose:(NSPopUpButton *)sender {
    [g_told addObject:[@"chose " stringByAppendingString:sender.titleOfSelectedItem ?: @"nothing"]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (void)pick:(NSComboBox *)sender {
    [g_told addObject:[NSString stringWithFormat:@"picked %@, %d", sender.stringValue, (int)sender.indexOfSelectedItem]];
    if ([_CRPopupSession currentSession]) [g_told addObject:@"(a session is open)"];
}
- (void)comboBoxWillPopUp:(NSNotification *)n {
    (void)n;
    [g_told addObject:@"will open"];
    if (self.willOpen) self.willOpen();
}
- (void)comboBoxWillDismiss:(NSNotification *)n { (void)n; [g_told addObject:@"will close"]; }
- (void)comboBoxSelectionDidChange:(NSNotification *)n {
    [g_told addObject:[NSString stringWithFormat:@"selection %d", (int)((NSComboBox *)n.object).indexOfSelectedItem]];
}
- (void)menuNeedsUpdate:(NSMenu *)menu { [g_told addObject:[@"update " stringByAppendingString:menu.title]]; }
- (void)menuWillOpen:(NSMenu *)menu { [g_told addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [g_told addObject:[@"close " stringByAppendingString:menu.title]]; }
@end

typedef struct {
    NSWindow *window;
    NSPopUpButton *popup; /* Red, Green (selected), Blue (disabled), Black */
    NSTextField *field;   /* has the focus */
    NSTextView *text;
    NSMenu *help;
    CRWinMenusTarget *target;
} Program;

static NSTimeInterval test_clock(void) { return 100.0; }

static NSMenuItem *add(NSMenu *menu, NSString *title, id target) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(act:) keyEquivalent:@""];
    item.target = target;
    return item;
}

static NSMenu *add_menu(NSMenu *menu, NSString *title) {
    NSMenuItem *item = [menu addItemWithTitle:title action:NULL keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:title];
    return item.submenu;
}

static void begin(BOOL modern) {
    render_prepare_colours();
    user_hold(0);
    g_told = [NSMutableArray array];
    _CRModernMenuResetForTests(modern ? -1 : 0);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
}

static void end(void) {
    _CRModernMenuClock = NULL;
    _CRModernMenuResetForTests(-1);
}

/* The bar has File (New) and Help (Contents) */
static Program make_program(BOOL modern) {
    begin(modern);
    Program p;
    p.target = [[CRWinMenusTarget alloc] init];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    add(add_menu(main, @"File"), @"New", p.target);
    p.help = add_menu(main, @"Help");
    add(p.help, @"Contents", p.target);
    NSApp.mainMenu = main;
    NSApp.helpMenu = p.help;
    p.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                     NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    p.window.releasedWhenClosed = NO;
    NSView *content = p.window.contentView;
    p.popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 250, 240, 26) pullsDown:NO];
    [p.popup addItemsWithTitles:@[ @"Red", @"Green", @"Blue", @"Black" ]];
    [p.popup itemAtIndex:2].enabled = NO;
    [p.popup selectItemAtIndex:1];
    p.popup.target = p.target;
    p.popup.action = @selector(choose:);
    [content addSubview:p.popup];
    p.field = [[NSTextField alloc] initWithFrame:NSMakeRect(280, 250, 110, 24)];
    p.field.stringValue = @"some words";
    [content addSubview:p.field];
    p.text = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 120, 300, 100)];
    p.text.string = @"more words";
    [content addSubview:p.text];
    render_make_key(p.window);
    [p.window makeFirstResponder:p.field];
    SetWindowPos(_cr_win32_window_hwnd(p.window), NULL, 200, 60, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
    menu_pump();
    [g_told removeAllObjects];
    return p;
}

static void end_program(Program p) {
    [[_CRPopupSession currentSession] end];
    [p.window close];
    NSApp.helpMenu = nil;
    NSApp.mainMenu = nil;
    menu_pump();
    end();
}

static BOOL logged(NSArray<NSString *> *wanted) {
    BOOL same = [g_told isEqual:wanted];
    if (!same) fprintf(stderr, "  got: %s\n", [g_told componentsJoinedByString:@", "].UTF8String);
    [g_told removeAllObjects];
    return same;
}

/* --- What is open --- */

static int open_menus(void) { return (int)[_CRPopupSession currentSession].popups.count; }

static _CRModernMenuView *menu_view(int level) {
    NSArray<_CRPopupWindow *> *popups = [_CRPopupSession currentSession].popups;
    return level < (int)popups.count ? (_CRModernMenuView *)popups[(NSUInteger)level].contentView : nil;
}

/* The titles of the rows: "-" a separator, "!" before a disabled one, "*" before one with a check mark. (Whether Paste is
   possible depends on the clipboard of the computer.) */
static NSString *rows_of(int level) {
    NSMutableArray *titles = [NSMutableArray array];
    for (_CRModernMenuRow *row in menu_view(level).menuLayout.rows) {
        NSString *title = row.title.length > 0 ? row.title : @"-";
        if (row.title.length > 0 && !row.enabled && ![title isEqualToString:@"Paste"]) title = [@"!" stringByAppendingString:title];
        if (row.state == NSControlStateValueOn) title = [@"*" stringByAppendingString:title];
        [titles addObject:title];
    }
    return [titles componentsJoinedByString:@","];
}

/* The menu on the screen, without its shadow */
static RECT menu_rect(int level) {
    _CRModernMenuView *view = menu_view(level);
    RECT r = { 0, 0, 0, 0 };
    if (!view) return r;
    int x, y;
    window_origin(view.window, &x, &y);
    NSRect m = view.menuRect;
    r.left = x + (int)m.origin.x;
    r.top = y + (int)m.origin.y;
    r.right = r.left + (int)m.size.width;
    r.bottom = r.top + (int)m.size.height;
    return r;
}

/* (its window may not be there yet) */
static BOOL native_menu(void) {
    GUITHREADINFO info = { .cbSize = sizeof(info) };
    if (GetGUIThreadInfo(GetCurrentThreadId(), &info) && info.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE)) return YES;
    HWND menu = FindWindowW(L"#32768", NULL);
    return menu && IsWindowVisible(menu);
}

/* --- The user --- */

static HWND control_of(NSView *view) { return _cr_win32_view([view _peer])->hwnd; }

static RECT screen_rect(HWND hwnd) {
    RECT r;
    GetWindowRect(hwnd, &r);
    return r;
}

/* The mouse at a point of a native control's client area: the message goes to who has the capture, else to the control */
static void control_mouse(HWND control, int x, int y, UINT message, WPARAM held) {
    HWND to = GetCapture() ?: control;
    POINT p = { x, y };
    MapWindowPoints(control, to, &p, 1);
    SendMessageW(to, message, held, MAKELPARAM(p.x, p.y));
}

static void press_control(HWND control) { control_mouse(control, 10, 8, WM_LBUTTONDOWN, MK_LBUTTON); }
static void release_control(HWND control) { control_mouse(control, 10, 8, WM_LBUTTONUP, 0); }

static void on_row(int level, int row, Act act) {
    _CRModernMenuView *view = menu_view(level);
    if (!view) return;
    NSRect r = [view rectOfRow:row];
    user_act(view, NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))), act, act == MOVE ? 0 : 1);
}

/* The first move in a menu which has just opened may be none */
static void click_row(int level, int row) {
    on_row(level, row ? 0 : 1, MOVE);
    on_row(level, row, MOVE);
    on_row(level, row, DOWN);
    on_row(level, row, UP);
}

/* What the user does once the loop of the menu runs. A menu which is still open after that is closed: the test fails then,
   but does not hang. */
static void user(void (^acts)(void)) {
    _crb_app_perform_when_idle(^{
        acts();
        [[_CRPopupSession currentSession] end];
        EndMenu();
    });
}

/* --- Pop-up buttons --- */

static void test_win32_menus_popup_button(void) {
    Program p = make_program(YES);
    HWND combo = control_of(p.popup);
    p.popup.menu.title = @"List";
    p.popup.menu.delegate = p.target;
    [g_told removeAllObjects];
    __block NSString *rows = nil;
    __block int highlighted = -2, focused = -2, stays = 0;
    __block RECT menu;
    __block BOOL native = YES;
    HWND focus = GetFocus();
    user(^{
        rows = rows_of(0);
        highlighted = (int)menu_view(0).highlightedRow;
        focused = (int)menu_view(0).focusedRow;
        menu = menu_rect(0);
        native = SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0) != 0;
        release_control(combo);
        stays = open_menus();
        click_row(0, 3);
    });
    press_control(combo);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "Red,*Green,!Blue,Black");
    ASSERT_EQ(highlighted, 1);
    ASSERT_EQ(focused, -1);
    ASSERT_TRUE(!native);
    ASSERT_EQ(stays, 1);
    int x, y;
    window_origin(p.window, &x, &y);
    NSRect button = [p.popup convertRect:p.popup.bounds toView:nil];
    ASSERT_TRUE(menu.right - menu.left >= 240);
    ASSERT_EQ((int)menu.left, x + 20);
    ASSERT_TRUE(abs((int)menu.top - (int)screen_rect(combo).bottom) <= 4 && button.size.width == 240);
    ASSERT_TRUE(logged(@[ @"update List", @"open List", @"close List", @"chose Black" ]));
    ASSERT_EQ((int)p.popup.indexOfSelectedItem, 3);
    menu_pump();
    /* the keys stay where they were, as with the system's list: the button does not take the focus by a click */
    ASSERT_TRUE(focus != NULL && GetFocus() == focus && p.window.firstResponder != p.popup);
    ASSERT_TRUE(logged(@[]) && open_menus() == 0 && GetCapture() == NULL);
    /* the selected one again is no change, and a dismissed list neither */
    user(^{ release_control(combo); click_row(0, 3); });
    press_control(combo);
    user(^{ release_control(combo); user_key(p.window, UserKeyEscape, 0); });
    press_control(combo);
    menu_pump();
    ASSERT_TRUE(logged(@[ @"update List", @"open List", @"close List", @"update List", @"open List", @"close List" ]));
    /* the program's own choice is none of the user's */
    [p.popup selectItemAtIndex:0];
    ASSERT_TRUE(logged(@[]));
    ASSERT_EQ((int)p.popup.indexOfSelectedItem, 0);
    end_program(p);
}

static void test_win32_menus_popup_button_press_drag_release(void) {
    Program p = make_program(YES);
    user(^{
        on_row(0, 1, MOVE);
        control_mouse(control_of(p.popup), 10, 60, WM_MOUSEMOVE, MK_LBUTTON);
        NSRect r = [menu_view(0) rectOfRow:0];
        NSPoint at = NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r)));
        user_act(menu_view(0), at, MOVE, 1);
        user_act(menu_view(0), at, UP, 1);
    });
    press_control(control_of(p.popup));
    ASSERT_TRUE(logged(@[ @"chose Red" ]));
    end_program(p);
}

/* F4, Alt+Down, Alt+Up and Space open it, with the focus frame at the selected row; so does a program which reads the
   screen, by the message of the system's control */
static void test_win32_menus_popup_button_by_a_key(void) {
    Program p = make_program(YES);
    ASSERT_TRUE([p.window makeFirstResponder:p.popup]);
    menu_pump();
    HWND combo = control_of(p.popup);
    ASSERT_TRUE(GetFocus() == combo);
    for (int how = 0; how < 5; how++) {
        [p.popup selectItemAtIndex:1];
        __block int focused = -2;
        __block BOOL native = YES;
        user(^{
            focused = (int)menu_view(0).focusedRow;
            native = SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0) != 0;
            if (how == 1 || how == 2) user_alt(p.window, NO); /* it is let go after the arrow */
            user_key(p.window, UserKeyDown, 0); /* over the disabled one */
            user_key(p.window, UserKeyReturn, 0);
        });
        if (how == 0) user_send_key(p.window, VK_F4, YES, NO);
        if (how == 1 || how == 2) {
            user_alt(p.window, YES);
            user_key(p.window, how == 1 ? UserKeyDown : UserKeyUp, NSEventModifierFlagOption);
        }
        if (how == 3) user_key(p.window, VK_SPACE, 0);
        if (how == 4) ASSERT_TRUE(SendMessageW(combo, CB_SHOWDROPDOWN, TRUE, 0) != 0);
        menu_pump();
        ASSERT_EQ(focused, 1);
        ASSERT_TRUE(!native);
        ASSERT_TRUE(logged(@[ @"chose Black" ]));
        ASSERT_TRUE(GetFocus() == combo && p.window.firstResponder == p.popup);
    }
    /* the arrow keys choose without the list, as before */
    user_key(p.window, UserKeyUp, 0);
    menu_pump();
    ASSERT_EQ(open_menus(), 0);
    ASSERT_TRUE(p.popup.indexOfSelectedItem != 3);
    end_program(p);
}

static void test_win32_menus_pull_down_button(void) {
    Program p = make_program(YES);
    p.popup.pullsDown = YES;
    menu_pump();
    __block NSString *rows = nil;
    user(^{
        rows = rows_of(0);
        release_control(control_of(p.popup));
        click_row(0, 0);
    });
    press_control(control_of(p.popup));
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "Green,!Blue,Black");
    ASSERT_TRUE(logged(@[ @"chose Green" ]));
    ASSERT_STR_EQ(p.popup.title.UTF8String, "Red");
    end_program(p);
}

static DWORD selection_of(HWND edit) {
    DWORD from = 0, to = 0;
    SendMessageW(edit, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    return MAKELONG(from, to);
}

/* --- Combo boxes. What they tell and when is the same as with the system's list: test_win32_combo_box.m. --- */

/* "1" to "20", of which 5 show at once, and the text "x"; the field of the program keeps the focus */
static NSComboBox *add_combo(Program p) {
    NSComboBox *combo = [[NSComboBox alloc] initWithFrame:NSMakeRect(20, 222, 240, 26)];
    for (int i = 1; i <= 20; i++) [combo addItemWithObjectValue:@(i)];
    combo.stringValue = @"x";
    combo.target = p.target;
    combo.action = @selector(pick:);
    combo.delegate = p.target;
    [p.window.contentView addSubview:combo];
    menu_pump();
    [g_told removeAllObjects];
    return combo;
}

static COMBOBOXINFO parts_of(NSComboBox *combo) {
    COMBOBOXINFO info = { .cbSize = sizeof(info) };
    GetComboBoxInfo(control_of(combo), &info);
    return info;
}

static void arrow(NSComboBox *combo, UINT message) {
    RECT r = parts_of(combo).rcButton;
    control_mouse(control_of(combo), (r.left + r.right) / 2, (r.top + r.bottom) / 2, message,
                  message == WM_LBUTTONUP ? 0 : MK_LBUTTON);
}

static BOOL dropped(NSComboBox *combo) { return SendMessageW(control_of(combo), CB_GETDROPPEDSTATE, 0, 0) != 0; }

static void test_win32_menus_combo_box(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    combo.stringValue = @"12";
    HWND edit = parts_of(combo).hwndItem;
    __block NSString *rows = nil;
    __block int highlighted = -2, focused = -2, stays = 0;
    __block double row = 0;
    __block RECT menu;
    __block BOOL native = YES;
    user(^{
        rows = rows_of(0);
        highlighted = (int)menu_view(0).highlightedRow;
        focused = (int)menu_view(0).focusedRow;
        row = [menu_view(0) rectOfRow:0].size.height;
        menu = menu_rect(0);
        native = dropped(combo);
        arrow(combo, WM_LBUTTONUP);
        stays = open_menus();
        click_row(0, 10);
    });
    arrow(combo, WM_LBUTTONDOWN);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "1,2,3,4,5,6,7,8,9,10,11,*12,13,14,15,16,17,18,19,20");
    ASSERT_EQ(highlighted, 11);
    ASSERT_EQ(focused, -1);
    ASSERT_EQ(stays, 1);
    ASSERT_TRUE(!native && !dropped(combo));
    /* below the field, as wide, 5 rows high */
    int x, y;
    window_origin(p.window, &x, &y);
    ASSERT_EQ((int)menu.left, x + 20);
    ASSERT_EQ((int)(menu.right - menu.left), 240);
    ASSERT_EQ((int)(menu.bottom - menu.top), (int)(5 * row) + 6);
    ASSERT_TRUE(abs((int)menu.top - (int)screen_rect(edit).bottom) <= 6);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 10", @"picked 11, 10" ]));
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "11");
    menu_pump();
    ASSERT_TRUE(logged(@[]));
    /* the press gave the field the focus; the text which was chosen is selected, and the system's list knows the choice */
    ASSERT_TRUE(GetFocus() == edit && p.window.firstResponder == combo);
    ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(0, 2));
    ASSERT_EQ((int)SendMessageW(control_of(combo), CB_GETCURSEL, 0, 0), 10);
    /* the same one again is only the action, and a dismissed list nothing */
    user(^{ arrow(combo, WM_LBUTTONUP); click_row(0, 10); });
    arrow(combo, WM_LBUTTONDOWN);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"picked 11, 10" ]));
    menu_pump();
    user(^{ arrow(combo, WM_LBUTTONUP); user_key(p.window, UserKeyEscape, 0); });
    arrow(combo, WM_LBUTTONDBLCLK); /* (soon after the last one) */
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "11");
    /* a press on the arrow closes it */
    __block int left = -1;
    user(^{
        arrow(combo, WM_LBUTTONUP);
        arrow(combo, WM_LBUTTONDOWN);
        arrow(combo, WM_LBUTTONUP);
        left = open_menus();
    });
    arrow(combo, WM_LBUTTONDOWN);
    menu_pump();
    ASSERT_EQ(left, 0);
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    ASSERT_TRUE(open_menus() == 0 && !dropped(combo) && GetCapture() == NULL && GetFocus() == edit);
    end_program(p);
}

static void test_win32_menus_combo_box_press_drag_release(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    user(^{
        NSRect r = [menu_view(0) rectOfRow:0];
        NSPoint at = NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r)));
        user_act(menu_view(0), NSMakePoint(at.x, at.y + 30), MOVE, 1);
        user_act(menu_view(0), at, MOVE, 1);
        user_act(menu_view(0), at, UP, 1);
    });
    arrow(combo, WM_LBUTTONDOWN);
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 0", @"picked 1, 0" ]));
    end_program(p);
}

/* The arrow keys, also with Alt, and F4; so does a program which reads the screen, by the message of the system's control */
static void test_win32_menus_combo_box_by_a_key(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    [p.window makeFirstResponder:combo];
    menu_pump();
    HWND edit = parts_of(combo).hwndItem;
    ASSERT_TRUE(GetFocus() == edit);
    for (int how = 0; how < 6; how++) {
        combo.stringValue = how == 5 ? @"4" : @"x";
        __block int focused = -2, after = -2;
        __block BOOL native = YES;
        user(^{
            focused = (int)menu_view(0).focusedRow;
            native = dropped(combo);
            if (how == 2 || how == 3) user_alt(p.window, NO); /* it is let go after the arrow */
            user_type(p.window, '6'); /* the list has the keys: its row 6 */
            user_key(p.window, UserKeyDown, 0);
            after = (int)menu_view(0).focusedRow;
            user_key(p.window, UserKeyEscape, 0);
        });
        if (how == 0 || how == 5) user_key(p.window, UserKeyDown, 0);
        if (how == 1) user_key(p.window, UserKeyUp, 0);
        if (how == 2 || how == 3) {
            user_alt(p.window, YES);
            user_key(p.window, how == 2 ? UserKeyDown : UserKeyUp, NSEventModifierFlagOption);
        }
        if (how == 4) user_send_key(p.window, VK_F4, YES, NO);
        menu_pump();
        ASSERT_EQ(focused, how == 5 ? 3 : -1); /* no item has the text "x" */
        ASSERT_EQ(after, 6);
        ASSERT_TRUE(!native && !dropped(combo));
        ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
        ASSERT_STR_EQ(combo.stringValue.UTF8String, how == 5 ? "4" : "x");
        ASSERT_TRUE(GetFocus() == edit && p.window.firstResponder == combo);
    }
    user(^{ user_key(p.window, UserKeyEnd, 0); user_key(p.window, UserKeyReturn, 0); });
    ASSERT_TRUE(SendMessageW(control_of(combo), CB_SHOWDROPDOWN, TRUE, 0) != 0);
    menu_pump();
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 19", @"picked 20, 19" ]));
    /* the field goes on: what is typed takes the place of the chosen text */
    SendMessageW(edit, WM_CHAR, '7', 1);
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "7");
    /* Alt with F4 is the window's */
    user_hold(NSEventModifierFlagOption);
    ASSERT_TRUE(![(_CRWin32Control *)_cr_win32_view([combo _peer]) keyBeforeWindow:VK_F4]);
    user_hold(0);
    end_program(p);
}

static void test_win32_menus_combo_box_whose_items_change(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    /* the delegate fills it */
    [combo removeAllItems];
    p.target.willOpen = ^{ [combo addItemsWithObjectValues:@[ @"One", @"Two", @"Three" ]]; };
    __block NSString *rows = nil;
    user(^{
        rows = rows_of(0);
        /* they move while the list is open */
        [combo insertItemWithObjectValue:@"Zero" atIndex:0];
        /* The press goes on to the row. (Wine tells here where the real pointer is, which the press of the test was not
           at: a release on the arrow would be one far away from the press.) */
        on_row(0, 0, MOVE);
        on_row(0, 2, MOVE);
        on_row(0, 2, UP);
    });
    arrow(combo, WM_LBUTTONDOWN);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "One,Two,Three");
    ASSERT_TRUE(logged(@[ @"will open", @"will close", @"selection 3", @"picked Three, 3" ]));
    menu_pump();
    p.target.willOpen = nil;
    /* there are none: no list */
    [combo removeAllItems];
    arrow(combo, WM_LBUTTONDOWN);
    arrow(combo, WM_LBUTTONUP);
    menu_pump();
    ASSERT_TRUE(open_menus() == 0 && !dropped(combo));
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    /* it goes away with its list open */
    [combo addItemWithObjectValue:@"One"];
    user(^{ arrow(combo, WM_LBUTTONUP); [combo removeFromSuperview]; });
    arrow(combo, WM_LBUTTONDOWN);
    menu_pump();
    ASSERT_EQ(open_menus(), 0);
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    end_program(p);
}

/* A press in the text is the field's, and so is its menu */
static void test_win32_menus_combo_box_text(void) {
    Program p = make_program(YES);
    NSComboBox *combo = add_combo(p);
    HWND edit = parts_of(combo).hwndItem;
    control_mouse(edit, 200, 5, WM_LBUTTONDOWN, MK_LBUTTON);
    control_mouse(edit, 200, 5, WM_LBUTTONUP, 0);
    menu_pump();
    ASSERT_TRUE(open_menus() == 0 && !dropped(combo) && GetFocus() == edit);
    ASSERT_TRUE(logged(@[]));
    __block NSString *rows = nil;
    user(^{ rows = rows_of(0); });
    control_mouse(edit, 5, 5, WM_RBUTTONDOWN, MK_RBUTTON);
    control_mouse(edit, 5, 5, WM_RBUTTONUP, 0);
    ASSERT_TRUE([rows hasSuffix:@"Select All"]);
    end_program(p);
}

static void test_win32_menus_combo_box_switched_off(void) {
    Program p = make_program(NO);
    NSComboBox *combo = add_combo(p);
    arrow(combo, WM_LBUTTONDOWN);
    arrow(combo, WM_LBUTTONUP);
    ASSERT_TRUE(dropped(combo) && open_menus() == 0);
    SendMessageW(control_of(combo), CB_SHOWDROPDOWN, FALSE, 0);
    menu_pump();
    ASSERT_TRUE(logged(@[ @"will open", @"will close" ]));
    end_program(p);
}

/* --- Text --- */

static void right_click(HWND control) {
    control_mouse(control, 20, 8, WM_RBUTTONDOWN, MK_RBUTTON);
    control_mouse(control, 20, 8, WM_RBUTTONUP, 0);
}

static void test_win32_menus_text_field(void) {
    Program p = make_program(YES);
    [p.window makeFirstResponder:p.text];
    HWND edit = control_of(p.field);
    SendMessageW(edit, EM_SETSEL, 3, 3);
    __block NSString *rows = nil;
    __block BOOL native = YES;
    __block RECT menu;
    user(^{
        rows = rows_of(0);
        native = native_menu();
        menu = menu_rect(0);
        click_row(0, 7);
    });
    right_click(edit);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "!Undo,-,!Cut,!Copy,Paste,!Delete,-,Select All");
    ASSERT_TRUE(!native);
    RECT r = screen_rect(edit);
    ASSERT_TRUE(menu.left >= r.left + 10 && menu.left <= r.left + 40);
    /* the click gave it the focus, and the command selected the text, which can be deleted now */
    ASSERT_TRUE(GetFocus() == edit && p.window.firstResponder == p.field);
    ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(0, 10));
    user(^{
        rows = rows_of(0);
        click_row(0, 5);
    });
    right_click(edit);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "!Undo,-,Cut,Copy,Paste,Delete,-,Select All");
    ASSERT_STR_EQ(p.field.stringValue.UTF8String, "");
    menu_pump();
    /* by the keys: below the field, and the first command which is possible has the focus frame */
    __block int focused = -2;
    user(^{
        focused = (int)menu_view(0).focusedRow;
        menu = menu_rect(0);
        user_key(p.window, UserKeyReturn, 0);
    });
    SendMessageW(edit, WM_CONTEXTMENU, (WPARAM)edit, -1);
    ASSERT_EQ(focused, 0);
    ASSERT_TRUE(menu.top >= r.top + 10 && abs((int)menu.left - (int)r.left) < 12);
    ASSERT_STR_EQ(p.field.stringValue.UTF8String, "some words"); /* it was Undo */
    ASSERT_TRUE(!native_menu());
    end_program(p);
}

static void test_win32_menus_text_view(void) {
    Program p = make_program(YES);
    HWND edit = control_of(p.text);
    __block NSString *rows = nil;
    __block RECT menu;
    __block int focused = -2;
    user(^{
        rows = rows_of(0);
        click_row(0, 7);
    });
    right_click(edit);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "!Undo,-,!Cut,!Copy,Paste,!Delete,-,Select All");
    ASSERT_EQ((int)p.text.selectedRange.length, 10);
    ASSERT_TRUE(GetFocus() == edit);
    /* the keys for it: at the caret */
    user(^{
        rows = rows_of(0);
        focused = (int)menu_view(0).focusedRow;
        menu = menu_rect(0);
        click_row(0, 5);
    });
    SendMessageW(edit, WM_CONTEXTMENU, (WPARAM)edit, -1);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "!Undo,-,Cut,Copy,Paste,Delete,-,Select All");
    ASSERT_EQ(focused, 2);
    RECT r = screen_rect(edit);
    ASSERT_TRUE(menu.top > r.top + 8 && menu.top < r.top + 40 && menu.left < r.left + 120);
    ASSERT_STR_EQ(p.text.string.UTF8String, "");
    /* text which can't be edited can be copied */
    p.text.string = @"fixed";
    p.text.editable = NO;
    [p.text selectAll:nil];
    user(^{ rows = rows_of(0); });
    right_click(edit);
    ASSERT_STR_EQ(rows.UTF8String ?: "none", "!Undo,-,!Cut,Copy,Paste,!Delete,-,Select All");
    end_program(p);
}

static void test_win32_menus_own_menu_of_a_text(void) {
    Program p = make_program(YES);
    NSMenu *own = [[NSMenu alloc] initWithTitle:@"Own"];
    add(own, @"Mine", p.target);
    p.field.menu = own;
    p.text.menu = own;
    __block NSString *rows = nil;
    for (NSView *view in @[ p.field, p.text ]) {
        rows = nil;
        user(^{ rows = rows_of(0); });
        right_click(control_of(view));
        menu_pump();
        ASSERT_STR_EQ(rows.UTF8String ?: "none", "Mine");
    }
    end_program(p);
}

/* A window which takes every secondary click, whatever is under the pointer: for a menu of its own, or for nothing */
@interface CRWinMenusTakingWindow : NSWindow
@property (nonatomic, strong) NSMenu *ownMenu;
@property (nonatomic, assign) int taken;
@end
@implementation CRWinMenusTakingWindow
- (void)sendEvent:(NSEvent *)event {
    if (event.type != NSEventTypeRightMouseDown) {
        [super sendEvent:event];
        return;
    }
    self.taken++;
    if (self.ownMenu) [NSMenu popUpContextMenu:self.ownMenu withEvent:event forView:self.contentView];
}
@end

static void test_win32_menus_window_takes_the_click_on_a_text(void) {
    Program p = make_program(YES);
    CRWinMenusTakingWindow *window =
        [[CRWinMenusTakingWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    window.releasedWhenClosed = NO;
    [p.field removeFromSuperview];
    [p.text removeFromSuperview];
    [window.contentView addSubview:p.field];
    [window.contentView addSubview:p.text];
    render_make_key(window);
    menu_pump();
    NSMenu *own = [[NSMenu alloc] initWithTitle:@"Own"];
    add(own, @"Of the window", p.target);
    int taken = 0;
    for (NSView *view in @[ p.field, p.text ]) {
        for (NSMenu *menu in @[ own, NSNull.null ]) {
            window.ownMenu = (id)menu == NSNull.null ? nil : menu;
            __block NSString *atPress = nil, *atRelease = nil;
            user(^{ atPress = rows_of(0); });
            control_mouse(control_of(view), 20, 8, WM_RBUTTONDOWN, MK_RBUTTON);
            menu_pump();
            ASSERT_EQ(window.taken, ++taken);
            ASSERT_STR_EQ(atPress.UTF8String ?: "none", window.ownMenu ? "Of the window" : "");
            /* the text doesn't open its menu at the release either */
            user(^{ atRelease = rows_of(0); });
            control_mouse(control_of(view), 20, 8, WM_RBUTTONUP, 0);
            menu_pump();
            ASSERT_STR_EQ(atRelease.UTF8String ?: "none", "");
        }
    }
    [window close];
    end_program(p);
}

/* --- Status items --- */

static struct {
    UINT number;
    HWND window;
    BOOL there;
} g_bar;

static WINBOOL bar_call(DWORD message, void *pointer) {
    NOTIFYICONDATAW *data = pointer;
    if (message == NIM_ADD) {
        g_bar.number = data->uID;
        g_bar.window = data->hWnd;
        g_bar.there = YES;
    }
    if (message == NIM_DELETE) g_bar.there = NO;
    return TRUE;
}

/* Where the icon is; empty: the system does not know it */
static RECT g_icon;
static HRESULT icon_rect(const void *pointer, RECT *rect) {
    const NOTIFYICONIDENTIFIER *icon = pointer;
    if (icon->hWnd != g_bar.window || icon->uID != g_bar.number || IsRectEmpty(&g_icon)) return E_FAIL;
    *rect = g_icon;
    return S_OK;
}

static void bar_event(UINT event, int x, int y) {
    SendMessageW(g_bar.window, CR_WM_STATUS, MAKEWPARAM(x, y), MAKELPARAM(event, g_bar.number));
}

static NSStatusItem *status_item(CRWinMenusTarget *target) {
    NSStatusItem *item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Status"];
    menu.delegate = target;
    add(menu, @"First", target);
    NSMenu *more = add_menu(menu, @"More");
    add(more, @"Deep", target);
    add(menu, @"Last", target);
    item.menu = menu;
    return item;
}

static void test_win32_menus_status_item(void) {
    WINBOOL (*real)(DWORD, void *) = _cr_win32_notify_icon;
    HRESULT (*realRect)(const void *, RECT *) = _cr_win32_notify_icon_rect;
    Program p = make_program(YES);
    _cr_win32_notify_icon = bar_call;
    _cr_win32_notify_icon_rect = icon_rect;
    SetRectEmpty(&g_icon);
    @autoreleasepool {
        NSStatusItem *item = status_item(p.target);
        ASSERT_TRUE(item.visible);
        NSUInteger windows = NSApp.windows.count;
        NSWindow *key = NSApp.keyWindow;
        __block NSString *rows = nil;
        __block RECT menu;
        __block BOOL native = YES, active = NO, listed = YES;
        user(^{
            rows = rows_of(0);
            menu = menu_rect(0);
            native = native_menu();
            HWND owner = _cr_win32_window_hwnd([_CRPopupSession currentSession].owner);
            active = owner && GetForegroundWindow() == owner && GetActiveWindow() == owner; /* so a press elsewhere ends it */
            listed = NSApp.windows.count != windows;
            click_row(0, 1);
            click_row(1, 0);
        });
        bar_event(WM_CONTEXTMENU, 300, 200);
        ASSERT_STR_EQ(rows.UTF8String ?: "none", "First,More,Last");
        ASSERT_TRUE(!native);
        ASSERT_TRUE(active);
        ASSERT_TRUE(!listed);
        ASSERT_TRUE(menu.left == 300 && menu.top == 200);
        ASSERT_TRUE(logged(@[ @"update Status", @"open Status", @"close Status", @"do Deep" ]));
        ASSERT_TRUE(key == p.window);
        /* a press in another window makes that the active one */
        __block int left = -1;
        user(^{
            SetForegroundWindow(_cr_win32_window_hwnd(p.window));
            left = open_menus();
        });
        bar_event(WM_CONTEXTMENU, 300, 200);
        ASSERT_EQ(left, 0);
        ASSERT_TRUE(logged(@[ @"update Status", @"open Status", @"close Status" ]));
        /* by the keys: the first row has the focus frame */
        __block int focused = -2;
        user(^{
            focused = (int)menu_view(0).focusedRow;
            if (focused < 0) user_key([_CRPopupSession currentSession].owner, UserKeyDown, 0);
            user_key([_CRPopupSession currentSession].owner, UserKeyReturn, 0);
        });
        bar_event(NIN_KEYSELECT, 300, 200);
        ASSERT_EQ(focused, 0);
        ASSERT_STR_EQ([g_told.lastObject UTF8String], "do First");
        [g_told removeAllObjects];
        ASSERT_EQ((int)NSApp.windows.count, (int)windows);
        /* it does not cover the icon, wherever the click was: below it at the upper edge of the screen, else above it */
        MONITORINFO monitor = { .cbSize = sizeof(monitor) };
        POINT zero = { 0, 0 };
        GetMonitorInfoW(MonitorFromPoint(zero, MONITOR_DEFAULTTOPRIMARY), &monitor);
        for (int i = 0; i < 2; i++) {
            int y = i ? monitor.rcMonitor.bottom - 28 : monitor.rcMonitor.top + 4;
            SetRect(&g_icon, 300, y, 324, y + 24);
            memset(&menu, 0, sizeof(menu));
            user(^{ menu = menu_rect(0); });
            bar_event(WM_CONTEXTMENU, 310, y + 10);
            ASSERT_TRUE(menu.bottom > menu.top);
            ASSERT_TRUE(i ? menu.bottom <= g_icon.top : menu.top >= g_icon.bottom);
        }
        [[NSStatusBar systemStatusBar] removeStatusItem:item];
    }
    menu_pump();
    ASSERT_TRUE(!g_bar.there);
    _cr_win32_notify_icon = real;
    _cr_win32_notify_icon_rect = realRect;
    end_program(p);
}

/* --- The search field --- */

static NSTextField *field_in(NSView *view) {
    for (NSView *child in view.subviews) {
        if ([child isKindOfClass:[NSTextField class]]) return (NSTextField *)child;
        NSTextField *found = field_in(child);
        if (found) return found;
    }
    return nil;
}

/* Control+Shift and the key of "/" on a US keyboard */
static void search_key(Program p) {
    HWND hwnd = _cr_win32_window_hwnd(p.window);
    user_hold(NSEventModifierFlagControl | NSEventModifierFlagShift);
    SendMessageW(GetFocus() ?: hwnd, WM_KEYDOWN, VK_OEM_2, 1 | (0x35 << 16));
    SendMessageW(GetFocus() ?: hwnd, WM_KEYUP, VK_OEM_2, 1 | (0x35 << 16) | (LPARAM)0xC0000000);
    user_hold(0);
}

/* What a US and a Russian keyboard type with the keys of "a" and "/" */
static BOOL g_russian;
static int layout(UINT virtualKey, UINT scanCode, const BYTE *state, WCHAR *text, int size) {
    (void)scanCode;
    if (size < 1) return 0;
    BOOL shift = (state[VK_SHIFT] & 0x80) != 0;
    if (virtualKey == 'A') text[0] = g_russian ? (shift ? 0x0424 : 0x0444) : (shift ? 'A' : 'a');
    else if (virtualKey == VK_OEM_2) text[0] = g_russian ? (shift ? ',' : '.') : (shift ? '?' : '/');
    else return 0;
    return 1;
}

static NSTextField *open_search(Program p) {
    _cr_win32_layout_translate = layout;
    search_key(p);
    _cr_win32_layout_translate = NULL;
    menu_pump();
    return field_in(menu_view(0));
}

static void test_win32_menus_search_shortcut(void) {
    for (int i = 0; i < 2; i++) {
        g_russian = i == 1;
        Program p = make_program(YES);
        NSTextField *field = open_search(p);
        ASSERT_TRUE(field != nil);
        ASSERT_TRUE(menu_view(0).window.firstResponder == field);
        end_program(p);
    }
    g_russian = NO;
}

/* What a popup shows, 0xAARRGGBB: a transparent one is given to the system as it is, the other one is on the screen */
static uint32_t shown_pixel(NSWindow *window, int x, int y) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    if (w->layered) return image_px(w->back, x, y);
    HDC dc = GetDC(w->hwnd);
    COLORREF v = GetPixel(dc, x, y);
    ReleaseDC(w->hwnd, dc);
    return 0xff000000u | (uint32_t)GetRValue(v) << 16 | (uint32_t)GetGValue(v) << 8 | GetBValue(v);
}

/* How many pixels of the field are not of the colour beside it */
static int marks_in(NSTextField *field) {
    RECT r;
    GetClientRect(control_of(field), &r);
    MapWindowPoints(control_of(field), _cr_win32_window_hwnd(field.window), (POINT *)&r, 2);
    uint32_t beside = shown_pixel(field.window, r.right + 3, r.top + 2);
    int count = 0;
    for (int y = r.top; y < r.bottom; y++) {
        for (int x = r.left; x < r.right; x++) count += shown_pixel(field.window, x, y) != beside;
    }
    return count;
}

/* The field has the background of the box which is drawn around it, in every style, and shows the placeholder drawn there */
static void test_win32_menus_search_field_is_see_through(void) {
    for (int style = 0; style < 4; style++) {
        Program p = make_program(YES);
        NSApp.appearance = [NSAppearance appearanceNamed:style & 1 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        CRSetModernMenuTransparencyEnabled(style < 2);
        menu_pump();
        NSTextField *field = open_search(p);
        ASSERT_TRUE(field != nil);
        HWND edit = control_of(field);
        RECT r;
        GetClientRect(edit, &r);
        int all = r.right * r.bottom, empty = marks_in(field);
        if (empty <= 60 || empty > all / 3) fprintf(stderr, "  style %d: %d marks of %d\n", style, empty, all);
        ASSERT_TRUE(empty > 60); /* the placeholder, not only the caret */
        ASSERT_TRUE(empty < all / 3);
        /* a space has no marks but the caret */
        SetWindowTextW(edit, L" ");
        menu_pump();
        int blank = marks_in(field);
        if (blank > 40) fprintf(stderr, "  style %d: %d marks of %d with a space\n", style, blank, all);
        ASSERT_TRUE(blank <= 40);
        SetWindowTextW(edit, L"new words");
        menu_pump();
        int text = marks_in(field);
        ASSERT_TRUE(text > 60 && text < all / 3);
        end_program(p);
        NSApp.appearance = nil;
        menu_pump();
    }
}

/* --- A contrast theme --- */

static int g_contrast;
static int contrast_of_the_test(void) { return g_contrast; }

/* The colours of the system, 0x00BBGGRR: a different one for each which is asked for */
static unsigned long colour_of_the_test(int index) {
    switch (index) {
        case COLOR_WINDOW: return RGB(0, 0, 16);
        case COLOR_WINDOWTEXT: return RGB(255, 255, 0);
        case COLOR_BTNFACE: return RGB(48, 48, 48);
        case COLOR_BTNTEXT: return RGB(255, 144, 255);
        case COLOR_GRAYTEXT: return RGB(32, 192, 32);
        case COLOR_HIGHLIGHT: return RGB(0, 240, 255);
        case COLOR_HIGHLIGHTTEXT: return RGB(96, 0, 0);
        default: return RGB(255, 0, 0);
    }
}

static void settings_changed(Program p, UINT message) {
    SendMessageW(_cr_win32_window_hwnd(p.window), message, message == WM_SETTINGCHANGE ? SPI_SETHIGHCONTRAST : 0, 0);
    menu_pump();
}

static void check_contrast_theme(Program p) {
    ASSERT_TRUE(!_CRModernMenuHasContrast());
    NSTextField *field = open_search(p);
    ASSERT_TRUE(field != nil);
    /* it is switched on while a menu is open */
    g_contrast = 1;
    settings_changed(p, WM_SETTINGCHANGE);
    ASSERT_EQ(open_menus(), 0);
    ASSERT_TRUE(_CRModernMenuHasContrast());
    const _CRModernMenuColors c = *_CRModernMenuColorsFor(NO);
    ASSERT_EQ(c.menuBackground, 0xFF000010u);
    ASSERT_EQ(c.barBackground, 0xFF000010u);
    ASSERT_EQ(c.text, 0xFFFF90FFu);
    ASSERT_EQ(c.symbol, 0xFFFF90FFu);
    ASSERT_EQ(c.secondary, 0xFFFFFF00u);
    ASSERT_EQ(c.disabled, 0xFF20C020u);
    ASSERT_EQ(c.highlight, 0xFF00F0FFu);
    ASSERT_EQ(c.highlightText, 0xFF600000u);
    ASSERT_EQ(c.plainBorder, 0xFFFFFF00u);
    ASSERT_EQ(c.separator, 0xFFFFFF00u);
    ASSERT_EQ(c.focusOuter, 0xFFFFFF00u);
    ASSERT_EQ(c.focusInner, 0xFF000010u);
    ASSERT_EQ(c.fieldBackground, 0xFF303030u);
    ASSERT_EQ(c.fieldText, 0xFFFF90FFu);
    ASSERT_EQ(c.fieldBorder, 0xFFFF90FFu);
    ASSERT_EQ(c.fieldPlaceholder, 0xFF20C020u);
    ASSERT_EQ(c.marker, 0xFF00F0FFu);

    /* on the screen: the bar, the border of a menu, what is behind the text of the field */
    _CRModernMenuBarView *bar = [p.window _modernMenu].bar;
    ASSERT_EQ(shown_pixel(p.window, (int)bar.frame.size.width - 3, 3), 0xFF000010u);
    field = open_search(p);
    ASSERT_TRUE(field != nil);
    NSWindow *popup = menu_view(0).window;
    ASSERT_TRUE(!_cr_win32_window_peer(popup)->layered);
    ASSERT_EQ(shown_pixel(popup, 0, 0), 0xFFFFFF00u);
    ASSERT_EQ(shown_pixel(popup, 1, 1), 0xFFFFFF00u);
    ASSERT_EQ(shown_pixel(popup, 2, 2), 0xFF000010u);
    RECT r;
    GetClientRect(control_of(field), &r);
    MapWindowPoints(control_of(field), _cr_win32_window_hwnd(popup), (POINT *)&r, 2);
    ASSERT_EQ(shown_pixel(popup, r.right - 2, r.top + 2), 0xFF303030u);

    /* and off */
    g_contrast = 0;
    settings_changed(p, WM_SYSCOLORCHANGE);
    ASSERT_EQ(open_menus(), 0);
    ASSERT_TRUE(!_CRModernMenuHasContrast());
}

static void test_win32_menus_contrast_theme(void) {
    int (*contrast)(void) = _cr_system_high_contrast;
    unsigned long (*colour)(int) = _cr_system_color;
    Program p = make_program(YES);
    _cr_system_high_contrast = contrast_of_the_test;
    _cr_system_color = colour_of_the_test;
    check_contrast_theme(p);
    g_contrast = 0;
    _cr_system_high_contrast = contrast;
    _cr_system_color = colour;
    _CRWin32ThemeChanged();
    end_program(p);
}

/* The mouse at the left edge of a character of the field, and dx beside it */
static void at_character(NSTextField *field, int index, int dx, UINT message, WPARAM held) {
    HWND edit = control_of(field);
    LRESULT at = SendMessageW(edit, EM_POSFROMCHAR, (WPARAM)index, 0);
    control_mouse(edit, (short)LOWORD(at) + dx, (short)HIWORD(at) + 5, message, held);
}

static void test_win32_menus_search_field_mouse(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Program p = make_program(YES);
        CRSetModernMenuTransparencyEnabled(transparent);
        HWND focus = GetFocus();
        NSTextField *field = open_search(p);
        ASSERT_TRUE(field != nil);
        HWND edit = control_of(field);
        SetWindowTextW(edit, L"alpha beta gamma");
        menu_pump();
        /* a press puts the caret between the characters, where it is nearest */
        at_character(field, 3, 1, WM_LBUTTONDOWN, MK_LBUTTON);
        at_character(field, 3, 1, WM_LBUTTONUP, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(3, 3));
        at_character(field, 4, -1, WM_LBUTTONDOWN, MK_LBUTTON);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(4, 4));
        /* a drag selects, in both directions and beyond the field */
        at_character(field, 8, 0, WM_MOUSEMOVE, MK_LBUTTON);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(4, 8));
        at_character(field, 1, 0, WM_MOUSEMOVE, MK_LBUTTON);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(1, 4));
        control_mouse(edit, 2000, 5, WM_MOUSEMOVE, MK_LBUTTON);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(4, 16));
        control_mouse(edit, 2000, 5, WM_LBUTTONUP, 0);
        ASSERT_EQ(open_menus(), 1);
        at_character(field, 2, 0, WM_MOUSEMOVE, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(4, 16));
        /* with Shift the selection goes from where it began */
        user_hold(NSEventModifierFlagShift);
        at_character(field, 6, 0, WM_LBUTTONDOWN, MK_LBUTTON | MK_SHIFT);
        at_character(field, 6, 0, WM_LBUTTONUP, MK_SHIFT);
        user_hold(0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(4, 6));
        /* a double click selects a word, a drag after it by words */
        at_character(field, 8, 0, WM_LBUTTONDOWN, MK_LBUTTON);
        at_character(field, 8, 0, WM_LBUTTONUP, 0);
        at_character(field, 8, 0, WM_LBUTTONDOWN, MK_LBUTTON);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(6, 10));
        at_character(field, 13, 0, WM_MOUSEMOVE, MK_LBUTTON);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(6, 16));
        at_character(field, 13, 0, WM_LBUTTONUP, 0);
        /* the owner is still the active window, and typing replaces what is selected */
        ASSERT_TRUE(GetFocus() == focus && GetActiveWindow() == _cr_win32_window_hwnd(p.window));
        PostMessageW(focus, WM_KEYDOWN, 'X', 1 | (0x2d << 16));
        menu_pump();
        ASSERT_STR_EQ(field.stringValue.UTF8String, "alpha x");
        ASSERT_STR_EQ(p.field.stringValue.UTF8String, "some words");
        /* a surrogate pair stays whole */
        SetWindowTextW(edit, L"\xD83D\xDE00z");
        at_character(field, 2, -1, WM_LBUTTONDOWN, MK_LBUTTON);
        at_character(field, 2, -1, WM_LBUTTONUP, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(2, 2));
        end_program(p);
    }
}

/* A click as the system sends it: to the owner, which has the capture. Its window is told of no double click, only of two
   presses. */
static void click_character(NSTextField *field, int index, int dx) {
    HWND edit = control_of(field), owner = GetCapture();
    LRESULT at = SendMessageW(edit, EM_POSFROMCHAR, (WPARAM)index, 0);
    POINT p = { (short)LOWORD(at) + dx, (short)HIWORD(at) + 5 };
    MapWindowPoints(edit, owner, &p, 1);
    PostMessageW(owner, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(p.x, p.y));
    PostMessageW(owner, WM_LBUTTONUP, 0, MAKELPARAM(p.x, p.y));
    menu_pump();
}

static void test_win32_menus_search_field_double_click(void) {
    for (int transparent = 0; transparent < 2; transparent++) {
        Program p = make_program(YES);
        CRSetModernMenuTransparencyEnabled(transparent);
        NSTextField *field = open_search(p);
        ASSERT_TRUE(field != nil);
        HWND edit = control_of(field), owner = _cr_win32_window_hwnd(p.window);
        ASSERT_TRUE(GetCapture() == owner && !(GetClassLongPtrW(owner, GCL_STYLE) & CS_DBLCLKS));
        SetWindowTextW(edit, L"alpha beta gamma");
        menu_pump();
        click_character(field, 8, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(8, 8));
        click_character(field, 8, 1);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(6, 10));
        /* the third press is one of its own, as in the system's fields */
        click_character(field, 8, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(8, 8));
        /* two presses at different places are no double click */
        click_character(field, 2, 0);
        click_character(field, 13, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(13, 13));
        /* nor are two with too much time between them (the first one is made older) */
        click_character(field, 3, 0);
        _cr_win32_window_peer(field.window)->clickTime -= GetDoubleClickTime() + 1;
        click_character(field, 3, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(3, 3));
        click_character(field, 3, 0);
        ASSERT_EQ((int)selection_of(edit), (int)MAKELONG(0, 5));
        ASSERT_EQ(open_menus(), 1);
        end_program(p);
    }
}

/* An input method, whose messages come to the window which has the focus */
static NSString *g_composed, *g_composedResult;
static int g_composedCursor;
static NSString *composition(HWND hwnd, BOOL result, int *cursor) {
    (void)hwnd;
    *cursor = result ? 0 : g_composedCursor;
    return result ? g_composedResult : g_composed;
}

static HIMC context_of(HWND hwnd) {
    HIMC context = ImmGetContext(hwnd);
    if (context) ImmReleaseContext(hwnd, context);
    return context;
}

static LONG asked_caret(HWND hwnd) {
    IMECHARPOSITION position = { .dwSize = sizeof(position) };
    if (!SendMessageW(hwnd, WM_IME_REQUEST, IMR_QUERYCHARPOSITION, (LPARAM)&position)) return -1;
    return position.pt.x;
}

static void test_win32_menus_search_field_input_method(void) {
    NSString *(*real)(HWND, BOOL, int *) = _cr_win32_composition_text;
    _cr_win32_composition_text = composition;
    for (int transparent = 0; transparent < 2; transparent++) {
        Program p = make_program(YES);
        CRSetModernMenuTransparencyEnabled(transparent);
        HWND focus = GetFocus();
        HIMC own = context_of(focus);
        NSTextField *field = open_search(p);
        ASSERT_TRUE(field != nil);
        _CRModernMenuSearchBar *bar = (_CRModernMenuSearchBar *)field.superview;
        ASSERT_TRUE(bar.shownPlaceholder != nil);
        ASSERT_TRUE(context_of(focus) == own || !own);
        LONG before = asked_caret(focus);
        RECT edit = screen_rect(control_of(field));
        ASSERT_TRUE(before >= edit.left && before < edit.left + 10);
        /* what is composed shows in the field, but is not its text yet */
        SendMessageW(focus, WM_IME_STARTCOMPOSITION, 0, 0);
        ASSERT_TRUE(bar.shownPlaceholder == nil);
        menu_pump();
        int nothing = marks_in(field);
        g_composed = @"nihon";
        g_composedCursor = 5;
        SendMessageW(focus, WM_IME_COMPOSITION, 'n', GCS_COMPSTR | GCS_CURSORPOS);
        menu_pump();
        ASSERT_TRUE(marks_in(field) > nothing + 30);
        ASSERT_STR_EQ(field.stringValue.UTF8String, "");
        LONG after = asked_caret(focus);
        ASSERT_TRUE(after > before + 20);
        g_composedCursor = 0;
        SendMessageW(focus, WM_IME_COMPOSITION, 'n', GCS_COMPSTR | GCS_CURSORPOS);
        ASSERT_EQ((int)asked_caret(focus), (int)before);
        /* the result replaces it, and goes to nobody else */
        g_composed = nil;
        g_composedResult = @"\u65e5\u672c";
        SendMessageW(focus, WM_IME_COMPOSITION, 0, GCS_RESULTSTR);
        SendMessageW(focus, WM_IME_ENDCOMPOSITION, 0, 0);
        menu_pump();
        ASSERT_STR_EQ(field.stringValue.UTF8String, "\u65e5\u672c");
        ASSERT_STR_EQ(p.field.stringValue.UTF8String, "some words");
        /* one which is given up leaves the text; what was selected is replaced */
        SetWindowTextW(control_of(field), L"");
        SendMessageW(focus, WM_IME_STARTCOMPOSITION, 0, 0);
        g_composed = @"x";
        SendMessageW(focus, WM_IME_COMPOSITION, 'x', GCS_COMPSTR);
        SendMessageW(focus, WM_IME_COMPOSITION, 0, 0);
        SendMessageW(focus, WM_IME_ENDCOMPOSITION, 0, 0);
        ASSERT_STR_EQ(field.stringValue.UTF8String, "");
        ASSERT_TRUE(bar.shownPlaceholder != nil);
        SetWindowTextW(control_of(field), L"one two");
        SendMessageW(control_of(field), EM_SETSEL, 0, 4);
        SendMessageW(focus, WM_IME_STARTCOMPOSITION, 0, 0);
        ASSERT_STR_EQ(field.stringValue.UTF8String, "two");
        /* closed while something is composed */
        SendMessageW(focus, WM_IME_COMPOSITION, 'x', GCS_COMPSTR);
        [[_CRPopupSession currentSession] end];
        menu_pump();
        ASSERT_TRUE(context_of(focus) == own);
        ASSERT_STR_EQ(p.field.stringValue.UTF8String, "some words");
        /* the letters choose rows in a menu without a field */
        __block HIMC inMenu = own;
        user(^{ inMenu = context_of(GetFocus()); });
        right_click(focus);
        ASSERT_TRUE(inMenu == NULL);
        ASSERT_TRUE(context_of(focus) == own);
        end_program(p);
    }
    g_composed = g_composedResult = nil;
    _cr_win32_composition_text = real;
}

/* --- Switched off --- */

static void test_win32_menus_switched_off(void) {
    Program p = make_program(NO);
    HWND combo = control_of(p.popup);
    press_control(combo);
    ASSERT_TRUE(SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0) != 0);
    ASSERT_EQ(open_menus(), 0);
    SendMessageW(combo, CB_SHOWDROPDOWN, FALSE, 0);
    menu_pump();
    __block BOOL native = NO;
    __block int modern = -1;
    user(^{
        native = native_menu();
        modern = open_menus();
    });
    SendMessageW(control_of(p.text), WM_CONTEXTMENU, (WPARAM)control_of(p.text), MAKELPARAM(300, 200));
    ASSERT_TRUE(native);
    ASSERT_EQ(modern, 0);
    end_program(p);
}

void run_win32_menus_tests(void) {
    RUN_TEST(test_win32_menus_popup_button);
    RUN_TEST(test_win32_menus_popup_button_press_drag_release);
    RUN_TEST(test_win32_menus_popup_button_by_a_key);
    RUN_TEST(test_win32_menus_pull_down_button);
    RUN_TEST(test_win32_menus_combo_box);
    RUN_TEST(test_win32_menus_combo_box_press_drag_release);
    RUN_TEST(test_win32_menus_combo_box_by_a_key);
    RUN_TEST(test_win32_menus_combo_box_whose_items_change);
    RUN_TEST(test_win32_menus_combo_box_text);
    RUN_TEST(test_win32_menus_combo_box_switched_off);
    RUN_TEST(test_win32_menus_text_field);
    RUN_TEST(test_win32_menus_text_view);
    RUN_TEST(test_win32_menus_own_menu_of_a_text);
    RUN_TEST(test_win32_menus_window_takes_the_click_on_a_text);
    RUN_TEST(test_win32_menus_status_item);
    RUN_TEST(test_win32_menus_search_shortcut);
    RUN_TEST(test_win32_menus_search_field_is_see_through);
    RUN_TEST(test_win32_menus_contrast_theme);
    RUN_TEST(test_win32_menus_search_field_mouse);
    RUN_TEST(test_win32_menus_search_field_double_click);
    RUN_TEST(test_win32_menus_search_field_input_method);
    RUN_TEST(test_win32_menus_switched_off);
}
