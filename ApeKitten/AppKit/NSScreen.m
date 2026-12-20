/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSScreen: the monitor of a window (backend/_crb_window.h). No toolkit header or type. */

#import "_CRWindow.h"
#import "_CRDrawing.h"
#import <pthread.h>

/* What the main thread last saw of the main screen, for the other threads */
static pthread_mutex_t g_screenLock = PTHREAD_MUTEX_INITIALIZER;
static NSRect g_mainFrame = { { 0, 0 }, { 1920, 1080 } };
static CGFloat g_mainScale = 1.0;

/* Tests: a scale which every screen and window without a scale of its own reports (0: the real one) */
CGFloat _CRBackingScaleOverride = 0.0;

@implementation NSScreen {
    NSRect _frame;
    CGFloat _scale;
}

/* The screen the window is on (its monitor: geometry and scale factor); the primary monitor for NULL or for a
   window which is not shown yet */
+ (NSScreen *)_screenForWindowPeer:(CRWindowPeer)peer {
    NSScreen *s = [[NSScreen alloc] init];
    s->_frame = NSMakeRect(0, 0, 1920, 1080);
    s->_scale = 1.0;
    NSRect frame;
    CGFloat scale;
    if (_crb_screen_info(peer, &frame, &scale)) {
        s->_frame = frame;
        s->_scale = scale;
    }
    return s;
}

/* As in AppKit: the screen of the key window, the primary one when there is no window. Only the main thread may ask
   the windows and the toolkit; another one (it wants the scale for a picture it draws) gets what that saw last. */
+ (NSScreen *)mainScreen {
    if (!_CRIsMainThread()) {
        NSScreen *s = [[NSScreen alloc] init];
        pthread_mutex_lock(&g_screenLock);
        s->_frame = g_mainFrame;
        s->_scale = g_mainScale;
        pthread_mutex_unlock(&g_screenLock);
        return s;
    }
    NSWindow *key = _CRActiveWindow();
    NSScreen *s = [self _screenForWindowPeer:key ? [key _windowPeer] : NULL];
    pthread_mutex_lock(&g_screenLock);
    g_mainFrame = s->_frame;
    g_mainScale = s->_scale;
    pthread_mutex_unlock(&g_screenLock);
    return s;
}

+ (NSArray<NSScreen *> *)screens {
    return @[ [self mainScreen] ];
}

- (NSRect)frame { return _frame; }
- (NSRect)visibleFrame { return _frame; }
- (CGFloat)backingScaleFactor {
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    return _scale > 0.0 ? _scale : 1.0;
}

@end
