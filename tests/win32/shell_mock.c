/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* In the test program in the place of CRShellOpenSystem.c: no test opens anything (wine would start programs of the
   computer it runs on). Only records what was asked. */

#include <string.h>
#include "_cr_shell_open.h"
#include "shell_mock.h"

static wchar_t g_log[4096];
static long g_result;

static void append(const wchar_t *text) {
    if (wcslen(g_log) + wcslen(text) < sizeof(g_log) / sizeof(*g_log)) wcscat(g_log, text);
}

const wchar_t *cr_open_mock_log(void) {
    return g_log;
}

void cr_open_mock_reset(void) {
    g_log[0] = 0;
    g_result = 0;
}

void cr_open_mock_set_result(long result) {
    g_result = result;
}

long _cr_shell_open(const wchar_t *target) {
    append(L"open ");
    append(target);
    append(L"\n");
    return g_result;
}

long _cr_shell_select_items(const wchar_t *folder, const wchar_t *const *paths, int count) {
    append(L"select ");
    append(folder);
    append(L" ");
    for (int i = 0; i < count; i++) {
        if (i) append(L"|");
        append(paths[i]);
    }
    append(L"\n");
    return 0;
}
