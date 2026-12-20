/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What starts programs through the Windows shell (CRShellOpenSystem.c). A file of its own, so that the test program
 * has a stand-in in its place and no test opens anything.
 */
#ifndef APEKITTEN_APPKIT_CRSHELLOPEN_H
#define APEKITTEN_APPKIT_CRSHELLOPEN_H

#include <wchar.h>

/* Opens an address or a file in the program the system has for it. 0: started. */
long _cr_shell_open(const wchar_t *target);
/* A window of the file manager for the folder, with the files selected (full paths, all in that folder). 0: done. */
long _cr_shell_select_items(const wchar_t *folder, const wchar_t *const *paths, int count);

#endif
