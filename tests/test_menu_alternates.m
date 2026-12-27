/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Alternate menu items (NSMenuItem.alternate): which items share a row, the layout of a menu with them, and that the menus
 * of the toolkits and the search leave them out while their shortcuts work. How they show and what is performed is in
 * test_modern_behaviour.m. On all backends. Suite "menu_alternates" ("menualternates" on GTK).
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "gtk_test_helpers.h"
#import "gtk_quiet_pump.h"
#import "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRMenuAlternates.h"
#import "../ApeKitten/AppKit/_CRMenuSearch.h"
#import "../ApeKitten/AppKit/_CRMenus.h"
#import "../ApeKitten/AppKit/_CRModernMenuLayout.h"
#import "test_harness.h"

#define CTRL NSEventModifierFlagControl
#define CMD NSEventModifierFlagCommand
#define SHIFT NSEventModifierFlagShift
#define ALT NSEventModifierFlagOption

static NSMutableArray<NSString *> *g_done;

@interface CRAlternateTarget : NSObject
@end
@implementation CRAlternateTarget
- (void)act:(NSMenuItem *)sender { [g_done addObject:sender.title]; }
@end

static CRAlternateTarget *target(void) {
    static CRAlternateTarget *one;
    if (!one) one = [[CRAlternateTarget alloc] init];
    return one;
}

static NSMenuItem *add(NSMenu *menu, NSString *title, NSString *key, NSEventModifierFlags mask) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(act:) keyEquivalent:key];
    item.keyEquivalentModifierMask = mask;
    item.target = target();
    return item;
}

static NSMenuItem *add_alternate(NSMenu *menu, NSString *title, NSString *key, NSEventModifierFlags mask) {
    NSMenuItem *item = add(menu, title, key, mask);
    item.alternate = YES;
    return item;
}

static NSMenu *new_menu(NSString *title) {
    [NSApplication sharedApplication];
    return [[NSMenu alloc] initWithTitle:title];
}

/* The titles of the rows, each with its alternates: "Close(Close all,Close others),Quit" */
static const char *groups_of(NSMenu *menu) {
    NSMutableArray<NSString *> *rows = [NSMutableArray array];
    _CRMenuEnumerate(menu, ^(NSMenuItem *item, BOOL startsGroup) {
        (void)startsGroup;
        NSMutableArray<NSString *> *alternates = [NSMutableArray array];
        for (NSMenuItem *each in _CRMenuItemAlternates(item)) [alternates addObject:each.title];
        [rows addObject:alternates.count == 0 ? item.title
                            : [NSString stringWithFormat:@"%@(%@)", item.title, [alternates componentsJoinedByString:@","]]];
    });
    return [rows componentsJoinedByString:@","].UTF8String;
}

/* --- Groups --- */

static void test_an_alternate_belongs_to_the_item_before_it(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"Close", @"w", CTRL);
    NSMenuItem *all = add(menu, @"Close all", @"w", CTRL | ALT);
    ASSERT_TRUE(!all.isAlternate);
    ASSERT_STR_EQ(groups_of(menu), "Close,Close all");
    all.alternate = YES;
    ASSERT_TRUE(all.alternate);
    ASSERT_STR_EQ(groups_of(menu), "Close(Close all)");
    add_alternate(menu, @"Close others", @"w", CTRL | ALT | SHIFT);
    add(menu, @"Quit", @"q", CTRL);
    ASSERT_STR_EQ(groups_of(menu), "Close(Close all,Close others),Quit");
    ASSERT_EQ(menu.numberOfItems, 4); /* the menu of the program has all of them */
}

static void test_an_alternate_without_a_partner_is_an_item_of_its_own(void) {
    NSMenu *menu = new_menu(@"File");
    add_alternate(menu, @"First", @"a", ALT); /* nothing before it */
    add_alternate(menu, @"Second", @"a", ALT | SHIFT); /* (but it can have alternates itself) */
    add(menu, @"Other", @"b", CTRL);
    add_alternate(menu, @"Another key", @"c", CTRL | ALT);
    add(menu, @"Same", @"d", CTRL);
    [menu addItem:[NSMenuItem separatorItem]];
    add_alternate(menu, @"Behind", @"d", CTRL | ALT);
    ASSERT_STR_EQ(groups_of(menu), "First(Second),Other,Another key,Same,Behind");
}

static void test_the_mask_of_its_item_never_shows(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"Close", @"w", CTRL);
    add_alternate(menu, @"Twin", @"w", CTRL);
    /* Command and Control don't count: what is held for them is the same */
    add_alternate(menu, @"Command", @"w", CMD);
    add_alternate(menu, @"Close all", @"w", CTRL | ALT);
    ASSERT_STR_EQ(groups_of(menu), "Close(Close all)");
}

static void test_items_without_a_key_equivalent_can_be_alternates(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"Copy", @"", CMD);
    NSMenuItem *path = add_alternate(menu, @"Copy path", @"", ALT);
    ASSERT_STR_EQ(groups_of(menu), "Copy(Copy path)");
    ASSERT_EQ(_CRMenuItemAlternateModifiers(path), ALT);
    path.keyEquivalent = @"c";
    ASSERT_STR_EQ(groups_of(menu), "Copy,Copy path");
}

static void test_an_upper_case_key_is_the_same_key_with_shift(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"Find next", @"g", CTRL);
    NSMenuItem *previous = add_alternate(menu, @"Find previous", @"G", CTRL);
    ASSERT_STR_EQ(groups_of(menu), "Find next(Find previous)");
    ASSERT_EQ(_CRMenuItemAlternateModifiers(previous), SHIFT);
}

static void test_a_hidden_item_takes_its_alternates_with_it(void) {
    NSMenu *menu = new_menu(@"File");
    NSMenuItem *close = add(menu, @"Close", @"w", CTRL);
    NSMenuItem *all = add_alternate(menu, @"Close all", @"w", CTRL | ALT);
    add(menu, @"Quit", @"q", CTRL);
    close.hidden = YES;
    ASSERT_STR_EQ(groups_of(menu), "Quit");
    close.hidden = NO;
    all.hidden = YES;
    ASSERT_STR_EQ(groups_of(menu), "Close,Quit");
}

static void test_it_becomes_a_row_when_its_item_goes(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"Open", @"o", CTRL);
    NSMenuItem *close = add(menu, @"Close", @"w", CTRL);
    NSMenuItem *all = add_alternate(menu, @"Close all", @"w", CTRL | ALT);
    [menu removeItem:close];
    ASSERT_STR_EQ(groups_of(menu), "Open,Close all");
    [menu insertItem:close atIndex:1];
    ASSERT_STR_EQ(groups_of(menu), "Open,Close(Close all)");
    all.alternate = NO;
    ASSERT_STR_EQ(groups_of(menu), "Open,Close,Close all");
}

static void test_a_copy_is_an_alternate_too(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"Close", @"w", CTRL);
    NSMenuItem *all = add_alternate(menu, @"Close all", @"w", CTRL | ALT);
    ASSERT_TRUE([all copy] != all);
    ASSERT_TRUE([[all copy] isAlternate]);
    ASSERT_STR_EQ(groups_of([menu copy]), "Close(Close all)");
}

/* --- The layout --- */

static const _CRModernMenuOptions kOptions = { _CRModernMenuStyleShadow, 0, 0, 0 };

static _CRModernMenuLayout *layout_of(NSMenu *menu) {
    return [[_CRModernMenuLayout alloc] initWithRows:[_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:YES]
                                             options:kOptions];
}

static const char *titles_of(_CRModernMenuLayout *layout) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (_CRModernMenuRow *row in layout.rows) [titles addObject:row.title];
    return [titles componentsJoinedByString:@","].UTF8String;
}

static void test_the_rows_change_with_the_modifier_keys(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"New", @"n", CTRL);
    add(menu, @"Close", @"w", CTRL);
    add_alternate(menu, @"Close all", @"w", CTRL | ALT).enabled = NO;
    add_alternate(menu, @"Close others", @"w", CTRL | ALT | SHIFT);
    _CRModernMenuLayout *layout = layout_of(menu);
    ASSERT_STR_EQ(titles_of(layout), "New,Close");
    ASSERT_EQ(layout.alternateModifiers, ALT | SHIFT);
    ASSERT_TRUE([layout showAlternatesForModifiers:ALT]);
    ASSERT_STR_EQ(titles_of(layout), "New,Close all");
    ASSERT_TRUE(!layout.rows[1].enabled);
    ASSERT_STR_EQ(layout.rows[1].shortcut.UTF8String, "Ctrl+Alt+W");
    ASSERT_STR_EQ(layout.baseRows[1].title.UTF8String, "Close");
    ASSERT_TRUE(![layout showAlternatesForModifiers:ALT]); /* nothing new */
    ASSERT_TRUE(![layout showAlternatesForModifiers:ALT | CTRL]);
    ASSERT_TRUE([layout showAlternatesForModifiers:ALT | SHIFT]);
    ASSERT_STR_EQ(titles_of(layout), "New,Close others");
    ASSERT_TRUE([layout showAlternatesForModifiers:SHIFT]); /* exactly the keys: none has these */
    ASSERT_STR_EQ(titles_of(layout), "New,Close");
}

static void test_the_menu_has_room_for_all_alternates(void) {
    NSMenu *menu = new_menu(@"File");
    add(menu, @"New", @"", 0);
    add(menu, @"Close", @"", 0);
    add(menu, @"Quit", @"", 0);
    _CRModernMenuLayout *without = layout_of(menu);
    NSMenuItem *all = [[NSMenuItem alloc] initWithTitle:@"Close all of the windows which this program has opened today"
                                                 action:@selector(act:)
                                          keyEquivalent:@""];
    all.keyEquivalentModifierMask = ALT;
    all.alternate = YES;
    all.state = NSControlStateValueOn;
    [menu insertItem:all atIndex:2];
    _CRModernMenuLayout *layout = layout_of(menu);
    ASSERT_TRUE(layout.size.width > without.size.width);
    ASSERT_TRUE(layout.titleX > without.titleX); /* for its check mark */
    NSSize size = layout.size;
    NSRect frames[3];
    CGFloat titleX = layout.titleX, trailingX = layout.trailingX;
    for (NSUInteger i = 0; i < 3; i++) frames[i] = layout.rows[i].frame;
    ASSERT_TRUE([layout showAlternatesForModifiers:ALT]);
    ASSERT_TRUE(NSEqualSizes(layout.size, size));
    ASSERT_DOUBLE_EQ(layout.titleX, titleX, 0);
    ASSERT_DOUBLE_EQ(layout.trailingX, trailingX, 0);
    for (NSUInteger i = 0; i < 3; i++) ASSERT_TRUE(NSEqualRects(layout.rows[i].frame, frames[i]));
}

static void test_a_row_is_as_high_as_its_highest_alternate(void) {
    /* rows with a shortcut are higher than those which open a submenu */
    NSMenu *menu = new_menu(@"File");
    NSMenuItem *more = add(menu, @"More", @"", 0);
    more.submenu = new_menu(@"More");
    add(more.submenu, @"One", @"", 0);
    add(menu, @"Save", @"s", CTRL);
    CGFloat low = layout_of(menu).rows[0].frame.size.height, high = layout_of(menu).rows[1].frame.size.height;
    ASSERT_TRUE(high > low);
    NSMenuItem *all = [[NSMenuItem alloc] initWithTitle:@"All" action:@selector(act:) keyEquivalent:@""];
    all.keyEquivalentModifierMask = ALT;
    all.alternate = YES;
    [menu insertItem:all atIndex:1];
    _CRModernMenuLayout *layout = layout_of(menu);
    ASSERT_DOUBLE_EQ(layout.rows[0].frame.size.height, high, 0);
    ASSERT_DOUBLE_EQ(layout.rows[1].frame.origin.y, NSMaxY(layout.rows[0].frame), 0);
    [layout showAlternatesForModifiers:ALT];
    ASSERT_STR_EQ(titles_of(layout), "All,Save");
    ASSERT_DOUBLE_EQ(layout.rows[0].frame.size.height, high, 0);
}

static void test_a_lower_layout_keeps_the_font_and_what_shows(void) {
    NSMenu *menu = new_menu(@"File");
    for (int i = 0; i < 20; i++) add(menu, [NSString stringWithFormat:@"Row %d", i], @"", 0);
    add_alternate(menu, @"Other", @"", ALT);
    _CRModernMenuLayout *layout =
        [[_CRModernMenuLayout alloc] initWithRows:[_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:YES]
                                          options:kOptions
                                             font:[NSFont menuFontOfSize:[NSFont menuFontOfSize:0].pointSize * 2]];
    ASSERT_DOUBLE_EQ(layout.factor, 2.0, 0.001);
    [layout showAlternatesForModifiers:ALT];
    _CRModernMenuLayout *lower = [layout layoutWithHeight:300];
    ASSERT_DOUBLE_EQ(lower.size.height, 300, 0);
    ASSERT_DOUBLE_EQ(lower.size.width, layout.size.width, 0);
    ASSERT_DOUBLE_EQ(lower.factor, 2.0, 0.001);
    ASSERT_DOUBLE_EQ(lower.rows[0].frame.size.height, layout.rows[0].frame.size.height, 0);
    ASSERT_STR_EQ(lower.rows.lastObject.title.UTF8String, "Other");
    ASSERT_STR_EQ(lower.baseRows.lastObject.title.UTF8String, "Row 19");
}

/* --- The search --- */

static void test_the_search_leaves_them_out(void) {
    NSMenu *bar = new_menu(@"Bar");
    NSMenu *file = new_menu(@"File");
    [bar addItemWithTitle:@"File" action:NULL keyEquivalent:@""].submenu = file;
    add(file, @"Close", @"w", CTRL);
    NSMenuItem *all = add_alternate(file, @"Close all", @"w", CTRL | ALT);
    ASSERT_EQ([[[_CRMenuSearchIndex alloc] initWithMenu:bar] resultsForText:@"close"].count, 1);
    all.alternate = NO;
    ASSERT_EQ([[[_CRMenuSearchIndex alloc] initWithMenu:bar] resultsForText:@"close"].count, 2);
}

/* --- The shortcuts and the menus of the toolkits --- */

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(30);
#else
    cr_test_pump_steps_until_quiet(60, 1000);
#endif
}

#ifdef _WIN32
static NSString *native_titles(NSWindow *window) {
    HMENU menu = GetSubMenu(GetMenu(_cr_win32_window_hwnd(window)), 0);
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (int i = 0; i < GetMenuItemCount(menu); i++) {
        WCHAR wide[128] = { 0 };
        GetMenuStringW(menu, (UINT)i, wide, 128, MF_BYPOSITION);
        char utf8[512] = { 0 };
        WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, sizeof(utf8), NULL, NULL);
        [titles addObject:[@(utf8) componentsSeparatedByString:@"\t"][0]];
    }
    return [titles componentsJoinedByString:@","];
}
#elif CR_GTK == 4
static void add_titles(GMenuModel *model, NSMutableArray<NSString *> *titles) {
    for (int i = 0; i < g_menu_model_get_n_items(model); i++) {
        char *title = NULL;
        g_menu_model_get_item_attribute(model, i, "label", "s", &title);
        GMenuModel *submenu = g_menu_model_get_item_link(model, i, "submenu");
        GMenuModel *section = g_menu_model_get_item_link(model, i, "section");
        if (title && !submenu) [titles addObject:@(title)];
        g_free(title);
        if (submenu) add_titles(submenu, titles);
        if (section) add_titles(section, titles);
        g_clear_object(&submenu);
        g_clear_object(&section);
    }
}

static NSString *native_titles(NSWindow *window) {
    GtkWidget *bar = _cr_gtk_test_find_type([window _gtkWindowWidget], GTK_TYPE_POPOVER_MENU_BAR);
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    if (bar) add_titles(gtk_popover_menu_bar_get_menu_model(GTK_POPOVER_MENU_BAR(bar)), titles);
    return [titles componentsJoinedByString:@","];
}
#else
static NSString *native_titles(NSWindow *window) {
    GtkWidget *bar = _cr_gtk_test_find_type([window _gtkWindowWidget], GTK_TYPE_MENU_BAR);
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    GList *tops = bar ? gtk_container_get_children(GTK_CONTAINER(bar)) : NULL;
    GtkWidget *menu = tops ? gtk_menu_item_get_submenu(GTK_MENU_ITEM(tops->data)) : NULL;
    GList *items = menu ? gtk_container_get_children(GTK_CONTAINER(menu)) : NULL;
    for (GList *l = items; l; l = l->next) {
        const char *label = gtk_menu_item_get_label(GTK_MENU_ITEM(l->data));
        [titles addObject:@(label ?: "?")];
    }
    g_list_free(items);
    g_list_free(tops);
    return [titles componentsJoinedByString:@","];
}
#endif

static void test_native_menus_leave_them_out(void) {
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *bar = new_menu(@"Bar");
    NSMenu *file = new_menu(@"File");
    [bar addItemWithTitle:@"File" action:NULL keyEquivalent:@""].submenu = file;
    add(file, @"Open", @"o", CTRL);
    NSMenuItem *close = add(file, @"Close", @"w", CTRL);
    NSMenuItem *all = add_alternate(file, @"Close all", @"w", CTRL | ALT);
    NSApp.mainMenu = bar;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_STR_EQ(native_titles(window).UTF8String, "Open,Close");
    all.alternate = NO;
    pump();
    ASSERT_STR_EQ(native_titles(window).UTF8String, "Open,Close,Close all");
    all.alternate = YES;
    pump();
    ASSERT_STR_EQ(native_titles(window).UTF8String, "Open,Close");
    [file removeItem:close];
    pump();
    ASSERT_STR_EQ(native_titles(window).UTF8String, "Open,Close all");
    [window close];
    NSApp.mainMenu = previous;
    pump();
}

static void test_their_shortcuts_work_while_no_menu_is_open(void) {
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *bar = new_menu(@"Bar");
    NSMenu *file = new_menu(@"File");
    [bar addItemWithTitle:@"File" action:NULL keyEquivalent:@""].submenu = file;
    add(file, @"Close", @"w", CTRL);
    add_alternate(file, @"Twin", @"w", CTRL | CMD);
    add_alternate(file, @"Close all", @"w", CTRL | ALT);
    NSApp.mainMenu = bar;
    g_done = [NSMutableArray array];
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('w', CTRL | ALT));
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('w', CTRL));
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('w', CTRL | CMD)); /* also of one which never shows */
    ASSERT_TRUE(!_CRPerformMenuKeyEquivalent('w', ALT));
    ASSERT_STR_EQ([g_done componentsJoinedByString:@","].UTF8String, "Close all,Close,Twin");
    NSApp.mainMenu = previous;
}

void run_menu_alternates_tests(void) {
    RUN_TEST(test_an_alternate_belongs_to_the_item_before_it);
    RUN_TEST(test_an_alternate_without_a_partner_is_an_item_of_its_own);
    RUN_TEST(test_the_mask_of_its_item_never_shows);
    RUN_TEST(test_items_without_a_key_equivalent_can_be_alternates);
    RUN_TEST(test_an_upper_case_key_is_the_same_key_with_shift);
    RUN_TEST(test_a_hidden_item_takes_its_alternates_with_it);
    RUN_TEST(test_it_becomes_a_row_when_its_item_goes);
    RUN_TEST(test_a_copy_is_an_alternate_too);
    RUN_TEST(test_the_rows_change_with_the_modifier_keys);
    RUN_TEST(test_the_menu_has_room_for_all_alternates);
    RUN_TEST(test_a_row_is_as_high_as_its_highest_alternate);
    RUN_TEST(test_a_lower_layout_keeps_the_font_and_what_shows);
    RUN_TEST(test_the_search_leaves_them_out);
    RUN_TEST(test_native_menus_leave_them_out);
    RUN_TEST(test_their_shortcuts_work_while_no_menu_is_open);
}
