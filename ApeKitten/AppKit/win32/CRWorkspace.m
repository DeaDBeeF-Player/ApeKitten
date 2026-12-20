/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The Win32 side of the workspace (NSWorkspace.m, backend/_crb_workspace.h): the Recycle Bin. Opening and showing are
   in CRStubs.m. */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32.h"
#import "../backend/_crb_workspace.h"

NSInteger _crb_workspace_trash_item(NSString *path, NSString **newPath) {
    *newPath = nil;
    NSString *native = [path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, native.UTF8String, -1, NULL, 0);
    if (length <= 0) return _CRTrashFailed;
    wchar_t *wide = (wchar_t *)malloc(length * sizeof(wchar_t));
    MultiByteToWideChar(CP_UTF8, 0, native.UTF8String, -1, wide, length);

    wchar_t *moved = NULL;
    long hr = _cr_shell_trash(wide, &moved);
    free(wide);
    if (hr < 0) {
        if (hr == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) || hr == HRESULT_FROM_WIN32(ERROR_PATH_NOT_FOUND)) {
            return _CRTrashNoSuchFile;
        }
        if (hr == HRESULT_FROM_WIN32(ERROR_ACCESS_DENIED) || hr == HRESULT_FROM_WIN32(ERROR_SHARING_VIOLATION)) {
            return _CRTrashNoPermission;
        }
        if (hr == HRESULT_FROM_WIN32(ERROR_WRITE_PROTECT)) return _CRTrashReadOnlyVolume;
        if (hr == HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED)) return _CRTrashUnsupported;
        return _CRTrashFailed;
    }
    if (moved) {
        int bytes = WideCharToMultiByte(CP_UTF8, 0, moved, -1, NULL, 0, NULL, NULL);
        char *utf8 = (char *)malloc(bytes);
        WideCharToMultiByte(CP_UTF8, 0, moved, -1, utf8, bytes, NULL, NULL);
        *newPath = [@(utf8) stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        free(utf8);
        free(moved);
    }
    return 0;
}

#endif /* _WIN32 */
