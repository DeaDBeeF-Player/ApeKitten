#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <gtk/gtk.h>
#import <stdlib.h>

extern void _CRGraphicsContextPushCairo(void *cairoCtx, CGFloat height);
extern void _CRGraphicsContextPop(void);
extern void _CRAppWindowOpened(void);
extern void _CRAppWindowClosed(void);

/* --- Layout Anchors & Constraints --- */

typedef enum {
    _CRDimensionWidth = 0,
    _CRDimensionHeight = 1
} _CRDimensionAxis;

@interface NSView () {
@protected
    GtkWidget *_gtkWidget;
    NSRect _frame;
    int _requestedWidth;
    int _requestedHeight;
}
- (GtkWidget *)_gtkWidget;
- (GtkWidget *)_createGtkWidget;
- (void)_applyRequestedSizeWidth:(int)w height:(int)h;
@end

@interface NSLayoutConstraint () {
@public
    __weak NSView *_view;
    _CRDimensionAxis _axis;
    CGFloat _constant;
    BOOL _active;
}
@end

@implementation NSLayoutConstraint

- (BOOL)isActive {
    return _active;
}

- (void)setActive:(BOOL)active {
    _active = active;
    NSView *view = _view;
    if (active && view) {
        if (_axis == _CRDimensionWidth) {
            [view _applyRequestedSizeWidth:(int)_constant height:-2];
        } else {
            [view _applyRequestedSizeWidth:-2 height:(int)_constant];
        }
    }
}

@end

@interface NSLayoutDimension () {
@public
    __weak NSView *_view;
    _CRDimensionAxis _axis;
}
@end

@implementation NSLayoutDimension

- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_view = _view;
    constraint->_axis = _axis;
    constraint->_constant = c;
    return constraint;
}

@end

/* --- NSView --- */

static gboolean _cr_view_draw_cb(GtkWidget *widget, cairo_t *cr, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    int w = gtk_widget_get_allocated_width(widget);
    int h = gtk_widget_get_allocated_height(widget);
    NSRect rect = NSMakeRect(0.0, 0.0, (CGFloat)w, (CGFloat)h);

    _CRGraphicsContextPushCairo(cr, (CGFloat)h);
    [view drawRect:rect];
    _CRGraphicsContextPop();
    return FALSE;
}

@implementation NSView

- (instancetype)init {
    return [self initWithFrame:NSZeroRect];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
        _frame = frameRect;
        _requestedWidth = -1;
        _requestedHeight = -1;
        _translatesAutoresizingMaskIntoConstraints = YES;

        _gtkWidget = [self _createGtkWidget];
        if (_gtkWidget) {
            g_object_ref_sink(_gtkWidget);
            NSSize intrinsic = [self intrinsicContentSize];
            if (intrinsic.width > 0.0) {
                _requestedWidth = (int)intrinsic.width;
            }
            if (intrinsic.height > 0.0) {
                _requestedHeight = (int)intrinsic.height;
            }
            if (_requestedWidth > 0 || _requestedHeight > 0) {
                gtk_widget_set_size_request(_gtkWidget, _requestedWidth, _requestedHeight);
            }
        }
    }
    return self;
}

- (void)dealloc {
    if (_gtkWidget) {
        g_signal_handlers_disconnect_by_data(_gtkWidget, (__bridge void *)self);
        g_object_unref(_gtkWidget);
        _gtkWidget = NULL;
    }
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *area = gtk_drawing_area_new();
    g_signal_connect(area, "draw", G_CALLBACK(_cr_view_draw_cb), (__bridge void *)self);
    return area;
}

- (GtkWidget *)_gtkWidget {
    return _gtkWidget;
}

- (void)_applyRequestedSizeWidth:(int)w height:(int)h {
    if (w != -2) {
        _requestedWidth = w;
    }
    if (h != -2) {
        _requestedHeight = h;
    }
    if (_gtkWidget) {
        gtk_widget_set_size_request(_gtkWidget, _requestedWidth, _requestedHeight);
    }
}

- (NSRect)frame {
    return _frame;
}

- (void)setFrame:(NSRect)frame {
    _frame = frame;
}

- (NSRect)bounds {
    if (_gtkWidget) {
        int w = gtk_widget_get_allocated_width(_gtkWidget);
        int h = gtk_widget_get_allocated_height(_gtkWidget);
        if (w > 1 || h > 1) {
            return NSMakeRect(0.0, 0.0, (CGFloat)w, (CGFloat)h);
        }
    }
    return NSMakeRect(0.0, 0.0, _frame.size.width, _frame.size.height);
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (NSLayoutDimension *)widthAnchor {
    NSLayoutDimension *dim = [[NSLayoutDimension alloc] init];
    dim->_view = self;
    dim->_axis = _CRDimensionWidth;
    return dim;
}

- (NSLayoutDimension *)heightAnchor {
    NSLayoutDimension *dim = [[NSLayoutDimension alloc] init];
    dim->_view = self;
    dim->_axis = _CRDimensionHeight;
    return dim;
}

- (void)setNeedsDisplay:(BOOL)flag {
    if (flag && _gtkWidget) {
        gtk_widget_queue_draw(_gtkWidget);
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
}

@end

/* --- NSControl & NSSlider --- */

@implementation NSControl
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
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0.0, 100.0, 1.0);
    gtk_scale_set_draw_value(GTK_SCALE(scale), FALSE);
    gtk_widget_set_hexpand(scale, TRUE);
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

- (void)_syncRange {
    if (!_gtkWidget) {
        return;
    }
    double lo = _minValue;
    double hi = _maxValue > _minValue ? _maxValue : (_minValue + 1.0);
    _updatingFromCode = YES;
    g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
    gtk_range_set_range(GTK_RANGE(_gtkWidget), lo, hi);
    gtk_range_set_value(GTK_RANGE(_gtkWidget), _doubleValue);
    g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
    _updatingFromCode = NO;
}

- (double)minValue {
    return _minValue;
}

- (void)setMinValue:(double)minValue {
    _minValue = minValue;
    [self _syncRange];
}

- (double)maxValue {
    return _maxValue;
}

- (void)setMaxValue:(double)maxValue {
    _maxValue = maxValue;
    [self _syncRange];
}

- (double)doubleValue {
    if (_gtkWidget && !_updatingFromCode) {
        return gtk_range_get_value(GTK_RANGE(_gtkWidget));
    }
    return _doubleValue;
}

- (void)setDoubleValue:(double)doubleValue {
    _doubleValue = doubleValue;
    if (_gtkWidget) {
        _updatingFromCode = YES;
        g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
        gtk_range_set_value(GTK_RANGE(_gtkWidget), doubleValue);
        g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_slider_value_changed_cb, (__bridge void *)self);
        _updatingFromCode = NO;
    }
}

@end

/* --- NSStackView --- */

@implementation NSStackView {
    NSUserInterfaceLayoutOrientation _orientation;
    CGFloat _spacing;
    NSEdgeInsets _edgeInsets;
    void **_arrangedSubviews;
    size_t _subviewCount;
    size_t _subviewCapacity;
}

- (GtkWidget *)_createGtkWidget {
    return gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _orientation = NSUserInterfaceLayoutOrientationVertical;
    }
    return self;
}

- (void)dealloc {
    for (size_t i = 0; i < _subviewCount; i++) {
        /* Transfer back to ARC to release */
        NSView *v = (__bridge_transfer NSView *)_arrangedSubviews[i];
        (void)v;
    }
    free(_arrangedSubviews);
}

- (NSUserInterfaceLayoutOrientation)orientation {
    return _orientation;
}

- (void)setOrientation:(NSUserInterfaceLayoutOrientation)orientation {
    _orientation = orientation;
    if (_gtkWidget) {
        GtkOrientation gtkOrient = (orientation == NSUserInterfaceLayoutOrientationHorizontal)
            ? GTK_ORIENTATION_HORIZONTAL
            : GTK_ORIENTATION_VERTICAL;
        gtk_orientable_set_orientation(GTK_ORIENTABLE(_gtkWidget), gtkOrient);
    }
}

- (CGFloat)spacing {
    return _spacing;
}

- (void)setSpacing:(CGFloat)spacing {
    _spacing = spacing;
    if (_gtkWidget) {
        gtk_box_set_spacing(GTK_BOX(_gtkWidget), (gint)spacing);
    }
}

- (NSEdgeInsets)edgeInsets {
    return _edgeInsets;
}

- (void)setEdgeInsets:(NSEdgeInsets)edgeInsets {
    _edgeInsets = edgeInsets;
    if (_gtkWidget) {
        gtk_widget_set_margin_top(_gtkWidget, (gint)edgeInsets.top);
        gtk_widget_set_margin_start(_gtkWidget, (gint)edgeInsets.left);
        gtk_widget_set_margin_bottom(_gtkWidget, (gint)edgeInsets.bottom);
        gtk_widget_set_margin_end(_gtkWidget, (gint)edgeInsets.right);
    }
}

- (void)addArrangedSubview:(NSView *)view {
    if (!view) {
        return;
    }
    if (_subviewCount == _subviewCapacity) {
        size_t newCap = _subviewCapacity ? _subviewCapacity * 2 : 8;
        void **next = (void **)realloc(_arrangedSubviews, newCap * sizeof(void *));
        if (!next) {
            return;
        }
        _arrangedSubviews = next;
        _subviewCapacity = newCap;
    }
    _arrangedSubviews[_subviewCount++] = (__bridge_retained void *)view;

    GtkWidget *child = [view _gtkWidget];
    if (_gtkWidget && child) {
        gtk_widget_set_hexpand(child, TRUE);
        gtk_box_pack_start(GTK_BOX(_gtkWidget), child, FALSE, TRUE, 0);
    }
}

@end

/* --- NSWindow --- */

@interface NSWindow () {
@public
    GtkWidget *_gtkWindow;
    NSString *_title;
    NSView *_contentView;
    BOOL _countedOpen;
}
@end

static void _cr_window_destroy_cb(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    NSWindow *win = (__bridge NSWindow *)user_data;
    win->_gtkWindow = NULL;
    if (win->_countedOpen) {
        win->_countedOpen = NO;
        _CRAppWindowClosed();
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
        _gtkWindow = gtk_window_new(GTK_WINDOW_TOPLEVEL);
        if (_gtkWindow) {
            gtk_window_set_default_size(GTK_WINDOW(_gtkWindow),
                                        (gint)contentRect.size.width,
                                        (gint)contentRect.size.height);
            gtk_window_set_resizable(GTK_WINDOW(_gtkWindow),
                                     (style & NSWindowStyleMaskResizable) ? TRUE : FALSE);
            g_signal_connect(_gtkWindow, "destroy", G_CALLBACK(_cr_window_destroy_cb), (__bridge void *)self);
        }
    }
    return self;
}

- (void)dealloc {
    if (_gtkWindow) {
        g_signal_handlers_disconnect_by_data(_gtkWindow, (__bridge void *)self);
        gtk_widget_destroy(_gtkWindow);
        _gtkWindow = NULL;
    }
}

- (NSString *)title {
    return _title;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    if (_gtkWindow && _title) {
        gtk_window_set_title(GTK_WINDOW(_gtkWindow), [_title UTF8String]);
    }
}

- (NSView *)contentView {
    return _contentView;
}

- (void)setContentView:(NSView *)contentView {
    if (_gtkWindow && _contentView) {
        GtkWidget *oldChild = [_contentView _gtkWidget];
        if (oldChild && gtk_widget_get_parent(oldChild) == _gtkWindow) {
            gtk_container_remove(GTK_CONTAINER(_gtkWindow), oldChild);
        }
    }
    _contentView = contentView;
    if (_gtkWindow && contentView) {
        GtkWidget *child = [contentView _gtkWidget];
        if (child) {
            gtk_container_add(GTK_CONTAINER(_gtkWindow), child);
        }
    }
}

- (void)center {
    if (_gtkWindow) {
        gtk_window_set_position(GTK_WINDOW(_gtkWindow), GTK_WIN_POS_CENTER);
    }
}

- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    if (_gtkWindow) {
        if (!_countedOpen) {
            _countedOpen = YES;
            _CRAppWindowOpened();
        }
        gtk_widget_show_all(_gtkWindow);
        gtk_window_present(GTK_WINDOW(_gtkWindow));
    }
}

- (void)close {
    if (_gtkWindow) {
        gtk_widget_destroy(_gtkWindow);
    }
}

@end
