/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuLayout.h: where everything is in a menu and in a menu bar which ApeKitten draws itself. No drawing (that is
 * _CRModernMenuView.h), no windows, no events, no clock. The numbers are in _CRModernMenuMetrics.h.
 *
 * The coordinates of a menu are points from its top left corner, the border included, y down; the shadow is outside. The
 * frames of the rows are those of a menu which is not scrolled.
 */
#ifndef APEKITTEN_CRMODERNMENULAYOUT_H
#define APEKITTEN_CRMODERNMENULAYOUT_H

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, _CRModernMenuStyle) {
    /* Rounded corners and a shadow around the menu: needs a window which can be transparent */
    _CRModernMenuStyleShadow = 0,
    /* A rectangle with a border which is clearly visible, every pixel opaque, and nothing outside of it */
    _CRModernMenuStylePlain,
    /* The same with a stronger border, in the colours of a theme with a high contrast (_CRModernMenuContrast.h) */
    _CRModernMenuStyleContrast,
};

/* How wide the border of a menu is */
extern CGFloat _CRModernMenuBorder(_CRModernMenuStyle style);

/* --- Rows --- */

typedef NS_ENUM(NSInteger, _CRModernMenuRowKind) {
    _CRModernMenuRowItem = 0,  /* an item of a menu: a command, or one which opens a submenu */
    _CRModernMenuRowSeparator,
    _CRModernMenuRowView,      /* a view of the caller, for example a search field */
    _CRModernMenuRowText,      /* a title with a path and a shortcut: a search result, or a message */
};

@interface _CRModernMenuRow : NSObject

/* Takes the title, state, shortcut and so on which the item has now. menu: the one it is in. An item with a view
   (NSMenuItem.view) gives a row with this view, in its height, and nothing else. */
+ (instancetype)rowWithItem:(NSMenuItem *)item inMenu:(NSMenu *)menu;
+ (instancetype)separatorRow;
/* The view gets the width of the menu within the border, and this height */
+ (instancetype)rowWithView:(NSView *)view height:(CGFloat)height;
+ (instancetype)rowWithTitle:(NSString *)title
                        path:(nullable NSString *)path
                    shortcut:(nullable NSString *)shortcut
                     enabled:(BOOL)enabled;
/* A search result: one text, of which the title begins at titleStart; before it is what it is in ("UI Layouts > "). The
   ranges (NSRange, UTF-16 units of the text, in order) are drawn bold. When the text is too wide the layout cuts the end
   of what is before the title first ("UI Lay… > Player"), then the title, between the bold ranges. It can be chosen when
   it is disabled too. */
+ (instancetype)rowWithResult:(NSString *)text
                   titleStart:(NSUInteger)titleStart
                   boldRanges:(NSArray<NSValue *> *)ranges
                     shortcut:(nullable NSString *)shortcut
                 opensSubmenu:(BOOL)opensSubmenu
                      enabled:(BOOL)enabled;
/* Free space, which nothing can be done with */
+ (instancetype)spaceRowWithHeight:(CGFloat)height;

/* The rows of a menu, with the separators between its groups. The targets are asked for the state of the items
   (validateMenuItem:), and with askDelegate the delegate of the menu to update it before. contextView: the view a context
   menu is opened on. Submenus are not walked. */
+ (NSArray<_CRModernMenuRow *> *)rowsOfMenu:(NSMenu *)menu
                                contextView:(nullable NSView *)contextView
                                askDelegate:(BOOL)askDelegate;

@property (nonatomic, readonly) _CRModernMenuRowKind kind;
/* What the row performs or opens. May be set for a row with a title and a path; that row keeps its own texts. */
@property (nullable, nonatomic, strong) NSMenuItem *item;
@property (nonatomic, readonly, copy) NSString *title;
@property (nullable, nonatomic, readonly, copy) NSString *path;
@property (nullable, nonatomic, readonly, copy) NSString *shortcut;
@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) NSControlStateValue state;
@property (nonatomic, readonly) BOOL hasSubmenu;
@property (nullable, nonatomic, readonly, strong) NSImage *image;
@property (nullable, nonatomic, readonly, strong) NSView *view;
/* The view is that of the item, which the program has given it: it gets the mouse and the keys as it wants them */
@property (nonatomic, readonly) BOOL hasItemView;
/* Where the view is in the row, y down: all of it, or for an item's view what its autoresizing mask makes of its width */
@property (nonatomic, readonly) NSRect viewFrame;
/* Up and Down stop at it, and the pointer highlights it: an enabled item or text. As in WinUI, where only what can have
   the focus counts, disabled rows are skipped, but not those of rowWithResult: (as on macOS). */
@property (nonatomic, readonly) BOOL selectable;
/* The keyboard stops at it: selectable, and the view of an item (hasItemView) or a view in it can use the keys. macOS never
   stops at an item with a view. */
@property (nonatomic, readonly) BOOL takesKeyboard;
/* YES: its submenu opens with a click or a key only, not because the pointer stays on it */
@property (nonatomic, assign) BOOL opensOnRequest;
/* Whatever the row stands for, for whoever made it */
@property (nullable, nonatomic, strong) id representedObject;
/* The rows which can show in the place of this one while modifier keys are held (_CRMenuAlternates.h), and the Shift and
   Option keys for which this one is an alternate itself. rowsOfMenu: sets both. */
@property (nullable, nonatomic, readonly, copy) NSArray<_CRModernMenuRow *> *alternates;
@property (nonatomic, readonly) NSEventModifierFlags alternateModifiers;

/* Set by the layout */
@property (nonatomic, readonly) NSRect frame;
/* Of a search result: what of its text there is room for, and the bold ranges in that. shownText is nil for all others. */
@property (nullable, nonatomic, readonly, copy) NSString *shownText;
@property (nullable, nonatomic, readonly, copy) NSArray<NSValue *> *shownBoldRanges;
@end

/* --- A menu --- */

typedef struct {
    _CRModernMenuStyle style;
    CGFloat minimumWidth;  /* 0: that of the metrics */
    CGFloat maximumWidth;  /* 0: any; titles which don't fit are cut */
    CGFloat maximumHeight; /* 0: any; else the menu scrolls when it is higher */
} _CRModernMenuOptions;

@interface _CRModernMenuLayout : NSObject

/* The rows belong to the layout from now on: they get their frames */
- (instancetype)initWithRows:(NSArray<_CRModernMenuRow *> *)rows options:(_CRModernMenuOptions)options;
/* For a menu with a font (NSMenu.font), nil: the default. Only its size counts, not its family and weight: everything which
   belongs to the text has the factor below. */
- (instancetype)initWithRows:(NSArray<_CRModernMenuRow *> *)rows
                     options:(_CRModernMenuOptions)options
                        font:(nullable NSFont *)font;

/* The rows are read from right to left. NO at first. The columns below stay the same numbers: they are then distances from
   the right edge of the menu (-mirrored:). */
@property (nonatomic) BOOL rightToLeft;
/* A rectangle of the menu measured from its left edge: where it is in this menu */
- (NSRect)mirrored:(NSRect)rect;

/* The size of the font as a part of that of +menuFontOfSize:0, but not less than CR_MM_FACTOR_MIN. 1: the sizes are those
   of the metrics. */
@property (nonatomic, readonly) CGFloat factor;
/* A distance of the metrics in this menu, in whole points */
- (CGFloat)scaled:(CGFloat)points;

/* The same menu, as wide as it is, with this height: when that is less than it needs, it scrolls */
- (instancetype)layoutWithHeight:(CGFloat)height;

/* Those which show now. An alternate has the frame of the row it stands for; the columns, the width and the heights have
   room for all of them, so that nothing else changes when it shows. */
@property (nonatomic, readonly, copy) NSArray<_CRModernMenuRow *> *rows;
/* Those which show while no modifier key is held */
@property (nonatomic, readonly, copy) NSArray<_CRModernMenuRow *> *baseRows;
/* The keys which make alternates show in this menu, together */
@property (nonatomic, readonly) NSEventModifierFlags alternateModifiers;
/* Puts the alternates into `rows` for which exactly these keys are to be held; all others than Shift and Option are left out
   of account. NO: the rows are the same as before. */
- (BOOL)showAlternatesForModifiers:(NSEventModifierFlags)modifiers;
@property (nonatomic, readonly) _CRModernMenuStyle style;
/* The menu with its border, without the shadow */
@property (nonatomic, readonly) NSSize size;
/* The height at which so many of its first rows show: a maximumHeight for the same rows and font */
- (CGFloat)heightWithRows:(NSInteger)count;

/* Columns: where the check marks, the icons and the titles begin, the right edge of shortcuts and arrows, and the width of
   the widest shortcut (0: there is none) */
@property (nonatomic, readonly) CGFloat checkX;
@property (nonatomic, readonly) CGFloat iconX;
@property (nonatomic, readonly) CGFloat titleX;
@property (nonatomic, readonly) CGFloat trailingX;
@property (nonatomic, readonly) CGFloat shortcutWidth;
/* Where the title (with its path) of the row has to end */
- (CGFloat)titleEndOfRow:(NSInteger)row;
/* The highlight of a row: its frame without the margin */
- (NSRect)highlightOfRow:(NSInteger)row;

/* The row at a point of the menu, disabled ones too; -1 for a separator, the border and everywhere else */
- (NSInteger)rowAtPoint:(NSPoint)point scrollOffset:(CGFloat)offset;
/* The next row for Down (or Up), around the ends; row -1: the first one (the last one). -1 if none takesKeyboard. */
- (NSInteger)rowAfter:(NSInteger)row down:(BOOL)down;

/* Scrolling. The offset is how far the rows are moved up: from 0 to maximumScrollOffset, which is 0 for a menu which has
   room. The rows show in visibleRowsRect. */
@property (nonatomic, readonly) CGFloat maximumScrollOffset;
@property (nonatomic, readonly) NSRect visibleRowsRect;
- (CGFloat)clampedScrollOffset:(CGFloat)offset;
/* The offset after turning the wheel by this many notches (parts of one are fine), positive is down */
- (CGFloat)scrollOffset:(CGFloat)offset byNotches:(CGFloat)notches;
/* The nearest offset at which the whole row shows; at the first and the last one of rowAfter: also what is beyond it */
- (CGFloat)scrollOffset:(CGFloat)offset toShowRow:(NSInteger)row;
/* The mark at the right edge (rightToLeft: the left one) which shows what part of the menu is visible; empty when the menu doesn't scroll */
- (NSRect)scrollBarAtOffset:(CGFloat)offset;
@end

/* What a window has to be larger than its menu on each side, for the shadow and the labels of the access keys. level: 0
   for a menu, 1 for its submenus and so on. All 0 in the plain style. */
extern NSEdgeInsets _CRModernMenuInsets(_CRModernMenuStyle style, NSInteger level);

/* --- The menu bar --- */

@interface _CRModernMenuBarItem : NSObject
/* nil for the item which stands for those that don't fit */
@property (nullable, nonatomic, readonly, strong) NSMenuItem *item;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly) BOOL enabled;
/* In points from the top left corner of the bar, y down */
@property (nonatomic, readonly) NSRect frame;
@end

@interface _CRModernMenuBarLayout : NSObject
/* width: that of the bar; 0 for a bar in which everything fits */
- (instancetype)initWithMenu:(NSMenu *)menu width:(CGFloat)width askDelegate:(BOOL)askDelegate;
/* The same bar with another width, without asking the menu again */
- (instancetype)layoutWithWidth:(CGFloat)width;

/* The items which fit. When some don't, the last one here has no NSMenuItem and stands for them: its menu has the rows
   overflowRows. */
@property (nonatomic, readonly, copy) NSArray<_CRModernMenuBarItem *> *items;
@property (nonatomic, readonly) NSSize size;
- (NSArray<_CRModernMenuRow *> *)overflowRows;
/* The first item is at the right end: the direction of the menu */
@property (nonatomic, readonly) BOOL rightToLeft;

/* The item at a point, -1 for none */
- (NSInteger)itemAtPoint:(NSPoint)point;
/* The next item for Right (or Left; in a bar from right to left the other way round), around the ends, disabled ones skipped;
   item -1: the first one (the last one). -1 if there is none. */
- (NSInteger)itemAfter:(NSInteger)item right:(BOOL)right;
@end

/* --- Animation: pure functions of the time since it began --- */

/* cubic-bezier(0, 0, 0, 1): 0 to 1 for a time from 0 to 1 */
extern double _CRModernMenuCurve(double time);
/* While a menu of this height opens: the height which its border, background and shadow have now */
extern CGFloat _CRModernMenuOpeningHeight(CGFloat height, BOOL submenu, double milliseconds);
/* How far its content still has to move: down for a menu which opens downwards, up for one which opens upwards */
extern CGFloat _CRModernMenuOpeningDistance(CGFloat height, BOOL submenu, double milliseconds);
/* The opacity while it closes */
extern CGFloat _CRModernMenuClosingOpacity(double milliseconds);

/* --- Text --- */

/* The family for all texts of the menus */
extern NSString *_CRModernMenuFontFamily(void);
/* The width of a text of one line */
extern CGFloat _CRModernMenuTextWidth(NSString *text, CGFloat fontSize);
/* The same with the traits of backend/_crb_text.h (CRFontTraits) */
extern CGFloat _CRModernMenuStyledTextWidth(NSString *text, CGFloat fontSize, NSUInteger traits);
/* The titles of the bar have the size and the traits of +[NSFont menuBarFontOfSize:0]: the size as a part of that of
   +menuFontOfSize:0, for which the sizes of the menus are made */
extern CGFloat _CRModernMenuBarFontSize(void);
extern NSUInteger _CRModernMenuBarFontTraits(void);
/* A search result (rowWithResult:) for this width, and the bold ranges in what is given back */
extern NSString *_CRModernMenuFitResult(NSString *text, NSUInteger titleStart, NSArray<NSValue *> *bold, CGFloat width,
                                        NSArray<NSValue *> *_Nonnull __autoreleasing *_Nonnull outBold);
/* The pieces of a text with bold ranges, one after the other */
extern void _CRModernMenuEachRun(NSString *text, NSArray<NSValue *> *_Nullable bold,
                                 void (^block)(NSString *run, BOOL isBold));

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENULAYOUT_H */
