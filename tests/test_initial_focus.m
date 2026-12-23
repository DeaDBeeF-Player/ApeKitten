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

/* the same when the list had the focus as the window was closed: a field which is told to become the first responder takes
   the focus from the view which has it, and its text is selected (as on macOS) */
static void test_find_window_shown_again_takes_typed_text(void) {
    IFFixture f = search_panel();
    for (int round = 0; round < 3; round++) {
        f.panel.isVisible = YES;
        [f.panel makeKeyWindow];
        f.field.stringValue = @"";
        ASSERT_TRUE([f.field becomeFirstResponder]);
        pump(60);
        check_takes_typed_text(f);
        ASSERT_TRUE([f.panel makeFirstResponder:f.table]);
        pump(20);
        ASSERT_TRUE(_cr_gtk_focus_within([f.table _gtkWidget]));
        [f.panel close];
        pump(20);
    }
    /* in the window while it is shown, with a text: it is selected, so that the typed text replaces it */
    [f.panel makeKeyAndOrderFront:nil];
    [f.panel makeFirstResponder:f.table];
    pump(60);
    f.field.stringValue = @"old";
    ASSERT_TRUE([f.field becomeFirstResponder]);
    pump(20);
    ASSERT_TRUE(f.panel.firstResponder == f.field);
#if CR_GTK == 3 /* (the search entry of GTK 4 takes the focus without selecting its text) */
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(_cr_gtk_toplevel([f.panel.contentView _gtkWidget])));
    int from = 0, to = 0;
    ASSERT_TRUE(focus && GTK_IS_EDITABLE(focus));
    gtk_editable_get_selection_bounds(GTK_EDITABLE(focus), &from, &to);
    ASSERT_EQ(from, 0);
    ASSERT_EQ(to, 3);
#endif
    [f.panel orderOut:nil];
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

/* a popover with a text field (to rename an item): the field takes the typed text when the popover is shown. With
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

/* --- Return and Escape in a popover with a text field, and the first responder in it --- */

@interface IFTarget : NSObject
@property (nonatomic) int okCount, cancelCount, fieldCount;
- (void)ok:(id)sender;
- (void)cancel:(id)sender;
- (void)fieldAction:(id)sender;
@end
@implementation IFTarget
- (void)ok:(id)sender { (void)sender; _okCount++; }
- (void)cancel:(id)sender { (void)sender; _cancelCount++; }
- (void)fieldAction:(id)sender { (void)sender; _fieldCount++; }
@end

#if CR_GTK == 4
typedef struct {
    guint keyval;
    GtkPropagationPhase phase;
    gboolean handled;
} IFKey;

static void if_key_cb(GObject *c, gpointer data) {
    IFKey *k = data;
    if (k->handled || !GTK_IS_EVENT_CONTROLLER_KEY(c)) return;
    if (gtk_event_controller_get_propagation_phase(GTK_EVENT_CONTROLLER(c)) != k->phase) return;
    gboolean handled = FALSE;
    g_signal_emit_by_name(c, "key-pressed", k->keyval, 0, 0, &handled);
    k->handled = handled;
}
#endif

/* A key which the user presses with the focus where it is, in the order GTK delivers it. GTK 3: a real key event of the
   window. GTK 4 cannot make events: the key controllers of the widgets from the toplevel down to the focus (capture),
   then what a GtkText does with Return (its entry's "activate", which uses the key up), then the controllers from the
   focus up (bubble). */
static BOOL press_key(NSWindow *window, guint keyval) {
    GtkWidget *top = _cr_gtk_toplevel([window.contentView _gtkWidget]);
#if CR_GTK == 3
    BOOL used = _cr_gtk_test_window_key(top, keyval, 0, 0);
    pump(20);
    return used;
#else
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(top));
    GPtrArray *path = g_ptr_array_new(); /* focus first */
    for (GtkWidget *w = focus; w; w = gtk_widget_get_parent(w)) g_ptr_array_add(path, w);
    IFKey k = { keyval, GTK_PHASE_CAPTURE, FALSE };
    for (int i = (int)path->len - 1; i >= 0 && !k.handled; i--) {
        _cr_gtk_test_foreach_controller(path->pdata[i], if_key_cb, &k);
    }
    if (!k.handled && keyval == GDK_KEY_Return) {
        for (guint i = 0; i < path->len && !k.handled; i++) {
            if (GTK_IS_ENTRY(path->pdata[i])) {
                g_signal_emit_by_name(path->pdata[i], "activate");
                k.handled = TRUE;
            }
        }
    }
    k.phase = GTK_PHASE_BUBBLE;
    for (guint i = 0; i < path->len && !k.handled; i++) {
        _cr_gtk_test_foreach_controller(path->pdata[i], if_key_cb, &k);
    }
    g_ptr_array_free(path, TRUE);
    pump(400); /* (GTK 4 shows a button pressed for 250 ms before its "clicked") */
    return k.handled;
#endif
}

typedef struct {
    __unsafe_unretained NSPopover *popover;
    __unsafe_unretained NSTextField *name;
    __unsafe_unretained NSTextField *other;
    __unsafe_unretained IFTarget *target;
} IFPopover;

/* A rename popover: a field, an OK button with Return as its key equivalent, a Cancel button with Escape;
   `fieldAction`: the field has an action of its own too */
static IFPopover rename_popover(IFFixture f, BOOL fieldAction) {
    NSViewController *controller = [[NSViewController alloc] init];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 276, 100)];
    IFTarget *target = [IFTarget new];
    NSTextField *name = [NSTextField textFieldWithString:@"Default"];
    name.frame = NSMakeRect(8, 70, 200, 24);
    NSTextField *other = [NSTextField textFieldWithString:@"Other"];
    other.frame = NSMakeRect(8, 40, 200, 24);
    if (fieldAction) {
        name.target = target;
        name.action = @selector(fieldAction:);
    }
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(ok:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(150, 8, 60, 24);
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:target action:@selector(cancel:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(80, 8, 60, 24);
    [content addSubview:name];
    [content addSubview:other];
    [content addSubview:cancel];
    [content addSubview:ok];
    controller.view = content;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    [g_keep addObjectsFromArray:@[ controller, content, name, other, ok, cancel, target ]];
    [popover showRelativeToRect:NSMakeRect(100, 100, 20, 20) ofView:f.panel.contentView preferredEdge:NSRectEdgeMaxY];
    pump(60);
    IFPopover p = { popover, name, other, target };
    return p;
}

static IFFixture shown_panel_with_list(void) {
    IFFixture f = search_panel();
    [f.panel makeKeyAndOrderFront:nil];
    pump(60);
    [f.panel makeFirstResponder:f.table];
    pump(20);
    return f;
}

static void test_popover_return_presses_the_default_button(void) {
    IFFixture f = shown_panel_with_list();
    IFPopover p = rename_popover(f, NO);
    ASSERT_TRUE(_cr_gtk_focus_within([p.name _gtkWidget]));
    ASSERT_TRUE(press_key(f.panel, GDK_KEY_Return));
    ASSERT_EQ(p.target.okCount, 1);
    ASSERT_EQ(p.target.fieldCount, 0);
    /* after the user typed and after a click in the field */
    type_text(f.panel, "abc");
    ASSERT_TRUE(press_key(f.panel, GDK_KEY_Return));
    ASSERT_EQ(p.target.okCount, 2);
    ASSERT_TRUE(press_key(f.panel, GDK_KEY_KP_Enter));
    ASSERT_EQ(p.target.okCount, 3);
    [p.popover close];
    pump(60);
    [f.panel orderOut:nil];
}

static void test_popover_return_in_a_field_with_an_action_sends_that_action(void) {
    IFFixture f = shown_panel_with_list();
    IFPopover p = rename_popover(f, YES);
    ASSERT_TRUE(_cr_gtk_focus_within([p.name _gtkWidget]));
    press_key(f.panel, GDK_KEY_Return);
    ASSERT_EQ(p.target.fieldCount, 1);
    ASSERT_EQ(p.target.okCount, 0);
    /* a field without an action in the same popover: the default button */
    ASSERT_TRUE([f.panel makeFirstResponder:p.other]);
    pump(20);
    press_key(f.panel, GDK_KEY_Return);
    ASSERT_EQ(p.target.fieldCount, 1);
    ASSERT_EQ(p.target.okCount, 1);
    [p.popover close];
    pump(60);
    [f.panel orderOut:nil];
}

static void test_popover_escape_in_a_field_closes_it(void) {
    IFFixture f = shown_panel_with_list();
    IFPopover p = rename_popover(f, NO);
    ASSERT_TRUE(p.popover.shown);
    press_key(f.panel, GDK_KEY_Escape);
    pump(60);
    ASSERT_TRUE(!p.popover.shown);
    ASSERT_EQ(p.target.okCount, 0);
    ASSERT_TRUE(f.panel.visible); /* the key was the popover's, not the panel's */
    [f.panel orderOut:nil];
}

/* Measured on macOS: a panel with a close button closes on Escape, whatever has the focus; a search field with a text
   clears it first. A window which is no panel, a panel without a close button and one shown as a sheet stay; so does one
   whose delegate does not let it close. */
@interface IFStayDelegate : NSObject <NSWindowDelegate>
@end
@implementation IFStayDelegate
- (BOOL)windowShouldClose:(NSWindow *)window { (void)window; return NO; }
@end

static void test_escape_closes_a_panel(void) {
    IFFixture f = search_panel();
    [f.panel makeKeyAndOrderFront:nil];
    pump(60);
    [f.panel makeFirstResponder:f.field];
    pump(20);
    type_text(f.panel, "abc");
    press_key(f.panel, GDK_KEY_Escape);
    ASSERT_STR_EQ([f.field.stringValue UTF8String], "");
    ASSERT_TRUE(f.panel.visible);
    press_key(f.panel, GDK_KEY_Escape);
    ASSERT_TRUE(!f.panel.visible);

    [f.panel makeKeyAndOrderFront:nil];
    [f.panel makeFirstResponder:f.table];
    pump(60);
    press_key(f.panel, GDK_KEY_Escape);
    ASSERT_TRUE(!f.panel.visible);

    IFStayDelegate *delegate = [IFStayDelegate new];
    f.panel.delegate = delegate;
    [f.panel makeKeyAndOrderFront:nil];
    [f.panel makeFirstResponder:f.field];
    pump(60);
    press_key(f.panel, GDK_KEY_Escape);
    ASSERT_TRUE(f.panel.visible);
    f.panel.delegate = nil;
    [f.panel orderOut:nil];
}

static void test_escape_leaves_other_windows_open(void) {
    [NSApplication sharedApplication];
    for (int kind = 0; kind < 3; kind++) { /* a window, a panel without a close button, a panel as a sheet */
        NSWindowStyleMask mask = NSWindowStyleMaskTitled | (kind == 1 ? 0 : NSWindowStyleMaskClosable);
        NSWindow *window = [[kind == 0 ? [NSWindow class] : [NSPanel class] alloc]
            initWithContentRect:NSMakeRect(0, 0, 300, 100) styleMask:mask backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, 40, 200, 24)];
        [window.contentView addSubview:field];
        NSWindow *parent = nil;
        if (kind == 2) {
            parent = search_panel().panel;
            [parent makeKeyAndOrderFront:nil];
            pump(60);
            [parent beginSheet:window completionHandler:nil];
        } else {
            [window makeKeyAndOrderFront:nil];
        }
        pump(60);
        [window makeFirstResponder:field];
        pump(20);
        press_key(window, GDK_KEY_Escape);
        ASSERT_TRUE(window.visible);
        if (parent) {
            ASSERT_TRUE(parent.attachedSheet == window);
            [parent endSheet:window];
            [parent orderOut:nil];
        } else {
            [window orderOut:nil];
        }
        pump(20);
    }
}

static void test_first_responder_follows_the_focus_into_a_popover(void) {
    IFFixture f = shown_panel_with_list();
    ASSERT_TRUE(f.panel.firstResponder == f.table);
    IFPopover p = rename_popover(f, NO);
    ASSERT_TRUE(_cr_gtk_focus_within([p.name _gtkWidget]));
    ASSERT_TRUE(f.panel.firstResponder == p.name);
    /* makeFirstResponder: in the popover moves the focus, and the first responder is what was asked */
    ASSERT_TRUE([f.panel makeFirstResponder:p.other]);
    pump(20);
    ASSERT_TRUE(_cr_gtk_focus_within([p.other _gtkWidget]));
    ASSERT_TRUE(f.panel.firstResponder == p.other);
    /* the focus moving by itself (the Tab key) is followed */
    gtk_widget_grab_focus([p.name _gtkWidget]);
    pump(20);
    ASSERT_TRUE(f.panel.firstResponder == p.name);
    /* typed text goes into the first responder */
    type_text(f.panel, "x");
    ASSERT_STR_EQ([p.name.stringValue UTF8String], "Defaultx");
    /* and back to the list when the popover closes */
    [p.popover close];
    pump(60);
    ASSERT_TRUE(f.panel.firstResponder == f.table);
    ASSERT_TRUE(_cr_gtk_focus_within([f.table _gtkWidget]));
    [f.panel orderOut:nil];
}

/* --- Which window has the keys when windows are shown (a log window which opens by itself at start) --- */

@interface NSWindow (IFKeys)
- (BOOL)_anotherWindowHasTheKeys;
@end

static NSWindow *plain_window(NSRect rect) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:rect
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.releasedWhenClosed = NO;
    [g_keep addObject:w];
    return w;
}

static void test_order_front_does_not_take_the_keys_from_the_key_window(void) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    NSWindow *main = plain_window(NSMakeRect(100, 100, 400, 300));
    NSWindow *log = plain_window(NSMakeRect(60, 60, 300, 200));
    /* windows which earlier tests left on the screen would have the keys */
    for (NSWindow *other in [[NSApp windows] copy]) {
        if (other != main && other != log && other.isVisible) [other orderOut:nil];
    }
    pump(60);
    /* (what the toolkit's window manager does with the focus is not looked at: whether a window which is shown takes the
       keys is the program's side of it, decided when the window is shown, and the toolkit is told not to focus it) */
    ASSERT_TRUE(![main _anotherWindowHasTheKeys]); /* nothing else is shown: the first window has the keys */
    main.isVisible = YES;
    ASSERT_TRUE([log _anotherWindowHasTheKeys]); /* a window which opens by itself now would not take them */
    log.isVisible = YES;
    ASSERT_TRUE(log.isVisible);
    ASSERT_TRUE([log _anotherWindowHasTheKeys]);
#if CR_GTK == 3
    ASSERT_TRUE(!gtk_window_get_focus_on_map(GTK_WINDOW(_cr_gtk_toplevel([log.contentView _gtkWidget]))));
#endif
    [log orderOut:nil];
    [main orderOut:nil];
    ASSERT_TRUE(![log _anotherWindowHasTheKeys]); /* the window which had them is gone */
    /* makeKeyAndOrderFront: takes them */
    [main makeKeyAndOrderFront:nil];
    [log makeKeyAndOrderFront:nil];
    ASSERT_TRUE([main _anotherWindowHasTheKeys]);
    [log orderOut:nil];
    [main orderOut:nil];
    pump(20);
}

void run_initial_focus_tests(void) {
    RUN_TEST(test_order_front_does_not_take_the_keys_from_the_key_window);
    RUN_TEST(test_popover_return_presses_the_default_button);
    RUN_TEST(test_popover_return_in_a_field_with_an_action_sends_that_action);
    RUN_TEST(test_popover_escape_in_a_field_closes_it);
    RUN_TEST(test_first_responder_follows_the_focus_into_a_popover);
    RUN_TEST(test_popover_field_takes_typed_text);
    RUN_TEST(test_popover_field_takes_typed_text_after_a_menu_closed);
    RUN_TEST(test_initial_first_responder_takes_typed_text);
    RUN_TEST(test_first_key_view_takes_typed_text);
    RUN_TEST(test_find_window_shape_takes_typed_text);
    RUN_TEST(test_find_window_shown_again_takes_typed_text);
    RUN_TEST(test_escape_closes_a_panel);
    RUN_TEST(test_escape_leaves_other_windows_open);
    RUN_TEST(test_make_first_responder_before_show_takes_typed_text);
}
