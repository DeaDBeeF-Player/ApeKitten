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

@interface NSPopUpButton (CRMenuChanged)
- (void)_menuItemsChanged;
@end

/* The menu of a popup button (NSPopUpButton.menu): items added to it or removed from it reach the peer */
@interface _CRPopUpMenu : NSMenu
@property (nonatomic, weak) NSPopUpButton *owner;
@end

@implementation _CRPopUpMenu
- (void)addItem:(NSMenuItem *)newItem {
    [super addItem:newItem];
    [self.owner _menuItemsChanged];
}
- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index {
    [super insertItem:newItem atIndex:index];
    [self.owner _menuItemsChanged];
}
- (void)removeItem:(NSMenuItem *)item {
    [super removeItem:item];
    [self.owner _menuItemsChanged];
}
- (void)removeItemAtIndex:(NSInteger)index {
    [super removeItemAtIndex:index];
    [self.owner _menuItemsChanged];
}
- (void)removeAllItems {
    [super removeAllItems];
    [self.owner _menuItemsChanged];
}
@end

@implementation NSPopUpButton {
    NSMutableArray<NSString *> *_titles; /* the titles of the items of _itemsMenu, as the peer has them */
    NSArray<NSMenuItem *> *_shownItems;  /* the items of _itemsMenu the peer has */
    _CRPopUpMenu *_itemsMenu;
    BOOL _syncingMenu;
    int _codeChangeDepth; /* > 0 while items or the selection are changed by the program */
}

- (NSMenu *)menu { return _itemsMenu; }

/* AppKit's popup button takes the items of the menu which is set */
- (void)setMenu:(NSMenu *)menu {
    if (menu == _itemsMenu) return;
    NSArray<NSMenuItem *> *items = menu.itemArray;
    [menu removeAllItems];
    _syncingMenu = YES;
    [_itemsMenu removeAllItems];
    for (NSMenuItem *item in items) [_itemsMenu addItem:item];
    _syncingMenu = NO;
    [self _menuItemsChanged];
}

/* Puts the titles of the menu's items on the peer, keeping the selection where it still is */
- (void)_menuItemsChanged {
    if (_syncingMenu) return;
    NSArray<NSMenuItem *> *items = _itemsMenu.itemArray;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSMenuItem *item in items) [titles addObject:item.title ?: @""];
    NSUInteger old = _titles.count;
    BOOL appended = titles.count >= old;
    for (NSUInteger i = 0; appended && i < old; i++)
        appended = items[i] == _shownItems[i] && [titles[i] isEqualToString:_titles[i]];
    NSInteger selected = _peer && old > 0 ? _crb_popup_selected(_peer) : -1;
    /* the selection stays with its item, where that has gone to */
    NSInteger target = selected;
    if (selected >= 0 && (NSUInteger)selected < _shownItems.count) {
        NSMenuItem *kept = _shownItems[(NSUInteger)selected];
        for (NSUInteger i = 0; i < items.count; i++) {
            if (items[i] == kept) {
                target = (NSInteger)i;
                break;
            }
        }
    }
    _codeChangeDepth++;
    if (_peer) {
        if (!appended) {
            if (old > 0) _crb_popup_remove_all(_peer, old);
            old = 0;
        }
        for (NSUInteger i = old; i < titles.count; i++) _crb_popup_add(_peer, titles[i], i == 0);
        if (!appended && target >= 0 && titles.count > 0)
            _crb_popup_select(_peer, target < (NSInteger)titles.count ? target : (NSInteger)titles.count - 1);
    }
    _codeChangeDepth--;
    _titles = titles;
    _shownItems = items;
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
        _shownItems = @[];
        _itemsMenu = [[_CRPopUpMenu alloc] initWithTitle:@""];
        _itemsMenu.owner = self;
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                         forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}

/* A secondary click does not show the items */
- (NSMenu *)menuForEvent:(NSEvent *)event { return nil; }

- (NSArray<NSMenuItem *> *)itemArray {
    return _itemsMenu.itemArray;
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index {
    return [_itemsMenu itemAtIndex:index];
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
    [_itemsMenu addItem:[[NSMenuItem alloc] initWithTitle:title ?: @"" action:NULL keyEquivalent:@""]];
}

- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles {
    for (NSString *t in itemTitles) {
        [self addItemWithTitle:t];
    }
}

- (void)removeAllItems {
    [_itemsMenu removeAllItems];
}

- (void)selectItemAtIndex:(NSInteger)index {
    if (_peer && index >= 0 && (NSUInteger)index < _titles.count) {
        _codeChangeDepth++;
        _crb_popup_select(_peer, index);
        _codeChangeDepth--;
    }
}

@end
