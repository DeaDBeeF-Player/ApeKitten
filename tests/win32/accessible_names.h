/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The names which native controls have for a screen reader (accessible_names.c) */
#ifndef APEKITTEN_TEST_ACCESSIBLE_NAMES_H
#define APEKITTEN_TEST_ACCESSIBLE_NAMES_H

#include <windows.h>

/* What a screen reader gets as the name of the control, through Microsoft Active Accessibility: in `name`, of `size`
   characters; empty when it has none (S_FALSE) */
HRESULT cr_test_accessible_name(HWND hwnd, wchar_t *name, int size);

/* Between these two CoCreateInstance gives the calling thread a stand-in for the system's AccPropServices, which only
   keeps the names set for windows: wine's has no annotations */
HRESULT cr_test_annotations_begin(void);
void cr_test_annotations_end(void);

/* The name which the stand-in keeps for the window; NULL: none was set, or it was cleared */
const wchar_t *cr_test_annotated_name(HWND hwnd);

/* What else it keeps for a window with a name: the role, the states, and the shortcut, NULL for none. role: 0: only the name
   was set. liveSetting: that of UI Automation. */
typedef struct {
    LONG role, states, liveSetting;
    const wchar_t *shortcut;
} CRTestAnnotations;
CRTestAnnotations cr_test_annotations(HWND hwnd);

#endif
