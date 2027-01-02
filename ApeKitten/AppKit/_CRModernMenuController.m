/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRModernMenuController.h"
#import "_CRAnimation.h"
#import "_CREvents.h"
#import "_CRMenuBarVisibility.h"
#import "_CRMenus.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuContrast.h"
#import "_CRModernMenuMetrics.h"
#import "_CRWindow.h"
#import <AppKit/CRModernMenu.h>
#import <QuartzCore/QuartzCore.h>

NSTimeInterval (*_CRModernMenuClock)(void) = NULL;

static NSTimeInterval _cr_mc_now(void) {
    return _CRModernMenuClock ? _CRModernMenuClock() : CACurrentMediaTime();
}

/* An action may close the window, which lets go of its controller, while a method of that runs */
#define CR_MC_KEEP_SELF __attribute__((objc_precise_lifetime, unused)) _CRModernMenuController *kept = self

static unsigned _cr_mc_button(NSEvent *event) {
    switch (event.buttonNumber) {
        case 0: return CRButtonPrimary;
        case 1: return CRButtonSecondary;
        case 2: return CRButtonMiddle;
        default: return (unsigned)event.buttonNumber + 5; /* (see _CRButtonNumber) */
    }
}

/* --- The bar in its window --- */

@interface _CRModernMenuController (Bar)
- (void)_barGotEvent:(NSEvent *)event;
- (void)_barGotWidth:(CGFloat)width;
@end

@interface _CRModernMenuWindowBar : _CRModernMenuBarView
@property (nonatomic, weak) _CRModernMenuController *controller;
@end

@implementation _CRModernMenuWindowBar {
    NSTrackingArea *_area;
}

- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric, CR_MM_BAR_HEIGHT); }

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [_controller _barGotWidth:size.width];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_area) return;
    _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                         options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved |
                                                 NSTrackingActiveAlways | NSTrackingInVisibleRect
                                           owner:self
                                        userInfo:nil];
    [self addTrackingArea:_area];
}

- (void)mouseEntered:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)mouseMoved:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)mouseExited:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)mouseDown:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)mouseDragged:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)mouseUp:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)rightMouseDown:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)rightMouseDragged:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)rightMouseUp:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)otherMouseDown:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)otherMouseDragged:(NSEvent *)event { [_controller _barGotEvent:event]; }
- (void)otherMouseUp:(NSEvent *)event { [_controller _barGotEvent:event]; }
@end

/* --- The controller --- */

@implementation _CRModernMenuController {
    _CRModernMenuWindowBar *_bar;
    NSMutableArray<_CRModernMenuView *> *_views; /* of the open menus, the first one first */
    _CRModernMenuStyle _style;                   /* of the session */
    BOOL _animates;                              /* the session: its menus slide open, and fade away */
    NSTimer *_timer;
    BOOL _widthIsDue;                            /* the bar gets another layout from the event loop */
    NSTimeInterval _trackerTime;                 /* when the tracker wants to be called, negative: not */

    /* A search result under the pointer, which is to be shown at this time */
    _CRMenuSearchResult *_nextResult;
    NSTimeInterval _nextResultTime;
    BOOL _pointerMoves; /* the tracker is told of the pointer now */

    /* A menu without a bar */
    NSMenu *_contextMenu;
    NSView *_contextView;
    NSRect _contextRect;
    CRPopupSide _contextSide;
    BOOL _contextByKeyboard;
    NSMenuItem *_chosen; /* to be performed when the loop has ended */
    BOOL _chosenByKeyEquivalent; /* it is one of the main menu */
    NSEvent *_keyEvent;          /* which the tracker has just got */

    /* The pointer is on the view of an item in this menu (NSMenuItem.view), and was there last */
    __weak _CRPopupWindow *_itemViewPopup;
    NSPoint _itemViewPoint;
}

static __weak _CRModernMenuController *g_open; /* which has the session */

- (instancetype)initWithWindow:(NSWindow *)window {
    self = [super init];
    if (!self) return nil;
    _window = window;
    _views = [NSMutableArray array];
    _timerTime = _trackerTime = _nextResultTime = -1.0;
    _tracker = [[_CRModernMenuTracker alloc] initWithDelegate:self];
    _reader = [[_CRModernMenuReader alloc] initWithController:self];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_coloursChanged:)
                                                 name:@"NSSystemColorsDidChangeNotification"
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_timer invalidate];
}

- (_CRModernMenuBarView *)bar { return _bar; }
- (NSArray<_CRModernMenuView *> *)menuViews { return [_views copy]; }

- (BOOL)enterBar {
    CR_MC_KEEP_SELF;
    return [_tracker enterBarAtTime:_cr_mc_now()];
}

- (void)endSession {
    CR_MC_KEEP_SELF;
    [_tracker endSession];
}

- (void)invalidate {
    CR_MC_KEEP_SELF;
    [_tracker endSession];
    _bar.controller = nil;
    [self tracker:_tracker setTimer:-1.0];
}

/* --- Light, dark and high contrast --- */

- (BOOL)_isDark {
    NSAppearance *appearance = _bar ? _bar.effectiveAppearance : _contextView.effectiveAppearance;
    NSString *name = [appearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    return [name isEqualToString:NSAppearanceNameDarkAqua];
}

- (void)_coloursChanged:(NSNotification *)note {
    (void)note;
    CR_MC_KEEP_SELF;
    /* Such a theme comes or goes: the menus would have another size and another kind of window, so they are closed */
    if (_session && (_style == _CRModernMenuStyleContrast) != _CRModernMenuHasContrast()) [_tracker endSession];
    BOOL dark = [self _isDark];
    _bar.dark = dark;
    [_bar setNeedsDisplay:YES]; /* (also from one theme with a high contrast to another) */
    for (_CRModernMenuView *view in _views) {
        view.dark = dark;
        [view setNeedsDisplay:YES];
    }
    _search.bar.dark = dark;
    [_search.bar coloursChanged];
    _shownResult.dark = dark;
}

/* --- The bar --- */

- (void)setBarMenu:(NSMenu *)menu {
    CR_MC_KEEP_SELF;
    _barMenu = menu;
    if (!menu) {
        _tracker.barLayout = nil;
        return;
    }
    CGFloat width = _bar ? _bar.frame.size.width : 0.0;
    _CRModernMenuBarLayout *layout = [[_CRModernMenuBarLayout alloc] initWithMenu:menu width:width askDelegate:YES];
    if (!_bar) {
        _bar = [[_CRModernMenuWindowBar alloc] initWithBarLayout:layout];
        _bar.controller = self;
        _bar.dark = [self _isDark];
    }
    [self _setBarLayout:layout];
    [self _updateOpenMenus];
}

- (void)_setBarLayout:(_CRModernMenuBarLayout *)layout {
    _bar.barLayout = layout;
    _tracker.barLayout = layout;
    [self trackerBarStateChanged:_tracker];
}

- (void)_barGotWidth:(CGFloat)width {
    _CRModernMenuBarLayout *layout = _bar.barLayout;
    if (!layout || width < 1.0 || layout.size.width == width) return;
    if (!_tracker.active) {
        [self _setBarLayout:[layout layoutWithWidth:width]];
        return;
    }
    /* This is in the middle of the layout of the window, and a menu whose item doesn't fit any more is closed */
    if (_widthIsDue) return;
    _widthIsDue = YES;
    __weak _CRModernMenuController *weakSelf = self;
    _crb_app_perform_when_idle(^{
        [weakSelf _takeWidth];
    });
}

- (void)_takeWidth {
    CR_MC_KEEP_SELF;
    _widthIsDue = NO;
    [self _setBarLayout:[_bar.barLayout layoutWithWidth:_bar.frame.size.width]];
}

static BOOL _cr_mc_same_rows(NSArray<_CRModernMenuRow *> *a, NSArray<_CRModernMenuRow *> *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        _CRModernMenuRow *x = a[i], *y = b[i];
        if (x.alternateModifiers != y.alternateModifiers) return NO;
        if ((x.alternates || y.alternates) && !_cr_mc_same_rows(x.alternates ?: @[], y.alternates ?: @[])) return NO;
        if (x.kind != y.kind || x.item != y.item || x.enabled != y.enabled || x.state != y.state ||
            x.hasSubmenu != y.hasSubmenu || x.image != y.image ||
            x.view != y.view) return NO;
        if (x.title != y.title && ![x.title isEqualToString:y.title]) return NO;
        if (x.shortcut != y.shortcut && ![x.shortcut isEqualToString:y.shortcut]) return NO;
    }
    return YES;
}

/* The program has changed a menu which may be open: it shows what is in it now, as in AppKit */
- (void)_updateOpenMenus {
    for (NSUInteger level = 0; level < _tracker.menus.count; level++) {
        _CRModernMenuState *state = _tracker.menus[level];
        if (!state.menu || [self _keepsResultsOfMenu:state.menu]) continue;
        _CRModernMenuLayout *layout = [self _layoutOfMenu:state.menu atLevel:(NSInteger)level askDelegate:NO];
        if (_cr_mc_same_rows(state.layout.baseRows, layout.baseRows) && state.layout.rightToLeft == layout.rightToLeft) continue;
        if (layout.rows.count == 0) {
            [_tracker endSession];
            return;
        }
        [_tracker replaceLayout:layout atLevel:(NSInteger)level time:_cr_mc_now()]; /* (its submenus close) */
    }
    [_shownResult update];
    [self _resultChanged];
}

/* --- Input without a session --- */

/* The place of a point of the window, which is in none of the menus */
- (_CRModernMenuPlace)_placeInWindow:(NSPoint)point {
    if (_bar) {
        NSPoint inBar = [_bar convertPoint:point fromView:nil];
        if (NSPointInRect(inBar, _bar.bounds)) return _CRModernMenuPlaceMake(_CRModernMenuPlaceBar, 0, inBar);
    }
    return _CRModernMenuPlaceMake(_CRModernMenuPlaceWindow, 0, point);
}

/* The points of the event which don't depend on what the place is in */
- (void)_addPointsOf:(NSEvent *)event to:(_CRModernMenuPlace *)place {
    NSWindow *window = event.window;
    NSPoint point = event.locationInWindow;
    /* (a move without a button beside the window may only say that the pointer has left it) */
    if (window == _window && event.type != NSEventTypeMouseMoved) {
        place->hasWindowPoint = YES;
        place->windowPoint = point;
    }
    CRWindowPeer peer = [window _windowPeer];
    NSView *content = window.contentView;
    NSPoint origin;
    if (!peer || !_crb_window_screen_origin(peer, content ? [content _peer] : NULL, &origin)) return;
    place->hasScreenPoint = YES;
    place->screenPoint = NSMakePoint(origin.x + point.x, origin.y + point.y);
}

- (void)_tellTracker:(NSEvent *)event at:(_CRModernMenuPlace)place taken:(BOOL *)taken {
    NSTimeInterval now = _cr_mc_now();
    BOOL used = NO;
    _tracker.modifiers = event.modifierFlags; /* (a key which went up elsewhere is noticed with the next move) */
    switch (event.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            used = [_tracker buttonPressed:_cr_mc_button(event) at:place time:now];
            break;
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseUp:
        case NSEventTypeOtherMouseUp:
            used = [_tracker buttonReleased:_cr_mc_button(event) at:place time:now];
            break;
        case NSEventTypeScrollWheel:
            used = [_tracker wheelTurnedBy:-event.scrollingDeltaY at:place time:now];
            break;
        default:
            used = [_tracker pointerMovedTo:place time:now];
            break;
    }
    if (taken) *taken = used;
}

- (void)_barGotEvent:(NSEvent *)event {
    CR_MC_KEEP_SELF;
    if (_session) return; /* (the release of the press which opened the menu: the session gets it as well) */
    _CRModernMenuPlace place = [self _placeInWindow:event.locationInWindow];
    if (event.type == NSEventTypeMouseExited) place = _CRModernMenuPlaceMake(_CRModernMenuPlaceWindow, 0, event.locationInWindow);
    [self _addPointsOf:event to:&place];
    [self _tellTracker:event at:place taken:NULL];
}

- (void)_windowPressed:(unsigned)button at:(NSPoint)point {
    CR_MC_KEEP_SELF;
    _CRModernMenuPlace place = [self _placeInWindow:point];
    if (_session || place.kind == _CRModernMenuPlaceBar) return; /* (the bar gets it itself) */
    [_tracker buttonPressed:button at:place time:_cr_mc_now()];
}

- (BOOL)_keyEvent:(NSEvent *)event {
    CR_MC_KEEP_SELF;
    NSEvent *before = _keyEvent;
    _keyEvent = event;
    BOOL used = [_tracker keyEvent:event time:_cr_mc_now()];
    _keyEvent = before;
    return used;
}

/* --- Input of the session --- */

- (BOOL)popupSession:(_CRPopupSession *)session
          mouseEvent:(NSEvent *)event
             atPlace:(CRPopupPlace)where
               popup:(_CRPopupWindow *)popup {
    CR_MC_KEEP_SELF;
    if (session != _session) return YES;
    NSPoint point = event.locationInWindow;
    _CRModernMenuPlace place = _CRModernMenuPlaceMake(_CRModernMenuPlaceOutside, 0, point);
    if (where == CRPopupPlaceOwner) {
        place = [self _placeInWindow:point];
    } else if (where == CRPopupPlacePopup) {
        NSUInteger level = [_views indexOfObject:(_CRModernMenuView *)popup.contentView];
        if (level == NSNotFound) return YES; /* (it is closed) */
        _CRModernMenuView *view = _views[level];
        NSPoint inView = [view convertPoint:point fromView:nil];
        NSRect menu = view.menuRect;
        place = _CRModernMenuPlaceMake(_CRModernMenuPlaceMenu, (NSInteger)level,
                                       NSMakePoint(inView.x - menu.origin.x, inView.y - menu.origin.y));
    }
    [self _addPointsOf:event to:&place];
    if ([_shownResult itemViewKeepsEvent:event]) return NO;
    [_shownResult mouseLeft];
    BOOL viewHadPress = _tracker.itemViewHasPress;
    __block BOOL taken = YES;
    [self _pointerOfSearch:^{
        BOOL used = YES;
        [self _tellTracker:event at:place taken:&used];
        taken = used;
    }];
    if (!_session || viewHadPress || _tracker.itemViewHasPress) return taken;
    return [self _giveItemViewEvent:event inView:[_tracker isInItemView:place] popup:popup taken:taken];
}

/* The popup session gives the views what was not taken, but it can do that only with a press which they got, and with moves
   without a button. The rest of what the view of an item gets it has from here. */
- (BOOL)_giveItemViewEvent:(NSEvent *)event
                    inView:(BOOL)inView
                     popup:(_CRPopupWindow *)popup
                     taken:(BOOL)taken {
    NSPoint point = event.locationInWindow, last = _itemViewPoint;
    _CRPopupWindow *before = _itemViewPopup;
    _itemViewPopup = inView ? popup : nil;
    _itemViewPoint = point;
    if (before && before != _itemViewPopup) _CRWindowPointerLeft(before);
    if (!inView || taken) return taken;
    NSView *view = [popup.contentView hitTest:point]; /* (it fills the window) */
    switch (event.type) {
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeOtherMouseDragged:
            if (before != popup) last = point;
            _CRViewMouseDraggedButton(view, _cr_mc_button(event), event.modifierFlags, point, point.x - last.x, last.y - point.y);
            return YES;
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseUp:
        case NSEventTypeOtherMouseUp:
            _CRViewMouseUp(view, _cr_mc_button(event), 1, event.modifierFlags, point);
            return YES;
        default: return NO;
    }
}

/* The first responder of the menu which was opened last, if it is in the view of an item */
- (NSView *)_itemViewWithKeys {
    NSResponder *responder = _views.lastObject.window.firstResponder;
    if (![responder isKindOfClass:[NSView class]]) return nil;
    return ((NSView *)responder).enclosingMenuItem ? (NSView *)responder : nil;
}

- (BOOL)popupSession:(_CRPopupSession *)session keyEvent:(NSEvent *)event {
    CR_MC_KEEP_SELF;
    if (session != _session) return YES;
    /* (without a session the window looks for this key itself) */
    if (_CRKeyEventOpensMenuSearch(event) && [self _openSearch]) return YES;
    NSView *view = event.type == NSEventTypeFlagsChanged ? nil : [self _itemViewWithKeys];
    NSString *characters = view ? event.charactersIgnoringModifiers : nil;
    unichar key = characters.length > 0 ? [characters characterAtIndex:0] : 0;
    /* Closing the menu, its access keys, and what the system does with Alt stay as they are */
    if (!view || key == 0x1b || key == NSF10FunctionKey || (event.modifierFlags & NSEventModifierFlagOption)) {
        return [self _keyEvent:event];
    }
    if ([view isKindOfClass:[NSTextField class]] || [view isKindOfClass:[NSText class]]) {
        BOOL leaves = key == NSUpArrowFunctionKey || key == NSDownArrowFunctionKey || key == '\t' || key == 0x19;
        return leaves ? [self _keyEvent:event] : NO; /* (the session gives it to the text) */
    }
    event.window = view.window;
    if (event.type == NSEventTypeKeyUp) {
        [view keyUp:event];
        return !_session || [self _keyEvent:event];
    }
    g_cr_key_down_unhandled = NO;
    [view keyDown:event];
    BOOL unhandled = g_cr_key_down_unhandled;
    g_cr_key_down_unhandled = NO;
    return !unhandled || !_session || [self _keyEvent:event];
}

- (void)popupSession:(_CRPopupSession *)session didEnd:(CRPopupEnd)reason {
    (void)reason;
    CR_MC_KEEP_SELF;
    if (session != _session) return; /* (the tracker has ended it) */
    _session = nil;
    [self _forgetSearch];
    NSArray<_CRModernMenuView *> *views = [_views copy];
    [_views removeAllObjects];
    for (_CRModernMenuView *view in views) {
        [view stopOpening];
        [view giveViewsBack];
    }
    [_tracker endSession];
}

- (void)popupSession:(_CRPopupSession *)session didPlacePopup:(_CRPopupWindow *)popup {
    CR_MC_KEEP_SELF;
    if (session != _session) return;
    NSUInteger level = [_views indexOfObject:(_CRModernMenuView *)popup.contentView];
    if (level == NSNotFound) return;
    _CRModernMenuView *view = _views[level];
    if (![self _isSearchView:view] || ![self _searchPopupPlaced:popup level:(NSInteger)level]) {
        [_tracker menuPlacedAtLevel:(NSInteger)level left:popup.placement.left height:popup.placement.height];
    }
    if (!_animates || ![_views containsObject:view]) return;
    view.opensUpwards = popup.placement.above;
    [view openFromHeight:_CRModernMenuOpeningHeight(view.menuLayout.size.height, view.level > 0, 0.0)];
}

/* --- What the tracker says: the session --- */

- (BOOL)trackerWillBegin:(_CRModernMenuTracker *)tracker {
    (void)tracker;
    NSWindow *window = _window;
    if (!window || [window _isBlockedByModal] || window.attachedSheet) return NO;
    [self _chooseStyle];
    _session = [_CRPopupSession sessionWithOwner:window delegate:self];
    if (_session) g_open = self;
    _animates = _CRAnimationsAreWanted();
    if (_animates && _style == _CRModernMenuStyleShadow) _session.fadeDuration = CR_MM_CLOSE_MS / 1000.0;
    return _session != nil;
}

- (void)tracker:(_CRModernMenuTracker *)tracker didEnd:(_CRModernMenuEnd)reason passPressOn:(BOOL)passPressOn {
    (void)tracker; (void)reason;
    _CRPopupSession *session = _session;
    _session = nil;
    [self _forgetSearch];
    for (_CRModernMenuView *view in _views) [view stopOpening];
    [_views removeAllObjects];
    [_reader menusChanged];
    if (passPressOn) [session endAndPassEventOn];
    else [session end];
    if (_bar) _CRMenuBarWasLeft();
}

/* --- The menus --- */

/* All menus of a session have the same one, even if the compositing manager comes or goes meanwhile */
- (void)_chooseStyle {
    if (_CRModernMenuHasContrast()) _style = _CRModernMenuStyleContrast;
    else if (CRModernMenuTransparencyEnabled() && [_CRPopupSession canBeTransparentInWindow:_window])
        _style = _CRModernMenuStyleShadow;
    else _style = _CRModernMenuStylePlain;
}

/* Where the search for the target of an item begins. The menu of a status item is opened from a window which is none of
   the program's: its actions go where those of the menu bar go. */
static NSView *_cr_mc_action_view(NSView *contextView) {
    NSWindow *window = contextView.window;
    return !window || [window _crIsListed] ? contextView : nil;
}

/* The font for a menu which is, or is going to be, tracker.menus[level]: its own, else that of the menu it is in. nil, the
   default, for the menus of a bar. */
- (NSFont *)_fontOfMenu:(NSMenu *)menu atLevel:(NSInteger)level {
    if (!_contextMenu) return nil;
    NSFont *font = menu.font;
    while (!font && --level >= 0) font = _tracker.menus[(NSUInteger)level].menu.font;
    return font;
}

static BOOL _cr_mc_reads_left(NSMenu *menu) {
    return menu.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
}

- (_CRModernMenuLayout *)_layoutOfRows:(NSArray<_CRModernMenuRow *> *)rows
                                ofMenu:(NSMenu *)menu
                          minimumWidth:(CGFloat)minimumWidth
                                  font:(NSFont *)font {
    return [self _layoutOfRows:rows ofMenu:menu minimumWidth:minimumWidth maximumRows:0 font:font];
}

/* menu: gives the direction (that of the bar for what doesn't fit into it) */
- (_CRModernMenuLayout *)_layoutOfRows:(NSArray<_CRModernMenuRow *> *)rows
                                ofMenu:(NSMenu *)menu
                          minimumWidth:(CGFloat)minimumWidth
                           maximumRows:(NSInteger)maximumRows
                                  font:(NSFont *)font {
    if (!_session) [self _chooseStyle]; /* (the first menu is laid out before the session begins) */
    _CRModernMenuOptions options = { _style, minimumWidth, 0.0, 0.0 };
    NSScreen *screen = _window.screen;
    if (screen) options.maximumWidth = screen.visibleFrame.size.width;
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:options font:font];
    if (maximumRows > 0 && (NSUInteger)maximumRows < rows.count) {
        options.maximumHeight = [layout heightWithRows:maximumRows];
        layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:options font:font];
    }
    layout.rightToLeft = _cr_mc_reads_left(menu);
    return layout;
}

- (_CRModernMenuLayout *)_layoutOfMenu:(NSMenu *)menu atLevel:(NSInteger)level askDelegate:(BOOL)askDelegate {
    if (!menu) return nil;
    BOOL searches = askDelegate ? _bar && menu == _CRModernMenuSearchMenu() : menu == _search.menu;
    if (searches) return [self _layoutOfSearchMenu:menu askDelegate:askDelegate];
    /* (the delegate may set the font) */
    NSArray<_CRModernMenuRow *> *rows = [_CRModernMenuRow rowsOfMenu:menu
                                                         contextView:_cr_mc_action_view(_contextView)
                                                         askDelegate:askDelegate];
    return [self _layoutOfRows:rows ofMenu:menu minimumWidth:0.0 font:[self _fontOfMenu:menu atLevel:level]];
}

- (_CRModernMenuLayout *)tracker:(_CRModernMenuTracker *)tracker layoutOfBarItem:(NSInteger)index {
    _CRModernMenuBarLayout *bar = tracker.barLayout;
    if (index < 0 || index >= (NSInteger)bar.items.count) return nil;
    _CRModernMenuBarItem *item = bar.items[(NSUInteger)index];
    if (item.item) return [self _layoutOfMenu:item.item.submenu atLevel:0 askDelegate:YES];
    return [self _layoutOfRows:[bar overflowRows] ofMenu:_barMenu minimumWidth:0.0 font:nil];
}

- (_CRModernMenuLayout *)tracker:(_CRModernMenuTracker *)tracker layoutOfSubmenuOfRow:(NSInteger)row atLevel:(NSInteger)level {
    _CRModernMenuRow *owner = tracker.menus[(NSUInteger)level].layout.rows[(NSUInteger)row];
    _CRMenuSearchResult *result = owner.representedObject;
    if (result) [self _showResult:nil]; /* (it may be one of the menus which are shown for it) */
    return [self _layoutOfMenu:result ? _CRMenuSearchSubmenu(result) : owner.item.submenu
                       atLevel:level + 1
                   askDelegate:YES];
}

- (void)tracker:(_CRModernMenuTracker *)tracker menuWillOpen:(NSMenu *)menu {
    if (!_contextMenu) {
        _CRMenuWillOpen(menu);
        return;
    }
    NSMutableArray<NSMenu *> *chain = [NSMutableArray array];
    for (_CRModernMenuState *state in tracker.menus) {
        if (state.menu && state != tracker.menus.firstObject) [chain addObject:state.menu];
    }
    if (chain.count > 0) _CRContextSubmenusAreOpen(chain);
}

- (void)tracker:(_CRModernMenuTracker *)tracker menuDidClose:(NSMenu *)menu {
    (void)tracker;
    if (!_contextMenu) _CRMenuDidClose(menu);
    else if (menu != _contextMenu) _CRContextSubmenuClosed(menu);
}

- (BOOL)tracker:(_CRModernMenuTracker *)tracker openMenuAtLevel:(NSInteger)level {
    NSArray<_CRModernMenuState *> *menus = tracker.menus;
    if (!_session || level != (NSInteger)_views.count || level >= (NSInteger)menus.count) return NO;
    NSView *beside;
    NSRect rect;
    CRPopupSide side = CRPopupSideRight;
    BOOL readsLeft; /* the menu it opens from, or the bar */
    CGFloat aboveRows = menus[(NSUInteger)level].layout.rows.firstObject.frame.origin.y;
    if (level > 0) {
        _CRModernMenuView *owner = _views[(NSUInteger)level - 1];
        NSRect menu = owner.menuRect;
        rect = [owner openRectOfRow:menus[(NSUInteger)level - 1].openRow];
        rect.origin.y -= aboveRows; /* its first row is in line with the row which opens it */
        /* The submenu lies a little over the menu, on either side */
        rect.origin.x = menu.origin.x + CR_MM_SUBMENU_OVERLAP;
        rect.size.width = menu.size.width - 2 * CR_MM_SUBMENU_OVERLAP;
        beside = owner;
        readsLeft = owner.menuLayout.rightToLeft;
    } else if (_contextMenu) {
        beside = _contextView;
        rect = _contextRect;
        side = _contextSide;
        readsLeft = menus[0].layout.rightToLeft;
        if (side == CRPopupSideAtPoint && !_contextByKeyboard) {
            /* As on macOS: beside the pointer, with the first row beginning at its height, so it is on no row */
            rect.size.width = 1.0;
            rect.origin.y += beside.isFlipped ? -aboveRows : aboveRows;
        }
    } else {
        NSInteger index = tracker.openBarItem;
        if (index < 0 || index >= (NSInteger)_bar.barLayout.items.count) return NO;
        beside = _bar;
        rect = _bar.barLayout.items[(NSUInteger)index].frame;
        rect.origin.y = 0.0;
        rect.size.height = CR_MM_BAR_HEIGHT;
        side = CRPopupSideBelow;
        readsLeft = _bar.barLayout.rightToLeft;
    }
    if (readsLeft) side |= CRPopupSideMirrored;
    _CRModernMenuView *view = [[_CRModernMenuView alloc] initWithMenuLayout:menus[(NSUInteger)level].layout level:level];
    view.dark = [self _isDark];
    if ([self _isSearchView:view]) [self _makeRoomForResults:view];
    /* (the popup whose field has the keys is the active window for a screen reader, which says its name) */
    _session.popupTitle = [self _isSearchView:view] ? _search.menu.title : nil;
    [_views addObject:view]; /* (it may be placed, or the session may end, before the next method returns) */
    if ([_session openPopupWithContentView:view
                                    insets:view.insets
                               transparent:_style == _CRModernMenuStyleShadow
                                besideRect:rect
                                    ofView:beside
                                      side:side]) {
        return YES;
    }
    [_views removeObject:view];
    return NO;
}

- (_CRPopupWindow *)_popupAtLevel:(NSInteger)level {
    if (level < 0 || level >= (NSInteger)_views.count) return nil;
    _CRModernMenuView *view = _views[(NSUInteger)level];
    for (_CRPopupWindow *popup in _session.popups) {
        if (popup.contentView == view) return popup;
    }
    return nil;
}

- (void)tracker:(_CRModernMenuTracker *)tracker closeMenuAtLevel:(NSInteger)level {
    (void)tracker;
    _CRPopupWindow *popup = [self _popupAtLevel:level];
    _CRModernMenuView *view = nil;
    if (level >= 0 && level < (NSInteger)_views.count) {
        view = _views[(NSUInteger)level];
        if ([self _isSearchView:view]) [self _forgetSearch];
        [_views removeObjectAtIndex:(NSUInteger)level];
    }
    if (popup && popup == _itemViewPopup) {
        _itemViewPopup = nil;
        _CRWindowPointerLeft(popup);
    }
    [view stopOpening];
    if (popup) [_session closePopup:popup];
    [view giveViewsBack];
    [_reader menusChanged];
}

- (void)tracker:(_CRModernMenuTracker *)tracker stateChangedAtLevel:(NSInteger)level {
    if (level < 0 || level >= (NSInteger)_views.count || level >= (NSInteger)tracker.menus.count) return;
    _CRModernMenuState *state = tracker.menus[(NSUInteger)level];
    _CRModernMenuView *view = _views[(NSUInteger)level];
    view.highlightedRow = state.highlightedRow;
    view.focusedRow = state.focusedRow;
    view.openRow = state.openRow;
    view.pressed = state.pressed;
    view.accessKeys = state.accessKeys;
    view.scrollOffset = state.scrollOffset;
    if ([self _isSearchView:view]) [self _resultChosen:state];
    [_reader menusChanged];
}

- (void)trackerBarStateChanged:(_CRModernMenuTracker *)tracker {
    _bar.highlightedItem = tracker.highlightedBarItem;
    _bar.openItem = tracker.openBarItem;
    _bar.focusedItem = tracker.focusedBarItem;
    _bar.pressed = tracker.barPressed;
    _bar.accessKeys = tracker.barAccessKeys;
    [self _resultChanged];
    [_reader menusChanged];
}

- (void)tracker:(_CRModernMenuTracker *)tracker layoutChangedAtLevel:(NSInteger)level resize:(BOOL)resize {
    if (level < 0 || level >= (NSInteger)_views.count || level >= (NSInteger)tracker.menus.count) return;
    _CRModernMenuView *view = _views[(NSUInteger)level];
    _CRModernMenuLayout *layout = tracker.menus[(NSUInteger)level].layout;
    if (view.menuLayout == layout) [view rowsChanged]; /* alternate items show */
    view.menuLayout = layout;
    _CRPopupWindow *popup = [self _popupAtLevel:level];
    if (!resize || !popup) return;
    NSSize size = view.frame.size;
    if ([self _isSearchView:view]) {
        if (!_search.placed) return; /* (it gets its size when it is) */
        size.height = MIN(size.height, popup.placement.room + popup.insets.top + popup.insets.bottom);
    }
    if (![_session resizePopup:popup toSize:size]) {
        [_tracker menuPlacedAtLevel:level left:popup.placement.left height:popup.placement.height];
    }
}

/* --- The search field in the Help menu (_CRModernMenuSearch.h) --- */

- (void)popupSession:(_CRPopupSession *)session isComposing:(BOOL)composing {
    if (session == _session) _search.bar.composing = composing;
}

- (_CRModernMenuLayout *)_layoutOfSearch {
    NSArray<_CRModernMenuRow *> *rows = _search.rows;
    for (_CRModernMenuRow *row in rows) row.opensOnRequest = row.representedObject && _session.canShowPieces;
    CGFloat width = _search.width > 0.0 ? _search.width : CR_MM_SEARCH_WIDTH;
    _CRModernMenuLayout *layout = [self _layoutOfRows:rows ofMenu:_search.menu minimumWidth:width font:nil];
    _search.bar.rightToLeft = layout.rightToLeft;
    if (_search.width <= 0.0) {
        _search.width = layout.size.width; /* from now on */
        return layout;
    }
    CGFloat missing = _search.fixedHeight - layout.size.height;
    if (missing > 0.0) rows = [rows arrayByAddingObject:[_CRModernMenuRow spaceRowWithHeight:missing]];
    if (missing <= 0.0 && layout.size.width <= width) return layout;
    _CRModernMenuOptions options = { layout.style, width, width, 0.0 };
    BOOL readsLeft = layout.rightToLeft;
    layout = [[_CRModernMenuLayout alloc] initWithRows:rows options:options];
    layout.rightToLeft = readsLeft;
    return layout;
}

/* askDelegate: the menu opens. The other menus are brought up to date before the rows of this one are read, and before the
   field has the focus. */
- (_CRModernMenuLayout *)_layoutOfSearchMenu:(NSMenu *)menu askDelegate:(BOOL)askDelegate {
    if (askDelegate) {
        _CRModernMenuSearch *search = [[_CRModernMenuSearch alloc] initWithMenu:menu mainMenu:NSApp.mainMenu];
        search.bar.dark = [self _isDark];
        __weak _CRModernMenuController *weakSelf = self;
        search.bar.onChange = ^{ [weakSelf _searchTextChanged]; };
        _search = search;
    }
    _search.menuRows = [_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:askDelegate];
    return [self _layoutOfSearch];
}

- (void)_forgetSearch {
    [self _showResult:nil];
    _shownResult = nil;
    _search.bar.onChange = nil;
    _search = nil;
}

- (BOOL)_isSearchView:(_CRModernMenuView *)view {
    return _search && view.menuLayout.rows.firstObject.view == _search.bar;
}

- (NSInteger)_searchLevel {
    for (NSUInteger level = 0; level < _views.count; level++) {
        if ([self _isSearchView:_views[level]]) return (NSInteger)level;
    }
    return -1;
}

- (void)_searchTextChanged {
    CR_MC_KEEP_SELF;
    NSInteger level = [self _searchLevel];
    if (level < 0) return;
    [self _showResult:nil];
    if ([self _searchLevel] != level) return; /* (a delegate has closed it) */
    _tracker.viewHasText = _search.hasText;
    [_tracker replaceLayout:[self _layoutOfSearch] atLevel:level time:_cr_mc_now()];
    /* (the view of an item which came back with the menu's own rows may have taken the keys) */
    if ([self _itemViewWithKeys]) [_search.bar.window makeFirstResponder:_search.bar.field];
    [_reader menusChanged]; /* (it may have found nothing) */
}

/* The program has changed the menu while results are shown: its rows come back with the empty field */
- (BOOL)_keepsResultsOfMenu:(NSMenu *)menu {
    if (menu != _search.menu || !_search.hasText) return NO;
    _search.menuRows = [_CRModernMenuRow rowsOfMenu:menu contextView:nil askDelegate:NO];
    return YES;
}

/* The popup is opened as high as the results can need. So the system looks for a place where they have room, and on
   Wayland, where a popup which is shown gets no more room, it can grow to that height. When the place is known, and before
   anything is drawn, it gets the height it needs. */
- (void)_makeRoomForResults:(_CRModernMenuView *)view {
    NSSize size = view.frame.size;
    NSEdgeInsets insets = view.insets;
    size.height = MAX(size.height, [_CRModernMenuSearch greatestHeight] + insets.top + insets.bottom);
    [view setFrameSize:size];
}

/* YES: the tracker has been told the place */
- (BOOL)_searchPopupPlaced:(_CRPopupWindow *)popup level:(NSInteger)level {
    if (_search.placed) return NO;
    _search.placed = YES;
    _CRModernMenuView *view = _views[(NSUInteger)level];
    NSSize size = view.menuLayout.size;
    NSEdgeInsets insets = view.insets;
    CRPopupPlacement placement = popup.placement;
    if (!placement.above && size.height < placement.height &&
        [_session resizePopup:popup toSize:NSMakeSize(size.width + insets.left + insets.right,
                                                      size.height + insets.top + insets.bottom)]) {
        return YES; /* (this method was called again for it) */
    }
    if (size.height >= placement.height) return NO;
    /* It stands above the bar, where the field would move with each other number of results, or can't be made lower */
    _search.fixedHeight = placement.height;
    [_tracker menuPlacedAtLevel:level left:placement.left height:placement.height];
    [_tracker replaceLayout:[self _layoutOfSearch] atLevel:level time:_cr_mc_now()];
    return YES;
}

/* --- Where the chosen result is (_CRModernMenuResult.h) --- */

- (void)_resultChanged {
    _bar.resultItem = _shownResult.result ? _shownResult.barItem : -1;
}

/* Now; nil: none, and none later */
- (void)_showResult:(_CRMenuSearchResult *)result {
    _nextResult = nil;
    _nextResultTime = -1.0;
    [self _setTimer];
    if (result && !_shownResult) {
        __weak _CRModernMenuController *weakSelf = self;
        _shownResult = [[_CRModernMenuResult alloc]
            initWithSession:_session
                        bar:_bar
                transparent:_style == _CRModernMenuStyleShadow
                     layout:^(NSMenu *menu, NSArray<_CRModernMenuRow *> *rows) {
                         return [weakSelf _layoutOfRows:rows ofMenu:menu minimumWidth:0.0 font:nil];
                     }];
        _shownResult.dark = [self _isDark];
    }
    if (!result && _itemViewPopup && _itemViewPopup == _shownResult.menuViews.firstObject.window) {
        _CRPopupWindow *popup = _itemViewPopup;
        _itemViewPopup = nil;
        _CRWindowPointerLeft(popup);
    }
    if (result) [_shownResult showResult:result];
    else [_shownResult close];
    [self _resultChanged];
}

/* The row of the menu with the field which is chosen has changed, or something else about it */
- (void)_resultChosen:(_CRModernMenuState *)state {
    if (!_session.canShowPieces) return;
    BOOL byKeyboard = state.focusedRow >= 0;
    NSInteger row = byKeyboard ? state.focusedRow : state.highlightedRow;
    _CRMenuSearchResult *result = row >= 0 && row != state.openRow ? state.layout.rows[(NSUInteger)row].representedObject : nil;
    if (_pointerMoves && row < 0) {
        /* The pointer has left the results: maybe it is on its way to the menus which are shown */
        _nextResult = nil;
        _nextResultTime = -1.0;
    } else if (!result || byKeyboard) {
        if (result != _shownResult.result || !result) [self _showResult:result];
    } else if (result == _shownResult.result) {
        _nextResult = nil;
        _nextResultTime = -1.0;
    } else if (result != _nextResult) {
        _nextResult = result;
        _nextResultTime = _cr_mc_now() + _tracker.submenuDelay;
    }
    [self _setTimer];
}

/* The pointer does something which the tracker is told. A result which is shown stays chosen while no other one is. */
- (void)_pointerOfSearch:(void (^)(void))tell {
    _pointerMoves = YES;
    tell();
    _pointerMoves = NO;
    NSInteger level = _shownResult.result ? [self _searchLevel] : -1;
    if (level < 0 || level >= (NSInteger)_tracker.menus.count) return;
    _CRModernMenuState *state = _tracker.menus[(NSUInteger)level];
    if (state.highlightedRow >= 0 || state.focusedRow >= 0 || state.openRow >= 0) return;
    NSInteger index = 0;
    for (_CRModernMenuRow *row in state.layout.rows) {
        if (row.representedObject == _shownResult.result) {
            [_tracker chooseRow:index atLevel:level byKeyboard:NO];
            return;
        }
        index++;
    }
}

- (void)popupSessionDidPlacePieces:(_CRPopupSession *)session {
    CR_MC_KEEP_SELF;
    if (session != _session) return;
    [_shownResult placed];
    [self _resultChanged];
}

- (BOOL)popupSession:(_CRPopupSession *)session
          mouseEvent:(NSEvent *)event
             inPiece:(_CRPopupPiece *)piece
             atPoint:(NSPoint)point {
    CR_MC_KEEP_SELF;
    if (session != _session) return YES;
    if ([_shownResult itemViewKeepsEvent:event]) return NO;
    /* For the tracker the pointer is in none of its menus. (A press there would close them.) */
    _CRModernMenuPlace place = _CRModernMenuPlaceMake(_CRModernMenuPlaceOutside, 0, event.locationInWindow);
    [self _addPointsOf:event to:&place];
    BOOL press = event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown ||
                 event.type == NSEventTypeOtherMouseDown;
    BOOL release = event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeRightMouseUp ||
                   event.type == NSEventTypeOtherMouseUp;
    __block BOOL performs = NO;
    [self _pointerOfSearch:^{
        [self->_tracker pointerMovedTo:place time:_cr_mc_now()];
        if (release) performs = [self->_tracker buttonReleasedInOtherMenu:_cr_mc_button(event)];
    }];
    BOOL inView = NO;
    NSMenuItem *item = [_shownResult mouseEvent:event inPiece:piece atPoint:point performs:performs inItemView:&inView];
    if (press) [_tracker buttonPressedInOtherMenu:inView ? 0 : _cr_mc_button(event)];
    if (!item) {
        if (_shownResult.itemViewHasPress) return NO;
        return [self _giveItemViewEvent:event inView:inView popup:(_CRPopupWindow *)event.window taken:!inView];
    }
    [_tracker endSession];
    _CRMenuItemPerform(item, nil);
    return YES;
}

/* Another menu of the bar closes. YES also when the search is open already: it stays as it is. */
- (BOOL)_openSearch {
    CR_MC_KEEP_SELF;
    NSMenu *menu = _CRModernMenuSearchMenu();
    if (!menu || !_bar) return NO;
    for (_CRModernMenuState *state in _tracker.menus) {
        if (state.menu == menu) return YES;
    }
    NSArray<_CRModernMenuBarItem *> *items = _tracker.barLayout.items;
    for (NSUInteger i = 0; i < items.count; i++) {
        if (items[i].item.submenu == menu) return [_tracker openBarItem:(NSInteger)i time:_cr_mc_now()];
    }
    if (items.count == 0 || items.lastObject.item) return NO;
    /* it is among those which don't fit into the bar */
    NSArray<_CRModernMenuRow *> *rows = [_tracker.barLayout overflowRows];
    for (NSUInteger i = 0; i < rows.count; i++) {
        if (rows[i].item.submenu != menu) continue;
        return [_tracker openBarItem:(NSInteger)items.count - 1 time:_cr_mc_now()] &&
               [_tracker openSubmenuOfRow:(NSInteger)i time:_cr_mc_now()];
    }
    return NO;
}

/* --- Views in rows --- */

- (NSView *)_viewOfRow:(NSInteger)row atLevel:(NSInteger)level {
    if (level < 0 || level >= (NSInteger)_views.count) return nil;
    NSArray<_CRModernMenuRow *> *rows = _views[(NSUInteger)level].menuLayout.rows;
    return row >= 0 && row < (NSInteger)rows.count ? rows[(NSUInteger)row].view : nil;
}

- (void)tracker:(_CRModernMenuTracker *)tracker focusViewOfRow:(NSInteger)row atLevel:(NSInteger)level {
    (void)tracker;
    NSView *view = [self _viewOfRow:row atLevel:level];
    if (view && view == _search.bar) view = _search.bar.field;
    if (view) [view.window makeFirstResponder:view];
}

- (void)tracker:(_CRModernMenuTracker *)tracker clearViewOfRow:(NSInteger)row atLevel:(NSInteger)level {
    NSView *view = [self _viewOfRow:row atLevel:level];
    if (view && view == _search.bar) [_search.bar clear];
    if ([view isKindOfClass:[NSTextField class]]) ((NSTextField *)view).stringValue = @"";
    tracker.viewHasText = NO;
}

/* --- The timer --- */

- (void)tracker:(_CRModernMenuTracker *)tracker setTimer:(NSTimeInterval)time {
    (void)tracker;
    _trackerTime = time;
    [self _setTimer];
}

- (void)_setTimer {
    NSTimeInterval time = _trackerTime;
    if (_nextResultTime >= 0.0 && (time < 0.0 || _nextResultTime < time)) time = _nextResultTime;
    if (time == _timerTime) return;
    [_timer invalidate];
    _timer = nil;
    _timerTime = time;
    if (time < 0.0 || _CRModernMenuClock) return;
    __weak _CRModernMenuController *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:MAX(time - _cr_mc_now(), 0.0) repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf timerFired];
    }];
    /* (with a menu open the timers of the default mode wait) */
    [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)timerFired {
    CR_MC_KEEP_SELF;
    NSTimeInterval due = _timerTime;
    if (due < 0.0) return;
    _timer = nil;
    _timerTime = -1.0;
    NSTimeInterval now = MAX(_cr_mc_now(), due); /* (the two clocks differ by a little) */
    if (_trackerTime >= 0.0 && _trackerTime <= now) {
        _trackerTime = -1.0;
        [_tracker timerFiredAtTime:now];
    }
    if (_nextResultTime >= 0.0 && _nextResultTime <= now) {
        /* (not over the submenu of another result, whose time is the same) */
        BOOL last = [self _isSearchView:_views.lastObject];
        [self _showResult:last ? _nextResult : nil];
    }
    [self _setTimer];
}

/* --- Performing --- */

- (void)tracker:(_CRModernMenuTracker *)tracker performItem:(NSMenuItem *)item row:(_CRModernMenuRow *)row {
    (void)tracker;
    if (row.representedObject) {
        _CRMenuSearchPerform(row.representedObject); /* (does nothing for a disabled one) */
        return;
    }
    if (!item) return;
    if (_contextMenu) { /* the loop of the menu is still running */
        _chosen = item;
        _chosenByKeyEquivalent = !row;
    } else {
        _CRMenuItemPerform(item, nil);
    }
}

- (NSMenuItem *)tracker:(_CRModernMenuTracker *)tracker itemOfKeyEquivalent:(CRKey)key flags:(NSEventModifierFlags)flags {
    (void)tracker; (void)key; (void)flags; /* (the event says more: the place of the key) */
    return _keyEvent ? _CRMenuItemOfKeyEvent(_keyEvent) : nil;
}

- (BOOL)tracker:(_CRModernMenuTracker *)tracker performKeyEquivalent:(CRKey)key flags:(NSEventModifierFlags)flags {
    (void)tracker;
    return _CRPerformMenuKeyEquivalent(key, flags);
}

/* --- A menu without a bar --- */

- (BOOL)_runMenu:(NSMenu *)menu
            view:(NSView *)view
            rect:(NSRect)rect
         opening:(_CRModernMenuOpening)opening
          atItem:(NSMenuItem *)item {
    CR_MC_KEEP_SELF;
    _contextMenu = menu;
    _contextView = view;
    _contextRect = rect;
    _contextSide = opening.side;
    _contextByKeyboard = opening.byKeyboard;
    NSView *actionView = _cr_mc_action_view(view);
    NSArray<_CRModernMenuRow *> *rows = [_CRModernMenuRow rowsOfMenu:menu contextView:actionView askDelegate:YES];
    if (rows.count == 0) return NO;
    _tracker.modifiers = [NSEvent modifierFlags];
    _tracker.isList = opening.maximumRows > 0;
    if (![_tracker openContextMenu:menu
                            layout:[self _layoutOfRows:rows
                                                ofMenu:menu
                                          minimumWidth:opening.minimumWidth
                                           maximumRows:opening.maximumRows
                                                  font:[self _fontOfMenu:menu atLevel:0]]
                            button:opening.button
                        byKeyboard:opening.byKeyboard
                              time:_cr_mc_now()]) {
        return NO;
    }
    for (NSUInteger i = 0; item && i < rows.count; i++) {
        if (rows[i].item == item) [_tracker chooseRow:(NSInteger)i byKeyboard:opening.byKeyboard];
    }
    [_session runUntilEnd];
    [_tracker endSession];
    NSMenuItem *chosen = _chosen;
    _chosen = nil;
    if (!chosen) return YES;
    _CRContextMenuDidClose(); /* (before the action, also when there is no view) */
    _CRMenuItemPerform(chosen, _chosenByKeyEquivalent ? nil : actionView);
    return YES;
}

@end

BOOL _CRModernMenuRun(NSMenu *menu, NSView *view, NSRect rect, _CRModernMenuOpening opening) {
    return _CRModernMenuRunAtItem(menu, view, rect, opening, nil);
}

BOOL _CRModernMenuRunAtItem(NSMenu *menu, NSView *view, NSRect rect, _CRModernMenuOpening opening, NSMenuItem *item) {
    NSWindow *window = view.window;
    if (!menu || !window || [window isKindOfClass:[_CRPopupWindow class]]) return NO;
    _CRModernMenuController *controller = [[_CRModernMenuController alloc] initWithWindow:window];
    return [controller _runMenu:menu view:view rect:rect opening:opening atItem:item];
}

/* --- What the program asks of the menu which is open --- */

BOOL _CRModernMenuItemIsHighlighted(NSMenuItem *item) {
    _CRModernMenuController *controller = g_open;
    if (!controller.session) return NO;
    for (_CRModernMenuState *state in controller.tracker.menus) {
        NSArray<_CRModernMenuRow *> *rows = state.layout.rows;
        NSInteger current = state.focusedRow >= 0 ? state.focusedRow : state.highlightedRow, open = state.openRow;
        if (current < 0) current = open; /* (as it is drawn: not both) */
        if (current >= 0 && rows[(NSUInteger)current].item == item) return YES;
    }
    return [controller.shownResult isItemHighlighted:item];
}

void _CRModernMenuCancel(NSMenu *menu) {
    _CRModernMenuController *controller = g_open;
    if (!controller.session) return;
    BOOL open = menu == controller.barMenu || [controller.shownResult showsMenu:menu];
    for (_CRModernMenuState *state in controller.tracker.menus) open = open || state.menu == menu;
    if (open) [controller endSession];
}

/* --- What the window gets --- */

BOOL _CRModernMenuWindowKeyEvent(NSWindow *window, NSEvent *event) {
    _CRModernMenuController *controller = [window _modernMenu];
    return controller && [controller _keyEvent:event];
}

BOOL _CRModernMenuWindowOpenSearch(NSWindow *window) {
    return [[window _modernMenu] _openSearch];
}

void _CRModernMenuWindowPressed(NSWindow *window, unsigned button, NSPoint point) {
    [[window _modernMenu] _windowPressed:button at:point];
}
