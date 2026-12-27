/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRPopupWindow.h: windows for menus made of views. No toolkit header or type (backend/_crb_popup.h).
 *
 * A session (_CRPopupSession) belongs to one window, its owner. It opens popups: the first one beside a rectangle of a
 * view of the owner, further ones beside a rectangle of a view of the popup opened last. While it lasts its delegate gets
 * all the input of the program, and nothing about the owner changes: it stays the key window, with its first responder.
 *
 *     _CRPopupSession *session = [_CRPopupSession sessionWithOwner:window delegate:self];
 *     _CRPopupWindow *menu = [session openPopupWithContentView:menuView
 *                                                       insets:shadow
 *                                                  transparent:[_CRPopupSession canBeTransparentInWindow:window]
 *                                                     besideRect:barItem.bounds
 *                                                       ofView:barItem
 *                                                         side:CRPopupSideBelow];
 *     _CRPopupWindow *submenu = [session openPopupWithContentView:submenuView ... ofView:row side:CRPopupSideRight];
 *     [session closePopup:submenu];
 *     [session end];
 */
#ifndef APEKITTEN_CRPOPUPWINDOW_H
#define APEKITTEN_CRPOPUPWINDOW_H

#import <AppKit/AppKit.h>
#import "backend/_crb_popup.h"

NS_ASSUME_NONNULL_BEGIN

@class _CRPopupSession;

/* A window of a session. It is an NSWindow, so that everything which works with the window of a view works in it: see
   the .m file. It is in no list of windows, and never the key or the main window. Made by the session only. */
@interface _CRPopupWindow : NSWindow
@property (nonatomic, readonly, weak, nullable) _CRPopupSession *session; /* nil once it is closed */
@property (nonatomic, readonly, weak, nullable) _CRPopupWindow *parentPopup; /* nil for the first one */
@property (nonatomic, readonly) BOOL transparent;
@property (nonatomic, readonly) NSEdgeInsets insets;
/* Where it is, all zero as long as that is not known (-popupSession:didPlacePopup:) */
@property (nonatomic, readonly) CRPopupPlacement placement;
/* Whether alphaValue (the whole window, 0 to 1) does something. A popup which is not transparent has it only where the
   system can do it. */
@property (nonatomic, readonly) BOOL hasOpacity;
/* Only this part is on the screen (coordinates of the content view, whether that is flipped or not), for one which
   unfolds; NSZeroRect: all of it. The views keep their places. Works for every popup. */
@property (nonatomic) NSRect shownPart;
@end

/* One of several things which are shown at once over the popups of a session, wherever they are to be: menus which belong
   to none of the popups, and what points at something (-[_CRPopupSession openPiecesBesideRect:ofView:transparent:]) */
@interface _CRPopupPiece : NSObject
/* Its frame is where it is on the screen: a distance from the upper left corner of the owner's content view, Y down. The
   session puts it where it is seen, and sets the frame it has there. */
- (instancetype)initWithView:(NSView *)view frame:(NSRect)frame insets:(NSEdgeInsets)insets NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSView *view;
@property (nonatomic, readonly) NSRect frame;
/* Its margins (the shadow), over which it doesn't have the mouse */
@property (nonatomic, readonly) NSEdgeInsets insets;
/* The corners (NSPoint) of a polygon in the frame, Y down, when that isn't what is seen of it. nil: the frame without the
   insets. */
@property (nullable, nonatomic, copy) NSArray<NSValue *> *outline;
/* YES at first. NO: the mouse goes to what is below. */
@property (nonatomic) BOOL hasMouse;
@end

@protocol _CRPopupSessionDelegate <NSObject>
/* A press, a release, a drag, a move (also without a button) or the wheel, anywhere. event.locationInWindow belongs to
   event.window: the popup, or the owner, also for a point outside of it. popup: nil when it is in none. YES: the event
   is used up. NO: the views of the popup get it as in any window. Nobody but the delegate gets one outside of the popups;
   the owner gets only the release of a button which was down before the session began. A view which got a press (the
   answer was NO) gets the release too, whatever the answer to that is.
   On Wayland the pointer is not followed outside of the program's windows: that it has left them is one move outside, and
   a press there ends the session (CRPopupEndDismissed).
   The session may be ended and popups may be opened and closed from in here. */
- (BOOL)popupSession:(_CRPopupSession *)session
          mouseEvent:(NSEvent *)event
             atPlace:(CRPopupPlace)place
               popup:(nullable _CRPopupWindow *)popup;
/* NSEventTypeKeyDown, KeyUp, or FlagsChanged for a modifier key alone. NO: the text field gets it which is the first
   responder of a popup; without one nobody does. (Not called for keys an input method takes.) */
- (BOOL)popupSession:(_CRPopupSession *)session keyEvent:(NSEvent *)event;
/* It has ended, its popups are closed. Always called, once, also after -end. */
- (void)popupSession:(_CRPopupSession *)session didEnd:(CRPopupEnd)reason;
@optional
/* popup.placement is known, or has changed. The popup is not drawn yet, or not in the new size: now its views can be laid
   out for the height it has. Called before -openPopup... returns, or a little later where the system decides. */
- (void)popupSession:(_CRPopupSession *)session didPlacePopup:(_CRPopupWindow *)popup;
/* An input method shows a text in the text field which has the keyboard that is not yet the field's, or does so no more */
- (void)popupSession:(_CRPopupSession *)session isComposing:(BOOL)composing;
/* session.piecesArea is known: now the pieces can be set. Called before -openPieces... returns, or a little later where the
   system decides. */
- (void)popupSessionDidPlacePieces:(_CRPopupSession *)session;
/* The mouse, as above, on a piece which has it; no other method is told. point: in the piece's view. */
- (BOOL)popupSession:(_CRPopupSession *)session
          mouseEvent:(NSEvent *)event
             inPiece:(_CRPopupPiece *)piece
             atPoint:(NSPoint)point;
@end

@interface _CRPopupSession : NSObject
/* Whether there are popups on this platform */
+ (BOOL)isAvailable;
/* Whether popups of the window can be transparent here and now. If not, they are to be made without `transparent`, with
   square corners and without a shadow. */
+ (BOOL)canBeTransparentInWindow:(nullable NSWindow *)window;
/* The one which is open, or nil */
+ (nullable _CRPopupSession *)currentSession;

/* Begins a session. One which is open is ended first. nil if there are no popups, the owner is not shown, or the system
   does not give the program the input. The session lives until it has ended; the delegate is not retained. */
+ (nullable instancetype)sessionWithOwner:(NSWindow *)owner delegate:(id<_CRPopupSessionDelegate>)delegate;

@property (nonatomic, readonly, weak, nullable) NSWindow *owner;
@property (nonatomic, readonly, getter=isOpen) BOOL open;
/* The first one first; without what the pieces are shown in */
@property (nonatomic, readonly, copy) NSArray<_CRPopupWindow *> *popups;
/* The title of the popups which are opened from now on. It isn't seen; a screen reader may say it. nil: none. */
@property (nullable, nonatomic, copy) NSString *popupTitle;

/* Opens a popup beside a rectangle of a view, which is in the owner or in an open popup; the popups which were opened from
   that one, or from the owner, are closed first. The size is that of the content view's frame. insets are its margins (the
   shadow), over which the popup neither has the mouse nor needs room. transparent: what the views do not paint is not
   there. nil if it could not be shown. */
- (nullable _CRPopupWindow *)openPopupWithContentView:(NSView *)contentView
                                               insets:(NSEdgeInsets)insets
                                          transparent:(BOOL)transparent
                                           besideRect:(NSRect)rect
                                               ofView:(NSView *)view
                                                 side:(CRPopupSide)side;
/* Another size (with the insets) beside the same rectangle, on the same side. NO where the system cannot do that to a
   popup which is shown: on Wayland one only gets smaller than it was opened, and only one which opened downwards
   and to the right. For one which unfolds shownPart does it everywhere, in every direction. */
- (BOOL)resizePopup:(_CRPopupWindow *)popup toSize:(NSSize)size;
/* How long a popup takes to fade away after it was closed, in seconds. 0 at first: it is gone at once, as is always one
   without hasOpacity, and what shows the pieces. One which fades has no part in the session any more: it gets no input, and
   neither the end of the session nor the next one waits for it. On Wayland it goes when another popup opens. */
@property (nonatomic) NSTimeInterval fadeDuration;
/* Closes it and those opened from it, the last one first. The session stays open, also without popups. */
- (void)closePopup:(_CRPopupWindow *)popup;

/* --- Pieces: more menus over the popup which was opened last, anywhere beside it --- */

/* Whether the session can show them */
@property (nonatomic, readonly) BOOL canShowPieces;
/* Gets ready to show them on that side of a rectangle of a view of the owner (the menu bar) on which the first popup is.
   The popups and the keyboard stay as they are. They close with the popup which was opened last, and before another one
   opens. transparent: as for a popup. NO: they cannot be shown now. */
- (BOOL)openPiecesBesideRect:(NSRect)rect ofView:(NSView *)view transparent:(BOOL)transparent;
/* From -popupSessionDidPlacePieces: on, else empty. All in the coordinates of the pieces: where they can be, and what is
   seen of the popup below them. */
@property (nonatomic, readonly) NSRect piecesArea;
@property (nonatomic, readonly) NSRect lastPopupRect;
/* A rectangle of a view of the owner in these coordinates */
- (NSRect)convertRectToPieces:(NSRect)rect fromView:(NSView *)view;
/* What is shown, a later one above those before. A view which was shown already stays. */
@property (nonatomic, copy) NSArray<_CRPopupPiece *> *pieces;
- (void)closePieces;

/* Gives the input back to the program; the popups stay on the screen (they fade out) until -end, or until another session
   begins. */
- (void)releaseInput;
/* Closes the popups, the last one first, and ends the session */
- (void)end;
/* The same, called for a press in the owner: the owner then gets the press as if no session had been there */
- (void)endAndPassEventOn;

/* Runs the event loop and returns when the session has ended */
- (void)runUntilEnd;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRPOPUPWINDOW_H */
