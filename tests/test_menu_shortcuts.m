/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The function key constants (NSF1FunctionKey ... NSF35FunctionKey) have the values of AppKit's NSEvent.h; no two items
 * of a main menu like the one of a program with a Mac style menu share a key and modifiers once the keys have been
 * mapped to what this library shows (Command is Ctrl, Control is Super, Option is Alt); and an item with the key F9 or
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

#define CMD NSEventModifierFlagCommand
#define OPT NSEventModifierFlagOption
#define SHF NSEventModifierFlagShift
#define CTL NSEventModifierFlagControl

/* The items of the main menu of DeaDBeeF's CocoaUI which have a key equivalent, as -[AppDelegate buildMainMenu]
   (plugins/cocoaui/AppDelegate.m) has them in its `#ifndef __APPLE__` form: the keys of its application, File, Edit,
   View, Playback, Window and Help menus (the items "Hide DeaDBeeF" and "Hide Others" are not in it off Apple). A
   change of a key there has to be made here. */
static const MenuKey g_mainMenuKeys[] = {
    { "Preferences…", ',', CMD },
    { "Quit DeaDBeeF", 'q', CMD },
    { "Open File(s)", 'o', CMD },
    { "Close Window", 'w', CMD | SHF },
    { "Close Tab", 'w', CMD },
    { "New Playlist", 'n', CMD },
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
    NSString *k = [NSString stringWithCharacters:&key length:1];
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

    /* the check does find a collision: Control+Command (Mac) becomes Super+Ctrl, Command alone stays Ctrl */
    NSMutableArray<NSMenuItem *> *two = [NSMutableArray array];
    [two addObject:make_item("One", 'w', CMD, target)];
    [two addObject:make_item("Two", 'w', CTL | CMD, target)];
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

void run_menu_shortcuts_tests(void) {
    RUN_TEST(test_function_key_constants_have_appkit_values);
    RUN_TEST(test_main_menu_has_no_two_items_with_the_same_key);
    RUN_TEST(test_function_key_items_map_to_function_keys);
    RUN_TEST(test_function_key_items_show_their_names);
    RUN_TEST(test_format_c_makes_the_function_key_character);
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

void run_menu_shortcuts_tests(void) {
    RUN_TEST(test_function_key_constants_have_appkit_values);
    RUN_TEST(test_main_menu_has_no_two_items_with_the_same_key);
    RUN_TEST(test_function_key_items_map_to_function_keys);
    RUN_TEST(test_function_key_items_show_their_names);
    RUN_TEST(test_format_c_makes_the_function_key_character);
}

#endif
