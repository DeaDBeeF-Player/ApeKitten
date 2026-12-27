/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRMenuSearch.h: the search for commands in the menus. No drawing, no window and no toolkit here: what shows the field
 * and the results asks this. The order and the kinds of rows follow the search in the Help menu of macOS.
 *
 *     _CRMenuSearchIndex *index = [[_CRMenuSearchIndex alloc] initWithMenu:NSApp.mainMenu];   when the menu opens
 *     NSArray<_CRMenuSearchResult *> *results = [index resultsForText:field.stringValue];     for each key
 *     if (result.opensSubmenu) submenu = _CRMenuSearchSubmenu(result);                        to open it beside the result
 *     else _CRMenuSearchPerform(result);                                                      after the menu is closed
 */
#ifndef APEKITTEN_CRMENUSEARCH_H
#define APEKITTEN_CRMENUSEARCH_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* A row of the menus which was found. What it says is how the item was when the index was made: it stays valid when the
   item changes, leaves its menu or goes away. When a delegate has filled a menu anew since then (it is asked again when
   the menu opens), the functions below take the new item with the same title and action for the old one, unless there are
   more or fewer of these now. */
@interface _CRMenuSearchResult : NSObject
/* The one which was in the menu when a function below last looked. For its action and its submenu see
   _CRMenuSearchPerform and _CRMenuSearchSubmenu. */
@property (nonatomic, readonly) NSMenuItem *item;
/* As the menu shows it, but without white space at the ends: for an item without a title the one of its submenu */
@property (nonatomic, readonly, copy) NSString *title;
/* The titles of the submenus the item is in, the outer one first, without the menu of the bar: @[ @"UI Layouts" ].
   Empty for an item directly in a menu of the bar. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *path;
/* What is shown for the result: the title, after the one of the nearest submenu if it is in one: "UI Layouts > Simple
   Playlist". It ends with the title, so the title begins at pathText.length - title.length. */
@property (nonatomic, readonly, copy) NSString *pathText;
/* NO: the item is disabled */
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
/* YES: the row is not a command, it opens a submenu */
@property (nonatomic, readonly) BOOL opensSubmenu;
/* The parts of the title which matched, for drawing them bold (NSRange in UTF-16 units, in order, not overlapping).
   Whole characters: "stras" marks "Straß". Empty when all the words were found in the path. */
@property (nonatomic, readonly, copy) NSArray<NSValue *> *titleRanges;
@end

/* No more results than this, as on macOS */
enum { _CRMenuSearchMaximumResults = 10 };

@interface _CRMenuSearchIndex : NSObject
/* Brings every menu up to date as if it opened (menuNeedsUpdate: and validateMenuItem:, but not menuWillOpen:), without
   having the menu bars built again, and remembers its rows, also those which open a submenu. Left out are the menus of
   the bar themselves, NSApp.helpMenu with all in it (its delegate is not asked either), separators, and items which are
   hidden, not available here or without a title. Disabled items are kept. What is in the submenu of a hidden,
   unavailable or disabled item is left out. A menu which is there twice, or in itself, is looked at once.

   To be made once, when the menu with the field opens: before the field has the focus, since items without a target are
   validated by the responder chain, and, if that menu is not NSApp.helpMenu, before its items are read for display,
   since its delegate may replace them here. */
- (instancetype)initWithMenu:(nullable NSMenu *)menu NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* The rows which match the text, in the order of the menus: a row which opens a submenu comes before the rows in it. No
   place of a match in the title is better than another.
   Each word of the text is in the title or in the title of any submenu the row is in, at the beginning of a word there
   ("sim lay" finds UI Layouts > Simple Playlist, "imple" does not), in any order. So a submenu which matches comes with
   the rows in it. The title of the menu of the bar does not count. In scripts without spaces between the words, such as
   Chinese and Japanese, each character may begin one.
   Case and the amount of white space don't matter. Accents neither, which is meant to be different from macOS: there
   "cafe" does not find "Café". Nothing for a text without a word.
   At most _CRMenuSearchMaximumResults. When more rows match, those which come with a submenu that matches are left out
   first, then the last ones. */
- (NSArray<_CRMenuSearchResult *> *)resultsForText:(NSString *)text;
@end

/* Performs the command as a click in its menu does. The item is validated again. NO, and nothing happens, when it opens
   a submenu (now or when the index was made), is disabled or hidden by now or not in its menu any more, or when a menu
   it is in is not, or the main menu is another one. The menu with the results is to be closed before: the action goes to
   the responder chain of the window. */
extern BOOL _CRMenuSearchPerform(_CRMenuSearchResult *result);

/* The submenu which a result with opensSubmenu opens, to be asked for at the moment it is opened: the one the item has
   now, which need not be the one it had. nil when there is nothing to open any more (the item is disabled, hidden or
   removed, see above), and for a command. The menus may have changed since the index was made, so result.item.submenu is
   not enough: it says nothing of all that. What opens the submenu asks its delegate and reads its items as for any other
   menu. */
extern NSMenu *_Nullable _CRMenuSearchSubmenu(_CRMenuSearchResult *result);

/* The items whose submenus lead to the result, that of the bar first: opened one after the other, the last one shows the row
   of result.item. Each is to be asked for when the submenu of the one before is open, since that may have filled it anew.
   nil when the user can't get to its submenu any more. */
extern NSUInteger _CRMenuSearchOwnerCount(_CRMenuSearchResult *result);
extern NSMenuItem *_Nullable _CRMenuSearchOwner(_CRMenuSearchResult *result, NSUInteger index);

/* NO when the user can't get to the result any more (see above); it may be disabled */
extern BOOL _CRMenuSearchIsReachable(_CRMenuSearchResult *result);

/* Whether a title begins with what was typed, compared as the search compares: without case and accents. NO for no text. */
extern BOOL _CRMenuTitleBeginsWith(NSString *title, NSString *typed);

/* What the empty field shows, and what is shown when nothing was found, in the language of the program */
extern NSString *_CRMenuSearchPlaceholder(void);
extern NSString *_CRMenuSearchNoResultsText(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMENUSEARCH_H */
