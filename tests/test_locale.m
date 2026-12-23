/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The locale of the C library after the start of the application object. GTK sets the user's one in all categories
 * unless it is told not to; a program which keeps the number format "C" then wrote decimal commas. Each case runs in a
 * process of its own, which starts in the locale "C" with C.UTF-8 as the user's locale (it is always there, one with a
 * decimal comma often is not; the names of the categories tell the same). Suite "locale" (--suite=locale).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_gtk.h"
#include <locale.h>
#include <sys/wait.h>

#define USER_LOCALE "C.UTF-8"

/* --- the child --- */

static int expect_category(const char *name, int category, const char *expected) {
    const char *found = setlocale(category, NULL);
    if (strcmp(found, expected) == 0) return 0;
    fprintf(stderr, "  %s is %s, not %s\n", name, found, expected);
    return 1;
}

int run_locale_scenario(const char *name) {
    if (strcmp(name, "not-set") == 0) {
        [NSApplication sharedApplication];
        return expect_category("LC_NUMERIC", LC_NUMERIC, "C") + expect_category("LC_CTYPE", LC_CTYPE, USER_LOCALE) +
               expect_category("LC_MESSAGES", LC_MESSAGES, USER_LOCALE) +
               expect_category("LC_TIME", LC_TIME, USER_LOCALE) +
               expect_category("LC_COLLATE", LC_COLLATE, USER_LOCALE);
    }
    if (strcmp(name, "all-but-numbers") == 0) {
        if (!setlocale(LC_ALL, "")) return 10;
        setlocale(LC_NUMERIC, "C");
    } else if (strcmp(name, "one-category") == 0) {
        if (!setlocale(LC_MESSAGES, "")) return 10;
    } else if (strcmp(name, "all") == 0) {
        if (!setlocale(LC_ALL, "")) return 10;
    } else {
        fprintf(stderr, "  unknown scenario %s\n", name);
        return 11;
    }
    char *before = g_strdup(setlocale(LC_ALL, NULL));
    [NSApplication sharedApplication];
    int res = expect_category("the locale", LC_ALL, before);
    g_free(before);
    return res;
}

/* --- the parent --- */

/* The exit status of the case, -1 when it did not start or was killed */
static int run_case(const char *scenario) {
    char *arg = g_strdup_printf("--locale-scenario=%s", scenario);
    char *argv[] = { "/proc/self/exe", arg, NULL };
    char **env = g_get_environ();
    env = g_environ_setenv(env, "LC_ALL", USER_LOCALE, TRUE);
    int status = 0;
    GError *error = NULL;
    /* "/proc/self/exe" is resolved by the child */
    gboolean ran = g_spawn_sync(NULL, argv, env, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
    if (!ran) fprintf(stderr, "  cannot start the child: %s\n", error->message);
    g_clear_error(&error);
    g_strfreev(env);
    g_free(arg);
    return ran && WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static void test_locale_of_a_program_which_sets_none_is_the_users_except_for_numbers(void) {
    ASSERT_EQ(run_case("not-set"), 0);
}

static void test_locale_of_a_program_which_keeps_the_number_format_stays(void) {
    ASSERT_EQ(run_case("all-but-numbers"), 0);
}

static void test_locale_of_a_program_which_sets_one_category_stays(void) {
    ASSERT_EQ(run_case("one-category"), 0);
}

static void test_locale_of_a_program_which_sets_the_users_stays(void) {
    ASSERT_EQ(run_case("all"), 0);
}

void run_locale_tests(void) {
    RUN_TEST(test_locale_of_a_program_which_sets_none_is_the_users_except_for_numbers);
    RUN_TEST(test_locale_of_a_program_which_keeps_the_number_format_stays);
    RUN_TEST(test_locale_of_a_program_which_sets_one_category_stays);
    RUN_TEST(test_locale_of_a_program_which_sets_the_users_stays);
}
