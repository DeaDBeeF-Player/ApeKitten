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

NS_ASSUME_NONNULL_BEGIN

@class NSTableView;
@class NSTableColumn;
@class NSOutlineView;
@class NSTableRowView;

extern NSString *const NSOutlineViewItemDidExpandNotification
    NS_SWIFT_NAME(NSOutlineView.itemDidExpandNotification);
extern NSString *const NSOutlineViewItemDidCollapseNotification
    NS_SWIFT_NAME(NSOutlineView.itemDidCollapseNotification);
extern NSString *const NSOutlineViewSelectionDidChangeNotification
    NS_SWIFT_NAME(NSOutlineView.selectionDidChangeNotification);

extern NSString *const NSTableViewSelectionDidChangeNotification
    NS_SWIFT_NAME(NSTableView.selectionDidChangeNotification);
extern NSString *const NSTableViewColumnDidResizeNotification
    NS_SWIFT_NAME(NSTableView.columnDidResizeNotification);
extern NSString *const NSTableViewColumnDidMoveNotification
    NS_SWIFT_NAME(NSTableView.columnDidMoveNotification);

/* Where a drop lands relative to a row: on it, or between it and the one above (row = number of rows: after the last) */
typedef NS_ENUM(NSUInteger, NSTableViewDropOperation) {
    NSTableViewDropOn = 0,
    NSTableViewDropAbove = 1
} NS_SWIFT_NAME(NSTableView.DropOperation);

typedef NS_ENUM(NSInteger, NSTableViewDraggingDestinationFeedbackStyle) {
    NSTableViewDraggingDestinationFeedbackStyleNone = -1,
    NSTableViewDraggingDestinationFeedbackStyleRegular = 0,
    NSTableViewDraggingDestinationFeedbackStyleSourceList = 1,
    NSTableViewDraggingDestinationFeedbackStyleGap = 2
} NS_SWIFT_NAME(NSTableView.DraggingDestinationFeedbackStyle);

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
- (instancetype)initWithIdentifier:(NSString *)identifier NS_DESIGNATED_INITIALIZER;
@end

@interface NSTableCellView : NSView
@property (nullable, nonatomic, strong) NSTextField *textField;
@property (nullable, nonatomic, strong) NSImageView *imageView;
/* Set by the row of the table (NSTableRowView) when its background style changes */
@property (nonatomic, assign) NSBackgroundStyle backgroundStyle;
@end

@interface NSTableHeaderView : NSView
@property (nonatomic, weak) NSTableView *tableView;
@end

@protocol NSTableViewDataSource <NSObject>
@optional
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView;
- (nullable id)tableView:(NSTableView *)tableView objectValueForTableColumn:(nullable NSTableColumn *)tableColumn row:(NSInteger)row;
/* Dragging out of the table: the writer of a row (modern) or the legacy "write all the rows" */
- (nullable id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView writeRowsWithIndexes:(NSIndexSet *)rowIndexes toPasteboard:(NSPasteboard *)pboard;
- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint forRowIndexes:(NSIndexSet *)rowIndexes;
- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation;
/* Dropping on the table (it must have registered dragged types) */
- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)dropOperation;
- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation;
@end

@class NSTextView;

@protocol NSTableViewDelegate <NSObject>
@optional
/* A command of the editor of a cell without a delegate of its own (as for NSTextFieldDelegate) */
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector;
/* The text editing delegate methods of a table without views (its cells are edited by the table, which is their control) */
- (void)controlTextDidBeginEditing:(NSNotification *)obj;
- (void)controlTextDidChange:(NSNotification *)obj;
- (void)controlTextDidEndEditing:(NSNotification *)obj;
- (BOOL)control:(NSControl *)control isValidObject:(id)obj;
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSTextView *)fieldEditor;
/* Before a cell of a table without views is shown (not for tables with views): the cell is the text field which shows
   the value (it has no NSCell of its own), whose formatter, font, colours and so on the delegate may set */
- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(nullable NSTableColumn *)tableColumn
              row:(NSInteger)row;
- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)tableColumn row:(NSInteger)row;
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row;
- (nullable NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row;
- (NSIndexSet *)tableView:(NSTableView *)tableView selectionIndexesForProposedSelection:(NSIndexSet *)proposedSelectionIndexes;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row;
- (void)tableView:(NSTableView *)tableView didClickTableColumn:(NSTableColumn *)tableColumn;
@end

@interface NSTableView : NSControl <NSDraggingSource, NSDraggingDestination>

@property (nonatomic, weak) id<NSTableViewDataSource> dataSource;
@property (nonatomic, weak) id<NSTableViewDelegate> delegate;
@property (nullable, nonatomic, assign) SEL doubleAction;
@property (nonatomic, assign) BOOL allowsMultipleSelection;
/** Not AppKit API. The modifier key that toggles a row on a click (and selects all with the A key when no menu item
    does). Command, as in AppKit; the keys are never mapped by ApeKitten, so a program for a system where another key
    is customary (Control) sets it, once for all tables with +setDefaultToggleSelectionModifierMask: or per table. */
@property (nonatomic, assign) NSEventModifierFlags toggleSelectionModifierMask;
+ (NSEventModifierFlags)defaultToggleSelectionModifierMask; /**< the initial value of new tables */
+ (void)setDefaultToggleSelectionModifierMask:(NSEventModifierFlags)mask;
@property (nonatomic, assign) BOOL allowsColumnReordering;
@property (nonatomic, assign) BOOL allowsColumnResizing;
@property (nonatomic, assign) BOOL allowsColumnSelection;
@property (nonatomic, assign) BOOL allowsEmptySelection;
@property (nonatomic, assign) BOOL usesAlternatingRowBackgroundColors;
@property (nonatomic, assign) BOOL autosaveTableColumns;
@property (nullable, nonatomic, copy) NSString *autosaveName;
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
@property (nullable, nonatomic, strong) NSTableHeaderView *headerView;
@property (readonly, copy) NSArray<NSTableColumn *> *tableColumns;
@property (readonly) NSInteger numberOfRows;
@property (readonly) NSInteger selectedRow;
@property (readonly) NSInteger clickedRow;
@property (readonly) NSInteger clickedColumn;
@property (readonly, copy) NSIndexSet *selectedRowIndexes;

- (void)addTableColumn:(NSTableColumn *)tableColumn;
- (void)removeTableColumn:(NSTableColumn *)tableColumn;
/* Gives the last column what the other ones leave of the visible width */
- (void)sizeLastColumnToFit;
/* A cell's frame in the table's coordinates */
- (NSRect)frameOfCellAtColumn:(NSInteger)column row:(NSInteger)row;
/* The cell view of the delegate, nil if there is none (all rows have their views from -reloadData on) */
- (nullable __kindof NSView *)viewAtColumn:(NSInteger)column row:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary NS_SWIFT_NAME(view(atColumn:row:makeIfNecessary:));
- (void)noteHeightOfRowsWithIndexesChanged:(NSIndexSet *)indexSet;
- (void)reloadData;
- (void)reloadDataForRowIndexes:(NSIndexSet *)rowIndexes columnIndexes:(NSIndexSet *)columnIndexes;
- (void)beginUpdates;
- (void)endUpdates;
- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions;
- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSUInteger)animationOptions;
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)selectRow:(NSInteger)row byExtendingSelection:(BOOL)extend;
- (BOOL)isRowSelected:(NSInteger)row;
- (void)deselectAll:(nullable id)sender;
- (void)scrollRowToVisible:(NSInteger)row;
- (NSInteger)rowForView:(NSView *)view;
- (NSInteger)rowAtPoint:(NSPoint)point;
- (nullable id)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)makeIfNecessary;
- (nullable __kindof NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(nullable id)owner NS_SWIFT_NAME(makeView(withIdentifier:owner:));
- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)isLocal;
/* What the drop highlight looks like while a drag is over the table (a validateDrop answer other than None shows it) */
@property (nonatomic, assign) NSTableViewDraggingDestinationFeedbackStyle draggingDestinationFeedbackStyle;
/* From validateDrop: retargets the drop (row == -1 with DropOn: the whole table) */
- (void)setDropRow:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation;
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex;
- (nullable NSTableColumn *)tableColumnWithIdentifier:(NSString *)identifier;
- (NSInteger)columnWithIdentifier:(NSString *)identifier;
- (void)moveColumn:(NSInteger)oldIndex toColumn:(NSInteger)newIndex;
@property (readonly) NSInteger numberOfColumns;
@property (readonly) NSInteger numberOfSelectedRows;
@property (readonly) NSInteger editedRow;
@property (readonly) NSInteger editedColumn;
- (NSRect)rectOfRow:(NSInteger)row;
- (NSInteger)columnAtPoint:(NSPoint)point;
- (NSInteger)columnForView:(NSView *)view;
- (void)selectAll:(nullable id)sender;
- (void)editColumn:(NSInteger)column row:(NSInteger)row withEvent:(nullable NSEvent *)event select:(BOOL)select;
/* Gives up the edit of a cell (the text is as it was); NO when none is being edited. The caller gives the table the focus. */
- (BOOL)abortEditing;
/* Escape which the editor of a cell and its delegate did not handle: the edit is given up and the table has the focus.
   Without an edit it goes on to the next responder which has it. */
- (void)cancelOperation:(nullable id)sender;

@end

@protocol NSOutlineViewDataSource <NSObject>
@optional
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(nullable id)item;
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(nullable id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item;
- (nullable id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(nullable NSTableColumn *)tableColumn byItem:(nullable id)item;
- (nullable id<NSPasteboardWriting>)outlineView:(NSOutlineView *)outlineView pasteboardWriterForItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView writeItems:(NSArray *)items toPasteboard:(NSPasteboard *)pasteboard;
- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint forItems:(NSArray *)draggedItems;
- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation;
/* index is the place among the children of item, or NSOutlineViewDropOnItemIndex for a drop on the item itself */
- (NSDragOperation)outlineView:(NSOutlineView *)outlineView validateDrop:(id<NSDraggingInfo>)info proposedItem:(nullable id)item proposedChildIndex:(NSInteger)index;
- (BOOL)outlineView:(NSOutlineView *)outlineView acceptDrop:(id<NSDraggingInfo>)info item:(nullable id)item childIndex:(NSInteger)index;
@end

@protocol NSOutlineViewDelegate <NSTableViewDelegate>
@optional
- (nullable NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(nullable NSTableColumn *)tableColumn item:(id)item;
- (void)outlineViewSelectionDidChange:(NSNotification *)notification;
- (BOOL)outlineView:(NSOutlineView *)outlineView shouldSelectItem:(id)item;
- (NSIndexSet *)outlineView:(NSOutlineView *)outlineView selectionIndexesForProposedSelection:(NSIndexSet *)proposedSelectionIndexes;
- (nullable NSTableRowView *)outlineView:(NSOutlineView *)outlineView rowViewForItem:(id)item;
- (void)outlineViewItemDidExpand:(NSNotification *)notification;
- (void)outlineViewItemDidCollapse:(NSNotification *)notification;
- (BOOL)outlineView:(NSOutlineView *)outlineView shouldExpandItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView shouldCollapseItem:(id)item;
- (CGFloat)outlineView:(NSOutlineView *)outlineView heightOfRowByItem:(id)item;
- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item;
@end

@interface NSOutlineView : NSTableView

@property (nonatomic, weak) id<NSOutlineViewDataSource> outlineDataSource;
@property (nonatomic, weak) id<NSOutlineViewDelegate> delegate;
/* As Apple's header: the table's data source, of the outline's type (which does not inherit the table's) */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-property-synthesis"
#pragma clang diagnostic ignored "-Wincompatible-property-type"
@property (nullable, nonatomic, weak) id<NSOutlineViewDataSource> dataSource;
#pragma clang diagnostic pop
@property (nonatomic, weak) NSTableColumn *outlineTableColumn;
@property (nonatomic, assign) CGFloat indentationPerLevel;
@property (nonatomic, assign) BOOL autoresizesOutlineColumn;

- (void)expandItem:(nullable id)item;
- (void)expandItem:(nullable id)item expandChildren:(BOOL)expandChildren;
- (void)collapseItem:(nullable id)item;
- (void)collapseItem:(nullable id)item collapseChildren:(BOOL)collapseChildren;
- (BOOL)isItemExpanded:(nullable id)item;
- (NSInteger)rowForItem:(nullable id)item;
- (nullable id)itemAtRow:(NSInteger)row;
- (nullable id)parentForItem:(nullable id)item;
- (BOOL)isExpandable:(nullable id)item;
/* How deep an item is, as AppKit: 0 for a top level item, -1 for one which is not loaded. A group row counts as a
   level (the children of a group are at level 1, but are not indented further than the group: the indentation of a
   row does not count groups) */
- (NSInteger)levelForItem:(nullable id)item;
- (NSInteger)levelForRow:(NSInteger)row;
/* The place of the disclosure arrow (the outline cell) of a row, in the outline's coordinates; empty for a row without
   one (not expandable, group row) */
- (NSRect)frameOfOutlineCellAtRow:(NSInteger)row;
- (void)reloadItem:(nullable id)item;
/* Asks again for the item (and with reloadChildren: for what is below it); nil is the whole outline */
- (void)reloadItem:(nullable id)item reloadChildren:(BOOL)reloadChildren;
/* From validateDrop: retargets the drop (item nil: the root; index: NSOutlineViewDropOnItemIndex or a place) */
- (void)setDropItem:(nullable id)item dropChildIndex:(NSInteger)index;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSTABLEVIEW_H */
