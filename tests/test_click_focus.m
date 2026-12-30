/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Which views take the keyboard focus (the first responder) by a mouse click, and which are Tab stops, as in AppKit:
 *  - a plain NSView subclass which does not override -acceptsFirstResponder (a custom tab strip) leaves
 *    the first responder and the GTK focus where they are when it is clicked, and is not a Tab stop;
 *  - a view which accepts the first responder takes it by a click;
 *  - push controls (buttons, checkboxes, radio buttons, popup buttons, segmented controls, sliders) do not take the
 *    focus by a click, unless a subclass overrides -acceptsFirstResponder, but they are Tab stops, as GTK's are;
 *    -makeFirstResponder: gives them the focus too;
 *  - text fields take it as before.
 * The clicks are real (the X server presses the button: GTK 3 on X11); GTK 4 has no such API, there the clicks on the
 * views are the gesture's signals, and for the native controls the GTK property which a click would use is checked.
 * Suite "clickfocus" (--suite=clickfocus).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    cr_test_pump_steps_until_quiet(iterations, 1000);
}

/* a view which accepts the first responder, like the content view of a list */
@interface CFFocusView : NSView
@property (nonatomic) int downs;
@end
@implementation CFFocusView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)mouseDown:(NSEvent *)event { (void)event; self.downs++; }
@end

/* a plain view which handles mouseDown: and does not accept the first responder, like the tab strip */
@interface CFPlainView : NSView
@property (nonatomic) int downs;
@end
@implementation CFPlainView
- (void)mouseDown:(NSEvent *)event { (void)event; self.downs++; }
@end

/* a view which the keyboard may focus and a click must not: as in AppKit it sees the click in -[NSApp currentEvent] while
   it is asked whether it accepts the first responder */
@interface CFKeyboardOnlyView : CFPlainView
@end
@implementation CFKeyboardOnlyView
- (BOOL)acceptsFirstResponder { return NSApp.currentEvent.type != NSEventTypeLeftMouseDown; }
@end

/* a button which opts in */
@interface CFFocusButton : NSButton
@end
@implementation CFFocusButton
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface CFTarget : NSObject
@property (nonatomic) int actions;
- (void)act:(id)sender;
@end
@implementation CFTarget
- (void)act:(id)sender { (void)sender; self.actions++; }
@end

typedef struct {
    __unsafe_unretained NSWindow *window;
    __unsafe_unretained CFFocusView *focused;
    __unsafe_unretained CFPlainView *plain;
    __unsafe_unretained CFFocusView *other;
    __unsafe_unretained NSButton *button;
    __unsafe_unretained NSTextField *field;
} CFFixture;

static CFFixture g_fx;
static NSMutableArray *g_keep;

static NSWindow *make_window(NSArray<NSView *> *views) {
    [NSApplication sharedApplication];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 300)];
    for (NSView *v in views) [root addSubview:v];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 480, 300)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump(60);
    return window;
}

static CFFixture fixture(void) {
    g_keep = [NSMutableArray array];
    CFFocusView *focused = [[CFFocusView alloc] initWithFrame:NSMakeRect(10, 150, 120, 100)];
    CFPlainView *plain = [[CFPlainView alloc] initWithFrame:NSMakeRect(140, 150, 100, 100)];
    CFFocusView *other = [[CFFocusView alloc] initWithFrame:NSMakeRect(250, 150, 100, 100)];
    NSButton *button = [NSButton buttonWithTitle:@"Push" target:nil action:nil];
    button.frame = NSMakeRect(10, 100, 100, 30);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(130, 100, 120, 24)];
    NSWindow *window = make_window(@[ focused, plain, other, button, field ]);
    [g_keep addObjectsFromArray:@[ window, focused, plain, other, button, field ]];
    CFFixture f = { window, focused, plain, other, button, field };
    g_fx = f;
    return f;
}

static GtkWidget *top_of(NSView *v) { return _cr_gtk_toplevel([v _gtkWidget]); }

/* a real click in the middle of a view (GTK 3 on X11); NO if there is no real pointer */
static BOOL click_view(NSView *v) {
    GtkWidget *w = [v _gtkWidget];
    GtkWidget *top = top_of(v);
    if (!_cr_gtk_test_real_pointer_available(top)) return NO;
#if CR_GTK == 3
    double x, y, ww, hh;
    if (!_cr_gtk_test_bounds(w, top, &x, &y, &ww, &hh)) return NO;
    _cr_gtk_test_real_move(top, x + ww / 2, y + hh / 2);
    pump(10);
    _cr_gtk_test_real_button(top, TRUE);
    pump(10);
    _cr_gtk_test_real_button(top, FALSE);
    pump(20);
    return YES;
#else
    (void)w;
    return NO;
#endif
}

/* a click on a custom view: the real one on GTK 3, the gesture's signals on GTK 4 */
static void click_custom(NSView *v) {
    if (click_view(v)) return;
#if CR_GTK == 4
    double x, y, w, h;
    GtkWidget *wd = [v _gtkWidget];
    _cr_gtk_test_bounds(wd, wd, &x, &y, &w, &h);
    _cr_gtk_test_press(wd, w / 2, h / 2, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(wd, w / 2, h / 2, GDK_BUTTON_PRIMARY, 0);
    pump(20);
#endif
}

static BOOL gtk_focus_in(NSView *v) { return _cr_gtk_focus_within([v _gtkWidget]); }

static BOOL widget_focusable(GtkWidget *w) {
#if CR_GTK == 3
    return gtk_widget_get_can_focus(w);
#else
    return gtk_widget_get_focusable(w);
#endif
}

static BOOL gtk_can_take_focus(NSView *v) { return widget_focusable([v _gtkWidget]); }

static BOOL widget_focus_on_click(GtkWidget *w) { return gtk_widget_get_focus_on_click(w); }

/* --- views --- */

static void test_a_view_which_refuses_clicks_is_still_focused_by_keyboard(void) {
    CFFixture f = fixture();
    CFKeyboardOnlyView *view = [[CFKeyboardOnlyView alloc] initWithFrame:NSMakeRect(360, 150, 100, 100)];
    [f.window.contentView addSubview:view];
    pump(30);
    ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
    pump(20);
    click_custom(view);
    ASSERT_EQ(view.downs, 1);
    ASSERT_TRUE(f.window.firstResponder == f.focused);
    ASSERT_TRUE(gtk_focus_in(f.focused));
    ASSERT_TRUE([f.window makeFirstResponder:view]);
    pump(20);
    ASSERT_TRUE(f.window.firstResponder == view);
    ASSERT_TRUE(gtk_focus_in(view));
    [f.window close];
}

static void test_click_on_a_plain_view_keeps_the_first_responder(void) {
    CFFixture f = fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
    pump(20);
    ASSERT_TRUE(gtk_focus_in(f.focused));
    click_custom(f.plain);
    ASSERT_EQ(f.plain.downs, 1); /* the view got the click */
    ASSERT_TRUE(f.window.firstResponder == f.focused);
    ASSERT_TRUE(gtk_focus_in(f.focused));
    [f.window orderOut:nil];
}

static void test_click_on_a_plain_view_does_not_take_the_focus_from_nothing(void) {
    CFFixture f = fixture();
    ASSERT_TRUE([f.window makeFirstResponder:nil]);
    pump(20);
    click_custom(f.plain);
    ASSERT_EQ(f.plain.downs, 1);
    ASSERT_TRUE(f.window.firstResponder != f.plain);
    ASSERT_TRUE(!gtk_focus_in(f.plain));
    [f.window orderOut:nil];
}

static void test_click_on_a_view_which_accepts_the_first_responder_takes_it(void) {
    CFFixture f = fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
    pump(20);
    click_custom(f.other);
    ASSERT_EQ(f.other.downs, 1);
    ASSERT_TRUE(f.window.firstResponder == f.other);
    ASSERT_TRUE(gtk_focus_in(f.other));
    ASSERT_TRUE(!gtk_focus_in(f.focused));
    [f.window orderOut:nil];
}

static void test_a_plain_view_is_not_a_tab_stop(void) {
    CFFixture f = fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
    [f.window selectNextKeyView:nil];
    ASSERT_TRUE(f.window.firstResponder != f.plain);
    [f.window selectNextKeyView:nil];
    ASSERT_TRUE(f.window.firstResponder != f.plain);
    [f.window selectPreviousKeyView:nil];
    ASSERT_TRUE(f.window.firstResponder != f.plain);
    [f.window orderOut:nil];
}

/* --- controls --- */

static void test_click_on_a_button_keeps_the_first_responder(void) {
    CFFixture f = fixture();
    CFTarget *t = [CFTarget new];
    f.button.target = t;
    f.button.action = @selector(act:);
    ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
    pump(20);
    ASSERT_TRUE(!widget_focus_on_click([f.button _gtkWidget])); /* what a click would need, on both backends */
    if (click_view(f.button)) {
        ASSERT_EQ(t.actions, 1); /* the click still presses it */
        ASSERT_TRUE(f.window.firstResponder == f.focused);
        ASSERT_TRUE(gtk_focus_in(f.focused));
        ASSERT_TRUE(!gtk_focus_in(f.button));
    }
    [f.window orderOut:nil];
}

static void test_other_push_controls_do_not_take_the_focus_by_a_click(void) {
    [NSApplication sharedApplication];
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:nil action:nil];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Radio" target:nil action:nil];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 24) pullsDown:NO];
    [popup addItemWithTitle:@"One"];
    NSSegmentedControl *segs = [NSSegmentedControl segmentedControlWithLabels:@[ @"A", @"B" ]
                                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                       target:nil action:nil];
    NSSlider *slider = [NSSlider sliderWithValue:5 minValue:0 maxValue:10 target:nil action:nil];
    for (NSView *v in @[ check, radio, popup, slider ]) {
        ASSERT_TRUE(!widget_focus_on_click([v _gtkWidget]));
    }
    GtkWidget *segment = _cr_gtk_test_find_type([segs _gtkWidget], GTK_TYPE_TOGGLE_BUTTON);
    ASSERT_TRUE(segment != NULL);
    ASSERT_TRUE(!widget_focus_on_click(segment));
    check.frame = NSMakeRect(10, 260, 200, 24);
    radio.frame = NSMakeRect(10, 220, 200, 24);
    popup.frame = NSMakeRect(10, 170, 200, 30);
    segs.frame = NSMakeRect(10, 120, 200, 30);
    slider.frame = NSMakeRect(10, 70, 200, 30);
    CFFocusView *focused = [[CFFocusView alloc] initWithFrame:NSMakeRect(300, 10, 100, 100)];
    NSWindow *win = make_window(@[ check, radio, popup, segs, slider, focused ]);
    ASSERT_TRUE([win makeFirstResponder:focused]);
    pump(20);
    for (NSView *v in @[ check, radio, segs, slider ]) { /* (the list of the popup button would stay open) */
        if (!click_view(v)) break;
        ASSERT_STR_EQ([NSStringFromClass([win.firstResponder class]) UTF8String], "CFFocusView");
        ASSERT_TRUE(gtk_focus_in(focused));
    }
    [win orderOut:nil];
}

static void test_buttons_and_text_fields_are_tab_stops(void) {
    CFFixture f = fixture();
    for (NSView *stop in @[ f.button, f.field ]) {
        ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
        pump(20);
        BOOL reached = NO;
        for (int i = 0; i < 6 && !reached; i++) {
            [f.window selectNextKeyView:nil];
            reached = f.window.firstResponder == stop;
        }
        ASSERT_TRUE(reached);
    }
    [f.window orderOut:nil];
}

static void test_make_first_responder_still_focuses_a_button(void) {
    CFFixture f = fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.button]);
    ASSERT_TRUE(f.window.firstResponder == f.button);
    ASSERT_TRUE(gtk_focus_in(f.button));
    ASSERT_TRUE(!widget_focus_on_click([f.button _gtkWidget])); /* still not by a click afterwards */
    [f.window orderOut:nil];
}

static void test_a_button_subclass_which_accepts_the_first_responder_is_focusable(void) {
    [NSApplication sharedApplication];
    CFFocusButton *b = [CFFocusButton buttonWithTitle:@"Opt in" target:nil action:nil];
    CFFocusView *v = [[CFFocusView alloc] initWithFrame:NSMakeRect(0, 100, 100, 50)];
    b.frame = NSMakeRect(0, 0, 100, 30);
    ASSERT_TRUE(gtk_can_take_focus(b));
    NSWindow *win = make_window(@[ v, b ]);
    CFTarget *t = [CFTarget new];
    b.target = t;
    b.action = @selector(act:);
    ASSERT_TRUE([win makeFirstResponder:v]);
    BOOL reached = NO;
    for (int i = 0; i < 4 && !reached; i++) {
        [win selectNextKeyView:nil];
        reached = win.firstResponder == b;
    }
    ASSERT_TRUE(reached);
#if CR_GTK == 3
    /* Space and Return on the focused button press it */
    GtkWidget *w = _cr_gtk_toplevel([b _gtkWidget]);
    _cr_gtk_test_window_key(w, GDK_KEY_space, 65, 0);
    pump(100);
    ASSERT_EQ(t.actions, 1);
    _cr_gtk_test_window_key(w, GDK_KEY_Return, 36, 0);
    pump(100);
    ASSERT_EQ(t.actions, 2);
#endif
    [win orderOut:nil];
}

static void test_click_on_a_text_field_takes_the_focus(void) {
    CFFixture f = fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.focused]);
    pump(20);
    if (click_view(f.field)) {
        ASSERT_TRUE(gtk_focus_in(f.field));
        ASSERT_TRUE(f.window.firstResponder != f.focused);
    } else {
        ASSERT_TRUE([f.window makeFirstResponder:f.field]); /* GTK 4: the native entry is clicked by GTK itself */
        ASSERT_TRUE(gtk_focus_in(f.field));
    }
    [f.window orderOut:nil];
}

/* --- tables --- */

@interface CFRows : NSObject <NSTableViewDataSource>
@end
@implementation CFRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return 100; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView; (void)column;
    return [NSString stringWithFormat:@"row %d", (int)row];
}
@end

/* A table which is made the first responder has the keyboard focus of GTK too: Return goes to it, not to the field which
   had the focus. It stays scrolled where it is, its selection stays, and its window does not become the key one. */
static void test_a_table_made_the_first_responder_has_the_gtk_focus(void) {
    [NSApplication sharedApplication];
    CFTarget *target = [CFTarget new];
    CFRows *rows = [CFRows new];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 260, 200, 24)];
    field.target = target;
    field.action = @selector(act:);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 10, 300, 200)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    column.editable = NO;
    [table addTableColumn:column];
    table.dataSource = rows;
    scroll.documentView = table;
    NSWindow *window = make_window(@[ field, scroll ]);
    GtkWidget *top = top_of(field);
    _cr_gtk_test_window_focus_change(top, TRUE);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    [table scrollRowToVisible:60];
    pump(60);
    CGFloat y = scroll.documentVisibleRect.origin.y;
    ASSERT_TRUE(y > 100);

    for (int selected = 1; selected >= 0; selected--) {
        if (!selected) [table deselectAll:nil];
        ASSERT_TRUE([window makeFirstResponder:field]);
        pump(20);
        ASSERT_TRUE(gtk_focus_in(field));
        target.actions = 0;
        int before = 0;
#if CR_GTK == 3 /* (the test keys of GTK 4 do not reach the bindings of an entry) */
        _cr_gtk_test_window_key(top, GDK_KEY_Return, 36, 0);
        pump(20);
        ASSERT_EQ(target.actions, 1);
        before = 1;
#endif
        ASSERT_TRUE([window makeFirstResponder:table]);
        pump(20);
        ASSERT_TRUE(window.firstResponder == table);
        ASSERT_TRUE(gtk_focus_in(table));
        ASSERT_TRUE(!gtk_focus_in(field));
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, y, 0.5);
        _cr_gtk_test_window_key(top, GDK_KEY_Return, 36, 0);
        pump(20);
        ASSERT_EQ(target.actions, before);
        ASSERT_TRUE(window.firstResponder == table);
        ASSERT_EQ(table.selectedRow, selected ? 2 : -1);
        ASSERT_TRUE(fabs(scroll.documentVisibleRect.origin.y - y) < 0.5);
    }

    /* in a window which is not the key one */
    ASSERT_TRUE([window makeFirstResponder:field]);
    NSView *otherView = [[CFFocusView alloc] initWithFrame:NSMakeRect(10, 10, 100, 100)];
    NSWindow *other = make_window(@[ otherView ]);
    _cr_gtk_test_window_focus_change(top, FALSE);
    _cr_gtk_test_window_focus_change(top_of(otherView), TRUE);
    pump(20);
    NSWindow *key = NSApp.keyWindow;
    ASSERT_TRUE(key != window);
    ASSERT_TRUE([window makeFirstResponder:table]);
    pump(60);
    ASSERT_TRUE(NSApp.keyWindow == key);
    ASSERT_TRUE(!window.isKeyWindow);
    ASSERT_TRUE(window.firstResponder == table);
    ASSERT_TRUE(gtk_focus_in(table));
    ASSERT_TRUE(fabs(scroll.documentVisibleRect.origin.y - y) < 0.5);
    ASSERT_EQ(table.selectedRow, -1);
    [other orderOut:nil];
    [window orderOut:nil];
}

static GtkWidget *nth_toggle(GtkWidget *root, int n) {
    GtkWidget *c = _cr_gtk_first_child(root);
    for (int i = 0; c && i < n; i++) c = _cr_gtk_next_sibling(c);
    return c;
}

/* On GTK 3 turning the other segments off sent "clicked" for them, which were taken as clicks: the handlers called
   each other until the stack ended (a crash after a few clicks on a tab strip). One click = one action. */
static void test_clicking_segments_sends_one_action_each_and_does_not_recurse(void) {
    [NSApplication sharedApplication];
    CFTarget *t = [[CFTarget alloc] init];
    NSSegmentedControl *segs = [NSSegmentedControl segmentedControlWithLabels:@[ @"A", @"B", @"C" ]
                                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                       target:t action:@selector(act:)];
    segs.selectedSegment = 0;
    NSWindow *win = make_window(@[ segs ]);
    GtkWidget *box = [segs _gtkWidget];
    int order[] = { 1, 2, 1, 0, 2, 2, 0, 1, 0, 2 };
    int clicks = 0;
    for (size_t i = 0; i < sizeof order / sizeof order[0]; i++) {
        g_signal_emit_by_name(nth_toggle(box, order[i]), "clicked");
        clicks++;
        pump(5);
        ASSERT_EQ(segs.selectedSegment, order[i]);
        ASSERT_EQ(t.actions, clicks);
        int on = 0;
        for (int k = 0; k < 3; k++) {
            if (gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(nth_toggle(box, k)))) on++;
        }
        ASSERT_EQ(on, 1);
    }
    [win orderOut:nil];
}

/* The segments which the program turns on (and the others off, which GTK 3 sends "clicked" for) are not clicks: no
   action; a momentary control pops the clicked segment out again and sends one action, as AppKit */
static void test_segments_set_by_the_program_send_no_action(void) {
    [NSApplication sharedApplication];
    CFTarget *t = [[CFTarget alloc] init];
    NSSegmentedControl *segs = [NSSegmentedControl segmentedControlWithLabels:@[ @"A", @"B", @"C" ]
                                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                       target:t action:@selector(act:)];
    NSWindow *win = make_window(@[ segs ]);
    GtkWidget *box = [segs _gtkWidget];
    for (int i = 0; i < 6; i++) {
        segs.selectedSegment = i % 3;
        pump(5);
        ASSERT_EQ(segs.selectedSegment, i % 3);
        for (int k = 0; k < 3; k++) {
            ASSERT_EQ(gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(nth_toggle(box, k))) ? 1 : 0, k == i % 3);
        }
    }
    ASSERT_EQ(t.actions, 0);
    [win orderOut:nil];

    NSSegmentedControl *momentary = [NSSegmentedControl segmentedControlWithLabels:@[ @"+", @"-" ]
                                                                      trackingMode:NSSegmentSwitchTrackingMomentary
                                                                            target:t action:@selector(act:)];
    win = make_window(@[ momentary ]);
    box = [momentary _gtkWidget];
    g_signal_emit_by_name(nth_toggle(box, 1), "clicked");
    pump(5);
    ASSERT_EQ(t.actions, 1);
    ASSERT_EQ(momentary.selectedSegment, 1);
    ASSERT_TRUE(!gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(nth_toggle(box, 1))));
    g_signal_emit_by_name(nth_toggle(box, 0), "clicked");
    pump(5);
    ASSERT_EQ(t.actions, 2);
    ASSERT_EQ(momentary.selectedSegment, 0);
    [win orderOut:nil];
}

/* NSSegmentDistributionFillEqually: the segments share the width the control is given (the strip of a tab view) */
static void test_equal_segments_fill_the_width_of_the_control(void) {
    [NSApplication sharedApplication];
    NSSegmentedControl *segs = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 360, 24)];
    segs.segmentDistribution = NSSegmentDistributionFillEqually;
    segs.segmentCount = 3;
    for (NSInteger i = 0; i < 3; i++) [segs setLabel:@"Tab" forSegment:i];
    NSWindow *win = make_window(@[ segs ]);
    pump(50);
    GtkWidget *box = [segs _gtkWidget];
    int w[3], height = 0;
    for (int k = 0; k < 3; k++) _cr_gtk_test_size(nth_toggle(box, k), &w[k], &height);
    ASSERT_TRUE(w[0] + w[1] + w[2] >= 350);
    ASSERT_TRUE(w[0] >= 115 && abs(w[0] - w[1]) <= 1 && abs(w[1] - w[2]) <= 1);
    [win orderOut:nil];
}

void run_click_focus_tests(void) {
    RUN_TEST(test_click_on_a_plain_view_keeps_the_first_responder);
    RUN_TEST(test_a_view_which_refuses_clicks_is_still_focused_by_keyboard);
    RUN_TEST(test_click_on_a_plain_view_does_not_take_the_focus_from_nothing);
    RUN_TEST(test_click_on_a_view_which_accepts_the_first_responder_takes_it);
    RUN_TEST(test_a_plain_view_is_not_a_tab_stop);
    RUN_TEST(test_click_on_a_button_keeps_the_first_responder);
    RUN_TEST(test_other_push_controls_do_not_take_the_focus_by_a_click);
    RUN_TEST(test_buttons_and_text_fields_are_tab_stops);
    RUN_TEST(test_make_first_responder_still_focuses_a_button);
    RUN_TEST(test_a_button_subclass_which_accepts_the_first_responder_is_focusable);
    RUN_TEST(test_click_on_a_text_field_takes_the_focus);
    RUN_TEST(test_a_table_made_the_first_responder_has_the_gtk_focus);
    RUN_TEST(test_clicking_segments_sends_one_action_each_and_does_not_recurse);
    RUN_TEST(test_segments_set_by_the_program_send_no_action);
    RUN_TEST(test_equal_segments_fill_the_width_of_the_control);
}
