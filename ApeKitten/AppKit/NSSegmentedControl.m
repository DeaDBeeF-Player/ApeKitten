/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSSegmentedControl: the segments, the selection and the action, over a peer which shows them
 * (backend/_crb_control.h); no toolkit header or type here.
 */

#import "_CRContainers.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSSegmentedControl {
    NSInteger _segmentCount;
    NSInteger _selectedSegment;
    NSInteger _segmentStyle;
    NSInteger _segmentDistribution;
    NSMutableArray<NSString *> *_labels;
    NSMutableArray<NSNumber *> *_widths;
    BOOL _updatingFromCode;
    BOOL _observesTheme;
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    return _crb_segmented_create();
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _labels = [NSMutableArray array];
        _widths = [NSMutableArray array];
        _selectedSegment = -1;
    }
    return self;
}

- (void)_segmentClicked:(NSInteger)index {
    if (_updatingFromCode) return;
    if (self.trackingMode == NSSegmentSwitchTrackingMomentary) {
        /* No persistent state: pop the button back out, but report the segment that was pressed */
        _selectedSegment = index;
        if (_peer && _crb_segment_is_on(_peer, index)) {
            _updatingFromCode = YES;
            _crb_segment_set_on(_peer, index, NO);
            _updatingFromCode = NO;
        }
    } else {
        _selectedSegment = index;
        if (_peer && self.trackingMode == NSSegmentSwitchTrackingSelectOne) {
            /* GTK 3 sends "clicked" for the buttons which this turns on and off: they are our own doing, not clicks
               (taken as clicks they called each other until the stack ended) */
            _updatingFromCode = YES;
            _crb_segmented_keep_one(_peer, index);
            _updatingFromCode = NO;
        }
    }
    [self sendAction:self.action to:self.target];
}

- (NSInteger)segmentDistribution { return _segmentDistribution; }
- (void)setSegmentDistribution:(NSInteger)segmentDistribution {
    _segmentDistribution = segmentDistribution;
    if (_peer) _crb_segmented_set_equal(_peer, segmentDistribution == NSSegmentDistributionFillEqually);
}

/* Only the small square style (the bar under a table) is square; the others are rounded, as on macOS */
- (NSInteger)segmentStyle { return _segmentStyle; }
- (void)setSegmentStyle:(NSInteger)segmentStyle {
    _segmentStyle = segmentStyle;
    if (_peer) _crb_segmented_set_square(_peer, segmentStyle == NSSegmentStyleSmallSquare);
}

- (NSInteger)segmentCount { return _segmentCount; }
- (void)setSegmentCount:(NSInteger)segmentCount {
    _segmentCount = segmentCount > 0 ? segmentCount : 0;
    [_labels removeAllObjects];
    [_widths removeAllObjects];
    if (_peer) {
        for (NSInteger i = 0; i < _segmentCount; i++) {
            [_labels addObject:@""];
            [_widths addObject:@0];
        }
        _crb_segmented_set_count(_peer, self, _segmentCount,
                                 self.trackingMode == NSSegmentSwitchTrackingSelectOne);
    }
    [self _widgetSizeChanged];
}

- (void)setLabel:(NSString *)label forSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _labels.count) return;
    _labels[(NSUInteger)segment] = label ? [label copy] : @"";
    if (_peer) {
        _crb_segment_set_label(_peer, segment, label);
    }
    [self _widgetSizeChanged];
}

- (NSString *)labelForSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _labels.count) return @"";
    return _labels[(NSUInteger)segment];
}

- (NSInteger)selectedSegment { return _selectedSegment; }
- (void)setSelectedSegment:(NSInteger)selectedSegment {
    _selectedSegment = selectedSegment;
    if (_peer && selectedSegment >= 0 && selectedSegment < _segmentCount) {
        _updatingFromCode = YES;
        if (self.trackingMode == NSSegmentSwitchTrackingSelectOne) {
            _crb_segmented_turn_off_others(_peer, selectedSegment);
        }
        _crb_segment_set_on(_peer, selectedSegment, YES);
        _updatingFromCode = NO;
    }
}

+ (instancetype)segmentedControlWithImages:(NSArray<NSImage *> *)images
                              trackingMode:(NSUInteger)trackingMode
                                    target:(id)target
                                    action:(SEL)action {
    NSSegmentedControl *sc = [[self alloc] initWithFrame:NSZeroRect];
    sc.trackingMode = trackingMode;
    sc.segmentCount = (NSInteger)images.count;
    sc.target = target;
    sc.action = action;
    for (NSUInteger i = 0; i < images.count; i++) {
        [sc setImage:images[i] forSegment:(NSInteger)i];
    }
    return sc;
}

+ (instancetype)segmentedControlWithLabels:(NSArray<NSString *> *)labels
                              trackingMode:(NSUInteger)trackingMode
                                    target:(id)target
                                    action:(SEL)action {
    NSSegmentedControl *sc = [[self alloc] initWithFrame:NSZeroRect];
    sc.trackingMode = trackingMode;
    sc.segmentCount = (NSInteger)labels.count;
    sc.target = target;
    sc.action = action;
    for (NSUInteger i = 0; i < labels.count; i++) {
        [sc setLabel:labels[i] forSegment:(NSInteger)i];
    }
    return sc;
}

- (void)setWidth:(CGFloat)width forSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _widths.count) return;
    _widths[(NSUInteger)segment] = @(width);
    if (_peer) {
        _crb_segment_set_width(_peer, segment, width);
    }
    [self _widgetSizeChanged];
}

- (CGFloat)widthForSegment:(NSInteger)segment {
    if (segment < 0 || (NSUInteger)segment >= _widths.count) return 0.0;
    return (CGFloat)_widths[(NSUInteger)segment].doubleValue;
}

- (NSInteger)indexOfSelectedItem {
    return _selectedSegment;
}

- (void)setImageScaling:(NSUInteger)scaling forSegment:(NSInteger)segment {
    (void)scaling;
    (void)segment;
}

- (void)setToolTip:(NSString *)toolTip forSegment:(NSInteger)segment {
    if (_peer) {
        _crb_segment_set_tooltip(_peer, segment, toolTip);
    }
}

- (void)setImage:(NSImage *)image forSegment:(NSInteger)segment {
    if (!_peer) return;
    /* without an image the segment shows its label */
    NSString *label = (segment >= 0 && (NSUInteger)segment < _labels.count) ? _labels[(NSUInteger)segment] : @"";
    if (!_crb_segment_set_image(_peer, segment, image, label)) return;
    [self _widgetSizeChanged];
    /* the pictures are built again after a theme change (a widget holds a copy of the pixels) */
    if (image && !_observesTheme) {
        _observesTheme = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_themeChanged)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
}

- (void)_themeChanged {
    if (_peer) {
        _crb_segmented_refresh_images(_peer);
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_peer) {
        _crb_segmented_release(_peer, (__bridge void *)self);
    }
}

- (void)setEnabled:(BOOL)flag forSegment:(NSInteger)segment {
    if (_peer) {
        _crb_segment_set_enabled(_peer, segment, flag);
    }
}

@end
