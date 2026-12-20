/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A cell value which is an NSAttributedString (a section title row of a table, bold): the label shows its string, not
 * the description of the object, with its font attributes (weight, style, size, family) as Pango attributes; the
 * values read again after -reloadData get the same; an editable cell shows the plain string in its field; an outline
 * view does the same; NSString, NSNumber and nil values are as before (plain text, no attributes). Suite
 * "tableattributed" (--suite=tableattributed).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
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

static GtkWidget *first_of(GtkWidget *w, BOOL (*match)(GtkWidget *)) {
    if (match(w)) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *f = first_of(c, match);
        if (f) return f;
    }
    return NULL;
}
static BOOL is_label(GtkWidget *w) { return GTK_IS_LABEL(w); }
static BOOL is_entry(GtkWidget *w) { return GTK_IS_ENTRY(w); }

static GtkWidget *row_label(GtkWidget *list, int row) {
    return first_of(_cr_gtk_test_list_row(list, row), is_label);
}

/* the weight of the label's attributes, or 0 when it has none */
static int label_weight(GtkWidget *label) {
    PangoAttrList *attrs = gtk_label_get_attributes(GTK_LABEL(label));
    if (!attrs) return 0;
    int weight = 0;
    PangoAttrIterator *it = pango_attr_list_get_iterator(attrs);
    PangoAttribute *a = pango_attr_iterator_get(it, PANGO_ATTR_WEIGHT);
    if (a) weight = ((PangoAttrInt *)a)->value;
    pango_attr_iterator_destroy(it);
    return weight;
}

typedef struct {
    NSWindow *window;
    AttrTable *ds;
    NSTableView *table;
    GtkWidget *list;
} Fixture;

static Fixture fixture(BOOL attributed, BOOL editable) {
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
    pump(30);
    f.list = _cr_gtk_test_find([f.table _gtkWidget], _CR_TEST_LIST_BOX);
    return f;
}

static void test_attributed_value_shows_its_string_in_bold(void) {
    Fixture f = fixture(YES, NO);
    GtkWidget *l = row_label(f.list, 0);
    ASSERT_TRUE(l != NULL);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(l)), "Metadata");
    ASSERT_TRUE(label_weight(l) >= PANGO_WEIGHT_BOLD);
    /* the other rows are plain */
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(row_label(f.list, 1))), "Plain");
    ASSERT_EQ(label_weight(row_label(f.list, 1)), 0);
}

static void test_attributed_value_after_reload_data(void) {
    Fixture f = fixture(NO, NO);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(row_label(f.list, 0))), "Metadata");
    ASSERT_EQ(label_weight(row_label(f.list, 0)), 0);
    f.ds.attributed = YES;
    [f.table reloadData];
    pump(30);
    f.list = _cr_gtk_test_find([f.table _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *l = row_label(f.list, 0);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(l)), "Metadata");
    ASSERT_TRUE(label_weight(l) >= PANGO_WEIGHT_BOLD);
    /* and back to a plain string: the attributes go */
    f.ds.attributed = NO;
    [f.table reloadData];
    pump(30);
    f.list = _cr_gtk_test_find([f.table _gtkWidget], _CR_TEST_LIST_BOX);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(row_label(f.list, 0))), "Metadata");
    ASSERT_EQ(label_weight(row_label(f.list, 0)), 0);
}

/* the values are read again in the main loop after the rows are built: the label made from a plain value gets the
   attributes of the value read then */
static void test_refresh_of_values_applies_the_attributes(void) {
    Fixture f = fixture(NO, NO);
    f.ds.attributed = YES;
    [f.table reloadData];
    /* the rows exist now, the refresh in the idle handler has not run */
    for (int i = 0; i < 40; i++) { g_main_context_iteration(NULL, FALSE); }
    pump(10);
    f.list = _cr_gtk_test_find([f.table _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *l = row_label(f.list, 0);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(l)), "Metadata");
    ASSERT_TRUE(label_weight(l) >= PANGO_WEIGHT_BOLD);
}

static void test_number_and_nil_values_are_unchanged(void) {
    Fixture f = fixture(YES, NO);
    GtkWidget *n = row_label(f.list, 2);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(n)), "42");
    ASSERT_EQ(label_weight(n), 0);
    GtkWidget *z = row_label(f.list, 3);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(z)), "");
    ASSERT_EQ(label_weight(z), 0);
}

static void test_editable_cell_field_has_the_plain_string(void) {
    Fixture f = fixture(YES, YES);
    GtkWidget *e = first_of(_cr_gtk_test_list_row(f.list, 0), is_entry);
    ASSERT_TRUE(e != NULL);
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(e), "Metadata");
    /* after the refresh too */
    pump(20);
    e = first_of(_cr_gtk_test_list_row(f.list, 0), is_entry);
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(e), "Metadata");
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
    pump(30);
    /* (the outline is made of views: the labels are those of its cells) */
    NSView *c0 = [ov viewAtColumn:0 row:0 makeIfNecessary:NO];
    NSView *c1 = [ov viewAtColumn:0 row:1 makeIfNecessary:NO];
    NSView *c2 = [ov viewAtColumn:0 row:2 makeIfNecessary:NO];
    ASSERT_TRUE(c0 && c1 && c2);
    GtkWidget *l0 = [c0 _gtkWidget];
    ASSERT_TRUE(l0 != NULL);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(l0)), "Section");
    /* (a field takes the font of the beginning of an attributed string) */
    ASSERT_TRUE([[(NSTextField *)c0 font].fontName isEqualToString:[NSFont boldSystemFontOfSize:13.0].fontName]);
    ASSERT_DOUBLE_EQ([(NSTextField *)c0 font].pointSize, 13.0, 0.01);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL([c1 _gtkWidget])), "Leaf");
    ASSERT_TRUE(![[(NSTextField *)c1 font].fontName isEqualToString:[NSFont boldSystemFontOfSize:13.0].fontName]);
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL([c2 _gtkWidget])), "7");
}

void run_table_attributed_tests(void) {
    RUN_TEST(test_attributed_value_shows_its_string_in_bold);
    RUN_TEST(test_attributed_value_after_reload_data);
    RUN_TEST(test_refresh_of_values_applies_the_attributes);
    RUN_TEST(test_number_and_nil_values_are_unchanged);
    RUN_TEST(test_editable_cell_field_has_the_plain_string);
    RUN_TEST(test_outline_attributed_value);
}
