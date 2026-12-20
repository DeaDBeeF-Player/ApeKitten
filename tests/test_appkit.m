/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Cocoa/Cocoa.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreImage/CIFilterBuiltins.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "gtk_test_helpers.h"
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

/* Runs the main loop until `done` returns YES, for at most about a second. For results which a backend delivers a
   frame or two later than a fixed pump_events() count; the caller asserts the result afterwards. */
static void pump_events_until(BOOL (^done)(void)) {
    for (int i = 0; i < 200 && !done(); i++) {
        pump_events(1);
    }
}

typedef struct {
    int dialog_found;
    int expected_response;
    char primary_text[256];
    char secondary_text[256];
    int check_suppression; /* tick the "do not show again" checkbox before answering */
} AlertProbe;

static GtkWidget *find_check_button(GtkWidget *w);

static void find_and_click_button(GtkWidget *w, int target_resp) {
    if (_cr_gtk_test_is_button(w)) {
        gpointer respPtr = g_object_get_data(G_OBJECT(w), "apekitten-response-id");
        if ((int)(intptr_t)respPtr == target_resp) {
            _cr_gtk_test_click(w);
            return;
        }
    }
    for (GtkWidget *child = _cr_gtk_first_child(w); child != NULL; child = _cr_gtk_next_sibling(child)) {
        find_and_click_button(child, target_resp);
    }
}

static gboolean probe_and_respond_cb(gpointer user_data) {
    AlertProbe *probe = (AlertProbe *)user_data;
    GList *toplevels = _cr_gtk_toplevels();
    for (GList *l = toplevels; l != NULL; l = l->next) {
        GtkWidget *w = l->data;
        const char *primary = g_object_get_data(G_OBJECT(w), "apekitten-alert-primary");
        if (primary && _cr_gtk_test_mapped(w)) { /* not the hidden window of an ended sheet */
            if (probe->check_suppression) {
                GtkWidget *check = find_check_button(w);
                if (check) _cr_gtk_check_set_active(check, TRUE);
            }
            const char *secondary = g_object_get_data(G_OBJECT(w), "apekitten-alert-secondary");
            snprintf(probe->primary_text, sizeof(probe->primary_text), "%s", primary);
            if (secondary) {
                snprintf(probe->secondary_text, sizeof(probe->secondary_text), "%s", secondary);
            }
            probe->dialog_found = 1;
            find_and_click_button(w, probe->expected_response);
            break;
        }
    }
    _cr_gtk_toplevels_free(toplevels);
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
    if (_cr_gtk_test_is_scale(w)) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c != NULL; c = _cr_gtk_next_sibling(c)) {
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

    AlertProbe probe;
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
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:view];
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

/* The same with an NSPopover open (a transient one holds a grab) */
@interface TestSigtermInPopoverDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSPopover *popover;
@end

static gboolean sigterm_in_popover_open_cb(gpointer user_data) {
    TestSigtermInPopoverDelegate *delegate = (__bridge TestSigtermInPopoverDelegate *)user_data;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    NSViewController *controller = [NSViewController new];
    controller.view = content;
    delegate.popover = [NSPopover new];
    delegate.popover.contentViewController = controller;
    delegate.popover.behavior = NSPopoverBehaviorTransient;
    [delegate.popover showRelativeToRect:NSMakeRect(80, 30, 20, 20) ofView:delegate.window.contentView
                           preferredEdge:NSRectEdgeMaxY];
    return G_SOURCE_REMOVE;
}

@implementation TestSigtermInPopoverDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 200.0, 100.0)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    [self.window makeKeyAndOrderFront:nil];
    g_timeout_add(300, sigterm_in_popover_open_cb, (__bridge void *)self);
    g_timeout_add(900, sigterm_in_menu_send_cb, NULL);
}
@end

int run_sigterm_in_popover_scenario(void) {
    NSApplication *app = [NSApplication sharedApplication];
    TestSigtermInPopoverDelegate *delegate = [[TestSigtermInPopoverDelegate alloc] init];
    app.delegate = delegate;
    g_timeout_add_seconds(10, scenario_timeout_cb, NULL);
    [app run];
    return SCENARIO_RUN_ENDED;
}

static void test_sigterm_ends_app_while_popover_is_open(void) {
    char *argv[] = { "/proc/self/exe", "--sigterm-in-popover", NULL };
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

    GList *toplevels = _cr_gtk_toplevels();
    GtkWidget *foundScale = NULL;
    for (GList *l = toplevels; l != NULL && !foundScale; l = l->next) {
        foundScale = find_scale_recursive(l->data);
    }
    _cr_gtk_toplevels_free(toplevels);
    ASSERT_TRUE(foundScale != NULL);

    int prevDraws = drawView.drawCount;
    _cr_gtk_test_scale_set_value(foundScale, 77.0);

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
    return @[ @"org.apekitten.test-item" ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:@"org.apekitten.test-item"]) {
        return [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:nil];
    }
    return nil;
}

+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ @"org.apekitten.test-item" ];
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

    /* 1. NSPasteboard + NSKeyedArchiver roundtrip (like the drag and drop of list items) */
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
    NSSize sz = [@"ApeKitten" sizeWithAttributes:@{ NSFontAttributeName: font }];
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

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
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

static void _click_button_with_label(GtkWidget *w, const char *label) {
    if (!w) return;
    if (_cr_gtk_test_is_button(w)) {
        const char *l = _cr_gtk_test_button_label(w);
        if (l && strcmp(l, label) == 0) {
            _cr_gtk_test_click(w);
            return;
        }
    }
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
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

    /* Inspect the live window to verify the menu bar and toolbar buttons exist */
    GtkWidget *foundWin = _cr_gtk_test_find_window_titled("Chrome Test");
    ASSERT_TRUE(foundWin != NULL);
    ASSERT_EQ(_cr_gtk_test_count(foundWin, _CR_TEST_MENU_BAR), 1);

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

static NSWindow *sheet_test_window(void);

static void test_view_events_and_dnd(void) {
    [NSApplication sharedApplication];
    TestInteractiveView *view = [[TestInteractiveView alloc] initWithFrame:NSMakeRect(0, 0, 200, 150)];
    [view registerForDraggedTypes:@[ NSPasteboardTypeString, NSPasteboardTypeFileURL ]];
    ASSERT_EQ(view.registeredDraggedTypes.count, 2);

    /* A wheel turn over the view in a window reaches scrollWheel: (real events on GTK 3 through the input router, the
       view's controller on GTK 4); GTK's deltas are the opposite of AppKit's */
    NSWindow *window = sheet_test_window();
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    _cr_gtk_test_scroll([view _gtkWidget], 50, 40, 0.0, 3.0);
    ASSERT_EQ(view.scrollCount, 1);
    ASSERT_DOUBLE_EQ(view.lastScrollY, -3.0, 1e-6);
    NSEvent *scrollEv = [[NSEvent alloc] init];
    scrollEv.type = NSEventTypeScrollWheel;

    /* Simulate dragging session & destination drop */
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:(id<NSPasteboardWriting>)@"track.flac"];
    NSDraggingSession *sess = [view beginDraggingSessionWithItems:@[ di ] event:scrollEv source:(id _Nonnull)nil];
    ASSERT_TRUE(sess != nil);
    [sess.draggingPasteboard setString:@"track.flac" forType:NSPasteboardTypeString];
    ASSERT_EQ([view draggingEntered:sess], (long long)NSDragOperationCopy);
    ASSERT_TRUE([view performDragOperation:sess]);
    ASSERT_EQ(view.dropCount, 1);
    ASSERT_STR_EQ([view.droppedString UTF8String], "track.flac");

    [view unregisterDraggedTypes];
    ASSERT_EQ(view.registeredDraggedTypes.count, 0);
}

@interface NSView (CRTestDndPoint)
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y;
@end

#if CR_GTK == 3
static BOOL dnd_points_equal(NSPoint a, NSPoint b) {
    return fabs(a.x - b.x) < 1.01 && fabs(a.y - b.y) < 1.01;
}
#endif

/* A view which drags what it is told to and records what drops on it. */
@interface TestDndView : NSView <NSDraggingDestination, NSDraggingSource>
@property (nonatomic, assign) BOOL canDrag, began;
@property (nonatomic, assign) int downs, ups, entered, updated, exited, prepared, performed, concluded, ended;
@property (nonatomic, assign) NSDragOperation answer, lastMask, endedOp;
@property (nonatomic, assign) NSPoint lastLocation;
@property (nonatomic, copy) NSString *dropped;
@property (nonatomic, weak) id lastSource;
@end

@implementation TestDndView
- (void)mouseDown:(NSEvent *)event { (void)event; _downs++; _began = NO; }
- (void)mouseUp:(NSEvent *)event { (void)event; _ups++; }
- (void)mouseDragged:(NSEvent *)event {
    if (!_canDrag || _began) return;
    _began = YES;
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:(id<NSPasteboardWriting>)@"dnd-test-item"];
    NSImage *img = [NSImage imageWithSize:NSMakeSize(24, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor redColor] set];
        NSRectFill(r);
        return YES;
    }];
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    [di setDraggingFrame:NSMakeRect(pt.x - 12, pt.y - 8, 24, 16) contents:img];
    [self beginDraggingSessionWithItems:@[ di ] event:event source:self];
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session; (void)context;
    return NSDragOperationCopy | NSDragOperationMove | NSDragOperationGeneric;
}
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    (void)session; (void)p;
    _ended++;
    _endedOp = op;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)s {
    _entered++;
    _lastLocation = s.draggingLocation;
    _lastMask = s.draggingSourceOperationMask;
    _lastSource = s.draggingSource;
    return _answer;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)s {
    _updated++;
    _lastLocation = s.draggingLocation;
    return _answer;
}
- (void)draggingExited:(id<NSDraggingInfo>)s { (void)s; _exited++; }
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)s { (void)s; _prepared++; return YES; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)s {
    _performed++;
    _lastLocation = s.draggingLocation;
    _lastMask = s.draggingSourceOperationMask;
    _dropped = [s.draggingPasteboard stringForType:NSPasteboardTypeString];
    return YES;
}
- (void)concludeDragOperation:(id<NSDraggingInfo>)s { (void)s; _concluded++; }
@end

/* A drag from one view to the views of a window, with a pointer the X server moves (GTK 3: GTK runs the whole drag,
   so this is the real chain of the drag source and drop site; GTK 4 has no such pointer, there the part which does not
   need one is checked): the pasteboard, entered/updated/exited while the pointer moves between two views, the drop, the
   source's end with the operation, no mouseUp for the view which started the drag, Escape cancelling it. */
static void test_drag_and_drop_between_views(void) {
    [NSApplication sharedApplication];
    TestDndView *root = [[TestDndView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    TestDndView *left = [[TestDndView alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    TestDndView *rightA = [[TestDndView alloc] initWithFrame:NSMakeRect(150, 0, 75, 200)];
    TestDndView *rightB = [[TestDndView alloc] initWithFrame:NSMakeRect(225, 0, 75, 200)];
    [root addSubview:left];
    [root addSubview:rightA];
    [root addSubview:rightB];
    left.canDrag = YES;
    rightA.answer = NSDragOperationCopy;
    rightB.answer = NSDragOperationMove;
    [rightA registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    [rightB registerForDraggedTypes:@[ NSPasteboardTypeString ]];
    NSWindow *window = sheet_test_window();
    window.contentView = root;
    [window makeKeyAndOrderFront:nil];
    pump_events(30);
    GtkWidget *lw = [left _gtkWidget];
    GtkWidget *top = _cr_gtk_toplevel(lw);

    /* GTK 4 starts a real drag for a session whatever the pointer does, and a drag which nobody ends keeps the pointer
       grab: the part below is GTK 3 only (test_view_events_and_dnd has the model part for both) */
    if (!_cr_gtk_test_real_pointer_available(top)) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
#if CR_GTK == 3
    /* a session which no button is held for puts its items on the drag pasteboard and starts no drag */
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:(id<NSPasteboardWriting>)@"pb-item"];
    NSDraggingSession *probe = [rightA beginDraggingSessionWithItems:@[ di ] event:(NSEvent * _Nonnull)nil source:left];
    ASSERT_STR_EQ([[probe.draggingPasteboard stringForType:NSPasteboardTypeString] UTF8String], "pb-item");
    pump_events(5);
    ASSERT_EQ(left.ended, 0);

    /* the left view is not a drop site: a drop on it is refused; the others are */
    ASSERT_EQ(left.registeredDraggedTypes.count, 0);
    int px = 0, py = 0;
    {   /* the points in the toplevel */
        int x, y;
        ASSERT_TRUE(gtk_widget_translate_coordinates(lw, top, 50, 40, &x, &y));
        px = x; py = y;
    }
    _cr_gtk_test_real_move(top, px, py);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    pump_events_until(^BOOL { return left.downs == 1; });
    ASSERT_EQ(left.downs, 1);
    _cr_gtk_test_real_move(top, px + 10, py + 10);
    pump_events_until(^BOOL { return left.began; });
    ASSERT_TRUE(left.began); /* the router told the view about the drag */
    _cr_gtk_test_real_move(top, px + 30, py + 20);
    _cr_gtk_test_real_move(top, 170, 40);        /* over rightA */
    pump_events_until(^BOOL { return rightA.entered == 1; });
    ASSERT_EQ(rightA.entered, 1);
    ASSERT_EQ(rightB.entered, 0);
    ASSERT_TRUE(rightA.lastSource == left);
    ASSERT_TRUE(dnd_points_equal(rightA.lastLocation, [rightA _windowPointFromGtkX:20 y:40]));
    _cr_gtk_test_real_move(top, 180, 50);
    pump_events_until(^BOOL { return rightA.updated >= 1; });
    ASSERT_TRUE(rightA.updated >= 1);
    ASSERT_TRUE(dnd_points_equal(rightA.lastLocation, [rightA _windowPointFromGtkX:30 y:50]));
    _cr_gtk_test_real_move(top, 260, 60);        /* over rightB: A is left, B entered */
    pump_events_until(^BOOL { return rightB.entered == 1 && rightA.exited == 1; });
    ASSERT_EQ(rightA.exited, 1);
    ASSERT_EQ(rightB.entered, 1);
    ASSERT_EQ(rightB.performed, 0);
    _cr_gtk_test_real_move(top, 262, 62);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump_events_until(^BOOL { return rightB.performed == 1 && left.ended == 1; });
    ASSERT_EQ(rightB.prepared, 1);
    ASSERT_EQ(rightB.performed, 1);
    ASSERT_EQ(rightB.concluded, 1);
    ASSERT_STR_EQ([rightB.dropped UTF8String], "dnd-test-item");
    ASSERT_TRUE((rightB.lastMask & NSDragOperationMove) != 0);
    ASSERT_TRUE(dnd_points_equal(rightB.lastLocation, [rightB _windowPointFromGtkX:37 y:62]));
    ASSERT_EQ(rightA.performed, 0);
    ASSERT_EQ(left.ended, 1);
    ASSERT_EQ((long long)left.endedOp, (long long)NSDragOperationMove);
    ASSERT_EQ(left.ups, 0);                      /* AppKit gives the view no mouseUp after a dragging session */
    ASSERT_EQ(rightB.exited, 0);                 /* a drop is no exit */

    /* the pointer is free again: a click on the view is a press and a release */
    _cr_gtk_test_real_move(top, px, py);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE));
    pump_events_until(^BOOL { return left.ups == 1; });
    ASSERT_EQ(left.downs, 2);
    ASSERT_EQ(left.ups, 1);

    /* Escape cancels a drag: the source ends with no operation, the view under the pointer is told it was left */
    int endedBefore = left.ended, exitedA = rightA.exited, performedA = rightA.performed;
    _cr_gtk_test_real_move(top, px, py);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, TRUE));
    pump_events_until(^BOOL { return left.downs == 3; });
    _cr_gtk_test_real_move(top, px + 10, py + 10);
    pump_events_until(^BOOL { return left.began; });
    ASSERT_TRUE(left.began);
    _cr_gtk_test_real_move(top, 170, 40);
    _cr_gtk_test_real_move(top, 172, 42);
    int enteredA = rightA.entered;
    pump_events_until(^BOOL { return rightA.entered == enteredA + 1 && rightA.updated >= 2; });
    ASSERT_EQ(rightA.entered, enteredA + 1);
    ASSERT_TRUE(_cr_gtk_test_real_escape(top));
    pump_events_until(^BOOL { return left.ended == endedBefore + 1; });
    ASSERT_EQ(left.ended, endedBefore + 1);
    ASSERT_EQ((long long)left.endedOp, (long long)NSDragOperationNone);
    pump_events_until(^BOOL { return rightA.exited == exitedA + 1; });
    ASSERT_EQ(rightA.exited, exitedA + 1);
    ASSERT_EQ(rightA.performed, performedA);
    ASSERT_TRUE(_cr_gtk_test_real_button(top, FALSE)); /* let go of the button the test pressed */
    pump_events(10);
    ASSERT_EQ(left.ups, 1);
    [window orderOut:nil];
#endif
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
    ASSERT_TRUE(tinted != nil);
    (void)[tinted CGImageForProposedRect:&r context:nil hints:nil]; /* the handler draws when the bitmap is wanted */
    ASSERT_TRUE(hadCGContext);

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
    const char *own = _cr_gtk_test_widget_text(w);
    if (own && strcmp(own, text) == 0) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c != NULL; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *found = find_text_widget(c, text);
        if (found) return found;
    }
    return NULL;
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
    GList *toplevels = _cr_gtk_toplevels();
    for (GList *l = toplevels; l != NULL && !gtkEntry; l = l->next) {
        GtkWidget *w = l->data;
        gtkLabel = find_text_widget(w, "First line\nSecond");
        gtkEntry = find_text_widget(w, "value");
    }
    _cr_gtk_toplevels_free(toplevels);
    ASSERT_TRUE(gtkLabel != NULL && gtkEntry != NULL);
    /* window y of the first text baseline; controls centre their text in extra height */
    ASSERT_DOUBLE_EQ(_cr_gtk_test_first_baseline_y(gtkLabel), _cr_gtk_test_first_baseline_y(gtkEntry), 1.0);
    /* left open: closing the last window would end the test program */
}

/* The width of "Wxyz Wxyz" as the widget's own text (a label, the text of an entry, the label of a button) draws it */
static int text_width_in_widget(GtkWidget *w) {
    return _cr_gtk_test_text_width(w);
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
    ASSERT_DOUBLE_EQ(_cr_gtk_test_opacity(nb), 1.0, 0.0001);

    [tabs selectTabViewItemAtIndex:1];
    double lowest = 1.0;
    for (int i = 0; i < 60; i++) {
        pump_events(1);
        double o = _cr_gtk_test_opacity(nb);
        if (o < lowest) lowest = o;
    }
    ASSERT_TRUE(lowest < 1.0);
    ASSERT_TRUE(lowest > 0.9);
    ASSERT_DOUBLE_EQ(_cr_gtk_test_opacity(nb), 1.0, 0.0001);

    /* two changes in a row, then the same page again (no change at all) */
    [tabs selectTabViewItemAtIndex:2];
    [tabs selectTabViewItemAtIndex:0];
    [tabs selectTabViewItemAtIndex:0];
    pump_events(60);
    ASSERT_DOUBLE_EQ(_cr_gtk_test_opacity(nb), 1.0, 0.0001);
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
    /* a GTK 3 entry shows its new font a frame later (a focused one in a window which has the focus is no exception) */
    const int *firstWidths = big;
    pump_events_until(^BOOL {
        for (NSUInteger i = 0; i < 5; i++) {
            if (abs(text_width_in_widget([late[i] _gtkWidget]) - firstWidths[i]) > 2) return NO;
        }
        return YES;
    });
    for (NSUInteger i = 0; i < 5; i++) {
        ASSERT_DOUBLE_EQ(text_width_in_widget([late[i] _gtkWidget]), big[i], 2.0);
    }

    /* bold is wider than regular at the same size */
    for (NSControl *c in late) c.font = [NSFont boldSystemFontOfSize:26.0];
    /* GTK3 gives the text of an entry its new font a frame later than a label's (a fixed number of iterations is
       not enough there): wait for it, up to a second; the assertions below are the same on both backends */
    const int *bigWidths = big; /* a block cannot capture an array */
    pump_events_until(^BOOL {
        for (NSUInteger i = 0; i < 5; i++) {
            if (text_width_in_widget([late[i] _gtkWidget]) <= bigWidths[i]) return NO;
        }
        return YES;
    });
    for (NSUInteger i = 0; i < 5; i++) {
        ASSERT_TRUE(text_width_in_widget([late[i] _gtkWidget]) > big[i]);
    }

    /* and the font taken away again (waits as above) */
    for (NSControl *c in late) c.font = nil;
    const int *normalWidths = normal;
    pump_events_until(^BOOL {
        for (NSUInteger i = 0; i < 5; i++) {
            if (abs(text_width_in_widget([late[i] _gtkWidget]) - normalWidths[i]) > 1) return NO;
        }
        return YES;
    });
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

/* A colour chosen in the GTK dialog (GTK4: GtkColorDialogButton rgba change) updates color and sends the action. */
static void test_color_well_reports_picked_color(void) {
    NSColorWell *cw = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    CRColorWellProbe *probe = [CRColorWellProbe new];
    cw.target = probe;
    cw.action = @selector(wellChanged:);
    cw.color = [NSColor blueColor];
    ASSERT_EQ(probe.count, 0); /* a programmatic change sends nothing */
    GdkRGBA picked = { 1.0f, 0.5f, 0.0f, 1.0f };
    _cr_gtk_test_color_well_pick([cw _gtkWidget], &picked);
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
    _cr_gtk_test_type_text([field _gtkWidget], "d");
    ASSERT_EQ(target.actions, 1);
    ASSERT_EQ(target.changes, 1);
    pump_events(60);
    ASSERT_EQ(target.actions, 1);

    /* otherwise a moment later */
    field.sendsSearchStringImmediately = NO;
    _cr_gtk_test_type_text([field _gtkWidget], "e");
    ASSERT_EQ(target.actions, 1);
    pump_events(60);
    ASSERT_EQ(target.actions, 2);

    /* a borderless button that is only a picture is no wider than the picture */
    NSButton *button = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameListViewTemplate]
                                          target:nil action:NULL];
    button.bordered = NO;
    int width = _cr_gtk_test_natural_width([button _gtkWidget]);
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
        _cr_gtk_test_type_text([field _gtkWidget], "d");
        _cr_gtk_test_type_text([field _gtkWidget], "e");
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
        _cr_gtk_test_activate([field _gtkWidget]);
        ASSERT_EQ(d.ends, 1);
        ASSERT_EQ(d.actions, 1);

        /* a new edit begins again */
        _cr_gtk_test_type_text([field _gtkWidget], "f");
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
    _cr_gtk_test_type_text([search _gtkWidget], "q");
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

/* The widget of the window of an NSWindow, which the _cr_gtk_test_window_* functions take */
#define WIN_WIDGET(w) ([(w) _gtkWindowWidget])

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
    ASSERT_TRUE(_cr_gtk_test_window_modal(WIN_WIDGET(sheet)));
    ASSERT_TRUE(_cr_gtk_test_window_transient_for(WIN_WIDGET(sheet)) == WIN_WIDGET(parent));
    ASSERT_TRUE(_cr_gtk_test_window_group(WIN_WIDGET(sheet)) == _cr_gtk_test_window_group(WIN_WIDGET(parent)));
    ASSERT_TRUE(_cr_gtk_test_window_group(WIN_WIDGET(other)) != _cr_gtk_test_window_group(WIN_WIDGET(parent)));
    ASSERT_STR_EQ(_cr_gtk_test_window_title(WIN_WIDGET(sheet)), "");

    /* a window with a sheet cannot be closed by the user */
    [parent performClose:nil];
    ASSERT_TRUE(parent.isVisible);

    [parent endSheet:sheet returnCode:NSModalResponseOK];
    ASSERT_EQ(calls, 1);
    ASSERT_EQ(code, NSModalResponseOK);
    ASSERT_TRUE(!sheet.isVisible);
    ASSERT_TRUE(sheet.sheetParent == nil);
    ASSERT_TRUE(parent.attachedSheet == nil);
    ASSERT_TRUE(!_cr_gtk_test_window_modal(WIN_WIDGET(sheet)));
    ASSERT_TRUE(!_cr_gtk_test_window_has_group(WIN_WIDGET(parent)));
    ASSERT_STR_EQ(_cr_gtk_test_window_title(WIN_WIDGET(sheet)), "Window");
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
    _cr_gtk_test_window_close(WIN_WIDGET(first));
    pump_events(80); /* GTK presses an activated button a moment later */
    ASSERT_EQ(target.presses, 1);
    ASSERT_EQ(firstCode, NSModalResponseCancel);
    ASSERT_TRUE(parent.attachedSheet == second);
    ASSERT_TRUE(second.isVisible);

    /* without a Cancel button it just ends */
    ASSERT_EQ(secondCode, -1);
    _cr_gtk_test_window_close(WIN_WIDGET(second));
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
    ASSERT_TRUE(_cr_gtk_test_window_modal(WIN_WIDGET(sheet)));
    ASSERT_STR_EQ(g_object_get_data(G_OBJECT(WIN_WIDGET(sheet)), "apekitten-alert-primary"), "Save changes?");
    find_and_click_button([sheet _gtkWindowWidget], (int)NSAlertSecondButtonReturn);
    ASSERT_EQ(calls, 1);
    ASSERT_EQ(code, NSAlertSecondButtonReturn);
    ASSERT_TRUE(parent.attachedSheet == nil);

    /* closing it answers Cancel, not the default button */
    [alert beginSheetModalForWindow:parent completionHandler:handler];
    _cr_gtk_test_window_close(WIN_WIDGET(parent.attachedSheet));
    ASSERT_EQ(calls, 2);
    ASSERT_EQ(code, NSAlertThirdButtonReturn);
    ASSERT_TRUE(parent.attachedSheet == nil);
    [parent orderOut:nil];
}

static GtkWidget *find_check_button(GtkWidget *w) {
    if (!w) return NULL;
    if (_cr_gtk_test_is_check(w)) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c != NULL; c = _cr_gtk_next_sibling(c)) {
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
    ASSERT_TRUE(_cr_gtk_test_mapped(check));
    ASSERT_STR_EQ(_cr_gtk_test_check_label_text(check), "Do not show this message again");
    /* Return is for the default button, not for the checkbox */
    ASSERT_TRUE(_cr_gtk_focus(sheet) == _cr_gtk_test_window_default(sheet));
    _cr_gtk_check_set_active(check, TRUE); /* as a click does */
    find_and_click_button(sheet, (int)NSAlertFirstButtonReturn);
    ASSERT_EQ(state, NSControlStateValueOn);

    /* shown again, it has the same checkbox with the same state */
    [alert beginSheetModalForWindow:parent completionHandler:handler];
    pump_events(5);
    sheet = [parent.attachedSheet _gtkWindowWidget];
    ASSERT_TRUE(find_check_button(sheet) == check);
    ASSERT_TRUE(_cr_gtk_check_get_active(check));
    alert.suppressionButton.state = NSControlStateValueOff;
    find_and_click_button(sheet, (int)NSAlertFirstButtonReturn);
    ASSERT_EQ(state, NSControlStateValueOff);

    /* the application modal form has it too */
    AlertProbe probe;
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

    GtkWidget *list = _cr_gtk_test_find([tv _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *row = _cr_gtk_test_list_row(list, 0);
    GtkWidget *hbox = _cr_gtk_test_list_row_child(row);
    GtkWidget *cell0 = _cr_gtk_first_child(hbox);
    GtkWidget *cell1 = _cr_gtk_test_last_child(hbox);
    int w0 = _cr_gtk_width(cell0), w1 = _cr_gtk_width(cell1);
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
    GtkWidget *list2 = _cr_gtk_test_find([tv2 _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *row2 = _cr_gtk_test_list_row(list2, 0);
    GtkWidget *cell = _cr_gtk_first_child(_cr_gtk_test_list_row_child(row2));
    GtkWidget *entry = _cr_gtk_test_find(cell, _CR_TEST_ENTRY);
    ASSERT_TRUE(entry != NULL);
    ASSERT_TRUE(_cr_gtk_width(cell) > 500);
    ASSERT_TRUE(_cr_gtk_width(entry) > 500);

    /* and it follows when the window gets narrower or wider */
    [window setContentSize:NSMakeSize(420, 240)];
    pump_events(30);
    int narrow = _cr_gtk_width(entry);
    [window setContentSize:NSMakeSize(800, 240)];
    pump_events(30);
    int wide = _cr_gtk_width(entry);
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
    GtkWidget *list = _cr_gtk_test_find([tv _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *row = _cr_gtk_test_list_row(list, 2);
    double bx, by, bw, bh;
    ASSERT_TRUE(_cr_gtk_test_bounds(row, list, &bx, &by, &bw, &bh));
    _cr_gtk_test_press(list, 20.0, by + bh / 2.0, GDK_BUTTON_SECONDARY, 1, 0);
    _cr_gtk_test_release(list, 20.0, by + bh / 2.0, GDK_BUTTON_SECONDARY, 0);
    ASSERT_EQ(tv.menuRequests, 1);
    ASSERT_EQ(tv.menuRow, 2);

    /* -editColumn:row:withEvent:select: puts the cell into editing */
    GtkWidget *cell = _cr_gtk_first_child(_cr_gtk_test_list_row_child(row));
    ASSERT_TRUE(!_cr_gtk_test_editable(cell));
    /* GtkEntry's own click handling claims a press on the entry, and the list would not select the row: the entry
       only takes the pointer while the cell is being edited */
    ASSERT_TRUE(!_cr_gtk_test_entry_takes_pointer(cell));
    [tv editColumn:0 row:2 withEvent:nil select:YES];
    ASSERT_TRUE(_cr_gtk_test_editable(cell));
    ASSERT_TRUE(_cr_gtk_test_entry_takes_pointer(cell));
    ASSERT_TRUE(_cr_gtk_focus_within(cell));

    /* values changed after -reloadData, in the same event, are shown */
    [tv reloadData];
    ds.rows[0] = @"changed";
    pump_events(5);
    row = _cr_gtk_test_list_row(list, 0);
    cell = _cr_gtk_first_child(_cr_gtk_test_list_row_child(row));
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(cell), "changed");
    [window orderOut:nil];
}

/* A data source which counts the values it is given */
@interface TestCellEditDS : TestEditableTableDS
@property (nonatomic, assign) int sets;
@end

@implementation TestCellEditDS
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    self.sets++;
    [super tableView:tableView setObjectValue:object forTableColumn:tableColumn row:row];
}
@end

/* A table of three editable rows in a shown window */
typedef struct {
    NSWindow *window;
    TestCellEditDS *ds;
    NSTableView *table;
    GtkWidget *list;
} CellEditFixture;

static CellEditFixture cell_edit_fixture(void) {
    CellEditFixture f;
    f.window = sheet_test_window();
    f.ds = [TestCellEditDS new];
    f.ds.rows = [@[ @"one", @"two", @"three" ] mutableCopy];
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    col.editable = YES;
    [f.table addTableColumn:col];
    f.table.dataSource = f.ds;
    f.window.contentView = f.table;
    [f.window makeKeyAndOrderFront:nil];
    pump_events(20);
    f.list = _cr_gtk_test_find([f.table _gtkWidget], _CR_TEST_LIST_BOX);
    return f;
}

static GtkWidget *cell_edit_field(CellEditFixture f, int row) {
    return _cr_gtk_first_child(_cr_gtk_test_list_row_child(_cr_gtk_test_list_row(f.list, row)));
}

/* Editing a cell: the text goes to the data source on Return, Escape puts the old text back, leaving the cell (another
   cell, another row, the focus) keeps what was typed, and only the cell being edited is live */
static void test_table_cell_editing_ends(void) {
    [NSApplication sharedApplication];
    CellEditFixture f = cell_edit_fixture();
    GtkWidget *c0 = cell_edit_field(f, 0), *c1 = cell_edit_field(f, 1), *c2 = cell_edit_field(f, 2);

    /* Return commits */
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    ASSERT_TRUE(_cr_gtk_test_editable(c1));
    ASSERT_TRUE(_cr_gtk_test_entry_takes_pointer(c1));
    _cr_gtk_test_type_text(c1, "!");
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(c1), "two!");
    ASSERT_EQ(f.ds.sets, 0); /* nothing is written while typing */
    _cr_gtk_test_activate(c1);
    ASSERT_EQ(f.ds.sets, 1);
    ASSERT_STR_EQ([f.ds.rows[1] UTF8String], "two!");
    ASSERT_TRUE(!_cr_gtk_test_editable(c1));
    ASSERT_TRUE(!_cr_gtk_test_entry_takes_pointer(c1));
    ASSERT_TRUE(!_cr_gtk_focus_within(c1));

    /* Escape puts the old text back and writes nothing */
    [f.table editColumn:0 row:2 withEvent:nil select:YES];
    ASSERT_TRUE(_cr_gtk_test_editable(c2));
    _cr_gtk_test_type_text(c2, "?");
    ASSERT_TRUE(_cr_gtk_test_key_press_handled(c2, GDK_KEY_Escape, 9));
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(c2), "three");
    ASSERT_EQ(f.ds.sets, 1);
    ASSERT_TRUE(!_cr_gtk_test_editable(c2));
    ASSERT_TRUE(!_cr_gtk_test_entry_takes_pointer(c2));

    /* editing another cell ends the first one and keeps its text */
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    _cr_gtk_test_type_text(c0, "a");
    [f.table editColumn:0 row:2 withEvent:nil select:YES];
    ASSERT_EQ(f.ds.sets, 2);
    ASSERT_STR_EQ([f.ds.rows[0] UTF8String], "onea");
    ASSERT_TRUE(!_cr_gtk_test_editable(c0));
    ASSERT_TRUE(_cr_gtk_test_editable(c2));
    ASSERT_TRUE(_cr_gtk_test_entry_takes_pointer(c2));
    ASSERT_TRUE(!_cr_gtk_test_entry_takes_pointer(c0));

    /* losing the keyboard focus ends it too (another control, the window) */
    _cr_gtk_test_type_text(c2, "b");
    gtk_window_set_focus(GTK_WINDOW(WIN_WIDGET(f.window)), NULL);
    ASSERT_EQ(f.ds.sets, 3);
    ASSERT_STR_EQ([f.ds.rows[2] UTF8String], "threeb");
    ASSERT_TRUE(!_cr_gtk_test_editable(c2));

    /* selecting another row ends it (after the list has settled its selection) */
    _cr_gtk_test_list_select(f.list, 1);
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    _cr_gtk_test_type_text(c1, "c");
    _cr_gtk_test_list_select(f.list, 0);
    pump_events(5);
    ASSERT_TRUE(!_cr_gtk_test_editable(c1));
    ASSERT_EQ(f.ds.sets, 4);
    ASSERT_STR_EQ([f.ds.rows[1] UTF8String], "two!c");
    [f.window orderOut:nil];
}

#if CR_GTK == 3
/* The click on a cell, with real events: the first click selects the row (the cell is inert, the pointer goes through
   it to the list), a second click without moving on the text of the selected row edits it; a click anywhere else ends
   the edit and keeps the text; Return on the selected row edits its cell; Escape cancels */
static void test_table_cell_click_edits_the_selected_row(void) {
    [NSApplication sharedApplication];
    CellEditFixture f = cell_edit_fixture();
    GtkWidget *win = WIN_WIDGET(f.window);
    GtkWidget *c1 = cell_edit_field(f, 1), *c2 = cell_edit_field(f, 2);
    double bx, by1, by2, bw, bh;
    ASSERT_TRUE(_cr_gtk_test_bounds(_cr_gtk_test_list_row(f.list, 1), f.list, &bx, &by1, &bw, &bh));
    ASSERT_TRUE(_cr_gtk_test_bounds(_cr_gtk_test_list_row(f.list, 2), f.list, &bx, &by2, &bw, &bh));
    double y1 = by1 + bh / 2.0, y2 = by2 + bh / 2.0;

    /* the first click selects, and the list got it (the entry did not take it) */
    _cr_gtk_test_press(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 0);
    pump_events(10);
    ASSERT_TRUE(gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(_cr_gtk_test_list_row(f.list, 1))));
    ASSERT_TRUE(!_cr_gtk_test_editable(c1));

    /* a click with Shift or Control is a selection click */
    _cr_gtk_test_advance_time(1000);
    _cr_gtk_test_press(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 1, GDK_CONTROL_MASK);
    _cr_gtk_test_release(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, GDK_CONTROL_MASK);
    pump_events(10);
    ASSERT_TRUE(!_cr_gtk_test_editable(c1));
    _cr_gtk_test_list_select(f.list, 1);

    /* a press which turns into a drag does not edit */
    _cr_gtk_test_advance_time(1000);
    _cr_gtk_test_press(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(f.list, 60.0, y1 + 1.0, GDK_BUTTON_PRIMARY, 0);
    pump_events(10);
    ASSERT_TRUE(!_cr_gtk_test_editable(c1));

    /* the second click edits, with the whole text selected and the focus in the cell */
    _cr_gtk_test_advance_time(1000);
    _cr_gtk_test_press(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 0);
    pump_events(10);
    ASSERT_TRUE(_cr_gtk_test_editable(c1));
    ASSERT_TRUE(_cr_gtk_test_entry_takes_pointer(c1));
    ASSERT_TRUE(_cr_gtk_focus_within(c1));
    ASSERT_TRUE(f.window.firstResponder != f.window);

    /* a click into the text being edited stays in the editor (the caret goes there) */
    _cr_gtk_test_advance_time(1000);
    _cr_gtk_test_press(c1, 10.0, 5.0, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(c1, 10.0, 5.0, GDK_BUTTON_PRIMARY, 0);
    pump_events(5);
    ASSERT_TRUE(_cr_gtk_test_editable(c1));

    /* typing and a click on another row end the edit and keep the text */
    _cr_gtk_test_type_text(c1, "!");
    _cr_gtk_test_advance_time(1000);
    _cr_gtk_test_press(f.list, 20.0, y2, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(f.list, 20.0, y2, GDK_BUTTON_PRIMARY, 0);
    pump_events(10);
    ASSERT_TRUE(!_cr_gtk_test_editable(c1));
    ASSERT_EQ(f.ds.sets, 1);
    ASSERT_STR_EQ([f.ds.rows[1] UTF8String], "two!");
    ASSERT_TRUE(gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(_cr_gtk_test_list_row(f.list, 2))));
    ASSERT_TRUE(!_cr_gtk_test_editable(c2));

    /* Return on the list with a selected row edits its cell; typing and Escape put the old text back */
    gtk_widget_grab_focus(f.list);
    pump_events(5);
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_Return, 36, 0));
    ASSERT_TRUE(_cr_gtk_test_editable(c2));
    _cr_gtk_test_type_text(c2, "?");
    _cr_gtk_test_window_key(win, GDK_KEY_Escape, 9, 0);
    ASSERT_TRUE(!_cr_gtk_test_editable(c2));
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(c2), "three");
    ASSERT_EQ(f.ds.sets, 1);

    /* a click on another cell (not the cell being edited) ends an edit */
    [f.table editColumn:0 row:2 withEvent:nil select:YES];
    _cr_gtk_test_type_text(c2, "x");
    _cr_gtk_test_advance_time(1000);
    _cr_gtk_test_press(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(f.list, 20.0, y1, GDK_BUTTON_PRIMARY, 0);
    pump_events(10);
    ASSERT_TRUE(!_cr_gtk_test_editable(c2));
    ASSERT_EQ(f.ds.sets, 2);
    ASSERT_STR_EQ([f.ds.rows[2] UTF8String], "threex");
    [f.window orderOut:nil];
}
#endif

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
    _cr_gtk_test_press([withMenu _gtkWidget], 10.0, 10.0, GDK_BUTTON_SECONDARY, 1, 0);
    _cr_gtk_test_release([withMenu _gtkWidget], 10.0, 10.0, GDK_BUTTON_SECONDARY, 0);
    ASSERT_EQ(withMenu.menuRequests, 1);
    ASSERT_EQ(container.rightClicks, 1);

    /* one without a menu hands the click on to its superview too */
    _cr_gtk_test_press([plain _gtkWidget], 10.0, 10.0, GDK_BUTTON_SECONDARY, 1, 0);
    _cr_gtk_test_release([plain _gtkWidget], 10.0, 10.0, GDK_BUTTON_SECONDARY, 0);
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
    GtkWidget *widget = _cr_gtk_test_find([view _gtkWidget], _CR_TEST_POPOVER);
    ASSERT_TRUE(widget != NULL);
    int width = _cr_gtk_width([view _gtkWidget]);
    int height = _cr_gtk_height([view _gtkWidget]);
    ASSERT_TRUE(width > 1 && height > 1);
    GdkRectangle rect;
    ASSERT_TRUE(_cr_gtk_test_popover_pointing_to(widget, &rect));
    ASSERT_EQ(rect.x, 0);
    ASSERT_EQ(rect.y, 0);
    ASSERT_EQ(rect.width, width);
    ASSERT_EQ(rect.height, height);
    ASSERT_TRUE(_cr_gtk_test_popover_opens_above(widget));

    /* any other rect is used as given, converted from the unflipped view */
    [popover showRelativeToRect:NSMakeRect(10, 20, 5, 6) ofView:view preferredEdge:NSRectEdgeMaxY];
    ASSERT_TRUE(_cr_gtk_test_popover_pointing_to(widget, &rect));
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
    GdkRectangle geometry;
    ASSERT_TRUE(_cr_gtk_monitor_geometry(0, &geometry, NULL));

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

    GtkWidget *widget = _cr_gtk_test_find([view _gtkWidget], _CR_TEST_POPOVER);
    ASSERT_TRUE(widget != NULL);
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(_cr_gtk_test_mapped(widget));
    GdkRectangle rect;
    ASSERT_TRUE(_cr_gtk_test_popover_pointing_to(widget, &rect));
    ASSERT_EQ(rect.width, 1);
    ASSERT_EQ(rect.height, 1);
    ASSERT_EQ(rect.x, _cr_gtk_width([view _gtkWidget]) / 2);
#if CR_GTK == 3
    /* GTK 3 does not close the popover, it puts it beside the window when no side of the rect has room (the first
       attempt); it is tried at the centre as on GTK 4, and then the content is inside the window */
    double cx, cy, cw, ch;
    GtkWidget *top = _cr_gtk_toplevel([view _gtkWidget]);
    ASSERT_TRUE(_cr_gtk_test_bounds([controller.view _gtkWidget], top, &cx, &cy, &cw, &ch));
    ASSERT_TRUE(cx >= 0 && cy >= 0);
    ASSERT_TRUE(cx + cw <= _cr_gtk_width(top) && cy + ch <= _cr_gtk_height(top));
#endif

    /* closing it by the app is not mistaken for GTK giving up, and showing it again starts over with the whole rect */
    [popover close];
    pump_events(100);
    ASSERT_TRUE(!popover.shown);
    ASSERT_TRUE(!_cr_gtk_test_mapped(widget));
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(100);
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(_cr_gtk_test_mapped(widget));

    [popover close];
    pump_events(20);
    [window orderOut:nil];
}

static BOOL pointer_grabbed(void) {
    return _cr_gtk_test_pointer_grabbed();
}

#if CR_GTK == 3
/* A primary click at the bottom left corner of the view (window 300 x 200), away from any popover of the tests */
static void click_bottom_left_of(NSView *view) {
    GtkWidget *w = [view _gtkWidget];
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(w, 10, 190, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(w, 10, 190, GDK_BUTTON_PRIMARY, 0);
    pump_events(30);
}
#endif

static void test_popover_keeps_grab_after_dropdown(void) {
    /* the list of a GtkDropDown is a popover inside it; on GTK 3 the list is a GtkMenu, which holds a grab of its own
       while it is open and must give the popover's grab back when it closes */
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
    popover.behavior = NSPopoverBehaviorTransient;
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
#if CR_GTK == 4
    ASSERT_TRUE(pointer_grabbed());
#endif

    GtkWidget *dropdown = [popup _gtkWidget];
    _cr_gtk_test_popup_open(dropdown);
    pump_events(30);
    ASSERT_TRUE(_cr_gtk_test_popup_showing(dropdown));
    _cr_gtk_test_popup_close(dropdown);
    pump_events(30);
    ASSERT_TRUE(!_cr_gtk_test_popup_showing(dropdown));

    /* without the grab, clicks outside no longer close the popover. GTK 3: the modal popover is a widget grab, not a
       grab of the seat's pointer, so the same is seen by a click outside: it must still close the popover once the
       menu is gone (the menu must also have released its own pointer grab) */
#if CR_GTK == 4
    ASSERT_TRUE(pointer_grabbed());
#else
    ASSERT_TRUE(!pointer_grabbed());
#endif
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(_cr_gtk_test_mapped(dropdown));
#if CR_GTK == 3
    click_bottom_left_of(view);
    ASSERT_TRUE(!popover.shown);
    ASSERT_TRUE(!_cr_gtk_test_mapped(dropdown));
    [popover showRelativeToRect:NSZeroRect ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    ASSERT_TRUE(popover.shown);
#endif

    [popover close];
    pump_events(30);
    ASSERT_TRUE(!popover.shown);
    ASSERT_TRUE(!pointer_grabbed());
}

@interface TestPopupTarget : NSObject
@property (nonatomic, assign) int actions;
@property (nonatomic, weak) id lastSender;
@end

@implementation TestPopupTarget
- (void)popupAction:(id)sender {
    self.actions++;
    self.lastSender = sender;
}
@end

static void test_popup_button_selection_and_actions(void) {
    [NSApplication sharedApplication];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 150, 30)];
    TestPopupTarget *target = [TestPopupTarget new];
    popup.target = target;
    popup.action = @selector(popupAction:);
    GtkWidget *widget = [popup _gtkWidget];

    /* no items: nothing selected */
    ASSERT_EQ(popup.numberOfItems, 0);
    ASSERT_EQ(popup.indexOfSelectedItem, -1);
    ASSERT_TRUE(popup.titleOfSelectedItem == nil);
    ASSERT_TRUE(popup.selectedItem == nil);

    /* the first item is selected by itself; changes made by the program send no action */
    [popup addItemWithTitle:@"None"];
    [popup addItemsWithTitles:@[ @"Folders", @"Tracks", @"Folders and tracks" ]];
    ASSERT_EQ(popup.numberOfItems, 4);
    ASSERT_EQ(popup.indexOfSelectedItem, 0);
    ASSERT_STR_EQ([popup.titleOfSelectedItem UTF8String], "None");
    ASSERT_STR_EQ([popup.selectedItem.title UTF8String], "None");
    ASSERT_STR_EQ([[popup itemAtIndex:3].title UTF8String], "Folders and tracks");
    ASSERT_TRUE([popup itemAtIndex:4] == nil);
    ASSERT_EQ((NSInteger)popup.itemArray.count, 4);
    [popup selectItemAtIndex:2];
    ASSERT_EQ(popup.indexOfSelectedItem, 2);
    [popup selectItemWithTitle:@"Folders"];
    ASSERT_EQ(popup.indexOfSelectedItem, 1);
    [popup selectItemAtIndex:9]; /* out of range: unchanged */
    ASSERT_EQ(popup.indexOfSelectedItem, 1);
    ASSERT_EQ(target.actions, 0);

    /* a choice made by the user sends the action once, with the popup button as the sender */
    _cr_gtk_test_popup_choose(widget, 3);
    pump_events(5);
    ASSERT_EQ(popup.indexOfSelectedItem, 3);
    ASSERT_STR_EQ([popup.titleOfSelectedItem UTF8String], "Folders and tracks");
    ASSERT_EQ(target.actions, 1);
    ASSERT_TRUE(target.lastSender == popup);

    /* the same choice again changes nothing, no second action */
    _cr_gtk_test_popup_choose(widget, 3);
    pump_events(5);
    ASSERT_EQ(target.actions, 1);

    /* removing all items and adding again: nothing selected, then the first item, no action */
    [popup removeAllItems];
    ASSERT_EQ(popup.numberOfItems, 0);
    ASSERT_EQ(popup.indexOfSelectedItem, -1);
    [popup addItemWithTitle:@"ALSA"];
    [popup addItemWithTitle:@"PulseAudio"];
    ASSERT_EQ(popup.indexOfSelectedItem, 0);
    ASSERT_EQ(target.actions, 1);
}

static void test_popup_button_list_opens_and_closes(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
    window.contentView = content;
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(10, 10, 150, 28)];
    [popup addItemsWithTitles:@[ @"one", @"two", @"three" ]];
    [content addSubview:popup];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:content];
    pump_events(20);

    GtkWidget *widget = [popup _gtkWidget];
    NSResponder *before = window.firstResponder;
    ASSERT_TRUE(!_cr_gtk_test_popup_showing(widget));
    _cr_gtk_test_popup_open(widget);
    pump_events(20);
    ASSERT_TRUE(_cr_gtk_test_popup_showing(widget));
    /* the list does not take the first responder away from the window's view */
    ASSERT_TRUE(window.firstResponder == before);
    _cr_gtk_test_popup_close(widget);
    pump_events(20);
    ASSERT_TRUE(!_cr_gtk_test_popup_showing(widget));
    ASSERT_TRUE(window.firstResponder == before);
    ASSERT_EQ(popup.indexOfSelectedItem, 0);
    [window orderOut:nil];
}

static void test_popup_button_baseline_and_width(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 480.0, 140.0)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 140)];
    window.contentView = content;
    NSTextField *label = [NSTextField labelWithString:@"Show album art in media library:"];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    [popup addItemsWithTitles:@[ @"None", @"Folders", @"Tracks", @"Folders and tracks" ]];
    [popup selectItemAtIndex:1];
    [content addSubview:label];
    [content addSubview:popup];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [label.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [popup.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:8],
        [popup.firstBaselineAnchor constraintEqualToAnchor:label.firstBaselineAnchor],
    ]];
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    GtkWidget *widget = [popup _gtkWidget];
    int natH = 0, natBase = -1;
    _cr_gtk_measure_baseline(widget, GTK_ORIENTATION_VERTICAL, -1, NULL, &natH, NULL, &natBase);
    ASSERT_TRUE(natH > 0);
    /* the popup button has a baseline of its own to give to the solver, inside its height */
    int base = _cr_popup_list_baseline(widget, natH);
    ASSERT_TRUE(base > 0 && base < natH);
    /* and the label and the text of the popup button are on one line, within a pixel */
    ASSERT_DOUBLE_EQ(_cr_gtk_test_first_baseline_y([label _gtkWidget]), _cr_gtk_test_first_baseline_y(widget), 1.0);

    /* the size follows the longest item (GTK 3's combo box) */
    NSPopUpButton *shortPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect];
    [shortPopup addItemsWithTitles:@[ @"A", @"B" ]];
    NSPopUpButton *longPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect];
    [longPopup addItemsWithTitles:@[ @"A", @"A very long item title of the popup list" ]];
    [longPopup selectItemAtIndex:1];
    int shortW = _cr_gtk_test_natural_width([shortPopup _gtkWidget]);
    ASSERT_TRUE(shortW > 0);
#if CR_GTK == 3
    /* (GTK 4: the drop down's width does not depend on its items before it is shown) */
    int longW = _cr_gtk_test_natural_width([longPopup _gtkWidget]);
    ASSERT_TRUE(longW > shortW + 100);
    ASSERT_TRUE([longPopup fittingSize].width >= longW - 1); /* what the solver uses as the intrinsic width */
    ASSERT_TRUE([longPopup fittingSize].width > [shortPopup fittingSize].width + 100);
#endif
    ASSERT_TRUE(_cr_gtk_test_natural_width(widget) >= _cr_gtk_test_text_width(widget)); /* "Wxyz Wxyz" fits */
    [window orderOut:nil];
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
    GtkWidget *popover = _cr_gtk_test_find((GtkWidget *)user_data, _CR_TEST_CONTEXT_MENU);
    if (!popover || !_cr_gtk_test_mapped(popover)) return G_SOURCE_CONTINUE;
    _cr_gtk_test_menu_activate(popover, "cr.item0");
    _cr_gtk_test_popover_popdown(popover);
    return G_SOURCE_REMOVE;
}

static void choose_from_context_menu(SEL action, NSView *view) {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Item" action:action keyEquivalent:@""];
    g_timeout_add(20, choose_first_context_item, [view _gtkWidget]);
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:view];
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
    GtkWidget *window;
    BOOL focusWasInMenu;  /* GTK 4: the GTK focus is inside the menu; GTK 3: it is where it was (the menu holds a grab) */
    GtkWidget *focusBefore;
} MenuFocusProbe;

/* Stands for the user pressing Escape in the open context menu */
static gboolean close_context_menu_unchosen(gpointer user_data) {
    MenuFocusProbe *probe = user_data;
    GtkWidget *popover = _cr_gtk_test_find(probe->view, _CR_TEST_CONTEXT_MENU);
    if (!popover || !_cr_gtk_test_mapped(popover)) return G_SOURCE_CONTINUE;
    GtkWidget *focus = _cr_gtk_focus(probe->window);
#if CR_GTK == 3
    /* a GtkMenu holds the grab and does not take the keyboard focus: the focus is still in the window's own widgets */
    probe->focusWasInMenu = focus && !_cr_gtk_test_is_ancestor(focus, popover) && focus == probe->focusBefore;
#else
    probe->focusWasInMenu = focus && _cr_gtk_test_is_ancestor(focus, popover);
#endif
    _cr_gtk_test_popover_popdown(popover);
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
        MenuFocusProbe probe = { [menuView _gtkWidget], WIN_WIDGET(window), NO, _cr_gtk_focus(WIN_WIDGET(window)) };
        g_timeout_add(20, close_context_menu_unchosen, &probe);
        [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:menuView];
        pump_events(20);

        ASSERT_TRUE(probe.focusWasInMenu);
        ASSERT_TRUE(window.firstResponder == list);
        ASSERT_TRUE(_cr_gtk_focus(probe.window) == [list _gtkWidget]);
    }
    [window orderOut:nil];
}

static BOOL g_outer_submenu_is_right, g_nested_submenu_is_right;

static gboolean inspect_submenus(gpointer user_data) {
    GtkWidget *popover = _cr_gtk_test_find((GtkWidget *)user_data, _CR_TEST_CONTEXT_MENU);
    if (!popover || !_cr_gtk_test_mapped(popover)) return G_SOURCE_CONTINUE;
    GtkWidget *main_page = _cr_gtk_test_menu_main_page(popover);
    if (main_page) {
        /* the entries of the menu: finds the one with this label below a page */
        GtkWidget *outer = _cr_gtk_test_menu_submenu_page(popover, _cr_gtk_test_menu_entry(main_page, "Replace"));
        g_outer_submenu_is_right = outer && _cr_gtk_test_menu_entry(outer, "Own") && !_cr_gtk_test_menu_entry(outer, "Parents");

        GtkWidget *parent = _cr_gtk_test_menu_submenu_page(popover, _cr_gtk_test_menu_entry(main_page, "Parent"));
        GtkWidget *nested = parent ? _cr_gtk_test_menu_submenu_page(popover, _cr_gtk_test_menu_entry(parent, "Replace")) : NULL;
        g_nested_submenu_is_right = nested && _cr_gtk_test_menu_entry(nested, "Parents") && !_cr_gtk_test_menu_entry(nested, "Own");
    }
    _cr_gtk_test_popover_popdown(popover);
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
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:view];
    pump_events(10);

    ASSERT_TRUE(g_outer_submenu_is_right);
    ASSERT_TRUE(g_nested_submenu_is_right);
    [window orderOut:nil];
}

/* A target that disables the item "Off" and counts what it is asked to do */
@interface TestMenuStateTarget : NSObject
@property (nonatomic, assign) int onActions;
@property (nonatomic, assign) int offActions;
@property (nonatomic, assign) int updates;
@end

@implementation TestMenuStateTarget
- (void)onAction:(id)sender { (void)sender; _onActions++; }
- (void)offAction:(id)sender { (void)sender; _offActions++; }
- (void)menuNeedsUpdate:(NSMenu *)menu { (void)menu; _updates++; }
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    return menuItem.action != @selector(offAction:);
}
@end

typedef struct {
    GtkWidget *view;
    BOOL offSensitive, onSensitive, hasSeparator, checkMarked, accelShown, grabbedWhileOpen;
} MenuStateProbe;

static gboolean choose_in_state_menu(gpointer user_data) {
    MenuStateProbe *probe = user_data;
    GtkWidget *menu = _cr_gtk_test_find(probe->view, _CR_TEST_CONTEXT_MENU);
    if (!menu || !_cr_gtk_test_mapped(menu)) return G_SOURCE_CONTINUE;
    probe->grabbedWhileOpen = pointer_grabbed();
#if CR_GTK == 3
    GtkWidget *off = _cr_gtk_test_menu_entry(menu, "Off");
    GtkWidget *on = _cr_gtk_test_menu_entry(menu, "On");
    probe->offSensitive = off && gtk_widget_get_sensitive(off);
    probe->onSensitive = on && gtk_widget_get_sensitive(on);
    GList *items = gtk_container_get_children(GTK_CONTAINER(menu));
    for (GList *l = items; l; l = l->next) {
        if (GTK_IS_SEPARATOR_MENU_ITEM(l->data)) probe->hasSeparator = YES;
    }
    g_list_free(items);
    probe->checkMarked = on && GTK_IS_CHECK_MENU_ITEM(on) && gtk_check_menu_item_get_active(GTK_CHECK_MENU_ITEM(on));
    GtkWidget *label = on ? gtk_bin_get_child(GTK_BIN(on)) : NULL;
    guint key = 0;
    GdkModifierType mods = 0;
    if (label && GTK_IS_ACCEL_LABEL(label)) gtk_accel_label_get_accel(GTK_ACCEL_LABEL(label), &key, &mods);
    probe->accelShown = key == GDK_KEY_k && mods == GDK_CONTROL_MASK;
#endif
    _cr_gtk_test_menu_activate(menu, "cr.item1");
    _cr_gtk_test_popover_popdown(menu);
    return G_SOURCE_REMOVE;
}

/* Validation, enabled and checked state, key equivalent label and separator of a context menu; the call returns
 * only after the chosen item's action was sent, and the grab of the menu is gone then */
static void test_context_menu_state_validation_and_return_after_action(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    TestMenuStateTarget *target = [TestMenuStateTarget new];
    NSMenu *menu = [NSMenu new];
    menu.delegate = (id)target;
    NSMenuItem *off = [menu addItemWithTitle:@"Off" action:@selector(offAction:) keyEquivalent:@""];
    off.target = target;
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *on = [menu addItemWithTitle:@"On" action:@selector(onAction:) keyEquivalent:@"k"];
    on.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    on.target = target;
    on.state = NSControlStateValueOn;
    /* the separator is not an action: the second item is "cr.item1" */

    MenuStateProbe probe = { [view _gtkWidget], NO, NO, NO, NO, NO, NO };
    g_timeout_add(20, choose_in_state_menu, &probe);
    [NSMenu popUpContextMenu:menu withEvent:(NSEvent * _Nonnull)nil forView:view];
    /* no pump_events here: the action ran before the call returned */
    ASSERT_EQ(target.onActions, 1);
    ASSERT_EQ(target.offActions, 0);
    ASSERT_TRUE(target.updates > 0);
#if CR_GTK == 3
    ASSERT_TRUE(probe.grabbedWhileOpen);
    ASSERT_TRUE(!pointer_grabbed());
    ASSERT_TRUE(_cr_gtk_test_find([view _gtkWidget], _CR_TEST_CONTEXT_MENU) == NULL);
    ASSERT_TRUE(!probe.offSensitive);
    ASSERT_TRUE(probe.onSensitive);
    ASSERT_TRUE(probe.hasSeparator);
    ASSERT_TRUE(probe.checkMarked);
    ASSERT_TRUE(probe.accelShown);
#endif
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

/* Whether a key press, sent to the window of the view while the view has the keyboard focus, is used up before GTK's
   own handling of the key (a consumed keyDown:) */
static BOOL view_key_press_stops_gtk(NSView *view, unsigned keyval, unsigned keycode) {
    [view.window makeFirstResponder:view]; /* a key which GTK handled (Tab) may have moved the focus */
    return _cr_gtk_test_window_key([view.window _gtkWindowWidget], keyval, keycode, 0) ? YES : NO;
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

/* --- The first responder and the GTK focus (plan item 6.4) --- */

static NSMutableArray<NSString *> *g_focus_log;

static NSString *focus_log_take(void) {
    NSString *s = [g_focus_log componentsJoinedByString:@","];
    [g_focus_log removeAllObjects];
    return s;
}

/* views and controls which write what they are told into g_focus_log */
@interface TestLogView : TestKeyView
@property (nonatomic, copy) NSString *logName;
@end
@implementation TestLogView
- (BOOL)becomeFirstResponder { [g_focus_log addObject:[@"become " stringByAppendingString:_logName]]; return YES; }
- (BOOL)resignFirstResponder { [g_focus_log addObject:[@"resign " stringByAppendingString:_logName]]; return YES; }
@end

@interface TestLogField : NSTextField
@property (nonatomic, copy) NSString *logName;
@end
@implementation TestLogField
- (BOOL)becomeFirstResponder { [g_focus_log addObject:[@"become " stringByAppendingString:_logName]]; return [super becomeFirstResponder]; }
- (BOOL)resignFirstResponder { [g_focus_log addObject:[@"resign " stringByAppendingString:_logName]]; return [super resignFirstResponder]; }
@end

@interface TestLogButton : NSButton
@property (nonatomic, copy) NSString *logName;
@end
@implementation TestLogButton
/* a button which opts in to the keyboard focus (a plain NSButton is neither clicked into focus nor a Tab stop: see the
   suite clickfocus) */
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { [g_focus_log addObject:[@"become " stringByAppendingString:_logName]]; return [super becomeFirstResponder]; }
- (BOOL)resignFirstResponder { [g_focus_log addObject:[@"resign " stringByAppendingString:_logName]]; return [super resignFirstResponder]; }
@end

typedef struct {
    NSWindow *window;
    TestLogField *field;
    TestLogButton *button;
    TestLogButton *button2;
    TestLogView *view;
} FocusFixture;

/* A window with a custom view, a text field and two buttons side by side (the order Tab walks them in) */
static FocusFixture focus_fixture(void) {
    g_focus_log = [NSMutableArray array];
    FocusFixture f;
    f.window = sheet_test_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    f.view = [[TestLogView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
    f.view.logName = @"view";
    f.field = [[TestLogField alloc] initWithFrame:NSMakeRect(10, 150, 120, 24)];
    f.field.logName = @"field";
    f.button = [[TestLogButton alloc] initWithFrame:NSMakeRect(140, 150, 70, 24)];
    f.button.title = @"One";
    f.button.logName = @"button";
    f.button2 = [[TestLogButton alloc] initWithFrame:NSMakeRect(220, 150, 70, 24)];
    f.button2.title = @"Two";
    f.button2.logName = @"button2";
    [content addSubview:f.view];
    [content addSubview:f.field];
    [content addSubview:f.button];
    [content addSubview:f.button2];
    f.window.contentView = content;
    [f.window makeKeyAndOrderFront:nil];
    pump_events(30);
    return f;
}

/* Keyboard focus moving between the native controls and a custom view (Tab, a click, the program) changes the first
 * responder, which hears of it (resign of the old one, then become of the new one, once each); -makeFirstResponder:
 * moves the GTK focus; the keys go to the first responder */
static void test_first_responder_follows_the_gtk_focus(void) {
    [NSApplication sharedApplication];
    FocusFixture f = focus_fixture();
    GtkWidget *win = WIN_WIDGET(f.window);

    gtk_widget_grab_focus([f.view _gtkWidget]);
    ASSERT_TRUE(f.window.firstResponder == f.view);
    focus_log_take();

    /* GTK moves the focus: the first responder is the control which owns the focused widget */
    gtk_widget_grab_focus([f.field _gtkWidget]);
    ASSERT_TRUE(f.window.firstResponder == f.field);
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign view,become field");
    gtk_widget_grab_focus([f.button _gtkWidget]);
    ASSERT_TRUE(f.window.firstResponder == f.button);
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign field,become button");
    gtk_widget_grab_focus([f.view _gtkWidget]);
    ASSERT_TRUE(f.window.firstResponder == f.view);
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign button,become view");

    /* keys go to the first responder */
    ASSERT_EQ(f.view.keyDownCount, 0);
    _cr_gtk_test_window_key(win, GDK_KEY_a, 38, 0);
    ASSERT_EQ(f.view.keyDownCount, 1);

    /* the program moves the first responder: the GTK focus follows, and nobody hears of it twice */
    focus_log_take();
    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    ASSERT_TRUE(f.window.firstResponder == f.field);
    ASSERT_TRUE(_cr_gtk_focus_within([f.field _gtkWidget]));
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign view,become field");
    pump_events(10);
    ASSERT_STR_EQ([focus_log_take() UTF8String], "");
    ASSERT_TRUE([f.window makeFirstResponder:f.button]);
    ASSERT_TRUE(_cr_gtk_focus_within([f.button _gtkWidget]));
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign field,become button");
    ASSERT_TRUE([f.window makeFirstResponder:f.view]);
    ASSERT_TRUE(_cr_gtk_focus_within([f.view _gtkWidget]));
    ASSERT_EQ(f.view.keyDownCount, 1);
    _cr_gtk_test_window_key(win, GDK_KEY_b, 56, 0);
    ASSERT_EQ(f.view.keyDownCount, 2);
    focus_log_take();

    /* no first responder: the window itself, and no focused widget */
    ASSERT_TRUE([f.window makeFirstResponder:nil]);
    ASSERT_TRUE(f.window.firstResponder == f.window);
    ASSERT_TRUE(_cr_gtk_focus(win) == NULL);
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign view");
    [f.window orderOut:nil];
}

/* A field which loses the focus ends editing (controlTextDidEndEditing:), as does Return, once; the window losing the
 * keyboard focus is such a loss (GTK 3 only: GTK 4 cannot be sent the event) */
static void test_text_field_focus_ends_editing(void) {
    [NSApplication sharedApplication];
    FocusFixture f = focus_fixture();
    GtkWidget *win = WIN_WIDGET(f.window);
    TestTextDelegate *d = [TestTextDelegate new];
    f.field.delegate = d;
    BOOL canSendFocus = _cr_gtk_test_window_focus_change(win, TRUE); /* the container has no window manager */
    pump_events(10);

    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    _cr_gtk_test_type_text([f.field _gtkWidget], "x");
    ASSERT_EQ(d.begins, 1);
    ASSERT_EQ(d.ends, 0);
    /* Tab to the next control */
    ASSERT_TRUE([f.window makeFirstResponder:f.button]);
    ASSERT_EQ(d.ends, 1);

    /* the program sets the text: no editing was begun */
    ASSERT_TRUE([f.window makeFirstResponder:f.view]);
    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    ASSERT_TRUE([f.window makeFirstResponder:f.view]);
    ASSERT_EQ(d.ends, 1);

    /* Return ends it, and leaving the field afterwards does not end it again */
    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    _cr_gtk_test_type_text([f.field _gtkWidget], "y");
    ASSERT_EQ(d.begins, 2);
    _cr_gtk_test_activate([f.field _gtkWidget]);
    ASSERT_EQ(d.ends, 2);
    ASSERT_TRUE([f.window makeFirstResponder:f.view]);
    ASSERT_EQ(d.ends, 2);

    /* the first responder is still the field after the window lost the focus, and the edit ended */
    if (canSendFocus) {
        ASSERT_TRUE([f.window makeFirstResponder:f.field]);
        _cr_gtk_test_type_text([f.field _gtkWidget], "z");
        ASSERT_EQ(d.begins, 3);
        _cr_gtk_test_window_focus_change(win, FALSE);
        ASSERT_EQ(d.ends, 3);
        ASSERT_TRUE(f.window.firstResponder == f.field);
        _cr_gtk_test_window_focus_change(win, TRUE);
        ASSERT_TRUE(f.window.firstResponder == f.field);
        ASSERT_EQ(d.ends, 3);
    }
    [f.window orderOut:nil];
}

/* Tab and Shift+Tab walk the controls in order and the first responder goes with them; Space presses the focused
 * button and Return too */
static void test_tab_walks_the_controls(void) {
    [NSApplication sharedApplication];
    FocusFixture f = focus_fixture();
    GtkWidget *win = WIN_WIDGET(f.window);
    TestTextDelegate *target = [TestTextDelegate new];
    f.button.target = target;
    f.button.action = @selector(act:);
    f.button2.target = target;
    f.button2.action = @selector(act:);

    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    focus_log_take();
    [f.window selectNextKeyView:nil];
    ASSERT_TRUE(f.window.firstResponder == f.button);
    [f.window selectNextKeyView:nil];
    ASSERT_TRUE(f.window.firstResponder == f.button2);
    ASSERT_STR_EQ([focus_log_take() UTF8String], "resign field,become button,resign button,become button2");
    [f.window selectPreviousKeyView:nil];
    ASSERT_TRUE(f.window.firstResponder == f.button);
    ASSERT_TRUE(_cr_gtk_focus_within([f.button _gtkWidget]));
    focus_log_take();

#if CR_GTK == 3
    /* the keys themselves: GTK 3 gets them from the window (GTK 4's focus navigation is its own shortcut) */
    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_Tab, 23, 0));
    ASSERT_TRUE(f.window.firstResponder == f.button);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_Tab, 23, 0));
    ASSERT_TRUE(f.window.firstResponder == f.button2);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_ISO_Left_Tab, 23, GDK_SHIFT_MASK));
    ASSERT_TRUE(f.window.firstResponder == f.button);

    /* Space and Return on the focused button press it (GTK 4's button has its own key controller, which the test
       helper does not reach) */
    ASSERT_TRUE([f.window makeFirstResponder:f.button]);
    _cr_gtk_test_window_key(win, GDK_KEY_space, 65, 0);
    pump_events_until(^BOOL { return target.actions > 0; });
    ASSERT_EQ(target.actions, 1);
    pump_events(100);
    _cr_gtk_test_window_key(win, GDK_KEY_Return, 36, 0);
    pump_events_until(^BOOL { return target.actions > 1; });
    ASSERT_EQ(target.actions, 2);
    ASSERT_TRUE(f.window.firstResponder == f.button);
#else
    (void)win;
#endif
    [f.window orderOut:nil];
}

/* A sheet over the window leaves the first responder and the focus of the window where they were (a menu: see
 * test_context_menu_keeps_first_responder) */
static void test_first_responder_kept_across_a_sheet(void) {
    [NSApplication sharedApplication];
    FocusFixture f = focus_fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.field]);
    focus_log_take();

    NSWindow *sheet = sheet_test_window();
    NSView *sheetContent = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    TestLogView *sheetView = [[TestLogView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    sheetView.logName = @"sheet";
    [sheetContent addSubview:sheetView];
    sheet.contentView = sheetContent;
    __block BOOL ended = NO;
    [f.window beginSheet:sheet completionHandler:^(NSModalResponse r) { (void)r; ended = YES; }];
    pump_events(30);
    ASSERT_TRUE([sheet makeFirstResponder:sheetView]);
    ASSERT_TRUE(sheet.firstResponder == sheetView);
    /* the window under the sheet keeps its responder */
    ASSERT_TRUE(f.window.firstResponder == f.field);
    [f.window endSheet:sheet];
    pump_events_until(^BOOL { return ended; });
    pump_events(30);
    ASSERT_TRUE(f.window.firstResponder == f.field);
    ASSERT_TRUE(_cr_gtk_focus_within([f.field _gtkWidget]));
    ASSERT_STR_EQ([focus_log_take() UTF8String], "become sheet");
    [f.window orderOut:nil];
}

/* The view which the program names as the initial first responder has the focus when the window is shown, unless the
 * program chose one itself before */
static void test_initial_first_responder(void) {
    [NSApplication sharedApplication];
    g_focus_log = [NSMutableArray array];
    for (int round = 0; round < 2; round++) {
        NSWindow *window = sheet_test_window();
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        TestLogView *a = [[TestLogView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        TestLogView *b = [[TestLogView alloc] initWithFrame:NSMakeRect(100, 0, 100, 100)];
        TestLogView *c = [[TestLogView alloc] initWithFrame:NSMakeRect(200, 0, 100, 100)];
        a.logName = @"a"; b.logName = @"b"; c.logName = @"c";
        [content addSubview:a];
        [content addSubview:b];
        [content addSubview:c];
        window.contentView = content;
        window.initialFirstResponder = b;
        if (round == 1) ASSERT_TRUE([window makeFirstResponder:c]);
        [window makeKeyAndOrderFront:nil];
        pump_events(30);
        ASSERT_TRUE(window.firstResponder == (round == 0 ? b : c));
        ASSERT_TRUE(_cr_gtk_focus_within([(round == 0 ? b : c) _gtkWidget]));
        [window orderOut:nil];
    }
}

/* A first responder chosen on a visible window survives a rebuild of the window's chrome (a toolbar set, a content view
 * replaced by the same one): the content widget is taken out of the window and put back, which drops GTK's focus */
static void test_first_responder_survives_chrome_rebuild(void) {
    [NSApplication sharedApplication];
    FocusFixture f = focus_fixture();
    ASSERT_TRUE([f.window makeFirstResponder:f.button2]);
    pump_events(30);
    ASSERT_TRUE(f.window.firstResponder == f.button2);
    ASSERT_TRUE(_cr_gtk_focus_within([f.button2 _gtkWidget]));
    focus_log_take();

    f.window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"rebuild"];
    pump_events(30);
    ASSERT_TRUE(f.window.firstResponder == f.button2);
    ASSERT_TRUE(_cr_gtk_focus_within([f.button2 _gtkWidget]));
    ASSERT_STR_EQ([focus_log_take() UTF8String], "");

    f.window.contentView = f.window.contentView;
    pump_events(30);
    ASSERT_TRUE(f.window.firstResponder == f.button2);
    ASSERT_TRUE(_cr_gtk_focus_within([f.button2 _gtkWidget]));
    ASSERT_STR_EQ([focus_log_take() UTF8String], "");
    [f.window orderOut:nil];
}

#if CR_GTK == 3
@interface TestKeyWindowDelegate : NSObject <NSWindowDelegate>
@property (nonatomic, assign) int becomes;
@property (nonatomic, assign) int resigns;
@property (nonatomic, assign) int notes;
@end
@implementation TestKeyWindowDelegate
- (void)windowDidBecomeKey:(NSNotification *)n { (void)n; _becomes++; }
- (void)windowDidResignKey:(NSNotification *)n { (void)n; _resigns++; }
- (void)noted:(NSNotification *)n { (void)n; _notes++; }
@end

/* The key window follows the window manager's focus (a synthetic focus change: no window manager in the container):
 * isKeyWindow, NSApp.keyWindow, the delegate's and the observers' notifications, once for each change */
static void test_key_window_follows_the_window_focus(void) {
    [NSApplication sharedApplication];
    FocusFixture f1 = focus_fixture();
    FocusFixture f2 = focus_fixture();
    NSWindow *w1 = f1.window, *w2 = f2.window;
    TestKeyWindowDelegate *d1 = [TestKeyWindowDelegate new], *d2 = [TestKeyWindowDelegate new];
    w1.delegate = d1;
    w2.delegate = d2;
    [[NSNotificationCenter defaultCenter] addObserver:d1 selector:@selector(noted:)
                                                 name:NSWindowDidBecomeKeyNotification object:w1];
    [[NSNotificationCenter defaultCenter] addObserver:d1 selector:@selector(noted:)
                                                 name:NSWindowDidResignKeyNotification object:w1];
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w1), FALSE);
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w2), FALSE);
    pump_events(10);
    ASSERT_TRUE(!w1.isKeyWindow && !w2.isKeyWindow);
    d1.becomes = d1.resigns = d1.notes = d2.becomes = d2.resigns = 0;

    _cr_gtk_test_window_focus_change(WIN_WIDGET(w1), TRUE);
    ASSERT_TRUE(w1.isKeyWindow && !w2.isKeyWindow);
    ASSERT_TRUE(NSApp.keyWindow == w1);
    ASSERT_EQ(d1.becomes, 1);
    ASSERT_EQ(d1.notes, 1);
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w1), TRUE); /* nothing changed */
    ASSERT_EQ(d1.becomes, 1);

    /* another window takes the focus: the first one resigns, each of them hears of it once, and the first responders stay */
    ASSERT_TRUE([w1 makeFirstResponder:f1.button]);
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w1), FALSE);
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w2), TRUE);
    ASSERT_TRUE(!w1.isKeyWindow && w2.isKeyWindow);
    ASSERT_TRUE(NSApp.keyWindow == w2);
    ASSERT_EQ(d1.resigns, 1);
    ASSERT_EQ(d1.notes, 2);
    ASSERT_EQ(d2.becomes, 1);
    ASSERT_EQ(d2.resigns, 0);
    ASSERT_TRUE(w1.firstResponder == f1.button);
    ASSERT_TRUE(w2.firstResponder != f1.button);

    /* the other way */
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w2), FALSE);
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w1), TRUE);
    ASSERT_TRUE(w1.isKeyWindow && !w2.isKeyWindow);
    ASSERT_EQ(d1.becomes, 2);
    ASSERT_EQ(d2.resigns, 1);
    ASSERT_TRUE(w1.firstResponder == f1.button);
    /* no window stays the key one (the Edit menu of a later test goes to the first key window it finds) */
    _cr_gtk_test_window_focus_change(WIN_WIDGET(w1), FALSE);
    [[NSNotificationCenter defaultCenter] removeObserver:d1];
    w1.delegate = nil;
    w2.delegate = nil;
    [w1 orderOut:nil];
    [w2 orderOut:nil];
}
#endif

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

    GtkWidget *list = _cr_gtk_test_find([tv _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *row = _cr_gtk_test_list_row(list, 3);
    double bx, by, bw, bh;
    ASSERT_TRUE(_cr_gtk_test_bounds(row, list, &bx, &by, &bw, &bh));
    double y = by + bh / 2.0;
    GObject *click = _cr_gtk_test_capture_click(list);
    ASSERT_TRUE(click != NULL);

    [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    _cr_gtk_test_emit_pressed(click, 20.0, y);
    pump_events(20); /* the main loop runs between the press and the release of a real click */
    ASSERT_EQ(tv.selectedRowIndexes.count, 1);
    ASSERT_EQ(tv.selectedRow, 0); /* nothing yet: the selection is GTK's to change on the release */

    /* GTK's own handler of the release adds rows (the table does not want them) */
    _cr_gtk_test_emit_released(click, 20.0, y);
    _cr_gtk_test_list_select(list, 1);
    pump_events(20);
    ASSERT_EQ(tv.selectedRowIndexes.count, 1);
    ASSERT_EQ(tv.selectedRow, 3);
    [window orderOut:nil];
}

@interface NSView (CRTestWindowPoint)
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y;
@end

/* A view which records the mouse events it gets. passDown: mouseDown: hands the press on to super (nobody takes it). */
@interface TestEventView : NSView
@property (nonatomic, assign) int downs, ups, drags, moves, enters, exits, scrolls, rightDowns, keyDowns;
@property (nonatomic, assign) NSInteger lastClickCount, lastButton;
@property (nonatomic, assign) NSPoint lastDown, lastUp, lastDrag, lastMove;
@property (nonatomic, assign) double lastDragDX, lastDragDY, lastScrollDX, lastScrollDY;
@property (nonatomic, assign) NSEventModifierFlags lastFlags;
@property (nonatomic, assign) BOOL passDown;
@end

@implementation TestEventView
- (void)mouseDown:(NSEvent *)event {
    _downs++;
    _lastClickCount = event.clickCount;
    _lastButton = event.buttonNumber;
    _lastDown = event.locationInWindow;
    _lastFlags = event.modifierFlags;
    if (_passDown) [super mouseDown:event];
}
- (void)mouseUp:(NSEvent *)event { _ups++; _lastUp = event.locationInWindow; [super mouseUp:event]; }
- (void)mouseDragged:(NSEvent *)event {
    _drags++;
    _lastDrag = event.locationInWindow;
    _lastDragDX = event.deltaX;
    _lastDragDY = event.deltaY;
}
- (void)mouseMoved:(NSEvent *)event { _moves++; _lastMove = event.locationInWindow; [super mouseMoved:event]; }
- (void)mouseEntered:(NSEvent *)event { (void)event; _enters++; }
- (void)mouseExited:(NSEvent *)event { (void)event; _exits++; }
- (void)rightMouseDown:(NSEvent *)event { (void)event; _rightDowns++; }
- (void)keyDown:(NSEvent *)event { _keyDowns++; [super keyDown:event]; }
- (void)scrollWheel:(NSEvent *)event {
    _scrolls++;
    _lastScrollDX = event.scrollingDeltaX;
    _lastScrollDY = event.scrollingDeltaY;
}
@end

static BOOL points_equal(NSPoint a, NSPoint b) {
    return fabs(a.x - b.x) < 1.01 && fabs(a.y - b.y) < 1.01;
}

/* Two views side by side in a container, in a shown window */
static NSWindow *event_test_window(TestEventView **root, TestEventView **left, TestEventView **right) {
    NSWindow *window = sheet_test_window();
    *root = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    *left = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    *right = [[TestEventView alloc] initWithFrame:NSMakeRect(150, 0, 150, 200)];
    [*root addSubview:*left];
    [*root addSubview:*right];
    window.contentView = *root;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    return window;
}

/* Mouse events go to the view under the pointer: coordinates (window space, Y up), click counts, a drag which leaves
   the view and the window (the release goes to the view which got the press), the secondary button, modifiers (GTK 3:
   real GDK events through the input router of the toplevel; GTK 4: the controllers of the view) */
static void test_view_mouse_events_reach_the_view_under_the_pointer(void) {
    [NSApplication sharedApplication];
    TestEventView *root, *left, *right;
    NSWindow *window = event_test_window(&root, &left, &right);
    GtkWidget *lw = [left _gtkWidget];
    ASSERT_TRUE(_cr_gtk_test_mapped(lw));

    /* a click on the left view: the left one gets it, with the point as the GTK 4 path gives it */
    NSPoint ref = [left _windowPointFromGtkX:50 y:40];
    _cr_gtk_test_press(lw, 50, 40, GDK_BUTTON_PRIMARY, 1, 0);
    ASSERT_EQ(left.downs, 1);
    ASSERT_EQ(right.downs, 0);
    ASSERT_EQ(left.lastClickCount, 1);
    ASSERT_TRUE(points_equal(left.lastDown, ref));
    ASSERT_TRUE(left.lastDown.y > 100); /* the top half of the window: Y is up */
    _cr_gtk_test_release(lw, 50, 40, GDK_BUTTON_PRIMARY, 0);
    ASSERT_EQ(left.ups, 1);
    ASSERT_TRUE(points_equal(left.lastUp, ref));
#if CR_GTK == 3
    ASSERT_EQ(left.lastButton, 0);
#endif

    /* the second press of a double click */
    _cr_gtk_test_press(lw, 50, 40, GDK_BUTTON_PRIMARY, 2, 0);
    ASSERT_EQ(left.downs, 2);
    ASSERT_EQ(left.lastClickCount, 2);
    _cr_gtk_test_release(lw, 50, 40, GDK_BUTTON_PRIMARY, 0);

    /* a drag past the view and the window: the same view gets the drag and the release */
    _cr_gtk_test_advance_time(2000);
    int ups = left.ups;
    _cr_gtk_test_press(lw, 10, 10, GDK_BUTTON_PRIMARY, 1, 0);
    ASSERT_EQ(left.lastClickCount, 1);
    _cr_gtk_test_motion(lw, 60, 80, GDK_BUTTON1_MASK);
    ASSERT_EQ(left.drags, 1);
    ASSERT_TRUE(points_equal(left.lastDrag, [left _windowPointFromGtkX:60 y:80]));
    ASSERT_DOUBLE_EQ(left.lastDragDX, 50.0, 0.01);
    ASSERT_DOUBLE_EQ(left.lastDragDY, 70.0, 0.01);
    _cr_gtk_test_motion(lw, 400, 300, GDK_BUTTON1_MASK);
    ASSERT_EQ(left.drags, 2);
    ASSERT_DOUBLE_EQ(left.lastDragDX, 340.0, 0.01);
    ASSERT_EQ(right.drags, 0);
    _cr_gtk_test_release(lw, 400, 300, GDK_BUTTON_PRIMARY, 0);
    ASSERT_EQ(left.ups, ups + 1);
    ASSERT_EQ(right.ups, 0);

    /* the wheel: GTK's up is negative, AppKit's positive */
    _cr_gtk_test_scroll(lw, 50, 40, 0.0, -1.0);
    ASSERT_EQ(left.scrolls, 1);
    ASSERT_DOUBLE_EQ(left.lastScrollDY, 1.0, 0.01);
    ASSERT_DOUBLE_EQ(left.lastScrollDX, 0.0, 0.01);

    /* a press which the view hands on to its superview (nobody takes it): the superview gets it */
    left.passDown = YES;
    int rootDowns = root.downs;
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(lw, 20, 20, GDK_BUTTON_PRIMARY, 1, 0);
    ASSERT_EQ(root.downs, rootDowns + 1);
    _cr_gtk_test_release(lw, 20, 20, GDK_BUTTON_PRIMARY, 0);

#if CR_GTK == 3
    /* the secondary button, and the modifier keys held */
    _cr_gtk_test_press(lw, 20, 20, GDK_BUTTON_SECONDARY, 1, 0);
    ASSERT_EQ(left.rightDowns, 1);
    _cr_gtk_test_release(lw, 20, 20, GDK_BUTTON_SECONDARY, 0);
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(lw, 20, 20, GDK_BUTTON_PRIMARY, 1, GDK_SHIFT_MASK | GDK_CONTROL_MASK);
    ASSERT_TRUE((left.lastFlags & NSEventModifierFlagShift) && (left.lastFlags & NSEventModifierFlagControl));
    ASSERT_TRUE(!(left.lastFlags & NSEventModifierFlagOption));
    _cr_gtk_test_release(lw, 20, 20, GDK_BUTTON_PRIMARY, 0);
    _cr_gtk_test_advance_time(2000);
    /* the middle button is an "other" button: otherMouseDown: (suite otherevents), no mouseDown: */
    int downsBefore = left.downs;
    _cr_gtk_test_press(lw, 20, 20, 2, 1, 0);
    ASSERT_EQ(left.downs, downsBefore);
    _cr_gtk_test_release(lw, 20, 20, 2, 0);

    /* motion enters and leaves views; the container is entered with the first of them */
    _cr_gtk_test_motion(lw, 10, 10, 0);
    ASSERT_EQ(left.enters, 1);
    ASSERT_EQ(root.enters, 1);
    ASSERT_EQ(left.moves, 1);
    _cr_gtk_test_motion(lw, 20, 20, 0);
    ASSERT_EQ(left.moves, 2);
    ASSERT_EQ(left.enters, 1);
    _cr_gtk_test_motion(lw, 200, 20, 0); /* over the right view */
    ASSERT_EQ(left.exits, 1);
    ASSERT_EQ(right.enters, 1);
    ASSERT_EQ(root.exits, 0);
    ASSERT_EQ(right.moves, 1);
    ASSERT_TRUE(points_equal(right.lastMove, [left _windowPointFromGtkX:200 y:20]));
#endif
    [window orderOut:nil];
}

#if CR_GTK == 3
/* An NSButton which counts its presses */
@interface TestClickCounter : NSObject
@property (nonatomic, assign) int clicks;
- (void)clicked:(id)sender;
@end

@implementation TestClickCounter
- (void)clicked:(id)sender { (void)sender; _clicks++; }
@end

/* A native control keeps its click; the view around it does not get it. A click next to the control is the view's.
   A table under the view, whose views do not take the press, selects the row (GTK's own list handling). */
static void test_native_controls_keep_their_clicks_inside_a_view(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestEventView *container = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    TestClickCounter *counter = [TestClickCounter new];
    NSButton *button = [NSButton buttonWithTitle:@"Press" target:counter action:@selector(clicked:)];
    button.frame = NSMakeRect(20, 20, 100, 30);
    [container addSubview:button];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(150, 0, 140, 150)];
    [tv addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    TestTableDS *ds = [[TestTableDS alloc] init];
    ds.rows = @[ @"A", @"B", @"C" ];
    tv.dataSource = ds;
    [container addSubview:tv];
    window.contentView = container;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);

    GtkWidget *bw = [button _gtkWidget];
    _cr_gtk_test_press(bw, 10, 10, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(bw, 10, 10, GDK_BUTTON_PRIMARY, 0);
    pump_events(5);
    ASSERT_EQ(counter.clicks, 1);
    ASSERT_EQ(container.downs, 0);

    GtkWidget *cw = [container _gtkWidget];
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(cw, 250, 180, GDK_BUTTON_PRIMARY, 1, 0); /* the empty part of the container */
    _cr_gtk_test_release(cw, 250, 180, GDK_BUTTON_PRIMARY, 0);
    ASSERT_EQ(container.downs, 1);
    ASSERT_EQ(counter.clicks, 1);

    /* a row of the table: the press goes through the views (nobody takes it: the container hands it on) and the list
       selects the row */
    container.passDown = YES;
    GtkWidget *list = _cr_gtk_test_find([tv _gtkWidget], _CR_TEST_LIST_BOX);
    GtkWidget *row = _cr_gtk_test_list_row(list, 1);
    double bx, by, bw2, bh;
    ASSERT_TRUE(_cr_gtk_test_bounds(row, list, &bx, &by, &bw2, &bh));
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(list, 20.0, by + bh / 2.0, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(list, 20.0, by + bh / 2.0, GDK_BUTTON_PRIMARY, 0);
    pump_events(10);
    ASSERT_EQ(tv.selectedRow, 1);
    [window orderOut:nil];
}

/* Typing into a focused native text field is left alone (no keyDown: for the view around it, no key equivalent for
   an editing key), and a focused view gets the keys as keyDown: */
static void test_typing_into_a_native_entry_is_not_taken(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestKeyView *container = [[TestKeyView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(10, 10, 200, 24);
    [container addSubview:field];
    window.contentView = container;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    GtkWidget *entry = [field _gtkWidget];
    gtk_widget_grab_focus(entry);
    ASSERT_TRUE(gtk_window_get_focus(GTK_WINDOW(WIN_WIDGET(window))) == entry);
    int before = container.keyDownCount;
    /* the entry has the key: not used up before GTK, the entry's text changes, the view around it hears nothing */
    ASSERT_TRUE(!_cr_gtk_test_window_key(WIN_WIDGET(window), GDK_KEY_x, 53, 0));
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(entry), "x");
    ASSERT_EQ(container.keyDownCount, before);
    /* a key which the entry does not use goes on to the views around it */
    ASSERT_TRUE(!_cr_gtk_test_window_key(WIN_WIDGET(window), GDK_KEY_F5, 71, 0));
    ASSERT_EQ(container.keyDownCount, before + 1);
    [window orderOut:nil];
}
#endif

/* --- NSPopover (6.6) --- */

@interface TestPopoverDelegate : NSObject <NSPopoverDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, assign) BOOL allowClose;
@end

@implementation TestPopoverDelegate
- (instancetype)init {
    self = [super init];
    if (self) {
        _log = [NSMutableArray array];
        _allowClose = YES;
    }
    return self;
}
- (BOOL)popoverShouldClose:(NSPopover *)popover { (void)popover; [_log addObject:@"should"]; return _allowClose; }
- (void)popoverWillShow:(NSNotification *)n { (void)n; [_log addObject:@"willShow"]; }
- (void)popoverDidShow:(NSNotification *)n { (void)n; [_log addObject:@"didShow"]; }
- (void)popoverWillClose:(NSNotification *)n { (void)n; [_log addObject:@"willClose"]; }
- (void)popoverDidClose:(NSNotification *)n { (void)n; [_log addObject:@"didClose"]; }
- (NSString *)joined { return [_log componentsJoinedByString:@","]; }
@end

/* A window with a view in it (300 x 200) and an NSPopover which points at a small rect near the middle, above it.
   The popover content is a TestEventView of 120 x 60. */
typedef struct {
    NSWindow *window;
    TestEventView *view;
    TestEventView *content;
    NSPopover *popover;
    TestPopoverDelegate *delegate;
} PopoverFixture;

static PopoverFixture popover_fixture(NSPopoverBehavior behavior, NSRectEdge edge) {
    [NSApplication sharedApplication];
    PopoverFixture f;
    f.window = sheet_test_window();
    f.view = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    f.window.contentView = f.view;
    [f.window makeKeyAndOrderFront:nil];
    pump_events(20);
    f.content = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 120, 60)];
    NSViewController *controller = [NSViewController new];
    controller.view = f.content;
    f.popover = [NSPopover new];
    f.popover.contentViewController = controller;
    f.popover.behavior = behavior;
    f.delegate = [TestPopoverDelegate new];
    f.popover.delegate = f.delegate;
    [f.popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:edge];
    pump_events(30);
    return f;
}

/* Delegate calls, isShown, performClose: asking the delegate, close, behaviour and size properties. The same on both
   backends (nothing here needs a click). */
static void test_popover_delegate_and_state(void) {
    PopoverFixture f = popover_fixture(NSPopoverBehaviorTransient, NSRectEdgeMaxY);
    NSPopover *popover = f.popover;
    ASSERT_TRUE(popover.shown);
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow");
    ASSERT_TRUE(popover.behavior == NSPopoverBehaviorTransient);
    ASSERT_TRUE(popover.animates);

    /* showing it again moves it, it is not a new show */
    [popover showRelativeToRect:NSMakeRect(100, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow");

    /* the delegate may refuse performClose:, but not close */
    f.delegate.allowClose = NO;
    [popover performClose:nil];
    pump_events(10);
    ASSERT_TRUE(popover.shown);
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,should");
    f.delegate.allowClose = YES;
    [popover performClose:nil];
    pump_events(30);
    ASSERT_TRUE(!popover.shown);
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,should,should,willClose,didClose");

    /* closing what is closed is nothing */
    [popover close];
    [popover performClose:nil];
    pump_events(5);
    ASSERT_EQ(f.delegate.log.count, 6);

    /* show, close: no questions asked */
    [f.delegate.log removeAllObjects];
    [popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(20);
    ASSERT_TRUE(popover.shown);
    [popover close];
    pump_events(30);
    ASSERT_TRUE(!popover.shown);
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,willClose,didClose");

    /* contentSize wins over the frame of the content view */
    popover.contentSize = NSMakeSize(180, 90);
    [popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(20);
    ASSERT_EQ(_cr_gtk_width([f.content _gtkWidget]), 180);
    ASSERT_EQ(_cr_gtk_height([f.content _gtkWidget]), 90);
    [popover close];
    pump_events(30);
    [f.window orderOut:nil];
}

#if CR_GTK == 3
/* The popover window of the NSPopover */
static GtkWidget *popover_widget(PopoverFixture f) {
    return _cr_gtk_test_find([f.view _gtkWidget], _CR_TEST_POPOVER);
}

/* A press outside the popover (the bottom left corner of the view) */
static void press_outside_popover(PopoverFixture f) {
    click_bottom_left_of(f.view);
}

/* Where the popover content is, in the coordinates of the view (Y down) */
static BOOL popover_content_bounds(PopoverFixture f, double *x, double *y, double *w, double *h) {
    return _cr_gtk_test_bounds([f.content _gtkWidget], [f.view _gtkWidget], x, y, w, h);
}

/* A transient popover closes on a click outside and on Escape, and tells its delegate; one the application
   defines stays; a click inside the popover does not close it. */
static void test_popover_transient_closes_on_outside_click_and_escape(void) {
    PopoverFixture f = popover_fixture(NSPopoverBehaviorTransient, NSRectEdgeMaxY);
    ASSERT_TRUE(f.popover.shown);
    GtkWidget *pop = popover_widget(f);
    ASSERT_TRUE(pop && _cr_gtk_test_mapped(pop));

    /* inside: the view in the popover gets the click and the popover stays */
    GtkWidget *cw = [f.content _gtkWidget];
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(cw, 10, 10, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(cw, 10, 10, GDK_BUTTON_PRIMARY, 0);
    pump_events(30);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_EQ(f.content.downs, 1);
    ASSERT_EQ(f.view.downs, 0);

    press_outside_popover(f);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_TRUE(!_cr_gtk_test_mapped(pop));
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,willClose,didClose");
    ASSERT_EQ(f.view.downs, 0); /* the click closed the popover, it was not given to the view behind */

    /* Escape */
    [f.delegate.log removeAllObjects];
    [f.popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    ASSERT_TRUE(f.popover.shown);
    _cr_gtk_test_window_key(WIN_WIDGET(f.window), GDK_KEY_Escape, 9, 0);
    pump_events(30);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_TRUE(!_cr_gtk_test_mapped(pop));
    /* (the delegate is asked, as for performClose:; a click outside is the user's and not asked) */
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,should,willClose,didClose");

    /* the application's own popover stays: a click outside is the view's, Escape does nothing */
    f.popover.behavior = NSPopoverBehaviorApplicationDefined;
    [f.delegate.log removeAllObjects];
    [f.popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    press_outside_popover(f);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_TRUE(_cr_gtk_test_mapped(pop));
    ASSERT_EQ(f.view.downs, 1); /* an open popover which takes no grab leaves the click to the view */
    _cr_gtk_test_window_key(WIN_WIDGET(f.window), GDK_KEY_Escape, 9, 0);
    pump_events(30);
    ASSERT_TRUE(f.popover.shown);
    [f.popover close];
    pump_events(30);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,willClose,didClose");

    /* its views get the clicks once each (the popover has its own window, the toplevel's router must not repeat them) */
    [f.popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    cw = [f.content _gtkWidget];
    int downs = f.content.downs;
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(cw, 10, 10, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(cw, 10, 10, GDK_BUTTON_PRIMARY, 0);
    ASSERT_EQ(f.content.downs, downs + 1);
    [f.popover close];
    pump_events(30);
    [f.window orderOut:nil];
}

/* The popover is placed on the preferred side of the rect and flips to the other one when there is no room */
static void test_popover_edge_and_flip(void) {
    PopoverFixture f = popover_fixture(NSPopoverBehaviorTransient, NSRectEdgeMaxY);
    double x, y, w, h;
    /* the view is 200 high, Y up: this rect is at y 120 to 140 from the top */
    ASSERT_TRUE(popover_content_bounds(f, &x, &y, &w, &h));
    ASSERT_TRUE(y + h <= 120); /* above it, the preferred edge MaxY of an unflipped view */

    struct { NSRect rect; NSRectEdge edge; const char *where; } cases[] = {
        { NSMakeRect(140, 60, 20, 20), NSRectEdgeMinY, "flipped above: there is no room below (60 left)" },
        { NSMakeRect(140, 130, 20, 20), NSRectEdgeMinY, "below" },
        { NSMakeRect(140, 130, 20, 20), NSRectEdgeMaxY, "flipped below: there is no room above (50)" },
        { NSMakeRect(200, 60, 20, 20), NSRectEdgeMinX, "left" },
        { NSMakeRect(20, 60, 20, 20), NSRectEdgeMaxX, "right" },
        { NSMakeRect(20, 60, 20, 20), NSRectEdgeMinX, "flipped right: there is no room at the left (20)" },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        [f.popover showRelativeToRect:cases[i].rect ofView:f.view preferredEdge:cases[i].edge];
        pump_events(20);
        ASSERT_TRUE(popover_content_bounds(f, &x, &y, &w, &h));
        double rx = cases[i].rect.origin.x, rw = cases[i].rect.size.width, rh = cases[i].rect.size.height;
        double ry = 200 - cases[i].rect.origin.y - rh;
        switch (i) {
        case 0: ASSERT_TRUE(y + h <= ry); break;
        case 1: ASSERT_TRUE(y >= ry + rh); break;
        case 2: ASSERT_TRUE(y >= ry + rh); break;
        case 3: ASSERT_TRUE(x + w <= rx); break;
        case 4: ASSERT_TRUE(x >= rx + rw); break;
        case 5: ASSERT_TRUE(x >= rx + rw); break;
        }
        /* always inside the window */
        ASSERT_TRUE(x >= 0 && y >= 0 && x + w <= 300 && y + h <= 200);
        ASSERT_TRUE(f.popover.shown);
    }
    [f.popover close];
    pump_events(30);
    [f.window orderOut:nil];
}

@interface TestPopoverClickTarget : NSObject
@property (nonatomic, assign) int clicks;
- (void)clicked:(id)sender;
@end

@implementation TestPopoverClickTarget
- (void)clicked:(id)sender { (void)sender; _clicks++; }
@end

/* The views in a popover get mouse, scroll and keys, and typing into a text field works, while the popover stays */
static void popover_input_checks(NSPopoverBehavior behavior) {
    PopoverFixture f = popover_fixture(behavior, NSRectEdgeMaxY);
    [f.popover close];
    pump_events(20);
    TestPopoverClickTarget *target = [TestPopoverClickTarget new];
    NSButton *button = [NSButton buttonWithTitle:@"Press" target:target action:@selector(clicked:)];
    button.frame = NSMakeRect(10, 60, 90, 28);
    button.keyEquivalent = @"\r"; /* the default button */
    [f.content addSubview:button];
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(10, 10, 150, 24);
    [f.content addSubview:field];
    f.popover.contentSize = NSMakeSize(200, 100);
    [f.popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    ASSERT_TRUE(f.popover.shown);
    GtkWidget *cw = [f.content _gtkWidget];

    /* a native control keeps its click */
    GtkWidget *bw = [button _gtkWidget];
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(bw, 10, 10, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(bw, 10, 10, GDK_BUTTON_PRIMARY, 0);
    pump_events(5);
    ASSERT_EQ(target.clicks, 1);
    ASSERT_EQ(f.content.downs, 0);
    ASSERT_TRUE(f.popover.shown);

    /* the empty part is the view's: press, drag, release, the secondary button, scroll, motion */
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(cw, 170, 20, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_motion(cw, 175, 25, GDK_BUTTON1_MASK);
    _cr_gtk_test_release(cw, 175, 25, GDK_BUTTON_PRIMARY, 0);
    ASSERT_EQ(f.content.downs, 1);
    ASSERT_TRUE(f.content.drags >= 1);
    ASSERT_EQ(f.content.ups, 1);
    ASSERT_EQ(f.view.downs, 0);
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(cw, 170, 20, GDK_BUTTON_SECONDARY, 1, 0);
    _cr_gtk_test_release(cw, 170, 20, GDK_BUTTON_SECONDARY, 0);
    ASSERT_EQ(f.content.rightDowns, 1);
    _cr_gtk_test_scroll(cw, 170, 20, 0, 1);
    ASSERT_EQ(f.content.scrolls, 1);
    _cr_gtk_test_motion(cw, 171, 21, 0);
    _cr_gtk_test_motion(cw, 172, 22, 0);
    ASSERT_TRUE(f.content.moves >= 1);
    ASSERT_EQ(f.content.enters, 1);
    pump_events(10);
    ASSERT_TRUE(f.popover.shown);

    /* typing into the text field of the popover */
    GtkWidget *entry = [field _gtkWidget];
    gtk_widget_grab_focus(entry);
    ASSERT_TRUE(gtk_window_get_focus(GTK_WINDOW(WIN_WIDGET(f.window))) == entry);
    _cr_gtk_test_window_key(WIN_WIDGET(f.window), GDK_KEY_x, 53, 0);
    _cr_gtk_test_window_key(WIN_WIDGET(f.window), GDK_KEY_y, 29, 0);
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(entry), "xy");
    pump_events(10);
    ASSERT_TRUE(f.popover.shown);

    /* a click on the field goes to the field, not to the view around it */
    int downs = f.content.downs;
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press(entry, 5, 5, GDK_BUTTON_PRIMARY, 1, 0);
    _cr_gtk_test_release(entry, 5, 5, GDK_BUTTON_PRIMARY, 0);
    ASSERT_EQ(f.content.downs, downs);
    ASSERT_TRUE(f.popover.shown);

    /* a key the field has no use for goes to the view around it, once */
    int keys = f.content.keyDowns;
    _cr_gtk_test_window_key(WIN_WIDGET(f.window), GDK_KEY_F5, 71, 0);
    ASSERT_EQ(f.content.keyDowns, keys + 1);
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(entry), "xy");

    /* Return in the text field presses the default button of the popover (and the field's own use of it is no
       obstacle); the popover stays, it is up to the button's action to close it */
    if (behavior == NSPopoverBehaviorTransient) {
        /* (a modal popover gets the keys as the grab widget; for a non-modal one GTK 3 hands the key to the focus widget
           alone, without the capture controllers of the popover around it: known gap, in the plan's "New" list) */
        int clicks = target.clicks;
        _cr_gtk_test_window_key(WIN_WIDGET(f.window), GDK_KEY_Return, 36, 0);
        ASSERT_EQ(target.clicks, clicks + 1);
        ASSERT_TRUE(f.popover.shown);
    }

    [f.popover close];
    pump_events(30);
    [f.window orderOut:nil];
}

static void test_popover_forwards_input_to_its_views(void) {
    popover_input_checks(NSPopoverBehaviorTransient);
    popover_input_checks(NSPopoverBehaviorApplicationDefined);
}

/* A context menu of a view in the popover does not close the popover, and afterwards a click outside does */
static void test_popover_stays_for_a_context_menu_of_its_view(void) {
    PopoverFixture f = popover_fixture(NSPopoverBehaviorTransient, NSRectEdgeMaxY);
    [f.popover close];
    pump_events(20);
    TestMenuController *controller = [TestMenuController new];
    controller.view = f.content;
    f.popover.contentViewController = controller;
    [f.popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:f.view preferredEdge:NSRectEdgeMaxY];
    pump_events(30);
    ASSERT_TRUE(f.popover.shown);

    choose_from_context_menu(@selector(widgetAction:), f.content);
    ASSERT_EQ(controller.actions, 1);
    pump_events(20);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_TRUE(!pointer_grabbed());
    _cr_gtk_test_advance_time(2000);
    click_bottom_left_of(f.view);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_EQ(controller.actions, 1);
    [f.window orderOut:nil];
}

/* A popover shown for a view whose window is not on screen yet (not realised, not mapped) does no harm, and appears
   with the window */
static void test_popover_for_a_window_which_is_not_shown_yet(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestEventView *view = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    window.contentView = view;
    TestEventView *content = [[TestEventView alloc] initWithFrame:NSMakeRect(0, 0, 120, 60)];
    NSViewController *controller = [NSViewController new];
    controller.view = content;
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    TestPopoverDelegate *delegate = [TestPopoverDelegate new];
    popover.delegate = delegate;

    [popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:view preferredEdge:NSRectEdgeMaxY];
    pump_events(20);
    GtkWidget *pop = _cr_gtk_test_find([view _gtkWidget], _CR_TEST_POPOVER);
    ASSERT_TRUE(pop != NULL);
    ASSERT_TRUE(!_cr_gtk_test_mapped(pop)); /* nothing to attach to on the screen */

    [window makeKeyAndOrderFront:nil];
    pump_events(40);
    ASSERT_TRUE(popover.shown);
    ASSERT_TRUE(_cr_gtk_test_mapped(pop));
    double x, y, w, h;
    ASSERT_TRUE(_cr_gtk_test_bounds([content _gtkWidget], [view _gtkWidget], &x, &y, &w, &h));
    ASSERT_TRUE(y + h <= 120 && x >= 0 && y >= 0 && x + w <= 300);
    /* it is transient once it is on screen */
    click_bottom_left_of(view);
    ASSERT_TRUE(!popover.shown);
    [window orderOut:nil];
}

/* The popover goes away with its window and does not come back with it; resizing the window moves it along with the
   rect it points at */
static void test_popover_follows_and_leaves_with_its_window(void) {
    PopoverFixture f = popover_fixture(NSPopoverBehaviorApplicationDefined, NSRectEdgeMaxY);
    double x, y, w, h;
    ASSERT_TRUE(popover_content_bounds(f, &x, &y, &w, &h));
    double bottomBefore = y + h;
    [f.window setContentSize:NSMakeSize(300, 300)];
    pump_events(60);
    ASSERT_TRUE(f.popover.shown);
    ASSERT_EQ(_cr_gtk_height([f.view _gtkWidget]), 300);
    ASSERT_TRUE(popover_content_bounds(f, &x, &y, &w, &h));
    /* the rect is 60 from the bottom of the view: its top was at y 120 of 200, it is at 220 of 300 now */
    ASSERT_TRUE(y + h <= 220);
    ASSERT_TRUE(y + h > bottomBefore + 50);

    GtkWidget *pop = popover_widget(f);
    [f.window orderOut:nil];
    pump_events(30);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_STR_EQ([[f.delegate joined] UTF8String], "willShow,didShow,willClose,didClose");
    [f.window makeKeyAndOrderFront:nil];
    pump_events(30);
    ASSERT_TRUE(!f.popover.shown);
    ASSERT_TRUE(!_cr_gtk_test_mapped(pop));
    [f.window orderOut:nil];
}
#endif

/* Key equivalents of the main menu (Ctrl+letter) are performed by the window; the editing keys stay with a focused
   text field; Escape presses the button with the Escape key equivalent and Return the default one, unless a button or a
   text view has the focus */
@interface TestKeyTarget : NSObject
@property (nonatomic, assign) int goCount, cancelCount, okCount;
- (void)go:(id)sender;
- (void)cancel:(id)sender;
- (void)ok:(id)sender;
@end

@implementation TestKeyTarget
- (void)go:(id)sender { (void)sender; _goCount++; }
- (void)cancel:(id)sender { (void)sender; _cancelCount++; }
- (void)ok:(id)sender { (void)sender; _okCount++; }
@end

static void test_window_key_equivalents_and_default_buttons(void) {
    [NSApplication sharedApplication];
    TestKeyTarget *target = [TestKeyTarget new];
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"Test" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Test"];
    NSMenuItem *go = [menu addItemWithTitle:@"Go" action:@selector(go:) keyEquivalent:@"i"];
    go.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    go.target = target;
    NSMenuItem *copy = [menu addItemWithTitle:@"Copy" action:@selector(go:) keyEquivalent:@"c"];
    copy.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    copy.target = target;
    root.submenu = menu;
    [mainMenu addItem:root];
    NSApp.mainMenu = mainMenu;

    NSWindow *window = sheet_test_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:target action:@selector(cancel:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(10, 10, 80, 30);
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(ok:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(100, 10, 80, 30);
    NSTextField *field = [NSTextField textFieldWithString:@"abc"];
    field.frame = NSMakeRect(10, 60, 200, 24);
    [content addSubview:cancel];
    [content addSubview:ok];
    [content addSubview:field];
    window.contentView = content;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    GtkWidget *win = WIN_WIDGET(window);

    /* Ctrl+I runs the item; I alone does not */
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_i, 31, GDK_CONTROL_MASK));
    ASSERT_EQ(target.goCount, 1);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_i, 31, 0));
    ASSERT_EQ(target.goCount, 1);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_q, 24, GDK_CONTROL_MASK)); /* no such item */

    /* Escape and Return press their buttons */
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_Escape, 9, 0));
    pump_events_until(^BOOL { return target.cancelCount > 0; }); /* GTK 4 clicks a button after a quarter of a second */
    ASSERT_EQ(target.cancelCount, 1);
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_Return, 36, 0));
    pump_events_until(^BOOL { return target.okCount > 0; });
    ASSERT_EQ(target.okCount, 1);

    /* a focused button has its own Return; Escape is still the window's */
    [window makeFirstResponder:cancel]; /* a plain button is not focusable for GTK itself, the program can still do it */
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_Return, 36, 0));
    ASSERT_EQ(target.okCount, 1);
    pump_events(100); /* the focused button's own press (GTK 3 shows it pressed for a quarter of a second) */
    int cancelBase = target.cancelCount;
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_Escape, 9, 0));
    pump_events_until(^BOOL { return target.cancelCount > cancelBase; });
    ASSERT_EQ(target.cancelCount, cancelBase + 1);

    /* in a focused text field Ctrl+C is the field's own copy, but another Ctrl key is still the menu's */
    GtkWidget *entry = [field _gtkWidget];
    gtk_widget_grab_focus(entry);
    ASSERT_TRUE(!_cr_gtk_test_window_key(win, GDK_KEY_c, 54, GDK_CONTROL_MASK));
    ASSERT_EQ(target.goCount, 1);
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_i, 31, GDK_CONTROL_MASK));
    ASSERT_EQ(target.goCount, 2);

    [window orderOut:nil];
    NSApp.mainMenu = nil;
}

@interface CRTypeChangeTarget : NSObject {
@public
    int actions;
    id sender;
}
@end

@implementation CRTypeChangeTarget
- (void)act:(id)from {
    actions++;
    sender = from;
}
@end

/* setButtonType: changes the look and behaviour of a button, not the button: no action is sent */
static void test_button_type_change_sends_no_action(void) {
    [NSApplication sharedApplication];
    CRTypeChangeTarget *target = [[CRTypeChangeTarget alloc] init];
    NSButton *button = [NSButton buttonWithTitle:@"On" target:target action:@selector(act:)];
    button.state = NSControlStateValueOn;
    [button setButtonType:NSButtonTypeSwitch];
    pump_events(5);
    ASSERT_EQ(button.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 0);
    [button setButtonType:NSButtonTypeRadio];
    pump_events(5);
    ASSERT_EQ(button.state, NSControlStateValueOn);
    ASSERT_EQ(target->actions, 0);
}

static void test_button_type_change_keeps_the_button_in_place(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    CRTypeChangeTarget *target = [[CRTypeChangeTarget alloc] init];
    NSView *content = window.contentView;
    NSButton *button = [NSButton buttonWithTitle:@"Shuffle" target:target action:@selector(act:)];
    button.frame = NSMakeRect(10, 40, 120, 40);
    button.font = [NSFont systemFontOfSize:17.0];
    [content addSubview:button];
    /* a sibling above it, which overlaps it */
    NSButton *above = [NSButton buttonWithTitle:@"Above" target:nil action:NULL];
    above.frame = NSMakeRect(100, 40, 80, 40);
    [content addSubview:above];
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    [window makeFirstResponder:button];
    int index = _cr_gtk_test_child_index([button _gtkWidget]);
    int width, height, newWidth, newHeight; /* with the padding, which a check box has none of */
    _cr_gtk_test_size([button _gtkWidget], &width, &height);
    NSRect viewFrame = button.frame;

    [button setButtonType:NSButtonTypeSwitch];
    pump_events(20);
    GtkWidget *widget = [button _gtkWidget];
    ASSERT_TRUE(gtk_widget_get_parent(widget) == [content _gtkWidget]);
    ASSERT_EQ(_cr_gtk_test_child_index(widget), index);
    ASSERT_EQ(_cr_gtk_test_child_index([above _gtkWidget]), index + 1);
    ASSERT_TRUE(_cr_gtk_test_button_takes_pointer_before([above _gtkWidget], widget));
    ASSERT_TRUE(_cr_gtk_test_mapped(widget));
    _cr_gtk_test_size(widget, &newWidth, &newHeight);
    ASSERT_EQ(newWidth, width);
    ASSERT_EQ(newHeight, height);
    ASSERT_TRUE(NSEqualRects(button.frame, viewFrame));
    ASSERT_STR_EQ(_cr_gtk_test_check_label_text(widget), "Shuffle");
    ASSERT_TRUE(gtk_widget_get_sensitive(widget));
    ASSERT_TRUE(window.firstResponder == button);
    ASSERT_EQ(target->actions, 0);
    [button performClick:nil];
    pump_events(10);
    ASSERT_EQ(target->actions, 1);
    ASSERT_TRUE(target->sender == button);

    /* a disabled and hidden button stays so */
    button.enabled = NO;
    button.hidden = YES;
    [button setButtonType:NSButtonTypeRadio];
    pump_events(20);
    widget = [button _gtkWidget];
    ASSERT_TRUE(gtk_widget_get_parent(widget) == [content _gtkWidget]);
    ASSERT_EQ(_cr_gtk_test_child_index(widget), index);
    ASSERT_TRUE(!gtk_widget_get_sensitive(widget));
    ASSERT_TRUE(!gtk_widget_get_visible(widget));
    button.hidden = NO;
    pump_events(20);
    ASSERT_TRUE(_cr_gtk_test_mapped(widget));
    _cr_gtk_test_size(widget, &newWidth, &newHeight);
    ASSERT_EQ(newWidth, width);
    [window close];
}

/* The button of a table's cell is in a box, not in a view */
@interface CRTypeChangeCellDelegate : NSObject <NSTableViewDelegate> {
@public
    NSButton *button;
}
@end

@implementation CRTypeChangeCellDelegate
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView; (void)row;
    if (![tableColumn.identifier isEqualToString:@"b"]) return [NSTextField labelWithString:@"text"];
    if (!button) button = [NSButton buttonWithTitle:@"Cell" target:nil action:NULL];
    return button;
}
@end

static void test_button_type_change_in_a_table_cell(void) {
    [NSApplication sharedApplication];
    NSWindow *window = sheet_test_window();
    TestEditableTableDS *ds = [TestEditableTableDS new];
    ds.rows = [@[ @"one" ] mutableCopy];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    for (NSString *identifier in @[ @"a", @"b", @"c" ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
        column.width = 100;
        [table addTableColumn:column];
    }
    CRTypeChangeCellDelegate *delegate = [CRTypeChangeCellDelegate new];
    table.delegate = delegate;
    table.dataSource = ds;
    window.contentView = table;
    [window makeKeyAndOrderFront:nil];
    pump_events(20);
    ASSERT_TRUE(delegate->button != nil);
    GtkWidget *box = gtk_widget_get_parent([delegate->button _gtkWidget]);
    ASSERT_TRUE(box != NULL);
    ASSERT_EQ(_cr_gtk_test_child_index([delegate->button _gtkWidget]), 1);

    [delegate->button setButtonType:NSButtonTypeSwitch];
    pump_events(20);
    GtkWidget *widget = [delegate->button _gtkWidget];
    ASSERT_TRUE(gtk_widget_get_parent(widget) == box);
    ASSERT_EQ(_cr_gtk_test_child_index(widget), 1);
    ASSERT_TRUE(_cr_gtk_test_mapped(widget));
    [window close];
}

void run_appkit_tests(void) {
    RUN_TEST(test_cassowary_priority_hierarchy);
    RUN_TEST(test_nsapplication_singleton);
    RUN_TEST(test_nsalert_gtk_dialog_and_response);
    RUN_TEST(test_closing_last_window_ends_running_app);
    RUN_TEST(test_sigterm_ends_app_while_context_menu_is_open);
    RUN_TEST(test_sigterm_ends_app_while_popover_is_open);
    RUN_TEST(test_window_stack_slider_and_cairo_draw);
    RUN_TEST(test_autolayout_url_session_and_imageview);
    RUN_TEST(test_pasteboard_menus_fonts_and_containers);
    RUN_TEST(test_milestone5_tables_controls_and_panels);
    RUN_TEST(test_table_reload_keeps_selection);
    RUN_TEST(test_window_menubar_and_toolbar);
    RUN_TEST(test_view_events_and_dnd);
    RUN_TEST(test_drag_and_drop_between_views);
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
    RUN_TEST(test_table_cell_editing_ends);
#if CR_GTK == 3
    RUN_TEST(test_table_cell_click_edits_the_selected_row);
#endif
    RUN_TEST(test_image_view_context_menu);
    RUN_TEST(test_table_last_column_fills_the_table);
    RUN_TEST(test_popover_positioning_rect);
    RUN_TEST(test_popover_shows_when_there_is_no_room);
    RUN_TEST(test_popover_keeps_grab_after_dropdown);
    RUN_TEST(test_popover_delegate_and_state);
#if CR_GTK == 3
    RUN_TEST(test_popover_transient_closes_on_outside_click_and_escape);
    RUN_TEST(test_popover_edge_and_flip);
    RUN_TEST(test_popover_forwards_input_to_its_views);
    RUN_TEST(test_popover_stays_for_a_context_menu_of_its_view);
    RUN_TEST(test_popover_for_a_window_which_is_not_shown_yet);
    RUN_TEST(test_popover_follows_and_leaves_with_its_window);
#endif
    RUN_TEST(test_popup_button_selection_and_actions);
    RUN_TEST(test_popup_button_list_opens_and_closes);
    RUN_TEST(test_popup_button_baseline_and_width);
    RUN_TEST(test_context_menu_action_follows_responder_chain);
    RUN_TEST(test_context_menu_submenus_with_equal_titles);
    RUN_TEST(test_context_menu_keeps_first_responder);
    RUN_TEST(test_context_menu_state_validation_and_return_after_action);
    RUN_TEST(test_key_down_consumed_or_left_to_gtk);
    RUN_TEST(test_control_font_reaches_text);
    RUN_TEST(test_tab_view_page_change_repaints_everything);
    RUN_TEST(test_multi_selection_click_applied_after_release);
    RUN_TEST(test_view_mouse_events_reach_the_view_under_the_pointer);
#if CR_GTK == 3
    RUN_TEST(test_native_controls_keep_their_clicks_inside_a_view);
    RUN_TEST(test_typing_into_a_native_entry_is_not_taken);
#endif
    RUN_TEST(test_window_key_equivalents_and_default_buttons);
    RUN_TEST(test_button_type_change_sends_no_action);
    RUN_TEST(test_button_type_change_keeps_the_button_in_place);
    RUN_TEST(test_button_type_change_in_a_table_cell);
    RUN_TEST(test_first_responder_follows_the_gtk_focus);
    RUN_TEST(test_text_field_focus_ends_editing);
    RUN_TEST(test_tab_walks_the_controls);
    RUN_TEST(test_first_responder_kept_across_a_sheet);
    RUN_TEST(test_initial_first_responder);
    RUN_TEST(test_first_responder_survives_chrome_rebuild);
#if CR_GTK == 3
    RUN_TEST(test_key_window_follows_the_window_focus);
#endif
}
