/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The search for commands in the menus (_CRMenuSearch.h): what is found, in which order, with which path and ranges, what
 * the program is asked meanwhile, and performing a result. No window is shown. Suite "modernsearch" (GTK) and
 * "modern_search" (Windows).
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#include "win32/quiet_pump.h"
#else
#import "gtk_test_helpers.h"
#endif
#import "../ApeKitten/AppKit/_CRMenuSearch.h"
#import "test_harness.h"

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(50);
#else
    for (int i = 0; i < 20; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* --- Menus --- */

@interface MSTarget : NSObject <NSMenuDelegate> {
@public
    int performed;
    int validated;
    NSMutableArray<NSString *> *log;       /* what the delegate heard */
    void (^update)(NSMenu *menu);          /* for menuNeedsUpdate: */
    BOOL (^validate)(NSMenuItem *item);
}
@end

@implementation MSTarget
- (instancetype)init {
    self = [super init];
    if (self) log = [NSMutableArray array];
    return self;
}
- (void)run:(id)sender {
    (void)sender;
    performed++;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    validated++;
    return validate ? validate(item) : YES;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [log addObject:[@"update " stringByAppendingString:menu.title]];
    if (update) update(menu);
}
- (void)menuWillOpen:(NSMenu *)menu {
    [log addObject:[@"open " stringByAppendingString:menu.title]];
}
- (void)menuDidClose:(NSMenu *)menu {
    [log addObject:[@"close " stringByAppendingString:menu.title]];
}
@end

static NSMenuItem *add(NSMenu *menu, NSString *title, id target) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(run:) keyEquivalent:@""];
    item.target = target;
    return item;
}

static NSMenu *add_menu(NSMenu *menu, NSString *title) {
    NSMenuItem *item = [menu addItemWithTitle:title action:NULL keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:title];
    return item.submenu;
}

/* A menu bar with one menu, which has these items */
static NSMenu *bar_with(NSArray<NSString *> *titles, id target) {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *menu = add_menu(bar, @"Xyz");
    for (NSString *title in titles) add(menu, title, target);
    return bar;
}

static NSArray<_CRMenuSearchResult *> *search(NSMenu *bar, NSString *text) {
    return [[[_CRMenuSearchIndex alloc] initWithMenu:bar] resultsForText:text];
}

/* The results in their order: "UI Layouts > Simple Playlist | Play" */
static NSString *found(NSMenu *bar, NSString *text) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (_CRMenuSearchResult *result in search(bar, text)) [lines addObject:result.pathText];
    return [lines componentsJoinedByString:@" | "];
}

/* What matched in the title: "{0,3}{5,2}" */
static NSString *ranges(NSString *title, NSString *text) {
    MSTarget *target = [[MSTarget alloc] init];
    NSArray<_CRMenuSearchResult *> *results = search(bar_with(@[ title ], target), text);
    if (results.count != 1) return @"nothing";
    NSMutableString *out = [NSMutableString string];
    for (NSValue *value in results[0].titleRanges) {
        [out appendFormat:@"{%d,%d}", (int)value.rangeValue.location, (int)value.rangeValue.length];
    }
    return out;
}

#define ASSERT_FOUND(bar, text, expected) ASSERT_STR_EQ(found(bar, text).UTF8String, expected)
#define ASSERT_RANGES(title, text, expected) ASSERT_STR_EQ(ranges(title, text).UTF8String, expected)

/* --- What is found --- */

static void test_matches_and_their_order(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"Display", @"New Playlist", @"Play", @"Pause", @"Replay", @"Play Random" ], target);
    /* the order of the menu, wherever in the title it is */
    ASSERT_FOUND(bar, @"pla", "Display | New Playlist | Play | Replay | Play Random");
    ASSERT_FOUND(bar, @"spl", "Display");
    ASSERT_FOUND(bar, @"nothing", "");
    ASSERT_FOUND(bar, @"playlists", "");
}

/* What the Help menu of macOS shows for "pla" with these menus: the order of the menus, the rows of a submenu at its
   place, a row which opens a submenu, and nothing which has it only in the title of its menu ("Playback") */
static void test_the_order_of_macos(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *file = add_menu(bar, @"File");
    for (NSString *title in @[ @"Open File(s)", @"New Playlist", @"Load Playlist", @"Save Playlist" ]) add(file, title, target);
    NSMenu *edit = add_menu(bar, @"Edit");
    add(edit, @"Clear Current Playlist", target);
    NSMenu *sort = add_menu(edit, @"Sort Current Playlist By");
    add(sort, @"Title", target);
    NSMenu *view = add_menu(bar, @"View");
    add(add_menu(view, @"UI Layouts"), @"Simple Playlist + Tabs (Default)", target);
    NSMenu *playback = add_menu(bar, @"Playback");
    for (NSString *title in @[ @"Previous", @"Play", @"Pause", @"Play Random Track" ]) add(playback, title, target);
    add(add_menu(playback, @"Shuffle"), @"Off", target);
    for (NSString *title in @[ @"Cursor Follows Playback", @"Scroll Follows Playback" ]) add(playback, title, target);
    ASSERT_FOUND(bar, @"pla", "New Playlist | Load Playlist | Save Playlist | Clear Current Playlist | "
                              "Sort Current Playlist By | UI Layouts > Simple Playlist + Tabs (Default) | Play | "
                              "Play Random Track | Cursor Follows Playback | Scroll Follows Playback");
}

/* The start of a word is marked rather than the same letters in the middle of one before it */
static void test_a_word_start_after_a_match_inside_of_a_word(void) {
    ASSERT_RANGES(@"Display Playlist", @"pla", "{8,3}");
}

static void test_several_words(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"Display a Newer List", @"Playlist, New", @"New Playlist", @"New Window" ], target);
    ASSERT_FOUND(bar, @"new pla", "Display a Newer List | Playlist, New | New Playlist");
    ASSERT_FOUND(bar, @"playlist new", "Playlist, New | New Playlist");
    ASSERT_FOUND(bar, @"new door", "");
}

static void test_white_space_and_empty_queries(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"New  Playlist", @"New\u00a0Playlist Here" ], target);
    ASSERT_FOUND(bar, @"  new \t playlist ", "New  Playlist | New\u00a0Playlist Here");
    ASSERT_EQ(search(bar, @"").count, 0);
    ASSERT_EQ(search(bar, @" \t\n").count, 0);
    ASSERT_EQ(search(bar, @"\u0301").count, 0); /* an accent alone */
    ASSERT_EQ(search(nil, @"new").count, 0);
}

static void test_case_and_accents(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"Öffnen", @"Cafe\u0301 Noir", @"Відтворити Й", @"Straße", @"재생 목록" ], target);
    ASSERT_FOUND(bar, @"OFF", "Öffnen");
    ASSERT_FOUND(bar, @"o\u0308ff", "Öffnen");
    ASSERT_FOUND(bar, @"CAFÉ", "Cafe\u0301 Noir");
    ASSERT_FOUND(bar, @"ВІДТВ", "Відтворити Й");
    ASSERT_FOUND(bar, @"и\u0306", "Відтворити Й");
    ASSERT_FOUND(bar, @"STRASSE", "Straße");
    ASSERT_FOUND(bar, @"straß", "Straße");
    ASSERT_FOUND(bar, @"stras", "Straße"); /* on the way to "strasse" it does not disappear */
    ASSERT_FOUND(bar_with(@[ @"Strasse" ], target), @"straße", "Strasse");
    ASSERT_FOUND(bar, @"재새", "재생 목록"); /* a syllable which is not complete yet */
}

static void test_ranges_are_utf16_units_of_the_title(void) {
    ASSERT_RANGES(@"New Playlist", @"new pla", "{0,7}");
    ASSERT_RANGES(@"New Playlist", @"pla new", "{0,3}{4,3}");
    ASSERT_RANGES(@"Display", @"pla", "{3,3}");
    ASSERT_RANGES(@"\U0001F3B5\U0001F3B5 Music", @"mus", "{5,3}");
    ASSERT_RANGES(@"\U0001F3B5\U0001F3B5 Music", @"\U0001F3B5", "{0,2}");
    ASSERT_RANGES(@"Cafe\u0301 Noir", @"cafe", "{0,5}");
    ASSERT_RANGES(@"Cafe\u0301 Noir", @"noir", "{6,4}");
    ASSERT_RANGES(@"Die Straße hier", @"strasse", "{4,6}");
    ASSERT_RANGES(@"Die Straße hier", @"hier stras", "{4,5}{11,4}");
    ASSERT_RANGES(@"Playlist", @"playl list", "{0,8}"); /* they overlap */
    ASSERT_RANGES(@"New  Playlist", @"new playlist", "{0,13}");
    ASSERT_RANGES(@"New Playlist", @"xyz new", "{0,3}"); /* the other word is in the path */
}

static void test_paths(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *file = add_menu(bar, @"File");
    add(file, @"Open…", target);
    NSMenu *view = add_menu(bar, @"View");
    add(view, @"Layout File", target);
    NSMenu *layouts = add_menu(view, @"UI Layouts");
    add(layouts, @"Simple Playlist", target);
    add(add_menu(layouts, @"More"), @"Compact", target);
    /* a submenu whose item has no title shows its own */
    NSMenuItem *untitled = [[NSMenuItem alloc] init];
    untitled.submenu = [[NSMenu alloc] initWithTitle:@"Tools"];
    [bar addItem:untitled];
    add(untitled.submenu, @"Convert", target);

    _CRMenuSearchResult *simple = search(bar, @"simple").firstObject;
    ASSERT_STR_EQ(simple.title.UTF8String, "Simple Playlist");
    ASSERT_STR_EQ(simple.pathText.UTF8String, "UI Layouts > Simple Playlist");
    ASSERT_TRUE([simple.path isEqualToArray:@[ @"UI Layouts" ]]);
    ASSERT_TRUE(simple.item == [layouts itemAtIndex:0]);
    _CRMenuSearchResult *open = search(bar, @"open").firstObject;
    ASSERT_STR_EQ(open.pathText.UTF8String, "Open…");
    ASSERT_EQ(open.path.count, 0);
    ASSERT_FOUND(bar, @"compact", "UI Layouts > More > Compact");

    /* one word in the title, others in the path, also in the title of the menu of the bar */
    ASSERT_FOUND(bar, @"file open", "Open…");
    ASSERT_FOUND(bar, @"playlist layouts", "UI Layouts > Simple Playlist");
    ASSERT_FOUND(bar, @"tools convert", "Convert");
    /* the path alone is not enough */
    ASSERT_FOUND(bar, @"file", "Layout File");
    ASSERT_FOUND(bar, @"layouts", "UI Layouts");
    ASSERT_FOUND(bar, @"view layouts", "UI Layouts");
    ASSERT_FOUND(bar, @"tools", "");
    /* a word is in one part of the path, not across two */
    ASSERT_FOUND(bar, @"viewui simple", "");
}

static void test_rows_which_open_a_submenu(void) {
    [NSApplication sharedApplication];
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *menu = add_menu(bar, @"Go Bar");
    add(menu, @"Go First", target);
    NSMenu *sub = add_menu(menu, @"Go Sub");
    add(sub, @"Go Inside", target);
    add(add_menu(sub, @"Go Deeper"), @"Go Down", target);
    /* its item has no title: the one of the submenu is shown */
    NSMenuItem *untitled = [[NSMenuItem alloc] init];
    untitled.submenu = [[NSMenu alloc] initWithTitle:@"Go Untitled"];
    [menu addItem:untitled];
    add(menu, @"Go Last", target);
    /* before the rows of the submenu; the menu of the bar is not a result */
    ASSERT_FOUND(bar, @"go", "Go First | Go Sub | Go Sub > Go Inside | Go Sub > Go Deeper | "
                             "Go Sub > Go Deeper > Go Down | Go Untitled | Go Last");

    NSArray<_CRMenuSearchResult *> *results = search(bar, @"go");
    _CRMenuSearchResult *first = results[0], *opener = results[1];
    ASSERT_TRUE(!first.opensSubmenu);
    ASSERT_TRUE(opener.opensSubmenu);
    ASSERT_TRUE(opener.isEnabled);
    ASSERT_STR_EQ(opener.title.UTF8String, "Go Sub");
    ASSERT_EQ(opener.path.count, 0);
    ASSERT_TRUE(opener.item == [menu itemAtIndex:1]);

    /* it is not performed, also when the item has an action */
    opener.item.target = target;
    opener.item.action = @selector(run:);
    ASSERT_TRUE(!_CRMenuSearchPerform(opener));
    ASSERT_EQ(target->performed, 0);

    /* the submenu, as long as the item could open it */
    ASSERT_TRUE(_CRMenuSearchSubmenu(first) == nil);
    ASSERT_TRUE(_CRMenuSearchSubmenu(opener) == sub);
    opener.item.enabled = NO;
    ASSERT_TRUE(_CRMenuSearchSubmenu(opener) == nil);
    opener.item.enabled = YES;
    opener.item.hidden = YES;
    ASSERT_TRUE(_CRMenuSearchSubmenu(opener) == nil);
    opener.item.hidden = NO;
    NSMenu *other = [[NSMenu alloc] initWithTitle:@"Other"];
    opener.item.submenu = other;
    ASSERT_TRUE(_CRMenuSearchSubmenu(opener) == other);
    opener.item.submenu = nil;
    ASSERT_TRUE(_CRMenuSearchSubmenu(opener) == nil);
    ASSERT_TRUE(!_CRMenuSearchPerform(opener)); /* it is a command now, but not what was found */
    opener.item.submenu = sub;
    [menu removeItem:opener.item];
    ASSERT_TRUE(_CRMenuSearchSubmenu(opener) == nil);
    ASSERT_EQ(target->performed, 0);

    /* a command which opens a submenu since then is not performed either */
    first.item.submenu = other;
    ASSERT_TRUE(!_CRMenuSearchPerform(first));
    ASSERT_TRUE(_CRMenuSearchSubmenu(first) == nil);
}

static void test_what_is_left_out(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *menu = add_menu(bar, @"Menu");
    add(menu, @"A Shown", target);
    add(menu, @"A Hidden", target).hidden = YES;
    [menu addItem:[NSMenuItem separatorItem]];
    add(menu, @"", target);
    add(add_menu(menu, @"A Opener"), @"A Inside", target);
    add(add_menu(menu, @"A Hidden Opener"), @"A Unseen", target);
    [menu itemWithTitle:@"A Hidden Opener"].hidden = YES;
    /* a macOS feature which is not in the menus here, and a submenu with nothing else */
    [menu addItemWithTitle:@"A Quotes" action:@selector(toggleAutomaticQuoteSubstitution:) keyEquivalent:@""];
    [add_menu(menu, @"A Speech") addItemWithTitle:@"A Start" action:@selector(startSpeaking:) keyEquivalent:@""];
    ASSERT_FOUND(bar, @"a", "A Shown | A Opener | A Opener > A Inside");
    /* (the row without a title has it in the path) */
    ASSERT_FOUND(bar, @"menu", "");

    /* the Help menu is searched as the others are */
    NSMenu *help = add_menu(bar, @"Help");
    add(help, @"Show the Manual", target);
    ASSERT_FOUND(bar, @"manual", "Show the Manual");
}

static void test_disabled_and_validated(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"Go One", @"Go Two", @"Go Three" ], target);
    NSMenu *menu = [bar itemAtIndex:0].submenu;
    NSMenuItem *plain = [menu addItemWithTitle:@"Go Four" action:NULL keyEquivalent:@""];
    plain.enabled = NO;
    NSMenu *off = add_menu(menu, @"Go Off");
    add(off, @"Go Five", target);
    add_menu(off, @"Go Six");
    [menu itemWithTitle:@"Go Off"].enabled = NO;
    target->validate = ^BOOL(NSMenuItem *item) {
        if ([item.title isEqualToString:@"Go Three"]) item.title = @"Go Third"; /* as Show/Hide items do */
        return ![item.title isEqualToString:@"Go Two"];
    };
    NSMutableString *out = [NSMutableString string];
    for (_CRMenuSearchResult *result in search(bar, @"go")) {
        [out appendFormat:@"%@%@,", result.title, result.isEnabled ? @"" : @" off"];
    }
    ASSERT_STR_EQ(out.UTF8String, "Go One,Go Two off,Go Third,Go Four off,Go Off off,Go Five off,Go Six off,");
}

/* --- What the program is asked --- */

static void test_delegates_are_asked_once_per_index(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *file = add_menu(bar, @"File");
    NSMenu *recent = add_menu(file, @"Recent");
    file.delegate = recent.delegate = target;
    __block int filled = 0;
    __weak MSTarget *weakTarget = target;
    target->update = ^(NSMenu *menu) {
        if (menu != recent) return;
        filled++;
        [menu removeAllItems];
        add(menu, [NSString stringWithFormat:@"Song %d", filled], weakTarget);
    };
    _CRMenuSearchIndex *index = [[_CRMenuSearchIndex alloc] initWithMenu:bar];
    ASSERT_STR_EQ([target->log componentsJoinedByString:@", "].UTF8String, "update File, update Recent");
    ASSERT_EQ(target->validated, 1);
    for (int i = 0; i < 3; i++) {
        ASSERT_STR_EQ([index resultsForText:@"song"].firstObject.pathText.UTF8String, "Recent > Song 1");
    }
    ASSERT_EQ(target->log.count, 2);
    ASSERT_EQ(target->validated, 1);
    /* the next opening */
    ASSERT_FOUND(bar, @"song", "Recent > Song 2");
    ASSERT_EQ(target->log.count, 4);
}

/* A window which counts how often its menu bar would be built; it is not shown */
@interface MSWindow : NSWindow {
@public
    int built;
}
@end
@implementation MSWindow
- (void)_rebuildMenuBar { built++; }
@end

static void test_no_menu_bar_is_built_again(void) {
    [NSApplication sharedApplication];
    NSMenu *before = NSApp.mainMenu;
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"One", @"Two" ], target);
    NSMenu *menu = [bar itemAtIndex:0].submenu;
    menu.delegate = target;
    MSWindow *window = [[MSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSApp.mainMenu = bar;
    pump();

    /* a change of the menu does it, so the window counts */
    window->built = 0;
    add(menu, @"Three", target);
    pump();
    int byChange = window->built;

    __weak MSTarget *weakTarget = target;
    target->update = ^(NSMenu *m) {
        [m removeAllItems];
        add(m, @"New One", weakTarget).keyEquivalent = @"n";
        add(m, @"New Two", weakTarget).hidden = YES;
        add(m, @"New Three", weakTarget);
    };
    target->validate = ^BOOL(NSMenuItem *item) {
        if ([item.title isEqualToString:@"New Three"]) item.hidden = YES;
        item.keyEquivalent = @"x";
        return YES;
    };
    window->built = 0;
    NSArray<_CRMenuSearchResult *> *results = search(bar, @"new");
    pump();
    int bySearch = window->built;
    NSApp.mainMenu = before;
    pump();

    ASSERT_EQ(byChange, 1);
    ASSERT_EQ(bySearch, 0);
    ASSERT_EQ(results.count, 1);
    ASSERT_STR_EQ(results.firstObject.title.UTF8String, "New One");
}

/* --- Performing --- */

static void test_performing_a_result(void) {
    [NSApplication sharedApplication];
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"One", @"Two" ], target);
    NSMenu *menu = [bar itemAtIndex:0].submenu;
    NSMenu *sub = add_menu(menu, @"Sub");
    add(sub, @"Three", target);
    _CRMenuSearchIndex *index = [[_CRMenuSearchIndex alloc] initWithMenu:bar];
    _CRMenuSearchResult *one = [index resultsForText:@"one"].firstObject;
    _CRMenuSearchResult *two = [index resultsForText:@"two"].firstObject;
    _CRMenuSearchResult *three = [index resultsForText:@"three"].firstObject;

    ASSERT_TRUE(_CRMenuSearchPerform(one));
    ASSERT_TRUE(_CRMenuSearchPerform(three));
    ASSERT_EQ(target->performed, 2);

    /* disabled since then, also by the validation */
    target->validate = ^BOOL(NSMenuItem *item) { return ![item.title isEqualToString:@"One"]; };
    ASSERT_TRUE(!_CRMenuSearchPerform(one));
    target->validate = nil;
    ASSERT_TRUE(_CRMenuSearchPerform(one));
    one.item.hidden = YES;
    ASSERT_TRUE(!_CRMenuSearchPerform(one));

    /* removed, itself or the submenu it is in */
    [menu removeItem:two.item];
    ASSERT_TRUE(!_CRMenuSearchPerform(two));
    ASSERT_STR_EQ(two.pathText.UTF8String, "Two");
    [menu removeItem:[menu itemWithTitle:@"Sub"]];
    ASSERT_TRUE(!_CRMenuSearchPerform(three));
    ASSERT_EQ(target->performed, 3);

    /* everything is gone but the results */
    index = nil;
    bar = menu = sub = nil;
    ASSERT_STR_EQ(three.pathText.UTF8String, "Sub > Three");
    ASSERT_TRUE(!_CRMenuSearchPerform(three));
}

static void test_a_disabled_result_is_not_performed(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"One" ], target);
    NSMenu *off = add_menu(bar, @"Off");
    add(off, @"Two", target);
    [bar itemWithTitle:@"Off"].enabled = NO;
    target->validate = ^BOOL(NSMenuItem *item) { return ![item.title isEqualToString:@"One"]; };
    ASSERT_TRUE(!_CRMenuSearchPerform(search(bar, @"one").firstObject));
    ASSERT_TRUE(!_CRMenuSearchPerform(search(bar, @"two").firstObject));
    ASSERT_EQ(target->performed, 0);
}

static void test_a_result_of_a_replaced_main_menu_is_not_performed(void) {
    [NSApplication sharedApplication];
    NSMenu *before = NSApp.mainMenu;
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = bar_with(@[ @"One" ], target);
    NSApp.mainMenu = bar;
    _CRMenuSearchResult *one = search(bar, @"one").firstObject;
    BOOL there = _CRMenuSearchPerform(one);
    NSApp.mainMenu = [[NSMenu alloc] initWithTitle:@"Other"];
    BOOL replaced = _CRMenuSearchPerform(one);
    NSApp.mainMenu = before;
    pump();
    ASSERT_TRUE(there);
    ASSERT_TRUE(!replaced);
    ASSERT_EQ(target->performed, 1);
}

/* --- Texts --- */

static void test_texts(void) {
    ASSERT_STR_EQ(_CRMenuSearchPlaceholder().UTF8String, "Search");
    ASSERT_STR_EQ(_CRMenuSearchNoResultsText().UTF8String, "No Results Found");
    if (![NSBundle crUseLanguage:@"de"]) return; /* built without translations */
    NSString *placeholder = _CRMenuSearchPlaceholder(), *nothing = _CRMenuSearchNoResultsText();
    [NSBundle crUseLanguage:nil];
    ASSERT_STR_EQ(placeholder.UTF8String, "Suchen");
    ASSERT_STR_EQ(nothing.UTF8String, "Keine Treffer gefunden");
}

/* --- Menus which contain themselves --- */

static void test_a_menu_in_itself(void) {
    MSTarget *target = [[MSTarget alloc] init];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *menu = add_menu(bar, @"Menu");
    /* the submenu comes first: nothing before it answers whether the menu has an item */
    NSMenuItem *again = [menu addItemWithTitle:@"The Same" action:NULL keyEquivalent:@""];
    again.submenu = menu;
    NSMenu *inner = add_menu(menu, @"The Inner");
    NSMenuItem *back = [inner addItemWithTitle:@"The Way Back" action:NULL keyEquivalent:@""];
    back.submenu = menu;
    menu.delegate = target;
    add(menu, @"The One", target);
    add(inner, @"The Two", target);
    NSString *all = found(bar, @"the");
    NSUInteger asked = target->log.count;
    again.submenu = back.submenu = nil; /* (they would keep each other) */
    ASSERT_STR_EQ(all.UTF8String,
                  "The Same | The Inner | The Inner > The Way Back | The Inner > The Two | The One");
    ASSERT_EQ(asked, 1);
}

void run_modern_search_tests(void) {
    RUN_TEST(test_matches_and_their_order);
    RUN_TEST(test_the_order_of_macos);
    RUN_TEST(test_a_word_start_after_a_match_inside_of_a_word);
    RUN_TEST(test_several_words);
    RUN_TEST(test_white_space_and_empty_queries);
    RUN_TEST(test_case_and_accents);
    RUN_TEST(test_ranges_are_utf16_units_of_the_title);
    RUN_TEST(test_paths);
    RUN_TEST(test_rows_which_open_a_submenu);
    RUN_TEST(test_what_is_left_out);
    RUN_TEST(test_disabled_and_validated);
    RUN_TEST(test_delegates_are_asked_once_per_index);
    RUN_TEST(test_no_menu_bar_is_built_again);
    RUN_TEST(test_performing_a_result);
    RUN_TEST(test_a_disabled_result_is_not_performed);
    RUN_TEST(test_a_result_of_a_replaced_main_menu_is_not_performed);
    RUN_TEST(test_texts);
    RUN_TEST(test_a_menu_in_itself);
}
