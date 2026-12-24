/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Small view classes (the visual effect view, the tracking area, the animation context); no toolkit header or type */

#import "_CREvents.h"
#import <dispatch/dispatch.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSViewFrameDidChangeNotification = @"NSViewFrameDidChangeNotification";
NSString *const NSViewBoundsDidChangeNotification = @"NSViewBoundsDidChangeNotification";

/* --- Stubbed macOS-specific AppKit helpers --- */

@implementation NSVisualEffectView
@end

@implementation NSTrackingArea

/* Refused, as measured on macOS for every combination: options without a type (the lowest four bits; the fourth has no
   name) or without one which says when the area is active (the next four; more than one is fine) */
- (instancetype)initWithRect:(NSRect)rect
                     options:(NSTrackingAreaOptions)options
                       owner:(id)owner
                    userInfo:(NSDictionary *)userInfo {
    if (!(options & 0x0f) || !(options & 0xf0)) {
        /* (Apple's raises NSInvalidArgumentException with this text) */
        fprintf(stderr, "[AppKit] trackingArea options 0x%lx do not %s\n", (unsigned long)options,
                options & 0x0f ? "specify when the tracking area is active" : "include a type");
        abort();
    }
    self = [super init];
    if (self) {
        _rect = rect;
        _options = options;
        _owner = owner;
        _userInfo = [userInfo copy];
    }
    return self;
}

/* As in AppKit: another area of no view */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [[[self class] alloc] initWithRect:_rect options:_options owner:_owner userInfo:_userInfo];
}

@end

@implementation NSAnimationContext

+ (NSAnimationContext *)currentContext {
    static NSAnimationContext *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[NSAnimationContext alloc] init];
    });
    return shared;
}

+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(void (^)(void))completionHandler {
    NSAnimationContext *ctx = [self currentContext];
    if (changes) changes(ctx);
    if (completionHandler) completionHandler();
}

@end
