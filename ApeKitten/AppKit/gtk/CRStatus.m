/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Status items on Linux (NSStatusBar.m, backend/_crb_status.h): APEKITTEN STUB, there are none. GTK has no icons in the
   panel of the desktop any more; they would need the StatusNotifierItem protocol over D-Bus. */

#import "../backend/_crb_status.h"

CRStatusPeer _crb_status_create(NSStatusItem *item) {
    (void)item;
    return NULL;
}

/* (never called: there is no peer) */
void _crb_status_destroy(CRStatusPeer peer) { (void)peer; }
void _crb_status_set_image(CRStatusPeer peer, CGImageRef image) { (void)peer; (void)image; }
void _crb_status_set_tooltip(CRStatusPeer peer, NSString *text) { (void)peer; (void)text; }
void _crb_status_set_shown(CRStatusPeer peer, BOOL shown) { (void)peer; (void)shown; }
BOOL _crb_status_is_shown(CRStatusPeer peer) { (void)peer; return NO; }
