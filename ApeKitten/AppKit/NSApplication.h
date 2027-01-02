/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSAPPLICATION_H
#define APEKITTEN_APPKIT_NSAPPLICATION_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class NSApplication;
@class NSMenu;
@class NSWindow;
@class NSAppearance;
@class NSEvent;
@class NSImage;

typedef NS_ENUM(NSInteger, NSApplicationActivationPolicy) {
    NSApplicationActivationPolicyRegular = 0,
    NSApplicationActivationPolicyAccessory = 1,
    NSApplicationActivationPolicyProhibited = 2
} NS_SWIFT_NAME(NSApplication.ActivationPolicy);

typedef NS_ENUM(NSUInteger, NSApplicationTerminateReply) {
    NSTerminateCancel = 0,
    NSTerminateNow = 1,
    NSTerminateLater = 2
} NS_SWIFT_NAME(NSApplication.TerminateReply);

typedef NS_ENUM(NSInteger, NSUserInterfaceLayoutDirection) {
    NSUserInterfaceLayoutDirectionLeftToRight = 0,
    NSUserInterfaceLayoutDirectionRightToLeft = 1
};

@protocol NSApplicationDelegate <NSObject>
@optional
- (void)applicationWillFinishLaunching:(NSNotification *)notification;
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender NS_SWIFT_NAME(applicationShouldTerminateAfterLastWindowClosed(_:));
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender;
- (void)applicationWillTerminate:(NSNotification *)notification;
- (void)applicationWillBecomeActive:(NSNotification *)notification;
- (void)applicationDidBecomeActive:(NSNotification *)notification;
- (void)applicationWillResignActive:(NSNotification *)notification;
- (void)applicationDidResignActive:(NSNotification *)notification;
/* (never sent on Linux and Windows: there is no Dock, and the taskbar restores windows by itself) */
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag;
- (nullable NSMenu *)applicationDockMenu:(NSApplication *)sender;
/* The files the program is started with (Windows), before applicationDidFinishLaunching:; openFiles: when both */
- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename;
- (void)application:(NSApplication *)sender openFiles:(NSArray<NSString *> *)filenames;
/* ApeKitten extension, Windows only. The user's session is about to end, and nothing can be asked now: a text refuses that,
   and the system shows it to the user as the reason ("... is preventing shutdown"), who can end the session all the same.
   nil: the session may end. Asked again while the system shows the reason, which goes away with the first nil. (On macOS
   the program is asked with applicationShouldTerminate: then, and can ask the user itself.) */
- (nullable NSString *)applicationReasonToRefuseSessionEnd:(NSApplication *)sender;
@end

@interface NSApplication : NSObject

@property (nonatomic, weak) id<NSApplicationDelegate> delegate;
@property (nullable, nonatomic, strong) NSMenu *mainMenu;
@property (nullable, nonatomic, strong) NSMenu *windowsMenu;
@property (nullable, nonatomic, strong) NSMenu *servicesMenu;
@property (nullable, nonatomic, strong) NSMenu *helpMenu;
/* A window of the program has the focus of the desktop. When the focus leaves, the program waits a moment for one of its
   other windows to get it before it stops to be the active one. Known limit: when the user comes back straight to a dialog
   of the system or the toolkit (which is no NSWindow), the program is active only once a window of its own is. */
@property (nonatomic, readonly, getter=isActive) BOOL active;
/* As in AppKit: the window the user works in, which stays the main one while a panel, a sheet or another window which
   cannot be the main one is the key window. nil while the program is not the active one, and when the main window was
   closed while a panel is the key one. */
@property (nullable, nonatomic, readonly, strong) NSWindow *mainWindow;
/* nil while the program is not the active one, as in AppKit */
@property (nullable, nonatomic, readonly, strong) NSWindow *keyWindow;
@property (nonatomic, readonly, copy) NSArray<NSWindow *> *windows;
@property (nonatomic, readonly, strong) NSAppearance *effectiveAppearance;
/* The appearance of the whole application: NSAppearanceNameAqua (light), NSAppearanceNameDarkAqua (dark), nil for the
   system's (the desktop's dark preference). It switches the GTK theme variant of every window of the program. */
@property (nullable, nonatomic, strong) NSAppearance *appearance;
/* On Linux the direction of the toolkit, which follows the language of the desktop; on Windows that of the language which the
   program has chosen (+[NSBundle crUseLanguage:]), left to right without one.
   APEKITTEN STUB: only the menus of CRModernMenu.h follow it; the frames of the views in a window are never mirrored
   (docs/STUBS.md) */
@property (nonatomic, readonly) NSUserInterfaceLayoutDirection userInterfaceLayoutDirection;
@property (nullable, nonatomic, readonly, strong) NSEvent *currentEvent;
/* The icon of the program: on Windows the icon of every window (title bar, task bar, Alt+Tab), in the sizes the
   system asks for, also of the windows made later. nil (the default) takes the icon of the program's file. On Linux the
   windows have the icon of the theme with the program's name; this does not change it. */
@property (null_unspecified, nonatomic, strong) NSImage *applicationIconImage;

+ (NSApplication *)sharedApplication;
/* NO when the display could not be opened (Linux: a wrong DISPLAY, no desktop session). Nothing with a view can be made
   then: GTK ends the program. AppKit has no such question; a program asks it before its first window. */
@property (nonatomic, readonly) BOOL crHasDisplay;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy;
- (void)activateIgnoringOtherApps:(BOOL)flag NS_SWIFT_NAME(activate(ignoringOtherApps:));
- (void)run;
- (void)terminate:(nullable id)sender;
/* YES while -run is in its event loop */
@property (nonatomic, readonly, getter=isRunning) BOOL running;
- (void)replyToApplicationShouldTerminate:(BOOL)shouldTerminate;
- (void)endSheet:(NSWindow *)sheetWindow;
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSInteger)returnCode;
/* Shows the window (centred, if it was not visible) and runs a loop of its own until the session is stopped. Meanwhile
   the other windows take no input; the window's sheets and the panels with worksWhenModal do. Closing the window does
   not end the session. Sessions nest: the calls below mean the innermost one. */
- (NSInteger)runModalForWindow:(NSWindow *)window;
- (void)stopModal; /* NSModalResponseStop */
- (void)stopModalWithCode:(NSInteger)returnCode;
- (void)abortModal; /* NSModalResponseAbort */
@property (nullable, nonatomic, readonly, strong) NSWindow *modalWindow;
- (BOOL)sendAction:(SEL)action to:(nullable id)target from:(nullable id)sender;
/* Who would answer an action with no target: views, their controllers, the window, its controller and delegate, of the
   key window and then of the main one, the program, its delegate. (Sent to nil, an action does not reach the windows
   which a modal session or a sheet blocks, as in AppKit.) */
- (nullable id)targetForAction:(SEL)action;
- (void)orderFrontStandardAboutPanel:(nullable id)sender;
- (void)orderFrontStandardAboutPanelWithOptions:(NSDictionary *)optionsDictionary;

@end

/* Windows only (on Linux nobody answers these actions, and menus leave their items out). Hiding minimizes windows,
   which the taskbar brings back. */
@interface NSApplication (CRHiding)
@property (readonly, getter=isHidden) BOOL hidden;
- (void)hide:(nullable id)sender;
- (void)unhide:(nullable id)sender;
- (void)unhideWithoutActivation;
- (void)hideOtherApplications:(nullable id)sender;
- (void)unhideAllApplications:(nullable id)sender;
- (void)arrangeInFront:(nullable id)sender;
@end

extern NSApplication *_Null_unspecified NSApp;

/* Run loop modes: a timer which was added (-[NSRunLoop addTimer:forMode:]) only for the modal panel mode fires only in a
   modal session, one only for the event tracking mode only while the mouse is tracked, and one only for the default mode
   waits in both (see NSTimer.h). ApeKitten has no other use for them. */
extern NSRunLoopMode const NSModalPanelRunLoopMode NS_SWIFT_NAME(modalPanel);
extern NSRunLoopMode const NSEventTrackingRunLoopMode NS_SWIFT_NAME(eventTracking);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSAPPLICATION_H */
