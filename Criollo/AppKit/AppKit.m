#import <AppKit/AppKit.h>
#import <gtk/gtk.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

static BOOL g_gtkInitialized = NO;

@implementation NSApplication

+ (NSApplication *)sharedApplication {
    static NSApplication *shared = nil;
    if (!shared) {
        if (!g_gtkInitialized) {
            g_gtkInitialized = gtk_init_check(NULL, NULL) ? YES : NO;
        }
        shared = [[NSApplication alloc] init];
    }
    return shared;
}

- (void)terminate:(id)sender {
    (void)sender;
    if (g_gtkInitialized && gtk_main_level() > 0) {
        gtk_main_quit();
    }
    exit(0);
}

@end

@implementation NSAlert {
    char **_buttonTitles;
    NSUInteger _buttonCount;
    NSUInteger _buttonCapacity;
}

- (void)dealloc {
    for (NSUInteger i = 0; i < _buttonCount; i++) {
        free(_buttonTitles[i]);
    }
    free(_buttonTitles);
}

- (id)addButtonWithTitle:(NSString *)title {
    const char *cstr = title ? [title UTF8String] : "";
    if (_buttonCount == _buttonCapacity) {
        NSUInteger newCap = _buttonCapacity ? _buttonCapacity * 2 : 4;
        char **next = (char **)realloc(_buttonTitles, newCap * sizeof(char *));
        if (!next) {
            return nil;
        }
        _buttonTitles = next;
        _buttonCapacity = newCap;
    }
    _buttonTitles[_buttonCount++] = strdup(cstr);
    return nil;
}

- (NSModalResponse)runModal {
    [NSApplication sharedApplication];

    const char *msg = self.messageText ? [self.messageText UTF8String] : "";
    const char *info = self.informativeText ? [self.informativeText UTF8String] : NULL;

    if (!g_gtkInitialized) {
        fprintf(stderr, "[AppKit] No display available; NSAlert fallback: %s\n", msg);
        return NSAlertFirstButtonReturn;
    }

    GtkMessageType gtkType = GTK_MESSAGE_WARNING;
    switch (self.alertStyle) {
        case NSAlertStyleInformational:
            gtkType = GTK_MESSAGE_INFO;
            break;
        case NSAlertStyleCritical:
            gtkType = GTK_MESSAGE_ERROR;
            break;
        case NSAlertStyleWarning:
        default:
            gtkType = GTK_MESSAGE_WARNING;
            break;
    }

    GtkWidget *dialog = gtk_message_dialog_new(
        NULL,
        GTK_DIALOG_MODAL,
        gtkType,
        GTK_BUTTONS_NONE,
        "%s",
        msg
    );

    if (info && info[0] != '\0') {
        gtk_message_dialog_format_secondary_text(GTK_MESSAGE_DIALOG(dialog), "%s", info);
    }

    if (_buttonCount == 0) {
        gtk_dialog_add_button(GTK_DIALOG(dialog), "OK", (gint)NSAlertFirstButtonReturn);
    } else {
        for (NSUInteger i = 0; i < _buttonCount; i++) {
            gtk_dialog_add_button(
                GTK_DIALOG(dialog),
                _buttonTitles[i],
                (gint)(NSAlertFirstButtonReturn + (NSInteger)i)
            );
        }
    }

    gint response = gtk_dialog_run(GTK_DIALOG(dialog));
    gtk_widget_destroy(dialog);

    while (gtk_events_pending()) {
        gtk_main_iteration();
    }

    return (NSModalResponse)response;
}

@end
