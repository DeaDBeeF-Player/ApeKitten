#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <gtk/gtk.h>
#import "test_harness.h"

typedef struct {
    int dialog_found;
    int expected_response;
    char primary_text[256];
    char secondary_text[256];
} GtkAlertProbe;

static gboolean probe_and_respond_cb(gpointer user_data) {
    GtkAlertProbe *probe = (GtkAlertProbe *)user_data;
    GList *toplevels = gtk_window_list_toplevels();
    for (GList *l = toplevels; l != NULL; l = l->next) {
        GtkWidget *w = GTK_WIDGET(l->data);
        if (GTK_IS_MESSAGE_DIALOG(w)) {
            gchar *text = NULL;
            gchar *secondary = NULL;
            g_object_get(w, "text", &text, "secondary-text", &secondary, NULL);
            if (text) {
                snprintf(probe->primary_text, sizeof(probe->primary_text), "%s", text);
                g_free(text);
            }
            if (secondary) {
                snprintf(probe->secondary_text, sizeof(probe->secondary_text), "%s", secondary);
                g_free(secondary);
            }
            probe->dialog_found = 1;
            gtk_dialog_response(GTK_DIALOG(w), probe->expected_response);
            break;
        }
    }
    g_list_free(toplevels);
    return G_SOURCE_REMOVE;
}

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

    alert.messageText = @"GTK3 Alert Title";
    alert.informativeText = @"Real GtkMessageDialog under Xvfb";
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"OK"];
    [alert addButtonWithTitle:@"Cancel"];

    ASSERT_STR_EQ([alert.messageText UTF8String], "GTK3 Alert Title");
    ASSERT_STR_EQ([alert.informativeText UTF8String], "Real GtkMessageDialog under Xvfb");
    ASSERT_EQ(alert.alertStyle, NSAlertStyleInformational);

    GtkAlertProbe probe;
    memset(&probe, 0, sizeof(probe));
    probe.expected_response = (int)NSAlertSecondButtonReturn;
    g_idle_add(probe_and_respond_cb, &probe);

    NSModalResponse resp = [alert runModal];

    ASSERT_EQ(probe.dialog_found, 1);
    ASSERT_STR_EQ(probe.primary_text, "GTK3 Alert Title");
    ASSERT_STR_EQ(probe.secondary_text, "Real GtkMessageDialog under Xvfb");
    ASSERT_EQ(resp, NSAlertSecondButtonReturn);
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

    /* Pump GTK main loop to realize and draw the window */
    for (int i = 0; i < 30; i++) {
        while (gtk_events_pending()) {
            gtk_main_iteration();
        }
        if (drawView.drawCount > 0) {
            break;
        }
        g_usleep(10000);
    }

    ASSERT_TRUE(drawView.drawCount > 0);
    ASSERT_DOUBLE_EQ(slider.doubleValue, 25.0, 1e-6);

    /* Simulate user dragging the GTK slider via GtkRange */
    GList *toplevels = gtk_window_list_toplevels();
    GtkWidget *foundScale = NULL;
    for (GList *l = toplevels; l != NULL && !foundScale; l = l->next) {
        GtkWidget *w = GTK_WIDGET(l->data);
        if (GTK_IS_WINDOW(w)) {
            GtkWidget *box = gtk_bin_get_child(GTK_BIN(w));
            if (GTK_IS_CONTAINER(box)) {
                GList *children = gtk_container_get_children(GTK_CONTAINER(box));
                for (GList *c = children; c != NULL; c = c->next) {
                    if (GTK_IS_SCALE(c->data)) {
                        foundScale = GTK_WIDGET(c->data);
                        break;
                    }
                }
                g_list_free(children);
            }
        }
    }
    g_list_free(toplevels);

    ASSERT_TRUE(foundScale != NULL);

    int prevDraws = drawView.drawCount;
    gtk_range_set_value(GTK_RANGE(foundScale), 77.0);

    for (int i = 0; i < 30; i++) {
        while (gtk_events_pending()) {
            gtk_main_iteration();
        }
        if (drawView.drawCount > prevDraws) {
            break;
        }
        g_usleep(10000);
    }

    ASSERT_EQ(target.actionCount, 1);
    ASSERT_DOUBLE_EQ(target.receivedValue, 77.0, 1e-6);
    ASSERT_DOUBLE_EQ(drawView.lastValue, 77.0, 1e-6);
    ASSERT_TRUE(drawView.drawCount > prevDraws);

    [window close];
    while (gtk_events_pending()) {
        gtk_main_iteration();
    }
}

static void test_autolayout_url_session_and_imageview(void) {
    [NSApplication sharedApplication];

    /* Write a tiny valid 4x4 PNG to /tmp/criollo_test_img.png using Cairo */
    const char *tmpPath = "/tmp/criollo_test_img.png";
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
    for (int i = 0; i < 20; i++) {
        while (gtk_events_pending()) {
            gtk_main_iteration();
        }
        g_usleep(5000);
    }

    /* Verify Auto Layout solved real coordinates */
    ASSERT_TRUE(field.frame.origin.x > label.frame.origin.x);
    ASSERT_TRUE(sep.frame.origin.y > field.frame.origin.y);
    ASSERT_TRUE(iv.frame.origin.y > sep.frame.origin.y);
    ASSERT_TRUE(iv.frame.size.width > 200.0);
    ASSERT_TRUE(iv.frame.size.height > 100.0);

    /* Verify NSURLSession + libcurl + dispatch_async(main_queue) + NSImage decoding */
    __block int done = 0;
    NSURL *url = [NSURL URLWithString:@"file:///tmp/criollo_test_img.png"];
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
        while (gtk_events_pending()) {
            gtk_main_iteration();
        }
        g_usleep(10000);
    }

    ASSERT_EQ(done, 1);
    ASSERT_TRUE(iv.image != nil);
    ASSERT_DOUBLE_EQ(iv.image.size.width, 64.0, 1e-6);
    ASSERT_DOUBLE_EQ(iv.image.size.height, 48.0, 1e-6);

    [window close];
    while (gtk_events_pending()) {
        gtk_main_iteration();
    }
    remove(tmpPath);
}

void run_appkit_tests(void) {
    RUN_TEST(test_nsapplication_singleton);
    RUN_TEST(test_nsalert_gtk_dialog_and_response);
    RUN_TEST(test_window_stack_slider_and_cairo_draw);
    RUN_TEST(test_autolayout_url_session_and_imageview);
}
