/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A window paints only what has changed into its back buffer, and moves the pixels of what is scrolled. Whatever a test
 * did to the window or its views, the picture has to be the same as if all of it had been painted again:
 *
 *   ASSERT_TRUE(cr_test_paints_the_same(window, "after the view moved"));
 *
 * The window need not be shown. It is laid out first if it has to be. After the call nothing is left to paint.
 * cr_test_screen_shows_the_picture() tells whether that picture has reached the screen.
 */
#ifndef APEKITTEN_TEST_PAINT_COMPARE_H
#define APEKITTEN_TEST_PAINT_COMPARE_H

#import "../../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include <stdio.h>
#include <stdlib.h>

/* Paints what has changed and returns how many pixels were painted for that */
static inline long cr_test_paint_changes(NSWindow *window) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    uint64_t before = w->paintedPixels;
    _cr_win32_window_render_changes(window);
    return (long)(w->paintedPixels - before);
}

/* NO, with the place and the number of the wrong pixels on stderr, if the pictures are not equal */
static inline BOOL cr_test_same_pictures(NSWindow *window, CGImageRef changed, CGImageRef whole, const char *what) {
    size_t stride = 0, wholeStride = 0;
    const unsigned char *pixels = changed ? _cr_image_pixels(changed, &stride) : NULL;
    const unsigned char *wanted = whole ? _cr_image_pixels(whole, &wholeStride) : NULL;
    BOOL same = pixels && wanted && CGImageGetWidth(changed) == CGImageGetWidth(whole) &&
                CGImageGetHeight(changed) == CGImageGetHeight(whole);
    if (!same) {
        fprintf(stderr, "    %s: there are no two pictures of one size\n", what);
        return NO;
    }
    int width = (int)CGImageGetWidth(whole), height = (int)CGImageGetHeight(whole);
    int left = width, top = height, right = -1, bottom = -1, firstX = 0, firstY = 0;
    long wrong = 0;
    for (int y = 0; y < height; y++) {
        const uint32_t *a = (const uint32_t *)(const void *)(pixels + (size_t)y * stride);
        const uint32_t *b = (const uint32_t *)(const void *)(wanted + (size_t)y * wholeStride);
        for (int x = 0; x < width; x++) {
            if (((a[x] ^ b[x]) & 0xFFFFFF) == 0) continue;
            if (!wrong++) {
                firstX = x;
                firstY = y;
            }
            if (x < left) left = x;
            if (y < top) top = y;
            if (x > right) right = x;
            if (y > bottom) bottom = y;
        }
    }
    if (wrong) {
        const uint32_t *a = (const uint32_t *)(const void *)(pixels + (size_t)firstY * stride);
        const uint32_t *b = (const uint32_t *)(const void *)(wanted + (size_t)firstY * wholeStride);
        fprintf(stderr,
                "    %s (scale %g): %ld of %d x %d pixels are wrong, from (%d, %d) to (%d, %d); the first at (%d, %d) is "
                "%06x, not %06x\n",
                what, _cr_win32_window_scale(_cr_win32_window_peer(window)), wrong, width, height, left, top, right, bottom,
                firstX, firstY, (unsigned)(a[firstX] & 0xFFFFFF), (unsigned)(b[firstX] & 0xFFFFFF));
    }
    return wrong == 0;
}

static inline BOOL cr_test_paints_the_same(NSWindow *window, const char *what) {
    CGImageRef changed = _cr_image_copy(_cr_win32_window_render_changes(window));
    BOOL same = cr_test_same_pictures(window, changed, _cr_win32_window_render(window), what);
    if (changed) CGImageRelease(changed);
    return same;
}

/* The client area of a window which is shown, as it is on the screen, against the back buffer as it is: nothing is
   painted or copied for that. A window with native controls differs, since they are windows of their own. To be asked after
   the messages of the window were handled. */
static inline BOOL cr_test_screen_shows_the_picture(NSWindow *window, const char *what) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    RECT client;
    GetClientRect(w->hwnd, &client);
    CGImageRef screen = _cr_image_create((size_t)client.right, (size_t)client.bottom);
    HDC memory = CreateCompatibleDC(NULL), dc = GetDC(w->hwnd);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(screen));
    BitBlt(memory, 0, 0, client.right, client.bottom, dc, 0, 0, SRCCOPY);
    SelectObject(memory, old);
    ReleaseDC(w->hwnd, dc);
    DeleteDC(memory);
    BOOL same = cr_test_same_pictures(window, screen, w->back, what);
    CGImageRelease(screen);
    return same;
}

#endif /* APEKITTEN_TEST_PAINT_COMPARE_H */
