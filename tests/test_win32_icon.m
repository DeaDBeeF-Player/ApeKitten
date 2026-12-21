/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSApplication.applicationIconImage on Windows: the big and the small icon of every window (WM_GETICON), of the
 * windows which exist and of those made later, and the program's own icon again when it is cleared.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import <Cocoa/Cocoa.h>
#import "test_harness.h"

static NSWindow *new_window(void) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

static HICON window_icon(NSWindow *window, WPARAM which) {
    return (HICON)SendMessageW(_cr_win32_window_hwnd(window), WM_GETICON, which, 0);
}

/* The width of the icon in pixels and its middle pixel (0xAARRGGBB, from the colour bitmap) */
static BOOL icon_facts(HICON icon, int *width, unsigned *middle) {
    ICONINFO info;
    if (!GetIconInfo(icon, &info)) return NO;
    BITMAP bm;
    BOOL ok = GetObjectW(info.hbmColor, sizeof(bm), &bm) != 0 && bm.bmBitsPixel == 32;
    if (ok) {
        *width = bm.bmWidth;
        BITMAPINFO bi = { .bmiHeader = { sizeof(BITMAPINFOHEADER), bm.bmWidth, -bm.bmHeight, 1, 32, BI_RGB, 0, 0, 0, 0, 0 } };
        unsigned *bits = calloc((size_t)bm.bmWidth * (size_t)bm.bmHeight, 4);
        HDC dc = GetDC(NULL);
        ok = GetDIBits(dc, info.hbmColor, 0, (UINT)bm.bmHeight, bits, &bi, DIB_RGB_COLORS) != 0;
        ReleaseDC(NULL, dc);
        *middle = bits[(size_t)(bm.bmHeight / 2) * (size_t)bm.bmWidth + (size_t)(bm.bmWidth / 2)];
        free(bits);
    }
    DeleteObject(info.hbmColor);
    DeleteObject(info.hbmMask);
    return ok;
}

static NSImage *red_image(void) {
    return [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor redColor] setFill];
        NSRectFill(rect);
        return YES;
    }];
}

static void test_application_icon_goes_to_the_windows(void) {
    [NSApplication sharedApplication];
    NSWindow *before = new_window();
    HICON defaultBig = window_icon(before, ICON_BIG);
    NSApp.applicationIconImage = red_image();
    NSWindow *after = new_window(); /* made after the icon was set */

    for (NSWindow *window in @[ before, after ]) {
        HICON big = window_icon(window, ICON_BIG), small = window_icon(window, ICON_SMALL);
        ASSERT_TRUE(big != NULL);
        ASSERT_TRUE(small != NULL);
        ASSERT_TRUE(big != defaultBig);
        ASSERT_TRUE(big != small);
        int width = 0;
        unsigned middle = 0;
        ASSERT_TRUE(icon_facts(big, &width, &middle));
        ASSERT_EQ(width, GetSystemMetricsForDpi(SM_CXICON, GetDpiForWindow(_cr_win32_window_hwnd(window))));
        ASSERT_TRUE(((middle >> 16) & 0xff) > 200 && ((middle >> 8) & 0xff) < 50 && (middle & 0xff) < 50);
        ASSERT_TRUE(icon_facts(small, &width, &middle));
        ASSERT_EQ(width, GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForWindow(_cr_win32_window_hwnd(window))));
    }

    /* cleared: the windows have the program's icon again (the test program has none: the system's) */
    HICON red = window_icon(before, ICON_BIG);
    NSApp.applicationIconImage = nil;
    ASSERT_TRUE(window_icon(before, ICON_BIG) != red);
    [before close];
    [after close];
}

void run_win32_icon_tests(void) {
    RUN_TEST(test_application_icon_goes_to_the_windows);
}

#endif /* _WIN32 */
