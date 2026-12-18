/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <cairo.h>
#import <math.h>
#import <stdlib.h>

NSFontTextStyle const NSFontTextStyleTitle1 = @"NSFontTextStyleTitle1";
NSFontTextStyle const NSFontTextStyleTitle3 = @"NSFontTextStyleTitle3";
NSFontTextStyle const NSFontTextStyleBody = @"NSFontTextStyleBody";

NSString *const NSBaselineOffsetAttributeName = @"NSBaselineOffset";
NSString *const NSFilenamesPboardType = @"NSFilenamesPboardType";
NSString *const NSStringPboardType = @"public.utf8-plain-text";

NSString *const NSImageNameAddTemplate = @"NSAddTemplate";
NSString *const NSImageNameRemoveTemplate = @"NSRemoveTemplate";
NSString *const NSImageNameActionTemplate = @"NSActionTemplate";
NSString *const NSImageNameListViewTemplate = @"NSListViewTemplate";
NSString *const NSImageNameStopProgressTemplate = @"NSStopProgressTemplate";
NSString *const NSImageNameStopProgressFreestandingTemplate = @"NSStopProgressFreestandingTemplate";
NSString *const NSImageNameMultipleDocuments = @"NSMultipleDocuments";
NSString *const NSImageNameCaution = @"NSCaution";
NSString *const NSImageNameRefreshTemplate = @"NSRefreshTemplate";
NSString *const NSImageNameRefreshFreestandingTemplate = @"NSRefreshFreestandingTemplate";
NSString *const NSImageNameRevealFreestandingTemplate = @"NSRevealFreestandingTemplate";
NSString *const NSImageNameFollowLinkFreestandingTemplate = @"NSFollowLinkFreestandingTemplate";
NSString *const NSImageNameInvalidDataFreestandingTemplate = @"NSInvalidDataFreestandingTemplate";
NSString *const NSImageNameGoLeftTemplate = @"NSGoLeftTemplate";
NSString *const NSImageNameGoRightTemplate = @"NSGoRightTemplate";
NSString *const NSImageNameGoBackTemplate = @"NSGoBackTemplate";
NSString *const NSImageNameGoForwardTemplate = @"NSGoForwardTemplate";
NSString *const NSImageNameQuickLookTemplate = @"NSQuickLookTemplate";
NSString *const NSImageNameShareTemplate = @"NSShareTemplate";
NSString *const NSImageNameIconViewTemplate = @"NSIconViewTemplate";
NSString *const NSImageNameColumnViewTemplate = @"NSColumnViewTemplate";
NSString *const NSImageNameFlowViewTemplate = @"NSFlowViewTemplate";
NSString *const NSImageNamePathTemplate = @"NSPathTemplate";
NSString *const NSImageNameLockLockedTemplate = @"NSLockLockedTemplate";
NSString *const NSImageNameLockUnlockedTemplate = @"NSLockUnlockedTemplate";
NSString *const NSImageNameHomeTemplate = @"NSHomeTemplate";
NSString *const NSImageNameBookmarksTemplate = @"NSBookmarksTemplate";
NSString *const NSImageNameSmartBadgeTemplate = @"NSSmartBadgeTemplate";
NSString *const NSImageNameEnterFullScreenTemplate = @"NSEnterFullScreenTemplate";
NSString *const NSImageNameExitFullScreenTemplate = @"NSExitFullScreenTemplate";
NSString *const NSImageNameMenuOnStateTemplate = @"NSMenuOnStateTemplate";
NSString *const NSImageNameMenuMixedStateTemplate = @"NSMenuMixedStateTemplate";
NSString *const NSImageNameFolder = @"NSFolder";
NSString *const NSImageNameFolderSmart = @"NSFolderSmart";
NSString *const NSImageNameFolderBurnable = @"NSFolderBurnable";
NSString *const NSImageNameTrashEmpty = @"NSTrashEmpty";
NSString *const NSImageNameTrashFull = @"NSTrashFull";
NSString *const NSImageNameInfo = @"NSInfo";
NSString *const NSImageNameAdvanced = @"NSAdvanced";
NSString *const NSImageNamePreferencesGeneral = @"NSPreferencesGeneral";
NSString *const NSImageNameNetwork = @"NSNetwork";
NSString *const NSImageNameUser = @"NSUser";
NSString *const NSImageNameUserGroup = @"NSUserGroup";
NSString *const NSImageNameEveryone = @"NSEveryone";
NSString *const NSImageNameComputer = @"NSComputer";
NSString *const NSImageNameApplicationIcon = @"NSApplicationIcon";
NSString *const NSImageNameStatusAvailable = @"NSStatusAvailable";
NSString *const NSImageNameStatusPartiallyAvailable = @"NSStatusPartiallyAvailable";
NSString *const NSImageNameStatusUnavailable = @"NSStatusUnavailable";
NSString *const NSImageNameStatusNone = @"NSStatusNone";
NSString *const NSImageNameTouchBarPlayTemplate = @"NSTouchBarPlayTemplate";
NSString *const NSImageNameTouchBarPauseTemplate = @"NSTouchBarPauseTemplate";
NSString *const NSImageNameTouchBarPlayPauseTemplate = @"NSTouchBarPlayPauseTemplate";
NSString *const NSImageNameTouchBarSkipBackTemplate = @"NSTouchBarSkipBackTemplate";
NSString *const NSImageNameTouchBarSkipAheadTemplate = @"NSTouchBarSkipAheadTemplate";
NSString *const NSImageNameTouchBarRewindTemplate = @"NSTouchBarRewindTemplate";
NSString *const NSImageNameTouchBarFastForwardTemplate = @"NSTouchBarFastForwardTemplate";
NSString *const NSImageNameTouchBarAddTemplate = @"NSTouchBarAddTemplate";
NSString *const NSImageNameTouchBarDeleteTemplate = @"NSTouchBarDeleteTemplate";
NSString *const NSImageNameTouchBarSearchTemplate = @"NSTouchBarSearchTemplate";
NSString *const NSImageNameTouchBarFolderTemplate = @"NSTouchBarFolderTemplate";
NSString *const NSImageNameTouchBarSidebarTemplate = @"NSTouchBarSidebarTemplate";
NSString *const NSImageNameTouchBarAudioOutputMuteTemplate = @"NSTouchBarAudioOutputMuteTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeLowTemplate = @"NSTouchBarAudioOutputVolumeLowTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeMediumTemplate = @"NSTouchBarAudioOutputVolumeMediumTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeHighTemplate = @"NSTouchBarAudioOutputVolumeHighTemplate";
NSString *const NSImageNameTouchBarGoBackTemplate = @"NSTouchBarGoBackTemplate";
NSString *const NSImageNameTouchBarGoForwardTemplate = @"NSTouchBarGoForwardTemplate";
NSString *const NSImageNameTouchBarRefreshTemplate = @"NSTouchBarRefreshTemplate";
NSString *const NSImageNameTouchBarShareTemplate = @"NSTouchBarShareTemplate";

NSString *const NSAppearanceNameAqua = @"NSAppearanceNameAqua";
NSString *const NSAppearanceNameDarkAqua = @"NSAppearanceNameDarkAqua";
NSString *const NSAppearanceNameVibrantLight = @"NSAppearanceNameVibrantLight";
NSString *const NSAppearanceNameVibrantDark = @"NSAppearanceNameVibrantDark";

NSString *const NSWindowWillCloseNotification = @"NSWindowWillCloseNotification";
NSString *const NSWindowDidBecomeKeyNotification = @"NSWindowDidBecomeKeyNotification";
NSString *const NSWindowDidResignKeyNotification = @"NSWindowDidResignKeyNotification";
NSString *const NSWindowDidChangeBackingPropertiesNotification = @"NSWindowDidChangeBackingPropertiesNotification";
NSString *const NSBackingPropertyOldScaleFactorKey = @"NSBackingPropertyOldScaleFactorKey";
NSString *const NSWindowDidChangeOcclusionStateNotification = @"NSWindowDidChangeOcclusionStateNotification";
NSString *const NSApplicationDidBecomeActiveNotification = @"NSApplicationDidBecomeActiveNotification";
NSString *const NSApplicationDidResignActiveNotification = @"NSApplicationDidResignActiveNotification";
NSString *const NSViewFrameDidChangeNotification = @"NSViewFrameDidChangeNotification";
NSString *const NSViewBoundsDidChangeNotification = @"NSViewBoundsDidChangeNotification";
NSString *const NSControlTextDidBeginEditingNotification = @"NSControlTextDidBeginEditingNotification";
NSString *const NSControlTextDidChangeNotification = @"NSControlTextDidChangeNotification";
NSString *const NSControlTextDidEndEditingNotification = @"NSControlTextDidEndEditingNotification";

/* --- NSSecureTextField --- */

@implementation NSSecureTextField

- (GtkWidget *)_createGtkWidget {
    GtkWidget *entry = [super _createGtkWidget];
    if (entry && GTK_IS_ENTRY(entry)) {
        gtk_entry_set_visibility(GTK_ENTRY(entry), FALSE);
    }
    return entry;
}

@end

/* --- NSComboBox --- */

@implementation NSComboBox {
    NSMutableArray *_items;
    NSInteger _selectedIndex;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = [NSMutableArray array];
        _selectedIndex = -1;
    }
    return self;
}

- (NSInteger)numberOfItems { return (NSInteger)_items.count; }
- (NSInteger)indexOfSelectedItem { return _selectedIndex; }

- (void)addItemWithObjectValue:(id)object {
    if (object) [_items addObject:object];
}

- (void)addItemsWithObjectValues:(NSArray *)objects {
    for (id o in objects) {
        [self addItemWithObjectValue:o];
    }
}

- (void)removeAllItems {
    [_items removeAllObjects];
    _selectedIndex = -1;
}

- (void)selectItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return;
    _selectedIndex = index;
    id val = _items[(NSUInteger)index];
    self.stringValue = val ? [val description] : @"";
}

- (id)itemObjectValueAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

@end

/* --- Cells & TableRowView --- */

@implementation NSTextFieldCell
@end

@implementation NSSearchFieldCell
@end

@implementation NSTableRowView
- (id)viewAtColumn:(NSInteger)column {
    return column == 0 ? self._firstCellView : nil;
}
@end

/* --- NSSplitViewItem & NSSplitViewController --- */

@interface NSSplitViewController ()
- (void)_applyItem:(NSSplitViewItem *)item;
@end

@implementation NSSplitViewItem {
    __weak NSSplitViewController *_controller; /* set when the item is added to a controller */
    NSSplitViewItemBehavior _itemBehavior;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _holdingPriority = 250.0f;
        _minimumThickness = -1.0;
        _maximumThickness = -1.0;
    }
    return self;
}

+ (instancetype)splitViewItemWithViewController:(NSViewController *)viewController {
    NSSplitViewItem *item = [[self alloc] init];
    item.viewController = viewController;
    return item;
}

+ (instancetype)sidebarWithViewController:(NSViewController *)viewController {
    NSSplitViewItem *item = [self splitViewItemWithViewController:viewController];
    item.canCollapse = YES;
    item->_itemBehavior = NSSplitViewItemBehaviorSidebar;
    item.holdingPriority = 260.0f; /* the sidebar keeps its width when the window resizes */
    item->_minimumThickness = 150.0; /* AppKit gives a sidebar a minimum width of its own */
    return item;
}

- (NSSplitViewItemBehavior)behavior { return _itemBehavior; }

- (void)_attachToController:(NSSplitViewController *)controller { _controller = controller; }

- (void)setCollapsed:(BOOL)collapsed {
    if (_collapsed == collapsed) return;
    _collapsed = collapsed;
    [_controller _applyItem:self];
}

- (void)setHoldingPriority:(NSLayoutPriority)holdingPriority {
    _holdingPriority = holdingPriority;
    [_controller _applyItem:self];
}

- (void)setMinimumThickness:(CGFloat)minimumThickness {
    _minimumThickness = minimumThickness;
    [_controller _applyItem:self];
}

- (void)setMaximumThickness:(CGFloat)maximumThickness {
    _maximumThickness = maximumThickness;
    [_controller _applyItem:self];
}

@end

@implementation NSSplitViewController {
    NSMutableArray<NSSplitViewItem *> *_items;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _items = [NSMutableArray array];
        _splitView = [[NSSplitView alloc] initWithFrame:NSZeroRect];
        _splitView.vertical = YES; /* like AppKit's controller: panes side by side */
        _splitView.dividerStyle = NSSplitViewDividerStyleThin;
    }
    return self;
}

- (void)loadView {
    self.view = _splitView;
}

- (NSArray<NSSplitViewItem *> *)splitViewItems {
    return [_items copy];
}

- (void)setSplitViewItems:(NSArray<NSSplitViewItem *> *)splitViewItems {
    [_items removeAllObjects];
    for (NSSplitViewItem *item in splitViewItems) {
        [self addSplitViewItem:item];
    }
}

- (void)addSplitViewItem:(NSSplitViewItem *)splitViewItem {
    if (!splitViewItem) return;
    [_items addObject:splitViewItem];
    [splitViewItem _attachToController:self];
    if (splitViewItem.viewController) {
        [self addChildViewController:splitViewItem.viewController];
        if (splitViewItem.viewController.view) {
            [_splitView addSubview:splitViewItem.viewController.view];
            [self _applyItem:splitViewItem];
        }
    }
}

/* Pushes an item's settings to the pane that shows its view */
- (void)_applyItem:(NSSplitViewItem *)item {
    NSView *view = item.viewController.view;
    if (!view || view.superview != _splitView) return;
    [_splitView _configureSubview:view
                  holdingPriority:item.holdingPriority
                     minThickness:item.minimumThickness
                     maxThickness:item.maximumThickness
                        collapsed:item.collapsed];
    __weak NSSplitViewItem *weakItem = item;
    [_splitView _setSubview:view collapseHandler:item.canCollapse ? ^{ weakItem.collapsed = YES; } : nil];
    [_splitView _setSubview:view expandHandler:item.canCollapse ? ^{ weakItem.collapsed = NO; } : nil];
}

- (void)toggleSidebar:(id)sender {
    (void)sender;
    for (NSSplitViewItem *item in _items) {
        if (item.canCollapse) {
            item.collapsed = !item.collapsed;
            return;
        }
    }
}

/* "Hide Sidebar" while the sidebar is shown, "Show Sidebar" while it is collapsed (as AppKit titles it) */
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(toggleSidebar:)) {
        for (NSSplitViewItem *item in _items) {
            if (item.canCollapse) {
                menuItem.title = item.collapsed ? @"Show Sidebar" : @"Hide Sidebar";
                return YES;
            }
        }
        return NO;
    }
    return YES;
}

@end

/* --- NSLayoutGuide --- */

@implementation NSLayoutGuide

- (NSRect)frame {
    return _owningView ? _owningView.bounds : NSZeroRect;
}

- (NSLayoutXAxisAnchor *)leadingAnchor { return _owningView.leadingAnchor; }
- (NSLayoutXAxisAnchor *)trailingAnchor { return _owningView.trailingAnchor; }
- (NSLayoutYAxisAnchor *)topAnchor { return _owningView.topAnchor; }
- (NSLayoutYAxisAnchor *)bottomAnchor { return _owningView.bottomAnchor; }
- (NSLayoutDimension *)widthAnchor { return _owningView.widthAnchor; }
- (NSLayoutDimension *)heightAnchor { return _owningView.heightAnchor; }

@end

/* --- NSPasteboardItem --- */

@implementation NSPasteboardItem {
    NSMutableDictionary<NSPasteboardType, id> *_values;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _values = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)type {
    if (!string || !type) return NO;
    [_values setObject:[string copy] forKey:type];
    return YES;
}

- (NSString *)stringForType:(NSPasteboardType)type {
    id v = type ? [_values objectForKey:type] : nil;
    if ([v isKindOfClass:[NSData class]]) { /* what a pasteboard holds is bytes: a string is UTF-8 text */
        return [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding];
    }
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type {
    if (!data || !type) return NO;
    [_values setObject:data forKey:type];
    return YES;
}

- (NSData *)dataForType:(NSPasteboardType)type {
    id v = type ? [_values objectForKey:type] : nil;
    return [v isKindOfClass:[NSData class]] ? v : nil;
}

- (BOOL)setPropertyList:(id)propertyList forType:(NSPasteboardType)type {
    if (!propertyList || !type) return NO;
    [_values setObject:propertyList forKey:type];
    return YES;
}

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return [_values allKeys];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return type ? [_values objectForKey:type] : nil;
}

@end

/* --- NSScreen & NSCursor --- */

@implementation NSScreen {
    NSRect _frame;
    CGFloat _scale;
}

/* Tests: a scale which every screen and window without a scale of its own reports (0: the real one) */
CGFloat _CRBackingScaleOverride = 0.0;

/* The screen the widget's window is on (its monitor: geometry and scale factor); the primary monitor for NULL or for a
   window which is not shown yet */
+ (NSScreen *)_screenForGtkWidget:(GtkWidget *)widget {
    NSScreen *s = [[NSScreen alloc] init];
    s->_frame = NSMakeRect(0, 0, 1920, 1080);
    s->_scale = 1.0;
    if (gdk_display_get_default()) {
        GdkRectangle geo;
        int scale = 1;
        BOOL ok = widget ? _cr_gtk_widget_monitor(widget, &geo, &scale) : _cr_gtk_monitor_geometry(0, &geo, &scale);
        if (ok) {
            s->_frame = NSMakeRect(geo.x, geo.y, geo.width, geo.height);
            s->_scale = (CGFloat)scale;
        }
    }
    return s;
}

/* As in AppKit: the screen of the key window, the primary one when there is no window */
+ (NSScreen *)mainScreen {
    NSWindow *key = _CRActiveWindow();
    return [self _screenForGtkWidget:key ? [key _gtkWindowWidget] : NULL];
}

+ (NSArray<NSScreen *> *)screens {
    return @[ [self mainScreen] ];
}

- (NSRect)frame { return _frame; }
- (NSRect)visibleFrame { return _frame; }
- (CGFloat)backingScaleFactor {
    if (_CRBackingScaleOverride > 0.0) return _CRBackingScaleOverride;
    return _scale > 0.0 ? _scale : 1.0;
}

@end

/* The cursor state. -set is the one way a program says what the pointer looks like: the cursor and a serial which the
   input code of the backend compares around a motion event (a view which set a cursor in mouseMoved: wins over the
   cursor rects). The backend puts the name on the window or widget under the pointer (_CRCursorApply). */
NSUInteger _CRCursorSetSerial;
static NSCursor *g_currentCursor;
static NSMutableArray<NSCursor *> *g_cursorStack;
static NSInteger g_cursorHideCount;
static BOOL g_cursorHiddenUntilMove;

@implementation NSCursor {
    NSString *_name;
}

/* The cursors by their GDK/CSS name: one object each */
+ (instancetype)_cursorWithName:(NSString *)name {
    static NSMutableDictionary<NSString *, NSCursor *> *cursors;
    if (!cursors) cursors = [NSMutableDictionary dictionary];
    NSCursor *c = cursors[name];
    if (!c) {
        c = [[NSCursor alloc] init];
        c->_name = name;
        cursors[name] = c;
    }
    return c;
}

+ (NSCursor *)arrowCursor { return [self _cursorWithName:@"default"]; }
+ (NSCursor *)IBeamCursor { return [self _cursorWithName:@"text"]; }
+ (NSCursor *)IBeamCursorForVerticalLayout { return [self _cursorWithName:@"vertical-text"]; }
+ (NSCursor *)crosshairCursor { return [self _cursorWithName:@"crosshair"]; }
+ (NSCursor *)closedHandCursor { return [self _cursorWithName:@"grabbing"]; }
+ (NSCursor *)openHandCursor { return [self _cursorWithName:@"grab"]; }
+ (NSCursor *)pointingHandCursor { return [self _cursorWithName:@"pointer"]; }
+ (NSCursor *)resizeLeftCursor { return [self _cursorWithName:@"w-resize"]; }
+ (NSCursor *)resizeRightCursor { return [self _cursorWithName:@"e-resize"]; }
+ (NSCursor *)resizeLeftRightCursor { return [self _cursorWithName:@"ew-resize"]; }
+ (NSCursor *)resizeUpCursor { return [self _cursorWithName:@"n-resize"]; }
+ (NSCursor *)resizeDownCursor { return [self _cursorWithName:@"s-resize"]; }
+ (NSCursor *)resizeUpDownCursor { return [self _cursorWithName:@"ns-resize"]; }
+ (NSCursor *)disappearingItemCursor { return [self _cursorWithName:@"no-drop"]; }
+ (NSCursor *)operationNotAllowedCursor { return [self _cursorWithName:@"not-allowed"]; }
+ (NSCursor *)dragLinkCursor { return [self _cursorWithName:@"alias"]; }
+ (NSCursor *)dragCopyCursor { return [self _cursorWithName:@"copy"]; }
+ (NSCursor *)contextualMenuCursor { return [self _cursorWithName:@"context-menu"]; }

+ (NSCursor *)currentCursor { return g_currentCursor ? g_currentCursor : [self arrowCursor]; }

- (const char *)_cursorName { return _name.UTF8String; }

/* What the pointer shows for the cursor with this name (NULL: the default one): nothing while it is hidden */
const char *_CRCursorVisibleName(const char *name) {
    return (g_cursorHideCount > 0 || g_cursorHiddenUntilMove) ? "none" : name;
}

const char *_CRCursorSetName(void) {
    return g_currentCursor ? [g_currentCursor _cursorName] : NULL;
}

void _CRCursorMouseMoved(void) {
    g_cursorHiddenUntilMove = NO;
}

/* Shows the current cursor on the window under the pointer */
static void _cr_cursor_show(void) {
    _CRCursorApply(_CRCursorVisibleName(_CRCursorSetName()));
}

- (void)set {
    g_currentCursor = self;
    _CRCursorSetSerial++;
    _cr_cursor_show();
}

- (void)push {
    if (!g_cursorStack) g_cursorStack = [NSMutableArray array];
    [g_cursorStack addObject:[NSCursor currentCursor]];
    [self set];
}

+ (void)pop {
    NSCursor *previous = g_cursorStack.lastObject;
    if (!previous) return;
    [g_cursorStack removeLastObject];
    [previous set];
}

- (void)pop { [NSCursor pop]; }

+ (void)hide {
    g_cursorHideCount++;
    _cr_cursor_show();
}

+ (void)unhide {
    if (g_cursorHideCount > 0) g_cursorHideCount--;
    _cr_cursor_show();
}

+ (void)setHiddenUntilMouseMoves:(BOOL)flag {
    g_cursorHiddenUntilMove = flag;
    _cr_cursor_show();
}

@end

/* --- NSColorSpace, NSGradient, NSAffineTransform, NSBitmapImageRep --- */

@implementation NSColorSpace
+ (NSColorSpace *)sRGBColorSpace { static NSColorSpace *s; if (!s) s = [[self alloc] init]; return s; }
+ (NSColorSpace *)genericRGBColorSpace { return [self sRGBColorSpace]; }
+ (NSColorSpace *)deviceRGBColorSpace { return [self sRGBColorSpace]; }
@end

@implementation NSGradient {
    NSColor *_start;
    NSColor *_end;
}

- (instancetype)initWithStartingColor:(NSColor *)startingColor endingColor:(NSColor *)endingColor {
    self = [super init];
    if (self) {
        _start = startingColor ? startingColor : [NSColor blackColor];
        _end = endingColor ? endingColor : [NSColor whiteColor];
    }
    return self;
}

- (instancetype)initWithColors:(NSArray<NSColor *> *)colorArray {
    NSColor *s = colorArray.count > 0 ? colorArray[0] : [NSColor blackColor];
    NSColor *e = colorArray.count > 1 ? colorArray[colorArray.count - 1] : s;
    return [self initWithStartingColor:s endingColor:e];
}

- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle {
    CGContextRef cr = [NSGraphicsContext currentContext].CGContext;
    if (!cr) return;
    double rad = angle * 3.14159265358979323846 / 180.0;
    double cx = rect.origin.x + rect.size.width * 0.5;
    double cy = rect.origin.y + rect.size.height * 0.5;
    double dx = cos(rad) * rect.size.width * 0.5;
    double dy = sin(rad) * rect.size.height * 0.5;

    cairo_pattern_t *pat = cairo_pattern_create_linear(cx - dx, cy - dy, cx + dx, cy + dy);
    cairo_pattern_add_color_stop_rgba(pat, 0.0, _start.redComponent, _start.greenComponent, _start.blueComponent, _start.alphaComponent);
    cairo_pattern_add_color_stop_rgba(pat, 1.0, _end.redComponent, _end.greenComponent, _end.blueComponent, _end.alphaComponent);
    cairo_save(cr);
    cairo_set_source(cr, pat);
    cairo_rectangle(cr, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    cairo_fill(cr);
    cairo_restore(cr);
    cairo_pattern_destroy(pat);
}

@end

@implementation NSAffineTransform {
    CGFloat _tx, _ty, _sx, _sy;
}

+ (NSAffineTransform *)transform {
    return [[self alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sx = 1.0;
        _sy = 1.0;
    }
    return self;
}

- (void)translateXBy:(CGFloat)deltaX yBy:(CGFloat)deltaY { _tx += deltaX; _ty += deltaY; }
- (void)scaleBy:(CGFloat)scale { _sx *= scale; _sy *= scale; }
- (void)scaleXBy:(CGFloat)scaleX yBy:(CGFloat)scaleY { _sx *= scaleX; _sy *= scaleY; }

- (void)concat {
    CGContextRef cr = [NSGraphicsContext currentContext].CGContext;
    if (!cr) return;
    cairo_translate(cr, _tx, _ty);
    cairo_scale(cr, _sx, _sy);
}

@end

@implementation NSBitmapImageRep {
    NSInteger _w;
    NSInteger _h;
    unsigned char *_data;
}

- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bps
                         samplesPerPixel:(NSInteger)spp
                                hasAlpha:(BOOL)alpha
                                isPlanar:(BOOL)isPlanar
                          colorSpaceName:(NSString *)colorSpaceName
                             bytesPerRow:(NSInteger)rBytes
                            bitsPerPixel:(NSInteger)pBits {
    (void)planes; (void)bps; (void)alpha; (void)isPlanar; (void)colorSpaceName; (void)pBits;
    self = [super init];
    if (self) {
        _w = width > 0 ? width : 1;
        _h = height > 0 ? height : 1;
        NSInteger stride = rBytes > 0 ? rBytes : (_w * (spp > 0 ? spp : 4));
        _data = (unsigned char *)calloc((size_t)(stride * _h), 1);
    }
    return self;
}

- (void)dealloc {
    free(_data);
}

- (NSInteger)pixelsWide { return _w; }
- (NSInteger)pixelsHigh { return _h; }
- (unsigned char *)bitmapData { return _data; }

@end

/* --- Stubbed macOS-specific AppKit helpers --- */

@implementation NSVisualEffectView
@end

@implementation NSTrackingArea

- (instancetype)initWithRect:(NSRect)rect
                     options:(NSTrackingAreaOptions)options
                       owner:(id)owner
                    userInfo:(NSDictionary *)userInfo {
    self = [super init];
    if (self) {
        _rect = rect;
        _options = options;
        _owner = owner;
        _userInfo = [userInfo copy];
    }
    return self;
}

@end

@implementation NSAnimationContext

+ (NSAnimationContext *)currentContext {
    static NSAnimationContext *shared = nil;
    if (!shared) shared = [[self alloc] init];
    return shared;
}

+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(void (^)(void))completionHandler {
    NSAnimationContext *ctx = [self currentContext];
    if (changes) changes(ctx);
    if (completionHandler) completionHandler();
}

@end

@implementation NSAppearance {
    NSString *_name;
}

+ (NSAppearance *)appearanceNamed:(NSString *)name {
    static NSMutableDictionary<NSString *, NSAppearance *> *cache = nil;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = name ?: NSAppearanceNameAqua;
    NSAppearance *a = cache[key];
    if (!a) {
        a = [[self alloc] init];
        a->_name = [key copy];
        cache[key] = a;
    }
    return a;
}

+ (NSAppearance *)currentAppearance {
    extern BOOL _CRThemeIsDark(void);
    return [self appearanceNamed:_CRThemeIsDark() ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}

- (NSString *)name { return _name; }

static BOOL _cr_appearance_name_is_dark(NSString *name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] || [name isEqualToString:NSAppearanceNameVibrantDark];
}

static BOOL _cr_appearance_name_is_light(NSString *name) {
    return [name isEqualToString:NSAppearanceNameAqua] || [name isEqualToString:NSAppearanceNameVibrantLight];
}

- (NSString *)bestMatchFromAppearancesWithNames:(NSArray<NSString *> *)appearances {
    BOOL dark = _cr_appearance_name_is_dark(_name);
    for (NSString *candidate in appearances) {
        if ([candidate isEqualToString:_name]) return candidate;
    }
    for (NSString *candidate in appearances) {
        if (dark ? _cr_appearance_name_is_dark(candidate) : _cr_appearance_name_is_light(candidate)) return candidate;
    }
    return nil;
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSAppearance class]]) return NO;
    return [_name isEqualToString:((NSAppearance *)object)->_name];
}

- (NSUInteger)hash {
    return [_name hash];
}

@end

NSString *NSFileTypeForHFSTypeCode(uint32_t hfsFileTypeCode) {
    (void)hfsFileTypeCode;
    return @"public.folder";
}

@implementation NSTrackingSeparatorToolbarItem

+ (instancetype)trackingSeparatorToolbarItemWithIdentifier:(NSToolbarItemIdentifier)identifier
                                                 splitView:(NSSplitView *)splitView
                                              dividerIndex:(NSInteger)dividerIndex {
    (void)splitView; (void)dividerIndex;
    return [[self alloc] initWithItemIdentifier:identifier];
}

@end

/* --- Debugging aids (see docs/DEBUGGING.md) --- */

#import <glib-unix.h>
#import <signal.h>
#import <string.h>

static void _cr_dump_child(GtkWidget *c, gpointer depth);

static void _cr_dump_widget(GtkWidget *w, int depth) {
    int hmin = 0, hnat = 0, vmin = 0, vnat = 0;
    _cr_gtk_measure(w, GTK_ORIENTATION_HORIZONTAL, -1, &hmin, &hnat);
    _cr_gtk_measure(w, GTK_ORIENTATION_VERTICAL, -1, &vmin, &vnat);
    const char *name = gtk_widget_get_name(w);
    const char *typeName = G_OBJECT_TYPE_NAME(w);
    /* NSView widgets are named after their Objective-C class; GTK's own default is the type name */
    BOOL isView = name && typeName && strcmp(name, typeName) != 0 && name[0] != '\0';
    GdkRectangle b = { 0, 0, 0, 0 };
    GtkWidget *parent = gtk_widget_get_parent(w);
    if (parent) _cr_gtk_bounds(w, parent, &b);
    fprintf(stderr, "[apekitten] %*s%s%s%s%s  alloc=%dx%d+%d+%d  w(min=%d nat=%d)  h(min=%d nat=%d)%s%s%s%s\n",
            depth * 2, "", typeName,
            isView ? " <" : "", isView ? name : "", isView ? ">" : "",
            _cr_gtk_width(w), _cr_gtk_height(w),
            b.x, b.y,
            hmin, hnat, vmin, vnat,
            gtk_widget_get_visible(w) ? "" : "  HIDDEN",
            gtk_widget_get_hexpand(w) ? "  hexpand" : "",
            gtk_widget_get_vexpand(w) ? "  vexpand" : "",
            (hnat > 4000 || vnat > 4000) ? "  <-- HUGE REQUEST" : "");
    /* Hidden subtrees and popovers (menus) are noise; their root line above says they exist */
    if (!gtk_widget_get_visible(w) || GTK_IS_POPOVER(w)) return;
    _cr_gtk_foreach_child(w, _cr_dump_child, GINT_TO_POINTER(depth + 1));
}

static void _cr_dump_child(GtkWidget *c, gpointer depth) {
    _cr_dump_widget(c, GPOINTER_TO_INT(depth));
}

/* Prints every toplevel window and its widget tree to stderr. Callable from gdb. */
void CRDebugDumpWidgetTrees(void) {
    GList *tops = _cr_gtk_toplevels();
    fprintf(stderr, "[apekitten] ---- widget tree dump: %u toplevel(s) ----\n", g_list_length(tops));
    for (GList *l = tops; l; l = l->next) {
        GtkWindow *win = GTK_WINDOW(l->data);
        int dw = 0, dh = 0;
        gtk_window_get_default_size(win, &dw, &dh);
        fprintf(stderr, "[apekitten] window \"%s\" default=%dx%d visible=%d\n",
                gtk_window_get_title(win) ?: "", dw, dh, gtk_widget_get_visible(GTK_WIDGET(win)));
        _cr_dump_widget(GTK_WIDGET(win), 1);
    }
    _cr_gtk_toplevels_free(tops);
    fprintf(stderr, "[apekitten] ---- end of dump ----\n");
}

static gboolean _cr_debug_signal_cb(gpointer data) {
    (void)data;
    CRDebugDumpWidgetTrees();
    return G_SOURCE_CONTINUE;
}

static gboolean _cr_debug_timeout_cb(gpointer data) {
    (void)data;
    CRDebugDumpWidgetTrees();
    return G_SOURCE_REMOVE;
}

/* Called once from -[NSApplication run]; does nothing unless the environment asks for it. */
void _CRDebugInstall(void) {
    const char *delay = getenv("APEKITTEN_DUMP_TREE");
    if (delay && *delay) {
        int secs = atoi(delay);
        g_timeout_add_seconds((guint)(secs > 0 ? secs : 1), _cr_debug_timeout_cb, NULL);
    }
    const char *dbg = getenv("APEKITTEN_DEBUG");
    if ((dbg && *dbg) || (delay && *delay)) {
        g_unix_signal_add(SIGUSR1, _cr_debug_signal_cb, NULL);
    }
}
