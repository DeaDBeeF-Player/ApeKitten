/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRExpansionToolTip.h: the expansion tool tips of labels (NSTextField.allowsExpansionToolTips). When the pointer rests
 * over a label whose text is cut off, the whole text shows over the label, its beginning where that of the label is. No
 * toolkit header or type: the backend shows it (_crb_expansion_tip_show, backend/_crb_view.h).
 *
 * As with tracking areas it does not matter which view a click there would hit: a label whose -hitTest: gives nil has
 * them too.
 */
#ifndef APEKITTEN_CREXPANSIONTOOLTIP_H
#define APEKITTEN_CREXPANSIONTOOLTIP_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* The label may have them from now on. It is not retained. */
extern void _CRExpansionToolTipAddField(NSTextField *field);
/* The pointer is at this point of the window (root: any view in it). Called after the views have been told. */
extern void _CRExpansionToolTipPointerAt(NSView *root, NSPoint point);
/* The pointer is over no view any more */
extern void _CRExpansionToolTipPointerLeft(void);
/* A press or a key: it goes, and does not come again before the pointer has been elsewhere */
extern void _CRExpansionToolTipDismiss(void);
/* The label whose text shows now, or nil */
extern NSTextField *_Nullable _CRExpansionToolTipField(void);
/* How long the pointer has to rest. The tests set it. */
extern NSTimeInterval _CRExpansionToolTipDelay;

/* What the label itself does (NSTextField.m) */
@interface NSTextField (CRExpansionToolTip)
/* Its text does not fit in it, and is not wrapped */
- (BOOL)_textIsCutOff;
/* NO: nothing shows */
- (BOOL)_showExpansionToolTip;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CREXPANSIONTOOLTIP_H */
