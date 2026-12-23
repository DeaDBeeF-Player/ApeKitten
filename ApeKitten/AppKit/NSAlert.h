/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSInteger NSModalResponse NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSApplication.ModalResponse);

enum {
    NSAlertFirstButtonReturn = 1000,
    NSAlertSecondButtonReturn = 1001,
    NSAlertThirdButtonReturn = 1002
};

typedef NS_ENUM(NSUInteger, NSAlertStyle) {
    NSAlertStyleWarning = 0,
    NSAlertStyleInformational = 1,
    NSAlertStyleCritical = 2
} NS_SWIFT_NAME(NSAlert.Style);

@class NSWindow;
@class NSButton;

@interface NSAlert : NSObject

@property (copy) NSString *messageText;
@property (copy) NSString *informativeText;
@property NSAlertStyle alertStyle;
@property (nonatomic, assign) BOOL showsSuppressionButton;
@property (nullable, nonatomic, readonly, strong) NSButton *suppressionButton;

/* The buttons in the order they were added. What an alert which is shown takes from them is the title and Escape as the key
   equivalent (@"\033", which a button titled "Cancel" has from the start): it presses that button, and nothing when there
   is none. The first button is always the default one, and a target or action given to a button is not used. */
@property (readonly, copy) NSArray<NSButton *> *buttons;
- (NSButton *)addButtonWithTitle:(NSString *)title;

/* An alert has no close button. NSModalResponseAbort: no answer was given (the program is quitting, or the alert could not
   be shown and has several buttons, none of them for Escape). */
- (NSModalResponse)runModal;
- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(nullable void (^)(NSModalResponse returnCode))handler;

@end

NS_ASSUME_NONNULL_END
