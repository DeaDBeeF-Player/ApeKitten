/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * A plugin DLL which uses libapekitten.dll, loaded by dll_host.c: a subclass of its classes, a category, selectors
 * which cross the two modules, the look of a control and an alert in a program without a manifest, and what is left
 * after the host has unloaded and loaded it again.
 */
#ifdef _WIN32

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <windows.h>
#include <commctrl.h>
#include <stdio.h>
#include <wchar.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static int g_failures;

#define CHECK(cond) do { \
    if (!(cond)) { \
        g_failures++; \
        printf("  FAIL dll-plugin %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    } \
} while (0)

/* what a window and a split view controller answer, which their headers do not declare */
@protocol CRPluginValidates <NSObject>
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

@interface NSString (CRPluginCategory)
- (NSString *)crPluginShout;
@end

@implementation NSString (CRPluginCategory)
- (NSString *)crPluginShout {
    return [self stringByAppendingString:@"!"];
}
@end

/* A subclass of a class of the DLL, with instance variables after those of the superclass */
@interface CRPluginView : NSView {
    int _number;
}
@property (nonatomic, copy) NSString *name;
- (int)number;
@end

@implementation CRPluginView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _number = 42;
        _name = [@"made in the plugin" copy];
    }
    return self;
}
- (int)number {
    return _number;
}
- (BOOL)isFlipped {
    return YES;
}
@end

@interface CRPluginTarget : NSObject
- (void)act:(id)sender;
@end

@implementation CRPluginTarget
- (void)act:(id)sender {
    (void)sender;
}
@end

static CRPluginView *g_kept;

typedef struct {
    const WCHAR *className;
    HWND found;
} Find;

static WINBOOL CALLBACK find_child(HWND hwnd, LPARAM lparam) {
    Find *find = (Find *)lparam;
    WCHAR name[32] = { 0 };
    GetClassNameW(hwnd, name, 32);
    if (_wcsicmp(name, find->className) == 0) {
        find->found = hwnd;
        return FALSE;
    }
    return TRUE;
}

static WINBOOL CALLBACK find_in_window(HWND hwnd, LPARAM lparam) {
    EnumChildWindows(hwnd, find_child, lparam);
    return !((Find *)lparam)->found;
}

/* A push button of an NSWindow is that of common controls 6, although the EXE has no manifest */
static void check_visual_style(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    window.releasedWhenClosed = NO;
    NSButton *button = [NSButton buttonWithTitle:@"Plugin" target:nil action:NULL];
    button.frame = NSMakeRect(10, 10, 100, 30);
    [window.contentView addSubview:button];
    [window makeKeyAndOrderFront:nil];
    _CRPlatformPumpMainLoop(100);

    Find find = { L"Button", NULL };
    EnumThreadWindows(GetCurrentThreadId(), find_in_window, (LPARAM)&find);
    CHECK(find.found != NULL);
    if (find.found) {
        /* only the buttons of version 6 know their ideal size (dll_host.c sees that its own do not) */
        SIZE ideal = { 0, 0 };
        CHECK(SendMessageW(find.found, BCM_GETIDEALSIZE, 0, (LPARAM)&ideal));
    }
    [window close];
}

static WINBOOL CALLBACK click_third_button(HWND hwnd, LPARAM lparam) {
    WCHAR name[32] = { 0 };
    GetClassNameW(hwnd, name, 32);
    if (IsWindowVisible(hwnd) && wcscmp(name, L"#32770") == 0) {
        PostMessageW(hwnd, TDM_CLICK_BUTTON, 102, 0); /* the buttons of an alert are 100, 101, ... */
        *(BOOL *)lparam = YES;
        return FALSE;
    }
    return TRUE;
}

/* Answers the alert once its dialog is there (the main queue runs in the dialog's loop too) */
static void answer_alert(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        BOOL answered = NO;
        EnumThreadWindows(GetCurrentThreadId(), click_third_button, (LPARAM)&answered);
        if (!answered) answer_alert();
    });
}

/* A task dialog needs common controls 6 */
static void check_alert(void) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"An alert of a plugin";
    [alert addButtonWithTitle:@"One"];
    [alert addButtonWithTitle:@"Two"];
    [alert addButtonWithTitle:@"Three"];
    answer_alert();
    CHECK([alert runModal] == NSAlertThirdButtonReturn);
}

static void check_classes(void) {
    CRPluginView *view = [[CRPluginView alloc] initWithFrame:NSMakeRect(1, 2, 30, 40)];
    CHECK(view.number == 42);
    CHECK(view.frame.origin.y == 2 && view.frame.size.height == 40);
    CHECK([view.name isEqualToString:@"made in the plugin"]);
    CHECK([view isKindOfClass:[NSView class]]);
    CHECK(class_getSuperclass([view class]) == [NSView class]);
    CHECK(objc_getClass("CRPluginView") == [CRPluginView class]);

    /* a class and a category of the DLL which no symbol of this module refers to: the linker has kept them */
    CHECK(objc_getClass("NSStatusItem") != Nil);
    CHECK([[NSString string] respondsToSelector:sel_registerName("sizeWithAttributes:")]);

    /* the category is on the strings of the DLL too */
    NSString *fromTheDll = [NSString stringWithFormat:@"%d, made in the DLL", 1];
    CHECK([fromTheDll respondsToSelector:@selector(crPluginShout)]);
    CHECK([[@"category" crPluginShout] isEqualToString:@"category!"]);
}

static void check_selectors(void) {
    SEL here = @selector(toggleToolbarShown:);
    SEL made = sel_registerName("toggleToolbarShown:");
    CHECK(here != made);
    CHECK(sel_isEqual(here, made));
    CHECK(!sel_isEqual(here, @selector(toggleSidebar:)));

    /* The DLL compares the selector of the plugin with its own: a window without a toolbar, and a split view
       controller without a pane which collapses, turn their items off */
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    window.releasedWhenClosed = NO;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Toolbar"
                                                  action:@selector(toggleToolbarShown:)
                                           keyEquivalent:@""];
    CHECK(![(id<CRPluginValidates>)window validateMenuItem:item]);
    item.action = @selector(toggleSidebar:);
    NSSplitViewController *split = [[NSSplitViewController alloc] init];
    CHECK(![(id<CRPluginValidates>)split validateMenuItem:item]);

    /* radio buttons whose actions have the same name belong together */
    CRPluginTarget *target = [[CRPluginTarget alloc] init];
    NSButton *first = [NSButton radioButtonWithTitle:@"One" target:target action:@selector(act:)];
    NSButton *second = [NSButton radioButtonWithTitle:@"Two" target:target action:sel_registerName("act:")];
    [window.contentView addSubview:first];
    [window.contentView addSubview:second];
    first.state = NSControlStateValueOn;
    second.state = NSControlStateValueOn;
    CHECK(first.state == NSControlStateValueOff);
    [window close];
}

/* phase: "first" after the plugin is loaded, "again" after it was unloaded and loaded once more. Returns the number of
   failures. */
__declspec(dllexport) int cr_plugin_run(const char *phase) {
    g_failures = 0;
    @autoreleasepool {
        [NSApplication sharedApplication];
        if (strcmp(phase, "first") == 0) {
            CHECK(g_kept == nil);
            g_kept = [[CRPluginView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
            check_classes();
            check_selectors();
            check_visual_style();
            check_alert();
        }
        else {
            /* nothing was unmapped: what the plugin kept is still there and works */
            CHECK(g_kept != nil);
            CHECK(g_kept.number == 42);
            CHECK([g_kept.name isEqualToString:@"made in the plugin"]);
            check_classes();
            check_selectors();
        }
        _CRPlatformPumpMainLoop(50);
    }
    return g_failures;
}

#endif /* _WIN32 */
