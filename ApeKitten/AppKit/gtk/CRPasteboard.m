/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The GTK side of the pasteboards (NSPasteboard.m, backend/_crb_pasteboard.h) */

#import "_cr_gtk.h"
#import "../backend/_crb_pasteboard.h"

void _crb_pasteboard_set_text(const char *utf8) {
    _cr_gtk_clipboard_set_text(utf8);
}
