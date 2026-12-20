/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSViewController. No toolkit header or type. */

#import "_CRWindow.h"
#import "_CRView.h"

typedef NS_ENUM(int, _CRAppearanceState) { _CRAbsent, _CRAppearing, _CRPresent, _CRLeaving };

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSViewController {
    NSView *_view;
    BOOL _viewLoaded;
    NSMutableArray<NSViewController *> *_children;
    __weak NSViewController *_parent;
    NSSize _preferredContentSize;
    __weak NSPopover *_popover; /* the one which showed this content last */
    _CRAppearanceState _appearance;
}

- (void)_crWillAppear {
    if (_appearance != _CRAbsent && _appearance != _CRLeaving) return;
    _appearance = _CRAppearing;
    [self viewWillAppear];
}

- (void)_crDidAppear {
    if (_appearance != _CRAppearing) return;
    _appearance = _CRPresent;
    [self viewDidAppear];
}

- (void)_crWillDisappear {
    if (_appearance != _CRAppearing && _appearance != _CRPresent) return;
    _appearance = _CRLeaving;
    [self viewWillDisappear];
}

- (void)_crDidDisappear {
    if (_appearance != _CRLeaving) return;
    _appearance = _CRAbsent;
    [self viewDidDisappear];
}

- (BOOL)_crIsPresentInPopover {
    return (_appearance == _CRAppearing || _appearance == _CRPresent) && _popover.contentViewController == self;
}

- (NSSize)preferredContentSize { return _preferredContentSize; }

- (void)setPreferredContentSize:(NSSize)size {
    _preferredContentSize = size;
    NSPopover *popover = _popover;
    if (popover.contentViewController == self && size.width > 0 && size.height > 0) popover.contentSize = size;
}

- (void)_crSetPopover:(NSPopover *)popover {
    _popover = popover;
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

- (NSResponder *)nextResponder {
    NSResponder *explicit = [super nextResponder];
    if (explicit) return explicit;
    return _view ? (_view.superview ?: _view.window) : nil;
}

- (BOOL)isViewLoaded { return _viewLoaded; }
- (void)viewDidLayout {}
- (void)viewWillAppear {}
- (void)viewDidAppear {}
- (void)viewWillDisappear {}
- (void)viewDidDisappear {}

- (void)loadView {
    _view = [[NSView alloc] initWithFrame:NSZeroRect];
}

- (void)viewDidLoad {
}

- (NSView *)view {
    if (!_view) {
        [self loadView];
        [_view _setOwningController:self];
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
    [view _setOwningController:self];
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
