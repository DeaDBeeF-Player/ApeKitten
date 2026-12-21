/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The shape of the selection of a source list (the media library's outline): a single selected row is a rounded pill,
 * a run of adjacent selected rows is ONE block with round outer corners only, square inner corners, and a thin line
 * between the rows; rows which are not selected break a run in two. As the selection of AppKit's sidebar tables.
 * Suite "selectionshape" (--suite=selectionshape), also part of the Windows test program.
 */
#ifndef __APPLE__
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "render_view.h"
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(80);
#else
    for (int i = 0; i < 80; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

@interface CRShapeSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation CRShapeSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)view {
    return 10;
}
- (NSView *)tableView:(NSTableView *)view viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    /* (a short text, which does not come near the places the tests look at) */
    return [NSTextField labelWithString:[NSString stringWithFormat:@"Row %ld", (long)row]];
}
@end

static NSTableView *make_table(NSWindow *__strong *windowOut, NSScrollView *__strong *scrollOut, CRShapeSource *source) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 285, 340)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 285, 340)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 285, 340)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 265;
    [table addTableColumn:column];
    table.headerView = nil;
    table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    table.allowsMultipleSelection = YES;
    table.rowHeight = 28;
    table.dataSource = source;
    table.delegate = source;
    scroll.documentView = table;
    window.contentView = scroll;
    render_make_key(window);
    pump();
    *windowOut = window;
    *scrollOut = scroll;
    return table;
}

static NSRect row_pixels(NSTableView *table, NSInteger row) {
    return render_rect_of(table, table, [table rectOfRow:row]);
}

static void select_rows(NSWindow *window, NSTableView *table) {
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 3)]; /* a run of three */
    [rows addIndex:5];                                                                          /* a single row */
    [rows addIndexesInRange:NSMakeRange(7, 2)];                                                 /* a run of two */
    [window makeFirstResponder:table];
    [table selectRowIndexes:rows byExtendingSelection:NO];
    pump();
}

#define PX(render, x, y) render_pixel(render, (int)(x), (int)(y))

/* The checks which hold for the accent colour and for the grey of a table which is not active alike */
static void check_shape(CRRender r, NSTableView *table, unsigned background, unsigned *fillOut) {
    NSRect r0 = row_pixels(table, 0), r1 = row_pixels(table, 1), r2 = row_pixels(table, 2), r3 = row_pixels(table, 3);
    NSRect r4 = row_pixels(table, 4), r5 = row_pixels(table, 5), r6 = row_pixels(table, 6), r7 = row_pixels(table, 7);
    NSRect r8 = row_pixels(table, 8);
    int left = (int)r1.origin.x + 10, right = (int)NSMaxX(r1) - 10 - 1; /* (the block is 10 pt inside of the rows) */
    unsigned fill = PX(r, (left + right) / 2, NSMidY(r2));
    *fillOut = fill;
    ASSERT_TRUE(fill != background);
    ASSERT_EQ(PX(r, (left + right) / 2, NSMidY(r0)), background);

    /* the run of three: round at the top and bottom ends, square where the rows meet */
    ASSERT_EQ(PX(r, left, r1.origin.y), background);  /* top left of the block */
    ASSERT_EQ(PX(r, right, r1.origin.y), background); /* top right */
    ASSERT_EQ(PX(r, left, NSMaxY(r3) - 1), background);
    ASSERT_EQ(PX(r, right, NSMaxY(r3) - 1), background);
    ASSERT_EQ(PX(r, left, NSMidY(r1)), fill); /* the sides are straight */
    ASSERT_EQ(PX(r, right, NSMidY(r1)), fill);
    ASSERT_EQ(PX(r, left, NSMaxY(r1) - 1), fill); /* the join: no gap and no notch at the edge */
    ASSERT_EQ(PX(r, left, r2.origin.y), fill);
    ASSERT_EQ(PX(r, right, NSMaxY(r1) - 1), fill);
    ASSERT_EQ(PX(r, right, r2.origin.y), fill);
    ASSERT_EQ(PX(r, left, NSMaxY(r2) - 1), fill);
    ASSERT_EQ(PX(r, left, r3.origin.y), fill);
    ASSERT_EQ(PX(r, right, r3.origin.y), fill);
    /* the line between two rows of the run: 1 px, from the middle of the rows on, not at the end of the run */
    int x = (left + right) / 2 + 20;
    ASSERT_EQ(PX(r, x, NSMaxY(r1) - 2), fill);
    ASSERT_TRUE(PX(r, x, NSMaxY(r1) - 1) != fill && PX(r, x, NSMaxY(r1) - 1) != background);
    ASSERT_EQ(PX(r, x, r2.origin.y), fill);
    ASSERT_TRUE(PX(r, x, NSMaxY(r2) - 1) != fill && PX(r, x, NSMaxY(r2) - 1) != background);
    ASSERT_EQ(PX(r, x, NSMaxY(r3) - 2), fill);
    ASSERT_EQ(PX(r, x, NSMaxY(r3) - 1), fill); /* (the bottom of the run has no line) */
    ASSERT_EQ(PX(r, left + 4, NSMaxY(r1) - 1), fill); /* the line does not start at the end of the block */

    /* a row which is not selected breaks the run, and is not painted */
    ASSERT_EQ(PX(r, (left + right) / 2, NSMidY(r4)), background);
    ASSERT_EQ(PX(r, left, NSMaxY(r3)), background);
    ASSERT_EQ(PX(r, left, r4.origin.y + 1), background);

    /* a single row is a pill: all four corners are round */
    ASSERT_EQ(PX(r, (left + right) / 2, NSMidY(r5)), fill);
    ASSERT_EQ(PX(r, left, r5.origin.y), background);
    ASSERT_EQ(PX(r, right, r5.origin.y), background);
    ASSERT_EQ(PX(r, left, NSMaxY(r5) - 1), background);
    ASSERT_EQ(PX(r, right, NSMaxY(r5) - 1), background);
    ASSERT_EQ(PX(r, x, NSMaxY(r5) - 1), fill); /* no line below it */
    ASSERT_EQ(PX(r, (left + right) / 2, NSMidY(r6)), background);

    /* the second run: its own round ends, joined in the middle */
    ASSERT_EQ(PX(r, left, r7.origin.y), background);
    ASSERT_EQ(PX(r, right, r7.origin.y), background);
    ASSERT_EQ(PX(r, left, NSMaxY(r7) - 1), fill);
    ASSERT_EQ(PX(r, right, r8.origin.y), fill);
    ASSERT_EQ(PX(r, left, NSMaxY(r8) - 1), background);
    ASSERT_EQ(PX(r, right, NSMaxY(r8) - 1), background);
    ASSERT_TRUE(PX(r, x, NSMaxY(r7) - 1) != fill && PX(r, x, NSMaxY(r7) - 1) != background);
}

static void test_selected_runs_are_one_block_with_round_outer_corners(void) {
    render_prepare_colours();
    CRShapeSource *source = [[CRShapeSource alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSTableView *table = make_table(&window, &scroll, source);
    pump();
    CRRender plain = render_view(table);
    unsigned background = PX(plain, 3, NSMidY(row_pixels(table, 0)));
    render_free(plain);
    select_rows(window, table);
    CRRender r = render_view(table);
    unsigned fill;
    check_shape(r, table, background, &fill);
    render_free(r);
    [window close];
}

static void test_the_shape_is_the_same_when_the_table_is_not_active(void) {
    render_prepare_colours();
    CRShapeSource *source = [[CRShapeSource alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSTableView *table = make_table(&window, &scroll, source);
    CRRender plain = render_view(table);
    unsigned background = PX(plain, 3, NSMidY(row_pixels(table, 0)));
    render_free(plain);
    select_rows(window, table);
    CRRender active = render_view(table);
    unsigned accent;
    check_shape(active, table, background, &accent);
    render_free(active);

    [window makeFirstResponder:nil]; /* the selection turns grey */
    pump();
    CRRender inactive = render_view(table);
    unsigned grey;
    check_shape(inactive, table, background, &grey);
    ASSERT_TRUE(grey != accent);
    ASSERT_TRUE(render_luminance(grey) > render_luminance(accent));
    render_free(inactive);
    [window close];
}

static void test_a_row_which_changes_from_single_to_joined_is_redrawn(void) {
    render_prepare_colours();
    CRShapeSource *source = [[CRShapeSource alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSTableView *table = make_table(&window, &scroll, source);
    CRRender plain = render_view(table);
    unsigned background = PX(plain, 3, NSMidY(row_pixels(table, 0)));
    render_free(plain);
    [window makeFirstResponder:table];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    pump();
    NSRect r2 = row_pixels(table, 2);
    int left = (int)r2.origin.x + 10;
    CRRender single = render_view(table);
    ASSERT_EQ(PX(single, left, r2.origin.y), background); /* a pill */
    ASSERT_EQ(PX(single, left, NSMaxY(r2) - 1), background);
    render_free(single);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 2)] byExtendingSelection:NO];
    pump();
    CRRender joined = render_view(table);
    ASSERT_EQ(PX(joined, left, r2.origin.y), background);        /* the top is still round */
    ASSERT_TRUE(PX(joined, left, NSMaxY(r2) - 1) != background); /* the bottom is square now */
    render_free(joined);
    [window close];
}

/* CR_TEST_SHOTS (a folder): selectionshape-<win|gtk3|gtk4>.png, a picture of the table with the runs, is written there */
static void test_picture_of_the_selected_runs(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    render_prepare_colours();
    CRShapeSource *source = [[CRShapeSource alloc] init];
    NSWindow *window;
    NSScrollView *scroll;
    NSTableView *table = make_table(&window, &scroll, source);
    select_rows(window, table);
    CRRender r = render_view(table);
    ASSERT_TRUE(r.pixels != NULL);
#ifdef _WIN32
    unsigned *copy = calloc((size_t)r.width * (size_t)r.height, 4);
    for (size_t i = 0; i < (size_t)r.width * (size_t)r.height; i++) copy[i] = r.pixels[i] | 0xff000000u;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(copy, (size_t)r.width, (size_t)r.height, 8, (size_t)r.width * 4, space,
                                                 kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    [png_data(image) writeToFile:[NSString stringWithFormat:@"%s/selectionshape-win.png", folder] atomically:YES];
    CGImageRelease(image);
    free(copy);
#else
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width,
                                                             r.height, r.width * 4);
    cairo_surface_write_to_png(s, [[NSString stringWithFormat:@"%s/selectionshape-gtk%d.png", folder, CR_GTK] UTF8String]);
    cairo_surface_destroy(s);
#endif
    render_free(r);
    [window close];
}
#endif

void run_selection_shape_tests(void) {
    [NSApplication sharedApplication];
#ifndef __APPLE__
    RUN_TEST(test_selected_runs_are_one_block_with_round_outer_corners);
    RUN_TEST(test_the_shape_is_the_same_when_the_table_is_not_active);
    RUN_TEST(test_a_row_which_changes_from_single_to_joined_is_redrawn);
    RUN_TEST(test_picture_of_the_selected_runs);
#endif
}
