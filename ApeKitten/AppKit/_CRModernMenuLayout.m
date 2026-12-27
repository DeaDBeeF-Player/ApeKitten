/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The layout of the menus which ApeKitten draws itself: see _CRModernMenuLayout.h */

#import "_CRModernMenuLayout.h"
#import "_CRModernMenuMetrics.h"
#import "_CRDrawing.h"
#import "_CREvents.h"
#import "_CRMenuAlternates.h"
#import "_CRMenus.h"
#import "_CRView.h"
#import "_CRViewLayout.h"
#import "backend/_crb_text.h"
#import <math.h>
#import <string.h>

/* --- Text --- */

NSString *_CRModernMenuFontFamily(void) {
    static NSString *preferred;
    static BOOL looked;
    if (!looked) {
        looked = YES;
        for (NSString *family in CR_MM_FONT_FAMILIES) {
            if (_crb_font_family_exists(family)) {
                preferred = family;
                break;
            }
        }
    }
    return preferred ?: _CRSystemFontFamily(); /* (which follows the settings of the desktop) */
}

CGFloat _CRModernMenuStyledTextWidth(NSString *text, CGFloat fontSize, NSUInteger traits) {
    const char *utf8 = text.UTF8String;
    if (!utf8 || !*utf8) return 0.0;
    return _crb_text_measure_run(_CRModernMenuFontFamily(), fontSize, (CRFontTraits)traits, utf8, strlen(utf8));
}

CGFloat _CRModernMenuTextWidth(NSString *text, CGFloat fontSize) {
    return _CRModernMenuStyledTextWidth(text, fontSize, CRFontTraitsRegular);
}

CGFloat _CRModernMenuBarFontSize(void) {
    return CR_MM_TITLE_FONT_SIZE * [NSFont menuBarFontOfSize:0.0].pointSize / [NSFont menuFontOfSize:0.0].pointSize;
}

NSUInteger _CRModernMenuBarFontTraits(void) {
    return _CRFontTraits([NSFont menuBarFontOfSize:0.0]);
}

/* In whole points, so that the columns are the same at every scale */
static CGFloat _cr_mm_title_width(NSString *text, CGFloat factor) {
    return ceil(_CRModernMenuTextWidth(text, CR_MM_TITLE_FONT_SIZE * factor) - 0.01);
}

static CGFloat _cr_mm_small_width(NSString *text, CGFloat factor) {
    return ceil(_CRModernMenuTextWidth(text, CR_MM_SHORTCUT_FONT_SIZE * factor) - 0.01);
}

/* A row is one line */
static NSString *_cr_mm_one_line(NSString *text) {
    NSString *line = text ?: @"";
    for (NSString *control in @[ @"\r\n", @"\n", @"\r", @"\t" ]) {
        line = [line stringByReplacingOccurrencesOfString:control withString:@" "];
    }
    return line;
}

/* --- The text of a search result --- */

/* Letters of a script which is written from right to left: the pieces of such a text can't be put one after the other, so
   nothing in it is bold */
static BOOL _cr_mm_has_right_to_left(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 0x0590 && c <= 0x08FF) || (c >= 0xFB1D && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFC)) return YES;
    }
    return NO;
}

/* (results are only in a menu of the bar, which has the default size) */
static CGFloat _cr_mm_styled_width(NSString *text, NSArray<NSValue *> *bold) {
    __block CGFloat width = 0.0;
    _CRModernMenuEachRun(text, bold, ^(NSString *run, BOOL isBold) {
        const char *utf8 = run.UTF8String;
        if (utf8) {
            width += _crb_text_measure_run(_CRModernMenuFontFamily(), CR_MM_TITLE_FONT_SIZE,
                                           isBold ? CRFontTraitBold : CRFontTraitsRegular, utf8, strlen(utf8));
        }
    });
    return ceil(width - 0.01);
}

void _CRModernMenuEachRun(NSString *text, NSArray<NSValue *> *bold, void (^block)(NSString *run, BOOL isBold)) {
    NSUInteger at = 0;
    for (NSValue *value in bold) {
        NSRange range = value.rangeValue;
        if (range.location < at || range.length == 0 || NSMaxRange(range) > text.length) continue;
        if (range.location > at) block([text substringWithRange:NSMakeRange(at, range.location - at)], NO);
        block([text substringWithRange:range], YES);
        at = NSMaxRange(range);
    }
    if (at < text.length) block([text substringFromIndex:at], NO);
}

/* The text with an ellipsis in the place of a range, and what is left of the bold ranges */
static NSString *_cr_mm_without(NSString *text, NSRange cut, NSArray<NSValue *> *bold, NSArray<NSValue *> **outBold) {
    NSMutableArray<NSValue *> *left = [NSMutableArray array];
    NSUInteger end = NSMaxRange(cut);
    for (NSValue *value in bold) {
        NSRange range = value.rangeValue;
        NSUInteger from = range.location, to = NSMaxRange(range);
        if (from < cut.location) {
            [left addObject:[NSValue valueWithRange:NSMakeRange(from, MIN(to, cut.location) - from)]];
        }
        if (to > end) {
            NSUInteger start = MAX(from, end);
            [left addObject:[NSValue valueWithRange:NSMakeRange(start - cut.length + 1, to - start)]];
        }
    }
    *outBold = left;
    return [NSString stringWithFormat:@"%@\u2026%@", [text substringToIndex:cut.location], [text substringFromIndex:end]];
}

/* Where the characters of a range begin (whole ones: a letter with its accents), and where the last one ends */
static NSArray<NSNumber *> *_cr_mm_borders(NSString *text, NSRange range) {
    NSMutableArray<NSNumber *> *borders = [NSMutableArray array];
    NSUInteger at = range.location;
    while (at < NSMaxRange(range)) {
        [borders addObject:@(at)];
        NSUInteger next = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:at]);
        at = next > at ? next : at + 1;
    }
    [borders addObject:@(NSMaxRange(range))];
    return borders;
}

/* Takes as few characters as possible out of a range: at its end, or in its middle. NO: even without all of them the text
   is too wide; it is given back without them. */
static BOOL _cr_mm_cut(NSString **text, NSArray<NSValue *> **bold, NSRange range, BOOL inMiddle, CGFloat width) {
    NSArray<NSNumber *> *borders = _cr_mm_borders(*text, range);
    NSUInteger count = borders.count - 1, low = 0, high = count; /* how many characters stay */
    NSString *best = nil;
    NSArray<NSValue *> *bestBold = nil;
    BOOL fits = NO;
    while (count > 0) {
        NSUInteger keep = best ? (low + high) / 2 : 0;
        NSUInteger behind = inMiddle ? (keep + 1) / 2 : 0;
        NSUInteger from = borders[keep - behind].unsignedIntegerValue, to = borders[count - behind].unsignedIntegerValue;
        NSArray<NSValue *> *left;
        NSString *shorter = _cr_mm_without(*text, NSMakeRange(from, to - from), *bold, &left);
        BOOL good = _cr_mm_styled_width(shorter, left) <= width;
        if (good || !best) {
            best = shorter;
            bestBold = left;
        }
        if (keep == 0) fits = good;
        if (!fits) break;
        if (good) low = keep + 1;
        else high = keep;
        if (low >= high) break;
    }
    if (best) {
        *text = best;
        *bold = bestBold;
    }
    return fits;
}

/* The pieces of the title between the bold ranges */
static NSArray<NSValue *> *_cr_mm_gaps(NSString *text, NSUInteger titleStart, NSArray<NSValue *> *bold) {
    NSMutableArray<NSValue *> *gaps = [NSMutableArray array];
    NSUInteger at = titleStart;
    for (NSUInteger i = 0; i <= bold.count; i++) {
        NSRange range = i < bold.count ? bold[i].rangeValue : NSMakeRange(text.length, 0);
        if (range.location > at) [gaps addObject:[NSValue valueWithRange:NSMakeRange(at, range.location - at)]];
        at = MAX(at, NSMaxRange(range));
    }
    return gaps;
}

/* Cuts the title in the middle of a piece which didn't match: of the one which loses the fewest letters by it. If none is
   long enough the longest one goes as a whole, then the next. NO: what matched is too wide by itself. */
static BOOL _cr_mm_cut_title(NSString **text, NSArray<NSValue *> **bold, NSUInteger titleStart, CGFloat width) {
    while (YES) {
        NSString *best = nil;
        NSArray<NSValue *> *bestBold = nil;
        BOOL fits = NO;
        for (NSValue *gap in _cr_mm_gaps(*text, titleStart, *bold)) {
            if (gap.rangeValue.length < 2) continue; /* (the ellipsis is not shorter) */
            NSString *shorter = *text;
            NSArray<NSValue *> *left = *bold;
            BOOL good = _cr_mm_cut(&shorter, &left, gap.rangeValue, YES, width);
            if (best && (good != fits ? !good : good ? shorter.length <= best.length : shorter.length >= best.length)) continue;
            best = shorter;
            bestBold = left;
            fits = good;
        }
        if (!best) return NO;
        *text = best;
        *bold = bestBold;
        if (fits) return YES;
    }
}

NSString *_CRModernMenuFitResult(NSString *text, NSUInteger titleStart, NSArray<NSValue *> *bold, CGFloat width,
                                 NSArray<NSValue *> **outBold) {
    BOOL drawsBold = !_cr_mm_has_right_to_left(text);
    titleStart = MIN(titleStart, text.length);
    BOOL fits = _cr_mm_styled_width(text, bold) <= width;
    NSUInteger separator = [@" > " length];
    if (!fits && titleStart > separator) {
        /* What the title is in says least: it is cut at its end, and as many letters of it stay as there is room for */
        NSUInteger length = text.length;
        fits = _cr_mm_cut(&text, &bold, NSMakeRange(0, titleStart - separator), NO, width);
        titleStart = titleStart + text.length - length;
    }
    if (!fits) fits = _cr_mm_cut_title(&text, &bold, titleStart, width);
    if (!fits) _cr_mm_cut(&text, &bold, NSMakeRange(titleStart, text.length - titleStart), YES, width);
    *outBold = drawsBold ? bold : @[];
    return text;
}

/* --- Rows --- */

@interface _CRModernMenuRow () {
@public
    BOOL _isResult;
    NSUInteger _titleStart;
    NSArray<NSValue *> *_boldRanges, *_shownBoldRanges;
    NSString *_shownText;
    _CRModernMenuRowKind _kind;
    NSString *_title, *_path, *_shortcut;
    BOOL _enabled, _hasSubmenu;
    NSControlStateValue _state;
    NSImage *_image;
    NSView *_view;
    CGFloat _viewHeight, _viewWidth;
    NSRect _frame;
    NSArray<_CRModernMenuRow *> *_alternates;
    NSEventModifierFlags _alternateModifiers;
}
@end

@implementation _CRModernMenuRow
@synthesize kind = _kind, title = _title, path = _path, shortcut = _shortcut, enabled = _enabled, state = _state;
@synthesize hasSubmenu = _hasSubmenu, image = _image, view = _view, frame = _frame;
@synthesize shownText = _shownText, shownBoldRanges = _shownBoldRanges;
@synthesize alternates = _alternates, alternateModifiers = _alternateModifiers;

+ (instancetype)rowWithItem:(NSMenuItem *)item inMenu:(NSMenu *)menu {
    _CRModernMenuRow *row = [[self alloc] init];
    row->_kind = _CRModernMenuRowItem;
    row.item = item;
    row->_enabled = item.isEnabled;
    if (item.view) {
        /* (nothing but the view is drawn, so the menu needs no columns for the rest) */
        row->_kind = _CRModernMenuRowView;
        row->_title = @"";
        row->_view = item.view;
        row->_viewHeight = ceil(item.view.frame.size.height);
        row->_viewWidth = ceil([item _leastViewWidth]);
        return row;
    }
    row->_hasSubmenu = item.submenu != nil;
    row->_title = _cr_mm_one_line(row->_hasSubmenu ? _CRMenuSubmenuTitle(menu, item) : item.title);
    row->_state = row->_hasSubmenu ? NSControlStateValueOff : item.state;
    row->_shortcut = row->_hasSubmenu ? nil : _CRMenuItemShortcutText(item);
    if (item.preferredImageVisibility != NSMenuItemImageVisibilityHidden) row->_image = item.image;
    return row;
}

+ (instancetype)separatorRow {
    _CRModernMenuRow *row = [[self alloc] init];
    row->_kind = _CRModernMenuRowSeparator;
    row->_title = @"";
    return row;
}

+ (instancetype)rowWithView:(NSView *)view height:(CGFloat)height {
    _CRModernMenuRow *row = [[self alloc] init];
    row->_kind = _CRModernMenuRowView;
    row->_title = @"";
    row->_view = view;
    row->_viewHeight = height;
    row->_enabled = YES;
    return row;
}

+ (instancetype)rowWithTitle:(NSString *)title path:(NSString *)path shortcut:(NSString *)shortcut enabled:(BOOL)enabled {
    _CRModernMenuRow *row = [[self alloc] init];
    row->_kind = _CRModernMenuRowText;
    row->_title = _cr_mm_one_line(title);
    row->_path = path.length > 0 ? _cr_mm_one_line(path) : nil;
    row->_shortcut = shortcut.length > 0 ? [shortcut copy] : nil;
    row->_enabled = enabled;
    return row;
}

+ (instancetype)rowWithResult:(NSString *)text
                   titleStart:(NSUInteger)titleStart
                   boldRanges:(NSArray<NSValue *> *)ranges
                     shortcut:(NSString *)shortcut
                 opensSubmenu:(BOOL)opensSubmenu
                      enabled:(BOOL)enabled {
    /* (one character for one, so that the ranges stay right) */
    for (NSString *control in @[ @"\n", @"\r", @"\t" ]) {
        text = [text stringByReplacingOccurrencesOfString:control withString:@" "];
    }
    _CRModernMenuRow *row = [self rowWithTitle:text path:nil shortcut:opensSubmenu ? nil : shortcut enabled:enabled];
    row->_isResult = YES;
    row->_titleStart = titleStart;
    row->_boldRanges = [ranges copy];
    row->_hasSubmenu = opensSubmenu;
    return row;
}

+ (instancetype)spaceRowWithHeight:(CGFloat)height {
    _CRModernMenuRow *row = [[self alloc] init];
    row->_kind = _CRModernMenuRowView;
    row->_title = @"";
    row->_viewHeight = height;
    return row;
}

+ (NSArray<_CRModernMenuRow *> *)rowsOfMenu:(NSMenu *)menu
                                contextView:(NSView *)contextView
                                askDelegate:(BOOL)askDelegate {
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray array];
    void (^add)(NSMenuItem *, BOOL) = ^(NSMenuItem *item, BOOL startsGroup) {
        if (startsGroup) [rows addObject:[self separatorRow]];
        _CRMenuItemValidate(item, contextView);
        _CRModernMenuRow *row = [self rowWithItem:item inMenu:menu];
        [rows addObject:row];
        NSMutableArray<_CRModernMenuRow *> *alternates = nil;
        for (NSMenuItem *other in _CRMenuItemAlternates(item)) {
            _CRMenuItemValidate(other, contextView);
            _CRModernMenuRow *alternate = [self rowWithItem:other inMenu:menu];
            alternate->_alternateModifiers = _CRMenuItemAlternateModifiers(other);
            if (!alternates) alternates = [NSMutableArray array];
            [alternates addObject:alternate];
        }
        row->_alternates = [alternates copy];
    };
    _CRMenuRefreshBegin(nil); /* (what the validation changes is shown here: the bars are not built again for it) */
    if (askDelegate) _CRMenuEnumerate(menu, add);
    else _CRMenuEnumerateUpdated(menu, add);
    _CRMenuRefreshEnd();
    return rows;
}

- (BOOL)selectable {
    if (_isResult) return YES;
    return _enabled && (_kind == _CRModernMenuRowItem || _kind == _CRModernMenuRowText || self.hasItemView);
}

- (BOOL)hasItemView { return _view && _item; }

/* A view which accepts the first responder, or a control which does something, in it or itself */
static BOOL _cr_mm_uses_keys(NSView *view) {
    if (view.hidden) return NO;
    if (_CRViewIsKeyViewCandidate(view)) return YES;
    if (_CRViewIsPushControl(view) && ((NSControl *)view).enabled && !_CRViewIsKeptFromTab(view)) return YES;
    for (NSView *subview in view.subviews) {
        if (_cr_mm_uses_keys(subview)) return YES;
    }
    return NO;
}

- (BOOL)takesKeyboard {
    return self.selectable && (!self.hasItemView || _cr_mm_uses_keys(_view));
}

- (NSRect)viewFrame {
    if (!self.hasItemView) return NSMakeRect(0.0, 0.0, _frame.size.width, _viewHeight);
    NSSize size = NSMakeSize(_viewWidth, _viewHeight);
    return _CRFrameAutoresized(NSMakeRect(0.0, 0.0, size.width, size.height), _view.autoresizingMask, size,
                               NSMakeSize(_frame.size.width, size.height));
}
@end

/* --- A menu --- */

CGFloat _CRModernMenuBorder(_CRModernMenuStyle style) {
    return style == _CRModernMenuStyleContrast ? CR_MM_MENU_BORDER_CONTRAST : CR_MM_MENU_BORDER;
}

#define CR_MM_CONTENT_Y (_border + CR_MM_MENU_PADDING)

@implementation _CRModernMenuLayout {
    CGFloat _border;
    CGFloat _contentHeight; /* of all rows */
    NSFont *_font;
    NSEventModifierFlags _shownModifiers;
}
@synthesize baseRows = _baseRows, alternateModifiers = _alternateModifiers;

- (instancetype)initWithRows:(NSArray<_CRModernMenuRow *> *)rows options:(_CRModernMenuOptions)options {
    return [self initWithRows:rows options:options font:nil];
}

- (instancetype)layoutWithHeight:(CGFloat)height {
    _CRModernMenuOptions options = { _style, _size.width, _size.width, height };
    _CRModernMenuLayout *layout = [[_CRModernMenuLayout alloc] initWithRows:_baseRows options:options font:_font];
    layout.rightToLeft = _rightToLeft;
    [layout showAlternatesForModifiers:_shownModifiers];
    return layout;
}

- (BOOL)showAlternatesForModifiers:(NSEventModifierFlags)modifiers {
    _shownModifiers = modifiers & (NSEventModifierFlagShift | NSEventModifierFlagOption);
    if (!_alternateModifiers) return NO;
    NSMutableArray<_CRModernMenuRow *> *rows = [_baseRows mutableCopy];
    BOOL changed = NO;
    for (NSUInteger i = 0; i < rows.count; i++) {
        for (_CRModernMenuRow *alternate in rows[i]->_alternates) {
            if (alternate->_alternateModifiers != _shownModifiers) continue;
            rows[i] = alternate;
            break;
        }
        if (rows[i] != _rows[i]) changed = YES;
    }
    if (changed) _rows = [rows copy];
    return changed;
}

- (NSRect)mirrored:(NSRect)rect {
    if (_rightToLeft) rect.origin.x = _size.width - NSMaxX(rect);
    return rect;
}

- (CGFloat)scaled:(CGFloat)points {
    return _factor == 1.0 ? points : round(points * _factor);
}

- (instancetype)initWithRows:(NSArray<_CRModernMenuRow *> *)rows options:(_CRModernMenuOptions)options font:(NSFont *)font {
    self = [super init];
    if (!self) return nil;
    _factor = font ? fmax(font.pointSize / [NSFont menuFontOfSize:0.0].pointSize, CR_MM_FACTOR_MIN) : 1.0;
    _font = font;
    _rows = _baseRows = [rows copy];
    _style = options.style;
    _border = _CRModernMenuBorder(_style);
    NSMutableArray<_CRModernMenuRow *> *all = [NSMutableArray arrayWithArray:_rows]; /* with the alternates */
    for (_CRModernMenuRow *row in _rows) {
        for (_CRModernMenuRow *alternate in row->_alternates) {
            [all addObject:alternate];
            _alternateModifiers |= alternate->_alternateModifiers;
        }
    }

    BOOL checks = NO, icons = NO, shortcuts = NO;
    for (_CRModernMenuRow *row in all) {
        /* An NSMenuItem doesn't tell that it can be checked: the column is there when an item is checked now */
        if (row->_state != NSControlStateValueOff) checks = YES;
        if (row->_image) icons = YES;
        if (row->_shortcut) {
            shortcuts = YES;
            _shortcutWidth = fmax(_shortcutWidth, _cr_mm_small_width(row->_shortcut, _factor));
        }
    }
    CGFloat contentX = _border + CR_MM_HIGHLIGHT_MARGIN_X + [self scaled:CR_MM_ROW_PADDING_X];
    _checkX = contentX;
    _iconX = _checkX + (checks ? [self scaled:CR_MM_CHECK_COLUMN] : 0.0);
    _titleX = _iconX + (icons ? [self scaled:CR_MM_ICON_COLUMN] : 0.0);

    CGFloat width = options.minimumWidth > 0.0 ? options.minimumWidth : [self scaled:CR_MM_MENU_MIN_WIDTH];
    CGFloat y = CR_MM_CONTENT_Y;
    for (_CRModernMenuRow *row in _rows) {
        CGFloat height = [self _heightOfRow:row shortcuts:shortcuts];
        for (_CRModernMenuRow *alternate in row->_alternates) {
            height = fmax(height, [self _heightOfRow:alternate shortcuts:shortcuts]);
        }
        row->_frame = NSMakeRect(_border, y, 0.0, height);
        y += height;
    }
    for (_CRModernMenuRow *row in all) {
        if (row->_kind == _CRModernMenuRowView) width = fmax(width, row->_viewWidth + 2 * _border);
        if (row->_kind == _CRModernMenuRowSeparator || row->_kind == _CRModernMenuRowView) continue;
        width = fmax(width, _titleX + (row->_isResult ? _cr_mm_styled_width(row->_title, row->_boldRanges)
                                                      : _cr_mm_title_width(row->_title, _factor)) +
                            (row->_path ? [self scaled:CR_MM_PATH_GAP] + _cr_mm_small_width(row->_path, _factor) : 0.0) +
                            [self _trailingWidthOfRow:row] + contentX);
    }
    if (options.maximumWidth > 0.0) width = fmin(width, options.maximumWidth);
    for (_CRModernMenuRow *row in _rows) {
        row->_frame.size.width = fmax(width - 2 * _border, 0.0);
        for (_CRModernMenuRow *alternate in row->_alternates) alternate->_frame = row->_frame;
    }
    _trailingX = width - contentX;
    for (_CRModernMenuRow *row in _rows) {
        if (!row->_isResult) continue;
        CGFloat room = _trailingX - [self _trailingWidthOfRow:row] - _titleX;
        NSArray<NSValue *> *bold;
        row->_shownText = _CRModernMenuFitResult(row->_title, row->_titleStart, row->_boldRanges, room, &bold);
        row->_shownBoldRanges = bold;
    }
    _contentHeight = y - CR_MM_CONTENT_Y;

    CGFloat minimumHeight = [self scaled:CR_MM_MENU_MIN_HEIGHT];
    CGFloat height = fmax(_contentHeight + 2 * CR_MM_CONTENT_Y, minimumHeight);
    if (options.maximumHeight > 0.0) height = fmin(height, fmax(options.maximumHeight, minimumHeight));
    _size = NSMakeSize(width, height);
    return self;
}

/* shortcuts: whether the menu has any */
- (CGFloat)_heightOfRow:(_CRModernMenuRow *)row shortcuts:(BOOL)shortcuts {
    if (row->_kind == _CRModernMenuRowSeparator) return CR_MM_SEPARATOR_HEIGHT + 2 * CR_MM_SEPARATOR_MARGIN;
    if (row->_kind == _CRModernMenuRowView) return row->_viewHeight;
    CGFloat height = shortcuts && !row->_hasSubmenu ? CR_MM_ROW_HEIGHT_SHORTCUTS : CR_MM_ROW_HEIGHT;
    if (row->_isResult) height = CR_MM_ROW_HEIGHT_SHORTCUTS; /* (they don't move with each letter typed) */
    return fmax([self scaled:height], CR_MM_ROW_HEIGHT_MIN);
}

/* What the row needs behind its title: all commands share the column of the shortcuts, also those without one. The texts of
   search results are long, they get the room which is there. */
- (CGFloat)_trailingWidthOfRow:(_CRModernMenuRow *)row {
    if (row->_hasSubmenu) return [self scaled:CR_MM_ARROW_GAP] + [self scaled:CR_MM_ARROW_SIZE];
    CGFloat shortcut = _shortcutWidth;
    if (row->_isResult) shortcut = row->_shortcut ? _cr_mm_small_width(row->_shortcut, _factor) : 0.0;
    return shortcut > 0.0 ? [self scaled:CR_MM_SHORTCUT_GAP] + shortcut : 0.0;
}

- (_CRModernMenuRow *)_rowAt:(NSInteger)index {
    return index >= 0 && index < (NSInteger)_rows.count ? _rows[(NSUInteger)index] : nil;
}

- (CGFloat)heightWithRows:(NSInteger)count {
    _CRModernMenuRow *last = [self _rowAt:MIN(count, (NSInteger)_rows.count) - 1];
    return last ? NSMaxY(last->_frame) + CR_MM_CONTENT_Y : 0.0;
}

- (CGFloat)titleEndOfRow:(NSInteger)index {
    _CRModernMenuRow *row = [self _rowAt:index];
    return row ? fmax(_trailingX - [self _trailingWidthOfRow:row], _titleX) : 0.0;
}

- (NSRect)highlightOfRow:(NSInteger)index {
    _CRModernMenuRow *row = [self _rowAt:index];
    return row ? NSInsetRect(row->_frame, CR_MM_HIGHLIGHT_MARGIN_X, CR_MM_HIGHLIGHT_MARGIN_Y) : NSZeroRect;
}

- (NSRect)visibleRowsRect {
    return NSMakeRect(_border, CR_MM_CONTENT_Y, fmax(_size.width - 2 * _border, 0.0),
                      _size.height - 2 * CR_MM_CONTENT_Y);
}

- (NSInteger)rowAtPoint:(NSPoint)point scrollOffset:(CGFloat)offset {
    if (!NSPointInRect(point, self.visibleRowsRect)) return -1;
    point.y += offset;
    NSInteger index = 0;
    for (_CRModernMenuRow *row in _rows) {
        if (NSPointInRect(point, row->_frame)) return row->_kind == _CRModernMenuRowSeparator ? -1 : index;
        index++;
    }
    return -1;
}

- (NSInteger)rowAfter:(NSInteger)index down:(BOOL)down {
    NSInteger count = (NSInteger)_rows.count;
    if (count == 0) return -1;
    if (index < 0 || index >= count) index = down ? -1 : count;
    for (NSInteger i = 0; i < count; i++) {
        index += down ? 1 : -1;
        if (index >= count) index = 0;
        if (index < 0) index = count - 1;
        if ([self _rowAt:index].takesKeyboard) return index;
    }
    return -1;
}

/* --- Scrolling --- */

- (CGFloat)maximumScrollOffset {
    return fmax(_contentHeight - self.visibleRowsRect.size.height, 0.0);
}

- (CGFloat)clampedScrollOffset:(CGFloat)offset {
    return fmin(fmax(offset, 0.0), self.maximumScrollOffset);
}

- (CGFloat)scrollOffset:(CGFloat)offset byNotches:(CGFloat)notches {
    CGFloat visible = self.visibleRowsRect.size.height;
    CGFloat step = fmin(fmax(CR_MM_SCROLL_STEP_MIN, round(visible * CR_MM_SCROLL_STEP_PART)), visible);
    return [self clampedScrollOffset:offset + round(notches * step)];
}

- (CGFloat)scrollOffset:(CGFloat)offset toShowRow:(NSInteger)index {
    offset = [self clampedScrollOffset:offset];
    _CRModernMenuRow *row = [self _rowAt:index];
    if (!row) return offset;
    CGFloat top = NSMinY(row->_frame) - CR_MM_CONTENT_Y, bottom = NSMaxY(row->_frame) - CR_MM_CONTENT_Y;
    /* a search field or a disabled row at the end is not reached by itself */
    if (index == [self rowAfter:-1 down:YES]) top = 0.0;
    if (index == [self rowAfter:-1 down:NO]) bottom = _contentHeight;
    CGFloat visible = self.visibleRowsRect.size.height;
    if (offset < bottom - visible) offset = bottom - visible;
    if (offset > top) offset = top;
    /* (what is beyond the row must not push the row itself out) */
    CGFloat rowTop = NSMinY(row->_frame) - CR_MM_CONTENT_Y, rowBottom = NSMaxY(row->_frame) - CR_MM_CONTENT_Y;
    if (offset < rowBottom - visible) offset = rowBottom - visible;
    if (offset > rowTop) offset = rowTop;
    return [self clampedScrollOffset:offset];
}

- (NSRect)scrollBarAtOffset:(CGFloat)offset {
    CGFloat maximum = self.maximumScrollOffset;
    if (maximum <= 0.0) return NSZeroRect;
    NSRect rows = self.visibleRowsRect;
    CGFloat height = rows.size.height * rows.size.height / _contentHeight;
    height = fmin(fmax(height, CR_MM_SCROLL_BAR_MIN), rows.size.height);
    CGFloat y = NSMinY(rows) + (rows.size.height - height) * [self clampedScrollOffset:offset] / maximum;
    return [self mirrored:NSMakeRect(NSMaxX(rows) - CR_MM_SCROLL_BAR_MARGIN - CR_MM_SCROLL_BAR_WIDTH, y,
                                     CR_MM_SCROLL_BAR_WIDTH, height)];
}
@end

/* --- The room for the shadow --- */

NSEdgeInsets _CRModernMenuInsets(_CRModernMenuStyle style, NSInteger level) {
    if (style != _CRModernMenuStyleShadow) return NSEdgeInsetsMake(0.0, 0.0, 0.0, 0.0);
    CGFloat e = fmin((CR_MM_SHADOW_Z + CR_MM_SHADOW_Z_LEVEL * (level > 0 ? level : 0)) / 2, CR_MM_SHADOW_E_MAX);
    CGFloat down = e * CR_MM_SHADOW_DOWN;
    /* (the second layer reaches out less far than the first one, above and below too) */
    return NSEdgeInsetsMake(ceil(e - down), ceil(e), ceil(e + down), ceil(e));
}

/* --- The menu bar --- */

@interface _CRModernMenuBarItem () {
@public
    NSMenuItem *_item;
    NSString *_title;
    BOOL _enabled;
    CGFloat _titleWidth;
    NSRect _frame;
}
@end

@implementation _CRModernMenuBarItem
@synthesize item = _item, title = _title, enabled = _enabled, frame = _frame;

- (CGFloat)_width {
    return _titleWidth + 2 * CR_MM_BAR_ITEM_PADDING;
}

- (instancetype)_copyAtX:(CGFloat)x {
    _CRModernMenuBarItem *copy = [[_CRModernMenuBarItem alloc] init];
    copy->_item = _item;
    copy->_title = _title;
    copy->_enabled = _enabled;
    copy->_titleWidth = _titleWidth;
    copy->_frame = NSMakeRect(x, 0.0, [self _width], CR_MM_BAR_HEIGHT);
    return copy;
}
@end

@implementation _CRModernMenuBarLayout {
    NSMenu *_menu;
    NSArray<_CRModernMenuBarItem *> *_all; /* those which don't fit too; their frames mean nothing */
}

- (instancetype)initWithMenu:(NSMenu *)menu width:(CGFloat)width askDelegate:(BOOL)askDelegate {
    NSMutableArray<_CRModernMenuBarItem *> *all = [NSMutableArray array];
    void (^add)(NSMenuItem *, BOOL) = ^(NSMenuItem *item, BOOL startsGroup) {
        (void)startsGroup; /* as in the bars of the systems, a separator shows nothing */
        _CRMenuItemValidate(item, nil);
        _CRModernMenuBarItem *entry = [[_CRModernMenuBarItem alloc] init];
        entry->_item = item;
        entry->_title = _cr_mm_one_line(item.submenu ? _CRMenuSubmenuTitle(menu, item) : item.title);
        entry->_enabled = item.isEnabled;
        /* (a bar doesn't follow the font of its menu) */
        entry->_titleWidth = ceil(_CRModernMenuStyledTextWidth(entry->_title, _CRModernMenuBarFontSize(),
                                                               _CRModernMenuBarFontTraits()) - 0.01);
        [all addObject:entry];
    };
    _CRMenuRefreshBegin(nil);
    if (askDelegate) _CRMenuEnumerate(menu, add);
    else _CRMenuEnumerateUpdated(menu, add);
    _CRMenuRefreshEnd();
    return [self _initWithItems:all menu:menu width:width];
}

- (instancetype)layoutWithWidth:(CGFloat)width {
    return [[_CRModernMenuBarLayout alloc] _initWithItems:_all menu:_menu width:width];
}

- (instancetype)_initWithItems:(NSArray<_CRModernMenuBarItem *> *)all menu:(NSMenu *)menu width:(CGFloat)width {
    self = [super init];
    if (!self) return nil;
    _menu = menu;
    _all = [all copy];
    CGFloat needed = 2 * CR_MM_BAR_MARGIN;
    for (_CRModernMenuBarItem *entry in _all) {
        needed += [entry _width] + (entry == _all.firstObject ? 0.0 : CR_MM_BAR_ITEM_GAP);
    }
    _CRModernMenuBarItem *more = nil;
    if (width > 0.0 && needed > width) {
        more = [[_CRModernMenuBarItem alloc] init];
        more->_title = @"";
        more->_enabled = YES;
        more->_titleWidth = 2 * CR_MM_BAR_DOT_DISTANCE + CR_MM_BAR_DOT_SIZE;
    }
    NSMutableArray<_CRModernMenuBarItem *> *shown = [NSMutableArray array];
    CGFloat x = CR_MM_BAR_MARGIN;
    CGFloat end = width - CR_MM_BAR_MARGIN - [more _width] - CR_MM_BAR_ITEM_GAP;
    for (_CRModernMenuBarItem *entry in _all) {
        if (more && x + [entry _width] > end) break;
        _CRModernMenuBarItem *placed = [entry _copyAtX:x];
        [shown addObject:placed];
        x = NSMaxX(placed->_frame) + CR_MM_BAR_ITEM_GAP;
    }
    if (more) [shown addObject:[more _copyAtX:x]];
    _items = [shown copy];
    _size = NSMakeSize(width > 0.0 ? width : needed, CR_MM_BAR_HEIGHT);
    _rightToLeft = menu.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
    if (_rightToLeft) {
        for (_CRModernMenuBarItem *entry in _items) entry->_frame.origin.x = _size.width - NSMaxX(entry->_frame);
    }
    return self;
}

- (NSArray<_CRModernMenuRow *> *)overflowRows {
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray array];
    if (!_items.lastObject || _items.lastObject.item) return rows;
    for (NSUInteger i = _items.count - 1; i < _all.count; i++) {
        [rows addObject:[_CRModernMenuRow rowWithItem:_all[i]->_item inMenu:_menu]];
    }
    return rows;
}

- (NSInteger)itemAtPoint:(NSPoint)point {
    NSInteger index = 0;
    for (_CRModernMenuBarItem *entry in _items) {
        if (NSPointInRect(point, entry->_frame)) return index;
        index++;
    }
    return -1;
}

- (NSInteger)itemAfter:(NSInteger)index right:(BOOL)right {
    NSInteger count = (NSInteger)_items.count;
    if (index < 0 || index >= count) index = right ? -1 : count;
    for (NSInteger i = 0; i < count; i++) {
        index += right ? 1 : -1;
        if (index >= count) index = 0;
        if (index < 0) index = count - 1;
        if (_items[(NSUInteger)index]->_enabled) return index;
    }
    return -1;
}
@end

/* --- Animation --- */

/* x(s) = s^3 and y(s) = 3 s^2 - 2 s^3 for the control points (0, 0) and (0, 1), so s is the cube root of the time */
double _CRModernMenuCurve(double time) {
    if (!(time > 0.0)) return 0.0;
    if (time >= 1.0) return 1.0;
    double s = cbrt(time);
    return 3.0 * s * s - 2.0 * time;
}

CGFloat _CRModernMenuOpeningDistance(CGFloat height, BOOL submenu, double milliseconds) {
    double missing = submenu ? CR_MM_OPEN_MISSING_SUBMENU : CR_MM_OPEN_MISSING;
    return missing * height * (1.0 - _CRModernMenuCurve(milliseconds / CR_MM_OPEN_MS));
}

/* The lower edge of the content is that of the border at every moment */
CGFloat _CRModernMenuOpeningHeight(CGFloat height, BOOL submenu, double milliseconds) {
    return height - _CRModernMenuOpeningDistance(height, submenu, milliseconds);
}

CGFloat _CRModernMenuClosingOpacity(double milliseconds) {
    return fmin(fmax(1.0 - milliseconds / CR_MM_CLOSE_MS, 0.0), 1.0);
}
