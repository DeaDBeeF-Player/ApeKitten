/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRColorPanel.h: what the colour panel (NSColorPanel.m) and the color wells (NSColorWell.m) say to each other; no
   toolkit header or type */
#ifndef APEKITTEN_CRCOLORPANEL_H
#define APEKITTEN_CRCOLORPANEL_H

#import <AppKit/AppKit.h>

@class _CRColorPickerView;

/* The top left (Y up) of a window of this size which is to be beside a rectangle and in the area of a screen */
extern NSPoint _CRColorPanelPlace(NSRect beside, NSSize size, NSRect area);

@interface NSColorPanel (CRInternal)
/* The view with everything in it, made when it is first asked for */
- (_CRColorPickerView *)_crPicker;
/* The well whose colour the panel changes, nil: none. It is that of the last click, until the panel is closed. */
- (NSColorWell *)_crWell;
- (void)_crShowForWell:(NSColorWell *)well;
/* The program gave the well another colour */
- (void)_crWellColorChanged:(NSColorWell *)well;
- (void)_crReleaseWell:(NSColorWell *)well;
@end

@interface NSColorWell (CRPanel)
/* The user changed the colour in the panel */
- (void)_pickedColor:(NSColor *)color sendsAction:(BOOL)sends;
@end

#endif /* APEKITTEN_CRCOLORPANEL_H */
