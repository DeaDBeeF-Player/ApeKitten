#import <Cocoa/Cocoa.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreImage/CIFilterBuiltins.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <gtk/gtk.h>
#import "test_harness.h"
#include <stdlib.h>
#include <sys/wait.h>
#include "../ApeKitten/AppKit/CRCassowary.h"

static void pump_events(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) {
            g_main_context_iteration(NULL, FALSE);
        }
        g_usleep(5000);
    }
}

typedef struct {
    int dialog_found;
    int expected_response;
    char primary_text[256];
    char secondary_text[256];
    int check_suppression; /* tick the "do not show again" checkbox before answering */
} GtkAlertProbe;

static GtkWidget *find_check_button(GtkWidget *w);

static void find_and_click_button(GtkWidget *w, int target_resp) {
    if (GTK_IS_BUTTON(w)) {
        gpointer respPtr = g_object_get_data(G_OBJECT(w), "apekitten-response-id");
        if ((int)(intptr_t)respPtr == target_resp) {
            g_signal_emit_by_name(w, "clicked");
            return;
        }
    }
    for (GtkWidget *child = gtk_widget_get_first_child(w); child != NULL; child = gtk_widget_get_next_sibling(child)) {
        find_and_click_button(child, target_resp);
    }
}

static gboolean probe_and_respond_cb(gpointer user_data) {
    GtkAlertProbe *probe = (GtkAlertProbe *)user_data;
    GListModel *toplevels = gtk_window_get_toplevels();
    guint n = g_list_model_get_n_items(toplevels);
    for (guint i = 0; i < n; i++) {
        GtkWidget *w = GTK_WIDGET(g_list_model_get_item(toplevels, i));
        const char *primary = g_object_get_data(G_OBJECT(w), "apekitten-alert-primary");
        if (primary && gtk_widget_get_mapped(w)) { /* not the hidden window of an ended sheet */
            if (probe->check_suppression) {
                GtkWidget *check = find_check_button(w);
                if (check) gtk_check_button_set_active(GTK_CHECK_BUTTON(check), TRUE);
            }
            const char *secondary = g_object_get_data(G_OBJECT(w), "apekitten-alert-secondary");
            snprintf(probe->primary_text, sizeof(probe->primary_text), "%s", primary);
            if (secondary) {
                snprintf(probe->secondary_text, sizeof(probe->secondary_text), "%s", secondary);
            }
            probe->dialog_found = 1;
            find_and_click_button(w, probe->expected_response);
            g_object_unref(w);
            break;
        }
        g_object_unref(w);
    }
    return G_SOURCE_REMOVE;
}

@interface NSView (CRTestColorWell)
- (GtkWidget *)_gtkWidget;
@end

@interface CRColorWellProbe : NSObject
@property (nonatomic, assign) int count;
@property (nonatomic, weak) id sender;
@property (nonatomic, assign) double seenGreen;
@end

@implementation CRColorWellProbe
- (void)wellChanged:(NSColorWell *)sender {
    self.count++;
    self.sender = sender;
    self.seenGreen = sender.color.greenComponent;
}
@end

@interface TestDrawView : NSView
@property (nonatomic, assign) int drawCount;
@property (nonatomic, assign) double lastValue;
@end

@implementation TestDrawView

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, 100.0);
}

- (void)drawRect:(NSRect)dirtyRect {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    [ctx saveGraphicsState];

    [[NSColor colorWithRed:0.1 green:0.2 blue:0.3 alpha:1.0] setFill];
    [NSBezierPath fillRect:dirtyRect];

    NSBezierPath *path = [NSBezierPath bezierPath];
    path.lineWidth = 2.0;
    [path moveToPoint:NSMakePoint(0.0, 50.0)];
    [path lineToPoint:NSMakePoint(dirtyRect.size.width, 50.0)];
    [[NSColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0] setStroke];
    [path stroke];

    [ctx restoreGraphicsState];
    self.drawCount++;
}

@end

@interface TestSliderTarget : NSObject
@property (nonatomic, assign) int actionCount;
@property (nonatomic, assign) double receivedValue;
@property (nonatomic, weak) TestDrawView *drawView;
- (void)sliderChanged:(NSSlider *)sender;
@end

@implementation TestSliderTarget

- (void)sliderChanged:(NSSlider *)sender {
    self.actionCount++;
    self.receivedValue = sender.doubleValue;
    self.drawView.lastValue = sender.doubleValue;
    [self.drawView setNeedsDisplay:YES];
}

@end

static GtkWidget *find_scale_recursive(GtkWidget *w) {
    if (!w) return NULL;
    if (GTK_IS_SCALE(w)) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c != NULL; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_scale_recursive(c);
        if (found) return found;
    }
    return NULL;
}

static void test_nsapplication_singleton(void) {
    NSApplication *app1 = [NSApplication sharedApplication];
    NSApplication *app2 = [NSApplication sharedApplication];
    ASSERT_TRUE(app1 != nil);
    ASSERT_TRUE(app1 == app2);
    ASSERT_TRUE(NSApp == app1);
}

static void test_nsalert_gtk_dialog_and_response(void) {
    [NSApplication sharedApplication];

    NSAlert *alert = [[NSAlert alloc] init];
    ASSERT_TRUE(alert != nil);

    alert.messageText = @"GTK4 Alert Title";
    alert.informativeText = @"Real GTK4 modal alert under Xvfb";
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"OK"];
    [alert addButtonWithTitle:@"Cancel"];

    ASSERT_STR_EQ([alert.messageText UTF8String], "GTK4 Alert Title");
    ASSERT_STR_EQ([alert.informativeText UTF8String], "Real GTK4 modal alert under Xvfb");
    ASSERT_EQ(alert.alertStyle, NSAlertStyleInformational);

    GtkAlertProbe probe;
    memset(&probe, 0, sizeof(probe));
    probe.expected_response = (int)NSAlertSecondButtonReturn;
    g_idle_add(probe_and_respond_cb, &probe);

    NSModalResponse resp = [alert runModal];

    ASSERT_EQ(probe.dialog_found, 1);
    ASSERT_STR_EQ(probe.primary_text, "GTK4 Alert Title");
    ASSERT_STR_EQ(probe.secondary_text, "Real GTK4 modal alert under Xvfb");
    ASSERT_EQ(resp, NSAlertSecondButtonReturn);
}

#define SCENARIO_RUN_ENDED 42

@interface TestCloseLastWindowDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@end

@implementation TestCloseLastWindowDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 200.0, 100.0)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    [self.window makeKeyAndOrderFront:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.window close];
    });
}
@end

static gboolean scenario_timeout_cb(gpointer user_data) {
    (void)user_data;
    fprintf(stderr, "  closing the last window did not end -[NSApplication run]\n");
    exit(1);
}

/* Runs in a process of its own (see test_main.m): termination cannot be undone. */
int run_last_window_quits_scenario(void) {
    NSApplication *app = [NSApplication sharedApplication];
    TestCloseLastWindowDelegate *delegate = [[TestCloseLastWindowDelegate alloc] init];
    app.delegate = delegate;
    g_timeout_add_seconds(10, scenario_timeout_cb, NULL);
    [app run];
    return SCENARIO_RUN_ENDED;
}

static void test_closing_last_window_ends_running_app(void) {
    char *argv[] = { "/proc/self/exe", "--last-window-quits", NULL };
    int status = 0;
    GError *error = NULL;
    /* the path is resolved in the child, where it still names this program */
    gboolean spawned = g_spawn_sync(NULL, argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
    g_clear_error(&error);
    ASSERT_TRUE(spawned);
    ASSERT_TRUE(WIFEXITED(status));
    ASSERT_EQ(WEXITSTATUS(status), SCENARIO_RUN_ENDED);
}

@interface TestSigtermInMenuDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@end

static gboolean sigterm_in_menu_open_cb(gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Item" action:NULL keyEquivalent:@""];
    /* modal: returns when the menu closes, or when the application terminates */
    [NSMenu popUpContextMenu:menu withEvent:nil forView:view];
    return G_SOURCE_REMOVE;
}

static gboolean sigterm_in_menu_send_cb(gpointer user_data) {
    (void)user_data;
    kill(getpid(), SIGTERM);
    return G_SOURCE_REMOVE;
}

@implementation TestSigtermInMenuDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 200.0, 100.0)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    [self.window makeKeyAndOrderFront:nil];
    g_timeout_add(300, sigterm_in_menu_open_cb, (__bridge void *)self.window.contentView);
    g_timeout_add(900, sigterm_in_menu_send_cb, NULL);
}
@end

/* Runs in a process of its own (see test_main.m) */
int run_sigterm_in_menu_scenario(void) {
    NSApplication *app = [NSApplication sharedApplication];
    TestSigtermInMenuDelegate *delegate = [[TestSigtermInMenuDelegate alloc] init];
    app.delegate = delegate;
    g_timeout_add_seconds(10, scenario_timeout_cb, NULL);
    [app run];
    return SCENARIO_RUN_ENDED;
}

static void test_sigterm_ends_app_while_context_menu_is_open(void) {
    char *argv[] = { "/proc/self/exe", "--sigterm-in-menu", NULL };
    int status = 0;
    GError *error = NULL;
    gboolean spawned = g_spawn_sync(NULL, argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
    g_clear_error(&error);
    ASSERT_TRUE(spawned);
    ASSERT_TRUE(WIFEXITED(status));
    ASSERT_EQ(WEXITSTATUS(status), SCENARIO_RUN_ENDED);
}

static void test_window_stack_slider_and_cairo_draw(void) {
    [NSApplication sharedApplication];

    NSRect frame = NSMakeRect(0.0, 0.0, 400.0, 180.0);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"Test Window";

    TestDrawView *drawView = [[TestDrawView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 368.0, 100.0)];
    [[drawView.heightAnchor constraintEqualToConstant:100.0] setActive:YES];

    TestSliderTarget *target = [[TestSliderTarget alloc] init];
    target.drawView = drawView;

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    slider.minValue = 0.0;
    slider.maxValue = 100.0;
    slider.doubleValue = 25.0;
    slider.continuous = YES;
    slider.target = target;
    slider.action = @selector(sliderChanged:);

    NSStackView *stack = [[NSStackView alloc] initWithFrame:frame];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 10.0;
    stack.edgeInsets = NSEdgeInsetsMake(12.0, 12.0, 12.0, 12.0);
    [stack addArrangedSubview:slider];
    [stack addArrangedSubview:drawView];

    window.contentView = stack;
    [window center];
    [window makeKeyAndOrderFront:nil];

    for (int i = 0; i < 40 && drawView.drawCount == 0; i++) {
        pump_events(1);
    }

    ASSERT_TRUE(drawView.drawCount > 0);
    ASSERT_DOUBLE_EQ(slider.doubleValue, 25.0, 1e-6);

    GListModel *toplevels = gtk_window_get_toplevels();
    guint n = g_list_model_get_n_items(toplevels);
    GtkWidget *foundScale = NULL;
    for (guint i = 0; i < n && !foundScale; i++) {
        GtkWidget *w = GTK_WIDGET(g_list_model_get_item(toplevels, i));
        foundScale = find_scale_recursive(w);
        g_object_unref(w);
    }
    ASSERT_TRUE(foundScale != NULL);

    int prevDraws = drawView.drawCount;
    gtk_range_set_value(GTK_RANGE(foundScale), 77.0);

    for (int i = 0; i < 40 && drawView.drawCount <= prevDraws; i++) {
        pump_events(1);
    }

    ASSERT_EQ(target.actionCount, 1);
    ASSERT_DOUBLE_EQ(target.receivedValue, 77.0, 1e-6);
    ASSERT_DOUBLE_EQ(drawView.lastValue, 77.0, 1e-6);
    ASSERT_TRUE(drawView.drawCount > prevDraws);

    [window close];
    pump_events(3);
}

static void test_autolayout_url_session_and_imageview(void) {
    [NSApplication sharedApplication];

    const char *tmpPath = "/tmp/apekitten_test_img.png";
    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 64, 48);
    cairo_t *cr = cairo_create(surf);
    cairo_set_source_rgb(cr, 0.2, 0.7, 0.9);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_write_to_png(surf, tmpPath);
    cairo_surface_destroy(surf);

    NSRect frame = NSMakeRect(0.0, 0.0, 500.0, 360.0);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.minSize = NSMakeSize(300.0, 200.0);
    NSView *content = window.contentView;

    NSTextField *label = [NSTextField labelWithString:@"URL:"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    NSBox *sep = [[NSBox alloc] initWithFrame:NSZeroRect];
    sep.boxType = NSBoxSeparator;
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSZeroRect];
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.displayedWhenStopped = NO;

    [content addSubview:label];
    [content addSubview:field];
    [content addSubview:sep];
    [content addSubview:iv];
    [content addSubview:spinner];

    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [label.centerYAnchor constraintEqualToAnchor:field.centerYAnchor],
        [field.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:8.0],
        [field.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [field.topAnchor constraintEqualToAnchor:content.topAnchor constant:12.0],
        [sep.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [sep.topAnchor constraintEqualToAnchor:field.bottomAnchor constant:12.0],
        [iv.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [iv.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [iv.topAnchor constraintEqualToAnchor:sep.bottomAnchor constant:12.0],
        [iv.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12.0],
        [spinner.centerXAnchor constraintEqualToAnchor:iv.centerXAnchor],
        [spinner.centerYAnchor constraintEqualToAnchor:iv.centerYAnchor],
    ]];

    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    ASSERT_TRUE(field.frame.origin.x > label.frame.origin.x);
    ASSERT_TRUE(sep.frame.origin.y > field.frame.origin.y);
    ASSERT_TRUE(iv.frame.origin.y > sep.frame.origin.y);
    ASSERT_TRUE(iv.frame.size.width > 200.0);
    ASSERT_TRUE(iv.frame.size.height > 100.0);

    __block int done = 0;
    NSURL *url = [NSURL URLWithString:@"file:///tmp/apekitten_test_img.png"];
    ASSERT_STR_EQ([url.scheme UTF8String], "file");

    [spinner startAnimation:nil];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
                                                             completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        (void)resp;
        NSImage *img = (!err && data) ? [[NSImage alloc] initWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [spinner stopAnimation:nil];
            iv.image = img;
            done = 1;
        });
    }];
    [task resume];

    for (int i = 0; i < 100 && !done; i++) {
        pump_events(1);
    }

    ASSERT_EQ(done, 1);
    ASSERT_TRUE(iv.image != nil);
    ASSERT_DOUBLE_EQ(iv.image.size.width, 64.0, 1e-6);
    ASSERT_DOUBLE_EQ(iv.image.size.height, 48.0, 1e-6);

    [window close];
    pump_events(3);
    remove(tmpPath);
}

@interface TestPasteboardItem : NSObject <NSPasteboardWriting, NSPasteboardReading, NSSecureCoding>
@property (nonatomic, copy) NSString *trackName;
@property (nonatomic, assign) NSInteger index;
@end

@implementation TestPasteboardItem

+ (BOOL)supportsSecureCoding { return YES; }

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.trackName forKey:@"trackName"];
    [coder encodeInteger:self.index forKey:@"index"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) {
        _trackName = [coder decodeObjectOfClass:[NSString class] forKey:@"trackName"];
        _index = [coder decodeIntegerForKey:@"index"];
    }
    return self;
}

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ @"org.deadbeef.test-item" ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:@"org.deadbeef.test-item"]) {
        return [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:nil];
    }
    return nil;
}

+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ @"org.deadbeef.test-item" ];
}

- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type {
    (void)type;
    if ([propertyList isKindOfClass:[NSData class]]) {
        return [NSKeyedUnarchiver unarchivedObjectOfClass:[TestPasteboardItem class]
                                                 fromData:(NSData *)propertyList
                                                    error:nil];
    }
    return nil;
}

@end

@interface TestMenuDelegate : NSObject <NSMenuDelegate>
@property (nonatomic, assign) int updateCount;
@end

@implementation TestMenuDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu {
    (void)menu;
    self.updateCount++;
}
@end

static void test_pasteboard_menus_fonts_and_containers(void) {
    [NSApplication sharedApplication];

    /* 1. NSPasteboard + NSKeyedArchiver roundtrip (like DeaDBeeF playlist DnD) */
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:@"Hello Clipboard" forType:NSPasteboardTypeString];
    ASSERT_STR_EQ([[pb stringForType:NSPasteboardTypeString] UTF8String], "Hello Clipboard");

    [pb clearContents];
    TestPasteboardItem *item = [[TestPasteboardItem alloc] init];
    item.trackName = @"01 - Stairway.flac";
    item.index = 3;
    ASSERT_TRUE([pb writeObjects:@[ item ]]);

    NSArray *read = [pb readObjectsForClasses:@[ [TestPasteboardItem class] ] options:nil];
    ASSERT_EQ(read.count, 1);
    TestPasteboardItem *decoded = read[0];
    ASSERT_STR_EQ([decoded.trackName UTF8String], "01 - Stairway.flac");
    ASSERT_EQ(decoded.index, 3);

    /* 2. NSMenu + NSMenuItem + separator */
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"File"];
    TestMenuDelegate *md = [[TestMenuDelegate alloc] init];
    menu.delegate = md;
    [menu addItemWithTitle:@"Open" action:NULL keyEquivalent:@"o"];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"Quit" action:NULL keyEquivalent:@"q"];
    ASSERT_EQ([menu numberOfItems], 3);
    ASSERT_TRUE([menu itemAtIndex:1].isSeparatorItem);

    /* 3. NSFont + Pango text measurement */
    NSFont *font = [NSFont boldSystemFontOfSize:14.0];
    NSSize sz = [@"DeaDBeeF" sizeWithAttributes:@{ NSFontAttributeName: font }];
    ASSERT_TRUE(sz.width > 20.0 && sz.height > 8.0);

    /* 4. NSButton (checkbox), NSScrollView, NSSplitView, NSViewController */
    NSButton *cb = [NSButton checkboxWithTitle:@"Shuffle" target:nil action:NULL];
    cb.state = NSControlStateValueOn;
    ASSERT_EQ(cb.state, NSControlStateValueOn);
    ASSERT_STR_EQ([cb.title UTF8String], "Shuffle");

    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    split.vertical = YES;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
    scroll.documentView = cb;
    [split addSubview:scroll];
    [split addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)]];
    [split setPosition:180.0 ofDividerAtIndex:0];

    NSViewController *vc = [[NSViewController alloc] init];
    vc.view = split;
    ASSERT_TRUE(vc.view == split);
}

@interface TestTableDS : NSObject <NSTableViewDataSource, NSOutlineViewDataSource>
@property (nonatomic, strong) NSArray<NSString *> *rows;
@end

@implementation TestTableDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.rows.count;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView; (void)tableColumn;
    return self.rows[(NSUInteger)row];
}
- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    (void)outlineView;
    if (!item) return 1;
    if ([item isEqualToString:@"Album"]) return 2;
    return 0;
}
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    (void)outlineView;
    if (!item) return @"Album";
    return index == 0 ? @"Track 1" : @"Track 2";
}
- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    (void)outlineView;
    return [item isEqualToString:@"Album"];
}
- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)tableColumn byItem:(id)item {
    (void)outlineView; (void)tableColumn;
    return item;
}
@end

static void test_milestone5_tables_controls_and_panels(void) {
    [NSApplication sharedApplication];

    /* NSTableView */
    TestTableDS *ds = [[TestTableDS alloc] init];
    ds.rows = @[ @"Track A", @"Track B", @"Track C" ];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    [tv addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    tv.dataSource = ds;
    [tv reloadData];
    ASSERT_EQ(tv.numberOfRows, 3);
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    ASSERT_EQ(tv.selectedRow, 1);

    /* NSOutlineView */
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    ov.outlineDataSource = ds;
    [ov reloadData];
    ASSERT_EQ(ov.numberOfRows, 1);
    [ov expandItem:@"Album"];
    ASSERT_EQ(ov.numberOfRows, 3);

    /* NSPopUpButton */
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect];
    [popup addItemsWithTitles:@[ @"ALSA", @"PulseAudio", @"PipeWire" ]];
    [popup selectItemAtIndex:2];
    ASSERT_EQ(popup.indexOfSelectedItem, 2);
    ASSERT_STR_EQ([popup.titleOfSelectedItem UTF8String], "PipeWire");

    /* NSTabView */
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTabViewItem *t1 = [[NSTabViewItem alloc] initWithIdentifier:@"general"];
    t1.label = @"General";
    t1.view = [[NSView alloc] initWithFrame:NSZeroRect];
    NSTabViewItem *t2 = [[NSTabViewItem alloc] initWithIdentifier:@"dsp"];
    t2.label = @"DSP";
    t2.view = [[NSView alloc] initWithFrame:NSZeroRect];
    [tabs addTabViewItem:t1];
    [tabs addTabViewItem:t2];
    [tabs selectTabViewItemAtIndex:1];
    ASSERT_TRUE(tabs.selectedTabViewItem == t2);

    /* NSSegmentedControl, NSSearchField, NSColorWell, NSGridView, NSTextView */
    NSSegmentedControl *seg = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    seg.segmentCount = 2;
    [seg setLabel:@"List" forSegment:0];
    [seg setLabel:@"Grid" forSegment:1];
    seg.selectedSegment = 1;
    ASSERT_EQ(seg.selectedSegment, 1);
    ASSERT_STR_EQ([[seg labelForSegment:1] UTF8String], "Grid");

    NSSearchField *sf = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    sf.stringValue = @"pink floyd";
    ASSERT_STR_EQ([sf.stringValue UTF8String], "pink floyd");

    NSColorWell *cw = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    cw.color = [NSColor blueColor];
    ASSERT_DOUBLE_EQ(cw.color.blueComponent, 1.0, 1e-6);

    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ [NSTextField labelWithString:@"A"], [NSTextField labelWithString:@"B"] ] ]];
    grid.rowSpacing = 6.0;
    ASSERT_DOUBLE_EQ(grid.rowSpacing, 6.0, 1e-6);

    NSTextView *textView = [[NSTextView alloc] initWithFrame:NSZeroRect];
    textView.string = @"Lyrics line 1\nLyrics line 2";
    ASSERT_STR_EQ([textView.string UTF8String], "Lyrics line 1\nLyrics line 2");

    /* NSOpenPanel / NSSavePanel instantiation */
    NSOpenPanel *op = [NSOpenPanel openPanel];
    ASSERT_TRUE(op != nil && op.canChooseFiles);
}

/* AppKit keeps the selection (by index, clamped) across -reloadData; an explicit reload also satisfies the one
   scheduled by setting the data source */
static void test_table_reload_keeps_selection(void) {
    [NSApplication sharedApplication];
    TestTableDS *ds = [[TestTableDS alloc] init];
    ds.rows = @[ @"A", @"B", @"C", @"D" ];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    tv.allowsMultipleSelection = YES;
    [tv addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    tv.dataSource = ds;
    [tv reloadData];
    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    ASSERT_EQ(tv.selectedRow, 2);
    pump_events(20); /* the reload scheduled by dataSource must not drop or redo anything */
    ASSERT_EQ(tv.selectedRow, 2);

    [tv reloadData];
    ASSERT_EQ(tv.selectedRow, 2);

    NSMutableIndexSet *two = [NSMutableIndexSet indexSetWithIndex:1];
    [two addIndex:3];
    [tv selectRowIndexes:two byExtendingSelection:NO];
    [tv reloadData];
    ASSERT_EQ(tv.selectedRowIndexes.count, 2);
    ASSERT_TRUE([tv isRowSelected:1] && [tv isRowSelected:3]);

    ds.rows = @[ @"A", @"B" ]; /* fewer rows: the selection is clamped to the last one */
    [tv reloadData];
    ASSERT_EQ(tv.numberOfRows, 2);
    ASSERT_EQ(tv.selectedRowIndexes.count, 1);
    ASSERT_EQ(tv.selectedRow, 1);

    /* a selection made before the scheduled reload ran survives it */
    NSTableView *tv2 = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    [tv2 addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    tv2.dataSource = ds;
    [tv2 selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    pump_events(20);
    ASSERT_EQ(tv2.selectedRow, 1);
}

@interface TestToolbarDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic, assign) int playClicks;
- (void)onPlay:(id)sender;
@end

@implementation TestToolbarDelegate

- (void)onPlay:(id)sender {
    (void)sender;
    _playClicks++;
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[ @"play", NSToolbarFlexibleSpaceItemIdentifier, @"stop" ];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
    if ([itemIdentifier isEqualToString:@"play"]) {
        item.label = @"Play";
        item.target = self;
        item.action = @selector(onPlay:);
    } else {
        item.label = @"Stop";
    }
    return item;
}

@end

static int _count_gtk_type(GtkWidget *w, GType t) {
    if (!w) return 0;
    int count = g_type_check_instance_is_a((GTypeInstance *)w, t) ? 1 : 0;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        count += _count_gtk_type(c, t);
    }
    return count;
}

static void _click_button_with_label(GtkWidget *w, const char *label) {
    if (!w) return;
    if (GTK_IS_BUTTON(w)) {
        const char *l = gtk_button_get_label(GTK_BUTTON(w));
        if (l && strcmp(l, label) == 0) {
            g_signal_emit_by_name(w, "clicked");
            return;
        }
    }
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        _click_button_with_label(c, label);
    }
}

static void test_window_menubar_and_toolbar(void) {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *fileRoot = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [fileMenu addItemWithTitle:@"Open" action:NULL keyEquivalent:@"o"];
    fileRoot.submenu = fileMenu;
    [mainMenu addItem:fileRoot];
    NSApp.mainMenu = mainMenu;

    TestToolbarDelegate *tbDel = [[TestToolbarDelegate alloc] init];
    NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"MainToolbar"];
    tb.delegate = tbDel;

    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 260)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = @"Chrome Test";
    win.toolbar = tb;
    [win makeKeyAndOrderFront:nil];
    pump_events(5);

    /* Inspect live GTK4 window to verify GtkPopoverMenuBar and toolbar buttons exist */
    GListModel *toplevels = gtk_window_get_toplevels();
    GtkWidget *foundWin = NULL;
    for (guint i = 0; i < g_list_model_get_n_items(toplevels); i++) {
        GtkWidget *w = GTK_WIDGET(g_list_model_get_item(toplevels, i));
        const char *title = gtk_window_get_title(GTK_WINDOW(w));
        if (title && strcmp(title, "Chrome Test") == 0) {
            foundWin = w;
            g_object_unref(w);
            break;
        }
        g_object_unref(w);
    }
    ASSERT_TRUE(foundWin != NULL);
    ASSERT_EQ(_count_gtk_type(foundWin, GTK_TYPE_POPOVER_MENU_BAR), 1);

    _click_button_with_label(foundWin, "Play");
    ASSERT_EQ(tbDel.playClicks, 1);

    [win close];
    NSApp.mainMenu = nil;
    pump_events(5);
}

@interface TestInteractiveView : NSView <NSDraggingDestination>
@property (nonatomic, assign) int scrollCount;
@property (nonatomic, assign) double lastScrollY;
@property (nonatomic, assign) int dropCount;
@property (nonatomic, copy) NSString *droppedString;
@end

@implementation TestInteractiveView

- (void)scrollWheel:(NSEvent *)event {
    _scrollCount++;
    _lastScrollY = event.scrollingDeltaY;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    (void)sender;
    return NSDragOperationCopy;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _dropCount++;
    _droppedString = [[sender draggingPasteboard] stringForType:NSPasteboardTypeString];
    return YES;
}

@end

static void test_view_events_and_dnd(void) {
    TestInteractiveView *view = [[TestInteractiveView alloc] initWithFrame:NSMakeRect(0, 0, 200, 150)];
    [view registerForDraggedTypes:@[ NSPasteboardTypeString, NSPasteboardTypeFileURL ]];
    ASSERT_EQ(view.registeredDraggedTypes.count, 2);

    /* Simulate scroll event dispatch */
    NSEvent *scrollEv = [[NSEvent alloc] init];
    scrollEv.type = NSEventTypeScrollWheel;
    scrollEv.scrollingDeltaY = -3.0;
    [view scrollWheel:scrollEv];
    ASSERT_EQ(view.scrollCount, 1);
    ASSERT_DOUBLE_EQ(view.lastScrollY, -3.0, 1e-6);

    /* Simulate dragging session & destination drop */
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:(id<NSPasteboardWriting>)@"track.flac"];
    NSDraggingSession *sess = [view beginDraggingSessionWithItems:@[ di ] event:scrollEv source:nil];
    ASSERT_TRUE(sess != nil);
    [sess.draggingPasteboard setString:@"track.flac" forType:NSPasteboardTypeString];
    ASSERT_EQ([view draggingEntered:sess], (long long)NSDragOperationCopy);
    ASSERT_TRUE([view performDragOperation:sess]);
    ASSERT_EQ(view.dropCount, 1);
    ASSERT_STR_EQ([view.droppedString UTF8String], "track.flac");

    [view unregisterDraggedTypes];
    ASSERT_EQ(view.registeredDraggedTypes.count, 0);
}

static void test_font_manager_color_panel_and_table_headers(void) {
    /* NSFontManager */
    NSFontManager *fm = [NSFontManager sharedFontManager];
    ASSERT_TRUE(fm != nil);
    NSFont *base = [NSFont systemFontOfSize:13.0];
    NSFont *bold = [fm convertFont:base toHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(bold.isBold);
    NSFont *unbold = [fm convertFont:bold toNotHaveTrait:NSBoldFontMask];
    ASSERT_TRUE(!unbold.isBold);
    NSArray<NSString *> *families = [fm availableFontFamilies];
    ASSERT_TRUE(families != nil && families.count > 0);

    /* NSColorPanel */
    NSColorPanel *cp = [NSColorPanel sharedColorPanel];
    ASSERT_TRUE(cp != nil);
    cp.color = [NSColor redColor];
    ASSERT_DOUBLE_EQ(cp.color.redComponent, 1.0, 1e-6);

    /* NSTableView headerView & columns */
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    ASSERT_TRUE(tv.headerView != nil);
    NSTableColumn *c1 = [[NSTableColumn alloc] initWithIdentifier:@"artist"];
    c1.title = @"Artist";
    c1.width = 120.0;
    NSTableColumn *c2 = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    c2.title = @"Title";
    c2.width = 180.0;
    [tv addTableColumn:c1];
    [tv addTableColumn:c2];
    ASSERT_EQ(tv.tableColumns.count, 2);
    tv.headerView = nil;
    ASSERT_TRUE(tv.headerView == nil);
}

static void test_coregraphics_compat_and_framework_stubs(void) {
    /* Real Cairo-backed CoreGraphics: CGContextClipToMask + CGImageForProposedRect */
    NSImage *maskImg = [NSImage imageWithSize:NSMakeSize(16, 16)
                                      flipped:NO
                               drawingHandler:^BOOL(NSRect dstRect) {
        [[NSColor whiteColor] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dstRect] fill];
        return YES;
    }];
    ASSERT_TRUE(maskImg != nil);

    NSRect r = NSMakeRect(0, 0, 16, 16);
    CGImageRef cgMask = [maskImg CGImageForProposedRect:&r context:nil hints:nil];
    ASSERT_TRUE(cgMask != NULL);
    ASSERT_EQ((int)CGImageGetWidth(cgMask), 16);
    ASSERT_EQ((int)CGImageGetHeight(cgMask), 16);

    __block BOOL hadCGContext = NO;
    NSImage *tinted = [NSImage imageWithSize:NSMakeSize(16, 16)
                                     flipped:NO
                              drawingHandler:^BOOL(NSRect dstRect) {
        CGContextRef c = [NSGraphicsContext currentContext].CGContext;
        if (!c) return NO;
        hadCGContext = YES;
        CGContextSaveGState(c);
        CGContextClipToMask(c, NSRectToCGRect(dstRect), cgMask);
        [[NSColor redColor] set];
        NSRectFill(dstRect);
        CGContextRestoreGState(c);
        return YES;
    }];
    ASSERT_TRUE(tinted != nil && hadCGContext);

    /* AppKit compat controls & helpers */
    NSComboBox *cb = [[NSComboBox alloc] initWithFrame:NSZeroRect];
    [cb addItemsWithObjectValues:@[ @"FLAC", @"MP3", @"OPUS" ]];
    [cb selectItemAtIndex:2];
    ASSERT_EQ(cb.indexOfSelectedItem, 2);
    ASSERT_STR_EQ([cb.stringValue UTF8String], "OPUS");

    NSSecureTextField *pw = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    pw.stringValue = @"secret";
    ASSERT_STR_EQ([pw.stringValue UTF8String], "secret");

    NSPasteboardItem *pbi = [[NSPasteboardItem alloc] init];
    [pbi setString:@"item-val" forType:NSPasteboardTypeString];
    ASSERT_STR_EQ([[pbi stringForType:NSPasteboardTypeString] UTF8String], "item-val");

    NSScreen *scr = [NSScreen mainScreen];
    ASSERT_TRUE(scr != nil && NSWidth(scr.frame) > 0.0);

    __block BOOL animRan = NO;
    __block BOOL animDone = NO;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.1;
        animRan = YES;
    } completionHandler:^{
        animDone = YES;
    }];
    ASSERT_TRUE(animRan && animDone);

    /* 1-file macOS-only framework stubs */
    MPRemoteCommandCenter *rcc = [MPRemoteCommandCenter sharedCommandCenter];
    ASSERT_TRUE(rcc != nil && rcc.playCommand != nil);
    MPNowPlayingInfoCenter *np = [MPNowPlayingInfoCenter defaultCenter];
    np.playbackState = MPNowPlayingPlaybackStatePlaying;
    ASSERT_EQ((int)np.playbackState, (int)MPNowPlayingPlaybackStatePlaying);

    CIFilter<CIGaussianBlur> *blur = [CIFilter gaussianBlurFilter];
    blur.radius = 8.0f;
    ASSERT_TRUE(blur.outputImage == nil);

    UTType *flacType = [UTType typeWithFilenameExtension:@"flac"];
    ASSERT_STR_EQ([flacType.preferredFilenameExtension UTF8String], "flac");
}

/* A priority outweighs any number of lower ones: five widths that prefer the column at 200 lose to one
   constraint of the next priority that wants it at 80 */
static void test_cassowary_priority_hierarchy(void) {
    cr_solver_t *solver = cr_solver_new();
    cr_var_t column = cr_var_new(solver);
    cr_term_t term = { column, 1.0 };
    for (int i = 0; i < 5; i++) {
        cr_add_constraint(solver, &term, 1, -200.0, CR_GE, 250.0, NULL);
    }
    cr_cons_t hug = 0;
    cr_add_constraint(solver, &term, 1, -80.0, CR_LE, 251.0, &hug);
    ASSERT_DOUBLE_EQ(cr_var_value(solver, column), 80.0, 1e-6);
    cr_remove_constraint(solver, hug);
    ASSERT_DOUBLE_EQ(cr_var_value(solver, column), 200.0, 1e-6);
    cr_solver_free(solver);
}

/* The first label or entry showing the given text */
static GtkWidget *find_text_widget(GtkWidget *w, const char *text) {
    if (GTK_IS_LABEL(w) && strcmp(gtk_label_get_text(GTK_LABEL(w)), text) == 0) return w;
    if (GTK_IS_ENTRY(w) && strcmp(gtk_editable_get_text(GTK_EDITABLE(w)), text) == 0) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c != NULL; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_text_widget(c, text);
        if (found) return found;
    }
    return NULL;
}

/* Window y of the first text baseline; controls centre their text in extra height */
static double first_baseline_y(GtkWidget *w) {
    int natH = 0, natBase = -1;
    gtk_widget_measure(w, GTK_ORIENTATION_VERTICAL, -1, NULL, &natH, NULL, &natBase);
    graphene_rect_t bounds;
    if (!gtk_widget_compute_bounds(w, GTK_WIDGET(gtk_widget_get_root(w)), &bounds)) return -1000.0;
    return bounds.origin.y + natBase + (bounds.size.height - natH) / 2.0;
}

static void test_grid_first_baseline_alignment(void) {
    [NSApplication sharedApplication];

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 400.0, 180.0)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSTextField *label = [NSTextField labelWithString:@"First line\nSecond"];
    NSTextField *field = [NSTextField textFieldWithString:@"value"];
    NSGridView *grid = [NSGridView gridViewWithViews:@[ @[ label, field ] ]];
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    window.contentView = grid;
    [window makeKeyAndOrderFront:nil];
    pump_events(10);

    GtkWidget *gtkLabel = NULL, *gtkEntry = NULL;
    GListModel *toplevels = gtk_window_get_toplevels();
    for (guint i = 0; i < g_list_model_get_n_items(toplevels) && !gtkEntry; i++) {
        GtkWidget *w = GTK_WIDGET(g_list_model_get_item(toplevels, i));
        gtkLabel = find_text_widget(w, "First line\nSecond");
        gtkEntry = find_text_widget(w, "value");
        g_object_unref(w);
    }
    ASSERT_TRUE(gtkLabel != NULL && gtkEntry != NULL);
    ASSERT_DOUBLE_EQ(first_baseline_y(gtkLabel), first_baseline_y(gtkEntry), 1.0);
    /* left open: closing the last window would end the test program */
}

/* The width of "Wxyz Wxyz" as the widget's own text (a label, the text of an entry, the label of a button) draws it */
static int text_width_in_widget(GtkWidget *w) {
    GtkWidget *text = w;
    if (GTK_IS_EDITABLE(w)) {
        GtkEditable *delegate = gtk_editable_get_delegate(GTK_EDITABLE(w));
        if (delegate) text = GTK_WIDGET(delegate);
    } else if (GTK_IS_BUTTON(w) && gtk_button_get_child(GTK_BUTTON(w))) {
        text = gtk_button_get_child(GTK_BUTTON(w));
    } else if (GTK_IS_CHECK_BUTTON(w) && gtk_check_button_get_child(GTK_CHECK_BUTTON(w))) {
        text = gtk_check_button_get_child(GTK_CHECK_BUTTON(w));
    }
    PangoLayout *layout = gtk_widget_create_pango_layout(text, "Wxyz Wxyz");
    int width = 0;
    pango_layout_get_pixel_size(layout, &width, NULL);
    g_object_unref(layout);
    return width;
}

/* A page change repaints the whole tab view: GTK repainted only part of the area of the page that went away, which
   left pixels of a label of the old page between the controls of the new one (Preferences > GUI/Misc > Playlist).
   The repaint is forced by a one percent opacity change that lasts two frames; it ends with full opacity, also
   when the page is changed again while it runs. The stale pixels themselves are not checked here. */
static void test_tab_view_page_change_repaints_everything(void) {
    [NSApplication sharedApplication];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    for (int i = 0; i < 3; i++) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:[NSString stringWithFormat:@"%d", i]];
        item.label = [NSString stringWithFormat:@"Tab %d", i];
        item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 280, 150)];
        [tabs addTabViewItem:item];
    }
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 320.0, 240.0)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = tabs;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    GtkWidget *nb = [tabs _gtkWidget];
    ASSERT_DOUBLE_EQ(gtk_widget_get_opacity(nb), 1.0, 0.0001);

    [tabs selectTabViewItemAtIndex:1];
    double lowest = 1.0;
    for (int i = 0; i < 60; i++) {
        pump_events(1);
        double o = gtk_widget_get_opacity(nb);
        if (o < lowest) lowest = o;
    }
    ASSERT_TRUE(lowest < 1.0);
    ASSERT_TRUE(lowest > 0.9);
    ASSERT_DOUBLE_EQ(gtk_widget_get_opacity(nb), 1.0, 0.0001);

    /* two changes in a row, then the same page again (no change at all) */
    [tabs selectTabViewItemAtIndex:2];
    [tabs selectTabViewItemAtIndex:0];
    [tabs selectTabViewItemAtIndex:0];
    pump_events(60);
    ASSERT_DOUBLE_EQ(gtk_widget_get_opacity(nb), 1.0, 0.0001);
    ASSERT_TRUE([tabs selectedTabViewItem] == [tabs tabViewItemAtIndex:0]);
    [window close];
}

/* NSControl.font reaches the text of labels, editable and secure fields, buttons and checkboxes, whether it is
   set before or after the view is in a window, and putting a field in a table cell does not change that */
static void test_control_font_reaches_text(void) {
    [NSApplication sharedApplication];

    /* three sets of controls: plain, with the font set before the window exists, and with it set afterwards */
    NSMutableArray<NSControl *> *sets[3];
    for (int s = 0; s < 3; s++) {
        NSTextField *label = [NSTextField labelWithString:@"Wxyz Wxyz"];
        NSTextField *field = [NSTextField textFieldWithString:@"Wxyz Wxyz"];
        NSSecureTextField *secure = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
        secure.stringValue = @"Wxyz Wxyz";
        NSButton *button = [NSButton buttonWithTitle:@"Wxyz Wxyz" target:nil action:nil];
        NSButton *check = [NSButton checkboxWithTitle:@"Wxyz Wxyz" target:nil action:nil];
        sets[s] = [@[ label, field, secure, button, check ] mutableCopy];
    }
    NSMutableArray<NSControl *> *plain = sets[0], *early = sets[1], *late = sets[2];
    for (NSControl *c in early) c.font = [NSFont systemFontOfSize:26.0];
    /* a checkbox made from a button keeps the font the button had */
    NSButton *converted = [NSButton buttonWithTitle:@"Wxyz Wxyz" target:nil action:nil];
    converted.font = [NSFont systemFontOfSize:26.0];
    [converted setButtonType:NSButtonTypeSwitch];

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 600.0, 600.0)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSMutableArray *all = [NSMutableArray array];
    for (int s = 0; s < 3; s++) [all addObjectsFromArray:sets[s]];
    [all addObject:converted];
    NSStackView *stack = [NSStackView stackViewWithViews:all];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    window.contentView = stack;
    [window makeKeyAndOrderFront:nil];
    pump_events(10);

    int normal[5], big[5];
    for (NSUInteger i = 0; i < 5; i++) {
        normal[i] = text_width_in_widget([plain[i] _gtkWidget]);
        big[i] = text_width_in_widget([early[i] _gtkWidget]);
        ASSERT_TRUE(big[i] > normal[i] * 3 / 2);
    }
    ASSERT_TRUE(text_width_in_widget([converted _gtkWidget]) > normal[4] * 3 / 2);

    /* after the window is up */
    for (NSControl *c in late) c.font = [NSFont systemFontOfSize:26.0];
    pump_events(5);
    for (NSUInteger i = 0; i < 5; i++) {
        ASSERT_DOUBLE_EQ(text_width_in_widget([late[i] _gtkWidget]), big[i], 2.0);
    }

    /* bold is wider than regular at the same size */
    for (NSControl *c in late) c.font = [NSFont boldSystemFontOfSize:26.0];
    pump_events(5);
    for (NSUInteger i = 0; i < 5; i++) {
        ASSERT_TRUE(text_width_in_widget([late[i] _gtkWidget]) > big[i]);
    }

    /* and the font taken away again */
    for (NSControl *c in late) c.font = nil;
    pump_events(5);
    for (NSUInteger i = 0; i < 5; i++) {
        ASSERT_DOUBLE_EQ(text_width_in_widget([late[i] _gtkWidget]), normal[i], 1.0);
    }

    /* left open: closing the last window would end the test program */
}

/* A row of vertical sliders, as an equalizer builds it: columns of label, slider and value in a horizontal
   stack view that is taller than their contents */
static void test_stack_view_stretches_vertical_slider_column(void) {
    [NSApplication sharedApplication];

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 240.0)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *column = [NSView new];
    column.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *label = [NSTextField new];
    label.stringValue = @"5K";
    label.bezeled = NO;
    label.drawsBackground = NO;
    label.editable = NO;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSSlider *slider = [NSSlider new];
    slider.vertical = YES;
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    NSButton *button = [NSButton buttonWithTitle:@"0" target:nil action:NULL];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [column addSubview:label];
    [column addSubview:slider];
    [column addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:column.topAnchor],
        [label.centerXAnchor constraintEqualToAnchor:column.centerXAnchor],
        [slider.topAnchor constraintEqualToAnchor:label.bottomAnchor],
        [slider.centerXAnchor constraintEqualToAnchor:column.centerXAnchor],
        [button.topAnchor constraintEqualToAnchor:slider.bottomAnchor],
        [button.centerXAnchor constraintEqualToAnchor:column.centerXAnchor],
        [button.bottomAnchor constraintEqualToAnchor:column.bottomAnchor],
    ]];

    NSStackView *stack = [NSStackView stackViewWithViews:@[ column ]];
    stack.distribution = NSStackViewDistributionFillEqually;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [window.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:window.contentView.topAnchor],
        [stack.heightAnchor constraintGreaterThanOrEqualToConstant:200.0],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump_events(10);

    ASSERT_DOUBLE_EQ(column.frame.size.height, 200.0, 1.0);
    ASSERT_TRUE(slider.frame.size.height > 100.0);
    /* views with a height of their own keep it */
    ASSERT_TRUE(button.frame.size.height < 50.0);
    /* static text is as wide as its text, not as wide as a text entry */
    ASSERT_TRUE(label.frame.size.width > 0.0 && label.frame.size.width < 60.0);

    CGFloat narrow = label.frame.size.width;
    label.stringValue = @"Preamplifier";
    pump_events(10);
    ASSERT_TRUE(label.frame.size.width > narrow + 20.0);

    /* programs look for the clip view above a document view (to lay out the content against it) */
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 100.0, 100.0)];
    NSClipView *clip = [[NSClipView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 100.0, 100.0)];
    scroll.contentView = clip;
    NSView *document = [NSView new];
    scroll.documentView = document;
    ASSERT_TRUE(document.superview == clip);
    ASSERT_TRUE(clip.superview == scroll);
    ASSERT_TRUE(document.enclosingScrollView == scroll);
    /* left open: closing the last window would end the test program */
}

@interface NSView (CRTestWidget)
- (GtkWidget *)_gtkWidget;
@end

@interface TestSearchTarget : NSObject <NSSearchFieldDelegate>
@property (nonatomic, assign) int actions;
@property (nonatomic, assign) int changes;
- (void)search:(id)sender;
@end

@implementation TestSearchTarget
- (void)search:(id)sender {
    (void)sender;
    _actions++;
}
- (void)controlTextDidChange:(NSNotification *)notification {
    (void)notification;
    _changes++;
}
@end

/* A colour chosen in the GTK dialog (GtkColorDialogButton rgba change) updates color and sends the action. */
static void test_color_well_reports_picked_color(void) {
    NSColorWell *cw = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    CRColorWellProbe *probe = [CRColorWellProbe new];
    cw.target = probe;
    cw.action = @selector(wellChanged:);
    cw.color = [NSColor blueColor];
    ASSERT_EQ(probe.count, 0); /* a programmatic change sends nothing */
    GdkRGBA picked = { 1.0f, 0.5f, 0.0f, 1.0f };
    gtk_color_dialog_button_set_rgba(GTK_COLOR_DIALOG_BUTTON([cw _gtkWidget]), &picked);
    ASSERT_EQ(probe.count, 1);
    ASSERT_TRUE(probe.sender == cw);
    ASSERT_DOUBLE_EQ(cw.color.redComponent, 1.0, 1e-6);
    ASSERT_DOUBLE_EQ(cw.color.greenComponent, 0.5, 1e-6);
    ASSERT_DOUBLE_EQ(cw.color.blueComponent, 0.0, 1e-6);
    ASSERT_DOUBLE_EQ(probe.seenGreen, 0.5, 1e-6);
}

static void test_search_field_and_image_button(void) {
    [NSApplication sharedApplication];

    TestSearchTarget *target = [TestSearchTarget new];
    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    field.target = target;
    field.action = @selector(search:);
    field.delegate = target;

    ASSERT_STR_EQ([field.placeholderString UTF8String], "Search");
    field.placeholderString = @"Find tracks";
    ASSERT_STR_EQ([field.placeholderString UTF8String], "Find tracks");

    /* the program setting the text sends nothing */
    field.stringValue = @"abc";
    pump_events(60);
    ASSERT_EQ(target.actions, 0);
    ASSERT_EQ(target.changes, 0);

    /* typing: at once with sendsSearchStringImmediately */
    field.sendsSearchStringImmediately = YES;
    int position = -1;
    gtk_editable_insert_text(GTK_EDITABLE([field _gtkWidget]), "d", 1, &position);
    ASSERT_EQ(target.actions, 1);
    ASSERT_EQ(target.changes, 1);
    pump_events(60);
    ASSERT_EQ(target.actions, 1);

    /* otherwise a moment later */
    field.sendsSearchStringImmediately = NO;
    position = -1;
    gtk_editable_insert_text(GTK_EDITABLE([field _gtkWidget]), "e", 1, &position);
    ASSERT_EQ(target.actions, 1);
    pump_events(60);
    ASSERT_EQ(target.actions, 2);

    /* a borderless button that is only a picture is no wider than the picture */
    NSButton *button = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameListViewTemplate]
                                          target:nil action:NULL];
    button.bordered = NO;
    int width = 0;
    gtk_widget_measure([button _gtkWidget], GTK_ORIENTATION_HORIZONTAL, -1, NULL, &width, NULL, NULL);
    ASSERT_TRUE(width > 0 && width <= 20);
}

@interface TestTextDelegate : NSObject <NSTextFieldDelegate>
@property (nonatomic, assign) int begins;
@property (nonatomic, assign) int changes;
@property (nonatomic, assign) int ends;
@property (nonatomic, assign) int actions;
@property (nonatomic, assign) int notifications;
@property (nonatomic, weak) id lastObject;
- (void)act:(id)sender;
- (void)posted:(NSNotification *)note;
@end

@implementation TestTextDelegate
- (void)act:(id)sender { (void)sender; _actions++; }
- (void)posted:(NSNotification *)note { _notifications++; _lastObject = note.object; }
- (void)controlTextDidBeginEditing:(NSNotification *)n { (void)n; _begins++; }
- (void)controlTextDidChange:(NSNotification *)n { _lastObject = n.object; _changes++; }
- (void)controlTextDidEndEditing:(NSNotification *)n { (void)n; _ends++; }
@end

static void test_text_field_sends_text_notifications(void) {
    [NSApplication sharedApplication];

    NSTextField *fields[2] = { [[NSTextField alloc] initWithFrame:NSZeroRect],
                               [[NSSecureTextField alloc] initWithFrame:NSZeroRect] };
    for (int i = 0; i < 2; i++) {
        NSTextField *field = fields[i];
        TestTextDelegate *d = [TestTextDelegate new];
        field.delegate = d;
        field.target = d;
        field.action = @selector(act:);
        [[NSNotificationCenter defaultCenter] addObserver:d selector:@selector(posted:)
                                                     name:NSControlTextDidChangeNotification object:field];

        /* the program setting the text sends nothing */
        field.stringValue = @"abc";
        pump_events(20);
        ASSERT_EQ(d.begins, 0);
        ASSERT_EQ(d.changes, 0);
        ASSERT_EQ(d.notifications, 0);

        /* typing: begin once, change for each edit, with the field as the object */
        int position = -1;
        gtk_editable_insert_text(GTK_EDITABLE([field _gtkWidget]), "d", 1, &position);
        position = -1;
        gtk_editable_insert_text(GTK_EDITABLE([field _gtkWidget]), "e", 1, &position);
        ASSERT_EQ(d.begins, 1);
        ASSERT_EQ(d.changes, 2);
        ASSERT_EQ(d.notifications, 2);
        ASSERT_TRUE(d.lastObject == field);
        ASSERT_EQ(d.ends, 0);
        ASSERT_EQ(d.actions, 0);

        /* programmatic changes in the middle of editing still send nothing */
        field.stringValue = @"x";
        ASSERT_EQ(d.changes, 2);

        /* Return ends editing and sends the action, once */
        g_signal_emit_by_name([field _gtkWidget], "activate");
        ASSERT_EQ(d.ends, 1);
        ASSERT_EQ(d.actions, 1);

        /* a new edit begins again */
        position = -1;
        gtk_editable_insert_text(GTK_EDITABLE([field _gtkWidget]), "f", 1, &position);
        ASSERT_EQ(d.begins, 2);
        ASSERT_EQ(d.changes, 3);
        [[NSNotificationCenter defaultCenter] removeObserver:d];
    }

    /* a search field still sends one change per edit, and the notification */
    TestTextDelegate *sd = [TestTextDelegate new];
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    search.delegate = sd;
    [[NSNotificationCenter defaultCenter] addObserver:sd selector:@selector(posted:)
                                                 name:NSControlTextDidChangeNotification object:search];
    int position = -1;
    gtk_editable_insert_text(GTK_EDITABLE([search _gtkWidget]), "q", 1, &position);
    ASSERT_EQ(sd.changes, 1);
    ASSERT_EQ(sd.notifications, 1);
    ASSERT_EQ(sd.begins, 0);
    [[NSNotificationCenter defaultCenter] removeObserver:sd];
}

@interface NSWindow (CRTestWidget)
- (GtkWidget *)_gtkWindowWidget;
@end

static NSWindow *sheet_test_window(void) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 200.0)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

#define GTK_WIN(w) GTK_WINDOW([(w) _gtkWindowWidget])

static void test_sheet_ends_with_its_return_code(void) {
    [NSApplication sharedApplication];
    NSWindow *parent = sheet_test_window();
    NSWindow *other = sheet_test_window();
    NSWindow *sheet = sheet_test_window();
    sheet.title = @"Window";
    [other makeKeyAndOrderFront:nil];
    [parent makeKeyAndOrderFront:nil];

    __block int calls = 0;
    __block NSModalResponse code = -1;
    void (^handler)(NSModalResponse) = ^(NSModalResponse returnCode) {
        calls++;
        code = returnCode;
    };
    [parent beginSheet:sheet completionHandler:handler];
    pump_events(5);
    ASSERT_EQ(calls, 0); /* not before the sheet ends */
    ASSERT_TRUE(sheet.isVisible);
    ASSERT_TRUE(sheet.sheetParent == parent);
    ASSERT_TRUE(parent.attachedSheet == sheet);
    /* attached to its parent and modal to it, without blocking other windows */
    ASSERT_TRUE(gtk_window_get_modal(GTK_WIN(sheet)));
    ASSERT_TRUE(gtk_window_get_transient_for(GTK_WIN(sheet)) == GTK_WIN(parent));
    ASSERT_TRUE(gtk_window_get_group(GTK_WIN(sheet)) == gtk_window_get_group(GTK_WIN(parent)));
    ASSERT_TRUE(gtk_window_get_group(GTK_WIN(other)) != gtk_window_get_group(GTK_WIN(parent)));
    ASSERT_STR_EQ(gtk_window_get_title(GTK_WIN(sheet)), "");

    /* a window with a sheet cannot be closed by the user */
    [parent performClose:nil];
    ASSERT_TRUE(parent.isVisible);

    [parent endSheet:sheet returnCode:NSModalResponseOK];
    ASSERT_EQ(calls, 1);
    ASSERT_EQ(code, NSModalResponseOK);
    ASSERT_TRUE(!sheet.isVisible);
    ASSERT_TRUE(sheet.sheetParent == nil);
    ASSERT_TRUE(parent.attachedSheet == nil);
    ASSERT_TRUE(!gtk_window_get_modal(GTK_WIN(sheet)));
    ASSERT_TRUE(!gtk_window_has_group(GTK_WIN(parent)));
    ASSERT_STR_EQ(gtk_window_get_title(GTK_WIN(sheet)), "Window");
    [parent endSheet:sheet returnCode:NSModalResponseOK]; /* ended already: nothing */
    ASSERT_EQ(calls, 1);

    /* the older API, which names no parent */
    [parent beginSheet:sheet completionHandler:handler];
    [NSApp endSheet:sheet returnCode:NSModalResponseCancel];
    ASSERT_EQ(calls, 2);
    ASSERT_EQ(code, NSModalResponseCancel);
    [parent beginSheet:sheet completionHandler:handler];
    [NSApp endSheet:sheet];
    ASSERT_EQ(calls, 3);
    ASSERT_EQ(code, NSModalResponseStop);

    /* a sheet which the program closes, or whose parent it closes, ends without an answer */
    [parent beginSheet:sheet completionHandler:handler];
    [sheet close];
    ASSERT_EQ(calls, 4);
    ASSERT_EQ(code, NSModalResponseStop);
    [parent beginSheet:sheet completionHandler:handler];
    [parent close];
    ASSERT_EQ(calls, 5);
    ASSERT_EQ(code, NSModalResponseStop);
    ASSERT_TRUE(!sheet.isVisible);
    ASSERT_TRUE(!parent.isVisible);
}

@interface TestSheetCancelTarget : NSObject
@property (nonatomic, weak) NSWindow *sheet;
@property (nonatomic, assign) int presses;
- (void)cancel:(id)sender;
@end

@implementation TestSheetCancelTarget
- (void)cancel:(id)sender {
    (void)sender;
    _presses++;
    [NSApp endSheet:self.sheet returnCode:NSModalResponseCancel];
}
@end

static void test_sheet_closed_by_the_window_manager_and_queue(void) {
    [NSApplication sharedApplication];
    NSWindow *parent = sheet_test_window();
    NSWindow *first = sheet_test_window();
    NSWindow *second = sheet_test_window();
    [parent makeKeyAndOrderFront:nil];

    TestSheetCancelTarget *target = [TestSheetCancelTarget new];
    target.sheet = first;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:target action:@selector(cancel:)];
    cancel.keyEquivalent = @"\033";
    [first.contentView addSubview:cancel];

    __block int firstCode = -1;
    __block int secondCode = -1;
    [parent beginSheet:first completionHandler:^(NSModalResponse returnCode) { firstCode = (int)returnCode; }];
    [parent beginSheet:second completionHandler:^(NSModalResponse returnCode) { secondCode = (int)returnCode; }];
    pump_events(5);
    ASSERT_TRUE(parent.attachedSheet == first);
    ASSERT_TRUE(!second.isVisible); /* waits for its turn */

    /* closing it presses its Cancel button */
    gtk_window_close(GTK_WIN(first));
    pump_events(80); /* GTK presses an activated button a moment later */
    ASSERT_EQ(target.presses, 1);
    ASSERT_EQ(firstCode, NSModalResponseCancel);
    ASSERT_TRUE(parent.attachedSheet == second);
    ASSERT_TRUE(second.isVisible);

    /* without a Cancel button it just ends */
    ASSERT_EQ(secondCode, -1);
    gtk_window_close(GTK_WIN(second));
    ASSERT_EQ(secondCode, NSModalResponseCancel);
    ASSERT_TRUE(parent.attachedSheet == nil);
    ASSERT_TRUE(!second.isVisible);
    [parent orderOut:nil];
}

static void test_nsalert_sheet(void) {
    [NSApplication sharedApplication];
    NSWindow *parent = sheet_test_window();
    [parent makeKeyAndOrderFront:nil];

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Save changes?";
    [alert addButtonWithTitle:@"Yes"];
    [alert addButtonWithTitle:@"No"];
    [alert addButtonWithTitle:@"Cancel"];

    __block int calls = 0;
    __block NSModalResponse code = -1;
    void (^handler)(NSModalResponse) = ^(NSModalResponse returnCode) {
        calls++;
        code = returnCode;
    };
    [alert beginSheetModalForWindow:parent completionHandler:handler];
    pump_events(5);
    ASSERT_EQ(calls, 0); /* returns at once */
    NSWindow *sheet = parent.attachedSheet;
    ASSERT_TRUE(sheet != nil);
    ASSERT_TRUE(gtk_window_get_modal(GTK_WIN(sheet)));
    ASSERT_STR_EQ(g_object_get_data(G_OBJECT(GTK_WIN(sheet)), "apekitten-alert-primary"), "Save changes?");
    find_and_click_button([sheet _gtkWindowWidget], (int)NSAlertSecondButtonReturn);
    ASSERT_EQ(calls, 1);
    ASSERT_EQ(code, NSAlertSecondButtonReturn);
    ASSERT_TRUE(parent.attachedSheet == nil);

    /* closing it answers Cancel, not the default button */
    [alert beginSheetModalForWindow:parent completionHandler:handler];
    gtk_window_close(GTK_WIN(parent.attachedSheet));
    ASSERT_EQ(calls, 2);
    ASSERT_EQ(code, NSAlertThirdButtonReturn);
    ASSERT_TRUE(parent.attachedSheet == nil);
    [parent orderOut:nil];
}

static GtkWidget *find_check_button(GtkWidget *w) {
    if (!w) return NULL;
    if (GTK_IS_CHECK_BUTTON(w)) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c != NULL; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_check_button(c);
        if (found) return found;
    }
    return NULL;
}

static void test_nsalert_suppression_button(void) {
    [NSApplication sharedApplication];
    NSWindow *parent = sheet_test_window();
    [parent makeKeyAndOrderFront:nil];

    NSAlert *plain = [[NSAlert alloc] init];
    [plain beginSheetModalForWindow:parent completionHandler:nil];
    ASSERT_TRUE(find_check_button([parent.attachedSheet _gtkWindowWidget]) == NULL);
    find_and_click_button([parent.attachedSheet _gtkWindowWidget], (int)NSAlertFirstButtonReturn);

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Design Mode";
    alert.showsSuppressionButton = YES;
    alert.suppressionButton.title = @"Do not show this message again";
    ASSERT_TRUE(alert.suppressionButton != plain.suppressionButton);

    __block NSControlStateValue state = -2;
    void (^handler)(NSModalResponse) = ^(NSModalResponse returnCode) {
        (void)returnCode;
        state = alert.suppressionButton.state;
    };
    [alert beginSheetModalForWindow:parent completionHandler:handler];
    pump_events(5);
    GtkWidget *sheet = [parent.attachedSheet _gtkWindowWidget];
    GtkWidget *check = find_check_button(sheet);
    ASSERT_TRUE(check != NULL);
    ASSERT_TRUE(gtk_widget_get_mapped(check));
    ASSERT_STR_EQ(gtk_label_get_text(GTK_LABEL(gtk_check_button_get_child(GTK_CHECK_BUTTON(check)))),
                  "Do not show this message again");
    /* Return is for the default button, not for the checkbox */
    ASSERT_TRUE(gtk_window_get_focus(GTK_WINDOW(sheet)) == gtk_window_get_default_widget(GTK_WINDOW(sheet)));
    gtk_check_button_set_active(GTK_CHECK_BUTTON(check), TRUE); /* as a click does */
    find_and_click_button(sheet, (int)NSAlertFirstButtonReturn);
    ASSERT_EQ(state, NSControlStateValueOn);

    /* shown again, it has the same checkbox with the same state */
    [alert beginSheetModalForWindow:parent completionHandler:handler];
    pump_events(5);
    sheet = [parent.attachedSheet _gtkWindowWidget];
    ASSERT_TRUE(find_check_button(sheet) == check);
    ASSERT_TRUE(gtk_check_button_get_active(GTK_CHECK_BUTTON(check)));
    alert.suppressionButton.state = NSControlStateValueOff;
    find_and_click_button(sheet, (int)NSAlertFirstButtonReturn);
    ASSERT_EQ(state, NSControlStateValueOff);

    /* the application modal form has it too */
    GtkAlertProbe probe;
    memset(&probe, 0, sizeof(probe));
    probe.expected_response = (int)NSAlertFirstButtonReturn;
    probe.check_suppression = 1;
    g_idle_add(probe_and_respond_cb, &probe);
    [alert runModal];
    ASSERT_EQ(probe.dialog_found, 1);
    ASSERT_EQ(alert.suppressionButton.state, NSControlStateValueOn);
    [parent orderOut:nil];
}

/* A table which notes the row of a secondary click, and shows no menu (that would wait for the user) */
@interface TestClickedTableView : NSTableView
@property (nonatomic, assign) int menuRequests;
@property (nonatomic, assign) NSInteger menuRow;
@end

@implementation TestClickedTableView
- (NSMenu *)menuForEvent:(NSEvent *)event {
    _menuRequests++;
    _menuRow = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    return nil;
}
@end

@interface TestEditableTableDS : NSObject <NSTableViewDataSource>
@property (nonatomic, strong) NSMutableArray<NSString *> *rows;
@end

@implementation TestEditableTableDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.rows.count;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView; (void)tableColumn;
    return self.rows[(NSUInteger)row];
}
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView; (void)tableColumn;
    self.rows[(NSUInteger)row] = object;
}
@end

static GtkWidget *find_widget_of_type(GtkWidget *w, GType type) {
    if (G_TYPE_CHECK_INSTANCE_TYPE(w, type)) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_widget_of_type(c, type);
        if (found) return found;
    }
    return NULL;
}

/* How many click gestures of the widget are in the given propagation phase */
static int entry_click_gesture_phases(GtkWidget *w, GtkPropagationPhase phase) {
    int n = 0;
    GListModel *controllers = gtk_widget_observe_controllers(w);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_GESTURE_CLICK(c) && gtk_event_controller_get_propagation_phase(c) == phase) n++;
        g_object_unref(c);
    }
    g_object_unref(controllers);
    return n;
}

/* Cells that are a table cell view with an editable text field, as in the DSP chain list of the app */
@interface TestCellViewDelegate : NSObject <NSTableViewDelegate>
@end

@implementation TestCellViewDelegate
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView; (void)tableColumn; (void)row;
    NSTableCellView *view = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 304, 17)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 150, 16)];
    field.editable = YES;
    field.stringValue = @"Resampler (Secret Rabbit Code)";
    [view addSubview:field];
    view.textField = field;
    return view;
}
@end

/* The last column of a table takes the rest of the table's width: its column width is only the least it gets. Seen in
   Preferences > DSP, where the single column was 304 points wide and cut "Resampler (Secret Rabbit Code)" in a wider
   table, and the text field in it kept its own 150 points. */
static void test_table_last_column_fills_the_table(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestEditableTableDS *ds = [TestEditableTableDS new];
    ds.rows = [@[ @"Resampler (Secret Rabbit Code)", @"two" ] mutableCopy];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 600, 200)];
    NSTableColumn *first = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    first.width = 100;
    NSTableColumn *last = [[NSTableColumn alloc] initWithIdentifier:@"b"];
    last.width = 120;
    [tv addTableColumn:first];
    [tv addTableColumn:last];
    tv.dataSource = ds;
    window.contentView = tv;
    [window setContentSize:NSMakeSize(600, 240)];
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    GtkWidget *list = find_widget_of_type([tv _gtkWidget], GTK_TYPE_LIST_BOX);
    GtkWidget *row = GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), 0));
    GtkWidget *hbox = gtk_list_box_row_get_child(GTK_LIST_BOX_ROW(row));
    GtkWidget *cell0 = gtk_widget_get_first_child(hbox);
    GtkWidget *cell1 = gtk_widget_get_last_child(hbox);
    int w0 = gtk_widget_get_width(cell0), w1 = gtk_widget_get_width(cell1);
    ASSERT_TRUE(w0 >= 100 && w0 < 250); /* a label keeps the width of its text, not the rest */
    ASSERT_TRUE(w1 > 300); /* the rest of the 600 points, not the 120 of the column */

    /* a view-based single column: the cell and the text field in it follow the width of the table */
    NSTableView *tv2 = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 600, 200)];
    NSTableColumn *only = [[NSTableColumn alloc] initWithIdentifier:@"node"];
    only.width = 304;
    [tv2 addTableColumn:only];
    TestCellViewDelegate *dg = [TestCellViewDelegate new];
    tv2.delegate = dg;
    tv2.dataSource = ds;
    window.contentView = tv2;
    pump_events(20);
    GtkWidget *list2 = find_widget_of_type([tv2 _gtkWidget], GTK_TYPE_LIST_BOX);
    GtkWidget *row2 = GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(list2), 0));
    GtkWidget *cell = gtk_widget_get_first_child(gtk_list_box_row_get_child(GTK_LIST_BOX_ROW(row2)));
    GtkWidget *entry = find_widget_of_type(cell, GTK_TYPE_ENTRY);
    ASSERT_TRUE(entry != NULL);
    ASSERT_TRUE(gtk_widget_get_width(cell) > 500);
    ASSERT_TRUE(gtk_widget_get_width(entry) > 500);

    /* and it follows when the window gets narrower or wider */
    [window setContentSize:NSMakeSize(420, 240)];
    pump_events(30);
    int narrow = gtk_widget_get_width(entry);
    [window setContentSize:NSMakeSize(800, 240)];
    pump_events(30);
    int wide = gtk_widget_get_width(entry);
    ASSERT_TRUE(wide > narrow + 200);
    [window close];
}

static void test_table_context_menu_and_cell_editing(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestEditableTableDS *ds = [TestEditableTableDS new];
    ds.rows = [@[ @"one", @"two", @"three" ] mutableCopy];
    TestClickedTableView *tv = [[TestClickedTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    col.editable = YES;
    [tv addTableColumn:col];
    tv.dataSource = ds;
    window.contentView = tv;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    /* a secondary click on a row reaches the table, with the point of that row */
    GtkWidget *list = find_widget_of_type([tv _gtkWidget], GTK_TYPE_LIST_BOX);
    GtkWidget *row = GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), 2));
    graphene_rect_t bounds;
    ASSERT_TRUE(gtk_widget_compute_bounds(row, list, &bounds));
    GtkGesture *secondary = NULL;
    GListModel *controllers = gtk_widget_observe_controllers(list);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_GESTURE_CLICK(c) && gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) == GDK_BUTTON_SECONDARY) {
            secondary = GTK_GESTURE(c);
        }
        g_object_unref(c);
    }
    g_object_unref(controllers);
    ASSERT_TRUE(secondary != NULL);
    g_signal_emit_by_name(secondary, "pressed", 1, 20.0, (double)(bounds.origin.y + bounds.size.height / 2.0f));
    ASSERT_EQ(tv.menuRequests, 1);
    ASSERT_EQ(tv.menuRow, 2);

    /* -editColumn:row:withEvent:select: puts the cell into editing */
    GtkWidget *cell = gtk_widget_get_first_child(gtk_list_box_row_get_child(GTK_LIST_BOX_ROW(row)));
    ASSERT_TRUE(!gtk_editable_get_editable(GTK_EDITABLE(cell)));
    /* GtkEntry's own click gesture claims a press on the entry, and the list would not select the row: it only
       listens while the cell is being edited */
    ASSERT_EQ(entry_click_gesture_phases(cell, GTK_PHASE_NONE), 1);
    ASSERT_EQ(entry_click_gesture_phases(cell, GTK_PHASE_BUBBLE), 0);
    [tv editColumn:0 row:2 withEvent:nil select:YES];
    ASSERT_TRUE(gtk_editable_get_editable(GTK_EDITABLE(cell)));
    ASSERT_EQ(entry_click_gesture_phases(cell, GTK_PHASE_BUBBLE), 1);
    ASSERT_EQ(entry_click_gesture_phases(cell, GTK_PHASE_NONE), 0);
    ASSERT_TRUE(gtk_widget_get_state_flags(cell) & GTK_STATE_FLAG_FOCUS_WITHIN);

    /* values changed after -reloadData, in the same event, are shown */
    [tv reloadData];
    ds.rows[0] = @"changed";
    pump_events(5);
    row = GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), 0));
    cell = gtk_widget_get_first_child(gtk_list_box_row_get_child(GTK_LIST_BOX_ROW(row)));
    ASSERT_STR_EQ(gtk_editable_get_text(GTK_EDITABLE(cell)), "changed");
    [window orderOut:nil];
}

/* An image view which notes a secondary click, and shows no menu (that would wait for the user) */
@interface TestMenuImageView : NSImageView
@property (nonatomic, assign) int menuRequests;
@end

@implementation TestMenuImageView
- (NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    _menuRequests++;
    return nil;
}
@end

/* A container which notes the secondary clicks that reach it */
@interface TestRightClickContainer : NSView
@property (nonatomic, assign) int rightClicks;
@end

@implementation TestRightClickContainer
- (void)rightMouseDown:(NSEvent *)event {
    (void)event;
    _rightClicks++;
}
@end

static GtkGesture *secondary_click_gesture(GtkWidget *w) {
    GtkGesture *secondary = NULL;
    GListModel *controllers = gtk_widget_observe_controllers(w);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_GESTURE_CLICK(c) && gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) == GDK_BUTTON_SECONDARY) {
            secondary = GTK_GESTURE(c);
        }
        g_object_unref(c);
    }
    g_object_unref(controllers);
    return secondary;
}

static void test_image_view_context_menu(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestRightClickContainer *container = [[TestRightClickContainer alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    TestMenuImageView *withMenu = [[TestMenuImageView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    NSImageView *plain = [[NSImageView alloc] initWithFrame:NSMakeRect(150, 0, 100, 100)];
    [container addSubview:withMenu];
    [container addSubview:plain];
    window.contentView = container;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    /* a secondary click on an image view asks that view for its menu (this one has none, so the click goes on to
       the superview, as in AppKit) */
    GtkGesture *secondary = secondary_click_gesture([withMenu _gtkWidget]);
    ASSERT_TRUE(secondary != NULL);
    g_signal_emit_by_name(secondary, "pressed", 1, 10.0, 10.0);
    ASSERT_EQ(withMenu.menuRequests, 1);
    ASSERT_EQ(container.rightClicks, 1);

    /* one without a menu hands the click on to its superview too */
    secondary = secondary_click_gesture([plain _gtkWidget]);
    ASSERT_TRUE(secondary != NULL);
    g_signal_emit_by_name(secondary, "pressed", 1, 10.0, 10.0);
    ASSERT_EQ(container.rightClicks, 2);
    [window orderOut:nil];
}

static void test_popover_positioning_rect(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    NSViewController *controller = [NSViewController new];
    controller.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;

    /* an empty rect stands for the bounds of the view */
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    GtkWidget *widget = find_widget_of_type([view _gtkWidget], GTK_TYPE_POPOVER);
    ASSERT_TRUE(widget != NULL);
    int width = gtk_widget_get_width([view _gtkWidget]);
    int height = gtk_widget_get_height([view _gtkWidget]);
    ASSERT_TRUE(width > 1 && height > 1);
    GdkRectangle rect;
    ASSERT_TRUE(gtk_popover_get_pointing_to(GTK_POPOVER(widget), &rect));
    ASSERT_EQ(rect.x, 0);
    ASSERT_EQ(rect.y, 0);
    ASSERT_EQ(rect.width, width);
    ASSERT_EQ(rect.height, height);
    ASSERT_EQ(gtk_popover_get_position(GTK_POPOVER(widget)), GTK_POS_TOP);

    /* any other rect is used as given, converted from the unflipped view */
    [popover showRelativeToRect:NSMakeRect(10, 20, 5, 6) ofView:view preferredEdge:NSRectEdgeMaxY];
    ASSERT_TRUE(gtk_popover_get_pointing_to(GTK_POPOVER(widget), &rect));
    ASSERT_EQ(rect.x, 10);
    ASSERT_EQ(rect.y, height - 26);
    ASSERT_EQ(rect.width, 5);
    ASSERT_EQ(rect.height, 6);

    [popover close];
    pump_events(5);
    [window orderOut:nil];
}

/* A view as high as the screen leaves no room above or below it. GTK then closes the popover again at once; AppKit
 * shows it over the view instead. */
static void test_popover_shows_when_there_is_no_room(void) {
    [NSApplication sharedApplication];
    GListModel *monitors = gdk_display_get_monitors(gdk_display_get_default());
    GdkMonitor *monitor = GDK_MONITOR(g_list_model_get_item(monitors, 0));
    ASSERT_TRUE(monitor != NULL);
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    g_object_unref(monitor);

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 400.0, geometry.height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, geometry.height)];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(40);

    NSViewController *controller = [NSViewController new];
    controller.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, geometry.height / 3)];
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(100);

    GtkWidget *widget = find_widget_of_type([view _gtkWidget], GTK_TYPE_POPOVER);
    ASSERT_TRUE(widget != NULL);
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(gtk_widget_get_mapped(widget));
    GdkRectangle rect;
    ASSERT_TRUE(gtk_popover_get_pointing_to(GTK_POPOVER(widget), &rect));
    ASSERT_EQ(rect.width, 1);
    ASSERT_EQ(rect.height, 1);
    ASSERT_EQ(rect.x, gtk_widget_get_width([view _gtkWidget]) / 2);

    /* closing it by the app is not mistaken for GTK giving up, and showing it again starts over with the whole rect */
    [popover close];
    pump_events(100);
    ASSERT_TRUE(!popover.shown);
    ASSERT_TRUE(!gtk_widget_get_mapped(widget));
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(100);
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(gtk_widget_get_mapped(widget));

    [popover close];
    pump_events(20);
    [window orderOut:nil];
}

static BOOL pointer_grabbed(void) {
    GdkDisplay *display = gdk_display_get_default();
    return gdk_display_device_is_grabbed(display, gdk_seat_get_pointer(gdk_display_get_default_seat(display)));
}

static void test_popover_keeps_grab_after_dropdown(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    NSViewController *controller = [NSViewController new];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 150, 30)];
    [popup addItemsWithTitles:@[ @"one", @"two" ]];
    controller.view = popup;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    ASSERT_TRUE(pointer_grabbed());

    GtkWidget *dropdown = [popup _gtkWidget];
    GtkWidget *list = find_widget_of_type(dropdown, GTK_TYPE_POPOVER);
    ASSERT_TRUE(list != NULL);
    gtk_popover_popup(GTK_POPOVER(list));
    pump_events(30);
    ASSERT_TRUE(gtk_widget_get_mapped(list));
    gtk_popover_popdown(GTK_POPOVER(list));
    pump_events(30);

    /* without the grab, clicks outside no longer close the popover */
    ASSERT_TRUE(pointer_grabbed());
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(gtk_widget_get_mapped(dropdown));

    [popover close];
    pump_events(30);
    ASSERT_TRUE(!popover.shown);
    ASSERT_TRUE(!pointer_grabbed());
}

/* A widget's controller: two of these are two widgets of the same kind */
@interface TestMenuController : NSViewController
@property (nonatomic, assign) int actions;
@property (nonatomic, assign) int validations;
@end

@implementation TestMenuController
- (void)widgetAction:(id)sender {
    (void)sender;
    _actions++;
}
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    (void)menuItem;
    _validations++;
    return YES;
}
@end

@interface TestMenuWindowDelegate : NSObject
@property (nonatomic, assign) int actions;
@end

@implementation TestMenuWindowDelegate
- (void)windowAction:(id)sender {
    (void)sender;
    _actions++;
}
@end

/* Stands for the user choosing the first item of the open context menu */
static gboolean choose_first_context_item(gpointer user_data) {
    GtkWidget *popover = find_widget_of_type(GTK_WIDGET(user_data), GTK_TYPE_POPOVER_MENU);
    if (!popover || !gtk_widget_get_mapped(popover)) return G_SOURCE_CONTINUE;
    gtk_widget_activate_action(popover, "cr.item0", NULL);
    gtk_popover_popdown(GTK_POPOVER(popover));
    return G_SOURCE_REMOVE;
}

static void choose_from_context_menu(SEL action, NSView *view) {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Item" action:action keyEquivalent:@""];
    g_timeout_add(20, choose_first_context_item, [view _gtkWidget]);
    [NSMenu popUpContextMenu:menu withEvent:nil forView:view];
    pump_events(10);
}

static void test_context_menu_action_follows_responder_chain(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestMenuWindowDelegate *windowDelegate = [TestMenuWindowDelegate new];
    window.delegate = (id)windowDelegate;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    TestMenuController *first = [TestMenuController new];
    first.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    TestMenuController *second = [TestMenuController new];
    second.view = [[NSView alloc] initWithFrame:NSMakeRect(200, 0, 200, 200)];
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [second.view addSubview:inner];
    [content addSubview:first.view];
    [content addSubview:second.view];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    /* the action goes to the widget whose menu was opened, which also validates it */
    choose_from_context_menu(@selector(widgetAction:), second.view);
    ASSERT_EQ(second.actions, 1);
    ASSERT_EQ(first.actions, 0);
    ASSERT_TRUE(second.validations > 0);
    ASSERT_EQ(first.validations, 0);

    choose_from_context_menu(@selector(widgetAction:), first.view);
    ASSERT_EQ(first.actions, 1);
    ASSERT_EQ(second.actions, 1);

    /* from a view inside the widget, the chain leads up to its controller */
    choose_from_context_menu(@selector(widgetAction:), inner);
    ASSERT_EQ(second.actions, 2);
    ASSERT_EQ(first.actions, 1);

    /* what the views do not answer, the window's delegate does */
    choose_from_context_menu(@selector(windowAction:), inner);
    ASSERT_EQ(windowDelegate.actions, 1);

    /* outside a context menu the chain starts at the first responder */
    ASSERT_TRUE([window makeFirstResponder:inner]);
    ASSERT_TRUE([NSApp targetForAction:@selector(widgetAction:)] == second);
    ASSERT_TRUE([window makeFirstResponder:first.view]);
    ASSERT_TRUE([NSApp targetForAction:@selector(widgetAction:)] == first);
    [window orderOut:nil];
}

@interface TestFocusView : NSView
@end

@implementation TestFocusView
- (BOOL)acceptsFirstResponder { return YES; }
@end

typedef struct {
    GtkWidget *view;
    GtkWindow *window;
    BOOL focusWasInMenu;
} MenuFocusProbe;

/* Stands for the user pressing Escape in the open context menu */
static gboolean close_context_menu_unchosen(gpointer user_data) {
    MenuFocusProbe *probe = user_data;
    GtkWidget *popover = find_widget_of_type(probe->view, GTK_TYPE_POPOVER_MENU);
    if (!popover || !gtk_widget_get_mapped(popover)) return G_SOURCE_CONTINUE;
    GtkWidget *focus = gtk_window_get_focus(probe->window);
    probe->focusWasInMenu = focus && gtk_widget_is_ancestor(focus, popover);
    gtk_popover_popdown(GTK_POPOVER(popover));
    return G_SOURCE_REMOVE;
}

/* A menu that closes without a choice leaves the first responder and the keyboard focus where they were: a focused
 * list keeps its focused selection and its keys (the menu takes GTK's focus while it is open, and GTK puts it
 * elsewhere when the menu closes) */
static void test_context_menu_keeps_first_responder(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    TestFocusView *list = [[TestFocusView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    TestFocusView *other = [[TestFocusView alloc] initWithFrame:NSMakeRect(200, 0, 200, 200)];
    [content addSubview:list];
    [content addSubview:other];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    for (int round = 0; round < 2; round++) {
        /* the second round opens the menu of the other view: the responder is still the list */
        TestFocusView *menuView = round == 0 ? list : other;
        ASSERT_TRUE([window makeFirstResponder:list]);
        pump_events(10);

        NSMenu *menu = [NSMenu new];
        [menu addItemWithTitle:@"Item" action:@selector(copy:) keyEquivalent:@""];
        MenuFocusProbe probe = { [menuView _gtkWidget], GTK_WINDOW([window _gtkWindowWidget]), NO };
        g_timeout_add(20, close_context_menu_unchosen, &probe);
        [NSMenu popUpContextMenu:menu withEvent:nil forView:menuView];
        pump_events(20);

        ASSERT_TRUE(probe.focusWasInMenu);
        ASSERT_TRUE(window.firstResponder == list);
        ASSERT_TRUE(gtk_window_get_focus(probe.window) == [list _gtkWidget]);
    }
    [window orderOut:nil];
}

/* The entries of a GtkPopoverMenu: finds the one with this label below the widget */
static GtkWidget *find_menu_button(GtkWidget *widget, const char *label) {
    if (g_strcmp0(G_OBJECT_TYPE_NAME(widget), "GtkModelButton") == 0) {
        char *text = NULL;
        g_object_get(widget, "text", &text, NULL);
        /* a repeated submenu label may carry invisible characters after the visible ones */
        BOOL found = text && g_str_has_prefix(text, label);
        g_free(text);
        if (found) return widget;
    }
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child; child = gtk_widget_get_next_sibling(child)) {
        GtkWidget *found = find_menu_button(child, label);
        if (found) return found;
    }
    return NULL;
}

/* The page of the menu that the submenu entry opens */
static GtkWidget *submenu_page(GtkWidget *stack, GtkWidget *button) {
    if (!button) return NULL;
    char *name = NULL;
    g_object_get(button, "menu-name", &name, NULL);
    GtkWidget *page = name ? gtk_stack_get_child_by_name(GTK_STACK(stack), name) : NULL;
    g_free(name);
    return page;
}

static BOOL g_outer_submenu_is_right, g_nested_submenu_is_right;

static gboolean inspect_submenus(gpointer user_data) {
    GtkWidget *popover = find_widget_of_type(GTK_WIDGET(user_data), GTK_TYPE_POPOVER_MENU);
    if (!popover || !gtk_widget_get_mapped(popover)) return G_SOURCE_CONTINUE;
    GtkWidget *stack = find_widget_of_type(popover, GTK_TYPE_STACK);
    GtkWidget *main_page = stack ? gtk_stack_get_child_by_name(GTK_STACK(stack), "main") : NULL;
    if (main_page) {
        GtkWidget *outer = submenu_page(stack, find_menu_button(main_page, "Replace"));
        g_outer_submenu_is_right = outer && find_menu_button(outer, "Own") && !find_menu_button(outer, "Parents");

        GtkWidget *parent = submenu_page(stack, find_menu_button(main_page, "Parent"));
        GtkWidget *nested = parent ? submenu_page(stack, find_menu_button(parent, "Replace")) : NULL;
        g_nested_submenu_is_right = nested && find_menu_button(nested, "Parents") && !find_menu_button(nested, "Own");
    }
    gtk_popover_popdown(GTK_POPOVER(popover));
    return G_SOURCE_REMOVE;
}

static NSMenu *menu_with_submenu(NSString *title, NSMenu *submenu) {
    NSMenu *menu = [NSMenu new];
    NSMenuItem *item = [menu addItemWithTitle:title action:nil keyEquivalent:@""];
    item.submenu = submenu;
    return menu;
}

/* An item and its parent both have "Replace with…": each entry has to open its own submenu */
static void test_context_menu_submenus_with_equal_titles(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    NSMenu *own = [NSMenu new];
    [own addItemWithTitle:@"Own" action:nil keyEquivalent:@""];
    NSMenu *parents = [NSMenu new];
    [parents addItemWithTitle:@"Parents" action:nil keyEquivalent:@""];

    NSMenu *menu = menu_with_submenu(@"Replace with…", own);
    NSMenuItem *parentItem = [menu addItemWithTitle:@"Parent…" action:nil keyEquivalent:@""];
    parentItem.submenu = menu_with_submenu(@"Replace with…", parents);

    g_timeout_add(20, inspect_submenus, [view _gtkWidget]);
    [NSMenu popUpContextMenu:menu withEvent:nil forView:view];
    pump_events(10);

    ASSERT_TRUE(g_outer_submenu_is_right);
    ASSERT_TRUE(g_nested_submenu_is_right);
    [window orderOut:nil];
}

/* A view that takes the arrow keys and hands the others to super, as the playlist does */
@interface TestKeyView : NSView
@property (nonatomic, assign) int keyDownCount;
@property (nonatomic, assign) unsigned long lastLength;
@property (nonatomic, assign) unsigned lastChar;
@end

@implementation TestKeyView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    _keyDownCount++;
    NSString *chars = event.charactersIgnoringModifiers;
    _lastLength = chars.length;
    _lastChar = chars.length ? [chars characterAtIndex:0] : 0;
    if (chars.length == 1 && (_lastChar == NSDownArrowFunctionKey || _lastChar == NSUpArrowFunctionKey)) return;
    [super keyDown:event];
}
@end

/* The result of the key-pressed signal of the view's key controller: TRUE stops GTK's own handling of the key */
static BOOL view_key_press_stops_gtk(NSView *view, guint keyval, guint keycode) {
    GListModel *controllers = gtk_widget_observe_controllers([view _gtkWidget]);
    BOOL result = NO;
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_EVENT_CONTROLLER_KEY(c)) {
            gboolean handled = FALSE;
            g_signal_emit_by_name(c, "key-pressed", keyval, keycode, 0, &handled);
            result = handled;
        }
        g_object_unref(c);
    }
    g_object_unref(controllers);
    return result;
}

/* keyDown: as in AppKit: one that takes the key (does not call super) consumes it, and one that hands it on with
 * nobody taking it leaves it to GTK (focus navigation); the arrow keys' characters are one unit long */
static void test_key_down_consumed_or_left_to_gtk(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestKeyView *view = [[TestKeyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    ASSERT_TRUE(view_key_press_stops_gtk(view, GDK_KEY_Down, 116));
    ASSERT_EQ(view.keyDownCount, 1);
    ASSERT_EQ(view.lastLength, 1);
    ASSERT_EQ(view.lastChar, NSDownArrowFunctionKey);

    ASSERT_TRUE(view_key_press_stops_gtk(view, GDK_KEY_Up, 111));
    ASSERT_EQ(view.lastChar, NSUpArrowFunctionKey);

    /* a key the view hands on, with nobody in the chain taking it */
    ASSERT_TRUE(!view_key_press_stops_gtk(view, GDK_KEY_Tab, 23));
    ASSERT_EQ(view.keyDownCount, 3);
    ASSERT_TRUE(!view_key_press_stops_gtk(view, GDK_KEY_a, 38));
    ASSERT_EQ(view.lastLength, 1);
    ASSERT_EQ(view.lastChar, 'a');
    [window orderOut:nil];
}

/* GtkListBox changes the selection when the mouse button is released. The selection the table wants (a plain click
   selects only the row; shift and control, which a synthetic signal cannot carry, extend and toggle) has to come after
   that, or a real click with a pause between press and release got GTK's selection instead. */
static void test_multi_selection_click_applied_after_release(void) {
    [NSApplication sharedApplication];
    TestTableDS *ds = [[TestTableDS alloc] init];
    ds.rows = @[ @"A", @"B", @"C", @"D", @"E" ];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    tv.allowsMultipleSelection = YES;
    [tv addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    tv.dataSource = ds;
    window.contentView = tv;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    GtkWidget *list = find_widget_of_type([tv _gtkWidget], GTK_TYPE_LIST_BOX);
    GtkWidget *row = GTK_WIDGET(gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), 3));
    graphene_rect_t bounds;
    ASSERT_TRUE(gtk_widget_compute_bounds(row, list, &bounds));
    double y = bounds.origin.y + bounds.size.height / 2.0;
    GtkGesture *click = NULL;
    GListModel *controllers = gtk_widget_observe_controllers(list);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_GESTURE_CLICK(c) && gtk_event_controller_get_propagation_phase(c) == GTK_PHASE_CAPTURE &&
            gtk_gesture_single_get_button(GTK_GESTURE_SINGLE(c)) != GDK_BUTTON_SECONDARY) {
            click = GTK_GESTURE(c);
        }
        g_object_unref(c);
    }
    g_object_unref(controllers);
    ASSERT_TRUE(click != NULL);

    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    g_signal_emit_by_name(click, "pressed", 1, 20.0, y);
    pump_events(20); /* the main loop runs between the press and the release of a real click */
    ASSERT_EQ(tv.selectedRowIndexes.count, 1);
    ASSERT_EQ(tv.selectedRow, 0); /* nothing yet: the selection is GTK's to change on the release */

    /* GTK's own handler of the release adds rows (the table does not want them) */
    g_signal_emit_by_name(click, "released", 1, 20.0, y);
    gtk_list_box_select_row(GTK_LIST_BOX(list), gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), 1));
    pump_events(20);
    ASSERT_EQ(tv.selectedRowIndexes.count, 1);
    ASSERT_EQ(tv.selectedRow, 3);
    [window orderOut:nil];
}

void run_appkit_tests(void) {
    RUN_TEST(test_cassowary_priority_hierarchy);
    RUN_TEST(test_nsapplication_singleton);
    RUN_TEST(test_nsalert_gtk_dialog_and_response);
    RUN_TEST(test_closing_last_window_ends_running_app);
    RUN_TEST(test_sigterm_ends_app_while_context_menu_is_open);
    RUN_TEST(test_window_stack_slider_and_cairo_draw);
    RUN_TEST(test_autolayout_url_session_and_imageview);
    RUN_TEST(test_pasteboard_menus_fonts_and_containers);
    RUN_TEST(test_milestone5_tables_controls_and_panels);
    RUN_TEST(test_table_reload_keeps_selection);
    RUN_TEST(test_window_menubar_and_toolbar);
    RUN_TEST(test_view_events_and_dnd);
    RUN_TEST(test_font_manager_color_panel_and_table_headers);
    RUN_TEST(test_coregraphics_compat_and_framework_stubs);
    RUN_TEST(test_grid_first_baseline_alignment);
    RUN_TEST(test_stack_view_stretches_vertical_slider_column);
    RUN_TEST(test_color_well_reports_picked_color);
    RUN_TEST(test_search_field_and_image_button);
    RUN_TEST(test_text_field_sends_text_notifications);
    RUN_TEST(test_sheet_ends_with_its_return_code);
    RUN_TEST(test_sheet_closed_by_the_window_manager_and_queue);
    RUN_TEST(test_nsalert_sheet);
    RUN_TEST(test_nsalert_suppression_button);
    RUN_TEST(test_table_context_menu_and_cell_editing);
    RUN_TEST(test_image_view_context_menu);
    RUN_TEST(test_table_last_column_fills_the_table);
    RUN_TEST(test_popover_positioning_rect);
    RUN_TEST(test_popover_shows_when_there_is_no_room);
    RUN_TEST(test_popover_keeps_grab_after_dropdown);
    RUN_TEST(test_context_menu_action_follows_responder_chain);
    RUN_TEST(test_context_menu_submenus_with_equal_titles);
    RUN_TEST(test_context_menu_keeps_first_responder);
    RUN_TEST(test_key_down_consumed_or_left_to_gtk);
    RUN_TEST(test_control_font_reaches_text);
    RUN_TEST(test_tab_view_page_change_repaints_everything);
    RUN_TEST(test_multi_selection_click_applied_after_release);
}
