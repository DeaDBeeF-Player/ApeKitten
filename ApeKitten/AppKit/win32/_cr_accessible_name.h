/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The name which assistive technology reads for a native control, when it is not the text the control draws
 * (CRAccessibleName.c). An annotation of the window, which the system's accessible object of the control answers with.
 */
#ifndef APEKITTEN_CR_ACCESSIBLE_NAME_H
#define APEKITTEN_CR_ACCESSIBLE_NAME_H

#include <windows.h>

/* On the thread of the window, with COM. NULL: the text of the control is its name again. The name also goes away with
   the window. Returns the system's result; after a failure the control has the name it had. */
HRESULT _cr_accessible_set_name(HWND hwnd, const wchar_t *name);

#endif
