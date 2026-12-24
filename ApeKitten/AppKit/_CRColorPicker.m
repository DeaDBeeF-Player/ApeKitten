/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What is in the window of the colour panel, see _CRColorPicker.h */

#import "_CRColorPicker.h"
#import "backend/_crb_text.h"
#import "backend/_crb_theme.h"
#import "../Foundation/_CRLocalization.h"
#import <objc/runtime.h>
#include <math.h>

#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* The layout, in points */
#define WIDTH 294
#define MARGIN 12
#define GAP 10      /* between the rows, and between the square and the hue bar */
#define ROW 26      /* the height of the tabs and of the rows with fields */
#define ROW_GAP 8   /* between the parts of a row */
#define AREA_W (WIDTH - 2 * MARGIN)
#define AREA_H 180
#define HUE_W 20
#define BAR_H 18
#define BAR_MARGIN 6 /* the handle of a bar reaches 5.5 beyond its ends, with the outline */
#define LABEL_W 10  /* a letter before a field, and what is between them */
#define LABEL_GAP 3
#define CHECK 5     /* the squares of the checkerboard */

/* The keys, by their codes on a Mac keyboard, as NSEvent has them */
enum { KEY_RETURN = 0x24, KEY_SPACE = 0x31, KEY_ENTER = 0x4C, KEY_LEFT = 0x7B, KEY_RIGHT = 0x7C, KEY_DOWN = 0x7D, KEY_UP = 0x7E };

@interface _CRColorPickerView () {
@public
    _CRColorHSB _hsb;
    double _alpha;
    NSColor *_exact;  /* the colour as it was given, until the user changes it */
    NSColor *_old;
    _CRColorHSB _oldHSB;
    NSInteger _tab;
    BOOL _changedInDrag;
    BOOL _focusShown; /* the focus was moved with the keyboard: the part which has it shows a ring */
    BOOL _resettingFocus;
    BOOL _refreshing;
    NSView *_tabs, *_square, *_hueBar, *_swatches, *_opacityBar, *_eyedropper, *_oldAndNew;
    NSTextField *_opacityField, *_hexField;
    NSArray<NSTextField *> *_numberFields;
    NSPopUpButton *_numberMenu;
    NSRect _hexLabel; /* the place of the "#" before the field */
}
- (_CRColorRGB)rgb;
- (void)userSetHSB:(_CRColorHSB)hsb dragging:(BOOL)dragging;
- (void)userSetRGB:(_CRColorRGB)rgb;
- (void)userSetAlpha:(double)alpha dragging:(BOOL)dragging;
- (void)userRestoresOld;
- (void)dragBegan;
- (void)dragEnded;
@end

/* --- Drawing --- */

static CGContextRef _cr_context(void) {
    return [NSGraphicsContext currentContext].CGContext;
}

static double _cr_clamp(double v) { return fmax(0.0, fmin(1.0, v)); }

static void _cr_fill(CGContextRef c, _CRColorRGB rgb, double alpha, NSRect r) {
    CGContextSetRGBFillColor(c, rgb.r / 255.0, rgb.g / 255.0, rgb.b / 255.0, alpha);
    CGContextFillRect(c, r);
}

static void _cr_rounded(CGContextRef c, NSRect r, double radius) {
    double x0 = NSMinX(r), y0 = NSMinY(r), x1 = NSMaxX(r), y1 = NSMaxY(r);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, x0 + radius, y0);
    CGContextAddArc(c, x1 - radius, y0 + radius, radius, -M_PI_2, 0, 0);
    CGContextAddArc(c, x1 - radius, y1 - radius, radius, 0, M_PI_2, 0);
    CGContextAddArc(c, x0 + radius, y1 - radius, radius, M_PI_2, M_PI, 0);
    CGContextAddArc(c, x0 + radius, y0 + radius, radius, M_PI, 3 * M_PI_2, 0);
    CGContextClosePath(c);
}

static void _cr_frame(CGContextRef c, NSRect r, double radius, double width, double grey, double alpha) {
    _cr_rounded(c, r, radius);
    CGContextSetRGBStrokeColor(c, grey, grey, grey, alpha);
    CGContextSetLineWidth(c, width);
    CGContextStrokePath(c);
}

static void _cr_frame_colour(CGContextRef c, NSRect r, double radius, double width, NSColor *colour) {
    _cr_rounded(c, r, radius);
    CGContextSetRGBStrokeColor(c, colour.redComponent, colour.greenComponent, colour.blueComponent, colour.alphaComponent);
    CGContextSetLineWidth(c, width);
    CGContextStrokePath(c);
}

static void _cr_gradient(CGContextRef c, const CGFloat *components, size_t count, NSPoint from, NSPoint to) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, count);
    CGContextDrawLinearGradient(c, gradient, from, to,
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

/* What a colour which is not opaque is seen on */
static void _cr_checkerboard(CGContextRef c, NSRect r) {
    CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    CGContextFillRect(c, r);
    CGContextSetRGBFillColor(c, 0.733, 0.733, 0.733, 1);
    for (int row = 0; row * CHECK < r.size.height; row++) {
        for (int column = row % 2; column * CHECK < r.size.width; column += 2) {
            NSRect check = NSMakeRect(r.origin.x + column * CHECK, r.origin.y + row * CHECK, CHECK, CHECK);
            CGContextFillRect(c, NSIntersectionRect(check, r));
        }
    }
}

/* A white mark with a dark outline outside and inside, to be seen on every colour. r is the middle of the white line. */
static void _cr_marker(CGContextRef c, NSRect r, double radius) {
    _cr_frame(c, r, radius, 4, 0, 0.65);
    _cr_frame(c, r, radius, 2, 1, 1);
}

static void _cr_text_in(NSString *text, NSRect r, NSColor *colour, double size) {
    NSDictionary *attributes = @{ NSFontAttributeName : [NSFont systemFontOfSize:size],
                                  NSForegroundColorAttributeName : colour };
    NSFont *font = attributes[NSFontAttributeName];
    CGFloat ascent = 0;
    _crb_font_metrics(font.familyName, size, 0, &ascent, NULL, NULL);
    /* the capital letters are in the middle, whatever room the font has above and below them */
    [text drawAtPoint:NSMakePoint(floor(NSMidX(r) - [text sizeWithAttributes:attributes].width / 2),
                                  round(NSMidY(r) + size * 0.36 - ascent))
        withAttributes:attributes];
}

/* --- The parts --- */

/* A part draws itself in its bounds without the margin, which is for markers and the focus ring. It takes the keyboard
   focus; the ring is seen only when the user works with the keyboard. */
@interface _CRColorPart : NSView {
@public
    __unsafe_unretained _CRColorPickerView *picker; /* its superview */
    double margin;
}
- (NSRect)inner;
/* A place in the part, x and y 0...1 from its top left: the button went down there, or was dragged there */
- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging;
/* An arrow key: one step, or ten with Shift */
- (BOOL)movedByX:(int)dx y:(int)dy;
/* Space or Return */
- (BOOL)activated;
/* The ring of the focus is in the part and not around it */
- (BOOL)ringIsInside;
@end

@implementation _CRColorPart

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder {
    if (picker && !picker->_resettingFocus) picker->_focusShown = YES; /* (a press takes it back, see mouseDown:) */
    return YES;
}
- (NSRect)inner { return NSInsetRect(self.bounds, margin, margin); }
- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging { (void)x; (void)y; (void)dragging; }
- (BOOL)movedByX:(int)dx y:(int)dy { (void)dx; (void)dy; return NO; }
- (BOOL)activated { return NO; }
- (BOOL)ringIsInside { return NO; }

- (void)point:(NSEvent *)event dragging:(BOOL)dragging {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSRect r = [self inner];
    [self pointedAtX:_cr_clamp((p.x - r.origin.x) / r.size.width)
                   y:_cr_clamp((p.y - r.origin.y) / r.size.height)
            dragging:dragging];
}

- (void)mouseDown:(NSEvent *)event {
    if (self.window.firstResponder != self) [self.window makeFirstResponder:self];
    picker->_focusShown = NO;
    [self setNeedsDisplay:YES];
    [picker dragBegan];
    [self point:event dragging:NO];
}

- (void)mouseDragged:(NSEvent *)event {
    [self point:event dragging:YES];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    [picker dragEnded];
}

- (void)keyDown:(NSEvent *)event {
    int step = (event.modifierFlags & NSEventModifierFlagShift) ? 10 : 1;
    BOOL used = NO;
    switch (event.keyCode) {
    case KEY_LEFT: used = [self movedByX:-step y:0]; break;
    case KEY_RIGHT: used = [self movedByX:step y:0]; break;
    case KEY_UP: used = [self movedByX:0 y:-step]; break;
    case KEY_DOWN: used = [self movedByX:0 y:step]; break;
    case KEY_SPACE: case KEY_RETURN: case KEY_ENTER: used = [self activated]; break;
    default: break;
    }
    if (!used) {
        [super keyDown:event];
        return;
    }
    picker->_focusShown = YES;
    [self setNeedsDisplay:YES];
}

- (void)drawFocus:(CGContextRef)c radius:(double)radius {
    if (!picker->_focusShown || self.window.firstResponder != self) return;
    if ([self ringIsInside]) {
        _cr_frame(c, NSInsetRect([self inner], 3, 3), fmax(radius - 2, 1), 3, 0, 0.5);
        _cr_frame(c, NSInsetRect([self inner], 3, 3), fmax(radius - 2, 1), 1, 1, 1);
    } else {
        _cr_frame_colour(c, NSInsetRect([self inner], -2, -2), radius + 2, 2, [NSColor controlAccentColor]);
    }
}

@end

@interface _CRColorTabs : _CRColorPart
@end

@implementation _CRColorTabs

- (BOOL)ringIsInside { return YES; }

- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging {
    (void)y;
    if (!dragging) picker.selectedTab = x < 0.5 ? 0 : 1;
}

- (BOOL)movedByX:(int)dx y:(int)dy {
    if (dy) return NO;
    picker.selectedTab = dx < 0 ? 0 : 1;
    return YES;
}

- (BOOL)activated {
    picker.selectedTab = !picker.selectedTab;
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    NSRect r = [self inner];
    double half = r.size.width / 2;
    NSInteger selected = picker->_tab;
    CGContextSaveGState(c);
    _cr_rounded(c, r, 5);
    CGContextClip(c);
    [[NSColor controlBackgroundColor] setFill];
    [NSBezierPath fillRect:r];
    [[NSColor controlAccentColor] setFill];
    [NSBezierPath fillRect:NSMakeRect(r.origin.x + (selected ? half : 0), r.origin.y, half, r.size.height)];
    CGContextRestoreGState(c);
    _cr_frame_colour(c, NSInsetRect(r, 0.5, 0.5), 4.5, 1, [NSColor separatorColor]);
    NSString *titles[2] = { _CRLocalized(@"Picker"), _CRLocalized(@"Basic Colors") };
    for (int i = 0; i < 2; i++) {
        _cr_text_in(titles[i], NSMakeRect(r.origin.x + i * half, r.origin.y, half, r.size.height),
                    i == selected ? [NSColor alternateSelectedControlTextColor] : [NSColor controlTextColor], 12);
    }
    if (picker->_focusShown && self.window.firstResponder == self) {
        NSRect part = NSMakeRect(r.origin.x + (selected ? half : 0), r.origin.y, half, r.size.height);
        _cr_frame_colour(c, NSInsetRect(part, 3.5, 3.5), 2, 1, [NSColor alternateSelectedControlTextColor]);
    }
}

@end

/* Saturation to the right, brightness to the top */
@interface _CRColorSquare : _CRColorPart
@end

@implementation _CRColorSquare

- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging {
    (void)dragging;
    [picker userSetHSB:(_CRColorHSB){ picker->_hsb.h, x, 1.0 - y } dragging:YES];
}

- (BOOL)movedByX:(int)dx y:(int)dy {
    _CRColorHSB now = picker->_hsb;
    [picker userSetHSB:(_CRColorHSB){ now.h, _cr_clamp(now.s + dx / 100.0), _cr_clamp(now.b - dy / 100.0) } dragging:NO];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    NSRect r = [self inner];
    _CRColorHSB now = picker->_hsb;
    _CRColorRGB pure = _CRColorRGBFromHSB((_CRColorHSB){ now.h, 1, 1 });
    CGContextSaveGState(c);
    _cr_rounded(c, r, 3);
    CGContextClip(c);
    const CGFloat across[8] = { 1, 1, 1, 1, pure.r / 255.0, pure.g / 255.0, pure.b / 255.0, 1 };
    const CGFloat down[8] = { 0, 0, 0, 0, 0, 0, 0, 1 };
    _cr_gradient(c, across, 2, NSMakePoint(NSMinX(r), 0), NSMakePoint(NSMaxX(r), 0));
    _cr_gradient(c, down, 2, NSMakePoint(0, NSMinY(r)), NSMakePoint(0, NSMaxY(r)));
    CGContextRestoreGState(c);
    _cr_frame(c, NSInsetRect(r, 0.5, 0.5), 2.5, 1, 0, 0.27);
    [self drawFocus:c radius:3];
    NSPoint at = NSMakePoint(r.origin.x + now.s * r.size.width, r.origin.y + (1.0 - now.b) * r.size.height);
    _cr_marker(c, NSMakeRect(at.x - 6, at.y - 6, 12, 12), 6);
}

@end

/* Red at the top and at the bottom */
@interface _CRColorHueBar : _CRColorPart
@end

@implementation _CRColorHueBar

- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging {
    (void)x;
    (void)dragging;
    [picker userSetHSB:(_CRColorHSB){ y * 360.0, picker->_hsb.s, picker->_hsb.b } dragging:YES];
}

- (BOOL)movedByX:(int)dx y:(int)dy {
    _CRColorHSB now = picker->_hsb;
    now.h = fmax(0.0, fmin(360.0, now.h + dx + dy));
    [picker userSetHSB:now dragging:NO];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    NSRect r = [self inner];
    static const CGFloat hues[28] = { 1, 0, 0, 1, 1, 1, 0, 1, 0, 1, 0, 1, 0, 1, 1, 1, 0, 0, 1, 1, 1, 0, 1, 1, 1, 0, 0, 1 };
    CGContextSaveGState(c);
    _cr_rounded(c, r, 3);
    CGContextClip(c);
    _cr_gradient(c, hues, 7, NSMakePoint(0, NSMinY(r)), NSMakePoint(0, NSMaxY(r)));
    CGContextRestoreGState(c);
    _cr_frame(c, NSInsetRect(r, 0.5, 0.5), 2.5, 1, 0, 0.27);
    [self drawFocus:c radius:3];
    double y = r.origin.y + picker->_hsb.h / 360.0 * r.size.height;
    _cr_marker(c, NSMakeRect(r.origin.x - 2, y - 3.5, r.size.width + 4, 7), 2);
}

@end

@interface _CRColorSwatches : _CRColorPart
@end

@implementation _CRColorSwatches

static NSRect _cr_swatch(NSRect r, int row, int column) {
    const double gap = 4;
    double w = (r.size.width - gap * (_CRBasicColorColumns - 1)) / _CRBasicColorColumns;
    double h = (r.size.height - gap * (_CRBasicColorRows - 1)) / _CRBasicColorRows;
    return NSMakeRect(r.origin.x + column * (w + gap), r.origin.y + row * (h + gap), w, h);
}

/* That of the colour now, -1: it is none of them */
- (int)current {
    _CRColorRGB now = [picker rgb];
    for (int i = 0; i < _CRBasicColorRows * _CRBasicColorColumns; i++) {
        _CRColorRGB rgb = _CRBasicColor(i / _CRBasicColorColumns, i % _CRBasicColorColumns);
        if (rgb.r == now.r && rgb.g == now.g && rgb.b == now.b) return i;
    }
    return -1;
}

- (void)choose:(int)index {
    if (index != [self current]) [picker userSetRGB:_CRBasicColor(index / _CRBasicColorColumns, index % _CRBasicColorColumns)];
}

- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging {
    if (dragging) return;
    int column = (int)fmin(x * _CRBasicColorColumns, _CRBasicColorColumns - 1);
    int row = (int)fmin(y * _CRBasicColorRows, _CRBasicColorRows - 1);
    [self choose:row * _CRBasicColorColumns + column];
}

- (BOOL)movedByX:(int)dx y:(int)dy {
    int now = [self current];
    if (now < 0) {
        [self choose:0];
        return YES;
    }
    int column = now % _CRBasicColorColumns + (dx > 0) - (dx < 0), row = now / _CRBasicColorColumns + (dy > 0) - (dy < 0);
    if (column >= 0 && column < _CRBasicColorColumns && row >= 0 && row < _CRBasicColorRows) {
        [self choose:row * _CRBasicColorColumns + column];
    }
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    BOOL dark = _crb_theme()->dark;
    int current = [self current];
    for (int i = 0; i < _CRBasicColorRows * _CRBasicColorColumns; i++) {
        _CRColorRGB rgb = _CRBasicColor(i / _CRBasicColorColumns, i % _CRBasicColorColumns);
        NSRect r = _cr_swatch([self inner], i / _CRBasicColorColumns, i % _CRBasicColorColumns);
        _cr_rounded(c, r, 3);
        CGContextSetRGBFillColor(c, rgb.r / 255.0, rgb.g / 255.0, rgb.b / 255.0, 1);
        CGContextFillPath(c);
        _cr_frame(c, NSInsetRect(r, 0.5, 0.5), 2.5, 1, dark ? 1 : 0, 0.27);
        if (i == current) _cr_frame_colour(c, NSInsetRect(r, -2, -2), 5, 2, [NSColor controlAccentColor]);
    }
    /* (with a current colour its ring shows where the keys go) */
    if (current < 0) [self drawFocus:c radius:3];
}

@end

@interface _CRColorOpacityBar : _CRColorPart
@end

@implementation _CRColorOpacityBar

- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging {
    (void)y;
    (void)dragging;
    [picker userSetAlpha:x dragging:YES];
}

- (BOOL)movedByX:(int)dx y:(int)dy {
    [picker userSetAlpha:_cr_clamp(picker->_alpha + (dx - dy) / 100.0) dragging:NO];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    NSRect r = [self inner];
    _CRColorRGB rgb = [picker rgb];
    CGContextSaveGState(c);
    _cr_rounded(c, r, 3);
    CGContextClip(c);
    _cr_checkerboard(c, r);
    const CGFloat colours[8] = { rgb.r / 255.0, rgb.g / 255.0, rgb.b / 255.0, 0, rgb.r / 255.0, rgb.g / 255.0, rgb.b / 255.0, 1 };
    _cr_gradient(c, colours, 2, NSMakePoint(NSMinX(r), 0), NSMakePoint(NSMaxX(r), 0));
    CGContextRestoreGState(c);
    _cr_frame(c, NSInsetRect(r, 0.5, 0.5), 2.5, 1, 0, 0.27);
    [self drawFocus:c radius:3];
    double x = r.origin.x + picker->_alpha * r.size.width;
    _cr_marker(c, NSMakeRect(x - 3.5, r.origin.y - 2, 7, r.size.height + 4), 2);
}

@end

@interface _CRColorEyedropper : _CRColorPart
@end

@implementation _CRColorEyedropper

/* As a button: when it is released over it */
- (void)mouseUp:(NSEvent *)event {
    [super mouseUp:event];
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self activated];
}

- (BOOL)activated {
    [picker.owner _pickerStartsEyedropper:picker];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    NSRect r = [self inner];
    NSColor *paper = [NSColor controlBackgroundColor];
    _cr_rounded(c, NSInsetRect(r, 0.5, 0.5), 3.5);
    CGContextSetRGBFillColor(c, paper.redComponent, paper.greenComponent, paper.blueComponent, paper.alphaComponent);
    CGContextFillPath(c);
    _cr_frame_colour(c, NSInsetRect(r, 0.5, 0.5), 3.5, 1, [NSColor separatorColor]);
    NSColor *ink = [NSColor controlTextColor];
    double x = NSMidX(r) - 8, y = NSMidY(r) - 8;
    CGContextSetRGBStrokeColor(c, ink.redComponent, ink.greenComponent, ink.blueComponent, 1);
    CGContextSetLineWidth(c, 1.4);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextBeginPath(c);
    /* the tube */
    CGContextMoveToPoint(c, x + 8.6, y + 4.6);
    CGContextAddLineToPoint(c, x + 2.8, y + 10.4);
    CGContextAddLineToPoint(c, x + 2, y + 14);
    CGContextAddLineToPoint(c, x + 5.6, y + 13.2);
    CGContextAddLineToPoint(c, x + 11.4, y + 7.4);
    /* the collar */
    CGContextMoveToPoint(c, x + 7.4, y + 3.4);
    CGContextAddLineToPoint(c, x + 12.6, y + 8.6);
    /* the bulb */
    CGContextMoveToPoint(c, x + 9.3, y + 5.3);
    CGContextAddLineToPoint(c, x + 11.7, y + 2.7);
    CGContextAddArc(c, x + 12.5, y + 3.5, 1.13, -M_PI * 0.75, M_PI * 0.25, 0);
    CGContextAddLineToPoint(c, x + 10.7, y + 6.7);
    CGContextStrokePath(c);
    [self drawFocus:c radius:4];
}

@end

/* The old colour on the left, the new one on the right */
@interface _CRColorOldAndNew : _CRColorPart
@end

@implementation _CRColorOldAndNew

- (BOOL)ringIsInside { return YES; }

- (void)pointedAtX:(double)x y:(double)y dragging:(BOOL)dragging {
    (void)y;
    if (!dragging && x < 0.5) [picker userRestoresOld];
}

- (BOOL)activated {
    [picker userRestoresOld];
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = _cr_context();
    NSRect r = [self inner];
    NSRect left = NSMakeRect(r.origin.x, r.origin.y, r.size.width / 2, r.size.height);
    NSRect right = NSOffsetRect(left, left.size.width, 0);
    NSColor *old = picker->_old;
    CGContextSaveGState(c);
    _cr_rounded(c, r, 4);
    CGContextClip(c);
    _cr_checkerboard(c, r);
    CGContextSetRGBFillColor(c, old.redComponent, old.greenComponent, old.blueComponent,
                             picker.showsAlpha ? old.alphaComponent : 1);
    CGContextFillRect(c, left);
    _cr_fill(c, [picker rgb], picker.showsAlpha ? picker->_alpha : 1, right);
    CGContextRestoreGState(c);
    _cr_frame_colour(c, NSInsetRect(r, 0.5, 0.5), 3.5, 1, [NSColor separatorColor]);
    if (picker->_focusShown && self.window.firstResponder == self) {
        _cr_frame(c, NSInsetRect(left, 3.5, 3.5), 2, 3, 0, 0.5);
        _cr_frame(c, NSInsetRect(left, 3.5, 3.5), 2, 1, 1, 1);
    }
}

@end

/* A push control is a Tab stop only when its class says that it takes the focus */
@interface _CRColorNumberMenu : NSPopUpButton
@end

@implementation _CRColorNumberMenu
- (BOOL)acceptsFirstResponder { return YES; }
@end

/* --- The view around them --- */

@implementation _CRColorPickerView

+ (NSSize)sizeWithAlpha:(BOOL)showsAlpha {
    return NSMakeSize(WIDTH, 2 * MARGIN + ROW + GAP + AREA_H + (showsAlpha ? GAP + ROW : 0) + 2 * (GAP + ROW));
}

- (__kindof _CRColorPart *)addPart:(Class)class margin:(double)margin {
    _CRColorPart *part = [[class alloc] initWithFrame:NSZeroRect];
    part->picker = self;
    part->margin = margin;
    [self addSubview:part];
    return part;
}

- (NSTextField *)addFieldAligned:(NSTextAlignment)alignment {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.font = [NSFont systemFontOfSize:12];
    field.alignment = alignment;
    field.delegate = self;
    [self addSubview:field];
    return field;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _showsAlpha = YES;
    _alpha = 1;
    _hsb = (_CRColorHSB){ 0, 0, 1 };
    _exact = [NSColor whiteColor];
    /* in the order of the Tab key */
    _tabs = [self addPart:[_CRColorTabs class] margin:0];
    _square = [self addPart:[_CRColorSquare class] margin:8];
    _hueBar = [self addPart:[_CRColorHueBar class] margin:BAR_MARGIN];
    _swatches = [self addPart:[_CRColorSwatches class] margin:4];
    _opacityBar = [self addPart:[_CRColorOpacityBar class] margin:BAR_MARGIN];
    _opacityField = [self addFieldAligned:NSTextAlignmentRight];
    _eyedropper = [self addPart:[_CRColorEyedropper class] margin:4];
    _oldAndNew = [self addPart:[_CRColorOldAndNew class] margin:0];
    _hexField = [self addFieldAligned:NSTextAlignmentLeft];
    _numberMenu = [[_CRColorNumberMenu alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _numberMenu.font = [NSFont systemFontOfSize:12];
    [_numberMenu addItemsWithTitles:@[ @"RGB", @"HSB" ]];
    _numberMenu.target = self;
    _numberMenu.action = @selector(numberMenuChanged:);
    [self addSubview:_numberMenu];
    _numberFields = @[ [self addFieldAligned:NSTextAlignmentRight], [self addFieldAligned:NSTextAlignmentRight],
                       [self addFieldAligned:NSTextAlignmentRight] ];
    _eyedropper.toolTip = _CRLocalized(@"Pick a color from the screen");
    _oldAndNew.toolTip = _CRLocalized(@"Click the old color to go back to it");
    [self keepOldColor];
    [self placeParts];
    [self refresh];
    return self;
}

- (BOOL)isFlipped { return YES; }

static void _cr_put(NSView *part, double x, double y, double w, double h) {
    double m = [part isKindOfClass:[_CRColorPart class]] ? ((_CRColorPart *)part)->margin : 0;
    part.frame = NSMakeRect(x - m, y - m, w + 2 * m, h + 2 * m);
}

- (void)placeParts {
    double y = MARGIN;
    _cr_put(_tabs, MARGIN, y, AREA_W, ROW);
    y += ROW + GAP;
    _cr_put(_square, MARGIN, y, AREA_W - GAP - HUE_W, AREA_H);
    _cr_put(_hueBar, WIDTH - MARGIN - HUE_W, y, HUE_W, AREA_H);
    _cr_put(_swatches, MARGIN, y, AREA_W, AREA_H);
    _square.hidden = _hueBar.hidden = _tab != 0;
    _swatches.hidden = _tab == 0;
    y += AREA_H + GAP;
    _opacityBar.hidden = _opacityField.hidden = !_showsAlpha;
    if (_showsAlpha) {
        const double field = 52;
        _cr_put(_opacityBar, MARGIN, y + (ROW - BAR_H) / 2, AREA_W - ROW_GAP - field, BAR_H);
        _cr_put(_opacityField, WIDTH - MARGIN - field, y, field, ROW);
        y += ROW + GAP;
    }
    double x = MARGIN;
    _eyedropper.hidden = !_showsEyedropper;
    if (_showsEyedropper) {
        _cr_put(_eyedropper, x, y, 34, ROW);
        x += 34 + ROW_GAP;
    }
    _cr_put(_oldAndNew, x, y, 104, ROW);
    x += 104 + ROW_GAP;
    _hexLabel = NSMakeRect(x, y, LABEL_W, ROW);
    x += LABEL_W + LABEL_GAP;
    _cr_put(_hexField, x, y, WIDTH - MARGIN - x, ROW);
    y += ROW + GAP;
    _cr_put(_numberMenu, MARGIN, y, 66, ROW);
    for (int i = 0; i < 3; i++) {
        _cr_put(_numberFields[(NSUInteger)i], NSMaxX([self labelOfNumber:i]) + LABEL_GAP, y, 60 - LABEL_W - LABEL_GAP, ROW);
    }
    [self setNeedsDisplay:YES]; /* the labels */
}

/* The place of the letter before a number field */
- (NSRect)labelOfNumber:(int)index {
    double y = [_CRColorPickerView sizeWithAlpha:_showsAlpha].height - MARGIN - ROW;
    return NSMakeRect(MARGIN + 66 + ROW_GAP + index * (60 + ROW_GAP), y, LABEL_W, ROW);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSArray<NSString *> *letters = [self showsHSB] ? @[ @"H", @"S", @"B" ] : @[ @"R", @"G", @"B" ];
    for (int i = 0; i < 3; i++) _cr_text_in(letters[(NSUInteger)i], [self labelOfNumber:i], [NSColor secondaryLabelColor], 12);
    _cr_text_in(@"#", _hexLabel, [NSColor secondaryLabelColor], 12);
}

- (void)setShowsAlpha:(BOOL)showsAlpha {
    if (_showsAlpha == showsAlpha) return;
    _showsAlpha = showsAlpha;
    [self placeParts];
    [self refresh];
}

- (void)setShowsEyedropper:(BOOL)shows {
    if (_showsEyedropper == shows) return;
    _showsEyedropper = shows;
    [self placeParts];
}

- (void)resetFocus {
    _resettingFocus = YES;
    _focusShown = NO;
    [self refresh]; /* (before the focus leaves a field: what it has is then nothing new) */
    [self.window makeFirstResponder:_tab ? _swatches : _square];
    _resettingFocus = NO;
}

/* --- The colour --- */

- (_CRColorRGB)rgb { return _CRColorRGBFromHSB(_hsb); }
- (BOOL)showsHSB { return _numberMenu.indexOfSelectedItem == 1; }

static int _cr_byte(double component) { return (int)lround(_cr_clamp(component) * 255.0); }

- (NSColor *)color {
    if (!_exact) {
        _CRColorRGB rgb = [self rgb];
        _exact = [NSColor colorWithSRGBRed:rgb.r / 255.0 green:rgb.g / 255.0 blue:rgb.b / 255.0 alpha:_alpha];
    }
    return _exact;
}

- (void)setColor:(NSColor *)color {
    _exact = color;
    _CRColorRGB rgb = { _cr_byte(color.redComponent), _cr_byte(color.greenComponent), _cr_byte(color.blueComponent) };
    _hsb = _CRColorHSBFromRGB(rgb, _hsb);
    _alpha = _cr_clamp(color.alphaComponent);
    [self refresh];
}

- (void)keepOldColor {
    _old = self.color;
    _oldHSB = _hsb;
    [_oldAndNew setNeedsDisplay:YES];
}

static void _cr_show(NSTextField *field, NSString *text) {
    if (![field.stringValue isEqualToString:text]) field.stringValue = text;
}

/* Everything shows the colour as it is */
- (void)refresh {
    _refreshing = YES;
    _CRColorRGB rgb = [self rgb];
    _cr_show(_hexField, [_CRColorHexString(rgb) substringFromIndex:1]); /* the "#" is a label before the field */
    _cr_show(_opacityField, [NSString stringWithFormat:@"%d%%", (int)lround(_alpha * 100)]);
    int numbers[3] = { rgb.r, rgb.g, rgb.b };
    if ([self showsHSB]) {
        numbers[0] = (int)lround(_hsb.h);
        numbers[1] = (int)lround(_hsb.s * 100);
        numbers[2] = (int)lround(_hsb.b * 100);
    }
    for (int i = 0; i < 3; i++) _cr_show(_numberFields[(NSUInteger)i], [NSString stringWithFormat:@"%d", numbers[i]]);
    for (NSView *part in @[ _square, _hueBar, _swatches, _opacityBar, _oldAndNew ]) [part setNeedsDisplay:YES];
    [self setNeedsDisplay:YES];
    _refreshing = NO;
}

- (void)userChangedWhileDragging:(BOOL)dragging {
    _exact = nil;
    [self refresh];
    if (dragging) _changedInDrag = YES;
    [_owner _picker:self changedWhileDragging:dragging];
}

- (void)userSetHSB:(_CRColorHSB)hsb dragging:(BOOL)dragging {
    if (hsb.h == _hsb.h && hsb.s == _hsb.s && hsb.b == _hsb.b) return;
    _CRColorRGB before = [self rgb];
    _hsb = hsb;
    _CRColorRGB now = [self rgb];
    if (before.r == now.r && before.g == now.g && before.b == now.b) {
        [self refresh]; /* only the marker moved: the hue of a grey, for example */
        return;
    }
    [self userChangedWhileDragging:dragging];
}

- (void)userSetRGB:(_CRColorRGB)rgb {
    _CRColorRGB now = [self rgb];
    if (rgb.r == now.r && rgb.g == now.g && rgb.b == now.b) return;
    _hsb = _CRColorHSBFromRGB(rgb, _hsb);
    [self userChangedWhileDragging:NO];
}

- (void)takeColorFromScreen:(_CRColorRGB)rgb { [self userSetRGB:rgb]; }

- (void)userSetAlpha:(double)alpha dragging:(BOOL)dragging {
    if (alpha == _alpha) return;
    _alpha = alpha;
    [self userChangedWhileDragging:dragging];
}

- (void)userRestoresOld {
    if ([self color] == _old) return;
    _hsb = _oldHSB;
    _alpha = _old.alphaComponent;
    _exact = _old; /* exactly the one it was, not the nearest one of 8 bits */
    [self refresh];
    [_owner _picker:self changedWhileDragging:NO];
}

- (void)dragBegan { _changedInDrag = NO; }

- (void)dragEnded {
    if (!_changedInDrag) return;
    _changedInDrag = NO;
    [_owner _picker:self changedWhileDragging:NO];
}

/* --- The fields --- */

- (void)numberMenuChanged:(id)sender {
    (void)sender;
    [self refresh];
}

/* Return, or the focus left the field. What is no colour or number is replaced by what was there. */
- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *field = notification.object;
    if (_refreshing) return;
    NSString *text = field.stringValue;
    double value;
    if (field == _hexField) {
        _CRColorRGB rgb;
        int alpha;
        if (_CRColorParseHex(text, _showsAlpha, &rgb, &alpha)) [self userTypedRGB:rgb alpha:alpha];
    } else if (field == _opacityField) {
        if (_CRColorParseNumber(text, 100, YES, &value) && lround(value) != lround(_alpha * 100)) {
            [self userSetAlpha:value / 100.0 dragging:NO];
        }
    } else {
        NSUInteger index = [_numberFields indexOfObject:field];
        if (index != NSNotFound) [self userTyped:text asNumber:index];
    }
    [self refresh];
}

- (void)userTypedRGB:(_CRColorRGB)rgb alpha:(int)alpha {
    _CRColorRGB now = [self rgb];
    BOOL changed = rgb.r != now.r || rgb.g != now.g || rgb.b != now.b;
    if (changed) _hsb = _CRColorHSBFromRGB(rgb, _hsb);
    if (alpha >= 0 && alpha != _cr_byte(_alpha)) {
        _alpha = alpha / 255.0;
        changed = YES;
    }
    if (changed) [self userChangedWhileDragging:NO];
}

/* Only the number which was typed changes: the others keep the digits which the fields do not show */
- (void)userTyped:(NSString *)text asNumber:(NSUInteger)index {
    double value;
    if ([self showsHSB]) {
        if (!_CRColorParseNumber(text, index ? 100 : 360, index != 0, &value)) return;
        _CRColorHSB hsb = _hsb;
        double *part = index == 0 ? &hsb.h : index == 1 ? &hsb.s : &hsb.b;
        double unit = index ? 100.0 : 1.0;
        if (lround(value) == lround(*part * unit)) return;
        *part = value / unit;
        [self userSetHSB:hsb dragging:NO];
    } else {
        if (!_CRColorParseNumber(text, 255, NO, &value)) return;
        _CRColorRGB rgb = [self rgb];
        *(index == 0 ? &rgb.r : index == 1 ? &rgb.g : &rgb.b) = (int)lround(value);
        [self userSetRGB:rgb];
    }
}

/* Escape in a field closes the panel, as everywhere in it */
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    (void)control;
    (void)textView;
    if (!sel_isEqual(command, @selector(cancelOperation:))) return NO;
    [_owner _pickerEscapePressed:self];
    return YES;
}

@end

@implementation _CRColorPickerView (CRParts)

- (NSView *)tabs { return _tabs; }
- (NSView *)square { return _square; }
- (NSView *)hueBar { return _hueBar; }
- (NSView *)swatches { return _swatches; }
- (NSView *)opacityBar { return _opacityBar; }
- (NSView *)eyedropper { return _eyedropper; }
- (NSView *)oldAndNew { return _oldAndNew; }
- (NSTextField *)opacityField { return _opacityField; }
- (NSTextField *)hexField { return _hexField; }
- (NSArray<NSTextField *> *)numberFields { return _numberFields; }
- (NSPopUpButton *)numberMenu { return _numberMenu; }
- (_CRColorHSB)hsb { return _hsb; }
- (NSInteger)selectedTab { return _tab; }

- (void)setSelectedTab:(NSInteger)tab {
    if (_tab == tab) return;
    _tab = tab;
    [self placeParts];
    [_tabs setNeedsDisplay:YES];
}

- (NSRect)innerRectOfPart:(NSView *)part {
    return [part isKindOfClass:[_CRColorPart class]] ? [(_CRColorPart *)part inner] : part.bounds;
}

@end
