/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuTracker.h: how the menus which ApeKitten draws itself behave. No windows, no drawing, no toolkit and no
 * clock: the input goes in with its time, and the delegate is told what to do, in this order, while the method runs. All
 * decisions are made here; whoever connects this with windows and views only translates.
 *
 * A tracker belongs to a window with a menu bar, or to a context menu, and may be kept: it has one session after the other.
 * A session begins with -trackerWillBegin: and ends with exactly one -tracker:didEnd:passPressOn:, after which nothing is
 * open and no timer runs. At most one item is performed, after that.
 *
 * Without a session a tracker with a bar still gets the moves over the bar (for the highlight), the presses, and the keys
 * of the window (for Alt, F10 and Alt with a letter).
 *
 * Input which arrives while the delegate is being told something (a menu is placed while it opens, the session breaks) is
 * dealt with right after that.
 *
 * The delegates of the menus hear, as from the menus of the backends (_CRMenus.h):
 *   menuNeedsUpdate:  in -tracker:layoutOfBarItem: and -tracker:layoutOfSubmenuOfRow:atLevel:, which make the rows
 *                     (+rowsOfMenu:contextView:askDelegate: asks). When another menu is open it closes after this, and
 *                     only if the new one is not empty.
 *   menuDidClose:     in -tracker:menuDidClose:, the inner menus first, after -tracker:closeMenuAtLevel:
 *   menuWillOpen:     in -tracker:menuWillOpen:, before -tracker:openMenuAtLevel:
 * All menus are closed, and their delegates have heard it, before -tracker:performItem:row:.
 */
#ifndef APEKITTEN_CRMODERNMENUTRACKER_H
#define APEKITTEN_CRMODERNMENUTRACKER_H

#import <AppKit/AppKit.h>
#import "_CRModernMenuLayout.h"
#import "_CREvents.h"
#include "backend/CRKey.h"

NS_ASSUME_NONNULL_BEGIN

/* How long the pointer has to be on a row until its submenu opens, and away from it until that closes, in seconds, where
   the system has no setting for it (WinUI: MenuShowDelay of Windows, 400 ms if it is missing) */
#define CR_MM_SUBMENU_DELAY 0.4
/* How far the pointer has to go, in points, while the button is held which opened a menu, for its release to choose a row
   (own: a hand which shakes must not perform what happens to be under it) */
#define CR_MM_DRAG_DISTANCE 4.0
/* The same for its release beside the menus to close them (own) */
#define CR_MM_CLOSE_DISTANCE 20.0

/* --- Where the pointer is --- */

typedef NS_ENUM(NSInteger, _CRModernMenuPlaceKind) {
    _CRModernMenuPlaceBar = 0, /* in the menu bar, between its items too; point as -[_CRModernMenuBarLayout itemAtPoint:] */
    _CRModernMenuPlaceMenu,    /* in the menu at `level`; point as -[_CRModernMenuLayout rowAtPoint:scrollOffset:] */
    _CRModernMenuPlaceWindow,  /* elsewhere in the window the menus belong to */
    _CRModernMenuPlaceOutside, /* anywhere else */
};

typedef struct {
    _CRModernMenuPlaceKind kind;
    NSInteger level; /* 0 for the first menu, 1 for its submenu and so on */
    NSPoint point;
    /* The same point on the screen, where the system tells it (Wayland doesn't): then a pointer which lies still while a
       menu opens under it is recognized for sure. Without it the first move in a menu which has just opened doesn't count,
       unless the pointer came from the bar, which no menu covers. */
    BOOL hasScreenPoint;
    NSPoint screenPoint;
    /* The same point in the window the menus belong to, also beside it while a button is held, but not in a menu: how far
       the pointer went from the bar can be measured with it where there is no point on the screen */
    BOOL hasWindowPoint;
    NSPoint windowPoint;
} _CRModernMenuPlace;

static inline _CRModernMenuPlace _CRModernMenuPlaceMake(_CRModernMenuPlaceKind kind, NSInteger level, NSPoint point) {
    _CRModernMenuPlace place = { kind, level, point, NO, { 0.0, 0.0 }, NO, { 0.0, 0.0 } };
    return place;
}

/* --- What there is to see --- */

/* A menu which is open. The numbers of rows are -1 for none; they and `pressed`, `accessKeys` and `scrollOffset` are the
   properties of the same name of _CRModernMenuView. */
@interface _CRModernMenuState : NSObject
@property (nonatomic, readonly, strong) _CRModernMenuLayout *layout;
/* nil for the menu of the bar's item for what doesn't fit */
@property (nullable, nonatomic, readonly, strong) NSMenu *menu;
@property (nonatomic, readonly) NSInteger highlightedRow; /* with the pointer */
@property (nonatomic, readonly) NSInteger focusedRow;     /* chosen with the keyboard: with the focus frame */
@property (nonatomic, readonly) NSInteger openRow;        /* its submenu is open */
@property (nonatomic, readonly) BOOL pressed;
@property (nullable, nonatomic, readonly, copy) NSArray<NSString *> *accessKeys; /* nil: not shown */
@property (nonatomic, readonly) CGFloat scrollOffset;
@property (nonatomic, readonly) BOOL opensLeft; /* as it was placed; the keys are the same on both sides */
@end

typedef NS_ENUM(NSInteger, _CRModernMenuEnd) {
    _CRModernMenuEndPerformed = 0, /* an item was chosen */
    _CRModernMenuEndEscape,        /* Esc */
    _CRModernMenuEndPressOutside,  /* a press outside of the menus and the items of the bar, or its release there */
    _CRModernMenuEndPressOnBar,    /* a press on the item of the bar whose menu is open */
    _CRModernMenuEndMenuKey,       /* Alt alone, or F10 */
    _CRModernMenuEndNotOpened,     /* the window of the menu could not be opened */
    _CRModernMenuEndFromOutside,   /* -endSession, or the open menu went away */
};

@class _CRModernMenuTracker;

/* --- What there is to do --- */

@protocol _CRModernMenuTrackerDelegate <NSObject>
/* Take the input for a session. NO: not possible, nothing is opened, and no end is told. */
- (BOOL)trackerWillBegin:(_CRModernMenuTracker *)tracker;
/* The session is over: give the input and the focus back to the window. passPressOn: called for a press in the window,
   which the window is to get as if no menu had been there. (Also when the caller of -endSession has ended his side.) */
- (void)tracker:(_CRModernMenuTracker *)tracker didEnd:(_CRModernMenuEnd)reason passPressOn:(BOOL)passPressOn;

/* The rows of a menu which is about to open, with all the height they need. nil or no rows: there is nothing to open.
   Asked for an item of the bar only if it has a submenu or stands for those which don't fit. */
- (nullable _CRModernMenuLayout *)tracker:(_CRModernMenuTracker *)tracker layoutOfBarItem:(NSInteger)item;
- (nullable _CRModernMenuLayout *)tracker:(_CRModernMenuTracker *)tracker
                     layoutOfSubmenuOfRow:(NSInteger)row
                                  atLevel:(NSInteger)level;

/* Tell the delegate of the menu: _CRMenuWillOpen, _CRMenuDidClose. In a context menu shown by _CRContextMenuRun, which tells
   of the menu itself: nothing for the first menu, _CRContextSubmenusAreOpen with those of tracker.menus after the first
   one, and _CRContextSubmenuClosed. */
- (void)tracker:(_CRModernMenuTracker *)tracker menuWillOpen:(NSMenu *)menu;
- (void)tracker:(_CRModernMenuTracker *)tracker menuDidClose:(NSMenu *)menu;

/* Show tracker.menus[level]: level 0 beside the item openBarItem of the bar (or where the context menu belongs), the
   others beside the row openRow of the level before. NO: not possible. Tell where it is with -menuPlacedAtLevel:… */
- (BOOL)tracker:(_CRModernMenuTracker *)tracker openMenuAtLevel:(NSInteger)level;
/* Always the last one */
- (void)tracker:(_CRModernMenuTracker *)tracker closeMenuAtLevel:(NSInteger)level;

/* Copy the state of the menu to its view. Also told once after it opened. */
- (void)tracker:(_CRModernMenuTracker *)tracker stateChangedAtLevel:(NSInteger)level;
/* Copy the state of the bar (highlightedBarItem and so on) to its view */
- (void)trackerBarStateChanged:(_CRModernMenuTracker *)tracker;
/* The menu has another layout: give it to the view (whose state begins anew; the state follows). resize: the popup needs
   another size too; if it can't have one, tell again where it is, with the height it keeps. */
- (void)tracker:(_CRModernMenuTracker *)tracker layoutChangedAtLevel:(NSInteger)level resize:(BOOL)resize;

/* Make the view of the row the first responder */
- (void)tracker:(_CRModernMenuTracker *)tracker focusViewOfRow:(NSInteger)row atLevel:(NSInteger)level;
/* Empty the text of the view of the row (Esc), and do what a change of the text does */
- (void)tracker:(_CRModernMenuTracker *)tracker clearViewOfRow:(NSInteger)row atLevel:(NSInteger)level;

/* Call -timerFiredAtTime: at this time, and not at the one said before. Negative: no timer any more. */
- (void)tracker:(_CRModernMenuTracker *)tracker setTimer:(NSTimeInterval)time;

/* Perform the item (_CRMenuItemPerform) or the search result which the row stands for. row: nil for an item of the bar and
   for one of -itemOfKeyEquivalent:. item: nil for a row without one. Told after the end of the session, so that the action
   may do anything, also run a loop of its own or open a menu. */
- (void)tracker:(_CRModernMenuTracker *)tracker
    performItem:(nullable NSMenuItem *)item
            row:(nullable _CRModernMenuRow *)row;

/* F10, or Alt with the letter of an item of the bar, was pressed while no menu is open. If the program has an item with
   this key equivalent, perform it and return YES (_CRPerformMenuKeyEquivalent does both): it goes first. Asked again
   with the letter of the item when that is another one than the typed one. */
- (BOOL)tracker:(_CRModernMenuTracker *)tracker performKeyEquivalent:(CRKey)key flags:(NSEventModifierFlags)flags;
/* A key was pressed while a menu is open, or the bar has the keyboard, which may be a shortcut of the program: with Control
   or Command, with Alt if it is no access key, or one like F5 and Delete. The item which it would perform without a menu, if that is available now; it is
   performed after the menus have closed. nil: the key does nothing, or is the view's. */
- (nullable NSMenuItem *)tracker:(_CRModernMenuTracker *)tracker
             itemOfKeyEquivalent:(CRKey)key
                           flags:(NSEventModifierFlags)flags;
@end

@interface _CRModernMenuTracker : NSObject

- (instancetype)initWithDelegate:(id<_CRModernMenuTrackerDelegate>)delegate NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nullable, nonatomic, readonly, weak) id<_CRModernMenuTrackerDelegate> delegate;
/* Both delays, in seconds. CR_MM_SUBMENU_DELAY at first. */
@property (nonatomic, assign) NSTimeInterval submenuDelay;

/* --- The bar: nil for none. It may be replaced at any time; what is open stays so if its item is still there. --- */
@property (nullable, nonatomic, strong) _CRModernMenuBarLayout *barLayout;
/* The properties of _CRModernMenuBarView; -1 for none. An item can be highlighted and open at the same time. */
@property (nonatomic, readonly) NSInteger highlightedBarItem;
@property (nonatomic, readonly) NSInteger openBarItem;
@property (nonatomic, readonly) NSInteger focusedBarItem;
@property (nonatomic, readonly) BOOL barPressed;
@property (nullable, nonatomic, readonly, copy) NSArray<NSString *> *barAccessKeys;

/* --- The session --- */
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly, copy) NSArray<_CRModernMenuState *> *menus;

/* Opens a context menu; a session which is active ends first. button: the one (CRButton…) which is held and opened it, 0
   for none. byKeyboard: its first row is chosen. NO if nothing was opened. */
- (BOOL)openContextMenu:(nullable NSMenu *)menu
                 layout:(_CRModernMenuLayout *)layout
                 button:(unsigned)button
             byKeyboard:(BOOL)byKeyboard
                   time:(NSTimeInterval)time;
/* Chooses a row of the first menu, which has just opened: the present choice of a pop-up button. It is scrolled into view.
   byKeyboard: with the focus frame. Nothing happens if the row can't be chosen. */
- (void)chooseRow:(NSInteger)row byKeyboard:(BOOL)byKeyboard;
/* The same in any open menu: a search result which stays chosen although the pointer has left it */
- (void)chooseRow:(NSInteger)row atLevel:(NSInteger)level byKeyboard:(BOOL)byKeyboard;
/* To be set before a context menu opens: it is a list of values, in which Page Up and Page Down go on by a page */
@property (nonatomic, assign) BOOL isList;
/* The focus goes to the bar, as with Alt alone or F10, which it needs not have seen */
- (BOOL)enterBarAtTime:(NSTimeInterval)time;
/* Opens the menu of an item of the bar as with the keyboard, for a shortcut of the program */
- (BOOL)openBarItem:(NSInteger)item time:(NSTimeInterval)time;
/* The same for the submenu of a row of the first menu; another one which is open there closes */
- (BOOL)openSubmenuOfRow:(NSInteger)row time:(NSTimeInterval)time;
/* Ends the session: the window lost the activation, the popups were taken away, the program wants it. Also to be called
   without a session when the window loses the activation, since then the release of Alt isn't seen. */
- (void)endSession;

/* --- Input. YES: it is used up. NO: a view of a menu gets it (the search field, or the view of an item), or without a
   session the window. ---

   The view of an item (NSMenuItem.view) gets what the pointer does on it, whether the item is enabled or not, also a drag and
   the release of a button which was pressed elsewhere, and all of a press on it until the release. The wheel is for the
   menu if that scrolls. Its row has a highlight as the others, if the item is enabled, but a click performs nothing;
   Return does, if the item has an action. The keys come here only when the view did nothing with them. */

/* Is the place on the view of an item, enabled or not? */
- (BOOL)isInItemView:(_CRModernMenuPlace)place;
/* A button is held which was pressed on the view of an item */
@property (nonatomic, readonly) BOOL itemViewHasPress;

/* A move, with or without a button, and also when the pointer left the window (the place is outside then) */
- (BOOL)pointerMovedTo:(_CRModernMenuPlace)place time:(NSTimeInterval)time;
/* button: CRButton… */
- (BOOL)buttonPressed:(unsigned)button at:(_CRModernMenuPlace)place time:(NSTimeInterval)time;
- (BOOL)buttonReleased:(unsigned)button at:(_CRModernMenuPlace)place time:(NSTimeInterval)time;
/* Menus which are not the tracker's, those of a search result, are one with its menus for a button which is held: a release
   performs the row under the pointer, wherever in the menus the button went down. A press and a release in one of them are
   told here, after the move there as one outside. button: 0 for a press which is a view's. The release: does it perform? */
- (void)buttonPressedInOtherMenu:(unsigned)button;
- (BOOL)buttonReleasedInOtherMenu:(unsigned)button;
/* notches: positive is down */
- (BOOL)wheelTurnedBy:(CGFloat)notches at:(_CRModernMenuPlace)place time:(NSTimeInterval)time;

/* The modifier keys which are held: alternate items show for them (layoutChangedAtLevel: tells of it, without resize). The
   keys below set it too, as far as they are seen; to be set with other input, which says what is held, and before a menu
   opens. */
@property (nonatomic, assign) NSEventModifierFlags modifiers;

/* The modifier keys come here too. flags: those held, with or without the key itself. */
- (BOOL)keyPressed:(CRKey)key flags:(NSEventModifierFlags)flags isRepeat:(BOOL)isRepeat time:(NSTimeInterval)time;
/* otherLetters: tried in their order as the letter of an item or a row when `key` is none, for a keyboard layout which is
   not the one of the titles. The method above has none. */
- (BOOL)keyPressed:(CRKey)key
      otherLetters:(_CRKeyLetters)otherLetters
             flags:(NSEventModifierFlags)flags
          isRepeat:(BOOL)isRepeat
              time:(NSTimeInterval)time;
- (BOOL)keyReleased:(CRKey)key flags:(NSEventModifierFlags)flags time:(NSTimeInterval)time;
/* The same from an event: NSEventTypeKeyDown, KeyUp or FlagsChanged, with its other letters (_CROtherLettersOfKeyEvent) */
- (BOOL)keyEvent:(NSEvent *)event time:(NSTimeInterval)time;

- (void)timerFiredAtTime:(NSTimeInterval)time;

/* The menu is on the screen, or its place has changed. left: it opened to the left. height: of the menu, without the
   shadow; when that is less than it needs, it scrolls. */
- (void)menuPlacedAtLevel:(NSInteger)level left:(BOOL)left height:(CGFloat)height;
/* Other rows in an open menu: the results of a search. Its submenus close, and no row is chosen. The layout has all the
   height it needs. */
- (void)replaceLayout:(_CRModernMenuLayout *)layout atLevel:(NSInteger)level time:(NSTimeInterval)time;
/* Whether there is text in the view of a row (the search field), to be set with each change: while there is some, Left and
   Right are the view's, and Esc empties it. NO when a menu with a view opens. */
@property (nonatomic, assign) BOOL viewHasText;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENUTRACKER_H */
