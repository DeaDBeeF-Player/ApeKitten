#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <cairo.h>
#import <gdk-pixbuf/gdk-pixbuf.h>
#import <stdlib.h>

/* --- NSMenu / NSMenuItem (minimal stubs) --- */

@implementation NSMenuItem
@end

@implementation NSMenu

- (instancetype)initWithTitle:(NSString *)title {
    self = [super init];
    if (self) {
        _title = [title copy];
    }
    return self;
}

- (void)addItem:(NSMenuItem *)newItem {
    (void)newItem;
}

- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode {
    NSMenuItem *item = [[NSMenuItem alloc] init];
    item.title = string;
    item.action = selector;
    item.keyEquivalent = charCode;
    return item;
}

@end

/* --- NSCell --- */

@implementation NSCell
@end

/* --- NSTextField (GtkLabel for labels, GtkEntry for editable text fields) --- */

static void _cr_entry_activate_cb(GtkEntry *entry, gpointer user_data) {
    (void)entry;
    NSTextField *field = (__bridge NSTextField *)user_data;
    id target = field.target;
    SEL action = field.action;
    if (target && action) {
        IMP imp = class_getMethodImplementation(object_getClass(target), action);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, action, field);
        }
    }
}

@interface NSTextField () {
@public
    BOOL _isLabel;
    NSCell *_cell;
}
@end

@implementation NSTextField

+ (instancetype)labelWithString:(NSString *)stringValue {
    NSTextField *label = [[self alloc] _initAsLabelWithString:stringValue];
    return label;
}

- (instancetype)_initAsLabelWithString:(NSString *)stringValue {
    _isLabel = YES;
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _cell = [[NSCell alloc] init];
        _editable = NO;
        _selectable = NO;
        if (_gtkWidget && stringValue) {
            gtk_label_set_text(GTK_LABEL(_gtkWidget), [stringValue UTF8String]);
        }
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    _isLabel = NO;
    self = [super initWithFrame:frameRect];
    if (self) {
        _cell = [[NSCell alloc] init];
        _editable = YES;
        _selectable = YES;
        _usesSingleLineMode = YES;
    }
    return self;
}

- (GtkWidget *)_createGtkWidget {
    if (_isLabel) {
        GtkWidget *lbl = gtk_label_new("");
        gtk_label_set_xalign(GTK_LABEL(lbl), 0.0f);
        return lbl;
    }
    GtkWidget *entry = gtk_entry_new();
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_entry_activate_cb), (__bridge void *)self);
    return entry;
}

- (NSCell *)cell {
    return _cell;
}

- (NSString *)stringValue {
    if (!_gtkWidget) {
        return @"";
    }
    const char *text = _isLabel
        ? gtk_label_get_text(GTK_LABEL(_gtkWidget))
        : gtk_entry_get_text(GTK_ENTRY(_gtkWidget));
    return text ? [NSString stringWithUTF8String:text] : @"";
}

- (void)setStringValue:(NSString *)stringValue {
    const char *cstr = stringValue ? [stringValue UTF8String] : "";
    if (!_gtkWidget) {
        return;
    }
    if (_isLabel) {
        gtk_label_set_text(GTK_LABEL(_gtkWidget), cstr);
    } else {
        gtk_entry_set_text(GTK_ENTRY(_gtkWidget), cstr);
    }
}

- (NSString *)placeholderString {
    if (!_gtkWidget || _isLabel) {
        return nil;
    }
    const char *ph = gtk_entry_get_placeholder_text(GTK_ENTRY(_gtkWidget));
    return ph ? [NSString stringWithUTF8String:ph] : nil;
}

- (void)setPlaceholderString:(NSString *)placeholderString {
    if (_gtkWidget && !_isLabel) {
        gtk_entry_set_placeholder_text(GTK_ENTRY(_gtkWidget),
                                       placeholderString ? [placeholderString UTF8String] : NULL);
    }
}

- (void)setEditable:(BOOL)editable {
    _editable = editable;
    if (_gtkWidget && !_isLabel) {
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), editable ? TRUE : FALSE);
    }
}

@end

/* --- NSBox (GtkSeparator for NSBoxSeparator) --- */

@implementation NSBox

- (GtkWidget *)_createGtkWidget {
    return gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 1;
    if (outH) *outH = 2;
}

@end

/* --- NSImage (GdkPixbufLoader) --- */

@interface NSImage () {
@public
    GdkPixbuf *_pixbuf;
    NSSize _size;
}
@end

@implementation NSImage

- (instancetype)initWithData:(NSData *)data {
    if (!data || data.length == 0 || !data.bytes) {
        return nil;
    }
    GdkPixbufLoader *loader = gdk_pixbuf_loader_new();
    if (!loader) {
        return nil;
    }

    GError *err = NULL;
    gboolean ok = gdk_pixbuf_loader_write(loader, (const guchar *)data.bytes, (gsize)data.length, &err);
    if (err) {
        g_error_free(err);
        err = NULL;
    }
    gboolean closed = gdk_pixbuf_loader_close(loader, &err);
    if (err) {
        g_error_free(err);
        err = NULL;
    }

    GdkPixbuf *pb = (ok && closed) ? gdk_pixbuf_loader_get_pixbuf(loader) : NULL;
    if (!pb) {
        g_object_unref(loader);
        return nil;
    }

    self = [super init];
    if (self) {
        _pixbuf = (GdkPixbuf *)g_object_ref(pb);
        _size = NSMakeSize((CGFloat)gdk_pixbuf_get_width(_pixbuf),
                           (CGFloat)gdk_pixbuf_get_height(_pixbuf));
    }
    g_object_unref(loader);
    return self;
}

- (void)dealloc {
    if (_pixbuf) {
        g_object_unref(_pixbuf);
        _pixbuf = NULL;
    }
}

- (NSSize)size {
    return _size;
}

@end

/* --- NSImageView (Cairo-scaled GtkDrawingArea) --- */

static gboolean _cr_imageview_draw_cb(GtkWidget *widget, cairo_t *cr, gpointer user_data) {
    NSImageView *iv = (__bridge NSImageView *)user_data;
    int viewW = gtk_widget_get_allocated_width(widget);
    int viewH = gtk_widget_get_allocated_height(widget);

    /* Subtle dark frame background so image area is cleanly defined */
    cairo_set_source_rgba(cr, 0.12, 0.13, 0.15, 1.0);
    cairo_rectangle(cr, 0, 0, viewW, viewH);
    cairo_fill(cr);

    NSImage *img = iv.image;
    if (!img || !img->_pixbuf || viewW <= 0 || viewH <= 0) {
        return FALSE;
    }

    GdkPixbuf *pb = img->_pixbuf;
    double imgW = (double)gdk_pixbuf_get_width(pb);
    double imgH = (double)gdk_pixbuf_get_height(pb);
    if (imgW <= 0.0 || imgH <= 0.0) {
        return FALSE;
    }

    double scaleX = (double)viewW / imgW;
    double scaleY = (double)viewH / imgH;
    double scale = 1.0;

    switch (iv.imageScaling) {
        case NSImageScaleProportionallyUpOrDown:
            scale = scaleX < scaleY ? scaleX : scaleY;
            break;
        case NSImageScaleProportionallyDown:
            scale = scaleX < scaleY ? scaleX : scaleY;
            if (scale > 1.0) scale = 1.0;
            break;
        case NSImageScaleAxesIndependently:
            cairo_save(cr);
            cairo_scale(cr, scaleX, scaleY);
            gdk_cairo_set_source_pixbuf(cr, pb, 0.0, 0.0);
            cairo_paint(cr);
            cairo_restore(cr);
            return FALSE;
        case NSImageScaleNone:
        default:
            scale = 1.0;
            break;
    }

    double drawW = imgW * scale;
    double drawH = imgH * scale;
    double offsetX = ((double)viewW - drawW) * 0.5;
    double offsetY = ((double)viewH - drawH) * 0.5;

    cairo_save(cr);
    cairo_translate(cr, offsetX, offsetY);
    cairo_scale(cr, scale, scale);
    gdk_cairo_set_source_pixbuf(cr, pb, 0.0, 0.0);
    cairo_paint(cr);
    cairo_restore(cr);
    return FALSE;
}

@implementation NSImageView {
    NSImage *_image;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *area = gtk_drawing_area_new();
    g_signal_connect(area, "draw", G_CALLBACK(_cr_imageview_draw_cb), (__bridge void *)self);
    return area;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 0;
    if (outH) *outH = 0;
}

- (NSImage *)image {
    return _image;
}

- (void)setImage:(NSImage *)image {
    _image = image;
    if (_gtkWidget) {
        gtk_widget_queue_draw(_gtkWidget);
    }
}

@end

/* --- NSProgressIndicator (GtkSpinner) --- */

@implementation NSProgressIndicator {
    BOOL _animating;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *spinner = gtk_spinner_new();
    gtk_widget_set_size_request(spinner, 32, 32);
    gtk_widget_set_no_show_all(spinner, TRUE);
    return spinner;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 32;
    if (outH) *outH = 32;
}

- (void)setDisplayedWhenStopped:(BOOL)displayedWhenStopped {
    _displayedWhenStopped = displayedWhenStopped;
    if (_gtkWidget && !_animating) {
        if (displayedWhenStopped) {
            gtk_widget_show(_gtkWidget);
        } else {
            gtk_widget_hide(_gtkWidget);
        }
    }
}

- (void)startAnimation:(id)sender {
    (void)sender;
    _animating = YES;
    if (_gtkWidget) {
        gtk_widget_show(_gtkWidget);
        gtk_spinner_start(GTK_SPINNER(_gtkWidget));
    }
}

- (void)stopAnimation:(id)sender {
    (void)sender;
    _animating = NO;
    if (_gtkWidget) {
        gtk_spinner_stop(GTK_SPINNER(_gtkWidget));
        if (!_displayedWhenStopped) {
            gtk_widget_hide(_gtkWidget);
        }
    }
}

@end
