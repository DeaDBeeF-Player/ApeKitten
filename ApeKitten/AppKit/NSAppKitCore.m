/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <math.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- NSEvent & NSResponder --- */

/* Current input device state, as reported by the default seat. */
static GdkModifierType _cr_device_modifier_state(BOOL pointer) {
    GdkDisplay *display = gdk_display_get_default();
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    if (!seat) {
        return (GdkModifierType)0;
    }
    GdkDevice *device = pointer ? gdk_seat_get_pointer(seat) : gdk_seat_get_keyboard(seat);
    return device ? _cr_gtk_device_modifier_state(device) : (GdkModifierType)0;
}

/* A handler added with +addLocalMonitorForEventsMatchingMask:handler: */
@interface _CRLocalMonitor : NSObject {
@public
    NSEventMask _mask;
    NSEvent *(^_block)(NSEvent *);
}
@end
@implementation _CRLocalMonitor
@end
static NSMutableArray *g_localMonitors;

NSPoint _CRMouseLocation = { -1e6, -1e6 };

/* -[NSApplication currentEvent]: the event whose handler runs now (see _CRAppKitInternal.h) */
static NSEvent *g_currentEvent;

NSEvent *_CRCurrentEvent(void) { return g_currentEvent; }

NSEvent *_CRSetCurrentEvent(NSEvent *event) {
    NSEvent *previous = g_currentEvent;
    g_currentEvent = event;
    return previous;
}

@implementation NSEvent
/* The pointer on the screen, Y up from the bottom of the primary monitor. GTK 4 cannot tell where the pointer is
   outside of its windows: there it is the last position a view saw (in window coordinates), or far off after the
   pointer left. */
+ (NSPoint)mouseLocation {
    double x, y;
    GdkRectangle primary;
    if (_cr_gtk_pointer_on_screen(&x, &y) && _cr_gtk_monitor_geometry(0, &primary, NULL)) {
        return NSMakePoint(x, (CGFloat)(primary.y + primary.height) - y);
    }
    return _CRMouseLocation;
}
/* The buttons held, kept from the presses and releases the views get: the pointer device does not always report
   its buttons (the state read from it is empty during a drag) */
NSUInteger _CRPressedButtonsMask;

+ (NSUInteger)pressedMouseButtons {
    GdkModifierType state = _cr_device_modifier_state(YES);
    NSUInteger buttons = _CRPressedButtonsMask;
    if (state & GDK_BUTTON1_MASK) buttons |= (1 << 0);
    if (state & GDK_BUTTON3_MASK) buttons |= (1 << 1); /* right */
    if (state & GDK_BUTTON2_MASK) buttons |= (1 << 2); /* middle */
    return buttons;
}
+ (NSEventModifierFlags)modifierFlags {
    GdkModifierType state = _cr_device_modifier_state(NO);
    NSEventModifierFlags flags = 0;
    if (state & GDK_SHIFT_MASK) flags |= NSEventModifierFlagShift;
    if (state & GDK_CONTROL_MASK) flags |= NSEventModifierFlagControl;
    if (state & GDK_ALT_MASK) flags |= NSEventModifierFlagOption;
    if (state & GDK_SUPER_MASK) flags |= NSEventModifierFlagCommand;
    if (state & GDK_LOCK_MASK) flags |= NSEventModifierFlagCapsLock;
    return flags;
}
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block {
    _CRLocalMonitor *monitor = [[_CRLocalMonitor alloc] init];
    monitor->_mask = mask;
    monitor->_block = [block copy];
    if (!g_localMonitors) g_localMonitors = [NSMutableArray array];
    [g_localMonitors addObject:monitor];
    return monitor;
}
+ (void)removeMonitor:(id)eventMonitor {
    if (eventMonitor) [g_localMonitors removeObject:eventMonitor];
}
@end

/* Key presses of a window go through the local monitors first; YES when one of them took the event */
BOOL _CRRunLocalKeyMonitors(NSEvent *event) {
    NSEventMask bit = (NSEventMask)1 << event.type;
    for (_CRLocalMonitor *monitor in [g_localMonitors copy]) {
        if (!(monitor->_mask & bit) || ![g_localMonitors containsObject:monitor]) continue;
        if (monitor->_block(event) == nil) return YES;
    }
    return NO;
}

/* Set when a key press reached the end of the responder chain in NSResponder's keyDown: (see _CRView's key handler) */
BOOL g_cr_key_down_unhandled = NO;
/* The same for mouseDown:, rightMouseDown: and scrollWheel: (GTK 3 lets the native widgets have what nobody took) */
BOOL g_cr_mouse_unhandled = NO;

@implementation NSResponder

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { return YES; }
- (BOOL)resignFirstResponder { return YES; }

- (void)mouseDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseDown:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)mouseUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseUp:event];
}
- (void)mouseDragged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseDragged:event];
}
- (void)mouseMoved:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseMoved:event];
}
- (void)mouseEntered:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseEntered:event];
}
- (void)mouseExited:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next mouseExited:event];
}
- (void)rightMouseDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next rightMouseDown:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)rightMouseUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next rightMouseUp:event];
}
- (void)rightMouseDragged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next rightMouseDragged:event];
}
- (void)otherMouseDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next otherMouseDown:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)otherMouseUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next otherMouseUp:event];
}
- (void)otherMouseDragged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next otherMouseDragged:event];
}
- (void)flagsChanged:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next flagsChanged:event];
}
- (void)scrollWheel:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next scrollWheel:event];
    else g_cr_mouse_unhandled = YES;
}
- (void)keyDown:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) {
        [next keyDown:event];
    }
    else {
        /* Nobody in the chain took the key: the GTK widget that delivered it should run its default handling (focus
           navigation, activation) as AppKit would hand the key on to the system. A keyDown: that does not call
           super, or whose chain ends in a responder that does something with the key, consumes it. */
        g_cr_key_down_unhandled = YES;
    }
}
- (void)keyUp:(NSEvent *)event {
    NSResponder *next = self.nextResponder;
    if (next) [next keyUp:event];
}

@end

/* --- NSButton (GTK4 GtkButton / GtkCheckButton) --- */

static void _cr_button_clicked_cb(GtkWidget *w, gpointer user_data) {
    /* A radio button which is switched off, because another one of its group was selected, does nothing */
    if (g_object_get_data(G_OBJECT(w), "cr-is-radio") && !_cr_gtk_check_get_active(w)) return;
    NSButton *btn = (__bridge NSButton *)user_data;
    id target = btn.target;
    SEL action = btn.action;
    if (!target && action) {
        [NSApp sendAction:action to:nil from:btn]; /* no target: whoever in the responder chain answers */
        return;
    }
    if (target && action) {
        IMP imp = class_getMethodImplementation(object_getClass(target), action);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, action, btn);
        }
    }
}

@interface NSButton () {
@public
    BOOL _isCheckbox;
    BOOL _isRadio;        /* a checkbox of the type NSButtonTypeRadio: exclusive with the radio buttons of its group */
    BOOL _radioGrouped;   /* it was put into the group of another radio button */
    NSString *_title;
    NSImage *_image;
    NSControlStateValue _state;
}
@end

@implementation NSButton

- (void)performClick:(id)sender {
    (void)sender;
    GtkWidget *w = [self _gtkWidget];
    if (!w || !gtk_widget_is_sensitive(w)) return;
#if CR_GTK == 3
    /* GTK 3 activates a button with a 250 ms timeout (to show it pressed), and returns at once: AppKit's click has
       been performed when performClick: returns */
    if (GTK_IS_BUTTON(w)) {
        gtk_button_clicked(GTK_BUTTON(w));
        return;
    }
#endif
    gtk_widget_activate(w);
}

/* The circular bezel is a round button (GTK's "circular" style, sized by the program's constraints) */
- (void)setBezelStyle:(NSUInteger)bezelStyle {
    _bezelStyle = bezelStyle;
    GtkWidget *w = [self _gtkWidget];
    if (!w) return;
    if (bezelStyle == NSBezelStyleCircular || bezelStyle == NSBezelStyleHelpButton) {
        _cr_gtk_add_class(w, "circular");
        _cr_gtk_add_class(w, "cr-circular");
    } else {
        _cr_gtk_remove_class(w, "circular");
        _cr_gtk_remove_class(w, "cr-circular");
    }
    if (bezelStyle == NSBezelStyleHelpButton) {
        /* the help button is a round button with a question mark, whatever its (empty) title is */
        gtk_widget_set_size_request(w, 24, 24);
        if (!_image && !_isCheckbox) gtk_button_set_label(GTK_BUTTON(w), "?");
    }
}

+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.title = title;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)buttonWithImage:(NSImage *)image target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.image = image;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)buttonWithTitle:(NSString *)title image:(NSImage *)image target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.title = title;
    b.image = image;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] _initAsCheckbox];
    b.title = title;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)radioButtonWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *b = [self alloc];
    b->_isRadio = YES; /* before the widget is made */
    b = [b _initAsCheckbox];
    b.title = title;
    b.target = target;
    b.action = action;
    return b;
}

/* The radio buttons of one superview which have the same action and target are exclusive: selecting one switches the
   others off (AppKit). GTK does that with a group (see _cr_gtk_radio_*); the group follows the superview, the action
   and the target, which are known only after the button is made. */
- (void)_updateRadioGroup {
    if (!_isRadio || !_gtkWidget) return;
    NSButton *leader = nil;
    if (_superview && self.action) {
        for (NSView *o in _superview->_subviews) {
            if (o == self || ![o isKindOfClass:[NSButton class]]) continue;
            NSButton *b = (NSButton *)o;
            if (b->_isRadio && b->_gtkWidget && b.action == self.action && b.target == self.target) {
                leader = b;
                break;
            }
        }
    }
    if (!leader && !_radioGrouped) return;
    /* joining a group switches the button on again if it was on, which is not a click */
    g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_button_clicked_cb, (__bridge void *)self);
    _cr_gtk_radio_join(_gtkWidget, leader ? leader->_gtkWidget : NULL);
    g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_button_clicked_cb, (__bridge void *)self);
    _radioGrouped = (leader != nil);
}

- (void)_setSuperview:(NSView *)sv {
    [super _setSuperview:sv];
    [self _updateRadioGroup];
}

- (void)removeFromSuperview {
    [super removeFromSuperview];
    [self _updateRadioGroup];
}

- (void)setTarget:(id)target {
    [super setTarget:target];
    [self _updateRadioGroup];
}

- (void)setAction:(SEL)action {
    [super setAction:action];
    [self _updateRadioGroup];
}

- (instancetype)_initAsCheckbox {
    _isCheckbox = YES;
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.enabled = YES;
        _state = NSControlStateValueOff;
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.enabled = YES;
        _state = NSControlStateValueOff;
        _bordered = YES;
    }
    return self;
}

- (void)setBordered:(BOOL)bordered {
    _bordered = bordered;
    if (_gtkWidget && !_isCheckbox) {
        _cr_gtk_button_set_framed(_gtkWidget, bordered ? TRUE : FALSE);
        if (bordered) _cr_gtk_remove_class(_gtkWidget, "cr-borderless");
        else _cr_gtk_add_class(_gtkWidget, "cr-borderless");
    }
}

- (void)setKeyEquivalent:(NSString *)keyEquivalent {
    _keyEquivalent = [keyEquivalent copy];
    if (_gtkWidget && !_isCheckbox) {
        BOOL isDefault = [_keyEquivalent isEqualToString:@"\r"];
        if (isDefault) _cr_gtk_add_class(_gtkWidget, "suggested-action");
        else _cr_gtk_remove_class(_gtkWidget, "suggested-action");
    }
}

/* In GTK4, gtk_check_button_set_label() uses a private non-wrapping label that gtk_check_button_get_child()
   does not expose. Install our own wrapping GtkLabel as the child so long checkbox titles wrap instead of
   forcing their container wider. */
- (void)_setCheckboxTitle:(const char *)cstr onWidget:(GtkWidget *)cb {
    if (!cb || !GTK_IS_CHECK_BUTTON(cb)) return;
    GtkWidget *child = _cr_gtk_get_child(cb);
    if (!child || !GTK_IS_LABEL(child)) {
        child = gtk_label_new(cstr ? cstr : "");
        _cr_gtk_label_set_wrap(child, TRUE, PANGO_WRAP_WORD_CHAR);
        gtk_label_set_xalign(GTK_LABEL(child), 0.0f);
        _cr_gtk_set_child(cb, child);
    } else {
        gtk_label_set_text(GTK_LABEL(child), cstr ? cstr : "");
    }
}

- (GtkWidget *)_createGtkWidget {
    if (_isCheckbox) {
        GtkWidget *cb = _isRadio ? _cr_gtk_radio_new() : gtk_check_button_new();
        if (_isRadio) g_object_set_data(G_OBJECT(cb), "cr-is-radio", GINT_TO_POINTER(1));
        [self _setCheckboxTitle:"" onWidget:cb];
        g_signal_connect(cb, "toggled", G_CALLBACK(_cr_button_clicked_cb), (__bridge void *)self);
        return cb;
    }
    GtkWidget *btn = gtk_button_new_with_label("");
    g_signal_connect(btn, "clicked", G_CALLBACK(_cr_button_clicked_cb), (__bridge void *)self);
    return btn;
}

- (void)setButtonType:(NSButtonType)type {
    BOOL radio = (type == NSButtonTypeRadio);
    if ((type == NSButtonTypeSwitch || radio) && (!_isCheckbox || _isRadio != radio)) {
        _state = [self state]; /* what the old widget shows */
        _isCheckbox = YES;
        _isRadio = radio;
        _radioGrouped = NO;
        if (_gtkWidget) {
            g_signal_handlers_disconnect_by_data(_gtkWidget, (__bridge void *)self);
            g_object_set_data(G_OBJECT(_gtkWidget), "cr-nsview", NULL);
            g_object_unref(_gtkWidget);
        }
        _gtkWidget = [self _createGtkWidget];
        g_object_ref_sink(_gtkWidget);
        _CRViewApplyFocusPolicy(self, _gtkWidget);
        g_object_set_data(G_OBJECT(_gtkWidget), "cr-nsview", (__bridge void *)self);
        if (_title) {
            [self _setCheckboxTitle:[_title UTF8String] onWidget:_gtkWidget];
        }
        if (_isRadio) _cr_gtk_radio_set_active(_gtkWidget, _state == NSControlStateValueOn);
        else _cr_gtk_check_set_active(_gtkWidget, _state == NSControlStateValueOn);
        gtk_widget_set_sensitive(_gtkWidget, self.isEnabled ? TRUE : FALSE);
        [self _applyFont]; /* a new widget */
        [self _updateRadioGroup];
    }
}

- (NSString *)title { return _title ? _title : @""; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    const char *cstr = _title ? [_title UTF8String] : "";
    if (!_gtkWidget) return;
    if (_isCheckbox) {
        [self _setCheckboxTitle:cstr onWidget:_gtkWidget];
    } else if (_image) {
        [self _updateImageContent];
    } else {
        gtk_button_set_label(GTK_BUTTON(_gtkWidget), (_bezelStyle == NSBezelStyleHelpButton && !*cstr) ? "?" : cstr);
    }
}

/* A push button with a picture shows it, with the title next to it when there is one */
- (void)_updateImageContent {
    if (!_gtkWidget || _isCheckbox) return;
    GtkWidget *icon = _image ? _cr_image_widget_for_nsimage(_image, 0) : NULL;
    if (icon && _title.length == 0) _cr_gtk_add_class(_gtkWidget, "cr-image-only");
    else _cr_gtk_remove_class(_gtkWidget, "cr-image-only");
    if (!icon) {
        gtk_button_set_label(GTK_BUTTON(_gtkWidget), _title ? [_title UTF8String] : "");
        return;
    }
    if (_title.length == 0) {
        _cr_gtk_set_child(_gtkWidget, icon);
        return;
    }
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
    _cr_gtk_box_append(box, icon);
    _cr_gtk_box_append(box, gtk_label_new([_title UTF8String]));
    _cr_gtk_set_child(_gtkWidget, box);
}

- (NSControlStateValue)state {
    if (_gtkWidget && _isCheckbox) {
        return _cr_gtk_check_get_active(_gtkWidget)
            ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return _state;
}

- (void)setState:(NSControlStateValue)state {
    _state = state;
    if (_gtkWidget && _isCheckbox) {
        g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_button_clicked_cb, (__bridge void *)self);
        if (_isRadio) _cr_gtk_radio_set_active(_gtkWidget, state == NSControlStateValueOn);
        else _cr_gtk_check_set_active(_gtkWidget, state == NSControlStateValueOn);
        g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_button_clicked_cb, (__bridge void *)self);
    }
}

- (NSImage *)image { return _image; }
- (void)setImage:(NSImage *)image {
    _image = image;
    [self _updateImageContent];
    /* the picture widget holds a copy of the pixels: a theme change builds it again */
    if (image && _gtkWidget && !g_object_get_data(G_OBJECT(_gtkWidget), "cr-theme-observer")) {
        g_object_set_data(G_OBJECT(_gtkWidget), "cr-theme-observer", GINT_TO_POINTER(1));
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_themeChanged)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
}

- (void)_themeChanged {
    if (_image) [self _updateImageContent];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

/* --- NSMenu & NSMenuItem (GTK4 GMenu + GtkPopoverMenu) --- */

@interface NSMenuItem () {
@public
    BOOL _separatorItem;
}
@end

extern void _CRMenuBarsNeedRebuild(void); /* NSView.m: rebuilds the menu bar of every window */

@implementation NSMenuItem

+ (NSMenuItem *)separatorItem {
    NSMenuItem *item = [[NSMenuItem alloc] init];
    item->_separatorItem = YES;
    item.enabled = NO;
    return item;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _enabled = YES;
        _title = @"";
        _keyEquivalent = @"";
        /* AppKit's default: an item with a key equivalent is Command+key (Control here, see _cr_item_accel); a
           program that wants the bare key sets the mask to 0 */
        _keyEquivalentModifierMask = NSEventModifierFlagCommand;
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode {
    self = [self init];
    if (self) {
        _title = string ? [string copy] : @"";
        _action = selector;
        _keyEquivalent = charCode ? [charCode copy] : @"";
    }
    return self;
}

- (BOOL)isSeparatorItem { return _separatorItem; }

static int _crMenuRefreshDepth = 0;

- (void)setHidden:(BOOL)hidden {
    if (_hidden == hidden) return;
    _hidden = hidden;
    /* The menu bars are built from the menu, so they have to follow */
    if (_crMenuRefreshDepth == 0) {
        _CRMenuBarsNeedRebuild();
    }
}

@end

/* The view a context menu was opened on, kept with the menu's actions; nil for the menu bar */
static NSView *_cr_menu_context_view(GSimpleActionGroup *group) {
    return group ? (__bridge NSView *)g_object_get_data(G_OBJECT(group), "cr-context-view") : nil;
}

static void _cr_menu_item_perform(NSMenuItem *item, NSView *contextView) {
    id target = item.target;
    SEL sel = item.action;
    if (!target && sel) {
        /* No target: whoever in the responder chain can do it */
        id receiver = _CRTargetForAction(sel, contextView);
        if (receiver) [NSApp sendAction:sel to:receiver from:item];
        return;
    }
    if (target && sel) {
        IMP imp = class_getMethodImplementation(object_getClass(target), sel);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, sel, item);
        }
    }
}

static void _cr_menu_action_activate_cb(GSimpleAction *action, GVariant *param, gpointer user_data) {
    (void)param;
    GSimpleActionGroup *group = g_object_get_data(G_OBJECT(action), "cr-group");
    _cr_menu_item_perform((__bridge NSMenuItem *)user_data, _cr_menu_context_view(group));
}

/* Key equivalents: Command is the Control key here (as on other Linux programs), Option is Alt, and the Control
   key of the Mac, which has no Linux counterpart, is Super. Returns the key and modifiers of the item in GTK's terms. */
static BOOL _cr_item_accel(NSMenuItem *item, guint *outKey, GdkModifierType *outMods) {
    NSString *k = item.keyEquivalent;
    if (k.length == 0) return NO;
    NSUInteger m = item.keyEquivalentModifierMask;
    unichar ch = [k characterAtIndex:0];
    guint key = 0;
    switch (ch) {
        case '\r': case 3: key = GDK_KEY_Return; break;
        case '\033': key = GDK_KEY_Escape; break;
        case '\t': key = GDK_KEY_Tab; break;
        case 0x7f: key = GDK_KEY_BackSpace; break;
        case 0xF700: key = GDK_KEY_Up; break;
        case 0xF701: key = GDK_KEY_Down; break;
        case 0xF702: key = GDK_KEY_Left; break;
        case 0xF703: key = GDK_KEY_Right; break;
        case 0xF728: key = GDK_KEY_Delete; break;
        case 0xF729: key = GDK_KEY_Home; break;
        case 0xF72B: key = GDK_KEY_End; break;
        case 0xF72C: key = GDK_KEY_Page_Up; break;
        case 0xF72D: key = GDK_KEY_Page_Down; break;
        default:
            if (ch >= 0xF704 && ch <= 0xF70F) { key = GDK_KEY_F1 + (ch - 0xF704); break; }
            if (g_unichar_isupper(ch)) { m |= NSEventModifierFlagShift; ch = (unichar)g_unichar_tolower(ch); }
            key = gdk_unicode_to_keyval(ch);
            break;
    }
    if (!key) return NO;
    GdkModifierType mods = 0;
    if (m & NSEventModifierFlagCommand) mods |= GDK_CONTROL_MASK;
    if (m & NSEventModifierFlagOption) mods |= GDK_ALT_MASK;
    if (m & NSEventModifierFlagShift) mods |= GDK_SHIFT_MASK;
    if (m & NSEventModifierFlagControl) mods |= GDK_SUPER_MASK;
    *outKey = key;
    *outMods = mods;
    return YES;
}

static char *_cr_item_accel_name(NSMenuItem *item) {
    guint key; GdkModifierType mods;
    if (!_cr_item_accel(item, &key, &mods)) return NULL;
    return gtk_accelerator_name(key, mods);
}

@interface NSObject (CRMenuValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

static void _cr_validate_menu_item(NSMenuItem *item, NSView *contextView);

/* Whether an item is left out of the menus here: a macOS feature with no counterpart, sent up the responder chain
   and not answered by the program, or a submenu that has only such items (Services is empty). The item stays in
   its NSMenu, so the indexes programs use to insert items do not change. */
static BOOL _cr_menu_item_unavailable(NSMenuItem *item) {
    if (item.submenu) {
        if (item.submenu == NSApp.servicesMenu && item.submenu.numberOfItems == 0) return YES;
        BOOL anyItem = NO;
        for (NSMenuItem *sub in item.submenu.itemArray) {
            if (sub.isSeparatorItem || sub.isHidden) continue;
            if (!_cr_menu_item_unavailable(sub)) return NO;
            anyItem = YES;
        }
        return anyItem;
    }
    if (item.target || !item.action) return NO;
    static const char *const macOnly[] = {
        "hide:", "hideOtherApplications:", "unhideAllApplications:", "arrangeInFront:", "pasteAsPlainText:",
        "showGuessPanel:", "checkSpelling:", "toggleContinuousSpellChecking:", "toggleGrammarChecking:",
        "toggleAutomaticSpellingCorrection:", "orderFrontSubstitutionsPanel:", "toggleSmartInsertDelete:",
        "toggleAutomaticQuoteSubstitution:", "toggleAutomaticDashSubstitution:", "toggleAutomaticLinkDetection:",
        "toggleAutomaticDataDetection:", "toggleAutomaticTextReplacement:", "uppercaseWord:", "lowercaseWord:",
        "capitalizeWord:", "startSpeaking:", "stopSpeaking:",
    };
    const char *name = sel_getName(item.action);
    for (size_t i = 0; i < G_N_ELEMENTS(macOnly); i++) {
        if (strcmp(name, macOnly[i]) == 0) return [NSApp targetForAction:item.action] == nil;
    }
    return NO;
}

static NSMenuItem *_cr_find_key_item(NSMenu *menu, guint key, GdkModifierType state) {
    for (NSMenuItem *item in menu.itemArray) {
        if (_cr_menu_item_unavailable(item)) continue;
        if (item.submenu) {
            NSMenuItem *found = _cr_find_key_item(item.submenu, key, state);
            if (found) return found;
            continue;
        }
        guint k; GdkModifierType mods;
        if (!item.action || !_cr_item_accel(item, &k, &mods)) continue;
        if (gdk_keyval_to_lower(k) == gdk_keyval_to_lower(key) && mods == state) return item;
    }
    return nil;
}

/* A key press with Control, Alt or Super: performs the main menu item that has that key equivalent. Gives NO
   if there is none or it is not available, so the window handles the key itself. */
BOOL _CRPerformMenuKeyEquivalent(guint keyval, guint state) {
    NSMenu *main = NSApp.mainMenu;
    if (!main) return NO;
    GdkModifierType want = (GdkModifierType)(state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SHIFT_MASK | GDK_SUPER_MASK));
    NSMenuItem *item = _cr_find_key_item(main, keyval, want);
    if (!item) return NO;
    _cr_validate_menu_item(item, nil);
    if (!item.isEnabled) return NO;
    _cr_menu_item_perform(item, nil);
    return YES;
}

/* AppKit asks the target of an item (or whoever answers its action) whether the item is available, and lets it
   change the item (the title "Hide Sidebar"/"Show Sidebar", the check mark) before the menu is shown */
static void _cr_validate_menu_item(NSMenuItem *item, NSView *contextView) {
    if (!item.action || item.isSeparatorItem || item.submenu) return;
    id target = item.target ?: _CRTargetForAction(item.action, contextView);
    if (target && [target respondsToSelector:@selector(validateMenuItem:)]) {
        item.enabled = [target validateMenuItem:item] ? YES : NO;
    }
}

/* What was put into the GMenu for an item, to bring it up to date before a menu is shown */
typedef struct {
    void *item;      /* NSMenuItem, retained */
    GMenu *section;  /* the section that holds the entry (referenced by the group) */
    guint position;
    GSimpleAction *action;
    char *actName;
    char *fullAction;
    char *title;
    char *accel;
    BOOL checked;
} _CRMenuEntry;

static void _cr_cf_release_cb(gpointer data) {
    (void)CFBridgingRelease(data);
}

static GSimpleAction *_cr_menu_make_action(GSimpleActionGroup *group, const char *actName, NSMenuItem *item, BOOL checked) {
    /* A stateful boolean action with TRUE draws a checkmark in GtkPopoverMenu; a stateless action draws no
       indicator at all (avoiding empty checkboxes on ordinary items and unchecked toggle items, matching AppKit). */
    GSimpleAction *act = checked
        ? g_simple_action_new_stateful(actName, NULL, g_variant_new_boolean(TRUE))
        : g_simple_action_new(actName, NULL);
    g_simple_action_set_enabled(act, item.isEnabled ? TRUE : FALSE);
    g_object_set_data(G_OBJECT(act), "cr-group", group); /* the group owns the action */
    g_signal_connect(act, "activate", G_CALLBACK(_cr_menu_action_activate_cb), (__bridge void *)item);
    g_action_map_add_action(G_ACTION_MAP(group), G_ACTION(act));
    g_object_unref(act); /* the group keeps it */
    return act;
}

static void _cr_menu_notify_needs_update(NSMenu *menu) {
    if (!menu) return;
    if (menu.delegate && [menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) {
            _cr_menu_notify_needs_update(item.submenu);
        }
    }
}

/* The label to give GMenuModel for a title. A GTK 3 menu built from a model reads "_" in a label as a mnemonic (it is
   dropped and the next letter underlined); AppKit has none, so the title "my_playlist" has to reach the screen as it
   is: "_" becomes "__". GTK 4 has no mnemonics there, so nothing changes. The one place which does this: every label which goes into a GMenu comes through here. Free the result with g_free. */
static char *_cr_menu_model_label(const char *title) {
#if CR_GTK == 3
    GString *s = g_string_new(NULL);
    for (const char *p = title ?: ""; *p; p++) {
        if (*p == '_') g_string_append_c(s, '_');
        g_string_append_c(s, *p);
    }
    return g_string_free(s, FALSE);
#else
    return g_strdup(title ?: "");
#endif
}

static void _cr_menu_put_item(GMenu *section, gint position, const char *title, const char *fullAction, const char *accel) {
    char *label = _cr_menu_model_label(title);
    GMenuItem *mi = g_menu_item_new(label, fullAction);
    g_free(label);
    if (accel) g_menu_item_set_attribute(mi, "accel", "s", accel);
    if (position < 0) g_menu_append_item(section, mi);
    else g_menu_insert_item(section, position, mi);
    g_object_unref(mi);
}

static void _cr_menu_entries_free(gpointer data) {
    GArray *entries = data;
    for (guint i = 0; i < entries->len; i++) {
        _CRMenuEntry *e = &g_array_index(entries, _CRMenuEntry, i);
        (void)CFBridgingRelease(e->item);
        g_object_unref(e->section);
        g_free(e->actName);
        g_free(e->fullAction);
        g_free(e->title);
        g_free(e->accel);
    }
    g_array_free(entries, TRUE);
}

static GArray *_cr_menu_entries(GSimpleActionGroup *group) {
    GArray *entries = g_object_get_data(G_OBJECT(group), "cr-entries");
    if (!entries) {
        entries = g_array_new(FALSE, TRUE, sizeof(_CRMenuEntry));
        g_object_set_data_full(G_OBJECT(group), "cr-entries", entries, _cr_menu_entries_free);
    }
    return entries;
}

/* Validates every item again: delegate updates, enabled state, checkmarks and titles follow what the targets say now */
static void _cr_menu_refresh_group(GSimpleActionGroup *group) {
    g_object_ref(group);
    _crMenuRefreshDepth++;
    void *rootPtr = g_object_get_data(G_OBJECT(group), "cr-root-menu");
    if (rootPtr) {
        _cr_menu_notify_needs_update((__bridge NSMenu *)rootPtr);
    }
    GArray *entries = g_object_get_data(G_OBJECT(group), "cr-entries");
    if (entries) {
        for (guint i = 0; i < entries->len; i++) {
            _CRMenuEntry *e = &g_array_index(entries, _CRMenuEntry, i);
            NSMenuItem *item = (__bridge NSMenuItem *)e->item;
            _cr_validate_menu_item(item, _cr_menu_context_view(group));
            BOOL checked = (item.state != NSControlStateValueOff);
            if (checked != e->checked) {
                e->action = _cr_menu_make_action(group, e->actName, item, checked);
                e->checked = checked;
            } else {
                g_simple_action_set_enabled(e->action, item.isEnabled ? TRUE : FALSE);
            }
            const char *title = [item.title UTF8String];
            if (title && g_strcmp0(title, e->title) != 0) {
                g_menu_remove(e->section, e->position);
                _cr_menu_put_item(e->section, (gint)e->position, title, e->fullAction, e->accel);
                g_free(e->title);
                e->title = g_strdup(title);
            }
        }
    }
    _crMenuRefreshDepth--;
    g_object_unref(group);
}

/* GtkPopoverMenu keeps every submenu of a popover as a page of one GtkStack, named by the submenu's label, and
   "main" is the top page. Two submenus with the same label ("Replace with…" of an item and of its parent) would open
   the same page, so a repeated label gets zero width spaces until it is different. */
static NSString *_cr_unique_submenu_title(NSString *title, NSMutableSet<NSString *> *used) {
#if CR_GTK == 3
    /* a GtkMenu has a GtkMenu of its own for every submenu, the titles may repeat */
    (void)used;
    return title ?: @"";
#else
    NSString *unique = title ?: @"";
    while ([used containsObject:unique] || [unique isEqualToString:@"main"]) {
        unique = [unique stringByAppendingString:@"​"];
    }
    [used addObject:unique];
    return unique;
#endif
}

/* The label of an item that opens a submenu. AppKit shows the submenu's title when the item has none (the usual
   `[[NSMenuItem alloc] init]` plus `item.submenu = [[NSMenu alloc] initWithTitle:@"Edit"]`), and the first item of
   the main menu is the application menu, which a Mac program shows under the application's name.
   Both backends need it: the GtkMenuBar of GTK3 and the GtkPopoverMenuBar of GTK4 draw the top-level items from the
   label of the submenu entries of the model, and an empty label is an empty title in the bar. */
static NSString *_cr_submenu_item_title(NSMenu *menu, NSMenuItem *item, NSUInteger index) {
    NSString *title = item.title;
    if (title.length == 0 && item.submenu.title.length > 0) title = item.submenu.title;
    if (title.length == 0 && index == 0 && menu == NSApp.mainMenu && g_get_prgname()) title = @(g_get_prgname());
    return title ?: @"";
}

static GMenu *_cr_build_gmenu(NSMenu *menu, GSimpleActionGroup *group, int *counter,
                              NSMutableSet<NSString *> *submenuTitles) {
    if (menu.delegate && [menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
    GMenu *gmenu = g_menu_new();
    GMenu *section = g_menu_new();
    NSArray<NSMenuItem *> *items = menu.itemArray;
    for (NSUInteger i = 0; i < items.count; i++) {
        NSMenuItem *item = items[i];
        if (item.isHidden || _cr_menu_item_unavailable(item)) continue;
        if (item.isSeparatorItem) {
            if (g_menu_model_get_n_items(G_MENU_MODEL(section)) > 0) {
                g_menu_append_section(gmenu, NULL, G_MENU_MODEL(section));
                g_object_unref(section);
                section = g_menu_new();
            }
            continue;
        }
        if (item.submenu) {
            /* reserved before the submenu's own items, so the outer of two equal labels stays as it is */
            NSString *title = _cr_unique_submenu_title(_cr_submenu_item_title(menu, item, i), submenuTitles);
            GMenu *sub = _cr_build_gmenu(item.submenu, group, counter, submenuTitles);
            char *label = _cr_menu_model_label([title UTF8String]);
            g_menu_append_submenu(section, label, G_MENU_MODEL(sub));
            g_free(label);
            g_object_unref(sub);
        } else {
            char actName[32], fullAct[48];
            int idx = (*counter)++;
            snprintf(actName, sizeof(actName), "item%d", idx);
            snprintf(fullAct, sizeof(fullAct), "cr.%s", actName);
            _cr_validate_menu_item(item, _cr_menu_context_view(group));
            BOOL checked = (item.state != NSControlStateValueOff);
            GSimpleAction *act = _cr_menu_make_action(group, actName, item, checked);
            char *accel = _cr_item_accel_name(item);
            _cr_menu_put_item(section, -1, [item.title UTF8String], fullAct, accel);
            _CRMenuEntry entry = { (void *)CFBridgingRetain(item), g_object_ref(section),
                                   (guint)g_menu_model_get_n_items(G_MENU_MODEL(section)) - 1, act,
                                   g_strdup(actName), g_strdup(fullAct), g_strdup([item.title UTF8String]),
                                   accel, checked };
            g_array_append_val(_cr_menu_entries(group), entry);
        }
    }
    if (g_menu_model_get_n_items(G_MENU_MODEL(section)) > 0) {
        g_menu_append_section(gmenu, NULL, G_MENU_MODEL(section));
    }
    g_object_unref(section);
    return gmenu;
}

@implementation NSMenu {
    NSMutableArray<NSMenuItem *> *_items;
}

- (instancetype)init {
    return [self initWithTitle:@""];
}

- (instancetype)initWithTitle:(NSString *)title {
    self = [super init];
    if (self) {
        _title = title ? [title copy] : @"";
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSMenuItem *> *)itemArray {
    return [_items copy];
}

- (NSInteger)numberOfItems {
    return (NSInteger)_items.count;
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

/* An item knows the menu that contains it (NSMenuItem.menu); app code relies on that, for example
   to tell a standalone item from one that is already in a menu. */
- (void)addItem:(NSMenuItem *)newItem {
    if (!newItem) return;
    [_items addObject:newItem];
    newItem.menu = self;
}

- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:string action:selector keyEquivalent:charCode];
    [self addItem:item];
    return item;
}

- (NSMenuItem *)insertItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode atIndex:(NSInteger)index {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:string action:selector keyEquivalent:charCode];
    [self insertItem:item atIndex:index];
    return item;
}

- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index {
    if (newItem && index >= 0 && (NSUInteger)index <= _items.count) {
        [_items insertObject:newItem atIndex:(NSUInteger)index];
        newItem.menu = self;
    }
}

- (void)removeItem:(NSMenuItem *)item {
    if (!item) return;
    [_items removeObject:item];
    if (item.menu == self) item.menu = nil;
}

- (void)removeItemAtIndex:(NSInteger)index {
    if (index >= 0 && (NSUInteger)index < _items.count) {
        NSMenuItem *item = _items[(NSUInteger)index];
        [_items removeObjectAtIndex:(NSUInteger)index];
        if (item.menu == self) item.menu = nil;
    }
}

- (void)removeAllItems {
    for (NSMenuItem *item in _items) {
        if (item.menu == self) item.menu = nil;
    }
    [_items removeAllObjects];
}

- (NSMenuItem *)itemWithTag:(NSInteger)tag {
    for (NSMenuItem *item in _items) {
        if (item.tag == tag) return item;
    }
    return nil;
}

- (NSMenuItem *)itemWithTitle:(NSString *)title {
    for (NSMenuItem *item in _items) {
        if (title && [item.title isEqualToString:title]) return item;
    }
    return nil;
}

- (NSInteger)indexOfItem:(NSMenuItem *)item {
    if (!item) return -1;
    NSUInteger idx = [_items indexOfObject:item];
    return idx == (NSUInteger)NSNotFound ? -1 : (NSInteger)idx;
}

/* Where a context menu opens (window coordinates), as AppKit has it: at the event it is given, else at the event
   which is being handled if that is a mouse event of this window, else at the pointer if it is over the window.
   NO: no position (the menu opens under the view). */
static BOOL _cr_context_menu_location(NSEvent *event, NSView *view, NSPoint *at) {
    if (!event) {
        NSEvent *current = _CRCurrentEvent();
        BOOL mouse = current && current.type != NSEventTypeKeyDown && current.type != NSEventTypeKeyUp;
        if (mouse && (!current.window || current.window == view.window)) event = current;
    }
    if (event) {
        *at = event.locationInWindow;
        return YES;
    }
    return [view.window _getPointerLocation:at];
}

#if CR_GTK == 3
/* GTK 3 context menu: a GtkMenu built from the same GMenuModel as the GTK 4 popover (so validation, check marks,
   accelerator labels, separators, submenus and the "cr" actions are the same code), shown at the event or under the
   view, and run in a nested loop until it is dismissed. A GtkMenu holds a grab, not the keyboard focus, so the first
   responder and the GTK focus do not move, and it has no arrow (a GtkPopover cannot lose it).
   Order inside GTK 3.24 (gtk_menu_shell_activate_item): "deactivate" and "selection-done" come first, the item's
   "activate" (here the GAction, which sends the NSMenuItem's action) follows in the same call. The loop is therefore
   left from an idle source queued by "deactivate", which runs after the action, so the call returns after the action
   has been sent, as in AppKit. */
typedef struct {
    GMainLoop *loop;
    guint idle;
    gboolean done;
} _CRContextMenuState;

static gboolean _cr_context_menu_quit_idle(gpointer user_data) {
    _CRContextMenuState *st = user_data;
    st->idle = 0;
    if (st->loop && g_main_loop_is_running(st->loop)) g_main_loop_quit(st->loop);
    return G_SOURCE_REMOVE;
}

static void _cr_context_menu_done_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    _CRContextMenuState *st = user_data;
    st->done = TRUE;
    if (!st->idle) st->idle = g_idle_add_full(G_PRIORITY_LOW, _cr_context_menu_quit_idle, st, NULL);
}

/* The rectangle of a point of the widget in the coordinates of the GdkWindow the widget draws into (a widget without
   a window of its own has its allocation relative to the window of its parent) */
static GdkRectangle _cr_widget_rect_in_window(GtkWidget *widget, int x, int y, int w, int h) {
    GtkAllocation a;
    gtk_widget_get_allocation(widget, &a);
    if (gtk_widget_get_has_window(widget)) a.x = a.y = 0;
    GdkRectangle r = { a.x + x, a.y + y, w, h };
    return r;
}

static void _cr_gtk3_popup_context_menu(NSMenu *menu, NSEvent *event, NSView *view) {
    GtkWidget *parent = [view _gtkWidget];
    GdkWindow *window = parent ? gtk_widget_get_window(parent) : NULL;
    if (!window || !gtk_widget_get_mapped(parent)) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-context-view", (void *)CFBridgingRetain(view), _cr_cf_release_cb);
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter, [NSMutableSet setWithCapacity:8]);
    if (g_menu_model_get_n_items(G_MENU_MODEL(gmenu)) == 0) {
        g_object_unref(gmenu);
        g_object_unref(group);
        return;
    }

    GtkWidget *gtkMenu = gtk_menu_new_from_model(G_MENU_MODEL(gmenu));
    g_object_ref_sink(gtkMenu);
    gtk_widget_insert_action_group(gtkMenu, "cr", G_ACTION_GROUP(group));
    gtk_menu_attach_to_widget(GTK_MENU(gtkMenu), parent, NULL);

    /* the event which opens the menu decides the device and the time; outside an event handler (a timer, a
       programmatic call) GTK would warn about a missing trigger event, so a press of the pointer is made up */
    GdkEvent *trigger = gtk_get_current_event();
    if (!trigger) {
        GdkDisplay *display = gtk_widget_get_display(parent);
        trigger = gdk_event_new(GDK_BUTTON_PRESS);
        trigger->button.window = g_object_ref(window);
        trigger->button.send_event = TRUE;
        trigger->button.time = GDK_CURRENT_TIME;
        trigger->button.button = GDK_BUTTON_SECONDARY;
        gdk_event_set_device(trigger, gdk_seat_get_pointer(gdk_display_get_default_seat(display)));
    }

    _CRContextMenuState st = { g_main_loop_new(NULL, FALSE), 0, FALSE };
    g_signal_connect(gtkMenu, "deactivate", G_CALLBACK(_cr_context_menu_done_cb), &st);
    g_signal_connect(gtkMenu, "destroy", G_CALLBACK(_cr_context_menu_done_cb), &st);

    NSPoint where;
    if (_cr_context_menu_location(event, view, &where)) {
        /* at the event: the top left corner of the menu is at the point, as for a menu of GTK */
        NSPoint at = [view _gtkPointFromViewPoint:[view convertPoint:where fromView:nil]];
        GdkRectangle rect = _cr_widget_rect_in_window(parent, (int)at.x, (int)at.y, 1, 1);
        gtk_menu_popup_at_rect(GTK_MENU(gtkMenu), window, &rect, GDK_GRAVITY_NORTH_WEST, GDK_GRAVITY_NORTH_WEST, trigger);
    } else {
        /* no position: under the view, left edges together (GTK 4: the popover of the whole view) */
        gtk_menu_popup_at_widget(GTK_MENU(gtkMenu), parent, GDK_GRAVITY_SOUTH_WEST, GDK_GRAVITY_NORTH_WEST, trigger);
    }
    gdk_event_free(trigger);

    if (!st.done) _CRNestedLoopRun(st.loop);

    g_signal_handlers_disconnect_by_data(gtkMenu, &st);
    if (st.idle) g_source_remove(st.idle);
    g_main_loop_unref(st.loop);
    gtk_menu_popdown(GTK_MENU(gtkMenu)); /* ended by termination: the menu is still up and holds the grab */
    gtk_widget_destroy(gtkMenu);         /* detaches it too */
    g_object_unref(gtkMenu);
    g_object_unref(gmenu);
    g_object_unref(group);
}
#endif /* CR_GTK == 3 */

#if CR_GTK == 4
typedef struct {
    GMainLoop *loop;
    BOOL closed;
} _CRContextMenuState;

static void _cr_context_menu_closed_cb(GtkPopover *popover, gpointer user_data) {
    (void)popover;
    _CRContextMenuState *st = (_CRContextMenuState *)user_data;
    st->closed = YES;
    if (st->loop && g_main_loop_is_running(st->loop)) {
        g_main_loop_quit(st->loop);
    }
}

static gboolean _cr_popover_cleanup_idle(gpointer user_data) {
    GtkWidget *popover = GTK_WIDGET(user_data);
    if (gtk_widget_get_parent(popover) != NULL) {
        gtk_widget_unparent(popover);
    }
    g_object_unref(popover);
    return G_SOURCE_REMOVE;
}
#endif /* CR_GTK == 4 */

+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view {
    if (!menu || !view) return;
#if CR_GTK == 3
    _cr_gtk3_popup_context_menu(menu, event, view);
#else
    GtkWidget *parent = [view _gtkWidget];
    if (!parent) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-context-view", (void *)CFBridgingRetain(view), _cr_cf_release_cb);
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter, [NSMutableSet setWithCapacity:8]);

    GtkWidget *popover = gtk_popover_menu_new_from_model(G_MENU_MODEL(gmenu));
    gtk_popover_set_has_arrow(GTK_POPOVER(popover), FALSE);
    gtk_widget_set_halign(popover, GTK_ALIGN_START);
    gtk_widget_insert_action_group(popover, "cr", G_ACTION_GROUP(group));
    gtk_widget_set_parent(popover, parent);

    NSPoint where;
    if (_cr_context_menu_location(event, view, &where)) {
        /* the popover is a child of the view's widget: give it the point in that widget's space */
        NSPoint at = [view _gtkPointFromViewPoint:[view convertPoint:where fromView:nil]];
        GdkRectangle rect = { (int)at.x, (int)at.y, 1, 1 };
        gtk_popover_set_pointing_to(GTK_POPOVER(popover), &rect);
    }

    /* Run modally until the menu closes, matching AppKit (callers may show a temporary highlight
       around popUpContextMenu: and tear it down once this call returns). */
    g_object_ref(popover);
    _CRContextMenuState st = { g_main_loop_new(NULL, FALSE), NO };
    gulong closedId = g_signal_connect(popover, "closed", G_CALLBACK(_cr_context_menu_closed_cb), &st);
    gulong destroyId = g_signal_connect(popover, "destroy", G_CALLBACK(_cr_context_menu_closed_cb), &st);

    gtk_popover_popup(GTK_POPOVER(popover));
    if (!st.closed) _CRNestedLoopRun(st.loop);

    if (g_signal_handler_is_connected(popover, closedId)) {
        g_signal_handler_disconnect(popover, closedId);
    }
    if (g_signal_handler_is_connected(popover, destroyId)) {
        g_signal_handler_disconnect(popover, destroyId);
    }
    g_main_loop_unref(st.loop);

    g_idle_add(_cr_popover_cleanup_idle, popover);
    g_object_unref(gmenu);
    g_object_unref(group);
#endif /* CR_GTK == 4 */
}

@end

#if CR_GTK == 3
/* The press reaches the menu bar's own event window before the bar opens a menu (the handler runs before the class
   handler of the signal); the bar is not a toplevel, so a capture gesture would never see it */
static gboolean _cr_menubar_pressed_cb(GtkWidget *bar, GdkEvent *event, gpointer user_data) {
    (void)bar; (void)event;
    g_object_set_data(G_OBJECT(user_data), "cr-last-refresh-time", GUINT_TO_POINTER(gtk_get_current_event_time()));
    _cr_menu_refresh_group(user_data);
    return GDK_EVENT_PROPAGATE;
}

/* A menu of the bar is also opened without a press: F10 and Alt+mnemonic select the first item or the one of the
   mnemonic, and moving along the bar with the arrow keys or the pointer selects the next. The item emits "select"
   before its menu is shown, so the validation is done there. The press that selects an item (the "select" follows
   the press, with the same event time) has validated already, so it is not done twice. */
static void _cr_menubar_item_selected_cb(GtkMenuItem *item, gpointer user_data) {
    (void)item;
    guint32 now = gtk_get_current_event_time();
    guint32 last = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(user_data), "cr-last-refresh-time"));
    if (now != 0 && now == last) return;
    g_object_set_data(G_OBJECT(user_data), "cr-last-refresh-time", GUINT_TO_POINTER(now));
    _cr_menu_refresh_group(user_data);
}

static void _cr_menubar_connect_item_cb(GtkWidget *widget, gpointer user_data) {
    if (GTK_IS_MENU_ITEM(widget)) {
        g_signal_connect(widget, "select", G_CALLBACK(_cr_menubar_item_selected_cb), user_data);
    }
}
#else
static void _cr_menubar_pressed_cb(GtkGestureClick *gesture, gint n_press, gdouble x, gdouble y, gpointer user_data) {
    (void)gesture; (void)n_press; (void)x; (void)y;
    _cr_menu_refresh_group(user_data);
}
#endif

GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget) {
    if (!menu || !actionTargetWidget) return NULL;
    GSimpleActionGroup *group = g_simple_action_group_new();
    g_object_set_data_full(G_OBJECT(group), "cr-root-menu", (void *)CFBridgingRetain(menu), _cr_cf_release_cb);
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter, [NSMutableSet setWithCapacity:8]);
    gtk_widget_insert_action_group(actionTargetWidget, "cr", G_ACTION_GROUP(group));
#if CR_GTK == 3
    GtkWidget *bar = gtk_menu_bar_new_from_model(G_MENU_MODEL(gmenu));
#else
    GtkWidget *bar = gtk_popover_menu_bar_new_from_model(G_MENU_MODEL(gmenu));
#endif
    g_object_unref(gmenu);
    /* the items are validated again when the bar is pressed, before a menu opens (the other menus then open on
       hover with what was validated at that press) */
    g_object_set_data_full(G_OBJECT(bar), "cr-group", group, g_object_unref);
#if CR_GTK == 3
    gtk_widget_add_events(bar, GDK_BUTTON_PRESS_MASK);
    g_signal_connect(bar, "button-press-event", G_CALLBACK(_cr_menubar_pressed_cb), group);
    gtk_container_forall(GTK_CONTAINER(bar), _cr_menubar_connect_item_cb, group);
#else
    GtkGesture *press = gtk_gesture_click_new();
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(press), GTK_PHASE_CAPTURE);
    g_signal_connect(press, "pressed", G_CALLBACK(_cr_menubar_pressed_cb), group);
    gtk_widget_add_controller(bar, GTK_EVENT_CONTROLLER(press));
#endif
    gtk_widget_set_hexpand(bar, TRUE);
    return bar;
}

/* --- NSViewController & NSWindowController --- */

@implementation NSViewController {
    NSView *_view;
    BOOL _viewLoaded;
    NSMutableArray<NSViewController *> *_children;
    __weak NSViewController *_parent;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _children = [NSMutableArray array];
    }
    return self;
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    (void)nibNameOrNil; (void)nibBundleOrNil;
    return [self init];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    (void)coder;
    return [self init];
}

- (NSResponder *)nextResponder {
    NSResponder *explicit = [super nextResponder];
    if (explicit) return explicit;
    return _view ? (_view.superview ?: _view.window) : nil;
}

- (BOOL)isViewLoaded { return _viewLoaded; }
- (void)viewDidLayout {}
- (void)viewDidAppear {}
- (void)viewDidDisappear {}

- (void)loadView {
    _view = [[NSView alloc] initWithFrame:NSZeroRect];
}

- (void)viewDidLoad {
}

- (NSView *)view {
    if (!_view) {
        [self loadView];
        [_view _setOwningController:self];
        /* A loadView that assigns self.view has already triggered viewDidLoad via setView: */
        if (!_viewLoaded) {
            _viewLoaded = YES;
            [self viewDidLoad];
        }
    }
    return _view;
}

- (void)setView:(NSView *)view {
    _view = view;
    [view _setOwningController:self];
    if (view && !_viewLoaded) {
        _viewLoaded = YES;
        [self viewDidLoad];
    }
}

- (NSArray<NSViewController *> *)childViewControllers {
    return [_children copy];
}

- (NSViewController *)parentViewController {
    return _parent;
}

- (void)addChildViewController:(NSViewController *)childViewController {
    if (!childViewController) return;
    childViewController->_parent = self;
    [_children addObject:childViewController];
}

- (void)removeFromParentViewController {
    NSViewController *p = _parent;
    if (p) {
        [p->_children removeObject:self];
        _parent = nil;
    }
}

@end

@implementation NSWindowController {
    BOOL _loadingWindow;
}
@synthesize window = _window;

- (NSWindow *)window {
    // Like AppKit, load the window lazily on first access
    if (_window == nil && !_loadingWindow) {
        _loadingWindow = YES;
        [self loadWindow];
        _loadingWindow = NO;
        if (_window != nil) {
            [self windowDidLoad];
        }
    }
    return _window;
}

- (void)loadWindow {
}

/* The window knows its controller, which is in the responder chain after the window (actions such as cancel:) */
- (void)setWindow:(NSWindow *)window {
    if (_window.windowController == self) _window.windowController = nil;
    _window = window;
    window.windowController = self;
}

- (instancetype)initWithWindow:(NSWindow *)window {
    self = [super init];
    if (self) {
        _window = window;
        window.windowController = self;
    }
    return self;
}

- (instancetype)initWithWindowNibName:(NSString *)windowNibName {
    (void)windowNibName;
    return [self initWithWindow:nil];
}

- (void)windowDidLoad {
}

- (void)setContentViewController:(NSViewController *)contentViewController {
    _contentViewController = contentViewController;
    if (_window && contentViewController) {
        _window.contentView = contentViewController.view;
    }
}

- (void)showWindow:(id)sender {
    /* Through the accessor, so a window built by loadWindow is loaded on first use */
    [[self window] makeKeyAndOrderFront:sender];
}

- (void)close {
    [_window close];
}

- (BOOL)isWindowLoaded { return _window != nil; }
- (void)dismissController:(id)sender { (void)sender; [self close]; }

@end

/* --- NSClipView, NSScrollView (GtkScrolledWindow), NSSplitView (GtkPaned), NSToolbar --- */

@implementation NSClipView
- (NSRect)documentVisibleRect { return self.bounds; }
- (void)scrollToPoint:(NSPoint)newOrigin { (void)newOrigin; }
@end

@implementation NSScrollView {
    NSView *_documentView;
    NSClipView *_clipView;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *sw = _cr_gtk_scrolled_new();
    gtk_widget_set_hexpand(sw, TRUE);
    gtk_widget_set_vexpand(sw, TRUE);
    return sw;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _clipView = [[NSClipView alloc] initWithFrame:frameRect];
        [_clipView _setSuperview:self];
        _hasVerticalScroller = YES;
        _hasHorizontalScroller = NO;
        [self _syncPolicies];
    }
    return self;
}

- (NSClipView *)contentView { return _clipView; }
- (void)setContentView:(NSClipView *)contentView {
    _clipView = contentView;
    [_clipView _setSuperview:self];
    if (_clipView && _clipView.documentView) {
        self.documentView = _clipView.documentView;
    }
}
- (NSView *)documentView { return _documentView; }

- (void)setDocumentView:(NSView *)documentView {
    _documentView = documentView;
    _clipView.documentView = documentView;
    if (documentView) {
        [documentView _setSuperview:self];
    }
    if (_gtkWidget) {
        _cr_gtk_set_child(_gtkWidget, documentView ? [documentView _gtkWidget] : NULL);
    }
}

- (NSRect)documentVisibleRect {
    return self.bounds;
}

- (NSSize)contentSize {
    return self.bounds.size;
}

- (void)reflectScrolledClipView:(NSClipView *)cView {
    (void)cView;
}

- (void)_syncPolicies {
    if (!_gtkWidget) return;
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(_gtkWidget),
                                   _hasHorizontalScroller ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER,
                                   _hasVerticalScroller ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER);
}

- (void)setHasVerticalScroller:(BOOL)flag { _hasVerticalScroller = flag; [self _syncPolicies]; }
- (void)setHasHorizontalScroller:(BOOL)flag { _hasHorizontalScroller = flag; [self _syncPolicies]; }
- (void)setBorderType:(NSUInteger)borderType {
    _borderType = borderType;
    if (_gtkWidget) {
        _cr_gtk_scrolled_set_frame(_gtkWidget, borderType != 0 ? TRUE : FALSE);
    }
}

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit == self && _documentView) {
        NSPoint local = [self convertPoint:point fromView:self.superview];
        NSView *docHit = [_documentView hitTest:local];
        if (docHit) return docHit;
    }
    return hit;
}

@end

/* --- NSSplitView: N panes along one axis, with draggable dividers, laid out by ApeKitten itself --- */

@interface _CRSplitPane : NSObject {
@public
    __weak NSView *view;
    CGFloat size;            /* along the split axis; negative until decided */
    float holdingPriority;   /* the lowest priority gives up or takes space first */
    CGFloat minSize;         /* 0: none */
    CGFloat maxSize;         /* 0: none */
    BOOL collapsed;
    void (^collapseHandler)(void); /* set when dragging the pane's divider far enough collapses it */
    void (^expandHandler)(void);   /* the reverse, while the same drag goes on */
}
@end

@implementation _CRSplitPane
@end

@implementation NSSplitView {
    BOOL _vertical;
    NSMutableArray<_CRSplitPane *> *_panes;
    NSMutableArray<NSNumber *> *_dividerStarts; /* start of each visible divider along the axis, from the last layout */
    NSInteger _dragDivider;                     /* -1 when no divider is being dragged */
    CGFloat _dragGrabOffset;
    _CRSplitPane *_dragCollapsedPane;           /* the pane that this drag collapsed: dragging back expands it */
    CGFloat _dragCollapsedStart;
    BOOL _restoredAutosave;
    NSInteger _pendingDividerIndex;             /* reported to the delegate with the next resize notification */
    NSArray<NSNumber *> *_lastSizes;            /* pane sizes at the last notification */
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _vertical = NO; /* AppKit's default: the divider is a horizontal line, panes are stacked */
        _panes = [NSMutableArray array];
        _dividerStarts = [NSMutableArray array];
        _dragDivider = -1;
        _pendingDividerIndex = -1;
        _arrangesAllSubviews = YES;
        _dividerStyle = NSSplitViewDividerStyleThick;
        if (_gtkWidget) {
            gtk_widget_set_hexpand(_gtkWidget, TRUE);
            gtk_widget_set_vexpand(_gtkWidget, TRUE);
        }
    }
    return self;
}

- (BOOL)isVertical { return _vertical; }
- (void)setVertical:(BOOL)vertical {
    _vertical = vertical;
    [self _relayout];
}

- (CGFloat)dividerThickness {
    switch (_dividerStyle) {
        case NSSplitViewDividerStyleThin: return 1.0;
        case NSSplitViewDividerStylePaneSplitter: return 10.0;
        default: return 9.0;
    }
}

- (void)setDividerStyle:(NSInteger)dividerStyle {
    _dividerStyle = dividerStyle;
    [self _relayout];
}

- (void)setAutosaveName:(NSString *)autosaveName {
    _autosaveName = [autosaveName copy];
    _restoredAutosave = NO;
    [self _relayout];
}

#pragma mark Panes

- (_CRSplitPane *)_paneForView:(NSView *)view {
    for (_CRSplitPane *p in _panes) {
        if (p->view == view) return p;
    }
    return nil;
}

- (void)_addPaneForView:(NSView *)view atIndex:(NSUInteger)index {
    if (!view || [self _paneForView:view]) return;
    _CRSplitPane *p = [[_CRSplitPane alloc] init];
    p->view = view;
    p->holdingPriority = 250.0f;
    /* A pane that has a frame size starts with it; the rest share what is left */
    NSRect f = view.frame;
    CGFloat along = _vertical ? f.size.width : f.size.height;
    p->size = along > 1.0 ? along : -1.0;
    if (index > _panes.count) index = _panes.count;
    [_panes insertObject:p atIndex:index];
    [self _relayout];
}

- (NSArray<NSView *> *)arrangedSubviews {
    NSMutableArray<NSView *> *arr = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (p->view) [arr addObject:p->view];
    }
    return arr;
}

- (void)addSubview:(NSView *)view {
    [super addSubview:view];
    if (_arrangesAllSubviews) {
        [self _addPaneForView:view atIndex:_panes.count];
    }
}

- (void)addArrangedSubview:(NSView *)view {
    [self insertArrangedSubview:view atIndex:(NSInteger)_panes.count];
}

- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index {
    if (!view) return;
    if (view.superview != self) {
        [super addSubview:view]; /* a subview, but arranged only below */
    }
    [self _addPaneForView:view atIndex:index < 0 ? 0 : (NSUInteger)index];
}

- (void)removeArrangedSubview:(NSView *)view {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) {
        [_panes removeObject:p];
        [self _relayout];
    }
}

- (void)adjustSubviews {
    [self _relayout];
}

- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)subviewIndex {
    if (subviewIndex >= 0 && (NSUInteger)subviewIndex < _panes.count) {
        _panes[(NSUInteger)subviewIndex]->holdingPriority = priority;
    }
}

- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)subviewIndex {
    if (subviewIndex < 0 || (NSUInteger)subviewIndex >= _panes.count) return NSLayoutPriorityDefaultLow;
    return _panes[(NSUInteger)subviewIndex]->holdingPriority;
}

- (BOOL)isSubviewCollapsed:(NSView *)subview {
    _CRSplitPane *p = [self _paneForView:subview];
    return p ? p->collapsed : NO;
}

- (void)_configureSubview:(NSView *)view
          holdingPriority:(float)holding
             minThickness:(CGFloat)minThickness
             maxThickness:(CGFloat)maxThickness
                collapsed:(BOOL)collapsed {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p) return;
    p->holdingPriority = holding;
    p->minSize = minThickness > 0.0 ? minThickness : 0.0;
    p->maxSize = maxThickness > 0.0 ? maxThickness : 0.0;
    p->collapsed = collapsed;
    [self _relayout];
}

- (void)_setSubview:(NSView *)view collapseHandler:(void (^)(void))handler {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) p->collapseHandler = [handler copy];
}

- (void)_setSubview:(NSView *)view expandHandler:(void (^)(void))handler {
    _CRSplitPane *p = [self _paneForView:view];
    if (p) p->expandHandler = [handler copy];
}

- (void)_setSubview:(NSView *)view collapsed:(BOOL)collapsed {
    _CRSplitPane *p = [self _paneForView:view];
    if (!p || p->collapsed == collapsed) return;
    p->collapsed = collapsed;
    [self _relayout];
    [self _saveAutosave];
}

#pragma mark Autosave

- (NSString *)_autosaveKey {
    return _autosaveName.length > 0 ? [@"NSSplitView Subview Frames " stringByAppendingString:_autosaveName] : nil;
}

- (void)_restoreAutosave {
    _restoredAutosave = YES;
    NSString *key = [self _autosaveKey];
    if (!key) return;
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    if (saved.count != _panes.count) return;
    for (NSUInteger i = 0; i < _panes.count; i++) {
        double s = [saved[i] doubleValue];
        if (s >= 0.0) _panes[i]->size = (CGFloat)s;
    }
}

- (void)_saveAutosave {
    NSString *key = [self _autosaveKey];
    if (!key) return;
    NSMutableArray *sizes = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        [sizes addObject:@(p->size < 0.0 ? 0.0 : (double)p->size)];
    }
    [[NSUserDefaults standardUserDefaults] setObject:sizes forKey:key];
}

#pragma mark Layout

- (void)_relayout {
    if (!_gtkWidget) return;
    gtk_widget_queue_allocate(_gtkWidget);
    gtk_widget_queue_draw(_gtkWidget);
}

/* Applies the layout right away if the view has been allocated, so frames are current on return */
- (void)_relayoutNow {
    if (!_gtkWidget) return;
    int W = _cr_gtk_width(_gtkWidget);
    int H = _cr_gtk_height(_gtkWidget);
    if (W > 1 && H > 1) {
        [self _layoutSubviewsWidth:W height:H];
    }
    [self _relayout];
}

- (CGFloat)_effectiveMinOfPane:(_CRSplitPane *)p {
    CGFloat m = p->minSize;
    GtkWidget *w = p->view ? [p->view _gtkWidget] : NULL;
    if (w) {
        int mn = 0;
        _cr_gtk_measure(w, _vertical ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL, -1, &mn, NULL);
        if ((CGFloat)mn > m) m = (CGFloat)mn;
    }
    return m;
}

/* Hands out delta (positive: grow, negative: shrink) to the panes, lowest holding priority first;
   panes with the same priority share it in proportion to their size. */
- (void)_distribute:(CGFloat)delta {
    NSMutableArray<_CRSplitPane *> *cands = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) {
            NSUInteger at = cands.count;
            while (at > 0 && cands[at - 1]->holdingPriority > p->holdingPriority) at--;
            [cands insertObject:p atIndex:at]; /* insertion sort: stable, ascending priority */
        }
    }
    NSUInteger i = 0;
    while (i < cands.count && fabs((double)delta) > 0.5) {
        float prio = cands[i]->holdingPriority;
        NSUInteger j = i;
        CGFloat groupSum = 0.0;
        while (j < cands.count && cands[j]->holdingPriority == prio) {
            groupSum += cands[j]->size;
            j++;
        }
        CGFloat used = 0.0;
        for (NSUInteger k = i; k < j; k++) {
            _CRSplitPane *p = cands[k];
            CGFloat share = groupSum > 0.0 ? p->size / groupSum : 1.0 / (CGFloat)(j - i);
            CGFloat want = p->size + delta * share;
            CGFloat lo = [self _effectiveMinOfPane:p];
            CGFloat hi = p->maxSize > 0.0 ? p->maxSize : 1e9;
            if (hi < lo) hi = lo;
            if (want < lo) want = lo;
            if (want > hi) want = hi;
            used += want - p->size;
            p->size = want;
        }
        delta -= used;
        i = j;
    }
}

- (void)_notifyDidResizeWithDividerIndex:(NSInteger)index {
    id del = _delegate;
    if (![del respondsToSelector:@selector(splitViewDidResizeSubviews:)]) return;
    NSDictionary *info = index >= 0 ? @{ @"NSSplitViewDividerIndex": @(index) } : nil;
    NSNotification *n = [NSNotification notificationWithName:@"NSSplitViewDidResizeSubviewsNotification"
                                                      object:self
                                                    userInfo:info];
    [del splitViewDidResizeSubviews:n];
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    for (NSInteger i = (NSInteger)_panes.count - 1; i >= 0; i--) {
        NSView *v = _panes[(NSUInteger)i]->view;
        if (!v || v.superview != self) [_panes removeObjectAtIndex:(NSUInteger)i];
    }
    [_dividerStarts removeAllObjects];
    NSUInteger n = _panes.count;
    if (n == 0 || !_gtkWidget) return;
    if (!_restoredAutosave) [self _restoreAutosave];

    CGFloat total = _vertical ? (CGFloat)W : (CGFloat)H;
    CGFloat cross = _vertical ? (CGFloat)H : (CGFloat)W;
    CGFloat t = self.dividerThickness;

    NSUInteger visible = 0;
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) visible++;
    }
    CGFloat available = total - (visible > 1 ? (CGFloat)(visible - 1) * t : 0.0);
    if (available < 0.0) available = 0.0;

    /* Panes without a size yet share what the others leave */
    CGFloat decided = 0.0;
    NSUInteger undecided = 0;
    for (_CRSplitPane *p in _panes) {
        if (p->collapsed) continue;
        if (p->size < 0.0) undecided++; else decided += p->size;
    }
    if (undecided > 0) {
        CGFloat share = (available - decided) > 0.0 ? (available - decided) / (CGFloat)undecided : 0.0;
        for (_CRSplitPane *p in _panes) {
            if (!p->collapsed && p->size < 0.0) p->size = share;
        }
    }

    CGFloat sum = 0.0;
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) sum += p->size;
    }
    if (fabs((double)(available - sum)) > 0.5) {
        [self _distribute:available - sum];
    }

    CGFloat pos = 0.0;
    BOOL first = YES;
    NSUInteger shown = 0;
    for (_CRSplitPane *p in _panes) {
        GtkWidget *w = [p->view _gtkWidget];
        if (p->collapsed) {
            if (w) gtk_widget_set_visible(w, FALSE);
            continue;
        }
        if (w) {
            gtk_widget_set_visible(w, p->view.isHidden ? FALSE : TRUE);
            _cr_gtk_set_clip_to_allocation(w); /* a narrow pane clips its content */
        }
        shown++;
        if (!first) {
            [_dividerStarts addObject:@((double)pos)];
            pos += t;
        }
        first = NO;
        CGFloat end = pos + p->size;
        int a = (int)(pos + 0.5);
        /* The last pane ends exactly at the edge, so rounding never leaves a gap */
        int b = (shown == visible) ? (int)(total + 0.5) : (int)(end + 0.5);
        if (_vertical) {
            [p->view _allocateInParentX:a y:0 width:b - a height:(int)(cross + 0.5)];
        } else {
            [p->view _allocateInParentX:0 y:a width:(int)(cross + 0.5) height:b - a];
        }
        pos = end;
    }
    gtk_widget_queue_draw(_gtkWidget);

    /* Tell the delegate when the pane sizes changed, as AppKit does after resizing subviews */
    NSMutableArray<NSNumber *> *sizes = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        [sizes addObject:@((int)(p->size + 0.5))];
    }
    BOOL changed = _lastSizes.count != sizes.count;
    for (NSUInteger i = 0; !changed && i < sizes.count; i++) {
        changed = _lastSizes[i].intValue != sizes[i].intValue;
    }
    if (changed) {
        _lastSizes = [sizes copy];
        [self _notifyDidResizeWithDividerIndex:_pendingDividerIndex];
    }
}

#pragma mark Dividers

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (_dividerStarts.count == 0 || !_gtkWidget) return;
    CGFloat H = (CGFloat)_cr_gtk_height(_gtkWidget);
    CGFloat W = (CGFloat)_cr_gtk_width(_gtkWidget);
    CGFloat t = self.dividerThickness;
    [[NSColor separatorColor] setFill];
    for (NSNumber *s in _dividerStarts) {
        CGFloat start = (CGFloat)s.doubleValue;
        /* drawing coordinates have their origin at the bottom left */
        NSRect r = _vertical ? NSMakeRect(start, 0.0, t, H) : NSMakeRect(0.0, H - start - t, W, t);
        NSRectFill(r);
    }
}

/* point: view coordinates, origin at the bottom left */
- (CGFloat)_alongAxisForPoint:(NSPoint)p {
    return _vertical ? p.x : ((CGFloat)_cr_gtk_height(_gtkWidget) - p.y);
}

- (NSInteger)_dividerAtPoint:(NSPoint)p {
    CGFloat along = [self _alongAxisForPoint:p];
    CGFloat t = self.dividerThickness;
    for (NSUInteger i = 0; i < _dividerStarts.count; i++) {
        CGFloat s = (CGFloat)_dividerStarts[i].doubleValue;
        if (along >= s - 3.0 && along <= s + t + 3.0) return (NSInteger)i;
    }
    return -1;
}

- (NSArray<_CRSplitPane *> *)_visiblePanes {
    NSMutableArray<_CRSplitPane *> *vis = [NSMutableArray array];
    for (_CRSplitPane *p in _panes) {
        if (!p->collapsed) [vis addObject:p];
    }
    return vis;
}

- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)dividerIndex {
    [self _moveDivider:dividerIndex toPosition:position userDrag:NO];
}

- (void)_moveDivider:(NSInteger)d toPosition:(CGFloat)pos userDrag:(BOOL)drag {
    NSArray<_CRSplitPane *> *vis = [self _visiblePanes];
    if (d < 0 || (NSUInteger)d + 1 >= vis.count) return;
    _CRSplitPane *a = vis[(NSUInteger)d];
    _CRSplitPane *b = vis[(NSUInteger)d + 1];
    if (a->size < 0.0 || b->size < 0.0) return; /* not laid out yet */

    CGFloat t = self.dividerThickness;
    CGFloat start = 0.0;
    for (NSInteger k = 0; k < d; k++) start += vis[(NSUInteger)k]->size + t;
    CGFloat combined = a->size + b->size;

    /* Dragged past half of its minimum, a pane that can collapse collapses */
    if (drag && a->collapseHandler && a->minSize > 0.0 && pos < start + a->minSize / 2.0) {
        void (^handler)(void) = a->collapseHandler;
        _dragCollapsedPane = a;
        _dragCollapsedStart = start;
        handler();
        return;
    }

    CGFloat lo = start + [self _effectiveMinOfPane:a];
    CGFloat hi = start + combined - [self _effectiveMinOfPane:b];
    if (a->maxSize > 0.0 && start + a->maxSize < hi) hi = start + a->maxSize;
    if (b->maxSize > 0.0 && start + combined - b->maxSize > lo) lo = start + combined - b->maxSize;

    id del = _delegate;
    if ([del respondsToSelector:@selector(splitView:constrainMinCoordinate:ofSubviewAt:)]) {
        lo = [del splitView:self constrainMinCoordinate:lo ofSubviewAt:d];
    }
    if ([del respondsToSelector:@selector(splitView:constrainMaxCoordinate:ofSubviewAt:)]) {
        hi = [del splitView:self constrainMaxCoordinate:hi ofSubviewAt:d];
    }
    if (hi < lo) hi = lo;
    if (pos < lo) pos = lo;
    if (pos > hi) pos = hi;
    if ([del respondsToSelector:@selector(splitView:constrainSplitPosition:ofSubviewAt:)]) {
        pos = [del splitView:self constrainSplitPosition:pos ofSubviewAt:d];
    }

    CGFloat newA = pos - start;
    if (newA < 0.0) newA = 0.0;
    if (newA > combined) newA = combined;
    a->size = newA;
    b->size = combined - newA;

    /* The divider index is reported to the delegate only for drags by the user */
    _pendingDividerIndex = drag ? d : -1;
    [self _relayoutNow];
    _pendingDividerIndex = -1;
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger d = [self _dividerAtPoint:local];
    if (d < 0) {
        [super mouseDown:event];
        return;
    }
    _dragDivider = d;
    _dragGrabOffset = [self _alongAxisForPoint:local] - (CGFloat)_dividerStarts[(NSUInteger)d].doubleValue;
}

- (void)mouseDragged:(NSEvent *)event {
    if (_dragDivider < 0) {
        [super mouseDragged:event];
        return;
    }
    CGFloat along = [self _alongAxisForPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    CGFloat want = along - _dragGrabOffset;
    if (_dragCollapsedPane) {
        /* The drag collapsed a pane and still goes on: past the point where it collapsed, it opens again */
        _CRSplitPane *pane = _dragCollapsedPane;
        if (want > _dragCollapsedStart + pane->minSize / 2.0 && pane->expandHandler) {
            _dragCollapsedPane = nil;
            void (^expand)(void) = pane->expandHandler;
            expand();
            [self _relayoutNow];
            [self _moveDivider:_dragDivider toPosition:want userDrag:YES];
        }
        return;
    }
    [self _moveDivider:_dragDivider toPosition:want userDrag:YES];
}

- (void)mouseUp:(NSEvent *)event {
    if (_dragDivider < 0) {
        [super mouseUp:event];
        return;
    }
    _dragDivider = -1;
    _dragCollapsedPane = nil;
    [self _saveAutosave];
}

- (void)mouseMoved:(NSEvent *)event {
    [super mouseMoved:event];
    [self _updateCursorForPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)_updateCursorForPoint:(NSPoint)p {
    if (!_gtkWidget) return;
    BOOL over = _dragDivider >= 0 || [self _dividerAtPoint:p] >= 0;
    _cr_gtk_set_cursor(_gtkWidget, over ? (_vertical ? "col-resize" : "row-resize") : NULL);
}

/* The dividers are dragged with the view's own mouse events (mouseDown:, mouseDragged:, mouseUp:, mouseMoved:),
   which work on every backend. Dividers can be thinner than a finger and the panes cover the grab margin around
   them: an event on a pane reaches the split view through the responder chain, a pane which handles the event
   itself keeps it. */

@end

NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier = @"NSToolbarSpaceItem";
NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier = @"NSToolbarFlexibleSpaceItem";
NSToolbarItemIdentifier const NSToolbarToggleSidebarItemIdentifier = @"NSToolbarToggleSidebarItem";

@implementation NSToolbarItem

- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier {
    self = [super init];
    if (self) {
        _itemIdentifier = [itemIdentifier copy];
        _label = @"";
    }
    return self;
}

@end

static void _cr_toolbar_button_clicked_cb(GtkButton *btn, gpointer user_data) {
    (void)btn;
    NSToolbarItem *item = (__bridge NSToolbarItem *)user_data;
    id target = item.target;
    SEL sel = item.action;
    if (target && sel) {
        IMP imp = class_getMethodImplementation(object_getClass(target), sel);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, sel, item);
        }
    }
}

/* --- The toolbar: a row of items laid out like AppKit does it. Fixed items keep their size; a flexible space,
   or a view with an upper width bound ("width <= 10000", the macOS way to say "fill the toolbar"), shares
   what is left. --- */

@interface _CRToolbarSlot : NSObject {
@public
    __weak NSView *view;   /* nil for a space */
    int baseWidth;         /* the width the item asks for */
    int maxWidth;          /* 0: unbounded */
    BOOL flexible;
}
@end

@implementation _CRToolbarSlot
@end

@interface _CRToolbarView : NSView
- (void)addSpaceWidth:(int)width flexible:(BOOL)flexible;
- (void)addItemView:(NSView *)view minSize:(NSSize)minSize maxSize:(NSSize)maxSize;
@end

@implementation _CRToolbarView {
    NSMutableArray<_CRToolbarSlot *> *_slots;
    int _barHeight;
}

enum { kToolbarMargin = 6, kToolbarSpacing = 6, kToolbarVPad = 4, kToolbarMinHeight = 38 };

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _slots = [NSMutableArray array];
        _barHeight = kToolbarMinHeight;
        if (_gtkWidget) {
            gtk_widget_set_hexpand(_gtkWidget, TRUE);
            gtk_widget_set_vexpand(_gtkWidget, FALSE);
            gtk_widget_set_size_request(_gtkWidget, -1, _barHeight);
        }
    }
    return self;
}

- (void)addSpaceWidth:(int)width flexible:(BOOL)flexible {
    _CRToolbarSlot *s = [[_CRToolbarSlot alloc] init];
    s->baseWidth = width;
    s->flexible = flexible;
    [_slots addObject:s];
}

- (void)addItemView:(NSView *)view minSize:(NSSize)minSize maxSize:(NSSize)maxSize {
    [self addSubview:view];
    GtkWidget *w = [view _gtkWidget];
    if (w) { /* the toolbar places the item; a view must not stretch itself */
        gtk_widget_set_hexpand(w, FALSE);
        gtk_widget_set_vexpand(w, FALSE);
    }
    int prefW = 0, prefH = 0;
    [view _preferredAutoLayoutSizeWidth:&prefW height:&prefH];
    if (minSize.width > prefW) prefW = (int)minSize.width;

    _CRToolbarSlot *s = [[_CRToolbarSlot alloc] init];
    s->view = view;
    s->baseWidth = prefW;
    s->maxWidth = [view _maxRequestedWidth];
    if (maxSize.width > 0.0 && maxSize.width < 100000.0 && (s->maxWidth == 0 || (int)maxSize.width < s->maxWidth)) {
        s->maxWidth = (int)maxSize.width;
    }
    s->flexible = s->maxWidth > s->baseWidth;
    [_slots addObject:s];

    if (prefH + 2 * kToolbarVPad > _barHeight) {
        _barHeight = prefH + 2 * kToolbarVPad;
        if (_gtkWidget) gtk_widget_set_size_request(_gtkWidget, -1, _barHeight);
    }
}

/* The space after a slot: none between two items that have a picture over a label (the preferences style) */
static int _cr_toolbar_gap(_CRToolbarSlot *a, _CRToolbarSlot *b) {
    if (a && b && a->view && b->view) {
        GtkWidget *wa = [a->view _gtkWidget], *wb = [b->view _gtkWidget];
        if (wa && wb && _cr_gtk_has_class(wa, "cr-with-icon") && _cr_gtk_has_class(wb, "cr-with-icon")) return 0;
    }
    return kToolbarSpacing;
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    NSUInteger n = _slots.count;
    if (n == 0) return;
    int *widths = calloc(n, sizeof(int));
    if (!widths) return;

    int used = 2 * kToolbarMargin;
    for (NSUInteger i = 0; i + 1 < n; i++) used += _cr_toolbar_gap(_slots[i], _slots[i + 1]);
    for (NSUInteger i = 0; i < n; i++) {
        widths[i] = _slots[i]->baseWidth;
        used += widths[i];
    }
    /* Share the free width among the flexible items, a bounded one stops at its maximum */
    int free_ = W - used;
    BOOL grew = YES;
    while (free_ > 0 && grew) {
        grew = NO;
        int flex = 0;
        for (NSUInteger i = 0; i < n; i++) {
            if (_slots[i]->flexible && (_slots[i]->maxWidth == 0 || widths[i] < _slots[i]->maxWidth)) flex++;
        }
        if (flex == 0) break;
        int share = free_ / flex;
        if (share == 0) share = 1;
        for (NSUInteger i = 0; i < n && free_ > 0; i++) {
            _CRToolbarSlot *s = _slots[i];
            if (!s->flexible || (s->maxWidth > 0 && widths[i] >= s->maxWidth)) continue;
            int add = share < free_ ? share : free_;
            if (s->maxWidth > 0 && widths[i] + add > s->maxWidth) add = s->maxWidth - widths[i];
            if (add > 0) { widths[i] += add; free_ -= add; grew = YES; }
        }
    }

    /* Nothing left to stretch and room to spare: the items are centred, as in the preferences toolbars */
    int x = kToolbarMargin + (free_ > 0 ? free_ / 2 : 0);
    for (NSUInteger i = 0; i < n; i++) {
        _CRToolbarSlot *s = _slots[i];
        if (s->view) {
            int prefW = 0, prefH = 0;
            [s->view _preferredAutoLayoutSizeWidth:&prefW height:&prefH];
            int h = prefH > 0 ? prefH : H - 2 * kToolbarVPad;
            if (h > H) h = H;
            if (getenv("APEKITTEN_DEBUG_TOOLBAR")) fprintf(stderr, "[toolbar] slot %lu %s base=%d max=%d flex=%d -> x=%d w=%d h=%d (bar %dx%d)\n", (unsigned long)i, class_getName(object_getClass(s->view)), s->baseWidth, s->maxWidth, s->flexible, x, widths[i], h, W, H);
            [s->view _allocateInParentX:x y:(H - h) / 2 width:widths[i] height:h];
        }
        x += widths[i] + _cr_toolbar_gap(s, i + 1 < n ? _slots[i + 1] : nil);
    }
    free(widths);
}

@end

static void _cr_release_object(void *p) { if (p) (void)CFBridgingRelease(p); }

@interface NSToolbar (CRSelection)
- (void)_registerItemView:(NSView *)view forIdentifier:(NSToolbarItemIdentifier)identifier;
@end

@implementation NSToolbar {
    NSMutableDictionary<NSString *, NSView *> *_itemViews; /* the views built for the items, by identifier */
}

- (instancetype)initWithIdentifier:(NSString *)identifier {
    self = [super init];
    if (self) {
        _identifier = [identifier copy];
        _itemViews = [NSMutableDictionary dictionary];
        _visible = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_updateSelection)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
    return self;
}

- (void)setVisible:(BOOL)visible {
    if (_visible == visible) return;
    _visible = visible;
    _CRWindowToolbarsChanged();
}

/* Marks the selected item's button (the "cr-selected" style class), as AppKit highlights it */
- (void)_updateSelection {
    for (NSString *ident in _itemViews) {
        GtkWidget *w = [_itemViews[ident] _gtkWidget];
        if (!w) continue;
        BOOL selected = [ident isEqualToString:_selectedItemIdentifier ?: @""];
        if (selected) {
            _cr_gtk_add_class(w, "cr-selected");
        } else {
            _cr_gtk_remove_class(w, "cr-selected");
        }
        /* The picture of an item with one is drawn in the accent colour while it is selected */
        NSImage *image = (__bridge NSImage *)g_object_get_data(G_OBJECT(w), "cr-icon-image");
        GtkWidget *box = GTK_IS_BUTTON(w) ? _cr_gtk_get_child(w) : NULL;
        GtkWidget *oldIcon = box ? _cr_gtk_first_child(box) : NULL;
        if (image && oldIcon) {
            GtkWidget *newIcon = _cr_trimmed_image_widget_for_nsimage(image, 20, selected ? [NSColor controlAccentColor] : nil);
            if (newIcon) {
                _cr_gtk_box_remove(box, oldIcon);
                _cr_gtk_box_prepend(box, newIcon);
            }
        }
    }
}

- (void)setSelectedItemIdentifier:(NSToolbarItemIdentifier)selectedItemIdentifier {
    _selectedItemIdentifier = [selectedItemIdentifier copy];
    [self _updateSelection];
}

- (void)_registerItemView:(NSView *)view forIdentifier:(NSToolbarItemIdentifier)identifier {
    if (!view || !identifier) return;
    _itemViews[identifier] = view;
    [self _updateSelection];
}

- (void)removeItemAtIndex:(NSInteger)index {
    (void)index;
}

@end

/* AppKit selects a selectable toolbar item when it is clicked, before the program's action runs; here after,
   which only matters to an action that reads the selection */
static void _cr_toolbar_item_clicked_cb(GtkButton *button, gpointer user_data) {
    NSToolbar *toolbar = (__bridge NSToolbar *)user_data;
    const char *ident = g_object_get_data(G_OBJECT(button), "cr-toolbar-ident");
    if (ident) toolbar.selectedItemIdentifier = @(ident);
}

/* The picture of the sidebar button: a rounded rectangle with a divider and the left pane filled ("sidebar left"),
   drawn here (a template, 16 pt like the pictures of the transport buttons), as the platform has no symbol fonts */
static NSImage *_cr_sidebar_glyph(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        (void)r;
        [[NSColor blackColor] setFill];
        [[NSColor blackColor] setStroke];
        NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1.5, 3.5, 13, 9) xRadius:2 yRadius:2];
        frame.lineWidth = 1.3;
        [frame stroke];
        NSBezierPath *pane = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(2.2, 4.2, 4.3, 7.6) xRadius:1 yRadius:1];
        [pane fill];
        NSBezierPath *divider = [NSBezierPath bezierPath];
        divider.lineWidth = 1.3;
        [divider moveToPoint:NSMakePoint(6.8, 3.8)];
        [divider lineToPoint:NSMakePoint(6.8, 12.2)];
        [divider stroke];
        return YES;
    }];
    image.template = YES;
    return image;
}

GtkWidget *_CRToolbarCreateWidget(NSToolbar *toolbar, NSMutableArray *retainedItems) {
    if (!toolbar) return NULL;
    id<NSToolbarDelegate> del = toolbar.delegate;
    if (!del || ![del respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)] ||
        ![del respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        return NULL;
    }
    NSArray<NSToolbarItemIdentifier> *ids = [del toolbarDefaultItemIdentifiers:toolbar];
    if (!ids || ids.count == 0) return NULL;

    NSArray<NSToolbarItemIdentifier> *selectable = nil;
    if ([del respondsToSelector:@selector(toolbarSelectableItemIdentifiers:)]) {
        selectable = [del toolbarSelectableItemIdentifiers:toolbar];
    }

    _CRToolbarView *bar = [[_CRToolbarView alloc] initWithFrame:NSZeroRect];
    for (NSUInteger i = 0; i < ids.count; i++) {
        NSToolbarItemIdentifier ident = ids[i];
        if ([ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) {
            [bar addSpaceWidth:0 flexible:YES];
            continue;
        }
        if ([ident isEqualToString:NSToolbarSpaceItemIdentifier]) {
            [bar addSpaceWidth:12 flexible:NO];
            continue;
        }
        NSToolbarItem *item = [del toolbar:toolbar itemForItemIdentifier:ident willBeInsertedIntoToolbar:YES];
        if (!item && [ident isEqualToString:NSToolbarToggleSidebarItemIdentifier]) {
            /* The system's sidebar button: the delegate does not provide it. It sends toggleSidebar: down the
               responder chain, to the split view controller. A one-segment control of the same kind as the
               transport buttons of a program's toolbar (rounded, momentary, 24 pt segment, template picture), so
               that it has their size, shape and states; only the picture differs. */
            NSSegmentedControl *button = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 24, 24)];
            button.segmentStyle = NSSegmentStyleRounded;
            button.trackingMode = NSSegmentSwitchTrackingMomentary;
            button.segmentCount = 1;
            [button setImage:_cr_sidebar_glyph() forSegment:0];
            [button setImageScaling:NSImageScaleProportionallyUpOrDown forSegment:0];
            [button setWidth:24 forSegment:0];
            [button setToolTip:@"Show or hide the sidebar" forSegment:0];
            button.target = nil;
            button.action = @selector(toggleSidebar:);
            GtkWidget *bw = [button _gtkWidget];
            if (bw) {
                _cr_gtk_add_class(bw, "cr-sidebar-toggle");
                [toolbar _registerItemView:button forIdentifier:ident];
                [bar addItemView:button minSize:NSZeroSize maxSize:NSZeroSize];
            }
            if (retainedItems) [retainedItems addObject:button];
            continue;
        }
        if (!item) continue;
        if (retainedItems) [retainedItems addObject:item];
        /* Tracking separators align the toolbar with a split view divider; here there is nothing to track */
        if ([item isKindOfClass:[NSTrackingSeparatorToolbarItem class]]) continue;

        NSView *view = item.view;
        if (!view || ![view _gtkWidget]) {
            NSButton *button = [NSButton buttonWithTitle:item.label ?: @"" target:item.target action:item.action];
            GtkWidget *bw = [button _gtkWidget];
            if (bw) _cr_gtk_add_class(bw, "cr-toolbar-item");
            /* An item with a picture shows it above its label, like the preferences toolbars of macOS */
            GtkWidget *icon = (bw && item.image) ? _cr_trimmed_image_widget_for_nsimage(item.image, 20, nil) : NULL;
            if (icon) {
                g_object_set_data_full(G_OBJECT(bw), "cr-icon-image", (void *)CFBridgingRetain(item.image),
                                       (GDestroyNotify)_cr_release_object);
                GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
                _cr_gtk_box_append(box, icon);
                _cr_gtk_box_append(box, gtk_label_new(item.label ? [item.label UTF8String] : ""));
                _cr_gtk_set_child(bw, box);
                _cr_gtk_add_class(bw, "cr-with-icon");
            }
            if (bw && selectable && [selectable containsObject:ident]) {
                g_object_set_data_full(G_OBJECT(bw), "cr-toolbar-ident", g_strdup([ident UTF8String]), g_free);
                g_signal_connect(bw, "clicked", G_CALLBACK(_cr_toolbar_item_clicked_cb), (__bridge void *)toolbar);
            }
            view = button;
        }
        [toolbar _registerItemView:view forIdentifier:ident];
        [bar addItemView:view minSize:item.minSize maxSize:item.maxSize];
    }
    if (retainedItems) [retainedItems addObject:bar]; /* keeps the view alive with the window */
    return [bar _gtkWidget];
}

/* --- NSPasteboard (GTK4 GdkClipboard + typed NSKeyedArchiver store) --- */

NSPasteboardType const NSPasteboardTypeString = @"public.utf8-plain-text";
NSPasteboardType const NSPasteboardTypeFileURL = @"public.file-url";
NSPasteboardName const NSPasteboardNameGeneral = @"NSGeneralPboard";
NSPasteboardName const NSPasteboardNameDrag = @"NSDragPboard";

@implementation NSString (NSPasteboardSupport)

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeString ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:NSPasteboardTypeString]) {
        return self;
    }
    return nil;
}

+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeString ];
}

- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type {
    (void)type;
    if ([propertyList isKindOfClass:[NSString class]]) {
        return [(NSString *)propertyList copy];
    }
    return nil;
}

@end

/* A URL is written to a pasteboard as a file URL (what the file drops of other programs carry) */
@implementation NSURL (NSPasteboardSupport)

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeFileURL ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:NSPasteboardTypeFileURL]) {
        return [self absoluteString];
    }
    return nil;
}

@end

@implementation NSDraggingItem

- (instancetype)initWithPasteboardWriter:(id<NSPasteboardWriting>)pasteboardWriter {
    self = [super init];
    if (self) {
        _item = pasteboardWriter;
        _draggingFrame = NSZeroRect;
    }
    return self;
}

- (void)setDraggingFrame:(NSRect)frame contents:(id)contents {
    _draggingFrame = frame;
    _draggingContents = contents;
}

@end

@implementation NSDraggingSession {
    NSPasteboard *_draggingPasteboard;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _draggingPasteboard = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
        _draggingSourceOperationMask = NSDragOperationCopy | NSDragOperationMove;
    }
    return self;
}

- (NSPasteboard *)draggingPasteboard {
    return _draggingPasteboard;
}

@end

@implementation NSPasteboard {
    NSString *_name;
    NSMutableDictionary<NSString *, NSData *> *_dataByType;
    NSMutableArray<NSMutableDictionary<NSString *, NSData *> *> *_items;
    NSInteger _changeCount;
}

static NSMutableDictionary<NSString *, NSPasteboard *> *g_pasteboards = nil;

+ (NSPasteboard *)generalPasteboard {
    return [self pasteboardWithName:NSPasteboardNameGeneral];
}

+ (NSPasteboard *)pasteboardWithName:(NSPasteboardName)name {
    if (!name) name = NSPasteboardNameGeneral;
    if (!g_pasteboards) {
        g_pasteboards = [NSMutableDictionary dictionary];
    }
    NSPasteboard *pb = g_pasteboards[name];
    if (!pb) {
        pb = [[NSPasteboard alloc] _initWithName:name];
        g_pasteboards[name] = pb;
    }
    return pb;
}

- (instancetype)_initWithName:(NSString *)name {
    self = [super init];
    if (self) {
        _name = [name copy];
        _dataByType = [NSMutableDictionary dictionary];
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSPasteboardName)name { return _name; }
- (NSArray<NSPasteboardType> *)types { return [_dataByType allKeys]; }
/* One item for each writer, as written (an item holds the data of its types) */
- (NSArray *)pasteboardItems {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary<NSString *, NSData *> *itemDict in _items) {
        if (itemDict.count == 0) continue;
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        for (NSString *type in itemDict) [item setData:itemDict[type] forType:type];
        [result addObject:item];
    }
    return result;
}

- (NSInteger)clearContents {
    [_dataByType removeAllObjects];
    [_items removeAllObjects];
    _changeCount++;
    return _changeCount;
}

- (NSInteger)declareTypes:(NSArray<NSPasteboardType> *)newTypes owner:(id)newOwner {
    (void)newTypes; (void)newOwner;
    return [self clearContents];
}

- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType {
    if (!string || !dataType) return NO;
    const char *s = [string UTF8String];
    NSData *d = [NSData dataWithBytes:s length:strlen(s)];
    BOOL ok = [self setData:d forType:dataType];
    if (ok && [_name isEqualToString:NSPasteboardNameGeneral] && [dataType isEqualToString:NSPasteboardTypeString]) {
        _cr_gtk_clipboard_set_text(s);
    }
    return ok;
}

- (NSString *)stringForType:(NSPasteboardType)dataType {
    NSData *d = [self dataForType:dataType];
    if (!d || !d.bytes) return nil;
    char *buf = (char *)malloc(d.length + 1);
    if (!buf) return nil;
    memcpy(buf, d.bytes, d.length);
    buf[d.length] = '\0';
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)dataType {
    if (!data || !dataType) return NO;
    [_dataByType setObject:data forKey:dataType];
    if (_items.count == 0) {
        [_items addObject:[NSMutableDictionary dictionary]];
    }
    [_items[0] setObject:data forKey:dataType];
    return YES;
}

- (NSData *)dataForType:(NSPasteboardType)dataType {
    if (!dataType) return nil;
    return [_dataByType objectForKey:dataType];
}

- (id)propertyListForType:(NSPasteboardType)dataType {
    NSData *d = [self dataForType:dataType];
    if (!d) return nil;
    id unarchived = [NSKeyedUnarchiver unarchiveObjectWithData:d];
    if (unarchived) return unarchived;
    return [self stringForType:dataType];
}

- (BOOL)canReadItemWithDataConformingToTypes:(NSArray<NSString *> *)types {
    for (NSString *t in types) {
        if ([_dataByType objectForKey:t] != nil) return YES;
    }
    return NO;
}

- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects {
    if (!objects) return NO;
    for (id<NSPasteboardWriting> obj in objects) {
        NSMutableDictionary<NSString *, NSData *> *itemDict = [NSMutableDictionary dictionary];
        NSArray<NSPasteboardType> *types = [obj writableTypesForPasteboard:self];
        for (NSPasteboardType t in types) {
            id plist = [obj pasteboardPropertyListForType:t];
            NSData *data = nil;
            if ([plist isKindOfClass:[NSData class]]) {
                data = (NSData *)plist;
            } else if ([plist isKindOfClass:[NSString class]]) {
                const char *s = [(NSString *)plist UTF8String];
                data = [NSData dataWithBytes:s length:strlen(s)];
            } else if (plist) {
                data = [NSKeyedArchiver archivedDataWithRootObject:plist];
            }
            if (data) {
                [itemDict setObject:data forKey:t];
                [_dataByType setObject:data forKey:t];
            }
        }
        [_items addObject:itemDict];
    }
    return YES;
}

- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classArray options:(NSDictionary *)options {
    (void)options;
    NSMutableArray *result = [NSMutableArray array];
    if (!classArray) return result;

    for (NSDictionary<NSString *, NSData *> *itemDict in _items) {
        for (NSUInteger c = 0; c < classArray.count; c++) {
            Class cls = (Class)classArray[c];
            if ([cls respondsToSelector:@selector(readableTypesForPasteboard:)]) {
                NSArray<NSPasteboardType> *rtypes = [(id)cls readableTypesForPasteboard:self];
                BOOL matched = NO;
                for (NSPasteboardType t in rtypes) {
                    NSData *data = itemDict[t];
                    if (data) {
                        id obj = nil;
                        NSPasteboardReadingOptions ro = NSPasteboardReadingAsData;
                        if ([cls respondsToSelector:@selector(readingOptionsForType:pasteboard:)]) {
                            ro = [(id)cls readingOptionsForType:t pasteboard:self];
                        }
                        if (ro & NSPasteboardReadingAsKeyedArchive) {
                            /* the class is decoded from an archive (initWithCoder:) */
                            obj = [NSKeyedUnarchiver unarchivedObjectOfClass:cls fromData:data error:nil];
                        } else {
                            obj = [(id<NSPasteboardReading>)[cls alloc] initWithPasteboardPropertyList:data ofType:t];
                        }
                        if (obj) {
                            [result addObject:obj];
                            matched = YES;
                            break;
                        }
                    }
                }
                if (matched) break;
            }
        }
    }
    return result;
}

@end
