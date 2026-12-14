#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <stdlib.h>

/* --- Auto Layout Anchors & Constraints --- */

typedef enum {
    _CRAnchorLeading = 0,
    _CRAnchorTrailing,
    _CRAnchorTop,
    _CRAnchorBottom,
    _CRAnchorCenterX,
    _CRAnchorCenterY,
    _CRAnchorWidth,
    _CRAnchorHeight
} _CRAnchorKind;

@interface NSLayoutConstraint () {
@public
    __weak NSView *_firstView;
    _CRAnchorKind _firstKind;
    __weak NSView *_secondView;
    _CRAnchorKind _secondKind;
    CGFloat _constant;
    BOOL _hasSecond;
    BOOL _active;
}
@end

@interface NSLayoutAnchor () {
@public
    __weak NSView *_view;
    _CRAnchorKind _kind;
}
@end

/* Internal Auto Layout container (GtkLayout) */
@interface _CRAutoLayoutContainerView : NSView
- (void)_addConstraint:(NSLayoutConstraint *)constraint;
- (void)_solveLayoutForWidth:(int)W height:(int)H;
- (void)_applyPendingPlacements;
@end

@implementation NSLayoutConstraint

- (BOOL)isActive {
    return _active;
}

- (void)setActive:(BOOL)active {
    _active = active;
    if (!active) {
        return;
    }

    NSView *v1 = _firstView;
    NSView *v2 = _secondView;

    /* Standalone constant width/height constraint (e.g., inside NSStackView) */
    if (!_hasSecond && v1) {
        if (_firstKind == _CRAnchorWidth) {
            [v1 _applyRequestedSizeWidth:(int)_constant height:-2];
        } else if (_firstKind == _CRAnchorHeight) {
            [v1 _applyRequestedSizeWidth:-2 height:(int)_constant];
        }
    }

    /* Register with Auto Layout container if present */
    NSView *container = nil;
    if (v1 && v1.superview) {
        container = v1.superview;
    } else if (v2 && v2.superview) {
        container = v2.superview;
    }
    if (container && [container respondsToSelector:@selector(_addConstraint:)]) {
        [(_CRAutoLayoutContainerView *)container _addConstraint:self];
    }
}

+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
    if (!constraints) {
        return;
    }
    NSUInteger count = [constraints count];
    for (NSUInteger i = 0; i < count; i++) {
        NSLayoutConstraint *c = [constraints objectAtIndex:i];
        [c setActive:YES];
    }
}

@end

@implementation NSLayoutAnchor

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_firstView = _view;
    constraint->_firstKind = _kind;
    constraint->_secondView = anchor ? anchor->_view : nil;
    constraint->_secondKind = anchor ? anchor->_kind : _CRAnchorLeading;
    constraint->_constant = c;
    constraint->_hasSecond = (anchor != nil);
    return constraint;
}

@end

@implementation NSLayoutXAxisAnchor
@end

@implementation NSLayoutYAxisAnchor
@end

@implementation NSLayoutDimension

- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c {
    NSLayoutConstraint *constraint = [[NSLayoutConstraint alloc] init];
    constraint->_firstView = _view;
    constraint->_firstKind = _kind;
    constraint->_constant = c;
    constraint->_hasSecond = NO;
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

- (NSView *)superview {
    return _superview;
}

- (void)_setSuperview:(NSView *)sv {
    _superview = sv;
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

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    int w = 0, h = 0;
    if (_gtkWidget) {
        GtkRequisition minReq, natReq;
        gtk_widget_get_preferred_size(_gtkWidget, &minReq, &natReq);
        w = natReq.width > 0 ? natReq.width : minReq.width;
        h = natReq.height > 0 ? natReq.height : minReq.height;
    }
    if (_requestedWidth > 0) w = _requestedWidth;
    if (_requestedHeight > 0) h = _requestedHeight;
    if (outW) *outW = w;
    if (outH) *outH = h;
}

- (void)addSubview:(NSView *)view {
    (void)view;
}

- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    (void)priority;
    (void)orientation;
}

- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    (void)priority;
    (void)orientation;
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

- (NSLayoutXAxisAnchor *)_xAnchor:(_CRAnchorKind)kind {
    NSLayoutXAxisAnchor *a = [[NSLayoutXAxisAnchor alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutYAxisAnchor *)_yAnchor:(_CRAnchorKind)kind {
    NSLayoutYAxisAnchor *a = [[NSLayoutYAxisAnchor alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutDimension *)_dimAnchor:(_CRAnchorKind)kind {
    NSLayoutDimension *a = [[NSLayoutDimension alloc] init];
    a->_view = self;
    a->_kind = kind;
    return a;
}

- (NSLayoutXAxisAnchor *)leadingAnchor { return [self _xAnchor:_CRAnchorLeading]; }
- (NSLayoutXAxisAnchor *)trailingAnchor { return [self _xAnchor:_CRAnchorTrailing]; }
- (NSLayoutYAxisAnchor *)topAnchor { return [self _yAnchor:_CRAnchorTop]; }
- (NSLayoutYAxisAnchor *)bottomAnchor { return [self _yAnchor:_CRAnchorBottom]; }
- (NSLayoutXAxisAnchor *)centerXAnchor { return [self _xAnchor:_CRAnchorCenterX]; }
- (NSLayoutYAxisAnchor *)centerYAnchor { return [self _yAnchor:_CRAnchorCenterY]; }
- (NSLayoutDimension *)widthAnchor { return [self _dimAnchor:_CRAnchorWidth]; }
- (NSLayoutDimension *)heightAnchor { return [self _dimAnchor:_CRAnchorHeight]; }

- (void)setNeedsDisplay:(BOOL)flag {
    if (flag && _gtkWidget) {
        gtk_widget_queue_draw(_gtkWidget);
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
}

@end

/* --- Auto Layout Container View (GtkLayout + constraint solver) --- */

typedef struct {
    NSView * __unsafe_unretained view;
    int prefW, prefH;
    int hasX, hasRight, hasCX, hasW;
    double x, right, cx, w;
    int hasY, hasBottom, hasCY, hasH;
    double y, bottom, cy, h;
} _CRLayoutBox;

typedef struct {
    int lastX, lastY, lastW, lastH;
} _CRCachedPlacement;

static void _cr_container_size_allocate_cb(GtkWidget *widget, GtkAllocation *alloc, gpointer user_data) {
    (void)widget;
    _CRAutoLayoutContainerView *container = (__bridge _CRAutoLayoutContainerView *)user_data;
    if (alloc->width > 1 && alloc->height > 1) {
        [container _solveLayoutForWidth:alloc->width height:alloc->height];
    }
}

static gboolean _cr_container_apply_idle_cb(gpointer user_data) {
    _CRAutoLayoutContainerView *container = (__bridge _CRAutoLayoutContainerView *)user_data;
    [container _applyPendingPlacements];
    return G_SOURCE_REMOVE;
}

@implementation _CRAutoLayoutContainerView {
    void **_subviews;
    _CRCachedPlacement *_placements;
    size_t _subviewCount;
    size_t _subviewCap;

    void **_constraints;
    size_t _constraintCount;
    size_t _constraintCap;

    int _lastW;
    int _lastH;
    guint _idleApplyId;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *layout = gtk_layout_new(NULL, NULL);
    g_signal_connect(layout, "size-allocate", G_CALLBACK(_cr_container_size_allocate_cb), (__bridge void *)self);
    return layout;
}

- (void)dealloc {
    if (_idleApplyId) {
        g_source_remove(_idleApplyId);
        _idleApplyId = 0;
    }
    for (size_t i = 0; i < _subviewCount; i++) {
        NSView *v = (__bridge_transfer NSView *)_subviews[i];
        (void)v;
    }
    free(_subviews);
    free(_placements);

    for (size_t i = 0; i < _constraintCount; i++) {
        NSLayoutConstraint *c = (__bridge_transfer NSLayoutConstraint *)_constraints[i];
        (void)c;
    }
    free(_constraints);
}

- (void)addSubview:(NSView *)view {
    if (!view) {
        return;
    }
    if (_subviewCount == _subviewCap) {
        size_t newCap = _subviewCap ? _subviewCap * 2 : 8;
        void **next = (void **)realloc(_subviews, newCap * sizeof(void *));
        _CRCachedPlacement *nextP = (_CRCachedPlacement *)realloc(_placements, newCap * sizeof(_CRCachedPlacement));
        if (!next || !nextP) {
            return;
        }
        _subviews = next;
        _placements = nextP;
        _subviewCap = newCap;
    }
    _subviews[_subviewCount] = (__bridge_retained void *)view;
    _placements[_subviewCount] = (_CRCachedPlacement){ -9999, -9999, -1, -1 };
    _subviewCount++;

    [view _setSuperview:self];
    GtkWidget *child = [view _gtkWidget];
    if (_gtkWidget && child) {
        gtk_layout_put(GTK_LAYOUT(_gtkWidget), child, 0, 0);
    }
}

- (void)_addConstraint:(NSLayoutConstraint *)constraint {
    if (!constraint) {
        return;
    }
    if (_constraintCount == _constraintCap) {
        size_t newCap = _constraintCap ? _constraintCap * 2 : 16;
        void **next = (void **)realloc(_constraints, newCap * sizeof(void *));
        if (!next) {
            return;
        }
        _constraints = next;
        _constraintCap = newCap;
    }
    _constraints[_constraintCount++] = (__bridge_retained void *)constraint;
    if (_lastW > 1 && _lastH > 1) {
        [self _solveLayoutForWidth:_lastW height:_lastH];
    }
}

static int _cr_eval_anchor(NSView *container, int W, int H,
                           _CRLayoutBox *boxes, size_t count,
                           NSView *v, _CRAnchorKind kind, double *outVal) {
    if (v == container) {
        switch (kind) {
            case _CRAnchorLeading:  *outVal = 0.0; return 1;
            case _CRAnchorTrailing: *outVal = (double)W; return 1;
            case _CRAnchorTop:      *outVal = 0.0; return 1;
            case _CRAnchorBottom:   *outVal = (double)H; return 1;
            case _CRAnchorCenterX:  *outVal = (double)W * 0.5; return 1;
            case _CRAnchorCenterY:  *outVal = (double)H * 0.5; return 1;
            case _CRAnchorWidth:    *outVal = (double)W; return 1;
            case _CRAnchorHeight:   *outVal = (double)H; return 1;
        }
        return 0;
    }
    for (size_t i = 0; i < count; i++) {
        if (boxes[i].view == v) {
            _CRLayoutBox *b = &boxes[i];
            switch (kind) {
                case _CRAnchorLeading:  if (b->hasX)      { *outVal = b->x; return 1; } break;
                case _CRAnchorTrailing: if (b->hasRight)  { *outVal = b->right; return 1; } break;
                case _CRAnchorTop:      if (b->hasY)      { *outVal = b->y; return 1; } break;
                case _CRAnchorBottom:   if (b->hasBottom) { *outVal = b->bottom; return 1; } break;
                case _CRAnchorCenterX:  if (b->hasCX)     { *outVal = b->cx; return 1; } break;
                case _CRAnchorCenterY:  if (b->hasCY)     { *outVal = b->cy; return 1; } break;
                case _CRAnchorWidth:    if (b->hasW)      { *outVal = b->w; return 1; } break;
                case _CRAnchorHeight:   if (b->hasH)      { *outVal = b->h; return 1; } break;
            }
            return 0;
        }
    }
    return 0;
}

static void _cr_apply_anchor(_CRLayoutBox *b, _CRAnchorKind kind, double val) {
    switch (kind) {
        case _CRAnchorLeading:  b->x = val; b->hasX = 1; break;
        case _CRAnchorTrailing: b->right = val; b->hasRight = 1; break;
        case _CRAnchorTop:      b->y = val; b->hasY = 1; break;
        case _CRAnchorBottom:   b->bottom = val; b->hasBottom = 1; break;
        case _CRAnchorCenterX:  b->cx = val; b->hasCX = 1; break;
        case _CRAnchorCenterY:  b->cy = val; b->hasCY = 1; break;
        case _CRAnchorWidth:    b->w = val; b->hasW = 1; break;
        case _CRAnchorHeight:   b->h = val; b->hasH = 1; break;
    }
}

static void _cr_propagate_box(_CRLayoutBox *b) {
    /* X axis */
    if (b->hasX && b->hasRight) {
        b->w = b->right - b->x; b->hasW = 1;
        b->cx = b->x + b->w * 0.5; b->hasCX = 1;
    } else if (b->hasX && b->hasW) {
        b->right = b->x + b->w; b->hasRight = 1;
        b->cx = b->x + b->w * 0.5; b->hasCX = 1;
    } else if (b->hasRight && b->hasW) {
        b->x = b->right - b->w; b->hasX = 1;
        b->cx = b->x + b->w * 0.5; b->hasCX = 1;
    } else if (b->hasCX && b->hasW) {
        b->x = b->cx - b->w * 0.5; b->hasX = 1;
        b->right = b->cx + b->w * 0.5; b->hasRight = 1;
    } else if (b->hasX && !b->hasRight && b->prefW > 0) {
        b->right = b->x + (double)b->prefW; b->hasRight = 1;
        b->cx = b->x + (double)b->prefW * 0.5; b->hasCX = 1;
    } else if (b->hasCX && !b->hasX && !b->hasRight && b->prefW > 0) {
        b->x = b->cx - (double)b->prefW * 0.5; b->hasX = 1;
        b->right = b->cx + (double)b->prefW * 0.5; b->hasRight = 1;
    }

    /* Y axis */
    if (b->hasY && b->hasBottom) {
        b->h = b->bottom - b->y; b->hasH = 1;
        b->cy = b->y + b->h * 0.5; b->hasCY = 1;
    } else if (b->hasY && b->hasH) {
        b->bottom = b->y + b->h; b->hasBottom = 1;
        b->cy = b->y + b->h * 0.5; b->hasCY = 1;
    } else if (b->hasBottom && b->hasH) {
        b->y = b->bottom - b->h; b->hasY = 1;
        b->cy = b->y + b->h * 0.5; b->hasCY = 1;
    } else if (b->hasCY && b->hasH) {
        b->y = b->cy - b->h * 0.5; b->hasY = 1;
        b->bottom = b->cy + b->h * 0.5; b->hasBottom = 1;
    } else if (b->hasY && !b->hasBottom && b->prefH > 0) {
        b->bottom = b->y + (double)b->prefH; b->hasBottom = 1;
        b->cy = b->y + (double)b->prefH * 0.5; b->hasCY = 1;
    } else if (b->hasCY && !b->hasY && !b->hasBottom && b->prefH > 0) {
        b->y = b->cy - (double)b->prefH * 0.5; b->hasY = 1;
        b->bottom = b->cy + (double)b->prefH * 0.5; b->hasBottom = 1;
    }
}

- (void)_solveLayoutForWidth:(int)W height:(int)H {
    _lastW = W;
    _lastH = H;
    if (_subviewCount == 0 || !_gtkWidget) {
        return;
    }

    _CRLayoutBox *boxes = (_CRLayoutBox *)calloc(_subviewCount, sizeof(_CRLayoutBox));
    if (!boxes) {
        return;
    }

    for (size_t i = 0; i < _subviewCount; i++) {
        NSView *v = (__bridge NSView *)_subviews[i];
        boxes[i].view = v;
        [v _preferredAutoLayoutSizeWidth:&boxes[i].prefW height:&boxes[i].prefH];
    }

    /* Iterative constraint relaxation */
    for (int pass = 0; pass < 8; pass++) {
        for (size_t cIdx = 0; cIdx < _constraintCount; cIdx++) {
            NSLayoutConstraint *c = (__bridge NSLayoutConstraint *)_constraints[cIdx];
            if (!c || !c->_active) {
                continue;
            }
            NSView *v1 = c->_firstView;
            if (!v1) {
                continue;
            }
            _CRLayoutBox *b1 = NULL;
            for (size_t i = 0; i < _subviewCount; i++) {
                if (boxes[i].view == v1) {
                    b1 = &boxes[i];
                    break;
                }
            }
            if (!b1) {
                continue;
            }
            if (!c->_hasSecond) {
                _cr_apply_anchor(b1, c->_firstKind, (double)c->_constant);
            } else {
                NSView *v2 = c->_secondView;
                double val2 = 0.0;
                if (v2 && _cr_eval_anchor(self, W, H, boxes, _subviewCount, v2, c->_secondKind, &val2)) {
                    _cr_apply_anchor(b1, c->_firstKind, val2 + (double)c->_constant);
                }
            }
        }
        for (size_t i = 0; i < _subviewCount; i++) {
            _cr_propagate_box(&boxes[i]);
        }
    }

    BOOL anyChanged = NO;
    for (size_t i = 0; i < _subviewCount; i++) {
        _CRLayoutBox *b = &boxes[i];
        int x = b->hasX ? (int)(b->x + 0.5) : 0;
        int y = b->hasY ? (int)(b->y + 0.5) : 0;
        int w = b->hasW ? (int)(b->w + 0.5) : (b->hasX && b->hasRight ? (int)(b->right - b->x + 0.5) : b->prefW);
        int h = b->hasH ? (int)(b->h + 0.5) : (b->hasY && b->hasBottom ? (int)(b->bottom - b->y + 0.5) : b->prefH);
        if (w < 1) w = 1;
        if (h < 1) h = 1;

        _CRCachedPlacement *cp = &_placements[i];
        if (cp->lastX != x || cp->lastY != y || cp->lastW != w || cp->lastH != h) {
            cp->lastX = x;
            cp->lastY = y;
            cp->lastW = w;
            cp->lastH = h;
            b->view.frame = NSMakeRect((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
            anyChanged = YES;
        }
    }

    free(boxes);

    if (anyChanged && !_idleApplyId) {
        _idleApplyId = g_idle_add(_cr_container_apply_idle_cb, (__bridge void *)self);
    }
}

- (void)_applyPendingPlacements {
    _idleApplyId = 0;
    if (!_gtkWidget) {
        return;
    }
    for (size_t i = 0; i < _subviewCount; i++) {
        NSView *v = (__bridge NSView *)_subviews[i];
        GtkWidget *child = [v _gtkWidget];
        _CRCachedPlacement *cp = &_placements[i];
        if (child && cp->lastW > 0 && cp->lastH > 0) {
            gtk_widget_set_size_request(child, cp->lastW, cp->lastH);
            gtk_layout_move(GTK_LAYOUT(_gtkWidget), child, cp->lastX, cp->lastY);
        }
    }
    gtk_widget_queue_draw(_gtkWidget);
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
    [view _setSuperview:self];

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
    NSSize _minSize;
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

            /* Default Auto Layout contentView */
            _CRAutoLayoutContainerView *defaultContent = [[_CRAutoLayoutContainerView alloc] initWithFrame:contentRect];
            self.contentView = defaultContent;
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

- (NSSize)minSize {
    return _minSize;
}

- (void)setMinSize:(NSSize)minSize {
    _minSize = minSize;
    if (_gtkWindow) {
        GdkGeometry geom;
        geom.min_width = (gint)minSize.width;
        geom.min_height = (gint)minSize.height;
        gtk_window_set_geometry_hints(GTK_WINDOW(_gtkWindow), NULL, &geom, GDK_HINT_MIN_SIZE);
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

- (BOOL)makeFirstResponder:(NSView *)responder {
    if (!responder) {
        return NO;
    }
    GtkWidget *w = [responder _gtkWidget];
    if (w) {
        gtk_widget_grab_focus(w);
        return YES;
    }
    return NO;
}

- (void)close {
    if (_gtkWindow) {
        gtk_widget_destroy(_gtkWindow);
    }
}

@end
