/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The COM objects of drag and drop (_cr_drag_ole.h): the data object of a drag, its source and the drop target of a
 * window. Memory is from the system's heap: nothing of the C++ library is linked.
 */
#ifdef _WIN32

#include <windows.h>
#include <ole2.h>
#include <shlobj.h>
#include <string.h>

#include "_cr_drag_ole.h"

namespace {

struct Heap {
    void *operator new(size_t size) noexcept {
        return HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, size);
    }
    void operator delete(void *memory) noexcept {
        if (memory) HeapFree(GetProcessHeap(), 0, memory);
    }
};

FORMATETC format_of(uint32_t format) {
    FORMATETC f = { (CLIPFORMAT)format, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    return f;
}

class DataObject : public IDataObject, public Heap {
public:
    struct Entry {
        uint32_t format;
        void *bytes;
        size_t length;
    };

    LONG references = 1;
    Entry *entries = NULL;
    size_t count = 0;

    virtual ~DataObject() {
        for (size_t i = 0; i < count; i++) HeapFree(GetProcessHeap(), 0, entries[i].bytes);
        if (entries) HeapFree(GetProcessHeap(), 0, entries);
    }

    void add(const _CRClipData *data, size_t n) {
        entries = (Entry *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (n ? n : 1) * sizeof(Entry));
        for (size_t i = 0; entries && i < n; i++) {
            void *bytes = HeapAlloc(GetProcessHeap(), 0, data[i].length ? data[i].length : 1);
            if (!bytes) continue;
            memcpy(bytes, data[i].bytes, data[i].length);
            entries[count].format = data[i].format;
            entries[count].bytes = bytes;
            entries[count].length = data[i].length;
            count++;
        }
    }

    const Entry *find(const FORMATETC *f) const {
        if (!(f->tymed & TYMED_HGLOBAL) || f->dwAspect != DVASPECT_CONTENT) return NULL;
        for (size_t i = 0; i < count; i++) {
            if ((CLIPFORMAT)entries[i].format == f->cfFormat) return &entries[i];
        }
        return NULL;
    }

    STDMETHODIMP QueryInterface(REFIID iid, void **object) override {
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IDataObject)) {
            *object = static_cast<IDataObject *>(this);
            AddRef();
            return S_OK;
        }
        *object = NULL;
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override {
        return (ULONG)InterlockedIncrement(&references);
    }
    STDMETHODIMP_(ULONG) Release() override {
        ULONG left = (ULONG)InterlockedDecrement(&references);
        if (!left) delete this;
        return left;
    }

    STDMETHODIMP GetData(FORMATETC *format, STGMEDIUM *medium) override {
        const Entry *entry = find(format);
        if (!entry) return DV_E_FORMATETC;
        HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, entry->length ? entry->length : 1);
        void *out = memory ? GlobalLock(memory) : NULL;
        if (!out) {
            if (memory) GlobalFree(memory);
            return E_OUTOFMEMORY;
        }
        memcpy(out, entry->bytes, entry->length);
        GlobalUnlock(memory);
        medium->tymed = TYMED_HGLOBAL;
        medium->hGlobal = memory;
        medium->pUnkForRelease = NULL;
        return S_OK;
    }
    STDMETHODIMP GetDataHere(FORMATETC *, STGMEDIUM *) override {
        return E_NOTIMPL;
    }
    STDMETHODIMP QueryGetData(FORMATETC *format) override {
        return find(format) ? S_OK : DV_E_FORMATETC;
    }
    STDMETHODIMP GetCanonicalFormatEtc(FORMATETC *, FORMATETC *out) override {
        out->ptd = NULL;
        return E_NOTIMPL;
    }
    STDMETHODIMP SetData(FORMATETC *, STGMEDIUM *, BOOL) override {
        return E_NOTIMPL;
    }
    STDMETHODIMP EnumFormatEtc(DWORD direction, IEnumFORMATETC **out) override {
        if (direction != DATADIR_GET) return E_NOTIMPL;
        FORMATETC *formats = (FORMATETC *)HeapAlloc(GetProcessHeap(), 0, (count ? count : 1) * sizeof(FORMATETC));
        if (!formats) return E_OUTOFMEMORY;
        for (size_t i = 0; i < count; i++) formats[i] = format_of(entries[i].format);
        HRESULT hr = SHCreateStdEnumFmtEtc((UINT)count, formats, out);
        HeapFree(GetProcessHeap(), 0, formats);
        return hr;
    }
    STDMETHODIMP DAdvise(FORMATETC *, DWORD, IAdviseSink *, DWORD *) override {
        return OLE_E_ADVISENOTSUPPORTED;
    }
    STDMETHODIMP DUnadvise(DWORD) override {
        return OLE_E_ADVISENOTSUPPORTED;
    }
    STDMETHODIMP EnumDAdvise(IEnumSTATDATA **) override {
        return OLE_E_ADVISENOTSUPPORTED;
    }
};

class DropSource : public IDropSource, public Heap {
public:
    LONG references = 1;
    _CRDragSourceCallbacks callbacks;

    virtual ~DropSource() {}

    STDMETHODIMP QueryInterface(REFIID iid, void **object) override {
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IDropSource)) {
            *object = static_cast<IDropSource *>(this);
            AddRef();
            return S_OK;
        }
        *object = NULL;
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override {
        return (ULONG)InterlockedIncrement(&references);
    }
    STDMETHODIMP_(ULONG) Release() override {
        ULONG left = (ULONG)InterlockedDecrement(&references);
        if (!left) delete this;
        return left;
    }

    /* Escape and the right button cancel; letting go of the left button drops */
    STDMETHODIMP QueryContinueDrag(BOOL escape, DWORD keys) override {
        if (escape || (keys & MK_RBUTTON)) return DRAGDROP_S_CANCEL;
        if (!(keys & MK_LBUTTON)) return DRAGDROP_S_DROP;
        return S_OK;
    }
    STDMETHODIMP GiveFeedback(DWORD effect) override {
        if (callbacks.feedback && callbacks.feedback(callbacks.context, effect)) return S_OK;
        return DRAGDROP_S_USEDEFAULTCURSORS;
    }
};

class DropTarget : public IDropTarget, public Heap {
public:
    LONG references = 1;
    HWND hwnd;
    _CRDropCallbacks callbacks;

    virtual ~DropTarget() {}

    STDMETHODIMP QueryInterface(REFIID iid, void **object) override {
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IDropTarget)) {
            *object = static_cast<IDropTarget *>(this);
            AddRef();
            return S_OK;
        }
        *object = NULL;
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override {
        return (ULONG)InterlockedIncrement(&references);
    }
    STDMETHODIMP_(ULONG) Release() override {
        ULONG left = (ULONG)InterlockedDecrement(&references);
        if (!left) delete this;
        return left;
    }

    STDMETHODIMP DragEnter(IDataObject *data, DWORD keys, POINTL point, DWORD *effect) override {
        *effect = callbacks.enter(hwnd, data, keys, point.x, point.y, *effect);
        return S_OK;
    }
    STDMETHODIMP DragOver(DWORD keys, POINTL point, DWORD *effect) override {
        *effect = callbacks.over(hwnd, keys, point.x, point.y, *effect);
        return S_OK;
    }
    STDMETHODIMP DragLeave() override {
        callbacks.leave(hwnd);
        return S_OK;
    }
    STDMETHODIMP Drop(IDataObject *data, DWORD keys, POINTL point, DWORD *effect) override {
        *effect = callbacks.drop(hwnd, data, keys, point.x, point.y, *effect);
        return S_OK;
    }
};

/* OLE (not only COM) on this thread, which stays for the life of the program */
int ole_ready() {
    static __thread int state;
    if (!state) state = SUCCEEDED(OleInitialize(NULL)) ? 1 : -1;
    return state > 0;
}

long system_drag_loop(void *data, void *source, uint32_t allowed, uint32_t *effect) {
    /* without the button held it would drop wherever the pointer happens to be */
    if (GetKeyState(VK_LBUTTON) >= 0) return DRAGDROP_S_CANCEL;
    DWORD result = DROPEFFECT_NONE;
    HRESULT hr = DoDragDrop((IDataObject *)data, (IDropSource *)source, allowed, &result);
    *effect = result;
    return hr;
}

} // namespace

extern "C" {

_CRDragLoop _cr_win32_drag_loop = system_drag_loop;

int _cr_ole_register(void *hwnd, const _CRDropCallbacks *callbacks) {
    if (!ole_ready()) return 0;
    DropTarget *target = new DropTarget();
    if (!target) return 0;
    target->hwnd = (HWND)hwnd;
    target->callbacks = *callbacks;
    HRESULT hr = RegisterDragDrop((HWND)hwnd, target);
    target->Release(); /* the system has its own reference */
    return SUCCEEDED(hr);
}

void _cr_ole_revoke(void *hwnd) {
    RevokeDragDrop((HWND)hwnd);
}

void *_cr_ole_data_create(const _CRClipData *data, size_t count) {
    DataObject *object = new DataObject();
    if (!object) return NULL;
    object->add(data, count);
    return static_cast<IDataObject *>(object);
}

void _cr_ole_data_release(void *data) {
    if (data) ((IDataObject *)data)->Release();
}

void _cr_ole_data_read(void *data, const uint32_t *formats, size_t count, _CRClipAdd add, void *context) {
    IDataObject *object = (IDataObject *)data;
    for (size_t i = 0; object && i < count; i++) {
        FORMATETC format = format_of(formats[i]);
        STGMEDIUM medium = {};
        if (FAILED(object->GetData(&format, &medium))) continue;
        if (medium.tymed == TYMED_HGLOBAL) {
            const void *bytes = GlobalLock(medium.hGlobal);
            if (bytes) {
                add(formats[i], bytes, GlobalSize(medium.hGlobal), context);
                GlobalUnlock(medium.hGlobal);
            }
        }
        ReleaseStgMedium(&medium);
    }
}

long _cr_ole_do_drag(void *data, uint32_t allowed, const _CRDragSourceCallbacks *callbacks, uint32_t *effect) {
    *effect = DROPEFFECT_NONE;
    if (!ole_ready()) return E_FAIL;
    DropSource *source = new DropSource();
    if (!source) return E_OUTOFMEMORY;
    source->callbacks = *callbacks;
    long result = _cr_win32_drag_loop(data, static_cast<IDropSource *>(source), allowed, effect);
    source->Release();
    return result;
}

} // extern "C"

#endif /* _WIN32 */
