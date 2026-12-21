/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_pasteboard.h: what the shared pasteboard code (NSPasteboard.m) asks of the system's clipboard. The pasteboards
 * themselves, their items and types are kept by the shared code.
 *
 * The general pasteboard is the system's clipboard: every change is put there, and what another program has put there
 * is read back (on GTK: text, file lists as text/uri-list and x-special/gnome-copied-files, and a private format which
 * holds everything between programs of this library).
 */
#ifndef APEKITTEN_CRB_PASTEBOARD_H
#define APEKITTEN_CRB_PASTEBOARD_H

#import <AppKit/NSPasteboard.h>

/* An item of a pasteboard: the data of its types */
typedef NSDictionary<NSString *, NSData *> _CRPasteboardItemData;

@interface NSPasteboard (CRBackend)
/* The items as they are now */
- (nonnull NSArray<_CRPasteboardItemData *> *)_crItems;
/* Replaces the content (nothing is told to the system) */
- (void)_crSetItems:(nonnull NSArray<_CRPasteboardItemData *> *)items;
@end

/* Puts the items on the clipboard (no items: the clipboard is emptied when this process holds it) */
extern void _crb_pasteboard_write(NSArray<_CRPasteboardItemData *> *_Nonnull items);
/* nil: the clipboard cannot be read now (or this process holds it, and the pasteboard has its content) */
extern NSArray<_CRPasteboardItemData *> *_Nullable _crb_pasteboard_read(void);
/* Changes whenever the content of the clipboard does */
extern unsigned long _crb_pasteboard_sequence(void);

#endif /* APEKITTEN_CRB_PASTEBOARD_H */
