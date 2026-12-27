/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The client area of a window of a test as it is on the screen, with its native controls */
#ifndef APEKITTEN_WINDOW_PICTURE_H
#define APEKITTEN_WINDOW_PICTURE_H

#import "../../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "test_png.h"
#include <stdio.h>

static inline void write_hwnd_picture(HWND hwnd, const char *path) {
    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    CGContextRef shot = CGBitmapContextCreateARGB32((size_t)client.right, (size_t)client.bottom);
    CGImageRef image = CGBitmapContextCreateImage(shot);
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    HDC dc = GetWindowDC(hwnd);
    BitBlt(memory, 0, 0, client.right, client.bottom, dc, origin.x - outer.left, origin.y - outer.top, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();
    SelectObject(memory, old);
    DeleteDC(memory);
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride); /* (GDI leaves the alpha at 0) */
    for (int y = 0; y < client.bottom; y++) {
        for (int x = 0; x < client.right; x++) pixels[(size_t)y * stride + (size_t)x * 4 + 3] = 255;
    }
    NSData *data = png_data(image);
    FILE *file = fopen(path, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(shot);
}

static inline void write_picture(NSWindow *window, const char *path) {
    write_hwnd_picture(_cr_win32_window_hwnd(window), path);
}

#endif /* APEKITTEN_WINDOW_PICTURE_H */
