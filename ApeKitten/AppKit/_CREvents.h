/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CREvents.h: the shared event code (NSEvent.m, NSResponder.m, _CREventDispatch.m, _CRKeyEquivalents.m). No toolkit
 * header and no toolkit type here: what the code needs from the toolkit is in backend/_crb_events.h.
 */
#ifndef APEKITTEN_CREVENTS_H
#define APEKITTEN_CREVENTS_H

#import <AppKit/AppKit.h>
#import "backend/_crb_events.h"

/* --- State --- */

/* The event being handled, -[NSApplication currentEvent]: the dispatch functions below make their event current for
   the time of the handler and put the previous one back (handlers nest: a mouseDown: which tracks the pointer, a
   menu which runs its own loop). The event is kept alive by this slot. nil outside any handler. */
extern NSEvent *_CRCurrentEvent(void);
extern NSEvent *_CRSetCurrentEvent(NSEvent *event); /* returns the previous one */

/* Last pointer position in window coordinates (updated by the dispatch functions; offscreen when left) */
extern NSPoint _CRMouseLocation;
/* The same on the screen: -convertPointFromScreen: of the window it was in gives it back */
extern NSPoint _CRLastPointerOnScreen(void);
/* The buttons held, kept from the presses and releases the views get (+[NSEvent pressedMouseButtons]) */
extern NSUInteger _CRPressedButtonsMask;

/* Set by NSResponder's keyDown: when a key press reached the end of the responder chain without being taken.
   _CRViewKeyDown clears it before sending keyDown:, and the toolkit runs its default handling if set. */
extern BOOL g_cr_key_down_unhandled;
/* The same for a mouse down, a secondary mouse down or a scroll wheel event (NSResponder's mouseDown:, rightMouseDown:
   and scrollWheel: at the end of the chain): nobody in the chain took it. */
extern BOOL g_cr_mouse_unhandled;
/* The same for contextMenuKeyDown: and showContextMenuForSelection: */
extern BOOL g_cr_menu_key_unhandled;

/* The key press which the backend hands over comes from a key which is held (-[NSEvent isARepeat]). The backend sets it
   before each _CRWindowKeyPressed. */
extern BOOL _CRKeyRepeats;

/* Key presses of a window go through the local monitors first; YES when one of them took the event */
extern BOOL _CRRunLocalKeyMonitors(NSEvent *event);

/* -[NSWindow nextEventMatchingMask:] */
extern NSEvent *_CRNextEventMatchingMask(NSEventMask mask);

/* The mouse is tracked now, as AppKit does it in its event tracking mode: a loop of the program waits for events, the
   left button is held on a control, a divider or a text, or a menu is open. Timers which were added for that mode only
   fire then (Foundation, NSServices.m: they ask through the hook, and are told when it begins). */
extern BOOL _CRMouseIsTracked(void);
extern BOOL (*_CRMouseIsTrackedHook)(void);
/* Those of the ways to track it in which macOS 27 leaves the default mode, so that timers of that mode wait: a loop of the
   program, a menu, the left button held on a table, or on a control, text or divider whose class overrides mouseDown:
   (while the others are held, the ordinary loop runs on) */
extern BOOL _CRTrackingLoopRuns(void);
extern BOOL (*_CRTrackingLoopRunsHook)(void);
/* A dragging session takes the pointer: neither the loop of the program nor the view which was pressed has it now */
extern void _CRTrackingDragBegins(void);
/* The press came to the table: a backend gives it to the cell or the label it hit, which hands it on */
extern void _CRTrackingTablePressed(NSTableView *table);
/* A modal session begins, also inside of another one: the view which was pressed is not followed any more */
extern void (*_CRModalModeBeginsHook)(void);
extern void _CRTimersTrackingBegan(void);
/* A menu is open (NSMenu.m) */
extern BOOL _CRMenuIsOpen(void);

/* --- Input to views and windows ---
   The NSEvent builders and the dispatch bodies. A backend translates its events and calls these. Points are window
   coordinates, Y up (the content view's origin), buttons the CRButton numbers. Those which return YES say that a
   responder took the event (it did not go to the end of the chain). */
extern NSEvent *_CRMakeKeyEvent(NSEventType type, CRKey key, unsigned keycode, NSEventModifierFlags flags);
/* What else than the typed letter a key may stand for where its layout is not the one of the text, in the order to try
   them (code points, in either case): the Latin letter of its place (_crb_shortcut_key), then those of the other
   installed layouts (_crb_letters_in_layouts) */
typedef struct {
    NSUInteger count;
    uint32_t letters[8];
} _CRKeyLetters;
/* Of a key event of _CRMakeKeyEvent; none for one which was made without a hardware key code */
extern _CRKeyLetters _CROtherLettersOfKeyEvent(NSEvent *event);
extern NSEvent *_CRMakeScrollEvent(double dx, double dy);
/* NSEventTypeFlagsChanged for a modifier key which goes down (press) or up; `flags` are the ones before the key. nil for
   another key, and for the release of Caps Lock. */
extern NSEvent *_CRMakeFlagsEvent(CRKey key, unsigned keycode, NSEventModifierFlags flags, BOOL press);
/* -[NSEvent buttonNumber] of a CRButton number */
extern NSInteger _CRButtonNumber(unsigned button);

/* The split view (innermost first) around `view` which has a divider, or the grab margin of one, at the point (window
   coordinates, Y up): it is the view which gets the press, over the pane and whatever native widget (a scroll bar) the
   toolkit found there. nil if there is none. (NSSplitView.m) */
extern NSView *_CRSplitViewDividerGrabbing(NSView *view, NSPoint windowPoint);

extern BOOL _CRViewMouseDown(NSView *view, unsigned button, int nPress, NSEventModifierFlags flags, NSPoint point);
extern void _CRViewMouseUp(NSView *view, unsigned button, int nPress, NSEventModifierFlags flags, NSPoint point);
extern void _CRViewMouseDragged(NSView *view, NSEventModifierFlags flags, NSPoint point, double dx, double dy);
/* The same for any button (mouseDragged:, rightMouseDragged:, otherMouseDragged:) */
extern void _CRViewMouseDraggedButton(NSView *view, unsigned button, NSEventModifierFlags flags, NSPoint point,
                                      double dx, double dy);
/* A secondary click on a widget which belongs to the view but has no view of its own */
extern void _CRViewForwardedSecondaryDown(NSView *view, int nPress, NSEventModifierFlags flags, NSPoint point);
/* Whether the view itself has an answer to a secondary click: a menu, or a method of its own for it. A native text widget
   shows its own menu (cut, copy, paste) when the view has none. */
extern BOOL _CRViewAnswersSecondaryClick(NSView *view);
/* The primary button is up and the toolkit reports no release for it: a tracking loop still gets its mouse up */
extern void _CRViewPrimaryDragEnded(NSView *view, NSPoint point);

/* The press of a button other than the left one which has not been released yet, for a backend which has to make its
   drags from motion: the view which got it (nil if none) and the button */
extern NSView *_CRViewOtherPress(unsigned *button);
extern void _CRViewClearOtherPress(void); /* the release did not reach the views */
/* The pointer moved while that button is held: the view gets a drag */
extern void _CRViewOtherPressDragged(NSEventModifierFlags flags, NSPoint point);

/* The pointer moved over the view (the innermost one there), no button down: the tracking areas around it are looked at,
   and their owners get mouseEntered:, mouseExited: and mouseMoved: */
extern void _CRViewMouseMoved(NSView *view, NSPoint point);
/* The pointer came over the view, for a backend which knows it without a motion */
extern void _CRViewMouseEntered(NSView *view, NSPoint point);
/* The pointer left the view. Only the outermost view counts: a motion tells of the way from one view to another. */
extern void _CRViewMouseExited(NSView *view);
/* The pointer is over no view of the window any more */
extern void _CRWindowPointerLeft(NSWindow *window);
/* The pointer moved over the view: the split views around it show the cursor of a divider (NSSplitView.m) */
extern void _CRSplitViewsPointerMoved(NSView *view, NSPoint windowPoint);
/* dx, dy: positive is right and down */
extern BOOL _CRViewScroll(NSView *view, double dx, double dy);
extern BOOL _CRViewKeyDown(NSView *view, CRKey key, unsigned keycode, NSEventModifierFlags flags);
extern void _CRViewKeyUp(NSView *view, CRKey key, unsigned keycode, NSEventModifierFlags flags);
/* The flag a modifier key changes, 0 for another key; the -flagsChanged: of the window's first responder when such a
   key goes down or up (press). `flags` are the ones before the key. */
extern NSEventModifierFlags _CRKeyModifierFlag(CRKey key);
extern void _CRWindowFlagsChanged(NSWindow *window, CRKey key, unsigned keycode, NSEventModifierFlags flags, BOOL press);
/* The key equivalents, the Escape and Return buttons and the local key monitors of a window; focus is the widget which
   has the keyboard focus in it. YES: the key is used up. */
extern BOOL _CRWindowKeyPressed(NSWindow *window, CRViewPeer focus, CRKey key, unsigned keycode,
                                NSEventModifierFlags flags);
/* Right after the above gave NO: the view with the focus has had keyDown: already, and is not to get it again */
extern BOOL _CRWindowKeyReachedView(void);
/* The same, for the backend whose view gets the key from its own controller after the window's: asks once */
extern BOOL _CRWindowTakeKeyReachedView(void);
/* A press on the window, which -sendEvent: sees first. NO if a window subclass swallowed it (the toolkit's event is
   then to be claimed). */
extern BOOL _CRWindowSendMouseDown(NSWindow *window, unsigned button, int nPress, NSEventModifierFlags flags,
                                   NSPoint point);

/* --- Menus and buttons --- */

/* The key of an item's key equivalent and the modifier keys to hold for it, as NSEvent.modifierFlags reports them
   (literally: Control is the Ctrl key, Command is the Super/Windows key). NO if it has none. */
extern BOOL _CRMenuItemKey(NSMenuItem *item, CRKey *outKey, NSEventModifierFlags *outFlags);
/* The same as a text to show beside the item ("Ctrl+Shift+N"), nil if it has none, or the one which the search in the modern
   menus has */
extern NSString *_CRMenuItemShortcutText(NSMenuItem *item);
/* A key press: performs the main menu item that has that key equivalent. NO if there is none or it is not available. */
extern BOOL _CRPerformMenuKeyEquivalent(CRKey key, NSEventModifierFlags flags);
/* The item which a key-down event would perform in the main menu while a modern menu is open, validated and enabled; nil
   for none, and for the shortcut of the search. Nothing is performed. */
extern NSMenuItem *_CRMenuItemOfKeyEvent(NSEvent *event);
/* Is it a press of the shortcut of the search in the modern menus? It goes before an item with the same one. */
extern BOOL _CRKeyEventOpensMenuSearch(NSEvent *event);
/* Sends an item's action; contextView is the view a context menu was opened on, or nil */
extern void _CRMenuItemPerform(NSMenuItem *item, NSView *contextView);
/* Asks the item's target whether it is available (validateMenuItem:) */
extern void _CRMenuItemValidate(NSMenuItem *item, NSView *contextView);
/* Whether an item is left out of the menus here (a macOS feature with no counterpart) */
extern BOOL _CRMenuItemUnavailable(NSMenuItem *item);
/* Who gets an action with no target when it is sent now, nil also for one whom a modal session or a sheet keeps from it
   (-targetForAction: names that one as well); contextView is the view a context menu was opened on, or nil */
extern id _CRTargetForAction(SEL action, NSView *contextView);
/* The button of a view tree with the given key equivalent ("\033" is Escape, "\r" the default button) */
extern NSButton *_CRFindKeyButton(NSView *root, NSString *key);

/* --- What the event code needs from the views and windows --- */

@interface NSEvent () {
@public
    CRKey _key;                /* of a key event: as the backend gave it to _CRMakeKeyEvent */
    unsigned _hardwareKeyCode; /* the same; 0 if not known */
}
@end

@interface NSTrackingArea () {
@public
    BOOL _pointerInside; /* as the owner was told */
    BOOL _assumedInside; /* NSTrackingAssumeInside, and the pointer has not come in yet */
    BOOL _cursorAsked;   /* the owner got -cursorUpdate: since the pointer is inside */
    NSCursor *_cursor;   /* the one it set then */
}
@end

@interface NSView (CREvents)
/* A copy of the view's tracking areas */
- (NSArray<NSTrackingArea *> *)_crTrackingAreas;
/* Those the pointer is in at this window point */
- (NSArray<NSTrackingArea *> *)_crTrackingAreasAtWindowPoint:(NSPoint)point;
/* Calls -updateTrackingAreas if the view has changed since the last time */
- (void)_crUpdateTrackingAreas;
@end

/* The views which have tracking areas or may make them, the outer ones first */
extern NSArray<NSView *> *_CRTrackingViews(void);
/* The pointer, where it was last, is in this area of the view */
extern BOOL _CRTrackingAreaHasPointer(NSView *view, NSTrackingArea *area);
/* The area of the view counts now, as its options (NSTrackingActive...) say */
extern BOOL _CRTrackingAreaIsActive(NSView *view, NSTrackingArea *area);
/* Whether the program is taken to be the active one, for that and for NSApp.active; -1: as the backend says. The tests
   set it. */
extern int _CRTrackingAppActive;
/* The outermost view around this one: views with another one are not on the same surface */
extern NSView *_CRTrackingRoot(NSView *view);

@interface NSWindow (CREvents)
/* Calls -sendEvent:; YES if the event reached NSWindow's own implementation */
- (BOOL)_crSendEvent:(NSEvent *)event;
@end

#endif /* APEKITTEN_CREVENTS_H */
