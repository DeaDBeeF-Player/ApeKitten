/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The GTK 4 menu bar (GtkPopoverMenuBar) shows a title for every top-level menu, and a GTK 4 process logs no GLib
 * CRITICAL while it starts up. Suite "gtk4menu" (--suite=gtk4menu); GTK 4 only, the tests skip themselves on GTK 3
 * (the GTK 3 bar is tested in test_menu_titles.m).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

#if CR_GTK == 4
static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

/* The titles of the top-level items of a GtkPopoverMenuBar as GTK shows them: the GtkLabel in every item of the bar */
static NSArray<NSString *> *bar_titles(GtkWidget *bar) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (GtkWidget *item = gtk_widget_get_first_child(bar); item; item = gtk_widget_get_next_sibling(item)) {
        NSString *title = nil;
        for (GtkWidget *c = gtk_widget_get_first_child(item); c; c = gtk_widget_get_next_sibling(c)) {
            if (GTK_IS_LABEL(c)) {
                title = @(gtk_label_get_text(GTK_LABEL(c)));
                break;
            }
        }
        [titles addObject:title ?: @"(no label)"];
    }
    return titles;
}

/* A main menu as a Mac program builds it: the application menu has no title of its own (the first item shows the
   program's name), one item has its title on the item, one has it only on its submenu (the usual
   `[[NSMenuItem alloc] init]` plus `item.submenu = [[NSMenu alloc] initWithTitle:@"Edit"]`) */
static NSMenu *make_main_menu(void) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];

    NSMenuItem *app = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] init];
    [appMenu addItemWithTitle:@"About" action:@selector(copy:) keyEquivalent:@""];
    app.submenu = appMenu;
    [main addItem:app];

    NSMenuItem *file = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [fileMenu addItemWithTitle:@"Open" action:@selector(copy:) keyEquivalent:@""];
    file.submenu = fileMenu;
    [main addItem:file];

    NSMenuItem *edit = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@""];
    edit.submenu = editMenu;
    [main addItem:edit];

    NSMenuItem *view = [[NSMenuItem alloc] initWithTitle:@"View" action:NULL keyEquivalent:@""];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@""];
    [viewMenu addItemWithTitle:@"Zoom" action:@selector(copy:) keyEquivalent:@""];
    view.submenu = viewMenu;
    [main addItem:view];
    return main;
}

static NSArray<NSString *> *expected_titles(void) {
    return @[ @(g_get_prgname() ?: ""), @"File", @"Edit", @"View" ];
}
#endif

/* The bar made from a main menu has a label for every top-level menu: the item's title, else its submenu's title,
   and the program's name for the application menu */
static void test_gtk4_menu_bar_has_a_title_for_every_top_level_menu(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only (the GTK 3 bar: test_gtk3_menu_titles_keep_underscores)");
#else
    [NSApplication sharedApplication];
    NSMenu *main = make_main_menu();
    NSApp.mainMenu = main;
    GtkWidget *host = gtk_window_new();
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    ASSERT_TRUE(GTK_IS_POPOVER_MENU_BAR(bar));
    g_object_ref_sink(bar);
    NSArray<NSString *> *titles = bar_titles(bar);
    ASSERT_EQ(titles.count, 4);
    for (NSUInteger i = 0; i < titles.count; i++) {
        ASSERT_TRUE(titles[i].length > 0);
        ASSERT_STR_EQ([titles[i] UTF8String], [expected_titles()[i] UTF8String]);
    }
    g_object_unref(bar);
    gtk_window_destroy(GTK_WINDOW(host));
    NSApp.mainMenu = nil;
#endif
}

/* A GTK 4 program starts without a GLib CRITICAL (the emission hooks on the unmap signal of GtkWidget used to be
   added before GtkWidget had any signal), and the menu bar of its first window has the titles: in a process of its
   own, because the hooks are added by the first window of a process and the menu belongs to the first window, and
   this process has made windows already */
#if CR_GTK == 4
static int g_criticals = 0;
static int g_warnings = 0;

static GLogWriterOutput counting_writer(GLogLevelFlags level, const GLogField *fields, gsize n, gpointer data) {
    if (level & (G_LOG_LEVEL_CRITICAL | G_LOG_LEVEL_ERROR)) g_criticals++;
    if (level & G_LOG_LEVEL_WARNING) g_warnings++;
    return g_log_writer_default(level, fields, n, data);
}

int run_gtk4_startup_scenario(void) {
    g_log_set_writer_func(counting_writer, NULL, NULL);
    [NSApplication sharedApplication];
    NSApp.mainMenu = make_main_menu();
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump(20);

    /* the bar the window shows (the one the user sees) has the labels, and is drawn */
    GtkWidget *bar = _cr_gtk_test_find_type(_cr_gtk_toplevel([content _gtkWidget]), GTK_TYPE_POPOVER_MENU_BAR);
    BOOL labelsOk = NO;
    if (bar) {
        NSArray<NSString *> *titles = bar_titles(bar);
        NSArray<NSString *> *want = expected_titles();
        labelsOk = titles.count == want.count && gtk_widget_get_height(bar) > 10;
        for (NSUInteger i = 0; labelsOk && i < titles.count; i++) {
            labelsOk = [titles[i] isEqualToString:want[i]];
        }
        if (!labelsOk) fprintf(stderr, "titles: %s\n", [[titles componentsJoinedByString:@"|"] UTF8String]);
    }
    [win close];
    pump(5);
    fprintf(stderr, "scenario: labels %s, %d criticals, %d warnings\n", labelsOk ? "ok" : "wrong", g_criticals,
            g_warnings);
    return g_criticals == 0 && labelsOk ? 0 : 1;
}

/* The log of the scenario process, which must have ended with 0 */
static char *run_startup_scenario(void) {
    char *argv[] = { "/proc/self/exe", "--gtk4-startup", NULL };
    int status = 0;
    char *err = NULL;
    GError *error = NULL;
    gboolean spawned = g_spawn_sync(NULL, argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, &err, &status, &error);
    g_clear_error(&error);
    if (!spawned || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        fprintf(stderr, "%s", err ?: "(the scenario did not start)\n");
        g_free(err);
        return NULL;
    }
    return err;
}
#endif

static void test_gtk4_startup_logs_no_critical(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only");
#else
    char *log = run_startup_scenario();
    ASSERT_TRUE(log != NULL);
    ASSERT_TRUE(strstr(log, "CRITICAL") == NULL);
    ASSERT_TRUE(strstr(log, " 0 criticals") != NULL);
    g_free(log);
#endif
}

/* The first window of a process shows the menu bar with the titles (the bar of a window is made when it is shown) */
static void test_gtk4_first_window_menu_bar_has_the_titles(void) {
#if CR_GTK == 3
    SKIP_TEST("GTK 4 only");
#else
    char *log = run_startup_scenario();
    ASSERT_TRUE(log != NULL);
    ASSERT_TRUE(strstr(log, "labels ok") != NULL);
    g_free(log);
#endif
}

void run_gtk4_menu_tests(void) {
    RUN_TEST(test_gtk4_menu_bar_has_a_title_for_every_top_level_menu);
    RUN_TEST(test_gtk4_first_window_menu_bar_has_the_titles);
    RUN_TEST(test_gtk4_startup_logs_no_critical);
}
