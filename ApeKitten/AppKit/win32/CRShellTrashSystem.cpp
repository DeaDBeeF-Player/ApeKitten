/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The system calls of the Recycle Bin code (_cr_shell_trash.h). Not linked into the test program. */
#ifdef _WIN32

#include "_cr_shell_trash.h"

HRESULT _cr_shell_new_file_operation(IFileOperation **operation) {
    return CoCreateInstance(CLSID_FileOperation, NULL, CLSCTX_INPROC_SERVER, IID_IFileOperation, (void **)operation);
}

HRESULT _cr_shell_new_item(const wchar_t *path, IShellItem **item) {
    return SHCreateItemFromParsingName(path, NULL, IID_IShellItem, (void **)item);
}

UINT _cr_shell_drive_type(const wchar_t *root) {
    return GetDriveTypeW(root);
}

#endif /* _WIN32 */
