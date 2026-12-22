/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A view which animates the way a visualization does, for the tests of the occlusion state (test_occlusion.m,
 * test_win32_appearance.m). Included by one test file of a program only.
 */
#ifndef APEKITTEN_OCCLUSION_TICKER_H
#define APEKITTEN_OCCLUSION_TICKER_H

#import <Cocoa/Cocoa.h>

/* A view which counts how often it is drawn */
@interface CROccView : NSView {
@public
    int draws;
}
@end

@implementation CROccView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    draws++;
}
@end

/* What a visualization's controller does: ticks (and asks its view to be drawn) only while the view can be seen,
   which it learns from viewDidAppear / viewDidDisappear and the occlusion state of its window */
@interface CROccController : NSViewController {
@public
    int appeared, disappeared, ticks, occlusionChanges;
    NSTimer *timer;
}
@end

@implementation CROccController
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [timer invalidate];
}
- (BOOL)seen {
    NSWindow *window = self.view.window;
    return window && window.isVisible && (window.occlusionState & NSWindowOcclusionStateVisible);
}
- (void)update {
    if (![self seen]) {
        [timer invalidate];
        timer = nil;
        return;
    }
    if (timer) return;
    __weak CROccController *weakSelf = self;
    timer = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *t) {
        (void)t;
        CROccController *c = weakSelf;
        if (!c) return;
        if (![c seen]) {
            [c update];
            return;
        }
        c->ticks++;
        c.view.needsDisplay = YES;
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)windowOcclusionChanged:(NSNotification *)n {
    if (n.object != self.view.window) return;
    occlusionChanges++;
    [self update];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowOcclusionChanged:)
                                               name:NSWindowDidChangeOcclusionStateNotification object:nil];
}
- (void)viewDidAppear {
    [super viewDidAppear];
    appeared++;
    [self update];
}
- (void)viewDidDisappear {
    [super viewDidDisappear];
    disappeared++;
    [self update];
}
@end

#endif
