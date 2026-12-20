/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_table.h: what the shared table and outline code (NSTableView.m, NSOutlineView.m) asks of the toolkit: a list
 * peer with an optional header, which shows rows and keeps their selection. The data source, the delegate, the cell
 * views, the expansion state of an outline, what a click selects, where a drop goes and the geometry of columns, rows
 * and cells are the shared code's.
 *
 * A row is a view of its own (an NSTableRowView), which places its cell views; the list shows it and gives it the
 * list's width and the height the shared code says. The rows are pulled: the shared code says how many there are
 * (_crb_table_add_rows) and answers what one row is (-_peerRow: of _CRTables.h). Asking for a row makes and records
 * its views, so a row is asked for once, in row order.
 *
 * The backend tells the table how wide it can be seen (-_peerVisibleWidthChanged:), from which the columns are fitted.
 *
 * `table` arguments of type void * are the unretained NSTableView the peer belongs to. Row arguments outside the list
 * are allowed everywhere: there is then nothing to do. Every function accepts a peer whose list the toolkit has
 * destroyed (the window went first); _crb_table_has_list tells.
 */
#ifndef APEKITTEN_CRB_TABLE_H
#define APEKITTEN_CRB_TABLE_H

#import <Foundation/Foundation.h>
#include "CRViewPeer.h"

@class NSView, NSFont, NSImage;

NS_ASSUME_NONNULL_BEGIN

/* --- What a row holds (implemented in NSTableView.m) --- */

@interface CRTableRow : NSObject
@property (nonatomic, strong) NSView *view; /* the row view, with the cell views in it */
@property (nonatomic) CGFloat height;       /* the whole row, the space between rows included */
/* Outline only */
@property (nonatomic) CGFloat indent; /* where the disclosure arrow's place (CR_TABLE_ARROW_WIDTH wide) begins */
@property (nonatomic) BOOL group;     /* a section title: no disclosure arrow, cannot be selected */
@property (nonatomic) BOOL expandable;
@property (nonatomic) BOOL expanded;
@end

/* What an outline keeps free before the cell of its column, for the disclosure arrow */
#define CR_TABLE_ARROW_WIDTH 9

/* Where the cells of a column are, and its header cell */
typedef struct {
    CGFloat x;
    CGFloat width;
    BOOL hidden;
} CRTableColumnLayout;

/* The table as a whole */
typedef struct {
    CGFloat spacing;      /* between the columns */
    CGFloat top, bottom;  /* above the first row and below the last */
    CGFloat requestWidth; /* the least width the table can be given */
    CGFloat naturalWidth; /* that of all the columns and margins */
} CRTableGeometry;

/* --- Life --- */

/* A new peer which nobody references yet (_crb_view_adopt does). It expands, and it sends secondary clicks on its
   rows to the table's -rightMouseDown:. */
extern CRViewPeer _crb_table_create(void *table, BOOL outline);
/* The table goes away: the peer tells it nothing from now on */
extern void _crb_table_release(CRViewPeer peer, void *table);
extern BOOL _crb_table_has_list(CRViewPeer _Nullable peer);

/* --- Columns and header --- */

/* Notes the layout of the columns and the table, which new header cells and rows get */
extern void _crb_table_set_columns(CRViewPeer peer, const CRTableColumnLayout *_Nullable columns, NSUInteger count,
                                   CRTableGeometry geometry);
/* Applies it to the header and the rows there are, which are laid out again */
extern void _crb_table_apply_columns(CRViewPeer peer);
/* The height of one row, the space between rows included */
extern void _crb_table_set_row_height(CRViewPeer peer, NSInteger row, CGFloat height);
/* Makes the header anew with one cell for each title; nil: no header */
extern void _crb_table_set_header(CRViewPeer peer, NSArray<NSString *> *_Nullable titles);

/* --- Rows --- */

extern void _crb_table_remove_rows(CRViewPeer peer);
/* Appends rows 0 ... count - 1 to an empty list */
extern void _crb_table_add_rows(CRViewPeer peer, NSInteger count);
/* The rows the list has */
extern NSInteger _crb_table_row_count(CRViewPeer peer);

/* --- The text of a cell of a table without views: a peer which shows one line, cut with "..." --- */

extern CRViewPeer _crb_table_text_create(void);
/* font nil: the list's own */
extern void _crb_table_text_set(CRViewPeer peer, NSString *text, NSFont *_Nullable font);

/* --- Look --- */

extern void _crb_table_set_striped(CRViewPeer peer, BOOL striped);
extern void _crb_table_set_source_list(CRViewPeer peer, BOOL sourceList);
/* Whether the selection is shown in the accent colour (the table is the first responder), else grey */
extern void _crb_table_set_emphasized(CRViewPeer peer, BOOL emphasized);

/* --- Selection. A change is reported once, with -_peerSelectionChanged. --- */

/* With several rows allowed, a click selects what -_peerSelectionForClickOnRow:modifiers: says, asked before the
   toolkit changes the selection and applied after it did (-_peerApplyClickSelection:) */
extern void _crb_table_set_allows_multiple(CRViewPeer peer, BOOL multiple);
/* -1 for none */
extern NSInteger _crb_table_selected_row(CRViewPeer peer);
extern NSIndexSet *_crb_table_selected_rows(CRViewPeer peer);
/* extend NO: the rows replace the selection */
extern void _crb_table_select_rows(CRViewPeer peer, NSIndexSet *rows, BOOL extend);
extern void _crb_table_deselect_all(CRViewPeer peer);

/* --- Places --- */

extern void _crb_table_scroll_row_to_visible(CRViewPeer peer, NSInteger row);
/* The row which holds the peer of a view, -1 for none */
extern NSInteger _crb_table_row_for_view(CRViewPeer peer, CRViewPeer view);
/* The row at a point of the table, -1 for none */
extern NSInteger _crb_table_row_at_point(CRViewPeer peer, double x, double y);
/* The row at a height of the list itself (below the header), as -_dndPressedAtY: is told it, -1 for none */
extern NSInteger _crb_table_row_at_list_y(CRViewPeer peer, double y);
/* The row at a point of the table (-1: none) and where in it (0 top, 1 bottom; 0.5 without a row). above: the point is
   over the first row. NO when the table cannot say (not on screen). */
extern BOOL _crb_table_locate_point(CRViewPeer peer, double x, double y, NSInteger *row, CGFloat *fraction,
                                    BOOL *above);
/* The frame of a row in the table's points; NO if there is no such row */
extern BOOL _crb_table_row_frame(CRViewPeer peer, NSInteger row, NSRect *frame);
/* What a drag of the row shows, drawn at size; nil if the toolkit cannot say */
extern NSImage *_Nullable _crb_table_row_picture(CRViewPeer peer, NSInteger row, NSSize size);

/* --- Drop feedback --- */

typedef NS_ENUM(int, CRTableDrop) {
    CRTableDropNone = 0,
    CRTableDropOnRow = 1,
    CRTableDropAboveRow = 2,
    CRTableDropBelowRow = 3,
    CRTableDropWholeTable = 4
};

/* Shows or removes the mark of a drop on a row (or the whole table); NO if there is no such row */
extern BOOL _crb_table_mark_drop(CRViewPeer peer, NSInteger row, CRTableDrop kind, BOOL show);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRB_TABLE_H */
