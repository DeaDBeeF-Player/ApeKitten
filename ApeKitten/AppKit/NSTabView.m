/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSTabViewItem and NSTabView, over the peer of a tab view (backend/_crb_container.h); no toolkit header or type */

#import "_CRContainers.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSTabViewItem

- (instancetype)initWithIdentifier:(NSString *)identifier {
    self = [super init];
    if (self) {
        _identifier = identifier ? [identifier copy] : @"";
        _label = @"";
    }
    return self;
}

@end

@implementation NSTabView {
    NSMutableArray<NSTabViewItem *> *_items;
}

- (CRViewPeer)_createPeer {
    return _crb_tab_view_create();
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSTabViewItem *> *)tabViewItems { return [_items copy]; }
- (void)setTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    while (_items.count > 0) {
        [self removeTabViewItem:_items.lastObject];
    }
    for (NSTabViewItem *item in tabViewItems) {
        [self addTabViewItem:item];
    }
}
- (NSInteger)numberOfTabViewItems { return (NSInteger)_items.count; }

- (NSTabViewItem *)selectedTabViewItem {
    if (!_peer || _items.count == 0) return nil;
    NSInteger idx = _crb_tab_view_selected(_peer);
    if (idx < 0 || (NSUInteger)idx >= _items.count) return nil;
    return _items[(NSUInteger)idx];
}

- (void)addTabViewItem:(NSTabViewItem *)tabViewItem {
    if (!tabViewItem) return;
    [_items addObject:tabViewItem];
    if (tabViewItem.view) {
        [tabViewItem.view _setSuperview:self];
    }
    if (_peer) {
        _crb_tab_view_insert(_peer, tabViewItem.view ? [tabViewItem.view _peer] : NULL, tabViewItem.label, -1);
    }
}

- (void)insertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(NSInteger)index {
    if (!tabViewItem) return;
    if (index < 0 || (NSUInteger)index >= _items.count) {
        [self addTabViewItem:tabViewItem];
        return;
    }
    [_items insertObject:tabViewItem atIndex:(NSUInteger)index];
    if (tabViewItem.view) {
        [tabViewItem.view _setSuperview:self];
    }
    if (_peer) {
        _crb_tab_view_insert(_peer, tabViewItem.view ? [tabViewItem.view _peer] : NULL, tabViewItem.label, index);
    }
}

- (void)selectTabViewItemAtIndex:(NSInteger)index {
    if (_peer && index >= 0 && (NSUInteger)index < _items.count) {
        _crb_tab_view_select(_peer, index);
    }
}

- (void)selectTabViewItem:(NSTabViewItem *)tabViewItem {
    NSInteger idx = [self indexOfTabViewItem:tabViewItem];
    if (idx != NSNotFound) {
        [self selectTabViewItemAtIndex:idx];
    }
}

- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)tabViewItem {
    if (!tabViewItem) return NSNotFound;
    NSUInteger idx = [_items indexOfObject:tabViewItem];
    return idx == (NSUInteger)NSNotFound ? NSNotFound : (NSInteger)idx;
}

- (void)removeTabViewItem:(NSTabViewItem *)tabViewItem {
    NSInteger idx = [self indexOfTabViewItem:tabViewItem];
    if (idx == NSNotFound) return;
    [_items removeObjectAtIndex:(NSUInteger)idx];
    if (tabViewItem.view && tabViewItem.view.superview == self) {
        [tabViewItem.view _setSuperview:nil];
    }
    if (_peer) {
        _crb_tab_view_remove(_peer, idx);
    }
}

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit == self) {
        NSView *pageView = self.selectedTabViewItem.view;
        if (pageView) {
            NSPoint local = [self convertPoint:point fromView:self.superview];
            NSView *pageHit = [pageView hitTest:local];
            if (pageHit) return pageHit;
        }
    }
    return hit;
}

@end
