/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSScreen: the monitor of a window (backend/_crb_window.h). No toolkit header or type. */

#import "_CRWindow.h"
#import "_CRDrawing.h"
#import <math.h>
#import <pthread.h>

/* What the main thread last saw of the main screen, for the other threads */
static pthread_mutex_t g_screenLock = PTHREAD_MUTEX_INITIALIZER;
static NSRect g_mainFrame = { { 0, 0 }, { 1920, 1080 } };
static NSRect g_mainVisibleFrame = { { 0, 0 }, { 1920, 1080 } };
static CGFloat g_mainScale = 1.0;

/* Whether g_mainScale is still the scale of the main screen, and the window it is of. Only the main thread uses them. */
static BOOL g_mainScaleHolds;
static CRWindowPeer g_mainScalePeer;

/* Tests: a scale which every screen and window without a scale of its own reports (0: the real one) */
CGFloat _CRBackingScaleOverride = 0.0;
CGFloat _CRMonitorScaleForTest = 0.0;

void _CRScreensChanged(void) { g_mainScaleHolds = NO; }

CGFloat _CRMainScreenScale(void) {
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    if (_CRIsMainThread()) {
        NSWindow *key = _CRActiveWindow();
        CRWindowPeer peer = key ? [key _windowPeer] : NULL;
        if (!g_mainScaleHolds || peer != g_mainScalePeer) (void)[NSScreen mainScreen];
    }
    pthread_mutex_lock(&g_screenLock);
    CGFloat scale = g_mainScale;
    pthread_mutex_unlock(&g_screenLock);
    return scale > 0.0 ? scale : 1.0;
}

enum { kMaxScreens = 16 };

@implementation NSScreen {
    NSRect _frame;
    NSRect _visibleFrame;
    CGFloat _scale;
}

+ (NSScreen *)_screenWithFrame:(NSRect)frame visibleFrame:(NSRect)visibleFrame scale:(CGFloat)scale {
    NSScreen *s = [[NSScreen alloc] init];
    s->_frame = frame;
    s->_visibleFrame = visibleFrame;
    s->_scale = scale;
    return s;
}

/* The part of the monitor with this frame which windows may use, as the list of the monitors has it; the frame if the
   monitor is not in it */
static NSRect _cr_visible_frame_of(NSRect frame) {
    NSRect frames[kMaxScreens], visible[kMaxScreens];
    CGFloat scales[kMaxScreens];
    int count = _crb_screens(frames, visible, scales, kMaxScreens);
    for (int i = 0; i < count; i++) {
        if (fabs(NSMinX(frames[i]) - NSMinX(frame)) < 0.5 && fabs(NSMinY(frames[i]) - NSMinY(frame)) < 0.5 &&
            fabs(NSWidth(frames[i]) - NSWidth(frame)) < 0.5 && fabs(NSHeight(frames[i]) - NSHeight(frame)) < 0.5) {
            return visible[i];
        }
    }
    return frame;
}

/* The screen the window is on (its monitor: geometry and scale factor); the primary monitor for NULL or for a
   window which is not shown yet */
+ (NSScreen *)_screenForWindowPeer:(CRWindowPeer)peer {
    NSRect frame = NSMakeRect(0, 0, 1920, 1080);
    NSRect visibleFrame = frame;
    CGFloat scale = 1.0;
    NSRect known;
    CGFloat knownScale;
    if (_crb_screen_info(peer, &known, &knownScale)) {
        frame = known;
        visibleFrame = _cr_visible_frame_of(known);
        scale = _CRMonitorScaleForTest > 0.0 ? _CRMonitorScaleForTest : knownScale;
    }
    return [self _screenWithFrame:frame visibleFrame:visibleFrame scale:scale];
}

/* As in AppKit: the screen of the key window, the primary one when there is no window. Only the main thread may ask
   the windows and the toolkit; another one (it wants the scale for a picture it draws) gets what that saw last. */
+ (NSScreen *)mainScreen {
    if (!_CRIsMainThread()) {
        pthread_mutex_lock(&g_screenLock);
        NSScreen *s = [self _screenWithFrame:g_mainFrame visibleFrame:g_mainVisibleFrame scale:g_mainScale];
        pthread_mutex_unlock(&g_screenLock);
        return s;
    }
    NSWindow *key = _CRActiveWindow();
    CRWindowPeer peer = key ? [key _windowPeer] : NULL;
    g_mainScalePeer = peer;
    g_mainScaleHolds = _crb_screens_watch(); /* (before the question: what changes meanwhile counts) */
    NSScreen *s = [self _screenForWindowPeer:peer];
    pthread_mutex_lock(&g_screenLock);
    g_mainFrame = s->_frame;
    g_mainVisibleFrame = s->_visibleFrame;
    g_mainScale = s->_scale;
    pthread_mutex_unlock(&g_screenLock);
    return s;
}

/* As in AppKit: every monitor, the first one is the primary one (the one with the menu bar on macOS). Other threads get
   the main screen only. */
+ (NSArray<NSScreen *> *)screens {
    if (!_CRIsMainThread()) return @[ [self mainScreen] ];
    NSRect frames[kMaxScreens], visible[kMaxScreens];
    CGFloat scales[kMaxScreens];
    int count = _crb_screens(frames, visible, scales, kMaxScreens);
    if (count <= 0) return @[ [self mainScreen] ];
    NSMutableArray<NSScreen *> *screens = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (int i = 0; i < count; i++) {
        [screens addObject:[self _screenWithFrame:frames[i] visibleFrame:visible[i] scale:scales[i]]];
    }
    return screens;
}

- (NSRect)frame { return _frame; }

/* Without the panels, docks and task bars of the desktop, as far as the system tells (GTK 4 only on X11; without a
   window manager nothing is left out) */
- (NSRect)visibleFrame { return _visibleFrame; }

- (CGFloat)backingScaleFactor {
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    return _scale > 0.0 ? _scale : 1.0;
}

@end
