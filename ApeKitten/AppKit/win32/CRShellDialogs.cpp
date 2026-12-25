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

namespace {

/* What the save dialog asks us while it is open. It is on the stack of _cr_shell_file_dialog, which outlives the
   dialog's use of it (Unadvise), so the references are not counted. */
class SaveEvents : public IFileDialogEvents {
public:
    const _CRSaveDialogEvents *events;

    explicit SaveEvents(const _CRSaveDialogEvents *e) : events(e) {}

    STDMETHODIMP QueryInterface(REFIID iid, void **object) override {
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IFileDialogEvents)) {
            *object = static_cast<IFileDialogEvents *>(this);
            return S_OK;
        }
        *object = NULL;
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return 2; }
    STDMETHODIMP_(ULONG) Release() override { return 1; }

    /* The dialog is about to close; S_FALSE keeps it open */
    STDMETHODIMP OnFileOk(IFileDialog *dialog) override {
        IShellItem *item = NULL;
        if (FAILED(dialog->GetResult(&item))) return S_OK;
        HRESULT result = S_OK;
        PWSTR path = NULL;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
            HWND hwnd = NULL;
            IOleWindow *window = NULL;
            if (SUCCEEDED(dialog->QueryInterface(IID_IOleWindow, (void **)&window))) {
                window->GetWindow(&hwnd);
                window->Release();
            }
            PWSTR typed = NULL;
            if (FAILED(dialog->GetFileName(&typed))) typed = NULL;
            if (!events->may_end(path, typed, hwnd, events->data)) result = S_FALSE;
            CoTaskMemFree(typed);
            CoTaskMemFree(path);
        }
        item->Release();
        return result;
    }
    STDMETHODIMP OnOverwrite(IFileDialog *, IShellItem *, FDE_OVERWRITE_RESPONSE *response) override {
        *response = FDEOR_DEFAULT;
        return S_OK;
    }
    STDMETHODIMP OnFolderChanging(IFileDialog *, IShellItem *) override { return S_OK; }
    STDMETHODIMP OnFolderChange(IFileDialog *) override { return S_OK; }
    STDMETHODIMP OnSelectionChange(IFileDialog *) override { return S_OK; }
    STDMETHODIMP OnShareViolation(IFileDialog *, IShellItem *, FDE_SHAREVIOLATION_RESPONSE *response) override {
        *response = FDESVR_DEFAULT;
        return S_OK;
    }
    STDMETHODIMP OnTypeChange(IFileDialog *) override { return S_OK; }
};

} /* namespace */

int _cr_shell_file_dialog(void *owner, int save, int folders, int multiple, const wchar_t *title, const wchar_t *name,
                          const wchar_t *prompt, const wchar_t *folder, const wchar_t *filter_name,
                          const wchar_t *filter, const _CRSaveDialogEvents *save_events,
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
    /* No SetDefaultExtension: the dialog adds that one also to a name with another allowed extension, if no program is
       registered for it. The caller adds the extension to the path. */
    if (filter && !folders) {
        COMDLG_FILTERSPEC spec = { filter_name, filter };
        dialog->SetFileTypes(1, &spec);
    }
    SaveEvents events(save_events);
    DWORD cookie = 0;
    bool advised = save && save_events && SUCCEEDED(dialog->Advise(&events, &cookie));
    if (advised) dialog->SetOptions(options & ~(FILEOPENDIALOGOPTIONS)FOS_OVERWRITEPROMPT); /* may_end asks */
    int chosen = 0;
    HRESULT shown = dialog->Show((HWND)owner);
    if (advised) dialog->Unadvise(cookie);
    if (SUCCEEDED(shown)) {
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
