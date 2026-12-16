#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <cairo.h>
#import <gdk-pixbuf/gdk-pixbuf.h>
#import <stdlib.h>

/* --- NSCell --- */

@implementation NSCell
@end

/* --- NSTextField (GTK4 GtkLabel / GtkEntry) --- */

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
    BOOL _cellMode;    /* a plain editable field in a table row: edited like AppKit does */
    BOOL _cellEditing;
    BOOL _cellPressReady;
    double _cellPressX;
    double _cellPressY;
    NSString *_cellOriginal; /* the text when editing began, for Escape and for telling whether it changed */
}
- (void)_cellMapped;
- (void)_beginCellEditing;
- (void)_endCellEditing;
- (void)_cancelCellEditing;
@end

/* Table cells (plain fields in a list row) are edited as on macOS: a click on the text of a row that was already
   selected, or Return on the selected row, starts editing; Return, Escape or leaving the field ends it. Before
   that the field is inert text and a click just selects the row. */
static GtkWidget *_cr_cell_row(GtkWidget *w) {
    for (GtkWidget *p = w; p; p = gtk_widget_get_parent(p)) {
        if (GTK_IS_LIST_BOX_ROW(p)) return p;
    }
    return NULL;
}

static void _cr_entry_set_delegate_interactive(GtkWidget *entry, gboolean interactive) {
    if (!entry || !GTK_IS_EDITABLE(entry)) return;
    GtkEditable *del = gtk_editable_get_delegate(GTK_EDITABLE(entry));
    if (del && GTK_IS_WIDGET(del)) {
        gtk_widget_set_can_target(GTK_WIDGET(del), interactive);
        gtk_widget_set_can_focus(GTK_WIDGET(del), interactive);
    }
}

static gboolean _cr_cell_begin_edit_idle_cb(gpointer ud) {
    NSTextField *field = (__bridge_transfer NSTextField *)ud;
    if (field->_cellMode && !field->_cellEditing) {
        GtkWidget *w = [field _gtkWidget];
        GtkWidget *row = w ? _cr_cell_row(w) : NULL;
        if (row && gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
            [field _beginCellEditing];
        }
    }
    return G_SOURCE_REMOVE;
}

static gboolean _cr_cell_event_cb(GtkEventControllerLegacy *c, GdkEvent *ev, gpointer ud) {
    (void)c;
    NSTextField *field = (__bridge NSTextField *)ud;
    GdkEventType type = gdk_event_get_event_type(ev);
    if (type == GDK_BUTTON_PRESS) {
        field->_cellPressReady = NO;
        if (!field->_cellMode || field->_cellEditing) return FALSE;
        if (gdk_button_event_get_button(ev) != GDK_BUTTON_PRIMARY) return FALSE;
        GdkModifierType state = gdk_event_get_modifier_state(ev);
        if (state & (GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_META_MASK)) return FALSE;
        GtkWidget *row = _cr_cell_row([field _gtkWidget]);
        /* capture phase: the list has not yet changed the selection for this click */
        if (row && gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
            double x = 0, y = 0;
            gdk_event_get_position(ev, &x, &y);
            field->_cellPressReady = YES;
            field->_cellPressX = x;
            field->_cellPressY = y;
        }
        return FALSE;
    }
    if (type == GDK_BUTTON_RELEASE) {
        if (!field->_cellPressReady) return FALSE;
        field->_cellPressReady = NO;
        if (!field->_cellMode || field->_cellEditing) return FALSE;
        if (gdk_button_event_get_button(ev) != GDK_BUTTON_PRIMARY) return FALSE;
        GtkWidget *w = [field _gtkWidget];
        double x = 0, y = 0;
        gdk_event_get_position(ev, &x, &y);
        if (!w || gtk_drag_check_threshold(w, (int)field->_cellPressX, (int)field->_cellPressY, (int)x, (int)y)) {
            return FALSE;
        }
        g_idle_add(_cr_cell_begin_edit_idle_cb, (__bridge_retained void *)field);
        return FALSE;
    }
    return FALSE;
}

static void _cr_cell_focus_leave_cb(GtkEventControllerFocus *c, gpointer ud) {
    (void)c;
    NSTextField *field = (__bridge NSTextField *)ud;
    [field _endCellEditing];
    if (!field.window) [field resignFirstResponder];
}

/* the field became the first responder (a subclass may record keys from now on) */
static void _cr_field_focus_enter_cb(GtkEventControllerFocus *c, gpointer ud) {
    (void)c;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (!field.window) [field becomeFirstResponder];
}

static void _cr_cell_activate_cb(GtkEntry *e, gpointer ud) {
    (void)e;
    NSTextField *field = (__bridge NSTextField *)ud;
    /* Return already sent the action (the other "activate" handler): the end of editing has nothing left to send */
    if (field->_cellEditing) field->_cellOriginal = [field stringValue];
    [field _endCellEditing];
}

static gboolean _cr_cell_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode; (void)state;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (field->_cellEditing && keyval == GDK_KEY_Escape) {
        [field _cancelCellEditing];
        return TRUE;
    }
    return FALSE;
}

static void _cr_cell_map_cb(GtkWidget *w, gpointer ud) {
    (void)w;
    [(__bridge NSTextField *)ud _cellMapped];
}

static void _cr_cell_unmap_cb(GtkWidget *w, gpointer ud) {
    (void)w;
    NSTextField *field = (__bridge NSTextField *)ud;
    if (field->_cellEditing) [field _endCellEditing];
}

static gboolean _cr_cell_sel_check_cb(gpointer ud) {
    GtkListBox *box = GTK_LIST_BOX(ud);
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(box), "cr-editing-cell");
    if (editing && editing->_cellEditing) {
        GtkWidget *row = _cr_cell_row([editing _gtkWidget]);
        if (!row || !gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(row))) {
            [editing _endCellEditing];
        }
    }
    g_object_unref(box);
    return G_SOURCE_REMOVE;
}

static void _cr_cell_list_sel_cb(GtkListBox *box, gpointer ud) {
    (void)ud;
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(box), "cr-editing-cell");
    if (!editing || !editing->_cellEditing) return;
    /* Defer until after _cr_selection_fix_cb restores single-click selection in multi-select lists. */
    g_idle_add(_cr_cell_sel_check_cb, g_object_ref(box));
}

static void _cr_cell_root_pressed_cb(GtkGestureClick *g, int n, double x, double y, gpointer ud) {
    (void)g; (void)n;
    GtkWidget *root = GTK_WIDGET(ud);
    NSTextField *editing = (__bridge NSTextField *)g_object_get_data(G_OBJECT(root), "cr-editing-cell");
    if (!editing || !editing->_cellEditing) return;
    GtkWidget *fw = [editing _gtkWidget];
    GtkWidget *picked = gtk_widget_pick(root, x, y, GTK_PICK_DEFAULT);
    if (fw && picked && (picked == fw || gtk_widget_is_ancestor(picked, fw))) return;
    [editing _endCellEditing];
}

static GtkWidget *_cr_cell_find_field(GtkWidget *w) {
    if (g_object_get_data(G_OBJECT(w), "cr-cell-field")) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *f = _cr_cell_find_field(c);
        if (f) return f;
    }
    return NULL;
}

/* Return on a selected row of a list edits its first text cell */
static gboolean _cr_cell_list_key_cb(GtkEventControllerKey *c, guint keyval, guint keycode, GdkModifierType state, gpointer ud) {
    (void)c; (void)keycode; (void)state;
    GtkListBox *box = GTK_LIST_BOX(ud);
    if (keyval != GDK_KEY_Return && keyval != GDK_KEY_KP_Enter) return FALSE;
    GtkWidget *focus = gtk_root_get_focus(gtk_widget_get_root(GTK_WIDGET(box)));
    if (focus && GTK_IS_EDITABLE(focus) && gtk_editable_get_editable(GTK_EDITABLE(focus))) return FALSE; /* editing */
    GtkListBoxRow *row = gtk_list_box_get_selected_row(box);
    GtkWidget *f = row ? _cr_cell_find_field(GTK_WIDGET(row)) : NULL;
    if (!f) return FALSE;
    NSTextField *field = (__bridge NSTextField *)g_object_get_data(G_OBJECT(f), "cr-cell-field");
    [field _beginCellEditing];
    return TRUE;
}

@implementation NSTextField

+ (instancetype)labelWithString:(NSString *)stringValue {
    return [[self alloc] _initAsLabelWithString:stringValue];
}

+ (instancetype)wrappingLabelWithString:(NSString *)stringValue {
    NSTextField *lbl = [self labelWithString:stringValue];
    lbl.usesSingleLineMode = NO;
    if (lbl->_gtkWidget && lbl->_isLabel) {
        gtk_label_set_wrap(GTK_LABEL(lbl->_gtkWidget), TRUE);
    }
    return lbl;
}

+ (instancetype)textFieldWithString:(NSString *)stringValue {
    NSTextField *tf = [[self alloc] initWithFrame:NSZeroRect];
    if (stringValue) tf.stringValue = stringValue;
    return tf;
}

- (instancetype)_initAsLabelWithString:(NSString *)stringValue {
    _isLabel = YES;
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.cell = [[NSCell alloc] init];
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
        self.cell = [[NSCell alloc] init];
        _editable = YES;
        _selectable = YES;
        _bezeled = YES; /* AppKit's default for a text field */
        _drawsBackground = YES; /* AppKit's default for a text field */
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
    g_signal_connect(entry, "activate", G_CALLBACK(_cr_cell_activate_cb), (__bridge void *)self);
    g_signal_connect(entry, "map", G_CALLBACK(_cr_cell_map_cb), (__bridge void *)self);
    g_signal_connect(entry, "unmap", G_CALLBACK(_cr_cell_unmap_cb), (__bridge void *)self);
    GtkEventController *click = gtk_event_controller_legacy_new();
    gtk_event_controller_set_propagation_phase(click, GTK_PHASE_CAPTURE);
    g_signal_connect(click, "event", G_CALLBACK(_cr_cell_event_cb), (__bridge void *)self);
    gtk_widget_add_controller(entry, click);
    GtkEventController *focus = gtk_event_controller_focus_new();
    g_signal_connect(focus, "leave", G_CALLBACK(_cr_cell_focus_leave_cb), (__bridge void *)self);
    g_signal_connect(focus, "enter", G_CALLBACK(_cr_field_focus_enter_cb), (__bridge void *)self);
    gtk_widget_add_controller(entry, focus);
    GtkEventController *keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_cell_key_cb), (__bridge void *)self);
    gtk_widget_add_controller(entry, keys);
    return entry;
}

- (void)_cellMapped {
    if (_isLabel || !_gtkWidget) return;
    BOOL plain = !_bordered && (!_bezeled || !_drawsBackground);
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    BOOL cell = plain && _editable && row && list && GTK_IS_LIST_BOX(list);
    if (plain && !_editable && row && list && GTK_IS_LIST_BOX(list)) {
        /* Selectable text in a table row cannot be clicked into (no caret, no focus): the click selects the row */
        gtk_widget_set_can_focus(_gtkWidget, FALSE);
        gtk_widget_set_can_target(_gtkWidget, FALSE);
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), FALSE);
        _cr_entry_set_delegate_interactive(_gtkWidget, FALSE);
        return;
    }
    if (cell == _cellMode) return;
    _cellMode = cell;
    if (!cell) {
        _cellEditing = NO;
        _cellPressReady = NO;
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), _editable ? TRUE : FALSE);
        gtk_widget_set_can_focus(_gtkWidget, TRUE);
        _cr_entry_set_delegate_interactive(_gtkWidget, TRUE);
        return;
    }
    g_object_set_data(G_OBJECT(_gtkWidget), "cr-cell-field", (__bridge void *)self);
    if (!g_object_get_data(G_OBJECT(list), "cr-cell-keys")) {
        g_object_set_data(G_OBJECT(list), "cr-cell-keys", GINT_TO_POINTER(1));
        GtkEventController *keys = gtk_event_controller_key_new();
        gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
        g_signal_connect(keys, "key-pressed", G_CALLBACK(_cr_cell_list_key_cb), list);
        gtk_widget_add_controller(list, keys);
        g_signal_connect(list, "selected-rows-changed", G_CALLBACK(_cr_cell_list_sel_cb), NULL);
    }
    [self _endCellEditing];
}

- (void)_beginCellEditing {
    if (!_cellMode || _cellEditing || !_gtkWidget) return;
    GtkWidget *root = GTK_WIDGET(gtk_widget_get_root(_gtkWidget));
    if (root) {
        NSTextField *prev = (__bridge NSTextField *)g_object_get_data(G_OBJECT(root), "cr-editing-cell");
        if (prev && prev != self && prev->_cellEditing) [prev _endCellEditing];
        if (!g_object_get_data(G_OBJECT(root), "cr-cell-click-away")) {
            g_object_set_data(G_OBJECT(root), "cr-cell-click-away", GINT_TO_POINTER(1));
            GtkGesture *click = gtk_gesture_click_new();
            gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click), GTK_PHASE_CAPTURE);
            g_signal_connect(click, "pressed", G_CALLBACK(_cr_cell_root_pressed_cb), root);
            gtk_widget_add_controller(root, GTK_EVENT_CONTROLLER(click));
        }
        g_object_set_data(G_OBJECT(root), "cr-editing-cell", (__bridge void *)self);
    }
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    if (list && GTK_IS_LIST_BOX(list)) {
        g_object_set_data(G_OBJECT(list), "cr-editing-cell", (__bridge void *)self);
    }
    _cellEditing = YES;
    _cellPressReady = NO;
    _cellOriginal = [self stringValue];
    gtk_widget_add_css_class(_gtkWidget, "cr-cell-editing");
    gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), TRUE);
    gtk_widget_set_can_focus(_gtkWidget, TRUE);
    _cr_entry_set_delegate_interactive(_gtkWidget, TRUE);
    gtk_widget_grab_focus(_gtkWidget);
    gtk_editable_select_region(GTK_EDITABLE(_gtkWidget), 0, -1);
}

/* Return and leaving the field end editing and send the action when the text changed; Escape puts the old text back */
- (void)_endCellEditing {
    if (!_cellMode || !_gtkWidget) return;
    BOOL wasEditing = _cellEditing;
    _cellEditing = NO;
    _cellPressReady = NO;
    GtkWidget *root = GTK_WIDGET(gtk_widget_get_root(_gtkWidget));
    if (root && g_object_get_data(G_OBJECT(root), "cr-editing-cell") == (__bridge void *)self) {
        g_object_set_data(G_OBJECT(root), "cr-editing-cell", NULL);
    }
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    if (list && GTK_IS_LIST_BOX(list) && g_object_get_data(G_OBJECT(list), "cr-editing-cell") == (__bridge void *)self) {
        g_object_set_data(G_OBJECT(list), "cr-editing-cell", NULL);
    }
    gtk_widget_remove_css_class(_gtkWidget, "cr-cell-editing");
    gtk_editable_select_region(GTK_EDITABLE(_gtkWidget), 0, 0);
    gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), FALSE);
    gtk_widget_set_can_focus(_gtkWidget, FALSE);
    _cr_entry_set_delegate_interactive(_gtkWidget, FALSE);
    if (wasEditing && root && GTK_IS_WINDOW(root)) {
        GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(root));
        if (focus && (focus == _gtkWidget || gtk_widget_is_ancestor(focus, _gtkWidget))) {
            gtk_window_set_focus(GTK_WINDOW(root), NULL);
        }
        [self resignFirstResponder];
    }
    if (wasEditing && ![[self stringValue] isEqualToString:_cellOriginal ?: @""]) {
        id target = self.target;
        SEL action = self.action;
        if (target && action) {
            [NSApp sendAction:action to:target from:self];
        }
    }
    _cellOriginal = nil;
}

- (void)_cancelCellEditing {
    if (_cellEditing && _cellOriginal) {
        [self setStringValue:_cellOriginal];
    }
    [self _endCellEditing];
}

- (void)dealloc {
    if (_gtkWidget) {
        if (g_object_get_data(G_OBJECT(_gtkWidget), "cr-cell-field") == (__bridge void *)self) {
            g_object_set_data(G_OBJECT(_gtkWidget), "cr-cell-field", NULL);
        }
        GtkWidget *root = GTK_WIDGET(gtk_widget_get_root(_gtkWidget));
        if (root && g_object_get_data(G_OBJECT(root), "cr-editing-cell") == (__bridge void *)self) {
            g_object_set_data(G_OBJECT(root), "cr-editing-cell", NULL);
        }
        GtkWidget *row = _cr_cell_row(_gtkWidget);
        GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
        if (list && GTK_IS_LIST_BOX(list) && g_object_get_data(G_OBJECT(list), "cr-editing-cell") == (__bridge void *)self) {
            g_object_set_data(G_OBJECT(list), "cr-editing-cell", NULL);
        }
    }
}

- (NSString *)stringValue {
    if (!_gtkWidget) return @"";
    const char *text = _isLabel
        ? gtk_label_get_text(GTK_LABEL(_gtkWidget))
        : gtk_editable_get_text(GTK_EDITABLE(_gtkWidget));
    return text ? [NSString stringWithUTF8String:text] : @"";
}

- (void)setStringValue:(NSString *)stringValue {
    const char *cstr = stringValue ? [stringValue UTF8String] : "";
    if (!_gtkWidget) return;
    if (_isLabel) {
        gtk_label_set_text(GTK_LABEL(_gtkWidget), cstr);
    } else {
        gtk_editable_set_text(GTK_EDITABLE(_gtkWidget), cstr);
    }
}

/* An entry wants about 20 characters of width by itself, which a width constraint could only make larger.
   With a width of its own the entry is as wide as asked, no more. */
- (void)_applyRequestedSizeWidth:(int)w height:(int)h {
    [super _applyRequestedSizeWidth:w height:h];
    if (_gtkWidget && !_isLabel && w > 0) {
        gtk_editable_set_width_chars(GTK_EDITABLE(_gtkWidget), 1);
        gtk_editable_set_max_width_chars(GTK_EDITABLE(_gtkWidget), 1);
    }
}

/* When allowed to compress horizontally, let an editable entry shrink below GTK's default ~20-char minimum
   while keeping a normal natural width. */
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    [super setContentCompressionResistancePriority:priority forOrientation:orientation];
    if (_gtkWidget && !_isLabel && orientation == NSLayoutConstraintOrientationHorizontal
        && priority < NSLayoutPriorityDefaultHigh) {
        int reqW = 0, reqH = 0;
        [self _requestedSizeWidth:&reqW height:&reqH];
        if (reqW <= 0) {
            gtk_editable_set_width_chars(GTK_EDITABLE(_gtkWidget), 4);
            gtk_editable_set_max_width_chars(GTK_EDITABLE(_gtkWidget), 20);
        }
    }
}

/* The numeric values of a text field are its text (AppKit has a number formatter do that; without one the
   number is written the way %g does, so 3.0 shows as "3" and 0.25 as "0.25"). */
- (double)doubleValue {
    return [[self stringValue] doubleValue];
}

- (void)setDoubleValue:(double)doubleValue {
    NSFormatter *formatter = self.formatter ?: self.cell.formatter;
    if (formatter) {
        [self setStringValue:[formatter stringForObjectValue:@(doubleValue)]];
        return;
    }
    char buf[64];
    snprintf(buf, sizeof(buf), "%g", doubleValue);
    [self setStringValue:[NSString stringWithUTF8String:buf]];
}

- (NSString *)placeholderString {
    if (!_gtkWidget || _isLabel) return nil;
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
        gtk_editable_set_editable(GTK_EDITABLE(_gtkWidget), (editable && !(_cellMode && !_cellEditing)) ? TRUE : FALSE);
    }
    [self _updateEntryLook];
}

/* A field with neither bezel nor border is how programs make a label out of an NSTextField. It is backed by a
   GtkEntry, so take away what makes it look like one (frame, background, padding), and the focus when it can
   neither be edited nor selected. */
- (void)_updateEntryLook {
    if (!_gtkWidget || _isLabel) return;
    /* neither bezel nor border, or (the table cell idiom) no border and no background */
    BOOL plain = (!_bezeled && !_bordered) || (!_bordered && !_drawsBackground);
    if (plain) {
        gtk_widget_add_css_class(_gtkWidget, "cr-plain-field");
    } else {
        gtk_widget_remove_css_class(_gtkWidget, "cr-plain-field");
    }
    GtkWidget *row = _cr_cell_row(_gtkWidget);
    GtkWidget *list = row ? gtk_widget_get_parent(row) : NULL;
    BOOL tableReadOnly = plain && !_editable && row && list && GTK_IS_LIST_BOX(list);
    BOOL inert = (plain && !_editable && !_selectable) || tableReadOnly;
    BOOL nonEditingCell = _cellMode && !_cellEditing;
    gtk_widget_set_can_focus(_gtkWidget, (inert || nonEditingCell) ? FALSE : TRUE);
    gtk_widget_set_can_target(_gtkWidget, inert ? FALSE : TRUE);
    _cr_entry_set_delegate_interactive(_gtkWidget, (inert || nonEditingCell) ? FALSE : TRUE);
}

- (void)setBezeled:(BOOL)bezeled { _bezeled = bezeled; [self _updateEntryLook]; }
- (void)setBordered:(BOOL)bordered { _bordered = bordered; [self _updateEntryLook]; }
- (void)setSelectable:(BOOL)selectable { _selectable = selectable; [self _updateEntryLook]; }
- (void)setDrawsBackground:(BOOL)drawsBackground { _drawsBackground = drawsBackground; [self _updateEntryLook]; }

- (void)setAlignment:(NSTextAlignment)alignment {
    [super setAlignment:alignment];
    float x = alignment == NSTextAlignmentCenter ? 0.5f : (alignment == NSTextAlignmentRight ? 1.0f : 0.0f);
    if (!_gtkWidget) return;
    if (_isLabel) {
        gtk_label_set_xalign(GTK_LABEL(_gtkWidget), x);
    } else {
        gtk_editable_set_alignment(GTK_EDITABLE(_gtkWidget), x);
    }
}

@end

/* --- NSBox (GTK4 GtkSeparator) --- */

@implementation NSBox

/* Until the program sets one, a box's border is the text colour: programs draw their dividers with it, faded */
- (NSColor *)borderColor {
    return _borderColor ?: [NSColor labelColor];
}

- (GtkWidget *)_createGtkWidget {
    return gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 1;
    if (outH) *outH = 2;
}

@end

/* --- NSImage (GdkPixbufLoader -> Cairo ARGB32 surface for GTK4) --- */

static cairo_surface_t *_cr_pixbuf_to_cairo_surface(GdkPixbuf *pb) {
    int w = gdk_pixbuf_get_width(pb);
    int h = gdk_pixbuf_get_height(pb);
    int nchan = gdk_pixbuf_get_n_channels(pb);
    int rowstride = gdk_pixbuf_get_rowstride(pb);
    const guchar *pixels = gdk_pixbuf_get_pixels(pb);

    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    unsigned char *dst = cairo_image_surface_get_data(surf);
    int dstStride = cairo_image_surface_get_stride(surf);

    for (int y = 0; y < h; y++) {
        const guchar *srcRow = pixels + y * rowstride;
        uint32_t *dstRow = (uint32_t *)(dst + y * dstStride);
        for (int x = 0; x < w; x++) {
            unsigned int r = srcRow[x * nchan + 0];
            unsigned int g = srcRow[x * nchan + 1];
            unsigned int b = srcRow[x * nchan + 2];
            unsigned int a = (nchan >= 4) ? srcRow[x * nchan + 3] : 255U;
            /* Cairo ARGB32 uses premultiplied alpha */
            r = (r * a + 127U) / 255U;
            g = (g * a + 127U) / 255U;
            b = (b * a + 127U) / 255U;
            dstRow[x] = (a << 24) | (r << 16) | (g << 8) | b;
        }
    }
    cairo_surface_mark_dirty(surf);
    return surf;
}

@interface NSImage () {
@public
    cairo_surface_t *_surface;
    NSSize _size;
}
@end

static void _cr_tint_surface(cairo_surface_t *surf, NSColor *color);
static void _cr_register_tinted(NSImage *img);

@implementation NSImage

- (instancetype)initWithSize:(NSSize)size {
    self = [super init];
    if (self) {
        _size = size;
        int w = (int)size.width;
        int h = (int)size.height;
        if (w > 0 && h > 0) {
            _surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
        }
    }
    return self;
}

/* The generic folder icon (the file type icon of a folder): a red folder, as macOS draws it */
+ (NSImage *)_genericFolderIcon {
    static NSImage *icon;
    if (icon) return icon;
    const int W = 56, H = 56; /* 2x of 28 points */
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(28, 28)];
    cairo_surface_destroy(img->_surface);
    img->_surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, W, H);
    cairo_t *cr = cairo_create(img->_surface);
    /* the back with its tab, then the front: both rounded */
    double r = 5.0;
    cairo_set_source_rgb(cr, 0.80, 0.22, 0.20);
    cairo_new_sub_path(cr);
    cairo_arc(cr, 6 + r, 8 + r, r, M_PI, 1.5 * M_PI);
    cairo_arc(cr, 24 - r, 8 + r, r, 1.5 * M_PI, 2 * M_PI);
    cairo_line_to(cr, 24, 12);
    cairo_line_to(cr, 50 - r, 12);
    cairo_arc(cr, 50 - r, 12 + r, r, 1.5 * M_PI, 2 * M_PI);
    cairo_line_to(cr, 50, 46 - r);
    cairo_arc(cr, 50 - r, 46 - r, r, 0, 0.5 * M_PI);
    cairo_arc(cr, 6 + r, 46 - r, r, 0.5 * M_PI, M_PI);
    cairo_close_path(cr);
    cairo_fill(cr);
    cairo_pattern_t *grad = cairo_pattern_create_linear(0, 18, 0, 46);
    cairo_pattern_add_color_stop_rgb(grad, 0, 0.95, 0.38, 0.34);
    cairo_pattern_add_color_stop_rgb(grad, 1, 0.85, 0.24, 0.22);
    cairo_set_source(cr, grad);
    cairo_new_sub_path(cr);
    cairo_arc(cr, 6 + r, 18 + r, r, M_PI, 1.5 * M_PI);
    cairo_arc(cr, 50 - r, 18 + r, r, 1.5 * M_PI, 2 * M_PI);
    cairo_arc(cr, 50 - r, 46 - r, r, 0, 0.5 * M_PI);
    cairo_arc(cr, 6 + r, 46 - r, r, 0.5 * M_PI, M_PI);
    cairo_close_path(cr);
    cairo_fill(cr);
    cairo_pattern_destroy(grad);
    cairo_destroy(cr);
    cairo_surface_flush(img->_surface);
    icon = img;
    return icon;
}

- (instancetype)initWithContentsOfFile:(NSString *)fileName {
    NSData *d = fileName ? [NSData dataWithContentsOfFile:fileName] : nil;
    return d ? [self initWithData:d] : nil;
}

- (instancetype)initByReferencingFile:(NSString *)fileName {
    return [self initWithContentsOfFile:fileName];
}

- (instancetype)initWithData:(NSData *)data {
    if (!data || data.length == 0 || !data.bytes) return nil;
    GdkPixbufLoader *loader = gdk_pixbuf_loader_new();
    if (!loader) return nil;

    GError *err = NULL;
    gboolean ok = gdk_pixbuf_loader_write(loader, (const guchar *)data.bytes, (gsize)data.length, &err);
    if (err) { g_error_free(err); err = NULL; }
    gboolean closed = gdk_pixbuf_loader_close(loader, &err);
    if (err) { g_error_free(err); err = NULL; }

    GdkPixbuf *pb = (ok && closed) ? gdk_pixbuf_loader_get_pixbuf(loader) : NULL;
    if (!pb) {
        g_object_unref(loader);
        return nil;
    }

    self = [super init];
    if (self) {
        _surface = _cr_pixbuf_to_cairo_surface(pb);
        _size = NSMakeSize((CGFloat)gdk_pixbuf_get_width(pb), (CGFloat)gdk_pixbuf_get_height(pb));
    }
    g_object_unref(loader);
    return self;
}

- (void)dealloc {
    if (_surface) {
        cairo_surface_destroy(_surface);
        _surface = NULL;
    }
}

- (NSSize)size { return _size; }
- (void)setSize:(NSSize)size { _size = size; }

- (void)lockFocus {
    if (!_surface && _size.width > 0 && _size.height > 0) {
        _surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)_size.width, (int)_size.height);
    }
    if (_surface) {
        cairo_t *cr = cairo_create(_surface);
        _CRGraphicsContextPushCairo(cr, _size.height, NO);
    }
}

- (void)lockFocusFlipped:(BOOL)flipped {
    (void)flipped;
    [self lockFocus];
}

- (void)unlockFocus {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    cairo_t *cr = ctx ? (cairo_t *)ctx.CGContext : NULL;
    _CRGraphicsContextPop();
    if (cr) cairo_destroy(cr);
    if (_surface) {
        cairo_surface_flush(_surface);
        if (_template) {
            _cr_tint_surface(_surface, [NSColor labelColor]);
            _cr_register_tinted(self);
        }
    }
}

- (void)addRepresentation:(id)imageRep {
    (void)imageRep;
}

- (void)drawInRect:(NSRect)rect {
    [self drawInRect:rect fromRect:NSZeroRect operation:2 fraction:1.0];
}

- (void)drawAtPoint:(NSPoint)point
           fromRect:(NSRect)fromRect
          operation:(NSUInteger)op
           fraction:(CGFloat)delta {
    [self drawInRect:NSMakeRect(point.x, point.y, _size.width, _size.height)
            fromRect:fromRect
           operation:op
            fraction:delta];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta
    respectFlipped:(BOOL)respectContextIsFlipped
             hints:(NSDictionary *)hints {
    (void)respectContextIsFlipped;
    (void)hints;
    [self drawInRect:dstSpacePortionRect fromRect:srcSpacePortionRect operation:op fraction:delta];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta {
    (void)srcSpacePortionRect;
    (void)op;
    if (!_surface) return;
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    if (!ctx) return;
    CGContextRef cg = ctx.CGContext;
    if (!cg) return;
    (void)delta;
    CGContextSaveGState(cg);
    CGContextDrawImage(cg, dstSpacePortionRect, (CGImageRef)_surface);
    CGContextRestoreGState(cg);
}

/* Makes every pixel of a template image the given colour, keeping its alpha (what AppKit does when it draws one) */
static void _cr_tint_surface(cairo_surface_t *surf, NSColor *color) {
    if (!surf || cairo_surface_get_type(surf) != CAIRO_SURFACE_TYPE_IMAGE) return;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    cairo_surface_flush(surf);
    int w = cairo_image_surface_get_width(surf), h = cairo_image_surface_get_height(surf);
    int stride = cairo_image_surface_get_stride(surf);
    unsigned char *data = cairo_image_surface_get_data(surf);
    for (int y = 0; y < h; y++) {
        uint32_t *row = (uint32_t *)(data + y * stride);
        for (int x = 0; x < w; x++) {
            unsigned int alpha = row[x] >> 24;
            /* premultiplied */
            row[x] = (alpha << 24) | ((unsigned int)(r * alpha + 0.5) << 16) | ((unsigned int)(g * alpha + 0.5) << 8)
                   | (unsigned int)(b * alpha + 0.5);
        }
    }
    cairo_surface_mark_dirty(surf);
}

/* Template pictures that were tinted with the label colour, repainted when the theme changes */
static NSMutableArray<NSImage *> *g_tintedImages;

static void _cr_register_tinted(NSImage *img) {
    if (!img) return;
    if (!g_tintedImages) g_tintedImages = [NSMutableArray array];
    if (![g_tintedImages containsObject:img]) {
        [g_tintedImages addObject:img];
    }
}

- (void)setTemplate:(BOOL)flag {
    _template = flag;
    if (flag) {
        if (_surface) {
            _cr_tint_surface(_surface, [NSColor labelColor]);
        }
        _cr_register_tinted(self);
    }
}

void _CRRetintTemplateImages(void) {
    NSColor *label = [NSColor labelColor];
    for (NSImage *img in g_tintedImages) {
        _cr_tint_surface(img->_surface, label);
    }
}

/* The picture files of the program, which are PNGs: "name@2x.png" (twice the pixels of the size in points) or
   "name.png", found in the resource directories. A name may carry ".pdf" or ".png", as AppKit allows no extension
   for some and programs have PDFs for others; PDFs are converted to PNGs when the program is built. */
static NSImage *_cr_load_named_image(NSString *name) {
    NSString *base = name;
    if ([base hasSuffix:@".pdf"] || [base hasSuffix:@".png"]) base = [base substringToIndex:base.length - 4];
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *path = [bundle pathForResource:[base stringByAppendingString:@"@2x"] ofType:@"png"];
    CGFloat scale = 2.0;
    if (!path) {
        path = [bundle pathForResource:base ofType:@"png"];
        scale = 1.0;
    }
    if (!path) return nil;
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
    if (!img) return nil;
    img.size = NSMakeSize(img.size.width / scale, img.size.height / scale);
    if ([base hasSuffix:@"Template"]) {
        img.template = YES;
    }
    return img;
}

/* The simple pictures AppKit has built in, drawn with cairo on a 16 pt image of twice the pixels, in the label
   colour. Names without a drawing here give nothing (and a dot, see imageNamed:). */
static NSImage *_cr_builtin_image(NSString *name) {
    int kind = 0;
    if ([name isEqualToString:@"NSAddTemplate"]) kind = 1;
    else if ([name isEqualToString:@"NSRemoveTemplate"]) kind = 2;
    else if ([name isEqualToString:@"NSStopProgressTemplate"]) kind = 3;
    else if ([name isEqualToString:@"NSListViewTemplate"]) kind = 4;
    else if ([name isEqualToString:@"NSActionTemplate"]) kind = 5;
    else if ([name isEqualToString:@"NSMultipleDocuments"]) kind = 6;
    else if ([name isEqualToString:@"NSCaution"]) kind = 7;
    if (!kind) return nil;

    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(32, 32)];
    if (!img->_surface) return nil;
    cairo_t *cr = cairo_create(img->_surface);
    cairo_set_line_width(cr, 2.4);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    switch (kind) {
        case 1: /* + */
            cairo_move_to(cr, 8, 16); cairo_line_to(cr, 24, 16);
            cairo_move_to(cr, 16, 8); cairo_line_to(cr, 16, 24);
            cairo_stroke(cr);
            break;
        case 2: /* - */
            cairo_move_to(cr, 8, 16); cairo_line_to(cr, 24, 16);
            cairo_stroke(cr);
            break;
        case 3: /* x in a circle */
            cairo_arc(cr, 16, 16, 11, 0, 6.2832);
            cairo_stroke(cr);
            cairo_move_to(cr, 11.5, 11.5); cairo_line_to(cr, 20.5, 20.5);
            cairo_move_to(cr, 20.5, 11.5); cairo_line_to(cr, 11.5, 20.5);
            cairo_stroke(cr);
            break;
        case 4: /* list */
            for (int i = 0; i < 3; i++) {
                cairo_arc(cr, 8, 9 + i * 7, 1.4, 0, 6.2832); cairo_fill(cr);
                cairo_move_to(cr, 13, 9 + i * 7); cairo_line_to(cr, 25, 9 + i * 7);
                cairo_stroke(cr);
            }
            break;
        case 5: { /* a gear: a body with 8 trapezoid teeth and a hole */
            const int teeth = 8;
            const double rOuter = 13.0, rRoot = 9.6, rHole = 4.3;
            const double pitch = 6.2832 / teeth;
            for (int i = 0; i < teeth; i++) {
                double a = i * pitch;
                /* root, tooth flank up, tooth top, tooth flank down; the tooth top is 40% of the pitch */
                double pts[4][2] = {
                    { a - pitch * 0.30, rRoot }, { a - pitch * 0.18, rOuter }, { a + pitch * 0.18, rOuter }, { a + pitch * 0.30, rRoot },
                };
                for (int k = 0; k < 4; k++) {
                    double x = 16 + pts[k][1] * __builtin_cos(pts[k][0]);
                    double y = 16 + pts[k][1] * __builtin_sin(pts[k][0]);
                    if (i == 0 && k == 0) cairo_move_to(cr, x, y); else cairo_line_to(cr, x, y);
                }
            }
            cairo_close_path(cr);
            cairo_new_sub_path(cr);
            cairo_arc(cr, 16, 16, rHole, 0, 6.2832);
            cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
            cairo_fill(cr);
            break;
        }
        case 6: /* two sheets */
            cairo_set_line_width(cr, 2.0);
            cairo_rectangle(cr, 6, 9, 14, 17); cairo_stroke(cr);
            cairo_rectangle(cr, 12, 5, 14, 17); cairo_stroke(cr);
            break;
        case 7: /* a warning triangle */
            cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
            cairo_move_to(cr, 16, 5); cairo_line_to(cr, 28, 26); cairo_line_to(cr, 4, 26); cairo_close_path(cr);
            cairo_stroke(cr);
            cairo_move_to(cr, 16, 12); cairo_line_to(cr, 16, 19); cairo_stroke(cr);
            cairo_arc(cr, 16, 22.5, 1.3, 0, 6.2832); cairo_fill(cr);
            break;
    }
    cairo_destroy(cr);
    img.size = NSMakeSize(16, 16);
    img.template = YES;
    return img;
}

+ (NSImage *)imageNamed:(NSString *)name {
    if (!name || name.length == 0) return nil;
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSImage *cached = cache[name];
    if (cached) return cached;
    NSImage *loaded = _cr_load_named_image(name) ?: _cr_builtin_image(name);
    if (loaded) {
        cache[name] = loaded;
        return loaded;
    }
    /* No file for it: a dot, so there is something to see and to click */
    NSImage *dot = [self imageWithSize:NSMakeSize(16, 16)
                               flipped:NO
                        drawingHandler:^BOOL(NSRect dstRect) {
        (void)dstRect;
        [[NSColor labelColor] setFill];
        NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(2, 2, 12, 12)];
        [p fill];
        return YES;
    }];
    dot.template = YES;
    return dot;
}

- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints {
    (void)proposedDestRect;
    (void)referenceContext;
    (void)hints;
    return (CGImageRef)_surface;
}

+ (NSImage *)imageWithSize:(NSSize)size
                   flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
            drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler {
    (void)drawingHandlerShouldBeCalledWithFlippedContext;
    int w = (int)size.width;
    int h = (int)size.height;
    if (w <= 0 || h <= 0) return nil;
    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    if (!surf) return nil;
    cairo_t *cr = cairo_create(surf);
    if (drawingHandler) {
        _CRGraphicsContextPushCairo(cr, (CGFloat)h, drawingHandlerShouldBeCalledWithFlippedContext);
        drawingHandler(NSMakeRect(0.0, 0.0, (CGFloat)w, (CGFloat)h));
        _CRGraphicsContextPop();
    }
    cairo_destroy(cr);
    cairo_surface_flush(surf);

    NSImage *img = [[NSImage alloc] init];
    img->_surface = surf;
    img->_size = NSMakeSize((CGFloat)w, (CGFloat)h);
    return img;
}

@end

/* --- NSImageView (GTK4 GtkDrawingArea + Cairo scaling) --- */

static void _cr_imageview_draw_func(GtkDrawingArea *area, cairo_t *cr, int viewW, int viewH, gpointer user_data) {
    (void)area;
    NSImageView *iv = (__bridge NSImageView *)user_data;

    NSImage *img = iv.image;
    /* an image view without a picture shows nothing, as in AppKit */
    if (!img || !img->_surface || viewW <= 0 || viewH <= 0) return;

    double imgW = (double)cairo_image_surface_get_width(img->_surface);
    double imgH = (double)cairo_image_surface_get_height(img->_surface);
    if (imgW <= 0.0 || imgH <= 0.0) return;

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
            cairo_set_source_surface(cr, img->_surface, 0.0, 0.0);
            cairo_paint(cr);
            cairo_restore(cr);
            return;
        case NSImageScaleNone:
        default:
            scale = 1.0;
            break;
    }

    double drawW = imgW * scale;
    double drawH = imgH * scale;
    double offsetX = ((double)viewW - drawW) * 0.5;
    double offsetY = ((double)viewH - drawH) * 0.5;
    switch (iv.imageAlignment) {
        case NSImageAlignTopLeft: case NSImageAlignLeft: case NSImageAlignBottomLeft:
            offsetX = 0.0;
            break;
        case NSImageAlignTopRight: case NSImageAlignRight: case NSImageAlignBottomRight:
            offsetX = (double)viewW - drawW;
            break;
        default:
            break;
    }
    switch (iv.imageAlignment) {
        case NSImageAlignTop: case NSImageAlignTopLeft: case NSImageAlignTopRight:
            offsetY = 0.0;
            break;
        case NSImageAlignBottom: case NSImageAlignBottomLeft: case NSImageAlignBottomRight:
            offsetY = (double)viewH - drawH;
            break;
        default:
            break;
    }

    cairo_save(cr);
    cairo_translate(cr, offsetX, offsetY);
    cairo_scale(cr, scale, scale);
    cairo_set_source_surface(cr, img->_surface, 0.0, 0.0);
    cairo_paint(cr);
    cairo_restore(cr);
}

@implementation NSImageView {
    NSImage *_image;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *area = gtk_drawing_area_new();
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), _cr_imageview_draw_func, (__bridge void *)self, NULL);
    return area;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self && _gtkWidget && (frameRect.size.width > 0.0 || frameRect.size.height > 0.0)) {
        _requestedWidth = frameRect.size.width > 0.0 ? (int)frameRect.size.width : -1;
        _requestedHeight = frameRect.size.height > 0.0 ? (int)frameRect.size.height : -1;
        gtk_widget_set_size_request(_gtkWidget, _requestedWidth, _requestedHeight);
    }
    return self;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 0;
    if (outH) *outH = 0;
}

- (NSImage *)image { return _image; }
- (void)setImage:(NSImage *)image {
    _image = image;
    if (_gtkWidget) {
        gtk_widget_queue_draw(_gtkWidget);
    }
}

@end

/* --- NSProgressIndicator (GTK4 GtkSpinner) --- */

@implementation NSProgressIndicator {
    BOOL _animating;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *spinner = gtk_spinner_new();
    gtk_widget_set_size_request(spinner, 32, 32);
    gtk_widget_set_visible(spinner, FALSE);
    return spinner;
}

- (void)_preferredAutoLayoutSizeWidth:(int *)outW height:(int *)outH {
    if (outW) *outW = 32;
    if (outH) *outH = 32;
}

- (void)setDisplayedWhenStopped:(BOOL)displayedWhenStopped {
    _displayedWhenStopped = displayedWhenStopped;
    if (_gtkWidget && !_animating) {
        gtk_widget_set_visible(_gtkWidget, displayedWhenStopped ? TRUE : FALSE);
    }
}

- (void)startAnimation:(id)sender {
    (void)sender;
    _animating = YES;
    if (_gtkWidget) {
        gtk_widget_set_visible(_gtkWidget, TRUE);
        gtk_spinner_start(GTK_SPINNER(_gtkWidget));
    }
}

- (void)stopAnimation:(id)sender {
    (void)sender;
    _animating = NO;
    if (_gtkWidget) {
        gtk_spinner_stop(GTK_SPINNER(_gtkWidget));
        if (!_displayedWhenStopped) {
            gtk_widget_set_visible(_gtkWidget, FALSE);
        }
    }
}

@end
