/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Drag and drop of NSTableView and NSOutlineView (the data source API): the writers of the rows, the drop target a
 * pointer position gives (on a row, above a row, after the last one; between the children of an outline item), the
 * calls of the data source in AppKit's order (validate on every move, accept on the drop), the retargeting calls, the
 * drop feedback (what the mark shows), a drop of rows of another table and of files from another program, tables
 * which are not drop sites. The same code runs on every backend: the pointer is not synthesized, the destination is
 * driven through the NSDraggingDestination methods. Suite "tablednd" (--suite=tablednd), also part of the Windows
 * test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "render_view.h"
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_drag_ole.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

@interface NSTableView (CRTestDnd)
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows;
- (NSString *)_dropMarkDescription;
- (NSDraggingSession *)_dndBeginDragForRows:(NSIndexSet *)rows;
@end

static void pump(int iterations) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop((unsigned)iterations * 2);
#else
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

__attribute__((unused)) static void pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 300 && !done(); i++) pump(1);
}

/* --- Data sources --- */

/* A table of strings which can drag its rows and take drops, and writes down what it is asked */
@interface DndTableDS : NSObject <NSTableViewDataSource>
@property (nonatomic, strong) NSMutableArray<NSString *> *rows;
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
@property (nonatomic, assign) NSDragOperation answer;
@property (nonatomic, assign) BOOL accepts;
@property (nonatomic, assign) BOOL retarget;       /* validate answers with setDropRow:dropOperation: (3, above) */
@property (nonatomic, assign) NSInteger seenRow, acceptedRow, endedCount;
@property (nonatomic, assign) NSTableViewDropOperation seenOp, acceptedOp;
@property (nonatomic, assign) NSDragOperation endedOp;
@property (nonatomic, strong) NSArray<NSString *> *dropped;   /* the strings of the items on the pasteboard at accept */
@property (nonatomic, strong) NSArray<NSString *> *paths;     /* the files on the pasteboard at accept */
@property (nonatomic, strong) NSIndexSet *dragRows;           /* the rows of willBegin */
@property (nonatomic, assign) NSDragOperation maskSeen;
@property (nonatomic, weak) id sourceSeen;
@end

@implementation DndTableDS
- (instancetype)init {
    self = [super init];
    if (self) {
        _rows = [@[ @"r0", @"r1", @"r2", @"r3", @"r4" ] mutableCopy];
        _calls = [NSMutableArray array];
        _answer = NSDragOperationMove;
        _accepts = YES;
    }
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { (void)tv; return (NSInteger)_rows.count; }
- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)tv; (void)c;
    return _rows[(NSUInteger)row];
}
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tv pasteboardWriterForRow:(NSInteger)row {
    (void)tv;
    [_calls addObject:[NSString stringWithFormat:@"writer %ld", (long)row]];
    return [NSString stringWithFormat:@"%ld", (long)row];
}
- (void)tableView:(NSTableView *)tv draggingSession:(NSDraggingSession *)s willBeginAtPoint:(NSPoint)p forRowIndexes:(NSIndexSet *)rows {
    (void)tv; (void)s; (void)p;
    [_calls addObject:@"willBegin"];
    _dragRows = rows;
}
- (void)tableView:(NSTableView *)tv draggingSession:(NSDraggingSession *)s endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    (void)tv; (void)s; (void)p;
    [_calls addObject:@"ended"];
    _endedCount++;
    _endedOp = op;
}
- (NSDragOperation)tableView:(NSTableView *)tv validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)op {
    [_calls addObject:@"validate"];
    _seenRow = row;
    _seenOp = op;
    _maskSeen = info.draggingSourceOperationMask;
    _sourceSeen = info.draggingSource;
    if (_retarget) [tv setDropRow:3 dropOperation:NSTableViewDropAbove];
    return _answer;
}
- (BOOL)tableView:(NSTableView *)tv acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)op {
    (void)tv;
    [_calls addObject:@"accept"];
    _acceptedRow = row;
    _acceptedOp = op;
    NSMutableArray *strings = [NSMutableArray array];
    for (NSPasteboardItem *item in info.draggingPasteboard.pasteboardItems) {
        NSString *s = [item stringForType:NSPasteboardTypeString];
        if (s) [strings addObject:s];
    }
    _dropped = strings;
    _paths = [info.draggingPasteboard propertyListForType:NSFilenamesPboardType];
    return _accepts;
}
@end

/* The legacy way of writing rows: the data source puts them on the pasteboard itself */
@interface LegacyDS : NSObject <NSTableViewDataSource>
@property (nonatomic, strong) NSIndexSet *written;
@end
@implementation LegacyDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { (void)tv; return 4; }
- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)tv; (void)c; return @(row).description;
}
- (BOOL)tableView:(NSTableView *)tv writeRowsWithIndexes:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pb {
    (void)tv;
    _written = rows;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        [parts addObject:[NSString stringWithFormat:@"%lu", (unsigned long)r]];
    }
    [pb setString:[parts componentsJoinedByString:@","] forType:NSPasteboardTypeString];
    return YES;
}
@end

/* A data source which implements nothing about dragging */
@interface PlainDS : NSObject <NSTableViewDataSource>
@end
@implementation PlainDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { (void)tv; return 3; }
- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)tv; (void)c; return @(row).description;
}
@end

/* --- A table in a window --- */

static NSTableView *make_table(DndTableDS *ds, NSRect frame) {
    NSTableView *t = [[NSTableView alloc] initWithFrame:frame];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.title = @"C";
    col.width = frame.size.width - 20;
    [t addTableColumn:col];
    t.dataSource = ds;
    return t;
}

static NSWindow *show_in_window(NSArray<NSView *> *views, CGFloat width) {
    [NSApplication sharedApplication];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, 260)];
    for (NSView *v in views) [root addSubview:v];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, 260)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump(40);
    return window;
}

/* The application keeps a shown window until it is closed: a test's window is closed when its variable goes out of
   scope, also when an assertion returns early */
static void close_window_at_end(NSWindow *__strong *window) {
    [*window close];
}
#define CLOSED_AT_END __attribute__((cleanup(close_window_at_end), unused))

/* a point of row `row` of a table, `frac` of the row's height from its top (the table's coordinates, Y down) */
static NSPoint table_point(NSTableView *t, NSInteger row, double frac) {
    NSRect r = [t frameOfCellAtColumn:0 row:row];
    return NSMakePoint(20, r.origin.y + frac * r.size.height);
}

static NSPoint below_last_row(NSTableView *t) {
    NSInteger n = t.numberOfRows;
    NSPoint p = table_point(t, n - 1, 1.0);
    p.y += 12;
    return p;
}

static NSDraggingSession *info_at(NSTableView *t, NSPoint tablePoint) {
    NSDraggingSession *info = [[NSDraggingSession alloc] init];
    info.draggingLocation = [t convertPoint:tablePoint toView:nil];
    info.draggingSourceOperationMask = NSDragOperationMove | NSDragOperationCopy;
    return info;
}

static BOOL row_has(NSTableView *t, NSInteger row, const char *cls) {
    NSString *mark = [t _dropMarkDescription];
    const char *word = !strcmp(cls, "cr-drop-on") ? "on" : !strcmp(cls, "cr-drop-above") ? "above" : "below";
    return [mark isEqualToString:[NSString stringWithFormat:@"%s %ld", word, (long)row]];
}

static BOOL any_feedback(NSTableView *t) {
    return [t _dropMarkDescription] != nil;
}

static BOOL strings_are(NSArray *a, NSArray *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i] isEqual:b[i]]) return NO;
    }
    return YES;
}

__attribute__((unused)) static BOOL same_rows(NSIndexSet *a, NSIndexSet *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = a.firstIndex, j = b.firstIndex; i != NSNotFound; i = [a indexGreaterThanIndex:i], j = [b indexGreaterThanIndex:j]) {
        if (i != j) return NO;
    }
    return YES;
}

/* --- The drop target a position gives, and the calls of the data source --- */

static void test_table_drop_target_from_pointer_position(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);
    ASSERT_EQ(t.numberOfRows, 5);

    /* the middle of a row: on it; the top edge: above it; the lower edge: above the next one */
    ASSERT_EQ((long long)[t draggingEntered:info_at(t, table_point(t, 2, 0.5))], (long long)NSDragOperationMove);
    ASSERT_EQ(ds.seenRow, 2);
    ASSERT_EQ((long long)ds.seenOp, (long long)NSTableViewDropOn);
    [t draggingUpdated:info_at(t, table_point(t, 2, 0.08))];
    ASSERT_EQ(ds.seenRow, 2);
    ASSERT_EQ((long long)ds.seenOp, (long long)NSTableViewDropAbove);
    [t draggingUpdated:info_at(t, table_point(t, 2, 0.92))];
    ASSERT_EQ(ds.seenRow, 3);
    ASSERT_EQ((long long)ds.seenOp, (long long)NSTableViewDropAbove);
    /* below the last row: above the row after it */
    [t draggingUpdated:info_at(t, below_last_row(t))];
    ASSERT_EQ(ds.seenRow, 5);
    ASSERT_EQ((long long)ds.seenOp, (long long)NSTableViewDropAbove);
    /* entered once, then updated: validate for each */
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"validate", @"validate", @"validate" ])));
    [t draggingExited:info_at(t, NSMakePoint(5, 5))];
}

static void test_table_drop_feedback_follows_the_target(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);

    [t draggingEntered:info_at(t, table_point(t, 1, 0.5))];
    ASSERT_TRUE(row_has(t, 1, "cr-drop-on"));
    [t draggingUpdated:info_at(t, table_point(t, 3, 0.05))];
    ASSERT_TRUE(!row_has(t, 1, "cr-drop-on"));       /* the old row loses it */
    ASSERT_TRUE(row_has(t, 3, "cr-drop-above"));
    [t draggingUpdated:info_at(t, below_last_row(t))];
    ASSERT_TRUE(!row_has(t, 3, "cr-drop-above"));
    ASSERT_TRUE(row_has(t, 4, "cr-drop-below"));      /* the line under the last row */
    /* an answer of None shows nothing */
    ds.answer = NSDragOperationNone;
    [t draggingUpdated:info_at(t, table_point(t, 0, 0.5))];
    ASSERT_TRUE(!any_feedback(t));
    ds.answer = NSDragOperationMove;
    [t draggingUpdated:info_at(t, table_point(t, 0, 0.5))];
    ASSERT_TRUE(row_has(t, 0, "cr-drop-on"));
    [t draggingExited:info_at(t, NSMakePoint(5, 5))];
    ASSERT_TRUE(!any_feedback(t));

    /* the feedback style None: validated, but nothing is shown */
    t.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleNone;
    [t draggingEntered:info_at(t, table_point(t, 1, 0.5))];
    ASSERT_TRUE(!any_feedback(t));
    [t draggingExited:info_at(t, NSMakePoint(5, 5))];
}

static void test_table_drop_retarget_and_accept_order(void) {
    DndTableDS *ds = [DndTableDS new];
    ds.retarget = YES;
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);

    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    [pb writeObjects:@[ @"7" ]];
    NSDraggingSession *info = info_at(t, table_point(t, 0, 0.5));
    ASSERT_EQ((long long)[t draggingEntered:info], (long long)NSDragOperationMove);
    ASSERT_TRUE(row_has(t, 3, "cr-drop-above"));      /* the feedback is on the retargeted row */
    ASSERT_TRUE(!row_has(t, 0, "cr-drop-on"));
    ASSERT_TRUE([t prepareForDragOperation:info]);
    ASSERT_TRUE([t performDragOperation:info]);
    [t concludeDragOperation:info];
    /* accept comes after the validate of the enter, with the retargeted place, and the feedback is gone */
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"accept" ])));
    ASSERT_EQ(ds.acceptedRow, 3);
    ASSERT_EQ((long long)ds.acceptedOp, (long long)NSTableViewDropAbove);
    ASSERT_TRUE(strings_are(ds.dropped, @[ @"7" ]));
    ASSERT_TRUE(!any_feedback(t));

    /* a drop which refuses: perform answers NO, the table is not changed by us */
    [ds.calls removeAllObjects];
    ds.accepts = NO;
    [t draggingEntered:info];
    ASSERT_TRUE(![t performDragOperation:info]);
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"accept" ])));

    /* a validate which says None: not prepared, and not accepted */
    [ds.calls removeAllObjects];
    ds.answer = NSDragOperationNone;
    ASSERT_EQ((long long)[t draggingEntered:info], (long long)NSDragOperationNone);
    ASSERT_TRUE(![t prepareForDragOperation:info]);
    ASSERT_TRUE(![t performDragOperation:info]);
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"validate", @"validate" ]))); /* prepare and perform ask again */
}

/* A drop that comes with no entered/updated first (a drop target which only sends the drop) validates first */
static void test_table_drop_without_entered_validates_then_accepts(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    [pb writeObjects:@[ @"1", @"2" ]];
    NSDraggingSession *info = info_at(t, table_point(t, 4, 0.5));
    ASSERT_TRUE([t performDragOperation:info]);
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"accept" ])));
    ASSERT_EQ(ds.acceptedRow, 4);
    ASSERT_EQ((long long)ds.acceptedOp, (long long)NSTableViewDropOn);
    ASSERT_TRUE(strings_are(ds.dropped, (@[ @"1", @"2" ])));
}

/* --- Hidden, empty, and tables which are not drop sites --- */

static void test_table_drop_hidden_empty_and_not_a_site(void) {
    /* a table which is not on screen has no rows to point at: nothing is proposed and nothing breaks */
    DndTableDS *hiddenDS = [DndTableDS new];
    NSTableView *hidden = make_table(hiddenDS, NSMakeRect(0, 0, 200, 200));
    [hidden registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSDraggingSession *info = [[NSDraggingSession alloc] init];
    info.draggingLocation = NSMakePoint(10, 10);
    ASSERT_EQ((long long)[hidden draggingEntered:info], (long long)NSDragOperationNone);
    ASSERT_TRUE(![hidden performDragOperation:info]);
    ASSERT_TRUE(![hidden prepareForDragOperation:info]);
    [hidden draggingExited:info];
    ASSERT_EQ((long long)hiddenDS.calls.count, 0);

    /* an empty table is dropped on above its row 0 and the whole table is the feedback */
    DndTableDS *emptyDS = [DndTableDS new];
    [emptyDS.rows removeAllObjects];
    NSTableView *empty = make_table(emptyDS, NSMakeRect(0, 0, 200, 200));
    [empty registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    /* a table which registered no types, with a data source that would answer: not a drop site (GTK 3: the toplevel
       asks the registered types; GTK 4: no drop target is installed) */
    DndTableDS *plainDropDS = [DndTableDS new];
    NSTableView *notSite = make_table(plainDropDS, NSMakeRect(220, 0, 200, 200));
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ empty, notSite ], 440);
    ASSERT_EQ(empty.numberOfRows, 0);
    ASSERT_EQ(notSite.registeredDraggedTypes.count, 0);
    NSDraggingSession *e = info_at(empty, NSMakePoint(20, 40));
    ASSERT_EQ((long long)[empty draggingEntered:e], (long long)NSDragOperationMove);
    ASSERT_EQ(emptyDS.seenRow, 0);
    ASSERT_EQ((long long)emptyDS.seenOp, (long long)NSTableViewDropAbove);
    ASSERT_TRUE([[empty _dropMarkDescription] isEqualToString:@"all"]);
    [empty draggingExited:e];
    ASSERT_TRUE(![empty _dropMarkDescription]);

    /* a data source with no drop methods answers None to everything */
    PlainDS *plain = [PlainDS new];
    NSTableView *noDrop = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 180;
    [noDrop addTableColumn:col];
    noDrop.dataSource = plain;
    [noDrop registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shownToo CLOSED_AT_END = show_in_window(@[ noDrop ], 220);
    ASSERT_EQ((long long)[noDrop draggingEntered:info_at(noDrop, table_point(noDrop, 1, 0.5))], (long long)NSDragOperationNone);
    ASSERT_TRUE(![noDrop performDragOperation:info_at(noDrop, table_point(noDrop, 1, 0.5))]);
}

/* --- The source side --- */

static void test_table_drag_writers_and_legacy_writer(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);

    /* one dragging item for each row, in order, with the frame of the row; the writer is asked once per row */
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:1];
    [rows addIndex:3];
    NSArray<NSDraggingItem *> *items = [t _dndItemsForRows:rows];
    ASSERT_EQ(items.count, 2);
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"writer 1", @"writer 3" ])));
    ASSERT_TRUE([(id)items[0].item isEqual:@"1"]);
    ASSERT_TRUE([(id)items[1].item isEqual:@"3"]);
    ASSERT_TRUE(items[0].draggingFrame.size.height > 5);
    ASSERT_TRUE(items[1].draggingFrame.origin.y > items[0].draggingFrame.origin.y);

    /* the table is the source: the masks come from setDraggingSourceOperationMask:forLocal: */
    NSDraggingSession *probe = [[NSDraggingSession alloc] init];
    ASSERT_TRUE(([t draggingSession:probe sourceOperationMaskForDraggingContext:NSDraggingContextWithinApplication] & NSDragOperationMove) != 0);
    [t setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    [t setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    ASSERT_EQ((long long)[t draggingSession:probe sourceOperationMaskForDraggingContext:NSDraggingContextWithinApplication],
              (long long)NSDragOperationMove);
    ASSERT_EQ((long long)[t draggingSession:probe sourceOperationMaskForDraggingContext:NSDraggingContextOutsideApplication],
              (long long)NSDragOperationCopy);

    /* the end of a session reaches the data source */
    [ds.calls removeAllObjects];
    [t draggingSession:probe endedAtPoint:NSMakePoint(5, 5) operation:NSDragOperationMove];
    ASSERT_TRUE(strings_are(ds.calls, @[ @"ended" ]));
    ASSERT_EQ((long long)ds.endedOp, (long long)NSDragOperationMove);

    /* the legacy method writes the rows itself: no dragging items, the pasteboard has what it wrote */
    LegacyDS *legacy = [LegacyDS new];
    NSTableView *lt = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 180;
    [lt addTableColumn:col];
    lt.dataSource = legacy;
    NSWindow *shownToo CLOSED_AT_END = show_in_window(@[ lt ], 220);
    ASSERT_EQ([lt _dndItemsForRows:[NSIndexSet indexSetWithIndex:1]].count, 0);
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    ASSERT_TRUE([(id<NSTableViewDataSource>)legacy tableView:lt writeRowsWithIndexes:rows toPasteboard:pb]);
    ASSERT_STR_EQ([[pb stringForType:NSPasteboardTypeString] UTF8String], "1,3");
}

/* A table whose data source has no writers starts no drag: the pasteboard is left alone */
static void test_table_without_writers_starts_no_drag(void) {
    PlainDS *plain = [PlainDS new];
    NSTableView *t = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 180;
    [t addTableColumn:col];
    t.dataSource = plain;
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    [pb setString:@"untouched" forType:NSPasteboardTypeString];
    ASSERT_TRUE([t _dndBeginDragForRows:[NSIndexSet indexSetWithIndex:1]] == nil);
    ASSERT_STR_EQ([[pb stringForType:NSPasteboardTypeString] UTF8String], "untouched");
}

/* --- A drop of rows of another table, and of files of another program --- */

static void test_table_drop_of_rows_from_another_table(void) {
    DndTableDS *dsA = [DndTableDS new];
    DndTableDS *dsB = [DndTableDS new];
    dsB.answer = NSDragOperationCopy;
    NSTableView *a = make_table(dsA, NSMakeRect(0, 0, 200, 200));
    NSTableView *b = make_table(dsB, NSMakeRect(220, 0, 200, 200));
    [b registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ a, b ], 440);

    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:0];
    [rows addIndex:2];
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    NSMutableArray *writers = [NSMutableArray array];
    for (NSDraggingItem *di in [a _dndItemsForRows:rows]) [writers addObject:di.item];
    [pb writeObjects:writers];
    NSDraggingSession *info = info_at(b, table_point(b, 3, 0.5));
    info.draggingSource = a;
    ASSERT_EQ((long long)[b draggingEntered:info], (long long)NSDragOperationCopy);
    ASSERT_TRUE(dsB.sourceSeen == a);
    ASSERT_TRUE([b performDragOperation:info]);
    ASSERT_TRUE(strings_are(dsB.dropped, (@[ @"0", @"2" ])));
    ASSERT_EQ(dsB.acceptedRow, 3);
    ASSERT_EQ(dsA.calls.count, 2); /* only the writers of the source: a drop on b does not touch a's data source */
}

static void test_table_drop_of_files_from_another_program(void) {
    DndTableDS *ds = [DndTableDS new];
    ds.answer = NSDragOperationCopy;
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t registerForDraggedTypes:@[ NSFilenamesPboardType, NSPasteboardTypeFileURL ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t ], 220);
    NSArray *paths = @[ @"/tmp/dnd one.mp3", @"/tmp/dnd-two.flac" ];
    NSPoint where = table_point(t, 1, 0.9);
    /* what the drop site puts on the pasteboard for a drop of files, then the calls it makes */
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    [pb setString:@"file:///tmp/dnd%20one.mp3" forType:NSPasteboardTypeFileURL];
    [pb setData:[NSKeyedArchiver archivedDataWithRootObject:paths] forType:NSFilenamesPboardType];
    NSDraggingSession *info = info_at(t, where);
    info.draggingSourceOperationMask = NSDragOperationCopy;
    ASSERT_EQ((long long)[t draggingEntered:info], (long long)NSDragOperationCopy);
    ASSERT_TRUE([t prepareForDragOperation:info]);
    ASSERT_TRUE([t performDragOperation:info]);
    [t concludeDragOperation:info];
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"accept" ])));
    ASSERT_EQ(ds.acceptedRow, 2);          /* the lower edge of row 1 is above row 2 */
    ASSERT_EQ((long long)ds.acceptedOp, (long long)NSTableViewDropAbove);
    ASSERT_TRUE(strings_are(ds.paths, paths));
    /* a copy is offered (GTK 4: the drop target here has no GdkDrop to tell the drag is another program's) */
    ASSERT_TRUE((ds.maskSeen & NSDragOperationCopy) != 0);
}

#ifdef _WIN32
static int g_loops_started;
static long counting_drag_loop(void *data, void *source, uint32_t allowed, uint32_t *effect) {
    (void)data; (void)source; (void)allowed; (void)effect;
    g_loops_started++;
    return 0x00040101L; /* DRAGDROP_S_CANCEL */
}
#endif

/* The start of a drag from the table: the writers are asked, willBegin comes after them and the items are on the drag
   pasteboard */
static void test_table_drag_start_path(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    NSWindow *window = show_in_window(@[ t ], 220);
#ifdef _WIN32
    /* Windows starts the system's drag loop from a posted message: it has to run here, with a loop which ends at once,
       and not in the next test which pumps messages (it once started inside the drag tests of another suite and
       crashed them) */
    _CRDragLoop system = _cr_win32_drag_loop;
    _cr_win32_drag_loop = counting_drag_loop;
    g_loops_started = 0;
#endif
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:0];
    [rows addIndex:4];
    NSDraggingSession *session = [t _dndBeginDragForRows:rows];
#ifdef _WIN32
    NSArray *calls = [ds.calls copy]; /* (the cancelled drag ends the session: the data source hears of that too) */
    pump(40);
    _cr_win32_drag_loop = system;
    int started = g_loops_started;
#endif
    ASSERT_TRUE(session != nil);
#ifndef _WIN32
    NSArray *calls = ds.calls;
#endif
    ASSERT_TRUE(strings_are(calls, (@[ @"writer 0", @"writer 4", @"willBegin" ])));
    ASSERT_TRUE(session.draggingSource == t);
    NSArray *items = session.draggingPasteboard.pasteboardItems;
    ASSERT_EQ(items.count, 2);
    ASSERT_STR_EQ([[items[1] stringForType:NSPasteboardTypeString] UTF8String], "4");
#ifdef _WIN32
    ASSERT_EQ(started, 1);
#endif
    [window close];
}

/* --- An outline --- */

@interface DndNode : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<DndNode *> *children;
@end
@implementation DndNode
+ (DndNode *)named:(NSString *)n children:(NSArray *)c {
    DndNode *node = [DndNode new];
    node.name = n;
    node.children = [c mutableCopy] ?: [NSMutableArray array];
    return node;
}
- (NSString *)description { return _name; }
@end

@interface DndOutlineDS : NSObject <NSOutlineViewDataSource>
@property (nonatomic, strong) NSArray<DndNode *> *top;
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
@property (nonatomic, assign) NSDragOperation answer;
@property (nonatomic, assign) BOOL retarget;
@property (nonatomic, copy) NSString *seenItem, *acceptedItem;
@property (nonatomic, assign) NSInteger seenIndex, acceptedIndex;
@property (nonatomic, strong) NSArray<NSString *> *dropped, *writtenItems;
@property (nonatomic, assign) NSDragOperation endedOp;
@end

@implementation DndOutlineDS
- (instancetype)init {
    self = [super init];
    if (self) {
        _top = @[ [DndNode named:@"A" children:@[ [DndNode named:@"a1" children:nil], [DndNode named:@"a2" children:nil],
                                                  [DndNode named:@"a3" children:nil] ]],
                  [DndNode named:@"B" children:@[ [DndNode named:@"b1" children:nil] ]],
                  [DndNode named:@"C" children:nil] ];
        _calls = [NSMutableArray array];
        _answer = NSDragOperationMove;
    }
    return self;
}
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item {
    (void)ov;
    return item ? (NSInteger)[(DndNode *)item children].count : (NSInteger)_top.count;
}
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)i ofItem:(id)item {
    (void)ov;
    return item ? [(DndNode *)item children][(NSUInteger)i] : _top[(NSUInteger)i];
}
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item { (void)ov; return [(DndNode *)item children].count > 0; }
- (id)outlineView:(NSOutlineView *)ov objectValueForTableColumn:(NSTableColumn *)c byItem:(id)item {
    (void)ov; (void)c; return [(DndNode *)item name];
}
- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)ov pasteboardWriterForItem:(id)item {
    (void)ov;
    [_calls addObject:[NSString stringWithFormat:@"writer %@", [(DndNode *)item name]]];
    return [(DndNode *)item name];
}
- (void)outlineView:(NSOutlineView *)ov draggingSession:(NSDraggingSession *)s willBeginAtPoint:(NSPoint)p forItems:(NSArray *)items {
    (void)ov; (void)s; (void)p;
    [_calls addObject:@"willBegin"];
    NSMutableArray *names = [NSMutableArray array];
    for (DndNode *n in items) [names addObject:n.name];
    _writtenItems = names;
}
- (void)outlineView:(NSOutlineView *)ov draggingSession:(NSDraggingSession *)s endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    (void)ov; (void)s; (void)p;
    [_calls addObject:@"ended"];
    _endedOp = op;
}
- (NSDragOperation)outlineView:(NSOutlineView *)ov validateDrop:(id<NSDraggingInfo>)info proposedItem:(id)item
            proposedChildIndex:(NSInteger)index {
    (void)info;
    [_calls addObject:@"validate"];
    _seenItem = item ? [(DndNode *)item name] : @"(root)";
    _seenIndex = index;
    if (_retarget) [ov setDropItem:_top[1] dropChildIndex:NSOutlineViewDropOnItemIndex];
    return _answer;
}
- (BOOL)outlineView:(NSOutlineView *)ov acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index {
    (void)ov;
    [_calls addObject:@"accept"];
    _acceptedItem = item ? [(DndNode *)item name] : @"(root)";
    _acceptedIndex = index;
    NSMutableArray *strings = [NSMutableArray array];
    for (NSPasteboardItem *pi in info.draggingPasteboard.pasteboardItems) {
        NSString *s = [pi stringForType:NSPasteboardTypeString];
        if (s) [strings addObject:s];
    }
    _dropped = strings;
    return YES;
}
@end

static NSOutlineView *make_outline(DndOutlineDS *ds, NSRect frame) {
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:frame];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = frame.size.width - 20;
    [ov addTableColumn:col];
    ov.outlineTableColumn = col;
    ov.dataSource = (id)ds;
    [ov expandItem:ds.top[0]];
    [ov expandItem:ds.top[1]];
    return ov;
}

/* the rows: A a1 a2 a3 B b1 C */
static void test_outline_drop_target_from_pointer_position(void) {
    DndOutlineDS *ds = [DndOutlineDS new];
    NSOutlineView *ov = make_outline(ds, NSMakeRect(0, 0, 200, 220));
    [ov registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ ov ], 220);
    ASSERT_EQ(ov.numberOfRows, 7);

    ASSERT_EQ((long long)[ov draggingEntered:info_at(ov, table_point(ov, 0, 0.5))], (long long)NSDragOperationMove);
    ASSERT_STR_EQ([ds.seenItem UTF8String], "A");          /* the middle of an item: on it */
    ASSERT_EQ(ds.seenIndex, NSOutlineViewDropOnItemIndex);
    ASSERT_TRUE(row_has(ov, 0, "cr-drop-on"));

    [ov draggingUpdated:info_at(ov, table_point(ov, 2, 0.05))]; /* top edge of a2: before it, among A's children */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "A");
    ASSERT_EQ(ds.seenIndex, 1);
    ASSERT_TRUE(row_has(ov, 2, "cr-drop-above"));
    ASSERT_TRUE(!row_has(ov, 0, "cr-drop-on"));

    [ov draggingUpdated:info_at(ov, table_point(ov, 2, 0.95))]; /* lower edge of a2: before a3 */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "A");
    ASSERT_EQ(ds.seenIndex, 2);
    ASSERT_TRUE(row_has(ov, 3, "cr-drop-above"));

    [ov draggingUpdated:info_at(ov, table_point(ov, 3, 0.95))]; /* lower edge of the last child: after it, then B's row */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "A");
    ASSERT_EQ(ds.seenIndex, 3);
    ASSERT_TRUE(row_has(ov, 4, "cr-drop-above"));

    [ov draggingUpdated:info_at(ov, table_point(ov, 0, 0.95))]; /* lower edge of an open item: the first of its children */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "A");
    ASSERT_EQ(ds.seenIndex, 0);
    ASSERT_TRUE(row_has(ov, 1, "cr-drop-above"));

    [ov draggingUpdated:info_at(ov, table_point(ov, 6, 0.95))]; /* lower edge of the last row: the end of the root */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "(root)");
    ASSERT_EQ(ds.seenIndex, 3);
    ASSERT_TRUE(row_has(ov, 6, "cr-drop-below"));

    [ov draggingUpdated:info_at(ov, below_last_row(ov))];        /* below all rows: the end of the root */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "(root)");
    ASSERT_EQ(ds.seenIndex, 3);

    [ov draggingUpdated:info_at(ov, table_point(ov, 5, 0.5))];   /* on a leaf */
    ASSERT_STR_EQ([ds.seenItem UTF8String], "b1");
    ASSERT_EQ(ds.seenIndex, NSOutlineViewDropOnItemIndex);
    [ov draggingExited:info_at(ov, NSMakePoint(5, 5))];
    ASSERT_TRUE(!any_feedback(ov));
}

static unsigned drop_accent_rgb(void) {
    CGFloat r, g, b, a;
    [NSColor.selectedContentBackgroundColor getRed:&r green:&g blue:&b alpha:&a];
    return ((unsigned)lround(r * 255) << 16) | ((unsigned)lround(g * 255) << 8) | (unsigned)lround(b * 255);
}

/* The row of pixels the line of the drop mark is in (the first of its two), looked for at x; -1: none */
static int drop_line_row(CRRender render, int x, int fromY, int toY, unsigned accent) {
    for (int y = fromY; y <= toY; y++) {
        if (render_colour_distance(render_pixel(render, x, y), accent) < 30 &&
            render_colour_distance(render_pixel(render, x, y + 1), accent) < 30) return y;
    }
    return -1;
}

/* Draws the view until the line shows near y (at most two seconds: a loaded machine takes a while to style the row);
   *render is the last picture, to be freed */
static int wait_for_drop_line(NSView *view, int x, int nearY, unsigned accent, CRRender *render) {
    for (int turn = 0;; turn++) {
        pump(10);
        *render = render_view(view);
        int y = drop_line_row(*render, x, nearY - 3, nearY + 3, accent);
        if (y >= 0 || turn == 200) return y;
        render_free(*render);
    }
}

/* The first x of the pixels in row y which are of the accent colour */
static int drop_first_accent_x(CRRender render, int y, unsigned accent) {
    for (int x = 0; x < render.width; x++) {
        if (render_colour_distance(render_pixel(render, x, y), accent) < 60) return x;
    }
    return -1;
}

/* The drop mark between the items of an outline is as AppKit draws it: a ring (8 pt, a 2 pt stroke) and a 2 pt
   line from it to the right margin; the ring is further in for a deeper level */
static void test_outline_drop_line_has_a_ring_at_its_start(void) {
    render_prepare_colours();
    DndOutlineDS *ds = [DndOutlineDS new];
    NSOutlineView *ov = make_outline(ds, NSMakeRect(0, 0, 200, 220));
    [ov registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ ov ], 220);
    pump(40);
    unsigned accent = drop_accent_rgb();

    [ov draggingUpdated:info_at(ov, table_point(ov, 2, 0.05))]; /* before a2, among the children of A: level 1 */
    ASSERT_TRUE(row_has(ov, 2, "cr-drop-above"));
    CRRender deep;
    int lineY = wait_for_drop_line(ov, 120, (int)[ov rectOfRow:2].origin.y, accent, &deep);
    ASSERT_TRUE(lineY >= 0);
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, 120, lineY - 1), accent) >= 30);  /* 2 pt: no more */
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, 120, lineY + 2), accent) >= 30);
    int ringX = drop_first_accent_x(deep, lineY, accent);
    ASSERT_TRUE(ringX >= 0);
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, ringX + 1, lineY), accent) < 60);   /* the ring's stroke */
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, ringX + 4, lineY), accent) >= 60);  /* the hole in the ring */
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, ringX + 7, lineY), accent) < 60);   /* its right stroke */
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, ringX + 12, lineY), accent) < 30);  /* the line goes on */
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, ringX + 40, lineY), accent) < 30);
    /* the ring is not a part of the line: above and below it the row's pixels are not accent coloured at its end */
    ASSERT_TRUE(render_colour_distance(render_pixel(deep, ringX + 1, lineY - 6), accent) >= 60);
    render_free(deep);

    [ov draggingUpdated:info_at(ov, table_point(ov, 6, 0.95))]; /* after the last row: the root, level 0 */
    ASSERT_TRUE(row_has(ov, 6, "cr-drop-below"));
    CRRender shallow;
    lineY = wait_for_drop_line(ov, 120, (int)NSMaxY([ov rectOfRow:6]), accent, &shallow);
    ASSERT_TRUE(lineY >= 0);
    int shallowX = drop_first_accent_x(shallow, lineY, accent);
    ASSERT_TRUE(shallowX >= 0 && shallowX < ringX);
    render_free(shallow);
    [ov draggingExited:info_at(ov, NSMakePoint(5, 5))];
}

/* The drop mark of a plain table shows on every backend, over its rows and cells: a 2 pt line between two rows, and the
   row a drop is on is filled with the colour of the selection */
static void test_table_drop_mark_is_drawn(void) {
    render_prepare_colours();
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *window = show_in_window(@[ t ], 220);
    pump(40);
    unsigned accent = drop_accent_rgb();

    [t draggingUpdated:info_at(t, table_point(t, 2, 0.05))];
    ASSERT_TRUE(row_has(t, 2, "cr-drop-above"));
    CRRender above;
    int lineY = wait_for_drop_line(t, 100, (int)[t rectOfRow:2].origin.y, accent, &above);
    ASSERT_TRUE(lineY >= 0);
    ASSERT_TRUE(drop_line_row(above, 40, lineY, lineY, accent) == lineY); /* across the row, also over the cell */
    render_free(above);

    [t draggingUpdated:info_at(t, table_point(t, 1, 0.5))];
    ASSERT_TRUE(row_has(t, 1, "cr-drop-on"));
    CRRender on;
    NSRect row1 = [t rectOfRow:1];
    int midX = (int)NSMidX(row1);
    wait_for_drop_line(t, midX, (int)row1.origin.y, accent, &on);
    ASSERT_TRUE(drop_line_row(on, midX, (int)row1.origin.y, (int)row1.origin.y + 2, accent) >= 0);          /* top edge */
    ASSERT_TRUE(drop_line_row(on, midX, (int)NSMaxY(row1) - 3, (int)NSMaxY(row1) - 1, accent) >= 0); /* bottom edge */
    ASSERT_TRUE(render_colour_distance(render_pixel(on, midX, (int)NSMidY(row1)), accent) < 30);     /* and between */
    ASSERT_TRUE(render_colour_distance(render_pixel(on, midX, (int)NSMidY([t rectOfRow:2])), accent) >= 60);
    render_free(on);
    [t draggingExited:info_at(t, NSMakePoint(5, 5))];
    [window close];
}

/* A table (or an outline) of views: each cell has a check box and a text field, which may be edited, only selected, or
   neither */
typedef NS_ENUM(int, DndFieldKind) { DndFieldSelectable, DndFieldEditable, DndFieldStatic };

static NSTableCellView *make_view_cell(NSString *text, DndFieldKind kind) {
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 180, 24)];
    NSButton *check = [NSButton checkboxWithTitle:@"" target:nil action:NULL];
    check.frame = NSMakeRect(2, 2, 20, 20);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(26, 2, 150, 20)];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = kind == DndFieldEditable;
    field.selectable = kind == DndFieldSelectable;
    field.stringValue = text;
    [cell addSubview:check];
    [cell addSubview:field];
    cell.textField = field;
    return cell;
}

@interface DndViewDS : DndTableDS <NSTableViewDelegate>
@property (nonatomic, assign) DndFieldKind kind;
@end
@implementation DndViewDS
- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)tv; (void)c;
    return make_view_cell(self.rows[(NSUInteger)row], _kind);
}
@end

@interface DndViewOutlineDS : DndOutlineDS <NSOutlineViewDelegate>
@end
@implementation DndViewOutlineDS
- (NSView *)outlineView:(NSOutlineView *)ov viewForTableColumn:(NSTableColumn *)c item:(id)item {
    (void)ov; (void)c;
    return make_view_cell([(DndNode *)item name], DndFieldSelectable);
}
@end

static NSTableView *make_view_table(DndViewDS *ds, NSRect frame) {
    NSTableView *t = make_table(ds, frame);
    t.rowHeight = 24;
    t.delegate = ds;
    return t;
}

/* "s" selected, "e" emphasized, "t" the cell has the style of an emphasized background, "." not */
static NSString *row_look(NSTableView *t, NSInteger row) {
    NSTableRowView *view = [t rowViewAtRow:row makeIfNecessary:YES];
    NSTableCellView *cell = [view viewAtColumn:0];
    return [NSString stringWithFormat:@"%s%s%s", view.selected ? "s" : ".", view.emphasized ? "e" : ".",
                                      cell.backgroundStyle == NSBackgroundStyleEmphasized ? "t" : "."];
}

static BOOL row_view_selected(NSTableView *t, NSInteger row) {
    NSTableRowView *view = [t rowViewAtRow:row makeIfNecessary:YES];
    return view.selected;
}

/* As measured on macOS: the row a drop is on looks like a selected row of the active table, whether the window is
   active or not, and while the table shows where a drop would go its selected rows look like those of an inactive
   table. The selection itself does not change. */
static void test_drop_on_a_row_looks_like_the_selection(void) {
    render_prepare_colours();
    for (int kind = 0; kind < 4; kind++) { /* a table or an outline, plain or a source list */
        BOOL outline = kind & 1, sourceList = kind & 2;
        DndViewDS *ds = [DndViewDS new];
        DndViewOutlineDS *ods = [DndViewOutlineDS new];
        NSTableView *t;
        if (outline) {
            t = make_outline(ods, NSMakeRect(0, 0, 200, 220));
            t.rowHeight = 24;
            t.delegate = (id)ods;
        } else {
            t = make_view_table(ds, NSMakeRect(0, 0, 200, 220));
        }
        if (sourceList) t.style = NSTableViewStyleSourceList;
        [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
        NSWindow *window CLOSED_AT_END = show_in_window(@[ t ], 220);
        [window makeFirstResponder:t];
        render_make_key(window);
        [t selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
        pump(40);
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "set");
        ASSERT_TRUE(!row_view_selected(t, 0));

        [t draggingEntered:info_at(t, table_point(t, 0, 0.5))];
        ASSERT_TRUE(row_has(t, 0, "cr-drop-on"));
        ASSERT_STR_EQ([row_look(t, 0) UTF8String], "set");
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "s..");
        ASSERT_EQ(t.selectedRow, 2);
        ASSERT_TRUE(![t isRowSelected:0]);
        NSTextField *field = [(NSTableCellView *)[t viewAtColumn:0 row:0 makeIfNecessary:YES] textField];
        ASSERT_EQ((int)field.font.isBold, (int)sourceList); /* (as the selected row of a source list) */

        /* the picture: the fill, with the shape of the selection, and light text on it */
        unsigned accent = drop_accent_rgb();
        NSRect row = [t rectOfRow:0];
        CRRender r;
        wait_for_drop_line(t, (int)NSMaxX(row) - 14, (int)NSMidY(row), accent, &r);
        ASSERT_TRUE(render_colour_distance(render_pixel(r, (int)NSMaxX(row) - 14, (int)NSMidY(row)), accent) < 30);
        ASSERT_TRUE((render_colour_distance(render_pixel(r, 2, (int)NSMidY(row)), accent) < 30) == !sourceList);
        ASSERT_TRUE(render_colour_distance(render_pixel(r, (int)NSMaxX(row) - 14, (int)NSMidY([t rectOfRow:2])), accent) >= 60);
        NSRect text = render_rect_of(t, field, NSInsetRect(field.bounds, 2, 3));
        text.size.width = 40;
        ASSERT_TRUE(render_ink(r, text) > 5);
        ASSERT_TRUE(render_luminance(render_strongest_ink(r, text)) > render_luminance(accent) + 0.2);
        render_free(r);

        /* on the selected row itself, then between two rows */
        [t draggingUpdated:info_at(t, table_point(t, 2, 0.5))];
        ASSERT_STR_EQ([row_look(t, 0) UTF8String], "...");
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "set");
        ASSERT_TRUE(!field.font.isBold);
        [t draggingUpdated:info_at(t, table_point(t, 2, 0.05))];
        ASSERT_STR_EQ([row_look(t, 0) UTF8String], "...");
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "s..");

        /* a refused place and the end of the drag: as before */
        ds.answer = ods.answer = NSDragOperationNone;
        [t draggingUpdated:info_at(t, table_point(t, 0, 0.5))];
        ASSERT_TRUE(!row_view_selected(t, 0));
        ds.answer = ods.answer = NSDragOperationMove;
        [t draggingUpdated:info_at(t, table_point(t, 0, 0.5))];
        ASSERT_STR_EQ([row_look(t, 0) UTF8String], "set");
        [t draggingExited:info_at(t, NSMakePoint(5, 5))];
        ASSERT_TRUE(!row_view_selected(t, 0));
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "set");

        /* in a window which is not active */
#ifndef _WIN32
        if (!_cr_gtk_test_window_focus_change([window _gtkWindowWidget], FALSE)) continue; /* (not on GTK 4) */
        pump(10);
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "s..");
        [t draggingEntered:info_at(t, table_point(t, 0, 0.5))];
        ASSERT_STR_EQ([row_look(t, 0) UTF8String], "set");
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "s..");
        [t draggingExited:info_at(t, NSMakePoint(5, 5))];
        ASSERT_STR_EQ([row_look(t, 2) UTF8String], "s..");
#endif
    }
}

static void test_outline_retarget_accept_and_writers(void) {
    DndOutlineDS *ds = [DndOutlineDS new];
    ds.retarget = YES;
    NSOutlineView *ov = make_outline(ds, NSMakeRect(0, 0, 200, 220));
    [ov registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ ov ], 220);

    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:1];
    [rows addIndex:5];
    NSMutableArray *writers = [NSMutableArray array];
    for (NSDraggingItem *di in [ov _dndItemsForRows:rows]) [writers addObject:di.item];
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"writer a1", @"writer b1" ])));
    [pb writeObjects:writers];
    [ds.calls removeAllObjects];

    NSDraggingSession *info = info_at(ov, table_point(ov, 6, 0.5));
    ASSERT_EQ((long long)[ov draggingEntered:info], (long long)NSDragOperationMove);
    ASSERT_TRUE(row_has(ov, 4, "cr-drop-on"));       /* retargeted onto B */
    ASSERT_TRUE(!row_has(ov, 6, "cr-drop-on"));
    ASSERT_TRUE([ov prepareForDragOperation:info]);
    ASSERT_TRUE([ov performDragOperation:info]);
    [ov concludeDragOperation:info];
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"accept" ])));
    ASSERT_STR_EQ([ds.acceptedItem UTF8String], "B");
    ASSERT_EQ(ds.acceptedIndex, NSOutlineViewDropOnItemIndex);
    ASSERT_TRUE(strings_are(ds.dropped, (@[ @"a1", @"b1" ])));
    ASSERT_TRUE(!any_feedback(ov));

    /* retargeted to a place among the children of the root: the line is above that row */
    ds.retarget = NO;
    [ds.calls removeAllObjects];
    ds.answer = NSDragOperationNone;
    ASSERT_EQ((long long)[ov draggingEntered:info_at(ov, table_point(ov, 6, 0.5))], (long long)NSDragOperationNone);
    ASSERT_TRUE(!any_feedback(ov));
    ASSERT_TRUE(![ov performDragOperation:info]);
    ASSERT_TRUE(strings_are(ds.calls, (@[ @"validate", @"validate" ])));
}

/* A program's class which archives a blob and decodes it "as an array", as pasteboard writers of programs do */
static NSString *const kBlobType = @"test.dnd.blob";

@interface DndBlob : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding>
@property (nonatomic, strong) NSData *blob;
@end

@implementation DndBlob
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) _blob = [coder decodeObjectOfClass:[NSArray class] forKey:@"Blob"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_blob forKey:@"Blob"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pb { (void)pb; return @[ kBlobType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pb {
    (void)type; (void)pb;
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pb { (void)pb; return @[ kBlobType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    (void)type;
    return [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:NO error:nil];
}
@end

@interface DndBlobOutlineDS : DndOutlineDS
@end
@implementation DndBlobOutlineDS
- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)ov pasteboardWriterForItem:(id)item {
    (void)ov;
    DndBlob *b = [DndBlob new];
    b.blob = [[(DndNode *)item name] dataUsingEncoding:NSUTF8StringEncoding];
    return b;
}
@end

/* The items of an outline which writes a class of its own on the drag pasteboard come back from it with their data,
   and are dropped on a table which registered the type */
static void test_outline_drag_of_a_class_of_its_own_reaches_the_pasteboard(void) {
    DndBlobOutlineDS *ods = [DndBlobOutlineDS new];
    NSOutlineView *ov = make_outline(ods, NSMakeRect(0, 0, 200, 220));
    DndTableDS *tds = [DndTableDS new];
    NSTableView *t = make_table(tds, NSMakeRect(220, 0, 200, 220));
    [t registerForDraggedTypes:@[ kBlobType ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ ov, t ], 440);

    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:1];
    [rows addIndex:5];
    NSMutableArray *writers = [NSMutableArray array];
    for (NSDraggingItem *di in [ov _dndItemsForRows:rows]) [writers addObject:di.item];
    ASSERT_TRUE([pb writeObjects:writers]);
    ASSERT_TRUE([pb.types containsObject:kBlobType]);

    NSArray<DndBlob *> *read = [pb readObjectsForClasses:@[ [DndBlob class] ] options:@{}];
    ASSERT_EQ(read.count, 2);
    ASSERT_TRUE(read[0].blob != nil && read[1].blob != nil);
    NSString *first = [[NSString alloc] initWithData:read[0].blob encoding:NSUTF8StringEncoding];
    NSString *second = [[NSString alloc] initWithData:read[1].blob encoding:NSUTF8StringEncoding];
    ASSERT_TRUE([first isEqualToString:@"a1"]);
    ASSERT_TRUE([second isEqualToString:@"b1"]);

    /* the table takes the drop of the type */
    NSDraggingSession *info = info_at(t, table_point(t, 2, 0.05));
    ASSERT_EQ((long long)[t draggingEntered:info], (long long)NSDragOperationMove);
    ASSERT_TRUE([t performDragOperation:info]);
    ASSERT_EQ(tds.acceptedRow, 2);
}

@interface NSView (CRTestDragStart)
- (void)_startDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                       items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event;
@end

/* An outline which records when its drag starts */
@interface DndRecordingOutline : NSOutlineView
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@end
@implementation DndRecordingOutline
- (void)_startDragForSession:(NSDraggingSession *)session source:(id<NSDraggingSource>)source
                       items:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event {
    [self.log addObject:@"start"];
    [super _startDragForSession:session source:source items:items event:event];
    [self.log addObject:@"started"];
}
@end

/* The source hears of the session (willBegin) when the drag starts and before the picture is made, and what it sets
   as the pictures of the items there is what the picture is made of: the delegate of the outline can enumerate the
   dragging items of the session and give some of them no picture */
static void test_outline_will_begin_runs_before_the_picture_is_made(void) {
    DndOutlineDS *ds = [DndOutlineDS new];
    DndRecordingOutline *ov = [[DndRecordingOutline alloc] initWithFrame:NSMakeRect(0, 0, 200, 220)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 180;
    [ov addTableColumn:col];
    ov.outlineTableColumn = col;
    ov.dataSource = (id)ds;
    [ov expandItem:ds.top[0]];
    ov.log = ds.calls;
    NSWindow *window = show_in_window(@[ ov ], 220);
#ifdef _WIN32
    _CRDragLoop system = _cr_win32_drag_loop;
    _cr_win32_drag_loop = counting_drag_loop;
#endif
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:1];
    [rows addIndex:2];
    NSDraggingSession *session = [ov _dndBeginDragForRows:rows];
    NSArray *calls = [ds.calls copy]; /* (a cancelled drag ends the session: the data source hears of that too) */
#ifdef _WIN32
    pump(40);
    _cr_win32_drag_loop = system;
#endif
    ASSERT_TRUE(session != nil);
    ASSERT_TRUE(strings_are(calls, (@[ @"writer a1", @"writer a2", @"start", @"willBegin", @"started" ])));
    /* the session knows its items: the enumeration finds both writers, in order */
    __block NSMutableArray *names = [NSMutableArray array];
    [session enumerateDraggingItemsWithOptions:0 forView:ov classes:@[ [NSString class] ] searchOptions:@{}
                                    usingBlock:^(NSDraggingItem *item, NSInteger idx, BOOL *stop) {
        (void)stop;
        [names addObject:[NSString stringWithFormat:@"%@:%ld", item.item, (long)idx]];
    }];
    ASSERT_TRUE(strings_are(names, (@[ @"a1:0", @"a2:1" ])));
    [window close];
}

/* A drop of a row of a table on an outline, and of an outline item on a table */
static void test_outline_and_table_drop_each_other(void) {
    DndTableDS *tds = [DndTableDS new];
    NSTableView *t = make_table(tds, NSMakeRect(0, 0, 200, 220));
    DndOutlineDS *ods = [DndOutlineDS new];
    NSOutlineView *ov = make_outline(ods, NSMakeRect(220, 0, 200, 220));
    [ov registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *shown CLOSED_AT_END = show_in_window(@[ t, ov ], 440);

    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    [pb writeObjects:@[ [t _dndItemsForRows:[NSIndexSet indexSetWithIndex:2]].firstObject.item ]];
    NSDraggingSession *info = info_at(ov, table_point(ov, 2, 0.5));
    info.draggingSource = t;
    ASSERT_EQ((long long)[ov draggingEntered:info], (long long)NSDragOperationMove);
    ASSERT_TRUE([ov performDragOperation:info]);
    ASSERT_STR_EQ([ods.acceptedItem UTF8String], "a2");
    ASSERT_TRUE(strings_are(ods.dropped, @[ @"2" ]));

    [pb clearContents];
    [pb writeObjects:@[ [ov _dndItemsForRows:[NSIndexSet indexSetWithIndex:6]].firstObject.item ]];
    info = info_at(t, table_point(t, 4, 0.05));
    ASSERT_EQ((long long)[t draggingEntered:info], (long long)NSDragOperationMove);
    ASSERT_TRUE([t performDragOperation:info]);
    ASSERT_EQ(tds.acceptedRow, 4);
    ASSERT_TRUE(strings_are(tds.dropped, @[ @"C" ]));
}

/* --- GTK 3: a real pointer --- */

#if !defined(_WIN32) && CR_GTK == 3
/* the pointer goes to a place of a row of the table (the toplevel's coordinates) */
static void point_at(GtkWidget *top, NSTableView *t, NSInteger row, double frac) {
    NSPoint p = table_point(t, row, frac);
    int x = 0, y = 0;
    gtk_widget_translate_coordinates([t _gtkWidget], top, (int)p.x, (int)p.y, &x, &y);
    _cr_gtk_test_real_move(top, x, y);
    pump(4);
}

static void point_at_x(GtkWidget *top, NSTableView *t, NSInteger row, int tableX, double frac) {
    int x = 0, y = 0;
    gtk_widget_translate_coordinates([t _gtkWidget], top, tableX, (int)table_point(t, row, frac).y, &x, &y);
    _cr_gtk_test_real_move(top, x, y);
    pump(4);
}

static BOOL called(DndTableDS *ds, NSString *call) { return [ds.calls containsObject:call]; }

/* A view which takes every drop and counts them */
@interface DndDropView : NSView
@property (nonatomic, assign) int drops;
@end
@implementation DndDropView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { (void)sender; return NSDragOperationCopy; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { (void)sender; return NSDragOperationCopy; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender { (void)sender; _drops++; return YES; }
@end

static BOOL drag_icon_shown(void) {
    GList *windows = gtk_window_list_toplevels();
    BOOL shown = NO;
    for (GList *l = windows; l && !shown; l = l->next) {
        shown = gtk_window_get_type_hint(l->data) == GDK_WINDOW_TYPE_HINT_DND && gtk_widget_get_mapped(l->data);
    }
    g_list_free(windows);
    return shown;
}

/* After a cancelled drag GTK slides the icon back to where it came from, for about half a second after the end of the
   session. The icon is a window: until it is gone it takes the pointer's place from the windows under it, so the next
   drag would be dropped on it. */
static BOOL wait_for_the_drag_icon_to_go(void) {
    gint64 end = g_get_monotonic_time() + 5 * G_USEC_PER_SEC;
    while (drag_icon_shown() && g_get_monotonic_time() < end) pump(1);
    return !drag_icon_shown();
}

/* A drag which starts from a press and a move on a row, and goes over rows of the table: willBegin comes after the
   writers, validate on the moves, accept on the release, then the end of the session with the operation */
static void test_gtk3_table_drag_reorders_rows_in_one_table(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 200));
    [t setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *window = show_in_window(@[ t ], 220);
    GtkWidget *top = _cr_gtk_toplevel([t _gtkWidget]);
    if (!_cr_gtk_test_real_pointer_available(top)) SKIP_TEST("needs a real pointer (GTK 3 on X11)");

    point_at(top, t, 1, 0.5);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    pump(4);
    ASSERT_EQ(ds.calls.count, 0);                    /* a press alone drags nothing */
    point_at(top, t, 1, 0.65);                       /* a few points: still below the distance of a drag */
    ASSERT_EQ(ds.calls.count, 0);
    point_at(top, t, 2, 0.5);
    pump_until(^BOOL { return called(ds, @"willBegin"); });
    ASSERT_TRUE(called(ds, @"willBegin"));
    ASSERT_TRUE(same_rows(ds.dragRows, [NSIndexSet indexSetWithIndex:1])); /* the pressed row is dragged */
    point_at(top, t, 3, 0.5);
    pump_until(^BOOL { return ds.seenRow == 3; });
    ASSERT_EQ(ds.seenRow, 3);
    ASSERT_EQ((long long)ds.seenOp, (long long)NSTableViewDropOn);
    ASSERT_TRUE(row_has(t, 3, "cr-drop-on"));
    point_at(top, t, 3, 0.93);                       /* the lower edge of row 3: above row 4 */
    point_at(top, t, 3, 0.94);
    pump_until(^BOOL { return ds.seenRow == 4; });
    ASSERT_EQ(ds.seenRow, 4);
    ASSERT_EQ((long long)ds.seenOp, (long long)NSTableViewDropAbove);
    ASSERT_TRUE(row_has(t, 4, "cr-drop-above"));
    ASSERT_TRUE(!row_has(t, 3, "cr-drop-on"));
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump_until(^BOOL { return ds.endedCount == 1; });
    ASSERT_EQ(ds.endedCount, 1);
    ASSERT_TRUE(strings_are([ds.calls subarrayWithRange:NSMakeRange(0, 2)], (@[ @"writer 1", @"willBegin" ])));
    ASSERT_STR_EQ([ds.calls[ds.calls.count - 2] UTF8String], "accept");
    ASSERT_EQ(ds.acceptedRow, 4);
    ASSERT_EQ((long long)ds.acceptedOp, (long long)NSTableViewDropAbove);
    ASSERT_TRUE(strings_are(ds.dropped, @[ @"1" ]));
    ASSERT_TRUE(ds.sourceSeen == t);                 /* the table is the source of its own drag */
    ASSERT_EQ((long long)ds.endedOp, (long long)NSDragOperationMove);
    ASSERT_TRUE(!any_feedback(t));
    ASSERT_TRUE([t isRowSelected:1]);

    /* the next press and release is a click: the pointer is free */
    point_at(top, t, 0, 0.5);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump(10);
    ASSERT_EQ(ds.endedCount, 1);
    [window orderOut:nil];
}

/* The selected rows are what a drag of a selected row takes, and a drop on another table gets all of them */
static void test_gtk3_table_drag_to_another_table_and_escape(void) {
    DndTableDS *dsA = [DndTableDS new];
    DndTableDS *dsB = [DndTableDS new];
    dsB.answer = NSDragOperationCopy;
    NSTableView *a = make_table(dsA, NSMakeRect(0, 0, 200, 200));
    NSTableView *b = make_table(dsB, NSMakeRect(220, 0, 200, 200));
    a.allowsMultipleSelection = YES;
    [a setDraggingSourceOperationMask:(NSDragOperationMove | NSDragOperationCopy) forLocal:YES];
    [b registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *window = show_in_window(@[ a, b ], 440);
    GtkWidget *top = _cr_gtk_toplevel([a _gtkWidget]);
    if (!_cr_gtk_test_real_pointer_available(top)) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    NSMutableIndexSet *sel = [NSMutableIndexSet indexSetWithIndex:1];
    [sel addIndex:2];
    [a selectRowIndexes:sel byExtendingSelection:NO];
    pump(10);

    point_at(top, a, 2, 0.5);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    point_at(top, a, 2, 0.9);
    point_at(top, a, 3, 0.5);
    pump_until(^BOOL { return called(dsA, @"willBegin"); });
    ASSERT_TRUE(called(dsA, @"willBegin"));
    ASSERT_TRUE(same_rows(dsA.dragRows, sel));           /* a press on a selected row drags the whole selection */
    ASSERT_TRUE(strings_are([dsA.calls subarrayWithRange:NSMakeRange(0, 3)], (@[ @"writer 1", @"writer 2", @"willBegin" ])));
    point_at(top, b, 0, 0.5);
    point_at(top, b, 1, 0.5);
    pump_until(^BOOL { return dsB.seenRow == 1; });
    ASSERT_EQ(dsB.seenRow, 1);
    ASSERT_TRUE(row_has(b, 1, "cr-drop-on"));
    ASSERT_TRUE(dsB.sourceSeen == a);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump_until(^BOOL { return dsA.endedCount == 1; });
    ASSERT_TRUE(strings_are(dsB.dropped, (@[ @"1", @"2" ])));
    ASSERT_EQ((long long)dsA.endedOp, (long long)NSDragOperationCopy); /* what b answered */
    ASSERT_TRUE(!any_feedback(b));

    /* Escape: nothing is accepted, the source ends with no operation, the feedback goes */
    [dsB.calls removeAllObjects];
    point_at(top, a, 0, 0.5);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    point_at(top, a, 0, 0.9);
    point_at(top, a, 4, 0.5);
    pump_until(^BOOL { return dsA.endedCount == 1 && [dsA.calls.lastObject isEqual:@"willBegin"]; });
    point_at(top, b, 2, 0.5);
    point_at(top, b, 3, 0.5);
    pump_until(^BOOL { return called(dsB, @"validate"); });
    ASSERT_TRUE(row_has(b, 3, "cr-drop-on"));
    ASSERT_TRUE(_cr_gtk_test_real_escape(top));
    pump_until(^BOOL { return dsA.endedCount == 2; });
    ASSERT_EQ(dsA.endedCount, 2);
    ASSERT_EQ((long long)dsA.endedOp, (long long)NSDragOperationNone);
    pump_until(^BOOL { return !any_feedback(b); });
    ASSERT_TRUE(!any_feedback(b));
    ASSERT_TRUE(!called(dsB, @"accept"));
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    ASSERT_TRUE(wait_for_the_drag_icon_to_go());
    [window orderOut:nil];
}

/* An outline drags an item and a drop between two children of an item gets (item, index); a table row dropped on an
   outline item gets (item, on) */
static void test_gtk3_outline_drag_and_table_row_onto_outline(void) {
    DndTableDS *tds = [DndTableDS new];
    NSTableView *t = make_table(tds, NSMakeRect(0, 0, 200, 220));
    [t setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    DndOutlineDS *ods = [DndOutlineDS new];
    NSOutlineView *ov = make_outline(ods, NSMakeRect(220, 0, 200, 220));
    [ov setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    [ov registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *window = show_in_window(@[ t, ov ], 440);
    GtkWidget *top = _cr_gtk_toplevel([t _gtkWidget]);
    if (!_cr_gtk_test_real_pointer_available(top)) SKIP_TEST("needs a real pointer (GTK 3 on X11)");

    /* a table row onto the item "B" (row 4) */
    point_at(top, t, 3, 0.5);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    point_at(top, t, 3, 0.9);
    point_at(top, ov, 2, 0.5);
    pump_until(^BOOL { return called(tds, @"willBegin"); }); /* (the first drag of a program begins later) */
    point_at(top, ov, 4, 0.5);
    pump_until(^BOOL { return [ods.seenItem isEqualToString:@"B"]; });
    ASSERT_STR_EQ([ods.seenItem UTF8String], "B");
    ASSERT_EQ(ods.seenIndex, NSOutlineViewDropOnItemIndex);
    ASSERT_TRUE(row_has(ov, 4, "cr-drop-on"));
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump_until(^BOOL { return [ods.calls containsObject:@"accept"]; });
    ASSERT_STR_EQ([ods.acceptedItem UTF8String], "B");
    ASSERT_TRUE(strings_are(ods.dropped, @[ @"3" ]));
    pump_until(^BOOL { return tds.endedCount == 1; });
    ASSERT_EQ((long long)tds.endedOp, (long long)NSDragOperationMove);

    /* the item "a1" between "a2" and "a3" of its own parent */
    [ods.calls removeAllObjects];
    point_at(top, ov, 1, 0.5);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    point_at(top, ov, 1, 0.8);
    point_at(top, ov, 2, 0.5);
    pump_until(^BOOL { return [ods.calls containsObject:@"willBegin"]; });
    ASSERT_TRUE(strings_are(ods.writtenItems, @[ @"a1" ]));
    point_at(top, ov, 2, 0.95);
    point_at(top, ov, 2, 0.96);
    pump_until(^BOOL { return ods.seenIndex == 2 && [ods.seenItem isEqualToString:@"A"]; });
    ASSERT_STR_EQ([ods.seenItem UTF8String], "A");
    ASSERT_EQ(ods.seenIndex, 2);
    ASSERT_TRUE(row_has(ov, 3, "cr-drop-above"));
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump_until(^BOOL { return [ods.calls.lastObject isEqual:@"ended"]; });
    ASSERT_STR_EQ([ods.acceptedItem UTF8String], "A");
    ASSERT_EQ(ods.acceptedIndex, 2);
    ASSERT_TRUE(strings_are(ods.dropped, @[ @"a1" ]));
    ASSERT_EQ((long long)ods.endedOp, (long long)NSDragOperationMove);
    ASSERT_TRUE(!any_feedback(ov));
    [window orderOut:nil];
}

/* The cells are views with a check box and a text field (a native entry): a drag over them is the table's, wherever the
   pointer is in the row, and a drop on the text is a drop on the row */
static void test_gtk3_table_of_views_takes_drops_on_its_fields(void) {
    for (int kind = DndFieldSelectable; kind <= DndFieldStatic; kind++) {
        DndViewDS *ds = [DndViewDS new];
        ds.kind = (DndFieldKind)kind;
        NSTableView *t = make_view_table(ds, NSMakeRect(0, 0, 200, 220));
        [t setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
        [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
        NSWindow *window = show_in_window(@[ t ], 220);
        GtkWidget *top = _cr_gtk_toplevel([t _gtkWidget]);
        if (!_cr_gtk_test_real_pointer_available(top)) SKIP_TEST("needs a real pointer (GTK 3 on X11)");

        point_at_x(top, t, 3, 190, 0.5); /* beside the views of the cell */
        ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
        point_at_x(top, t, 3, 190, 0.2);
        point_at_x(top, t, 2, 190, 0.5);
        pump_until(^BOOL { return called(ds, @"willBegin"); });
        ASSERT_TRUE(called(ds, @"willBegin"));
        ASSERT_TRUE(same_rows(ds.dragRows, [NSIndexSet indexSetWithIndex:3]));

        /* the text, the check box, the text near the edge of the row, and the text again */
        point_at_x(top, t, 1, 80, 0.5);
        pump_until(^BOOL { return row_has(t, 1, "cr-drop-on"); });
        ASSERT_TRUE(row_has(t, 1, "cr-drop-on"));
        point_at_x(top, t, 0, 10, 0.5);
        pump_until(^BOOL { return row_has(t, 0, "cr-drop-on"); });
        ASSERT_TRUE(row_has(t, 0, "cr-drop-on"));
        point_at_x(top, t, 1, 80, 0.2);
        pump_until(^BOOL { return row_has(t, 1, "cr-drop-above"); });
        ASSERT_TRUE(row_has(t, 1, "cr-drop-above"));
        point_at_x(top, t, 0, 80, 0.5);
        pump_until(^BOOL { return row_has(t, 0, "cr-drop-on"); });
        ASSERT_TRUE(row_has(t, 0, "cr-drop-on"));
        ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
        pump_until(^BOOL { return ds.endedCount == 1; });
        ASSERT_TRUE(called(ds, @"accept"));
        ASSERT_EQ(ds.acceptedRow, 0);
        ASSERT_EQ((long long)ds.acceptedOp, (long long)NSTableViewDropOn);
        ASSERT_EQ((long long)ds.endedOp, (long long)NSDragOperationMove);
        NSTextField *field = [(NSTableCellView *)[t viewAtColumn:0 row:0 makeIfNecessary:YES] textField];
        ASSERT_STR_EQ([field.stringValue UTF8String], "r0"); /* the text of the drag did not go into the field */
        ASSERT_TRUE(!any_feedback(t));
        ASSERT_TRUE(wait_for_the_drag_icon_to_go());
        [window close];
    }
}

/* A field on its own: text dropped on one which can be edited goes into it, any other drop goes to the view around it */
static void test_gtk3_field_takes_text_and_leaves_the_rest(void) {
    DndTableDS *ds = [DndTableDS new];
    NSTableView *t = make_table(ds, NSMakeRect(0, 0, 200, 220));
    [t setDraggingSourceOperationMask:(NSDragOperationMove | NSDragOperationCopy) forLocal:YES];
    [t setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    DndDropView *around = [[DndDropView alloc] initWithFrame:NSMakeRect(220, 0, 200, 220)];
    [around registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSTextField *editable = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 150, 180, 26)];
    NSTextField *readOnly = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 60, 180, 26)];
    readOnly.editable = NO;
    readOnly.selectable = YES;
    [around addSubview:editable];
    [around addSubview:readOnly];
    NSWindow *window = show_in_window(@[ t, around ], 440);
    GtkWidget *top = _cr_gtk_toplevel([t _gtkWidget]);
    if (!_cr_gtk_test_real_pointer_available(top)) SKIP_TEST("needs a real pointer (GTK 3 on X11)");

    for (int turn = 0; turn < 2; turn++) {
        NSTextField *over = turn ? editable : readOnly;
        [ds.calls removeAllObjects];
        point_at(top, t, 1, 0.5);
        ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
        point_at(top, t, 1, 0.9);
        point_at(top, t, 3, 0.5);
        pump_until(^BOOL { return called(ds, @"willBegin"); });
        int x = 0, y = 0;
        gtk_widget_translate_coordinates([over _gtkWidget], top, 60, 12, &x, &y);
        _cr_gtk_test_real_move(top, x, y);
        pump(10);
        _cr_gtk_test_real_move(top, x + 2, y);
        pump(10);
        ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
        pump_until(^BOOL { return ds.endedCount == turn + 1; });
        ASSERT_EQ(ds.endedCount, turn + 1);
        ASSERT_EQ(around.drops, 1); /* the drop on the read only field, and not the one on the other */
        ASSERT_TRUE(wait_for_the_drag_icon_to_go());
    }
    ASSERT_STR_EQ([readOnly.stringValue UTF8String], "");
    ASSERT_STR_EQ([editable.stringValue UTF8String], "1");
    [window close];
}
#endif

#if !defined(_WIN32) && CR_GTK == 4
/* GTK 4 has no pointer for a real drag here: the widgets which a drag over a field of a cell meets, from the one under
   the pointer to the table, are asked for drop targets of their own. Only the table has one. */
static void test_gtk4_fields_of_a_table_are_no_drop_targets(void) {
    for (int kind = DndFieldSelectable; kind <= DndFieldStatic; kind++) {
        DndViewDS *ds = [DndViewDS new];
        ds.kind = (DndFieldKind)kind;
        NSTableView *t = make_view_table(ds, NSMakeRect(0, 0, 200, 220));
        [t registerForDraggedTypes:@[ NSPasteboardTypeString ]];
        NSWindow *window CLOSED_AT_END = show_in_window(@[ t ], 220);
        GtkWidget *table = [t _gtkWidget];
        NSPoint p = table_point(t, 1, 0.5);
        for (int x = 10; x < 200; x += 70) { /* the check box, the text, the end of it */
            GtkWidget *w = gtk_widget_pick(table, x, p.y, GTK_PICK_DEFAULT);
            ASSERT_TRUE(w != NULL);
            for (; w && w != table; w = gtk_widget_get_parent(w)) {
                ASSERT_TRUE(_cr_gtk_test_controller_of_type(w, GTK_TYPE_DROP_TARGET, 0) == NULL);
            }
            ASSERT_TRUE(w == table);
        }
        ASSERT_TRUE(_cr_gtk_test_controller_of_type(table, GTK_TYPE_DROP_TARGET, 0) != NULL);
    }
}
#endif

void run_table_dnd_tests(void) {
    RUN_TEST(test_table_drop_target_from_pointer_position);
    RUN_TEST(test_table_drop_feedback_follows_the_target);
    RUN_TEST(test_table_drop_retarget_and_accept_order);
    RUN_TEST(test_table_drop_without_entered_validates_then_accepts);
    RUN_TEST(test_table_drop_hidden_empty_and_not_a_site);
    RUN_TEST(test_table_drag_writers_and_legacy_writer);
    RUN_TEST(test_table_without_writers_starts_no_drag);
    RUN_TEST(test_table_drop_of_rows_from_another_table);
    RUN_TEST(test_table_drop_of_files_from_another_program);
    RUN_TEST(test_outline_drop_target_from_pointer_position);
    RUN_TEST(test_outline_drop_line_has_a_ring_at_its_start);
    RUN_TEST(test_table_drop_mark_is_drawn);
    RUN_TEST(test_drop_on_a_row_looks_like_the_selection);
    RUN_TEST(test_outline_retarget_accept_and_writers);
    RUN_TEST(test_outline_and_table_drop_each_other);
    RUN_TEST(test_outline_drag_of_a_class_of_its_own_reaches_the_pasteboard);
    RUN_TEST(test_table_drag_start_path);
    RUN_TEST(test_outline_will_begin_runs_before_the_picture_is_made);
#if !defined(_WIN32) && CR_GTK == 3
    RUN_TEST(test_gtk3_table_drag_reorders_rows_in_one_table);
    RUN_TEST(test_gtk3_table_drag_to_another_table_and_escape);
    RUN_TEST(test_gtk3_outline_drag_and_table_row_onto_outline);
    RUN_TEST(test_gtk3_table_of_views_takes_drops_on_its_fields);
    RUN_TEST(test_gtk3_field_takes_text_and_leaves_the_rest);
#endif
#if !defined(_WIN32) && CR_GTK == 4
    RUN_TEST(test_gtk4_fields_of_a_table_are_no_drop_targets);
#endif
}
