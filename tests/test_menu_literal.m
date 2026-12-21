/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The title of an NSMenuItem is shown literally, as AppKit shows it: no access key ("&", "_"), no markup ("<b>"), no
 * escaping the program has to do, and Edit > Undo / Redo say "Undo Drag & drop" for an action named "Drag & drop"
 * (the title comes from -[NSWindow validateMenuItem:]). GTK 3, GTK 4 (the text of the GtkLabel of the item) and
 * Windows (the text of the item, with the doubled "&" read as one). Suite "menuliteral" (GTK, --suite=menuliteral)
 * and "menu_literal" (Windows).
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

@interface NSObject (MenuLiteralValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

/* An object which registers undo steps */
@interface LiteralCell : NSObject
@property (nonatomic, copy) NSString *value;
@property (nonatomic, strong) NSUndoManager *undoManager;
- (void)set:(NSString *)value;
@end

@implementation LiteralCell
- (void)set:(NSString *)value {
    /* the old value is registered again while undoing: that is what a redo is */
    [self.undoManager registerUndoWithTarget:self selector:@selector(set:) object:_value];
    _value = [value copy];
}
@end

static NSArray<NSString *> *literal_titles(void) {
    NSMutableString *tail = [NSMutableString string];
    while (tail.length < 300) [tail appendString:@"very long title "];
    return @[
        @"Undo Drag & drop", @"Save _as", @"A && B", @"100%", @"<b>x</b>", @"Tail &", @"_", @"Mix & _b_ &&& %s %d <i>",
        @"Tab\there", @"Line1\nLine2", [tail copy],
    ];
}

#ifdef _WIN32
/* What the title becomes on screen: a Windows menu cannot show a tab (it starts the shortcut text) nor a line break,
   they are spaces there (GTK shows the title as it is) */
static NSString *shown_title(NSString *title) {
    NSString *s = [title stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    return [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
}
#endif

static NSMenuItem *add_item(NSMenu *menu, NSString *title, SEL action) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    [menu addItem:item];
    return item;
}

/* Test > every literal title, and Edit > Undo and Redo, which a window validates */
static NSMenu *make_main_menu(NSMenuItem **undo, NSMenuItem **redo) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"MainMenu"];

    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"R&D _x" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"R&D _x"];
    for (NSString *title in literal_titles()) add_item(menu, title, @selector(copy:));
    top.submenu = menu;
    [main addItem:top];

    NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:@"Edit" action:NULL keyEquivalent:@""];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    *undo = add_item(editMenu, @"Undo", NSSelectorFromString(@"undo:"));
    *redo = add_item(editMenu, @"Redo", NSSelectorFromString(@"redo:"));
    edit.submenu = editMenu;
    [main addItem:edit];
    return main;
}

static NSWindow *make_window(void) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

#ifdef _WIN32

/* The text of the item as Windows shows it: "&&" is one "&", a lone "&" marks an access key (underlines the next
   character and is not shown), a tab starts the shortcut text. nil when the text has a lone "&" or a tab. */
static NSString *displayed_text(HMENU menu, int position) {
    static WCHAR wide[1024];
    wide[0] = 0;
    GetMenuStringW(menu, (UINT)position, wide, 1024, MF_BYPOSITION);
    NSMutableString *out = [NSMutableString string];
    for (const WCHAR *p = wide; *p; p++) {
        if (*p == L'\t') return nil;
        if (*p == L'&') {
            if (p[1] != L'&') return nil;
            p++;
        }
        unichar c = *p;
        [out appendString:[NSString stringWithCharacters:&c length:1]];
    }
    return out;
}

static void check_titles_of(HMENU menu, NSArray<NSString *> *want, const char *what) {
    ASSERT_EQ((NSUInteger)GetMenuItemCount(menu), want.count);
    for (NSUInteger i = 0; i < want.count; i++) {
        NSString *shown = displayed_text(menu, (int)i);
        if (!shown || ![shown isEqualToString:shown_title(want[i])]) {
            fprintf(stderr, "%s item %lu: shown \"%s\", want \"%s\"\n", what, (unsigned long)i,
                    shown ? shown.UTF8String : "(access key or tab)", shown_title(want[i]).UTF8String);
        }
        ASSERT_TRUE(shown != nil);
        ASSERT_TRUE([shown isEqualToString:shown_title(want[i])]);
    }
}

/* The window with the main menu as its bar; the bar is made from the titles as they are now */
static HMENU bar_of(NSWindow *window, NSMenu *main) {
    NSApp.mainMenu = main;
    _crb_window_set_menu([window _windowPeer], main);
    pump(5);
    return GetMenu(_cr_win32_window_hwnd(window));
}

static void test_menu_titles_are_shown_literally(void) {
    [NSApplication sharedApplication];
    NSMenu *previous = NSApp.mainMenu;
    NSWindow *window = make_window();
    [window makeKeyAndOrderFront:nil];
    pump(5);
    NSMenuItem *undo, *redo;
    NSMenu *main = make_main_menu(&undo, &redo);
    HMENU bar = bar_of(window, main);
    ASSERT_TRUE(bar != NULL);
    ASSERT_EQ(GetMenuItemCount(bar), 2);
    NSString *top = displayed_text(bar, 0);
    ASSERT_TRUE(top != nil && [top isEqualToString:@"R&D _x"]);
    check_titles_of(GetSubMenu(bar, 0), literal_titles(), "bar");
    NSApp.mainMenu = previous;
    _crb_window_set_menu([window _windowPeer], nil);
    [window close];
}

/* Edit > Undo and Redo through the window's validateMenuItem: and the bar made from the result */
static void test_undo_and_redo_titles_are_shown_literally(void) {
    [NSApplication sharedApplication];
    NSMenu *previous = NSApp.mainMenu;
    NSWindow *window = make_window();
    [window makeKeyAndOrderFront:nil];
    pump(5);
    NSUndoManager *um = window.undoManager;
    LiteralCell *cell = [[LiteralCell alloc] init];
    cell.value = @"v0";
    cell.undoManager = um;
    [um setActionName:@"Drag & drop"];
    [cell set:@"v1"];
    pump(5);
    NSMenuItem *undo, *redo;
    NSMenu *main = make_main_menu(&undo, &redo);
    [(id)window validateMenuItem:undo];
    [(id)window validateMenuItem:redo];
    ASSERT_STR_EQ(undo.title.UTF8String, "Undo Drag & drop");
    HMENU bar = bar_of(window, main);
    ASSERT_TRUE(bar != NULL);
    HMENU edit = GetSubMenu(bar, 1);
    ASSERT_TRUE(edit != NULL);
    check_titles_of(edit, @[ @"Undo Drag & drop", @"Redo" ], "Edit");

    [um undo];
    pump(5);
    main = make_main_menu(&undo, &redo);
    [(id)window validateMenuItem:undo];
    [(id)window validateMenuItem:redo];
    bar = bar_of(window, main);
    edit = GetSubMenu(bar, 1);
    ASSERT_TRUE(edit != NULL);
    check_titles_of(edit, @[ @"Undo", @"Redo Drag & drop" ], "Edit");
    NSApp.mainMenu = previous;
    _crb_window_set_menu([window _windowPeer], nil);
    [window close];
}

#else /* GTK */

/* Every GtkLabel below a widget, in a GTK 3 menu bar also those of its submenus (they are not children) */
static void collect_labels(GtkWidget *w, NSMutableArray<NSValue *> *out) {
    if (GTK_IS_LABEL(w)) [out addObject:[NSValue valueWithPointer:w]];
#if CR_GTK == 3
    if (GTK_IS_MENU_ITEM(w)) {
        GtkWidget *sub = gtk_menu_item_get_submenu(GTK_MENU_ITEM(w));
        if (sub) collect_labels(sub, out);
    }
#endif
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) collect_labels(c, out);
}

/* The title is the text of a label which reads no markup and has no mnemonic */
static void check_literal_label(GtkWidget *bar, NSString *title) {
    NSMutableArray<NSValue *> *labels = [NSMutableArray array];
    collect_labels(bar, labels);
    GtkLabel *found = NULL;
    for (NSValue *v in labels) {
        GtkLabel *label = GTK_LABEL(v.pointerValue);
        if (strcmp(gtk_label_get_text(label), title.UTF8String) == 0) found = label;
    }
    if (!found) {
        fprintf(stderr, "no label with the text \"%s\"; the labels:\n", title.UTF8String);
        for (NSValue *v in labels) fprintf(stderr, "  \"%s\"\n", gtk_label_get_text(GTK_LABEL(v.pointerValue)));
    }
    ASSERT_TRUE(found != NULL);
    ASSERT_TRUE(!gtk_label_get_use_markup(found));
    ASSERT_TRUE(gtk_label_get_mnemonic_keyval(found) == GDK_KEY_VoidSymbol);
}

static GtkWidget *make_host(void) {
#if CR_GTK == 3
    return gtk_window_new(GTK_WINDOW_TOPLEVEL);
#else
    return gtk_window_new();
#endif
}

static void destroy_host(GtkWidget *host) {
#if CR_GTK == 3
    gtk_widget_destroy(host);
#else
    gtk_window_destroy(GTK_WINDOW(host));
#endif
}

static void test_menu_titles_are_shown_literally(void) {
    [NSApplication sharedApplication];
    NSMenuItem *undo, *redo;
    NSMenu *main = make_main_menu(&undo, &redo);
    NSApp.mainMenu = main;
    GtkWidget *host = make_host();
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
    pump(3);
    check_literal_label(bar, @"R&D _x");
    for (NSString *title in literal_titles()) check_literal_label(bar, title);
    g_object_unref(bar);
    destroy_host(host);
    NSApp.mainMenu = nil;
}

/* Edit > Undo and Redo through the window's validateMenuItem: and the bar made from the result */
static void test_undo_and_redo_titles_are_shown_literally(void) {
    [NSApplication sharedApplication];
    NSWindow *window = make_window();
    NSUndoManager *um = window.undoManager;
    LiteralCell *cell = [[LiteralCell alloc] init];
    cell.value = @"v0";
    cell.undoManager = um;
    [um setActionName:@"Drag & drop"];
    [cell set:@"v1"];
    pump(5);
    NSMenuItem *undo, *redo;
    NSMenu *main = make_main_menu(&undo, &redo);
    [(id)window validateMenuItem:undo];
    [(id)window validateMenuItem:redo];
    ASSERT_STR_EQ(undo.title.UTF8String, "Undo Drag & drop");
    NSApp.mainMenu = main;
    GtkWidget *host = make_host();
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
    pump(3);
    check_literal_label(bar, @"Undo Drag & drop");
    check_literal_label(bar, @"Redo");
    g_object_unref(bar);
    destroy_host(host);

    [um undo];
    pump(5);
    main = make_main_menu(&undo, &redo);
    [(id)window validateMenuItem:undo];
    [(id)window validateMenuItem:redo];
    NSApp.mainMenu = main;
    host = make_host();
    bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
    pump(3);
    check_literal_label(bar, @"Undo");
    check_literal_label(bar, @"Redo Drag & drop");
    g_object_unref(bar);
    destroy_host(host);
    NSApp.mainMenu = nil;
}

#if CR_GTK == 3
static void quiet_log_cb(const gchar *domain, GLogLevelFlags level, const gchar *message, gpointer data) {
    (void)domain; (void)level; (void)message; (void)data;
}

/* A bar which is open again (validation) shows the new titles the same way */
static void test_gtk3_changed_title_is_shown_literally(void) {
    [NSApplication sharedApplication];
    NSMenuItem *undo, *redo;
    NSMenu *main = make_main_menu(&undo, &redo);
    NSApp.mainMenu = main;
    GtkWidget *host = make_host();
    GtkWidget *bar = _CRMenuCreateMenuBarWidget(main, host);
    ASSERT_TRUE(bar != NULL);
    g_object_ref_sink(bar);
    undo.title = @"Undo Drag & drop _x <b>";
    GtkWidget *edit = NULL;
    GList *items = gtk_container_get_children(GTK_CONTAINER(bar));
    for (GList *l = items; l; l = l->next) {
        GtkWidget *label = _cr_gtk_test_find_type(l->data, GTK_TYPE_LABEL);
        if (label && strcmp(gtk_label_get_text(GTK_LABEL(label)), "Edit") == 0) edit = l->data;
    }
    g_list_free(items);
    ASSERT_TRUE(edit != NULL);
    guint quiet = g_log_set_handler("Gtk", (GLogLevelFlags)(G_LOG_LEVEL_WARNING | G_LOG_LEVEL_CRITICAL), quiet_log_cb,
                                    NULL);
    gtk_menu_item_select(GTK_MENU_ITEM(edit));
    pump(2);
    g_log_remove_handler("Gtk", quiet);
    check_literal_label(bar, @"Undo Drag & drop _x <b>");
    g_object_unref(bar);
    destroy_host(host);
    NSApp.mainMenu = nil;
}
#endif

#endif /* _WIN32 */

void run_menu_literal_tests(void) {
    RUN_TEST(test_menu_titles_are_shown_literally);
    RUN_TEST(test_undo_and_redo_titles_are_shown_literally);
#if !defined(_WIN32) && CR_GTK == 3
    RUN_TEST(test_gtk3_changed_title_is_shown_literally);
#endif
}
