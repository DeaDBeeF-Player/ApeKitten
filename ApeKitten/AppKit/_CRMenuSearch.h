/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRMenuSearch.h: the search for commands in the menus. No drawing, no window and no toolkit here: what shows the field
 * and the results asks this.
 *
 *     _CRMenuSearchIndex *index = [[_CRMenuSearchIndex alloc] initWithMenu:NSApp.mainMenu];   when the menu opens
 *     NSArray<_CRMenuSearchResult *> *results = [index resultsForText:field.stringValue];     for each key
 *     _CRMenuSearchPerform(result);                                                           after the menu is closed
 */
#ifndef APEKITTEN_CRMENUSEARCH_H
#define APEKITTEN_CRMENUSEARCH_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* A command which was found. What it says is how the item was when the index was made: it stays valid when the item
   changes, leaves its menu or goes away. */
@interface _CRMenuSearchResult : NSObject
@property (nonatomic, readonly) NSMenuItem *item;
@property (nonatomic, readonly, copy) NSString *title;
/* The titles of the submenus the item is in, the outer one first, without the menu of the bar: @[ @"UI Layouts" ].
   Empty for an item directly in a menu of the bar. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *path;
/* The same with the title, as one text: "UI Layouts > Simple Playlist". It ends with the title, so the title begins at
   pathText.length - title.length. */
@property (nonatomic, readonly, copy) NSString *pathText;
/* NO: the item, or an item whose submenu it is in, is disabled */
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
/* The parts of the title which matched, for drawing them bold (NSRange in UTF-16 units, in order, not overlapping).
   Whole characters: "stras" marks "Straß". Empty when all words are in the path. */
@property (nonatomic, readonly, copy) NSArray<NSValue *> *titleRanges;
@end

@interface _CRMenuSearchIndex : NSObject
/* Brings every menu up to date as if it opened (menuNeedsUpdate: and validateMenuItem:, but not menuWillOpen:), without
   having the menu bars built again, and remembers its commands. Left out are separators, items which are hidden, not
   available here or without a title, and those which only open a submenu, with all in it if they are hidden. Disabled
   items are kept. A menu which is there twice, or in itself, is looked at once.

   To be made once, when the menu with the field opens: before the field has the focus, since items without a target are
   validated by the responder chain, and before the items of that menu are read for display, since its delegate may
   replace them here. */
- (instancetype)initWithMenu:(nullable NSMenu *)menu NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* The commands which have every word of the text in their title or in their path (the menu of the bar included), the best
   ones first. Case, accents and the amount of white space don't matter, a word may be found in the middle of another one.
   Nothing for a text without a word. The order, and the order of the menus among equals:
     1. the title begins with the text
     2. each word of the text begins a word of the title, in any order
     3. the others with at least one word in the title: "file open" finds File > Open
     4. those with all words in the path: "playback" gives everything in the Playback menu, after all commands which are
        called so. They have no titleRanges, so who shows the results can leave them out.
   All of them: how many are shown is up to the caller. */
- (NSArray<_CRMenuSearchResult *> *)resultsForText:(NSString *)text;
@end

/* Performs the command as a click in its menu does. The item is validated again. NO, and nothing happens, when it is
   disabled or hidden by now or not in its menu any more, or when a menu it is in is not, or the main menu is another
   one. The menu with the results is to be closed before: the action goes to the responder chain of the window. */
extern BOOL _CRMenuSearchPerform(_CRMenuSearchResult *result);

/* What the empty field shows, and what is shown when nothing was found, in the language of the program */
extern NSString *_CRMenuSearchPlaceholder(void);
extern NSString *_CRMenuSearchNoResultsText(void);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMENUSEARCH_H */
