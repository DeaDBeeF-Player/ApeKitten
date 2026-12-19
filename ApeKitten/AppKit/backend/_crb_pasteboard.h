/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_pasteboard.h: what the shared pasteboard code (NSPasteboard.m) asks of the system's clipboard. The pasteboards
 * themselves, their items and types are kept by the shared code; only the text of the general pasteboard goes out to
 * other programs.
 */
#ifndef APEKITTEN_CRB_PASTEBOARD_H
#define APEKITTEN_CRB_PASTEBOARD_H

/* Puts UTF-8 text on the clipboard of the system */
extern void _crb_pasteboard_set_text(const char *_Nonnull utf8);

#endif /* APEKITTEN_CRB_PASTEBOARD_H */
