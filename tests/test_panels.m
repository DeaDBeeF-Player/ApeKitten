/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Panels which do not take the keys: a non-activating NSPanel (a floating Quick Look like panel) and a window whose
 * -canBecomeKeyWindow says NO are shown without becoming the key window, so the main window keeps the keyboard focus
 * (Space on a selected row closes the panel again); the keys go to the window they are meant for (the panel when it is
 * the key one, the main window otherwise); Escape reaches the controller of a panel (-cancelOperation:) which closes
 * it, and a view of the main window which uses Escape itself can close the panel. The window flags which the toolkit
 * has are checked as well (GTK 3: focus on map, accept focus). Suite "panels" (--suite=panels).
 * The file panels (NSOpenPanel, NSSavePanel): the title, message, prompt, start folder, name and file types of a panel
 * reach the dialog of the toolkit (made and read back with _cr_file_dialog_describe, not shown). What a save panel
 * makes of the name: test_save_panel.m.
 * The last test needs a window manager (the focus is the window manager's): it is skipped without one; run it with
 * scripts/xvfb-wm.sh (make test-wm).
 */
#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../ApeKitten/AppKit/backend/_crb_panel.h"
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include <dlfcn.h>

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

/* a view which counts the keys it gets */
@interface PNKeyView : NSView
@property (nonatomic) int keys, escapes;
@property (nonatomic, weak) NSWindow *closesOnEscape; /* a list like view which hides the panel on Escape */
@end
@implementation PNKeyView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    self.keys++;
    if ([event.characters isEqualToString:@"\033"]) {
        self.escapes++;
        if (self.closesOnEscape) [self.closesOnEscape orderOut:nil];
    }
}
@end

/* a view which takes the focus and uses no key */
@interface PNFocusView : NSView
@end
@implementation PNFocusView
- (BOOL)acceptsFirstResponder { return YES; }
@end

/* a controller of the content of a panel which closes it on Escape */
@interface PNController : NSViewController
@property (nonatomic) int cancels;
@end
@implementation PNController
- (void)cancelOperation:(id)sender { (void)sender; self.cancels++; [self.view.window orderOut:nil]; }
@end

/* a window which does not want the keys */
@interface PNNoKeyWindow : NSWindow
@end
@implementation PNNoKeyWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

typedef struct {
    __unsafe_unretained NSWindow *main;
    __unsafe_unretained PNKeyView *mainView;
    __unsafe_unretained NSPanel *panel;
    __unsafe_unretained PNKeyView *panelView;
} PNFixture;

static NSMutableArray *g_keep;

/* A main window with a view with the focus, and a floating non-activating panel (as Quick Look makes it), not shown */
static PNFixture fixture(void) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    NSWindow *main = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
    PNKeyView *mainView = [[PNKeyView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    main.contentView = mainView;
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                          NSWindowStyleMaskUtilityWindow |
                                                          NSWindowStyleMaskNonactivatingPanel
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    panel.floatingPanel = YES;
    panel.becomesKeyOnlyIfNeeded = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    PNKeyView *panelView = [[PNKeyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    panel.contentView = panelView;
    [g_keep addObjectsFromArray:@[ main, mainView, panel, panelView ]];
    PNFixture f = { main, mainView, panel, panelView };
    return f;
}

static void show_main(PNFixture f) {
    [f.main makeKeyAndOrderFront:nil];
    [f.main makeFirstResponder:f.mainView];
    pump(60);
#if CR_GTK == 3
    _cr_gtk_test_window_focus_change([f.main _gtkWindowWidget], TRUE); /* no window manager: a synthetic focus */
    pump(10);
#endif
}

static void done(PNFixture f) {
#if CR_GTK == 3
    _cr_gtk_test_window_focus_change([f.main _gtkWindowWidget], FALSE);
    /* (a panel which the test never showed has no window on the display, which could lose the focus) */
    if (gtk_widget_get_realized([f.panel _gtkWindowWidget])) _cr_gtk_test_window_focus_change([f.panel _gtkWindowWidget], FALSE);
#endif
    [f.panel orderOut:nil];
    [f.main orderOut:nil];
    pump(20);
}

/* Does a window manager run on this X display? (Without one the focus is not tracked as a desktop does.) */
static BOOL window_manager_runs(void) {
    GdkDisplay *display = gdk_display_get_default();
    if (!display || strcmp(G_OBJECT_TYPE_NAME(display), "GdkX11Display") != 0) return NO;
    const char *(*wmName)(void *) = (const char *(*)(void *))dlsym(RTLD_DEFAULT, "gdk_x11_screen_get_window_manager_name");
    if (!wmName) return NO;
#if CR_GTK == 3
    void *screen = gdk_display_get_default_screen(display);
#else
    void *(*getScreen)(void *) = (void *(*)(void *))dlsym(RTLD_DEFAULT, "gdk_x11_display_get_screen");
    void *screen = getScreen ? getScreen(display) : NULL;
#endif
    if (!screen) return NO;
    const char *name = wmName(screen);
    return name && g_ascii_strcasecmp(name, "Unknown") != 0;
}

static void press(NSWindow *window, guint keyval, guint keycode) {
    _cr_gtk_test_window_key([window _gtkWindowWidget], keyval, keycode, 0);
    pump(30);
}

/* --- What a window may do --- */

static void test_defaults_of_the_key_and_main_window_questions(void) {
    PNFixture f = fixture();
    ASSERT_TRUE([f.main canBecomeKeyWindow]);
    ASSERT_TRUE(![f.main canBecomeMainWindow]); /* (measured on macOS: only while it is shown) */
    show_main(f);
    ASSERT_TRUE([f.main canBecomeMainWindow]);
    ASSERT_TRUE([f.panel canBecomeKeyWindow]);
    [f.panel orderFront:nil];
    ASSERT_TRUE(![f.panel canBecomeMainWindow]);
    done(f);
    PNNoKeyWindow *w = [[PNNoKeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 50)
                                                        styleMask:NSWindowStyleMaskTitled
                                                          backing:NSBackingStoreBuffered
                                                            defer:YES];
    ASSERT_TRUE(![w canBecomeKeyWindow]);
}

/* --- A non-activating panel keeps the keys where they are --- */

static void test_a_non_activating_panel_is_shown_without_the_keys(void) {
    PNFixture f = fixture();
    show_main(f);

    /* (who has the keys is the window manager's: without one the X server gives them to the window under the
       pointer, so the key window is only checked with a window manager, in the last test) */
    [f.panel orderFrontRegardless];
    pump(60);
    ASSERT_TRUE(f.panel.isVisible);
    ASSERT_TRUE(f.main.firstResponder == f.mainView);
#if CR_GTK == 3
    ASSERT_TRUE(!gtk_window_get_focus_on_map(GTK_WINDOW([f.panel _gtkWindowWidget])));
    /* floating: over the window which has the keys */
    ASSERT_TRUE(_cr_gtk_test_window_transient_for([f.panel _gtkWindowWidget]) == [f.main _gtkWindowWidget]);
#endif
    done(f);
}

static void test_orderfront_of_a_non_activating_panel_does_not_take_the_keys_either(void) {
    PNFixture f = fixture();
    show_main(f);
    [f.panel orderFront:nil];
    pump(60);
    ASSERT_TRUE(f.panel.isVisible);
    ASSERT_TRUE(f.main.firstResponder == f.mainView);
#if CR_GTK == 3
    ASSERT_TRUE(!gtk_window_get_focus_on_map(GTK_WINDOW([f.panel _gtkWindowWidget])));
#endif
    done(f);
}

#if CR_GTK == 3
/* showing the panel again for the keys (makeKeyAndOrderFront: on a panel which asked for none before) */
static void test_a_panel_shown_for_the_keys_after_a_quiet_show_is_asked_to_focus(void) {
    PNFixture f = fixture();
    show_main(f);
    [f.panel orderFrontRegardless];
    pump(30);
    ASSERT_TRUE(!gtk_window_get_focus_on_map(GTK_WINDOW([f.panel _gtkWindowWidget])));
    [f.panel orderOut:nil];
    [f.panel makeKeyAndOrderFront:nil];
    pump(30);
    ASSERT_TRUE(gtk_window_get_focus_on_map(GTK_WINDOW([f.panel _gtkWindowWidget])));
    ASSERT_TRUE(f.panel.isVisible);
    done(f);
}
#endif

/* --- canBecomeKeyWindow --- */

static void test_a_window_which_cannot_become_key_is_shown_without_the_keys(void) {
    PNFixture f = fixture();
    show_main(f);
    PNNoKeyWindow *w = [[PNNoKeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 50)
                                                        styleMask:NSWindowStyleMaskTitled
                                                          backing:NSBackingStoreBuffered
                                                            defer:NO];
    [g_keep addObject:w];
    [w makeKeyAndOrderFront:nil];
    pump(60);
    ASSERT_TRUE(w.isVisible);
    ASSERT_TRUE(f.main.firstResponder == f.mainView);
#if CR_GTK == 3
    GtkWidget *widget = [w _gtkWindowWidget];
    ASSERT_TRUE(!gtk_window_get_accept_focus(GTK_WINDOW(widget)));
    ASSERT_TRUE(gtk_window_get_accept_focus(GTK_WINDOW([f.main _gtkWindowWidget])));
    ASSERT_TRUE(gtk_window_get_accept_focus(GTK_WINDOW([f.panel _gtkWindowWidget])));
#endif
    [w orderOut:nil];
    done(f);
}

/* the window which cannot be a main window does not carry the menu bar */
static void test_a_window_which_cannot_be_main_does_not_carry_the_menu_bar(void) {
    [NSApplication sharedApplication];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:@"x" action:NULL keyEquivalent:@""]];
    NSApp.mainMenu = menu;
    /* a window left shown by an earlier test holds the menu bar until it is hidden */
    for (NSWindow *leftover in [NSApp.windows copy]) [leftover orderOut:nil];
    pump(20);
    PNNoKeyWindow *first = [[PNNoKeyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 50)
                                                            styleMask:NSWindowStyleMaskTitled
                                                              backing:NSBackingStoreBuffered
                                                                defer:NO];
    NSWindow *second = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 50)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    /* (GTK 4 complains about an item of the bar which has no menu) */
    cr_test_count_messages((GLogLevelFlags)(G_LOG_LEVEL_CRITICAL | G_LOG_LEVEL_WARNING));
    [first orderFront:nil];
    [second orderFront:nil];
    pump(40);
    ASSERT_EQ(cr_test_counted_messages(), 0);
    ASSERT_TRUE(second.isVisible && first.isVisible);
    ASSERT_EQ(_cr_gtk_test_count([second _gtkWindowWidget], _CR_TEST_MENU_BAR), 1);
    ASSERT_EQ(_cr_gtk_test_count([first _gtkWindowWidget], _CR_TEST_MENU_BAR), 0);
    [first orderOut:nil];
    [second orderOut:nil];
    NSApp.mainMenu = nil;
    pump(20);
}

/* --- Where the keys go --- */

static void test_keys_go_to_the_window_they_are_sent_to(void) {
    PNFixture f = fixture();
    show_main(f);
    [f.panel orderFrontRegardless];
    [f.panel makeFirstResponder:f.panelView];
    pump(60);
    press(f.main, GDK_KEY_a, 38);
    ASSERT_EQ(f.mainView.keys, 1);
    ASSERT_EQ(f.panelView.keys, 0);
    /* the panel is made the key one (a click on it): its view gets the keys */
#if CR_GTK == 3
    _cr_gtk_test_window_focus_change([f.main _gtkWindowWidget], FALSE);
    _cr_gtk_test_window_focus_change([f.panel _gtkWindowWidget], TRUE);
    ASSERT_TRUE(f.panel.isKeyWindow && !f.main.isKeyWindow);
    ASSERT_TRUE(NSApp.keyWindow == f.panel);
#endif
    press(f.panel, GDK_KEY_b, 56);
    ASSERT_EQ(f.panelView.keys, 1);
    ASSERT_EQ(f.mainView.keys, 1);
    done(f);
}

#if CR_GTK == 3
/* A window which had the keys and was hidden is not the key window, whether the focus was seen to leave it or not (a
   later one is found then, also when it was made after the hidden one) */
static void test_a_hidden_window_is_not_the_key_window(void) {
    PNFixture f = fixture();
    show_main(f);
    BOOL shownIsKey = f.main.isKeyWindow;
    [f.main orderOut:nil];
    BOOL hiddenIsKey = f.main.isKeyWindow;
    [f.panel makeKeyAndOrderFront:nil];
    pump(20);
    _cr_gtk_test_window_focus_change([f.panel _gtkWindowWidget], TRUE);
    BOOL panelIsKey = NSApp.keyWindow == f.panel;
    done(f);
    ASSERT_TRUE(shownIsKey);
    ASSERT_TRUE(!hiddenIsKey);
    ASSERT_TRUE(panelIsKey);
}
#endif

/* --- Escape --- */

/* Escape goes to the window it is sent to: the main window's view, or the panel's own view, which has it first */
static void test_escape_goes_to_the_window_it_is_sent_to_and_the_view_has_it_first(void) {
    PNFixture f = fixture();
    PNController *controller = [PNController new];
    controller.view = f.panelView;
    f.panel.contentViewController = controller;
    [g_keep addObject:controller];
    show_main(f);
    [f.panel orderFrontRegardless];
    [f.panel makeFirstResponder:f.panelView];
    pump(60);
    ASSERT_TRUE(f.panel.isVisible);
    /* the main window is the key one: Escape goes to it and not to the panel */
    press(f.main, GDK_KEY_Escape, 9);
    ASSERT_TRUE(f.panel.isVisible);
    ASSERT_EQ(controller.cancels, 0);
    f.mainView.escapes = 0;
    press(f.panel, GDK_KEY_Escape, 9);
    ASSERT_EQ(f.panelView.escapes, 1); /* a view which handles Escape has it first */
    ASSERT_EQ(controller.cancels, 0);
    done(f);
}

static void test_escape_with_no_view_using_it_goes_to_the_controller_of_the_panel(void) {
    PNFixture f = fixture();
    NSView *plain = [[PNFocusView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    PNController *controller = [PNController new];
    controller.view = plain;
    f.panel.contentViewController = controller;
    [g_keep addObjectsFromArray:@[ plain, controller ]];
    show_main(f);
    [f.panel orderFrontRegardless];
    [f.panel makeFirstResponder:plain];
    pump(60);
    ASSERT_TRUE(f.panel.isVisible);
    press(f.panel, GDK_KEY_Escape, 9);
    ASSERT_EQ(controller.cancels, 1);
    ASSERT_TRUE(!f.panel.isVisible);
    done(f);
}

/* the list like view of the main window closes the panel (which is not the key one) on Escape */
static void test_escape_in_the_main_window_closes_a_panel_which_is_not_key(void) {
    PNFixture f = fixture();
    f.mainView.closesOnEscape = f.panel;
    show_main(f);
    [f.panel orderFrontRegardless];
    pump(60);
    ASSERT_TRUE(f.panel.isVisible);
    press(f.main, GDK_KEY_Escape, 9);
    ASSERT_EQ(f.mainView.escapes, 1);
    ASSERT_TRUE(!f.panel.isVisible);
    ASSERT_TRUE(f.main.isVisible);
    /* and Space (a key without modifiers) toggles it again from the main window: it kept the keys */
    f.mainView.closesOnEscape = nil;
    press(f.main, GDK_KEY_space, 65);
    ASSERT_EQ(f.mainView.keys, 2);
    done(f);
}

/* --- With a window manager --- */

static void test_with_a_window_manager_the_panel_does_not_take_the_focus(void) {
    if (!window_manager_runs()) SKIP_TEST("no window manager on this display (scripts/xvfb-wm.sh starts one)");
    PNFixture f = fixture();
    [f.main makeKeyAndOrderFront:nil];
    [f.main makeFirstResponder:f.mainView];
    for (int i = 0; i < 100 && !f.main.isKeyWindow; i++) pump(20);
    ASSERT_TRUE(f.main.isKeyWindow);
    [f.panel orderFrontRegardless];
    for (int i = 0; i < 40; i++) pump(20);
    ASSERT_TRUE(f.panel.isVisible);
    ASSERT_TRUE(f.main.isKeyWindow);
    ASSERT_TRUE(!f.panel.isKeyWindow);
    ASSERT_TRUE(NSApp.keyWindow == f.main);
    press(f.main, GDK_KEY_space, 65);
    ASSERT_EQ(f.mainView.keys, 1);
    ASSERT_EQ(f.panelView.keys, 0);
    /* a click on the main window (the list) and Escape and Space still act in the main window */
    [f.panel orderOut:nil];
    for (int i = 0; i < 20; i++) pump(20);
    ASSERT_TRUE(f.main.isKeyWindow);
    /* shown again: the same */
    [f.panel orderFrontRegardless];
    for (int i = 0; i < 40; i++) pump(20);
    ASSERT_TRUE(f.main.isKeyWindow && !f.panel.isKeyWindow);
    /* -orderFront: of a non-activating panel and a window which cannot become key: the same */
    [f.panel orderOut:nil];
    for (int i = 0; i < 20; i++) pump(20);
    [f.panel orderFront:nil];
    PNNoKeyWindow *noKey = [[PNNoKeyWindow alloc] initWithContentRect:NSMakeRect(300, 300, 100, 50)
                                                            styleMask:NSWindowStyleMaskTitled
                                                              backing:NSBackingStoreBuffered
                                                                defer:NO];
    [g_keep addObject:noKey];
    [noKey makeKeyAndOrderFront:nil];
    for (int i = 0; i < 40; i++) pump(20);
    ASSERT_TRUE(noKey.isVisible && f.panel.isVisible);
    ASSERT_TRUE(f.main.isKeyWindow && !f.panel.isKeyWindow && !noKey.isKeyWindow);
    [noKey orderOut:nil];
    /* the window manager is asked for the panel to be the key one: it is */
    [f.panel makeKeyAndOrderFront:nil];
    for (int i = 0; i < 60 && !f.panel.isKeyWindow; i++) pump(20);
    ASSERT_TRUE(f.panel.isKeyWindow);
    ASSERT_TRUE(!f.main.isKeyWindow);
    [f.panel orderOut:nil];
    [f.main orderOut:nil];
    pump(20);
}

/* --- The file dialogs: what a panel asks for reaches the dialog (made and read back, not shown) --- */

static NSString *str(NSDictionary *d, NSString *key) {
    id v = d[key];
    return [v isKindOfClass:[NSString class]] ? v : @"(none)";
}

static void test_a_folder_panel_gives_its_title_prompt_and_start_folder_to_the_dialog(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    panel.title = @"Add Folder";
    panel.prompt = @"Add";
    panel.directoryURL = [NSURL fileURLWithPath:@(g_get_tmp_dir())];
    NSDictionary *d = _cr_file_dialog_describe(panel);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Add Folder");
    ASSERT_STR_EQ(str(d, @"accept").UTF8String, "Add");
    ASSERT_STR_EQ(str(d, @"folder").UTF8String, g_get_tmp_dir());
    ASSERT_EQ((int)[d[@"patterns"] count], 0);
}

static void test_a_panel_without_title_or_directory_has_a_default_title_and_the_home_folder(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *folder = [NSOpenPanel openPanel];
    folder.canChooseFiles = NO;
    folder.canChooseDirectories = YES;
    NSDictionary *d = _cr_file_dialog_describe(folder);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Select Folder");
    ASSERT_STR_EQ(str(d, @"folder").UTF8String, g_get_home_dir());
    ASSERT_STR_EQ(str(d, @"accept").UTF8String, "_Open");
    NSOpenPanel *files = [NSOpenPanel openPanel];
    d = _cr_file_dialog_describe(files);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Open");
    /* a directory which is not there is the home folder as well */
    files.directoryURL = [NSURL fileURLWithPath:@"/no/such/folder/anywhere"];
    d = _cr_file_dialog_describe(files);
    ASSERT_STR_EQ(str(d, @"folder").UTF8String, g_get_home_dir());
}

static void test_the_message_is_the_title_when_there_is_no_title(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.message = @"Choose the folder with your music";
    NSDictionary *d = _cr_file_dialog_describe(panel);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Choose the folder with your music");
    ASSERT_STR_EQ(str(d, @"message").UTF8String, "(none)");
#if CR_GTK == 3
    /* with a title the message is a line above the list */
    panel.title = @"Music";
    d = _cr_file_dialog_describe(panel);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Music");
    ASSERT_STR_EQ(str(d, @"message").UTF8String, "Choose the folder with your music");
#endif
}

static void test_a_prompt_is_the_accept_label_with_its_underscores_kept(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.prompt = @"Add_Music";
    NSDictionary *d = _cr_file_dialog_describe(panel);
    ASSERT_STR_EQ(str(d, @"accept").UTF8String, "Add__Music");
}

static void test_allowed_file_types_make_a_case_insensitive_filter(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedFileTypes = @[@"mp3", @".FLAC", @"*"];
    NSDictionary *d = _cr_file_dialog_describe(panel);
    NSArray *patterns = d[@"patterns"];
    ASSERT_EQ((int)patterns.count, 2);
    ASSERT_STR_EQ([patterns[0] UTF8String], "*.[mM][pP]3");
    ASSERT_STR_EQ([patterns[1] UTF8String], "*.[fF][lL][aA][cC]");
    /* the same through the content types; none for a folder */
    NSOpenPanel *types = [NSOpenPanel openPanel];
    types.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"ogg"]];
    patterns = _cr_file_dialog_describe(types)[@"patterns"];
    ASSERT_EQ((int)patterns.count, 1);
    ASSERT_STR_EQ([patterns[0] UTF8String], "*.[oO][gG][gG]");
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    ASSERT_EQ((int)[_cr_file_dialog_describe(panel)[@"patterns"] count], 0);
}

static void test_a_save_panel_gives_its_name_and_title_to_the_dialog(void) {
    [NSApplication sharedApplication];
    NSSavePanel *panel = [NSSavePanel savePanel];
    NSDictionary *d = _cr_file_dialog_describe(panel);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Save");
    ASSERT_STR_EQ(str(d, @"accept").UTF8String, "_Save");
    panel.title = @"Export List";
    panel.prompt = @"Export";
    panel.nameFieldStringValue = @"list.m3u";
    panel.directoryURL = [NSURL fileURLWithPath:@(g_get_tmp_dir())];
    d = _cr_file_dialog_describe(panel);
    ASSERT_STR_EQ(str(d, @"title").UTF8String, "Export List");
    ASSERT_STR_EQ(str(d, @"accept").UTF8String, "Export");
    ASSERT_STR_EQ(str(d, @"name").UTF8String, "list.m3u");
    ASSERT_STR_EQ(str(d, @"folder").UTF8String, g_get_tmp_dir());
}

/* Several folders in one go (the folders which a program watches, say): the request says so for the dialog, and the
   panel keeps all of them in -URLs, the first one in -URL */
static void test_a_folder_panel_which_allows_several_asks_for_several_folders(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    _CRFileDialogRequest *r = [panel _cr_fileDialogRequest];
    ASSERT_TRUE(r.directories && r.multiple);
    panel.allowsMultipleSelection = NO;
    r = [panel _cr_fileDialogRequest];
    ASSERT_TRUE(r.directories && !r.multiple);
    /* files and folders both allowed: a file dialog, as no dialog of the toolkits picks both */
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = YES;
    r = [panel _cr_fileDialogRequest];
    ASSERT_TRUE(!r.directories && r.multiple);
}

static void test_the_chosen_folders_are_all_in_urls_and_the_first_is_the_url(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    [panel _cr_takeChosenPaths:@[@"/tmp/one", @"/tmp/two", @"/tmp/three"]];
    ASSERT_EQ((int)panel.URLs.count, 3);
    ASSERT_STR_EQ(panel.URL.path.UTF8String, "/tmp/one");
    ASSERT_STR_EQ(panel.URLs[2].path.UTF8String, "/tmp/three");
    [panel _cr_takeChosenPaths:@[@"/tmp/four"]];
    ASSERT_EQ((int)panel.URLs.count, 1);
    ASSERT_STR_EQ(panel.URL.path.UTF8String, "/tmp/four");
}

#if CR_GTK == 3
static void test_the_gtk_3_folder_chooser_selects_several_folders_when_the_panel_allows(void) {
    [NSApplication sharedApplication];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    NSDictionary *d = _cr_file_dialog_describe(panel);
    ASSERT_TRUE([d[@"folders"] boolValue]);
    ASSERT_TRUE(![d[@"multiple"] boolValue]);
    panel.allowsMultipleSelection = YES;
    panel.prompt = @"Add";
    panel.canCreateDirectories = YES;
    d = _cr_file_dialog_describe(panel);
    ASSERT_TRUE([d[@"folders"] boolValue]);
    ASSERT_TRUE([d[@"multiple"] boolValue]);
    ASSERT_STR_EQ(str(d, @"accept").UTF8String, "Add");
    ASSERT_TRUE([d[@"createFolders"] boolValue]);
    /* both allowed: a file chooser, several files */
    panel.canChooseFiles = YES;
    d = _cr_file_dialog_describe(panel);
    ASSERT_TRUE(![d[@"folders"] boolValue]);
    ASSERT_TRUE([d[@"multiple"] boolValue]);
}

/* The dialog of GTK 3 asks about the name as it was typed only when it is told to */
static void test_the_gtk_3_save_dialog_asks_before_it_replaces_a_file(void) {
    [NSApplication sharedApplication];
    ASSERT_TRUE([_cr_file_dialog_describe([NSSavePanel savePanel])[@"asksToReplace"] boolValue]);
    ASSERT_TRUE(![_cr_file_dialog_describe([NSOpenPanel openPanel])[@"asksToReplace"] boolValue]);
}

static void test_creating_folders_is_for_a_save_panel_as_on_appkit(void) {
    [NSApplication sharedApplication];
    ASSERT_TRUE([_cr_file_dialog_describe([NSSavePanel savePanel])[@"createFolders"] boolValue]);
    ASSERT_TRUE(![_cr_file_dialog_describe([NSOpenPanel openPanel])[@"createFolders"] boolValue]);
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canCreateDirectories = YES;
    ASSERT_TRUE([_cr_file_dialog_describe(panel)[@"createFolders"] boolValue]);
}
#endif

void run_panels_tests(void) {
    RUN_TEST(test_a_folder_panel_gives_its_title_prompt_and_start_folder_to_the_dialog);
    RUN_TEST(test_a_panel_without_title_or_directory_has_a_default_title_and_the_home_folder);
    RUN_TEST(test_the_message_is_the_title_when_there_is_no_title);
    RUN_TEST(test_a_prompt_is_the_accept_label_with_its_underscores_kept);
    RUN_TEST(test_allowed_file_types_make_a_case_insensitive_filter);
    RUN_TEST(test_a_save_panel_gives_its_name_and_title_to_the_dialog);
    RUN_TEST(test_a_folder_panel_which_allows_several_asks_for_several_folders);
    RUN_TEST(test_the_chosen_folders_are_all_in_urls_and_the_first_is_the_url);
#if CR_GTK == 3
    RUN_TEST(test_the_gtk_3_folder_chooser_selects_several_folders_when_the_panel_allows);
    RUN_TEST(test_creating_folders_is_for_a_save_panel_as_on_appkit);
    RUN_TEST(test_the_gtk_3_save_dialog_asks_before_it_replaces_a_file);
#endif
    RUN_TEST(test_defaults_of_the_key_and_main_window_questions);
    RUN_TEST(test_a_non_activating_panel_is_shown_without_the_keys);
    RUN_TEST(test_orderfront_of_a_non_activating_panel_does_not_take_the_keys_either);
#if CR_GTK == 3
    RUN_TEST(test_a_panel_shown_for_the_keys_after_a_quiet_show_is_asked_to_focus);
#endif
    RUN_TEST(test_a_window_which_cannot_become_key_is_shown_without_the_keys);
    RUN_TEST(test_a_window_which_cannot_be_main_does_not_carry_the_menu_bar);
    RUN_TEST(test_keys_go_to_the_window_they_are_sent_to);
#if CR_GTK == 3
    RUN_TEST(test_a_hidden_window_is_not_the_key_window);
#endif
    RUN_TEST(test_escape_goes_to_the_window_it_is_sent_to_and_the_view_has_it_first);
    RUN_TEST(test_escape_with_no_view_using_it_goes_to_the_controller_of_the_panel);
    RUN_TEST(test_escape_in_the_main_window_closes_a_panel_which_is_not_key);
    RUN_TEST(test_with_a_window_manager_the_panel_does_not_take_the_focus);
}
