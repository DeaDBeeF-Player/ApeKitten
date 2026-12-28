/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a paint hands to -drawRect: and what it leaves behind.
 *  - The dirty rect is the part of the view which the paint exposes (the clip of the toolkit) and which shows in its
 *    scroll view, in the view's own coordinates, flipped or not; not the whole view. A table with 50,000 rows draws
 *    the rows which show, not all of them. GTK 3 also paints the edges around what shows, which its scroll view keeps
 *    for the next scroll; after a small scroll all of what shows is drawn (GTK 3 and GTK 4).
 *  - A view which only its frame places, moved with every step of a scroll, makes no layout.
 *  - What a paint, a timer, an idle block or a block of the main queue autoreleases is released when it returns, and
 *    what a handler of the main loop autoreleases when the iteration of the loop ends (not when the program ends).
 * Suite "paintclip" (--suite=paintclip), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "render_view.h"
#import "../ApeKitten/AppKit/backend/_crb_app.h"
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
#include "win32/quiet_pump.h"
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(80);
#else
    cr_test_pump_steps_until_quiet(80, 1000);
#endif
}

/* An object which counts its birth and its death; the factory method returns it autoreleased */
static int g_made, g_freed;

@interface CRProbe : NSObject
+ (instancetype)probe;
- (int)touch;
@end
@implementation CRProbe
+ (instancetype)probe {
    g_made++;
    return [[CRProbe alloc] init];
}
- (int)touch {
    return 1;
}
- (void)dealloc {
    g_freed++;
}
@end

/* A view which remembers what its -drawRect: was given */
@interface CRDirtyView : NSView {
@public
    NSRect lastDirty;
    int draws;
    BOOL flippedView, makesProbes;
    NSSize fixedSize;
}
@end
@implementation CRDirtyView
- (NSSize)intrinsicContentSize {
    return fixedSize.height > 0 ? fixedSize : NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}
- (BOOL)isFlipped {
    return flippedView;
}
- (void)drawRect:(NSRect)dirtyRect {
    lastDirty = dirtyRect;
    draws++;
    [[NSColor redColor] setFill];
    NSRectFill(dirtyRect);
    if (makesProbes) [[CRProbe probe] touch];
}
@end

static NSWindow *window_with(NSView *content, NSSize size) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

#define ASSERT_NEAR_RECT(actual, expected) do { \
    NSRect got_ = (actual), want_ = (expected); \
    ASSERT_DOUBLE_EQ(got_.origin.x, want_.origin.x, 1.0); \
    ASSERT_DOUBLE_EQ(got_.origin.y, want_.origin.y, 1.0); \
    ASSERT_DOUBLE_EQ(got_.size.width, want_.size.width, 1.0); \
    ASSERT_DOUBLE_EQ(got_.size.height, want_.size.height, 1.0); \
} while (0)

/* --- The dirty rect --- */

/* The toolkit exposes a part of the view: -drawRect: gets that part, with the origin at the bottom left for a view
   which is not flipped (GTK 4 draws the whole widget and clips later: no clip reaches the view there) */
static void check_clip_is_the_dirty_rect(BOOL flipped) {
#if defined(CR_GTK) && CR_GTK == 4
    SKIP_TEST("GTK 4 records the whole widget, the clip comes after the view has drawn");
#else
    [NSApplication sharedApplication];
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    view->flippedView = flipped;
    NSWindow *window = window_with(view, NSMakeSize(200, 100));
    CGFloat height = view.bounds.size.height;
    ASSERT_TRUE(height > 60);
    view->draws = 0;
    CRRender r = render_view_clipped(view, YES, NSMakeRect(10, 20, 30, 40));
    render_free(r);
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_NEAR_RECT(view->lastDirty, flipped ? NSMakeRect(10, 20, 30, 40) : NSMakeRect(10, height - 60, 30, 40));
    /* with nothing clipped the view gets all of itself */
    view->draws = 0;
    [view setNeedsDisplay:YES]; /* (GTK 4 keeps what a widget drew until it is invalidated) */
    r = render_view(view);
    render_free(r);
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_NEAR_RECT(view->lastDirty, view.bounds);
    [window close];
#endif
}

static void test_paint_clip_is_the_dirty_rect_of_a_flipped_view(void) {
    check_clip_is_the_dirty_rect(YES);
}

static void test_paint_clip_is_the_dirty_rect_of_a_view_which_is_not_flipped(void) {
    check_clip_is_the_dirty_rect(NO);
}

/* A part of a view which is invalidated is the part which is painted again, not the whole view (GTK 3; the other
   backends paint the whole view when a part of it is invalidated) */
static void check_invalidated_part_is_what_paints(BOOL flipped) {
#if !defined(CR_GTK) || CR_GTK != 3
    SKIP_TEST("only GTK 3 invalidates a part of a widget");
#else
    [NSApplication sharedApplication];
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    view->flippedView = flipped;
    NSWindow *window = window_with(view, NSMakeSize(300, 200));
    CGFloat height = view.bounds.size.height;
    ASSERT_TRUE(height > 150);
    pump();
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(40, 20, 50, 30)];
    pump();
    ASSERT_TRUE(view->draws >= 1);
    /* the dirty rect is in the coordinates of the view, flipped or not: it is the part which was invalidated */
    ASSERT_NEAR_RECT(view->lastDirty, NSMakeRect(40, 20, 50, 30));
    /* several parts make one paint, which covers them */
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(10, 10, 20, 20)];
    [view setNeedsDisplayInRect:NSMakeRect(10, 100, 20, 20)];
    pump();
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_TRUE(view->lastDirty.size.height > 30 && view->lastDirty.size.height < 150);
    ASSERT_TRUE(view->lastDirty.size.width < 100);
    /* a part outside of the view paints nothing */
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(1000, 1000, 10, 10)];
    pump();
    ASSERT_EQ(view->draws, 0);
    /* the whole view still paints whole */
    [view setNeedsDisplay:YES];
    pump();
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_NEAR_RECT(view->lastDirty, view.bounds);
    [window close];
#endif
}

static void test_paint_invalidated_part_of_a_flipped_view_is_what_paints(void) {
    check_invalidated_part_is_what_paints(YES);
}

static void test_paint_invalidated_part_of_a_view_which_is_not_flipped_is_what_paints(void) {
    check_invalidated_part_is_what_paints(NO);
}

/* The same for a view which is not at the top left of its window (below a title bar of GTK, a menu bar, or in another
   view), also in a view which scrolls */
static void test_paint_invalidated_part_of_a_view_inside_another_is_what_paints(void) {
#if !defined(CR_GTK) || CR_GTK != 3
    SKIP_TEST("only GTK 3 invalidates a part of a widget");
#else
    [NSApplication sharedApplication];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSView *middle = [[NSView alloc] initWithFrame:NSMakeRect(30, 10, 250, 150)];
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(40, 20, 200, 60)];
    view->flippedView = YES;
    [content addSubview:middle];
    [middle addSubview:view];
    NSWindow *window = window_with(content, NSMakeSize(300, 200));
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(10, 5, 30, 20)];
    pump();
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_NEAR_RECT(view->lastDirty, NSMakeRect(10, 5, 30, 20));
    [window close];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, 120)];
    scroll.hasVerticalScroller = YES;
    NSView *document = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 2000)];
    [document addSubview:view];
    view.frame = NSMakeRect(20, 1000, 150, 60);
    scroll.documentView = document;
    window = window_with(scroll, NSMakeSize(220, 120));
    [document scrollRectToVisible:view.frame];
    pump();
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(10, 5, 30, 20)];
    pump();
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_NEAR_RECT(view->lastDirty, NSMakeRect(10, 5, 30, 20));
    [window close];
#endif
}

/* A view in a scroll view gets what shows of it, wherever it is scrolled to */
static void check_scrolled_view_gets_the_visible_part(BOOL flipped) {
    [NSApplication sharedApplication];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, 120)];
    scroll.hasVerticalScroller = YES;
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 10000)];
    view->flippedView = flipped;
    view->fixedSize = NSMakeSize(200, 10000);
    scroll.documentView = view;
    NSWindow *window = window_with(scroll, NSMakeSize(220, 120));
    [view scrollPoint:NSMakePoint(0, 5000)];
    pump();
    view->draws = 0;
    [view setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(scroll);
    render_free(r);
    ASSERT_TRUE(view->draws >= 1);
    NSRect visible = view.visibleRect;
    ASSERT_TRUE(visible.size.height > 50 && visible.size.height < 200);
    ASSERT_TRUE(visible.origin.y > 4000 && visible.origin.y < 6000);
    NSRect dirty = view->lastDirty;
    ASSERT_TRUE(dirty.size.height > 50);
#if defined(CR_GTK) && CR_GTK == 3
    /* GTK 3 paints a little more than what shows (around it, for the next scroll), not the whole view */
    ASSERT_TRUE(dirty.origin.y >= visible.origin.y - 400 && NSMaxY(dirty) <= NSMaxY(visible) + 400);
    ASSERT_TRUE(dirty.origin.y <= visible.origin.y + 1 && NSMaxY(dirty) >= NSMaxY(visible) - 1);
#else
    ASSERT_TRUE(dirty.origin.y >= visible.origin.y - 1 && NSMaxY(dirty) <= NSMaxY(visible) + 1);
#endif
    [window close];
}

static void test_paint_scrolled_flipped_view_gets_the_visible_part(void) {
    check_scrolled_view_gets_the_visible_part(YES);
}

static void test_paint_scrolled_view_which_is_not_flipped_gets_the_visible_part(void) {
    check_scrolled_view_gets_the_visible_part(NO);
}

/* A view which a scroll moves by less than what shows has all of what shows drawn afterwards, at the bottom (scrolled
   down) and at the top (scrolled up): GTK 3 keeps what was drawn around what shows (its scroll view's cache) and
   uses it when it scrolls, GTK 4 keeps what the view drew and moves it */
static void check_small_scroll_shows_all(BOOL flipped) {
    [NSApplication sharedApplication];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, 120)];
    scroll.hasVerticalScroller = YES;
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 10000)];
    view->flippedView = flipped;
    view->fixedSize = NSMakeSize(200, 10000);
    scroll.documentView = view;
    NSWindow *window = window_with(scroll, NSMakeSize(220, 120));
    CGFloat start = flipped ? 5000 : 10000 - 5000 - 120;
    [view scrollPoint:NSMakePoint(0, start)];
    pump();
    [view setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(scroll);
    render_free(r);
    /* down by 40 points (a turn of the wheel), then up by 80 */
    CGFloat steps[2] = { 40, -80 };
    for (int s = 0; s < 2; s++) {
        NSRect shown = scroll.documentVisibleRect;
        CGFloat y = shown.origin.y + (flipped ? steps[s] : -steps[s]);
        [view scrollPoint:NSMakePoint(0, y)];
        pump();
        r = render_view(scroll);
        ASSERT_TRUE(r.height > 100);
        int height = (int)scroll.documentVisibleRect.size.height;
        ASSERT_TRUE(height > 80 && height <= r.height);
        /* the view fills what it draws with red: every row which shows is red (none is left empty) */
        int empty = 0, firstEmpty = -1;
        for (int row = 2; row < height - 2; row++) {
            if (render_colour_distance(render_pixel(r, 40, row), 0xff0000) > 60) {
                if (firstEmpty < 0) firstEmpty = row;
                empty++;
            }
        }
        if (empty) fprintf(stderr, "    step %d: %d rows of %d are not drawn, the first at %d\n", s, empty, height, firstEmpty);
        ASSERT_EQ(empty, 0);
        render_free(r);
    }
    [window close];
}

/* The scroll view gets larger, in each direction alone and in both, while its content keeps its size: the part of the
   content which shows now and did not before is drawn too */
static void check_enlarged_scroll_view_shows_all(BOOL flipped, NSSize size) {
    [NSApplication sharedApplication];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, 120)];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 2000, 10000)];
    view->flippedView = flipped;
    view->fixedSize = NSMakeSize(2000, 10000);
    scroll.documentView = view;
    NSWindow *window = window_with(scroll, NSMakeSize(220, 120));
    [view scrollPoint:NSMakePoint(500, 5000)];
    pump();
    CRRender r = render_view(scroll);
    render_free(r);
    [window setContentSize:size];
    pump();
    NSSize shown = scroll.documentVisibleRect.size;
    r = render_view(scroll);
    int empty = 0, firstX = -1, firstY = -1;
    /* (GTK's scrollers lie over the right and the lower edge) */
    for (int y = 2; y < (int)shown.height - 20; y += 3) {
        for (int x = 2; x < (int)shown.width - 20; x += 3) {
            if (render_colour_distance(render_pixel(r, x, y), 0xff0000) <= 60) continue;
            if (!empty++) {
                firstX = x;
                firstY = y;
            }
        }
    }
    render_free(r);
    [window close];
    if (empty) {
        fprintf(stderr, "    %g x %g shown: %d points are not drawn, the first at %d, %d\n", shown.width, shown.height,
                empty, firstX, firstY);
    }
    ASSERT_TRUE(shown.width > size.width - 40 && shown.height > size.height - 40);
    ASSERT_EQ(empty, 0);
}

static void test_paint_enlarged_scroll_view_shows_all_of_a_flipped_view(void) {
    check_enlarged_scroll_view_shows_all(YES, NSMakeSize(420, 120));
    check_enlarged_scroll_view_shows_all(YES, NSMakeSize(220, 320));
    check_enlarged_scroll_view_shows_all(YES, NSMakeSize(420, 320));
}

static void test_paint_enlarged_scroll_view_shows_all_of_a_view_which_is_not_flipped(void) {
    check_enlarged_scroll_view_shows_all(NO, NSMakeSize(420, 120));
    check_enlarged_scroll_view_shows_all(NO, NSMakeSize(220, 320));
    check_enlarged_scroll_view_shows_all(NO, NSMakeSize(420, 320));
}

/* GTK 3: the scrolled window's viewport keeps a picture a little larger than what shows and paints the content into
   its edges, outside of what shows: -drawRect: gets that part, not an empty rect (else that part stays empty and
   shows so after the next turn of the wheel) */
static void check_paint_outside_what_shows(BOOL flipped) {
#if !defined(CR_GTK) || CR_GTK != 3
    SKIP_TEST("only GTK 3 paints a view in a scroll view outside of what shows");
#else
    [NSApplication sharedApplication];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, 120)];
    scroll.hasVerticalScroller = YES;
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 10000)];
    view->flippedView = flipped;
    view->fixedSize = NSMakeSize(200, 10000);
    scroll.documentView = view;
    NSWindow *window = window_with(scroll, NSMakeSize(220, 120));
    [view scrollPoint:NSMakePoint(0, flipped ? 5000 : 10000 - 5000 - 120)];
    pump();
    NSRect visible = view.visibleRect;
    ASSERT_TRUE(visible.size.height > 50 && visible.size.height < 200);
    /* 40 pixels, 30 below what shows (from the top of the widget) */
    CGFloat top = 5000 + visible.size.height + 30;
    view->draws = 0;
    view->lastDirty = NSZeroRect;
    CRRender r = render_view_clipped(view, YES, NSMakeRect(0, top, 200, 40));
    render_free(r);
    ASSERT_TRUE(view->draws >= 1);
    ASSERT_NEAR_RECT(view->lastDirty, NSMakeRect(0, flipped ? top : 10000 - top - 40, 200, 40));
    [window close];
#endif
}

static void test_paint_flipped_view_outside_of_what_shows(void) {
    check_paint_outside_what_shows(YES);
}

static void test_paint_view_which_is_not_flipped_outside_of_what_shows(void) {
    check_paint_outside_what_shows(NO);
}

static void test_paint_small_scroll_of_a_flipped_view_shows_all(void) {
    check_small_scroll_shows_all(YES);
}

static void test_paint_small_scroll_of_a_view_which_is_not_flipped_shows_all(void) {
    check_small_scroll_shows_all(NO);
}

/* A table draws the rows of the dirty rect, not all of its 50,000 */
@interface NSTableView (CRRowCountForTests)
- (void)_drawDecorationsOfRow:(NSInteger)row rect:(NSRect)rect selected:(BOOL)selected emphasized:(BOOL)emphasized;
@end

@interface CRRowTable : NSTableView {
@public
    int rowsDrawn;
    NSInteger minRow, maxRow;
}
@end
@implementation CRRowTable
- (void)_drawDecorationsOfRow:(NSInteger)row rect:(NSRect)rect selected:(BOOL)selected emphasized:(BOOL)emphasized {
    rowsDrawn++;
    if (row < minRow) minRow = row;
    if (row > maxRow) maxRow = row;
    [super _drawDecorationsOfRow:row rect:rect selected:selected emphasized:emphasized];
}
@end

@interface CRRowSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation CRRowSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return 50000;
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTextField *field = [tableView makeViewWithIdentifier:@"cell" owner:self];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = @"cell";
    }
    field.stringValue = [NSString stringWithFormat:@"row %ld", (long)row];
    return field;
}
@end

static void test_paint_table_draws_the_rows_which_show(void) {
    [NSApplication sharedApplication];
    CRRowSource *source = [[CRRowSource alloc] init];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    scroll.hasVerticalScroller = YES;
    CRRowTable *table = [[CRRowTable alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 300;
    [table addTableColumn:column];
    table.headerView = nil;
    table.dataSource = source;
    table.delegate = source;
    scroll.documentView = table;
    NSWindow *window = window_with(scroll, NSMakeSize(320, 240));

    /* the top */
    table->rowsDrawn = 0;
    table->minRow = NSIntegerMax;
    table->maxRow = -1;
    [table setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(scroll);
    render_free(r);
    ASSERT_TRUE(table->rowsDrawn > 5);
    ASSERT_TRUE(table->rowsDrawn < 60);
    ASSERT_EQ(table->minRow, 0);

    /* far down */
    [table scrollRowToVisible:30000];
    pump();
    table->rowsDrawn = 0;
    table->minRow = NSIntegerMax;
    table->maxRow = -1;
    [table setNeedsDisplay:YES];
    pump();
    r = render_view(scroll);
    render_free(r);
    NSRect visible = table.visibleRect;
#if defined(CR_GTK) && CR_GTK == 3
    /* (GTK 3 also paints the edges around what shows, which its scroll view keeps for the next scroll) */
    CGFloat edge = 150;
#else
    CGFloat edge = 0;
#endif
    NSInteger first = [table rowAtPoint:NSMakePoint(10, NSMinY(visible) + 1 - edge)];
    NSInteger last = [table rowAtPoint:NSMakePoint(10, NSMaxY(visible) - 1 + edge)];
    ASSERT_TRUE(first > 20000);
    ASSERT_TRUE(table->rowsDrawn > 5);
    ASSERT_TRUE(table->rowsDrawn < 60);
    ASSERT_TRUE(table->minRow >= first - 1);
    ASSERT_TRUE(table->maxRow <= last + 1);
    [window close];
}

/* --- A view which the program moves with every step of a scroll --- */

/* Counts how often a layout asks for its size */
@interface CRMeasuredView : NSView {
@public
    int measured;
}
@end
@implementation CRMeasuredView
- (NSSize)intrinsicContentSize {
    measured++;
    return NSMakeSize(20, 20);
}
@end

/* A title over the content, in blue */
@interface CRStickyTitle : NSView
@end
@implementation CRStickyTitle
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor blueColor] setFill];
    NSRectFill(self.bounds);
}
@end

@interface CRStickyFixture : NSObject {
@public
    NSWindow *window;
    NSScrollView *scroll;
    CRDirtyView *document;
    CRStickyTitle *title;
    CRMeasuredView *inside, *beside; /* in the document, and in the window beside the scroll view */
}
@end
@implementation CRStickyFixture
@end

static CRStickyFixture *sticky_fixture(BOOL flipped) {
    [NSApplication sharedApplication];
    CRStickyFixture *f = [[CRStickyFixture alloc] init];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    f->beside = [[CRMeasuredView alloc] init];
    f->beside.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:f->beside];
    f->scroll = [[NSScrollView alloc] init];
    f->scroll.hasVerticalScroller = YES;
    f->scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:f->scroll];
    [f->beside.leadingAnchor constraintEqualToAnchor:root.leadingAnchor].active = YES;
    [f->beside.topAnchor constraintEqualToAnchor:root.topAnchor].active = YES;
    [f->scroll.leadingAnchor constraintEqualToAnchor:f->beside.trailingAnchor].active = YES;
    [f->scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor].active = YES;
    [f->scroll.topAnchor constraintEqualToAnchor:root.topAnchor].active = YES;
    [f->scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor].active = YES;
    f->document = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 3000)];
    f->document->flippedView = flipped;
    f->inside = [[CRMeasuredView alloc] init];
    f->inside.translatesAutoresizingMaskIntoConstraints = NO;
    [f->document addSubview:f->inside];
    [f->inside.leadingAnchor constraintEqualToAnchor:f->document.leadingAnchor].active = YES;
    [f->inside.topAnchor constraintEqualToAnchor:f->document.topAnchor].active = YES;
    f->title = [[CRStickyTitle alloc] initWithFrame:NSMakeRect(0, 1000, 100, 22)];
    [f->document addSubview:f->title];
    f->scroll.documentView = f->document;
    f->window = window_with(root, NSMakeSize(300, 200));
    [f->document scrollPoint:NSMakePoint(0, 1000)];
    pump();
    return f;
}

/* The rows of the scroll view (from the top) in which the title is seen at x = 50: the first and how many */
static void title_rows(CRStickyFixture *f, int *first, int *count) {
    CRRender r = render_view(f->scroll);
    *first = -1;
    *count = 0;
    for (int row = 0; row < r.height; row++) {
        if (render_colour_distance(render_pixel(r, 50, row), 0x0000ff) > 60) continue;
        if (*first < 0) *first = row;
        ++*count;
    }
    render_free(r);
}

/* The title goes along with the scroll, as a view in the document whose frame is set at each step. That is no reason to
   lay out anything: neither the document nor the window. */
static void check_view_moved_in_a_scroll_makes_no_layout(BOOL flipped) {
    CRStickyFixture *f = sticky_fixture(flipped);
    ASSERT_TRUE(f->inside->measured > 0 && f->beside->measured > 0);
    for (int step = 0; step < 3; step++) {
        CGFloat y = 1000 + 30 * (step + 1);
        [f->document scrollPoint:NSMakePoint(0, y)];
        /* (the scrollbar of GTK 3 has the window laid out while it shows the scroll: only the title counts here) */
        for (int i = 0; i < 20; i++) {
            f->inside->measured = f->beside->measured = 0;
            pump();
            if (f->beside->measured == 0) break;
        }
        ASSERT_EQ(f->beside->measured, 0);
        f->inside->measured = 0;
        NSRect shown = f->scroll.documentVisibleRect;
        ASSERT_DOUBLE_EQ(shown.origin.y, y, 0.5);
        /* at the top of what shows, and 5 points further down each time */
        CGFloat from = 5 * step;
        f->title.frame = NSMakeRect(0, flipped ? y + from : NSMaxY(shown) - 22 - from, 100, 22);
        pump();
        ASSERT_EQ(f->inside->measured, 0);
        ASSERT_EQ(f->beside->measured, 0);
        ASSERT_NEAR_RECT([f->title convertRect:f->title.bounds toView:f->document], f->title.frame);
        int first, count;
        title_rows(f, &first, &count);
        ASSERT_EQ(first, (int)from);
        ASSERT_EQ(count, 22);
    }
    [f->window close];
}

static void test_paint_view_moved_in_a_scroll_makes_no_layout_in_a_flipped_view(void) {
    check_view_moved_in_a_scroll_makes_no_layout(YES);
}

static void test_paint_view_moved_in_a_scroll_makes_no_layout_in_a_view_which_is_not_flipped(void) {
    check_view_moved_in_a_scroll_makes_no_layout(NO);
}

/* The view around a moved one is painted where the moved one was and is now, not as a whole (GTK 3; the other backends
   paint the whole view) */
static void test_paint_view_around_a_moved_one_is_painted_in_part(void) {
#if !defined(CR_GTK) || CR_GTK != 3
    SKIP_TEST("only GTK 3 paints a part of a widget");
#else
    CRStickyFixture *f = sticky_fixture(YES);
    f->title.frame = NSMakeRect(0, 1010, 100, 22);
    pump();
    f->document->draws = 0;
    f->title.frame = NSMakeRect(0, 1040, 100, 22);
    pump();
    ASSERT_TRUE(f->document->draws >= 1);
    ASSERT_NEAR_RECT(f->document->lastDirty, NSMakeRect(0, 1010, 100, 52));
    [f->window close];
#endif
}

/* A part of a subview which lies outside of its view goes with the view when that is moved or hidden: what is behind is
   painted again there too */
static void test_paint_covers_what_sticks_out_of_a_moved_view(void) {
    [NSApplication sharedApplication];
    CRDirtyView *root = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    root->flippedView = YES;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(100, 60, 40, 40)];
    [box addSubview:[[CRStickyTitle alloc] initWithFrame:NSMakeRect(-30, -10, 100, 60)]];
    [root addSubview:box];
    NSWindow *window = window_with(root, NSMakeSize(300, 200));
    NSRect whole = NSMakeRect(70, 50, 100, 60);
    root->draws = 0;
    box.hidden = YES;
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_TRUE(NSContainsRect(root->lastDirty, whole));
    root->draws = 0;
    box.hidden = NO;
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_TRUE(NSContainsRect(root->lastDirty, whole));
    root->draws = 0;
    box.frame = NSMakeRect(100, 120, 40, 40);
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_TRUE(NSContainsRect(root->lastDirty, whole));
    ASSERT_TRUE(NSContainsRect(root->lastDirty, NSOffsetRect(whole, 0, 60)));
    [window close];
}

/* The same after the view got another size, which its subview does not follow: hidden, shown, moved, clipped, and with the
   subview taken out. A view which clips has only itself painted. */
static void test_paint_covers_what_sticks_out_of_a_resized_view(void) {
    [NSApplication sharedApplication];
    CRDirtyView *root = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    root->flippedView = YES;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(100, 60, 40, 40)];
    CRStickyTitle *title = [[CRStickyTitle alloc] initWithFrame:NSMakeRect(-30, -10, 100, 60)];
    [box addSubview:title];
    [root addSubview:box];
    NSWindow *window = window_with(root, NSMakeSize(300, 200));
    NSRect whole = NSMakeRect(70, 50, 100, 60);
    [box setFrameSize:NSMakeSize(50, 40)];
    pump();
    for (int step = 0; step < 7; step++) {
        root->draws = 0;
        if (step == 0) box.hidden = YES;
        if (step == 1) box.hidden = NO;
        if (step == 2) box.frame = NSMakeRect(100, 120, 50, 40);
        if (step == 3) box.frame = NSMakeRect(100, 60, 60, 40);
        if (step == 4) box.clipsToBounds = YES;
        if (step == 5) box.clipsToBounds = NO;
        if (step == 6) [title removeFromSuperview];
        pump();
        ASSERT_TRUE(root->draws >= 1);
        ASSERT_TRUE(NSContainsRect(root->lastDirty, whole));
        if (step == 2) ASSERT_TRUE(NSContainsRect(root->lastDirty, NSOffsetRect(whole, 0, 60)));
#if defined(CR_GTK) && CR_GTK == 3
        if (step != 4) continue;
        /* (the other backends paint the whole view) */
        root->draws = 0;
        box.needsDisplay = YES;
        pump();
        ASSERT_TRUE(root->draws >= 1);
        ASSERT_NEAR_RECT(root->lastDirty, box.frame);
#endif
    }
    [window close];
}

/* The shadow of a view's layer goes with the view too, and what it leaves when it changes is painted */
static void test_paint_covers_the_shadow_of_a_layer(void) {
    [NSApplication sharedApplication];
    CRDirtyView *root = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    root->flippedView = YES;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(100, 60, 40, 40)];
    box.wantsLayer = YES;
    box.layer.backgroundColor = [NSColor blueColor].CGColor;
    box.layer.shadowOpacity = 1;
    box.layer.shadowRadius = 0;
    box.layer.shadowOffset = CGSizeMake(30, 0);
    [root addSubview:box];
    NSWindow *window = window_with(root, NSMakeSize(300, 200));
    NSRect right = NSMakeRect(100, 60, 70, 40), left = NSMakeRect(70, 60, 70, 40);
    root->draws = 0;
    box.layer.shadowOffset = CGSizeMake(-30, 0);
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_TRUE(NSContainsRect(root->lastDirty, NSUnionRect(left, right)));
    root->draws = 0;
    box.frame = NSMakeRect(100, 120, 40, 40);
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_TRUE(NSContainsRect(root->lastDirty, NSUnionRect(left, NSOffsetRect(left, 0, 60))));
    root->draws = 0;
    box.layer.shadowOpacity = 0;
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_TRUE(NSContainsRect(root->lastDirty, NSOffsetRect(left, 0, 60)));
#if defined(CR_GTK) && CR_GTK == 3
    root->draws = 0;
    box.needsDisplay = YES;
    pump();
    ASSERT_TRUE(root->draws >= 1);
    ASSERT_NEAR_RECT(root->lastDirty, box.frame);
#endif
    [window close];
}

/* A frame which counts for others is laid out: a view tied to the moved one by a constraint follows it, the views in one
   which gets another size keep to its edges, and a moved view stays where it is in the next layout */
static void test_paint_view_moved_with_others_tied_to_it_is_laid_out(void) {
    CRStickyFixture *f = sticky_fixture(YES);
    NSView *follower = [[NSView alloc] init];
    follower.translatesAutoresizingMaskIntoConstraints = NO;
    [f->document addSubview:follower];
    [follower.leadingAnchor constraintEqualToAnchor:f->title.trailingAnchor constant:4].active = YES;
    [follower.topAnchor constraintEqualToAnchor:f->inside.bottomAnchor].active = YES;
    [follower.widthAnchor constraintEqualToConstant:10].active = YES;
    [follower.heightAnchor constraintEqualToConstant:12].active = YES;
    pump();
    f->title.frame = NSMakeRect(0, 1050, 60, 22);
    pump();
    ASSERT_NEAR_RECT(follower.frame, NSMakeRect(64, 20, 10, 12));
    [follower removeFromSuperview];

    NSView *part = [[NSView alloc] initWithFrame:NSMakeRect(50, 0, 10, 22)];
    part.autoresizingMask = NSViewMinXMargin;
    [f->title addSubview:part];
    pump();
    f->title.frame = NSMakeRect(20, 1060, 90, 22);
    pump();
    ASSERT_NEAR_RECT(part.frame, NSMakeRect(80, 0, 10, 22));
    ASSERT_NEAR_RECT([part convertRect:part.bounds toView:f->document], NSMakeRect(100, 1060, 10, 22));
    [part removeFromSuperview];
    pump();

    f->title.frame = NSMakeRect(0, 1035, 100, 22);
    [f->window setContentSize:NSMakeSize(320, 220)];
    pump();
    ASSERT_NEAR_RECT(f->title.frame, NSMakeRect(0, 1035, 100, 22));
    [f->document scrollPoint:NSMakePoint(0, 1000)];
    pump();
    int first, count;
    title_rows(f, &first, &count);
    ASSERT_EQ(first, 35);
    ASSERT_EQ(count, 22);
    [f->window close];
}

/* --- A split view --- */

@interface CRDrawnSplit : NSSplitView {
@public
    NSRect painted; /* all paints together: a scroll bar which fades has the part under it painted too */
}
@end
@implementation CRDrawnSplit
- (void)drawRect:(NSRect)dirtyRect {
    painted = NSUnionRect(painted, dirtyRect);
    [super drawRect:dirtyRect];
}
@end

@interface NSSplitView (CRCollapsingForTests)
- (void)_setSubview:(NSView *)view collapsed:(BOOL)collapsed;
@end

@interface CRSplitFixture : NSObject {
@public
    NSWindow *window;
    CRDrawnSplit *split;
    CRDirtyView *other, *document; /* the first pane, and what the second one scrolls */
}
@end
@implementation CRSplitFixture
@end

static CRSplitFixture *split_fixture(BOOL vertical) {
    [NSApplication sharedApplication];
    CRSplitFixture *f = [[CRSplitFixture alloc] init];
    f->split = [[CRDrawnSplit alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    f->split.vertical = vertical;
    f->other = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, vertical ? 150 : 500, vertical ? 400 : 150)];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, vertical ? 341 : 500, vertical ? 400 : 241)];
    scroll.hasVerticalScroller = YES;
    f->document = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 10000)];
    f->document->flippedView = YES;
    f->document->fixedSize = NSMakeSize(200, 10000);
    scroll.documentView = f->document;
    [f->split addArrangedSubview:f->other];
    [f->split addArrangedSubview:scroll];
    f->window = window_with(f->split, NSMakeSize(500, 400));
    [f->document scrollPoint:NSMakePoint(0, 1000)];
    pump();
    return f;
}

#if defined(CR_GTK) && CR_GTK == 3
/* The part of the window which is painted */
static gboolean add_damage(GtkWidget *widget, cairo_t *cr, gpointer data) {
    GdkRectangle clip, *damage = data;
    if (!gdk_cairo_get_clip_rectangle(cr, &clip)) return FALSE;
    if (damage->width > 0) gdk_rectangle_union(damage, &clip, damage);
    else *damage = clip;
    return FALSE;
}
#endif

/* What scrolls in one pane is no reason to paint the other one */
static void check_scroll_in_a_pane_leaves_the_other_one(BOOL vertical) {
#ifdef _WIN32
    SKIP_TEST("the window is painted whole");
#else
    CRSplitFixture *f = split_fixture(vertical);
#if CR_GTK == 3
    GdkRectangle damage = { 0, 0, 0, 0 };
    GtkWidget *top = gtk_widget_get_toplevel((GtkWidget *)[f->split _peer]);
    gulong handler = g_signal_connect(top, "draw", G_CALLBACK(add_damage), &damage);
#endif
    f->other->draws = f->document->draws = 0;
    for (int step = 1; step <= 3; step++) {
        [f->document scrollPoint:NSMakePoint(0, 1000 + 40 * step)];
        pump();
    }
#if CR_GTK == 3
    g_signal_handler_disconnect(top, handler);
    fprintf(stderr, "    painted of the window: %d x %d at %d, %d\n", damage.width, damage.height, damage.x, damage.y);
#endif
    ASSERT_TRUE(f->document->draws >= 1);
    ASSERT_EQ(f->other->draws, 0);
#if CR_GTK == 3
    ASSERT_TRUE(damage.width > 0);
    ASSERT_TRUE(vertical ? damage.width < 350 : damage.height < 250);
#endif
    [f->window close];
#endif
}

static void test_paint_scroll_in_a_pane_leaves_the_pane_beside_it(void) {
    check_scroll_in_a_pane_leaves_the_other_one(YES);
}

static void test_paint_scroll_in_a_pane_leaves_the_pane_above_it(void) {
    check_scroll_in_a_pane_leaves_the_other_one(NO);
}

/* The split view is painted again, all of it, when its dividers or panes change */
static void check_split_view_paints_what_changes(BOOL vertical) {
    CRSplitFixture *f = split_fixture(vertical);
    CRDrawnSplit *split = f->split;
    NSView *wide = [[NSView alloc] init];
    wide.translatesAutoresizingMaskIntoConstraints = NO;
    [f->other addSubview:wide];
    NSLayoutConstraint *least = vertical ? [wide.widthAnchor constraintEqualToConstant:20]
                                         : [wide.heightAnchor constraintEqualToConstant:20];
    least.active = YES;
    [wide.leadingAnchor constraintEqualToAnchor:f->other.leadingAnchor].active = YES;
    [wide.topAnchor constraintEqualToAnchor:f->other.topAnchor].active = YES;
    [f->other.trailingAnchor constraintGreaterThanOrEqualToAnchor:wide.trailingAnchor].active = YES;
    [f->other.bottomAnchor constraintGreaterThanOrEqualToAnchor:wide.bottomAnchor].active = YES;
    pump();
    for (int step = 0; step < 10; step++) {
        split->painted = NSZeroRect;
        if (step == 0) [split setPosition:180 ofDividerAtIndex:0];
        if (step == 1) {
            for (int part = 0; part < 3; part++) {
                CGFloat along = 184 - (part ? 40 : 0);
                NSEvent *event = [[NSEvent alloc] init];
                event.type = part == 0 ? NSEventTypeLeftMouseDown : part == 1 ? NSEventTypeLeftMouseDragged : NSEventTypeLeftMouseUp;
                event.window = f->window;
                event.clickCount = 1;
                event.locationInWindow = [split convertPoint:vertical ? NSMakePoint(along, 20) : NSMakePoint(20, along) toView:nil];
                if (part == 0) [split mouseDown:event];
                else if (part == 1) [split mouseDragged:event];
                else [split mouseUp:event];
            }
        }
        /* (what is in a pane moves the divider: only the layout knows it) */
        if (step == 2) least.constant = 220;
        if (step == 3) f->other.hidden = YES;
        if (step == 4) f->other.hidden = NO;
        if (step == 5) [split _setSubview:f->other collapsed:YES];
        if (step == 6) [split _setSubview:f->other collapsed:NO];
        if (step == 7) [f->window setContentSize:NSMakeSize(560, 400)];
        if (step == 8) [f->window setContentSize:NSMakeSize(560, 460)];
        if (step == 9) split.dividerStyle = NSSplitViewDividerStyleThin;
        pump();
        NSRect frame = f->other.frame;
        CGFloat size = vertical ? frame.size.width : frame.size.height;
        if (step == 0) ASSERT_DOUBLE_EQ(size, 180, 1.0);
        if (step == 1) ASSERT_DOUBLE_EQ(size, 140, 1.0);
        if (step == 2) ASSERT_DOUBLE_EQ(size, 220, 1.0);
        BOOL whole = NSContainsRect(NSInsetRect(split->painted, -1, -1), split.bounds);
        if (!whole) {
            fprintf(stderr, "    step %d: painted %g x %g\n", step, split->painted.size.width, split->painted.size.height);
        }
        ASSERT_TRUE(whole);
    }
    [f->window close];
}

static void test_paint_split_view_paints_what_changes_with_panes_side_by_side(void) {
    check_split_view_paints_what_changes(YES);
}

static void test_paint_split_view_paints_what_changes_with_stacked_panes(void) {
    check_split_view_paints_what_changes(NO);
}

/* --- Autoreleased objects --- */

static void test_paint_autoreleased_objects_go_with_the_paint(void) {
    [NSApplication sharedApplication];
    CRDirtyView *view = [[CRDirtyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    view->makesProbes = YES;
    NSWindow *window = window_with(view, NSMakeSize(200, 100));
    g_made = g_freed = 0;
#ifdef _WIN32
    /* the window's own paint, from its procedure */
    _CRWin32Window *w = _cr_win32_view_window(_cr_win32_view([view _peer]));
    ASSERT_TRUE(w && w->hwnd);
    [view setNeedsDisplay:YES]; /* (InvalidateRect alone has the picture copied to the screen again, not painted) */
    UpdateWindow(w->hwnd);
#else
    [view setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(view);
    render_free(r);
#endif
    ASSERT_TRUE(g_made >= 1);
    ASSERT_EQ(g_freed, g_made);    [window close];
}

static void test_paint_autoreleased_objects_go_with_the_idle_block(void) {
    [NSApplication sharedApplication];
    g_made = g_freed = 0;
    _crb_app_perform_when_idle(^{
        [[CRProbe probe] touch];
    });
    pump();
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

static void test_paint_autoreleased_objects_go_with_the_timer(void) {
    [NSApplication sharedApplication];
    g_made = g_freed = 0;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:NO block:^(NSTimer *t) {
        [[CRProbe probe] touch];
    }];
    ASSERT_TRUE(timer != nil);
    pump();
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

static void test_paint_autoreleased_objects_go_with_the_main_queue_block(void) {
    [NSApplication sharedApplication];
    g_made = g_freed = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[CRProbe probe] touch];
    });
    pump();
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

#ifndef _WIN32
/* A handler which knows nothing of pools (a signal handler of a widget, an idle source): the loop of -run has a pool
   for each iteration, so what it autoreleased is gone in a later one */
static int g_freedBeforeStop = 0;

static gboolean raw_handler(gpointer data) {
    [[CRProbe probe] touch];
    return G_SOURCE_REMOVE;
}

static gboolean raw_stop(gpointer data) {
    g_freedBeforeStop = g_made == 1 && g_freed == 1;
    _crb_app_stop();
    return G_SOURCE_REMOVE;
}

static void test_paint_autoreleased_objects_go_with_the_iteration_of_the_loop(void) {
    [NSApplication sharedApplication];
    g_made = g_freed = 0;
    g_freedBeforeStop = 0;
    g_idle_add(raw_handler, NULL);
    g_timeout_add(60, raw_stop, NULL);
    _crb_app_run();
    ASSERT_TRUE(g_freedBeforeStop);
    ASSERT_TRUE(!_crb_app_is_running());
}
#endif

void run_paint_clip_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_paint_clip_is_the_dirty_rect_of_a_flipped_view);
    RUN_TEST(test_paint_clip_is_the_dirty_rect_of_a_view_which_is_not_flipped);
    RUN_TEST(test_paint_invalidated_part_of_a_flipped_view_is_what_paints);
    RUN_TEST(test_paint_invalidated_part_of_a_view_which_is_not_flipped_is_what_paints);
    RUN_TEST(test_paint_invalidated_part_of_a_view_inside_another_is_what_paints);
    RUN_TEST(test_paint_scrolled_flipped_view_gets_the_visible_part);
    RUN_TEST(test_paint_scrolled_view_which_is_not_flipped_gets_the_visible_part);
    RUN_TEST(test_paint_flipped_view_outside_of_what_shows);
    RUN_TEST(test_paint_view_which_is_not_flipped_outside_of_what_shows);
    RUN_TEST(test_paint_small_scroll_of_a_flipped_view_shows_all);
    RUN_TEST(test_paint_small_scroll_of_a_view_which_is_not_flipped_shows_all);
    RUN_TEST(test_paint_enlarged_scroll_view_shows_all_of_a_flipped_view);
    RUN_TEST(test_paint_enlarged_scroll_view_shows_all_of_a_view_which_is_not_flipped);
    RUN_TEST(test_paint_table_draws_the_rows_which_show);
    RUN_TEST(test_paint_view_moved_in_a_scroll_makes_no_layout_in_a_flipped_view);
    RUN_TEST(test_paint_view_moved_in_a_scroll_makes_no_layout_in_a_view_which_is_not_flipped);
    RUN_TEST(test_paint_view_around_a_moved_one_is_painted_in_part);
    RUN_TEST(test_paint_covers_what_sticks_out_of_a_moved_view);
    RUN_TEST(test_paint_covers_what_sticks_out_of_a_resized_view);
    RUN_TEST(test_paint_covers_the_shadow_of_a_layer);
    RUN_TEST(test_paint_view_moved_with_others_tied_to_it_is_laid_out);
    RUN_TEST(test_paint_scroll_in_a_pane_leaves_the_pane_beside_it);
    RUN_TEST(test_paint_scroll_in_a_pane_leaves_the_pane_above_it);
    RUN_TEST(test_paint_split_view_paints_what_changes_with_panes_side_by_side);
    RUN_TEST(test_paint_split_view_paints_what_changes_with_stacked_panes);
    RUN_TEST(test_paint_autoreleased_objects_go_with_the_paint);
    RUN_TEST(test_paint_autoreleased_objects_go_with_the_idle_block);
    RUN_TEST(test_paint_autoreleased_objects_go_with_the_timer);
    RUN_TEST(test_paint_autoreleased_objects_go_with_the_main_queue_block);
#ifndef _WIN32
    RUN_TEST(test_paint_autoreleased_objects_go_with_the_iteration_of_the_loop);
#endif
}
