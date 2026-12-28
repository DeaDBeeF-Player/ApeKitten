/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a key gives in its NSEvent: characters, charactersIgnoringModifiers, keyCode and modifierFlags as AppKit has
 * them (NSEvent.h, NSText.h, and the kVK_* codes of Carbon's Events.h), and how the backend's keys (GDK key values,
 * Win32 virtual keys) become them. Suite "keyevents" (--suite=keyevents).
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "win32/test_layout.h"
#else
#import "gtk_test_helpers.h"
#import "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif
#import "../ApeKitten/AppKit/_CREvents.h"
#import "test_harness.h"

#define FN NSEventModifierFlagFunction
#define PAD NSEventModifierFlagNumericPad
#define SHIFT NSEventModifierFlagShift
#define CTRL NSEventModifierFlagControl

/* One key and what its event has to say; `unit` is the one unit of both strings */
typedef struct {
    CRKey key;
    unichar unit;
    unsigned short keyCode;
    NSEventModifierFlags flags;
} KeyCase;

static int check_string(NSString *s, unichar unit) {
    return s.length == 1 && [s characterAtIndex:0] == unit;
}

/* The number of the first case which is wrong, -1 if all are right */
static int first_wrong(const KeyCase *cases, size_t count) {
    for (size_t i = 0; i < count; i++) {
        NSEvent *e = _CRMakeKeyEvent(NSEventTypeKeyDown, cases[i].key, 0, 0);
        if (!check_string(e.characters, cases[i].unit) || !check_string(e.charactersIgnoringModifiers, cases[i].unit) ||
            e.keyCode != cases[i].keyCode || e.modifierFlags != cases[i].flags) {
            fprintf(stderr, "  case %zu: characters U+%04X, keyCode 0x%X, flags 0x%lx\n", i,
                    e.characters.length ? (unsigned)[e.characters characterAtIndex:0] : 0, (unsigned)e.keyCode,
                    (unsigned long)e.modifierFlags);
            return (int)i;
        }
    }
    return -1;
}

#define CHECK_CASES(cases) ASSERT_EQ(first_wrong(cases, sizeof(cases) / sizeof(cases[0])), -1)

static void test_editing_keys(void) {
    static const KeyCase cases[] = {
        { CRKeyReturn, 0x0D, 0x24, 0 },
        { CRKeyKeypadEnter, 0x03, 0x4C, PAD },
        { CRKeyEscape, 0x1B, 0x35, 0 },
        { CRKeyBackspace, 0x7F, 0x33, 0 },
        { CRKeyTab, 0x09, 0x30, 0 },
        { CRKeyBackTab, 0x19, 0x30, 0 },
        { CRKeyDelete, 0xF728, 0x75, FN },
        { CRKeyInsert, 0xF746, 0x72, FN | NSEventModifierFlagHelp },
        { CRKeyHome, 0xF729, 0x73, FN },
        { CRKeyEnd, 0xF72B, 0x77, FN },
        { CRKeyPageUp, 0xF72C, 0x74, FN },
        { CRKeyPageDown, 0xF72D, 0x79, FN },
        { CRKeyMenu, 0xF735, 0x6E, FN },
    };
    CHECK_CASES(cases);
}

static void test_arrow_keys(void) {
    static const KeyCase cases[] = {
        { CRKeyUp, 0xF700, 0x7E, FN | PAD },
        { CRKeyDown, 0xF701, 0x7D, FN | PAD },
        { CRKeyLeft, 0xF702, 0x7B, FN | PAD },
        { CRKeyRight, 0xF703, 0x7C, FN | PAD },
    };
    CHECK_CASES(cases);
}

static void test_function_keys(void) {
    static const KeyCase cases[] = {
        { CRKeyF1, 0xF704, 0x7A, FN },      { CRKeyF1 + 1, 0xF705, 0x78, FN },  { CRKeyF1 + 2, 0xF706, 0x63, FN },
        { CRKeyF1 + 3, 0xF707, 0x76, FN },  { CRKeyF1 + 4, 0xF708, 0x60, FN },  { CRKeyF1 + 5, 0xF709, 0x61, FN },
        { CRKeyF1 + 6, 0xF70A, 0x62, FN },  { CRKeyF1 + 7, 0xF70B, 0x64, FN },  { CRKeyF1 + 8, 0xF70C, 0x65, FN },
        { CRKeyF1 + 9, 0xF70D, 0x6D, FN },  { CRKeyF1 + 10, 0xF70E, 0x67, FN }, { CRKeyF12, 0xF70F, 0x6F, FN },
    };
    CHECK_CASES(cases);
}

static void test_keypad_keys(void) {
    static const KeyCase cases[] = {
        { CRKeyAlternate | '0', '0', 0x52, PAD }, { CRKeyAlternate | '1', '1', 0x53, PAD },
        { CRKeyAlternate | '7', '7', 0x59, PAD }, { CRKeyAlternate | '8', '8', 0x5B, PAD },
        { CRKeyAlternate | '9', '9', 0x5C, PAD }, { CRKeyAlternate | '.', '.', 0x41, PAD },
        { CRKeyAlternate | ',', ',', 0x41, PAD }, { CRKeyAlternate | '*', '*', 0x43, PAD },
        { CRKeyAlternate | '+', '+', 0x45, PAD }, { CRKeyAlternate | '/', '/', 0x4B, PAD },
        { CRKeyAlternate | '-', '-', 0x4E, PAD }, { CRKeyAlternate | '=', '=', 0x51, PAD },
    };
    CHECK_CASES(cases);
}

/* The modifiers held are reported with what the key is; Shift is kept by charactersIgnoringModifiers, Control makes
   a control character of a letter */
static void test_modifiers(void) {
    NSEvent *e = _CRMakeKeyEvent(NSEventTypeKeyDown, 'A', 0, SHIFT);
    ASSERT_TRUE(check_string(e.characters, 'A'));
    ASSERT_TRUE(check_string(e.charactersIgnoringModifiers, 'A'));
    ASSERT_EQ(e.modifierFlags, SHIFT);

    /* Caps Lock */
    e = _CRMakeKeyEvent(NSEventTypeKeyDown, 'A', 0, NSEventModifierFlagCapsLock);
    ASSERT_TRUE(check_string(e.characters, 'A'));
    ASSERT_TRUE(check_string(e.charactersIgnoringModifiers, 'a'));

    e = _CRMakeKeyEvent(NSEventTypeKeyDown, 'a', 0, CTRL);
    ASSERT_TRUE(check_string(e.characters, 0x01));
    ASSERT_TRUE(check_string(e.charactersIgnoringModifiers, 'a'));
    ASSERT_EQ(e.modifierFlags, CTRL);

    e = _CRMakeKeyEvent(NSEventTypeKeyDown, CRKeyLeft, 0, CTRL | SHIFT);
    ASSERT_TRUE(check_string(e.characters, 0xF702));
    ASSERT_EQ(e.modifierFlags, CTRL | SHIFT | FN | PAD);

    /* a character outside ASCII is one unit too */
    e = _CRMakeKeyEvent(NSEventTypeKeyDown, 0x00E9, 0, 0);
    ASSERT_TRUE(check_string(e.characters, 0x00E9));
    ASSERT_TRUE(check_string(e.charactersIgnoringModifiers, 0x00E9));
    ASSERT_STR_EQ(e.characters.UTF8String, "\xc3\xa9");

    ASSERT_EQ(_CRKeyModifierFlag(CRKeyShift), SHIFT);
    ASSERT_EQ(_CRKeyModifierFlag(CRKeyControl), CTRL);
    ASSERT_EQ(_CRKeyModifierFlag(CRKeyOption), NSEventModifierFlagOption);
    ASSERT_EQ(_CRKeyModifierFlag(CRKeyCommand), NSEventModifierFlagCommand);
    ASSERT_EQ(_CRKeyModifierFlag(CRKeyCapsLock), NSEventModifierFlagCapsLock);
    ASSERT_EQ(_CRKeyModifierFlag(CRKeyShiftLock), NSEventModifierFlagCapsLock);
    ASSERT_EQ(_CRKeyModifierFlag(CRKeyReturn), 0);
}

/* A menu item's key equivalent names the key with the same character in AppKit */
static void test_key_equivalents_of_keys(void) {
    static const struct { unichar unit; CRKey key; } cases[] = {
        { '\r', CRKeyReturn }, { 0x03, CRKeyKeypadEnter }, { 0xF746, CRKeyInsert }, { 0xF728, CRKeyDelete },
        { 0xF700, CRKeyUp },   { 0xF708, CRKeyF1 + 4 },     { 0xF735, CRKeyMenu },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSEvent *e = _CRMakeKeyEvent(NSEventTypeKeyDown, cases[i].key, 0, 0);
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Item" action:NULL keyEquivalent:e.characters];
        CRKey key = CRKeyNone;
        NSEventModifierFlags flags = 0;
        ASSERT_EQ([e.characters characterAtIndex:0], cases[i].unit);
        ASSERT_TRUE(_CRMenuItemKey(item, &key, &flags));
        ASSERT_EQ(key, cases[i].key);
    }
    /* "\b" (NSBackspaceCharacter) names the Backspace key too */
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Delete" action:NULL keyEquivalent:@"\b"];
    CRKey key = CRKeyNone;
    NSEventModifierFlags flags = 0;
    ASSERT_TRUE(_CRMenuItemKey(item, &key, &flags));
    ASSERT_EQ(key, CRKeyBackspace);
}

@interface KEDeleteTarget : NSObject {
@public
    int deletes, forwardDeletes;
}
@end
@implementation KEDeleteTarget
- (void)deleteSelection:(id)sender { (void)sender; deletes++; }
- (void)deleteForward:(id)sender { (void)sender; forwardDeletes++; }
@end

/* The Delete item of a Mac menu has the Backspace key; the Delete key of the keyboard runs it too, unless an item
   has that key itself */
static void test_forward_delete_runs_the_delete_item(void) {
    [NSApplication sharedApplication];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *bar = [[NSMenuItem alloc] initWithTitle:@"Edit" action:NULL keyEquivalent:@""];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    bar.submenu = edit;
    [main addItem:bar];
    KEDeleteTarget *target = [[KEDeleteTarget alloc] init];
    NSMenuItem *del = [edit addItemWithTitle:@"Delete" action:@selector(deleteSelection:) keyEquivalent:@"\b"];
    del.target = target;
    del.keyEquivalentModifierMask = 0;
    NSMenu *saved = NSApp.mainMenu;
    NSApp.mainMenu = main;

    ASSERT_TRUE(_CRPerformMenuKeyEquivalent(CRKeyBackspace, 0));
    ASSERT_EQ(target->deletes, 1);
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent(CRKeyDelete, 0));
    ASSERT_EQ(target->deletes, 2);
    ASSERT_TRUE(!_CRPerformMenuKeyEquivalent(CRKeyDelete, NSEventModifierFlagControl));
    ASSERT_EQ(target->deletes, 2);

    NSMenuItem *forward = [edit addItemWithTitle:@"Delete Forward" action:@selector(deleteForward:)
                                   keyEquivalent:_CRMakeKeyEvent(NSEventTypeKeyDown, CRKeyDelete, 0, 0).characters];
    forward.target = target;
    forward.keyEquivalentModifierMask = 0;
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent(CRKeyDelete, 0));
    ASSERT_EQ(target->forwardDeletes, 1);
    ASSERT_EQ(target->deletes, 2);
    NSApp.mainMenu = saved;
}

#ifndef _WIN32

/* GDK key values to CRKey: the named keys, the keypad with and without Num Lock, the function keys, the modifiers */
static void test_gdk_keys(void) {
    static const struct { guint keyval; CRKey key; } cases[] = {
        { GDK_KEY_Return, CRKeyReturn },          { GDK_KEY_KP_Enter, CRKeyKeypadEnter },
        { GDK_KEY_BackSpace, CRKeyBackspace },    { GDK_KEY_Delete, CRKeyDelete },
        { GDK_KEY_KP_Delete, CRKeyDelete },       { GDK_KEY_KP_Insert, CRKeyInsert },
        { GDK_KEY_Up, CRKeyUp },                  { GDK_KEY_Down, CRKeyDown },
        { GDK_KEY_Left, CRKeyLeft },              { GDK_KEY_Right, CRKeyRight },
        { GDK_KEY_KP_Up, CRKeyUp },               { GDK_KEY_KP_Down, CRKeyDown },
        { GDK_KEY_KP_Left, CRKeyLeft },           { GDK_KEY_KP_Right, CRKeyRight },
        { GDK_KEY_KP_Home, CRKeyHome },           { GDK_KEY_KP_End, CRKeyEnd },
        { GDK_KEY_KP_Page_Up, CRKeyPageUp },      { GDK_KEY_KP_Page_Down, CRKeyPageDown },
        { GDK_KEY_ISO_Left_Tab, CRKeyBackTab },   { GDK_KEY_F1, CRKeyF1 },
        { GDK_KEY_F12, CRKeyF12 },                { GDK_KEY_KP_0, CRKeyAlternate | '0' },
        { GDK_KEY_KP_9, CRKeyAlternate | '9' },   { GDK_KEY_KP_Add, CRKeyAlternate | '+' },
        { GDK_KEY_KP_Decimal, CRKeyAlternate | '.' }, { GDK_KEY_a, 'a' },
        { GDK_KEY_eacute, 0x00E9 },               { GDK_KEY_Shift_R, CRKeyShift },
        { GDK_KEY_Control_L, CRKeyControl },      { GDK_KEY_Alt_L, CRKeyOption },
        { GDK_KEY_Super_L, CRKeyCommand },        { GDK_KEY_Caps_Lock, CRKeyCapsLock },
        { GDK_KEY_Menu, CRKeyMenu },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        ASSERT_EQ(_CRKeyFromGdk(cases[i].keyval), cases[i].key);
    }
    /* the keypad's keys do not take over the way back */
    ASSERT_EQ(_CRGdkKeyvalFromKey(CRKeyDelete), GDK_KEY_Delete);
    ASSERT_EQ(_CRGdkKeyvalFromKey(CRKeyUp), GDK_KEY_Up);
    ASSERT_EQ(_CRModifierFlagsFromGdk(GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK),
              SHIFT | CTRL | NSEventModifierFlagOption | NSEventModifierFlagCommand);
}

/* The hardware key code of X11 and Wayland (evdev plus 8) gives the Mac key code of the key at that place */
static void test_gdk_key_codes_by_position(void) {
    static const struct { CRKey key; unsigned keycode; unsigned short mac; } cases[] = {
        { 'a', 38, 0x00 }, { 'q', 24, 0x0C }, { 'x', 53, 0x07 }, { '1', 10, 0x12 }, { '!', 10, 0x12 },
        { ' ', 65, 0x31 }, { '/', 61, 0x2C }, { '`', 49, 0x32 },
        { CRKeyShift, 50, 0x38 }, { CRKeyShift, 62, 0x3C }, { CRKeyControl, 37, 0x3B }, { CRKeyControl, 105, 0x3E },
        { CRKeyOption, 64, 0x3A }, { CRKeyOption, 108, 0x3D }, { CRKeyCommand, 133, 0x37 },
        { CRKeyCommand, 134, 0x36 }, { 'a', 0, 0xFFFF },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        ASSERT_EQ(_CRMakeKeyEvent(NSEventTypeKeyDown, cases[i].key, cases[i].keycode, 0).keyCode, cases[i].mac);
    }
}

#else

static LPARAM key_lparam(UINT virtualKey, BOOL extended) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW(virtualKey, MAPVK_VK_TO_VSC) << 16);
    return extended ? lparam | ((LPARAM)KF_EXTENDED << 16) : lparam;
}

/* Virtual keys to CRKey, with no modifier held */
static void test_win32_keys(void) {
    BYTE state[256] = { 0 };
    SetKeyboardState(state);
    static const struct { UINT vk; BOOL extended; CRKey key; } cases[] = {
        { VK_RETURN, NO, CRKeyReturn },      { VK_RETURN, YES, CRKeyKeypadEnter },
        { VK_BACK, NO, CRKeyBackspace },     { VK_DELETE, YES, CRKeyDelete },
        { VK_INSERT, YES, CRKeyInsert },     { VK_HOME, YES, CRKeyHome },
        { VK_END, YES, CRKeyEnd },           { VK_PRIOR, YES, CRKeyPageUp },
        { VK_NEXT, YES, CRKeyPageDown },     { VK_UP, YES, CRKeyUp },
        { VK_DOWN, YES, CRKeyDown },         { VK_LEFT, YES, CRKeyLeft },
        { VK_RIGHT, YES, CRKeyRight },       { VK_TAB, NO, CRKeyTab },
        { VK_F1, NO, CRKeyF1 },              { VK_F12, NO, CRKeyF12 },
        { VK_NUMPAD0, NO, CRKeyAlternate | '0' }, { VK_NUMPAD9, NO, CRKeyAlternate | '9' },
        { VK_ADD, NO, CRKeyAlternate | '+' },     { VK_DIVIDE, YES, CRKeyAlternate | '/' },
        { VK_SHIFT, NO, CRKeyShift },        { VK_CONTROL, NO, CRKeyControl },
        { VK_MENU, NO, CRKeyOption },        { VK_LWIN, YES, CRKeyCommand },
        { VK_CAPITAL, NO, CRKeyCapsLock },   { 'A', NO, CRKeyNone },
        { VK_APPS, YES, CRKeyMenu },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        ASSERT_EQ(_cr_win32_named_key(cases[i].vk, key_lparam(cases[i].vk, cases[i].extended)), cases[i].key);
    }
    state[VK_SHIFT] = 0x80;
    SetKeyboardState(state);
    CRKey backTab = _cr_win32_named_key(VK_TAB, key_lparam(VK_TAB, NO));
    NSEventModifierFlags flags = _cr_win32_modifiers();
    state[VK_SHIFT] = 0;
    SetKeyboardState(state);
    ASSERT_EQ(backTab, CRKeyBackTab);
    ASSERT_EQ(flags, SHIFT);
}

/* The scan code (with the extended bit) gives the Mac key code of the key at that place */
static void test_win32_key_codes_by_position(void) {
    static const struct { CRKey key; unsigned scan; unsigned short mac; } cases[] = {
        { 'a', 0x1E, 0x00 }, { 'q', 0x10, 0x0C }, { 'x', 0x2D, 0x07 }, { '1', 0x02, 0x12 }, { ' ', 0x39, 0x31 },
        { CRKeyShift, 0x2A, 0x38 }, { CRKeyShift, 0x36, 0x3C }, { CRKeyControl, 0x1D, 0x3B },
        { CRKeyControl, 0x11D, 0x3E }, { CRKeyOption, 0x38, 0x3A }, { CRKeyOption, 0x138, 0x3D },
        { CRKeyCommand, 0x15B, 0x37 }, { CRKeyCommand, 0x15C, 0x36 }, { 'a', 0, 0xFFFF },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        ASSERT_EQ(_CRMakeKeyEvent(NSEventTypeKeyDown, cases[i].key, cases[i].scan, 0).keyCode, cases[i].mac);
    }
}

#endif

/* --- Through the input of the backend --- */

@interface KEView : NSView
@property (nonatomic, strong) NSEvent *last;
@end
@implementation KEView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event { self.last = event; }
@end

#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(30);
#else
    for (int i = 0; i < 10; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
#endif
}

static void test_keys_reach_key_down(void) {
    KEView *view = [[KEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = view;
#ifndef _WIN32
    [window makeKeyAndOrderFront:nil];
#endif
    pump();
    ASSERT_TRUE([window makeFirstResponder:view]);
    static const KeyCase cases[] = {
        { CRKeyReturn, 0x0D, 0x24, 0 },
        { CRKeyDelete, 0xF728, 0x75, FN },
        { CRKeyLeft, 0xF702, 0x7B, FN | PAD },
        { CRKeyF1 + 4, 0xF708, 0x60, FN },
        { CRKeyAlternate | '5', '5', 0x57, PAD },
        { 'a', 'a', 0x00, 0 },
    };
#ifdef _WIN32
    static const UINT keys[] = { VK_RETURN, VK_DELETE, VK_LEFT, VK_F5, VK_NUMPAD5, 'A' };
    BYTE state[256] = { 0 };
    SetKeyboardState(state);
#else
    static const struct { guint keyval, keycode; } keys[] = {
        { GDK_KEY_Return, 36 }, { GDK_KEY_Delete, 119 }, { GDK_KEY_Left, 113 }, { GDK_KEY_F5, 71 },
        { GDK_KEY_KP_5, 84 }, { GDK_KEY_a, 38 },
    };
#endif
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        view.last = nil;
#ifdef _WIN32
        PostMessageW(_cr_win32_window_hwnd(window), WM_KEYDOWN, keys[i],
                     key_lparam(keys[i], keys[i] == VK_DELETE || keys[i] == VK_LEFT));
#else
        _cr_gtk_test_window_key([window _gtkWindowWidget], keys[i].keyval, keys[i].keycode, 0);
#endif
        pump();
        ASSERT_TRUE(view.last != nil);
        ASSERT_TRUE(check_string(view.last.characters, cases[i].unit));
        ASSERT_EQ(view.last.keyCode, cases[i].keyCode);
        ASSERT_EQ(view.last.modifierFlags, cases[i].flags);
    }
    [window close];
    pump();
}

#ifdef _WIN32

/* The system says that a key was down already when its press comes: the press of a held key */
static void test_win32_held_key_repeats(void) {
    KEView *view = [[KEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = view;
    pump();
    ASSERT_TRUE([window makeFirstResponder:view]);
    __block int seen = 0, repeats = 0;
    __block NSWindow *eventWindow = nil;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        seen++;
        if (e.isARepeat) repeats++;
        eventWindow = e.window;
        return e;
    }];
    HWND hwnd = _cr_win32_window_hwnd(window);
    PostMessageW(hwnd, WM_KEYDOWN, VK_F5, key_lparam(VK_F5, NO));
    pump();
    ASSERT_EQ(seen, 1);
    ASSERT_EQ(repeats, 0);
    ASSERT_TRUE(eventWindow == window);
    ASSERT_TRUE(!view.last.isARepeat);
    PostMessageW(hwnd, WM_KEYDOWN, VK_F5, key_lparam(VK_F5, NO) | ((LPARAM)KF_REPEAT << 16));
    pump();
    ASSERT_EQ(seen, 2);
    ASSERT_EQ(repeats, 1);
    ASSERT_TRUE(view.last.isARepeat);
    [NSEvent removeMonitor:monitor];
    [window close];
    pump();
}

/* A local monitor sees a character which is typed into a text field before the field has it, and can take it */
static void test_win32_monitor_sees_typed_characters(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 120, 24)];
    [window.contentView addSubview:field];
    pump();
    ASSERT_TRUE([window makeFirstResponder:field]);
    pump();
    HWND edit = FindWindowExW(_cr_win32_window_hwnd(window), NULL, L"Edit", NULL);
    ASSERT_TRUE(edit != NULL);
    __block NSString *seen = @"";
    __block BOOL takes = NO;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        seen = [seen stringByAppendingString:e.characters];
        return takes ? nil : e;
    }];
    PostMessageW(edit, WM_KEYDOWN, 'K', key_lparam('K', NO));
    pump();
    ASSERT_STR_EQ(seen.UTF8String, "k");
    ASSERT_STR_EQ(field.stringValue.UTF8String, "k");
    takes = YES;
    PostMessageW(edit, WM_KEYDOWN, 'L', key_lparam('L', NO));
    pump();
    ASSERT_STR_EQ(seen.UTF8String, "kl");
    ASSERT_STR_EQ(field.stringValue.UTF8String, "k");
    [NSEvent removeMonitor:monitor];
    PostMessageW(edit, WM_KEYDOWN, 'M', key_lparam('M', NO));
    pump();
    ASSERT_STR_EQ(seen.UTF8String, "kl");
    ASSERT_EQ(field.stringValue.length, 2);

    /* the monitor takes the field out of the window, as a table does with the views of its cells: the character does
       not come after it */
    NSString *before = field.stringValue;
    __block BOOL removed = NO;
    monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        (void)e;
        [field removeFromSuperview];
        removed = YES;
        return nil;
    }];
    PostMessageW(edit, WM_KEYDOWN, 'N', key_lparam('N', NO));
    pump();
    [NSEvent removeMonitor:monitor];
    ASSERT_TRUE(removed);
    ASSERT_STR_EQ(field.stringValue.UTF8String, before.UTF8String);
    [window.contentView addSubview:field];
    pump();
    ASSERT_STR_EQ(field.stringValue.UTF8String, before.UTF8String);
    [window close];
    pump();
}

/* A system which types nothing while the Windows key is held: no WM_CHAR comes and the layout gives no character */
static _CRWin32LayoutTranslate g_layoutWithoutWindowsKey;

static int no_text_with_windows_key(UINT virtualKey, UINT scanCode, const BYTE *state, WCHAR *text, int size) {
    if ((state[VK_LWIN] & 0x80) || (state[VK_RWIN] & 0x80)) return 0;
    return g_layoutWithoutWindowsKey(virtualKey, scanCode, state, text, size);
}

/* A local monitor sees a key with the Windows key while a text field has the focus (a field which records shortcuts),
   whether the system types a character for it or not. It types nothing into the field. */
static void test_win32_monitor_sees_keys_with_the_windows_key_in_a_field(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 120, 24)];
    [window.contentView addSubview:field];
    pump();
    ASSERT_TRUE([window makeFirstResponder:field]);
    pump();
    HWND edit = FindWindowExW(_cr_win32_window_hwnd(window), NULL, L"Edit", NULL);
    ASSERT_TRUE(edit != NULL);
    __block NSMutableString *seen = [NSMutableString string];
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        [seen appendFormat:@"%@%lx ", e.charactersIgnoringModifiers,
                           (unsigned long)((e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) >> 16)];
        return nil;
    }];
    g_layoutWithoutWindowsKey = _cr_win32_layout_translate;
    for (int silent = 0; silent < 2; silent++) {
        if (silent) _cr_win32_layout_translate = no_text_with_windows_key;
        for (int control = 0; control < 2; control++) {
            for (int right = 0; right < 2; right++) {
                BYTE state[256] = { 0 };
                state[right ? VK_RWIN : VK_LWIN] = 0x80;
                if (control) state[VK_CONTROL] = 0x80;
                SetKeyboardState(state);
                PostMessageW(edit, WM_KEYDOWN, 'P', key_lparam('P', NO));
                pump();
                memset(state, 0, sizeof(state));
                SetKeyboardState(state);
            }
        }
    }
    _cr_win32_layout_translate = g_layoutWithoutWindowsKey;
    [NSEvent removeMonitor:monitor];
    NSString *text = field.stringValue;
    [window close];
    pump();
    ASSERT_STR_EQ(seen.UTF8String, "p10 p10 p14 p14 p10 p10 p14 p14 ");
    ASSERT_STR_EQ(text.UTF8String, "");
}

#endif

#ifndef _WIN32

@interface KEShortcutTarget : NSObject {
@public
    int performed;
}
@end
@implementation KEShortcutTarget
- (void)perform:(id)sender { (void)sender; performed++; }
@end

static NSMenu *ke_menu_with(NSString *equivalent, KEShortcutTarget *target) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Do" action:@selector(perform:) keyEquivalent:equivalent];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    item.target = target;
    [file addItem:item];
    top.submenu = file;
    [main addItem:top];
    return main;
}

/* Ctrl+A with a Cyrillic layout (the key at the place of A types ф, GDK_KEY_Cyrillic_ef): the event is what the layout
   types, as on macOS: charactersIgnoringModifiers is "ф", characters the control character 0x01, keyCode the physical
   key (kVK_ANSI_A); the item whose key equivalent is "a" runs, not the view */
static void test_cyrillic_layout_control_key(void) {
    KEView *view = [[KEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = view;
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE([window makeFirstResponder:view]);
    GtkWidget *toplevel = [window _gtkWindowWidget];
    guint ef = GDK_KEY_Cyrillic_ef;

    _cr_gtk_test_window_key(toplevel, ef, 38, GDK_CONTROL_MASK);
    pump();
    NSEvent *event = view.last;
    ASSERT_TRUE(event != nil);
    ASSERT_TRUE(check_string(event.characters, 0x01));
    ASSERT_TRUE(check_string(event.charactersIgnoringModifiers, 0x0444));
    ASSERT_EQ(event.keyCode, 0x00);
    ASSERT_EQ(event.modifierFlags, CTRL);

    KEShortcutTarget *target = [[KEShortcutTarget alloc] init];
    NSMenu *saved = NSApp.mainMenu;
    NSApp.mainMenu = ke_menu_with(@"a", target);
    view.last = nil;
    _cr_gtk_test_window_key(toplevel, ef, 38, GDK_CONTROL_MASK);
    pump();
    ASSERT_EQ(target->performed, 1);
    ASSERT_TRUE(view.last == nil);

    /* typing, without Control: the key stays the layout's and is no shortcut */
    _cr_gtk_test_window_key(toplevel, ef, 38, 0);
    pump();
    ASSERT_EQ(target->performed, 1);
    ASSERT_TRUE(check_string(view.last.characters, 0x0444));

    /* a Latin key at another place (the Q of AZERTY is where A is) is that letter: Ctrl+Q, not Ctrl+A */
    view.last = nil;
    _cr_gtk_test_window_key(toplevel, GDK_KEY_q, 38, GDK_CONTROL_MASK);
    pump();
    ASSERT_EQ(target->performed, 1);
    ASSERT_TRUE(view.last != nil);
    NSApp.mainMenu = saved;
    [window close];
    pump();
}

#endif

/* --- Which menu item a key runs ---
   A window with a focused view and a main menu; the keys go through the input of the backend. */

#define ALT NSEventModifierFlagOption
#define SUPER NSEventModifierFlagCommand

@interface KEMenuTarget : NSObject {
@public
    int performed;
    NSString *last; /* the title of the item which ran last */
}
@end
@implementation KEMenuTarget
- (void)perform:(id)sender {
    performed++;
    last = [(NSMenuItem *)sender title];
}
@end

static NSWindow *g_shortcutWindow;
static NSMenu *g_shortcutSavedMenu;
static KEMenuTarget *g_shortcutTarget;

static KEView *shortcuts_begin(void) {
    g_shortcutSavedMenu = NSApp.mainMenu;
    g_shortcutTarget = [[KEMenuTarget alloc] init];
    g_shortcutWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    KEView *view = [[KEView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    g_shortcutWindow.contentView = view;
    [g_shortcutWindow makeKeyAndOrderFront:nil];
    pump();
    [g_shortcutWindow makeFirstResponder:view];
    return view;
}

static void shortcuts_end(void) {
    NSApp.mainMenu = g_shortcutSavedMenu;
    [g_shortcutWindow close];
    pump();
    g_shortcutWindow = nil;
    g_shortcutSavedMenu = nil;
    g_shortcutTarget = nil;
}

/* A main menu with one item, or two (the second one with no key if `second` is nil), named "first" and "second" */
static void set_shortcuts(NSString *first, NSEventModifierFlags firstMask, NSString *second,
                          NSEventModifierFlags secondMask) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    for (int i = 0; i < 2; i++) {
        NSString *equivalent = i ? second : first;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:i ? @"second" : @"first"
                                                      action:@selector(perform:)
                                               keyEquivalent:equivalent ?: @""];
        item.keyEquivalentModifierMask = i ? secondMask : firstMask;
        item.target = g_shortcutTarget;
        [file addItem:item];
    }
    top.submenu = file;
    [main addItem:top];
    NSApp.mainMenu = main;
    g_shortcutTarget->performed = 0;
    g_shortcutTarget->last = nil;
}

static NSString *function_key_string(unichar c) {
    return [NSString stringWithCharacters:&c length:1];
}

/* A key as each backend gets it: the virtual key of Windows, the key value (with Shift applied) and hardware key code of
   GDK. The number of items which it ran. */
#ifdef _WIN32
#define PRESS(virtualKey, keyval, keycode, flags) press_shortcut(virtualKey, flags)
static int press_shortcut(UINT virtualKey, NSEventModifierFlags flags) {
    BYTE state[256] = { 0 };
    if (flags & SHIFT) state[VK_SHIFT] = 0x80;
    if (flags & CTRL) state[VK_CONTROL] = 0x80;
    if (flags & ALT) state[VK_MENU] = 0x80;
    if (flags & SUPER) state[VK_LWIN] = 0x80;
    int before = g_shortcutTarget->performed;
    SetKeyboardState(state);
    HWND focus = GetFocus();
    HWND hwnd = _cr_win32_window_hwnd(g_shortcutWindow);
    if (!focus || !IsChild(hwnd, focus)) focus = hwnd;
    PostMessageW(focus, WM_KEYDOWN, virtualKey, key_lparam(virtualKey, NO));
    pump();
    memset(state, 0, sizeof(state));
    SetKeyboardState(state);
    return g_shortcutTarget->performed - before;
}
#else
#define PRESS(virtualKey, keyval, keycode, flags) press_shortcut(keyval, keycode, flags)
static int press_shortcut(guint keyval, guint keycode, NSEventModifierFlags flags) {
    int before = g_shortcutTarget->performed;
    _cr_gtk_test_window_key([g_shortcutWindow _gtkWindowWidget], keyval, keycode, _CRGdkStateFromModifierFlags(flags));
    pump();
    return g_shortcutTarget->performed - before;
}
#endif

#define PRESS_SLASH(flags) PRESS(VK_OEM_2, ((flags) & SHIFT) ? GDK_KEY_question : GDK_KEY_slash, 61, flags)
#define PRESS_COMMA(flags) PRESS(VK_OEM_COMMA, ((flags) & SHIFT) ? GDK_KEY_less : GDK_KEY_comma, 59, flags)
#define PRESS_A(flags) PRESS('A', ((flags) & SHIFT) ? GDK_KEY_A : GDK_KEY_a, 38, flags)
#define PRESS_TAB(flags) PRESS(VK_TAB, ((flags) & SHIFT) ? GDK_KEY_ISO_Left_Tab : GDK_KEY_Tab, 23, flags)

/* "?" is typed with Shift: the item has it with or without Shift in its mask, as in AppKit (asked with key events of
   the system for "?", "!", ">" and "+"). Letters and keys which are the same with Shift are told apart by it. */
static void test_shifted_symbols_run_with_and_without_shift_in_the_mask(void) {
    shortcuts_begin();
    set_shortcuts(@"?", CTRL, nil, 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_EQ(PRESS_SLASH(CTRL), 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT | ALT), 0);
    set_shortcuts(@"?", CTRL | SHIFT, nil, 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_EQ(PRESS_SLASH(CTRL), 0);
    set_shortcuts(@"!", CTRL, nil, 0);
    ASSERT_EQ(PRESS('1', GDK_KEY_exclam, 10, CTRL | SHIFT), 1);
    set_shortcuts(@"+", CTRL, nil, 0);
    ASSERT_EQ(PRESS(VK_OEM_PLUS, GDK_KEY_plus, 21, CTRL | SHIFT), 1);
    ASSERT_EQ(PRESS(VK_OEM_PLUS, GDK_KEY_equal, 21, CTRL), 0);
    set_shortcuts(@"?", 0, nil, 0);
    ASSERT_EQ(PRESS_SLASH(SHIFT), 1);

    /* one item runs, and the one which names Shift goes first, wherever it is */
    set_shortcuts(@"?", CTRL, @"?", CTRL | SHIFT);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "second");

    /* what Shift does not change, or changes to another character */
    set_shortcuts(@",", CTRL, @"a", CTRL);
    ASSERT_EQ(PRESS_COMMA(CTRL | SHIFT), 0);
    ASSERT_EQ(PRESS_COMMA(CTRL), 1);
    ASSERT_EQ(PRESS_A(CTRL | SHIFT), 0);
    ASSERT_EQ(PRESS_A(CTRL), 1);
#ifndef _WIN32
    /* (Shift with Caps Lock types the small letter) */
    ASSERT_EQ(PRESS('A', GDK_KEY_a, 38, CTRL | SHIFT), 0);
#endif
    set_shortcuts(@" ", CTRL, function_key_string(NSF5FunctionKey), CTRL);
    ASSERT_EQ(PRESS(VK_SPACE, GDK_KEY_space, 65, CTRL | SHIFT), 0);
    ASSERT_EQ(PRESS(VK_F5, GDK_KEY_F5, 71, CTRL | SHIFT), 0);
    ASSERT_EQ(PRESS(VK_F5, GDK_KEY_F5, 71, CTRL), 1);
    shortcuts_end();
}

/* The item may name the key without Shift and Shift in its mask, as measured with key events of the system: "/" with
   Control and Shift is the key which types "?". It goes before an item with the "?" alone, wherever it is, and only one
   item runs. */
static void test_shifted_symbols_run_the_item_with_the_plain_key_and_shift(void) {
    shortcuts_begin();
    set_shortcuts(@"/", CTRL | SHIFT, nil, 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_EQ(PRESS_SLASH(CTRL), 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT | ALT), 0);
    set_shortcuts(@"1", SUPER | SHIFT, nil, 0);
    ASSERT_EQ(PRESS('1', GDK_KEY_exclam, 10, SUPER | SHIFT), 1);
    set_shortcuts(@"/", CTRL, nil, 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 0);
    set_shortcuts(@"/", CTRL | SHIFT, @"?", CTRL);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "first");
    set_shortcuts(@"?", CTRL, @"/", CTRL | SHIFT);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "second");
    set_shortcuts(@"/", CTRL | SHIFT, @"?", CTRL | SHIFT);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "second");
    /* Shift alone too, except with "/" */
    set_shortcuts(@"1", SHIFT, @"/", SHIFT);
    ASSERT_EQ(PRESS('1', GDK_KEY_exclam, 10, SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "first");
    ASSERT_EQ(PRESS('1', GDK_KEY_1, 10, 0), 0);
    ASSERT_EQ(PRESS_SLASH(SHIFT), 0);
    shortcuts_end();
}

#if !defined(_WIN32) && CR_GTK == 3
/* As GDK 3 answers on Wayland: for each level of a key it gives what the key types alone */
static gboolean wayland_keymap_entries(GdkKeymap *keymap, guint keycode, GdkKeymapKey **keys, guint **keyvals, gint *count) {
    if (!gdk_keymap_get_entries_for_keycode(keymap, keycode, keys, keyvals, count)) return FALSE;
    for (gint i = 0; i < *count; i++) {
        for (gint j = 0; j < *count; j++) {
            if ((*keys)[j].group == (*keys)[i].group && (*keys)[j].level == 0) (*keyvals)[i] = (*keyvals)[j];
        }
    }
    return TRUE;
}

static void test_shifted_symbols_on_wayland(void) {
    _cr_gtk_keymap_entries = wayland_keymap_entries;
    CRKey question = _crb_key_without_shift('?', 61), one = _crb_key_without_shift('!', 10), same = _crb_key_without_shift('/', 61);
    shortcuts_begin();
    set_shortcuts(@"/", CTRL | SHIFT, nil, 0);
    int performed = PRESS_SLASH(CTRL | SHIFT);
    shortcuts_end();
    uint32_t letters[8];
    BOOL russian = _crb_letters_in_layouts(38, letters, 8) > 0, other = _crb_layout_has_other_script(',', 61);
    _cr_gtk_keymap_entries = gdk_keymap_get_entries_for_keycode;
    ASSERT_EQ((int)question, '/');
    ASSERT_EQ((int)one, '1');
    ASSERT_EQ((int)same, '/');
    ASSERT_EQ(performed, 1);
    ASSERT_EQ((int)other, (int)russian); /* (where a Russian layout is installed) */
}
#endif

#ifdef _WIN32
/* The Spanish key right of the 0: º, with Shift ª */
static int ordinal_layout(UINT virtualKey, UINT scanCode, const BYTE *state, WCHAR *text, int size) {
    (void)scanCode;
    if (virtualKey != VK_OEM_5 || size < 1 || (state[VK_CONTROL] & 0x80)) return 0;
    text[0] = (state[VK_SHIFT] & 0x80) ? 0xAA : 0xBA;
    return 1;
}
#endif

/* A letter without case, which is typed with Shift, is like a symbol: the item has it with or without Shift in its mask
   (asked with key events which have the characters ª, ฤ, ჭ and أ) */
static void test_shifted_letters_without_case_run_with_and_without_shift_in_the_mask(void) {
    shortcuts_begin();
    int plain[2], shift[2], symbol;
#ifdef _WIN32
    _CRWin32LayoutTranslate layout = _cr_win32_layout_translate;
    _cr_win32_layout_translate = ordinal_layout;
#endif
#define PRESS_ORDINAL(flags) PRESS(VK_OEM_5, ((flags) & SHIFT) ? GDK_KEY_ordfeminine : GDK_KEY_masculine, 49, flags)
    set_shortcuts(@"ª", CTRL, nil, 0);
    plain[0] = PRESS_ORDINAL(CTRL | SHIFT);
    plain[1] = PRESS_ORDINAL(CTRL);
    set_shortcuts(@"ª", CTRL | SHIFT, nil, 0);
    shift[0] = PRESS_ORDINAL(CTRL | SHIFT);
    shift[1] = PRESS_ORDINAL(CTRL);
    set_shortcuts(@"ª", 0, nil, 0);
    symbol = PRESS_ORDINAL(SHIFT);
#ifdef _WIN32
    _cr_win32_layout_translate = layout;
#else
    /* the Thai layout, Shift+A */
    set_shortcuts(@"ฤ", CTRL, nil, 0);
    int thai = PRESS('A', GDK_KEY_Thai_ru, 38, CTRL | SHIFT);
#endif
    shortcuts_end();
    ASSERT_EQ(plain[0], 1);
    ASSERT_EQ(plain[1], 0);
    ASSERT_EQ(shift[0], 1);
    ASSERT_EQ(shift[1], 0);
    ASSERT_EQ(symbol, 1);
#ifndef _WIN32
    ASSERT_EQ(thai, 1);
#endif
}

/* A text field keeps the "?" which is typed into it */
static void test_shifted_symbol_stays_with_a_text_field(void) {
    KEView *view = shortcuts_begin();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 120, 24)];
    [view addSubview:field];
    pump();
    ASSERT_TRUE([g_shortcutWindow makeFirstResponder:field]);
    pump();
    set_shortcuts(@"?", 0, nil, 0);
    ASSERT_EQ(PRESS_SLASH(SHIFT), 0);
    set_shortcuts(@"?", CTRL, nil, 0);
    ASSERT_EQ(PRESS_SLASH(CTRL | SHIFT), 1);
    shortcuts_end();
}

/* Shift+Tab is a key of its own (NSBackTabCharacter) in the event; the item may name either character, with Shift */
static void test_shift_tab_runs_its_item(void) {
    shortcuts_begin();
    set_shortcuts(@"\x19", CTRL | SHIFT, nil, 0);
    ASSERT_EQ(PRESS_TAB(CTRL | SHIFT), 1);
    ASSERT_EQ(PRESS_TAB(CTRL), 0);
    set_shortcuts(@"\t", CTRL | SHIFT, nil, 0);
    ASSERT_EQ(PRESS_TAB(CTRL | SHIFT), 1);
    ASSERT_EQ(PRESS_TAB(CTRL), 0);
    set_shortcuts(@"\t", CTRL, @"\x19", CTRL | SHIFT);
    ASSERT_EQ(PRESS_TAB(CTRL), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "first");
    ASSERT_EQ(PRESS_TAB(CTRL | SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "second");
    /* without Control, Alt or Super the key moves the focus */
    set_shortcuts(@"\t", 0, @"\x19", SHIFT);
    ASSERT_EQ(PRESS_TAB(SHIFT), 0);
    ASSERT_EQ(PRESS_TAB(0), 0);
    shortcuts_end();
}

/* A Cyrillic layout: an item with a letter of the layout runs with Control, with Alt and alone, in both cases, as in
   AppKit; with Command AppKit only looks for the Latin letter of the place of the key. That one is found with Control
   too, after the letter of the layout. */
static void test_letters_of_other_scripts_run_their_items(void) {
    KEView *view = shortcuts_begin();
#ifdef _WIN32
    cr_test_use_russian_layout();
#endif
#define PRESS_EF(flags) PRESS('A', ((flags) & SHIFT) ? GDK_KEY_Cyrillic_EF : GDK_KEY_Cyrillic_ef, 38, flags)
    int small[6], capital[4], command[2], both, latin, punctuation[2], inField;
    set_shortcuts(@"ф", CTRL, @"ф", ALT);
    small[0] = PRESS_EF(CTRL);
    small[1] = PRESS_EF(ALT);
    small[2] = PRESS_EF(CTRL | SHIFT);
    set_shortcuts(@"ф", 0, @"ф", CTRL | SHIFT);
    small[3] = PRESS_EF(0);
    small[4] = PRESS_EF(CTRL | SHIFT);
    small[5] = PRESS_EF(CTRL);
    set_shortcuts(@"Ф", CTRL, @"Ф", ALT | SHIFT);
    capital[0] = PRESS_EF(CTRL | SHIFT);
    capital[1] = PRESS_EF(ALT | SHIFT);
    capital[2] = PRESS_EF(CTRL);
    capital[3] = PRESS_EF(ALT);
    set_shortcuts(@"ф", SUPER, nil, 0);
    command[0] = PRESS_EF(SUPER);
    set_shortcuts(@"a", SUPER, nil, 0);
    command[1] = PRESS_EF(SUPER);
    set_shortcuts(@"a", CTRL, nil, 0);
    latin = PRESS_EF(CTRL);
    set_shortcuts(@"a", CTRL, @"ф", CTRL);
    both = PRESS_EF(CTRL);
    NSString *bothRan = g_shortcutTarget->last;
    /* the key of the comma types б: with Shift it is not the comma alone */
    set_shortcuts(@",", CTRL, nil, 0);
#define PRESS_BE(flags) PRESS(VK_OEM_COMMA, ((flags) & SHIFT) ? GDK_KEY_Cyrillic_BE : GDK_KEY_Cyrillic_be, 59, flags)
    punctuation[0] = PRESS_BE(CTRL);
    punctuation[1] = PRESS_BE(CTRL | SHIFT);
    /* Select All of a text field is not taken away */
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 120, 24)];
    [view addSubview:field];
    pump();
    [g_shortcutWindow makeFirstResponder:field];
    pump();
    set_shortcuts(@"ф", CTRL, @"ф", 0);
    inField = PRESS_EF(CTRL) + PRESS_EF(0);
#ifdef _WIN32
    cr_test_use_us_layout();
#endif
    shortcuts_end();
    ASSERT_EQ(small[0], 1);
    ASSERT_EQ(small[1], 1);
    ASSERT_EQ(small[2], 0);
    ASSERT_EQ(small[3], 1);
    ASSERT_EQ(small[4], 1);
    ASSERT_EQ(small[5], 0);
    ASSERT_EQ(capital[0], 1);
    ASSERT_EQ(capital[1], 1);
    ASSERT_EQ(capital[2], 0);
    ASSERT_EQ(capital[3], 0);
    ASSERT_EQ(command[0], 0);
    ASSERT_EQ(command[1], 1);
    ASSERT_EQ(latin, 1);
    ASSERT_EQ(both, 1);
    ASSERT_STR_EQ(bothRan.UTF8String, "second");
    ASSERT_EQ(punctuation[0], 1);
    ASSERT_EQ(punctuation[1], 0);
    ASSERT_EQ(inField, 0);
}

#ifndef _WIN32
static void test_greek_letters_run_their_items(void) {
    shortcuts_begin();
    set_shortcuts(@"α", CTRL, @"Α", CTRL);
    ASSERT_EQ(PRESS('A', GDK_KEY_Greek_alpha, 38, CTRL), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "first");
    ASSERT_EQ(PRESS('A', GDK_KEY_Greek_ALPHA, 38, CTRL | SHIFT), 1);
    ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "second");
    shortcuts_end();
}
#endif

/* Is `letter` one of those which the event's key may stand for besides the typed one? */
static BOOL has_other_letter(NSEvent *event, uint32_t letter) {
    _CRKeyLetters other = _CROtherLettersOfKeyEvent(event);
    for (NSUInteger i = 0; i < other.count; i++) {
        if (other.letters[i] == letter) return YES;
    }
    return NO;
}

/* For the access keys of menus: the event of a key which the backend gives knows the Latin letter of the place of the
   key, also with Alt and with no modifier, and the letters of the layouts which are installed */
static void test_the_event_of_a_key_knows_its_other_letters(void) {
    KEView *view = shortcuts_begin();
#ifdef _WIN32
    cr_test_use_russian_layout();
#endif
    PRESS_EF(ALT);
    NSEvent *alt = view.last;
    view.last = nil;
    PRESS_EF(0);
    NSEvent *plain = view.last;
#ifdef _WIN32
    cr_test_use_us_layout();
#endif
    view.last = nil;
    PRESS_A(ALT);
    NSEvent *latin = view.last;
    view.last = nil;
    PRESS_TAB(CTRL);
    NSEvent *tab = view.last;
    shortcuts_end();
    ASSERT_TRUE(alt != nil && plain != nil && latin != nil && tab != nil);
    ASSERT_TRUE(check_string(alt.charactersIgnoringModifiers, 0x444));
    ASSERT_EQ(_CROtherLettersOfKeyEvent(alt).letters[0], 'a');
    ASSERT_EQ(_CROtherLettersOfKeyEvent(plain).letters[0], 'a');
    ASSERT_TRUE(!has_other_letter(latin, 'a'));
    ASSERT_EQ(_CROtherLettersOfKeyEvent(tab).count, 0);
    ASSERT_EQ(_CROtherLettersOfKeyEvent(_CRMakeKeyEvent(NSEventTypeKeyDown, 0x444, 0, 0)).count, 0);
    /* A Russian layout beside the active one: only where there is one */
    BOOL russian = NO;
#ifdef _WIN32
    /* (Wine lists layouts which it has no tables for: they all type Latin letters) */
    HKL layouts[16];
    int count = GetKeyboardLayoutList(16, layouts);
    BYTE state[256] = { 0 };
    WCHAR text[4] = { 0 };
    for (int i = 0; i < count; i++) {
        if (ToUnicodeEx('A', 0x1E, state, text, 4, 4, layouts[i]) == 1 && text[0] == 0x444) russian = YES;
    }
#else
    GdkKeymapKey *keys = NULL;
    int count = 0;
#if CR_GTK == 3
    gdk_keymap_get_entries_for_keyval(gdk_keymap_get_for_display(gdk_display_get_default()), GDK_KEY_Cyrillic_ef, &keys,
                                      &count);
#else
    gdk_display_map_keyval(gdk_display_get_default(), GDK_KEY_Cyrillic_ef, &keys, &count);
#endif
    russian = count > 0;
    g_free(keys);
#endif
    fprintf(stderr, "  a Russian layout is %s\n", russian ? "installed" : "not installed");
    ASSERT_EQ(has_other_letter(latin, 0x444), russian);
}

/* The keys above F12, up to F35 (Windows has key codes up to F24): the event, and the item which names them */
static void test_function_keys_above_f12(void) {
    /* the codes a Mac has: F13 to F20 */
    static const unsigned short codes[] = { 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A };
    for (int i = 12; i < 35; i++) {
        NSEvent *e = _CRMakeKeyEvent(NSEventTypeKeyDown, CRKeyF1 + i, 0, 0);
        ASSERT_TRUE(check_string(e.characters, (unichar)(NSF1FunctionKey + i)));
        ASSERT_TRUE(check_string(e.charactersIgnoringModifiers, (unichar)(NSF1FunctionKey + i)));
        ASSERT_EQ(e.modifierFlags, FN);
        ASSERT_EQ(e.keyCode, i < 20 ? codes[i - 12] : 0xFFFF);
    }
    shortcuts_begin();
#ifdef _WIN32
    int last = 24;
#else
    int last = 35;
#endif
    for (int n = 13; n <= last; n++) {
        NSString *equivalent = function_key_string((unichar)(NSF1FunctionKey + n - 1));
        set_shortcuts(equivalent, 0, equivalent, CTRL | SHIFT);
        ASSERT_EQ(PRESS(VK_F1 + n - 1, GDK_KEY_F1 + n - 1, 0, 0), 1);
        ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "first");
        ASSERT_EQ(PRESS(VK_F1 + n - 1, GDK_KEY_F1 + n - 1, 0, CTRL | SHIFT), 1);
        ASSERT_STR_EQ(g_shortcutTarget->last.UTF8String, "second");
        ASSERT_EQ(PRESS(VK_F1 + n - 1, GDK_KEY_F1 + n - 1, 0, CTRL), 0);
        ASSERT_EQ(PRESS(VK_F12, GDK_KEY_F12, 96, 0), 0);
    }
    shortcuts_end();
}

/* NSText.h's names of the two Enter keys */
static void test_enter_character_constants(void) {
    ASSERT_EQ(NSEnterCharacter, 0x0003);
    ASSERT_EQ(NSCarriageReturnCharacter, 0x000d);
    ASSERT_TRUE(check_string(_CRMakeKeyEvent(NSEventTypeKeyDown, CRKeyKeypadEnter, 0, 0).characters, NSEnterCharacter));
    ASSERT_TRUE(check_string(_CRMakeKeyEvent(NSEventTypeKeyDown, CRKeyReturn, 0, 0).characters,
                             NSCarriageReturnCharacter));
}

void run_key_events_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_editing_keys);
    RUN_TEST(test_arrow_keys);
    RUN_TEST(test_function_keys);
    RUN_TEST(test_keypad_keys);
    RUN_TEST(test_modifiers);
    RUN_TEST(test_key_equivalents_of_keys);
    RUN_TEST(test_forward_delete_runs_the_delete_item);
#ifdef _WIN32
    RUN_TEST(test_win32_keys);
    RUN_TEST(test_win32_key_codes_by_position);
#else
    RUN_TEST(test_gdk_keys);
    RUN_TEST(test_gdk_key_codes_by_position);
#endif
    RUN_TEST(test_keys_reach_key_down);
#ifdef _WIN32
    RUN_TEST(test_win32_held_key_repeats);
    RUN_TEST(test_win32_monitor_sees_typed_characters);
    RUN_TEST(test_win32_monitor_sees_keys_with_the_windows_key_in_a_field);
#endif
#ifndef _WIN32
    RUN_TEST(test_cyrillic_layout_control_key);
#endif
    RUN_TEST(test_enter_character_constants);
    RUN_TEST(test_shifted_symbols_run_with_and_without_shift_in_the_mask);
    RUN_TEST(test_shifted_symbols_run_the_item_with_the_plain_key_and_shift);
#if !defined(_WIN32) && CR_GTK == 3
    RUN_TEST(test_shifted_symbols_on_wayland);
#endif
    RUN_TEST(test_shifted_letters_without_case_run_with_and_without_shift_in_the_mask);
    RUN_TEST(test_shifted_symbol_stays_with_a_text_field);
    RUN_TEST(test_shift_tab_runs_its_item);
    RUN_TEST(test_letters_of_other_scripts_run_their_items);
#ifndef _WIN32
    RUN_TEST(test_greek_letters_run_their_items);
#endif
    RUN_TEST(test_the_event_of_a_key_knows_its_other_letters);
    RUN_TEST(test_function_keys_above_f12);
}
