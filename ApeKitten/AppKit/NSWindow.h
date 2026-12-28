/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSWINDOW_H
#define APEKITTEN_APPKIT_NSWINDOW_H

#import <Foundation/Foundation.h>
#import <AppKit/NSView.h>
#import <AppKit/NSAlert.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(NSUInteger, NSWindowStyleMask) {
    NSWindowStyleMaskBorderless NS_SWIFT_NAME(borderless) = 0,
    NSWindowStyleMaskTitled = 1 << 0,
    NSWindowStyleMaskClosable = 1 << 1,
    NSWindowStyleMaskMiniaturizable = 1 << 2,
    NSWindowStyleMaskResizable = 1 << 3,
    NSWindowStyleMaskUtilityWindow = 1 << 4,
    NSWindowStyleMaskNonactivatingPanel = 1 << 7,
    NSWindowStyleMaskFullSizeContentView = 1 << 15
} NS_SWIFT_NAME(NSWindow.StyleMask);

typedef NS_ENUM(NSUInteger, NSBackingStoreType) {
    NSBackingStoreRetained = 0,
    NSBackingStoreNonretained = 1,
    NSBackingStoreBuffered = 2
} NS_SWIFT_NAME(NSWindow.BackingStoreType);

typedef NS_OPTIONS(NSUInteger, NSWindowOcclusionState) {
    NSWindowOcclusionStateVisible = 1 << 1
} NS_SWIFT_NAME(NSWindow.OcclusionState);

typedef NS_ENUM(NSInteger, NSWindowTitleVisibility) {
    NSWindowTitleVisible = 0,
    NSWindowTitleHidden = 1
} NS_SWIFT_NAME(NSWindow.TitleVisibility);

typedef NS_ENUM(NSInteger, NSWindowToolbarStyle) {
    NSWindowToolbarStyleAutomatic = 0,
    NSWindowToolbarStyleExpanded = 1,
    NSWindowToolbarStylePreference = 2,
    NSWindowToolbarStyleUnified = 3,
    NSWindowToolbarStyleUnifiedCompact = 4
} NS_SWIFT_NAME(NSWindow.ToolbarStyle);

typedef NS_ENUM(NSInteger, NSWindowTabbingMode) {
    NSWindowTabbingModeAutomatic = 0,
    NSWindowTabbingModePreferred = 1,
    NSWindowTabbingModeDisallowed = 2
} NS_SWIFT_NAME(NSWindow.TabbingMode);

@class NSToolbar;
@class NSButton;
@class NSViewController;
@class NSScreen;
@class NSColor;

@interface NSWindow : NSResponder <NSAnimatablePropertyContainer>

@property (nonatomic, copy) NSString *title;
@property (nullable, nonatomic, strong) NSView *contentView;
@property (nullable, nonatomic, strong) NSViewController *contentViewController;
@property (nullable, nonatomic, strong) NSToolbar *toolbar;
- (void)toggleToolbarShown:(nullable id)sender;
@property (nonatomic, weak) id delegate;
/* The controller which has the window (set by NSWindowController); it is in the responder chain after the window */
@property (nonatomic, weak) NSResponder *windowController;
/* The least and the largest size, of the frame and of the content: one limit, the one which is set last counts and the
   other one follows from it. As in AppKit the least size wins over the largest one, and what the content needs over both.
   The largest size limits the user, -zoom: and a saved frame, not the program (-setFrame:display:, -setContentSize:, the
   size the window was made with), and setting it does not change the window; a window which the program made larger can
   have the program's size until the user makes it smaller. The least size also limits the program (not in AppKit).
   APEKITTEN STUB: with GTK 4 the user can make a window larger than its largest size (docs/STUBS.md). */
@property (nonatomic, assign) NSSize minSize;
@property (nonatomic, assign) NSSize maxSize;
@property (nonatomic, assign) NSSize contentMinSize;
@property (nonatomic, assign) NSSize contentMaxSize;
@property (nonatomic, assign) NSWindowStyleMask styleMask;
@property (nonatomic, readonly) NSRect frame;
@property (nonatomic, readonly) CGFloat backingScaleFactor;
@property (nullable, nonatomic, readonly, strong) NSScreen *screen;
@property (nonatomic, readonly, weak) NSWindow *sheetParent;
@property (nonatomic, assign, getter=isVisible) BOOL visible;
@property (nonatomic, readonly, getter=isMiniaturized) BOOL miniaturized;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, readonly, getter=isMainWindow) BOOL mainWindow;
@property (nonatomic, weak) NSView *initialFirstResponder;
@property (nonatomic, assign) NSWindowTabbingMode tabbingMode;
@property (nonatomic, readonly) NSWindowOcclusionState occlusionState;
@property (nullable, nonatomic, readonly, strong) NSUndoManager *undoManager;
@property (nullable, nonatomic, readonly, strong) id contentLayoutGuide;
@property (nonatomic, assign) CGFloat alphaValue;
@property (nonatomic, assign, getter=isOpaque) BOOL opaque;
@property (nonatomic, assign) NSInteger level;
@property (nonatomic, assign) BOOL ignoresMouseEvents;
@property (nonatomic, assign) BOOL hasShadow;
@property (nullable, nonatomic, copy) NSString *identifier;
@property (nonatomic, readonly, weak) NSResponder *firstResponder;
@property (null_unspecified, nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, readonly) NSRect contentLayoutRect;
@property (nullable, nonatomic, readonly, strong) NSWindow *attachedSheet;
@property (nonatomic, assign, getter=isExcludedFromWindowsMenu) BOOL excludedFromWindowsMenu;
/* YES for a window, NO for a panel, as in AppKit. The application keeps a window while it is ordered in (shown) and
   lets go of it when it is ordered out or closed, also as in AppKit; the window then lives as long as the program has
   references to it. ApeKitten does not send AppKit's extra release on -close for YES: under ARC the program's references
   own the window (AppKit asks ARC programs to say NO for that reason), so the value changes nothing. */
@property (nonatomic, assign, getter=isReleasedWhenClosed) BOOL releasedWhenClosed;
/* YES for a panel (not for a non-activating one and the file panels), NO for a window, as in AppKit.
   APEKITTEN STUB: no effect with any backend, on purpose (docs/STUBS.md): programs on these desktops keep their panels on
   the screen while another program is the active one. */
@property (nonatomic, assign) BOOL hidesOnDeactivate;
@property (nonatomic, assign) BOOL allowsToolTipsWhenApplicationIsInactive;
@property (nonatomic, assign) BOOL autorecalculatesKeyViewLoop;
@property (nonatomic, copy) NSString *frameAutosaveName;
@property (nonatomic, assign) NSInteger titlebarSeparatorStyle;
@property (nonatomic, assign) NSWindowToolbarStyle toolbarStyle;
@property (nonatomic, assign) NSWindowTitleVisibility titleVisibility;
@property (nonatomic, assign) BOOL titlebarAppearsTransparent;
@property (nonatomic, assign, getter=isMovableByWindowBackground) BOOL movableByWindowBackground;

/* Not in AppKit: a window with a title bar which nothing has placed (no saved frame, no -center, -setFrameOrigin: and
   the like) first opens in the middle of the main window, or of the screen when there is no other window, whatever
   origin it was made with. For programs whose windows carry an origin which says nothing about the place they want. */
@property (nonatomic, assign) BOOL crCentersWhenFirstShown;

/* As in AppKit, the window first opens with the bottom left of its content at the origin, unless a saved frame, -center,
   -setFrameOrigin: or the like places it; one with a title bar is moved to where all of it can be reached, and made as
   small as the screen if it is larger and resizable, also later. Known limit: X11 places a window with its title bar,
   whose height is not known before the window is shown, so the content is lower than the origin by it. Where the platform
   does not let a program place its windows (Wayland), the system chooses the place. */
- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag NS_DESIGNATED_INITIALIZER;
- (void)center;
/* Moves the top left of the window to the point (zero: leaves it where it is) and returns the point for the next window,
   which keeps the title bars of both in sight */
- (NSPoint)cascadeTopLeftFromPoint:(NSPoint)topLeftPoint NS_SWIFT_NAME(cascadeTopLeft(from:));
/* The frame saved under a name (user defaults "NSWindow Frame <name>"): the position, and the size of a resizable
   window. A window with a -frameAutosaveName takes its saved frame when it is first shown, and saves it when it is
   hidden, closed and when the program ends. A frame which does not fit the screen (any more) is moved onto it, so that
   the title bar can be reached. */
- (BOOL)setFrameUsingName:(NSString *)name;
- (void)saveFrameUsingName:(NSString *)name;
- (void)makeKeyAndOrderFront:(nullable id)sender;
- (void)makeKeyWindow NS_SWIFT_NAME(makeKey());
- (void)setIsVisible:(BOOL)flag;
- (instancetype)animator;
- (void)orderFront:(nullable id)sender;
- (void)orderFrontRegardless;
/* Subclasses answer NO to keep the keyboard focus where it is: the window is then shown without taking the keys (also
   by -makeKeyAndOrderFront:) and is never the key window. The default is YES for every window (AppKit says NO for a
   borderless one). */
@property (readonly) BOOL canBecomeKeyWindow NS_SWIFT_NAME(canBecomeKey);
/* As in AppKit: YES for a window with a title bar while it is shown, NO for a panel and a sheet. A window which says NO
   does not carry the menu bar either. */
@property (readonly) BOOL canBecomeMainWindow NS_SWIFT_NAME(canBecomeMain);
/* The main window, whichever is the key one; for a window which cannot be it nothing happens (AppKit raises). While the
   program is not the active one: from when it is. */
- (void)makeMainWindow NS_SWIFT_NAME(makeMain());
/* The window became or stopped being the main one: these tell the delegate and the observers. For subclasses to override
   (and call super), not to be called. */
- (void)becomeMainWindow NS_SWIFT_NAME(becomeMain());
- (void)resignMainWindow NS_SWIFT_NAME(resignMain());
- (void)orderOut:(nullable id)sender;
/* Cursor rects (see NSView): the view makes its rects again the next time the pointer position needs them. A window
   with disabled cursor rects uses none. */
- (void)invalidateCursorRectsForView:(NSView *)view;
- (void)resetCursorRects;
- (void)disableCursorRects;
- (void)enableCursorRects;
@property (readonly) BOOL areCursorRectsEnabled;
/* The pointer in window coordinates, wherever the pointer is (also when no event told the window) */
@property (readonly) NSPoint mouseLocationOutsideOfEventStream;
- (NSPoint)convertPointFromScreen:(NSPoint)point;
- (NSPoint)convertPointToScreen:(NSPoint)point;
- (NSRect)convertRectFromScreen:(NSRect)rect NS_SWIFT_NAME(convertFromScreen(_:));
- (NSRect)convertRectToScreen:(NSRect)rect NS_SWIFT_NAME(convertToScreen(_:));
- (NSRect)frameRectForContentRect:(NSRect)contentRect;
- (BOOL)makeFirstResponder:(nullable NSResponder *)responder;
- (void)close;
- (void)performClose:(nullable id)sender;
/* What the Window menu sends. Whether the window really is minimized or zoomed is up to the window manager (the
   window tells it with -isMiniaturized once it is). -deminiaturize: shows a minimized window again. */
- (void)performMiniaturize:(nullable id)sender;
- (void)performZoom:(nullable id)sender;
- (void)miniaturize:(nullable id)sender;
- (void)deminiaturize:(nullable id)sender;
- (void)zoom:(nullable id)sender;
- (void)toggleFullScreen:(nullable id)sender;
/* YES for a window which is ordered in and not minimized, and which is on the screen the user looks at now: NO for a
   window which the system keeps off the screen (another workspace). Such a window is still -isVisible. */
@property (nonatomic, readonly, getter=isOnActiveSpace) BOOL onActiveSpace;
/* The frame is in screen coordinates, as in AppKit (points, Y up from the bottom left of the primary monitor): its
   origin is the bottom left of the window, its size is that of the content with the menu bar and toolbar the window
   shows itself (the title bar and the borders the system draws are not in it). The origin of a shown window is zero
   where the platform does not tell where windows are (Wayland).
   -setFrame:display: moves a window which has a place (it was shown, or placed with -center, -setFrameOrigin:,
   -setFrameTopLeftPoint: or a saved frame); for one which has none the origin replaces that of -initWithContentRect:.
   Where the platform does not let a program place its windows (Wayland), nothing moves. */
- (void)setFrame:(NSRect)frameRect display:(BOOL)flag;
/* With animateFlag a window which is on the screen gets the frame step by step, in -animationResizeTime: seconds.
   APEKITTEN STUB: it returns at once and the steps follow from the event loop; -frame has the frame of the moment. What the
   program does with the window meanwhile (another frame, a move, hiding it) comes after the last step. AppKit returns
   when the window has the frame, and handles no events until then. */
- (void)setFrame:(NSRect)frameRect display:(BOOL)displayFlag animate:(BOOL)animateFlag;
/* How long the way to this frame takes; as in AppKit (measured) up to 0.35 seconds, the same for a change of the place and
   of the size. A subclass can have it otherwise. */
- (NSTimeInterval)animationResizeTime:(NSRect)newFrame;
- (void)setFrameOrigin:(NSPoint)point;
- (void)setFrameTopLeftPoint:(NSPoint)point;
- (void)setContentSize:(NSSize)size;
- (void)sendEvent:(NSEvent *)event NS_SWIFT_NAME(sendEvent(_:));
- (void)recalculateKeyViewLoop;
- (void)selectNextKeyView:(nullable id)sender;
- (void)selectPreviousKeyView:(nullable id)sender;
- (nullable NSEvent *)nextEventMatchingMask:(NSEventMask)mask;
- (void)beginSheet:(NSWindow *)sheetWindow completionHandler:(nullable void (^)(NSModalResponse returnCode))handler;
- (void)endSheet:(NSWindow *)sheetWindow;
- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSModalResponse)returnCode;
- (nullable NSButton *)standardWindowButton:(NSUInteger)b;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSWINDOW_H */
