/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The About panel on Windows (win32/CRAbout.m): its controls are found by their identifiers and read with messages.
 *
 * CR_TEST_SHOTS (a folder): about.png, a picture of the panel with the sample credits, is written there.
 * The current directory is the root of ApeKitten (tests/data/Credits.rtf).
 */
#ifdef _WIN32

#import <Cocoa/Cocoa.h>
#import "win32/test_png.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "test_harness.h"
#include <richedit.h>
#include <stdlib.h>
#include <wchar.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

/* The panel of this process, NULL without one; *count: how many there are */
static HWND find_panel(int *count) {
    HWND found = NULL, hwnd = NULL;
    int n = 0;
    while ((hwnd = FindWindowExW(NULL, hwnd, CR_ABOUT_WINDOW_CLASS, NULL))) {
        DWORD process = 0;
        GetWindowThreadProcessId(hwnd, &process);
        if (process != GetCurrentProcessId()) continue;
        found = hwnd;
        n++;
    }
    if (count) *count = n;
    return found;
}

/* The text of a control of the panel, "(none)" without the control. Line ends of the credits are "\r". */
static const char *control_text(HWND panel, int identifier) {
    HWND control = GetDlgItem(panel, identifier);
    if (!control) return "(none)";
    static WCHAR text[8192];
    static char utf8[32768];
    text[0] = 0;
    if (identifier == CRAboutCreditsID) {
        GETTEXTEX get = { sizeof(text), GT_DEFAULT, 1200, NULL, NULL };
        SendMessageW(control, EM_GETTEXTEX, (WPARAM)&get, (LPARAM)text);
    } else {
        GetWindowTextW(control, text, 8192);
    }
    WideCharToMultiByte(CP_UTF8, 0, text, -1, utf8, sizeof(utf8), NULL, NULL);
    return utf8;
}

/* Is all of the first `needle` of the credits bold? -1: it is not there */
static int is_bold(HWND panel, const WCHAR *needle) {
    HWND edit = GetDlgItem(panel, CRAboutCreditsID);
    static WCHAR text[8192];
    GETTEXTEX get = { sizeof(text), GT_DEFAULT, 1200, NULL, NULL };
    SendMessageW(edit, EM_GETTEXTEX, (WPARAM)&get, (LPARAM)text);
    const WCHAR *at = wcsstr(text, needle);
    if (!at) return -1;
    CHARFORMAT2W format;
    memset(&format, 0, sizeof(format));
    format.cbSize = sizeof(format);
    SendMessageW(edit, EM_SETSEL, (WPARAM)(at - text), (LPARAM)(at - text + (ptrdiff_t)wcslen(needle)));
    SendMessageW(edit, EM_GETCHARFORMAT, SCF_SELECTION, (LPARAM)&format);
    SendMessageW(edit, EM_SETSEL, 0, 0);
    return (format.dwMask & CFM_BOLD) && (format.dwEffects & CFE_BOLD);
}

static void show(NSDictionary *options) {
    [[NSApplication sharedApplication] orderFrontStandardAboutPanelWithOptions:options];
    _CRPlatformPumpMainLoop(100);
}

static void close_panel(void) {
    HWND panel = find_panel(NULL);
    if (panel) SendMessageW(panel, WM_CLOSE, 0, 0);
}

static void test_about_panel_shows_the_options(void) {
    show(@{
        @"ApplicationName" : @"Sample & App",
        @"ApplicationVersion" : @"1.2",
        @"Copyright" : @"Copyright © 2000 Nobody",
        @"CreditSections" : @[ @{@"title" : @"Authors", @"names" : @[ @"Zoë" ]} ],
        @"License" : @"Free."
    });
    int count = 0;
    HWND panel = find_panel(&count);
    ASSERT_EQ(count, 1);
    ASSERT_TRUE(IsWindowVisible(panel));
    ASSERT_STR_EQ(control_text(panel, CRAboutNameID), "Sample & App");
    ASSERT_STR_EQ(control_text(panel, CRAboutVersionID), "Version 1.2");
    ASSERT_STR_EQ(control_text(panel, CRAboutCopyrightID), "Copyright © 2000 Nobody");
    ASSERT_STR_EQ(control_text(panel, CRAboutCreditsID), "Authors\r\r    Zoë\r\rFree.");
    ASSERT_EQ(is_bold(panel, L"Authors"), 1);
    ASSERT_EQ(is_bold(panel, L"Free."), 0);
    ASSERT_TRUE(GetWindowLongPtrW(GetDlgItem(panel, CRAboutCreditsID), GWL_STYLE) & ES_READONLY);
    /* the test program's file has no icon */
    ASSERT_TRUE(!IsWindowVisible(GetDlgItem(panel, CRAboutIconID)));

    /* one panel: asking again shows the same one */
    show(@{@"ApplicationName" : @"Another"});
    ASSERT_TRUE(find_panel(&count) == panel);
    ASSERT_EQ(count, 1);
    close_panel();
    ASSERT_TRUE(!IsWindow(panel));
}

/* Shows the panel with these options: is its icon shown (and has it one)? The panel closed again. */
static BOOL shows_icon(NSDictionary *options) {
    show(options);
    HWND panel = find_panel(NULL);
    HWND icon = panel ? GetDlgItem(panel, CRAboutIconID) : NULL;
    BOOL shown = icon && IsWindowVisible(icon) && SendMessageW(icon, STM_GETICON, 0, 0) != 0;
    close_panel();
    _CRPlatformPumpMainLoop(50);
    return shown;
}

/* As in AppKit, the icon of the panel is the "ApplicationIcon" option, else the application's icon image (the test
   program's file has none of its own) */
static void test_about_panel_shows_the_application_icon(void) {
    NSImage *red = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor redColor] setFill];
        NSRectFill(r);
        return YES;
    }];
    NSImage *before = NSApp.applicationIconImage;
    BOOL fromOption = shows_icon(@{ @"ApplicationName" : @"Icon", @"ApplicationIcon" : red });
    NSApp.applicationIconImage = red;
    BOOL fromApplication = shows_icon(@{ @"ApplicationName" : @"Icon" });
    NSApp.applicationIconImage = before;
    BOOL withoutIcon = shows_icon(@{ @"ApplicationName" : @"Icon" });
    ASSERT_TRUE(fromOption);
    ASSERT_TRUE(fromApplication);
    if (!before) ASSERT_TRUE(!withoutIcon);
}

static void test_about_panel_without_options(void) {
    [[NSApplication sharedApplication] orderFrontStandardAboutPanel:nil];
    _CRPlatformPumpMainLoop(100);
    HWND panel = find_panel(NULL);
    ASSERT_TRUE(panel != NULL);
    ASSERT_STR_EQ(control_text(panel, CRAboutNameID), "apekitten-tests"); /* the program's file */
    ASSERT_TRUE(GetDlgItem(panel, CRAboutVersionID) == NULL);
    ASSERT_TRUE(GetDlgItem(panel, CRAboutCreditsID) == NULL);
    ASSERT_TRUE(GetDlgItem(panel, CRAboutCopyrightID) == NULL);
    PostMessageW(panel, WM_KEYDOWN, VK_ESCAPE, 0);
    _CRPlatformPumpMainLoop(100);
    ASSERT_TRUE(!IsWindow(panel));
}

static void save_picture(HWND hwnd, const char *folder) {
    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    CGContextRef context = CGBitmapContextCreateARGB32((size_t)client.right, (size_t)client.bottom);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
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
    CGImageRelease(image);
    NSString *path = [NSString stringWithFormat:@"%s/about.png", folder];
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
}

/* The credits file has characters outside the BMP before its headings: two UTF-16 units each */
static void test_about_panel_shows_credits_rtf(void) {
    _putenv_s("APEKITTEN_RESOURCE_PATH", "tests/data");
    show(@{
        @"ApplicationName" : @"Example Application",
        @"ApplicationVersion" : @"1.0",
        @"Copyright" : @"Copyright © 2000 Example"
    });
    _putenv_s("APEKITTEN_RESOURCE_PATH", "");
    HWND panel = find_panel(NULL);
    ASSERT_TRUE(panel != NULL);
    HWND edit = GetDlgItem(panel, CRAboutCreditsID);
    ASSERT_TRUE(edit != NULL);
    ASSERT_TRUE(strstr(control_text(panel, CRAboutCreditsID), "Kraków Team") != NULL);
    ASSERT_EQ(is_bold(panel, L"Project lead"), 1);
    ASSERT_EQ(is_bold(panel, L"Bundled libraries"), 1);
    ASSERT_EQ(is_bold(panel, L"Placeholder Name"), 0);
    /* the run ends where the heading does */
    ASSERT_EQ(is_bold(panel, L"Project lead\r"), 0);
    /* more than fits: it scrolls */
    ASSERT_TRUE(GetWindowLongPtrW(edit, GWL_STYLE) & WS_VSCROLL);

    const char *folder = getenv("CR_TEST_SHOTS");
    if (folder) {
        _CRPlatformPumpMainLoop(500);
        save_picture(panel, folder);
    }
    /* Escape in the credits closes the panel */
    PostMessageW(edit, WM_KEYDOWN, VK_ESCAPE, 0);
    _CRPlatformPumpMainLoop(100);
    ASSERT_TRUE(!IsWindow(panel));
}

static void test_about_panel_goes_with_its_owner(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(100);
    show(@{@"ApplicationName" : @"Owned"});
    HWND panel = find_panel(NULL);
    ASSERT_TRUE(panel != NULL);
    HWND owner = GetWindow(panel, GW_OWNER);
    ASSERT_TRUE(owner == _cr_win32_window_hwnd(window));
    DestroyWindow(owner);
    ASSERT_TRUE(!IsWindow(panel));
    /* and a new one can be made */
    show(@{@"ApplicationName" : @"Again"});
    ASSERT_STR_EQ(control_text(find_panel(NULL), CRAboutNameID), "Again");
    close_panel();
}

void run_win32_about_tests(void) {
    RUN_TEST(test_about_panel_shows_the_options);
    RUN_TEST(test_about_panel_without_options);
    RUN_TEST(test_about_panel_shows_the_application_icon);
    RUN_TEST(test_about_panel_shows_credits_rtf);
    RUN_TEST(test_about_panel_goes_with_its_owner);
}

#endif /* _WIN32 */
