/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "backend/_crb_panel.h"
#import "_CRWindow.h"

/* -runModal of a file panel is a modal session in AppKit's modal panel mode (timers, see _CRWindow.h); as a sheet it
   is not */
static NSModalResponse _cr_run_modal_panel(NSModalResponse (^run)(void)) {
    _CRTimersEnterModalMode();
    NSModalResponse response = run();
    _CRTimersLeaveModalMode();
    return response;
}

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSPanel, NSSavePanel, NSOpenPanel --- */

@implementation NSPanel
@end

@implementation _CRFileDialogRequest
@end

@interface NSSavePanel (_CRFileDialogPrivate)
- (NSArray<NSString *> *)_cr_allowedExtensions;
@end

/* The folder of the last accepted file dialog: where the next one starts when its panel has no directoryURL */
static NSString *g_lastDirectory = nil;

/* A file path of a URL given to a panel: only file URLs and paths have one */
static NSString *_cr_panel_path(NSURL *url) {
    if (!url) return nil;
    NSString *path = url.isFileURL ? url.path : nil;
    return path.length ? path : nil;
}

/* The extension a content type of the panel stands for (an item which has -preferredFilenameExtension) */
static NSString *_cr_panel_type_extension(id type) {
    SEL sel = @selector(preferredFilenameExtension);
    if (![type respondsToSelector:sel]) return nil;
    IMP imp = class_getMethodImplementation(object_getClass(type), sel);
    return imp ? ((NSString * (*)(id, SEL))(void *)imp)(type, sel) : nil;
}

@implementation NSSavePanel {
@protected
    NSURL *_url;
}

+ (NSSavePanel *)savePanel {
    return [[NSSavePanel alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) _canCreateDirectories = YES; /* as AppKit's save panel; the open panel turns it off */
    return self;
}

- (NSURL *)URL { return _url; }

- (NSArray<NSString *> *)_cr_allowedExtensions {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    NSMutableArray *raw = [NSMutableArray arrayWithArray:self.allowedFileTypes ?: @[]];
    for (id type in self.allowedContentTypes ?: @[]) {
        NSString *ext = _cr_panel_type_extension(type);
        if (ext) [raw addObject:ext];
    }
    for (id item in raw) {
        if (![item isKindOfClass:[NSString class]]) continue;
        NSString *ext = [(NSString *)item lowercaseString];
        while ([ext hasPrefix:@"."]) ext = [ext substringFromIndex:1];
        if (ext.length && ![ext isEqualToString:@"*"] && ![list containsObject:ext]) [list addObject:ext];
    }
    return list;
}

- (_CRFileDialogRequest *)_cr_fileDialogRequest {
    _CRFileDialogRequest *r = [[_CRFileDialogRequest alloc] init];
    r.save = YES;
    NSString *title = self.title, *message = self.message;
    BOOL hasTitle = title.length > 0, hasMessage = message.length > 0;
    r.title = hasTitle ? title : hasMessage ? message : @"Save";
    r.message = hasTitle && hasMessage ? message : nil;
    r.prompt = self.prompt.length ? self.prompt : nil;
    r.name = self.nameFieldStringValue.length ? self.nameFieldStringValue : nil;
    r.directory = _cr_panel_path(self.directoryURL) ?: g_lastDirectory;
    r.extensions = @[];
    r.canCreateDirectories = self.canCreateDirectories;
    return r;
}

/* Remembers where the next dialog starts: the folder of what was chosen (of a chosen folder, the one it is in) */
static void _cr_panel_remember(NSArray<NSString *> *paths) {
    NSString *first = paths.firstObject;
    if (first.length) g_lastDirectory = [first stringByDeletingLastPathComponent];
}

/* One file dialog at a time: a second one, asked for while the first runs, is cancelled at once */
static BOOL g_fileDialogOpen = NO;

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
    NSArray<NSString *> *paths = nil;
    NSModalResponse response = _crb_panel_run_file_dialog(parentWindow, [self _cr_fileDialogRequest], &paths);
    g_fileDialogOpen = NO;
    if (paths.count > 0) {
        _url = [NSURL fileURLWithPath:paths[0]];
        if (response == NSModalResponseOK) _cr_panel_remember(paths);
    }
    return response;
}

- (NSModalResponse)runModal {
    return _cr_run_modal_panel(^NSModalResponse {
        return [self _runModalForWindow:nil];
    });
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
    p.canCreateDirectories = NO;
    return p;
}

- (NSArray<NSURL *> *)URLs { return _urls ? [_urls copy] : [NSArray array]; }

- (_CRFileDialogRequest *)_cr_fileDialogRequest {
    _CRFileDialogRequest *r = [super _cr_fileDialogRequest];
    BOOL folder = _canChooseDirectories && !_canChooseFiles;
    r.save = NO;
    r.directories = folder;
    r.multiple = _allowsMultipleSelection;
    r.name = nil;
    if (![self.title length] && ![self.message length]) r.title = folder ? @"Select Folder" : @"Open";
    r.extensions = folder ? @[] : [self _cr_allowedExtensions];
    return r;
}

- (NSModalResponse)_runModalForWindow:(NSWindow *)parentWindow {
    if (g_fileDialogOpen) return NSModalResponseCancel;
    g_fileDialogOpen = YES;
    [NSApplication sharedApplication];
    _urls = [NSMutableArray array];
    NSArray<NSString *> *paths = nil;
    NSModalResponse response = _crb_panel_run_file_dialog(parentWindow, [self _cr_fileDialogRequest], &paths);
    g_fileDialogOpen = NO;
    if (response == NSModalResponseOK) _cr_panel_remember(paths);
    [self _cr_takeChosenPaths:paths];
    return response;
}

/* -URLs are all the items chosen; -URL is the first of them (several or not, files or folders) */
- (void)_cr_takeChosenPaths:(NSArray<NSString *> *)paths {
    _urls = [NSMutableArray array];
    for (NSString *path in paths) {
        NSURL *u = [NSURL fileURLWithPath:path];
        if (!_urls.count) _url = u;
        [_urls addObject:u];
    }
}

- (NSModalResponse)runModal {
    return _cr_run_modal_panel(^NSModalResponse {
        return [self _runModalForWindow:nil];
    });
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
