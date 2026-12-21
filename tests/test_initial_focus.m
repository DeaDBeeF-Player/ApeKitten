/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A window which is shown takes the typed text in its initial first responder at once, without a click: a search
 * panel (a search field above a table) which is shown the ways programs show windows (makeKeyAndOrderFront:, setting
 * isVisible, a window controller's showWindow:) and which names the field (initialFirstResponder), makes it the first
 * responder itself, or leaves the choice to the key view loop. The keys are typed into the window the way the
 * toolkit delivers them. Suite "initialfocus" (--suite=initialfocus).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

@interface IFTableSource : NSObject <NSTableViewDataSource>
@end
@implementation IFTableSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return 5; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView; (void)column;
    return [NSString stringWithFormat:@"row %d", (int)row];
}
@end

static NSMutableArray *g_keep;

typedef struct {
    __unsafe_unretained NSPanel *panel;
    __unsafe_unretained NSSearchField *field;
    __unsafe_unretained NSTableView *table;
} IFFixture;

/* A search panel as a program builds one: a search field above a list */
static IFFixture search_panel(void) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 480, 272)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                          NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.releasedWhenClosed = NO;
    /* the places a window has while it settles its size (seen with a find window under a window manager): the field
       is 3 points inside the list, which is also left of it */
    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSMakeRect(11, 242, 470, 22)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 480, 245)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    [table addTableColumn:column];
    IFTableSource *source = [IFTableSource new];
    table.dataSource = source;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 480, 245)];
    scroll.documentView = table;
    [panel.contentView addSubview:field];
    [panel.contentView addSubview:scroll];
    [g_keep addObjectsFromArray:@[ panel, field, table, source, scroll ]];
    IFFixture f = { panel, field, table };
    return f;
}

/* Types into what the toolkit has focused in the window: the text goes where the keys of the user would go (GTK 4 has
   no way to inject a real key press, so the focused editable takes the text itself) */
static void type_text(NSWindow *window, const char *text) {
    GtkWidget *top = _cr_gtk_toplevel([window.contentView _gtkWidget]);
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(top));
    if (focus && GTK_IS_EDITABLE(focus)) _cr_gtk_test_type_text(focus, text);
    pump(20);
}

static void check_takes_typed_text(IFFixture f) {
    ASSERT_TRUE(f.panel.firstResponder == f.field);
    ASSERT_TRUE(_cr_gtk_focus_within([f.field _gtkWidget]));
    type_text(f.panel, "abc");
    ASSERT_STR_EQ([f.field.stringValue UTF8String], "abc");
}

/* the program names the field and shows the window with makeKeyAndOrderFront: */
static void test_initial_first_responder_takes_typed_text(void) {
    IFFixture f = search_panel();
    f.panel.initialFirstResponder = f.field;
    [f.panel makeKeyAndOrderFront:nil];
    pump(60);
    check_takes_typed_text(f);
    [f.panel orderOut:nil];
}

/* the key view loop chooses: the field is the first view above the list */
static void test_first_key_view_takes_typed_text(void) {
    IFFixture f = search_panel();
    [f.panel makeKeyAndOrderFront:nil];
    pump(60);
    check_takes_typed_text(f);
    [f.panel orderOut:nil];
}

/* the shape of a find window: isVisible = YES, makeKeyWindow, then the field becomes the first responder; the window
   is shown again the same way, after it was closed */
static void test_find_window_shape_takes_typed_text(void) {
    IFFixture f = search_panel();
    for (int round = 0; round < 2; round++) {
        f.panel.isVisible = YES;
        [f.panel makeKeyWindow];
        f.field.stringValue = @"";
        [f.field becomeFirstResponder];
        pump(60);
        check_takes_typed_text(f);
        [f.panel orderOut:nil];
        pump(20);
    }
}

/* the same, with the window made the same way and the field made the first responder by the window */
static void test_make_first_responder_before_show_takes_typed_text(void) {
    IFFixture f = search_panel();
    ASSERT_TRUE([f.panel makeFirstResponder:f.field]);
    [f.panel makeKeyAndOrderFront:nil];
    pump(60);
    check_takes_typed_text(f);
    [f.panel orderOut:nil];
}

/* a popover with a text field (rename a playlist): the field takes the typed text when the popover is shown. With
   `menuClosing` the window's focus goes back to the list right after the popover is shown, as it does when the popover
   is shown by the action of a menu which then closes and gives the focus back to what had it. */
static void popover_field_takes_typed_text(BOOL menuClosing) {
    IFFixture f = search_panel();
    [f.panel makeKeyAndOrderFront:nil];
    pump(60);
    ASSERT_TRUE([f.panel makeFirstResponder:f.table]); /* the window has the focus on a list, as in a real program */
    pump(20);
    ASSERT_TRUE(_cr_gtk_focus_within([f.table _gtkWidget]));
    NSViewController *controller = [[NSViewController alloc] init];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 276, 65)];
    NSTextField *name = [NSTextField textFieldWithString:@"Default"];
    name.frame = NSMakeRect(8, 30, 200, 24);
    [content addSubview:name];
    controller.view = content;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    [g_keep addObjectsFromArray:@[ controller, name ]]; /* (the popover goes before its window does) */
    [popover showRelativeToRect:NSMakeRect(100, 100, 20, 20) ofView:f.panel.contentView preferredEdge:NSRectEdgeMaxY];
#if CR_GTK == 4
    if (menuClosing) {
        GtkWidget *table = [f.table _gtkWidget];
        gtk_widget_grab_focus(table);
        ASSERT_TRUE(_cr_gtk_focus_within(table));
    }
#else
    (void)menuClosing;
#endif
    pump(60);
    ASSERT_TRUE(_cr_gtk_focus_within([name _gtkWidget]));
    type_text(f.panel, "abc");
    ASSERT_STR_EQ([name.stringValue UTF8String], "Defaultabc");
    [popover close];
    pump(60);
    /* the list has the focus again */
    ASSERT_TRUE(f.panel.firstResponder == f.table);
    ASSERT_TRUE(_cr_gtk_focus_within([f.table _gtkWidget]));
    [f.panel orderOut:nil];
}

static void test_popover_field_takes_typed_text(void) { popover_field_takes_typed_text(NO); }
static void test_popover_field_takes_typed_text_after_a_menu_closed(void) { popover_field_takes_typed_text(YES); }

void run_initial_focus_tests(void) {
    RUN_TEST(test_popover_field_takes_typed_text);
    RUN_TEST(test_popover_field_takes_typed_text_after_a_menu_closed);
    RUN_TEST(test_initial_first_responder_takes_typed_text);
    RUN_TEST(test_first_key_view_takes_typed_text);
    RUN_TEST(test_find_window_shape_takes_typed_text);
    RUN_TEST(test_make_first_responder_before_show_takes_typed_text);
}
