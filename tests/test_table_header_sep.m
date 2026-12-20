/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The header of a table has a thin vertical line between adjacent column titles (AppKit draws one between the header
 * cells): none after the last shown column, none in a table of one column, none for a hidden column, and it follows
 * a resized, hidden or re-added column; light and dark. Checked with the pixels of the rendered header strip. Also
 * the colour of the selection with and without the keyboard focus.
 * Suite "tableheadersep" (--suite=tableheadersep).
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

static void pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 2000 && !done(); i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static double color_luminance(NSColor *c) {
    CGFloat r, g, b, a;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return 0.299 * r + 0.587 * g + 0.114 * b;
}

/* The theme the tests run in is GTK's own Adwaita (it has a dark variant) */
static void use_builtin_theme(void) {
    GtkSettings *s = gtk_settings_get_default();
    gchar *name = NULL;
    g_object_get(s, "gtk-theme-name", &name, NULL);
    if (!name || strcmp(name, "Adwaita") != 0) g_object_set(s, "gtk-theme-name", "Adwaita", NULL);
    g_free(name);
}

/* The widget rendered into an image: the pixels as 0xRRGGBB, row after row */
typedef struct { int width, height; unsigned *pixels; } Render;

static Render render_widget(GtkWidget *w) {
    Render r;
    _cr_gtk_test_size(w, &r.width, &r.height);
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, r.width, r.height);
    cairo_t *cr = cairo_create(surface);
#if CR_GTK == 3
    gtk_widget_draw(w, cr);
#else
    GdkPaintable *paintable = gtk_widget_paintable_new(w);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot, r.width, r.height);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    if (node) {
        gsk_render_node_draw(node, cr);
        gsk_render_node_unref(node);
    }
    g_object_unref(paintable);
#endif
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    r.pixels = calloc((size_t)r.width * r.height, sizeof(unsigned));
    const unsigned char *data = cairo_image_surface_get_data(surface);
    int stride = cairo_image_surface_get_stride(surface);
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) r.pixels[y * r.width + x] = *(const unsigned *)(data + y * stride + x * 4) & 0xffffff;
    }
    cairo_surface_destroy(surface);
    return r;
}

static double lum(unsigned p) {
    return (0.299 * ((p >> 16) & 255) + 0.587 * ((p >> 8) & 255) + 0.114 * (p & 255)) / 255.0;
}

@interface HeaderSepDS : NSObject <NSTableViewDataSource>
@end
@implementation HeaderSepDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 2; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    return @"x";
}
@end

static HeaderSepDS *g_ds;

static NSTableView *make_table(int columns, NSWindow **window) {
    [NSApplication sharedApplication];
    g_ds = [HeaderSepDS new];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 700, 200)];
    for (int i = 0; i < columns; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"c%d", i]];
        c.title = [NSString stringWithFormat:@"T%d", i];
        c.width = 200;
        [tv addTableColumn:c];
    }
    tv.dataSource = g_ds;
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 240)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = tv;
    [win makeKeyAndOrderFront:nil];
    use_builtin_theme();
    pump(40);
    *window = win;
    return tv;
}

/* the titles lie over a spacer of the header's height */
static GtkWidget *header_of(NSTableView *tv) {
    return _cr_gtk_next_sibling(_cr_gtk_first_child(_cr_gtk_first_child([tv _gtkWidget])));
}

/* Whether the strip has a line just inside the right edge of the n-th title: a pixel there that differs from the
   background of the strip (taken from the same row, inside the title's empty right part), checked in the upper part of
   the title where there is no text at the right end. */
static BOOL has_line_after(NSTableView *tv, int n) {
    GtkWidget *header = header_of(tv);
    GtkWidget *title = _cr_gtk_first_child(header);
    for (int i = 0; i < n && title; i++) title = _cr_gtk_next_sibling(title);
    if (!title) return NO;
    double x, y, w, h;
    if (!_cr_gtk_test_bounds(title, header, &x, &y, &w, &h)) return NO;
    Render r = render_widget(header);
    (void)y; (void)h;
    int right = (int)(x + w);
    BOOL found = NO;
    /* A line is a column of pixels, a title's height tall, that differs from the strip's background. The title's
       right edge is taken from the widget's bounds, which differ by the strip's padding between the backends, so the
       columns around it are looked at (the next title's text starts further right than that). */
    for (int cx = right - 2; cx <= right + 8 && !found; cx++) {
        if (cx < 0 || cx >= r.width) continue;
        int run = 0, best = 0;
        for (int py = 0; py < r.height; py++) {
            unsigned bg = r.pixels[py * r.width + (right + 40 < r.width ? right + 40 : r.width - 1)];
            if (fabs(lum(r.pixels[py * r.width + cx]) - lum(bg)) > 0.04) { if (++run > best) best = run; }
            else run = 0;
        }
        if (best >= 8) found = YES;
    }
    free(r.pixels);
    return found;
}

static void check_three_columns(void) {
    NSWindow *win = nil;
    NSTableView *tv = make_table(3, &win);
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(has_line_after(tv, 1));
    /* the last title is the end of the strip: no line, the trailing area stays plain */
    ASSERT_TRUE(!has_line_after(tv, 2));

    /* a column is resized: the line follows its right edge */
    tv.tableColumns[0].width = 260;
    pump(40);
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(has_line_after(tv, 1));
    ASSERT_TRUE(!has_line_after(tv, 2));

    /* the last column is hidden: the one before it is now the last, it has no line any more */
    tv.tableColumns[2].hidden = YES;
    pump(40);
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(!has_line_after(tv, 1));
    /* a middle column is hidden: the first one is followed by the last shown one, which has no line */
    tv.tableColumns[2].hidden = NO;
    tv.tableColumns[1].hidden = YES;
    pump(40);
    ASSERT_TRUE(has_line_after(tv, 0));
    ASSERT_TRUE(!has_line_after(tv, 2));
    tv.tableColumns[1].hidden = NO;
    pump(40);
    ASSERT_TRUE(has_line_after(tv, 1));

    /* a column is added after the header was made: the old last column gets its line, the new one has none */
    NSTableColumn *extra = [[NSTableColumn alloc] initWithIdentifier:@"extra"];
    extra.title = @"Extra";
    extra.width = 100;
    [tv addTableColumn:extra];
    pump(40);
    ASSERT_TRUE(has_line_after(tv, 2));
    ASSERT_TRUE(!has_line_after(tv, 3));
    [tv removeTableColumn:extra];
    pump(40);
    ASSERT_TRUE(has_line_after(tv, 1));
    ASSERT_TRUE(!has_line_after(tv, 2));
    [win close];
}

static void test_table_header_has_lines_between_columns_in_light(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) > 0.5; });
    pump(700);
    check_three_columns();
    NSApp.appearance = nil;
}

static void test_table_header_has_lines_between_columns_in_dark(void) {
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    pump_until(^BOOL { return color_luminance(NSColor.textBackgroundColor) < 0.5; });
    pump(700);
    check_three_columns();
    NSApp.appearance = nil;
    pump(700);
}

static void test_table_header_of_one_column_has_no_line(void) {
    NSWindow *win = nil;
    NSTableView *tv = make_table(1, &win);
    ASSERT_TRUE(!has_line_after(tv, 0));
    [win close];
}

static void test_table_header_of_an_outline_view_has_lines(void) {
    /* The outline is made of views now (no native header). Its header comes with the rewrite of the table. */
    SKIP_TEST("the header of an outline view (plan item N179)");
    [NSApplication sharedApplication];
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 700, 200)];
    for (int i = 0; i < 2; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"o%d", i]];
        c.title = [NSString stringWithFormat:@"O%d", i];
        c.width = 200;
        [ov addTableColumn:c];
    }
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 240)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = ov;
    [win makeKeyAndOrderFront:nil];
    pump(40);
    ASSERT_TRUE(has_line_after(ov, 0));
    ASSERT_TRUE(!has_line_after(ov, 1));
    [win close];
}

/* how far from grey a pixel is */
static int chroma(unsigned p) {
    int r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255;
    return MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
}

/* A pixel of the selected row, right of its text */
static unsigned selected_row_pixel(NSTableView *tv) {
    Render r = render_widget([tv _gtkWidget]);
    int y = (int)NSMidY([tv frameOfCellAtColumn:0 row:0]);
    unsigned pixel = y < r.height ? r.pixels[y * r.width + r.width - 40] : 0;
    free(r.pixels);
    return pixel;
}

/* The selection has the accent colour only while the table is the first responder, else it is grey (as AppKit's) */
static void test_table_selection_is_grey_without_focus(void) {
    NSWindow *win = nil;
    NSTableView *tv = make_table(1, &win);
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 240)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 200, 200, 24)];
    tv.headerView = nil;
    tv.frame = NSMakeRect(0, 0, 700, 200);
    [content addSubview:tv];
    [content addSubview:field];
    win.contentView = content;
    pump(60);
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [win makeFirstResponder:tv];
    pump(60);
    unsigned focused = selected_row_pixel(tv);
    [win makeFirstResponder:field];
    pump(600); /* the theme fades from one colour to the other */
    unsigned unfocused = selected_row_pixel(tv);
    ASSERT_TRUE(chroma(focused) > 60);
    ASSERT_TRUE(chroma(unfocused) < 20);
    ASSERT_TRUE(lum(unfocused) < 0.95); /* still marked */
    [win close];
}

void run_table_header_sep_tests(void) {
    RUN_TEST(test_table_selection_is_grey_without_focus);
    RUN_TEST(test_table_header_has_lines_between_columns_in_light);
    RUN_TEST(test_table_header_has_lines_between_columns_in_dark);
    RUN_TEST(test_table_header_of_one_column_has_no_line);
    RUN_TEST(test_table_header_of_an_outline_view_has_lines);
}
