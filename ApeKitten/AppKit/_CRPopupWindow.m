/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRPopupWindow.m: the popups of a menu and their session (see the header). The toolkit's part is behind
 * backend/_crb_popup.h.
 *
 * A popup is an NSWindow and no class of its own, because what the views and the code under them ask of their window is
 * spread over all of AppKit: -[NSView window], the backing scale and its changes, the origin of window coordinates (its
 * content view), the first responder, the tracking areas, the hit testing of the input router. With the peer of a popup
 * under it all of that works as it is. (An NSPopover shows its content with the window of its anchor as the host: the
 * points of its events are then those of that window, which on Wayland cannot be told for a popup which has moved.)
 * What an NSWindow is besides that, one of the program's windows, a popup is not: it is not registered (-_crIsListed), so
 * it is in none of NSApp.windows and the lists made from them, never the key or the main window, does not count as an open
 * one, has no menu bar and is not blocked by a modal session; it is shown and hidden by its session, not by -orderFront:.
 */

#import "_CRPopupWindow.h"
#import "_CRAppKitInternal.h"

@interface _CRPopupWindow () {
@public
    __weak _CRPopupSession *_session;
    __weak _CRPopupWindow *_parentPopup;
    BOOL _transparent;
    NSEdgeInsets _insets;
    CRPopupPlacement _placement;
    NSSize _askedSize; /* with the insets */
}
- (instancetype)_initWithSize:(NSSize)size transparent:(BOOL)transparent;
@end

@interface _CRPopupSession () {
@public
    __weak NSWindow *_owner;
    __weak id<_CRPopupSessionDelegate> _delegate;
    NSMutableArray<_CRPopupWindow *> *_popups;
    BOOL _hasInput;
    BOOL _ended;
    BOOL _running;
}
- (void)_endWithReason:(CRPopupEnd)reason passOn:(BOOL)passOn;
@end

/* The session which has the input, and those which have given it back and still show their popups */
static _CRPopupSession *g_session;
static NSMutableArray<_CRPopupSession *> *g_fading;

/* --- The place in an area --- */

#define CR_POPUP_EDGE 3.0 /* measured: a context menu of macOS which has moved up */

static CGFloat _cr_slide(CGFloat start, CGFloat length, CGFloat areaStart, CGFloat areaEnd) {
    return MAX(MIN(start, areaEnd - length), areaStart);
}

NSRect _CRPopupPlaceInArea(NSRect rect, NSSize size, CRPopupSide side, NSRect area, CRPopupPlacement *placement) {
    CGFloat left = NSMinX(area), right = NSMaxX(area), top = NSMinY(area), bottom = NSMaxY(area);
    CGFloat x, y, height;
    memset(placement, 0, sizeof(*placement));
    if (side != CRPopupSideBelow) {
        CGFloat roomRight = right - MAX(NSMaxX(rect), left), roomLeft = MIN(NSMinX(rect), right) - left;
        placement->left = size.width > roomRight && (size.width <= roomLeft || (side == CRPopupSideRight && roomLeft > roomRight));
        x = placement->left ? NSMinX(rect) - size.width : NSMaxX(rect);
        placement->room = bottom - top;
        height = MIN(size.height, placement->room);
        /* A menu at a point which has to move up keeps a little away from the edge, if it can */
        CGFloat end = side == CRPopupSideAtPoint ? MAX(bottom - CR_POPUP_EDGE, top + height) : bottom;
        y = _cr_slide(NSMinY(rect), height, top, end);
    } else {
        x = NSMinX(rect);
        CGFloat start = MIN(MAX(NSMaxY(rect), top), bottom), end = MIN(MAX(NSMinY(rect), top), bottom);
        CGFloat roomBelow = bottom - start, roomAbove = end - top;
        placement->above = size.height > roomBelow && (size.height <= roomAbove || roomAbove > roomBelow);
        placement->room = placement->above ? roomAbove : roomBelow;
        height = MIN(size.height, placement->room);
        y = placement->above ? end - height : start;
    }
    placement->height = height;
    return NSMakeRect(_cr_slide(x, size.width, left, right), y, size.width, height);
}

/* --- The window --- */

@implementation _CRPopupWindow

@synthesize session = _session, parentPopup = _parentPopup, transparent = _transparent, insets = _insets,
            placement = _placement, shownPart = _shownPart;

static BOOL g_newPopupTransparent; /* for -_crCreatePeerOfSize:, which the initializer of NSWindow calls */

- (instancetype)_initWithSize:(NSSize)size transparent:(BOOL)transparent {
    g_newPopupTransparent = transparent;
    self = [super initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                            styleMask:NSWindowStyleMaskBorderless
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (self) {
        _transparent = transparent;
        _askedSize = size;
    }
    return self;
}

- (BOOL)_crIsListed { return NO; }
- (CRWindowPeer)_crCreatePeerOfSize:(NSSize)size {
    return _crb_popup_window_create((__bridge void *)self, size, g_newPopupTransparent);
}
- (BOOL)_crKeepsApplicationOpen { return NO; }
- (BOOL)_crTellsControllers { return NO; }
- (BOOL)_crLeavesPopoversOpen { return YES; }
- (NSWindow *)_crAttachedParent { return _session.owner; }

- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (BOOL)isKeyWindow { return NO; }

/* The session shows it */
- (void)orderFront:(id)sender { (void)sender; }
- (void)orderFrontRegardless {}
- (void)makeKeyAndOrderFront:(id)sender { (void)sender; }
- (void)orderOut:(id)sender {
    (void)sender;
    [_session closePopup:self];
}
- (void)close {
    [_session closePopup:self];
}

- (BOOL)hasOpacity {
    CRWindowPeer peer = [self _windowPeer];
    return peer && _crb_popup_has_opacity(peer);
}

- (void)setAlphaValue:(CGFloat)alphaValue {
    alphaValue = MAX(0.0, MIN(1.0, alphaValue));
    [super setAlphaValue:alphaValue];
    CRWindowPeer peer = [self _windowPeer];
    if (peer) _crb_popup_set_opacity(peer, alphaValue);
}

- (void)setShownPart:(NSRect)part {
    _shownPart = part;
    CRWindowPeer peer = [self _windowPeer];
    if (!peer) return;
    NSView *content = self.contentView;
    if (!NSIsEmptyRect(part) && !content.isFlipped) part.origin.y = content.frame.size.height - NSMaxY(part);
    _crb_popup_set_shown_part(peer, part);
}

@end

void _CRPopupPlaced(void *window, CRPopupPlacement placement) {
    _CRPopupWindow *popup = (__bridge _CRPopupWindow *)window;
    _CRPopupSession *session = popup->_session;
    if (!session) return;
    popup->_placement = placement;
    NSSize size = NSMakeSize(popup->_askedSize.width, placement.height + popup->_insets.top + popup->_insets.bottom);
    popup.contentView.frame = NSMakeRect(0, 0, size.width, size.height);
    [popup _setFrameSize:size];
    if (!NSIsEmptyRect(popup.shownPart)) popup.shownPart = popup.shownPart; /* (from the top now) */
    id<_CRPopupSessionDelegate> delegate = session->_delegate;
    if ([delegate respondsToSelector:@selector(popupSession:didPlacePopup:)]) {
        [delegate popupSession:session didPlacePopup:popup];
    }
}

void _CRPopupComposing(BOOL composing) {
    _CRPopupSession *session = g_session;
    id<_CRPopupSessionDelegate> delegate = session ? session->_delegate : nil;
    if ([delegate respondsToSelector:@selector(popupSession:isComposing:)]) {
        [delegate popupSession:session isComposing:composing];
    }
}

/* --- The session --- */

@implementation _CRPopupSession

@synthesize owner = _owner;

+ (BOOL)isAvailable { return _crb_popup_available(); }

+ (BOOL)canBeTransparentInWindow:(NSWindow *)window {
    return _crb_popup_available() && _crb_popup_can_be_transparent(window ? [window _windowPeer] : NULL);
}

+ (_CRPopupSession *)currentSession { return g_session; }

+ (instancetype)sessionWithOwner:(NSWindow *)owner delegate:(id<_CRPopupSessionDelegate>)delegate {
    if (!_crb_popup_available() || ![owner _windowPeer] || !owner.isVisible) return nil;
    [g_session end];
    for (_CRPopupSession *old in [g_fading copy]) [old end];
    if (g_session) return nil; /* (the delegate of the old one has begun another one) */
    _CRPopupSession *session = [[self alloc] init];
    session->_owner = owner;
    session->_delegate = delegate;
    session->_popups = [NSMutableArray array];
    if (!_crb_popup_session_begin([owner _windowPeer])) return nil;
    session->_hasInput = YES;
    g_session = session;
    return session;
}

- (BOOL)isOpen { return _hasInput; }
- (NSArray<_CRPopupWindow *> *)popups { return [_popups copy]; }

/* Those from this one on; they are closed the last one first */
- (void)_closePopupsFrom:(NSUInteger)first {
    while (_popups.count > first) {
        _CRPopupWindow *popup = _popups.lastObject;
        [_popups removeLastObject];
        popup->_session = nil;
        CRWindowPeer peer = [popup _windowPeer];
        if (peer) _crb_popup_hide(peer);
        /* an event of one of its views may be what closes it: it goes when that is over */
        _crb_app_perform_when_idle(^{
            (void)popup;
        });
    }
}

- (_CRPopupWindow *)openPopupWithContentView:(NSView *)contentView
                                      insets:(NSEdgeInsets)insets
                                 transparent:(BOOL)transparent
                                  besideRect:(NSRect)rect
                                      ofView:(NSView *)view
                                        side:(CRPopupSide)side {
    NSWindow *parent = view.window, *owner = _owner;
    if (!_hasInput || !contentView || !parent || !owner) return nil;
    NSUInteger level = 0;
    if (parent != owner) {
        NSUInteger index = [parent isKindOfClass:[_CRPopupWindow class]]
                               ? [_popups indexOfObject:(_CRPopupWindow *)parent] : NSNotFound;
        if (index == NSNotFound) return nil;
        level = index + 1;
    }
    [self _closePopupsFrom:level];

    NSSize size = contentView.frame.size;
    _CRPopupWindow *popup = [[_CRPopupWindow alloc] _initWithSize:size transparent:transparent];
    if (![popup _windowPeer]) return nil;
    popup->_session = self;
    popup->_parentPopup = level > 0 ? (_CRPopupWindow *)parent : nil;
    popup->_insets = insets;
    popup.contentView = contentView;
    contentView.frame = NSMakeRect(0, 0, size.width, size.height);
    [_popups addObject:popup];
    NSView *parentContent = parent.contentView;
    BOOL shown = _crb_popup_show([popup _windowPeer], [parent _windowPeer], parentContent ? [parentContent _peer] : NULL,
                                 [view convertRect:rect toView:nil], side, insets);
    NSUInteger index = [_popups indexOfObject:popup];
    if (index == NSNotFound) return nil; /* (the delegate has closed it, or the session has ended) */
    if (shown) return popup;
    [self _closePopupsFrom:index];
    return nil;
}

- (BOOL)resizePopup:(_CRPopupWindow *)popup toSize:(NSSize)size {
    if (popup->_session != self || ![popup _windowPeer]) return NO;
    NSSize old = popup->_askedSize;
    popup->_askedSize = size;
    if (_crb_popup_resize([popup _windowPeer], size)) return YES;
    popup->_askedSize = old;
    return NO;
}

- (void)closePopup:(_CRPopupWindow *)popup {
    NSUInteger index = popup ? [_popups indexOfObject:popup] : NSNotFound;
    if (index != NSNotFound) [self _closePopupsFrom:index];
}

- (void)_giveInputBack:(BOOL)passOn {
    if (!_hasInput) return;
    _hasInput = NO;
    _crb_popup_session_end(passOn);
    if (g_session == self) g_session = nil;
}

- (void)releaseInput {
    if (!_hasInput) return;
    if (!g_fading) g_fading = [NSMutableArray array];
    [g_fading addObject:self];
    [self _giveInputBack:NO];
}

- (void)_endWithReason:(CRPopupEnd)reason passOn:(BOOL)passOn {
    if (_ended) return;
    _ended = YES;
    _CRPopupSession *kept = self; /* (g_session or g_fading may have had the last reference) */
    [self _closePopupsFrom:0];
    [self _giveInputBack:passOn];
    [g_fading removeObject:kept];
    if (_running) _crb_popup_stop();
    [_delegate popupSession:kept didEnd:reason];
}

- (void)end {
    [self _endWithReason:CRPopupEndByProgram passOn:NO];
}

- (void)endAndPassEventOn {
    [self _endWithReason:CRPopupEndByProgram passOn:YES];
}

- (void)runUntilEnd {
    if (_ended || _running) return;
    _running = YES;
    _crb_popup_run();
    _running = NO;
    [self _endWithReason:CRPopupEndTerminated passOn:NO];
}

@end

void _CRPopupSessionBroken(CRPopupEnd reason) {
    [g_session _endWithReason:reason passOn:NO];
}

/* --- The input --- */

BOOL _CRPopupMouseInput(const CRPopupMouse *mouse) {
    _CRPopupSession *session = g_session;
    if (!session) return NO;
    NSEvent *event;
    if (mouse->type == NSEventTypeScrollWheel) {
        event = _CRMakeScrollEvent(mouse->dx, mouse->dy);
    } else {
        event = [[NSEvent alloc] init];
        event.type = mouse->type;
        if (mouse->type != NSEventTypeMouseMoved) {
            event.buttonNumber = _CRButtonNumber(mouse->button);
            event.clickCount = 1;
        }
    }
    NSWindow *window = (__bridge NSWindow *)mouse->window;
    event.window = window;
    event.locationInWindow = mouse->point;
    event.modifierFlags = mouse->flags;
    NSEvent *previous = _CRSetCurrentEvent(event);
    BOOL taken = [session->_delegate popupSession:session
                                       mouseEvent:event
                                          atPlace:mouse->place
                                            popup:mouse->place == CRPopupPlacePopup ? (_CRPopupWindow *)window : nil];
    _CRSetCurrentEvent(previous);
    return taken;
}

BOOL _CRPopupKeyInput(BOOL press, CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    _CRPopupSession *session = g_session;
    if (!session) return NO;
    NSEvent *event = _CRKeyModifierFlag(key) ? _CRMakeFlagsEvent(key, keycode, flags, press)
                                             : _CRMakeKeyEvent(press ? NSEventTypeKeyDown : NSEventTypeKeyUp, key, keycode, flags);
    if (!event) return NO;
    event.window = session->_owner;
    NSEvent *previous = _CRSetCurrentEvent(event);
    BOOL taken = [session->_delegate popupSession:session keyEvent:event];
    _CRSetCurrentEvent(previous);
    return taken;
}
