/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The colour panel: one window for the whole program, not modal, for its own target and for the color well which was
 * clicked last. Every change of the user applies at once; closing the panel (its close button, Escape) keeps the colour.
 * What is in it is in _CRColorPicker.m; no toolkit header or type here.
 */

#import "_CRContainers.h"
#import "_CRColorPicker.h"
#import "_CRColorPanel.h"
#import "_CRWindow.h"
#import "backend/_crb_panel.h"
#import "../Foundation/_CRLocalization.h"
#include <math.h>

#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSColorPanel () <_CRColorPickerOwner>
@end

@implementation NSColorPanel {
    _CRColorPickerView *_picker; /* made when the panel is first shown */
    NSColor *_color;
    __weak NSColorWell *_well;
    BOOL _tellingWell;
    BOOL _eyedropping;
    __weak NSWindow *_opensOver; /* only while it is opened */
    NSPoint _place; /* where it is opened now, if _placeSize is not zero */
    NSSize _placeSize;
    NSTimer *_placeTimer;
    BOOL _placeKnown, _movedByUser;
    NSPoint _openedAt, _topLeft; /* the top left of the whole window: when it was opened, and where the user left it */
}

static NSColorPanel *g_panel;

+ (NSColorPanel *)sharedColorPanel {
    if (!g_panel) {
        NSSize size = [_CRColorPickerView sizeWithAlpha:YES];
        g_panel = [[NSColorPanel alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                            NSWindowStyleMaskUtilityWindow
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        g_panel.title = _CRLocalized(@"Color");
        g_panel.worksWhenModal = YES;
        g_panel.crCentersWhenFirstShown = YES; /* without a color well (else see -_placeBeforeFirstShow) */
        g_panel->_continuous = YES;
        g_panel->_showsAlpha = YES;
        g_panel->_color = [NSColor whiteColor];
    }
    return g_panel;
}

+ (BOOL)sharedColorPanelExists { return g_panel != nil; }

- (_CRColorPickerView *)_crPicker {
    if (!_picker) {
        NSSize size = [_CRColorPickerView sizeWithAlpha:_showsAlpha];
        _picker = [[_CRColorPickerView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        _picker.owner = self;
        _picker.showsAlpha = _showsAlpha;
        _picker.color = _color;
        [_picker keepOldColor];
        self.contentView = _picker;
        [self setContentSize:size];
    }
    return _picker;
}

- (NSColor *)color { return _color; }
- (void)setColor:(NSColor *)color {
    if (!color) return;
    _color = color;
    _picker.color = color;
}

- (void)setShowsAlpha:(BOOL)showsAlpha {
    if (_showsAlpha == showsAlpha) return;
    _showsAlpha = showsAlpha;
    if (!_picker) return;
    _picker.showsAlpha = showsAlpha;
    [self setContentSize:[_CRColorPickerView sizeWithAlpha:showsAlpha]];
}

/* --- Showing and closing --- */

/* Shown with the keys, also by -orderFront:, for Escape and the fields. The colour it opens with is the old one. */
- (void)_crShow {
    _CRColorPickerView *picker = [self _crPicker];
    __weak _CRColorPickerView *weakPicker = picker;
    picker.showsEyedropper = _crb_eyedropper_available(^{ weakPicker.showsEyedropper = YES; });
    if (!self.visible) {
        [picker keepOldColor];
        NSWindow *owner = _well.window ?: _CRActiveWindow();
        for (NSWindow *parent = owner; parent; parent = [parent _crAttachedParent] ?: parent.sheetParent) owner = parent;
        if (owner != self && [owner _windowPeer] && [self _windowPeer]) {
            _crb_window_set_owner([self _windowPeer], [owner _windowPeer]);
        }
        [picker resetFocus]; /* before it is shown: else GTK 4 gives the focus to the first field, which selects its text */
        _opensOver = owner;
        _placeSize = NSZeroSize;
        [super makeKeyAndOrderFront:nil];
        _opensOver = nil;
        if (_placeSize.width > 0) [self openAt:_place size:_placeSize];
        [self noteOpened];
        [picker resetFocus];
        return;
    }
    [super makeKeyAndOrderFront:nil];
}

/* --- Where it opens ---
   Beside the popover with the well, or beside the well, so that it covers neither. A place which the program gave it, or
   to which the user has moved it since the program was started, stays, as in AppKit, which always opens it where it was.
   Where the system does not let a program place its windows (Wayland) nothing of this has an effect. */

- (void)_placeBeforeFirstShow {
    [super _placeBeforeFirstShow];
    NSColorWell *well = _well;
    NSWindow *over = _opensOver;
    CRWindowPeer peer = [self _windowPeer];
    if (!over || !peer || [self _placeWasChosen] || self.frameAutosaveName.length > 0) return;
    NSSize size = [_CRColorPickerView sizeWithAlpha:_showsAlpha];
    NSRect frames[16], visible[16];
    CGFloat scales[16];
    int count = _crb_screens(frames, visible, scales, 16);
    if (count <= 0) return;
    if (_movedByUser) {
        for (int i = 0; i < count; i++) {
            if (!NSPointInRect(NSMakePoint(_topLeft.x + size.width / 2, _topLeft.y - 10), visible[i])) continue;
            [self openAt:_topLeft size:size];
            return;
        }
    }
    if (!well || over == self || ![over _windowPeer]) return;
    NSRect beside;
    if (![well _peer] || !_crb_view_popover_frame([well _peer], &beside)) {
        beside = [well.window convertRectToScreen:[well convertRect:well.bounds toView:nil]];
    }
    /* first to the monitor of the other window: its scale can be another one */
    _crb_window_center_over(peer, [over _windowPeer], (int)size.width, (int)size.height);
    NSPoint offset = [self _placementOffset];
    size.width -= 2 * offset.x;
    size.height += (offset.y > 0 ? offset.y : 40) - offset.x; /* (X11 does not tell the title bar before) */
    int screen = 0;
    for (int i = 0; i < count; i++) {
        if (NSPointInRect(NSMakePoint(NSMidX(beside), NSMidY(beside)), frames[i])) screen = i;
    }
    [self openAt:_CRColorPanelPlace(beside, size, visible[screen]) size:size];
}

/* Now, and again when it is shown: a window manager may put a small window which belongs to another one where it likes */
- (void)openAt:(NSPoint)topLeft size:(NSSize)size {
    _place = topLeft;
    _placeSize = size;
    _crb_window_move_to([self _windowPeer], topLeft, (int)size.width, (int)size.height);
}

/* On the right if there is room for it, else on the left, below or above */
NSPoint _CRColorPanelPlace(NSRect beside, NSSize size, NSRect area) {
    const CGFloat gap = 12;
    NSPoint p = NSMakePoint(NSMaxX(beside) + gap, NSMaxY(beside));
    if (p.x + size.width > NSMaxX(area)) p.x = NSMinX(beside) - gap - size.width;
    if (p.x < NSMinX(area)) {
        p = NSMakePoint(NSMinX(beside), NSMinY(beside) - gap);
        if (p.y - size.height < NSMinY(area)) p.y = NSMaxY(beside) + gap + size.height;
    }
    p.x = fmax(fmin(p.x, NSMaxX(area) - size.width), NSMinX(area));
    p.y = fmin(fmax(p.y, NSMinY(area) + size.height), NSMaxY(area));
    return p;
}

- (BOOL)getTopLeft:(NSPoint *)topLeft {
    NSSize size = [_CRColorPickerView sizeWithAlpha:_showsAlpha];
    return [self _windowPeer] && _crb_window_top_left([self _windowPeer], (int)size.width, (int)size.height, topLeft);
}

/* Where the window came to be, a moment later: a window manager has a say in it. From there the user moves it. */
- (void)noteOpened {
    _placeKnown = NO;
    [_placeTimer invalidate];
    __weak NSColorPanel *weakSelf = self;
    _placeTimer = [NSTimer timerWithTimeInterval:0.3 repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        NSColorPanel *panel = weakSelf;
        if (panel) panel->_placeKnown = panel.visible && [panel getTopLeft:&panel->_openedAt];
    }];
    [[NSRunLoop currentRunLoop] addTimer:_placeTimer forMode:NSRunLoopCommonModes];
}

/* Before it is hidden */
- (void)noteMoved {
    [_placeTimer invalidate];
    _placeTimer = nil;
    NSPoint now;
    if (_placeKnown && self.visible && [self getTopLeft:&now] &&
        (fabs(now.x - _openedAt.x) > 1 || fabs(now.y - _openedAt.y) > 1)) {
        _movedByUser = YES;
        _topLeft = now;
    }
    _placeKnown = NO;
}

- (void)orderFront:(id)sender {
    (void)sender;
    [self _crShow];
}

- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    [self _crShow];
}

- (void)orderOut:(id)sender {
    [self hidden];
    [super orderOut:sender];
}

- (void)hidden {
    if (_eyedropping) _crb_eyedropper_cancel();
    [self noteMoved];
    _well = nil;
}

- (void)close {
    [self hidden];
    [super close];
}

- (void)cancelOperation:(id)sender {
    (void)sender;
    [_picker resetFocus]; /* what was typed and not entered is no colour yet */
    [self close];
}

/* The program does not go on running only because the panel is open */
- (BOOL)_crKeepsApplicationOpen { return NO; }
/* A popover with a color well stays while its colour is picked */
- (BOOL)_crLeavesPopoversOpen { return YES; }

/* --- What the user does --- */

- (void)_picker:(_CRColorPickerView *)picker changedWhileDragging:(BOOL)dragging {
    _color = picker.color;
    NSColorWell *well = _well;
    if (well) {
        _tellingWell = YES;
        [well _pickedColor:_color sendsAction:!dragging || well.continuous];
        _tellingWell = NO;
    }
    if (self.action && self.target && (!dragging || _continuous)) {
        [NSApp sendAction:self.action to:self.target from:self];
    }
}

- (void)_pickerEscapePressed:(_CRColorPickerView *)picker {
    (void)picker;
    [self cancelOperation:nil];
}

/* The colour goes to the well which was the panel's when the eyedropper was started, if it still is */
- (void)_pickerStartsEyedropper:(_CRColorPickerView *)picker {
    if (_eyedropping || ![self _windowPeer]) return;
    NSColorWell *well = _well;
    _eyedropping = YES;
    _crb_eyedropper_start([self _windowPeer], ^(BOOL picked, _CRColorRGB rgb) {
        self->_eyedropping = NO; /* (there is one panel, for as long as the program runs) */
        if (picked && self.visible && self->_well == well) [picker takeColorFromScreen:rgb];
    });
}

/* --- The color well --- */

- (NSColorWell *)_crWell { return _well; }

- (void)_crShowForWell:(NSColorWell *)well {
    BOOL wasVisible = self.visible;
    _well = well;
    self.color = well.color;
    if (wasVisible) [_picker keepOldColor];
    [self _crShow];
}

- (void)_crWellColorChanged:(NSColorWell *)well {
    if (well == _well && !_tellingWell) self.color = well.color;
}

- (void)_crReleaseWell:(NSColorWell *)well {
    if (well == _well) _well = nil;
}

@end
