/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSTabViewItem and NSTabView, over the peer of a tab view (backend/_crb_container.h); no toolkit header or type.
 *
 * The selection and the delegate's calls are decided here. As in AppKit, only the page of the selected item is a subview:
 * the others have no superview and no window.
 */

#import "_CRContainers.h"
#import "_CRView.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSTabViewItem ()
@property (nullable, nonatomic, readwrite, weak) NSTabView *tabView;
@end

@interface NSTabView (CRItems)
- (void)_itemLabelChanged:(NSTabViewItem *)item;
- (void)_itemViewChanged:(NSTabViewItem *)item;
- (void)_pageSwitched:(NSInteger)index;
@end

@implementation NSTabViewItem

- (instancetype)init {
    return [self initWithIdentifier:nil];
}

- (instancetype)initWithIdentifier:(id)identifier {
    self = [super init];
    if (self) {
        _identifier = identifier;
        _label = @"";
        /* As in AppKit, an item has a view of its own (a container for the page's content) until one is set */
        _view = [[NSView alloc] initWithFrame:NSZeroRect];
    }
    return self;
}

- (void)setLabel:(NSString *)label {
    _label = [label copy] ?: @"";
    [_tabView _itemLabelChanged:self];
}

- (void)setView:(NSView *)view {
    if (_view == view) return;
    _view = view;
    [_tabView _itemViewChanged:self];
}

@end

@implementation NSTabView {
    NSMutableArray<NSTabViewItem *> *_items;
    NSInteger _selected; /* -1: none */
    NSView *_shownPage;
    BOOL _updating; /* the backend's peer is being changed: what it reports is our own doing */
}

- (CRViewPeer)_createPeer {
    return _crb_tab_view_create();
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = [NSMutableArray array];
        _selected = -1;
        _tabPosition = NSTabPositionTop;
        _tabViewBorderType = NSTabViewBorderTypeBezel;
        _drawsBackground = YES;
        if (_peer) _crb_tab_view_set_owner(_peer, (__bridge void *)self);
    }
    return self;
}

- (void)dealloc {
    if (_peer) _crb_tab_view_set_owner(_peer, NULL);
}

- (BOOL)isFlipped { return YES; }

/* --- Geometry --- */

- (void)_contentInsets:(CGFloat *)content alignment:(CGFloat *)alignment {
    for (int i = 0; i < 4; i++) content[i] = alignment[i] = 0;
    if (_peer) _crb_tab_view_insets(_peer, content, alignment);
}

- (NSRect)contentRect {
    CGFloat c[4], a[4]; /* top, left, bottom, right */
    [self _contentInsets:c alignment:a];
    NSSize size = self.bounds.size;
    CGFloat width = size.width - c[1] - c[3], height = size.height - c[0] - c[2];
    return NSMakeRect(c[1], c[0], width > 0 ? width : 0, height > 0 ? height : 0);
}

- (NSEdgeInsets)alignmentRectInsets {
    CGFloat c[4], a[4];
    [self _contentInsets:c alignment:a];
    return NSEdgeInsetsMake(a[0], a[1], a[2], a[3]);
}

- (NSSize)minimumSize {
    int width = 0, height = 0;
    if (_peer) {
        _crb_view_measure(_peer, NO, -1, &width, NULL);
        _crb_view_measure(_peer, YES, -1, &height, NULL);
    }
    return NSMakeSize(width, height);
}

- (void)_layoutSubviewsWidth:(int)W height:(int)H {
    (void)W;
    (void)H;
    NSRect r = self.contentRect;
    [_shownPage _allocateInParentX:(int)r.origin.x y:(int)r.origin.y width:(int)r.size.width height:(int)r.size.height];
}

/* A toolkit which places the page itself (GTK's notebook) has done it by now: the page's frame says where */
- (void)_notePagePlace {
    NSSize size = _shownPage.frame.size;
    [_shownPage _noteAllocatedWidth:(int)size.width height:(int)size.height];
}

- (void)_allocateInParentX:(int)x y:(int)y width:(int)w height:(int)h {
    [super _allocateInParentX:x y:y width:w height:h];
    [self _notePagePlace];
}

- (void)_styleChanged {
    if (!_peer) return;
    _crb_tab_view_set_style(_peer, (NSInteger)_tabPosition, (NSInteger)_tabViewBorderType);
    [self _invalidateAutoLayout];
}

- (void)setTabPosition:(NSTabPosition)tabPosition {
    _tabPosition = tabPosition;
    [self _styleChanged];
}

- (void)setTabViewBorderType:(NSTabViewBorderType)tabViewBorderType {
    _tabViewBorderType = tabViewBorderType;
    [self _styleChanged];
}

- (NSTabViewType)tabViewType {
    switch (_tabPosition) {
        case NSTabPositionTop: return NSTopTabsBezelBorder;
        case NSTabPositionLeft: return NSLeftTabsBezelBorder;
        case NSTabPositionBottom: return NSBottomTabsBezelBorder;
        case NSTabPositionRight: return NSRightTabsBezelBorder;
        case NSTabPositionNone: break;
    }
    if (_tabViewBorderType == NSTabViewBorderTypeBezel) return NSNoTabsBezelBorder;
    return _tabViewBorderType == NSTabViewBorderTypeLine ? NSNoTabsLineBorder : NSNoTabsNoBorder;
}

- (void)setTabViewType:(NSTabViewType)tabViewType {
    static const NSTabPosition positions[] = { NSTabPositionTop, NSTabPositionLeft, NSTabPositionBottom,
                                               NSTabPositionRight };
    if (tabViewType <= NSRightTabsBezelBorder) {
        _tabPosition = positions[tabViewType];
        _tabViewBorderType = NSTabViewBorderTypeBezel;
    } else {
        _tabPosition = NSTabPositionNone;
        _tabViewBorderType = tabViewType == NSNoTabsBezelBorder ? NSTabViewBorderTypeBezel
                             : tabViewType == NSNoTabsLineBorder ? NSTabViewBorderTypeLine
                                                                 : NSTabViewBorderTypeNone;
    }
    [self _styleChanged];
}

/* --- The pages --- */

/* Makes the page of the item at index (-1: none) the one which is shown */
- (void)_show:(NSInteger)index {
    NSView *page = index >= 0 ? _items[(NSUInteger)index].view : nil;
    _selected = index;
    if (page != _shownPage) {
        NSView *old = _shownPage;
        _shownPage = page;
        if (old && [_subviews containsObject:old]) {
            [_subviews removeObject:old];
            [old _setSuperview:nil];
        }
        if (page) {
            [_subviews addObject:page];
            [page _setSuperview:self];
        }
        /* only the shown page asks for room: both are measured again */
        if ([old _peer]) _crb_view_queue_layout([old _peer]);
        if ([page _peer]) _crb_view_queue_layout([page _peer]);
    }
    if (_peer && index >= 0) {
        _updating = YES;
        _crb_tab_view_select(_peer, index);
        _updating = NO;
    }
    [self _notePagePlace];
    [self _invalidateAutoLayout];
}

- (void)_peerInsert:(NSTabViewItem *)item atIndex:(NSInteger)index {
    if (!_peer) return;
    _updating = YES;
    _crb_tab_view_insert(_peer, item.view ? [item.view _peer] : NULL, item.label, index);
    _updating = NO;
}

- (void)_peerRemove:(NSInteger)index {
    if (!_peer) return;
    _updating = YES;
    _crb_tab_view_remove(_peer, index);
    _updating = NO;
}

- (void)_itemLabelChanged:(NSTabViewItem *)item {
    NSInteger index = [self indexOfTabViewItem:item];
    if (index == NSNotFound || !_peer) return;
    _crb_tab_view_set_label(_peer, index, item.label);
    [self _invalidateAutoLayout];
}

- (void)_itemViewChanged:(NSTabViewItem *)item {
    NSInteger index = [self indexOfTabViewItem:item];
    if (index == NSNotFound) return;
    [item.view removeFromSuperview];
    [self _peerRemove:index];
    [self _peerInsert:item atIndex:index];
    [self _show:_selected];
}

/* --- Selection --- */

- (BOOL)_delegateAllows:(NSTabViewItem *)item {
    id<NSTabViewDelegate> delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(tabView:shouldSelectTabViewItem:)]) return YES;
    return [delegate tabView:self shouldSelectTabViewItem:item];
}

- (void)_switchTo:(NSInteger)index {
    NSTabViewItem *item = _items[(NSUInteger)index];
    id<NSTabViewDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(tabView:willSelectTabViewItem:)]) {
        [delegate tabView:self willSelectTabViewItem:item];
    }
    index = [self indexOfTabViewItem:item];
    if (index == NSNotFound) return; /* the delegate has removed it */
    [self _show:index];
    if ([delegate respondsToSelector:@selector(tabView:didSelectTabViewItem:)]) {
        [delegate tabView:self didSelectTabViewItem:item];
    }
}

/* What the backend says: the user picked a tab */
- (void)_pageSwitched:(NSInteger)index {
    if (_updating || index == _selected) return;
    [self selectTabViewItemAtIndex:index];
    if (_selected != index && _selected >= 0 && _peer) {
        _updating = YES;
        _crb_tab_view_select(_peer, _selected);
        _updating = NO;
    }
}

/* AppKit raises for an index which is out of range; nothing happens here */
- (void)selectTabViewItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count || index == _selected) return;
    if (![self _delegateAllows:_items[(NSUInteger)index]]) return;
    [self _switchTo:index];
}

- (void)selectTabViewItem:(NSTabViewItem *)tabViewItem {
    NSInteger index = [self indexOfTabViewItem:tabViewItem];
    if (index != NSNotFound) [self selectTabViewItemAtIndex:index];
}

- (void)selectTabViewItemWithIdentifier:(id)identifier {
    NSInteger index = [self indexOfTabViewItemWithIdentifier:identifier];
    if (index != NSNotFound) [self selectTabViewItemAtIndex:index];
}

- (void)selectFirstTabViewItem:(id)sender {
    (void)sender;
    [self selectTabViewItemAtIndex:0];
}
- (void)selectLastTabViewItem:(id)sender {
    (void)sender;
    [self selectTabViewItemAtIndex:(NSInteger)_items.count - 1];
}
- (void)selectNextTabViewItem:(id)sender {
    (void)sender;
    [self selectTabViewItemAtIndex:_selected + 1];
}
- (void)selectPreviousTabViewItem:(id)sender {
    (void)sender;
    [self selectTabViewItemAtIndex:_selected - 1];
}

- (NSTabViewItem *)selectedTabViewItem {
    if (_selected < 0 || (NSUInteger)_selected >= _items.count) return nil;
    return _items[(NSUInteger)_selected];
}

/* --- Items --- */

- (NSArray<NSTabViewItem *> *)tabViewItems { return [_items copy]; }
- (void)setTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    while (_items.count > 0) {
        [self removeTabViewItem:_items.lastObject];
    }
    for (NSTabViewItem *item in tabViewItems) {
        [self addTabViewItem:item];
    }
}
- (NSInteger)numberOfTabViewItems { return (NSInteger)_items.count; }

- (void)addTabViewItem:(NSTabViewItem *)tabViewItem {
    [self insertTabViewItem:tabViewItem atIndex:(NSInteger)_items.count];
}

- (void)_countChanged {
    [self _invalidateAutoLayout];
    id<NSTabViewDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(tabViewDidChangeNumberOfTabViewItems:)]) {
        [delegate tabViewDidChangeNumberOfTabViewItems:self];
    }
}

- (void)insertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(NSInteger)index {
    if (!tabViewItem || [self indexOfTabViewItem:tabViewItem] != NSNotFound) return;
    if (index < 0 || (NSUInteger)index > _items.count) index = (NSInteger)_items.count;
    [_items insertObject:tabViewItem atIndex:(NSUInteger)index];
    tabViewItem.tabView = self;
    [tabViewItem.view removeFromSuperview];
    if (_selected >= index) _selected++;
    [self _peerInsert:tabViewItem atIndex:index == (NSInteger)_items.count - 1 ? -1 : index];
    if (_selected < 0) {
        if ([self _delegateAllows:tabViewItem]) [self _switchTo:index];
    } else {
        [self _show:_selected];
    }
    [self _countChanged];
}

- (void)removeTabViewItem:(NSTabViewItem *)tabViewItem {
    NSInteger index = [self indexOfTabViewItem:tabViewItem];
    if (index == NSNotFound) return;
    if (index == _selected) {
        /* the one before takes the selection, or the one after the first */
        if (_items.count > 1) {
            NSInteger next = index > 0 ? index - 1 : 1;
            [self _delegateAllows:_items[(NSUInteger)next]]; /* asked, but there is no staying */
            [self _switchTo:next];
        } else {
            [self _show:-1];
        }
        index = [self indexOfTabViewItem:tabViewItem];
        if (index == NSNotFound) return;
    }
    [_items removeObjectAtIndex:(NSUInteger)index];
    tabViewItem.tabView = nil;
    if (_selected > index) _selected--;
    [self _peerRemove:index];
    if (_selected >= 0) [self _show:_selected];
    [self _countChanged];
}

- (NSTabViewItem *)tabViewItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

- (NSInteger)indexOfTabViewItem:(NSTabViewItem *)tabViewItem {
    if (!tabViewItem) return NSNotFound;
    NSUInteger idx = [_items indexOfObject:tabViewItem];
    return idx == (NSUInteger)NSNotFound ? NSNotFound : (NSInteger)idx;
}

- (NSInteger)indexOfTabViewItemWithIdentifier:(id)identifier {
    for (NSUInteger i = 0; i < _items.count; i++) {
        if ([_items[i].identifier isEqual:identifier]) return (NSInteger)i;
    }
    return NSNotFound;
}

- (NSTabViewItem *)tabViewItemAtPoint:(NSPoint)point {
    return _peer ? [self tabViewItemAtIndex:_crb_tab_view_item_at(_peer, point.x, point.y)] : nil;
}

@end

void _CRTabViewPageSwitched(void *tabView, NSInteger index) {
    [(__bridge NSTabView *)tabView _pageSwitched:index];
}
