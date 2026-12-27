/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The access keys which are chosen from the titles of menu items (_CRMenuAccessKeys.h). On all backends.
 * Suite "menu_access_keys" ("menuaccesskeys" on GTK).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRMenuAccessKeys.h"

/* The keys with a space between them, "-" for none */
static const char *keys_of(NSArray<NSString *> *titles) {
    NSMutableArray<NSString *> *shown = [NSMutableArray array];
    for (NSString *key in _CRMenuAccessKeysForTitles(titles, NULL)) [shown addObject:key.length > 0 ? key : @"-"];
    return [shown componentsJoinedByString:@" "].UTF8String;
}

static void test_the_first_letter_in_upper_case(void) {
    ASSERT_STR_EQ(keys_of(@[ @"File", @"edit", @"View" ]), "F E V");
}

static void test_a_taken_first_letter_gives_way_to_the_next_word(void) {
    /* as in the menus of Windows programs: Save S, Save as A */
    ASSERT_STR_EQ(keys_of(@[ @"New tab", @"New window", @"New Markdown tab", @"Save", @"Save as" ]), "N W M S A");
}

static void test_then_any_letter_or_digit(void) {
    ASSERT_STR_EQ(keys_of(@[ @"Save", @"Save", @"Save", @"S1" ]), "S A V 1");
}

static void test_rows_get_the_best_keys_in_their_order(void) {
    /* the first row takes the letter which the second one begins with, not the other way round */
    ASSERT_STR_EQ(keys_of(@[ @"Print", @"Print all", @"Add" ]), "P A D");
}

static void test_none_when_nothing_is_free(void) {
    ASSERT_STR_EQ(keys_of(@[ @"A", @"a", @"", @"…", @"B" ]), "A - - - B");
    ASSERT_EQ(_CRMenuAccessKeysForTitles(@[], NULL).count, 0);
}

static void test_no_two_titles_have_the_same_key(void) {
    /* 60 titles of the same few letters: upper and lower case, accents, the two small sigmas, the dotless i */
    NSArray<NSString *> *words = @[ @"Open", @"OPEN", @"open İı", @"Éé", @"Σσς", @"I i ı İ" ];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (int i = 0; i < 60; i++) [titles addObject:words[(NSUInteger)i % words.count]];
    NSArray<NSString *> *keys = _CRMenuAccessKeysForTitles(titles, NULL);
    ASSERT_EQ(keys.count, 60);
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSInteger index = 0;
    for (NSString *key in keys) {
        if (key.length > 0) {
            ASSERT_TRUE(![seen containsObject:key]);
            [seen addObject:key];
            /* and typing it finds this row, not another one */
            ASSERT_EQ(_CRMenuAccessKeyIndex(keys, [key characterAtIndex:0]), index);
        }
        index++;
    }
    ASSERT_TRUE(seen.count >= 6);
}

static void test_the_same_titles_have_the_same_keys(void) {
    NSArray<NSString *> *titles = @[ @"Play", @"Pause", @"Stop", @"Previous", @"Next", @"Play Random" ];
    NSString *first = [NSString stringWithUTF8String:keys_of(titles)];
    ASSERT_STR_EQ(keys_of(titles), first.UTF8String);
    ASSERT_STR_EQ(first.UTF8String, "P A S R N L");
}

static void test_titles_have_letters_of_their_own_script(void) {
    ASSERT_STR_EQ(keys_of(@[ @"Файл", @"Правка", @"Формат" ]), "Ф П О");
    ASSERT_STR_EQ(keys_of(@[ @"Αρχείο", @"Επεξεργασία", @"Άνοιγμα" ]), "Α Ε Ά");
    ASSERT_STR_EQ(keys_of(@[ @"Խմբագրել", @"קובץ" ]), "Խ ק");
    /* a word of another script comes last, also at its beginning */
    ASSERT_STR_EQ(keys_of(@[ @"Открыть", @"Открыть URL" ]), "О Т");
    ASSERT_STR_EQ(keys_of(@[ @"О", @"О URL" ]), "О U");
}

static void test_east_asian_titles_take_what_a_key_types(void) {
    ASSERT_STR_EQ(keys_of(@[ @"文件(F)", @"編集", @"보기 V", @"ファイル" ]), "F - V -");
}

static void test_combining_marks_stay_with_their_letter(void) {
    /* e and U+0301 is the key é; x and U+0302 has no character of its own; и and U+0306 is й */
    ASSERT_STR_EQ(keys_of(@[ @"e\u0301diter", @"x\u0302", @"\u0438\u0306од" ]), "\u00c9 X \u0419");
    /* the letter in the middle after an accent doesn't begin a word */
    ASSERT_STR_EQ(keys_of(@[ @"A", @"a\u0301a bc" ]), "A \u00c1");
    ASSERT_STR_EQ(keys_of(@[ @"\u00c9", @"e\u0301t zu" ]), "\u00c9 Z");
}

static void test_an_apostrophe_does_not_begin_a_word(void) {
    ASSERT_STR_EQ(keys_of(@[ @"D", @"Don't Save" ]), "D S");
    ASSERT_STR_EQ(keys_of(@[ @"D", @"S", @"Don’t S" ]), "D S O");
}

static void test_characters_beyond_the_bmp(void) {
    NSUInteger positions[3];
    /* an emoji is no letter; U+10428 is the lower case of U+10400 */
    NSArray<NSString *> *keys = _CRMenuAccessKeysForTitles(@[ @"😀 Smile", @"\U00010428b", @"\U00010400c" ], positions);
    ASSERT_STR_EQ(keys[0].UTF8String, "S");
    ASSERT_STR_EQ(keys[1].UTF8String, "\U00010400");
    ASSERT_STR_EQ(keys[2].UTF8String, "C");
    ASSERT_EQ(positions[0], 3);
    ASSERT_EQ(positions[1], 0);
    ASSERT_EQ(positions[2], 2);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 0x10428), 1);
}

static void test_positions_are_utf16_units(void) {
    NSUInteger positions[4];
    _CRMenuAccessKeysForTitles(@[ @"Save", @"Save as", @"a\u0301 b", @"!" ], positions);
    ASSERT_EQ(positions[0], 0);
    ASSERT_EQ(positions[1], 5);
    ASSERT_EQ(positions[2], 0);
    ASSERT_TRUE(positions[3] == (NSUInteger)NSNotFound);
}

static void test_a_typed_character_finds_its_row_in_any_case(void) {
    NSArray<NSString *> *keys = _CRMenuAccessKeysForTitles(@[ @"New", @"—", @"Éd", @"Файл", @"7 days" ], NULL);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 'n'), 0);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 'N'), 0);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 0xE9), 2);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 0x444), 3);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, '7'), 4);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 'x'), -1);
    ASSERT_EQ(_CRMenuAccessKeyIndex(keys, 0), -1);
    ASSERT_EQ(_CRMenuAccessKeyIndex(nil, 'n'), -1);
}

void run_menu_access_keys_tests(void) {
    RUN_TEST(test_the_first_letter_in_upper_case);
    RUN_TEST(test_a_taken_first_letter_gives_way_to_the_next_word);
    RUN_TEST(test_then_any_letter_or_digit);
    RUN_TEST(test_rows_get_the_best_keys_in_their_order);
    RUN_TEST(test_none_when_nothing_is_free);
    RUN_TEST(test_no_two_titles_have_the_same_key);
    RUN_TEST(test_the_same_titles_have_the_same_keys);
    RUN_TEST(test_titles_have_letters_of_their_own_script);
    RUN_TEST(test_east_asian_titles_take_what_a_key_types);
    RUN_TEST(test_combining_marks_stay_with_their_letter);
    RUN_TEST(test_an_apostrophe_does_not_begin_a_word);
    RUN_TEST(test_characters_beyond_the_bmp);
    RUN_TEST(test_positions_are_utf16_units);
    RUN_TEST(test_a_typed_character_finds_its_row_in_any_case);
}
