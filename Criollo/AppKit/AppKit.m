#import "_CRAppKitInternal.h"
#import <gtk/gtk.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

extern void _CRDebugInstall(void);

NSApplication *NSApp = nil;

/* AppKit's regular-size controls are smaller than the GTK theme's: a push button, popup, combo box or text
   field is about 21 px tall and the system font is 13 px, where the GTK theme has 34 px controls. Windows laid
   out with Auto Layout for AppKit's metrics do not fit otherwise. Set CRIOLLO_NO_STYLE=1 to run without this. */
static void _cr_install_default_style(void) {
    if (getenv("CRIOLLO_NO_STYLE")) return;
    GdkDisplay *display = gdk_display_get_default();
    if (!display) return;
    static const char *css =
        "window { font-size: 13px; }\n"
        "button, entry, spinbutton { min-height: 21px; padding-top: 0; padding-bottom: 0; }\n"
        "button { padding-left: 8px; padding-right: 8px; }\n"
        "button.cr-borderless { padding-left: 3px; padding-right: 3px; min-width: 22px; }\n"
        ".cr-table-header { background-color: @theme_base_color; padding: 3px 6px; }\n"
        "list.cr-striped { background-image: repeating-linear-gradient(to bottom, @theme_base_color 0px,"
        " @theme_base_color 22px, alpha(currentColor, 0.04) 22px, alpha(currentColor, 0.04) 44px); }\n"
        "list.cr-striped > row { background-color: transparent; }\n"
        "list.cr-striped > row:selected { background-color: @theme_selected_bg_color; }\n"
        "checkbutton, radiobutton { min-height: 18px; padding-top: 0; padding-bottom: 0; }\n"
        "checkbutton > check, radiobutton > radio { min-height: 14px; min-width: 14px; }\n"
        ".cr-toolbar-item { font-size: 10px; min-height: 0; }\n"
        "notebook > stack { padding-top: 4px; padding-bottom: 4px; }\n"
        "entry.cr-plain-field { border: none; box-shadow: none; outline: none; background: none; padding: 0; min-height: 0; }\n"
        "entry.cr-plain-field.cr-cell-editing { background-color: @theme_base_color; color: @theme_text_color;"
        " caret-color: @theme_text_color; border: 1px solid @theme_selected_bg_color; border-radius: 2px; padding: 0 3px; }\n"
        "entry.cr-plain-field.cr-cell-editing > text { color: @theme_text_color; }\n"
        ".cr-toolbar-item.cr-with-icon { background: none; border-color: transparent; box-shadow: none; padding: 4px 10px; border-radius: 6px; }\n"
        "box.cr-segmented > button { padding-left: 2px; padding-right: 2px; }\n"
        "button.cr-sidebar-toggle { min-height: 30px; }\n"
        "button.cr-circular { padding: 0; min-width: 0; min-height: 0; border-radius: 9999px; border: none; box-shadow: none;"
        " background-image: none; background-color: alpha(currentColor, 0.12); }\n"
        "button.cr-circular:hover { background-color: alpha(currentColor, 0.2); }\n"
        /* the tab strip's colour is 5% towards white in a dark theme (10% towards black in a light one) */
        "window.cr-dark button.cr-circular { background-color: alpha(currentColor, 0.07); }\n"
        "window.cr-dark button.cr-circular:hover { background-color: alpha(currentColor, 0.2); }\n"
        "list.cr-outline > row { padding: 0; min-height: 0; }\n"
        "list.cr-source-list > row { margin: 0 8px; border-radius: 6px; }\n"
        "list.cr-source-list > row:selected { background-color: @theme_selected_bg_color; color: @theme_selected_fg_color; }\n"
        "list.cr-source-list > row:selected label { font-weight: bold; color: @theme_selected_fg_color; }\n"
        "list.cr-source-list > row:selected button.cr-outline-arrow { color: @theme_selected_fg_color; }\n"
        "button.cr-outline-arrow { padding: 0; min-width: 14px; min-height: 14px; margin: 0 2px; }\n"
        ".cr-outline-group label, label.cr-outline-group { font-weight: bold; font-size: 0.85em; opacity: 0.55; }\n"
        ".cr-toolbar-item.cr-selected { background: alpha(currentColor, 0.18); }\n"
        ".cr-toolbar-item.cr-selected.cr-with-icon label { color: @theme_selected_bg_color; }\n";
    GtkCssProvider *provider = gtk_css_provider_new();
    gtk_css_provider_load_from_string(provider, css);
    gtk_style_context_add_provider_for_display(display, GTK_STYLE_PROVIDER(provider),
                                               GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(provider);
}

static BOOL g_gtkInitialized = NO;
static int g_openWindowCount = 0;
static GMainLoop *g_mainLoop = NULL;

extern void _CRDispatchBridgeInstall(void);

void _CRAppWindowOpened(void) {
    g_openWindowCount++;
}

void _CRAppWindowClosed(void) {
    if (g_openWindowCount > 0) {
        g_openWindowCount--;
    }
    if (g_openWindowCount == 0 && NSApp) {
        id<NSApplicationDelegate> del = NSApp.delegate;
        BOOL shouldTerminate = NO;
        if (del && [del respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)]) {
            shouldTerminate = [del applicationShouldTerminateAfterLastWindowClosed:NSApp];
        }
        if (shouldTerminate && g_mainLoop && g_main_loop_is_running(g_mainLoop)) {
            g_main_loop_quit(g_mainLoop);
        }
    }
}

@implementation NSApplication

+ (NSApplication *)sharedApplication {
    if (!NSApp) {
        if (!g_gtkInitialized) {
            /* GTK 3 programs hand argv to gtk_init, which makes the program name from it; GTK 4 has no arguments,
               and without a program name the window has no application id: the dock shows "GTK Application" and
               cannot find the .desktop file (and with it the icon). The executable's name is the id that the
               .desktop files of programs use (StartupWMClass, Icon). */
            if (!g_get_prgname()) {
                char *exe = g_file_read_link("/proc/self/exe", NULL);
                if (exe) {
                    char *base = g_path_get_basename(exe);
                    g_set_prgname(base);
                    g_free(base);
                    g_free(exe);
                }
            }
            g_gtkInitialized = gtk_init_check() ? YES : NO;
            if (g_gtkInitialized) {
                _cr_install_default_style();
                /* every window takes the icon with the program's name from the icon theme, if there is one */
                if (g_get_prgname()) gtk_window_set_default_icon_name(g_get_prgname());
            }
        }
        _CRDispatchBridgeInstall();
        NSApp = [[NSApplication alloc] init];
    }
    return NSApp;
}

- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy {
    (void)activationPolicy;
    return YES;
}

- (void)activateIgnoringOtherApps:(BOOL)flag {
    (void)flag;
}

- (void)run {
    _CRDebugInstall();
    id<NSApplicationDelegate> del = self.delegate;
    if (del && [del respondsToSelector:@selector(applicationWillFinishLaunching:)]) {
        NSNotification *willNotif = [NSNotification notificationWithName:@"NSApplicationWillFinishLaunchingNotification"
                                                                  object:self];
        [del applicationWillFinishLaunching:willNotif];
    }
    if (del && [del respondsToSelector:@selector(applicationDidFinishLaunching:)]) {
        NSNotification *notif = [NSNotification notificationWithName:@"NSApplicationDidFinishLaunchingNotification"
                                                              object:self];
        [del applicationDidFinishLaunching:notif];
    }
    if (g_gtkInitialized) {
        if (!g_mainLoop) {
            g_mainLoop = g_main_loop_new(NULL, FALSE);
        }
        g_main_loop_run(g_mainLoop);
    }
}

static BOOL g_terminateAsked = NO;    /* the delegate was asked and did not say "cancel" */
static BOOL g_terminateDone = NO;     /* the delegate was told that the application will terminate */

/* Ends the program: the delegate is told, then the run loop returns (-run) so that the program, which called it,
   can clean up and exit by itself. Without a running loop there is nothing to return to. */
static void _cr_terminate_now(NSApplication *app) {
    if (g_terminateDone) return;
    g_terminateDone = YES;
    id<NSApplicationDelegate> del = app.delegate;
    if (del && [del respondsToSelector:@selector(applicationWillTerminate:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSApplicationWillTerminateNotification" object:app];
        [del applicationWillTerminate:n];
    }
    if (g_mainLoop && g_main_loop_is_running(g_mainLoop)) {
        g_main_loop_quit(g_mainLoop);
    } else {
        exit(0);
    }
}

- (BOOL)isRunning {
    return (g_mainLoop && g_main_loop_is_running(g_mainLoop)) ? YES : NO;
}

/* Asks the delegate; "later" waits for replyToApplicationShouldTerminate: */
- (void)terminate:(id)sender {
    (void)sender;
    if (g_terminateAsked || g_terminateDone) return;
    id<NSApplicationDelegate> del = self.delegate;
    NSApplicationTerminateReply reply = NSTerminateNow;
    if (del && [del respondsToSelector:@selector(applicationShouldTerminate:)]) {
        reply = [del applicationShouldTerminate:self];
    }
    if (reply == NSTerminateCancel) return;
    g_terminateAsked = YES;
    if (reply == NSTerminateNow) _cr_terminate_now(self);
}

- (void)replyToApplicationShouldTerminate:(BOOL)shouldTerminate {
    if (shouldTerminate) {
        g_terminateAsked = YES;
        _cr_terminate_now(self);
    } else {
        g_terminateAsked = NO;
    }
}

- (NSWindow *)mainWindow { return _CRActiveWindow(); }
- (NSWindow *)keyWindow { return _CRActiveWindow(); }
- (NSArray<NSWindow *> *)windows { return @[]; }
- (NSAppearance *)effectiveAppearance { return [NSAppearance currentAppearance]; }
- (NSEvent *)currentEvent { return nil; }
- (BOOL)isActive { return YES; }
static void _cr_about_destroyed_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    *(GtkWidget **)user_data = NULL;
}

static void _cr_clear_label_selection(GtkWidget *w) {
    if (GTK_IS_LABEL(w) && gtk_label_get_selectable(GTK_LABEL(w))) {
        gtk_label_select_region(GTK_LABEL(w), 0, 0);
    }
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        _cr_clear_label_selection(c);
    }
}

/* GTK selects the whole name when the dialog shows (the label takes the focus); it is done after that */
static gboolean _cr_about_clear_selection_cb(gpointer data) {
    GtkWidget *dialog = GTK_WIDGET(data);
    _cr_clear_label_selection(dialog);
    gtk_window_set_focus(GTK_WINDOW(dialog), NULL);
    g_object_unref(dialog);
    return G_SOURCE_REMOVE;
}

/* The standard About panel: a GtkAboutDialog made from the options AppKit knows (ApplicationName,
   ApplicationVersion, Version, Copyright, Credits, ApplicationIcon's name is the program's), and "Website",
   which AppKit has no key for (it takes links from the credits) */
- (void)orderFrontStandardAboutPanelWithOptions:(NSDictionary *)options {
    static GtkWidget *dialog;
    if (dialog) {
        gtk_window_present(GTK_WINDOW(dialog));
        return;
    }
    dialog = gtk_about_dialog_new();
    g_signal_connect(dialog, "destroy", G_CALLBACK(_cr_about_destroyed_cb), &dialog);

    NSString *name = options[@"ApplicationName"];
    if (!name && g_get_prgname()) name = @(g_get_prgname());
    if (name) gtk_about_dialog_set_program_name(GTK_ABOUT_DIALOG(dialog), [name UTF8String]);
    NSString *version = options[@"ApplicationVersion"] ?: options[@"Version"];
    if (version) gtk_about_dialog_set_version(GTK_ABOUT_DIALOG(dialog), [version UTF8String]);
    NSString *copyright = options[@"Copyright"];
    if (copyright) gtk_about_dialog_set_copyright(GTK_ABOUT_DIALOG(dialog), [copyright UTF8String]);
    id credits = options[@"Credits"];
    NSString *comments = [credits isKindOfClass:[NSString class]] ? credits : ([credits respondsToSelector:@selector(string)] ? [credits string] : nil);
    if (comments) gtk_about_dialog_set_comments(GTK_ABOUT_DIALOG(dialog), [comments UTF8String]);
    NSString *website = options[@"Website"];
    if (website) gtk_about_dialog_set_website(GTK_ABOUT_DIALOG(dialog), [website UTF8String]);
    /* "CreditSections" (Criollo's): an array of dictionaries with a "title" and an array of "names"; they make the
       dialog's Credits page. "License" (Criollo's): a text for its Legal page */
    NSArray *sections = options[@"CreditSections"];
    if ([sections isKindOfClass:[NSArray class]]) {
        for (NSDictionary *section in sections) {
            NSString *title = section[@"title"];
            NSArray *names = section[@"names"];
            if (!title || ![names isKindOfClass:[NSArray class]] || names.count == 0) continue;
            const char **list = calloc(names.count + 1, sizeof(char *));
            for (NSUInteger i = 0; i < names.count; i++) list[i] = [names[i] UTF8String];
            gtk_about_dialog_add_credit_section(GTK_ABOUT_DIALOG(dialog), [title UTF8String], list);
            free(list);
        }
    }
    NSString *license = options[@"License"];
    if (license.length > 0) {
        gtk_about_dialog_set_license_type(GTK_ABOUT_DIALOG(dialog), GTK_LICENSE_CUSTOM);
        gtk_about_dialog_set_license(GTK_ABOUT_DIALOG(dialog), [license UTF8String]);
        gtk_about_dialog_set_wrap_license(GTK_ABOUT_DIALOG(dialog), TRUE);
    }
    if (g_get_prgname()) gtk_about_dialog_set_logo_icon_name(GTK_ABOUT_DIALOG(dialog), g_get_prgname());

    GListModel *tops = gtk_window_get_toplevels();
    for (guint i = 0; i < g_list_model_get_n_items(tops); i++) {
        GtkWindow *w = GTK_WINDOW(g_list_model_get_item(tops, i));
        BOOL active = gtk_window_is_active(w) && w != GTK_WINDOW(dialog);
        if (active) gtk_window_set_transient_for(GTK_WINDOW(dialog), w);
        g_object_unref(w);
        if (active) break;
    }
    /* the name is a selectable label that would take the focus and show up selected */
    gtk_window_set_focus(GTK_WINDOW(dialog), NULL);
    gtk_window_present(GTK_WINDOW(dialog));
    gtk_window_set_focus(GTK_WINDOW(dialog), NULL);
    g_idle_add(_cr_about_clear_selection_cb, g_object_ref(dialog));
}

- (void)endSheet:(NSWindow *)sheetWindow {
    [self endSheet:sheetWindow returnCode:NSModalResponseOK];
}

- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSInteger)returnCode {
    (void)returnCode;
    [sheetWindow close];
}

- (NSInteger)runModalForWindow:(NSWindow *)window {
    [window makeKeyAndOrderFront:nil];
    return NSModalResponseOK;
}

- (void)stopModal {}
- (void)stopModalWithCode:(NSInteger)returnCode { (void)returnCode; }

/* The first object that answers an action with no target, as in AppKit: along the views and their controllers,
   then the window, its delegate and the program's delegate. Criollo does not track a first responder, so the
   views are searched from the content view down (a view with a controller that can answer wins). */
static id _cr_find_in_views(NSView *view, SEL action, int depth) {
    if (!view || depth > 64) return nil;
    for (NSViewController *vc = [view _owningController]; vc; vc = vc.parentViewController) {
        if ([vc respondsToSelector:action]) return vc;
    }
    if ([view respondsToSelector:action]) return view;
    for (NSView *sub in view.subviews) {
        id found = _cr_find_in_views(sub, action, depth + 1);
        if (found) return found;
    }
    return nil;
}

- (id)targetForAction:(SEL)action {
    if (!action) return nil;
    NSWindow *window = _CRActiveWindow();
    if (window) {
        if (window.contentViewController && [window.contentViewController respondsToSelector:action]) {
            return window.contentViewController;
        }
        id found = _cr_find_in_views(window.contentView, action, 0);
        if (found) return found;
        if ([window respondsToSelector:action]) return window;
        id wd = window.delegate;
        if (wd && [wd respondsToSelector:action]) return wd;
    }
    if ([self respondsToSelector:action]) return self;
    id ad = self.delegate;
    if (ad && [ad respondsToSelector:action]) return ad;
    return nil;
}

- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender {
    if (!action) return NO;
    id receiver = target ?: [self targetForAction:action];
    if (receiver && [receiver respondsToSelector:action]) {
        [receiver performSelector:action withObject:sender];
        return YES;
    }
    return NO;
}

@end

/* --- GTK4 modal NSAlert (custom modal GtkWindow with nested GMainLoop) --- */

typedef struct {
    GMainLoop *loop;
    NSModalResponse response;
} _CRAlertModalState;

static void _cr_alert_button_clicked_cb(GtkButton *btn, gpointer user_data) {
    _CRAlertModalState *state = (_CRAlertModalState *)user_data;
    gpointer respPtr = g_object_get_data(G_OBJECT(btn), "criollo-response-id");
    state->response = (NSModalResponse)(intptr_t)respPtr;
    if (state->loop && g_main_loop_is_running(state->loop)) {
        g_main_loop_quit(state->loop);
    }
}

static gboolean _cr_alert_close_request_cb(GtkWindow *win, gpointer user_data) {
    (void)win;
    _CRAlertModalState *state = (_CRAlertModalState *)user_data;
    if (state->loop && g_main_loop_is_running(state->loop)) {
        g_main_loop_quit(state->loop);
    }
    return FALSE;
}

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

    GtkWidget *dialog = gtk_window_new();
    gtk_window_set_modal(GTK_WINDOW(dialog), TRUE);
    gtk_window_set_resizable(GTK_WINDOW(dialog), FALSE);
    gtk_window_set_title(GTK_WINDOW(dialog), "Alert");
    g_object_set_data_full(G_OBJECT(dialog), "criollo-alert-primary", g_strdup(msg), g_free);
    g_object_set_data_full(G_OBJECT(dialog), "criollo-alert-secondary", g_strdup(info ? info : ""), g_free);

    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12);
    gtk_widget_set_margin_top(vbox, 20);
    gtk_widget_set_margin_bottom(vbox, 16);
    gtk_widget_set_margin_start(vbox, 20);
    gtk_widget_set_margin_end(vbox, 20);

    GtkWidget *hbox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 16);
    const char *iconName = "dialog-warning";
    if (self.alertStyle == NSAlertStyleInformational) iconName = "dialog-information";
    else if (self.alertStyle == NSAlertStyleCritical) iconName = "dialog-error";

    GtkWidget *icon = gtk_image_new_from_icon_name(iconName);
    gtk_image_set_pixel_size(GTK_IMAGE(icon), 48);
    gtk_box_append(GTK_BOX(hbox), icon);

    GtkWidget *textBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    GtkWidget *titleLabel = gtk_label_new(msg);
    gtk_label_set_xalign(GTK_LABEL(titleLabel), 0.0f);
    PangoAttrList *attrs = pango_attr_list_new();
    pango_attr_list_insert(attrs, pango_attr_weight_new(PANGO_WEIGHT_BOLD));
    gtk_label_set_attributes(GTK_LABEL(titleLabel), attrs);
    pango_attr_list_unref(attrs);
    gtk_box_append(GTK_BOX(textBox), titleLabel);

    if (info && info[0] != '\0') {
        GtkWidget *infoLabel = gtk_label_new(info);
        gtk_label_set_xalign(GTK_LABEL(infoLabel), 0.0f);
        gtk_label_set_wrap(GTK_LABEL(infoLabel), TRUE);
        gtk_box_append(GTK_BOX(textBox), infoLabel);
    }

    gtk_box_append(GTK_BOX(hbox), textBox);
    gtk_box_append(GTK_BOX(vbox), hbox);

    GtkWidget *btnBox = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_set_halign(btnBox, GTK_ALIGN_END);

    _CRAlertModalState state = { g_main_loop_new(NULL, FALSE), NSAlertFirstButtonReturn };
    g_object_set_data(G_OBJECT(dialog), "criollo-alert-state", &state);

    if (_buttonCount == 0) {
        GtkWidget *btn = gtk_button_new_with_label("OK");
        g_object_set_data(G_OBJECT(btn), "criollo-response-id", (gpointer)(intptr_t)NSAlertFirstButtonReturn);
        g_signal_connect(btn, "clicked", G_CALLBACK(_cr_alert_button_clicked_cb), &state);
        gtk_box_append(GTK_BOX(btnBox), btn);
    } else {
        for (NSUInteger i = 0; i < _buttonCount; i++) {
            GtkWidget *btn = gtk_button_new_with_label(_buttonTitles[i]);
            g_object_set_data(G_OBJECT(btn), "criollo-response-id",
                              (gpointer)(intptr_t)(NSAlertFirstButtonReturn + (NSInteger)i));
            g_signal_connect(btn, "clicked", G_CALLBACK(_cr_alert_button_clicked_cb), &state);
            gtk_box_append(GTK_BOX(btnBox), btn);
        }
    }

    gtk_box_append(GTK_BOX(vbox), btnBox);
    gtk_window_set_child(GTK_WINDOW(dialog), vbox);
    g_signal_connect(dialog, "close-request", G_CALLBACK(_cr_alert_close_request_cb), &state);

    gtk_window_present(GTK_WINDOW(dialog));
    g_main_loop_run(state.loop);
    g_main_loop_unref(state.loop);
    gtk_window_destroy(GTK_WINDOW(dialog));

    while (g_main_context_pending(NULL)) {
        g_main_context_iteration(NULL, FALSE);
    }

    return state.response;
}

- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler {
    (void)sheetWindow;
    NSModalResponse resp = [self runModal];
    if (handler) {
        handler(resp);
    }
}

- (NSButton *)suppressionButton {
    static NSButton *btn = nil;
    if (!btn) btn = [NSButton checkboxWithTitle:@"" target:nil action:NULL];
    return btn;
}

@end
