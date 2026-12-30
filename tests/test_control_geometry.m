/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The geometry of controls which are native widgets, the same on GTK 3 and GTK 4. On GTK 4 the coordinates of a widget
 * start inside its CSS padding and border, and a size request leaves those out, while a view is the whole widget:
 *  - the bounds of a control converted to its superview are its frame, a popover and a point land on the right place;
 *  - the text of an editable cell is on the line of the text of the other cells of the row, while edited too;
 *  - -hitTest: of a table with a header, in a scroll view in a tab view, finds the field at a point;
 *  - the segments of a segmented control are as wide as they were set;
 *  - a button which is too narrow for its picture and the padding of the theme shows the whole picture;
 *  - a low slider shows its track and its knob;
 *  - the title of a pop-up button is on the line of the title of a push button of the same height, also in a frame
 *    which is lower than the button.
 * Suite "controlgeometry" (--suite=controlgeometry).
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "render_view.h"
#import "system_font_measure.h"
#import "test_harness.h"

/* Runs the main loop until nothing is left to do, ms at most: the layout and the first frames of a new window */
static void pump_idle(int ms) {
    cr_test_pump_steps_until_quiet(ms, 1000);
}

static NSWindow *open_window(CGFloat width, CGFloat height) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

/* --- Conversion --- */

static NSArray<NSView *> *make_controls(NSView *content) {
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(20, 20, 200, 36)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 60, 200, 24)];
    NSButton *button = [NSButton buttonWithTitle:@"Button" target:nil action:NULL];
    button.frame = NSMakeRect(20, 100, 120, 28);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 140, 160, 26) pullsDown:NO];
    [popup addItemsWithTitles:@[ @"One", @"Two" ]];
    NSTextField *label = [NSTextField labelWithString:@"Label"];
    label.frame = NSMakeRect(20, 180, 120, 18);
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 210, 160, 24)];
    NSArray<NSView *> *controls = @[ slider, field, button, popup, label, search ];
    for (NSView *view in controls) [content addSubview:view];
    return controls;
}

static void test_the_bounds_of_a_control_convert_to_its_frame(void) {
    NSWindow *window = open_window(300, 260);
    NSArray<NSView *> *controls = make_controls(window.contentView);
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    int wrong = 0;
    for (NSView *view in controls) {
        NSRect frame = view.frame, up = [view convertRect:view.bounds toView:view.superview];
        NSRect down = [view convertRect:frame fromView:view.superview], bounds = view.bounds;
        if (fabs(up.origin.x - frame.origin.x) > 0.5 || fabs(up.origin.y - frame.origin.y) > 0.5 ||
            fabs(up.size.width - frame.size.width) > 0.5 || fabs(up.size.height - frame.size.height) > 0.5 ||
            fabs(down.origin.x - bounds.origin.x) > 0.5 || fabs(down.origin.y - bounds.origin.y) > 0.5) {
            fprintf(stderr, "    %s: frame %g %g %g %g, converted %g %g %g %g\n", class_getName([view class]),
                    frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                    up.origin.x, up.origin.y, up.size.width, up.size.height);
            wrong++;
        }
    }
    ASSERT_EQ(wrong, 0);
    [window close];
}

/* What a popover on a control points at is that part of the control, wherever the widget's own coordinates start */
static void test_a_popover_points_at_the_rect_of_a_control(void) {
    NSWindow *window = open_window(300, 260);
    NSArray<NSView *> *controls = make_controls(window.contentView);
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    int wrong = 0;
    for (NSView *view in controls) {
        NSPopover *popover = [NSPopover new];
        NSViewController *controller = [NSViewController new];
        controller.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 60, 30)];
        popover.contentViewController = controller;
        [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
        pump_idle(20);
#if CR_GTK == 4
        /* the last child of the widget (a pop-up button has a popover of its own before it) */
        GtkWidget *widget = gtk_widget_get_last_child([view _gtkWidget]);
        ASSERT_TRUE(widget && GTK_IS_POPOVER(widget));
#else
        GtkWidget *widget = _cr_gtk_test_find([view _gtkWidget], _CR_TEST_POPOVER);
#endif
        GdkRectangle rect = { 0, 0, 0, 0 };
        double x = 0, y = 0;
        ASSERT_TRUE(widget != NULL);
        ASSERT_TRUE(_cr_gtk_test_popover_pointing_to(widget, &rect));
        ASSERT_TRUE(_cr_gtk_translate_point([view _gtkWidget], [window.contentView _gtkWidget], rect.x, rect.y, &x, &y));
        CGFloat top = window.contentView.bounds.size.height - NSMaxY(view.frame);
        if (fabs(x - view.frame.origin.x) > 0.5 || fabs(y - top) > 0.5) {
            fprintf(stderr, "    %s: points at %g %g, the view is at %g %g\n", class_getName([view class]), x, y,
                    view.frame.origin.x, top);
            wrong++;
        }
        [popover close];
        pump_idle(20);
    }
    ASSERT_EQ(wrong, 0);
    [window close];
}

/* --- Tables --- */

@interface ControlGeometryRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation ControlGeometryRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return 6;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    return @"Hxgp";
}
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
}
@end

static ControlGeometryRows *g_rows;

/* A table of names and values (the values can be edited), with a header, in a scroll view in a tab view */
static NSWindow *open_table(CGFloat fontSize, CGFloat rowHeight, NSTableView **outTable) {
    g_rows = [ControlGeometryRows new];
    NSWindow *window = open_window(440, 260);
    NSTableView *table = [NSTableView new];
    table.intercellSpacing = NSMakeSize(3, 2);
    table.rowHeight = rowHeight;
    for (int i = 0; i < 2; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:i ? @"value" : @"name"];
        column.title = column.identifier;
        column.width = i ? 220 : 120;
        column.editable = i == 1;
        column.dataCell = [[NSTextFieldCell alloc] init]; /* (a column has none by itself here) */
        [column.dataCell setFont:[NSFont systemFontOfSize:fontSize]];
        [table addTableColumn:column];
    }
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    scroll.documentView = table;
    table.delegate = g_rows;
    table.dataSource = g_rows;
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(10, 10, 420, 240)];
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:@"one"];
    item.label = @"One";
    item.view = scroll;
    [tabs addTabViewItem:item];
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump_idle(200);
    *outTable = table;
    return window;
}

/* The first and the last row of pixels with ink in a cell */
static void ink_rows(CRRender r, NSRect rect, int *first, int *last) {
    *first = *last = -1;
    for (int y = (int)rect.origin.y; y < (int)NSMaxY(rect); y++) {
        if (render_ink(r, NSMakeRect(rect.origin.x, y, rect.size.width, 1)) == 0) continue;
        if (*first < 0) *first = y;
        *last = y;
    }
}

static void check_lines(CGFloat fontSize, CGFloat rowHeight) {
    render_prepare_colours();
    NSTableView *table = nil;
    NSWindow *window = open_table(fontSize, rowHeight, &table);
    int lineTop = -1, lineBottom = -1; /* of the name while its row is not selected */
    for (int editing = 0; editing < 2; editing++) {
        if (editing) {
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
            [table editColumn:1 row:2 withEvent:nil select:NO];
            pump_idle(100);
            ASSERT_EQ(table.editedRow, 2);
        }
        CRRender r = render_view(table);
        ASSERT_TRUE(r.pixels != NULL);
        /* (inside the frame of the edit, and only the first letters: the caret is at one end) */
        NSRect name = NSInsetRect([table frameOfCellAtColumn:0 row:2], 3, 1);
        NSRect value = NSInsetRect([table frameOfCellAtColumn:1 row:2], 3, 1);
        name.size.width = value.size.width = 12;
        int nameTop, nameBottom, valueTop, valueBottom;
        ink_rows(r, name, &nameTop, &nameBottom);
        ink_rows(r, value, &valueTop, &valueBottom);
        render_free(r);
        printf("    font %g, editing %d: name %d..%d, value %d..%d\n", fontSize, editing, nameTop, nameBottom, valueTop,
               valueBottom);
        /* (in the selected row the name is light on dark, where a faint edge of a letter may be lost) */
        if (!editing) {
            lineTop = nameTop;
            lineBottom = nameBottom;
        }
        ASSERT_TRUE(lineTop >= 0);
        ASSERT_EQ(valueTop, lineTop);
        ASSERT_EQ(valueBottom, lineBottom);
    }
    [window close];
}

/* Rows a little higher than the font's size, and rows one point lower than the line of the font, where the two widgets
   of a row have to place a line which does not fit */
static void test_the_text_of_an_editable_cell_is_on_the_line_of_the_others(void) {
    check_lines(13, 13 + 4);
    check_lines(13, system_font_line_height(13) - 1);
}

static void test_the_small_text_of_an_editable_cell_is_on_the_line_of_the_others(void) {
    check_lines(11, 11 + 4);
    check_lines(11, system_font_line_height(11) - 1);
}

static void test_hit_test_finds_the_field_of_a_table_with_a_header_in_a_tab_view(void) {
    NSTableView *table = nil;
    NSWindow *window = open_table(13, 13 + 4, &table);
    int wrong = 0;
    for (NSInteger row = 0; row < 6; row++) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        NSView *field = [table viewAtColumn:1 row:row makeIfNecessary:NO];
        ASSERT_TRUE([field isKindOfClass:[NSTextField class]]);
        NSRect cell = [table frameOfCellAtColumn:1 row:row];
        NSPoint middle = NSMakePoint(NSMidX(cell), NSMidY(cell));
        NSView *root = window.contentView;
        NSView *direct = [table hitTest:[table convertPoint:middle toView:table.superview]];
        /* (as for the location of an event, which is in the window's coordinates) */
        NSPoint inWindow = [table convertPoint:middle toView:nil];
        ASSERT_TRUE([table hitTest:[table.superview convertPoint:inWindow fromView:nil]] == direct);
        NSView *fromTop =[root hitTest:[table convertPoint:middle toView:root.superview]];
        NSPoint inField = [field convertPoint:middle fromView:table];
        if (direct != field || fromTop != field || !NSPointInRect(inField, field.bounds)) {
            fprintf(stderr, "    row %ld: hit %s, from the content view %s, point in the field %g %g of %g x %g\n", (long)row,
                    direct ? class_getName([direct class]) : "nil", fromTop ? class_getName([fromTop class]) : "nil",
                    inField.x, inField.y, field.bounds.size.width, field.bounds.size.height);
            wrong++;
        }
    }
    ASSERT_EQ(wrong, 0);
    [window close];
}

/* --- Segments --- */

static NSSegmentedControl *add_segments(NSView *content, CGFloat y, NSInteger count, BOOL pictures) {
    NSSegmentedControl *control = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(10, y, 24 * count, 24)];
    control.segmentStyle = NSSegmentStyleRounded;
    control.trackingMode = NSSegmentSwitchTrackingMomentary;
    control.segmentCount = count;
    for (NSInteger i = 0; i < count; i++) {
        if (pictures) {
            NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                [[NSColor blackColor] setFill];
                [NSBezierPath fillRect:NSInsetRect(rect, 3, 3)];
                return YES;
            }];
            image.template = YES;
            [control setImage:image forSegment:i];
        }
        [control setWidth:24 forSegment:i];
    }
    [content addSubview:control];
    return control;
}

static void test_segments_are_as_wide_as_they_were_set(void) {
    NSWindow *window = open_window(300, 120);
    NSSegmentedControl *five = add_segments(window.contentView, 80, 5, YES);
    NSSegmentedControl *one = add_segments(window.contentView, 40, 1, YES);
    NSSegmentedControl *empty = add_segments(window.contentView, 10, 2, NO);
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    printf("    five %g, one %g, two without pictures %g\n", five.intrinsicContentSize.width, one.intrinsicContentSize.width,
           empty.intrinsicContentSize.width);
    ASSERT_DOUBLE_EQ(five.intrinsicContentSize.width, 120, 0.5);
    ASSERT_DOUBLE_EQ(one.intrinsicContentSize.width, 24, 0.5);
    ASSERT_DOUBLE_EQ(empty.intrinsicContentSize.width, 48, 0.5);
    /* 0 is the width of the content again */
    for (NSInteger i = 0; i < 5; i++) [five setWidth:0 forSegment:i];
    pump_idle(20);
    ASSERT_TRUE(five.intrinsicContentSize.width >= 5 * 16);
    ASSERT_TRUE(five.intrinsicContentSize.width < 120 + 5);
    [window close];
}

/* --- A narrow button with a picture --- */

/* The size of the black part of what the view draws */
static NSSize black_size(NSView *view) {
    CRRender r = render_view(view);
    int x0 = r.width, y0 = r.height, x1 = -1, y1 = -1;
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            if (render_luminance(render_pixel(r, x, y)) > 0.2) continue;
            x0 = MIN(x0, x);
            y0 = MIN(y0, y);
            x1 = MAX(x1, x);
            y1 = MAX(y1, y);
        }
    }
    render_free(r);
    return x1 < 0 ? NSZeroSize : NSMakeSize(x1 - x0 + 1, y1 - y0 + 1);
}

/* A button which is narrower than its picture and the padding of the theme shows the whole picture all the same, and is
   still measured with the padding, so it gets its usual width again when it may */
static void test_a_narrow_button_shows_its_whole_picture(void) {
    NSWindow *window = open_window(300, 120);
    NSImage *image = [NSImage imageWithSize:NSMakeSize(14, 14) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] setFill];
        [NSBezierPath fillRect:rect];
        return YES;
    }];
    NSButton *narrow = [NSButton buttonWithImage:image target:nil action:NULL];
    NSButton *wide = [NSButton buttonWithImage:image target:nil action:NULL];
    NSLayoutConstraint *width = [narrow.widthAnchor constraintEqualToConstant:21];
    CGFloat x = 20;
    for (NSButton *button in @[ narrow, wide ]) {
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [window.contentView addSubview:button];
        [button.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:x].active = YES;
        [button.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:20].active = YES;
        x += 100;
    }
    width.active = YES;
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    NSSize inNarrow = black_size(narrow), inWide = black_size(wide);
    CGFloat narrowWidth = narrow.frame.size.width, wideWidth = wide.frame.size.width;
    NSSize narrowIntrinsic = narrow.intrinsicContentSize, wideIntrinsic = wide.intrinsicContentSize;
    width.constant = 60;
    pump_idle(100);
    NSSize widened = black_size(narrow);
    CGFloat widenedWidth = narrow.frame.size.width;
    width.constant = 21;
    pump_idle(100);
    NSSize again = black_size(narrow);
    /* without the constraint it is as wide as the other one */
    width.active = NO;
    pump_idle(100);
    CGFloat freeWidth = narrow.frame.size.width;
    printf("    picture %g x %g in %g, %g x %g in %g, %g x %g in %g; intrinsic %g and %g, free %g\n", inNarrow.width,
           inNarrow.height, narrowWidth, inWide.width, inWide.height, wideWidth, widened.width, widened.height, widenedWidth,
           narrowIntrinsic.width, wideIntrinsic.width, freeWidth);
    [window close];
    ASSERT_DOUBLE_EQ(narrowWidth, 21, 0.5);
    ASSERT_DOUBLE_EQ(inWide.width, 14, 0.5);
    ASSERT_DOUBLE_EQ(inWide.height, 14, 0.5);
    /* (a point less: in the odd width the picture may start at half a point, which blurs its edges) */
    ASSERT_DOUBLE_EQ(inNarrow.width, inWide.width, 1.1);
    ASSERT_DOUBLE_EQ(inNarrow.height, inWide.height, 1.1);
    ASSERT_DOUBLE_EQ(narrowIntrinsic.width, wideIntrinsic.width, 0.5);
    ASSERT_DOUBLE_EQ(narrowIntrinsic.height, wideIntrinsic.height, 0.5);
    ASSERT_DOUBLE_EQ(widenedWidth, 60, 0.5);
    ASSERT_DOUBLE_EQ(widened.width, inWide.width, 0.5);
    ASSERT_DOUBLE_EQ(again.width, inNarrow.width, 0.5);
    ASSERT_DOUBLE_EQ(freeWidth, wideWidth, 0.5);
}

/* The picture of a button has the size of its image in points, whatever that is: smaller or larger than an icon of GTK, wider
   than high or the other way round, alone or beside a title */
static void test_the_picture_of_a_button_has_its_size_in_points(void) {
    static const CGFloat sizes[][2] = { { 10, 10 }, { 14, 14 }, { 16, 16 }, { 20, 20 }, { 30, 12 }, { 8, 18 } };
    enum { COUNT = sizeof(sizes) / sizeof(sizes[0]) };
    NSWindow *window = open_window(300, 40 * COUNT + 20);
    NSButton *alone[COUNT], *titled[COUNT];
    for (int i = 0; i < COUNT; i++) {
        NSImage *image = [NSImage imageWithSize:NSMakeSize(sizes[i][0], sizes[i][1]) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [[NSColor blackColor] setFill];
            [NSBezierPath fillRect:rect];
            return YES;
        }];
        alone[i] = [NSButton buttonWithImage:image target:nil action:NULL];
        titled[i] = [NSButton buttonWithTitle:@" " image:image target:nil action:NULL];
        alone[i].frame = NSMakeRect(10, 10 + 40 * i, 80, 30);
        titled[i].frame = NSMakeRect(110, 10 + 40 * i, 120, 30);
        [window.contentView addSubview:alone[i]];
        [window.contentView addSubview:titled[i]];
    }
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    int wrong = 0;
    for (int i = 0; i < COUNT; i++) {
        NSSize one = black_size(alone[i]), two = black_size(titled[i]);
        printf("    %g x %g: %g x %g, with a title %g x %g\n", sizes[i][0], sizes[i][1], one.width, one.height, two.width, two.height);
        /* (a point less: a picture which starts at half a point has blurred edges) */
        if (fabs(one.width - sizes[i][0]) > 1.1 || fabs(one.height - sizes[i][1]) > 1.1) wrong++;
        if (fabs(two.width - sizes[i][0]) > 1.1 || fabs(two.height - sizes[i][1]) > 1.1) wrong++;
    }
    [window close];
    ASSERT_EQ(wrong, 0);
}

/* --- The height of a slider --- */

/* What a slider draws: the size of all of it, along its length and across, and how thick the track is a quarter of the
   way along, where the knob is not */
typedef struct {
    int length, across, track;
} SliderInk;

static SliderInk slider_ink(NSSlider *slider) {
    CRRender r = render_view(slider);
    BOOL vertical = slider.isVertical;
    int length = vertical ? r.height : r.width, across = vertical ? r.width : r.height;
    int l0 = length, l1 = -1, a0 = across, a1 = -1, track = 0;
    for (int l = 0; l < length; l++) {
        for (int a = 0; a < across; a++) {
            unsigned p = vertical ? render_pixel(r, a, l) : render_pixel(r, l, a);
            if (render_colour_distance(p, 0xffffff) < 40) continue;
            l0 = MIN(l0, l);
            l1 = MAX(l1, l);
            a0 = MIN(a0, a);
            a1 = MAX(a1, a);
            if (l == length / 4) track++;
        }
    }
    render_free(r);
    SliderInk ink = { l1 < 0 ? 0 : l1 - l0 + 1, a1 < 0 ? 0 : a1 - a0 + 1, track };
    return ink;
}

/* A slider shows its track and its knob also in a low frame (the padding which themes give it left no room for them), and
   wants no more than the knob needs */
static void test_a_low_slider_is_drawn(void) {
    render_prepare_colours();
    static const CGFloat sizes[] = { 40, 34, 24, 20, 16 };
    enum { COUNT = sizeof(sizes) / sizeof(sizes[0]) };
    NSWindow *window = open_window(420, 260);
    NSSlider *sliders[2][COUNT];
    CGFloat at = 10;
    for (int i = 0; i < COUNT; i++) {
        for (int vertical = 0; vertical < 2; vertical++) {
            NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:NULL];
            slider.vertical = vertical;
            slider.frame = vertical ? NSMakeRect(200 + at, 20, sizes[i], 160) : NSMakeRect(10, at, 160, sizes[i]);
            [window.contentView addSubview:slider];
            sliders[vertical][i] = slider;
        }
        at += sizes[i] + 2;
    }
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    int wrong = 0;
    for (int vertical = 0; vertical < 2; vertical++) {
        for (int i = 0; i < COUNT; i++) {
            SliderInk ink = slider_ink(sliders[vertical][i]);
            printf("    %s, %g: drawn %d long, %d across, the track %d\n", vertical ? "upright" : "level", sizes[i],
                   ink.length, ink.across, ink.track);
            if (ink.length < 130 || ink.across < MIN(sizes[i], 16) - 2 || ink.track < 2 || ink.track > 8) wrong++;
        }
    }
    CGFloat height = sliders[0][0].fittingSize.height, width = sliders[1][0].fittingSize.width;
    printf("    wants %g and %g\n", height, width);
    [window close];
    ASSERT_EQ(wrong, 0);
    ASSERT_DOUBLE_EQ(height, 16, 1);
    ASSERT_DOUBLE_EQ(width, 16, 1);
}

/* The control size of a slider: 16, 14 or 12 points across the track (measured on macOS 27), and the knob is as large as
   that and all of it shows: in a frame of that size as much is drawn as in a high one. Tick marks, which are not drawn,
   change nothing. */
static void test_the_control_size_of_a_slider(void) {
    render_prepare_colours();
    static const NSUInteger controlSizes[] = { NSControlSizeRegular, NSControlSizeSmall, NSControlSizeMini };
    static const int points[] = { 16, 14, 12 };
    int wrong = 0;
    for (int i = 0; i < 3; i++) {
        for (int vertical = 0; vertical < 2; vertical++) {
            for (int ticks = 0; ticks < 2; ticks++) {
                NSWindow *window = open_window(300, 260);
                NSSlider *slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:NULL];
                slider.vertical = vertical;
                slider.controlSize = controlSizes[i];
                if (ticks) slider.numberOfTickMarks = 5;
                slider.frame = vertical ? NSMakeRect(40, 40, 20, 160) : NSMakeRect(40, 40, 160, 20);
                [window.contentView addSubview:slider];
                [window makeKeyAndOrderFront:nil];
                pump_idle(60);
                NSSize wants = slider.intrinsicContentSize; /* (GTK 3 knows no size of a widget which never showed) */
                CGFloat across = vertical ? wants.width : wants.height;
                slider.frame = vertical ? NSMakeRect(40, 40, across, 160) : NSMakeRect(40, 40, 160, across);
                pump_idle(60);
                SliderInk low = slider_ink(slider);
                slider.frame = vertical ? NSMakeRect(40, 40, 40, 160) : NSMakeRect(40, 40, 160, 40);
                pump_idle(60);
                SliderInk high = slider_ink(slider);
                printf("    %d points, %s%s: wants %g, drawn %d, in a high frame %d\n", points[i], vertical ? "upright" : "level",
                       ticks ? ", tick marks" : "", across, low.across, high.across);
                if (across != points[i] || abs(low.across - points[i]) > 1 || abs(high.across - low.across) > 1) wrong++;
                [window close];
            }
        }
    }
    ASSERT_EQ(wrong, 0);
}

/* --- Pop-up buttons --- */

/* A push button, a pop-up button and a pull-down button at one place from the top, `height` high (0: their own). The
   titles have no descenders, so their ink is the capitals only. */
static void check_popup_titles(CGFloat fontSize, CGFloat height) {
    NSWindow *window = open_window(400, 60);
    NSView *content = window.contentView;
    NSButton *push = [NSButton buttonWithTitle:@"HHHH" target:nil action:NULL];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    NSPopUpButton *pull = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    [popup addItemWithTitle:@"HHHH"];
    [pull addItemWithTitle:@"HHHH"];
    NSArray<NSControl *> *buttons = @[ push, popup, pull ];
    for (NSControl *button in buttons) {
        button.font = [NSFont systemFontOfSize:fontSize];
        [content addSubview:button];
    }
    /* (the natural height is that of the push button) */
    CGFloat own = push.intrinsicContentSize.height;
    CGFloat h = height > 0 ? height : own;
    for (NSUInteger i = 0; i < buttons.count; i++) {
        ASSERT_EQ(buttons[i].intrinsicContentSize.height, own);
        buttons[i].frame = NSMakeRect(10 + 130 * i, 10, 120, h);
    }
    [window makeKeyAndOrderFront:nil];
    pump_idle(100);
    CRRender r = render_view(content);
    ASSERT_TRUE(r.pixels != NULL);
    int tops[3], bottoms[3];
    for (NSUInteger i = 0; i < buttons.count; i++) {
        NSRect rect = render_rect_of(content, buttons[i], buttons[i].bounds);
        /* (inside the border, and left of the arrow of a pop-up button) */
        ink_rows(r, NSMakeRect(rect.origin.x + 7, rect.origin.y + 2, 60, rect.size.height - 4), &tops[i], &bottoms[i]);
    }
    render_free(r);
    printf("    font %g, height %g: push %d..%d, pop-up %d..%d, pull-down %d..%d\n", fontSize, h, tops[0], bottoms[0],
           tops[1], bottoms[1], tops[2], bottoms[2]);
    for (NSUInteger i = 1; i < buttons.count; i++) {
        ASSERT_TRUE(tops[0] >= 0);
        ASSERT_EQ(tops[i], tops[0]);
        ASSERT_EQ(bottoms[i], bottoms[0]);
    }
    [window close];
}

static void test_the_title_of_a_popup_button_is_centred_at_every_height(void) {
    render_prepare_colours();
    /* the fonts of the regular, small and mini control sizes */
    const CGFloat fonts[] = { 13, 11, 9 }, heights[] = { 0, 16, 18, 19, 21, 30 };
    for (int f = 0; f < 3; f++) {
        for (int h = 0; h < 6; h++) check_popup_titles(fonts[f], heights[h]);
    }
}

void run_control_geometry_tests(void) {
    RUN_TEST(test_the_title_of_a_popup_button_is_centred_at_every_height);
    RUN_TEST(test_a_low_slider_is_drawn);
    RUN_TEST(test_the_control_size_of_a_slider);
    RUN_TEST(test_the_picture_of_a_button_has_its_size_in_points);
    RUN_TEST(test_a_narrow_button_shows_its_whole_picture);
    RUN_TEST(test_the_bounds_of_a_control_convert_to_its_frame);
    RUN_TEST(test_a_popover_points_at_the_rect_of_a_control);
    RUN_TEST(test_the_text_of_an_editable_cell_is_on_the_line_of_the_others);
    RUN_TEST(test_the_small_text_of_an_editable_cell_is_on_the_line_of_the_others);
    RUN_TEST(test_hit_test_finds_the_field_of_a_table_with_a_header_in_a_tab_view);
    RUN_TEST(test_segments_are_as_wide_as_they_were_set);
}
