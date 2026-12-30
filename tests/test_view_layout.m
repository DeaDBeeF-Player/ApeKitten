/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Where layout puts views, as measured on macOS: frames in the superview's coordinates, the insets of labels, which
 * view of a stack view takes the room which is left, split and scroll views and boxes. Sizes which a control has of
 * its own differ between toolkits, so they are compared with each other. Suite "viewlayout" (--suite=viewlayout), also
 * part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifndef _WIN32
#import "system_font_measure.h"
#endif
#import <objc/runtime.h>
#include <math.h>
#include <time.h>
#if !defined(_WIN32) && !defined(__APPLE__)
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif
#ifndef __APPLE__
#import "../ApeKitten/AppKit/_CRView.h"
#import "../ApeKitten/AppKit/_CRViewLayout.h"
#endif
#ifdef _WIN32
#include "win32/quiet_pump.h"
#elif !defined(__APPLE__)
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(50);
#elif defined(__APPLE__)
    /* (on macOS the file checks its own numbers against AppKit) */
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
#else
    cr_test_pump_steps_until_quiet(60, 1000);
#endif
}

/* The view as large as a window's content, in it */
static NSWindow *show(NSView *view, CGFloat w, CGFloat h) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    view.frame = NSMakeRect(0, 0, w, h);
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

#define ASSERT_FRAME(view, fx, fy, fw, fh)                                                                         \
    do {                                                                                                           \
        NSRect got = (view).frame;                                                                                 \
        ASSERT_DOUBLE_EQ(got.origin.x, fx, 1.0);                                                                   \
        ASSERT_DOUBLE_EQ(got.origin.y, fy, 1.0);                                                                   \
        ASSERT_DOUBLE_EQ(got.size.width, fw, 1.0);                                                                 \
        ASSERT_DOUBLE_EQ(got.size.height, fh, 1.0);                                                                \
    } while (0)

static NSView *plain(CGFloat w, CGFloat h) { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, w, h)]; }
static NSTextField *label(NSString *s) { return [NSTextField labelWithString:s]; }
static NSTextField *field(void) { return [[NSTextField alloc] initWithFrame:NSZeroRect]; }
static NSButton *button(NSString *s) { return [NSButton buttonWithTitle:s target:nil action:NULL]; }

static NSStackView *stack_of(NSArray<NSView *> *views, BOOL vertical, NSStackViewDistribution distribution) {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    if (vertical) stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    for (NSView *view in views) [stack addArrangedSubview:view];
    stack.distribution = distribution;
    return stack;
}

/* Frames of views which constraints place go up from the bottom, unless the superview is flipped */
static void test_frames_are_in_the_superviews_coordinates(void) {
    NSView *root = plain(400, 200);
    NSView *framed = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(2, 3, 10, 11)];
    [framed addSubview:inner];
    [root addSubview:framed];
    NSView *placed = plain(0, 0);
    placed.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:placed];
    [NSLayoutConstraint activateConstraints:@[
        [placed.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:50],
        [placed.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
        [placed.widthAnchor constraintEqualToConstant:60],
        [placed.heightAnchor constraintEqualToConstant:30],
    ]];
    NSWindow *window = show(root, 400, 200);
    ASSERT_FRAME(framed, 10, 20, 30, 40);
    ASSERT_FRAME(inner, 2, 3, 10, 11);
    ASSERT_FRAME(placed, 50, 160, 60, 30);
    [window close];
}

@interface CRLayoutFlipped : NSView
@end
@implementation CRLayoutFlipped
- (BOOL)isFlipped { return YES; }
@end

/* Four views 20 x 40 at y = 20, side by side: without a mask, with a flexible margin at the least y, at the greatest y,
   and with a flexible height */
static NSArray<NSView *> *masked_views(NSView *parent) {
    const NSAutoresizingMaskOptions masks[] = { NSViewNotSizable, NSViewMinYMargin, NSViewMaxYMargin, NSViewHeightSizable };
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(10 + i * 40, 20, 20, 40)];
        view.autoresizingMask = masks[i];
        [parent addSubview:view];
        [views addObject:view];
    }
    return views;
}

/* What the frame says and where the view is must agree: `px`, `py` is the origin of the parent's space in the window,
   the bottom left of the parent or, if it is flipped, its top left */
#define ASSERT_PLACE(view, px, py)                                                                                 \
    do {                                                                                                           \
        NSRect said = (view).frame, real = [(view) convertRect:(view).bounds toView:nil];                          \
        CGFloat bottom = (view).superview.isFlipped ? (py) - NSMaxY(said) : (py) + said.origin.y;                  \
        ASSERT_DOUBLE_EQ(real.origin.x, (px) + said.origin.x, 1.0);                                                \
        ASSERT_DOUBLE_EQ(real.origin.y, bottom, 1.0);                                                              \
        ASSERT_DOUBLE_EQ(real.size.width, said.size.width, 1.0);                                                   \
        ASSERT_DOUBLE_EQ(real.size.height, said.size.height, 1.0);                                                 \
    } while (0)

/* A superview which grows from 200 to 300: the masks speak of the superview's own y, which goes up in one which is not
   flipped and down in a flipped one, and the views are where their frames say (the frames are those of macOS) */
static void test_masks_follow_the_superviews_direction(void) {
    NSView *root = plain(400, 320);
    NSView *up = [[NSView alloc] initWithFrame:NSMakeRect(0, 10, 180, 200)];
    NSView *down = [[CRLayoutFlipped alloc] initWithFrame:NSMakeRect(200, 10, 180, 200)];
    NSArray<NSView *> *inUp = masked_views(up), *inDown = masked_views(down);
    [root addSubview:up];
    [root addSubview:down];
    NSWindow *window = show(root, 400, 320);
    for (int i = 0; i < 4; i++) {
        ASSERT_FRAME(inUp[i], 10 + i * 40, 20, 20, 40);
        ASSERT_PLACE(inUp[i], 0, 10);
        ASSERT_FRAME(inDown[i], 10 + i * 40, 20, 20, 40);
        ASSERT_PLACE(inDown[i], 200, 210);
    }
    up.frame = NSMakeRect(0, 10, 180, 300);
    down.frame = NSMakeRect(200, 10, 180, 300);
    pump();
    const CGFloat y[] = { 20, 120, 20, 20 }, height[] = { 40, 40, 40, 140 };
    for (int i = 0; i < 4; i++) {
        ASSERT_FRAME(inUp[i], 10 + i * 40, y[i], 20, height[i]);
        ASSERT_PLACE(inUp[i], 0, 10);
        ASSERT_FRAME(inDown[i], 10 + i * 40, y[i], 20, height[i]);
        ASSERT_PLACE(inDown[i], 200, 310);
    }
    [window close];
}

/* A flipped view in one which is not, and the other way round: the points of a hit test are in the superview's
   coordinates, and a view is hit where its frame says and not at the mirrored place */
static void test_hit_test_follows_the_direction(void) {
    NSView *root = plain(400, 200);
    NSView *up = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 200)];
    NSView *down = [[CRLayoutFlipped alloc] initWithFrame:NSMakeRect(200, 0, 100, 200)];
    NSView *low = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 50, 40)];
    NSView *high = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 50, 40)];
    NSView *inner = [[CRLayoutFlipped alloc] initWithFrame:NSMakeRect(5, 0, 20, 10)];
    [up addSubview:low];
    [low addSubview:inner];
    [down addSubview:high];
    [root addSubview:up];
    [root addSubview:down];
    NSWindow *window = show(root, 400, 200);
    ASSERT_TRUE([root hitTest:NSMakePoint(50, 40)] == low);
    ASSERT_TRUE([root hitTest:NSMakePoint(50, 160)] == up);
    ASSERT_TRUE([root hitTest:NSMakePoint(20, 25)] == inner);  /* at the bottom of low */
    ASSERT_TRUE([root hitTest:NSMakePoint(20, 55)] == low);
    ASSERT_TRUE([root hitTest:NSMakePoint(250, 160)] == high); /* 40 from the top */
    ASSERT_TRUE([root hitTest:NSMakePoint(250, 40)] == down);
    ASSERT_TRUE([down hitTest:NSMakePoint(250, 160)] == high); /* (in root's coordinates as well) */
    /* the same places by conversion */
    NSPoint p = [high convertPoint:NSMakePoint(0, 0) toView:down];
    ASSERT_DOUBLE_EQ(p.y, 60, 1.0); /* the bottom left of a view which is not flipped */
    p = [high convertPoint:NSMakePoint(0, 0) toView:low];
    ASSERT_DOUBLE_EQ(p.x, 200, 1.0);
    ASSERT_DOUBLE_EQ(p.y, 120, 1.0);
    p = [inner convertPoint:NSMakePoint(0, 0) toView:root];
    ASSERT_DOUBLE_EQ(p.y, 30, 1.0); /* the top left of a flipped one */
    [window close];
}

#define ASSERT_RECT(r, rx, ry, rw, rh)                                                                             \
    do {                                                                                                           \
        NSRect got = (r);                                                                                          \
        ASSERT_DOUBLE_EQ(got.origin.x, rx, 1.0);                                                                   \
        ASSERT_DOUBLE_EQ(got.origin.y, ry, 1.0);                                                                   \
        ASSERT_DOUBLE_EQ(got.size.width, rw, 1.0);                                                                 \
        ASSERT_DOUBLE_EQ(got.size.height, rh, 1.0);                                                                \
    } while (0)

/* A frame which was set counts at once for the conversions and hit tests of the view, of the views in it and of the
   others, before any layout, also between it and a view which constraints place (every number measured on macOS) */
static void test_conversions_follow_a_set_frame_at_once(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        NSView *root = [[(flipped ? [CRLayoutFlipped class] : [NSView class]) alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        NSView *a = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 100, 80)];
        NSView *fixed = [[NSView alloc] initWithFrame:NSMakeRect(5, 10, 30, 20)];
        NSView *sized = [[NSView alloc] initWithFrame:NSMakeRect(40, 40, 50, 30)];
        sized.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
        NSView *deep = [[CRLayoutFlipped alloc] initWithFrame:NSMakeRect(2, 3, 10, 10)];
        [sized addSubview:deep];
        [a addSubview:fixed];
        [a addSubview:sized];
        NSView *b = [[NSView alloc] initWithFrame:NSMakeRect(200, 20, 100, 80)];
        NSView *held = plain(0, 0);
        held.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:a];
        [root addSubview:b];
        [root addSubview:held];
        [NSLayoutConstraint activateConstraints:@[
            [held.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:115],
            [held.topAnchor constraintEqualToAnchor:root.topAnchor constant:flipped ? 20 : 200],
            [held.widthAnchor constraintEqualToConstant:20],
            [held.heightAnchor constraintEqualToConstant:20]
        ]];
        /* before the first layout */
        ASSERT_RECT([a convertRect:a.bounds toView:root], 10, 20, 100, 80);
        ASSERT_RECT([a convertRect:a.bounds toView:b], -190, 0, 100, 80);
        NSWindow *window = show(root, 400, 300);

        a.frame = NSMakeRect(50, 100, 140, 120);
        ASSERT_RECT([a convertRect:a.bounds toView:root], 50, 100, 140, 120);
        ASSERT_RECT([a convertRect:a.bounds toView:nil], 50, flipped ? 80 : 100, 140, 120);
        ASSERT_RECT([a convertRect:a.bounds toView:b], -150, flipped ? -120 : 80, 140, 120);
        ASSERT_RECT([a convertRect:NSMakeRect(0, 0, 10, 10) fromView:b], 150, flipped ? 120 : -80, 10, 10);
        ASSERT_RECT([fixed convertRect:fixed.bounds toView:nil], 55, flipped ? 90 : 110, 30, 20);
        ASSERT_RECT([sized convertRect:sized.bounds toView:nil], 90, flipped ? 160 : 180, 90, 30);
        ASSERT_RECT([deep convertRect:deep.bounds toView:b], -108, flipped ? -37 : 163, 10, 10);
        ASSERT_RECT([deep convertRect:NSMakeRect(0, 0, 10, 10) fromView:b], 108, flipped ? -37 : 163, 10, 10);
        ASSERT_RECT([held convertRect:held.bounds toView:a], 65, flipped ? 180 : -20, 20, 20);
        ASSERT_TRUE([root hitTest:NSMakePoint(15, 25)] == root); /* where it was */
        ASSERT_TRUE([root hitTest:NSMakePoint(60, 115)] == (flipped ? a : fixed));
        ASSERT_TRUE([root hitTest:NSMakePoint(100, 175)] == (flipped ? sized : a));
        ASSERT_TRUE([root hitTest:NSMakePoint(93, 164)] == (flipped ? deep : a));
        ASSERT_TRUE([root hitTest:NSMakePoint(180, 210)] == (flipped ? root : a));

        [a setFrameOrigin:NSMakePoint(0, 0)];
        ASSERT_RECT([a convertRect:a.bounds toView:b], -200, -20, 140, 120);
        ASSERT_RECT([fixed convertRect:fixed.bounds toView:nil], 5, flipped ? 190 : 10, 30, 20);
        pump();
        ASSERT_RECT([a convertRect:a.bounds toView:b], -200, -20, 140, 120);
        ASSERT_RECT([fixed convertRect:fixed.bounds toView:nil], 5, flipped ? 190 : 10, 30, 20);
        ASSERT_RECT([held convertRect:held.bounds toView:b], -85, 60, 20, 20);

        NSView *late = [[NSView alloc] initWithFrame:NSMakeRect(30, 30, 40, 40)];
        [b addSubview:late];
        ASSERT_RECT([late convertRect:late.bounds toView:a], 230, 50, 40, 40);
        ASSERT_TRUE([b hitTest:NSMakePoint(240, 60)] == late);

        /* the superview gets another height: the frames in it stay */
        [root setFrameSize:NSMakeSize(500, 400)];
        ASSERT_RECT([a convertRect:a.bounds toView:root], 0, 0, 140, 120);
        ASSERT_RECT([fixed convertRect:fixed.bounds toView:root], 5, flipped ? 90 : 10, 30, 20);
        [window close];
    }
}

/* The same in and around a scroll view which is scrolled */
static void test_conversions_in_a_scroll_view_follow_a_set_frame(void) {
    NSView *root = plain(400, 300);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 100, 200, 150)];
    scroll.hasVerticalScroller = YES;
    NSView *document = [[CRLayoutFlipped alloc] initWithFrame:NSZeroRect];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 50, 40)];
    [document addSubview:inner];
    scroll.documentView = document;
    [root addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [document.widthAnchor constraintEqualToConstant:180],
        [document.heightAnchor constraintEqualToConstant:600]
    ]];
    NSWindow *window = show(root, 400, 300);
    [document scrollPoint:NSMakePoint(0, 100)];
    pump();
    inner.frame = NSMakeRect(30, 140, 60, 40); /* 40 below the top of what shows */
    ASSERT_RECT([inner convertRect:inner.bounds toView:document], 30, 140, 60, 40);
    ASSERT_RECT([inner convertRect:inner.bounds toView:root], 50, 250 - 40 - 40, 60, 40);
    ASSERT_TRUE([root hitTest:NSMakePoint(60, 190)] == inner);
    ASSERT_TRUE([root hitTest:NSMakePoint(35, 190)] == document);
    [scroll setFrameOrigin:NSMakePoint(120, 50)];
    ASSERT_RECT([inner convertRect:inner.bounds toView:root], 150, 200 - 40 - 40, 60, 40);
    ASSERT_TRUE([root hitTest:NSMakePoint(160, 140)] == inner);
    pump();
    ASSERT_RECT([inner convertRect:inner.bounds toView:root], 150, 200 - 40 - 40, 60, 40);
    ASSERT_TRUE([root hitTest:NSMakePoint(160, 140)] == inner);
    [window close];
}

/* The y of these controls runs down, as on macOS: their origin is their top left corner. The frame stays that of the
   superview, and a hit test and the conversions find the control where the frame says, in a superview of either
   direction. Returns NO after a message about what is wrong. */
static BOOL runs_down(NSView *inUp, NSView *inDown) {
    [NSApplication sharedApplication];
    NSView *root = plain(400, 200);
    NSView *up = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSView *down = [[CRLayoutFlipped alloc] initWithFrame:NSMakeRect(200, 0, 200, 200)];
    inUp.frame = NSMakeRect(20, 30, 120, 40);
    inDown.frame = NSMakeRect(20, 30, 120, 40);
    [up addSubview:inUp];
    [down addSubview:inDown];
    [root addSubview:up];
    [root addSubview:down];
    NSWindow *window = show(root, 400, 200);
    NSView *views[] = { inUp, inDown };
    BOOL right = YES;
    for (int i = 0; i < 2; i++) {
        NSView *view = views[i], *parent = view.superview;
        CGFloat top = i == 0 ? 70 : 170; /* of the frame, in the window, from below */
        NSPoint origin = [view convertPoint:NSZeroPoint toView:nil];
        NSPoint low = [view convertPoint:NSMakePoint(5, 30) toView:nil];
        NSPoint back = [view convertPoint:NSMakePoint(200 * i + 30, top - 10) fromView:nil];
        NSRect frame = [view convertRect:view.bounds toView:parent];
        BOOL good = view.isFlipped && fabs(origin.x - (200 * i + 20)) < 1 && fabs(origin.y - top) < 1 &&
                    fabs(low.y - (top - 30)) < 1 && fabs(back.x - 10) < 1 && fabs(back.y - 10) < 1 &&
                    fabs(frame.origin.y - 30) < 1 && fabs(frame.size.height - 40) < 1 && view.frame.origin.y == 30;
        NSView *hit = [root hitTest:NSMakePoint(200 * i + 80, top - 5)];
        NSView *above = [root hitTest:NSMakePoint(200 * i + 80, top + 5)];
        NSView *below = [root hitTest:NSMakePoint(200 * i + 80, top - 45)];
        for (NSView *v = hit; v && hit != view; v = v.superview) {
            if (v == view) hit = view; /* (a view of the control's own) */
        }
        good = good && hit == view && above == parent && below == parent;
        if (!good) {
            fprintf(stderr, "    %s in a view which is %sflipped: flipped %d, origin %g %g, low %g, back %g %g, frame y %g, hit %s\n",
                    class_getName([view class]), i ? "" : "not ", view.isFlipped, origin.x, origin.y, low.y, back.x, back.y,
                    frame.origin.y, hit ? class_getName([hit class]) : "none");
            right = NO;
        }
    }
    [window close];
    return right;
}

static void test_buttons_run_down(void) {
    ASSERT_TRUE(runs_down(button(@"One"), button(@"Two")));
    ASSERT_TRUE(runs_down([NSButton checkboxWithTitle:@"One" target:nil action:NULL],
                          [NSButton checkboxWithTitle:@"Two" target:nil action:NULL]));
}

static void test_popup_buttons_run_down(void) {
    ASSERT_TRUE(runs_down([[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO],
                          [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES]));
}

static void test_text_fields_run_down(void) {
    ASSERT_TRUE(runs_down(field(), field()));
    ASSERT_TRUE(runs_down(label(@"One"), label(@"Two")));
    ASSERT_TRUE(runs_down([[NSSearchField alloc] initWithFrame:NSZeroRect], [[NSSearchField alloc] initWithFrame:NSZeroRect]));
    ASSERT_TRUE(runs_down([[NSSecureTextField alloc] initWithFrame:NSZeroRect], [[NSComboBox alloc] initWithFrame:NSZeroRect]));
}

static void test_sliders_run_down(void) {
    ASSERT_TRUE(runs_down([[NSSlider alloc] initWithFrame:NSZeroRect], [[NSSlider alloc] initWithFrame:NSZeroRect]));
}

static NSSegmentedControl *segments(void) {
    NSSegmentedControl *control = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    control.segmentCount = 2;
    [control setLabel:@"One" forSegment:0];
    [control setLabel:@"Two" forSegment:1];
    return control;
}

static void test_segmented_controls_run_down(void) {
    ASSERT_TRUE(runs_down(segments(), segments()));
}

static void test_progress_indicators_run_down(void) {
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    bar.style = NSProgressIndicatorStyleBar;
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    spinner.style = NSProgressIndicatorStyleSpinning;
    ASSERT_TRUE(runs_down(bar, spinner));
}

/* A stopped one which is not displayed then has its place all the same, but is not hit; one which turns keeps its corners
   (the points are looked at over a part of a turn). Neither shows a hidden view. */
static void test_progress_indicators_keep_their_place(void) {
    [NSApplication sharedApplication];
    NSView *root = plain(200, 100);
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(30, 20, 32, 32)];
    spinner.style = NSProgressIndicatorStyleSpinning;
    ASSERT_TRUE(spinner.displayedWhenStopped);
    spinner.displayedWhenStopped = NO;
    [root addSubview:spinner];
    NSWindow *window = show(root, 200, 100);
    NSPoint middle = NSMakePoint(46, 36);
    for (int run = 0; run < 3; run++) {
        if (run == 1) [spinner startAnimation:nil];
        if (run == 2) [spinner stopAnimation:nil];
        for (int i = 0; i < 4; i++) {
            pump();
            NSPoint p = [spinner convertPoint:NSMakePoint(3, 5) toView:root];
            NSPoint q = [spinner convertPoint:NSMakePoint(33, 47) fromView:root];
            if (fabs(p.x - 33) > 0.5 || fabs(p.y - 47) > 0.5 || fabs(q.x - 3) > 0.5 || fabs(q.y - 5) > 0.5) {
                fprintf(stderr, "  run %d: %g %g, back %g %g\n", run, p.x, p.y, q.x, q.y);
            }
            ASSERT_DOUBLE_EQ(p.x, 33, 0.5);
            ASSERT_DOUBLE_EQ(p.y, 47, 0.5);
            ASSERT_DOUBLE_EQ(q.x, 3, 0.5);
            ASSERT_DOUBLE_EQ(q.y, 5, 0.5);
            ASSERT_TRUE([root hitTest:middle] == (run == 1 ? spinner : root));
        }
        ASSERT_TRUE(!spinner.hidden);
    }
    spinner.displayedWhenStopped = YES;
    ASSERT_TRUE([root hitTest:middle] == spinner);
    spinner.hidden = YES;
    [spinner startAnimation:nil];
    pump();
    ASSERT_TRUE(spinner.hidden && [root hitTest:middle] == root);
#ifndef __APPLE__
    ASSERT_TRUE(!_crb_view_is_visible([spinner _peer]));
#endif
    [spinner stopAnimation:nil];
    [window close];
}

/* The other views do not */
static void test_other_views_run_up(void) {
    NSArray<NSView *> *views = @[
        plain(10, 10), [[NSControl alloc] initWithFrame:NSZeroRect], [[NSImageView alloc] initWithFrame:NSZeroRect],
        [[NSColorWell alloc] initWithFrame:NSZeroRect], [[NSBox alloc] initWithFrame:NSZeroRect],
        [[NSStackView alloc] initWithFrame:NSZeroRect], [[NSGridView alloc] initWithFrame:NSZeroRect],
        [[NSTableCellView alloc] initWithFrame:NSZeroRect],
    ];
    for (NSView *view in views) {
        if (view.isFlipped) fprintf(stderr, "    %s is flipped\n", class_getName([view class]));
        ASSERT_TRUE(!view.isFlipped);
    }
}

#ifndef __APPLE__
/* Views without a widget: a hit test goes by their frames, and turns the point where the direction changes */
@interface CRLayoutBare : NSView
@end
@implementation CRLayoutBare
- (void *)_createPeer { return NULL; }
@end
@interface CRLayoutBareFlipped : CRLayoutBare
@end
@implementation CRLayoutBareFlipped
- (BOOL)isFlipped { return YES; }
@end

static void test_hit_test_of_views_without_a_widget(void) {
    [NSApplication sharedApplication];
    NSView *up = [[CRLayoutBare alloc] initWithFrame:NSMakeRect(0, 0, 100, 200)];
    NSView *down = [[CRLayoutBareFlipped alloc] initWithFrame:NSMakeRect(10, 20, 80, 100)];
    NSView *high = [[CRLayoutBare alloc] initWithFrame:NSMakeRect(5, 10, 30, 20)];
    NSView *corner = [[CRLayoutBareFlipped alloc] initWithFrame:NSMakeRect(0, 0, 5, 5)];
    [high addSubview:corner];
    [down addSubview:high];
    [up addSubview:down];
    ASSERT_TRUE([up hitTest:NSMakePoint(30, 100)] == high); /* 20 below the top of down, which is at 120 */
    ASSERT_TRUE([up hitTest:NSMakePoint(30, 40)] == down);
    ASSERT_TRUE([up hitTest:NSMakePoint(17, 92)] == corner); /* at the bottom left of high */
    ASSERT_TRUE([up hitTest:NSMakePoint(17, 108)] == high);
    ASSERT_TRUE([up hitTest:NSMakePoint(30, 150)] == up);
}
#endif

/* A label's frame reaches two points beyond the rect which layout aligns, on each side */
static void test_labels_have_alignment_insets(void) {
    NSTextField *text = label(@"abc");
    ASSERT_DOUBLE_EQ(text.alignmentRectInsets.left, 2, 0);
    ASSERT_DOUBLE_EQ(text.alignmentRectInsets.right, 2, 0);
    ASSERT_DOUBLE_EQ(text.alignmentRectInsets.top, 0, 0);
    ASSERT_DOUBLE_EQ(field().alignmentRectInsets.left, 0, 0);
    ASSERT_DOUBLE_EQ(button(@"a").alignmentRectInsets.left, 0, 0);

    NSView *root = plain(300, 100);
    NSTextField *next = label(@"next");
    for (NSView *view in @[ text, next ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [text.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:100],
        [text.topAnchor constraintEqualToAnchor:root.topAnchor constant:40],
        [next.leadingAnchor constraintEqualToAnchor:text.trailingAnchor],
        [next.topAnchor constraintEqualToAnchor:text.topAnchor],
    ]];
    NSWindow *window = show(root, 300, 100);
    ASSERT_DOUBLE_EQ(text.frame.origin.x, 98, 0.6);
    /* the alignment rects touch, so the frames overlap */
    ASSERT_DOUBLE_EQ(NSMaxX(text.frame) - next.frame.origin.x, 4, 0.6);
    [window close];
}

static void test_default_hugging(void) {
    [NSApplication sharedApplication];
    NSLayoutConstraintOrientation across = NSLayoutConstraintOrientationHorizontal;
    NSLayoutConstraintOrientation down = NSLayoutConstraintOrientationVertical;
    ASSERT_EQ([label(@"a") contentHuggingPriorityForOrientation:across], 251);
    ASSERT_EQ([label(@"a") contentHuggingPriorityForOrientation:down], 750);
    ASSERT_EQ([[NSTextField wrappingLabelWithString:@"a"] contentHuggingPriorityForOrientation:across], 250);
    ASSERT_EQ([field() contentHuggingPriorityForOrientation:across], 250);
    ASSERT_EQ([field() contentHuggingPriorityForOrientation:down], 750);
    ASSERT_EQ([button(@"a") contentHuggingPriorityForOrientation:down], 750);
    ASSERT_EQ([[NSTextField wrappingLabelWithString:@"a"] contentCompressionResistancePriorityForOrientation:across],
              250);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    ASSERT_EQ([popup contentHuggingPriorityForOrientation:down], 750);
    NSButton *check = [NSButton checkboxWithTitle:@"a" target:nil action:NULL];
    ASSERT_EQ([check contentHuggingPriorityForOrientation:down], 250);
    ASSERT_EQ([plain(0, 0) contentHuggingPriorityForOrientation:down], 250);
}

/* The views fill the stack view, 8 apart, and one of them has all the room which the spacing leaves, the others none:
   the index of that one, else -1 */
static int view_with_the_room(NSArray<NSView *> *views, BOOL vertical, CGFloat w, CGFloat h) {
    CGFloat room = (vertical ? h : w) - 8 * (CGFloat)(views.count - 1);
    for (NSUInteger one = 0; one < views.count; one++) {
        CGFloat at = 0; /* from the left, or from the top */
        BOOL fits = YES;
        for (NSUInteger i = 0; i < views.count; i++) {
            CGFloat length = i == one ? room : 0;
            NSRect want = vertical ? NSMakeRect(0, h - at - length, w, length) : NSMakeRect(at, 0, length, h);
            NSRect got = views[i].frame;
            if (fabs(got.origin.x - want.origin.x) > 1 || fabs(got.origin.y - want.origin.y) > 1
                || fabs(got.size.width - want.size.width) > 1 || fabs(got.size.height - want.size.height) > 1) fits = NO;
            at += length + 8;
        }
        if (fits) return (int)one;
    }
    return -1;
}

/* AppKit does not promise which of several views without a size, which hug it equally, gets the room: that layout is
   ambiguous, and on macOS it is not the same view in every run. Here it is always the same one. */
#ifdef __APPLE__
#define ASSERT_ROOM_GOES_TO(index, expected) ASSERT_TRUE((index) >= 0)
#else
#define ASSERT_ROOM_GOES_TO(index, expected) ASSERT_EQ(index, expected)
#endif

/* A stack view places its views: their frames say nothing about their size */
static void test_stack_discards_frames(void) {
    NSView *a = plain(50, 20), *b = plain(80, 30), *c = plain(40, 10);
    NSStackView *stack = stack_of(@[ a, b, c ], NO, NSStackViewDistributionGravityAreas);
    ASSERT_TRUE(!a.translatesAutoresizingMaskIntoConstraints);
    NSWindow *window = show(stack, 400, 100);
    /* views with no size of their own: the last one of a row gets the room */
    int one = view_with_the_room(@[ a, b, c ], NO, 400, 100);
    [window close];
    ASSERT_ROOM_GOES_TO(one, 2);

    /* and the first one, the top one, of a column */
    a = plain(50, 20), b = plain(80, 30), c = plain(40, 10);
    stack = stack_of(@[ a, b, c ], YES, NSStackViewDistributionFill);
    window = show(stack, 100, 300);
    one = view_with_the_room(@[ a, b, c ], YES, 100, 300);
    [window close];
    ASSERT_ROOM_GOES_TO(one, 0);
}

/* Of views which have a size and hug it equally, the first one is stretched */
static void test_stack_fill_stretches_the_first(void) {
    NSButton *a = button(@"A"), *b = button(@"A longer one");
    NSWindow *window = show(stack_of(@[ a, b ], NO, NSStackViewDistributionFill), 400, 100);
    CGFloat natural = b.intrinsicContentSize.width > 0 ? b.intrinsicContentSize.width : b.fittingSize.width;
    ASSERT_DOUBLE_EQ(b.frame.size.width, natural, 1.0);
    ASSERT_DOUBLE_EQ(a.frame.size.width, 400 - 8 - b.frame.size.width, 1.0);
    [window close];

    NSTextField *top = label(@"a"), *bottom = label(@"abc");
    window = show(stack_of(@[ top, bottom ], YES, NSStackViewDistributionFill), 200, 300);
    ASSERT_DOUBLE_EQ(top.frame.size.height, 300 - 8 - bottom.frame.size.height, 1.0);
    ASSERT_DOUBLE_EQ(bottom.frame.origin.y, 0, 1.0);
    [window close];
}

/* A label hugs a little harder than a button or a field; fields and sliders have no width of their own */
static void test_stack_fill_and_views_without_a_width(void) {
    NSTextField *text = label(@"abc");
    NSButton *ok = button(@"OK");
    NSWindow *window = show(stack_of(@[ text, ok ], NO, NSStackViewDistributionFill), 400, 100);
    ASSERT_TRUE(text.frame.size.width < 60);
    ASSERT_DOUBLE_EQ(NSMaxX(ok.frame), 400, 1.0);
    [window close];

    NSTextField *first = field(), *second = field();
    window = show(stack_of(@[ first, second ], NO, NSStackViewDistributionFill), 400, 100);
    CGFloat widths[2] = { first.frame.size.width, second.frame.size.width };
    [window close];
    int one = widths[0] > widths[1] ? 0 : 1;
    ASSERT_DOUBLE_EQ(widths[1 - one], 0, 1.0);
    ASSERT_DOUBLE_EQ(widths[one], 392, 1.0);
    ASSERT_ROOM_GOES_TO(one, 1);

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    text = label(@"abc");
    window = show(stack_of(@[ slider, text ], NO, NSStackViewDistributionFill), 400, 100);
    /* (the label's frame reaches beyond its place) */
    ASSERT_DOUBLE_EQ(slider.frame.size.width, 400 - 8 - (text.frame.size.width - 4), 1.0);
    [window close];
}

static void test_stack_equal_spacing_and_centering(void) {
    NSButton *a = button(@"a"), *b = button(@"abcdefgh"), *c = button(@"abc");
    NSWindow *window = show(stack_of(@[ a, b, c ], NO, NSStackViewDistributionEqualSpacing), 500, 100);
    ASSERT_DOUBLE_EQ(a.frame.origin.x, 0, 1.0);
    ASSERT_DOUBLE_EQ(NSMaxX(c.frame), 500, 1.0);
    ASSERT_DOUBLE_EQ(b.frame.origin.x - NSMaxX(a.frame), c.frame.origin.x - NSMaxX(b.frame), 1.5);
    ASSERT_TRUE(b.frame.size.width < 200);
    [window close];

    a = button(@"a"), b = button(@"abcdefgh"), c = button(@"abc");
    window = show(stack_of(@[ a, b, c ], NO, NSStackViewDistributionEqualCentering), 500, 100);
    ASSERT_DOUBLE_EQ(NSMaxX(c.frame), 500, 1.0);
    ASSERT_DOUBLE_EQ(NSMidX(b.frame) - NSMidX(a.frame), NSMidX(c.frame) - NSMidX(b.frame), 1.5);
    [window close];
}

static void test_stack_fill_proportionally(void) {
    NSButton *a = button(@"a"), *b = button(@"a much longer title");
    CGFloat wa = a.fittingSize.width, wb = b.fittingSize.width;
    NSWindow *window = show(stack_of(@[ a, b ], NO, NSStackViewDistributionFillProportionally), 500, 100);
    ASSERT_DOUBLE_EQ(a.frame.size.width / b.frame.size.width, wa / wb, 0.02);
    ASSERT_DOUBLE_EQ(a.frame.size.width + 8 + b.frame.size.width, 500, 1.0);
    [window close];
}

static void test_split_view_is_flipped(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    split.dividerStyle = NSSplitViewDividerStyleThin;
    NSView *top = plain(0, 0), *bottom = plain(0, 0);
    [split addSubview:top];
    [split addSubview:bottom];
    NSWindow *window = show(split, 300, 200);
    [split setPosition:80 ofDividerAtIndex:0];
    pump();
    ASSERT_TRUE(split.isFlipped);
    ASSERT_FRAME(top, 0, 0, 300, 80);
    ASSERT_FRAME(bottom, 0, 81, 300, 119);
    [window close];
}

/* --- Frames which the program sets (the numbers are AppKit's: the frame is just the frame) --- */

@interface CRFrameCountingView : NSView {
@public
    int sizes, origins;
}
@end
@implementation CRFrameCountingView
- (void)setFrameSize:(NSSize)size {
    sizes++;
    [super setFrameSize:size];
}
- (void)setFrameOrigin:(NSPoint)origin {
    origins++;
    [super setFrameOrigin:origin];
}
@end

@interface CRFramePostCounter : NSObject {
@public
    int posts;
}
@end
@implementation CRFramePostCounter
- (void)changed:(NSNotification *)notification { posts++; }
@end

/* As AppKit: setFrame: sets the origin and the size with the methods a subclass overrides, both every time, and posts
   once for a change */
static void test_set_frame_goes_through_size_and_origin(void) {
    [NSApplication sharedApplication];
    CRFrameCountingView *view = [[CRFrameCountingView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    CRFramePostCounter *counter = [[CRFramePostCounter alloc] init];
    [NSNotificationCenter.defaultCenter addObserver:counter selector:@selector(changed:)
                                               name:NSViewFrameDidChangeNotification object:view];
    view.frame = NSMakeRect(5, 6, 20, 30);
    ASSERT_EQ(view->sizes, 1);
    ASSERT_EQ(view->origins, 1);
    ASSERT_EQ(counter->posts, 1);
    ASSERT_FRAME(view, 5, 6, 20, 30);
    view.frame = NSMakeRect(5, 6, 40, 30);
    ASSERT_EQ(view->sizes, 2);
    ASSERT_EQ(view->origins, 2);
    ASSERT_EQ(counter->posts, 2);
    view.frame = NSMakeRect(7, 6, 40, 30);
    ASSERT_EQ(view->sizes, 3);
    ASSERT_EQ(view->origins, 3);
    ASSERT_EQ(counter->posts, 3);
    ASSERT_FRAME(view, 7, 6, 40, 30);
    view.frame = view.frame;
    ASSERT_EQ(view->sizes, 4);
    ASSERT_EQ(view->origins, 4);
    ASSERT_EQ(counter->posts, 3);
    [NSNotificationCenter.defaultCenter removeObserver:counter];
}

@interface CRFrameKeyObserver : NSObject {
@public
    int changes;
    NSRect last;
}
@end
@implementation CRFrameKeyObserver
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)keyPath; (void)object; (void)context;
    changes++;
    last = [change[NSKeyValueChangeNewKey] rectValue];
}
@end

static void test_an_observed_frame_arrives(void) {
    [NSApplication sharedApplication];
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    CRFrameKeyObserver *observer = [[CRFrameKeyObserver alloc] init];
    [view addObserver:observer forKeyPath:@"frame" options:NSKeyValueObservingOptionNew context:NULL];
    view.frame = NSMakeRect(5, 6, 20, 30);
    ASSERT_FRAME(view, 5, 6, 20, 30);
    ASSERT_EQ(observer->changes, 1);
    ASSERT_TRUE(NSEqualRects(observer->last, NSMakeRect(5, 6, 20, 30)));
    [view removeObserver:observer forKeyPath:@"frame"];
}

static NSWindow *resizable_window(CGFloat w, CGFloat h) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

/* Overrides -setFrame:, and notes what it is told */
@interface CRFrameToldView : NSView {
@public
    int frames, sizes, origins, wrong; /* wrong: calls after which the bounds or the place were not those of the frame */
    NSRect last;
    CGFloat narrower;       /* what the override takes off the width */
    BOOL refuses;           /* it does not call super */
    NSView *filling;        /* a subview which it gives its bounds */
    NSMutableString *order; /* the names of the views told */
    NSString *name;
}
@end
@implementation CRFrameToldView
- (void)setFrame:(NSRect)frame {
    frames++;
    last = frame;
    [order appendString:name];
    if (refuses) return;
    frame.size.width -= narrower;
    [super setFrame:frame];
    filling.frame = self.bounds;
    if (!NSEqualRects(self.frame, frame) || !NSEqualSizes(self.bounds.size, frame.size)) wrong++;
}
- (void)setFrameSize:(NSSize)size {
    sizes++;
    [super setFrameSize:size];
}
- (void)setFrameOrigin:(NSPoint)origin {
    origins++;
    [super setFrameOrigin:origin];
}
@end

static CRFrameToldView *told_view(NSString *name, NSMutableString *order) {
    CRFrameToldView *view = [[CRFrameToldView alloc] initWithFrame:NSZeroRect];
    view->name = name;
    view->order = order;
    view->frames = view->sizes = view->origins = 0;
    return view;
}

/* The view 10 from the left, the right and the top of its superview, `height` high; returns the first of these */
static NSLayoutConstraint *place_across(NSView *view, CGFloat height) {
    NSView *superview = view.superview;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *left = [view.leadingAnchor constraintEqualToAnchor:superview.leadingAnchor constant:10];
    [NSLayoutConstraint activateConstraints:@[
        left,
        [view.trailingAnchor constraintEqualToAnchor:superview.trailingAnchor constant:-10],
        [view.topAnchor constraintEqualToAnchor:superview.topAnchor constant:10],
        [view.heightAnchor constraintEqualToConstant:height],
    ]];
    return left;
}

/* As AppKit: the layout gives a view a new frame with -setFrame:, which calls both of the other methods, once and the
   outer view first; not when the frame stays as it is, but also when the view is hidden */
static void test_layout_calls_an_overridden_set_frame(void) {
    NSWindow *window = resizable_window(300, 200);
    NSMutableString *order = [NSMutableString string];
    CRFrameToldView *outer = told_view(@"o", order), *inner = told_view(@"i", order);
    [window.contentView addSubview:outer];
    [outer addSubview:inner];
    NSLayoutConstraint *left = place_across(outer, 100);
    place_across(inner, 50);
    CRFramePostCounter *counter = [[CRFramePostCounter alloc] init];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(outer->frames >= 1 && inner->frames >= 1);
    ASSERT_FRAME(outer, 10, 90, 280, 100);
    ASSERT_FRAME(inner, 10, 40, 260, 50);
    ASSERT_TRUE(NSEqualRects(outer->last, outer.frame) && NSEqualRects(inner->last, inner.frame));

    [NSNotificationCenter.defaultCenter addObserver:counter selector:@selector(changed:)
                                               name:NSViewFrameDidChangeNotification object:outer];
    outer->frames = inner->frames = outer->sizes = outer->origins = 0;
    [order setString:@""];
    left.constant = 30;
    pump();
    ASSERT_FRAME(outer, 30, 90, 260, 100);
    ASSERT_FRAME(inner, 10, 40, 240, 50);
    ASSERT_EQ(outer->frames, 1);
    ASSERT_EQ(outer->sizes, 1);
    ASSERT_EQ(outer->origins, 1);
    ASSERT_EQ(inner->frames, 1);
    ASSERT_EQ(counter->posts, 1);
    ASSERT_TRUE([order isEqualToString:@"oi"]);

    outer.needsLayout = YES;
    window.contentView.needsLayout = YES;
    pump();
    ASSERT_EQ(outer->frames + inner->frames, 2);

    outer.hidden = YES;
    left.constant = 20;
    pump();
    ASSERT_FRAME(outer, 20, 90, 270, 100);
    ASSERT_EQ(outer->frames, 2);
    ASSERT_EQ(inner->frames, 2);
    outer.hidden = NO;
    [window setContentSize:NSMakeSize(400, 220)];
    pump();
    ASSERT_FRAME(outer, 20, 110, 370, 100);
    ASSERT_TRUE(outer->frames >= 3 && NSEqualRects(outer->last, outer.frame));
    ASSERT_TRUE(inner->frames >= 3 && NSEqualRects(inner->last, inner.frame));
    ASSERT_EQ(outer->wrong + inner->wrong, 0);
    [NSNotificationCenter.defaultCenter removeObserver:counter];
    [window close];
}

/* The same for a view which its mask places, when the window or the program resizes its superview, and in a split view */
static void test_masks_and_split_views_call_an_overridden_set_frame(void) {
    NSWindow *window = resizable_window(300, 200);
    CRFrameToldView *wide = told_view(@"", nil), *left = told_view(@"", nil), *inside = told_view(@"", nil);
    wide.frame = NSMakeRect(10, 10, 100, 50);
    wide.autoresizingMask = NSViewWidthSizable;
    left.frame = NSMakeRect(10, 100, 100, 50);
    inside.frame = NSMakeRect(0, 0, 100, 50);
    inside.autoresizingMask = NSViewWidthSizable;
    [wide addSubview:inside];
    [window.contentView addSubview:wide];
    [window.contentView addSubview:left];
    [window makeKeyAndOrderFront:nil];
    pump();
    wide->frames = left->frames = inside->frames = 0;
    [window setContentSize:NSMakeSize(400, 200)];
    pump();
    ASSERT_FRAME(wide, 10, 10, 200, 50);
    ASSERT_FRAME(inside, 0, 0, 200, 50);
    ASSERT_TRUE(wide->frames >= 1 && NSEqualRects(wide->last, wide.frame));
    ASSERT_TRUE(inside->frames >= 1 && NSEqualRects(inside->last, inside.frame));
    ASSERT_EQ(left->frames, 0);

    /* by the program, at once: the layout has nothing to add */
    wide->frames = inside->frames = 0;
    wide.frame = NSMakeRect(20, 10, 150, 50);
    ASSERT_EQ(inside->frames, 1);
    ASSERT_FRAME(inside, 0, 0, 150, 50);
    pump();
    ASSERT_EQ(wide->frames, 1);
    ASSERT_EQ(inside->frames, 1);
    ASSERT_FRAME(wide, 20, 10, 150, 50);
    ASSERT_FRAME(inside, 0, 0, 150, 50);
    ASSERT_EQ(wide->wrong + left->wrong + inside->wrong, 0);
    [window close];

    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    CRFrameToldView *one = told_view(@"", nil), *two = told_view(@"", nil);
    [split addSubview:one];
    [split addSubview:two];
    window = show(split, 300, 200);
    one->frames = two->frames = 0;
    [split setPosition:80 ofDividerAtIndex:0];
    pump();
    ASSERT_FRAME(one, 0, 0, 80, 200);
    ASSERT_FRAME(two, 81, 0, 219, 200);
    ASSERT_EQ(one->frames, 1);
    ASSERT_EQ(two->frames, 1);
    [window close];
}

/* Views which override -setFrameSize: or -setFrameOrigin: alone; the calls in `calls`: the name with "o" or "s" */
@interface CRSizeToldView : NSView {
@public
    NSMutableString *calls;
    NSString *name;
    NSSize last;
    NSView *filling; /* a subview which it gives its bounds */
}
@end
@implementation CRSizeToldView
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    last = size;
    [calls appendFormat:@"%@s ", name];
    filling.frame = self.bounds;
}
@end
@interface CROriginToldView : NSView {
@public
    NSMutableString *calls;
    NSPoint last;
}
@end
@implementation CROriginToldView
- (void)setFrameOrigin:(NSPoint)origin {
    [super setFrameOrigin:origin];
    last = origin;
    [calls appendString:@"o "];
}
@end
@interface CRBothToldView : CRSizeToldView
@end
@implementation CRBothToldView
- (void)setFrameOrigin:(NSPoint)origin {
    [super setFrameOrigin:origin];
    [calls appendFormat:@"%@o ", name];
}
@end

static CRSizeToldView *size_told_view(Class class, NSString *name, NSMutableString *calls, NSRect frame) {
    CRSizeToldView *view = [[class alloc] initWithFrame:frame];
    view->name = name;
    view->calls = calls;
    return view;
}

/* As AppKit: also a view which overrides only one of the methods -setFrame: calls hears of every new frame from the
   layout, of the origin before the size, of both when only one of them is new */
static void test_layout_calls_an_overridden_set_frame_size_or_origin(void) {
    NSMutableString *calls = [NSMutableString string];
    NSWindow *window = resizable_window(300, 200);
    CRSizeToldView *size = size_told_view([CRSizeToldView class], @"a", calls, NSZeroRect);
    CRSizeToldView *both = size_told_view([CRBothToldView class], @"b", calls, NSZeroRect);
    CROriginToldView *origin = [[CROriginToldView alloc] initWithFrame:NSZeroRect];
    size->filling = plain(5, 5);
    [size addSubview:size->filling];
    NSMutableArray<NSLayoutConstraint *> *lefts = [NSMutableArray array];
    for (NSView *view in @[ size, both, origin ]) {
        [window.contentView addSubview:view];
        [lefts addObject:place_across(view, 30)];
    }
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_FRAME(size, 10, 160, 280, 30);
    ASSERT_TRUE(NSEqualSizes(size->last, size.frame.size));
    ASSERT_FRAME(size->filling, 0, 0, 280, 30);
    origin->calls = calls;
    [calls setString:@""];
    lefts[0].constant = 20;
    pump();
    ASSERT_STR_EQ(calls.UTF8String, "as ");
    ASSERT_DOUBLE_EQ(size->last.width, 270, 0.5);
    ASSERT_FRAME(size->filling, 0, 0, 270, 30);
    [calls setString:@""];
    lefts[1].constant = 20;
    pump();
    ASSERT_STR_EQ(calls.UTF8String, "bo bs ");
    [calls setString:@""];
    lefts[2].constant = 20;
    pump();
    ASSERT_STR_EQ(calls.UTF8String, "o ");
    ASSERT_DOUBLE_EQ(origin->last.x, 20, 0.5);
    ASSERT_DOUBLE_EQ(origin->last.y, 160, 0.5);
    /* nothing new */
    [calls setString:@""];
    window.contentView.needsLayout = YES;
    pump();
    ASSERT_STR_EQ(calls.UTF8String, "");
    /* the origin alone: the window is higher */
    [window setContentSize:NSMakeSize(300, 240)];
    pump();
    ASSERT_STR_EQ(calls.UTF8String, "as bo bs o ");
    ASSERT_FRAME(size, 20, 200, 270, 30);
    /* also a hidden one */
    size.hidden = YES;
    lefts[0].constant = 30;
    pump();
    ASSERT_DOUBLE_EQ(size->last.width, 260, 0.5);
    [window close];

    /* a mask, and the document of a scroll view */
    window = resizable_window(300, 200);
    CRSizeToldView *wide = size_told_view([CRBothToldView class], @"w", calls, NSMakeRect(10, 10, 100, 50));
    wide.autoresizingMask = NSViewWidthSizable;
    [window.contentView addSubview:wide];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 80, 300, 100)];
    scroll.autoresizingMask = NSViewWidthSizable;
    CRSizeToldView *document = size_told_view([CRSizeToldView class], @"d", calls, NSMakeRect(0, 0, 300, 100));
    document.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = document;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    pump();
    [calls setString:@""];
    [window setContentSize:NSMakeSize(400, 200)];
    pump();
    ASSERT_FRAME(wide, 10, 10, 200, 50);
    ASSERT_FRAME(document, 0, 0, 400, 100);
    ASSERT_TRUE([calls rangeOfString:@"wo ws "].length > 0);
    ASSERT_TRUE(NSEqualSizes(wide->last, wide.frame.size));
    ASSERT_TRUE(NSEqualSizes(document->last, document.frame.size));
    /* at rest */
    [calls setString:@""];
    pump();
    ASSERT_STR_EQ(calls.UTF8String, "");
    [window close];
}

/* What the override does counts: another frame than the one from the layout, none, or a frame for a subview */
static void test_layout_keeps_what_an_overridden_set_frame_does(void) {
    NSWindow *window = resizable_window(300, 200);
    CRFrameToldView *narrow = told_view(@"", nil), *still = told_view(@"", nil), *around = told_view(@"", nil);
    narrow->narrower = 20;
    still->refuses = YES;
    NSView *filling = plain(5, 5);
    [around addSubview:filling];
    around->filling = filling;
    for (NSView *view in @[ narrow, still, around ]) [window.contentView addSubview:view];
    place_across(narrow, 20);
    place_across(still, 30);
    NSLayoutConstraint *left = place_across(around, 40);
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_FRAME(narrow, 10, 170, 260, 20);
    NSRect real = [narrow convertRect:narrow.bounds toView:nil];
    ASSERT_DOUBLE_EQ(real.origin.x, 10, 1.0);
    ASSERT_DOUBLE_EQ(real.origin.y, 170, 1.0);
    ASSERT_DOUBLE_EQ(real.size.width, 260, 1.0);
    ASSERT_TRUE(NSEqualRects(still.frame, NSZeroRect));
    ASSERT_FRAME(filling, 0, 0, 280, 40);
    left.constant = 50;
    pump();
    ASSERT_FRAME(around, 50, 150, 240, 40);
    ASSERT_FRAME(filling, 0, 0, 240, 40);
    real = [filling convertRect:filling.bounds toView:nil];
    ASSERT_DOUBLE_EQ(real.origin.x, 50, 1.0);
    ASSERT_DOUBLE_EQ(real.size.width, 240, 1.0);
    /* (the frame of the layout stays the one asked for) */
    int before = narrow->frames;
    pump();
    ASSERT_EQ(narrow->frames, before);
    [window setContentSize:NSMakeSize(400, 200)];
    pump();
    ASSERT_FRAME(narrow, 10, 170, 360, 20);
    ASSERT_FRAME(filling, 0, 0, 340, 40);
    [window close];
}

/* The bounds follow a new frame size at once */
static void test_bounds_follow_the_frame_at_once(void) {
    NSWindow *window = resizable_window(300, 200);
    NSView *view = plain(100, 80);
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_DOUBLE_EQ(view.bounds.size.width, 100, 0.5);
    view.frameSize = NSMakeSize(150, 60);
    ASSERT_DOUBLE_EQ(view.bounds.size.width, 150, 0.5);
    ASSERT_DOUBLE_EQ(view.bounds.size.height, 60, 0.5);
    view.frame = NSMakeRect(0, 0, 120, 70);
    ASSERT_DOUBLE_EQ(view.bounds.size.width, 120, 0.5);
    pump();
    ASSERT_DOUBLE_EQ(view.bounds.size.width, 120, 0.5);
    ASSERT_DOUBLE_EQ(view.bounds.size.height, 70, 0.5);
    [window close];
}

/* A frame which the program sets in a superview which the window has resized is that frame: the autoresizing mask's
   share of the resize is not applied a second time (also to a view added after the resize) */
static void test_autoresizing_applies_once_to_a_set_frame(void) {
    NSWindow *window = resizable_window(200, 100);
    NSView *content = window.contentView;
    NSView *wide = [[NSView alloc] initWithFrame:NSMakeRect(10, 10, 100, 30)];
    wide.autoresizingMask = NSViewWidthSizable;
    NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(10, 50, 50, 20)];
    right.autoresizingMask = NSViewMinXMargin;
    [content addSubview:wide];
    [content addSubview:right];
    [window makeKeyAndOrderFront:nil];
    pump();
    [window setContentSize:NSMakeSize(300, 100)];
    pump();
    ASSERT_FRAME(wide, 10, 10, 200, 30);
    ASSERT_FRAME(right, 110, 50, 50, 20);

    right.frameOrigin = NSMakePoint(120, 50);
    wide.frameSize = NSMakeSize(210, 30);
    NSView *late = [[NSView alloc] initWithFrame:NSMakeRect(0, 80, 300, 10)];
    late.autoresizingMask = NSViewWidthSizable;
    [content addSubview:late];
    ASSERT_FRAME(right, 120, 50, 50, 20);
    pump();
    ASSERT_FRAME(right, 120, 50, 50, 20);
    ASSERT_FRAME(wide, 10, 10, 210, 30);
    ASSERT_FRAME(late, 0, 80, 300, 10);
    wide.frame = wide.frame;
    pump();
    ASSERT_FRAME(wide, 10, 10, 210, 30);

    [window setContentSize:NSMakeSize(200, 100)];
    pump();
    ASSERT_FRAME(right, 20, 50, 50, 20);
    ASSERT_FRAME(wide, 10, 10, 110, 30);
    ASSERT_FRAME(late, 0, 80, 200, 10);
    [window close];
}

/* The parts of an axis which may change keep their proportion when the superview grows from 100 x 100 to 200 x 200:
   resized by the program, and by the layout of a window */
static void test_masks_share_the_change_in_proportion(void) {
    const NSUInteger left = NSViewMinXMargin, right = NSViewMaxXMargin, width = NSViewWidthSizable;
    const NSUInteger low = NSViewMinYMargin, high = NSViewMaxYMargin, height = NSViewHeightSizable;
    const struct { NSUInteger mask; NSRect frame, grown; } cases[] = {
        { left | right, { { 10, 20 }, { 30, 40 } }, { { 24, 20 }, { 30, 40 } } },
        { left | width, { { 10, 20 }, { 30, 40 } }, { { 35, 20 }, { 105, 40 } } },
        { width | right, { { 10, 20 }, { 30, 40 } }, { { 10, 20 }, { 63, 40 } } },
        { left | width | right, { { 10, 20 }, { 30, 40 } }, { { 20, 20 }, { 60, 40 } } },
        { low | high, { { 10, 20 }, { 30, 40 } }, { { 10, 53 }, { 30, 40 } } },
        { height | low | width, { { 10, 20 }, { 30, 40 } }, { { 10, 53 }, { 130, 107 } } },
        /* a view which fills the superview: its margins take the same, or stay 0 if it takes the change itself */
        { left | right, { { 0, 0 }, { 100, 100 } }, { { 50, 0 }, { 100, 100 } } },
        { left | width | right, { { 0, 0 }, { 100, 100 } }, { { 0, 0 }, { 200, 100 } } },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSRect want = cases[i].grown;
        NSView *parent = plain(100, 100), *view = [[NSView alloc] initWithFrame:cases[i].frame];
        view.autoresizingMask = cases[i].mask;
        [parent addSubview:view];
        parent.frameSize = NSMakeSize(200, 200);
        ASSERT_FRAME(view, want.origin.x, want.origin.y, want.size.width, want.size.height);
        parent.frameSize = NSMakeSize(100, 100);
        ASSERT_FRAME(view, cases[i].frame.origin.x, cases[i].frame.origin.y, cases[i].frame.size.width,
                     cases[i].frame.size.height);

        NSWindow *window = resizable_window(300, 300);
        NSView *placed = plain(100, 100);
        placed.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        view = [[NSView alloc] initWithFrame:cases[i].frame];
        view.autoresizingMask = cases[i].mask;
        [placed addSubview:view];
        [window.contentView addSubview:placed];
        [window makeKeyAndOrderFront:nil];
        pump();
        [window setContentSize:NSMakeSize(400, 400)];
        pump();
        ASSERT_FRAME(placed, 0, 0, 200, 200);
        ASSERT_FRAME(view, want.origin.x, want.origin.y, want.size.width, want.size.height);
        [window close];
    }

    /* a margin which shares the change does not become negative, one which takes all of it does */
    NSView *parent = plain(100, 100);
    NSView *both = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
    NSView *one = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 30, 40)];
    both.autoresizingMask = left | right;
    one.autoresizingMask = left;
    [parent addSubview:both];
    [parent addSubview:one];
    parent.frameSize = NSMakeSize(20, 100);
    ASSERT_FRAME(both, 0, 20, 30, 40);
    ASSERT_FRAME(one, -70, 20, 30, 40);
}

#ifndef __APPLE__
/* The least time, of 5 times, for the layout of 200 views in one, placed by masks or by constraints */
static double layout_time(BOOL masks) {
    NSView *root = plain(800, 600);
    for (int i = 0; i < 200; i++) {
        NSRect frame = NSMakeRect(i % 20 * 40, i / 20 * 25, 38, 22);
        NSView *view = [[NSView alloc] initWithFrame:frame];
        [root addSubview:view];
        if (masks) {
            view.autoresizingMask = i % 2 ? NSViewWidthSizable : NSViewMinXMargin | NSViewMinYMargin;
            continue;
        }
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:frame.origin.x],
            [view.topAnchor constraintEqualToAnchor:root.topAnchor constant:frame.origin.y],
            [view.widthAnchor constraintEqualToConstant:38],
            [view.heightAnchor constraintEqualToConstant:22],
        ]];
    }
    double least = 0;
    for (int i = 0; i < 5; i++) {
        struct timespec from, to;
        clock_gettime(CLOCK_MONOTONIC, &from);
        _CRViewLayoutAllocate(root, [root _peer], 800 + i, 600 + i);
        clock_gettime(CLOCK_MONOTONIC, &to);
        double ms = (double)(to.tv_sec - from.tv_sec) * 1e3 + (double)(to.tv_nsec - from.tv_nsec) / 1e6;
        if (i == 0 || ms < least) least = ms;
    }
    return least;
}

/* Masks take about as long as constraints (once ten times as long). The limit leaves room for a busy computer. */
static void test_masks_are_as_fast_as_constraints(void) {
    double masks = layout_time(YES), constraints = layout_time(NO);
    if (masks > 5 * constraints) printf("masks %.2f ms, constraints %.2f ms\n", masks, constraints);
    ASSERT_TRUE(masks <= 5 * constraints);
}
#endif

/* A view which goes from one superview to another keeps the frame it has at that time, not the one it had before its old
   superview was resized; what is in it keeps its frame as well */
static void test_moved_view_keeps_its_frame(void) {
    NSWindow *window = resizable_window(200, 200);
    NSView *content = window.contentView;
    NSView *other = plain(250, 80);
    [content addSubview:other];
    NSView *wide = [[NSView alloc] initWithFrame:NSMakeRect(10, 100, 100, 30)];
    wide.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(5, 5, 50, 10)];
    inner.autoresizingMask = NSViewWidthSizable;
    [wide addSubview:inner];
    [content addSubview:wide];
    [window makeKeyAndOrderFront:nil];
    pump();
    [window setContentSize:NSMakeSize(300, 220)];
    pump();
    ASSERT_FRAME(wide, 10, 120, 200, 30);
    ASSERT_FRAME(inner, 5, 5, 150, 10);

    /* into a superview which was not resized, by -addSubview: alone */
    [other addSubview:wide];
    ASSERT_FRAME(wide, 10, 120, 200, 30);
    pump();
    ASSERT_FRAME(wide, 10, 120, 200, 30);
    ASSERT_FRAME(inner, 5, 5, 150, 10);
    other.frameSize = NSMakeSize(280, 90);
    pump();
    ASSERT_FRAME(wide, 10, 130, 230, 30);
    ASSERT_FRAME(inner, 5, 5, 180, 10);

    /* and back into the one which the window resized */
    [wide removeFromSuperview];
    ASSERT_FRAME(wide, 10, 130, 230, 30);
    [content addSubview:wide];
    pump();
    ASSERT_FRAME(wide, 10, 130, 230, 30);
    ASSERT_FRAME(inner, 5, 5, 180, 10);
    [window setContentSize:NSMakeSize(200, 200)];
    pump();
    ASSERT_FRAME(wide, 10, 110, 130, 30);
    ASSERT_FRAME(inner, 5, 5, 80, 10);
    [window close];
}

/* A hidden view has the frame which its constraints or its mask give it, and so have the views in it (the frames are
   those of macOS). It does not show, and is not hit. */
static void test_hidden_views_have_their_frame(void) {
    NSWindow *window = resizable_window(400, 200);
    NSView *content = window.contentView;
    NSView *hidden = plain(0, 0), *inner = plain(0, 0), *text = label(@"Hidden label"), *seen = label(@"Hidden label");
    for (NSView *view in @[ hidden, inner, text, seen ]) view.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *framed = [[NSView alloc] initWithFrame:NSMakeRect(300, 10, 40, 40)];
    framed.autoresizingMask = NSViewMinXMargin;
    hidden.hidden = text.hidden = framed.hidden = YES;
    [hidden addSubview:inner];
    for (NSView *view in @[ hidden, text, seen, framed ]) [content addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [hidden.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [hidden.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
        [hidden.widthAnchor constraintEqualToConstant:60],
        [hidden.heightAnchor constraintEqualToConstant:30],
        [inner.leadingAnchor constraintEqualToAnchor:hidden.leadingAnchor constant:5],
        [inner.trailingAnchor constraintEqualToAnchor:hidden.trailingAnchor constant:-5],
        [inner.topAnchor constraintEqualToAnchor:hidden.topAnchor constant:4],
        [inner.heightAnchor constraintEqualToConstant:10],
        [text.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-10],
        [text.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
        [seen.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-10],
        [seen.topAnchor constraintEqualToAnchor:content.topAnchor constant:60],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_FRAME(hidden, 20, 160, 60, 30);
    ASSERT_DOUBLE_EQ(hidden.bounds.size.width, 60, 0.5);
    ASSERT_FRAME(inner, 5, 16, 50, 10);
    ASSERT_FRAME(framed, 300, 10, 40, 40);
    /* a control has its own size, as the same one which shows (nearly: a toolkit may measure a widget a little
       differently before it is in a window) */
    NSRect like = seen.frame;
    ASSERT_TRUE(like.size.width > 20);
    ASSERT_DOUBLE_EQ(text.frame.origin.x, like.origin.x, 3.0);
    ASSERT_DOUBLE_EQ(text.frame.origin.y, like.origin.y + 50, 3.0);
    ASSERT_DOUBLE_EQ(NSMaxX(text.frame), NSMaxX(like), 1.0);
    ASSERT_DOUBLE_EQ(text.frame.size.height, like.size.height, 3.0);
    ASSERT_TRUE([content hitTest:NSMakePoint(30, 170)] == content);

    [window setContentSize:NSMakeSize(500, 260)];
    pump();
    ASSERT_FRAME(hidden, 20, 220, 60, 30);
    ASSERT_FRAME(framed, 400, 10, 40, 40);

    /* shown it is there, hidden again it stays there */
    hidden.hidden = text.hidden = NO;
    pump();
    ASSERT_FRAME(hidden, 20, 220, 60, 30);
    ASSERT_TRUE([content hitTest:NSMakePoint(30, 240)] == inner);
    like = seen.frame;
    ASSERT_FRAME(text, like.origin.x, like.origin.y + 50, like.size.width, like.size.height);
    hidden.hidden = text.hidden = YES;
    pump();
    ASSERT_FRAME(hidden, 20, 220, 60, 30);
    ASSERT_FRAME(text, like.origin.x, like.origin.y + 50, like.size.width, like.size.height);
    [window close];
}

/* `middle` between two labels, the last one beside and below it; the window is as large as they need */
static NSWindow *window_around(NSView *middle, NSView *last) {
    NSWindow *window = resizable_window(60, 60);
    NSView *content = window.contentView, *first = label(@"A");
    for (NSView *view in @[ first, middle, last ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [first.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10],
        [first.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
        [middle.leadingAnchor constraintEqualToAnchor:first.trailingAnchor constant:10],
        [middle.topAnchor constraintEqualToAnchor:first.topAnchor],
        [last.leadingAnchor constraintEqualToAnchor:middle.trailingAnchor constant:10],
        [last.topAnchor constraintEqualToAnchor:middle.bottomAnchor constant:5],
        [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:last.trailingAnchor constant:10],
        [content.bottomAnchor constraintGreaterThanOrEqualToAnchor:last.bottomAnchor constant:10],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* A hidden view which is not in a stack view keeps its room: its neighbours stay, and its window needs the same size */
static void test_hidden_views_keep_their_room(void) {
    NSTextField *wraps = [NSTextField wrappingLabelWithString:@"several words which wrap at a small width"];
    [wraps.widthAnchor constraintEqualToConstant:80].active = YES;
    NSView *box = plain(0, 0), *inner = label(@"Inner text");
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:5],
        [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-5],
        [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:5],
        [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-5],
    ]];
    NSView *stack = stack_of(@[ label(@"One"), label(@"Two") ], NO, NSStackViewDistributionFill);
    for (NSView *middle in @[ label(@"Some text"), button(@"A button"), wraps, box, stack ]) {
        NSView *last = label(@"B");
        NSWindow *window = window_around(middle, last);
        NSRect frame = middle.frame, at = last.frame;
        NSSize fits = window.contentView.fittingSize;
        ASSERT_TRUE(at.origin.x > 40);
        middle.hidden = YES;
        pump();
        ASSERT_FRAME(middle, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height);
        ASSERT_FRAME(last, at.origin.x, at.origin.y, at.size.width, at.size.height);
        ASSERT_DOUBLE_EQ(window.contentView.fittingSize.width, fits.width, 1.0);
        ASSERT_DOUBLE_EQ(window.contentView.fittingSize.height, fits.height, 1.0);
        middle.hidden = NO;
        pump();
        ASSERT_FRAME(last, at.origin.x, at.origin.y, at.size.width, at.size.height);
        [window close];
    }
}

/* The room of a hidden control follows what changes its size, as if it showed */
static void test_the_room_of_a_hidden_control_follows_its_content(void) {
    NSTextField *text = label(@"Text");
    NSButton *push = button(@"Push");
    NSTextField *wraps = [NSTextField wrappingLabelWithString:@"Short"];
    [wraps.widthAnchor constraintEqualToConstant:80].active = YES;
    NSArray<NSView *> *views = @[ text, push, wraps ];
    for (NSUInteger i = 0; i < views.count; i++) {
        NSView *middle = views[i], *last = label(@"B");
        NSWindow *window = window_around(middle, last);
        /* (room enough: the window need not grow) */
        [window setContentSize:NSMakeSize(500, 200)];
        pump();
        CGFloat x = last.frame.origin.x, height = middle.frame.size.height;
        middle.hidden = YES;
        pump();
        if (i == 0) text.stringValue = @"A much longer text than before";
        if (i == 1) push.title = @"A much longer title than before";
        if (i == 2) wraps.stringValue = @"Several words which wrap at a small width";
        pump();
        if (i < 2) ASSERT_TRUE(last.frame.origin.x > x + 60);
        else ASSERT_TRUE(middle.frame.size.height > height + 10);
        /* shown it is no larger */
        NSRect frame = middle.frame, at = last.frame;
        middle.hidden = NO;
        pump();
        ASSERT_DOUBLE_EQ(middle.frame.size.width, frame.size.width, 1.0);
        ASSERT_DOUBLE_EQ(middle.frame.size.height, frame.size.height, 1.0);
        ASSERT_DOUBLE_EQ(last.frame.origin.x, at.origin.x, 1.0);
        [window close];
    }
}

/* What is in a hidden view of a stack view takes no room either; in a stack which does not detach them, all keep it, and
   so does a hidden view which is in a view of the stack */
static void test_the_stack_says_whether_hidden_views_keep_their_room(void) {
    for (int detaches = 0; detaches < 2; detaches++) {
        NSView *box = plain(0, 0), *inner = label(@"Inner text"), *last = label(@"Last");
        inner.translatesAutoresizingMaskIntoConstraints = NO;
        [box addSubview:inner];
        [NSLayoutConstraint activateConstraints:@[
            [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
            [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
            [inner.topAnchor constraintEqualToAnchor:box.topAnchor],
            [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
        ]];
        NSStackView *stack = stack_of(@[ box, last ], NO, NSStackViewDistributionFill);
        stack.detachesHiddenViews = detaches;
        CGFloat both = stack.fittingSize.width;
        inner.hidden = YES;
        ASSERT_DOUBLE_EQ(stack.fittingSize.width, both, 3.0);
        inner.hidden = NO;
        box.hidden = YES;
        if (detaches) ASSERT_TRUE(stack.fittingSize.width < both - 20);
        else ASSERT_DOUBLE_EQ(stack.fittingSize.width, both, 3.0);
    }
}

/* A stack view leaves a hidden view out: it takes no room between the others, nor in the size of the stack */
static void test_hidden_views_take_no_room_in_a_stack(void) {
    NSView *root = plain(400, 200);
    NSView *one = plain(0, 0), *two = plain(0, 0), *three = plain(0, 0);
    NSStackView *stack = stack_of(@[ one, two, three ], NO, NSStackViewDistributionFill);
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:stack];
    for (NSView *view in @[ one, two, three ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [view.widthAnchor constraintEqualToConstant:30].active = YES;
        [view.heightAnchor constraintEqualToConstant:20].active = YES;
    }
    two.hidden = YES;
    [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20].active = YES;
    [stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-10].active = YES;
    NSWindow *window = show(root, 400, 200);
    ASSERT_FRAME(stack, 20, 10, 68, 20);
    ASSERT_FRAME(one, 0, 0, 30, 20);
    ASSERT_FRAME(two, 0, 0, 30, 20);
    ASSERT_FRAME(three, 38, 0, 30, 20);
    two.hidden = NO;
    pump();
    ASSERT_FRAME(stack, 20, 10, 106, 20);
    ASSERT_FRAME(two, 38, 0, 30, 20);
    ASSERT_FRAME(three, 76, 0, 30, 20);
    two.hidden = YES;
    pump();
    ASSERT_FRAME(stack, 20, 10, 68, 20);
    ASSERT_FRAME(three, 38, 0, 30, 20);
    [window close];
}

/* A superview which does not autoresize its subviews leaves their frames as they are when it is resized */
static void test_autoresizes_subviews_off(void) {
    NSWindow *window = resizable_window(200, 100);
    NSView *content = window.contentView;
    content.autoresizesSubviews = NO;
    NSView *wide = [[NSView alloc] initWithFrame:NSMakeRect(10, 10, 100, 30)];
    wide.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [content addSubview:wide];
    [window makeKeyAndOrderFront:nil];
    pump();
    [window setContentSize:NSMakeSize(300, 150)];
    pump();
    ASSERT_FRAME(wide, 10, 10, 100, 30);
    content.autoresizesSubviews = YES;
    [window close];
}

static NSSplitViewItem *split_item(CGFloat width) {
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = plain(width, 100);
    return [NSSplitViewItem splitViewItemWithViewController:controller];
}

/* Where the panes are along a split view with vertical dividers of one point: start and size, in their order */
static BOOL panes_are(NSSplitView *split, NSArray<NSView *> *views, const CGFloat *sizes) {
    NSArray<NSView *> *arranged = split.arrangedSubviews;
    if (arranged.count != views.count) return NO;
    CGFloat at = 0;
    BOOL same = YES;
    for (NSUInteger i = 0; i < views.count; i++) {
        NSRect f = views[i].frame;
        CGFloat start = split.isVertical ? f.origin.x : f.origin.y, size = split.isVertical ? f.size.width : f.size.height;
        if (arranged[i] != views[i] || fabs(start - at) > 1.0 || fabs(size - sizes[i]) > 1.0) {
            fprintf(stderr, "    pane %d: at %g, size %g, expected %g, %g\n", (int)i, start, size, at, sizes[i]);
            same = NO;
        }
        at += sizes[i] + split.dividerThickness;
    }
    return same;
}

/* -addSubview:positioned:relativeTo: changes the order of the panes, as on macOS: a pane takes its size with it (the
   dividers follow), the holding priorities stay with the places. (macOS places the panes with the next
   -adjustSubviews.) */
static void test_split_view_panes_follow_the_order_of_the_subviews(void) {
    for (int vertical = 0; vertical < 2; vertical++) {
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
        split.vertical = vertical;
        split.dividerStyle = NSSplitViewDividerStyleThin;
        NSView *a = plain(100, 100), *b = plain(200, 200), *c = plain(300, 300);
        for (NSView *view in @[ a, b, c ]) [split addSubview:view];
        for (int i = 0; i < 3; i++) [split setHoldingPriority:251 + i forSubviewAtIndex:i];
        NSWindow *window = show(split, 602, 602);
        ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 200, 300 }));

        [split addSubview:c positioned:NSWindowBelow relativeTo:a];
        [split adjustSubviews];
        pump();
        ASSERT_TRUE(panes_are(split, @[ c, a, b ], (CGFloat[]){ 300, 100, 200 }));
        for (int i = 0; i < 3; i++) ASSERT_DOUBLE_EQ([split holdingPriorityForSubviewAtIndex:i], 251 + i, 0);
        [split addSubview:a positioned:NSWindowAbove relativeTo:nil];
        [split adjustSubviews];
        pump();
        ASSERT_TRUE(panes_are(split, @[ c, b, a ], (CGFloat[]){ 300, 200, 100 }));
        [split setPosition:120 ofDividerAtIndex:0];
        [split adjustSubviews];
        pump();
        ASSERT_DOUBLE_EQ(vertical ? c.frame.size.width : c.frame.size.height, 120, 1.0);
        /* a new view goes between the others */
        NSView *n = plain(50, 50);
        [split addSubview:n positioned:NSWindowBelow relativeTo:b];
        ASSERT_EQ([split.arrangedSubviews indexOfObject:n], 1);
        [window close];
    }
}

/* Panes which the program arranges itself stay, whatever the order of the subviews; those of a controller are its items */
static void test_split_view_arranged_panes_keep_their_order(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.arrangesAllSubviews = NO;
    NSView *a = plain(100, 100), *b = plain(200, 100), *c = plain(300, 100);
    for (NSView *view in @[ a, b, c ]) [split addArrangedSubview:view];
    NSWindow *window = show(split, 602, 100);
    [split addSubview:c positioned:NSWindowBelow relativeTo:a];
    [split adjustSubviews];
    pump();
    ASSERT_TRUE(split.subviews[0] == c);
    ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 200, 300 }));
    [window close];

    NSSplitViewController *controller = [[NSSplitViewController alloc] init];
    NSSplitViewItem *first = split_item(100), *second = split_item(200);
    controller.splitViewItems = @[ first, second ];
    split = controller.splitView;
    ASSERT_TRUE(!split.arrangesAllSubviews);
    window = show(controller.view, 301, 100);
    NSArray<NSView *> *panes = split.arrangedSubviews;
    [split setPosition:100 ofDividerAtIndex:0];
    pump();
    [split addSubview:second.viewController.view positioned:NSWindowBelow relativeTo:nil];
    pump();
    ASSERT_TRUE([split.arrangedSubviews isEqualToArray:panes]);
    ASSERT_TRUE(controller.splitViewItems[0] == first && controller.splitViewItems[1] == second);
    ASSERT_DOUBLE_EQ(panes[0].frame.size.width, 100, 1.0);
    ASSERT_DOUBLE_EQ(panes[1].frame.origin.x, 101, 1.0);
    /* a subview which is not an item's is no pane */
    [split addSubview:plain(50, 50)];
    ASSERT_EQ(split.arrangedSubviews.count, 2);
    [window close];
}

/* A view which is arranged already moves to the index, which counts without it; its size goes with it, the holding
   priorities stay with the places. The order of the subviews follows only while all of them are arranged. */
static void test_split_view_insert_moves_an_arranged_view(void) {
    for (int all = 0; all < 2; all++) {
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
        split.vertical = YES;
        split.dividerStyle = NSSplitViewDividerStyleThin;
        split.arrangesAllSubviews = all;
        NSView *a = plain(100, 100), *b = plain(200, 100), *c = plain(300, 100);
        for (NSView *view in @[ a, b, c ]) [split addArrangedSubview:view];
        for (int i = 0; i < 3; i++) [split setHoldingPriority:251 + i forSubviewAtIndex:i];
        NSWindow *window = show(split, 602, 100);
        NSArray<NSView *> *added = @[ a, b, c ];

        [split insertArrangedSubview:c atIndex:0];
        [split adjustSubviews];
        pump();
        ASSERT_TRUE(panes_are(split, @[ c, a, b ], (CGFloat[]){ 300, 100, 200 }));
        ASSERT_TRUE([split.subviews isEqualToArray:all ? split.arrangedSubviews : added]);
        [split insertArrangedSubview:c atIndex:1];
        [split adjustSubviews];
        pump();
        ASSERT_TRUE(panes_are(split, @[ a, c, b ], (CGFloat[]){ 100, 300, 200 }));
        [split insertArrangedSubview:c atIndex:1]; /* where it is */
        ASSERT_TRUE([split.arrangedSubviews isEqualToArray:@[ a, c, b ]]);
        [split insertArrangedSubview:a atIndex:3];
        [split adjustSubviews];
        pump();
        ASSERT_TRUE(panes_are(split, @[ c, b, a ], (CGFloat[]){ 300, 200, 100 }));
        [split addArrangedSubview:c]; /* to the end */
        ASSERT_TRUE([split.arrangedSubviews isEqualToArray:@[ b, a, c ]]);
        ASSERT_TRUE([split.subviews isEqualToArray:all ? split.arrangedSubviews : added]);
        for (int i = 0; i < 3; i++) ASSERT_DOUBLE_EQ([split holdingPriorityForSubviewAtIndex:i], 251 + i, 0);
        /* a new view: a move after it keeps its place */
        NSView *n = plain(50, 100);
        [split insertArrangedSubview:n atIndex:0];
        ASSERT_TRUE(split.subviews[all ? 0 : 3] == n);
        [split insertArrangedSubview:c atIndex:1];
        ASSERT_TRUE([split.arrangedSubviews isEqualToArray:@[ n, c, b, a ]]);
        [window close];
    }
}

/* While all subviews are arranged, a view which is taken out of the panes leaves the split view too, else it stays */
static void test_split_view_remove_takes_the_view_out(void) {
    for (int all = 0; all < 2; all++) {
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
        split.vertical = YES;
        split.arrangesAllSubviews = all;
        NSView *a = plain(100, 100), *b = plain(200, 100), *stranger = plain(10, 10), *home = plain(10, 10);
        [split addArrangedSubview:a];
        [split addArrangedSubview:b];
        [home addSubview:stranger];
        NSWindow *window = show(split, 602, 100);
        [split removeArrangedSubview:a];
        ASSERT_TRUE(a.superview == (all ? nil : split));
        ASSERT_TRUE([split.arrangedSubviews isEqualToArray:@[ b ]]);
        ASSERT_EQ(split.subviews.count, all ? 1 : 2);
        if (all) {
            [split removeArrangedSubview:stranger];
            [split removeArrangedSubview:a]; /* once more */
            ASSERT_TRUE(stranger.superview == home);
        }
        [split addArrangedSubview:a];
        ASSERT_TRUE([split.arrangedSubviews isEqualToArray:@[ b, a ]]);
        ASSERT_TRUE(a.superview == split);
        [window close];
    }
}

@interface CRLayoutNarrowLimits : NSObject <NSSplitViewDelegate>
@end
@implementation CRLayoutNarrowLimits
- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index {
    (void)split; (void)index;
    return proposed + 30;
}
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index {
    (void)split; (void)index;
    return proposed - 40;
}
@end

static BOOL divider_goes(NSSplitView *split, NSInteger index, CGFloat from, CGFloat to) {
    CGFloat least = [split minPossiblePositionOfDividerAtIndex:index], most = [split maxPossiblePositionOfDividerAtIndex:index];
    if (fabs(least - from) <= 0.5 && fabs(most - to) <= 0.5) return YES;
    fprintf(stderr, "    divider %d goes from %g to %g, expected %g to %g\n", (int)index, least, most, from, to);
    return NO;
}

/* Between the start of the pane before the divider and the end of the one after it; the delegate does not matter, and a
   hidden pane counts with the frame it had */
static void test_split_view_possible_positions(void) {
    const NSSplitViewDividerStyle styles[] = { NSSplitViewDividerStyleThin, NSSplitViewDividerStyleThick,
                                               NSSplitViewDividerStylePaneSplitter };
    for (int i = 0; i < 6; i++) {
        BOOL vertical = i < 3;
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
        split.vertical = vertical;
        split.dividerStyle = styles[i % 3];
        CGFloat t = split.dividerThickness, total = 600 + 2 * t;
        for (int k = 1; k < 4; k++) [split addArrangedSubview:vertical ? plain(100 * k, 100) : plain(100, 100 * k)];
        CRLayoutNarrowLimits *limits = [[CRLayoutNarrowLimits alloc] init];
        split.delegate = limits;
        NSWindow *window = show(split, vertical ? total : 200, vertical ? 200 : total);
        ASSERT_TRUE(divider_goes(split, 0, 0, 300));
        ASSERT_TRUE(divider_goes(split, 1, 100 + t, total - t));
        ASSERT_TRUE(divider_goes(split, 2, -1, -1));
        ASSERT_TRUE(divider_goes(split, -1, -1, -1));
        [split setPosition:150 ofDividerAtIndex:0];
        ASSERT_TRUE(divider_goes(split, 0, 0, 300));
        ASSERT_TRUE(divider_goes(split, 1, 150 + t, total - t));
        for (int k = 0; k < 3; k++) {
            NSView *hidden = split.arrangedSubviews[(NSUInteger)k];
            hidden.hidden = YES;
            [split adjustSubviews];
            pump();
            for (int d = 0; d < 2; d++) {
                NSRect before = split.arrangedSubviews[(NSUInteger)d].frame, after = split.arrangedSubviews[(NSUInteger)d + 1].frame;
                ASSERT_TRUE(divider_goes(split, d, vertical ? NSMinX(before) : NSMinY(before),
                                         (vertical ? NSMaxX(after) : NSMaxY(after)) - t));
            }
            hidden.hidden = NO;
            [split adjustSubviews];
            pump();
        }
        split.delegate = nil;
        [window close];
    }
}

/* The alignment of a stack turns with it, and an alignment of the other axis turns the stack. Width and Height read back
   as none; the baselines stay. */
static void test_stack_alignment_belongs_to_the_orientation(void) {
    enum { none = 0, left, right, top, bottom, leading, trailing, width, height, centerX, centerY, last, first };
    /* set; the alignment then and whether the stack is a column (-1: as before); and after it is made a row, a column */
    const struct { int set, reads, column, row, turned; } cases[] = {
        { none, none, -1, none, none },          { left, left, 1, top, left },
        { right, right, 1, bottom, right },      { top, top, 0, top, leading },
        { bottom, bottom, 0, bottom, trailing }, { leading, leading, 1, top, leading },
        { trailing, trailing, 1, bottom, trailing }, { width, none, -1, none, none },
        { height, none, -1, none, none },        { centerX, centerX, 1, centerY, centerX },
        { centerY, centerY, 0, centerY, centerX }, { last, last, 0, last, last },
        { first, first, 0, first, first },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        for (int column = 0; column < 2; column++) {
            for (int to = 0; to < 2; to++) {
                NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
                stack.orientation = column;
                stack.alignment = cases[i].set;
                ASSERT_EQ(stack.alignment, cases[i].reads);
                ASSERT_EQ(stack.orientation, cases[i].column < 0 ? column : cases[i].column);
                stack.orientation = to;
                ASSERT_EQ(stack.alignment, to ? cases[i].turned : cases[i].row);
            }
        }
    }

    NSView *a = plain(0, 0), *b = plain(0, 0);
    for (NSView *view in @[ a, b ]) {
        [view.widthAnchor constraintEqualToConstant:view == a ? 20 : 50].active = YES;
        [view.heightAnchor constraintEqualToConstant:view == a ? 20 : 50].active = YES;
    }
    NSStackView *stack = stack_of(@[ a, b ], NO, NSStackViewDistributionGravityAreas);
    stack.alignment = NSLayoutAttributeTrailing;
    NSWindow *window = show(stack, 200, 200);
    ASSERT_FRAME(a, 180, 180, 20, 20);
    ASSERT_FRAME(b, 150, 122, 50, 50);
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    pump();
    ASSERT_FRAME(a, 0, 0, 20, 20);
    ASSERT_FRAME(b, 28, 0, 50, 50);
    stack.alignment = NSLayoutAttributeHeight;
    pump();
    ASSERT_FRAME(a, 0, 0, 20, 20);
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    pump();
    ASSERT_FRAME(a, 180, 180, 20, 20);
    [window close];
}

#if !defined(_WIN32) && !defined(__APPLE__)
/* An index before the first or after the last place ends the program (on macOS it raises NSRangeException) */
static void test_split_view_insert_out_of_range(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
    NSView *a = plain(100, 100), *b = plain(100, 100), *n = plain(100, 100);
    [split addArrangedSubview:a];
    [split addArrangedSubview:b];
    const struct { NSView *view; NSInteger index; BOOL ends; } calls[] = {
        { n, 0, NO }, { n, 2, NO }, { n, 3, YES }, { n, -1, YES }, { a, 1, NO }, { a, 2, NO }, { a, 3, YES }, { a, -1, YES },
    };
    for (size_t i = 0; i < sizeof(calls) / sizeof(calls[0]); i++) {
        fflush(NULL);
        pid_t child = fork();
        if (child == 0) {
            fclose(stderr);
            [split insertArrangedSubview:calls[i].view atIndex:calls[i].index];
            _exit(0);
        }
        int status = 0;
        ASSERT_TRUE(child > 0 && waitpid(child, &status, 0) == child);
        if (calls[i].ends) ASSERT_TRUE(WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
        else ASSERT_TRUE(WIFEXITED(status) && WEXITSTATUS(status) == 0);
    }
}
#endif

static BOOL priorities_are(NSSplitView *split, NSArray<NSNumber *> *expected) {
    BOOL same = split.arrangedSubviews.count == expected.count;
    for (NSUInteger i = 0; i < split.arrangedSubviews.count; i++) {
        CGFloat got = [split holdingPriorityForSubviewAtIndex:(NSInteger)i];
        if (i >= expected.count || got != expected[i].doubleValue) {
            fprintf(stderr, "    priority %d is %g\n", (int)i, got);
            same = NO;
        }
    }
    return same;
}

/* The holding priorities belong to the places: a pane which replaces another one has its priority, and a new pane before
   others leaves theirs to the places (all as on macOS 27) */
static void test_split_view_holding_priorities_stay_with_the_places(void) {
    for (int all = 0; all < 2; all++) {
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
        split.vertical = YES;
        split.arrangesAllSubviews = all;
        for (int i = 0; i < 3; i++) [split addArrangedSubview:plain(100, 100)];
        for (int i = 0; i < 3; i++) [split setHoldingPriority:251 + i forSubviewAtIndex:i];
        [split.arrangedSubviews[1] removeFromSuperview];
        ASSERT_TRUE(priorities_are(split, @[ @251, @252 ]));
        [split insertArrangedSubview:plain(200, 100) atIndex:1];
        ASSERT_TRUE(priorities_are(split, @[ @251, @252, @253 ]));
        [split insertArrangedSubview:plain(50, 100) atIndex:0];
        ASSERT_TRUE(priorities_are(split, @[ @251, @252, @253, @250 ]));
        [split removeArrangedSubview:split.arrangedSubviews[0]];
        ASSERT_TRUE(priorities_are(split, @[ @251, @252, @253 ]));
        while (split.arrangedSubviews.count) [split.arrangedSubviews[0] removeFromSuperview];
        [split setHoldingPriority:270 forSubviewAtIndex:0]; /* no such pane */
        for (int i = 0; i < 3; i++) [split addArrangedSubview:plain(100, 100)];
        ASSERT_TRUE(priorities_are(split, @[ @251, @252, @253 ]));
    }

    /* those of a controller's items go with the items */
    NSSplitViewController *controller = [[NSSplitViewController alloc] init];
    NSArray<NSSplitViewItem *> *items = @[ split_item(100), split_item(100), split_item(100) ];
    for (int i = 0; i < 3; i++) items[(NSUInteger)i].holdingPriority = 251 + i;
    controller.splitViewItems = items;
    (void)controller.view; /* (AppKit has the panes only then) */
    ASSERT_TRUE(priorities_are(controller.splitView, @[ @251, @252, @253 ]));
    [controller removeSplitViewItem:items[0]];
    ASSERT_TRUE(priorities_are(controller.splitView, @[ @252, @253 ]));
    [controller addSplitViewItem:items[0]];
    ASSERT_TRUE(priorities_are(controller.splitView, @[ @252, @253, @251 ]));
}

/* A split view with vertical dividers of one point which fills a window of 602 x 100; the first pane holds its size */
static NSWindow *window_of_split(NSSplitView *split) {
    NSWindow *window = resizable_window(602, 100);
    NSView *content = window.contentView;
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:split];
    [NSLayoutConstraint activateConstraints:@[
        [split.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [split.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [split.topAnchor constraintEqualToAnchor:content.topAnchor],
        [split.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    [split setHoldingPriority:NSLayoutPriorityDefaultLow + 1 forSubviewAtIndex:0];
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

#define ASSERT_PANE(view, start_, width_) do { \
    ASSERT_DOUBLE_EQ((view).frame.origin.x, (start_), 1.0); \
    ASSERT_DOUBLE_EQ((view).frame.size.width, (width_), 1.0); \
} while (0)

/* A hidden pane is a collapsed one: the others take its room and that of its divider, and it has its size again when it
   is shown, with its share of what the window gained (the numbers are those of macOS 27) */
static void test_split_view_hidden_pane_gives_its_room(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
    split.vertical = YES;
    NSView *a = plain(100, 100), *b = plain(200, 100), *c = plain(300, 100);
    for (NSView *view in @[ a, b, c ]) [split addArrangedSubview:view];
    NSWindow *window = window_of_split(split);
    ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 200, 300 }));

    b.hidden = YES;
    ASSERT_TRUE([split isSubviewCollapsed:b]);
    pump();
    ASSERT_PANE(a, 0, 100);
    ASSERT_PANE(c, 102, 500);
    ASSERT_EQ(split.arrangedSubviews.count, 3);
    b.hidden = NO;
    ASSERT_TRUE(![split isSubviewCollapsed:b]);
    pump();
    ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 200, 300 }));

    b.hidden = YES;
    pump();
    [window setContentSize:NSMakeSize(802, 100)];
    pump();
    ASSERT_PANE(a, 0, 100);
    ASSERT_PANE(c, 102, 700);
    b.hidden = NO;
    pump();
    ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 280, 420 }));
    [window setContentSize:NSMakeSize(602, 100)];
    pump();
    ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 200, 300 }));

    a.hidden = YES; /* the first one: no divider is before the next */
    pump();
    ASSERT_PANE(b, 0, 240);
    ASSERT_PANE(c, 241, 361);
    a.hidden = NO;
    c.hidden = YES;
    pump();
    ASSERT_PANE(a, 0, 100);
    ASSERT_PANE(b, 101, 501);
    for (NSView *view in @[ a, b, c ]) view.hidden = YES;
    pump();
    for (NSView *view in @[ a, b, c ]) view.hidden = NO;
    pump();
    ASSERT_TRUE(panes_are(split, @[ a, b, c ], (CGFloat[]){ 100, 200, 300 }));

    /* what a hidden pane needs does not keep the window large */
    [b.widthAnchor constraintGreaterThanOrEqualToConstant:185].active = YES;
    [c.widthAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
    b.hidden = YES;
    [window setContentSize:NSMakeSize(1, 100)];
    pump();
    ASSERT_TRUE(split.frame.size.width < 185);
    [window close];
}

/* The index of a divider counts the hidden panes. Placing the divider beside a hidden pane shows it, when it gets at least
   half of the size it had; one in the middle is shown only by the divider after it (the numbers are those of macOS 27) */
static void test_split_view_divider_beside_a_hidden_pane(void) {
    const struct { int hidden, divider; CGFloat position; BOOL shows; CGFloat starts[3], widths[3]; } cases[] = {
        { 0, 0, 60, YES, { 0, 61, 278 }, { 60, 216, 324 } },
        { 0, 0, 40, NO, { 0, 0, 242 }, { 0, 240, 360 } },
        { 0, 0, 350, YES, { 0, 241, 386 }, { 240, 144, 216 } }, /* no further than the next pane goes */
        { 0, 1, 350, NO, { 0, 0, 351 }, { 0, 350, 251 } },
        { 1, 0, 60, NO, { 0, 0, 61 }, { 60, 0, 541 } },
        { 1, 1, 150, NO, { 0, 0, 101 }, { 100, 0, 501 } },
        { 1, 1, 350, YES, { 0, 101, 351 }, { 100, 249, 251 } },
        { 2, 0, 150, NO, { 0, 151, 0 }, { 150, 451, 0 } },
        { 2, 1, 350, YES, { 0, 101, 351 }, { 100, 249, 251 } },
        { 2, 1, 500, NO, { 0, 101, 0 }, { 100, 501, 0 } },
        { 2, 2, 350, NO, { 0, 101, 0 }, { 100, 501, 0 } }, /* no such divider */
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
        split.vertical = YES;
        NSArray<NSView *> *panes = @[ plain(100, 100), plain(200, 100), plain(300, 100) ];
        for (NSView *view in panes) [split addArrangedSubview:view];
        NSWindow *window = window_of_split(split);
        NSView *hidden = panes[(NSUInteger)cases[i].hidden];
        hidden.hidden = YES;
        pump();
        [split setPosition:cases[i].position ofDividerAtIndex:cases[i].divider];
        pump();
        BOOL right = hidden.isHidden == !cases[i].shows;
        for (NSUInteger k = 0; k < 3; k++) {
            NSRect f = panes[k].frame;
            /* (macOS keeps the divider before the first pane which shows: one point) */
            right = right && (panes[k].isHidden || (fabs(f.origin.x - cases[i].starts[k]) <= 1.5 &&
                                                    fabs(f.size.width - cases[i].widths[k]) <= 1.5));
            if (k == 2 && !right) {
                fprintf(stderr, "    pane %d hidden, divider %d to %g: hidden %d, panes %g+%g %g+%g %g+%g\n",
                        cases[i].hidden, cases[i].divider, cases[i].position, hidden.isHidden,
                        panes[0].frame.origin.x, panes[0].frame.size.width, panes[1].frame.origin.x,
                        panes[1].frame.size.width, f.origin.x, f.size.width);
            }
        }
        [window close];
        ASSERT_TRUE(right);
    }

    /* an item of a controller expands, also one which the user cannot collapse */
    NSSplitViewController *controller = [[NSSplitViewController alloc] init];
    NSSplitViewItem *first = split_item(200), *second = split_item(401);
    controller.splitViewItems = @[ first, second ];
    NSWindow *window = show(controller.view, 602, 100);
    [controller.splitView setPosition:200 ofDividerAtIndex:0];
    pump();
    first.collapsed = YES;
    pump();
    [controller.splitView setPosition:50 ofDividerAtIndex:0];
    BOOL small = first.isCollapsed;
    [controller.splitView setPosition:250 ofDividerAtIndex:0];
    pump();
    BOOL large = first.isCollapsed;
    NSView *view = second.viewController.view;
    NSRect rest = [view convertRect:view.bounds toView:controller.splitView];
    [window close];
    ASSERT_TRUE(small);
    ASSERT_TRUE(!large);
    ASSERT_DOUBLE_EQ(rest.origin.x, 251, 1.0);
    ASSERT_DOUBLE_EQ(rest.size.width, 351, 1.0);
}

#ifndef __APPLE__
@interface CRDividerDelegate : NSObject {
@public
    NSInteger drawn, moved, resized;
}
@end
@implementation CRDividerDelegate
- (NSRect)splitView:(NSSplitView *)splitView effectiveRect:(NSRect)effective forDrawnRect:(NSRect)rect
   ofDividerAtIndex:(NSInteger)index {
    (void)splitView; (void)rect;
    drawn = index;
    return effective;
}
- (CGFloat)splitView:(NSSplitView *)splitView constrainSplitPosition:(CGFloat)position ofSubviewAt:(NSInteger)index {
    (void)splitView;
    moved = index;
    return position;
}
- (void)splitViewDidResizeSubviews:(NSNotification *)notification {
    NSNumber *index = notification.userInfo[@"NSSplitViewDividerIndex"];
    if (index) resized = index.integerValue;
}
@end

/* A divider which the user drags has the index which the program knows it by (macOS 27: with the first of three panes
   hidden, the one divider which shows is number 1) */
static void test_split_view_dragged_divider_counts_hidden_panes(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
    split.vertical = YES;
    NSView *a = plain(100, 100), *b = plain(200, 100), *c = plain(300, 100);
    for (NSView *view in @[ a, b, c ]) [split addArrangedSubview:view];
    NSWindow *window = window_of_split(split);
    a.hidden = YES;
    pump();
    CRDividerDelegate *delegate = [[CRDividerDelegate alloc] init];
    delegate->drawn = delegate->moved = delegate->resized = -1;
    split.delegate = delegate;
    CGFloat before = b.frame.size.width;
    for (int step = 0; step < 3; step++) {
        NSEvent *event = [[NSEvent alloc] init];
        event.type = step == 0 ? NSEventTypeLeftMouseDown : step == 1 ? NSEventTypeLeftMouseDragged : NSEventTypeLeftMouseUp;
        event.window = window;
        event.clickCount = 1;
        event.locationInWindow = [split convertPoint:NSMakePoint(before + 0.5 - (step ? 20 : 0), 20) toView:nil];
        if (step == 0) [split mouseDown:event];
        else if (step == 1) [split mouseDragged:event];
        else [split mouseUp:event];
    }
    pump();
    CGFloat after = b.frame.size.width;
    split.delegate = nil;
    [window close];
    ASSERT_DOUBLE_EQ(after, before - 20, 1.0);
    ASSERT_EQ(delegate->drawn, 1);
    ASSERT_EQ(delegate->moved, 1);
    ASSERT_EQ(delegate->resized, 1);
}

/* A pane which leaves the split view while it does not show there shows in its next place */
static void test_split_view_collapsed_pane_shows_elsewhere(void) {
    for (int way = 0; way < 3; way++) {
        NSSplitViewController *controller = nil;
        NSSplitViewItem *item = nil;
        NSSplitView *split = nil;
        NSView *view = nil;
        NSWindow *window = nil;
        if (way == 0) { /* the view of a collapsed item */
            controller = [[NSSplitViewController alloc] init];
            item = split_item(200);
            controller.splitViewItems = @[ item, split_item(401) ];
            split = controller.splitView;
            view = item.viewController.view;
            window = show(controller.view, 602, 100);
            item.collapsed = YES;
        } else { /* a hidden view */
            split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
            split.vertical = YES;
            view = plain(200, 100);
            [split addArrangedSubview:view];
            [split addArrangedSubview:plain(401, 100)];
            window = window_of_split(split);
            view.hidden = YES;
        }
        pump();
        BOOL shownBefore = _crb_view_is_visible([view _peer]);
        if (way == 0) [controller removeSplitViewItem:item];
        else if (way == 1) [view removeFromSuperview];
        else [split removeArrangedSubview:view];
        BOOL stillHidden = way == 0 || !_crb_view_is_visible([view _peer]);
        NSView *other = plain(300, 100);
        [other addSubview:view];
        NSWindow *next = show(other, 300, 100);
        view.hidden = NO;
        pump();
        BOOL shownAfter = _crb_view_is_visible([view _peer]);
        [next close];
        [window close];
        ASSERT_TRUE(!shownBefore);
        ASSERT_TRUE(stillHidden);
        ASSERT_TRUE(shownAfter);
    }
}
#endif

/* A divider which the program places has moved everything in its panes when -setPosition:ofDividerAtIndex: returns (and
   the layout is asked for, on macOS), so what is computed from sizes there counts on the new ones */
static void test_split_view_position_reaches_the_views_in_the_panes(void) {
    NSSplitView *outer = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
    outer.vertical = YES;
    NSSplitView *inner = [[NSSplitView alloc] initWithFrame:NSZeroRect];
    inner.vertical = YES;
    inner.dividerStyle = NSSplitViewDividerStyleThin;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [inner addArrangedSubview:plain(100, 100)];
    [inner addArrangedSubview:plain(100, 100)];
    NSView *side = plain(300, 100), *body = plain(301, 100);
    [body addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.leadingAnchor constraintEqualToAnchor:body.leadingAnchor],
        [inner.trailingAnchor constraintEqualToAnchor:body.trailingAnchor],
        [inner.topAnchor constraintEqualToAnchor:body.topAnchor],
        [inner.bottomAnchor constraintEqualToAnchor:body.bottomAnchor],
    ]];
    [outer addArrangedSubview:side];
    [outer addArrangedSubview:body];
    NSWindow *window = window_of_split(outer);
    CGFloat before = inner.frame.size.width;
    [outer setPosition:100 ofDividerAtIndex:0];
    [window.contentView layoutSubtreeIfNeeded];
    CGFloat after = inner.frame.size.width;
    CGFloat panes = inner.arrangedSubviews[0].frame.size.width + inner.arrangedSubviews[1].frame.size.width;
    [window close];
    ASSERT_DOUBLE_EQ(before, 301, 1.0);
    ASSERT_DOUBLE_EQ(after, 501, 1.0);
    ASSERT_DOUBLE_EQ(panes, 500, 1.0);
}

/* Writes each -layout, with the size which the view has then */
@interface CRLayoutLogView : NSView {
@public
    NSMutableString *log;
    NSString *name;
    void (^atLayout)(void);
}
@end

@implementation CRLayoutLogView
- (void)layout {
    [super layout];
    [log appendFormat:@"%@(%gx%g) ", name, self.frame.size.width, self.frame.size.height];
    if (atLayout) atLayout();
}
@end

static CRLayoutLogView *layout_log_view(NSString *name, NSMutableString *log, CGFloat w, CGFloat h) {
    CRLayoutLogView *view = [[CRLayoutLogView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    view->name = name;
    view->log = log;
    return view;
}

static BOOL laid_out(NSView *view, NSMutableString *log, NSString *expected) {
    [log setString:@""];
    [view layoutSubtreeIfNeeded];
    BOOL same = [log isEqualToString:expected];
    if (!same) fprintf(stderr, "  laid out: %s\n", log.UTF8String);
    return same;
}

/* Which views -layoutSubtreeIfNeeded calls -layout for, in which order (measured on macOS, for views without a window) */
static void test_layout_subtree_calls_layout_where_it_is_needed(void) {
    NSMutableString *log = [NSMutableString string];
    CRLayoutLogView *o = layout_log_view(@"o", log, 200, 100), *a = layout_log_view(@"a", log, 100, 50);
    CRLayoutLogView *b = layout_log_view(@"b", log, 50, 25), *h = layout_log_view(@"h", log, 10, 10);
    a.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    h.hidden = YES;
    [o addSubview:a];
    [a addSubview:b];
    [o addSubview:h];
    ASSERT_TRUE(laid_out(o, log, @"o(200x100) a(100x50) b(50x25) h(10x10) "));
    ASSERT_TRUE(laid_out(o, log, @""));
    b.needsLayout = YES;
    ASSERT_TRUE(laid_out(o, log, @"b(50x25) "));
    o.needsLayout = YES;
    ASSERT_TRUE(laid_out(b, log, @"")); /* (only the views below) */
    ASSERT_TRUE(laid_out(o, log, @"o(200x100) "));
    [o setFrameSize:NSMakeSize(220, 120)];
    ASSERT_TRUE(laid_out(o, log, @"o(220x120) a(120x70) "));
    [b setFrameOrigin:NSMakePoint(3, 3)];
    ASSERT_TRUE(laid_out(o, log, @""));

    __weak CRLayoutLogView *outer = o, *self_ = b;
    __block int times = 0;
    b->atLayout = ^{
        if (times++ == 0) outer.needsLayout = YES;
        self_.needsLayout = YES;
    };
    b.needsLayout = YES;
    ASSERT_TRUE(laid_out(o, log, @"b(50x25) o(220x120) "));
    b->atLayout = nil;
}

/* The frames are those of the constraints when -layoutSubtreeIfNeeded returns, without a turn of the main loop: before the
   window is shown and later, through nested views, a stack and the panes of a split view */
static void test_layout_subtree_gives_the_frames_at_once(void) {
    NSWindow *window = resizable_window(300, 200);
    NSView *box = plain(200, 100), *c = plain(0, 0), *e = plain(0, 0);
    [window.contentView addSubview:box];
    [box addSubview:c];
    [c addSubview:e];
    c.translatesAutoresizingMaskIntoConstraints = e.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *cw = [c.widthAnchor constraintEqualToConstant:80], *ew = [e.widthAnchor constraintEqualToConstant:30];
    [NSLayoutConstraint activateConstraints:@[
        cw, [c.heightAnchor constraintEqualToConstant:40], [c.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:7],
        [c.topAnchor constraintEqualToAnchor:box.topAnchor],
        ew, [e.heightAnchor constraintEqualToConstant:20], [e.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:4],
        [e.topAnchor constraintEqualToAnchor:c.topAnchor],
    ]];
    [box layoutSubtreeIfNeeded];
    ASSERT_FRAME(c, 7, 60, 80, 40);
    ASSERT_FRAME(e, 4, 20, 30, 20);

    [window orderFront:nil];
    pump();
    ASSERT_FRAME(e, 4, 20, 30, 20);
    ew.constant = 35;
    cw.constant = 90;
    [box layoutSubtreeIfNeeded];
    ASSERT_FRAME(c, 7, 60, 90, 40);
    ASSERT_FRAME(e, 4, 20, 35, 20);
    ASSERT_DOUBLE_EQ([e convertPoint:NSZeroPoint toView:box].x, 11, 0.5);
    pump(); /* the widgets follow */
    ASSERT_FRAME(c, 7, 60, 90, 40);
    ASSERT_FRAME(e, 4, 20, 35, 20);
    ASSERT_DOUBLE_EQ(e.bounds.size.width, 35, 0.5);

    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 201, 60)];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    [split addArrangedSubview:plain(100, 60)];
    [split addArrangedSubview:plain(100, 60)];
    NSView *inner = plain(0, 0), *right = split.arrangedSubviews[1];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [right addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.leadingAnchor constraintEqualToAnchor:right.leadingAnchor constant:5],
        [inner.trailingAnchor constraintEqualToAnchor:right.trailingAnchor constant:-5],
        [inner.topAnchor constraintEqualToAnchor:right.topAnchor],
        [inner.bottomAnchor constraintEqualToAnchor:right.bottomAnchor],
    ]];
    [window.contentView addSubview:split];
    [window.contentView layoutSubtreeIfNeeded];
    ASSERT_FRAME(inner, 5, 0, 90, 60);
    [split setPosition:60 ofDividerAtIndex:0];
    [window.contentView layoutSubtreeIfNeeded];
    ASSERT_FRAME(inner, 5, 0, 130, 60);
    pump();
    ASSERT_FRAME(inner, 5, 0, 130, 60);
    ASSERT_DOUBLE_EQ(inner.bounds.size.width, 130, 1.0);
    [window close];
}

/* The pane which came for the one which held its size holds its own */
static void test_split_view_new_pane_holds_its_size(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 100)];
    split.vertical = YES;
    for (int i = 0; i < 2; i++) [split addArrangedSubview:plain(i ? 401 : 200, 100)];
    NSWindow *window = window_of_split(split);
    [split.arrangedSubviews[0] removeFromSuperview];
    [split insertArrangedSubview:plain(200, 100) atIndex:0];
    pump();
    [split setPosition:200 ofDividerAtIndex:0];
    pump();
    [window setContentSize:NSMakeSize(802, 100)];
    pump();
    ASSERT_TRUE(panes_are(split, split.arrangedSubviews, (CGFloat[]){ 200, 601 }));
    [window close];
}

/* The view of a controller's item keeps its room when it is hidden, as on macOS: there the item is what collapses */
static void test_split_view_hidden_view_of_an_item_keeps_its_room(void) {
    NSSplitViewController *controller = [[NSSplitViewController alloc] init];
    NSViewController *sidebar = [[NSViewController alloc] init];
    sidebar.view = plain(200, 100);
    NSSplitViewItem *side = [NSSplitViewItem sidebarWithViewController:sidebar], *body = split_item(401);
    controller.splitViewItems = @[ side, body ];
    NSWindow *window = show(controller.view, 602, 100);
    NSSplitView *split = controller.splitView;
    NSView *left = sidebar.view, *right = body.viewController.view;
    [split setPosition:200 ofDividerAtIndex:0];
    pump();
    /* (in the split view: AppKit puts each view into one of its own) */
    NSRect before = [right convertRect:right.bounds toView:split];
    left.hidden = YES;
    pump();
    NSRect hidden = [right convertRect:right.bounds toView:split];
    BOOL collapsed = side.isCollapsed;
    left.hidden = NO;
    side.collapsed = YES;
    pump();
    NSRect alone = [right convertRect:right.bounds toView:split];
    side.collapsed = NO;
    pump();
    NSRect after = [right convertRect:right.bounds toView:split];
    [window close];
    ASSERT_DOUBLE_EQ(before.origin.x, 201, 1.0);
    ASSERT_DOUBLE_EQ(hidden.origin.x, 201, 1.0);
    ASSERT_DOUBLE_EQ(hidden.size.width, 401, 1.0);
    ASSERT_TRUE(!collapsed);
    ASSERT_DOUBLE_EQ(alone.origin.x, 0, 1.0);
    ASSERT_DOUBLE_EQ(alone.size.width, 602, 1.0);
    ASSERT_DOUBLE_EQ(after.origin.x, 201, 1.0);
    ASSERT_DOUBLE_EQ(after.size.width, 401, 1.0);
}

/* As AppKit: a new list of items takes the views of the items which are left out out of the split view (and their
   controllers out of the children), and the panes are the new list in its order. (AppKit puts each view into a view of
   its own, which is the pane and stays its superview, and has the dividers among the subviews: so the test asks what is
   in the split view and in its panes, and for places in the split view.) */
static void test_split_view_controller_replaces_its_items(void) {
    NSSplitViewController *controller = [[NSSplitViewController alloc] init];
    NSSplitViewItem *a = split_item(100), *b = split_item(100), *c = split_item(100);
    controller.splitViewItems = @[ a, b, c ];
    NSWindow *window = show(controller.view, 400, 100);
    ASSERT_EQ(controller.splitView.arrangedSubviews.count, 3);
    ASSERT_TRUE(b.viewController.parentViewController == controller);

    controller.splitViewItems = @[ c, a ];
    pump();
    ASSERT_EQ(controller.splitViewItems.count, 2);
    NSSplitView *split = controller.splitView;
    NSView *viewA = a.viewController.view, *viewB = b.viewController.view, *viewC = c.viewController.view;
    ASSERT_TRUE(![viewB isDescendantOf:split] && viewB.window == nil);
    ASSERT_TRUE(b.viewController.parentViewController == nil);
    ASSERT_EQ(controller.childViewControllers.count, 2);
    NSArray<NSView *> *arranged = split.arrangedSubviews;
    ASSERT_EQ(arranged.count, 2);
    ASSERT_TRUE([viewC isDescendantOf:arranged[0]] && [viewA isDescendantOf:arranged[1]]);
    NSRect placeA = [viewA convertRect:viewA.bounds toView:split], placeC = [viewC convertRect:viewC.bounds toView:split];
    ASSERT_DOUBLE_EQ(placeC.origin.x, 0, 0.5);
    ASSERT_TRUE(placeC.size.width > 0 && placeA.origin.x >= NSMaxX(placeC));
    ASSERT_DOUBLE_EQ(NSMaxX(placeA), 400, 1.0);
    ASSERT_TRUE([controller splitViewItemForViewController:a.viewController] == a);
    ASSERT_TRUE([controller splitViewItemForViewController:b.viewController] == nil);

    [controller removeSplitViewItem:c];
    pump();
    ASSERT_TRUE(![viewC isDescendantOf:split] && viewC.window == nil);
    ASSERT_EQ(split.arrangedSubviews.count, 1);
    ASSERT_TRUE([viewA isDescendantOf:split.arrangedSubviews[0]]);
    placeA = [viewA convertRect:viewA.bounds toView:split];
    [window close];
    ASSERT_TRUE(NSEqualRects(placeA, NSMakeRect(0, 0, 400, 100)));
}

static void test_scroll_view_content_size(void) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.borderType = NSLineBorder;
    scroll.documentView = plain(100, 50);
    NSWindow *window = show(scroll, 200, 100);
    ASSERT_DOUBLE_EQ(scroll.contentSize.width, 198, 0);
    ASSERT_DOUBLE_EQ(scroll.contentSize.height, 98, 0);
    ASSERT_FRAME(scroll.contentView, 1, 1, 198, 98);
    ASSERT_DOUBLE_EQ(scroll.contentView.bounds.size.width, 198, 0);
    [window close];
}

@interface CRLayoutFlippedClip : NSClipView
@end
@implementation CRLayoutFlippedClip
- (BOOL)isFlipped { return YES; }
@end

/* A scroll view of 300 x 200 at the bottom left of a view of 400 x 300 in a window; it gets its size before the document,
   or (late) after it. tie: activates constraints, with the document in the scroll view. */
static NSScrollView *scroll_of(NSView *document, BOOL late, BOOL flippedClip, void (^tie)(NSView *clip)) {
    NSRect frame = NSMakeRect(0, 0, 300, 200);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:late ? NSZeroRect : frame];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    if (flippedClip) scroll.contentView = [[CRLayoutFlippedClip alloc] initWithFrame:scroll.bounds];
#ifdef __APPLE__
    scroll.scrollerStyle = NSScrollerStyleOverlay;
#endif
    scroll.documentView = document;
    NSView *root = plain(400, 300);
    [root addSubview:scroll];
    if (tie) {
        document.translatesAutoresizingMaskIntoConstraints = NO;
        tie(scroll.contentView);
    }
    scroll.frame = frame;
    show(root, 400, 300);
    return scroll;
}

static NSView *document_of(BOOL flipped, CGFloat w, CGFloat h, NSUInteger mask) {
    NSView *view = [[(flipped ? [CRLayoutFlipped class] : [NSView class]) alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    view.autoresizingMask = mask;
    return view;
}

#define ASSERT_SIZE(view, w, h)                                                                                    \
    do {                                                                                                           \
        ASSERT_DOUBLE_EQ((view).frame.size.width, w, 1.0);                                                         \
        ASSERT_DOUBLE_EQ((view).frame.size.height, h, 1.0);                                                        \
        ASSERT_DOUBLE_EQ((view).bounds.size.width, w, 1.0);                                                        \
        ASSERT_DOUBLE_EQ((view).bounds.size.height, h, 1.0);                                                       \
    } while (0)

/* A document view with only a frame keeps it, whatever the size of what shows (measured on macOS) */
static void test_document_keeps_its_frame(void) {
    for (int late = 0; late < 2; late++) {
        /* a small one is at the bottom, a flipped one or one in a flipped clip view at the top */
        NSView *document = document_of(NO, 100, 80, 0);
        NSScrollView *scroll = scroll_of(document, late, NO, nil);
        NSView *root = scroll.superview;
        ASSERT_SIZE(document, 100, 80);
        ASSERT_RECT([document convertRect:document.bounds toView:root], 0, 0, 100, 80);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0, 1.0);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.size.height, 200, 1.0);
        ASSERT_TRUE([root hitTest:NSMakePoint(50, 40)] == document);
        ASSERT_TRUE([root hitTest:NSMakePoint(50, 120)] != document);
        ASSERT_TRUE([root hitTest:NSMakePoint(150, 40)] != document);
        [document setFrameSize:NSMakeSize(150, 90)];
        pump();
        ASSERT_SIZE(document, 150, 90);
        ASSERT_RECT([document convertRect:document.bounds toView:root], 0, 0, 150, 90);
        [scroll.window close];

        document = document_of(YES, 100, 80, 0);
        scroll = scroll_of(document, late, NO, nil);
        ASSERT_SIZE(document, 100, 80);
        ASSERT_RECT([document convertRect:document.bounds toView:scroll.superview], 0, 120, 100, 80);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0, 1.0);
        [scroll.window close];

        document = document_of(NO, 100, 80, 0);
        scroll = scroll_of(document, late, YES, nil);
        ASSERT_SIZE(document, 100, 80);
        ASSERT_RECT([document convertRect:document.bounds toView:scroll.superview], 0, 120, 100, 80);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, -120, 1.0);
        [scroll.window close];

        /* a large one can be scrolled to its end */
        document = document_of(YES, 500, 400, 0);
        scroll = scroll_of(document, late, NO, nil);
        ASSERT_SIZE(document, 500, 400);
        [document scrollPoint:NSMakePoint(60, 150)];
        pump();
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.x, 60, 1.0);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 150, 1.0);
        [document setFrameSize:NSMakeSize(150, 90)];
        pump();
        ASSERT_SIZE(document, 150, 90);
        ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0, 1.0);
        [scroll.window close];
    }
}

/* A sizable one changes with the clip view, by as much */
static void test_sizable_document_follows_the_clip_view(void) {
    NSUInteger both = NSViewWidthSizable | NSViewHeightSizable;
    NSView *document = document_of(YES, 300, 200, both);
    NSScrollView *scroll = scroll_of(document, NO, NO, nil);
    ASSERT_SIZE(document, 300, 200);
    scroll.frame = NSMakeRect(0, 0, 360, 240);
    pump();
    ASSERT_SIZE(document, 360, 240);
    scroll.frame = NSMakeRect(0, 0, 200, 100);
    pump();
    ASSERT_SIZE(document, 200, 100);
    [scroll.window close];

    document = document_of(YES, 100, 80, both);
    scroll = scroll_of(document, NO, NO, nil);
    ASSERT_SIZE(document, 100, 80);
    scroll.frame = NSMakeRect(0, 0, 360, 240);
    pump();
    pump();
    ASSERT_SIZE(document, 160, 120);
    [scroll.window close];

    /* a scroll view which gets its size later: the change counts from nothing */
    document = document_of(YES, 100, 80, both);
    scroll = scroll_of(document, YES, NO, nil);
    pump();
    ASSERT_SIZE(document, 100 + scroll.contentSize.width, 80 + scroll.contentSize.height);
    [scroll.window close];
    document = document_of(YES, 0, 0, both);
    scroll = scroll_of(document, YES, NO, nil);
    ASSERT_SIZE(document, 300, 200);
    [scroll.window close];
}

/* Constraints: the document fills what shows only as far as they tie it to the clip view */
static void test_document_has_the_size_of_its_constraints(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        NSView *document = document_of(flipped, 0, 0, 0);
        NSScrollView *scroll = scroll_of(document, NO, NO, ^(NSView *clip) {
            (void)clip;
            [document.widthAnchor constraintEqualToConstant:120].active = YES;
            [document.heightAnchor constraintEqualToConstant:90].active = YES;
        });
        ASSERT_SIZE(document, 120, 90);
        ASSERT_RECT([document convertRect:document.bounds toView:scroll.superview], 0, flipped ? 110 : 0, 120, 90);
        [scroll.window close];

        document = document_of(flipped, 0, 0, 0);
        __block NSLayoutConstraint *asHigh = nil;
        scroll = scroll_of(document, YES, YES, ^(NSView *clip) {
            [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor].active = YES;
            [document.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor].active = YES;
            [document.topAnchor constraintEqualToAnchor:clip.topAnchor].active = YES;
            asHigh = [document.heightAnchor constraintEqualToAnchor:clip.heightAnchor];
            NSLayoutConstraint *height = [document.heightAnchor constraintEqualToConstant:90];
            height.priority = 750;
            height.active = YES;
        });
        ASSERT_SIZE(document, 300, 90);
        ASSERT_RECT([document convertRect:document.bounds toView:scroll.superview], 0, 110, 300, 90);
        asHigh.active = YES;
        pump();
        ASSERT_SIZE(document, 300, 200);
        asHigh.active = NO;
        pump();
        ASSERT_SIZE(document, 300, 90);
        scroll.frame = NSMakeRect(0, 0, 360, 240);
        pump();
        ASSERT_SIZE(document, 360, 90);
        [scroll.window close];

        document = document_of(flipped, 0, 0, 0);
        __block NSLayoutConstraint *height = nil;
        scroll = scroll_of(document, YES, NO, ^(NSView *clip) {
            [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor].active = YES;
            [document.topAnchor constraintEqualToAnchor:clip.topAnchor].active = YES;
            [document.widthAnchor constraintGreaterThanOrEqualToAnchor:clip.widthAnchor].active = YES;
            [document.heightAnchor constraintGreaterThanOrEqualToAnchor:clip.heightAnchor].active = YES;
            [document.widthAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
            height = [document.heightAnchor constraintGreaterThanOrEqualToConstant:90];
            height.active = YES;
        });
        ASSERT_SIZE(document, 300, 200);
        height.constant = 500;
        pump();
        ASSERT_DOUBLE_EQ(document.frame.size.height, 500, 1.0);
        ASSERT_DOUBLE_EQ(document.frame.size.width, scroll.contentSize.width, 1.0);
        [scroll.window close];
    }
}

/* A table fills what shows, whatever its frame */
static void test_table_document_fills_the_clip_view(void) {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 120, 50)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 80;
    [table addTableColumn:column];
    table.headerView = nil;
    NSScrollView *scroll = scroll_of(table, NO, NO, nil);
    ASSERT_SIZE(table, 300, 200);
    scroll.frame = NSMakeRect(0, 0, 360, 240);
    pump();
    ASSERT_SIZE(table, 360, 240);
    [scroll.window close];
}

/* A groove is two points wide, the other borders are one */
static void test_scroll_view_groove_border(void) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    scroll.borderType = NSGrooveBorder;
    ASSERT_DOUBLE_EQ(scroll.contentView.frame.size.width, 196, 0);
    scroll.documentView = plain(100, 50);
    NSWindow *window = show(scroll, 200, 100);
    NSRect clip = scroll.contentView.frame;
    ASSERT_DOUBLE_EQ(clip.origin.x, 2, 0);
    ASSERT_DOUBLE_EQ(clip.origin.y, 2, 0);
    ASSERT_DOUBLE_EQ(clip.size.width, 196, 0);
    ASSERT_DOUBLE_EQ(clip.size.height, 96, 0);
    scroll.borderType = NSBezelBorder;
    pump();
    clip = scroll.contentView.frame;
    ASSERT_DOUBLE_EQ(clip.origin.x, 1, 0);
    ASSERT_DOUBLE_EQ(clip.origin.y, 1, 0);
    ASSERT_DOUBLE_EQ(clip.size.width, 198, 0);
    ASSERT_DOUBLE_EQ(clip.size.height, 98, 0);
    [window close];
}

/* A scroll view is flipped, whatever its document is; its own points and the frame of its clip view count from its top */
static void test_scroll_view_is_flipped(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        NSView *document = flipped ? [[CRLayoutFlipped alloc] initWithFrame:NSMakeRect(0, 0, 400, 50)] : plain(400, 50);
        ASSERT_EQ(document.isFlipped, flipped);
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 60, 200, 100)];
        scroll.hasHorizontalScroller = YES; /* (one which takes room takes it at the bottom) */
        scroll.borderType = NSLineBorder;
        scroll.documentView = document;
        NSView *content = plain(300, 200);
        [content addSubview:scroll];
        NSWindow *window = show(content, 300, 200);
        ASSERT_TRUE(scroll.isFlipped);
        NSRect clip = scroll.contentView.frame;
        ASSERT_DOUBLE_EQ(clip.origin.y, 1, 0);
        ASSERT_TRUE(clip.size.height <= 98);
        NSPoint p = [scroll convertPoint:NSMakePoint(10, 30) toView:nil];
        ASSERT_DOUBLE_EQ(p.x, 30, 0.01);
        ASSERT_DOUBLE_EQ(p.y, 130, 0.01);
        p = [scroll convertPoint:NSMakePoint(30, 130) fromView:nil];
        ASSERT_DOUBLE_EQ(p.x, 10, 0.01);
        ASSERT_DOUBLE_EQ(p.y, 30, 0.01);
        [window close];
    }
}

static void test_custom_box_content(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    box.boxType = NSBoxCustom;
    NSView *content = box.contentView;
    NSWindow *window = show(box, 200, 100);
    ASSERT_FRAME(content, 6, 6, 188, 88);
    [window close];
}

#define ASSERT_RECT_NEAR(rect, fx, fy, fw, fh, slack)                                                              \
    do {                                                                                                           \
        NSRect r_ = (rect);                                                                                        \
        ASSERT_DOUBLE_EQ(r_.origin.x, fx, slack);                                                                  \
        ASSERT_DOUBLE_EQ(r_.origin.y, fy, slack);                                                                  \
        ASSERT_DOUBLE_EQ(r_.size.width, fw, slack);                                                                \
        ASSERT_DOUBLE_EQ(r_.size.height, fh, slack);                                                               \
    } while (0)

/* A box made by the program has the title "Title" at its top; the border and the content view leave room for it. The
   height of the title's line is that of the font, so the numbers are given by it: `h` is 14 on macOS. */
static void test_box_title_positions(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    ASSERT_STR_EQ(box.title.UTF8String, "Title");
    ASSERT_EQ(box.titlePosition, NSAtTop);
    ASSERT_DOUBLE_EQ(box.titleFont.pointSize, 11, 0);
    NSView *content = box.contentView;
    NSWindow *window = show(box, 200, 100);
    NSRect title = box.titleRect;
    CGFloat h = title.size.height, w = title.size.width;
    ASSERT_DOUBLE_EQ(h, 14, 2.0);
    ASSERT_TRUE(w > 20 && w < 45);
    NSTitlePosition above[] = { NSAboveTop, NSAtTop };
    for (int i = 0; i < 2; i++) {
        box.titlePosition = above[i];
        pump();
        ASSERT_RECT_NEAR(box.titleRect, 7, 100 - h, w, h, 0.01);
        ASSERT_RECT_NEAR(box.borderRect, 0, 0, 200, 102 - h, 0.01);
        ASSERT_FRAME(content, 5, 5, 190, 92 - h);
    }
    box.titlePosition = NSBelowTop;
    pump();
    ASSERT_RECT_NEAR(box.titleRect, 7, 102 - h, w, h, 0.01);
    ASSERT_RECT_NEAR(box.borderRect, 0, 0, 200, 100, 0.01);
    ASSERT_FRAME(content, 5, 5, 190, 99 - h);
    box.titlePosition = NSAboveBottom;
    pump();
    ASSERT_RECT_NEAR(box.titleRect, 7, -2, w, h, 0.01);
    ASSERT_RECT_NEAR(box.borderRect, 0, 0, 200, 100, 0.01);
    ASSERT_FRAME(content, 5, h - 4, 190, 99 - h);
    NSTitlePosition below[] = { NSAtBottom, NSBelowBottom };
    for (int i = 0; i < 2; i++) {
        box.titlePosition = below[i];
        pump();
        ASSERT_RECT_NEAR(box.titleRect, 7, 0, w, h, 0.01);
        ASSERT_RECT_NEAR(box.borderRect, 0, h - 2, 200, 102 - h, 0.01);
        ASSERT_FRAME(content, 5, h + 3, 190, 92 - h);
    }
    box.titlePosition = NSNoTitle;
    pump();
    ASSERT_RECT_NEAR(box.titleRect, 0, 0, 0, 0, 0);
    ASSERT_FRAME(content, 5, 5, 190, 90);

    /* a larger font and margins */
    box.titlePosition = NSAtTop;
    box.titleFont = [NSFont systemFontOfSize:20];
    box.contentViewMargins = NSMakeSize(12, 8);
    pump();
    h = box.titleRect.size.height;
#ifdef _WIN32
    ASSERT_DOUBLE_EQ(h, 24, 3.0);
#else
    ASSERT_DOUBLE_EQ(h, system_font_line_height(20), 1.0); /* (the title is a line of the desktop's font) */
#endif
    ASSERT_FRAME(content, 12, 8, 176, 100 - 16 - (h - 2));
    [window close];
}

/* A custom box keeps its title to itself, and a separator has none to show */
static void test_box_title_of_other_types(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    box.boxType = NSBoxCustom;
    box.title = @"Custom";
    box.titlePosition = NSAtBottom;
    ASSERT_STR_EQ(box.title.UTF8String, "Custom");
    ASSERT_RECT_NEAR(box.titleRect, 0, 0, 0, 0, 0);
    ASSERT_RECT_NEAR(box.borderRect, 0, 0, 200, 100, 0);
    ASSERT_DOUBLE_EQ(box.intrinsicContentSize.width, NSViewNoIntrinsicMetric, 0);
    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 5)];
    line.boxType = NSBoxSeparator;
    ASSERT_STR_EQ(line.title.UTF8String, "Title");
    ASSERT_RECT_NEAR(line.titleRect, 0, 0, 0, 0, 0);
    ASSERT_DOUBLE_EQ(line.intrinsicContentSize.height, 1, 0);
}

/* Layout makes a box as large as its content and no narrower than its title */
static void test_box_title_in_layout(void) {
    NSView *root = plain(400, 300);
    NSBox *small = [[NSBox alloc] initWithFrame:NSZeroRect], *narrow = [[NSBox alloc] initWithFrame:NSZeroRect];
    narrow.title = @"A title which is wider than the content";
    for (NSBox *box in @[ small, narrow ]) {
        NSView *inner = plain(0, 0);
        box.translatesAutoresizingMaskIntoConstraints = inner.translatesAutoresizingMaskIntoConstraints = NO;
        [box.contentView addSubview:inner];
        [root addSubview:box];
        [NSLayoutConstraint activateConstraints:@[
            [inner.widthAnchor constraintGreaterThanOrEqualToConstant:60],
            [inner.heightAnchor constraintEqualToConstant:30],
            [inner.leadingAnchor constraintEqualToAnchor:box.contentView.leadingAnchor],
            [inner.trailingAnchor constraintEqualToAnchor:box.contentView.trailingAnchor],
            [inner.topAnchor constraintEqualToAnchor:box.contentView.topAnchor],
            [inner.bottomAnchor constraintEqualToAnchor:box.contentView.bottomAnchor],
            [box.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        ]];
    }
    [small.topAnchor constraintEqualToAnchor:root.topAnchor].active = YES;
    [narrow.topAnchor constraintEqualToAnchor:small.bottomAnchor].active = YES;
    NSWindow *window = show(root, 400, 300);
    CGFloat h = small.titleRect.size.height;
    NSSize own = small.intrinsicContentSize, wide = narrow.intrinsicContentSize;
    ASSERT_DOUBLE_EQ(own.width, 7 + small.titleRect.size.width, 1.0);
    ASSERT_DOUBLE_EQ(own.height, h, 0.01);
    ASSERT_TRUE(wide.width > 120);
    ASSERT_DOUBLE_EQ(small.frame.size.width, 70, 1.0);
    ASSERT_DOUBLE_EQ(small.frame.size.height, 38 + h, 1.0);
    ASSERT_DOUBLE_EQ(narrow.frame.size.width, wide.width, 1.0);
    ASSERT_DOUBLE_EQ(narrow.frame.size.height, 38 + h, 1.0);
    /* with nothing in it: the title and the margins */
    NSBox *empty = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    ASSERT_DOUBLE_EQ(empty.fittingSize.width, own.width, 1.0);
    ASSERT_DOUBLE_EQ(empty.fittingSize.height, h + 8, 1.0);
    [window close];
}

/* The box goes around the frames of what is in it, which stays where it is on the screen */
static void test_box_size_to_fit(void) {
    NSTitlePosition positions[] = { NSNoTitle, NSAtTop, NSAtBottom };
    for (int i = 0; i < 3; i++) {
        NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(10, 10, 200, 100)];
        box.titlePosition = positions[i];
        CGFloat h = positions[i] == NSNoTitle ? 0 : box.titleRect.size.height - 2;
        NSView *a = [[NSView alloc] initWithFrame:NSMakeRect(7, 9, 60, 30)];
        NSView *b = [[NSView alloc] initWithFrame:NSMakeRect(20, 20, 70, 40)];
        [box.contentView addSubview:a];
        [box.contentView addSubview:b];
        [box sizeToFit];
        ASSERT_RECT_NEAR(box.frame, 17, 19, 93, 61 + h, 0.6);
        ASSERT_RECT_NEAR(a.frame, 0, 0, 60, 30, 0.6);
        ASSERT_RECT_NEAR(b.frame, 13, 11, 70, 40, 0.6);
    }
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(10, 10, 200, 100)];
    box.title = @"A title which is wider than the content";
    [box.contentView addSubview:plain(60, 30)];
    [box sizeToFit];
    ASSERT_DOUBLE_EQ(box.frame.size.width, box.titleRect.size.width + 20, 1.0);
}

/* A bordered help or circular button hugs its size hard in both directions (AppKit's default for these bezels; an
   explicit priority wins, and changing the bezel again does not undo it) */
static void test_round_buttons_hug_their_size(void) {
    NSLayoutConstraintOrientation across = NSLayoutConstraintOrientationHorizontal;
    NSLayoutConstraintOrientation down = NSLayoutConstraintOrientationVertical;
    NSButton *help = [[NSButton alloc] initWithFrame:NSZeroRect];
    ASSERT_EQ([help contentHuggingPriorityForOrientation:across], 250);
    help.bezelStyle = NSBezelStyleHelpButton;
    help.title = @"";
    ASSERT_EQ([help contentHuggingPriorityForOrientation:across], 750);
    ASSERT_EQ([help contentHuggingPriorityForOrientation:down], 750);
    help.bezelStyle = NSBezelStyleRounded;
    ASSERT_EQ([help contentHuggingPriorityForOrientation:across], 250);
    ASSERT_EQ([help contentHuggingPriorityForOrientation:down], 750);

    NSButton *circle = [NSButton buttonWithTitle:@"" target:nil action:NULL];
    circle.bezelStyle = NSBezelStyleCircular;
    ASSERT_EQ([circle contentHuggingPriorityForOrientation:across], 750);
    ASSERT_EQ([circle contentHuggingPriorityForOrientation:down], 750);

    NSButton *loose = [[NSButton alloc] initWithFrame:NSZeroRect];
    [loose setContentHuggingPriority:100 forOrientation:across];
    loose.bezelStyle = NSBezelStyleHelpButton;
    ASSERT_EQ([loose contentHuggingPriorityForOrientation:across], 100);
    ASSERT_EQ([loose contentHuggingPriorityForOrientation:down], 750);
    loose.bezelStyle = NSBezelStyleRounded;
    loose.bezelStyle = NSBezelStyleHelpButton;
    ASSERT_EQ([loose contentHuggingPriorityForOrientation:across], 100);
}

static NSButton *small_check(NSString *s) {
    NSButton *check = [NSButton checkboxWithTitle:s target:nil action:NULL];
    check.font = [NSFont systemFontOfSize:10];
    return check;
}

/* A form of fixed labels and fields beside a list, which is pulled to the middle of the window only weakly, in a
   window of 625 x 303 made 800 and 1000 wide. Below the fields a picker made with a frame fills a row which ends with
   the help button: a menu of the given names and a button. `fits`: the names fit the row. */
static void form_beside_a_list(NSArray<NSString *> *titles, BOOL fits) {
    NSView *root = plain(625, 303);
    NSTextField *nameLabel = label(@"Folder");
    nameLabel.alignment = NSTextAlignmentRight;
    NSTextField *name = field();
    NSButton *first = small_check(@"Write next to the original files");
    NSButton *second = small_check(@"Keep the folders");
    NSButton *third = small_check(@"Copy what needs no change");
    NSButton *fourth = small_check(@"Tag after copying");
    NSTextField *pattern = field();
    NSButton *help = [[NSButton alloc] initWithFrame:NSZeroRect];
    help.bezelStyle = NSBezelStyleHelpButton;
    help.title = @"";
    NSView *row = plain(205, 22);
    NSScrollView *list = [[NSScrollView alloc] initWithFrame:NSMakeRect(350, 52, 255, 233)];
    list.borderType = NSBezelBorder;
    NSButton *ok = button(@"OK");
    for (NSView *view in @[ list, ok, nameLabel, name, first, second, third, fourth, pattern, help, row ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
    }
    NSLayoutConstraint *balance = [list.leadingAnchor constraintEqualToAnchor:root.centerXAnchor constant:10];
    balance.priority = NSLayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        [nameLabel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [nameLabel.widthAnchor constraintEqualToConstant:110],
        [nameLabel.firstBaselineAnchor constraintEqualToAnchor:name.firstBaselineAnchor],
        [name.topAnchor constraintEqualToAnchor:root.topAnchor constant:18],
        [name.leadingAnchor constraintEqualToAnchor:nameLabel.trailingAnchor constant:8],
        [name.widthAnchor constraintGreaterThanOrEqualToConstant:200],
        [first.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:9],
        [first.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [first.trailingAnchor constraintEqualToAnchor:name.trailingAnchor],
        [second.topAnchor constraintEqualToAnchor:first.bottomAnchor constant:7],
        [second.leadingAnchor constraintEqualToAnchor:first.leadingAnchor],
        [second.trailingAnchor constraintEqualToAnchor:first.trailingAnchor],
        [third.topAnchor constraintEqualToAnchor:second.bottomAnchor constant:6],
        [third.leadingAnchor constraintEqualToAnchor:second.leadingAnchor],
        [third.trailingAnchor constraintEqualToAnchor:second.trailingAnchor],
        [fourth.topAnchor constraintEqualToAnchor:third.bottomAnchor constant:6],
        [fourth.leadingAnchor constraintEqualToAnchor:third.leadingAnchor constant:20],
        [fourth.trailingAnchor constraintEqualToAnchor:third.trailingAnchor],
        [pattern.topAnchor constraintEqualToAnchor:fourth.bottomAnchor constant:8],
        [pattern.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [pattern.trailingAnchor constraintEqualToAnchor:name.trailingAnchor],
        [help.leadingAnchor constraintEqualToAnchor:pattern.trailingAnchor constant:4],
        [help.centerYAnchor constraintEqualToAnchor:pattern.centerYAnchor],
        [row.topAnchor constraintEqualToAnchor:pattern.bottomAnchor constant:3],
        [row.leadingAnchor constraintEqualToAnchor:pattern.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:help.trailingAnchor],
        [row.heightAnchor constraintEqualToConstant:22],
        [list.topAnchor constraintEqualToAnchor:root.topAnchor constant:18],
        [list.leadingAnchor constraintEqualToAnchor:help.trailingAnchor constant:11],
        [list.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [list.widthAnchor constraintGreaterThanOrEqualToConstant:220],
        balance,
        [ok.topAnchor constraintEqualToAnchor:list.bottomAnchor constant:11],
        [ok.trailingAnchor constraintEqualToAnchor:list.trailingAnchor],
        [ok.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20],
    ]];
    /* (the views are in the window's content view itself, as a window controller makes them) */
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 625, 303)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = root;
    /* the picker is sized with the row it is put in; its menu hugs less than its place */
    NSView *picker = plain(row.frame.size.width, row.frame.size.height);
    picker.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSPopUpButton *names = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [names addItemsWithTitles:titles];
    [names setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *more = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameListViewTemplate] target:nil action:NULL];
    more.bezelStyle = NSBezelStyleRegularSquare;
    more.bordered = NO;
    more.imagePosition = NSImageOnly;
    for (NSView *view in @[ names, more ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [picker addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [names.leadingAnchor constraintEqualToAnchor:picker.leadingAnchor],
        [names.centerYAnchor constraintEqualToAnchor:picker.centerYAnchor],
        [names.heightAnchor constraintEqualToConstant:21],
        [more.leadingAnchor constraintEqualToAnchor:names.trailingAnchor constant:8],
        [more.trailingAnchor constraintEqualToAnchor:picker.trailingAnchor],
        [more.centerYAnchor constraintEqualToAnchor:picker.centerYAnchor],
        [more.heightAnchor constraintEqualToConstant:21],
    ]];
    [row addSubview:picker];
    [window makeKeyAndOrderFront:nil];
    pump();
    CGFloat side = help.frame.size.height, formWidth = name.frame.size.width;
    for (int i = 0; i < 3; i++) {
        CGFloat width = i == 0 ? 625 : i == 1 ? 800 : 1000;
        if (i > 0) {
            [window setContentSize:NSMakeSize(width, 303)];
            pump();
        }
        ASSERT_DOUBLE_EQ(name.frame.origin.x, 138, 1.0);
        ASSERT_TRUE(name.frame.size.width >= 200 - 0.5);
        ASSERT_DOUBLE_EQ(pattern.frame.size.width, name.frame.size.width, 1.0);
        /* a circle: as wide as high, the same at every width */
        ASSERT_DOUBLE_EQ(help.frame.size.width, side, 1.0);
        ASSERT_DOUBLE_EQ(help.frame.size.height, side, 1.0);
        ASSERT_DOUBLE_EQ(help.frame.origin.x, NSMaxX(pattern.frame) + 4, 1.0);
        ASSERT_DOUBLE_EQ(row.frame.size.width, pattern.frame.size.width + 4 + side, 1.0);
        ASSERT_DOUBLE_EQ(list.frame.origin.x, NSMaxX(help.frame) + 11, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxX(list.frame), root.frame.size.width - 20, 1.0);
        /* the picker fills the row */
        ASSERT_DOUBLE_EQ(picker.frame.size.width, row.frame.size.width, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxX(more.frame), picker.frame.size.width, 1.0);
        ASSERT_DOUBLE_EQ(more.frame.origin.x - NSMaxX(names.frame), 8, 1.0);
        if (fits) {
            /* the form keeps its least width, the menu is as wide as its longest name */
            ASSERT_DOUBLE_EQ(name.frame.size.width, 200, 1.0);
            ASSERT_DOUBLE_EQ(name.frame.size.width, formWidth, 1.0);
            ASSERT_TRUE(names.frame.size.width >= names.fittingSize.width - 1);
        }
    }
    [window close];
}

/* The checkboxes which end with the fields and the help button after them hug harder than the pull to the middle, so
   the form keeps its least width and the list takes all the room the window gets. (macOS 27: the field 200 wide at
   every window width, the help button 24 x 24, the list 228 wide at 625 and 603 at 1000.) */
static void test_form_beside_a_list_keeps_its_width(void) {
    form_beside_a_list(@[ @"Short", @"A name" ], YES);
}

/* A menu wider than its row pushes the row and so the help button at its end: the button stays a circle, the fields
   are made wider (macOS 27 makes the window 656 wide at once for the menu's 243 points, the field 239) */
static void test_help_button_stays_round_when_its_row_is_pushed(void) {
    form_beside_a_list(@[ @"A long name of a preset (12345)", @"Short" ], NO);
}

/* The width a window of `width` gets with `view` from edge to edge in it */
static CGFloat window_width_with(NSView *view, CGFloat width) {
    NSWindow *window = resizable_window(width, 100);
    NSView *content = window.contentView;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:content.topAnchor],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump();
    CGFloat got = content.frame.size.width;
    [window close];
    return got;
}

/* A window is held at its size with NSLayoutPriorityWindowSizeStayPut (500): what is stronger makes it larger, a
   constraint as well as the size of a control. A field has no width of its own. */
static void test_a_window_grows_for_constraints_above_500(void) {
    const float priorities[] = { 250, 499, 500, 501, 750, 1000 };
    for (int i = 0; i < 6; i++) {
        NSView *view = plain(0, 0);
        NSLayoutConstraint *width = [view.widthAnchor constraintEqualToConstant:300];
        width.priority = priorities[i];
        width.active = YES;
        ASSERT_DOUBLE_EQ(window_width_with(view, 200), i < 3 ? 200 : 300, 1.0);
        NSButton *push = button(@"A button with quite a long title, longer than the window is wide");
        [push setContentCompressionResistancePriority:priorities[i] forOrientation:NSLayoutConstraintOrientationHorizontal];
        CGFloat got = window_width_with(push, 200);
        if (i < 3) ASSERT_DOUBLE_EQ(got, 200, 1.0);
        else ASSERT_TRUE(got > 250);
    }
    ASSERT_DOUBLE_EQ(window_width_with(field(), 120), 120, 1.0);
}

/* Two views with equal hugging priorities share a row or a column: the one which was added first is stretched, whichever
   side it is on and whatever it is (measured on macOS 27 with checkboxes, color wells, push and popup buttons) */
static void test_the_first_of_equal_views_is_stretched(void) {
    for (int kind = 0; kind < 3; kind++) {
        for (int secondFirst = 0; secondFirst < 2; secondFirst++) {
            NSView *left = [NSButton checkboxWithTitle:@"Check" target:nil action:NULL], *right = nil;
            if (kind == 0) right = [[NSColorWell alloc] initWithFrame:NSZeroRect];
            else if (kind == 1) right = button(@"Push");
            else right = [NSButton checkboxWithTitle:@"Other" target:nil action:NULL];
            NSWindow *window = resizable_window(434, 100);
            NSView *content = window.contentView;
            left.translatesAutoresizingMaskIntoConstraints = right.translatesAutoresizingMaskIntoConstraints = NO;
            [content addSubview:secondFirst ? right : left];
            [content addSubview:secondFirst ? left : right];
            [NSLayoutConstraint activateConstraints:@[
                [left.topAnchor constraintEqualToAnchor:content.topAnchor],
                [left.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
                [right.centerYAnchor constraintEqualToAnchor:left.centerYAnchor],
                [right.leadingAnchor constraintEqualToAnchor:left.trailingAnchor constant:8],
                [right.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
            ]];
            [window makeKeyAndOrderFront:nil];
            pump();
            CGFloat leftWidth = left.frame.size.width, rightWidth = right.frame.size.width;
            CGFloat leftOwn = left.intrinsicContentSize.width, rightOwn = right.intrinsicContentSize.width;
            [window close];
            ASSERT_TRUE(leftOwn > 10 && rightOwn > 10);
            ASSERT_DOUBLE_EQ(leftWidth, secondFirst ? leftOwn : 434 - 8 - rightOwn, 1.5);
            ASSERT_DOUBLE_EQ(rightWidth, secondFirst ? 434 - 8 - leftOwn : rightOwn, 1.5);
        }
    }
}

/* A field for input has no width of its own, so it does not hold back a constraint of the priority of its hugging: the
   labels of a form end as far to the left as the longest one allows, and the fields take the rest. Popup buttons have a
   width, and two of them outweigh the constraint. (Measured on macOS 27.) */
static void test_fields_do_not_hug_a_width(void) {
    for (int kind = 0; kind < 2; kind++) {
        NSWindow *window = resizable_window(480, 120);
        NSView *content = window.contentView;
        NSTextField *labels[2] = { label(@"A long label:"), label(@"Short:") };
        NSView *views[2];
        for (int i = 0; i < 2; i++) {
            if (kind == 0) {
                views[i] = field();
            } else {
                NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
                [popup addItemWithTitle:@"Item"];
                views[i] = popup;
            }
            labels[i].translatesAutoresizingMaskIntoConstraints = views[i].translatesAutoresizingMaskIntoConstraints = NO;
            [labels[i] setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
            [content addSubview:labels[i]];
            [content addSubview:views[i]];
            [NSLayoutConstraint activateConstraints:@[
                [labels[i].leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
                [labels[i].trailingAnchor constraintEqualToAnchor:labels[0].trailingAnchor],
                [labels[i].topAnchor constraintEqualToAnchor:content.topAnchor constant:4 + i * 40],
                [views[i].leadingAnchor constraintEqualToAnchor:labels[i].trailingAnchor constant:8],
                [views[i].trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
                [views[i].topAnchor constraintEqualToAnchor:content.topAnchor constant:4 + i * 40],
            ]];
        }
        NSLayoutConstraint *narrow = [labels[0].trailingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20];
        narrow.priority = NSLayoutPriorityDefaultLow;
        narrow.active = YES;
        [window makeKeyAndOrderFront:nil];
        pump();
        NSRect first = [labels[0] alignmentRectForFrame:labels[0].frame];
        NSRect second = [labels[1] alignmentRectForFrame:labels[1].frame];
        NSRect view = [views[0] alignmentRectForFrame:views[0].frame];
        NSRect other = [views[1] alignmentRectForFrame:views[1].frame];
        NSRect popup = NSMakeRect(0, 0, views[0].intrinsicContentSize.width, 20);
        CGFloat own = kind == 0 ? 0 : [views[0] alignmentRectForFrame:popup].size.width;
        [window close];
        ASSERT_DOUBLE_EQ(NSMaxX(second), NSMaxX(first), 1.0);
        ASSERT_DOUBLE_EQ(view.origin.x, NSMaxX(first) + 8, 1.0);
        ASSERT_DOUBLE_EQ(NSMaxX(view), 460, 1.0);
        ASSERT_DOUBLE_EQ(other.size.width, view.size.width, 1.0);
        if (kind == 0) ASSERT_DOUBLE_EQ(first.origin.x, 20, 1.0);
        else ASSERT_DOUBLE_EQ(view.size.width, own, 2.0);
    }
}

/* Of a field and a control in a row the field is stretched, though it was added last and hugs harder (macOS 27) */
static void test_a_field_is_stretched_beside_a_control(void) {
    NSWindow *window = resizable_window(434, 100);
    NSView *content = window.contentView;
    NSButton *push = button(@"Push");
    NSTextField *input = field();
    push.translatesAutoresizingMaskIntoConstraints = input.translatesAutoresizingMaskIntoConstraints = NO;
    [input setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
    [content addSubview:push];
    [content addSubview:input];
    [NSLayoutConstraint activateConstraints:@[
        [push.topAnchor constraintEqualToAnchor:content.topAnchor],
        [push.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [input.topAnchor constraintEqualToAnchor:content.topAnchor],
        [input.leadingAnchor constraintEqualToAnchor:push.trailingAnchor constant:8],
        [input.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump();
    CGFloat pushWidth = push.frame.size.width, own = push.intrinsicContentSize.width, inputWidth = input.frame.size.width;
    [window close];
    ASSERT_DOUBLE_EQ(pushWidth, own, 1.5);
    ASSERT_DOUBLE_EQ(inputWidth, 434 - 8 - own, 1.5);
}

/* The height of a popup button is that of its font: an item in a script which another, taller font shows changes
   nothing, neither in the menu nor when it is the chosen one (which fonts there are depends on the system: a title of
   two lines is higher everywhere) */
static void test_popup_buttons_are_equally_high(void) {
    NSWindow *window = resizable_window(400, 200);
    NSView *content = window.contentView;
    NSPopUpButton *popups[2];
    for (int i = 0; i < 2; i++) {
        popups[i] = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        [popups[i] addItemWithTitle:@"English"];
        popups[i].translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:popups[i]];
        [popups[i].leadingAnchor constraintEqualToAnchor:content.leadingAnchor].active = YES;
    }
    [popups[1] addItemsWithTitles:@[ @"日本語", @"ไทย", @"Two\nlines" ]];
    [popups[0].topAnchor constraintEqualToAnchor:content.topAnchor].active = YES;
    [popups[1].topAnchor constraintEqualToAnchor:popups[0].bottomAnchor constant:8].active = YES;
    [window makeKeyAndOrderFront:nil];
    CGFloat heights[4], first = 0;
    for (int i = 0; i < 4; i++) {
        [popups[1] selectItemAtIndex:i];
        pump();
        heights[i] = popups[1].frame.size.height;
        first = popups[0].frame.size.height;
    }
    [window close];
    ASSERT_TRUE(first > 10);
    for (int i = 0; i < 4; i++) ASSERT_DOUBLE_EQ(heights[i], first, 0.5);
}

/* The width and height of the window's content as small as the window gets */
static NSSize least_size(NSWindow *window) {
    [window setContentSize:NSMakeSize(1, 1)];
    pump();
    return window.contentView.frame.size;
}

/* A window is no smaller than what is in the panes of a split view needs, along the panes and across; a collapsed pane
   needs nothing */
static void test_a_window_is_no_smaller_than_its_split_panes_need(void) {
    NSSplitViewController *controller = [[NSSplitViewController alloc] init];
    NSSplitViewItem *side = split_item(200), *body = split_item(200);
    [side.viewController.view.widthAnchor constraintGreaterThanOrEqualToConstant:185].active = YES;
    [side.viewController.view.heightAnchor constraintGreaterThanOrEqualToConstant:90].active = YES;
    [body.viewController.view.widthAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
    [body.viewController.view.heightAnchor constraintGreaterThanOrEqualToConstant:60].active = YES;
    [controller addSplitViewItem:side];
    [controller addSplitViewItem:body];
    NSWindow *window = resizable_window(600, 300);
    NSView *content = window.contentView, *view = controller.view;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:content.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump();
    NSSize both = least_size(window);
    CGFloat sideWidth = side.viewController.view.frame.size.width, bodyWidth = body.viewController.view.frame.size.width;
    side.collapsed = YES;
    pump();
    NSSize one = least_size(window);
    [window close];
    ASSERT_DOUBLE_EQ(both.width, 185 + 1 + 120, 1.0);
    ASSERT_DOUBLE_EQ(both.height, 90, 1.0);
    ASSERT_DOUBLE_EQ(sideWidth, 185, 1.0);
    ASSERT_DOUBLE_EQ(bodyWidth, 120, 1.0);
    ASSERT_DOUBLE_EQ(one.width, 120, 1.0);
}

/* What a small window did to the panes is gone when it is large again: the pane which holds its size has it back, and
   panes which share the room have their proportion, in a split view which was squeezed to nothing too */
static void test_split_panes_come_back_after_a_small_window(void) {
    NSSplitView *outer = [[NSSplitView alloc] initWithFrame:NSZeroRect];
    NSSplitView *inner = [[NSSplitView alloc] initWithFrame:NSZeroRect];
    for (NSSplitView *split in @[ outer, inner ]) {
        split.vertical = YES;
        split.dividerStyle = NSSplitViewDividerStyleThin;
        split.translatesAutoresizingMaskIntoConstraints = NO;
    }
    NSView *held = plain(100, 100), *rest = plain(100, 100), *left = plain(100, 100), *right = plain(100, 100);
    [outer addArrangedSubview:held];
    [outer addArrangedSubview:rest];
    [inner addArrangedSubview:left];
    [inner addArrangedSubview:right];
    [outer setHoldingPriority:NSLayoutPriorityDefaultLow + 1 forSubviewAtIndex:0];
    NSWindow *window = resizable_window(701, 200);
    [rest addSubview:inner];
    [window.contentView addSubview:outer];
    for (NSSplitView *split in @[ outer, inner ]) {
        NSView *around = split.superview;
        [NSLayoutConstraint activateConstraints:@[
            [split.leadingAnchor constraintEqualToAnchor:around.leadingAnchor],
            [split.trailingAnchor constraintEqualToAnchor:around.trailingAnchor],
            [split.topAnchor constraintEqualToAnchor:around.topAnchor],
            [split.bottomAnchor constraintEqualToAnchor:around.bottomAnchor],
        ]];
    }
    [window makeKeyAndOrderFront:nil];
    pump();
    [outer setPosition:300 ofDividerAtIndex:0];
    pump();
    [inner setPosition:100 ofDividerAtIndex:0];
    pump();
    CGFloat before[] = { held.frame.size.width, left.frame.size.width, right.frame.size.width };
    [window setContentSize:NSMakeSize(200, 200)];
    pump();
    CGFloat squeezed = held.frame.size.width;
    [window setContentSize:NSMakeSize(701, 200)];
    pump();
    CGFloat after[] = { held.frame.size.width, left.frame.size.width, right.frame.size.width };
    /* a divider which is placed while the window is small counts from then on */
    [window setContentSize:NSMakeSize(401, 200)];
    pump();
    [outer setPosition:150 ofDividerAtIndex:0];
    pump();
    [window setContentSize:NSMakeSize(701, 200)];
    pump();
    CGFloat placed = held.frame.size.width;
    [window close];
    ASSERT_DOUBLE_EQ(before[0], 300, 1.0);
    ASSERT_DOUBLE_EQ(before[1], 100, 1.0);
    ASSERT_TRUE(squeezed <= 200);
    for (int i = 0; i < 3; i++) ASSERT_DOUBLE_EQ(after[i], before[i], 1.0);
    ASSERT_DOUBLE_EQ(placed, 150, 1.0);
}

/* A pane which is smaller than what its content needs, here because the need came later, gets what it needs */
static void test_a_split_pane_grows_to_what_it_needs(void) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 601, 200)];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSView *side = plain(100, 100), *body = plain(100, 100);
    [split addArrangedSubview:side];
    [split addArrangedSubview:body];
    [split setHoldingPriority:NSLayoutPriorityDefaultLow + 1 forSubviewAtIndex:0];
    NSWindow *window = resizable_window(601, 200);
    [window.contentView addSubview:split];
    [window makeKeyAndOrderFront:nil];
    pump();
    [split setPosition:60 ofDividerAtIndex:0];
    pump();
    CGFloat before = side.frame.size.width;
    [side.widthAnchor constraintGreaterThanOrEqualToConstant:185].active = YES;
    [split adjustSubviews];
    pump();
    CGFloat sideWidth = side.frame.size.width, bodyWidth = body.frame.size.width;
    [window close];
    ASSERT_DOUBLE_EQ(before, 60, 1.0);
    ASSERT_DOUBLE_EQ(sideWidth, 185, 1.0);
    ASSERT_DOUBLE_EQ(bodyWidth, 601 - 1 - 185, 1.0);
}

/* The size a built-in control asks for, as AppKit reports it: its natural size, or NSViewNoIntrinsicMetric along the
   axis where it takes what it gets (macOS 27: OK button 42.5 x 24, slider -1 x 16, vertical slider 16 x -1, field
   -1 x 24, bar -1 x 20, spinner 32 x 32, separator -1 x 1, empty image view 0 x 0, tab/scroll/split view -1 x -1;
   also stepper 20 x 24, level indicator -1 x 16, switch 54 x 24, which ApeKitten does not have).
   The natural sizes differ between toolkits: only which axes have one is compared. */
static void test_controls_have_an_intrinsic_size(void) {
    [NSApplication sharedApplication];
    const CGFloat none = NSViewNoIntrinsicMetric;
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemWithTitle:@"Item one"];
    NSSegmentedControl *segmented = [NSSegmentedControl segmentedControlWithLabels:@[ @"a", @"bb" ]
                                                                      trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                            target:nil
                                                                            action:NULL];
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    spinner.style = NSProgressIndicatorStyleSpinning;
    NSArray<NSView *> *sized = @[
        button(@"OK"), [NSButton checkboxWithTitle:@"Check" target:nil action:NULL],
        [NSButton radioButtonWithTitle:@"Radio" target:nil action:NULL], popup, segmented,
        [[NSColorWell alloc] initWithFrame:NSZeroRect], label(@"Hello"),
        spinner
    ];
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    NSSlider *upright = [[NSSlider alloc] initWithFrame:NSZeroRect];
    upright.vertical = YES;
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    NSArray<NSView *> *across = @[ field(), [[NSSearchField alloc] initWithFrame:NSZeroRect], bar ];
    NSButton *ok = button(@"OK");
    /* (in a window: GTK 3 measures a widget which is not shown yet as empty) */
    NSView *root = plain(400, 400);
    CGFloat y = 10;
    NSMutableArray<NSView *> *all = [NSMutableArray arrayWithArray:sized];
    [all addObjectsFromArray:across];
    [all addObject:slider];
    [all addObject:ok];
    for (NSView *view in all) {
        view.frame = NSMakeRect(10, y, 100, 30);
        y += 32;
        [root addSubview:view];
    }
    upright.frame = NSMakeRect(300, 10, 30, 100);
    [root addSubview:upright];
    NSWindow *window = show(root, 400, 400);
    NSSize okSize = ok.intrinsicContentSize, okFitting = ok.fittingSize;
    NSSize sliderSize = slider.intrinsicContentSize, uprightSize = upright.intrinsicContentSize;
    NSMutableArray<NSValue *> *sizes = [NSMutableArray array], *acrossSizes = [NSMutableArray array];
    for (NSView *view in sized) [sizes addObject:[NSValue valueWithSize:view.intrinsicContentSize]];
    for (NSView *view in across) [acrossSizes addObject:[NSValue valueWithSize:view.intrinsicContentSize]];
    [window close];
    for (NSUInteger i = 0; i < sized.count; i++) {
        NSSize size = sizes[i].sizeValue;
        if (!(size.width > 0 && size.height > 0)) {
            fprintf(stderr, "  %s: %g x %g\n", class_getName(object_getClass(sized[i])), size.width, size.height);
        }
        ASSERT_TRUE(size.width > 0 && size.height > 0);
    }
    /* what layout gives a control is its natural size */
    ASSERT_DOUBLE_EQ(ceil(okSize.width), okFitting.width, 1.0);
    ASSERT_DOUBLE_EQ(ceil(okSize.height), okFitting.height, 1.0);
    ASSERT_DOUBLE_EQ(sliderSize.width, none, 0);
    ASSERT_TRUE(sliderSize.height > 0);
    ASSERT_TRUE(uprightSize.width > 0);
    ASSERT_DOUBLE_EQ(uprightSize.height, none, 0);
    for (NSValue *value in acrossSizes) {
        ASSERT_DOUBLE_EQ(value.sizeValue.width, none, 0);
        ASSERT_TRUE(value.sizeValue.height > 0);
    }
    NSBox *separator = [[NSBox alloc] initWithFrame:NSZeroRect];
    separator.boxType = NSBoxSeparator;
    ASSERT_DOUBLE_EQ(separator.intrinsicContentSize.width, none, 0);
    ASSERT_DOUBLE_EQ(separator.intrinsicContentSize.height, 1, 0);
    NSImageView *image = [[NSImageView alloc] initWithFrame:NSZeroRect];
    ASSERT_DOUBLE_EQ(image.intrinsicContentSize.width, 0, 0);
    ASSERT_DOUBLE_EQ(image.intrinsicContentSize.height, 0, 0);
    image.image = [[NSImage alloc] initWithSize:NSMakeSize(20, 10)];
    ASSERT_DOUBLE_EQ(image.intrinsicContentSize.width, 20, 0);
    ASSERT_DOUBLE_EQ(image.intrinsicContentSize.height, 10, 0);
    NSArray<NSView *> *unsized = @[
        [[NSTabView alloc] initWithFrame:NSZeroRect], [[NSScrollView alloc] initWithFrame:NSZeroRect],
        [[NSSplitView alloc] initWithFrame:NSZeroRect], plain(10, 10), [[NSStackView alloc] initWithFrame:NSZeroRect]
    ];
    for (NSView *view in unsized) {
        ASSERT_DOUBLE_EQ(view.intrinsicContentSize.width, none, 0);
        ASSERT_DOUBLE_EQ(view.intrinsicContentSize.height, none, 0);
    }
}

/* A view which a subclass gives a size of its own is placed at it, also a subclass of a built-in control */
@interface CRTestSizedImageView : NSImageView
@end
@implementation CRTestSizedImageView
- (NSSize)intrinsicContentSize { return NSMakeSize(32, 32); }
@end

static void test_subclass_intrinsic_size_places_the_view(void) {
    CRTestSizedImageView *image = [[CRTestSizedImageView alloc] initWithFrame:NSZeroRect];
    NSView *root = plain(300, 100);
    image.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:image];
    [NSLayoutConstraint activateConstraints:@[
        [image.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10],
        [image.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
    ]];
    NSWindow *window = show(root, 300, 100);
    ASSERT_FRAME(image, 10, 58, 32, 32);
    [window close];
}

/* What constraints make of containers inside containers, before they are in a window (macOS 27: a grid of a label
   and a button in a view with margins of 10 is 68 x 44, that view in one with margins of 5 is 78 x 54) */
static void test_fitting_size_of_nested_containers(void) {
    [NSApplication sharedApplication];
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ label(@"A"), button(@"B") ] ]];
    NSSize alone = grid.fittingSize;
    ASSERT_TRUE(alone.width > 0 && alone.height > 0);
    NSView *inner = plain(0, 0), *outer = plain(0, 0);
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [inner addSubview:grid];
    [outer addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [grid.leadingAnchor constraintEqualToAnchor:inner.leadingAnchor constant:10],
        [grid.trailingAnchor constraintEqualToAnchor:inner.trailingAnchor constant:-10],
        [grid.topAnchor constraintEqualToAnchor:inner.topAnchor constant:10],
        [grid.bottomAnchor constraintEqualToAnchor:inner.bottomAnchor constant:-10],
        [inner.leadingAnchor constraintEqualToAnchor:outer.leadingAnchor constant:5],
        [inner.trailingAnchor constraintEqualToAnchor:outer.trailingAnchor constant:-5],
        [inner.topAnchor constraintEqualToAnchor:outer.topAnchor constant:5],
        [inner.bottomAnchor constraintEqualToAnchor:outer.bottomAnchor constant:-5],
    ]];
    ASSERT_DOUBLE_EQ(inner.fittingSize.width, alone.width + 20, 1.0);
    ASSERT_DOUBLE_EQ(inner.fittingSize.height, alone.height + 20, 1.0);
    ASSERT_DOUBLE_EQ(outer.fittingSize.width, alone.width + 30, 1.0);
    ASSERT_DOUBLE_EQ(outer.fittingSize.height, alone.height + 30, 1.0);

    /* a grid in a grid is as wide as its column with the other column and the spacing */
    NSTextField *title = label(@"Outer");
    NSGridView *inside = [NSGridView gridViewWithViews:@[ @[ label(@"Low"), [[NSSlider alloc] initWithFrame:NSZeroRect] ] ]];
    NSSize insideSize = inside.fittingSize;
    NSGridView *nest = [NSGridView gridViewWithViews:@[ @[ title, inside ] ]];
    /* (the grid aligns the label's alignment rect, 4 points narrower than its frame; macOS rounds each part) */
    CGFloat sum = title.fittingSize.width + nest.columnSpacing + insideSize.width;
    ASSERT_TRUE(nest.fittingSize.width >= sum - 6 && nest.fittingSize.width <= sum + 1);
    ASSERT_DOUBLE_EQ(nest.fittingSize.height, fmax(insideSize.height, title.fittingSize.height), 1.0);
}

/* A row of a two column grid with a slider which hugs and resists nothing and a field of a fixed width: the slider
   gets what the filling column has left (macOS 27: 126 wide in a 400 window with margins of 20, a first column of 120) */
static void test_grid_gives_the_slider_row_the_room(void) {
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    [slider setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [slider setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSTextField *value = field();
    value.translatesAutoresizingMaskIntoConstraints = NO;
    [value.widthAnchor constraintEqualToConstant:100].active = YES;
    NSStackView *row = [NSStackView stackViewWithViews:@[ slider, value ]];
    row.spacing = 8;
    row.alignment = NSLayoutAttributeFirstBaseline;
    [row setHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    [grid columnAtIndex:0].width = 120;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
    [grid addRowWithViews:@[ label(@"Volume:"), row ]];
    NSView *root = plain(400, 100);
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:grid];
    [NSLayoutConstraint activateConstraints:@[
        [grid.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [grid.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [grid.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
    ]];
    NSWindow *window = show(root, 400, 100);
    ASSERT_DOUBLE_EQ(value.frame.size.width, 100, 1.0);
    ASSERT_DOUBLE_EQ(slider.frame.size.width, 400 - 40 - 120 - grid.columnSpacing - 8 - 100, 2.0);
    [window close];
}

/* A view which constraints give a size */
static NSView *sized(CGFloat w, CGFloat h) {
    NSView *view = plain(0, 0);
    view.translatesAutoresizingMaskIntoConstraints = NO;
    if (w > 0) [view.widthAnchor constraintEqualToConstant:w].active = YES;
    [view.heightAnchor constraintEqualToConstant:h].active = YES;
    return view;
}

/* The grid in a window, from the top left of it; `w` and `h`: as large as the window's content, or its own size (0) */
static NSWindow *show_grid(NSView *grid, CGFloat w, CGFloat h) {
    NSView *root = plain(0, 0);
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:grid];
    [grid.leadingAnchor constraintEqualToAnchor:root.leadingAnchor].active = YES;
    [grid.topAnchor constraintEqualToAnchor:root.topAnchor].active = YES;
    if (w > 0) [grid.trailingAnchor constraintEqualToAnchor:root.trailingAnchor].active = YES;
    if (h > 0) [grid.bottomAnchor constraintEqualToAnchor:root.bottomAnchor].active = YES;
    return show(root, w > 0 ? w : 400, h > 0 ? h : 300);
}

/* Where a view of a grid is, from the grid's top left */
#define ASSERT_IN_GRID(grid, view, fx, ftop, fw, fh)                                                               \
    do {                                                                                                           \
        NSRect got = [(view) convertRect:(view).bounds toView:nil];                                                \
        NSRect all = [(grid) convertRect:(grid).bounds toView:nil];                                                \
        ASSERT_DOUBLE_EQ(got.origin.x - all.origin.x, fx, 1.0);                                                    \
        ASSERT_DOUBLE_EQ(NSMaxY(all) - NSMaxY(got), ftop, 1.0);                                                    \
        ASSERT_DOUBLE_EQ(got.size.width, fw, 1.0);                                                                 \
        ASSERT_DOUBLE_EQ(got.size.height, fh, 1.0);                                                                \
    } while (0)

/* A grid which the program tells nothing puts 6 points between its columns and between its rows */
static void test_grid_default_spacing(void) {
    ASSERT_DOUBLE_EQ([[NSGridView alloc] initWithFrame:NSZeroRect].rowSpacing, 6, 0.01);
    ASSERT_DOUBLE_EQ([NSGridView gridViewWithNumberOfColumns:2 rows:2].columnSpacing, 6, 0.01);
    NSView *a = sized(40, 20), *b = sized(60, 20), *c = sized(80, 40), *d = sized(50, 40);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b ], @[ c, d ] ]];
    NSWindow *window = show_grid(grid, 0, 0);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 146, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 66, 1.0);
    ASSERT_IN_GRID(grid, a, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, b, 86, 0, 60, 20);
    ASSERT_IN_GRID(grid, c, 0, 26, 80, 40);
    ASSERT_IN_GRID(grid, d, 86, 26, 50, 40);
    [window close];
}

/* A view lower than its row is at the top of the row, unless the grid or the cell says otherwise */
static void test_grid_places_views_at_the_top(void) {
    NSView *low = sized(40, 20), *high = sized(60, 30), *centred = sized(20, 10);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ low, high, centred ] ]];
    ASSERT_EQ(grid.yPlacement, NSGridCellPlacementTop);
    [grid cellForView:centred].yPlacement = NSGridCellPlacementCenter;
    NSWindow *window = show_grid(grid, 0, 0);
    ASSERT_IN_GRID(grid, low, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, high, 46, 0, 60, 30);
    ASSERT_IN_GRID(grid, centred, 112, 10, 20, 10);
    grid.yPlacement = NSGridCellPlacementCenter;
    pump();
    ASSERT_IN_GRID(grid, low, 0, 5, 40, 20);
    grid.yPlacement = NSGridCellPlacementBottom;
    pump();
    ASSERT_IN_GRID(grid, low, 0, 10, 40, 20);
    [window close];
}

/* A hidden view keeps its room in a grid, whatever gives it its size; a hidden row gives its up */
static void test_grid_keeps_the_room_of_hidden_views(void) {
    ASSERT_EQ([[NSGridView alloc] initWithFrame:NSZeroRect].rowAlignment, NSGridRowAlignmentNone);
    NSView *a = sized(40, 20), *b = sized(60, 50), *c = sized(80, 30), *d = sized(50, 20);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b ], @[ c, d ] ]];
    ASSERT_EQ(grid.rowAlignment, NSGridRowAlignmentNone);
    b.hidden = c.hidden = YES;
    NSWindow *window = show_grid(grid, 0, 0);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 146, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 86, 1.0);
    ASSERT_IN_GRID(grid, a, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, d, 86, 56, 50, 20);
    a.hidden = YES;
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 86, 1.0);
    ASSERT_IN_GRID(grid, d, 86, 56, 50, 20);
    [grid rowAtIndex:0].hidden = YES;
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 136, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 30, 1.0);
    ASSERT_IN_GRID(grid, d, 86, 0, 50, 20);
    [window close];

    /* controls with a size of their own, the views of the first row on one baseline */
    NSView *first = label(@"A long label"), *second = button(@"A button"), *last = label(@"Last");
    grid = [NSGridView gridViewWithViews:@[ @[ first, second, last ], @[ sized(10, 10), sized(10, 10), sized(10, 10) ] ]];
    [grid rowAtIndex:0].rowAlignment = NSGridRowAlignmentFirstBaseline;
    window = show_grid(grid, 0, 0);
    NSRect all = grid.frame, at = last.frame;
    first.hidden = second.hidden = YES;
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, all.size.width, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, all.size.height, 1.0);
    ASSERT_DOUBLE_EQ(last.frame.origin.x, at.origin.x, 1.0);
    first.hidden = second.hidden = NO;
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, all.size.width, 1.0);
    ASSERT_FRAME(last, at.origin.x, at.origin.y, at.size.width, at.size.height);
    [window close];
}

/* A hidden column gives up its room and hides its views, and shows them again; a row does the same. The one which was
   told last says it, also for a view which the program hid. */
static void test_grid_hides_the_views_of_a_hidden_column(void) {
    NSView *a = sized(40, 20), *b = sized(60, 20), *c = sized(30, 20), *d = sized(44, 20), *e = sized(50, 20), *f = sized(20, 20);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b, c ], @[ d, e, f ] ]];
    NSWindow *window = show_grid(grid, 0, 0);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 146, 1.0);
    NSView *root = grid.superview;
    NSPoint inB = [b convertPoint:NSMakePoint(5, 5) toView:nil];
    ASSERT_TRUE([root hitTest:inB] == b);

    [grid columnAtIndex:1].hidden = YES;
    ASSERT_TRUE(b.hidden && e.hidden);
    ASSERT_TRUE(!a.hidden && !c.hidden && !d.hidden && !f.hidden);
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 80, 1.0);
    ASSERT_IN_GRID(grid, a, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, c, 50, 0, 30, 20);
    ASSERT_IN_GRID(grid, f, 50, 26, 20, 20);
    ASSERT_TRUE([root hitTest:inB] == c);

    /* a row which comes now */
    NSView *g = sized(10, 20), *h = sized(90, 20);
    [grid addRowWithViews:@[ g, h ]];
    ASSERT_TRUE(h.hidden && !g.hidden);
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 80, 1.0);

    [grid columnAtIndex:1].hidden = NO;
    ASSERT_TRUE(!b.hidden && !e.hidden && !h.hidden);
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 176, 1.0);
    ASSERT_IN_GRID(grid, b, 50, 0, 60, 20);
    ASSERT_IN_GRID(grid, c, 146, 0, 30, 20);
    ASSERT_IN_GRID(grid, h, 50, 52, 90, 20);
    ASSERT_TRUE([root hitTest:inB] == b);

    b.hidden = YES;
    [grid columnAtIndex:1].hidden = YES;
    [grid columnAtIndex:1].hidden = NO;
    ASSERT_TRUE(!b.hidden);
    [grid columnAtIndex:1].hidden = YES;
    [grid rowAtIndex:0].hidden = YES;
    ASSERT_TRUE(a.hidden && b.hidden && c.hidden && e.hidden && !d.hidden);
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 70, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 46, 1.0);
    [grid rowAtIndex:0].hidden = NO;
    ASSERT_TRUE(!a.hidden && !b.hidden && !c.hidden);
    ASSERT_TRUE(e.hidden);
    [grid columnAtIndex:1].hidden = NO;
    pump();
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 176, 1.0);
    ASSERT_IN_GRID(grid, e, 50, 26, 50, 20);
    [window close];

    /* merged cells: the column of the first one hides the view, the others do not */
    NSView *none = [NSGridCell emptyContentView], *merged = sized(90, 20), *last = sized(30, 20);
    a = sized(40, 20), b = sized(40, 20), c = sized(40, 20);
    grid = [NSGridView gridViewWithViews:@[ @[ merged, none, last ], @[ a, b, c ] ]];
    [[grid rowAtIndex:0] mergeCellsInRange:NSMakeRange(0, 2)];
    window = show_grid(grid, 0, 0);
    [grid columnAtIndex:0].hidden = YES;
    pump();
    ASSERT_TRUE(merged.hidden && a.hidden);
    ASSERT_TRUE(!none.hidden && !last.hidden && !b.hidden);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 86, 1.0);
    ASSERT_IN_GRID(grid, last, 46, 0, 30, 20);
    [grid columnAtIndex:0].hidden = NO;
    [grid columnAtIndex:1].hidden = YES;
    ASSERT_TRUE(b.hidden);
    ASSERT_TRUE(!merged.hidden && !a.hidden);
    [window close];
}

/* A view which is set in a cell comes into the grid; the one before stays a subview without a place */
static void test_grid_cell_takes_a_view(void) {
    NSView *a = sized(10, 10), *b = sized(20, 20), *c = sized(30, 30), *d = sized(40, 40);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b ], @[ c, d ] ]];
    NSWindow *window = show_grid(grid, 0, 0);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 76, 1.0);
    NSGridCell *cell = [grid cellForView:a];
    NSView *n = sized(70, 70);
    n.translatesAutoresizingMaskIntoConstraints = YES;
    cell.contentView = n;
    pump();
    ASSERT_TRUE(n.superview == grid && a.superview == grid);
    ASSERT_TRUE(!n.translatesAutoresizingMaskIntoConstraints);
    ASSERT_TRUE([grid cellForView:n] == cell && ![grid cellForView:a]);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 116, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 116, 1.0);
    ASSERT_IN_GRID(grid, n, 0, 0, 70, 70);
    ASSERT_IN_GRID(grid, d, 76, 76, 40, 40);

    cell.contentView = nil;
    pump();
    ASSERT_TRUE(n.superview == grid);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 76, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 66, 1.0);
    cell.contentView = [NSGridCell emptyContentView];
    ASSERT_TRUE(!cell.contentView);

    /* one of another view, also of another grid, leaves that; one which is removed leaves the cell */
    NSView *home = plain(50, 50), *guest = sized(33, 33);
    [home addSubview:guest];
    cell.contentView = guest;
    pump();
    ASSERT_EQ(home.subviews.count, 0);
    ASSERT_IN_GRID(grid, guest, 0, 0, 33, 33);
    [guest removeFromSuperview];
    ASSERT_TRUE(!cell.contentView);
    NSGridView *other = [NSGridView gridViewWithNumberOfColumns:1 rows:1];
    [other cellAtColumnIndex:0 rowIndex:0].contentView = b;
    ASSERT_TRUE(b.superview == other);
    ASSERT_TRUE(![grid cellAtColumnIndex:1 rowIndex:0].contentView);
    [window close];
}

/* The row and the column of a cell say whether a view which comes shows, whatever the program said before */
static void test_grid_cell_hides_its_new_view(void) {
    for (int column = 0; column < 2; column++) {
        NSView *a = sized(10, 10), *n = sized(70, 70), *hidden = sized(20, 20);
        NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, sized(20, 20) ], @[ sized(30, 30), sized(40, 40) ] ]];
        NSGridCell *cell = [grid cellForView:a];
        NSWindow *window = show_grid(grid, 0, 0);
        if (column) [grid columnAtIndex:0].hidden = YES;
        else [grid rowAtIndex:0].hidden = YES;
        cell.contentView = n;
        pump();
        ASSERT_TRUE(a.hidden && n.hidden);
        ASSERT_DOUBLE_EQ(grid.frame.size.width, column ? 40 : 76, 1.0);
        ASSERT_DOUBLE_EQ(grid.frame.size.height, column ? 66 : 40, 1.0);
        cell.contentView = nil;
        ASSERT_TRUE(n.hidden);
        cell.contentView = n;
        if (column) [grid columnAtIndex:0].hidden = NO;
        else [grid rowAtIndex:0].hidden = NO;
        pump();
        ASSERT_TRUE(!n.hidden && a.hidden);
        ASSERT_IN_GRID(grid, n, 0, 0, 70, 70);
        hidden.hidden = YES;
        cell.contentView = hidden;
        ASSERT_TRUE(!hidden.hidden);
        [window close];
    }
    NSView *a = sized(10, 10), *b = sized(10, 10);
    a.hidden = b.hidden = YES;
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a ] ]];
    [grid addRowWithViews:@[ b ]];
    ASSERT_TRUE(!a.hidden && !b.hidden);
}

static void test_grid_rows_columns_and_cells(void) {
    NSView *a = sized(10, 10), *b = sized(20, 20), *inside = plain(5, 5);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b ], @[ sized(30, 30), sized(40, 40) ] ]];
    NSGridCell *cell = [grid cellAtColumnIndex:1 rowIndex:0];
    ASSERT_TRUE(cell && cell.contentView == b);
    ASSERT_TRUE(cell.row == [grid rowAtIndex:0] && cell.column == [grid columnAtIndex:1]);
    ASSERT_TRUE([[grid columnAtIndex:1] cellAtIndex:0] == cell);
    ASSERT_TRUE([grid rowAtIndex:1].gridView == grid && [grid columnAtIndex:1].gridView == grid);
    ASSERT_EQ([grid indexOfRow:[grid rowAtIndex:1]], 1);
    ASSERT_EQ([grid indexOfColumn:[grid columnAtIndex:1]], 1);
    ASSERT_TRUE([grid indexOfRow:[[NSGridView gridViewWithNumberOfColumns:1 rows:1] rowAtIndex:0]] == NSNotFound);
    [b addSubview:inside];
    ASSERT_TRUE([grid cellForView:inside] == cell);
    ASSERT_TRUE(![grid cellForView:grid]);

    /* every row has a cell in every column */
    NSGridRow *one = [grid addRowWithViews:@[ sized(5, 5) ]];
    ASSERT_EQ(one.numberOfCells, 2);
    ASSERT_TRUE([one cellAtIndex:1] && ![one cellAtIndex:1].contentView);
    [grid addRowWithViews:@[ sized(5, 5), sized(5, 5), sized(5, 5) ]];
    ASSERT_EQ(grid.numberOfColumns, 3);
    ASSERT_EQ(one.numberOfCells, 3);
    ASSERT_EQ([grid columnAtIndex:2].numberOfCells, 4);
    ASSERT_EQ([grid addRowWithViews:@[]].numberOfCells, 3);

    /* merged cells are one */
    [one mergeCellsInRange:NSMakeRange(0, 2)];
    ASSERT_TRUE([grid cellAtColumnIndex:1 rowIndex:2] == [grid cellAtColumnIndex:0 rowIndex:2]);
    ASSERT_TRUE([one cellAtIndex:2] != [one cellAtIndex:0]);
}

static void test_grid_removes_rows_and_columns(void) {
    NSView *a = sized(10, 10), *b = sized(20, 20), *c = sized(30, 30), *d = sized(40, 40), *e = sized(50, 50), *f = sized(60, 60);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b ], @[ c, d ], @[ e, f ] ]];
    NSWindow *window = show_grid(grid, 0, 0);
    NSGridRow *removed = [grid rowAtIndex:1], *last = [grid rowAtIndex:2];
    [grid removeRowAtIndex:1];
    pump();
    ASSERT_EQ(grid.numberOfRows, 2);
    ASSERT_TRUE([grid rowAtIndex:1] == last && [grid indexOfRow:removed] == NSNotFound);
    ASSERT_TRUE(!removed.gridView && removed.numberOfCells == 0);
    ASSERT_TRUE(c.superview == grid && ![grid cellForView:c]);
    ASSERT_TRUE([grid cellAtColumnIndex:0 rowIndex:1].contentView == e && [grid cellForView:e].row == last);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 116, 1.0);
    ASSERT_DOUBLE_EQ(grid.frame.size.height, 86, 1.0);
    ASSERT_IN_GRID(grid, e, 0, 26, 50, 50);

    /* its views can come back */
    NSGridRow *row = [grid insertRowAtIndex:1 withViews:@[ c ]];
    pump();
    ASSERT_EQ([grid indexOfRow:row], 1);
    ASSERT_IN_GRID(grid, c, 0, 26, 30, 30);
    ASSERT_IN_GRID(grid, e, 0, 62, 50, 50);
    [grid rowAtIndex:1].hidden = YES;
    [grid removeRowAtIndex:1];
    ASSERT_TRUE(c.hidden);

    [grid removeColumnAtIndex:0];
    pump();
    ASSERT_EQ(grid.numberOfColumns, 1);
    ASSERT_TRUE([grid cellAtColumnIndex:0 rowIndex:0].contentView == b && [grid cellForView:b].column == [grid columnAtIndex:0]);
    ASSERT_DOUBLE_EQ(grid.frame.size.width, 60, 1.0);
    ASSERT_IN_GRID(grid, b, 0, 0, 20, 20);
    ASSERT_IN_GRID(grid, f, 0, 26, 60, 60);
    [grid removeColumnAtIndex:0];
    ASSERT_EQ(grid.numberOfRows, 2);
    ASSERT_EQ(grid.numberOfColumns, 0);
    [grid removeRowAtIndex:0];
    [grid removeRowAtIndex:0];
    pump();
    ASSERT_EQ(grid.numberOfRows, 0);
    [window close];
}

#if !defined(_WIN32) && !defined(__APPLE__)
static void test_grid_refuses_what_appkit_raises_for(void) {
    for (int i = 0; i < 8; i++) {
        fflush(NULL);
        pid_t child = fork();
        if (child == 0) {
            fclose(stderr);
            NSView *a = sized(10, 10), *b = sized(20, 20);
            NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ a, b ], @[ sized(10, 10), sized(20, 20) ] ]];
            if (i > 3 && i < 7) [[grid rowAtIndex:0] mergeCellsInRange:NSMakeRange(0, 2)];
            switch (i) {
                case 0: [grid cellForView:a].contentView = b; break;
                case 1: [grid addRowWithViews:@[ a ]]; break;
                case 2: [grid removeRowAtIndex:2]; break;
                case 3: [grid insertRowAtIndex:3 withViews:@[]]; break;
                case 4: [grid removeRowAtIndex:0]; break;
                case 5: [grid removeColumnAtIndex:1]; break;
                case 6: [grid removeRowAtIndex:1]; _exit(0);
                case 7: [grid cellForView:a].contentView = a; _exit(0);
            }
            _exit(1);
        }
        int status = 0;
        ASSERT_TRUE(child > 0 && waitpid(child, &status, 0) == child);
        if (i < 6) ASSERT_TRUE(WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
        else ASSERT_TRUE(WIFEXITED(status) && WEXITSTATUS(status) == 0);
    }
}
#endif

/* A view with a size of its own which it hugs with one priority */
@interface CROwnSizeView : NSView {
@public
    NSSize own;
}
@end
@implementation CROwnSizeView
- (NSSize)intrinsicContentSize { return own; }
@end

static NSView *hugging(CGFloat w, CGFloat h, float priority) {
    CROwnSizeView *view = [[CROwnSizeView alloc] initWithFrame:NSZeroRect];
    view->own = NSMakeSize(w, h);
    [view setContentHuggingPriority:priority forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentHuggingPriority:priority forOrientation:NSLayoutConstraintOrientationVertical];
    return view;
}

/* A grid stretches a view which hugs its size with less than 250, a stack view too */
static void test_views_which_hug_less_are_stretched(void) {
    const float priorities[] = { 100, 199, 200, 230, 248, 249, 250, 251 };
    for (int i = 0; i < 8; i++) {
        BOOL stretched = priorities[i] < 250;
        NSView *view = hugging(40, 20, priorities[i]);
        NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ view ], @[ sized(150, 60) ] ]];
        NSWindow *window = show_grid(grid, 0, 0);
        ASSERT_IN_GRID(grid, view, 0, 0, stretched ? 150 : 40, 20);
        [window close];

        NSView *a = hugging(40, 20, priorities[i]), *b = hugging(60, 30, priorities[i]);
        window = show(stack_of(@[ a, b ], NO, NSStackViewDistributionGravityAreas), 300, 200);
        if (stretched) {
            ASSERT_FRAME(a, 0, 0, 232, 200);
            ASSERT_FRAME(b, 240, 0, 60, 200);
        } else {
            ASSERT_FRAME(a, 0, 90, 40, 20);
            ASSERT_FRAME(b, 48, 85, 60, 30);
        }
        [window close];
    }
    /* the one which hugs less */
    NSView *a = hugging(40, 20, 251), *b = hugging(60, 30, 240);
    NSWindow *window = show(stack_of(@[ a, b ], NO, NSStackViewDistributionGravityAreas), 300, 200);
    ASSERT_FRAME(a, 0, 90, 40, 20);
    ASSERT_FRAME(b, 48, 0, 252, 200);
    [window close];
}

/* Where the first and the second view of a stack are along it (start, size) when constraints make it 300 x 100 */
static BOOL stack_places(NSStackView *stack, CGFloat start0, CGFloat size0, CGFloat start1, CGFloat size1) {
    NSWindow *window = show_grid(stack, 300, 100);
    NSRect one = stack.arrangedSubviews[0].frame, two = stack.arrangedSubviews[1].frame;
    BOOL same = fabs(one.origin.x - start0) <= 1.0 && fabs(one.size.width - size0) <= 1.0 &&
                fabs(two.origin.x - start1) <= 1.0 && fabs(two.size.width - size1) <= 1.0;
    if (!same) {
        fprintf(stderr, "    at %g, size %g, and at %g, size %g\n", one.origin.x, one.size.width, two.origin.x,
                two.size.width);
    }
    [window close];
    return same;
}

/* Stacks in a stack: along the same axis the room is at the end of the inner one, the first if there are two; across,
   the inner one is as large as its views */
static void test_stack_in_a_stack_takes_the_room(void) {
    const NSStackViewDistribution gravity = NSStackViewDistributionGravityAreas, fill = NSStackViewDistributionFill;
#define PAIR(vertical, distribution) stack_of(@[ hugging(40, 20, 250), hugging(60, 20, 250) ], vertical, distribution)
    for (int i = 0; i < 2; i++) {
        NSStackViewDistribution outer = i ? fill : gravity;
        ASSERT_TRUE(stack_places(stack_of(@[ PAIR(NO, gravity), hugging(80, 20, 250) ], NO, outer), 0, 212, 220, 80));
        ASSERT_TRUE(stack_places(stack_of(@[ hugging(80, 20, 250), PAIR(NO, gravity) ], NO, outer), 0, 80, 88, 212));
        ASSERT_TRUE(stack_places(stack_of(@[ PAIR(NO, gravity), PAIR(NO, gravity) ], NO, outer), 0, 184, 192, 108));
        NSStackView *column = stack_of(@[ hugging(40, 20, 250) ], YES, gravity);
        ASSERT_TRUE(stack_places(stack_of(@[ column, hugging(80, 20, 250) ], NO, outer), 0, 212, 220, 80));
    }
    /* a filling one has no room at its end */
    ASSERT_TRUE(stack_places(stack_of(@[ PAIR(NO, fill), hugging(80, 20, 250) ], NO, gravity), 0, 108, 116, 80));
    ASSERT_TRUE(stack_places(stack_of(@[ hugging(80, 20, 250), PAIR(NO, fill) ], NO, fill), 0, 184, 192, 108));
    /* a row in a column, a column of two views in a row */
    ASSERT_TRUE(stack_places(stack_of(@[ PAIR(NO, gravity), hugging(80, 20, 250) ], YES, gravity), 96, 108, 110, 80));
    ASSERT_TRUE(stack_places(stack_of(@[ PAIR(YES, gravity), hugging(80, 20, 250) ], NO, gravity), 0, 60, 68, 80));
#undef PAIR
}

/* Where the last view of the first row starts in a grid 300 wide */
static CGFloat last_column_start(NSArray<NSArray<NSView *> *> *rows, CGFloat firstWidth) {
    NSGridView *grid = [NSGridView gridViewWithViews:rows];
    if (firstWidth > 0) [grid columnAtIndex:0].width = firstWidth;
    NSWindow *window = show_grid(grid, 300, 0);
    CGFloat x = rows[0].lastObject.frame.origin.x;
    [window close];
    return x;
}

/* A grid wider than its views: the column with the fewest views takes the room, the first of those which have the same
   number, but not one without views or with a width of its own */
static void test_grid_shares_the_extra_width(void) {
    NSView *none = [NSGridCell emptyContentView];
#ifndef __APPLE__ /* (with the same number AppKit takes any column or row, mostly the first) */
    ASSERT_DOUBLE_EQ(last_column_start(@[ @[ sized(40, 20), sized(30, 20) ] ], 0), 270, 1.0);
    ASSERT_DOUBLE_EQ(last_column_start(@[ @[ sized(40, 20), none, sized(30, 20) ] ], 0), 270, 1.0);
#endif
    ASSERT_DOUBLE_EQ(last_column_start(@[ @[ sized(40, 20), sized(30, 20) ], @[ sized(50, 20), none ] ], 0), 56, 1.0);
    ASSERT_DOUBLE_EQ(last_column_start(@[ @[ sized(40, 20), sized(30, 20) ], @[ none, sized(50, 20) ] ], 0), 250, 1.0);
    ASSERT_DOUBLE_EQ(last_column_start(@[ @[ none, sized(40, 20) ] ], 0), 6, 1.0);
    ASSERT_DOUBLE_EQ(last_column_start(@[ @[ sized(40, 20), sized(30, 20) ] ], 100), 106, 1.0);

    /* a column which its views fill takes it if they do not hug a width */
    NSView *loose = sized(0, 20), *first = sized(40, 20);
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ first, loose ] ]];
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
    NSWindow *window = show_grid(grid, 300, 0);
    ASSERT_IN_GRID(grid, first, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, loose, 46, 0, 254, 20);
    [window close];

    /* a stack hugs its views in a column wider than them, at the place which its cell gives it */
    NSStackView *left = stack_of(@[ sized(40, 20), sized(40, 20) ], NO, NSStackViewDistributionGravityAreas);
    NSStackView *middle = stack_of(@[ sized(40, 20), sized(40, 20) ], NO, NSStackViewDistributionGravityAreas);
    NSStackView *right = stack_of(@[ sized(40, 20), sized(40, 20) ], NO, NSStackViewDistributionGravityAreas);
    grid = [NSGridView
        gridViewWithViews:@[ @[ sized(20, 20), sized(200, 20) ], @[ none, left ], @[ none, middle ], @[ none, right ] ]];
    [grid cellForView:middle].xPlacement = NSGridCellPlacementCenter;
    [grid cellForView:right].xPlacement = NSGridCellPlacementTrailing;
    window = show_grid(grid, 0, 0);
    ASSERT_IN_GRID(grid, left, 26, 26, 88, 20);
    ASSERT_IN_GRID(grid, middle, 82, 52, 88, 20);
    ASSERT_IN_GRID(grid, right, 138, 78, 88, 20);
    [window close];
}

/* The same for the rows of a grid higher than its views */
static void test_grid_shares_the_extra_height(void) {
    NSView *a, *b;
    NSGridView *grid;
    NSWindow *window;
#ifndef __APPLE__
    a = sized(40, 20);
    b = sized(50, 20);
    NSView *c = sized(60, 20);
    grid = [NSGridView gridViewWithViews:@[ @[ a ], @[ b ], @[ c ] ]];
    grid.yPlacement = NSGridCellPlacementTop;
    window = show_grid(grid, 0, 200);
    ASSERT_IN_GRID(grid, a, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, b, 0, 154, 50, 20);
    ASSERT_IN_GRID(grid, c, 0, 180, 60, 20);
    [window close];
#endif

    a = sized(40, 20);
    b = sized(50, 20);
    grid = [NSGridView gridViewWithViews:@[ @[ a, sized(30, 20) ], @[ b, [NSGridCell emptyContentView] ] ]];
    grid.yPlacement = NSGridCellPlacementTop;
    window = show_grid(grid, 0, 100);
    ASSERT_IN_GRID(grid, a, 0, 0, 40, 20);
    ASSERT_IN_GRID(grid, b, 0, 26, 50, 20);
    [window close];

    a = sized(40, 20);
    grid = [NSGridView gridViewWithViews:@[ @[ a ] ]];
    grid.xPlacement = NSGridCellPlacementCenter;
    grid.yPlacement = NSGridCellPlacementCenter;
    window = show_grid(grid, 300, 200);
    ASSERT_IN_GRID(grid, a, 130, 90, 40, 20);
    [window close];

    /* views on one baseline stay at the top of a row which grows */
    NSTextField *one = label(@"One"), *two = label(@"Two");
    grid = [NSGridView gridViewWithViews:@[ @[ one, two ], @[ sized(10, 20), sized(10, 20) ] ]];
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    window = show_grid(grid, 0, 200);
    ASSERT_DOUBLE_EQ(NSMaxY(one.frame), 200, 1.0);
    ASSERT_DOUBLE_EQ(NSMaxY(two.frame), 200, 1.0);
    [window close];
}

void run_view_layout_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_frames_are_in_the_superviews_coordinates);
    RUN_TEST(test_masks_follow_the_superviews_direction);
    RUN_TEST(test_hit_test_follows_the_direction);
    RUN_TEST(test_conversions_follow_a_set_frame_at_once);
    RUN_TEST(test_conversions_in_a_scroll_view_follow_a_set_frame);
    RUN_TEST(test_buttons_run_down);
    RUN_TEST(test_popup_buttons_run_down);
    RUN_TEST(test_text_fields_run_down);
    RUN_TEST(test_sliders_run_down);
    RUN_TEST(test_segmented_controls_run_down);
    RUN_TEST(test_progress_indicators_run_down);
    RUN_TEST(test_progress_indicators_keep_their_place);
    RUN_TEST(test_other_views_run_up);
#ifndef __APPLE__
    RUN_TEST(test_hit_test_of_views_without_a_widget);
#endif
    RUN_TEST(test_labels_have_alignment_insets);
    RUN_TEST(test_default_hugging);
    RUN_TEST(test_stack_discards_frames);
    RUN_TEST(test_stack_fill_stretches_the_first);
    RUN_TEST(test_stack_fill_and_views_without_a_width);
    RUN_TEST(test_stack_equal_spacing_and_centering);
    RUN_TEST(test_stack_fill_proportionally);
    RUN_TEST(test_split_view_is_flipped);
    RUN_TEST(test_split_view_panes_follow_the_order_of_the_subviews);
    RUN_TEST(test_split_view_arranged_panes_keep_their_order);
    RUN_TEST(test_split_view_insert_moves_an_arranged_view);
    RUN_TEST(test_split_view_remove_takes_the_view_out);
    RUN_TEST(test_split_view_possible_positions);
    RUN_TEST(test_stack_alignment_belongs_to_the_orientation);
#if !defined(_WIN32) && !defined(__APPLE__)
    RUN_TEST(test_split_view_insert_out_of_range);
#endif
    RUN_TEST(test_split_view_holding_priorities_stay_with_the_places);
    RUN_TEST(test_split_view_new_pane_holds_its_size);
    RUN_TEST(test_split_view_hidden_pane_gives_its_room);
    RUN_TEST(test_split_view_divider_beside_a_hidden_pane);
#ifndef __APPLE__
    RUN_TEST(test_split_view_dragged_divider_counts_hidden_panes);
    RUN_TEST(test_split_view_collapsed_pane_shows_elsewhere);
#endif
    RUN_TEST(test_split_view_position_reaches_the_views_in_the_panes);
    RUN_TEST(test_layout_subtree_calls_layout_where_it_is_needed);
    RUN_TEST(test_layout_subtree_gives_the_frames_at_once);
    RUN_TEST(test_split_view_hidden_view_of_an_item_keeps_its_room);
    RUN_TEST(test_split_view_controller_replaces_its_items);
    RUN_TEST(test_set_frame_goes_through_size_and_origin);
    RUN_TEST(test_an_observed_frame_arrives);
    RUN_TEST(test_layout_calls_an_overridden_set_frame);
    RUN_TEST(test_masks_and_split_views_call_an_overridden_set_frame);
    RUN_TEST(test_layout_calls_an_overridden_set_frame_size_or_origin);
    RUN_TEST(test_layout_keeps_what_an_overridden_set_frame_does);
    RUN_TEST(test_bounds_follow_the_frame_at_once);
    RUN_TEST(test_autoresizing_applies_once_to_a_set_frame);
    RUN_TEST(test_masks_share_the_change_in_proportion);
#ifndef __APPLE__
    RUN_TEST(test_masks_are_as_fast_as_constraints);
#endif
    RUN_TEST(test_moved_view_keeps_its_frame);
    RUN_TEST(test_hidden_views_have_their_frame);
    RUN_TEST(test_hidden_views_keep_their_room);
    RUN_TEST(test_the_room_of_a_hidden_control_follows_its_content);
    RUN_TEST(test_the_stack_says_whether_hidden_views_keep_their_room);
    RUN_TEST(test_hidden_views_take_no_room_in_a_stack);
    RUN_TEST(test_autoresizes_subviews_off);
    RUN_TEST(test_scroll_view_content_size);
    RUN_TEST(test_document_keeps_its_frame);
    RUN_TEST(test_sizable_document_follows_the_clip_view);
    RUN_TEST(test_document_has_the_size_of_its_constraints);
    RUN_TEST(test_table_document_fills_the_clip_view);
    RUN_TEST(test_scroll_view_groove_border);
    RUN_TEST(test_scroll_view_is_flipped);
    RUN_TEST(test_custom_box_content);
    RUN_TEST(test_box_title_positions);
    RUN_TEST(test_box_title_of_other_types);
    RUN_TEST(test_box_title_in_layout);
    RUN_TEST(test_box_size_to_fit);
    RUN_TEST(test_round_buttons_hug_their_size);
    RUN_TEST(test_form_beside_a_list_keeps_its_width);
    RUN_TEST(test_help_button_stays_round_when_its_row_is_pushed);
    RUN_TEST(test_the_first_of_equal_views_is_stretched);
    RUN_TEST(test_fields_do_not_hug_a_width);
    RUN_TEST(test_a_field_is_stretched_beside_a_control);
    RUN_TEST(test_popup_buttons_are_equally_high);
    RUN_TEST(test_a_window_grows_for_constraints_above_500);
    RUN_TEST(test_a_window_is_no_smaller_than_its_split_panes_need);
    RUN_TEST(test_split_panes_come_back_after_a_small_window);
    RUN_TEST(test_a_split_pane_grows_to_what_it_needs);
    RUN_TEST(test_controls_have_an_intrinsic_size);
    RUN_TEST(test_subclass_intrinsic_size_places_the_view);
    RUN_TEST(test_fitting_size_of_nested_containers);
    RUN_TEST(test_grid_gives_the_slider_row_the_room);
    RUN_TEST(test_grid_default_spacing);
    RUN_TEST(test_grid_places_views_at_the_top);
    RUN_TEST(test_grid_keeps_the_room_of_hidden_views);
    RUN_TEST(test_grid_hides_the_views_of_a_hidden_column);
    RUN_TEST(test_grid_cell_takes_a_view);
    RUN_TEST(test_grid_cell_hides_its_new_view);
    RUN_TEST(test_grid_rows_columns_and_cells);
    RUN_TEST(test_grid_removes_rows_and_columns);
#if !defined(_WIN32) && !defined(__APPLE__)
    RUN_TEST(test_grid_refuses_what_appkit_raises_for);
#endif
    RUN_TEST(test_views_which_hug_less_are_stretched);
    RUN_TEST(test_stack_in_a_stack_takes_the_room);
    RUN_TEST(test_grid_shares_the_extra_width);
    RUN_TEST(test_grid_shares_the_extra_height);
}
