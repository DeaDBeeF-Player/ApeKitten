/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSProgressIndicator: a spinner */

#import "_CRControls.h"

@implementation NSProgressIndicator {
    BOOL _animating;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _displayedWhenStopped = YES;
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                         forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    return _crb_spinner_create();
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 32;
    if (outH) *outH = 32;
}

/* As in AppKit an indicator which is stopped and not displayed then is not hidden: it has its place, but the pointer
   goes through it. (The peer paints nothing while it is stopped.) */
- (NSView *)hitTest:(NSPoint)point {
    return _animating || _displayedWhenStopped ? [super hitTest:point] : nil;
}

- (void)startAnimation:(id)sender {
    (void)sender;
    _animating = YES;
    if (_peer) _crb_spinner_set_running(_peer, YES);
}

- (void)stopAnimation:(id)sender {
    (void)sender;
    _animating = NO;
    if (_peer) _crb_spinner_set_running(_peer, NO);
}

@end
