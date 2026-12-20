/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A module (EXE or DLL) with Objective-C in it is never unmapped, as on macOS: the runtime keeps pointers to its
 * classes, categories, selectors and constant strings for ever. In a file of its own, since windows.h and objc.h do
 * not agree on what BOOL is.
 */
#ifdef _WIN32

#include <windows.h>

/* address: anywhere inside the module */
void _cr_objc_pin_module(const void *address) {
    HMODULE module;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCWSTR)address,
                       &module);
}

#endif /* _WIN32 */
