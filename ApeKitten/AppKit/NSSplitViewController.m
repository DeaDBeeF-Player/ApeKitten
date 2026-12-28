/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSSplitViewItem and NSSplitViewController, which configure the panes of an NSSplitView; no toolkit header or type */

#import "_CRAnimation.h"
#import "_CRContainers.h"
#import "../Foundation/_CRLocalization.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSSplitViewController ()
- (void)_applyItem:(NSSplitViewItem *)item;
@end

@interface NSSplitViewItem ()
- (BOOL)_slides;
- (void)_endSlide;
@end

@implementation NSSplitViewItem {
    __weak NSSplitViewController *_controller; /* set when the item is added to a controller */
    NSSplitViewItemBehavior _itemBehavior;
    BOOL _slides;     /* the pane is on its way to what _collapsed says */
    BOOL _slideBegins; /* setCollapsed: is called for a slide */
}

@synthesize animations = _animations;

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
    if (_slideBegins) return;
    _slides = NO;
    [_controller _applyItem:self];
    _CRAnimationValueWasSet(self, @"collapsed");
}

- (BOOL)_slides { return _slides; }

#pragma mark Animation

- (instancetype)animator { return _CRAnimatorOf(self); }

- (id)animationForKey:(NSAnimatablePropertyKey)key {
    return self.animations[key] ?: [[self class] defaultAnimationForKey:key];
}

/* As AppKit (measured with macOS 27) */
+ (id)defaultAnimationForKey:(NSAnimatablePropertyKey)key {
    if (![key isEqualToString:@"collapsed"]) return nil;
    CABasicAnimation *animation = [CABasicAnimation animation];
    animation.duration = 0.25;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    return animation;
}

- (NSWindow *)_crWindow { return _controller.splitView.window; }

- (id)_crAnimatedValueForKey:(NSString *)key {
    if (![key isEqualToString:@"collapsed"]) return [super _crAnimatedValueForKey:key];
    NSSplitView *splitView = _controller.splitView;
    return @(splitView && _viewController.isViewLoaded ? [splitView _hiddenPartOfSubview:_viewController.view]
                                                       : (CGFloat)_collapsed);
}

- (void)_crSetAnimatedValue:(id)value forKey:(NSString *)key {
    if (![key isEqualToString:@"collapsed"]) {
        [super _crSetAnimatedValue:value forKey:key];
    } else if (_slides) {
        [_controller.splitView _slideSubview:_viewController.view hiddenPart:[value doubleValue] collapses:_collapsed];
    } else {
        self.collapsed = [value boolValue];
    }
}

- (BOOL)_crShowsAnimationOfKey:(NSString *)key {
    if (![key isEqualToString:@"collapsed"]) return [super _crShowsAnimationOfKey:key];
    return _viewController.isViewLoaded && [_controller.splitView _canSlideSubview:_viewController.view];
}

- (void)_crAnimationOfKey:(NSString *)key goesTo:(id)to {
    if (![key isEqualToString:@"collapsed"]) return;
    if (to) {
        CGFloat part = [[self _crAnimatedValueForKey:key] doubleValue];
        _slides = YES;
        _slideBegins = YES;
        self.collapsed = [to boolValue];
        _slideBegins = NO;
        [_controller.splitView _slideSubview:_viewController.view hiddenPart:part collapses:_collapsed];
    } else if (_slides) {
        _slides = NO;
        [_controller _applyItem:self];
    }
}

/* (what waits for the animation hears of it later) */
- (void)_endSlide { _CRAnimationEnd(self, @"collapsed", YES); }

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

/* As AppKit: the items which are not in the new list are removed (their views leave the split view, their controllers
   the children), and the new list is added in its order */
- (void)setSplitViewItems:(NSArray<NSSplitViewItem *> *)splitViewItems {
    for (NSSplitViewItem *item in [_items copy]) {
        [self removeSplitViewItem:item];
    }
    for (NSSplitViewItem *item in splitViewItems) {
        [self addSplitViewItem:item];
    }
}

- (void)removeSplitViewItem:(NSSplitViewItem *)splitViewItem {
    if (!splitViewItem || ![_items containsObject:splitViewItem]) return;
    [splitViewItem _endSlide];
    NSViewController *controller = splitViewItem.viewController;
    if (controller.isViewLoaded && controller.view.superview == _splitView) {
        [_splitView _setSubview:controller.view collapseHandler:nil];
        [_splitView _setSubview:controller.view expandHandler:nil];
        [_splitView _setSubview:controller.view slideHandler:nil];
        [controller.view removeFromSuperview];
    }
    if (controller.parentViewController == self) [controller removeFromParentViewController];
    [splitViewItem _attachToController:nil];
    [_items removeObject:splitViewItem];
    /* the split view keeps the holding priorities of its places: those of the items go with the items */
    for (NSSplitViewItem *item in _items) [self _applyItem:item];
}

- (NSSplitViewItem *)splitViewItemForViewController:(NSViewController *)viewController {
    for (NSSplitViewItem *item in _items) {
        if (item.viewController == viewController) return item;
    }
    return nil;
}

- (void)addSplitViewItem:(NSSplitViewItem *)splitViewItem {
    if (!splitViewItem) return;
    [_items addObject:splitViewItem];
    [splitViewItem _attachToController:self];
    if (splitViewItem.viewController) {
        [self addChildViewController:splitViewItem.viewController];
        if (splitViewItem.viewController.view) {
            /* As AppKit: the panes are the items, in their order, whatever the order of the subviews is */
            _splitView.arrangesAllSubviews = NO;
            [_splitView addArrangedSubview:splitViewItem.viewController.view];
            [self _applyItem:splitViewItem];
        }
    }
}

/* Pushes an item's settings to the pane that shows its view */
- (void)_applyItem:(NSSplitViewItem *)item {
    NSView *view = item.viewController.view;
    if (!view || view.superview != _splitView) return;
    BOOL slides = [item _slides];
    if (!slides) [_splitView _endSlideOfSubview:view];
    [_splitView _configureSubview:view
                  holdingPriority:item.holdingPriority
                     minThickness:item.minimumThickness
                     maxThickness:item.maximumThickness
                        collapsed:item.collapsed && !slides];
    __weak NSSplitViewItem *weakItem = item;
    [_splitView _setSubview:view slideHandler:^{ [weakItem _endSlide]; }];
    [_splitView _setSubview:view collapseHandler:item.canCollapse ? ^{ weakItem.collapsed = YES; } : nil];
    /* (also for one which only the program collapses: placing its divider shows it) */
    [_splitView _setSubview:view expandHandler:^{ weakItem.collapsed = NO; }];
}

/* APEKITTEN STUB: takes the first item which can collapse, AppKit only one with the behavior of a sidebar */
- (void)toggleSidebar:(id)sender {
    (void)sender;
    for (NSSplitViewItem *item in _items) {
        if (item.canCollapse) {
            item.animator.collapsed = !item.collapsed;
            return;
        }
    }
}

/* "Hide Sidebar" while the sidebar is shown, "Show Sidebar" while it is collapsed (as AppKit titles it) */
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (sel_isEqual(menuItem.action, @selector(toggleSidebar:))) {
        for (NSSplitViewItem *item in _items) {
            if (item.canCollapse) {
                menuItem.title = item.collapsed ? _CRLocalized(@"Show Sidebar") : _CRLocalized(@"Hide Sidebar");
                return YES;
            }
        }
        return NO;
    }
    return YES;
}

@end
