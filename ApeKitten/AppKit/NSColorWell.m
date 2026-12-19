/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSColorWell: its colour and action, over its peer (backend/_crb_control.h); no toolkit header or type here */

#import "_CRContainers.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSColorWell {
    NSColor *_color;
    BOOL _settingColor;
}

- (CRViewPeer)_createPeer {
    return _crb_color_well_create((__bridge void *)self);
}

- (NSColor *)color { return _color ? _color : [NSColor blackColor]; }
- (void)setColor:(NSColor *)color {
    _color = color;
    if (_peer && color) {
        _settingColor = YES;
        _crb_color_well_set_color(_peer, color.redComponent, color.greenComponent, color.blueComponent,
                                  color.alphaComponent);
        _settingColor = NO;
    }
}

- (void)_peerColorChanged {
    if (_settingColor || !_peer) return;
    CGFloat r, g, b, a;
    if (!_crb_color_well_color(_peer, &r, &g, &b, &a)) return;
    _color = [NSColor colorWithRed:r green:g blue:b alpha:a];
    id target = self.target;
    SEL action = self.action;
    if (action) [NSApp sendAction:action to:target from:self];
}

@end
