/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menu titles reach the screen as they are (a "_" is no mnemonic: AppKit has none), and the library's own style
 * sheets have no CSS parsing errors. Suite "menus" (--suite=menus).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

extern int _cr_css_error_count;

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

/* A style sheet which GTK cannot parse is only a warning on the console: the library counts them. A window is made
   first, so the style sheets have been installed (there is a display in the test run). */
static void test_css_has_no_parsing_errors(void) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    NSTextField *field = [NSTextField labelWithString:@"x"];
    [win.contentView addSubview:field];
    [win makeKeyAndOrderFront:nil];
    pump(5);
    ASSERT_EQ(_cr_css_error_count, 0);
    [win close];
    pump(3);
}

#if CR_GTK == 3
/* The GtkLabel inside a widget, or NULL */
static GtkWidget *label_inside(GtkWidget *w) {
    return _cr_gtk_test_find_type(w, GTK_TYPE_LABEL);
}

/* Finds the menu item of a GtkMenuShell with the text, as GTK shows it (a mnemonic is not in gtk_label_get_text) */
static GtkWidget *shell_item_with_text(GtkWidget *shell, const char *text) {
    GtkWidget *found = NULL;
    GList *children = gtk_container_get_children(GTK_CONTAINER(shell));
    for (GList *l = children; l && !found; l = l->next) {
        GtkWidget *label = label_inside(l->data);
        if (label && strcmp(gtk_label_get_text(GTK_LABEL(label)), text) == 0) found = l->data;
    }
    g_list_free(children);
    return found;
}

static void quiet_log_cb(const gchar *domain, GLogLevelFlags level, const gchar *message, gpointer data) {
    (void)domain; (void)level; (void)message; (void)data;
}

static NSMenu *make_menu_with_underscores(void) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"my_menu" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"my_menu"];
    [menu addItemWithTitle:@"my_playlist" action:@selector(copy:) keyEquivalent:@""];
    [menu addItemWithTitle:@"__double__" action:@selector(copy:) keyEquivalent:@""];
    [menu addItemWithTitle:@"No Underscores" action:@selector(copy:) keyEquivalent:@""];
    NSMenuItem *subRoot = [[NSMenuItem alloc] initWithTitle:@"sub_menu" action:NULL keyEquivalent:@""];
    NSMenu *sub = [[NSMenu alloc] initWithTitle:@"sub_menu"];
    [sub addItemWithTitle:@"in_sub" action:@selector(copy:) keyEquivalent:@""];
    subRoot.submenu = sub;
    [menu addItem:subRoot];
    top.submenu = menu;
    [main addItem:top];
    return main;
}

/* A GTK 3 menu bar and its menus, built from the model, show the titles with their underscores: the labels have no
   underlined letter and their text is the title */
static void test_gtk3_menu_titles_keep_underscores(void) {
    [NSApplication sharedApplication];
    NSMenu *main = make_menu_with_underscores();
    GtkWidget *host = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);

    GtkWidget *topItem = shell_item_with_text(bar, "my_menu");
    ASSERT_TRUE(topItem != NULL);
    GtkWidget *topLabel = label_inside(topItem);
    ASSERT_TRUE(gtk_label_get_mnemonic_keyval(GTK_LABEL(topLabel)) == GDK_KEY_VoidSymbol);

    GtkWidget *menu = gtk_menu_item_get_submenu(GTK_MENU_ITEM(topItem));
    ASSERT_TRUE(menu != NULL);
    GtkWidget *playlist = shell_item_with_text(menu, "my_playlist");
    ASSERT_TRUE(playlist != NULL);
    ASSERT_TRUE(gtk_label_get_mnemonic_keyval(GTK_LABEL(label_inside(playlist))) == GDK_KEY_VoidSymbol);
    ASSERT_TRUE(shell_item_with_text(menu, "__double__") != NULL);
    ASSERT_TRUE(shell_item_with_text(menu, "No Underscores") != NULL);
    GtkWidget *subItem = shell_item_with_text(menu, "sub_menu");
    ASSERT_TRUE(subItem != NULL);
    GtkWidget *subMenu = gtk_menu_item_get_submenu(GTK_MENU_ITEM(subItem));
    ASSERT_TRUE(subMenu != NULL);
    ASSERT_TRUE(shell_item_with_text(subMenu, "in_sub") != NULL);

    /* a title which changes when the menu is shown again (validation) is escaped the same way */
    NSMenuItem *first = [main itemAtIndex:0].submenu.itemArray[0];
    first.title = @"renamed_item";
    /* selecting an item of a bar which is not shown makes GTK complain that it has no event to pop up from */
    guint quiet = g_log_set_handler("Gtk", (GLogLevelFlags)(G_LOG_LEVEL_WARNING | G_LOG_LEVEL_CRITICAL),
                                    quiet_log_cb, NULL);
    gtk_menu_item_select(GTK_MENU_ITEM(topItem));
    pump(2);
    g_log_remove_handler("Gtk", quiet);
    menu = gtk_menu_item_get_submenu(GTK_MENU_ITEM(topItem));
    ASSERT_TRUE(shell_item_with_text(menu, "renamed_item") != NULL);
    ASSERT_TRUE(shell_item_with_text(menu, "my_playlist") == NULL);

    g_object_unref(bar);
    gtk_widget_destroy(host);
}

/* A popup button's list is plain text (GtkComboBoxText has no mnemonics): the titles must not be escaped */
static void test_gtk3_popup_button_titles_are_not_escaped(void) {
    [NSApplication sharedApplication];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 160, 24) pullsDown:NO];
    [popup addItemsWithTitles:@[@"my_playlist", @"a__b"]];
    [popup selectItemAtIndex:0];
    GtkWidget *combo = [popup _gtkWidget];
    ASSERT_TRUE(combo != NULL && GTK_IS_COMBO_BOX_TEXT(combo));
    char *text = gtk_combo_box_text_get_active_text(GTK_COMBO_BOX_TEXT(combo));
    ASSERT_STR_EQ(text, "my_playlist");
    g_free(text);
    gtk_combo_box_set_active(GTK_COMBO_BOX(combo), 1);
    text = gtk_combo_box_text_get_active_text(GTK_COMBO_BOX_TEXT(combo));
    ASSERT_STR_EQ(text, "a__b");
    g_free(text);
}
#endif /* CR_GTK == 3 */

void run_menu_title_tests(void) {
    RUN_TEST(test_css_has_no_parsing_errors);
#if CR_GTK == 3
    RUN_TEST(test_gtk3_menu_titles_keep_underscores);
    RUN_TEST(test_gtk3_popup_button_titles_are_not_escaped);
#endif
}
