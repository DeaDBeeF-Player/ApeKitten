/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuSearch.h: the search field in the Help menu of the menus which ApeKitten draws itself, and the rows which
 * that menu shows: its own while the field is empty, else the results (_CRMenuSearch.h). No window, no menu and no toolkit
 * here: _CRModernMenuController.m opens the menu, and shows the rows again when the text has changed.
 *
 * One _CRModernMenuSearch is made each time the menu opens, before the rows of that menu are read and before the field has
 * the focus.
 */
#ifndef APEKITTEN_CRMODERNMENUSEARCH_H
#define APEKITTEN_CRMODERNMENUSEARCH_H

#import <AppKit/AppKit.h>
#import "_CRMenuSearch.h"
#import "_CRModernMenuLayout.h"
#import "backend/CRKey.h"

NS_ASSUME_NONNULL_BEGIN

/* The view of the first row: a text field with a magnifier and a button which empties it. Flipped. */
@interface _CRModernMenuSearchBar : NSView <NSTextFieldDelegate>
/* What has the focus */
@property (nonatomic, readonly, strong) NSTextField *field;
@property (nonatomic, assign) BOOL dark;
/* The theme has other colours now, also when it is as dark as before */
- (void)coloursChanged;
/* The magnifier and the beginning of the text are at the right, the button at the left. NO at first. */
@property (nonatomic, assign) BOOL rightToLeft;
/* An input method shows its text in the field */
@property (nonatomic, assign) BOOL composing;
/* What is to be seen in the empty field, nil when it is not. Drawn here: the field always has the focus, and GTK 3 shows
   the placeholder of a field only without it. */
@property (nullable, nonatomic, readonly) NSString *shownPlaceholder;
/* Told of each change of the text, also by -clear */
@property (nullable, nonatomic, copy) void (^onChange)(void);
- (void)clear;
/* Where the button is; empty while there is no text */
@property (nonatomic, readonly) NSRect clearButtonRect;
@end

@interface _CRModernMenuSearch : NSObject
/* menu: the one with the field. Asks the delegates of all other menus of mainMenu (see _CRMenuSearchIndex). */
- (instancetype)initWithMenu:(NSMenu *)menu mainMenu:(nullable NSMenu *)mainMenu NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly, strong) NSMenu *menu;
@property (nonatomic, readonly, strong) _CRModernMenuSearchBar *bar;
@property (nonatomic, readonly) BOOL hasText;

/* The menu's own rows */
@property (nonatomic, copy) NSArray<_CRModernMenuRow *> *menuRows;
/* What the menu shows now: the field, and below it its own rows, the results (their representedObject is the
   _CRMenuSearchResult), or that there are none */
- (NSArray<_CRModernMenuRow *> *)rows;
/* -rows said last that there are none */
@property (nonatomic, readonly) BOOL foundNothing;

/* As the menu was opened; it keeps its width whatever it shows. 0: not laid out yet. */
@property (nonatomic, assign) CGFloat width;
/* Not 0: the menu keeps this height too, because it could not change it, or would move the field */
@property (nonatomic, assign) CGFloat fixedHeight;
/* The place of its popup is known */
@property (nonatomic, assign) BOOL placed;

/* The menu can need this height for its results */
+ (CGFloat)greatestHeight;
@end

/* The program's Help menu, if it has one */
extern NSMenu *_Nullable _CRModernMenuSearchMenu(void);
/* The modern menus are in use, and that menu is one of the main menu's which can be opened */
extern BOOL _CRModernMenuHasSearch(void);
/* Whether this is the shortcut which opens that menu: Control+Shift+/, on a keyboard layout of another script the key at
   that place. keycode: of the hardware, as the backend gives it. */
extern BOOL _CRModernMenuIsSearchKey(CRKey key, unsigned keycode, NSEventModifierFlags flags);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENUSEARCH_H */
