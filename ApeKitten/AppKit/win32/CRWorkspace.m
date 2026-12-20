/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The Win32 side of the workspace (NSWorkspace.m, backend/_crb_workspace.h): opening, showing in Explorer and the
   Recycle Bin */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32.h"
#import "_cr_shell_open.h"
#import "../backend/_crb_workspace.h"

/* The path of a file URL as Windows writes it, nil if there is nothing there */
static NSString *_cr_existing_path(NSURL *url) {
    NSString *path = url.path;
    if (!path.length) return nil;
    path = [path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    WCHAR *wide = _cr_win32_wstring(path);
    DWORD attributes = wide ? GetFileAttributesW(wide) : INVALID_FILE_ATTRIBUTES;
    free(wide);
    return attributes == INVALID_FILE_ATTRIBUTES ? nil : path;
}

/* As in AppKit, a file which is not there opens nothing */
BOOL _crb_workspace_open_url(NSString *url) {
    NSURL *parsed = [NSURL URLWithString:url];
    NSString *target = parsed.isFileURL ? _cr_existing_path(parsed) : url;
    if (!target.length) return NO;
    WCHAR *wide = _cr_win32_wstring(target);
    BOOL opened = wide && _cr_shell_open(wide) == 0;
    free(wide);
    return opened;
}

/* One folder of the file manager, with the files which are in it selected */
static void _cr_select_in_folder(NSString *folder, NSArray<NSString *> *paths) {
    WCHAR *wideFolder = _cr_win32_wstring(folder);
    WCHAR **wide = calloc(paths.count, sizeof(*wide));
    int count = 0;
    for (NSString *path in paths) {
        WCHAR *item = wide ? _cr_win32_wstring(path) : NULL;
        if (item) wide[count++] = item;
    }
    if (wideFolder && count) _cr_shell_select_items(wideFolder, (const wchar_t *const *)wide, count);
    for (int i = 0; i < count; i++) free(wide[i]);
    free(wide);
    free(wideFolder);
}

void _crb_workspace_show_items(NSArray<NSURL *> *urls) {
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *items = [NSMutableDictionary dictionary];
    NSURL *other = nil;
    BOOL files = NO;
    for (NSURL *url in urls) {
        if (!url.isFileURL) {
            if (!other) other = url;
            continue;
        }
        files = YES;
        NSString *path = _cr_existing_path(url);
        if (!path) continue;
        while (path.length > 3 && [path hasSuffix:@"\\"]) path = [path substringToIndex:path.length - 1];
        NSUInteger slash = path.length;
        while (slash > 0 && [path characterAtIndex:slash - 1] != '\\') slash--;
        if (slash == 0) continue;
        slash--;
        /* (the folder of a file at the top of a drive keeps its backslash) */
        NSString *folder = [path substringToIndex:slash <= 2 ? slash + 1 : slash];
        if (!items[folder]) {
            [folders addObject:folder];
            items[folder] = [NSMutableArray array];
        }
        [items[folder] addObject:path];
    }
    for (NSString *folder in folders) _cr_select_in_folder(folder, items[folder]);
    if (!files && other.absoluteString.length) _crb_workspace_open_url(other.absoluteString);
}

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
