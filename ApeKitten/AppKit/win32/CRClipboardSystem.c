/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The system's clipboard (_cr_clipboard.h). The test program links tests/win32/clipboard_mock.c in its place. */
#ifdef _WIN32

#include <windows.h>
#include <string.h>

#include "_cr_clipboard.h"

/* The window which owns what is put there: without one the data cannot be set */
static HWND owner_window(void) {
    static HWND owner;
    if (!owner) owner = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, NULL, NULL);
    return owner;
}

static int open_clipboard(void) {
    for (int i = 0; i < 10; i++) {
        if (OpenClipboard(owner_window())) return 1;
        Sleep(10); /* another program has it */
    }
    return 0;
}

int _cr_clipboard_write(const _CRClipData *data, size_t count) {
    if (!open_clipboard()) return 0;
    EmptyClipboard();
    for (size_t i = 0; i < count; i++) {
        HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, data[i].length ? data[i].length : 1);
        void *out = memory ? GlobalLock(memory) : NULL;
        if (out) {
            memcpy(out, data[i].bytes, data[i].length);
            GlobalUnlock(memory);
            if (SetClipboardData(data[i].format, memory)) memory = NULL; /* the system's from now on */
        }
        if (memory) GlobalFree(memory);
    }
    CloseClipboard();
    return 1;
}

int _cr_clipboard_read(const uint32_t *formats, size_t count, _CRClipAdd add, void *context) {
    if (!open_clipboard()) return 0;
    for (size_t i = 0; i < count; i++) {
        HANDLE memory = IsClipboardFormatAvailable(formats[i]) ? GetClipboardData(formats[i]) : NULL;
        const void *bytes = memory ? GlobalLock(memory) : NULL;
        if (bytes) {
            add(formats[i], bytes, GlobalSize(memory), context);
            GlobalUnlock(memory);
        }
    }
    CloseClipboard();
    return 1;
}

unsigned long _cr_clipboard_sequence(void) {
    return GetClipboardSequenceNumber();
}

#endif /* _WIN32 */
