#ifndef APEKITTEN_APPKIT_NSTABLEVIEW_H
#define APEKITTEN_APPKIT_NSTABLEVIEW_H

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
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
@property (nonatomic, strong) NSCell *headerCell;
@property (nonatomic, strong) NSCell *dataCell;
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
@property (nonatomic, assign) BOOL allowsColumnSelection;
@property (nonatomic, assign) BOOL allowsEmptySelection;
@property (nonatomic, assign) BOOL usesAlternatingRowBackgroundColors;
@property (nonatomic, assign) BOOL autosaveTableColumns;
@property (nonatomic, copy) NSString *autosaveName;
@property (nonatomic, assign) NSUInteger columnAutoresizingStyle;
@property (nonatomic, assign) NSSize intercellSpacing;
@property (nonatomic, assign) CGFloat rowHeight;
@property (nonatomic, assign) NSInteger rowSizeStyle;
@property (nonatomic, assign) NSInteger style;
@property (nonatomic, assign) NSInteger selectionHighlightStyle;
@property (nonatomic, strong) NSColor *gridColor;
@property (nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, assign) BOOL allowsTypeSelect;
@property (nonatomic, assign) BOOL allowsExpansionToolTips;
@property (nonatomic, assign) BOOL floatsGroupRows;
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
- (void)beginUpdates;
- (void)endUpdates;
- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions;
- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions;
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)selectRow:(NSInteger)row byExtendingSelection:(BOOL)extend;
- (BOOL)isRowSelected:(NSInteger)row;
- (void)deselectAll:(id)sender;
- (void)scrollRowToVisible:(NSInteger)row;
- (NSInteger)rowForView:(NSView *)view;
- (NSInteger)rowAtPoint:(NSPoint)point;
- (id)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary;
- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner;
- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)isLocal;
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex;
- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(NSEvent *)event select:(BOOL)select;

@end

@protocol NSOutlineViewDataSource <NSObject>
@optional
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item;
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item;
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)tableColumn byItem:(id)item;
@end

@protocol NSOutlineViewDelegate <NSTableViewDelegate>
@optional
- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item;
- (void)outlineViewSelectionDidChange:(NSNotification *)notification;
- (BOOL)outlineView:(NSOutlineView *)outlineView shouldSelectItem:(id)item;
@end

@interface NSOutlineView : NSTableView

@property (nonatomic, weak) id<NSOutlineViewDataSource> outlineDataSource;
@property (nonatomic, weak) id<NSOutlineViewDelegate> delegate;
@property (nonatomic, weak) NSTableColumn *outlineTableColumn;
@property (nonatomic, assign) CGFloat indentationPerLevel;
@property (nonatomic, assign) BOOL autoresizesOutlineColumn;

- (void)expandItem:(id)item;
- (void)expandItem:(id)item expandChildren:(BOOL)expandChildren;
- (void)collapseItem:(id)item;
- (void)collapseItem:(id)item collapseChildren:(BOOL)collapseChildren;
- (BOOL)isItemExpanded:(id)item;
- (NSInteger)rowForItem:(id)item;
- (id)itemAtRow:(NSInteger)row;
- (id)parentForItem:(id)item;

@end

#endif /* APEKITTEN_APPKIT_NSTABLEVIEW_H */
