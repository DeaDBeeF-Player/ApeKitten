/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The test program on Windows (Makefile.windows) */

#import <Foundation/Foundation.h>
#import "test_harness.h"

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
extern void run_arc_tests(void);
extern void run_msgsendsuper_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_win32_drawing_tests(void);
extern void run_image_drawing_tests(void);
extern void run_affine_transform_tests(void);
extern void run_win32_window_tests(void);
extern void run_win32_sample_tests(void);
extern void run_win32_control_tests(void);
extern void run_win32_container_tests(void);
extern void run_view_order_tests(void);
extern void run_stack_layout_tests(void);
extern void run_table_layout_tests(void);
extern void run_app_modal_tests(void);
extern void run_url_session_tests(void);
extern void run_win32_file_tests(void);
extern void run_about_rtf_tests(void);
extern void run_win32_about_tests(void);
extern void run_key_events_tests(void);
extern void run_recycle_tests(void);

int main(void) {
    /* every line at once, so that the output of a crash is complete */
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        run_runtime_tests();
        run_runtime_thread_tests();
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
        run_win32_window_tests();
        run_key_events_tests();
        run_win32_control_tests();
        run_win32_container_tests();
        run_view_order_tests();
        run_stack_layout_tests();
        run_table_layout_tests();
        run_app_modal_tests();
        run_about_rtf_tests();
        run_win32_about_tests();
        run_win32_sample_tests();
    }
    printf("\nSummary: %d/%d tests passed\n", g_tests_run - g_tests_failed, g_tests_run);
    return g_tests_failed == 0 ? 0 : 1;
}
