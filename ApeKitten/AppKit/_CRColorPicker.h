/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRColorPicker.h: what is in the window of the colour panel (NSColorPanel.m): the tabs "Picker" and "Basic Colors",
 * the opacity, the old and the new colour and the fields. Views of the shared code; no toolkit here.
 */
#ifndef APEKITTEN_CRCOLORPICKER_H
#define APEKITTEN_CRCOLORPICKER_H

#import <AppKit/AppKit.h>
#import "_CRColorModel.h"

@class _CRColorPickerView;

@protocol _CRColorPickerOwner <NSObject>
/* The user changed the colour. dragging: a step of a drag which goes on; its end is told with NO. */
- (void)_picker:(_CRColorPickerView *)picker changedWhileDragging:(BOOL)dragging;
/* Escape in one of the fields */
- (void)_pickerEscapePressed:(_CRColorPickerView *)picker;
/* The button of the eyedropper: the colour comes with -takeColorFromScreen: */
- (void)_pickerStartsEyedropper:(_CRColorPickerView *)picker;
@end

@interface _CRColorPickerView : NSView <NSTextFieldDelegate>
@property (nonatomic, weak) id<_CRColorPickerOwner> owner;
/* The colour shown. Set by the program: the owner is not told. */
@property (nonatomic, strong) NSColor *color;
/* The row of the opacity. The view and its size change with it. */
@property (nonatomic, assign) BOOL showsAlpha;
/* The button of the eyedropper */
@property (nonatomic, assign) BOOL showsEyedropper;
+ (NSSize)sizeWithAlpha:(BOOL)showsAlpha;
/* The user picked it with the eyedropper: the owner is told, the opacity stays */
- (void)takeColorFromScreen:(_CRColorRGB)rgb;
/* The colour as it is now becomes the old one, which a click brings back */
- (void)keepOldColor;
/* Puts the focus where it is when the panel opens, and what was typed and not entered is gone */
- (void)resetFocus;
@end

/* The parts, for the code of the picker and for the tests. x and y are 0...1 in what a part shows. */
@interface _CRColorPickerView (CRParts)
@property (nonatomic, readonly) NSView *tabs, *square, *hueBar, *swatches, *opacityBar, *eyedropper, *oldAndNew;
@property (nonatomic, readonly) NSTextField *opacityField, *hexField; /* the hex digits without the "#" */
@property (nonatomic, readonly) NSArray<NSTextField *> *numberFields;
@property (nonatomic, readonly) NSPopUpButton *numberMenu;
@property (nonatomic, readonly) _CRColorHSB hsb;
@property (nonatomic, assign) NSInteger selectedTab; /* 0 Picker, 1 Basic Colors */
/* The rectangle a part draws itself in, in its own coordinates: its frame has room for the markers and the focus ring */
- (NSRect)innerRectOfPart:(NSView *)part;
@end

#endif /* APEKITTEN_CRCOLORPICKER_H */
