/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What assistive technology reads for a window (_cr_accessible_name.h): Dynamic Annotation of Microsoft Active Accessibility */
#ifdef _WIN32

#define COBJMACROS
#include <windows.h>
#include <commctrl.h>
#include <initguid.h> /* the GUIDs of oleacc.h are defined here: no further library is linked */
#include <oleacc.h>
#include "_cr_accessible_name.h"

#define CR_NAME_SUBCLASS_ID 0x4e41
#define CR_ROW_SUBCLASS_ID 0x4e42

static HRESULT get_services(IAccPropServices **services) {
    return CoCreateInstance(&CLSID_AccPropServices, NULL, CLSCTX_INPROC_SERVER, &IID_IAccPropServices, (void **)services);
}

static HRESULT set_text(IAccPropServices *services, HWND hwnd, MSAAPROPID property, const wchar_t *text) {
    if (text) return IAccPropServices_SetHwndPropStr(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, property, text);
    return IAccPropServices_ClearHwndProps(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, &property, 1);
}

static HRESULT set_number(IAccPropServices *services, HWND hwnd, MSAAPROPID property, LONG number) {
    VARIANT value = { 0 }; /* as VariantInit, which would need oleaut32 */
    value.vt = VT_I4;
    value.lVal = number;
    return IAccPropServices_SetHwndProp(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, property, value);
}

/* LiveSetting_Property_GUID of UI Automation, and its values */
static const MSAAPROPID g_liveSetting = { 0xc12bcd8e, 0x2a8e, 0x4950, { 0x8a, 0xe7, 0x36, 0x25, 0x11, 0x1d, 0x58, 0xeb } };
enum { LIVE_OFF, LIVE_POLITE };
#ifndef EVENT_OBJECT_LIVEREGIONCHANGED /* (since Windows 8) */
#define EVENT_OBJECT_LIVEREGIONCHANGED 0x8019
#endif

static HRESULT annotate(HWND hwnd, const wchar_t *name, LONG liveSetting) {
    IAccPropServices *services = NULL;
    HRESULT result = get_services(&services);
    if (FAILED(result)) return result;
    result = set_text(services, hwnd, PROPID_ACC_NAME, name);
    if (SUCCEEDED(result) && liveSetting != LIVE_OFF) result = set_number(services, hwnd, g_liveSetting, liveSetting);
    if (!name) IAccPropServices_ClearHwndProps(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, &g_liveSetting, 1);
    IAccPropServices_Release(services);
    return result;
}

/* Only a window with a name has this: the annotation has to be removed before the window is gone */
static LRESULT CALLBACK named_window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                          DWORD_PTR data) {
    (void)data;
    if (message == WM_DESTROY) {
        annotate(hwnd, NULL, LIVE_OFF);
        RemoveWindowSubclass(hwnd, named_window_proc, id);
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

static HRESULT name_window(HWND hwnd, const wchar_t *name, LONG liveSetting) {
    if (!name && !GetWindowSubclass(hwnd, named_window_proc, CR_NAME_SUBCLASS_ID, NULL)) return S_OK;
    HRESULT result = annotate(hwnd, name, liveSetting);
    if (FAILED(result)) return result;
    if (name) SetWindowSubclass(hwnd, named_window_proc, CR_NAME_SUBCLASS_ID, 0);
    else RemoveWindowSubclass(hwnd, named_window_proc, CR_NAME_SUBCLASS_ID);
    return result;
}

HRESULT _cr_accessible_set_name(HWND hwnd, const wchar_t *name) { return name_window(hwnd, name, LIVE_OFF); }

HRESULT _cr_accessible_say(HWND hwnd, const wchar_t *text) {
    HRESULT result = name_window(hwnd, text, LIVE_POLITE);
    if (text && SUCCEEDED(result)) NotifyWinEvent(EVENT_OBJECT_LIVEREGIONCHANGED, hwnd, OBJID_CLIENT, CHILDID_SELF);
    return result;
}

/* --- The row of a menu --- */

static HRESULT clear_row(HWND hwnd) {
    static const MSAAPROPID *const all[] = { &PROPID_ACC_NAME, &PROPID_ACC_KEYBOARDSHORTCUT, &PROPID_ACC_ROLE,
                                             &PROPID_ACC_STATE };
    MSAAPROPID properties[4];
    IAccPropServices *services = NULL;
    HRESULT result = get_services(&services);
    if (FAILED(result)) return result;
    for (int i = 0; i < 4; i++) properties[i] = *all[i];
    result = IAccPropServices_ClearHwndProps(services, hwnd, (DWORD)OBJID_CLIENT, CHILDID_SELF, properties, 4);
    IAccPropServices_Release(services);
    return result;
}

static LRESULT CALLBACK row_window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR data) {
    (void)data;
    if (message == WM_DESTROY) {
        clear_row(hwnd);
        RemoveWindowSubclass(hwnd, row_window_proc, id);
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

HRESULT _cr_accessible_set_row(HWND hwnd, const wchar_t *name, const wchar_t *shortcut, LONG states) {
    if (!name) {
        if (!GetWindowSubclass(hwnd, row_window_proc, CR_ROW_SUBCLASS_ID, NULL)) return S_OK;
        RemoveWindowSubclass(hwnd, row_window_proc, CR_ROW_SUBCLASS_ID);
        return clear_row(hwnd);
    }
    IAccPropServices *services = NULL;
    HRESULT result = get_services(&services);
    if (FAILED(result)) return result;
    SetWindowSubclass(hwnd, row_window_proc, CR_ROW_SUBCLASS_ID, 0);
    result = set_text(services, hwnd, PROPID_ACC_NAME, name);
    if (SUCCEEDED(result)) result = set_text(services, hwnd, PROPID_ACC_KEYBOARDSHORTCUT, shortcut);
    if (SUCCEEDED(result)) result = set_number(services, hwnd, PROPID_ACC_ROLE, ROLE_SYSTEM_MENUITEM);
    if (SUCCEEDED(result)) {
        states |= STATE_SYSTEM_FOCUSABLE | STATE_SYSTEM_FOCUSED;
        result = set_number(services, hwnd, PROPID_ACC_STATE, states);
    }
    IAccPropServices_Release(services);
    /* (the object is the same one for each row: who follows the focus may take the event for one it has seen) */
    NotifyWinEvent(EVENT_OBJECT_FOCUS, hwnd, OBJID_CLIENT, CHILDID_SELF);
    NotifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwnd, OBJID_CLIENT, CHILDID_SELF);
    return result;
}

#endif /* _WIN32 */
