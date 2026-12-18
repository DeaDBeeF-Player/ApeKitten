/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSTABLEVIEW_H
#define APEKITTEN_APPKIT_NSTABLEVIEW_H

#import <AppKit/NSControl.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSImageView.h>
#import <AppKit/NSPasteboard.h>

@class NSTableView;
@class NSTableColumn;
@class NSOutlineView;

/* Where a drop lands relative to a row: on it, or between it and the one above (row = number of rows: after the last) */
typedef NS_ENUM(NSUInteger, NSTableViewDropOperation) {
    NSTableViewDropOn = 0,
    NSTableViewDropAbove = 1
};

typedef NS_ENUM(NSInteger, NSTableViewDraggingDestinationFeedbackStyle) {
    NSTableViewDraggingDestinationFeedbackStyleNone = -1,
    NSTableViewDraggingDestinationFeedbackStyleRegular = 0,
    NSTableViewDraggingDestinationFeedbackStyleSourceList = 1,
    NSTableViewDraggingDestinationFeedbackStyleGap = 2
};

/* The child index of an outline drop on an item itself */
enum { NSOutlineViewDropOnItemIndex = -1 };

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
/* Dragging out of the table: the writer of a row (modern) or the legacy "write all the rows" */
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView writeRowsWithIndexes:(NSIndexSet *)rowIndexes toPasteboard:(NSPasteboard *)pboard;
- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint forRowIndexes:(NSIndexSet *)rowIndexes;
- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation;
/* Dropping on the table (it must have registered dragged types) */
- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)dropOperation;
- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation;
@end

@protocol NSTableViewDelegate <NSObject>
@optional
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
@end

@interface NSTableView : NSControl <NSDraggingSource, NSDraggingDestination>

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
/* What the drop highlight looks like while a drag is over the table (a validateDrop answer other than None shows it) */
@property (nonatomic, assign) NSTableViewDraggingDestinationFeedbackStyle draggingDestinationFeedbackStyle;
/* From validateDrop: retargets the drop (row == -1 with DropOn: the whole table) */
- (void)setDropRow:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation;
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex;
- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(NSEvent *)event select:(BOOL)select;

@end

@protocol NSOutlineViewDataSource <NSObject>
@optional
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item;
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item;
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)tableColumn byItem:(id)item;
- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)outlineView pasteboardWriterForItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView writeItems:(NSArray *)items toPasteboard:(NSPasteboard *)pasteboard;
- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint forItems:(NSArray *)draggedItems;
- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation;
/* index is the place among the children of item, or NSOutlineViewDropOnItemIndex for a drop on the item itself */
- (NSDragOperation)outlineView:(NSOutlineView *)outlineView validateDrop:(id<NSDraggingInfo>)info proposedItem:(id)item proposedChildIndex:(NSInteger)index;
- (BOOL)outlineView:(NSOutlineView *)outlineView acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index;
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
/* From validateDrop: retargets the drop (item nil: the root; index: NSOutlineViewDropOnItemIndex or a place) */
- (void)setDropItem:(id)item dropChildIndex:(NSInteger)index;

@end

#endif /* APEKITTEN_APPKIT_NSTABLEVIEW_H */
