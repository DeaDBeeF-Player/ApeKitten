/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSAPPLICATION_H
#define APEKITTEN_APPKIT_NSAPPLICATION_H

#import <Foundation/Foundation.h>

@class NSApplication;
@class NSMenu;
@class NSWindow;
@class NSAppearance;
@class NSEvent;

typedef NS_ENUM(NSInteger, NSApplicationActivationPolicy) {
    NSApplicationActivationPolicyRegular = 0,
    NSApplicationActivationPolicyAccessory = 1,
    NSApplicationActivationPolicyProhibited = 2
};

typedef NS_ENUM(NSUInteger, NSApplicationTerminateReply) {
    NSTerminateCancel = 0,
    NSTerminateNow = 1,
    NSTerminateLater = 2
};

@protocol NSApplicationDelegate <NSObject>
@optional
- (void)applicationWillFinishLaunching:(NSNotification *)notification;
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender;
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender;
- (void)applicationWillTerminate:(NSNotification *)notification;
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag;
@end

@interface NSApplication : NSObject

@property (nonatomic, weak) id<NSApplicationDelegate> delegate;
@property (nonatomic, strong) NSMenu *mainMenu;
@property (nonatomic, strong) NSMenu *windowsMenu;
@property (nonatomic, strong) NSMenu *servicesMenu;
@property (nonatomic, strong) NSMenu *helpMenu;
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly, strong) NSWindow *mainWindow;
@property (nonatomic, readonly, strong) NSWindow *keyWindow;
@property (nonatomic, readonly, copy) NSArray<NSWindow *> *windows;
@property (nonatomic, readonly, strong) NSAppearance *effectiveAppearance;
/* The appearance of the whole application: NSAppearanceNameAqua (light), NSAppearanceNameDarkAqua (dark), nil for the
   system's (the desktop's dark preference). It switches the GTK theme variant of every window of the program. */
@property (nonatomic, strong) NSAppearance *appearance;
@property (nonatomic, readonly, strong) NSEvent *currentEvent;

+ (NSApplication *)sharedApplication;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy;
- (void)activateIgnoringOtherApps:(BOOL)flag;
- (void)run;
- (void)terminate:(id)sender;
/* YES while -run is in its event loop */
@property (nonatomic, readonly, getter=isRunning) BOOL running;
- (void)replyToApplicationShouldTerminate:(BOOL)shouldTerminate;
- (void)endSheet:(NSWindow *)sheetWindow;
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSInteger)returnCode;
- (NSInteger)runModalForWindow:(NSWindow *)window;
- (void)stopModal;
- (void)stopModalWithCode:(NSInteger)returnCode;
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender;
/* Who would answer an action with no target: views, their controllers, the window, its delegate, the program */
- (id)targetForAction:(SEL)action;
- (void)orderFrontStandardAboutPanelWithOptions:(NSDictionary *)optionsDictionary;

@end

extern NSApplication *NSApp;

#endif /* APEKITTEN_APPKIT_NSAPPLICATION_H */
