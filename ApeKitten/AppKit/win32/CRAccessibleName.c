/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The accessible name of a native control (_cr_accessible_name.h): Dynamic Annotation of Microsoft Active Accessibility */
#ifdef _WIN32

#define COBJMACROS
#include <windows.h>
#include <commctrl.h>
#include <initguid.h> /* the GUIDs of oleacc.h are defined here: no further library is linked */
#include <oleacc.h>
#include "_cr_accessible_name.h"

#define CR_NAME_SUBCLASS_ID 0x4e41

static HRESULT annotate(HWND hwnd, const wchar_t *name) {
    IAccPropServices *services = NULL;
    HRESULT result = CoCreateInstance(&CLSID_AccPropServices, NULL, CLSCTX_INPROC_SERVER, &IID_IAccPropServices,
                                      (void **)&services);
    if (FAILED(result)) return result;
    if (name) {
        result = IAccPropServices_SetHwndPropStr(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, PROPID_ACC_NAME, name);
    } else {
        result = IAccPropServices_ClearHwndProps(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, &PROPID_ACC_NAME, 1);
    }
    IAccPropServices_Release(services);
    return result;
}

/* Only a window with a name has this: the annotation has to be removed before the window is gone */
static LRESULT CALLBACK named_window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                          DWORD_PTR data) {
    (void)data;
    if (message == WM_DESTROY) {
        annotate(hwnd, NULL);
        RemoveWindowSubclass(hwnd, named_window_proc, id);
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

HRESULT _cr_accessible_set_name(HWND hwnd, const wchar_t *name) {
    if (!name && !GetWindowSubclass(hwnd, named_window_proc, CR_NAME_SUBCLASS_ID, NULL)) return S_OK;
    HRESULT result = annotate(hwnd, name);
    if (FAILED(result)) return result;
    if (name) SetWindowSubclass(hwnd, named_window_proc, CR_NAME_SUBCLASS_ID, 0);
    else RemoveWindowSubclass(hwnd, named_window_proc, CR_NAME_SUBCLASS_ID);
    return result;
}

#endif /* _WIN32 */
