/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * For tests of numbers in a program which has set a locale with a decimal comma for the C library. At the top of the test:
 *
 *     char before[128];
 *     if (!cr_test_set_comma_locale(before)) SKIP_TEST(CR_TEST_NO_COMMA_LOCALE);
 *     ... collect the results ...
 *     setlocale(LC_NUMERIC, before);
 *     ... the assertions (they return from the test, so the locale has to be back before) ...
 */
#ifndef APEKITTEN_TESTS_COMMA_LOCALE_H
#define APEKITTEN_TESTS_COMMA_LOCALE_H

#include <locale.h>
#include <stdio.h>
#include <string.h>

#define CR_TEST_NO_COMMA_LOCALE \
    "no locale with a decimal comma on this system, install de_DE.UTF-8 (the image of docker/Dockerfile has it)"

/* Does the C library write "0,5" now? */
static inline int cr_test_c_library_writes_a_comma(void) {
    char half[16];
    snprintf(half, sizeof(half), "%.1f", 0.5);
    return strcmp(half, "0,5") == 0;
}

/* `before` gets the name of the locale to go back to. 0, with nothing changed, when the system has none with a comma. */
static inline int cr_test_set_comma_locale(char before[128]) {
    static const char *const names[] = {
        "de_DE.UTF-8", "de_DE.utf8", "de_DE", "ru_RU.UTF-8", "fr_FR.UTF-8", "de-DE", "German_Germany"
    };
    snprintf(before, 128, "%s", setlocale(LC_NUMERIC, NULL));
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (setlocale(LC_NUMERIC, names[i]) && cr_test_c_library_writes_a_comma()) return 1;
    }
    setlocale(LC_NUMERIC, before);
    return 0;
}

#endif /* APEKITTEN_TESTS_COMMA_LOCALE_H */
