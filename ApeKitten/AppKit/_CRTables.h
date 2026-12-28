/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRTables.h: what the shared table and outline code (NSTableView.m, _CRTableRows.m, NSOutlineView.m) shares. The table
 * is made of ordinary views and nothing else: rows are NSTableRowViews (only those which show exist), cells are the
 * delegate's views or text fields, the header is a view. No toolkit type here. The rows are the table's own machinery
 * (_CRTableRows.m) on a *row model*: the plain list is the table's (NSTableView.m), the tree is the outline's.
 */
#ifndef APEKITTEN_CRTABLES_H
#define APEKITTEN_CRTABLES_H

#import <AppKit/AppKit.h>
#import "_CRView.h"
#import "_CRControls.h"

/* A row which has a view */
@interface _CRLiveRow : NSObject {
@public
    NSInteger row;
    NSTableRowView *view;
    BOOL ownView; /* made here, so that it can be reused (not the delegate's) */
}
@end

/* How far the pointer goes before a press becomes a drag */
#define CR_TABLE_DRAG_DISTANCE 6.0
/* The height of a header which was made without a frame */
#define CR_TABLE_HEADER_HEIGHT 28.0

/* What a drop looks like while it is proposed */
typedef NS_ENUM(int, CRTableDrop) {
    CRTableDropNone = 0,
    CRTableDropOnRow = 1,
    CRTableDropAboveRow = 2,
    CRTableDropBelowRow = 3,
    CRTableDropWholeTable = 4
};

@interface NSTableView () {
@public
    NSTableHeaderView *_headerView;
    NSMutableArray<NSTableColumn *> *_columns;
    /* the width the columns were last fitted to (0: not yet), the one reported since, and the width of the scroll view
       when the table was put in it */
    CGFloat _visibleWidth, _pendingVisibleWidth, _designedClipWidth;
    BOOL _fitScheduled;

    /* the plain list model */
    NSInteger _rowCount;
    CGFloat *_offsets;     /* prefix sums of the row heights (count + 1), NULL: every row is _fixedHeight */
    CGFloat _fixedHeight;
    NSMutableIndexSet *_newRows; /* rows which came and whose heights the delegate has not been asked for yet */
    NSMutableIndexSet *_selected;
    NSInteger _leadRow;    /* the row most recently selected, -1 for none */

    BOOL _reloadScheduled;
    NSIndexSet *_pendingSelection;
    NSInteger _anchorRow;  /* where a selection with shift starts, -1 for none */

    /* rows which have views */
    NSMutableArray<_CRLiveRow *> *_live; /* in row order */
    NSInteger _liveFirst;                /* the row of _live[0] */
    NSMutableDictionary<NSString *, NSMutableArray<NSView *> *> *_cellQueue;
    NSMutableArray<NSTableRowView *> *_rowQueue;
    BOOL _loaded;        /* the model has been loaded */
    BOOL _rowsStale;     /* the rows which have views have to be made again */
    BOOL _updateScheduled;
    NSInteger _updatesDepth; /* beginUpdates calls without their endUpdates */
    BOOL _updatesDirty;      /* the size and the picture are to be brought up to date at the last endUpdates */
    BOOL _rowsChanging;      /* rows came, went or moved since beginUpdates: the data may not have followed yet */
    BOOL _liveHasGaps;       /* _live is not one run of rows: those which came between them have no views yet */
    BOOL _selectionLost;     /* a selected row went, which is told at the last endUpdates */
    BOOL _syncing;
    NSSize _syncedSize, _syncedIntrinsicSize; /* the sizes which the layout was last asked for */
    BOOL _emphasizedNow;
    BOOL _resigning;
    BOOL _focusFromPointer;      /* a click brought the focus here, and no key was pressed since: no mark of the focus */
    NSRect _drawnFocusMark;      /* where that mark was drawn last, empty: nowhere */
    CGFloat _focusMarkReach;     /* ... and how many points from its edges it reached inside */
    NSInteger _clickedRow, _clickedColumn;
    NSIndexSet *_contextRows;    /* the rows outlined while a context menu is open, nil for none */
    BOOL _contextActive;         /* the table was active (emphasized) when the menu opened: the look is chosen then */
    __weak NSView *_observedClip;
    __weak NSScrollView *_observedScroll;
    __weak NSWindow *_observedWindow;

    /* the mouse */
    NSPoint _pressPoint;          /* a press which may become a drag */
    NSInteger _pressRowForDrag;   /* its row, -1 for none */
    NSEvent *_pressEvent;
    NSInteger _deferredClickRow;  /* a press on a selected row of several: selects it alone when the mouse goes up */
    NSEventModifierFlags _deferredClickModifiers;

    /* drag and drop */
    NSDragOperation _dragMaskLocal, _dragMaskRemote;
    BOOL _dragMaskLocalSet, _dragMaskRemoteSet;
    NSInteger _dropRow;                      /* the target a drop proposes (retargeted by setDropRow:dropOperation:) */
    NSTableViewDropOperation _dropOperation;
    BOOL _dropValidated;
    NSInteger _hlRow;                        /* the row showing the drop feedback, and which one */
    CRTableDrop _hlKind;
    BOOL _dropLook;                          /* the mark of a drop shows: the rows look as -_setDropLook:row: says */
    NSInteger _dropLookRow;                  /* the row the drop is on, -1 for a place between rows */

    /* editing */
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
/* The text colour, nil where it is the default one (a label's or a control's text colour), which the toolkit shows in
   its own colour for text */
- (NSColor *)_explicitTextColor;
@end

@interface NSTableRowView () {
@public
    NSInteger _row;
    NSMutableArray<NSView *> *_cells;
    NSMutableArray<NSNumber *> *_cellColumns; /* of each cell */
    BOOL _styleTold;                           /* the cells have heard of a background style */
    NSBackgroundStyle _toldStyle;
}
/* Puts a cell view in the row, which tells it the background style */
- (void)_addCell:(NSView *)cell column:(NSUInteger)column;
/* Takes every cell out of the row and returns them */
- (NSArray<NSView *> *)_takeCells;
/* Takes one cell out of the row */
- (void)_removeCell:(NSView *)cell;
@end

/* --- The row model: the plain list is NSTableView's, NSOutlineView overrides these. Offsets are from the top of the
   first row; heights include the space between rows. --- */
@interface NSTableView (CRRowModel)
- (NSInteger)_modelRowCount;
- (CGFloat)_modelHeightOfRow:(NSInteger)row;
- (CGFloat)_modelOffsetOfRow:(NSInteger)row;
/* -1 outside of the rows */
- (NSInteger)_modelRowAtOffset:(CGFloat)offset;
- (CGFloat)_modelTotalHeight;
- (BOOL)_modelRowIsGroup:(NSInteger)row;
- (BOOL)_modelRowSelected:(NSInteger)row;
- (NSInteger)_modelNumberOfSelected;
/* The view of a cell: the delegate's, or a text cell for a value; nil for none */
- (NSView *)_makeCellViewForColumn:(NSTableColumn *)column row:(NSInteger)row;
/* A cell's frame in its row view */
- (NSRect)_cellFrameForColumn:(NSUInteger)column row:(NSInteger)row;
/* Makes these rows (a subset of the valid ones) the selection, or adds them; posts the change once and nothing when
   there is none */
- (void)_applySelectionRows:(NSIndexSet *)rows extend:(BOOL)extend;
- (NSInteger)_anchorRowValue;
- (void)_setAnchorRowValue:(NSInteger)row;
- (void)_setLeadRowValue:(NSInteger)row;
- (NSInteger)_leadRowValue;
/* What the delegate makes of the selection which the user proposes (groups left out) */
- (NSIndexSet *)_delegateSelectionForProposed:(NSIndexSet *)rows;
- (NSTableRowView *)_delegateRowViewForRow:(NSInteger)row;
/* The heights of the rows which came, once their data is there */
- (void)_askHeightsOfNewRows;
/* The row model's own part of a reload and the posts of the selection */
- (void)_postSelectionChanged;
/* What the outline adds to a row: arrows */
- (void)_drawDecorationsOfRow:(NSInteger)row rect:(NSRect)rect selected:(BOOL)selected emphasized:(BOOL)emphasized;
/* The style of a cell of a row (a section title of a source list) */
- (void)_styleCell:(NSView *)cell ofRow:(NSInteger)row;
/* A press on a row before it selects: YES when the outline took it (the disclosure arrow) */
- (BOOL)_mouseDownHandledOnRow:(NSInteger)row point:(NSPoint)point event:(NSEvent *)event;
/* The keys of the outline which the table does not have: Left, Right and the others; YES if used */
- (BOOL)_keyDownHandled:(NSEvent *)event;
/* Whether a row can be dragged (the outline does not drag group rows) */
- (BOOL)_modelRowCanDrag:(NSInteger)row;
/* The outline's own drop mark and proposal, the table's is the base */
- (void)_drawDropMark;
@end

/* The part of the base which the table, the outline and the header use */
@interface NSTableView (CRRows)
/* Where the keyboard focus is in a cell of a live row */
- (BOOL)_locateEditedRow:(NSInteger *)row column:(NSInteger *)column;
- (BOOL)_locateView:(NSView *)view row:(NSInteger *)row column:(NSInteger *)column;
- (BOOL)_beginEditingColumn:(NSInteger)column row:(NSInteger)row select:(BOOL)select;
/* A key in the field of a cell which is edited: 0 Escape (the edit is undone), 1 Tab and 2 Shift-Tab (the edit ends and
   the next editable cell of the row is edited; at the end of the row the table has the focus) */
- (BOOL)_cellField:(NSTextField *)field key:(NSInteger)kind;
- (void)_flushReload;
- (void)_contentChanged;
- (void)_scheduleUpdate;
- (void)_updateRows;
/* The same if something changed since the last time, for a question about a row or its views */
- (void)_updateRowsIfNeeded;
- (void)_recycleAllRows;
/* Rows came, went or moved: the rows with views keep them (map: the new row of an old one, -1 for one which went) */
- (void)_remapLiveRows:(NSInteger (^)(NSInteger row))map;
/* The cells of these columns (nil: all) of these rows are made again */
- (void)_remakeCellsOfRows:(NSIndexSet *)rows columns:(NSIndexSet *)columns;
- (void)_syncSize;
- (void)_updateEmphasis;
- (BOOL)_isEmphasized;
- (void)_refreshSelectionOfRows;
/* Whether a row looks selected now, and as in the active table: the selection, but for an open context menu and a drop */
- (BOOL)_rowShowsSelected:(NSInteger)row;
- (BOOL)_rowShowsEmphasized:(NSInteger)row;
/* The mark of a drop shows (on this row, -1: elsewhere), or is gone */
- (void)_setDropLook:(BOOL)shown row:(NSInteger)row;
/* How much of the top of what shows is under the header (0: none, or the table is not in a scroll view) */
- (CGFloat)_headerCover;
- (NSSize)_idealSize;
- (BOOL)_hasViewDelegate;
- (BOOL)_cellBased;
- (BOOL)_modelRowCanDragOnPress:(NSInteger)row;
- (CGFloat)_rowsTop;     /* the margin above the first row */
- (CGFloat)_rowsBottom;  /* the margin below the last */
- (NSRect)_frameOfRow:(NSInteger)row;
- (NSRect)_visibleRect;
- (NSInteger)_columnAtX:(CGFloat)x;
- (void)_reframeCells;
- (void)_userSelectRowsForClick:(NSInteger)row modifiers:(NSEventModifierFlags)modifiers;
- (void)_activateRow;
- (void)_autoscrollForPoint:(NSPoint)point;
- (NSInteger)_firstEditableColumnOfRow:(NSInteger)row;
/* The column which F2 edits, -1: none */
- (NSInteger)_editableColumnOfSelectedRow;
- (NSTextField *)_textFieldOfCell:(NSView *)cell;
- (BOOL)_beginEditingColumn:(NSInteger)column row:(NSInteger)row select:(BOOL)select;
/* Whether a click on the (editable or selectable) field of a cell is the field's (it starts the edit, or places the
   caret) and not the table's (it selects the row): only in the one selected row, or in the field which is edited */
- (BOOL)_fieldTakesClick:(NSTextField *)field;
/* The context menu highlight (as AppKit's): while a context menu of a row is open the row (the selected rows, when the
   row is one of them) is outlined, and the selection does not change. The rows which show it, for the tests: nil none */
- (void)_beginContextMenuHighlightForRow:(NSInteger)row;
- (void)_endContextMenuHighlight;
- (void)_showContextMenu:(NSMenu *)menu forEvent:(NSEvent *)event;
- (NSIndexSet *)_contextMenuHighlightRows;
@end

/* Geometry, as AppKit's (see "Geometry" in NSTableView.m) */
@interface NSTableView (CRTableGeometry)
- (CGFloat)_heightOfRow:(NSInteger)r;
- (BOOL)_isSourceList;
- (void)_heightsChanged;
/* The style the automatic one stands for */
- (NSInteger)_effectiveStyle;
/* The margins of the columns and above and below the rows, the x of a column's cells, and the width of all columns */
- (void)_getMarginsLeft:(CGFloat *)left right:(CGFloat *)right vertical:(CGFloat *)vertical;
- (CGFloat)_xOfColumn:(NSUInteger)column;
- (CGFloat)_columnsWidth;
/* The least width the table can be given: its columns at their least (those which follow the table), or all of it where
   the table scrolls sideways */
- (CGFloat)_requestWidth;
- (void)_columnLayoutChanged;
- (BOOL)_columnsFill;
- (void)_refitColumns;
- (void)_peerVisibleWidthChanged:(CGFloat)width;
- (NSIndexSet *)_takePendingSelectionAndCancelScheduledReload;
- (void)_deferredReload;
- (void)_rebuildHeader;
@end

/* Drag and drop of a table or an outline (see "Drag and drop" in _CRTableRows.m). The outline overrides the hooks which
   know about items instead of rows. */
@interface NSTableView (CRDnd)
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
- (void)_pressDragMoved:(NSEvent *)event;
@end

#endif /* APEKITTEN_CRTABLES_H */
