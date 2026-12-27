/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRModernMenuView.h: the views which draw a menu and a menu bar of ApeKitten's own, from a layout
 * (_CRModernMenuLayout.h) and a state which whoever runs the menu sets. They don't handle events. A change of the state
 * invalidates only what looks different.
 */
#ifndef APEKITTEN_CRMODERNMENUVIEW_H
#define APEKITTEN_CRMODERNMENUVIEW_H

#import <AppKit/AppKit.h>
#import "_CRModernMenuLayout.h"

NS_ASSUME_NONNULL_BEGIN

/* A menu with its shadow. The view is larger than the menu by its insets, and flipped. In the shadow style what is outside
   of the menu is transparent or translucent: the surface has to be cleared before the view draws. In the plain style every
   pixel of the view is drawn, and opaque, at every moment.
   The view of a row lies in a view of its own in this one, which cuts it while the menu scrolls or opens. */
@interface _CRModernMenuView : NSView

/* level: 0 for a menu, 1 for its submenus and so on (the shadow gets larger). The view gets the size it needs. */
- (instancetype)initWithMenuLayout:(_CRModernMenuLayout *)layout level:(NSInteger)level;

/* Another layout: the state of the rows (highlight, open, focus, access keys, scroll offset) begins anew, and the view gets
   the size for it. The style is that of the layout. */
@property (nonatomic, strong) _CRModernMenuLayout *menuLayout;
/* The same layout has other rows in the same places (-showAlternatesForModifiers:): the state stays */
- (void)rowsChanged;
/* The menu is closed: the views of the rows leave it, and are in no window */
- (void)giveViewsBack;
@property (nonatomic, readonly) NSInteger level;
@property (nonatomic, readonly) NSEdgeInsets insets;
@property (nonatomic, assign) BOOL dark;

/* Rows, -1 for none */
@property (nonatomic, assign) NSInteger highlightedRow; /* with the pointer, or chosen with the keyboard */
@property (nonatomic, assign) NSInteger openRow;        /* its submenu is open: looks as if the pointer were on it */
@property (nonatomic, assign) NSInteger focusedRow;     /* chosen with the keyboard, looks as the highlighted one */
/* When this one is any of the three, it has the colours of a selection in a view without the focus: the keyboard is not in
   this menu. (A theme with a high contrast has no such colours.) */
@property (nonatomic, assign) NSInteger inactiveRow;
/* The mouse button is held on the highlighted row, which looks the same then */
@property (nonatomic, assign) BOOL pressed;

/* The access key of each row, "" for none; shown before the rows (left of them, or right in a menu from right to left). nil:
   not shown. */
@property (nullable, nonatomic, copy) NSArray<NSString *> *accessKeys;

@property (nonatomic, assign) CGFloat scrollOffset; /* kept within what the layout allows */

/* While the menu opens: the height of now (_CRModernMenuOpeningHeight). Border, background and shadow are drawn for it, and
   the content is moved so that its edge is that of the border, and cut at the edge which stands still. In the plain style
   the menu itself has its full size at once, and only the content moves. 0, or the height of the menu: open. Another layout
   sets it to 0. */
@property (nonatomic, assign) CGFloat visibleHeight;
/* The menu opens: it has the first height until it is drawn, and only then the animation begins, so that it doesn't jump
   when the drawing takes long. Nothing happens to a view which was drawn before. */
- (void)openFromHeight:(CGFloat)height;
/* Ends that where it is */
- (void)stopOpening;
/* The lower edge stands still, not the upper one */
@property (nonatomic, assign) BOOL opensUpwards;

/* The menu within the view, as it is when it's open; what the row covers in the view now, and when the menu is open; the row
   at a point of the view (-1: none) */
@property (nonatomic, readonly) NSRect menuRect;
- (NSRect)rectOfRow:(NSInteger)row;
- (NSRect)openRectOfRow:(NSInteger)row;
- (NSInteger)rowAtPoint:(NSPoint)point;

/* What -drawRect: does, into any context whose y axis points down, with the origin at the top left corner of the view. It
   draws within dirtyRect only. */
- (void)drawInContext:(CGContextRef)context dirtyRect:(NSRect)dirtyRect;
@end

/* A menu bar; flipped. */
@interface _CRModernMenuBarView : NSView

- (instancetype)initWithBarLayout:(_CRModernMenuBarLayout *)layout;

/* Another layout: the state of the items begins anew, unless it has the same items (the bar got another width) */
@property (nonatomic, strong) _CRModernMenuBarLayout *barLayout;
@property (nonatomic, assign) BOOL dark;
/* NO: only the items are drawn, over what is there. YES at first. */
@property (nonatomic, assign) BOOL drawsBackground;

/* Items, -1 for none. highlightedItem is the one with the pointer, openItem the one whose menu is open; both may be the same:
     only highlighted              the highlight, or the weaker one while pressed
     highlighted and open          the highlight, pressed or not
     only open                     a weaker highlight: the pointer is in the menu, or somewhere else
   A disabled item has none. focusedItem gets the focus frame, whatever the others are. */
@property (nonatomic, assign) NSInteger highlightedItem;
@property (nonatomic, assign) NSInteger openItem;
/* One more item which looks open: its menu shows a search result, while openItem is the menu with the results */
@property (nonatomic, assign) NSInteger resultItem;
@property (nonatomic, assign) NSInteger focusedItem;
@property (nonatomic, assign) BOOL pressed; /* the button is held on the highlighted item */

/* The access key of each item, "" for none: the first such letter of the title is underlined, in upper or lower case (a
   key which isn't in the title is not shown). nil: not shown. */
@property (nullable, nonatomic, copy) NSArray<NSString *> *accessKeys;

- (void)drawInContext:(CGContextRef)context dirtyRect:(NSRect)dirtyRect;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMODERNMENUVIEW_H */
