/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What the tests see of the clipboard of clipboard_mock.c */
#ifndef APEKITTEN_TESTS_CLIPBOARD_MOCK_H
#define APEKITTEN_TESTS_CLIPBOARD_MOCK_H

#include "../../ApeKitten/AppKit/win32/_cr_clipboard.h"

/* The data of a format, NULL if the clipboard has none */
const _CRClipData *cr_mock_clipboard(uint32_t format);
/* The number of formats on it */
size_t cr_mock_clipboard_count(void);

#endif /* APEKITTEN_TESTS_CLIPBOARD_MOCK_H */
