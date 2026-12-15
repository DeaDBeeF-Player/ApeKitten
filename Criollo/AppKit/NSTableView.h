#ifndef CRIOLLO_APPKIT_NSTABLEVIEW_H
#define CRIOLLO_APPKIT_NSTABLEVIEW_H

#import <AppKit/NSControl.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSImageView.h>

@class NSTableView;
@class NSTableColumn;
@class NSOutlineView;

@interface NSTableColumn : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) CGFloat width;
@property (nonatomic, assign) CGFloat minWidth;
@property (nonatomic, assign) CGFloat maxWidth;
@property (nonatomic, assign) NSUInteger resizingMask;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, strong) id headerCell;
- (instancetype)initWithIdentifier:(NSString *)identifier;
@end

@interface NSTableCellView : NSView
@property (nonatomic, strong) NSTextField *textField;
@property (nonatomic, strong) NSImageView *imageView;
@end

@interface NSTableHeaderView : NSView
@property (nonatomic, weak) NSTableView *tableView;
@end

@protocol NSTableViewDataSource <NSObject>
@optional
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView;
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
@end

@protocol NSTableViewDelegate <NSObject>
@optional
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
@end

@interface NSTableView : NSControl

@property (nonatomic, weak) id<NSTableViewDataSource> dataSource;
@property (nonatomic, weak) id<NSTableViewDelegate> delegate;
@property (nonatomic, assign) SEL doubleAction;
@property (nonatomic, assign) BOOL allowsMultipleSelection;
@property (nonatomic, assign) BOOL allowsColumnReordering;
@property (nonatomic, assign) BOOL allowsColumnResizing;
@property (nonatomic, assign) BOOL allowsEmptySelection;
@property (nonatomic, assign) BOOL usesAlternatingRowBackgroundColors;
@property (nonatomic, assign) NSUInteger columnAutoresizingStyle;
@property (nonatomic, assign) NSSize intercellSpacing;
@property (nonatomic, assign) CGFloat rowHeight;
@property (nonatomic, assign) NSInteger rowSizeStyle;
@property (nonatomic, assign) NSInteger style;
@property (nonatomic, strong) NSTableHeaderView *headerView;
@property (readonly, copy) NSArray<NSTableColumn *> *tableColumns;
@property (readonly) NSInteger numberOfRows;
@property (readonly) NSInteger selectedRow;
@property (readonly) NSInteger clickedRow;
@property (readonly) NSInteger clickedColumn;
@property (readonly, copy) NSIndexSet *selectedRowIndexes;

- (void)addTableColumn:(NSTableColumn *)tableColumn;
- (void)removeTableColumn:(NSTableColumn *)tableColumn;
- (void)reloadData;
- (void)reloadDataForRowIndexes:(NSIndexSet *)rowIndexes columnIndexes:(NSIndexSet *)columnIndexes;
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)deselectAll:(id)sender;
- (void)scrollRowToVisible:(NSInteger)row;
- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner;

@end

@protocol NSOutlineViewDataSource <NSObject>
@optional
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item;
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item;
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)tableColumn byItem:(id)item;
@end

@interface NSOutlineView : NSTableView

@property (nonatomic, weak) id<NSOutlineViewDataSource> outlineDataSource;

- (void)expandItem:(id)item;
- (void)collapseItem:(id)item;
- (BOOL)isItemExpanded:(id)item;

@end

#endif /* CRIOLLO_APPKIT_NSTABLEVIEW_H */
