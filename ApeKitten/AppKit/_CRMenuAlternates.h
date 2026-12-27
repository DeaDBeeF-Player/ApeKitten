/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Alternate menu items (NSMenuItem.alternate): which items share one row, and for which modifier keys each one shows.
 *
 * A group is an item and the alternates directly after it with the same key equivalent (or none, like it). An alternate
 * after anything else, also as the first item of a menu or after a separator, is an item like any other. The group shows
 * and hides with its first item. Not internal to one backend: no toolkit types here.
 */
#ifndef APEKITTEN_CRMENUALTERNATES_H
#define APEKITTEN_CRMENUALTERNATES_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* Whether an item belongs to the group of `first`, when only items of that group are between them */
extern BOOL _CRMenuItemIsAlternateOf(NSMenuItem *item, NSMenuItem *_Nullable first);
/* The items which can show in the place of this one, in the order of the menu: those of its group which are not hidden and
   whose modifier keys differ from its own. Empty for an item which is not the first of a group. */
extern NSArray<NSMenuItem *> *_CRMenuItemAlternates(NSMenuItem *first);
/* The keys to hold for an alternate to show: Shift and Option of its mask. Command does not count, as in AppKit, nor does
   Control, which programs have in its place here. Shift is also that of a key equivalent in upper case. */
extern NSEventModifierFlags _CRMenuItemAlternateModifiers(NSMenuItem *item);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMENUALTERNATES_H */
