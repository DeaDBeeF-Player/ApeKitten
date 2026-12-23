/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSAlert: its texts and buttons, what Escape and close answer, and the alert as a sheet. The backend shows it
   (backend/_crb_alert.h). No toolkit header or type. */

#import "_CRWindow.h"
#import "backend/_crb_alert.h"
#import <stdio.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation _CRAlertSpec
@end

/* An alert shown as a sheet: a window of its own, attached like any other sheet */
@interface _CRAlertPanel : NSWindow
@property (nonatomic, assign) NSModalResponse closeResponse; /* what the window manager's close answers */
@end

@implementation _CRAlertPanel
- (void)performClose:(id)sender {
    (void)sender;
    [self.sheetParent endSheet:self returnCode:self.closeResponse];
}
@end

@implementation NSAlert {
    NSMutableArray<NSString *> *_buttonTitles;
    NSButton *_suppressionButton;
}

- (id)addButtonWithTitle:(NSString *)title {
    if (!_buttonTitles) _buttonTitles = [NSMutableArray array];
    [_buttonTitles addObject:title ? [title copy] : @""];
    return nil;
}

/* Escape presses "Cancel" and nothing else, also not the only button (measured on macOS, with -runModal and as a sheet) */
- (NSModalResponse)_escapeResponse {
    for (NSUInteger i = 0; i < _buttonTitles.count; i++) {
        if ([_buttonTitles[i] isEqualToString:@"Cancel"]) return NSAlertFirstButtonReturn + (NSInteger)i;
    }
    return 0;
}

/* The window manager's close cannot be ignored: Cancel, or else the last button (an alert without buttons shows OK) */
- (NSModalResponse)_closeResponse {
    NSModalResponse resp = [self _escapeResponse];
    if (resp) return resp;
    return NSAlertFirstButtonReturn + (_buttonTitles.count > 1 ? (NSInteger)_buttonTitles.count - 1 : 0);
}

- (_CRAlertSpec *)_spec {
    _CRAlertSpec *spec = [[_CRAlertSpec alloc] init];
    spec.message = self.messageText ?: @"";
    spec.informative = self.informativeText;
    spec.critical = self.alertStyle == NSAlertStyleCritical;
    spec.buttons = _buttonTitles.count ? [_buttonTitles copy] : @[ @"OK" ];
    spec.suppressionButton = self.showsSuppressionButton ? self.suppressionButton : nil;
    spec.escapeResponse = [self _escapeResponse];
    spec.closeResponse = [self _closeResponse];
    return spec;
}

- (NSModalResponse)_runModalOverWindow:(NSWindow *)parent {
    if (!_CRApplicationHasUI()) {
        fprintf(stderr, "[AppKit] No display available; NSAlert fallback: %s\n",
                self.messageText ? [self.messageText UTF8String] : "");
        return NSAlertFirstButtonReturn;
    }
    return _crb_alert_run([self _spec], [parent _windowPeer]);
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
    panel.closeResponse = spec.closeResponse;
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
