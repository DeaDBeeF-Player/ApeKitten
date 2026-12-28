/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRWindow.h: the shared code of the application, windows, controllers, alerts, screens and cursors (NSApplication.m,
 * NSWindow.m, NSWindowController.m, NSViewController.m, NSAlert.m, NSScreen.m, NSCursor.m). No toolkit header and no
 * toolkit type here: what the code needs from the toolkit is in backend/_crb_window.h, _crb_app.h and _crb_alert.h.
 */
#ifndef APEKITTEN_CRWINDOW_H
#define APEKITTEN_CRWINDOW_H

#import <AppKit/AppKit.h>
#import "_CRView.h"
#import "backend/_crb_window.h"
#import "backend/_crb_app.h"

/* --- Application --- */

/* A window was shown, or went away. Closing the last one may terminate the application: NO if the delegate cancelled
   that, the caller then keeps the window open. */
extern void _CRAppWindowOpened(void);
extern BOOL _CRAppWindowClosed(void);
/* -applicationWillTerminate: has been sent */
extern BOOL _CRApplicationIsTerminating(void);
/* NSApp exists and there is a display */
extern BOOL _CRApplicationHasUI(void);
/* The system asks the program to end (for the backend's signal handling): NO if it is ending already, the system's
   default action is then to be taken */
extern BOOL _CRApplicationTerminateSignal(void);
/* The system asks whether the user's session may end: nil if it may, else what the delegate gives as the reason */
extern NSString *_CRApplicationSessionRefusal(void);
/* The user's session ends, and the system ends the program with it as soon as the backend says it is ready. In this order:
   - WillEnd asks the delegate as -terminate: does; from then on no alert or modal session is shown, as nobody can answer
     it (_CRApplicationSessionEnds)
   - while AwaitsTerminateReply, the backend handles events for a while: the delegate wants to answer later
   - DidEnd tells the delegate that the application terminates, also when it said no or nothing, and saves the user
     defaults. */
extern void _CRApplicationSessionWillEnd(void);
extern BOOL _CRApplicationSessionEnds(void);
extern BOOL _CRApplicationAwaitsTerminateReply(void);
extern void _CRApplicationSessionDidEnd(void);

/* Whether the program is the active one (-[NSApplication isActive]). The windows tell of the focus: before a window
   becomes the key one _CRApplicationWillActivate, YES if the program was not active until now; the caller then makes the
   window the key one and calls _CRApplicationDidActivate. After a window stopped being the key one
   _CRApplicationLostKeyWindow: the program looks a moment later whether it is still the active one. */
extern BOOL _CRApplicationWillActivate(void);
extern void _CRApplicationDidActivate(void);
extern void _CRApplicationLostKeyWindow(void);
/* What the backend says now, or what the tests have set (_CRTrackingAppActive) */
extern BOOL _CRSystemSaysActive(void);

/* The picture of NSApp.applicationIconImage, NULL if none was set (for a new window's peer) */
extern CGImageRef _CRApplicationIconCGImage(void);

/* A view which answers YES is left out when the views are searched for the target of an action no first responder
   answered (text fields and text views for the Edit actions: only the one which has the focus takes them) */
@interface NSObject (CRFallbackTarget)
- (BOOL)_crSkipAsFallbackTargetForAction:(SEL)action;
@end

/* The window of the innermost modal session, nil without one */
extern NSWindow *_CRModalWindow(void);

/* An alert or a file panel runs in a dialog of the toolkit, which is no NSWindow: tells that it begins and has ended,
   and asks whether one is open which began after the innermost modal session */
extern void _CRModalDialogBegins(void);
extern void _CRModalDialogEnded(void);
extern BOOL _CRModalDialogHasTheKeys(void);

/* A modal session which runs in AppKit's modal panel mode (-runModalForWindow:, -runModal of an alert or a file panel,
   not a sheet) begins or ends: timers of the default mode only wait for its end (Foundation, NSServices.m) */
extern void _CRTimersEnterModalMode(void);
extern void _CRTimersLeaveModalMode(void);

/* Writes what was changed in the user defaults and is not in their files yet (Foundation, NSServices.m) */
extern void _CRUserDefaultsSaveAll(void);

/* --- Windows --- */

/* Those which exist, in the order they were made */
extern NSArray<NSWindow *> *_CRAllWindows(void);
/* A modal session began or ended, or a window was shown: blocks the windows which are to take no input */
extern void _CRModalStateChanged(void);

/* The window which has the keyboard (-isKeyWindow), nil while the program is not the active one */
extern NSWindow *_CRKeyWindow(void);
/* The main window (-[NSApplication mainWindow]) */
extern NSWindow *_CRMainWindow(void);
/* The program stopped being the active one: the main window resigns, and is it again when the program is active again */
extern void _CRMainWindowDeactivate(void);
/* The window actions go to: the key one, or else the last one shown, or else the main window */
extern NSWindow *_CRActiveWindow(void);
/* The window which has this one as a sheet (attached or waiting), or nil */
extern NSWindow *_CRSheetParent(NSWindow *sheetWindow);
/* A toolbar was shown or hidden: the windows that have it update */
extern void _CRWindowToolbarsChanged(void);
/* An event was handled, a window became the key one or a toolbar was built: the items of the toolbars are validated
   from the main loop, once (NSToolbar.m) */
extern void _CRToolbarsNeedValidation(void);
/* The main menu changed */
extern void _CRMenuBarsNeedRebuild(void);
/* The menu bar is to be shown or hidden (_CRMenuBarShows): the windows do it, and keep their frames */
extern void _CRMenuBarVisibilityChanged(void);
/* The window which has the menu bar, or nil */
extern NSWindow *_CRMenuBarWindow(void);

/* --- What the backend tells a window (its peer is given to _crb_window_create) --- */

/* The toolkit destroyed the window on its own: the peer is gone */
extern void _CRWindowPeerDestroyed(NSWindow *window);
/* The window became or stopped being the active one */
extern void _CRWindowKeyStateChanged(NSWindow *window, BOOL active);
/* The window appeared on the screen */
extern void _CRWindowDidShow(NSWindow *window);
/* The window was shown, hidden, minimized or restored, by the program or by the system. A backend which cannot tell
   does not call it: what the program does itself is noticed without it. */
extern void _CRWindowShowStateChanged(NSWindow *window, BOOL miniaturized);
/* The system keeps a window which is ordered in off the screen (it is on another workspace, or unmapped by the window
   manager), or shows it again: only its occlusion state changes. A backend which cannot tell does not call it. */
extern void _CRWindowOnScreenChanged(NSWindow *window, BOOL onScreen);
/* A shown window has another size (with the chrome): the user dragged its edge, the content needed more room, or the
   program asked for it. Not called for a size which is not the window's own: maximized, full screen, minimized. */
extern void _CRWindowResized(NSWindow *window, int width, int height);
/* The user drags the edge of the window to this size (with the chrome): the size it is to have, as the delegate says */
extern NSSize _CRWindowWillResize(NSWindow *window, NSSize size);
/* For a backend which hears of the user's size only when the window has it; in the place of _CRWindowResized. The window
   gets the size the delegate wants from the event loop. */
extern void _CRWindowResizedBySystem(NSWindow *window, int width, int height);
/* A shown window may have another size, also a maximized or full screen one, and its views have their places in it: the
   delegate and the observers are told when it has */
extern void _CRWindowFrameSizeChanged(NSWindow *window);
/* While the frame of a window is animated, the window can be smaller than its content needs (a preferences window grows to
   the size of its new page): YES for the content view, which then asks for no room, and is laid out no smaller than
   `least`, so that the window uncovers it from the top left. */
extern BOOL _CRWindowCutsContent(NSView *view, NSSize *least);
/* The keyboard focus moved to a widget (NULL: none): the first responder follows. Not to be called while
   _CRWindowIsChangingFirstResponder, when the shared code moves the focus itself. */
extern void _CRWindowFocusChanged(NSWindow *window, CRViewPeer focus);
extern BOOL _CRWindowIsChangingFirstResponder(NSWindow *window);
/* Puts the focus on a widget for the first responder the window has, which is not told again */
extern void _CRWindowGrabFocus(NSWindow *window, CRViewPeer peer);

@interface NSWindow (CRInternal)
/* For the popup windows (_CRPopupWindow.m), called by the initializer. NO: the window is in no list of windows
   (_CRAllWindows), so it is no key window, has no menu bar, and no modal session blocks it. */
- (BOOL)_crIsListed;
- (CRWindowPeer)_crCreatePeerOfSize:(NSSize)size;
/* The size of the window with the chrome; it stays where it is */
- (void)_setFrameSize:(NSSize)size;
- (CRWindowPeer)_windowPeer; /* NULL once the toolkit's window is gone */
/* Has the toolkit show alphaValue (0 to 1); a popup window does it in its own way */
- (void)_showOpacity:(CGFloat)opacity ofPeer:(CRWindowPeer)peer;
- (BOOL)_isBlockedByModal;   /* another window has a modal session */
/* The window this one is a part of (that of a popover's positioning view), or nil: it takes input when that one does,
   and that one stays the main window */
- (NSWindow *)_crAttachedParent;
/* NO: the application may end when its last window is closed although this one is still open. YES for all but the
   colour panel. */
- (BOOL)_crKeepsApplicationOpen;
/* YES: a transient popover stays open while this window is used. NO for all but the colour panel. */
- (BOOL)_crLeavesPopoversOpen;
/* YES: -zoom: makes the window as large as its -maxSize lets it (area, if not NULL: what it could have), not maximized */
- (BOOL)_zoomIsLimited:(NSRect *)area;
/* Tests: this window reports the scale (0: the real one) as if its monitor had it, and tells its views and observers
   of the change as when it moves to another monitor */
- (void)_setBackingScaleFactorOverride:(CGFloat)scale;
/* The scale factor may have changed (the backend calls this) */
- (void)_backingScaleMayHaveChanged;
/* The window shows the view outside of its content view (-[NSView _setHostWindow:] calls this): it is told of changes
   of the scale factor too */
- (void)_crHostsView:(NSView *)view;
/* The pointer in window coordinates (the content view's origin, Y up); YES if it is over the window, NO if it is
   outside it or not known (the point is then still set when it is known) */
- (BOOL)_getPointerLocation:(NSPoint *)point;
/* The cursor of the topmost cursor rect of the views at a window point (the content view's origin, Y up), or nil */
- (NSCursor *)_cursorRectCursorAtPoint:(NSPoint)point;
/* Called before the window is shown each time: gives it its first place, later it does nothing */
- (void)_placeBeforeFirstShow;
/* For NSWindowController: places a window which was not shown yet a step down and to the right of the one before it. Not
   one which is centred or has a saved frame. */
- (void)_cascadeBeforeFirstShow;
/* The program or a saved frame gave the window its place (what the user does later is not known here) */
- (BOOL)_placeWasChosen;
/* What lies between the top left of the frame and that of the whole window, with its title bar and borders; zero where
   the platform does not tell, or not before the window is shown */
- (NSPoint)_placementOffset;
/* Saves the frame under the -frameAutosaveName, if there is one and the window is shown */
- (void)_saveAutosavedFrame;
@end

/* --- Screens --- */

/* Tests: a scale which every screen and window without a scale of its own reports (0: the real one). Setting it tells
   nobody; -[NSWindow _setBackingScaleFactorOverride:] does. */
extern CGFloat _CRBackingScaleOverride;
/* Tests: the scale which the toolkit gives for every monitor from now on (0: the real one). Setting it tells nobody, as
   if a signal of the toolkit was still to come. */
extern CGFloat _CRMonitorScaleForTest;

/* The scale factor of [NSScreen mainScreen], without asking the display each time: the scale is kept until the key window
   is another one or _CRScreensChanged is called. Any thread. */
extern CGFloat _CRMainScreenScale(void);
/* A monitor has changed, came or went, or a window is on another one: the scale is asked for again when it is wanted */
extern void _CRScreensChanged(void);

@interface NSScreen (CRInternal)
/* The screen (monitor) the window is on; the primary one for NULL or a window which is not shown yet */
+ (NSScreen *)_screenForWindowPeer:(CRWindowPeer)peer;
@end

/* --- The pointer shape ---
   -[NSCursor set] says what the pointer looks like (_CRCursorSetSerial counts the calls). The input code of the backend
   asks for the shape on every motion: what a view set while the motion was handled, else what a widget asked for of
   itself, else the cursor rect of the views under the pointer, else the default one. */
@interface NSCursor (CRInternal)
- (const char *)_cursorName; /* the CSS name, valid as long as the cursor (they are shared objects) */
@end
extern NSUInteger _CRCursorSetSerial;
extern const char *_CRCursorSetName(void);                 /* of the cursor set last, NULL if none was */
extern const char *_CRCursorVisibleName(const char *name); /* "none" while the pointer is hidden, else name */
extern void _CRCursorMouseMoved(void);                     /* the pointer moved: it is shown again */

#endif /* APEKITTEN_CRWINDOW_H */
