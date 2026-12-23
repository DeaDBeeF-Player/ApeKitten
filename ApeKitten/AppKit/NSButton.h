/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSBUTTON_H
#define APEKITTEN_APPKIT_NSBUTTON_H

#import <AppKit/NSControl.h>
#import <AppKit/NSImage.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSInteger NSControlStateValue NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSControl.StateValue);
static const NSControlStateValue NSControlStateValueMixed = -1;
static const NSControlStateValue NSControlStateValueOff = 0;
static const NSControlStateValue NSControlStateValueOn = 1;

typedef NS_ENUM(NSUInteger, NSButtonType) {
    NSButtonTypeMomentaryLight = 0,
    NSButtonTypePushOnPushOff = 1,
    NSButtonTypeToggle = 2,
    NSButtonTypeSwitch = 3,
    NSButtonTypeRadio = 4,
    NSButtonTypeMomentaryPushIn = 7
} NS_SWIFT_NAME(NSButton.ButtonType);

@interface NSButton : NSControl

@property (nonatomic, copy) NSString *title;
/* On a check box or radio button the image takes the place of the mark, and the alternate image shows while the button
   is on. While it shows the mark they are pictures of the mark, off and on (in the style of this library, not of the
   system's control). A push button shows only the image. */
@property (nullable, nonatomic, strong) NSImage *image;
@property (nullable, nonatomic, strong) NSImage *alternateImage;
/* A click changes it, also that of a push button (which does not show it) */
@property (nonatomic, assign) NSControlStateValue state;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic, assign) NSUInteger keyEquivalentModifierMask;
@property (nonatomic, assign) NSUInteger bezelStyle;
@property (nonatomic, assign, getter=isBordered) BOOL bordered;
@property (nonatomic, assign) NSUInteger imagePosition;
@property (nonatomic, assign) NSUInteger imageScaling;
@property (nonatomic, assign) BOOL allowsMixedState;

+ (instancetype)buttonWithTitle:(NSString *)title target:(nullable id)target action:(SEL _Nullable)action;
- (void)performClick:(nullable id)sender;
+ (instancetype)buttonWithImage:(NSImage *)image target:(nullable id)target action:(SEL _Nullable)action;
+ (instancetype)buttonWithTitle:(NSString *)title image:(NSImage *)image target:(nullable id)target action:(SEL _Nullable)action;
+ (instancetype)checkboxWithTitle:(NSString *)title target:(nullable id)target action:(SEL _Nullable)action NS_SWIFT_NAME(init(checkboxWithTitle:target:action:));
+ (instancetype)radioButtonWithTitle:(NSString *)title target:(nullable id)target action:(SEL _Nullable)action NS_SWIFT_NAME(init(radioButtonWithTitle:target:action:));
/* Makes a check box or a radio button of a push button. Neither of them becomes the other or a push button again: it keeps
   its look, as in AppKit. */
- (void)setButtonType:(NSButtonType)type;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSBUTTON_H */
