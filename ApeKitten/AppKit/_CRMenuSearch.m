/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The search for commands in the menus (_CRMenuSearch.h). Titles and paths are folded once, when the index is made:
 * without case and accents, each unit with the place in the title it comes from. A query only compares numbers.
 */

#import "_CRMenuSearch.h"
#import "_CREvents.h"
#import "_CRMenus.h"
#import "../Foundation/_CRLocalization.h"
#import "../Foundation/_CRUtf.h"
#import "../Foundation/_CRUtfData.h"
#import <string.h>

/* --- Folded text --- */

/* A code point of the folded text. A character may give several ("ß" is "ss", a Hangul syllable its letters). */
typedef struct {
    uint32_t code;
    BOOL first;     /* of its character: a match begins only here */
    BOOL wordStart; /* the character begins a word */
    NSRange range;  /* of the character, with the accents after it */
} _CRFoldedUnit;

@interface _CRFoldedText : NSObject {
@public
    NSMutableData *_data;
    const _CRFoldedUnit *_units; /* in _data */
    NSUInteger _count;
}
@end

@implementation _CRFoldedText
@end

/* Whether the character is of a script which has no spaces between the words (Chinese, Japanese, Thai, Lao, Burmese,
   Khmer). Where a word begins there takes a dictionary; here each character may begin one. */
static BOOL _cr_written_without_spaces(uint32_t c) {
    return (c >= 0x0e00 && c <= 0x0eff) || (c >= 0x1000 && c <= 0x109f) || (c >= 0x1780 && c <= 0x17ff) ||
           (c >= 0x2e80 && c <= 0x2fdf) || (c >= 0x3005 && c <= 0x3007) || (c >= 0x3040 && c <= 0x312f) ||
           (c >= 0x31f0 && c <= 0x31ff) || (c >= 0x3400 && c <= 0x4dbf) || (c >= 0x4e00 && c <= 0x9fff) ||
           (c >= 0xf900 && c <= 0xfaff) || (c >= 0xff66 && c <= 0xff9f) || (c >= 0x20000 && c <= 0x3ffff);
}

/* The text without case and accents; white space is one space, and none at the ends */
static _CRFoldedText *_cr_fold(NSString *text) {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSCharacterSet *alphanumerics = [NSCharacterSet alphanumericCharacterSet];
    NSMutableData *data = [NSMutableData data];
    NSUInteger count = 0, place = 0;
    BOOL inWord = NO;
    const char *s = text.UTF8String ?: "";
    size_t length = strlen(s);
    for (size_t i = 0; i < length;) {
        uint32_t c;
        i += cr_utf8_decode(s + i, length - i, &c);
        NSRange range = NSMakeRange(place, c > 0xffff ? 2 : 1);
        place = NSMaxRange(range);
        _CRFoldedUnit *units = data.mutableBytes;
        if ([spaces longCharacterIsMember:c]) {
            inWord = NO;
            if (count == 0) continue;
            if (units[count - 1].code == ' ') {
                units[count - 1].range.length = place - units[count - 1].range.location;
                continue;
            }
            _CRFoldedUnit space = { ' ', YES, NO, range };
            [data appendBytes:&space length:sizeof(space)];
            count++;
            continue;
        }
        BOOL first = YES, withoutSpaces = _cr_written_without_spaces(c);
        if (withoutSpaces) inWord = NO;
        uint32_t folded[3];
        size_t foldedCount = cr_unicode_fold(c, folded);
        for (size_t f = 0; f < foldedCount; f++) {
            uint32_t parts[8];
            size_t partCount = cr_unicode_decompose(folded[f], parts);
            for (size_t p = 0; p < partCount; p++) {
                if (cr_unicode_class(parts[p]) & CR_UTF_CLASS_MARK) continue;
                _CRFoldedUnit unit = { parts[p], first, first && !inWord, range };
                [data appendBytes:&unit length:sizeof(unit)];
                count++;
                first = NO;
            }
        }
        if (!first) {
            inWord = !withoutSpaces && [alphanumerics longCharacterIsMember:c];
        } else if (count > 0) {
            /* an accent by itself belongs to the character before it */
            NSUInteger start = units[count - 1].range.location;
            for (NSUInteger u = count; u > 0 && units[u - 1].range.location == start; u--) {
                units[u - 1].range.length = place - start;
            }
        }
    }
    _CRFoldedText *result = [[_CRFoldedText alloc] init];
    result->_data = data;
    result->_units = data.bytes;
    if (count > 0 && result->_units[count - 1].code == ' ') count--;
    result->_count = count;
    return result;
}

static BOOL _cr_folded_match_at(_CRFoldedText *text, NSUInteger at, const _CRFoldedUnit *word, NSUInteger length) {
    if (!text->_units[at].first || length > text->_count - at) return NO;
    for (NSUInteger i = 0; i < length; i++) {
        if (text->_units[at + i].code != word[i].code) return NO;
    }
    return YES;
}

/* Where a word of the text begins with these units, or NSNotFound */
static NSUInteger _cr_folded_find(_CRFoldedText *text, const _CRFoldedUnit *word, NSUInteger length) {
    for (NSUInteger at = 0; at + length <= text->_count; at++) {
        if (text->_units[at].wordStart && _cr_folded_match_at(text, at, word, length)) return at;
    }
    return (NSUInteger)NSNotFound;
}

static NSRange _cr_range_over(NSRange a, NSRange b) {
    NSUInteger start = MIN(a.location, b.location);
    return NSMakeRange(start, MAX(NSMaxRange(a), NSMaxRange(b)) - start);
}

static NSRange _cr_folded_range(_CRFoldedText *text, NSUInteger at, NSUInteger length) {
    return _cr_range_over(text->_units[at].range, text->_units[at + length - 1].range);
}

/* --- The rows of the menus --- */

/* An item and where it was in its menu. A delegate may fill the menu anew each time it opens: then the item which is there
   now in place of the old one is meant. */
@interface _CRMenuSearchPlace : NSObject {
@public
    NSMenuItem *_item;
    NSArray<NSString *> *_kinds; /* of all the items of the menu when the index was made (_cr_kind) */
    NSUInteger _index;           /* in _kinds, or NSNotFound */
}
@end

/* What two items have in common of which one stands for the other */
static NSString *_cr_kind(NSMenu *menu, NSMenuItem *item) {
    return [NSString stringWithFormat:@"%d %@ %@", item.submenu != nil, item.action ? NSStringFromSelector(item.action) : @"-",
                                      item.submenu ? _CRMenuSubmenuTitle(menu, item) : item.title];
}

@implementation _CRMenuSearchPlace

/* The item in the menu, nil when it is gone. When several are of its kind it is the same one of them in their order, but
   only if there are still as many: it is better to find nothing than another command. */
- (NSMenuItem *)_itemInMenu:(NSMenu *)menu {
    if ([menu indexOfItem:_item] >= 0) return _item;
    if (_index >= _kinds.count) return nil;
    NSString *kind = _kinds[_index];
    NSUInteger before = 0, count = 0, i = 0;
    for (NSString *other in _kinds) {
        if ([other isEqualToString:kind]) {
            count++;
            if (i < _index) before++;
        }
        i++;
    }
    NSMenuItem *found = nil;
    NSUInteger now = 0;
    for (NSMenuItem *item in menu.itemArray) {
        if (![_cr_kind(menu, item) isEqualToString:kind]) continue;
        if (now == before) found = item;
        now++;
    }
    if (now != count) return nil;
    _item = found;
    return found;
}

@end

@interface _CRMenuSearchRow : NSObject {
@public
    _CRMenuSearchPlace *_place;
    NSString *_title;
    NSArray<NSString *> *_path; /* without the menu of the bar */
    BOOL _enabled;
    BOOL _opensSubmenu;
    _CRFoldedText *_foldedTitle;
    NSArray<_CRFoldedText *> *_foldedPath;
    /* how to get to the item, to see later whether it is still there */
    NSMenu *_root;
    BOOL _rootIsMainMenu;
    NSArray<_CRMenuSearchPlace *> *_owners; /* the items whose submenus lead to it, the one in the root first */
}
@end

@implementation _CRMenuSearchRow

/* The menu after this many of the owners, nil if the user can't get there any more */
- (NSMenu *)_menuAfterOwners:(NSUInteger)count {
    if (_rootIsMainMenu && NSApp.mainMenu != _root) return nil;
    NSMenu *menu = _root;
    for (NSUInteger i = 0; i < count && menu; i++) {
        NSMenuItem *owner = [_owners[i] _itemInMenu:menu];
        menu = owner && !owner.isHidden && owner.isEnabled ? owner.submenu : nil;
    }
    return menu;
}

/* The item, if the user could still get to it in its menu, and it is of the kind it was: a command or a submenu */
- (NSMenuItem *)_reachableItem {
    NSMenu *menu = [self _menuAfterOwners:_owners.count];
    NSMenuItem *item = menu ? [_place _itemInMenu:menu] : nil;
    return item && !item.isHidden && (item.submenu != nil) == _opensSubmenu ? item : nil;
}

@end

@interface _CRMenuSearchResult () {
@public
    _CRMenuSearchRow *_row;
}
@end

@implementation _CRMenuSearchResult

- (instancetype)_initWithRow:(_CRMenuSearchRow *)row ranges:(NSArray<NSValue *> *)ranges {
    self = [super init];
    if (self) {
        _row = row;
        _titleRanges = [ranges copy];
    }
    return self;
}

- (NSMenuItem *)item { return _row->_place->_item; }
- (NSString *)title { return _row->_title; }
- (BOOL)isEnabled { return _row->_enabled; }
- (BOOL)opensSubmenu { return _row->_opensSubmenu; }

- (NSArray<NSString *> *)path { return _row->_path; }

- (NSString *)pathText {
    NSString *nearest = _row->_path.lastObject;
    return nearest ? [NSString stringWithFormat:@"%@ > %@", nearest, _row->_title] : _row->_title;
}

@end

/* --- The index --- */

@implementation _CRMenuSearchIndex {
    NSMutableArray<_CRMenuSearchRow *> *_rows;
    NSMenu *_root;
    BOOL _rootIsMainMenu;
}

- (instancetype)initWithMenu:(NSMenu *)menu {
    self = [super init];
    if (self) {
        _rows = [NSMutableArray array];
        _root = menu;
        _rootIsMainMenu = menu && menu == NSApp.mainMenu;
        if (menu) {
            _CRMenuRefreshBegin(nil); /* (_CRMenuEnumerate asks the delegates) */
            [self _addMenu:menu owners:@[] path:@[] folded:@[] visited:[NSMutableSet set]];
            _CRMenuRefreshEnd();
        }
    }
    return self;
}

- (void)_addMenu:(NSMenu *)menu
          owners:(NSArray<_CRMenuSearchPlace *> *)owners
            path:(NSArray<NSString *> *)path
          folded:(NSArray<_CRFoldedText *> *)foldedPath
         visited:(NSMutableSet<NSMenu *> *)visited {
    if ([visited containsObject:menu]) return;
    [visited addObject:menu];
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSMutableArray<_CRMenuSearchPlace *> *places = [NSMutableArray array];
    _CRMenuEnumerate(menu, ^(NSMenuItem *item, BOOL startsGroup) {
        (void)startsGroup;
        NSMenu *submenu = item.submenu;
        if (submenu && submenu == NSApp.helpMenu) return;
        if (!submenu) _CRMenuItemValidate(item, nil);
        if (item.isHidden) return;
        if (item.view && !submenu && !item.action) return; /* (only its view can do something) */
        /* (spaces at the beginning set a row off from those above it in its menu; here they would tear the path apart) */
        NSString *title = [(submenu ? _CRMenuSubmenuTitle(menu, item) : item.title) stringByTrimmingCharactersInSet:spaces];
        _CRFoldedText *foldedTitle = _cr_fold(title);
        BOOL inBar = owners.count == 0;
        _CRMenuSearchPlace *place = [[_CRMenuSearchPlace alloc] init];
        place->_item = item;
        place->_index = (NSUInteger)NSNotFound;
        [places addObject:place];
        if (foldedTitle->_count > 0 && !(submenu && inBar)) {
            _CRMenuSearchRow *row = [[_CRMenuSearchRow alloc] init];
            row->_place = place;
            row->_title = title;
            row->_foldedTitle = foldedTitle;
            row->_path = path;
            row->_foldedPath = foldedPath;
            row->_enabled = item.isEnabled;
            row->_opensSubmenu = submenu != nil;
            row->_root = self->_root;
            row->_rootIsMainMenu = self->_rootIsMainMenu;
            row->_owners = owners;
            [self->_rows addObject:row];
        }
        if (!submenu || !item.isEnabled) return;
        [self _addMenu:submenu
                owners:[owners arrayByAddingObject:place]
                  path:inBar ? @[] : [path arrayByAddingObject:title]
                folded:inBar ? @[] : [foldedPath arrayByAddingObject:foldedTitle]
               visited:visited];
    });
    /* (now: the validation may have given the items other titles) */
    if (places.count == 0) return;
    NSArray<NSMenuItem *> *items = menu.itemArray;
    NSMutableArray<NSString *> *kinds = [NSMutableArray arrayWithCapacity:items.count];
    NSUInteger next = 0, index = 0; /* (both lists are in the order of the menu) */
    for (NSMenuItem *item in items) {
        [kinds addObject:_cr_kind(menu, item)];
        if (next < places.count && places[next]->_item == item) places[next++]->_index = index;
        index++;
    }
    for (_CRMenuSearchPlace *place in places) place->_kinds = kinds;
}

/* Puts a range into the list, which stays in order; those which overlap or touch become one */
static void _cr_add_range(NSMutableArray<NSValue *> *ranges, NSRange range) {
    NSUInteger at = 0;
    while (at < ranges.count) {
        NSRange other = ranges[at].rangeValue;
        if (NSMaxRange(other) < range.location) {
            at++;
        } else if (NSMaxRange(range) < other.location) {
            break;
        } else {
            range = _cr_range_over(range, other);
            [ranges removeObjectAtIndex:at];
        }
    }
    [ranges insertObject:[NSValue valueWithRange:range] atIndex:at];
}

/* Whether a row matches (see resultsForText:), what of its title, and whether its path has all the words already, so that
   the submenu it is in matches too. words: the ranges of the words in the units of the text. */
static BOOL _cr_match(_CRMenuSearchRow *row, _CRFoldedText *text, NSArray<NSValue *> *words,
                      NSMutableArray<NSValue *> *ranges, BOOL *byPath) {
    _CRFoldedText *title = row->_foldedTitle;
    *byPath = YES;
    for (NSValue *value in words) {
        const _CRFoldedUnit *word = text->_units + value.rangeValue.location;
        NSUInteger length = value.rangeValue.length;
        BOOL inPath = NO;
        for (_CRFoldedText *part in row->_foldedPath) {
            inPath = _cr_folded_find(part, word, length) != (NSUInteger)NSNotFound;
            if (inPath) break;
        }
        if (!inPath) *byPath = NO;
        NSUInteger at = _cr_folded_find(title, word, length);
        if (at != (NSUInteger)NSNotFound) {
            _cr_add_range(ranges, _cr_folded_range(title, at, length));
        } else if (!inPath) {
            return NO;
        }
    }
    /* the text as it is at the beginning of the title: the spaces are marked too */
    if (_cr_folded_match_at(title, 0, text->_units, text->_count)) {
        _cr_add_range(ranges, _cr_folded_range(title, 0, text->_count));
    }
    return YES;
}

- (NSArray<_CRMenuSearchResult *> *)resultsForText:(NSString *)string {
    _CRFoldedText *text = _cr_fold(string);
    if (text->_count == 0) return @[];
    NSMutableArray<NSValue *> *words = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSUInteger i = 0; i <= text->_count; i++) {
        if (i < text->_count && text->_units[i].code != ' ') continue;
        [words addObject:[NSValue valueWithRange:NSMakeRange(start, i - start)]];
        start = i + 1;
    }
    /* Which ones are left out when there are too many is derived from two observations on macOS 27.3, not from a
       documented rule. "zebra" left out the rows in "Zebra Parent" and kept later ones. "pla" in a player left out those
       in "Sort Current Playlist By" and the last row of all, but kept "UI Layouts > Simple Playlist". So it is not the
       depth: the rows which come with a submenu that matches by itself give way, then the last ones. */
    NSMutableArray<_CRMenuSearchResult *> *found = [NSMutableArray array];
    NSMutableIndexSet *own = [NSMutableIndexSet indexSet], *withSubmenu = [NSMutableIndexSet indexSet];
    for (_CRMenuSearchRow *row in _rows) {
        NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
        BOOL byPath;
        if (!_cr_match(row, text, words, ranges, &byPath)) continue;
        NSMutableIndexSet *kind = byPath ? withSubmenu : own;
        if (kind.count == _CRMenuSearchMaximumResults) continue;
        [kind addIndex:found.count];
        [found addObject:[[_CRMenuSearchResult alloc] _initWithRow:row ranges:ranges]];
    }
    while (own.count + withSubmenu.count > _CRMenuSearchMaximumResults) [withSubmenu removeIndex:withSubmenu.lastIndex];
    [own addIndexes:withSubmenu];
    for (NSUInteger i = found.count; i-- > 0;) {
        if (![own containsIndex:i]) [found removeObjectAtIndex:i];
    }
    return found;
}

@end

BOOL _CRMenuSearchPerform(_CRMenuSearchResult *result) {
    _CRMenuSearchRow *row = result->_row;
    NSMenuItem *item = row->_opensSubmenu ? nil : [row _reachableItem];
    if (!item) return NO;
    _CRMenuItemValidate(item, nil);
    /* (the validation is the program's code, which may change the menu) */
    if (!item.isEnabled || [row _reachableItem] != item) return NO;
    _CRMenuItemPerform(item, nil);
    return YES;
}

NSMenu *_CRMenuSearchSubmenu(_CRMenuSearchResult *result) {
    _CRMenuSearchRow *row = result->_row;
    NSMenuItem *item = row->_opensSubmenu ? [row _reachableItem] : nil;
    return item.isEnabled ? item.submenu : nil;
}

BOOL _CRMenuSearchIsReachable(_CRMenuSearchResult *result) {
    return [result->_row _reachableItem] != nil;
}

NSUInteger _CRMenuSearchOwnerCount(_CRMenuSearchResult *result) {
    return result->_row->_owners.count;
}

NSMenuItem *_CRMenuSearchOwner(_CRMenuSearchResult *result, NSUInteger index) {
    _CRMenuSearchRow *row = result->_row;
    return [row _menuAfterOwners:index + 1] ? row->_owners[index]->_item : nil;
}

BOOL _CRMenuTitleBeginsWith(NSString *title, NSString *typed) {
    _CRFoldedText *text = _cr_fold(title), *begin = _cr_fold(typed);
    return text->_count > 0 && begin->_count > 0 && _cr_folded_match_at(text, 0, begin->_units, begin->_count);
}

NSString *_CRMenuSearchPlaceholder(void) {
    return _CRLocalized(@"Search");
}

NSString *_CRMenuSearchNoResultsText(void) {
    return _CRLocalized(@"No Results Found");
}
