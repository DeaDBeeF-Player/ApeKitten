/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * NSTextView, its text storage and layout manager, over a text widget (backend/_crb_textview.h); no toolkit header or
 * type here.
 */

#import "_CRControls.h"
#import "_CRWindow.h"
#import "backend/_crb_textview.h"

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@implementation NSLayoutManager
@end

/* The text storage of a text view: changes made to it (what programs do to show text) go to the widget. */
@interface _CRTextStorage : NSMutableAttributedString
@property (nonatomic, weak) NSTextView *owner;
@end

@interface NSTextView (CRStorage)
- (void)_storageAppended:(NSAttributedString *)text;
- (void)_storageReplaced;
@end

@implementation _CRTextStorage
- (void)appendAttributedString:(NSAttributedString *)attrString {
    [super appendAttributedString:attrString];
    [self.owner _storageAppended:attrString];
}
- (void)setAttributedString:(NSAttributedString *)attrString {
    [super setAttributedString:attrString];
    [self.owner _storageReplaced];
}
- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range {
    [super addAttributes:attrs range:range];
    [self.owner _storageReplaced];
}
@end

@implementation NSTextView {
    _CRTextStorage *_textStorage;
    NSLayoutManager *_layoutManager;
    NSRange _selection; /* for a backend which does not tell */
    BOOL _syncing;
}

/* (properties NSText declares too: this class keeps its own, backed by its widget) */
@synthesize editable = _editable;
@synthesize selectable = _selectable;
@synthesize drawsBackground = _drawsBackground;
@synthesize textColor = _textColor;
@synthesize backgroundColor = _backgroundColor;
@synthesize font = _font;
@synthesize richText = _richText;
@synthesize importsGraphics = _importsGraphics;
@synthesize usesFontPanel = _usesFontPanel;
@synthesize verticallyResizable = _verticallyResizable;
@synthesize horizontallyResizable = _horizontallyResizable;

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _editable = YES;
        _selectable = YES;
        _drawsBackground = YES;
        _textColor = NSColor.textColor;
        _backgroundColor = NSColor.textBackgroundColor;
        _font = [NSFont systemFontOfSize:12];
        if (_peer) {
            _crb_text_view_set_font(_peer, _font);
            _crb_text_view_set_text_color(_peer, _textColor);
            _crb_text_view_set_background(_peer, _backgroundColor);
            [self _optionsChanged];
        }
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

/* What text which comes without attributes of its own gets */
- (NSDictionary *)_typingAttributes {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (_font) d[NSFontAttributeName] = _font;
    if (_textColor) d[NSForegroundColorAttributeName] = _textColor;
    return d;
}

- (NSMutableAttributedString *)textStorage {
    NSString *string = self.string;
    if (!_textStorage) {
        _CRTextStorage *ts = [[_CRTextStorage alloc] initWithString:string attributes:[self _typingAttributes]];
        ts.owner = self;
        _textStorage = ts;
    } else if (![_textStorage.string isEqualToString:string]) {
        /* the user has edited the text */
        _syncing = YES;
        [_textStorage setAttributedString:[[NSAttributedString alloc] initWithString:string
                                                                          attributes:[self _typingAttributes]]];
        _syncing = NO;
    }
    return _textStorage;
}

- (void)_storageAppended:(NSAttributedString *)text {
    if (_syncing || !_peer || !text) return;
    NSString *string = text.string;
    NSUInteger at = 0, length = string.length;
    while (at < length) {
        NSRange range;
        NSDictionary *attributes = [text attributesAtIndex:at effectiveRange:&range];
        if (!range.length || range.location == (NSUInteger)NSNotFound || range.location > at) break;
        NSUInteger end = range.location + range.length;
        if (end > length) end = length;
        /* a run which ends between the two halves of an emoji takes the whole of it: the halves are not text alone */
        if (end < length && end > at && ([string characterAtIndex:end - 1] & 0xFC00) == 0xD800 &&
            ([string characterAtIndex:end] & 0xFC00) == 0xDC00) {
            end++;
        }
        if (end <= at) break;
        NSRange chunk = NSMakeRange(at, end - at);
        _crb_text_view_append(_peer, chunk.length == length ? string : [string substringWithRange:chunk], attributes);
        at = end;
    }
}

/* The whole storage changed: show it again */
- (void)_storageReplaced {
    if (_syncing || !_peer) return;
    _crb_text_view_set_string(_peer, @"");
    [self _storageAppended:_textStorage];
    _selection = NSMakeRange(_textStorage.length, 0);
}

- (NSLayoutManager *)layoutManager {
    if (!_layoutManager) {
        _layoutManager = [[NSLayoutManager alloc] init];
    }
    return _layoutManager;
}

- (CRViewPeer)_createPeer {
    return _crb_text_view_create();
}

- (NSString *)string {
    if (!_peer) return @"";
    return _crb_text_view_string(_peer);
}

- (void)setString:(NSString *)string {
    if (!_peer) return;
    _crb_text_view_set_string(_peer, string);
    _selection = NSMakeRange(string.length, 0);
    if (_textStorage) {
        _syncing = YES;
        [_textStorage setAttributedString:[[NSAttributedString alloc] initWithString:string ?: @""
                                                                          attributes:[self _typingAttributes]]];
        _syncing = NO;
    }
}

/* --- Appearance --- */

/* The storage takes an attribute which the widget has applied to all the text already */
- (void)_storageTakes:(NSString *)name value:(id)value {
    if (!_textStorage || !value) return;
    _syncing = YES;
    [_textStorage addAttributes:@{ name: value } range:NSMakeRange(0, _textStorage.length)];
    _syncing = NO;
}

- (void)setFont:(NSFont *)font {
    _font = font;
    if (_peer) _crb_text_view_set_font(_peer, font);
    [self _storageTakes:NSFontAttributeName value:font];
}

- (void)setTextColor:(NSColor *)textColor {
    _textColor = textColor;
    if (_peer) _crb_text_view_set_text_color(_peer, textColor);
    [self _storageTakes:NSForegroundColorAttributeName value:textColor];
}

- (void)setBackgroundColor:(NSColor *)backgroundColor {
    _backgroundColor = backgroundColor;
    if (_peer) _crb_text_view_set_background(_peer, _drawsBackground ? backgroundColor : nil);
}

- (void)setDrawsBackground:(BOOL)drawsBackground {
    _drawsBackground = drawsBackground;
    if (_peer) _crb_text_view_set_background(_peer, drawsBackground ? _backgroundColor : nil);
}

- (void)setTextContainerInset:(NSSize)textContainerInset {
    _textContainerInset = textContainerInset;
    if (_peer) _crb_text_view_set_inset(_peer, textContainerInset.width, textContainerInset.height);
}

/* --- Behaviour --- */

- (void)_optionsChanged {
    if (_peer) _crb_text_view_set_options(_peer, _selectable, _allowsUndo, _usesFindPanel || _usesFindBar);
}

/* As in AppKit, a text which can be edited can be selected */
- (void)setEditable:(BOOL)editable {
    _editable = editable;
    if (editable) _selectable = YES;
    if (_peer) _crb_text_view_set_editable(_peer, editable);
    [self _optionsChanged];
}

- (void)setSelectable:(BOOL)selectable {
    _selectable = selectable;
    if (!selectable) {
        _editable = NO;
        if (_peer) _crb_text_view_set_editable(_peer, NO);
    }
    [self _optionsChanged];
}

- (void)setAllowsUndo:(BOOL)allowsUndo {
    _allowsUndo = allowsUndo;
    [self _optionsChanged];
}

- (void)setUsesFindPanel:(BOOL)usesFindPanel {
    _usesFindPanel = usesFindPanel;
    [self _optionsChanged];
}

- (void)setUsesFindBar:(BOOL)usesFindBar {
    _usesFindBar = usesFindBar;
    [self _optionsChanged];
}

/* --- Selection, scrolling and geometry --- */

- (NSRange)selectedRange {
    NSRange range;
    return _peer && _crb_text_view_selection(_peer, &range) ? range : _selection;
}

/* The range in UTF-16 units of the string (as everywhere in NSString and NSTextView), cut to the text. A boundary
   between the two halves of an emoji goes after the emoji (the backends do the same). */
- (void)setSelectedRange:(NSRange)selectedRange {
    NSUInteger length = self.string.length;
    if (selectedRange.location > length) selectedRange.location = length;
    if (selectedRange.length > length - selectedRange.location) selectedRange.length = length - selectedRange.location;
    _selection = selectedRange;
    if (_peer) _crb_text_view_set_selection(_peer, selectedRange);
}

+ (NSScrollView *)scrollableTextView {
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.hasVerticalScroller = YES;
    NSTextView *tv = [[NSTextView alloc] initWithFrame:NSZeroRect];
    sv.documentView = tv;
    return sv;
}

- (void)scrollRangeToVisible:(NSRange)range {
    if (!_peer) return;
    _crb_text_view_scroll_to(_peer, range.location >= self.string.length ? -1 : (NSInteger)range.location);
}

- (BOOL)_crVisibleRect:(NSRect *)visible {
    CGFloat height;
    return _peer && _crb_text_view_visible_rect(_peer, visible, &height);
}

/* As in AppKit, the document view of a scroll view is as tall as its text */
- (NSRect)frame {
    NSRect visible;
    CGFloat height;
    if (_peer && _crb_text_view_visible_rect(_peer, &visible, &height)) {
        return NSMakeRect(0, 0, visible.size.width, height);
    }
    return [super frame];
}

/* The Edit menu (the same as for a text field); -undo: and -redo: come from the backend which has them */
- (void)cut:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(cut:)); }
- (void)copy:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(copy:)); }
- (void)paste:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(paste:)); }
- (void)selectAll:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(selectAll:)); }
- (void)delete:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(delete:)); }

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (!_CRIsEditAction(menuItem.action)) return YES;
    return _crb_edit_validate(_peer, menuItem.action);
}

- (BOOL)_crSkipAsFallbackTargetForAction:(SEL)action { return _CRIsEditAction(action); }

@end
