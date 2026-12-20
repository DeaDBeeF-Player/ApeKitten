/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What the pasteboard (CRPasteboard.m) and drag and drop (CRDrag.m) of the Win32 backend share with the rest of it */
#ifndef APEKITTEN_APPKIT_CRWIN32DRAG_H
#define APEKITTEN_APPKIT_CRWIN32DRAG_H

#ifdef _WIN32

#import "../backend/_crb_pasteboard.h"
#import "_cr_drag_ole.h"

/* --- CRPasteboard.m: items as clipboard formats --- */

/* The format which holds all items with all their types, for this and other programs of this library */
uint32_t _cr_win32_private_format(void);
/* The formats of the items: all of them (the private format), their text (CF_UNICODETEXT) and their files (CF_HDROP).
   Returns the data of each format, keyed by the format's number. text, files: NO to leave these out. */
NSDictionary<NSNumber *, NSData *> *_cr_win32_encode_items(NSArray<_CRPasteboardItemData *> *items, BOOL text,
                                                           BOOL files);
/* The items which formats stand for: those of the private one, else one for each file and one for the text */
NSArray<_CRPasteboardItemData *> *_cr_win32_decode_items(NSDictionary<NSNumber *, NSData *> *formats);
/* The formats to ask a data object or the clipboard for; count: 3 */
void _cr_win32_known_formats(uint32_t formats[3]);
/* A _CRClipAdd which collects into a NSMutableDictionary<NSNumber *, NSData *> */
void _cr_win32_collect_format(uint32_t format, const void *bytes, size_t length, void *context);

/* --- CRDrag.m --- */

/* The window is a drop site, until it is revoked (before it is destroyed) */
void _cr_win32_drag_register(void *hwnd);
void _cr_win32_drag_revoke(void *hwnd);
/* The modifier keys as a drag of another program reports them; NO: no drag is being told to a view */
BOOL _cr_win32_drag_modifiers(NSUInteger *flags);

#endif /* _WIN32 */

#endif /* APEKITTEN_APPKIT_CRWIN32DRAG_H */
