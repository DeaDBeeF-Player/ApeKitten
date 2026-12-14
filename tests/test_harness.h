#ifndef APPKITLINUX_TEST_HARNESS_H
#define APPKITLINUX_TEST_HARNESS_H

#include <stdio.h>
#include <string.h>

extern int g_tests_run;
extern int g_tests_failed;
extern int g_current_test_failed;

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

#define RUN_TEST(fn) do { \
    g_tests_run++; \
    g_current_test_failed = 0; \
    fn(); \
    if (g_current_test_failed) { \
        g_tests_failed++; \
        fprintf(stderr, "[FAIL] %s\n", #fn); \
    } else { \
        printf("[PASS] %s\n", #fn); \
    } \
} while (0)

#endif /* APPKITLINUX_TEST_HARNESS_H */
