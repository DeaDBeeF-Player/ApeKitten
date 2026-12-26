/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Toolbars: NSToolbar, NSToolbarItem and the view which shows them, a row of items which it lays out itself. The looks
 * of the widgets are the backend's (backend/_crb_toolbar.h); no toolkit header or type here.
 */

#import "_CRToolbar.h"
#import "_CRView.h"
#import "_CRViewLayout.h"
#import "_CRWindow.h"
#import "backend/_crb_toolbar.h"
#import "backend/_crb_app.h"
#import "../Foundation/_CRLocalization.h"
#import <objc/runtime.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier = @"NSToolbarSpaceItem";
NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier = @"NSToolbarFlexibleSpaceItem";
NSToolbarItemIdentifier const NSToolbarToggleSidebarItemIdentifier = @"NSToolbarToggleSidebarItem";

@interface NSObject (CRToolbarValidation)
- (BOOL)validateToolbarItem:(NSToolbarItem *)item;
- (BOOL)validateUserInterfaceItem:(id)item;
@end

@interface NSToolbarItem () {
@public
    __weak NSControl *_builtButton; /* the button the toolbar made for an item without a view */
}
@property (nullable, readwrite, weak) NSToolbar *toolbar;
@end

@implementation NSToolbarItem

- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier {
    self = [super init];
    if (self) {
        _itemIdentifier = [itemIdentifier copy];
        _label = @"";
        _enabled = YES;
        _autovalidates = YES;
    }
    return self;
}

/* As in AppKit: an item of no toolbar, enabled. AppKit gives it a copy of the view, made by archiving; views have no
   archives here, and one view cannot be in two items: the copy of an item with a view has none. */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSToolbarItem *copy = [[[self class] alloc] initWithItemIdentifier:_itemIdentifier];
    copy->_label = _label;
    copy->_paletteLabel = _paletteLabel;
    copy->_toolTip = _toolTip;
    copy->_image = _image;
    copy->_target = _target;
    copy->_action = _action;
    copy->_minSize = _minSize;
    copy->_maxSize = _maxSize;
    copy->_visibilityPriority = _visibilityPriority;
    copy->_bordered = _bordered;
    copy->_autovalidates = _autovalidates;
    return copy;
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    NSControl *control = _builtButton;
    if (!control && [_view isKindOfClass:[NSControl class]]) control = (NSControl *)_view;
    if (control && control.enabled != enabled) control.enabled = enabled;
}

/* The view which shows the item: its own, or the button the toolbar made for it (nil before the toolbar is shown) */
- (NSView *)_shownView {
    return _view ?: _builtButton;
}

- (void)validate {
    if (_view || !_action) return; /* AppKit leaves an item with a view of its own (or without an action) alone */
    id target = _target ?: _CRTargetForAction(_action, nil);
    BOOL enabled;
    if ([target respondsToSelector:@selector(validateToolbarItem:)]) {
        enabled = [target validateToolbarItem:self];
    } else if ([target respondsToSelector:@selector(validateUserInterfaceItem:)]) {
        enabled = [target validateUserInterfaceItem:self];
    } else {
        enabled = target != nil && [target respondsToSelector:_action];
    }
    if (enabled != _enabled) self.enabled = enabled;
}

@end

@implementation NSTrackingSeparatorToolbarItem

+ (instancetype)trackingSeparatorToolbarItemWithIdentifier:(NSToolbarItemIdentifier)identifier
                                                 splitView:(NSSplitView *)splitView
                                              dividerIndex:(NSInteger)dividerIndex {
    (void)splitView; (void)dividerIndex;
    return [[self alloc] initWithItemIdentifier:identifier];
}

@end

/* --- The toolbar: a row of items laid out like AppKit does it. Fixed items keep their size; a flexible space,
   or a view with an upper width bound ("width <= 10000", the macOS way to say "fill the toolbar"), shares
   what is left. --- */

@interface _CRToolbarSlot : NSObject {
@public
    __weak NSView *view;   /* nil for a space */
    int baseWidth;         /* the width the item asks for */
    int maxWidth;          /* 0: unbounded */
    BOOL flexible;
    BOOL withPicture;      /* a button with a picture over its label */
    BOOL selects;          /* a button whose click selects the item */
}
@end

@implementation _CRToolbarSlot
@end

/* The size an item view asks for. A custom view which asks for no height (no intrinsic height, no height constraint)
   keeps the height of its frame, as in AppKit, where the toolbar item is as high as the view was made; the toolkit's
   preferred height of such a view is the little its own drawing needs (13 pt for a slider of a program's own in a
   26 pt view), and the subviews of a view that is shorter than they are are cut off. */
static void _cr_toolbar_item_size(NSView *view, int *w, int *h) {
    [view _preferredAutoLayoutSizeWidth:w height:h];
    int reqW = 0, reqH = 0;
    [view _requestedSizeWidth:&reqW height:&reqH];
    int frameH = (int)view.frame.size.height;
    if (reqH <= 0 && frameH > *h) *h = frameH;
}

@interface _CRToolbarView : NSView
- (void)addSpaceWidth:(int)width flexible:(BOOL)flexible;
- (void)addItemView:(NSView *)view minSize:(NSSize)minSize maxSize:(NSSize)maxSize withPicture:(BOOL)withPicture
            selects:(BOOL)selects;
@end

@implementation _CRToolbarView {
    NSMutableArray<_CRToolbarSlot *> *_slots;
    int _barHeight;
}

/* The controls of an item are in the toolbar now, which Tab passes over */
static void _cr_update_tab_stops(NSView *view) {
    CRViewPeer peer = [view _peer];
    if (peer) _crb_view_update_tab_stop(peer, (__bridge void *)view);
    for (NSView *sub in view.subviews) _cr_update_tab_stops(sub);
}

enum { kToolbarMargin = 6, kToolbarSpacing = 6, kToolbarVPad = 4, kToolbarMinHeight = 38 };

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _slots = [NSMutableArray array];
        _barHeight = kToolbarMinHeight;
        if (_peer) {
            _crb_toolbar_set_expands(_peer, YES);
            _crb_view_set_size_request(_peer, -1, _barHeight);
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

- (void)addItemView:(NSView *)view minSize:(NSSize)minSize maxSize:(NSSize)maxSize withPicture:(BOOL)withPicture
            selects:(BOOL)selects {
    [self addSubview:view];
    CRViewPeer w = [view _peer];
    if (w) { /* the toolbar places the item; a view must not stretch itself */
        _crb_toolbar_set_expands(w, NO);
    }
    int prefW = 0, prefH = 0;
    _cr_toolbar_item_size(view, &prefW, &prefH);
    if (minSize.width > prefW) prefW = (int)minSize.width;

    _CRToolbarSlot *s = [[_CRToolbarSlot alloc] init];
    s->view = view;
    s->withPicture = withPicture;
    s->selects = selects;
    s->baseWidth = prefW;
    s->maxWidth = [view _maxRequestedWidth];
    if (maxSize.width > 0.0 && maxSize.width < 100000.0 && (s->maxWidth == 0 || (int)maxSize.width < s->maxWidth)) {
        s->maxWidth = (int)maxSize.width;
    }
    s->flexible = s->maxWidth > s->baseWidth;
    [_slots addObject:s];
    _cr_update_tab_stops(view);

    if (prefH + 2 * kToolbarVPad > _barHeight) {
        _barHeight = prefH + 2 * kToolbarVPad;
        if (_peer) _crb_view_set_size_request(_peer, -1, _barHeight);
    }
}

- (BOOL)_itemSelects:(NSView *)view {
    for (_CRToolbarSlot *s in _slots) {
        if (s->view == view) return s->selects;
    }
    return NO;
}

/* The space after a slot: 1 pt between two items that have a picture over a label (the preferences style; measured
   on macOS: the items are 48 pt high and 1 pt apart) */
static int _cr_toolbar_gap(_CRToolbarSlot *a, _CRToolbarSlot *b) {
    if (a && b && a->view && b->view && a->withPicture && b->withPicture) return 1;
    return kToolbarSpacing;
}

/* The width the items need, with the spaces and margins */
- (int)_leastWidth {
    NSUInteger n = _slots.count;
    if (n == 0) return 0;
    int width = 2 * kToolbarMargin;
    for (NSUInteger i = 0; i < n; i++) {
        width += _slots[i]->baseWidth;
        if (i + 1 < n) width += _cr_toolbar_gap(_slots[i], _slots[i + 1]);
    }
    return width;
}

/* The window is no narrower than the items need. In AppKit it can be: the items which do not fit go into a menu at the
   end of the toolbar; there is none here, they would be cut off. */
- (void)_measureOwnLayoutVertical:(BOOL)vertical minimum:(int *)minimum natural:(int *)natural {
    *minimum = *natural = vertical ? 0 : [self _leastWidth];
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    NSUInteger n = _slots.count;
    if (n == 0) return;
    int *widths = calloc(n, sizeof(int));
    if (!widths) return;

    int used = [self _leastWidth];
    for (NSUInteger i = 0; i < n; i++) widths[i] = _slots[i]->baseWidth;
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
            _cr_toolbar_item_size(s->view, &prefW, &prefH);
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

@interface NSToolbar (CRSelection)
- (void)_registerItemView:(NSView *)view forIdentifier:(NSToolbarItemIdentifier)identifier;
@end

/* After an event, a change of the key window or a toolbar shown, the toolbars of the windows are validated, once, from
   the main loop: as AppKit does in -[NSWindow update] */
static BOOL g_toolbarValidationDue;

void _CRToolbarsNeedValidation(void) {
    if (g_toolbarValidationDue) return;
    g_toolbarValidationDue = YES;
    _crb_app_perform_when_idle(^{
        g_toolbarValidationDue = NO;
        for (NSWindow *window in _CRAllWindows()) {
            NSToolbar *toolbar = window.toolbar;
            if (toolbar.visible && window.isVisible) [toolbar validateVisibleItems];
        }
    });
}

@implementation NSToolbar {
    NSMutableDictionary<NSString *, NSView *> *_itemViews; /* the views built for the items, by identifier */
    NSMutableArray<NSToolbarItem *> *_items;               /* nil until the delegate was asked */
}

- (void)setDelegate:(id<NSToolbarDelegate>)delegate {
    if (_delegate == delegate) return;
    _delegate = delegate;
    _items = nil; /* the new delegate names the items */
}

/* The item for an identifier: the delegate makes it; the spaces are the toolbar's own */
- (NSToolbarItem *)_makeItemWithIdentifier:(NSToolbarItemIdentifier)ident {
    NSToolbarItem *item = nil;
    if (![ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier] &&
        ![ident isEqualToString:NSToolbarSpaceItemIdentifier]) {
        id<NSToolbarDelegate> del = _delegate;
        if ([del respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
            item = [del toolbar:self itemForItemIdentifier:ident willBeInsertedIntoToolbar:YES];
        }
    }
    /* (also the sidebar button, which the delegate does not make: the toolbar shows its own) */
    if (!item && ([ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier] ||
                  [ident isEqualToString:NSToolbarSpaceItemIdentifier] ||
                  [ident isEqualToString:NSToolbarToggleSidebarItemIdentifier])) {
        item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    }
    item.toolbar = self;
    return item;
}

/* The items, asked of the delegate the first time; nil without a delegate which names them (as in AppKit, it has to
   name the allowed items too) */
- (NSMutableArray<NSToolbarItem *> *)_loadedItems {
    if (_items) return _items;
    id<NSToolbarDelegate> del = _delegate;
    if (!del || ![del respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)] ||
        ![del respondsToSelector:@selector(toolbarAllowedItemIdentifiers:)] ||
        ![del respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        return nil;
    }
    _items = [NSMutableArray array];
    for (NSToolbarItemIdentifier ident in [del toolbarDefaultItemIdentifiers:self]) {
        NSToolbarItem *item = [self _makeItemWithIdentifier:ident];
        if (item) [_items addObject:item];
    }
    return _items;
}

- (NSArray<NSToolbarItem *> *)items {
    return [[self _loadedItems] copy] ?: @[];
}

- (NSArray<NSToolbarItem *> *)visibleItems {
    return _visible ? self.items : @[];
}

/* The windows which show the toolbar build it again */
- (void)_itemsChanged {
    for (NSWindow *window in _CRAllWindows()) {
        if (window.toolbar == self) window.toolbar = self;
    }
}

- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier atIndex:(NSInteger)index {
    NSMutableArray<NSToolbarItem *> *items = [self _loadedItems];
    if (!items || !itemIdentifier || index < 0 || (NSUInteger)index > items.count) return;
    NSToolbarItem *item = [self _makeItemWithIdentifier:itemIdentifier];
    if (!item) return;
    [items insertObject:item atIndex:(NSUInteger)index];
    [self _itemsChanged];
}

- (void)removeItemAtIndex:(NSInteger)index {
    NSMutableArray<NSToolbarItem *> *items = [self _loadedItems];
    if (!items || index < 0 || (NSUInteger)index >= items.count) return;
    NSToolbarItem *item = items[(NSUInteger)index];
    [items removeObjectAtIndex:(NSUInteger)index];
    [_itemViews removeObjectForKey:item.itemIdentifier];
    item.toolbar = nil;
    [self _itemsChanged];
}

- (void)validateVisibleItems {
    for (NSToolbarItem *item in self.visibleItems) {
        if (item.autovalidates) [item validate];
    }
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

/* Marks the selected item's button, as AppKit highlights it */
- (void)_updateSelection {
    for (NSString *ident in _itemViews) {
        CRViewPeer w = [_itemViews[ident] _peer];
        if (!w) continue;
        _crb_toolbar_item_set_selected(w, [ident isEqualToString:_selectedItemIdentifier ?: @""]);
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

@end

/* The picture of the sidebar button: a rounded rectangle with a divider and the left pane filled ("sidebar left"),
   drawn here (a template, 16 pt like most pictures of toolbar buttons), as the platform has no symbol fonts */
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

BOOL _CRToolbarKeepsFromTab(NSView *view) {
    for (NSView *bar = view.superview, *item = view; bar; item = bar, bar = bar.superview) {
        if ([bar isKindOfClass:[_CRToolbarView class]]) return ![(_CRToolbarView *)bar _itemSelects:item];
    }
    return NO;
}

NSView *_CRToolbarCreateView(NSToolbar *toolbar, NSMutableArray *retainedItems) {
    if (!toolbar) return nil;
    id<NSToolbarDelegate> del = toolbar.delegate;
    /* as in AppKit, the delegate has to name the allowed items too: without that the toolbar stays empty
       (-_loadedItems); the items are made once, and built into a view each time the window builds its chrome */
    NSArray<NSToolbarItem *> *items = toolbar.items;
    if (items.count == 0) return nil;

    NSArray<NSToolbarItemIdentifier> *selectable = nil;
    if ([del respondsToSelector:@selector(toolbarSelectableItemIdentifiers:)]) {
        selectable = [del toolbarSelectableItemIdentifiers:toolbar];
    }

    _CRToolbarView *bar = [[_CRToolbarView alloc] initWithFrame:NSZeroRect];
    for (NSToolbarItem *cached in items) {
        NSToolbarItemIdentifier ident = cached.itemIdentifier;
        if ([ident isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) {
            [bar addSpaceWidth:0 flexible:YES];
            continue;
        }
        if ([ident isEqualToString:NSToolbarSpaceItemIdentifier]) {
            [bar addSpaceWidth:12 flexible:NO];
            continue;
        }
        /* the toolbar's own sidebar button stands for an item which the delegate did not make */
        NSToolbarItem *item = (object_getClass(cached) == [NSToolbarItem class] && !cached.view && !cached.action &&
                               [ident isEqualToString:NSToolbarToggleSidebarItemIdentifier])
                                  ? nil
                                  : cached;
        if (!item && [ident isEqualToString:NSToolbarToggleSidebarItemIdentifier]) {
            /* The system's sidebar button: the delegate does not provide it. It sends toggleSidebar: down the
               responder chain, to the split view controller. A one-segment control of the kind which
               programs put into toolbars as buttons (rounded, momentary, 24 pt segment, template picture), so that
               it has their size, shape and states; only the picture differs. */
            NSSegmentedControl *button = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 24, 24)];
            button.segmentStyle = NSSegmentStyleRounded;
            button.trackingMode = NSSegmentSwitchTrackingMomentary;
            button.segmentCount = 1;
            [button setImage:_cr_sidebar_glyph() forSegment:0];
            [button setImageScaling:NSImageScaleProportionallyUpOrDown forSegment:0];
            [button setWidth:24 forSegment:0];
            [button setToolTip:_CRLocalized(@"Show or hide the sidebar") forSegment:0];
            button.target = nil;
            button.action = @selector(toggleSidebar:);
            CRViewPeer bw = [button _peer];
            if (bw) {
                _crb_toolbar_style_sidebar_toggle(bw);
                [toolbar _registerItemView:button forIdentifier:ident];
                [bar addItemView:button minSize:NSZeroSize maxSize:NSZeroSize withPicture:NO selects:NO];
            }
            if (retainedItems) [retainedItems addObject:button];
            continue;
        }
        if (!item) continue;
        if (retainedItems) [retainedItems addObject:item];
        /* Tracking separators align the toolbar with a split view divider; here there is nothing to track */
        if ([item isKindOfClass:[NSTrackingSeparatorToolbarItem class]]) continue;

        NSView *view = item.view;
        BOOL withPicture = NO, selects = NO;
        if (!view || ![view _peer]) {
            NSButton *button = [NSButton buttonWithTitle:item.label ?: @"" target:item.target action:item.action];
            CRViewPeer bw = [button _peer];
            if (bw) _crb_toolbar_style_button(bw);
            /* An item with a picture shows it above its label, like the preferences toolbars of macOS */
            if (bw && item.image) withPicture = _crb_toolbar_button_set_picture(bw, item.image, item.label);
            if (bw && selectable && [selectable containsObject:ident]) {
                _crb_toolbar_button_selects(bw, toolbar, ident);
                selects = YES;
            }
            button.enabled = item.enabled;
            item->_builtButton = button;
            view = button;
        }
        [toolbar _registerItemView:view forIdentifier:ident];
        [bar addItemView:view minSize:item.minSize maxSize:item.maxSize withPicture:withPicture selects:selects];
    }
    if (retainedItems) [retainedItems addObject:bar]; /* keeps the view alive with the window */
    _CRToolbarsNeedValidation();
    return bar;
}
