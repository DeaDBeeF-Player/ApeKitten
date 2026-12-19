/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSControl and NSSlider on GTK */

#import "../_CRAppKitInternal.h"
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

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
