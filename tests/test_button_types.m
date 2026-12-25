/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Push buttons, and check boxes and radio buttons with pictures of the program (image and alternateImage), with a push
 * type and with the type of the other kind (setButtonType:): the states after clicks and the exclusive groups are those
 * measured on macOS, where the tests which do not look at pixels pass too. Suite "buttontypes" (--suite=buttontypes),
 * "button_types" in the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <limits.h>
#ifndef __APPLE__
#import "render_view.h"
#endif
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#elif defined(__APPLE__)
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
#else
    for (int i = 0; i < 60; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

@interface CRButtonTypeTarget : NSObject {
@public
    int sent;
    NSInteger stateSeen;
}
- (void)act:(NSButton *)sender;
@end

@implementation CRButtonTypeTarget
- (void)act:(NSButton *)sender {
    sent++;
    stateSeen = sender.state;
}
@end

static NSImage *square(NSColor *colour) {
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
    [image lockFocus];
    [colour setFill];
    NSRectFill(NSMakeRect(0, 0, 16, 16));
    [image unlockFocus];
    return image;
}

static NSWindow *window_with(NSArray<NSView *> *views) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    CGFloat y = 160;
    for (NSView *view in views) {
        view.frame = NSMakeRect(10, y, 150, 24);
        [window.contentView addSubview:view];
        y -= 40;
    }
    [window makeKeyAndOrderFront:nil];
    pump();
    return window;
}

/* The states after four clicks, as the digits of a number (0 is off) */
static int clicks(NSButton *button) {
    int states = 0;
    for (int i = 0; i < 4; i++) {
        [button performClick:nil];
        states = states * 10 + (button.state == NSControlStateValueOn ? 1 : 0);
    }
    return states;
}

static void test_check_box_with_a_push_type_still_changes_its_state(void) {
    NSButtonType types[] = { NSButtonTypeMomentaryPushIn, NSButtonTypeMomentaryLight, NSButtonTypePushOnPushOff, NSButtonTypeToggle,
                             NSButtonTypeMomentaryChange, NSButtonTypeOnOff };
    for (int i = 0; i < 6; i++) {
        CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
        NSButton *check = [NSButton checkboxWithTitle:@"Check" target:target action:@selector(act:)];
        NSWindow *window = window_with(@[ check ]);
        [check setButtonType:types[i]];
        ASSERT_STR_EQ(check.title.UTF8String, "Check");
        ASSERT_EQ(clicks(check), 1010);
        ASSERT_EQ(target->sent, 4);
        [window close];
    }
}

/* A radio button with a push type is out of its group: a click switches it off again, and the others stay */
static void test_radio_button_with_a_push_type_is_not_exclusive(void) {
    CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Radio" target:target action:@selector(act:)];
    NSButton *other = [NSButton radioButtonWithTitle:@"Other" target:target action:@selector(act:)];
    NSWindow *window = window_with(@[ radio, other ]);
    other.state = NSControlStateValueOn;
    [radio setButtonType:NSButtonTypeMomentaryPushIn];
    ASSERT_EQ(other.state, NSControlStateValueOn);
    ASSERT_EQ(target->sent, 0);
    ASSERT_EQ(clicks(radio), 1010);
    ASSERT_EQ(target->sent, 4);
    ASSERT_EQ(other.state, NSControlStateValueOn);
    radio.state = NSControlStateValueOn;
    ASSERT_EQ(other.state, NSControlStateValueOn);
    [radio performClick:nil];
    ASSERT_EQ(radio.state, NSControlStateValueOff);
    ASSERT_EQ(target->stateSeen, NSControlStateValueOff);

    /* and it is a radio button again */
    [radio setButtonType:NSButtonTypeRadio];
    [radio performClick:nil];
    ASSERT_EQ(radio.state, NSControlStateValueOn);
    ASSERT_EQ(other.state, NSControlStateValueOff);
    ASSERT_EQ(clicks(radio), 1111);
    [window close];
}

/* Each click on a radio button sends the action, also when it is on already; the others of its group send nothing */
static void test_clicks_on_a_radio_button_which_is_on(void) {
    for (int count = 1; count < 4; count++) {
        for (int set = 0; set < 2; set++) {
            CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
            NSMutableArray<NSButton *> *radios = [NSMutableArray array];
            for (int i = 0; i < count; i++) {
                [radios addObject:[NSButton radioButtonWithTitle:@"Radio" target:target action:@selector(act:)]];
            }
            NSWindow *window = window_with(radios);
            int sent = 0;
            for (NSButton *radio in radios) {
                if (set) radio.state = NSControlStateValueOn;
                ASSERT_EQ(target->sent, sent);
                ASSERT_EQ(clicks(radio), 1111);
                sent += 4;
                ASSERT_EQ(target->sent, sent);
                ASSERT_EQ(target->stateSeen, NSControlStateValueOn);
                for (NSButton *other in radios) {
                    ASSERT_EQ(other.state, other == radio ? NSControlStateValueOn : NSControlStateValueOff);
                }
            }
            NSButton *last = radios.lastObject;
            last.enabled = NO;
            [last performClick:nil];
            ASSERT_EQ(target->sent, sent);
            [window close];
        }
    }
}

/* A click changes the state of a push button of any type, before the action is sent */
static void test_push_button_changes_its_state(void) {
    NSButtonType types[] = { NSButtonTypeMomentaryPushIn, NSButtonTypeMomentaryLight, NSButtonTypePushOnPushOff, NSButtonTypeToggle,
                             NSButtonTypeMomentaryChange, NSButtonTypeOnOff };
    for (int i = -1; i < 6; i++) {
        CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
        NSButton *push = [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)];
        NSWindow *window = window_with(@[ push ]);
        if (i >= 0) [push setButtonType:types[i]];
        ASSERT_EQ(push.state, NSControlStateValueOff);
        [push performClick:nil];
        ASSERT_EQ(target->stateSeen, NSControlStateValueOn);
        [push performClick:nil];
        ASSERT_EQ(target->stateSeen, NSControlStateValueOff);
        ASSERT_EQ(clicks(push), 1010);
        ASSERT_EQ(target->sent, 6);
        push.enabled = NO;
        [push performClick:nil];
        ASSERT_EQ(push.state, NSControlStateValueOff);
        /* without an action too */
        push.enabled = YES;
        push.target = nil;
        push.action = NULL;
        ASSERT_EQ(clicks(push), 1010);
        [window close];
    }
}

/* A check box with the type of a radio button stays a check box, and the other way round */
static void test_check_boxes_and_radio_buttons_do_not_change_into_each_other(void) {
    CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:target action:@selector(act:)];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Radio" target:target action:@selector(act:)];
    NSButton *other = [NSButton radioButtonWithTitle:@"Other" target:target action:@selector(act:)];
    NSWindow *window = window_with(@[ check, radio, other ]);
    NSImage *checkMark = check.image, *radioMark = radio.image;
    check.state = NSControlStateValueOn;
    other.state = NSControlStateValueOn;
    for (int i = 0; i < 2; i++) {
        /* the second time after a push type */
        if (i) {
            [check setButtonType:NSButtonTypeMomentaryPushIn];
            [radio setButtonType:NSButtonTypeMomentaryPushIn];
        }
        [check setButtonType:NSButtonTypeRadio];
        [radio setButtonType:NSButtonTypeSwitch];
        ASSERT_TRUE(check.image == checkMark && radio.image == radioMark);
        ASSERT_EQ(check.state, NSControlStateValueOn);
        ASSERT_EQ(other.state, NSControlStateValueOn);
        [radio performClick:nil];
        ASSERT_EQ(radio.state, NSControlStateValueOn);
        ASSERT_EQ(other.state, NSControlStateValueOff);
        ASSERT_EQ(check.state, NSControlStateValueOn);
        ASSERT_EQ(clicks(radio), 1111);
        ASSERT_EQ(clicks(check), 101);
        ASSERT_EQ(radio.state, NSControlStateValueOn);
        [other performClick:nil];
        ASSERT_EQ(radio.state, NSControlStateValueOff);
        ASSERT_EQ(check.state, NSControlStateValueOn);
    }
    [window close];

    /* a push button becomes either, once */
    NSButton *push = [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)];
    ASSERT_TRUE(push.image == nil && push.alternateImage == nil);
    [push setButtonType:NSButtonTypeSwitch];
    ASSERT_TRUE(push.image == checkMark);
    [push setButtonType:NSButtonTypeRadio];
    ASSERT_TRUE(push.image == checkMark);
    ASSERT_EQ(clicks(push), 1010);
}

static void test_marks_are_pictures(void) {
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:nil action:NULL];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Radio" target:nil action:NULL];
    for (NSButton *b in @[ check, radio ]) {
        ASSERT_TRUE(b.image != nil && b.alternateImage != nil);
        ASSERT_TRUE(b.image != b.alternateImage);
        ASSERT_TRUE(b.image.size.width > 0 && b.image.size.height > 0);
    }
    ASSERT_TRUE(check.image != radio.image);
    ASSERT_TRUE(check.image == [NSButton checkboxWithTitle:@"Second" target:nil action:NULL].image);
    /* a picture of the program takes the place of both */
    NSImage *red = square([NSColor redColor]);
    check.image = red;
    ASSERT_TRUE(check.image == red);
    ASSERT_TRUE(check.alternateImage == nil);
    radio.alternateImage = red;
    ASSERT_TRUE(radio.image == nil);
    ASSERT_TRUE(radio.alternateImage == red);
}

/* The pictures take nothing from what the buttons do */
static void test_buttons_with_pictures_keep_their_states(void) {
    CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
    NSButton *check = [NSButton checkboxWithTitle:@"Check" target:target action:@selector(act:)];
    check.state = NSControlStateValueOn;
    NSWindow *window = window_with(@[ check ]);
    check.image = square([NSColor redColor]);
    check.alternateImage = square([NSColor blueColor]);
    ASSERT_EQ(check.state, NSControlStateValueOn);
    ASSERT_EQ(clicks(check), 101);
    ASSERT_EQ(target->sent, 4);
    check.enabled = NO;
    [check performClick:nil];
    ASSERT_EQ(target->sent, 4);
    [window close];

    /* a radio button with pictures is in no group: a click switches it off again, and the others stay as they are */
    target->sent = 0;
    NSButton *plain = [NSButton radioButtonWithTitle:@"Plain" target:target action:@selector(act:)];
    NSButton *pictured = [NSButton radioButtonWithTitle:@"Picture" target:target action:@selector(act:)];
    NSButton *second = [NSButton radioButtonWithTitle:@"Second" target:target action:@selector(act:)];
    pictured.image = second.image = square([NSColor redColor]);
    pictured.alternateImage = second.alternateImage = square([NSColor blueColor]);
    window = window_with(@[ plain, pictured, second ]);
    [plain performClick:nil];
    [pictured performClick:nil];
    [second performClick:nil];
    ASSERT_EQ(plain.state, NSControlStateValueOn);
    ASSERT_EQ(pictured.state, NSControlStateValueOn);
    ASSERT_EQ(second.state, NSControlStateValueOn);
    ASSERT_EQ(clicks(second), 101);
    ASSERT_EQ(plain.state, NSControlStateValueOn);
    ASSERT_EQ(target->sent, 7);
    [window close];
}

/* A check box or radio button whose picture was removed has only its title: the mark does not come back */
static void test_the_mark_does_not_come_back(void) {
    for (int radio = 0; radio < 2; radio++) {
        for (int alternate = 0; alternate < 2; alternate++) {
            CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
            NSButton *b = radio ? [NSButton radioButtonWithTitle:@"Title" target:target action:@selector(act:)]
                                : [NSButton checkboxWithTitle:@"Title" target:target action:@selector(act:)];
            NSButton *other = [NSButton radioButtonWithTitle:@"Other" target:target action:@selector(act:)];
            NSWindow *window = window_with(@[ b, other ]);
            NSImage *mark = b.image, *markOn = b.alternateImage;
            CGFloat width = b.intrinsicContentSize.width;
            /* no picture for one which shows its mark: it stays */
            b.image = nil;
            b.alternateImage = nil;
            ASSERT_TRUE(b.image == mark && b.alternateImage == markOn);
            ASSERT_DOUBLE_EQ(b.intrinsicContentSize.width, width, 0.5);

            b.state = NSControlStateValueOn;
            if (alternate) {
                b.alternateImage = square([NSColor redColor]);
                b.alternateImage = nil;
            } else {
                b.image = square([NSColor redColor]);
                b.image = nil;
            }
            ASSERT_TRUE(b.image == nil && b.alternateImage == nil);
            ASSERT_TRUE(b.intrinsicContentSize.width < width - 8);
            ASSERT_TRUE(b.intrinsicContentSize.width > 15);
            ASSERT_EQ(b.state, NSControlStateValueOn);
            /* it still changes its state, and a radio button stays out of its group */
            other.state = NSControlStateValueOn;
            ASSERT_EQ(clicks(b), 101);
            ASSERT_EQ(target->sent, 4);
            ASSERT_EQ(other.state, NSControlStateValueOn);
            [window close];
        }
    }
}

/* Any value but 0 is on; a negative one is mixed if that is allowed, and becomes it when it is allowed later */
static void test_values_of_the_state(void) {
    for (int kind = 0; kind < 4; kind++) {
        NSButton *b = kind == 0 ? [NSButton buttonWithTitle:@"Push" target:nil action:NULL]
                    : kind == 2 ? [NSButton radioButtonWithTitle:@"Radio" target:nil action:NULL]
                                : [NSButton checkboxWithTitle:@"Check" target:nil action:NULL];
        if (kind == 3) b.image = square([NSColor redColor]);
        for (int allows = 0; allows < 2; allows++) {
            NSInteger values[] = { -7, -1, 0, 1, 2, 100 };
            b.allowsMixedState = allows;
            for (int i = 0; i < 6; i++) {
                b.state = NSControlStateValueOff;
                b.state = values[i];
                ASSERT_EQ(b.state, values[i] > 0 ? 1 : values[i] == 0 ? 0 : allows ? -1 : 1);
            }
        }
        b.state = NSControlStateValueMixed;
        b.allowsMixedState = NO;
        ASSERT_EQ(b.state, NSControlStateValueOn);
        b.allowsMixedState = YES;
        ASSERT_EQ(b.state, NSControlStateValueMixed);
        b.allowsMixedState = NO;
        [b performClick:nil];
        ASSERT_EQ(b.state, kind == 2 ? NSControlStateValueOn : NSControlStateValueOff);
    }
}

/* The state is the value of the button, as a number and as a text: a program which handles all of its controls by their
   stringValue reads and sets a check box by it (the numbers are AppKit's) */
static void test_the_state_is_the_value(void) {
    for (int kind = 0; kind < 3; kind++) {
        NSButton *b = kind == 0 ? [NSButton buttonWithTitle:@"Push" target:nil action:NULL]
                    : kind == 1 ? [NSButton checkboxWithTitle:@"Check" target:nil action:NULL]
                                : [NSButton radioButtonWithTitle:@"Radio" target:nil action:NULL];
        ASSERT_TRUE(b.stringValue != nil);
        ASSERT_STR_EQ(b.stringValue.UTF8String, "0");
        [b performClick:nil];
        ASSERT_EQ(b.state, NSControlStateValueOn);
        ASSERT_STR_EQ(b.stringValue.UTF8String, "1");
        ASSERT_EQ(b.intValue, 1);
        ASSERT_EQ(b.integerValue, 1);
        ASSERT_DOUBLE_EQ(b.floatValue, 1, 0);
        ASSERT_DOUBLE_EQ(b.doubleValue, 1, 0);

        struct { const char *text; int state, mixed; } texts[] = {
            { "", 0, 0 }, { "0", 0, 0 }, { "1", 1, 1 }, { "-1", 1, -1 }, { "2", 1, 1 }, { "-2", 1, 1 }, { "0.0", 1, 1 },
            { "hello", 1, 1 },
        };
        struct { double value; int state, mixed; } numbers[] = {
            { 0, 0, 0 }, { 1, 1, 1 }, { 5, 1, 1 }, { 0.4, 0, 0 }, { -0.5, 0, 0 }, { -1, 1, -1 },
        };
        for (int allows = 0; allows < 2; allows++) {
            b.allowsMixedState = allows;
            for (size_t i = 0; i < sizeof(texts) / sizeof(texts[0]); i++) {
                int expected = allows ? texts[i].mixed : texts[i].state;
                b.state = expected ? NSControlStateValueOff : NSControlStateValueOn;
                b.stringValue = @(texts[i].text);
                ASSERT_EQ(b.state, expected);
                ASSERT_EQ(b.stringValue.intValue, expected);
            }
            for (size_t i = 0; i < sizeof(numbers) / sizeof(numbers[0]); i++) {
                int expected = allows ? numbers[i].mixed : numbers[i].state;
                b.state = expected ? NSControlStateValueOff : NSControlStateValueOn;
                b.doubleValue = numbers[i].value;
                ASSERT_EQ(b.state, expected);
                ASSERT_EQ(b.intValue, expected);
            }
        }
    }

    NSSlider *slider = [NSSlider sliderWithValue:2.5 minValue:0 maxValue:10 target:nil action:NULL];
    ASSERT_STR_EQ(slider.stringValue.UTF8String, "2.5");
    slider.stringValue = @"4";
    ASSERT_DOUBLE_EQ(slider.doubleValue, 4, 0.001);
    ASSERT_STR_EQ(slider.stringValue.UTF8String, "4");
    ASSERT_TRUE([[NSImageView alloc] initWithFrame:NSZeroRect].stringValue != nil);
}

/* With mixed states a click goes from off to mixed, on and off */
static void test_clicks_with_mixed_states(void) {
    NSButtonType types[] = { NSButtonTypeMomentaryPushIn, NSButtonTypePushOnPushOff, NSButtonTypeToggle, NSButtonTypeOnOff };
    NSInteger expected[] = { -1, 1, 0, -1, 1, 0 };
    for (int kind = 0; kind < 4; kind++) {
        for (int type = -1; type < 4; type++) {
            CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
            NSButton *b = kind == 0 ? [NSButton buttonWithTitle:@"Push" target:target action:@selector(act:)]
                        : kind == 2 ? [NSButton radioButtonWithTitle:@"Radio" target:target action:@selector(act:)]
                                    : [NSButton checkboxWithTitle:@"Check" target:target action:@selector(act:)];
            if (kind == 3) b.image = square([NSColor redColor]);
            NSWindow *window = window_with(@[ b ]);
            if (type >= 0) [b setButtonType:types[type]];
            b.allowsMixedState = YES;
            /* a radio button without a push type is only switched on */
            BOOL exclusive = kind == 2 && (type < 0 || types[type] == NSButtonTypeToggle);
            for (int i = 0; i < 6; i++) {
                [b performClick:nil];
                ASSERT_EQ(b.state, exclusive ? 1 : expected[i]);
                ASSERT_EQ(target->stateSeen, b.state);
            }
            ASSERT_EQ(target->sent, 6);
            [window close];
        }
    }
}

/* A mixed radio button leaves the others of its group alone, and loses the state when one of them is switched on */
static void test_mixed_radio_button_in_a_group(void) {
    CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Radio" target:target action:@selector(act:)];
    NSButton *other = [NSButton radioButtonWithTitle:@"Other" target:target action:@selector(act:)];
    NSWindow *window = window_with(@[ radio, other ]);
    radio.allowsMixedState = YES;
    other.state = NSControlStateValueOn;
    radio.state = NSControlStateValueMixed;
    ASSERT_EQ(radio.state, NSControlStateValueMixed);
    ASSERT_EQ(other.state, NSControlStateValueOn);
    for (int clicked = 0; clicked < 2; clicked++) {
        other.state = NSControlStateValueOff;
        radio.state = NSControlStateValueMixed;
        if (clicked) [other performClick:nil];
        else other.state = NSControlStateValueOn;
        ASSERT_EQ(radio.state, NSControlStateValueOff);
        ASSERT_EQ(other.state, NSControlStateValueOn);
    }
    [window close];
}

/* NSImageOnly: a check box or radio button is only its mark, whatever its title is */
static void test_mark_without_the_title(void) {
    for (int radio = 0; radio < 2; radio++) {
        NSString *title = @"A title which is much wider than the mark";
        NSButton *b = radio ? [NSButton radioButtonWithTitle:title target:nil action:NULL]
                            : [NSButton checkboxWithTitle:title target:nil action:NULL];
        NSWindow *window = window_with(@[ b ]);
        CGFloat wide = b.intrinsicContentSize.width;
        ASSERT_TRUE(wide > 150);
        b.imagePosition = NSImageOnly;
        ASSERT_TRUE(b.intrinsicContentSize.width >= 10 && b.intrinsicContentSize.width <= 26);
        ASSERT_STR_EQ(b.title.UTF8String, title.UTF8String);
        b.title = @"Another title which is not shown";
        ASSERT_TRUE(b.intrinsicContentSize.width <= 26);
        [b performClick:nil];
        ASSERT_EQ(b.state, NSControlStateValueOn);
        b.title = title;
        b.imagePosition = NSImageLeft;
        ASSERT_DOUBLE_EQ(b.intrinsicContentSize.width, wide, 1.0);
        ASSERT_EQ(b.state, NSControlStateValueOn);
        [window close];
    }
}

/* The mark beside a label of several lines in a stack: it is level with the first line, and the label has the rest of the
   width */
static void test_mark_beside_a_wrapping_label(void) {
    NSButton *b = [NSButton checkboxWithTitle:@"Name" target:nil action:NULL];
    b.imagePosition = NSImageOnly;
    [b setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [b setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSTextField *text = [NSTextField wrappingLabelWithString:@"A long text which does not fit in one line of the window"];
    [text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *stack = [NSStackView stackViewWithViews:@[ b, text ]];
    stack.distribution = NSStackViewDistributionFill;
    stack.alignment = NSLayoutAttributeFirstBaseline;
    stack.spacing = 6;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSWindow *window = window_with(@[]);
    NSView *content = window.contentView;
    [content addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [stack.widthAnchor constraintEqualToConstant:200],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
    ]];
    pump();
    NSRect mark = [b convertRect:b.bounds toView:nil], lines = [text convertRect:text.bounds toView:nil];
    ASSERT_TRUE(lines.size.height > 24 && lines.size.height < 40); /* two lines of 13 points and the leading */
    ASSERT_DOUBLE_EQ(NSMidY(mark), NSMaxY(lines) - lines.size.height / 4, 3.0);
    ASSERT_TRUE(mark.size.width <= 26);
    ASSERT_DOUBLE_EQ(NSMaxX(lines), 200, 3.0);
    [window close];
}

/* The look of a held button is no click */
static void test_highlight_sends_no_action(void) {
    CRButtonTypeTarget *target = [[CRButtonTypeTarget alloc] init];
    NSButton *check = [NSButton checkboxWithTitle:@"Title" target:target action:@selector(act:)];
    NSWindow *window = window_with(@[ check ]);
    [check highlight:YES];
    pump();
    [check highlight:NO];
    pump();
    ASSERT_EQ(target->sent, 0);
    ASSERT_EQ(check.state, NSControlStateValueOff);
    [check performClick:nil];
    ASSERT_EQ(target->sent, 1);
    [window close];
}

#ifndef __APPLE__

#ifdef _WIN32
/* The pixels of a control of the system, which draws itself (render_view does not show it) */
static CRRender picture_of_window(HWND hwnd) {
    CRRender r = { 0, 0, NULL };
    RECT box;
    if (!hwnd || !GetClientRect(hwnd, &box)) return r;
    r.width = box.right;
    r.height = box.bottom;
    r.pixels = calloc((size_t)r.width * (size_t)r.height, sizeof(unsigned));
    HDC screen = GetDC(NULL), memory = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, r.width, r.height);
    HGDIOBJ old = SelectObject(memory, bitmap);
    PrintWindow(hwnd, memory, PW_CLIENTONLY);
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            COLORREF c = GetPixel(memory, x, y);
            r.pixels[y * r.width + x] = (unsigned)GetRValue(c) << 16 | (unsigned)GetGValue(c) << 8 | GetBValue(c);
        }
    }
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(NULL, screen);
    return r;
}
#endif

/* The pixels of the button; on Windows it is a control of the system */
static CRRender picture_of(NSButton *button) {
#ifdef _WIN32
    return picture_of_window(_cr_win32_view([button _peer])->hwnd);
#else
    return render_view(button);
#endif
}

/* How many pixels of the button have nearly this colour; first: the x of the leftmost one */
static int coloured_from(NSButton *button, unsigned colour, int *first) {
    pump();
    CRRender r = picture_of(button);
    int count = 0;
    *first = r.width;
    for (int i = 0; i < r.width * r.height; i++) {
        if (render_colour_distance(r.pixels[i], colour) >= 40) continue;
        count++;
        if (i % r.width < *first) *first = i % r.width;
    }
    render_free(r);
    return count;
}

static int coloured(NSButton *button, unsigned colour) {
    int first;
    return coloured_from(button, colour, &first);
}

/* How many pixels differ; all of them when the sizes do */
static int changed_pixels(CRRender a, CRRender b) {
    if (!a.pixels || !b.pixels || a.width != b.width || a.height != b.height) return INT_MAX;
    int count = 0;
    for (int i = 0; i < a.width * a.height; i++) count += render_colour_distance(a.pixels[i], b.pixels[i]) >= 6;
    return count;
}

/* How many pixels of the button another state changes */
static int changed_by_state(NSButton *button, NSControlStateValue from, NSControlStateValue to) {
    button.state = from;
    pump();
    CRRender before = picture_of(button);
    button.state = to;
    pump();
    CRRender after = picture_of(button);
    int count = changed_pixels(before, after);
    render_free(before);
    render_free(after);
    return count;
}

/* A push button of the types PushOnPushOff and OnOff looks pressed while it is not off, also while it is disabled; one of
   another type, one without a border and a help button look the same in every state */
static void test_push_buttons_which_show_their_state(void) {
    render_prepare_colours();
    NSButtonType types[] = { NSButtonTypeMomentaryLight, NSButtonTypePushOnPushOff, NSButtonTypeToggle, NSButtonTypeMomentaryChange,
                             NSButtonTypeOnOff, NSButtonTypeMomentaryPushIn };
    for (int i = 0; i < 6; i++) {
        BOOL shows = types[i] == NSButtonTypePushOnPushOff || types[i] == NSButtonTypeOnOff;
        for (int look = 0; look < 5; look++) {
            NSButton *b = [NSButton buttonWithTitle:look == 4 ? @"" : @"Push" target:nil action:NULL];
            NSWindow *window = window_with(@[ b ]);
            [b setButtonType:types[i]];
            b.allowsMixedState = YES;
            if (look == 1) b.image = square([NSColor redColor]);
            if (look == 2) b.bezelStyle = NSBezelStyleCircular;
            if (look == 3) b.bordered = NO;
            if (look == 4) b.bezelStyle = NSBezelStyleHelpButton;
            for (int enabled = 1; enabled >= 0; enabled--) {
                b.enabled = enabled;
                int on = changed_by_state(b, NSControlStateValueOff, NSControlStateValueOn);
                int mixed = changed_by_state(b, NSControlStateValueOn, NSControlStateValueMixed);
                if (shows && look < 3) ASSERT_TRUE(on > 300 && on < INT_MAX);
                else ASSERT_EQ(on, 0);
                ASSERT_EQ(mixed, 0);
            }
            [window close];
        }
    }

    /* the look follows clicks, the type and the border */
    NSButton *b = [NSButton buttonWithTitle:@"Push" target:nil action:NULL];
    NSWindow *window = window_with(@[ b ]);
    CGFloat width = b.intrinsicContentSize.width;
    CRRender off = picture_of(b);
    b.state = NSControlStateValueOn;
    for (int step = 0; step < 6; step++) {
        if (step == 0) [b setButtonType:NSButtonTypePushOnPushOff];
        if (step == 1 || step == 2) [b performClick:nil];
        if (step == 3) [b setButtonType:NSButtonTypeMomentaryPushIn];
        if (step == 4) [b setButtonType:NSButtonTypeOnOff];
        if (step == 5) {
            b.bordered = NO;
            b.state = NSControlStateValueOff;
            b.bordered = YES;
        }
        pump();
        CRRender now = picture_of(b);
        if (step == 0 || step == 2 || step == 4) ASSERT_TRUE(changed_pixels(off, now) > 300);
        else ASSERT_EQ(changed_pixels(off, now), 0);
        ASSERT_DOUBLE_EQ(b.intrinsicContentSize.width, width, 0.5);
        render_free(now);
    }
    render_free(off);
    [window close];
}

/* highlight: shows the button held down, and as before when it is let go */
static void test_highlight_is_drawn(void) {
    render_prepare_colours();
    NSButton *b = [NSButton buttonWithTitle:@"Title" target:nil action:NULL];
    NSWindow *window = window_with(@[ b ]);
    CRRender before = picture_of(b);
    [b highlight:YES];
    pump();
    CRRender held = picture_of(b);
    ASSERT_TRUE(changed_pixels(before, held) > 50);
    [b highlight:NO];
    pump();
    CRRender after = picture_of(b);
    ASSERT_EQ(changed_pixels(before, after), 0);
    render_free(before);
    render_free(held);
    render_free(after);
    [window close];
}

/* A check box which is mixed has a mark of its own, and its usual ones after that */
static void test_mixed_check_box_is_drawn(void) {
    render_prepare_colours();
    NSButton *b = [NSButton checkboxWithTitle:@"Title" target:nil action:NULL];
    NSWindow *window = window_with(@[ b ]);
    CRRender off = picture_of(b);
    b.state = NSControlStateValueOn;
    pump();
    CRRender on = picture_of(b);
    b.allowsMixedState = YES;
    b.state = NSControlStateValueMixed;
    pump();
    CRRender mixed = picture_of(b);
    /* (the mark of Windows is a line of one pixel) */
    ASSERT_TRUE(changed_pixels(off, mixed) >= 6);
    ASSERT_TRUE(changed_pixels(on, mixed) >= 6);
    /* not allowed any more: on */
    b.allowsMixedState = NO;
    pump();
    CRRender after = picture_of(b);
    ASSERT_EQ(changed_pixels(on, after), 0);
    render_free(after);
    b.allowsMixedState = YES;
    [b performClick:nil];
    [b performClick:nil];
    ASSERT_EQ(b.state, NSControlStateValueOff);
    pump();
    after = picture_of(b);
    ASSERT_EQ(changed_pixels(off, after), 0);
    render_free(after);
    render_free(off);
    render_free(on);
    render_free(mixed);
    [window close];
}

#define RED 0xff0000u
#define BLUE 0x0000ffu
#define ASSERT_SHOWS(button, red, blue) do { \
        ASSERT_TRUE(red ? coloured(button, RED) > 200 : coloured(button, RED) == 0); \
        ASSERT_TRUE(blue ? coloured(button, BLUE) > 200 : coloured(button, BLUE) == 0); \
    } while (0)

/* The type of the other kind changes no pixel of a check box or radio button */
static void test_check_boxes_and_radio_buttons_keep_their_look(void) {
    NSButton *check = [NSButton checkboxWithTitle:@"Title" target:nil action:NULL];
    NSButton *radio = [NSButton radioButtonWithTitle:@"Title" target:nil action:NULL];
    NSWindow *window = window_with(@[ check, radio ]);
    CRRender before[2] = { picture_of(check), picture_of(radio) };
    ASSERT_TRUE(before[0].pixels && before[1].pixels);
    [check setButtonType:NSButtonTypeRadio];
    [radio setButtonType:NSButtonTypeSwitch];
    pump();
    for (int i = 0; i < 2; i++) {
        CRRender after = picture_of(i ? radio : check);
        ASSERT_EQ(after.width, before[i].width);
        ASSERT_EQ(after.height, before[i].height);
        ASSERT_TRUE(after.pixels && memcmp(after.pixels, before[i].pixels,
                                           (size_t)after.width * (size_t)after.height * sizeof(*after.pixels)) == 0);
        render_free(after);
        render_free(before[i]);
    }
    [window close];
}

/* The pictures of the marks are not empty: the one for on has more in it */
static void test_marks_are_drawn(void) {
    for (int radio = 0; radio < 2; radio++) {
        NSButton *mark = radio ? [NSButton radioButtonWithTitle:@"" target:nil action:NULL]
                               : [NSButton checkboxWithTitle:@"" target:nil action:NULL];
        NSButton *empty = [NSButton buttonWithTitle:@"" target:nil action:NULL];
        NSWindow *window = window_with(@[ empty ]);
        empty.bordered = NO;
        CRRender renders[2];
        for (int on = 0; on < 2; on++) {
            empty.image = on ? mark.alternateImage : mark.image;
            pump();
            renders[on] = picture_of(empty);
            ASSERT_TRUE(renders[on].pixels != NULL);
        }
        int marked[2] = { 0, 0 };
        for (int on = 0; on < 2; on++) {
            unsigned corner = renders[on].pixels[0];
            for (int i = 0; i < renders[on].width * renders[on].height; i++) {
                marked[on] += render_colour_distance(renders[on].pixels[i], corner) >= 40;
            }
            render_free(renders[on]);
        }
        ASSERT_TRUE(marked[0] > 20);
        ASSERT_TRUE(marked[1] > marked[0]);
        [window close];
    }
}

static void test_pictures_of_check_boxes_and_radio_buttons_show(void) {
    render_prepare_colours();
    for (int radio = 0; radio < 2; radio++) {
        NSButton *b = radio ? [NSButton radioButtonWithTitle:@"Title" target:nil action:NULL]
                            : [NSButton checkboxWithTitle:@"Title" target:nil action:NULL];
        NSWindow *window = window_with(@[ b ]);
        ASSERT_SHOWS(b, NO, NO);
        CGFloat height = b.intrinsicContentSize.height;
        b.image = square([NSColor redColor]);
        ASSERT_SHOWS(b, YES, NO);
        /* the picture is where the mark was, at the leading edge of a wider button, which is as high as before */
        int first;
        coloured_from(b, RED, &first);
        ASSERT_TRUE(first <= 2);
        ASSERT_DOUBLE_EQ(b.intrinsicContentSize.height, height, 2.0);
        b.state = NSControlStateValueOn; /* (without an alternate image nothing tells the states apart) */
        ASSERT_SHOWS(b, YES, NO);
        b.alternateImage = square([NSColor blueColor]);
        ASSERT_SHOWS(b, NO, YES);
        b.state = NSControlStateValueOff;
        ASSERT_SHOWS(b, YES, NO);
        [b performClick:nil];
        ASSERT_SHOWS(b, NO, YES);
        /* the picture of a push type does not follow the state, that of a toggle does */
        [b setButtonType:NSButtonTypeMomentaryPushIn];
        ASSERT_SHOWS(b, YES, NO);
        [b setButtonType:NSButtonTypeToggle];
        ASSERT_SHOWS(b, NO, YES);
        /* only the alternate one: nothing while it is off, and the title stays in its place */
        b.image = nil;
        ASSERT_SHOWS(b, NO, YES);
        CGFloat width = b.intrinsicContentSize.width;
        b.state = NSControlStateValueOff;
        ASSERT_SHOWS(b, NO, NO);
        ASSERT_DOUBLE_EQ(b.intrinsicContentSize.width, width, 0.5);
        /* without pictures there is only the title, at the leading edge, whatever the state is */
        b.state = NSControlStateValueOn;
        b.alternateImage = nil;
        ASSERT_SHOWS(b, NO, NO);
        ASSERT_EQ(b.state, NSControlStateValueOn);
        CRRender on = picture_of(b);
        b.state = NSControlStateValueOff;
        pump();
        CRRender off = picture_of(b);
        ASSERT_EQ(changed_pixels(on, off), 0);
        int left = off.width, drawn = 0;
        for (int i = 0; i < off.width * off.height; i++) {
            if (render_colour_distance(off.pixels[i], off.pixels[off.width - 1]) < 100) continue;
            drawn++;
            if (i % off.width < left) left = i % off.width;
        }
        ASSERT_TRUE(drawn > 20);
        ASSERT_TRUE(left <= 4);
        render_free(on);
        render_free(off);
        [window close];
    }
    /* a push button with a picture which becomes a check box keeps the picture */
    NSButton *push = [NSButton buttonWithTitle:@"Push" target:nil action:NULL];
    push.image = square([NSColor redColor]);
    NSWindow *window = window_with(@[ push ]);
    [push setButtonType:NSButtonTypeSwitch];
    ASSERT_SHOWS(push, YES, NO);
    [push performClick:nil];
    ASSERT_EQ(push.state, NSControlStateValueOn);
    [window close];
}

/* A push button of the type NSButtonTypeToggle shows its alternate image while it is not off, also while it is disabled; one
   of another type never does (measured on macOS, as the widths) */
static void test_alternate_image_of_a_push_button(void) {
    render_prepare_colours();
    NSButtonType types[] = { NSButtonTypeToggle, NSButtonTypeMomentaryLight, NSButtonTypePushOnPushOff,
                             NSButtonTypeMomentaryChange, NSButtonTypeOnOff, NSButtonTypeMomentaryPushIn };
    NSControlStateValue states[] = { NSControlStateValueOff, NSControlStateValueOn, NSControlStateValueMixed,
                                     NSControlStateValueOff };
    for (int i = 0; i < 6; i++) {
        /* bit 0: an image, bit 1: no border, bit 2: a title, bit 3: the type is set last */
        for (int look = 0; look < 16; look++) {
            BOOL image = look & 1, plain = look & 2, toggles = types[i] == NSButtonTypeToggle;
            if (!toggles && look != 1 && look != 4) continue;
            NSButton *b = [NSButton buttonWithTitle:look & 4 ? @"Push" : @"" target:nil action:NULL];
            NSWindow *window = window_with(@[ b ]);
            if (!(look & 8)) [b setButtonType:types[i]];
            b.allowsMixedState = YES;
            b.bordered = !plain;
            CGFloat empty = b.intrinsicContentSize.width, widths[4];
            if (image) b.image = square([NSColor redColor]);
            b.alternateImage = square([NSColor blueColor]);
            if (look & 8) [b setButtonType:types[i]];
            for (int s = 0; s < 4; s++) {
                b.state = states[s];
                BOOL alternate = toggles && states[s] != NSControlStateValueOff;
                ASSERT_SHOWS(b, image && !alternate, alternate);
                widths[s] = b.intrinsicContentSize.width;
            }
            /* the room for a picture which does not show is kept only without a border */
            if (!image) {
                ASSERT_DOUBLE_EQ(widths[0], plain && toggles ? widths[1] : empty, 0.5);
                ASSERT_DOUBLE_EQ(widths[3], widths[0], 0.5);
            }
            b.state = NSControlStateValueOn;
            b.title = @"Other";
            ASSERT_SHOWS(b, image && !toggles, toggles);
            [window close];
        }
    }

    /* it follows clicks, the type, the bezel and the pictures */
    NSButton *b = [NSButton buttonWithTitle:@"" target:nil action:NULL];
    NSWindow *window = window_with(@[ b ]);
    b.image = square([NSColor redColor]);
    b.alternateImage = square([NSColor blueColor]);
    [b performClick:nil];
    ASSERT_SHOWS(b, YES, NO);
    [b setButtonType:NSButtonTypeToggle];
    ASSERT_SHOWS(b, NO, YES);
    [b performClick:nil];
    ASSERT_SHOWS(b, YES, NO);
    [b performClick:nil];
    ASSERT_SHOWS(b, NO, YES);
    [b setButtonType:NSButtonTypeMomentaryPushIn];
    ASSERT_SHOWS(b, YES, NO);
    [b setButtonType:NSButtonTypeToggle];
    b.alternateImage = nil;
    ASSERT_SHOWS(b, YES, NO);
    b.image = nil;
    b.alternateImage = square([NSColor blueColor]);
    ASSERT_SHOWS(b, NO, YES);
    b.bezelStyle = NSBezelStyleHelpButton; /* a question mark in every state */
    ASSERT_SHOWS(b, NO, NO);
    ASSERT_EQ(changed_by_state(b, NSControlStateValueOn, NSControlStateValueOff), 0);
    [window close];
}

/* A square, 16 x 16 points. A template: 0 is a PDF, 1 is drawn by a handler, 2 was drawn once. 3: no template, but drawn
   by a handler in the colour of the text. */
static NSImage *themed_picture(int kind) {
    if (kind == 0) {
        static const char pdf[] = "%PDF-1.4\n"
            "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
            "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 16 16] >>\nendobj\n"
            "3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 4 0 R >>\nendobj\n"
            "4 0 obj\n<< /Length 18 >>\nstream\n0 g 2 2 12 12 re f\nendstream\nendobj\n"
            "trailer\n<< /Size 5 /Root 1 0 R >>\n%%EOF\n";
        NSImage *image = [[NSImage alloc] initWithData:[NSData dataWithBytes:pdf length:sizeof(pdf) - 1]];
        image.template = YES;
        return image;
    }
    if (kind == 2) {
        NSImage *image = square(NSColor.blackColor);
        image.template = YES;
        return image;
    }
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [(kind == 1 ? NSColor.blackColor : NSColor.labelColor) setFill];
        NSRectFill(NSInsetRect(rect, 2, 2));
        return YES;
    }];
    image.template = kind == 1;
    return image;
}

static void wait_for_appearance(NSString *name, BOOL dark) {
    NSApp.appearance = [NSAppearance appearanceNamed:name];
    for (int i = 0; i < 100; i++) { /* (the theme follows a moment after it is set) */
        CGFloat red, green, blue, alpha;
        [NSColor.labelColor getRed:&red green:&green blue:&blue alpha:&alpha];
        if ((red > 0.5) == dark) break;
        pump();
    }
    pump();
}

/* The luminance of the middle of a button, or of a segment (30 points wide) of a segmented control, where the picture is,
   and of the face of the control beside the picture; NO when there are no pixels */
static BOOL picture_luminance(NSView *view, int segment, double *picture, double *beside) {
    CRRender r;
    double width = segment < 0 ? view.frame.size.width : 30, left = 0;
#ifdef _WIN32
    _CRWin32View *peer = _cr_win32_view([view _peer]);
    if (segment >= 0) peer = peer->children[(NSUInteger)segment]; /* each one is a control of the system */
    r = picture_of_window(peer->hwnd);
    double scale = r.width / width;
#else
    r = render_view(view);
    double scale = 1;
    if (segment > 0) left = 30 * segment;
#endif
    int x = (int)((left + width / 2) * scale), y = r.height / 2;
    int next = (int)((left + width / 2 + 11) * scale); /* (the picture is 16 points wide) */
    BOOL there = r.pixels && next < r.width;
    *picture = there ? render_luminance(render_pixel(r, x, y)) : 0;
    *beside = there ? render_luminance(render_pixel(r, next, y)) : 0;
    render_free(r);
    return there;
}

/* The pictures of controls which are shown already have the colour of the text after each change of the appearance */
static void test_pictures_follow_the_appearance(void) {
    render_prepare_colours();
    wait_for_appearance(NSAppearanceNameAqua, NO);
    NSSegmentedControl *segments = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    segments.trackingMode = NSSegmentSwitchTrackingMomentary;
    segments.segmentCount = 4;
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:segments];
    for (int kind = 0; kind < 4; kind++) {
        [segments setImage:themed_picture(kind) forSegment:kind];
        [segments setWidth:30 forSegment:kind];
        if (kind < 3) [views addObject:[NSButton buttonWithImage:themed_picture(kind) target:nil action:NULL]];
    }
    NSWindow *window = window_with(views);
    segments.frame = NSMakeRect(10, 160, 120, 24);
    pump();
    int wrong = 0;
    for (int step = 0; step < 4; step++) {
        BOOL dark = step % 2;
        if (step) wait_for_appearance(dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua, dark);
        for (int i = 0; i < 7; i++) {
            NSView *view = i < 4 ? segments : views[(NSUInteger)i - 3];
            double picture, beside;
            BOOL there = picture_luminance(view, i < 4 ? i : -1, &picture, &beside);
            /* (a picture which is not drawn has the luminance of what is beside it) */
            double contrast = dark ? picture - beside : beside - picture;
            if (there && (picture > 0.5) == dark && contrast > 0.3) continue;
            printf("    step %d, %s, %s with picture %d: luminance %g, beside it %g\n", step, dark ? "dark" : "light",
                   i < 4 ? "segment" : "button", i % 4, picture, beside);
            wrong++;
        }
    }
    [window close];
    NSApp.appearance = nil;
    pump();
    ASSERT_EQ(wrong, 0);
}

#endif

void run_button_types_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_check_box_with_a_push_type_still_changes_its_state);
    RUN_TEST(test_radio_button_with_a_push_type_is_not_exclusive);
    RUN_TEST(test_clicks_on_a_radio_button_which_is_on);
    RUN_TEST(test_push_button_changes_its_state);
    RUN_TEST(test_check_boxes_and_radio_buttons_do_not_change_into_each_other);
    RUN_TEST(test_marks_are_pictures);
    RUN_TEST(test_buttons_with_pictures_keep_their_states);
    RUN_TEST(test_the_mark_does_not_come_back);
    RUN_TEST(test_values_of_the_state);
    RUN_TEST(test_the_state_is_the_value);
    RUN_TEST(test_clicks_with_mixed_states);
    RUN_TEST(test_mixed_radio_button_in_a_group);
    RUN_TEST(test_mark_without_the_title);
    RUN_TEST(test_mark_beside_a_wrapping_label);
    RUN_TEST(test_highlight_sends_no_action);
#ifndef __APPLE__
    RUN_TEST(test_highlight_is_drawn);
    RUN_TEST(test_push_buttons_which_show_their_state);
    RUN_TEST(test_mixed_check_box_is_drawn);
    RUN_TEST(test_check_boxes_and_radio_buttons_keep_their_look);
    RUN_TEST(test_marks_are_drawn);
    RUN_TEST(test_pictures_of_check_boxes_and_radio_buttons_show);
    RUN_TEST(test_alternate_image_of_a_push_button);
    RUN_TEST(test_pictures_follow_the_appearance);
#endif
}
