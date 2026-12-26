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
    BOOL _huggingSetH;    /* the program set the hugging priority: the bezel no longer changes it */
    BOOL _huggingSetV;
    NSString *_title;
    NSImage *_image;
    NSImage *_alternateImage;
    BOOL _showsPicture;   /* a check box or radio button which got a picture of the program (it stays so when the picture is
                             removed): its peer is a push button without a frame which shows the picture and the title, and
                             the button keeps the state itself */
    BOOL _pushes;         /* it got a push type: the picture does not follow the state, a radio button is not exclusive */
    BOOL _looksOn;        /* a push button of the types which look pressed while they are on */
    BOOL _toggles;        /* a push button of the type NSButtonTypeToggle: shows the alternate image while it is not off */
    /* Off, on or mixed. A mixed state is kept while mixed states are not allowed, and is on for the program and on the
       screen. (The peer knows when a radio button was switched off by another one of its group: see -_keptState) */
    NSControlStateValue _state;
}
@end

@implementation NSButton

- (void)_peerClicked {
    /* A push button changes its state too, as on macOS. A radio button which shows its mark can only be switched on by a
       click; with a picture or a push type it is not exclusive there, and a click switches it off */
    if (_isRadio && !_showsPicture && !_pushes) {
        _state = NSControlStateValueOn;
        _crb_check_set_mixed(_peer, NO);
        [self _switchOffMixedOfGroup];
    } else {
        /* (the peer of a check box has changed already, _state is the one before the click) */
        NSControlStateValue before = _state < 0 && !_allowsMixedState ? NSControlStateValueOn : _state;
        self.state = before == NSControlStateValueOn ? NSControlStateValueOff
                   : before == NSControlStateValueOff && _allowsMixedState ? NSControlStateValueMixed : NSControlStateValueOn;
    }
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

/* AppKit's default hugging (measured on macOS): a push button keeps its height (250 across, 750 down); a bordered help
   or circular button keeps its size (750 both ways), so a constraint of low priority does not stretch the circle. A
   priority the program set stays. */
- (void)_applyDefaultHugging {
    BOOL round = !_isCheckbox && _bordered &&
                 (_bezelStyle == NSBezelStyleHelpButton || _bezelStyle == NSBezelStyleCircular);
    if (!_huggingSetH) {
        [super setContentHuggingPriority:round ? NSLayoutPriorityDefaultHigh : NSLayoutPriorityDefaultLow
                          forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    if (!_huggingSetV) {
        [super setContentHuggingPriority:(round || !_isCheckbox) ? NSLayoutPriorityDefaultHigh : NSLayoutPriorityDefaultLow
                          forOrientation:NSLayoutConstraintOrientationVertical];
    }
}

- (void)setContentHuggingPriority:(NSLayoutPriority)priority forOrientation:(NSLayoutConstraintOrientation)orientation {
    if (orientation == NSLayoutConstraintOrientationHorizontal) {
        _huggingSetH = YES;
    } else {
        _huggingSetV = YES;
    }
    [super setContentHuggingPriority:priority forOrientation:orientation];
}

/* The circular bezel is a round button (sized by the program's constraints) */
- (void)setBezelStyle:(NSUInteger)bezelStyle {
    _bezelStyle = bezelStyle;
    [self _applyDefaultHugging];
    if (!_peer) return;
    [self _applyOnLook];
    _crb_button_set_circular(_peer, bezelStyle == NSBezelStyleCircular || bezelStyle == NSBezelStyleHelpButton);
    if (bezelStyle == NSBezelStyleHelpButton) {
        /* the help button is a round button with a question mark, whatever its (empty) title is */
        _crb_view_set_size_request(_peer, 24, 24);
        if (!_image && !_isCheckbox) _crb_button_set_label(_peer, @"?");
    }
    if (_toggles && _alternateImage) [self _updateImageContent]; /* (a help button does not show it) */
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
    if (!_isRadio || !_peer || _showsPicture || _pushes) return;
    NSButton *leader = nil;
    if (_superview && self.action) {
        for (NSView *o in _superview->_subviews) {
            if (o == self || ![o isKindOfClass:[NSButton class]]) continue;
            NSButton *b = (NSButton *)o;
            if (b->_showsPicture || b->_pushes) continue;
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

/* (one with a picture or a push type is a push button for the user) */
- (BOOL)_changesWithArrowKeys {
    return _isRadio && !_showsPicture && !_pushes;
}

/* A radio button in the mixed state is off for the group of the peers: the one which is switched on takes that state from it */
- (void)_switchOffMixedOfGroup {
    if (!_superview || !self.action) return;
    for (NSView *o in _superview->_subviews) {
        if (o == self || ![o isKindOfClass:[NSButton class]]) continue;
        NSButton *b = (NSButton *)o;
        if (!b->_isRadio || b->_showsPicture || b->_pushes || b->_state >= 0) continue;
        if (sel_isEqual(b.action, self.action) && b.target == self.target) b.state = NSControlStateValueOff;
    }
}

- (void)_moveToSuperview:(NSView *)sv leaves:(BOOL)leaves arrives:(BOOL)arrives {
    [super _moveToSuperview:sv leaves:leaves arrives:arrives];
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
        [self _applyDefaultHugging];
    }
    return self;
}

- (void)setBordered:(BOOL)bordered {
    _bordered = bordered;
    [self _applyDefaultHugging];
    if (_peer && !_isCheckbox) {
        _crb_button_set_framed(_peer, bordered);
        [self _applyOnLook];
        if (_toggles && _alternateImage) [self _updateImageContent];
    }
}

/* A push button of the types PushOnPushOff and OnOff looks pressed while its state is not off; one without a border and a
   help button do not (measured on macOS) */
- (void)_applyOnLook {
    if (!_peer || _isCheckbox) return;
    _crb_button_set_on(_peer, _looksOn && _state != NSControlStateValueOff && _bordered && _bezelStyle != NSBezelStyleHelpButton);
}

- (void)setKeyEquivalent:(NSString *)keyEquivalent {
    _keyEquivalent = [keyEquivalent copy];
    if (_peer && !_isCheckbox) {
        _crb_button_set_default(_peer, [_keyEquivalent isEqualToString:@"\r"]);
    }
}

- (BOOL)isFlipped { return YES; }

- (CRViewPeer)_createPeer {
    if (_isCheckbox && !_showsPicture) {
        return _crb_check_create((__bridge void *)self, _isRadio);
    }
    return _crb_button_create((__bridge void *)self);
}

/* Only a push button becomes a check box or a radio button: on macOS one of these keeps its mark when it gets the type of
   the other, and with it all it does (a check box stays out of the group of the radio buttons, a radio button stays in
   it). One which gets a push type looks and is clicked as before; it differs in that a picture of the program no longer
   follows the state, and that a radio button is no longer exclusive. NSButtonTypeToggle keeps both, and the types of
   check boxes and radio buttons bring both back. */
- (void)setButtonType:(NSButtonType)type {
    BOOL marked = type == NSButtonTypeSwitch || type == NSButtonTypeRadio;
    if (marked && !_isCheckbox) {
        [super setContentHuggingPriority:NSLayoutPriorityDefaultLow
                          forOrientation:NSLayoutConstraintOrientationVertical];
        _isCheckbox = YES;
        [self _applyDefaultHugging];
        _isRadio = type == NSButtonTypeRadio;
        _showsPicture = _image || _alternateImage;
        [self _replacePeer];
        return;
    }
    if (!_isCheckbox) {
        _looksOn = type == NSButtonTypePushOnPushOff || type == NSButtonTypeOnOff;
        [self _applyOnLook];
        BOOL toggles = type == NSButtonTypeToggle;
        if (_toggles != toggles) {
            _toggles = toggles;
            if (_alternateImage) [self _imagesChanged];
        }
        return;
    }
    BOOL pushes = !marked && type != NSButtonTypeToggle;
    if (_pushes == pushes) return;
    _state = [self _keptState];
    _pushes = pushes;
    if (_showsPicture) {
        [self _updateImageContent];
    } else if (_isRadio) {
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
    _radioGrouped = NO; /* (the old peer was) */
    if (_showsPicture) {
        _crb_button_set_picture_mark(_peer);
        [self _updateImageContent];
    } else {
        if (_title) {
            _crb_check_set_title(_peer, _title, _imagePosition != NSImageOnly);
        }
        if (_isRadio && _pushes) _crb_radio_set_toggles(_peer);
        [self _applyMark];
    }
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
    [self _applyToolTipToPeer];
    [self _layerOpacityChanged];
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
    if (_isCheckbox && !_showsPicture) {
        _crb_check_set_title(_peer, shown, _imagePosition != NSImageOnly);
    } else if (_showsPicture || [self _pictureForState]) {
        [self _updateImageContent];
    } else {
        _crb_button_set_label(_peer, (_bezelStyle == NSBezelStyleHelpButton && shown.length == 0) ? @"?" : shown);
    }
    [self _widgetSizeChanged];
}

- (void)setImagePosition:(NSUInteger)imagePosition {
    BOOL changed = (imagePosition == NSImageOnly) != (_imagePosition == NSImageOnly);
    _imagePosition = imagePosition;
    if (!changed || !_peer || !_isCheckbox || _showsPicture) return;
    _crb_check_set_title(_peer, _title ?: @"", imagePosition != NSImageOnly);
    [self _widgetSizeChanged];
}

- (void)highlight:(BOOL)flag {
    if (_peer) _crb_button_set_highlighted(_peer, flag);
}

/* The picture which shows. That of a check box or radio button and of a push button which toggles is the alternate one
   when it is not off, if there is one. Room is left where there is only a picture for the other state (but not in a push
   button with a border, measured on macOS); nil when there is none any more. */
- (NSImage *)_pictureForState {
    BOOL alternates = _isCheckbox ? !_pushes : _toggles && _bezelStyle != NSBezelStyleHelpButton;
    if (_alternateImage && _state != NSControlStateValueOff && alternates) return _alternateImage;
    if (_image || !_alternateImage || (!_isCheckbox && (_bordered || !alternates))) return _image;
    NSImage *room = [[NSImage alloc] initWithSize:_alternateImage.size];
    [room lockFocus];
    [room unlockFocus];
    return room;
}

/* A push button with a picture shows it, with the title next to it when there is one */
- (void)_updateImageContent {
    if (!_peer || (_isCheckbox && !_showsPicture)) return;
    NSImage *picture = [self _pictureForState];
    BOOL question = !picture && !_isCheckbox && _bezelStyle == NSBezelStyleHelpButton && _title.length == 0;
    _crb_button_set_content(_peer, picture, question ? @"?" : _title);
}

/* The pictures of a check box or radio button take the place of its mark, for good: without them it is only the title, as on
   macOS. (One which has its mark keeps it when it is told to have no picture) */
- (void)_imagesChanged {
    if (_peer && _isCheckbox && !_showsPicture && (_image || _alternateImage)) {
        _state = [self _keptState];
        _showsPicture = YES;
        [self _replacePeer];
    } else {
        [self _updateImageContent];
    }
    [self _widgetSizeChanged];
    /* the picture widget holds a copy of the pixels: a theme change builds it again */
    if ((_image || _alternateImage) && _peer && !_themeObserved) {
        _themeObserved = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_themeChanged)
                                                     name:@"NSSystemColorsDidChangeNotification" object:nil];
    }
}

/* _state, but off for a radio button which another one of its group has switched off. A mixed state is off in the peer while
   mixed states are allowed, and on while they are not. */
- (NSControlStateValue)_keptState {
    if (!_peer || !_isRadio || _showsPicture || _crb_check_is_on(_peer)) return _state;
    return _state < 0 && _allowsMixedState ? _state : NSControlStateValueOff;
}

- (NSControlStateValue)state {
    NSControlStateValue state = [self _keptState];
    return state < 0 && !_allowsMixedState ? NSControlStateValueOn : state;
}

/* Any positive value is on, any negative one mixed (measured on macOS) */
- (void)setState:(NSControlStateValue)state {
    state = state > 0 ? NSControlStateValueOn : state < 0 ? NSControlStateValueMixed : NSControlStateValueOff;
    BOOL changed = (state != NSControlStateValueOff) != (_state != NSControlStateValueOff);
    _state = state;
    if (_showsPicture) {
        if (changed && _alternateImage && !_pushes) [self _updateImageContent];
    } else if (_isCheckbox) {
        [self _applyMark];
        if (_isRadio && !_pushes && state == NSControlStateValueOn) [self _switchOffMixedOfGroup];
    } else if (changed) {
        [self _applyOnLook];
        if (_toggles && _alternateImage) {
            [self _updateImageContent];
            [self _widgetSizeChanged];
        }
    }
}

/* The value of a button is its state, as in AppKit (measured on macOS): 0, 1 or -1 as a number of any kind and as a
   text. A number is cut to an integer first; of the texts only "" and "0" are off, and "-1" is mixed where that is
   allowed. */
- (double)doubleValue { return (double)self.state; }

- (void)setDoubleValue:(double)doubleValue {
    self.state = doubleValue >= 1.0 ? NSControlStateValueOn : doubleValue <= -1.0 ? NSControlStateValueMixed : NSControlStateValueOff;
}

- (NSString *)stringValue { return [NSString stringWithFormat:@"%d", (int)self.state]; }

- (void)setStringValue:(NSString *)stringValue {
    if (stringValue.length == 0 || [stringValue isEqualToString:@"0"]) {
        self.state = NSControlStateValueOff;
    } else {
        self.state = _allowsMixedState && [stringValue isEqualToString:@"-1"] ? NSControlStateValueMixed : NSControlStateValueOn;
    }
}

/* The peer shows the state. It is not told what it shows already: after a click it has changed by itself. */
- (void)_applyMark {
    if (!_peer) return;
    BOOL mixed = _state < 0 && _allowsMixedState;
    BOOL on = _state != NSControlStateValueOff && !mixed;
    if (_crb_check_is_on(_peer) != on) _crb_check_set_on(_peer, _isRadio, on, NO);
    _crb_check_set_mixed(_peer, mixed);
}

- (void)setAllowsMixedState:(BOOL)allows {
    if (allows == _allowsMixedState) return;
    _state = [self _keptState];
    _allowsMixedState = allows;
    if (_isCheckbox && !_showsPicture && _state < 0) [self _applyMark];
}

/* The picture of the mark of a check box or radio button, for a program which asks for it: the peer draws its own. One
   object for all buttons, as in AppKit. */
static NSImage *_cr_mark_image(BOOL radio, BOOL on) {
    static NSImage *marks[4];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (int i = 0; i < 4; i++) {
            BOOL round = i >= 2, filled = i % 2;
            marks[i] = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                (void)rect;
                NSRect box = NSMakeRect(2.5, 2.5, 13, 13);
                NSBezierPath *path = round ? [NSBezierPath bezierPathWithOvalInRect:box]
                                           : [NSBezierPath bezierPathWithRoundedRect:box xRadius:3 yRadius:3];
                if (!filled) {
                    [[NSColor secondaryLabelColor] setStroke];
                    [path stroke];
                    return YES;
                }
                [[NSColor controlAccentColor] setFill];
                [path fill];
                [[NSColor whiteColor] set];
                if (round) {
                    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.5, 6.5, 5, 5)] fill];
                } else {
                    NSBezierPath *tick = [NSBezierPath bezierPath];
                    tick.lineWidth = 2;
                    [tick moveToPoint:NSMakePoint(5.5, 9)];
                    [tick lineToPoint:NSMakePoint(8, 6.5)];
                    [tick lineToPoint:NSMakePoint(12.5, 12)];
                    [tick stroke];
                }
                return YES;
            }];
        }
    });
    return marks[(radio ? 2 : 0) + (on ? 1 : 0)];
}

- (NSImage *)image {
    return _isCheckbox && !_showsPicture ? _cr_mark_image(_isRadio, NO) : _image;
}
- (void)setImage:(NSImage *)image {
    _image = image;
    [self _imagesChanged];
}

- (NSImage *)alternateImage {
    return _isCheckbox && !_showsPicture ? _cr_mark_image(_isRadio, YES) : _alternateImage;
}
- (void)setAlternateImage:(NSImage *)alternateImage {
    _alternateImage = alternateImage;
    if (_isCheckbox || _toggles) [self _imagesChanged];
}

- (void)_themeChanged {
    if (_image || _alternateImage) [self _updateImageContent];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
