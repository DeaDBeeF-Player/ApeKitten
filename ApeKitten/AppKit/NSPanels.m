/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "backend/_crb_panel.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSPanel, NSSavePanel, NSOpenPanel --- */

@implementation NSPanel
@end

@implementation NSSavePanel {
@protected
    NSURL *_url;
}

+ (NSSavePanel *)savePanel {
    return [[NSSavePanel alloc] init];
}

- (NSURL *)URL { return _url; }

/* One file dialog at a time: a second one, asked for while the first runs, is cancelled at once */
static BOOL g_fileDialogOpen = NO;

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
    NSArray<NSString *> *paths = nil;
    NSModalResponse response = _crb_panel_run_file_dialog(parentWindow, YES, NO, NO, self.title,
                                                          self.nameFieldStringValue, &paths);
    g_fileDialogOpen = NO;
    if (paths.count > 0) _url = [NSURL fileURLWithPath:paths[0]];
    return response;
}

- (NSModalResponse)runModal {
    return [self _runModalForWindow:nil];
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    NSModalResponse resp = [self _runModalForWindow:sheetWindow];
    if (handler) {
        handler(resp);
    }
}

@end

@implementation NSOpenPanel {
    NSMutableArray<NSURL *> *_urls;
}

+ (NSOpenPanel *)openPanel {
    NSOpenPanel *p = [[NSOpenPanel alloc] init];
    p.canChooseFiles = YES;
    p.canChooseDirectories = NO;
    p.allowsMultipleSelection = NO;
    return p;
}

- (NSArray<NSURL *> *)URLs { return _urls ? [_urls copy] : [NSArray array]; }

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
    _urls = [NSMutableArray array];
    BOOL folder = _canChooseDirectories && !_canChooseFiles;
    BOOL several = _allowsMultipleSelection && !folder;
    NSArray<NSString *> *paths = nil;
    NSModalResponse response = _crb_panel_run_file_dialog(parentWindow, NO, folder, _allowsMultipleSelection,
                                                          self.title, nil, &paths);
    g_fileDialogOpen = NO;
    for (NSString *path in paths) {
        NSURL *u = [NSURL fileURLWithPath:path];
        /* -URL is the file just chosen; of several it keeps what it has */
        if (!several || !_url) _url = u;
        [_urls addObject:u];
    }
    return response;
}

- (NSModalResponse)runModal {
    return [self _runModalForWindow:nil];
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler {
    NSModalResponse resp = [self _runModalForWindow:sheetWindow];
    if (handler) {
        handler(resp);
    }
}

@end

/* --- NSColorPanel --- */

@implementation NSColorPanel

+ (NSColorPanel *)sharedColorPanel {
    static NSColorPanel *shared = nil;
    if (!shared) {
        shared = [[NSColorPanel alloc] initWithContentRect:NSMakeRect(0, 0, 240, 240)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
        shared.color = [NSColor whiteColor];
        shared.showsAlpha = YES;
    }
    return shared;
}

- (void)orderFront:(id)sender {
    (void)sender;
    _crb_panel_show_color_dialog(_color ? _color.redComponent : 1.0, _color ? _color.greenComponent : 1.0,
                                 _color ? _color.blueComponent : 1.0, _color ? _color.alphaComponent : 1.0,
                                 _showsAlpha, ^(double red, double green, double blue, double alpha) {
        self.color = [NSColor colorWithRed:red green:green blue:blue alpha:alpha];
        id target = self.target;
        SEL act = self.action;
        if (target && act) {
            IMP imp = class_getMethodImplementation(object_getClass(target), act);
            if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, self);
        }
    });
}

@end
