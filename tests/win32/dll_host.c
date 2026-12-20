/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A host program in plain C, without a manifest, which links nothing of ApeKitten: it loads dll-plugin.dll (and so
 * libapekitten.dll), calls it, unloads it and loads it again. Ends with 0 if all went well. A crash or a hang ends it
 * with the name of the step.
 */
#ifdef _WIN32

#include <windows.h>
#include <commctrl.h> /* BCM_GETIDEALSIZE only: nothing of comctl32 is linked */
#include <stdio.h>

typedef int (*run_t)(const char *phase);

static const char *volatile g_step = "start";
static int g_failures;

static void check(int ok, const char *what) {
    if (!ok) {
        g_failures++;
        printf("  FAIL dll-host: %s\n", what);
    }
}

static LONG WINAPI on_crash(EXCEPTION_POINTERS *info) {
    printf("  FAIL dll-host, step \"%s\": unhandled exception 0x%08lx\n", g_step,
           info->ExceptionRecord->ExceptionCode);
    TerminateProcess(GetCurrentProcess(), 3);
    return EXCEPTION_EXECUTE_HANDLER;
}

static DWORD WINAPI watchdog(void *unused) {
    (void)unused;
    Sleep(30000);
    printf("  FAIL dll-host, step \"%s\": no end within the time limit\n", g_step);
    TerminateProcess(GetCurrentProcess(), 4);
    return 0;
}

/* Whether the button class which this thread gets now is that of common controls 6, which alone knows the ideal size
   of a button */
static int button_has_visual_style(void) {
    HWND button = CreateWindowExW(0, L"BUTTON", L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, NULL, NULL);
    SIZE ideal = { 0, 0 };
    int answers = button && SendMessageW(button, BCM_GETIDEALSIZE, 0, (LPARAM)&ideal);
    if (button) DestroyWindow(button);
    return answers;
}

static int run(HMODULE plugin, const char *phase) {
    run_t function = (run_t)(void *)GetProcAddress(plugin, "cr_plugin_run");
    return function ? function(phase) : 1;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    SetUnhandledExceptionFilter(on_crash);
    CloseHandle(CreateThread(NULL, 0, watchdog, NULL, 0, NULL));

    check(!button_has_visual_style(), "the host has no visual style of its own (else the test shows nothing)");
    check(!GetModuleHandleW(L"libapekitten.dll"), "ApeKitten is not there before the plugin");

    g_step = "load the plugin";
    HMODULE plugin = LoadLibraryW(L"dll-plugin.dll");
    if (!plugin) {
        printf("  FAIL dll-host: cannot load dll-plugin.dll (error %lu)\n", GetLastError());
        return 1;
    }
    g_step = "first run";
    g_failures += run(plugin, "first");

    g_step = "unload";
    check(FreeLibrary(plugin), "FreeLibrary");
    check(GetModuleHandleW(L"dll-plugin.dll") == plugin, "the plugin stays mapped");
    check(GetModuleHandleW(L"libapekitten.dll") != NULL, "ApeKitten stays mapped");

    g_step = "load again";
    HMODULE again = LoadLibraryW(L"dll-plugin.dll");
    check(again == plugin, "loading it again gives the same module");
    if (again) {
        g_step = "second run";
        g_failures += run(again, "again");
        FreeLibrary(again);
    }
    g_step = "end";
    check(!button_has_visual_style(), "the host's own controls are as before");
    return g_failures ? 1 : 0;
}

#endif /* _WIN32 */
