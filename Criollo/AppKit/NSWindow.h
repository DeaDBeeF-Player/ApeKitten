#ifndef CRIOLLO_APPKIT_NSWINDOW_H
#define CRIOLLO_APPKIT_NSWINDOW_H

#import <Foundation/Foundation.h>
#import <AppKit/NSView.h>
#import <AppKit/NSAlert.h>

typedef NSUInteger NSWindowStyleMask;

enum {
    NSWindowStyleMaskBorderless = 0,
    NSWindowStyleMaskTitled = 1 << 0,
    NSWindowStyleMaskClosable = 1 << 1,
    NSWindowStyleMaskMiniaturizable = 1 << 2,
    NSWindowStyleMaskResizable = 1 << 3
};

typedef NS_ENUM(NSUInteger, NSBackingStoreType) {
    NSBackingStoreRetained = 0,
    NSBackingStoreNonretained = 1,
    NSBackingStoreBuffered = 2
};

typedef NS_OPTIONS(NSUInteger, NSWindowOcclusionState) {
    NSWindowOcclusionStateVisible = 1 << 1
};

typedef NS_ENUM(NSInteger, NSWindowTitleVisibility) {
    NSWindowTitleVisible = 0,
    NSWindowTitleHidden = 1
};

typedef NS_ENUM(NSInteger, NSWindowToolbarStyle) {
    NSWindowToolbarStyleAutomatic = 0,
    NSWindowToolbarStyleExpanded = 1,
    NSWindowToolbarStylePreference = 2,
    NSWindowToolbarStyleUnified = 3,
    NSWindowToolbarStyleUnifiedCompact = 4
};

@class NSToolbar;
@class NSButton;
@class NSViewController;
@class NSScreen;

@interface NSWindow : NSResponder

@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSView *contentView;
@property (nonatomic, strong) NSViewController *contentViewController;
@property (nonatomic, strong) NSToolbar *toolbar;
@property (nonatomic, weak) id delegate;
@property (nonatomic, assign) NSSize minSize;
@property (nonatomic, assign) NSSize maxSize;
@property (nonatomic, assign) NSWindowStyleMask styleMask;
@property (nonatomic, readonly) NSRect frame;
@property (nonatomic, readonly) CGFloat backingScaleFactor;
@property (nonatomic, readonly, strong) NSScreen *screen;
@property (nonatomic, readonly, weak) NSWindow *sheetParent;
@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, readonly) NSWindowOcclusionState occlusionState;
@property (nonatomic, assign, getter=isReleasedWhenClosed) BOOL releasedWhenClosed;
@property (nonatomic, assign) BOOL hidesOnDeactivate;
@property (nonatomic, assign) BOOL allowsToolTipsWhenApplicationIsInactive;
@property (nonatomic, assign) BOOL autorecalculatesKeyViewLoop;
@property (nonatomic, copy) NSString *frameAutosaveName;
@property (nonatomic, assign) NSInteger titlebarSeparatorStyle;
@property (nonatomic, assign) NSWindowToolbarStyle toolbarStyle;
@property (nonatomic, assign) NSWindowTitleVisibility titleVisibility;
@property (nonatomic, assign) BOOL titlebarAppearsTransparent;
@property (nonatomic, assign) BOOL movableByWindowBackground;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag;
- (void)center;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)orderFront:(id)sender;
- (void)orderOut:(id)sender;
- (BOOL)makeFirstResponder:(NSResponder *)responder;
- (void)close;
- (void)setFrame:(NSRect)frameRect display:(BOOL)flag;
- (void)setContentSize:(NSSize)size;
- (void)beginSheet:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler;
- (void)endSheet:(NSWindow *)sheetWindow;
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSModalResponse)returnCode;
- (NSButton *)standardWindowButton:(NSUInteger)b;

@end

#endif /* CRIOLLO_APPKIT_NSWINDOW_H */
