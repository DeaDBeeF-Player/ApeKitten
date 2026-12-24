/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The system's file dialog (IFileDialog), behind the C interface of _cr_win32.h */
#ifdef _WIN32

#include <windows.h>
#include <shobjidl.h>

#include "_cr_win32.h"

static void add_item(IShellItem *item, void (*add)(const wchar_t *path, void *data), void *data) {
    PWSTR path = NULL;
    if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
        add(path, data);
        CoTaskMemFree(path);
    }
}

int _cr_shell_file_dialog(void *owner, int save, int folders, int multiple, const wchar_t *title, const wchar_t *name,
                          const wchar_t *prompt, const wchar_t *folder, const wchar_t *filter_name,
                          const wchar_t *filter,
                          void (*add)(const wchar_t *path, void *data), void *data) {
    CR_ACTCTX_SCOPE;
    IFileDialog *dialog = NULL;
    HRESULT hr = CoCreateInstance(save ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER,
                                  IID_IFileDialog, (void **)&dialog);
    if (FAILED(hr)) return 0;
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->GetOptions(&options);
    options |= FOS_FORCEFILESYSTEM;
    if (folders && !save) options |= FOS_PICKFOLDERS;
    if (multiple && !save) options |= FOS_ALLOWMULTISELECT;
    dialog->SetOptions(options);
    if (title) dialog->SetTitle(title);
    if (save && name) dialog->SetFileName(name);
    if (prompt) dialog->SetOkButtonLabel(prompt);
    if (folder) {
        IShellItem *start = NULL;
        if (SUCCEEDED(SHCreateItemFromParsingName(folder, NULL, IID_PPV_ARGS(&start)))) {
            dialog->SetFolder(start);
            start->Release();
        }
    }
    if (filter && !save && !folders) {
        COMDLG_FILTERSPEC spec = { filter_name, filter };
        dialog->SetFileTypes(1, &spec);
    }
    int chosen = 0;
    if (SUCCEEDED(dialog->Show((HWND)owner))) {
        IFileOpenDialog *open = NULL;
        IShellItemArray *items = NULL;
        IShellItem *item = NULL;
        if (!save && SUCCEEDED(dialog->QueryInterface(IID_IFileOpenDialog, (void **)&open)) &&
            SUCCEEDED(open->GetResults(&items))) {
            DWORD count = 0;
            items->GetCount(&count);
            for (DWORD i = 0; i < count; i++) {
                if (SUCCEEDED(items->GetItemAt(i, &item))) {
                    add_item(item, add, data);
                    item->Release();
                }
            }
        } else if (SUCCEEDED(dialog->GetResult(&item))) {
            add_item(item, add, data);
            item->Release();
        }
        if (items) items->Release();
        if (open) open->Release();
        chosen = 1;
    }
    dialog->Release();
    return chosen;
}

#endif /* _WIN32 */
