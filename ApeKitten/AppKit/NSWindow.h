/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSWINDOW_H
#define APEKITTEN_APPKIT_NSWINDOW_H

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

typedef NS_ENUM(NSInteger, NSWindowTabbingMode) {
    NSWindowTabbingModeAutomatic = 0,
    NSWindowTabbingModePreferred = 1,
    NSWindowTabbingModeDisallowed = 2
};

@class NSToolbar;
@class NSButton;
@class NSViewController;
@class NSScreen;
@class NSColor;

@interface NSWindow : NSResponder

@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSView *contentView;
@property (nonatomic, strong) NSViewController *contentViewController;
@property (nonatomic, strong) NSToolbar *toolbar;
- (void)toggleToolbarShown:(id)sender;
@property (nonatomic, weak) id delegate;
/* The controller which has the window (set by NSWindowController); it is in the responder chain after the window */
@property (nonatomic, weak) NSResponder *windowController;
@property (nonatomic, assign) NSSize minSize;
@property (nonatomic, assign) NSSize maxSize;
@property (nonatomic, assign) NSWindowStyleMask styleMask;
@property (nonatomic, readonly) NSRect frame;
@property (nonatomic, readonly) CGFloat backingScaleFactor;
@property (nonatomic, readonly, strong) NSScreen *screen;
@property (nonatomic, readonly, weak) NSWindow *sheetParent;
@property (nonatomic, assign, getter=isVisible) BOOL visible;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, weak) NSView *initialFirstResponder;
@property (nonatomic, assign) NSWindowTabbingMode tabbingMode;
@property (nonatomic, readonly) NSWindowOcclusionState occlusionState;
@property (nonatomic, readonly, strong) NSUndoManager *undoManager;
@property (nonatomic, readonly, strong) id contentLayoutGuide;
@property (nonatomic, assign) CGFloat alphaValue;
@property (nonatomic, assign, getter=isOpaque) BOOL opaque;
@property (nonatomic, assign) NSInteger level;
@property (nonatomic, assign) BOOL ignoresMouseEvents;
@property (nonatomic, assign) BOOL hasShadow;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, readonly, weak) NSResponder *firstResponder;
@property (nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, readonly) NSRect contentLayoutRect;
@property (nonatomic, readonly, strong) NSWindow *attachedSheet;
@property (nonatomic, assign, getter=isExcludedFromWindowsMenu) BOOL excludedFromWindowsMenu;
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
- (void)makeKeyWindow;
- (void)setIsVisible:(BOOL)flag;
- (instancetype)animator;
- (void)orderFront:(id)sender;
- (void)orderFrontRegardless;
- (void)orderOut:(id)sender;
/* Cursor rects (see NSView): the view makes its rects again the next time the pointer position needs them. A window
   with disabled cursor rects uses none. */
- (void)invalidateCursorRectsForView:(NSView *)view;
- (void)resetCursorRects;
- (void)disableCursorRects;
- (void)enableCursorRects;
- (BOOL)areCursorRectsEnabled;
/* The pointer in window coordinates, wherever the pointer is (also when no event told the window) */
- (NSPoint)mouseLocationOutsideOfEventStream;
- (NSPoint)convertPointFromScreen:(NSPoint)point;
- (NSPoint)convertPointToScreen:(NSPoint)point;
- (NSRect)convertRectFromScreen:(NSRect)rect;
- (NSRect)convertRectToScreen:(NSRect)rect;
- (NSRect)frameRectForContentRect:(NSRect)contentRect;
- (BOOL)makeFirstResponder:(NSResponder *)responder;
- (void)close;
- (void)performClose:(id)sender;
- (void)setFrame:(NSRect)frameRect display:(BOOL)flag;
- (void)setFrame:(NSRect)frameRect display:(BOOL)displayFlag animate:(BOOL)animateFlag;
- (void)setContentSize:(NSSize)size;
- (void)sendEvent:(NSEvent *)event;
- (void)recalculateKeyViewLoop;
- (void)selectNextKeyView:(id)sender;
- (void)selectPreviousKeyView:(id)sender;
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask;
- (void)beginSheet:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler;
- (void)endSheet:(NSWindow *)sheetWindow;
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSModalResponse)returnCode;
- (NSButton *)standardWindowButton:(NSUInteger)b;

@end

#endif /* APEKITTEN_APPKIT_NSWINDOW_H */
