/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_TEST_HARNESS_H
#define APEKITTEN_TEST_HARNESS_H

#include <stdio.h>
#include <string.h>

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

/* The test cannot run on this backend (a feature which a later plan item adds): it counts as neither run nor failed
   and the summary names how many were skipped. Use it at the top of the test, for example through
   CR_GTK_TEST_SKIP_ON_GTK3 (gtk_test_helpers.h). */
#define SKIP_TEST(reason) do { \
    fprintf(stderr, "  SKIP %s:%d: %s\n", __FILE__, __LINE__, (reason)); \
    g_current_test_skipped = 1; \
    return; \
} while (0)

#define ASSERT_TRUE(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "  FAIL %s:%d: expected true: %s\n", __FILE__, __LINE__, #cond); \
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

/* On Windows a crash or a hang is reported with the name of the test (test_main_win32.m) */
#ifdef _WIN32
extern void cr_test_mark(const char *name, int running);
#else
#define cr_test_mark(name, running) ((void)0)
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

#define RUN_TEST(fn) do { \
    if (!cr_test_selected(#fn)) break; \
    g_tests_run++; \
    g_current_test_failed = 0; \
    g_current_test_skipped = 0; \
    cr_test_mark(#fn, 1); \
    fn(); \
    cr_test_mark(#fn, 0); \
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
