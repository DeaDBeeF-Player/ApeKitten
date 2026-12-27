/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRModernMenuReader.h"
#import "_CRModernMenuController.h"
#import "_CRView.h"
#import "_CRWindow.h"
#import "backend/_crb_accessible.h"
#import "backend/_crb_app.h"
#import <QuartzCore/QuartzCore.h>

BOOL (*_CRModernMenuHasReader)(void) = NULL;

/* What there is to say. view: nil: nothing. */
@interface _CRModernMenuTold : NSObject {
@public
    NSView *view;
    NSInteger index; /* of the row, or of the item of the bar; -1: the view itself, which is a text field */
    NSString *name;
    NSMenuItem *shortcut; /* the item whose shortcut the row shows */
    CRAccessibleStates states;
    NSRect frame; /* in the view */
    BOOL waits; /* it was chosen with the pointer */
}
@end
@implementation _CRModernMenuTold
@end

@implementation _CRModernMenuReader {
    __weak _CRModernMenuController *_controller;
    BOOL _due;

    /* What was told last. The view may be gone. */
    __weak NSView *_view;
    BOOL _told;
    NSInteger _index;
    NSString *_name;
    CRAccessibleStates _states;

    /* The menu in which it was said that the search has found nothing, as long as it is so */
    __weak NSView *_nothingView;

    /* What the pointer is on */
    __weak NSView *_nextView;
    NSInteger _nextIndex;
    NSTimer *_timer;
}

- (instancetype)initWithController:(_CRModernMenuController *)controller {
    self = [super init];
    if (!self) return nil;
    _controller = controller;
    _timerTime = -1.0;
    _crb_accessible_has_reader(); /* (the system may need to be asked: it is known when a menu opens) */
    return self;
}

- (void)dealloc {
    [_timer invalidate];
}

static BOOL _cr_mr_has_reader(void) {
    return _CRModernMenuHasReader ? _CRModernMenuHasReader() : _crb_accessible_has_reader();
}

- (void)menusChanged {
    if (_due || (!_told && !_cr_mr_has_reader())) return;
    _due = YES;
    __weak _CRModernMenuReader *weakSelf = self;
    /* (the controller of a context menu, and with it this object, would be gone before it tells where the focus is again) */
    __block _CRModernMenuController *controller = _told ? _controller : nil;
    _crb_app_perform_when_idle(^{
        [weakSelf _tell];
        controller = nil;
    });
}

/* --- What is chosen --- */

static _CRModernMenuTold *_cr_mr_row(_CRModernMenuView *view, _CRModernMenuState *state, NSInteger index) {
    _CRModernMenuRow *row = view.menuLayout.rows[(NSUInteger)index];
    _CRModernMenuTold *told = [[_CRModernMenuTold alloc] init];
    told->view = view;
    told->index = index;
    told->name = row.title.length > 0 ? row.title : row.item.title ?: @"";
    if (row.path.length > 0) told->name = [NSString stringWithFormat:@"%@, %@", told->name, row.path];
    told->frame = [view rectOfRow:index];
    told->shortcut = row.shortcut ? row.item : nil;
    if (row.state == NSControlStateValueOn) told->states |= CRAccessibleChecked;
    if (row.state == NSControlStateValueMixed) told->states |= CRAccessibleMixed;
    if (!row.enabled && !row.view) told->states |= CRAccessibleDisabled;
    if (row.hasSubmenu) told->states |= CRAccessibleHasSubmenu;
    if (state.openRow == index) told->states |= CRAccessibleExpanded;
    return told;
}

- (_CRModernMenuTold *)_chosen {
    _CRModernMenuController *controller = _controller;
    _CRModernMenuTracker *tracker = controller.tracker;
    NSArray<_CRModernMenuView *> *views = controller.menuViews;
    NSArray<_CRModernMenuState *> *menus = tracker.menus;
    NSUInteger count = MIN(views.count, menus.count);
    /* The innermost menu in which a row is chosen */
    for (NSUInteger level = count; level-- > 0;) {
        _CRModernMenuState *state = menus[level];
        NSArray<_CRModernMenuRow *> *rows = views[level].menuLayout.rows;
        BOOL byKeyboard = state.focusedRow >= 0, hasField = rows.count > 0 && controller.search &&
                                                            rows.firstObject.view == controller.search.bar;
        NSInteger index = byKeyboard ? state.focusedRow : state.highlightedRow;
        if (index >= (hasField ? 1 : 0) && index < (NSInteger)rows.count) {
            _CRModernMenuTold *told = _cr_mr_row(views[level], state, index);
            told->waits = !byKeyboard;
            return told;
        }
        if (hasField) {
            _CRModernMenuTold *told = [[_CRModernMenuTold alloc] init];
            told->view = controller.search.bar.field;
            told->index = -1;
            told->name = _CRMenuSearchPlaceholder();
            return told;
        }
    }
    NSArray<_CRModernMenuBarItem *> *items = tracker.barLayout.items;
    NSInteger index = count == 0 ? tracker.focusedBarItem : _told && _view != controller.bar ? -1 : tracker.openBarItem;
    if (index < 0 || index >= (NSInteger)items.count || !controller.bar) return nil;
    _CRModernMenuTold *told = [[_CRModernMenuTold alloc] init];
    told->view = controller.bar;
    told->index = index;
    told->name = items[(NSUInteger)index].title ?: @"";
    told->frame = items[(NSUInteger)index].frame;
    told->states = CRAccessibleHasSubmenu | (count > 0 ? CRAccessibleExpanded : 0);
    told->waits = count > 0;
    return told;
}

/* --- Telling it --- */

- (void)_forgetNext {
    [_timer invalidate];
    _timer = nil;
    _timerTime = -1.0;
    _nextView = nil;
}

/* The object of the last view is no menu item any more */
- (void)_takeBack {
    CRViewPeer peer = [_view _peer];
    if (peer && _index >= 0) _crb_accessible_set_row(peer, nil, nil, 0, NSZeroRect);
    _view = nil;
    _told = NO;
}

- (void)_tell {
    _due = NO;
    _CRModernMenuSearch *search = _controller.search;
    NSView *found = search.foundNothing && _cr_mr_has_reader() ? search.bar.window.contentView : nil;
    NSView *before = _nothingView;
    if (before != found && [before _peer]) _crb_accessible_say([before _peer], nil);
    _nothingView = found;
    [self _tellNow:NO];
    if (found != before && [found _peer]) _crb_accessible_say([found _peer], _CRMenuSearchNoResultsText());
}

- (void)_tellNow:(BOOL)now {
    _CRModernMenuController *controller = _controller;
    CRWindowPeer window = [controller.window _windowPeer];
    BOOL menusAreOpen = controller.tracker.active, hadTold = _told;
    if (_told && !_view.window) [self _takeBack]; /* its menu is closed */
    _CRModernMenuTold *chosen = controller && _cr_mr_has_reader() ? [self _chosen] : nil;
    CRViewPeer peer = chosen ? [chosen->view _peer] : NULL;
    if (!chosen || !peer) {
        [self _forgetNext];
        if (menusAreOpen || !hadTold) return; /* (the pointer has left the rows: the last one stays) */
        [self _takeBack];
        if (window) _crb_accessible_tell_focus(window, NULL);
        return;
    }
    BOOL same = _told && chosen->view == _view && chosen->index == _index && [chosen->name isEqualToString:_name];
    if (chosen->waits && !same && !now) {
        if (_nextView == chosen->view && _nextIndex == chosen->index) return;
        [self _forgetNext];
        _nextView = chosen->view;
        _nextIndex = chosen->index;
        [self _setTimerAfter:controller.tracker.submenuDelay];
        return;
    }
    [self _forgetNext];
    if (same && chosen->states == _states) return;
    if (_told && _view != chosen->view) [self _takeBack];
    _view = chosen->view;
    _told = YES;
    _index = chosen->index;
    _name = chosen->name;
    _states = chosen->states;
    if (_index >= 0) {
        _crb_accessible_set_row(peer, chosen->name, chosen->shortcut, chosen->states, chosen->frame);
    } else {
        _crb_accessible_set_name(peer, chosen->name);
        _crb_accessible_tell_focus(window, peer);
    }
}

- (void)_setTimerAfter:(NSTimeInterval)delay {
    _timerTime = (_CRModernMenuClock ? _CRModernMenuClock() : CACurrentMediaTime()) + delay;
    if (_CRModernMenuClock) return;
    __weak _CRModernMenuReader *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf timerFired];
    }];
    [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)timerFired {
    if (_timerTime < 0.0) return;
    [self _tellNow:YES];
}

@end
