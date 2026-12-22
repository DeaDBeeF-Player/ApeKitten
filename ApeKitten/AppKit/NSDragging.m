/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The items and the session of a drag. The drag itself is the backend's (_crb_view_begin_drag, backend/_crb_view.h). */

NSDraggingImageComponentKey const NSDraggingImageComponentIconKey = @"NSDraggingImageComponentIconKey";
NSDraggingImageComponentKey const NSDraggingImageComponentLabelKey = @"NSDraggingImageComponentLabelKey";

@implementation NSDraggingImageComponent

+ (instancetype)draggingImageComponentWithKey:(NSDraggingImageComponentKey)key {
    return [[self alloc] initWithKey:key];
}

- (instancetype)initWithKey:(NSDraggingImageComponentKey)key {
    self = [super init];
    if (self) {
        _key = [key copy];
        _frame = NSZeroRect;
    }
    return self;
}

@end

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
    /* as in AppKit, the contents are the item's picture now, in place of what a provider made */
    _imageComponentsProvider = nil;
}

- (NSArray<NSDraggingImageComponent *> *)imageComponents {
    if (_imageComponentsProvider) return _imageComponentsProvider();
    if (![_draggingContents isKindOfClass:[NSImage class]]) return nil;
    NSDraggingImageComponent *component = [NSDraggingImageComponent draggingImageComponentWithKey:NSDraggingImageComponentIconKey];
    component.contents = _draggingContents;
    component.frame = NSMakeRect(0.0, 0.0, _draggingFrame.size.width, _draggingFrame.size.height);
    return @[ component ];
}

@end

@implementation NSDraggingSession {
    NSPasteboard *_draggingPasteboard;
    NSArray<NSDraggingItem *> *_crItems;
    void (^_crWillBegin)(void);
}

- (void)_crSetItems:(NSArray<NSDraggingItem *> *)items {
    _crItems = [items copy];
}

- (void)_crSetWillBegin:(void (^)(void))block {
    _crWillBegin = [block copy];
}

- (void)_crRunWillBegin {
    void (^block)(void) = _crWillBegin;
    _crWillBegin = nil;
    if (block) block();
}

- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)enumOpts
                                  forView:(NSView *)view
                                  classes:(NSArray<Class> *)classArray
                            searchOptions:(NSDictionary<NSPasteboardReadingOptionKey, id> *)searchOptions
                               usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {
    (void)view; (void)searchOptions; /* APEKITTEN STUB: see the header */
    BOOL stop = NO;
    NSInteger idx = 0;
    for (NSDraggingItem *item in _crItems) {
        BOOL matches = classArray.count == 0;
        for (Class c in classArray) {
            if ([item.item isKindOfClass:c]) { matches = YES; break; }
        }
        if (matches && !stop) {
            block(item, idx, &stop);
            idx++;
        } else if (enumOpts & NSDraggingItemEnumerationClearNonenumeratedImages) {
            /* not enumerated: it does not match, or the enumeration was stopped */
            item.imageComponentsProvider = ^NSArray<NSDraggingImageComponent *> * { return @[]; };
        }
    }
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
