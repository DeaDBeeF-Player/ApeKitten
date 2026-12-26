/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The dark mode of Windows while the program runs: the user changes the setting (a value of the registry, here one of a key
 * of the test's own) and the windows are told of it by WM_SETTINGCHANGE. Suite "win32_dark".
 */
#ifdef _WIN32

#import <Cocoa/Cocoa.h>
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "test_harness.h"
#include <stdlib.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

#define PERSONALIZE L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"

/* --- The setting of the system --- */

static HKEY g_settings; /* what HKEY_CURRENT_USER is while a test runs */
static WCHAR g_settings_name[64];

static void write_setting(BOOL dark) {
    DWORD light = !dark;
    RegSetKeyValueW(g_settings, PERSONALIZE, L"AppsUseLightTheme", REG_DWORD, &light, sizeof(light));
}

static BOOL begin_settings(BOOL dark) {
    wsprintfW(g_settings_name, L"Software\\ApeKittenTests-%lu", (unsigned long)GetCurrentProcessId());
    if (RegCreateKeyExW(HKEY_CURRENT_USER, g_settings_name, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &g_settings, NULL)) return NO;
    write_setting(dark);
    if (RegOverridePredefKey(HKEY_CURRENT_USER, g_settings)) return NO;
    _crb_set_appearance(-1);
    _CRWin32ThemeChanged();
    return YES;
}

static void end_settings(void) {
    RegOverridePredefKey(HKEY_CURRENT_USER, NULL);
    RegCloseKey(g_settings);
    RegDeleteTreeW(HKEY_CURRENT_USER, g_settings_name);
    _crb_set_appearance(0); /* (as the other tests expect it) */
    _CRWin32ThemeChanged();
}

/* The user changes the setting: every window gets the message */
static void user_chooses(NSWindow *window, BOOL dark) {
    write_setting(dark);
    SendMessageW(_cr_win32_window_hwnd(window), WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
    _CRPlatformPumpMainLoop(100);
}

/* --- Helpers --- */

static NSWindow *new_window(int width, int height) {
    [NSApplication sharedApplication];
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

static HWND native_of(NSView *view) {
    return _cr_win32_view([view _peer])->hwnd;
}

/* A pixel of a window on the screen, from its top left corner with the frame */
static COLORREF pixel(HWND hwnd, int x, int y) {
    HDC dc = GetWindowDC(hwnd);
    COLORREF c = GetPixel(dc, x, y);
    ReleaseDC(hwnd, dc);
    return c;
}

static BOOL near_colour(COLORREF c, CRThemeRGB want) {
    return c != CLR_INVALID && abs((int)GetRValue(c) - (int)(want.r * 255)) <= 2 &&
           abs((int)GetGValue(c) - (int)(want.g * 255)) <= 2 && abs((int)GetBValue(c) - (int)(want.b * 255)) <= 2;
}

/* --- Tests --- */

static void check_title_bar(void) {
    NSWindow *window = new_window(200, 100);
    [window orderFront:nil];
    _CRPlatformPumpMainLoop(50);
    _CRWin32Window *w = _cr_win32_window_peer(window);
    ASSERT_TRUE(!w->titleDark);
    user_chooses(window, YES);
    ASSERT_TRUE(_crb_theme()->dark);
    ASSERT_TRUE(w->titleDark);
    user_chooses(window, NO);
    ASSERT_TRUE(!_crb_theme()->dark);
    ASSERT_TRUE(!w->titleDark);
    [window orderOut:nil];
}

static void test_title_bar_follows_the_setting_at_once(void) {
    ASSERT_TRUE(begin_settings(NO));
    check_title_bar();
    end_settings();
}

static void check_search_field(void) {
    NSWindow *window = new_window(200, 100);
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 40, 150, 24)];
    [window.contentView addSubview:search];
    [window orderFront:nil];
    _CRPlatformPumpMainLoop(100);
    HWND hwnd = native_of(search);
    ASSERT_TRUE(near_colour(pixel(hwnd, 0, 0), _crb_theme()->windowBackground));
    user_chooses(window, NO);
    ASSERT_TRUE(!_crb_theme()->dark);
    ASSERT_TRUE(near_colour(pixel(hwnd, 0, 0), _crb_theme()->windowBackground));
    user_chooses(window, YES);
    ASSERT_TRUE(_crb_theme()->dark);
    ASSERT_TRUE(near_colour(pixel(hwnd, 0, 0), _crb_theme()->windowBackground));
    [window orderOut:nil];
}

static void test_corners_of_a_search_field_follow_the_setting(void) {
    ASSERT_TRUE(begin_settings(YES));
    check_search_field();
    end_settings();
}

void run_win32_dark_tests(void) {
    printf("Win32 dark mode tests\n");
    RUN_TEST(test_title_bar_follows_the_setting_at_once);
    RUN_TEST(test_corners_of_a_search_field_follow_the_setting);
}

#endif /* _WIN32 */
