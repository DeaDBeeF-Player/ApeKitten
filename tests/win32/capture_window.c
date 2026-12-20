/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A DLL for the sample tests. Loaded into a sample program, it writes a picture of that program's dialog or window
 * (the client area with its controls, from its window DC) next to itself as <dll>.raw: width and height (32 bits
 * each), then BGRA rows, top first.
 * It has to run inside the program: under Wine a process reads only black from another process's window.
 */
#ifdef _WIN32

#include <windows.h>
#include <stdint.h>
#include <wchar.h>

static HINSTANCE g_module;

static BOOL CALLBACK find_dialog(HWND hwnd, LPARAM lparam) {
    DWORD process = 0;
    WCHAR name[32] = { 0 };
    GetWindowThreadProcessId(hwnd, &process);
    GetClassNameW(hwnd, name, 32);
    if (process == GetCurrentProcessId() && IsWindowVisible(hwnd) &&
        (wcscmp(name, L"#32770") == 0 || wcscmp(name, L"ApeKittenWindow") == 0)) {
        *(HWND *)lparam = hwnd;
        return FALSE;
    }
    return TRUE;
}

static DWORD WINAPI capture(LPVOID unused) {
    (void)unused;
    HWND hwnd = NULL;
    EnumWindows(find_dialog, (LPARAM)&hwnd);
    if (!hwnd) return 1;

    RECT client, outer;
    POINT origin = { 0, 0 };
    GetClientRect(hwnd, &client);
    GetWindowRect(hwnd, &outer);
    ClientToScreen(hwnd, &origin);
    int32_t size[2] = { client.right, client.bottom };
    /* a menu bar is above the client area: it belongs to the picture */
    MENUBARINFO bar = { .cbSize = sizeof(bar) };
    if (GetMenu(hwnd) && GetMenuBarInfo(hwnd, OBJID_MENU, 0, &bar) && bar.rcBar.top > outer.top &&
        bar.rcBar.top < origin.y) {
        size[1] += origin.y - bar.rcBar.top;
        origin.y = bar.rcBar.top;
    }

    BITMAPINFO info = { { sizeof(BITMAPINFOHEADER), size[0], -size[1], 1, 32, BI_RGB, 0, 0, 0, 0, 0 }, { { 0 } } };
    void *pixels = NULL;
    HDC memory = CreateCompatibleDC(NULL);
    HBITMAP bitmap = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &pixels, NULL, 0);
    if (!bitmap) return 1;
    HGDIOBJ old = SelectObject(memory, bitmap);
    HDC dc = GetWindowDC(hwnd);
    BOOL copied = BitBlt(memory, 0, 0, size[0], size[1], dc, origin.x - outer.left, origin.y - outer.top, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();

    /* written under another name first: the file is whole once it is there */
    WCHAR path[MAX_PATH], part[MAX_PATH + 8];
    GetModuleFileNameW(g_module, path, MAX_PATH);
    wcscat(path, L".raw");
    wcscpy(part, path);
    wcscat(part, L".part");
    HANDLE file = CreateFileW(part, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (copied && file != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        WriteFile(file, size, sizeof(size), &written, NULL);
        WriteFile(file, pixels, (DWORD)size[0] * (DWORD)size[1] * 4, &written, NULL);
    }
    if (file != INVALID_HANDLE_VALUE) CloseHandle(file);
    MoveFileExW(part, path, MOVEFILE_REPLACE_EXISTING);

    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE module, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        g_module = module;
        HANDLE thread = CreateThread(NULL, 0, capture, NULL, 0, NULL);
        if (thread) CloseHandle(thread);
    }
    return TRUE;
}

#endif /* _WIN32 */
