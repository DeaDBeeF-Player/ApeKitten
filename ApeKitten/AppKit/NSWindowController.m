/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSWindowController. No toolkit header or type. */

#import "_CRWindow.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSWindowController {
    BOOL _loadingWindow;
}
@synthesize window = _window;

- (NSWindow *)window {
    // Like AppKit, load the window lazily on first access
    if (_window == nil && !_loadingWindow) {
        _loadingWindow = YES;
        [self loadWindow];
        _loadingWindow = NO;
        if (_window != nil) {
            [self windowDidLoad];
        }
    }
    return _window;
}

- (void)loadWindow {
}

/* The window knows its controller, which is in the responder chain after the window (actions such as cancel:) */
- (void)setWindow:(NSWindow *)window {
    if (_window.windowController == self) _window.windowController = nil;
    _window = window;
    window.windowController = self;
}

- (instancetype)initWithWindow:(NSWindow *)window {
    self = [super init];
    if (self) {
        _window = window;
        window.windowController = self;
    }
    return self;
}

- (instancetype)initWithWindowNibName:(NSString *)windowNibName {
    (void)windowNibName;
    return [self initWithWindow:nil];
}

- (void)windowDidLoad {
}

- (void)setContentViewController:(NSViewController *)contentViewController {
    _contentViewController = contentViewController;
    if (_window && contentViewController) {
        _window.contentView = contentViewController.view;
    }
}

- (void)showWindow:(id)sender {
    /* Through the accessor, so a window built by loadWindow is loaded on first use */
    [[self window] makeKeyAndOrderFront:sender];
}

- (void)close {
    [_window close];
}

- (BOOL)isWindowLoaded { return _window != nil; }
- (void)dismissController:(id)sender { (void)sender; [self close]; }

@end
