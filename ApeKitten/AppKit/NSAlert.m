/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSAlert: its texts and buttons, what Escape answers, and the alert as a sheet. The backend shows it
   (backend/_crb_alert.h). No toolkit header or type. */

#import "_CRWindow.h"
#import "backend/_crb_alert.h"
#import "../Foundation/_CRLocalization.h"
#import <stdio.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation _CRAlertSpec
@end

/* An alert shown as a sheet: a window of its own, attached like any other sheet */
@interface _CRAlertPanel : NSWindow
@property (nonatomic, assign) NSModalResponse escapeResponse; /* 0: Escape does nothing */
@end

@implementation _CRAlertPanel
/* There is no close button; the window manager's close is Escape */
- (void)performClose:(id)sender {
    (void)sender;
    if (self.escapeResponse) [self.sheetParent endSheet:self returnCode:self.escapeResponse];
}
@end

/* A button as the program sees it. It has no peer: the backend's dialog has buttons of its own. */
@interface _CRAlertButton : NSButton
@end

@implementation _CRAlertButton
- (CRViewPeer)_createPeer { return NULL; }
@end

@implementation NSAlert {
    NSMutableArray<NSButton *> *_buttons;
    NSButton *_suppressionButton;
}

/* The key equivalents and tags are as measured on macOS. "Cancel" is also known in the language of the program. */
- (NSButton *)addButtonWithTitle:(NSString *)title {
    if (!_buttons) _buttons = [NSMutableArray array];
    NSButton *button = [[_CRAlertButton alloc] initWithFrame:NSZeroRect];
    button.title = title ?: @"";
    button.tag = NSAlertFirstButtonReturn + (NSInteger)_buttons.count;
    if ([title isEqualToString:@"Cancel"] || [title isEqualToString:_CRLocalized(@"Cancel")]) button.keyEquivalent = @"\033";
    else button.keyEquivalent = _buttons.count == 0 ? @"\r" : @"";
    [_buttons addObject:button];
    return button;
}

- (NSArray<NSButton *> *)buttons {
    return _buttons ? [_buttons copy] : @[];
}

/* Escape presses the first button which has it as its key equivalent ("Cancel", or what the program gave it to) and
   nothing else, also not the only button (measured on macOS, with -runModal and as a sheet) */
- (NSModalResponse)_escapeResponse {
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        if ([_buttons[i].keyEquivalent isEqualToString:@"\033"]) return NSAlertFirstButtonReturn + (NSInteger)i;
    }
    return 0;
}

/* Nobody was asked: what Escape answers, or the only button. A question without a button for Escape has no answer; to take
   one of its buttons could be a "Yes" which nobody said. */
- (NSModalResponse)_notShownResponse {
    NSModalResponse response = [self _escapeResponse];
    if (response) return response;
    return _buttons.count > 1 ? NSModalResponseAbort : NSAlertFirstButtonReturn;
}

/* As measured on macOS: the button with Return is the default one and comes first, the one with Escape last, the others
   between them in the order they were added. Without a button with Return there is no default one. */
- (void)_placeButtonsOfSpec:(_CRAlertSpec *)spec {
    NSUInteger defaultButton = _buttons.count ? NSNotFound : 0;
    NSUInteger escape = NSNotFound;
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        NSString *key = _buttons[i].keyEquivalent;
        if (defaultButton == NSNotFound && [key isEqualToString:@"\r"]) defaultButton = i;
        if (escape == NSNotFound && [key isEqualToString:@"\033"]) escape = i;
    }
    NSMutableArray<NSNumber *> *places = [NSMutableArray array];
    if (defaultButton != NSNotFound) [places addObject:@(defaultButton)];
    for (NSUInteger i = 0; i < spec.buttons.count; i++) {
        if (i != defaultButton && i != escape) [places addObject:@(i)];
    }
    if (escape != NSNotFound) [places addObject:@(escape)];
    spec.defaultButton = defaultButton;
    spec.places = places;
}

- (_CRAlertSpec *)_spec {
    _CRAlertSpec *spec = [[_CRAlertSpec alloc] init];
    spec.message = self.messageText ?: @"";
    spec.informative = self.informativeText;
    spec.critical = self.alertStyle == NSAlertStyleCritical;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSButton *button in _buttons) [titles addObject:button.title];
    spec.buttons = titles.count ? titles : @[ _CRLocalized(@"OK") ];
    [self _placeButtonsOfSpec:spec];
    spec.suppressionButton = self.showsSuppressionButton ? self.suppressionButton : nil;
    spec.escapeResponse = [self _escapeResponse];
    spec.notShownResponse = [self _notShownResponse];
    return spec;
}

- (NSModalResponse)_runModalOverWindow:(NSWindow *)parent {
    if (!_CRApplicationHasUI()) {
        fprintf(stderr, "[AppKit] No display available; NSAlert fallback: %s\n",
                self.messageText ? [self.messageText UTF8String] : "");
        return [self _notShownResponse];
    }
    _CRModalDialogBegins();
    NSModalResponse response = _crb_alert_run([self _spec], [parent _windowPeer]);
    _CRModalDialogEnded();
    return response;
}

- (NSModalResponse)runModal {
    [NSApplication sharedApplication];
    _CRTimersEnterModalMode();
    NSModalResponse response = [self _runModalOverWindow:_CRActiveWindow()];
    _CRTimersLeaveModalMode();
    return response;
}

/* As a sheet the alert returns at once, and the handler runs when a button is pressed */
- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler {
    [NSApplication sharedApplication];
    _CRAlertPanel *panel = nil;
    if (sheetWindow && _CRApplicationHasUI()) {
        panel = [[_CRAlertPanel alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered defer:NO];
    }
    if (![panel _windowPeer]) {
        NSModalResponse resp = [self runModal];
        if (handler) handler(resp);
        return;
    }
    panel.contentView = nil;
    _CRAlertSpec *spec = [self _spec];
    panel.escapeResponse = spec.escapeResponse;
    if (!_crb_alert_fill_window([panel _windowPeer], spec, (__bridge void *)panel)) {
        NSModalResponse resp = [self _runModalOverWindow:sheetWindow];
        if (handler) handler(resp);
        return;
    }
    [sheetWindow beginSheet:panel completionHandler:handler];
}

- (NSButton *)suppressionButton {
    if (!_suppressionButton) {
        _suppressionButton = [NSButton checkboxWithTitle:@"Do not show this message again" target:nil action:NULL];
    }
    return _suppressionButton;
}

@end
