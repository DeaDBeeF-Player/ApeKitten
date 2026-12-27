/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRModernMenuResult.h"
#import "_CRMenus.h"
#import "_CRModernMenuContrast.h"
#import "_CRModernMenuMetrics.h"

/* --- Where the menus are --- */

static CGFloat _cr_mr_slide(CGFloat start, CGFloat length, CGFloat from, CGFloat to) {
    return MAX(MIN(start, to - length), from);
}

static NSRect _cr_mr_row(NSRect menu, NSRect row) {
    return NSOffsetRect(row, menu.origin.x, menu.origin.y);
}

static BOOL _cr_mr_covers_rows(NSRect frame, const NSRect *frames, const NSRect *rows, NSUInteger count) {
    for (NSUInteger i = 0; i < count; i++) {
        /* (the menus lie over each other a little: that leaves the row to be seen) */
        NSRect row = NSInsetRect(_cr_mr_row(frames[i], rows[i]), CR_MM_SUBMENU_OVERLAP + 1.0, 1.0);
        if (!NSIsEmptyRect(NSIntersectionRect(frame, row))) return YES;
    }
    return NO;
}

/* The menus stay on one side of the search menu: between from and to */
static BOOL _cr_mr_place_submenu(NSSize size, NSRect area, CGFloat from, CGFloat to, const NSRect *rows, NSRect *frames,
                                 NSUInteger index) {
    if (size.width > to - from) return NO;
    NSRect menu = frames[index - 1], row = _cr_mr_row(menu, rows[index - 1]);
    CGFloat top = NSMinY(area), bottom = NSMaxY(area);
    /* as always its first row is in line with the row; or its edge, so that it doesn't touch what is above that */
    CGFloat inLine = _cr_mr_slide(NSMinY(row) - _CRModernMenuBorderNow() - CR_MM_MENU_PADDING, size.height, top, bottom);
    CGFloat below = _cr_mr_slide(NSMinY(row), size.height, top, bottom);
    CGFloat over = _cr_mr_slide(NSMinX(menu) + CR_MM_RESULT_INDENT, size.width, from, to);
    CGFloat right = NSMaxX(menu) - CR_MM_SUBMENU_OVERLAP, left = NSMinX(menu) + CR_MM_SUBMENU_OVERLAP - size.width;
    const NSPoint places[] = {
        { right, inLine },
        { right, below },
        { left, inLine },
        { left, below },
        { over, NSMaxY(row) },
        { over, NSMinY(row) - size.height },
    };
    const size_t count = sizeof(places) / sizeof(places[0]);
    for (size_t i = 0; i < 2 * count; i++) {
        NSRect frame = NSMakeRect(places[i % count].x, places[i % count].y, size.width, size.height);
        if (NSMinX(frame) < from || NSMaxX(frame) > to || NSMinY(frame) < top || NSMaxY(frame) > bottom) continue;
        /* the rows of all menus before; if that can't be, at least the one of the menu it belongs to */
        NSUInteger first = i < count ? 0 : index - 1;
        if (_cr_mr_covers_rows(frame, frames + first, rows + first, index - first)) continue;
        frames[index] = frame;
        return YES;
    }
    frames[index] = NSMakeRect(over, _cr_mr_slide(NSMaxY(row), size.height, top, bottom), size.width, size.height);
    return YES;
}

BOOL _CRModernMenuPlaceResult(_CRModernMenuResultRoom room, const NSSize *sizes, const NSRect *rows, NSUInteger count,
                              NSRect *frames) {
    if (count == 0) return NO;
    CGFloat left = NSMinX(room.area), right = NSMaxX(room.area);
    CGFloat endLeft = MIN(NSMinX(room.search), right), startRight = MAX(NSMaxX(room.search), left);
    NSSize first = sizes[0];
    CGFloat y = room.upwards ? NSMaxY(room.area) - first.height : NSMinY(room.area);
    /* to the right only if there is no room to the left, or the title is there */
    CGFloat widest = 0.0;
    for (NSUInteger i = 0; i < count; i++) widest = MAX(widest, sizes[i].width);
    BOOL fitsLeft = widest <= endLeft - left, fitsRight = widest <= right - startRight;
    BOOL onRight = fitsRight && (!fitsLeft || NSMinX(room.title) >= startRight);
    if (!fitsLeft && !onRight) return NO;
    CGFloat from = onRight ? startRight : left, to = onRight ? right : endLeft;
    frames[0] = NSMakeRect(_cr_mr_slide(NSMinX(room.title), first.width, from, to), y, first.width, first.height);
    for (NSUInteger i = 1; i < count; i++) {
        if (!_cr_mr_place_submenu(sizes[i], room.area, from, to, rows, frames, i)) return NO;
    }
    return YES;
}

/* --- The arrow --- */

/* Points of a circle from one angle to a larger one, in degrees (90: down), with both ends */
static void _cr_mr_add_arc(NSMutableArray<NSValue *> *corners, NSPoint center, CGFloat radius, double from, double to) {
    const double step = 7.5;
    double angle = from;
    while (YES) {
        double radians = angle * M_PI / 180.0;
        [corners addObject:[NSValue valueWithPoint:NSMakePoint(center.x + radius * cos(radians), center.y + radius * sin(radians))]];
        if (angle >= to) return;
        angle = MIN((floor(angle / step + 0.001) + 1.0) * step, to); /* (whole steps, so that the outermost points are there) */
    }
}

/* One of the arrowheads (0, 1), with lines which are twice the radius thick; begins with its tip */
static NSArray<NSValue *> *_cr_mr_arrowhead(int which, CGFloat radius) {
    const CGFloat middle = CR_MM_MARKER_HEIGHT / 2;
    const NSPoint point = NSMakePoint(CR_MM_MARKER_LINE / 2 + which * CR_MM_MARKER_STEP, middle);
    const NSPoint end = NSMakePoint(point.x + CR_MM_MARKER_ARM_X, point.y - CR_MM_MARKER_ARM_Y);
    const double length = hypot(CR_MM_MARKER_ARM_X, CR_MM_MARKER_ARM_Y);
    const double angle = -atan2(CR_MM_MARKER_ARM_Y, CR_MM_MARKER_ARM_X) * 180.0 / M_PI; /* of the upper line */
    NSMutableArray<NSValue *> *corners = [NSMutableArray array];
    [corners addObject:[NSValue valueWithPoint:NSMakePoint(point.x - radius, middle)]];
    _cr_mr_add_arc(corners, point, radius, -172.5, angle - 90.0);
    _cr_mr_add_arc(corners, end, radius, angle - 90.0, angle + 90.0);
    NSUInteger upper = corners.count;
    [corners addObject:[NSValue valueWithPoint:NSMakePoint(point.x + radius * length / CR_MM_MARKER_ARM_Y, middle)]];
    for (NSUInteger i = upper - 1; i > 0; i--) {
        NSPoint above = corners[i].pointValue;
        [corners addObject:[NSValue valueWithPoint:NSMakePoint(above.x, 2 * middle - above.y)]];
    }
    return corners;
}

NSArray<NSValue *> *_CRModernMenuMarkerOutline(void) {
    NSArray<NSValue *> *first = _cr_mr_arrowhead(0, CR_MM_MARKER_LINE / 2);
    NSArray<NSValue *> *second = _cr_mr_arrowhead(1, CR_MM_MARKER_LINE / 2);
    NSMutableArray<NSValue *> *corners = [NSMutableArray arrayWithArray:first];
    [corners addObject:first[0]];
    [corners addObjectsFromArray:second];
    [corners addObject:second[0]];
    return corners;
}

static NSColor *_cr_mr_color(uint32_t argb) {
    return [NSColor colorWithRed:((argb >> 16) & 255) / 255.0
                           green:((argb >> 8) & 255) / 255.0
                            blue:(argb & 255) / 255.0
                           alpha:(argb >> 24) / 255.0];
}

static void _cr_mr_fill_arrowhead(int which, CGFloat radius, NSColor *color) {
    NSArray<NSValue *> *corners = _cr_mr_arrowhead(which, radius);
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:corners.lastObject.pointValue];
    for (NSValue *corner in corners) [path lineToPoint:corner.pointValue];
    [color setFill];
    [path fill];
}

/* A colour with some white in it */
static NSColor *_cr_mr_lighter(NSColor *color) {
    CGFloat c[3] = { 0.0, 0.0, 0.0 }, alpha = 1.0;
    [color getRed:&c[0] green:&c[1] blue:&c[2] alpha:&alpha];
    for (int i = 0; i < 3; i++) c[i] += (1.0 - c[i]) * CR_MM_MARKER_SECOND;
    return [NSColor colorWithRed:c[0] green:c[1] blue:c[2] alpha:alpha];
}

void _CRModernMenuDrawMarker(void) {
    const _CRModernMenuColors *colors = _CRModernMenuColorsFor(NO); /* (the same in the dark) */
    NSColor *color = colors->marker ? _cr_mr_color(colors->marker) : [NSColor controlAccentColor];
    for (int which = 0; which < 2; which++) {
        CGFloat radius = CR_MM_MARKER_LINE / 2;
        CGFloat border = colors->markerOutline ? CR_MM_MARKER_BORDER_CONTRAST : CR_MM_MARKER_BORDER;
        if (colors->markerOutline) {
            _cr_mr_fill_arrowhead(which, radius, _cr_mr_color(colors->markerOutline));
            radius -= border;
        }
        _cr_mr_fill_arrowhead(which, radius, _cr_mr_color(colors->markerBorder));
        _cr_mr_fill_arrowhead(which, radius - border, which == 0 || colors->marker ? color : _cr_mr_lighter(color));
    }
}

/* The same pointing to the right */
static NSArray<NSValue *> *_cr_mr_turned_outline(void) {
    NSMutableArray<NSValue *> *corners = [NSMutableArray array];
    for (NSValue *corner in _CRModernMenuMarkerOutline()) {
        NSPoint point = corner.pointValue;
        [corners addObject:[NSValue valueWithPoint:NSMakePoint(CR_MM_MARKER_WIDTH - point.x, point.y)]];
    }
    return corners;
}

@interface _CRModernMenuMarkerView : NSView
@property (nonatomic) BOOL pointsRight;
@end
@implementation _CRModernMenuMarkerView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef c = [NSGraphicsContext currentContext].CGContext;
    CGContextSaveGState(c);
    if (_pointsRight) {
        CGContextTranslateCTM(c, CR_MM_MARKER_WIDTH, 0.0);
        CGContextScaleCTM(c, -1.0, 1.0);
    }
    _CRModernMenuDrawMarker();
    CGContextRestoreGState(c);
}
@end

/* --- One of the menus --- */

@interface _CRModernMenuResultLevel : NSObject {
@public
    NSMenuItem *_owner; /* its submenu is the menu */
    NSMenu *_menu;
    _CRModernMenuLayout *_layout; /* with all the height it needs */
    _CRModernMenuView *_view;
    NSInteger _row;    /* which leads on, or is the result */
    NSInteger _hovered; /* with the pointer */
    CGFloat _offset;
}
@end
@implementation _CRModernMenuResultLevel
- (BOOL)_findItem:(NSMenuItem *)item {
    _row = -1;
    NSInteger index = 0;
    for (_CRModernMenuRow *row in _layout.rows) {
        if (item && row.item == item) _row = index;
        index++;
    }
    return _row >= 0;
}
@end

/* --- What is shown --- */

@implementation _CRModernMenuResult {
    __weak _CRPopupSession *_session;
    __weak _CRModernMenuBarView *_bar;
    BOOL _transparent, _dark;
    _CRModernMenuLayout * (^_makeLayout)(NSMenu *menu, NSArray<_CRModernMenuRow *> *rows);
    _CRMenuSearchResult *_result;
    NSMutableArray<_CRModernMenuResultLevel *> *_levels;
    _CRModernMenuMarkerView *_marker;
    NSUInteger _change; /* counts, to see whether a delegate has caused another one */
    BOOL _opening;       /* the delegates are asked for the rows */
    NSInteger _pressedLevel, _pressedRow;
    BOOL _itemViewHasPress;
    NSInteger _itemViewButton;
}
@synthesize result = _result, itemViewHasPress = _itemViewHasPress;

- (instancetype)initWithSession:(_CRPopupSession *)session
                            bar:(_CRModernMenuBarView *)bar
                    transparent:(BOOL)transparent
                         layout:(_CRModernMenuLayout * (^)(NSMenu *, NSArray<_CRModernMenuRow *> *))layout {
    self = [super init];
    if (!self) return nil;
    _session = session;
    _bar = bar;
    _transparent = transparent;
    _makeLayout = [layout copy];
    _levels = [NSMutableArray array];
    _pressedLevel = _pressedRow = -1;
    return self;
}

- (NSArray<_CRModernMenuView *> *)menuViews {
    NSMutableArray<_CRModernMenuView *> *views = [NSMutableArray array];
    for (_CRModernMenuResultLevel *level in _levels) {
        if (level->_view) [views addObject:level->_view];
    }
    return views;
}

- (NSView *)markerView { return _marker.superview ? _marker : nil; }

- (NSInteger)barItem {
    NSMenuItem *owner = _levels.count > 0 ? _levels[0]->_owner : nil;
    if (!owner) return -1;
    NSInteger index = 0, others = -1;
    for (_CRModernMenuBarItem *item in _bar.barLayout.items) {
        if (item.item == owner) return index;
        if (!item.item) others = index; /* it is among those which don't fit */
        index++;
    }
    return others;
}

- (BOOL)dark { return _dark; }
- (void)setDark:(BOOL)dark {
    _dark = dark;
    for (_CRModernMenuResultLevel *level in _levels) {
        level->_view.dark = dark;
        [level->_view setNeedsDisplay:YES]; /* (the colours of the theme may have changed) */
    }
    [_marker setNeedsDisplay:YES];
}

/* --- Showing --- */

/* Those from this one on, the last one first */
- (void)_closeFrom:(NSUInteger)first {
    while (_levels.count > first) {
        _CRModernMenuResultLevel *level = _levels.lastObject;
        [_levels removeLastObject];
        [level->_view giveViewsBack];
        _CRMenuDidClose(level->_menu);
    }
}

- (void)close {
    if (!_result && _levels.count == 0) return;
    _change++;
    _result = nil;
    _pressedLevel = _pressedRow = -1;
    _itemViewHasPress = NO;
    _marker = nil;
    [_session closePieces];
    [self _closeFrom:0];
}

/* The row in each menu: the one of the next menu, in the last one the result */
- (BOOL)_findRows {
    for (NSUInteger i = 0; i < _levels.count; i++) {
        NSMenuItem *item = i + 1 < _levels.count ? _levels[i + 1]->_owner : _result.item;
        if (![_levels[i] _findItem:item]) return NO;
    }
    return _levels.count > 0;
}

- (BOOL)showResult:(_CRMenuSearchResult *)result {
    NSUInteger count = _CRMenuSearchOwnerCount(result);
    if (count == 0 || !_CRMenuSearchOwner(result, 0) || !_session.canShowPieces) {
        [self close];
        return NO;
    }
    NSUInteger change = ++_change, same = 0;
    _result = result;
    while (same < _levels.count && same < count) {
        NSMenuItem *owner = _CRMenuSearchOwner(result, same);
        if (!owner || _levels[same]->_owner != owner || _levels[same]->_menu != owner.submenu) break;
        same++;
    }
    for (_CRModernMenuResultLevel *level in _levels) level->_hovered = -1;
    _pressedLevel = _pressedRow = -1;
    _opening = YES;
    [self _closeFrom:same];
    if (change == _change) [self _openMenusFrom:same count:count];
    _opening = NO;
    if (change != _change) return NO; /* the program has closed the menus */
    if (_levels.count != count || !_CRMenuSearchIsReachable(result) || ![self _findRows]) {
        [self close];
        return NO;
    }
    if (!NSIsEmptyRect(_session.piecesArea)) return [self _place];
    _CRModernMenuBarView *bar = _bar;
    if (![_session openPiecesBesideRect:bar.bounds ofView:bar transparent:_transparent]) {
        if (change == _change) [self close];
        return NO;
    }
    return change == _change;
}

- (void)_openMenusFrom:(NSUInteger)first count:(NSUInteger)count {
    NSUInteger change = _change;
    for (NSUInteger i = first; i < count && change == _change; i++) {
        _CRModernMenuResultLevel *level = [[_CRModernMenuResultLevel alloc] init];
        level->_owner = _CRMenuSearchOwner(_result, i); /* (now: the delegate of the menu before may have replaced it) */
        level->_menu = level->_owner.submenu;
        level->_hovered = -1;
        if (!level->_menu) return; /* (then the result isn't there) */
        level->_layout = _makeLayout(level->_menu, [_CRModernMenuRow rowsOfMenu:level->_menu contextView:nil askDelegate:YES]);
        if (change != _change) return;
        [_levels addObject:level];
        _CRMenuWillOpen(level->_menu);
    }
}

- (void)placed {
    if (_result) [self _place];
}

- (void)update {
    if (!_result || _opening) return;
    NSUInteger index = 0;
    BOOL there = _CRMenuSearchIsReachable(_result);
    for (_CRModernMenuResultLevel *level in _levels) {
        NSMenuItem *owner = there ? _CRMenuSearchOwner(_result, index++) : nil;
        if (!owner || owner.submenu != level->_menu) {
            [self close];
            return;
        }
        level->_owner = owner;
        level->_layout = _makeLayout(level->_menu, [_CRModernMenuRow rowsOfMenu:level->_menu contextView:nil askDelegate:NO]);
        level->_hovered = -1;
    }
    _pressedLevel = _pressedRow = -1;
    if (![self _findRows]) [self close];
    else if (!NSIsEmptyRect(_session.piecesArea)) [self _place];
}

/* The layout for the room there is */
static _CRModernMenuLayout *_cr_mr_fit(_CRModernMenuLayout *layout, _CRModernMenuLayout *shown, NSSize room) {
    CGFloat width = MIN(layout.size.width, MAX(room.width, CR_MM_MENU_MIN_WIDTH));
    if (layout.size.height <= room.height && layout.size.width <= width) return layout;
    if (shown.size.height <= room.height && shown.size.width == width && shown.rows.firstObject == layout.rows.firstObject) {
        return shown; /* it is that one */
    }
    _CRModernMenuOptions options = { layout.style, width, width, room.height };
    _CRModernMenuLayout *fitting = [[_CRModernMenuLayout alloc] initWithRows:layout.baseRows options:options];
    fitting.rightToLeft = layout.rightToLeft;
    return fitting;
}

static NSRect _cr_mr_mirrored(NSRect rect, NSRect area) {
    rect.origin.x = NSMinX(area) + NSMaxX(area) - NSMaxX(rect);
    return rect;
}

- (BOOL)_place {
    NSRect area = _session.piecesArea, results = _session.lastPopupRect;
    /* (a title as long as the screen is wide is cut) */
    CGFloat side = MAX(NSMinX(results) - NSMinX(area), NSMaxX(area) - NSMaxX(results));
    NSUInteger count = _levels.count;
    _CRModernMenuBarView *bar = _bar;
    NSInteger item = self.barItem;
    if (item < 0) {
        [self close];
        return NO;
    }
    NSSize *sizes = calloc(count, sizeof(NSSize));
    NSRect *rows = calloc(count, sizeof(NSRect)), *frames = calloc(count, sizeof(NSRect));
    BOOL placed = NO;
    if (sizes && rows && frames) {
        for (NSUInteger i = 0; i < count; i++) {
            _CRModernMenuResultLevel *level = _levels[i];
            _CRModernMenuLayout *layout = _cr_mr_fit(level->_layout, level->_view.menuLayout, NSMakeSize(side, area.size.height));
            if (!level->_view) {
                level->_view = [[_CRModernMenuView alloc] initWithMenuLayout:layout level:(NSInteger)i];
                level->_view.dark = _dark;
            } else {
                level->_view.menuLayout = layout;
            }
            level->_offset = [layout scrollOffset:[layout clampedScrollOffset:level->_offset] toShowRow:level->_row];
            sizes[i] = layout.size;
            rows[i] = NSOffsetRect(layout.rows[(NSUInteger)level->_row].frame, 0.0, -level->_offset);
        }
        _CRModernMenuResultRoom room = {
            area, results,
            [_session convertRectToPieces:bar.barLayout.items[(NSUInteger)item].frame fromView:bar],
            _session.popups.firstObject.placement.above,
        };
        BOOL mirrored = bar.barLayout.rightToLeft; /* (the rows are as wide as their menus) */
        if (mirrored) {
            room.search = _cr_mr_mirrored(room.search, area);
            room.title = _cr_mr_mirrored(room.title, area);
        }
        placed = _CRModernMenuPlaceResult(room, sizes, rows, count, frames);
        for (NSUInteger i = 0; placed && i < count; i++) {
            if (mirrored) frames[i] = _cr_mr_mirrored(frames[i], area);
            NSEdgeInsets insets = _levels[i]->_view.insets;
            [_levels[i]->_view setFrame:NSMakeRect(frames[i].origin.x - insets.left, frames[i].origin.y - insets.top,
                                                   sizes[i].width + insets.left + insets.right,
                                                   sizes[i].height + insets.top + insets.bottom)];
        }
    }
    if (placed) [self _showPieces:frames];
    free(sizes);
    free(rows);
    free(frames);
    if (!placed) [self close];
    return placed;
}

/* frames: of the menus without shadows; NULL: where they are, only the arrow moves */
- (void)_showPieces:(const NSRect *)frames {
    NSRect area = _session.piecesArea;
    NSMutableArray<_CRPopupPiece *> *pieces = [NSMutableArray array];
    if (!frames) {
        for (_CRPopupPiece *piece in _session.pieces) {
            if (piece.view != _marker) [pieces addObject:piece];
        }
    }
    for (NSUInteger i = 0; i < _levels.count; i++) {
        _CRModernMenuResultLevel *level = _levels[i];
        if (frames) {
            [pieces addObject:[[_CRPopupPiece alloc] initWithView:level->_view frame:level->_view.frame
                                                          insets:level->_view.insets]];
        }
        [self _showStateOf:level];
    }

    _CRModernMenuResultLevel *last = _levels.lastObject;
    _CRPopupPiece *menu = pieces.lastObject;
    NSRect inside = last->_view.menuRect;
    NSRect shown = NSOffsetRect(last->_view.menuLayout.visibleRowsRect, inside.origin.x, inside.origin.y);
    CGFloat middle = NSMidY([last->_view rectOfRow:last->_row]);
    if (middle >= NSMinY(shown) && middle <= NSMaxY(shown)) {
        if (!_marker) {
            _marker = [[_CRModernMenuMarkerView alloc]
                initWithFrame:NSMakeRect(0.0, 0.0, CR_MM_MARKER_WIDTH, CR_MM_MARKER_HEIGHT)];
        }
        /* at the edge of the screen it lies over the menu, and is still all there */
        CGFloat x = MIN(NSMinX(menu.frame) + NSMaxX(inside) - CR_MM_MARKER_OVERLAP, NSMaxX(area) - CR_MM_MARKER_WIDTH);
        _marker.pointsRight = _bar.barLayout.rightToLeft;
        if (_marker.pointsRight) {
            x = MAX(NSMinX(menu.frame) + NSMinX(inside) + CR_MM_MARKER_OVERLAP - CR_MM_MARKER_WIDTH, NSMinX(area));
        }
        NSRect frame = NSMakeRect(x,
                                  floor(NSMinY(menu.frame) + middle - CR_MM_MARKER_HEIGHT / 2), CR_MM_MARKER_WIDTH,
                                  CR_MM_MARKER_HEIGHT);
        _CRPopupPiece *marker = [[_CRPopupPiece alloc] initWithView:_marker frame:frame insets:NSEdgeInsetsMake(0, 0, 0, 0)];
        marker.hasMouse = NO;
        marker.outline = _marker.pointsRight ? _cr_mr_turned_outline() : _CRModernMenuMarkerOutline();
        [pieces addObject:marker];
    }
    _session.pieces = pieces;
}

/* The rows which lead on and the result are lit, but as an inactive selection: the keyboard is in the menu with the search
   field. Only the row under the pointer looks as in any menu, since a click performs it; the result is not lit while that
   is another row of its menu. (The view gives a disabled row no highlight.) */
- (void)_showStateOf:(_CRModernMenuResultLevel *)level {
    BOOL isLast = level == _levels.lastObject;
    level->_view.openRow = isLast ? -1 : level->_row;
    level->_view.highlightedRow = level->_hovered >= 0 || !isLast ? level->_hovered : level->_row;
    level->_view.inactiveRow = level->_hovered == level->_row ? -1 : level->_row;
    level->_view.pressed = _pressedRow >= 0 && _pressedRow == level->_hovered && _levels[(NSUInteger)_pressedLevel] == level;
    level->_view.scrollOffset = level->_offset;
}

/* --- The mouse --- */

- (void)_hover:(NSInteger)row inLevel:(NSInteger)index {
    for (NSUInteger i = 0; i < _levels.count; i++) {
        _CRModernMenuResultLevel *level = _levels[i];
        level->_hovered = (NSInteger)i == index ? row : -1;
        [self _showStateOf:level];
    }
}

- (void)mouseLeft {
    _pressedLevel = _pressedRow = -1;
    [self _hover:-1 inLevel:-1];
}

- (BOOL)itemViewKeepsEvent:(NSEvent *)event {
    if (!_itemViewHasPress) return NO;
    BOOL release = event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeRightMouseUp ||
                   event.type == NSEventTypeOtherMouseUp;
    if (release && event.buttonNumber == _itemViewButton) _itemViewHasPress = NO;
    return YES;
}

- (BOOL)isItemHighlighted:(NSMenuItem *)item {
    for (_CRModernMenuResultLevel *level in _levels) {
        NSArray<_CRModernMenuRow *> *rows = level->_view.menuLayout.rows;
        NSInteger current = level->_view.highlightedRow, open = level->_view.openRow;
        if (current >= 0 && rows[(NSUInteger)current].selectable && rows[(NSUInteger)current].item == item) return YES;
        if (open >= 0 && rows[(NSUInteger)open].item == item) return YES;
    }
    return NO;
}

- (BOOL)showsMenu:(NSMenu *)menu {
    for (_CRModernMenuResultLevel *level in _levels) {
        if (level->_menu == menu) return YES;
    }
    return NO;
}

- (NSMenuItem *)mouseEvent:(NSEvent *)event
                   inPiece:(_CRPopupPiece *)piece
                   atPoint:(NSPoint)point
                  performs:(BOOL)performs
                inItemView:(BOOL *)inItemView {
    *inItemView = NO;
    NSInteger index = -1;
    for (NSUInteger i = 0; i < _levels.count; i++) {
        if (_levels[i]->_view == piece.view) index = (NSInteger)i;
    }
    if (index < 0) return nil;
    _CRModernMenuResultLevel *level = _levels[(NSUInteger)index];
    if (event.type == NSEventTypeScrollWheel) {
        CGFloat offset = [level->_view.menuLayout scrollOffset:level->_offset byNotches:-event.scrollingDeltaY];
        if (offset != level->_offset) {
            level->_offset = offset;
            level->_view.scrollOffset = offset;
            [self _showPieces:NULL];
        }
    }
    NSInteger under = [level->_view rowAtPoint:point];
    _CRModernMenuRow *row = under >= 0 ? level->_view.menuLayout.rows[(NSUInteger)under] : nil;
    NSInteger selectable = row.selectable ? under : -1;
    /* (a row with a submenu: what is shown stays that of the result) */
    NSMenuItem *clicked = performs && selectable >= 0 && !row.hasItemView && !row.hasSubmenu ? row.item : nil;
    *inItemView = row.hasItemView;
    switch (event.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            _pressedLevel = _pressedRow = -1;
            if (row.hasItemView) {
                _itemViewHasPress = YES;
                _itemViewButton = event.buttonNumber;
            } else if (selectable >= 0 && event.type != NSEventTypeOtherMouseDown) {
                _pressedLevel = index;
                _pressedRow = selectable;
            }
            break;
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseUp:
            _pressedLevel = _pressedRow = -1;
            break;
        default:
            break;
    }
    [self _hover:selectable inLevel:index];
    return clicked;
}

@end
