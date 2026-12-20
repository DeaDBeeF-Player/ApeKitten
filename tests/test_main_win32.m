/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The test program on Windows (Makefile.windows) */

#import <Foundation/Foundation.h>
#import "test_harness.h"
#import "win32/test_layout.h"
#include <signal.h>
#include <windows.h>

/* A crash or a hang ends the program at once, with the name of the test: wine cannot be left to it, as its debugger
   is off and after a stack overflow it ends the thread only, leaving the process to run on. */

#define TEST_LIMIT_SECONDS 60

static const char *volatile g_test_name = "(none)";
static volatile int g_test_running;
static volatile ULONGLONG g_test_since;

void cr_test_mark(const char *name, int running) {
    g_test_since = GetTickCount64();
    g_test_name = name;
    g_test_running = running;
}

/* Neither stdio, whose locks the failing thread may hold, nor much stack, of which an overflow leaves little */
static void die(UINT status, const char *what, unsigned long code, void *address) {
    static char message[512];
    static DWORD written;
    int length = wsprintfA(message, "\n[FAIL] %s%s: %s", g_test_running ? "" : "after ", g_test_name, what);
    if (code) length += wsprintfA(message + length, " (code 0x%08lx at %p)", code, address);
    message[length++] = '\n';
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), message, (DWORD)length, &written, NULL);
    TerminateProcess(GetCurrentProcess(), status);
}

static LONG WINAPI on_stack_overflow(EXCEPTION_POINTERS *info) {
    if (info->ExceptionRecord->ExceptionCode == EXCEPTION_STACK_OVERFLOW) {
        die(3, "stack overflow", EXCEPTION_STACK_OVERFLOW, info->ExceptionRecord->ExceptionAddress);
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static LONG WINAPI on_unhandled_exception(EXCEPTION_POINTERS *info) {
    die(3, "unhandled exception", info->ExceptionRecord->ExceptionCode, info->ExceptionRecord->ExceptionAddress);
    return EXCEPTION_EXECUTE_HANDLER;
}

/* abort(), which failed asserts and uncaught C++ exceptions end in */
static void on_abort(int signal_number) {
    (void)signal_number;
    die(3, "abort", 0, NULL);
}

static DWORD WINAPI watchdog(void *unused) {
    (void)unused;
    for (;;) {
        Sleep(1000);
        if (GetTickCount64() - g_test_since > TEST_LIMIT_SECONDS * 1000) {
            die(4, "no end within the time limit", 0, NULL);
        }
    }
    return 0;
}

static void guard_against_crashes(void) {
    AddVectoredExceptionHandler(1, on_stack_overflow);
    SetUnhandledExceptionFilter(on_unhandled_exception);
    signal(SIGABRT, on_abort);
    g_test_since = GetTickCount64();
    CloseHandle(CreateThread(NULL, 0, watchdog, NULL, 0, NULL));
}

int g_tests_run = 0;
int g_tests_failed = 0;
int g_current_test_failed = 0;
int g_tests_skipped = 0;
int g_current_test_skipped = 0;
int g_tests_expected_failed = 0;
int g_tests_unexpected_passed = 0;

int cr_test_expects_failure(const char *name) {
    (void)name;
    return 0;
}

extern void run_runtime_tests(void);
extern void run_runtime_thread_tests(void);
extern void run_ref_table_tests(void);
extern void run_arc_tests(void);
extern void run_msgsendsuper_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_win32_drawing_tests(void);
extern void run_image_drawing_tests(void);
extern void run_affine_transform_tests(void);
extern void run_bitmap_context_tests(void);
extern void run_win32_window_tests(void);
extern void run_win32_sample_tests(void);
extern void run_win32_control_tests(void);
extern void run_win32_container_tests(void);
extern void run_win32_tabs_text_tests(void);
extern void run_win32_popover_tests(void);
extern void run_win32_cell_editing_tests(void);
extern void run_view_order_tests(void);
extern void run_stack_layout_tests(void);
extern void run_table_layout_tests(void);
extern void run_view_layout_tests(void);
extern void run_app_modal_tests(void);
extern void run_url_session_tests(void);
extern void run_win32_file_tests(void);
extern void run_about_rtf_tests(void);
extern void run_win32_about_tests(void);
extern void run_key_events_tests(void);
extern void run_recycle_tests(void);
extern void run_win32_dll_tests(void);
extern void run_win32_action_tests(void);
extern void run_win32_dnd_tests(void);
extern void run_win32_appearance_tests(void);
extern void run_win32_workspace_tests(void);
extern void run_win32_sidebar_tests(void);
extern void run_win32_combo_box_tests(void);
extern void run_win32_toolbar_tests(void);

int main(void) {
    /* every line at once, so that the output of a crash is complete */
    setvbuf(stdout, NULL, _IONBF, 0);
    guard_against_crashes();
    cr_test_use_us_layout(); /* whatever the computer's keyboard layout is */
    @autoreleasepool {
        run_runtime_tests();
        run_runtime_thread_tests();
        run_ref_table_tests();
        run_arc_tests();
        run_msgsendsuper_tests();
        run_dispatch_tests();
        run_foundation_tests();
        run_url_session_tests();
        run_win32_file_tests();
        run_recycle_tests();
        run_win32_drawing_tests();
        run_image_drawing_tests();
        run_affine_transform_tests();
        run_bitmap_context_tests();
        run_win32_window_tests();
        run_key_events_tests();
        run_win32_control_tests();
        run_win32_container_tests();
        run_win32_tabs_text_tests();
        run_win32_popover_tests();
        run_win32_cell_editing_tests();
        run_view_order_tests();
        run_stack_layout_tests();
        run_table_layout_tests();
        run_view_layout_tests();
        run_app_modal_tests();
        run_about_rtf_tests();
        run_win32_about_tests();
        run_win32_action_tests();
        run_win32_dnd_tests();
        run_win32_appearance_tests();
        run_win32_workspace_tests();
        run_win32_sidebar_tests();
        run_win32_combo_box_tests();
        run_win32_toolbar_tests();
        run_win32_sample_tests();
        run_win32_dll_tests();
    }
    printf("\nSummary: %d/%d tests passed\n", g_tests_run - g_tests_failed, g_tests_run);
    return g_tests_failed == 0 ? 0 : 1;
}
