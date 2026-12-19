/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import "_CRImage.h"
#import "backend/_crb_workspace.h"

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
    if (!shared) shared = [[NSWorkspace alloc] init];
    return shared;
}

- (BOOL)openURL:(NSURL *)url {
    if (!url || !url.absoluteString) return NO;
    _crb_workspace_open_url(url.absoluteString);
    return YES;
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
    for (NSURL *u in URLs) {
        if (u.path) [[NSFileManager defaultManager] removeItemAtPath:u.path error:NULL];
    }
    if (handler) handler(@{}, nil);
}

@end
