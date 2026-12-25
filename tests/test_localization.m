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

@interface NSWindow (LocalizedMenuValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end
@interface NSSplitViewController (LocalizedMenuValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

@interface CRLocalizedUndoTarget : NSObject
@end
@implementation CRLocalizedUndoTarget
- (void)change:(id)object {
    (void)object;
}
@end

/* The standard items of the menus get their titles in the language of the program when they are validated */
static void test_titles_of_standard_menu_items(void) {
    static const struct {
        NSString *language;
        const char *hideToolbar, *showToolbar, *enterFullScreen, *exitFullScreen, *hideSidebar, *showSidebar, *undo, *redo;
    } expected[] = {
        { nil, "Hide Toolbar", "Show Toolbar", "Enter Full Screen", "Exit Full Screen", "Hide Sidebar", "Show Sidebar",
          "Undo Xy", "Redo" },
        { @"da", "Skjul værktøjslinje", "Vis værktøjslinje", "Skift til fuld skærm", "Afslut fuld skærm",
          "Skjul sidepanel", "Vis sidepanel", "Fortryd Xy", "Gentag" },
        { @"zh_TW", "隱藏工具列", "顯示工具列", "進入全螢幕", "離開全螢幕", "隱藏側邊欄", "顯示側邊欄", "復原 Xy", "重做" },
        /* a language with a part of the texts: the others are English */
        { @"it", "Hide Toolbar", "Show Toolbar", "Enter Full Screen", "Exit Full Screen", "Hide Sidebar",
          "Show Sidebar", "Undo Xy", "Rifai" },
    };

    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"LocalizedTitles"];
    CRLocalizedUndoTarget *target = [[CRLocalizedUndoTarget alloc] init];
    [window.undoManager registerUndoWithTarget:target selector:@selector(change:) object:nil];
    [window.undoManager setActionName:@"Xy"];
    NSSplitViewController *split = [[NSSplitViewController alloc] init];
    NSViewController *side = [[NSViewController alloc] init];
    side.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    NSSplitViewItem *sidebar = [NSSplitViewItem sidebarWithViewController:side];
    [split addSplitViewItem:sidebar];

    NSMenuItem *toolbarItem = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(toggleToolbarShown:) keyEquivalent:@""];
    NSMenuItem *screenItem = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(toggleFullScreen:) keyEquivalent:@""];
    NSMenuItem *sidebarItem = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(toggleSidebar:) keyEquivalent:@""];
    NSMenuItem *undoItem = [[NSMenuItem alloc] initWithTitle:@"" action:NSSelectorFromString(@"undo:") keyEquivalent:@""];
    NSMenuItem *redoItem = [[NSMenuItem alloc] initWithTitle:@"" action:NSSelectorFromString(@"redo:") keyEquivalent:@""];

    for (size_t i = 0; i < sizeof(expected) / sizeof(expected[0]); i++) {
        [NSBundle crUseLanguage:expected[i].language];
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (int shown = 1; shown >= 0; shown--) {
            window.toolbar.visible = shown;
            sidebar.collapsed = !shown;
            [window validateMenuItem:toolbarItem];
            [split validateMenuItem:sidebarItem];
            [titles addObject:toolbarItem.title];
            [titles addObject:sidebarItem.title];
        }
        [window validateMenuItem:screenItem];
        [window validateMenuItem:undoItem];
        [window validateMenuItem:redoItem];
        NSString *exitFullScreen = _CRLocalized(@"Exit Full Screen");
        [NSBundle crUseLanguage:nil];

        ASSERT_STR_EQ(titles[0].UTF8String, expected[i].hideToolbar);
        ASSERT_STR_EQ(titles[1].UTF8String, expected[i].hideSidebar);
        ASSERT_STR_EQ(titles[2].UTF8String, expected[i].showToolbar);
        ASSERT_STR_EQ(titles[3].UTF8String, expected[i].showSidebar);
        ASSERT_STR_EQ(screenItem.title.UTF8String, expected[i].enterFullScreen);
        ASSERT_STR_EQ(exitFullScreen.UTF8String, expected[i].exitFullScreen);
        ASSERT_STR_EQ(undoItem.title.UTF8String, expected[i].undo);
        ASSERT_STR_EQ(redoItem.title.UTF8String, expected[i].redo);
    }
    [window close];
}

#endif

void run_localization_tests(void) {
    RUN_TEST(test_english_without_a_language);
#if CR_LOCALIZATION
    RUN_TEST(test_languages);
    RUN_TEST(test_texts_in_use);
    RUN_TEST(test_titles_of_standard_menu_items);
#endif
}
