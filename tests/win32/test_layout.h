/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The keyboard layouts of the tests (_cr_win32_layout_translate), so that they do not depend on that of the computer:
 * the US one, which the test program uses throughout, and the Russian one.
 */
#ifndef APEKITTEN_TEST_LAYOUT_H
#define APEKITTEN_TEST_LAYOUT_H

void cr_test_use_us_layout(void);
void cr_test_use_russian_layout(void);

#endif /* APEKITTEN_TEST_LAYOUT_H */
