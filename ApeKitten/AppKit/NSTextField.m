/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSTextField (labels, editable fields, table cells) and its kinds: secure, search, combo box */

#import "_CRControls.h"
#import "_CRExpansionToolTip.h"
#import "_CRMenus.h"
#import "_CRModernMenu.h"
#import "_CRModernMenuController.h"
#import "_CRTables.h"
#import "_CRTextLayout.h"
#import "backend/_crb_text.h"
#import "../Foundation/_CRLocalization.h"
#import <objc/runtime.h>
#import <stdio.h>
#import <string.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSString *const NSControlTextDidBeginEditingNotification = @"NSControlTextDidBeginEditingNotification";
NSString *const NSControlTextDidChangeNotification = @"NSControlTextDidChangeNotification";
NSString *const NSControlTextDidEndEditingNotification = @"NSControlTextDidEndEditingNotification";
NSString *const NSTextMovementUserInfoKey = @"NSTextMovement";

BOOL _CRIsEditAction(SEL action) {
    static const char *const names[] = { "cut:", "copy:", "paste:", "selectAll:", "delete:", "undo:", "redo:" };
    const char *name = action ? sel_getName(action) : "";
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (strcmp(name, names[i]) == 0) return YES;
    }
    return NO;
}

/* --- Labels of several runs ---
   A label (labelWithString:, wrappingLabelWithString:) whose attributed string has runs of different fonts or colours
   is drawn by the shared code, not by the toolkit's label: its peer is a plain view whose -drawRect: lays the string
   out with _CRTextLayout. The label is given a native peer again when it gets a string of one run (or a plain string).
   A label of a class with a -drawRect: of its own always has the plain view, so that its own drawing is what shows.
   Not drawn this way: the fields (also those which look like a label), which show the first run's font and colour. */

static BOOL _cr_fonts_match(NSFont *a, NSFont *b) {
    if (a == b) return YES;
    if (!a || !b) return NO;
    return [a.fontName isEqualToString:b.fontName] && a.pointSize == b.pointSize && _CRFontTraits(a) == _CRFontTraits(b);
}

static BOOL _cr_values_match(id a, id b) {
    if (a == b) return YES;
    if (!a || !b) return NO;
    return [a isEqual:b];
}

/* Whether the runs differ in what the native label could not show (a font, a colour, a line, a background, a baseline) */
static BOOL _cr_attributes_differ(NSDictionary *a, NSDictionary *b) {
    if (!_cr_fonts_match(a[NSFontAttributeName], b[NSFontAttributeName])) return YES;
    NSString *const keys[] = { NSForegroundColorAttributeName, NSBackgroundColorAttributeName, NSUnderlineStyleAttributeName,
                               NSStrikethroughStyleAttributeName, NSKernAttributeName, NSBaselineOffsetAttributeName,
                               NSObliquenessAttributeName };
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        if (!_cr_values_match(a[keys[i]], b[keys[i]])) return YES;
    }
    return NO;
}

static BOOL _cr_has_several_runs(NSAttributedString *string) {
    if (string.length == 0) return NO;
    NSRange range;
    NSDictionary *first = [string attributesAtIndex:0 effectiveRange:&range];
    for (NSUInteger i = NSMaxRange(range); i < string.length; i = NSMaxRange(range)) {
        if (_cr_attributes_differ(first, [string attributesAtIndex:i effectiveRange:&range])) return YES;
        if (range.length == 0) break;
    }
    return NO;
}

@implementation NSTextField {
    BOOL _onEmphasizedBackground;
    BOOL _pressForwarded; /* the press which is going on was given to the table (see -mouseDown:) */
    BOOL _drawn;          /* a label with several runs: the peer is a plain view which draws _drawnText */
    BOOL _alwaysDrawn;    /* a label whose class has a -drawRect: of its own: _drawn, whatever its text is */
    BOOL _labelWraps;     /* a wrapping label (wrappingLabelWithString:) */
    BOOL _themeObserved;  /* the widget's text colour is set again when the theme changes */
    NSAttributedString *_drawnText;
}

- (BOOL)_onEmphasizedBackground { return _onEmphasizedBackground; }

- (NSColor *)_explicitTextColor {
    NSColor *color = self.textColor;
    return color == NSColor.labelColor || color == NSColor.controlTextColor || color == NSColor.textColor ||
           color == NSColor.headerTextColor ? nil : color;
}

/* The colour of the text which the toolkit's widget shows: none (the theme's) for the default colours and, on an
   emphasized row, for the label colours, which the row's style gives the selection's text colour; any other colour as
   it is */
- (NSColor *)_peerTextColor {
    NSColor *color = [self _explicitTextColor];
    if (_onEmphasizedBackground && (color == NSColor.secondaryLabelColor || color == NSColor.tertiaryLabelColor ||
                                    color == NSColor.quaternaryLabelColor)) {
        return nil;
    }
    return color;
}

- (void)_applyTextColor {
    if (!_peer || _drawn) return;
    NSColor *color = [self _peerTextColor];
    _crb_field_set_text_color(_peer, color);
    /* the semantic colours change with the theme, the widget holds what they were */
    if (color && !_themeObserved) {
        _themeObserved = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_textColorThemeChanged)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
}

- (void)_textColorThemeChanged {
    [self _applyTextColor];
}

/* A label whose text does not fit ends with an ellipsis when it truncates at the tail */
- (void)setLineBreakMode:(NSUInteger)mode {
    [super setLineBreakMode:mode];
    if (_drawn) {
        [self _drawnTextChanged];
    } else if (_peer && _isLabel) {
        _crb_label_set_line_break_mode(_peer, mode);
    }
}

- (void)_setOnEmphasizedBackground:(BOOL)on {
    if (on == _onEmphasizedBackground) return;
    _onEmphasizedBackground = on;
    if (_peer && !_drawn) _crb_field_set_on_emphasized(_peer, on); /* (a field of a cell too, which is an entry) */
    if ([self _explicitTextColor]) [self _applyTextColor];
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
        lbl->_labelWraps = YES;
        if (lbl->_drawn) [lbl _drawnTextChanged];
        else _crb_label_set_wrap(lbl->_peer);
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

- (BOOL)_classDrawsItself {
    SEL sel = @selector(drawRect:);
    return class_getMethodImplementation(object_getClass(self), sel) != class_getMethodImplementation([NSTextField class], sel);
}

- (instancetype)_initAsLabelWithString:(NSString *)stringValue {
    _isLabel = YES;
    if ([self _classDrawsItself]) {
        _alwaysDrawn = _drawn = YES; /* (before -_createPeer) */
        _drawnText = [[NSAttributedString alloc] initWithString:stringValue ?: @""];
    }
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        [self _setDefaultHugging];
        _editable = NO;
        _selectable = NO;
        _textColor = NSColor.labelColor; /* AppKit's for a label */
        if (_peer && stringValue && !_drawn) {
            _crb_field_set_text(_peer, YES, stringValue);
        }
    }
    return self;
}

/* The cell of a text field is an NSTextFieldCell (an NSSearchFieldCell for a search field), made when asked for */
+ (Class)_defaultCellClass { return [NSTextFieldCell class]; }
+ (Class)cellClass { return [super cellClass] ?: [self _defaultCellClass]; }

- (instancetype)initWithFrame:(NSRect)frameRect {
    _isLabel = NO;
    self = [super initWithFrame:frameRect];
    if (self) {
        _editable = YES;
        _selectable = YES;
        _bezeled = YES; /* AppKit's default for a text field */
        _drawsBackground = YES; /* AppKit's default for a text field */
        _usesSingleLineMode = YES;
        _textColor = NSColor.controlTextColor; /* AppKit's for a field */
        if (_peer) _crb_field_set_width(_peer, CRFieldWidthShrinkable); /* (AppKit's has no least width) */
        [self _setDefaultHugging];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    if (_isLabel && _drawn) {
        return _crb_view_create((__bridge void *)self, YES, NO);
    }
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
    [self _beginSession];
    if (!self.window) [self becomeFirstResponder];
}

/* An edit starts with the focus. A field with a formatter starts with the formatter's editing string for its value. */
- (void)_beginSession {
    if (_sessionOpen || _isLabel || !_editable) return; /* (a field which cannot be edited has no edit to end) */
    _sessionOpen = YES;
    _endChecked = NO;
    _valueSent = NO;
    _pendingMovement = 0;
    if (!_textEditingBegun) [self _showEditingString];
}

- (void)_showEditingString {
    NSFormatter *formatter = self.formatter;
    if (!formatter || !_cellObject || _isLabel) return;
    NSString *editing = [formatter editingStringForObjectValue:_cellObject];
    if (editing && ![editing isEqualToString:[self stringValue]]) {
        [self _setText:editing];
        [self _selectAllIfFocused];
    }
    _focusText = [self stringValue];
    _editsObject = YES;
}

/* The cell of a table without views: the table takes the value from it (-[NSTableView _cellFieldEdited:]) */
- (BOOL)_givesValueToTable {
    return sel_isEqual(self.action, @selector(_cellFieldEdited:)) && [self _cellTable] != nil;
}

/* The end of an edit of any other field with a formatter. Measured on macOS: the value is what the formatter makes of the
   text, and the text is the formatter's string for the value again before anyone is told of the end. What the formatter
   refuses is not taken. */
- (void)_takeEditedObject {
    NSFormatter *formatter = self.formatter;
    if (!_editsObject || !_cellObject || !formatter || [self _givesValueToTable]) return;
    id parsed = nil;
    NSString *error = nil;
    BOOL valid = [formatter getObjectValue:&parsed forString:[self stringValue] errorDescription:&error];
    [self _setCellObjectValue:valid ? parsed : _cellObject];
}

- (void)_selectAllIfFocused {
    if (self.window.firstResponder == self) [self _selectForEditing];
}

/* An edit starts with all of the text selected. Measured on macOS: its beginning stays in view, for a cell and for any other
   field (selectAll: later on does not scroll either). */
- (void)_selectForEditing {
    if (_peer && !_isLabel) _crb_field_select_from_beginning(_peer);
}

- (void)_setCellObjectValue:(id)value {
    _cellObject = value;
    _editsObject = NO;
    NSFormatter *formatter = self.formatter;
    if (!formatter) return;
    NSString *shown = [formatter stringForObjectValue:value];
    if (shown && ![shown isEqualToString:[self stringValue]]) [self _setText:shown];
    if (_sessionOpen) [self _showEditingString]; /* (set by the program during an edit, which goes on with it) */
}

- (void)_setPendingMovement:(NSInteger)movement {
    _pendingMovement = movement;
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

/* A field which is a cell is text until it is edited. A program which calls this itself, and not through
   -makeFirstResponder:, gets the focus into the field, as on macOS (there the field starts its field editor, which becomes
   the first responder; other kinds of views do not do so). */
- (BOOL)becomeFirstResponder {
    NSWindow *window = self.window;
    if (window && !_isLabel && _editable && window.firstResponder != self) return [window makeFirstResponder:self];
    if (!_isLabel && !_cellFocused && [self _cellTable]) {
        _cellFocused = YES;
        [self _updateEntryLook];
    }
    BOOL ok = [super becomeFirstResponder];
    if (!ok && _cellFocused) {
        _cellFocused = NO;
        [self _updateEntryLook];
    }
    if (ok && !_isLabel && _editable) [self _beginSession];
    return ok;
}

- (BOOL)resignFirstResponder {
    BOOL ok = [super resignFirstResponder];
    if (ok && _cellFocused) {
        _cellFocused = NO;
        [self _updateEntryLook];
    }
    /* (the edit of a cell which was not changed ends here: the toolkit's own loss of the focus may be the window's) */
    if (ok) [self _endEditingForLostFocus:YES];
    /* in AppKit the caret and what it scrolled to are the field editor's, and gone with it: the field shows its beginning */
    if (ok && _peer && !_isLabel) _crb_field_show_beginning(_peer);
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
            [self _selectForEditing];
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
    [self _endEditingForLostFocus:NO];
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

/* The edit of a field ends because the focus went. Measured on macOS: every edit of a field ends with the end of
   editing notification when the first responder changes (the movement is Tab, Backtab or none, as the key said), also when
   the text was not changed. A cell of a table (a field in a row) sends its action then too; any other field sends it
   only for Return (not here), unless its cell sends it on the end of editing (-_actionAfterEndOfEdit). The edit of a
   field in a window ends when the first responder changes: the toolkit's loss of the focus may be the window's being
   left, which does not end an edit (nor does closing the window). */
- (void)_endEditingForLostFocus:(BOOL)responderChanged {
    if (_isLabel) return;
    BOOL cell = [self _cellTable] != nil;
    if (!cell && !responderChanged && self.window) return;
    BOOL session = _sessionOpen && responderChanged && (self.window != nil || !cell);
    BOOL changed = _textEditingBegun && _focusText && ![[self stringValue] isEqualToString:_focusText];
    if (!_textEditingBegun && !session) return;
    if (_textEditingBegun) [self _mayEndEditing]; /* (the focus is gone already: an answer of NO cannot keep it) */
    [self _endSession];
    if (cell) {
        if (session || changed) [self _sendFieldAction];
    } else {
        [self _actionAfterEndOfEdit];
    }
}

/* The action which a field which is not a cell sends when an edit ends other than by Return */
- (void)_actionAfterEndOfEdit {
    if (self.cell.sendsActionOnEndEditing) [self _sendFieldAction];
}

- (void)_firstResponderLost {
    [self _endEditingForLostFocus:YES];
}

/* The end of an edit: the notification with the movement, the edit is over */
- (void)_endSession {
    NSInteger movement = _pendingMovement;
    _textEditingBegun = NO;
    _sessionOpen = NO;
    _endChecked = NO;
    _pendingMovement = 0;
    [self _takeEditedObject];
    _focusText = [self stringValue];
    [self _forgetTyping]; /* as AppKit's field editor: what was typed is not undone after the edit */
    [self _postTextNotification:NSControlTextDidEndEditingNotification
                       userInfo:@{ NSTextMovementUserInfoKey : @(movement) }
               delegateSelector:@selector(controlTextDidEndEditing:)];
    /* a cell with a formatter shows what the formatter makes of its value again (the table has the new value) */
    if (_cellObject && self.formatter && [self _givesValueToTable]) [self _setCellObjectValue:_cellObject];
}

- (BOOL)_endEditingByReturn {
    if (!_isLabel && ![self _mayEndEditing]) return NO;
    _pendingMovement = NSTextMovementReturn;
    [self _endSession];
    /* a field which is not a cell keeps the focus, and the next end of editing is a new one (measured on macOS) */
    if (!_isLabel && ![self _cellTable]) _sessionOpen = YES;
    return YES;
}

/* Tab or Shift-Tab (1, 2) in a field which is not a cell: the delegate has the command first, then it may keep the edit
   going; otherwise the toolkit moves the focus, and the edit ends with the movement. The key is used up (YES) when the
   delegate handled it or kept the edit. */
- (BOOL)_plainFieldTab:(NSInteger)kind {
    if (_isLabel || !_editable || !self.enabled) return NO;
    if ([self _delegateDoesCommand:kind == 2 ? @selector(insertBacktab:) : @selector(insertTab:)]) return YES;
    if (![self _mayEndEditing]) return YES;
    NSInteger movement = kind == 2 ? NSTextMovementBacktab : NSTextMovementTab;
    _pendingMovement = movement;
    /* (the focus moves with this key; when it does not, the movement is not meant for a later end of the edit) */
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_pendingMovement == movement) self->_pendingMovement = 0;
    });
    return NO;
}

/* Before an edit which changed the text ends, the delegate is asked about the value and the editor: either may say no */
- (BOOL)_mayEndEditing {
    if (_endChecked || !_textEditingBegun || _isLabel) return YES;
    id delegate = self.delegate;
    NSTextView *editor = [self _fieldEditorForDelegate];
    id object = [self stringValue];
    NSFormatter *formatter = self.formatter;
    if (formatter && ([self _cellTable] || _cellObject)) {
        id parsed = nil;
        NSString *error = nil;
        if (![formatter getObjectValue:&parsed forString:[self stringValue] errorDescription:&error]) return NO;
        object = parsed;
    }
    if ([delegate respondsToSelector:@selector(control:isValidObject:)] && ![delegate control:self isValidObject:object]) {
        return NO;
    }
    if ([delegate respondsToSelector:@selector(control:textShouldEndEditing:)] &&
        ![delegate control:self textShouldEndEditing:editor]) {
        return NO;
    }
    _endChecked = YES;
    return YES;
}

- (void)_returnPressed {
    NSTableView *table = [self _cellTable];
    /* the table has the focus again (as AppKit's does after Return ends the edit of a cell) */
    if (table && self.window.firstResponder == self) [self.window makeFirstResponder:table];
    /* any other field is edited on: with the whole value again, after the action found the formatter's string */
    if (!table && _sessionOpen) [self _showEditingString];
}

/* the field editor the delegate is given: one for all fields, holding the text of the field (AppKit's is the window's,
   the one text view all its fields are edited in) */
- (NSTextView *)_fieldEditorForDelegate {
    static NSTextView *editor;
    if (!editor) editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    editor.fieldEditor = YES;
    editor.delegate = (id<NSTextDelegate>)self; /* (as AppKit's: the control is the delegate of its field editor) */
    editor.string = [self stringValue];
    return editor;
}

- (BOOL)_delegateDoesCommand:(SEL)command {
    id<NSTextFieldDelegate> delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(control:textView:doCommandBySelector:)]) return NO;
    return [delegate control:self textView:[self _fieldEditorForDelegate] doCommandBySelector:command];
}

- (BOOL)_tableCellKey:(NSInteger)kind {
    NSTableView *table = [self _cellTable];
    if (!table) return kind == 0 ? NO : [self _plainFieldTab:kind];
    /* the delegate has the command first; what it does not handle is the table's (Escape goes up the responder chain
       to it, as in AppKit) */
    SEL command = kind == 0 ? @selector(cancelOperation:) : kind == 1 ? @selector(insertTab:) : @selector(insertBacktab:);
    if ([self _delegateDoesCommand:command]) return YES;
    return [table _cellField:self key:kind];
}

- (void)_forgetEditing {
    _textEditingBegun = NO;
    _sessionOpen = NO;
    _endChecked = NO;
    _pendingMovement = 0;
    [self _takeEditedObject];
    _focusText = [self stringValue];
    [self _forgetTyping];
}

- (void)_revertEditing {
    if (_textEditingBegun && _focusText) [self _setText:_focusText];
    _textEditingBegun = NO; /* AppKit tells of no end of an edit which was cancelled */
    _sessionOpen = NO;
    _endChecked = NO;
    _pendingMovement = 0;
    if (_cellObject && self.formatter) [self _setCellObjectValue:_cellObject];
}

- (void)dealloc {
    if (_typingTarget) [_typingUndoManager removeAllActionsWithTarget:_typingTarget];
    if (_themeObserved) [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_peer && !_drawn) {
        _crb_field_release(_peer, (__bridge void *)self);
    }
}

- (NSString *)stringValue {
    if (_drawn) return _drawnText.string ?: @"";
    if (!_peer) return @"";
    NSString *text = _crb_field_text(_peer, _isLabel);
    return _givenText && [text isEqualToString:_givenShown] ? _givenText : text;
}

/* Gives the toolkit's control a text. The control may make another one of it (one for a single line may drop line breaks,
   GTK's holds 65535 bytes): as long as it has that one the text of the field is still the one which was set, so that an
   edit in which nothing was typed changes nothing. YES: the control had another text. */
- (BOOL)_putText:(NSString *)text {
    BOOL wasSetting = _settingText;
    _settingText = YES;
    BOOL changed = _crb_field_set_text(_peer, NO, text);
    _settingText = wasSetting;
    NSString *shown = _crb_field_text(_peer, NO);
    BOOL other = ![shown isEqualToString:text];
    _givenText = other ? [text copy] : nil;
    _givenShown = other ? shown : nil;
    return changed;
}

/* The field draws its text in one font and colour: an attributed string gives it those of its beginning. A label
   whose string has runs of several fonts or colours draws them all (see the start of this file). */
- (void)setAttributedStringValue:(NSAttributedString *)value {
    /* a label whose text says how it breaks its line (truncating at the tail, say) does that */
    if (_isLabel && value.length) {
        NSParagraphStyle *style = [value attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
        if (style && style.lineBreakMode >= NSLineBreakByClipping && style.lineBreakMode != self.lineBreakMode) {
            self.lineBreakMode = style.lineBreakMode;
        }
    }
    if (_isLabel && _peer && value && (_alwaysDrawn || _cr_has_several_runs(value))) {
        [self _setDrawnText:value];
        return;
    }
    self.stringValue = value.string; /* (a drawn label gets its own peer back) */
    if (!value.length) return;
    NSDictionary *attributes = [value attributesAtIndex:0 effectiveRange:NULL];
    if (attributes[NSFontAttributeName]) self.font = attributes[NSFontAttributeName];
    if (attributes[NSForegroundColorAttributeName]) self.textColor = attributes[NSForegroundColorAttributeName];
}

- (NSAttributedString *)attributedStringValue {
    if (_drawn) return [_drawnText copy];
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    if (self.font) attributes[NSFontAttributeName] = self.font;
    if (self.textColor) attributes[NSForegroundColorAttributeName] = self.textColor;
    return [[NSAttributedString alloc] initWithString:self.stringValue attributes:attributes];
}

/* --- The drawn label --- */

- (BOOL)_isDrawnLabel { return _drawn; }
- (BOOL)_drawnLabelWraps { return _drawn && _labelWraps; }

/* The label shows `text` itself (several runs): a plain view takes the place of the toolkit's label */
- (void)_setDrawnText:(NSAttributedString *)text {
    _drawnText = [text copy];
    if (!_drawn) {
        _drawn = YES;
        [self _replacePeer];
    }
    [self _drawnTextChanged];
}

/* The label is the toolkit's again, with the plain text of what it showed */
- (void)_endDrawn {
    if (!_drawn) return;
    _drawn = NO;
    [self _replacePeer];
    _crb_field_set_text(_peer, YES, _drawnText.string ?: @"");
    _drawnText = nil;
    if (_labelWraps) _crb_label_set_wrap(_peer);
    _crb_label_set_line_break_mode(_peer, self.lineBreakMode);
    _crb_field_set_alignment(_peer, YES, self.alignment);
    if (!self.enabled) _crb_control_set_enabled(_peer, NO);
    if (_onEmphasizedBackground) _crb_field_set_on_emphasized(_peer, YES);
    [self _applyTextColor];
    [self _applyFont];
    [self _invalidateAutoLayout];
    [self setNeedsDisplay:YES];
}

/* A widget of the other kind takes the old one's place; the label stays what it was */
- (void)_replacePeer {
    CRViewPeer old = _peer;
    _peer = [self _createPeer];
    _crb_view_adopt(_peer, (__bridge void *)self);
    if (_hidden) _crb_view_set_visible(_peer, NO);
    if (_registeredDraggedTypes.count > 0) {
        _crb_view_register_drag_types(_peer, (__bridge void *)self, _registeredDraggedTypes);
    }
    if (old) _crb_view_replace_peer(old, _peer, (__bridge void *)self);
    [self _applyToolTipToPeer];
    [self _layerOpacityChanged];
}

/* The text, the font or the look of the drawn label changed: what it asks for and what it shows */
- (void)_drawnTextChanged {
    [self _invalidateAutoLayout];
    if (_peer) _crb_view_queue_layout(_peer);
    [self setNeedsDisplay:YES];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (_drawn) [self setNeedsDisplay:YES]; /* (it is drawn in a dimmed colour) */
}

- (void)_applyFont {
    if (!_drawn) {
        [super _applyFont];
        return;
    }
    [self _drawnTextChanged];
}

- (void)sizeToFit {
    if (!_drawn) return;
    NSSize size = [self intrinsicContentSize];
    [self setFrameSize:NSMakeSize(size.width, size.height)];
}

/* The attributed string as it is drawn: the font and colour of the label where a run has none, the colour of a label
   which is disabled or on an emphasized row, a paragraph style from the label where the string has none */
- (NSAttributedString *)_drawnStyledString {
    NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] initWithAttributedString:_drawnText];
    NSRange all = NSMakeRange(0, styled.length);
    NSFont *font = self.font ?: [NSFont systemFontOfSize:13.0];
    NSColor *base = _onEmphasizedBackground ? [NSColor alternateSelectedControlTextColor]
                                            : (self.textColor ?: [NSColor labelColor]);
    BOOL dim = !self.enabled;
    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    NSMutableArray<NSColor *> *colours = [NSMutableArray array];
    [_drawnText enumerateAttribute:NSForegroundColorAttributeName inRange:all options:0
                        usingBlock:^(id value, NSRange range, BOOL *stop) {
        (void)stop;
        NSColor *colour = _onEmphasizedBackground ? base : (value ?: base);
        if (dim) colour = [colour colorWithAlphaComponent:colour.alphaComponent * 0.5];
        [ranges addObject:[NSValue valueWithRange:range]];
        [colours addObject:colour];
    }];
    for (NSUInteger i = 0; i < ranges.count; i++) {
        [styled addAttribute:NSForegroundColorAttributeName value:colours[i] range:ranges[i].rangeValue];
    }
    [_drawnText enumerateAttribute:NSFontAttributeName inRange:all options:0
                        usingBlock:^(id value, NSRange range, BOOL *stop) {
        (void)stop;
        if (!value) [styled addAttribute:NSFontAttributeName value:font range:range];
    }];
    if (styled.length && ![styled attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL]) {
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.alignment = self.alignment;
        [styled addAttribute:NSParagraphStyleAttributeName value:style range:all];
    }
    return styled;
}

/* How the label breaks lines: a wrapping label wraps (at words, or at characters if it says so), the others cut off
   what does not fit (with an ellipsis when it truncates) like the toolkit's label */
- (NSUInteger)_drawnLineBreakMode {
    NSUInteger mode = self.lineBreakMode;
    if (_labelWraps) return mode == NSLineBreakByCharWrapping ? mode : NSLineBreakByWordWrapping;
    if (mode == NSLineBreakByWordWrapping || mode == NSLineBreakByCharWrapping) return NSLineBreakByClipping;
    return mode;
}

- (_CRTextLayout *)_drawnLayoutForWidth:(CGFloat)width {
    NSInteger lines = self.maximumNumberOfLines;
    return [[_CRTextLayout alloc] initWithAttributedString:[self _drawnStyledString]
                                                     width:width
                                             lineBreakMode:[self _drawnLineBreakMode]
                                                  maxLines:lines > 0 ? (NSUInteger)lines : 0];
}

/* The width of the text of a label whose frame is `frameWidth` wide (the frame has the label padding at both sides) */
- (CGFloat)_drawnRoomForFrameWidth:(CGFloat)frameWidth {
    CGFloat room = frameWidth - 2.0 * _crb_label_padding();
    return room > 1.0 ? room : 1.0;
}

/* A wrapping label wants the width of its text on one line, but at most the preferred maximum layout width; a
   label which wraps can be narrower than that, down to its widest word */
- (void)_drawnMinWidth:(int *)minimum naturalWidth:(int *)natural {
    CGFloat padding = 2.0 * _crb_label_padding();
    CGFloat limit = self.preferredMaxLayoutWidth;
    _CRTextLayout *whole = [self _drawnLayoutForWidth:0.0];
    CGFloat width = whole.size.width;
    if (_labelWraps && limit > 0.0 && width + padding > limit) width = limit - padding;
    int nat = (int)ceil(width + padding);
    int min = nat;
    if (_labelWraps) {
        CGFloat widest = 0.0;
        NSAttributedString *styled = [self _drawnStyledString];
        NSString *string = styled.string;
        NSUInteger start = NSNotFound;
        for (NSUInteger i = 0; i <= string.length; i++) {
            unichar c = i < string.length ? [string characterAtIndex:i] : ' ';
            BOOL space = c == ' ' || c == '\n' || c == '\r' || c == '\t';
            if (!space && start == NSNotFound) start = i;
            if (space && start != NSNotFound) {
                NSAttributedString *word = [styled attributedSubstringFromRange:NSMakeRange(start, i - start)];
                CGFloat w = [[_CRTextLayout alloc] initWithAttributedString:word width:0.0
                                                              lineBreakMode:NSLineBreakByClipping maxLines:0].size.width;
                if (w > widest) widest = w;
                start = NSNotFound;
            }
        }
        min = (int)ceil(widest + padding);
        if (min > nat) min = nat;
    } else if (self.lineBreakMode >= NSLineBreakByTruncatingHead) {
        min = (int)ceil(2.0 * padding + 12.0 < nat ? 2.0 * padding + 12.0 : nat); /* about an ellipsis and a letter */
    }
    if (minimum) *minimum = min;
    if (natural) *natural = nat;
}

/* The height of the label which is `frameWidth` wide */
- (int)_drawnHeightForWidth:(int)frameWidth {
    CGFloat width = _labelWraps ? [self _drawnRoomForFrameWidth:frameWidth] : 0.0;
    CGFloat height = [self _drawnLayoutForWidth:width].size.height;
    return (int)ceil(height);
}

/* The baseline of the first line, from the top of the label, which is `frameWidth` by `frameHeight` */
- (int)_drawnBaselineForWidth:(int)frameWidth height:(int)frameHeight {
    CGFloat width = _labelWraps ? [self _drawnRoomForFrameWidth:frameWidth] : 0.0;
    _CRTextLayout *layout = [self _drawnLayoutForWidth:width];
    if (!layout.lines.count) return -1;
    CGFloat above = floor((frameHeight - layout.size.height) / 2.0);
    return (int)(layout.lines[0].baseline + (above > 0.0 ? above : 0.0) + 0.5);
}

/* The size of the string of a drawn label as it is laid out: wrapped at the preferred maximum layout width of a wrapping
   label */
- (NSSize)_drawnIntrinsicSize {
    int minimum = 0, natural = 0;
    [self _drawnMinWidth:&minimum naturalWidth:&natural];
    return NSMakeSize(natural, [self _drawnHeightForWidth:natural]);
}

/* As AppKit: the size of the text, and no width for a field which can be edited (macOS 27: a label "Hello" 31 x 16, an
   editable field -1 x 24, a bezeled field which cannot be edited 34.5 x 24) */
- (NSSize)intrinsicContentSize {
    if (_drawn) return [self _drawnIntrinsicSize];
    return _CRWidgetIntrinsicSize(self, _editable, NO);
}

/* Layout measures the widget of a field or label itself (see _cr_ctx_measure_leaf), and lays a drawn label out at the
   size of its text */
- (NSSize)_layoutIntrinsicContentSize {
    SEL sel = @selector(intrinsicContentSize);
    if (class_getMethodImplementation(object_getClass(self), sel) != class_getMethodImplementation([NSTextField class], sel)) {
        return [self intrinsicContentSize];
    }
    return _drawn ? [self _drawnIntrinsicSize] : NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (NSSize)fittingSize {
    return _drawn ? [self _drawnIntrinsicSize] : [super fittingSize];
}

/* The size request which the layout code makes of the view is the one of -_drawnMinWidth:naturalWidth:, not this size */
- (NSSize)_sizeRequestIntrinsicContentSize {
    return _drawn ? NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric) : [self _layoutIntrinsicContentSize];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (!_drawn) return;
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    if (!cg) return;
    NSRect bounds = self.bounds;
    CGFloat padding = _crb_label_padding();
    CGFloat room = bounds.size.width - 2.0 * padding;
    if (room <= 0.0) return;
    _CRTextLayout *layout = [self _drawnLayoutForWidth:room];
    /* centred vertically, as the toolkit's label is */
    CGFloat dy = floor((bounds.size.height - layout.size.height) / 2.0);
    if (dy < 0.0) dy = 0.0;
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, NSRectToCGRect(bounds));
    if (CGContextIsFlipped(cg)) {
        CGContextTranslateCTM(cg, bounds.origin.x + padding, bounds.origin.y + dy);
    } else {
        CGContextTranslateCTM(cg, bounds.origin.x + padding, bounds.origin.y + bounds.size.height - dy);
        CGContextScaleCTM(cg, 1.0, -1.0);
    }
    [layout drawAtPoint:NSZeroPoint inContext:cg];
    CGContextRestoreGState(cg);
}

/* --- Expansion tool tips (_CRExpansionToolTip.h) --- */

- (void)setAllowsExpansionToolTips:(BOOL)allows {
    _allowsExpansionToolTips = allows;
    if (allows) _CRExpansionToolTipAddField(self);
}

- (NSFont *)_expansionFont {
    NSFont *font = _drawnText.length ? [_drawnText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : nil;
    return font ?: self.font ?: [NSFont systemFontOfSize:13.0];
}

/* The size of the text when nothing of it is left out */
- (NSSize)_wholeTextSize {
    if (_drawn) return [self _drawnLayoutForWidth:0.0].size;
    NSFont *font = [self _expansionFont];
    CRTextLayoutRef layout = _crb_text_create(NULL, self.stringValue, font.familyName ?: _CRSystemFontFamily(), font.pointSize,
                                              _CRFontTraits(font), CRTextAlignmentLeft, 0);
    NSSize size = _crb_text_size(layout);
    _crb_text_release(layout);
    return size;
}

/* (A field with a frame, and one which is being edited, scrolls its text) */
- (BOOL)_textIsCutOff {
    if (!_peer || _labelWraps || self.stringValue.length == 0) return NO;
    if (!_isLabel && (_bezeled || _bordered || _cellFocused || _sessionOpen)) return NO;
    return [self _wholeTextSize].width > self.bounds.size.width - 2.0 * _crb_label_padding() + 0.5;
}

- (BOOL)_showExpansionToolTip {
    NSSize size = [self _wholeTextSize];
    /* where the text begins; it is centred vertically */
    NSRect rect = NSMakeRect(_crb_label_padding(), (self.bounds.size.height - size.height) / 2.0, size.width, size.height);
    return _crb_expansion_tip_show(_peer, self.stringValue, [self _expansionFont], rect);
}

/* A text which the program sets is the value from then on (during an edit: when that ends) */
- (void)setStringValue:(NSString *)stringValue {
    if (!_sessionOpen) {
        _cellObject = nil;
        _editsObject = NO;
    }
    [self _setText:stringValue];
}

- (void)_setText:(NSString *)stringValue {
    NSString *text = stringValue ?: @"";
    if (!_peer) return;
    if (_alwaysDrawn) {
        [self _setDrawnText:[[NSAttributedString alloc] initWithString:text]];
        [self _widgetSizeChanged];
        return;
    }
    if (_drawn) [self _endDrawn];
    if (_isLabel) {
        _crb_field_set_text(_peer, YES, text);
    } else {
        BOOL changed = [self _putText:text];
        if (changed) [self _forgetTyping]; /* (the program's text ends what the user could undo) */
        _focusText = [NSString stringWithUTF8String:[text UTF8String]]; /* what Escape puts back (no focus event may
                                                                          have come) */
        _lastText = _focusText;
        /* the width of static text follows the text, which GTK does not know about */
        /* (resizing the widget itself, so that every container above it places its views again) */
        if (changed && [self _staticTextWidth] >= 0) _crb_view_queue_layout(_peer);
    }
    [self _widgetSizeChanged];
}

- (void)_postTextNotification:(NSString *)name delegateSelector:(SEL)selector {
    [self _postTextNotification:name userInfo:nil delegateSelector:selector];
}

- (void)_postTextNotification:(NSString *)name userInfo:(NSDictionary *)userInfo delegateSelector:(SEL)selector {
    NSNotification *note = [NSNotification notificationWithName:name object:self userInfo:userInfo];
    id delegate = self.delegate;
    if (delegate && [delegate respondsToSelector:selector]) {
        IMP imp = class_getMethodImplementation(object_getClass(delegate), selector);
        ((void (*)(id, SEL, id))(void *)imp)(delegate, selector, note);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:self];
}

/* Measured on macOS: before the text changes the delegate is asked control:textShouldBeginEditing: (with the field editor
   holding the text as it was); NO keeps the text as it was, and the next change asks again. Then come
   NSControlTextDidBeginEditing and the first NSControlTextDidChange. */
- (BOOL)_mayBeginEditing {
    id delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(control:textShouldBeginEditing:)]) return YES;
    NSTextView *editor = [self _fieldEditorForDelegate];
    editor.string = _lastText ?: _focusText ?: @"";
    return [delegate control:self textShouldBeginEditing:editor];
}

- (void)_beginTextEditing {
    _textEditingBegun = YES;
    [self _postTextNotification:NSControlTextDidBeginEditingNotification
               delegateSelector:@selector(controlTextDidBeginEditing:)];
}

/* The first edit begins editing (NSControlTextDidBeginEditing), each edit changes the text */
- (BOOL)_textChangedByUser {
    if (_settingText || _isLabel) return YES;
    _endChecked = NO; /* the text is another: the delegate has to agree to the end of the edit again */
    _valueSent = NO;
    if (!_textEditingBegun) {
        if (![self _mayBeginEditing]) {
            NSString *before = _lastText ?: _focusText ?: @"";
            if (![[self stringValue] isEqualToString:before]) [self _putText:before];
            return NO;
        }
        [self _beginTextEditing];
    }
    NSString *now = [self stringValue];
    if (!_applyingUndo) [self _registerTypingFrom:_lastText ?: _focusText ?: @"" to:now];
    _lastText = now;
    [self _postTextNotification:NSControlTextDidChangeNotification
               delegateSelector:@selector(controlTextDidChange:)];
    return YES;
}

/* --- Undo ---
   As AppKit's field editor does, the user's changes of the text are registered with the undo manager of the field
   (its window's, or the one its delegate gives): Edit > Undo and Redo (and their keys) undo and redo them, named
   "Typing". Characters typed one after the other, and deleted one after the other, are one step; so are the changes
   of one pass of the run loop (a paste over a selection). The steps go away when the edit ends or the program sets
   the text. An undo puts the text back, selects what it brought back, and is told as a change of the user. */

/* Where two texts differ: the length of what they have in common at the start and at the end (in UTF-16 units, not
   splitting a surrogate pair) */
static void _cr_text_difference(NSString *a, NSString *b, NSUInteger *prefix, NSUInteger *suffix) {
    NSUInteger la = a.length, lb = b.length, p = 0, s = 0;
    while (p < la && p < lb && [a characterAtIndex:p] == [b characterAtIndex:p]) p++;
    if (p > 0 && (p < la || p < lb) && ([a characterAtIndex:p - 1] & 0xFC00) == 0xD800) p--;
    while (s < la - p && s < lb - p && [a characterAtIndex:la - 1 - s] == [b characterAtIndex:lb - 1 - s]) s++;
    if (s > 0 && (s < la - p || s < lb - p) && ([a characterAtIndex:la - s] & 0xFC00) == 0xDC00) s--;
    *prefix = p;
    *suffix = s;
}

- (void)_forgetTyping {
    if (_typingTarget) [_typingUndoManager removeAllActionsWithTarget:_typingTarget];
    _typingUndoManager = nil;
    _typingEnd = NSNotFound;
    _typingPass = NO;
}

/* The next change of the text starts a step of its own */
- (void)_endTypingStep {
    _typingEnd = NSNotFound;
    _typingPass = NO;
}

- (void)_registerTypingFrom:(NSString *)before to:(NSString *)now {
    if (_isLabel || !_editable || [before isEqualToString:now]) return;
    NSUndoManager *um = self.undoManager;
    if (!um || !um.isUndoRegistrationEnabled) return;
    NSUInteger prefix, suffix;
    _cr_text_difference(before, now, &prefix, &suffix);
    NSUInteger removed = before.length - prefix - suffix, inserted = now.length - prefix - suffix;
    BOOL typed = removed == 0 && inserted >= 1 && inserted <= 2, deleted = inserted == 0 && removed >= 1 && removed <= 2;
    BOOL same = um == _typingUndoManager && _typingTarget;
    BOOL goesOn = same && (_typingPass || (_typingEnd != NSNotFound &&
                                           ((typed && prefix == _typingEnd) || (deleted && prefix + removed == _typingEnd))));
    /* a character typed (also over a selection) or one deleted starts typing or goes on with it */
    _typingEnd = (inserted >= 1 && inserted <= 2) ? prefix + inserted : deleted ? prefix : NSNotFound;
    if (goesOn) return;
    if (!_typingTarget) _typingTarget = [[NSObject alloc] init];
    if (_typingUndoManager && _typingUndoManager != um) [_typingUndoManager removeAllActionsWithTarget:_typingTarget];
    _typingUndoManager = um;
    __weak NSTextField *weakSelf = self;
    [um registerUndoWithTarget:_typingTarget handler:^(id target) {
        (void)target;
        [weakSelf _undoTypingTo:before];
    }];
    [um setActionName:_CRLocalized(@"Typing")];
    _typingPass = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTextField *field = weakSelf;
        if (field) field->_typingPass = NO;
    });
}

/* The text is put back (registering the opposite step) */
- (void)_undoTypingTo:(NSString *)text {
    if (!_peer || _isLabel) return;
    NSString *now = [self stringValue];
    NSUndoManager *um = _typingUndoManager ?: self.undoManager;
    __weak NSTextField *weakSelf = self;
    [um registerUndoWithTarget:_typingTarget handler:^(id target) {
        (void)target;
        [weakSelf _undoTypingTo:now];
    }];
    _typingEnd = NSNotFound;
    _typingPass = NO;
    NSUInteger prefix, suffix;
    _cr_text_difference(now, text, &prefix, &suffix);
    [self _putText:text];
    _crb_field_set_selection(_peer, NSMakeRange(prefix, text.length - prefix - suffix));
    /* (a search field has heard of the change from its peer already, and searches) */
    _applyingUndo = YES;
    [self _textChangedByUser];
    _applyingUndo = NO;
}

/* Escape in a field which is not a cell, after the window offered cancelOperation: to the delegate. Measured on macOS:
   the field editor sends cancelOperation: and then cancel: to the delegate (-control:textView:doCommandBySelector:), the
   text stays, nothing ends and no action goes out; what the delegate does not handle goes on up the responder chain. YES:
   used up. (A search field with a text has cleared it before this: -_cancelSearchEditing.) */
- (BOOL)_cancelUserEditing {
    if (_isLabel || !_editable) return NO;
    /* (cancelOperation: was offered to the delegate by the window before the key came here) */
    return [self _delegateDoesCommand:NSSelectorFromString(@"cancel:")];
}

- (BOOL)_cancelSearchEditing {
    return NO;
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
            _crb_field_set_width(_peer, CRFieldWidthShrinkable);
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
    NSFormatter *formatter = self.formatter;
    if (formatter) {
        [self setStringValue:[formatter stringForObjectValue:@(doubleValue)]];
        return;
    }
    [self setStringValue:[NSString stringWithFormat:@"%g", doubleValue]];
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

/* (the Win32 backend reads it when it paints, the GTK ones give the widget the colour) */
- (void)setTextColor:(NSColor *)textColor {
    _textColor = textColor;
    [self _applyTextColor];
    [self setNeedsDisplay:YES];
}

- (void)setAlignment:(NSTextAlignment)alignment {
    [super setAlignment:alignment];
    if (_drawn) {
        [self _drawnTextChanged];
        return;
    }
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

- (void)selectText:(id)sender {
    (void)sender;
    if (_isLabel || !self.window || !(_editable || _selectable)) return;
    if ([self.window makeFirstResponder:self]) [self _selectForEditing];
}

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

+ (Class)_defaultCellClass { return [NSSearchFieldCell class]; }

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        // Like AppKit, a search field uses a search field cell (apps access its cancel/search button cells): +cellClass
        self.placeholderString = _CRLocalized(@"Search");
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
    if (![self _textChangedByUser]) { /* (begin editing, then change; the end comes with the loss of the focus) */
        _searchPending = NO; /* (the delegate took the change back) */
        return;
    }
    if (self.sendsSearchStringImmediately) [self _sendSearchAction];
}

- (void)_searchDelayElapsed {
    if (_searchPending) [self _sendSearchAction];
}

/* As in AppKit (measured): an edit which ends other than by Return sends the search which has not gone out */
- (void)_actionAfterEndOfEdit {
    if (_searchPending) [self _sendSearchAction];
    else [super _actionAfterEndOfEdit];
}

/* Return: the delegate's command first, the end of the edit (movement Return), the search which has not gone out and
   the action itself (a changed text sends two actions on macOS, an unchanged one a single one) */
- (void)_searchReturnPressed {
    if ([self _delegateDoesCommand:@selector(insertNewline:)]) return;
    if (![self _endEditingByReturn]) return;
    if (_searchPending) [self _sendSearchAction];
    [self _sendSearchAction];
    if (_sessionOpen) [self _showEditingString];
}

/* Escape clears the text (measured on macOS): the edit begins if it did not yet, the action goes out, the change is told
   and the action goes out again; the edit goes on. When the delegate refuses the beginning the text is cleared too, with
   one action and no change told. */
- (BOOL)_cancelSearchEditing {
    if (!self.editable || !_peer || ![self stringValue].length) return NO;
    if (!_textEditingBegun && [self _mayBeginEditing]) [self _beginTextEditing];
    _searchPending = NO; /* (the toolkit's delayed search comes at once for an empty text) */
    _settingText = YES;
    _crb_field_set_text(_peer, NO, @"");
    _settingText = NO;
    [self _sendSearchAction];
    if (_textEditingBegun) {
        [self _endTypingStep]; /* (the undo of the clearing is a step of its own) */
        [self _textChangedByUser];
        [self _endTypingStep];
        [self _sendSearchAction];
    } else {
        _lastText = @"";
    }
    return YES;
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
    BOOL _modernListOpen;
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

/* --- The list as a modern menu --- */

/* chosen: the row to begin at, which has the check mark: the item whose text the field shows, else the selected one */
- (NSMenu *)_modernList:(NSMenuItem **)chosen {
    NSMenu *list = [[NSMenu alloc] initWithTitle:@""];
    list.autoenablesItems = NO;
    list.font = self.font;
    NSString *text = self.stringValue;
    NSMenuItem *shown = nil, *selected = nil;
    NSInteger index = 0;
    for (id item in _items) {
        NSMenuItem *row = [list addItemWithTitle:[item description] action:@selector(_modernItemChosen:) keyEquivalent:@""];
        row.target = self;
        row.representedObject = item;
        row.tag = index;
        if (!shown && [row.title isEqualToString:text]) shown = row;
        if (index++ == _selectedIndex) selected = row;
    }
    *chosen = shown ?: selected;
    (*chosen).state = NSControlStateValueOn;
    return list;
}

- (void)_modernListClosed {
    if (!_modernListOpen) return;
    _modernListOpen = NO;
    [self _peerWillDismiss];
}

- (void)_modernItemChosen:(NSMenuItem *)row {
    [self _modernListClosed];
    NSUInteger index = (NSUInteger)row.tag;
    if (index >= _items.count || _items[index] != row.representedObject) { /* (the program has changed the items) */
        for (index = 0; index < _items.count && _items[index] != row.representedObject; index++) {}
    }
    if (index >= _items.count) return; /* (it has gone) */
    if (_peer) _crb_combo_box_select(_peer, (NSInteger)index); /* (the toolkit's own list knows it too) */
    [self _peerChoseItemAtIndex:(NSInteger)index];
}

- (BOOL)_showModernList:(unsigned)button {
    if (!_CRModernMenusInUse()) return NO;
    if (_modernListOpen || [self.window isKindOfClass:[_CRPopupWindow class]]) return YES;
    _modernListOpen = YES;
    [self _peerWillPopUp]; /* (the delegate may fill the list now) */
    NSMenuItem *chosen = nil;
    NSMenu *list = [self _modernList:&chosen];
    if (list.numberOfItems > 0) {
        /* (with a key too no row is chosen when none has the text of the field) */
        _CRModernMenuOpening opening = { CRPopupSideBelow, button, button == 0 && chosen, self.bounds.size.width,
                                         MAX(_numberOfVisibleItems, 0) };
        _CRContextMenuRun(list, ^{ _CRModernMenuRunAtItem(list, self, self.bounds, opening, chosen); });
    }
    [self _modernListClosed];
    return YES;
}

@end
