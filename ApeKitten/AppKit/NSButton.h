/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSBUTTON_H
#define APEKITTEN_APPKIT_NSBUTTON_H

#import <AppKit/NSControl.h>
#import <AppKit/NSImage.h>

typedef NSInteger NSControlStateValue;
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
};

@interface NSButton : NSControl

@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, assign) NSControlStateValue state;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic, assign) NSUInteger keyEquivalentModifierMask;
@property (nonatomic, assign) NSUInteger bezelStyle;
@property (nonatomic, assign, getter=isBordered) BOOL bordered;
@property (nonatomic, assign) NSUInteger imagePosition;
@property (nonatomic, assign) NSUInteger imageScaling;
@property (nonatomic, assign) BOOL allowsMixedState;

+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action;
- (void)performClick:(id)sender;
+ (instancetype)buttonWithImage:(NSImage *)image target:(id)target action:(SEL)action;
+ (instancetype)buttonWithTitle:(NSString *)title image:(NSImage *)image target:(id)target action:(SEL)action;
+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action;
+ (instancetype)radioButtonWithTitle:(NSString *)title target:(id)target action:(SEL)action;
- (void)setButtonType:(NSButtonType)type;

@end

#endif /* APEKITTEN_APPKIT_NSBUTTON_H */
