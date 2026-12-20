/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The shell of the test program, in the place of CRShellTrashSystem.cpp: an IFileOperation which records what it is
 * asked and touches nothing. The new place of an item "...\name" is "C:\nonexistent-apekitten-trash\bin\name".
 */
#ifdef _WIN32

#include "_cr_shell_trash.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include "trash_mock.h"

namespace {

CRShellMock g_mock;
CRShellMockLog g_log;
bool g_armed = false;

void require_armed(void) {
    if (!g_armed) {
        fprintf(stderr, "FAIL: a test reached the Recycle Bin code without arming the mock\n");
        abort();
    }
}

/* (static, not counted: the code under test works on one item at a time) */
struct Item : public IShellItem {
    wchar_t path[600] = {};

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID, void **out) override { *out = NULL; return E_NOINTERFACE; }
    ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }
    HRESULT STDMETHODCALLTYPE BindToHandler(IBindCtx *, REFGUID, REFIID, void **) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetParent(IShellItem **) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetDisplayName(SIGDN, LPWSTR *out) override {
        size_t bytes = (wcslen(path) + 1) * sizeof(wchar_t);
        *out = (LPWSTR)CoTaskMemAlloc(bytes);
        memcpy(*out, path, bytes);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetAttributes(SFGAOF, SFGAOF *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE Compare(IShellItem *, SICHINTF, int *) override { return E_NOTIMPL; }
};

struct Operation : public IFileOperation {
    IShellItem *item = NULL;
    IFileOperationProgressSink *sink = NULL;
    Item created;

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID, void **out) override { *out = NULL; return E_NOINTERFACE; }
    ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
    ULONG STDMETHODCALLTYPE Release() override { item = NULL; sink = NULL; return 1; }
    HRESULT STDMETHODCALLTYPE Advise(IFileOperationProgressSink *, DWORD *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE Unadvise(DWORD) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SetOperationFlags(DWORD flags) override { g_log.flags = flags; return S_OK; }
    HRESULT STDMETHODCALLTYPE SetProgressMessage(LPCWSTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SetProgressDialog(IOperationsProgressDialog *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SetProperties(IPropertyChangeArray *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SetOwnerWindow(HWND) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE ApplyPropertiesToItem(IShellItem *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE ApplyPropertiesToItems(IUnknown *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE RenameItem(IShellItem *, LPCWSTR, IFileOperationProgressSink *) override {
        return E_NOTIMPL;
    }
    HRESULT STDMETHODCALLTYPE RenameItems(IUnknown *, LPCWSTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE MoveItem(IShellItem *, IShellItem *, LPCWSTR, IFileOperationProgressSink *) override {
        return E_NOTIMPL;
    }
    HRESULT STDMETHODCALLTYPE MoveItems(IUnknown *, IShellItem *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE CopyItem(IShellItem *, IShellItem *, LPCWSTR, IFileOperationProgressSink *) override {
        return E_NOTIMPL;
    }
    HRESULT STDMETHODCALLTYPE CopyItems(IUnknown *, IShellItem *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE DeleteItem(IShellItem *i, IFileOperationProgressSink *s) override {
        g_log.deletes++;
        if (FAILED(g_mock.delete_item)) return g_mock.delete_item;
        item = i;
        sink = s;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DeleteItems(IUnknown *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE NewItem(IShellItem *, DWORD, LPCWSTR, LPCWSTR, IFileOperationProgressSink *) override {
        return E_NOTIMPL;
    }
    HRESULT STDMETHODCALLTYPE PerformOperations() override {
        g_log.performed++;
        /* a dialog, as a question of the shell would be, and a window of another kind */
        HWND dialog = CreateWindowExW(0, L"#32770", L"", WS_POPUP, 0, 0, 1, 1, NULL, NULL, NULL, NULL);
        HWND other = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0, 0, 1, 1, NULL, NULL, NULL, NULL);
        g_log.dialog_refused = !dialog;
        g_log.window_allowed = other != NULL;
        if (dialog) DestroyWindow(dialog);
        if (other) DestroyWindow(other);
        if (FAILED(g_mock.perform)) return g_mock.perform;
        if (!item || !sink) return E_UNEXPECTED;
        DWORD flags = g_mock.permanent ? 0 : TSF_DELETE_RECYCLE_IF_POSSIBLE;
        if (SUCCEEDED(sink->PreDeleteItem(flags, item))) {
            g_log.completed++;
            const wchar_t *name = wcsrchr(((Item *)item)->path, L'\\');
            swprintf(created.path, 600, L"C:\\nonexistent-apekitten-trash\\bin%ls", name ? name : L"\\item");
            sink->PostDeleteItem(flags, item, g_mock.result, SUCCEEDED(g_mock.result) ? &created : NULL);
        }
        return g_mock.perform;
    }
    HRESULT STDMETHODCALLTYPE GetAnyOperationsAborted(BOOL *aborted) override {
        *aborted = g_mock.aborted;
        return S_OK;
    }
};

} // namespace

HRESULT _cr_shell_new_file_operation(IFileOperation **operation) {
    require_armed();
    static Operation shared;
    g_log.operations++;
    *operation = SUCCEEDED(g_mock.new_operation) ? &shared : NULL;
    return g_mock.new_operation;
}

HRESULT _cr_shell_new_item(const wchar_t *path, IShellItem **item) {
    require_armed();
    static Item shared;
    g_log.items++;
    swprintf(g_log.path, 600, L"%ls", path);
    swprintf(shared.path, 600, L"%ls", path);
    *item = SUCCEEDED(g_mock.new_item) ? &shared : NULL;
    return g_mock.new_item;
}

UINT _cr_shell_drive_type(const wchar_t *root) {
    require_armed();
    swprintf(g_log.drive_root, 8, L"%ls", root);
    return g_mock.network_drive ? DRIVE_REMOTE : DRIVE_FIXED;
}

void cr_shell_mock_arm(const CRShellMock *mock) {
    g_mock = *mock;
    memset(&g_log, 0, sizeof(g_log));
    g_armed = true;
}

const CRShellMockLog *cr_shell_mock_log(void) {
    return &g_log;
}

#endif /* _WIN32 */
