#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "test_harness.h"

static void test_nsapplication_singleton(void) {
    NSApplication *app1 = [NSApplication sharedApplication];
    NSApplication *app2 = [NSApplication sharedApplication];
    ASSERT_TRUE(app1 != nil);
    ASSERT_TRUE(app1 == app2);
}

static void test_nsalert_properties_and_modal(void) {
    NSAlert *alert = [[NSAlert alloc] init];
    ASSERT_TRUE(alert != nil);

    alert.messageText = @"Title Text Longer Than Eight";
    alert.informativeText = @"Body";
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"OK"];

    ASSERT_STR_EQ([alert.messageText UTF8String], "Title Text Longer Than Eight");
    ASSERT_STR_EQ([alert.informativeText UTF8String], "Body");
    ASSERT_EQ(alert.alertStyle, NSAlertStyleInformational);

    NSModalResponse resp = [alert runModal];
    ASSERT_EQ(resp, 1000);
}

void run_appkit_tests(void) {
    RUN_TEST(test_nsapplication_singleton);
    RUN_TEST(test_nsalert_properties_and_modal);
}
