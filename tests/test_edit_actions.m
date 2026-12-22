/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The Edit menu on text fields and text views (cut:, copy:, paste:, selectAll:, delete:, and their validation), and the
 * key equivalents of menu items: the default modifier is Command (Control here), and a letter typed in a text field
 * does not run a menu item. Suite "edit" (--suite=edit).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

/* Runs the main loop until the condition holds (at most about two seconds) */
static BOOL pump_until(BOOL (^condition)(void)) {
    for (int i = 0; i < 1000; i++) {
        pump(1);
        if (condition()) return YES;
    }
    return NO;
}

@interface NSObject (EditTestValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

@interface EditKeyTarget : NSObject
@property (nonatomic, assign) int count;
- (void)fire:(id)sender;
@end

@implementation EditKeyTarget
- (void)fire:(id)sender { (void)sender; _count++; }
@end

/* A view which can have the keyboard focus and uses no key itself */
@interface EditFocusView : NSView
@end

@implementation EditFocusView
- (BOOL)acceptsFirstResponder { return YES; }
@end

static NSWindow *edit_window(NSView *content) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump(20);
    return window;
}

static NSMenuItem *edit_item(NSString *title, SEL action) {
    return [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
}

static BOOL item_valid(NSResponder *responder, SEL action) {
    NSMenuItem *item = edit_item(@"x", action);
    return [(id)responder validateMenuItem:item];
}

/* The widget an edit action works on, and the selection in it */
static GtkWidget *edit_widget(NSView *view) { return _cr_gtk_edit_target([view _gtkWidget]); }

static void select_region(NSView *view, int start, int end) {
    GtkWidget *w = edit_widget(view);
    gtk_editable_select_region(GTK_EDITABLE(w), start, end);
}

static NSString *selected_text(NSTextField *field) {
    gint start = 0, end = 0;
    if (!gtk_editable_get_selection_bounds(GTK_EDITABLE(edit_widget(field)), &start, &end)) return @"";
    return [field.stringValue substringWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start))];
}

/* A menu item is Command+key unless the program sets the mask, as in AppKit */
static void test_menu_item_default_modifier_mask_is_command(void) {
    [NSApplication sharedApplication];
    NSMenuItem *plain = [[NSMenuItem alloc] initWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    ASSERT_EQ(plain.keyEquivalentModifierMask, NSEventModifierFlagCommand);
    NSMenuItem *bare = [[NSMenuItem alloc] initWithTitle:@"Play" action:@selector(terminate:) keyEquivalent:@"x"];
    bare.keyEquivalentModifierMask = 0;
    ASSERT_EQ(bare.keyEquivalentModifierMask, 0);
    NSMenuItem *empty = [[NSMenuItem alloc] init];
    ASSERT_EQ(empty.keyEquivalentModifierMask, NSEventModifierFlagCommand);
    NSMenuItem *added = [[[NSMenu alloc] initWithTitle:@"m"] addItemWithTitle:@"A" action:NULL keyEquivalent:@"a"];
    ASSERT_EQ(added.keyEquivalentModifierMask, NSEventModifierFlagCommand);
}

/* The default mask makes the key an accelerator with Control; the bare letter does nothing, and an item the program
   gave the mask 0 is not run by that letter typed in a text field either */
static void test_plain_letters_do_not_run_items_while_typing(void) {
    [NSApplication sharedApplication];
    EditKeyTarget *target = [EditKeyTarget new];
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"Test" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Test"];
    NSMenuItem *defaultItem = [menu addItemWithTitle:@"Default" action:@selector(fire:) keyEquivalent:@"j"];
    defaultItem.keyEquivalentModifierMask = NSEventModifierFlagControl;
    defaultItem.target = target;
    NSMenuItem *bareItem = [menu addItemWithTitle:@"Bare" action:@selector(fire:) keyEquivalent:@"z"];
    bareItem.keyEquivalentModifierMask = 0;
    bareItem.target = target;
    root.submenu = menu;
    [mainMenu addItem:root];
    NSApp.mainMenu = mainMenu;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    NSTextField *field = [NSTextField textFieldWithString:@"abc"];
    field.frame = NSMakeRect(10, 60, 200, 24);
    [content addSubview:field];
    EditFocusView *plain = [[EditFocusView alloc] initWithFrame:NSMakeRect(10, 100, 100, 50)];
    [content addSubview:plain];
    NSWindow *window = edit_window(content);
    [window makeFirstResponder:field];
    pump(5);
    ASSERT_TRUE(window.firstResponder == field);
    GtkWidget *win = [window _gtkWindowWidget];

    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_j, 44, 0));
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_z, 52, 0));
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_J, 44, GDK_SHIFT_MASK));
    ASSERT_EQ(target.count, 0);

    /* the default mask: Control+J runs the item, also with a text field focused (Control+X, C, V, A are the
       field's own editing keys, Control+Z its undo) */
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_j, 44, GDK_CONTROL_MASK));
    ASSERT_EQ(target.count, 1);
    _cr_gtk_test_window_key(win, GDK_KEY_z, 52, GDK_CONTROL_MASK); /* the bare item is not Control+Z */
    ASSERT_EQ(target.count, 1);

    /* with no text being edited the bare key runs the item whose mask is 0, and only that one */
    ASSERT_TRUE([window makeFirstResponder:plain]);
    pump(5);
    ASSERT_TRUE(window.firstResponder == plain);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_j, 44, 0));
    ASSERT_EQ(target.count, 1);
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_z, 52, 0));
    ASSERT_EQ(target.count, 2);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_Z, 52, GDK_SHIFT_MASK));
    ASSERT_EQ(target.count, 2);
    /* a disabled item does not take the key */
    bareItem.enabled = NO;
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_z, 52, 0));
    ASSERT_EQ(target.count, 2);
    bareItem.enabled = YES;
    /* typing in the field again: nothing */
    ASSERT_TRUE([window makeFirstResponder:field]);
    pump(5);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_z, 52, 0));
    ASSERT_EQ(target.count, 2);

    NSApp.mainMenu = nil;
    [window close];
    pump(3);
}

/* A player's menu: Previous, Play, Pause, Stop, Next, Random on z x c v b n and Delete on Backspace, all with no
   modifier, and Copy on Command+C. Typing in a text field or a text view reaches the field: no item runs, not for a
   letter, not for Backspace or Delete, not for Shift and a letter. With a first responder which takes no text the
   items run. Command+C stays the field's own copy; another Command key still runs its item. */
static void test_plain_key_items_stay_out_of_text_inputs(void) {
    [NSApplication sharedApplication];
    EditKeyTarget *target = [EditKeyTarget new];
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"Playback" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Playback"];
    NSString *letters = @"zxcvbn";
    for (NSUInteger i = 0; i < letters.length; i++) {
        NSMenuItem *item = [menu addItemWithTitle:[NSString stringWithFormat:@"Item %c", (char)[letters characterAtIndex:i]]
                                           action:@selector(fire:)
                                    keyEquivalent:[letters substringWithRange:NSMakeRange(i, 1)]];
        item.keyEquivalentModifierMask = 0;
        item.target = target;
    }
    NSMenuItem *del = [menu addItemWithTitle:@"Delete" action:@selector(fire:) keyEquivalent:@"\b"];
    del.keyEquivalentModifierMask = 0;
    del.target = target;
    NSMenuItem *copyItem = [menu addItemWithTitle:@"Copy Item" action:@selector(fire:) keyEquivalent:@"k"];
    copyItem.keyEquivalentModifierMask = NSEventModifierFlagControl;
    copyItem.target = target;
    root.submenu = menu;
    [mainMenu addItem:root];
    NSApp.mainMenu = mainMenu;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    NSTextField *field = [NSTextField textFieldWithString:@"abc"];
    field.frame = NSMakeRect(10, 150, 200, 24);
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(10, 60, 200, 60)];
    text.string = @"abc def";
    EditFocusView *plain = [[EditFocusView alloc] initWithFrame:NSMakeRect(220, 10, 80, 40)];
    [content addSubview:field];
    [content addSubview:text];
    [content addSubview:plain];
    NSWindow *window = edit_window(content);
    GtkWidget *win = [window _gtkWindowWidget];

    static const struct { guint keyval; guint keycode; } plainKeys[] = {
        { GDK_KEY_z, 52 }, { GDK_KEY_x, 53 }, { GDK_KEY_c, 54 }, { GDK_KEY_v, 55 }, { GDK_KEY_b, 56 },
        { GDK_KEY_n, 57 }, { GDK_KEY_BackSpace, 22 }, { GDK_KEY_Delete, 119 }, { GDK_KEY_space, 65 },
    };
    NSArray<NSResponder *> *inputs = @[ field, text ];
    for (NSResponder *input in inputs) {
        ASSERT_TRUE([window makeFirstResponder:input]);
        pump(5);
        ASSERT_TRUE(window.firstResponder == input);
        for (size_t i = 0; i < sizeof(plainKeys) / sizeof(plainKeys[0]); i++) {
            ASSERT_TRUE(!_cr_gtk_test_window_key(win, plainKeys[i].keyval, plainKeys[i].keycode, 0));
            ASSERT_TRUE(!_cr_gtk_test_window_key(win, plainKeys[i].keyval, plainKeys[i].keycode, GDK_SHIFT_MASK));
        }
        ASSERT_EQ(target.count, 0);
        /* the modified key which is no editing key of the field runs its item, Copy is the field's */
        ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_c, 54, GDK_CONTROL_MASK));
        ASSERT_EQ(target.count, 0);
        ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_k, 45, GDK_CONTROL_MASK));
        ASSERT_EQ(target.count, 1);
        target.count = 0;
    }

#if CR_GTK == 3
    /* the text itself: Delete removes the selection of the field, no item runs (GTK 4 has the key in the text
       widget's own controller, which the test helper does not reach) */
    ASSERT_TRUE([window makeFirstResponder:field]);
    field.stringValue = @"abc"; /* (the keys above may have typed into it) */
    pump(5);
    select_region(field, 0, 3);
    _cr_gtk_test_window_key(win, GDK_KEY_Delete, 119, 0);
    ASSERT_STR_EQ([field.stringValue UTF8String], "");
    ASSERT_EQ(target.count, 0);
#endif

    /* a first responder which takes no text: every item runs */
    ASSERT_TRUE([window makeFirstResponder:plain]);
    pump(5);
    ASSERT_TRUE(window.firstResponder == plain);
    int expected = 0;
    for (size_t i = 0; i < 8; i++) { /* z x c v b n BackSpace Delete */
        ASSERT_TRUE(_cr_gtk_test_window_key(win, plainKeys[i].keyval, plainKeys[i].keycode, 0));
        expected++;
        ASSERT_EQ(target.count, expected);
    }
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_Z, 52, GDK_SHIFT_MASK));
    ASSERT_EQ(target.count, expected);
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_k, 45, GDK_CONTROL_MASK));
    ASSERT_EQ(target.count, expected + 1);

    NSApp.mainMenu = nil;
    [window close];
    pump(3);
}

/* Select all, copy, paste elsewhere, cut, delete: through the responder chain from the first responder, as the Edit
   menu sends them */
static void test_edit_actions_on_text_fields(void) {
    [NSApplication sharedApplication];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    NSTextField *field = [NSTextField textFieldWithString:@"hello world"];
    field.frame = NSMakeRect(10, 110, 200, 24);
    NSTextField *other = [NSTextField textFieldWithString:@""];
    other.frame = NSMakeRect(10, 60, 200, 24);
    NSTextField *label = [NSTextField labelWithString:@"label"];
    label.frame = NSMakeRect(10, 10, 200, 24);
    [content addSubview:field];
    [content addSubview:other];
    [content addSubview:label];
    NSWindow *window = edit_window(content);

    [window makeFirstResponder:field];
    pump(5);
    ASSERT_TRUE(window.firstResponder == field);
    ASSERT_TRUE([NSApp targetForAction:@selector(copy:)] == field);
    ASSERT_TRUE([NSApp targetForAction:@selector(selectAll:)] == field);

    /* no selection: Select All is available, Cut and Copy are not */
    select_region(field, 3, 3);
    ASSERT_TRUE(item_valid(field, @selector(selectAll:)));
    ASSERT_TRUE(!item_valid(field, @selector(copy:)));
    ASSERT_TRUE(!item_valid(field, @selector(cut:)));
    ASSERT_TRUE(!item_valid(field, @selector(delete:)));

    /* Select All */
    ASSERT_TRUE([NSApp sendAction:@selector(selectAll:) to:nil from:nil]);
    ASSERT_STR_EQ([selected_text(field) UTF8String], "hello world");
    ASSERT_TRUE(item_valid(field, @selector(copy:)));
    ASSERT_TRUE(item_valid(field, @selector(cut:)));
    ASSERT_TRUE(item_valid(field, @selector(delete:)));

    /* Copy, and Paste into the other field */
    ASSERT_TRUE([NSApp sendAction:@selector(copy:) to:nil from:nil]);
    ASSERT_STR_EQ([field.stringValue UTF8String], "hello world");
    ASSERT_TRUE(pump_until(^BOOL { return _cr_gtk_clipboard_has_text(); }));
    [window makeFirstResponder:other];
    pump(5);
    ASSERT_TRUE(window.firstResponder == other);
    ASSERT_TRUE(item_valid(other, @selector(paste:)));
    ASSERT_TRUE([NSApp sendAction:@selector(paste:) to:nil from:nil]);
    ASSERT_TRUE(pump_until(^BOOL { return [other.stringValue isEqualToString:@"hello world"]; }));
    ASSERT_STR_EQ([field.stringValue UTF8String], "hello world");

    /* Cut takes the selection away and puts it on the clipboard */
    [window makeFirstResponder:field];
    pump(5);
    select_region(field, 0, 6);
    ASSERT_TRUE([NSApp sendAction:@selector(cut:) to:nil from:nil]);
    ASSERT_STR_EQ([field.stringValue UTF8String], "world");
    [window makeFirstResponder:other];
    pump(5);
    select_region(other, 11, 11);
    ASSERT_TRUE([NSApp sendAction:@selector(paste:) to:nil from:nil]);
    ASSERT_TRUE(pump_until(^BOOL { return [other.stringValue isEqualToString:@"hello worldhello "]; }));

    /* Delete takes the selection away without the clipboard */
    [window makeFirstResponder:field];
    pump(5);
    select_region(field, 0, 1);
    ASSERT_TRUE([NSApp sendAction:@selector(delete:) to:nil from:nil]);
    ASSERT_STR_EQ([field.stringValue UTF8String], "orld");

    /* a field which cannot be edited: Copy works, Cut, Paste and Delete are not available */
    field.editable = NO;
    select_region(field, 0, 4);
    ASSERT_TRUE(item_valid(field, @selector(copy:)));
    ASSERT_TRUE(!item_valid(field, @selector(cut:)));
    ASSERT_TRUE(!item_valid(field, @selector(paste:)));
    ASSERT_TRUE(!item_valid(field, @selector(delete:)));
    [NSApp sendAction:@selector(cut:) to:nil from:nil];
    ASSERT_STR_EQ([field.stringValue UTF8String], "orld");
    field.editable = YES;

    /* an empty field has nothing to select; the others do not use the Edit menu's items */
    other.stringValue = @"";
    ASSERT_TRUE(!item_valid(other, @selector(selectAll:)));
    ASSERT_TRUE(!item_valid(label, @selector(selectAll:)));
    ASSERT_TRUE(!item_valid(label, @selector(copy:)));
    ASSERT_TRUE(item_valid(field, @selector(performClick:)));

    /* a field which is not the first responder is not the target of Select All (the views are not searched for it) */
    [window makeFirstResponder:nil];
    pump(5);
    ASSERT_TRUE([NSApp targetForAction:@selector(selectAll:)] != field);
    ASSERT_TRUE([NSApp targetForAction:@selector(selectAll:)] != other);
    ASSERT_TRUE([NSApp targetForAction:@selector(selectAll:)] != label);

    [window close];
    pump(3);
}

/* The same for a text view */
static void test_edit_actions_on_text_views(void) {
    [NSApplication sharedApplication];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(10, 10, 200, 100)];
    text.string = @"abc def";
    [content addSubview:text];
    NSWindow *window = edit_window(content);
    [window makeFirstResponder:text];
    pump(5);
    ASSERT_TRUE(window.firstResponder == text);
    ASSERT_TRUE([NSApp targetForAction:@selector(paste:)] == text);

    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([text _gtkWidget]));
    GtkTextIter start, end;
    gtk_text_buffer_get_start_iter(buf, &start);
    gtk_text_buffer_place_cursor(buf, &start);
    ASSERT_TRUE(!item_valid(text, @selector(copy:)));
    ASSERT_TRUE(!item_valid(text, @selector(cut:)));
    ASSERT_TRUE(item_valid(text, @selector(selectAll:)));

    ASSERT_TRUE([NSApp sendAction:@selector(selectAll:) to:nil from:nil]);
    ASSERT_TRUE(gtk_text_buffer_get_has_selection(buf));
    ASSERT_TRUE(item_valid(text, @selector(copy:)));
    ASSERT_TRUE(item_valid(text, @selector(cut:)));
    ASSERT_TRUE([NSApp sendAction:@selector(cut:) to:nil from:nil]);
    ASSERT_STR_EQ([text.string UTF8String], "");
    ASSERT_TRUE(!item_valid(text, @selector(selectAll:)));
    ASSERT_TRUE(pump_until(^BOOL { return _cr_gtk_clipboard_has_text(); }));
    ASSERT_TRUE(item_valid(text, @selector(paste:)));
    ASSERT_TRUE([NSApp sendAction:@selector(paste:) to:nil from:nil]);
    ASSERT_TRUE(pump_until(^BOOL { return [text.string isEqualToString:@"abc def"]; }));
    (void)end;

    [window close];
    pump(3);
}

void run_edit_action_tests(void) {
    RUN_TEST(test_menu_item_default_modifier_mask_is_command);
    RUN_TEST(test_plain_letters_do_not_run_items_while_typing);
    RUN_TEST(test_plain_key_items_stay_out_of_text_inputs);
    RUN_TEST(test_edit_actions_on_text_fields);
    RUN_TEST(test_edit_actions_on_text_views);
}
