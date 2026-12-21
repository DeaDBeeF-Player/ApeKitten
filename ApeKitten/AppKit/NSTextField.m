/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSTextField (labels, editable fields, table cells) and its kinds: secure, search, combo box */

#import "_CRControls.h"
#import "_CRTables.h"
#import <objc/runtime.h>
#import <stdio.h>
#import <string.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSControlTextDidBeginEditingNotification = @"NSControlTextDidBeginEditingNotification";
NSString *const NSControlTextDidChangeNotification = @"NSControlTextDidChangeNotification";
NSString *const NSControlTextDidEndEditingNotification = @"NSControlTextDidEndEditingNotification";

BOOL _CRIsEditAction(SEL action) {
    static const char *const names[] = { "cut:", "copy:", "paste:", "selectAll:", "delete:", "undo:", "redo:" };
    const char *name = action ? sel_getName(action) : "";
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (strcmp(name, names[i]) == 0) return YES;
    }
    return NO;
}

@implementation NSTextField {
    BOOL _onEmphasizedBackground;
    BOOL _pressForwarded; /* the press which is going on was given to the table (see -mouseDown:) */
}

- (BOOL)_onEmphasizedBackground { return _onEmphasizedBackground; }

/* A label whose text does not fit ends with an ellipsis when it truncates at the tail */
- (void)setLineBreakMode:(NSUInteger)mode {
    [super setLineBreakMode:mode];
    if (_peer && _isLabel) _crb_label_set_truncates(_peer, mode == NSLineBreakByTruncatingTail);
}

- (void)_setOnEmphasizedBackground:(BOOL)on {
    if (on == _onEmphasizedBackground) return;
    _onEmphasizedBackground = on;
    if (_peer) _crb_field_set_on_emphasized(_peer, on); /* (a field of a cell too, which is an entry) */
    [self setNeedsDisplay:YES];
}

+ (instancetype)labelWithString:(NSString *)stringValue {
    return [[self alloc] _initAsLabelWithString:stringValue];
}

+ (instancetype)wrappingLabelWithString:(NSString *)stringValue {
    NSTextField *lbl = [self labelWithString:stringValue];
    lbl.usesSingleLineMode = NO;
    [lbl setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [lbl setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
    if (lbl->_peer && lbl->_isLabel) {
        _crb_label_set_wrap(lbl->_peer);
    }
    return lbl;
}

+ (instancetype)textFieldWithString:(NSString *)stringValue {
    NSTextField *tf = [[self alloc] initWithFrame:NSZeroRect];
    if (stringValue) tf.stringValue = stringValue;
    return tf;
}

- (NSEdgeInsets)alignmentRectInsets {
    if (_editable || _bezeled || _bordered) return NSEdgeInsetsMake(0, 0, 0, 0);
    CGFloat padding = _crb_label_padding();
    return NSEdgeInsetsMake(0, padding, 0, padding);
}

/* AppKit's priorities for a text field; a label hugs its text a little harder across than other views */
- (void)_setDefaultHugging {
    [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    if (_isLabel) {
        [self setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
}

- (instancetype)_initAsLabelWithString:(NSString *)stringValue {
    _isLabel = YES;
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        [self _setDefaultHugging];
        self.cell = [[NSCell alloc] init];
        _editable = NO;
        _selectable = NO;
        if (_peer && stringValue) {
            _crb_field_set_text(_peer, YES, stringValue);
        }
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    _isLabel = NO;
    self = [super initWithFrame:frameRect];
    if (self) {
        self.cell = [[NSCell alloc] init];
        _editable = YES;
        _selectable = YES;
        _bezeled = YES; /* AppKit's default for a text field */
        _drawsBackground = YES; /* AppKit's default for a text field */
        _usesSingleLineMode = YES;
        [self _setDefaultHugging];
    }
    return self;
}

- (CRViewPeer)_createPeer {
    if (_isLabel) {
        return _crb_label_create();
    }
    return _crb_field_create((__bridge void *)self);
}

- (void)_sendFieldAction {
    [self _performPeerAction];
}

/* the field became the first responder (a subclass may record keys from now on) */
- (void)_peerFocused {
    if (!_textEditingBegun) _focusText = [self stringValue];
    if (!self.window) [self becomeFirstResponder];
}

/* The table the field is a cell of (the field is in a row view of it), nil: none */
- (NSTableView *)_cellTable {
    for (NSView *v = self.superview; v; v = v.superview) {
        if ([v isKindOfClass:[NSTableRowView class]]) {
            return [v.superview isKindOfClass:[NSTableView class]] ? (NSTableView *)v.superview : nil;
        }
    }
    return nil;
}

- (void)_cellTableChanged {
    NSTableView *table = [self _cellTable];
    if (_peer && !_isLabel) _crb_view_set_keeps_return(_peer, table != nil && _editable);
    /* the table keeps Return too (it edits the row's first editable cell) */
    if (table && _editable && [table _peer]) _crb_view_set_keeps_return([table _peer], YES);
    [self _updateEntryLook];
}

/* A field which is a cell is text until it is edited */
- (BOOL)becomeFirstResponder {
    if (!_isLabel && !_cellFocused && [self _cellTable]) {
        _cellFocused = YES;
        [self _updateEntryLook];
    }
    BOOL ok = [super becomeFirstResponder];
    if (!ok && _cellFocused) {
        _cellFocused = NO;
        [self _updateEntryLook];
    }
    return ok;
}

- (BOOL)resignFirstResponder {
    BOOL ok = [super resignFirstResponder];
    if (ok && _cellFocused) {
        _cellFocused = NO;
        [self _updateEntryLook];
    }
    return ok;
}

/* The first click on a cell which is not edited yet reaches the field only when its row is selected (the table sees to
   that): it starts the edit, with the text selected */
- (void)mouseDown:(NSEvent *)event {
    NSTableView *table = [self _cellTable];
    _pressForwarded = NO;
    BOOL modified = (event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0;
    if (table && (modified || ![table _fieldTakesClick:self])) {
        /* a click which changes the selection is the table's, not an edit; so is the click on a cell of a row which is
           not the only selected one (the press may come to the field itself: a backend gives it to the native widget) */
        _pressForwarded = YES;
        [table mouseDown:event];
        return;
    }
    if (!_isLabel && _editable && self.enabled && table && self.window.firstResponder != self) {
        if ([self.window makeFirstResponder:self]) {
            [self selectAll:nil];
            return;
        }
    }
    [super mouseDown:event];
}

/* The rest of a press which went to the table goes to the table too (its drag, its end) */
- (void)mouseUp:(NSEvent *)event {
    NSTableView *table = _pressForwarded ? [self _cellTable] : nil;
    _pressForwarded = NO;
    if (table) [table mouseUp:event]; else [super mouseUp:event];
}

- (void)mouseDragged:(NSEvent *)event {
    NSTableView *table = _pressForwarded ? [self _cellTable] : nil;
    if (table) [table mouseDragged:event]; else [super mouseDragged:event];
}

/* losing the keyboard focus ends editing; in a cell of a table the action goes out when the text changed */
- (void)_peerUnfocused {
    BOOL changed = _textEditingBegun && _focusText && ![[self stringValue] isEqualToString:_focusText];
    [self _textEndedEditing];
    if (changed && !_isLabel && [self _cellTable]) [self _sendFieldAction];
    /* The field is text again: no selected text (its toolkit would show it without the focus). In AppKit the selection
       is the field editor's, which only a field that is the first responder has: a field which is not editable (but
       selectable) and one whose editing ended show none. Not when the window is left (the focus returns with it,
       and the selection with the focus; the cell of a table has its own end of edit). */
    if (_peer && !_isLabel) {
        if ([self _cellTable] || !self.window) {
            _crb_field_clear_selection(_peer);
        } else {
            /* (a moment later: the toolkit tells of the loss of the focus before it tells that the window is not
               active, and the field may have the focus again by then) */
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self->_peer && self.window.isKeyWindow && self.window.firstResponder != self) {
                    _crb_field_clear_selection(self->_peer);
                }
            });
        }
    }
    if (!self.window) [self resignFirstResponder];
}

- (void)_returnPressed {
    NSTableView *table = [self _cellTable];
    /* the table has the focus again (as AppKit's does after Return ends the edit of a cell) */
    if (table && self.window.firstResponder == self) [self.window makeFirstResponder:table];
}

- (BOOL)_tableCellKey:(NSInteger)kind {
    NSTableView *table = [self _cellTable];
    return table ? [table _cellField:self key:kind] : NO;
}

- (void)_revertEditing {
    if (_textEditingBegun && _focusText) [self setStringValue:_focusText];
    _textEditingBegun = NO; /* AppKit tells of no end of an edit which was cancelled */
}

- (void)dealloc {
    if (_peer) {
        _crb_field_release(_peer, (__bridge void *)self);
    }
}

- (NSString *)stringValue {
    if (!_peer) return @"";
    return _crb_field_text(_peer, _isLabel);
}

/* The field draws its text in one font and colour: an attributed string gives it those of its beginning */
- (void)setAttributedStringValue:(NSAttributedString *)value {
    self.stringValue = value.string;
    if (!value.length) return;
    NSDictionary *attributes = [value attributesAtIndex:0 effectiveRange:NULL];
    if (attributes[NSFontAttributeName]) self.font = attributes[NSFontAttributeName];
    if (attributes[NSForegroundColorAttributeName]) self.textColor = attributes[NSForegroundColorAttributeName];
}

- (NSAttributedString *)attributedStringValue {
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    if (self.font) attributes[NSFontAttributeName] = self.font;
    if (self.textColor) attributes[NSForegroundColorAttributeName] = self.textColor;
    return [[NSAttributedString alloc] initWithString:self.stringValue attributes:attributes];
}

- (void)setStringValue:(NSString *)stringValue {
    NSString *text = stringValue ?: @"";
    if (!_peer) return;
    if (_isLabel) {
        _crb_field_set_text(_peer, YES, text);
    } else {
        BOOL wasSetting = _settingText;
        _settingText = YES;
        BOOL changed = _crb_field_set_text(_peer, NO, text);
        _settingText = wasSetting;
        _focusText = [NSString stringWithUTF8String:[text UTF8String]]; /* what Escape puts back (no focus event may
                                                                          have come) */
        /* the width of static text follows the text, which GTK does not know about */
        /* (resizing the widget itself, so that every container above it places its views again) */
        if (changed && [self _staticTextWidth] >= 0) _crb_view_queue_layout(_peer);
    }
}

- (void)_postTextNotification:(NSString *)name delegateSelector:(SEL)selector {
    NSNotification *note = [NSNotification notificationWithName:name object:self];
    id delegate = self.delegate;
    if (delegate && [delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:self];
}

/* The first edit begins editing (NSControlTextDidBeginEditing), each edit changes the text */
- (void)_textChangedByUser {
    if (_settingText || _isLabel) return;
    if (!_textEditingBegun) {
        _textEditingBegun = YES;
        [self _postTextNotification:NSControlTextDidBeginEditingNotification
                   delegateSelector:@selector(controlTextDidBeginEditing:)];
    }
    [self _postTextNotification:NSControlTextDidChangeNotification
               delegateSelector:@selector(controlTextDidChange:)];
}

- (BOOL)_cancelUserEditing {
    if (!_textEditingBegun || _isLabel) return NO;
    if (_focusText) [self setStringValue:_focusText];
    _textEditingBegun = NO;
    [self _postTextNotification:NSControlTextDidEndEditingNotification
               delegateSelector:@selector(controlTextDidEndEditing:)];
    return YES;
}

/* Return and losing the focus end editing, when the user changed the text */
- (void)_textEndedEditing {
    if (!_textEditingBegun) return;
    _textEditingBegun = NO;
    _focusText = [self stringValue];
    [self _postTextNotification:NSControlTextDidEndEditingNotification
               delegateSelector:@selector(controlTextDidEndEditing:)];
}

- (int)_staticTextWidth {
    if (_isLabel || !_peer || _editable || _bezeled || _bordered) return -1;
    return _crb_field_text_width(_peer);
}

/* An entry wants about 20 characters of width by itself, which a width constraint could only make larger.
   With a width of its own the entry is as wide as asked, no more. Reset when the width constraint is removed. */
- (void)_applyRequestedSizeWidth:(int)w height:(int)h {
    [super _applyRequestedSizeWidth:w height:h];
    if (_peer && !_isLabel) {
        if (w > 0) {
            _crb_field_set_width(_peer, CRFieldWidthAsAsked);
        } else if (w == -1) {
            _crb_field_set_width(_peer, CRFieldWidthDefault);
        }
    }
}

/* When allowed to compress horizontally, let an editable entry shrink below GTK's default ~20-char minimum
   while keeping a normal natural width. */
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    [super setContentCompressionResistancePriority:priority forOrientation:orientation];
    if (_peer && !_isLabel && orientation == NSLayoutConstraintOrientationHorizontal
        && priority < NSLayoutPriorityDefaultHigh) {
        int reqW = 0, reqH = 0;
        [self _requestedSizeWidth:&reqW height:&reqH];
        if (reqW <= 0) {
            _crb_field_set_width(_peer, CRFieldWidthShrinkable);
        }
    }
}

/* The numeric values of a text field are its text (AppKit has a number formatter do that; without one the
   number is written the way %g does, so 3.0 shows as "3" and 0.25 as "0.25"). */
- (double)doubleValue {
    return [[self stringValue] doubleValue];
}

- (void)setDoubleValue:(double)doubleValue {
    NSFormatter *formatter = self.formatter ?: self.cell.formatter;
    if (formatter) {
        [self setStringValue:[formatter stringForObjectValue:@(doubleValue)]];
        return;
    }
    char buf[64];
    snprintf(buf, sizeof(buf), "%g", doubleValue);
    [self setStringValue:[NSString stringWithUTF8String:buf]];
}

- (NSString *)placeholderString {
    if (!_peer || _isLabel) return nil;
    return _crb_field_placeholder(_peer);
}

- (void)setPlaceholderString:(NSString *)placeholderString {
    if (_peer && !_isLabel) {
        _crb_field_set_placeholder(_peer, placeholderString);
    }
}

- (void)setEditable:(BOOL)editable {
    _editable = editable;
    if (_peer && !_isLabel) {
        _crb_field_set_editable(_peer, editable);
    }
    [self _updateEntryLook];
}

/* A field with neither bezel nor border is how programs make a label out of an NSTextField. It is backed by an
   entry, so take away what makes it look like one (frame, background, padding), and the focus when it can
   neither be edited nor selected. */
- (void)_updateEntryLook {
    if (!_peer || _isLabel) return;
    /* neither bezel nor border, or (the table cell idiom) no border and no background */
    BOOL plain = (!_bezeled && !_bordered) || (!_bordered && !_drawsBackground);
    BOOL inert = plain && !_editable && !_selectable;
    BOOL idle = plain && !_cellFocused && [self _cellTable] != nil;
    _crb_field_set_look(_peer, plain, inert, idle);
}

- (void)setBezeled:(BOOL)bezeled { _bezeled = bezeled; [self _updateEntryLook]; }
- (void)setBordered:(BOOL)bordered { _bordered = bordered; [self _updateEntryLook]; }
- (void)setSelectable:(BOOL)selectable { _selectable = selectable; [self _updateEntryLook]; }
- (void)setDrawsBackground:(BOOL)drawsBackground { _drawsBackground = drawsBackground; [self _updateEntryLook]; }

/* (the Win32 backend reads it when it paints; the GTK ones do not show it yet) */
- (void)setTextColor:(NSColor *)textColor {
    _textColor = textColor;
    [self setNeedsDisplay:YES];
}

- (void)setAlignment:(NSTextAlignment)alignment {
    [super setAlignment:alignment];
    if (!_peer) return;
    _crb_field_set_alignment(_peer, _isLabel, alignment);
}

/* The Edit menu: the field which is the first responder takes these through the responder chain (undo: and redo:
   are the backend's to add, where its entries have them) */
- (void)cut:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(cut:)); }
- (void)copy:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(copy:)); }
- (void)paste:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(paste:)); }
- (void)selectAll:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(selectAll:)); }
- (void)delete:(id)sender { (void)sender; _crb_edit_perform(_peer, @selector(delete:)); }

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (!_CRIsEditAction(menuItem.action)) return YES;
    return _crb_edit_validate(_peer, menuItem.action);
}

/* A field which is not the first responder is not the target of the Edit menu (the search of the views, which
   stands in for a first responder ApeKitten does not know, skips it) */
- (BOOL)_crSkipAsFallbackTargetForAction:(SEL)action { return _CRIsEditAction(action); }

@end

/* --- NSSecureTextField --- */

@implementation NSSecureTextField

- (CRViewPeer)_createPeer {
    CRViewPeer peer = [super _createPeer];
    if (peer) {
        _crb_field_set_secure(peer);
    }
    return peer;
}

@end

/* --- NSSearchField --- */

@implementation NSSearchField {
    BOOL _settingText;  /* the program is setting the text, which sends nothing */
    BOOL _searchPending; /* the user changed the text and the action has not been sent */
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        // Like AppKit, a search field uses a search field cell (apps access its cancel/search button cells)
        self.cell = [[NSSearchFieldCell alloc] init];
        self.placeholderString = @"Search";
    }
    return self;
}

- (CRViewPeer)_createPeer {
    return _crb_search_field_create((__bridge void *)self);
}

/* a search entry has a placeholder of its own */
- (NSString *)placeholderString {
    if (!_peer) return nil;
    return _crb_search_field_placeholder(_peer);
}

- (void)setPlaceholderString:(NSString *)placeholderString {
    if (_peer) {
        _crb_search_field_set_placeholder(_peer, placeholderString);
    }
}

- (void)setStringValue:(NSString *)stringValue {
    _settingText = YES;
    [super setStringValue:stringValue];
    _settingText = NO;
    _searchPending = NO;
}

- (void)_searchTextChanged {
    if (_settingText) return;
    _searchPending = YES;
    [self _postTextNotification:NSControlTextDidChangeNotification
               delegateSelector:@selector(controlTextDidChange:)];
    if (self.sendsSearchStringImmediately) [self _sendSearchAction];
}

- (void)_searchDelayElapsed {
    if (_searchPending) [self _sendSearchAction];
}

- (void)_sendSearchAction {
    _searchPending = NO;
    id target = self.target;
    SEL action = self.action;
    if (action) [NSApp sendAction:action to:target from:self];
}

@end

/* --- NSComboBox --- */

NSString *const NSComboBoxSelectionDidChangeNotification = @"NSComboBoxSelectionDidChangeNotification";
NSString *const NSComboBoxWillPopUpNotification = @"NSComboBoxWillPopUpNotification";
NSString *const NSComboBoxWillDismissNotification = @"NSComboBoxWillDismissNotification";

/* As in AppKit (measured on macOS): the selected item is of its own, typing or setting the text does not change it;
   the selection's notification comes before the text of the item is in the field; only an item which the user picks
   and Return send the action. */
@implementation NSComboBox {
    NSMutableArray *_items;
    NSInteger _selectedIndex;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = [NSMutableArray array];
        _selectedIndex = -1;
        _numberOfVisibleItems = 5;
    }
    return self;
}

- (CRViewPeer)_createPeer {
    return _crb_combo_box_create((__bridge void *)self);
}

- (void)setNumberOfVisibleItems:(NSInteger)count {
    _numberOfVisibleItems = count;
    if (_peer) _crb_combo_box_set_visible_items(_peer, count);
}

- (NSInteger)numberOfItems { return (NSInteger)_items.count; }
- (NSInteger)indexOfSelectedItem { return _selectedIndex; }
- (NSArray *)objectValues { return [_items copy]; }

- (void)_itemsChanged {
    if (!_peer) return;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (id item in _items) [titles addObject:[item description]];
    NSString *text = self.stringValue; /* a list which is filled leaves the text alone */
    _crb_combo_box_set_items(_peer, titles);
    _crb_combo_box_set_visible_items(_peer, _numberOfVisibleItems);
    _crb_combo_box_select(_peer, _selectedIndex);
    self.stringValue = text;
}

- (void)addItemWithObjectValue:(id)object {
    if (!object) return;
    [_items addObject:object];
    [self _itemsChanged];
}

- (void)addItemsWithObjectValues:(NSArray *)objects {
    [_items addObjectsFromArray:objects];
    [self _itemsChanged];
}

- (void)insertItemWithObjectValue:(id)object atIndex:(NSInteger)index {
    if (!object || index < 0 || (NSUInteger)index > _items.count) return;
    [_items insertObject:object atIndex:(NSUInteger)index];
    if (_selectedIndex >= index) _selectedIndex++;
    [self _itemsChanged];
}

- (void)removeItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return;
    [_items removeObjectAtIndex:(NSUInteger)index];
    if (_selectedIndex == index) _selectedIndex = -1;
    else if (_selectedIndex > index) _selectedIndex--;
    [self _itemsChanged];
}

- (void)removeItemWithObjectValue:(id)object {
    NSInteger index = [self indexOfItemWithObjectValue:object];
    if (index != NSNotFound) [self removeItemAtIndex:index];
}

- (void)removeAllItems {
    [_items removeAllObjects];
    _selectedIndex = -1;
    [self _itemsChanged];
}

- (id)itemObjectValueAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

- (NSInteger)indexOfItemWithObjectValue:(id)object {
    for (NSUInteger i = 0; i < _items.count; i++) {
        if ([_items[i] isEqual:object]) return (NSInteger)i;
    }
    return NSNotFound;
}

- (id)objectValueOfSelectedItem {
    return [self itemObjectValueAtIndex:_selectedIndex];
}

- (void)_postComboNotification:(NSString *)name delegateSelector:(SEL)selector {
    [self _postTextNotification:name delegateSelector:selector];
}

- (void)selectItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count || index == _selectedIndex) return;
    _selectedIndex = index;
    if (_peer) _crb_combo_box_select(_peer, index);
    NSString *text = [_items[(NSUInteger)index] description];
    [self _postComboNotification:NSComboBoxSelectionDidChangeNotification
                delegateSelector:@selector(comboBoxSelectionDidChange:)];
    self.stringValue = text;
}

- (void)selectItemWithObjectValue:(id)object {
    NSInteger index = object ? [self indexOfItemWithObjectValue:object] : NSNotFound;
    if (index != NSNotFound) [self selectItemAtIndex:index];
}

- (void)deselectItemAtIndex:(NSInteger)index {
    if (index != _selectedIndex || _selectedIndex < 0) return;
    _selectedIndex = -1;
    if (_peer) _crb_combo_box_select(_peer, -1);
    self.stringValue = @"";
}

- (void)_peerWillPopUp {
    [self _postComboNotification:NSComboBoxWillPopUpNotification delegateSelector:@selector(comboBoxWillPopUp:)];
}

- (void)_peerWillDismiss {
    [self _postComboNotification:NSComboBoxWillDismissNotification delegateSelector:@selector(comboBoxWillDismiss:)];
}

- (void)_peerChoseItemAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _items.count) return;
    NSString *text = [_items[(NSUInteger)index] description];
    if (index != _selectedIndex) {
        _selectedIndex = index;
        [self _postComboNotification:NSComboBoxSelectionDidChangeNotification
                    delegateSelector:@selector(comboBoxSelectionDidChange:)];
    }
    self.stringValue = text;
    [self _sendFieldAction];
}

@end
