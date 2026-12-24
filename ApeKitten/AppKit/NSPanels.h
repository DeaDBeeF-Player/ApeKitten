/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSPANELS_H
#define APEKITTEN_APPKIT_NSPANELS_H

#import <AppKit/NSWindow.h>
#import <AppKit/NSViewController.h>
#import <AppKit/NSAlert.h>

NS_ASSUME_NONNULL_BEGIN

static const NSModalResponse NSModalResponseCancel = 0;
static const NSModalResponse NSModalResponseOK = 1;
static const NSModalResponse NSModalResponseStop = -1000; /* ended without an answer */
static const NSModalResponse NSModalResponseAbort = -1001; /* -abortModal, or the application terminating */
static const NSModalResponse NSModalResponseContinue = -1002; /* a modal session which has not been stopped */

typedef NS_ENUM(NSUInteger, NSRectEdge) {
    NSRectEdgeMinX = 0,
    NSRectEdgeMinY = 1,
    NSRectEdgeMaxX = 2,
    NSRectEdgeMaxY = 3
};

typedef NS_ENUM(NSInteger, NSPopoverBehavior) {
    NSPopoverBehaviorApplicationDefined = 0,
    NSPopoverBehaviorTransient = 1,
    NSPopoverBehaviorSemitransient = 2
} NS_SWIFT_NAME(NSPopover.Behavior);

@interface NSPanel : NSWindow
@property (nonatomic, assign, getter=isFloatingPanel) BOOL floatingPanel;
@property (nonatomic, assign) BOOL becomesKeyOnlyIfNeeded;
@property (nonatomic, assign) BOOL worksWhenModal;
@end

@interface NSSavePanel : NSPanel
@property (nonatomic, copy) NSString *nameFieldStringValue;
@property (null_unspecified, nonatomic, copy) NSString *prompt;
@property (null_unspecified, nonatomic, copy) NSString *message;
@property (nullable, nonatomic, copy) NSArray<NSString *> *allowedFileTypes;
@property (nonatomic, copy) NSArray *allowedContentTypes;
@property (nullable, nonatomic, strong) NSURL *directoryURL;
@property (nonatomic, assign) BOOL canCreateDirectories;
@property (nonatomic, assign, getter=isExtensionHidden) BOOL extensionHidden;
@property (nonatomic, assign) BOOL allowsOtherFileTypes;
@property (nullable, readonly, strong) NSURL *URL;
+ (NSSavePanel *)savePanel;
- (NSModalResponse)runModal;
- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse result))handler;
@end

@interface NSOpenPanel : NSSavePanel
@property (nonatomic, assign) BOOL canChooseFiles;
@property (nonatomic, assign) BOOL canChooseDirectories;
@property (nonatomic, assign) BOOL allowsMultipleSelection;
@property (readonly, copy) NSArray<NSURL *> *URLs;
+ (NSOpenPanel *)openPanel;
@end

@class NSPopover;

/* The notifications of the delegate calls (userInfo is empty; the object is the popover) */
extern NSString *const NSPopoverWillShowNotification NS_SWIFT_NAME(NSPopover.willShowNotification);
extern NSString *const NSPopoverDidShowNotification NS_SWIFT_NAME(NSPopover.didShowNotification);
extern NSString *const NSPopoverWillCloseNotification NS_SWIFT_NAME(NSPopover.willCloseNotification);
extern NSString *const NSPopoverDidCloseNotification NS_SWIFT_NAME(NSPopover.didCloseNotification);

@protocol NSPopoverDelegate <NSObject>
@optional
- (BOOL)popoverShouldClose:(NSPopover *)popover; /* asked by -performClose: only */
- (void)popoverWillShow:(NSNotification *)notification;
- (void)popoverDidShow:(NSNotification *)notification;
- (void)popoverWillClose:(NSNotification *)notification;
- (void)popoverDidClose:(NSNotification *)notification;
@end

@interface NSPopover : NSResponder
@property (nullable, nonatomic, strong) NSViewController *contentViewController;
/* ApplicationDefined (the default): stays until the app closes it. Transient: also closes on a click outside, when
   the application is left (Windows) and on Escape. Semitransient: closes on Escape, and on a click in the window of the
   positioning view (Windows; on GTK it stays). */
@property (nonatomic, assign) NSPopoverBehavior behavior;
@property (nonatomic, weak) id<NSPopoverDelegate> delegate;
/* The size of the content, when the app gives one; otherwise the content view's own size */
@property (nonatomic, assign) NSSize contentSize;
/* The rect of the positioning view the popover points at (an empty rect is the bounds of the view) */
@property (nonatomic, assign) NSRect positioningRect;
@property (nonatomic, assign) BOOL animates;
@property (readonly, getter=isShown) BOOL shown;
- (void)showRelativeToRect:(NSRect)positioningRect ofView:(NSView *)positioningView preferredEdge:(NSRectEdge)preferredEdge NS_SWIFT_NAME(show(relativeTo:of:preferredEdge:));
/* Closes the popover unless the delegate's popoverShouldClose: says no; -close closes it at once */
- (void)performClose:(nullable id)sender;
- (void)close;
@end

/* One window for the whole program, not modal. The action is sent for every change; during a drag for every step of it,
   with the mouse event as -[NSApplication currentEvent], and once more when the button is released (its event is
   NSEventTypeLeftMouseUp). With continuous NO only that last one is sent. A program which saves the colour should do it
   once at the end. */
@interface NSColorPanel : NSPanel
@property (nonatomic, strong) NSColor *color;
@property (nonatomic, weak) id target;
@property (nullable, nonatomic, assign) SEL action;
@property (nonatomic, assign) BOOL showsAlpha; /* YES at first */
@property (nonatomic, assign, getter=isContinuous) BOOL continuous; /* YES at first */
@property (class, readonly) BOOL sharedColorPanelExists;
@property (class, readonly, strong) NSColorPanel *sharedColorPanel;
- (void)orderFront:(nullable id)sender;
@end

@interface NSWorkspace : NSObject
@property (class, readonly, strong) NSWorkspace *sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
- (NSImage *)iconForFileType:(NSString *)fileType;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
- (void)recycleURLs:(NSArray<NSURL *> *)URLs
  completionHandler:(nullable void (^)(NSDictionary<NSURL *, NSURL *> *newURLs, NSError *error))handler;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSPANELS_H */
