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
- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range {
    [super addAttribute:name value:value range:range];
    [self.owner _storageReplaced];
}
- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range {
    [super addAttributes:attrs range:range];
    [self.owner _storageReplaced];
}
@end

@implementation NSTextView {
    NSMutableAttributedString *_textStorage;
    NSLayoutManager *_layoutManager;
    BOOL _syncing;
}

- (NSMutableAttributedString *)textStorage {
    if (!_textStorage) {
        _CRTextStorage *ts = [[_CRTextStorage alloc] initWithString:self.string];
        ts.owner = self;
        _textStorage = ts;
    }
    return _textStorage;
}

- (void)_storageAppended:(NSAttributedString *)text {
    if (_syncing || !_peer || !text) return;
    _crb_text_view_append(_peer, text.string, text.attributes);
}

/* The whole storage changed: show it again */
- (void)_storageReplaced {
    if (_syncing || !_peer) return;
    _crb_text_view_set_string(_peer, @"");
    [self _storageAppended:_textStorage];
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
    if (_textStorage) {
        _syncing = YES;
        [_textStorage setAttributedString:[[NSAttributedString alloc] initWithString:string ?: @""]];
        _syncing = NO;
    }
}

- (void)setEditable:(BOOL)editable {
    _editable = editable;
    if (_peer) _crb_text_view_set_editable(_peer, editable);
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
