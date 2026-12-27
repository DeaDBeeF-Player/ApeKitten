/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The names which native controls have for a screen reader (accessible_names.h) */
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <oleacc.h>
#include "accessible_names.h"

HRESULT cr_test_accessible_name(HWND hwnd, wchar_t *name, int size) {
    IAccessible *object = NULL;
    HRESULT result = AccessibleObjectFromWindow(hwnd, (DWORD)OBJID_CLIENT, &IID_IAccessible, (void **)&object);
    name[0] = 0;
    if (FAILED(result)) return result;
    VARIANT self;
    VariantInit(&self);
    self.vt = VT_I4;
    self.lVal = CHILDID_SELF;
    BSTR text = NULL;
    result = IAccessible_get_accName(object, self, &text);
    if (text) {
        lstrcpynW(name, text, size);
        SysFreeString(text);
    }
    IAccessible_Release(object);
    return result;
}

/* --- The stand-in for AccPropServices --- */

static struct {
    HWND hwnd;
    wchar_t name[100], shortcut[40];
    LONG role, states, liveSetting;
} g_names[8];
/* LiveSetting_Property_GUID of UI Automation */
static const GUID g_liveSetting = { 0xc12bcd8e, 0x2a8e, 0x4950, { 0x8a, 0xe7, 0x36, 0x25, 0x11, 0x1d, 0x58, 0xeb } };
static DWORD g_registration;

static int index_of(HWND hwnd) {
    for (int i = 0; i < 8; i++) {
        if (g_names[i].hwnd == hwnd) return i;
    }
    return -1;
}

const wchar_t *cr_test_annotated_name(HWND hwnd) {
    int i = index_of(hwnd);
    return i < 0 ? NULL : g_names[i].name;
}

CRTestAnnotations cr_test_annotations(HWND hwnd) {
    CRTestAnnotations all = { 0, 0, 0, NULL };
    int i = index_of(hwnd);
    if (i < 0) return all;
    all.role = g_names[i].role;
    all.states = g_names[i].states;
    all.liveSetting = g_names[i].liveSetting;
    if (g_names[i].shortcut[0]) all.shortcut = g_names[i].shortcut;
    return all;
}

/* (both objects are static: nothing is counted) */
static HRESULT WINAPI services_query(IAccPropServices *self, REFIID iid, void **object) {
    BOOL known = IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &IID_IAccPropServices);
    *object = known ? self : NULL;
    return known ? S_OK : E_NOINTERFACE;
}

static ULONG WINAPI services_count(IAccPropServices *self) {
    (void)self;
    return 1;
}

static HRESULT WINAPI services_set_name(IAccPropServices *self, HWND hwnd, DWORD object, DWORD child, MSAAPROPID property,
                                        LPCWSTR text) {
    (void)self;
    if (!IsWindow(hwnd) || object != (DWORD)OBJID_CLIENT || child != CHILDID_SELF) return E_INVALIDARG;
    int i = index_of(hwnd);
    if (IsEqualGUID(&property, &PROPID_ACC_KEYBOARDSHORTCUT)) {
        if (i < 0) return E_INVALIDARG; /* (the name is set first) */
        lstrcpynW(g_names[i].shortcut, text, 40);
        return S_OK;
    }
    if (!IsEqualGUID(&property, &PROPID_ACC_NAME)) return E_INVALIDARG;
    if (i < 0) {
        i = index_of(NULL);
        if (i < 0) return E_OUTOFMEMORY;
        ZeroMemory(&g_names[i], sizeof(g_names[i]));
    }
    g_names[i].hwnd = hwnd;
    lstrcpynW(g_names[i].name, text, 100);
    return S_OK;
}

static HRESULT WINAPI services_set_number(IAccPropServices *self, HWND hwnd, DWORD object, DWORD child, MSAAPROPID property,
                                          VARIANT value) {
    (void)self;
    int i = index_of(hwnd);
    if (i < 0 || object != (DWORD)OBJID_CLIENT || child != CHILDID_SELF || value.vt != VT_I4) return E_INVALIDARG;
    if (IsEqualGUID(&property, &PROPID_ACC_ROLE)) g_names[i].role = value.lVal;
    else if (IsEqualGUID(&property, &PROPID_ACC_STATE)) g_names[i].states = value.lVal;
    else if (IsEqualGUID(&property, &g_liveSetting)) g_names[i].liveSetting = value.lVal;
    else return E_INVALIDARG;
    return S_OK;
}

static HRESULT WINAPI services_clear(IAccPropServices *self, HWND hwnd, DWORD object, DWORD child,
                                     const MSAAPROPID *properties, int count) {
    (void)self;
    if (!IsWindow(hwnd) || object != (DWORD)OBJID_CLIENT || child != CHILDID_SELF || count < 1) return E_INVALIDARG;
    int i = index_of(hwnd);
    for (int p = 0; i >= 0 && p < count; p++) {
        if (IsEqualGUID(&properties[p], &PROPID_ACC_NAME)) g_names[i].hwnd = NULL; /* (it goes with all the others) */
        else if (IsEqualGUID(&properties[p], &PROPID_ACC_KEYBOARDSHORTCUT)) g_names[i].shortcut[0] = 0;
    }
    return S_OK;
}

/* (what is not used is NULL) */
static IAccPropServicesVtbl g_servicesTable = {
    .QueryInterface = services_query, .AddRef = services_count, .Release = services_count,
    .SetHwndProp = services_set_number, .SetHwndPropStr = services_set_name, .ClearHwndProps = services_clear,
};
static IAccPropServices g_services = { &g_servicesTable };

static HRESULT WINAPI factory_query(IClassFactory *self, REFIID iid, void **object) {
    BOOL known = IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &IID_IClassFactory);
    *object = known ? self : NULL;
    return known ? S_OK : E_NOINTERFACE;
}

static ULONG WINAPI factory_count(IClassFactory *self) {
    (void)self;
    return 1;
}

static HRESULT WINAPI factory_create(IClassFactory *self, IUnknown *outer, REFIID iid, void **object) {
    (void)self;
    (void)outer;
    return services_query(&g_services, iid, object);
}

static HRESULT WINAPI factory_lock(IClassFactory *self, BOOL lock) {
    (void)self;
    (void)lock;
    return S_OK;
}

static IClassFactoryVtbl g_factoryTable = { factory_query, factory_count, factory_count, factory_create, factory_lock };
static IClassFactory g_factory = { &g_factoryTable };

HRESULT cr_test_annotations_begin(void) {
    ZeroMemory(g_names, sizeof(g_names));
    return CoRegisterClassObject(&CLSID_AccPropServices, (IUnknown *)&g_factory, CLSCTX_INPROC_SERVER,
                                 REGCLS_MULTIPLEUSE, &g_registration);
}

void cr_test_annotations_end(void) {
    CoRevokeClassObject(g_registration);
}
