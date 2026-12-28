/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuController.h: puts the parts of the menus which ApeKitten draws itself together: the behaviour
 * (_CRModernMenuTracker.h), the popup windows (_CRPopupWindow.h), the views (_CRModernMenuView.h) and the timer. It
 * decides nothing: it brings the input to the tracker and does what the tracker says. No toolkit header or type.
 *
 * A window with a menu bar has one controller, which makes the bar (NSWindow.m puts it above the toolbar). A menu without
 * a bar (a context menu, the menu of a pop-up button) is opened with _CRModernMenuRun.
 *
 * Only to be used when _CRModernMenusInUse() says so.
 */
#ifndef APEKITTEN_CRMODERNMENUCONTROLLER_H
#define APEKITTEN_CRMODERNMENUCONTROLLER_H

#import <AppKit/AppKit.h>
#import "_CRModernMenuReader.h"
#import "_CRModernMenuResult.h"
#import "_CRModernMenuSearch.h"
#import "_CRModernMenuTracker.h"
#import "_CRModernMenuView.h"
#import "_CRPopupWindow.h"

NS_ASSUME_NONNULL_BEGIN

/* --- Opening a menu without a bar --- */

typedef struct {
    /* Below the rectangle, or CRPopupSideAtPoint: its origin is where the pointer is, and the menu opens beside that with its
       first row beginning there; by the keyboard its corner is there */
    CRPopupSide side;
    unsigned button;      /* the button (CRButton…) which is held and opens the menu, 0 for none */
    BOOL byKeyboard;      /* the first row is chosen */
    CGFloat minimumWidth; /* of the menu, 0: any */
    /* A list of values, of which so many show at once, and it scrolls: that of a combo box. Home, End, Page Up and Page Down
       choose a row in it; in a menu which scrolls they only scroll. 0: a menu, as high as it needs to be. */
    NSInteger maximumRows;
} _CRModernMenuOpening;

/* Opens the menu beside a rectangle of the view, runs the event loop until it is closed, and then performs the item which
   was chosen, before it returns. Its delegate is asked to update it.
   The menu has the size of its font (NSMenu.font), and so do its submenus which have none of their own. A menu bar and its
   menus don't follow a font.
   NO: nothing was opened (the menu is empty, the view is in no window which is shown, the system does not give the
   program the input).
   The delegates of the submenus hear when these open and close; that the menu itself does tells the caller, by calling
   this from the block of _CRContextMenuRun (_CRMenus.h). */
extern BOOL _CRModernMenuRun(NSMenu *menu, NSView *view, NSRect rect, _CRModernMenuOpening opening);
/* The same with the row of this item chosen at first, however the menu is opened: the list of a pop-up button */
extern BOOL _CRModernMenuRunAtItem(NSMenu *menu, NSView *view, NSRect rect, _CRModernMenuOpening opening,
                                   NSMenuItem *_Nullable item);

/* For NSMenuItem.highlighted and -[NSMenu cancelTracking]. NO, and nothing, if the item or the menu is in no menu of these
   which is open. The menu may also be that of the bar. */
extern BOOL _CRModernMenuItemIsHighlighted(NSMenuItem *item);
extern void _CRModernMenuCancel(NSMenu *menu);

/* --- The menu bar of a window --- */

@interface _CRModernMenuController : NSObject <_CRModernMenuTrackerDelegate, _CRPopupSessionDelegate>

/* The window is not retained */
- (instancetype)initWithWindow:(NSWindow *)window NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nullable, nonatomic, readonly, weak) NSWindow *window;
@property (nonatomic, readonly, strong) _CRModernMenuTracker *tracker;

/* The menu of the bar; nil: no bar. Set it again after a change in it: the bar gets the new titles, and what is open
   stays open with the rows which it has now, if there are any. */
@property (nullable, nonatomic, strong) NSMenu *barMenu;
/* Made with the first barMenu. As high as CR_MM_BAR_HEIGHT; it needs no width, what doesn't fit is in a menu at its end. */
@property (nullable, nonatomic, readonly, strong) _CRModernMenuBarView *bar;

/* What is open */
@property (nullable, nonatomic, readonly, strong) _CRPopupSession *session;
@property (nonatomic, readonly, copy) NSArray<_CRModernMenuView *> *menuViews;
/* The search field and what it finds, while the program's Help menu is open; in that menu of the bar only */
@property (nullable, nonatomic, readonly, strong) _CRModernMenuSearch *search;
/* Shows where the chosen result is: at once when it was chosen with the keyboard, after tracker.submenuDelay with the
   pointer. nil without a search field, and where a session can't show it (-[_CRPopupSession canShowPieces]). */
@property (nullable, nonatomic, readonly, strong) _CRModernMenuResult *shownResult;

/* Tells a screen reader what is chosen */
@property (nonatomic, readonly, strong) _CRModernMenuReader *reader;

/* The keyboard goes to the bar, as with F10; NO: not now */
- (BOOL)enterBar;
/* Closes everything: the window lost the activation */
- (void)endSession;
/* The same for good, before the controller is let go of */
- (void)invalidate;

/* The time at which the tracker wants to be called, or a result is to be shown; negative: no timer */
@property (nonatomic, readonly) NSTimeInterval timerTime;
/* Called by the timer; by a test which has its own clock when that has reached timerTime */
- (void)timerFired;
@end

/* The window's own, nil without a modern menu bar (NSWindow.m) */
@interface NSWindow (CRModernMenu)
- (nullable _CRModernMenuController *)_modernMenu;
@end

/* What the window gets while no menu is open. The key events: YES if it was used up. */
extern BOOL _CRModernMenuWindowKeyEvent(NSWindow *window, NSEvent *event);
extern void _CRModernMenuWindowPressed(NSWindow *window, unsigned button, NSPoint point);
/* Opens the program's Help menu, which has the search field. NO: the window has no modern menu bar, or that menu is not in
   it. */
extern BOOL _CRModernMenuWindowOpenSearch(NSWindow *window);

/* The one clock of the menus, in seconds. A test sets its own; then no real timer is used either. NULL: the system's. */
extern NSTimeInterval (*_Nullable _CRModernMenuClock)(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENUCONTROLLER_H */
