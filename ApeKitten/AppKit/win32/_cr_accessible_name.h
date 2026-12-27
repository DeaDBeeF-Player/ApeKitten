/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The name which assistive technology reads for a native control, when it is not the text the control draws, and what it
 * reads for a window in which a menu is drawn (CRAccessibleName.c). Annotations of the window, which the system's accessible
 * object of it answers with.
 */
#ifndef APEKITTEN_CR_ACCESSIBLE_NAME_H
#define APEKITTEN_CR_ACCESSIBLE_NAME_H

#include <windows.h>

/* On the thread of the window, with COM. NULL: the text of the control is its name again. The name also goes away with
   the window. Returns the system's result; after a failure the control has the name it had. */
HRESULT _cr_accessible_set_name(HWND hwnd, const wchar_t *name);

/* The same for a text to be spoken once, while the focus stays where it is: the window is a live region (UI Automation) with
   this name, and the system is told that it has changed. NULL: it is none any more. */
HRESULT _cr_accessible_say(HWND hwnd, const wchar_t *text);

/* The same for a window without a name of its own: it is a menu item which has the focus, with this name, the shortcut (NULL:
   none) and these states (STATE_SYSTEM_…), and the system is told that the focus is there. NULL: it is a window again, and
   nothing is told. */
HRESULT _cr_accessible_set_row(HWND hwnd, const wchar_t *name, const wchar_t *shortcut, LONG states);

#endif
