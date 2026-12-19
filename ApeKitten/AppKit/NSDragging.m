/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The items and the session of a drag. The drag itself is the backend's (_crb_view_begin_drag, backend/_crb_view.h). */

@implementation NSDraggingItem

- (instancetype)initWithPasteboardWriter:(id<NSPasteboardWriting>)pasteboardWriter {
    self = [super init];
    if (self) {
        _item = pasteboardWriter;
        _draggingFrame = NSZeroRect;
    }
    return self;
}

- (void)setDraggingFrame:(NSRect)frame contents:(id)contents {
    _draggingFrame = frame;
    _draggingContents = contents;
}

@end

@implementation NSDraggingSession {
    NSPasteboard *_draggingPasteboard;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _draggingPasteboard = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
        _draggingSourceOperationMask = NSDragOperationCopy | NSDragOperationMove;
    }
    return self;
}

- (NSPasteboard *)draggingPasteboard {
    return _draggingPasteboard;
}

@end
