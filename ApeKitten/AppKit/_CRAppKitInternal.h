/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRAppKitInternal.h: all the internals of the shared AppKit code at once. No toolkit header and no toolkit type here;
 * a backend has its own header for what it declares about itself (gtk/_cr_internal_gtk.h).
 *
 * The event being handled (_CRCurrentEvent, _CRSetCurrentEvent) is in _CREvents.h, the view itself (the tree,
 * coordinates) in _CRView.h.
 */
#ifndef APEKITTEN_APPKIT_INTERNAL_H
#define APEKITTEN_APPKIT_INTERNAL_H

#import <AppKit/AppKit.h>
#import "_CREvents.h"
#import "_CRViewLayout.h"
#import "_CRDrawing.h"
#import "_CRView.h"
#import "_CRWindow.h"
#import "_CRControls.h"

#endif /* APEKITTEN_APPKIT_INTERNAL_H */
