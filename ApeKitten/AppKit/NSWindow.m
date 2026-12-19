/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSWindow on GtkWindow, and NSControl and NSSlider */

#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <stdlib.h>
#import <math.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* A named plain view, used as a window's default content view */
@interface _CRAutoLayoutContainerView : NSView
@end

@implementation _CRAutoLayoutContainerView
@end

/* --- NSControl & NSSlider --- */

@implementation NSControl

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _enabled = YES;
    }
    return self;
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    if (_peer) {
        gtk_widget_set_sensitive(_peer, enabled ? TRUE : FALSE);
    }
}

/* A control's font is a CSS rule of its own on its widget (family when it is not the system font, absolute size,
   bold or normal). CSS font properties are inherited, so it reaches whatever text the widget shows: a label, the
   text of an entry, the label inside a button, however GTK builds them and whenever they are replaced. Without a
   font the rule is removed and the widget has the application default (13 px). */
static void _cr_widget_apply_font(GtkWidget *w, NSFont *font) {
    if (!w) return;
    GtkStyleContext *sc = gtk_widget_get_style_context(w);
    GtkCssProvider *old = (GtkCssProvider *)g_object_get_data(G_OBJECT(w), "cr-font-provider");
    if (old) {
        gtk_style_context_remove_provider(sc, GTK_STYLE_PROVIDER(old));
        g_object_set_data(G_OBJECT(w), "cr-font-provider", NULL); /* releases the provider */
    }
    if (!font) return;
    GString *css = g_string_new("* { ");
    NSString *family = font.fontName;
    if (family.length > 0 && ![family isEqualToString:_CRSystemFontFamily()]) {
        /* a family name is data: keep quotes and backslashes out of the rule */
        NSString *clean = [[family stringByReplacingOccurrencesOfString:@"\"" withString:@""]
                           stringByReplacingOccurrencesOfString:@"\\" withString:@""];
        g_string_append_printf(css, "font-family: \"%s\"; ", [clean UTF8String]);
    }
    g_string_append_printf(css, "font-size: %gpx; font-weight: %s; }", (double)font.pointSize,
                           font.isBold ? "bold" : "normal");
    GtkCssProvider *provider = gtk_css_provider_new();
    _cr_gtk_css_load(provider, css->str);
    g_string_free(css, TRUE);
    gtk_style_context_add_provider(sc, GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    g_object_set_data_full(G_OBJECT(w), "cr-font-provider", provider, g_object_unref);
}

- (void)_applyFont {
    _cr_widget_apply_font(_peer, _font);
    if (_peer) gtk_widget_queue_resize(_peer);
}

- (void)setFont:(NSFont *)font {
    _font = font;
    [self _applyFont];
}

- (float)floatValue { return (float)self.doubleValue; }
- (void)setFloatValue:(float)floatValue { self.doubleValue = (double)floatValue; }
- (NSInteger)integerValue { return (NSInteger)self.doubleValue; }
- (void)setIntegerValue:(NSInteger)integerValue { self.doubleValue = (double)integerValue; }
- (int)intValue { return (int)self.doubleValue; }
- (void)setIntValue:(int)intValue { self.doubleValue = (double)intValue; }
- (void)sizeToFit {}

- (BOOL)sendAction:(SEL)action to:(id)target {
    if (!action) return NO;
    return [NSApp sendAction:action to:target from:self];
}

@end

static void _cr_slider_value_changed_cb(GtkRange *range, gpointer user_data) {
    (void)range;
    NSSlider *slider = (__bridge NSSlider *)user_data;
    id target = slider.target;
    SEL action = slider.action;
    if (target && action) {
        IMP imp = class_getMethodImplementation(object_getClass(target), action);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, action, slider);
        }
    }
}

@implementation NSSlider {
    double _minValue;
    double _maxValue;
    double _doubleValue;
    BOOL _updatingFromCode;
    BOOL _vertical;
}

+ (instancetype)sliderWithValue:(double)value
                       minValue:(double)minValue
                       maxValue:(double)maxValue
                         target:(id)target
                         action:(SEL)action {
    NSSlider *s = [[self alloc] initWithFrame:NSZeroRect];
    s.minValue = minValue;
    s.maxValue = maxValue;
    s.doubleValue = value;
    s.target = target;
    s.action = action;
    return s;
}

/* A GtkScale changes its value on scroll by itself, an AppKit slider does not. This controller runs first
   and takes the scroll events away from the scale; they go to scrollWheel:, so a subclass (the volume bar)
   that implements scrolling still gets them, with AppKit's sign (positive Y is up). */
static gboolean _cr_slider_scroll_cb(GtkEventControllerScroll *ctrl, double dx, double dy, gpointer user_data) {
    (void)ctrl;
    NSSlider *slider = (__bridge NSSlider *)user_data;
    [slider scrollWheel:_CRMakeScrollEvent(dx, dy)];
    return TRUE;
}

- (CRViewPeer)_createPeer {
    GtkWidget *scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0.0, 100.0, 1.0);
    gtk_scale_set_draw_value(GTK_SCALE(scale), FALSE);
    gtk_widget_set_hexpand(scale, TRUE);
    GtkEventController *scroll = _cr_gtk_add_scroll(scale, GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES, GTK_PHASE_CAPTURE);
    g_signal_connect(scroll, "scroll", G_CALLBACK(_cr_slider_scroll_cb), (__bridge void *)self);
    g_signal_connect(scale, "value-changed", G_CALLBACK(_cr_slider_value_changed_cb), (__bridge void *)self);
    return scale;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _minValue = 0.0;
        _maxValue = 100.0;
        _doubleValue = 0.0;
    }
    return self;
}

- (BOOL)isVertical { return _vertical; }

/* A vertical slider has its maximum at the top (a GtkScale's minimum is at the top, so it is inverted) */
- (void)setVertical:(BOOL)vertical {
    _vertical = vertical;
    if (!_peer) return;
    gtk_orientable_set_orientation(GTK_ORIENTABLE(_peer),
                                   vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL);
    gtk_range_set_inverted(GTK_RANGE(_peer), vertical ? TRUE : FALSE);
    gtk_widget_set_hexpand(_peer, vertical ? FALSE : TRUE);
    gtk_widget_set_vexpand(_peer, vertical ? TRUE : FALSE);
    gtk_widget_queue_resize(_peer);
}

- (void)_syncRange {
    if (!_peer) return;
    double lo = _minValue;
    double hi = _maxValue > _minValue ? _maxValue : (_minValue + 1.0);
    _updatingFromCode = YES;
    g_signal_handlers_block_by_func(_peer, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
    gtk_range_set_range(GTK_RANGE(_peer), lo, hi);
    gtk_range_set_value(GTK_RANGE(_peer), _doubleValue);
    g_signal_handlers_unblock_by_func(_peer, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
    _updatingFromCode = NO;
}

- (double)minValue { return _minValue; }
- (void)setMinValue:(double)minValue { _minValue = minValue; [self _syncRange]; }
- (double)maxValue { return _maxValue; }
- (void)setMaxValue:(double)maxValue { _maxValue = maxValue; [self _syncRange]; }

- (double)doubleValue {
    if (_peer && !_updatingFromCode) {
        return gtk_range_get_value(GTK_RANGE(_peer));
    }
    return _doubleValue;
}

- (void)setDoubleValue:(double)doubleValue {
    _doubleValue = doubleValue;
    if (_peer) {
        _updatingFromCode = YES;
        g_signal_handlers_block_by_func(_peer, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
        gtk_range_set_value(GTK_RANGE(_peer), doubleValue);
        g_signal_handlers_unblock_by_func(_peer, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
        _updatingFromCode = NO;
    }
}

@end

/* The window's outer frame view (contentView.superview), wrapping _rootBox so coordinate conversions
   and hitTest: through window.contentView.superview work as in AppKit */
@interface _CRWindowFrameView : NSView
- (instancetype)initWithRootBox:(GtkWidget *)rootBox window:(NSWindow *)window;
@end

@implementation _CRWindowFrameView
- (CRViewPeer)_createPeer { return NULL; }
- (instancetype)initWithRootBox:(GtkWidget *)rootBox window:(NSWindow *)window {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _peer = rootBox ? GTK_WIDGET(g_object_ref(rootBox)) : NULL;
        _window = window;
    }
    return self;
}
@end

/* --- NSWindow (GTK4 GtkWindow) --- */

/* One -beginSheet:completionHandler: which has not ended yet */
@interface _CRSheetEntry : NSObject
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) void (^handler)(NSModalResponse);
@end

@implementation _CRSheetEntry
@end

@interface NSWindow () {
@public
    GtkWidget *_gtkWindow;
    GtkWidget *_rootBox;
    GtkWidget *_menuBarWidget;
    GtkWidget *_toolbarWidget;
    GtkWidget *_contentWidget;
    NSString *_title;
    NSView *_frameView;
    NSView *_contentView;
    NSToolbar *_toolbar;
    NSMutableArray *_toolbarItems;
    __weak NSResponder *_firstResponderView;
    NSSize _minSize;
    NSSize _wantedContentSize; /* the content area the program asked for; the menu bar and toolbar come on top */
    BOOL _countedOpen;
    BOOL _sendEventForwardedToSuper;
    BOOL _cursorRectsDisabled;
    BOOL _changingFirstResponder;
    BOOL _focusSettling;           /* GTK 4: the window has just been mapped, GTK's focus changes do not reach the first responder */
    BOOL _menuFocusActive;         /* the GTK focus is in (or was just in) a menu popover: the first responder is kept */
    BOOL _keyNotified;             /* the last key window state the notifications told */
    BOOL _responderChosen;         /* -makeFirstResponder: was called (initialFirstResponder then does not apply) */
    BOOL _initialResponderDone;    /* initialFirstResponder was applied at the first show */
    CGFloat _backingScaleOverride; /* tests: the scale this window reports (0: the real one) */
    CGFloat _lastBackingScale;     /* the scale the observers were last told of (0: not asked yet) */
    /* Sheets of this window: the first one is attached, the others wait for their turn */
    NSMutableArray<_CRSheetEntry *> *_sheets;
    __weak NSWindow *_sheetParent; /* set while this window is attached to another one as its sheet */
    BOOL _ownsSheetGroup;          /* this window made the GTK window group which keeps its sheet's modality to itself */
}
- (BOOL)_hasSheet:(NSWindow *)sheetWindow;
- (void)_presentSheet;
- (void)_detachSheet:(NSWindow *)sheetWindow;
- (void)_endAllSheets;
- (void)_dismissAsSheet;
- (void)_setFirstResponderInternal:(NSResponder *)responder;
- (void)_backingScaleMayHaveChanged;
- (void)_rebuildChrome;
- (void)_rebuildMenuBar;
- (void)_applyToolbarVisibility;
- (CGFloat)_chromeHeight;
- (void)_applyWantedContentSize;
- (GtkWidget *)_gtkWindowWidget;
@end

/* The windows that exist, not retained, so a change to the main menu can reach every menu bar */
#define CR_MAX_WINDOWS 256
static __unsafe_unretained NSWindow *g_windows[CR_MAX_WINDOWS];
static int g_windowCount;
/* The window that carries the main menu */
static __unsafe_unretained NSWindow *g_menuWindow;
/* The window most recently shown: where actions go when no window is the key one */
static __unsafe_unretained NSWindow *g_lastKeyWindow;

static void _cr_window_registry_add(NSWindow *w) {
    if (g_windowCount < CR_MAX_WINDOWS) g_windows[g_windowCount++] = w;
}

static void _cr_window_registry_remove(NSWindow *w) {
    if (g_menuWindow == w) g_menuWindow = nil;
    if (g_lastKeyWindow == w) g_lastKeyWindow = nil;
    for (int i = 0; i < g_windowCount; i++) {
        if (g_windows[i] == w) {
            for (int j = i + 1; j < g_windowCount; j++) g_windows[j - 1] = g_windows[j]; /* keep the order */
            g_windowCount--;
            return;
        }
    }
}

void _CRWindowToolbarsChanged(void) {
    for (int i = 0; i < g_windowCount; i++) {
        [g_windows[i] _applyToolbarVisibility];
    }
}

NSWindow *_CRActiveWindow(void) {
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] isKeyWindow]) return g_windows[i];
    }
    return g_lastKeyWindow ?: g_menuWindow;
}

/* The window which has this one as a sheet, attached or waiting: for -[NSApp endSheet:], which names no parent */
NSWindow *_CRSheetParent(NSWindow *sheetWindow) {
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] _hasSheet:sheetWindow]) return g_windows[i];
    }
    return nil;
}

NSWindow *_cr_window_for_widget(GtkWidget *widget) {
    GtkWidget *root = widget ? _cr_gtk_toplevel(widget) : NULL;
    if (!root) return nil;
    for (int i = 0; i < g_windowCount; i++) {
        if ([g_windows[i] _gtkWindowWidget] == root) return g_windows[i];
    }
    return nil;
}

void _CRMenuBarsNeedRebuild(void) {
    for (int i = 0; i < g_windowCount; i++) {
        [g_windows[i] _rebuildMenuBar];
    }
}

static void _cr_window_destroy_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    win->_gtkWindow = NULL;
    win->_rootBox = NULL;
    win->_menuBarWidget = NULL;
    win->_toolbarWidget = NULL;
    win->_contentWidget = NULL;
    if (win->_countedOpen) {
        win->_countedOpen = NO;
        _CRAppWindowClosed();
    }
}

/* The close button of the title bar: ask the delegate, then hide. Returning TRUE stops GTK from destroying it. */
static gboolean _cr_window_close_request_cb(GtkWindow *window, gpointer user_data) {
    (void)window;
    NSWindow *win = (__bridge NSWindow *)user_data;
    [win performClose:nil];
    return TRUE;
}

extern void _CRApplyThemeClass(GtkWidget *window);

/* Input to the window: GTK 4 calls the shared dispatch functions (_CREvents.h) from controllers of the toplevel
   (below), GTK 3 from its input router (gtk3/CRInput.m). */

#if CR_GTK == 4
static gboolean _cr_window_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
    NSWindow *window = (__bridge NSWindow *)user_data;
    CRKey key = _CRKeyFromGdk(keyval);
    NSEventModifierFlags flags = _CRModifierFlagsFromGdk(state);
    if (_CRKeyModifierFlag(key)) {
        _CRWindowFlagsChanged(window, key, keycode, flags, YES);
        return FALSE;
    }
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c))));
    return _CRWindowKeyPressed(window, focus, key, keycode, flags) ? TRUE : FALSE;
}

static void _cr_window_key_released_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state,
                                       gpointer user_data) {
    (void)c;
    _CRWindowFlagsChanged((__bridge NSWindow *)user_data, _CRKeyFromGdk(keyval), keycode,
                          _CRModifierFlagsFromGdk(state), NO);
}

static void _cr_window_pressed_cb(GtkGestureClick *gesture, int n_press, double x, double y, gpointer user_data) {
    NSWindow *win = (__bridge NSWindow *)user_data;
    guint btn = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    NSPoint point;
    GtkWidget *contentWidget = win->_contentView ? [win->_contentView _peer] : NULL;
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    if (win->_gtkWindow && contentWidget && gtk_widget_compute_point(win->_gtkWindow, contentWidget, &in, &out)) {
        point = NSMakePoint(out.x, (CGFloat)gtk_widget_get_height(contentWidget) - out.y);
    } else {
        int wh = win->_gtkWindow ? gtk_widget_get_height(win->_gtkWindow) : 0;
        point = NSMakePoint(x, (CGFloat)wh - y);
    }
    if (!_CRWindowSendMouseDown(win, btn, n_press, _cr_gesture_modifiers(GTK_GESTURE(gesture)), point)) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
    }
}
#endif

/* The window became or stopped being the active one: tell observers (views draw active/inactive colours) */
static void _cr_window_active_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow) return;
    BOOL active = gtk_window_is_active(GTK_WINDOW(object)) ? YES : NO;
    if (active == win->_keyNotified) return; /* GTK notifies on every change of the property: tell only what changed */
    win->_keyNotified = active;
    if (active) g_lastKeyWindow = win;
    NSNotification *note = [NSNotification notificationWithName:active ? NSWindowDidBecomeKeyNotification
                                                                       : NSWindowDidResignKeyNotification
                                                          object:win];
    /* the delegate hears of it as in AppKit, before the observers */
    id delegate = win.delegate;
    SEL selector = active ? @selector(windowDidBecomeKey:) : @selector(windowDidResignKey:);
    if ([delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:note.name object:win];
}

/* "notify::scale-factor" of the toplevel (both GTK versions emit it when the window gets another scale factor, for
   instance on another monitor) */
static void _cr_window_scale_factor_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)object;
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (win && win->_gtkWindow) [win _backingScaleMayHaveChanged];
}

/* The first responder follows the GTK focus (the NSView whose widget, or a widget inside it, has the focus), on both
   backends. The new first responder is not told twice: -makeFirstResponder: sets _changingFirstResponder while it
   moves the focus itself. */
static void _cr_window_focus_changed(NSWindow *win, GtkWidget *focus) {
    NSView *target = (focus && win->_contentView) ? [win->_contentView _deepestViewContainingPeer:focus] : nil;
    [win _setFirstResponderInternal:target];
}

#if CR_GTK == 3
/* "set-focus" (connected with _after: the focus has moved when it runs; GTK 3 has no focus-widget property) */
static void _cr_window_set_focus_cb(GtkWindow *window, GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow || win->_changingFirstResponder) return;
    _cr_window_focus_changed(win, gtk_window_get_focus(window));
}
#endif

#if CR_GTK == 4
/* The menus (popovers) which take the focus while they are open. On GTK 3 there is nothing of this: a menu is a window
   of its own which grabs the pointer, and the focus of the window stays where it was. */
static BOOL _cr_focus_is_in_menu_popover(GtkWidget *focus);

static void _cr_window_focus_widget_cb(GObject *object, GParamSpec *pspec, gpointer user_data) {
    (void)pspec;
    NSWindow *win = (__bridge NSWindow *)user_data;
    if (!win || !win->_gtkWindow || win->_changingFirstResponder) return;
    if (win->_focusSettling) return; /* GTK is still moving the focus about while it maps the window */
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(object));
    /* A menu (a context menu, the list of a popup button, the context menu of a text field) takes the GTK keyboard
     * focus while it is open, and GTK puts it somewhere else when the menu closes. AppKit's menus do not touch the
     * first responder, so while one is open the window keeps the responder it had, and when the last one has closed
     * the GTK focus is moved back to it (_cr_menu_popover_unmap_hook). */
    if (_cr_focus_is_in_menu_popover(focus)) {
        win->_menuFocusActive = YES;
        return;
    }
    if (win->_menuFocusActive) return;
    _cr_window_focus_changed(win, focus);
}

/* A GtkPopover that is a menu of the window: not an NSPopover (its contents are views, which can be first responder)
 * and not inside one (the list of a popup button in a popover is left to the popover's own focus handling) */
static BOOL _cr_popover_is_window_menu(GtkWidget *popover) {
    if (!GTK_IS_POPOVER(popover) || g_object_get_data(G_OBJECT(popover), "cr-nspopover")) return NO;
    for (GtkWidget *w = gtk_widget_get_parent(popover); w; w = gtk_widget_get_parent(w)) {
        if (g_object_get_data(G_OBJECT(w), "cr-nspopover")) return NO;
    }
    return YES;
}

static BOOL _cr_focus_is_in_menu_popover(GtkWidget *focus) {
    for (GtkWidget *w = focus; w; w = gtk_widget_get_parent(w)) {
        if (GTK_IS_POPOVER(w)) return _cr_popover_is_window_menu(w);
    }
    return NO;
}

static void _cr_release_cb(gpointer data) {
    if (data) (void)(__bridge_transfer id)data;
}

static gboolean _cr_menu_focus_restore_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    if (!win->_menuFocusActive) return G_SOURCE_REMOVE;
    win->_menuFocusActive = NO;
    if (!win->_gtkWindow) return G_SOURCE_REMOVE;
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(win->_gtkWindow));
    if (_cr_focus_is_in_menu_popover(focus)) {
        /* another menu is open: wait for it */
        win->_menuFocusActive = YES;
        return G_SOURCE_REMOVE;
    }
    NSResponder *responder = win->_firstResponderView;
    GtkWidget *w = [responder isKindOfClass:[NSView class]] ? [(NSView *)responder _peer] : NULL;
    if (w && w != focus && gtk_widget_get_mapped(w)) {
        win->_changingFirstResponder = YES;
        _crb_view_grab_focus(w);
        win->_changingFirstResponder = NO;
    } else if (!w && focus) {
        /* no responder: nothing to give the focus back to, follow GTK */
        NSView *target = win->_contentView ? [win->_contentView _deepestViewContainingPeer:focus] : nil;
        [win _setFirstResponderInternal:target];
    }
    return G_SOURCE_REMOVE;
}

static gboolean _cr_menu_popover_unmap_hook(GSignalInvocationHint *hint, guint n_values, const GValue *values, gpointer data) {
    (void)hint; (void)n_values; (void)data;
    GObject *object = g_value_get_object(&values[0]);
    if (!GTK_IS_WIDGET(object) || !_cr_popover_is_window_menu(GTK_WIDGET(object))) return TRUE;
    NSWindow *win = _cr_window_for_widget(GTK_WIDGET(object));
    if (win && win->_menuFocusActive) {
        /* after GTK has moved the focus out of the closing menu */
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_menu_focus_restore_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
    return TRUE; /* keep the hook */
}
#endif

#if CR_GTK == 4
/* GTK 4 clears the focus while it maps a window for the first time and then picks a widget of its own, which would
   replace the first responder chosen before the window was shown. After the mapping has settled the GTK focus is put
   back on the first responder's widget; until then GTK's focus changes are not passed on to the first responder. */
static gboolean _cr_window_focus_settled_idle(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    if (!win->_gtkWindow) return G_SOURCE_REMOVE;
    win->_focusSettling = NO;
    NSView *view = [win->_firstResponderView isKindOfClass:[NSView class]] ? (NSView *)win->_firstResponderView : nil;
    GtkWidget *w = (view && view.window == win) ? [view _peer] : NULL;
    if (w && !_cr_gtk_focus_within(w)) {
        win->_changingFirstResponder = YES;
        _crb_view_grab_focus(w);
        win->_changingFirstResponder = NO;
    } else if (!win->_firstResponderView) {
        _cr_window_focus_changed(win, gtk_window_get_focus(GTK_WINDOW(win->_gtkWindow))); /* none chosen: follow GTK */
    }
    return G_SOURCE_REMOVE;
}
#endif

static void _cr_window_map_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
#if CR_GTK == 4
    if (!win->_focusSettling) {
        win->_focusSettling = YES;
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, _cr_window_focus_settled_idle, (__bridge_retained void *)win, (GDestroyNotify)_cr_release_cb);
    }
#endif
    [win _applyWantedContentSize];
    /* the first time the window is shown, the view the program named gets the focus, unless it chose one itself */
    if (!win->_initialResponderDone) {
        win->_initialResponderDone = YES;
        NSView *initial = win.initialFirstResponder;
        if (initial && !win->_responderChosen && initial.window == win) [win makeFirstResponder:initial];
    }
}

@implementation NSWindow

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag {
    (void)backingStoreType;
    (void)flag;

    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
#if CR_GTK == 4
        static gulong menuUnmapHook = 0;
        if (!menuUnmapHook) {
            /* the signals of GtkWidget exist only once its class is initialised, which happens with the first widget
               (the lookup found nothing before the first window and GLib logged a CRITICAL) */
            g_type_class_ref(GTK_TYPE_WIDGET);
            menuUnmapHook = g_signal_add_emission_hook(g_signal_lookup("unmap", GTK_TYPE_WIDGET), 0,
                                                       _cr_menu_popover_unmap_hook, NULL, NULL);
        }
#endif
        _toolbarItems = [NSMutableArray array];
        _cr_window_registry_add(self);
        _gtkWindow = _cr_gtk_window_new();
        if (_gtkWindow) {
            _CRApplyThemeClass(_gtkWindow);
            _wantedContentSize = contentRect.size;
            gtk_window_set_default_size(GTK_WINDOW(_gtkWindow),
                                        (gint)contentRect.size.width,
                                        (gint)contentRect.size.height);
            gtk_window_set_resizable(GTK_WINDOW(_gtkWindow),
                                     (style & NSWindowStyleMaskResizable) ? TRUE : FALSE);
            g_signal_connect(_gtkWindow, "notify::is-active", G_CALLBACK(_cr_window_active_cb), (__bridge void *)self);
            g_signal_connect(_gtkWindow, "notify::scale-factor", G_CALLBACK(_cr_window_scale_factor_cb), (__bridge void *)self);
            _lastBackingScale = [self backingScaleFactor];
#if CR_GTK == 4
            g_signal_connect(_gtkWindow, "notify::focus-widget", G_CALLBACK(_cr_window_focus_widget_cb), (__bridge void *)self);
            GtkEventController *keyEquivalents = gtk_event_controller_key_new();
            gtk_event_controller_set_propagation_phase(keyEquivalents, GTK_PHASE_CAPTURE);
            g_signal_connect(keyEquivalents, "key-pressed", G_CALLBACK(_cr_window_key_cb), (__bridge void *)self);
            g_signal_connect(keyEquivalents, "key-released", G_CALLBACK(_cr_window_key_released_cb), (__bridge void *)self);
            gtk_widget_add_controller(_gtkWindow, keyEquivalents);

            GtkGesture *winClick = gtk_gesture_click_new();
            gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(winClick), 0);
            gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(winClick), GTK_PHASE_CAPTURE);
            g_signal_connect(winClick, "pressed", G_CALLBACK(_cr_window_pressed_cb), (__bridge void *)self);
            gtk_widget_add_controller(_gtkWindow, GTK_EVENT_CONTROLLER(winClick));
#else
            /* One input router on the toplevel: mouse, scroll and keys for the views, the key equivalents, the Escape
               and Return buttons and -sendEvent: for presses (gtk3/CRInput.m). The first responder follows the GTK
               focus through "set-focus" (after GTK has moved it). */
            _cr_input_install_window(_gtkWindow, (__bridge void *)self);
            g_signal_connect_after(_gtkWindow, "set-focus", G_CALLBACK(_cr_window_set_focus_cb), (__bridge void *)self);
#endif

            g_signal_connect(_gtkWindow, "destroy", G_CALLBACK(_cr_window_destroy_cb), (__bridge void *)self);
            _cr_gtk_window_connect_close(_gtkWindow, _cr_window_close_request_cb, (__bridge void *)self);
            g_signal_connect(_gtkWindow, "map", G_CALLBACK(_cr_window_map_cb), (__bridge void *)self);

            _rootBox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
            _cr_gtk_set_child(_gtkWindow, _rootBox);
            _frameView = [[_CRWindowFrameView alloc] initWithRootBox:_rootBox window:self];

            _CRAutoLayoutContainerView *defaultContent = [[_CRAutoLayoutContainerView alloc] initWithFrame:contentRect];
            self.contentView = defaultContent;
        }
    }
    return self;
}

- (void)dealloc {
    for (_CRSheetEntry *entry in _sheets) {
        if (entry.window->_gtkWindow && entry == _sheets.firstObject) [self _detachSheet:entry.window];
    }
    _cr_window_registry_remove(self);
    _changingFirstResponder = YES;
    _firstResponderView = nil;
    if (_gtkWindow) {
        GtkWidget *win = _gtkWindow;
        _gtkWindow = NULL;
        _CRDisconnectWidgetSignals(win, (__bridge void *)self);
#if CR_GTK == 3
        /* a menu of the bar that is still open when the window goes (SIGTERM, the program quits) must be closed
           first, else GTK 3 reaches for the window of a menu that is already gone: "GTK_IS_WINDOW (window)" CRITICAL */
        if (_menuBarWidget) gtk_menu_shell_cancel(GTK_MENU_SHELL(_menuBarWidget));
#endif
        _cr_gtk_window_destroy(win);
    }
}

- (GtkWidget *)_gtkWindowWidget { return _gtkWindow; }

/* Replaces only the menu bar, after the main menu changed */
- (void)_rebuildMenuBar {
    if (!_gtkWindow || !_rootBox) return;
    if (_menuBarWidget) {
        _cr_gtk_box_remove(_rootBox, _menuBarWidget);
        _menuBarWidget = NULL;
    }
    /* The main menu belongs to the program's first window. The other windows (Preferences, dialogs) have none:
       a menu bar on each of them is not what a Mac program looks like. */
    if (g_menuWindow == self && NSApp && NSApp.mainMenu) {
        _menuBarWidget = _CRMenuCreateMenuBarWidget(NSApp.mainMenu, _gtkWindow);
        if (_menuBarWidget) _cr_gtk_box_prepend(_rootBox, _menuBarWidget);
    }
}

/* The height of what ApeKitten puts above the content inside the GTK window: the menu bar and the toolbar */
- (CGFloat)_chromeHeight {
    CGFloat total = 0.0;
    GtkWidget *parts[2] = { _menuBarWidget, _toolbarWidget };
    for (int i = 0; i < 2; i++) {
        if (!parts[i]) continue;
        int minimum = 0;
        _cr_gtk_measure(parts[i], GTK_ORIENTATION_VERTICAL, -1, &minimum, NULL);
        total += (CGFloat)minimum;
    }
    return total;
}

/* AppKit sizes a window by its content area; GTK sizes it with the chrome included.
   GTK4 automatically enforces the content view's Cassowary minimum size as a floor. */
- (void)_applyWantedContentSize {
    if (!_gtkWindow || _wantedContentSize.width <= 0.0 || _wantedContentSize.height <= 0.0) return;
    _cr_gtk_window_set_size(_gtkWindow, (gint)_wantedContentSize.width,
                            (gint)(_wantedContentSize.height + [self _chromeHeight]));
}

- (void)_rebuildChrome {
    if (!_gtkWindow || !_rootBox) return;

    /* taking the content widget out of the window drops GTK's focus (GTK 4 sets it to nothing and notifies), and a
       window which is not shown yet picks its own when it is: the first responder is kept, and the focus put back on
       its widget when the content is in again */
    NSResponder *keepResponder = _firstResponderView;
    BOOL wasChanging = _changingFirstResponder;
    _changingFirstResponder = YES;
    if (_menuBarWidget) {
        _cr_gtk_box_remove(_rootBox, _menuBarWidget);
        _menuBarWidget = NULL;
    }
    if (_toolbarWidget) {
        _cr_gtk_box_remove(_rootBox, _toolbarWidget);
        _toolbarWidget = NULL;
    }
    if (_contentWidget) {
        _cr_gtk_box_remove(_rootBox, _contentWidget);
        _contentWidget = NULL;
    }

    if (g_menuWindow == self && NSApp && NSApp.mainMenu) {
        _menuBarWidget = _CRMenuCreateMenuBarWidget(NSApp.mainMenu, _gtkWindow);
        if (_menuBarWidget) {
            _cr_gtk_box_append(_rootBox, _menuBarWidget);
        }
    }

    [_toolbarItems removeAllObjects];
    if (_toolbar) {
        _toolbarWidget = _CRToolbarCreateWidget(_toolbar, _toolbarItems);
        if (_toolbarWidget) {
            _cr_gtk_set_visible(_toolbarWidget, _toolbar.visible ? TRUE : FALSE);
            _cr_gtk_box_append(_rootBox, _toolbarWidget);
        }
    }

    if (_contentView) {
        _contentWidget = [_contentView _peer];
        if (_contentWidget) {
            gtk_widget_set_hexpand(_contentWidget, TRUE);
            gtk_widget_set_vexpand(_contentWidget, TRUE);
            _cr_gtk_box_append(_rootBox, _contentWidget);
        }
    }
    [self _applyWantedContentSize];
    _changingFirstResponder = wasChanging;
    if (keepResponder) {
        NSView *view = [keepResponder isKindOfClass:[NSView class]] ? (NSView *)keepResponder : nil;
        GtkWidget *w = (view && view.window == self) ? [view _peer] : NULL;
        if (w) {
            _changingFirstResponder = YES;
            _crb_view_grab_focus(w);
            _changingFirstResponder = wasChanging;
        } else {
            [self _setFirstResponderInternal:nil]; /* its view is not in the window any more */
        }
    }
}

/* View > Show Toolbar / Hide Toolbar */
- (void)toggleToolbarShown:(id)sender {
    (void)sender;
    if (_toolbar) _toolbar.visible = !_toolbar.visible;
}

/* The title of the View menu's item says what it does now, as AppKit does for this window action */
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(toggleToolbarShown:)) {
        if (!_toolbar) return NO;
        menuItem.title = _toolbar.visible ? @"Hide Toolbar" : @"Show Toolbar";
    }
    return YES;
}

- (void)_applyToolbarVisibility {
    if (_toolbarWidget && _toolbar) {
        _cr_gtk_set_visible(_toolbarWidget, _toolbar.visible ? TRUE : FALSE);
        [self _applyWantedContentSize];
    }
}

- (NSString *)title { return _title; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    if (_gtkWindow && _title && !_sheetParent) {
        gtk_window_set_title(GTK_WINDOW(_gtkWindow), [_title UTF8String]);
    }
}

- (NSSize)minSize { return _minSize; }
- (void)setMinSize:(NSSize)minSize {
    _minSize = minSize;
    if (_gtkWindow) {
        gtk_widget_set_size_request(_gtkWindow, (gint)minSize.width, (gint)minSize.height);
    }
}

- (NSView *)contentView { return _contentView; }
- (void)setContentView:(NSView *)contentView {
    if (_contentView) {
        if (_contentView != contentView) _CRViewDropFocus(self, _contentView); /* the same view keeps its focus */
        if (_contentView.superview == _frameView) {
            [_contentView _setSuperview:nil];
        }
        [_contentView _setWindow:nil];
    }
    _contentView = contentView;
    if (_contentView) {
        [_contentView _setWindow:self];
        [_contentView _setSuperview:_frameView];
    }
    [self _rebuildChrome];
}

- (void)setContentViewController:(NSViewController *)contentViewController {
    _contentViewController = contentViewController;
    if (contentViewController && contentViewController.view) {
        self.contentView = contentViewController.view;
    }
}

- (NSRect)frame {
    int w = _gtkWindow ? _cr_gtk_width(_gtkWindow) : 0;
    int h = _gtkWindow ? _cr_gtk_height(_gtkWindow) : 0;
    return NSMakeRect(0, 0, w > 0 ? (CGFloat)w : _minSize.width, h > 0 ? (CGFloat)h : _minSize.height);
}

/* The scale factor of this window: the one the test asked for, else the one GTK gives the window (that of its
   monitor, it follows the window to another monitor), else that of the main screen */
- (CGFloat)backingScaleFactor {
    if (_backingScaleOverride > 0.0) return _backingScaleOverride;
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    if (_gtkWindow) return (CGFloat)_cr_gtk_widget_scale(_gtkWindow);
    return [[NSScreen mainScreen] backingScaleFactor];
}

/* The screen (monitor) the window is on, with the scale factor of the window */
- (NSScreen *)screen {
    return [NSScreen _screenForGtkWidget:_gtkWindow];
}

static void _cr_view_backing_changed(NSView *view) {
    [view viewDidChangeBackingProperties];
    [view setNeedsDisplay:YES];
    for (NSView *sub in [view subviews]) _cr_view_backing_changed(sub);
}

/* The scale factor may have changed: when it did, tell the delegate, the observers and the views, which draw again.
   The first call only remembers the scale. */
- (void)_backingScaleMayHaveChanged {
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
}

- (void)_setBackingScaleFactorOverride:(CGFloat)scale {
    [self _backingScaleMayHaveChanged]; /* remember the scale before the change */
    _backingScaleOverride = scale > 0.0 ? scale : 0.0;
    [self _backingScaleMayHaveChanged];
}

- (NSWindow *)sheetParent {
    return _sheetParent;
}

- (BOOL)isVisible {
    return (_gtkWindow && gtk_widget_get_visible(_gtkWindow)) ? YES : NO;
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
    return self;
}

- (NSUndoManager *)undoManager {
    static NSUndoManager *um = nil;
    if (!um) um = [[NSUndoManager alloc] init];
    return um;
}

- (id)contentLayoutGuide {
    NSLayoutGuide *g = [[NSLayoutGuide alloc] init];
    g.owningView = _contentView;
    return g;
}

- (void)orderFrontRegardless {
    [self makeKeyAndOrderFront:nil];
}

- (BOOL)_getPointerLocation:(NSPoint *)point {
    double x = 0, y = 0;
    GtkWidget *top = _gtkWindow;
    if (!top || !_cr_gtk_pointer_in_toplevel(top, &x, &y)) return NO;
    GtkWidget *root = _contentView ? [_contentView _peer] : NULL;
    double ox, oy;
    if (root && _cr_gtk_translate_point(top, root, x, y, &ox, &oy)) {
        *point = NSMakePoint(ox, (CGFloat)_cr_gtk_height(root) - oy);
    } else {
        *point = NSMakePoint(x, (CGFloat)_cr_gtk_height(top) - y);
    }
    return x >= 0 && y >= 0 && x < _cr_gtk_width(top) && y < _cr_gtk_height(top);
}

/* The view makes its cursor rects again the next time a pointer position asks for them (see NSView) */
- (void)invalidateCursorRectsForView:(NSView *)view {
    if (view) view->_cursorRectsValid = NO;
}

static void _cr_invalidate_cursor_rects_in(NSView *view) {
    view->_cursorRectsValid = NO;
    for (NSView *sub in view->_subviews) _cr_invalidate_cursor_rects_in(sub);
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

- (NSPoint)convertPointFromScreen:(NSPoint)point {
    return point;
}

- (NSPoint)convertPointToScreen:(NSPoint)point {
    return point;
}

- (NSRect)convertRectFromScreen:(NSRect)rect {
    return rect;
}

- (NSRect)convertRectToScreen:(NSRect)rect {
    return rect;
}

- (NSRect)frameRectForContentRect:(NSRect)contentRect {
    /* The menu bar and toolbar are part of the frame, not of the content */
    NSRect frame = contentRect;
    frame.size.height += [self _chromeHeight];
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

- (void)setFrame:(NSRect)frameRect display:(BOOL)displayFlag animate:(BOOL)animateFlag {
    (void)animateFlag;
    [self setFrame:frameRect display:displayFlag];
}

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

/* The key view loop is GTK's focus chain (what Tab walks): the focus moves, and the first responder follows it */
- (void)selectNextKeyView:(id)sender {
    (void)sender;
    if (_gtkWindow) gtk_widget_child_focus(_gtkWindow, GTK_DIR_TAB_FORWARD);
}

- (void)selectPreviousKeyView:(id)sender {
    (void)sender;
    if (_gtkWindow) gtk_widget_child_focus(_gtkWindow, GTK_DIR_TAB_BACKWARD);
}
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask { return _CRNextEventMatchingMask(mask); }

- (BOOL)isKeyWindow {
    return (_gtkWindow && gtk_window_is_active(GTK_WINDOW(_gtkWindow))) ? YES : NO;
}

- (NSWindowOcclusionState)occlusionState {
    return [self isVisible] ? NSWindowOcclusionStateVisible : 0;
}

- (void)orderFront:(id)sender {
    [self makeKeyAndOrderFront:sender];
}

- (void)orderOut:(id)sender {
    (void)sender;
    if (_sheetParent) {
        /* A sheet which is hidden must not leave its parent blocked */
        [_sheetParent endSheet:self returnCode:NSModalResponseStop];
        return;
    }
    if (_gtkWindow) {
        gtk_widget_set_visible(_gtkWindow, FALSE);
    }
    if (g_menuWindow == self) g_menuWindow = nil; /* a hidden window gives up the menu bar */
}

- (void)setFrame:(NSRect)frameRect display:(BOOL)flag {
    (void)flag;
    if (_gtkWindow && frameRect.size.width > 0 && frameRect.size.height > 0) {
        /* A frame already includes the chrome (see frameRectForContentRect:) */
        _wantedContentSize = NSMakeSize(frameRect.size.width, frameRect.size.height - [self _chromeHeight]);
        _cr_gtk_window_set_size(_gtkWindow, (gint)frameRect.size.width, (gint)frameRect.size.height);
    }
}

- (void)setContentSize:(NSSize)size {
    if (_gtkWindow && size.width > 0 && size.height > 0) {
        _wantedContentSize = size;
        [self _applyWantedContentSize];
    }
}

/* Sheets, as in AppKit: -beginSheet: returns at once, the handler runs when the sheet is ended, with the code
   it was ended with. A sheet is modal to its parent only: the two get a GTK window group of their own, so the
   program's other windows stay usable. Where it appears is the window manager's choice (GTK 4 cannot move a
   window); being modal and transient, it is put over its parent. */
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
    GtkWidget *sheet = sheetWindow->_gtkWindow;
    if (sheet && _gtkWindow) {
        if (!gtk_window_has_group(GTK_WINDOW(_gtkWindow))) {
            GtkWindowGroup *group = gtk_window_group_new();
            gtk_window_group_add_window(group, GTK_WINDOW(_gtkWindow));
            g_object_unref(group); /* its windows hold it */
            _ownsSheetGroup = YES;
        }
        gtk_window_group_add_window(gtk_window_get_group(GTK_WINDOW(_gtkWindow)), GTK_WINDOW(sheet));
        gtk_window_set_transient_for(GTK_WINDOW(sheet), GTK_WINDOW(_gtkWindow));
        gtk_window_set_modal(GTK_WINDOW(sheet), TRUE);
        gtk_window_set_title(GTK_WINDOW(sheet), ""); /* sheets show no title */
    }
    [sheetWindow makeKeyAndOrderFront:nil];
}

/* Takes the attached sheet off this window and hides it. Unlike -close, this posts no notification. */
- (void)_detachSheet:(NSWindow *)sheetWindow {
    sheetWindow->_sheetParent = nil;
    GtkWidget *sheet = sheetWindow->_gtkWindow;
    if (!sheet) return;
    gtk_window_set_modal(GTK_WINDOW(sheet), FALSE);
    gtk_widget_set_visible(sheet, FALSE);
    gtk_window_set_transient_for(GTK_WINDOW(sheet), NULL);
    if (gtk_window_has_group(GTK_WINDOW(sheet))) {
        gtk_window_group_remove_window(gtk_window_get_group(GTK_WINDOW(sheet)), GTK_WINDOW(sheet));
    }
    gtk_window_set_title(GTK_WINDOW(sheet), sheetWindow->_title ? [sheetWindow->_title UTF8String] : NULL);
    if (sheetWindow->_countedOpen) {
        sheetWindow->_countedOpen = NO;
        if (!_CRAppWindowClosed()) sheetWindow->_countedOpen = YES;
    }
    if (g_lastKeyWindow == sheetWindow) g_lastKeyWindow = self;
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
        [self _detachSheet:sheetWindow];
        if (_sheets.count) {
            [self _presentSheet];
        } else {
            if (_ownsSheetGroup && _gtkWindow && gtk_window_has_group(GTK_WINDOW(_gtkWindow))) {
                gtk_window_group_remove_window(gtk_window_get_group(GTK_WINDOW(_gtkWindow)), GTK_WINDOW(_gtkWindow));
            }
            _ownsSheetGroup = NO;
            if (_gtkWindow && gtk_widget_get_visible(_gtkWindow)) gtk_window_present(GTK_WINDOW(_gtkWindow));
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

- (void)center {
    /* GTK4 lets the compositor/WM position windows */
}

- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    if (_gtkWindow) {
        /* The first main window shown carries the menu bar, until it is closed: then the next one shown takes it.
           Panels (utility windows) and sheets never do. */
        if (!g_menuWindow && !_sheetParent && ![self isKindOfClass:NSClassFromString(@"NSPanel")]) {
            g_menuWindow = self;
        }
        g_lastKeyWindow = self;
        [self _rebuildChrome];
        if (!_countedOpen) {
            _countedOpen = YES;
            _CRAppWindowOpened();
        }
        gtk_window_present(GTK_WINDOW(_gtkWindow));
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
    [self _setFirstResponderInternal:responder];
    _changingFirstResponder = YES;
    if (_firstResponderView && [_firstResponderView isKindOfClass:[NSView class]]) {
        GtkWidget *w = [(NSView *)_firstResponderView _peer];
        if (w) {
            _crb_view_grab_focus(w);
        }
    } else if (_gtkWindow) {
        gtk_window_set_focus(GTK_WINDOW(_gtkWindow), NULL);
    }
    _changingFirstResponder = NO;
    return YES;
}

/* Closing hides the window instead of destroying its GTK window, so the same NSWindow can be shown again:
   window controllers keep their window (releasedWhenClosed = NO) and call showWindow: later. */
- (void)close {
    if (_sheetParent) {
        [_sheetParent endSheet:self returnCode:NSModalResponseStop];
        return;
    }
    if (!_gtkWindow || !gtk_widget_get_visible(_gtkWindow)) return;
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
    if (_gtkWindow) {
        gtk_widget_set_visible(_gtkWindow, FALSE);
    }
    if (g_menuWindow == self) g_menuWindow = nil; /* a closed window gives up the menu bar */
}

- (void)performClose:(id)sender {
    NSWindow *sheetWindow = self.attachedSheet;
    if (sheetWindow) {
        /* As on macOS, a window with a sheet cannot be closed: the sheet has to be answered first */
        if (sheetWindow->_gtkWindow) gtk_window_present(GTK_WINDOW(sheetWindow->_gtkWindow));
        return;
    }
    if (_sheetParent) {
        [self _dismissAsSheet];
        return;
    }
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(windowShouldClose:)] && ![delegate windowShouldClose:self]) {
        return;
    }
    (void)sender;
    [self close];
}

/* The Window and View menu actions. Whether they happen is up to the window manager. */
- (void)performMiniaturize:(id)sender {
    (void)sender;
    if (_gtkWindow) _cr_gtk_window_minimize(_gtkWindow);
}

- (void)performZoom:(id)sender {
    (void)sender;
    if (!_gtkWindow) return;
    if (gtk_window_is_maximized(GTK_WINDOW(_gtkWindow))) gtk_window_unmaximize(GTK_WINDOW(_gtkWindow));
    else gtk_window_maximize(GTK_WINDOW(_gtkWindow));
}

- (void)toggleFullScreen:(id)sender {
    (void)sender;
    if (!_gtkWindow) return;
    if (_cr_gtk_window_is_fullscreen(_gtkWindow)) gtk_window_unfullscreen(GTK_WINDOW(_gtkWindow));
    else gtk_window_fullscreen(GTK_WINDOW(_gtkWindow));
}

@end
