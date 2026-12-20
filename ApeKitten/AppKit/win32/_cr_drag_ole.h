/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The C interface between CRDrag.m and the COM objects of drag and drop (CRDragOLE.cpp). No Windows header here:
 * `void *` stands for HWND, IDataObject * and IDropSource *.
 */
#ifndef APEKITTEN_APPKIT_CRDRAGOLE_H
#define APEKITTEN_APPKIT_CRDRAGOLE_H

#include "_cr_clipboard.h"

#ifdef __cplusplus
extern "C" {
#endif

/* What the drop target of a window reports. data: the IDataObject; keys: MK_* flags; x, y: screen pixels; allowed and
   the results: DROPEFFECT_* flags. */
typedef struct {
    uint32_t (*enter)(void *hwnd, void *data, uint32_t keys, long x, long y, uint32_t allowed);
    uint32_t (*over)(void *hwnd, uint32_t keys, long x, long y, uint32_t allowed);
    void (*leave)(void *hwnd);
    uint32_t (*drop)(void *hwnd, void *data, uint32_t keys, long x, long y, uint32_t allowed);
} _CRDropCallbacks;

/* Makes the window a drop target; 0: OLE cannot be had on this thread */
int _cr_ole_register(void *hwnd, const _CRDropCallbacks *callbacks);
void _cr_ole_revoke(void *hwnd);

/* An IDataObject which offers the formats (their bytes are copied), with one reference */
void *_cr_ole_data_create(const _CRClipData *data, size_t count);
void _cr_ole_data_release(void *data);
/* Calls add for each of the wanted formats the object has */
void _cr_ole_data_read(void *data, const uint32_t *formats, size_t count, _CRClipAdd add, void *context);

/* What the source of a drag is asked while it goes on. feedback: the effect the pointer is over; it returns 1 if it has
   set the cursor itself. */
typedef struct {
    int (*feedback)(void *context, uint32_t effect);
    void *context;
} _CRDragSourceCallbacks;

/* The drag itself, from its start to the drop: *effect is what was done. Returns DRAGDROP_S_DROP or
   DRAGDROP_S_CANCEL (or a failure). */
long _cr_ole_do_drag(void *data, uint32_t allowed, const _CRDragSourceCallbacks *callbacks, uint32_t *effect);

/* The system's modal loop of a drag (DoDragDrop, only while the left button is down), in a pointer so that the tests,
   which have no button to hold, can put their own in its place. source: the IDropSource. */
typedef long (*_CRDragLoop)(void *data, void *source, uint32_t allowed, uint32_t *effect);
extern _CRDragLoop _cr_win32_drag_loop;

#ifdef __cplusplus
}
#endif

#endif /* APEKITTEN_APPKIT_CRDRAGOLE_H */
