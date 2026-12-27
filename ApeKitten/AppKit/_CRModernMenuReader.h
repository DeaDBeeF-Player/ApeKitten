/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuReader.h: tells a screen reader what is chosen in the menus which ApeKitten draws itself
 * (backend/_crb_accessible.h): the row with its title, shortcut and state, also that of a search result while the search
 * field has the keys, the item of the bar which the keyboard is on, the search field, and once that a search has found nothing.
 * No toolkit header or type.
 *
 * A row is told at once when it was chosen with the keyboard, and with the pointer when that has rested on it for
 * tracker.submenuDelay, so what it only passes over is not told. Changes within one event are told once, after it.
 * Without a reader nothing is done.
 */
#ifndef APEKITTEN_CRMODERNMENUREADER_H
#define APEKITTEN_CRMODERNMENUREADER_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class _CRModernMenuController;

@interface _CRModernMenuReader : NSObject
/* The controller is not retained */
- (instancetype)initWithController:(_CRModernMenuController *)controller NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* Something about the menus or the bar has changed */
- (void)menusChanged;

/* When the row under the pointer is told; negative: none waits. Called then by a timer, or by a test which has its own clock
   (_CRModernMenuClock). */
@property (nonatomic, readonly) NSTimeInterval timerTime;
- (void)timerFired;
@end

/* Whether there is a reader, for a test; NULL: what the system says */
extern BOOL (*_Nullable _CRModernMenuHasReader)(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENUREADER_H */
