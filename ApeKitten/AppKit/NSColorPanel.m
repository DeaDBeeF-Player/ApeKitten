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

#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSColorPanel () <_CRColorPickerOwner>
@end

@implementation NSColorPanel {
    _CRColorPickerView *_picker; /* made when the panel is first shown */
    NSColor *_color;
    __weak NSColorWell *_well;
    BOOL _tellingWell;
    BOOL _eyedropping;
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
        g_panel.title = @"Color";
        g_panel.worksWhenModal = YES;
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
#ifndef _WIN32
    /* (GTK still shows its own dialog) */
    __weak NSColorPanel *panel = self;
    _crb_panel_show_color_dialog(_color.redComponent, _color.greenComponent, _color.blueComponent, _color.alphaComponent,
                                 _showsAlpha, ^(double red, double green, double blue, double alpha) {
        panel.color = [NSColor colorWithRed:red green:green blue:blue alpha:alpha];
        if (panel.target && panel.action) [NSApp sendAction:panel.action to:panel.target from:panel];
    });
    return;
#endif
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
        [super makeKeyAndOrderFront:nil];
        [picker resetFocus];
        return;
    }
    [super makeKeyAndOrderFront:nil];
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
