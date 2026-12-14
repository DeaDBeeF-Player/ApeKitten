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

static void test_nsapplication_singleton(void) {
    NSApplication *app1 = [NSApplication sharedApplication];
    NSApplication *app2 = [NSApplication sharedApplication];
    ASSERT_TRUE(app1 != nil);
    ASSERT_TRUE(app1 == app2);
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

void run_appkit_tests(void) {
    RUN_TEST(test_nsapplication_singleton);
    RUN_TEST(test_nsalert_gtk_dialog_and_response);
}
