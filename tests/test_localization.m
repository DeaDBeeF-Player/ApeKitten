/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The language of ApeKitten's own texts (+[NSBundle crUseLanguage:]): English until the program chooses one, the
 * fallback of a language and of a text which are not there, and the texts where a program meets them. Every test ends
 * in English, which the other suites expect. Suite "localization" (GTK and Windows).
 */
#import <Cocoa/Cocoa.h>
#import "../ApeKitten/Foundation/_CRLocalization.h"
#import "test_harness.h"

static void test_english_without_a_language(void) {
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "Search");
    ASSERT_TRUE(![NSBundle crUseLanguage:nil]);
    ASSERT_TRUE(![NSBundle crUseLanguage:@""]);
    ASSERT_TRUE(![NSBundle crUseLanguage:@"xx"]);
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "Search");
    ASSERT_STR_EQ([[NSUndoManager alloc] init].undoMenuItemTitle.UTF8String, "Undo");
}

#if CR_LOCALIZATION

static void test_languages(void) {
    ASSERT_TRUE([NSBundle crUseLanguage:@"de"]);
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "Suchen");
    ASSERT_STR_EQ(_CRLocalized(@"Not a text of ApeKitten").UTF8String, "Not a text of ApeKitten");
    ASSERT_STR_EQ(_CRLocalizedContext("key", @"Del").UTF8String, "Entf");
    ASSERT_STR_EQ(_CRLocalized(@"Del").UTF8String, "Del"); /* only with its context */
    ASSERT_TRUE([NSBundle crUseLanguage:@"de_AT"]);
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "Suchen");
    ASSERT_TRUE([NSBundle crUseLanguage:@"zh-Hans-CN"]);
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "搜索");
    /* a language which is not there: not the one before */
    ASSERT_TRUE(![NSBundle crUseLanguage:@"xx"]);
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "Search");
    ASSERT_TRUE([NSBundle crUseLanguage:@"de"]);
    ASSERT_TRUE(![NSBundle crUseLanguage:nil]);
    ASSERT_STR_EQ(_CRLocalized(@"Search").UTF8String, "Search");
}

static void test_texts_in_use(void) {
    [NSApplication sharedApplication];
    [NSBundle crUseLanguage:@"de"];

    NSUndoManager *um = [[NSUndoManager alloc] init];
    NSString *undo = um.undoMenuItemTitle, *redo = um.redoMenuItemTitle;
    NSString *undoNamed = [um undoMenuTitleForUndoActionName:@"100 %"];
    NSString *redoNamed = [um redoMenuTitleForUndoActionName:@"Einsetzen"];
    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];

    /* Escape presses a "Cancel" button, in both languages */
    NSAlert *alert = [[NSAlert alloc] init];
    NSButton *first = [alert addButtonWithTitle:@"Löschen"];
    NSButton *german = [alert addButtonWithTitle:@"Abbrechen"];
    NSButton *english = [alert addButtonWithTitle:@"Cancel"];

    [NSBundle crUseLanguage:nil];
    NSButton *notEnglish = [[[NSAlert alloc] init] addButtonWithTitle:@"Abbrechen"];

    ASSERT_STR_EQ(undo.UTF8String, "Rückgängig");
    ASSERT_STR_EQ(redo.UTF8String, "Wiederholen");
    ASSERT_STR_EQ(undoNamed.UTF8String, "100 % rückgängig machen");
    ASSERT_STR_EQ(redoNamed.UTF8String, "Einsetzen wiederholen");
    ASSERT_STR_EQ(field.placeholderString.UTF8String, "Suchen");
    ASSERT_STR_EQ(first.keyEquivalent.UTF8String, "\r");
    ASSERT_STR_EQ(german.keyEquivalent.UTF8String, "\033");
    ASSERT_STR_EQ(english.keyEquivalent.UTF8String, "\033");
    ASSERT_STR_EQ(notEnglish.keyEquivalent.UTF8String, "\r");
}

#endif

void run_localization_tests(void) {
    RUN_TEST(test_english_without_a_language);
#if CR_LOCALIZATION
    RUN_TEST(test_languages);
    RUN_TEST(test_texts_in_use);
#endif
}
