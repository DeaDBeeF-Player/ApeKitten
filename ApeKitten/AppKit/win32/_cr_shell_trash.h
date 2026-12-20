/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What the Recycle Bin code (CRShellTrash.cpp) calls of the system, C++ only. CRShellTrashSystem.cpp implements it for
 * programs. The test program links a mock in its place and not that file, so that no test can recycle anything.
 */
#ifndef APEKITTEN_APPKIT_CRSHELLTRASH_H
#define APEKITTEN_APPKIT_CRSHELLTRASH_H

#include <windows.h>
#include <shobjidl.h>

HRESULT _cr_shell_new_file_operation(IFileOperation **operation);
HRESULT _cr_shell_new_item(const wchar_t *path, IShellItem **item);
UINT _cr_shell_drive_type(const wchar_t *root);

#endif /* APEKITTEN_APPKIT_CRSHELLTRASH_H */
