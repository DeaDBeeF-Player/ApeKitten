/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* NSButton: push buttons, check boxes, radio buttons */

#import "_CRControls.h"
#import <objc/runtime.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

@interface NSButton () {
@public
    BOOL _isCheckbox;
    BOOL _isRadio;        /* a checkbox of the type NSButtonTypeRadio: exclusive with the radio buttons of its group */
    BOOL _radioGrouped;   /* it was put into the group of another radio button */
    BOOL _themeObserved;  /* a theme change builds the picture again */
    NSString *_title;
    NSImage *_image;
    NSControlStateValue _state;
}
@end

@implementation NSButton

- (void)_peerClicked {
    id target = self.target;
    SEL action = self.action;
    if (!target && action) {
        [NSApp sendAction:action to:nil from:self]; /* no target: whoever in the responder chain answers */
        return;
    }
    [self _performPeerAction];
}

- (void)performClick:(id)sender {
    (void)sender;
    _crb_button_perform_click(_peer);
}

/* The circular bezel is a round button (sized by the program's constraints) */
- (void)setBezelStyle:(NSUInteger)bezelStyle {
    _bezelStyle = bezelStyle;
    if (!_peer) return;
    _crb_button_set_circular(_peer, bezelStyle == NSBezelStyleCircular || bezelStyle == NSBezelStyleHelpButton);
    if (bezelStyle == NSBezelStyleHelpButton) {
        /* the help button is a round button with a question mark, whatever its (empty) title is */
        _crb_view_set_size_request(_peer, 24, 24);
        if (!_image && !_isCheckbox) _crb_button_set_label(_peer, @"?");
    }
}

+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.title = title;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)buttonWithImage:(NSImage *)image target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.image = image;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)buttonWithTitle:(NSString *)title image:(NSImage *)image target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.title = title;
    b.image = image;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *b = [[self alloc] _initAsCheckbox];
    b.title = title;
    b.target = target;
    b.action = action;
    return b;
}

+ (instancetype)radioButtonWithTitle:(NSString *)title target:(id)target action:(SEL)action {
    NSButton *b = [self alloc];
    b->_isRadio = YES; /* before the widget is made */
    b = [b _initAsCheckbox];
    b.title = title;
    b.target = target;
    b.action = action;
    return b;
}

/* The radio buttons of one superview which have the same action and target are exclusive: selecting one switches the
   others off (AppKit). The peers do that with a group (_crb_radio_join); the group follows the superview, the action
   and the target, which are known only after the button is made. */
- (void)_updateRadioGroup {
    if (!_isRadio || !_peer) return;
    NSButton *leader = nil;
    if (_superview && self.action) {
        for (NSView *o in _superview->_subviews) {
            if (o == self || ![o isKindOfClass:[NSButton class]]) continue;
            NSButton *b = (NSButton *)o;
            if (b->_isRadio && b->_peer && sel_isEqual(b.action, self.action) && b.target == self.target) {
                leader = b;
                break;
            }
        }
    }
    if (!leader && !_radioGrouped) return;
    _crb_radio_join(_peer, leader ? leader->_peer : NULL);
    _radioGrouped = (leader != nil);
}

- (void)_setSuperview:(NSView *)sv {
    [super _setSuperview:sv];
    [self _updateRadioGroup];
}

- (void)removeFromSuperview {
    [super removeFromSuperview];
    [self _updateRadioGroup];
}

- (void)setTarget:(id)target {
    [super setTarget:target];
    [self _updateRadioGroup];
}

- (void)setAction:(SEL)action {
    [super setAction:action];
    [self _updateRadioGroup];
}

- (instancetype)_initAsCheckbox {
    _isCheckbox = YES;
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.enabled = YES;
        _state = NSControlStateValueOff;
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.enabled = YES;
        _state = NSControlStateValueOff;
        _bordered = YES;
        /* AppKit's: a push button keeps its height */
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                         forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}

- (void)setBordered:(BOOL)bordered {
    _bordered = bordered;
    if (_peer && !_isCheckbox) {
        _crb_button_set_framed(_peer, bordered);
    }
}

- (void)setKeyEquivalent:(NSString *)keyEquivalent {
    _keyEquivalent = [keyEquivalent copy];
    if (_peer && !_isCheckbox) {
        _crb_button_set_default(_peer, [_keyEquivalent isEqualToString:@"\r"]);
    }
}

- (CRViewPeer)_createPeer {
    if (_isCheckbox) {
        return _crb_check_create((__bridge void *)self, _isRadio);
    }
    return _crb_button_create((__bridge void *)self);
}

- (void)setButtonType:(NSButtonType)type {
    BOOL radio = (type == NSButtonTypeRadio);
    if ((type == NSButtonTypeSwitch || radio) && (!_isCheckbox || _isRadio != radio)) {
        _state = [self state]; /* what the old widget shows */
        [self setContentHuggingPriority:NSLayoutPriorityDefaultLow
                         forOrientation:NSLayoutConstraintOrientationVertical];
        _isCheckbox = YES;
        _isRadio = radio;
        _radioGrouped = NO;
        [self _replacePeer];
    }
}

/* A widget of the other kind takes the old one's place. The button stays what it was: nothing is sent. */
- (void)_replacePeer {
    NSWindow *window = self.window;
    BOOL focused = window && window.firstResponder == self;
    CRViewPeer old = _peer;
    _peer = [self _createPeer];
    _crb_view_adopt(_peer, (__bridge void *)self);
    if (_title) {
        _crb_check_set_title(_peer, _title);
    }
    _crb_check_set_on(_peer, _isRadio, _state == NSControlStateValueOn, NO);
    _crb_control_set_enabled(_peer, self.isEnabled);
    [self _applyFont];
    if (_hidden) {
        _crb_view_set_visible(_peer, NO);
    }
    if (_registeredDraggedTypes.count > 0) {
        _crb_view_register_drag_types(_peer, (__bridge void *)self, _registeredDraggedTypes);
    }
    if (old) {
        _crb_view_replace_peer(old, _peer, (__bridge void *)self);
    }
    [self _updateRadioGroup];
    if (focused) {
        [window makeFirstResponder:self];
        _crb_view_grab_focus(_peer);
    }
    [self _invalidateAutoLayout];
}

- (NSString *)title { return _title ? _title : @""; }
- (void)setTitle:(NSString *)title {
    _title = [title copy];
    NSString *shown = _title ?: @"";
    if (!_peer) return;
    if (_isCheckbox) {
        _crb_check_set_title(_peer, shown);
    } else if (_image) {
        [self _updateImageContent];
    } else {
        _crb_button_set_label(_peer, (_bezelStyle == NSBezelStyleHelpButton && shown.length == 0) ? @"?" : shown);
    }
}

/* A push button with a picture shows it, with the title next to it when there is one */
- (void)_updateImageContent {
    if (!_peer || _isCheckbox) return;
    _crb_button_set_content(_peer, _image, _title);
}

- (NSControlStateValue)state {
    if (_peer && _isCheckbox) {
        return _crb_check_is_on(_peer)
            ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return _state;
}

- (void)setState:(NSControlStateValue)state {
    _state = state;
    if (_peer && _isCheckbox) {
        _crb_check_set_on(_peer, _isRadio, state == NSControlStateValueOn, NO);
    }
}

- (NSImage *)image { return _image; }
- (void)setImage:(NSImage *)image {
    _image = image;
    [self _updateImageContent];
    /* the picture widget holds a copy of the pixels: a theme change builds it again */
    if (image && _peer && !_themeObserved) {
        _themeObserved = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_themeChanged)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
}

- (void)_themeChanged {
    if (_image) [self _updateImageContent];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
