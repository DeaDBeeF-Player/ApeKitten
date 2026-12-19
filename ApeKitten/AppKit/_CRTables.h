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
    NSMutableArray<NSView *> *_rowViews;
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

@interface NSTableView (CRTableRows)
- (NSIndexSet *)_takePendingSelectionAndCancelScheduledReload;
- (void)_clearRows;
- (void)_rebuildHeader;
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
/* Outline: the disclosure arrow of a row */
- (void)_peerDisclosureClickedForRow:(NSInteger)row;
@end

#endif /* APEKITTEN_CRTABLES_H */
