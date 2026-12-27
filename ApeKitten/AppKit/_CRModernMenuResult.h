/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuResult.h: shows where a search result is, while the menu with the search field stays open: the menu of the
 * bar it is in, each submenu down to the one which has its row, and an arrow beside that row (as on macOS). The menus are
 * the views and layouts of all others (_CRModernMenuView.h), shown as the pieces of a popup session (_CRPopupWindow.h).
 * Which result it is and when, the controller decides. Alternate items, which the search leaves out, don't show in these
 * menus. No toolkit header or type.
 */
#ifndef APEKITTEN_CRMODERNMENURESULT_H
#define APEKITTEN_CRMODERNMENURESULT_H

#import <AppKit/AppKit.h>
#import "_CRMenuSearch.h"
#import "_CRModernMenuView.h"
#import "_CRPopupWindow.h"

NS_ASSUME_NONNULL_BEGIN

/* --- Where the menus are --- */

typedef struct {
    NSRect area;    /* of the screen, on the side of the bar on which the menus open */
    NSRect search;  /* the menu with the field, which nothing may cover */
    NSRect title;   /* of the first menu, in the bar */
    BOOL upwards;   /* the menus stand on the bar */
} _CRModernMenuResultRoom;

/* The places (without shadows) for a menu of the bar and its submenus. sizes: no higher than the area. rows: in each menu
   the row which leads to the next one, or is the result; in the coordinates of the menu. All Y down.
   The first menu is under its title, but beside the search menu: to the left of it if there is room, else to the right. A
   submenu is beside its row as always, on the side which has room; else over its menu, below that row, or above it. It
   covers a row which leads to it only when there is no other place. NO: there is no room. */
extern BOOL _CRModernMenuPlaceResult(_CRModernMenuResultRoom room, const NSSize *sizes, const NSRect *rows, NSUInteger count,
                                     NSRect *frames);

/* --- The arrow --- */

/* Its corners in a rectangle of CR_MM_MARKER_WIDTH x CR_MM_MARKER_HEIGHT; it points to the left. The first one is the tip.
   They are one polygon, although there is a gap between the two arrowheads: a line there and back joins them. */
extern NSArray<NSValue *> *_CRModernMenuMarkerOutline(void);
/* All of its look, into the current context */
extern void _CRModernMenuDrawMarker(void);

/* --- What is shown --- */

@interface _CRModernMenuResult : NSObject

/* layout: makes the layout of the menu with these rows. With a bar from right to left everything is on the other side: the
   places of the menus, and the arrow, which is left of its row and points to the right. */
- (instancetype)initWithSession:(_CRPopupSession *)session
                            bar:(_CRModernMenuBarView *)bar
                    transparent:(BOOL)transparent
                         layout:(_CRModernMenuLayout * (^)(NSMenu *menu, NSArray<_CRModernMenuRow *> *rows))layout
    NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* Shows it instead of the one before. Menus which are open already stay; the delegates of the others hear what they hear
   from any menu. NO: it can't be shown (it isn't in its menu any more, there is no room), and nothing is. */
- (BOOL)showResult:(_CRMenuSearchResult *)result;
- (void)close;
/* The one which is shown, nil for none */
@property (nullable, nonatomic, readonly) _CRMenuSearchResult *result;

/* A menu may have changed: they have the rows of now */
- (void)update;
/* For -popupSessionDidPlacePieces: */
- (void)placed;

/* The mouse in one of the menus. performs: the event is a release which performs a row. The item of that row, to be performed
   after everything is closed; else nil. inItemView: it is on the view of an item (NSMenuItem.view), which is to get the
   event. */
- (nullable NSMenuItem *)mouseEvent:(NSEvent *)event
                            inPiece:(_CRPopupPiece *)piece
                            atPoint:(NSPoint)point
                           performs:(BOOL)performs
                         inItemView:(BOOL *)inItemView;
/* The view of an item has got a press: everything is its own until the release, wherever the pointer is. To be asked before
   anything else is done with an event. */
- (BOOL)itemViewKeepsEvent:(NSEvent *)event;
@property (nonatomic, readonly) BOOL itemViewHasPress;
/* The mouse is somewhere else */
- (void)mouseLeft;

/* What the program may ask (NSMenuItem.highlighted, -[NSMenu cancelTracking]) */
- (BOOL)isItemHighlighted:(NSMenuItem *)item;
- (BOOL)showsMenu:(NSMenu *)menu;

@property (nonatomic, assign) BOOL dark;
/* The item of the bar (of its layout) whose menu is shown, -1 for none */
@property (nonatomic, readonly) NSInteger barItem;
/* The menu of the bar first; empty as long as the place isn't known */
@property (nonatomic, readonly, copy) NSArray<_CRModernMenuView *> *menuViews;
/* The arrow; nil when none is shown (the row is scrolled away) */
@property (nullable, nonatomic, readonly) NSView *markerView;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENURESULT_H */
