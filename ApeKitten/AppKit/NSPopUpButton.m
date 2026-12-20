/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The popup button: the titles of its items, its selection and its action, over a peer which shows them
 * (backend/_crb_control.h); no toolkit header or type here.
 */

#import "_CRControls.h"
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSPopUpButton {
    NSMutableArray<NSString *> *_titles;
    int _codeChangeDepth; /* > 0 while items or the selection are changed by the program */
}

- (CRViewPeer)_createPeer {
    return _crb_popup_create((__bridge void *)self);
}

- (void)_peerSelectionChanged {
    /* AppKit sends the action only for a choice made by the user, not for changes made from code */
    if (_codeChangeDepth > 0) return;
    id target = self.target;
    SEL act = self.action;
    if (target && act) {
        IMP imp = class_getMethodImplementation(object_getClass(target), act);
        if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, self);
    }
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    return [self initWithFrame:frameRect pullsDown:NO];
}

- (instancetype)initWithFrame:(NSRect)buttonFrame pullsDown:(BOOL)flag {
    self = [super initWithFrame:buttonFrame];
    if (self) {
        _pullsDown = flag;
        _titles = [NSMutableArray array];
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                         forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}

- (NSArray<NSMenuItem *> *)itemArray {
    NSMutableArray<NSMenuItem *> *arr = [NSMutableArray arrayWithCapacity:_titles.count];
    for (NSString *t in _titles) {
        [arr addObject:[[NSMenuItem alloc] initWithTitle:t action:NULL keyEquivalent:@""]];
    }
    return arr;
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _titles.count) return nil;
    return [[NSMenuItem alloc] initWithTitle:_titles[(NSUInteger)index] action:NULL keyEquivalent:@""];
}

- (void)selectItemWithTitle:(NSString *)title {
    if (!title) return;
    for (NSUInteger i = 0; i < _titles.count; i++) {
        if ([_titles[i] isEqualToString:title]) {
            [self selectItemAtIndex:(NSInteger)i];
            return;
        }
    }
}

- (NSInteger)numberOfItems { return (NSInteger)_titles.count; }

- (NSInteger)indexOfSelectedItem {
    if (!_peer || _titles.count == 0) return -1;
    return _crb_popup_selected(_peer);
}

- (NSString *)titleOfSelectedItem {
    NSInteger idx = [self indexOfSelectedItem];
    if (idx < 0 || (NSUInteger)idx >= _titles.count) return nil;
    return _titles[(NSUInteger)idx];
}

- (NSMenuItem *)selectedItem {
    return [self itemAtIndex:[self indexOfSelectedItem]];
}

- (void)addItemWithTitle:(NSString *)title {
    NSString *t = title ? [title copy] : @"";
    [_titles addObject:t];
    _codeChangeDepth++;
    if (_peer) _crb_popup_add(_peer, t, _titles.count == 1);
    _codeChangeDepth--;
}

- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles {
    for (NSString *t in itemTitles) {
        [self addItemWithTitle:t];
    }
}

- (void)removeAllItems {
    NSUInteger n = _titles.count;
    [_titles removeAllObjects];
    if (_peer && n > 0) {
        _codeChangeDepth++;
        _crb_popup_remove_all(_peer, n);
        _codeChangeDepth--;
    }
}

- (void)selectItemAtIndex:(NSInteger)index {
    if (_peer && index >= 0 && (NSUInteger)index < _titles.count) {
        _codeChangeDepth++;
        _crb_popup_select(_peer, index);
        _codeChangeDepth--;
    }
}

@end
