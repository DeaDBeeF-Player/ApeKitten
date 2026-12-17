#import <Foundation/Foundation.h>
#import "test_harness.h"
#include <stdlib.h>
#include <unistd.h>

int g_tests_run = 0;
int g_tests_failed = 0;
int g_current_test_failed = 0;

extern void run_runtime_tests(void);
extern void run_arc_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_appkit_tests(void);
extern void run_metal_tests(void);

extern int run_last_window_quits_scenario(void);
extern int run_sigterm_in_menu_scenario(void);

static int g_suite_finished = 0;

/* Code under test can call exit(), for example -terminate: without a run loop: that must not pass for success. */
static void fail_if_ended_early(void) {
    if (!g_suite_finished) {
        fprintf(stderr, "\nFAIL: the test program exited before all tests had run (%d started, %d failed)\n",
                g_tests_run, g_tests_failed);
        fflush(NULL);
        _exit(1);
    }
}

int main(int argc, const char *argv[]) {
    /* a test which needs a process of its own runs this program again */
    if (argc > 1 && strcmp(argv[1], "--last-window-quits") == 0) {
        @autoreleasepool {
            return run_last_window_quits_scenario();
        }
    }
    if (argc > 1 && strcmp(argv[1], "--sigterm-in-menu") == 0) {
        @autoreleasepool {
            return run_sigterm_in_menu_scenario();
        }
    }
    atexit(fail_if_ended_early);

    @autoreleasepool {
        run_runtime_tests();
        run_arc_tests();
        run_dispatch_tests();
        run_foundation_tests();
        run_appkit_tests();
        run_metal_tests();
    }

    g_suite_finished = 1;
    printf("\nSummary: %d/%d tests passed\n", g_tests_run - g_tests_failed, g_tests_run);
    return g_tests_failed == 0 ? 0 : 1;
}
