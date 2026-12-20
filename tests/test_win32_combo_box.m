/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Combo boxes, operated with messages sent to their windows; what they do is what was measured on macOS */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_harness.h"
#undef interface

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(50);
}

@interface CRComboLog : NSObject <NSComboBoxDelegate> {
@public
    NSMutableString *log;
}
- (void)action:(NSComboBox *)sender;
@end

@implementation CRComboLog
- (void)action:(NSComboBox *)sender { [log appendFormat:@"action:%@;", sender.stringValue]; }
- (void)comboBoxSelectionDidChange:(NSNotification *)n { [log appendFormat:@"selection:%ld;",
                                                          (long)[n.object indexOfSelectedItem]]; }
- (void)comboBoxWillPopUp:(NSNotification *)n { (void)n; [log appendString:@"popup;"]; }
- (void)comboBoxWillDismiss:(NSNotification *)n { (void)n; [log appendString:@"dismiss;"]; }
- (void)controlTextDidChange:(NSNotification *)n { (void)n; [log appendString:@"text;"]; }
@end

static void key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

static void test_combo_box(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    CRComboLog *target = [[CRComboLog alloc] init];
    target->log = [NSMutableString string];
    NSComboBox *combo = [[NSComboBox alloc] initWithFrame:NSMakeRect(20, 100, 150, 24)];
    [combo addItemsWithObjectValues:@[ @"44100", @"48000", @"96000" ]];
    combo.target = target;
    combo.action = @selector(action:);
    combo.delegate = target;
    [window.contentView addSubview:combo];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = ((_CRWin32Control *)_cr_win32_view([combo _peer]))->hwnd;
    WCHAR name[32];
    GetClassNameW(hwnd, name, 32);
    ASSERT_TRUE(_wcsicmp(name, L"ComboBox") == 0);
    ASSERT_EQ(SendMessageW(hwnd, CB_GETCOUNT, 0, 0), 3);
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "");
    ASSERT_EQ(combo.indexOfSelectedItem, -1);

    /* by the program: the notification, no action; setting the text leaves the selection */
    [combo selectItemAtIndex:1];
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "48000");
    ASSERT_STR_EQ(target->log.UTF8String, "selection:1;");
    [target->log setString:@""];
    [combo selectItemAtIndex:1];
    combo.stringValue = @"123";
    pump();
    ASSERT_EQ(combo.indexOfSelectedItem, 1);
    ASSERT_STR_EQ(target->log.UTF8String, "");
    ASSERT_STR_EQ([combo.objectValueOfSelectedItem UTF8String], "48000");
    ASSERT_EQ([combo indexOfItemWithObjectValue:@"96000"], 2);
    ASSERT_TRUE([combo indexOfItemWithObjectValue:@"1"] == NSNotFound);
    [combo deselectItemAtIndex:1];
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "");
    ASSERT_EQ(combo.indexOfSelectedItem, -1);

    /* typing and Return */
    ASSERT_TRUE([window makeFirstResponder:combo]);
    pump();
    HWND edit = GetFocus();
    ASSERT_TRUE(edit != hwnd && IsChild(hwnd, edit));
    SendMessageW(edit, WM_CHAR, '8', 0);
    pump();
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "8");
    ASSERT_STR_EQ(target->log.UTF8String, "text;");
    [target->log setString:@""];
    key(edit, VK_RETURN);
    ASSERT_STR_EQ(target->log.UTF8String, "action:8;");
    [target->log setString:@""];

    /* Down opens the list and changes nothing; Escape closes it */
    key(GetFocus(), VK_DOWN);
    ASSERT_TRUE(SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0));
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "8");
    ASSERT_STR_EQ(target->log.UTF8String, "popup;");
    [target->log setString:@""];
    key(GetFocus(), VK_ESCAPE);
    ASSERT_TRUE(!SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0));
    ASSERT_STR_EQ(combo.stringValue.UTF8String, "8");
    ASSERT_STR_EQ(target->log.UTF8String, "dismiss;");
    [target->log setString:@""];

    /* an item picked in the list */
    key(GetFocus(), VK_DOWN);
    key(GetFocus(), VK_DOWN);
    key(GetFocus(), VK_RETURN);
    ASSERT_TRUE(!SendMessageW(hwnd, CB_GETDROPPEDSTATE, 0, 0));
    NSInteger index = combo.indexOfSelectedItem;
    ASSERT_TRUE(index >= 0);
    NSString *text = combo.stringValue;
    ASSERT_STR_EQ(text.UTF8String, [[combo itemObjectValueAtIndex:index] UTF8String]);
    ASSERT_TRUE([target->log rangeOfString:[@"action:" stringByAppendingString:text]].location != NSNotFound);
    ASSERT_TRUE([target->log rangeOfString:@"selection:"].location != NSNotFound);
    [window close];
}

/* Whether some of the text of the combo box's edit is selected (which the system shows also without the focus) */
static BOOL shows_selection(HWND hwnd) {
    COMBOBOXINFO info = { .cbSize = sizeof(info) };
    if (!GetComboBoxInfo(hwnd, &info)) return YES;
    DWORD start = 0, end = 0;
    SendMessageW(info.hwndItem, EM_GETSEL, (WPARAM)&start, (LPARAM)&end);
    return start != end;
}

/* A combo box without the focus shows no selected text, whatever was done to it, enabled or not */
static void test_combo_box_without_focus_selects_nothing(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSComboBox *combo = [[NSComboBox alloc] initWithFrame:NSMakeRect(20, 100, 150, 24)];
    [combo addItemsWithObjectValues:@[ @"44100", @"48000" ]];
    combo.stringValue = @"44100";
    combo.enabled = NO;
    NSTextField *other = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 40, 150, 24)];
    [window.contentView addSubview:combo];
    [window.contentView addSubview:other];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = ((_CRWin32Control *)_cr_win32_view([combo _peer]))->hwnd;
    ASSERT_TRUE(!shows_selection(hwnd));
    [combo selectItemAtIndex:1];
    ASSERT_TRUE(!shows_selection(hwnd));
    combo.stringValue = @"123";
    ASSERT_TRUE(!shows_selection(hwnd));
    combo.frame = NSMakeRect(20, 100, 220, 24);
    pump();
    ASSERT_TRUE(!shows_selection(hwnd));

    /* with the focus the text is selected, and is not when the focus has gone */
    combo.enabled = YES;
    ASSERT_TRUE([window makeFirstResponder:combo]);
    pump();
    ASSERT_TRUE(shows_selection(hwnd));
    ASSERT_TRUE([window makeFirstResponder:other]);
    pump();
    ASSERT_TRUE(!shows_selection(hwnd));
    [window close];
}

void run_win32_combo_box_tests(void) {
    RUN_TEST(test_combo_box);
    RUN_TEST(test_combo_box_without_focus_selects_nothing);
}

#endif /* _WIN32 */
