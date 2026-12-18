/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSCONTROLSEXTRA_H
#define APEKITTEN_APPKIT_NSCONTROLSEXTRA_H

#import <AppKit/NSControl.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSMenu.h>
#import <AppKit/NSContainers.h>

@interface NSPopUpButton : NSControl
@property (nonatomic, assign) BOOL pullsDown;
@property (nonatomic, copy) NSString *title;
@property (readonly, strong) NSMenuItem *selectedItem;
@property (readonly) NSInteger indexOfSelectedItem;
@property (readonly, copy) NSString *titleOfSelectedItem;
@property (readonly) NSInteger numberOfItems;
@property (readonly, copy) NSArray<NSMenuItem *> *itemArray;
- (instancetype)initWithFrame:(NSRect)buttonFrame pullsDown:(BOOL)flag;
- (void)addItemWithTitle:(NSString *)title;
- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles;
- (void)removeAllItems;
- (void)selectItemAtIndex:(NSInteger)index;
- (void)selectItemWithTitle:(NSString *)title;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;
@end

@interface NSTabViewItem : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, strong) NSView *view;
- (instancetype)initWithIdentifier:(NSString *)identifier;
@end

@interface NSTabView : NSView
@property (nonatomic, weak) id delegate;
@property (nonatomic, copy) NSArray<NSTabViewItem *> *tabViewItems;
@property (readonly) NSInteger numberOfTabViewItems;
@property (readonly, strong) NSTabViewItem *selectedTabViewItem;
@property (nonatomic, assign) NSUInteger tabViewBorderType;
@property (nonatomic, assign) NSUInteger tabPosition;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nonatomic, assign) BOOL allowsTruncatedLabels;
- (void)addTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)insertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(NSInteger)index;
- (void)removeTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)selectTabViewItemAtIndex:(NSInteger)index;
- (void)selectTabViewItem:(NSTabViewItem *)tabViewItem;
- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)index;
- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)tabViewItem;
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
                                    target:(id)target
                                    action:(SEL)action;
+ (instancetype)segmentedControlWithLabels:(NSArray<NSString *> *)labels
                              trackingMode:(NSUInteger)trackingMode
                                    target:(id)target
                                    action:(SEL)action;
- (void)setLabel:(NSString *)label forSegment:(NSInteger)segment;
- (NSString *)labelForSegment:(NSInteger)segment;
- (void)setWidth:(CGFloat)width forSegment:(NSInteger)segment;
- (CGFloat)widthForSegment:(NSInteger)segment;
- (void)setToolTip:(NSString *)toolTip forSegment:(NSInteger)segment;
- (void)setImage:(NSImage *)image forSegment:(NSInteger)segment;
- (void)setImageScaling:(NSUInteger)scaling forSegment:(NSInteger)segment;
- (void)setEnabled:(BOOL)flag forSegment:(NSInteger)segment;
@end

@interface NSSearchField : NSTextField
@property (nonatomic, assign) BOOL sendsSearchStringImmediately;
@property (nonatomic, assign) BOOL automaticTextCompletionEnabled;
@end

@interface NSColorWell : NSControl
@property (nonatomic, strong) NSColor *color;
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
- (NSGridColumn *)columnAtIndex:(NSInteger)index;
- (NSGridRow *)rowAtIndex:(NSInteger)index;
- (NSGridCell *)cellForView:(NSView *)view;
@end

@interface NSLayoutManager : NSObject
@property (nonatomic, assign) BOOL allowsNonContiguousLayout;
@end

@interface NSTextView : NSView
@property (nonatomic, copy) NSString *string;
@property (nonatomic, readonly, strong) NSMutableAttributedString *textStorage;
@property (nonatomic, readonly, strong) NSLayoutManager *layoutManager;
@property (nonatomic, assign) NSRange selectedRange;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nonatomic, strong) NSColor *textColor;
@property (nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, strong) NSColor *insertionPointColor;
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
@property (nonatomic, assign) BOOL automaticTextCompletionEnabled;
@property (nonatomic, assign) BOOL allowsCharacterPickerTouchBarItem;
@property (nonatomic, assign) BOOL smartInsertDeleteEnabled;
@property (nonatomic, assign, getter=isContinuousSpellCheckingEnabled) BOOL continuousSpellCheckingEnabled;
@property (nonatomic, assign, getter=isAutomaticQuoteSubstitutionEnabled) BOOL automaticQuoteSubstitutionEnabled;
@property (nonatomic, assign, getter=isAutomaticDashSubstitutionEnabled) BOOL automaticDashSubstitutionEnabled;
@property (nonatomic, assign, getter=isRichText) BOOL richText;
@property (nonatomic, strong) NSFont *font;
+ (NSScrollView *)scrollableTextView;
- (void)scrollRangeToVisible:(NSRange)range;
@end

#endif /* APEKITTEN_APPKIT_NSCONTROLSEXTRA_H */
