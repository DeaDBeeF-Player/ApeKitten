/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Cursors: the standard cursors, the cursor rects of the views (which cursor a point of a window has: overlapping
 * rects, nested views, hidden views, rects made again when they are invalidated or the view changed) and what reaches
 * GDK when the pointer moves over them or -[NSCursor set] is sent; on GTK 3 also what a view hears when the pointer jumps
 * out of it. Suite "cursors" (--suite=cursors).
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

/* A flipped view whose cursor rects come from a list the test sets */
@interface CursorView : NSView
@property (nonatomic, strong) NSArray<NSArray *> *rectList;   /* @[ @[ NSValue rect, NSCursor ], ... ] */
@property (nonatomic, assign) BOOL fullWidthStrip;            /* a strip at the right edge, as wide as 10 */
@property (nonatomic, assign) int resetCount;
@property (nonatomic, strong) NSCursor *cursorToSetOnMotion;  /* -set in mouseMoved: */
@end

@implementation CursorView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self addTrackingArea:[[NSTrackingArea alloc]
            initWithRect:NSZeroRect
                 options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                   owner:self
                userInfo:nil]];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)resetCursorRects {
    _resetCount++;
    for (NSArray *entry in self.rectList) {
        [self addCursorRect:[entry[0] rectValue] cursor:entry[1]];
    }
    if (self.fullWidthStrip) {
        NSRect b = self.bounds;
        [self addCursorRect:NSMakeRect(b.size.width - 10, 0, 10, b.size.height) cursor:[NSCursor resizeLeftRightCursor]];
    }
}
- (void)mouseMoved:(NSEvent *)event {
    (void)event;
    [self.cursorToSetOnMotion set];
}
@end

static NSArray *entry(NSRect rect, NSCursor *cursor) {
    return @[ [NSValue valueWithRect:rect], cursor ];
}

/* A window with a plain content view of 400x300; the views to test go inside it */
static NSWindow *make_window(NSView **content) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    win.contentView = root;
    if (content) *content = root;
    return win;
}

static void show(NSWindow *win) {
    [win makeKeyAndOrderFront:nil];
    pump(20);
}

/* The name of the cursor of the topmost cursor rect at a point of a view (its coordinates), or "-" */
static const char *rect_cursor_at(NSWindow *win, NSView *view, double x, double y) {
    NSPoint p = [view convertPoint:NSMakePoint(x, y) toView:nil];
    NSCursor *c = [win _cursorRectCursorAtPoint:p];
    return c ? [c _cursorName] : "-";
}

/* --- The cursors --- */

static void test_standard_cursors_have_names_and_are_shared(void) {
    ASSERT_TRUE([NSCursor arrowCursor] == [NSCursor arrowCursor]);
    ASSERT_TRUE([NSCursor arrowCursor] != [NSCursor IBeamCursor]);
    ASSERT_STR_EQ([[NSCursor arrowCursor] _cursorName], "default");
    ASSERT_STR_EQ([[NSCursor IBeamCursor] _cursorName], "text");
    ASSERT_STR_EQ([[NSCursor pointingHandCursor] _cursorName], "pointer");
    ASSERT_STR_EQ([[NSCursor crosshairCursor] _cursorName], "crosshair");
    ASSERT_STR_EQ([[NSCursor openHandCursor] _cursorName], "grab");
    ASSERT_STR_EQ([[NSCursor closedHandCursor] _cursorName], "grabbing");
    ASSERT_STR_EQ([[NSCursor resizeLeftRightCursor] _cursorName], "ew-resize");
    ASSERT_STR_EQ([[NSCursor resizeUpDownCursor] _cursorName], "ns-resize");
    ASSERT_STR_EQ([[NSCursor resizeLeftCursor] _cursorName], "w-resize");
    ASSERT_STR_EQ([[NSCursor resizeRightCursor] _cursorName], "e-resize");
    ASSERT_STR_EQ([[NSCursor resizeUpCursor] _cursorName], "n-resize");
    ASSERT_STR_EQ([[NSCursor resizeDownCursor] _cursorName], "s-resize");
    ASSERT_STR_EQ([[NSCursor operationNotAllowedCursor] _cursorName], "not-allowed");
    ASSERT_STR_EQ([[NSCursor dragLinkCursor] _cursorName], "alias");
    ASSERT_STR_EQ([[NSCursor dragCopyCursor] _cursorName], "copy");
    ASSERT_STR_EQ([[NSCursor contextualMenuCursor] _cursorName], "context-menu");
}

static void test_current_cursor_push_and_pop(void) {
    [[NSCursor arrowCursor] set];
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor arrowCursor]);
    [[NSCursor IBeamCursor] set];
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor IBeamCursor]);
    [[NSCursor crosshairCursor] push];
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor crosshairCursor]);
    [[NSCursor openHandCursor] push];
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor openHandCursor]);
    [NSCursor pop];
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor crosshairCursor]);
    [NSCursor pop];
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor IBeamCursor]);
    [NSCursor pop]; /* nothing to go back to */
    ASSERT_TRUE([NSCursor currentCursor] == [NSCursor IBeamCursor]);
    [[NSCursor arrowCursor] set];
}

/* --- Cursor rects: which cursor a point has --- */

static void test_cursor_rect_gives_its_cursor_inside_only(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(10, 10, 80, 30), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);

    ASSERT_STR_EQ(rect_cursor_at(win, v, 20, 20), "text");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 89, 39), "text");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 95, 20), "-");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 20, 60), "-");
    [win close];
    pump(5);
}

static void test_overlapping_cursor_rects_the_last_added_wins(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor IBeamCursor]),
                    entry(NSMakeRect(50, 0, 100, 100), [NSCursor pointingHandCursor]) ];
    [root addSubview:v];
    show(win);

    ASSERT_STR_EQ(rect_cursor_at(win, v, 20, 50), "text");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 75, 50), "pointer");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 120, 50), "pointer");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 170, 50), "-");
    [win close];
    pump(5);
}

static void test_nested_views_subview_rects_win_over_the_superview(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *outer = [[CursorView alloc] initWithFrame:NSMakeRect(20, 20, 300, 200)];
    outer.rectList = @[ entry(NSMakeRect(0, 0, 300, 200), [NSCursor crosshairCursor]) ];
    CursorView *inner = [[CursorView alloc] initWithFrame:NSMakeRect(100, 50, 100, 100)];
    inner.rectList = @[ entry(NSMakeRect(0, 0, 100, 40), [NSCursor resizeUpDownCursor]) ];
    [root addSubview:outer];
    [outer addSubview:inner];
    show(win);

    /* inside the inner view's rect (coordinates of the inner view) */
    ASSERT_STR_EQ(rect_cursor_at(win, inner, 50, 20), "ns-resize");
    /* inside the inner view, but not in its rect: the outer rect shows through */
    ASSERT_STR_EQ(rect_cursor_at(win, inner, 50, 80), "crosshair");
    /* in the outer view, beside the inner one */
    ASSERT_STR_EQ(rect_cursor_at(win, outer, 10, 10), "crosshair");
    /* the same points given in the outer view's coordinates: the inner one is at (100, 50) in it */
    ASSERT_STR_EQ(rect_cursor_at(win, outer, 150, 70), "ns-resize");
    /* outside both */
    ASSERT_STR_EQ(rect_cursor_at(win, root, 390, 290), "-");
    [win close];
    pump(5);
}

static void test_hidden_views_have_no_cursor_rects(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *outer = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    CursorView *inner = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    outer.rectList = @[ entry(NSMakeRect(150, 0, 100, 100), [NSCursor IBeamCursor]) ];
    inner.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor pointingHandCursor]) ];
    [root addSubview:outer];
    [outer addSubview:inner];
    show(win);

    /* the points of the window which are (50, 50) and (200, 50) of the outer view */
    NSPoint inInner = [outer convertPoint:NSMakePoint(50, 50) toView:nil];
    NSPoint inOuter = [outer convertPoint:NSMakePoint(200, 50) toView:nil];

    ASSERT_STR_EQ([[win _cursorRectCursorAtPoint:inInner] _cursorName], "pointer");
    inner.hidden = YES;
    pump(10);
    ASSERT_TRUE([win _cursorRectCursorAtPoint:inInner] == nil);
    inner.hidden = NO;
    pump(10);
    ASSERT_STR_EQ([[win _cursorRectCursorAtPoint:inInner] _cursorName], "pointer");

    outer.hidden = YES;
    pump(10);
    ASSERT_TRUE([win _cursorRectCursorAtPoint:inOuter] == nil);
    ASSERT_TRUE([win _cursorRectCursorAtPoint:inInner] == nil);
    outer.hidden = NO;
    pump(10);
    ASSERT_STR_EQ([[win _cursorRectCursorAtPoint:inOuter] _cursorName], "text");
    [win close];
    pump(5);
}

static void test_discard_and_remove_cursor_rects(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "text");

    [v removeCursorRect:NSMakeRect(0, 0, 100, 100) cursor:[NSCursor IBeamCursor]];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "-");
    [v addCursorRect:NSMakeRect(0, 0, 100, 100) cursor:[NSCursor openHandCursor]];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "grab");
    [v discardCursorRects];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "-");
    /* an empty rect and no cursor are no cursor rects */
    [v addCursorRect:NSMakeRect(0, 0, 0, 10) cursor:[NSCursor openHandCursor]];
    [v addCursorRect:NSMakeRect(0, 0, 10, 10) cursor:(NSCursor * _Nonnull)nil];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 5, 5), "-");
    [win close];
    pump(5);
}

/* --- Cursor rects are made again --- */

static void test_cursor_rects_are_made_when_asked_for_and_again_when_invalidated(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);

    ASSERT_EQ(v.resetCount, 0);                    /* nobody asked yet: no work done */
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "text");
    ASSERT_EQ(v.resetCount, 1);
    rect_cursor_at(win, v, 60, 50);
    rect_cursor_at(win, v, 70, 50);
    ASSERT_EQ(v.resetCount, 1);                    /* the rects are kept */

    /* the program changes what it wants and says so */
    v.rectList = @[ entry(NSMakeRect(100, 0, 100, 100), [NSCursor pointingHandCursor]) ];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "text");  /* not said yet: the old rects */
    [win invalidateCursorRectsForView:v];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "-");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 150, 50), "pointer");
    ASSERT_EQ(v.resetCount, 2);

    [win resetCursorRects];                         /* all the views of the window */
    rect_cursor_at(win, v, 150, 50);
    ASSERT_EQ(v.resetCount, 3);

    [win close];
    pump(5);
}

static void test_cursor_rects_follow_a_resize_a_move_and_the_window(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    v.fullWidthStrip = YES; /* x from width - 10 */
    [root addSubview:v];
    show(win);

    ASSERT_STR_EQ(rect_cursor_at(win, v, 195, 50), "ew-resize");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 150, 50), "-");
    int count = v.resetCount;

    v.frame = NSMakeRect(50, 50, 300, 100);         /* wider: the strip moves with the edge */
    pump(20);
    ASSERT_STR_EQ(rect_cursor_at(win, v, 295, 50), "ew-resize");
    ASSERT_STR_EQ(rect_cursor_at(win, v, 195, 50), "-");
    ASSERT_TRUE(v.resetCount > count);

    count = v.resetCount;
    v.frame = NSMakeRect(20, 80, 300, 100);         /* moved: made again, and the points are those of the view */
    pump(20);
    ASSERT_STR_EQ(rect_cursor_at(win, v, 295, 50), "ew-resize");
    NSPoint inWindow = [v convertPoint:NSMakePoint(295, 50) toView:nil];
    ASSERT_STR_EQ([[win _cursorRectCursorAtPoint:inWindow] _cursorName], "ew-resize");
    ASSERT_TRUE(v.resetCount > count);

    /* taken out of the window and put back (into another one): made again for the new window */
    count = v.resetCount;
    [v removeFromSuperview];
    [root addSubview:v];
    pump(20);
    ASSERT_STR_EQ(rect_cursor_at(win, v, 295, 50), "ew-resize");
    ASSERT_TRUE(v.resetCount > count);
    [win close];
    pump(5);
}

static void test_cursor_rects_in_a_scroll_view_count_where_they_show(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    CursorView *document = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 150, 600)];
    document.rectList = @[ entry(NSMakeRect(0, 20, 100, 30), [NSCursor resizeLeftRightCursor]),
                           entry(NSMakeRect(0, 120, 100, 30), [NSCursor crosshairCursor]) ];
    CursorView *inner = [[CursorView alloc] initWithFrame:NSMakeRect(0, 60, 50, 20)];
    inner.rectList = @[ entry(NSMakeRect(0, 0, 50, 20), [NSCursor IBeamCursor]) ];
    [document addSubview:inner];
    scroll.documentView = document;
    [root addSubview:scroll];
    show(win);

    ASSERT_STR_EQ(rect_cursor_at(win, document, 50, 30), "ew-resize");
    ASSERT_STR_EQ(rect_cursor_at(win, document, 50, 10), "-");
    ASSERT_STR_EQ(rect_cursor_at(win, inner, 20, 10), "text");
    ASSERT_STR_EQ(rect_cursor_at(win, document, 50, 130), "-"); /* below what shows */

    [document scrollPoint:NSMakePoint(0, 100)];
    pump(20);
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 100.0, 1.0);
    ASSERT_STR_EQ(rect_cursor_at(win, document, 50, 130), "crosshair");
    ASSERT_STR_EQ(rect_cursor_at(win, document, 50, 30), "-");  /* above it now */
    [win close];
    pump(5);
}

static void test_disabled_cursor_rects_of_a_window_are_not_used(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);
    ASSERT_TRUE([win areCursorRectsEnabled]);
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "text");
    [win disableCursorRects];
    ASSERT_TRUE(![win areCursorRectsEnabled]);
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "-");
    [win enableCursorRects];
    ASSERT_STR_EQ(rect_cursor_at(win, v, 50, 50), "text");
    [win close];
    pump(5);
}

/* --- What reaches GDK --- */

/* The pointer moves to a point of the view (its own coordinates, Y down as GTK has them) */
static void pointer_to(NSWindow *win, NSView *view, double x, double y) {
#if CR_GTK == 3
    GtkWidget *top = [win _gtkWindowWidget];
    int tx = 0, ty = 0;
    gtk_widget_translate_coordinates([view _gtkWidget], top, (int)x, (int)y, &tx, &ty);
    _cr_gtk_test_motion(top, tx, ty, 0);
#else
    (void)win;
    _cr_gtk_test_motion([view _gtkWidget], x, y, 0);
#endif
}

/* The name of the cursor which the window (GTK 3) or the view's widget (GTK 4) has now; NULL: the default */
static const char *shown_cursor(NSWindow *win, NSView *view) {
#if CR_GTK == 3
    (void)view;
    const char *name = _cr_input_cursor_name([win _gtkWindowWidget]);
    GdkCursor *cursor = gdk_window_get_cursor(gtk_widget_get_window([win _gtkWindowWidget]));
    if ((cursor != NULL) != (name != NULL)) return "(GDK and the router disagree)";
    return name;
#else
    (void)win;
    GdkCursor *cursor = gtk_widget_get_cursor([view _gtkWidget]);
    return cursor ? gdk_cursor_get_name(cursor) : NULL;
#endif
}

static void test_pointer_over_a_cursor_rect_changes_the_cursor(void) {
    [[NSCursor arrowCursor] set];
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor resizeLeftRightCursor]),
                    entry(NSMakeRect(100, 0, 100, 40), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);

    pointer_to(win, v, 150, 90);                    /* in no rect */
    ASSERT_TRUE(shown_cursor(win, v) == NULL);
    pointer_to(win, v, 50, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "ew-resize");
    pointer_to(win, v, 150, 90);
    ASSERT_TRUE(shown_cursor(win, v) == NULL);      /* back to the default one on leaving the rect */
    pointer_to(win, v, 150, 20);
    ASSERT_STR_EQ(shown_cursor(win, v), "text");
    pointer_to(win, v, 99, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "ew-resize");
    [win close];
    pump(5);
}

static void test_set_in_mouse_moved_wins_over_the_rects_and_set_applies_at_once(void) {
    [[NSCursor arrowCursor] set];
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor resizeLeftRightCursor]) ];
    [root addSubview:v];
    show(win);

    v.cursorToSetOnMotion = [NSCursor crosshairCursor];
    pointer_to(win, v, 50, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "crosshair"); /* the view said so, the rect is for views which did not */
    pointer_to(win, v, 150, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "crosshair"); /* also where there is no rect */

    /* a view which says nothing leaves it to the rects again */
    v.cursorToSetOnMotion = nil;
    pointer_to(win, v, 50, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "ew-resize");

    /* -set outside of a motion goes to the window under the pointer at once */
    [[NSCursor openHandCursor] set];
    ASSERT_STR_EQ(shown_cursor(win, v), "grab");
    [[NSCursor closedHandCursor] push];
    ASSERT_STR_EQ(shown_cursor(win, v), "grabbing");
    [NSCursor pop];
    ASSERT_STR_EQ(shown_cursor(win, v), "grab");

    /* until the pointer moves on */
    pointer_to(win, v, 150, 50);
    ASSERT_TRUE(shown_cursor(win, v) == NULL);
    [[NSCursor arrowCursor] set];
    [win close];
    pump(5);
}

static void test_hidden_pointer_is_none_until_it_moves(void) {
    [[NSCursor arrowCursor] set];
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 100, 100), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);
    pointer_to(win, v, 50, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "text");

    [NSCursor setHiddenUntilMouseMoves:YES];
    ASSERT_STR_EQ(shown_cursor(win, v), "none");
    pointer_to(win, v, 60, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "text");

    [NSCursor hide];
    ASSERT_STR_EQ(shown_cursor(win, v), "none");
    pointer_to(win, v, 70, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "none");    /* hide stays until unhide */
    [NSCursor unhide];
    pointer_to(win, v, 80, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "text");
    [[NSCursor arrowCursor] set];
    [win close];
    pump(5);
}

/* A widget which asked for a cursor itself (the divider of a split view) keeps it over the cursor rects of a view
   around it */
static void test_cursor_asked_by_a_widget_is_kept_over_cursor_rects(void) {
    [[NSCursor arrowCursor] set];
    NSView *root;
    NSWindow *win = make_window(&root);
    CursorView *v = [[CursorView alloc] initWithFrame:NSMakeRect(50, 50, 200, 100)];
    v.rectList = @[ entry(NSMakeRect(0, 0, 200, 100), [NSCursor IBeamCursor]) ];
    [root addSubview:v];
    show(win);

    pointer_to(win, v, 50, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "text");
    _cr_gtk_set_cursor([v _gtkWidget], "col-resize");
    pointer_to(win, v, 60, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "col-resize");
    _cr_gtk_set_cursor([v _gtkWidget], NULL);
    pointer_to(win, v, 70, 50);
    ASSERT_STR_EQ(shown_cursor(win, v), "text");
    [win close];
    pump(5);
}

#if CR_GTK == 3
/* --- The pointer itself --- */

@interface CrossedView : NSView
@property (nonatomic) int entered, exited;
@end
@implementation CrossedView
- (void)mouseEntered:(NSEvent *)event { (void)event; _entered++; }
- (void)mouseExited:(NSEvent *)event { (void)event; _exited++; }
@end

/* Puts the pointer at a point of the view, in one motion */
static void warp_to(NSView *view, double x, double y) {
    GtkWidget *top = gtk_widget_get_toplevel([view _gtkWidget]);
    int tx = 0, ty = 0, ox = 0, oy = 0;
    gtk_widget_translate_coordinates([view _gtkWidget], top, (int)x, (int)y, &tx, &ty);
    gdk_window_get_origin(gtk_widget_get_window(top), &ox, &oy);
    GdkSeat *seat = gdk_display_get_default_seat(gtk_widget_get_display(top));
    gdk_device_warp(gdk_seat_get_pointer(seat), gtk_widget_get_screen(top), ox + tx, oy + ty);
    gdk_display_flush(gtk_widget_get_display(top));
    pump(30);
}

/* One motion takes the pointer from a view into a scrolled area or a button, which have windows of their own for GDK, and
   back: the view is told each time, not only with the next motion */
static void test_a_jump_of_the_pointer_leaves_and_enters_a_view_at_once(void) {
    NSView *root;
    NSWindow *win = make_window(&root);
    CrossedView *view = [[CrossedView alloc] initWithFrame:NSMakeRect(0, 200, 400, 100)];
    [view addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways |
                                                               NSTrackingInVisibleRect
                                                         owner:view
                                                      userInfo:nil]];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    scroll.documentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(220, 50, 160, 100);
    [root addSubview:view];
    [root addSubview:scroll];
    [root addSubview:button];
    show(win);
    warp_to(view, 100, 50);
    warp_to(view, 110, 50);
    ASSERT_EQ(view.entered, 1);
    ASSERT_EQ(view.exited, 0);
    warp_to(scroll, 100, 100);
    ASSERT_EQ(view.exited, 1);
    warp_to(view, 100, 50);
    ASSERT_EQ(view.entered, 2);
    warp_to(button, 80, 50);
    ASSERT_EQ(view.exited, 2);
    warp_to(view, 100, 50);
    ASSERT_EQ(view.entered, 3);
    ASSERT_EQ(view.exited, 2);
    _cr_gtk_test_park_pointer();
    [win close];
    pump(5);
}
#endif

void run_cursor_tests(void) {
    RUN_TEST(test_standard_cursors_have_names_and_are_shared);
    RUN_TEST(test_current_cursor_push_and_pop);
    RUN_TEST(test_cursor_rect_gives_its_cursor_inside_only);
    RUN_TEST(test_overlapping_cursor_rects_the_last_added_wins);
    RUN_TEST(test_nested_views_subview_rects_win_over_the_superview);
    RUN_TEST(test_hidden_views_have_no_cursor_rects);
    RUN_TEST(test_discard_and_remove_cursor_rects);
    RUN_TEST(test_cursor_rects_are_made_when_asked_for_and_again_when_invalidated);
    RUN_TEST(test_cursor_rects_follow_a_resize_a_move_and_the_window);
    RUN_TEST(test_cursor_rects_in_a_scroll_view_count_where_they_show);
    RUN_TEST(test_disabled_cursor_rects_of_a_window_are_not_used);
    RUN_TEST(test_pointer_over_a_cursor_rect_changes_the_cursor);
    RUN_TEST(test_set_in_mouse_moved_wins_over_the_rects_and_set_applies_at_once);
    RUN_TEST(test_hidden_pointer_is_none_until_it_moves);
    RUN_TEST(test_cursor_asked_by_a_widget_is_kept_over_cursor_rects);
#if CR_GTK == 3
    RUN_TEST(test_a_jump_of_the_pointer_leaves_and_enters_a_view_at_once);
#endif
}
