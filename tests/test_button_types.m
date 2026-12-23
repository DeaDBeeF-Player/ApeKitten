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
    NSButtonType types[] = { NSButtonTypeMomentaryPushIn, NSButtonTypeMomentaryLight, NSButtonTypePushOnPushOff, NSButtonTypeToggle };
    for (int i = 0; i < 4; i++) {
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

/* A push button does not show its state, but a click changes it, before the action is sent */
static void test_push_button_changes_its_state(void) {
    NSButtonType types[] = { NSButtonTypeMomentaryPushIn, NSButtonTypeMomentaryLight, NSButtonTypePushOnPushOff, NSButtonTypeToggle };
    for (int i = -1; i < 4; i++) {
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

#ifndef __APPLE__

/* The pixels of the button; on Windows it is a control of the system, which draws itself */
static CRRender picture_of(NSButton *button) {
#ifdef _WIN32
    CRRender r = { 0, 0, NULL };
    HWND hwnd = _cr_win32_view([button _peer])->hwnd;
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
        /* without pictures the mark is back */
        b.state = NSControlStateValueOn;
        b.alternateImage = nil;
        ASSERT_SHOWS(b, NO, NO);
        ASSERT_EQ(b.state, NSControlStateValueOn);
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

#endif

void run_button_types_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_check_box_with_a_push_type_still_changes_its_state);
    RUN_TEST(test_radio_button_with_a_push_type_is_not_exclusive);
    RUN_TEST(test_push_button_changes_its_state);
    RUN_TEST(test_check_boxes_and_radio_buttons_do_not_change_into_each_other);
    RUN_TEST(test_marks_are_pictures);
    RUN_TEST(test_buttons_with_pictures_keep_their_states);
#ifndef __APPLE__
    RUN_TEST(test_check_boxes_and_radio_buttons_keep_their_look);
    RUN_TEST(test_marks_are_drawn);
    RUN_TEST(test_pictures_of_check_boxes_and_radio_buttons_show);
#endif
}
