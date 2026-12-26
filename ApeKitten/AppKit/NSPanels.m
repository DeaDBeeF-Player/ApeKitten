/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "backend/_crb_panel.h"
#import "_CRWindow.h"
#import "../Foundation/_CRLocalization.h"

/* -runModal of a file panel is a modal session in AppKit's modal panel mode (timers, see _CRWindow.h); as a sheet it
   is not */
static NSModalResponse _cr_run_modal_panel(NSModalResponse (^run)(void)) {
    _CRTimersEnterModalMode();
    _CRModalDialogBegins();
    NSModalResponse response = run();
    _CRModalDialogEnded();
    _CRTimersLeaveModalMode();
    return response;
}

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSPanel, NSSavePanel, NSOpenPanel --- */

@implementation NSPanel

/* Escape which nobody in the window had a use for closes a panel, as its close button would (measured on macOS: whatever
   has the focus; not without a close button, and not a sheet). The panel comes before its window controller. */
- (void)cancel:(id)sender {
    if ((self.styleMask & NSWindowStyleMaskClosable) && !self.sheetParent) [self performClose:sender];
}

@end

@implementation _CRFileDialogRequest
@end

@interface NSSavePanel (_CRFileDialogPrivate)
- (NSArray<NSString *> *)_cr_extensionsAsWritten;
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

/* As measured on macOS: what follows the last dot is the extension, whatever it is ("Vol. 2"), so a name is only left
   alone when that is an allowed one, or one the system knows if others are allowed. A dot at the end or at the start does
   not make an extension: "test." is saved as "test..txt". */
NSString *_CRSavedFileName(NSString *name, NSArray<NSString *> *extensions, BOOL othersAllowed) {
    if (!name.length || !extensions.count) return name;
    NSUInteger dot = [name rangeOfString:@"." options:NSBackwardsSearch].location;
    if (dot != NSNotFound && dot > 0 && dot + 1 < name.length) {
        NSString *extension = [name substringFromIndex:dot + 1];
        for (NSString *allowed in extensions) {
            if ([allowed.lowercaseString isEqualToString:extension.lowercaseString]) return name;
        }
        /* a number is the end of a name, though the system may know "*.1" (a manual page) */
        BOOL number = YES;
        for (NSUInteger i = 0; i < extension.length && number; i++) {
            unichar c = [extension characterAtIndex:i];
            number = c >= '0' && c <= '9';
        }
        if (othersAllowed && !number && _crb_panel_knows_extension(extension)) return name;
    }
    return [NSString stringWithFormat:@"%@.%@", name, extensions[0]];
}

@implementation NSSavePanel {
@protected
    NSURL *_url;
@private
    NSString *_replacedPath; /* the user has agreed to replace this one, in the dialog which runs */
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

/* The extensions a file can be saved with, as the program wrote them. One with a dot in it (a type identifier, "tar.gz")
   is none: macOS passes over "tar.gz", and what an identifier stands for is not known here. */
- (NSArray<NSString *> *)_cr_savedExtensions {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    for (NSString *extension in [self _cr_extensionsAsWritten]) {
        if ([extension rangeOfString:@"."].location == NSNotFound) [list addObject:extension];
    }
    return list;
}

/* In lower case, each once */
static NSArray<NSString *> *_cr_panel_filter(NSArray<NSString *> *extensions) {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    for (NSString *extension in extensions) {
        NSString *lower = extension.lowercaseString;
        if (![list containsObject:lower]) [list addObject:lower];
    }
    return list;
}

- (NSArray<NSString *> *)_cr_extensionsAsWritten {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    NSMutableArray *raw = [NSMutableArray arrayWithArray:self.allowedFileTypes ?: @[]];
    for (id type in self.allowedContentTypes ?: @[]) {
        NSString *ext = _cr_panel_type_extension(type);
        if (ext) [raw addObject:ext];
    }
    for (id item in raw) {
        if (![item isKindOfClass:[NSString class]]) continue;
        NSString *ext = item;
        while ([ext hasPrefix:@"."]) ext = [ext substringFromIndex:1];
        if (ext.length && ![ext isEqualToString:@"*"]) [list addObject:ext];
    }
    return list;
}

- (NSString *)_cr_savedPath:(NSString *)path {
    NSUInteger slash = [path rangeOfString:@"/" options:NSBackwardsSearch].location;
    NSUInteger start = slash == NSNotFound ? 0 : slash + 1;
    NSString *name = _CRSavedFileName([path substringFromIndex:start], [self _cr_savedExtensions], self.allowsOtherFileTypes);
    return [[path substringToIndex:start] stringByAppendingString:name];
}

/* asked: the dialog has asked about this path itself (but not about the one with an extension added) */
- (BOOL)_cr_mayEndWithPath:(NSString *)path asked:(BOOL)asked {
    NSString *saved = [self _cr_savedPath:path];
    if ((asked && [saved isEqualToString:path]) || [saved isEqualToString:_replacedPath]) return YES;
    if (![[NSFileManager defaultManager] fileExistsAtPath:saved]) return YES;
    if (![self _cr_askToReplace:saved]) return NO;
    _replacedPath = saved;
    return YES;
}

- (BOOL)_cr_askToReplace:(NSString *)path {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleCritical;
    alert.messageText = [NSString stringWithFormat:_CRLocalized(@"“%@” already exists. Do you want to replace it?"),
                                                   path.lastPathComponent];
    alert.informativeText = _CRLocalized(@"Replacing it will overwrite its current contents.");
    /* Cancel is the default, so that Return pressed twice in the dialog replaces nothing */
    [alert addButtonWithTitle:_CRLocalized(@"Cancel")];
    [alert addButtonWithTitle:_CRLocalized(@"Replace")];
    return [alert runModal] == NSAlertSecondButtonReturn;
}

- (NSInteger)_cr_runDialog:(_CRFileDialogRequest *)request
                 forWindow:(NSWindow *)window
                     paths:(NSArray<NSString *> **)paths {
    return _crb_panel_run_file_dialog(window, request, paths);
}

- (_CRFileDialogRequest *)_cr_fileDialogRequest {
    _CRFileDialogRequest *r = [[_CRFileDialogRequest alloc] init];
    r.save = YES;
    NSString *title = self.title, *message = self.message;
    BOOL hasTitle = title.length > 0, hasMessage = message.length > 0;
    r.title = hasTitle ? title : hasMessage ? message : _CRLocalized(@"Save");
    r.message = hasTitle && hasMessage ? message : nil;
    r.prompt = self.prompt.length ? self.prompt : nil;
    r.name = self.nameFieldStringValue.length ? self.nameFieldStringValue : nil;
    r.directory = _cr_panel_path(self.directoryURL) ?: g_lastDirectory;
    r.extensions = _cr_panel_filter([self _cr_savedExtensions]);
    r.canCreateDirectories = self.canCreateDirectories;
    r.savedPath = ^NSString *(NSString *path) { return [self _cr_savedPath:path]; };
    r.mayEndWithPath = ^BOOL(NSString *path) { return [self _cr_mayEndWithPath:path asked:NO]; };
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
    _CRFileDialogRequest *request = [self _cr_fileDialogRequest];
    NSModalResponse response;
    _replacedPath = nil;
    for (;;) {
        paths = nil;
        response = [self _cr_runDialog:request forWindow:parentWindow paths:&paths];
        NSString *path = paths.firstObject;
        if (response != NSModalResponseOK || !path || [self _cr_mayEndWithPath:path asked:YES]) break;
        /* the file is not to be replaced: the dialog again, as the user left it */
        response = NSModalResponseCancel;
        paths = nil;
        if (!_CRApplicationHasUI() || _CRApplicationIsTerminating()) break;
        request.name = path.lastPathComponent;
        request.directory = [path stringByDeletingLastPathComponent];
    }
    _replacedPath = nil;
    g_fileDialogOpen = NO;
    if (paths.count > 0) {
        _url = [NSURL fileURLWithPath:[self _cr_savedPath:paths[0]]];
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
    if (![self.title length] && ![self.message length]) {
        r.title = folder ? _CRLocalized(@"Select Folder") : _CRLocalized(@"Open");
    }
    r.extensions = folder ? @[] : _cr_panel_filter([self _cr_extensionsAsWritten]);
    r.savedPath = nil;
    r.mayEndWithPath = nil;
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
