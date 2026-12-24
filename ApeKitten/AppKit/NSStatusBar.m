/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSStatusBar, NSStatusItem and NSStatusBarButton, over the icons of the system (backend/_crb_status.h). No toolkit header
   or type. APEKITTEN STUB: on Linux no item is ever shown. */

#import "_CREvents.h"
#import "_CRWindow.h"
#import "backend/_crb_status.h"

@interface NSStatusItem ()
- (instancetype)_initWithBar:(NSStatusBar *)bar length:(CGFloat)length;
- (void)_remove;
- (void)_buttonChanged;
@end

@interface NSStatusBarButton () {
@public
    __weak NSStatusItem *_item;
    NSEventMask _actionMask;
}
@end

/* The items which have a peer, not retained */
static NSMutableArray<NSValue *> *g_items;

@implementation NSStatusBar

+ (NSStatusBar *)systemStatusBar {
    static NSStatusBar *bar;
    if (!bar) bar = [[NSStatusBar alloc] init];
    return bar;
}

- (BOOL)isVertical { return NO; }
- (CGFloat)thickness { return 22; }

- (NSStatusItem *)statusItemWithLength:(CGFloat)length {
    return [[NSStatusItem alloc] _initWithBar:self length:length];
}

- (void)removeStatusItem:(NSStatusItem *)item {
    [item _remove];
}

@end

@implementation NSStatusBarButton

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) _actionMask = NSEventMaskLeftMouseUp;
    return self;
}

- (void)setImage:(NSImage *)image {
    [super setImage:image];
    [_item _buttonChanged];
}

- (void)setTitle:(NSString *)title {
    [super setTitle:title];
    [_item _buttonChanged];
}

- (void)setToolTip:(NSString *)toolTip {
    [super setToolTip:toolTip];
    [_item _buttonChanged];
}

- (NSInteger)sendActionOn:(NSEventMask)mask {
    NSEventMask before = _actionMask;
    _actionMask = mask;
    return (NSInteger)before;
}

@end

@implementation NSStatusItem {
    CRStatusPeer _peer; /* NULL: the system has no place for it, or it was removed */
    BOOL _wanted;
}

- (instancetype)_initWithBar:(NSStatusBar *)bar length:(CGFloat)length {
    self = [super init];
    if (!self) return nil;
    _statusBar = bar;
    _length = length;
    _wanted = YES;
    _button = [[NSStatusBarButton alloc] initWithFrame:NSMakeRect(0, 0, bar.thickness, bar.thickness)];
    _button->_item = self;
    _peer = _CRApplicationIsTerminating() ? NULL : _crb_status_create(self);
    if (_peer) {
        if (!g_items) g_items = [NSMutableArray array];
        [g_items addObject:[NSValue valueWithPointer:(__bridge void *)self]];
        /* shown when the program has had its say about the looks */
        __weak NSStatusItem *weakSelf = self;
        _crb_app_perform_when_idle(^{ [weakSelf _show]; });
    }
    return self;
}

- (void)dealloc {
    [self _remove];
}

- (void)_remove {
    if (!_peer) return;
    CRStatusPeer peer = _peer;
    _peer = NULL;
    for (NSUInteger i = 0; i < g_items.count; i++) {
        if (g_items[i].pointerValue != (__bridge void *)self) continue;
        [g_items removeObjectAtIndex:i];
        break;
    }
    _crb_status_destroy(peer);
}

- (void)_buttonChanged {
    if (!_peer) return;
    NSImage *image = _button.image;
    _crb_status_set_image(_peer, image ? [image CGImageForProposedRect:NULL context:nil hints:nil] : NULL);
    _crb_status_set_tooltip(_peer, _button.toolTip ?: _button.title);
}

- (void)_show {
    if (_peer && _wanted) _crb_status_set_shown(_peer, YES);
}

/* (whoever asks gets the truth, so an item which waits for the loop is shown now) */
- (BOOL)isVisible {
    [self _show];
    return _peer && _wanted && _crb_status_is_shown(_peer);
}

- (void)setVisible:(BOOL)visible {
    _wanted = visible;
    if (_peer) _crb_status_set_shown(_peer, visible);
}

@end

BOOL _CRStatusItemClicked(NSStatusItem *item, unsigned button, int clicks, NSEventModifierFlags flags) {
    NSStatusBarButton *view = item.button;
    BOOL middle = button == CRButtonMiddle;
    NSEventType type = middle ? NSEventTypeOtherMouseUp : NSEventTypeLeftMouseUp;
    if (!view.action || !view.enabled || !(view->_actionMask & (1ULL << type))) return NO;
    NSEvent *event = [[NSEvent alloc] init];
    event.type = type;
    event.buttonNumber = middle ? 2 : 0;
    event.clickCount = clicks;
    event.modifierFlags = flags;
    NSEvent *before = _CRSetCurrentEvent(event);
    [NSApp sendAction:view.action to:view.target from:view];
    _CRSetCurrentEvent(before);
    return YES;
}

NSMenu *_CRStatusItemMenu(NSStatusItem *item) {
    return item.menu;
}

void _CRStatusItemsRemoveAll(void) {
    for (NSValue *value in [g_items copy]) [(__bridge NSStatusItem *)value.pointerValue _remove];
}
