/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a drag out of the application carries to other programs. Suite "outbounddrag" (--suite=outbounddrag).
 *
 * GTK 3 (a real pointer through XTEST, as test_drag_and_drop_between_views): a view starts a dragging session with
 * file URLs (a pasteboard item with public.file-url and the program's own data, and an NSURL), and the drag goes
 *  - to a window of another program (a plain GTK window of this process, which behaves like a hostile file manager:
 *    it asks for MOVE if the drag offers it, and deletes at the source after a move): it must be offered
 *    text/uri-list with the URIs and COPY, nothing else, receive the URIs, get COPY, and the source ends with copy;
 *  - onto a view of the application which answers MOVE, as a list which reorders its rows does: it must still be
 *    a move (the view's answer and the source mask with Move are what the view and the end of the session see), and with Alt held a copy;
 *  - cancelled with Escape: the source ends with no operation and the other program gets nothing;
 *  - stopped before the source has the answer of the view, or over a view which refuses it: the view is told that the
 *    drag left it;
 *  - text only: offered as text, with what the source allows outside of the application;
 *  - a source which allows nothing outside of the application: nothing is offered to the other program.
 * And the other way round, a drag from the window of the other program onto a view: the files arrive, also when GTK sends
 * drag-leave between the drop and its data; a drop which comes to nothing leaves the view and ends the drag.
 * GTK 4 has no real pointer in the tests (a drag of GTK 4 is a grab): the content the drag offers is checked
 * (_CRDragContentProvider): the formats, the file list and the string it gives, the actions.
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static NSString *const kItemsType = @"test.outbound.items";
static NSString *const kFirstURI = @"file:///tmp/ob%20one.mp3";

/* The source: a mouse drag starts a session of the file items (or of text), asking the source mask per context */
@interface OBSource : NSView <NSDraggingSource>
@property (nonatomic, assign) BOOL files;       /* the items carry file URLs (else the text) */
@property (nonatomic, assign) NSDragOperation insideMask, outsideMask;
@property (nonatomic, assign) BOOL began;
@property (nonatomic, assign) int ended;
@property (nonatomic, assign) NSDragOperation endedOp;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *contexts; /* the contexts the source was asked for */
@end

@implementation OBSource
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _files = YES;
        _insideMask = NSDragOperationCopy | NSDragOperationMove | NSDragOperationGeneric;
        _outsideMask = NSDragOperationCopy; /* as for a list of local files, dragged as file URLs */
        _contexts = [NSMutableArray array];
    }
    return self;
}
- (void)mouseDown:(NSEvent *)event { (void)event; }
- (void)mouseDragged:(NSEvent *)event {
    if (_began) return;
    _began = YES;
    NSMutableArray<NSDraggingItem *> *items = [NSMutableArray array];
    if (_files) {
        /* as a list of files does: the first pasteboard item has the file URL of the first row and the list's own data,
           the others are NSURLs */
        NSPasteboardItem *first = [[NSPasteboardItem alloc] init];
        [first setData:[@"list-items" dataUsingEncoding:NSUTF8StringEncoding] forType:kItemsType];
        [first setString:kFirstURI forType:NSPasteboardTypeFileURL];
        [items addObject:[[NSDraggingItem alloc] initWithPasteboardWriter:first]];
        [items addObject:[[NSDraggingItem alloc] initWithPasteboardWriter:[NSURL fileURLWithPath:@"/tmp/ob two.flac"]]];
    } else {
        [items addObject:[[NSDraggingItem alloc] initWithPasteboardWriter:(id<NSPasteboardWriting>)@"dragged text"]];
    }
    [self beginDraggingSessionWithItems:items event:event source:self];
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    [_contexts addObject:@(context)];
    return context == NSDraggingContextWithinApplication ? _insideMask : _outsideMask;
}
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    (void)session; (void)screenPoint;
    _ended++;
    _endedOp = operation;
}
@end

/* A view of the application which takes the drag as the list does: the list's own data on the pasteboard, a move
   (a copy when Option is held), and what it saw in the drop */
@interface OBDest : NSView
@property (nonatomic, assign) int entered, updated, exited, performed, ended;
@property (nonatomic, assign) BOOL refuses; /* it answers no operation */
@property (nonatomic, assign) BOOL enteredOnly; /* it has no draggingUpdated: */
@property (nonatomic, assign) BOOL performOnly; /* it has neither draggingEntered: nor draggingUpdated: */
@property (nonatomic, assign) NSDragOperation lastMask;
@property (nonatomic, copy) NSString *listData;
@property (nonatomic, copy) NSArray<NSString *> *paths; /* the files and the text of another program's drag */
@property (nonatomic, copy) NSString *text;
@property (nonatomic, assign) BOOL tabStyle; /* as a tab which takes rows: a copy, a move only when the mask is the generic one */
@end

@implementation OBDest
- (BOOL)respondsToSelector:(SEL)selector {
    if ((_enteredOnly || _performOnly) && sel_isEqual(selector, @selector(draggingUpdated:))) return NO;
    if (_performOnly && sel_isEqual(selector, @selector(draggingEntered:))) return NO;
    return [super respondsToSelector:selector];
}
- (NSDragOperation)answerFor:(id<NSDraggingInfo>)sender {
    if (_refuses) return NSDragOperationNone;
    if (_tabStyle) {
        return sender.draggingSourceOperationMask == NSDragOperationGeneric ? NSDragOperationGeneric : NSDragOperationCopy;
    }
    return (NSEvent.modifierFlags & NSEventModifierFlagOption) ? NSDragOperationCopy : NSDragOperationMove;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { _entered++; return [self answerFor:sender]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { _updated++; return [self answerFor:sender]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _performed++;
    _lastMask = sender.draggingSourceOperationMask;
    NSData *d = [sender.draggingPasteboard dataForType:kItemsType];
    _listData = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    _paths = [sender.draggingPasteboard propertyListForType:NSFilenamesPboardType];
    _text = [sender.draggingPasteboard stringForType:NSPasteboardTypeString];
    return YES;
}
- (void)draggingExited:(id<NSDraggingInfo>)sender { (void)sender; _exited++; }
- (void)draggingEnded:(id<NSDraggingInfo>)sender { (void)sender; _ended++; }
@end

static NSArray<NSString *> *expected_uris(void) {
    /* the characters are escaped in a text/uri-list, whatever the string of the URL object */
    return @[ kFirstURI, @"file:///tmp/ob%20two.flac" ];
}

static BOOL same_strings(NSArray *a, NSArray *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i] isEqualToString:b[i]]) return NO;
    }
    return YES;
}

#if CR_GTK == 3
static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(5000);
    }
}

static void pump_until(BOOL (^done)(void)) {
    for (int i = 0; i < 300 && !done(); i++) pump(1);
}

/* A window of another program, in this process: it takes text/uri-list and text, asks for MOVE when it is offered (a
   hostile file manager), deletes at the source after a move, and records what it saw */
@interface OBTarget : NSObject
@property (nonatomic, assign) GtkWidget *window;
@property (nonatomic, assign) int motions, received;
@property (nonatomic, assign) GdkDragAction offered, chose, action;
@property (nonatomic, strong) NSArray<NSString *> *targets;  /* the targets the drag offered */
@property (nonatomic, copy) NSString *receivedTarget;
@property (nonatomic, strong) NSArray<NSString *> *uris;
@property (nonatomic, copy) NSString *text;
@end

static gboolean ob_motion_cb(GtkWidget *w, GdkDragContext *ctx, gint x, gint y, guint time, gpointer data) {
    (void)x; (void)y;
    OBTarget *t = (__bridge OBTarget *)data;
    t.motions++;
    t.offered = gdk_drag_context_get_actions(ctx);
    GdkDragAction chose = (t.offered & GDK_ACTION_MOVE) ? GDK_ACTION_MOVE : (t.offered & GDK_ACTION_COPY) ? GDK_ACTION_COPY : (GdkDragAction)0;
    if (gtk_drag_dest_find_target(w, ctx, NULL) == GDK_NONE) chose = (GdkDragAction)0; /* nothing it can take */
    t.chose = chose;
    NSMutableArray *names = [NSMutableArray array];
    for (GList *l = gdk_drag_context_list_targets(ctx); l; l = l->next) {
        char *n = gdk_atom_name(GDK_POINTER_TO_ATOM(l->data));
        if (n) [names addObject:[NSString stringWithUTF8String:n]];
        g_free(n);
    }
    t.targets = names;
    gdk_drag_status(ctx, chose, time);
    return TRUE;
}

static gboolean ob_drop_cb(GtkWidget *w, GdkDragContext *ctx, gint x, gint y, guint time, gpointer data) {
    (void)x; (void)y; (void)data;
    GdkAtom target = gtk_drag_dest_find_target(w, ctx, NULL);
    if (target == GDK_NONE) {
        gtk_drag_finish(ctx, FALSE, FALSE, time);
        return TRUE;
    }
    gtk_drag_get_data(w, ctx, target, time);
    return TRUE;
}

static void ob_received_cb(GtkWidget *w, GdkDragContext *ctx, gint x, gint y, GtkSelectionData *sel, guint info, guint time,
                           gpointer data) {
    (void)w; (void)x; (void)y; (void)info;
    OBTarget *t = (__bridge OBTarget *)data;
    t.action = gdk_drag_context_get_selected_action(ctx);
    char *tn = gdk_atom_name(gtk_selection_data_get_target(sel));
    t.receivedTarget = tn ? [NSString stringWithUTF8String:tn] : nil;
    g_free(tn);
    gchar **uris = gtk_selection_data_get_uris(sel);
    NSMutableArray *list = [NSMutableArray array];
    for (int i = 0; uris && uris[i]; i++) [list addObject:[NSString stringWithUTF8String:uris[i]]];
    g_strfreev(uris);
    t.uris = list.count > 0 ? list : nil;
    if (!t.uris) {
        guchar *text = gtk_selection_data_get_text(sel);
        if (text) t.text = [NSString stringWithUTF8String:(const char *)text];
        g_free(text);
    }
    t.received++;
    /* a file manager which got a move deletes at the source */
    gtk_drag_finish(ctx, TRUE, t.action == GDK_ACTION_MOVE, time);
}

@implementation OBTarget
- (instancetype)initAtX:(int)x y:(int)y {
    self = [super init];
    if (self) {
        _window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
        gtk_window_move(GTK_WINDOW(_window), x, y);
        gtk_window_set_default_size(GTK_WINDOW(_window), 200, 200);
        GtkTargetEntry entries[] = { { (gchar *)"text/uri-list", 0, 1 }, { (gchar *)"text/plain", 0, 2 },
                                     { (gchar *)"UTF8_STRING", 0, 2 } };
        gtk_drag_dest_set(_window, (GtkDestDefaults)0, entries, G_N_ELEMENTS(entries),
                          (GdkDragAction)(GDK_ACTION_COPY | GDK_ACTION_MOVE | GDK_ACTION_LINK));
        g_signal_connect(_window, "drag-motion", G_CALLBACK(ob_motion_cb), (__bridge void *)self);
        g_signal_connect(_window, "drag-drop", G_CALLBACK(ob_drop_cb), (__bridge void *)self);
        g_signal_connect(_window, "drag-data-received", G_CALLBACK(ob_received_cb), (__bridge void *)self);
        gtk_widget_show_all(_window);
        pump(30);
    }
    return self;
}
- (void)close {
    if (_window) gtk_widget_destroy(_window);
    _window = NULL;
    pump(5);
}
@end

/* The source on the left of a window, the destination of the application on the right of it, another program's window
   beside it */
@interface OBSetup : NSObject
@property (nonatomic, strong) OBSource *source;
@property (nonatomic, strong) OBDest *dest;
@property (nonatomic, strong) OBTarget *target;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, assign) GtkWidget *top;
@property (nonatomic, assign) int px, py;      /* a point on the source, in the toplevel */
@property (nonatomic, assign) int dx, dy;      /* a point on the destination view */
@property (nonatomic, assign) int tx, ty;      /* the middle of the other program's window */
@end
@implementation OBSetup
@end

/* nil when there is no real pointer */
static OBSetup *ob_setup(void) {
    [NSApplication sharedApplication];
    OBSetup *s = [[OBSetup alloc] init];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    s.source = [[OBSource alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    s.dest = [[OBDest alloc] initWithFrame:NSMakeRect(150, 0, 150, 200)];
    [root addSubview:s.source];
    [root addSubview:s.dest];
    [s.dest registerForDraggedTypes:@[ kItemsType, NSPasteboardTypeString ]];
    s.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                           styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    s.window.contentView = root;
    [s.window makeKeyAndOrderFront:nil];
    pump(30);
    s.top = [s.window _gtkWindowWidget];
    if (!_cr_gtk_test_real_pointer_available(s.top)) return nil;
    s.target = [[OBTarget alloc] initAtX:400 y:0];
    int x = 0, y = 0;
    gtk_widget_translate_coordinates([s.source _gtkWidget], s.top, 50, 40, &x, &y);
    s.px = x;
    s.py = y;
    gtk_widget_translate_coordinates([s.dest _gtkWidget], s.top, 60, 40, &x, &y);
    s.dx = x;
    s.dy = y;
    int ox = 0, oy = 0, wx = 0, wy = 0;
    gdk_window_get_origin(gtk_widget_get_window(s.top), &ox, &oy);
    gdk_window_get_origin(gtk_widget_get_window(s.target.window), &wx, &wy);
    s.tx = wx - ox + 100;
    s.ty = wy - oy + 100;
    return s;
}

static void ob_teardown(OBSetup *s) {
    [s.target close];
    [s.window orderOut:nil];
    pump(5);
}

/* The button goes down on the source and the pointer moves on: the session starts */
static BOOL ob_begin_drag(OBSetup *s) {
    _cr_gtk_test_real_move(s.top, s.px, s.py);
    if (!_cr_gtk_test_real_button(s.top, TRUE)) return NO;
    pump(10);
    _cr_gtk_test_real_move(s.top, s.px + 10, s.py + 10);
    pump_until(^BOOL { return s.source.began; });
    _cr_gtk_test_real_move(s.top, s.px + 30, s.py + 20);
    pump(5);
    return s.source.began;
}

static void ob_move_over(OBSetup *s, int x, int y) {
    _cr_gtk_test_real_move(s.top, x, y);
    pump(10);
    _cr_gtk_test_real_move(s.top, x + 2, y + 2);
    pump(10);
}

static void ob_drop(OBSetup *s) {
    _cr_gtk_test_real_button(s.top, FALSE);
    pump_until(^BOOL { return s.source.ended > 0; });
    pump(10);
}

/* The files go to another program: offered text/uri-list and COPY, nothing else, whatever the program asks for; it gets
   the URIs and a copy, the source ends with a copy, and the application's own view is not asked */
static void test_files_are_offered_to_another_program_as_copy_only(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.tx, s.ty);
    ASSERT_TRUE(s.target.motions > 0);
    ASSERT_EQ((long long)s.target.offered, (long long)GDK_ACTION_COPY);    /* not a move: the program must not move the files */
    ASSERT_EQ((long long)s.target.chose, (long long)GDK_ACTION_COPY);
    ASSERT_TRUE([s.target.targets containsObject:@"text/uri-list"]);
    ASSERT_TRUE(![s.target.targets containsObject:@"UTF8_STRING"]);        /* no text: the items have none */
    ob_drop(s);
    ASSERT_EQ(s.target.received, 1);
    ASSERT_STR_EQ([s.target.receivedTarget UTF8String], "text/uri-list");
    ASSERT_TRUE(same_strings(s.target.uris, expected_uris()));
    ASSERT_EQ((long long)s.target.action, (long long)GDK_ACTION_COPY);
    ASSERT_EQ(s.source.ended, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationCopy);
    ASSERT_EQ(s.dest.performed, 0);
    /* the source was asked for both contexts */
    ASSERT_TRUE([s.source.contexts containsObject:@(NSDraggingContextWithinApplication)]);
    ASSERT_TRUE([s.source.contexts containsObject:@(NSDraggingContextOutsideApplication)]);
    ob_teardown(s);
}

/* The drop on a view of the application is a move, as a list reorders: the view answers MOVE and sees a source
   mask which allows it, it gets the list's own data (no file URL replaced it), and the source ends with a move */
static void test_drop_in_the_application_is_still_a_move(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.dx, s.dy);
    ASSERT_EQ(s.dest.entered, 1);
    ASSERT_EQ(s.target.motions, 0);
    ob_drop(s);
    ASSERT_EQ(s.dest.performed, 1);
    ASSERT_EQ(s.dest.ended, 1); /* draggingEnded: follows the drop, as on Windows */
    ASSERT_TRUE((s.dest.lastMask & NSDragOperationMove) != 0);
    ASSERT_TRUE(s.dest.lastMask != NSDragOperationCopy);
    ASSERT_STR_EQ([s.dest.listData UTF8String], "list-items");
    ASSERT_EQ(s.source.ended, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationMove);
    ASSERT_EQ(s.target.received, 0);
    ob_teardown(s);
}

/* Holding Alt, the view answers a copy (as a list does): the mask is a copy and the session ends with a copy */
static void test_drop_in_the_application_with_alt_is_a_copy(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
#if CR_GTK == 3
    GdkDisplay *display = gtk_widget_get_display(s.top);
    GdkKeymapKey *keys = NULL;
    int n = 0;
    ASSERT_TRUE(gdk_keymap_get_entries_for_keyval(gdk_keymap_get_for_display(display), GDK_KEY_Alt_L, &keys, &n) && n > 0);
    guint keycode = keys[0].keycode;
    g_free(keys);
    _CRXTestFakeKeyFn fake = (_CRXTestFakeKeyFn)_cr_gtk_test_xtest_symbol("XTestFakeKeyEvent");
    ASSERT_TRUE(ob_begin_drag(s));
    fake(gdk_x11_display_get_xdisplay(display), keycode, 1, 0);
    gdk_display_sync(display);
    pump(10);
    ob_move_over(s, s.dx, s.dy);
    ob_drop(s);
    fake(gdk_x11_display_get_xdisplay(display), keycode, 0, 0);
    gdk_display_sync(display);
    ASSERT_EQ(s.dest.performed, 1);
    ASSERT_EQ((long long)s.dest.lastMask, (long long)NSDragOperationCopy);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationCopy);
#endif
    ob_teardown(s);
}

/* A view which copies by default and moves only when the mask is the generic one alone (a tab: the drop of
   rows on it copies, and moves with Command on macOS): the mask the view sees is a copy by default, and is the generic
   operation alone with Shift held (the GTK and Windows key for a move) and with Alt a copy again */
static void ob_tab_drop(int key /* 0 none, 1 Shift, 2 Alt */, NSDragOperation expectMask, NSDragOperation expectEnd) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    s.dest.tabStyle = YES;
#if CR_GTK == 3
    GdkDisplay *display = gtk_widget_get_display(s.top);
    guint keycode = 0;
    if (key) {
        GdkKeymapKey *keys = NULL;
        int n = 0;
        ASSERT_TRUE(gdk_keymap_get_entries_for_keyval(gdk_keymap_get_for_display(display),
                                                      key == 1 ? GDK_KEY_Shift_L : GDK_KEY_Alt_L, &keys, &n) && n > 0);
        keycode = keys[0].keycode;
        g_free(keys);
    }
    _CRXTestFakeKeyFn fake = (_CRXTestFakeKeyFn)_cr_gtk_test_xtest_symbol("XTestFakeKeyEvent");
    ASSERT_TRUE(ob_begin_drag(s));
    if (key) {
        fake(gdk_x11_display_get_xdisplay(display), keycode, 1, 0);
        gdk_display_sync(display);
        pump(10);
    }
    ob_move_over(s, s.dx, s.dy);
    ob_drop(s);
    if (key) {
        fake(gdk_x11_display_get_xdisplay(display), keycode, 0, 0);
        gdk_display_sync(display);
    }
    ASSERT_TRUE(s.dest.entered > 0);
    ASSERT_EQ(s.source.ended, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)expectEnd);
    ASSERT_EQ(s.dest.performed, 1);
    ASSERT_EQ((long long)s.dest.lastMask, (long long)expectMask);
    ASSERT_EQ((long long)s.source.endedOp, (long long)expectEnd);
#else
    (void)key; (void)expectMask; (void)expectEnd;
#endif
    ob_teardown(s);
}

static void test_tab_style_drop_copies_by_default(void) {
    ob_tab_drop(0, NSDragOperationCopy, NSDragOperationCopy); /* the view answered a copy, so the mask is a copy */
}

static void test_tab_style_drop_moves_with_shift(void) {
    ob_tab_drop(1, NSDragOperationGeneric, NSDragOperationGeneric);
}

static void test_tab_style_drop_copies_with_alt(void) {
    ob_tab_drop(2, NSDragOperationCopy, NSDragOperationCopy);
}

/* The drag stops where the pointer is: with Escape, or with the release of the button. Waits for the end of the session
   and for the icon, which slides back after a cancel and is in the way of the next drag. */
static void ob_stop(OBSetup *s, BOOL escape) {
    if (escape) _cr_gtk_test_real_escape(s.top);
    else _cr_gtk_test_real_button(s.top, FALSE);
    pump_until(^BOOL { return s.source.ended > 0; });
    if (escape) _cr_gtk_test_real_button(s.top, FALSE);
    pump(10);
    pump_until(^BOOL { return !_cr_gtk_test_drag_icon_shown(); });
}

/* Escape: the source ends with no operation and nobody got anything */
static void test_cancelled_drag_ends_with_no_operation(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.tx, s.ty);
    ASSERT_TRUE(s.target.motions > 0);
    ob_stop(s, YES);
    ASSERT_TRUE(!_cr_gtk_test_drag_icon_shown());
    ASSERT_EQ(s.source.ended, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationNone);
    ASSERT_EQ(s.target.received, 0);
    ASSERT_EQ(s.dest.performed, 0);
    ob_teardown(s);
}

/* A drag which stops right after the pointer came over the view, before the source has the view's answer: whatever the
   view has heard of the drag, it hears that it is over (an exit, or the end of the drop). The main loop runs a few
   events between the move and the stop, more every time, so that the stop falls between all the steps. */
static void test_drag_stopped_before_the_answer_leaves_the_view(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    int entries = 0;
    for (int round = 0; round < 12; round++) {
        s.source.began = NO;
        s.source.ended = 0;
        s.dest.entered = s.dest.exited = s.dest.ended = 0;
        ASSERT_TRUE(ob_begin_drag(s));
        _cr_gtk_test_real_move(s.top, s.dx, s.dy);
        for (int i = 0; i < round / 2; i++) g_main_context_iteration(NULL, FALSE);
        ob_stop(s, round % 2 == 0);
        ASSERT_EQ(s.source.ended, 1);
        ASSERT_EQ(s.dest.exited + s.dest.ended, s.dest.entered);
        entries += s.dest.entered;
    }
    ASSERT_TRUE(entries > 0);
    ob_teardown(s);
}

/* A view which answers no operation has had draggingEntered: all the same, so it gets draggingExited: when the drag
   is cancelled, when the button is released over it and when the pointer goes to another window */
static void test_view_which_refuses_a_drag_is_left(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    s.dest.refuses = YES;
    for (int how = 0; how < 3; how++) {
        s.source.began = NO;
        s.source.ended = 0;
        s.dest.entered = s.dest.exited = s.dest.ended = 0;
        ASSERT_TRUE(ob_begin_drag(s));
        ob_move_over(s, s.dx, s.dy);
        ASSERT_EQ(s.dest.entered, 1);
        ASSERT_EQ(s.dest.exited, 0);
        if (how == 2) {
            ob_move_over(s, s.tx, s.ty);
            ASSERT_EQ(s.dest.exited, 1);
        }
        ob_stop(s, how != 1);
        ASSERT_EQ(s.source.ended, 1);
        ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationNone);
        ASSERT_EQ(s.dest.entered, 1);
        ASSERT_EQ(s.dest.exited, 1);
        ASSERT_EQ(s.dest.performed, 0);
    }
    ob_teardown(s);
}

/* A view without draggingUpdated: answered "no operation" when the drag entered it: that stays its answer while the
   pointer moves over it, so the release of the button is no drop */
static void test_refusal_on_entry_stays_without_dragging_updated(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    s.dest.refuses = YES;
    s.dest.enteredOnly = YES;
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.dx, s.dy);
    ob_move_over(s, s.dx + 10, s.dy + 10);
    ob_stop(s, NO);
    ASSERT_EQ(s.dest.entered, 1);
    ASSERT_EQ(s.dest.updated, 0);
    ASSERT_EQ(s.dest.performed, 0);
    ASSERT_EQ(s.dest.exited, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationNone);
    ob_teardown(s);
}

/* A view with neither draggingEntered: nor draggingUpdated: takes no drag, at the first motion and later, as measured on
   macOS (NSView's own draggingEntered: answers "no operation") */
static void test_view_without_an_answer_takes_no_drag(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    s.dest.performOnly = YES;
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.dx, s.dy);
    ob_move_over(s, s.dx + 10, s.dy + 10);
    ob_stop(s, NO);
    ASSERT_EQ(s.dest.performed, 0);
    ASSERT_EQ(s.dest.exited, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationNone);
    ob_teardown(s);
}

static GdkDragContext *g_ob_context;
static gboolean ob_context_hook(GSignalInvocationHint *hint, guint n, const GValue *values, gpointer data) {
    (void)hint; (void)data;
    if (n > 1) g_ob_context = g_value_get_object(&values[1]);
    return TRUE;
}

/* A drop which comes although the last answer of the view was "no operation" (the source had not seen the answer, or
   does not care) is not performed: the view is left, and the drag ends with no operation */
static void test_drop_after_a_refusal_is_not_performed(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    guint signal = g_signal_lookup("drag-motion", GTK_TYPE_WIDGET);
    g_ob_context = NULL;
    gulong hook = g_signal_add_emission_hook(signal, 0, ob_context_hook, NULL, NULL);
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.dx, s.dy);
    s.dest.refuses = YES; /* it took the drag at first */
    ob_move_over(s, s.dx + 10, s.dy + 10);
    g_signal_remove_emission_hook(signal, hook);
    ASSERT_TRUE(g_ob_context != NULL);
    gboolean handled = FALSE;
    g_signal_emit_by_name(s.top, "drag-drop", g_ob_context, s.dx + 10, s.dy + 10, (guint)GDK_CURRENT_TIME, &handled);
    g_ob_context = NULL;
    pump(20);
    ob_stop(s, NO);
    ASSERT_TRUE(handled);
    ASSERT_EQ(s.dest.entered, 1);
    ASSERT_EQ(s.dest.performed, 0);
    ASSERT_EQ(s.dest.exited, 1);
    ASSERT_EQ(s.source.ended, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationNone);
    ob_teardown(s);
}

/* --- Drops of another program: its window (OBTarget's) is the source, a plain GTK drag which is no dragging session --- */

typedef NS_ENUM(int, OBWhile) { /* what happens between the drop and its data, with turns of the main loop */
    OBWhileNothing,
    OBWhileLeave,    /* drag-leave, as GTK sends it on Wayland, where the compositor ends every drop with a leave */
    OBWhileNewDrag,  /* the motion of another drag */
};

typedef struct {
    GtkWidget *dest;
    OBWhile during;
    BOOL unreadable;     /* the source has no data after all */
    int asked, ended, failed;
} OBForeign;

static void ob_foreign_get_cb(GtkWidget *w, GdkDragContext *ctx, GtkSelectionData *sel, guint info, guint time, gpointer data) {
    (void)w; (void)ctx; (void)info;
    OBForeign *f = data;
    f->asked++;
    if (f->during == OBWhileLeave) {
        g_signal_emit_by_name(f->dest, "drag-leave", g_ob_context, time);
    } else if (f->during == OBWhileNewDrag) {
        GdkDragContext *other = gdk_drag_begin(gtk_widget_get_window(w), NULL);
        gboolean taken = FALSE;
        g_signal_emit_by_name(f->dest, "drag-motion", other, 1, 1, time, &taken);
        g_object_unref(other);
    }
    pump(5);
    if (f->unreadable) return;
    gchar *uris[] = { (gchar *)"file:///tmp/ob%20one.mp3", (gchar *)"file:///tmp/ob%20two.flac", NULL };
    if (!gtk_selection_data_set_uris(sel, uris)) gtk_selection_data_set_text(sel, "foreign text", -1);
}

static void ob_foreign_end_cb(GtkWidget *w, GdkDragContext *ctx, gpointer data) {
    (void)w; (void)ctx;
    ((OBForeign *)data)->ended++;
}

static gboolean ob_foreign_failed_cb(GtkWidget *w, GdkDragContext *ctx, GtkDragResult result, gpointer data) {
    (void)w; (void)ctx; (void)result;
    ((OBForeign *)data)->failed++;
    return TRUE; /* no animation */
}

/* Drags from the other program's window over the view, and leaves the button down there */
static BOOL ob_foreign_drag(OBSetup *s, OBForeign *f, const char *target) {
    f->dest = s.top;
    [s.dest registerForDraggedTypes:@[ NSFilenamesPboardType, NSPasteboardTypeString ]];
    GtkTargetEntry entry = { (gchar *)target, 0, 1 };
    gtk_drag_source_set(s.target.window, GDK_BUTTON1_MASK, &entry, 1, GDK_ACTION_COPY);
    g_signal_connect(s.target.window, "drag-data-get", G_CALLBACK(ob_foreign_get_cb), f);
    g_signal_connect(s.target.window, "drag-end", G_CALLBACK(ob_foreign_end_cb), f);
    g_signal_connect(s.target.window, "drag-failed", G_CALLBACK(ob_foreign_failed_cb), f);
    guint signal = g_signal_lookup("drag-motion", GTK_TYPE_WIDGET);
    g_ob_context = NULL;
    gulong hook = g_signal_add_emission_hook(signal, 0, ob_context_hook, NULL, NULL);
    _cr_gtk_test_real_move(s.top, s.tx, s.ty);
    pump(5);
    if (!_cr_gtk_test_real_button(s.top, TRUE)) return NO;
    pump(10);
    ob_move_over(s, s.tx + 20, s.ty + 20);
    ob_move_over(s, s.dx, s.dy);
    g_signal_remove_emission_hook(signal, hook);
    return s.dest.entered == 1 && g_ob_context != NULL;
}

static void ob_foreign_drop(OBSetup *s, OBForeign *f) {
    _cr_gtk_test_real_button(s.top, FALSE);
    pump_until(^BOOL { return f->ended > 0; });
    pump(10);
    g_ob_context = NULL;
}

static void ob_check_foreign_files(OBWhile during) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    OBForeign f = { .during = during };
    ASSERT_TRUE(ob_foreign_drag(s, &f, "text/uri-list"));
    ob_foreign_drop(s, &f);
    ASSERT_EQ(f.asked, 1);
    ASSERT_EQ(s.dest.performed, 1);
    ASSERT_TRUE(same_strings(s.dest.paths, @[ @"/tmp/ob one.mp3", @"/tmp/ob two.flac" ]));
    ASSERT_EQ(s.dest.exited, 0);
    ASSERT_EQ(s.dest.ended, 1);
    ASSERT_EQ(f.ended, 1);  /* the source was told that the drop is finished, */
    ASSERT_EQ(f.failed, 0); /* and that it was taken */
    ob_teardown(s);
}

/* GTK sends drag-leave before drag-drop: the view isn't left, it gets the files */
static void test_files_of_another_program_are_dropped(void) {
    ob_check_foreign_files(OBWhileNothing);
}

/* A drag-leave after the drop, while the data is on its way, takes nothing from the drop */
static void test_leave_after_the_drop_keeps_the_drop(void) {
    ob_check_foreign_files(OBWhileLeave);
}

/* The view is left, and the source hears of it, when the data can't be read */
static void test_drop_without_readable_data_leaves_the_view(void) {
    for (int leave = 0; leave < 2; leave++) {
        OBSetup *s = ob_setup();
        if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
        OBForeign f = { .during = leave ? OBWhileLeave : OBWhileNothing, .unreadable = YES };
        ASSERT_TRUE(ob_foreign_drag(s, &f, "text/uri-list"));
        ob_foreign_drop(s, &f);
        ASSERT_EQ(f.asked, 1);
        ASSERT_EQ(s.dest.performed, 0);
        ASSERT_EQ(s.dest.exited, 1);
        ASSERT_EQ(f.ended, 1);
        ob_teardown(s);
    }
}

/* Another drag comes over the window before the data of the drop: that drop is given up, for the view and the source */
static void test_new_drag_gives_up_a_drop_without_data(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    OBForeign f = { .during = OBWhileNewDrag };
    ASSERT_TRUE(ob_foreign_drag(s, &f, "text/uri-list"));
    ob_foreign_drop(s, &f);
    ASSERT_EQ(s.dest.performed, 0);
    ASSERT_EQ(s.dest.exited, 1);
    ASSERT_EQ(f.ended, 1);
    ob_teardown(s);
}

/* Text under a name which isn't in the window's own list of targets: GTK gives the data only for targets in that list */
static void test_text_target_outside_of_the_list_is_dropped(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    OBForeign f = { .during = OBWhileNothing };
    ASSERT_TRUE(ob_foreign_drag(s, &f, "STRING"));
    ob_foreign_drop(s, &f);
    ASSERT_EQ(f.asked, 1);
    ASSERT_EQ(s.dest.performed, 1);
    ASSERT_STR_EQ([s.dest.text UTF8String], "foreign text");
    ASSERT_EQ(f.ended, 1);
    ASSERT_EQ(f.failed, 0);
    ob_teardown(s);
}

/* Text only: offered as text with what the source allows outside of the application (copy), no URIs */
static void test_text_is_offered_as_text(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    s.source.files = NO;
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.tx, s.ty);
    ASSERT_TRUE([s.target.targets containsObject:@"UTF8_STRING"]);
    ASSERT_TRUE(![s.target.targets containsObject:@"text/uri-list"]);
    ASSERT_EQ((long long)s.target.offered, (long long)GDK_ACTION_COPY);
    ob_drop(s);
    ASSERT_EQ(s.target.received, 1);
    ASSERT_TRUE(s.target.uris == nil);
    ASSERT_STR_EQ([s.target.text UTF8String], "dragged text");
    ASSERT_EQ((long long)s.target.action, (long long)GDK_ACTION_COPY);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationCopy);
    ob_teardown(s);
}

/* A source which allows nothing outside of the application offers nothing to another program: no URI target, the drop
   there fails and the source ends with no operation; the application's own view still takes the drag */
static void test_nothing_is_offered_when_the_source_allows_nothing_outside(void) {
    OBSetup *s = ob_setup();
    if (!s) SKIP_TEST("needs a real pointer (GTK 3 on X11)");
    s.source.outsideMask = NSDragOperationNone;
    ASSERT_TRUE(ob_begin_drag(s));
    ob_move_over(s, s.tx, s.ty);
    ASSERT_TRUE(![s.target.targets containsObject:@"text/uri-list"]);
    ob_drop(s);
    ASSERT_EQ(s.target.received, 0);
    ASSERT_EQ(s.source.ended, 1);
    ASSERT_EQ((long long)s.source.endedOp, (long long)NSDragOperationNone);
    ob_teardown(s);

    OBSetup *t = ob_setup();
    ASSERT_TRUE(t != nil);
    t.source.outsideMask = NSDragOperationNone;
    ASSERT_TRUE(ob_begin_drag(t));
    ob_move_over(t, t.dx, t.dy);
    ob_drop(t);
    ASSERT_EQ(t.dest.performed, 1);
    ASSERT_EQ((long long)t.source.endedOp, (long long)NSDragOperationMove);
    ob_teardown(t);
}
#else /* GTK 4 */

static NSDraggingSession *ob_session(void) {
    return [[NSDraggingSession alloc] init];
}

static NSArray<NSDraggingItem *> *ob_file_items(void) {
    NSPasteboardItem *first = [[NSPasteboardItem alloc] init];
    [first setData:[@"list-items" dataUsingEncoding:NSUTF8StringEncoding] forType:kItemsType];
    [first setString:kFirstURI forType:NSPasteboardTypeFileURL];
    return @[ [[NSDraggingItem alloc] initWithPasteboardWriter:first],
              [[NSDraggingItem alloc] initWithPasteboardWriter:[NSURL fileURLWithPath:@"/tmp/ob two.flac"]] ];
}

/* The provider of a drag with files gives the file list (as text/uri-list for other programs), the actions are COPY
   only and the drag is restricted (this process's destinations get the source's mask) */
static void test_gtk4_files_are_offered_as_a_file_list_with_copy_only(void) {
    OBSource *source = [[OBSource alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    GdkDragAction actions = (GdkDragAction)0;
    NSDragOperation within = NSDragOperationNone;
    BOOL restricted = NO;
    GdkContentProvider *p = _CRDragContentProvider(ob_file_items(), source, ob_session(), &actions, &within, &restricted);
    ASSERT_TRUE(p != NULL);
    ASSERT_EQ((long long)actions, (long long)GDK_ACTION_COPY);
    ASSERT_TRUE(restricted);
    ASSERT_TRUE((within & NSDragOperationMove) != 0);
    GdkContentFormats *formats = gdk_content_provider_ref_formats(p);
    ASSERT_TRUE(gdk_content_formats_contain_gtype(formats, GDK_TYPE_FILE_LIST));
    GdkContentFormats *serial = gdk_content_formats_union_serialize_mime_types(gdk_content_formats_ref(formats));
    ASSERT_TRUE(gdk_content_formats_contain_mime_type(serial, "text/uri-list"));
    gdk_content_formats_unref(serial);
    gdk_content_formats_unref(formats);

    GValue value = G_VALUE_INIT;
    g_value_init(&value, GDK_TYPE_FILE_LIST);
    GError *error = NULL;
    ASSERT_TRUE(gdk_content_provider_get_value(p, &value, &error));
    GdkFileList *list = g_value_get_boxed(&value);
    GSList *files = list ? gdk_file_list_get_files(list) : NULL;
    NSMutableArray *uris = [NSMutableArray array];
    for (GSList *l = files; l; l = l->next) {
        char *uri = g_file_get_uri(G_FILE(l->data));
        [uris addObject:[NSString stringWithUTF8String:uri]];
        g_free(uri);
    }
    g_slist_free(files);
    g_value_unset(&value);
    ASSERT_TRUE(same_strings(uris, expected_uris()));
    g_object_unref(p);
}

/* Text only: a string with what the source allows outside of the application */
static void test_gtk4_text_is_offered_as_a_string(void) {
    OBSource *source = [[OBSource alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:(id<NSPasteboardWriting>)@"dragged text"];
    GdkDragAction actions = (GdkDragAction)0;
    NSDragOperation within = NSDragOperationNone;
    BOOL restricted = NO;
    GdkContentProvider *p = _CRDragContentProvider(@[ item ], source, ob_session(), &actions, &within, &restricted);
    ASSERT_EQ((long long)actions, (long long)GDK_ACTION_COPY);
    GdkContentFormats *formats = gdk_content_provider_ref_formats(p);
    ASSERT_TRUE(gdk_content_formats_contain_gtype(formats, G_TYPE_STRING));
    ASSERT_TRUE(!gdk_content_formats_contain_gtype(formats, GDK_TYPE_FILE_LIST));
    gdk_content_formats_unref(formats);
    GValue value = G_VALUE_INIT;
    g_value_init(&value, G_TYPE_STRING);
    GError *error = NULL;
    ASSERT_TRUE(gdk_content_provider_get_value(p, &value, &error));
    ASSERT_STR_EQ(g_value_get_string(&value), "dragged text");
    g_value_unset(&value);
    g_object_unref(p);
}

/* A source which allows no copying outside of the application offers no file list, but the files stay on the pasteboard
   for this process: the marker, the source's own actions, not restricted */
static void test_gtk4_nothing_is_offered_outside_when_the_source_forbids_it(void) {
    OBSource *source = [[OBSource alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    source.outsideMask = NSDragOperationNone;
    GdkDragAction actions = (GdkDragAction)0;
    NSDragOperation within = NSDragOperationNone;
    BOOL restricted = YES;
    GdkContentProvider *p = _CRDragContentProvider(ob_file_items(), source, ob_session(), &actions, &within, &restricted);
    ASSERT_EQ((long long)actions, (long long)(GDK_ACTION_COPY | GDK_ACTION_MOVE));
    ASSERT_TRUE(!restricted);
    GdkContentFormats *formats = gdk_content_provider_ref_formats(p);
    ASSERT_TRUE(!gdk_content_formats_contain_gtype(formats, GDK_TYPE_FILE_LIST));
    ASSERT_TRUE(gdk_content_formats_contain_gtype(formats, G_TYPE_STRING)); /* the marker */
    gdk_content_formats_unref(formats);
    g_object_unref(p);
}

/* A source which does not implement the mask method allows copying outside of the application and copy and move within */
static void test_gtk4_source_without_a_mask_method_offers_copy_outside(void) {
    NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    ASSERT_EQ((long long)_CRDragSourceMask(plain, ob_session(), NSDraggingContextOutsideApplication), (long long)NSDragOperationCopy);
    ASSERT_EQ((long long)_CRDragSourceMask(plain, ob_session(), NSDraggingContextWithinApplication),
              (long long)(NSDragOperationCopy | NSDragOperationMove));
}
#endif

void run_outbound_drag_tests(void) {
#if CR_GTK == 3
    RUN_TEST(test_files_are_offered_to_another_program_as_copy_only);
    RUN_TEST(test_drop_in_the_application_is_still_a_move);
    RUN_TEST(test_drop_in_the_application_with_alt_is_a_copy);
    RUN_TEST(test_tab_style_drop_copies_by_default);
    RUN_TEST(test_tab_style_drop_moves_with_shift);
    RUN_TEST(test_tab_style_drop_copies_with_alt);
    RUN_TEST(test_cancelled_drag_ends_with_no_operation);
    RUN_TEST(test_drag_stopped_before_the_answer_leaves_the_view);
    RUN_TEST(test_view_which_refuses_a_drag_is_left);
    RUN_TEST(test_refusal_on_entry_stays_without_dragging_updated);
    RUN_TEST(test_view_without_an_answer_takes_no_drag);
    RUN_TEST(test_drop_after_a_refusal_is_not_performed);
    RUN_TEST(test_files_of_another_program_are_dropped);
    RUN_TEST(test_leave_after_the_drop_keeps_the_drop);
    RUN_TEST(test_drop_without_readable_data_leaves_the_view);
    RUN_TEST(test_new_drag_gives_up_a_drop_without_data);
    RUN_TEST(test_text_target_outside_of_the_list_is_dropped);
    RUN_TEST(test_text_is_offered_as_text);
    RUN_TEST(test_nothing_is_offered_when_the_source_allows_nothing_outside);
#else
    RUN_TEST(test_gtk4_files_are_offered_as_a_file_list_with_copy_only);
    RUN_TEST(test_gtk4_text_is_offered_as_a_string);
    RUN_TEST(test_gtk4_nothing_is_offered_outside_when_the_source_forbids_it);
    RUN_TEST(test_gtk4_source_without_a_mask_method_offers_copy_outside);
#endif
}
