/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * How the menus which ApeKitten draws itself behave: see _CRModernMenuTracker.h. The rules are those of the menus of WinUI
 * (github.com/microsoft/microsoft-ui-xaml, commit 340ddcd: MenuBarItem, CascadingMenuHelper, MenuFlyoutPresenter,
 * MenuFlyoutItem, the access key mode); a comment says where they differ.
 */

#import "_CRModernMenuTracker.h"
#import "_CRMenuAccessKeys.h"
#import "_CRMenuSearch.h"
#import "_CRModernMenuMetrics.h"
#import "_CREvents.h"
#import <math.h>

#define CR_MM_NEVER (-1.0)

static const NSEventModifierFlags kModifiers = NSEventModifierFlagShift | NSEventModifierFlagControl |
                                               NSEventModifierFlagOption | NSEventModifierFlagCommand;

static BOOL _cr_mt_opens_submenu(_CRModernMenuRow *row) {
    return row.enabled && (row.hasSubmenu || row.item.submenu != nil); /* (a disabled search result can be chosen) */
}

static BOOL _cr_mt_bar_item_has_menu(_CRModernMenuBarItem *item) {
    return !item.item || item.item.submenu != nil;
}

/* The primary and the secondary button are the same in the menus, as in AppKit. Another one performs only if it opened the
   menu. */
static BOOL _cr_mt_performs(unsigned button) {
    return button == CRButtonPrimary || button == CRButtonSecondary;
}

/* The keys which go on to work while Alt is held for the alternate items */
static BOOL _cr_mt_is_menu_key(CRKey key) {
    switch (key) {
        case CRKeyUp: case CRKeyDown: case CRKeyLeft: case CRKeyRight: case CRKeyReturn: case CRKeyKeypadEnter:
        case CRKeyHome: case CRKeyEnd: case CRKeyPageUp: case CRKeyPageDown: return YES;
        default: return NO;
    }
}

/* --- An open menu --- */

/* What the view shows, to tell the delegate only of changes */
typedef struct {
    BOOL told;
    NSInteger highlighted, focused, open;
    BOOL pressed, keys;
    CGFloat offset;
} _CRModernMenuShown;

@interface _CRModernMenuState () {
@public
    _CRModernMenuLayout *_layout;
    NSMenu *_menu;
    NSInteger _highlightedRow, _focusedRow, _openRow;
    BOOL _pressed, _showsKeys, _opensLeft;
    CGFloat _scrollOffset;
    NSArray<NSString *> *_keys; /* of the rows, also while they are not shown */
    NSInteger _viewRow;         /* the row with the search field, -1 for none; not one with the view of an item */
    _CRModernMenuShown _shown;
}
@end

@implementation _CRModernMenuState
@synthesize layout = _layout, menu = _menu, highlightedRow = _highlightedRow, focusedRow = _focusedRow;
@synthesize openRow = _openRow, pressed = _pressed, scrollOffset = _scrollOffset, opensLeft = _opensLeft;

- (instancetype)_initWithLayout:(_CRModernMenuLayout *)layout menu:(NSMenu *)menu {
    self = [super init];
    if (!self) return nil;
    _menu = menu;
    _openRow = -1;
    [self _setLayout:layout];
    return self;
}

- (void)_setLayout:(_CRModernMenuLayout *)layout {
    _layout = layout;
    _highlightedRow = _focusedRow = _viewRow = -1;
    _pressed = NO;
    _scrollOffset = 0.0;
    NSInteger index = 0;
    for (_CRModernMenuRow *row in layout.rows) {
        if (row.kind == _CRModernMenuRowView && !row.hasItemView && _viewRow < 0) _viewRow = index;
        index++;
    }
    [self _chooseKeys];
}

/* An alternate has the key of the row it stands for */
- (void)_chooseKeys {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (_CRModernMenuRow *row in _layout.baseRows) [titles addObject:row.title];
    /* The keys of disabled rows are not shown and do nothing, but no other row gets them: the keys of a menu stay the same
       when its items are enabled and disabled. Where a text can be typed there are none. */
    NSMutableArray<NSString *> *keys = nil;
    if (_viewRow < 0) {
        keys = [_CRMenuAccessKeysForTitles(titles, NULL) mutableCopy];
        for (NSUInteger i = 0; i < keys.count; i++) {
            if (!_layout.rows[i].selectable) keys[i] = @"";
        }
    }
    _keys = keys;
}

- (NSArray<NSString *> *)accessKeys {
    return _showsKeys ? _keys : nil;
}

- (_CRModernMenuRow *)_rowAt:(NSInteger)row {
    return row >= 0 && row < (NSInteger)_layout.rows.count ? _layout.rows[(NSUInteger)row] : nil;
}

/* The row which Enter performs */
- (NSInteger)_currentRow {
    return _focusedRow >= 0 ? _focusedRow : _highlightedRow;
}

- (void)_clearRows {
    _highlightedRow = _focusedRow = -1;
    _pressed = NO;
}

/* The next stop for Down or Up: the rows which take the keyboard and the row with a view, which is where no row is chosen */
- (NSInteger)_stopAfter:(NSInteger)row down:(BOOL)down {
    NSInteger count = (NSInteger)_layout.rows.count;
    if (row < 0) row = _viewRow;
    if (row < 0) return [_layout rowAfter:-1 down:down];
    for (NSInteger i = 0; i < count; i++) {
        row = (row + (down ? 1 : count - 1)) % count;
        if (row == _viewRow || _layout.rows[(NSUInteger)row].takesKeyboard) return row;
    }
    return -1;
}

- (void)_scrollToRow:(NSInteger)row {
    if (row < 0) return;
    _scrollOffset = [_layout scrollOffset:_scrollOffset toShowRow:row];
}

- (_CRModernMenuShown)_now {
    _CRModernMenuShown now = { YES, _highlightedRow, _focusedRow, _openRow, _pressed, _showsKeys, _scrollOffset };
    return now;
}

- (BOOL)_looksDifferent {
    _CRModernMenuShown now = [self _now];
    return !_shown.told || _shown.highlighted != now.highlighted || _shown.focused != now.focused ||
           _shown.open != now.open || _shown.pressed != now.pressed || _shown.keys != now.keys ||
           _shown.offset != now.offset;
}
@end

/* --- The tracker --- */

@implementation _CRModernMenuTracker {
    NSMutableArray<_CRModernMenuState *> *_open;
    BOOL _context;    /* the session is that of a context menu */
    BOOL _showsKeys;
    NSArray<NSString *> *_barKeys;
    NSInteger _lastBarItem; /* used last: where Alt goes */
    _CRModernMenuShown _barShown;

    /* The input which waits until the delegate has returned */
    BOOL _busy;
    NSMutableArray<BOOL (^)(void)> *_waiting;
    BOOL _performs;
    NSMenuItem *_performItem;
    _CRModernMenuRow *_performRow;

    /* Timers */
    NSTimeInterval _now, _openTime, _closeTime, _toldTime;
    NSInteger _openLevel, _openRow; /* the row whose submenu opens */
    NSInteger _closeLevel;          /* the menus from this one on close; -1 for none */

    /* The pointer */
    BOOL _hasPlace;
    _CRModernMenuPlace _place;
    NSInteger _changedLevel;           /* menus from this one on opened or closed since the last input of the pointer */
    NSInteger _hoverLevel, _hoverRow;  /* what it was on when it moved last; level -1: in no menu */
    unsigned _openButton;              /* the button which opened a menu and is still held */
    BOOL _hasAnchor, _dragged;
    _CRModernMenuPlace _anchor;
    NSInteger _pressedLevel, _pressedRow;
    _CRModernMenuRow *_pressedShown;   /* what the pressed row showed then: with modifier keys it may show another item */
    unsigned _pressedButton;           /* on a row, or on an item of the bar */
    unsigned _menuButton;              /* went down anywhere in a menu, but not in a view, and is still held */
    NSInteger _pressedBarItem;
    unsigned _viewButton;              /* pressed in the view of a row */
    BOOL _itemViewHasPress;            /* and that is the view of an item: the pointer is the view's until the release */

    /* The keyboard */
    BOOL _altDown, _altAlone;
    CRKey _pressedKey;                 /* Enter or Space, which perform on their release... */
    _CRModernMenuRow *_pressedKeyShown; /* ...what the chosen row showed when they went down */
    _CRKeyLetters _otherLetters;       /* of the key which is dealt with */
    NSArray<NSString *> *_typed;       /* to choose a row by the beginning of its title; nil for nothing yet */
    NSTimeInterval _typedTime;         /* of its last letter */
}
@synthesize delegate = _delegate, submenuDelay = _submenuDelay, active = _active, viewHasText = _viewHasText;
@synthesize highlightedBarItem = _highlightedBarItem, openBarItem = _openBarItem, focusedBarItem = _focusedBarItem;
@synthesize barLayout = _barLayout, modifiers = _modifiers;

- (instancetype)initWithDelegate:(id<_CRModernMenuTrackerDelegate>)delegate {
    self = [super init];
    if (!self) return nil;
    _delegate = delegate;
    _submenuDelay = CR_MM_SUBMENU_DELAY;
    _open = [NSMutableArray array];
    _waiting = [NSMutableArray array];
    _highlightedBarItem = _openBarItem = _focusedBarItem = _lastBarItem = _pressedBarItem = -1;
    _openTime = _closeTime = _toldTime = CR_MM_NEVER;
    _closeLevel = _hoverLevel = _hoverRow = _pressedLevel = _pressedRow = -1;
    _changedLevel = NSIntegerMax;
    return self;
}

- (NSArray<_CRModernMenuState *> *)menus {
    return [_open copy];
}

- (NSArray<NSString *> *)barAccessKeys {
    return _active && !_context && _showsKeys ? _barKeys : nil;
}

- (BOOL)barPressed {
    return _pressedBarItem >= 0 && _pressedBarItem == _highlightedBarItem;
}

/* --- One input after the other --- */

- (BOOL)_handle:(BOOL (^)(void))input {
    if (_busy) {
        [_waiting addObject:[input copy]];
        return YES;
    }
    _CRModernMenuTracker *living = self; /* the delegate may let go of it */
    _busy = YES;
    BOOL used = input();
    [self _tellChanges];
    while (_waiting.count > 0) {
        BOOL (^next)(void) = _waiting.firstObject;
        [_waiting removeObjectAtIndex:0];
        next();
        [self _tellChanges];
    }
    _busy = NO;
    if (_performs) {
        NSMenuItem *item = _performItem;
        _CRModernMenuRow *row = _performRow;
        _performs = NO;
        _performItem = nil;
        _performRow = nil;
        [_delegate tracker:living performItem:item row:row];
    }
    return used;
}

- (void)_tellChanges {
    for (NSUInteger i = 0; i < _open.count; i++) {
        _CRModernMenuState *state = _open[i];
        state->_showsKeys = _showsKeys;
        state->_pressed = _pressedLevel == (NSInteger)i && _cr_mt_performs(_pressedButton) &&
                          state->_highlightedRow >= 0 && state->_highlightedRow == _pressedRow;
        if (![state _looksDifferent]) continue;
        state->_shown = [state _now];
        [_delegate tracker:self stateChangedAtLevel:(NSInteger)i];
    }
    _CRModernMenuShown bar = { YES, _highlightedBarItem, _focusedBarItem, _openBarItem, self.barPressed,
                               self.barAccessKeys != nil, 0.0 };
    if (_barLayout && (!_barShown.told || _barShown.highlighted != bar.highlighted || _barShown.focused != bar.focused ||
                       _barShown.open != bar.open || _barShown.pressed != bar.pressed || _barShown.keys != bar.keys)) {
        _barShown = bar;
        [_delegate trackerBarStateChanged:self];
    }
    NSTimeInterval next = _openTime;
    if (_closeTime >= 0.0 && (next < 0.0 || _closeTime < next)) next = _closeTime;
    if (next != _toldTime) {
        _toldTime = next;
        [_delegate tracker:self setTimer:next];
    }
}

/* --- Timers --- */

- (void)_cancelOpening {
    _openTime = CR_MM_NEVER;
}

- (void)_cancelClosing {
    _closeTime = CR_MM_NEVER;
    _closeLevel = -1;
}

- (void)_closeLater:(NSInteger)level {
    if (_closeLevel >= 0 && _closeLevel < level) return; /* it closes with the one before */
    _closeLevel = level;
    _closeTime = _now + _submenuDelay;
}

- (void)timerFiredAtTime:(NSTimeInterval)time {
    [self _handle:^BOOL {
        self->_now = time;
        self->_toldTime = CR_MM_NEVER; /* it is used up */
        const NSTimeInterval due = time + 1e-6;
        BOOL opens = self->_openTime >= 0.0 && self->_openTime <= due;
        if (self->_closeTime >= 0.0 && self->_closeTime <= due) {
            NSInteger level = self->_closeLevel;
            [self _cancelClosing];
            [self _closeDownTo:level];
        }
        if (opens && self->_openTime >= 0.0) {
            NSInteger level = self->_openLevel, row = self->_openRow;
            [self _cancelOpening];
            [self _openSubmenuOfRow:row atLevel:level byKeyboard:NO];
        }
        return YES;
    }];
}

/* --- Opening and closing --- */

- (BOOL)_begin {
    return [self _beginByPointer:NO];
}

- (BOOL)_beginByPointer:(BOOL)byPointer {
    if (_active) return YES;
    if (![_delegate trackerWillBegin:self]) return NO;
    /* Where the pointer went without a session is not known: its first place in this one is where it lies */
    if (!byPointer) _hasPlace = NO;
    _active = YES;
    _showsKeys = NO;
    return YES;
}

- (void)_end:(_CRModernMenuEnd)reason passPressOn:(BOOL)passPressOn {
    if (!_active) return;
    [self _closeDownTo:0];
    [self _cancelOpening];
    [self _cancelClosing];
    _active = NO;
    _context = NO;
    _showsKeys = NO;
    _focusedBarItem = _pressedBarItem = -1;
    _pressedKey = CRKeyNone;
    [self _forgetTyped];
    _openButton = _pressedButton = _menuButton = _viewButton = 0;
    _itemViewHasPress = NO;
    _viewHasText = NO;
    [self _tellChanges];
    [_delegate tracker:self didEnd:reason passPressOn:passPressOn];
}

- (void)_closeDownTo:(NSInteger)level {
    if (level < 0) level = 0;
    while ((NSInteger)_open.count > level) {
        NSInteger last = (NSInteger)_open.count - 1;
        _CRModernMenuState *state = _open[(NSUInteger)last];
        [_delegate tracker:self closeMenuAtLevel:last];
        [_open removeLastObject];
        if (last > 0) _open[(NSUInteger)last - 1]->_openRow = -1;
        if (last < _changedLevel) _changedLevel = last;
        if (state->_menu) [_delegate tracker:self menuDidClose:state->_menu];
    }
    if (level == 0) _openBarItem = -1;
    if (_closeLevel >= level) [self _cancelClosing];
    if (_openTime >= 0.0 && _openLevel >= level) [self _cancelOpening];
    if (_hoverLevel >= level) _hoverLevel = _hoverRow = -1;
    if (_pressedLevel >= level) _pressedLevel = _pressedRow = -1;
}

/* A menu after the last one, whose owner is set already. NO: it could not be shown. */
- (BOOL)_push:(_CRModernMenuLayout *)layout menu:(NSMenu *)menu byKeyboard:(BOOL)byKeyboard {
    NSInteger level = (NSInteger)_open.count;
    [self _forgetTyped];
    [layout showAlternatesForModifiers:_modifiers];
    _CRModernMenuState *state = [[_CRModernMenuState alloc] _initWithLayout:layout menu:menu];
    state->_showsKeys = _showsKeys;
    if (state->_viewRow >= 0) {
        _viewHasText = NO;
    } else if (byKeyboard) {
        state->_focusedRow = [layout rowAfter:-1 down:YES];
        [state _scrollToRow:state->_focusedRow];
    }
    [_open addObject:state];
    if (level < _changedLevel) _changedLevel = level;
    if (menu) [_delegate tracker:self menuWillOpen:menu];
    if (![_delegate tracker:self openMenuAtLevel:level]) {
        [_open removeLastObject];
        if (level > 0) _open[(NSUInteger)level - 1]->_openRow = -1;
        if (menu) [_delegate tracker:self menuDidClose:menu];
        return NO;
    }
    /* The field can be typed into at once, however the menu was opened */
    if (state->_viewRow >= 0) [_delegate tracker:self focusViewOfRow:state->_viewRow atLevel:level];
    return YES;
}

- (_CRModernMenuBarItem *)_barItem:(NSInteger)item {
    if (_context || item < 0 || item >= (NSInteger)_barLayout.items.count) return nil;
    return _barLayout.items[(NSUInteger)item];
}

/* NO: there is nothing to open, and all is as before */
- (BOOL)_openBarItem:(NSInteger)index byKeyboard:(BOOL)byKeyboard {
    _CRModernMenuBarItem *item = [self _barItem:index];
    if (!item.enabled || !_cr_mt_bar_item_has_menu(item)) return NO;
    _CRModernMenuLayout *layout = [_delegate tracker:self layoutOfBarItem:index];
    if (layout.rows.count == 0 || ![self _beginByPointer:!byKeyboard]) return NO;
    [self _cancelOpening];
    [self _closeDownTo:0];
    _openBarItem = _lastBarItem = index;
    _focusedBarItem = -1;
    if (byKeyboard) _highlightedBarItem = -1; /* the pointer may still lie on another one */
    if (![self _push:layout menu:item.item.submenu byKeyboard:byKeyboard]) {
        [self _end:_CRModernMenuEndNotOpened passPressOn:NO];
    }
    return YES;
}

- (void)_openSubmenuOfRow:(NSInteger)index atLevel:(NSInteger)level byKeyboard:(BOOL)byKeyboard {
    [self _cancelOpening];
    if (level >= (NSInteger)_open.count) return;
    _CRModernMenuState *state = _open[(NSUInteger)level];
    _CRModernMenuRow *row = [state _rowAt:index];
    if (!row.selectable || !_cr_mt_opens_submenu(row)) return;
    if (state->_openRow == index) {
        if (_closeLevel == level + 1) [self _cancelClosing];
        if (byKeyboard) [self _chooseFirstRowAtLevel:level + 1];
        return;
    }
    _CRModernMenuLayout *layout = [_delegate tracker:self layoutOfSubmenuOfRow:index atLevel:level];
    [self _closeDownTo:level + 1];
    if (layout.rows.count == 0) return;
    if (byKeyboard) [state _clearRows];
    state->_openRow = index;
    if (![self _push:layout menu:row.item.submenu byKeyboard:byKeyboard] && byKeyboard) state->_focusedRow = index;
}

/* The menu closes, and the row it belongs to has the focus */
- (void)_closeBackToRowAtLevel:(NSInteger)level {
    _CRModernMenuState *owner = _open[(NSUInteger)level - 1];
    NSInteger row = owner->_openRow;
    [self _closeDownTo:level];
    [self _clearRows];
    owner->_focusedRow = row;
    [owner _scrollToRow:row];
}

- (void)_clearRows {
    for (_CRModernMenuState *state in _open) [state _clearRows];
    _pressedLevel = _pressedRow = -1;
}

- (void)_chooseFirstRowAtLevel:(NSInteger)level {
    _CRModernMenuState *state = _open[(NSUInteger)level];
    if ([state _currentRow] >= 0) return;
    [self _clearRows];
    if (state->_viewRow >= 0) return;
    state->_focusedRow = [state->_layout rowAfter:-1 down:YES];
    [state _scrollToRow:state->_focusedRow];
}

- (void)_performRow:(_CRModernMenuRow *)row {
    if (!row.selectable || (row.hasItemView && !row.item.action)) return;
    [self _end:_CRModernMenuEndPerformed passPressOn:NO];
    _performs = YES;
    _performRow = row;
    _performItem = row.item;
}

- (void)_performBarItem:(NSInteger)index {
    _CRModernMenuBarItem *item = [self _barItem:index];
    if (!item.enabled || _cr_mt_bar_item_has_menu(item)) return;
    _lastBarItem = index;
    [self _end:_CRModernMenuEndPerformed passPressOn:NO];
    if (!item.item.action) return;
    _performs = YES;
    _performItem = item.item;
}

/* --- Alternate items --- */

- (void)_setModifiers:(NSEventModifierFlags)modifiers {
    if (modifiers == _modifiers) return;
    _modifiers = modifiers;
    for (NSInteger level = 0; level < (NSInteger)_open.count; level++) [self _showAlternatesAtLevel:level];
}

- (void)setModifiers:(NSEventModifierFlags)modifiers {
    NSEventModifierFlags held = modifiers & kModifiers;
    if (held == _modifiers && !_busy) return;
    [self _handle:^BOOL {
        [self _setModifiers:held];
        return YES;
    }];
}

/* The rows change in their places: what is highlighted or chosen stays so */
- (void)_showAlternatesAtLevel:(NSInteger)level {
    _CRModernMenuState *state = _open[(NSUInteger)level];
    NSMenu *submenu = [state _rowAt:state->_openRow].item.submenu;
    if (![state->_layout showAlternatesForModifiers:_modifiers]) return;
    [state _chooseKeys];
    state->_shown.told = NO;
    if (state->_openRow >= 0 && [state _rowAt:state->_openRow].item.submenu != submenu) [self _closeDownTo:level + 1];
    if (_openTime >= 0.0 && _openLevel == level && !_cr_mt_opens_submenu([state _rowAt:_openRow])) [self _cancelOpening];
    [_delegate tracker:self layoutChangedAtLevel:level resize:NO];

    /* The row under the pointer may be one now which can't be chosen, or the other way round, or open a submenu. Not when
       the keyboard has taken over or a button is held: what counts then is what was pressed. */
    if (!_hasPlace || _place.kind != _CRModernMenuPlaceMenu || _place.level != level || _pressedLevel >= 0 ||
        _itemViewHasPress) return;
    for (_CRModernMenuState *each in _open) {
        if (each->_focusedRow >= 0) return;
    }
    NSInteger row = [self _selectableRowAt:_place];
    if (row != state->_highlightedRow) {
        [self _hover:_place];
    } else if (row >= 0 && row != state->_openRow && _openTime < 0.0) {
        [self _openLater:row atLevel:level];
    }
}

/* Is there an open menu in which Alt shows other items? */
- (BOOL)_altShowsAlternates {
    for (_CRModernMenuState *state in _open) {
        if (state->_layout.alternateModifiers & NSEventModifierFlagOption) return YES;
    }
    return NO;
}

/* --- The program --- */

- (BOOL)openContextMenu:(NSMenu *)menu
                 layout:(_CRModernMenuLayout *)layout
                 button:(unsigned)button
             byKeyboard:(BOOL)byKeyboard
                   time:(NSTimeInterval)time {
    [self _handle:^BOOL {
        self->_now = time;
        self->_altAlone = NO;
        [self _end:_CRModernMenuEndFromOutside passPressOn:NO];
        if (layout.rows.count == 0 || ![self _begin]) return NO;
        self->_context = YES;
        self->_openButton = button;
        self->_dragged = self->_hasAnchor = NO;
        if (![self _push:layout menu:menu byKeyboard:byKeyboard]) {
            [self _end:_CRModernMenuEndNotOpened passPressOn:NO];
        }
        return YES;
    }];
    return _active && _context;
}

- (void)chooseRow:(NSInteger)row byKeyboard:(BOOL)byKeyboard {
    [self chooseRow:row atLevel:0 byKeyboard:byKeyboard];
}

- (void)chooseRow:(NSInteger)row atLevel:(NSInteger)level byKeyboard:(BOOL)byKeyboard {
    [self _handle:^BOOL {
        if (level < 0 || level >= (NSInteger)self->_open.count) return NO;
        _CRModernMenuState *state = self->_open[(NSUInteger)level];
        _CRModernMenuRow *chosen = [state _rowAt:row];
        if (byKeyboard ? !chosen.takesKeyboard : !chosen.selectable) return NO;
        [self _clearRows];
        if (byKeyboard) state->_focusedRow = row;
        else state->_highlightedRow = row;
        [state _scrollToRow:row];
        return YES;
    }];
}

- (BOOL)openBarItem:(NSInteger)item time:(NSTimeInterval)time {
    [self _handle:^BOOL {
        self->_now = time;
        self->_altAlone = NO;
        if (self->_active && self->_openBarItem == item && item >= 0) return YES;
        if (self->_context) [self _end:_CRModernMenuEndFromOutside passPressOn:NO];
        [self _clearRows];
        return [self _openBarItem:item byKeyboard:YES];
    }];
    return _active && item >= 0 && _openBarItem == item;
}

- (BOOL)openSubmenuOfRow:(NSInteger)row time:(NSTimeInterval)time {
    if (_open.count == 0) return NO;
    [self _handle:^BOOL {
        self->_now = time;
        [self _openSubmenuOfRow:row atLevel:0 byKeyboard:YES];
        return YES;
    }];
    return _open.count > 1 && _open[0]->_openRow == row;
}

- (void)endSession {
    [self _handle:^BOOL {
        self->_altDown = self->_altAlone = NO;
        [self _end:_CRModernMenuEndFromOutside passPressOn:NO];
        self->_modifiers = 0;
        return YES;
    }];
}

- (void)setBarLayout:(_CRModernMenuBarLayout *)layout {
    [self _handle:^BOOL {
        _CRModernMenuBarLayout *old = self->_barLayout;
        NSInteger (^moved)(NSInteger) = ^NSInteger(NSInteger index) {
            if (index < 0 || index >= (NSInteger)old.items.count) return -1;
            NSMenuItem *item = old.items[(NSUInteger)index].item;
            NSInteger i = 0;
            for (_CRModernMenuBarItem *candidate in layout.items) {
                if (candidate.item == item) return i;
                i++;
            }
            return -1;
        };
        NSInteger open = moved(self->_openBarItem), focused = moved(self->_focusedBarItem);
        BOOL gone = !self->_context && ((self->_openBarItem >= 0 && open < 0) || (self->_focusedBarItem >= 0 && focused < 0));
        if (gone) [self _end:_CRModernMenuEndFromOutside passPressOn:NO];
        self->_lastBarItem = moved(self->_lastBarItem);
        self->_highlightedBarItem = moved(self->_highlightedBarItem);
        self->_pressedBarItem = -1;
        if (!gone) {
            self->_openBarItem = open;
            self->_focusedBarItem = focused;
        }
        self->_barLayout = layout;
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (_CRModernMenuBarItem *item in layout.items) [titles addObject:item.title];
        NSMutableArray<NSString *> *keys = [_CRMenuAccessKeysForTitles(titles, NULL) mutableCopy];
        for (NSUInteger i = 0; i < keys.count; i++) {
            if (!layout.items[i].enabled) keys[i] = @"";
        }
        self->_barKeys = keys;
        self->_barShown.told = NO;
        return YES;
    }];
}

- (void)menuPlacedAtLevel:(NSInteger)level left:(BOOL)left height:(CGFloat)height {
    [self _handle:^BOOL {
        if (level < 0 || level >= (NSInteger)self->_open.count) return NO;
        _CRModernMenuState *state = self->_open[(NSUInteger)level];
        _CRModernMenuLayout *layout = state->_layout;
        state->_opensLeft = left;
        if (level < self->_changedLevel) self->_changedLevel = level;
        BOOL cut = height < layout.size.height;
        BOOL more = height > layout.size.height && layout.maximumScrollOffset > 0.0;
        if (height <= 0.0 || (!cut && !more)) return YES;
        state->_layout = [layout layoutWithHeight:height];
        if (state->_layout.size.height == layout.size.height) {
            state->_layout = layout; /* (it can't be lower than a row) */
            return YES;
        }
        state->_scrollOffset = [state->_layout clampedScrollOffset:state->_scrollOffset];
        [state _scrollToRow:[state _currentRow]];
        state->_shown.told = NO;
        [self->_delegate tracker:self layoutChangedAtLevel:level resize:NO];
        return YES;
    }];
}

- (void)replaceLayout:(_CRModernMenuLayout *)layout atLevel:(NSInteger)level time:(NSTimeInterval)time {
    [self _handle:^BOOL {
        if (level < 0 || level >= (NSInteger)self->_open.count) return NO;
        self->_now = time;
        [self _cancelOpening];
        [self _closeDownTo:level + 1];
        _CRModernMenuState *state = self->_open[(NSUInteger)level];
        NSSize size = state->_layout.size;
        [layout showAlternatesForModifiers:self->_modifiers];
        [state _setLayout:layout];
        state->_shown.told = NO;
        if (self->_hoverLevel == level) self->_hoverRow = -1;
        if (self->_pressedLevel == level) self->_pressedLevel = self->_pressedRow = -1;
        self->_pressedKey = CRKeyNone;
        [self->_delegate tracker:self layoutChangedAtLevel:level
                          resize:size.width != layout.size.width || size.height != layout.size.height];
        return YES;
    }];
}

/* --- The pointer --- */

/* Has the pointer really moved since the last input, or was only something opened or scrolled under it? */
- (BOOL)_movedTo:(_CRModernMenuPlace)place {
    if (!_hasPlace) return !_active;
    if (_place.hasScreenPoint && place.hasScreenPoint) return !NSEqualPoints(_place.screenPoint, place.screenPoint);
    if ([self _isInSamePart:place as:_place]) return !NSEqualPoints(_place.point, place.point);
    /* From one part to another: only a menu which opened, closed or scrolled can come between the pointer and what was
       under it. No menu covers the bar. */
    if (_place.kind == _CRModernMenuPlaceBar || place.kind == _CRModernMenuPlaceBar) return YES;
    return ![self _hasChanged:place] && ![self _hasChanged:_place];
}

/* Is it in a menu which opened, closed or scrolled since the last input of the pointer? */
- (BOOL)_hasChanged:(_CRModernMenuPlace)place {
    return place.kind == _CRModernMenuPlaceMenu && place.level >= _changedLevel;
}

/* Can the points be compared? */
- (BOOL)_isInSamePart:(_CRModernMenuPlace)place as:(_CRModernMenuPlace)other {
    if (place.kind != other.kind) return NO;
    return place.kind != _CRModernMenuPlaceMenu || (place.level == other.level && place.level < _changedLevel);
}

- (void)_pointerAt:(_CRModernMenuPlace)place force:(BOOL)force {
    BOOL moved = [self _movedTo:place];
    if (_openButton && !_dragged) {
        if (!moved || !_hasAnchor) {
            _anchor = place;
            _hasAnchor = YES;
        } else if ([self _isInSamePart:place as:_anchor]) {
            _dragged = hypot(place.point.x - _anchor.point.x, place.point.y - _anchor.point.y) > CR_MM_DRAG_DISTANCE;
        } else {
            _dragged = YES;
        }
    }
    _place = place;
    _hasPlace = YES;
    _changedLevel = NSIntegerMax;
    if ((moved || force) && !_itemViewHasPress) [self _hover:place];
}

- (BOOL)itemViewHasPress { return _itemViewHasPress; }

- (BOOL)isInItemView:(_CRModernMenuPlace)place {
    if (place.kind != _CRModernMenuPlaceMenu || place.level < 0 || place.level >= (NSInteger)_open.count) return NO;
    _CRModernMenuState *state = _open[(NSUInteger)place.level];
    return [state _rowAt:[state->_layout rowAtPoint:place.point scrollOffset:state->_scrollOffset]].hasItemView;
}

- (void)_hover:(_CRModernMenuPlace)place {
    NSInteger level = -1, index = -1;
    if (place.kind == _CRModernMenuPlaceMenu && place.level >= 0 && place.level < (NSInteger)_open.count) {
        level = place.level;
        _CRModernMenuState *state = _open[(NSUInteger)level];
        index = [state->_layout rowAtPoint:place.point scrollOffset:state->_scrollOffset];
        if (![state _rowAt:index].selectable) index = -1;
    }
    NSInteger item = -1;
    if (place.kind == _CRModernMenuPlaceBar && !_context) {
        item = [_barLayout itemAtPoint:place.point];
        if (![self _barItem:item].enabled) item = -1;
    }
    _highlightedBarItem = item;
    if (!_active) return;

    /* With a menu open the bar changes to another one at once */
    if (item >= 0 && _open.count > 0 && item != _openBarItem && [self _openBarItem:item byKeyboard:NO]) {
        if (_openButton) _dragged = YES;
        return;
    }

    NSInteger fromLevel = _hoverLevel, fromRow = _hoverRow;
    _hoverLevel = level;
    _hoverRow = index;
    if (level < 0) {
        [self _cancelOpening];
        /* (a row which was chosen when the menu opened stays so until the pointer comes to another one) */
        if (fromLevel >= 0) {
            for (_CRModernMenuState *state in _open) state->_highlightedRow = -1;
        }
        _pressedLevel = _pressedRow = -1;
        /* From a submenu the pointer may leave without closing it, from the first menu not */
        if (fromLevel == 0 && _open.count > 1 && _closeLevel < 0) [self _closeLater:1];
        return;
    }
    /* All menus up to the one with the pointer stay (in WinUI only that one and the one it belongs to) */
    if (_closeLevel >= 0 && _closeLevel <= level) [self _cancelClosing];
    _CRModernMenuState *state = _open[(NSUInteger)level];
    BOOL submenuOpen = state->_openRow >= 0;
    if (index < 0) {
        [self _cancelOpening];
        for (_CRModernMenuState *each in _open) each->_highlightedRow = -1;
        _pressedLevel = _pressedRow = -1;
        if (submenuOpen && fromLevel == level && fromRow == state->_openRow && _closeLevel < 0) [self _closeLater:level + 1];
        return;
    }
    if (fromLevel == level && state->_highlightedRow == index) return;
    [self _clearRows];
    _pressedKey = CRKeyNone;
    state->_highlightedRow = index;
    [self _cancelOpening];
    if (state->_openRow == index) {
        if (_closeLevel == level + 1) [self _cancelClosing];
        return;
    }
    if (submenuOpen) [self _closeLater:level + 1];
    [self _openLater:index atLevel:level];
}

/* The pointer is on the row: its submenu opens after a while, if it has one which does so */
- (void)_openLater:(NSInteger)index atLevel:(NSInteger)level {
    _CRModernMenuRow *row = [_open[(NSUInteger)level] _rowAt:index];
    if (!_cr_mt_opens_submenu(row) || row.opensOnRequest) return;
    _openTime = _now + _submenuDelay;
    _openLevel = level;
    _openRow = index;
}

- (BOOL)pointerMovedTo:(_CRModernMenuPlace)place time:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        [self _pointerAt:place force:NO];
        return self->_active && !self->_viewButton && ![self isInItemView:place];
    }];
}

/* What the pointer is on: a row, else -1 */
- (NSInteger)_rowAt:(_CRModernMenuPlace)place {
    if (place.kind != _CRModernMenuPlaceMenu || place.level < 0 || place.level >= (NSInteger)_open.count) return -1;
    _CRModernMenuState *state = _open[(NSUInteger)place.level];
    return [state->_layout rowAtPoint:place.point scrollOffset:state->_scrollOffset];
}

/* The same if it can be chosen, else -1 */
- (NSInteger)_selectableRowAt:(_CRModernMenuPlace)place {
    NSInteger row = [self _rowAt:place];
    return row >= 0 && [_open[(NSUInteger)place.level] _rowAt:row].selectable ? row : -1;
}

- (BOOL)buttonPressed:(unsigned)button at:(_CRModernMenuPlace)place time:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        self->_altAlone = NO;
        self->_showsKeys = NO;
        self->_pressedKey = CRKeyNone;
        self->_openButton = self->_menuButton = 0;
        self->_itemViewHasPress = NO;
        NSInteger openBefore = self->_openBarItem;
        [self _pointerAt:place force:YES];
        if (place.kind == _CRModernMenuPlaceBar && !self->_context) {
            NSInteger index = [self->_barLayout itemAtPoint:place.point];
            if (index >= 0) return [self _barItem:index pressedWith:button at:place openBefore:openBefore];
        }
        if (!self->_active) return NO;
        if (place.kind == _CRModernMenuPlaceMenu) {
            return [self _menuPressedWith:button at:place];
        }
        /* The press which closes a menu is used up, but the secondary button goes on to the window, as in AppKit. The
           mode of the bar without a menu takes no press away. */
        BOOL inWindow = place.kind != _CRModernMenuPlaceOutside;
        BOOL passOn = inWindow && (self->_open.count == 0 || button == CRButtonSecondary);
        [self _end:_CRModernMenuEndPressOutside passPressOn:passOn];
        return YES;
    }];
}

- (BOOL)_barItem:(NSInteger)index
     pressedWith:(unsigned)button
              at:(_CRModernMenuPlace)place
      openBefore:(NSInteger)openBefore {
    _CRModernMenuBarItem *item = [self _barItem:index];
    if (!item.enabled) return YES;
    if (openBefore == index && _openBarItem == index) {
        [self _end:_CRModernMenuEndPressOnBar passPressOn:NO];
        return YES;
    }
    /* (it is open already if the pointer came onto it with this press) */
    if (_cr_mt_bar_item_has_menu(item) && _openBarItem != index && ![self _openBarItem:index byKeyboard:NO]) return YES;
    _pressedBarItem = index;
    _pressedButton = button;
    if (_openBarItem == index) {
        _openButton = button;
        _dragged = NO;
        _anchor = place;
        _hasAnchor = YES;
    }
    return YES;
}

- (BOOL)_menuPressedWith:(unsigned)button at:(_CRModernMenuPlace)place {
    if (place.level < 0 || place.level >= (NSInteger)_open.count) return YES;
    _CRModernMenuState *state = _open[(NSUInteger)place.level];
    NSInteger row = [state->_layout rowAtPoint:place.point scrollOffset:state->_scrollOffset];
    if (row >= 0 && row == state->_viewRow) {
        [self _clearRows];
        _viewButton = button;
        return NO;
    }
    if ([state _rowAt:row].hasItemView) {
        _pressedLevel = _pressedRow = -1;
        _viewButton = button;
        _itemViewHasPress = YES;
        return NO;
    }
    _menuButton = button;
    if (row < 0) return YES;
    _pressedLevel = place.level; /* (a disabled one too: what shows there at the release is not performed) */
    _pressedRow = row;
    _pressedShown = [state _rowAt:row];
    _pressedButton = button;
    return YES;
}

- (void)buttonPressedInOtherMenu:(unsigned)button {
    _openButton = 0;
    _menuButton = button;
}

- (BOOL)buttonReleasedInOtherMenu:(unsigned)button {
    BOOL performs = _viewButton != button && [self _releaseCounts:button];
    if (_viewButton == button) {
        _viewButton = 0;
        _itemViewHasPress = NO;
    }
    if (_openButton == button) _openButton = 0;
    if (_menuButton == button) _menuButton = 0;
    _pressedLevel = _pressedRow = -1;
    return performs;
}

/* Does the release of this button choose what is under the pointer? It went down in the menus, or it opened them and the
   pointer has moved since. */
- (BOOL)_releaseCounts:(unsigned)button {
    if (!_active || button == 0) return NO;
    return (_menuButton == button && _cr_mt_performs(button)) || (_openButton == button && _dragged);
}

/* Is there neither a menu nor an item of the bar? (The shadow of a menu is none.) */
- (BOOL)_isOutside:(_CRModernMenuPlace)place {
    switch (place.kind) {
        case _CRModernMenuPlaceBar:
            return _context || [_barLayout itemAtPoint:place.point] < 0;
        case _CRModernMenuPlaceMenu: {
            if (place.level < 0 || place.level >= (NSInteger)_open.count) return NO;
            NSSize size = _open[(NSUInteger)place.level]->_layout.size;
            return !NSPointInRect(place.point, NSMakeRect(0.0, 0.0, size.width, size.height));
        }
        default: return YES;
    }
}

/* Is it away from where the button went down which opened the menu? Points which can't be compared are. */
- (BOOL)_isAwayFromAnchor:(_CRModernMenuPlace)place {
    NSPoint from = _anchor.point, to = place.point;
    if (_anchor.hasScreenPoint && place.hasScreenPoint) {
        from = _anchor.screenPoint;
        to = place.screenPoint;
    } else if (_anchor.hasWindowPoint && place.hasWindowPoint) {
        from = _anchor.windowPoint;
        to = place.windowPoint;
    } else if (![self _isInSamePart:place as:_anchor]) {
        return YES;
    }
    return hypot(to.x - from.x, to.y - from.y) > CR_MM_CLOSE_DISTANCE;
}

- (BOOL)buttonReleased:(unsigned)button at:(_CRModernMenuPlace)place time:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        if (self->_viewButton == button) {
            BOOL ofItem = self->_itemViewHasPress;
            self->_itemViewHasPress = NO;
            [self _pointerAt:place force:ofItem]; /* (what it was moved over meanwhile didn't count) */
            self->_viewButton = 0;
            return NO;
        }
        BOOL opened = self->_openButton == button;
        [self _pointerAt:place force:NO];
        BOOL counts = [self _releaseCounts:button];
        if (opened) self->_openButton = 0;
        if (self->_menuButton == button) self->_menuButton = 0;
        if (self->_pressedBarItem >= 0 && self->_pressedButton == button) {
            NSInteger item = self->_pressedBarItem;
            BOOL still = self.barPressed;
            self->_pressedBarItem = -1;
            if (still && item != self->_openBarItem) {
                [self _performBarItem:item];
                return YES;
            }
        }
        if (!self->_active) return NO;
        NSInteger row = [self _rowAt:place];
        BOOL pressedHere = row >= 0 && self->_pressedLevel == place.level && self->_pressedRow == row &&
                           self->_pressedButton == button;
        self->_pressedLevel = self->_pressedRow = -1;
        if (opened && !self->_dragged) return YES;
        if ([self _isOutside:place]) {
            /* As in AppKit, that is the end. (A hand which shakes doesn't close what it has just opened.) */
            if (counts && (!opened || [self _isAwayFromAnchor:place])) [self _end:_CRModernMenuEndPressOutside passPressOn:NO];
            return YES;
        }
        if ([self isInItemView:place]) return NO; /* (the view closes the menu if it wants to) */
        if (row < 0) return YES;
        /* (a modifier key may have gone up or down since the press) */
        _CRModernMenuRow *shown = pressedHere ? self->_pressedShown : [self->_open[(NSUInteger)place.level] _rowAt:row];
        if (!shown.selectable) return YES;
        /* Any button opens a submenu. Where in the menus it went down does not matter, as in AppKit and in the menus of
           Windows (in WinUI a click has to begin and end on the row). */
        if (_cr_mt_opens_submenu(shown)) {
            [self _openSubmenuOfRow:row atLevel:place.level byKeyboard:NO];
        } else if (counts) {
            [self _performRow:shown];
        }
        return YES;
    }];
}

- (BOOL)wheelTurnedBy:(CGFloat)notches at:(_CRModernMenuPlace)place time:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        self->_altAlone = NO;
        if (!self->_active) return NO;
        self->_showsKeys = NO;
        [self _pointerAt:place force:NO];
        if (place.kind != _CRModernMenuPlaceMenu || place.level < 0 || place.level >= (NSInteger)self->_open.count) return YES;
        _CRModernMenuState *state = self->_open[(NSUInteger)place.level];
        CGFloat offset = [state->_layout scrollOffset:state->_scrollOffset byNotches:notches];
        if (offset == state->_scrollOffset) {
            return state->_layout.maximumScrollOffset > 0.0 || ![self isInItemView:place];
        }
        /* The wheel is the pointer's: the row which is under it now gets the highlight */
        state->_scrollOffset = offset;
        [self _hover:place];
        return YES;
    }];
}

/* --- The keyboard --- */

/* The menu which the keys are for: the inner one which has a chosen row; a row whose submenu is open doesn't count, the
   keys are for the submenu then */
- (NSInteger)_keyLevel {
    for (NSInteger level = (NSInteger)_open.count - 1; level >= 0; level--) {
        NSInteger row = [_open[(NSUInteger)level] _currentRow];
        if (row >= 0 && row != _open[(NSUInteger)level]->_openRow) return level;
    }
    return (NSInteger)_open.count - 1;
}

/* Alt alone or F10 without a session: the focus goes to the bar */
- (BOOL)_enterBar {
    if (!_barLayout) return NO;
    NSInteger item = _lastBarItem;
    if (![self _barItem:item].enabled) item = [_barLayout itemAfter:-1 right:YES];
    if (item < 0 || ![self _begin]) return NO;
    [self _focusBarItem:item];
    _showsKeys = YES;
    return YES;
}

- (BOOL)enterBarAtTime:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        return self->_active || [self _enterBar];
    }];
}

- (BOOL)keyPressed:(CRKey)key flags:(NSEventModifierFlags)flags isRepeat:(BOOL)isRepeat time:(NSTimeInterval)time {
    _CRKeyLetters none = { 0, { 0 } };
    return [self keyPressed:key otherLetters:none flags:flags isRepeat:isRepeat time:time];
}

- (BOOL)keyPressed:(CRKey)key
      otherLetters:(_CRKeyLetters)otherLetters
             flags:(NSEventModifierFlags)flags
          isRepeat:(BOOL)isRepeat
              time:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        self->_otherLetters = otherLetters;
        NSEventModifierFlags held = flags & kModifiers;
        [self _setModifiers:held | (_CRKeyModifierFlag(key) & kModifiers)];
        if (key == CRKeyOption) {
            if (!self->_altDown) {
                self->_altDown = YES;
                self->_altAlone = !(held & ~NSEventModifierFlagOption) && !self->_openButton;
            }
            return self->_active;
        }
        self->_altAlone = NO;
        if (_CRKeyModifierFlag(key)) return self->_active;
        if (self->_pressedKey != key) self->_pressedKey = CRKeyNone;
        if (CRKeyUnicode(key) <= ' ' || (held & ~(NSEventModifierFlags)NSEventModifierFlagShift)) [self _forgetTyped];
        if (!self->_active) return [self _keyWithoutSession:key flags:held isRepeat:isRepeat];
        if (key == CRKeyF1 + 9 && !held) {
            if (!isRepeat) [self _end:_CRModernMenuEndMenuKey passPressOn:NO];
            return YES;
        }
        switch (key) {
            case CRKeyUp: case CRKeyDown: case CRKeyLeft: case CRKeyRight: case CRKeyTab: case CRKeyBackTab:
            case CRKeyReturn: case CRKeyKeypadEnter: case ' ':
                self->_showsKeys = NO;
                break;
            default: break;
        }
        return self->_open.count > 0 ? [self _menuKey:key flags:held isRepeat:isRepeat]
                                     : [self _barKey:key flags:held isRepeat:isRepeat];
    }];
}

- (BOOL)keyReleased:(CRKey)key flags:(NSEventModifierFlags)flags time:(NSTimeInterval)time {
    return [self _handle:^BOOL {
        self->_now = time;
        /* (the release of another key tells nothing new) */
        NSEventModifierFlags flag = _CRKeyModifierFlag(key) & kModifiers;
        if (flag) [self _setModifiers:flags & kModifiers & ~flag];
        if (key == CRKeyOption) {
            BOOL alone = self->_altDown && self->_altAlone;
            self->_altDown = self->_altAlone = NO;
            if (!alone || [self _altShowsAlternates]) return self->_active;
            if (!self->_active) return [self _enterBar];
            [self _end:_CRModernMenuEndMenuKey passPressOn:NO];
            return YES;
        }
        if (!self->_active) return NO;
        /* Enter and Space perform when they are released: a key which is still held would go on in the window */
        BOOL performs = key == self->_pressedKey && key != CRKeyNone;
        if (performs) self->_pressedKey = CRKeyNone;
        if (performs && self->_open.count == 0) {
            [self _performBarItem:self->_focusedBarItem];
        } else if (performs) {
            [self _performRow:self->_pressedKeyShown];
        }
        return YES;
    }];
}

/* The item of the bar with this letter, else with one of the other letters of the key, which `letter` is then; -1 for none */
- (NSInteger)_barItemOfLetter:(uint32_t *)letter {
    NSInteger item = _CRMenuAccessKeyIndex(_barKeys, *letter);
    for (NSUInteger i = 0; item < 0 && i < _otherLetters.count; i++) {
        item = _CRMenuAccessKeyIndex(_barKeys, _otherLetters.letters[i]);
        if (item >= 0) *letter = _otherLetters.letters[i];
    }
    return item;
}

- (BOOL)_keyWithoutSession:(CRKey)key flags:(NSEventModifierFlags)held isRepeat:(BOOL)isRepeat {
    if (!_barLayout || isRepeat) return NO;
    if (key == CRKeyF1 + 9 && !held) {
        if ([_barLayout itemAfter:-1 right:YES] < 0) return NO;
        return [_delegate tracker:self performKeyEquivalent:key flags:held] || [self _enterBar];
    }
    if (held != NSEventModifierFlagOption) return NO;
    uint32_t letter = CRKeyUnicode(key);
    NSInteger item = [self _barItemOfLetter:&letter];
    if (item < 0) return NO;
    if ([_delegate tracker:self performKeyEquivalent:key flags:held]) return YES;
    if (letter != CRKeyUnicode(key) && [_delegate tracker:self performKeyEquivalent:letter flags:held]) return YES;
    /* (the program may have changed the bar meanwhile: that waits, so the item is the same) */
    return [self _useBarItem:item];
}

/* A letter */
- (BOOL)_useBarItem:(NSInteger)index {
    if (!_cr_mt_bar_item_has_menu([self _barItem:index])) {
        [self _performBarItem:index];
        return YES;
    }
    if (![self _begin]) return NO;
    _showsKeys = YES;
    [self _clearRows];
    if (![self _openBarItem:index byKeyboard:YES]) [self _focusBarItem:index];
    return YES;
}

/* An item without a menu which could open: it has the focus, and nothing is open */
- (void)_focusBarItem:(NSInteger)index {
    [self _closeDownTo:0];
    [self _cancelOpening];
    _highlightedBarItem = -1;
    _focusedBarItem = _lastBarItem = index;
}

- (BOOL)_barKey:(CRKey)key flags:(NSEventModifierFlags)held isRepeat:(BOOL)isRepeat {
    uint32_t character = CRKeyUnicode(key);
    BOOL alt = held == NSEventModifierFlagOption;
    if ((held & ~(NSEventModifierFlags)NSEventModifierFlagShift) && !(alt && character > ' ')) {
        /* (the system's: Alt+F4, Alt+Space) */
        BOOL used = !isRepeat && !(alt && (key == ' ' || key == CRKeyF1 + 3)) && [self _performShortcut:key flags:held];
        return used || !alt;
    }
    switch (key) {
        case CRKeyLeft:
        case CRKeyRight: {
            NSInteger item = [_barLayout itemAfter:_focusedBarItem right:(key == CRKeyRight) != _barLayout.rightToLeft];
            if (item >= 0) [self _focusBarItem:item];
            return YES;
        }
        case CRKeyDown:
        case CRKeyReturn:
        case CRKeyKeypadEnter:
        case ' ':
            if (key != CRKeyDown && isRepeat) return YES;
            if (![self _openBarItem:_focusedBarItem byKeyboard:YES] && key != CRKeyDown &&
                !_cr_mt_bar_item_has_menu([self _barItem:_focusedBarItem])) {
                _pressedKey = key;
            }
            return YES;
        case CRKeyEscape:
            [self _end:_CRModernMenuEndEscape passPressOn:NO];
            return YES;
        case CRKeyTab:
        case CRKeyBackTab:
            return YES;
        default: break;
    }
    if (character <= ' ') {
        /* a shortcut without Control or Alt: F5, Delete */
        if (!isRepeat) [self _performShortcut:key flags:held];
        return YES;
    }
    if (!_showsKeys && !alt) {
        if (isRepeat) return YES;
        [self _addTyped:character];
        NSArray<_CRModernMenuBarItem *> *items = _barLayout.items;
        NSInteger typed = [self _typedAmong:items.count title:^NSString *(NSUInteger i) {
            return items[i].enabled ? items[i].title : nil;
        }];
        if (typed >= 0) [self _focusBarItem:typed];
        return YES;
    }
    NSInteger item = [self _barItemOfLetter:&character];
    if (item >= 0) [self _useBarItem:item];
    else if (alt && !isRepeat) [self _performShortcut:key flags:held];
    return YES;
}

/* The next menu of the bar (in the order of its items), or the one before; without a bar nothing */
- (void)_goAlongBar:(BOOL)forwards {
    if (_context || !_barLayout) return;
    NSInteger item = [_barLayout itemAfter:_openBarItem right:forwards];
    if (item < 0 || item == _openBarItem) return;
    if (![self _openBarItem:item byKeyboard:YES]) [self _focusBarItem:item];
}

- (BOOL)_menuKey:(CRKey)key flags:(NSEventModifierFlags)held isRepeat:(BOOL)isRepeat {
    uint32_t character = CRKeyUnicode(key);
    NSInteger level = [self _keyLevel];
    _CRModernMenuState *state = _open[(NSUInteger)level];
    NSInteger viewLevel = (NSInteger)_open.count - 1;
    while (viewLevel >= 0 && _open[(NSUInteger)viewLevel]->_viewRow < 0) viewLevel--;

    if (held & (NSEventModifierFlagControl | NSEventModifierFlagCommand)) {
        if (!isRepeat && !(viewLevel >= 0 && [self _isKeyOfText:key flags:held]) &&
            [self _performShortcut:key flags:held]) {
            return YES;
        }
        return viewLevel < 0;
    }
    BOOL alt = (held & NSEventModifierFlagOption) != 0;
    if (alt && character <= ' ' && !(_cr_mt_is_menu_key(key) && [self _altShowsAlternates])) {
        /* the system's: Alt+F4, Alt+Space */
        if (isRepeat || key == ' ' || key == CRKeyF1 + 3) return NO;
        return [self _performShortcut:key flags:held];
    }
    if (!alt && viewLevel >= 0 &&
        (character >= ' ' || key == CRKeyBackspace || key == CRKeyDelete || key == CRKeyInsert)) {
        /* What is typed is for the field, wherever the highlight is */
        [self _cancelOpening];
        [self _closeDownTo:viewLevel + 1];
        [self _clearRows];
        return NO;
    }

    NSInteger current = [state _currentRow];
    BOOL inView = state->_viewRow >= 0 && current < 0;
    if (inView && (key == CRKeyHome || key == CRKeyEnd || ((key == CRKeyLeft || key == CRKeyRight) && _viewHasText))) {
        return NO;
    }
    if ((key & CRKeyNamed) || key == ' ') {
        /* The keyboard goes on from what the pointer has reached: nothing opens later, and what was about to close does so
           at once (Esc closes just that). In WinUI both timers run on. */
        [self _cancelOpening];
        if (key != CRKeyEscape && _closeLevel >= 0) {
            [self _closeDownTo:_closeLevel];
            level = [self _keyLevel];
            state = _open[(NSUInteger)level];
            current = [state _currentRow];
            inView = state->_viewRow >= 0 && current < 0;
        }
        [self _cancelClosing];
    }

    switch (key) {
        case CRKeyUp:
        case CRKeyDown: {
            NSInteger row = [state _stopAfter:current down:key == CRKeyDown];
            if (row < 0) return YES;
            [self _closeDownTo:level + 1];
            [self _clearRows];
            if (row != state->_viewRow) state->_focusedRow = row;
            [state _scrollToRow:row];
            return YES;
        }
        case CRKeyLeft:
        case CRKeyRight: {
            /* Into a submenu, or back; in a menu from right to left the other way round. Along the bar by its own direction. */
            BOOL alongBar = (key == CRKeyRight) != _barLayout.rightToLeft;
            if ((key == CRKeyRight) == state->_layout.rightToLeft) {
                if (level > 0) [self _closeBackToRowAtLevel:level];
                else [self _goAlongBar:alongBar];
                return YES;
            }
            _CRModernMenuRow *row = [state _rowAt:current];
            if (row && _cr_mt_opens_submenu(row)) {
                [self _openSubmenuOfRow:current atLevel:level byKeyboard:YES];
            } else if (level > 0 && current < 0 && [state _stopAfter:-1 down:YES] >= 0 && !inView) {
                [self _chooseFirstRowAtLevel:level]; /* the pointer has opened it */
            } else {
                [self _goAlongBar:alongBar];
            }
            return YES;
        }
        case CRKeyReturn:
        case CRKeyKeypadEnter:
        case ' ':
            if (current < 0 || isRepeat) return YES;
            if (_cr_mt_opens_submenu([state _rowAt:current])) {
                [self _openSubmenuOfRow:current atLevel:level byKeyboard:YES];
            } else {
                _pressedKey = key;
                _pressedKeyShown = [state _rowAt:current];
            }
            return YES;
        case CRKeyEscape:
            [self _escape];
            return YES;
        case CRKeyHome:
        case CRKeyEnd:
        case CRKeyPageUp:
        case CRKeyPageDown:
            [self _focusRow:[self _rowForPageKey:key atLevel:level] atLevel:level];
            return YES;
        case CRKeyTab:
        case CRKeyBackTab:
            /* As in AppKit, in a submenu too; not where a text can be typed */
            if (viewLevel < 0) [self _goAlongBar:key == CRKeyTab && !(held & NSEventModifierFlagShift)];
            return YES;
        default: break;
    }
    if (isRepeat) return YES;
    if (character <= ' ') {
        /* a shortcut without Control or Alt: F5, Delete */
        if (viewLevel < 0) [self _performShortcut:key flags:held];
        return YES;
    }
    if (!alt && !_showsKeys) {
        [self _addTyped:character];
        NSArray<_CRModernMenuRow *> *rows = state->_layout.rows;
        NSInteger typed = [self _typedAmong:rows.count title:^NSString *(NSUInteger i) {
            return rows[i].takesKeyboard ? rows[i].title : nil;
        }];
        if (typed < 0) return YES;
        [self _cancelOpening];
        [self _focusRow:typed atLevel:level];
        return YES;
    }
    NSInteger row = -1;
    /* the typed letter, on the bar and in the menu, before the others of the key */
    for (NSUInteger i = 0; row < 0 && i <= _otherLetters.count; i++) {
        uint32_t letter = i == 0 ? character : _otherLetters.letters[i - 1];
        NSInteger item = alt && !_context ? _CRMenuAccessKeyIndex(_barKeys, letter) : -1;
        if (item >= 0) {
            if (item != _openBarItem) [self _useBarItem:item];
            return YES;
        }
        /* Only while the keys are shown: they are not chosen by the program, so nobody can know them */
        if (_showsKeys) row = _CRMenuAccessKeyIndex(state->_keys, letter);
    }
    if (row < 0) {
        if (alt) [self _performShortcut:key flags:held];
        return YES;
    }
    if (_cr_mt_opens_submenu([state _rowAt:row])) [self _openSubmenuOfRow:row atLevel:level byKeyboard:YES];
    else [self _performRow:[state _rowAt:row]];
    return YES;
}

- (void)_escape {
    NSInteger last = (NSInteger)_open.count - 1;
    NSInteger view = _open[(NSUInteger)last]->_viewRow;
    if (view >= 0 && _viewHasText) {
        _viewHasText = NO;
        [self _clearRows];
        [_delegate tracker:self clearViewOfRow:view atLevel:last];
        return;
    }
    if (last > 0) {
        [self _closeBackToRowAtLevel:last];
    } else if (_context) {
        [self _end:_CRModernMenuEndEscape passPressOn:NO];
    } else {
        [self _focusBarItem:_openBarItem];
    }
}

/* The row for Home and Page Up, or End and Page Down: the first or the last one, as in AppKit (in WinUI these keys only
   scroll). In a list of values the Page keys go only so far that the row chosen before is still visible. */
- (NSInteger)_rowForPageKey:(CRKey)key atLevel:(NSInteger)level {
    _CRModernMenuState *state = _open[(NSUInteger)level];
    _CRModernMenuLayout *layout = state->_layout;
    BOOL down = key == CRKeyPageDown;
    NSInteger from = [state _currentRow], found = -1;
    if (!_isList || !_context || level > 0 || key == CRKeyHome || key == CRKeyEnd) {
        return [layout rowAfter:-1 down:key == CRKeyHome || key == CRKeyPageUp];
    }
    if (from < 0) return [layout rowAfter:-1 down:YES];
    NSRect start = layout.rows[(NSUInteger)from].frame;
    for (NSInteger i = from + (down ? 1 : -1); i >= 0 && i < (NSInteger)layout.rows.count; i += down ? 1 : -1) {
        if (!layout.rows[(NSUInteger)i].takesKeyboard) continue;
        CGFloat height = NSUnionRect(start, layout.rows[(NSUInteger)i].frame).size.height;
        if (found >= 0 && height > layout.visibleRowsRect.size.height) break;
        found = i;
    }
    return found;
}

/* The keyboard chooses a row, and nothing opens */
- (void)_focusRow:(NSInteger)row atLevel:(NSInteger)level {
    if (row < 0) return;
    _CRModernMenuState *state = _open[(NSUInteger)level];
    [self _closeDownTo:level + 1];
    [self _clearRows];
    state->_focusedRow = row;
    [state _scrollToRow:row];
}

/* --- What is typed without Alt while no access keys are shown: as in the menus of macOS (WinUI does nothing with it) --- */

- (void)_forgetTyped {
    _typed = nil;
}

/* The words which the keys may have typed: the first of the typed letters, each other one of the other letters of the keys */
- (void)_addTyped:(uint32_t)character {
    if (_now - _typedTime > CR_MM_TYPE_PAUSE) _typed = nil;
    _typedTime = _now;
    NSString *before = _typed.firstObject ?: @"";
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSUInteger count = MAX(_typed.count, _otherLetters.count + 1);
    for (NSUInteger i = 0; i < count; i++) {
        uint32_t c = i > 0 && i <= _otherLetters.count ? _otherLetters.letters[i - 1] : character;
        unichar units[2] = { (unichar)c, 0 };
        if (c > 0xffff) {
            units[0] = (unichar)(0xD800 + ((c - 0x10000) >> 10));
            units[1] = (unichar)(0xDC00 + ((c - 0x10000) & 0x3FF));
        }
        NSString *letter = [NSString stringWithCharacters:units length:c > 0xffff ? 2 : 1];
        [words addObject:[i < _typed.count ? _typed[i] : before stringByAppendingString:letter]];
    }
    _typed = words;
}

/* The first of the titles which begins with what was typed, -1 for none. title: nil for one which can't be chosen. */
- (NSInteger)_typedAmong:(NSUInteger)count title:(NSString *(^)(NSUInteger index))title {
    for (NSString *word in _typed) {
        for (NSUInteger i = 0; i < count; i++) {
            NSString *each = title(i);
            if (each && _CRMenuTitleBeginsWith(each, word)) return (NSInteger)i;
        }
    }
    return -1;
}

/* --- The shortcuts of the program while a menu is open --- */

/* Those which a text field does itself */
- (BOOL)_isKeyOfText:(CRKey)key flags:(NSEventModifierFlags)held {
    if ((held & ~(NSEventModifierFlags)NSEventModifierFlagShift) != NSEventModifierFlagControl) return NO;
    uint32_t letter = CRKeyUnicode(key);
    if (letter >= 0x80 && _otherLetters.count > 0) letter = _otherLetters.letters[0]; /* the Latin one of its place */
    switch (letter | 0x20) {
        case 'a': case 'c': case 'v': case 'x': case 'y': case 'z': return YES;
        default: return NO;
    }
}

/* NO: no item has it, or it is not available */
- (BOOL)_performShortcut:(CRKey)key flags:(NSEventModifierFlags)held {
    NSMenuItem *item = [_delegate tracker:self itemOfKeyEquivalent:key flags:held];
    if (!item) return NO;
    [self _end:_CRModernMenuEndPerformed passPressOn:NO];
    _performs = YES;
    _performItem = item;
    return YES;
}

- (BOOL)keyEvent:(NSEvent *)event time:(NSTimeInterval)time {
    NSEventModifierFlags flags = event.modifierFlags;
    if (event.type == NSEventTypeFlagsChanged) {
        CRKey key;
        NSEventModifierFlags flag;
        switch (event.keyCode) { /* the virtual key codes of macOS, left and right */
            case 58: case 61: key = CRKeyOption; flag = NSEventModifierFlagOption; break;
            case 56: case 60: key = CRKeyShift; flag = NSEventModifierFlagShift; break;
            case 59: case 62: key = CRKeyControl; flag = NSEventModifierFlagControl; break;
            case 54: case 55: key = CRKeyCommand; flag = NSEventModifierFlagCommand; break;
            default: return _active;
        }
        if (flags & flag) return [self keyPressed:key flags:flags isRepeat:NO time:time];
        return [self keyReleased:key flags:flags time:time];
    }
    if (event.type != NSEventTypeKeyDown && event.type != NSEventTypeKeyUp) return NO;
    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length == 0) return _active;
    unichar unit = [characters characterAtIndex:0];
    CRKey key = unit;
    switch (unit) {
        case '\r': key = CRKeyReturn; break;
        case 0x03: key = CRKeyKeypadEnter; break;
        case 0x1b: key = CRKeyEscape; break;
        case '\t': key = CRKeyTab; break;
        case 0x19: key = CRKeyBackTab; break;
        case 0x08: case 0x7f: key = CRKeyBackspace; break;
        case NSUpArrowFunctionKey: key = CRKeyUp; break;
        case NSDownArrowFunctionKey: key = CRKeyDown; break;
        case NSLeftArrowFunctionKey: key = CRKeyLeft; break;
        case NSRightArrowFunctionKey: key = CRKeyRight; break;
        case NSDeleteFunctionKey: key = CRKeyDelete; break;
        case NSHomeFunctionKey: key = CRKeyHome; break;
        case NSEndFunctionKey: key = CRKeyEnd; break;
        case NSPageUpFunctionKey: key = CRKeyPageUp; break;
        case NSPageDownFunctionKey: key = CRKeyPageDown; break;
        default:
            if (unit >= NSF1FunctionKey && unit <= NSF35FunctionKey) {
                key = CRKeyF1 + (CRKey)(unit - NSF1FunctionKey);
            } else if (unit >= 0xF700 && unit < 0xF900) {
                key = CRKeyInsert; /* the function keys which a menu has no use for */
            } else if (unit >= 0xD800 && unit < 0xDC00 && characters.length > 1) {
                key = 0x10000 + (((CRKey)unit - 0xD800) << 10) + (CRKey)([characters characterAtIndex:1] - 0xDC00);
            }
            break;
    }
    if (event.type == NSEventTypeKeyUp) return [self keyReleased:key flags:flags time:time];
    return [self keyPressed:key
               otherLetters:_CROtherLettersOfKeyEvent(event)
                      flags:flags
                   isRepeat:event.isARepeat
                       time:time];
}
@end
