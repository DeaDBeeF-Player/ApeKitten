/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menus, toolbars and the popup button, as AppKit has them: the menu bar follows changes of the main menu, the delegate
 * of a menu hears that it opens and closes, a toolbar's items can be inserted, removed and are validated, a pull-down
 * list keeps its title. Suite "menustoolbars" (GTK, --suite=menustoolbars) and "menus_toolbars" (Windows).
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include <dlfcn.h>
#import "gtk_test_helpers.h"
#import "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif
#import "../ApeKitten/AppKit/_CRControls.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#import "test_harness.h"

static void pump(int iterations) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(10 * (unsigned)iterations);
#else
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
#endif
}

static NSWindow *show_window(NSView *content) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    if (content) window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump(20);
    return window;
}

/* Runs the block from the event loop, later (with the toolkit's timer: a nested loop of a menu runs it) */
#ifdef _WIN32
static void (^g_later)(void);
static void CALLBACK later_fired(HWND hwnd, UINT message, UINT_PTR timer, DWORD time) {
    (void)hwnd; (void)message; (void)time;
    KillTimer(NULL, timer);
    void (^block)(void) = g_later;
    g_later = nil;
    if (block) block();
}
static void later(unsigned ms, void (^block)(void)) {
    g_later = [block copy];
    SetTimer(NULL, 0, ms, later_fired);
}
#else
static gboolean later_fired(gpointer data) {
    void (^block)(void) = (__bridge_transfer void (^)(void))data;
    block();
    return G_SOURCE_REMOVE;
}
static void later(unsigned ms, void (^block)(void)) {
    g_timeout_add(ms, later_fired, (__bridge_retained void *)[block copy]);
}
#endif

/* --- The menu bar --- */

#ifndef _WIN32
/* Every label of a GTK 3 bar, its menus included; every label of the model of a GTK 4 bar */
#if CR_GTK == 3
static void collect_labels(GtkWidget *w, NSMutableArray<NSString *> *out) {
    if (GTK_IS_LABEL(w)) [out addObject:@(gtk_label_get_text(GTK_LABEL(w)))];
    if (GTK_IS_MENU_ITEM(w)) {
        GtkWidget *sub = gtk_menu_item_get_submenu(GTK_MENU_ITEM(w));
        if (sub) collect_labels(sub, out);
    }
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) collect_labels(c, out);
}
#else
static void collect_model_labels(GMenuModel *model, NSMutableArray<NSString *> *out, NSMutableArray<NSString *> *accels) {
    for (int i = 0; i < g_menu_model_get_n_items(model); i++) {
        char *label = NULL, *accel = NULL;
        if (g_menu_model_get_item_attribute(model, i, "label", "s", &label)) {
            [out addObject:@(label)];
            if (accels) {
                [accels addObject:g_menu_model_get_item_attribute(model, i, "accel", "s", &accel) ? @(accel) : @""];
            }
        }
        g_free(label);
        g_free(accel);
        GMenuModel *link = g_menu_model_get_item_link(model, i, "section");
        if (link) {
            collect_model_labels(link, out, accels);
            g_object_unref(link);
        }
        link = g_menu_model_get_item_link(model, i, "submenu");
        if (link) {
            collect_model_labels(link, out, accels);
            g_object_unref(link);
        }
    }
}
#endif

static GtkWidget *bar_of(NSWindow *window) {
    return _cr_gtk_test_find(_cr_window_peer_widget([window _windowPeer]), _CR_TEST_MENU_BAR);
}
#endif

/* The titles of the bar of the window (without its menus) */
static NSArray<NSString *> *bar_titles(NSWindow *window) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
#ifdef _WIN32
    HMENU bar = GetMenu(_cr_win32_window_hwnd(window));
    for (int i = 0; bar && i < GetMenuItemCount(bar); i++) {
        WCHAR text[256] = { 0 };
        GetMenuStringW(bar, (UINT)i, text, 256, MF_BYPOSITION);
        char utf8[768];
        WideCharToMultiByte(CP_UTF8, 0, text, -1, utf8, sizeof(utf8), NULL, NULL);
        [titles addObject:@(utf8)];
    }
#else
    GtkWidget *bar = bar_of(window);
    if (!bar) return titles;
#if CR_GTK == 3
    for (GtkWidget *item = _cr_gtk_first_child(bar); item; item = _cr_gtk_next_sibling(item)) {
        GtkWidget *label = _cr_gtk_test_find_type(item, GTK_TYPE_LABEL);
        if (label) [titles addObject:@(gtk_label_get_text(GTK_LABEL(label)))];
    }
#else
    GMenuModel *model = gtk_popover_menu_bar_get_menu_model(GTK_POPOVER_MENU_BAR(bar));
    /* the bar's model has the items in sections */
    for (int s = 0; model && s < g_menu_model_get_n_items(model); s++) {
        GMenuModel *section = g_menu_model_get_item_link(model, s, "section");
        for (int i = 0; section && i < g_menu_model_get_n_items(section); i++) {
            char *label = NULL;
            if (g_menu_model_get_item_attribute(section, i, "label", "s", &label)) [titles addObject:@(label)];
            g_free(label);
        }
        if (section) g_object_unref(section);
    }
#endif
#endif
    return titles;
}

/* The labels of the bar and of its menus (NO where they cannot be read: Windows fills a menu when it opens) */
static BOOL bar_labels(NSWindow *window, NSMutableArray<NSString *> *labels, NSMutableArray<NSString *> *accels) {
#ifdef _WIN32
    (void)window; (void)labels; (void)accels;
    return NO;
#else
    GtkWidget *bar = bar_of(window);
    if (!bar) return NO;
#if CR_GTK == 3
    (void)accels;
    collect_labels(bar, labels);
#else
    collect_model_labels(gtk_popover_menu_bar_get_menu_model(GTK_POPOVER_MENU_BAR(bar)), labels, accels);
#endif
    return YES;
#endif
}

static BOOL same_strings(NSArray<NSString *> *a, NSArray<NSString *> *b) {
    if (a.count != b.count) {
        fprintf(stderr, "  %lu strings, want %lu\n", (unsigned long)a.count, (unsigned long)b.count);
        return NO;
    }
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i] isEqualToString:b[i]]) {
            fprintf(stderr, "  string %lu: \"%s\", want \"%s\"\n", (unsigned long)i, a[i].UTF8String, b[i].UTF8String);
            return NO;
        }
    }
    return YES;
}

static NSMenuItem *add_submenu(NSMenu *menu, NSString *title, NSArray<NSString *> *items) {
    NSMenuItem *top = [menu addItemWithTitle:title action:nil keyEquivalent:@""];
    NSMenu *sub = [[NSMenu alloc] initWithTitle:title];
    for (NSString *t in items) [sub addItemWithTitle:t action:@selector(terminate:) keyEquivalent:@""];
    top.submenu = sub;
    return top;
}

/* As in AppKit, the bar shows the main menu as it is now: a main menu set when the window is shown already, menus
   added, removed or renamed, items added to a menu, a key equivalent changed */
static void test_menu_bar_follows_the_main_menu(void) {
    [NSApplication sharedApplication];
    NSMenu *previous = NSApp.mainMenu;
    NSApp.mainMenu = nil;
    NSWindow *window = show_window(nil);
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[ @"Open" ]);
    NSApp.mainMenu = main;
    pump(10);
    NSArray<NSString *> *first = bar_titles(window);
    NSMenuItem *extra = add_submenu(main, @"Extra", @[ @"Later" ]);
    pump(10);
    NSArray<NSString *> *added = bar_titles(window);
    [main removeItem:extra];
    pump(10);
    NSArray<NSString *> *removed = bar_titles(window);
    file.title = @"Document";
    pump(10);
    NSArray<NSString *> *renamed = bar_titles(window);
    [file.submenu addItemWithTitle:@"Recent" action:@selector(terminate:) keyEquivalent:@""];
    [file.submenu itemAtIndex:0].keyEquivalent = @"o";
    pump(10);
    NSMutableArray<NSString *> *labels = [NSMutableArray array], *accels = [NSMutableArray array];
    BOOL readable = bar_labels(window, labels, accels);
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    ASSERT_TRUE(same_strings(first, @[ @"File" ]));
    ASSERT_TRUE(same_strings(added, (@[ @"File", @"Extra" ])));
    ASSERT_TRUE(same_strings(removed, @[ @"File" ]));
    ASSERT_TRUE(same_strings(renamed, @[ @"Document" ]));
    if (readable) {
        ASSERT_TRUE([labels containsObject:@"Recent"]);
        NSUInteger open = [labels indexOfObject:@"Open"];
        ASSERT_TRUE(open != NSNotFound);
        if (accels.count == labels.count) ASSERT_TRUE(accels[open].length > 0); /* GTK 4: the accelerator of the model */
    }
}

/* --- What the delegate of a menu hears --- */

@interface MTMenuDelegate : NSObject <NSMenuDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@end

@implementation MTMenuDelegate
- (instancetype)init {
    self = [super init];
    if (self) _log = [NSMutableArray array];
    return self;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    (void)menu;
    [_log addObject:@"update"];
}
- (void)menuWillOpen:(NSMenu *)menu {
    (void)menu;
    [_log addObject:@"open"];
}
- (void)menuDidClose:(NSMenu *)menu {
    (void)menu;
    [_log addObject:@"close"];
}
/* the action of an item of the menu */
- (void)chosen:(id)sender {
    (void)sender;
    [_log addObject:@"action"];
}
@end

/* A delegate which fills its menu again each time it is asked, as a list of files is. It stops after a while, for the
   test to end when it is asked without end. */
@interface MTRefillingDelegate : NSObject <NSMenuDelegate>
@property (nonatomic) int asked;
@end

@implementation MTRefillingDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (++_asked > 50) return;
    [menu removeAllItems];
    [menu addItemWithTitle:@"First" action:@selector(terminate:) keyEquivalent:@""];
    NSMenuItem *hidden = [menu addItemWithTitle:@"Hidden" action:@selector(terminate:) keyEquivalent:@""];
    hidden.hidden = YES;
    NSMenuItem *more = add_submenu(menu, @"More", @[ @"Second" ]);
    [more.submenu itemAtIndex:0].keyEquivalent = @"s";
}
@end

/* The delegate of a menu of the bar changes it while the bar is built from it: that is what the bar shows, it is not
   built once more for it (and then without end). A change made later is still followed. */
static void test_menu_filled_by_its_delegate_builds_the_bar_once(void) {
    [NSApplication sharedApplication];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[ @"Open" ]);
    NSMenuItem *layouts = add_submenu(file.submenu, @"Layouts", @[]);
    MTRefillingDelegate *delegate = [[MTRefillingDelegate alloc] init];
    layouts.submenu.delegate = delegate;
    NSApp.mainMenu = main;
    NSWindow *window = show_window(nil);
    pump(20);
    int shown = delegate.asked;
    pump(20);
    int idle = delegate.asked;
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    BOOL readable = bar_labels(window, labels, nil);
    add_submenu(main, @"Extra", @[ @"Later" ]);
    pump(20);
    int changed = delegate.asked;
    NSArray<NSString *> *titles = bar_titles(window);
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    ASSERT_TRUE(shown < 10);
    ASSERT_EQ(idle, shown);
    ASSERT_TRUE(changed < 20);
    ASSERT_TRUE(same_strings(titles, (@[ @"File", @"Extra" ])));
    if (readable) {
        ASSERT_TRUE([labels containsObject:@"First"]);
        ASSERT_TRUE([labels containsObject:@"Second"]);
        ASSERT_TRUE(![labels containsObject:@"Hidden"]);
    }
}

/* Closes the context menu which is open on the view (as the user does: no item) */
static void close_context_menu(NSView *view) {
#ifdef _WIN32
    (void)view;
    EndMenu();
#else
    GtkWidget *menu = _cr_gtk_test_find([view _gtkWidget], _CR_TEST_CONTEXT_MENU);
    if (menu) _cr_gtk_test_popover_popdown(menu);
#endif
}

/* As in AppKit: the delegate is asked to update the menu (once), hears that it opens, then that it closed */
static void test_menu_delegate_hears_a_context_menu_open_and_close(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSWindow *window = show_window(content);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    [menu addItemWithTitle:@"Item" action:@selector(terminate:) keyEquivalent:@""];
    MTMenuDelegate *delegate = [[MTMenuDelegate alloc] init];
    menu.delegate = delegate;
    __block NSArray<NSString *> *whileOpen = nil;
    later(150, ^{
        whileOpen = [delegate.log copy];
        close_context_menu(content);
    });
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:content];
    pump(5);
    [window close];
    pump(5);
    ASSERT_TRUE(same_strings(whileOpen, (@[ @"update", @"open" ])));
    ASSERT_TRUE(same_strings(delegate.log, (@[ @"update", @"open", @"close" ])));
}

/* The user's choice of the first item of a menu which is open: a click on it, or on Windows the keys */
#ifdef _WIN32
static void choose_first_item(HWND hwnd) {
    PostMessageW(hwnd, WM_KEYDOWN, VK_DOWN, 1);
    PostMessageW(hwnd, WM_KEYDOWN, VK_RETURN, 1);
}
#else
static BOOL choose_item(GtkWidget *menu, const char *title) {
    GtkWidget *entry = menu ? _cr_gtk_test_menu_entry(_cr_gtk_test_menu_main_page(menu), title) : NULL;
    if (!entry) return NO;
#if CR_GTK == 3
    gtk_menu_shell_activate_item(GTK_MENU_SHELL(menu), entry, TRUE);
#else
    g_signal_emit_by_name(entry, "clicked");
#endif
    return YES;
}
#endif

/* As in AppKit: the delegate hears that the menu closed before the action of the chosen item is sent */
static void test_context_menu_closes_before_the_action(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSWindow *window = show_window(content);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    MTMenuDelegate *delegate = [[MTMenuDelegate alloc] init];
    [menu addItemWithTitle:@"Item" action:@selector(chosen:) keyEquivalent:@""].target = delegate;
    menu.delegate = delegate;
    for (int time = 0; time < 2; time++) { /* the same when it is opened again */
        [delegate.log removeAllObjects];
        later(150, ^{
#ifdef _WIN32
            choose_first_item(_cr_win32_window_hwnd(window));
#else
            choose_item(_cr_gtk_test_find([content _gtkWidget], _CR_TEST_CONTEXT_MENU), "Item");
            close_context_menu(content); /* (if there was no such item) */
#endif
        });
        [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:content];
        NSArray<NSString *> *returned = [delegate.log copy];
        pump(5);
        ASSERT_TRUE(same_strings(returned, (@[ @"update", @"open", @"close", @"action" ])));
        ASSERT_TRUE(same_strings(delegate.log, returned));
    }
    [window close];
    pump(5);
}

#ifndef _WIN32
/* One delegate for several menus: what each of them does, with its title */
@interface MTSubmenuDelegate : NSObject <NSMenuDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@end

@implementation MTSubmenuDelegate
- (instancetype)init {
    self = [super init];
    if (self) _log = [NSMutableArray array];
    return self;
}
- (void)menuWillOpen:(NSMenu *)menu { [_log addObject:[@"open " stringByAppendingString:menu.title]]; }
- (void)menuDidClose:(NSMenu *)menu { [_log addObject:[@"close " stringByAppendingString:menu.title]]; }
- (void)chosen:(id)sender { (void)sender; [_log addObject:@"action"]; }
@end

/* The entry of a page of the menu which is open on the view; the submenu page it opens */
static GtkWidget *submenu_page(GtkWidget *menu, GtkWidget *page, const char *title) {
    GtkWidget *entry = page ? _cr_gtk_test_menu_entry(page, title) : NULL;
    return entry ? _cr_gtk_test_menu_submenu_page(menu, entry) : NULL;
}

/* The pointer goes to an entry with a submenu, which opens (GTK 3: after a moment), or the entry is clicked */
static void open_submenu_entry(GtkWidget *page, const char *title) {
    GtkWidget *entry = page ? _cr_gtk_test_menu_entry(page, title) : NULL;
    if (!entry) return;
#if CR_GTK == 3
    gtk_menu_shell_select_item(GTK_MENU_SHELL(page), entry);
#else
    g_signal_emit_by_name(entry, "clicked");
#endif
}

/* As in AppKit: the delegate of a submenu of a context menu hears that it opens and that it closed, also when only the
   submenu closes; all of them have closed before the action of the chosen item is sent */
static void test_submenus_of_a_context_menu_tell_their_delegates(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSWindow *window = show_window(content);
    MTSubmenuDelegate *delegate = [[MTSubmenuDelegate alloc] init];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    [menu addItemWithTitle:@"Plain" action:@selector(terminate:) keyEquivalent:@""];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *outer = add_submenu(menu, @"Outer_1", @[ @"Leaf" ]);
    NSMenuItem *inner = add_submenu(outer.submenu, @"Inner", @[]);
    [inner.submenu addItemWithTitle:@"Item" action:@selector(chosen:) keyEquivalent:@""].target = delegate;
    menu.delegate = outer.submenu.delegate = inner.submenu.delegate = delegate;
    __block GtkWidget *shown = NULL, *outerPage = NULL;
    __block NSArray<NSString *> *left = nil, *whileOpen = nil;
    later(150, ^{
        shown = _cr_gtk_test_find([content _gtkWidget], _CR_TEST_CONTEXT_MENU);
        GtkWidget *page = shown ? _cr_gtk_test_menu_main_page(shown) : NULL;
        outerPage = submenu_page(shown, page, "Outer");
        open_submenu_entry(page, "Outer");
        later(500, ^{
            /* back to the context menu */
#if CR_GTK == 3
            open_submenu_entry(page, "Plain");
#else
            open_submenu_entry(outerPage, "Outer"); /* the title of the page */
#endif
            left = [delegate.log copy];
            [delegate.log removeAllObjects];
            open_submenu_entry(page, "Outer");
            later(500, ^{
                GtkWidget *innerPage = submenu_page(shown, outerPage, "Inner");
                open_submenu_entry(outerPage, "Inner");
                later(500, ^{
                    whileOpen = [delegate.log copy];
                    GtkWidget *entry = innerPage ? _cr_gtk_test_menu_entry(innerPage, "Item") : NULL;
#if CR_GTK == 3
                    if (entry) gtk_menu_shell_activate_item(GTK_MENU_SHELL(innerPage), entry, TRUE);
#else
                    if (entry) g_signal_emit_by_name(entry, "clicked");
#endif
                    close_context_menu(content); /* (if there was no such item) */
                });
            });
        });
    });
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:content];
    pump(5);
    [window close];
    pump(5);
    ASSERT_TRUE(same_strings(left, (@[ @"open Context", @"open Outer_1", @"close Outer_1" ])));
    ASSERT_TRUE(same_strings(whileOpen, (@[ @"open Outer_1", @"open Inner" ])));
    ASSERT_TRUE(same_strings(delegate.log, (@[ @"open Outer_1", @"open Inner", @"close Inner", @"close Outer_1",
                                               @"close Context", @"action" ])));
}

@interface MTMenuTarget : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *chosen;
@end

@implementation MTMenuTarget
- (instancetype)init {
    self = [super init];
    if (self) _chosen = [NSMutableArray array];
    return self;
}
- (void)choose:(NSMenuItem *)sender {
    [_chosen addObject:sender.title];
}
@end

static NSMenuItem *add_item(NSMenu *menu, NSString *title, MTMenuTarget *target, BOOL enabled) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(choose:) keyEquivalent:@""];
    item.target = target;
    item.enabled = enabled;
    return item;
}

/* The items of a context menu look as they are in a window with a menu bar whose items have other states: disabled,
   enabled, checked. The chosen item is the one of the context menu. */
static void test_context_menu_states_are_not_those_of_the_bar(void) {
    [NSApplication sharedApplication];
    MTMenuTarget *target = [[MTMenuTarget alloc] init];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[]);
    add_item(file.submenu, @"Bar 1", target, YES);
    add_item(file.submenu, @"Bar 2", target, NO);
    add_item(file.submenu, @"Bar 3", target, YES).state = NSControlStateValueOn;
    NSApp.mainMenu = main;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSWindow *window = show_window(content);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    add_item(menu, @"Disabled", target, NO);
    NSMenuItem *checkedItem = add_item(menu, @"Checked", target, YES);
    checkedItem.state = NSControlStateValueOn;
    checkedItem.keyEquivalent = @"k";
    checkedItem.keyEquivalentModifierMask = NSEventModifierFlagControl;
    add_item(menu, @"Plain", target, YES);
    __block BOOL found = NO, disabledLooksDisabled = NO, checkedEnabled = NO, plainEnabled = NO;
    __block BOOL checkShown = YES, plainUnchecked = YES, accelShown = YES;
    later(150, ^{
        GtkWidget *shown = _cr_gtk_test_find([content _gtkWidget], _CR_TEST_CONTEXT_MENU);
        GtkWidget *page = shown ? _cr_gtk_test_menu_main_page(shown) : NULL;
        GtkWidget *disabled = _cr_gtk_test_menu_entry(page, "Disabled");
        GtkWidget *checked = _cr_gtk_test_menu_entry(page, "Checked");
        GtkWidget *plain = _cr_gtk_test_menu_entry(page, "Plain");
        found = disabled && checked && plain;
        if (found) {
            disabledLooksDisabled = !gtk_widget_get_sensitive(disabled);
            checkedEnabled = gtk_widget_get_sensitive(checked);
            plainEnabled = gtk_widget_get_sensitive(plain);
#if CR_GTK == 3
            checkShown = GTK_IS_CHECK_MENU_ITEM(checked) && gtk_check_menu_item_get_active(GTK_CHECK_MENU_ITEM(checked));
            plainUnchecked = !GTK_IS_CHECK_MENU_ITEM(plain) || !gtk_check_menu_item_get_active(GTK_CHECK_MENU_ITEM(plain));
            guint key = 0;
            GdkModifierType mods = 0;
            GtkWidget *label = gtk_bin_get_child(GTK_BIN(checked));
            if (GTK_IS_ACCEL_LABEL(label)) gtk_accel_label_get_accel(GTK_ACCEL_LABEL(label), &key, &mods);
            accelShown = key == GDK_KEY_k && mods == GDK_CONTROL_MASK;
#else
            gboolean active = FALSE, plainActive = FALSE;
            char *accel = NULL;
            g_object_get(checked, "active", &active, "accel", &accel, NULL);
            g_object_get(plain, "active", &plainActive, NULL);
            checkShown = active;
            plainUnchecked = !plainActive;
            accelShown = accel && accel[0];
            g_free(accel);
#endif
            _cr_gtk_test_menu_activate(shown, "crmenu.item1");
        }
        close_context_menu(content);
    });
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:content];
    pump(5);
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    ASSERT_TRUE(found);
    ASSERT_TRUE(disabledLooksDisabled);
    ASSERT_TRUE(checkedEnabled);
    ASSERT_TRUE(plainEnabled);
    ASSERT_TRUE(checkShown);
    ASSERT_TRUE(plainUnchecked);
    ASSERT_TRUE(accelShown);
    ASSERT_TRUE(same_strings(target.chosen, @[ @"Checked" ]));
}
#endif

#if !defined(_WIN32) && CR_GTK == 4
static GtkWidget *popover_menu_in(GtkWidget *w) {
    if (GTK_IS_POPOVER_MENU(w)) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = popover_menu_in(c);
        if (found) return found;
    }
    return NULL;
}
#endif

/* The menus of the bar: the delegate hears that one opens and closes */
static void test_menu_delegate_hears_a_bar_menu_open_and_close(void) {
    [NSApplication sharedApplication];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[ @"Open" ]);
    add_submenu(main, @"Edit", @[ @"Copy" ]);
    MTMenuDelegate *delegate = [[MTMenuDelegate alloc] init];
    file.submenu.delegate = delegate;
    NSApp.mainMenu = main;
    NSWindow *window = show_window(nil);
    pump(10);
    [delegate.log removeAllObjects];
    BOOL opened = NO;
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    HMENU bar = GetMenu(hwnd);
    HMENU sub = bar ? GetSubMenu(bar, 0) : NULL;
    if (sub) {
        SendMessageW(hwnd, WM_INITMENUPOPUP, (WPARAM)sub, 0);
        SendMessageW(hwnd, WM_UNINITMENUPOPUP, (WPARAM)sub, 0);
        opened = YES;
    }
#else
    GtkWidget *bar = bar_of(window);
#if CR_GTK == 3
    GtkWidget *item = bar ? _cr_gtk_first_child(bar) : NULL;
    if (item) {
        _cr_gtk_test_open_bar_item(item);
        pump(5);
        gtk_menu_shell_deselect(GTK_MENU_SHELL(bar));
        gtk_menu_shell_cancel(GTK_MENU_SHELL(bar)); /* (no grab of the bar is left to the next tests) */
        pump(5);
        opened = YES;
    }
#else
    GtkWidget *item = bar ? gtk_widget_get_first_child(bar) : NULL;
    GtkWidget *popover = item ? popover_menu_in(item) : NULL;
    if (popover) {
        gtk_popover_popup(GTK_POPOVER(popover));
        pump(5);
        gtk_popover_popdown(GTK_POPOVER(popover));
        pump(5);
        opened = YES;
    }
#endif
#endif
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    ASSERT_TRUE(opened);
    ASSERT_TRUE([delegate.log containsObject:@"open"]);
    ASSERT_TRUE([delegate.log containsObject:@"close"]);
    ASSERT_TRUE([delegate.log indexOfObject:@"open"] < [delegate.log indexOfObject:@"close"]);
}

/* A menu of the bar, too, is closed before the action of the chosen item */
static void test_bar_menu_closes_before_the_action(void) {
    [NSApplication sharedApplication];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[]);
    MTMenuDelegate *delegate = [[MTMenuDelegate alloc] init];
    [file.submenu addItemWithTitle:@"Item" action:@selector(chosen:) keyEquivalent:@""].target = delegate;
    file.submenu.delegate = delegate;
    NSApp.mainMenu = main;
    NSWindow *window = show_window(nil);
    pump(10);
    [delegate.log removeAllObjects];
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(window);
    later(150, ^{
        PostMessageW(hwnd, WM_KEYDOWN, VK_DOWN, 1); /* opens the menu */
        choose_first_item(hwnd);
        later(500, ^{ EndMenu(); }); /* (not left open if the item was not chosen) */
    });
    SendMessageW(hwnd, WM_SYSCOMMAND, SC_KEYMENU, 0);
#else
    GtkWidget *bar = bar_of(window);
    GtkWidget *item = bar ? _cr_gtk_first_child(bar) : NULL;
#if CR_GTK == 3
    if (item) {
        _cr_gtk_test_open_bar_item(item);
        pump(5);
        choose_item(gtk_menu_item_get_submenu(GTK_MENU_ITEM(item)), "Item");
        gtk_menu_shell_cancel(GTK_MENU_SHELL(bar)); /* (no grab of the bar is left to the next tests) */
    }
    pump(5);
#else
    GtkWidget *popover = item ? popover_menu_in(item) : NULL;
    if (popover) {
        gtk_popover_popup(GTK_POPOVER(popover));
        pump(5);
        choose_item(popover, "Item");
    }
#endif
#endif
    pump(10);
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    [delegate.log removeObject:@"update"];
    ASSERT_TRUE(same_strings(delegate.log, (@[ @"open", @"close", @"action" ])));
}

#ifndef _WIN32
/* The delegate of two menus of the bar: it fills the list anew from the names, and hides or shows the item of the
   other menu */
@interface MTListDelegate : NSObject <NSMenuDelegate>
@property (nonatomic, strong) MTMenuTarget *target;
@property (nonatomic, copy) NSArray<NSString *> *names;
@property (nonatomic, strong) NSMenu *list;
@property (nonatomic, strong) NSMenuItem *optional;
@property (nonatomic) BOOL offered;
@property (nonatomic) int asked;
@end

@implementation MTListDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu {
    _asked++;
    if (menu != _list) {
        _optional.hidden = !_offered;
        return;
    }
    [menu removeAllItems];
    for (NSString *name in _names) add_item(menu, name, _target, YES);
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *more = add_submenu(menu, @"More", @[]);
    for (NSString *name in _names) add_item(more.submenu, [@"More " stringByAppendingString:name], _target, YES);
    NSMenuItem *deep = add_submenu(more.submenu, @"Deep", @[]);
    for (NSString *name in _names) add_item(deep.submenu, [@"Deep " stringByAppendingString:name], _target, YES);
}
@end

/* Opens the menu of an item of the bar without a press, as the keyboard does, and closes it */
static GtkWidget *open_bar_menu(GtkWidget *bar, int index) {
    GtkWidget *item = _cr_gtk_first_child(bar);
    while (item && index-- > 0) item = _cr_gtk_next_sibling(item);
    if (!item) return NULL;
#if CR_GTK == 3
    _cr_gtk_test_open_bar_item(item);
#else
    item = popover_menu_in(item);
    if (item) gtk_popover_popup(GTK_POPOVER(item));
#endif
    pump(5);
    return item;
}

static BOOL bar_menu_is_open(GtkWidget *bar, GtkWidget *opened) {
#if CR_GTK == 3
    return gtk_menu_shell_get_selected_item(GTK_MENU_SHELL(bar)) == opened;
#else
    (void)bar;
    return gtk_widget_get_mapped(opened);
#endif
}

static void close_bar_menu(GtkWidget *bar, GtkWidget *opened) {
#if CR_GTK == 3
    (void)opened;
    gtk_menu_shell_deselect(GTK_MENU_SHELL(bar));
    gtk_menu_shell_cancel(GTK_MENU_SHELL(bar));
#else
    (void)bar;
    gtk_popover_popdown(GTK_POPOVER(opened));
#endif
    pump(5);
}

/* The item with exactly this title in the menus of the bar, as the toolkit shows it, or NULL */
static GtkWidget *bar_entry(GtkWidget *w, const char *title) {
#if CR_GTK == 3
    if (GTK_IS_MENU_ITEM(w)) {
        if (g_strcmp0(gtk_menu_item_get_label(GTK_MENU_ITEM(w)), title) == 0) return w;
        GtkWidget *sub = gtk_menu_item_get_submenu(GTK_MENU_ITEM(w));
        GtkWidget *found = sub ? bar_entry(sub, title) : NULL;
        if (found) return found;
    }
#else
    if (g_strcmp0(G_OBJECT_TYPE_NAME(w), "GtkModelButton") == 0) {
        char *text = NULL;
        g_object_get(w, "text", &text, NULL);
        BOOL same = g_strcmp0(text, title) == 0;
        g_free(text);
        if (same) return w;
    }
#endif
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *found = bar_entry(c, title);
        if (found) return found;
    }
    return NULL;
}

static void choose_bar_entry(GtkWidget *entry) {
    if (!entry) return;
#if CR_GTK == 3
    gtk_menu_item_activate(GTK_MENU_ITEM(entry));
#else
    g_signal_emit_by_name(entry, "clicked"); /* (closes the menu too) */
#endif
}

/* As in AppKit, a menu of the bar shows the items its delegate gave it when it opens: added, removed, hidden and shown
   ones. The menu stays open, the bar is not built again and the delegate is not asked without end. */
static void test_bar_menu_shows_the_items_of_its_delegate_when_it_opens(void) {
    [NSApplication sharedApplication];
    MTListDelegate *delegate = [[MTListDelegate alloc] init];
    delegate.target = [[MTMenuTarget alloc] init];
    delegate.names = @[ @"One" ];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *view = add_submenu(main, @"View", @[ @"Zoom" ]);
    delegate.list = add_submenu(view.submenu, @"List", @[]).submenu;
    delegate.list.delegate = delegate;
    NSMenuItem *windowItem = add_submenu(main, @"Window", @[ @"Front" ]);
    delegate.optional = add_item(windowItem.submenu, @"Optional", delegate.target, YES);
    add_item(windowItem.submenu, @"Last", delegate.target, YES);
    windowItem.submenu.delegate = delegate;
    NSApp.mainMenu = main;
    NSWindow *window = show_window(nil);
    pump(20);
    GtkWidget *bar = bar_of(window);
    BOOL built = bar && bar_entry(bar, "One") && !bar_entry(bar, "Two") && !bar_entry(bar, "Optional");
    BOOL added = NO, addedStaysOpen = NO, kept = NO, removed = NO, shown = NO, hidden = NO, idle = NO, barKept = NO;
    if (built) {
        delegate.names = @[ @"One", @"Two" ];
        GtkWidget *opened = open_bar_menu(bar, 0);
        added = bar_entry(bar, "One") && bar_entry(bar, "Two") && bar_entry(bar, "More Two");
        int asked = delegate.asked;
        pump(20);
        idle = delegate.asked == asked;
        addedStaysOpen = opened && bar_menu_is_open(bar, opened);
        choose_bar_entry(bar_entry(bar, "Two"));
        choose_bar_entry(bar_entry(bar, "Deep Two"));
        close_bar_menu(bar, opened);

        /* filled anew with the same: the items on the screen stay */
        GtkWidget *two = bar_entry(bar, "Two");
        close_bar_menu(bar, open_bar_menu(bar, 0));
        kept = two && bar_entry(bar, "Two") == two;
        choose_bar_entry(bar_entry(bar, "One"));

        delegate.names = @[ @"Two" ];
        delegate.offered = YES;
        opened = open_bar_menu(bar, 1);
        shown = bar_entry(bar, "Optional") && bar_entry(bar, "Last") && bar_menu_is_open(bar, opened);
        choose_bar_entry(bar_entry(bar, "Optional"));
        close_bar_menu(bar, opened);
        removed = !bar_entry(bar, "One") && !bar_entry(bar, "More One") && !bar_entry(bar, "Deep One") && bar_entry(bar, "Two");
        delegate.offered = NO;
        close_bar_menu(bar, open_bar_menu(bar, 1));
        hidden = !bar_entry(bar, "Optional") && bar_entry(bar, "Last");
        pump(20);
        barKept = bar_of(window) == bar;
    }
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    ASSERT_TRUE(built);
    ASSERT_TRUE(added);
    ASSERT_TRUE(idle);
    ASSERT_TRUE(addedStaysOpen);
    ASSERT_TRUE(kept);
    ASSERT_TRUE(shown);
    ASSERT_TRUE(removed);
    ASSERT_TRUE(hidden);
    ASSERT_TRUE(barKept);
    ASSERT_TRUE(same_strings(delegate.target.chosen, (@[ @"Two", @"Deep Two", @"One", @"Optional" ])));
}

/* The submenu of the entry with this title in a menu of the bar, once it is opened as the pointer does it */
static GtkWidget *open_bar_submenu(GtkWidget *bar, const char *title) {
    GtkWidget *entry = bar_entry(bar, title);
    if (!entry) return NULL;
#if CR_GTK == 3
    GtkWidget *page = gtk_menu_item_get_submenu(GTK_MENU_ITEM(entry));
    gtk_menu_shell_select_item(GTK_MENU_SHELL(gtk_widget_get_parent(entry)), entry);
#else
    GtkWidget *page = popover_menu_in(entry); /* (a popover in the one of the menu, not a page as in a context menu) */
    g_signal_emit_by_name(entry, "clicked");
#endif
    pump(200); /* (GTK 3 opens it after a moment) */
    return page;
}

/* As in AppKit: the delegates of the submenus of a menu of the bar hear that they open and close, like those of a context
   menu; also when the menu was filled anew, and each time it opens */
static void test_submenus_of_a_bar_menu_tell_their_delegates(void) {
    [NSApplication sharedApplication];
    MTSubmenuDelegate *delegate = [[MTSubmenuDelegate alloc] init];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[ @"Plain" ]);
    NSMenuItem *outer = add_submenu(file.submenu, @"Outer", @[ @"Leaf" ]);
    NSMenuItem *inner = add_submenu(outer.submenu, @"Inner", @[]);
    [inner.submenu addItemWithTitle:@"Item" action:@selector(chosen:) keyEquivalent:@""].target = delegate;
    file.submenu.delegate = outer.submenu.delegate = inner.submenu.delegate = delegate;
    add_submenu(main, @"Edit", @[ @"Copy" ]);
    NSApp.mainMenu = main;
    NSWindow *window = show_window(nil);
    pump(20);
    GtkWidget *bar = bar_of(window);
    NSArray<NSString *> *closed = nil, *left = nil, *chosen = nil, *refilled = nil;
    [delegate.log removeAllObjects];
    if (bar) {
        /* the whole menu is closed with a submenu open */
        GtkWidget *opened = open_bar_menu(bar, 0);
        open_bar_submenu(bar, "Outer");
        close_bar_menu(bar, opened);
        pump(100);
        closed = [delegate.log copy];
        [delegate.log removeAllObjects];

        /* only the submenu is left */
        opened = open_bar_menu(bar, 0);
        GtkWidget *page = open_bar_submenu(bar, "Outer");
#if CR_GTK == 3
        (void)page;
        open_bar_submenu(bar, "Plain");
#else
        /* (as GTK does it when the pointer goes to another item; gtk_popover_popdown closes the menu around it too) */
        if (page) gtk_widget_set_visible(page, FALSE);
        pump(200);
#endif
        left = [delegate.log copy];
        [delegate.log removeAllObjects];

        /* an item of the inner submenu is chosen */
        open_bar_submenu(bar, "Outer");
        GtkWidget *last = open_bar_submenu(bar, "Inner");
        GtkWidget *item = last ? _cr_gtk_test_menu_entry(last, "Item") : NULL;
#if CR_GTK == 3
        if (item) gtk_menu_shell_activate_item(GTK_MENU_SHELL(last), item, TRUE);
#else
        if (item) g_signal_emit_by_name(item, "clicked");
#endif
        pump(20);
        close_bar_menu(bar, opened);
        pump(100);
        chosen = [delegate.log copy];
        [delegate.log removeAllObjects];

        /* the submenu is another one now */
        [file.submenu removeAllItems];
        [file.submenu addItemWithTitle:@"First" action:@selector(terminate:) keyEquivalent:@""];
        [file.submenu addItemWithTitle:@"Second" action:@selector(terminate:) keyEquivalent:@""];
        NSMenuItem *other = add_submenu(file.submenu, @"Other", @[ @"Leaf" ]);
        other.submenu.delegate = delegate;
        pump(20);
        bar = bar_of(window);
        opened = bar ? open_bar_menu(bar, 0) : NULL;
        if (opened) open_bar_submenu(bar, "Other");
        if (opened) close_bar_menu(bar, opened);
        pump(100);
        refilled = [delegate.log copy];
    }
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    fprintf(stderr, "    closed: %s\n    left: %s\n    chosen: %s\n    refilled: %s\n",
            [closed componentsJoinedByString:@", "].UTF8String, [left componentsJoinedByString:@", "].UTF8String,
            [chosen componentsJoinedByString:@", "].UTF8String, [refilled componentsJoinedByString:@", "].UTF8String);
    ASSERT_TRUE(same_strings(closed, (@[ @"open File", @"open Outer", @"close Outer", @"close File" ])));
    ASSERT_TRUE(same_strings(left, (@[ @"open File", @"open Outer", @"close Outer" ])));
    ASSERT_TRUE(same_strings(chosen, (@[ @"open Outer", @"open Inner", @"close Inner", @"close Outer", @"close File",
                                         @"action" ])));
    ASSERT_TRUE(same_strings(refilled, (@[ @"open File", @"open Other", @"close Other", @"close File" ])));
}
#endif

#if !defined(_WIN32) && CR_GTK == 4
/* A disabled item with a submenu cannot be used, as in AppKit; an enabled one opens its submenu and does nothing else.
   In a menu of the bar the state is the one the item has when the menu opens; the items of the bar itself open their
   menus whatever their state is. */
static void test_disabled_item_with_a_submenu_is_insensitive(void) {
    [NSApplication sharedApplication];
    MTMenuTarget *target = [[MTMenuTarget alloc] init];
    NSMenu *previous = NSApp.mainMenu;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *file = add_submenu(main, @"File", @[ @"Open" ]);
    file.enabled = NO;
    NSMenuItem *recent = add_submenu(file.submenu, @"Recent", @[ @"Song" ]);
    recent.enabled = NO;
    NSApp.mainMenu = main;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSWindow *window = show_window(content);

    GtkWidget *bar = bar_of(window);
    GtkWidget *opened = bar ? open_bar_menu(bar, 0) : NULL;
    BOOL barOpens = opened && bar_menu_is_open(bar, opened) && gtk_widget_is_sensitive(gtk_widget_get_first_child(bar));
    GtkWidget *entry = opened ? bar_entry(bar, "Recent") : NULL;
    BOOL barDisabled = entry && !gtk_widget_get_sensitive(entry);
    if (opened) close_bar_menu(bar, opened);
    recent.enabled = YES;
    opened = bar ? open_bar_menu(bar, 0) : NULL;
    BOOL barEnabled = entry && bar_entry(bar, "Recent") == entry && gtk_widget_get_sensitive(entry);
    if (opened) close_bar_menu(bar, opened);

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    add_submenu(menu, @"Grey", @[ @"Never" ]).enabled = NO;
    NSMenuItem *usable = add_submenu(menu, @"Usable", @[]);
    add_item(usable.submenu, @"Inner", target, YES);
    __block BOOL greyDisabled = NO, usableEnabled = NO, submenuOpens = NO, staysOpen = NO;
    later(150, ^{
        GtkWidget *shown = _cr_gtk_test_find([content _gtkWidget], _CR_TEST_CONTEXT_MENU);
        GtkWidget *page = shown ? _cr_gtk_test_menu_main_page(shown) : NULL;
        GtkWidget *grey = _cr_gtk_test_menu_entry(page, "Grey");
        GtkWidget *button = _cr_gtk_test_menu_entry(page, "Usable");
        greyDisabled = grey && !gtk_widget_get_sensitive(grey);
        usableEnabled = button && gtk_widget_get_sensitive(button);
        if (button) {
            g_signal_emit_by_name(button, "clicked");
            GtkWidget *visible = gtk_stack_get_visible_child(GTK_STACK(_cr_gtk_test_menu_stack(shown)));
            submenuOpens = visible && visible == _cr_gtk_test_menu_submenu_page(shown, button);
            staysOpen = gtk_widget_get_mapped(shown);
            choose_bar_entry(_cr_gtk_test_menu_entry(visible, "Inner"));
        }
        close_context_menu(content);
    });
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:content];
    pump(5);
    NSApp.mainMenu = previous;
    [window close];
    pump(5);
    ASSERT_TRUE(barOpens);
    ASSERT_TRUE(barDisabled);
    ASSERT_TRUE(barEnabled);
    ASSERT_TRUE(greyDisabled);
    ASSERT_TRUE(usableEnabled);
    ASSERT_TRUE(submenuOpens);
    ASSERT_TRUE(staysOpen);
    ASSERT_TRUE(same_strings(target.chosen, @[ @"Inner" ]));
}
#endif

/* --- Toolbar --- */

@interface NSToolbarItem (MTTest)
- (NSView *)_shownView;
@end

@interface MTValidator : NSObject <NSToolbarItemValidation>
@property (nonatomic) BOOL allow;
@property (nonatomic) int asked;
@end

@implementation MTValidator
- (void)act:(id)sender {
    (void)sender;
}
- (BOOL)validateToolbarItem:(NSToolbarItem *)item {
    (void)item;
    _asked++;
    return _allow;
}
@end

@interface MTToolbarDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic) int made;
@property (nonatomic, strong) MTValidator *validator;
@end

@implementation MTToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"a", @"b", @"c" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"a", @"b", @"c", @"d" ];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    _made++;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = [identifier uppercaseString];
    if ([identifier isEqualToString:@"a"]) {
        item.target = _validator; /* asks validateToolbarItem: */
        item.action = @selector(act:);
    } else if ([identifier isEqualToString:@"c"]) {
        item.action = @selector(nobodyDoesThis:); /* nobody in the responder chain: disabled */
    } else {
        item.target = self;
        item.action = @selector(act:);
    }
    return item;
}
- (void)act:(id)sender {
    (void)sender;
}
@end

static NSArray<NSString *> *identifiers(NSToolbar *toolbar) {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (NSToolbarItem *item in toolbar.items) [ids addObject:item.itemIdentifier];
    return ids;
}

static NSToolbarItem *item_named(NSToolbar *toolbar, NSString *ident) {
    for (NSToolbarItem *item in toolbar.items) {
        if ([item.itemIdentifier isEqualToString:ident]) return item;
    }
    return nil;
}

/* --- The context menu of a native control --- */

/* A toolbar with one item, whose view is the control */
@interface MTControlToolbarDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic, strong) NSView *control;
@end

@implementation MTControlToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"control" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = _control;
    return item;
}
@end

/* A view which counts the secondary clicks that come to it */
@interface MTSecondaryClickView : NSView
@property (nonatomic) int clicks;
@property (nonatomic) int releases;
@end

@implementation MTSecondaryClickView
- (void)rightMouseDown:(NSEvent *)event {
    (void)event;
    _clicks++;
}
- (void)rightMouseUp:(NSEvent *)event {
    (void)event;
    _releases++;
}
@end

/* A secondary click on the native widget of the control, a third of its width from the left */
static void secondary_click(NSView *control) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_view([control _peer])->hwnd;
    RECT r;
    GetClientRect(hwnd, &r);
    LPARAM at = MAKELPARAM(r.right / 3, r.bottom / 2);
    SendMessageW(hwnd, WM_RBUTTONDOWN, MK_RBUTTON, at);
    SendMessageW(_cr_win32_window_hwnd(control.window), WM_RBUTTONUP, 0, 0);
#else
    GtkWidget *w = [control _gtkWidget];
    double x = _cr_gtk_width(w) / 3, y = _cr_gtk_height(w) / 2;
    _cr_gtk_test_press(w, x, y, GDK_BUTTON_SECONDARY, 1, 0);
    _cr_gtk_test_release(w, x, y, GDK_BUTTON_SECONDARY, 0);
#endif
}

/* What the delegate of the control's menu hears while the control is clicked and the menu is closed again */
static NSArray<NSString *> *menu_log_of_click(NSView *control) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    [menu addItemWithTitle:@"Item" action:@selector(terminate:) keyEquivalent:@""];
    MTMenuDelegate *delegate = [[MTMenuDelegate alloc] init];
    menu.delegate = delegate;
    control.menu = menu;
    later(150, ^{ close_context_menu(control); });
    secondary_click(control);
    pump(100); /* (the timer, if no menu ran it) */
    control.menu = nil;
    return [delegate.log copy];
}

/* As in AppKit: a control shows its menu for a secondary click as any view does, also in a toolbar; the click changes
   nothing in the control. One without a menu hands the click on to the view it is in, but for a text field, which has
   a menu of its own. */
static void test_native_controls_show_their_context_menu(void) {
    NSArray<NSString *> *expected = @[ @"update", @"open", @"close" ];
    MTSecondaryClickView *content = [[MTSecondaryClickView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSSlider *slider = [NSSlider sliderWithValue:80 minValue:0 maxValue:100 target:nil action:NULL];
    slider.frame = NSMakeRect(10, 10, 150, 24);
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(10, 60, 100, 30);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 110, 150, 26)];
    for (NSView *v in @[ slider, button, field ]) [content addSubview:v];
    MTControlToolbarDelegate *delegate = [[MTControlToolbarDelegate alloc] init];
    NSSlider *inToolbar = [NSSlider sliderWithValue:80 minValue:0 maxValue:100 target:nil action:NULL];
    [inToolbar.widthAnchor constraintEqualToConstant:96].active = YES;
    delegate.control = inToolbar;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"mt-control"];
    toolbar.delegate = delegate;
    NSWindow *window = show_window(content);
    window.toolbar = toolbar;
    pump(20);

    NSArray<NSString *> *ofToolbar = menu_log_of_click(inToolbar);
    NSArray<NSString *> *ofSlider = menu_log_of_click(slider);
    NSArray<NSString *> *ofButton = menu_log_of_click(button);
    NSArray<NSString *> *ofField = menu_log_of_click(field);
    int clicksWithMenus = content.clicks, releasesWithMenus = content.releases;
#if defined(_WIN32) || CR_GTK == 3 /* (GTK 4: the test's press is for the control alone, it does not go on) */
    secondary_click(slider);
    secondary_click(button);
#endif
    int clicksWithout = content.clicks, releasesWithout = content.releases - releasesWithMenus;
    double value = slider.doubleValue, toolbarValue = inToolbar.doubleValue;
    [window close];
    pump(5);
    ASSERT_TRUE(same_strings(ofToolbar, expected));
    ASSERT_TRUE(same_strings(ofSlider, expected));
    ASSERT_TRUE(same_strings(ofButton, expected));
    ASSERT_TRUE(same_strings(ofField, expected));
    ASSERT_EQ(clicksWithMenus, 0);
#if defined(_WIN32) || CR_GTK == 3
    ASSERT_EQ(clicksWithout, 2);
    ASSERT_EQ(releasesWithout, 2);
#else
    (void)clicksWithout;
    (void)releasesWithout;
#endif
    ASSERT_DOUBLE_EQ(value, 80, 1e-9);
    ASSERT_DOUBLE_EQ(toolbarValue, 80, 1e-9);
}

#if !defined(_WIN32) && CR_GTK == 4
/* A real secondary click at a place of the control's widget (a fraction of its width), which goes through all the
   widgets around it as the user's does: the X server is asked for it (xdotool) */
static BOOL real_secondary_click(NSView *control, double fraction) {
    unsigned long (*xid)(GdkSurface *) = (unsigned long (*)(GdkSurface *))dlsym(RTLD_DEFAULT, "gdk_x11_surface_get_xid");
    GtkWidget *w = [control _gtkWidget];
    GtkNative *native = gtk_widget_get_native(w);
    graphene_point_t in = GRAPHENE_POINT_INIT((float)(gtk_widget_get_width(w) * fraction), gtk_widget_get_height(w) / 2.0f);
    graphene_point_t out;
    double dx = 0, dy = 0;
    if (!xid || !gtk_widget_compute_point(w, GTK_WIDGET(native), &in, &out)) return NO;
    gtk_native_get_surface_transform(native, &dx, &dy);
    char command[160];
    snprintf(command, sizeof(command), "xdotool mousemove --window %lu %d %d", xid(gtk_native_get_surface(native)),
             (int)(out.x + dx), (int)(out.y + dy));
    if (system(command) != 0) return NO;
    pump(30);
    if (system("xdotool click 3") != 0) return NO;
    pump(60);
    return YES;
}

/* A slider and a button without a menu leave a secondary click to the view they are in, wherever it hits them, and do
   nothing themselves; with a menu they show it */
static void test_real_secondary_click_on_a_control_without_a_menu_reaches_the_view_around_it(void) {
    [NSApplication sharedApplication];
    if (strcmp(G_OBJECT_TYPE_NAME(gdk_display_get_default()), "GdkX11Display") != 0 ||
        system("command -v xdotool >/dev/null") != 0) {
        SKIP_TEST("needs an X11 display and xdotool");
    }
    MTSecondaryClickView *content = [[MTSecondaryClickView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:NULL];
    slider.frame = NSMakeRect(60, 60, 200, 24);
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(60, 110, 100, 30);
    NSImageView *picture = [[NSImageView alloc] initWithFrame:NSMakeRect(200, 110, 60, 60)];
    [content addSubview:slider];
    [content addSubview:button];
    [content addSubview:picture];
    NSWindow *window = show_window(content);
    BOOL sent = real_secondary_click(picture, 0.5);
    int ofPicture = content.clicks, picturesReleases = content.releases;
    content.clicks = content.releases = 0;
    sent = real_secondary_click(button, 0.5) && sent;
    int ofButton = content.clicks;
    sent = real_secondary_click(slider, 0.2) && sent; /* the trough */
    int ofTrough = content.clicks - ofButton;
    double afterTrough = slider.doubleValue;
    slider.doubleValue = 50;
    sent = real_secondary_click(slider, 0.5) && sent; /* the knob */
    int ofKnob = content.clicks - ofButton - ofTrough;
    double afterKnob = slider.doubleValue;
    int releases = content.releases; /* (as in AppKit the view hears of the release too) */

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    [menu addItemWithTitle:@"Item" action:@selector(terminate:) keyEquivalent:@""];
    MTMenuDelegate *delegate = [[MTMenuDelegate alloc] init];
    menu.delegate = delegate;
    slider.menu = menu;
    slider.doubleValue = 50;
    int before = content.clicks;
    later(700, ^{ close_context_menu(slider); });
    sent = real_secondary_click(slider, 0.2) && sent;
    pump(400);
    int withMenu = content.clicks - before;
    double afterMenu = slider.doubleValue;
    int releasesWithMenu = content.releases - releases;
    [window close];
    pump(5);
    fprintf(stderr, "    clicks: button %d, trough %d (value %g), knob %d (value %g), with a menu %d (value %g)\n",
            ofButton, ofTrough, afterTrough, ofKnob, afterKnob, withMenu, afterMenu);
    fprintf(stderr, "    picture %d, released %d; releases of the controls %d, with a menu %d\n", ofPicture,
            picturesReleases, releases, releasesWithMenu);
    ASSERT_TRUE(sent);
    ASSERT_EQ(ofPicture, 1);
    ASSERT_EQ(picturesReleases, 1);
    ASSERT_EQ(releases, 3);
    ASSERT_EQ(releasesWithMenu, 0);
    ASSERT_EQ(ofButton, 1);
    ASSERT_EQ(ofTrough, 1);
    ASSERT_DOUBLE_EQ(afterTrough, 50, 1e-9);
    ASSERT_EQ(ofKnob, 1);
    ASSERT_DOUBLE_EQ(afterKnob, 50, 1e-9);
    ASSERT_TRUE(same_strings(delegate.log, @[ @"update", @"open", @"close" ]));
    ASSERT_EQ(withMenu, 0);
    ASSERT_DOUBLE_EQ(afterMenu, 50, 1e-9);
}

/* The menu of a native control has the keys while it is open, and the control's tooltip does not come up over it; the
   tooltip is back afterwards, each time */
static void test_menu_of_a_native_control_has_the_keys_and_no_tooltip_over_it(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSSlider *slider = [NSSlider sliderWithValue:80 minValue:0 maxValue:100 target:nil action:NULL];
    slider.frame = NSMakeRect(10, 10, 150, 24);
    slider.toolTip = @"Tip";
    [content addSubview:slider];
    NSWindow *window = show_window(content);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];
    [menu addItemWithTitle:@"Item" action:@selector(terminate:) keyEquivalent:@""];
    slider.menu = menu;
    GtkWidget *widget = [slider _gtkWidget];
    __block int opened = 0, withKeys = 0, tipsWhileOpen = 0;
    int tipsAfter = 0, textsAfter = 0;
    for (int i = 0; i < 4; i++) {
        later(150, ^{
            GtkWidget *shown = _cr_gtk_test_find(widget, _CR_TEST_CONTEXT_MENU);
            GtkWidget *focus = gtk_root_get_focus(gtk_widget_get_root(widget));
            if (shown) opened++;
            /* (inside the slider the menu has GTK's focus too, but the keys do not come to it) */
            if (shown && gtk_widget_get_parent(shown) != widget && focus && gtk_widget_is_ancestor(focus, shown)) withKeys++;
            if (gtk_widget_get_has_tooltip(widget)) tipsWhileOpen++;
            close_context_menu(slider);
        });
        secondary_click(slider);
        pump(20);
        if (gtk_widget_get_has_tooltip(widget)) tipsAfter++;
        const char *text = gtk_widget_get_tooltip_text(widget);
        if (text && strcmp(text, "Tip") == 0) textsAfter++;
    }
    [window close];
    pump(5);
    ASSERT_EQ(opened, 4);
    ASSERT_EQ(withKeys, 4);
    ASSERT_EQ(tipsWhileOpen, 0);
    ASSERT_EQ(tipsAfter, 4);
    ASSERT_EQ(textsAfter, 4);
}
#endif

/* As in AppKit: the items are made once; -removeItemAtIndex: and -insertItemWithItemIdentifier:atIndex: change what
   the toolbar shows */
static void test_toolbar_items_are_inserted_and_removed(void) {
    MTToolbarDelegate *delegate = [[MTToolbarDelegate alloc] init];
    delegate.validator = [[MTValidator alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"mt-toolbar"];
    toolbar.delegate = delegate;
    toolbar.delegate = delegate; /* (the same delegate again: nothing is made again) */
    NSWindow *window = show_window(nil);
    window.toolbar = toolbar;
    pump(10);
    int madeFirst = delegate.made;
    NSArray<NSString *> *first = identifiers(toolbar);
    BOOL allShown = YES;
    for (NSToolbarItem *item in toolbar.items) allShown = allShown && item.toolbar == toolbar && [item _shownView].window == window;
    window.toolbar = toolbar; /* built again: the same items */
    pump(5);
    int madeRebuilt = delegate.made;
    NSToolbarItem *b = item_named(toolbar, @"b");
    [toolbar removeItemAtIndex:1];
    pump(10);
    NSArray<NSString *> *removed = identifiers(toolbar);
    BOOL bGone = [b _shownView].window == nil && b.toolbar == nil;
    BOOL othersShown = [item_named(toolbar, @"a") _shownView].window == window &&
                       [item_named(toolbar, @"c") _shownView].window == window;
    [toolbar insertItemWithItemIdentifier:@"d" atIndex:0];
    pump(10);
    NSArray<NSString *> *inserted = identifiers(toolbar);
    BOOL dShown = [item_named(toolbar, @"d") _shownView].window == window;
    int madeInserted = delegate.made;
    [toolbar removeItemAtIndex:7]; /* out of range: nothing */
    NSUInteger countAfterBadIndex = toolbar.items.count;
    [window close];
    pump(5);
    ASSERT_EQ(madeFirst, 3);
    ASSERT_TRUE(same_strings(first, (@[ @"a", @"b", @"c" ])));
    ASSERT_TRUE(allShown);
    ASSERT_EQ(madeRebuilt, 3);
    ASSERT_TRUE(same_strings(removed, (@[ @"a", @"c" ])));
    ASSERT_TRUE(bGone);
    ASSERT_TRUE(othersShown);
    ASSERT_TRUE(same_strings(inserted, (@[ @"d", @"a", @"c" ])));
    ASSERT_TRUE(dShown);
    ASSERT_EQ(madeInserted, 4);
    ASSERT_EQ(countAfterBadIndex, 3);
}

/* The window gets no narrower than the items of its toolbar need (AppKit puts what does not fit into a menu, which is
   missing here) */
static void test_a_window_is_no_narrower_than_its_toolbar(void) {
    MTToolbarDelegate *delegate = [[MTToolbarDelegate alloc] init];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"mt-narrow"];
    toolbar.delegate = delegate;
    NSWindow *window = show_window(nil);
    window.toolbar = toolbar;
    pump(10);
    [window setContentSize:NSMakeSize(20, 200)];
    pump(20);
    CGFloat width = window.contentView.frame.size.width, end = 0;
    BOOL squeezed = NO;
    for (NSToolbarItem *item in toolbar.items) {
        NSRect f = [item _shownView].frame;
        if (NSMaxX(f) > end) end = NSMaxX(f);
        int least = 0;
        _crb_view_measure([[item _shownView] _peer], NO, -1, &least, NULL);
        if (f.size.width + 0.5 < least) squeezed = YES;
    }
    [window close];
    pump(5);
    ASSERT_TRUE(end > 60);
    ASSERT_TRUE(end <= width);
    ASSERT_TRUE(!squeezed);
}

/* As in AppKit: the items are validated when the toolbar is shown (and after events): validateToolbarItem: of the
   target, else enabled when someone does the action; the button follows -enabled */
static void test_toolbar_items_are_validated(void) {
    MTToolbarDelegate *delegate = [[MTToolbarDelegate alloc] init];
    MTValidator *validator = [[MTValidator alloc] init];
    delegate.validator = validator;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"mt-validated"];
    toolbar.delegate = delegate;
    NSToolbarItem *plain = [[NSToolbarItem alloc] initWithItemIdentifier:@"x"];
    BOOL enabledByDefault = plain.enabled && plain.autovalidates;
    NSWindow *window = show_window(nil);
    window.toolbar = toolbar;
    pump(20);
    NSToolbarItem *a = item_named(toolbar, @"a"), *b = item_named(toolbar, @"b"), *c = item_named(toolbar, @"c");
    int asked = validator.asked;
    BOOL aShown = a.enabled, bShown = b.enabled, cShown = c.enabled;
    BOOL aButton = [(NSControl *)[a _shownView] isEnabled];
    validator.allow = YES;
    [toolbar validateVisibleItems];
    BOOL aAllowed = a.enabled, aButtonAllowed = [(NSControl *)[a _shownView] isEnabled];
    b.enabled = NO; /* set by the program: the button follows */
    BOOL bButton = [(NSControl *)[b _shownView] isEnabled];
    [window close];
    pump(5);
    ASSERT_TRUE(enabledByDefault);
    ASSERT_TRUE(asked > 0);
    ASSERT_TRUE(!aShown);
    ASSERT_TRUE(!aButton);
    ASSERT_TRUE(bShown);
    ASSERT_TRUE(!cShown);
    ASSERT_TRUE(aAllowed);
    ASSERT_TRUE(aButtonAllowed);
    ASSERT_TRUE(!bButton);
}

/* --- Popup button --- */

@interface MTPopupTarget : NSObject
@property (nonatomic) int actions;
@end

@implementation MTPopupTarget
- (void)chose:(id)sender {
    (void)sender;
    _actions++;
}
@end

/* The user picks the item of the list (the control sends what it sends for a choice) */
static void user_chooses(NSPopUpButton *popup, NSInteger index) {
    _crb_popup_select([popup _peer], index);
#ifdef _WIN32
    [popup _peerSelectionChanged]; /* (CBN_SELCHANGE, which a selection made by a call does not send) */
#endif
    pump(2);
}

/* As in AppKit: a pull-down list shows its title (the first item) whatever was chosen; a choice of another item sends
   the action and is the selected item; -title and -setTitle: are the first item's */
static void test_pull_down_list_keeps_its_title(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 20, 160, 26) pullsDown:YES];
    [content addSubview:popup];
    MTPopupTarget *target = [[MTPopupTarget alloc] init];
    popup.target = target;
    popup.action = @selector(chose:);
    [popup addItemsWithTitles:@[ @"Actions", @"One", @"Two" ]];
    NSWindow *window = show_window(content);
    NSString *title = popup.title;
    NSInteger selectedFirst = popup.indexOfSelectedItem;
    user_chooses(popup, 2);
    int actionsAfterChoice = target.actions;
    NSInteger chosen = popup.indexOfSelectedItem;
    NSString *chosenTitle = popup.titleOfSelectedItem;
    NSInteger shown = _crb_popup_selected([popup _peer]);
    NSString *titleAfterChoice = popup.title;
    user_chooses(popup, 0); /* the title is no choice */
    int actionsAfterTitle = target.actions;
    NSInteger shownAfterTitle = _crb_popup_selected([popup _peer]);
    popup.title = @"Menu";
    NSString *renamed = [popup itemAtIndex:0].title;
    NSString *titleRenamed = popup.title;
    NSInteger countRenamed = popup.numberOfItems;
    [popup selectItemAtIndex:1];
    NSInteger selectedByCode = popup.indexOfSelectedItem;
    NSInteger shownByCode = _crb_popup_selected([popup _peer]);
    int actionsByCode = target.actions;
    [window close];
    pump(5);
    ASSERT_STR_EQ(title.UTF8String, "Actions");
    ASSERT_EQ(selectedFirst, 0);
    ASSERT_EQ(actionsAfterChoice, 1);
    ASSERT_EQ(chosen, 2);
    ASSERT_STR_EQ(chosenTitle.UTF8String, "Two");
    ASSERT_EQ(shown, 0);
    ASSERT_STR_EQ(titleAfterChoice.UTF8String, "Actions");
    ASSERT_EQ(actionsAfterTitle, 1);
    ASSERT_EQ(shownAfterTitle, 0);
    ASSERT_STR_EQ(renamed.UTF8String, "Menu");
    ASSERT_STR_EQ(titleRenamed.UTF8String, "Menu");
    ASSERT_EQ(countRenamed, 3);
    ASSERT_EQ(selectedByCode, 1);
    ASSERT_EQ(shownByCode, 0);
    ASSERT_EQ(actionsByCode, 1);
}

/* As in AppKit: the title of a popup list is the selected item's; -setTitle: selects the item with the title, adding
   one if there is none */
static void test_popup_list_title_is_the_selected_item(void) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 200)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 20, 160, 26) pullsDown:NO];
    [content addSubview:popup];
    [popup addItemsWithTitles:@[ @"A", @"B" ]];
    NSWindow *window = show_window(content);
    NSString *first = popup.title;
    popup.title = @"B";
    NSInteger selectedB = popup.indexOfSelectedItem;
    popup.title = @"C";
    NSInteger count = popup.numberOfItems;
    NSInteger selectedC = popup.indexOfSelectedItem;
    NSString *titleC = popup.title;
    [window close];
    pump(5);
    ASSERT_STR_EQ(first.UTF8String, "A");
    ASSERT_EQ(selectedB, 1);
    ASSERT_EQ(count, 3);
    ASSERT_EQ(selectedC, 2);
    ASSERT_STR_EQ(titleC.UTF8String, "C");
}

/* A copied menu has copies of the items and submenus, and leaves the original as it was */
static void test_menu_copy(void) {
    NSObject *target = [[NSObject alloc] init];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"menu"];
    menu.autoenablesItems = NO;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"one" action:@selector(hash) keyEquivalent:@"k"];
    item.target = target;
    item.tag = 7;
    item.state = NSControlStateValueOn;
    item.representedObject = target;
    item.enabled = NO;
    item.keyEquivalentModifierMask = NSEventModifierFlagOption;
    [menu addItem:item];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *parent = [[NSMenuItem alloc] initWithTitle:@"more" action:NULL keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"sub"];
    [submenu addItem:[[NSMenuItem alloc] initWithTitle:@"inner" action:NULL keyEquivalent:@""]];
    parent.submenu = submenu;
    [menu addItem:parent];

    NSMenuItem *alone = [item copy];
    ASSERT_TRUE(alone != item && alone.menu == nil);

    NSMenu *copy = [menu copy];
    ASSERT_TRUE(copy != menu);
    ASSERT_STR_EQ(copy.title.UTF8String, "menu");
    ASSERT_TRUE(!copy.autoenablesItems);
    ASSERT_EQ(copy.numberOfItems, 3);
    ASSERT_EQ(menu.numberOfItems, 3);
    NSMenuItem *first = [copy itemAtIndex:0];
    ASSERT_TRUE(first != item && first.menu == copy && item.menu == menu);
    ASSERT_STR_EQ(first.title.UTF8String, "one");
    ASSERT_STR_EQ(first.keyEquivalent.UTF8String, "k");
    ASSERT_EQ(first.keyEquivalentModifierMask, NSEventModifierFlagOption);
    ASSERT_TRUE(first.target == target && sel_isEqual(first.action, @selector(hash)) && first.representedObject == target);
    ASSERT_EQ(first.tag, 7);
    ASSERT_EQ(first.state, NSControlStateValueOn);
    ASSERT_TRUE(!first.isEnabled);
    ASSERT_TRUE([copy itemAtIndex:1].isSeparatorItem);
    NSMenu *inner = [copy itemAtIndex:2].submenu;
    ASSERT_TRUE(inner != nil && inner != submenu);
    ASSERT_EQ(inner.numberOfItems, 1);
    first.title = @"changed";
    ASSERT_STR_EQ(item.title.UTF8String, "one");
}

/* The copy of a cell belongs to no control and keeps what the control had; that of a toolbar item is in no toolbar */
static void test_cell_and_toolbar_item_copy(void) {
    NSObject *target = [[NSObject alloc] init];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 90, 20)];
    field.stringValue = @"field";
    NSColor *red = NSColor.redColor;
    field.textColor = red;
    field.placeholderString = @"hint";
    field.target = target;
    field.action = @selector(hash);
    field.enabled = NO;
    NSTextFieldCell *copy = [(NSTextFieldCell *)field.cell copy];
    ASSERT_TRUE(copy != field.cell && copy.controlView == nil);
    ASSERT_STR_EQ(copy.stringValue.UTF8String, "field");
    ASSERT_STR_EQ(copy.placeholderString.UTF8String, "hint");
    ASSERT_TRUE(copy.textColor == red);
    ASSERT_TRUE(copy.target == target && sel_isEqual(copy.action, @selector(hash)) && !copy.isEnabled);
    copy.stringValue = @"other";
    ASSERT_STR_EQ(field.stringValue.UTF8String, "field");

    NSSearchFieldCell *search = [[NSSearchFieldCell alloc] initTextCell:@"find"];
    search.cancelButtonCell = [[NSActionCell alloc] init];
    NSSearchFieldCell *searchCopy = [search copy];
    ASSERT_STR_EQ(searchCopy.stringValue.UTF8String, "find");
    ASSERT_TRUE(searchCopy.cancelButtonCell != nil && searchCopy.cancelButtonCell != search.cancelButtonCell);

    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:@"id"];
    item.label = @"label";
    item.toolTip = @"tip";
    item.target = target;
    item.visibilityPriority = 3;
    NSToolbarItem *itemCopy = [item copy];
    ASSERT_TRUE(itemCopy != item && itemCopy.toolbar == nil && itemCopy.target == target);
    ASSERT_STR_EQ(itemCopy.itemIdentifier.UTF8String, "id");
    ASSERT_STR_EQ(itemCopy.toolTip.UTF8String, "tip");
    ASSERT_EQ(itemCopy.visibilityPriority, 3);
    itemCopy.label = @"changed";
    ASSERT_STR_EQ(item.label.UTF8String, "label");
}

void run_menus_toolbars_tests(void) {
    printf("=== Menus, toolbars, popup buttons ===\n");
    RUN_TEST(test_menu_copy);
    RUN_TEST(test_cell_and_toolbar_item_copy);
    RUN_TEST(test_menu_bar_follows_the_main_menu);
    RUN_TEST(test_menu_filled_by_its_delegate_builds_the_bar_once);
    RUN_TEST(test_menu_delegate_hears_a_context_menu_open_and_close);
    RUN_TEST(test_context_menu_closes_before_the_action);
    RUN_TEST(test_bar_menu_closes_before_the_action);
#ifndef _WIN32
    RUN_TEST(test_submenus_of_a_context_menu_tell_their_delegates);
    RUN_TEST(test_context_menu_states_are_not_those_of_the_bar);
#endif
    RUN_TEST(test_menu_delegate_hears_a_bar_menu_open_and_close);
#ifndef _WIN32
    RUN_TEST(test_bar_menu_shows_the_items_of_its_delegate_when_it_opens);
    RUN_TEST(test_submenus_of_a_bar_menu_tell_their_delegates);
#endif
#if !defined(_WIN32) && CR_GTK == 4
    RUN_TEST(test_disabled_item_with_a_submenu_is_insensitive);
#endif
    RUN_TEST(test_native_controls_show_their_context_menu);
#if !defined(_WIN32) && CR_GTK == 4
    RUN_TEST(test_real_secondary_click_on_a_control_without_a_menu_reaches_the_view_around_it);
    RUN_TEST(test_menu_of_a_native_control_has_the_keys_and_no_tooltip_over_it);
#endif
    RUN_TEST(test_toolbar_items_are_inserted_and_removed);
    RUN_TEST(test_a_window_is_no_narrower_than_its_toolbar);
    RUN_TEST(test_toolbar_items_are_validated);
    RUN_TEST(test_pull_down_list_keeps_its_title);
    RUN_TEST(test_popup_list_title_is_the_selected_item);
}
