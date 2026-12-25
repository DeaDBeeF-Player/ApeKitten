/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The mouse buttons other than the left one, and the modifier keys. Suite "otherevents" (--suite=otherevents):
 *  - the middle button (GDK 2, buttonNumber 2) and the side buttons (GDK 8 and 9, buttonNumber 3 and 4) give
 *    otherMouseDown:, otherMouseDragged: and otherMouseUp: (not mouseDown:), the right button gives rightMouseDragged:
 *    besides rightMouseDown: and rightMouseUp:; an event nobody takes goes up the responder chain and is reported
 *    as not taken;
 *  - a modifier key pressed or released alone gives flagsChanged: to the first responder of the window, with the
 *    modifier flags as they are after the key, the key code and the NSEventTypeFlagsChanged type; no keyDown: or
 *    keyUp: for it; local monitors for NSEventMaskFlagsChanged see it first; Caps Lock toggles;
 *  - +[NSEvent modifierFlags] is the keyboard's state (GTK 3 with a real key, through XTEST).
 * GTK 3 drives the real input router with GDK events. GTK 4 tests cannot give a controller a button number (a
 * synthetic "pressed" has none), so the buttons are given to the functions the controllers call (_CRViewMouseDown),
 * and the pointer motion with a button down and the keys go through the controllers' signals.
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(5000);
    }
}

@interface NSView (OtherEventsTest)
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y;
@end

/* A view which records the events of the other buttons and of the modifier keys */
@interface OEView : NSView
@property (nonatomic, assign) int downs, otherDowns, otherDrags, otherUps, rightDowns, rightDrags, rightUps;
@property (nonatomic, assign) int flagsEvents, keyDowns, keyUps;
@property (nonatomic, assign) NSInteger lastButton;
@property (nonatomic, assign) NSEventType lastType;
@property (nonatomic, assign) double lastDX, lastDY;
@property (nonatomic, assign) NSEventModifierFlags lastFlags;
@property (nonatomic, assign) unsigned short lastKeyCode;
@property (nonatomic, assign) BOOL takesOther;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *flagsSeen;
@end

@implementation OEView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _takesOther = YES;
        _flagsSeen = [NSMutableArray array];
    }
    return self;
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)mouseDown:(NSEvent *)event { (void)event; _downs++; }
- (void)otherMouseDown:(NSEvent *)event {
    if (!_takesOther) { [super otherMouseDown:event]; return; }
    _otherDowns++;
    _lastButton = event.buttonNumber;
    _lastType = event.type;
    _lastFlags = event.modifierFlags;
}
- (void)otherMouseDragged:(NSEvent *)event {
    _otherDrags++;
    _lastButton = event.buttonNumber;
    _lastType = event.type;
    _lastDX = event.deltaX;
    _lastDY = event.deltaY;
}
- (void)otherMouseUp:(NSEvent *)event {
    _otherUps++;
    _lastButton = event.buttonNumber;
    _lastType = event.type;
}
- (void)rightMouseDown:(NSEvent *)event { (void)event; _rightDowns++; }
- (void)rightMouseDragged:(NSEvent *)event {
    _rightDrags++;
    _lastButton = event.buttonNumber;
    _lastType = event.type;
}
- (void)rightMouseUp:(NSEvent *)event { (void)event; _rightUps++; }
- (void)flagsChanged:(NSEvent *)event {
    _flagsEvents++;
    _lastType = event.type;
    _lastFlags = event.modifierFlags;
    _lastKeyCode = event.keyCode;
    [_flagsSeen addObject:@(event.modifierFlags)];
}
- (void)keyDown:(NSEvent *)event { _keyDowns++; [super keyDown:event]; }
- (void)keyUp:(NSEvent *)event { _keyUps++; [super keyUp:event]; }
@end

/* A view with no handler for the other buttons: its superview gets them */
@interface OEPlain : NSView
@end
@implementation OEPlain
@end

static NSWindow *make_window(NSView *content) {
    [NSApplication sharedApplication];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump(30);
    return win;
}

/* --- Buttons --- */

static void button_press(OEView *view, guint btn) {
#if CR_GTK == 3
    _cr_gtk_test_advance_time(2000);
    _cr_gtk_test_press([view _gtkWidget], 20, 20, btn, 1, 0);
#else
    _CRViewMouseDown(view, btn, 1, 0, [view _windowPointFromGtkX:20 y:20]);
#endif
}

static void button_drag_to(OEView *view, guint btn, double x, double y) {
    GtkWidget *lw = [view _gtkWidget];
    guint state = btn == 2 ? GDK_BUTTON2_MASK : btn == 3 ? GDK_BUTTON3_MASK : 0; /* GDK 3 has no bit for 8 and 9 */
    _cr_gtk_test_motion(lw, x, y, state);
}

static void button_release(OEView *view, guint btn) {
#if CR_GTK == 3
    _cr_gtk_test_release([view _gtkWidget], 20, 20, btn, 0);
#else
    _CRViewMouseUp(view, btn, 1, 0, [view _windowPointFromGtkX:20 y:20]);
#endif
}

/* The middle button and the side ones: otherMouseDown:, a drag, otherMouseUp:, with AppKit's numbers */
static void test_other_buttons_give_other_mouse_events(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    const guint gdk[] = { 2, 8, 9 };
    const NSInteger numbers[] = { 2, 3, 4 };
    for (int i = 0; i < 3; i++) {
        int downs = view.otherDowns, drags = view.otherDrags, ups = view.otherUps;
        button_press(view, gdk[i]);
        ASSERT_EQ(view.otherDowns, downs + 1);
        ASSERT_EQ((long long)view.lastType, (long long)NSEventTypeOtherMouseDown);
        ASSERT_EQ(view.lastButton, numbers[i]);
        ASSERT_EQ(view.downs, 0); /* mouseDown: is the left button's */
        ASSERT_TRUE(([NSEvent pressedMouseButtons] & ((NSUInteger)1 << numbers[i])) != 0);
        button_drag_to(view, gdk[i], 30, 26);
        ASSERT_EQ(view.otherDrags, drags + 1);
        ASSERT_EQ((long long)view.lastType, (long long)NSEventTypeOtherMouseDragged);
        ASSERT_EQ(view.lastButton, numbers[i]);
        ASSERT_DOUBLE_EQ(view.lastDX, 10, 0.5);
        ASSERT_DOUBLE_EQ(view.lastDY, 6, 0.5);
        button_drag_to(view, gdk[i], 35, 30);
        ASSERT_EQ(view.otherDrags, drags + 2);
        ASSERT_DOUBLE_EQ(view.lastDX, 5, 0.5);
        button_release(view, gdk[i]);
        ASSERT_EQ(view.otherUps, ups + 1);
        ASSERT_EQ((long long)view.lastType, (long long)NSEventTypeOtherMouseUp);
        ASSERT_EQ(view.lastButton, numbers[i]);
        ASSERT_TRUE(([NSEvent pressedMouseButtons] & ((NSUInteger)1 << numbers[i])) == 0);
        /* the drag is over with the release: the pointer moving on is no drag */
        button_drag_to(view, gdk[i], 50, 50);
        ASSERT_EQ(view.otherDrags, drags + 2);
    }
    ASSERT_EQ(view.downs, 0);
    [window orderOut:nil];
}

/* The right button drags as well, and the left button's own events are not touched by the other ones */
static void test_right_button_gives_right_mouse_dragged(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    button_press(view, 3);
    ASSERT_EQ(view.rightDowns, 1);
    button_drag_to(view, 3, 30, 26);
    ASSERT_EQ(view.rightDrags, 1);
    ASSERT_EQ((long long)view.lastType, (long long)NSEventTypeRightMouseDragged);
    ASSERT_EQ(view.lastButton, 1);
    button_release(view, 3);
    ASSERT_EQ(view.rightUps, 1);
    ASSERT_EQ(view.otherDowns, 0);
    ASSERT_EQ(view.otherDrags, 0);
    ASSERT_EQ(view.downs, 0);
    [window orderOut:nil];
}

/* An event nobody took goes up the responder chain: the subview passes it on, the superview takes it; with no
   taker the press is reported as not taken (GTK 3 then leaves it to the native widgets below) */
static void test_other_mouse_goes_up_the_responder_chain(void) {
    OEView *parent = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    OEPlain *child = [[OEPlain alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [parent addSubview:child];
    NSWindow *window = make_window(parent);
    BOOL taken = _CRViewMouseDown(child, 2, 1, 0, NSMakePoint(10, 10));
    ASSERT_TRUE(taken);
    ASSERT_EQ(parent.otherDowns, 1);
    _CRViewMouseUp(child, 2, 1, 0, NSMakePoint(10, 10));
    ASSERT_EQ(parent.otherUps, 1);
    parent.takesOther = NO;
    taken = _CRViewMouseDown(child, 2, 1, 0, NSMakePoint(10, 10));
    ASSERT_TRUE(!taken);
    ASSERT_EQ(parent.otherDowns, 1);
    _CRViewMouseUp(child, 2, 1, 0, NSMakePoint(10, 10));
    [window orderOut:nil];
}

/* --- Modifier keys --- */

#if CR_GTK == 4
typedef struct { guint keyval, keycode, state; BOOL press; } OEKey;

static void oe_key_cb(GObject *c, gpointer data) {
    OEKey *k = data;
    if (!GTK_IS_EVENT_CONTROLLER_KEY(c)) return;
    if (k->press) {
        gboolean handled = FALSE;
        g_signal_emit_by_name(c, "key-pressed", k->keyval, k->keycode, k->state, &handled);
    } else {
        g_signal_emit_by_name(c, "key-released", k->keyval, k->keycode, k->state);
    }
}
#endif

/* A key goes down or up for the toplevel (state: the modifiers held before it) */
static void send_key(NSWindow *window, guint keyval, guint keycode, BOOL press, guint state) {
    GtkWidget *top = [window _gtkWindowWidget];
#if CR_GTK == 3
    (void)keycode;
    _cr_gtk_test_send_key(top, press ? GDK_KEY_PRESS : GDK_KEY_RELEASE, keyval, state);
#else
    OEKey k = { keyval, keycode, state, press };
    _cr_gtk_test_foreach_controller(top, oe_key_cb, &k);
#endif
}

/* Shift, Control, Alt and Super alone: flagsChanged: on the way down with the key's flag added to the ones held, and on
   the way up with it taken away; the key code is the key's */
static void test_modifier_keys_give_flags_changed(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    [window makeFirstResponder:view];
    pump(5);
    ASSERT_TRUE(window.firstResponder == view);

    send_key(window, GDK_KEY_Shift_L, 50, YES, 0);
    ASSERT_EQ(view.flagsEvents, 1);
    ASSERT_EQ((long long)view.lastType, (long long)NSEventTypeFlagsChanged);
    ASSERT_EQ((long long)view.lastFlags, (long long)NSEventModifierFlagShift);
    ASSERT_EQ(view.lastKeyCode, 0x38); /* kVK_Shift */
    send_key(window, GDK_KEY_Shift_L, 50, NO, GDK_SHIFT_MASK);
    ASSERT_EQ(view.flagsEvents, 2);
    ASSERT_EQ((long long)view.lastFlags, 0);

    /* each modifier on its own, and on top of another one which is held */
    struct { guint keyval; guint keycode; guint held; NSEventModifierFlags flag, heldFlag; unsigned macCode; } cases[] = {
        { GDK_KEY_Control_L, 37, 0, NSEventModifierFlagControl, 0, 0x3B },
        { GDK_KEY_Control_R, 105, 0, NSEventModifierFlagControl, 0, 0x3E },
        { GDK_KEY_Alt_L, 64, 0, NSEventModifierFlagOption, 0, 0x3A },
        { GDK_KEY_Alt_R, 108, 0, NSEventModifierFlagOption, 0, 0x3D },
        { GDK_KEY_ISO_Level3_Shift, 92, 0, NSEventModifierFlagOption, 0, 0x3A },
        { GDK_KEY_Super_L, 133, 0, NSEventModifierFlagCommand, 0, 0x37 },
        { GDK_KEY_Shift_R, 62, GDK_CONTROL_MASK, NSEventModifierFlagShift, NSEventModifierFlagControl, 0x3C },
        { GDK_KEY_Super_R, 134, GDK_SHIFT_MASK | GDK_ALT_MASK, NSEventModifierFlagCommand,
          NSEventModifierFlagShift | NSEventModifierFlagOption, 0x36 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        int before = view.flagsEvents;
        send_key(window, cases[i].keyval, cases[i].keycode, YES, cases[i].held);
        ASSERT_EQ(view.flagsEvents, before + 1);
        ASSERT_EQ((long long)view.lastFlags, (long long)(cases[i].flag | cases[i].heldFlag));
        ASSERT_EQ(view.lastKeyCode, cases[i].macCode);
        send_key(window, cases[i].keyval, cases[i].keycode, NO, cases[i].held | (cases[i].flag == NSEventModifierFlagShift ? GDK_SHIFT_MASK :
                 cases[i].flag == NSEventModifierFlagControl ? GDK_CONTROL_MASK : cases[i].flag == NSEventModifierFlagOption ? GDK_ALT_MASK : GDK_SUPER_MASK));
        ASSERT_EQ(view.flagsEvents, before + 2);
        ASSERT_EQ((long long)view.lastFlags, (long long)cases[i].heldFlag);
    }
    /* a modifier key is no key down or key up */
    ASSERT_EQ(view.keyDowns, 0);
    ASSERT_EQ(view.keyUps, 0);
    [window orderOut:nil];
}

/* Caps Lock toggles: the press is the change, the release is none */
static void test_caps_lock_gives_flags_changed(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    [window makeFirstResponder:view];
    pump(5);
    send_key(window, GDK_KEY_Caps_Lock, 66, YES, 0);
    ASSERT_EQ(view.flagsEvents, 1);
    ASSERT_EQ((long long)view.lastFlags, (long long)NSEventModifierFlagCapsLock);
    send_key(window, GDK_KEY_Caps_Lock, 66, NO, GDK_LOCK_MASK);
    ASSERT_EQ(view.flagsEvents, 1);
    send_key(window, GDK_KEY_Caps_Lock, 66, YES, GDK_LOCK_MASK);
    ASSERT_EQ(view.flagsEvents, 2);
    ASSERT_EQ((long long)view.lastFlags, 0);
    /* the lock is part of the flags of the other events while it is on */
    ASSERT_TRUE((_CRModifierFlagsFromGdk(GDK_LOCK_MASK | GDK_SHIFT_MASK) & NSEventModifierFlagCapsLock) != 0);
    [window orderOut:nil];
}

/* A key which is not a modifier is a key down as before; the modifier before it gives no key down */
static void test_ordinary_keys_stay_key_downs(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    [window makeFirstResponder:view];
    pump(5);
    GtkWidget *top = [window _gtkWindowWidget];
    _cr_gtk_test_window_key(top, GDK_KEY_Shift_L, 50, 0);
    ASSERT_EQ(view.keyDowns, 0);
    _cr_gtk_test_window_key(top, GDK_KEY_a, 38, 0);
    ASSERT_EQ(view.keyDowns, 1);
    ASSERT_EQ(view.flagsEvents, 1 + (CR_GTK == 3 ? 1 : 0)); /* GTK 3's helper sends the release as well */
    [window orderOut:nil];
}

/* A held key: the presses after the first one say that they repeat, until the key is up; the event names its window */
static void test_held_key_repeats(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    [window makeFirstResponder:view];
    pump(5);
    __block int seen = 0, repeats = 0;
    __block NSWindow *eventWindow = nil;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        seen++;
        if (e.isARepeat) repeats++;
        eventWindow = e.window;
        return nil;
    }];
    send_key(window, GDK_KEY_a, 38, YES, 0);
    ASSERT_EQ(seen, 1);
    ASSERT_EQ(repeats, 0);
    ASSERT_TRUE(eventWindow == window);
    send_key(window, GDK_KEY_a, 38, YES, 0);
    send_key(window, GDK_KEY_a, 38, YES, 0);
    ASSERT_EQ(seen, 3);
    ASSERT_EQ(repeats, 2);
    send_key(window, GDK_KEY_a, 38, NO, 0);
    send_key(window, GDK_KEY_a, 38, YES, 0);
    ASSERT_EQ(seen, 4);
    ASSERT_EQ(repeats, 2);
    /* another key while this one is held is a press of its own */
    send_key(window, GDK_KEY_b, 56, YES, 0);
    ASSERT_EQ(seen, 5);
    ASSERT_EQ(repeats, 2);
    send_key(window, GDK_KEY_b, 56, NO, 0);
    [NSEvent removeMonitor:monitor];
    [window orderOut:nil];
}

/* A local monitor for flagsChanged sees the event first, and may take it */
static void test_flags_changed_local_monitor(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    [window makeFirstResponder:view];
    pump(5);
    __block int seen = 0;
    __block BOOL swallow = NO;
    __block NSEventModifierFlags flags = 0;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent *(NSEvent *e) {
        seen++;
        flags = e.modifierFlags;
        return swallow ? nil : e;
    }];
    send_key(window, GDK_KEY_Control_L, 37, YES, 0);
    ASSERT_EQ(seen, 1);
    ASSERT_EQ((long long)flags, (long long)NSEventModifierFlagControl);
    ASSERT_EQ(view.flagsEvents, 1);
    swallow = YES;
    send_key(window, GDK_KEY_Control_L, 37, NO, GDK_CONTROL_MASK);
    ASSERT_EQ(seen, 2);
    ASSERT_EQ(view.flagsEvents, 1); /* taken by the monitor */
    [NSEvent removeMonitor:monitor];
    send_key(window, GDK_KEY_Control_L, 37, YES, 0);
    ASSERT_EQ(seen, 2);
    ASSERT_EQ(view.flagsEvents, 2);
    [window orderOut:nil];
}

/* The flags of the keyboard now, and the event of a real key: a real Shift key (XTEST, GTK 3 on X11) changes
   +[NSEvent modifierFlags] and reaches the first responder as flagsChanged: through the whole chain of GDK */
static void test_real_shift_key_flags(void) {
    OEView *view = [[OEView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSWindow *window = make_window(view);
    [window makeFirstResponder:view];
    GtkWidget *top = [window _gtkWindowWidget];
    if (!_cr_gtk_test_real_pointer_available(top)) {
        [window orderOut:nil];
        SKIP_TEST("needs a real keyboard (GTK 3 on X11)");
    }
#if CR_GTK == 3
    ASSERT_EQ((long long)(NSEvent.modifierFlags & NSEventModifierFlagShift), 0);
    _cr_gtk_test_real_move(top, 100, 100); /* without a window manager the keys go to the window under the pointer */
    pump(10);
    GdkDisplay *display = gtk_widget_get_display(top);
    GdkKeymapKey *keys = NULL;
    int n = 0;
    ASSERT_TRUE(gdk_keymap_get_entries_for_keyval(gdk_keymap_get_for_display(display), GDK_KEY_Shift_L, &keys, &n) && n > 0);
    guint keycode = keys[0].keycode;
    g_free(keys);
    _CRXTestFakeKeyFn fake = (_CRXTestFakeKeyFn)_cr_gtk_test_xtest_symbol("XTestFakeKeyEvent");
    fake(gdk_x11_display_get_xdisplay(display), keycode, 1, 0);
    gdk_display_sync(display);
    for (int i = 0; i < 100 && view.flagsEvents < 1; i++) pump(1);
    ASSERT_EQ(view.flagsEvents, 1);
    ASSERT_EQ((long long)view.lastFlags, (long long)NSEventModifierFlagShift);
    ASSERT_EQ(view.lastKeyCode, 0x38); /* kVK_Shift */
    ASSERT_TRUE((NSEvent.modifierFlags & NSEventModifierFlagShift) != 0);
    fake(gdk_x11_display_get_xdisplay(display), keycode, 0, 0);
    gdk_display_sync(display);
    for (int i = 0; i < 100 && view.flagsEvents < 2; i++) pump(1);
    ASSERT_EQ(view.flagsEvents, 2);
    ASSERT_EQ((long long)view.lastFlags, 0);
    ASSERT_EQ((long long)(NSEvent.modifierFlags & NSEventModifierFlagShift), 0);
    ASSERT_EQ(view.keyDowns, 0);
#endif
    [window orderOut:nil];
}

void run_other_events_tests(void) {
    RUN_TEST(test_other_buttons_give_other_mouse_events);
    RUN_TEST(test_right_button_gives_right_mouse_dragged);
    RUN_TEST(test_other_mouse_goes_up_the_responder_chain);
    RUN_TEST(test_modifier_keys_give_flags_changed);
    RUN_TEST(test_caps_lock_gives_flags_changed);
    RUN_TEST(test_ordinary_keys_stay_key_downs);
    RUN_TEST(test_held_key_repeats);
    RUN_TEST(test_flags_changed_local_monitor);
    RUN_TEST(test_real_shift_key_flags);
}
