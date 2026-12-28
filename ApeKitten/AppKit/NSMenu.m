/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Menus: the model of NSMenu and NSMenuItem, what of it is shown, and where a context menu opens. The backend builds and
 * shows the native menus (_CRMenus.h, backend/_crb_menu.h); no toolkit header or type here.
 */

#import <objc/runtime.h>
#import "_CRMenuBarVisibility.h"
#import "_CRMenus.h"
#import "_CRMenuAlternates.h"
#import "_CREvents.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuController.h"
#import "_CRView.h"
#import "_CRWindow.h"
#import "backend/_crb_menu.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSMenuItem () {
@public
    BOOL _separatorItem;
    CGFloat _viewWidth; /* of the view when it was set */
}
@end

static int _crMenuRefreshDepth = 0;

/* Whether a menu is the main menu or one of its submenus */
static BOOL _cr_menu_in_tree(NSMenu *root, NSMenu *menu, int depth) {
    if (!root || depth > 16) return NO;
    if (root == menu) return YES;
    for (NSMenuItem *item in root.itemArray) {
        if (item.submenu && _cr_menu_in_tree(item.submenu, menu, depth + 1)) return YES;
    }
    return NO;
}

/* The menu bars are built from the main menu: one which changed in what they show (its items, their key equivalents,
   submenus, the titles of the bar) is built again, once, from the main loop, as AppKit shows such a change at once.
   The titles, states and enabling of the items in the menus are brought up to date when a menu opens, and a change
   made while one opens (-menuNeedsUpdate:) is shown by that refresh, which changes the menus of the bar in place. */
static BOOL g_menuBarsRebuildDue;

/* The menu whose delegate is asked to update it while something is built from it (_CRMenuEnumerate): what the delegate
   changes in it is built right after, so it is no reason to build the bars again. A delegate which fills its menu anew
   each time it is asked would have them built without end. */
static __unsafe_unretained NSMenu *g_menuAskedForBuild;

static BOOL _cr_menu_is_being_built(NSMenu *menu) {
    return menu && g_menuAskedForBuild && _cr_menu_in_tree(g_menuAskedForBuild, menu, 0);
}

static void _cr_main_menu_changed(NSMenu *menu) {
    if (!menu || _crMenuRefreshDepth > 0 || g_menuBarsRebuildDue || _cr_menu_is_being_built(menu)) return;
    if (!NSApp || !_cr_menu_in_tree(NSApp.mainMenu, menu, 0)) return;
    g_menuBarsRebuildDue = YES;
    _crb_app_perform_when_idle(^{
        g_menuBarsRebuildDue = NO;
        _CRMenuBarsNeedRebuild();
    });
}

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

/* As in AppKit: an item of no menu, with a copy of the submenu. (AppKit copies the view too, by archiving it: a view can't be
   archived here.) */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSMenuItem *copy = [[[self class] alloc] init];
    copy->_separatorItem = _separatorItem;
    copy->_title = _title;
    copy->_toolTip = _toolTip;
    copy->_target = _target;
    copy->_action = _action;
    copy->_keyEquivalent = _keyEquivalent;
    copy->_keyEquivalentModifierMask = _keyEquivalentModifierMask;
    copy->_tag = _tag;
    copy->_state = _state;
    copy->_enabled = _enabled;
    copy->_hidden = _hidden;
    copy->_alternate = _alternate;
    copy->_image = [_image copy];
    copy->_preferredImageVisibility = _preferredImageVisibility;
    copy->_submenu = [_submenu copy];
    copy->_representedObject = _representedObject;
    return copy;
}

- (BOOL)isSeparatorItem { return _separatorItem; }

- (void)setKeyEquivalent:(NSString *)keyEquivalent {
    NSString *value = keyEquivalent ? [keyEquivalent copy] : @"";
    if ([_keyEquivalent isEqualToString:value]) return;
    _keyEquivalent = value;
    _cr_main_menu_changed(_menu);
}

- (void)setKeyEquivalentModifierMask:(NSUInteger)mask {
    if (_keyEquivalentModifierMask == mask) return;
    _keyEquivalentModifierMask = mask;
    _cr_main_menu_changed(_menu);
}

- (void)setAlternate:(BOOL)alternate {
    if (_alternate == alternate) return;
    _alternate = alternate;
    _cr_main_menu_changed(_menu);
}

- (void)setSubmenu:(NSMenu *)submenu {
    if (_submenu == submenu) return;
    _submenu = submenu;
    _cr_main_menu_changed(_menu);
}

/* The bar shows the titles of the main menu's items itself; those of the items in its menus are brought up to date
   when a menu opens */
- (void)setTitle:(NSString *)title {
    NSString *value = title ? [title copy] : @"";
    if ([_title isEqualToString:value]) return;
    _title = value;
    if (_menu && _menu == NSApp.mainMenu) _cr_main_menu_changed(_menu);
}

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    /* The menu bars are built from the menu, so they have to follow */
    if (_crMenuRefreshDepth == 0 && !_cr_menu_is_being_built(_menu)) {
        _CRMenuBarsNeedRebuild();
    }
}

/* --- Its view --- */

- (void)setView:(NSView *)view {
    if (_view == view) return;
    if (_view && _view->_menuItem == self) _view->_menuItem = nil;
    _view = view;
    _viewWidth = view.frame.size.width;
    if (view) view->_menuItem = self;
    _cr_main_menu_changed(_menu);
}

- (CGFloat)_leastViewWidth {
    return _view.autoresizingMask & NSViewWidthSizable ? _viewWidth : _view.frame.size.width;
}

/* APEKITTEN STUB: NO in the menus of the backends */
- (BOOL)isHighlighted { return _CRModernMenuItemIsHighlighted(self); }

@end

@implementation NSView (NSViewEnclosingMenuItem)
- (NSMenuItem *)enclosingMenuItem {
    for (NSView *view = self; view; view = view->_superview) {
        NSMenuItem *item = view->_menuItem;
        if (item) return item;
    }
    return nil;
}
@end

/* --- What a backend builds a menu from --- */

/* The menu whose delegate was asked already for the opening under way (+popUpContextMenu:withEvent:forView:) */
static __unsafe_unretained NSMenu *g_menuUpdatedForOpening;

static void _cr_menu_ask_delegate(NSMenu *menu) {
    if (menu == g_menuUpdatedForOpening) return;
    if (menu.delegate && [menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
}

static int g_openMenus; /* with the submenus */

BOOL _CRMenuIsOpen(void) { return g_openMenus > 0; }

void _CRMenuWillOpen(NSMenu *menu) {
    if (g_openMenus++ == 0) _CRTimersTrackingBegan();
    id<NSMenuDelegate> delegate = menu.delegate;
    if (delegate && [delegate respondsToSelector:@selector(menuWillOpen:)]) [delegate menuWillOpen:menu];
}

void _CRMenuDidClose(NSMenu *menu) {
    if (g_openMenus > 0) g_openMenus--;
    id<NSMenuDelegate> delegate = menu.delegate;
    if (delegate && [delegate respondsToSelector:@selector(menuDidClose:)]) [delegate menuDidClose:menu];
}

/* The context menu which is open, until its delegate heard that it closed */
static NSMenu *g_openContextMenu;
/* Its submenus which are open, the outer ones first */
static NSArray<NSMenu *> *g_openSubmenus;

void _CRSubmenusChanged(NSArray<NSMenu *> *open, NSArray<NSMenu *> *chain) {
    NSUInteger same = 0;
    while (same < open.count && same < chain.count && open[same] == chain[same]) same++;
    for (NSUInteger i = open.count; i > same; i--) _CRMenuDidClose(open[i - 1]);
    for (NSUInteger i = same; i < chain.count; i++) _CRMenuWillOpen(chain[i]);
}

void _CRContextSubmenusAreOpen(NSArray<NSMenu *> *chain) {
    if (!g_openContextMenu) return; /* what the toolkit takes down after the menu closed */
    NSArray<NSMenu *> *open = g_openSubmenus;
    g_openSubmenus = [chain copy];
    _CRSubmenusChanged(open, chain);
}

void _CRContextSubmenuClosed(NSMenu *submenu) {
    for (NSUInteger i = 0; i < g_openSubmenus.count; i++) {
        if (g_openSubmenus[i] != submenu) continue;
        _CRContextSubmenusAreOpen([g_openSubmenus subarrayWithRange:NSMakeRange(0, i)]);
        return;
    }
}

void _CRContextMenuDidClose(void) {
    _CRContextSubmenusAreOpen(@[]);
    NSMenu *menu = g_openContextMenu;
    g_openContextMenu = nil;
    if (menu) _CRMenuDidClose(menu);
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
    NSMenu *outer = g_menuAskedForBuild;
    g_menuAskedForBuild = menu;
    _cr_menu_ask_delegate(menu);
    g_menuAskedForBuild = outer;
    _CRMenuEnumerateUpdated(menu, block);
}

void _CRMenuEnumerateUpdated(NSMenu *menu, void (^block)(NSMenuItem *item, BOOL startsGroup)) {
    BOOL any = NO, separated = NO;
    NSMenuItem *first = nil; /* of a group of alternates */
    for (NSMenuItem *item in menu.itemArray) {
        if (_CRMenuItemIsAlternateOf(item, first)) continue;
        first = item;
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

/* The button (CRButton…) of a press which is still held, 0 for none: its release over an item chooses that */
static unsigned _cr_button_still_held(NSEvent *event) {
    NSInteger number;
    switch (event.type) {
        case NSEventTypeLeftMouseDown: case NSEventTypeLeftMouseDragged: number = 0; break;
        case NSEventTypeRightMouseDown: case NSEventTypeRightMouseDragged: number = 1; break;
        case NSEventTypeOtherMouseDown: case NSEventTypeOtherMouseDragged: number = event.buttonNumber; break;
        default: return 0;
    }
    if (!(_CRPressedButtonsMask & ((NSUInteger)1 << (number & 31)))) return 0;
    if (number == 0) return CRButtonPrimary;
    if (number == 1) return CRButtonSecondary;
    return number == 2 ? CRButtonMiddle : (unsigned)number + 5; /* (see _CRButtonNumber) */
}

/* Shows the menu as a modern one, where those are in use. NO: it is not shown. */
static BOOL _cr_run_modern_context_menu(NSMenu *menu, NSView *view, NSRect rect, _CRModernMenuOpening opening) {
    if (!_CRModernMenusInUse()) return NO;
    /* (a menu of the toolkit could not be used while the popup it belongs to has the input) */
    if ([view.window isKindOfClass:[_CRPopupWindow class]]) return YES;
    return _CRModernMenuRun(menu, view, rect, opening);
}

@implementation NSMenu {
    NSMutableArray<NSMenuItem *> *_items;
    BOOL _hasDirection; /* its own one */
    NSUserInterfaceLayoutDirection _direction;
}

- (NSUserInterfaceLayoutDirection)userInterfaceLayoutDirection {
    return _hasDirection ? _direction : [NSApplication sharedApplication].userInterfaceLayoutDirection;
}

- (void)setUserInterfaceLayoutDirection:(NSUserInterfaceLayoutDirection)direction {
    if (_hasDirection && direction == _direction) return;
    _hasDirection = YES;
    _direction = direction;
    _cr_main_menu_changed(self);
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

/* As in AppKit: with copies of the items and of their submenus; the delegate is the same, the font is not copied */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSMenu *copy =[[[self class] alloc] initWithTitle:_title];
    copy->_toolTip = _toolTip;
    copy->_delegate = _delegate;
    copy->_autoenablesItems = _autoenablesItems;
    copy->_hasDirection = _hasDirection;
    copy->_direction = _direction;
    for (NSMenuItem *item in _items) [copy addItem:[item copy]];
    return copy;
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
    _cr_main_menu_changed(self);
}

/* (the bar may show the title of a submenu, see _CRMenuSubmenuTitle) */
- (void)setTitle:(NSString *)title {
    NSString *value = title ? [title copy] : @"";
    if ([_title isEqualToString:value]) return;
    _title = value;
    _cr_main_menu_changed(self);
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
        _cr_main_menu_changed(self);
    }
}

- (void)removeItem:(NSMenuItem *)item {
    if (!item || ![_items containsObject:item]) return;
    [_items removeObject:item];
    if (item.menu == self) item.menu = nil;
    _cr_main_menu_changed(self);
}

- (void)removeItemAtIndex:(NSInteger)index {
    if (index >= 0 && (NSUInteger)index < _items.count) {
        NSMenuItem *item = _items[(NSUInteger)index];
        [_items removeObjectAtIndex:(NSUInteger)index];
        if (item.menu == self) item.menu = nil;
        _cr_main_menu_changed(self);
    }
}

- (void)removeAllItems {
    if (!_items.count) return;
    for (NSMenuItem *item in _items) {
        if (item.menu == self) item.menu = nil;
    }
    [_items removeAllObjects];
    _cr_main_menu_changed(self);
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
    BOOL located = _cr_context_menu_location(event, view, &where);
    if (located) where = [view convertPoint:where fromView:nil];
    const NSPoint *at = located ? &where : NULL;
    NSEvent *cause = event ?: _CRCurrentEvent();
    _CRContextMenuRun(menu, ^{
        _CRModernMenuOpening opening = { at ? CRPopupSideAtPoint : CRPopupSideBelow, _cr_button_still_held(cause),
                                         cause.type == NSEventTypeKeyDown, 0.0, 0 };
        NSRect rect = at ? NSMakeRect(at->x, at->y, 0.0, 0.0) : view.bounds;
        if (!_cr_run_modern_context_menu(menu, view, rect, opening)) _crb_menu_popup(menu, view, at, NULL);
    });
}

+ (BOOL)menuBarVisible { return _CRMenuBarVisible(); }
+ (void)setMenuBarVisible:(BOOL)visible { _CRMenuBarSetVisible(visible); }

/* APEKITTEN STUB: not for the menus of the backends */
- (void)cancelTracking { _CRModernMenuCancel(self); }
- (void)cancelTrackingWithoutAnimation { _CRModernMenuCancel(self); }

@end

/* As in AppKit, the delegate is asked to update the menu, then hears that it opens, and that it closed once the menu is
   gone, before the action of the chosen item is sent; this returns after the action */
void _CRContextMenuRun(NSMenu *menu, void (^show)(void)) {
    _cr_menu_ask_delegate(menu);
    NSMenu *outer = g_menuUpdatedForOpening;
    g_menuUpdatedForOpening = menu;
    NSMenu *outerOpen = g_openContextMenu;
    NSArray<NSMenu *> *outerSubmenus = g_openSubmenus;
    g_openContextMenu = menu;
    g_openSubmenus = nil;
    _CRMenuWillOpen(menu);
    show();
    g_menuUpdatedForOpening = outer;
    _CRContextMenuDidClose();
    g_openContextMenu = outerOpen;
    g_openSubmenus = outerSubmenus;
}

void _CRContextMenuOpenBeside(NSMenu *menu, NSView *view, NSRect rect) {
    _CRContextMenuRun(menu, ^{
        _CRModernMenuOpening opening = { CRPopupSideBelow, 0, YES, 0.0, 0 };
        if (!_cr_run_modern_context_menu(menu, view, rect, opening)) _crb_menu_popup(menu, view, NULL, &rect);
    });
}
