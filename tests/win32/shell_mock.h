/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What the test program's stand-in for the Windows shell (shell_mock.c) was asked to open and show */
#ifndef APEKITTEN_TESTS_SHELL_MOCK_H
#define APEKITTEN_TESTS_SHELL_MOCK_H

#include <wchar.h>

/* The requests since the last reset, one line each: "open <target>" or "select <folder> <path>|<path>" */
const wchar_t *cr_open_mock_log(void);
void cr_open_mock_reset(void);
/* What _cr_shell_open returns from now on */
void cr_open_mock_set_result(long result);

#endif
