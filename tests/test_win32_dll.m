/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* libapekitten.dll as a host with plugins uses it: runs dll-host.exe (tests/win32/dll_host.c), next to this program */
#ifdef _WIN32

#import <Foundation/Foundation.h>
#import "test_harness.h"
#include <windows.h>
#include <wchar.h>

static void test_dll_plugin_in_a_plain_host(void) {
    WCHAR program[MAX_PATH];
    DWORD length = GetModuleFileNameW(NULL, program, MAX_PATH);
    while (length > 0 && program[length - 1] != L'\\') length--;
    ASSERT_TRUE(length > 0 && length + 20 < MAX_PATH);
    wcscpy(program + length, L"dll-host.exe");

    STARTUPINFOW startup = { .cb = sizeof(startup), .dwFlags = STARTF_USESTDHANDLES };
    startup.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    startup.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
    startup.hStdError = GetStdHandle(STD_ERROR_HANDLE);
    PROCESS_INFORMATION process;
    ASSERT_TRUE(CreateProcessW(program, NULL, NULL, NULL, TRUE, 0, NULL, NULL, &startup, &process));
    DWORD waited = WaitForSingleObject(process.hProcess, 40000);
    if (waited != WAIT_OBJECT_0) {
        TerminateProcess(process.hProcess, 2); /* the process started here */
        WaitForSingleObject(process.hProcess, 5000);
    }
    DWORD code = 1;
    GetExitCodeProcess(process.hProcess, &code);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    ASSERT_EQ(waited, WAIT_OBJECT_0);
    ASSERT_EQ(code, 0);
}

void run_win32_dll_tests(void) {
    RUN_TEST(test_dll_plugin_in_a_plain_host);
}

#endif /* _WIN32 */
