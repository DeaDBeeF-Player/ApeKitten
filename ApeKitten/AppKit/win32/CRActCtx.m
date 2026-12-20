/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The visual style (common controls 6) in a program whose EXE has no manifest: libapekitten.dll carries app.manifest
 * as its resource 2 (app_dll.rc) and makes it the activation context around the calls which need it. A module without
 * that resource (a program which links the backend statically, and has the manifest itself) has no context here.
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"

#define CR_DLL_MANIFEST 2 /* ISOLATIONAWARE_MANIFEST_RESOURCE_ID */

static HANDLE g_context = INVALID_HANDLE_VALUE;

static WINBOOL CALLBACK _cr_actctx_make(PINIT_ONCE once, PVOID parameter, PVOID *result) {
    (void)once;
    (void)parameter;
    (void)result;
    HMODULE module;
    WCHAR path[MAX_PATH];
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            (LPCWSTR)&g_context, &module) ||
        !FindResourceW(module, MAKEINTRESOURCEW(CR_DLL_MANIFEST), MAKEINTRESOURCEW(24) /* RT_MANIFEST */) ||
        !GetModuleFileNameW(module, path, MAX_PATH)) {
        return TRUE;
    }
    ACTCTXW context = { 0 };
    context.cbSize = sizeof(context);
    context.dwFlags = ACTCTX_FLAG_RESOURCE_NAME_VALID | ACTCTX_FLAG_HMODULE_VALID;
    context.lpSource = path;
    context.lpResourceName = MAKEINTRESOURCEW(CR_DLL_MANIFEST);
    context.hModule = module;
    g_context = CreateActCtxW(&context);
    return TRUE;
}

_CRActCtxScope _cr_actctx_enter(void) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    InitOnceExecuteOnce(&once, _cr_actctx_make, NULL, NULL);
    _CRActCtxScope scope = { 0, 0 };
    ULONG_PTR cookie = 0;
    if (g_context != INVALID_HANDLE_VALUE && ActivateActCtx(g_context, &cookie)) {
        scope.cookie = cookie;
        scope.active = 1;
    }
    return scope;
}

void _cr_actctx_leave(_CRActCtxScope *scope) {
    if (scope->active) DeactivateActCtx(0, scope->cookie);
}

#endif /* _WIN32 */
