/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * APEKITTEN STUB (partly): the cells draw nothing and edit nothing, the control does. What a cell says about the
 * control which has it is the control's (one source of truth: a cell never keeps a copy); a cell without a control keeps
 * its settings itself. See docs/STUBS.md.
 */

#import "_CRControls.h"

@implementation NSCell {
    /* what a cell without a control keeps */
    NSFont *_font;
    NSFormatter *_formatter;
    BOOL _usesSingleLineMode;
    BOOL _enabled;
    BOOL _hasEnabled;
    BOOL _editable;
    BOOL _selectable;
    NSTextAlignment _alignment;
    NSString *_stringValue;
    id _objectValue;
    NSUInteger _lineBreakMode;
    NSUInteger _controlSize;
}

@synthesize controlView = _controlView;
@synthesize backgroundStyle = _backgroundStyle;
@synthesize scrollable = _scrollable;
@synthesize wraps = _wraps;
@synthesize sendsActionOnEndEditing = _sendsActionOnEndEditing;
@synthesize truncatesLastVisibleLine = _truncatesLastVisibleLine;
@synthesize accessibilityLabel = _accessibilityLabel;
@synthesize accessibilityElement = _accessibilityElement;

/* The control, if the cell has one */
- (NSControl *)_control {
    NSView *view = _controlView;
    return [view isKindOfClass:[NSControl class]] ? (NSControl *)view : nil;
}

/* A cell of no control, with what this one says now (the settings of its control, if it has one), as in AppKit */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSCell *copy = [[[self class] alloc] init];
    copy->_backgroundStyle = _backgroundStyle;
    copy->_scrollable = _scrollable;
    copy->_wraps = _wraps;
    copy->_sendsActionOnEndEditing = _sendsActionOnEndEditing;
    copy->_truncatesLastVisibleLine = _truncatesLastVisibleLine;
    copy->_accessibilityLabel = [_accessibilityLabel copy];
    copy->_accessibilityElement = _accessibilityElement;
    copy->_font = self.font;
    copy->_formatter = self.formatter;
    copy->_usesSingleLineMode = self.usesSingleLineMode;
    copy->_enabled = self.enabled;
    copy->_hasEnabled = YES;
    copy->_editable = self.editable;
    copy->_selectable = self.selectable;
    copy->_alignment = self.alignment;
    copy->_lineBreakMode = self.lineBreakMode;
    copy->_controlSize = self.controlSize;
    if ([self _control]) {
        copy->_stringValue = [self.stringValue copy];
        id object = self.objectValue;
        copy->_objectValue = [object isKindOfClass:[NSString class]] ? nil : object;
    } else {
        copy->_stringValue = _stringValue;
        copy->_objectValue = _objectValue;
    }
    return copy;
}

- (void)_attachToControl:(NSControl *)control {
    if (!control) return;
    /* what the cell was given before it had a control is the control's from now on */
    if (_font) control.font = _font;
    if (_formatter) control.formatter = _formatter;
    _controlView = control;
}

- (NSFont *)font {
    NSControl *control = [self _control];
    return control ? control.font : _font;
}

- (void)setFont:(NSFont *)font {
    NSControl *control = [self _control];
    if (control) control.font = font; else _font = font;
}

- (NSFormatter *)formatter {
    NSControl *control = [self _control];
    return control ? control.formatter : _formatter;
}

- (void)setFormatter:(NSFormatter *)formatter {
    NSControl *control = [self _control];
    if (control) control.formatter = formatter; else _formatter = formatter;
}

- (BOOL)usesSingleLineMode {
    NSControl *control = [self _control];
    return [control respondsToSelector:@selector(usesSingleLineMode)] ? [(NSTextField *)control usesSingleLineMode] : _usesSingleLineMode;
}

- (void)setUsesSingleLineMode:(BOOL)usesSingleLineMode {
    NSControl *control = [self _control];
    if ([control respondsToSelector:@selector(setUsesSingleLineMode:)]) [(NSTextField *)control setUsesSingleLineMode:usesSingleLineMode];
    else _usesSingleLineMode = usesSingleLineMode;
}

- (BOOL)isEnabled {
    NSControl *control = [self _control];
    return control ? control.enabled : (_hasEnabled ? _enabled : YES);
}

- (void)setEnabled:(BOOL)enabled {
    NSControl *control = [self _control];
    if (control) control.enabled = enabled; else { _enabled = enabled; _hasEnabled = YES; }
}

- (BOOL)isEditable {
    NSControl *control = [self _control];
    return [control respondsToSelector:@selector(isEditable)] ? [(NSTextField *)control isEditable] : _editable;
}

- (void)setEditable:(BOOL)editable {
    NSControl *control = [self _control];
    if ([control respondsToSelector:@selector(setEditable:)]) [(NSTextField *)control setEditable:editable];
    else _editable = editable;
}

- (BOOL)isSelectable {
    NSControl *control = [self _control];
    return [control respondsToSelector:@selector(isSelectable)] ? [(NSTextField *)control isSelectable] : _selectable;
}

- (void)setSelectable:(BOOL)selectable {
    NSControl *control = [self _control];
    if ([control respondsToSelector:@selector(setSelectable:)]) [(NSTextField *)control setSelectable:selectable];
    else _selectable = selectable;
}

- (NSTextAlignment)alignment {
    NSControl *control = [self _control];
    return control ? control.alignment : _alignment;
}

- (void)setAlignment:(NSTextAlignment)alignment {
    NSControl *control = [self _control];
    if (control) control.alignment = alignment; else _alignment = alignment;
}

- (NSUInteger)lineBreakMode {
    NSControl *control = [self _control];
    return control ? control.lineBreakMode : _lineBreakMode;
}

- (void)setLineBreakMode:(NSUInteger)lineBreakMode {
    NSControl *control = [self _control];
    if (control) control.lineBreakMode = lineBreakMode; else _lineBreakMode = lineBreakMode;
}

- (NSUInteger)controlSize {
    NSControl *control = [self _control];
    return control ? control.controlSize : _controlSize;
}

- (void)setControlSize:(NSUInteger)controlSize {
    NSControl *control = [self _control];
    if (control) control.controlSize = controlSize; else _controlSize = controlSize;
}

- (NSString *)stringValue {
    NSControl *control = [self _control];
    return control ? control.stringValue : (_stringValue ?: @"");
}

- (void)setStringValue:(NSString *)stringValue {
    NSControl *control = [self _control];
    if (control) {
        control.stringValue = stringValue;
    } else {
        _stringValue = [stringValue copy];
        _objectValue = nil;
    }
}

/* The value the string stands for: what the formatter of a table cell holds, else the string */
- (id)objectValue {
    NSControl *control = [self _control];
    if (!control) return _objectValue ?: _stringValue;
    if ([control isKindOfClass:[NSTextField class]] && ((NSTextField *)control)->_cellObject) {
        return ((NSTextField *)control)->_cellObject;
    }
    return control.stringValue;
}

- (void)setObjectValue:(id)objectValue {
    NSControl *control = [self _control];
    if (!control) {
        _objectValue = [objectValue copy];
        _stringValue = nil;
        return;
    }
    if (control.formatter && [control isKindOfClass:[NSTextField class]]) {
        [(NSTextField *)control _setCellObjectValue:objectValue];
    } else if ([objectValue isKindOfClass:[NSString class]]) {
        control.stringValue = objectValue;
    } else {
        control.stringValue = objectValue ? [objectValue description] : @"";
    }
}

@end

@implementation NSActionCell {
    id __weak _target;
    SEL _action;
}

@synthesize tag = _tag;

- (id)copyWithZone:(NSZone *)zone {
    NSActionCell *copy = [super copyWithZone:zone];
    copy->_target = self.target;
    copy->_action = self.action;
    copy->_tag = _tag;
    return copy;
}

/* APEKITTEN STUB: the target and action of the control of the cell, else its own */
- (id)target {
    NSControl *control = [self _control];
    return control ? control.target : _target;
}

- (void)setTarget:(id)target {
    NSControl *control = [self _control];
    if (control) control.target = target; else _target = target;
}

- (SEL)action {
    NSControl *control = [self _control];
    return control ? control.action : _action;
}

- (void)setAction:(SEL)action {
    NSControl *control = [self _control];
    if (control) control.action = action; else _action = action;
}

@end

@implementation NSTextFieldCell {
    NSColor *_backgroundColor;
    BOOL _drawsBackground;
    NSColor *_textColor;
    BOOL _textColorSet; /* (until it is set, the cell's colour is AppKit's default, controlTextColor) */
    NSString *_placeholderString;
}

@synthesize placeholderAttributedString = _placeholderAttributedString;
@synthesize bezelStyle = _bezelStyle;

- (instancetype)init {
    return [self initTextCell:@""];
}

- (instancetype)initTextCell:(NSString *)string {
    self = [super init];
    if (self) {
        [self setStringValue:string ?: @""];
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    NSTextFieldCell *copy = [super copyWithZone:zone];
    copy->_backgroundColor = self.backgroundColor;
    copy->_drawsBackground = self.drawsBackground;
    if (_textColorSet || [self _field]) copy.textColor = self.textColor;
    copy->_placeholderString = [self.placeholderString copy];
    copy->_placeholderAttributedString = [_placeholderAttributedString copy];
    copy->_bezelStyle = _bezelStyle;
    return copy;
}

/* The text field settings of the cell are the field's (a cell of no field keeps its own) */
- (NSTextField *)_field {
    NSControl *control = [self _control];
    return [control isKindOfClass:[NSTextField class]] ? (NSTextField *)control : nil;
}

- (NSColor *)backgroundColor {
    NSTextField *field = [self _field];
    return field ? field.backgroundColor : _backgroundColor;
}

- (void)setBackgroundColor:(NSColor *)backgroundColor {
    NSTextField *field = [self _field];
    if (field) field.backgroundColor = backgroundColor; else _backgroundColor = backgroundColor;
}

- (BOOL)drawsBackground {
    NSTextField *field = [self _field];
    return field ? field.drawsBackground : _drawsBackground;
}

- (void)setDrawsBackground:(BOOL)drawsBackground {
    NSTextField *field = [self _field];
    if (field) field.drawsBackground = drawsBackground; else _drawsBackground = drawsBackground;
}

- (NSColor *)textColor {
    NSTextField *field = [self _field];
    if (field) return field.textColor;
    return _textColorSet ? _textColor : NSColor.controlTextColor;
}

- (void)setTextColor:(NSColor *)textColor {
    NSTextField *field = [self _field];
    if (field) {
        field.textColor = textColor;
    } else {
        _textColor = textColor;
        _textColorSet = YES;
    }
}

- (NSString *)placeholderString {
    NSTextField *field = [self _field];
    return field ? field.placeholderString : _placeholderString;
}

- (void)setPlaceholderString:(NSString *)placeholderString {
    NSTextField *field = [self _field];
    if (field) field.placeholderString = placeholderString; else _placeholderString = [placeholderString copy];
}

- (void)_attachToControl:(NSControl *)control {
    NSColor *background = _backgroundColor, *color = _textColor;
    BOOL colorSet = _textColorSet;
    NSString *placeholder = _placeholderString;
    [super _attachToControl:control];
    if (![control isKindOfClass:[NSTextField class]]) return;
    NSTextField *field = (NSTextField *)control;
    if (background) field.backgroundColor = background;
    if (colorSet) field.textColor = color; /* (a cell whose colour was never set leaves the field's) */
    if (placeholder) field.placeholderString = placeholder;
}

/* APEKITTEN STUB: the attributes of the field editor are not set */
- (NSText *)setUpFieldEditorAttributes:(NSText *)textObj {
    return textObj;
}

@end

@implementation NSSearchFieldCell

- (id)copyWithZone:(NSZone *)zone {
    NSSearchFieldCell *copy = [super copyWithZone:zone];
    copy->_cancelButtonCell = [_cancelButtonCell copy];
    return copy;
}

@end
