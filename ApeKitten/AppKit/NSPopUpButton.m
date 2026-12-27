/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The popup button: the titles of its items, its selection and its action, over a peer which shows them
 * (backend/_crb_control.h); no toolkit header or type here.
 */

#import "_CRControls.h"
#import "_CRMenus.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuController.h"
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
    NSInteger _pulledIndex; /* a pull-down list: the item chosen last, -1 none (the button shows item 0) */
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
    if (_pullsDown) [self _showPullDownTitle];
    [self _widgetSizeChanged];
}

/* A pull-down list shows its first item, the title, on the button whatever was chosen */
- (void)_showPullDownTitle {
    if (!_peer || _titles.count == 0 || _crb_popup_selected(_peer) == 0) return;
    _codeChangeDepth++;
    _crb_popup_select(_peer, 0);
    _codeChangeDepth--;
}

- (void)setPullsDown:(BOOL)pullsDown {
    if (_pullsDown == pullsDown) return;
    NSInteger selected = self.indexOfSelectedItem;
    _pullsDown = pullsDown;
    if (pullsDown) {
        _pulledIndex = -1;
        [self _showPullDownTitle];
    } else if (selected >= 0) {
        [self selectItemAtIndex:selected];
    }
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    return _crb_popup_create((__bridge void *)self);
}

- (void)_peerSelectionChanged {
    /* AppKit sends the action only for a choice made by the user, not for changes made from code */
    if (_codeChangeDepth > 0) return;
    if (_pullsDown) {
        /* the item chosen is the selected item until the next choice; the button goes on showing the title (the first
           item, which is no choice) */
        NSInteger chosen = _peer ? _crb_popup_selected(_peer) : -1;
        [self _showPullDownTitle];
        if (chosen <= 0) return;
        _pulledIndex = chosen;
    }
    id target = self.target;
    SEL act = self.action;
    if (target && act) {
        IMP imp = class_getMethodImplementation(object_getClass(target), act);
        if (imp) ((void (*)(id, SEL, id))(void *)imp)(target, act, self);
    }
}

/* --- The list as a modern menu --- */

/* The items as the list shows them: a check mark at the selected one, and choosing one makes the choice of the button,
   whatever action the item has (as with the lists of the toolkits). A pull-down list is without its first item, the title.
   chosen: the row to begin at. */
- (NSMenu *)_modernList:(NSMenuItem **)chosen {
    NSMenu *list = [[NSMenu alloc] initWithTitle:@""];
    list.font = _itemsMenu.font ?: self.font;
    list.userInterfaceLayoutDirection = _itemsMenu.userInterfaceLayoutDirection;
    NSInteger selected = _pullsDown ? -1 : self.indexOfSelectedItem;
    NSMenuItem *title = _pullsDown ? [_itemsMenu itemAtIndex:0] : nil;
    __block NSMenuItem *selectedRow = nil;
    _CRMenuEnumerateUpdated(_itemsMenu, ^(NSMenuItem *item, BOOL startsGroup) {
        if (item == title) return;
        if (startsGroup && list.numberOfItems > 0) [list addItem:[NSMenuItem separatorItem]];
        NSMenuItem *row = [list addItemWithTitle:item.title action:@selector(_modernItemChosen:) keyEquivalent:@""];
        row.target = self;
        row.representedObject = item;
        row.image = item.image;
        row.enabled = item.isEnabled;
        row.state = item.state;
        if ([self->_itemsMenu indexOfItem:item] != selected) return;
        row.state = NSControlStateValueOn;
        selectedRow = row;
    });
    *chosen = selectedRow;
    return list;
}

- (void)_modernItemChosen:(NSMenuItem *)row {
    NSInteger index = [_itemsMenu indexOfItem:row.representedObject]; /* (the program may have changed the items) */
    if (_peer && index >= 0) _crb_popup_select(_peer, index); /* (-_peerSelectionChanged does the rest) */
}

- (BOOL)_showModernMenu:(unsigned)button {
    if (!_CRModernMenusInUse()) return NO;
    if ([self.window isKindOfClass:[_CRPopupWindow class]]) return YES;
    __block BOOL shown = NO;
    _CRContextMenuRun(_itemsMenu, ^{
        NSMenuItem *chosen = nil;
        NSMenu *list = [self _modernList:&chosen];
        if (list.numberOfItems == 0) {
            shown = YES; /* (there is nothing to show) */
            return;
        }
        /* Below the button and at least as wide, as the lists of the drop-down buttons of current Windows programs */
        _CRModernMenuOpening opening = { CRPopupSideBelow, button, button == 0, self.bounds.size.width, 0 };
        shown = _CRModernMenuRunAtItem(list, self, self.bounds, opening, chosen);
    });
    return shown;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    return [self initWithFrame:frameRect pullsDown:NO];
}

- (instancetype)initWithFrame:(NSRect)buttonFrame pullsDown:(BOOL)flag {
    self = [super initWithFrame:buttonFrame];
    if (self) {
        _pullsDown = flag;
        _pulledIndex = -1;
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
    if (_pullsDown) return _pulledIndex >= 0 && (NSUInteger)_pulledIndex < _titles.count ? _pulledIndex : 0;
    return _crb_popup_selected(_peer);
}

/* As in AppKit: the title of a pull-down list is its first item; that of a popup list the selected item's */
- (NSString *)title {
    if (_pullsDown) return _titles.count ? _titles[0] : @"";
    return self.titleOfSelectedItem ?: @"";
}

/* As in AppKit: a pull-down list takes it as the title of its first item; a popup list selects the item which has the
   title, after adding one if there is none */
- (void)setTitle:(NSString *)title {
    NSString *value = title ?: @"";
    if (_pullsDown) {
        NSMenuItem *first = [_itemsMenu itemAtIndex:0];
        if (!first) {
            [self addItemWithTitle:value];
            return;
        }
        first.title = value;
        [self _menuItemsChanged];
        return;
    }
    if (![_titles containsObject:value]) [self addItemWithTitle:value];
    [self selectItemWithTitle:value];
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
    if (_pullsDown) {
        if (index >= -1 && index < (NSInteger)_titles.count) _pulledIndex = index;
        return;
    }
    if (_peer && index >= 0 && (NSUInteger)index < _titles.count) {
        _codeChangeDepth++;
        _crb_popup_select(_peer, index);
        _codeChangeDepth--;
    }
}

@end
