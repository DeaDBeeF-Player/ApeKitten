/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The eyedropper of the colour panel (backend/_crb_panel.h): a window over all screens shows what was on them when it
 * was opened, with the lens of _CREyedropper.m at the pointer. Its places are pixels: the program is aware of the scale
 * of each monitor, so the system does not stretch the window, and the lens has the scale of the monitor it is on.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "../backend/_crb_panel.h"
#import "../_CREyedropper.h"
#include <shellscalingapi.h>
#include <stdlib.h>
#include <string.h>

#define CR_EYEDROPPER_CLASS L"ApeKittenEyedropper"

/* The tests put their own picture there: what is on the screen of the machine which runs them does not concern them */
void (*_cr_win32_eyedropper_test_shot)(uint32_t *pixels, int width, int height);

static HWND g_window;
static _CREyedropperPicture *g_picture;
static void (^g_done)(BOOL picked, _CRColorRGB rgb);
static BOOL g_pressed;

HWND _cr_win32_eyedropper_window(void) { return g_window; }

static uint32_t *_cr_screen_pixels(int left, int top, int width, int height) {
    BITMAPINFO info = { .bmiHeader = { .biSize = sizeof(BITMAPINFOHEADER), .biWidth = width, .biHeight = -height,
                                       .biPlanes = 1, .biBitCount = 32, .biCompression = BI_RGB } };
    size_t size = (size_t)width * (size_t)height * 4;
    uint32_t *pixels = malloc(size);
    if (!pixels) return NULL;
    if (_cr_win32_eyedropper_test_shot) {
        _cr_win32_eyedropper_test_shot(pixels, width, height);
        return pixels;
    }
    void *bits = NULL;
    HDC screen = GetDC(NULL);
    HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, NULL, 0);
    BOOL ok = NO;
    if (bitmap) {
        HDC memory = CreateCompatibleDC(screen);
        HGDIOBJ old = SelectObject(memory, bitmap);
        ok = BitBlt(memory, 0, 0, width, height, screen, left, top, SRCCOPY | CAPTUREBLT) != 0;
        GdiFlush();
        if (ok) memcpy(pixels, bits, size);
        SelectObject(memory, old);
        DeleteDC(memory);
        DeleteObject(bitmap);
    }
    ReleaseDC(NULL, screen);
    if (ok) return pixels;
    free(pixels);
    return NULL;
}

static void _cr_put(HDC dc, NSRect r) {
    int x = (int)r.origin.x, y = (int)r.origin.y, w = (int)r.size.width, h = (int)r.size.height;
    if (w <= 0 || h <= 0) return;
    /* the rows from y on are a bitmap of their own, whose top is the first one */
    BITMAPINFO info = { .bmiHeader = { .biSize = sizeof(BITMAPINFOHEADER), .biWidth = g_picture.width, .biHeight = -h,
                                       .biPlanes = 1, .biBitCount = 32, .biCompression = BI_RGB } };
    const uint32_t *rows = g_picture.pixels + (size_t)y * (size_t)g_picture.width;
    StretchDIBits(dc, x, y, w, h, x, 0, w, h, rows, &info, DIB_RGB_COLORS, SRCCOPY);
}

/* x, y: in the window, which starts at the top left of all the screens */
static void _cr_move(int x, int y) {
    RECT all;
    GetWindowRect(g_window, &all);
    POINT at = { x + all.left, y + all.top };
    HMONITOR monitor = MonitorFromPoint(at, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info = { .cbSize = sizeof(info) };
    if (!GetMonitorInfoW(monitor, &info)) info.rcMonitor = all;
    UINT dpiX = 96, dpiY = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpiX, &dpiY)) || !dpiX) dpiX = 96;
    RECT m = info.rcMonitor;
    NSRect changed = [g_picture moveLensToX:x
                                          y:y
                                      scale:dpiX / 96.0
                                     screen:NSMakeRect(m.left - all.left, m.top - all.top, m.right - m.left, m.bottom - m.top)];
    HDC dc = GetDC(g_window);
    _cr_put(dc, changed);
    ReleaseDC(g_window, dc);
}

static void _cr_finish(BOOL picked, int x, int y) {
    void (^done)(BOOL, _CRColorRGB) = g_done;
    if (!done) return; /* (destroying the window takes its activation and the mouse, which would end it again) */
    g_done = nil;
    _CRColorRGB rgb = [g_picture colorAtX:x y:y];
    HWND window = g_window;
    g_window = NULL;
    DestroyWindow(window);
    g_picture = nil;
    done(picked, rgb);
}

static LRESULT CALLBACK _cr_eyedropper_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (hwnd != g_window || !g_picture) return DefWindowProcW(hwnd, message, wparam, lparam);
    int x = (short)LOWORD(lparam), y = (short)HIWORD(lparam);
    @autoreleasepool {
        switch (message) {
        case WM_PAINT: {
            PAINTSTRUCT paint;
            HDC dc = BeginPaint(hwnd, &paint);
            RECT r = paint.rcPaint;
            _cr_put(dc, NSIntersectionRect(NSMakeRect(r.left, r.top, r.right - r.left, r.bottom - r.top),
                                           NSMakeRect(0, 0, g_picture.width, g_picture.height)));
            EndPaint(hwnd, &paint);
            return 0;
        }
        case WM_ERASEBKGND:
            return 1;
        case WM_SETCURSOR:
            SetCursor(NULL); /* the lens is there instead */
            return TRUE;
        case WM_MOUSEMOVE:
            _cr_move(x, y);
            return 0;
        case WM_LBUTTONDOWN:
            g_pressed = YES;
            _cr_move(x, y);
            return 0;
        case WM_LBUTTONUP: /* here, for the release not to reach what is below */
            if (g_pressed) _cr_finish(YES, x, y);
            return 0;
        case WM_RBUTTONUP:
            _cr_finish(NO, 0, 0);
            return 0;
        case WM_KEYDOWN:
            if (wparam == VK_ESCAPE) _cr_finish(NO, 0, 0);
            return 0;
        case WM_ACTIVATE:
            if (LOWORD(wparam) == WA_INACTIVE) _cr_finish(NO, 0, 0);
            return 0;
        case WM_DISPLAYCHANGE:
        case WM_CLOSE:
            _cr_finish(NO, 0, 0);
            return 0;
        case WM_DPICHANGED:
            return 0; /* it stays over all the screens */
        case WM_DESTROY: /* with its owner */
            g_window = NULL;
            _cr_finish(NO, 0, 0);
            return 0;
        default:
            return DefWindowProcW(hwnd, message, wparam, lparam);
        }
    }
}

BOOL _crb_eyedropper_available(void (^later)(void)) {
    (void)later;
    return YES;
}

void _crb_eyedropper_start(CRWindowPeer owner, void (^done)(BOOL picked, _CRColorRGB rgb)) {
    _crb_eyedropper_cancel();
    static ATOM atom;
    if (!atom) {
        WNDCLASSW cls = { 0 };
        cls.lpfnWndProc = _cr_eyedropper_proc;
        cls.hInstance = GetModuleHandleW(NULL);
        cls.lpszClassName = CR_EYEDROPPER_CLASS;
        atom = RegisterClassW(&cls);
    }
    int left = GetSystemMetrics(SM_XVIRTUALSCREEN), top = GetSystemMetrics(SM_YVIRTUALSCREEN);
    int width = GetSystemMetrics(SM_CXVIRTUALSCREEN), height = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    uint32_t *pixels = atom && width > 0 && height > 0 ? _cr_screen_pixels(left, top, width, height) : NULL;
    g_picture = pixels ? [[_CREyedropperPicture alloc] initWithPixels:pixels width:width height:height] : nil;
    HWND window = g_picture ? CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, CR_EYEDROPPER_CLASS, L"", WS_POPUP, left,
                                              top, width, height, ((__bridge _CRWin32Window *)owner)->hwnd, NULL,
                                              GetModuleHandleW(NULL), NULL) : NULL;
    if (!window) {
        g_picture = nil;
        done(NO, (_CRColorRGB){ 0, 0, 0 });
        return;
    }
    g_window = window;
    g_done = [done copy];
    g_pressed = NO;
    POINT at;
    if (GetCursorPos(&at)) _cr_move(at.x - left, at.y - top);
    ShowWindow(window, SW_SHOW);
    SetForegroundWindow(window);
    SetFocus(window);
    UpdateWindow(window);
}

void _crb_eyedropper_cancel(void) {
    _cr_finish(NO, 0, 0);
}

#endif /* _WIN32 */
