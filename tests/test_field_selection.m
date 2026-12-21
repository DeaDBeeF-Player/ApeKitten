/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The selected text of a text field, as measured in AppKit: the selection belongs to the field editor, which only the
 * first responder has, so a field which is not editable (but selectable) and one which is editable show a selection
 * only while they have the focus; the selection is drawn in the accent colour at 35 % on the background with the text
 * keeping its colour (NSColor.selectedTextBackgroundColor), grey in a window which is not active
 * (NSColor.unemphasizedSelectedTextBackgroundColor), the same in an editable field and in a selectable one. A
 * disabled field cannot be selected at all. The colours are drawn by GTK (the native EDIT of Windows keeps the
 * colours of the system, which the program cannot change, and hides its selection without the focus by itself).
 * Suite "fieldselection" (--suite=fieldselection), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "render_view.h"
#import "test_harness.h"
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

@interface NSTextField (FieldSelectionTest)
- (void)selectAll:(id)sender;
@end

static void pump_ms(int ms) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop((unsigned)ms);
#else
    for (int i = 0; i < ms; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* The selected range of the field's text, length 0 when none */
static NSRange selection_of(NSTextField *field) {
#ifdef _WIN32
    _CRWin32Control *control = (_CRWin32Control *)_cr_win32_view([field _peer]);
    DWORD from = 0, to = 0;
    SendMessageW(control->hwnd, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    return NSMakeRange(from, to - from);
#else
    gint start = 0, end = 0;
    GtkWidget *entry = [field _gtkWidget];
    if (!GTK_IS_EDITABLE(entry) || !gtk_editable_get_selection_bounds(GTK_EDITABLE(entry), &start, &end)) {
        return NSMakeRange(0, 0);
    }
    return NSMakeRange((NSUInteger)start, (NSUInteger)(end - start));
#endif
}

typedef struct {
    NSWindow *window;
    NSTextField *readOnly, *editable, *disabled, *other;
    NSTableView *table;
} FieldsFixture;

@interface FieldsData : NSObject <NSTableViewDataSource>
@end
@implementation FieldsData
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 2; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return @"row"; }
@end

static FieldsFixture make_fields(void) {
    render_prepare_colours();
    FieldsFixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 260, 170) styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered defer:NO];
    f.window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 170)];
    f.window.contentView = content;
    NSString *text = @"Selected text in a field which is long";
    f.readOnly = [NSTextField textFieldWithString:text];
    f.readOnly.editable = NO;
    f.readOnly.selectable = YES;
    f.editable = [NSTextField textFieldWithString:text];
    f.disabled = [NSTextField textFieldWithString:text];
    f.disabled.enabled = NO;
    f.other = [NSTextField textFieldWithString:@"other"];
    NSTextField *all[] = { f.readOnly, f.editable, f.disabled, f.other };
    for (int i = 0; i < 4; i++) {
        all[i].frame = NSMakeRect(10, 130 - i * 36, 140, 24);
        [content addSubview:all[i]];
    }
    static FieldsData *data; /* (a table does not own its data source) */
    if (!data) data = [FieldsData new];
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(160, 10, 90, 60)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    column.width = 80;
    [f.table addTableColumn:column];
    f.table.dataSource = data;
    [content addSubview:f.table];
    render_make_key(f.window);
    pump_ms(100);
    return f;
}

/* The selection is there while the field is the first responder, and gone after another field takes the focus: of a
   field which is not editable, of an editable one, and a selection made with a program's call */
static void test_selection_ends_with_the_focus(void) {
    FieldsFixture f = make_fields();
    NSTextField *fields[] = { f.readOnly, f.editable };
    for (int i = 0; i < 2; i++) {
        NSTextField *field = fields[i];
        ASSERT_TRUE([f.window makeFirstResponder:field]);
        pump_ms(60);
        [field selectAll:nil];
        pump_ms(60);
        ASSERT_EQ(selection_of(field).length, field.stringValue.length);
        /* (a toolkit may clear the selection when another text takes the focus: also to a list, as a click in a table) */
        for (int target = 0; target < 2; target++) {
            if (target) {
                ASSERT_TRUE([f.window makeFirstResponder:field]);
                pump_ms(60);
                [field selectAll:nil];
                pump_ms(60);
                ASSERT_EQ(selection_of(field).length, field.stringValue.length);
            }
            ASSERT_TRUE([f.window makeFirstResponder:target ? (NSResponder *)f.table : (NSResponder *)f.other]);
            pump_ms(60);
            ASSERT_EQ(selection_of(field).length, 0);
        }
    }
    [f.window close];
}

@interface FieldEditingCounter : NSObject
@property (nonatomic) int began, ended;
@end
@implementation FieldEditingCounter
- (void)began:(NSNotification *)n { (void)n; self.began++; }
- (void)ended:(NSNotification *)n { (void)n; self.ended++; }
@end

@interface NSSearchField (FieldSelectionTest)
- (void)_searchTextChanged;
@end

/* A search field is a text field too (the media library's, the playlist search): its selection ends with its focus
   (a click in the playlist), and it ends editing then, after it began with the first change of its text (N217) */
static void test_search_field_selection_ends_with_the_focus(void) {
    render_prepare_colours();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 260, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 100)];
    window.contentView = content;
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, 60, 200, 24)];
    search.stringValue = @"Selected search text";
    NSTextField *other = [NSTextField textFieldWithString:@"other"];
    other.frame = NSMakeRect(10, 20, 140, 24);
    [content addSubview:search];
    [content addSubview:other];
    render_make_key(window);
    pump_ms(100);
    FieldEditingCounter *counter = [FieldEditingCounter new];
    [[NSNotificationCenter defaultCenter] addObserver:counter selector:@selector(began:)
                                                 name:NSControlTextDidBeginEditingNotification object:search];
    [[NSNotificationCenter defaultCenter] addObserver:counter selector:@selector(ended:)
                                                 name:NSControlTextDidEndEditingNotification object:search];
    for (int round = 0; round < 2; round++) {
        ASSERT_TRUE([window makeFirstResponder:search]);
        pump_ms(60);
        [search _searchTextChanged]; /* (the user typed) */
        [search selectAll:nil];
        pump_ms(60);
        ASSERT_EQ(selection_of(search).length, search.stringValue.length);
        ASSERT_EQ(counter.began, round + 1);
        ASSERT_EQ(counter.ended, round);
        ASSERT_TRUE([window makeFirstResponder:other]);
        pump_ms(60);
        ASSERT_EQ(selection_of(search).length, 0);
        ASSERT_EQ(counter.ended, round + 1);
    }
    [[NSNotificationCenter defaultCenter] removeObserver:counter];
    [window close];
}

#ifndef _WIN32

/* The colour of the selection: the most common colour in the field's rectangle (the text is long enough to fill it) */
static unsigned selection_colour(NSTextField *field, unsigned *strongestInk) {
    CRRender r = render_view(field);
    int x0 = 6, x1 = r.width - 6, y0 = 4, y1 = r.height - 4;
    unsigned best = 0;
    int bestCount = 0;
    int y = r.height / 2; /* (the rows near the edges are the field's background) */
    for (int x = x0; x < x1; x++) {
        unsigned p = render_pixel(r, x, y);
        int count = 0;
        for (int xx = x0; xx < x1; xx++) {
            if (render_colour_distance(render_pixel(r, xx, y), p) < 6) count++;
        }
        if (count > bestCount) {
            bestCount = count;
            best = p;
        }
    }
    if (strongestInk) *strongestInk = render_strongest_ink(r, NSMakeRect(x0, y0, x1 - x0, y1 - y0));
    render_free(r);
    return best;
}

static unsigned rgb_of(NSColor *colour) {
    CGFloat r, g, b, a;
    [[colour colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] getRed:&r green:&g blue:&b alpha:&a];
    return ((unsigned)lround(r * 255) << 16) | ((unsigned)lround(g * 255) << 8) | (unsigned)lround(b * 255);
}

/* Selected, with the focus, in an active window: the tinted accent colour, and the text black on it, the same in the
   editable field and the selectable one; not selected (the background) in the disabled one */
static void test_selection_colour_in_an_active_window(void) {
    FieldsFixture f = make_fields();
    unsigned background = selection_colour(f.other, NULL);
    NSTextField *fields[] = { f.readOnly, f.editable };
    unsigned seen[2];
    for (int i = 0; i < 2; i++) {
        ASSERT_TRUE([f.window makeFirstResponder:fields[i]]);
        pump_ms(60);
        [fields[i] selectAll:nil];
        pump_ms(300); /* (a theme may fade from one colour to the other) */
        unsigned ink = 0;
        seen[i] = selection_colour(fields[i], &ink);
        unsigned expected = rgb_of(NSColor.selectedTextBackgroundColor);        ASSERT_TRUE(render_colour_distance(seen[i], expected) < 40);
        ASSERT_TRUE(render_colour_distance(seen[i], background) > 40);
        ASSERT_TRUE(render_luminance(ink) < 0.4); /* (not the white of GTK's own selection) */
        ASSERT_TRUE(render_luminance(seen[i]) > 0.5); /* (a light tint, not the accent colour itself) */
    }
    ASSERT_TRUE(render_colour_distance(seen[0], seen[1]) < 6);
    /* a disabled field cannot take the focus and shows none */
    ASSERT_TRUE(![f.window makeFirstResponder:f.disabled] || selection_of(f.disabled).length == 0);
    ASSERT_TRUE(render_colour_distance(selection_colour(f.disabled, NULL), rgb_of(NSColor.selectedTextBackgroundColor)) > 40);
    [f.window close];
}

/* In a window which is not active the selection is grey, with the text colour the same */
static void test_selection_colour_in_an_inactive_window(void) {
    FieldsFixture f = make_fields();
    NSTextField *fields[] = { f.readOnly, f.editable };
    for (int i = 0; i < 2; i++) {
        ASSERT_TRUE([f.window makeFirstResponder:fields[i]]);
        pump_ms(60);
        [fields[i] selectAll:nil];
        pump_ms(60);
        if (!_cr_gtk_test_window_focus_change([f.window _gtkWindowWidget], FALSE)) break; /* (GTK 4: no way to send it) */
        /* (the window manager's window state, which makes the window and what is in it "backdrop", does not come
           either) */
        gtk_widget_set_state_flags([f.window _gtkWindowWidget], GTK_STATE_FLAG_BACKDROP, FALSE);
        pump_ms(300);
        unsigned ink = 0;
        unsigned seen = selection_colour(fields[i], &ink);
        unsigned expected = rgb_of(NSColor.unemphasizedSelectedTextBackgroundColor);        ASSERT_TRUE(render_colour_distance(seen, expected) < 40);
        ASSERT_TRUE(render_colour_distance(seen, rgb_of(NSColor.selectedTextBackgroundColor)) > 20);
        ASSERT_TRUE(fabs((double)((seen >> 8) & 255) - (double)(seen & 255)) < 12); /* grey, not the accent colour */
        ASSERT_TRUE(render_luminance(ink) < 0.4);
        /* leaving the window did not take the selection away (it is back with the window) */
        ASSERT_EQ(selection_of(fields[i]).length, fields[i].stringValue.length);
        gtk_widget_unset_state_flags([f.window _gtkWindowWidget], GTK_STATE_FLAG_BACKDROP);
        render_make_key(f.window);
        pump_ms(60);
    }
    [f.window close];
}

#endif /* !_WIN32 */

void run_field_selection_tests(void) {
    RUN_TEST(test_selection_ends_with_the_focus);
    RUN_TEST(test_search_field_selection_ends_with_the_focus);
#ifndef _WIN32
    RUN_TEST(test_selection_colour_in_an_active_window);
    RUN_TEST(test_selection_colour_in_an_inactive_window);
#endif
}
