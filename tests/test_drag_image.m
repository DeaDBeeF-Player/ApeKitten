/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The picture which follows the pointer during a drag (_CRDragImage.m). A real drag session is hard to run in a test,
 * so the functions which make the picture are called directly: the picture of a view (text fields and image views
 * drawn from their model), the picture of one and of two dragging items (size, where it is in the view, the
 * transparency, the pixels, the count of the items), the cap on the size, the point the pointer is on, and the
 * pictures which a table makes for its rows. The same code runs on every backend. Suite "dragimage"
 * (--suite=dragimage), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

extern NSImage *_CRViewSnapshotImage(NSView *view, NSRect rect);
extern NSImage *_CRDragPicture(NSView *view, NSArray<NSDraggingItem *> *items, NSPoint *origin);
extern NSPoint _CRDragPictureHotspot(NSView *view, NSEvent *event, NSPoint origin, NSSize size);

@interface NSTableView (CRTestDragImage)
- (NSArray<NSDraggingItem *> *)_dndItemsForRows:(NSIndexSet *)rows;
@end

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(80);
#else
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

@interface DIFlippedView : NSView
@end
@implementation DIFlippedView
- (BOOL)isFlipped { return YES; }
@end

/* --- Pixels --- */

typedef struct {
    int width, height;
    unsigned *pixels; /* 0xAARRGGBB, premultiplied, the first row at the top */
} DIPixels;

static DIPixels pixels_of(NSImage *image) {
    DIPixels p = { 0, 0, NULL };
    NSRect proposed = NSMakeRect(0, 0, image.size.width, image.size.height);
    CGImageRef cg = [image CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!cg) return p;
    p.width = (int)CGImageGetWidth(cg);
    p.height = (int)CGImageGetHeight(cg);
    p.pixels = calloc((size_t)p.width * (size_t)p.height, 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(p.pixels, (size_t)p.width, (size_t)p.height, 8, (size_t)p.width * 4, space,
                                           kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGContextDrawImage(c, CGRectMake(0, 0, p.width, p.height), cg);
    CGContextRelease(c);
    return p;
}

/* The pixel at a point of the image (points from its top left) */
static unsigned pixel_at(DIPixels p, NSImage *image, double x, double y) {
    int px = (int)(x * p.width / image.size.width), py = (int)(y * p.height / image.size.height);
    if (px < 0 || py < 0 || px >= p.width || py >= p.height) return 0;
    return p.pixels[(size_t)py * (size_t)p.width + (size_t)px];
}

static int alpha_of(unsigned v) { return (int)(v >> 24); }
static int red_of(unsigned v) { return (int)((v >> 16) & 0xFF); }
static int green_of(unsigned v) { return (int)((v >> 8) & 0xFF); }
static int blue_of(unsigned v) { return (int)(v & 0xFF); }

static NSImage *solid(CGFloat w, CGFloat h, NSColor *color) {
    return [NSImage imageWithSize:NSMakeSize(w, h) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [color setFill];
        NSRectFill(r);
        return YES;
    }];
}

static NSDraggingItem *item_with(NSImage *image, NSRect frame) {
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:@"x"];
    [item setDraggingFrame:frame contents:image];
    return item;
}

static NSWindow *window_with(NSView *root) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, root.frame.size.width, root.frame.size.height)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* --- Tests --- */

static void test_drag_picture_of_one_item(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _CRDragPicture(view, @[ item_with(solid(40, 20, [NSColor redColor]), NSMakeRect(10, 5, 40, 20)) ],
                                      &origin);
    ASSERT_TRUE(picture != nil);
    /* the size of the item, no count for one item, and where it is in the view */
    ASSERT_EQ((int)picture.size.width, 40);
    ASSERT_EQ((int)picture.size.height, 20);
    ASSERT_EQ((int)origin.x, 10);
    ASSERT_EQ((int)origin.y, 5);
    DIPixels p = pixels_of(picture);
    ASSERT_TRUE(p.pixels != NULL);
    /* red, seen through: not opaque, not invisible (AppKit draws the rows at about 3/4) */
    unsigned mid = pixel_at(p, picture, 20, 10);
    ASSERT_TRUE(alpha_of(mid) >= 150 && alpha_of(mid) <= 215);
    ASSERT_TRUE(red_of(mid) > 100 && green_of(mid) < 30 && blue_of(mid) < 30);
    /* the corners are the picture's too: it is all one item */
    ASSERT_TRUE(alpha_of(pixel_at(p, picture, 1, 1)) >= 150);
    ASSERT_TRUE(alpha_of(pixel_at(p, picture, 38, 18)) >= 150);
    free(p.pixels);
}

static void test_drag_picture_of_two_items_has_a_count(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSArray *items = @[ item_with(solid(40, 20, [NSColor redColor]), NSMakeRect(0, 10, 40, 20)),
                        item_with(solid(40, 20, [NSColor greenColor]), NSMakeRect(0, 30, 40, 20)) ];
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _CRDragPicture(view, items, &origin);
    ASSERT_TRUE(picture != nil);
    /* the two items under each other, and room for the count at the corner (9 points above and to the right) */
    ASSERT_EQ((int)picture.size.width, 49);
    ASSERT_EQ((int)picture.size.height, 49);
    ASSERT_EQ((int)origin.x, 0);
    ASSERT_EQ((int)origin.y, 1);
    DIPixels p = pixels_of(picture);
    ASSERT_TRUE(p.pixels != NULL);
    unsigned first = pixel_at(p, picture, 10, 9 + 10);       /* the middle of the first item */
    unsigned second = pixel_at(p, picture, 10, 9 + 30);      /* the middle of the second */
    ASSERT_TRUE(red_of(first) > 100 && green_of(first) < 40);
    ASSERT_TRUE(green_of(second) > 100 && red_of(second) < 40);
    ASSERT_TRUE(alpha_of(first) >= 150 && alpha_of(first) < 230);
    ASSERT_TRUE(alpha_of(second) >= 150 && alpha_of(second) < 230);
    /* left of the count and under the items there is nothing */
    ASSERT_EQ(alpha_of(pixel_at(p, picture, 44, 30)), 0);
    ASSERT_EQ(alpha_of(pixel_at(p, picture, 5, 3)), 0);
    /* the count: an opaque circle with the text of the number in the corner */
    unsigned badge = pixel_at(p, picture, 40, 3);
    ASSERT_TRUE(alpha_of(badge) > 200);
    free(p.pixels);

    /* an item without a picture is not in it, but is counted */
    NSDraggingItem *bare = [[NSDraggingItem alloc] initWithPasteboardWriter:@"y"];
    NSImage *counted = _CRDragPicture(view, @[ items[0], bare ], &origin);
    ASSERT_TRUE(counted != nil);
    ASSERT_EQ((int)counted.size.height, 29);
    ASSERT_TRUE(_CRDragPicture(view, @[ bare ], &origin) == nil);
    ASSERT_TRUE(_CRDragPicture(view, @[], &origin) == nil);
}

static void test_drag_picture_is_capped(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 200, 2000)];
    NSMutableArray *items = [NSMutableArray array];
    NSImage *row = solid(100, 20, [NSColor blueColor]);
    for (int i = 0; i < 100; i++) [items addObject:item_with(row, NSMakeRect(0, i * 20, 100, 20))];
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _CRDragPicture(view, items, &origin);
    ASSERT_TRUE(picture != nil);
    /* as many rows as fit in 600 points, and the room for the count */
    ASSERT_TRUE(picture.size.height > 400 && picture.size.height <= 609);
    ASSERT_TRUE(picture.size.width <= 109);
}

static void test_drag_picture_hotspot(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    [root addSubview:view];
    NSWindow *window = window_with(root);
    (void)window;
    NSSize size = NSMakeSize(40, 20);
    NSPoint origin = NSMakePoint(10, 5);
    /* no event: the middle */
    NSPoint hot = _CRDragPictureHotspot(view, nil, origin, size);
    ASSERT_DOUBLE_EQ(hot.x, 20, 0.01);
    ASSERT_DOUBLE_EQ(hot.y, 10, 0.01);
    /* a press on the picture: the pointer stays on the same point of it */
    NSPoint inView = NSMakePoint(15, 12);
    NSEvent *press = [[NSEvent alloc] init];
    press.locationInWindow = [view convertPoint:inView toView:nil];
    hot = _CRDragPictureHotspot(view, press, origin, size);
    ASSERT_DOUBLE_EQ(hot.x, 5, 0.6);
    ASSERT_DOUBLE_EQ(hot.y, 7, 0.6);
    /* a press outside of it: the middle */
    NSEvent *away = [[NSEvent alloc] init];
    away.locationInWindow = [view convertPoint:NSMakePoint(150, 90) toView:nil];
    hot = _CRDragPictureHotspot(view, away, origin, size);
    ASSERT_DOUBLE_EQ(hot.x, 20, 0.01);
    ASSERT_DOUBLE_EQ(hot.y, 10, 0.01);
    [window close];
}

static void test_view_snapshot_draws_text_and_images(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 160, 24)];
    NSTextField *label = [NSTextField labelWithString:@"Hello"];
    label.frame = NSMakeRect(24, 2, 120, 20);
    NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(4, 4, 16, 16)];
    icon.image = solid(16, 16, [NSColor redColor]);
    [view addSubview:icon];
    [view addSubview:label];
    NSWindow *window = window_with(view);

    NSImage *shot = _CRViewSnapshotImage(view, view.bounds);
    ASSERT_TRUE(shot != nil);
    /* (the window may have resized the view) */
    ASSERT_EQ((int)shot.size.width, (int)view.bounds.size.width);
    ASSERT_EQ((int)shot.size.height, (int)view.bounds.size.height);
    DIPixels p = pixels_of(shot);
    ASSERT_TRUE(p.pixels != NULL);
    /* the icon where the image view is: red, solid; nothing between the views and right of the text */
    unsigned in_icon = pixel_at(p, shot, 12, 12);
    ASSERT_TRUE(alpha_of(in_icon) > 240 && red_of(in_icon) > 200 && green_of(in_icon) < 40);
    ASSERT_EQ(alpha_of(pixel_at(p, shot, 22, 12)), 0);
    ASSERT_EQ(alpha_of(pixel_at(p, shot, 154, 12)), 0);
    /* the text of the field: pixels of the glyphs in its frame, and only there */
    int glyphs = 0, outside = 0;
    for (int y = 0; y < p.height; y++) {
        for (int x = 0; x < p.width; x++) {
            if (alpha_of(p.pixels[(size_t)y * (size_t)p.width + (size_t)x]) == 0) continue;
            double px = (double)x * shot.size.width / p.width;
            if (px >= 24 && px < 144) glyphs++; else if (px >= 20) outside++;
        }
    }
    ASSERT_TRUE(glyphs > 20);
    ASSERT_EQ(outside, 0);
    free(p.pixels);

    /* a part of the view: the size of the part, with what is in it */
    NSImage *part = _CRViewSnapshotImage(view, NSMakeRect(0, 0, 20, 24));
    ASSERT_TRUE(part != nil);
    ASSERT_EQ((int)part.size.width, 20);
    p = pixels_of(part);
    ASSERT_TRUE(alpha_of(pixel_at(p, part, 12, 12)) > 240);
    free(p.pixels);
    ASSERT_TRUE(_CRViewSnapshotImage(view, NSMakeRect(500, 0, 20, 24)) == nil);

    /* hidden views are not in it */
    icon.hidden = YES;
    shot = _CRViewSnapshotImage(view, view.bounds);
    p = pixels_of(shot);
    ASSERT_EQ(alpha_of(pixel_at(p, shot, 12, 12)), 0);
    free(p.pixels);
    [window close];
}

/* Fills itself without a colour of its own, which is black, and then draws a text and leaves a fill colour */
@interface DIUncolouredView : DIFlippedView
@end
@implementation DIUncolouredView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRectFill(self.bounds);
    [@"x" drawAtPoint:NSMakePoint(0, 100) withAttributes:@{ NSForegroundColorAttributeName : [NSColor redColor] }];
}
@end

/* The colour of a text does not go on to the next view: each starts with a graphics state of its own */
static void test_view_snapshot_keeps_the_colours_of_views_apart(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 160, 24)];
    NSTextField *label = [NSTextField labelWithString:@"Hello"];
    label.textColor = [NSColor redColor];
    label.frame = NSMakeRect(60, 2, 90, 20);
    [view addSubview:label];
    for (int i = 0; i < 2; i++) {
        [view addSubview:[[DIUncolouredView alloc] initWithFrame:NSMakeRect(4 + i * 24, 4, 16, 16)]];
    }
    NSWindow *window = window_with(view);
    NSImage *shot = _CRViewSnapshotImage(view, view.bounds);
    DIPixels p = pixels_of(shot);
    ASSERT_TRUE(p.pixels != NULL);
    unsigned first = pixel_at(p, shot, 12, 12), second = pixel_at(p, shot, 36, 12);
    free(p.pixels);
    [window close];
    ASSERT_EQ(first, 0xff000000u);
    ASSERT_EQ(second, 0xff000000u);
}

/* How many pixels in a rectangle of the picture (points, from its top left) are not see-through */
static int drawn_in(DIPixels p, NSImage *image, NSRect rect) {
    int count = 0;
    for (int y = 0; y < p.height; y++) {
        for (int x = 0; x < p.width; x++) {
            NSPoint at = NSMakePoint((x + 0.5) * image.size.width / p.width, (y + 0.5) * image.size.height / p.height);
            if (NSPointInRect(at, rect) && alpha_of(p.pixels[(size_t)y * (size_t)p.width + (size_t)x]) > 60) count++;
        }
    }
    return count;
}

/* The controls which the toolkit draws are in the picture too, where they are and as they look now (a check box with
   its mark), and what is around them stays see-through. In a view with y pointing down and in one with y up. */
static void test_view_snapshot_draws_native_controls(void) {
    for (int flipped = 0; flipped < 2; flipped++) {
        NSRect frame = NSMakeRect(0, 0, 260, 120);
        NSView *view = flipped ? [[DIFlippedView alloc] initWithFrame:frame] : [[NSView alloc] initWithFrame:frame];
        NSButton *check = [NSButton checkboxWithTitle:@"" target:nil action:NULL];
        NSButton *push = [NSButton buttonWithTitle:@"Push" target:nil action:NULL];
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        [popup addItemWithTitle:@"Item"];
        NSSlider *slider = [NSSlider sliderWithValue:0.5 minValue:0 maxValue:1 target:nil action:NULL];
        NSArray<NSView *> *controls = @[ check, push, popup, slider ];
        NSRect frames[] = { NSMakeRect(10, 10, 20, 20), NSMakeRect(60, 6, 90, 30), NSMakeRect(10, 60, 110, 30),
                            NSMakeRect(140, 64, 100, 24) };
        for (NSUInteger i = 0; i < controls.count; i++) {
            controls[i].frame = frames[i];
            [view addSubview:controls[i]];
        }
        NSWindow *window = window_with(view);
        int marks[2] = { 0, 0 };
        for (int on = 0; on < 2; on++) {
            check.state = on ? NSControlStateValueOn : NSControlStateValueOff;
            pump();
            NSImage *shot = _CRViewSnapshotImage(view, view.bounds);
            DIPixels p = pixels_of(shot);
            ASSERT_TRUE(p.pixels != NULL);
            CGFloat tall = view.bounds.size.height;
            int all = 0;
            for (NSUInteger i = 0; i < controls.count; i++) {
                NSRect at = [view convertRect:controls[i].bounds fromView:controls[i]];
                if (!flipped) at.origin.y = tall - NSMaxY(at);
                int drawn = drawn_in(p, shot, at);
                ASSERT_TRUE(drawn > 30);
                all += drawn_in(p, shot, NSInsetRect(at, -4, -4)); /* (a pop-up button may be taller than its frame) */
                if (i > 0) continue;
                for (int y = (int)at.origin.y; y < NSMaxY(at); y++) {
                    for (int x = (int)at.origin.x; x < NSMaxX(at); x++) {
                        unsigned v = pixel_at(p, shot, x + 0.5, y + 0.5);
                        marks[on] += alpha_of(v) - (red_of(v) + green_of(v) + blue_of(v)) / 3;
                    }
                }
            }
            ASSERT_EQ(drawn_in(p, shot, NSMakeRect(0, 0, shot.size.width, shot.size.height)), all); /* nothing else */
            ASSERT_EQ(alpha_of(pixel_at(p, shot, 45, 20)), 0);
            free(p.pixels);
        }
        ASSERT_TRUE(abs(marks[1] - marks[0]) > 1000); /* the mark, or the fill of a box which is on */

        /* a hidden control is not in it */
        for (NSView *control in controls) control.hidden = YES;
        pump();
        NSImage *shot = _CRViewSnapshotImage(view, view.bounds);
        DIPixels p = pixels_of(shot);
        ASSERT_EQ(drawn_in(p, shot, NSMakeRect(0, 0, shot.size.width, shot.size.height)), 0);
        free(p.pixels);
        [window close];
    }
}

/* A table of three rows of text which writes its rows as strings */
@interface DITableDS : NSObject <NSTableViewDataSource>
@end
@implementation DITableDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { (void)tv; return 3; }
- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)tv; (void)c;
    return @[ @"Alpha row", @"Beta row", @"Gamma row" ][(NSUInteger)row];
}
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tv pasteboardWriterForRow:(NSInteger)row {
    (void)tv;
    return [NSString stringWithFormat:@"row %ld", (long)row];
}
@end

static void test_table_rows_have_pictures_with_their_text(void) {
    DITableDS *ds = [DITableDS new];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 380;
    [table addTableColumn:col];
    table.dataSource = ds;
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 420, 260)];
    [root addSubview:table];
    NSWindow *window = window_with(root);

    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndex:0];
    [rows addIndex:1];
    NSArray<NSDraggingItem *> *items = [table _dndItemsForRows:rows];
    ASSERT_EQ(items.count, 2);
    for (NSDraggingItem *item in items) {
        /* a picture the size of the row (not wider than 360), with text in it, as the table draws the row */
        ASSERT_TRUE([item.draggingContents isKindOfClass:[NSImage class]]);
        NSImage *picture = item.draggingContents;
        ASSERT_TRUE(picture.size.width > 100 && picture.size.width <= 360);
        ASSERT_TRUE(picture.size.height > 8);
        ASSERT_EQ((int)picture.size.width, (int)item.draggingFrame.size.width);
        DIPixels p = pixels_of(picture);
        ASSERT_TRUE(p.pixels != NULL);
        int inked = 0;
        for (int i = 0; i < p.width * p.height; i++) {
            if (alpha_of(p.pixels[i]) > 0) inked++;
        }
        ASSERT_TRUE(inked > 30);
        ASSERT_TRUE(inked < p.width * p.height / 2);
        free(p.pixels);
    }
    /* together: one picture of the two rows with the count */
    NSPoint origin = NSZeroPoint;
    NSImage *together = _CRDragPicture(table, items, &origin);
    ASSERT_TRUE(together != nil);
    ASSERT_TRUE(together.size.height > items[0].draggingFrame.size.height * 2);
    DIPixels p = pixels_of(together);
    ASSERT_TRUE(p.pixels != NULL);
    /* the count, in the top right corner: red */
    unsigned corner = pixel_at(p, together, together.size.width - 6, 4);
    ASSERT_TRUE(alpha_of(corner) > 200 && red_of(corner) > 150);
    free(p.pixels);
    [window close];
}

/* A table of many rows which writes its rows as strings */
@interface DIBigDS : NSObject <NSTableViewDataSource>
@end
@implementation DIBigDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { (void)tv; return 500; }
- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)tv; (void)c;
    return [NSString stringWithFormat:@"Row number %ld", (long)row];
}
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tv pasteboardWriterForRow:(NSInteger)row {
    (void)tv;
    return [NSString stringWithFormat:@"row %ld", (long)row];
}
@end

/* All the rows selected and the table scrolled to the bottom: the rows above the visible ones have no picture
   and must not use up the pictures which the rows on the screen get */
static void test_scrolled_table_with_all_rows_selected_has_pictures(void) {
    DIBigDS *ds = [DIBigDS new];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 280, 200)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.width = 260;
    [table addTableColumn:col];
    table.dataSource = ds;
    table.allowsMultipleSelection = YES;
    scroll.documentView = table;
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 220)];
    [root addSubview:scroll];
    NSWindow *window = window_with(root);
    [table scrollRowToVisible:499];
    pump();
    pump();

    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 500)];
    NSArray<NSDraggingItem *> *items = [table _dndItemsForRows:rows];
    ASSERT_EQ(items.count, 500);
    int pictured = 0;
    for (NSDraggingItem *item in items) {
        if ([item.draggingContents isKindOfClass:[NSImage class]]) pictured++;
    }
    ASSERT_TRUE(pictured > 0);
    NSPoint origin = NSZeroPoint;
    NSImage *together = _CRDragPicture(table, items, &origin);
    ASSERT_TRUE(together != nil);
    DIPixels p = pixels_of(together);
    ASSERT_TRUE(p.pixels != NULL);
    int inked = 0;
    for (int i = 0; i < p.width * p.height; i++) {
        if (alpha_of(p.pixels[i]) > 0) inked++;
    }
    ASSERT_TRUE(inked > 100);
    free(p.pixels);
    [window close];
}

/* --- Image components --- */

@interface NSDraggingSession (CRTestSession)
- (void)_crSetItems:(NSArray<NSDraggingItem *> *)items;
@end

static NSDraggingImageComponent *component_of(NSImage *image, NSRect frame) {
    NSDraggingImageComponent *c = [NSDraggingImageComponent draggingImageComponentWithKey:NSDraggingImageComponentLabelKey];
    c.contents = image;
    c.frame = frame;
    return c;
}

static void test_image_components_are_placed_in_the_dragging_frame(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:@"x"];
    item.draggingFrame = NSMakeRect(10, 20, 100, 40);
    NSImage *red = solid(30, 10, [NSColor redColor]), *green = solid(30, 10, [NSColor greenColor]);
    /* the frames of the components are in the frame of the item with the origin at its bottom left (y up) */
    item.imageComponentsProvider = ^NSArray<NSDraggingImageComponent *> * {
        return @[ component_of(red, NSMakeRect(5, 0, 30, 10)), component_of(green, NSMakeRect(60, 30, 30, 10)) ];
    };
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _CRDragPicture(view, @[ item ], &origin);
    ASSERT_TRUE(picture != nil);
    /* x from 15 to 100 (the right piece ends at 10 + 90), y from 20 (the top of the green) to 60 (the bottom of the red) */
    ASSERT_EQ((int)picture.size.width, 85);
    ASSERT_EQ((int)picture.size.height, 40);
    ASSERT_EQ((int)origin.x, 15);
    ASSERT_EQ((int)origin.y, 20);
    DIPixels p = pixels_of(picture);
    ASSERT_TRUE(p.pixels != NULL);
    unsigned bottom_left = pixel_at(p, picture, 15, 35), top_right = pixel_at(p, picture, 70, 5);
    ASSERT_TRUE(alpha_of(bottom_left) > 100 && red_of(bottom_left) > 100 && green_of(bottom_left) < 30);
    ASSERT_TRUE(alpha_of(top_right) > 100 && green_of(top_right) > 100 && red_of(top_right) < 30);
    ASSERT_EQ(alpha_of(pixel_at(p, picture, 45, 20)), 0); /* between the pieces: nothing */
    ASSERT_EQ(alpha_of(pixel_at(p, picture, 70, 35)), 0);
    free(p.pixels);
}

static void test_items_without_components_take_no_room(void) {
    DIFlippedView *view = [[DIFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 300, 3000)];
    NSMutableArray *items = [NSMutableArray array];
    [items addObject:item_with(solid(40, 20, [NSColor redColor]), NSMakeRect(0, 0, 40, 20))];
    for (int i = 1; i < 50; i++) {
        NSDraggingItem *item = item_with(solid(40, 20, [NSColor redColor]), NSMakeRect(0, i * 20, 40, 20));
        item.imageComponentsProvider = ^NSArray<NSDraggingImageComponent *> * { return @[]; };
        [items addObject:item];
    }
    NSPoint origin = NSZeroPoint;
    NSImage *picture = _CRDragPicture(view, items, &origin);
    ASSERT_TRUE(picture != nil);
    /* the first item only, with the count of all of them (the badge adds half of its size) */
    ASSERT_EQ((int)picture.size.width, 49);
    ASSERT_EQ((int)picture.size.height, 29);
    ASSERT_EQ((int)origin.y, -9);
    /* the pieces which come from the provider only: the picture of the item is not used any more */
    NSDraggingItem *plain = item_with(solid(40, 20, [NSColor redColor]), NSMakeRect(0, 0, 40, 20));
    plain.imageComponentsProvider = ^NSArray<NSDraggingImageComponent *> * { return nil; };
    ASSERT_TRUE(_CRDragPicture(view, @[ plain ], &origin) == nil);
}

static void test_image_components_of_an_item(void) {
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:@"x"];
    ASSERT_TRUE(item.imageComponents == nil);
    NSImage *image = solid(40, 20, [NSColor redColor]);
    [item setDraggingFrame:NSMakeRect(3, 4, 40, 20) contents:image];
    /* the contents are one component with the size of the frame */
    ASSERT_EQ(item.imageComponents.count, 1);
    NSDraggingImageComponent *c = item.imageComponents[0];
    ASSERT_TRUE([c.key isEqualToString:NSDraggingImageComponentIconKey]);
    ASSERT_TRUE(c.contents == image);
    ASSERT_TRUE(NSEqualRects(c.frame, NSMakeRect(0, 0, 40, 20)));
    /* a provider is asked each time and wins; the contents set again take its place */
    __block int asked = 0;
    item.imageComponentsProvider = ^NSArray<NSDraggingImageComponent *> * { asked++; return @[]; };
    ASSERT_EQ(item.imageComponents.count, 0);
    ASSERT_EQ(item.imageComponents.count, 0);
    ASSERT_EQ(asked, 2);
    [item setDraggingFrame:NSMakeRect(3, 4, 40, 20) contents:image];
    ASSERT_TRUE(item.imageComponentsProvider == nil);
    ASSERT_EQ(item.imageComponents.count, 1);
    NSDraggingImageComponent *label = [[NSDraggingImageComponent alloc] initWithKey:NSDraggingImageComponentLabelKey];
    ASSERT_TRUE([label.key isEqualToString:NSDraggingImageComponentLabelKey]);
    ASSERT_TRUE(label.contents == nil);
}

static void test_enumerate_dragging_items(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *s in @[ @"a", @"b", @"c", @"d" ]) {
        NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:s];
        [item setDraggingFrame:NSMakeRect(0, 0, 10, 10) contents:solid(10, 10, [NSColor redColor])];
        [items addObject:item];
    }
    NSDraggingSession *session = [[NSDraggingSession alloc] init];
    [session _crSetItems:items];
    __block NSMutableArray *seen = [NSMutableArray array];
    [session enumerateDraggingItemsWithOptions:0 forView:nil classes:@[ [NSString class] ] searchOptions:@{}
                                    usingBlock:^(NSDraggingItem *item, NSInteger idx, BOOL *stop) {
        (void)stop;
        [seen addObject:[NSString stringWithFormat:@"%@%ld", item.item, (long)idx]];
    }];
    ASSERT_STR_EQ([[seen componentsJoinedByString:@","] UTF8String], "a0,b1,c2,d3");
    /* a class which no writer is of: nothing */
    seen = [NSMutableArray array];
    [session enumerateDraggingItemsWithOptions:0 forView:nil classes:@[ [NSNumber class] ] searchOptions:@{}
                                    usingBlock:^(NSDraggingItem *item, NSInteger idx, BOOL *stop) {
        (void)item; (void)idx; (void)stop;
        [seen addObject:@"x"];
    }];
    ASSERT_EQ(seen.count, 0);
    /* stopped after two; the others lose their pictures with the option, the first two keep them */
    [session enumerateDraggingItemsWithOptions:NSDraggingItemEnumerationClearNonenumeratedImages forView:nil
                                       classes:@[ [NSString class] ] searchOptions:@{}
                                    usingBlock:^(NSDraggingItem *item, NSInteger idx, BOOL *stop) {
        (void)item;
        if (idx == 1) *stop = YES;
    }];
    ASSERT_EQ([items[0] imageComponents].count, 1);
    ASSERT_EQ([items[1] imageComponents].count, 1);
    ASSERT_EQ([items[2] imageComponents].count, 0);
    ASSERT_EQ([items[3] imageComponents].count, 0);
}

void run_drag_image_tests(void) {
    RUN_TEST(test_image_components_are_placed_in_the_dragging_frame);
    RUN_TEST(test_items_without_components_take_no_room);
    RUN_TEST(test_image_components_of_an_item);
    RUN_TEST(test_enumerate_dragging_items);
    RUN_TEST(test_scrolled_table_with_all_rows_selected_has_pictures);
    RUN_TEST(test_drag_picture_of_one_item);
    RUN_TEST(test_drag_picture_of_two_items_has_a_count);
    RUN_TEST(test_drag_picture_is_capped);
    RUN_TEST(test_drag_picture_hotspot);
    RUN_TEST(test_view_snapshot_draws_text_and_images);
    RUN_TEST(test_view_snapshot_keeps_the_colours_of_views_apart);
    RUN_TEST(test_view_snapshot_draws_native_controls);
    RUN_TEST(test_table_rows_have_pictures_with_their_text);
}
