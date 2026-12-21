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
#import <objc/runtime.h>
#import <stdlib.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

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
}
@end

@implementation _CRToolbarSlot
@end

/* The size an item view asks for. A custom view which asks for no height (no intrinsic height, no height constraint)
   keeps the height of its frame, as in AppKit, where the toolbar item is as high as the view was made; the toolkit's
   preferred height of such a view is the little its own drawing needs (the seekbar of DeaDBeeF: 13 pt for a 26 pt
   view), and the subviews of a view that is shorter than they are are cut off. */
static void _cr_toolbar_item_size(NSView *view, int *w, int *h) {
    [view _preferredAutoLayoutSizeWidth:w height:h];
    int reqW = 0, reqH = 0;
    [view _requestedSizeWidth:&reqW height:&reqH];
    int frameH = (int)view.frame.size.height;
    if (reqH <= 0 && frameH > *h) *h = frameH;
}

@interface _CRToolbarView : NSView
- (void)addSpaceWidth:(int)width flexible:(BOOL)flexible;
- (void)addItemView:(NSView *)view minSize:(NSSize)minSize maxSize:(NSSize)maxSize withPicture:(BOOL)withPicture;
@end

@implementation _CRToolbarView {
    NSMutableArray<_CRToolbarSlot *> *_slots;
    int _barHeight;
    int _narrowestWidth; /* of the bar with a layout that had room for its items (0: none yet) */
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

- (void)addItemView:(NSView *)view minSize:(NSSize)minSize maxSize:(NSSize)maxSize withPicture:(BOOL)withPicture {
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
    s->baseWidth = prefW;
    s->maxWidth = [view _maxRequestedWidth];
    if (maxSize.width > 0.0 && maxSize.width < 100000.0 && (s->maxWidth == 0 || (int)maxSize.width < s->maxWidth)) {
        s->maxWidth = (int)maxSize.width;
    }
    s->flexible = s->maxWidth > s->baseWidth;
    [_slots addObject:s];

    if (prefH + 2 * kToolbarVPad > _barHeight) {
        _barHeight = prefH + 2 * kToolbarVPad;
        if (_peer) _crb_view_set_size_request(_peer, -1, _barHeight);
    }
}

/* The space after a slot: 1 pt between two items that have a picture over a label (the preferences style; measured
   on macOS: the items are 48 pt high and 1 pt apart) */
static int _cr_toolbar_gap(_CRToolbarSlot *a, _CRToolbarSlot *b) {
    if (a && b && a->view && b->view && a->withPicture && b->withPicture) return 1;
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
    /* The items of a preferences toolbar (pictures over labels) are centred, but in the narrowest window they were
       laid out in: a Preferences window changes its width with each pane, and the toolbar must stay where it is
       (the window keeps its top left) instead of moving by half of every change. */
    int withPictures = 0, others = 0;
    for (NSUInteger i = 0; i < n; i++) {
        if (!_slots[i]->view) continue;
        if (_slots[i]->withPicture) withPictures++;
        else others++;
    }
    BOOL pictures = withPictures > 0 && others == 0;
    int layoutW = W;
    if (pictures && W >= used) {
        if (_narrowestWidth <= 0 || W < _narrowestWidth) _narrowestWidth = W;
        layoutW = _narrowestWidth;
    }
    int free_ = layoutW - used;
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

- (void)removeItemAtIndex:(NSInteger)index {
    (void)index;
}

@end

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

NSView *_CRToolbarCreateView(NSToolbar *toolbar, NSMutableArray *retainedItems) {
    if (!toolbar) return nil;
    id<NSToolbarDelegate> del = toolbar.delegate;
    /* as in AppKit, the delegate has to name the allowed items too: without that the toolbar stays empty */
    if (!del || ![del respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)] ||
        ![del respondsToSelector:@selector(toolbarAllowedItemIdentifiers:)] ||
        ![del respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        return nil;
    }
    NSArray<NSToolbarItemIdentifier> *ids = [del toolbarDefaultItemIdentifiers:toolbar];
    if (!ids || ids.count == 0) return nil;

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
            CRViewPeer bw = [button _peer];
            if (bw) {
                _crb_toolbar_style_sidebar_toggle(bw);
                [toolbar _registerItemView:button forIdentifier:ident];
                [bar addItemView:button minSize:NSZeroSize maxSize:NSZeroSize withPicture:NO];
            }
            if (retainedItems) [retainedItems addObject:button];
            continue;
        }
        if (!item) continue;
        if (retainedItems) [retainedItems addObject:item];
        /* Tracking separators align the toolbar with a split view divider; here there is nothing to track */
        if ([item isKindOfClass:[NSTrackingSeparatorToolbarItem class]]) continue;

        NSView *view = item.view;
        BOOL withPicture = NO;
        if (!view || ![view _peer]) {
            NSButton *button = [NSButton buttonWithTitle:item.label ?: @"" target:item.target action:item.action];
            CRViewPeer bw = [button _peer];
            if (bw) _crb_toolbar_style_button(bw);
            /* An item with a picture shows it above its label, like the preferences toolbars of macOS */
            if (bw && item.image) withPicture = _crb_toolbar_button_set_picture(bw, item.image, item.label);
            if (bw && selectable && [selectable containsObject:ident]) {
                _crb_toolbar_button_selects(bw, toolbar, ident);
            }
            view = button;
        }
        [toolbar _registerItemView:view forIdentifier:ident];
        [bar addItemView:view minSize:item.minSize maxSize:item.maxSize withPicture:withPicture];
    }
    if (retainedItems) [retainedItems addObject:bar]; /* keeps the view alive with the window */
    return bar;
}
