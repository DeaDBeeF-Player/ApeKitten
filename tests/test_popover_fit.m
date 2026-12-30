/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Popovers whose content is laid out by Auto Layout (no frame given) and editable text fields: the popover is as big as
 * the content's fitting size, grows and shrinks with the content, follows preferredContentSize and stays where its
 * anchor is; a text field is as high as AppKit's (24 points, as measured with the macOS 27 SDK; 22 with older ones),
 * its text is centred between the top and the bottom and inset from the left, the placeholder starts at the same x as
 * the text, and no descender is clipped. The sample content is a small rename form. Suite
 * "popoverfit" (--suite=popoverfit; "popover_fit" in the Windows test program, which runs the same tests; the pixels of the fields are checked on GTK
 * only: Windows draws them with the system's edit control).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include "render_view.h"
#ifndef _WIN32
#import "system_font_measure.h"
#endif
#ifdef _WIN32
#import "win32/test_png.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include "win32/quiet_pump.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(80);
#else
    cr_test_pump_steps_until_quiet(60, 1000);
#endif
}

@interface CRFitContent : NSObject
@property (nonatomic, strong) NSView *root;
@property (nonatomic, strong) NSTextField *label, *field;
@property (nonatomic, strong) NSButton *ok, *cancel;
@end
@implementation CRFitContent
@end

/* The content of a rename popover, as a program builds it: an Auto Layout view with an initial frame of 276 x 65 */
static CRFitContent *rename_content(void) {
    CRFitContent *c = [CRFitContent new];
    NSView *rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 276, 65)];
    NSTextField *label = [NSTextField labelWithString:@"Rename Gallery:"];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    NSTextField *field = [NSTextField textFieldWithString:@"Gallery 1"];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.lineBreakMode = NSLineBreakByClipping;
    field.cell.scrollable = YES;
    [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:nil action:nil];
    ok.translatesAutoresizingMaskIntoConstraints = NO;
    ok.keyEquivalent = @"\r";
    [ok setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:nil action:nil];
    cancel.translatesAutoresizingMaskIntoConstraints = NO;
    [cancel setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    [rootView addSubview:label];
    [rootView addSubview:field];
    [rootView addSubview:cancel];
    [rootView addSubview:ok];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:rootView.leadingAnchor constant:8],
        [field.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:8],
        [field.trailingAnchor constraintEqualToAnchor:rootView.trailingAnchor constant:-8],
        [field.topAnchor constraintEqualToAnchor:rootView.topAnchor constant:8],
        [field.firstBaselineAnchor constraintEqualToAnchor:label.firstBaselineAnchor],
        [field.widthAnchor constraintGreaterThanOrEqualToConstant:152],
        [ok.topAnchor constraintEqualToAnchor:field.bottomAnchor constant:8],
        [ok.trailingAnchor constraintEqualToAnchor:field.trailingAnchor],
        [ok.bottomAnchor constraintEqualToAnchor:rootView.bottomAnchor constant:-8],
        [ok.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:14],
        [cancel.bottomAnchor constraintEqualToAnchor:ok.bottomAnchor],
    ]];
    c.root = rootView;
    c.label = label;
    c.field = field;
    c.ok = ok;
    c.cancel = cancel;
    return c;
}

static NSWindow *new_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 500, 300)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* The content is measured: the popover is as big as the constraints make it (not the 276 x 65 of the frame it was
   created with), and the views are laid out inside */
static void test_auto_layout_content_is_measured(void) {
    NSWindow *window = new_window();
    CRFitContent *c = rename_content();
    NSViewController *controller = [NSViewController new];
    controller.view = c.root;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(popover.shown);

    NSSize size = c.root.frame.size;
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, size));
    NSRect label = c.label.frame, field = c.field.frame, cancel = c.cancel.frame, ok = c.ok.frame;
    /* the editable field is as high as AppKit's (22 to 24 points, never the 34 of a stock GTK entry) */
    ASSERT_TRUE(field.size.height >= 22 && field.size.height <= 26);
    ASSERT_TRUE(ok.size.height >= 22 && ok.size.height <= 26);
    ASSERT_DOUBLE_EQ(field.size.height, ok.size.height, 2);
    /* the constraints: 8 around, the label and the field side by side, the buttons below, the field at least 152 wide */
    ASSERT_DOUBLE_EQ(label.origin.x, 8, 3); /* AppKit: the label's frame starts 2 left of its alignment rect */
    ASSERT_DOUBLE_EQ(field.origin.x - NSMaxX(label), 8, 3);
    ASSERT_DOUBLE_EQ(NSMaxX(field), size.width - 8, 0.5);
    ASSERT_TRUE(field.size.width >= 152);
    ASSERT_DOUBLE_EQ(NSMaxX(ok), NSMaxX(field), 0.5);
    ASSERT_DOUBLE_EQ(ok.origin.x - NSMaxX(cancel), 14, 0.5);
    ASSERT_DOUBLE_EQ(ok.origin.y, 8, 0.5);
    ASSERT_DOUBLE_EQ(NSMaxY(field), size.height - 8, 0.5);
    ASSERT_DOUBLE_EQ(NSMinY(field) - NSMaxY(ok), 8, 0.5);
    ASSERT_DOUBLE_EQ(size.height, 24 + field.size.height + ok.size.height, 0.5);
    /* the label sits at the height of the field's text */
    ASSERT_DOUBLE_EQ(NSMidY(label), NSMidY(field), 3);
    [popover close];
    [window close];
}

/* Shows a popover which nobody keeps */
static void show_and_let_go(NSView *view, __weak NSPopover **shown, __weak NSViewController **content) {
    @autoreleasepool {
        NSViewController *controller = [NSViewController new];
        controller.view = rename_content().root;
        NSPopover *popover = [NSPopover new];
        popover.behavior = NSPopoverBehaviorTransient;
        popover.contentViewController = controller;
        [popover showRelativeToRect:NSMakeRect(50, 50, 1, 1) ofView:view preferredEdge:NSRectEdgeMaxY];
        *shown = popover;
        *content = controller;
    }
}

/* As in AppKit a popover stays shown when the program lets go of it (the menu whose action showed it is gone, for
   example), and is released with its content once it has closed: closed by the program or the user, or because the view
   it points at or the window goes away */
static void test_shown_popover_stays_without_an_owner_until_it_closes(void) {
    for (int way = 0; way < 5; way++) {
        __weak NSPopover *popover;
        __weak NSViewController *controller;
        BOOL stayed, shown, gone = YES;
        @autoreleasepool {
            NSWindow *window = way == 4 ? [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 500, 300)
                                                                      styleMask:NSWindowStyleMaskTitled
                                                                        backing:NSBackingStoreBuffered defer:NO]
                                        : new_window();
            window.releasedWhenClosed = NO;
            NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(20, 20, 300, 200)];
            [window.contentView addSubview:view];
            show_and_let_go(view, &popover, &controller);
            @autoreleasepool {
                pump();
                stayed = popover != nil && controller != nil;
                shown = popover.shown && (way == 4 || controller.view.window != nil);
                switch (way) {
                case 0: [popover close]; break;
                case 1: [popover performClose:nil]; break;
                case 2: [view removeFromSuperview]; break;
                default: break; /* 3: the window goes; 4: one which was never on the screen */
                }
            }
            if (way < 3) { /* it goes before the window does */
                @autoreleasepool {
                    pump();
                }
                gone = popover == nil;
            }
            [window close];
        }
        @autoreleasepool {
            pump();
        }
        printf("    way %d: stayed %d, shown %d, gone %d, released %d %d\n", way, stayed, shown, gone, !popover, !controller);
        ASSERT_TRUE(stayed);
        ASSERT_TRUE(shown);
        ASSERT_TRUE(gone);
        ASSERT_TRUE(popover == nil);
        ASSERT_TRUE(controller == nil);
    }
}

/* When the content changes its fitting size the popover follows: it grows with a longer label and shrinks back */
static void test_popover_grows_and_shrinks_with_the_content(void) {
    NSWindow *window = new_window();
    CRFitContent *c = rename_content();
    NSViewController *controller = [NSViewController new];
    controller.view = c.root;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    NSSize before = c.root.frame.size;
    CGFloat labelBefore = c.label.frame.size.width;

    c.label.stringValue = @"Rename the Gallery to something longer:";
    pump();
    NSSize longer = c.root.frame.size;
    ASSERT_TRUE(c.label.frame.size.width > labelBefore + 40);
    /* (the label of a content which is 276 wide, less than its constraints' 280, is squeezed by 5 at first: Windows
       and AppKit keep the frame given, GTK measures) */
    ASSERT_DOUBLE_EQ(longer.width - before.width, c.label.frame.size.width - labelBefore, 5.5);
    ASSERT_DOUBLE_EQ(longer.height, before.height, 0.5);
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, longer));
    ASSERT_DOUBLE_EQ(NSMaxX(c.field.frame), longer.width - 8, 0.5);

    c.label.stringValue = @"Rename Gallery:";
    pump();
    ASSERT_TRUE(NSEqualSizes(c.root.frame.size, before));
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, before));
    [popover close];
    [window close];
}

/* The heights AppKit has (measured on macOS 27 with a label, a text field and a push button of the 13 point system
   font): label 16, field 24 (the rounded bezel too), button 24, and the Rename Gallery content 72 high. A label is as
   high as the line of its font, 16 at least: the desktop's font on GTK may have a higher line */
static void test_label_field_and_content_heights_are_appkits(void) {
    NSWindow *window = new_window();
    NSTextField *label = [NSTextField labelWithString:@"Rename Gallery:"];
    NSTextField *field = [NSTextField textFieldWithString:@"Gallery 1"];
    NSTextField *rounded = [NSTextField textFieldWithString:@"x"];
    rounded.bezelStyle = NSTextFieldRoundedBezel;
    for (NSView *v in @[ label, field, rounded ]) [window.contentView addSubview:v];
    pump();
#ifdef _WIN32
    CGFloat labelHeight = 16;
#else
    CGFloat labelHeight = MAX(16, system_font_line_height(13));
#endif
    ASSERT_DOUBLE_EQ(label.fittingSize.height, labelHeight, 0);
    ASSERT_DOUBLE_EQ(field.fittingSize.height, 24, 0);
    ASSERT_DOUBLE_EQ(rounded.fittingSize.height, 24, 0);

    CRFitContent *c = rename_content();
    NSViewController *controller = [NSViewController new];
    controller.view = c.root;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_DOUBLE_EQ(c.label.frame.size.height, labelHeight, 0);
    ASSERT_DOUBLE_EQ(c.field.frame.size.height, 24, 0);
    ASSERT_DOUBLE_EQ(c.ok.frame.size.height, 24, 0);
    ASSERT_DOUBLE_EQ(c.root.frame.size.height, 72, 0); /* (the label is beside no other: the field decides) */
    [popover close];
    [window close];
}

/* A preferredContentSize given by the controller (before or after showing) is the size of the popover */
static void test_preferred_content_size(void) {
    NSWindow *window = new_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    NSViewController *controller = [NSViewController new];
    controller.view = content;
    controller.preferredContentSize = NSMakeSize(210, 90);
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    ASSERT_TRUE(NSEqualSizes(content.frame.size, NSMakeSize(210, 90)));
    controller.preferredContentSize = NSMakeSize(250, 120);
    pump();
    ASSERT_TRUE(NSEqualSizes(content.frame.size, NSMakeSize(250, 120)));
    ASSERT_TRUE(NSEqualSizes(popover.contentSize, NSMakeSize(250, 120)));
    [popover close];
    [window close];
}

/* A content whose views have only frames, no constraints: the popover is as large as the frame of the content (measured on
   macOS), and the views are where they were put */
static void test_content_without_constraints_keeps_its_frame(void) {
    NSWindow *window = new_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 276, 100)];
    NSTextField *field = [NSTextField textFieldWithString:@"Gallery 1"];
    field.frame = NSMakeRect(8, 70, 200, 24);
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:nil action:nil];
    ok.frame = NSMakeRect(150, 8, 60, 24);
    [content addSubview:field];
    [content addSubview:ok];
    NSViewController *controller = [NSViewController new];
    controller.view = content;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
#ifndef _WIN32
    cr_test_count_messages((GLogLevelFlags)(G_LOG_LEVEL_CRITICAL | G_LOG_LEVEL_WARNING));
#endif
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    NSSize size = content.frame.size;
    NSRect fieldFrame = field.frame, okFrame = ok.frame;
#ifndef _WIN32
    /* what is on the screen */
    int width = 0, height = 0, okWidth = 0, okHeight = 0;
    _cr_gtk_test_size([content _gtkWidget], &width, &height);
    _cr_gtk_test_size([ok _gtkWidget], &okWidth, &okHeight);
    int messages = cr_test_counted_messages();
#endif
    [popover close];
    [window close];
    ASSERT_DOUBLE_EQ(size.width, 276, 0);
    ASSERT_DOUBLE_EQ(size.height, 100, 0);
    ASSERT_TRUE(NSEqualRects(fieldFrame, NSMakeRect(8, 70, 200, 24)));
    ASSERT_TRUE(NSEqualRects(okFrame, NSMakeRect(150, 8, 60, 24)));
#ifndef _WIN32
    ASSERT_EQ(width, 276);
    ASSERT_EQ(height, 100);
    ASSERT_TRUE(okWidth > 30 && okHeight > 15);
    ASSERT_EQ(messages, 0); /* (GTK 4 complains when it draws views which got no place) */
#endif
}

#ifndef _WIN32
#include "gtk_test_helpers.h"

/* The popover of GTK points at the same rect after it grew, and is as wide as its content (plus the frame GTK draws) */
static void test_popover_keeps_its_anchor_when_it_grows(void) {
    NSWindow *window = new_window();
    CRFitContent *c = rename_content();
    NSViewController *controller = [NSViewController new];
    controller.view = c.root;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    NSView *anchor = window.contentView;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:anchor preferredEdge:NSRectEdgeMaxY];
    pump();
    GtkWidget *widget = _cr_gtk_test_find([anchor _gtkWidget], _CR_TEST_POPOVER);
    ASSERT_TRUE(widget != NULL);
    GdkRectangle before, after;
    ASSERT_TRUE(_cr_gtk_test_popover_pointing_to(widget, &before));
    int widthBefore = _cr_gtk_width(widget);
    ASSERT_TRUE(widthBefore >= c.root.frame.size.width);

    c.label.stringValue = @"Rename the Gallery to something longer:";
    pump();
    ASSERT_TRUE(_cr_gtk_test_popover_pointing_to(widget, &after));
    ASSERT_EQ(after.x, before.x);
    ASSERT_EQ(after.y, before.y);
    ASSERT_EQ(after.width, before.width);
    ASSERT_EQ(after.height, before.height);
    ASSERT_TRUE(_cr_gtk_width(widget) >= c.root.frame.size.width);
    ASSERT_TRUE(_cr_gtk_width(widget) > widthBefore + 40);
    [popover close];
    [window close];
}

/* The extent of the dark (or placeholder grey) pixels, away from the bezel: x0, x1, y0, y1 */
static void ink_bbox(CRRender r, int inset, int *x0, int *x1, int *y0, int *y1) {
    *x0 = r.width; *x1 = -1; *y0 = r.height; *y1 = -1;
    unsigned bg = render_pixel(r, inset, inset);
    for (int y = inset; y < r.height - inset; y++) {
        for (int x = inset; x < r.width - inset; x++) {
            if (render_colour_distance(render_pixel(r, x, y), bg) <= 150) continue;
            if (x < *x0) *x0 = x;
            if (x > *x1) *x1 = x;
            if (y < *y0) *y0 = y;
            if (y > *y1) *y1 = y;
        }
    }
}

/* What AppKit gives (a 13 point field with "Hxgy", macOS 27 SDK; see docs/DEVELOPMENT.md): 24 high, the text starts
   7 points from the left edge, the placeholder at the same x, the ink 7.5 below the top and 5 above the bottom */
static void test_text_field_height_and_text_placement(void) {
    NSWindow *window = new_window();
    int textX[2] = { 0, 0 };
    for (int bezel = 0; bezel < 2; bezel++) {
        for (int placeholder = 0; placeholder < 2; placeholder++) {
            NSTextField *field = [NSTextField textFieldWithString:placeholder ? @"" : @"Hxgy"];
            field.bezelStyle = bezel ? NSTextFieldRoundedBezel : NSTextFieldSquareBezel;
            if (placeholder) field.placeholderString = @"Hxgy";
            [window.contentView addSubview:field];
            ASSERT_EQ(field.fittingSize.height, 24);
            field.frame = NSMakeRect(20, 20, 120, field.fittingSize.height);
            pump();
            CRRender r = render_view(field);
            ASSERT_EQ(r.height, 24);
            int x0, x1, y0, y1;
            ink_bbox(r, 3, &x0, &x1, &y0, &y1);
            render_free(r);
            ASSERT_TRUE(x1 > x0 && y1 > y0);
            /* inset from the left like AppKit's 7, the text not wider than its field */
            ASSERT_DOUBLE_EQ(x0, 7, 1.5);
            ASSERT_TRUE(x1 < 120 - 5);
            /* centred: AppKit has 7.5 above and 5 below; no clipped descender: the ink ends well inside the field */
            ASSERT_TRUE(y0 >= 4);
            ASSERT_TRUE(y1 <= 24 - 4);
            ASSERT_DOUBLE_EQ(y0 - (24 - 1 - y1), 1.5, 2.5);
            if (bezel == 0) textX[placeholder] = x0;
            else ASSERT_DOUBLE_EQ(x0, textX[placeholder], 1);
            [field removeFromSuperview];
        }
    }
    /* the placeholder and the text start at the same x */
    ASSERT_DOUBLE_EQ(textX[0], textX[1], 1);
    [window close];
}

#ifndef _WIN32
/* AppKit's field and push button are both 24 high, and their texts are on one line */
static void test_text_field_text_is_on_the_line_of_a_button_title(void) {
    NSWindow *window = new_window();
    NSTextField *field = [NSTextField textFieldWithString:@"HHHH"];
    NSButton *button = [NSButton buttonWithTitle:@"HHHH" target:nil action:NULL];
    field.frame = NSMakeRect(20, 20, 120, 24);
    button.frame = NSMakeRect(160, 20, 120, 24);
    [window.contentView addSubview:field];
    [window.contentView addSubview:button];
    pump();
    int top[2], bottom[2], x0, x1;
    NSView *views[2] = { field, button };
    for (int i = 0; i < 2; i++) {
        CRRender r = render_view(views[i]);
        ink_bbox(r, 3, &x0, &x1, &top[i], &bottom[i]);
        render_free(r);
    }
    printf("    field %d..%d, button %d..%d\n", top[0], bottom[0], top[1], bottom[1]);
    ASSERT_TRUE(bottom[1] > top[1]);
    ASSERT_EQ(top[0], top[1]);
    ASSERT_EQ(bottom[0], bottom[1]);
    [window close];
}
#endif

static void write_render(CRRender r, const char *path) {
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width, r.height, r.width * 4);
    cairo_surface_write_to_png(s, path);
    cairo_surface_destroy(s);
}

/* CR_TEST_SHOTS (a folder): popoverfit-rename.png and popoverfit-fields.png, the Rename Gallery content and the four
   kinds of editable fields, are written there (for comparing with the same views drawn by AppKit) */
static void test_pictures_of_the_content_and_the_fields(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = new_window();
    CRFitContent *c = rename_content();
    NSViewController *controller = [NSViewController new];
    controller.view = c.root;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    CRRender r = render_view(c.root);
    ASSERT_TRUE(r.pixels != NULL);
    write_render(r, [[NSString stringWithFormat:@"%s/popoverfit-rename.png", folder] UTF8String]);
    render_free(r);
    [popover close];

    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 4 * 130 + 10, 34)];
    for (int i = 0; i < 4; i++) {
        NSTextField *field = [NSTextField textFieldWithString:(i & 1) ? @"" : @"Hxgy"];
        field.bezelStyle = (i & 2) ? NSTextFieldRoundedBezel : NSTextFieldSquareBezel;
        if (i & 1) field.placeholderString = @"Hxgy";
        field.frame = NSMakeRect(5 + i * 130, 5, 120, 24);
        [row addSubview:field];
    }
    [window.contentView addSubview:row];
    pump();
    r = render_view(row);
    ASSERT_TRUE(r.pixels != NULL);
    write_render(r, [[NSString stringWithFormat:@"%s/popoverfit-fields.png", folder] UTF8String]);
    render_free(r);
    [window close];
}

/* A field with a bigger font grows and keeps its text inside */
static void test_text_field_with_a_bigger_font_keeps_its_text_inside(void) {
    NSWindow *window = new_window();
    NSTextField *field = [NSTextField textFieldWithString:@"Hxgy"];
    field.font = [NSFont systemFontOfSize:30];
    [window.contentView addSubview:field];
    for (int i = 0; i < 6; i++) pump(); /* GTK 3 animates the change of a font size */
    CGFloat height = field.fittingSize.height;
    ASSERT_TRUE(height > 24);
    field.frame = NSMakeRect(20, 20, 160, height);
    pump();
    CRRender r = render_view(field);
    int x0, x1, y0, y1;
    ink_bbox(r, 3, &x0, &x1, &y0, &y1);
    ASSERT_TRUE(y0 >= 2 && y1 <= r.height - 3);
    render_free(r);
    [window close];
}
#endif

/* CR_TEST_SHOTS (a folder): popoverfit-grown-<backend>.png, the Rename Gallery popover after its label got longer,
   is written there (the window of the popover on Windows, the content on GTK) */
static void test_picture_of_the_grown_popover(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    NSWindow *window = new_window();
    CRFitContent *c = rename_content();
    NSViewController *controller = [NSViewController new];
    controller.view = c.root;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSMakeRect(200, 100, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    c.label.stringValue = @"Rename the Gallery to something longer:";
    pump();
    pump();
#ifdef _WIN32
    HWND hwnd = _cr_win32_window_hwnd(c.root.window);
    ASSERT_TRUE(hwnd != NULL);
    RECT outer;
    GetWindowRect(hwnd, &outer);
    int w = outer.right - outer.left, h = outer.bottom - outer.top;
    CGContextRef context = CGBitmapContextCreateARGB32((size_t)w, (size_t)h);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    HDC memory = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(memory, (HBITMAP)_cr_image_hbitmap(image));
    HDC dc = GetWindowDC(hwnd);
    BitBlt(memory, 0, 0, w, h, dc, 0, 0, SRCCOPY);
    ReleaseDC(hwnd, dc);
    GdiFlush();
    SelectObject(memory, old);
    DeleteDC(memory);
    size_t stride;
    unsigned char *pixels = _cr_image_pixels(image, &stride);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) pixels[(size_t)y * stride + (size_t)x * 4 + 3] = 255;
    }
    NSData *data = png_data(image);
    CGImageRelease(image);
    NSString *path = [NSString stringWithFormat:@"%s/popoverfit-grown-windows.png", folder];
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
#else
    CRRender r = render_view(c.root);
    ASSERT_TRUE(r.pixels != NULL);
    write_render(r, [[NSString stringWithFormat:@"%s/popoverfit-grown-gtk%d.png", folder, CR_GTK] UTF8String]);
    render_free(r);
#endif
    [popover close];
    [window close];
}

/* The colour of the letters in the right half of a field, where a search field has no magnifier */
static unsigned letters_colour(NSTextField *field, BOOL printed) {
#ifdef _WIN32
    HWND hwnd = _cr_win32_view([field _peer])->hwnd;
    RECT client;
    GetClientRect(hwnd, &client);
    CRRender r = { client.right, client.bottom, calloc((size_t)client.right * (size_t)client.bottom, sizeof(unsigned)) };
    HDC shown = GetDC(hwnd), memory = CreateCompatibleDC(shown);
    HBITMAP bitmap = CreateCompatibleBitmap(shown, r.width, r.height);
    HGDIOBJ old = SelectObject(memory, bitmap);
    if (printed) {
        SendMessageW(hwnd, WM_PRINTCLIENT, (WPARAM)memory, PRF_CLIENT | PRF_ERASEBKGND);
    } else {
        RedrawWindow(hwnd, NULL, NULL, RDW_INVALIDATE | RDW_ERASE | RDW_UPDATENOW);
        BitBlt(memory, 0, 0, r.width, r.height, shown, 0, 0, SRCCOPY);
    }
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            COLORREF c = GetPixel(memory, x, y);
            r.pixels[y * r.width + x] = (unsigned)(GetRValue(c) << 16 | GetGValue(c) << 8 | GetBValue(c));
        }
    }
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(hwnd, shown);
#else
    (void)printed;
    CRRender r = render_view(field);
#endif
    unsigned ink = render_strongest_ink(r, NSMakeRect(r.width / 2, 8, r.width / 3, r.height - 16));
    render_free(r);
    return ink;
}

static unsigned rgb_of(NSColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return (unsigned)(r * 255 + 0.5) << 16 | (unsigned)(g * 255 + 0.5) << 8 | (unsigned)(b * 255 + 0.5);
}

/* A placeholder is drawn in NSColor.placeholderTextColor, which is as strong as the secondary label colour (macOS 27,
   light and dark), and is gone as soon as there is a text */
static void test_placeholders_have_the_placeholder_colour(void) {
    render_prepare_colours();
    NSWindow *window = new_window();
    [window makeKeyAndOrderFront:nil];
    int wrong = 0;
    for (int dark = 0; dark < 2; dark++) {
        NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        for (int i = 0; i < 5; i++) pump();
        ASSERT_EQ(rgb_of(NSColor.placeholderTextColor), rgb_of(NSColor.secondaryLabelColor));
        for (int search = 0; search < 2; search++) {
            NSTextField *field = search ? [NSSearchField new] : [NSTextField new];
            field.font = [NSFont boldSystemFontOfSize:36];
            field.placeholderString = @"HHHHHHHHHHHH";
            field.frame = NSMakeRect(10, 10, 260, 60);
            [window.contentView addSubview:field];
            pump();
            for (int printed = 0; printed < 2; printed++) {
                unsigned drawn = letters_colour(field, printed), wanted = rgb_of(NSColor.placeholderTextColor);
                printf("    %s, %s: drawn %06x, wanted %06x\n", dark ? "dark" : "light", search ? "search" : "field", drawn, wanted);
                if (render_colour_distance(drawn, wanted) > 24) wrong++;
            }
            field.stringValue = @"HHHHHHHHHHHH";
            pump();
            unsigned text = letters_colour(field, NO);
            if (render_colour_distance(text, rgb_of(NSColor.textColor)) > 24) wrong++;
            [field removeFromSuperview];
        }
    }
    NSApp.appearance = nil;
    for (int i = 0; i < 5; i++) pump();
    [window close];
    ASSERT_EQ(wrong, 0);
}

void run_popover_fit_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_placeholders_have_the_placeholder_colour);
    RUN_TEST(test_auto_layout_content_is_measured);
    RUN_TEST(test_shown_popover_stays_without_an_owner_until_it_closes);
    RUN_TEST(test_preferred_content_size);
    RUN_TEST(test_content_without_constraints_keeps_its_frame);
    RUN_TEST(test_popover_grows_and_shrinks_with_the_content);
    RUN_TEST(test_label_field_and_content_heights_are_appkits);
    RUN_TEST(test_picture_of_the_grown_popover);
#ifndef _WIN32
    RUN_TEST(test_popover_keeps_its_anchor_when_it_grows);
    RUN_TEST(test_text_field_height_and_text_placement);
#ifndef _WIN32
    RUN_TEST(test_text_field_text_is_on_the_line_of_a_button_title);
#endif
    RUN_TEST(test_text_field_with_a_bigger_font_keeps_its_text_inside);
    RUN_TEST(test_pictures_of_the_content_and_the_fields);
#endif
}
