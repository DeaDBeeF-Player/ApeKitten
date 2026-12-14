#ifndef CRIOLLO_APPKIT_NSCONTROLSEXTRA_H
#define CRIOLLO_APPKIT_NSCONTROLSEXTRA_H

#import <AppKit/NSControl.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSColor.h>

@interface NSPopUpButton : NSControl
@property (readonly) NSInteger indexOfSelectedItem;
@property (readonly, copy) NSString *titleOfSelectedItem;
@property (readonly) NSInteger numberOfItems;
- (void)addItemWithTitle:(NSString *)title;
- (void)addItemsWithTitles:(NSArray<NSString *> *)itemTitles;
- (void)removeAllItems;
- (void)selectItemAtIndex:(NSInteger)index;
@end

@interface NSTabViewItem : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, strong) NSView *view;
- (instancetype)initWithIdentifier:(NSString *)identifier;
@end

@interface NSTabView : NSView
@property (readonly, copy) NSArray<NSTabViewItem *> *tabViewItems;
@property (readonly, strong) NSTabViewItem *selectedTabViewItem;
- (void)addTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)selectTabViewItemAtIndex:(NSInteger)index;
@end

@interface NSSegmentedControl : NSControl
@property (nonatomic, assign) NSInteger segmentCount;
@property (nonatomic, assign) NSInteger selectedSegment;
- (void)setLabel:(NSString *)label forSegment:(NSInteger)segment;
- (NSString *)labelForSegment:(NSInteger)segment;
@end

@interface NSSearchField : NSTextField
@end

@interface NSColorWell : NSControl
@property (nonatomic, strong) NSColor *color;
@end

@interface NSGridView : NSView
@property (nonatomic, assign) CGFloat rowSpacing;
@property (nonatomic, assign) CGFloat columnSpacing;
+ (instancetype)gridViewWithViews:(NSArray<NSArray<NSView *> *> *)rows;
- (void)addRowWithViews:(NSArray<NSView *> *)views;
@end

@interface NSTextView : NSView
@property (nonatomic, copy) NSString *string;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@end

#endif /* CRIOLLO_APPKIT_NSCONTROLSEXTRA_H */
