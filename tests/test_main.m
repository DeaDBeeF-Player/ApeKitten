#import <Foundation/Foundation.h>
#import "test_harness.h"
#include <stdlib.h>
#include <unistd.h>

int g_tests_run = 0;
int g_tests_failed = 0;
int g_current_test_failed = 0;
int g_tests_skipped = 0;
int g_current_test_skipped = 0;

extern void run_runtime_tests(void);
extern void run_arc_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_metal_tests(void);

/* The widget tests (test_appkit.m) are built only when the Makefile defines CR_TEST_APPKIT (GTK4 for now) */
#if CR_TEST_APPKIT
extern void run_appkit_tests(void);
extern int run_last_window_quits_scenario(void);
extern int run_sigterm_in_menu_scenario(void);
#endif

typedef struct {
    const char *name;
    int core; /* backend independent: runs on every GTK backend, selected by --suite=core */
    void (*run)(void);
} TestSuite;

static const TestSuite g_suites[] = {
    { "runtime", 1, run_runtime_tests },
    { "arc", 1, run_arc_tests },
    { "dispatch", 1, run_dispatch_tests },
    { "foundation", 1, run_foundation_tests },
#if CR_TEST_APPKIT
    { "appkit", 0, run_appkit_tests },
#endif
    { "metal", 1, run_metal_tests },
};
#define SUITE_COUNT (sizeof(g_suites) / sizeof(g_suites[0]))

/* Is suite `s` selected by the list "a,b,core"? A NULL list selects every suite. */
static int suite_selected(const TestSuite *s, const char *list) {
    if (!list) {
        return 1;
    }
    size_t nameLen = strlen(s->name);
    for (const char *p = list; *p;) {
        const char *end = strchr(p, ',');
        size_t len = end ? (size_t)(end - p) : strlen(p);
        if ((len == nameLen && strncmp(p, s->name, len) == 0) || (len == 4 && strncmp(p, "core", 4) == 0 && s->core)) {
            return 1;
        }
        p += len + (end ? 1 : 0);
    }
    return 0;
}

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
#if CR_TEST_APPKIT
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
#endif

    /* --suite=a,b (names: runtime arc dispatch foundation appkit metal; "core" = the backend independent ones) */
    const char *suites = NULL;
    for (int i = 1; i < argc; i++) {
        if (strncmp(argv[i], "--suite=", 8) == 0) {
            suites = argv[i] + 8;
        } else {
            fprintf(stderr, "usage: %s [--suite=core|runtime,arc,dispatch,foundation,appkit,metal]\n", argv[0]);
            return 2;
        }
    }
    int selected = 0;
    for (size_t i = 0; i < SUITE_COUNT; i++) {
        selected += suite_selected(&g_suites[i], suites);
    }
    if (selected == 0) {
        fprintf(stderr, "no test suite matches '%s' in this build\n", suites);
        return 2;
    }
    atexit(fail_if_ended_early);

    @autoreleasepool {
        for (size_t i = 0; i < SUITE_COUNT; i++) {
            if (suite_selected(&g_suites[i], suites)) {
                g_suites[i].run();
            }
        }
    }

    g_suite_finished = 1;
    printf("\nSummary: %d/%d tests passed\n", g_tests_run - g_tests_failed, g_tests_run);
    if (g_tests_skipped > 0) {
        printf("Skipped on this backend: %d\n", g_tests_skipped);
    }
    return g_tests_failed == 0 ? 0 : 1;
}
