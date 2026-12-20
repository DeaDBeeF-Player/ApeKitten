/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The clipboard of the system as a list of formats and their bytes, and nothing else, so that the tests can put a
 * clipboard of their own in its place (CRClipboardSystem.c is the real one). C, without Windows headers.
 */
#ifndef APEKITTEN_APPKIT_CRCLIPBOARD_H
#define APEKITTEN_APPKIT_CRCLIPBOARD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The bytes of one format (a Windows clipboard format identifier) */
typedef struct {
    uint32_t format;
    const void *bytes;
    size_t length;
} _CRClipData;

typedef void (*_CRClipAdd)(uint32_t format, const void *bytes, size_t length, void *context);

/* Empties the clipboard and puts the formats on it; 0: it could not be opened */
int _cr_clipboard_write(const _CRClipData *data, size_t count);
/* Calls add for each of the wanted formats which is there; 0: the clipboard could not be opened */
int _cr_clipboard_read(const uint32_t *formats, size_t count, _CRClipAdd add, void *context);
/* Changes whenever the content of the clipboard does */
unsigned long _cr_clipboard_sequence(void);

#ifdef __cplusplus
}
#endif

#endif /* APEKITTEN_APPKIT_CRCLIPBOARD_H */
