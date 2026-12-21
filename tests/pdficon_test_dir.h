/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The directory of the test PDF images, for the icon tests (test_pdficon.c, test_pdficon_cg.m, test_nsimage_pdf.m,
 * test_hidpi.m). The directory is part of the checkout (tests/data/pdficon/icons, relative to the root of ApeKitten, the
 * working directory of every test run) or named by PDFICON_IMAGES_DIR. A missing directory is a FAILURE of the test
 * which needs it, never a skip: a broken checkout or a sync which forgot the files must not pass silently.
 *
 *   pdficon_test_find_dir(env, fallback, out, size)   the lookup, with the candidates as arguments (testable)
 *   pdficon_test_images_dir()                         the lookup with the real candidates, cached
 *   ASSERT_ICON_DIR(dir)                              fails the running test with a clear message when dir is NULL
 */
#ifndef PDFICON_TEST_DIR_H
#define PDFICON_TEST_DIR_H

#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>

#define PDFICON_TEST_PROBE "btnplayTemplate.pdf"
#define PDFICON_TEST_DEFAULT_DIR "tests/data/pdficon/icons"

/* Finds the directory among env (may be NULL) and fallback (may be NULL): the first one which holds the probe file.
   Copies it to out and returns 1; returns 0 when there is none. */
static inline int pdficon_test_find_dir(const char *env, const char *fallback, char *out, size_t size) {
    const char *cand[2] = { env, fallback };
    for (int i = 0; i < 2; i++) {
        if (!cand[i] || !cand[i][0]) {
            continue;
        }
        char path[1200];
        int n = snprintf(path, sizeof(path), "%s/%s", cand[i], PDFICON_TEST_PROBE);
        if (n < 0 || (size_t)n >= sizeof(path) || (size_t)snprintf(out, size, "%s", cand[i]) >= size) {
            continue;
        }
        FILE *f = fopen(path, "rb");
        if (f) {
            fclose(f);
            return 1;
        }
    }
    return 0;
}

/* The message of a missing directory: what was looked for, where, and what to do */
static inline void pdficon_test_missing_message(const char *env, const char *fallback, char *out, size_t size) {
    snprintf(out, size,
             "the test PDF images are missing: no %s in PDFICON_IMAGES_DIR (%s) or in %s (a broken checkout, or the "
             "directory was not copied to this machine); the icon tests do not skip, they fail",
             PDFICON_TEST_PROBE, env && env[0] ? env : "not set", fallback ? fallback : "no default");
}

static inline const char *pdficon_test_images_dir(void) {
    static char dir[1024];
    static int found = -1;
    if (found < 0) {
        found = pdficon_test_find_dir(getenv("PDFICON_IMAGES_DIR"), PDFICON_TEST_DEFAULT_DIR, dir, sizeof(dir));
    }
    return found ? dir : NULL;
}

/* Needs test_harness.h (g_current_test_failed); use it at the top of a test, in the place of SKIP_TEST */
#define ASSERT_ICON_DIR(dir) do { \
    if (!(dir)) { \
        char _msg[600]; \
        pdficon_test_missing_message(getenv("PDFICON_IMAGES_DIR"), PDFICON_TEST_DEFAULT_DIR, _msg, sizeof(_msg)); \
        fprintf(stderr, "  FAIL %s:%d: %s\n", __FILE__, __LINE__, _msg); \
        g_current_test_failed = 1; \
        return; \
    } \
} while (0)

#endif
