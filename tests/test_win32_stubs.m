/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * STUBS, for the test program on Windows only: what the shared drawing code takes from windows, which the Windows
 * backend does not have yet. Each one goes away with the real implementation.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/_CRWindow.h"

/* STUB: no screen is known, NSScreen keeps its defaults (scale 1) */
BOOL _crb_screen_info(CRWindowPeer window, NSRect *frame, CGFloat *scale) {
    (void)window;
    (void)frame;
    (void)scale;
    return NO;
}

/* STUB: there are no windows */
NSWindow *_CRActiveWindow(void) {
    return nil;
}

#endif /* _WIN32 */
