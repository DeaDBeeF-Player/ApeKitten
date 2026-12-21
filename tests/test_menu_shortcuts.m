/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The function key constants (NSF1FunctionKey ... NSF35FunctionKey) have the values of AppKit's NSEvent.h; no two items
 * of a main menu like the one of a program with a Mac style menu share a key and modifiers once the keys have been
 * mapped by the program to the keys of its platform (Command to Control, as the program does off Apple; this library
 * matches and shows the modifiers literally: Control is Ctrl, Command is Super/Win, Option is Alt); and an item with the key F9 or
 * F11 shows "F9" or "F11" in its shortcut text. GTK 3, GTK 4 and Windows. Suite "menushortcuts" (GTK, --suite=menushortcuts)
 * and "menu_shortcuts" (Windows).
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#else
#import "gtk_test_helpers.h"
#import "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#import "test_harness.h"

#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

/* --- The constants --- */

static void test_function_key_constants_have_appkit_values(void) {
    /* NSEvent.h: F1 is 0xF704, and every one is the previous one plus 1 up to F35 (0xF726) */
    ASSERT_EQ(NSF1FunctionKey, 0xF704);
    ASSERT_EQ(NSF2FunctionKey, 0xF705);
    ASSERT_EQ(NSF3FunctionKey, 0xF706);
    ASSERT_EQ(NSF4FunctionKey, 0xF707);
    ASSERT_EQ(NSF5FunctionKey, 0xF708);
    ASSERT_EQ(NSF6FunctionKey, 0xF709);
    ASSERT_EQ(NSF7FunctionKey, 0xF70A);
    ASSERT_EQ(NSF8FunctionKey, 0xF70B);
    ASSERT_EQ(NSF9FunctionKey, 0xF70C);
    ASSERT_EQ(NSF10FunctionKey, 0xF70D);
    ASSERT_EQ(NSF11FunctionKey, 0xF70E);
    ASSERT_EQ(NSF12FunctionKey, 0xF70F);
    ASSERT_EQ(NSF13FunctionKey, 0xF710);
    ASSERT_EQ(NSF20FunctionKey, 0xF717);
    ASSERT_EQ(NSF24FunctionKey, 0xF71B);
    ASSERT_EQ(NSF30FunctionKey, 0xF721);
    ASSERT_EQ(NSF35FunctionKey, 0xF726);

    static const int all[] = {
        NSF1FunctionKey,  NSF2FunctionKey,  NSF3FunctionKey,  NSF4FunctionKey,  NSF5FunctionKey,  NSF6FunctionKey,
        NSF7FunctionKey,  NSF8FunctionKey,  NSF9FunctionKey,  NSF10FunctionKey, NSF11FunctionKey, NSF12FunctionKey,
        NSF13FunctionKey, NSF14FunctionKey, NSF15FunctionKey, NSF16FunctionKey, NSF17FunctionKey, NSF18FunctionKey,
        NSF19FunctionKey, NSF20FunctionKey, NSF21FunctionKey, NSF22FunctionKey, NSF23FunctionKey, NSF24FunctionKey,
        NSF25FunctionKey, NSF26FunctionKey, NSF27FunctionKey, NSF28FunctionKey, NSF29FunctionKey, NSF30FunctionKey,
        NSF31FunctionKey, NSF32FunctionKey, NSF33FunctionKey, NSF34FunctionKey, NSF35FunctionKey,
    };
    ASSERT_EQ(sizeof(all) / sizeof(all[0]), 35);
    for (int i = 0; i < 35; i++) ASSERT_EQ(all[i], 0xF704 + i);
}

/* --- Key and modifiers of the menu --- */

typedef struct {
    const char *title;
    unichar key;
    NSEventModifierFlags mask;
} MenuKey;

/* CMD is what the program's `addMenuItem` uses for the Mac's Command key off Apple (DdbCommandModifierFlag in
   plugins/cocoaui/Utility/PlatformModifiers.h): the Control key. ApeKitten matches key equivalents literally. */
#define CMD NSEventModifierFlagControl
#define SUP NSEventModifierFlagCommand
#define OPT NSEventModifierFlagOption
#define SHF NSEventModifierFlagShift
#define CTL NSEventModifierFlagControl

/* The items of the main menu of DeaDBeeF's CocoaUI which have a key equivalent, as -[AppDelegate buildMainMenu]
   (plugins/cocoaui/AppDelegate.m) has them in its `#ifndef __APPLE__` form: the keys of its File, Edit, View,
   Playback, Window and Help menus. Off Apple there is no application menu: "Quit DeaDBeeF" is the last item of File,
   "Preferences…" is in Edit (the items "Hide DeaDBeeF" and "Hide Others" are not in it). A change of a key there has to
   be made here. */
static const MenuKey g_mainMenuKeys[] = {
    { "Open File(s)", 'o', CMD },
    { "Close Window", 'w', CMD | SHF },
    { "Close Tab", 'w', CMD },
    { "New Playlist", 'n', CMD },
    { "Quit DeaDBeeF", 'q', CMD },
    { "Undo", 'z', CMD },
    { "Redo", 'Z', CMD },
    { "Cut", 'x', CMD },
    { "Copy", 'c', CMD },
    { "Paste", 'v', CMD },
    { "Paste and Match Style", 'V', OPT | CMD },
    { "Delete", '\b', 0 },
    { "Select All", 'a', CMD },
    { "Track Properties", 'i', CMD },
    { "Find…", 'f', CMD },
    { "Find Next", 'g', CMD },
    { "Find Previous", 'G', CMD },
    { "Use Selection for Find", 'e', CMD },
    { "Jump to Selection", 'j', CMD },
    { "Preferences…", ',', CMD },
    { "Show Spelling and Grammar", ':', CMD },
    { "Check Document Now", ';', CMD },
    { "Show Toolbar", 't', CMD | SHF },
    { "Show Sidebar", NSF9FunctionKey, 0 },
    { "Enter Full Screen", NSF11FunctionKey, 0 },
    { "Previous", 'z', 0 },
    { "Play", 'x', 0 },
    { "Pause", 'c', 0 },
    { "Stop", 'v', 0 },
    { "Next", 'b', 0 },
    { "Play Random Track", 'n', 0 },
    { "Minimize", 'm', CMD },
    { "DeaDBeeF Help", '?', CMD },
};

@interface MenuShortcutsTarget : NSObject
- (void)anAction:(id)sender;
@end
@implementation MenuShortcutsTarget
- (void)anAction:(id)sender { (void)sender; }
@end

static NSMenuItem *make_item(const char *title, unichar key, NSEventModifierFlags mask, id target) {
    NSString *k = key ? [NSString stringWithCharacters:&key length:1] : @"";
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@(title) action:@selector(anAction:) keyEquivalent:k];
    item.keyEquivalentModifierMask = mask;
    item.target = target;
    return item;
}

/* The first pair of the items which have the same key and modifiers once mapped, as indexes; -1 and -1 if none */
static void first_collision(NSArray<NSMenuItem *> *items, int *outA, int *outB) {
    *outA = *outB = -1;
    for (NSUInteger i = 0; i < items.count; i++) {
        CRKey ki; NSEventModifierFlags fi;
        if (!_CRMenuItemKey(items[i], &ki, &fi)) continue;
        for (NSUInteger j = i + 1; j < items.count; j++) {
            CRKey kj; NSEventModifierFlags fj;
            if (!_CRMenuItemKey(items[j], &kj, &fj)) continue;
            if (ki == kj && fi == fj) {
                *outA = (int)i;
                *outB = (int)j;
                return;
            }
        }
    }
}

static void test_main_menu_has_no_two_items_with_the_same_key(void) {
    id target = [MenuShortcutsTarget new];
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(g_mainMenuKeys) / sizeof(g_mainMenuKeys[0]); i++) {
        [items addObject:make_item(g_mainMenuKeys[i].title, g_mainMenuKeys[i].key, g_mainMenuKeys[i].mask, target)];
    }
    int a, b;
    first_collision(items, &a, &b);
    if (a >= 0) fprintf(stderr, "  same key: \"%s\" and \"%s\"\n", items[a].title.UTF8String, items[b].title.UTF8String);
    ASSERT_EQ(a, -1);

    /* every item has a key after the mapping */
    for (NSMenuItem *item in items) {
        CRKey k; NSEventModifierFlags f;
        ASSERT_TRUE(_CRMenuItemKey(item, &k, &f));
    }

    /* the check does find a collision: the keys are literal, Ctrl+W and Super+W are two keys */
    NSMutableArray<NSMenuItem *> *two = [NSMutableArray array];
    [two addObject:make_item("One", 'w', CMD, target)];
    [two addObject:make_item("Two", 'w', SUP, target)];
    first_collision(two, &a, &b);
    ASSERT_EQ(a, -1);
    [two addObject:make_item("Three", 'W', CMD | SHF, target)]; /* an upper case letter is Shift */
    [two addObject:make_item("Four", 'w', CMD | SHF, target)];
    first_collision(two, &a, &b);
    ASSERT_EQ(a, 2);
    ASSERT_EQ(b, 3);
}

/* AppDelegate.m makes the key equivalent of F9 and F11 with "%C" */
static void test_format_c_makes_the_function_key_character(void) {
    NSString *s = [NSString stringWithFormat:@"%C", (unichar)NSF9FunctionKey];
    ASSERT_EQ(s.length, 1);
    ASSERT_EQ([s characterAtIndex:0], 0xF70C);
    s = [NSString stringWithFormat:@"<%C%C%C>", (unichar)'A', (unichar)0x00E9, (unichar)0x20AC];
    ASSERT_STR_EQ(s.UTF8String, "<A\xC3\xA9\xE2\x82\xAC>");
    ASSERT_EQ(s.length, 5);
}

/* The key F9 and F11 of the View menu is a function key, not a letter, after the mapping */
static void test_function_key_items_map_to_function_keys(void) {
    id target = [MenuShortcutsTarget new];
    CRKey k; NSEventModifierFlags f;
    ASSERT_TRUE(_CRMenuItemKey(make_item("S", NSF9FunctionKey, 0, target), &k, &f));
    ASSERT_EQ(k, CRKeyF1 + 8);
    ASSERT_EQ(f, 0);
    ASSERT_TRUE(_CRMenuItemKey(make_item("F", NSF11FunctionKey, 0, target), &k, &f));
    ASSERT_EQ(k, CRKeyF1 + 10);
    ASSERT_EQ(f, 0);
}

/* A key equivalent written as a literal with the private use character of a function key (N194): it maps like the one
   made with "%C", and is the same string as the character of the event */
static void test_literal_function_key_equivalents_map_to_function_keys(void) {
    id target = [MenuShortcutsTarget new];
    CRKey k; NSEventModifierFlags f;
    NSString *literal = @"\uF728";
    ASSERT_EQ(literal.length, 1);
    ASSERT_EQ([literal characterAtIndex:0], NSDeleteFunctionKey);
    unichar deleteKey = NSDeleteFunctionKey;
    NSString *made = [NSString stringWithCharacters:&deleteKey length:1];
    ASSERT_TRUE([literal isEqualToString:made]);
    ASSERT_TRUE([made isEqualToString:literal]);
    ASSERT_TRUE([literal isEqual:made]);
    ASSERT_EQ([literal hash], [made hash]);
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Delete" action:@selector(anAction:) keyEquivalent:@"\uF728"];
    item.target = target;
    item.keyEquivalentModifierMask = 0; /* (the default one is Command) */
    ASSERT_EQ(item.keyEquivalent.length, 1);
    ASSERT_TRUE(_CRMenuItemKey(item, &k, &f));
    ASSERT_EQ(k, CRKeyDelete);
    ASSERT_EQ(f, 0);
    struct { NSString *key; CRKey expected; } cases[] = {
        { @"\uF700", CRKeyUp }, { @"\uF701", CRKeyDown }, { @"\uF702", CRKeyLeft }, { @"\uF703", CRKeyRight },
        { @"\uF729", CRKeyHome }, { @"\uF72B", CRKeyEnd }, { @"\uF72C", CRKeyPageUp }, { @"\uF72D", CRKeyPageDown },
        { @"\uF704", CRKeyF1 }, { @"\uF70F", CRKeyF1 + 11 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSMenuItem *other = [[NSMenuItem alloc] initWithTitle:@"x" action:@selector(anAction:) keyEquivalent:cases[i].key];
        other.target = target;
        other.keyEquivalentModifierMask = 0;
        ASSERT_TRUE(_CRMenuItemKey(other, &k, &f));
        ASSERT_EQ(k, cases[i].expected);
        ASSERT_EQ(f, 0);
    }
}

/* --- The keys are matched literally (no Command/Control swap in the library) --- */

@interface MenuKeyCounter : NSObject
@property (nonatomic, assign) int control, command, bare;
- (void)controlAction:(id)sender;
- (void)commandAction:(id)sender;
- (void)bareAction:(id)sender;
@end
@implementation MenuKeyCounter
- (void)controlAction:(id)sender { (void)sender; _control++; }
- (void)commandAction:(id)sender { (void)sender; _command++; }
- (void)bareAction:(id)sender { (void)sender; _bare++; }
@end

/* An item with the Control mask runs on Ctrl+W and not on Super+W; an item with the Command mask runs on Super (Windows)
   +E and not on Ctrl+E; an item that only has the key (the default mask is Command) is Super too */
static void test_menu_keys_are_matched_literally(void) {
    [NSApplication sharedApplication];
    MenuKeyCounter *target = [MenuKeyCounter new];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"Test" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Test"];
    NSMenuItem *ctrlItem = [menu addItemWithTitle:@"Close" action:@selector(controlAction:) keyEquivalent:@"w"];
    ctrlItem.keyEquivalentModifierMask = NSEventModifierFlagControl;
    ctrlItem.target = target;
    NSMenuItem *superItem = [menu addItemWithTitle:@"Edit" action:@selector(commandAction:) keyEquivalent:@"e"];
    superItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    superItem.target = target;
    NSMenuItem *defaultItem = [menu addItemWithTitle:@"Default" action:@selector(bareAction:) keyEquivalent:@"d"];
    defaultItem.target = target;
    top.submenu = menu;
    [main addItem:top];
    NSMenu *previous = NSApp.mainMenu;
    NSApp.mainMenu = main;

    ASSERT_TRUE(!_CRPerformMenuKeyEquivalent('w', NSEventModifierFlagCommand)); /* Super+W: not the Control item */
    ASSERT_EQ(target.control, 0);
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('w', NSEventModifierFlagControl));
    ASSERT_EQ(target.control, 1);
    ASSERT_TRUE(!_CRPerformMenuKeyEquivalent('w', NSEventModifierFlagControl | NSEventModifierFlagCommand));
    ASSERT_EQ(target.control, 1);

    ASSERT_TRUE(!_CRPerformMenuKeyEquivalent('e', NSEventModifierFlagControl)); /* Ctrl+E: not the Command item */
    ASSERT_EQ(target.command, 0);
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('e', NSEventModifierFlagCommand));
    ASSERT_EQ(target.command, 1);

    ASSERT_TRUE(!_CRPerformMenuKeyEquivalent('d', NSEventModifierFlagControl));
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('d', NSEventModifierFlagCommand));
    ASSERT_EQ(target.bare, 1);

    /* what the library reports for the masks */
    CRKey k; NSEventModifierFlags f;
    ASSERT_TRUE(_CRMenuItemKey(ctrlItem, &k, &f));
    ASSERT_EQ(f, NSEventModifierFlagControl);
    ASSERT_TRUE(_CRMenuItemKey(superItem, &k, &f));
    ASSERT_EQ(f, NSEventModifierFlagCommand);
    NSApp.mainMenu = previous;
}

/* The table toggles a row with Command, as AppKit does, unless the program set another key (the program configures,
   the library does not map) */
static void test_table_toggle_key_is_command_unless_set(void) {
    [NSApplication sharedApplication];
    ASSERT_EQ([NSTableView defaultToggleSelectionModifierMask], NSEventModifierFlagCommand);
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    ASSERT_EQ(table.toggleSelectionModifierMask, NSEventModifierFlagCommand);
    [NSTableView setDefaultToggleSelectionModifierMask:NSEventModifierFlagControl];
    NSTableView *other = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    ASSERT_EQ(other.toggleSelectionModifierMask, NSEventModifierFlagControl);
    ASSERT_EQ(table.toggleSelectionModifierMask, NSEventModifierFlagCommand); /* a table made earlier keeps its own */
    [NSTableView setDefaultToggleSelectionModifierMask:NSEventModifierFlagCommand];
}

/* --- A main menu without an application menu (Linux, Windows) --- */

static void add_separator(NSMenu *menu) { [menu addItem:NSMenuItem.separatorItem]; }

static NSMenuItem *add_submenu(NSMenu *parent, const char *title, NSMenu **outSubmenu) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@(title) action:NULL keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@(title)];
    item.submenu = submenu;
    [parent addItem:item];
    *outSubmenu = submenu;
    return item;
}

/* The structure of -[AppDelegate buildMainMenu] off Apple: File, Edit and Help hold what the application menu holds on
   a Mac, as the last items behind a separator. */
static NSMenu *app_style_main_menu(id target) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"AMainMenu"];
    NSMenu *file, *edit, *view, *help, *find;
    add_submenu(main, "File", &file);
    [file addItem:make_item("Open File(s)", 'o', CMD, target)];
    add_separator(file);
    [file addItem:make_item("Relocate…", 0, 0, target)];
    add_separator(file);
    [file addItem:make_item("Quit DeaDBeeF", 'q', CMD, target)];
    add_submenu(main, "Edit", &edit);
    [edit addItem:make_item("Undo", 'z', CMD, target)];
    add_separator(edit);
    add_submenu(edit, "Find", &find);
    [find addItem:make_item("Find…", 'f', CMD, target)];
    add_separator(edit);
    [edit addItem:make_item("Preferences…", ',', CMD, target)];
    [edit addItem:make_item("Media Library Settings…", 0, 0, target)];
    [edit addItem:make_item("Hotkey Settings…", 0, 0, target)];
    [edit addItem:make_item("DSP Settings…", 0, 0, target)];
    add_submenu(main, "View", &view);
    [view addItem:make_item("Show Sidebar", NSF9FunctionKey, 0, target)];
    add_submenu(main, "Help", &help);
    [help addItem:make_item("DeaDBeeF Help", '?', CMD, target)];
    add_separator(help);
    [help addItem:make_item("GPLv2", 0, 0, target)];
    add_separator(help);
    [help addItem:make_item("About DeaDBeeF", 0, 0, target)];
    return main;
}

/* "" when the menu has no leading, trailing or adjacent separators and no empty submenu, else what is wrong */
static NSString *menu_shape_problem(NSMenu *menu) {
    if (menu.numberOfItems == 0) return [NSString stringWithFormat:@"\"%@\" is empty", menu.title];
    BOOL previousSeparator = YES; /* a separator first is a leading one */
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) {
            if (previousSeparator) return [NSString stringWithFormat:@"\"%@\" has a leading or double separator", menu.title];
            previousSeparator = YES;
            continue;
        }
        previousSeparator = NO;
        if (item.submenu) {
            NSString *problem = menu_shape_problem(item.submenu);
            if (problem.length) return problem;
        }
    }
    if (previousSeparator) return [NSString stringWithFormat:@"\"%@\" ends with a separator", menu.title];
    return @"";
}

static NSMenuItem *find_item(NSMenu *menu, NSString *title, NSMenu **outParent) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) {
            if (outParent) *outParent = menu;
            return item;
        }
        NSMenuItem *found = item.submenu ? find_item(item.submenu, title, outParent) : nil;
        if (found) return found;
    }
    return nil;
}

static void test_main_menu_has_no_application_menu_and_no_odd_separators(void) {
    id target = [MenuShortcutsTarget new];
    NSMenu *main = app_style_main_menu(target);
    NSArray<NSString *> *titles = @[ @"File", @"Edit", @"View", @"Help" ];
    ASSERT_EQ(main.numberOfItems, 4);
    for (NSUInteger i = 0; i < titles.count; i++) {
        ASSERT_TRUE([[main itemAtIndex:(NSInteger)i].title isEqualToString:titles[i]]);
    }
    ASSERT_TRUE(find_item(main, @"deadbeef", NULL) == nil);

    /* the backend does not invent an application title for the first entry, which has a title */
    NSMenu *previous = NSApp.mainMenu;
    NSApp.mainMenu = main;
    ASSERT_TRUE([_CRMenuSubmenuTitle(main, [main itemAtIndex:0]) isEqualToString:@"File"]);
    NSApp.mainMenu = previous;

    NSString *problem = menu_shape_problem(main);
    if (problem.length) fprintf(stderr, "  %s\n", problem.UTF8String);
    ASSERT_EQ(problem.length, 0);

    /* where the moved items are: last of their menu (Edit: the settings behind a separator after Find) */
    NSMenu *parent = nil;
    ASSERT_TRUE(find_item(main, @"Quit DeaDBeeF", &parent) != nil);
    ASSERT_TRUE([parent.title isEqualToString:@"File"]);
    ASSERT_TRUE([parent.itemArray.lastObject.title isEqualToString:@"Quit DeaDBeeF"]);
    ASSERT_TRUE([parent.itemArray[parent.numberOfItems - 2] isSeparatorItem]);
    ASSERT_TRUE(find_item(main, @"About DeaDBeeF", &parent) != nil);
    ASSERT_TRUE([parent.title isEqualToString:@"Help"]);
    ASSERT_TRUE([parent.itemArray.lastObject.title isEqualToString:@"About DeaDBeeF"]);
    ASSERT_TRUE(find_item(main, @"Preferences…", &parent) != nil);
    ASSERT_TRUE([parent.title isEqualToString:@"Edit"]);
    ASSERT_TRUE([parent.itemArray.lastObject.title isEqualToString:@"DSP Settings…"]);

    /* the check does find a problem */
    NSMenu *bad = [[NSMenu alloc] initWithTitle:@"Bad"];
    [bad addItem:make_item("A", 0, 0, target)];
    add_separator(bad);
    ASSERT_TRUE(menu_shape_problem(bad).length > 0);
    [bad addItem:make_item("B", 0, 0, target)];
    ASSERT_EQ(menu_shape_problem(bad).length, 0);
    add_separator(bad);
    add_separator(bad);
    [bad addItem:make_item("C", 0, 0, target)];
    ASSERT_TRUE(menu_shape_problem(bad).length > 0);
    NSMenu *empty;
    NSMenu *withEmpty = [[NSMenu alloc] initWithTitle:@"Top"];
    add_submenu(withEmpty, "Empty", &empty);
    ASSERT_TRUE(menu_shape_problem(withEmpty).length > 0);
}

/* Ctrl+Q (Quit) and Ctrl+, (Preferences) are not shared with another item, in the table of the whole menu */
static void test_quit_and_preferences_keys_are_unique(void) {
    id target = [MenuShortcutsTarget new];
    int quit = 0, prefs = 0;
    for (size_t i = 0; i < sizeof(g_mainMenuKeys) / sizeof(g_mainMenuKeys[0]); i++) {
        if (g_mainMenuKeys[i].key == 'q' && g_mainMenuKeys[i].mask == CMD) quit++;
        if (g_mainMenuKeys[i].key == ',' && g_mainMenuKeys[i].mask == CMD) prefs++;
    }
    ASSERT_EQ(quit, 1);
    ASSERT_EQ(prefs, 1);
    NSMenu *main = app_style_main_menu(target);
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    for (NSMenuItem *top in main.itemArray) {
        for (NSMenuItem *item in top.submenu.itemArray) {
            if (item.keyEquivalent.length) [items addObject:item];
        }
    }
    int a, b;
    first_collision(items, &a, &b);
    ASSERT_EQ(a, -1);
    CRKey k; NSEventModifierFlags f;
    NSMenuItem *quitItem = find_item(main, @"Quit DeaDBeeF", NULL);
    ASSERT_TRUE(_CRMenuItemKey(quitItem, &k, &f));
    ASSERT_EQ(k, 'q');
    ASSERT_EQ(f, CTL); /* (the program gave it the Control mask) */
}

/* --- The shortcut text of the backend --- */

static NSMenu *view_main_menu(id target) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"View" action:NULL keyEquivalent:@""];
    NSMenu *view = [[NSMenu alloc] initWithTitle:@"View"];
    [view addItem:make_item("Show Sidebar", NSF9FunctionKey, 0, target)];
    [view addItem:make_item("Enter Full Screen", NSF11FunctionKey, 0, target)];
    top.submenu = view;
    [main addItem:top];
    return main;
}

#ifdef _WIN32

static NSString *menu_item_text(HMENU menu, int position) {
    WCHAR wide[128] = { 0 };
    GetMenuStringW(menu, (UINT)position, wide, 128, MF_BYPOSITION);
    char utf8[512] = { 0 };
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, sizeof(utf8), NULL, NULL);
    return [NSString stringWithUTF8String:utf8];
}

static void test_function_key_items_show_their_names(void) {
    id target = [MenuShortcutsTarget new];
    NSMenu *previous = NSApp.mainMenu;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(50);
    HWND hwnd = _cr_win32_window_hwnd(window);
    NSApp.mainMenu = view_main_menu(target);
    _crb_window_set_menu([window _windowPeer], NSApp.mainMenu);
    _CRPlatformPumpMainLoop(50);
    HMENU bar = GetMenu(hwnd);
    ASSERT_TRUE(bar != NULL);
    HMENU view = GetSubMenu(bar, 0);
    ASSERT_TRUE(view != NULL);
    ASSERT_EQ(GetMenuItemCount(view), 2);
    ASSERT_TRUE([menu_item_text(view, 0) isEqualToString:@"Show Sidebar\tF9"]);
    ASSERT_TRUE([menu_item_text(view, 1) isEqualToString:@"Enter Full Screen\tF11"]);
    NSApp.mainMenu = previous;
    _crb_window_set_menu([window _windowPeer], nil);
    [window close];
}

static void test_moved_items_show_their_shortcuts_in_the_menu_bar(void) {
    id target = [MenuShortcutsTarget new];
    NSMenu *previous = NSApp.mainMenu;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(50);
    HWND hwnd = _cr_win32_window_hwnd(window);
    NSApp.mainMenu = app_style_main_menu(target);
    _crb_window_set_menu([window _windowPeer], NSApp.mainMenu);
    _CRPlatformPumpMainLoop(50);
    HMENU bar = GetMenu(hwnd);
    ASSERT_TRUE(bar != NULL);
    ASSERT_EQ(GetMenuItemCount(bar), 4);
    ASSERT_TRUE([menu_item_text(bar, 0) isEqualToString:@"File"]);
    ASSERT_TRUE([menu_item_text(bar, 1) isEqualToString:@"Edit"]);
    ASSERT_TRUE([menu_item_text(bar, 3) isEqualToString:@"Help"]);
    HMENU file = GetSubMenu(bar, 0);
    ASSERT_TRUE(file != NULL);
    int n = GetMenuItemCount(file);
    ASSERT_EQ(n, 5);
    ASSERT_TRUE([menu_item_text(file, n - 1) isEqualToString:@"Quit DeaDBeeF\tCtrl+Q"]);
    HMENU edit = GetSubMenu(bar, 1);
    ASSERT_TRUE(edit != NULL);
    n = GetMenuItemCount(edit);
    ASSERT_EQ(n, 8);
    ASSERT_TRUE([menu_item_text(edit, 4) isEqualToString:@"Preferences…\tCtrl+,"]);
    HMENU help = GetSubMenu(bar, 3);
    ASSERT_TRUE(help != NULL);
    n = GetMenuItemCount(help);
    ASSERT_TRUE([menu_item_text(help, n - 1) isEqualToString:@"About DeaDBeeF"]);
    NSApp.mainMenu = previous;
    _crb_window_set_menu([window _windowPeer], nil);
    [window close];
}

/* The text of the shortcut is literal: Control is Ctrl+, Command is Win+ */
static void test_control_and_command_items_show_ctrl_and_win(void) {
    id target = [MenuShortcutsTarget new];
    NSMenu *previous = NSApp.mainMenu;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(50);
    HWND hwnd = _cr_win32_window_hwnd(window);
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"Test" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Test"];
    [menu addItem:make_item("Close", 'w', CTL, target)];
    [menu addItem:make_item("Reload", 'r', SUP, target)];
    [menu addItem:make_item("Both", 'b', CTL | SUP | SHF, target)];
    top.submenu = menu;
    [main addItem:top];
    NSApp.mainMenu = main;
    _crb_window_set_menu([window _windowPeer], main);
    _CRPlatformPumpMainLoop(50);
    HMENU bar = GetMenu(hwnd);
    ASSERT_TRUE(bar != NULL);
    HMENU sub = GetSubMenu(bar, 0);
    ASSERT_TRUE(sub != NULL);
    ASSERT_TRUE([menu_item_text(sub, 0) isEqualToString:@"Close\tCtrl+W"]);
    ASSERT_TRUE([menu_item_text(sub, 1) isEqualToString:@"Reload\tWin+R"]);
    ASSERT_TRUE([menu_item_text(sub, 2) isEqualToString:@"Both\tWin+Ctrl+Shift+B"]);
    NSApp.mainMenu = previous;
    _crb_window_set_menu([window _windowPeer], nil);
    [window close];
}

void run_menu_shortcuts_tests(void) {
    RUN_TEST(test_function_key_constants_have_appkit_values);
    RUN_TEST(test_main_menu_has_no_two_items_with_the_same_key);
    RUN_TEST(test_main_menu_has_no_application_menu_and_no_odd_separators);
    RUN_TEST(test_quit_and_preferences_keys_are_unique);
    RUN_TEST(test_function_key_items_map_to_function_keys);
    RUN_TEST(test_literal_function_key_equivalents_map_to_function_keys);
    RUN_TEST(test_function_key_items_show_their_names);
    RUN_TEST(test_moved_items_show_their_shortcuts_in_the_menu_bar);
    RUN_TEST(test_format_c_makes_the_function_key_character);
    RUN_TEST(test_menu_keys_are_matched_literally);
    RUN_TEST(test_table_toggle_key_is_command_unless_set);
    RUN_TEST(test_control_and_command_items_show_ctrl_and_win);
}

#else /* GTK */

#if CR_GTK == 4
/* The "accel" attribute of the item with the label, searched in a menu model and its sections and submenus */
static char *model_accel(GMenuModel *model, const char *label) {
    for (int i = 0; i < g_menu_model_get_n_items(model); i++) {
        char *title = NULL, *accel = NULL;
        g_menu_model_get_item_attribute(model, i, "label", "s", &title);
        BOOL match = title && strcmp(title, label) == 0;
        if (match) g_menu_model_get_item_attribute(model, i, "accel", "s", &accel);
        g_free(title);
        if (match) return accel;
        GMenuModel *link = g_menu_model_get_item_link(model, i, "section");
        if (!link) link = g_menu_model_get_item_link(model, i, "submenu");
        if (link) {
            char *found = model_accel(link, label);
            g_object_unref(link);
            if (found) return found;
        }
    }
    return NULL;
}
#else
static char *shell_accel(GtkWidget *shell, const char *label) {
    char *result = NULL;
    GList *children = gtk_container_get_children(GTK_CONTAINER(shell));
    for (GList *l = children; l && !result; l = l->next) {
        GtkWidget *sub = GTK_IS_MENU_ITEM(l->data) ? gtk_menu_item_get_submenu(GTK_MENU_ITEM(l->data)) : NULL;
        if (sub) {
            result = shell_accel(sub, label);
            continue;
        }
        GtkWidget *child = GTK_IS_BIN(l->data) ? gtk_bin_get_child(GTK_BIN(l->data)) : NULL;
        if (!child || !GTK_IS_ACCEL_LABEL(child)) continue;
        if (strcmp(gtk_label_get_text(GTK_LABEL(child)), label) != 0) continue;
        guint key = 0;
        GdkModifierType mods = 0;
        gtk_accel_label_get_accel(GTK_ACCEL_LABEL(child), &key, &mods);
        result = key ? gtk_accelerator_name(key, mods) : g_strdup("");
    }
    g_list_free(children);
    return result;
}
#endif

static void test_function_key_items_show_their_names(void) {
    [NSApplication sharedApplication];
    id target = [MenuShortcutsTarget new];
    NSMenu *main = view_main_menu(target);
#if CR_GTK == 3
    GtkWidget *host = gtk_window_new(GTK_WINDOW_TOPLEVEL);
#else
    GtkWidget *host = gtk_window_new();
#endif
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
#if CR_GTK == 3
    char *sidebar = shell_accel(bar, "Show Sidebar");
    char *fullScreen = shell_accel(bar, "Enter Full Screen");
#else
    GMenuModel *model = NULL;
    g_object_get(bar, "menu-model", &model, NULL);
    ASSERT_TRUE(model != NULL);
    char *sidebar = model_accel(model, "Show Sidebar");
    char *fullScreen = model_accel(model, "Enter Full Screen");
    g_object_unref(model);
#endif
    ASSERT_TRUE(sidebar != NULL);
    ASSERT_TRUE(fullScreen != NULL);
    ASSERT_STR_EQ(sidebar, "F9");
    ASSERT_STR_EQ(fullScreen, "F11");
    g_free(sidebar);
    g_free(fullScreen);
    g_object_unref(bar);
#if CR_GTK == 3
    gtk_widget_destroy(host);
#else
    gtk_window_destroy(GTK_WINDOW(host));
#endif
}

static void test_moved_items_show_their_shortcuts_in_the_menu_bar(void) {
    [NSApplication sharedApplication];
    id target = [MenuShortcutsTarget new];
    NSMenu *main = app_style_main_menu(target);
#if CR_GTK == 3
    GtkWidget *host = gtk_window_new(GTK_WINDOW_TOPLEVEL);
#else
    GtkWidget *host = gtk_window_new();
#endif
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
#if CR_GTK == 3
    GList *tops = gtk_container_get_children(GTK_CONTAINER(bar));
    ASSERT_EQ(g_list_length(tops), 4);
    const char *expected[] = { "File", "Edit", "View", "Help" };
    int i = 0;
    for (GList *l = tops; l; l = l->next, i++) {
        GtkWidget *child = gtk_bin_get_child(GTK_BIN(l->data));
        ASSERT_TRUE(child && GTK_IS_LABEL(child));
        ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(child)), expected[i]);
    }
    g_list_free(tops);
    char *quit = shell_accel(bar, "Quit DeaDBeeF");
    char *prefs = shell_accel(bar, "Preferences…");
#else
    GMenuModel *model = NULL;
    g_object_get(bar, "menu-model", &model, NULL);
    ASSERT_TRUE(model != NULL);
    /* the entries of the bar are in one section */
    ASSERT_EQ(g_menu_model_get_n_items(model), 1);
    GMenuModel *entries = g_menu_model_get_item_link(model, 0, "section");
    ASSERT_TRUE(entries != NULL);
    ASSERT_EQ(g_menu_model_get_n_items(entries), 4);
    const char *expected[] = { "File", "Edit", "View", "Help" };
    for (int i = 0; i < 4; i++) {
        char *label = NULL;
        g_menu_model_get_item_attribute(entries, i, "label", "s", &label);
        ASSERT_TRUE(label != NULL);
        ASSERT_STR_EQ(label, expected[i]);
        g_free(label);
    }
    g_object_unref(entries);
    char *quit = model_accel(model, "Quit DeaDBeeF");
    char *prefs = model_accel(model, "Preferences…");
    g_object_unref(model);
#endif
    ASSERT_TRUE(quit != NULL);
    ASSERT_TRUE(prefs != NULL);
    /* the program's Command is Ctrl here: "<Control>q" or "<Primary>q" and the comma key, whichever way the toolkit writes them */
    ASSERT_TRUE(strstr(quit, "Control") || strstr(quit, "Primary"));
    ASSERT_TRUE(quit[strlen(quit) - 1] == 'q');
    ASSERT_TRUE(strstr(prefs, "Control") || strstr(prefs, "Primary"));
    ASSERT_TRUE(strstr(prefs, "comma") || prefs[strlen(prefs) - 1] == ',');
    g_free(quit);
    g_free(prefs);
    g_object_unref(bar);
#if CR_GTK == 3
    gtk_widget_destroy(host);
#else
    gtk_window_destroy(GTK_WINDOW(host));
#endif
}

/* The accelerator shown is literal: Control is Ctrl, Command is Super (the Windows key), both together are both */
static void test_control_and_command_items_show_ctrl_and_super(void) {
    [NSApplication sharedApplication];
    id target = [MenuShortcutsTarget new];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"Test" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Test"];
    [menu addItem:make_item("Close", 'w', CTL, target)];
    [menu addItem:make_item("Reload", 'r', SUP, target)];
    [menu addItem:make_item("Both", 'b', CTL | SUP, target)];
    top.submenu = menu;
    [main addItem:top];
#if CR_GTK == 3
    GtkWidget *host = gtk_window_new(GTK_WINDOW_TOPLEVEL);
#else
    GtkWidget *host = gtk_window_new();
#endif
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
#if CR_GTK == 3
    char *close = shell_accel(bar, "Close");
    char *reload = shell_accel(bar, "Reload");
    char *both = shell_accel(bar, "Both");
#else
    GMenuModel *model = NULL;
    g_object_get(bar, "menu-model", &model, NULL);
    ASSERT_TRUE(model != NULL);
    char *close = model_accel(model, "Close");
    char *reload = model_accel(model, "Reload");
    char *both = model_accel(model, "Both");
    g_object_unref(model);
#endif
    ASSERT_TRUE(close && reload && both);
    ASSERT_TRUE((strstr(close, "Control") || strstr(close, "Primary")) && !strstr(close, "Super"));
    ASSERT_TRUE(close[strlen(close) - 1] == 'w');
    ASSERT_TRUE(strstr(reload, "Super") && !strstr(reload, "Control") && !strstr(reload, "Primary"));
    ASSERT_TRUE(reload[strlen(reload) - 1] == 'r');
    ASSERT_TRUE(strstr(both, "Super") && (strstr(both, "Control") || strstr(both, "Primary")));
    g_free(close);
    g_free(reload);
    g_free(both);
    g_object_unref(bar);
#if CR_GTK == 3
    gtk_widget_destroy(host);
#else
    gtk_window_destroy(GTK_WINDOW(host));
#endif
}

void run_menu_shortcuts_tests(void) {
    RUN_TEST(test_function_key_constants_have_appkit_values);
    RUN_TEST(test_main_menu_has_no_two_items_with_the_same_key);
    RUN_TEST(test_main_menu_has_no_application_menu_and_no_odd_separators);
    RUN_TEST(test_quit_and_preferences_keys_are_unique);
    RUN_TEST(test_function_key_items_map_to_function_keys);
    RUN_TEST(test_literal_function_key_equivalents_map_to_function_keys);
    RUN_TEST(test_function_key_items_show_their_names);
    RUN_TEST(test_moved_items_show_their_shortcuts_in_the_menu_bar);
    RUN_TEST(test_format_c_makes_the_function_key_character);
    RUN_TEST(test_menu_keys_are_matched_literally);
    RUN_TEST(test_table_toggle_key_is_command_unless_set);
    RUN_TEST(test_control_and_command_items_show_ctrl_and_super);
}

#endif
