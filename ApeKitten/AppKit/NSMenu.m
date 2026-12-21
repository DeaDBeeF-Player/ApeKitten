/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menus: the model of NSMenu and NSMenuItem, what of it is shown, and where a context menu opens. The backend builds and
 * shows the native menus (_CRMenus.h, backend/_crb_menu.h); no toolkit header or type here.
 */

#import <objc/runtime.h>
#import "_CRMenus.h"
#import "_CREvents.h"
#import "_CRView.h"
#import "_CRWindow.h"
#import "backend/_crb_menu.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSMenuItem () {
@public
    BOOL _separatorItem;
}
@end

static int _crMenuRefreshDepth = 0;

@implementation NSMenuItem

+ (NSMenuItem *)separatorItem {
    NSMenuItem *item = [[NSMenuItem alloc] init];
    item->_separatorItem = YES;
    item.enabled = NO;
    return item;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _enabled = YES;
        _title = @"";
        _keyEquivalent = @"";
        /* AppKit's default: an item with a key equivalent is Command+key (the Super key here, see _CRMenuItemKey); a
           program that wants the bare key sets the mask to 0 */
        _keyEquivalentModifierMask = NSEventModifierFlagCommand;
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode {
    self = [self init];
    if (self) {
        _title = string ? [string copy] : @"";
        _action = selector;
        _keyEquivalent = charCode ? [charCode copy] : @"";
    }
    return self;
}

- (BOOL)isSeparatorItem { return _separatorItem; }

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    /* The menu bars are built from the menu, so they have to follow */
    if (_crMenuRefreshDepth == 0) {
        _CRMenuBarsNeedRebuild();
    }
}

@end

/* --- What a backend builds a menu from --- */

static void _cr_menu_ask_delegate(NSMenu *menu) {
    if (menu.delegate && [menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
}

static void _cr_menu_notify_needs_update(NSMenu *menu) {
    if (!menu) return;
    _cr_menu_ask_delegate(menu);
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) {
            _cr_menu_notify_needs_update(item.submenu);
        }
    }
}

void _CRMenuEnumerate(NSMenu *menu, void (^block)(NSMenuItem *item, BOOL startsGroup)) {
    _cr_menu_ask_delegate(menu);
    BOOL any = NO, separated = NO;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isHidden || _CRMenuItemUnavailable(item)) continue;
        if (item.isSeparatorItem) {
            separated = any;
            continue;
        }
        BOOL startsGroup = separated;
        any = YES;
        separated = NO;
        block(item, startsGroup);
    }
}

/* AppKit shows the submenu's title when the item has none (the usual `[[NSMenuItem alloc] init]` plus
   `item.submenu = [[NSMenu alloc] initWithTitle:@"Edit"]`), and the first item of the main menu is the application
   menu, which a Mac program shows under the application's name. */
NSString *_CRMenuSubmenuTitle(NSMenu *menu, NSMenuItem *item) {
    NSString *title = item.title;
    if (title.length == 0 && item.submenu.title.length > 0) title = item.submenu.title;
    if (title.length == 0 && menu == NSApp.mainMenu && [menu itemAtIndex:0] == item) {
        NSString *name = _crb_menu_program_name();
        if (name) title = name;
    }
    return title ?: @"";
}

void _CRMenuRefreshBegin(NSMenu *menu) {
    _crMenuRefreshDepth++;
    _cr_menu_notify_needs_update(menu);
}

void _CRMenuRefreshEnd(void) {
    _crMenuRefreshDepth--;
}

/* Where a context menu opens (window coordinates), as AppKit has it: at the event it is given, else at the event
   which is being handled if that is a mouse event of this window, else at the pointer if it is over the window.
   NO: no position (the menu opens under the view). */
static BOOL _cr_context_menu_location(NSEvent *event, NSView *view, NSPoint *at) {
    if (!event) {
        NSEvent *current = _CRCurrentEvent();
        BOOL mouse = current && current.type != NSEventTypeKeyDown && current.type != NSEventTypeKeyUp;
        if (mouse && (!current.window || current.window == view.window)) event = current;
    }
    if (event) {
        *at = event.locationInWindow;
        return YES;
    }
    return [view.window _getPointerLocation:at];
}

@implementation NSMenu {
    NSMutableArray<NSMenuItem *> *_items;
}

- (instancetype)init {
    return [self initWithTitle:@""];
}

- (instancetype)initWithTitle:(NSString *)title {
    self = [super init];
    if (self) {
        _title = title ? [title copy] : @"";
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSMenuItem *> *)itemArray {
    return [_items copy];
}

- (NSInteger)numberOfItems {
    return (NSInteger)_items.count;
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

/* An item knows the menu that contains it (NSMenuItem.menu); app code relies on that, for example
   to tell a standalone item from one that is already in a menu. */
- (void)addItem:(NSMenuItem *)newItem {
    if (!newItem) return;
    [_items addObject:newItem];
    newItem.menu = self;
}

- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:string action:selector keyEquivalent:charCode];
    [self addItem:item];
    return item;
}

- (NSMenuItem *)insertItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode atIndex:(NSInteger)index {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:string action:selector keyEquivalent:charCode];
    [self insertItem:item atIndex:index];
    return item;
}

- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index {
    if (newItem && index >= 0 && (NSUInteger)index <= _items.count) {
        [_items insertObject:newItem atIndex:(NSUInteger)index];
        newItem.menu = self;
    }
}

- (void)removeItem:(NSMenuItem *)item {
    if (!item) return;
    [_items removeObject:item];
    if (item.menu == self) item.menu = nil;
}

- (void)removeItemAtIndex:(NSInteger)index {
    if (index >= 0 && (NSUInteger)index < _items.count) {
        NSMenuItem *item = _items[(NSUInteger)index];
        [_items removeObjectAtIndex:(NSUInteger)index];
        if (item.menu == self) item.menu = nil;
    }
}

- (void)removeAllItems {
    for (NSMenuItem *item in _items) {
        if (item.menu == self) item.menu = nil;
    }
    [_items removeAllObjects];
}

- (NSMenuItem *)itemWithTag:(NSInteger)tag {
    for (NSMenuItem *item in _items) {
        if (item.tag == tag) return item;
    }
    return nil;
}

- (NSMenuItem *)itemWithTitle:(NSString *)title {
    for (NSMenuItem *item in _items) {
        if (title && [item.title isEqualToString:title]) return item;
    }
    return nil;
}

- (NSInteger)indexOfItem:(NSMenuItem *)item {
    if (!item) return -1;
    NSUInteger idx = [_items indexOfObject:item];
    return idx == (NSUInteger)NSNotFound ? -1 : (NSInteger)idx;
}

- (NSInteger)indexOfItemWithTitle:(NSString *)title {
    NSUInteger i = 0;
    for (NSMenuItem *item in _items) {
        if (title && [item.title isEqualToString:title]) return (NSInteger)i;
        i++;
    }
    return -1;
}

- (NSInteger)indexOfItemWithTag:(NSInteger)tag {
    NSUInteger i = 0;
    for (NSMenuItem *item in _items) {
        if (item.tag == tag) return (NSInteger)i;
        i++;
    }
    return -1;
}

- (NSInteger)indexOfItemWithRepresentedObject:(id)object {
    NSUInteger i = 0;
    for (NSMenuItem *item in _items) {
        id represented = item.representedObject;
        if (object ? [represented isEqual:object] : (!represented && !item.separatorItem && !item.submenu)) {
            return (NSInteger)i;
        }
        i++;
    }
    return -1;
}

- (NSInteger)indexOfItemWithSubmenu:(NSMenu *)submenu {
    NSUInteger i = 0;
    for (NSMenuItem *item in _items) {
        if (item.submenu == submenu) return (NSInteger)i;
        i++;
    }
    return -1;
}

- (NSInteger)indexOfItemWithTarget:(id)target andAction:(SEL)actionSelector {
    NSUInteger i = 0;
    for (NSMenuItem *item in _items) {
        /* NULL action: any action. AppKit does not find an item with a submenu which has neither a target nor an
           action, even for (nil, NULL) */
        BOOL plainSubmenuItem = item.submenu && !item.target && !item.action;
        if (item.target == target && (!actionSelector || sel_isEqual(item.action, actionSelector)) && !plainSubmenuItem) {
            return (NSInteger)i;
        }
        i++;
    }
    return -1;
}

+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view {
    if (!menu || !view) return;
    NSPoint where;
    if (_cr_context_menu_location(event, view, &where)) {
        where = [view convertPoint:where fromView:nil];
        _crb_menu_popup(menu, view, &where);
    } else {
        _crb_menu_popup(menu, view, NULL);
    }
}

@end
