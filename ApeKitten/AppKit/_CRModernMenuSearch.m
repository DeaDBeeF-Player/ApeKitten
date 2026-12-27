/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The search field in the Help menu, and the rows of that menu: see _CRModernMenuSearch.h */

#import "_CRModernMenuSearch.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuContrast.h"
#import "_CRModernMenuMetrics.h"
#import "_CREvents.h"
#import "backend/_crb_events.h"
#import <math.h>

static NSColor *_cr_ms_color(uint32_t argb) {
    return [NSColor colorWithRed:((argb >> 16) & 255) / 255.0
                           green:((argb >> 8) & 255) / 255.0
                            blue:(argb & 255) / 255.0
                           alpha:(argb >> 24) / 255.0];
}

/* --- The field --- */

@implementation _CRModernMenuSearchBar {
    NSTextField *_field;
    BOOL _dark, _hadText, _clearPressed, _pointerInClear;
}
@synthesize field = _field;

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _field.bezeled = NO;
    _field.bordered = NO;
    _field.drawsBackground = NO;
    _field.editable = YES;
    _field.usesSingleLineMode = YES;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [NSFont fontWithName:_CRModernMenuFontFamily() size:CR_MM_TITLE_FONT_SIZE]
                      ?: [NSFont systemFontOfSize:CR_MM_TITLE_FONT_SIZE];
    _field.delegate = self;
    [self addSubview:_field];
    [self _takeColours];
    [self _placeField];
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)_takeColours {
    _field.textColor = _cr_ms_color(_CRModernMenuColorsFor(_dark)->fieldText);
}

- (void)coloursChanged {
    [self _takeColours];
    [self setNeedsDisplay:YES];
}

- (BOOL)dark { return _dark; }
- (void)setDark:(BOOL)dark {
    if (dark == _dark) return;
    _dark = dark;
    [self coloursChanged];
}

- (void)setRightToLeft:(BOOL)rightToLeft {
    if (rightToLeft == _rightToLeft) return;
    _rightToLeft = rightToLeft;
    _field.alignment = rightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
    [self _placeField];
    [self setNeedsDisplay:YES];
}

- (void)setComposing:(BOOL)composing {
    if (composing == _composing) return;
    _composing = composing;
    [self setNeedsDisplay:YES];
}

- (NSString *)shownPlaceholder {
    return _composing || _field.stringValue.length > 0 ? nil : _CRMenuSearchPlaceholder();
}

/* --- Where things are --- */

/* What looks like the field: as wide as the highlight of a row */
- (NSRect)_box {
    NSSize size = self.bounds.size;
    return NSMakeRect(CR_MM_HIGHLIGHT_MARGIN_X, floor((size.height - CR_MM_SEARCH_FIELD_HEIGHT) / 2),
                      fmax(size.width - 2 * CR_MM_HIGHLIGHT_MARGIN_X, 0.0), CR_MM_SEARCH_FIELD_HEIGHT);
}

- (NSRect)_mirrored:(NSRect)rect {
    if (_rightToLeft) rect.origin.x = self.bounds.size.width - NSMaxX(rect);
    return rect;
}

/* (the magnifier itself is not turned) */
- (NSRect)_iconRect {
    NSRect box = [self _box];
    return [self _mirrored:NSMakeRect(NSMinX(box) + CR_MM_ROW_PADDING_X, floor(NSMidY(box) - CR_MM_SEARCH_ICON / 2),
                                      CR_MM_SEARCH_ICON, CR_MM_SEARCH_ICON)];
}

- (NSRect)_buttonRect {
    NSRect box = [self _box];
    return [self _mirrored:NSMakeRect(NSMaxX(box) - CR_MM_SEARCH_CLEAR_WIDTH, NSMinY(box), CR_MM_SEARCH_CLEAR_WIDTH,
                                      box.size.height)];
}

- (NSRect)clearButtonRect {
    return _field.stringValue.length > 0 ? [self _buttonRect] : NSZeroRect;
}

- (void)_placeField {
    NSRect box = [self _box];
    CGFloat x = NSMinX(box) + CR_MM_ROW_PADDING_X + CR_MM_SEARCH_ICON + CR_MM_SEARCH_ICON_GAP;
    CGFloat end = NSMaxX(box) - CR_MM_SEARCH_CLEAR_WIDTH;
    _field.frame = [self _mirrored:NSMakeRect(x, floor(NSMidY(box) - CR_MM_SEARCH_TEXT_HEIGHT / 2), fmax(end - x, 1.0),
                                              CR_MM_SEARCH_TEXT_HEIGHT)];
}

- (void)setFrameSize:(NSSize)size {
    if (NSEqualSizes(size, self.frame.size)) return;
    [super setFrameSize:size];
    [self _placeField];
}

/* --- The text --- */

- (void)_textChanged {
    BOOL hasText = _field.stringValue.length > 0;
    if (hasText != _hadText) {
        _hadText = hasText;
        [self setNeedsDisplay:YES]; /* the button and the placeholder */
    }
    void (^onChange)(void) = _onChange; /* (it may be taken away while it runs) */
    if (onChange) onChange();
}

- (void)controlTextDidChange:(NSNotification *)note {
    (void)note;
    [self _textChanged];
}

- (void)clear {
    if (_field.stringValue.length == 0) return;
    _field.stringValue = @"";
    [self _textChanged];
}

/* --- The button. What the pointer does elsewhere here is of no use to the field either, and changes no focus. --- */

- (BOOL)_isInButton:(NSEvent *)event {
    return NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.clearButtonRect);
}

- (void)_setPressed:(BOOL)pressed inside:(BOOL)inside {
    if (pressed == _clearPressed && inside == _pointerInClear) return;
    _clearPressed = pressed;
    _pointerInClear = inside;
    [self setNeedsDisplayInRect:[self _buttonRect]];
}

- (void)mouseDown:(NSEvent *)event {
    if ([self _isInButton:event]) [self _setPressed:YES inside:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (_clearPressed) [self _setPressed:YES inside:[self _isInButton:event]];
}

- (void)mouseUp:(NSEvent *)event {
    BOOL clears = _clearPressed && [self _isInButton:event];
    [self _setPressed:NO inside:NO];
    if (clears) [self clear];
}

/* --- Drawing --- */

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    const _CRModernMenuColors *colors = _CRModernMenuColorsFor(_dark);
    NSRect box = [self _box];
    [_cr_ms_color(colors->fieldBackground) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:box xRadius:CR_MM_SEARCH_FIELD_RADIUS
                                     yRadius:CR_MM_SEARCH_FIELD_RADIUS] fill];
    /* the line which shows the focus follows the lower corners: the same shape, of which only its lower edge shows */
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRect:NSMakeRect(NSMinX(box), NSMaxY(box) - CR_MM_SEARCH_ACCENT, box.size.width,
                                                 CR_MM_SEARCH_ACCENT)] setClip];
    [colors->fieldLine ? _cr_ms_color(colors->fieldLine) : [NSColor controlAccentColor] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:box xRadius:CR_MM_SEARCH_FIELD_RADIUS
                                     yRadius:CR_MM_SEARCH_FIELD_RADIUS] fill];
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRect:NSMakeRect(NSMinX(box), NSMinY(box), box.size.width,
                                                 box.size.height - CR_MM_SEARCH_ACCENT)] setClip];
    [_cr_ms_color(colors->fieldBorder) setStroke];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(box, 0.5, 0.5)
                                                           xRadius:CR_MM_SEARCH_FIELD_RADIUS - 0.5
                                                           yRadius:CR_MM_SEARCH_FIELD_RADIUS - 0.5];
    border.lineWidth = 1.0;
    [border stroke];
    [NSGraphicsContext restoreGraphicsState];

    static const double lens[4] = CR_MM_SEARCH_LENS, handle[2][2] = CR_MM_SEARCH_HANDLE;
    NSRect icon = [self _iconRect];
    [_cr_ms_color(colors->fieldSymbol) setStroke];
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(icon) + lens[0], NSMinY(icon) + lens[1],
                                                                             lens[2], lens[3])];
    circle.lineWidth = CR_MM_GLYPH_LINE;
    [circle stroke];
    NSBezierPath *line = [NSBezierPath bezierPath];
    line.lineWidth = CR_MM_GLYPH_LINE;
    [line moveToPoint:NSMakePoint(NSMinX(icon) + handle[0][0], NSMinY(icon) + handle[0][1])];
    [line lineToPoint:NSMakePoint(NSMinX(icon) + handle[1][0], NSMinY(icon) + handle[1][1])];
    [line stroke];

    NSString *placeholder = self.shownPlaceholder;
    if (placeholder) {
        NSDictionary *attributes = @{ NSFontAttributeName: _field.font,
                                      NSForegroundColorAttributeName: _cr_ms_color(colors->fieldPlaceholder) };
        NSRect text = _field.frame;
        NSSize size = [placeholder sizeWithAttributes:attributes];
        /* (behind the text cursor, which would cover the edge of the first letter) */
        CGFloat x = _rightToLeft ? floor(NSMaxX(text) - 2 - size.width) : NSMinX(text) + 2;
        [placeholder drawAtPoint:NSMakePoint(x, floor(NSMidY(text) - size.height / 2))
                 withAttributes:attributes];
    }

    NSRect button = self.clearButtonRect;
    if (button.size.width <= 0.0) return;
    if (_clearPressed && _pointerInClear) {
        [_cr_ms_color(colors->highlight) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(button, CR_MM_SEARCH_CLEAR_MARGIN, CR_MM_SEARCH_CLEAR_MARGIN)
                                         xRadius:CR_MM_HIGHLIGHT_RADIUS
                                         yRadius:CR_MM_HIGHLIGHT_RADIUS] fill];
        [_cr_ms_color(colors->highlightSecondary) setStroke];
    }
    CGFloat half = CR_MM_SEARCH_CROSS / 2, x = NSMidX(button), y = NSMidY(button);
    NSBezierPath *cross = [NSBezierPath bezierPath];
    cross.lineWidth = CR_MM_GLYPH_LINE;
    [cross moveToPoint:NSMakePoint(x - half, y - half)];
    [cross lineToPoint:NSMakePoint(x + half, y + half)];
    [cross moveToPoint:NSMakePoint(x + half, y - half)];
    [cross lineToPoint:NSMakePoint(x - half, y + half)];
    [cross stroke];
}
@end

/* --- The rows --- */

@implementation _CRModernMenuSearch {
    _CRMenuSearchIndex *_index;
    _CRModernMenuRow *_fieldRow;
}

- (instancetype)initWithMenu:(NSMenu *)menu mainMenu:(NSMenu *)mainMenu {
    self = [super init];
    if (!self) return nil;
    _menu = menu;
    _menuRows = @[];
    _index = [[_CRMenuSearchIndex alloc] initWithMenu:mainMenu];
    _bar = [[_CRModernMenuSearchBar alloc] initWithFrame:NSMakeRect(0.0, 0.0, CR_MM_SEARCH_WIDTH, CR_MM_SEARCH_ROW_HEIGHT)];
    _fieldRow = [_CRModernMenuRow rowWithView:_bar height:CR_MM_SEARCH_ROW_HEIGHT];
    return self;
}

- (BOOL)hasText { return _bar.field.stringValue.length > 0; }

+ (CGFloat)greatestHeight {
    return 2 * (_CRModernMenuBorderNow() + CR_MM_MENU_PADDING) + CR_MM_SEARCH_ROW_HEIGHT +
           _CRMenuSearchMaximumResults * CR_MM_ROW_HEIGHT_SHORTCUTS;
}

static _CRModernMenuRow *_cr_ms_row(_CRMenuSearchResult *result) {
    NSUInteger titleStart = result.pathText.length - result.title.length;
    NSMutableArray<NSValue *> *bold = [NSMutableArray array];
    for (NSValue *value in result.titleRanges) {
        NSRange range = value.rangeValue;
        [bold addObject:[NSValue valueWithRange:NSMakeRange(titleStart + range.location, range.length)]];
    }
    _CRModernMenuRow *row = [_CRModernMenuRow rowWithResult:result.pathText
                                                 titleStart:titleStart
                                                 boldRanges:bold
                                                   shortcut:_CRMenuItemShortcutText(result.item)
                                               opensSubmenu:result.opensSubmenu
                                                    enabled:result.isEnabled];
    row.representedObject = result;
    if (result.opensSubmenu) row.item = result.item; /* (its submenu is the menu which opens) */
    return row;
}

- (NSArray<_CRModernMenuRow *> *)rows {
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray arrayWithObject:_fieldRow];
    NSString *text = _bar.field.stringValue;
    _foundNothing = NO;
    if ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length == 0) {
        [rows addObjectsFromArray:_menuRows];
        return rows;
    }
    for (_CRMenuSearchResult *result in [_index resultsForText:text]) [rows addObject:_cr_ms_row(result)];
    _foundNothing = rows.count == 1;
    if (_foundNothing) {
        [rows addObject:[_CRModernMenuRow rowWithTitle:_CRMenuSearchNoResultsText() path:nil shortcut:nil enabled:NO]];
    }
    return rows;
}
@end

NSMenu *_CRModernMenuSearchMenu(void) {
    return NSApp.helpMenu;
}

BOOL _CRModernMenuHasSearch(void) {
    NSMenu *menu = _CRModernMenuSearchMenu();
    if (!menu || !_CRModernMenusInUse()) return NO;
    for (NSMenuItem *item in NSApp.mainMenu.itemArray) {
        if (item.submenu == menu) return !item.isHidden && item.isEnabled;
    }
    return NO;
}

/* --- The shortcut --- */

BOOL _CRModernMenuIsSearchKey(CRKey key, unsigned keycode, NSEventModifierFlags flags) {
    const NSEventModifierFlags all = NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption |
                                     NSEventModifierFlagCommand;
    if ((flags & all) != (NSEventModifierFlagShift | NSEventModifierFlagControl)) return NO;
    /* "?" is what "/" with Shift types on many layouts, and what the shortcut stands for on macOS */
    if (key == '/' || key == '?') return YES;
    /* On a Russian layout that key types "." and ",", and a shortcut is at the place where it is on a US keyboard */
    return keycode && _crb_scan_code(keycode) == 0x35 && _crb_layout_has_other_script(key, keycode);
}
