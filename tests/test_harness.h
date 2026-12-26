/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_TEST_HARNESS_H
#define APEKITTEN_TEST_HARNESS_H

#include <stdio.h>
#include <string.h>
#if !defined(_WIN32) && !defined(__APPLE__)
#include "gtk_quiet_pump.h"
#endif

extern int g_tests_run;
extern int g_tests_failed;
extern int g_current_test_failed;
extern int g_tests_skipped;
extern int g_current_test_skipped;
extern int g_tests_expected_failed;
extern int g_tests_unexpected_passed;

/* Is the test named in the expectation list (tests/gtk3_expected_failures.txt)? The list is loaded on GTK3 only
   (test_main.m); on GTK4 this is always 0. Also marks the entry as used. */
extern int cr_test_expects_failure(const char *name);

/* A folder of this run of the test program for the files its tests write: absolute, with forward slashes, no trailing
   separator, made on first use, unique to the process (the suites of GTK 3 and GTK 4 and of other checkouts run at the
   same time and must not meet) and removed with what is in it when the program ends. On Windows it is in the
   temporary folder of the wine prefix, so it is there wherever the checkout is. A test which wants a file of its own
   makes it in here, and removes what it makes. CR_TEST_FILES, when set, names the folder instead (not removed). */
extern const char *cr_test_scratch_dir(void);

/* The test cannot run on this backend (a feature which it does not have, for example): it counts as neither run nor failed
   and the summary names how many were skipped. Use it at the top of the test, for example through
   CR_GTK_TEST_SKIP_ON_GTK3 (gtk_test_helpers.h). */
#define SKIP_TEST(reason) do { \
    fprintf(stderr, "  SKIP %s:%d: %s\n", __FILE__, __LINE__, (reason)); \
    g_current_test_skipped = 1; \
    return; \
} while (0)

/* (variadic: an expression with array or dictionary literals has commas outside parentheses) */
#define ASSERT_TRUE(...) do { \
    if (!(__VA_ARGS__)) { \
        fprintf(stderr, "  FAIL %s:%d: expected true: %s\n", __FILE__, __LINE__, #__VA_ARGS__); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

#define ASSERT_EQ(actual, expected) do { \
    long long _a = (long long)(actual); \
    long long _e = (long long)(expected); \
    if (_a != _e) { \
        fprintf(stderr, "  FAIL %s:%d: %s == %lld, expected %lld\n", \
                __FILE__, __LINE__, #actual, _a, _e); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

#define ASSERT_DOUBLE_EQ(actual, expected, eps) do { \
    double _a = (double)(actual); \
    double _e = (double)(expected); \
    double _d = _a - _e; \
    if (_d < 0) _d = -_d; \
    if (_d > (eps)) { \
        fprintf(stderr, "  FAIL %s:%d: %s == %f, expected %f\n", \
                __FILE__, __LINE__, #actual, _a, _e); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

#define ASSERT_STR_EQ(actual, expected) do { \
    const char *_a = (actual); \
    const char *_e = (expected); \
    if (!_a || !_e || strcmp(_a, _e) != 0) { \
        fprintf(stderr, "  FAIL %s:%d: %s == \"%s\", expected \"%s\"\n", \
                __FILE__, __LINE__, #actual, _a ? _a : "(null)", _e ? _e : "(null)"); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

/* Windows which a suite leaves visible: the test program counts the visible top-level windows of its process after
   every suite (GTK: the visible GtkWindows; Windows: EnumWindows). A suite ends with none, so the next one starts with
   a clean screen and its focus, selection and colour checks do not depend on what ran before. The function returns the
   count and describes the windows ("Type 'title'; ...") in `report`, then hides them. */
extern int cr_test_hide_leftover_windows(char *report, size_t size);
extern int g_tests_leaked_windows;

/* After a suite: a leak is a failure of its own */
static inline void cr_test_check_leftover_windows(const char *suite) {
    char report[1024] = "";
    int count = cr_test_hide_leftover_windows(report, sizeof(report));
    if (count > 0) {
        fprintf(stderr, "[LEAK] suite %s left %d visible window(s): %s\n", suite, count, report);
        g_tests_failed++;
        g_tests_leaked_windows += count;
    }
}

/* After a test (RUN_TEST): the same, and the test fails */
static inline int cr_test_left_windows_visible(const char *test) {
    char report[1024] = "";
    int count = cr_test_hide_leftover_windows(report, sizeof(report));
    if (count > 0) {
        fprintf(stderr, "  FAIL %s left %d visible window(s): %s\n", test, count, report);
        g_tests_leaked_windows += count;
    }
    return count > 0;
}

/* Before and after every test: the time it takes (CR_TEST_TIMES), and on Windows its name for the report of a crash or a
   hang (test_main.m, test_main_win32.m). The files which can have a main() of their own do without it. */
#if defined(PDFICON_STANDALONE) || defined(UTF_STANDALONE) || defined(UTF_TEXT_STANDALONE)
#define cr_test_mark(name, running) ((void)0)
#else
extern void cr_test_mark(const char *name, int running);
#endif

/* --only=a,b: run the tests whose name contains one of the substrings. NULL (the default, defined by the test
   program) runs every test. */
extern const char *g_tests_only;

static inline int cr_test_selected(const char *name) {
    if (!g_tests_only) return 1;
    const char *item = g_tests_only;
    while (*item) {
        size_t length = strcspn(item, ",");
        if (length > 0) {
            for (const char *at = name; *at; at++) {
                if (strncmp(at, item, length) == 0) return 1;
            }
        }
        item += length + (item[length] == ',');
    }
    return 0;
}

/* Every test runs in an autorelease pool of its own: what it made and released (a window, which a returned +1 object
   leaves in the pool) is gone when the test ends, not at the end of the program */
#ifdef __OBJC__
#define CR_TEST_CALL(fn) do { @autoreleasepool { fn(); } } while (0)
#else
#define CR_TEST_CALL(fn) fn()
#endif

#define RUN_TEST(fn) do { \
    if (!cr_test_selected(#fn)) break; \
    g_tests_run++; \
    g_current_test_failed = 0; \
    g_current_test_skipped = 0; \
    cr_test_mark(#fn, 1); \
    CR_TEST_CALL(fn); \
    cr_test_mark(#fn, 0); \
    if (!g_current_test_skipped && cr_test_left_windows_visible(#fn)) g_current_test_failed = 1; \
    int _expected = cr_test_expects_failure(#fn); \
    if (g_current_test_skipped) { \
        g_tests_run--; \
        g_tests_skipped++; \
        printf("[SKIP] %s\n", #fn); \
    } else if (g_current_test_failed && _expected) { \
        g_tests_expected_failed++; \
        printf("[XFAIL] %s (expected failure, see the expectation list)\n", #fn); \
    } else if (g_current_test_failed) { \
        g_tests_failed++; \
        fprintf(stderr, "[FAIL] %s\n", #fn); \
    } else if (_expected) { \
        g_tests_failed++; \
        g_tests_unexpected_passed++; \
        fprintf(stderr, "[XPASS] %s passed but is listed as an expected failure: remove it from the list\n", #fn); \
    } else { \
        printf("[PASS] %s\n", #fn); \
    } \
} while (0)

#endif /* APEKITTEN_TEST_HARNESS_H */
