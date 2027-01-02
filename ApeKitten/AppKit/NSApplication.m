/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSApplication: launching and terminating, the delegate, the windows' actions and their targets, over the event loop
   of the backend (backend/_crb_app.h). No toolkit header or type. */

#import "_CRWindow.h"
#import "NSImage.h"
#import "backend/_crb_status.h"
#import "backend/_crb_theme.h"
#import <objc/runtime.h>
#import <stdlib.h>

NSString *const NSApplicationWillBecomeActiveNotification = @"NSApplicationWillBecomeActiveNotification";
NSString *const NSApplicationDidBecomeActiveNotification = @"NSApplicationDidBecomeActiveNotification";
NSString *const NSApplicationWillResignActiveNotification = @"NSApplicationWillResignActiveNotification";
NSString *const NSApplicationDidResignActiveNotification = @"NSApplicationDidResignActiveNotification";
NSRunLoopMode const NSModalPanelRunLoopMode = @"NSModalPanelRunLoopMode";
NSRunLoopMode const NSEventTrackingRunLoopMode = @"NSEventTrackingRunLoopMode";

NSApplication *NSApp = nil;

static BOOL g_hasUI = NO;             /* there is a display */
static int g_openWindowCount = 0;
static BOOL g_inRun = NO;             /* inside -[NSApplication run], including the launch callbacks */
static BOOL g_terminateAsked = NO;    /* the delegate was asked and did not say "cancel" */
static BOOL g_terminateAsking = NO;   /* inside -applicationShouldTerminate: */
static BOOL g_terminateDone = NO;     /* the delegate was told that the application will terminate */
static BOOL g_sessionEnds = NO;       /* the system ends the program, whatever the delegate says */

void _CRAppWindowOpened(void) {
    g_openWindowCount++;
}

/* Returns NO if closing the last window triggered termination and the delegate cancelled it
   (e.g. background-jobs alert -> No), so the caller keeps the window open instead of leaving
   a headless process with no menu bar or dock to bring it back. */
BOOL _CRAppWindowClosed(void) {
    if (g_openWindowCount > 0) {
        g_openWindowCount--;
    }
    /* As on macOS, only a running application quits by itself: a program which uses windows without -run
       (a tool, a test) goes on after closing them. */
    if (g_openWindowCount == 0 && g_inRun && !g_terminateAsked && !g_terminateDone) {
        id<NSApplicationDelegate> del = NSApp.delegate;
        /* On Linux there is no global menu bar or Dock reopen, so closing the last window
           terminates the app unless the delegate explicitly opts out. */
        BOOL shouldTerminate = YES;
        if (del && [del respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)]) {
            shouldTerminate = [del applicationShouldTerminateAfterLastWindowClosed:NSApp];
        }
        if (shouldTerminate) {
            [NSApp terminate:nil];
            if (!g_terminateAsked && !g_terminateDone) {
                g_openWindowCount++;
                return NO;
            }
        }
    }
    return YES;
}

BOOL _CRApplicationIsTerminating(void) {
    return g_terminateDone;
}

BOOL _CRApplicationHasUI(void) {
    return g_hasUI;
}

BOOL _CRApplicationTerminateSignal(void) {
    if (g_terminateAsked || g_terminateDone) return NO;
    if (NSApp) {
        [NSApp terminate:nil];
    } else if (_crb_app_is_running()) {
        _crb_app_stop();
    }
    return YES;
}

NSString *_CRApplicationSessionRefusal(void) {
    /* (a program which ends already, with the delegate's consent, does not hold the session) */
    if (g_sessionEnds || g_terminateDone || _CRApplicationAwaitsTerminateReply()) return nil;
    id<NSApplicationDelegate> del = NSApp.delegate;
    if (![del respondsToSelector:@selector(applicationReasonToRefuseSessionEnd:)]) return nil;
    return [del applicationReasonToRefuseSessionEnd:NSApp];
}

BOOL _CRApplicationSessionEnds(void) {
    return g_sessionEnds;
}

void _CRApplicationSessionWillEnd(void) {
    g_sessionEnds = YES;
    _CRApplicationTerminateSignal();
}

BOOL _CRApplicationAwaitsTerminateReply(void) {
    return g_terminateAsked && !g_terminateAsking && !g_terminateDone;
}

/* --- Active or not --- */

static BOOL g_active = NO;            /* -isActive, as the notifications told */
static BOOL g_activeCheckWaits = NO;

/* The focus goes from one window to the next with a gap (the window manager picks the next one after a window was
   closed); while a dialog of the toolkit has it nothing tells when it leaves the program, so it is looked at again */
static const NSTimeInterval kActiveGap = 0.1, kActiveCheck = 0.25;

/* The delegate hears of it as in AppKit, as an observer */
static void _cr_post_active(NSString *name, SEL selector) {
    NSNotification *note = [NSNotification notificationWithName:name object:NSApp];
    id delegate = NSApp.delegate;
    if ([delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:NSApp];
}

BOOL _CRApplicationWillActivate(void) {
    if (g_active) return NO;
    _cr_post_active(NSApplicationWillBecomeActiveNotification, @selector(applicationWillBecomeActive:));
    g_active = YES;
    return YES;
}

void _CRApplicationDidActivate(void) {
    _cr_post_active(NSApplicationDidBecomeActiveNotification, @selector(applicationDidBecomeActive:));
}

static void _cr_check_active_after(NSTimeInterval delay) {
    if (g_activeCheckWaits) return;
    g_activeCheckWaits = YES;
    /* (also in a modal session) */
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *fired) {
        (void)fired;
        g_activeCheckWaits = NO;
        if (!g_active || _CRKeyWindow()) return;
        if (_CRSystemSaysActive()) {
            _cr_check_active_after(kActiveCheck);
            return;
        }
        _cr_post_active(NSApplicationWillResignActiveNotification, @selector(applicationWillResignActive:));
        g_active = NO;
        _CRMainWindowDeactivate();
        _cr_post_active(NSApplicationDidResignActiveNotification, @selector(applicationDidResignActive:));
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

void _CRApplicationLostKeyWindow(void) {
    if (g_active) _cr_check_active_after(kActiveGap);
}

/* One -runModalForWindow: which has not returned yet */
@interface _CRModalSession : NSObject {
@public
    NSWindow *window;
    NSInteger code; /* NSModalResponseContinue while it runs */
    int dialogs;    /* the dialogs of the toolkit which were open when it began */
}
@end

@implementation _CRModalSession
@end

static NSMutableArray<_CRModalSession *> *g_modalSessions; /* the innermost one last */

NSWindow *_CRModalWindow(void) {
    _CRModalSession *session = g_modalSessions.lastObject;
    return session ? session->window : nil;
}

static int g_modalDialogs; /* alerts and file panels which run with a loop of the toolkit */

void _CRModalDialogBegins(void) {
    g_modalDialogs++;
}

void _CRModalDialogEnded(void) {
    g_modalDialogs--;
}

BOOL _CRModalDialogHasTheKeys(void) {
    _CRModalSession *session = g_modalSessions.lastObject;
    return g_modalDialogs > (session ? session->dialogs : 0);
}

@interface NSApplication (CRLaunchFilesOfBackend)
- (void)_crOpenLaunchFiles;
@end

@implementation NSApplication

+(NSApplication *)sharedApplication {
    if (!NSApp) {
        g_hasUI = _crb_app_init();
        NSApp = [[NSApplication alloc] init];
        (void)[NSScreen mainScreen]; /* other threads see the screen which the main one saw last */
    }
    return NSApp;
}

- (BOOL)crHasDisplay {
    return g_hasUI;
}

- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy {
    (void)activationPolicy;
    return YES;
}

- (void)activateIgnoringOtherApps:(BOOL)flag {
    (void)flag;
}

- (void)run {
    _crb_app_debug_install();
    g_inRun = YES;
    id<NSApplicationDelegate> del = self.delegate;
    if (del && [del respondsToSelector:@selector(applicationWillFinishLaunching:)]) {
        NSNotification *willNotif = [NSNotification notificationWithName:@"NSApplicationWillFinishLaunchingNotification"
                                                                  object:self];
        [del applicationWillFinishLaunching:willNotif];
    }
    /* the files the program was started with, where the backend looks for them */
    if ([self respondsToSelector:@selector(_crOpenLaunchFiles)]) [self _crOpenLaunchFiles];
    if(del && [del respondsToSelector:@selector(applicationDidFinishLaunching:)]) {
        NSNotification *notif = [NSNotification notificationWithName:@"NSApplicationDidFinishLaunchingNotification"
                                                              object:self];
        [del applicationDidFinishLaunching:notif];
    }
    if (g_hasUI) {
        _crb_app_run();
    }
    _CRUserDefaultsSaveAll(); /* the program is about to end: what it changed is on the disk before it does */
    g_inRun = NO;
}

/* Ends the program: the delegate is told, then the run loop returns (-run) so that the program, which called it,
   can clean up and exit by itself. Without a running loop there is nothing to return to. */
static void _cr_terminate_now(NSApplication *app) {
    if (g_terminateDone) return;
    g_terminateDone = YES;
    for (NSWindow *window in _CRAllWindows()) [window _saveAutosavedFrame]; /* the windows still shown */
    id<NSApplicationDelegate> del = app.delegate;
    if (del && [del respondsToSelector:@selector(applicationWillTerminate:)]) {
        NSNotification *n = [NSNotification notificationWithName:@"NSApplicationWillTerminateNotification" object:app];
        [del applicationWillTerminate:n];
    }
    _CRStatusItemsRemoveAll();
    if (_crb_app_is_running()) {
        _crb_app_stop();
    } else {
        exit(0);
    }
}

void _CRApplicationSessionDidEnd(void) {
    if (NSApp) _cr_terminate_now(NSApp);
    _CRUserDefaultsSaveAll();
}

- (BOOL)isRunning {
    return _crb_app_is_running();
}

/* Asks the delegate; "later" waits for replyToApplicationShouldTerminate: */
- (void)terminate:(id)sender {
    (void)sender;
    if (g_terminateAsked || g_terminateDone) return;
    g_terminateAsked = YES;
    id<NSApplicationDelegate> del = self.delegate;
    NSApplicationTerminateReply reply = NSTerminateNow;
    if (del && [del respondsToSelector:@selector(applicationShouldTerminate:)]) {
        g_terminateAsking = YES;
        reply = [del applicationShouldTerminate:self];
        g_terminateAsking = NO;
    }
    if (reply == NSTerminateCancel) {
        g_terminateAsked = NO;
        return;
    }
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

- (NSWindow *)mainWindow { return _CRMainWindow(); }
/* As on macOS: the window whose -isKeyWindow is YES, nil while the program is not the active one */
- (NSWindow *)keyWindow { return _CRKeyWindow(); }
- (NSArray<NSWindow *> *)windows { return _CRAllWindows(); }
- (NSWindow *)modalWindow { return _CRModalWindow(); }

/* The window which carries the menu bar shows the new main menu at once, as in AppKit */
- (void)setMainMenu:(NSMenu *)mainMenu {
    if (_mainMenu == mainMenu) return;
    _mainMenu = mainMenu;
    _CRMenuBarsNeedRebuild();
}
- (NSAppearance *)effectiveAppearance { return [NSAppearance currentAppearance]; }
- (NSUserInterfaceLayoutDirection)userInterfaceLayoutDirection {
    return _crb_app_is_right_to_left() ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
}

static NSImage *g_iconImage = nil;

- (NSImage *)applicationIconImage { return g_iconImage; }

- (void)setApplicationIconImage:(NSImage *)image {
    g_iconImage = image;
    CGImageRef cg = _CRApplicationIconCGImage();
    for (NSWindow *window in _CRAllWindows()) {
        CRWindowPeer peer = [window _windowPeer];
        if (peer) _crb_window_set_icon(peer, cg);
    }
}

CGImageRef _CRApplicationIconCGImage(void) {
    return g_iconImage ? [g_iconImage CGImageForProposedRect:NULL context:nil hints:nil] : NULL;
}

static NSAppearance *g_appAppearance = nil;

- (NSAppearance *)appearance { return g_appAppearance; }

/* nil follows the desktop; a light or dark name pins the theme variant of the whole program (GTK has one theme
   for all windows, so there is no appearance of a single window) */
- (void)setAppearance:(NSAppearance *)appearance {
    g_appAppearance = appearance;
    NSString *name = [appearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    _crb_set_appearance(name == nil ? -1 : ([name isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0));
}
- (NSEvent *)currentEvent { return _CRCurrentEvent(); }
- (BOOL)isActive { return g_active; }

- (void)orderFrontStandardAboutPanel:(id)sender {
    (void)sender;
    [self orderFrontStandardAboutPanelWithOptions:@{}];
}

/* As in AppKit, the icon is the "ApplicationIcon" option, otherwise applicationIconImage (the backend shows the icon
   of the program when neither is there) */
- (void)orderFrontStandardAboutPanelWithOptions:(NSDictionary *)options {
    if (!options[@"ApplicationIcon"] && g_iconImage) {
        NSMutableDictionary *withIcon = options ? [options mutableCopy] : [NSMutableDictionary dictionary];
        withIcon[@"ApplicationIcon"] = g_iconImage;
        options = withIcon;
    }
    _crb_app_show_about_panel(options);
}

- (void)endSheet:(NSWindow *)sheetWindow {
    [self endSheet:sheetWindow returnCode:NSModalResponseStop];
}

/* The older sheet API, which names no parent */
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSInteger)returnCode {
    NSWindow *parent = _CRSheetParent(sheetWindow);
    if (parent) [parent endSheet:sheetWindow returnCode:returnCode];
    else [sheetWindow close];
}

/* A loop inside the one which runs, until the session is stopped or the program ends */
- (NSInteger)runModalForWindow:(NSWindow *)window {
    if (!window || !g_hasUI || g_sessionEnds) return NSModalResponseAbort;
    _CRModalSession *session = [[_CRModalSession alloc] init];
    session->window = window;
    session->code = NSModalResponseContinue;
    session->dialogs = g_modalDialogs;
    if (!g_modalSessions) g_modalSessions = [NSMutableArray array];
    [g_modalSessions addObject:session];
    if (!window.isVisible) [window center];
    [window makeKeyAndOrderFront:nil];
    _CRModalStateChanged();
    _CRTimersEnterModalMode();
    _crb_app_modal_begin();
    BOOL wasTerminating = g_terminateDone;
    while (session->code == NSModalResponseContinue) {
        BOOL alive;
        @autoreleasepool {
            alive = _crb_app_modal_wait();
        }
        if (!alive || (!wasTerminating && g_terminateDone)) break;
    }
    _crb_app_modal_end();
    _CRTimersLeaveModalMode();
    [g_modalSessions removeLastObject];
    _CRModalStateChanged();
    return session->code == NSModalResponseContinue ? NSModalResponseAbort : session->code;
}

- (void)stopModal {
    [self stopModalWithCode:NSModalResponseStop];
}

/* The loop returns when the event which called this has been handled */
- (void)stopModalWithCode:(NSInteger)returnCode {
    _CRModalSession *session = g_modalSessions.lastObject;
    if (!session) return;
    session->code = returnCode;
    _crb_app_modal_wake();
}

- (void)abortModal {
    [self stopModalWithCode:NSModalResponseAbort];
}

/* The first object that answers an action with no target, along the responder chain from a responder (a view,
   its controller, the views above it) up to the window, which is left to the caller */
static id _cr_find_in_chain(NSResponder *responder, SEL action) {
    for (int depth = 0; responder && depth < 128; depth++, responder = responder.nextResponder) {
        if ([responder isKindOfClass:[NSWindow class]]) break;
        if ([responder respondsToSelector:action]) return responder;
    }
    return nil;
}

/* The end of a window's chain: the window, its controller, its delegate */
static id _cr_find_in_window(NSWindow *window, SEL action) {
    if ([window respondsToSelector:action]) return window;
    id controller = window.windowController;
    if ([controller respondsToSelector:action]) return controller;
    id delegate = window.delegate;
    return [delegate respondsToSelector:action] ? delegate : nil;
}

static id _cr_find_in_app(SEL action) {
    if ([NSApp respondsToSelector:action]) return NSApp;
    id delegate = NSApp.delegate;
    return [delegate respondsToSelector:action] ? delegate : nil;
}

/* For the menu bar and the like, whose chain starts at the first responder. ApeKitten does not always know the
   first responder, so when its chain has no answer the views are searched from the content view down. */
static id _cr_find_in_views(NSView *view, SEL action, int depth) {
    if (!view || depth > 64) return nil;
    for (NSViewController *vc = [view _owningController]; vc; vc = vc.parentViewController) {
        if ([vc respondsToSelector:action]) return vc;
    }
    if ([view respondsToSelector:action] &&
        !([view respondsToSelector:@selector(_crSkipAsFallbackTargetForAction:)] &&
          [view _crSkipAsFallbackTargetForAction:action])) {
        return view;
    }
    for (NSView *sub in view.subviews) {
        id found = _cr_find_in_views(sub, action, depth + 1);
        if (found) return found;
    }
    return nil;
}

/* As AppKit (measured): the responder chain of the key window, then that of the main window if it is another one, then
   the program and its delegate. The answer to -targetForAction: is that, whatever the windows are busy with; when an
   action is sent, or an item validated (`sends`), a modal session for another window than the main one leaves only the
   key window, and a sheet of the main window leaves of that one only the window itself. */
static id _cr_find_target(SEL action, BOOL sends) {
    if (!action) return nil;
    NSWindow *key = _CRActiveWindow(), *main = _CRMainWindow();
    if (key) {
        id found = _cr_find_in_chain(key.firstResponder, action);
        if (found) return found;
        if ([key.contentViewController respondsToSelector:action]) return key.contentViewController;
        found = _cr_find_in_views(key.contentView, action, 0) ?: _cr_find_in_window(key, action);
        if (found) return found;
    }
    NSWindow *modal = sends ? _CRModalWindow() : nil;
    if (modal && modal != (main ?: key)) return nil;
    if (main && main != key) {
        /* (only the chain, not a search in all of its views: AppKit has none, and here the key window comes first) */
        if (sends && main.attachedSheet) {
            if ([main respondsToSelector:action]) return main;
        } else {
            id found = _cr_find_in_chain(main.firstResponder, action) ?: _cr_find_in_window(main, action);
            if (found) return found;
        }
    }
    return _cr_find_in_app(action);
}

/* As in AppKit, an item of a context menu starts the chain at the view the menu was opened on */
id _CRTargetForAction(SEL action, NSView *contextView) {
    if (!action) return nil;
    if (!contextView) return _cr_find_target(action, YES);
    return _cr_find_in_chain(contextView, action) ?: _cr_find_in_window(contextView.window, action) ?:
           _cr_find_in_app(action);
}

- (id)targetForAction:(SEL)action {
    return _cr_find_target(action, NO);
}

- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender {
    if (!action) return NO;
    id receiver = target ?: _cr_find_target(action, YES);
    if (receiver && [receiver respondsToSelector:action]) {
        /* an action returns nothing: called as such, not with -performSelector:, whose caller would retain whatever
           is left in the return register */
        IMP imp = class_getMethodImplementation(object_getClass(receiver), action);
        ((void (*)(id, SEL, id))(void *)imp)(receiver, action, sender);
        return YES;
    }
    return NO;
}

@end
