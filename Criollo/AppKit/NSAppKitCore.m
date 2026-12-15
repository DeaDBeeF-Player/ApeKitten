#import "_CRAppKitInternal.h"
#import <objc/runtime.h>
#import <stdlib.h>

/* --- NSEvent & NSResponder --- */

/* Current input device state, as reported by the default seat. */
static GdkModifierType _cr_device_modifier_state(BOOL pointer) {
    GdkDisplay *display = gdk_display_get_default();
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    if (!seat) {
        return (GdkModifierType)0;
    }
    GdkDevice *device = pointer ? gdk_seat_get_pointer(seat) : gdk_seat_get_keyboard(seat);
    return device ? gdk_device_get_modifier_state(device) : (GdkModifierType)0;
}

@implementation NSEvent
+ (NSPoint)mouseLocation {
    /* Screen coordinates are not available to clients on Wayland. */
    return NSZeroPoint;
}
+ (NSUInteger)pressedMouseButtons {
    GdkModifierType state = _cr_device_modifier_state(YES);
    NSUInteger buttons = 0;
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
    return flags;
}
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block {
    (void)mask;
    (void)block;
    return [[NSObject alloc] init];
}
+ (void)removeMonitor:(id)eventMonitor {
    (void)eventMonitor;
}
@end

@implementation NSResponder

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { return YES; }
- (BOOL)resignFirstResponder { return YES; }

- (void)mouseDown:(NSEvent *)event {
    if (_nextResponder) [_nextResponder mouseDown:event];
}
- (void)mouseUp:(NSEvent *)event {
    if (_nextResponder) [_nextResponder mouseUp:event];
}
- (void)mouseDragged:(NSEvent *)event {
    if (_nextResponder) [_nextResponder mouseDragged:event];
}
- (void)mouseMoved:(NSEvent *)event {
    if (_nextResponder) [_nextResponder mouseMoved:event];
}
- (void)mouseEntered:(NSEvent *)event {
    if (_nextResponder) [_nextResponder mouseEntered:event];
}
- (void)mouseExited:(NSEvent *)event {
    if (_nextResponder) [_nextResponder mouseExited:event];
}
- (void)rightMouseDown:(NSEvent *)event {
    if (_nextResponder) [_nextResponder rightMouseDown:event];
}
- (void)rightMouseUp:(NSEvent *)event {
    if (_nextResponder) [_nextResponder rightMouseUp:event];
}
- (void)scrollWheel:(NSEvent *)event {
    if (_nextResponder) [_nextResponder scrollWheel:event];
}
- (void)keyDown:(NSEvent *)event {
    if (_nextResponder) [_nextResponder keyDown:event];
}
- (void)keyUp:(NSEvent *)event {
    if (_nextResponder) [_nextResponder keyUp:event];
}

@end

/* --- NSButton (GTK4 GtkButton / GtkCheckButton) --- */

static void _cr_button_clicked_cb(GtkWidget *w, gpointer user_data) {
    (void)w;
    NSButton *btn = (__bridge NSButton *)user_data;
    id target = btn.target;
    SEL action = btn.action;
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
    NSString *_title;
    NSImage *_image;
    NSControlStateValue _state;
}
@end

@implementation NSButton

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
    return [self checkboxWithTitle:title target:target action:action];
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
    }
    return self;
}

- (GtkWidget *)_createGtkWidget {
    if (_isCheckbox) {
        GtkWidget *cb = gtk_check_button_new_with_label("");
        g_signal_connect(cb, "toggled", G_CALLBACK(_cr_button_clicked_cb), (__bridge void *)self);
        return cb;
    }
    GtkWidget *btn = gtk_button_new_with_label("");
    g_signal_connect(btn, "clicked", G_CALLBACK(_cr_button_clicked_cb), (__bridge void *)self);
    return btn;
}

- (void)setButtonType:(NSButtonType)type {
    if ((type == NSButtonTypeSwitch || type == NSButtonTypeRadio) && !_isCheckbox) {
        _isCheckbox = YES;
        if (_gtkWidget) {
            g_signal_handlers_disconnect_by_data(_gtkWidget, (__bridge void *)self);
            g_object_unref(_gtkWidget);
        }
        _gtkWidget = [self _createGtkWidget];
        g_object_ref_sink(_gtkWidget);
        if (_title) gtk_check_button_set_label(GTK_CHECK_BUTTON(_gtkWidget), [_title UTF8String]);
        gtk_check_button_set_active(GTK_CHECK_BUTTON(_gtkWidget), _state == NSControlStateValueOn);
        gtk_widget_set_sensitive(_gtkWidget, self.isEnabled ? TRUE : FALSE);
    }
}

- (NSString *)title { return _title ? _title : @""; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    const char *cstr = _title ? [_title UTF8String] : "";
    if (!_gtkWidget) return;
    if (_isCheckbox) {
        gtk_check_button_set_label(GTK_CHECK_BUTTON(_gtkWidget), cstr);
    } else {
        gtk_button_set_label(GTK_BUTTON(_gtkWidget), cstr);
    }
}

- (NSControlStateValue)state {
    if (_gtkWidget && _isCheckbox) {
        return gtk_check_button_get_active(GTK_CHECK_BUTTON(_gtkWidget))
            ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return _state;
}

- (void)setState:(NSControlStateValue)state {
    _state = state;
    if (_gtkWidget && _isCheckbox) {
        g_signal_handlers_block_by_func(_gtkWidget, (gpointer)_cr_button_clicked_cb, (__bridge void *)self);
        gtk_check_button_set_active(GTK_CHECK_BUTTON(_gtkWidget), state == NSControlStateValueOn);
        g_signal_handlers_unblock_by_func(_gtkWidget, (gpointer)_cr_button_clicked_cb, (__bridge void *)self);
    }
}

- (NSImage *)image { return _image; }
- (void)setImage:(NSImage *)image { _image = image; }

@end

/* --- NSMenu & NSMenuItem (GTK4 GMenu + GtkPopoverMenu) --- */

@interface NSMenuItem () {
@public
    BOOL _separatorItem;
}
@end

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

@end

static void _cr_menu_action_activate_cb(GSimpleAction *action, GVariant *param, gpointer user_data) {
    (void)action; (void)param;
    NSMenuItem *item = (__bridge NSMenuItem *)user_data;
    id target = item.target;
    SEL sel = item.action;
    if (target && sel) {
        IMP imp = class_getMethodImplementation(object_getClass(target), sel);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, sel, item);
        }
    }
}

static GMenu *_cr_build_gmenu(NSMenu *menu, GSimpleActionGroup *group, int *counter) {
    if (menu.delegate && [menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
    GMenu *gmenu = g_menu_new();
    GMenu *section = g_menu_new();
    NSArray<NSMenuItem *> *items = menu.itemArray;
    for (NSUInteger i = 0; i < items.count; i++) {
        NSMenuItem *item = items[i];
        if (item.isSeparatorItem) {
            if (g_menu_model_get_n_items(G_MENU_MODEL(section)) > 0) {
                g_menu_append_section(gmenu, NULL, G_MENU_MODEL(section));
                g_object_unref(section);
                section = g_menu_new();
            }
            continue;
        }
        if (item.submenu) {
            GMenu *sub = _cr_build_gmenu(item.submenu, group, counter);
            g_menu_append_submenu(section, [item.title UTF8String], G_MENU_MODEL(sub));
            g_object_unref(sub);
        } else {
            char actName[32], fullAct[48];
            int idx = (*counter)++;
            snprintf(actName, sizeof(actName), "item%d", idx);
            snprintf(fullAct, sizeof(fullAct), "cr.%s", actName);
            GSimpleAction *act = g_simple_action_new(actName, NULL);
            g_simple_action_set_enabled(act, item.isEnabled ? TRUE : FALSE);
            g_signal_connect(act, "activate", G_CALLBACK(_cr_menu_action_activate_cb), (__bridge void *)item);
            g_action_map_add_action(G_ACTION_MAP(group), G_ACTION(act));
            g_object_unref(act);
            g_menu_append(section, [item.title UTF8String], fullAct);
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

+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view {
    if (!menu || !view) return;
    GtkWidget *parent = [view _gtkWidget];
    if (!parent) return;

    GSimpleActionGroup *group = g_simple_action_group_new();
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter);

    GtkWidget *popover = gtk_popover_menu_new_from_model(G_MENU_MODEL(gmenu));
    gtk_widget_insert_action_group(popover, "cr", G_ACTION_GROUP(group));
    gtk_widget_set_parent(popover, parent);

    if (event) {
        GdkRectangle rect = { (int)event.locationInWindow.x, (int)event.locationInWindow.y, 1, 1 };
        gtk_popover_set_pointing_to(GTK_POPOVER(popover), &rect);
    }

    gtk_popover_popup(GTK_POPOVER(popover));
    g_object_unref(gmenu);
    g_object_unref(group);
}

@end

GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget) {
    if (!menu || !actionTargetWidget) return NULL;
    GSimpleActionGroup *group = g_simple_action_group_new();
    int counter = 0;
    GMenu *gmenu = _cr_build_gmenu(menu, group, &counter);
    gtk_widget_insert_action_group(actionTargetWidget, "cr", G_ACTION_GROUP(group));
    g_object_unref(group);
    GtkWidget *bar = gtk_popover_menu_bar_new_from_model(G_MENU_MODEL(gmenu));
    g_object_unref(gmenu);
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

- (instancetype)initWithWindow:(NSWindow *)window {
    self = [super init];
    if (self) {
        _window = window;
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
    [_window makeKeyAndOrderFront:sender];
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
    GtkWidget *sw = gtk_scrolled_window_new();
    gtk_widget_set_hexpand(sw, TRUE);
    gtk_widget_set_vexpand(sw, TRUE);
    return sw;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _clipView = [[NSClipView alloc] initWithFrame:frameRect];
        _hasVerticalScroller = YES;
        _hasHorizontalScroller = NO;
    }
    return self;
}

- (NSClipView *)contentView { return _clipView; }
- (void)setContentView:(NSClipView *)contentView {
    _clipView = contentView;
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
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(_gtkWidget),
                                      documentView ? [documentView _gtkWidget] : NULL);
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

@end

@implementation NSSplitView {
    BOOL _vertical;
    NSView *_startView;
    NSView *_endView;
}

- (GtkWidget *)_createGtkWidget {
    GtkWidget *paned = gtk_paned_new(GTK_ORIENTATION_HORIZONTAL);
    gtk_widget_set_hexpand(paned, TRUE);
    gtk_widget_set_vexpand(paned, TRUE);
    return paned;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _vertical = YES; /* vertical divider => side-by-side horizontal GtkPaned */
    }
    return self;
}

- (BOOL)isVertical { return _vertical; }
- (void)setVertical:(BOOL)vertical {
    _vertical = vertical;
    if (_gtkWidget) {
        /* AppKit vertical=YES means vertical divider line (left/right panes) */
        gtk_orientable_set_orientation(GTK_ORIENTABLE(_gtkWidget),
                                       vertical ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL);
    }
}

- (NSArray<NSView *> *)arrangedSubviews {
    NSMutableArray<NSView *> *arr = [NSMutableArray array];
    if (_startView) [arr addObject:_startView];
    if (_endView) [arr addObject:_endView];
    return arr;
}

- (void)addArrangedSubview:(NSView *)view {
    [self addSubview:view];
}

- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index {
    (void)index;
    [self addSubview:view];
}

- (void)removeArrangedSubview:(NSView *)view {
    if (!view) return;
    if (_startView == view) {
        _startView = nil;
        if (_gtkWidget) gtk_paned_set_start_child(GTK_PANED(_gtkWidget), NULL);
    } else if (_endView == view) {
        _endView = nil;
        if (_gtkWidget) gtk_paned_set_end_child(GTK_PANED(_gtkWidget), NULL);
    }
    [view removeFromSuperview];
}

- (void)adjustSubviews {}

- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)subviewIndex {
    (void)priority;
    (void)subviewIndex;
}

- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)subviewIndex {
    (void)subviewIndex;
    return NSLayoutPriorityDefaultLow;
}

- (void)addSubview:(NSView *)view {
    if (!view || !_gtkWidget) return;
    [super addSubview:view];
    if (!_startView) {
        _startView = view;
        gtk_paned_set_start_child(GTK_PANED(_gtkWidget), [view _gtkWidget]);
    } else {
        _endView = view;
        gtk_paned_set_end_child(GTK_PANED(_gtkWidget), [view _gtkWidget]);
    }
}

- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)dividerIndex {
    (void)dividerIndex;
    if (_gtkWidget) {
        gtk_paned_set_position(GTK_PANED(_gtkWidget), (int)position);
    }
}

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

@implementation NSToolbar

- (instancetype)initWithIdentifier:(NSString *)identifier {
    self = [super init];
    if (self) {
        _identifier = [identifier copy];
    }
    return self;
}

- (void)removeItemAtIndex:(NSInteger)index {
    (void)index;
}

@end

GtkWidget *_CRToolbarCreateWidget(NSToolbar *toolbar, NSMutableArray *retainedItems) {
    if (!toolbar) return NULL;
    id<NSToolbarDelegate> del = toolbar.delegate;
    if (!del || ![del respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)] ||
        ![del respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        return NULL;
    }
    NSArray<NSToolbarItemIdentifier> *ids = [del toolbarDefaultItemIdentifiers:toolbar];
    if (!ids || ids.count == 0) return NULL;

    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_widget_set_margin_top(box, 4);
    gtk_widget_set_margin_bottom(box, 4);
    gtk_widget_set_margin_start(box, 6);
    gtk_widget_set_margin_end(box, 6);
    gtk_widget_set_hexpand(box, TRUE);

    for (NSUInteger i = 0; i < ids.count; i++) {
        NSToolbarItemIdentifier ident = ids[i];
        if ([ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) {
            GtkWidget *spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
            gtk_widget_set_hexpand(spacer, TRUE);
            gtk_box_append(GTK_BOX(box), spacer);
            continue;
        }
        if ([ident isEqualToString:NSToolbarSpaceItemIdentifier]) {
            GtkWidget *spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
            gtk_widget_set_size_request(spacer, 12, -1);
            gtk_box_append(GTK_BOX(box), spacer);
            continue;
        }
        NSToolbarItem *item = [del toolbar:toolbar itemForItemIdentifier:ident willBeInsertedIntoToolbar:YES];
        if (!item) continue;
        if (retainedItems) [retainedItems addObject:item];

        if (item.view && [item.view _gtkWidget]) {
            gtk_box_append(GTK_BOX(box), [item.view _gtkWidget]);
        } else {
            const char *lbl = item.label ? [item.label UTF8String] : "";
            GtkWidget *btn = gtk_button_new_with_label(lbl);
            g_signal_connect(btn, "clicked", G_CALLBACK(_cr_toolbar_button_clicked_cb), (__bridge void *)item);
            gtk_box_append(GTK_BOX(box), btn);
        }
    }
    return box;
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
    (void)contents;
    _draggingFrame = frame;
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
- (NSArray *)pasteboardItems { return @[]; }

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
        GdkDisplay *disp = gdk_display_get_default();
        if (disp) {
            GdkClipboard *clip = gdk_display_get_clipboard(disp);
            if (clip) gdk_clipboard_set_text(clip, s);
        }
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
                        id obj = [(id<NSPasteboardReading>)[cls alloc] initWithPasteboardPropertyList:data ofType:t];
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
