#ifndef APEKITTEN_APPKIT_NSPANELS_H
#define APEKITTEN_APPKIT_NSPANELS_H

#import <AppKit/NSWindow.h>
#import <AppKit/NSViewController.h>
#import <AppKit/NSAlert.h>

static const NSModalResponse NSModalResponseCancel = 0;
static const NSModalResponse NSModalResponseOK = 1;
static const NSModalResponse NSModalResponseStop = -1000; /* ended without an answer */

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
};

@interface NSPanel : NSWindow
@property (nonatomic, assign, getter=isFloatingPanel) BOOL floatingPanel;
@property (nonatomic, assign) BOOL becomesKeyOnlyIfNeeded;
@property (nonatomic, assign) BOOL worksWhenModal;
@end

@interface NSSavePanel : NSPanel
@property (nonatomic, copy) NSString *nameFieldStringValue;
@property (nonatomic, copy) NSString *prompt;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSArray<NSString *> *allowedFileTypes;
@property (nonatomic, copy) NSArray *allowedContentTypes;
@property (nonatomic, strong) NSURL *directoryURL;
@property (nonatomic, assign) BOOL canCreateDirectories;
@property (nonatomic, assign, getter=isExtensionHidden) BOOL extensionHidden;
@property (nonatomic, assign) BOOL allowsOtherFileTypes;
@property (readonly, strong) NSURL *URL;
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

@interface NSPopover : NSResponder
@property (nonatomic, strong) NSViewController *contentViewController;
@property (nonatomic, assign) NSPopoverBehavior behavior;
@property (readonly, getter=isShown) BOOL shown;
- (void)showRelativeToRect:(NSRect)positioningRect ofView:(NSView *)positioningView preferredEdge:(NSRectEdge)preferredEdge;
- (void)close;
@end

@interface NSColorPanel : NSPanel
@property (nonatomic, strong) NSColor *color;
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
@property (nonatomic, assign) BOOL showsAlpha;
+ (NSColorPanel *)sharedColorPanel;
- (void)orderFront:(id)sender;
@end

@interface NSWorkspace : NSObject
+ (NSWorkspace *)sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
- (NSImage *)iconForFileType:(NSString *)fileType;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
- (void)recycleURLs:(NSArray<NSURL *> *)URLs
  completionHandler:(void (^)(NSDictionary<NSURL *, NSURL *> *newURLs, NSError *error))handler;
@end

#endif /* APEKITTEN_APPKIT_NSPANELS_H */
