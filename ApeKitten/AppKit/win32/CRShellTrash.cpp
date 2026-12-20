/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The system's Recycle Bin (IFileOperation), behind the C interface of _cr_win32.h. The shell can delete for good what
 * it cannot recycle, so this is guarded more than once:
 *
 * - a sink vetoes a deletion which the shell does not announce as a recycling;
 * - the shell is asked to warn before a permanent deletion, and during the operation no dialog can be created on the
 *   thread, so the question is not answered with "yes";
 * - network and UNC paths (no Recycle Bin), roots, long paths and wildcards are refused.
 *
 * There is no other way of deleting here: where IFileOperation cannot delete (wine), the item stays.
 */
#ifdef _WIN32

#include "_cr_shell_trash.h"
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include "_cr_win32.h"

namespace {

LRESULT CALLBACK refuse_dialogs(int code, WPARAM wparam, LPARAM lparam) {
    if (code == HCBT_CREATEWND) {
        LPCWSTR name = ((CBT_CREATEWNDW *)lparam)->lpcs->lpszClass;
        bool dialog = IS_INTRESOURCE(name) ? name == (LPCWSTR)WC_DIALOG : wcscmp(name, L"#32770") == 0;
        if (dialog) return 1;
    }
    return CallNextHookEx(NULL, code, wparam, lparam);
}

/* (on the stack, for the time of one operation: not counted) */
struct RecycleOnly : public IFileOperationProgressSink {
    bool vetoed = false;
    bool recycled = false;
    HRESULT failure = E_FAIL;
    wchar_t *new_path = NULL;

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IFileOperationProgressSink)) {
            *out = static_cast<IFileOperationProgressSink *>(this);
            return S_OK;
        }
        *out = NULL;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }

    HRESULT STDMETHODCALLTYPE PreDeleteItem(DWORD flags, IShellItem *) override {
        if (flags & TSF_DELETE_RECYCLE_IF_POSSIBLE) return S_OK;
        vetoed = true;
        return E_ABORT;
    }
    HRESULT STDMETHODCALLTYPE PostDeleteItem(DWORD, IShellItem *, HRESULT hr, IShellItem *created) override {
        /* other success codes say that the item was skipped (0x00270008: its content went along) */
        recycled = hr == S_OK || hr == (HRESULT)0x00270008L;
        if (!recycled && FAILED(hr)) failure = hr;
        PWSTR path = NULL;
        if (recycled && created && !new_path && SUCCEEDED(created->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
            new_path = _wcsdup(path);
            CoTaskMemFree(path);
        }
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE StartOperations() override { return S_OK; }
    HRESULT STDMETHODCALLTYPE FinishOperations(HRESULT) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE PreRenameItem(DWORD, IShellItem *, LPCWSTR) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE PostRenameItem(DWORD, IShellItem *, LPCWSTR, HRESULT, IShellItem *) override {
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE PreMoveItem(DWORD, IShellItem *, IShellItem *, LPCWSTR) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE PostMoveItem(DWORD, IShellItem *, IShellItem *, LPCWSTR, HRESULT,
                                           IShellItem *) override {
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE PreCopyItem(DWORD, IShellItem *, IShellItem *, LPCWSTR) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE PostCopyItem(DWORD, IShellItem *, IShellItem *, LPCWSTR, HRESULT,
                                           IShellItem *) override {
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE PreNewItem(DWORD, IShellItem *, LPCWSTR) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE PostNewItem(DWORD, IShellItem *, LPCWSTR, LPCWSTR, DWORD, HRESULT,
                                          IShellItem *) override {
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE UpdateProgress(UINT, UINT) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE ResetTimer() override { return S_OK; }
    HRESULT STDMETHODCALLTYPE PauseTimer() override { return S_OK; }
    HRESULT STDMETHODCALLTYPE ResumeTimer() override { return S_OK; }
};

HRESULT recycle(const wchar_t *path, wchar_t **new_path) {
    IFileOperation *operation = NULL;
    IShellItem *item = NULL;
    RecycleOnly sink;
    BOOL aborted = FALSE;
    HRESULT hr = _cr_shell_new_file_operation(&operation);
    if (SUCCEEDED(hr)) {
        hr = operation->SetOperationFlags(FOF_ALLOWUNDO | FOF_NO_UI | FOF_WANTNUKEWARNING |
                                          FOF_NO_CONNECTED_ELEMENTS | FOFX_RECYCLEONDELETE | FOFX_EARLYFAILURE);
    }
    if (SUCCEEDED(hr)) hr = _cr_shell_new_item(path, &item);
    if (SUCCEEDED(hr)) hr = operation->DeleteItem(item, &sink);
    if (SUCCEEDED(hr)) {
        hr = operation->PerformOperations();
        if (sink.vetoed) hr = HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
        else if (SUCCEEDED(hr)) {
            operation->GetAnyOperationsAborted(&aborted);
            hr = sink.recycled && !aborted ? S_OK : sink.failure;
        }
    }
    if (item) item->Release();
    if (operation) operation->Release();
    if (SUCCEEDED(hr)) *new_path = sink.new_path;
    else free(sink.new_path);
    return hr;
}

/* A path for one item of a drive with a Recycle Bin: with backslashes, no wildcard, short enough, not a root */
bool can_recycle(const wchar_t *path) {
    size_t length = wcslen(path);
    if (length < 4 || length >= MAX_PATH || path[1] != L':' || path[2] != L'\\' || wcspbrk(path, L"*?")) return false;
    wchar_t root[4] = { path[0], L':', L'\\', 0 };
    return _cr_shell_drive_type(root) != DRIVE_REMOTE;
}

} // namespace

long _cr_shell_trash(const wchar_t *path, wchar_t **new_path) {
    *new_path = NULL;
    if (!can_recycle(path)) return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
    HRESULT initialized = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    HRESULT hr = E_FAIL;
    HHOOK hook = SetWindowsHookExW(WH_CBT, refuse_dialogs, NULL, GetCurrentThreadId());
    if (hook) {
        hr = recycle(path, new_path);
        UnhookWindowsHookEx(hook);
    }
    if (SUCCEEDED(initialized)) CoUninitialize();
    return hr;
}

#endif /* _WIN32 */
