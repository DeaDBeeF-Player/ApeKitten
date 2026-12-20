/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The Windows shell's part in opening and showing (_cr_shell_open.h) */
#ifdef _WIN32

#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <stdlib.h>
#include "_cr_shell_open.h"

long _cr_shell_open(const wchar_t *target) {
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    SHELLEXECUTEINFOW info = { .cbSize = sizeof(info), .fMask = SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC,
                               .lpFile = target, .nShow = SW_SHOWNORMAL };
    long result = ShellExecuteExW(&info) ? 0 : (long)GetLastError();
    if (SUCCEEDED(com)) CoUninitialize();
    return result;
}

long _cr_shell_select_items(const wchar_t *folder, const wchar_t *const *paths, int count) {
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    PIDLIST_ABSOLUTE parent = ILCreateFromPathW(folder);
    PIDLIST_ABSOLUTE *items = calloc((size_t)count, sizeof(*items));
    PCUITEMID_CHILD *children = calloc((size_t)count, sizeof(*children));
    long result = -1;
    if (parent && items && children) {
        UINT found = 0;
        for (int i = 0; i < count; i++) {
            PIDLIST_ABSOLUTE item = ILCreateFromPathW(paths[i]);
            if (!item) continue;
            items[found] = item;
            children[found++] = ILFindLastID(item);
        }
        result = (long)SHOpenFolderAndSelectItems(parent, found, children, 0);
        for (UINT i = 0; i < found; i++) ILFree(items[i]);
    }
    free(children);
    free(items);
    if (parent) ILFree(parent);
    if (SUCCEEDED(com)) CoUninitialize();
    return result;
}

#endif /* _WIN32 */
