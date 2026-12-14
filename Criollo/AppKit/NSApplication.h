#ifndef CRIOLLO_APPKIT_NSAPPLICATION_H
#define CRIOLLO_APPKIT_NSAPPLICATION_H

#import <Foundation/Foundation.h>

@class NSApplication;
@class NSMenu;

typedef NS_ENUM(NSInteger, NSApplicationActivationPolicy) {
    NSApplicationActivationPolicyRegular = 0,
    NSApplicationActivationPolicyAccessory = 1,
    NSApplicationActivationPolicyProhibited = 2
};

@protocol NSApplicationDelegate <NSObject>
@optional
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender;
@end

@interface NSApplication : NSObject

@property (nonatomic, weak) id<NSApplicationDelegate> delegate;
@property (nonatomic, strong) NSMenu *mainMenu;

+ (NSApplication *)sharedApplication;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy;
- (void)activateIgnoringOtherApps:(BOOL)flag;
- (void)run;
- (void)terminate:(id)sender;

@end

extern NSApplication *NSApp;

#endif /* CRIOLLO_APPKIT_NSAPPLICATION_H */
