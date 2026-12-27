/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Alternate menu items: see _CRMenuAlternates.h */

#import "_CRMenuAlternates.h"
#import "_CREvents.h"
#import "backend/_crb_events.h"

/* The key without its case, CRKeyNone for an item without one, and all modifier keys */
static CRKey _cr_alternate_key(NSMenuItem *item, NSEventModifierFlags *flags) {
    CRKey key;
    if (_CRMenuItemKey(item, &key, flags)) return _crb_key_to_lower(key);
    *flags = item.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask;
    return CRKeyNone;
}

BOOL _CRMenuItemIsAlternateOf(NSMenuItem *item, NSMenuItem *first) {
    if (!first || !item.isAlternate || item.isSeparatorItem || first.isSeparatorItem) return NO;
    NSEventModifierFlags flags;
    return _cr_alternate_key(item, &flags) == _cr_alternate_key(first, &flags);
}

NSEventModifierFlags _CRMenuItemAlternateModifiers(NSMenuItem *item) {
    NSEventModifierFlags flags;
    _cr_alternate_key(item, &flags);
    return flags & (NSEventModifierFlagShift | NSEventModifierFlagOption);
}

NSArray<NSMenuItem *> *_CRMenuItemAlternates(NSMenuItem *item) {
    NSArray<NSMenuItem *> *items = item.menu.itemArray;
    NSUInteger next = item.menu ? (NSUInteger)([item.menu indexOfItem:item] + 1) : 0;
    if (next == 0 || next >= items.count || !items[next].isAlternate) return @[]; /* as nearly always */
    NSMenuItem *first = nil;
    NSMutableArray<NSMenuItem *> *alternates = [NSMutableArray array];
    for (NSMenuItem *each in items) {
        BOOL belongs = _CRMenuItemIsAlternateOf(each, first);
        if (!belongs) {
            if (first == item) break;
            first = each;
        } else if (first == item && !each.isHidden && !_CRMenuItemUnavailable(each) &&
                   _CRMenuItemAlternateModifiers(each) != _CRMenuItemAlternateModifiers(item)) {
            [alternates addObject:each];
        }
    }
    return alternates;
}
