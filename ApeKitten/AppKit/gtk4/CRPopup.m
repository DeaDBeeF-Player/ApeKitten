/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRPopup.m (GTK 4): there are no popup windows (backend/_crb_popup.h); the menus are GTK's popovers.
 * APEKITTEN STUB: popup windows with GTK 4 (docs/STUBS.md)
 */

#import "../gtk/_cr_internal_gtk.h"
#import "../backend/_crb_popup.h"

BOOL _crb_popup_available(void) { return NO; }

/* None of these is called */

BOOL _crb_popup_can_be_transparent(CRWindowPeer owner) {
    (void)owner;
    return NO;
}

CRWindowPeer _crb_popup_window_create(void *window, NSSize size, BOOL transparent) {
    (void)window; (void)size; (void)transparent;
    return NULL;
}

BOOL _crb_popup_show(CRWindowPeer popup, CRWindowPeer parent, CRViewPeer parentContent, NSRect rect, CRPopupSide side,
                     NSEdgeInsets insets) {
    (void)popup; (void)parent; (void)parentContent; (void)rect; (void)side; (void)insets;
    return NO;
}

BOOL _crb_popup_resize(CRWindowPeer popup, NSSize size) {
    (void)popup; (void)size;
    return NO;
}

void _crb_popup_hide(CRWindowPeer popup) { (void)popup; }

BOOL _crb_popup_let_go(CRWindowPeer popup) {
    (void)popup;
    return NO;
}

BOOL _crb_popup_has_opacity(CRWindowPeer popup) {
    (void)popup;
    return NO;
}

void _crb_popup_set_opacity(CRWindowPeer popup, CGFloat opacity) { (void)popup; (void)opacity; }
void _crb_popup_set_shown_part(CRWindowPeer popup, NSRect part) { (void)popup; (void)part; }

BOOL _crb_popup_can_lie_over(CRWindowPeer owner) {
    (void)owner;
    return NO;
}

BOOL _crb_popup_show_over(CRWindowPeer popup, CRWindowPeer parent, CRWindowPeer owner, CRViewPeer ownerContent, CGFloat edge,
                          BOOL upwards) {
    (void)popup; (void)parent; (void)owner; (void)ownerContent; (void)edge; (void)upwards;
    return NO;
}

void _crb_popup_set_parts(CRWindowPeer popup, const CRPopupPart *parts, NSUInteger count) {
    (void)popup; (void)parts; (void)count;
}

BOOL _crb_popup_session_begin(CRWindowPeer owner) {
    (void)owner;
    return NO;
}

void _crb_popup_session_end(BOOL passOn) { (void)passOn; }
void _crb_popup_run(void) {}
void _crb_popup_stop(void) {}
