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
 * The edit of a table's cell over a selected row keeps the text colour of the edit (dark on its own background) with
 * the selection collapsed, in an active window and an inactive one.
 * Suite "fieldselection" (--suite=fieldselection), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "render_view.h"
#import "test_harness.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "../ApeKitten/AppKit/_CRControls.h"
#ifdef _WIN32
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

@interface NSTextField (FieldSelectionTest)
- (void)selectAll:(id)sender;
@end

/* Runs the main loop for a fixed time, with nothing to wait for: a pure flush of the frames, the focus and the
   repaint a call has queued, for a picture to be read after it, or for "nothing changed" (the caller says why). A
   result the test asserts is waited for with pump_until(). */
static void pump_idle(int ms) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop((unsigned)ms);
#else
    for (int i = 0; i < ms; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* Runs the main loop until the condition holds (up to 10 s, in steps of 5 ms: the three platforms run in parallel on a
   loaded machine) and returns whether it did; the caller asserts the result afterwards, so a timeout fails there with
   the real values */
static BOOL pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 2000; i++) {
        if (done()) return YES;
        pump_idle(5);
    }
    return done();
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

/* Whether the toolkit's widget of the field has the keyboard focus (the toolkit moves it a moment after
   makeFirstResponder:) */
static BOOL toolkit_focus_in(NSTextField *field) {
#ifdef _WIN32
    _CRWin32Control *control = (_CRWin32Control *)_cr_win32_view([field _peer]);
    return GetFocus() == control->hwnd;
#else
    GtkWidget *focused = gtk_window_get_focus(GTK_WINDOW([field.window _gtkWindowWidget]));
    GtkWidget *entry = [field _gtkWidget];
    /* (a GTK 4 entry keeps the focus in its inner text widget) */
    return focused && (focused == entry || gtk_widget_is_ancestor(focused, entry));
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
    pump_idle(100);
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
        pump_until(^BOOL { return toolkit_focus_in(field); });
        [field selectAll:nil];
        pump_until(^BOOL { return selection_of(field).length == field.stringValue.length; });
        ASSERT_EQ(selection_of(field).length, field.stringValue.length);
        /* (a toolkit may clear the selection when another text takes the focus: also to a list, as a click in a table) */
        for (int target = 0; target < 2; target++) {
            if (target) {
                ASSERT_TRUE([f.window makeFirstResponder:field]);
                pump_until(^BOOL { return toolkit_focus_in(field); });
                [field selectAll:nil];
                pump_until(^BOOL { return selection_of(field).length == field.stringValue.length; });
                ASSERT_EQ(selection_of(field).length, field.stringValue.length);
            }
            ASSERT_TRUE([f.window makeFirstResponder:target ? (NSResponder *)f.table : (NSResponder *)f.other]);
            pump_until(^BOOL { return selection_of(field).length == 0; });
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

/* A search field is a text field too (a sidebar's, the search of a list): its selection ends with its focus
   (a click in the list), and it ends editing then, after it began with the first change of its text */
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
    pump_idle(100);
    FieldEditingCounter *counter = [FieldEditingCounter new];
    [[NSNotificationCenter defaultCenter] addObserver:counter selector:@selector(began:)
                                                 name:NSControlTextDidBeginEditingNotification object:search];
    [[NSNotificationCenter defaultCenter] addObserver:counter selector:@selector(ended:)
                                                 name:NSControlTextDidEndEditingNotification object:search];
    for (int round = 0; round < 2; round++) {
        ASSERT_TRUE([window makeFirstResponder:search]);
        pump_until(^BOOL { return toolkit_focus_in(search); });
        [search _searchTextChanged]; /* (the user typed) */
        [search selectAll:nil];
        pump_until(^BOOL { return selection_of(search).length == search.stringValue.length; });
        ASSERT_EQ(selection_of(search).length, search.stringValue.length);
        ASSERT_EQ(counter.began, round + 1);
        ASSERT_EQ(counter.ended, round);
        ASSERT_TRUE([window makeFirstResponder:other]);
        pump_until(^BOOL { return selection_of(search).length == 0 && counter.ended == round + 1; });
        ASSERT_EQ(selection_of(search).length, 0);
        ASSERT_EQ(counter.ended, round + 1);
    }
    [[NSNotificationCenter defaultCenter] removeObserver:counter];
    [window close];
}

/* The program gives a field with a text the focus: the whole text is selected, so that typing replaces it (a search
   window which is shown again with the last search). The same for a search field and an ordinary one, in a window which
   is closed and shown again too. */
static void test_field_which_gets_the_focus_selects_its_text(void) {
    render_prepare_colours();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 260, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 100)];
    window.contentView = content;
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, 60, 200, 24)];
    search.stringValue = @"search text";
    NSTextField *field = [NSTextField textFieldWithString:@"a field"];
    field.frame = NSMakeRect(10, 20, 140, 24);
    [content addSubview:search];
    [content addSubview:field];
    render_make_key(window);
    pump_idle(100);
    NSTextField *fields[] = { search, field };
    for (int i = 0; i < 4; i++) {
        NSTextField *f = fields[i % 2], *left = fields[(i + 1) % 2];
        ASSERT_TRUE([window makeFirstResponder:f]);
        pump_until(^BOOL {
            return toolkit_focus_in(f) && selection_of(f).length == f.stringValue.length && selection_of(left).length == 0;
        });
        ASSERT_TRUE(toolkit_focus_in(f));
        ASSERT_EQ(selection_of(f).location, 0);
        ASSERT_EQ(selection_of(f).length, f.stringValue.length);
        ASSERT_EQ(selection_of(left).length, 0);
    }
    for (int i = 0; i < 2; i++) {
        NSTextField *f = fields[i];
        [window orderOut:nil];
        pump_idle(50);
        f.stringValue = @"another text";
        [window makeFirstResponder:f];
        [window makeKeyAndOrderFront:nil];
        pump_until(^BOOL { return toolkit_focus_in(f) && selection_of(f).length == f.stringValue.length; });
        ASSERT_TRUE(toolkit_focus_in(f));
        ASSERT_EQ(selection_of(f).length, f.stringValue.length);
    }
#ifndef _WIN32
    /* Tab between them */
    GtkWidget *toplevel = [window _gtkWindowWidget];
    [window makeFirstResponder:field];
    gtk_widget_child_focus(toplevel, GTK_DIR_TAB_BACKWARD);
    pump_until(^BOOL { return toolkit_focus_in(search) && selection_of(search).length == search.stringValue.length; });
    ASSERT_TRUE(toolkit_focus_in(search));
    ASSERT_EQ(selection_of(search).length, search.stringValue.length);
#endif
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
        NSTextField *field = fields[i];
        ASSERT_TRUE([f.window makeFirstResponder:field]);
        pump_until(^BOOL { return toolkit_focus_in(field); });
        [field selectAll:nil];
        /* (a theme may fade from one colour to the other: until the field shows the selection colour) */
        pump_until(^BOOL {
            return render_colour_distance(selection_colour(field, NULL), rgb_of(NSColor.selectedTextBackgroundColor)) < 40;
        });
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
        NSTextField *field = fields[i];
        ASSERT_TRUE([f.window makeFirstResponder:field]);
        pump_until(^BOOL { return toolkit_focus_in(field); });
        [field selectAll:nil];
        pump_until(^BOOL { return selection_of(field).length == field.stringValue.length; });
        if (!_cr_gtk_test_window_focus_change([f.window _gtkWindowWidget], FALSE)) break; /* (GTK 4: no way to send it) */
        /* (the window manager's window state, which makes the window and what is in it "backdrop", does not come
           either) */
        gtk_widget_set_state_flags([f.window _gtkWindowWidget], GTK_STATE_FLAG_BACKDROP, FALSE);
        pump_until(^BOOL {
            return render_colour_distance(selection_colour(field, NULL),
                                          rgb_of(NSColor.unemphasizedSelectedTextBackgroundColor)) < 40;
        });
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
        pump_until(^BOOL { return f.window.isKeyWindow; });
    }
    [f.window close];
}

#endif /* !_WIN32 */

/* --- The editor of a cell over a selected row --- */

@interface EditorRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation EditorRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return 3; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    return [c.identifier isEqualToString:@"n"] ? @"Genre" : @"Synthwave and more";
}
- (void)tableView:(NSTableView *)t setObjectValue:(id)v forTableColumn:(NSTableColumn *)c row:(NSInteger)r {}
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    NSTextField *field = [NSTextField textFieldWithString:@"Synthwave and more"];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    return field;
}
@end

typedef struct {
    NSWindow *window;
    NSTableView *table;
} EditorFixture;

static NSTextField *editor_of(EditorFixture f);

/* A table (cell based, or view based) with a selected row, the window active, and the value cell of that row being edited
   with its text selected */
static EditorFixture make_editor(BOOL viewBased) {
    render_prepare_colours();
    static EditorRows *rows;
    if (!rows) rows = [EditorRows new];
    EditorFixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 120) styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered defer:NO];
    f.window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    f.window.contentView = content;
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(10, 10, 300, 100)];
    for (NSString *name in @[ @"n", @"v" ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
        column.width = 140;
        column.editable = [name isEqualToString:@"v"];
        [f.table addTableColumn:column];
    }
    f.table.dataSource = rows;
    if (viewBased) f.table.delegate = rows;
    [content addSubview:f.table];
    render_make_key(f.window);
    pump_idle(100); /* (the first paint of the window: no state to wait for) */
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [f.window makeFirstResponder:f.table];
    pump_until(^BOOL { return f.window.firstResponder == f.table; });
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump_until(^BOOL {
        NSTextField *editor = editor_of(f);
        return editor && toolkit_focus_in(editor);
    });
    return f;
}

static NSTextField *editor_of(EditorFixture f) {
    NSResponder *r = f.window.firstResponder;
    return [r isKindOfClass:[NSTextField class]] ? (NSTextField *)r : nil;
}

/* The selection inside the editor collapsed to a caret, as a click in it or an arrow key does */
static void collapse_selection(NSTextField *field) {
#ifdef _WIN32
    _CRWin32Control *control = (_CRWin32Control *)_cr_win32_view([field _peer]);
    SendMessageW(control->hwnd, EM_SETSEL, 3, 3);
#else
    gtk_editable_select_region(GTK_EDITABLE([field _gtkWidget]), 3, 3);
#endif
    pump_idle(100); /* (the repaint of the collapsed selection, which the pixels read next show: no state to wait for) */
}

#ifdef _WIN32

/* The native EDIT is not in the picture of the peers: the colours which its window gives it when it paints (the answer
   to WM_CTLCOLOREDIT) are checked: the text must contrast with the background (it was the white of the selected row's
   text on the white of the entries) */
static void assert_editor_text_visible(NSTextField *field) {
    _CRWin32Control *control = (_CRWin32Control *)_cr_win32_view([field _peer]);
    HWND window = _cr_win32_window_hwnd(field.window);
    HDC dc = GetDC(control->hwnd);
    SendMessageW(window, WM_CTLCOLOREDIT, (WPARAM)dc, (LPARAM)control->hwnd);
    COLORREF text = GetTextColor(dc), background = GetBkColor(dc);
    ReleaseDC(control->hwnd, dc);
    double l1 = (0.299 * GetRValue(background) + 0.587 * GetGValue(background) + 0.114 * GetBValue(background)) / 255.0;
    double l2 = (0.299 * GetRValue(text) + 0.587 * GetGValue(text) + 0.114 * GetBValue(text)) / 255.0;
    ASSERT_TRUE(fabs(l1 - l2) > 0.5);
}

#else

/* The text of the editor is dark on the editor's own light background (the pixels of the field) */
static void assert_editor_text_visible(NSTextField *field) {
    CRRender r = render_view(field);
    int x0 = 4, x1 = r.width - 4, y0 = 3, y1 = r.height - 3;
    unsigned ink = render_strongest_ink(r, NSMakeRect(x0, y0, x1 - x0, y1 - y0));
    /* (the background: the colour which most pixels of the field's middle row have) */
    unsigned background = 0;
    int best = 0;
    for (int x = x0; x < x1; x += 3) {
        unsigned p = render_pixel(r, x, r.height / 2);
        int count = 0;
        for (int xx = x0; xx < x1; xx++) {
            if (render_colour_distance(render_pixel(r, xx, r.height / 2), p) < 6) count++;
        }
        if (count > best) best = count, background = p;
    }
    ASSERT_TRUE(render_ink(r, NSMakeRect(x0, y0, x1 - x0, y1 - y0)) > 12);
    ASSERT_TRUE(render_luminance(background) > 0.7);
    ASSERT_TRUE(render_luminance(ink) < 0.4);
    render_free(r);
}

#endif

static void check_editor_over_selected_row(BOOL viewBased) {
    EditorFixture f = make_editor(viewBased);
    NSTextField *field = editor_of(f);
    ASSERT_TRUE(field != nil);
    ASSERT_EQ(f.table.selectedRow, 1);
    /* the selection is inside the editor (all of the text: the system colours of the selection) */
    collapse_selection(field);
    assert_editor_text_visible(field);
    [f.window close];
}

/* The edit over a selected row of a cell based table: with the selection inside it collapsed the text is dark on the
   background of the edit, not the white of the selected row's text */
static void test_cell_editor_text_over_a_selected_row(void) {
    check_editor_over_selected_row(NO);
}

static void test_view_editor_text_over_a_selected_row(void) {
    check_editor_over_selected_row(YES);
}

/* CR_TEST_SHOTS (a folder): fieldselection-cell-editor-<win|gtk3|gtk4>.png, the table with the edited cell over
   the selected row (the selection in the editor collapsed), for looking at; on Windows a picture of the window, with the native EDIT in it */
static void test_picture_of_the_editor(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    EditorFixture f = make_editor(NO);
    NSTextField *field = editor_of(f);
    ASSERT_TRUE(field != nil);
    collapse_selection(field);
#ifdef _WIN32
    HWND top = _cr_win32_window_hwnd(f.window);
    RECT client;
    GetClientRect(top, &client);
    int width = client.right, height = client.bottom;
    ASSERT_TRUE(width > 0 && height > 0);
    BITMAPINFO info = { { sizeof(BITMAPINFOHEADER), width, -height, 1, 32, BI_RGB, 0, 0, 0, 0, 0 }, { { 0 } } };
    void *pixels = NULL;
    HDC memory = CreateCompatibleDC(NULL);
    HBITMAP bitmap = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &pixels, NULL, 0);
    ASSERT_TRUE(bitmap != NULL);
    HGDIOBJ old = SelectObject(memory, bitmap);
    HDC dc = GetDC(top);
    BitBlt(memory, 0, 0, width, height, dc, 0, 0, SRCCOPY);
    ReleaseDC(top, dc);
    GdiFlush();
    CGContextRef context = CGBitmapContextCreateARGB32((size_t)width, (size_t)height);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    size_t stride;
    unsigned char *out = _cr_image_pixels(image, &stride);
    for (int y = 0; y < height; y++) {
        uint32_t *row = (uint32_t *)(void *)(out + (size_t)y * stride);
        for (int x = 0; x < width; x++) row[x] = ((uint32_t *)pixels)[y * width + x] | 0xFF000000u;
    }
    [png_data(image) writeToFile:[NSString stringWithFormat:@"%s/fieldselection-cell-editor-win.png", folder] atomically:YES];
    CGImageRelease(image);
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
#else
    CRRender r = render_view(f.window.contentView);
    ASSERT_TRUE(r.pixels != NULL);
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width,
                                                             r.height, r.width * 4);
    cairo_surface_write_to_png(s, [[NSString stringWithFormat:@"%s/fieldselection-cell-editor-gtk%d.png", folder, CR_GTK] UTF8String]);
    cairo_surface_destroy(s);
    render_free(r);
#endif
    [f.window close];
}

#ifndef _WIN32

/* The same in a window which is not active (the row is not emphasized then), and back in the active one */
static void test_cell_editor_text_after_the_window_loses_the_focus(void) {
    EditorFixture f = make_editor(NO);
    NSTextField *field = editor_of(f);
    ASSERT_TRUE(field != nil);
    collapse_selection(field);
    if (_cr_gtk_test_window_focus_change([f.window _gtkWindowWidget], FALSE)) {
        gtk_widget_set_state_flags([f.window _gtkWindowWidget], GTK_STATE_FLAG_BACKDROP, FALSE);
        pump_idle(300); /* (a theme fades between the colours: the text is legible in both, so no state tells when it ended) */
        assert_editor_text_visible(field);
        gtk_widget_unset_state_flags([f.window _gtkWindowWidget], GTK_STATE_FLAG_BACKDROP);
        render_make_key(f.window);
        pump_idle(300); /* (the same) */
        assert_editor_text_visible(field);
    }
    [f.window close];
}

#endif

/* --- The text of a cell which is edited in a narrow column ---
   A shortcut such as "Ctrl+Shift+K" fits a narrow column as a label, and was clipped once the cell was edited: the look
   of the edit took 4 points of border and padding at each side. The text of the edit has the room the label has. */

@interface NarrowRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation NarrowRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return 2; }
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    NSTextField *field = [NSTextField textFieldWithString:@"Ctrl+Shift+Alt+K"];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.alignment = NSTextAlignmentCenter;
    field.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    return field;
}
@end

static void test_edited_cell_keeps_the_room_of_its_text_in_a_narrow_column(void) {
    render_prepare_colours();
    static NarrowRows *rows;
    if (!rows) rows = [NarrowRows new];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 80)];
    window.contentView = content;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(10, 10, 180, 60)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"k"];
    column.editable = YES;
    column.width = 100;
    [table addTableColumn:column];
    table.dataSource = rows;
    table.delegate = rows;
    [content addSubview:table];
    render_make_key(window);
    pump_idle(100);
    /* the column is as wide as the text and four points more: the border and padding of an edit (4 + 4) do not fit */
    NSTextField *label = (NSTextField *)[table viewAtColumn:0 row:1 makeIfNecessary:YES];
    ASSERT_TRUE([label isKindOfClass:[NSTextField class]]);
    double needed = ceil([label.attributedStringValue size].width);
    table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    column.minWidth = 10;
    column.width = needed + 4;
    [table reloadData];
    pump_idle(100);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [window makeFirstResponder:table];
    pump_until(^BOOL { return window.firstResponder == table; });
    [table editColumn:0 row:1 withEvent:nil select:YES];
    pump_until(^BOOL {
        NSResponder *r = window.firstResponder;
        return [r isKindOfClass:[NSTextField class]] && toolkit_focus_in((NSTextField *)r);
    });
    NSTextField *editor = (NSTextField *)window.firstResponder;
    ASSERT_TRUE([editor isKindOfClass:[NSTextField class]]);
    ASSERT_TRUE(editor.frame.size.width < needed + 8); /* (the column is narrow, the editor is not wider than it) */
#ifdef _WIN32
    _CRWin32Control *control = (_CRWin32Control *)_cr_win32_view([editor _peer]);
    RECT client;
    GetClientRect(control->hwnd, &client);
    int room = client.right - client.left;
#else
    int room = 0, height = 0;
    GtkWidget *entry = [editor _gtkWidget];
    _cr_gtk_test_size(_cr_gtk_editable_text_widget(entry), &room, &height);
#if CR_GTK == 3
    /* the entry is its own text, the room is what its border and padding leave */
    GtkStyleContext *style = gtk_widget_get_style_context(entry);
    GtkBorder padding, border;
    gtk_style_context_get_padding(style, gtk_style_context_get_state(style), &padding);
    gtk_style_context_get_border(style, gtk_style_context_get_state(style), &border);
    if (_cr_gtk_editable_text_widget(entry) == entry) room -= padding.left + padding.right + border.left + border.right;
#endif
#endif
    ASSERT_TRUE(room >= (int)needed);
    [window close];
}

/* --- A text which is longer than its field ---
   Measured in AppKit, for the cell of a table and for any other field: an edit starts with all of the text selected and its
   beginning in view, a key which moves the caret scrolls to it (the selection is extended from its end), and once the edit is
   over, however it ended, the field shows the beginning of its text again. (On GTK, whose entries scroll to their caret.) */

#ifndef _WIN32

static NSString *long_text(void) {
    NSMutableString *text = [NSMutableString string];
    for (int i = 0; i < 30; i++) [text appendFormat:@"word%02d ", i];
    return text;
}

@interface LongRows : NSObject <NSTableViewDataSource>
@end
@implementation LongRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return 3; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { return long_text(); }
- (void)tableView:(NSTableView *)t setObjectValue:(id)v forTableColumn:(NSTableColumn *)c row:(NSInteger)r {}
@end

@interface LongViewRows : LongRows <NSTableViewDelegate>
@end
@implementation LongViewRows
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    NSTextField *field = [NSTextField textFieldWithString:long_text()];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    return field;
}
@end

typedef struct {
    NSWindow *window;
    NSTableView *table;
    NSTextField *field, *other;
} LongFixture;

static LongFixture make_long(BOOL viewBased) {
    render_prepare_colours();
    static LongRows *rows;
    static LongViewRows *viewRows;
    if (!rows) rows = [LongRows new], viewRows = [LongViewRows new];
    LongFixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 180) styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered defer:NO];
    f.window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 180)];
    f.window.contentView = content;
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(10, 70, 300, 100)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"v"];
    column.width = 280;
    column.editable = YES;
    [f.table addTableColumn:column];
    f.table.dataSource = viewBased ? viewRows : rows;
    if (viewBased) f.table.delegate = viewRows;
    [content addSubview:f.table];
    f.field = [NSTextField textFieldWithString:long_text()];
    f.other = [NSTextField textFieldWithString:@"other"];
    f.field.frame = NSMakeRect(10, 38, 200, 24);
    f.other.frame = NSMakeRect(10, 6, 200, 24);
    [content addSubview:f.field];
    [content addSubview:f.other];
    render_make_key(f.window);
    pump_idle(100); /* (the first paint of the window: no state to wait for) */
    return f;
}

/* How far the text of the field is scrolled, in pixels */
static int scrolled(NSTextField *field) {
    gint offset = 0;
    g_object_get(_cr_gtk_editable_text_widget([field _gtkWidget]), "scroll-offset", &offset, NULL);
    return offset;
}

/* The caret goes to the end of the text, as with the key End */
static void caret_to_end(NSTextField *field) {
    g_signal_emit_by_name(_cr_gtk_editable_text_widget([field _gtkWidget]), "move-cursor", GTK_MOVEMENT_DISPLAY_LINE_ENDS, 1, FALSE);
}

/* The beginning is in view, and stays there (a toolkit scrolls to the caret in a pass of the main loop of its own) */
static void assert_shows_beginning(NSTextField *field) {
    pump_until(^BOOL { return scrolled(field) <= 1; });
    pump_idle(60);
    int by = scrolled(field);
    ASSERT_EQ(by > 1 ? by : 0, 0);
}

static void assert_edit_started(NSTextField *field) {
    pump_until(^BOOL { return toolkit_focus_in(field) && selection_of(field).length == field.stringValue.length; });
    ASSERT_TRUE(toolkit_focus_in(field));
    ASSERT_EQ(selection_of(field).location, 0);
    ASSERT_EQ(selection_of(field).length, field.stringValue.length);
    assert_shows_beginning(field);
    ASSERT_EQ(selection_of(field).length, field.stringValue.length);
}

static void assert_scrolls_to_end(NSTextField *field) {
    caret_to_end(field);
    pump_until(^BOOL { return scrolled(field) > 100; });
    ASSERT_TRUE(scrolled(field) > 100);
    ASSERT_EQ(selection_of(field).length, 0);
}

static NSTextField *edit_long_cell(LongFixture f, NSInteger row) {
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [f.window makeFirstResponder:f.table];
    [f.table editColumn:0 row:row withEvent:nil select:YES];
    NSResponder *editor = f.window.firstResponder;
    return [editor isKindOfClass:[NSTextField class]] ? (NSTextField *)editor : nil;
}

static void check_long_cell(BOOL viewBased) {
    LongFixture f = make_long(viewBased);
    enum { AnotherRow, Return, Escape, Tab, AnotherField, Ends };
    /* (after a failure the rest would only wait for its time limits) */
    for (int end = 0; end < Ends && !g_current_test_failed; end++) {
        for (int moved = 0; moved < 2 && !g_current_test_failed; moved++) { /* (left as it started, and after the caret was at the end) */
            NSTextField *cell = edit_long_cell(f, 1);
            ASSERT_TRUE(cell != nil);
            assert_edit_started(cell);
            if (moved) assert_scrolls_to_end(cell);
            switch (end) {
                case AnotherRow:
                    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
                    [f.window makeFirstResponder:f.table];
                    break;
                case Return:
                    ASSERT_TRUE([cell _endEditingByReturn]);
                    [cell _returnPressed];
                    break;
                case Escape: ASSERT_TRUE([cell _tableCellKey:0]); break;
                case Tab: ASSERT_TRUE([cell _tableCellKey:1]); break;
                case AnotherField: [f.window makeFirstResponder:f.other]; break;
            }
            pump_until(^BOOL { return f.window.firstResponder != cell && !toolkit_focus_in(cell); });
            ASSERT_TRUE(f.window.firstResponder != cell);
            assert_shows_beginning(cell);
            ASSERT_EQ(selection_of(cell).length, 0);
        }
    }
    [f.window close];
}

static void test_edit_of_a_long_cell_starts_and_ends_at_the_beginning_of_its_text(void) {
    check_long_cell(NO);
}

static void test_edit_of_a_long_view_cell_starts_and_ends_at_the_beginning_of_its_text(void) {
    check_long_cell(YES);
}

/* A field outside of a table, which gets the focus from the program or with Tab */
static void test_edit_of_a_long_field_starts_and_ends_at_the_beginning_of_its_text(void) {
    LongFixture f = make_long(NO);
    for (int tab = 0; tab < 2 && !g_current_test_failed; tab++) {
        [f.window makeFirstResponder:f.other];
        pump_until(^BOOL { return toolkit_focus_in(f.other); });
        if (tab) {
            gtk_widget_grab_focus([f.field _gtkWidget]); /* what GTK does for Tab */
        } else {
            [f.window makeFirstResponder:f.field];
        }
        assert_edit_started(f.field);
        assert_scrolls_to_end(f.field);
        [f.window makeFirstResponder:f.other];
        pump_until(^BOOL { return toolkit_focus_in(f.other); });
        assert_shows_beginning(f.field);
    }
    [f.window close];
}

/* The keys after the start of an edit, as measured in AppKit (30 words of 7 characters) */
static void test_first_key_of_an_edit_moves_from_the_selection_as_in_appkit(void) {
    LongFixture f = make_long(NO);
    enum { Character = GTK_MOVEMENT_VISUAL_POSITIONS, LineEnd = GTK_MOVEMENT_DISPLAY_LINE_ENDS };
    struct { int step, count; BOOL extend; NSUInteger selected; BOOL atEnd; } keys[] = {
        { Character, -1, NO, 0, NO },   { Character, 1, NO, 0, YES },  { Character, -1, YES, 209, YES },
        { Character, 1, YES, 210, YES }, { LineEnd, 1, YES, 210, YES }, { LineEnd, -1, YES, 0, NO },
    };
    for (size_t i = 0; i < sizeof keys / sizeof *keys && !g_current_test_failed; i++) {
        NSTextField *cell = edit_long_cell(f, 1);
        ASSERT_TRUE(cell != nil);
        assert_edit_started(cell);
        BOOL atEnd = keys[i].atEnd;
        g_signal_emit_by_name(_cr_gtk_editable_text_widget([cell _gtkWidget]), "move-cursor", keys[i].step, keys[i].count,
                              (gboolean)keys[i].extend);
        pump_until(^BOOL { return atEnd == (scrolled(cell) > 100); });
        /* (longer than the millisecond of the X server's clock: a selection which is dropped by a key and made again by the
           next edit in the same one is taken for another program's by GTK 4) */
        pump_idle(20);
        ASSERT_EQ(scrolled(cell) > 100, atEnd);
        ASSERT_EQ(selection_of(cell).length, keys[i].selected);
        if (keys[i].selected) ASSERT_EQ(selection_of(cell).location, 0);
    }
    [f.window close];
}

/* Another window gets the keyboard: the edit is not over, the caret stays where it is */
static void test_caret_of_a_long_cell_stays_when_the_window_is_left(void) {
    LongFixture f = make_long(NO);
    NSTextField *cell = edit_long_cell(f, 1);
    ASSERT_TRUE(cell != nil);
    assert_edit_started(cell);
    assert_scrolls_to_end(cell);
    if (_cr_gtk_test_window_focus_change([f.window _gtkWindowWidget], FALSE)) {
        pump_idle(60); /* (nothing changes) */
        ASSERT_EQ(gtk_editable_get_position(GTK_EDITABLE([cell _gtkWidget])), (int)long_text().length);
        ASSERT_TRUE(scrolled(cell) > 100);
        render_make_key(f.window);
    }
    [f.window close];
}

/* CR_TEST_SHOTS (a folder): longcell-<started|moved|ended>-gtk<3|4>.png, a cell with a long text at the start of its edit, with
   the caret at the end of the text, and after another row was selected, for looking at */
static void test_picture_of_a_long_cell(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    LongFixture f = make_long(NO);
    NSTextField *cell = edit_long_cell(f, 1);
    const char *names[] = { "started", "moved", "ended" };
    for (int i = 0; i < 3; i++) {
        if (i == 1) caret_to_end(cell);
        if (i == 2) {
            [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
            [f.window makeFirstResponder:f.table];
        }
        pump_idle(200); /* (the repaint, for the picture) */
        CRRender r = render_view(f.window.contentView);
        ASSERT_TRUE(r.pixels != NULL);
        cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width,
                                                                 r.height, r.width * 4);
        cairo_surface_write_to_png(s, [[NSString stringWithFormat:@"%s/longcell-%s-gtk%d.png", folder, names[i], CR_GTK] UTF8String]);
        cairo_surface_destroy(s);
        render_free(r);
    }
    [f.window close];
}

#endif

void run_field_selection_tests(void) {
#ifndef _WIN32
    RUN_TEST(test_edit_of_a_long_cell_starts_and_ends_at_the_beginning_of_its_text);
    RUN_TEST(test_edit_of_a_long_view_cell_starts_and_ends_at_the_beginning_of_its_text);
    RUN_TEST(test_edit_of_a_long_field_starts_and_ends_at_the_beginning_of_its_text);
    RUN_TEST(test_first_key_of_an_edit_moves_from_the_selection_as_in_appkit);
    RUN_TEST(test_caret_of_a_long_cell_stays_when_the_window_is_left);
    RUN_TEST(test_picture_of_a_long_cell);
#endif
    RUN_TEST(test_edited_cell_keeps_the_room_of_its_text_in_a_narrow_column);
    RUN_TEST(test_cell_editor_text_over_a_selected_row);
    RUN_TEST(test_view_editor_text_over_a_selected_row);
    RUN_TEST(test_picture_of_the_editor);
#ifndef _WIN32
    RUN_TEST(test_cell_editor_text_after_the_window_loses_the_focus);
#endif
    RUN_TEST(test_selection_ends_with_the_focus);
    RUN_TEST(test_search_field_selection_ends_with_the_focus);
    RUN_TEST(test_field_which_gets_the_focus_selects_its_text);
#ifndef _WIN32
    RUN_TEST(test_selection_colour_in_an_active_window);
    RUN_TEST(test_selection_colour_in_an_inactive_window);
#endif
}
