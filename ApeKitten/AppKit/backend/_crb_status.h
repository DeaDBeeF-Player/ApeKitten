/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_status.h: what the shared code of status items (NSStatusBar.m) asks of the system, and what a backend tells it.
 */
#ifndef APEKITTEN_CRB_STATUS_H
#define APEKITTEN_CRB_STATUS_H

#import <AppKit/NSEvent.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@class NSMenu, NSStatusItem;

typedef struct _CRStatusPeerStruct *CRStatusPeer;

/* A new peer, which shows nothing yet; NULL if the system has no place for status items. The item is not retained. */
extern CRStatusPeer _Nullable _crb_status_create(NSStatusItem *_Nonnull item);
/* The icon goes away, and the peer with it */
extern void _crb_status_destroy(CRStatusPeer _Nonnull peer);
/* image: NULL for the icon of the program; used until the next call */
extern void _crb_status_set_image(CRStatusPeer _Nonnull peer, CGImageRef _Nullable image);
extern void _crb_status_set_tooltip(CRStatusPeer _Nonnull peer, NSString *_Nullable text);
/* Wanted or not. The backend shows a wanted item again when the system has lost it. */
extern void _crb_status_set_shown(CRStatusPeer _Nonnull peer, BOOL shown);
/* The icon is really there now */
extern BOOL _crb_status_is_shown(CRStatusPeer _Nonnull peer);

/* --- From the backend --- */

/* A click with a button (CRButton numbers: 1, 2 the middle one). NO: the button has no action for it. */
extern BOOL _CRStatusItemClicked(NSStatusItem *_Nonnull item, unsigned button, int clicks, NSEventModifierFlags flags);
/* The menu to be opened, nil if there is none */
extern NSMenu *_Nullable _CRStatusItemMenu(NSStatusItem *_Nonnull item);

/* The program ends: no icon stays */
extern void _CRStatusItemsRemoveAll(void);

#endif /* APEKITTEN_CRB_STATUS_H */
