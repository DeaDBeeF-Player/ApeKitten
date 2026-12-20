/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* A clipboard in the memory of the test program, in the place of CRClipboardSystem.c */
#ifdef _WIN32

#include <stdlib.h>
#include <string.h>

#include "_cr_clipboard.h"
#include "clipboard_mock.h"

static _CRClipData g_formats[8];
static size_t g_count;
static unsigned long g_sequence = 1;

int _cr_clipboard_write(const _CRClipData *data, size_t count) {
    for (size_t i = 0; i < g_count; i++) free((void *)g_formats[i].bytes);
    g_count = 0;
    for (size_t i = 0; i < count && g_count < 8; i++) {
        void *bytes = malloc(data[i].length ? data[i].length : 1);
        if (!bytes) continue;
        memcpy(bytes, data[i].bytes, data[i].length);
        g_formats[g_count].format = data[i].format;
        g_formats[g_count].bytes = bytes;
        g_formats[g_count].length = data[i].length;
        g_count++;
    }
    g_sequence++;
    return 1;
}

int _cr_clipboard_read(const uint32_t *formats, size_t count, _CRClipAdd add, void *context) {
    for (size_t i = 0; i < count; i++) {
        const _CRClipData *found = cr_mock_clipboard(formats[i]);
        if (found) add(found->format, found->bytes, found->length, context);
    }
    return 1;
}

unsigned long _cr_clipboard_sequence(void) {
    return g_sequence;
}

const _CRClipData *cr_mock_clipboard(uint32_t format) {
    for (size_t i = 0; i < g_count; i++) {
        if (g_formats[i].format == format) return &g_formats[i];
    }
    return NULL;
}

size_t cr_mock_clipboard_count(void) {
    return g_count;
}

#endif /* _WIN32 */
