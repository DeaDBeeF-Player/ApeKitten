/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSColorWell: its colour and action, over its peer (backend/_crb_control.h), which shows the colour and tells of a
   click. The colour is changed in the shared colour panel (NSColorPanel.m). No toolkit header or type here. */

#import "_CRContainers.h"
#import "_CRColorPanel.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSColorWell {
    NSColor *_color;
#ifndef _WIN32
    BOOL _settingColor;
#endif
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) self.continuous = YES;
    return self;
}

- (CRViewPeer)_createPeer {
    return _crb_color_well_create((__bridge void *)self);
}

- (NSColor *)color { return _color ? _color : [NSColor blackColor]; }

- (void)_showColor:(NSColor *)color {
    _color = color;
    if (_peer && color) {
#ifndef _WIN32
        _settingColor = YES;
#endif
        _crb_color_well_set_color(_peer, color.redComponent, color.greenComponent, color.blueComponent,
                                  color.alphaComponent);
#ifndef _WIN32
        _settingColor = NO;
#endif
    }
}

- (void)setColor:(NSColor *)color {
    [self _showColor:color];
    if ([NSColorPanel sharedColorPanelExists]) [[NSColorPanel sharedColorPanel] _crWellColorChanged:self];
}

#ifndef _WIN32
/* (GTK still has a dialog of its own behind its color button) */
- (void)_peerColorChanged {
    if (_settingColor || !_peer) return;
    CGFloat r, g, b, a;
    if (!_crb_color_well_color(_peer, &r, &g, &b, &a)) return;
    _color = [NSColor colorWithRed:r green:g blue:b alpha:a];
    if (self.action) [NSApp sendAction:self.action to:self.target from:self];
}
#endif

- (void)_peerClicked {
    [self activate:YES];
}

- (void)_pickedColor:(NSColor *)color sendsAction:(BOOL)sends {
    [self _showColor:color];
    if (sends && self.action) [NSApp sendAction:self.action to:self.target from:self];
}

- (BOOL)isActive {
    return [NSColorPanel sharedColorPanelExists] && [[NSColorPanel sharedColorPanel] _crWell] == self;
}

/* One well is active at a time, whatever `exclusive` says */
- (void)activate:(BOOL)exclusive {
    (void)exclusive;
    [[NSColorPanel sharedColorPanel] _crShowForWell:self];
}

- (void)deactivate {
    if ([NSColorPanel sharedColorPanelExists]) [[NSColorPanel sharedColorPanel] _crReleaseWell:self];
}

@end
