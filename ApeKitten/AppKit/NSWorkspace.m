/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import "_CRImage.h"
#import "backend/_crb_workspace.h"
#include <pthread.h>

static pthread_t _cr_main_thread;

__attribute__((constructor)) static void _cr_remember_main_thread(void) {
    _cr_main_thread = pthread_self();
}

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *NSFileTypeForHFSTypeCode(uint32_t hfsFileTypeCode) {
    (void)hfsFileTypeCode;
    return @"public.folder";
}

@implementation NSWorkspace

+ (NSWorkspace *)sharedWorkspace {
    static NSWorkspace *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSWorkspace alloc] init];
    });
    return shared;
}

- (BOOL)openURL:(NSURL *)url {
    if (!url || !url.absoluteString) return NO;
    return _crb_workspace_open_url(url.absoluteString);
}

- (NSImage *)iconForFileType:(NSString *)fileType {
    if (!fileType || [fileType isEqualToString:@"public.folder"] || [fileType isEqualToString:@"fldr"]) {
        return [NSImage _genericFolderIcon];
    }
    return [NSImage imageWithSystemSymbolName:fileType accessibilityDescription:nil]
        ?: [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
}

- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs {
    _crb_workspace_show_items(fileURLs);
}

- (void)recycleURLs:(NSArray<NSURL *> *)URLs
  completionHandler:(void (^)(NSDictionary<NSURL *, NSURL *> *newURLs, NSError *error))handler {
    /* as on macOS: each item is tried; the dictionary has those which are in the trash now, the error is that of the
       first which is not (nil when all are) */
    NSMutableDictionary<NSURL *, NSURL *> *moved = [NSMutableDictionary dictionary];
    NSError *error = nil;
    for (NSURL *url in URLs) {
        NSString *path = url.isFileURL ? url.path : nil;
        NSString *newPath = nil;
        NSInteger code = path.length > 0 ? _crb_workspace_trash_item(path, &newPath) : _CRTrashUnsupportedScheme;
        if (code == 0) {
            if (newPath) moved[url] = [NSURL fileURLWithPath:newPath];
        } else if (!error) {
            error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:code userInfo:nil];
        }
    }
    if (!handler) return;
    /* later, on the main queue for a call from the main thread, otherwise on a global queue */
    dispatch_queue_t queue = pthread_equal(pthread_self(), _cr_main_thread)
        ? dispatch_get_main_queue()
        : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(queue, ^{
        handler(moved, error);
    });
}

@end
