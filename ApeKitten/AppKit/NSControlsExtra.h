/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCONTROLSEXTRA_H
#define APEKITTEN_APPKIT_NSCONTROLSEXTRA_H

#import <AppKit/NSControl.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSText.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSMenu.h>
#import <AppKit/NSContainers.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSPopUpButton : NSControl
/* A pull-down list, as in AppKit: the button shows the first item (the title) whatever is chosen, a choice of another
   item sends the action and is the selected item until the next one. The list the platform opens still has the first
   item in it; choosing that one does nothing. */
@property (nonatomic, assign) BOOL pullsDown;
/* The first item's title in a pull-down list, the selected item's in a popup list (see -setTitle: in the .m) */
@property (nonatomic, copy) NSString *title;
@property (nullable, readonly, strong) NSMenuItem *selectedItem;
@property (readonly) NSInteger indexOfSelectedItem;
@property (nullable, readonly, copy) NSString *titleOfSelectedItem;
@property (readonly) NSInteger numberOfItems;
@property (readonly, copy) NSArray<NSMenuItem *> *itemArray;
- (instancetype)initWithFrame:(NSRect)buttonFrame pullsDown:(BOOL)flag;
- (void)addItemWithTitle:(NSString *)title;
- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles;
- (void)removeAllItems;
- (void)selectItemAtIndex:(NSInteger)index;
- (void)selectItemWithTitle:(NSString *)title;
- (nullable NSMenuItem *)itemAtIndex:(NSInteger)index;
@end

typedef NS_ENUM(NSUInteger, NSTabViewType) {
    NSTopTabsBezelBorder = 0,
    NSLeftTabsBezelBorder = 1,
    NSBottomTabsBezelBorder = 2,
    NSRightTabsBezelBorder = 3,
    NSNoTabsBezelBorder = 4,
    NSNoTabsLineBorder = 5,
    NSNoTabsNoBorder = 6
} NS_SWIFT_NAME(NSTabView.TabType);

typedef NS_ENUM(NSUInteger, NSTabPosition) {
    NSTabPositionNone = 0,
    NSTabPositionTop = 1,
    NSTabPositionLeft = 2,
    NSTabPositionBottom = 3,
    NSTabPositionRight = 4
} NS_SWIFT_NAME(NSTabView.TabPosition);

typedef NS_ENUM(NSUInteger, NSTabViewBorderType) {
    NSTabViewBorderTypeNone = 0,
    NSTabViewBorderTypeLine = 1,
    NSTabViewBorderTypeBezel = 2
} NS_SWIFT_NAME(NSTabView.TabViewBorderType);

@class NSTabView;
@protocol NSTabViewDelegate;

@interface NSTabViewItem : NSObject
@property (nullable, nonatomic, strong) id identifier;
@property (nonatomic, copy) NSString *label;
@property (nullable, nonatomic, strong) __kindof NSView *view;
@property (nullable, readonly, weak) NSTabView *tabView;
- (instancetype)initWithIdentifier:(nullable id)identifier NS_DESIGNATED_INITIALIZER;
@end

@interface NSTabView : NSView
@property (nullable, nonatomic, weak) id<NSTabViewDelegate> delegate;
@property (nonatomic, copy) NSArray<__kindof NSTabViewItem *> *tabViewItems;
@property (readonly) NSInteger numberOfTabViewItems;
@property (nullable, readonly, strong) NSTabViewItem *selectedTabViewItem;
@property (nonatomic, assign) NSTabViewType tabViewType;
@property (nonatomic, assign) NSTabViewBorderType tabViewBorderType;
@property (nonatomic, assign) NSTabPosition tabPosition;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign) BOOL allowsTruncatedLabels;
@property (nonatomic, readonly) NSSize minimumSize;
@property (nonatomic, readonly) NSRect contentRect;
- (void)addTabViewItem:(NSTabViewItem *)tabViewItem NS_SWIFT_NAME(addTabViewItem(_:));
- (void)insertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(NSInteger)index;
- (void)removeTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)selectTabViewItemAtIndex:(NSInteger)index NS_SWIFT_NAME(selectTabViewItem(at:));
- (void)selectTabViewItem:(nullable NSTabViewItem *)tabViewItem;
- (void)selectTabViewItemWithIdentifier:(id)identifier NS_SWIFT_NAME(selectTabViewItem(withIdentifier:));
- (void)selectFirstTabViewItem:(nullable id)sender;
- (void)selectLastTabViewItem:(nullable id)sender;
- (void)selectNextTabViewItem:(nullable id)sender;
- (void)selectPreviousTabViewItem:(nullable id)sender;
- (nullable NSTabViewItem *)tabViewItemAtPoint:(NSPoint)point;
- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)index;
- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)tabViewItem NS_SWIFT_NAME(indexOfTabViewItem(_:));
- (NSInteger)indexOfTabViewItemWithIdentifier:(id)identifier;
@end

@protocol NSTabViewDelegate <NSObject>
@optional
- (BOOL)tabView:(NSTabView *)tabView shouldSelectTabViewItem:(nullable NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)tabView willSelectTabViewItem:(nullable NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(nullable NSTabViewItem *)tabViewItem;
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabView NS_SWIFT_NAME(tabViewDidChangeNumberOfTabViewItems(_:));
@end

@interface NSSegmentedControl : NSControl
@property (nonatomic, assign) NSInteger segmentCount;
@property (nonatomic, assign) NSInteger selectedSegment;
@property (readonly) NSInteger indexOfSelectedItem;
@property (nonatomic, assign) NSUInteger trackingMode;
@property (nonatomic, assign) NSInteger segmentStyle;
@property (nonatomic, assign) NSInteger segmentDistribution;
+ (instancetype)segmentedControlWithImages:(NSArray<NSImage *> *)images
                              trackingMode:(NSUInteger)trackingMode
                                    target:(nullable id)target
                                    action:(SEL _Nullable)action;
+ (instancetype)segmentedControlWithLabels:(NSArray<NSString *> *)labels
                              trackingMode:(NSUInteger)trackingMode
                                    target:(nullable id)target
                                    action:(SEL _Nullable)action;
- (void)setLabel:(NSString *)label forSegment:(NSInteger)segment;
- (nullable NSString *)labelForSegment:(NSInteger)segment;
- (void)setWidth:(CGFloat)width forSegment:(NSInteger)segment;
- (CGFloat)widthForSegment:(NSInteger)segment;
- (void)setToolTip:(nullable NSString *)toolTip forSegment:(NSInteger)segment;
- (void)setImage:(nullable NSImage *)image forSegment:(NSInteger)segment;
- (void)setImageScaling:(NSUInteger)scaling forSegment:(NSInteger)segment;
- (void)setEnabled:(BOOL)flag forSegment:(NSInteger)segment;
@end

@interface NSSearchField : NSTextField
@property (nonatomic, assign) BOOL sendsSearchStringImmediately;
@property (nonatomic, assign, getter=isAutomaticTextCompletionEnabled) BOOL automaticTextCompletionEnabled;
@end

/* A click makes the well the active one: the shared NSColorPanel opens and changes its colour, until the panel is closed
   or another well is clicked. The action is sent as that of the panel (see there), also with continuous NO. */
@interface NSColorWell : NSControl
@property (nonatomic, strong) NSColor *color;
@property (readonly, getter=isActive) BOOL active;
- (void)activate:(BOOL)exclusive;
- (void)deactivate;
@end

@class NSGridColumn;
@class NSGridRow;
@class NSGridCell;

@interface NSGridView : NSView
@property (nonatomic, assign) CGFloat rowSpacing;
@property (nonatomic, assign) CGFloat columnSpacing;
@property (nonatomic, assign) NSInteger xPlacement;
@property (nonatomic, assign) NSInteger yPlacement;
@property (nonatomic, assign) NSInteger rowAlignment;
@property (nonatomic, readonly) NSInteger numberOfRows;
@property (nonatomic, readonly) NSInteger numberOfColumns;
+ (instancetype)gridViewWithViews:(NSArray<NSArray<NSView *> *> *)rows;
+ (instancetype)gridViewWithNumberOfColumns:(NSInteger)columnCount rows:(NSInteger)rowCount;
- (NSGridRow *)addRowWithViews:(NSArray<NSView *> *)views;
- (NSGridRow *)insertRowAtIndex:(NSInteger)index withViews:(NSArray<NSView *> *)views;
/* The views of a row or column which is removed stay subviews of the grid, which no longer places them */
- (void)removeRowAtIndex:(NSInteger)index;
- (void)removeColumnAtIndex:(NSInteger)index;
- (NSGridColumn *)columnAtIndex:(NSInteger)index;
- (NSGridRow *)rowAtIndex:(NSInteger)index;
- (NSInteger)indexOfColumn:(NSGridColumn *)column;
- (NSInteger)indexOfRow:(NSGridRow *)row;
- (NSGridCell *)cellAtColumnIndex:(NSInteger)columnIndex rowIndex:(NSInteger)rowIndex;
/* The cell of the view or of one which it is in */
- (nullable NSGridCell *)cellForView:(NSView *)view;
@end

@interface NSLayoutManager : NSObject
@property (nonatomic, assign) BOOL allowsNonContiguousLayout;
@end

/* (an NSText, as in AppKit; the properties below are the ones this class backs with its widget) */
@interface NSTextView : NSText
@property (nonatomic, copy) NSString *string;
@property (nullable, nonatomic, readonly, strong) NSMutableAttributedString *textStorage;
@property (nullable, nonatomic, readonly, strong) NSLayoutManager *layoutManager;
@property (nonatomic, assign) NSRange selectedRange;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nullable, nonatomic, strong) NSColor *textColor;
@property (nonatomic, strong) NSColor *backgroundColor;
@property (null_unspecified, nonatomic, strong) NSColor *insertionPointColor;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign, getter=isVerticallyResizable) BOOL verticallyResizable;
@property (nonatomic, assign, getter=isHorizontallyResizable) BOOL horizontallyResizable;
@property (nonatomic, assign) BOOL importsGraphics;
@property (nonatomic, assign) BOOL usesFindPanel;
@property (nonatomic, assign) BOOL usesFindBar;
@property (nonatomic, assign) BOOL usesFontPanel;
@property (nonatomic, assign) BOOL usesRuler;
@property (nonatomic, assign) BOOL allowsUndo;
@property (nonatomic, assign) NSSize textContainerInset;
@property (nonatomic, assign, getter=isAutomaticTextCompletionEnabled) BOOL automaticTextCompletionEnabled;
@property (nonatomic, assign) BOOL allowsCharacterPickerTouchBarItem;
@property (nonatomic, assign) BOOL smartInsertDeleteEnabled;
@property (nonatomic, assign, getter=isContinuousSpellCheckingEnabled) BOOL continuousSpellCheckingEnabled;
@property (nonatomic, assign, getter=isAutomaticQuoteSubstitutionEnabled) BOOL automaticQuoteSubstitutionEnabled;
@property (nonatomic, assign, getter=isAutomaticDashSubstitutionEnabled) BOOL automaticDashSubstitutionEnabled;
@property (nonatomic, assign, getter=isRichText) BOOL richText;
@property (nullable, nonatomic, strong) NSFont *font;
+ (NSScrollView *)scrollableTextView;
- (void)scrollRangeToVisible:(NSRange)range;
- (void)selectAll:(nullable id)sender;
- (void)copy:(nullable id)sender;
- (void)cut:(nullable id)sender;
- (void)paste:(nullable id)sender;
- (void)delete:(nullable id)sender;
@end

/* Implemented on Windows only so far */
@interface NSTextView (NSFindPanel)
- (void)performFindPanelAction:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSCONTROLSEXTRA_H */
