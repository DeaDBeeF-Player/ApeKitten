/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_x11.h: the part of Xlib's binary interface which the eyedropper uses. The library is neither linked nor are its
 * headers needed for building: the functions are looked up in the libX11 which GTK has loaded, if it has. The names
 * are ours; the test "colorpanel" compares the structures with those of the headers where these are installed.
 */
#ifndef APEKITTEN_CR_X11_H
#define APEKITTEN_CR_X11_H

typedef unsigned long _CRXID;

typedef struct _CRXImage {
    int width, height, xoffset, format;
    char *data;
    int byte_order, bitmap_unit, bitmap_bit_order, bitmap_pad, depth, bytes_per_line, bits_per_pixel;
    unsigned long red_mask, green_mask, blue_mask;
    char *obdata;
    struct {
        void *create_image;
        int (*destroy_image)(struct _CRXImage *);
        void *others[4];
    } f;
} _CRXImage;

typedef struct {
    _CRXID background_pixmap;
    unsigned long background_pixel;
    _CRXID border_pixmap;
    unsigned long border_pixel;
    int bit_gravity, win_gravity, backing_store;
    unsigned long backing_planes, backing_pixel;
    int save_under;
    long event_mask, do_not_propagate_mask;
    int override_redirect;
    _CRXID colormap, cursor;
} _CRXSetWindowAttributes;

typedef struct {
    unsigned long pixel;
    unsigned short red, green, blue;
    char flags, pad;
} _CRXColor;

/* The events of a key, a button and the motion of the pointer are the same up to the state; code: key or button */
typedef struct {
    int type;
    unsigned long serial;
    int send_event;
    void *display;
    _CRXID window, root, subwindow;
    unsigned long time;
    int x, y, x_root, y_root;
    unsigned int state, code;
} _CRXInputEvent;

typedef struct {
    int type;
    unsigned long serial;
    int send_event;
    void *display;
    _CRXID window;
    int x, y, width, height, count;
} _CRXExposeEvent;

typedef union {
    int type;
    _CRXInputEvent input;
    _CRXExposeEvent expose;
    long pad[24];
} _CRXEvent;

enum { _CRXKeyPress = 2, _CRXButtonPress = 4, _CRXButtonRelease = 5, _CRXMotionNotify = 6, _CRXExpose = 12 };
enum {
    _CRXKeyPressMask = 1 << 0,
    _CRXButtonPressMask = 1 << 2,
    _CRXButtonReleaseMask = 1 << 3,
    _CRXPointerMotionMask = 1 << 6,
    _CRXExposureMask = 1 << 15
};
enum { _CRXCWBackPixmap = 1 << 0, _CRXCWOverrideRedirect = 1 << 9, _CRXCWEventMask = 1 << 11, _CRXCWCursor = 1 << 14 };
enum { _CRXZPixmap = 2, _CRXInputOutput = 1, _CRXGrabModeAsync = 1, _CRXGrabSuccess = 0, _CRXKeyEscape = 0xff1b };

/* The functions, X(result, name, arguments) */
#define _CR_X11_FUNCTIONS(X) \
    X(void *, XOpenDisplay, (const char *)) \
    X(int, XCloseDisplay, (void *)) \
    X(int, XConnectionNumber, (void *)) \
    X(int, XDefaultScreen, (void *)) \
    X(int, XDefaultDepth, (void *, int)) \
    X(void *, XDefaultVisual, (void *, int)) \
    X(void *, XDefaultGC, (void *, int)) \
    X(int, XDisplayWidth, (void *, int)) \
    X(int, XDisplayHeight, (void *, int)) \
    X(_CRXID, XRootWindow, (void *, int)) \
    X(_CRXImage *, XGetImage, (void *, _CRXID, int, int, unsigned, unsigned, unsigned long, int)) \
    X(_CRXImage *, XCreateImage, (void *, void *, unsigned, int, int, char *, unsigned, unsigned, int, int)) \
    X(int, XPutImage, (void *, _CRXID, void *, _CRXImage *, int, int, int, int, unsigned, unsigned)) \
    X(_CRXID, XCreateWindow, (void *, _CRXID, int, int, unsigned, unsigned, unsigned, int, unsigned, void *, \
                              unsigned long, _CRXSetWindowAttributes *)) \
    X(int, XDestroyWindow, (void *, _CRXID)) \
    X(int, XMapRaised, (void *, _CRXID)) \
    X(_CRXID, XCreateBitmapFromData, (void *, _CRXID, const char *, unsigned, unsigned)) \
    X(_CRXID, XCreatePixmapCursor, (void *, _CRXID, _CRXID, _CRXColor *, _CRXColor *, unsigned, unsigned)) \
    X(int, XGrabPointer, (void *, _CRXID, int, unsigned, int, int, _CRXID, _CRXID, unsigned long)) \
    X(int, XGrabKeyboard, (void *, _CRXID, int, int, int, unsigned long)) \
    X(int, XQueryPointer, (void *, _CRXID, _CRXID *, _CRXID *, int *, int *, int *, int *, unsigned *)) \
    X(int, XPending, (void *)) \
    X(int, XNextEvent, (void *, _CRXEvent *)) \
    X(unsigned long, XLookupKeysym, (void *, int)) \
    X(int, XSync, (void *, int))

#endif /* APEKITTEN_CR_X11_H */
