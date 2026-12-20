/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRTables.h: what the shared table and outline code (NSTableView.m, NSOutlineView.m) shares between the two and
 * offers to the backend. No toolkit header and no toolkit type here: what the code needs from the toolkit is in
 * backend/_crb_table.h.
 */
#ifndef APEKITTEN_CRTABLES_H
#define APEKITTEN_CRTABLES_H

#import <AppKit/AppKit.h>
#import "_CRView.h"
#import "_CRControls.h"
#import "backend/_crb_table.h"

@interface NSTableView () {
@public
    NSTableHeaderView *_headerView;
    NSMutableArray<NSTableColumn *> *_columns;
    NSMutableArray<NSTableRowView *> *_rowViews;
    /* the width the columns were last fitted to (0: not yet), the one the backend reported since, and the width of the
       scroll view when the table was put in it */
    CGFloat _visibleWidth, _pendingVisibleWidth, _designedClipWidth;
    BOOL _fitScheduled;
    NSMutableArray *_cellFields; /* the text fields of the editable cells of a table without views */
    NSInteger _rowCount;
    BOOL _reloadScheduled;
    BOOL _refreshScheduled;
    NSIndexSet *_pendingSelection;
    NSInteger _anchorRow;                    /* where a selection with shift starts, -1 for none */
    /* drag and drop */
    NSDragOperation _dragMaskLocal, _dragMaskRemote;
    BOOL _dragMaskLocalSet, _dragMaskRemoteSet;
    NSInteger _dropRow;                      /* the target a drop proposes (retargeted by setDropRow:dropOperation:) */
    NSTableViewDropOperation _dropOperation;
    BOOL _dropValidated;                     /* the last draggingUpdated: validated a target */
    NSDragOperation _lastDropOp;
    NSInteger _hlRow;                        /* the row showing the drop feedback, and which one */
    CRTableDrop _hlKind;
    NSInteger _pressRow;                     /* the row a press began on, while it can still start a drag */
}
@end

/* The delegate method which the headers do not declare */
@interface NSObject (CROutlineGroupRows)
- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item;
@end

/* Whether the text field sits in a row whose background is the selection's emphasized colour: the row tells its fields
   (the style which AppKit gives the cell), and the field then shows the selection's text colour where it has a
   label's colour */
@interface NSTextField (CRRowStyle)
- (BOOL)_onEmphasizedBackground;
- (void)_setOnEmphasizedBackground:(BOOL)on;
@end

@interface NSTableView (CRTableRows)
- (NSIndexSet *)_takePendingSelectionAndCancelScheduledReload;
/* The reload which the data source or the delegate being set has scheduled, done now */
- (void)_deferredReload;
- (void)_clearRows;
- (void)_rebuildHeader;
- (void)_columnLayoutChanged;
- (BOOL)_columnsFill;
- (void)_refitColumns;
@end

/* Geometry, as AppKit's (see "Geometry" in NSTableView.m) */
@interface NSTableView (CRTableGeometry)
/* The row view of row r, with the given cell views in the given columns */
- (NSTableRowView *)_newRowViewForRow:(NSInteger)r;
- (CGFloat)_heightOfRow:(NSInteger)r;
/* The style the automatic one stands for */
- (NSInteger)_effectiveStyle;
/* A cell's frame in its row view */
- (NSRect)_cellFrameForColumn:(NSUInteger)column row:(NSInteger)r;
- (void)_layoutRows;
/* The margins of the columns and above and below the rows, the x of a column's cells, and the width of all columns */
- (void)_getMarginsLeft:(CGFloat *)left right:(CGFloat *)right vertical:(CGFloat *)vertical;
- (CGFloat)_xOfColumn:(NSUInteger)column;
- (CGFloat)_columnsWidth;
/* The cell of a table without views which shows a text */
- (NSView *)_newTextCell:(NSString *)text font:(NSFont *)font;
@end

@interface NSTableRowView () {
@public
    __unsafe_unretained NSTableView *_table; /* nil once the row is gone */
    NSInteger _row;
    NSMutableArray<NSView *> *_cells;
    NSMutableArray<NSNumber *> *_cellColumns; /* of each cell */
    BOOL _styleTold;                           /* the cells have heard of a background style */
    NSBackgroundStyle _toldStyle;
}
- (void)_addCell:(NSView *)cell column:(NSUInteger)column;
/* The backend's: the row is selected, and the selection is the emphasized one (the table has the focus, in the key
   window). Tells the cells their background style when it is another than before. */
- (void)_crSetSelected:(BOOL)selected emphasized:(BOOL)emphasized;
@end

/* Drag and drop of a table or an outline (see "Drag and drop" in NSTableView.m). The outline overrides the hooks which
   know about items instead of rows. */
@interface NSTableView (CRDnd)
- (void)_dndPressedAtY:(double)y;
- (void)_dndMovedByX:(double)dx y:(double)dy;
- (NSDraggingSession *)_dndBeginDragForRows:(NSIndexSet *)rows;
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows;
- (id)_dndDataSource;
- (BOOL)_dndHasWriters;
- (id<NSPasteboardWriting>)_dndWriterForRow:(NSInteger)row;
- (BOOL)_dndLegacyWriteRows:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pb;
- (void)_dndSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)p rows:(NSIndexSet *)rows;
- (void)_dndSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op;
- (BOOL)_dndHasDropMethods;
- (void)_dndProposeForRow:(NSInteger)row fraction:(CGFloat)f;
- (NSDragOperation)_dndCallValidate:(id<NSDraggingInfo>)info;
- (BOOL)_dndCallAccept:(id<NSDraggingInfo>)info;
- (void)_dndHighlightProposal;
- (NSDragOperation)_dndUpdate:(id<NSDraggingInfo>)info;
- (void)_dndClear;
- (void)_dndShowRow:(NSInteger)row kind:(CRTableDrop)kind;
@end

/* --- What the peers report and ask (with -_dndPressedAtY: and -_dndMovedByX:y: above) --- */

@interface NSTableView (CRPeerEvents)
/* What row r holds, for 0 <= r < the count given to _crb_table_add_rows */
- (CRTableRow *)_peerRow:(NSInteger)r;
- (void)_peerSelectionChanged;
/* What a click on a row selects, with shift (from the anchor row) and Command (toggle) as AppKit does it */
- (NSIndexSet *)_peerSelectionForClickOnRow:(NSInteger)row modifiers:(NSEventModifierFlags)modifiers;
- (void)_peerApplyClickSelection:(NSIndexSet *)rows;
/* A double click or Return on a row */
- (void)_peerRowActivated;
/* The width the table can be seen in: the scroll view's, else its own */
- (void)_peerVisibleWidthChanged:(CGFloat)width;
@end

/* What the delegate has a say in; the outline overrides these with its own delegate methods */
@interface NSTableView (CRDelegateChoices)
/* The delegate's row view of a row, nil for the table's own */
- (NSTableRowView *)_delegateRowViewForRow:(NSInteger)row;
/* What the delegate makes of the selection which the user proposes */
- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows;
@end

#endif /* APEKITTEN_CRTABLES_H */
