/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRControls.h"
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

static NSMutableDictionary<NSString *, id> *CRCellClasses; /* +setCellClass: of a class (by its name) */

@implementation NSControl

@synthesize cell = _cell;

+ (Class)cellClass {
    for (Class c = self; c; c = class_getSuperclass(c)) {
        id set = CRCellClasses[NSStringFromClass(c)];
        if (set) return set == [NSNull null] ? nil : (Class)set;
    }
    return nil;
}

+ (void)setCellClass:(Class)cellClass {
    if (!CRCellClasses) CRCellClasses = [NSMutableDictionary dictionary];
    CRCellClasses[NSStringFromClass(self)] = cellClass ? (id)cellClass : (id)[NSNull null];
}

/* The cell is made when it is first asked for (not for a class which has no cell class) */
- (NSCell *)cell {
    if (!_cell) {
        Class cellClass = [[self class] cellClass];
        if (cellClass) {
            _cell = [[cellClass alloc] init];
            [_cell _attachToControl:self];
        }
    }
    return _cell;
}

- (void)setCell:(NSCell *)cell {
    if (_cell == cell) return;
    if (_cell.controlView == self) _cell.controlView = nil;
    _cell = cell;
    [_cell _attachToControl:self];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _enabled = YES;
    }
    return self;
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    if (_peer) {
        _crb_control_set_enabled(_peer, enabled);
    }
}

- (void)_applyFont {
    _crb_control_set_font(_peer, _font);
}

- (void)setFont:(NSFont *)font {
    _font = font;
    [self _applyFont];
    [self _widgetSizeChanged];
}

/* Never nil: a control without a value of its own has an empty text, as in AppKit. The controls which show a value
   (buttons, sliders, fields) make the text from it. */
- (NSString *)stringValue { return _stringValue ?: @""; }

- (float)floatValue { return (float)self.doubleValue; }
- (void)setFloatValue:(float)floatValue { self.doubleValue = (double)floatValue; }
- (NSInteger)integerValue { return (NSInteger)self.doubleValue; }
- (void)setIntegerValue:(NSInteger)integerValue { self.doubleValue = (double)integerValue; }
- (int)intValue { return (int)self.doubleValue; }
- (void)setIntValue:(int)intValue { self.doubleValue = (double)intValue; }
- (void)sizeToFit {}

- (BOOL)sendAction:(SEL)action to:(id)target {
    if (!action) return NO;
    return [NSApp sendAction:action to:target from:self];
}

- (void)_performPeerAction {
    id target = self.target;
    SEL action = self.action;
    if (target && action) {
        IMP imp = class_getMethodImplementation(object_getClass(target), action);
        if (imp) {
            ((void (*)(id, SEL, id))(void *)imp)(target, action, self);
        }
    }
}

@end
