/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSProgressIndicator: a bar or a spinner, with a value or without one */

#import "_CRControls.h"

@implementation NSProgressIndicator {
    BOOL _animating;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _indeterminate = YES;
        _displayedWhenStopped = YES;
        _maxValue = 100.0;
        _bezeled = YES;
        _usesThreadedAnimation = YES;
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                         forOrientation:NSLayoutConstraintOrientationVertical];
        [self _updatePeer];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    return _crb_progress_create();
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    NSSize size = self.intrinsicContentSize;
    if (outW) *outW = size.width > 0 ? (int)size.width : 0;
    if (outH) *outH = size.height > 0 ? (int)size.height : 0;
}

/* As in AppKit an indicator which is stopped and not displayed then is not hidden: it has its place, but the pointer
   goes through it (also when it shows a value, which it does all the same). */
- (NSView *)hitTest:(NSPoint)point {
    return _animating || _displayedWhenStopped ? [super hitTest:point] : nil;
}

/* --- What shows --- */

/* Nothing of the window can be seen: it is closed, minimized or on another workspace. (A window which keeps no such state,
   that of a popover, is taken for one which can be seen.) */
- (BOOL)_windowIsOutOfSight {
    NSWindow *window = self.window;
    return window && [window _crTellsControllers] && !(window.occlusionState & NSWindowOcclusionStateVisible);
}

- (void)_updatePeer {
    if (!_peer) return;
    CRProgressLook look;
    if (_style == NSProgressIndicatorStyleBar) look = _indeterminate ? CRProgressLookBusyBar : CRProgressLookBar;
    else look = _indeterminate ? CRProgressLookSpinner : CRProgressLookRing;
    double range = _maxValue - _minValue;
    double fraction = range > 0 ? (_doubleValue - _minValue) / range : 0;
    if (!(fraction > 0)) fraction = 0;
    if (fraction > 1) fraction = 1;
    BOOL shown = !_indeterminate || _animating || _displayedWhenStopped;
    BOOL running = _indeterminate && _animating && ![self _windowIsOutOfSight];
    _crb_progress_update(_peer, look, fraction, shown, running);
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:NSWindowDidChangeOcclusionStateNotification object:nil];
    if (!newWindow) return;
    [center addObserver:self
               selector:@selector(_windowSightChanged:)
                   name:NSWindowDidChangeOcclusionStateNotification
                 object:newWindow];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self _updatePeer];
}

- (void)_windowSightChanged:(NSNotification *)notification {
    (void)notification;
    [self _updatePeer];
}

/* --- Properties --- */

- (void)setStyle:(NSProgressIndicatorStyle)style {
    if (_style == style) return;
    _style = style;
    [self _updatePeer];
    [self _invalidateAutoLayout];
}

- (void)setControlSize:(NSUInteger)controlSize {
    if (_controlSize == controlSize) return;
    _controlSize = controlSize;
    [self _invalidateAutoLayout];
}

- (void)setIndeterminate:(BOOL)indeterminate {
    _indeterminate = indeterminate;
    [self _updatePeer];
}

- (void)setDisplayedWhenStopped:(BOOL)displayedWhenStopped {
    _displayedWhenStopped = displayedWhenStopped;
    [self _updatePeer];
}

/* (a new range leaves the value as it is, also outside of the range) */
- (void)setMinValue:(double)minValue {
    _minValue = minValue;
    [self _updatePeer];
}

- (void)setMaxValue:(double)maxValue {
    _maxValue = maxValue;
    [self _updatePeer];
}

- (void)setDoubleValue:(double)doubleValue {
    if (!(doubleValue < _maxValue)) doubleValue = _maxValue; /* (what is no number becomes the maximum, as in AppKit) */
    if (doubleValue < _minValue) doubleValue = _minValue;
    _doubleValue = doubleValue;
    [self _updatePeer];
}

- (void)incrementBy:(double)delta {
    self.doubleValue = _doubleValue + delta;
}

- (void)startAnimation:(id)sender {
    (void)sender;
    _animating = YES;
    [self _updatePeer];
}

- (void)stopAnimation:(id)sender {
    (void)sender;
    _animating = NO;
    [self _updatePeer];
}

/* A bar keeps its width */
- (void)sizeToFit {
    NSSize wanted = self.intrinsicContentSize, size = self.frame.size;
    if (wanted.width > 0) size.width = wanted.width;
    if (wanted.height > 0) size.height = wanted.height;
    [self setFrameSize:size];
}

@end
