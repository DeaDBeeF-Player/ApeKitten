/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_alert.h: how the shared code (NSAlert.m) has an alert shown. The backend may use a native dialog of the system
 * or build the alert itself.
 */
#ifndef APEKITTEN_CRB_ALERT_H
#define APEKITTEN_CRB_ALERT_H

#import <Foundation/Foundation.h>
#import <AppKit/NSAlert.h>
#include "CRWindowPeer.h"

NS_ASSUME_NONNULL_BEGIN

/* What an alert shows. Button i answers NSAlertFirstButtonReturn + i. */
@interface _CRAlertSpec : NSObject
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy, nullable) NSString *informative;
@property (nonatomic, assign) BOOL critical; /* only a critical alert has a warning icon */
@property (nonatomic, copy) NSArray<NSString *> *buttons; /* at least one */
/* The button which is highlighted and which Return presses; NSNotFound: none, Return is for the one with the focus */
@property (nonatomic, assign) NSUInteger defaultButton;
/* The indexes of the buttons from the right to the left, or from the top down when they are stacked */
@property (nonatomic, copy) NSArray<NSNumber *> *places;
@property (nonatomic, strong, nullable) NSButton *suppressionButton; /* a checkbox to show, keeps its state */
/* 0: Escape does nothing. The dialog has no close button; a close which comes all the same (the window manager, Alt+F4)
   is the same as Escape. */
@property (nonatomic, assign) NSModalResponse escapeResponse;
@property (nonatomic, assign) NSModalResponse notShownResponse; /* the answer when the dialog cannot be shown */
@end

/* Shows the alert, modal, over parent (NULL or not shown: none) and waits for the answer. NSModalResponseAbort if the
   program was terminated meanwhile. */
extern NSModalResponse _crb_alert_run(_CRAlertSpec *spec, CRWindowPeer _Nullable parent);

/* Puts the alert into an empty window which is then shown as a sheet; panel is that NSWindow (unretained). A button
   (and Escape) ends the sheet of panel.sheetParent with its answer. NO if the toolkit's alert is a dialog of its own
   which cannot be in a window: the alert is then run modal over the parent. */
extern BOOL _crb_alert_fill_window(CRWindowPeer window, _CRAlertSpec *spec, void *panel);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_ALERT_H */
