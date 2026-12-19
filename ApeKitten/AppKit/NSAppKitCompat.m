/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <math.h>
#import <stdlib.h>

NSFontTextStyle const NSFontTextStyleTitle1 = @"NSFontTextStyleTitle1";
NSFontTextStyle const NSFontTextStyleTitle3 = @"NSFontTextStyleTitle3";
NSFontTextStyle const NSFontTextStyleBody = @"NSFontTextStyleBody";

NSString *const NSBaselineOffsetAttributeName = @"NSBaselineOffset";
NSString *const NSFilenamesPboardType = @"NSFilenamesPboardType";
NSString *const NSStringPboardType = @"public.utf8-plain-text";

NSString *const NSViewFrameDidChangeNotification = @"NSViewFrameDidChangeNotification";
NSString *const NSViewBoundsDidChangeNotification = @"NSViewBoundsDidChangeNotification";

/* --- TableRowView --- */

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

NSString *NSFileTypeForHFSTypeCode(uint32_t hfsFileTypeCode) {
    (void)hfsFileTypeCode;
    return @"public.folder";
}

