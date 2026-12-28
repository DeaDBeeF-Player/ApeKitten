/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What of a window is painted again on Windows: only what has changed, and of a scrolled view only what came into sight,
 * the rest is moved. Every test of a picture compares it with one which was painted whole in the same state
 * (win32/paint_compare.h), at the scales 100, 125, 150 and 200 %.
 * Suite "win32_repaint".
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/_CRAnimation.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "win32/paint_compare.h"
#import "test_harness.h"
#include "win32/quiet_pump.h"

#define WIDTH 301
#define HEIGHT 203

static const double g_scales[] = { 1, 1.25, 1.5, 2 };
#define SCALE_COUNT (int)(sizeof(g_scales) / sizeof(g_scales[0]))

#define ASSERT_PAINTS_THE_SAME(window, what) ASSERT_TRUE(cr_test_paints_the_same(window, what))

static void pump(void) {
    cr_test_pump_until_quiet(50);
}

/* --- Views with a picture in which a wrong place shows --- */

@interface CRPaintedView : NSView {
@public
    NSColor *back;  /* nil: what is behind shows */
    NSColor *front; /* of what is drawn over it */
    NSRect spot;    /* a part which can change alone */
    int draws;
    NSRect lastDirty;
    BOOL plain;            /* nothing is drawn over the background */
    BOOL invalidatesItself; /* as a view does which wants to be drawn for ever */
    BOOL alternates;        /* the background is another one each time */
}
@end

@implementation CRPaintedView

- (BOOL)isFlipped { return YES; }

- (void)drawRect:(NSRect)dirtyRect {
    draws++;
    lastDirty = dirtyRect;
    if (invalidatesItself) [self setNeedsDisplay:YES];
    if (alternates) {
        static BOOL odd;
        odd = !odd;
        back = odd ? [NSColor redColor] : [NSColor blueColor];
    }
    if (back) {
        [back setFill];
        NSRectFill(dirtyRect);
    }
    if (!plain) [self drawRows:dirtyRect];
    if (!NSIsEmptyRect(spot)) {
        [[NSColor redColor] setFill];
        [NSBezierPath fillRect:spot];
    }
}

- (void)drawRows:(NSRect)dirtyRect {
    [front ?: [NSColor blackColor] setFill];
    int first = (int)(NSMinY(dirtyRect) / 17) - 1, last = (int)(NSMaxY(dirtyRect) / 17) + 1;
    NSDictionary *look = @{ NSFontAttributeName : [NSFont systemFontOfSize:11],
                            NSForegroundColorAttributeName : front ?: [NSColor blackColor] };
    for (int row = first < 0 ? 0 : first; row <= last && row * 17 < self.bounds.size.height; row++) {
        /* a slanted line, a circle and a text for each row: none of them is on whole pixels */
        [NSBezierPath fillRect:NSMakeRect((row * 7) % 40, row * 17 + 2, 9.5, 3.25)];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(60 + (row * 5) % 31, row * 17 + 1.5, 12, 12)] fill];
        [[NSString stringWithFormat:@"Row %d", row] drawAtPoint:NSMakePoint(110, row * 17 + 1) withAttributes:look];
        [NSBezierPath fillRect:NSMakeRect(190 + (row * 11) % 60, row * 17 + 5, 30, 1)];
    }
}

@end

static NSColor *yellow(void) { return [NSColor colorWithSRGBRed:1 green:0.9 blue:0.3 alpha:1]; }
static NSColor *cyan(void) { return [NSColor colorWithSRGBRed:0.3 green:0.9 blue:0.9 alpha:1]; }

/* How much of a view shows, 0 to 1 */
static void fade(NSView *view, float opacity) {
    view.wantsLayer = YES;
    view.layer.opacity = opacity;
}

static CRPaintedView *painted(CGFloat x, CGFloat y, CGFloat width, CGFloat height, NSColor *back) {
    CRPaintedView *view = [[CRPaintedView alloc] initWithFrame:NSMakeRect(x, y, width, height)];
    view->back = back;
    view->front = [NSColor colorWithSRGBRed:0.1 green:0.2 blue:0.5 alpha:1];
    return view;
}

static CRPaintedView *plain(CGFloat x, CGFloat y, CGFloat width, CGFloat height, NSColor *back) {
    CRPaintedView *view = painted(x, y, width, height, back);
    view->plain = YES;
    return view;
}

static void give_shadow(NSView *view) {
    view.wantsLayer = YES;
    view.layer.shadowOpacity = 0.7f;
    view.layer.shadowRadius = 5;
    view.layer.shadowOffset = CGSizeMake(3, 4);
    view.layer.shadowColor = [NSColor blackColor].CGColor;
}

/* A window (not shown) with content which is WIDTH x HEIGHT points large at the scale */
static NSWindow *scaled_window(double scale, NSView *content) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, WIDTH, HEIGHT)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    _cr_win32_popup_set_scale(_cr_win32_window_peer(window), scale);
    [window setContentSize:NSMakeSize(WIDTH, HEIGHT)];
    window.contentView = content;
    return window;
}

/* --- A scroll view in different company --- */

typedef struct {
    NSWindow *window;
    CRPaintedView *content;
    NSScrollView *scroll;
    CRPaintedView *document;
    id observer; /* of the scrolling, nil: none */
} Scene;

/* The scroll view is in `around`, which is put into the content; nil: directly in that */
static void make_scene(Scene *s, double scale, NSView *around, NSColor *documentColour) {
    s->observer = nil;
    s->content = plain(0, 0, WIDTH, HEIGHT, nil);
    s->window = scaled_window(scale, s->content);
    s->scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(11, 9, 263, 171)];
    s->scroll.hasVerticalScroller = YES;
    s->scroll.hasHorizontalScroller = YES;
    s->document = painted(0, 0, 600, 3000, documentColour);
    s->scroll.documentView = s->document;
    if (around) [s->content addSubview:around];
    [around ?: s->content addSubview:s->scroll];
}

static void end_scene(Scene *s) {
    if (s->observer) [NSNotificationCenter.defaultCenter removeObserver:s->observer];
    s->observer = nil;
    [s->window close];
}

static void scroll_by(Scene *s, CGFloat dx, CGFloat dy) {
    NSPoint at = s->scroll.documentVisibleRect.origin;
    [s->document scrollPoint:NSMakePoint(at.x + dx, at.y + dy)];
}

/* Scrolls in every way and compares after each; NO: the pictures were different */
static BOOL scrolls_right(Scene *s, const char *name) {
    static const struct {
        int dx, dy, times;
        const char *what;
    } steps[] = {
        { 0, 20, 1, "down by 20" },
        { 0, 20, 1, "down by 20 again" },
        { 0, 3, 1, "down by 3" },
        { 0, -20, 1, "up by 20" },
        { 0, 8, 3, "down by 8, three times before a paint" },
        { 40, 0, 1, "to the right by 40" },
        { -13, 0, 1, "to the left by 13" },
        { 12, 28, 1, "down and to the right" },
        { -8, 16, 2, "down and to the left, twice before a paint" },
        { 0, 130, 1, "down by almost all that shows" },
        { 0, 900, 1, "down by far more than shows" },
        { 0, 1, 1, "down by 1" },
        { 4, -4, 1, "up and to the right" },
    };
    char text[200];
    snprintf(text, sizeof(text), "%s: at first", name);
    if (!cr_test_paints_the_same(s->window, text)) return NO;
    for (size_t i = 0; i < sizeof(steps) / sizeof(steps[0]); i++) {
        for (int k = 0; k < steps[i].times; k++) scroll_by(s, steps[i].dx, steps[i].dy);
        snprintf(text, sizeof(text), "%s: %s", name, steps[i].what);
        if (!cr_test_paints_the_same(s->window, text)) return NO;
    }
    /* with something else which waits for the paint */
    NSPoint at = s->scroll.documentVisibleRect.origin;
    s->document->spot = NSMakeRect(at.x + 30, at.y + 50, 45, 33);
    [s->document setNeedsDisplayInRect:s->document->spot];
    scroll_by(s, 0, 12);
    s->document->front = [NSColor colorWithSRGBRed:0 green:0.4 blue:0 alpha:1];
    [s->document setNeedsDisplayInRect:NSMakeRect(at.x, at.y + 100, 300, 34)];
    scroll_by(s, 0, 4);
    /* (all of the document has the new colour: the comparison is about the places which were moved while they waited) */
    [s->document setNeedsDisplay:YES];
    snprintf(text, sizeof(text), "%s: with changes before and between two scrolls", name);
    if (!cr_test_paints_the_same(s->window, text)) return NO;
    at = s->scroll.documentVisibleRect.origin;
    NSRect old = s->document->spot;
    s->document->spot = NSMakeRect(at.x + 80, at.y + 20, 25, 25);
    [s->document setNeedsDisplayInRect:old];
    [s->document setNeedsDisplayInRect:s->document->spot];
    scroll_by(s, 8, 8);
    scroll_by(s, 0, -24);
    snprintf(text, sizeof(text), "%s: with a change before two scrolls", name);
    return cr_test_paints_the_same(s->window, text);
}

#define FOR_EACH_SCALE(name) \
    static void name##_at(double scale); \
    static void name(void) { \
        for (int i = 0; i < SCALE_COUNT && !g_current_test_failed; i++) { \
            @autoreleasepool { \
                name##_at(g_scales[i]); \
            } \
        } \
    } \
    static void name##_at(double scale)

FOR_EACH_SCALE(test_repaint_scrolled_document) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    BOOL right = scrolls_right(&s, "an opaque document");
    end_scene(&s);
    ASSERT_TRUE(right);
}

FOR_EACH_SCALE(test_repaint_scrolled_document_shows_what_is_behind) {
    Scene s;
    make_scene(&s, scale, nil, nil);
    BOOL right = scrolls_right(&s, "a document over the background of the window");
    end_scene(&s);
    ASSERT_TRUE(right);

    CRPaintedView *around = painted(0, 0, WIDTH, HEIGHT, yellow());
    around->front = [NSColor orangeColor];
    make_scene(&s, scale, around, nil);
    right = scrolls_right(&s, "a document over a picture");
    end_scene(&s);
    ASSERT_TRUE(right);

    make_scene(&s, scale, nil, nil);
    [s.content addSubview:plain(100, 60, 50, 50, cyan()) positioned:NSWindowBelow relativeTo:s.scroll];
    right = scrolls_right(&s, "a document over a sibling");
    end_scene(&s);
    ASSERT_TRUE(right);

    /* what is behind gets a picture later */
    around = plain(0, 0, WIDTH, HEIGHT, yellow());
    make_scene(&s, scale, around, nil);
    right = scrolls_right(&s, "a document over one colour");
    if (right) {
        around->spot = NSMakeRect(100, 80, 40, 30);
        [around setNeedsDisplayInRect:around->spot];
        right = scrolls_right(&s, "a document over what has changed");
    }
    end_scene(&s);
    ASSERT_TRUE(right);
}

FOR_EACH_SCALE(test_repaint_scrolled_below_other_views) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    [s.content addSubview:painted(50, 70, 80, 40, yellow())];
    BOOL right = scrolls_right(&s, "below a view");
    end_scene(&s);
    ASSERT_TRUE(right);

    make_scene(&s, scale, nil, [NSColor whiteColor]);
    CRPaintedView *over = painted(150, 100, 100, 90, yellow());
    give_shadow(over);
    fade(over, 0.5f);
    [s.content addSubview:over];
    right = scrolls_right(&s, "below a view which is see-through and has a shadow");
    end_scene(&s);
    ASSERT_TRUE(right);

    make_scene(&s, scale, nil, [NSColor whiteColor]);
    [s.content addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, HEIGHT)]];
    NSTextField *label = [NSTextField labelWithString:@"over it"];
    label.frame = NSMakeRect(60, 60, 90, 20);
    [s.content addSubview:label];
    right = scrolls_right(&s, "below a view without a picture, and a label");
    if (right) {
        /* the view over it moves between two scrolls */
        scroll_by(&s, 0, 20);
        label.frame = NSMakeRect(100, 90, 90, 20);
        scroll_by(&s, 0, 20);
        right = cr_test_paints_the_same(s.window, "a label over it moved between two scrolls");
    }
    if (right) {
        scroll_by(&s, 0, 20);
        label.hidden = YES;
        scroll_by(&s, 0, 20);
        right = cr_test_paints_the_same(s.window, "a label over it was hidden between two scrolls");
    }
    end_scene(&s);
    ASSERT_TRUE(right);
}

FOR_EACH_SCALE(test_repaint_scrolled_in_views_with_layers) {
    Scene s;
    CRPaintedView *around = plain(5, 5, 280, 190, yellow());
    around.wantsLayer = YES;
    around.layer.cornerRadius = 24;
    around.layer.masksToBounds = YES;
    make_scene(&s, scale, around, [NSColor whiteColor]);
    s.scroll.frame = NSMakeRect(0, 0, 280, 190);
    BOOL right = scrolls_right(&s, "in round corners");
    end_scene(&s);
    ASSERT_TRUE(right);

    around = plain(5, 5, 280, 190, yellow());
    fade(around, 0.6f);
    make_scene(&s, scale, around, [NSColor whiteColor]);
    right = scrolls_right(&s, "in a view which is see-through");
    end_scene(&s);
    ASSERT_TRUE(right);

    around = plain(5, 5, 280, 190, yellow());
    around.wantsLayer = YES;
    around.layer.borderWidth = 15;
    around.layer.borderColor = [NSColor redColor].CGColor;
    make_scene(&s, scale, around, [NSColor whiteColor]);
    right = scrolls_right(&s, "below a border");
    end_scene(&s);
    ASSERT_TRUE(right);

    make_scene(&s, scale, nil, [NSColor whiteColor]);
    s.document.wantsLayer = YES;
    s.document.layer.cornerRadius = 30;
    s.document.layer.masksToBounds = YES;
    fade(s.document, 0.7f);
    right = scrolls_right(&s, "a document with round corners which is see-through");
    end_scene(&s);
    ASSERT_TRUE(right);
}

/* Views, layers with shadows, labels and native controls in the document */
FOR_EACH_SCALE(test_repaint_scrolled_views_in_the_document) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    for (int i = 0; i < 40; i++) {
        CRPaintedView *row = painted(20 + (i % 5) * 9, i * 41 + 7, 120, 25, i & 1 ? yellow() : nil);
        if (i % 3 == 0) give_shadow(row);
        [s.document addSubview:row];
        [row addSubview:plain(90, 15, 60, 20, cyan())]; /* (it reaches out of the row) */
        NSTextField *label = [NSTextField labelWithString:[NSString stringWithFormat:@"Label %d", i]];
        label.frame = NSMakeRect(200, i * 41 + 9, 70, 18);
        [s.document addSubview:label];
        if (i % 4 == 0) {
            NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
            button.frame = NSMakeRect(290, i * 41 + 5, 80, 24);
            [s.document addSubview:button];
        }
    }
    BOOL right = scrolls_right(&s, "views in the document");
    end_scene(&s);
    ASSERT_TRUE(right);
}

/* Keeps a view in the document at the top of what shows, as programs do it: when it hears of a scroll */
@interface CRPinner : NSObject {
@public
    NSScrollView *scroll;
    NSView *pinned;
}
@end

@implementation CRPinner
- (void)scrolled:(NSNotification *)notification {
    (void)notification;
    CGFloat top = scroll.documentVisibleRect.origin.y;
    pinned.frame = NSMakeRect(0, top, 600, 24);
    pinned.hidden = (int)top % 5 == 0;
}
@end

/* A view in the document which the program keeps at the top of what shows */
FOR_EACH_SCALE(test_repaint_scrolled_below_a_pinned_view) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    CRPaintedView *pinned = painted(0, 0, 600, 24, yellow());
    [s.document addSubview:pinned];
    CRPinner *pinner = [CRPinner new];
    pinner->scroll = s.scroll;
    pinner->pinned = pinned;
    s.observer = pinner;
    s.scroll.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:pinner
                                           selector:@selector(scrolled:)
                                               name:NSViewBoundsDidChangeNotification
                                             object:s.scroll.contentView];
    BOOL right = scrolls_right(&s, "below a pinned view");
    end_scene(&s);
    ASSERT_TRUE(right);
}

FOR_EACH_SCALE(test_repaint_scrolled_in_a_frame_and_cut_off) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    s.scroll.borderType = NSBezelBorder;
    BOOL right = scrolls_right(&s, "in a frame");
    end_scene(&s);
    ASSERT_TRUE(right);

    CRPaintedView *around = plain(20, 20, 200, 150, yellow());
    around.clipsToBounds = YES;
    make_scene(&s, scale, around, [NSColor whiteColor]);
    s.scroll.frame = NSMakeRect(-37, -21, 263, 171);
    right = scrolls_right(&s, "cut off by the view around it");
    end_scene(&s);
    ASSERT_TRUE(right);
}

/* A scroll view in the document of another one: each moves */
FOR_EACH_SCALE(test_repaint_scrolled_inside_of_a_scrolled_document) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    NSScrollView *inner = [[NSScrollView alloc] initWithFrame:NSMakeRect(15, 60, 210, 90)];
    inner.hasVerticalScroller = YES;
    CRPaintedView *document = painted(0, 0, 190, 800, yellow());
    inner.documentView = document;
    [s.document addSubview:inner];
    BOOL right = cr_test_paints_the_same(s.window, "two scroll views");
    for (int i = 0; right && i < 6; i++) {
        [document scrollPoint:NSMakePoint(0, 12 + i * 16)];
        right = cr_test_paints_the_same(s.window, "the inner one was scrolled");
        scroll_by(&s, 0, 12);
        if (right) right = cr_test_paints_the_same(s.window, "the outer one was scrolled");
        [document scrollPoint:NSMakePoint(0, 20 + i * 16)];
        scroll_by(&s, 0, 8);
        [document scrollPoint:NSMakePoint(0, 24 + i * 16)];
        if (right) right = cr_test_paints_the_same(s.window, "both were scrolled before a paint");
    }
    end_scene(&s);
    ASSERT_TRUE(right);
}

/* --- Tables --- */

@interface CRRepaintRows : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    BOOL views;
}
@end

@implementation CRRepaintRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 500; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"%@ %ld", column.identifier, (long)row];
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (!views) return nil;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:@"cell" owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
        cell.identifier = @"cell";
        NSTextField *label = [NSTextField labelWithString:@""];
        label.frame = NSMakeRect(4, 2, 90, 18);
        [cell addSubview:label];
        cell.textField = label;
    }
    cell.textField.stringValue = [NSString stringWithFormat:@"%@ %ld", column.identifier, (long)row];
    return cell;
}
@end

static NSWindow *table_window(double scale, CRRepaintRows *rows, NSScrollView **scrollOut, NSTableView **tableOut) {
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, HEIGHT)];
    NSWindow *window = scaled_window(scale, content);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(5, 5, 280, 190)];
    scroll.hasVerticalScroller = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 280, 190)];
    table.usesAlternatingRowBackgroundColors = YES;
    table.allowsMultipleSelection = YES;
    for (NSString *name in @[ @"first", @"second" ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
        column.title = name;
        column.width = 120;
        [table addTableColumn:column];
    }
    table.dataSource = rows;
    table.delegate = rows;
    scroll.documentView = table;
    [content addSubview:scroll];
    *scrollOut = scroll;
    *tableOut = table;
    pump();
    return window;
}

static void check_table(double scale, BOOL views) {
    CRRepaintRows *rows = [CRRepaintRows new];
    rows->views = views;
    NSScrollView *scroll;
    NSTableView *table;
    NSWindow *window = table_window(scale, rows, &scroll, &table);
    _cr_win32_window_render(window);
    static const int steps[] = { 20, 20, -20, 54, 4, 130, 2000, -54, 12 };
    char text[100];
    for (size_t i = 0; i < sizeof(steps) / sizeof(steps[0]); i++) {
        CGFloat y = scroll.documentVisibleRect.origin.y + steps[i];
        [table scrollPoint:NSMakePoint(0, y)];
        snprintf(text, sizeof(text), "a table%s, scrolled by %d", views ? " of views" : "", steps[i]);
        ASSERT_PAINTS_THE_SAME(window, text);
        pump(); /* (rows which were asked for are made) */
        ASSERT_PAINTS_THE_SAME(window, text);
    }
    NSInteger row = [table rowAtPoint:NSMakePoint(10, NSMidY(scroll.documentVisibleRect))];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [table scrollPoint:NSMakePoint(0, scroll.documentVisibleRect.origin.y + 20)];
    ASSERT_PAINTS_THE_SAME(window, "a row was selected, then scrolled");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row + 1] byExtendingSelection:YES];
    ASSERT_PAINTS_THE_SAME(window, "another row was selected");
    [table deselectAll:nil];
    [table reloadData];
    pump();
    ASSERT_PAINTS_THE_SAME(window, "loaded again");
    [window makeFirstResponder:table]; /* (the mark of the focus) */
    [table scrollPoint:NSMakePoint(0, scroll.documentVisibleRect.origin.y + 20)];
    ASSERT_PAINTS_THE_SAME(window, "with the focus and no selection");
    [window close];
}

FOR_EACH_SCALE(test_repaint_scrolled_table) {
    check_table(scale, NO);
    if (!g_current_test_failed) check_table(scale, YES);
}

/* A table which gets another width: the columns follow in the same layout, so nothing is left to paint afterwards */
static void check_table_width(double scale, BOOL views) {
    CRRepaintRows *rows = [CRRepaintRows new];
    rows->views = views;
    NSScrollView *scroll;
    NSTableView *table;
    NSWindow *window = table_window(scale, rows, &scroll, &table);
    scroll.frame = NSMakeRect(5, 5, 270, 190); /* (a narrower one than the columns: they fill the table from now on) */
    pump();
    _cr_win32_window_render(window);
    static const int widths[] = { 262, 250, 255, 281, 210, 280 };
    char text[100];
    for (size_t i = 0; i < sizeof(widths) / sizeof(widths[0]); i++) {
        scroll.frame = NSMakeRect(285 - widths[i], 5, widths[i], 190);
        snprintf(text, sizeof(text), "a table%s, %d wide", views ? " of views" : "", widths[i]);
        ASSERT_TRUE(cr_test_paint_changes(window) > 0);
        CGFloat width = table.tableColumns[1].width;
        ASSERT_DOUBLE_EQ(NSMaxX([table frameOfCellAtColumn:1 row:0]), scroll.contentSize.width - 16, 0.01);
        pump();
        long more = cr_test_paint_changes(window);
        if (more) fprintf(stderr, "    %s: %ld pixels are painted a second time\n", text, more);
        ASSERT_EQ(more, 0);
        ASSERT_DOUBLE_EQ(table.tableColumns[1].width, width, 0);
        ASSERT_PAINTS_THE_SAME(window, text);
    }
    [window close];
}

FOR_EACH_SCALE(test_repaint_table_gets_another_width) {
    check_table_width(scale, NO);
    if (!g_current_test_failed) check_table_width(scale, YES);
}

/* The layouts which a change has solved until the window can be painted */
static int solves_of(NSWindow *window, void (^change)(void)) {
    unsigned long before = _CRViewLayoutSolveCount();
    change();
    _cr_win32_window_layout_if_needed(_cr_win32_window_peer(window));
    return (int)(_CRViewLayoutSolveCount() - before);
}

/* The cells of a row, and the label in each, are where the table has them */
static BOOL row_is_laid_out(NSTableView *table, NSInteger row) {
    for (NSInteger column = 0; column < 2; column++) {
        NSTableCellView *cell = [table viewAtColumn:column row:row makeIfNecessary:NO];
        if (!cell) return NO;
        int width = 0, height = 0;
        _crb_view_size([cell _peer], &width, &height);
        NSRect place = [table frameOfCellAtColumn:column row:row];
        NSRect shown = [cell convertRect:cell.bounds toView:table];
        if (fabs(shown.origin.x - place.origin.x) > 1 || fabs(shown.origin.y - place.origin.y) > 1) return NO;
        if (abs(width - (int)place.size.width) > 1 || abs(height - (int)place.size.height) > 1) return NO;
        _crb_view_size([cell.textField _peer], &width, &height);
        if (width != 90 || height != 18) return NO;
    }
    return YES;
}

/* The rows which show, also in part */
static NSRange rows_which_show(NSTableView *table) {
    NSRect visible = table.enclosingScrollView.documentVisibleRect;
    NSInteger first = [table rowAtPoint:NSMakePoint(10, MAX(NSMinY(visible), NSMinY([table rectOfRow:0])))];
    NSInteger last = [table rowAtPoint:NSMakePoint(10, NSMaxY(visible) - 1)];
    return NSMakeRange((NSUInteger)first, (NSUInteger)(last - first + 1));
}

/* Every cell has a layout of its own. Rows which come and go, and labels which change, in a row or beside the table, solve
   those which they change, not those of all the rows. What changes the size of something still lays all of it out. */
static void test_repaint_rows_are_laid_out_alone(void) {
    CRRepaintRows *rows = [CRRepaintRows new];
    rows->views = YES;
    NSScrollView *scroll;
    NSTableView *table;
    NSWindow *window = table_window(1, rows, &scroll, &table);
    _CRWin32Window *w = _cr_win32_window_peer(window);
    NSTextField *label = [NSTextField labelWithString:@"A label"];
    label.frame = NSMakeRect(290, 20, 100, 20);
    [window.contentView addSubview:label];
    table.rowHeight = 14; /* (more rows show) */
    pump();
    ASSERT_PAINTS_THE_SAME(window, "at first");
    int cells = (int)rows_which_show(table).length * 2;
    ASSERT_TRUE(cells > 12);

    for (int i = 0; i < 12; i++) {
        int solves = solves_of(window, ^{
            [table scrollPoint:NSMakePoint(0, scroll.documentVisibleRect.origin.y + 20)];
        });
        /* (a layout of the window solves one for each cell, also for those of the spare rows) */
        if (solves > 6) fprintf(stderr, "    scroll step %d: %d layouts solved, %d cells show\n", i, solves, cells);
        ASSERT_TRUE(solves < cells);
        NSRange live = rows_which_show(table);
        ASSERT_TRUE(row_is_laid_out(table, (NSInteger)live.location));
        ASSERT_TRUE(row_is_laid_out(table, (NSInteger)NSMaxRange(live) - 1));
        ASSERT_PAINTS_THE_SAME(window, "rows came and went");
        pump();
        ASSERT_PAINTS_THE_SAME(window, "rows came and went, later");
    }

    NSInteger row = [table rowAtPoint:NSMakePoint(10, NSMidY(scroll.documentVisibleRect))];
    NSTableCellView *cell = [table viewAtColumn:0 row:row makeIfNecessary:NO];
    int solves = solves_of(window, ^{ cell.textField.stringValue = @"Another text"; });
    if (solves > 2) fprintf(stderr, "    a label in a row: %d layouts solved\n", solves);
    ASSERT_TRUE(solves >= 1 && solves <= 2);
    ASSERT_PAINTS_THE_SAME(window, "a label in a row has another text");
    solves = solves_of(window, ^{ label.stringValue = @"Another text"; });
    if (solves > 6) fprintf(stderr, "    a label beside the table: %d layouts solved\n", solves);
    ASSERT_TRUE(solves >= 1 && solves <= 6);
    ASSERT_PAINTS_THE_SAME(window, "a label beside the table has another text");

    /* a cell which moves, or hides, in its row */
    solves_of(window, ^{ cell.textField.frame = NSMakeRect(30, 2, 40, 18); });
    int width = 0, height = 0;
    _crb_view_size([cell.textField _peer], &width, &height);
    ASSERT_EQ(width, 40);
    ASSERT_PAINTS_THE_SAME(window, "a label moved in its row");
    cell.textField.frame = NSMakeRect(4, 2, 90, 18);
    cell.hidden = YES;
    ASSERT_PAINTS_THE_SAME(window, "a cell was hidden");
    cell.hidden = NO;
    ASSERT_PAINTS_THE_SAME(window, "a cell was shown");
    ASSERT_TRUE(row_is_laid_out(table, row));

    /* a table which was hidden meanwhile */
    scroll.hidden = YES;
    solves_of(window, ^{ cell.textField.frame = NSMakeRect(30, 2, 50, 18); });
    scroll.hidden = NO;
    ASSERT_PAINTS_THE_SAME(window, "the table was shown again");
    _crb_view_size([cell.textField _peer], &width, &height);
    ASSERT_EQ(width, 50);
    cell.textField.frame = NSMakeRect(4, 2, 90, 18);

    /* the heights of the rows, the scale and the theme change them all */
    CGFloat before = table.frame.size.height;
    table.rowHeight += 6;
    pump();
    ASSERT_DOUBLE_EQ(table.frame.size.height, before + 500 * 6, 0.5);
    _crb_view_size([table _peer], &width, &height);
    ASSERT_EQ(height, (int)table.frame.size.height);
    NSRange live = rows_which_show(table);
    for (NSUInteger r = live.location; r < NSMaxRange(live); r++) ASSERT_TRUE(row_is_laid_out(table, (NSInteger)r));
    ASSERT_PAINTS_THE_SAME(window, "higher rows");
    cells = (int)live.length * 2;
    ASSERT_TRUE(solves_of(window, ^{ _cr_win32_popup_set_scale(w, 1.5); }) >= cells);
    ASSERT_PAINTS_THE_SAME(window, "another scale");
    ASSERT_TRUE(solves_of(window, ^{
        _cr_win32_windows_theme_changed();
        _cr_win32_window_schedule_layout(w);
    }) >= cells);
    [window close];
}

/* --- Changes of the views --- */

FOR_EACH_SCALE(test_repaint_changed_views) {
    CRPaintedView *content = painted(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(scale, content);
    CRPaintedView *a = painted(20, 20, 90, 60, yellow()), *b = painted(70, 50, 100, 70, cyan());
    CRPaintedView *child = plain(60, 30, 60, 20, [NSColor redColor]);
    NSTextField *label = [NSTextField labelWithString:@"A label"];
    label.frame = NSMakeRect(180, 20, 100, 20);
    give_shadow(b);
    for (NSView *view in @[ a, b, label ]) [content addSubview:view];
    [a addSubview:child]; /* (it reaches out of it) */
    ASSERT_PAINTS_THE_SAME(window, "at first");
    /* The label belongs to nothing else: whatever is wrong with one step shows after it */
    a.frame = NSMakeRect(33, 27, 90, 60);
    ASSERT_PAINTS_THE_SAME(window, "a view moved");
    b.frame = NSMakeRect(90, 80, 120, 50);
    ASSERT_PAINTS_THE_SAME(window, "a view with a shadow got another place and size");
    child.hidden = YES;
    ASSERT_PAINTS_THE_SAME(window, "a view was hidden");
    child.hidden = NO;
    ASSERT_PAINTS_THE_SAME(window, "a view was shown");
    a.clipsToBounds = YES;
    ASSERT_PAINTS_THE_SAME(window, "a view clips");
    a.clipsToBounds = NO;
    ASSERT_PAINTS_THE_SAME(window, "a view does not clip any more");
    [content addSubview:a positioned:NSWindowAbove relativeTo:b];
    ASSERT_PAINTS_THE_SAME(window, "a view came to the front");
    fade(a, 0.4f);
    ASSERT_PAINTS_THE_SAME(window, "a view is see-through");
    fade(a, 0);
    ASSERT_PAINTS_THE_SAME(window, "a view faded away");
    fade(a, 1);
    ASSERT_PAINTS_THE_SAME(window, "a view is there again");
    a.wantsLayer = YES;
    a.layer.cornerRadius = 20;
    a.layer.masksToBounds = YES;
    ASSERT_PAINTS_THE_SAME(window, "round corners");
    a.layer.borderWidth = 4;
    a.layer.borderColor = [NSColor blackColor].CGColor;
    ASSERT_PAINTS_THE_SAME(window, "a border");
    a.layer.masksToBounds = NO;
    ASSERT_PAINTS_THE_SAME(window, "round corners which cut nothing");
    b.layer.shadowRadius = 12;
    ASSERT_PAINTS_THE_SAME(window, "a larger shadow");
    b.layer.shadowOpacity = 0;
    ASSERT_PAINTS_THE_SAME(window, "no shadow");
    label.stringValue = @"Another label";
    ASSERT_PAINTS_THE_SAME(window, "another text");
    label.textColor = [NSColor redColor];
    ASSERT_PAINTS_THE_SAME(window, "another colour of a text");
    [child removeFromSuperview];
    ASSERT_PAINTS_THE_SAME(window, "a view was taken out");
    [b addSubview:child];
    ASSERT_PAINTS_THE_SAME(window, "it went into another one");
    b.frame = NSMakeRect(250, 150, 120, 90);
    ASSERT_PAINTS_THE_SAME(window, "a view reaches out of the window");
    [b removeFromSuperview];
    b.frame = NSMakeRect(20, 100, 120, 90);
    [content addSubview:b positioned:NSWindowBelow relativeTo:a];
    ASSERT_PAINTS_THE_SAME(window, "a view was taken out and put somewhere else");
    a->spot = NSMakeRect(10.3, 8.4, 20, 11);
    [a setNeedsDisplayInRect:a->spot];
    ASSERT_PAINTS_THE_SAME(window, "a part of a view");
    [window setContentSize:NSMakeSize(WIDTH + 40, HEIGHT - 30)];
    ASSERT_PAINTS_THE_SAME(window, "the window has another size");
    _cr_win32_popup_set_scale(_cr_win32_window_peer(window), scale == 1 ? 1.5 : 1);
    ASSERT_PAINTS_THE_SAME(window, "the window has another scale");
    [window close];
}

/* A split view: the divider moves, a pane is folded */
FOR_EACH_SCALE(test_repaint_split_view) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, HEIGHT)];
    split.vertical = YES;
    CRPaintedView *left = painted(0, 0, 100, HEIGHT, nil), *right = painted(0, 0, 200, HEIGHT, yellow());
    [split addSubview:left];
    [split addSubview:right];
    NSWindow *window = scaled_window(scale, split);
    ASSERT_PAINTS_THE_SAME(window, "a split view");
    [split setPosition:140 ofDividerAtIndex:0];
    ASSERT_PAINTS_THE_SAME(window, "the divider moved");
    left.hidden = YES;
    ASSERT_PAINTS_THE_SAME(window, "a pane was hidden");
    left.hidden = NO;
    ASSERT_PAINTS_THE_SAME(window, "a pane was shown");
    [window close];
}

static void test_repaint_after_a_change_of_the_theme(void) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, nil);
    NSWindow *window = scaled_window(1, content);
    NSTextField *label = [NSTextField labelWithString:@"A label"];
    label.frame = NSMakeRect(20, 20, 100, 20);
    [content addSubview:label];
    ASSERT_PAINTS_THE_SAME(window, "at first");
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL dark = cr_test_paints_the_same(window, "dark");
    NSApp.appearance = nil;
    BOOL back = cr_test_paints_the_same(window, "as before");
    [window close];
    ASSERT_TRUE(dark && back);
}

/* --- Changes at random, always the same ones --- */

static unsigned g_random;

static int random_below(int n) {
    g_random = g_random * 1103515245u + 12345u;
    return (int)((g_random >> 16) % (unsigned)n);
}

FOR_EACH_SCALE(test_repaint_random_changes) {
    g_random = 20261228u + (unsigned)(scale * 100);
    CRPaintedView *content = painted(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(scale, content);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(90, 30, 190, 150)];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    CRPaintedView *document = painted(0, 0, 330, 900, nil);
    scroll.documentView = document;
    [content addSubview:scroll];
    NSArray<NSColor *> *colours = @[ yellow(), cyan(), [NSColor orangeColor],
                                     [NSColor colorWithSRGBRed:0.3 green:0.8 blue:0.3 alpha:0.5] ];
    NSMutableArray<CRPaintedView *> *views = [NSMutableArray array];
    for (int i = 0; i < 10; i++) {
        CRPaintedView *view = painted(random_below(220), random_below(150), 30 + random_below(80), 20 + random_below(50),
                                      colours[(NSUInteger)i % colours.count]);
        view.wantsLayer = i & 1;
        [views addObject:view];
        [i % 3 == 0 ? content : i % 3 == 1 ? document : views[(NSUInteger)i / 3] addSubview:view];
    }
    ASSERT_PAINTS_THE_SAME(window, "at first");
    char text[200] = "";
    for (int step = 0; step < 60; step++) {
        int changes = 1 + random_below(4);
        int used = snprintf(text, sizeof(text), "step %d:", step);
        for (int i = 0; i < changes; i++) {
            int what = random_below(14), which = random_below((int)views.count);
            CRPaintedView *view = views[(NSUInteger)which];
            used += snprintf(text + used, sizeof(text) - (size_t)used, " %d of %d", what, which);
            switch (what) {
                case 0:
                case 1:
                    [view setFrameOrigin:NSMakePoint(random_below(260) - 20, random_below(190) - 20)];
                    break;
                case 2: [view setFrameSize:NSMakeSize(10 + random_below(100), 10 + random_below(70))]; break;
                case 3: view.hidden = !view.hidden; break;
                case 4: fade(view, (float)random_below(4) / 3); break;
                case 5:
                    view->back = colours[(NSUInteger)random_below((int)colours.count)];
                    [view setNeedsDisplay:YES];
                    break;
                case 6: {
                    NSRect old = view->spot;
                    view->spot = NSMakeRect(random_below(60), random_below(40), 5 + random_below(20), 5 + random_below(20));
                    [view setNeedsDisplayInRect:old];
                    [view setNeedsDisplayInRect:view->spot];
                    break;
                }
                case 7: view.clipsToBounds = !view.clipsToBounds; break;
                case 8: {
                    /* into another one, which is not in it */
                    NSView *into = random_below(2) ? content : document;
                    [view removeFromSuperview];
                    [into addSubview:view];
                    break;
                }
                case 9:
                    if (!view.layer) break;
                    view.layer.cornerRadius = random_below(20);
                    view.layer.masksToBounds = random_below(2);
                    break;
                case 10:
                    if (view.layer) view.layer.shadowOpacity = random_below(2) ? 0.8f : 0;
                    break;
                default: {
                    NSPoint at = scroll.documentVisibleRect.origin;
                    [document scrollPoint:NSMakePoint(at.x + (random_below(3) - 1) * 4, at.y + (random_below(17) - 8) * 4)];
                    break;
                }
            }
        }
        ASSERT_PAINTS_THE_SAME(window, text);
    }
    [window close];
}

/* --- How much is painted --- */

/* The pixels of a width and a height in points, with a pixel more at each side where the edges are between pixels */
static long area(double scale, double width, double height) {
    int more = scale == (int)scale ? 0 : 2;
    return (long)((width * scale + more) * (height * scale + more));
}

FOR_EACH_SCALE(test_repaint_scroll_paints_what_comes_into_sight) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    _cr_win32_window_render(s.window);
    NSSize shown = s.scroll.contentSize;
    /* (the edges of what shows may be between pixels, and are painted again then) */
    long edges = scale == (int)scale ? 0 : (long)(2 * scale * (shown.width + shown.height) + 8);
    for (int i = 0; i < 3; i++) {
        s.document->draws = 0;
        scroll_by(&s, 0, 20);
        long pixels = cr_test_paint_changes(s.window);
        ASSERT_TRUE(pixels > 0);
        if (pixels > area(scale, shown.width, 20) + edges) {
            fprintf(stderr, "    scale %g: %ld pixels are painted, a strip of 20 points has %ld\n", scale, pixels,
                    area(scale, shown.width, 20));
        }
        ASSERT_TRUE(pixels <= area(scale, shown.width, 20) + edges);
        ASSERT_TRUE(s.document->draws >= 1);
    }
    /* sideways, and three steps before a paint */
    scroll_by(&s, 20, 0);
    ASSERT_TRUE(cr_test_paint_changes(s.window) <= area(scale, 20, shown.height) + edges);
    for (int i = 0; i < 3; i++) scroll_by(&s, 0, -8);
    ASSERT_TRUE(cr_test_paint_changes(s.window) <= area(scale, shown.width, 24) + edges);
    end_scene(&s);
}

/* The company in which the pixels can still be moved: the strip, and what lies over the document */
static void test_repaint_scroll_paints_little_below_other_views(void) {
    Scene s;
    make_scene(&s, 1, nil, nil);
    CRPaintedView *over = painted(50, 70, 80, 40, yellow());
    [s.content addSubview:over];
    [s.content addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, HEIGHT)]];
    _cr_win32_window_render(s.window);
    scroll_by(&s, 0, 20);
    NSSize shown = s.scroll.contentSize;
    long pixels = cr_test_paint_changes(s.window);
    if (pixels > (long)shown.width * 20 + 80 * 80) fprintf(stderr, "    %ld pixels are painted\n", pixels);
    ASSERT_TRUE(pixels <= (long)shown.width * 20 + 80 * 80);
    end_scene(&s);
}

static void test_repaint_table_scroll_paints_what_comes_into_sight(void) {
    for (int views = 0; views < 2; views++) {
        CRRepaintRows *rows = [CRRepaintRows new];
        rows->views = views;
        NSScrollView *scroll;
        NSTableView *table;
        NSWindow *window = table_window(1, rows, &scroll, &table);
        _cr_win32_window_render(window);
        for (int i = 0; i < 4; i++) {
            [table scrollPoint:NSMakePoint(0, scroll.documentVisibleRect.origin.y + 20)];
            long pixels = cr_test_paint_changes(window);
            /* the strip, and the header, where it is and where it was moved to */
            long most = (long)scroll.contentSize.width * (20 + 2 * (long)table.headerView.frame.size.height + 24);
            if (pixels > most) fprintf(stderr, "    %ld pixels are painted, more than %ld\n", pixels, most);
            ASSERT_TRUE(pixels > 0 && pixels <= most);
            pump();
            _cr_win32_window_render(window);
        }
        [window close];
    }
}

/* The mark of the focus is around all that shows of a table without a selection, and stays there when the rows scroll: its
   edges are painted, not the whole table */
FOR_EACH_SCALE(test_repaint_table_with_the_focus_scrolls) {
    CRRepaintRows *rows = [CRRepaintRows new];
    NSScrollView *scroll;
    NSTableView *table;
    NSWindow *window = table_window(scale, rows, &scroll, &table);
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:table];
    _CRWin32Window *w = _cr_win32_window_peer(window);
    pump();
    for (int marked = 0; marked < 2; marked++) {
        w->focusMoved = marked;
        [table scrollPoint:NSMakePoint(0, 100)];
        pump();
        _cr_win32_window_render(window);
        for (int i = 0; i < 4; i++) {
            /* (also what is painted a little later) */
            uint64_t before = w->paintedPixels;
            [table scrollPoint:NSMakePoint(0, scroll.documentVisibleRect.origin.y + 20)];
            _cr_win32_window_render_changes(window);
            pump();
            _cr_win32_window_render_changes(window);
            long pixels = (long)(w->paintedPixels - before);
            NSSize shown = scroll.contentSize;
            double most = shown.width * (20 + 2 * table.headerView.frame.size.height + 24) + 8 * (shown.width + shown.height);
            most *= scale * scale;
            if (pixels > most) fprintf(stderr, "    %ld pixels are painted, more than %g\n", pixels, most);
            ASSERT_TRUE(pixels > 0 && pixels <= most);
            ASSERT_PAINTS_THE_SAME(window, marked ? "a scrolled table with a mark" : "a scrolled table with the focus");
        }
    }
    [window close];
}

/* A jump paints what shows of the document, and nothing around it */
FOR_EACH_SCALE(test_repaint_scroll_paints_no_more_than_what_shows) {
    Scene s;
    make_scene(&s, scale, nil, [NSColor whiteColor]);
    _cr_win32_window_render(s.window);
    NSSize shown = s.scroll.contentSize;
    scroll_by(&s, 0, 1000);
    long pixels = cr_test_paint_changes(s.window);
    ASSERT_TRUE(pixels >= (long)(shown.width * shown.height * scale * scale));
    ASSERT_TRUE(pixels <= area(scale, shown.width, shown.height));
    end_scene(&s);
}

FOR_EACH_SCALE(test_repaint_small_change_paints_its_area) {
    CRPaintedView *content = painted(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(scale, content);
    NSTextField *label = [NSTextField labelWithString:@"Playing"];
    label.frame = NSMakeRect(20, 20, 100, 20);
    [content addSubview:label];
    CRPaintedView *view = painted(150, 50, 60, 40, yellow());
    [content addSubview:view];
    _cr_win32_window_render(window);
    ASSERT_EQ(cr_test_paint_changes(window), 0); /* nothing has changed */
    label.hidden = YES;
    long pixels = cr_test_paint_changes(window);
    if (pixels > area(scale, 100, 20)) fprintf(stderr, "    scale %g: %ld pixels are painted\n", scale, pixels);
    ASSERT_TRUE(pixels > 0 && pixels <= area(scale, 100, 20));
    label.hidden = NO;
    pixels = cr_test_paint_changes(window);
    ASSERT_TRUE(pixels > 0 && pixels <= area(scale, 100, 20));
    label.stringValue = @"Paused";
    pixels = cr_test_paint_changes(window);
    ASSERT_TRUE(pixels > 0 && pixels <= area(scale, 100, 20));
    [view setNeedsDisplayInRect:NSMakeRect(10, 10, 20, 10)];
    pixels = cr_test_paint_changes(window);
    ASSERT_TRUE(pixels > 0 && pixels <= area(scale, 20, 10));
    /* two changes far from each other: not all that is between them */
    label.stringValue = @"Playing";
    [view setNeedsDisplay:YES];
    pixels = cr_test_paint_changes(window);
    ASSERT_TRUE(pixels > 0 && pixels <= area(scale, 100, 20) + area(scale, 60, 40));
    [window close];
}

/* What -drawRect: is given is the part which has changed, in whole points */
FOR_EACH_SCALE(test_repaint_draw_rect_gets_the_changed_part) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(scale, content);
    CRPaintedView *view = painted(31, 17, 200, 150, yellow());
    [content addSubview:view];
    _cr_win32_window_render(window);
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(41, 23, 50, 31)];
    cr_test_paint_changes(window);
    ASSERT_EQ(view->draws, 1);
    NSRect dirty = view->lastDirty;
    ASSERT_TRUE(NSContainsRect(dirty, NSMakeRect(41, 23, 50, 31)));
    ASSERT_TRUE(NSContainsRect(NSMakeRect(39, 21, 54, 35), dirty));
    ASSERT_TRUE(dirty.origin.x == (int)dirty.origin.x && dirty.origin.y == (int)dirty.origin.y);
    ASSERT_TRUE(dirty.size.width == (int)dirty.size.width && dirty.size.height == (int)dirty.size.height);
    /* a part outside of the view paints nothing */
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(1000, 1000, 10, 10)];
    ASSERT_EQ(cr_test_paint_changes(window), 0);
    ASSERT_EQ(view->draws, 0);
    [window close];
}

/* --- With the messages of a window which is shown --- */

/* A view which asks for a paint in its -drawRect: is not painted for ever, and WM_PAINT for what was uncovered paints no
   view */
static void test_repaint_shown_window(void) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    CRPaintedView *view = painted(20, 20, 100, 60, yellow());
    view->invalidatesItself = YES;
    [content addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    view->draws = 0;
    [view setNeedsDisplayInRect:NSMakeRect(5, 5, 10, 10)];
    pump();
    ASSERT_TRUE(view->draws >= 1 && view->draws <= 3);
    view->invalidatesItself = NO;
    [view setNeedsDisplay:YES];
    pump();
    _CRWin32Window *w = _cr_win32_window_peer(window);
    uint64_t before = w->paintedPixels;
    view->draws = 0;
    InvalidateRect(hwnd, NULL, FALSE);
    UpdateWindow(hwnd);
    ASSERT_EQ(view->draws, 0);
    ASSERT_EQ(w->paintedPixels, before);
    ASSERT_PAINTS_THE_SAME(window, "shown");
    [window close];
}

/* What is on the screen is the picture of the back buffer: only a part of it is copied with each paint */
static void test_repaint_reaches_the_screen(void) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    Scene s = { 0 };
    s.window = window;
    s.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(11, 9, 200, 171)];
    s.document = painted(0, 0, 190, 3000, [NSColor whiteColor]);
    s.scroll.documentView = s.document;
    [content addSubview:s.scroll];
    CRPaintedView *view = painted(225, 20, 60, 60, yellow());
    [content addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "at first"));
    scroll_by(&s, 0, 20);
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "scrolled"));
    view->back = cyan();
    [view setNeedsDisplay:YES];
    scroll_by(&s, 0, 20);
    scroll_by(&s, 0, 8);
    view.frame = NSMakeRect(220, 90, 70, 60);
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "scrolled twice, and a view moved"));
    view.hidden = YES;
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "a view was hidden"));
    ASSERT_PAINTS_THE_SAME(window, "a view was hidden");
    [window close];
}

/* So is what is painted without that Windows was asked for it: what a view wanted while it was painted, and all of the window
   when the picture is made anew or by somebody else */
static void test_repaint_all_that_is_painted_reaches_the_screen(void) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    CRPaintedView *view = plain(20, 20, 100, 60, yellow());
    [content addSubview:view];
    CRPaintedView *other = plain(200, 120, 30, 20, yellow());
    [content addSubview:other];
    [window makeKeyAndOrderFront:nil];
    pump();
    _CRWin32Window *w = _cr_win32_window_peer(window);

    /* a view which looks different each time it is painted, and asks for the next time */
    view->invalidatesItself = view->alternates = YES;
    [view setNeedsDisplay:YES];
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "a view which asks for a paint while it is painted"));
    for (int i = 0; i < 3; i++) {
        view->draws = 0;
        other->back = i & 1 ? yellow() : cyan();
        [other setNeedsDisplay:YES];
        pump();
        ASSERT_EQ(view->draws, 1); /* with the other one, and not for ever */
        ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "painted along with another view"));
        ASSERT_TRUE(!GetUpdateRect(w->hwnd, NULL, FALSE));
    }

    /* somebody asks for the picture between two paints */
    view->draws = 0;
    _cr_win32_window_render(window);
    pump();
    ASSERT_TRUE(view->draws >= 1 && view->draws <= 2);
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "after the picture was asked for"));
    view->invalidatesItself = view->alternates = NO;
    view->back = cyan();
    _cr_win32_window_render(window);
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "a new look which only the picture has"));

    /* a paint of a part finds that all has to be painted */
    view->back = yellow();
    w->backScale = 0;
    [other setNeedsDisplay:YES];
    pump();
    ASSERT_TRUE(cr_test_screen_shows_the_picture(window, "a small change after which all is painted"));
    ASSERT_PAINTS_THE_SAME(window, "at the end");
    [window close];
}

/* The part of a native control which shows, in pixels of the window; empty for a hidden one */
static RECT shown_part(NSWindow *window, NSView *view) {
    HWND hwnd = _cr_win32_view([view _peer])->hwnd;
    RECT r = { 0, 0, 0, 0 }, region;
    if (!IsWindowVisible(hwnd)) return r;
    GetWindowRect(hwnd, &r);
    MapWindowPoints(NULL, _cr_win32_window_hwnd(window), (POINT *)&r, 2);
    if (GetWindowRgnBox(hwnd, &region) != ERROR) {
        OffsetRect(&region, r.left, r.top);
        IntersectRect(&r, &r, &region);
    }
    return r;
}

/* The sidebar of a split view, which does not begin at the edge of the window, slides out and in: the picture is right with
   each step, on the screen too, and the native controls in it are cut at the edge of the split view and move with it */
static void test_repaint_sliding_sidebar(void) {
    _CRAnimationSetTestClock(YES);
    _CRAnimationsSetWanted(1);
    for (int i = 0; i < SCALE_COUNT * 2; i++) {
        double scale = g_scales[i / 2];
        BOOL natives = i & 1;
        CRPaintedView *content = painted(0, 0, WIDTH, HEIGHT, cyan());
        NSWindow *window = scaled_window(scale, content);
        NSSplitViewController *controller = [[NSSplitViewController alloc] init];
        NSViewController *side = [[NSViewController alloc] init], *body = [[NSViewController alloc] init];
        side.view = painted(0, 0, 151, 180, yellow());
        body.view = painted(0, 0, 100, 180, [NSColor whiteColor]);
        [controller addSplitViewItem:[NSSplitViewItem sidebarWithViewController:side]];
        [controller addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:body]];
        NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(9, 10, 131, 24)];
        NSPopUpButton *popUp = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(9, 50, 131, 24) pullsDown:NO];
        [popUp addItemWithTitle:@"Albums"];
        NSButton *button = [NSButton buttonWithTitle:@"Configure" target:nil action:NULL];
        button.frame = NSMakeRect(9, 90, 131, 24);
        NSArray<NSView *> *controls = natives ? @[ search, popUp, button ] : @[];
        for (NSView *control in controls) [side.view addSubview:control];
        controller.view.frame = NSMakeRect(21, 9, 252, 180);
        [content addSubview:controller.view];
        [window makeKeyAndOrderFront:nil];
        pump();
        ASSERT_TRUE(window.visible && side.view.frame.size.width == 151);
        RECT before[3];
        for (NSUInteger c = 0; c < controls.count; c++) {
            before[c] = shown_part(window, controls[c]);
            ASSERT_TRUE(!IsRectEmpty(&before[c]));
        }
        LONG edge = (LONG)floor(21 * scale + 0.5);
        for (int step = 0; step < 14; step++) { /* out in seven steps, and in again */
            if (step % 7 == 0) [controller toggleSidebar:nil];
            _CRAnimationStep(step / 7 * 10 + (step % 7) * 0.25 / 6);
            _cr_win32_window_layout_if_needed(_cr_win32_window_peer(window));
            char what[80];
            snprintf(what, sizeof(what), "scale %g, step %d", scale, step);
            pump();
            if (!natives) ASSERT_TRUE(cr_test_screen_shows_the_picture(window, what));
            ASSERT_PAINTS_THE_SAME(window, what);
            for (NSUInteger c = 0; c < controls.count; c++) {
                RECT part = shown_part(window, controls[c]);
                double x = 21 + side.view.frame.origin.x + 9;
                LONG right = (LONG)floor((x + 131) * scale + 0.5);
                BOOL hidden = step == 6 || right <= edge;
                BOOL as_it_should = hidden ? IsRectEmpty(&part)
                                           : part.left == MAX(edge, (LONG)floor(x * scale + 0.5)) && part.right == right &&
                                                 part.top == before[c].top && part.bottom == before[c].bottom;
                if (!as_it_should) {
                    fprintf(stderr, "    %s, control %d: from %ld to %ld, the sidebar is at %g\n", what, (int)c,
                            (long)part.left, (long)part.right, side.view.frame.origin.x);
                }
                ASSERT_TRUE(as_it_should);
            }
        }
        ASSERT_TRUE(side.view.frame.origin.x == 0 && side.view.frame.size.width == 151);
        [window close];
    }
    _CRAnimationsSetWanted(0);
    _CRAnimationSetTestClock(NO);
}

/* What is behind a native control: painted with what the window has there, also when only that has changed, and when the
   control or what is behind it was scrolled */
static void test_repaint_background_of_native_controls(void) {
    CRPaintedView *content = painted(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    Scene s = { 0 };
    s.window = window;
    s.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(11, 9, 200, 171)];
    s.document = painted(0, 0, 190, 3000, yellow());
    s.scroll.documentView = s.document;
    [content addSubview:s.scroll];
    NSButton *inside = [NSButton checkboxWithTitle:@"Inside" target:nil action:NULL];
    inside.frame = NSMakeRect(30, 60, 100, 22);
    [s.document addSubview:inside];
    NSButton *over = [NSButton checkboxWithTitle:@"Over" target:nil action:NULL];
    over.frame = NSMakeRect(60, 100, 100, 22);
    [content addSubview:over];
    [window makeKeyAndOrderFront:nil];
    pump();
    _CRWin32Control *peers[] = { (_CRWin32Control *)_cr_win32_view([inside _peer]),
                                 (_CRWin32Control *)_cr_win32_view([over _peer]) };
    for (int step = 0; step < 6; step++) {
        if (step == 1 || step == 2) scroll_by(&s, 0, 20);
        if (step == 3) {
            s.document->back = cyan();
            [s.document setNeedsDisplay:YES];
        }
        if (step == 4) over.frame = NSMakeRect(70, 60, 100, 22);
        if (step == 5) {
            over.hidden = YES;
            pump();
            s.document->back = [NSColor whiteColor];
            [s.document setNeedsDisplay:YES];
            pump();
            over.hidden = NO;
        }
        pump();
        uint64_t hashes[2];
        for (int i = 0; i < 2; i++) {
            ASSERT_TRUE(peers[i]->background != NULL);
            hashes[i] = peers[i]->backgroundHash;
            peers[i]->backgroundHash = 0;
        }
        /* asked again for all of the window */
        _cr_win32_window_render(window);
        for (int i = 0; i < 2; i++) {
            if (hashes[i] != peers[i]->backgroundHash) fprintf(stderr, "    step %d, control %d\n", step, i);
            ASSERT_TRUE(hashes[i] == peers[i]->backgroundHash);
        }
        pump();
    }
    [window close];
}

/* A native control in the header of a table stays where it is when the rows are scrolled, without waiting for a layout */
FOR_EACH_SCALE(test_repaint_native_control_in_a_table_header) {
    CRRepaintRows *rows = [CRRepaintRows new];
    NSScrollView *scroll;
    NSTableView *table;
    NSWindow *window = table_window(scale, rows, &scroll, &table);
    NSButton *button = [NSButton checkboxWithTitle:@"All" target:nil action:NULL];
    button.frame = NSMakeRect(60, 2, 50, 18);
    [table.headerView addSubview:button];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_view([button _peer])->hwnd;
    ASSERT_TRUE(hwnd != NULL && IsWindowVisible(hwnd));
    RECT before, after;
    GetWindowRect(hwnd, &before);
    for (int i = 1; i <= 4; i++) {
        [table scrollPoint:NSMakePoint(0, scroll.documentVisibleRect.origin.y + (i & 1 ? 2 : 20))];
        for (int pumped = 0; pumped < 2; pumped++) {
            GetWindowRect(hwnd, &after);
            if (!EqualRect(&before, &after)) {
                fprintf(stderr, "    step %d, pumped %d: at %ld,%ld, not %ld,%ld\n", i, pumped, after.left, after.top,
                        before.left, before.top);
            }
            ASSERT_TRUE(EqualRect(&before, &after) && IsWindowVisible(hwnd));
            pump();
        }
    }
    [window close];
}

static int g_nativeLooks;

/* In the class of the control, which inherits it */
static CRNativeChange counted_native_change(id self, SEL _cmd, double scale, int x, int y, BOOL shown) {
    g_nativeLooks++;
    IMP inherited = class_getMethodImplementation([_CRWin32Control class], _cmd);
    return ((CRNativeChange(*)(id, SEL, double, int, int, BOOL))(void *)inherited)(self, _cmd, scale, x, y, shown);
}

/* A layout looks at each native control once, however deep in the window it is */
static void test_repaint_layout_looks_at_a_control_once(void) {
    NSView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    NSView *inner = content;
    for (int i = 0; i < 12; i++) {
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(1, 1, WIDTH - 40, HEIGHT - 40)];
        [inner addSubview:view];
        inner = view;
    }
    NSButton *button = [NSButton checkboxWithTitle:@"Deep" target:nil action:NULL];
    button.frame = NSMakeRect(20, 20, 100, 22);
    [inner addSubview:button];
    [window makeKeyAndOrderFront:nil];
    pump();
    SEL look = @selector(nativeChangeAtScale:x:y:shown:);
    ASSERT_TRUE(class_addMethod(object_getClass(_cr_win32_view([button _peer])), look, (IMP)(void *)counted_native_change,
                                class_getMethodTypeEncoding([_CRWin32Control class], look)));
    g_nativeLooks = 0;
    _CRWin32Window *w = _cr_win32_window_peer(window);
    _cr_win32_window_schedule_layout(w);
    _cr_win32_window_layout_if_needed(w);
    ASSERT_EQ(g_nativeLooks, 1);
    [window close];
}

/* --- What the screen shows in between ---
   The system can show the window at any time, so the screen has to go from one whole picture to the next. The tests look
   at a window at the moments when the system tells it, or a native control, of a change. */

typedef struct {
    NSWindow *__unsafe_unretained window;
    int sizes;            /* how often the window got another size */
    int heights[64];      /* the client area then */
    int unpainted;        /* how many times the back buffer had not that size yet */
    int changed, tooSoon; /* native controls which came or went, and how many did before the window was painted */
    COLORREF wanted;      /* what the back buffer has at (x, y) when it is */
    int x, y;
} Watch;

static COLORREF back_pixel(NSWindow *window, int x, int y) {
    size_t stride;
    const unsigned char *pixels = _cr_image_pixels(_cr_win32_window_peer(window)->back, &stride);
    uint32_t p = ((const uint32_t *)(const void *)(pixels + (size_t)y * stride))[x];
    return RGB((p >> 16) & 255, (p >> 8) & 255, p & 255);
}

static COLORREF screen_pixel(HWND hwnd, int x, int y) {
    HDC dc = GetDC(hwnd);
    COLORREF colour = GetPixel(dc, x, y);
    ReleaseDC(hwnd, dc);
    return colour;
}

static LRESULT CALLBACK watch_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR data) {
    Watch *watch =(Watch *)data;
    if (message == WM_NCDESTROY) RemoveWindowSubclass(hwnd, watch_proc, id);
    if (!watch->window) return DefSubclassProc(hwnd, message, wparam, lparam);
    _CRWin32Window *w =_cr_win32_window_peer(watch->window);
    if (message == WM_SIZE && hwnd == w->hwnd && watch->sizes < 64) {
        watch->heights[watch->sizes++] = HIWORD(lparam);
        if (!w->back || CGImageGetHeight(w->back) != HIWORD(lparam)) watch->unpainted++;
    }
    if (message == WM_WINDOWPOSCHANGING && hwnd != w->hwnd &&
        ((const WINDOWPOS *)lparam)->flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW)) {
        watch->changed++;
        if (back_pixel(watch->window, watch->x, watch->y) != watch->wanted) watch->tooSoon++;
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
}

static HWND watch_control(Watch *watch, NSView *control) {
    HWND hwnd = _cr_win32_view([control _peer])->hwnd;
    SetWindowSubclass(hwnd, watch_proc, 77, (DWORD_PTR)watch);
    return hwnd;
}

static BOOL shows_in(HWND control, NSWindow *window) {
    return GetParent(control) == _cr_win32_window_hwnd(window) && IsWindowVisible(control);
}

/* A page with a native control and some rows below it */
static CRPaintedView *page_with_control(NSColor *back, CGFloat height, CGFloat y, NSButton **control) {
    CRPaintedView *page = plain(0, 0, WIDTH, height, back);
    *control = [NSButton checkboxWithTitle:@"Choice" target:nil action:NULL];
    (*control).frame = NSMakeRect(20, y, 120, 22);
    [page addSubview:*control];
    return page;
}

/* One page takes the place of another (way 0), or is hidden while the other one shows (1): the old native control stays
   until the picture without it is there, and nothing is left for later when the controls have changed */
static void test_repaint_pages_change_in_one_step(void) {
    for (int way = 0; way < 2; way++) {
        CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
        NSWindow *window = scaled_window(1, content);
        NSButton *oldControl, *newControl;
        CRPaintedView *oldPage = page_with_control([NSColor redColor], HEIGHT, 20, &oldControl);
        CRPaintedView *newPage = page_with_control([NSColor blueColor], HEIGHT, 100, &newControl);
        [content addSubview:oldPage];
        if (way) {
            [content addSubview:newPage];
            newPage.hidden = YES;
        }
        [window makeKeyAndOrderFront:nil];
        pump();
        static Watch watch; /* (the controls live on for a while after the test) */
        watch = (Watch){ .window = window, .wanted = RGB(0, 0, 255), .x = 200, .y = 150 };
        ASSERT_EQ(back_pixel(window, watch.x, watch.y), RGB(255, 0, 0));
        HWND was = watch_control(&watch, oldControl), is = watch_control(&watch, newControl);
        HWND hwnd = _cr_win32_window_hwnd(window);
        ASSERT_TRUE(shows_in(was, window) && !shows_in(is, window));

        if (way) {
            oldPage.hidden = YES;
            newPage.hidden = NO;
            oldControl.hidden = YES;
        } else {
            [oldPage removeFromSuperview];
            [content addSubview:newPage];
        }
        ASSERT_TRUE(shows_in(was, window));
        _cr_win32_window_layout_if_needed(_cr_win32_window_peer(window));
        ASSERT_TRUE(!shows_in(was, window) && shows_in(is, window));
        ASSERT_TRUE(watch.changed >= 2);
        ASSERT_EQ(watch.tooSoon, 0);
        ASSERT_TRUE(!GetUpdateRect(hwnd, NULL, FALSE) && !GetUpdateRect(is, NULL, FALSE));
        ASSERT_EQ(screen_pixel(hwnd, watch.x, watch.y), RGB(0, 0, 255));
        ASSERT_EQ(screen_pixel(hwnd, 60, 31), RGB(0, 0, 255)); /* (where the old control was) */
        pump();
        ASSERT_PAINTS_THE_SAME(window, way ? "a hidden page" : "a replaced page");
        watch.window = nil;
        [window close];
    }
}

/* A control which is taken out and put in again before the layout never goes; one which goes with its view does */
static void test_repaint_control_which_comes_back(void) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    NSButton *control;
    CRPaintedView *page = page_with_control([NSColor redColor], HEIGHT, 20, &control);
    [content addSubview:page];
    HWND released;
    @autoreleasepool {
        NSButton *other = [NSButton checkboxWithTitle:@"Other" target:nil action:NULL];
        other.frame = NSMakeRect(20, 60, 120, 22);
        [content addSubview:other];
        [window makeKeyAndOrderFront:nil];
        pump();
        released = _cr_win32_view([other _peer])->hwnd;
        ASSERT_TRUE(shows_in(released, window));
        [other removeFromSuperview];
    }
    static Watch watch;
    watch = (Watch){ .window = window };
    HWND hwnd = watch_control(&watch, control);
    [page removeFromSuperview];
    [content addSubview:page];
    pump();
    ASSERT_TRUE(shows_in(hwnd, window) && !IsWindow(released));
    ASSERT_EQ(watch.changed, 0);
    watch.window = nil;
    /* the window is closed with a control on its way out: that stays usable in another one */
    [page removeFromSuperview];
    [window close];
    window = nil;
    pump();
    CRPaintedView *second = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    window = scaled_window(1, second);
    [second addSubview:page];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(IsWindow(hwnd) && shows_in(hwnd, window));
    [window close];
}

/* A button which is painted here covers all of its window, so nothing clears it before: its picture would be gone until
   it is painted, which can be much later */
static void test_repaint_drawn_buttons_are_not_cleared(void) {
    CRPaintedView *content = plain(0, 0, WIDTH, HEIGHT, [NSColor whiteColor]);
    NSWindow *window = scaled_window(1, content);
    NSSegmentedControl *segments = [NSSegmentedControl segmentedControlWithLabels:@[ @"A", @"B" ]
                                                                     trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                           target:nil action:NULL];
    segments.frame = NSMakeRect(20, 20, 200, 24);
    segments.selectedSegment = 0;
    [content addSubview:segments];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND first = _cr_win32_view([segments _peer])->children[0]->hwnd;
    COLORREF chosen = screen_pixel(first, 12, 12);
    ASSERT_TRUE(chosen != GetSysColor(COLOR_BTNFACE) && chosen != RGB(255, 255, 255));
    segments.selectedSegment = 1;
    RedrawWindow(first, NULL, NULL, RDW_INVALIDATE | RDW_ERASE | RDW_ERASENOW);
    ASSERT_EQ(screen_pixel(first, 12, 12), chosen);
    pump();
    ASSERT_TRUE(screen_pixel(first, 12, 12) != chosen);
    [window close];
}

/* The pages of a preferences window, one higher than the other: the window goes from one height to the other in the steps
   of the animation only, and each step is painted when the window gets it */
static void test_repaint_window_of_another_height(void) {
    _CRAnimationSetTestClock(YES);
    _CRAnimationsSetWanted(1);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(150, 150, WIDTH, 150)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    CRPaintedView *pages[2];
    NSButton *controls[2];
    for (int i = 0; i < 2; i++) {
        CGFloat height = i ? 400 : 150;
        NSButton *control;
        pages[i] = page_with_control(i ? [NSColor blueColor] : [NSColor redColor], height, 20, &control);
        controls[i] = control;
        NSView *block = [[NSView alloc] initWithFrame:NSZeroRect];
        block.translatesAutoresizingMaskIntoConstraints = NO;
        [pages[i] addSubview:block];
        [NSLayoutConstraint activateConstraints:@[
            [block.topAnchor constraintEqualToAnchor:pages[i].topAnchor],
            [block.bottomAnchor constraintEqualToAnchor:pages[i].bottomAnchor],
            [block.leadingAnchor constraintEqualToAnchor:pages[i].leadingAnchor],
            [block.heightAnchor constraintEqualToConstant:height],
            [block.widthAnchor constraintEqualToConstant:10],
        ]];
    }
    window.contentView = pages[0];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    static Watch watch;
    watch = (Watch){ .window = window };
    SetWindowSubclass(hwnd, watch_proc, 77, (DWORD_PTR)&watch);
    double scale = window.backingScaleFactor;
    for (int i = 1; i >= 0; i--) {
        NSRect from = window.frame, to = [window frameRectForContentRect:NSMakeRect(0, 0, WIDTH, i ? 400 : 150)];
        to.origin = NSMakePoint(from.origin.x, NSMaxY(from) - to.size.height);
        watch.sizes = watch.unpainted = 0;
        window.contentView = nil;
        window.contentView = pages[i];
        ASSERT_TRUE(NSEqualRects(window.frame, from)); /* (as in AppKit) */
        [window setFrame:to display:YES animate:YES];
        pump();
        ASSERT_EQ(watch.sizes, 0);
        for (int step = 0; step <= 5; step++) {
            _CRAnimationStep(i * 10 + step * 0.1);
            pump();
            ASSERT_PAINTS_THE_SAME(window, "a step");
        }
        ASSERT_TRUE(NSEqualRects(window.frame, to));
        ASSERT_TRUE(watch.sizes >= 2 && watch.sizes <= 6);
        int before = (int)(from.size.height * scale + 0.5);
        for (int k = 0; k < watch.sizes; k++) {
            ASSERT_TRUE(i ? watch.heights[k] > before : watch.heights[k] < before);
            before = watch.heights[k];
        }
        ASSERT_EQ(before, (int)(to.size.height * scale + 0.5));
        ASSERT_EQ(watch.unpainted, 0);
        ASSERT_TRUE(shows_in(_cr_win32_view([controls[i] _peer])->hwnd, window));
    }
    /* without an animation: with the next layout, in one step */
    watch.sizes = watch.unpainted = 0;
    NSRect from = window.frame;
    window.contentView = pages[1];
    ASSERT_TRUE(NSEqualRects(window.frame, from));
    pump();
    ASSERT_EQ(watch.sizes, 1);
    ASSERT_EQ(watch.unpainted, 0);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.height, 400, 0.01);
    ASSERT_PAINTS_THE_SAME(window, "at once");
    watch.window = nil;
    [window close];
    _CRAnimationsSetWanted(0);
    _CRAnimationSetTestClock(NO);
}

void run_win32_repaint_tests(void) {
    RUN_TEST(test_repaint_layout_looks_at_a_control_once);
    RUN_TEST(test_repaint_pages_change_in_one_step);
    RUN_TEST(test_repaint_control_which_comes_back);
    RUN_TEST(test_repaint_drawn_buttons_are_not_cleared);
    RUN_TEST(test_repaint_window_of_another_height);
    RUN_TEST(test_repaint_scroll_paints_what_comes_into_sight);
    RUN_TEST(test_repaint_scroll_paints_little_below_other_views);
    RUN_TEST(test_repaint_table_scroll_paints_what_comes_into_sight);
    RUN_TEST(test_repaint_table_with_the_focus_scrolls);
    RUN_TEST(test_repaint_scroll_paints_no_more_than_what_shows);
    RUN_TEST(test_repaint_small_change_paints_its_area);
    RUN_TEST(test_repaint_draw_rect_gets_the_changed_part);
    RUN_TEST(test_repaint_shown_window);
    RUN_TEST(test_repaint_reaches_the_screen);
    RUN_TEST(test_repaint_all_that_is_painted_reaches_the_screen);
    RUN_TEST(test_repaint_sliding_sidebar);
    RUN_TEST(test_repaint_background_of_native_controls);
    RUN_TEST(test_repaint_native_control_in_a_table_header);
    RUN_TEST(test_repaint_changed_views);
    RUN_TEST(test_repaint_split_view);
    RUN_TEST(test_repaint_after_a_change_of_the_theme);
    RUN_TEST(test_repaint_scrolled_document);
    RUN_TEST(test_repaint_scrolled_document_shows_what_is_behind);
    RUN_TEST(test_repaint_scrolled_below_other_views);
    RUN_TEST(test_repaint_scrolled_in_views_with_layers);
    RUN_TEST(test_repaint_scrolled_views_in_the_document);
    RUN_TEST(test_repaint_scrolled_below_a_pinned_view);
    RUN_TEST(test_repaint_scrolled_in_a_frame_and_cut_off);
    RUN_TEST(test_repaint_scrolled_inside_of_a_scrolled_document);
    RUN_TEST(test_repaint_scrolled_table);
    RUN_TEST(test_repaint_table_gets_another_width);
    RUN_TEST(test_repaint_rows_are_laid_out_alone);
    RUN_TEST(test_repaint_random_changes);
}

#endif /* _WIN32 */
