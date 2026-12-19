/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSScreen: the monitor of a window (backend/_crb_window.h). No toolkit header or type. */

#import "_CRWindow.h"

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

/* As in AppKit: the screen of the key window, the primary one when there is no window */
+ (NSScreen *)mainScreen {
    NSWindow *key = _CRActiveWindow();
    return [self _screenForWindowPeer:key ? [key _windowPeer] : NULL];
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
