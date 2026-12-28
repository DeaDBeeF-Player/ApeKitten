/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRMenuBarVisibility.h"
#import "_CREvents.h"
#import "_CRModernMenuController.h"
#import "_CRModernMenuSearch.h"
#import "_CRWindow.h"
#import "backend/_crb_app.h"
#import "backend/_crb_window.h"

/* There is one menu bar, that of _CRMenuBarWindow() */
static BOOL g_hidden;   /* as the program wants it */
static BOOL g_shown;    /* ... but it is shown for a moment */
static BOOL g_hideWaits; /* _cr_hide_if_left is called soon */
static BOOL g_altDown, g_altAlone; /* pressed while the bar was hidden, and nothing else since */

BOOL _CRMenuBarShows(void) { return !g_hidden || g_shown; }

/* --- Hiding it again --- */

static BOOL _cr_bar_is_used(NSWindow *window) {
    CRWindowPeer peer = [window _windowPeer];
    return [window _modernMenu].tracker.active || (peer && _crb_window_is_in_menu(peer));
}

static void _cr_hide_soon(NSTimeInterval delay);

/* A press which closes the menus goes on to what is below it: the content keeps its place until the release */
static void _cr_hide_if_left(void) {
    g_hideWaits = NO;
    if (!g_hidden || !g_shown) return;
    NSWindow *window = _CRMenuBarWindow();
    if (_cr_bar_is_used(window)) return; /* (_CRMenuBarWasLeft comes again) */
    if ([NSEvent pressedMouseButtons]) {
        _cr_hide_soon(0.02);
        return;
    }
    g_shown = NO;
    [[window _modernMenu] endSession]; /* (also without one: the release of Alt will not come to it) */
    _CRMenuBarVisibilityChanged();
}

static void _cr_hide_soon(NSTimeInterval delay) {
    g_hideWaits = YES;
    if (delay <= 0.0) {
        _crb_app_perform_when_idle(^{ _cr_hide_if_left(); });
        return;
    }
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *fired) {
        (void)fired;
        _cr_hide_if_left();
    }];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

void _CRMenuBarWasLeft(void) {
    if (g_shown && !g_hideWaits) _cr_hide_soon(0.0);
}

/* --- Showing it for a moment --- */

/* The window has the bar, which is hidden */
static BOOL _cr_has_hidden_bar(NSWindow *window) {
    return !_CRMenuBarShows() && window && window == _CRMenuBarWindow();
}

static BOOL _cr_show_for_a_moment(NSWindow *window) {
    if (![window _windowPeer] || [window _isBlockedByModal] || window.attachedSheet || NSApp.mainMenu.numberOfItems == 0) return NO;
    g_shown = YES;
    _CRMenuBarVisibilityChanged();
    return YES;
}

static BOOL _cr_enter_hidden_bar(NSWindow *window) {
    if (!_cr_show_for_a_moment(window)) return NO;
    _CRModernMenuController *modern = [window _modernMenu];
    if (modern ? [modern enterBar] : _crb_window_enter_menu([window _windowPeer])) return YES;
    _CRMenuBarWasLeft();
    return NO;
}

/* --- Input --- */

static const NSEventModifierFlags kHeld = NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption |
                                          NSEventModifierFlagCommand;

void _CRMenuBarForgetAlt(void) { g_altAlone = NO; }
void _CRMenuBarLostKeys(void) { g_altDown = g_altAlone = NO; }

static BOOL _cr_flags_changed(NSWindow *window, NSEvent *event) {
    NSEventModifierFlags held = event.modifierFlags & kHeld;
    if (event.keyCode != 58 && event.keyCode != 61) { /* (the virtual key codes of macOS for Alt) */
        g_altAlone = NO;
        return NO;
    }
    if (held & NSEventModifierFlagOption) {
        if (!g_altDown) g_altAlone = held == NSEventModifierFlagOption && ![NSEvent pressedMouseButtons];
        g_altDown = YES;
        return NO;
    }
    BOOL alone = g_altDown && g_altAlone;
    g_altDown = g_altAlone = NO;
    return alone && _cr_enter_hidden_bar(window);
}

BOOL _CRMenuBarKeyEvent(NSWindow *window, NSEvent *event) {
    if (!_cr_has_hidden_bar(window)) return _CRModernMenuWindowKeyEvent(window, event);
    if (event.type == NSEventTypeFlagsChanged) return _cr_flags_changed(window, event);
    if (event.type != NSEventTypeKeyDown) return NO;
    g_altAlone = NO;
    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length == 0 || [characters characterAtIndex:0] != NSF10FunctionKey || (event.modifierFlags & kHeld) ||
        event.isARepeat) {
        return NO;
    }
    /* (as with a visible bar an item with this key has it) */
    return _CRPerformMenuKeyEquivalent(CRKeyF1 + 9, 0) || _cr_enter_hidden_bar(window);
}

void _CRMenuBarWindowPressed(NSWindow *window, unsigned button, NSPoint point) {
    g_altAlone = NO;
    if (!_cr_has_hidden_bar(window)) _CRModernMenuWindowPressed(window, button, point);
}

BOOL _CRMenuBarOpenSearch(NSWindow *window) {
    if (!_cr_has_hidden_bar(window)) return _CRModernMenuWindowOpenSearch(window);
    if (![window _modernMenu] || !_CRModernMenuSearchMenu() || !_cr_show_for_a_moment(window)) return NO;
    if (_CRModernMenuWindowOpenSearch(window)) return YES;
    _CRMenuBarWasLeft();
    return NO;
}

/* --- The program --- */

BOOL _CRMenuBarVisible(void) { return !g_hidden; }

void _CRMenuBarSetVisible(BOOL visible) {
    if (g_hidden == !visible) return;
    BOOL showed = _CRMenuBarShows();
    g_hidden = !visible;
    _CRMenuBarLostKeys();
    NSWindow *window = _CRMenuBarWindow();
    /* (one which is in use is left first) */
    g_shown = !visible && _cr_bar_is_used(window);
    if (g_shown) {
        [[window _modernMenu] endSession];
        _CRMenuBarWasLeft();
    }
    if (showed != _CRMenuBarShows()) _CRMenuBarVisibilityChanged();
}
