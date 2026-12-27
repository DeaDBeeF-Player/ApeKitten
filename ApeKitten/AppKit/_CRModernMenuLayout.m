/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The layout of the menus which ApeKitten draws itself: see _CRModernMenuLayout.h */

#import "_CRModernMenuLayout.h"
#import "_CRModernMenuMetrics.h"
#import "_CRDrawing.h"
#import "_CREvents.h"
#import "_CRMenus.h"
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

CGFloat _CRModernMenuTextWidth(NSString *text, CGFloat fontSize) {
    const char *utf8 = text.UTF8String;
    if (!utf8 || !*utf8) return 0.0;
    return _crb_text_measure_run(_CRModernMenuFontFamily(), fontSize, CRFontTraitsRegular, utf8, strlen(utf8));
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

/* --- Rows --- */

@interface _CRModernMenuRow () {
@public
    _CRModernMenuRowKind _kind;
    NSString *_title, *_path, *_shortcut;
    BOOL _enabled, _hasSubmenu;
    NSControlStateValue _state;
    NSImage *_image;
    NSView *_view;
    CGFloat _viewHeight;
    NSRect _frame;
}
@end

@implementation _CRModernMenuRow
@synthesize kind = _kind, title = _title, path = _path, shortcut = _shortcut, enabled = _enabled, state = _state;
@synthesize hasSubmenu = _hasSubmenu, image = _image, view = _view, frame = _frame;

+ (instancetype)rowWithItem:(NSMenuItem *)item inMenu:(NSMenu *)menu {
    _CRModernMenuRow *row = [[self alloc] init];
    row->_kind = _CRModernMenuRowItem;
    row.item = item;
    row->_hasSubmenu = item.submenu != nil;
    row->_title = _cr_mm_one_line(row->_hasSubmenu ? _CRMenuSubmenuTitle(menu, item) : item.title);
    row->_enabled = item.isEnabled;
    row->_state = row->_hasSubmenu ? NSControlStateValueOff : item.state;
    row->_shortcut = row->_hasSubmenu ? nil : _CRMenuItemShortcutText(item);
    row->_image = item.image;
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

+ (NSArray<_CRModernMenuRow *> *)rowsOfMenu:(NSMenu *)menu
                                contextView:(NSView *)contextView
                                askDelegate:(BOOL)askDelegate {
    NSMutableArray<_CRModernMenuRow *> *rows = [NSMutableArray array];
    void (^add)(NSMenuItem *, BOOL) = ^(NSMenuItem *item, BOOL startsGroup) {
        if (startsGroup) [rows addObject:[self separatorRow]];
        _CRMenuItemValidate(item, contextView);
        [rows addObject:[self rowWithItem:item inMenu:menu]];
    };
    _CRMenuRefreshBegin(nil); /* (what the validation changes is shown here: the bars are not built again for it) */
    if (askDelegate) _CRMenuEnumerate(menu, add);
    else _CRMenuEnumerateUpdated(menu, add);
    _CRMenuRefreshEnd();
    return rows;
}

- (BOOL)selectable {
    return _enabled && (_kind == _CRModernMenuRowItem || _kind == _CRModernMenuRowText);
}
@end

/* --- A menu --- */

#define CR_MM_CONTENT_Y (CR_MM_MENU_BORDER + CR_MM_MENU_PADDING)

@implementation _CRModernMenuLayout {
    CGFloat _contentHeight; /* of all rows */
}

- (instancetype)initWithRows:(NSArray<_CRModernMenuRow *> *)rows options:(_CRModernMenuOptions)options {
    return [self initWithRows:rows options:options font:nil];
}

- (CGFloat)scaled:(CGFloat)points {
    return _factor == 1.0 ? points : round(points * _factor);
}

- (instancetype)initWithRows:(NSArray<_CRModernMenuRow *> *)rows options:(_CRModernMenuOptions)options font:(NSFont *)font {
    self = [super init];
    if (!self) return nil;
    _factor = font ? fmax(font.pointSize / [NSFont menuFontOfSize:0.0].pointSize, CR_MM_FACTOR_MIN) : 1.0;
    _rows = [rows copy];
    _style = options.style;

    BOOL checks = NO, icons = NO, shortcuts = NO;
    for (_CRModernMenuRow *row in _rows) {
        /* An NSMenuItem doesn't tell that it can be checked: the column is there when an item is checked now */
        if (row->_state != NSControlStateValueOff) checks = YES;
        if (row->_image) icons = YES;
        if (row->_shortcut) {
            shortcuts = YES;
            _shortcutWidth = fmax(_shortcutWidth, _cr_mm_small_width(row->_shortcut, _factor));
        }
    }
    CGFloat contentX = CR_MM_MENU_BORDER + CR_MM_HIGHLIGHT_MARGIN_X + [self scaled:CR_MM_ROW_PADDING_X];
    _checkX = contentX;
    _iconX = _checkX + (checks ? [self scaled:CR_MM_CHECK_COLUMN] : 0.0);
    _titleX = _iconX + (icons ? [self scaled:CR_MM_ICON_COLUMN] : 0.0);

    CGFloat width = options.minimumWidth > 0.0 ? options.minimumWidth : [self scaled:CR_MM_MENU_MIN_WIDTH];
    CGFloat y = CR_MM_CONTENT_Y;
    for (_CRModernMenuRow *row in _rows) {
        CGFloat height = 0.0;
        switch (row->_kind) {
            case _CRModernMenuRowSeparator: height = CR_MM_SEPARATOR_HEIGHT + 2 * CR_MM_SEPARATOR_MARGIN; break;
            case _CRModernMenuRowView: height = row->_viewHeight; break;
            default:
                height = shortcuts && !row->_hasSubmenu ? CR_MM_ROW_HEIGHT_SHORTCUTS : CR_MM_ROW_HEIGHT;
                height = fmax([self scaled:height], CR_MM_ROW_HEIGHT_MIN);
                width = fmax(width, _titleX + _cr_mm_title_width(row->_title, _factor) +
                                    (row->_path ? [self scaled:CR_MM_PATH_GAP] + _cr_mm_small_width(row->_path, _factor) : 0.0) +
                                    [self _trailingWidthOfRow:row] + contentX);
                break;
        }
        row->_frame = NSMakeRect(CR_MM_MENU_BORDER, y, 0.0, height);
        y += height;
    }
    if (options.maximumWidth > 0.0) width = fmin(width, options.maximumWidth);
    for (_CRModernMenuRow *row in _rows) row->_frame.size.width = fmax(width - 2 * CR_MM_MENU_BORDER, 0.0);
    _trailingX = width - contentX;
    _contentHeight = y - CR_MM_CONTENT_Y;

    CGFloat minimumHeight = [self scaled:CR_MM_MENU_MIN_HEIGHT];
    CGFloat height = fmax(_contentHeight + 2 * CR_MM_CONTENT_Y, minimumHeight);
    if (options.maximumHeight > 0.0) height = fmin(height, fmax(options.maximumHeight, minimumHeight));
    _size = NSMakeSize(width, height);
    return self;
}

/* What the row needs behind its title: all commands share the column of the shortcuts, also those without one */
- (CGFloat)_trailingWidthOfRow:(_CRModernMenuRow *)row {
    if (row->_hasSubmenu) return [self scaled:CR_MM_ARROW_GAP] + [self scaled:CR_MM_ARROW_SIZE];
    return _shortcutWidth > 0.0 ? [self scaled:CR_MM_SHORTCUT_GAP] + _shortcutWidth : 0.0;
}

- (_CRModernMenuRow *)_rowAt:(NSInteger)index {
    return index >= 0 && index < (NSInteger)_rows.count ? _rows[(NSUInteger)index] : nil;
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
    return NSMakeRect(CR_MM_MENU_BORDER, CR_MM_CONTENT_Y, fmax(_size.width - 2 * CR_MM_MENU_BORDER, 0.0),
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
        if ([self _rowAt:index].selectable) return index;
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
    return NSMakeRect(NSMaxX(rows) - CR_MM_SCROLL_BAR_MARGIN - CR_MM_SCROLL_BAR_WIDTH, y, CR_MM_SCROLL_BAR_WIDTH, height);
}
@end

/* --- The room for the shadow --- */

NSEdgeInsets _CRModernMenuInsets(_CRModernMenuStyle style, NSInteger level) {
    if (style == _CRModernMenuStylePlain) return NSEdgeInsetsMake(0.0, 0.0, 0.0, 0.0);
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
        entry->_titleWidth = _cr_mm_title_width(entry->_title, 1.0); /* (a bar doesn't follow the font of its menu) */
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
