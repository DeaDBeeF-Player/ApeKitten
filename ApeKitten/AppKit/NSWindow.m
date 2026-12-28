/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSWindow: the life cycle, frame and title, key and main window, first responder, sheets and delegates, over the window
   peer (backend/_crb_window.h). No toolkit header or type. */

#import "_CRWindow.h"
#import "_CRAnimation.h"
#import "_CRControls.h"
#import "_CRMenuBarVisibility.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuController.h"
#import "backend/_crb_app.h"
#import "backend/_crb_popover.h"
#import "../Foundation/_CRLocalization.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <float.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSWindowWillCloseNotification = @"NSWindowWillCloseNotification";
NSString *const NSWindowDidBecomeKeyNotification = @"NSWindowDidBecomeKeyNotification";
NSString *const NSWindowDidResignKeyNotification = @"NSWindowDidResignKeyNotification";
NSString *const NSWindowDidBecomeMainNotification = @"NSWindowDidBecomeMainNotification";
NSString *const NSWindowDidResignMainNotification = @"NSWindowDidResignMainNotification";
NSString *const NSWindowDidResizeNotification = @"NSWindowDidResizeNotification";
NSString *const NSWindowDidChangeBackingPropertiesNotification = @"NSWindowDidChangeBackingPropertiesNotification";
NSString *const NSBackingPropertyOldScaleFactorKey = @"NSBackingPropertyOldScaleFactorKey";
NSString *const NSWindowDidChangeOcclusionStateNotification = @"NSWindowDidChangeOcclusionStateNotification";

/* A named plain view, used as a window's default content view */
@interface _CRAutoLayoutContainerView : NSView
@end

@implementation _CRAutoLayoutContainerView
@end

/* The window's outer frame view (contentView.superview), around the chrome and the content, so coordinate conversions
   and hitTest: through window.contentView.superview work as in AppKit */
@interface _CRWindowFrameView : NSView
- (instancetype)initWithRootPeer:(CRViewPeer)rootPeer window:(NSWindow *)window;
@end

@interface NSWindow (CRContentView)
- (void)_contentViewLeaves:(NSView *)view;
@end

@implementation _CRWindowFrameView
- (CRViewPeer)_createPeer { return NULL; }
- (instancetype)initWithRootPeer:(CRViewPeer)rootPeer window:(NSWindow *)window {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _peer = rootPeer;
        _window = window;
    }
    return self;
}
- (void)willRemoveSubview:(NSView *)subview {
    [super willRemoveSubview:subview];
    [_window _contentViewLeaves:subview];
}
@end

/* One -beginSheet:completionHandler: which has not ended yet */
@interface _CRSheetEntry : NSObject
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) void (^handler)(NSModalResponse);
@end

@implementation _CRSheetEntry
@end

@interface _CRHostedView : NSObject {
@public
    __weak NSView *view;
}
@end

@implementation _CRHostedView
@end

@interface NSWindow () {
@public
    CRWindowPeer _peer; /* NULL once the toolkit's window is gone */
    NSString *_title;
    NSView *_frameView;
    NSView *_contentView;
    NSToolbar *_toolbar;
    NSUndoManager *_undoManager; /* the window's own, made when it is first asked for and the delegate gives none */
    NSMutableArray *_toolbarItems;
    __weak NSView *_toolbarBar; /* the view with the items; _toolbarItems keeps it */
    _CRModernMenuController *_modernMenu; /* its bar is above the toolbar; nil: no menu bar, or one of the toolkit */
    __weak NSResponder *_firstResponderView;
    NSSize _minSize, _maxSize;           /* as the program gave them last: of the frame, or of the content */
    BOOL _minIsContent, _maxIsContent;   /* ... of the content (-contentMinSize, -contentMaxSize) */
    BOOL _minWasSet, _maxWasSet;
    BOOL _limitsWait;                    /* the backend gets the limits again from the event loop */
    NSRect _frameBeforeZoom;             /* a window with a largest size was zoomed to _zoomedSize; zero: it is not */
    NSSize _zoomedSize;
    /* the content area the program asked for, or the user gave the window since; the menu bar and toolbar come on top */
    NSSize _wantedContentSize;
    NSSize _toldFrameSize; /* the size of the frame which -windowDidResize: was sent for last */
    /* The size the system gave the window last which the delegate did not want, what it answered, when, and how many times
       in a row it was the same */
    NSSize _unwantedSize, _answeredSize;
    CFTimeInterval _answeredAt;
    int _sameAnswers;
    BOOL _changingChrome; /* the menu bar, the toolbar or the content is being replaced: the size in between is not kept */
    BOOL _chromeBuilt; /* the menu bar and the toolbar were made for the peer: a new content view needs no more */
    BOOL _countedOpen;
    NSUInteger _broughtToFront; /* when it last came to the front or got the keys: higher is later */
    BOOL _deallocating;    /* -dealloc runs: not to be handed out any more */
    BOOL _blockedByModal;  /* another window has a modal session */
    BOOL _sendEventForwardedToSuper;
    BOOL _cursorRectsDisabled;
    BOOL _changingFirstResponder;
    BOOL _keyNotified;             /* the last key window state the notifications told */
    BOOL _responderChosen;         /* -makeFirstResponder: was called (initialFirstResponder then does not apply) */
    BOOL _initialResponderDone;    /* initialFirstResponder was applied at the first show */
    CGFloat _backingScaleOverride; /* tests: the scale this window reports (0: the real one) */
    CGFloat _lastBackingScale;     /* the scale the observers were last told of (0: not asked yet) */
    /* The views which the window shows outside of its content view (-[NSView _setHostWindow:]); also some which have left */
    NSMutableArray<_CRHostedView *> *_hostedViews;
    /* Sheets of this window: the first one is attached, the others wait for their turn */
    NSMutableArray<_CRSheetEntry *> *_sheets;
    __weak NSWindow *_sheetParent; /* set while this window is attached to another one as its sheet */
    BOOL _positionChosen;        /* -center or a saved frame placed the window: it is not placed when first shown */
    BOOL _frameRestored;         /* its place is a saved one: the screen may have been another one then */
    BOOL _placementDone;         /* the window was shown once (its first place was chosen) */
    NSPoint _askedOrigin;        /* the bottom left the program gave with the size, for the first show */
    BOOL _miniaturized;          /* as the backend tells */
    BOOL _viewsShown;            /* what the view controllers were told of */
    BOOL _offScreen;             /* ordered in, but the system keeps it off the screen (another workspace, ...) */
    BOOL _orderedIn;             /* the program ordered it in (-orderFront:...) and has not ordered it out or closed it */
    NSWindow *_keptWhileOrderedIn; /* the window itself while it is ordered in: as in AppKit, the program need not */
    BOOL _ordersFront;           /* it is being ordered in: the toolkit may make it the active one before it is */
    BOOL _willResizeWaits;       /* the delegate will be asked about the size which the system gave the window */
    BOOL _changingShown;         /* this code shows or hides the window and settles that itself */
    NSWindowOcclusionState _occlusion; /* what the observers were told of last */
    /* The frame is on its way step by step, see -_crAnimationOfKey:goesTo: */
    BOOL _frameIsAnimated;
    BOOL _setsStep;             /* -setFrame:display: is called with one of the steps */
    NSRect _animatedTo;         /* where it goes, or went last */
    NSPoint _animatedOffset;    /* -_placementOffset when it began */
    NSSize _contentLeast;       /* the least size of the content, which the window may be smaller than on the way */
    CFTimeInterval _animatedAt; /* when it ended: a toolkit may tell of the last steps after that */
}
- (void)_endFrameAnimationAtTarget:(BOOL)atTarget;
- (void)_noteSizeAfterAnimation:(NSSize)size;
- (void)_noteLeastContent;
- (BOOL)_wasJustAnimated;
- (BOOL)_hasSheet:(NSWindow *)sheetWindow;
- (void)_presentSheet;
- (void)_detachSheet:(NSWindow *)sheetWindow;
- (void)_endAllSheets;
- (void)_dismissAsSheet;
- (void)_setFirstResponderInternal:(NSResponder *)responder;
- (void)_rebuildChrome;
- (void)_rebuildMenuBar;
- (void)_applyMenuBarVisibility;
- (void)_applyToolbarVisibility;
- (CGFloat)_chromeHeight;
- (void)_applyWantedContentSize;
- (void)_applySizeLimits;
- (void)_updateViewsShown;
- (void)_updateOcclusionState;
- (void)_setOrderedIn:(BOOL)orderedIn;
- (void)_setFrameSize:(NSSize)size;
@end

/* The windows that exist, in the order they were made, not retained: -[NSApplication windows], and so that a change to
   the main menu can reach every menu bar */
static __unsafe_unretained NSWindow **g_windows;
static int g_windowCount, g_windowCapacity;
/* The window that carries the main menu */
static __unsafe_unretained NSWindow *g_menuWindow;
/* The window most recently shown: where actions go when no window is the key one */
static __unsafe_unretained NSWindow *g_lastKeyWindow;
/* The main window, and the one which was it when the program stopped being the active one: it is again when it is active */
static __unsafe_unretained NSWindow *g_mainWindow, *g_mainWhenActive;
/* The last value of _broughtToFront */
static NSUInteger g_broughtToFront;

static void _cr_window_registry_add(NSWindow *w) {
    if (g_windowCount == g_windowCapacity) {
        int capacity = g_windowCapacity ? g_windowCapacity * 2 : 16;
        void *grown = realloc((void *)g_windows, (size_t)capacity * sizeof(*g_windows));
        if (!grown) return;
        g_windows = (__unsafe_unretained NSWindow **)grown;
        g_windowCapacity = capacity;
    }
    g_windows[g_windowCount++] = w;
}

static void _cr_window_registry_remove(NSWindow *w) {
    if (g_menuWindow == w) g_menuWindow = nil;
    if (g_lastKeyWindow == w) g_lastKeyWindow = nil;
    if (g_mainWindow == w) g_mainWindow = nil;
    if (g_mainWhenActive == w) g_mainWhenActive = nil;
    for (int i = 0; i < g_windowCount; i++) {
        if (g_windows[i] == w) {
            for (int j = i + 1; j < g_windowCount; j++) g_windows[j - 1] = g_windows[j]; /* keep the order */
            g_windowCount--;
            return;
        }
    }
}

NSArray<NSWindow *> *_CRAllWindows(void) {
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    for (int i = 0; i < g_windowCount; i++) {
        if (!g_windows[i]->_deallocating) [windows addObject:g_windows[i]];
    }
    return windows;
}

/* A modal session takes input away from every window but its own, that one's sheets, and the panels which say that
   they work when a modal session runs */
static BOOL _cr_window_is_blocked(NSWindow *window, NSWindow *modal) {
    for (NSWindow *w = window; w; w = w->_sheetParent ?: [w _crAttachedParent]) {
        if (w == modal) return NO;
    }
    return !([window respondsToSelector:@selector(worksWhenModal)] && [(NSPanel *)window worksWhenModal]);
}

void _CRModalStateChanged(void) {
    NSWindow *modal = _CRModalWindow();
    for (int i = 0; i < g_windowCount; i++) {
        NSWindow *w = g_windows[i];
        if (w->_deallocating) continue;
        BOOL blocked = modal && _cr_window_is_blocked(w, modal);
        if (blocked == w->_blockedByModal) continue;
        w->_blockedByModal = blocked;
        if (w->_peer) _crb_window_set_modal_blocked(w->_peer, blocked);
    }
}

void _CRWindowToolbarsChanged(void) {
    for (int i = 0; i < g_windowCount; i++) {
        [g_windows[i] _applyToolbarVisibility];
    }
}

NSWindow *_CRKeyWindow(void) {
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] isKeyWindow]) return g_windows[i];
    }
    return nil;
}

NSWindow *_CRActiveWindow(void) {
    return _CRKeyWindow() ?: (g_lastKeyWindow ?: g_menuWindow);
}

/* The window which has this one as a sheet, attached or waiting: for -[NSApp endSheet:], which names no parent */
NSWindow *_CRSheetParent(NSWindow *sheetWindow) {
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] _hasSheet:sheetWindow]) return g_windows[i];
    }
    return nil;
}

void _CRMenuBarsNeedRebuild(void) {
    for (int i = 0; i < g_windowCount; i++) {
        [g_windows[i] _rebuildMenuBar];
    }
}

/* (also a window which was closed or hidden with the bar in it) */
void _CRMenuBarVisibilityChanged(void) {
    for (int i = 0; i < g_windowCount; i++) {
        if (!g_windows[i]->_deallocating) [g_windows[i] _applyMenuBarVisibility];
    }
}

NSWindow *_CRMenuBarWindow(void) { return g_menuWindow; }

/* --- What the backend tells --- */

/* The window goes away as the key one, and nothing will tell that it is not any more: the program may be inactive now */
static void _cr_key_window_gone(NSWindow *win) {
    if (!win->_keyNotified) return;
    win->_keyNotified = NO;
    _CRApplicationLostKeyWindow();
}

void _CRWindowPeerDestroyed(NSWindow *win) {
    win->_peer = NULL;
    [win _setOrderedIn:NO];
    _cr_key_window_gone(win);
    if (win->_countedOpen) {
        win->_countedOpen = NO;
        _CRAppWindowClosed();
    }
}

/* The delegate hears of it as in AppKit, before the observers */
static void _cr_window_tell(NSWindow *win, NSString *name, SEL selector) {
    NSNotification *note = [NSNotification notificationWithName:name object:win];
    id delegate = win.delegate;
    if ([delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:win];
}

NSWindow *_CRMainWindow(void) {
    return g_mainWindow;
}

static void _cr_set_main_window(NSWindow *win) {
    NSWindow *old = g_mainWindow;
    if (old == win) return;
    g_mainWindow = win; /* (as in AppKit, the old one hears of it when the new one is the main window) */
    [old resignMainWindow];
    if (g_mainWindow == win) [win becomeMainWindow];
}

/* The window which is to be the main one with this one as the key window: it, or the one it is a sheet or a part of. nil
   if that cannot be the main window: the one which is stays. */
static NSWindow *_cr_main_window_for_key(NSWindow *win) {
    for (NSWindow *outer = win; outer; outer = outer->_sheetParent ?: [outer _crAttachedParent]) win = outer;
    return [win canBecomeMainWindow] ? win : nil;
}

void _CRMainWindowDeactivate(void) {
    g_mainWhenActive = g_mainWindow;
    _cr_set_main_window(nil);
}

/* The main window was minimized: as in AppKit another one becomes it, also while a panel is the key window */
static void _cr_main_window_minimized(void) {
    for (int i = g_windowCount - 1; i >= 0; i--) {
        NSWindow *w = g_windows[i];
        if (w != g_mainWindow && !w->_deallocating && [w isVisible] && [w canBecomeMainWindow]) {
            _cr_set_main_window(w);
            return;
        }
    }
    _cr_set_main_window(nil);
}

/* The window became or stopped being the active one: tell observers (views draw active/inactive colours) */
void _CRWindowKeyStateChanged(NSWindow *win, BOOL active) {
    if (active == win->_keyNotified) return; /* GTK notifies on every change of the property: tell only what changed */
    win->_keyNotified = active;
    if (!active) {
        [win->_modernMenu endSession]; /* (also without one: the release of Alt will not be seen) */
        _CRMenuBarLostKeys();
        _CRToolbarsNeedValidation(); /* the responder chain changed */
        _cr_window_tell(win, NSWindowDidResignKeyNotification, @selector(windowDidResignKey:));
        _CRApplicationLostKeyWindow();
        return;
    }
    g_lastKeyWindow = win;
    win->_broughtToFront = ++g_broughtToFront;
    _CRToolbarsNeedValidation();
    /* The order is AppKit's: the main window comes after the key one, but before it for a sheet and when the program
       becomes the active one */
    BOOL activated = _CRApplicationWillActivate();
    NSWindow *main = _cr_main_window_for_key(win);
    if (!main && activated && [g_mainWhenActive canBecomeMainWindow]) main = g_mainWhenActive;
    g_mainWhenActive = nil;
    BOOL mainFirst = activated || main != win;
    if (main && mainFirst) _cr_set_main_window(main);
    _cr_window_tell(win, NSWindowDidBecomeKeyNotification, @selector(windowDidBecomeKey:));
    /* (unless an observer has closed it, or gave the keys to another one) */
    if (main && !mainFirst && win->_keyNotified && [main canBecomeMainWindow]) _cr_set_main_window(main);
    if (activated) _CRApplicationDidActivate();
}

/* The order AppKit walks the views of one superview in (measured on macOS): those which overlap vertically from left
   to right, any others from the top down; each with its own views before the next. Views of one row overlap by most
   of their height: a few points of overlap (a window which is still settling its size lays out some views of a column
   a little late, so a search field above a list overlaps the list's top by 3 points) is not a row. */
static BOOL _cr_key_view_precedes(NSRect a, NSRect b) {
    CGFloat overlap = MIN(NSMaxY(a), NSMaxY(b)) - MAX(NSMinY(a), NSMinY(b));
    if (overlap > 0 && overlap * 2 > MIN(NSHeight(a), NSHeight(b))) return NSMinX(a) < NSMinX(b);
    return NSMinY(a) < NSMinY(b);
}

/* (Not a sort with a comparison function, which would want "precedes" to be transitive: a view can be in one row with two
   others which are not in one row with each other.) */
void _CRKeyViewOrder(const NSRect *rects, NSUInteger count, NSUInteger *order) {
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger at = 0;
        while (at < i && !_cr_key_view_precedes(rects[i], rects[order[at]])) at++;
        for (NSUInteger k = i; k > at; k--) order[k] = order[k - 1];
        order[at] = i;
    }
}

static NSView *_cr_first_key_view(NSView *view) {
    if (!view || view.hidden) return nil;
    if (_CRViewIsKeyViewCandidate(view)) return view;
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    if ([view isKindOfClass:[NSScrollView class]]) {
        NSView *document = [(NSScrollView *)view documentView];
        if (document) [views addObject:document];
    } else if ([view isKindOfClass:[NSTabView class]]) {
        NSView *page = [(NSTabView *)view selectedTabViewItem].view;
        if (page) [views addObject:page];
    } else {
        NSArray<NSView *> *subviews = view.subviews;
        NSUInteger count = subviews.count;
        NSRect *rects = malloc((count + 1) * sizeof(NSRect));
        NSUInteger *order = malloc((count + 1) * sizeof(NSUInteger));
        for (NSUInteger i = 0; i < count; i++) {
            rects[i] = [subviews[i] convertRect:subviews[i].bounds toView:nil];
            rects[i].origin.y = -NSMaxY(rects[i]); /* (the window's y points up) */
        }
        _CRKeyViewOrder(rects, count, order);
        for (NSUInteger i = 0; i < count; i++) [views addObject:subviews[order[i]]];
        free(rects);
        free(order);
    }
    for (NSView *sub in views) {
        NSView *found = _cr_first_key_view(sub);
        if (found) return found;
    }
    return nil;
}

void _CRWindowDidShow(NSWindow *win) {
    [win _applyWantedContentSize];
    /* the first time the window is shown, the view the program named gets the focus, unless it chose one itself */
    if (!win->_initialResponderDone) {
        win->_initialResponderDone = YES;
        NSView *initial = win.initialFirstResponder;
        if (initial && !win->_responderChosen && initial.window == win) [win makeFirstResponder:initial];
        if (!initial && !win->_responderChosen) {
            /* from the main loop: the views' places, which decide, are not there before the first layout */
            _crb_app_perform_when_idle(^{
                if (win->_responderChosen) return;
                NSView *view = _cr_first_key_view(win->_contentView);
                if (view) [win makeFirstResponder:view];
            });
        }
    }
}

void _CRWindowShowStateChanged(NSWindow *win, BOOL miniaturized) {
    if (win->_deallocating) return;
    win->_miniaturized = miniaturized;
    if (miniaturized && g_mainWindow == win) _cr_main_window_minimized();
    if (!win->_changingShown) [win _updateViewsShown];
}

/* Like AppKit's windows on another space: the window stays visible and its views stay in place (no viewDidDisappear),
   only the occlusion state tells that nothing of it can be seen */
void _CRWindowOnScreenChanged(NSWindow *win, BOOL onScreen) {
    if (win->_deallocating || win->_offScreen == !onScreen) return;
    win->_offScreen = !onScreen;
    __weak NSWindow *weakSelf = win;
    _crb_app_perform_when_idle(^{
        [weakSelf _updateOcclusionState];
    });
}

/* The windows whose frames are on their way: none, nearly always */
static int g_animatedFrames;

/* The size is that of a step of an animation, which GTK tells of later: neither the user nor the system chose it */
static BOOL _cr_is_animated_size(NSWindow *win, int width, int height) {
    if (win->_frameIsAnimated) return YES;
    return [win _wasJustAnimated] && (fabs(width - win->_animatedTo.size.width) >= 1.0 ||
                                      fabs(height - win->_animatedTo.size.height) >= 1.0);
}

BOOL _CRWindowCutsContent(NSView *view, NSSize *least) {
    if (g_animatedFrames == 0) return NO;
    NSWindow *win = view.window;
    if (!win || !win->_frameIsAnimated || win->_contentView != view) return NO;
    *least = win->_contentLeast;
    return YES;
}

/* The size becomes the one the window keeps: what is applied again when the window is shown or gets another menu bar,
   toolbar or content. A window which cannot be resized keeps the size the program gave it. */
void _CRWindowResized(NSWindow *win, int width, int height) {
    if (win->_deallocating || win->_changingChrome || !win->_peer || !(win.styleMask & NSWindowStyleMaskResizable) ||
        _cr_is_animated_size(win, width, height)) {
        return;
    }
    CGFloat contentHeight = height - [win _chromeHeight];
    if (width > 0 && contentHeight > 0.0) win->_wantedContentSize = NSMakeSize(width, contentHeight);
    /* (a window which the program made larger than its largest size does not grow again; not from inside the layout) */
    if (!win->_maxWasSet || win->_limitsWait) return;
    win->_limitsWait = YES;
    __weak NSWindow *weak = win;
    _crb_app_perform_when_idle(^{
        NSWindow *strong = weak;
        if (!strong) return;
        strong->_limitsWait = NO;
        [strong _applySizeLimits];
    });
}

NSSize _CRWindowWillResize(NSWindow *win, NSSize size) {
    id delegate = win->_deallocating ? nil : win.delegate;
    if (![delegate respondsToSelector:@selector(windowWillResize:toSize:)]) return size;
    return [(id<NSWindowDelegate>)delegate windowWillResize:win toSize:size];
}

void _CRWindowResizedBySystem(NSWindow *win, int width, int height) {
    CGFloat wantedHeight = win->_wantedContentSize.height + [win _chromeHeight];
    BOOL asked = fabs(width - win->_wantedContentSize.width) < 1.0 && fabs(height - wantedHeight) < 1.0;
    _CRWindowResized(win, width, height);
    if (asked || win->_deallocating || win->_changingChrome || win->_willResizeWaits ||
        _cr_is_animated_size(win, width, height) ||
        !(win.styleMask & NSWindowStyleMaskResizable) ||
        ![win.delegate respondsToSelector:@selector(windowWillResize:toSize:)]) {
        return;
    }
    win->_willResizeWaits = YES;
    __weak NSWindow *weak = win;
    _crb_app_perform_when_idle(^{
        NSWindow *strong = weak;
        if (!strong) return;
        strong->_willResizeWaits = NO;
        if (!strong->_peer || ![strong isVisible]) return;
        /* (the size the system gave the window: GTK 4 tells it before the window has it, so it is not in the frame yet) */
        NSSize size = NSMakeSize(strong->_wantedContentSize.width, strong->_wantedContentSize.height + [strong _chromeHeight]);
        NSSize wanted = _CRWindowWillResize(strong, size);
        if (NSEqualSizes(size, wanted)) return;
        /* The same size again and again right after the same answer: the window cannot have the answer (it is below the
           least size of the content, or the window manager decides), and would be asked for it for ever. Not at the first
           time: GTK 4 can tell the old size once more before the window gets the new one */
        CFTimeInterval now = CACurrentMediaTime();
        BOOL same = now - strong->_answeredAt < 0.5 && NSEqualSizes(size, strong->_unwantedSize) &&
                    NSEqualSizes(wanted, strong->_answeredSize);
        strong->_sameAnswers = same ? strong->_sameAnswers + 1 : 0;
        strong->_unwantedSize = size;
        strong->_answeredSize = wanted;
        strong->_answeredAt = now;
        if (strong->_sameAnswers < 3) [strong _setFrameSize:wanted];
    });
}

/* As in AppKit for every change of the size of the frame, whoever made it: also of a window which is not shown, and for
   a toolbar which comes or goes. Not for the first show, unless the window gets another size than it was asked to have. */
void _CRWindowFrameSizeChanged(NSWindow *win) {
    if (win->_deallocating || win->_changingChrome || !win->_peer) return;
    NSSize size = win.frame.size;
    if (NSEqualSizes(size, win->_toldFrameSize)) return;
    win->_toldFrameSize = size;
    NSNotification *note = [NSNotification notificationWithName:NSWindowDidResizeNotification object:win];
    id delegate = win.delegate;
    if ([delegate respondsToSelector:@selector(windowDidResize:)]) [delegate windowDidResize:note];
    [[NSNotificationCenter defaultCenter] postNotificationName:note.name object:win];
}

/* The new first responder is not told twice:-makeFirstResponder: sets _changingFirstResponder while it moves the focus
   itself. */
void _CRWindowFocusChanged(NSWindow *win, CRViewPeer focus) {
    NSView *target = nil;
    if (focus) {
        /* the focus is in a popover of the window: its views are not in the window's view tree (the toolkit may put
           the popover below the widget it points at), the first responder is the view of the popover (AppKit's popover
           has a window of its own, the focus is there) */
        NSView *content = _crb_popover_owner_of_focus(focus).contentViewController.view;
        target = [content _deepestViewContainingPeer:focus];
    }
    if (!target && focus && win->_contentView) target = [win->_contentView _deepestViewContainingPeer:focus];
    [win _setFirstResponderInternal:target];
}

BOOL _CRWindowIsChangingFirstResponder(NSWindow *win) {
    return win->_changingFirstResponder;
}

void _CRWindowGrabFocus(NSWindow *win, CRViewPeer peer) {
    win->_changingFirstResponder = YES;
    _crb_view_grab_focus(peer);
    win->_changingFirstResponder = NO;
}

@implementation NSWindow

@synthesize animations = _animations;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag {
    (void)backingStoreType;
    (void)flag;

    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
        _toolbarItems = [NSMutableArray array];
        _styleMask = style;
        _askedOrigin = contentRect.origin;
        BOOL panel = [self isKindOfClass:[NSPanel class]];
        _releasedWhenClosed = !panel; /* AppKit's defaults (see the header) */
        _hidesOnDeactivate = panel && !(style & NSWindowStyleMaskNonactivatingPanel) &&
                             ![self isKindOfClass:[NSSavePanel class]];
        _maxSize = NSMakeSize(FLT_MAX, FLT_MAX);
        _alphaValue = 1.0;
        if ([self _crIsListed]) _cr_window_registry_add(self);
        _peer = [self _crCreatePeerOfSize:contentRect.size];
        _CRScreensChanged(); /* (the peer may have the address of the one whose scale is kept) */
        if (_peer) {
            [self _applyClosable];
            CGImageRef icon = _CRApplicationIconCGImage();
            if (icon) _crb_window_set_icon(_peer, icon);
            _wantedContentSize = contentRect.size;
            _lastBackingScale = [self backingScaleFactor];
            _frameView = [[_CRWindowFrameView alloc] initWithRootPeer:_crb_window_retain_root_peer(_peer) window:self];

            _CRAutoLayoutContainerView *defaultContent = [[_CRAutoLayoutContainerView alloc] initWithFrame:contentRect];
            self.contentView = defaultContent;
            _toldFrameSize = self.frame.size;
        }
    }
    return self;
}

- (void)dealloc {
    _deallocating = YES;
    [_modernMenu invalidate];
    for (_CRSheetEntry *entry in _sheets) {
        if (entry.window->_peer && entry == _sheets.firstObject) [self _detachSheet:entry.window];
    }
    _cr_window_registry_remove(self);
    _changingFirstResponder = YES;
    _firstResponderView = nil;
    if (_peer) {
        CRWindowPeer peer = _peer;
        _peer = NULL;
        _chromeBuilt = NO;
        _crb_window_destroy(peer, (__bridge void *)self);
    }
    _cr_key_window_gone(self);
}

/* As in AppKit (measured) a window without NSWindowStyleMaskClosable has no close button, or a disabled one beside the
   others */
- (void)_applyClosable {
    const NSWindowStyleMask others = NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    _crb_window_set_closable(_peer, (_styleMask & NSWindowStyleMaskClosable) != 0, (_styleMask & others) != 0);
}

- (void)setStyleMask:(NSWindowStyleMask)styleMask {
    _styleMask = styleMask;
    if (_peer) [self _applyClosable];
}

- (BOOL)_crIsListed { return YES; }
- (CRWindowPeer)_crCreatePeerOfSize:(NSSize)size {
    return _crb_window_create((__bridge void *)self, size, (_styleMask & NSWindowStyleMaskResizable) ? YES : NO);
}

- (CRWindowPeer)_windowPeer { return _peer; }
- (BOOL)_isBlockedByModal { return _blockedByModal; }
- (NSWindow *)_crAttachedParent { return nil; }
- (BOOL)_crKeepsApplicationOpen { return YES; }
- (BOOL)_crLeavesPopoversOpen { return NO; }

/* The main menu belongs to the program's first window. The other windows (Preferences, dialogs) have none:
   a menu bar on each of them is not what a Mac program looks like. */
- (NSMenu *)_menuBarMenu {
    return (g_menuWindow == self && NSApp) ? NSApp.mainMenu : nil;
}

/* Replaces only the menu bar, after the main menu changed */
- (void)_rebuildMenuBar {
    if (!_peer) return;
    _crb_window_set_menu_visible(_peer, _CRMenuBarShows());
    NSMenu *menu = [self _menuBarMenu], *modern = [self _modernBarMenu];
    if (!modern) {
        BOOL had = _modernMenu != nil;
        [self _showModernMenuBar:nil];
        _crb_window_set_menu(_peer, menu);
        if (had) [self _applyWantedContentSize];
    } else if (_modernMenu) {
        _modernMenu.barMenu = modern; /* (the bar stays where it is) */
    } else {
        _crb_window_set_menu(_peer, nil);
        [self _showModernMenuBar:modern];
        [self _applyWantedContentSize];
    }
}

/* The frame stays, the content gets the room of the bar or gives it back. Also in a maximized window, whose content is to have
   the other height too when it is restored. */
- (void)_applyMenuBarVisibility {
    if (!_peer) return;
    int width, before = 0, after = 0;
    _crb_window_size(_peer, &width, &before);
    CGFloat chrome = [self _chromeHeight];
    BOOL wasChanging = _changingChrome;
    _changingChrome = YES;
    _crb_window_set_menu_visible(_peer, _CRMenuBarShows());
    _changingChrome = wasChanging;
    _crb_window_size(_peer, &width, &after); /* (the system's bar on Windows is not in it) */
    CGFloat more = chrome - [self _chromeHeight] + after - before;
    if (more == 0.0) return;
    if (_wantedContentSize.height + more > 0.0) _wantedContentSize.height += more;
    if (_maxWasSet || _minIsContent) [self _applySizeLimits];
    if (_placementDone) _CRWindowFrameSizeChanged(self);
}

/* The menu for a bar which ApeKitten draws, nil if there is none, or the toolkit shows it */
- (NSMenu *)_modernBarMenu {
    NSMenu *menu = [self _menuBarMenu];
    return menu && _CRModernMenusInUse() ? menu : nil;
}

- (_CRModernMenuController *)_modernMenu { return _modernMenu; }

/* Puts the bar above the toolbar, also again after the chrome was made anew; nil: takes it away */
- (void)_showModernMenuBar:(NSMenu *)menu {
    if (!menu && !_modernMenu) return;
    BOOL wasChanging = _changingChrome;
    _changingChrome = YES;
    if (menu) {
        if (!_modernMenu) _modernMenu = [[_CRModernMenuController alloc] initWithWindow:self];
        _modernMenu.barMenu = menu;
        NSView *bar = _modernMenu.bar;
        _crb_window_set_menu_view(_peer, [bar _peer]);
        if (bar->_hostWindow != self) [bar _setHostWindow:self];
    } else {
        _CRModernMenuController *old = _modernMenu;
        _modernMenu = nil;
        [old invalidate];
        _crb_window_set_menu_view(_peer, NULL);
        [old.bar _setHostWindow:nil];
    }
    _changingChrome = wasChanging;
}

/* The height of what is above the content inside the window: the menu bar and the toolbar */
- (CGFloat)_chromeHeight {
    return _peer ? _crb_window_chrome_height(_peer) : 0.0;
}

/* AppKit sizes a window by its content area; the toolkit sizes it with the chrome included.
   GTK4 automatically enforces the content view's Cassowary minimum size as a floor. */
- (void)_applyWantedContentSize {
    [self _applyWantedContentSizeAtOnce:YES];
}

- (void)_applyWantedContentSizeAtOnce:(BOOL)atOnce {
    if (!_peer || _wantedContentSize.width <= 0.0 || _wantedContentSize.height <= 0.0) return;
    [self _noteSizeAfterAnimation:NSMakeSize(_wantedContentSize.width, _wantedContentSize.height + [self _chromeHeight])];
    if (_maxWasSet || _minIsContent) [self _applySizeLimits]; /* (the chrome may have changed) */
    int width = (int)_wantedContentSize.width, height = (int)(_wantedContentSize.height + [self _chromeHeight]);
    if (atOnce) _crb_window_set_size(_peer, width, height);
    else _crb_window_fit(_peer, width, height);
    /* (now where the toolkit has done it at once, else it tells when it has) */
    if (_placementDone) _CRWindowFrameSizeChanged(self);
}

- (void)_rebuildChrome {
    if (!_peer) return;

    /* taking the content widget out of the window drops GTK's focus (GTK 4 sets it to nothing and notifies), and a
       window which is not shown yet picks its own when it is: the first responder is kept, and the focus put back on
       its widget when the content is in again */
    NSResponder *keepResponder = _firstResponderView;
    BOOL wasChanging = _changingFirstResponder;
    _changingFirstResponder = YES;
    _changingChrome = YES;
    NSView *oldBar = _toolbarBar;
    NSWindow *before = oldBar ? oldBar->_hostWindow : nil; /* where its views are: in the window, or in none while it is hidden */
    NSArray<NSView *> *toolbarViews = [self _keepToolbarViews];
    NSMenu *modern = [self _modernBarMenu];
    if (!modern) [self _showModernMenuBar:nil];
    _crb_window_set_menu_visible(_peer, _CRMenuBarShows());
    _crb_window_set_chrome(_peer, modern ? nil : [self _menuBarMenu], _toolbar, _toolbarItems,
                           _contentView ? [_contentView _peer] : NULL);
    if (modern) [self _showModernMenuBar:modern];
    _changingChrome = NO;
    _chromeBuilt = YES;
    [self _applyWantedContentSize];
    _changingFirstResponder = wasChanging;
    if (keepResponder) {
        NSView *view = [keepResponder isKindOfClass:[NSView class]] ? (NSView *)keepResponder : nil;
        CRViewPeer w = (view && view.window == self) ? [view _peer] : NULL;
        if (w) {
            _changingFirstResponder = YES;
            _crb_view_grab_focus(w);
            _changingFirstResponder = wasChanging;
        } else {
            [self _setFirstResponderInternal:nil]; /* its view is not in the window any more */
        }
    }
    /* the views of new items come into the window, those of removed items leave it; for the others nothing happened */
    _toolbarBar = _toolbarItems.lastObject; /* (_CRToolbarCreateView puts it there) */
    [self _hostToolbar];
    for (NSView *view in toolbarViews) [view _toolbar:oldBar wasBuiltInWindow:before];
}

/* As in AppKit the views of a hidden toolbar are in no window (they keep their superview) */
- (void)_hostToolbar {
    NSView *bar = _toolbarBar;
    if (!bar) return;
    BOOL visible = _toolbar.visible;
    bar->_outOfWindow = !visible;
    [bar _setHostWindow:visible ? self : nil];
}

/* The views in the toolbar, which is about to be built again: they are not told of the moves from now on. (The toolbar's
   own view is not kept: it has to go before its items get another one.) */
- (NSArray<NSView *> *)_keepToolbarViews {
    NSView *bar = _toolbarBar;
    if (!bar) return nil;
    NSArray<NSView *> *views = [bar->_subviews copy];
    for (NSView *view in views) view->_keptInToolbar = YES;
    bar->_hostWindow = nil;
    return views;
}

/* View > Show Toolbar / Hide Toolbar */
- (void)toggleToolbarShown:(id)sender {
    (void)sender;
    if (_toolbar) _toolbar.visible = !_toolbar.visible;
}

/* The title of the View menu's item says what it does now, as AppKit does for this window action */
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (sel_isEqual(menuItem.action, @selector(toggleToolbarShown:))) {
        if (!_toolbar) return NO;
        menuItem.title = _toolbar.visible ? _CRLocalized(@"Hide Toolbar") : _CRLocalized(@"Show Toolbar");
    }
    if (sel_isEqual(menuItem.action, @selector(performClose:))) {
        return _sheetParent || (self.styleMask & NSWindowStyleMaskClosable);
    }
    /* "Enter Full Screen" becomes "Exit Full Screen" while the window fills the screen, as in AppKit */
    if (sel_isEqual(menuItem.action, @selector(toggleFullScreen:)) && _peer) {
        menuItem.title = _crb_window_is_fullscreen(_peer) ? _CRLocalized(@"Exit Full Screen")
                                                          : _CRLocalized(@"Enter Full Screen");
    }
    /* Edit > Undo and Redo say what they undo or redo, as in AppKit */
    if (sel_isEqual(menuItem.action, @selector(undo:))) {
        NSUndoManager *um = self.undoManager;
        menuItem.title = um.undoMenuItemTitle;
        return um.canUndo;
    }
    if (sel_isEqual(menuItem.action, @selector(redo:))) {
        NSUndoManager *um = self.undoManager;
        menuItem.title = um.redoMenuItemTitle;
        return um.canRedo;
    }
    return YES;
}

- (void)_applyToolbarVisibility {
    if (_peer && _toolbar) {
        if (!_toolbar.visible && _toolbarBar) _CRViewDropFocus(self, _toolbarBar);
        _changingChrome = YES;
        _crb_window_set_toolbar_visible(_peer, _toolbar.visible);
        _changingChrome = NO;
        [self _applyWantedContentSize];
        [self _hostToolbar];
    }
}

- (NSString *)title { return _title; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    if (_peer && _title && !_sheetParent) {
        _crb_window_set_title(_peer, _title);
    }
}

/* --- The least and the largest size ---
   As in AppKit (measured) -minSize and -contentMinSize are one limit, the one which was set last counts, and the other one
   follows from it; so are -maxSize and -contentMaxSize. The least size wins over the largest one, and what the content
   needs over both. The largest size does not change the window by itself, and the program may make the window larger: it
   is for the user, for a zoom and for a saved frame. */

- (NSSize)minSize {
    return _minIsContent ? NSMakeSize(_minSize.width, _minSize.height + [self _chromeHeight]) : _minSize;
}

- (void)setMinSize:(NSSize)minSize {
    _minSize = minSize;
    _minIsContent = NO;
    _minWasSet = YES;
    [self _applySizeLimits];
}

- (NSSize)contentMinSize {
    return _minIsContent ? _minSize : NSMakeSize(_minSize.width, MAX(_minSize.height - [self _chromeHeight], 0.0));
}

- (void)setContentMinSize:(NSSize)size {
    _minSize = size;
    _minIsContent = _minWasSet = YES;
    [self _applySizeLimits];
}

- (NSSize)maxSize {
    return _maxIsContent ? NSMakeSize(_maxSize.width, _maxSize.height + [self _chromeHeight]) : _maxSize;
}

- (void)setMaxSize:(NSSize)maxSize {
    _maxSize = maxSize;
    _maxIsContent = NO;
    _maxWasSet = YES;
    [self _applySizeLimits];
}

- (NSSize)contentMaxSize {
    return _maxIsContent ? _maxSize : NSMakeSize(_maxSize.width, _maxSize.height - [self _chromeHeight]);
}

- (void)setContentMaxSize:(NSSize)size {
    _maxSize = size;
    _maxIsContent = _maxWasSet = YES;
    [self _applySizeLimits];
}

/* Gives the limits to the backend. The size which the window was asked to have is allowed too: the backends would hold
   the program to the largest size as well. */
- (void)_applySizeLimits {
    if (!_peer) return;
    NSSize min = self.minSize, max = self.maxSize;
    if (_minWasSet) _crb_window_set_min_size(_peer, (int)min.width, (int)min.height);
    if (!_maxWasSet) return;
    const CGFloat none = 30000.0; /* more than a window can have */
    CGFloat width = MAX(MAX(max.width, min.width), MAX(_wantedContentSize.width, 1.0));
    CGFloat height = MAX(MAX(max.height, min.height), MAX(_wantedContentSize.height + [self _chromeHeight], 1.0));
    _crb_window_set_max_size(_peer, width < none ? (int)width : 0, height < none ? (int)height : 0);
}

- (NSSize)_sizeInLimits:(NSSize)size {
    NSSize min = self.minSize, max = self.maxSize;
    return NSMakeSize(MAX(MIN(size.width, max.width), min.width), MAX(MIN(size.height, max.height), min.height));
}

- (NSView *)contentView { return _contentView; }
- (void)setContentView:(NSView *)contentView {
    /* as in AppKit nothing happens when it is the content already (it keeps the focus, and is not told of a move) */
    if (contentView && contentView == _contentView && contentView->_superview == _frameView) return;
    if (_contentView) {
        _CRViewDropFocus(self, _contentView);
        if (_peer && _chromeBuilt) {
            /* its peer goes first: told that it left, the view asks for its window */
            BOOL wasChangingResponder = _changingFirstResponder, wasChangingChrome = _changingChrome;
            _changingFirstResponder = _changingChrome = YES;
            _crb_window_set_content(_peer, NULL);
            _changingFirstResponder = wasChangingResponder;
            _changingChrome = wasChangingChrome;
        }
        NSView *old = _contentView;
        if (old->_superview == _frameView) {
            old->_window = nil; /* (it is still in the window by the frame view) */
            [old _setSuperview:nil];
        } else {
            [old _setWindow:nil];
        }
    }
    _contentView = contentView;
    if (_contentView) {
        /* it may come out of another view, or be the content of another window */
        [_contentView _moveToSuperview:_frameView leaves:YES arrives:NO];
        [_contentView _setWindow:self];
    }
    if (_peer && _chromeBuilt) {
        /* only the content changes: the menu bar and the toolbar are not made again (they would flash, and lose
           their state); the focus follows as in _rebuildChrome */
        NSResponder *keepResponder = _firstResponderView;
        BOOL wasChanging = _changingFirstResponder;
        _changingFirstResponder = YES;
        _changingChrome = YES;
        _crb_window_set_content(_peer, _contentView ? [_contentView _peer] : NULL);
        _changingChrome = NO;
        [self _noteLeastContent];
        /* (as in AppKit the window makes room for it with the next layout only) */
        [self _applyWantedContentSizeAtOnce:NO];
        _changingFirstResponder = wasChanging;
        if (keepResponder) {
            NSView *view = [keepResponder isKindOfClass:[NSView class]] ? (NSView *)keepResponder : nil;
            CRViewPeer w = (view && view.window == self) ? [view _peer] : NULL;
            if (w) {
                _changingFirstResponder = YES;
                _crb_view_grab_focus(w);
                _changingFirstResponder = wasChanging;
            } else {
                [self _setFirstResponderInternal:nil];
            }
        }
        return;
    }
    [self _rebuildChrome];
}

/* The content view is taken out by -removeFromSuperview, or goes into another view or window: as in AppKit the window has
   none then. What is told of the move follows from the frame view, which the view is still in. */
- (void)_contentViewLeaves:(NSView *)view {
    if (view != _contentView) return;
    _CRViewDropFocus(self, view); /* (while its peer is still in the window) */
    _contentView = nil;
    view->_window = nil;
    if (!_peer) return;
    BOOL wasChanging = _changingChrome;
    _changingChrome = YES;
    _crb_window_set_content(_peer, NULL);
    _changingChrome = wasChanging;
    [self _applyWantedContentSize];
}

- (void)setContentViewController:(NSViewController *)contentViewController {
    _contentViewController = contentViewController;
    if (contentViewController && contentViewController.view) {
        self.contentView = contentViewController.view;
    }
}

/* The origin is the bottom left of the window on the screen, which is the origin of window coordinates (the content
   reaches the bottom of the window); see the header for what is not known */
- (NSRect)frame {
    int w = 0, h = 0;
    if (_peer) _crb_window_size(_peer, &w, &h);
    NSPoint origin = [self _hasPlace] ? [self _screenOrigin] : _askedOrigin;
    /* a window which has no size yet (not shown: GTK 3 says 1 x 1) is as large as it is asked to be */
    CGFloat width = w > 1 ? (CGFloat)w : (_wantedContentSize.width > 0.0 ? _wantedContentSize.width : _minSize.width);
    CGFloat height = h > 1 ? (CGFloat)h
                           : (_wantedContentSize.height > 0.0 ? _wantedContentSize.height + [self _chromeHeight]
                                                              : self.minSize.height);
    return NSMakeRect(origin.x, origin.y, width, height);
}

/* The window was shown once, or the program placed it */
- (BOOL)_hasPlace {
    return _placementDone || _positionChosen;
}

- (BOOL)_placeWasChosen { return _positionChosen; }

/* The platform places the top left of the window with its title bar and borders (_crb_window_move_to), and tells where
   that is: what lies between it and the top left of the frame, measured on the window as it is now (before a change of
   its size). Zero where the platform does not tell. */
- (NSPoint)_placementOffset {
    /* (the place and the size which GTK tells while they change do not fit together) */
    if (_frameIsAnimated || [self _wasJustAnimated]) return _animatedOffset;
    int w = (int)_wantedContentSize.width, h = (int)(_wantedContentSize.height + [self _chromeHeight]);
    NSPoint topLeft, now;
    if (!_peer || !_crb_window_top_left(_peer, w, h, &topLeft) ||
        !_crb_window_screen_origin(_peer, _contentView ? [_contentView _peer] : NULL, &now)) {
        return NSZeroPoint;
    }
    return NSMakePoint(topLeft.x - now.x, topLeft.y - (now.y + self.frame.size.height));
}

/* Moves the window so that the bottom left of a frame of this height is at origin */
- (void)_moveFrameToOrigin:(NSPoint)origin height:(CGFloat)height {
    if (!_peer || _sheetParent) return;
    NSPoint offset = [self _placementOffset];
    _animatedTo.origin = origin;
    _crb_window_move_to(_peer, NSMakePoint(origin.x + offset.x, origin.y + height + offset.y),
                        (int)_wantedContentSize.width, (int)height);
    _positionChosen = YES;
}

/* The height which the window has, or gets from the last step of an animation */
- (CGFloat)_heightForMove {
    [self _endFrameAnimationAtTarget:YES];
    return [self _wasJustAnimated] ? _animatedTo.size.height : self.frame.size.height;
}

- (void)setFrameOrigin:(NSPoint)point {
    [self _moveFrameToOrigin:point height:[self _heightForMove]];
}

- (void)setFrameTopLeftPoint:(NSPoint)point {
    CGFloat height = [self _heightForMove];
    [self _moveFrameToOrigin:NSMakePoint(point.x, point.y - height) height:height];
}

/* --- The frame is animated (_CRAnimation.h) --- */

- (id)_crAnimatedValueForKey:(NSString *)key {
    if (![key isEqualToString:@"frame"]) return [super _crAnimatedValueForKey:key];
    return [NSValue valueWithRect:self.frame];
}

- (void)_crSetAnimatedValue:(id)value forKey:(NSString *)key {
    if (![key isEqualToString:@"frame"]) {
        [super _crSetAnimatedValue:value forKey:key];
        return;
    }
    BOOL before = _setsStep;
    _setsStep = YES;
    [self setFrame:[value rectValue] display:YES];
    _setsStep = before;
}

- (BOOL)_crTellsOfNewValueForKey:(NSString *)key { return [key isEqualToString:@"frame"]; }

/* (where the frame cannot be seen, or the system decides about it) */
- (BOOL)_crShowsAnimationOfKey:(NSString *)key {
    if (![key isEqualToString:@"frame"]) return [super _crShowsAnimationOfKey:key];
    return _peer && _placementDone && !_offScreen && [self isVisible] && !_crb_window_is_zoomed(_peer) &&
           !_crb_window_is_fullscreen(_peer);
}

- (void)_crAnimationOfKey:(NSString *)key goesTo:(id)to {
    if (![key isEqualToString:@"frame"]) return;
    if (to && !_frameIsAnimated) {
        _animatedOffset = [self _placementOffset];
        g_animatedFrames++;
        _frameIsAnimated = YES;
        if (_peer) _crb_window_set_animated(_peer, YES);
    } else if (!to && _frameIsAnimated) {
        g_animatedFrames--;
        _frameIsAnimated = NO;
        _animatedAt = CACurrentMediaTime();
        if (_peer) _crb_window_set_animated(_peer, NO);
    }
    if (to) {
        _animatedTo = [to rectValue];
        [self _noteLeastContent];
    }
    /* (the content asks for room again, or no longer) */
    if (_peer && [_contentView _peer]) _crb_view_queue_layout([_contentView _peer]);
}

/* What the content needs in the width which the window goes to */
- (void)_noteLeastContent {
    _contentLeast = NSZeroSize;
    CRViewPeer content = [_contentView _peer];
    if (!content || !_frameIsAnimated) return;
    _frameIsAnimated = NO; /* (else it asks for nothing) */
    int width = 0, height = 0;
    _CRViewLayoutMeasure(_contentView, content, NO, -1, &width, &(int){ 0 });
    _CRViewLayoutMeasure(_contentView, content, YES, MAX(width, (int)_animatedTo.size.width), &height, &(int){ 0 });
    _frameIsAnimated = YES;
    _contentLeast = NSMakeSize(width, height);
}

- (BOOL)_wasJustAnimated {
    return _animatedAt > 0.0 && CACurrentMediaTime() - _animatedAt < 0.3;
}

/* The window gets another size right after an animation; its top left stays */
- (void)_noteSizeAfterAnimation:(NSSize)size {
    if (_frameIsAnimated) return;
    _animatedTo.origin.y = NSMaxY(_animatedTo) - size.height;
    _animatedTo.size = size;
}

/* The program does something else with the window: an animation of its frame comes to its end first, or stays where it is
   when the window is to get another frame */
- (void)_endFrameAnimationAtTarget:(BOOL)atTarget {
    if (_frameIsAnimated && !_setsStep) _CRAnimationEnd(self, @"frame", atTarget);
}

- (NSTimeInterval)animationResizeTime:(NSRect)newFrame {
    NSRect frame = self.frame;
    CGFloat change = MAX(fabs(newFrame.size.width - frame.size.width), fabs(newFrame.size.height - frame.size.height));
    NSPoint topLeft;
    if (_peer && _crb_window_top_left(_peer, (int)frame.size.width, (int)frame.size.height, &topLeft)) {
        change = MAX(change, MAX(fabs(newFrame.origin.x - frame.origin.x), fabs(newFrame.origin.y - frame.origin.y)));
    }
    return MIN(0.2414 * log(1.0 + change / 100.0), 0.35);
}

/* (as in AppKit: a cosine) */
- (void)setFrame:(NSRect)frameRect display:(BOOL)displayFlag animate:(BOOL)animateFlag {
    NSTimeInterval duration = 0.0;
    if (animateFlag && _CRAnimationsAreWanted() && [self _crShowsAnimationOfKey:@"frame"]) {
        duration = [self animationResizeTime:frameRect];
    }
    if (duration <= 0.0 || frameRect.size.width <= 0.0 || frameRect.size.height <= 0.0) {
        [self setFrame:frameRect display:displayFlag];
        return;
    }
    _CRAnimate(self, @"frame", [NSValue valueWithRect:frameRect], duration,
               [CAMediaTimingFunction functionWithControlPoints:0.3642f :0.0f :0.6358f :1.0f]);
}

/* The scale factor of this window: the one the test asked for, else the one the toolkit gives the window (that of its
   monitor, it follows the window to another monitor), else that of the main screen */
- (CGFloat)backingScaleFactor {
    if (_backingScaleOverride > 0.0) return _backingScaleOverride;
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    if (_peer) return _crb_window_scale(_peer);
    return [[NSScreen mainScreen] backingScaleFactor];
}

/* The screen (monitor) the window is on, with the scale factor of the window */
- (NSScreen *)screen {
    return [NSScreen _screenForWindowPeer:_peer];
}

static void _cr_view_backing_changed(NSView *view) {
    [view viewDidChangeBackingProperties];
    [view setNeedsDisplay:YES];
    for (NSView *sub in [view _viewsBelow]) _cr_view_backing_changed(sub);
}

/* The view is shown by the window outside of its content view from now on */
- (void)_crHostsView:(NSView *)view {
    if (!_hostedViews) _hostedViews = [NSMutableArray array];
    for (NSUInteger i = _hostedViews.count; i > 0; i--) {
        NSView *known = _hostedViews[i - 1]->view;
        if (known == view) return;
        if (!known || known->_hostWindow != self) [_hostedViews removeObjectAtIndex:i - 1];
    }
    _CRHostedView *entry = [[_CRHostedView alloc] init];
    entry->view = view;
    [_hostedViews addObject:entry];
}

/* The scale factor may have changed: when it did, tell the delegate, the observers and the views, which draw again.
   The first call only remembers the scale. */
- (void)_backingScaleMayHaveChanged {
    (void)[NSScreen mainScreen]; /* refreshes what other threads see */
    CGFloat now = [self backingScaleFactor];
    CGFloat old = _lastBackingScale;
    _lastBackingScale = now;
    if (old <= 0.0 || old == now) return;
    NSNotification *note = [NSNotification notificationWithName:NSWindowDidChangeBackingPropertiesNotification
                                                         object:self
                                                       userInfo:@{ NSBackingPropertyOldScaleFactorKey : @(old) }];
    id delegate = self.delegate;
    SEL selector = @selector(windowDidChangeBackingProperties:);
    if ([delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:note.name object:self userInfo:note.userInfo];
    if (_contentView) _cr_view_backing_changed(_contentView);
    /* the toolbar, and the content of a popover which has no window of its own */
    for (_CRHostedView *entry in [_hostedViews copy]) {
        NSView *view = entry->view;
        if (view && view->_hostWindow == self) _cr_view_backing_changed(view);
    }
}

- (void)_setBackingScaleFactorOverride:(CGFloat)scale {
    [self _backingScaleMayHaveChanged]; /* remember the scale before the change */
    _backingScaleOverride = scale > 0.0 ? scale : 0.0;
    [self _backingScaleMayHaveChanged];
}

- (NSWindow *)sheetParent {
    return _sheetParent;
}

/* As in AppKit, a minimized window is not visible, a window which was ordered in is visible also while the system keeps
   it off the screen (another workspace: AppKit's isVisible stays YES, -isOnActiveSpace tells). The toolkit may take its
   own "shown" away then (GTK 3 does when the display unmaps the window from outside), the program's ordering decides. */
- (BOOL)isVisible {
    if (!_peer || _miniaturized) return NO;
    return (_crb_window_is_visible(_peer) || (_orderedIn && _offScreen)) ? YES : NO;
}

- (BOOL)isMiniaturized {
    return _miniaturized;
}

/* As in AppKit, the application keeps a window which is ordered in: a program may show a window and drop its own
   references. When the window is ordered out or closed it is let go of from the main loop, after the code which hides
   it (which may be the window's own) is done with it. */
- (void)_setOrderedIn:(BOOL)orderedIn {
    _orderedIn = orderedIn;
    if (orderedIn) {
        _keptWhileOrderedIn = self;
        return;
    }
    /* as in AppKit no other window becomes the main one now, unless it gets the keys */
    if (g_mainWhenActive == self) g_mainWhenActive = nil;
    if (g_mainWindow == self) _cr_set_main_window(nil);
    NSWindow *kept = _keptWhileOrderedIn;
    if (!kept) return;
    _keptWhileOrderedIn = nil;
    _crb_app_perform_when_idle(^{
        (void)kept;
    });
}

- (BOOL)isOnActiveSpace {
    return [self isVisible] && !_offScreen;
}

/* --- What can be seen: the view controllers and the occlusion state --- */

- (BOOL)_crViewsAreShown {
    return _viewsShown;
}

- (BOOL)_crTellsControllers {
    return YES;
}

/* Tells the view controllers when the window has become shown or hidden, and then the observers of the occlusion state,
   which AppKit does a little later */
- (void)_settleViewsShown:(BOOL)shown change:(_CRAppearanceChange *)change {
    if (_viewsShown == shown || ![self _crTellsControllers]) return;
    if (!change) change = _CRViewSubtreeChange(_contentView.hidden ? nil : _contentView, shown);
    _viewsShown = shown;
    _CRViewShownDidChange(change, NO);
    __weak NSWindow *weakSelf = self;
    _crb_app_perform_when_idle(^{
        [weakSelf _updateOcclusionState];
    });
}

- (void)_updateViewsShown {
    [self _settleViewsShown:[self isVisible] change:nil];
}

- (void)_updateOcclusionState {
    NSWindowOcclusionState state = (_viewsShown && !_offScreen) ? NSWindowOcclusionStateVisible : 0;
    if (state == _occlusion) return;
    _occlusion = state;
    id delegate = self.delegate;
    SEL selector = @selector(windowDidChangeOcclusionState:);
    if ([delegate respondsToSelector:selector]) {
        NSNotification *note = [NSNotification notificationWithName:NSWindowDidChangeOcclusionStateNotification
                                                             object:self];
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeOcclusionStateNotification
                                                        object:self];
}

/* Before the program shows (shown) or hides the window: viewWillAppear or viewWillDisappear */
- (_CRAppearanceChange *)_willSetViewsShown:(BOOL)shown {
    _changingShown = YES;
    if (shown == _viewsShown || _contentView.hidden || ![self _crTellsControllers]) return nil;
    return _CRViewSubtreeChange(_contentView, shown);
}

- (void)_didSetViewsShown:(_CRAppearanceChange *)change {
    _changingShown = NO;
    BOOL shown = [self isVisible];
    [self _settleViewsShown:shown change:change && change->appearing == shown ? change : nil];
}

- (void)setVisible:(BOOL)visible {
    [self setIsVisible:visible];
}

- (void)setIsVisible:(BOOL)isVisible {
    if (isVisible) {
        [self orderFront:nil];
    } else {
        [self orderOut:nil];
    }
}

- (void)makeKeyWindow {
    [self makeKeyAndOrderFront:nil];
}

- (instancetype)animator {
    return _CRAnimatorOf(self);
}

- (id)animationForKey:(NSAnimatablePropertyKey)key {
    return self.animations[key] ?: [[self class] defaultAnimationForKey:key];
}

+ (id)defaultAnimationForKey:(NSAnimatablePropertyKey)key {
    if (![key isEqualToString:@"alphaValue"] && ![key isEqualToString:@"frame"]) return nil;
    CABasicAnimation *animation = [CABasicAnimation animation];
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
    return animation;
}

- (void)setAlphaValue:(CGFloat)alphaValue {
    _alphaValue = alphaValue;
    if (_peer) [self _showOpacity:MAX(0.0, MIN(1.0, alphaValue)) ofPeer:_peer];
    _CRAnimationValueWasSet(self, @"alphaValue");
}

- (void)_showOpacity:(CGFloat)opacity ofPeer:(CRWindowPeer)peer {
    _crb_window_set_opacity(peer, opacity);
}

/* The one the window made, else (until it has made one) the delegate's, asked every time; a delegate which has none
   leaves it to the window: it makes one and keeps it, as AppKit does */
- (NSUndoManager *)undoManager {
    if (_undoManager) return _undoManager;
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowWillReturnUndoManager:)]) {
        NSUndoManager *given = [delegate windowWillReturnUndoManager:self];
        if (given) return given;
    }
    _undoManager = [[NSUndoManager alloc] init];
    return _undoManager;
}

- (id)contentLayoutGuide {
    NSLayoutGuide *g = [[NSLayoutGuide alloc] init];
    g.owningView = _contentView;
    return g;
}

- (void)orderFrontRegardless {
    [self _orderFrontActivating:![self _showsWithoutActivating]];
}

- (BOOL)_getPointerLocation:(NSPoint *)point {
    if (!_peer) return NO;
    return _crb_window_pointer_location(_peer, _contentView ? [_contentView _peer] : NULL, point);
}

/* The view makes its cursor rects again the next time a pointer position asks for them (see NSView) */
- (void)invalidateCursorRectsForView:(NSView *)view {
    if (view) view->_cursorRectsValid = NO;
}

static void _cr_invalidate_cursor_rects_in(NSView *view) {
    view->_cursorRectsValid = NO;
    for (NSView *sub in [view _viewsBelow]) _cr_invalidate_cursor_rects_in(sub);
}

- (void)resetCursorRects {
    if (_contentView) _cr_invalidate_cursor_rects_in(_contentView);
}

- (void)disableCursorRects { _cursorRectsDisabled = YES; }
- (void)enableCursorRects { _cursorRectsDisabled = NO; }
- (BOOL)areCursorRectsEnabled { return !_cursorRectsDisabled; }

- (NSCursor *)_cursorRectCursorAtPoint:(NSPoint)point {
    if (_cursorRectsDisabled || !_contentView) return nil;
    return [_contentView _cursorAtPoint:point];
}

- (NSPoint)mouseLocationOutsideOfEventStream {
    NSPoint p = NSZeroPoint;
    [self _getPointerLocation:&p];
    return p;
}

/* Where the origin of window coordinates (the bottom left of the content) is on the screen, Y up from the bottom of the
   primary monitor; zero where the platform does not tell */
- (NSPoint)_screenOrigin {
    NSPoint origin = NSZeroPoint;
    if (!_peer || !_crb_window_screen_origin(_peer, _contentView ? [_contentView _peer] : NULL, &origin)) {
        return NSZeroPoint;
    }
    return origin;
}

- (NSPoint)convertPointFromScreen:(NSPoint)point {
    NSPoint origin = [self _screenOrigin];
    return NSMakePoint(point.x - origin.x, point.y - origin.y);
}

- (NSPoint)convertPointToScreen:(NSPoint)point {
    NSPoint origin = [self _screenOrigin];
    return NSMakePoint(point.x + origin.x, point.y + origin.y);
}

- (NSRect)convertRectFromScreen:(NSRect)rect {
    rect.origin = [self convertPointFromScreen:rect.origin];
    return rect;
}

- (NSRect)convertRectToScreen:(NSRect)rect {
    rect.origin = [self convertPointToScreen:rect.origin];
    return rect;
}

- (NSRect)frameRectForContentRect:(NSRect)contentRect {
    /* The menu bar and toolbar are part of the frame, not of the content. The window will not be narrower than they are:
       the program learns it here, before it lays its content out for the width */
    NSRect frame = contentRect;
    frame.size.height += [self _chromeHeight];
    if (_peer) frame.size.width = MAX(frame.size.width, _crb_window_chrome_width(_peer));
    return frame;
}

- (NSRect)contentLayoutRect {
    return _contentView ? _contentView.bounds : self.frame;
}

- (NSWindow *)attachedSheet {
    NSWindow *sheetWindow = _sheets.firstObject.window;
    return sheetWindow && sheetWindow->_sheetParent == self ? sheetWindow : nil;
}
- (NSResponder *)firstResponder { return _firstResponderView ?: self; }

- (void)sendEvent:(NSEvent *)event {
    (void)event;
    _sendEventForwardedToSuper = YES;
}

/* Whether a subclass's -sendEvent: handed the event on to the one above (_CRWindowSendMouseDown) */
- (BOOL)_crSendEvent:(NSEvent *)event {
    BOOL previous = _sendEventForwardedToSuper;
    _sendEventForwardedToSuper = NO;
    [self sendEvent:event];
    BOOL forwarded = _sendEventForwardedToSuper;
    _sendEventForwardedToSuper = previous;
    return forwarded;
}
- (void)recalculateKeyViewLoop {}

/* The key view loop is the toolkit's focus chain (what Tab walks): the focus moves, and the first responder follows it */
- (void)selectNextKeyView:(id)sender {
    (void)sender;
    if (_peer) _crb_window_move_focus(_peer, YES);
}

- (void)selectPreviousKeyView:(id)sender {
    (void)sender;
    if (_peer) _crb_window_move_focus(_peer, NO);
}
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask { return _CRNextEventMatchingMask(mask); }

- (BOOL)isKeyWindow {
    /* (a window which was hidden is not the key one, also before the toolkit hears that it has lost the focus) */
    return (_peer && _crb_window_is_visible(_peer) && _crb_window_is_active(_peer)) ? YES : NO;
}

- (BOOL)isMainWindow {
    return g_mainWindow == self;
}

- (void)makeMainWindow {
    if (![self canBecomeMainWindow]) return;
    if (NSApp.active) _cr_set_main_window(self);
    else g_mainWhenActive = self;
}

- (void)becomeMainWindow {
    _cr_window_tell(self, NSWindowDidBecomeMainNotification, @selector(windowDidBecomeMain:));
}

- (void)resignMainWindow {
    _cr_window_tell(self, NSWindowDidResignMainNotification, @selector(windowDidResignMain:));
}

/* Shown and not minimized. (Whether other windows cover all of it is not known.) */
- (NSWindowOcclusionState)occlusionState {
    return _occlusion;
}

/* orderFront: shows the window in front of the others, it does not make it the key window (makeKeyAndOrderFront: does):
   while another window of the program has the keys (the one shown last, if it is still on the screen), the window is
   shown without taking them, so a window which opens by itself (a log window) does not take the typed keys from the
   window the user works in. With no such window the window takes the keys, as AppKit does for the first one. */
- (BOOL)_anotherWindowHasTheKeys {
    NSWindow *other = g_lastKeyWindow;
    return other && other != self && other->_peer && other->_countedOpen && [other isVisible] &&
           [other canBecomeKeyWindow];
}

- (void)orderFront:(id)sender {
    (void)sender;
    [self _orderFrontActivating:![self _showsWithoutActivating] && ![self _anotherWindowHasTheKeys]];
}

- (void)orderOut:(id)sender {
    (void)sender;
    if (_sheetParent) {
        /* A sheet which is hidden must not leave its parent blocked */
        [_sheetParent endSheet:self returnCode:NSModalResponseStop];
        return;
    }
    if (_peer) {
        [self _endFrameAnimationAtTarget:YES];
        [self _saveAutosavedFrame];
        _CRAppearanceChange *change = [self _willSetViewsShown:NO];
        [self _setOrderedIn:NO];
        _crb_window_hide(_peer);
        [self _didSetViewsShown:change];
    }
    if (g_menuWindow == self) g_menuWindow = nil; /* a hidden window gives up the menu bar */
}

- (void)setFrame:(NSRect)frameRect display:(BOOL)flag {
    (void)flag;
    if (!_peer || frameRect.size.width <= 0 || frameRect.size.height <= 0) return;
    [self _endFrameAnimationAtTarget:NO];
    if (_placementDone) frameRect = [self _frameLimitedToScreen:frameRect]; /* (else when it is first shown) */
    if (!_frameIsAnimated) _animatedTo = frameRect;
    /* the move is worked out on the window as it is now (see _placementOffset), before the new size; a window which
       has no place yet is put there when it is first shown (see the header) */
    BOOL move = [self _hasPlace] && !_sheetParent;
    if (!move) _askedOrigin = frameRect.origin;
    if (move) {
        /* the top left is placed first: the window keeps it when it takes the new size */
        NSPoint offset = [self _placementOffset];
        _crb_window_move_to(_peer,
                            NSMakePoint(frameRect.origin.x + offset.x,
                                        frameRect.origin.y + frameRect.size.height + offset.y),
                            (int)frameRect.size.width, (int)frameRect.size.height);
        _positionChosen = YES;
    }
    [self _setFrameSize:frameRect.size];
}

/* The size of the frame, which includes the chrome (see frameRectForContentRect:); the window stays where it is */
- (void)_setFrameSize:(NSSize)size {
    if (!_peer || size.width <= 0 || size.height <= 0) return;
    _wantedContentSize = NSMakeSize(size.width, size.height - [self _chromeHeight]);
    [self _noteSizeAfterAnimation:size];
    if (_maxWasSet) [self _applySizeLimits];
    _crb_window_set_size(_peer, (int)size.width, (int)size.height);
    _CRWindowFrameSizeChanged(self);
}

- (void)setContentSize:(NSSize)size {
    if (_peer && size.width > 0 && size.height > 0) {
        [self _endFrameAnimationAtTarget:YES];
        if (_placementDone) {
            NSRect frame = [self _wasJustAnimated] ? _animatedTo : self.frame;
            CGFloat height = size.height + [self _chromeHeight];
            NSRect wanted = NSMakeRect(frame.origin.x, NSMaxY(frame) - height, size.width, height);
            NSRect limited = [self _frameLimitedToScreen:wanted];
            if (!NSEqualSizes(limited.size, wanted.size)) {
                [self setFrame:limited display:YES];
                return;
            }
        }
        _askedOrigin.y += _wantedContentSize.height - size.height; /* the top stays, as in AppKit */
        _wantedContentSize = size;
        [self _applyWantedContentSize];
        _CRWindowFrameSizeChanged(self);
    }
}

/* Sheets, as in AppKit: -beginSheet: returns at once, the handler runs when the sheet is ended, with the code
   it was ended with. A sheet is modal to its parent only, the program's other windows stay usable. */
- (void)beginSheet:(NSWindow *)sheetWindow completionHandler:(void (^)(NSModalResponse returnCode))handler {
    if (!sheetWindow || sheetWindow == self) return;
    _CRSheetEntry *entry = [[_CRSheetEntry alloc] init];
    entry.window = sheetWindow;
    entry.handler = handler;
    if (!_sheets) _sheets = [NSMutableArray array];
    [_sheets addObject:entry];
    if (_sheets.count == 1) [self _presentSheet];
}

- (BOOL)_hasSheet:(NSWindow *)sheetWindow {
    for (_CRSheetEntry *entry in _sheets) {
        if (entry.window == sheetWindow) return YES;
    }
    return NO;
}

- (void)_presentSheet {
    NSWindow *sheetWindow = _sheets.firstObject.window;
    if (!sheetWindow) return;
    sheetWindow->_sheetParent = self;
    if (sheetWindow->_peer && _peer) {
        _crb_window_attach_sheet(_peer, sheetWindow->_peer);
    }
    [sheetWindow makeKeyAndOrderFront:nil];
}

/* Takes the attached sheet off this window and hides it. Unlike -close, this posts no notification. */
- (void)_detachSheet:(NSWindow *)sheetWindow {
    sheetWindow->_sheetParent = nil;
    [sheetWindow _setOrderedIn:NO]; /* the backend hides it */
    if (!sheetWindow->_peer) return;
    _crb_window_detach_sheet(sheetWindow->_peer);
    _crb_window_set_title(sheetWindow->_peer, sheetWindow->_title);
    if (sheetWindow->_countedOpen) {
        sheetWindow->_countedOpen = NO;
        if (!_CRAppWindowClosed()) sheetWindow->_countedOpen = YES;
    }
    if (g_lastKeyWindow == sheetWindow) g_lastKeyWindow = self;
}

/* The end of a sheet doesn't change the order of the windows in AppKit. Here a window comes to the front when it gets the
   keys, so those which were brought to the front over the sheet without them are put over it again. */
- (void)_takeKeysBackFromSheetWhichCame:(NSUInteger)sheetCame {
    NSMutableArray<NSWindow *> *over = [NSMutableArray array];
    for (NSWindow *w in _CRAllWindows()) {
        if (w != self && w->_peer && w->_broughtToFront > sheetCame && [w isVisible] && ![w isMiniaturized]) {
            [over addObject:w];
        }
    }
    [over sortUsingComparator:^NSComparisonResult(NSWindow *a, NSWindow *b) {
        return a->_broughtToFront < b->_broughtToFront ? NSOrderedAscending : NSOrderedDescending;
    }];
    _crb_window_present(_peer);
    for (NSWindow *w in over) {
        BOOL floating = [w isKindOfClass:[NSPanel class]] && ((NSPanel *)w).floatingPanel;
        _crb_window_present_inactive(w->_peer, floating);
    }
}

- (void)endSheet:(NSWindow *)sheetWindow {
    [self endSheet:sheetWindow returnCode:NSModalResponseStop];
}

- (void)endSheet:(NSWindow *)sheetWindow returnCode:(NSModalResponse)returnCode {
    NSUInteger index = 0;
    while (index < _sheets.count && _sheets[index].window != sheetWindow) index++;
    if (!sheetWindow || index >= _sheets.count) return;

    _CRSheetEntry *entry = _sheets[index];
    BOOL attached = index == 0 && sheetWindow->_sheetParent == self;
    if (attached) [sheetWindow _endAllSheets]; /* its own sheets go first */
    [_sheets removeObjectAtIndex:index];
    if (attached) {
        NSWindow *last = g_lastKeyWindow;
        BOOL keysAreElsewhere = last && last != sheetWindow && last != self && [last isVisible];
        NSUInteger sheetCame = sheetWindow->_broughtToFront;
        [self _detachSheet:sheetWindow];
        if (_sheets.count) {
            [self _presentSheet];
        } else if (_peer) {
            _crb_window_sheets_ended(_peer);
            if (!keysAreElsewhere && _crb_window_is_visible(_peer)) [self _takeKeysBackFromSheetWhichCame:sheetCame];
        }
    }
    if (entry.handler) entry.handler(returnCode);
}

/* The window goes away: its sheets end without an answer, the waiting ones first so that none gets attached */
- (void)_endAllSheets {
    NSArray<_CRSheetEntry *> *entries = [_sheets copy];
    for (NSUInteger i = entries.count; i > 0; i--) {
        [self endSheet:entries[i - 1].window returnCode:NSModalResponseStop];
    }
}

/* The user closes a sheet (Ctrl+W, the window manager's close): the same as pressing its Cancel button */
- (void)_dismissAsSheet {
    NSButton *cancel = _CRFindKeyButton(_contentView, @"\033");
    if (cancel) {
        if (cancel.enabled) [cancel performClick:nil];
        return;
    }
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowShouldClose:)] && ![delegate windowShouldClose:self]) return;
    [_sheetParent endSheet:self returnCode:NSModalResponseCancel];
}

- (NSButton *)standardWindowButton:(NSUInteger)b {
    (void)b;
    return nil;
}

- (NSToolbar *)toolbar { return _toolbar; }
- (void)setToolbar:(NSToolbar *)toolbar {
    _toolbar = toolbar;
    [self _rebuildChrome];
}

/* As in AppKit: horizontally in the middle of the screen, vertically above it. A sheet stays where its parent has it. */
- (void)center {
    if (!_peer || _sheetParent) return;
    [self _endFrameAnimationAtTarget:YES];
    _positionChosen = YES;
    _crb_window_center(_peer, (int)_wantedContentSize.width,
                       (int)(_wantedContentSize.height + [self _chromeHeight]));
}

/* --- Where a window first appears ---
   A saved frame, or what the program chose with -center, -setFrameOrigin: and the like; else, as in AppKit, the origin
   the window was made with (-initWithContentRect:..., -setFrame:display:). A window with -crCentersWhenFirstShown is put
   in the middle of the main window instead, or of the screen if there is no other window. Once shown it is never moved
   by this code again. */

- (NSString *)_savedFrameKey:(NSString *)name {
    return name.length > 0 ? [@"NSWindow Frame " stringByAppendingString:name] : nil;
}

/* The saved frame of a name: x, the top, width and height (Y up) */
- (BOOL)setFrameUsingName:(NSString *)name {
    NSString *key = [self _savedFrameKey:name];
    NSArray *saved = key ? [[NSUserDefaults standardUserDefaults] arrayForKey:key] : nil;
    if (!_peer || saved.count != 4) return NO;
    NSPoint topLeft = NSMakePoint([saved[0] doubleValue], [saved[1] doubleValue]);
    double width = [saved[2] doubleValue], height = [saved[3] doubleValue];
    if (width <= 0.0 || height <= 0.0) return NO;
    [self _endFrameAnimationAtTarget:YES];
    if (_styleMask & NSWindowStyleMaskResizable) {
        [self _setFrameSize:_maxWasSet ? [self _sizeInLimits:NSMakeSize(width, height)] : NSMakeSize(width, height)];
    }
    int w = (int)_wantedContentSize.width, h = (int)(_wantedContentSize.height + [self _chromeHeight]);
    _crb_window_move_to(_peer, topLeft, w, h);
    _positionChosen = YES;
    _frameRestored = YES;
    if (_placementDone) [self _bringRestoredFrameOntoScreen]; /* (else when it is first shown, with its menu bar) */
    return YES;
}

- (void)saveFrameUsingName:(NSString *)name {
    NSString *key = [self _savedFrameKey:name];
    NSPoint topLeft;
    if (!key || !_peer || _sheetParent || !_crb_window_is_visible(_peer) ||
        !_crb_window_top_left(_peer, (int)_wantedContentSize.width,
                              (int)(_wantedContentSize.height + [self _chromeHeight]), &topLeft)) {
        return;
    }
    [self _endFrameAnimationAtTarget:YES];
    NSRect size = self.frame;
    if ([self _wasJustAnimated]) {
        size = _animatedTo;
        topLeft = NSMakePoint(size.origin.x + _animatedOffset.x, NSMaxY(size) + _animatedOffset.y);
    }
    [[NSUserDefaults standardUserDefaults]
        setObject:@[ @(topLeft.x), @(topLeft.y), @(size.size.width), @(size.size.height) ]
           forKey:key];
}

- (void)_saveAutosavedFrame {
    if (self.frameAutosaveName.length > 0) [self saveFrameUsingName:self.frameAutosaveName];
}

/* Whether the window can be the one another is put over */
- (BOOL)_canAnchor:(NSWindow *)candidate {
    return candidate && candidate != self && candidate->_peer && !candidate->_sheetParent &&
           !candidate->_miniaturized && [candidate isVisible];
}

/* The part of a screen which windows may use: the screen the rectangle overlaps most, or the primary one; NO without one */
static BOOL _cr_usable_area(NSRect rect, NSRect *area) {
    NSRect frames[16], visible[16];
    CGFloat scales[16];
    int count = _crb_screens(frames, visible, scales, 16);
    if (count <= 0) return NO;
    int best = 0;
    CGFloat most = 0.0;
    for (int i = 0; i < count; i++) {
        NSRect common = NSIntersectionRect(rect, frames[i]);
        CGFloat size = common.size.width * common.size.height;
        if (size > most) {
            most = size;
            best = i;
        }
    }
    *area = visible[best];
    return YES;
}

/* As in AppKit, a resizable window with a title bar is made as small as the screen when it is larger, and fills it then
   in that direction. The height of the title bar counts where it is known (on X11 only once the window is shown). */
- (NSRect)_frameLimitedToScreen:(NSRect)frame {
    const NSWindowStyleMask limited = NSWindowStyleMaskTitled | NSWindowStyleMaskResizable;
    NSRect area;
    if (!_peer || _sheetParent || (_styleMask & limited) != limited || _crb_window_is_fullscreen(_peer) ||
        !_cr_usable_area(frame, &area)) {
        return frame;
    }
    CGFloat height = area.size.height - MAX([self _placementOffset].y, 0.0);
    if (frame.size.width > area.size.width) {
        frame.origin.x = area.origin.x;
        frame.size.width = area.size.width;
    }
    if (frame.size.height > height) {
        frame.origin.y = area.origin.y;
        frame.size.height = height;
    }
    return frame;
}

/* The asked origin, moved so that the window with its title bar is inside the part of the screen which windows may use.
   A window which is too high has its top there. */
- (NSPoint)_reachableOriginForSize:(NSSize)size {
    NSPoint offset = [self _placementOffset]; /* (the title bar and the left border, where they are known by now) */
    NSRect outer = NSMakeRect(_askedOrigin.x + offset.x, _askedOrigin.y, size.width - 2 * offset.x,
                              size.height + offset.y);
    NSRect area;
    if (_cr_usable_area(outer, &area)) {
        outer.origin.x = MAX(MIN(outer.origin.x, NSMaxX(area) - outer.size.width), NSMinX(area));
        outer.origin.y = MIN(MAX(outer.origin.y, NSMinY(area)), NSMaxY(area) - outer.size.height);
    }
    return NSMakePoint(outer.origin.x - offset.x, outer.origin.y);
}

/* A saved frame may not fit the screen as it is now (another resolution, another scale, one monitor less). As measured
   on macOS: a window with a title bar which is first shown is moved inside the part of the screen which windows may use,
   as little as needed; one which is shown already only comes down when its title bar is above that part, unless nothing
   of it is on the screen. A window which is too high has its top there. The borders beside and below the frame do not
   count: a window at the edge of the screen has them outside of it. */
- (void)_bringRestoredFrameOntoScreen {
    if (!_peer || _sheetParent || !(_styleMask & NSWindowStyleMaskTitled)) return;
    NSRect frame = self.frame, area;
    NSPoint offset = [self _placementOffset];
    CGFloat height = frame.size.height + MAX(offset.y, 0.0); /* with the title bar, where it is known by now */
    NSRect whole = NSMakeRect(frame.origin.x, NSMaxY(frame) + offset.y - height, frame.size.width, height);
    if (!_cr_usable_area(whole, &area)) return;
    NSPoint to = whole.origin;
    if (!_placementDone || NSIntersectionRect(whole, area).size.width <= 0.0) {
        to.x = MAX(MIN(to.x, NSMaxX(area) - whole.size.width), NSMinX(area));
        to.y = MAX(to.y, NSMinY(area));
    }
    to.y = MIN(to.y, NSMaxY(area) - height);
    if (fabs(to.x - whole.origin.x) < 0.5 && fabs(to.y - whole.origin.y) < 0.5) return; /* (not moved by a rounding) */
    [self _moveFrameToOrigin:NSMakePoint(frame.origin.x + to.x - whole.origin.x, frame.origin.y + to.y - whole.origin.y)
                      height:frame.size.height];
}

/* As in AppKit: the zero point leaves the window where it is; a window which would reach over the right or the lower edge
   of the screen starts at its left or upper edge again (all measured on macOS) */
- (NSPoint)cascadeTopLeftFromPoint:(NSPoint)topLeftPoint {
    const CGFloat step = 29.0, margin = 14.0;
    NSSize size = self.frame.size;
    NSPoint at = NSMakePoint(self.frame.origin.x, NSMaxY(self.frame));
    if (!NSEqualPoints(topLeftPoint, NSZeroPoint)) {
        at = topLeftPoint;
        NSRect area;
        if (_cr_usable_area(NSMakeRect(at.x, at.y - size.height, size.width, size.height), &area)) {
            if (at.x + size.width > NSMaxX(area)) at.x = NSMinX(area) + margin;
            if (at.y - size.height < NSMinY(area)) at.y = NSMaxY(area) - [self _placementOffset].y - margin;
        }
        [self setFrameTopLeftPoint:at];
    }
    return NSMakePoint(at.x + step, at.y - step);
}

- (void)_cascadeBeforeFirstShow {
    static NSPoint next; /* where the next window goes; zero: the first one stays where it is */
    if (_placementDone || !_peer || _sheetParent || self.crCentersWhenFirstShown ||
        !(_styleMask & NSWindowStyleMaskTitled)) {
        return;
    }
    if (self.frameAutosaveName.length > 0 && [self setFrameUsingName:self.frameAutosaveName]) return;
    next = [self cascadeTopLeftFromPoint:next];
}

- (void)_placeBeforeFirstShow {
    if (_placementDone || !_peer) return;
    BOOL titled = (_styleMask & NSWindowStyleMaskTitled) != 0;
    if (!_sheetParent && titled && !_positionChosen && self.frameAutosaveName.length > 0) {
        [self setFrameUsingName:self.frameAutosaveName];
    }
    NSRect frame = self.frame, limited = [self _frameLimitedToScreen:frame];
    if (!NSEqualSizes(frame.size, limited.size)) {
        [self _setFrameSize:limited.size];
        if (_positionChosen) [self _moveFrameToOrigin:limited.origin height:limited.size.height];
    }
    if (_frameRestored) [self _bringRestoredFrameOntoScreen];
    BOOL place = !_sheetParent && !_positionChosen;
    int w = (int)_wantedContentSize.width, h = (int)(_wantedContentSize.height + [self _chromeHeight]);
    BOOL centre = titled && self.crCentersWhenFirstShown;
    if (place && !centre) {
        /* as in AppKit, a window without a title bar (a popup, an overlay) is not kept on the screen */
        NSPoint origin = titled ? [self _reachableOriginForSize:NSMakeSize(w, h)] : _askedOrigin;
        [self _moveFrameToOrigin:origin height:h];
    }
    _placementDone = YES;
    if (!place || !centre) return;
    NSWindow *anchor = [self _canAnchor:g_menuWindow] ? g_menuWindow : ([self _canAnchor:g_lastKeyWindow] ? g_lastKeyWindow : nil);
    if (anchor) {
        _crb_window_center_over(_peer, anchor->_peer, w, h);
    } else {
        _crb_window_center(_peer, w, h);
    }
}

- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow {
    return (_orderedIn || _ordersFront) && (_styleMask & NSWindowStyleMaskTitled) != 0 && !_sheetParent &&
           ![self isKindOfClass:[NSPanel class]];
}

/* Shown without becoming the key window: a non-activating panel (the keys stay where they are), a window which
   lets the mouse through and a window which cannot be the key one. */
- (BOOL)_showsWithoutActivating {
    if (_ignoresMouseEvents || ![self canBecomeKeyWindow]) return YES;
    return [self isKindOfClass:[NSPanel class]] && (self.styleMask & NSWindowStyleMaskNonactivatingPanel) != 0;
}

/* A window which cannot become key is only ordered front, as in AppKit */
- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    [self _orderFrontActivating:[self canBecomeKeyWindow]];
}

/* The user has to answer elsewhere first: an alert or a file panel is open, or another window has a modal session. A
   window which opens by itself meanwhile is shown, but must not take the keys. */
- (BOOL)_keysBelongToModal {
    NSWindow *modal = _CRModalWindow();
    return _CRModalDialogHasTheKeys() || (modal && _cr_window_is_blocked(self, modal));
}

- (void)_orderFrontActivating:(BOOL)activating {
    if ([self _keysBelongToModal]) activating = NO;
    if (_peer) {
        _ordersFront = YES;
        /* The first main window shown carries the menu bar, until it is closed: then the next one shown takes it.
           Panels (utility windows) and sheets never do. */
        if (!g_menuWindow && !_sheetParent && [self canBecomeMainWindow]) {
            g_menuWindow = self;
        }
        if (activating) g_lastKeyWindow = self;
        _broughtToFront = ++g_broughtToFront;
        _crb_window_set_accepts_key(_peer, [self canBecomeKeyWindow]);
        [self _rebuildChrome];
        if (!_countedOpen && [self _crKeepsApplicationOpen]) {
            _countedOpen = YES;
            _CRAppWindowOpened();
        }
        _CRModalStateChanged(); /* a window shown during a modal session: blocked, unless it is the session's */
        _CRAppearanceChange *change = [self _willSetViewsShown:YES];
        if (!_placementDone) _toldFrameSize = self.frame.size; /* (the menu bar has come since the last change) */
        [self _placeBeforeFirstShow];
        if (!activating) {
            BOOL floating = [self isKindOfClass:[NSPanel class]] && ((NSPanel *)self).floatingPanel;
            _crb_window_present_inactive(_peer, floating);
        } else {
            _crb_window_present(_peer);
        }
        [self _setOrderedIn:YES];
        _ordersFront = NO;
        [self _didSetViewsShown:change];
    }
}

- (void)_setFirstResponderInternal:(NSResponder *)responder {
    if (responder == self) responder = nil;
    NSResponder *old = _firstResponderView;
    if (old == responder) return;
    _changingFirstResponder = YES;
    if (old && ![old resignFirstResponder]) {
        _changingFirstResponder = NO;
        return;
    }
    _firstResponderView = responder;
    if (responder && ![responder becomeFirstResponder]) {
        _firstResponderView = nil;
    }
    /* views draw differently when they are the first responder (a focused list's selection) */
    if ([old isKindOfClass:[NSView class]]) [(NSView *)old setNeedsDisplay:YES];
    if ([_firstResponderView isKindOfClass:[NSView class]]) [(NSView *)_firstResponderView setNeedsDisplay:YES];
    _changingFirstResponder = NO;
}

- (BOOL)makeFirstResponder:(NSResponder *)responder {
    if (responder && responder != self && [responder isKindOfClass:[NSView class]] && ![responder acceptsFirstResponder]) {
        return NO;
    }
    _responderChosen = YES;
    /* a field whose text was changed may not give up the focus when its delegate does not agree to the end of the edit */
    if (_firstResponderView != responder && [_firstResponderView isKindOfClass:[NSTextField class]] &&
        ![(NSTextField *)_firstResponderView _mayEndEditing]) {
        return NO;
    }
    [self _setFirstResponderInternal:responder];
    _changingFirstResponder = YES;
    if (_firstResponderView && [_firstResponderView isKindOfClass:[NSView class]]) {
        CRViewPeer w = [(NSView *)_firstResponderView _peer];
        if (w) {
            _crb_view_grab_focus(w);
        }
    } else if (_peer) {
        _crb_window_clear_focus(_peer);
    }
    _changingFirstResponder = NO;
    return YES;
}

/* Closing hides the window instead of destroying the toolkit's, so the same NSWindow can be shown again:
   window controllers keep their window (releasedWhenClosed = NO) and call showWindow: later. */
- (void)close {
    if (_sheetParent) {
        [_sheetParent endSheet:self returnCode:NSModalResponseStop];
        return;
    }
    if (!_peer || !(_crb_window_is_visible(_peer) || _orderedIn)) return;
    [self _endAllSheets];
    if (_countedOpen) {
        _countedOpen = NO;
        if (!_CRAppWindowClosed()) {
            _countedOpen = YES;
            return;
        }
    }
    NSNotification *note = [NSNotification notificationWithName:NSWindowWillCloseNotification object:self];
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowWillClose:)]) {
        [delegate windowWillClose:note];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowWillCloseNotification object:self];
    if (_peer) {
        [self _endFrameAnimationAtTarget:YES];
        [self _saveAutosavedFrame];
        _CRAppearanceChange *change = [self _willSetViewsShown:NO];
        [self _setOrderedIn:NO];
        _crb_window_hide(_peer);
        [self _didSetViewsShown:change];
    }
    if (g_menuWindow == self) g_menuWindow = nil; /* a closed window gives up the menu bar */
}

- (void)performClose:(id)sender {
    NSWindow *sheetWindow = self.attachedSheet;
    if (sheetWindow) {
        /* As on macOS, a window with a sheet cannot be closed: the sheet has to be answered first */
        if (sheetWindow->_peer) _crb_window_present(sheetWindow->_peer);
        return;
    }
    if (_sheetParent) {
        [self _dismissAsSheet];
        return;
    }
    if (!(self.styleMask & NSWindowStyleMaskClosable)) return; /* (the window manager may ask for it all the same) */
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowShouldClose:)] && ![delegate windowShouldClose:self]) {
        return;
    }
    (void)sender;
    [self close];
}

/* Edit > Undo and Redo, when the first responder has no undo of its own: the window's undo manager */
- (void)undo:(id)sender {
    (void)sender;
    [self.undoManager undo];
}

- (void)redo:(id)sender {
    (void)sender;
    [self.undoManager redo];
}

/* The Window and View menu actions. Whether they happen is up to the window manager. */
- (void)miniaturize:(id)sender {
    (void)sender;
    [self _endFrameAnimationAtTarget:YES];
    if (_peer) _crb_window_minimize(_peer);
}

- (void)deminiaturize:(id)sender {
    (void)sender;
    if (_peer && _miniaturized) _crb_window_present(_peer); /* the toolkits restore a minimized window when presenting */
}

/* Whether the window has a largest size which is less than what it could have on its screen */
- (BOOL)_zoomIsLimited:(NSRect *)outArea {
    NSRect area;
    if (!_peer || !_maxWasSet || _sheetParent || !(_styleMask & NSWindowStyleMaskResizable) ||
        _crb_window_is_fullscreen(_peer) || _crb_window_is_zoomed(_peer) || !_cr_usable_area(self.frame, &area)) {
        return NO;
    }
    area.size.height -= MAX([self _placementOffset].y, 0.0); /* the title bar */
    if (outArea) *outArea = area;
    NSSize max = self.maxSize;
    return max.width < area.size.width || max.height < area.size.height;
}

- (void)zoom:(id)sender {
    (void)sender;
    if (!_peer) return;
    [self _endFrameAnimationAtTarget:YES];
    NSRect area;
    if (![self _zoomIsLimited:&area]) {
        _crb_window_toggle_zoom(_peer);
        return;
    }
    /* As in AppKit, up to the largest size and back again; the top left stays where it is as far as there is room */
    NSRect frame = self.frame, wanted;
    BOOL back = _zoomedSize.width > 0.0 && fabs(frame.size.width - _zoomedSize.width) < 1.0 &&
                fabs(frame.size.height - _zoomedSize.height) < 1.0;
    NSSize size = _CRWindowWillResize(self, back ? _frameBeforeZoom.size : [self _sizeInLimits:area.size]);
    if (back) {
        wanted = _frameBeforeZoom;
        wanted.size = size;
        _zoomedSize = NSZeroSize;
    } else {
        _frameBeforeZoom = frame;
        _zoomedSize = size;
        CGFloat top = MAX(MIN(NSMaxY(frame), NSMaxY(area)), NSMinY(area) + size.height);
        wanted = NSMakeRect(MAX(MIN(frame.origin.x, NSMaxX(area) - size.width), NSMinX(area)), top - size.height,
                            size.width, size.height);
    }
    [self setFrame:wanted display:YES];
}

- (void)performMiniaturize:(id)sender {
    [self miniaturize:sender];
}

- (void)performZoom:(id)sender {
    [self zoom:sender];
}

- (void)toggleFullScreen:(id)sender {
    (void)sender;
    [self _endFrameAnimationAtTarget:YES];
    if (_peer) _crb_window_toggle_fullscreen(_peer);
}

@end
