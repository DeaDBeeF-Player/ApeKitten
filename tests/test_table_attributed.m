/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A cell value which is an NSAttributedString (a section title row of a table, bold): the cell shows its string, not
 * the description of the object, with the font of its attributes; the values read again after -reloadData get the
 * same (and lose it when the value is a plain string again); an editable cell shows the plain string in its field; an
 * outline view does the same; NSString, NSNumber and nil values are plain text. The same code runs on every backend.
 * Suite "tableattributed" (--suite=tableattributed), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(60);
#else
    for (int i = 0; i < 30; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

static NSAttributedString *bold_title(NSString *s) {
    return [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:13.0] }];
}

/* Row 0 is the title (attributed when "attributed" is set), row 1 a plain string, row 2 a number, row 3 nil */
@interface AttrTable : NSObject <NSTableViewDataSource>
@property (nonatomic, assign) BOOL attributed;
@end

@implementation AttrTable
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return 4; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView; (void)col;
    switch (row) {
    case 0: return self.attributed ? (id)bold_title(@"Metadata") : @"Metadata";
    case 1: return @"Plain";
    case 2: return @42;
    default: return nil;
    }
}
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView; (void)object; (void)col; (void)row;
}
@end

typedef struct {
    NSWindow *window;
    AttrTable *ds;
    NSTableView *table;
} Fixture;

static Fixture fixture(BOOL attributed, BOOL editable) {
    [NSApplication sharedApplication];
    Fixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 240.0)
                                           styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    f.ds = [AttrTable new];
    f.ds.attributed = attributed;
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    c.editable = editable;
    [f.table addTableColumn:c];
    f.table.dataSource = f.ds;
    f.window.contentView = f.table;
    [f.window makeKeyAndOrderFront:nil];
    pump();
    return f;
}

static NSTextField *cell(Fixture f, NSInteger row) {
    NSView *view = [f.table viewAtColumn:0 row:row makeIfNecessary:NO];
    return [view isKindOfClass:[NSTextField class]] ? (NSTextField *)view : nil;
}

static BOOL is_bold(NSTextField *field) {
    return [field.font.fontName isEqualToString:[NSFont boldSystemFontOfSize:13.0].fontName];
}

static void test_attributed_value_shows_its_string_in_bold(void) {
    Fixture f = fixture(YES, NO);
    NSTextField *title = cell(f, 0);
    ASSERT_TRUE(title != nil);
    ASSERT_STR_EQ([title.stringValue UTF8String], "Metadata");
    ASSERT_TRUE(is_bold(title));
    ASSERT_STR_EQ([cell(f, 1).stringValue UTF8String], "Plain");
    ASSERT_TRUE(!is_bold(cell(f, 1)));
    [f.window close];
}

static void test_attributed_value_after_reload_data(void) {
    Fixture f = fixture(NO, NO);
    ASSERT_STR_EQ([cell(f, 0).stringValue UTF8String], "Metadata");
    ASSERT_TRUE(!is_bold(cell(f, 0)));
    f.ds.attributed = YES;
    [f.table reloadData];
    pump();
    ASSERT_STR_EQ([cell(f, 0).stringValue UTF8String], "Metadata");
    ASSERT_TRUE(is_bold(cell(f, 0)));
    /* and back to a plain string: the attributes go */
    f.ds.attributed = NO;
    [f.table reloadData];
    pump();
    ASSERT_STR_EQ([cell(f, 0).stringValue UTF8String], "Metadata");
    ASSERT_TRUE(!is_bold(cell(f, 0)));
    [f.window close];
}

/* the values changed after the rows were built are shown by -reloadDataForRowIndexes: */
static void test_refresh_of_values_applies_the_attributes(void) {
    Fixture f = fixture(NO, NO);
    f.ds.attributed = YES;
    [f.table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:0] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    pump();
    ASSERT_STR_EQ([cell(f, 0).stringValue UTF8String], "Metadata");
    ASSERT_TRUE(is_bold(cell(f, 0)));
    [f.window close];
}

static void test_number_and_nil_values_are_unchanged(void) {
    Fixture f = fixture(YES, NO);
    ASSERT_STR_EQ([cell(f, 2).stringValue UTF8String], "42");
    ASSERT_TRUE(!is_bold(cell(f, 2)));
    ASSERT_STR_EQ([cell(f, 3).stringValue UTF8String], "");
    ASSERT_TRUE(!is_bold(cell(f, 3)));
    [f.window close];
}

static void test_editable_cell_field_has_the_plain_string(void) {
    Fixture f = fixture(YES, YES);
    NSTextField *field = cell(f, 0);
    ASSERT_TRUE(field != nil);
    ASSERT_TRUE(field.isEditable);
    ASSERT_STR_EQ([field.stringValue UTF8String], "Metadata");
    pump();
    ASSERT_STR_EQ([cell(f, 0).stringValue UTF8String], "Metadata");
    [f.window close];
}

/* --- outline --- */

@interface AttrOutline : NSObject <NSOutlineViewDataSource>
@end

@implementation AttrOutline
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item { (void)ov; return item ? 0 : 3; }
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)i ofItem:(id)item { (void)ov; (void)item; return @(i); }
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item { (void)ov; (void)item; return NO; }
- (id)outlineView:(NSOutlineView *)ov objectValueForTableColumn:(NSTableColumn *)c byItem:(id)item {
    (void)ov; (void)c;
    switch ([item integerValue]) {
    case 0: return bold_title(@"Section");
    case 1: return @"Leaf";
    default: return @7;
    }
}
@end

static void test_outline_attributed_value(void) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 240.0)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    AttrOutline *ds = [AttrOutline new];
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 280;
    [ov addTableColumn:col];
    ov.outlineTableColumn = col;
    ov.dataSource = (id)ds;
    win.contentView = ov;
    [win makeKeyAndOrderFront:nil];
    pump();
    NSTextField *c0 = (NSTextField *)[ov viewAtColumn:0 row:0 makeIfNecessary:NO];
    NSTextField *c1 = (NSTextField *)[ov viewAtColumn:0 row:1 makeIfNecessary:NO];
    NSTextField *c2 = (NSTextField *)[ov viewAtColumn:0 row:2 makeIfNecessary:NO];
    ASSERT_TRUE(c0 && c1 && c2);
    ASSERT_STR_EQ([c0.stringValue UTF8String], "Section");
    /* (a field takes the font of the beginning of an attributed string) */
    ASSERT_TRUE(is_bold(c0));
    ASSERT_DOUBLE_EQ(c0.font.pointSize, 13.0, 0.01);
    ASSERT_STR_EQ([c1.stringValue UTF8String], "Leaf");
    ASSERT_TRUE(!is_bold(c1));
    ASSERT_STR_EQ([c2.stringValue UTF8String], "7");
    [win close];
}

/* The text of the selected row of a source list is bold and that of the others regular, in the same font family */
static void test_source_list_selected_row_is_bold(void) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 240.0)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    static AttrOutline *ds;
    ds = [AttrOutline new];
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    ov.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 280;
    [ov addTableColumn:col];
    ov.outlineTableColumn = col;
    ov.dataSource = (id)ds;
    win.contentView = ov;
    [win makeKeyAndOrderFront:nil];
    pump();
    NSTextField *leaf = (NSTextField *)[ov viewAtColumn:0 row:1 makeIfNecessary:NO];
    NSTextField *other = (NSTextField *)[ov viewAtColumn:0 row:2 makeIfNecessary:NO];
    ASSERT_TRUE(!leaf.font.isBold && !other.font.isBold);
    NSString *family = [NSFont systemFontOfSize:13.0].fontName;
    [ov selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    pump();
    ASSERT_TRUE(leaf.font.isBold);
    ASSERT_TRUE(!other.font.isBold);
    ASSERT_STR_EQ([leaf.font.fontName UTF8String], [family UTF8String]);
    ASSERT_DOUBLE_EQ(leaf.font.pointSize, 13.0, 0.01);
    [ov selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    pump();
    ASSERT_TRUE(!leaf.font.isBold);
    ASSERT_TRUE(other.font.isBold);
    [win close];
}

void run_table_attributed_tests(void) {
    RUN_TEST(test_source_list_selected_row_is_bold);
    RUN_TEST(test_attributed_value_shows_its_string_in_bold);
    RUN_TEST(test_attributed_value_after_reload_data);
    RUN_TEST(test_refresh_of_values_applies_the_attributes);
    RUN_TEST(test_number_and_nil_values_are_unchanged);
    RUN_TEST(test_editable_cell_field_has_the_plain_string);
    RUN_TEST(test_outline_attributed_value);
}
