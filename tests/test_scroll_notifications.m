/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What views which follow a scroll view or another view are told: NSViewBoundsDidChangeNotification of the clip view
 * (a header which follows the scroll, a pinned title, rows which show only when scrolled to), live scroll
 * notifications of the scroll view, NSViewFrameDidChangeNotification (an image which is drawn again when its view got
 * another size), the owners of tracking areas and the delegate of a window with another size, and the positions which
 * Home and End scroll to. Suite "scrollnotify" (--suite=scrollnotify), also part
 * of the Windows test program. Scrolling by the user is simulated on GTK only (the adjustments of the scrolled window).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <math.h>
#ifdef _WIN32
#include "win32/quiet_pump.h"
#elif !defined(__APPLE__)
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include "gtk_test_helpers.h"
#endif
#ifndef __APPLE__
#import "../ApeKitten/AppKit/_CREvents.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#import "../ApeKitten/AppKit/_CRWindow.h"
#import "../ApeKitten/AppKit/backend/_crb_container.h"
#endif

#define ASSERT_FALSE(cond) ASSERT_TRUE(!(cond))

static void pump(unsigned int milliseconds) {
#ifdef _WIN32
    cr_test_pump_until_quiet(milliseconds);
#elif defined(__APPLE__)
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:milliseconds / 1000.0]];
#else
    cr_test_pump_steps_until_quiet((int)milliseconds, 1000);
#endif
}

/* The whole time, for a check that nothing (more) is told */
static void pump_whole(unsigned int milliseconds) {
#if defined(_WIN32) || defined(__APPLE__)
    pump(milliseconds);
#else
    cr_test_pump_steps((int)milliseconds, 1000);
#endif
}

@interface CRNotifyCounter : NSObject {
@public
    int bounds, frames, willStart, live, didEnd;
    NSMutableArray<NSString *> *order;
    NSScrollView *watched;      /* its position when the bounds changed is kept in followed */
    CGFloat followed;
}
- (void)observe:(NSString *)name object:(id)object selector:(SEL)selector;
@end

@implementation CRNotifyCounter
- (instancetype)init {
    self = [super init];
    order = [NSMutableArray array];
    return self;
}
- (void)observe:(NSString *)name object:(id)object selector:(SEL)selector {
    [NSNotificationCenter.defaultCenter addObserver:self selector:selector name:name object:object];
}
- (void)boundsChanged:(NSNotification *)n {
    (void)n;
    bounds++;
    [order addObject:@"bounds"];
    if (watched) followed = watched.documentVisibleRect.origin.y;
}
- (void)frameChanged:(NSNotification *)n { (void)n; frames++; }
- (void)willStart:(NSNotification *)n { (void)n; willStart++; [order addObject:@"will"]; }
- (void)live:(NSNotification *)n { (void)n; live++; [order addObject:@"live"]; }
- (void)ended:(NSNotification *)n { (void)n; didEnd++; [order addObject:@"end"]; }
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
@end

@interface CRNotifyFlipped : NSView
@end
@implementation CRNotifyFlipped
- (BOOL)isFlipped { return YES; }
@end

/* A scroll view (300 x 200, vertical scroller) with a flipped 280 x 2000 document, in a window; the header follows
   the scroll as the header of a list does */
typedef struct {
    NSWindow *window;
    NSScrollView *scroll;
    NSView *document;
} CRScrollFixture;

static CRScrollFixture make_fixture(void) {
    [NSApplication sharedApplication];
    CRScrollFixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered defer:NO];
    f.window.releasedWhenClosed = NO;
    f.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    f.scroll.hasVerticalScroller = YES;
    f.scroll.hasHorizontalScroller = NO;
    f.document = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, 280, 2000)];
    f.document.translatesAutoresizingMaskIntoConstraints = NO;
    f.scroll.documentView = f.document;
    [f.document.widthAnchor constraintEqualToConstant:280].active = YES;
    [f.document.heightAnchor constraintEqualToConstant:2000].active = YES;
    [f.window.contentView addSubview:f.scroll];
    [f.window makeKeyAndOrderFront:nil];
    pump(200);
    return f;
}

/* Scrolling by the program tells the clip view's observers once per change, and none of the live scroll ones */
static void test_programmatic_scroll_posts_bounds_changes_only(void) {
    CRScrollFixture f = make_fixture();
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    f.scroll.contentView.postsBoundsChangedNotifications = YES;
    [c observe:NSViewBoundsDidChangeNotification object:f.scroll.contentView selector:@selector(boundsChanged:)];
    [c observe:NSScrollViewWillStartLiveScrollNotification object:f.scroll selector:@selector(willStart:)];
    [c observe:NSScrollViewDidLiveScrollNotification object:f.scroll selector:@selector(live:)];
    [c observe:NSScrollViewDidEndLiveScrollNotification object:f.scroll selector:@selector(ended:)];

    [f.document scrollPoint:NSMakePoint(0, 400)];
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 400.0, 0.5);
    ASSERT_EQ(c->bounds, 1);
    [f.scroll.contentView scrollToPoint:NSMakePoint(0, 700)];
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 700.0, 0.5);
    ASSERT_EQ(c->bounds, 2);
    pump(400);
    ASSERT_EQ(c->willStart, 0);
    ASSERT_EQ(c->live, 0);
    ASSERT_EQ(c->didEnd, 0);

    f.scroll.contentView.postsBoundsChangedNotifications = NO;
    [f.document scrollPoint:NSMakePoint(0, 100)];
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 100.0, 0.5);
    ASSERT_EQ(c->bounds, 2); /* not asked for */
    [f.window close];
}

/* Home and End as a list view does them: the top, and the document's height less what shows */
static void test_scroll_to_first_and_last_position(void) {
    CRScrollFixture f = make_fixture();
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    f.scroll.contentView.postsBoundsChangedNotifications = YES;
    [c observe:NSViewBoundsDidChangeNotification object:f.scroll.contentView selector:@selector(boundsChanged:)];
    CGFloat last = f.document.frame.size.height - f.scroll.contentSize.height;
    [f.document scrollPoint:NSMakePoint(0, last)];
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, last, 0.5);
    ASSERT_DOUBLE_EQ(NSMaxY(f.scroll.documentVisibleRect), 2000.0, 0.5);
    ASSERT_EQ(c->bounds, 1);
    [f.document scrollPoint:NSMakePoint(0, 0)];
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 0.0, 0.5);
    ASSERT_EQ(c->bounds, 2);
    [f.document scrollPoint:NSMakePoint(0, 0)]; /* where it is: nothing changed */
    ASSERT_EQ(c->bounds, 2);
    /* page down and up, as PageDown and PageUp do */
    NSRect visible = f.scroll.documentVisibleRect;
    [f.document scrollPoint:NSMakePoint(visible.origin.x, visible.origin.y + visible.size.height - 20)];
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, visible.size.height - 20, 0.5);
    [f.window close];
}

@interface CRNotifyFlippedClip : NSClipView
@end
@implementation CRNotifyFlippedClip
- (BOOL)isFlipped { return YES; }
@end

/* The point of -[NSClipView scrollToPoint:] is in the clip view's coordinates: it counts from the top of the document in
   a clip view which is flipped, also when the document is not; in a plain one it is a point of the document (the numbers
   are those of macOS) */
static void test_clip_view_scrolls_in_its_own_coordinates(void) {
    [NSApplication sharedApplication];
    for (int k = 0; k < 4; k++) {
        BOOL flippedDocument = (k & 1) != 0, flippedClip = (k & 2) != 0;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 80)];
        scroll.hasVerticalScroller = YES;
        if (flippedClip) scroll.contentView = [[CRNotifyFlippedClip alloc] initWithFrame:NSMakeRect(0, 0, 200, 80)];
        NSView *document = flippedDocument ? [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, 150, 300)]
                                           : [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 150, 300)];
        document.translatesAutoresizingMaskIntoConstraints = NO;
        scroll.documentView = document;
        [document.widthAnchor constraintEqualToConstant:150].active = YES;
        NSLayoutConstraint *height = [document.heightAnchor constraintEqualToConstant:300];
        height.active = YES;
        [window.contentView addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        CGFloat shown = scroll.contentSize.height;
        BOOL fromTop = flippedClip && !flippedDocument;

        /* a point of the document, which goes to the origin of the clip view's bounds: to the top of a flipped one */
        [document scrollPoint:NSMakePoint(0, 200)];
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, fromTop ? 200 - shown : 200, 0.5);
        [scroll.contentView scrollToPoint:NSZeroPoint];
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, fromTop ? 300 - shown : 0, 0.5);
        [scroll.contentView scrollToPoint:NSMakePoint(0, 50)];
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, fromTop ? 300 - shown - 50 : 50, 0.5);

        /* a form which is filled again and scrolled to its top before it is laid out */
        if (flippedClip) {
            height.constant = 500;
            [scroll.contentView scrollToPoint:NSZeroPoint];
            pump(100);
            ASSERT_DOUBLE_EQ(document.frame.size.height, 500.0, 0.5);
            ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, fromTop ? 500 - shown : 0, 0.5);
        }
        [window close];
    }
}

/* A view in a document is at once where the program has scrolled it, before anything is laid out: points, rects and hits,
   also through two scroll views, one in the other (the numbers are those of macOS) */
static void test_places_follow_a_scroll_at_once(void) {
    [NSApplication sharedApplication];
    for (int nested = 0; nested < 2; nested++) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 300)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *root = window.contentView;
        NSScrollView *outer = nil;
        if (nested) {
            outer = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
            outer.documentView = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, 250, 900)];
            [root addSubview:outer];
        }
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 50, 200, 200)];
        scroll.hasVerticalScroller = YES;
        scroll.hasHorizontalScroller = YES;
        CRNotifyFlipped *document = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, 600, 2000)];
        NSView *first = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 1000)];
        NSView *second = [[NSView alloc] initWithFrame:NSMakeRect(0, 1000, 600, 1000)];
        [document addSubview:first];
        [document addSubview:second];
        scroll.documentView = document;
        [nested ? (NSView *)outer.documentView : root addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        /* the top left corner of the inner scroll view, in the window */
        CGFloat top = 250;
        ASSERT_TRUE(NSEqualPoints([document convertPoint:NSZeroPoint toView:nil], NSMakePoint(20, top)));
        NSPoint inside = NSMakePoint(60, top - 100);
        ASSERT_TRUE([root hitTest:inside] == first);

        [document scrollPoint:NSMakePoint(30, 1200)];
        ASSERT_TRUE(NSEqualPoints([document convertPoint:NSMakePoint(30, 1200) toView:nil], NSMakePoint(20, top)));
        ASSERT_TRUE(NSEqualPoints([document convertPoint:NSMakePoint(20, top) fromView:nil], NSMakePoint(30, 1200)));
        ASSERT_TRUE(NSEqualRects([second convertRect:NSMakeRect(30, 700, 10, 100) toView:scroll],
                                 NSMakeRect(0, 0, 10, 100)));
        ASSERT_TRUE(NSEqualRects([second convertRect:NSMakeRect(0, 0, 10, 10) toView:first],
                                 NSMakeRect(0, -1000, 10, 10)));
        ASSERT_TRUE([root hitTest:inside] == second);
        if (nested) {
            [outer.documentView scrollPoint:NSMakePoint(0, 40)];
            top += 40;
            ASSERT_TRUE(NSEqualPoints([document convertPoint:NSMakePoint(30, 1200) toView:nil], NSMakePoint(20, top)));
            ASSERT_TRUE(NSEqualPoints([document convertPoint:NSMakePoint(30, 1200) toView:outer], NSMakePoint(20, 300 - top)));
        }
        /* and it stays there when all is laid out */
        pump(100);
        ASSERT_TRUE(NSEqualPoints([document convertPoint:NSMakePoint(30, 1200) toView:nil], NSMakePoint(20, top)));
        ASSERT_TRUE([root hitTest:inside] == second);
        [window close];
    }
}

/* The origin of the bounds of a clip view is how far the document is scrolled, in the coordinates of the clip view, and
   what is converted through it does not count that twice (the numbers are those of macOS) */
static void test_clip_view_bounds_have_the_scroll_offset(void) {
    [NSApplication sharedApplication];
    for (int k = 0; k < 4; k++) {
        BOOL flippedDocument = (k & 1) != 0, flippedClip = (k & 2) != 0;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 200)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 20, 100, 100)];
        scroll.hasVerticalScroller = YES;
        if (flippedClip) scroll.contentView = [[CRNotifyFlippedClip alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        NSRect frame = NSMakeRect(0, 0, 60, 500);
        NSView *document = flippedDocument ? [[CRNotifyFlipped alloc] initWithFrame:frame]
                                           : [[NSView alloc] initWithFrame:frame];
        scroll.documentView = document;
        NSView *root = window.contentView;
        [root addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        NSClipView *clip = scroll.contentView;
        ASSERT_TRUE(clip.postsBoundsChangedNotifications);
        BOOL fromTop = flippedClip && !flippedDocument;
        [document scrollPoint:NSMakePoint(0, fromTop ? 160 : 60)];
        CGFloat y = fromTop ? 340 : 60;
        CGFloat w = scroll.contentSize.width; /* (the scroller may take a part of the width) */
        ASSERT_DOUBLE_EQ(scroll.contentSize.height, 100.0, 0.01);
        ASSERT_TRUE(NSEqualRects(clip.bounds, NSMakeRect(0, y, w, 100)));
        ASSERT_TRUE(NSEqualRects(scroll.documentVisibleRect, NSMakeRect(0, 60, w, 100)));
        ASSERT_TRUE(NSEqualRects(clip.visibleRect, clip.bounds));
        ASSERT_DOUBLE_EQ(document.visibleRect.origin.y, 60.0, 0.01);
        ASSERT_DOUBLE_EQ(document.visibleRect.size.height, 100.0, 0.01);
        ASSERT_TRUE(NSEqualRects([clip convertRect:clip.bounds toView:root], NSMakeRect(10, 20, w, 100)));
        ASSERT_TRUE(NSEqualRects([clip convertRect:clip.bounds toView:document], NSMakeRect(0, 60, w, 100)));
        ASSERT_TRUE([root hitTest:NSMakePoint(50, 60)] == document);

        [clip setBoundsOrigin:NSMakePoint(0, 90)];
        ASSERT_DOUBLE_EQ(clip.bounds.origin.y, 90.0, 0.5);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, fromTop ? 310 : 90, 0.5);
        [window close];
    }
    /* a clip view without a document, or without a scroll view */
    NSScrollView *empty = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    ASSERT_TRUE(NSEqualPoints(empty.contentView.bounds.origin, NSZeroPoint));
    NSClipView *loose = [[NSClipView alloc] initWithFrame:NSMakeRect(5, 5, 50, 40)];
    ASSERT_TRUE(NSEqualRects(loose.bounds, NSMakeRect(0, 0, 50, 40)));
}

/* A clip view is flipped when its document is, or when a subclass says so; it finds the views in its document by a point
   of the scroll view, and a rect is scrolled to by the least way whatever is flipped (the numbers are those of macOS) */
static void test_clip_view_is_flipped_with_its_document(void) {
    [NSApplication sharedApplication];
    NSClipView *loose = [[NSClipView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    ASSERT_FALSE(loose.isFlipped);
    loose.documentView = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, 20, 200)];
    ASSERT_TRUE(loose.isFlipped);
    for (int k = 0; k < 4; k++) {
        BOOL flippedDocument = (k & 1) != 0, flippedClip = (k & 2) != 0, fromTop = flippedClip && !flippedDocument;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 200)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 20, 100, 100)];
        scroll.hasVerticalScroller = YES;
        if (flippedClip) scroll.contentView = [[CRNotifyFlippedClip alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        NSRect frame = NSMakeRect(0, 0, 60, 500);
        NSView *document = flippedDocument ? [[CRNotifyFlipped alloc] initWithFrame:frame]
                                           : [[NSView alloc] initWithFrame:frame];
        NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(0, 200, 60, 30)];
        [document addSubview:inner];
        scroll.documentView = document;
        [window.contentView addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        NSClipView *clip = scroll.contentView;
        ASSERT_EQ(clip.isFlipped, flippedDocument || flippedClip);

        [clip scrollToPoint:NSMakePoint(0, 200)]; /* the document shows from 200 to 300 */
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 200, 0.5);
        /* the points count from the top left of the scroll view */
        ASSERT_TRUE([clip hitTest:NSMakePoint(5, flippedDocument ? 10 : 90)] == inner);
        ASSERT_TRUE([clip hitTest:NSMakePoint(5, 50)] == document);
        ASSERT_TRUE([clip hitTest:NSMakePoint(80, 50)] == clip); /* beside the document */
        ASSERT_TRUE([clip hitTest:NSMakePoint(-1, 50)] == nil);
        ASSERT_TRUE([clip hitTest:NSMakePoint(5, 101)] == nil);

        ASSERT_FALSE([document scrollRectToVisible:NSMakeRect(0, 250, 5, 10)]);
        ASSERT_TRUE([document scrollRectToVisible:NSMakeRect(0, 10, 5, 10)]);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 10, 0.5);
        ASSERT_TRUE([document scrollRectToVisible:NSMakeRect(0, 480, 5, 10)]);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 390, 0.5);
        [document scrollPoint:NSMakePoint(0, 250)];
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, fromTop ? 150 : 250, 0.5);
        clip.hidden = YES;
        ASSERT_TRUE([clip hitTest:NSMakePoint(5, 50)] == nil);
        [window close];
    }
}

@interface CRNotifyLimitedClip : NSClipView {
@public
    CGFloat highest; /* 0: no limit */
    int asked;
}
@end
@implementation CRNotifyLimitedClip
- (NSRect)constrainBoundsRect:(NSRect)proposedBounds {
    asked++;
    NSRect bounds = [super constrainBoundsRect:proposedBounds];
    if (highest > 0 && bounds.origin.y > highest) bounds.origin.y = highest;
    return bounds;
}
@end

/* A clip view keeps the bounds it is asked about to the document, and a subclass which says more is asked when the
   program scrolls to a point or a rect, or sets the origin of the bounds, but not by -scrollToPoint: (the numbers are those
   of macOS), when the user scrolls, and when what shows gets another size */
static void test_clip_view_constrains_its_bounds(void) {
    [NSApplication sharedApplication];
    NSClipView *loose = [[NSClipView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    ASSERT_TRUE(NSEqualRects([loose constrainBoundsRect:NSMakeRect(20, 30, 40, 50)], NSMakeRect(0, 0, 40, 50)));
    for (int flipped = 0; flipped < 2; flipped++) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        CRNotifyLimitedClip *clip = [[CRNotifyLimitedClip alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        scroll.contentView = clip;
        NSRect frame = NSMakeRect(0, 0, 400, 400);
        NSView *document = flipped ? [[CRNotifyFlipped alloc] initWithFrame:frame] : [[NSView alloc] initWithFrame:frame];
        scroll.documentView = document;
        [window.contentView addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump(200);
#define CONSTRAINED(x, y, w, h, toX, toY)                                                                              \
    ASSERT_TRUE(NSEqualRects([clip constrainBoundsRect:NSMakeRect(x, y, w, h)], NSMakeRect(toX, toY, w, h)))
        CONSTRAINED(500, 500, 100, 100, 300, 300);
        CONSTRAINED(-10, -20, 100, 100, 0, 0);
        CONSTRAINED(10.25, 20.75, 100, 100, 10.25, 20.75);
        CONSTRAINED(350, 350, 200, 50, 200, 350);
        CONSTRAINED(20, 30, 500, 500, 0, 0);

        clip->highest = 25;
        clip->asked = 0;
        [document scrollPoint:NSMakePoint(10, 100)];
        ASSERT_TRUE(NSEqualPoints(clip.bounds.origin, NSMakePoint(10, 25)));
        ASSERT_TRUE(clip->asked > 0);
        [clip scrollToPoint:NSMakePoint(0, 100)];
        ASSERT_TRUE(NSEqualPoints(clip.bounds.origin, NSMakePoint(0, 100)));
        [clip setBoundsOrigin:NSMakePoint(0, 90)];
        ASSERT_TRUE(NSEqualPoints(clip.bounds.origin, NSMakePoint(0, 25)));
        [clip scrollToPoint:NSZeroPoint];
        [document scrollRectToVisible:NSMakeRect(0, 200, 10, 10)];
        ASSERT_TRUE(NSEqualPoints(clip.bounds.origin, NSMakePoint(0, 25)));

#ifndef __APPLE__
        /* the user: it stays where the limit is, and who watches it hears of nothing else */
        CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
        c->watched = scroll;
        [c observe:NSViewBoundsDidChangeNotification object:clip selector:@selector(boundsChanged:)];
        [clip scrollToPoint:NSMakePoint(0, 10)];
        ASSERT_EQ(c->bounds, 1);
        for (int i = 0; i < 3; i++) _crb_scroll_view_scroll_to([scroll _peer], NSMakePoint(0, flipped ? 60 + i : 230 - i));
        ASSERT_TRUE(NSEqualPoints(clip.bounds.origin, NSMakePoint(0, 25)));
        ASSERT_EQ(c->bounds, 2);
        ASSERT_DOUBLE_EQ(c->followed, 25, 0.01);
#endif
        [clip scrollToPoint:NSMakePoint(0, 100)];
        clip->asked = 0;
        scroll.frameSize = NSMakeSize(120, 120);
        pump(200);
        ASSERT_TRUE(clip->asked > 0);
        ASSERT_DOUBLE_EQ(clip.bounds.origin.y, 25, 0.01);
        [window close];
    }
}

/* A scroll view gives a point beside its document to the clip view, one on its border to itself (measured on macOS) */
static void test_point_beside_the_document_is_in_the_clip_view(void) {
    [NSApplication sharedApplication];
    for (int flipped = 0; flipped < 2; flipped++) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 200)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 10, 100, 100)];
        scroll.borderType = NSLineBorder;
        NSRect frame = NSMakeRect(0, 0, 30, 30);
        NSView *document = flipped ? [[CRNotifyFlipped alloc] initWithFrame:frame] : [[NSView alloc] initWithFrame:frame];
        scroll.documentView = document;
        NSView *root = window.contentView;
        [root addSubview:scroll];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        NSPoint low = NSMakePoint(20, 20), high = NSMakePoint(20, 100);
        ASSERT_TRUE([scroll hitTest:NSMakePoint(70, 60)] == scroll.contentView);
        ASSERT_TRUE([root hitTest:NSMakePoint(70, 60)] == scroll.contentView);
        ASSERT_TRUE([scroll hitTest:flipped ? high : low] == document);
        ASSERT_TRUE([scroll hitTest:flipped ? low : high] == scroll.contentView);
        ASSERT_TRUE([scroll hitTest:NSMakePoint(10.5, 60)] == scroll);
        ASSERT_TRUE([scroll hitTest:NSMakePoint(5, 60)] == nil);
        ASSERT_TRUE(scroll.contentView.nextResponder == scroll);
        scroll.documentView = nil;
        pump(50);
        ASSERT_TRUE([scroll hitTest:NSMakePoint(70, 60)] == scroll.contentView);
        [window close];
    }
}

#ifndef __APPLE__
/* --- Tracking areas --- */

@interface CRTrackedView : NSView {
@public
    NSMutableArray<NSString *> *log;
    NSString *name;
    BOOL makesItsAreas;
    int updates;
}
@end
@implementation CRTrackedView
- (void)mouseMoved:(NSEvent *)event { (void)event; [log addObject:[NSString stringWithFormat:@"%@ moved", name]]; }
- (void)mouseEntered:(NSEvent *)event {
    [log addObject:[NSString stringWithFormat:@"%@ in %@", name, event.trackingArea.userInfo[@"name"]]];
}
- (void)mouseExited:(NSEvent *)event {
    [log addObject:[NSString stringWithFormat:@"%@ out %@", name, event.trackingArea.userInfo[@"name"]]];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    updates++;
    if (!makesItsAreas) return;
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                                         owner:self userInfo:@{ @"name" : @"bounds" }]];
}
@end

static CRTrackedView *tracked_view(NSString *name, NSRect frame, NSView *superview, NSMutableArray *log) {
    CRTrackedView *view = [[CRTrackedView alloc] initWithFrame:frame];
    view->name = name;
    view->log = log;
    [superview addSubview:view];
    return view;
}

static NSTrackingArea *track(NSView *view, NSString *name, NSRect rect, NSTrackingAreaOptions options) {
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:rect options:options | NSTrackingActiveAlways
                                                          owner:view userInfo:@{ @"name" : name }];
    [view addTrackingArea:area];
    return area;
}

/* What the views were told of the pointer going to a point of the window, as the backends tell it */
static const char *told_at(NSWindow *window, NSMutableArray *log, double x, double y) {
    [log removeAllObjects];
    NSPoint point = NSMakePoint(x, y);
    _CRViewMouseMoved([window.contentView hitTest:point], point);
    return [[log componentsJoinedByString:@", "] UTF8String];
}

static NSWindow *tracking_window(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

static void test_tracking_areas_count_for_their_rect(void) {
    NSWindow *window = tracking_window();
    NSView *root = window.contentView;
    NSMutableArray *log = [NSMutableArray array];
    const NSTrackingAreaOptions both = NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved;
    CRTrackedView *a = tracked_view(@"a", NSMakeRect(0, 0, 200, 200), root, log);
    CRTrackedView *sub = tracked_view(@"sub", NSMakeRect(50, 50, 50, 50), a, log);
    tracked_view(@"plain", NSMakeRect(200, 200, 100, 100), root, log);
    NSTrackingArea *part = track(a, @"part", NSMakeRect(20, 20, 60, 60), both);
    track(a, @"beyond", NSMakeRect(150, 150, 100, 20), NSTrackingMouseEnteredAndExited);
    track(sub, @"all", NSZeroRect, both | NSTrackingInVisibleRect);
    [window makeKeyAndOrderFront:nil];
    pump(200);

    ASSERT_STR_EQ(told_at(window, log, 5, 5), "");
    ASSERT_STR_EQ(told_at(window, log, 25, 25), "a in part, a moved");
    ASSERT_STR_EQ(told_at(window, log, 30, 25), "a moved");
    /* the area of a view goes on under its subview */
    ASSERT_STR_EQ(told_at(window, log, 60, 60), "sub in all, sub moved, a moved");
    ASSERT_STR_EQ(told_at(window, log, 90, 60), "a out part, sub moved");
    ASSERT_STR_EQ(told_at(window, log, 10, 60), "sub out all");
    ASSERT_STR_EQ(told_at(window, log, 79, 30), "a in part, a moved");
    ASSERT_STR_EQ(told_at(window, log, 80, 30), "a out part");
    /* only as far as the view goes; without NSTrackingMouseMoved there is no mouseMoved: */
    ASSERT_STR_EQ(told_at(window, log, 190, 160), "a in beyond");
    ASSERT_STR_EQ(told_at(window, log, 230, 160), "a out beyond");
    /* a view without an area is told nothing */
    ASSERT_STR_EQ(told_at(window, log, 250, 250), "");

    /* hidden, and shown again */
    told_at(window, log, 60, 60);
    sub.hidden = YES;
    ASSERT_STR_EQ(told_at(window, log, 61, 60), "sub out all, a moved");
    sub.hidden = NO;
    pump(100);
    ASSERT_STR_EQ(told_at(window, log, 62, 60), "sub in all, sub moved, a moved");
    [a removeTrackingArea:part];
    ASSERT_STR_EQ(told_at(window, log, 63, 60), "sub moved");
    [log removeAllObjects];
    _CRWindowPointerLeft(window);
    ASSERT_STR_EQ([[log componentsJoinedByString:@", "] UTF8String], "sub out all");
    [window close];
}

/* What is scrolled away is not under the pointer */
static void test_tracking_areas_in_a_scroll_view(void) {
    NSWindow *window = tracking_window();
    NSMutableArray *log = [NSMutableArray array];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(200, 0, 100, 100)];
    scroll.hasVerticalScroller = YES;
    CRTrackedView *document = [[CRTrackedView alloc] initWithFrame:NSMakeRect(0, 0, 60, 400)];
    document->name = @"d";
    document->log = log;
    scroll.documentView = document;
    [window.contentView addSubview:scroll];
    track(document, @"low", NSMakeRect(0, 0, 100, 200), NSTrackingMouseEnteredAndExited);
    track(document, @"high", NSMakeRect(0, 200, 100, 200), NSTrackingMouseEnteredAndExited);
    track(document, @"shown", NSMakeRect(3, 3, 3, 3), NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect);
    [window makeKeyAndOrderFront:nil];
    pump(200);
    [document scrollPoint:NSZeroPoint];
    pump(100);
    ASSERT_STR_EQ(told_at(window, log, 250, 150), "");
    ASSERT_STR_EQ(told_at(window, log, 250, 50), "d in low, d in shown");
    [document scrollPoint:NSMakePoint(0, 300)];
    pump(100);
    ASSERT_STR_EQ(told_at(window, log, 250, 51), "d out low, d in high");
    ASSERT_STR_EQ(told_at(window, log, 250, 150), "d out high, d out shown");
    [window close];
}

/* A view which makes its areas in -updateTrackingAreas: asked again when it has changed, not with every motion */
static void test_tracking_areas_are_updated_with_the_view(void) {
    NSWindow *window = tracking_window();
    NSMutableArray *log = [NSMutableArray array];
    CRTrackedView *view = tracked_view(@"v", NSMakeRect(0, 0, 100, 100), window.contentView, log);
    view->makesItsAreas = YES;
    [window makeKeyAndOrderFront:nil];
    pump(200);
    ASSERT_STR_EQ(told_at(window, log, 150, 50), "");
    int updates = view->updates;
    ASSERT_TRUE(updates >= 1);
    ASSERT_STR_EQ(told_at(window, log, 50, 50), "v in bounds");
    ASSERT_EQ(view->updates, updates);
    ASSERT_STR_EQ(told_at(window, log, 250, 50), "v out bounds");
    view.frame = NSMakeRect(0, 0, 200, 100);
    pump(100);
    ASSERT_STR_EQ(told_at(window, log, 150, 50), "v in bounds");
    ASSERT_TRUE(view->updates > updates);
    /* the area is replaced under the pointer: no second mouseEntered:, and mouseExited: is not lost */
    [view updateTrackingAreas];
    ASSERT_STR_EQ(told_at(window, log, 151, 50), "");
    [view updateTrackingAreas];
    ASSERT_STR_EQ(told_at(window, log, 250, 50), "v out bounds");
    [view updateTrackingAreas];
    ASSERT_STR_EQ(told_at(window, log, 251, 50), "");
    [window close];
}

/* A window which is the key one when the test says so */
@interface CRKeyWindow : NSWindow {
@public
    BOOL key;
}
@end
@implementation CRKeyWindow
- (BOOL)isKeyWindow { return key; }
@end

static CRKeyWindow *key_window(void) {
    [NSApplication sharedApplication];
    CRKeyWindow *window = [[CRKeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                         styleMask:NSWindowStyleMaskTitled
                                                           backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window->key = YES;
    return window;
}

static void track_when(NSView *view, NSString *name, NSRect rect, NSTrackingAreaOptions options) {
    [view addTrackingArea:[[NSTrackingArea alloc] initWithRect:rect options:options owner:view
                                                      userInfo:@{ @"name" : name }]];
}

/* The NSTrackingActive... options: an area which does not count has no pointer in it */
static void test_tracking_areas_count_while_they_are_active(void) {
    CRKeyWindow *window = key_window();
    NSMutableArray *log = [NSMutableArray array];
    CRTrackedView *view = tracked_view(@"v", NSMakeRect(0, 0, 100, 100), window.contentView, log);
    track_when(view, @"always", view.bounds, NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways);
    track_when(view, @"app", view.bounds, NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp);
    track_when(view, @"key", view.bounds, NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow);
    track_when(view, @"first", view.bounds, NSTrackingMouseEnteredAndExited | NSTrackingActiveWhenFirstResponder);
    [window makeKeyAndOrderFront:nil];
    pump(200);
    [window makeFirstResponder:nil];

    _CRTrackingAppActive = 0;
    window->key = NO;
    ASSERT_STR_EQ(told_at(window, log, 150, 50), "");
    ASSERT_STR_EQ(told_at(window, log, 50, 50), "v in always");
    _CRTrackingAppActive = 1;
    ASSERT_STR_EQ(told_at(window, log, 51, 50), "v in app");
    window->key = YES;
    ASSERT_STR_EQ(told_at(window, log, 52, 50), "v in key");
    [window makeFirstResponder:view];
    ASSERT_STR_EQ(told_at(window, log, 53, 50), "v in first");
    _CRTrackingAppActive = 0;
    window->key = NO;
    ASSERT_STR_EQ(told_at(window, log, 54, 50), "v out app, v out key");
    ASSERT_STR_EQ(told_at(window, log, 150, 50), "v out always, v out first");
    _CRTrackingAppActive = -1;
    [window close];
}

/* A view which sets a cursor when it is asked for one, or leaves it to the next responder */
@interface CRCursorAreaView : NSView {
@public
    NSCursor *cursor, *rectCursor;
    int asked;
    NSEventType type;
}
@end
@implementation CRCursorAreaView
- (void)cursorUpdate:(NSEvent *)event {
    asked++;
    type = event.type;
    if (cursor) [cursor set];
    else [super cursorUpdate:event];
}
- (void)resetCursorRects {
    if (rectCursor) [self addCursorRect:self.bounds cursor:rectCursor];
}
@end

static CRCursorAreaView *cursor_view(NSRect frame, NSView *superview, NSCursor *cursor, NSTrackingAreaOptions when) {
    CRCursorAreaView *view = [[CRCursorAreaView alloc] initWithFrame:frame];
    view->cursor = cursor;
    [superview addSubview:view];
    if (when) track_when(view, @"cursor", NSZeroRect, NSTrackingCursorUpdate | NSTrackingInVisibleRect | when);
    return view;
}

/* The cursor of a point after the pointer went there ("-": none is asked for) */
static const char *cursor_at(NSWindow *window, double x, double y) {
    NSPoint point = NSMakePoint(x, y);
    NSUInteger serial = _CRCursorSetSerial;
    _CRViewMouseMoved([window.contentView hitTest:point], point);
    if (serial != _CRCursorSetSerial) return "set by the motion";
    NSCursor *cursor = [window _cursorRectCursorAtPoint:point];
    return cursor ? [cursor _cursorName] : "-";
}

static void test_tracking_areas_ask_for_the_cursor(void) {
    CRKeyWindow *window = key_window();
    NSView *root = window.contentView;
    _CRTrackingAppActive = 1;
    CRCursorAreaView *outer = cursor_view(NSMakeRect(0, 0, 200, 200), root, [NSCursor pointingHandCursor],
                                          NSTrackingActiveInKeyWindow);
    CRCursorAreaView *inner = cursor_view(NSMakeRect(20, 20, 40, 40), outer, [NSCursor crosshairCursor],
                                          NSTrackingActiveInActiveApp);
    CRCursorAreaView *silent = cursor_view(NSMakeRect(80, 20, 40, 40), outer, nil, NSTrackingActiveInActiveApp);
    CRCursorAreaView *rects = cursor_view(NSMakeRect(140, 20, 40, 40), outer, nil, NSTrackingActiveInActiveApp);
    rects->rectCursor = [NSCursor IBeamCursor];
    CRCursorAreaView *always = cursor_view(NSMakeRect(220, 20, 40, 40), root, [NSCursor crosshairCursor],
                                           NSTrackingActiveAlways);
    [window makeKeyAndOrderFront:nil];
    pump(200);

    ASSERT_STR_EQ(cursor_at(window, 300, 250), "-");
    ASSERT_EQ(outer->asked, 0);
    /* asked once, and the cursor stays while the pointer is in the area */
    ASSERT_STR_EQ(cursor_at(window, 10, 10), "pointer");
    ASSERT_EQ(outer->type, NSEventTypeCursorUpdate);
    ASSERT_STR_EQ(cursor_at(window, 11, 10), "pointer");
    ASSERT_EQ(outer->asked, 1);
    /* that of the inner view, and the outer one's again behind it */
    ASSERT_STR_EQ(cursor_at(window, 30, 30), "crosshair");
    ASSERT_STR_EQ(cursor_at(window, 10, 10), "pointer");
    ASSERT_EQ(inner->asked, 1);
    ASSERT_EQ(outer->asked, 1);
    /* a view which does not answer: the next responder is asked, a cursor rect decides by itself */
    ASSERT_STR_EQ(cursor_at(window, 90, 30), "pointer");
    ASSERT_EQ(silent->asked, 1);
    ASSERT_EQ(outer->asked, 2);
    ASSERT_STR_EQ(cursor_at(window, 150, 30), "text");
    ASSERT_EQ(rects->asked, 1);
    ASSERT_EQ(outer->asked, 2);
    /* gone, with the area; not supported with NSTrackingActiveAlways */
    ASSERT_STR_EQ(cursor_at(window, 300, 250), "-");
    ASSERT_STR_EQ(cursor_at(window, 230, 30), "-");
    ASSERT_EQ(always->asked, 0);
    /* an area which stops to count loses its cursor, and asks again later */
    ASSERT_STR_EQ(cursor_at(window, 10, 10), "pointer");
    window->key = NO;
    ASSERT_STR_EQ(cursor_at(window, 11, 10), "-");
    window->key = YES;
    ASSERT_STR_EQ(cursor_at(window, 12, 10), "pointer");
    [outer removeTrackingArea:outer.trackingAreas[0]];
    ASSERT_STR_EQ(cursor_at(window, 13, 10), "-");
    _CRTrackingAppActive = -1;
    [[NSCursor arrowCursor] set];
    [window close];
}

/* With a button down an area hears that the pointer leaves; that it comes only with NSTrackingEnabledDuringMouseDrag, else
   after the release */
static void test_tracking_areas_while_the_mouse_is_dragged(void) {
    NSWindow *window = tracking_window();
    NSView *root = window.contentView;
    NSMutableArray *log = [NSMutableArray array];
    CRTrackedView *from = tracked_view(@"from", NSMakeRect(0, 0, 100, 100), root, log);
    CRTrackedView *to = tracked_view(@"to", NSMakeRect(200, 0, 100, 100), root, log);
    track(from, @"all", from.bounds, NSTrackingMouseEnteredAndExited);
    track(to, @"later", to.bounds, NSTrackingMouseEnteredAndExited);
    track(to, @"at once", to.bounds, NSTrackingMouseEnteredAndExited | NSTrackingEnabledDuringMouseDrag);
    [window makeKeyAndOrderFront:nil];
    pump(200);
#define LOGGED [[log componentsJoinedByString:@", "] UTF8String]
    ASSERT_STR_EQ(told_at(window, log, 50, 50), "from in all");
    [log removeAllObjects];
    _CRViewMouseDown(from, 1, 1, 0, NSMakePoint(50, 50));
    _CRViewMouseDragged(from, 0, NSMakePoint(60, 50), 10, 0);
    ASSERT_STR_EQ(LOGGED, "");
    _CRViewMouseDragged(from, 0, NSMakePoint(150, 50), 90, 0);
    ASSERT_STR_EQ(LOGGED, "from out all");
    [log removeAllObjects];
    _CRViewMouseDragged(from, 0, NSMakePoint(250, 50), 100, 0);
    ASSERT_STR_EQ(LOGGED, "to in at once");
    [log removeAllObjects];
    _CRViewMouseUp(from, 1, 1, 0, NSMakePoint(250, 50));
    ASSERT_STR_EQ(LOGGED, "to in later");
#undef LOGGED
    ASSERT_STR_EQ(told_at(window, log, 251, 50), "");
    ASSERT_STR_EQ(told_at(window, log, 350, 50), "to out later, to out at once");
    [window close];
}

/* NSTrackingAssumeInside: the first event is that the pointer leaves, also when it was not there */
static void test_tracking_area_which_assumes_the_pointer_inside(void) {
    NSWindow *window = tracking_window();
    NSMutableArray *log = [NSMutableArray array];
    CRTrackedView *view = tracked_view(@"v", NSMakeRect(0, 0, 100, 100), window.contentView, log);
    [window makeKeyAndOrderFront:nil];
    pump(200);
    told_at(window, log, 150, 50);
    track(view, @"area", view.bounds, NSTrackingMouseEnteredAndExited | NSTrackingAssumeInside);
    ASSERT_STR_EQ(told_at(window, log, 151, 50), "");
    ASSERT_STR_EQ(told_at(window, log, 50, 50), "");
    ASSERT_STR_EQ(told_at(window, log, 150, 50), "v out area");
    ASSERT_STR_EQ(told_at(window, log, 50, 50), "v in area");
    [window close];
}
#endif

/* --- The size of a window --- */

@interface CRResizeDelegate : NSObject <NSWindowDelegate> {
@public
    NSMutableArray<NSString *> *log;
    NSSize content;
    BOOL grows;
}
@end
@implementation CRResizeDelegate
- (instancetype)init {
    self = [super init];
    log = [NSMutableArray array];
    return self;
}
- (void)windowDidResize:(NSNotification *)notification {
    NSWindow *window = notification.object;
    [log addObject:@"delegate"];
    content = window.contentView.frame.size;
    if (grows) {
        grows = NO;
        [window setContentSize:NSMakeSize(content.width + 20, content.height)];
    }
}
- (void)observed:(NSNotification *)notification { (void)notification; [log addObject:@"observer"]; }
@end

/* The delegate, then the observers, once for every change of the size, with the views in their places; not for a move
   and not for the size the window has */
static void test_window_tells_of_its_size(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    CRResizeDelegate *d = [[CRResizeDelegate alloc] init];
    window.delegate = d;
    [NSNotificationCenter.defaultCenter addObserver:d selector:@selector(observed:)
                                               name:NSWindowDidResizeNotification object:window];
#define TOLD [[d->log componentsJoinedByString:@", "] UTF8String]
    [window setContentSize:NSMakeSize(310, 210)]; /* not shown yet */
    ASSERT_STR_EQ(TOLD, "delegate, observer");
    [d->log removeAllObjects];
    [window makeKeyAndOrderFront:nil];
    pump_whole(300);
    ASSERT_STR_EQ(TOLD, "");

    [window setContentSize:NSMakeSize(420, 260)];
    pump(300);
    ASSERT_STR_EQ(TOLD, "delegate, observer");
    ASSERT_DOUBLE_EQ(d->content.width, 420.0, 0.5);
    ASSERT_DOUBLE_EQ(d->content.height, 260.0, 0.5);
    [d->log removeAllObjects];
    [window setContentSize:NSMakeSize(420, 260)];
    [window setFrameOrigin:NSMakePoint(120, 130)];
    pump_whole(300);
    ASSERT_STR_EQ(TOLD, "");

    NSRect frame = window.frame;
    frame.size.width = 380;
    [window setFrame:frame display:YES];
    pump(300);
    ASSERT_STR_EQ(TOLD, "delegate, observer");
    ASSERT_DOUBLE_EQ(d->content.width, 380.0, 0.5);

    /* the delegate changes the size again */
    [d->log removeAllObjects];
    d->grows = YES;
    [window setContentSize:NSMakeSize(400, 260)];
    pump(400);
    ASSERT_EQ((int)d->log.count, 4);
    ASSERT_DOUBLE_EQ(window.contentView.frame.size.width, 420.0, 0.5);

#if !defined(_WIN32) && !defined(__APPLE__)
    /* the user drags the edge */
    [d->log removeAllObjects];
#if CR_GTK == 3
    gtk_window_resize(GTK_WINDOW([window _gtkWindowWidget]), 450, 300);
#else
    gtk_window_set_default_size(GTK_WINDOW([window _gtkWindowWidget]), 450, 300);
#endif
    pump(300);
    ASSERT_STR_EQ(TOLD, "delegate, observer");
    ASSERT_DOUBLE_EQ(d->content.width, 450.0, 0.5);
#endif
#undef TOLD
    [NSNotificationCenter.defaultCenter removeObserver:d];
    window.delegate = nil;
    [window close];
}

/* A window which the user cannot resize takes the size of each page it shows, also of a shorter one, with its top in
   place, as a preferences window does. Run it with a window manager too (make test-wm): GTK 3 did not ask for the
   shorter size there. Without one (GTK 3) the window is given its old size back, as such a window manager would. */
static void test_fixed_window_shrinks_to_a_shorter_page(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 320, 300)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    [window makeKeyAndOrderFront:nil];
    pump(300);
    const CGFloat heights[] = { 500, 330, 331, 250, 510, 220 };
    CGFloat got[6], gotAgain = 220;
    for (int i = 0; i < 6; i++) {
        NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, heights[i])];
        NSRect old = window.frame, frame = [window frameRectForContentRect:page.frame];
        frame.origin.x = old.origin.x;
        frame.origin.y = NSMaxY(old) - frame.size.height;
        window.contentView = page;
        [window setFrame:frame display:YES animate:YES];
        pump(500);
        got[i] = window.contentView.frame.size.height;
    }
#if !defined(_WIN32) && CR_GTK == 3
    [window setContentSize:NSMakeSize(320, 400)];
    pump(500);
    [window setContentSize:NSMakeSize(320, 220)];
    pump(20);
    gdk_window_resize(gtk_widget_get_window([window _gtkWindowWidget]), 320, 400);
    pump(500);
    gotAgain = window.contentView.frame.size.height;
#endif
    [window close];
    for (int i = 0; i < 6; i++) ASSERT_DOUBLE_EQ(got[i], heights[i], 0.5);
    ASSERT_DOUBLE_EQ(gotAgain, 220, 0.5);
}

/* scrollRectToVisible: moves the least, and tells whether it did */
static void test_scroll_rect_to_visible(void) {
    CRScrollFixture f = make_fixture();
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    f.scroll.contentView.postsBoundsChangedNotifications = YES;
    [c observe:NSViewBoundsDidChangeNotification object:f.scroll.contentView selector:@selector(boundsChanged:)];
    CGFloat height = f.scroll.contentSize.height;

    ASSERT_FALSE([f.document scrollRectToVisible:NSMakeRect(0, 10, 50, 20)]); /* shows already */
    ASSERT_EQ(c->bounds, 0);
    ASSERT_TRUE([f.document scrollRectToVisible:NSMakeRect(0, 1000, 50, 20)]); /* below: its bottom edge at the bottom */
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 1020 - height, 0.5);
    ASSERT_EQ(c->bounds, 1);
    ASSERT_FALSE([f.document scrollRectToVisible:NSMakeRect(0, 1000, 50, 20)]);
    ASSERT_EQ(c->bounds, 1);
    ASSERT_TRUE([f.document scrollRectToVisible:NSMakeRect(0, 500, 50, 20)]); /* above: its top edge at the top */
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 500.0, 0.5);
    ASSERT_EQ(c->bounds, 2);
    NSRect visible = f.scroll.documentVisibleRect;
    /* a rect in a subview of the document is converted */
    NSView *inner = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 1500, 100, 100)];
    [f.document addSubview:inner];
    pump(100);
    ASSERT_TRUE([inner scrollRectToVisible:NSMakeRect(0, 0, 100, 10)]);
    ASSERT_TRUE(NSMaxY(f.scroll.documentVisibleRect) >= 1500.0 + 10 - 0.5);
    ASSERT_TRUE(f.scroll.documentVisibleRect.origin.y > visible.origin.y);
    /* what shows of a view */
    NSRect shown = f.document.visibleRect;
    ASSERT_DOUBLE_EQ(shown.origin.y, f.scroll.documentVisibleRect.origin.y, 0.5);
    ASSERT_DOUBLE_EQ(shown.size.height, height, 0.5);
    NSView *loose = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 30)];
    loose.clipsToBounds = YES; /* (one which does not clip shows without limits) */
    ASSERT_TRUE(NSEqualRects(loose.visibleRect, loose.bounds));
    ASSERT_FALSE([loose scrollRectToVisible:NSMakeRect(0, 0, 10, 10)]);
    [f.window close];
}

/* What shows of a view is cut to the views which clip and to the window, not to a view which does not clip, the default;
   the layer of a view clips when the view does (the numbers are those of macOS) */
static void test_visible_rect_and_clips_to_bounds(void) {
    [NSApplication sharedApplication];
#define VISIBLE(view, x, y, w, h) ASSERT_TRUE(NSEqualRects((view).visibleRect, NSMakeRect(x, y, w, h)))
    NSView *a = [[NSView alloc] initWithFrame:NSMakeRect(20, 20, 100, 100)];
    NSView *b = [[NSView alloc] initWithFrame:NSMakeRect(10, 10, 50, 50)];
    ASSERT_FALSE(a.clipsToBounds);
    ASSERT_FALSE([[NSScrollView alloc] initWithFrame:a.frame].clipsToBounds);
    ASSERT_FALSE([[NSTableView alloc] initWithFrame:a.frame].clipsToBounds);
    ASSERT_TRUE([[NSClipView alloc] initWithFrame:a.frame].clipsToBounds);
    ASSERT_TRUE([[NSTableRowView alloc] initWithFrame:a.frame].clipsToBounds);
    [a addSubview:b];
    ASSERT_TRUE(b.visibleRect.size.width > 1e300); /* no window, no limit */
    a.clipsToBounds = YES;
    VISIBLE(b, -10, -10, 100, 100);
    a.clipsToBounds = NO;

    /* (without a title bar: there is more than the content to show in on macOS) */
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:0
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    [window.contentView addSubview:a];
    [window orderFront:nil];
    pump(200);
    VISIBLE(window.contentView, 0, 0, 300, 200);
    VISIBLE(a, -20, -20, 300, 200);
    VISIBLE(b, -30, -30, 300, 200);
    a.hidden = YES;
    VISIBLE(b, 0, 0, 0, 0);
    a.hidden = NO;
    a.clipsToBounds = YES;
    VISIBLE(a, 0, 0, 100, 100);
    VISIBLE(b, -10, -10, 100, 100);
    b.clipsToBounds = YES;
    VISIBLE(b, 0, 0, 50, 50);
    b.frame = NSMakeRect(200, 200, 50, 50);
    pump(50);
    VISIBLE(b, 0, 0, 0, 0);
    b.clipsToBounds = NO;
    VISIBLE(b, -200, -200, 100, 100);

    /* the document of a scroll view, larger and smaller than what shows, and a view in it */
    for (int small = 0; small < 2; small++) {
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(150, 50, 100, 100)];
        CGFloat side = small ? 30 : 400;
        NSView *document = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, side, side)];
        NSView *inside = [[NSView alloc] initWithFrame:NSMakeRect(20, 20, 10, 10)];
        [document addSubview:inside];
        scroll.documentView = document;
        [window.contentView addSubview:scroll];
        pump(200);
        VISIBLE(scroll.contentView, 0, 0, 100, 100);
        VISIBLE(document, 0, 0, 100, 100);
        VISIBLE(inside, -20, -70, 100, 100);
        [document scrollPoint:NSMakePoint(200, 200)];
        if (!small) {
            VISIBLE(document, 200, 200, 100, 100);
            VISIBLE(inside, 180, -270, 100, 100);
        }
        document.clipsToBounds = YES;
        if (small) VISIBLE(document, 0, 0, 30, 30);
        [scroll removeFromSuperview];
    }
    [window close];

    NSView *c = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    c.clipsToBounds = YES;
    c.wantsLayer = YES;
    ASSERT_TRUE(c.layer.masksToBounds);
    c.clipsToBounds = NO;
    ASSERT_FALSE(c.layer.masksToBounds);
    c.layer.masksToBounds = YES;
    ASSERT_TRUE(c.clipsToBounds);
    c.layer = [CALayer layer];
    ASSERT_TRUE(c.layer.masksToBounds);
    c.layer = nil;
    ASSERT_TRUE(c.clipsToBounds);
}

/* As in AppKit a scroll view without a vertical scroller scrolls all the same: it is as high as its constraints say, not
   as its document, and the window does not grow with it. (On GTK the user's wheel too: it goes by the same setting.) */
static void test_scroll_view_without_a_vertical_scroller_scrolls(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 300) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *content = window.contentView;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = NO;
    scroll.hasHorizontalScroller = NO;
    NSView *document = [[CRNotifyFlipped alloc] initWithFrame:NSMakeRect(0, 0, 280, 1000)];
    scroll.documentView = document;
    [content addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:content.topAnchor],
        [scroll.heightAnchor constraintEqualToConstant:100],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump(200);
    NSSize windowSize = content.frame.size, size = scroll.frame.size, shown = scroll.documentVisibleRect.size;
    CGFloat documentHeight = document.frame.size.height;
    [document scrollPoint:NSMakePoint(0, 120)];
    CGFloat scrolled = scroll.documentVisibleRect.origin.y;
    [document scrollRectToVisible:NSMakeRect(0, 990, 10, 10)];
    CGFloat atEnd = scroll.documentVisibleRect.origin.y;
    CGFloat wheeled = 1000;
#if !defined(_WIN32) && !defined(__APPLE__) && CR_GTK == 3
    [document scrollPoint:NSZeroPoint];
    _cr_gtk_test_scroll([document _gtkWidget], 50, 40, 0.0, 3.0);
    pump(100);
    wheeled = scroll.documentVisibleRect.origin.y;
#endif
    printf("    window %g x %g, scroll view %g x %g, shows %g x %g, document %g high, scrolled to %g, end %g, wheel %g\n",
           windowSize.width, windowSize.height, size.width, size.height, shown.width, shown.height, documentHeight, scrolled,
           atEnd, wheeled);
    [window close];
    ASSERT_DOUBLE_EQ(windowSize.height, 300, 0.5);
    ASSERT_DOUBLE_EQ(size.height, 100, 0.5);
    ASSERT_DOUBLE_EQ(shown.height, 100, 0.5);
    ASSERT_DOUBLE_EQ(documentHeight, 1000, 0.5);
    ASSERT_DOUBLE_EQ(scrolled, 120, 0.5);
    ASSERT_DOUBLE_EQ(atEnd, 900, 0.5);
    ASSERT_TRUE(wheeled > 0);
}

@interface CRNotifyRows : NSObject <NSTableViewDataSource>
@end
@implementation CRNotifyRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return 50;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView;
    (void)column;
    return [NSString stringWithFormat:@"row %ld", (long)row];
}
@end

/* As in AppKit a new scroll view has no scrollers, the one of a scrollable text view has the vertical one. Without them a
   document which constraints tie to the clip view, and a table, scroll up and down all the same, and do not make the
   scroll view larger. */
static void test_new_scroll_view_has_no_scrollers(void) {
    [NSApplication sharedApplication];
    NSScrollView *made = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    ASSERT_FALSE(made.hasVerticalScroller);
    ASSERT_FALSE(made.hasHorizontalScroller);
    ASSERT_FALSE([NSScrollView new].hasVerticalScroller);
    ASSERT_TRUE([NSTextView scrollableTextView].hasVerticalScroller);
    ASSERT_FALSE([NSTextView scrollableTextView].hasHorizontalScroller);

    CRNotifyRows *rows = [[CRNotifyRows alloc] init];
    for (int k = 0; k < 2; k++) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 300)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *content = window.contentView;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
        scroll.translatesAutoresizingMaskIntoConstraints = NO;
        NSView *document;
        if (k == 0) {
            document = [[CRNotifyFlipped alloc] initWithFrame:NSZeroRect];
            document.translatesAutoresizingMaskIntoConstraints = NO;
            scroll.documentView = document;
            [NSLayoutConstraint activateConstraints:@[
                [document.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
                [document.trailingAnchor constraintEqualToAnchor:scroll.contentView.trailingAnchor],
                [document.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
                [document.heightAnchor constraintGreaterThanOrEqualToAnchor:scroll.contentView.heightAnchor],
                [document.heightAnchor constraintGreaterThanOrEqualToConstant:1000],
            ]];
        } else {
            NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
            column.width = 80;
            [table addTableColumn:column];
            table.headerView = nil;
            table.rowHeight = 20;
            table.intercellSpacing = NSMakeSize(0, 0);
            table.dataSource = rows;
            document = table;
            scroll.documentView = document;
        }
        [content addSubview:scroll];
        [NSLayoutConstraint activateConstraints:@[
            [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
            [scroll.topAnchor constraintEqualToAnchor:content.topAnchor],
            [scroll.heightAnchor constraintEqualToConstant:100],
        ]];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        ASSERT_DOUBLE_EQ(content.frame.size.height, 300, 0.5);
        ASSERT_DOUBLE_EQ(scroll.contentSize.height, 100, 0.5);
        ASSERT_TRUE(document.frame.size.height >= 999.5); /* (a table has margins above and below its rows) */
        [document scrollPoint:NSMakePoint(0, 120)];
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 120, 0.5);
        [window close];
    }
}

/* As in AppKit a scroll view without a horizontal scroller scrolls sideways all the same, by the program and by the user:
   a document with a frame, one with constraints of its own, and a table with columns which cannot get narrower. One
   which constraints tie to the clip view stays as wide as that. */
static void test_scroll_view_without_a_horizontal_scroller_scrolls(void) {
    [NSApplication sharedApplication];
    CRNotifyRows *rows = [[CRNotifyRows alloc] init];
    for (int k = 0; k < 4; k++) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 300)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *content = window.contentView;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
        scroll.translatesAutoresizingMaskIntoConstraints = NO;
        scroll.hasVerticalScroller = YES;
        scroll.hasHorizontalScroller = NO;
        NSView *document;
        if (k == 2) {
            NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
            for (NSString *name in @[ @"a", @"b" ]) {
                NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
                column.width = 400;
                [table addTableColumn:column];
            }
            table.headerView = nil;
            table.dataSource = rows;
            document = table;
        } else {
            document = [[CRNotifyFlipped alloc] initWithFrame:k == 0 ? NSMakeRect(0, 0, 800, 1000) : NSZeroRect];
        }
        scroll.documentView = document;
        if (k == 1 || k == 3) {
            document.translatesAutoresizingMaskIntoConstraints = NO;
            [document.heightAnchor constraintEqualToConstant:1000].active = YES;
        }
        if (k == 1) [document.widthAnchor constraintEqualToConstant:800].active = YES;
        if (k == 3) {
            [document.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor].active = YES;
            [document.trailingAnchor constraintEqualToAnchor:scroll.contentView.trailingAnchor].active = YES;
        }
        [content addSubview:scroll];
        [NSLayoutConstraint activateConstraints:@[
            [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [scroll.widthAnchor constraintEqualToConstant:200],
            [scroll.topAnchor constraintEqualToAnchor:content.topAnchor],
            [scroll.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        ]];
        [window makeKeyAndOrderFront:nil];
        pump(200);
        NSSize windowSize = content.frame.size, size = scroll.frame.size, shown = scroll.contentSize;
        CGFloat width = document.frame.size.width;
        [document scrollPoint:NSMakePoint(120, 0)];
        CGFloat scrolled = scroll.documentVisibleRect.origin.x;
        [document scrollRectToVisible:NSMakeRect(790, 0, 10, 10)];
        CGFloat atEnd = scroll.documentVisibleRect.origin.x;
        CGFloat wheeled = 1000;
#if !defined(_WIN32) && !defined(__APPLE__) && CR_GTK == 3
        [document scrollPoint:NSZeroPoint];
        _cr_gtk_test_scroll([document _gtkWidget], 50, 40, 3.0, 0.0);
        pump(100);
        wheeled = scroll.documentVisibleRect.origin.x;
#endif
        printf("    %d: window %g, scroll view %g, shows %g, document %g wide, scrolled to %g, end %g, wheel %g\n", k,
               windowSize.width, size.width, shown.width, width, scrolled, atEnd, wheeled);
        [window close];
        ASSERT_DOUBLE_EQ(windowSize.width, 300, 0.5);
        ASSERT_DOUBLE_EQ(size.width, 200, 0.5);
        if (k == 3) {
            ASSERT_DOUBLE_EQ(width, shown.width, 0.5);
            ASSERT_DOUBLE_EQ(scrolled, 0, 0.5);
            continue;
        }
        ASSERT_TRUE(width >= 799.5);
        ASSERT_DOUBLE_EQ(scrolled, 120, 0.5);
        ASSERT_TRUE(atEnd >= 800 - shown.width - 0.5);
        ASSERT_TRUE(wheeled > 0);
    }
}

/* A header which follows the scroll hears of every position, in the order it was scrolled to */
static void test_header_follows_the_scroll(void) {
    CRScrollFixture f = make_fixture();
    f.scroll.contentView.postsBoundsChangedNotifications = YES;
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    c->watched = f.scroll;
    [c observe:NSViewBoundsDidChangeNotification object:f.scroll.contentView selector:@selector(boundsChanged:)];
    for (int i = 1; i <= 5; i++) {
        [f.document scrollPoint:NSMakePoint(0, i * 100)];
        ASSERT_EQ(c->bounds, i);
        ASSERT_DOUBLE_EQ(c->followed, i * 100.0, 0.5); /* the position is the new one when it is told */
    }
    [f.window close];
}

/* A view hears of its frame: set by the program, by an autoresizing mask, by Auto Layout and by the window's size */
static void test_frame_change_notifications(void) {
    [NSApplication sharedApplication];
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    NSView *child = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    child.autoresizingMask = NSViewWidthSizable;
    [parent addSubview:child];
    [c observe:NSViewFrameDidChangeNotification object:child selector:@selector(frameChanged:)];
    ASSERT_TRUE(child.postsFrameChangedNotifications);
    child.frame = NSMakeRect(0, 0, 90, 100);
    ASSERT_EQ(c->frames, 1);
    child.frame = child.frame;
    ASSERT_EQ(c->frames, 1);
    parent.frameSize = NSMakeSize(200, 100); /* the autoresizing mask */
    ASSERT_EQ(c->frames, 2);
    child.postsFrameChangedNotifications = NO;
    child.frameSize = NSMakeSize(10, 10);
    ASSERT_EQ(c->frames, 2);

    /* Auto Layout and the window: an image view filling the content view */
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSImageView *image = [[NSImageView alloc] initWithFrame:NSZeroRect];
    image.translatesAutoresizingMaskIntoConstraints = NO;
    CRNotifyCounter *d = [[CRNotifyCounter alloc] init];
    [d observe:NSViewFrameDidChangeNotification object:image selector:@selector(frameChanged:)];
    [window.contentView addSubview:image];
    [image.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor].active = YES;
    [image.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor].active = YES;
    [image.topAnchor constraintEqualToAnchor:window.contentView.topAnchor].active = YES;
    [image.bottomAnchor constraintEqualToAnchor:window.contentView.bottomAnchor].active = YES;
    [window makeKeyAndOrderFront:nil];
    pump(200);
    ASSERT_DOUBLE_EQ(image.frame.size.width, 300.0, 1.0);
    ASSERT_TRUE(d->frames >= 1);
    int before = d->frames;
    [window setContentSize:NSMakeSize(420, 260)];
    pump(300);
    ASSERT_DOUBLE_EQ(image.frame.size.width, 420.0, 1.0);
    ASSERT_DOUBLE_EQ(image.frame.size.height, 260.0, 1.0);
    ASSERT_TRUE(d->frames > before);
    [window close];
}

/* The scroll view itself, when its window gets another size (the header of a list and its pinned title are placed by
   what the scroll view's frame and the clip view's size say) */
static void test_scroll_view_frame_follows_the_window(void) {
    CRScrollFixture f = make_fixture();
    f.scroll.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *content = f.window.contentView;
    [f.scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor].active = YES;
    [f.scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor].active = YES;
    [f.scroll.topAnchor constraintEqualToAnchor:content.topAnchor].active = YES;
    [f.scroll.bottomAnchor constraintEqualToAnchor:content.bottomAnchor].active = YES;
    pump(200);
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    f.scroll.postsFrameChangedNotifications = YES;
    [c observe:NSViewFrameDidChangeNotification object:f.scroll selector:@selector(frameChanged:)];
    [f.window setContentSize:NSMakeSize(360, 320)];
    pump(300);
    ASSERT_DOUBLE_EQ(f.scroll.frame.size.height, 320.0, 1.0);
    ASSERT_TRUE(c->frames >= 1);
    ASSERT_TRUE(f.scroll.contentSize.height > 250);
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.size.height, f.scroll.contentSize.height, 0.5);
    [f.window close];
}

/* A list view of a program's own: the document is pinned to the clip view's leading and top edges, at least
   as wide and as high as the clip view and as high as its rows need, with a title which stays at the top while the
   rows scroll under it (placed at every scroll notification), under a header of its own. Home and End scroll to the
   first and last row. */
@interface CRPinHolder : NSObject {
@public
    NSScrollView *scroll;
    NSView *pinned;
    int placed;
}
@end
@implementation CRPinHolder
- (void)scrolled:(NSNotification *)n {
    (void)n;
    NSRect visible = scroll.documentVisibleRect;
    pinned.frame = NSMakeRect(0, visible.origin.y, NSWidth(scroll.documentView.frame), 20);
    placed++;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
@end

static void test_pinned_title_and_end_in_a_list_like_view(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 240)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSView *list = [[NSView alloc] initWithFrame:NSZeroRect];
    list.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *header = [[NSView alloc] initWithFrame:NSZeroRect];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    NSScrollView *sv = [NSScrollView new];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [list addSubview:header];
    [list addSubview:sv];
    [window.contentView addSubview:list];
    NSView *content = window.contentView;
    [list.leadingAnchor constraintEqualToAnchor:content.leadingAnchor].active = YES;
    [list.trailingAnchor constraintEqualToAnchor:content.trailingAnchor].active = YES;
    [list.topAnchor constraintEqualToAnchor:content.topAnchor].active = YES;
    [list.bottomAnchor constraintEqualToAnchor:content.bottomAnchor].active = YES;
    [header.leadingAnchor constraintEqualToAnchor:list.leadingAnchor].active = YES;
    [header.trailingAnchor constraintEqualToAnchor:list.trailingAnchor].active = YES;
    [header.topAnchor constraintEqualToAnchor:list.topAnchor].active = YES;
    [header.heightAnchor constraintEqualToConstant:24].active = YES;
    [sv.leadingAnchor constraintEqualToAnchor:list.leadingAnchor].active = YES;
    [sv.trailingAnchor constraintEqualToAnchor:list.trailingAnchor].active = YES;
    [sv.topAnchor constraintEqualToAnchor:header.bottomAnchor].active = YES;
    [sv.bottomAnchor constraintEqualToAnchor:list.bottomAnchor].active = YES;

    NSView *rows = [[CRNotifyFlipped alloc] initWithFrame:NSZeroRect];
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    sv.documentView = rows;
    [rows.leadingAnchor constraintEqualToAnchor:sv.contentView.leadingAnchor].active = YES;
    [rows.topAnchor constraintEqualToAnchor:sv.contentView.topAnchor].active = YES;
    [rows.widthAnchor constraintGreaterThanOrEqualToAnchor:sv.contentView.widthAnchor].active = YES;
    [rows.heightAnchor constraintGreaterThanOrEqualToAnchor:sv.contentView.heightAnchor].active = YES;
    NSLayoutConstraint *rowsHeight = [rows.heightAnchor constraintGreaterThanOrEqualToConstant:50];
    rowsHeight.priority = NSLayoutPriorityDefaultHigh;
    rowsHeight.active = YES;
    sv.hasVerticalScroller = YES;
    sv.hasHorizontalScroller = YES;
    sv.autohidesScrollers = YES;
    NSView *pinned = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    [rows addSubview:pinned];

    CRPinHolder *holder = [[CRPinHolder alloc] init];
    holder->scroll = sv;
    holder->pinned = pinned;
    sv.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:holder selector:@selector(scrolled:)
                                               name:NSViewBoundsDidChangeNotification object:sv.contentView];
    [window makeKeyAndOrderFront:nil];
    pump(200);

    /* few rows: the document is as large as what shows and there is nothing to scroll */
    ASSERT_DOUBLE_EQ(rows.frame.size.height, sv.contentSize.height, 1.0);
    ASSERT_DOUBLE_EQ(rows.frame.size.width, sv.contentSize.width, 1.0);
    [rows scrollPoint:NSMakePoint(0, 100)];
    ASSERT_DOUBLE_EQ(sv.documentVisibleRect.origin.y, 0.0, 0.5);

    /* the rows are loaded: the document grows, the clip view's size stays */
    rowsHeight.constant = 3000;
    pump(200);
    ASSERT_DOUBLE_EQ(rows.frame.size.height, 3000.0, 1.0);
    ASSERT_DOUBLE_EQ(sv.documentVisibleRect.size.height, sv.contentSize.height, 0.5);

    /* End, as the list's key handler does it */
    [rows scrollPoint:NSMakePoint(0, rows.frame.size.height - sv.contentSize.height)];
    ASSERT_DOUBLE_EQ(NSMaxY(sv.documentVisibleRect), 3000.0, 1.0);
    ASSERT_TRUE(holder->placed >= 1);
    ASSERT_DOUBLE_EQ(pinned.frame.origin.y, sv.documentVisibleRect.origin.y, 0.5);

    /* Home */
    int placed = holder->placed;
    [rows scrollPoint:NSMakePoint(0, 0)];
    ASSERT_DOUBLE_EQ(sv.documentVisibleRect.origin.y, 0.0, 0.5);
    ASSERT_TRUE(holder->placed > placed);
    ASSERT_DOUBLE_EQ(pinned.frame.origin.y, 0.0, 0.5);
    [rows scrollPoint:NSMakePoint(0, 1234)];
    ASSERT_DOUBLE_EQ(pinned.frame.origin.y, 1234.0, 0.5);

    /* the window grows: the scroll view shows more of the rows, the position is kept */
    [window setContentSize:NSMakeSize(420, 400)];
    pump(300);
    ASSERT_DOUBLE_EQ(sv.documentVisibleRect.size.height, sv.contentSize.height, 0.5);
    ASSERT_TRUE(sv.contentSize.height > 340);
    ASSERT_DOUBLE_EQ(rows.frame.size.width, sv.contentSize.width, 1.0);
    ASSERT_DOUBLE_EQ(header.frame.size.width, 420.0, 1.0);
    [window close];
}

#ifndef __APPLE__
/* A window as a player has it: a list with a header, or a plain document, beside a second list, with a row of controls
   above and a status line below */
@interface CRScrollRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic) NSInteger count;
@end
@implementation CRScrollRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return self.count; }
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTextField *field = [tableView makeViewWithIdentifier:column.identifier owner:self];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = column.identifier;
    }
    field.stringValue = [NSString stringWithFormat:@"%@ %d", column.identifier, (int)row];
    return field;
}
@end

typedef struct {
    NSWindow *window;
    NSScrollView *scroll;
    NSLayoutConstraint *height; /* of the plain document */
    CRScrollRows *rows;
} CRListWindow;

static NSScrollView *make_list(CRScrollRows *rows, BOOL header) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    if (!header) table.headerView = nil;
    for (int i = 0; i < 4; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"Column %d", i]];
        column.width = 80;
        [table addTableColumn:column];
    }
    table.dataSource = rows;
    table.delegate = rows;
    scroll.documentView = table;
    return scroll;
}

static CRListWindow make_list_window(BOOL table) {
    [NSApplication sharedApplication];
    CRListWindow f;
    CRScrollRows *rows = [[CRScrollRows alloc] init];
    rows.count = 1000;
    f.rows = rows;
    f.height = nil;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 640, 400)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered defer:NO];
    f.window.releasedWhenClosed = NO;
    NSView *content = f.window.contentView;
    NSStackView *bar = [NSStackView stackViewWithViews:@[
        [NSButton buttonWithTitle:@"Play" target:nil action:nil], [NSButton buttonWithTitle:@"Stop" target:nil action:nil],
        [NSTextField labelWithString:@"A title"], [NSSlider sliderWithValue:0.5 minValue:0 maxValue:1 target:nil action:nil]
    ]];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *status = [NSTextField labelWithString:@"1000 tracks"];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    NSScrollView *side = make_list(rows, NO);
    if (table) {
        f.scroll = make_list(rows, YES);
    } else {
        f.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        f.scroll.translatesAutoresizingMaskIntoConstraints = NO;
        f.scroll.hasVerticalScroller = YES;
        NSView *document = [[CRNotifyFlipped alloc] initWithFrame:NSZeroRect];
        document.translatesAutoresizingMaskIntoConstraints = NO;
        f.scroll.documentView = document;
        [document.leadingAnchor constraintEqualToAnchor:f.scroll.contentView.leadingAnchor].active = YES;
        [document.topAnchor constraintEqualToAnchor:f.scroll.contentView.topAnchor].active = YES;
        [document.widthAnchor constraintEqualToAnchor:f.scroll.contentView.widthAnchor].active = YES;
        f.height = [document.heightAnchor constraintEqualToConstant:20000];
        f.height.active = YES;
    }
    for (NSView *view in @[ bar, side, f.scroll, status ]) [content addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:content.topAnchor constant:4],
        [bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:4],
        [bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-4],
        [side.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:4],
        [side.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [side.widthAnchor constraintEqualToConstant:160],
        [side.bottomAnchor constraintEqualToAnchor:status.topAnchor constant:-4],
        [f.scroll.topAnchor constraintEqualToAnchor:side.topAnchor],
        [f.scroll.leadingAnchor constraintEqualToAnchor:side.trailingAnchor constant:4],
        [f.scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [f.scroll.bottomAnchor constraintEqualToAnchor:side.bottomAnchor],
        [status.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:4],
        [status.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-4],
        [status.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-4],
    ]];
    [f.window makeKeyAndOrderFront:nil];
    pump(500);
    return f;
}

/* How many layouts were solved for a scroll to y, -1 if it does not get there */
static int solves_of_scroll(CRListWindow f, CGFloat y) {
    unsigned long before = _CRViewLayoutSolveCount();
    [f.scroll.documentView scrollPoint:NSMakePoint(0, y)];
    pump(100);
    if (fabs(f.scroll.documentVisibleRect.origin.y - y) > 0.5) return -1;
    return (int)(_CRViewLayoutSolveCount() - before);
}

/* A scroll step changes the size of nothing, so nothing in the window is laid out again */
static void test_scroll_step_solves_no_layout(void) {
    CRListWindow f = make_list_window(NO);
    for (int step = 1; step <= 5; step++) ASSERT_EQ(solves_of_scroll(f, step * 40), 0);
    [f.window close];
}

/* A table lays out its own rows, once; only a step which brings other rows may ask for more */
static void test_scroll_step_of_a_table_lays_out_only_its_rows(void) {
    CRListWindow f = make_list_window(YES);
    ASSERT_TRUE(solves_of_scroll(f, 400) >= 0);
    int more = 0; /* the steps with more than one */
    for (int step = 1; step <= 8; step++) {
        int solves = solves_of_scroll(f, 400 + step);
        ASSERT_TRUE(solves >= 0);
        if (solves > 1) more++;
    }
    ASSERT_TRUE(more <= 2); /* (a row may come at the top or at the bottom) */
    [f.window close];
}

/* What really changes a size is laid out after a scroll as before it */
static void test_layout_follows_after_scroll_steps(void) {
    CRListWindow f = make_list_window(NO);
    ASSERT_TRUE(solves_of_scroll(f, 40) >= 0);
    ASSERT_TRUE(solves_of_scroll(f, 80) >= 0);
    f.height.constant = 30000;
    pump(200);
    ASSERT_DOUBLE_EQ(f.scroll.documentView.frame.size.height, 30000.0, 0.5);
    ASSERT_TRUE(solves_of_scroll(f, 25000) >= 0);
    /* lower than what shows: there is nothing to scroll, then there is again */
    f.height.constant = 50;
    pump(200);
    ASSERT_DOUBLE_EQ(f.scroll.documentView.frame.size.height, 50.0, 0.5);
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 0.0, 0.5);
    f.height.constant = 5000;
    pump(200);
    ASSERT_TRUE(solves_of_scroll(f, 1000) >= 0);
    ASSERT_TRUE(solves_of_scroll(f, 1040) >= 0);
    NSSize before = f.scroll.frame.size;
    [f.window setContentSize:NSMakeSize(740, 460)];
    pump(300);
    ASSERT_DOUBLE_EQ(f.scroll.frame.size.width, before.width + 100.0, 0.5);
    ASSERT_DOUBLE_EQ(f.scroll.frame.size.height, before.height + 60.0, 0.5);
    ASSERT_DOUBLE_EQ(f.scroll.documentView.frame.size.width, f.scroll.contentSize.width, 0.5);
    [f.window close];

    f = make_list_window(YES);
    NSTableView *table = f.scroll.documentView;
    ASSERT_TRUE(solves_of_scroll(f, 40) >= 0);
    ASSERT_TRUE(solves_of_scroll(f, 42) >= 0);
    CGFloat height = table.frame.size.height;
    f.rows.count = 2000;
    [table reloadData];
    pump(300);
    ASSERT_DOUBLE_EQ(table.frame.size.height, height * 2, 100.0);
    ASSERT_TRUE(solves_of_scroll(f, height + 200) >= 0);
    f.rows.count = 1000;
    [table reloadData];
    pump(300);
    ASSERT_DOUBLE_EQ(table.frame.size.height, height, 0.5);
    table.rowHeight += 10;
    pump(300);
    ASSERT_DOUBLE_EQ(table.frame.size.height, height + 10000.0, 0.5);
    [f.window setContentSize:NSMakeSize(740, 460)];
    pump(300);
    ASSERT_TRUE(table.frame.size.width >= f.scroll.contentSize.width);
    [f.window close];
}
#endif

#if !defined(_WIN32) && !defined(__APPLE__)
#if CR_GTK == 3
/* The slider goes with the content, also where the scroll bar does not lay itself out */
static void test_slider_of_the_scroll_bar_follows_the_scroll(void) {
    CRListWindow f = make_list_window(NO);
    GtkRange *bar = GTK_RANGE(gtk_scrolled_window_get_vscrollbar(GTK_SCROLLED_WINDOW([f.scroll _gtkWidget])));
    int start = 0, end = 0, start2 = 0, end2 = 0, start3 = 0, end3 = 0;
    gtk_range_get_slider_range(bar, &start, &end);
    ASSERT_TRUE(solves_of_scroll(f, 10000) >= 0);
    gtk_range_get_slider_range(bar, &start2, &end2);
    ASSERT_TRUE(solves_of_scroll(f, 0) >= 0);
    gtk_range_get_slider_range(bar, &start3, &end3);
    ASSERT_TRUE(start2 > start + 50);
    ASSERT_EQ(end2 - start2, end - start);
    ASSERT_EQ(start3, start);
    ASSERT_EQ(end3, end);
    [f.window close];
}
#endif

/* The user scrolls: here by the adjustments of the scrolled window, which the wheel, the scroll bar, kinetic scrolling
   and the keys of a scrolled window all change */
static void user_scroll_to(NSScrollView *scroll, double y) {
    GtkAdjustment *adjustment = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW([scroll _gtkWidget]));
    gtk_adjustment_set_value(adjustment, y);
}

static void test_user_scroll_posts_bounds_and_live_scroll_notifications(void) {
    CRScrollFixture f = make_fixture();
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    f.scroll.contentView.postsBoundsChangedNotifications = YES;
    [c observe:NSViewBoundsDidChangeNotification object:f.scroll.contentView selector:@selector(boundsChanged:)];
    [c observe:NSScrollViewWillStartLiveScrollNotification object:f.scroll selector:@selector(willStart:)];
    [c observe:NSScrollViewDidLiveScrollNotification object:f.scroll selector:@selector(live:)];
    [c observe:NSScrollViewDidEndLiveScrollNotification object:f.scroll selector:@selector(ended:)];

    user_scroll_to(f.scroll, 300);
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 300.0, 0.5);
    user_scroll_to(f.scroll, 350);
    user_scroll_to(f.scroll, 420);
    ASSERT_EQ(c->bounds, 3);
    ASSERT_EQ(c->willStart, 1);
    ASSERT_EQ(c->live, 3);
    ASSERT_EQ(c->didEnd, 0); /* still scrolling */
    ASSERT_TRUE([c->order[0] isEqualToString:@"bounds"] || [c->order[0] isEqualToString:@"will"]);
    pump(500);
    ASSERT_EQ(c->didEnd, 1);
    ASSERT_EQ(c->willStart, 1);
    ASSERT_TRUE([c->order.lastObject isEqualToString:@"end"]);

    /* a second scroll is a second live scroll */
    user_scroll_to(f.scroll, 100);
    ASSERT_EQ(c->willStart, 2);
    pump(500);
    ASSERT_EQ(c->didEnd, 2);

    /* the program's own scrolling in the middle of nothing is not one */
    int bounds = c->bounds;
    [f.document scrollPoint:NSMakePoint(0, 900)];
    ASSERT_EQ(c->bounds, bounds + 1);
    pump_whole(400);
    ASSERT_EQ(c->willStart, 2);
    ASSERT_EQ(c->didEnd, 2);
    [f.window close];
}

/* A smooth scroll stops between two pixels: a view which the program puts at the top of what shows (a pinned title)
   is at the top of what the scroll view shows, not a pixel lower with the document showing above it */
static void test_view_at_the_top_of_what_shows_after_a_smooth_scroll(void) {
    CRScrollFixture f = make_fixture();
    NSView *pinned = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 280, 20)];
    [f.document addSubview:pinned];
    GtkWidget *viewport = gtk_widget_get_parent([f.document _gtkWidget]);
    ASSERT_TRUE(viewport != NULL);
    double values[3] = { 300.6, 512.5, 77.9 };
    for (int i = 0; i < 3; i++) {
        user_scroll_to(f.scroll, values[i]);
        pump(50);
        NSRect shown = f.scroll.documentVisibleRect;
        /* the top of what shows is where the content is: at whole pixels */
        ASSERT_DOUBLE_EQ(shown.origin.y, floor(values[i]), 0.01);
        pinned.frame = NSMakeRect(0, shown.origin.y, 280, 20);
        pump(100);
        double x = -1, y = -1;
        ASSERT_TRUE(_cr_gtk_translate_point([pinned _gtkWidget], viewport, 0, 0, &x, &y));
        ASSERT_DOUBLE_EQ(y, 0.0, 0.01);
    }
    [f.window close];
}

#if CR_GTK == 3
/* The wheel over the document moves the scroll view and tells the observers (GTK 3 delivers a real wheel event; the
   GTK 4 helper can only emit to the library's own controllers, not to the scrolled window's) */
static void test_wheel_scroll_posts_bounds_change(void) {
    CRScrollFixture f = make_fixture();
    CRNotifyCounter *c = [[CRNotifyCounter alloc] init];
    f.scroll.contentView.postsBoundsChangedNotifications = YES;
    [c observe:NSViewBoundsDidChangeNotification object:f.scroll.contentView selector:@selector(boundsChanged:)];
    CRNotifyCounter *live = [[CRNotifyCounter alloc] init];
    [live observe:NSScrollViewDidLiveScrollNotification object:f.scroll selector:@selector(live:)];
    double before = f.scroll.documentVisibleRect.origin.y;
    _cr_gtk_test_scroll([f.document _gtkWidget], 50, 40, 0.0, 3.0);
    pump(100);
    ASSERT_TRUE(f.scroll.documentVisibleRect.origin.y > before);
    ASSERT_TRUE(c->bounds >= 1);
    ASSERT_TRUE(live->live >= 1);
    [f.window close];
}
#endif

/* A turn of the wheel over the scroll view, as GTK's own code gets it */
static void turn_wheel(CRScrollFixture f, double dx, double dy) {
#if CR_GTK == 3
    _cr_gtk_test_scroll([f.document _gtkWidget], 50, 40, dx, dy);
#else
    /* (there are no events to send in GTK 4: the scroll controllers of the scrolled window, in the order of an event) */
    GListModel *controllers = gtk_widget_observe_controllers([f.scroll _gtkWidget]);
    GtkPropagationPhase phases[2] = { GTK_PHASE_CAPTURE, GTK_PHASE_BUBBLE };
    for (int p = 0; p < 2; p++) {
        for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
            GtkEventController *c = g_list_model_get_item(controllers, i);
            if (GTK_IS_EVENT_CONTROLLER_SCROLL(c) && gtk_event_controller_get_propagation_phase(c) == phases[p]) {
                gboolean handled = FALSE;
                g_signal_emit_by_name(c, "scroll", dx, dy, &handled);
            }
            g_object_unref(c);
        }
    }
    g_object_unref(controllers);
#endif
}

/* GTK counts on past the ends of the content, up to 100 pixels; a turn back had to use these up before anything moved */
static void test_wheel_turned_back_at_the_end_scrolls_at_once(void) {
    CRScrollFixture f = make_fixture();
    double end = 2000 - f.scroll.documentVisibleRect.size.height;
    [f.document scrollPoint:NSMakePoint(0, end - 10)];
    pump(50);
    for (int i = 0; i < 6; i++) turn_wheel(f, 0, 1);
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, end, 0.5);
    turn_wheel(f, 0, -1);
    double first = f.scroll.documentVisibleRect.origin.y;
    ASSERT_TRUE(first < end - 5);
    turn_wheel(f, 0, -1);
    /* every turn moves by the same */
    ASSERT_DOUBLE_EQ(first - f.scroll.documentVisibleRect.origin.y, end - first, 1.5);
    /* also while GTK takes the overshoot back, which begins after 50 ms */
    [f.document scrollPoint:NSMakePoint(0, end)];
    for (int i = 0; i < 6; i++) turn_wheel(f, 0, 1);
    pump(90);
    turn_wheel(f, 0, -1);
    ASSERT_TRUE(f.scroll.documentVisibleRect.origin.y < end - 5);
    [f.window close];
}

static void test_wheel_turned_back_at_the_top_scrolls_at_once(void) {
    CRScrollFixture f = make_fixture();
    for (int i = 0; i < 6; i++) turn_wheel(f, 0, -1);
    ASSERT_DOUBLE_EQ(f.scroll.documentVisibleRect.origin.y, 0.0, 0.5);
    turn_wheel(f, 0, 1);
    double first = f.scroll.documentVisibleRect.origin.y;
    ASSERT_TRUE(first > 5);
    pump(600); /* nothing takes it back */
    ASSERT_TRUE(f.scroll.documentVisibleRect.origin.y >= first - 0.5);
    [f.window close];
}
#endif

void run_scroll_notifications_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_programmatic_scroll_posts_bounds_changes_only);
    RUN_TEST(test_scroll_to_first_and_last_position);
    RUN_TEST(test_clip_view_scrolls_in_its_own_coordinates);
    RUN_TEST(test_clip_view_bounds_have_the_scroll_offset);
    RUN_TEST(test_clip_view_is_flipped_with_its_document);
    RUN_TEST(test_point_beside_the_document_is_in_the_clip_view);
    RUN_TEST(test_clip_view_constrains_its_bounds);
    RUN_TEST(test_places_follow_a_scroll_at_once);
#ifndef __APPLE__
    RUN_TEST(test_tracking_areas_count_for_their_rect);
    RUN_TEST(test_tracking_areas_in_a_scroll_view);
    RUN_TEST(test_tracking_areas_are_updated_with_the_view);
    RUN_TEST(test_tracking_areas_count_while_they_are_active);
    RUN_TEST(test_tracking_areas_ask_for_the_cursor);
    RUN_TEST(test_tracking_areas_while_the_mouse_is_dragged);
    RUN_TEST(test_tracking_area_which_assumes_the_pointer_inside);
#endif
    RUN_TEST(test_window_tells_of_its_size);
    RUN_TEST(test_fixed_window_shrinks_to_a_shorter_page);
    RUN_TEST(test_scroll_rect_to_visible);
    RUN_TEST(test_visible_rect_and_clips_to_bounds);
    RUN_TEST(test_scroll_view_without_a_vertical_scroller_scrolls);
    RUN_TEST(test_new_scroll_view_has_no_scrollers);
    RUN_TEST(test_scroll_view_without_a_horizontal_scroller_scrolls);
    RUN_TEST(test_header_follows_the_scroll);
    RUN_TEST(test_frame_change_notifications);
    RUN_TEST(test_scroll_view_frame_follows_the_window);
    RUN_TEST(test_pinned_title_and_end_in_a_list_like_view);
#ifndef __APPLE__
    RUN_TEST(test_scroll_step_solves_no_layout);
    RUN_TEST(test_scroll_step_of_a_table_lays_out_only_its_rows);
    RUN_TEST(test_layout_follows_after_scroll_steps);
#endif
#if !defined(_WIN32) && !defined(__APPLE__)
#if CR_GTK == 3
    RUN_TEST(test_slider_of_the_scroll_bar_follows_the_scroll);
#endif
    RUN_TEST(test_user_scroll_posts_bounds_and_live_scroll_notifications);
    RUN_TEST(test_view_at_the_top_of_what_shows_after_a_smooth_scroll);
    RUN_TEST(test_wheel_turned_back_at_the_end_scrolls_at_once);
    RUN_TEST(test_wheel_turned_back_at_the_top_scrolls_at_once);
#if CR_GTK == 3
    RUN_TEST(test_wheel_scroll_posts_bounds_change);
#endif
#endif
}
